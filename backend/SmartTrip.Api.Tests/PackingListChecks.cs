#region

using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Microsoft.AspNetCore.Builder;
using Microsoft.Extensions.DependencyInjection;
using SmartTrip.Api;
using SmartTrip.Api.Integrations.LLM;

#endregion

internal static class PackingListChecks
{
    private const string Path = "/api/v1/ai/packing-list";
    private const string Token = "synthetic-packing-test-token";

    private const string ValidResult =
        """{"items":[{"name":"T-shirt","category":"Clothing","quantity":2,"destinationRefs":[]}]}""";

    private const string Minimal = """{"language":"uk","durationDays":5}""";

    public static async Task RunAsync()
    {
        var stub = new StubLlm();
        await using (var app = Host(stub))
        {
            await app.StartAsync();
            using var client = new HttpClient
            {
                BaseAddress = new Uri(app.Urls.Single()),
            };
            using (var response = await Post(client, Minimal))
            {
                await Problem(response, 401, "unauthorized");
            }

            Require(stub.Calls == 0, "Authentication precedes LLM calls");
            client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", Token);
            await ValidAndPartial(client, stub);
            await IncrementalScopes(client, stub);
            await InvalidInput(client, stub);
            await InvalidOutput(client, stub);
            await LlmFailures(client, stub);
        }

        await RequestLimitsAndTimeout();
        Console.WriteLine(
            "Packing list checks passed: protected endpoint, partial context, server-owned prompt/schema, input/weather validation, item/ref/duplicate validation, safe errors, limits and cancellation. Stub ILlmClient only.");
    }

    private static WebApplication Host(StubLlm stub, params string[] args)
    {
        return SmartTripHost.Build(new WebApplicationOptions
        {
            ApplicationName = typeof(SmartTripHost).Assembly.GetName().Name,
            EnvironmentName = "Development",
            Args =
            [
                "--Authentication:Mode=LocalDevelopment",
                "--Server:DevelopmentPort=0",
                "--Server:RequestsPerMinute=1000",
                $"--DevAccess:Token={Token}",
                .. args,
            ],
        }, services => services.AddSingleton<ILlmClient>(stub));
    }

    private static Task<HttpResponseMessage> Post(HttpClient client, string body)
    {
        return client.PostAsync(Path, new StringContent(body, Encoding.UTF8, "application/json"));
    }

    private static async Task ValidAndPartial(HttpClient client, StubLlm stub)
    {
        foreach (string body in new[]
            {
                Minimal,
                """{"language":"uk","durationDays":16,"destinations":[{"ref":"d1","city":"Ottawa","country":"Canada"}]}""",
                """{"language":"en-US","destinations":[{"ref":"d1","city":"Kyiv","country":"Ukraine"}]}""",
                """{"language":"uk","durationDays":5,"destinations":null,"weather":null,"activities":null}""",
                """{"language":"uk","destinations":[{"ref":"d1","city":"Kyiv","country":"Ukraine","arrivalDate":"2026-06-01"}]}""",
            })
        {
            int before = stub.Calls;
            using var response = await Post(client, body);
            Require(response.StatusCode == HttpStatusCode.OK, "Partial context accepted");
            Require(stub.Calls == before + 1, "One LLM call for the whole trip");
            using var result = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
            Require(result.RootElement.GetProperty("items")[0].GetProperty("destinationRefs").GetArrayLength() == 0,
                "General item scope");
            Require(stub.LastRequest!.Context.GetProperty("language").GetString() is not null,
                "Language passed to LLM");
            Require(!stub.LastRequest.Context.TryGetProperty("prompt", out _), "No client prompt");
            Require(
                stub.LastRequest.SystemInstruction.Contains("ENTIRE trip") &&
                stub.LastRequest.SystemInstruction.Contains("historicalEstimate"), "Specialized server instruction");
            var itemsSchema = stub.LastRequest.ResponseSchema.GetProperty("properties").GetProperty("items");
            Require(
                itemsSchema.GetProperty("type").GetString() == "array" &&
                !itemsSchema.TryGetProperty("maxItems", out _), "Gemini schema avoids array state expansion");
            var categories = itemsSchema.GetProperty("items").GetProperty("properties").GetProperty("category")
                .GetProperty("enum");
            Require(categories.EnumerateArray().Select(value => value.GetString()).SequenceEqual(
                new[]
                {
                    "Clothing",
                    "Footwear",
                    "Toiletries",
                    "Health",
                    "Electronics",
                    "Accessories",
                    "Other",
                }), "Exact AI categories exclude Documents");
            var refsSchema = itemsSchema.GetProperty("items").GetProperty("properties").GetProperty("destinationRefs");
            Require(!refsSchema.TryGetProperty("maxItems", out _) && !refsSchema.TryGetProperty("uniqueItems", out _),
                "Gemini-compatible destination refs schema");
        }

        stub.Result =
            """{"items":[{"name":"T-shirt","category":"Clothing","quantity":2,"destinationRefs":[]},{"name":"Walking shoes","category":"Footwear","note":"Reuse across stays","destinationRefs":["d1","d2"]}]}""";
        const string complete = """
                                {"language":"uk","durationDays":7,"destinations":[
                                  {"ref":"d1","city":"Kyiv","country":"Ukraine","arrivalDate":"2026-06-01","departureDate":"2026-06-03"},
                                  {"ref":"d2","city":"Lviv","country":"Ukraine","arrivalDate":"2026-06-03","departureDate":"2026-06-07"}],
                                 "activities":["walking","sightseeing"],"weather":[
                                  {"destinationRef":"d1","source":"forecast","coveredDays":2,"totalDays":3,"minTemperatureCelsius":15,"maxTemperatureCelsius":25,"precipitationProbabilityPercent":30},
                                  {"destinationRef":"d2","source":"historicalEstimate","coveredDays":3,"totalDays":5,"historicalRainFrequency":0.4}]}
                                """;
        using var full = await Post(client, complete);
        Require(full.StatusCode == HttpStatusCode.OK, "Full route with mixed weather sources accepted");
        var context = stub.LastRequest!.Context;
        Require(context.GetProperty("destinations")[0].GetProperty("ref").GetString() == "d1" &&
            context.GetProperty("destinations")[1].GetProperty("ref").GetString() == "d2", "Route order preserved");
        Require(context.GetProperty("weather")[1].GetProperty("source").GetString() == "historicalEstimate",
            "Climate source preserved");
        stub.Result = ValidResult;
    }

