using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Microsoft.AspNetCore.Builder;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;
using Microsoft.Extensions.Logging.Abstractions;
using SmartTrip.Api;
using SmartTrip.Api.Data.PlaceEnrichment;
using SmartTrip.Api.Features.PlaceEnrichment;
using SmartTrip.Api.Integrations.Wikidata;
using SmartTrip.Api.Integrations.Wikipedia;

internal static class WikidataResolverChecks
{
    private static readonly DateTimeOffset Now = new(2026, 12, 8, 12, 0, 0, TimeSpan.Zero);
    private static readonly TimeProvider Clock = new FixedClock();
    private static readonly ResolveRequest Paris = new("ref1", "Paris", "city", "en", new(48.8566, 2.3522), "FR");
    private static WikidataEntity City(string id = "Q90", string name = "Paris", double latitude = 48.8566, string country = "FR") => new(id, "100",
        [new("en", name, true), new("uk", "Париж", true), new("en", "City of Paris", false)], ["Q515"], ["Q142"], country,
        ["Q13917"], ["Île-de-France"], new(latitude, 2.3522), new() { ["P31"] = ["Q515"], ["P17"] = ["Q142"], ["P131"] = ["Q13917"], ["P18"] = ["Paris.jpg"] },
        [new("enwiki", "Paris", "https://en.wikipedia.org/wiki/Paris")], RetrievedAt: Now);
    private static void Require(bool value, string message) { if (!value) throw new InvalidOperationException(message); }

    public static async Task RunAsync()
    {
        var city = City();
        Require(GeographicMatcher.Match(Paris with { Name = "Париж", Language = "uk" }, [city]).Status == "resolved", "Ukrainian and English identify same city");
        Require(GeographicMatcher.Match(Paris with { Name = "City of Paris" }, [city]).Status == "resolved", "Aliases participate in matching");
        Require(GeographicMatcher.Match(Paris, [city, City("Q91", latitude: 33, country: "US")]).Candidates.Single().Qid == "Q90", "Homonymous cities checked by country and coordinates");
        Require(GeographicMatcher.Match(Paris, [city, City("Q91", latitude: 48.857)]).Status == "ambiguous", "Nearby homonyms never guessed");
        Require(GeographicMatcher.Match(Paris, [city], true).Status == "resolved", "Truncated exact label with close coordinates, country and type is sufficient");
        Require(GeographicMatcher.Match(Paris with { Coordinate = new(48.88, 2.3522) }, [city], true).Status == "ambiguous", "Truncated distant search remains ambiguous");
        Require(GeographicMatcher.Match(Paris, [city, city with { Qid = "Q999", Coordinate = null, Types = ["Q11424"] }], true).Status == "resolved", "Non-geographic namesakes cannot block geographic evidence");
        Require(GeographicMatcher.Match(Paris, [city, city with { Qid = "Q998", Types = ["Q999"], CatalogKind = GeoEntityKind.Region }]).Status == "resolved", "Persisted administrative context does not compete as a city");
        var subclass = city with { Types = ["Q999"], TypeHierarchy = [new("Q999", "12", ["Q515"], Now)] };
        Require(GeographicMatcher.Match(Paris, [subclass]).Status == "resolved", "P279 ancestry classifies a city without object-specific QID rules");
        Require(GeographicMatcher.Match(Paris, [subclass with { TypeHierarchy = [new("Q998", "12", ["Q515"], Now)] }]).Status == "ambiguous", "Unrelated type evidence cannot classify a candidate");
        Require(GeographicMatcher.Match(Paris with { Coordinate = null, CountryCode = null }, [city]).Status == "ambiguous", "Name alone insufficient");
        Require(GeographicMatcher.Match(Paris with { AdminQid = "Q1" }, [city]).Status == "notFound", "Administrative mismatch rejected");
        Require(GeographicMatcher.Match(Paris with { AdminName = "Île-de-France" }, [city]).Status == "resolved", "Administrative label verified");
        var museum = city with { Qid = "Q200", Types = ["Q33506"] };
        Require(GeographicMatcher.Match(Paris, [museum]).Status == "notFound", "City and POI types distinct");
        var poi = Paris with { Kind = "place", TypeHint = "museum" };
        Require(GeographicMatcher.Match(poi, [museum, museum with { Qid = "Q201", Coordinate = new(48.8567, 2.3522) }]).Status == "ambiguous", "Neighboring POIs remain distinct");
        Require(GeographicMatcher.Match(poi, [museum, museum with { Qid = "Q201", Coordinate = new(49, 2.3522) }]).Status == "resolved", "Distant POI excluded");
        Require(GeographicMatcher.Match(Paris, [city with { Types = ["Q999999"] }]).Status == "ambiguous", "Unknown type is not inferred");

        var store = new MemoryCatalog();
        var provider = new StubProvider([city]);
        var resolver = new GeographicResolver(store, provider, Clock);
        var result = await resolver.ResolveAsync(Paris, default);
        Require(result.Status == "resolved" && store.Saves == 1 && provider.Calls == 1, "Cache miss resolves and persists");
        result = await resolver.ResolveAsync(Paris with { Name = "Париж", Language = "uk" }, default);
        Require(result.EntityId is not null && provider.Calls == 1, "Cross-language local cache hit avoids provider");
        store.Entries = store.Entries.Select(x => x with { ExpiresAt = Now }).ToArray();
        await resolver.ResolveAsync(Paris, default);
        Require(provider.Calls == 2, "Expired cache refreshed");
        await SharedWorkChecks();
        await ClientChecks();
        await EndpointChecks();
        await UnconfiguredChecks();
        Console.WriteLine("Wikidata resolver checks passed: multilingual aliases, geography/type/admin ambiguity, cache TTL, single-flight, cancellation, budgets, bounded concurrency, errors and protected endpoint. Stub HTTP only.");
    }

