using System.Net;
using System.Text;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using Microsoft.Extensions.Logging.Abstractions;
using SmartTrip.Api.Features.PlaceEnrichment;
using SmartTrip.Api.Data.PlaceEnrichment;
using SmartTrip.Api.Integrations.Wikipedia;

internal static class GeographicSourceChecks
{
    public static async Task RunAsync()
    {
        var options = Options.Create(new WikimediaOptions { UserAgent = "SmartTrip.Tests/1.0 (https://example.org/contact)" });
        using var gate = new WikimediaRequestGate(options, TimeProvider.System);
        using var handler = new Handler();
        using var http = new HttpClient(handler);
        var client = new WikipediaGeographicClient(http, options, gate, TimeProvider.System, NullLogger<WikipediaGeographicClient>.Instance);
        var request = new ResolveRequest(null, "Paris", "city", "en", new(48.8566, 2.3522));
        var result = await client.FindAsync(request, null, default);
        if (handler.Calls != 1 || GeographicMatcher.Match(request, result.Entities).Status != "resolved" || result.Entities[0].Provider != CatalogProvider.Wikipedia)
        {
            throw new Exception("Wikipedia identity/photo-only scenario failed");
        }
        if (GeographicMatcher.Match(request with { Coordinate = new(40, 3) }, result.Entities).Status == "resolved")
        {
            throw new Exception("Distant namesake accepted");
        }
        var cityWithoutGeoDataType = request with { Name = "Nuremberg", Coordinate = new(49.4539, 11.0775), CountryCode = "DE" };
        var city = await client.FindAsync(cityWithoutGeoDataType, null, default);
        if (GeographicMatcher.Match(cityWithoutGeoDataType, city.Entities).Status != "resolved" ||
            GeographicMatcher.Match(request with { CountryCode = "DE" }, result.Entities).Status == "resolved")
        {
            throw new Exception("Wikipedia city short description or country conflict validation failed");
        }
        var multilingual = await client.FindAsync(new ResolveRequest(null, "Лондон", "city", "en", new(51.5072, -0.1275)), null, default);
        if (multilingual.Entities.SingleOrDefault()?.Qid != "Q84")
        {
            throw new Exception("Identification language must be independent of display language");
        }
        var placeRequest = request with { Name = "museum", Kind = "place", CountryCode = "FR" };
        var near = result.Entities[0] with { CatalogKind = GeoEntityKind.Place, Names = [new("en", "Museum (Paris)", true), new("uk", "Музей", false)] };
        var far = near with { Qid = "Q91", Coordinate = new(0, 0) };
        if (GeographicMatcher.Match(placeRequest, [far, near]).Candidates.SingleOrDefault()?.Qid != near.Qid ||
            GeographicMatcher.Match(placeRequest with { Name = "Музей", Language = "en" }, [near]).Status != "resolved" ||
            GeographicMatcher.Match(placeRequest with { CountryCode = "DE" }, [near]).Status != "notFound" ||
            GeographicMatcher.Match(placeRequest, [near, near with { Qid = "Q92" }]).Status != "resolved")
        {
            throw new Exception("Place matching must consider aliases, case, qualifiers, country and distance independently of ranking");
        }
        if (GeographicMatcher.Match(placeRequest, [near, near, far]).Status != "resolved" ||
            GeographicMatcher.Match(placeRequest, [near, near]).Candidates.Length != 1 ||
            GeographicMatcher.Match(placeRequest, [near], truncated: true).Status != "resolved")
        {
            throw new Exception("QID duplicates and truncation must not block the best valid Place");
        }
        var exactAlias = near with { Qid = "Q501", Names = [new("en", "Official museum", true), new("uk", "Museum", false)], Coordinate = new(48.857, 2.3522) };
        var exactLabel = exactAlias with { Qid = "Q502", Names = [new("en", "Museum", true)], Coordinate = new(48.8575, 2.3522) };
        if (GeographicMatcher.Match(placeRequest, [near, exactAlias]).Candidates.Single().Qid != exactAlias.Qid ||
            GeographicMatcher.Match(placeRequest, [near, exactAlias, exactLabel]).Candidates.Single().Qid != exactAlias.Qid)
        {
            throw new Exception("Exact labels and aliases must rank above qualifier removal, then use proximity without penalizing aliases");
        }
        var closest = exactLabel with { Qid = "Q999", Coordinate = near.Coordinate };
        if (GeographicMatcher.Match(placeRequest, [exactLabel, closest]).Candidates.Single().Qid != closest.Qid ||
            GeographicMatcher.Match(placeRequest, [closest, exactLabel]).Candidates.Single().Qid != closest.Qid ||
            GeographicMatcher.Match(placeRequest, [far, near with { Coordinate = null }], truncated: true).Status != "notFound" ||
            GeographicMatcher.Match(placeRequest, [far, near with { Qid = far.Qid }]).Status != "resolved")
        {
            throw new Exception("Distance, input-order independence, invalid duplicates and empty best-match sets must be handled");
        }
        var cityRequest = placeRequest with { Kind = "city" };
        if (GeographicMatcher.Match(cityRequest, [near with { CatalogKind = GeoEntityKind.City }], truncated: true).Status != "ambiguous")
        {
            throw new Exception("Destination matching must stay unchanged");
        }
        await WikidataPlaceChecks.RunAsync();
        Console.WriteLine("Wikipedia geographic source checks passed: single query, QID, independent coordinate check, photo metadata; no Wikidata claims or taxonomy.");
    }

