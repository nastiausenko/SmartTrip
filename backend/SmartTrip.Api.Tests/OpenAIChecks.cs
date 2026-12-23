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

internal static class OpenAIChecks
{
    private const string Key = "test-openai-private-key";
    private const string Context = "synthetic-private-context";

    private const string ValidItems =
        """{"items":[{"name":"Shirt","category":"Clothing","quantity":null,"note":null,"destinationRefs":[]}]}""";

    public static async Task RunAsync()
    {
        await ConfigurationIsolation();
        await ResponseValidation();
        await TransportFailures();
        await Diagnostics();
        await TokenUsage();
        await PackingEndpoint();
        Console.WriteLine(
            "OpenAI checks passed: provider/key isolation, Responses payload, strict packing schema, refusal/incomplete/invalid results, HTTP errors, timeout/cancellation, safe diagnostics and endpoint validation. Stub HTTP only.");
    }

    private static OpenAIOptions Settings(double timeout = 20)
    {
        return new OpenAIOptions
        {
            ApiKey = Key, TimeoutSeconds = timeout,
        };
    }

    private static LlmRequest Request()
    {
        return new LlmRequest
        {
            SystemInstruction = "Synthetic server instruction",
            Context = JsonSerializer.SerializeToElement(new
            {
                input = Context,
            }),
            ResponseSchema = JsonSerializer.SerializeToElement(new
            {
                type = "object",
                additionalProperties = false,
                properties = new
                {
                    ok = new
                    {
                        type = "boolean",
                    },
                },
                required = Array.Empty<string>(),
            }),
        };
    }

    private static string Completed(string text)
    {
        return JsonSerializer.Serialize(new
        {
            status = "completed",
            output = new object[]
            {
                new
                {
                    type = "reasoning",
                },
                new
                {
                    type = "message",
                    role = "assistant",
                    status = "completed",
                    content = new[]
                    {
                        new
                        {
                            type = "output_text", text,
                        },
                    },
                },
            },
        });
    }

    private static HttpResponseMessage Response(string body, int status = 200)
    {
        return new HttpResponseMessage((HttpStatusCode)status)
        {
            Content = new StringContent(body),
        };
    }

    private static HttpClient Http(HttpMessageHandler handler)
    {
        return new HttpClient(handler)
        {
            BaseAddress = new Uri("https://api.openai.com/v1/"),
        };
    }

    private static async Task ConfigurationIsolation()
    {
        using var provider = Services(new Dictionary<string, string?>
        {
            ["Ai:Provider"] = "OpenAI",
            ["Ai:ApiKey"] = "legacy-gemini-key",
            ["Ai:Model"] = "gemini-2.5-flash",
            ["Ai:Gemini:ApiKey"] = "new-gemini-key",
            ["Ai:Gemini:Model"] = "gemini-4-hydrogen",
        }).BuildServiceProvider();
        var openAI = provider.GetRequiredService<IOptions<OpenAIOptions>>().Value;
        var gemini = provider.GetRequiredService<IOptions<GeminiOptions>>().Value;
        Require(openAI.ApiKey is null && openAI.Model == "gpt-5.4-mini",
            "Legacy Gemini configuration never becomes OpenAI credentials/model");
        Require(gemini.ApiKey == "new-gemini-key" && gemini.Model == "gemini-4-hydrogen",
            "Explicit Gemini settings override legacy keys");
        Require(provider.GetRequiredService<ILlmClient>() is OpenAILlmClient, "OpenAI selected through DI");
        await Expect(
            () => provider.GetRequiredService<ILlmClient>().GenerateAsync(Request(), default(CancellationToken)),
            LlmFailure.NotConfigured);
        using var invalid = Services(new Dictionary<string, string?>
        {
            ["Ai:Provider"] = "unknown",
        }).BuildServiceProvider();
        try
        {
            _ = invalid.GetRequiredService<ILlmClient>();
            throw new InvalidOperationException("Unknown provider must fail");
        }
        catch (OptionsValidationException)
        {
        }

        using var geminiProvider = Services(new Dictionary<string, string?>
        {
            ["Ai:Provider"] = "Gemini",
        }).BuildServiceProvider();
        Require(geminiProvider.GetRequiredService<ILlmClient>() is GeminiLlmClient, "Gemini remains selectable");
    }

