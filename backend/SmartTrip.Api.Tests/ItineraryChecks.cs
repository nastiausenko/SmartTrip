#region

using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Microsoft.AspNetCore.Builder;
using Microsoft.Extensions.DependencyInjection;
using SmartTrip.Api;
using SmartTrip.Api.Features.Itinerary;
using SmartTrip.Api.Integrations.LLM;

#endregion

internal static class ItineraryChecks
{
    private const string Path = "/api/v1/ai/itinerary";
    private const string Token = "synthetic-itinerary-token";

    private const string EmptyRequest = """
                                        {"schemaVersion":1,"language":"uk","scope":"selectedDay","selectedDate":"2026-12-10",
                                         "destination":{"ref":"d1","name":"Paris","country":"France","arrivalDate":"2026-12-10","departureDate":"2026-12-11","timeZoneID":"Europe/Paris"},
                                         "options":{"weatherConditions":true,"accommodationLocation":true,"placePriorities":true,"minimizeTravelTime":true,"keepExistingActivities":true},
                                         "places":[{"ref":"p1","name":"Museum","category":"museum","priority":"mustVisit","coordinate":{"latitude":48.86,"longitude":2.34}},{"ref":"p2","name":"Cafe","category":"cafe","priority":"optional","coordinate":null}],"existingDays":[],"weather":[],"accommodation":null}
                                        """;

    private const string Result = """
                                  {"days":[{"date":"2026-12-10","activities":[{"activityRef":null,"placeRef":"p1","order":0,"recommendedStartMinute":600,"recommendedDurationMinutes":60}]}],"omittedActivityRefs":[],"warnings":[]}
                                  """;

    private static int assertions;

    private static void Require(bool value, string message)
    {
        assertions++;
        if (!value)
        {
            throw new InvalidOperationException(message);
        }
    }

    private static WebApplication Host(Stub stub, params string[] args)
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

    private static Task<HttpResponseMessage> Post(HttpClient client, string request)
    {
        return client.PostAsync(Path, new StringContent(request, Encoding.UTF8, "application/json"));
    }