    private static async Task SharedWorkChecks()
    {
        var work = new SharedEnrichmentWork<int>();
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var stopped = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var calls = 0;
        async Task<int> Operation(CancellationToken token)
        {
            Interlocked.Increment(ref calls);
            started.TrySetResult();
            try
            {
                await release.Task.WaitAsync(token);
                return 7;
            }
            finally
            {
                stopped.TrySetResult();
            }
        }
        using var firstCancellation = new CancellationTokenSource();
        using var secondCancellation = new CancellationTokenSource();
        var first = work.RunAsync("same", Operation, firstCancellation.Token);
        await started.Task.WaitAsync(TimeSpan.FromSeconds(2));
        var second = work.RunAsync("same", Operation, secondCancellation.Token);
        firstCancellation.Cancel();
        try { await first; } catch (OperationCanceledException) { }
        Require(!stopped.Task.IsCompleted && calls == 1, "One departing waiter cannot cancel shared work");
        secondCancellation.Cancel();
        try { await second; } catch (OperationCanceledException) { }
        await stopped.Task.WaitAsync(TimeSpan.FromSeconds(2));
        release.SetResult();
        Require(await work.RunAsync("same", Operation, default) == 7, "Last waiter cancels provider work and a later caller can retry");

        var blockers = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var active = 0;
        async Task<int> Held(CancellationToken token)
        {
            Interlocked.Increment(ref active);
            await blockers.Task.WaitAsync(token);
            return 1;
        }
        var parallel = Enumerable.Range(0, 6).Select(i => work.RunAsync("queued-" + i, Held, default)).ToArray();
        await Task.Delay(30);
        Require(active == 2 && parallel.All(x => !x.IsCompleted), "Ordinary parallel requests use two workers and a bounded waiting queue");
        blockers.SetResult();
        await Task.WhenAll(parallel).WaitAsync(TimeSpan.FromSeconds(2));
    }

