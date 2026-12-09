namespace SmartTrip.Api.Features.PlaceEnrichment;

public enum CatalogProvider
{
    Wikidata,
    Wikipedia,
    WikimediaCommons,
    Unsplash,
}

public enum GeoEntityKind
{
    City,
    Place,
    Region,
}

public enum ImageRole
{
    PlacePhoto,
    DestinationCover,
    TripCover,
}

public enum ImageRelation
{
    DepictsEntity,
    CityContext,
    DecorativeCover,
}

public enum FetchOutcome
{
    Available,
    NotFound,
}

// Only independently licensed provider data belongs in this catalog.
public sealed class Provenance
{
    public CatalogProvider Provider { get; set; }
    public string SourceId { get; set; } = "";
    public string SourceUrl { get; set; } = "";
    public string? Revision { get; set; }
    public string License { get; set; } = "";
    public string LicenseUrl { get; set; } = "";
    public DateTimeOffset RetrievedAt { get; set; }
}

public sealed class GeoEntity
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public GeoEntityKind Kind { get; set; }
    public string? WikipediaMetadataJson { get; set; }
    public string TypeHierarchyJson { get; set; } = "[]";
    public double? Latitude { get; set; }
    public double? Longitude { get; set; }
    public string? CountryCode { get; set; }
    public Guid? AdminEntityId { get; set; }
    public GeoEntity? AdminEntity { get; set; }
    public Provenance Provenance { get; set; } = new();
    public DateTimeOffset ExpiresAt { get; set; }
}

public sealed class ExternalIdentity
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid EntityId { get; set; }
    public GeoEntity Entity { get; set; } = null!;
    public CatalogProvider Provider { get; set; }
    public string ExternalId { get; set; } = "";
    public DateTimeOffset VerifiedAt { get; set; }
}

public sealed class EntityName
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid EntityId { get; set; }
    public GeoEntity Entity { get; set; } = null!;
    public string Language { get; set; } = "";
    public string Value { get; set; } = "";
    public string NormalizedValue { get; set; } = "";
    public bool IsPreferred { get; set; }
    public Provenance Provenance { get; set; } = new();
    public DateTimeOffset ExpiresAt { get; set; }
}

public sealed class EntityFact
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid EntityId { get; set; }
    public GeoEntity Entity { get; set; } = null!;
    public string PropertyId { get; set; } = "";
    public string Value { get; set; } = "";
    public Provenance Provenance { get; set; } = new();
    public DateTimeOffset ExpiresAt { get; set; }
}

public sealed class LocalizedDescription
{
    public Guid EntityId { get; set; }

    public GeoEntity Entity { get; set; } = null!;

    // Actual source language, never the requested fallback language.
    public string Language { get; set; } = "";
    public string Text { get; set; } = "";
    public bool IsAdapted { get; set; }
    public Provenance Provenance { get; set; } = new();
    public DateTimeOffset ExpiresAt { get; set; }
}

public sealed class ImageAsset
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Url { get; set; } = "";
    public string? ThumbnailUrl { get; set; }
    public string? DownloadTrackingUrl { get; set; }
    public int Width { get; set; }
    public int Height { get; set; }
    public string? AltText { get; set; }
    public string Author { get; set; } = "";
    public string? AuthorUrl { get; set; }

    public string Attribution { get; set; } = "";

    // Provider checksum is evidence, not a cross-provider identity constraint.
    public string? Checksum { get; set; }
    public string? ChecksumAlgorithm { get; set; }
    public Provenance Provenance { get; set; } = new();
    public DateTimeOffset ExpiresAt { get; set; }
}

public sealed class EntityImage
{
    public Guid EntityId { get; set; }
    public GeoEntity Entity { get; set; } = null!;
    public Guid ImageId { get; set; }
    public ImageAsset Image { get; set; } = null!;
    public ImageRole Role { get; set; }
    public ImageRelation Relation { get; set; }
    public int Rank { get; set; }
    public string EvidenceUrl { get; set; } = "";
    public DateTimeOffset VerifiedAt { get; set; }
    public DateTimeOffset ExpiresAt { get; set; }
}

// A negative entry records a confirmed absence; transient failures are never NotFound.
public sealed class FetchState
{
    public string Key { get; set; } = "";
    public Guid EntityId { get; set; }
    public GeoEntity Entity { get; set; } = null!;
    public FetchOutcome Outcome { get; set; }
    public DateTimeOffset FetchedAt { get; set; }
    public DateTimeOffset ExpiresAt { get; set; }
}

public sealed class EntitySitelink
{
    public Guid EntityId { get; set; }
    public GeoEntity Entity { get; set; } = null!;
    public string Wiki { get; set; } = "";
    public string Title { get; set; } = "";
    public string Url { get; set; } = "";
    public Provenance Provenance { get; set; } = new();
    public DateTimeOffset ExpiresAt { get; set; }
}
