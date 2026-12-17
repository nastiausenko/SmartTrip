#region

using System.Net;
using System.Net.Http.Json;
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

#endregion

internal static class CommonsChecks
{
    private static readonly DateTimeOffset Now = new(2026, 12, 8, 12, 0, 0, TimeSpan.Zero);
    private static readonly Guid EntityId = Guid.NewGuid();
    private static readonly PhotoEntityContext Context = new(EntityId, "Q90", ["Paris main.jpg"], ["Paris"], true);

    public static async Task RunAsync()
    {
        await ClientChecks();
        await P18Checks();
        await PngChecks();
        await ServiceChecks();
        await EndpointChecks();
        Console.WriteLine(
            "Commons checks passed: single imageinfo request, photo/license filtering, metadata deduplication, TTL/negative cache, cancellation and protected API. Stub HTTP only.");
    }

    private static async Task ClientChecks()
    {
        Require(
            CommonsPhotoPolicy.IsPhotograph("image/jpeg", "Castle.jpg", "Views of castle|Towers with flags in Germany",
                "Castle as seen from southwest", false), "Incidental category flag mention preserves a photograph");
        Require(!CommonsPhotoPolicy.IsPhotograph("image/jpeg", "Country.jpg", "Flags of Germany", "", false),
            "Actual flag category excluded");
        Require(
            CommonsPhotoPolicy.IsPhotograph("image/png", "Converted city.png", "Cityscapes", "City panorama", false,
                true), "Trusted P18 PNG needs no camera EXIF");
        Require(!CommonsPhotoPolicy.IsPhotograph("image/png", "Flag of a city.png", "Flags of cities", "", false, true),
            "P18 does not bypass flag filtering");
        Require(!CommonsPhotoPolicy.IsPhotograph("image/png", "City map.png", "Maps of cities", "", false, true),
            "P18 does not bypass map filtering");
        Require(!CommonsPhotoPolicy.IsPhotograph("image/svg+xml", "City.svg", "", "", false, true),
            "P18 does not bypass media filtering");
        var clock = new Clock();
        IOptions<CommonsOptions> settings = Settings();
        using var gate = new CommonsRequestGate(settings, clock);
        var handler = new Handler(_ => Pages(File(10, "Paris main.jpg")));
        using var http = new HttpClient(handler);
        var client = new CommonsClient(http, settings, gate, clock);
        var result = await client.FindPhotosAsync(Context with
        {
            PrimaryOnly = true,
        }, default(CancellationToken));
        Require(
            handler.Calls == 1 && result.Photos.Length == 1 &&
            result.Photos[0].LicenseUrl.StartsWith("https://creativecommons.org/"),
            "One licensed imageinfo request only");
    }

