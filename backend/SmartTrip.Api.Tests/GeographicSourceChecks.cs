#region

using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Data.PlaceEnrichment;
using SmartTrip.Api.Features.PlaceEnrichment;

#endregion

internal static class GeographicSourceChecks
{
    public static async Task RunAsync()
    {
        await WikidataDestinationChecks.RunAsync();
        var request = new ResolveRequest(null, "Paris", "city", "en", new ResolveCoordinate(48.8566, 2.3522));
        var result =
            new GeographicLookup(
            [
                new GeographicEntitySnapshot("Q90", "", [new GeographicName("en", "Paris", true)], [], [], "FR", [], [],
                    request.Coordinate, [], [], CatalogKind: GeoEntityKind.City),
            ], false);
        var placeRequest = request with
        {
            Name = "museum", Kind = "place", CountryCode = "FR",
        };
        var near = result.Entities[0] with
        {
            CatalogKind = GeoEntityKind.Place,
            Names = [new GeographicName("en", "Museum (Paris)", true), new GeographicName("uk", "Музей", false)],
        };
        var far = near with
        {
            Qid = "Q91", Coordinate = new ResolveCoordinate(0, 0),
        };
        if (GeographicMatcher.Match(placeRequest, [far, near]).Candidates.SingleOrDefault()?.Qid != near.Qid ||
            GeographicMatcher.Match(placeRequest with
            {
                Name = "Музей", Language = "en",
            }, [near]).Status != "resolved" ||
            GeographicMatcher.Match(placeRequest with
            {
                CountryCode = "DE",
            }, [near]).Status != "notFound" ||
            GeographicMatcher.Match(placeRequest, [
                near,
                near with
                {
                    Qid = "Q92",
                },
            ]).Status != "resolved")
        {
            throw new Exception(
                "Place matching must consider aliases, case, qualifiers, country and distance independently of ranking");
        }

        if (GeographicMatcher.Match(placeRequest, [near, near, far]).Status != "resolved" ||
            GeographicMatcher.Match(placeRequest, [near, near]).Candidates.Length != 1 ||
            GeographicMatcher.Match(placeRequest, [near], true).Status != "resolved")
        {
            throw new Exception("QID duplicates and truncation must not block the best valid Place");
        }

        var exactAlias = near with
        {
            Qid = "Q501",
            Names = [new GeographicName("en", "Official museum", true), new GeographicName("uk", "Museum", false)],
            Coordinate = new ResolveCoordinate(48.857, 2.3522),
        };
        var exactLabel = exactAlias with
        {
            Qid = "Q502",
            Names = [new GeographicName("en", "Museum", true)],
            Coordinate = new ResolveCoordinate(48.8575, 2.3522),
        };
        if (GeographicMatcher.Match(placeRequest, [near, exactAlias]).Candidates.Single().Qid != exactAlias.Qid ||
            GeographicMatcher.Match(placeRequest, [near, exactAlias, exactLabel]).Candidates.Single().Qid !=
            exactAlias.Qid)
        {
            throw new Exception(
                "Exact labels and aliases must rank above qualifier removal, then use proximity without penalizing aliases");
        }

        var closest = exactLabel with
        {
            Qid = "Q999", Coordinate = near.Coordinate,
        };
        if (GeographicMatcher.Match(placeRequest, [exactLabel, closest]).Candidates.Single().Qid != closest.Qid ||
            GeographicMatcher.Match(placeRequest, [closest, exactLabel]).Candidates.Single().Qid != closest.Qid ||
            GeographicMatcher.Match(placeRequest, [
                far,
                near with
                {
                    Coordinate = null,
                },
            ], true).Status != "notFound" ||
            GeographicMatcher.Match(placeRequest, [
                far,
                near with
                {
                    Qid = far.Qid,
                },
            ]).Status != "resolved")
        {
            throw new Exception(
                "Distance, input-order independence, invalid duplicates and empty best-match sets must be handled");
        }

        var cityRequest = placeRequest with
        {
            Kind = "city",
        };
        if (GeographicMatcher.Match(cityRequest, [
                near with
                {
                    CatalogKind = GeoEntityKind.City, Names = [new GeographicName("en", "Museum", true)],
                },
            ], true).Status != "resolved")
        {
            throw new Exception("Shared best-match must not block a valid city on search continuation");
        }

        await WikidataPlaceChecks.RunAsync();
        Console.WriteLine(
            "Shared geographic source checks passed: independent names, aliases, coordinates, best-match ranking and P18 metadata.");
    }