    private static ServiceCollection Services(Dictionary<string, string?> values)
    {
        var services = new ServiceCollection();
        services.AddLogging();
        services.AddSingleton<IConfiguration>(new ConfigurationBuilder().AddInMemoryCollection(values).Build());
        services.AddLlmClient();
        // Guard both providers against accidental real requests, including an unintended fallback.
        services.AddHttpClient<OpenAILlmClient>().ConfigurePrimaryHttpMessageHandler(() =>
            new Handler((_, _) => throw new InvalidOperationException("Unexpected OpenAI network call")));
        services.AddHttpClient<GeminiLlmClient>().ConfigurePrimaryHttpMessageHandler(() =>
            new Handler((_, _) => throw new InvalidOperationException("Unexpected Gemini network call")));
        return services;
    }

    private static async Task ResponseValidation()
    {
        using var validHandler = new Handler(async (message, ct) =>
        {
            Require(
                message.Method == HttpMethod.Post &&
                message.RequestUri?.AbsoluteUri == "https://api.openai.com/v1/responses", "Responses endpoint");
            Require(
                message.Headers.Authorization?.Scheme == "Bearer" && message.Headers.Authorization.Parameter == Key &&
                !message.Headers.Contains("x-goog-api-key"), "OpenAI-only authorization");
            Require(message.Content?.Headers.ContentType?.MediaType == "application/json", "JSON Content-Type");
            using var body = JsonDocument.Parse(await message.Content!.ReadAsStringAsync(ct));
            var root = body.RootElement;
            Require(root.GetProperty("model").GetString() == "gpt-5.4-mini" && !root.GetProperty("store").GetBoolean(),
                "Model and store=false");
            Require(
                root.GetProperty("instructions").GetString() == Request().SystemInstruction &&
                root.GetProperty("input")[0].GetProperty("content").GetString() == Request().Context.GetRawText(),
                "Instructions separate from serialized context");
            Require(root.GetProperty("max_output_tokens").GetInt32() == 4096 && !root.TryGetProperty("tools", out _),
                "Token budget, no tools");
            var format = root.GetProperty("text").GetProperty("format");
            Require(
                format.GetProperty("type").GetString() == "json_schema" && format.GetProperty("strict").GetBoolean(),
                "Strict Structured Outputs, not JSON mode");
            var schema = format.GetProperty("schema");
            Require(
                schema.GetProperty("required")[0].GetString() == "ok" &&
                schema.GetProperty("properties").GetProperty("ok").GetProperty("type")[1].GetString() == "null",
                "Optional fields become required nullable fields");
            return Response(Completed("{\"ok\":true}"));
        });
        using var validHttp = Http(validHandler);
        var request = Request();
        string originalSchema = request.ResponseSchema.GetRawText();
        var result =
            await new OpenAILlmClient(validHttp, Options.Create(Settings())).GenerateAsync(request,
                default(CancellationToken));
        Require(result.GetProperty("ok").GetBoolean() && request.ResponseSchema.GetRawText() == originalSchema,
            "Response parsed and original schema unchanged");
        Require(validHandler.Calls == 1, "Single successful request");

        foreach ((string body, var failure) in new[]
            {
                ("", LlmFailure.InvalidResponse),
                ("not json", LlmFailure.InvalidResponse),
                ("null", LlmFailure.InvalidResponse),
                ("{}", LlmFailure.InvalidResponse),
                (Completed(""), LlmFailure.InvalidResponse),
                (Completed("{"), LlmFailure.InvalidResponse),
                (Completed("null"), LlmFailure.InvalidResponse),
                ("""{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output":[]}""",
                    LlmFailure.IncompleteResponse),
                ("""{"status":"incomplete","incomplete_details":{"reason":"content_filter"}}""", LlmFailure.Refused),
                ("""{"status":"completed","output":[{"type":"message","role":"assistant","status":"completed","content":[{"type":"refusal","refusal":"private refusal text"}]}]}""",
                    LlmFailure.Refused),
                ("""{"status":"completed","output":[{"type":"function_call"}]}""", LlmFailure.InvalidResponse),
                ("""{"status":"completed","output":[null]}""", LlmFailure.InvalidResponse),
                ("""{"status":"completed","output":[]}""", LlmFailure.InvalidResponse),
                ("""{"status":"failed","error":{"code":"server_error","message":"private"}}""", LlmFailure.Unavailable),
            })
        {
            using var handler = new Handler((_, _) => Task.FromResult(Response(body)));
            using var http = Http(handler);
            await Expect(
                () => new OpenAILlmClient(http, Options.Create(Settings())).GenerateAsync(Request(),
                    default(CancellationToken)), failure);
            Require(handler.Calls == 1, "No retries after an invalid or refused response");
        }
    }

