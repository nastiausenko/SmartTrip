#region

using System.Net;
using System.Net.Http.Headers;
using System.Security.Claims;
using System.Text;
using System.Text.Json;
using Microsoft.AspNetCore.Builder;
using Microsoft.Extensions.DependencyInjection;
using SmartTrip.Api;
using SmartTrip.Api.Authentication;
using SmartTrip.Api.Integrations.LLM;

#endregion

internal static class FirebaseAuthChecks
{
    public static async Task RunAsync()
    {
        await FirebaseSdkChecks.RunAsync();
        var validator = new Validator();
        var llm = new LlmStub();
        await using var app = SmartTripHost.Build(new WebApplicationOptions
        {
            ApplicationName = typeof(SmartTripHost).Assembly.GetName().Name,
            EnvironmentName = "Production",
            Args =
            [
                "--urls=http://127.0.0.1:0",
                "--Authentication:Mode=Firebase",
                "--Firebase:ProjectId=auth-test",
                "--Server:RequestsPerMinute=2",
                "--Server:MaxConcurrentRequests=1",
                "--DevAccess:Token=dev-token",
            ],
        }, services =>
        {
            services.AddSingleton<IFirebaseTokenValidator>(validator);
            services.AddSingleton<ILlmClient>(llm);
        });
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        app.MapGet("/probe", (ClaimsPrincipal user) => user.FindFirstValue(ClaimTypes.NameIdentifier));
        app.MapGet("/hold", async (CancellationToken token) =>
        {
            entered.TrySetResult();
            await release.Task.WaitAsync(token);
        });
        await app.StartAsync();
        using var client = new HttpClient
        {
            BaseAddress = new Uri(app.Urls.Single()),
        };
        using (var health = await client.GetAsync("/healthz"))
        {
            Check(health.StatusCode == HttpStatusCode.OK, "Public health");
        }

        foreach (string token in new[]
            {
                "",
                "invalid",
                "expired",
                "wrong-project",
                "revoked",
                "disabled",
                "dev-token",
                "anonymous",
                "unavailable",
            })
        {
            client.DefaultRequestHeaders.Authorization =
                token == "" ? null : new AuthenticationHeaderValue("Bearer", token);
            using var response = await client.PostAsync("/api/v1/ai/packing-list", new StringContent("{}"));
            int expected = token == "anonymous" ? 403 : token == "unavailable" ? 503 : 401;
            Check((int)response.StatusCode == expected, $"Auth rejection {token}: {response.StatusCode}");
            Check(response.Content.Headers.ContentType?.MediaType == "application/problem+json",
                "Auth Problem Details");
            if (expected == 401)
            {
                Check(response.Headers.WwwAuthenticate.Any(), "Bearer challenge");
            }
        }

        Check(llm.Calls == 0, "Rejected identities cannot invoke LLM");
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", "A");
        Task<HttpResponseMessage> held = client.GetAsync("/hold");
        try
        {
            await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));
            client.DefaultRequestHeaders.Add("X-User-Id", "B");
            using (var busy = await client.GetAsync("/probe"))
            {
                Check((int)busy.StatusCode == 429, "Verified A concurrency");
            }

            client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", "B");
            using var other = await client.GetAsync("/probe");
            Check(other.IsSuccessStatusCode && await other.Content.ReadAsStringAsync() == "B",
                "Independent B concurrency and UID claim");
        }
        finally
        {
            release.TrySetResult();
        }

        using (var response = await held)
        {
            Check(response.IsSuccessStatusCode, "A completes");
        }

        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", "A-rotated");
        using (var response = await client.GetAsync("/probe"))
        {
            Check(response.IsSuccessStatusCode, "Rotated token same UID allowance");
        }

        using (var response = await client.GetAsync("/probe"))
        {
            Check((int)response.StatusCode == 429 && response.Headers.RetryAfter is not null,
                "UID quota persists across tokens");
        }

        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", "B");
        using (var response = await client.PostAsync("/api/v1/ai/packing-list",
            new StringContent("{\"language\":\"uk\",\"durationDays\":5}", Encoding.UTF8, "application/json")))
        {
            Check(response.IsSuccessStatusCode, "Authenticated AI contract");
        }

        Check(llm.Calls == 1, "Exactly one stub LLM call");
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", "unavailable");
        using (var health = await client.GetAsync("/healthz"))
        {
            Check(health.IsSuccessStatusCode, "Health bypasses verification failures");
        }

        Console.WriteLine(
            "Firebase checks passed: SDK signatures/claims/revocation, AI authorization, UID rate/concurrency, explicit local mode.");
    }

    private static void Check(bool condition, string message)
    {
        if (!condition)
        {
            throw new Exception(message);
        }
    }

    private sealed class Validator : IFirebaseTokenValidator
    {
        public Task<VerifiedFirebaseUser> VerifyAsync(string token, CancellationToken cancellationToken)
        {
            return token switch
            {
                "A" or "A-rotated" => Task.FromResult(new VerifiedFirebaseUser("A", "google.com")),
                "B" => Task.FromResult(new VerifiedFirebaseUser("B", "google.com")),
                "anonymous" => Task.FromResult(new VerifiedFirebaseUser("anonymous", "anonymous")),
                "unavailable" => throw new FirebaseVerificationUnavailableException(),
                _ => throw new InvalidFirebaseTokenException(),
            };
        }
    }

    private sealed class LlmStub : ILlmClient
    {
        public int Calls;

        public Task<JsonElement> GenerateAsync(LlmRequest request, CancellationToken cancellationToken)
        {
            Calls++;
            return Task.FromResult(JsonSerializer.Deserialize<JsonElement>(
                "{\"items\":[{\"name\":\"Shirt\",\"category\":\"Clothing\",\"destinationRefs\":[]}]}"));
        }
    }
}
