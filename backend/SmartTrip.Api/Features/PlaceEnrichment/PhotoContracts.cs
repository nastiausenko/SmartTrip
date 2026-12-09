namespace SmartTrip.Api.Features.PlaceEnrichment;

public sealed record PhotoEntityContext(Guid EntityId,
    string Qid,
    string[] PrimaryFiles,
    string[] Categories,
    bool FactsFresh,
    bool PrimaryOnly = false,
    string? EvidenceUrl = null,
    bool P18Checked = true
);

public sealed record CommonsPhoto(string ProviderId,
    string OriginalUrl,
    string ThumbnailUrl,
    int Width,
    int Height,
    string Author,
    string? AuthorUrl,
    string License,
    string LicenseUrl,
    string Attribution,
    string SourceUrl,
    string Revision,
    string? Checksum,
    string? AltText,
    string EvidenceUrl,
    bool IsPrimary,
    DateTimeOffset RetrievedAt
);

public sealed record CommonsLookup(CommonsPhoto[] Photos,
    bool Complete,
    string? ErrorCode = null,
    int? RetryAfterSeconds = null,
    string[]? P18 = null
);

public interface ICommonsClient
{
    Task<CommonsLookup> FindPhotosAsync(PhotoEntityContext entity, CancellationToken cancellationToken);
}

public sealed record EnrichmentPhoto(Guid ImageId,
    string Provider,
    string ProviderId,
    string OriginalUrl,
    string ThumbnailUrl,
    int Width,
    int Height,
    string Author,
    string? AuthorUrl,
    string License,
    string LicenseUrl,
    string Attribution,
    string SourceUrl,
    string? AltText,
    string EvidenceUrl
);

public sealed record PhotoSection(string Status,
    EnrichmentPhoto? Primary,
    EnrichmentPhoto[] Additional,
    bool IsComplete,
    DateTimeOffset? FetchedAt,
    DateTimeOffset? ExpiresAt,
    string? ErrorCode = null,
    int? RetryAfterSeconds = null
);

// Sections can be added independently, e.g. description, without changing photos.
public sealed record EnrichmentResponse(int SchemaVersion,
    Guid EntityId,
    string RequestedLanguage,
    PhotoSection Photos
);

public sealed record PhotoCache(PhotoEntityContext Context,
    FetchState? State,
    EnrichmentPhoto[] Photos,
    DateTimeOffset? ExpiresAt
);

public interface IPhotoCatalog
{
    Task<PhotoCache?> ReadAsync(Guid entityId, CancellationToken cancellationToken);

    Task SaveAsync(Guid entityId, CommonsLookup lookup, CancellationToken cancellationToken);

    Task<PhotoCache?> ReadAsync(Guid entityId, bool primaryOnly, CancellationToken cancellationToken)
    {
        return ReadAsync(entityId, cancellationToken);
    }

    Task SaveAsync(
        Guid entityId,
        CommonsLookup lookup,
        bool primaryOnly,
        CancellationToken cancellationToken)
    {
        return SaveAsync(entityId, lookup, cancellationToken);
    }
}

public sealed class CommonsUnavailableException(string code, int? retryAfterSeconds = null)
    : Exception(code)
{
    public string Code { get; } = code;
    public int? RetryAfterSeconds { get; } = retryAfterSeconds;
}
