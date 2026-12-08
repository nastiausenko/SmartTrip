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
        Console.WriteLine("Commons checks passed: single imageinfo request, photo/license filtering, metadata deduplication, TTL/negative cache, cancellation and protected API. Stub HTTP only.");
    }

    private static async Task ClientChecks()
    {
        Require(CommonsPhotoPolicy.IsPhotograph("image/jpeg", "Castle.jpg", "Views of castle|Towers with flags in Germany", "Castle as seen from southwest", false), "Incidental category flag mention preserves a photograph");
        Require(!CommonsPhotoPolicy.IsPhotograph("image/jpeg", "Country.jpg", "Flags of Germany", "", false), "Actual flag category excluded");
        var clock = new Clock();
        var settings = Settings();
        using var gate = new CommonsRequestGate(settings, clock);
        var handler = new Handler(_ => Pages(File(10, "Paris main.jpg")));
        using var http = new HttpClient(handler);
        var client = new CommonsClient(http, settings, gate, clock);
        var result = await client.FindPhotosAsync(Context with { PrimaryOnly = true }, default);
        Require(handler.Calls == 1 && result.Photos.Length == 1 && result.Photos[0].LicenseUrl.StartsWith("https://creativecommons.org/"), "One licensed imageinfo request only");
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