    private static async Task ClientChecks()
    {
        var options = Options.Create(new WikidataOptions { UserAgent = "SmartTrip.Tests/1.0 (https://example.org/contact)", RequestsPerMinute = 120, MaxConcurrentRequests = 8 });
        using var gate = new WikidataRequestGate(options, Clock);
        var handler = new JsonHandler(request =>
        {
            Require(request.Headers.UserAgent.ToString().Contains("SmartTrip.Tests"), "Identified User-Agent");
            Require(request.RequestUri!.Query.Contains("maxlag=5"), "maxlag present");
            var query = Uri.UnescapeDataString(request.RequestUri.Query);
            return query.Contains("wbsearchentities") ? Json(new { search = new[] { new { id = "Q90" } } }) :
                query.Contains("ids=Q90") ? EntityJson("Q90", "Paris", new() { ["P31"] = ["Q515"], ["P17"] = ["Q142"], ["P18"] = ["Paris.jpg"] }, true) :
                EntityJson("Q142", "France", new() { ["P297"] = ["FR"] });
        });
        using var http = new HttpClient(handler);
        var client = new WikidataClient(http, options, gate, Clock, NullLogger<WikidataClient>.Instance);
        var lookup = await client.FindAsync("Paris", "en", null, default);
        Require(handler.Calls == 3 && lookup.Entities.Single().CountryCode == "FR", "Bounded search, details and country metadata");
        Require(lookup.Entities[0].Facts["P18"].Single() == "Paris.jpg" && lookup.Entities[0].Sitelinks.Single().Wiki == "enwiki", "P18 and Wikipedia sitelinks parsed");
        using var taxonomyGate = new WikidataRequestGate(options, Clock);
        using var taxonomyHttp = new HttpClient(new JsonHandler(request =>
        {
            var query = Uri.UnescapeDataString(request.RequestUri!.Query);
            return query.Contains("ids=Q900") ? EntityJson("Q900", "Tower", new() { ["P31"] = ["Q999"], ["P17"] = ["Q142"] }, true) :
                query.Contains("ids=Q142") ? EntityJson("Q142", "France", new() { ["P297"] = ["FR"] }) :
                EntityJson("Q999", "Observation tower", new() { ["P279"] = ["Q41176"] });
        }));
        var taxonomy = await new WikidataClient(taxonomyHttp, options, taxonomyGate, Clock, NullLogger<WikidataClient>.Instance)
            .FindAsync("Tower", "en", "Q900", default);
        Require(GeographicMatcher.Kind(taxonomy.Entities.Single()) == GeoEntityKind.Place &&
            taxonomy.Entities[0].TypeHierarchy?.Single().Parents.Single() == "Q41176", "HTTP P279 ancestry includes independently sourced revision evidence");
        var discovery = new Discovery("Q90");
        using var fastGate = new WikidataRequestGate(options, Clock);
        var fastHandler = new JsonHandler(request =>
        {
            Require(!request.RequestUri!.Query.Contains("wbsearchentities"), "Exact geographic Wikipedia discovery avoids redundant text searches");
            Require(request.RequestUri.Query.Contains("sitefilter=enwiki"), "Only requested Wikipedia sitelinks are loaded, while multilingual names remain available");
            return EntityJson("Q90", "Paris", new() { ["P31"] = ["Q515"], ["P17"] = ["Q142"] }, true);
        });
        using var fastHttp = new HttpClient(fastHandler);
        var fastClient = new WikidataClient(fastHttp, options, fastGate, Clock, NullLogger<WikidataClient>.Instance, discovery: discovery);
        var fastRequest = Paris with { CountryCode = null };
        var fast = await fastClient.FindAsync(fastRequest, null, default);
        Require(fastHandler.Calls == 1 && discovery.Calls == 1 && GeographicMatcher.Match(fastRequest, fast.Entities).Status == "resolved", "Cold city identification uses discovery plus one verified Wikidata entity, without admin or type traversal");
        Require(GeographicMatcher.Match(fastRequest with { Coordinate = new(40, 2) }, fast.Entities).Status != "resolved", "Wikipedia candidate cannot bypass Wikidata coordinate validation");
        var knownRequest = fastRequest with { Name = "Custom local title", KnownIdentity = new("wikidata", "Q90") };
        var knownLookup = await client.FindAsync(knownRequest, "Q90", default);
        Require(GeographicMatcher.Match(knownRequest, knownLookup.Entities).Status == "resolved", "Confirmed QID remains independent of a custom local display name");
        using var mixedGate = new WikidataRequestGate(options, Clock);
        using var mixedHttp = new HttpClient(new JsonHandler(request =>
        {
            var query = Uri.UnescapeDataString(request.RequestUri!.Query);
            return query.Contains("ids=Q900") ? EntityJson("Q900", "City", new() { ["P31"] = ["Q999"] }, true) :
                query.Contains("ids=Q999") ? EntityJson("Q999", "Class", new() { ["P279"] = ["Q15284", "Q998"] }) :
                EntityJson("Q998", "City class", new() { ["P279"] = ["Q515"] });
        }));
        var mixed = await new WikidataClient(mixedHttp, options, mixedGate, Clock, NullLogger<WikidataClient>.Instance)
            .FindAsync(fastRequest with { Name = "City" }, "Q900", default);
        Require(GeographicMatcher.Kind(mixed.Entities.Single()) == GeoEntityKind.City && mixed.Entities[0].TypeHierarchy?.Length == 2,
            "An intermediate administrative class does not prematurely stop city classification");
        using var compactGate = new WikidataRequestGate(options, Clock);
        var compactHandler = new JsonHandler(request => request.RequestUri!.Query.Contains("wbgetclaims")
            ? Json(new { claims = new Dictionary<string, object> { ["P297"] = new[] { new { rank = "normal", mainsnak = new { datavalue = new { value = "FR" } } } } } })
            : EntityJson("Q90", "Paris", new() { ["P31"] = ["Q33506"], ["P17"] = ["Q142"] }, true));
        using var compactHttp = new HttpClient(compactHandler);
        var compactRequest = fastRequest with { Kind = "place", Coordinate = new(48.8553, 2.3522) };
        var compactLookup = await new WikidataClient(compactHttp, options, compactGate, Clock, NullLogger<WikidataClient>.Instance, discovery: discovery).FindAsync(compactRequest, null, default);
        Require(compactHandler.Calls == 2 && GeographicMatcher.Match(compactRequest, compactLookup.Entities).Status == "resolved" &&
            compactLookup.Entities[0].ContextEntities!.Any(x => x.Qid == "Q142" && x.Facts.ContainsKey("P297")), "Campus-sized POI validates country with a compact independently sourced P297 claim");
        using var fallbackGate = new WikidataRequestGate(options, Clock);
        var fallbackHandler = new JsonHandler(request =>
        {
            var query = Uri.UnescapeDataString(request.RequestUri!.Query);
            return query.Contains("wbsearchentities") ? Json(new { search = new[] { new { id = "Q90" } } }) :
                query.Contains("ids=Q999") ? EntityJson("Q999", "Different place", new() { ["P31"] = ["Q515"] }, true) :
                query.Contains("ids=Q90") ? EntityJson("Q90", "Paris", new() { ["P31"] = ["Q515"], ["P17"] = ["Q142"] }, true) :
                EntityJson("Q142", "France", new() { ["P297"] = ["FR"] });
        });
        using var fallbackHttp = new HttpClient(fallbackHandler);
        var fallback = await new WikidataClient(fallbackHttp, options, fallbackGate, Clock, NullLogger<WikidataClient>.Instance, discovery: new Discovery("Q999")).FindAsync(fastRequest, null, default);
        Require(fallback.Entities.Single().Qid == "Q90" && fallbackHandler.Calls == 4, "Mismatched Wikipedia hint falls back to Wikidata within the original request budget");
        using var wikiGate = new WikidataRequestGate(options, Clock);
        var validPage = new { query = new { pages = new[] { new { ns = 0, pageprops = new { wikibase_item = "Q90" }, coordinates = new[] { new { lat = 48.8566, lon = 2.3522, primary = true, globe = "earth" } } } } } };
        using var wikiHttp = new HttpClient(new JsonHandler(_ => Json(validPage)));
        var wiki = new WikipediaDiscoveryClient(wikiHttp, options, wikiGate, NullLogger<WikipediaDiscoveryClient>.Instance);
        Require(await wiki.FindQidAsync(fastRequest, default) == "Q90", "Wikipedia pageprops and primary Earth coordinates produce a candidate only");
        Require(await wiki.FindQidAsync(fastRequest with { Coordinate = new(40, 2) }, default) is null, "Distant article rejected");
        using var disambiguationHttp = new HttpClient(new JsonHandler(_ => Json(new { query = new { pages = new[] { new { ns = 0, pageprops = new { wikibase_item = "Q90", disambiguation = "" } } } } })));
        Require(await new WikipediaDiscoveryClient(disambiguationHttp, options, wikiGate, NullLogger<WikipediaDiscoveryClient>.Instance).FindQidAsync(fastRequest, default) is null, "Disambiguation articles never confirm identity");
        using var countryGate = new WikidataRequestGate(options, Clock);
        using var countryHttp = new HttpClient(new JsonHandler(request =>
        {
            var query = Uri.UnescapeDataString(request.RequestUri!.Query);
            return query.Contains("ids=Q901") ? EntityJson("Q901", "Museum", new() { ["P31"] = ["Q33506"], ["P17"] = ["Q55"] }, true) :
                query.Contains("ids=Q55") ? EntityJson("Q55", "Constituent country", new() { ["P17"] = ["Q29999"] }) :
                EntityJson("Q29999", "Sovereign state", new() { ["P297"] = ["NL"] });
        }));
        var countryLookup = await new WikidataClient(countryHttp, options, countryGate, Clock, NullLogger<WikidataClient>.Instance)
            .FindAsync("Museum", "en", "Q901", default);
        Require(countryLookup.Entities.Single().CountryCode == "NL" && countryLookup.Entities[0].ContextEntities!.Any(x => x.Qid == "Q29999"),
            "ISO code can follow one independently sourced sovereign-state hop, preserving its provenance");
        using var limitedGate = new WikidataRequestGate(options, Clock);
        using var rateHttp = new HttpClient(new JsonHandler(_ => { var response = new HttpResponseMessage(HttpStatusCode.TooManyRequests); response.Headers.RetryAfter = new RetryConditionHeaderValue(TimeSpan.FromSeconds(40)); return response; }));
        var rateClient = new WikidataClient(rateHttp, options, limitedGate, Clock, NullLogger<WikidataClient>.Instance);
        await Unavailable(() => rateClient.FindAsync("Paris", "en", null, default), "wikidata_rate_limited");
        await Unavailable(() => rateClient.FindAsync("Paris", "en", null, default), "wikidata_rate_limited");
        using var maxlagGate = new WikidataRequestGate(options, Clock);
        using var maxlagHttp = new HttpClient(new JsonHandler(_ => Json(new { error = new { code = "maxlag" } })));
        await Unavailable(() => new WikidataClient(maxlagHttp, options, maxlagGate, Clock, NullLogger<WikidataClient>.Instance).FindAsync("Paris", "en", null, default), "wikidata_rate_limited");
        using var badGate = new WikidataRequestGate(options, Clock);
        using var badHttp = new HttpClient(new JsonHandler(_ => Json(new { entities = new { } })));
        await Unavailable(() => new WikidataClient(badHttp, options, badGate, Clock, NullLogger<WikidataClient>.Instance).FindAsync("Paris", "en", "Q90", default), "wikidata_invalid_response");
        using var failingGate = new WikidataRequestGate(options, Clock);
        using var failingHttp = new HttpClient(new JsonHandler(_ => throw new HttpRequestException("synthetic")));
        await Unavailable(() => new WikidataClient(failingHttp, options, failingGate, Clock, NullLogger<WikidataClient>.Instance).FindAsync("Paris", "en", null, default), "wikidata_unavailable");
        var budgetOptions = Options.Create(new WikidataOptions { UserAgent = options.Value.UserAgent, MaxRequestsPerResolve = 2 });
        using var budgetGate = new WikidataRequestGate(budgetOptions, Clock);
        await Unavailable(() => new WikidataClient(http, budgetOptions, budgetGate, Clock, NullLogger<WikidataClient>.Instance).FindAsync("Paris", "en", null, default), "wikidata_request_budget");
        var timeoutOptions = Options.Create(new WikidataOptions { UserAgent = options.Value.UserAgent, TimeoutSeconds = 1 });
        using var timeoutGate = new WikidataRequestGate(timeoutOptions, Clock);
        using var timeoutHttp = new HttpClient(new SlowHandler());
        await Unavailable(() => new WikidataClient(timeoutHttp, timeoutOptions, timeoutGate, Clock, NullLogger<WikidataClient>.Instance).FindAsync("Paris", "en", null, default), "wikidata_timeout");
        using var concurrencyGate = new WikidataRequestGate(Options.Create(new WikidataOptions { MaxConcurrentRequests = 1 }), Clock);
        var permit = await concurrencyGate.EnterAsync(default);
        var queued = concurrencyGate.EnterAsync(default);
        await Task.Delay(20);
        Require(!queued.IsCompleted, "Ordinary parallel requests wait rather than fail busy");
        permit.Dispose();
        using var nextPermit = await queued.WaitAsync(TimeSpan.FromSeconds(2));
    }