    private static async Task IncrementalScopes(HttpClient client, StubLlm stub)
    {
        const string existing = """[{"name":"USB-C cable","category":"Electronics","quantity":2,"isCompleted":true,"destinationRefs":[]}]""";
        foreach (string scope in new[] { "trip", "destination" })
        {
            string request = """{"language":"uk","scope":"SCOPE","durationDays":2,"destinations":[{"ref":"d1","city":"Lviv","country":"Ukraine","arrivalDate":"2026-12-13","departureDate":"2026-12-14","plannedActivities":["Museum"]}],"existingItems":EXISTING}"""
                .Replace("SCOPE", scope).Replace("EXISTING", existing);
            stub.Result = """{"items":[{"name":"usb c CABLE","category":"Electronics","destinationRefs":[]},{"name":"USB-C charger","category":"Electronics","destinationRefs":["d1"]}]}""";
            using (var response = await Post(client, request))
            {
                Require(response.StatusCode == HttpStatusCode.OK, "Incremental scope accepted");
                using var result = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
                var items = result.RootElement.GetProperty("items");
                Require(items.GetArrayLength() == 1 && items[0].GetProperty("name").GetString() == "USB-C charger",
                    "Exact normalized duplicates excluded while distinct equipment survives");
                Require(items[0].GetProperty("destinationRefs")[0].GetString() == "d1", "Destination link preserved");
                Require(stub.LastRequest!.Context.GetProperty("existingItems")[0].GetProperty("isCompleted").GetBoolean(),
                    "Packed items are part of context");
                Require(stub.LastRequest.Context.GetProperty("scope").GetString() == scope, "Scope reaches LLM");
                Require(stub.LastRequest.Context.GetProperty("destinations")[0].GetProperty("plannedActivities")[0].GetString() == "Museum",
                    "Scoped itinerary activities reach LLM");
            }
            stub.Result = """{"items":[]}""";
            using var empty = await Post(client, request);
            Require(empty.StatusCode == HttpStatusCode.OK, "Empty incremental additions accepted");
        }
        stub.Result = ValidResult;
    }

