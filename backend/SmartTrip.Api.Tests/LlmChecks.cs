#region

using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Microsoft.AspNetCore.Builder;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Integrations.LLM;

#endregion

internal static class LlmChecks
{
    private const string TestKey = "test-key";

    private static readonly JsonElement Schema = JsonSerializer.SerializeToElement(new
    {
        type = "object",
        properties = new
        {
            ok = new
            {
                type = "boolean",
            },
        },
        required = new[]
        {
            "ok",
        },
    });

    public static async Task RunAsync()
    {
        await ValidResponse();
        await InvalidResponses();
        await ProviderFailures();
        await CancellationAndDeadline();
        await BodyDeadlineAndSize();
        await ConfigurationAndDI();
        await GeminiDiagnosticChecks.RunAsync();
        Console.WriteLine(
            "LLM checks passed: structured request, complete JSON, refusal, invalid/incomplete/oversized responses, HTTP errors, quota, cancellation, body deadline, configuration and typed DI. No external requests.");
    }

    public static async Task CheckProblemDetailsAsync(WebApplication app, string token)
    {
        foreach (var failure in Enum.GetValues<LlmFailure>())
        {
            var current = failure;
            app.MapGet($"/llm-failure/{failure}", () => Task.FromException(
                new LlmException(current, current == LlmFailure.QuotaExceeded ? TimeSpan.FromSeconds(5) : null)));
        }

        await app.StartAsync();
        using var client = new HttpClient
        {
            BaseAddress = new Uri(app.Urls.Single()),
        };
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token);
        foreach ((var failure, int status, string code) in new[]
            {
                (LlmFailure.NotConfigured, 503, "llm_not_configured"),
                (LlmFailure.Unavailable, 503, "llm_unavailable"),
                (LlmFailure.QuotaExceeded, 503, "llm_quota_exceeded"),
                (LlmFailure.ProviderRejected, 502, "llm_provider_rejected"),
                (LlmFailure.Refused, 422, "llm_refused"),
                (LlmFailure.InvalidResponse, 502, "llm_invalid_response"),
                (LlmFailure.IncompleteResponse, 502, "llm_incomplete_response"),
                (LlmFailure.Timeout, 504, "llm_timeout"),
            })
        {
            using var response = await client.GetAsync($"/llm-failure/{failure}");
            string body = await response.Content.ReadAsStringAsync();
            using var problem = JsonDocument.Parse(body);
            Require((int)response.StatusCode == status, "LLM Problem Details status");
            Require(response.Content.Headers.ContentType?.MediaType == "application/problem+json",
                "LLM Problem Details content type");
            Require(problem.RootElement.GetProperty("code").GetString() == code, "LLM Problem Details code");
            Require(problem.RootElement.TryGetProperty("traceId", out _), "LLM Problem Details trace ID");
            Require(!body.Contains("test-key") && !body.Contains("sensitive"), "Safe Problem Details");
            if (failure == LlmFailure.QuotaExceeded)
            {
                Require(response.Headers.RetryAfter?.Delta == TimeSpan.FromSeconds(5), "Quota Retry-After");
            }
        }
    }

    private static LlmRequest Request(int? maxOutputTokens = null)
    {
        return new LlmRequest
        {
            SystemInstruction = "Synthetic system instruction",
            Context = JsonSerializer.SerializeToElement(new
            {
                input = "Synthetic context",
            }),
            ResponseSchema = Schema,
            MaxOutputTokens = maxOutputTokens,
        };
    }

    private static GeminiOptions Settings(double timeout = 20)
    {
        return new GeminiOptions
        {
            ApiKey = TestKey, TimeoutSeconds = timeout, MaxOutputTokens = 128,
        };
    }

    private static GeminiLlmClient Client(HttpClient http, GeminiOptions? settings = null)
    {
        return new GeminiLlmClient(http, Options.Create(settings ?? Settings()));
    }

    private static HttpClient Http(StubHandler handler)
    {
        return new HttpClient(handler)
        {
            BaseAddress = new Uri("https://generativelanguage.googleapis.com/v1beta/"),
        };
    }

    private static HttpResponseMessage Response(string body, HttpStatusCode status = HttpStatusCode.OK)
    {
        return new HttpResponseMessage(status)
        {
            Content = new StringContent(body, Encoding.UTF8, "application/json"),
        };
    }

    private static string Envelope(string text, string? finishReason = "STOP")
    {
        return JsonSerializer.Serialize(new
        {
            candidates = new[]
            {
                new
                {
                    finishReason,
                    content = new
                    {
                        parts = new[]
                        {
                            new
                            {
                                text,
                            },
                        },
                    },
                },
            },
        });
    }

    private static async Task ValidResponse()
    {
        using var handler = new StubHandler(async (request, ct) =>
        {
            Require(request.Method == HttpMethod.Post, "Gemini POST");
            Require(
                request.RequestUri?.AbsoluteUri ==
                "https://generativelanguage.googleapis.com/v1beta/models/gemini-4-hydrogen:generateContent",
                "Gemini URI without API key");
            Require(request.Headers.GetValues("x-goog-api-key").Single() == TestKey, "Gemini auth header");
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
            var root = body.RootElement;
            Require(
                root.GetProperty("systemInstruction").GetProperty("parts")[0].GetProperty("text").GetString() ==
                Request().SystemInstruction, "Separate system instruction");
            Require(
                root.GetProperty("contents")[0].GetProperty("parts")[0].GetProperty("text").GetString() ==
                Request().Context.GetRawText(), "Serialized context");
            var config = root.GetProperty("generationConfig");
            Require(config.GetProperty("responseMimeType").GetString() == "application/json", "JSON MIME type");
            Require(JsonElement.DeepEquals(config.GetProperty("responseJsonSchema"), Schema),
                "Schema is passed unchanged");
            Require(config.GetProperty("maxOutputTokens").GetInt32() == 64, "Per-call output budget");
            Require(!root.TryGetProperty("tools", out _), "No tools");
            return Response("""
                            {"candidates":[{"finishReason":"STOP","content":{"parts":[
                              {"text":"private thought","thought":true},
                              {"text":"{\"ok\":","thoughtSignature":"signature"}, {"text":"true}"}
                            ]}}]}
                            """);
        });
        using var http = Http(handler);
        var json = await Client(http).GenerateAsync(Request(64), default(CancellationToken));
        Require(json.GetProperty("ok").GetBoolean(), "Complete JSON across text parts, excluding thoughts");
        Require(handler.Calls == 1, "One request, no retries");
    }

    private static async Task InvalidResponses()
    {
        foreach ((string body, var failure) in new[]
            {
                ("", LlmFailure.InvalidResponse),
                ("not json", LlmFailure.InvalidResponse),
                ("null", LlmFailure.InvalidResponse),
                ("{}", LlmFailure.InvalidResponse),
                ("{\"candidates\":[null]}", LlmFailure.InvalidResponse),
                ("{\"candidates\":[]}", LlmFailure.InvalidResponse),
                ("{\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}", LlmFailure.Refused),
                (Envelope("{}", "SAFETY"), LlmFailure.Refused),
                (Envelope("{}", "MAX_TOKENS"), LlmFailure.IncompleteResponse),
                (Envelope("{}", "CONTINUATION"), LlmFailure.IncompleteResponse),
                (Envelope("{}", null), LlmFailure.IncompleteResponse),
                (Envelope("{}", "UNKNOWN"), LlmFailure.IncompleteResponse),
                (Envelope(""), LlmFailure.InvalidResponse),
                (Envelope("{\"ok\":"), LlmFailure.InvalidResponse),
                ("{\"candidates\":[{\"finishReason\":\"STOP\",\"content\":{\"parts\":[{\"functionCall\":{}}]}}]}",
                    LlmFailure.InvalidResponse),
            })
        {
            using var handler = new StubHandler((_, _) => Task.FromResult(Response(body)));
            using var http = Http(handler);
            await Expect(failure, () => Client(http).GenerateAsync(Request(), default(CancellationToken)));
            Require(handler.Calls == 1, "Invalid result is never retried");
        }
    }

    private static async Task ProviderFailures()
    {
        foreach ((int status, var failure) in new[]
            {
                (400, LlmFailure.ProviderRejected),
                (401, LlmFailure.ProviderRejected),
                (403, LlmFailure.ProviderRejected),
                (404, LlmFailure.ProviderRejected),
                (302, LlmFailure.ProviderRejected),
                (429, LlmFailure.QuotaExceeded),
                (500, LlmFailure.Unavailable),
                (503, LlmFailure.Unavailable),
                (408, LlmFailure.Timeout),
                (504, LlmFailure.Timeout),
            })
        {
            using var handler = new StubHandler((_, _) =>
            {
                var response = Response("sensitive provider body", (HttpStatusCode)status);
                response.Headers.RetryAfter = new RetryConditionHeaderValue(TimeSpan.FromSeconds(3));
                return Task.FromResult(response);
            });
            using var http = Http(handler);
            var error = await Expect(failure, () => Client(http).GenerateAsync(Request(), default(CancellationToken)));
            Require(error.InnerException is null && !error.ToString().Contains("sensitive"),
                "No provider details in exception");
            Require(error.RetryAfter == TimeSpan.FromSeconds(3), "Provider Retry-After");
            Require(handler.Calls == 1, "HTTP failures are never retried");
        }

        using var network = new StubHandler((_, _) => throw new HttpRequestException("sensitive network details"));
        using var networkHttp = Http(network);
        await Expect(LlmFailure.Unavailable,
            () => Client(networkHttp).GenerateAsync(Request(), default(CancellationToken)));
    }

    private static async Task CancellationAndDeadline()
    {
        using var handler = new StubHandler(async (_, ct) =>
        {
            await Task.Delay(Timeout.InfiniteTimeSpan, ct);
            throw new InvalidOperationException("Unreachable");
        });
        using var http = Http(handler);
        await Expect(LlmFailure.Timeout,
            () => Client(http, Settings(0.05)).GenerateAsync(Request(), default(CancellationToken)));
        using var cancellation = new CancellationTokenSource(TimeSpan.FromMilliseconds(50));
        try
        {
            await Client(http).GenerateAsync(Request(), cancellation.Token);
            throw new InvalidOperationException("Expected caller cancellation");
        }
        catch (OperationCanceledException error)
        {
            Require(error.CancellationToken == cancellation.Token, "Caller cancellation remains distinct from timeout");
        }
    }

    private static async Task BodyDeadlineAndSize()
    {
        using var handler = new StubHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = new StreamContent(new WaitingStream()),
        }));
        using var http = Http(handler);
        await Expect(LlmFailure.Timeout,
            () => Client(http, Settings(0.05)).GenerateAsync(Request(), default(CancellationToken)));
        using var large = new StubHandler((_, _) => Task.FromResult(Response(new string('x', 1024 * 1024 + 1))));
        using var largeHttp = Http(large);
        await Expect(LlmFailure.InvalidResponse,
            () => Client(largeHttp).GenerateAsync(Request(), default(CancellationToken)));
    }

    private static async Task ConfigurationAndDI()
    {
        using var handler =
            new StubHandler((_, _) => throw new InvalidOperationException("Network must not be called"));
        using var http = Http(handler);
        await Expect(LlmFailure.NotConfigured,
            () => Client(http, new GeminiOptions()).GenerateAsync(Request(), default(CancellationToken)));
        try
        {
            await Client(http).GenerateAsync(Request(129), default(CancellationToken));
            throw new InvalidOperationException("Expected output limit rejection");
        }
        catch (ArgumentOutOfRangeException)
        {
        }

        Require(handler.Calls == 0, "Invalid configuration or budget fails before HTTP");

        var services = new ServiceCollection();
        services.AddLogging();
        services.AddSingleton<IConfiguration>(new ConfigurationBuilder().AddInMemoryCollection().Build());
        services.AddLlmClient();
        using var provider = services.BuildServiceProvider();
        Require(provider.GetRequiredService<ILlmClient>() is GeminiLlmClient, "Typed client DI registration");
        await Expect(LlmFailure.NotConfigured,
            () => provider.GetRequiredService<ILlmClient>().GenerateAsync(Request(), default(CancellationToken)));
    }

    private static async Task<LlmException> Expect(LlmFailure failure, Func<Task<JsonElement>> action)
    {
        try
        {
            await action();
        }
        catch (LlmException error)
        {
            Require(error.Failure == failure, $"Expected {failure}, received {error.Failure}");
            return error;
        }

        throw new InvalidOperationException($"Expected LLM failure {failure}");
    }

    private static void Require(bool condition, string description)
    {
        if (!condition)
        {
            throw new InvalidOperationException(description);
        }
    }

    private sealed class StubHandler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send)
        : HttpMessageHandler
    {
        public int Calls { get; private set; }

        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            Calls++;
            return send(request, cancellationToken);
        }
    }

    private sealed class WaitingStream : Stream
    {
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();

        public override long Position
        {
            get => throw new NotSupportedException();
            set => throw new NotSupportedException();
        }

        public override void Flush()
        {
            throw new NotSupportedException();
        }

        public override int Read(byte[] buffer, int offset, int count)
        {
            throw new NotSupportedException();
        }

        public override long Seek(long offset, SeekOrigin origin)
        {
            throw new NotSupportedException();
        }

        public override void SetLength(long value)
        {
            throw new NotSupportedException();
        }

        public override void Write(byte[] buffer, int offset, int count)
        {
            throw new NotSupportedException();
        }

        public override async ValueTask<int> ReadAsync(
            Memory<byte> buffer,
            CancellationToken cancellationToken = default)
        {
            await Task.Delay(Timeout.InfiniteTimeSpan, cancellationToken);
            return 0;
        }
    }
}
