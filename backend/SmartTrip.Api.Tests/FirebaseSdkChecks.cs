#region

using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using FirebaseAdmin;
using Google.Apis.Auth.OAuth2;
using Google.Apis.Http;
using SmartTrip.Api.Authentication;

#endregion

internal static class FirebaseSdkChecks
{
    public static async Task RunAsync()
    {
        using var key = RSA.Create(2048);
        using var wrongKey = RSA.Create(2048);
        using var certificate =
            new CertificateRequest("CN=SmartTripTest", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1)
                .CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(1));
        var factory = new StubFactory(certificate.ExportCertificatePem());
        using var validator = new FirebaseTokenValidator(FirebaseApp.Create(new AppOptions
        {
            ProjectId = "auth-test",
            Credential = GoogleCredential.FromAccessToken("synthetic-admin-token"),
            HttpClientFactory = factory,
        }, "sdk-test-" + Guid.NewGuid().ToString("N")));
        long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();

        string Token(
            string audience = "auth-test",
            string issuer = "https://securetoken.google.com/auth-test",
            long? expiration = null,
            RSA? signingKey = null)
        {
            string header = Encode(JsonSerializer.SerializeToUtf8Bytes(new
            {
                alg = "RS256", kid = "test", typ = "JWT",
            }));
            string payload = Encode(JsonSerializer.SerializeToUtf8Bytes(new
            {
                aud = audience,
                iss = issuer,
                sub = "A",
                iat = now - 60,
                auth_time = now - 60,
                exp = expiration ?? now + 3600,
                firebase = new
                {
                    sign_in_provider = "google.com",
                },
            }));
            string input = header + "." + payload;
            return input + "." + Encode((signingKey ?? key).SignData(Encoding.UTF8.GetBytes(input),
                HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1));
        }

        var user = await validator.VerifyAsync(Token(), default(CancellationToken));
        if (user.Uid != "A" || user.SignInProvider != "google.com")
        {
            throw new Exception("Verified SDK UID/provider mapping");
        }

        foreach (string invalid in new[]
            {
                "not-a-jwt",
                Token("other"),
                Token(issuer: "https://other.example"),
                Token(expiration: now - 600),
                Token(signingKey: wrongKey),
            })
        {
            await Reject(validator, invalid);
        }

        factory.Revoked = true;
        await Reject(validator, Token());
        factory.Revoked = false;
        factory.Disabled = true;
        await Reject(validator, Token());
    }

    private static async Task Reject(IFirebaseTokenValidator validator, string token)
    {
        try
        {
            await validator.VerifyAsync(token, default(CancellationToken));
            throw new Exception("SDK accepted an invalid token");
        }
        catch (InvalidFirebaseTokenException)
        {
        }
    }

    private static string Encode(byte[] bytes)
    {
        return Convert.ToBase64String(bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_');
    }

    private sealed class StubFactory(string certificate) : HttpClientFactory
    {
        public bool Revoked;
        public bool Disabled;

        protected override HttpMessageHandler CreateHandler(CreateHttpClientArgs args)
        {
            return new Handler(this, certificate);
        }
    }

    private sealed class Handler(StubFactory state, string certificate) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var uri = request.RequestUri ?? throw new Exception("Missing SDK URI");
            string json;
            if (uri.Host == "www.googleapis.com" && uri.AbsolutePath.StartsWith("/robot/v1/metadata/x509/"))
            {
                json = JsonSerializer.Serialize(new Dictionary<string, string>
                {
                    ["test"] = certificate,
                });
            }
            else if (uri.Host == "identitytoolkit.googleapis.com" && uri.AbsolutePath.EndsWith("/accounts:lookup"))
            {
                json = JsonSerializer.Serialize(new
                {
                    users = new[]
                    {
                        new
                        {
                            localId = "A",
                            disabled = state.Disabled,
                            validSince = state.Revoked
                                ? DateTimeOffset.UtcNow.AddMinutes(1).ToUnixTimeSeconds().ToString()
                                : "0",
                        },
                    },
                });
            }
            else
            {
                throw new Exception("Unexpected SDK HTTP request: " + uri.GetLeftPart(UriPartial.Path));
            }

            var response = new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(json, Encoding.UTF8, "application/json"),
            };
            response.Headers.CacheControl = new CacheControlHeaderValue
            {
                MaxAge = TimeSpan.FromHours(1),
            };
            return Task.FromResult(response);
        }
    }
}