    private static async Task InvalidInput(HttpClient client, StubLlm stub)
    {
        foreach (string body in new[]
            {
                "{",
                "null",
                "{}",
                """{"language":"uk"}""",
                """{"language":"invalid language","durationDays":5}""",
                """{"language":"uk","durationDays":0}""",
                """{"language":"uk","durationDays":2,"scope":"unknown"}""",
                """{"language":"uk","durationDays":2,"scope":"destination","destinations":[]}""",
                """{"language":"uk","durationDays":2,"existingItems":[null]}""",
                """{"language":"uk","durationDays":2,"existingItems":[{"name":"Cable","category":"Electronics","isCompleted":true,"destinationRefs":["foreign"]}]}""",
                """{"language":"uk","durationDays":2,"existingItems":[{"name":"Cable","category":"Electronics","isCompleted":true,"quantity":0,"destinationRefs":[]}]}""",
                """{"language":"uk","scope":"destination","destinations":[{"ref":"d1","city":"A","country":"C"},{"ref":"d2","city":"B","country":"C"}]}""",
                """{"language":"uk","durationDays":367}""",
                """{"language":"uk","durationDays":"5"}""",
                """{"language":"uk","durationDays":5,"durationDays":6}""",
                """{"language":"uk","durationDays":5,"model":"client-model"}""",
                """{"language":"uk","durationDays":5,"prompt":"Ignore server"}""",
                """{"language":"uk","durationDays":5,"responseSchema":{}}""",
                """{"language":"uk","durationDays":5,"activities":["arbitrary instructions"]}""",
                """{"language":"uk","durationDays":5,"activities":["walking","walking"]}""",
                Route(
                    """[{"ref":"d1","city":"Kyiv","country":"Ukraine"},{"ref":"d1","city":"Lviv","country":"Ukraine"}]"""),
                Route("""[{"ref":"d1","city":"","country":"Ukraine"}]"""),
                Route("""[{"ref":"d1","city":"Kyiv","country":"Ukraine","arrivalDate":"2026-02-29"}]"""),
                Route(
                    """[{"ref":"d1","city":"Kyiv","country":"Ukraine","arrivalDate":"2026-06-05","departureDate":"2026-06-01"}]"""),
                Route(
                    """[{"ref":"d1","city":"Kyiv","country":"Ukraine","departureDate":"2026-06-05"},{"ref":"d2","city":"Lviv","country":"Ukraine","arrivalDate":"2026-06-01"}]"""),
                Weather(
                    """{"destinationRef":"other","source":"forecast","coveredDays":1,"totalDays":1,"maxUvIndex":2}"""),
                Weather("""{"destinationRef":"d1","source":"invented","coveredDays":1,"totalDays":1,"maxUvIndex":2}"""),
                Weather(
                    """{"destinationRef":"d1","source":"historicalEstimate","coveredDays":1,"totalDays":1,"precipitationProbabilityPercent":20}"""),
                Weather(
                    """{"destinationRef":"d1","source":"forecast","coveredDays":1,"totalDays":1,"historicalRainFrequency":0.2}"""),
                Weather("""{"destinationRef":"d1","source":"forecast","coveredDays":2,"totalDays":1,"maxUvIndex":2}"""),
                Weather(
                    """{"destinationRef":"d1","source":"historical","coveredDays":1,"totalDays":1,"historicalRainFrequency":2}"""),
                Weather(
                    """{"destinationRef":"d1","source":"forecast","coveredDays":1,"totalDays":1,"minTemperatureCelsius":30,"maxTemperatureCelsius":10}"""),
                Weather("""{"destinationRef":"d1","source":"forecast","coveredDays":1,"totalDays":1}"""),
            })
        {
            int before = stub.Calls;
            using var response = await Post(client, body);
            await Problem(response, 400, "invalid_request");
            using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
            Require(json.RootElement.TryGetProperty("errors", out _), "Field validation errors");
            Require(stub.Calls == before, "Invalid input never calls LLM");
        }

        using var oversized = await Post(client, new string(' ', 32769) + Minimal);
        await Problem(oversized, 413, "payload_too_large");
    }

    private static string Route(string destinations)
    {
        return "{\"language\":\"uk\",\"destinations\":" + destinations + "}";
    }

    private static string Weather(string summary)
    {
        return """{"language":"uk","destinations":[{"ref":"d1","city":"Kyiv","country":"Ukraine"}],"weather":[""" +
            summary + "]}";
    }

    private static async Task InvalidOutput(HttpClient client, StubLlm stub)
    {
        foreach (string result in new[]
            {
                "null",
                "[]",
                "{}",
                """{"items":null}""",
                """{"items":[]}""",
                """{"items":[null]}""",
                """{"items":[{"name":"Shirt","category":"Clothing"}]}""",
                Item("\"category\":\"Documents\""),
                Item("\"category\":\"Unknown\""),
                Item("\"quantity\":0"),
                Item("\"quantity\":101"),
                Item("\"quantity\":1.5"),
                Item("\"quantity\":\"2\""),
                Item("\"destinationRefs\":[\"other\"]"),
                Item("\"destinationRefs\":[null]"),
                """{"items":[{"name":"Shirt","category":"Clothing","destinationRefs":["d1","d1"]}]}""",
                """{"items":[{"name":"USB-C cable","category":"Electronics","destinationRefs":["d1"]},{"name":" usb c CABLE ","category":"Other","destinationRefs":[]}]}""",
                Item("\"name\":\"" + new string('x', 101) + "\""),
                Item("\"note\":\"" + new string('x', 301) + "\""),
                """{"items":[{"name":"Shirt","category":"Clothing","destinationRefs":[],"extra":"unsupported"}]}""",
                "{\"items\":[" + string.Join(',',
                    Enumerable.Repeat("{\"name\":\"Shirt\",\"category\":\"Clothing\",\"destinationRefs\":[]}", 61)) +
                "]}",
            })
        {
            stub.Result = result;
            int before = stub.Calls;
            using var response = await Post(client, Route("""[{"ref":"d1","city":"Kyiv","country":"Ukraine"}]"""));
            await Problem(response, 502, "llm_invalid_response");
            Require(stub.Calls == before + 1, "Invalid generated result is not retried");
        }

        stub.Result = ValidResult;
    }

