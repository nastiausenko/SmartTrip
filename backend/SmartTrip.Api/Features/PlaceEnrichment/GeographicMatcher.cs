namespace SmartTrip.Api.Features.PlaceEnrichment;

public static class GeographicMatcher
{
    public static GeoEntityKind? Kind(GeographicEntitySnapshot entity) => entity.CatalogKind;

    public static (string Status, GeographicEntitySnapshot[] Candidates) Match(ResolveRequest request, IEnumerable<GeographicEntitySnapshot> entities, bool truncated = false)
    {
        var candidates = entities.DistinctBy(x => x.Qid).Where(entity =>
            (request.KnownIdentity is null || entity.Qid == request.KnownIdentity.ExternalId) &&
            (request.EntityId is null || entity.CatalogId is null || request.EntityId == entity.CatalogId) &&
            (request.KnownIdentity?.ExternalId == entity.Qid || request.EntityId is not null && request.EntityId == entity.CatalogId ||
                entity.Names.Any(n => CatalogCacheKey.NormalizeName(n.Value) == CatalogCacheKey.NormalizeName(request.Name))) &&
            entity.CatalogKind == (request.Kind == "city" ? GeoEntityKind.City : GeoEntityKind.Place) &&
            (request.CountryCode is null || entity.CountryCode is null || entity.CountryCode == request.CountryCode) &&
            WithinCandidateArea(request, entity)).ToArray();
        if (candidates.Length == 1 && request.Coordinate is not null && !truncated)
        {
            return ("resolved", candidates);
        }
        return (candidates.Length > 0 || truncated ? "ambiguous" : "notFound", candidates.Take(8).ToArray());
    }

    public static bool WithinCandidateArea(ResolveRequest request, GeographicEntitySnapshot entity)
    {
        return entity.Coordinate is { } point && WithinCandidateArea(request, point);
    }

    public static bool WithinCandidateArea(ResolveRequest request, ResolveCoordinate b)
    {
        if (request.Coordinate is not { } a)
        {
            return false;
        }
        const double radians = Math.PI / 180;
        var h = Math.Pow(Math.Sin((b.Latitude - a.Latitude) * radians / 2), 2) +
            Math.Cos(a.Latitude * radians) * Math.Cos(b.Latitude * radians) * Math.Pow(Math.Sin((b.Longitude - a.Longitude) * radians / 2), 2);
        var distance = 6371000 * 2 * Math.Asin(Math.Sqrt(Math.Clamp(h, 0, 1)));
        return distance <= (request.Kind == "city" ? 10000 : 200);
    }
}
