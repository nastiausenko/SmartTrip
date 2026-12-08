using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Microsoft.AspNetCore.Builder;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;
using SmartTrip.Api;
using SmartTrip.Api.Data.PlaceEnrichment;
using SmartTrip.Api.Features.PlaceEnrichment;
using SmartTrip.Api.Integrations.WikimediaCommons;

internal static class CommonsChecks
{
    private static readonly DateTimeOffset Now = new(2026, 12, 8, 12, 0, 0, TimeSpan.Zero);
    private static readonly Guid EntityId = Guid.NewGuid();
    private static readonly PhotoEntityContext Context = new(EntityId, "Q90", ["Paris main.jpg"], ["Paris"], true);

    public static async Task RunAsync()
    {
        await ClientChecks();
        await ServiceChecks();
        await EndpointChecks();
        Console.WriteLine("Commons checks passed: P18, P180/category relevance, photo/license filtering, checksum deduplication, TTL/negative cache, single-flight/cancellation, timeout/errors, partial results and protected API. Stub HTTP only.");
    }

    private static async Task ClientChecks()
    {
        var clock = new Clock();
        var settings = Settings();
        using var gate = new CommonsRequestGate(settings, clock);
        var handler = new Handler(request =>
        {
            Require(request.Headers.UserAgent.ToString().Contains("SmartTrip.Tests"), "Identified User-Agent");
            var query = Uri.UnescapeDataString(request.RequestUri!.Query);
            Require(query.Contains("maxlag=5"), "maxlag required");
            if (query.Contains("titles="))
            {
                Require(query.Contains("iiurlwidth=960"), "Mobile thumbnail size requested");
                return Pages(File(10, "Paris main.jpg"));
            }

            if (query.Contains("generator=search"))
            {
                Require(query.Contains("haswbstatement:P180=Q90"), "Search anchored to exact QID");
                return Pages(File(20, "Paris skyline.jpg"), File(21, "Wrong city.jpg"), File(22, "Flag of Paris.jpg"),
                    File(23, "Restricted.jpg", license: "CC BY-NC 4.0"), File(24, "Duplicate.jpg", checksum: "hash10"));
            }

            if (query.Contains("generator=categorymembers"))
            {
                return Pages(File(25, "Paris panorama.jpg"), File(26, "Unverified.jpg"));
            }

            return Statements([20, 21, 22, 23, 24, 25, 26], [20, 22, 23, 24, 25]);
        });
        using var http = new HttpClient(handler);
        var client = new CommonsClient(http, settings, gate, clock);
        var result = await client.FindPhotosAsync(Context, default);
        Require(handler.Calls == 4 && result.Complete && result.Photos.Length == 3, "Bounded primary + additional photo acquisition");
        Require(result.Photos[0].ProviderId == "M10" && result.Photos[0].IsPrimary, "P18 preferred as main image");
        Require(result.Photos.Select(x => x.ProviderId).SequenceEqual(["M10", "M20", "M25"]), "Exact depicts evidence, license filtering and checksum deduplication");
        var beforePrimary = handler.Calls;
        var primaryOnly = await client.FindPhotosAsync(Context with { PrimaryOnly = true }, default);
        Require(handler.Calls == beforePrimary + 1 && primaryOnly.Complete && primaryOnly.Photos is [{ IsPrimary: true }], "Primary-only cold path stops after licensed P18 metadata, without gallery discovery");
        var beforeFallback = handler.Calls;
        var primaryFallback = await client.FindPhotosAsync(Context with { PrimaryOnly = true, PrimaryFiles = [] }, default);
        Require(handler.Calls == beforeFallback + 2 && primaryFallback.Complete && primaryFallback.Photos is [{ ProviderId: "M20" }],
            "Without P18 a thumbnail uses exact QID search plus P180 verification, without unnecessary category discovery");
        Require(result.Photos.All(x => !x.Author.Contains('<') && x.AuthorUrl == "https://commons.wikimedia.org/wiki/User:Example" && x.Attribution.Contains("CC BY-SA 4.0") && x.SourceUrl.StartsWith("https://commons.wikimedia.org/")), "Plain-text attribution and source preserved");
        Require(!CommonsPhotoPolicy.IsPhotograph("image/svg+xml", "Photo", "", "", true), "Vector rejected");
        Require(!CommonsPhotoPolicy.IsPhotograph("image/jpeg", "Map of Paris", "", "", true), "Maps rejected");
        Require(!CommonsPhotoPolicy.IsPhotograph("image/jpeg", "Coat of arms", "", "", true), "Coats of arms rejected");
        Require(CommonsPhotoPolicy.LicenseUrl("CC BY-SA 4.0", "https://evil.example/licenses/by-sa/4.0/", "") is null, "Untrusted license URL rejected");
        Require(CommonsPhotoPolicy.LicenseUrl("CC BY-SA 4.0", "https://creativecommons.org/licenses/by-sa/4.0/", "trademarked") is null, "Restricted content rejected");
        Require(CommonsPhotoPolicy.LicenseUrl("CC0", "https://creativecommons.org/publicdomain/zero/1.0/", "") is not null, "CC0 supported");
        Require(CommonsPhotoPolicy.LicenseUrl("Public domain", "https://commons.wikimedia.org/wiki/Help:Public_domain", "") is not null, "Public-domain Commons policy supported");

        using var emptyGate = new CommonsRequestGate(settings, clock);
        using var emptyHttp = new HttpClient(new Handler(_ => Json(new { batchcomplete = true })));
        var empty = await new CommonsClient(emptyHttp, settings, emptyGate, clock).FindPhotosAsync(Context with { PrimaryFiles = [], Categories = [] }, default);
        Require(empty.Complete && empty.Photos.Length == 0, "Absence is not provider failure");

        using var limitedGate = new CommonsRequestGate(settings, clock);
        var limitedHandler = new Handler(_ =>
        {
            var response = new HttpResponseMessage(HttpStatusCode.TooManyRequests);
            response.Headers.RetryAfter = new RetryConditionHeaderValue(TimeSpan.FromSeconds(23));
            return response;
        });
        using var limitedHttp = new HttpClient(limitedHandler);
        var limitedClient = new CommonsClient(limitedHttp, settings, limitedGate, clock);
        await Unavailable(() => limitedClient.FindPhotosAsync(Context, default), "commons_rate_limited");
        await Unavailable(() => limitedClient.FindPhotosAsync(Context, default), "commons_rate_limited");
        Require(limitedHandler.Calls == 1, "Retry-After suppresses subsequent API requests");

        using var partialGate = new CommonsRequestGate(settings, clock);
        using var partialHttp = new HttpClient(new Handler(request => request.RequestUri!.Query.Contains("titles=") ? Pages(File(10, "Paris main.jpg")) : new HttpResponseMessage(HttpStatusCode.ServiceUnavailable)));
        var partial = await new CommonsClient(partialHttp, settings, partialGate, clock).FindPhotosAsync(Context, default);
        Require(!partial.Complete && partial.Photos.Length == 1 && partial.ErrorCode == "commons_rate_limited", "P18 survives additional-provider failure without false success cache");

        using var malformedGate = new CommonsRequestGate(settings, clock);
        using var malformedHttp = new HttpClient(new Handler(_ => Json(new { unexpected = true })));
        await Unavailable(() => new CommonsClient(malformedHttp, settings, malformedGate, clock).FindPhotosAsync(Context, default), "commons_invalid_response");

        using var maxlagGate = new CommonsRequestGate(settings, clock);
        using var maxlagHttp = new HttpClient(new Handler(_ => Json(new { error = new { code = "maxlag" } })));
        await Unavailable(() => new CommonsClient(maxlagHttp, settings, maxlagGate, clock).FindPhotosAsync(Context, default), "commons_rate_limited");

        var shortSettings = Options.Create(new CommonsOptions { UserAgent = settings.Value.UserAgent, TimeoutSeconds = 1 });
        using var timeoutGate = new CommonsRequestGate(shortSettings, clock);
        using var slowHttp = new HttpClient(new SlowHandler());
        await Unavailable(() => new CommonsClient(slowHttp, shortSettings, timeoutGate, clock).FindPhotosAsync(Context, default), "commons_timeout");
        using var cancelled = new CancellationTokenSource();
        cancelled.Cancel();
        try
        {
            await new CommonsClient(slowHttp, shortSettings, timeoutGate, clock).FindPhotosAsync(Context, cancelled.Token);
            throw new InvalidOperationException("Cancellation ignored.");
        }
        catch (OperationCanceledException)
        {
        }
    }