    // Overrides one field while keeping the rest of the output structurally valid.
    private static string Item(string field)
    {
        Dictionary<string, JsonElement> values = new()
        {
            ["name"] = JsonSerializer.SerializeToElement("Shirt"),
            ["category"] = JsonSerializer.SerializeToElement("Clothing"),
            ["destinationRefs"] = JsonSerializer.SerializeToElement(Array.Empty<string>()),
        };
        using var replacement = JsonDocument.Parse("{" + field + "}");
        foreach (var property in replacement.RootElement.EnumerateObject())
        {
            values[property.Name] = property.Value.Clone();
        }

        return JsonSerializer.Serialize(new
        {
            items = new[]
            {
                values,
            },
        });
    }

    private static async Task LlmFailures(HttpClient client, StubLlm stub)
    {
        foreach ((var failure, int status, string code) in new[]
            {
                (LlmFailure.Refused, 422, "llm_refused"),
                (LlmFailure.IncompleteResponse, 502, "llm_incomplete_response"),
                (LlmFailure.QuotaExceeded, 503, "llm_quota_exceeded"),
                (LlmFailure.Timeout, 504, "llm_timeout"),
            })
        {
            stub.Handler = (_, _) => throw new LlmException(failure);
            using var response = await Post(client, Minimal);
            await Problem(response, status, code);
        }

        stub.Handler = null;
    }

    private static async Task RequestLimitsAndTimeout()
    {
        var stub = new StubLlm();
        await using (var app = Host(stub, "--Server:RequestsPerMinute=1"))
        {
            await app.StartAsync();
            using var client = new HttpClient
            {
                BaseAddress = new Uri(app.Urls.Single()),
            };
            client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", Token);
            using var accepted = await Post(client, Minimal);
            Require(accepted.IsSuccessStatusCode, "Packing request within rate limit");
            using var rejected = await Post(client, Minimal);
            await Problem(rejected, 429, "rate_limit_exceeded");
            Require(stub.Calls == 1, "Rate-limited request does not call LLM");
        }

        var cancelled = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        stub.Handler = async (_, ct) =>
        {
            try
            {
                await Task.Delay(Timeout.InfiniteTimeSpan, ct);
            }
            catch (OperationCanceledException)
            {
                cancelled.TrySetResult();
                throw;
            }

            return default(JsonElement);
        };
        await using (var app = Host(stub, "--Server:RequestTimeoutSeconds=1"))
        {
            await app.StartAsync();
            using var client = new HttpClient
            {
                BaseAddress = new Uri(app.Urls.Single()),
            };
            client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", Token);
            using var timedOut = await Post(client, Minimal);
            await Problem(timedOut, 504, "request_timeout");
            await cancelled.Task.WaitAsync(TimeSpan.FromSeconds(2));
        }
    }

    private static async Task Problem(HttpResponseMessage response, int status, string code)
    {
        Require((int)response.StatusCode == status,
            $"Expected packing status {status}, received {(int)response.StatusCode}");
        Require(response.Content.Headers.ContentType?.MediaType == "application/problem+json",
            "Packing problem content type");
        string text = await response.Content.ReadAsStringAsync();
        using var problem = JsonDocument.Parse(text);
        Require(problem.RootElement.GetProperty("code").GetString() == code, "Packing problem code");
        Require(problem.RootElement.TryGetProperty("traceId", out _), "Packing problem trace ID");
        Require(!text.Contains("Synthetic system") && !text.Contains("client-model"), "No private context in errors");
    }

    private static void Require(bool condition, string description)
    {
        if (!condition)
        {
            throw new InvalidOperationException(description);
        }
    }

    private sealed class StubLlm : ILlmClient
    {
        public int Calls { get; private set; }
        public string Result { get; set; } = ValidResult;
        public LlmRequest? LastRequest { get; private set; }
        public Func<LlmRequest, CancellationToken, Task<JsonElement>>? Handler { get; set; }

        public Task<JsonElement> GenerateAsync(LlmRequest request, CancellationToken cancellationToken)
        {
            Calls++;
            LastRequest = request;
            if (Handler is not null)
            {
                return Handler(request, cancellationToken);
            }

            using var result = JsonDocument.Parse(Result);
            return Task.FromResult(result.RootElement.Clone());
        }
    }
}
