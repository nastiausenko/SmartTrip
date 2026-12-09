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