    private static async Task ServiceChecks()
    {
        var clock = new Clock();
        var store = new Store(clock);
        var provider = new Provider(new CommonsLookup([Photo()], true));
        var service = new PhotoEnrichmentService(store, provider);
        Require((await service.GetAsync(EntityId, default))?.Status == "available", "Cache miss fetches content");
        await service.GetAsync(EntityId, default);
        Require(provider.Calls == 1, "Fresh cache avoids API");
        clock.Current = Now.AddDays(7);
        await service.GetAsync(EntityId, default);
        Require(provider.Calls == 2, "Positive TTL refreshes at boundary");
        provider.Result = new CommonsLookup([], true);
        clock.Current = Now.AddDays(14);
        Require((await service.GetAsync(EntityId, default))?.Status == "missing", "True miss cached");
        await service.GetAsync(EntityId, default);
        Require(provider.Calls == 3, "Negative cache avoids API");
        clock.Current = clock.Current.AddHours(6);
        provider.Fail = true;
        Require((await service.GetAsync(EntityId, default))?.Status == "temporarilyUnavailable", "Outage distinguished from absence");
        var calls = provider.Calls;
        await service.GetAsync(EntityId, default);
        Require(provider.Calls == calls + 1, "Errors never refresh negative TTL");
        provider.Fail = false;
        provider.Result = new CommonsLookup([Photo()], false, "commons_unavailable");
        Require((await service.GetAsync(EntityId, default)) is { Status: "available", IsComplete: false }, "Partial section available without positive full-result cache");
        calls = provider.Calls;
        await service.GetAsync(EntityId, default);
        Require(provider.Calls == calls + 1, "Incomplete discovery is not negative/complete cached");
    }