    public static async Task PersistenceChecks(string connection)
    {
        await using var db = new PlaceCatalogDbContext(new DbContextOptionsBuilder<PlaceCatalogDbContext>().UseNpgsql(connection).Options);
        var cache = Options.Create(new CatalogCacheOptions());
        var repository = new GeographicCatalogRepository(db, new CatalogFetchRepository(db, cache, TimeProvider.System), cache, TimeProvider.System);
        foreach (var qid in new[] { "Q90", "Q2090" })
        {
            var entity = new GeographicEntitySnapshot(qid, "100", [new("en", qid, true)], [], [], null, [], [], new(48.8566, 2.3522), [], [],
                CatalogKind: GeoEntityKind.City, RetrievedAt: DateTimeOffset.UtcNow, Provider: CatalogProvider.Wikipedia,
                Metadata: new("City.jpg", null, "en", "https://en.wikipedia.org/wiki/Paris"));
            await repository.SaveConfirmedAsync(entity, GeoEntityKind.City, default);
            if (qid == "Q90")
            {
                var id = await repository.SaveConfirmedAsync(entity with { Provider = CatalogProvider.Wikidata, Metadata = null, Facts = new() { ["P18"] = ["City.jpg"] } }, GeoEntityKind.City, default);
                var original = await db.Facts.AsNoTracking().SingleAsync(x => x.EntityId == id && x.PropertyId == "P18");
                await repository.SaveConfirmedAsync(entity with { RetrievedAt = DateTimeOffset.UtcNow.AddSeconds(1) }, GeoEntityKind.City, default);
                var preserved = await db.Facts.AsNoTracking().SingleAsync(x => x.EntityId == id && x.PropertyId == "P18");
                if (preserved.Value != original.Value || preserved.ExpiresAt != original.ExpiresAt)
                {
                    throw new Exception("Partial profile update erased or refreshed an unrequested P18 fact");
                }
            }
        }
        var existingCity = await db.Entities.AsNoTracking().FirstAsync(x => x.Kind == GeoEntityKind.City);
        var genericPlace = new GeographicEntitySnapshot(existingCity.Provenance.SourceId, "", [new("en", "City alias", true)], [], [], null, [], [], new(existingCity.Latitude!.Value, existingCity.Longitude!.Value), [], [],
            CatalogKind: GeoEntityKind.Place, RetrievedAt: DateTimeOffset.UtcNow.AddSeconds(2), Provider: CatalogProvider.Wikidata);
        await repository.SaveConfirmedAsync(genericPlace, GeoEntityKind.Place, default);
        if ((await db.Entities.AsNoTracking().SingleAsync(x => x.Id == existingCity.Id)).Kind != GeoEntityKind.City)
        {
            throw new Exception("A partial Place refresh must not downgrade the shared Destination classification");
        }
        var place = new GeographicEntitySnapshot("Q100", "100", [new("en", "Museum (London)", true), new("uk", "Тауер", false)], [], [], "GB", [], [], new(51.5081, -0.0759),
            new() { ["P18"] = ["Tower.jpg"] }, [new("ukwiki", "Тауер", "https://uk.wikipedia.org/wiki/Тауер")],
            CatalogKind: GeoEntityKind.Place, RetrievedAt: DateTimeOffset.UtcNow.AddDays(-2), Provider: CatalogProvider.Wikidata,
            Metadata: new(null, "Localized description", "uk", "https://uk.wikipedia.org/wiki/Тауер"));
        var placeId = await repository.SaveConfirmedAsync(place, GeoEntityKind.Place, default);
        var request = new ResolveRequest(null, "museum", "place", "uk", place.Coordinate, "GB");
        var saved = (await repository.FindAsync(request, default)).Single(x => x.CatalogId == placeId);
        if (saved.Metadata?.Description != "Localized description" || saved.Sitelinks.Single().Wiki != "ukwiki" || saved.Provider != CatalogProvider.Wikidata || GeographicMatcher.Match(request, [saved]).Status != "resolved")
        {
            throw new Exception("Catalog must reuse aliases/qualified titles, Wikidata identity and localized Wikipedia content");
        }
        var text = await db.Descriptions.AsNoTracking().SingleAsync(x => x.EntityId == placeId);
        if (text.Provenance.Provider != CatalogProvider.Wikipedia || text.ExpiresAt < DateTimeOffset.UtcNow.AddDays(6))
        {
            throw new Exception("Localized content must have independent Wikipedia provenance and freshness");
        }
        Console.WriteLine("Wikipedia PostgreSQL provenance persistence checks passed.");
    }