    private static async Task EndpointChecks()
    {
        var testClock = new AdjustableClock();
        var store = new MemoryCatalog();
        var provider = new StubProvider([City()]) { Hold = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        await using var app = SmartTripHost.Build(new WebApplicationOptions { EnvironmentName = "Development", ApplicationName = typeof(SmartTripHost).Assembly.GetName().Name,
            Args = ["--Authentication:Mode=LocalDevelopment", "--DevAccess:Token=resolve-test", "--Server:DevelopmentPort=0"] }, services =>
            { services.AddSingleton<IGeographicCatalog>(store); services.AddSingleton<IWikidataClient>(provider); services.AddSingleton<TimeProvider>(testClock); });
        app.MapGet("/ai-budget-probe", () => "ok").RequireAuthorization();
        await app.StartAsync();
        using var http = new HttpClient { BaseAddress = new Uri(app.Urls.Single()) };
        using var unauthorized = await http.PostAsync("/api/v1/place-enrichment/resolve", Body(Paris));
        Require(unauthorized.StatusCode == HttpStatusCode.Unauthorized && provider.Calls == 0, "Protected endpoint");
        http.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", "resolve-test");
        using var invalid = await http.PostAsync("/api/v1/place-enrichment/resolve", Body(Paris with { Coordinate = new(100, 0) }));
        Require(invalid.StatusCode == HttpStatusCode.BadRequest && provider.Calls == 0, "Invalid hints never call provider");
        var coordinator = app.Services.GetRequiredService<ResolveCoordinator>();
        using var cancelled = new CancellationTokenSource();
        var first = coordinator.ResolveAsync(Paris, cancelled.Token);
        var waiters = Enumerable.Range(0, 12).Select(i => coordinator.ResolveAsync(Paris with { ClientRef = i.ToString() }, default)).ToArray();
        await provider.Entered.Task.WaitAsync(TimeSpan.FromSeconds(3));
        cancelled.Cancel();
        try { await first; throw new InvalidOperationException("Waiter cancellation ignored."); } catch (OperationCanceledException) { }
        provider.Hold.SetResult();
        await Task.WhenAll(waiters);
        Require(provider.Calls == 1 && store.Saves == 1, "Single-flight shares work and survives waiter cancellation");
        using var resolved = await http.PostAsync("/api/v1/place-enrichment/resolve", Body(Paris));
        Require(resolved.StatusCode == HttpStatusCode.OK && (await resolved.Content.ReadAsStringAsync()).Contains("resolved"), "Endpoint resolved contract");
        using var conflict = await http.PostAsync("/api/v1/place-enrichment/resolve", Body(Paris with
            { EntityId = (await waiters[0]).EntityId, KnownIdentity = new("wikidata", "Q91") }));
        Require(conflict.StatusCode == HttpStatusCode.BadRequest && provider.Calls == 1, "Conflicting canonical identities cannot silently remap an entity");
        provider.Entities = [];
        store.Entries = [];
        var miss = Paris with { Name = "Missing" };
        var calls = provider.Calls;
        Require((await coordinator.ResolveAsync(miss, default)).Status == "notFound", "True miss returns notFound");
        await coordinator.ResolveAsync(miss with { ClientRef = "different" }, default);
        Require(provider.Calls == calls + 1, "Negative cache shares canonical key");
        testClock.Current = Now.AddHours(6);
        await coordinator.ResolveAsync(miss, default);
        Require(provider.Calls == calls + 2, "Memory negative cache expires at TTL boundary");
        provider.Fail = true;
        using var unavailable = await http.PostAsync("/api/v1/place-enrichment/resolve", Body(Paris with { Name = "Failure" }));
        Require(unavailable.StatusCode == HttpStatusCode.ServiceUnavailable, "Provider failure is 503, not notFound");
        calls = provider.Calls;
        try { await coordinator.ResolveAsync(Paris with { Name = "Failure" }, default); } catch (WikidataUnavailableException) { }
        Require(provider.Calls == calls + 1, "Failures do not poison negative cache");
        provider.Fail = false;
        provider.Entities = [City(), City("Q91", latitude: 48.857)];
        var ambiguous = await coordinator.ResolveAsync(Paris with { Name = "Paris", ClientRef = "ambiguous" }, default);
        Require(ambiguous.Status == "ambiguous" && ambiguous.Candidates.Length == 2 && store.Saves == 1, "Ambiguous candidates are not persisted");
        testClock.Current = testClock.Current.AddMinutes(15);
        provider.Entities = [City()];
        Require((await coordinator.ResolveAsync(Paris, default)).Status == "resolved" && store.Saves == 2, "Ambiguity expires and can be resolved later");
        for (var index = 0; index < 5; index++)
        {
            using var probe = await http.GetAsync("/ai-budget-probe");
            Require(probe.StatusCode == HttpStatusCode.OK, "Resolve requests do not spend AI request budget");
        }
        using var rateLimited = await http.GetAsync("/ai-budget-probe");
        Require(rateLimited.StatusCode == HttpStatusCode.TooManyRequests, "Original AI quota preserved");
    }

    private static async Task UnconfiguredChecks()
    {
        var provider = new StubProvider([City()]);
        await using var app = SmartTripHost.Build(new WebApplicationOptions { EnvironmentName = "Development", ApplicationName = typeof(SmartTripHost).Assembly.GetName().Name,
            Args = ["--Authentication:Mode=LocalDevelopment", "--DevAccess:Token=resolve-test", "--Server:DevelopmentPort=0", "--ConnectionStrings:PlaceCatalog="] },
            services => services.AddSingleton<IWikidataClient>(provider));
        await app.StartAsync();
        using var http = new HttpClient { BaseAddress = new Uri(app.Urls.Single()) };
        using var health = await http.GetAsync("/healthz");
        http.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", "resolve-test");
        using var response = await http.PostAsync("/api/v1/place-enrichment/resolve", Body(Paris));
        Require(health.IsSuccessStatusCode && response.StatusCode == HttpStatusCode.ServiceUnavailable &&
            (await response.Content.ReadAsStringAsync()).Contains("place_catalog_not_configured") && provider.Calls == 0,
            "Unconfigured catalog does not prevent host startup or invoke provider");
    }

    public static async Task PersistenceChecks(string connection)
    {
        await using var db = new PlaceCatalogDbContext(new DbContextOptionsBuilder<PlaceCatalogDbContext>().UseNpgsql(connection).Options);
        var options = Options.Create(new CatalogCacheOptions());
        var fetch = new CatalogFetchRepository(db, options, Clock);
        var repository = new GeographicCatalogRepository(db, fetch, options, Clock);
        var city = City() with { TypeHierarchy = [new("Q999", "123", ["Q515"], Now)], ContextEntities = [City("Q13917", "Île-de-France") with
            { Names = [new("en", "Île-de-France", true), new("uk", "Іль-де-Франс", true)], Types = ["Q82794"], CountryQids = [], AdminQids = [], AdminNames = [], Facts = new() { ["P31"] = ["Q82794"] }, Sitelinks = [] }] };
        var id = await repository.SaveConfirmedAsync(city, GeoEntityKind.City, default);
        Require(id == await repository.SaveConfirmedAsync(city, GeoEntityKind.City, default), "Repeated QID writes reuse entity");
        var loaded = await repository.FindAsync(Paris with { Name = "Париж", Language = "uk" }, default);
        Require(loaded.Single().CatalogId == id && loaded[0].Facts["P18"].Single() == "Paris.jpg" && loaded[0].Sitelinks.Length == 1, "Localized names, aliases, claims and sitelinks round-trip");
        Require(loaded[0].TypeHierarchy?.Single().Revision == "123", "Class evidence and provenance round-trip independently of actual P31 claims");
        var french = city with { Names = [new("fr", "Paris", true)], Sitelinks = [new("frwiki", "Paris", "https://fr.wikipedia.org/wiki/Paris")], RetrievedAt = Now.AddSeconds(1) };
        await repository.SaveConfirmedAsync(french, GeoEntityKind.City, default);
        Require((await repository.FindAsync(Paris with { Name = "Париж", Language = "uk" }, default)).Single().Names.Any(x => x.Language == "fr"), "Language-scoped refresh preserves earlier localized names");
        await repository.SaveConfirmedAsync(city with { RetrievedAt = Now.AddSeconds(2) }, GeoEntityKind.City, default);
        Require((await db.Entities.AsNoTracking().SingleAsync(x => x.Id == id)).Latitude == city.Coordinate!.Latitude, "Only Wikidata coordinate persisted");
        await Task.WhenAll(Enumerable.Range(0, 3).Select(async _ =>
        {
            await using var parallel = new PlaceCatalogDbContext(new DbContextOptionsBuilder<PlaceCatalogDbContext>().UseNpgsql(connection).Options);
            var repo = new GeographicCatalogRepository(parallel, new CatalogFetchRepository(parallel, options, Clock), options, Clock);
            Require(await repo.SaveConfirmedAsync(city, GeoEntityKind.City, default) == id, "Concurrent catalog writes deduplicate");
        }));
        Require(await db.Entities.CountAsync() == 2 && await db.Sitelinks.CountAsync() == 2, "No duplicate entities or sitelinks");
        Require((await db.Entities.AsNoTracking().SingleAsync(x => x.Id == id)).AdminEntityId is not null &&
            (await repository.FindAsync(Paris with { AdminName = "Île-de-France" }, default)).Single().AdminNames.Contains("Île-de-France"), "Administrative context persists with independently sourced names");
        var newCity = City("Q91") with { Sitelinks = [new("enwiki", "Paris2", "https://en.wikipedia.org/wiki/Paris2")] };
        var concurrentIds = await Task.WhenAll(Enumerable.Range(0, 3).Select(async _ =>
        {
            await using var parallel = new PlaceCatalogDbContext(new DbContextOptionsBuilder<PlaceCatalogDbContext>().UseNpgsql(connection).Options);
            return await new GeographicCatalogRepository(parallel, new CatalogFetchRepository(parallel, options, Clock), options, Clock).SaveConfirmedAsync(newCity, GeoEntityKind.City, default);
        }));
        Require(concurrentIds.Distinct().Count() == 1 && await db.Entities.CountAsync() == 3, "Concurrent first insert deduplicates QID");
        Console.WriteLine("Wikidata PostgreSQL persistence and concurrent deduplication checks passed.");
    }

    private static StringContent Body(ResolveRequest request) => new(JsonSerializer.Serialize(request, ResolveContract.Json), Encoding.UTF8, "application/json");
    private static HttpResponseMessage Json(object body) => new(HttpStatusCode.OK) { Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json") };
    private static HttpResponseMessage EntityJson(string qid, string label, Dictionary<string, string[]> facts, bool city = false)
    {
        var claims = facts.ToDictionary(x => x.Key, x => (object)x.Value.Select(value => new { rank = "normal", mainsnak = new { snaktype = "value", datavalue = new { value = value.StartsWith('Q') ? (object)new { id = value } : value } } }).ToArray());
        if (city) claims["P625"] = new[] { new { rank = "normal", mainsnak = new { snaktype = "value", datavalue = new { value = new { latitude = 48.8566, longitude = 2.3522, globe = "http://www.wikidata.org/entity/Q2" } } } } };
        return Json(new { entities = new Dictionary<string, object> { [qid] = new { id = qid, lastrevid = 100, claims,
            labels = new { en = new { language = "en", value = label } }, aliases = new { en = new[] { new { language = "en", value = "City of " + label } } },
            sitelinks = city ? new Dictionary<string, object> { ["enwiki"] = new { title = label, url = "https://en.wikipedia.org/wiki/" + label } } : [] } } });
    }
    private static async Task Unavailable(Func<Task> operation, string code)
    {
        try { await operation(); } catch (WikidataUnavailableException error) when (error.Code == code) { return; }
        throw new InvalidOperationException("Expected " + code);
    }
    private sealed class AdjustableClock : TimeProvider
    {
        public DateTimeOffset Current = Now;
        public override DateTimeOffset GetUtcNow() => Current;
    }
    private sealed class FixedClock : TimeProvider { public override DateTimeOffset GetUtcNow() => Now; }
    private sealed class SlowHandler : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        { await Task.Delay(TimeSpan.FromSeconds(10), ct); return Json(new { search = Array.Empty<object>() }); }
    }
    private sealed class JsonHandler(Func<HttpRequestMessage, HttpResponseMessage> respond) : HttpMessageHandler
    {
        public int Calls;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct) { Calls++; return Task.FromResult(respond(request)); }
    }
    private sealed class Discovery(string? qid) : IWikipediaDiscovery
    {
        public int Calls;
        public Task<string?> FindQidAsync(ResolveRequest request, CancellationToken ct)
        {
            Calls++;
            return Task.FromResult(qid);
        }
    }
    private sealed class StubProvider(WikidataEntity[] entities) : IWikidataClient
    {
        public WikidataEntity[] Entities = entities;
        public int Calls;
        public bool Fail;
        public TaskCompletionSource? Hold;
        public TaskCompletionSource Entered = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public async Task<WikidataLookup> FindAsync(string name, string language, string? qid, CancellationToken ct)
        {
            Interlocked.Increment(ref Calls); Entered.TrySetResult();
            if (Hold is not null) await Hold.Task.WaitAsync(ct);
            if (Fail) throw new WikidataUnavailableException("wikidata_unavailable");
            return new(Entities, false);
        }
    }
    private sealed class MemoryCatalog : IGeographicCatalog
    {
        public WikidataEntity[] Entries = [];
        public int Saves;
        public Task<WikidataEntity[]> FindAsync(ResolveRequest request, CancellationToken ct) => Task.FromResult(Entries);
        public Task<Guid> SaveConfirmedAsync(WikidataEntity entity, GeoEntityKind kind, CancellationToken ct)
        {
            Interlocked.Increment(ref Saves);
            var id = entity.CatalogId ?? Guid.NewGuid();
            Entries = [entity with { CatalogId = id, CatalogKind = kind, ExpiresAt = Now.AddDays(30) }];
            return Task.FromResult(id);
        }
    }
}