    private static async Task P18Checks()
    {
        IOptions<CommonsOptions> settings = Settings();
        var clock = new Clock();
        using var gate = new CommonsRequestGate(settings, clock);
        bool unavailable = false;
        using var handler = new Handler(request =>
        {
            if (request.RequestUri!.Host == "www.wikidata.org")
            {
                Require(
                    request.RequestUri.Query.Contains("property=P18") &&
                    !request.RequestUri.Query.Contains("wbgetentities"), "Only P18 claims requested");
                return new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent("""
                                                {"claims":{"P18":[{"rank":"normal","mainsnak":{"snaktype":"value","datatype":"commonsMedia","datavalue":{"value":"City.jpg"}}}]}}
                                                """),
                };
            }

            Require(request.RequestUri.Query.Contains("City.jpg") && !request.RequestUri.Query.Contains("P180"),
                "Direct P18 requires no P180 lookup");
            return unavailable
                ? new HttpResponseMessage(HttpStatusCode.ServiceUnavailable)
                : Pages(File(30, "City.jpg", thumbnailHost: "thumb.wikimedia.org"));
        });
        using var http = new HttpClient(handler);
        var client = new CommonsClient(http, settings, gate, clock);
        var result = await client.FindPhotosAsync(Context with
        {
            P18Checked = false,
        }, default(CancellationToken));
        Require(handler.Calls == 2 && result.P18?.Single() == "City.jpg" && result.Photos.Length == 1,
            "P18 plus one licensed Commons lookup");
        Require(
            new Uri(result.Photos[0].ThumbnailUrl).Host == "thumb.wikimedia.org" &&
            new Uri(result.Photos[0].OriginalUrl).Host == "upload.wikimedia.org",
            "Both Wikimedia image domains accepted");
        Require(result.Photos[0].EvidenceUrl == "https://www.wikidata.org/wiki/" + Context.Qid, "P18 provenance");
        await client.FindPhotosAsync(Context with
        {
            PrimaryFiles = ["City.jpg"], P18Checked = true,
        }, default(CancellationToken));
        Require(handler.Calls == 3, "Persisted P18 avoids another Wikidata request");
        unavailable = true;
        var partial = await client.FindPhotosAsync(Context with
        {
            P18Checked = false,
        }, default(CancellationToken));
        Require(!partial.Complete && partial.Photos.Length == 0 && partial.P18?.Single() == "City.jpg",
            "Commons outage preserves fetched P18 without negative photo caching");
    }

    private static async Task PngChecks()
    {
        var clock = new Clock();
        IOptions<CommonsOptions> settings = Settings();
        using var gate = new CommonsRequestGate(settings, clock);
        using var handler = new Handler(request =>
        {
            string[] properties =
                Uri.UnescapeDataString(request.RequestUri!.Query).Split('&')
                    .Single(x => x.StartsWith("iiprop=", StringComparison.Ordinal))[7..].Split('|');
            Require(!properties.Contains("metadata"), "Trusted P18 PNG does not fetch unnecessary EXIF metadata");
            return Pages(File(99, "Converted city.png", mime: "image/png"));
        });
        using var http = new HttpClient(handler);
        var client = new CommonsClient(http, settings, gate, clock);
        var context = Context with
        {
            PrimaryFiles = ["Converted city.png"],
            EvidenceUrl = "https://www.wikidata.org/wiki/" + Context.Qid,
            P18Checked = true,
        };
        var result = await client.FindPhotosAsync(context, default(CancellationToken));
        Require(
            handler.Calls == 1 && result.Photos.Length == 1 && result.Photos[0].Author.Length > 0 &&
            result.Photos[0].License == "CC BY-SA 4.0",
            "Stored P18 PNG fetches one licensed imageinfo response without Wikidata or P180 requests");
    }

    private static async Task ServiceChecks()
    {
        var clock = new Clock();
        var store = new Store(clock);
        var provider = new Provider(new CommonsLookup([Photo()], true));
        var service = new PhotoEnrichmentService(store, provider);
        Require((await service.GetAsync(EntityId, default(CancellationToken)))?.Status == "available",
            "Cache miss fetches content");
        await service.GetAsync(EntityId, default(CancellationToken));
        Require(provider.Calls == 1, "Fresh cache avoids API");
        clock.Current = Now.AddDays(7);
        await service.GetAsync(EntityId, default(CancellationToken));
        Require(provider.Calls == 2, "Positive TTL refreshes at boundary");
        provider.Result = new CommonsLookup([], true);
        clock.Current = Now.AddDays(14);
        Require((await service.GetAsync(EntityId, default(CancellationToken)))?.Status == "missing",
            "True miss cached");
        await service.GetAsync(EntityId, default(CancellationToken));
        Require(provider.Calls == 3, "Negative cache avoids API");
        clock.Current = clock.Current.AddHours(6);
        provider.Fail = true;
        Require((await service.GetAsync(EntityId, default(CancellationToken)))?.Status == "temporarilyUnavailable",
            "Outage distinguished from absence");
        int calls = provider.Calls;
        await service.GetAsync(EntityId, default(CancellationToken));
        Require(provider.Calls == calls + 1, "Errors never refresh negative TTL");
        provider.Fail = false;
        provider.Result = new CommonsLookup([Photo()], false, "commons_unavailable");
        Require(
            await service.GetAsync(EntityId, default(CancellationToken)) is { Status: "available", IsComplete: false },
            "Partial section available without positive full-result cache");
        calls = provider.Calls;
        await service.GetAsync(EntityId, default(CancellationToken));
        Require(provider.Calls == calls + 1, "Incomplete discovery is not negative/complete cached");
    }

    private static async Task EndpointChecks()
    {
        var clock = new Clock();
        var store = new Store(clock);
        var provider = new Provider(new CommonsLookup([Photo()], true))
        {
            Hold = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously),
        };
        await using var app = SmartTripHost.Build(new WebApplicationOptions
        {
            EnvironmentName = "Development",
            ApplicationName = typeof(SmartTripHost).Assembly.GetName().Name,
            Args =
            [
                "--Authentication:Mode=LocalDevelopment",
                "--DevAccess:Token=commons-test",
                "--Server:DevelopmentPort=0",
            ],
        }, services =>
        {
            services.AddSingleton<IPhotoCatalog>(store);
            services.AddSingleton<ICommonsClient>(provider);
        });
        await app.StartAsync();
        using var http = new HttpClient
        {
            BaseAddress = new Uri(app.Urls.Single()),
        };
        string path = "/api/v1/place-enrichment/enrich";
        using var unauthorized = await http.PostAsJsonAsync(path, new
        {
            name = "Paris", kind = "city", language = "en",
        });
        Require(unauthorized.StatusCode == HttpStatusCode.Unauthorized && provider.Calls == 0,
            "Authorization unchanged");
        var coordinator = app.Services.GetRequiredService<PhotoCoordinator>();
        using var cancelled = new CancellationTokenSource();
        Task<PhotoSection?> first = coordinator.GetAsync(EntityId, cancelled.Token);
        Task<PhotoSection?>[] waiters = Enumerable.Range(0, 10)
            .Select(_ => coordinator.GetAsync(EntityId, default(CancellationToken))).ToArray();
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
        Require(provider.Calls == 1 && store.Saves == 1,
            "Single-flight owns its scope; cancellation does not cancel other waiters");
    }

    public static async Task PersistenceChecks(string connection)
    {
        var clock = new Clock();
        await using var db =
            new PlaceCatalogDbContext(
                new DbContextOptionsBuilder<PlaceCatalogDbContext>().UseNpgsql(connection).Options);
        IOptions<CatalogCacheOptions> cache = Options.Create(new CatalogCacheOptions());
        var fetch = new CatalogFetchRepository(db, cache, clock);
        var repository = new PhotoCatalogRepository(db, fetch, cache, clock);
        Guid[] ids = await db.Entities.Where(x => x.Kind == GeoEntityKind.City).Select(x => x.Id).Take(2)
            .ToArrayAsync();
        Require(ids.Length == 2, "Confirmed entities supplied by resolver persistence checks");
        db.FetchStates.Add(new FetchState
        {
            Key = $"images:v1:{ids[0]:N}:commons:depicts",
            EntityId = ids[0],
            Outcome = FetchOutcome.NotFound,
            FetchedAt = Now,
            ExpiresAt = Now.AddHours(6),
        });
        db.FetchStates.Add(new FetchState
        {
            Key = $"primary-photo:v1:{ids[0]:N}",
            EntityId = ids[0],
            Outcome = FetchOutcome.NotFound,
            FetchedAt = Now,
            ExpiresAt = Now.AddHours(6),
        });
        db.FetchStates.Add(new FetchState
        {
            Key = $"primary-photo:v2:{ids[0]:N}",
            EntityId = ids[0],
            Outcome = FetchOutcome.NotFound,
            FetchedAt = Now,
            ExpiresAt = Now.AddHours(6),
        });
        db.FetchStates.Add(new FetchState
        {
            Key = $"images:v2:{ids[0]:N}:commons:depicts",
            EntityId = ids[0],
            Outcome = FetchOutcome.NotFound,
            FetchedAt = Now,
            ExpiresAt = Now.AddHours(6),
        });
        await db.SaveChangesAsync();
        Require((await repository.ReadAsync(ids[0], true, default(CancellationToken)))?.State is null,
            "Old negative states cannot suppress the PageImages pipeline");
        await repository.SaveAsync(ids[0], new CommonsLookup([
            Photo(),
            Photo() with
            {
                ProviderId = "M11", SourceUrl = "https://commons.wikimedia.org/wiki/File:Copy.jpg",
            },
        ], true, P18: ["Paris main.jpg"]), default(CancellationToken));
        Require(await db.EntityImages.AnyAsync(x => x.EntityId == ids[0] && x.Role == ImageRole.DestinationCover),
            "Cities persist DestinationCover links");
        Require(
            await db.Facts.AnyAsync(x =>
                x.EntityId == ids[0] && x.PropertyId == "P18" && x.Value == "Paris main.jpg" &&
                x.Provenance.Provider == CatalogProvider.Wikidata), "P18 persisted with Wikidata provenance");
        Require(
            (await fetch.FindFreshAsync(ids[0], CatalogSection.PrimaryImageFact))?.Outcome == FetchOutcome.Available,
            "P18 fetch state matches content");
        var result = await repository.ReadAsync(ids[0], default(CancellationToken));
        Require(result is { Photos.Length: 1, State.Outcome: FetchOutcome.Available },
            "Checksum deduplicates links without discarding source metadata");
        Require(await db.Images.CountAsync(x => x.Provenance.Provider == CatalogProvider.WikimediaCommons) == 2,
            "Distinct licensing/provenance records retained");
        await repository.SaveAsync(ids[1], new CommonsLookup([Photo()], true), default(CancellationToken));
        Require(
            (await repository.ReadAsync(ids[1], default(CancellationToken)))!.Photos[0].ImageId ==
            result!.Photos[0].ImageId, "One provider image shared by multiple entities");
        clock.Current = Now.AddDays(7);
        var expired = await repository.ReadAsync(ids[0], default(CancellationToken));
        Require(expired is { Photos.Length: 0, State: null }, "Expired metadata is not served");
        await repository.SaveAsync(ids[0], new CommonsLookup([
            Photo() with
            {
                RetrievedAt = clock.Current, Author = "Updated author",
            },
        ], true), default(CancellationToken));
        Require((await repository.ReadAsync(ids[0], default(CancellationToken)))!.Photos[0].Author == "Updated author",
            "Stale metadata refreshed in place");
        await Task.WhenAll(ids.Select(async id =>
        {
            await using var parallel = new PlaceCatalogDbContext(new DbContextOptionsBuilder<PlaceCatalogDbContext>()
                .UseNpgsql(connection).Options);
            var repo = new PhotoCatalogRepository(parallel, new CatalogFetchRepository(parallel, cache, clock), cache,
                clock);
            await repo.SaveAsync(id, new CommonsLookup([
                Photo() with
                {
                    ProviderId = "M12", Checksum = "differenthash", RetrievedAt = clock.Current,
                },
            ], true), default(CancellationToken));
        }));
        Require(await db.Images.CountAsync(x => x.Provenance.SourceId == "M12") == 1,
            "Concurrent first image insertion deduplicated across entities");
        await repository.SaveAsync(ids[0], new CommonsLookup([], true), default(CancellationToken));
        Require(
            await repository.ReadAsync(ids[0], default(CancellationToken)) is
                { Photos.Length: 0, State.Outcome: FetchOutcome.NotFound },
            "Persistent negative cache atomically replaces links");
        Require((await repository.ReadAsync(ids[1], default(CancellationToken)))!.Photos.Length == 1,
            "Removing one entity's images preserves shared use");
        await repository.SaveAsync(ids[0], new CommonsLookup([
            Photo() with
            {
                RetrievedAt = clock.Current,
            },
        ], true), true, default(CancellationToken));
        Require(
            await repository.ReadAsync(ids[0], true, default(CancellationToken)) is
                { Photos.Length: 1, State.Outcome: FetchOutcome.Available },
            "Primary-photo scope has independent persisted TTL");
        Require((await repository.ReadAsync(ids[0], false, default(CancellationToken)))?.State is null,
            "Positive primary result invalidates a contradictory gallery negative without marking the gallery fetched");
        await repository.SaveAsync(ids[0], new CommonsLookup([
            Photo() with
            {
                RetrievedAt = clock.Current,
            },
            Photo() with
            {
                ProviderId = "M99", Checksum = "gallery99", RetrievedAt = clock.Current,
            },
        ], true), default(CancellationToken));
        await repository.SaveAsync(ids[0], new CommonsLookup([
            Photo() with
            {
                RetrievedAt = clock.Current,
            },
        ], true), true, default(CancellationToken));
        Require((await repository.ReadAsync(ids[0], false, default(CancellationToken)))!.Photos.Length == 2,
            "Primary refresh never deletes existing gallery links");
        Console.WriteLine(
            "Commons PostgreSQL checks passed: provider/checksum deduplication, many-to-many reuse, metadata refresh, TTL, concurrent insert and negative caching.");
    }

    private static CommonsPhoto Photo()
    {
        return new CommonsPhoto("M10", "https://upload.wikimedia.org/original.jpg",
            "https://upload.wikimedia.org/thumb.jpg", 1600, 900,
            "Example author", null, "CC BY-SA 4.0", "https://creativecommons.org/licenses/by-sa/4.0/",
            "Example author · CC BY-SA 4.0",
            "https://commons.wikimedia.org/wiki/File:Paris.jpg", "1", "hash10", "Paris",
            "https://www.wikidata.org/wiki/Q90", true, Now);
    }

    private static IOptions<CommonsOptions> Settings()
    {
        return Options.Create(new CommonsOptions
        {
            UserAgent = "SmartTrip.Tests/1.0 (https://example.org/contact)", RequestsPerMinute = 120,
        });
    }

    private static HttpResponseMessage Pages(params object[] pages)
    {
        return Json(new
        {
            batchcomplete = true,
            query = new
            {
                pages,
            },
        });
    }

    private static object File(
        int id,
        string title,
        string license = "CC BY-SA 4.0",
        string? checksum = null,
        string thumbnailHost = "upload.wikimedia.org",
        string mime = "image/jpeg")
    {
        Dictionary<string, object> fields = new();
        foreach ((string key, string value) in new Dictionary<string, string>
            {
                ["Artist"] = "<a href=\"//commons.wikimedia.org/wiki/User:Example\">Example author</a>",
                ["Credit"] = "Own work",
                ["Attribution"] = "Please credit author",
                ["LicenseShortName"] = license,
                ["LicenseUrl"] = "https://creativecommons.org/licenses/by-sa/4.0/",
                ["Categories"] = "Photographs of Paris",
                ["ImageDescription"] = "View of Paris",
            })
        {
            fields[key] = new
            {
                value,
            };
        }

        return new
        {
            pageid = id,
            ns = 6,
            title = "File:" + title,
            lastrevid = 100,
            imageinfo = new[]
            {
                new
                {
                    url = "https://upload.wikimedia.org/" + id + ".jpg",
                    thumburl = "https://" + thumbnailHost + "/thumb/" + id + ".jpg",
                    descriptionurl = "https://commons.wikimedia.org/wiki/File:" + title.Replace(' ', '_'),
                    mime,
                    width = 1600,
                    height = 900,
                    sha1 = checksum ?? "hash" + id,
                    timestamp = "2026-12-08T12:00:00Z",
                    extmetadata = fields,
                },
            },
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
                        new
                        {
                            rank = "normal",
                            mainsnak = new
                            {
                                snaktype = "value",
                                datavalue = new
                                {
                                    value = new
                                    {
                                        id = relevant.Contains(id) ? "Q90" : "Q1",
                                    },
                                },
                            },
                        },
                    },
                },
            }),
        });
    }

    private static HttpResponseMessage Json(object body)
    {
        return new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json"),
        };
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

        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            Calls++;
            return Task.FromResult(respond(request));
        }
    }

    private sealed class SlowHandler : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            await Task.Delay(TimeSpan.FromSeconds(10), cancellationToken);
            return Json(new
            {
                batchcomplete = true,
            });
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
                Photos = current.ExpiresAt > clock.Current ? current.Photos : [],
            });
        }

        public Task SaveAsync(Guid entityId, CommonsLookup lookup, CancellationToken cancellationToken)
        {
            Saves++;
            var expires = clock.Current + (lookup.Photos.Length == 0 ? TimeSpan.FromHours(6) : TimeSpan.FromDays(7));
            EnrichmentPhoto[] photos = lookup.Photos.Select(x => new EnrichmentPhoto(Guid.NewGuid(), "wikimediaCommons",
                x.ProviderId, x.OriginalUrl,
                x.ThumbnailUrl, x.Width, x.Height, x.Author, x.AuthorUrl, x.License, x.LicenseUrl, x.Attribution,
                x.SourceUrl, x.AltText, x.EvidenceUrl)).ToArray();
            current = new PhotoCache(Context, lookup.Complete
                ? new FetchState
                {
                    Key = CatalogCacheKey.Photos(entityId),
                    EntityId = entityId,
                    Outcome = photos.Length == 0 ? FetchOutcome.NotFound : FetchOutcome.Available,
                    FetchedAt = clock.Current,
                    ExpiresAt = expires,
                }
                : null, photos, expires);
            return Task.CompletedTask;
        }
    }
}
