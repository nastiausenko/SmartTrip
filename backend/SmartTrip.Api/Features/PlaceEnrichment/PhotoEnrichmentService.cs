#region

using System.Diagnostics;

#endregion

namespace SmartTrip.Api.Features.PlaceEnrichment;

public sealed class PhotoEnrichmentService(IPhotoCatalog catalog,
    ICommonsClient commons,
    ILogger<PhotoEnrichmentService>? logger = null
)
{
    public async Task<PhotoSection?> GetAsync(
        Guid entityId,
        CancellationToken cancellationToken,
        bool primaryOnly = false)
    {
        var stage = Stopwatch.StartNew();
        var cached = await catalog.ReadAsync(entityId, primaryOnly, cancellationToken);
        logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs}", "photos.catalog.lookup",
            stage.Elapsed.TotalMilliseconds);
        if (cached is null)
        {
            return null;
        }

        logger?.LogDebug(
            "Photos cache entityId={EntityId} source={CacheSource} outcome={Outcome} count={Count} files={Files}",
            entityId,
            cached.Photos.Length > 0 ? "catalog_images" :
            cached.State is not null ? "catalog_fetch_state" : "provider_required", cached.State?.Outcome,
            cached.Photos.Length, cached.Context.PrimaryFiles.Length);
        if (primaryOnly && cached.Photos.Length > 0)
        {
            return Section(cached, "available", true);
        }

        if (cached.State?.Outcome == FetchOutcome.NotFound)
        {
            return Section(cached, "missing", true);
        }

        if (cached.State?.Outcome == FetchOutcome.Available && cached.Photos.Length > 0)
        {
            return Section(cached, "available", true);
        }

        if (!cached.Context.FactsFresh)
        {
            return Section(cached, cached.Photos.Length > 0 ? "available" : "temporarilyUnavailable", false,
                "entity_facts_stale");
        }

        try
        {
            stage.Restart();
            var result = await commons.FindPhotosAsync(cached.Context with
            {
                PrimaryOnly = primaryOnly,
            }, cancellationToken);
            logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs} count={Count}", "photos.provider",
                stage.Elapsed.TotalMilliseconds, result.Photos.Length);
            stage.Restart();
            await catalog.SaveAsync(entityId, result, primaryOnly, cancellationToken);
            logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs}", "photos.catalog.save",
                stage.Elapsed.TotalMilliseconds);
            stage.Restart();
            var updated = await catalog.ReadAsync(entityId, primaryOnly, cancellationToken);
            logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs}", "photos.catalog.read",
                stage.Elapsed.TotalMilliseconds);
            if (updated is null)
            {
                return null;
            }

            return Section(updated,
                updated.Photos.Length > 0 ? "available" : result.Complete ? "missing" : "temporarilyUnavailable",
                result.Complete, result.ErrorCode, result.RetryAfterSeconds);
        }
        catch (CommonsUnavailableException error)
        {
            return Section(cached, cached.Photos.Length > 0 ? "available" : "temporarilyUnavailable", false, error.Code,
                error.RetryAfterSeconds);
        }
    }

    private static PhotoSection Section(
        PhotoCache cached,
        string status,
        bool complete,
        string? code = null,
        int? retry = null)
    {
        return new PhotoSection(status, cached.Photos.FirstOrDefault(), cached.Photos.Skip(1).ToArray(), complete,
            cached.State?.FetchedAt, cached.ExpiresAt, code, retry);
    }
}
