#region

using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

#endregion

namespace SmartTrip.Api.Features.PlaceEnrichment;

public sealed record ResolveCoordinate([property: JsonRequired] double Latitude,
    [property: JsonRequired] double Longitude
);

public sealed record ResolveIdentity(string Provider, string ExternalId);

public sealed record ResolveRequest(string? ClientRef,
    string Name,
    string Kind,
    string Language,
    ResolveCoordinate? Coordinate = null,
    string? CountryCode = null,
    string? AdminQid = null,
    string? AdminName = null,
    string? TypeHint = null,
    Guid? EntityId = null,
    ResolveIdentity? KnownIdentity = null,
    string? IdentificationLanguage = null
);

public sealed record ResolveCandidate(Guid? EntityId,
    string Qid,
    string Name,
    string Kind,
    ResolveCoordinate? Coordinate,
    string? CountryCode,
    string[] AdminQids,
    string[] AdminNames
);

public sealed record ResolveResult(string Status, Guid? EntityId, ResolveCandidate[] Candidates);

public sealed record ResolveResponse(string? ClientRef, ResolveResult Resolution);

public static partial class ResolveContract
{
    public static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow,
    };

    [GeneratedRegex("^Q[1-9][0-9]{0,15}$", RegexOptions.CultureInvariant)]
    public static partial Regex QidPattern();

    public static ResolveRequest Normalize(ResolveRequest request)
    {
        if (string.IsNullOrWhiteSpace(request.Name) || request.Name.Length > 200 || request.ClientRef?.Length > 100 ||
            request.Kind is not ("city" or "place") || (request.Kind == "city" && request.TypeHint is not null) ||
            request.EntityId == Guid.Empty ||
            request.AdminName?.Length > 200 ||
            request.TypeHint is not (null or "museum" or "landmark" or "nature" or "food" or "cafe" or "university"))
        {
            throw new ArgumentException("Invalid resolution input.");
        }

        if (request.Coordinate is { } point && (!double.IsFinite(point.Latitude) || !double.IsFinite(point.Longitude) ||
            point.Latitude is < -90 or > 90 || point.Longitude is < -180 or > 180))
        {
            throw new ArgumentException("Invalid coordinates.");
        }

        if (request.IdentificationLanguage is not null &&
            !Regex.IsMatch(request.IdentificationLanguage, "^[a-z]{2,3}$"))
        {
            throw new ArgumentException("Invalid identification language.");
        }

        string? country = request.CountryCode?.ToUpperInvariant();
        if (country is not null && (country.Length != 2 || country.Any(c => c is < 'A' or > 'Z')))
        {
            throw new ArgumentException("Invalid country code.");
        }

        if ((request.AdminQid is not null && !QidPattern().IsMatch(request.AdminQid)) ||
            (request.KnownIdentity is { } identity &&
                (identity.Provider != "wikidata" || !QidPattern().IsMatch(identity.ExternalId ?? ""))))
        {
            throw new ArgumentException("Only Wikidata identities are supported.");
        }

        return request with
        {
            Name = request.Name.Trim(),
            Language = CatalogCacheKey.Language(request.Language),
            CountryCode = country,
            AdminName = string.IsNullOrWhiteSpace(request.AdminName) ? null : request.AdminName.Trim(),
        };
    }
}

// Immutable, independently sourced data; request hints must never be copied here.
public sealed record GeographicName(string Language, string Value, bool Preferred);

public sealed record GeographicSitelink(string Wiki, string Title, string Url);

public sealed record GeographicEntitySnapshot(string Qid,
    string Revision,
    GeographicName[] Names,
    string[] Types,
    string[] CountryQids,
    string? CountryCode,
    string[] AdminQids,
    string[] AdminNames,
    ResolveCoordinate? Coordinate,
    Dictionary<string, string[]> Facts,
    GeographicSitelink[] Sitelinks,
    Guid? CatalogId = null,
    GeoEntityKind? CatalogKind = null,
    GeographicEntitySnapshot[]? ContextEntities = null,
    DateTimeOffset RetrievedAt = default,
    DateTimeOffset ExpiresAt = default,
    WikidataTypeEvidence[]? TypeHierarchy = null,
    CatalogProvider Provider = CatalogProvider.Wikidata,
    WikipediaMetadata? Metadata = null
);

public sealed record GeographicLookup(GeographicEntitySnapshot[] Entities, bool Truncated);

public interface IGeographicSource
{
    Task<GeographicEntitySnapshot> LocalizeAsync(GeographicEntitySnapshot entity, string language, CancellationToken ct)
    {
        return Task.FromResult(entity);
    }

    Task<GeographicLookup> FindAsync(
        string name,
        string language,
        string? qid,
        CancellationToken cancellationToken);

    Task<GeographicLookup> FindAsync(ResolveRequest request, string? qid, CancellationToken cancellationToken)
    {
        return FindAsync(request.Name, request.Language, qid, cancellationToken);
    }
}

public interface IGeographicCatalog
{
    Task<GeographicEntitySnapshot[]> FindAsync(ResolveRequest request, CancellationToken cancellationToken);

    Task<Guid> SaveConfirmedAsync(
        GeographicEntitySnapshot entity,
        GeoEntityKind kind,
        CancellationToken cancellationToken);
}

public sealed class ResolveIdentityConflictException : Exception;

public sealed class GeographicProviderUnavailableException(string code, int? retryAfter = null)
    : Exception(code)
{
    public string Code { get; } = code;
    public int? RetryAfter { get; } = retryAfter;
}

public sealed record WikidataTypeEvidence(string Qid,
    string Revision,
    string[] Parents,
    DateTimeOffset RetrievedAt
);

public sealed record WikipediaMetadata(string? Image,
    string? Description,
    string Language,
    string Url
);
