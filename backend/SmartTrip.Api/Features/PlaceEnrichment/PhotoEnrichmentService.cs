namespace SmartTrip.Api.Features.PlaceEnrichment;

public sealed class PhotoEnrichmentService(IPhotoCatalog catalog, ICommonsClient commons)
{
    public async Task<PhotoSection?> GetAsync(Guid entityId, CancellationToken cancellationToken)
    {
        var cached = await catalog.ReadAsync(entityId, cancellationToken);
        if (cached is null)
        {
            return null;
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
            return Section(cached, cached.Photos.Length > 0 ? "available" : "temporarilyUnavailable", false, "entity_facts_stale");
        }

        try
        {
            var result = await commons.FindPhotosAsync(cached.Context, cancellationToken);
            await catalog.SaveAsync(entityId, result, cancellationToken);
            var updated = await catalog.ReadAsync(entityId, cancellationToken);
            if (updated is null)
            {
                return null;
            }

            return Section(updated, updated.Photos.Length > 0 ? "available" : result.Complete ? "missing" : "temporarilyUnavailable",
                result.Complete, result.ErrorCode, result.RetryAfterSeconds);
        }
        catch (CommonsUnavailableException error)
        {
            return Section(cached, cached.Photos.Length > 0 ? "available" : "temporarilyUnavailable", false, error.Code, error.RetryAfterSeconds);
        }
    }

    private static PhotoSection Section(PhotoCache cached, string status, bool complete, string? code = null, int? retry = null)
    {
        return new PhotoSection(status, cached.Photos.FirstOrDefault(), cached.Photos.Skip(1).ToArray(), complete,
            cached.State?.FetchedAt, cached.ExpiresAt, code, retry);
    }
}