    public static async Task PersistenceChecks(string connection)
    {
        await using var db =
            new PlaceCatalogDbContext(
                new DbContextOptionsBuilder<PlaceCatalogDbContext>().UseNpgsql(connection).Options);
        IOptions<CatalogCacheOptions> cache = Options.Create(new CatalogCacheOptions());
        var repository = new GeographicCatalogRepository(db, new CatalogFetchRepository(db, cache, TimeProvider.System),
            cache, TimeProvider.System);
        foreach (string qid in new[]
            {
                "Q90",
                "Q2090",
            })
        {
            var entity = new GeographicEntitySnapshot(qid, "100", [new GeographicName("en", qid, true)], [], [], null,
                [], [], new ResolveCoordinate(48.8566, 2.3522), [], [],
                CatalogKind: GeoEntityKind.City, RetrievedAt: DateTimeOffset.UtcNow,
                Provider: CatalogProvider.Wikipedia,
                Metadata: new WikipediaMetadata("City.jpg", null, "en", "https://en.wikipedia.org/wiki/Paris"));
            await repository.SaveConfirmedAsync(entity, GeoEntityKind.City, default(CancellationToken));
            if (qid == "Q90")
            {
                var id = await repository.SaveConfirmedAsync(entity with
                {
                    Provider = CatalogProvider.Wikidata,
                    Metadata = null,
                    Facts = new Dictionary<string, string[]>
                    {
                        ["P18"] = ["City.jpg"],
                    },
                }, GeoEntityKind.City, default(CancellationToken));
                var original = await db.Facts.AsNoTracking()
                    .SingleAsync(x => x.EntityId == id && x.PropertyId == "P18");
                await repository.SaveConfirmedAsync(entity with
                {
                    RetrievedAt = DateTimeOffset.UtcNow.AddSeconds(1),
                }, GeoEntityKind.City, default(CancellationToken));
                var preserved = await db.Facts.AsNoTracking()
                    .SingleAsync(x => x.EntityId == id && x.PropertyId == "P18");
                if (preserved.Value != original.Value || preserved.ExpiresAt != original.ExpiresAt)
                {
                    throw new Exception("Partial profile update erased or refreshed an unrequested P18 fact");
                }
            }
        }

        var existingCity = await db.Entities.AsNoTracking().FirstAsync(x => x.Kind == GeoEntityKind.City);
        var genericPlace = new GeographicEntitySnapshot(existingCity.Provenance.SourceId, "",
            [new GeographicName("en", "City alias", true)], [], [], null, [], [],
            new ResolveCoordinate(existingCity.Latitude!.Value, existingCity.Longitude!.Value), [], [],
            CatalogKind: GeoEntityKind.Place, RetrievedAt: DateTimeOffset.UtcNow.AddSeconds(2),
            Provider: CatalogProvider.Wikidata);
        await repository.SaveConfirmedAsync(genericPlace, GeoEntityKind.Place, default(CancellationToken));
        if ((await db.Entities.AsNoTracking().SingleAsync(x => x.Id == existingCity.Id)).Kind != GeoEntityKind.City)
        {
            throw new Exception("A partial Place refresh must not downgrade the shared Destination classification");
        }

        var place = new GeographicEntitySnapshot("Q100", "100",
            [new GeographicName("en", "Museum (London)", true), new GeographicName("uk", "Тауер", false)], [], [], "GB",
            [], [], new ResolveCoordinate(51.5081, -0.0759),
            new Dictionary<string, string[]>
            {
                ["P18"] = ["Tower.jpg"],
            }, [new GeographicSitelink("ukwiki", "Тауер", "https://uk.wikipedia.org/wiki/Тауер")],
            CatalogKind: GeoEntityKind.Place, RetrievedAt: DateTimeOffset.UtcNow.AddDays(-2),
            Provider: CatalogProvider.Wikidata,
            Metadata: new WikipediaMetadata(null, "Localized description", "uk",
                "https://uk.wikipedia.org/wiki/Тауер"));
        var placeId = await repository.SaveConfirmedAsync(place, GeoEntityKind.Place, default(CancellationToken));
        var request = new ResolveRequest(null, "museum", "place", "uk", place.Coordinate, "GB");
        var saved = (await repository.FindAsync(request, default(CancellationToken))).Single(x =>
            x.CatalogId == placeId);
        if (saved.Metadata?.Description != "Localized description" || saved.Sitelinks.Single().Wiki != "ukwiki" ||
            saved.Provider != CatalogProvider.Wikidata ||
            GeographicMatcher.Match(request, [saved]).Status != "resolved")
        {
            throw new Exception(
                "Catalog must reuse aliases/qualified titles, Wikidata identity and localized Wikipedia content");
        }

        var text = await db.Descriptions.AsNoTracking().SingleAsync(x => x.EntityId == placeId);
        if (text.Provenance.Provider != CatalogProvider.Wikipedia || text.ExpiresAt < DateTimeOffset.UtcNow.AddDays(6))
        {
            throw new Exception("Localized content must have independent Wikipedia provenance and freshness");
        }

        var wdCity = new GeographicEntitySnapshot("Q103", "",
            [new GeographicName("en", "Kyoto", true), new GeographicName("uk", "Кіото", true)], ["Q500"], [], null, [],
            [], new ResolveCoordinate(35.01, 135.76),
            new Dictionary<string, string[]>
            {
                ["P18"] = ["City.png"], ["P31"] = ["Q500"],
            }, [], CatalogKind: GeoEntityKind.City,
            RetrievedAt: DateTimeOffset.UtcNow, Provider: CatalogProvider.Wikidata,
            TypeHierarchy: [new WikidataTypeEvidence("Q500", "", ["Q515"], DateTimeOffset.UtcNow)]);
        var cityId = await repository.SaveConfirmedAsync(wdCity, GeoEntityKind.City, default(CancellationToken));
        await repository.SaveConfirmedAsync(wdCity with
        {
            CatalogKind = GeoEntityKind.Place,
            TypeHierarchy = null,
            Facts = [],
            RetrievedAt = DateTimeOffset.UtcNow.AddSeconds(1),
        }, GeoEntityKind.Place, default(CancellationToken));
        if (!(await db.Entities.AsNoTracking().SingleAsync(x => x.Id == cityId)).TypeHierarchyJson.Contains("Q515",
            StringComparison.Ordinal))
        {
            throw new Exception("Shared Place refresh must retain independently fetched city type evidence");
        }

        var cityResolver = new GeographicResolver(repository, new NoRequests(), TimeProvider.System);
        var cityHit =
            await cityResolver.ResolveAsync(new ResolveRequest(null, "Кіото", "city", "en", wdCity.Coordinate),
                default(CancellationToken));
        if (cityHit.Status != "resolved" || cityHit.EntityId != cityId)
        {
            throw new Exception(
                "Wikidata cities must reuse the persistent catalog without Wikipedia or repeated type requests");
        }

        Console.WriteLine("Wikipedia PostgreSQL provenance persistence checks passed.");
    }

    private sealed class NoRequests : IGeographicSource
    {
        public Task<GeographicLookup> FindAsync(
            string name,
            string language,
            string? qid,
            CancellationToken ct)
        {
            throw new Exception("Unexpected provider request for catalog hit");
        }
    }
}