    private sealed class Handler : HttpMessageHandler
    {
        public int Calls;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Calls++;
            if (request.RequestUri!.Host == "uk.wikipedia.org")
            {
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("""
                    {"query":{"pages":[{"ns":0,"title":"Лондон","lastrevid":100,"pageprops":{"wikibase_item":"Q84"},"coordinates":[{"lat":51.5072,"lon":-0.1275,"globe":"earth","type":"city"}],"langlinks":[{"lang":"en","title":"London"}]}]}}
                    """, Encoding.UTF8, "application/json") });
            }
            if (request.RequestUri!.Host != "en.wikipedia.org" || request.RequestUri.Query.Contains("extracts"))
            {
                throw new Exception("Destination must not fetch descriptions or Wikidata");
            }
            if (request.RequestUri.Query.Contains("Nuremberg"))
            {
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("""
                    {"query":{"pages":[{"ns":0,"title":"Nuremberg","lastrevid":100,"pageprops":{"wikibase_item":"Q2090","wikibase-shortdesc":"City in Bavaria, Germany"},"coordinates":[{"lat":49.4539,"lon":11.0775,"globe":"earth"}]}]}}
                    """, Encoding.UTF8, "application/json") });
            }
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(JsonSerializer.Serialize(new { query = new { pages = new[] { new { ns = 0, title = "Paris", lastrevid = 100, pageprops = new { wikibase_item = "Q90" }, pageimage = "Paris.jpg", coordinates = new[] { new { lat = 48.8566, lon = 2.3522, globe = "earth", type = "city", country = "FR" } } } } } }), Encoding.UTF8, "application/json") });
        }
    }
}