    private static async Task EndpointChecks()
    {
        var clock = new Clock();
        var store = new Store(clock);
        var provider = new Provider(new CommonsLookup([Photo()], true)) { Hold = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        await using var app = SmartTripHost.Build(new WebApplicationOptions
        {
            EnvironmentName = "Development",
            ApplicationName = typeof(SmartTripHost).Assembly.GetName().Name,
            Args = ["--Authentication:Mode=LocalDevelopment", "--DevAccess:Token=commons-test", "--Server:DevelopmentPort=0"]
        }, services =>
        {
            services.AddSingleton<IPhotoCatalog>(store);
            services.AddSingleton<ICommonsClient>(provider);
        });
        await app.StartAsync();
        using var http = new HttpClient { BaseAddress = new Uri(app.Urls.Single()) };
        var path = $"/api/v1/geo-entities/{EntityId}/enrichment?language=uk&include=photos";
        using var unauthorized = await http.GetAsync(path);
        Require(unauthorized.StatusCode == HttpStatusCode.Unauthorized && provider.Calls == 0, "Authorization unchanged");
        var coordinator = app.Services.GetRequiredService<PhotoCoordinator>();
        using var cancelled = new CancellationTokenSource();
        var first = coordinator.GetAsync(EntityId, cancelled.Token);
        var waiters = Enumerable.Range(0, 10).Select(_ => coordinator.GetAsync(EntityId, default)).ToArray();
        await provider.Entered.Task.WaitAsync(TimeSpan.FromSeconds(3));
        cancelled.Cancel();
        provider.Hold.SetResult();
        try
        {
            await first;
            throw new InvalidOperationException("Waiter cancellation ignored.");
        }
        catch (OperationCanceledException)
        {
        }

        await Task.WhenAll(waiters);
        Require(provider.Calls == 1 && store.Saves == 1, "Single-flight owns its scope; cancellation does not cancel other waiters");
        http.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", "commons-test");
        using var response = await http.GetAsync(path);
        using var body = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        Require(response.StatusCode == HttpStatusCode.OK && body.RootElement.GetProperty("photos").GetProperty("primary").GetProperty("providerId").GetString() == "M10", "Extensible photos section contract");
        using var thumbnailResponse = await http.GetAsync(path + "&photoLimit=1");
        using var thumbnailBody = JsonDocument.Parse(await thumbnailResponse.Content.ReadAsStringAsync());
        Require(thumbnailResponse.StatusCode == HttpStatusCode.OK && thumbnailBody.RootElement.GetProperty("photos").GetProperty("additional").GetArrayLength() == 0, "Explicit thumbnail scope preserves the extensible response contract");
        using var invalidLimit = await http.GetAsync(path + "&photoLimit=0");
        Require(invalidLimit.StatusCode == HttpStatusCode.BadRequest, "Unsupported photo scope rejected");
        using var otherLanguage = await http.GetAsync(path.Replace("language=uk", "language=en"));
        Require(otherLanguage.StatusCode == HttpStatusCode.OK && provider.Calls == 1, "Photo cache reused across languages");
        clock.Current = Now.AddDays(7);
        provider.Result = new CommonsLookup([], true);
        using var noPhotos = await http.GetAsync(path);
        Require(noPhotos.StatusCode == HttpStatusCode.OK && (await noPhotos.Content.ReadAsStringAsync()).Contains("missing"), "No photos does not fail the whole request");
        clock.Current = clock.Current.AddHours(6);
        provider.Fail = true;
        using var outage = await http.GetAsync(path);
        Require(outage.StatusCode == HttpStatusCode.OK && (await outage.Content.ReadAsStringAsync()).Contains("temporarilyUnavailable"), "Outage reported inside photos section");
        using var invalid = await http.GetAsync(path + ",unknown");
        Require(invalid.StatusCode == HttpStatusCode.BadRequest, "Unknown includes rejected");
        using var missing = await http.GetAsync($"/api/v1/geo-entities/{Guid.NewGuid()}/enrichment?include=photos");
        Require(missing.StatusCode == HttpStatusCode.NotFound, "Unknown entity distinguished from missing photos");
    }

    public static async Task PersistenceChecks(string connection)
    {
        var clock = new Clock();
        await using var db = new PlaceCatalogDbContext(new DbContextOptionsBuilder<PlaceCatalogDbContext>().UseNpgsql(connection).Options);
        var cache = Options.Create(new CatalogCacheOptions());
        var fetch = new CatalogFetchRepository(db, cache, clock);
        var repository = new PhotoCatalogRepository(db, fetch, cache, clock);
        var ids = await db.Entities.Where(x => x.Kind == GeoEntityKind.City).Select(x => x.Id).Take(2).ToArrayAsync();
        Require(ids.Length == 2, "Confirmed entities supplied by resolver persistence checks");
        await repository.SaveAsync(ids[0], new CommonsLookup([Photo(), Photo() with { ProviderId = "M11", SourceUrl = "https://commons.wikimedia.org/wiki/File:Copy.jpg" }], true), default);
        var result = await repository.ReadAsync(ids[0], default);
        Require(result is { Photos.Length: 1, State.Outcome: FetchOutcome.Available }, "Checksum deduplicates links without discarding source metadata");
        Require(await db.Images.CountAsync(x => x.Provenance.Provider == CatalogProvider.WikimediaCommons) == 2, "Distinct licensing/provenance records retained");
        await repository.SaveAsync(ids[1], new CommonsLookup([Photo()], true), default);
        Require((await repository.ReadAsync(ids[1], default))!.Photos[0].ImageId == result!.Photos[0].ImageId, "One provider image shared by multiple entities");
        clock.Current = Now.AddDays(7);
        var expired = await repository.ReadAsync(ids[0], default);
        Require(expired is { Photos.Length: 0, State: null }, "Expired metadata is not served");
        await repository.SaveAsync(ids[0], new CommonsLookup([Photo() with { RetrievedAt = clock.Current, Author = "Updated author" }], true), default);
        Require((await repository.ReadAsync(ids[0], default))!.Photos[0].Author == "Updated author", "Stale metadata refreshed in place");
        await Task.WhenAll(ids.Select(async id =>
        {
            await using var parallel = new PlaceCatalogDbContext(new DbContextOptionsBuilder<PlaceCatalogDbContext>().UseNpgsql(connection).Options);
            var repo = new PhotoCatalogRepository(parallel, new CatalogFetchRepository(parallel, cache, clock), cache, clock);
            await repo.SaveAsync(id, new CommonsLookup([Photo() with { ProviderId = "M12", Checksum = "differenthash", RetrievedAt = clock.Current }], true), default);
        }));
        Require(await db.Images.CountAsync(x => x.Provenance.SourceId == "M12") == 1, "Concurrent first image insertion deduplicated across entities");
        await repository.SaveAsync(ids[0], new CommonsLookup([], true), default);
        Require((await repository.ReadAsync(ids[0], default)) is { Photos.Length: 0, State.Outcome: FetchOutcome.NotFound }, "Persistent negative cache atomically replaces links");
        Require((await repository.ReadAsync(ids[1], default))!.Photos.Length == 1, "Removing one entity's images preserves shared use");
        await repository.SaveAsync(ids[0], new CommonsLookup([Photo() with { RetrievedAt = clock.Current }], true), true, default);
        Require((await repository.ReadAsync(ids[0], true, default)) is { Photos.Length: 1, State.Outcome: FetchOutcome.Available }, "Primary-photo scope has independent persisted TTL");
        Require((await repository.ReadAsync(ids[0], false, default))?.State is null, "Positive primary result invalidates a contradictory gallery negative without marking the gallery fetched");
        await repository.SaveAsync(ids[0], new CommonsLookup([Photo() with { RetrievedAt = clock.Current }, Photo() with { ProviderId = "M99", Checksum = "gallery99", RetrievedAt = clock.Current }], true), default);
        await repository.SaveAsync(ids[0], new CommonsLookup([Photo() with { RetrievedAt = clock.Current }], true), true, default);
        Require((await repository.ReadAsync(ids[0], false, default))!.Photos.Length == 2, "Primary refresh never deletes existing gallery links");
        Console.WriteLine("Commons PostgreSQL checks passed: provider/checksum deduplication, many-to-many reuse, metadata refresh, TTL, concurrent insert and negative caching.");
    }

    private static CommonsPhoto Photo()
    {
        return new CommonsPhoto("M10", "https://upload.wikimedia.org/original.jpg", "https://upload.wikimedia.org/thumb.jpg", 1600, 900,
            "Example author", null, "CC BY-SA 4.0", "https://creativecommons.org/licenses/by-sa/4.0/", "Example author · CC BY-SA 4.0",
            "https://commons.wikimedia.org/wiki/File:Paris.jpg", "1", "hash10", "Paris", "https://www.wikidata.org/wiki/Q90", true, Now);
    }

    private static IOptions<CommonsOptions> Settings()
    {
        return Options.Create(new CommonsOptions { UserAgent = "SmartTrip.Tests/1.0 (https://example.org/contact)", RequestsPerMinute = 120 });
    }

    private static HttpResponseMessage Pages(params object[] pages)
    {
        return Json(new { batchcomplete = true, query = new { pages } });
    }

    private static object File(int id, string title, string license = "CC BY-SA 4.0", string? checksum = null)
    {
        var fields = new Dictionary<string, object>();
        foreach (var (key, value) in new Dictionary<string, string>
        {
            ["Artist"] = "<a href=\"//commons.wikimedia.org/wiki/User:Example\">Example author</a>", ["Credit"] = "Own work", ["Attribution"] = "Please credit author",
            ["LicenseShortName"] = license, ["LicenseUrl"] = "https://creativecommons.org/licenses/by-sa/4.0/",
            ["Categories"] = "Photographs of Paris", ["ImageDescription"] = "View of Paris"
        })
        {
            fields[key] = new { value };
        }

        return new
        {
            pageid = id, ns = 6, title = "File:" + title, lastrevid = 100,
            imageinfo = new[]
            {
                new
                {
                    url = "https://upload.wikimedia.org/" + id + ".jpg", thumburl = "https://upload.wikimedia.org/thumb/" + id + ".jpg",
                    descriptionurl = "https://commons.wikimedia.org/wiki/File:" + title.Replace(' ', '_'), mime = "image/jpeg",
                    width = 1600, height = 900, sha1 = checksum ?? "hash" + id, timestamp = "2026-12-08T12:00:00Z", extmetadata = fields
                }
            }
        };
    }

    private static HttpResponseMessage Statements(int[] ids, int[] relevant)
    {
        return Json(new
        {
            entities = ids.ToDictionary(id => "M" + id, id => new
            {
                statements = new
                {
                    P180 = new[]
                    {
                        new { rank = "normal", mainsnak = new { snaktype = "value", datavalue = new { value = new { id = relevant.Contains(id) ? "Q90" : "Q1" } } } }
                    }
                }
            })
        });
    }

    private static HttpResponseMessage Json(object body)
    {
        return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json") };
    }

    private static void Require(bool condition, string message)
    {
        if (!condition)
        {
            throw new InvalidOperationException(message);
        }
    }

    private static async Task Unavailable(Func<Task> action, string code)
    {
        try
        {
            await action();
        }
        catch (CommonsUnavailableException error) when (error.Code == code)
        {
            return;
        }

        throw new InvalidOperationException("Expected " + code);
    }

    private sealed class Clock : TimeProvider
    {
        public DateTimeOffset Current = Now;
        public override DateTimeOffset GetUtcNow()
        {
            return Current;
        }
    }

    private sealed class Handler(Func<HttpRequestMessage, HttpResponseMessage> respond) : HttpMessageHandler
    {
        public int Calls;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            Calls++;
            return Task.FromResult(respond(request));
        }
    }

