#region

using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.AspNetCore.Builder;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.FileProviders;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using SmartTrip.Api;
using SmartTrip.Api.Integrations.LLM;

#endregion

internal static class GeminiDiagnosticChecks
{
    private const string Secret = "test-private-key";
    private const string Context = "private-user-context";
    private const string Prompt = "private-system-prompt";

    public static async Task RunAsync()
    {
        await ConfigurationAndWireRequest();
        await SafeDiagnostics();
        await TokenUsage();
        await HttpToProblemDetails();
        Console.WriteLine(
            "Gemini diagnostics checks passed: config precedence, exact request, bounded sanitized Development-only logs, real HTTP-to-Problem mapping. Stub HTTP only.");
    }

    private static LlmRequest Request()
    {
        return new LlmRequest
        {
            SystemInstruction = Prompt,
            Context = JsonSerializer.SerializeToElement(new
            {
                value = Context,
            }),
            ResponseSchema = JsonSerializer.SerializeToElement(new
            {
                type = "object",
            }),
        };
    }

    private static async Task ConfigurationAndWireRequest()
    {
        // Reproduce the provider ordering used by WebApplication: JSON, secrets, environment, command line.
        var configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["Ai:Model"] = "gemini-4-hydrogen",
            })
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["Ai:Model"] = "gemini-2.5-flash", ["Ai:ApiKey"] = Secret,
            })
            .Build();
        var services = new ServiceCollection();
        services.AddLogging();
        services.AddSingleton<IConfiguration>(configuration);
        services.AddLlmClient();
        using var provider = services.BuildServiceProvider();
        IOptions<GeminiOptions> settings = provider.GetRequiredService<IOptions<GeminiOptions>>();
        Require(settings.Value.Model == "gemini-2.5-flash", "Later configuration overrides appsettings model");
        bool seen = false;
        using var handler = new Handler(async (request, ct) =>
        {
            seen = true;
            Require(
                request.RequestUri?.AbsoluteUri ==
                "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent",
                "Effective model is used in the exact URL");
            Require(
                request.Headers.GetValues("x-goog-api-key").Single() == Secret && request.Headers.Authorization is null,
                "API key header, no Bearer");
            Require(request.Content?.Headers.ContentType?.MediaType == "application/json", "JSON request Content-Type");
            using var payload = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
            var root = payload.RootElement;
            var generation = root.GetProperty("generationConfig");
            Require(generation.GetProperty("responseMimeType").GetString() == "application/json",
                "Structured output MIME type");
            Require(
                generation.GetProperty("responseJsonSchema").ValueKind == JsonValueKind.Object &&
                !generation.TryGetProperty("responseSchema", out _), "JSON Schema object, no conflicting schema field");
            Require(
                root.GetProperty("systemInstruction").GetProperty("parts")[0].GetProperty("text").GetString() == Prompt,
                "System instruction serialized correctly");
            Require(root.GetProperty("contents")[0].GetProperty("role").GetString() == "user", "User context role");
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = JsonContent.Create(new
                {
                    candidates = new[]
                    {
                        new
                        {
                            finishReason = "STOP",
                            content = new
                            {
                                parts = new[]
                                {
                                    new
                                    {
                                        text = "{}",
                                    },
                                },
                            },
                        },
                    },
                }),
            };
        });
        using var http = Http(handler);
        await new GeminiLlmClient(http, settings).GenerateAsync(Request(), default(CancellationToken));
        Require(seen, "Adapter request captured");
        // Environment and command-line values retain their standard higher priority.
        var overrides = new ConfigurationBuilder().AddConfiguration(configuration)
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["Ai:Model"] = "gemini-4-neon",
            }).Build();
        Require(overrides["Ai:Model"] == "gemini-4-neon", "Later provider still wins");
    }

    private static async Task TokenUsage()
    {
        foreach (string environment in new[] { Environments.Development, Environments.Production })
        {
            foreach (string usage in new[] { """{"promptTokenCount":123,"candidatesTokenCount":45,"totalTokenCount":175,"thoughtsTokenCount":7,"cachedContentTokenCount":10}""", "null", """{"input_tokens":"private-user-context","promptTokenCount":-1}""" })
            {
                var body = System.Text.Json.Nodes.JsonNode.Parse("""{"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"{}"}]}}]}""")!;
                body["usageMetadata"] = System.Text.Json.Nodes.JsonNode.Parse(usage);
                var log = new CapturedLogger();
                using var handler = new Handler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(body.ToJsonString()) }));
                using var http = Http(handler);
                await new GeminiLlmClient(http, Options.Create(Settings()), log,
                    new TestEnvironment { EnvironmentName = environment }).GenerateAsync(Request(), default);
                string entries = string.Join('\n', log.Entries);
                if (environment == Environments.Production)
                {
                    Require(log.Entries.Count == 0, "Token diagnostics disabled in Production");
                }
                else
                {
                    Require(entries.Contains("LLM tokens") && entries.Contains("provider=Gemini"),
                        "Provider token usage is logged even when usage is absent");
                    if (usage.Contains("123"))
                    {
                        Require(entries.Contains("input=123") && entries.Contains("output=45") &&
                                entries.Contains("reasoning=7") && entries.Contains("cachedInput=10"),
                            "Actual token counters and breakdown are mapped");
                    }
                    Require(!entries.Contains("private-user-context"), "Malformed telemetry cannot leak content");
                }
            }
        }
    }

    private static async Task SafeDiagnostics()
    {
        foreach ((string body, string expected) in new[]
            {
                (Error("INVALID_ARGUMENT", "Response schema is too complex. " + Secret + Prompt + Context),
                    "Response schema exceeds provider complexity limits."),
                (Error("INVALID_ARGUMENT", "Unknown name \"uniqueItems\". " + Secret),
                    "Unsupported request field: uniqueItems."),
                (Error("UNAVAILABLE", "High demand. " + Context), "Provider is temporarily overloaded."),
                (Error("UNRECOGNIZED-" + Secret, Secret + Prompt + Context + "\nInjected log"),
                    "Provider rejected the request."),
                ("not JSON " + Secret, "Provider error details are unavailable."),
                (new string('x', 20 * 1024), "Provider error details are unavailable."),
            })
        {
            var log = new CapturedLogger();
            using var handler = new Handler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.BadRequest)
            {
                Content = new StringContent(body),
            }));
            using var http = Http(handler);
            await ExpectFailure(new GeminiLlmClient(http, Options.Create(Settings()), log, new TestEnvironment()),
                LlmFailure.ProviderRejected);
            string entries = string.Join('\n', log.Entries);
            Require(entries.Contains("gemini-2.5-flash") && entries.Contains("400") && entries.Contains(expected),
                "Useful sanitized diagnostic");
            Require(
                !entries.Contains(Secret) && !entries.Contains(Prompt) && !entries.Contains(Context) &&
                !entries.Contains("Injected log"), "No sensitive or arbitrary provider text in logs");
            Require(log.Exceptions.All(error => error is null), "Original exceptions are not logged");
        }

        using (var slowHandler = new Handler((_, _) => Task.FromResult(
            new HttpResponseMessage(HttpStatusCode.BadRequest)
            {
                Content = new StreamContent(new SlowStream()),
            })))
        using (var slowHttp = Http(slowHandler))
        {
            await ExpectFailure(new GeminiLlmClient(slowHttp, Options.Create(Settings()), new CapturedLogger(),
                new TestEnvironment()), LlmFailure.ProviderRejected);
        }

        var productionLog = new CapturedLogger();
        using var productionHandler = new Handler((_, _) => Task.FromResult(
            new HttpResponseMessage(HttpStatusCode.BadRequest)
            {
                Content = new StreamContent(new UnreadableStream()),
            }));
        using var productionHttp = Http(productionHandler);
        await ExpectFailure(new GeminiLlmClient(productionHttp, Options.Create(Settings()), productionLog,
            new TestEnvironment
            {
                EnvironmentName = Environments.Production,
            }), LlmFailure.ProviderRejected);
        Require(productionLog.Entries.Count == 0, "Production does not read or log error diagnostics");
    }

    private static async Task HttpToProblemDetails()
    {
        var status = HttpStatusCode.BadRequest;
        using var handler = new Handler(async (request, ct) =>
        {
            using var payload = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
            var schema = payload.RootElement.GetProperty("generationConfig").GetProperty("responseJsonSchema");
            var item = schema.GetProperty("properties").GetProperty("items");
            Require(!item.TryGetProperty("maxItems", out _), "Packing wire schema avoids item-count grammar expansion");
            var fields = item.GetProperty("items").GetProperty("properties");
            Require(fields.GetProperty("category").GetProperty("enum").GetArrayLength() == 7,
                "Category enum is serialized as enum");
            Require(fields.GetProperty("quantity").GetProperty("type")[1].GetString() == "null",
                "Nullable quantity remains a JSON Schema type array");
            Require(!fields.GetProperty("destinationRefs").TryGetProperty("maxItems", out _),
                "Packing wire schema avoids nested array bounds");
            return new HttpResponseMessage(status)
            {
                Content = new StringContent(Error("UNAVAILABLE", "High demand. " + Secret + Context)),
            };
        });
        using var http = Http(handler);
        var log = new CapturedLogger();
        var adapter = new GeminiLlmClient(http, Options.Create(Settings()), log, new TestEnvironment());
        await using var app = SmartTripHost.Build(new WebApplicationOptions
        {
            ApplicationName = typeof(SmartTripHost).Assembly.GetName().Name,
            EnvironmentName = Environments.Development,
            Args =
            [
                "--Authentication:Mode=LocalDevelopment",
                "--Server:DevelopmentPort=0",
                "--Server:RequestsPerMinute=100",
                "--DevAccess:Token=diagnostic-test-token",
            ],
        }, services => services.AddSingleton<ILlmClient>(adapter));
        await app.StartAsync();
        using var client = new HttpClient
        {
            BaseAddress = new Uri(app.Urls.Single()),
        };
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", "diagnostic-test-token");
        foreach ((int providerStatus, int expectedStatus, string code) in new[]
            {
                (400, 502, "llm_provider_rejected"),
                (401, 502, "llm_provider_rejected"),
                (429, 503, "llm_quota_exceeded"),
                (503, 503, "llm_unavailable"),
                (504, 504, "llm_timeout"),
            })
        {
            status = (HttpStatusCode)providerStatus;
            using var response = await client.PostAsJsonAsync("/api/v1/ai/packing-list", new
            {
                language = "uk", durationDays = 5,
            });
            string text = await response.Content.ReadAsStringAsync();
            using var problem = JsonDocument.Parse(text);
            Require(
                (int)response.StatusCode == expectedStatus &&
                problem.RootElement.GetProperty("code").GetString() == code,
                "HTTP status drives mapping, not untrusted error.status");
            Require(
                problem.RootElement.TryGetProperty("traceId", out _) && !text.Contains(Secret) &&
                !text.Contains(Context) && !text.Contains("High demand"), "Public Problem Details remains safe");
        }
    }

    private static string Error(string code, string message)
    {
        return JsonSerializer.Serialize(new
        {
            error = new
            {
                status = code, message,
            },
        });
    }

    private static GeminiOptions Settings()
    {
        return new GeminiOptions
        {
            ApiKey = Secret, Model = "gemini-2.5-flash",
        };
    }

    private static HttpClient Http(HttpMessageHandler handler)
    {
        return new HttpClient(handler)
        {
            BaseAddress = new Uri("https://generativelanguage.googleapis.com/v1beta/"),
        };
    }

    private static async Task ExpectFailure(ILlmClient client, LlmFailure expected)
    {
        try
        {
            await client.GenerateAsync(Request(), default(CancellationToken));
        }
        catch (LlmException error)
        {
            Require(error.Failure == expected, "Diagnostics preserves original failure");
            return;
        }

        throw new InvalidOperationException("Expected provider rejection");
    }

    private static void Require(bool condition, string description)
    {
        if (!condition)
        {
            throw new InvalidOperationException(description);
        }
    }

    private sealed class Handler(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send)
        : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            return send(request, cancellationToken);
        }
    }

    private sealed class CapturedLogger : ILogger<GeminiLlmClient>
    {
        public List<string> Entries { get; } = [];
        public List<Exception?> Exceptions { get; } = [];

        public IDisposable? BeginScope<TState>(TState state) where TState : notnull
        {
            return null;
        }

        public bool IsEnabled(LogLevel logLevel)
        {
            return true;
        }

        public void Log<TState>(
            LogLevel logLevel,
            EventId eventId,
            TState state,
            Exception? exception,
            Func<TState, Exception?, string> formatter)
        {
            Entries.Add(formatter(state, exception));
            Exceptions.Add(exception);
        }
    }

    private sealed class TestEnvironment : IHostEnvironment
    {
        public string EnvironmentName { get; set; } = Environments.Development;
        public string ApplicationName { get; set; } = "GeminiChecks";
        public string ContentRootPath { get; set; } = "/tmp";
        public IFileProvider ContentRootFileProvider { get; set; } = new NullFileProvider();
    }

    private sealed class SlowStream : MemoryStream
    {
        public override bool CanSeek => false;

        public override async ValueTask<int> ReadAsync(
            Memory<byte> buffer,
            CancellationToken cancellationToken = default)
        {
            await Task.Delay(Timeout.InfiniteTimeSpan, cancellationToken);
            return 0;
        }
    }

    private sealed class UnreadableStream : MemoryStream
    {
        public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default)
        {
            throw new InvalidOperationException("Production diagnostics must not read this body.");
        }
    }
}