    private static async Task TransportFailures()
    {
        foreach ((int status, var failure) in new[]
            {
                (400, LlmFailure.ProviderRejected),
                (401, LlmFailure.ProviderRejected),
                (403, LlmFailure.ProviderRejected),
                (429, LlmFailure.QuotaExceeded),
                (500, LlmFailure.Unavailable),
                (503, LlmFailure.Unavailable),
                (504, LlmFailure.Timeout),
            })
        {
            using var handler = new Handler((_, _) =>
            {
                var response = Response("private provider error", status);
                response.Headers.RetryAfter = new RetryConditionHeaderValue(TimeSpan.FromSeconds(3));
                return Task.FromResult(response);
            });
            using var http = Http(handler);
            var error = await Expect(
                () => new OpenAILlmClient(http, Options.Create(Settings())).GenerateAsync(Request(),
                    default(CancellationToken)), failure);
            Require(error.RetryAfter == TimeSpan.FromSeconds(3) && error.InnerException is null && handler.Calls == 1,
                "Shared failure mapping and Retry-After, no retries or raw exception");
        }

        using var waiting = new Handler(async (_, ct) =>
        {
            await Task.Delay(Timeout.InfiniteTimeSpan, ct);
            return Response(Completed("{}"));
        });
        using var waitingHttp = Http(waiting);
        await Expect(
            () => new OpenAILlmClient(waitingHttp, Options.Create(Settings(0.05))).GenerateAsync(Request(),
                default(CancellationToken)), LlmFailure.Timeout);
        using var cancellation = new CancellationTokenSource(TimeSpan.FromMilliseconds(50));
        try
        {
            await new OpenAILlmClient(waitingHttp, Options.Create(Settings())).GenerateAsync(Request(),
                cancellation.Token);
            throw new InvalidOperationException("Expected cancellation");
        }
        catch (OperationCanceledException error)
        {
            Require(error.CancellationToken == cancellation.Token, "Caller cancellation is distinct from timeout");
        }

        using var bodyWait = new Handler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = new StreamContent(new WaitingStream()),
        }));
        using var bodyHttp = Http(bodyWait);
        await Expect(
            () => new OpenAILlmClient(bodyHttp, Options.Create(Settings(0.05))).GenerateAsync(Request(),
                default(CancellationToken)), LlmFailure.Timeout);
        using var oversized = new Handler((_, _) => Task.FromResult(Response(new string('x', 1024 * 1024 + 1))));
        using var largeHttp = Http(oversized);
        await Expect(
            () => new OpenAILlmClient(largeHttp, Options.Create(Settings())).GenerateAsync(Request(),
                default(CancellationToken)), LlmFailure.InvalidResponse);
        using var network = new Handler((_, _) => throw new HttpRequestException("private network details"));
        using var networkHttp = Http(network);
        await Expect(
            () => new OpenAILlmClient(networkHttp, Options.Create(Settings())).GenerateAsync(Request(),
                default(CancellationToken)), LlmFailure.Unavailable);
    }

    private static async Task TokenUsage()
    {
        foreach (string environment in new[] { Environments.Development, Environments.Production })
        {
            foreach (string usage in new[] { """{"input_tokens":123,"output_tokens":45,"total_tokens":168,"output_tokens_details":{"reasoning_tokens":7},"input_tokens_details":{"cached_tokens":10}}""", "null", """{"input_tokens":"private-user-context","promptTokenCount":-1}""" })
            {
                var body = System.Text.Json.Nodes.JsonNode.Parse(Completed("{}"))!;
                body["usage"] = System.Text.Json.Nodes.JsonNode.Parse(usage);
                var log = new CapturedLogger();
                using var handler = new Handler((_, _) => Task.FromResult(Response(body.ToJsonString())));
                using var http = Http(handler);
                await new OpenAILlmClient(http, Options.Create(Settings()), log,
                    new TestEnvironment { EnvironmentName = environment }).GenerateAsync(Request(), default);
                string entries = string.Join('\n', log.Entries);
                if (environment == Environments.Production)
                {
                    Require(log.Entries.Count == 0, "Token diagnostics disabled in Production");
                }
                else
                {
                    Require(entries.Contains("LLM tokens") && entries.Contains("provider=OpenAI"),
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

    private static async Task Diagnostics()
    {
        foreach (string environment in new[]
            {
                Environments.Development,
                Environments.Production,
            })
        {
            var logger = new CapturedLogger();
            using var handler = new Handler((_, _) => Task.FromResult(Response(JsonSerializer.Serialize(new
            {
                error = new
                {
                    code = "invalid_json_schema",
                    message = Key + Context + "\nInjected log",
                    type = "invalid_request_error",
                },
            }), 400)));
            using var http = Http(handler);
            await Expect(() => new OpenAILlmClient(http, Options.Create(Settings()), logger,
                new TestEnvironment
                {
                    EnvironmentName = environment,
                }).GenerateAsync(Request(), default(CancellationToken)), LlmFailure.ProviderRejected);
            string log = string.Join('\n', logger.Entries);
            Require(!log.Contains(Key) && !log.Contains(Context) && !log.Contains("Injected log"),
                "No raw provider message, context or credentials in logs");
            Require(
                environment == Environments.Development
                    ? log.Contains("invalid_json_schema") && log.Contains("400")
                    : logger.Entries.Count == 0, "Development-only safe diagnostics");
        }
    }

    private static async Task PackingEndpoint()
    {
        string reply = Completed(ValidItems);
        int status = 200;
        int calls = 0;
        int geminiCalls = 0;
        await using var app = SmartTripHost.Build(new WebApplicationOptions
        {
            ApplicationName = typeof(SmartTripHost).Assembly.GetName().Name,
            EnvironmentName = Environments.Development,
            Args =
            [
                "--Authentication:Mode=LocalDevelopment",
                "--Server:DevelopmentPort=0",
                "--Server:RequestsPerMinute=100",
                "--Ai:Provider=OpenAI",
                $"--Ai:OpenAI:ApiKey={Key}",
                "--Ai:OpenAI:Model=gpt-5.4-mini",
                "--DevAccess:Token=openai-test-token",
            ],
        }, services =>
        {
            services.AddHttpClient<OpenAILlmClient>().ConfigurePrimaryHttpMessageHandler(() =>
                new Handler(async (request, ct) =>
                {
                    calls++;
                    Require(request.Headers.Authorization?.Parameter == Key, "DI uses separate OpenAI key");
                    using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
                    var schema = body.RootElement.GetProperty("text").GetProperty("format").GetProperty("schema");
                    var item = schema.GetProperty("properties").GetProperty("items").GetProperty("items");
                    Require(
                        !schema.GetProperty("additionalProperties").GetBoolean() &&
                        !item.GetProperty("additionalProperties").GetBoolean(), "Closed strict objects");
                    Require(
                        item.GetProperty("required").GetArrayLength() == 5 &&
                        item.GetProperty("properties").GetProperty("quantity").GetProperty("type")[1].GetString() ==
                        "null", "Packing optional fields required but nullable for OpenAI");
                    Require(
                        item.GetProperty("properties").GetProperty("category").GetProperty("enum").GetArrayLength() ==
                        7, "Packing categories preserved");
                    return Response(reply, status);
                }));
            services.AddHttpClient<GeminiLlmClient>().ConfigurePrimaryHttpMessageHandler(() => new Handler((_, _) =>
            {
                geminiCalls++;
                throw new InvalidOperationException("No Gemini fallback is permitted");
            }));
        });
        await app.StartAsync();
        using var client = new HttpClient
        {
            BaseAddress = new Uri(app.Urls.Single()),
        };
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", "openai-test-token");
        using var valid = await client.PostAsJsonAsync("/api/v1/ai/packing-list", new
        {
            language = "uk", durationDays = 5,
        });
        Require(valid.StatusCode == HttpStatusCode.OK,
            "Packing endpoint works through selected OpenAI typed client with stub HTTP");
        reply = Completed(
            """{"items":[{"name":"Shirt","category":"Clothing","quantity":null,"note":null,"destinationRefs":["foreign"]}]}""");
        using var invalid = await client.PostAsJsonAsync("/api/v1/ai/packing-list", new
        {
            language = "uk", durationDays = 5,
        });
        await Problem(invalid, 502, "llm_invalid_response");
        status = 503;
        using var unavailable = await client.PostAsJsonAsync("/api/v1/ai/packing-list", new
        {
            language = "uk", durationDays = 5,
        });
        await Problem(unavailable, 503, "llm_unavailable");
        Require(calls == 3 && geminiCalls == 0, "No automatic retries or cross-provider fallback");
    }

    private static async Task Problem(HttpResponseMessage response, int status, string code)
    {
        using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        Require(
            (int)response.StatusCode == status && json.RootElement.GetProperty("code").GetString() == code &&
            json.RootElement.TryGetProperty("traceId", out _), "Existing Problem Details contract");
    }

    private static async Task<LlmException> Expect(Func<Task<JsonElement>> action, LlmFailure failure)
    {
        try
        {
            await action();
        }
        catch (LlmException error)
        {
            Require(error.Failure == failure, $"Expected {failure}, got {error.Failure}");
            return error;
        }

        throw new InvalidOperationException("Expected LLM error");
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
        public int Calls { get; private set; }

        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            Calls++;
            return send(request, cancellationToken);
        }
    }

    private sealed class WaitingStream : MemoryStream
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

    private sealed class CapturedLogger : ILogger<OpenAILlmClient>
    {
        public List<string> Entries { get; } = [];

        public IDisposable? BeginScope<TState>(TState state) where TState : notnull
        {
            return null;
        }

        public bool IsEnabled(LogLevel level)
        {
            return true;
        }

        public void Log<TState>(
            LogLevel level,
            EventId id,
            TState state,
            Exception? exception,
            Func<TState, Exception?, string> formatter)
        {
            Require(exception is null, "No provider exceptions logged");
            Entries.Add(formatter(state, exception));
        }
    }

    private sealed class TestEnvironment : IHostEnvironment
    {
        public string EnvironmentName { get; set; } = Environments.Development;
        public string ApplicationName { get; set; } = "OpenAIChecks";
        public string ContentRootPath { get; set; } = "/tmp";
        public IFileProvider ContentRootFileProvider { get; set; } = new NullFileProvider();
    }
}
