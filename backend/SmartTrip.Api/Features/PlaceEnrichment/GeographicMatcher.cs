namespace SmartTrip.Api.Features.PlaceEnrichment;

public static class GeographicMatcher
{
    private const double CityCandidateRadiusMeters = 30_000;
    private const double PlaceCandidateRadiusMeters = 500;
    private const double CityConfirmationRadiusMeters = 10_000;
    private const double PlaceConfirmationRadiusMeters = 100;
    // Deliberately bounded taxonomy. Unknown classes require review, not a guessed identity.
    private static readonly HashSet<string> CityTypes = ["Q515", "Q5119", "Q1549591", "Q3957", "Q200250", "Q174844"];
    private static readonly Dictionary<string, HashSet<string>> PlaceTypes = new()
    {
        ["museum"] = ["Q33506", "Q207694"],
        ["landmark"] = ["Q56242215","Q570116", "Q4989906", "Q41176", "Q16970", "Q2977", "Q23413", "Q12280", "Q174782", "Q811979", "Q1370598", "Q55488", "Q1248784"],
        ["nature"] = ["Q22698", "Q8502", "Q40080"], ["food"] = ["Q11707"], ["cafe"] = ["Q30022"], ["university"] = ["Q3918"]
    };
    public static GeoEntityKind? Kind(WikidataEntity entity) => entity.Types.Any(CityTypes.Contains) ? GeoEntityKind.City :
        entity.Types.Any(type => PlaceTypes.Values.Any(types => types.Contains(type))) ? GeoEntityKind.Place : null;

    public static (string Status, WikidataEntity[] Candidates) Match(ResolveRequest request, IEnumerable<WikidataEntity> entities, bool truncated = false)
    {
        var name = CatalogCacheKey.NormalizeName(request.Name);
        var matches = new List<(WikidataEntity Entity, bool Strong)>();
        foreach (var entity in entities.DistinctBy(x => x.Qid))
        {
            if (request.KnownIdentity is { } identity && entity.Qid != identity.ExternalId) continue;
            if (request.EntityId is { } catalogId && entity.CatalogId is { } candidateId && catalogId != candidateId) continue;
            var known = request.KnownIdentity?.ExternalId == entity.Qid || request.EntityId is { } id && entity.CatalogId == id;
            if (!known && !entity.Names.Any(x => CatalogCacheKey.NormalizeName(x.Value) == name)) continue;
            var kind = Kind(entity);
            if (kind is not null && (kind == GeoEntityKind.City) != (request.Kind == "city")) continue;
            if (request.TypeHint is { } hint && kind is not null && !entity.Types.Any(PlaceTypes[hint].Contains)) continue;
            if (request.CountryCode is { } country && entity.CountryCode is { } actualCountry && country != actualCountry) continue;
            if (request.AdminQid is { } admin && entity.AdminQids.Length > 0 && !entity.AdminQids.Contains(admin)) continue;
            if (request.AdminName is { } adminName && entity.AdminNames.Length > 0 &&
                !entity.AdminNames.Any(x => CatalogCacheKey.NormalizeName(x) == CatalogCacheKey.NormalizeName(adminName))) continue;
            var distance = request.Coordinate is { } point && entity.Coordinate is { } candidatePoint ? Distance(point, candidatePoint) : (double?)null;
            if (distance > (request.Kind == "city" ? CityCandidateRadiusMeters : PlaceCandidateRadiusMeters)) continue;
            var strong = kind is not null &&
                (request.CountryCode is null || entity.CountryCode == request.CountryCode) &&
                (request.AdminQid is null || entity.AdminQids.Contains(request.AdminQid)) &&
                (request.AdminName is null || entity.AdminNames.Any(x => CatalogCacheKey.NormalizeName(x) == CatalogCacheKey.NormalizeName(request.AdminName))) &&
                (distance <= (request.Kind == "city" ? CityConfirmationRadiusMeters : PlaceConfirmationRadiusMeters) || known || request.CountryCode is not null && (request.AdminQid is not null || request.AdminName is not null));
            matches.Add((entity, strong));
        }
        if (matches.Count == 1 && matches[0].Strong && !truncated) return ("resolved", [matches[0].Entity]);
        return (matches.Count > 0 || truncated ? "ambiguous" : "notFound", matches.Take(8).Select(x => x.Entity).ToArray());
    }

    private static double Distance(ResolveCoordinate a, ResolveCoordinate b)
    {
        const double radians = Math.PI / 180;
        var latitude = (b.Latitude - a.Latitude) * radians;
        var longitude = (b.Longitude - a.Longitude) * radians;
        var h = Math.Pow(Math.Sin(latitude / 2), 2) + Math.Cos(a.Latitude * radians) * Math.Cos(b.Latitude * radians) * Math.Pow(Math.Sin(longitude / 2), 2);
        return 6_371_000 * 2 * Math.Asin(Math.Sqrt(Math.Clamp(h, 0, 1)));
    }
}
