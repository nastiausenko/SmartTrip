namespace SmartTrip.Api.Features.PlaceEnrichment;

public static class GeographicMatcher
{
    public static GeoEntityKind? Kind(GeographicEntitySnapshot entity)
    {
        return entity.CatalogKind;
    }

    public static (string Status, GeographicEntitySnapshot[] Candidates) Match(
        ResolveRequest request,
        IEnumerable<GeographicEntitySnapshot> entities,
        bool truncated = false)
    {
        var best = RankPlaces(request, entities).FirstOrDefault();
        return best is null ? ("notFound", []) : ("resolved", [best]);
    }

    internal enum NameQuality
    {
        None,
        QualifiedName,
        ExactName,
    }

    internal static NameQuality NameRank(ResolveRequest request, GeographicEntitySnapshot entity)
    {
        return entity.Names
            .Select(name => CatalogCacheKey.NormalizeName(name.Value) == CatalogCacheKey.NormalizeName(request.Name)
                ? NameQuality.ExactName
                : NamesMatch(name.Value, request.Name, true)
                    ? NameQuality.QualifiedName
                    : NameQuality.None)
            .DefaultIfEmpty(NameQuality.None).Max();
    }

    internal static IEnumerable<GeographicEntitySnapshot> RankPlaces(
        ResolveRequest request,
        IEnumerable<GeographicEntitySnapshot> entities)
    {
        return entities
            .Where(entity => RejectionReason(request, entity) is null)
            .OrderByDescending(entity => NameRank(request, entity))
            .ThenBy(entity => DistanceMeters(request, entity.Coordinate) ?? double.PositiveInfinity)
            .ThenBy(entity => entity.Qid, StringComparer.Ordinal)
            .DistinctBy(entity => entity.Qid);
    }

    public static double? DistanceMeters(ResolveRequest request, ResolveCoordinate? point)
    {
        if (request.Coordinate is not { } origin || point is null)
        {
            return null;
        }

        const double radians = Math.PI / 180;
        double h = Math.Pow(Math.Sin((point.Latitude - origin.Latitude) * radians / 2), 2) +
            Math.Cos(origin.Latitude * radians) * Math.Cos(point.Latitude * radians) *
            Math.Pow(Math.Sin((point.Longitude - origin.Longitude) * radians / 2), 2);
        return 6371000 * 2 * Math.Asin(Math.Sqrt(Math.Clamp(h, 0, 1)));
    }

    public static string? RejectionReason(ResolveRequest request, GeographicEntitySnapshot entity)
    {
        if (request.KnownIdentity is not null && entity.Qid != request.KnownIdentity.ExternalId)
        {
            return "qid_conflict";
        }

        if (request.EntityId is not null && entity.CatalogId is not null && request.EntityId != entity.CatalogId)
        {
            return "catalog_id_conflict";
        }

        if (request.KnownIdentity?.ExternalId != entity.Qid &&
            !(request.EntityId is not null && request.EntityId == entity.CatalogId) &&
            !entity.Names.Any(n => NamesMatch(n.Value, request.Name, request.Kind == "place")))
        {
            return "name_mismatch";
        }

        if (entity.CatalogKind != (request.Kind == "city" ? GeoEntityKind.City : GeoEntityKind.Place))
        {
            return "kind_mismatch";
        }

        if (request.CountryCode is not null && entity.CountryCode is not null &&
            entity.CountryCode != request.CountryCode)
        {
            return "country_conflict";
        }

        return WithinCandidateArea(request, entity) ? null : "missing_or_outside_coordinates";
    }

    internal static bool NameMatchesForDiagnostics(string candidate, string requested, bool allowQualifier)
    {
        return NamesMatch(candidate, requested, allowQualifier);
    }

    internal static bool NamesMatch(string candidate, string requested, bool allowQualifier)
    {
        string left = CatalogCacheKey.NormalizeName(candidate);
        string right = CatalogCacheKey.NormalizeName(requested);
        if (left == right)
        {
            return true;
        }

        if (!allowQualifier)
        {
            return false;
        }

        // A title qualifier is not the geographic name. Country and distance
        // remain mandatory; search order is not a ranking signal.
        return NameWithoutQualifier(left) == NameWithoutQualifier(right);
    }

    public static string NameWithoutQualifier(string normalizedName)
    {
        int start = normalizedName.LastIndexOf(" (", StringComparison.Ordinal);
        return start > 0 && normalizedName.EndsWith(')') ? normalizedName[..start] : normalizedName;
    }

    public static bool WithinCandidateArea(ResolveRequest request, GeographicEntitySnapshot entity)
    {
        return entity.Coordinate is { } point && WithinCandidateArea(request, point);
    }

    public static bool WithinCandidateArea(ResolveRequest request, ResolveCoordinate b)
    {
        return DistanceMeters(request, b) is { } distance && distance <= (request.Kind == "city" ? 10000 : 200);
    }
}