    private sealed class SlowHandler : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            await Task.Delay(TimeSpan.FromSeconds(10), cancellationToken);
            return Json(new { batchcomplete = true });
        }
    }

    private sealed class Provider(CommonsLookup result) : ICommonsClient
    {
        public CommonsLookup Result = result;
        public int Calls;
        public bool Fail;
        public TaskCompletionSource? Hold;
        public TaskCompletionSource Entered = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public async Task<CommonsLookup> FindPhotosAsync(PhotoEntityContext entity, CancellationToken cancellationToken)
        {
            Interlocked.Increment(ref Calls);
            Entered.TrySetResult();
            if (Hold is not null)
            {
                await Hold.Task.WaitAsync(cancellationToken);
            }

            if (Fail)
            {
                throw new CommonsUnavailableException("commons_unavailable");
            }

            return Result;
        }
    }

    private sealed class Store(Clock clock) : IPhotoCatalog
    {
        private PhotoCache current = new(Context, null, [], null);
        public int Saves;
        public Task<PhotoCache?> ReadAsync(Guid entityId, CancellationToken cancellationToken)
        {
            if (entityId != EntityId)
            {
                return Task.FromResult<PhotoCache?>(null);
            }

            return Task.FromResult<PhotoCache?>(current with
            {
                State = current.State?.ExpiresAt > clock.Current ? current.State : null,
                Photos = current.ExpiresAt > clock.Current ? current.Photos : []
            });
        }

        public Task SaveAsync(Guid entityId, CommonsLookup lookup, CancellationToken cancellationToken)
        {
            Saves++;
            var expires = clock.Current + (lookup.Photos.Length == 0 ? TimeSpan.FromHours(6) : TimeSpan.FromDays(7));
            var photos = lookup.Photos.Select(x => new EnrichmentPhoto(Guid.NewGuid(), "wikimediaCommons", x.ProviderId, x.OriginalUrl,
                x.ThumbnailUrl, x.Width, x.Height, x.Author, x.AuthorUrl, x.License, x.LicenseUrl, x.Attribution, x.SourceUrl, x.AltText, x.EvidenceUrl)).ToArray();
            current = new PhotoCache(Context, lookup.Complete ? new FetchState
            {
                Key = CatalogCacheKey.Photos(entityId), EntityId = entityId, Outcome = photos.Length == 0 ? FetchOutcome.NotFound : FetchOutcome.Available,
                FetchedAt = clock.Current, ExpiresAt = expires
            } : null, photos, expires);
            return Task.CompletedTask;
        }
    }
}