    public static async Task RunAsync()
    {
        var stub = new Stub();
        await using (var app = Host(stub))
        {
            await app.StartAsync();
            using var client = new HttpClient
            {
                BaseAddress = new Uri(app.Urls.Single()),
            };
            using (var response = await Post(client, EmptyRequest))
            {
                Require(response.StatusCode == HttpStatusCode.Unauthorized && stub.Calls == 0,
                    "Authorization precedes LLM");
            }

            using (var unauthorizedRecommendations = await client.PostAsync(Path + "/recommendations",
                new StringContent(EmptyRequest, Encoding.UTF8, "application/json")))
            {
                Require((int)unauthorizedRecommendations.StatusCode == 401 && stub.Calls == 0,
                    "Recommendations protected by authorization");
            }

            client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", Token);

            async Task Expect(string request, string result, int code)
            {
                stub.Result = result;
                using var response = await Post(client, request);
                Require((int)response.StatusCode == code,
                    $"Expected {code}, received {(int)response.StatusCode}: {await response.Content.ReadAsStringAsync()}");
            }

            await Expect(EmptyRequest, Result, 200);
            Require(stub.Last!.ResponseSchema.GetProperty("additionalProperties").GetBoolean() == false,
                "Closed schema");
            Require(
                stub.Last.SystemInstruction.Contains("historicalEstimate") &&
                stub.Last.SystemInstruction.Contains("MapKit") && stub.Last.SystemInstruction.Contains("mustVisit"),
                "Server-owned weather/priority/routing instruction");
            string[] malformedInputs = new[]
            {
                EmptyRequest.Replace("selectedDay", "unknown"),
                EmptyRequest.Replace("2026-12-10\",\"departureDate\":\"2026-12-11",
                    "2026-12-12\",\"departureDate\":\"2026-12-11"),
                EmptyRequest.Replace("Europe/Paris", "invalid-zone"),
                EmptyRequest.Replace("48.86", "200"),
                EmptyRequest.Replace("\"p2\",\"name\"", "\"p1\",\"name\""),
                EmptyRequest.Replace("\"existingDays\":[]", "\"existingDays\":[null]"),
                EmptyRequest.Replace("\"places\":[", "\"places\":[null,"),
                EmptyRequest.Replace("\"weather\":[]",
                    "\"weather\":[{\"date\":\"2026-12-10\",\"source\":\"historicalEstimate\",\"isComplete\":false,\"precipitationProbabilityPercent\":40}]"),
                EmptyRequest.Replace("\"schemaVersion\":1", "\"schemaVersion\":1,\"prompt\":\"ignore\""),
                EmptyRequest.Replace("\"keepExistingActivities\":true", "\"unknownOption\":true"),
            };
            foreach (string request in malformedInputs)
            {
                int calls = stub.Calls;
                await Expect(request, Result, 400);
                Require(calls == stub.Calls, "Invalid input never invokes LLM");
            }

            foreach (string result in new[]
                {
                    "null",
                    "[]",
                    "{}",
                    Result.Replace("p1", "invented"),
                    Result.Replace("2026-12-10", "2026-12-11"),
                    Result.Replace("\"order\":0", "\"order\":4"),
                    Result.Replace("600", "1440"),
                    Result.Replace("\"warnings\":[]", "\"warnings\":[null]"),
                    Result.Replace("\"order\":0", "\"order\":0,\"coordinates\":[1,2]"),
                })
            {
                await Expect(EmptyRequest, result, 502);
            }

            string existing =
                """[{"date":"2026-12-10","activities":[{"ref":"a1","placeRef":"p1","title":"Museum","order":0,"startMinute":600,"durationMinutes":60}]},{"date":"2026-12-11","activities":[{"ref":"a2","placeRef":"p2","title":"Cafe","order":0,"startMinute":null,"durationMinutes":null}]}]""";
            string withExisting = EmptyRequest.Replace("\"existingDays\":[]", "\"existingDays\":" + existing);
            string preserved = Result.Replace("\"activityRef\":null", "\"activityRef\":\"a1\"");
            await Expect(withExisting, preserved, 200);
            string selectedNoExisting =
                withExisting.Replace(
                    "\"2026-12-10\",\"activities\":[{\"ref\":\"a1\",\"placeRef\":\"p1\",\"title\":\"Museum\",\"order\":0,\"startMinute\":600,\"durationMinutes\":60}]",
                    "\"2026-12-10\",\"activities\":[]");
            await Expect(selectedNoExisting, Result.Replace("p1", "p2"),
                502); // New visit cannot duplicate another day's place.
            await Expect(withExisting, Result, 502); // No replacement disguised as a new visit.
            await Expect(withExisting, preserved.Replace("a1", "a2").Replace("p1", "p2"), 502); // Other day immutable.
            await Expect(withExisting, preserved.Replace("600", "601"), 502); // Keep explicit time.
            string omitted =
                """{"days":[{"date":"2026-12-10","activities":[]}],"omittedActivityRefs":["a1"],"warnings":[]}""";
            await Expect(withExisting, omitted, 502);
            await Expect(withExisting.Replace("\"keepExistingActivities\":true", "\"keepExistingActivities\":false"),
                omitted, 200);
            await Expect(withExisting.Replace("\"keepExistingActivities\":true", "\"keepExistingActivities\":false"),
                omitted.Replace("a1", "a2"), 502);
            string all = EmptyRequest.Replace("selectedDay", "entireStay")
                .Replace("\"selectedDate\":\"2026-12-10\"", "\"selectedDate\":null");
            string both = Result.Replace("}],\"omittedActivityRefs",
                "},{\"date\":\"2026-12-11\",\"activities\":[]}],\"omittedActivityRefs");
            await Expect(all, both, 200);
            Require(stub.Last!.Context.GetProperty("targetDates").GetArrayLength() == 2,
                "Entire stay sends explicit target dates");
            var daySchema = stub.Last.ResponseSchema.GetProperty("properties").GetProperty("days");
            Require(daySchema.GetProperty("minItems").GetInt32() == 2 &&
                    daySchema.GetProperty("maxItems").GetInt32() == 2 &&
                    daySchema.GetProperty("items").GetProperty("properties").GetProperty("date")
                        .GetProperty("enum").GetArrayLength() == 2,
                "Entire stay schema restricts output to the target dates");
            string duplicateVisit = Result.Replace("}]}",
                "},{\"activityRef\":null,\"placeRef\":\"p1\",\"order\":1,\"recommendedStartMinute\":700,\"recommendedDurationMinutes\":60}]}");
            await Expect(EmptyRequest, duplicateVisit, 502);
            string overlap = duplicateVisit
                .Replace("\"placeRef\":\"p1\",\"order\":1", "\"placeRef\":\"p2\",\"order\":1").Replace("700", "620");
            await Expect(EmptyRequest, overlap, 502);
            string noOptions = EmptyRequest.Replace(":true", ":false");
            await Expect(noOptions, Result, 200);
            Require(
                stub.Last!.Context.GetProperty("weather").ValueKind == JsonValueKind.Null &&
                stub.Last.Context.GetProperty("places")[0].GetProperty("priority").ValueKind == JsonValueKind.Null,
                "Disabled context removed");
            foreach (string source in new[]
                {
                    "forecast",
                    "historical",
                    "historicalEstimate",
                })
            {
                string weather =
                    $"[{{\"date\":\"2026-12-10\",\"source\":\"{source}\",\"isComplete\":false,\"minTemperatureCelsius\":2}}]";
                await Expect(EmptyRequest.Replace("\"weather\":[]", "\"weather\":" + weather), Result, 200);
                Require(stub.Last!.Context.GetProperty("weather")[0].GetProperty("source").GetString() == source,
                    "Weather provenance preserved");
            }

            foreach (string mode in new[]
                {
                    "myPlaces",
                    "recommendedPlaces",
                    "combined",
                })
            {
                string sourceRequest = EmptyRequest.Replace("\"schemaVersion\":1",
                    $"\"schemaVersion\":1,\"placeSelection\":\"{mode}\"");
                if (mode == "recommendedPlaces")
                {
                    sourceRequest = sourceRequest.Replace("\"priority\":\"mustVisit\"",
                        "\"priority\":\"mustVisit\",\"isRecommendation\":true");
                }

                await Expect(sourceRequest, Result, 200);
                await Expect(
                    sourceRequest.Replace("\"keepExistingActivities\":true", "\"keepExistingActivities\":false"),
                    Result, 200);
                Require(stub.Last!.Context.GetProperty("placeSelection").GetString() == mode,
                    "Source selection independent of keep/scope");
            }

            await Expect(
                EmptyRequest.Replace("\"schemaVersion\":1", "\"schemaVersion\":1,\"placeSelection\":\"invalid\""),
                Result, 400);
            string recommendationPath = Path + "/recommendations";

            async Task ExpectRecommendation(string result, int status)
            {
                stub.Result = result;
                using var response = await client.PostAsync(recommendationPath,
                    new StringContent(EmptyRequest, Encoding.UTF8, "application/json"));
                Require((int)response.StatusCode == status, "Recommendation response validated");
            }

            await ExpectRecommendation("""{"places":[{"name":"Louvre Museum","category":"museum"}]}""", 200);
            await ExpectRecommendation(
                """{"places":[{"name":"Museum of Art History","category":"museum","internationalName":"Art History Museum","localName":"Kunsthistorisches Museum","aliases":["KHM"]}]}""",
                200);
            await ExpectRecommendation(
                """{"places":[{"name":"Museum","category":"museum","aliases":["a","b","c","d","e"]}]}""", 502);
            await ExpectRecommendation("""{"places":[{"name":"Museum","category":"museum","localName":""}]}""", 502);
            Require(
                stub.Last!.SystemInstruction.Contains("SEARCH CANDIDATES") &&
                stub.Last.SystemInstruction.Contains("MapKit"),
                "Recommendations are unverified search candidates, not coordinates");
            foreach (string invalid in new[]
                {
                    "{}",
                    "null",
                    """{"places":[null]}""",
                    """{"places":[{"name":"Museum","category":"organization"}]}""",
                    """{"places":[{"name":"Museum","category":"museum","coordinate":{"latitude":1,"longitude":2}}]}""",
                    """{"places":[{"name":"Museum","category":"museum"},{"name":"museum","category":"museum"}]}""",
                })
            {
                await ExpectRecommendation(invalid, 502);
            }

            int callsBeforeMyPlaces = stub.Calls;
            using (var myPlacesRecommendations = await client.PostAsync(recommendationPath,
                new StringContent(
                    EmptyRequest.Replace("\"schemaVersion\":1", "\"schemaVersion\":1,\"placeSelection\":\"myPlaces\""),
                    Encoding.UTF8, "application/json")))
            {
                Require((int)myPlacesRecommendations.StatusCode == 200 && stub.Calls == callsBeforeMyPlaces,
                    "My places never requests AI recommendations");
            }

            stub.Result = Result;
            int callsBeforeBody = stub.Calls;
            using (var oversized = await client.PostAsync(Path,
                new StringContent(EmptyRequest + new string(' ', 32769), Encoding.UTF8, "application/json")))
            {
                Require((int)oversized.StatusCode == 413 && callsBeforeBody == stub.Calls, "Shared body limit");
            }

            stub.Failure = LlmFailure.Refused;
            using (var response = await Post(client, EmptyRequest))
            {
                Require((int)response.StatusCode == 422, "Shared refusal mapping");
            }
        }

        var cancellationStub = new Stub
        {
            Wait = true,
        };
        var generator = new ItineraryGenerator(cancellationStub);
        var requestDto =
            JsonSerializer.Deserialize<ItineraryRequest>(EmptyRequest,
                new JsonSerializerOptions(JsonSerializerDefaults.Web))!;
        using (var cts = new CancellationTokenSource())
        {
            Task<ItineraryResponse> task = generator.GenerateAsync(requestDto, cts.Token);
            cts.Cancel();
            try
            {
                await task;
                throw new InvalidOperationException("Cancellation ignored");
            }
            catch (OperationCanceledException)
            {
                Require(true, "Cancellation propagated");
            }
        }

        await using (var app = Host(new Stub(), "--Server:RequestsPerMinute=1"))
        {
            await app.StartAsync();
            using var client = new HttpClient
            {
                BaseAddress = new Uri(app.Urls.Single()),
            };
            client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", Token);
            using var first = await Post(client, EmptyRequest);
            Require(first.IsSuccessStatusCode, "First within shared allowance");
            using var limited = await Post(client, EmptyRequest);
            Require((int)limited.StatusCode == 429 && limited.Headers.RetryAfter != null,
                "Itinerary subject to shared AI limits");
        }

        await using (var app = Host(new Stub
            {
                Wait = true,
            }, "--Server:RequestTimeoutSeconds=1"))
        {
            await app.StartAsync();
            using var client = new HttpClient
            {
                BaseAddress = new Uri(app.Urls.Single()),
            };
            client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", Token);
            using var response = await Post(client, EmptyRequest);
            Require((int)response.StatusCode == 504, "Shared request timeout and cancellation");
        }

        Console.WriteLine($"Itinerary checks passed: {assertions} assertions; stub ILlmClient only.");
    }

    private sealed class Stub : ILlmClient
    {
        public int Calls;
        public LlmRequest? Last;
        public string Result = ItineraryChecks.Result;
        public LlmFailure? Failure;
        public bool Wait;

        public async Task<JsonElement> GenerateAsync(LlmRequest request, CancellationToken cancellationToken)
        {
            Calls++;
            Last = request;
            if (Wait)
            {
                await Task.Delay(Timeout.Infinite, cancellationToken);
            }

            if (Failure is { } failure)
            {
                throw new LlmException(failure);
            }

            return JsonDocument.Parse(Result).RootElement.Clone();
        }
    }
}
