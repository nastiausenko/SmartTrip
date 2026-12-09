#region

using Microsoft.Extensions.Options;
using SmartTrip.Api.Integrations.WikimediaCommons;

#endregion

namespace SmartTrip.Api.Features.PlaceEnrichment;

public sealed class PhotoCoordinator(IServiceScopeFactory scopes, IOptions<CommonsOptions> options)
{
    private readonly SharedEnrichmentWork<PhotoSection?> work = new();

    public async Task<PhotoSection?> GetAsync(
        Guid entityId,
        CancellationToken cancellationToken,
        bool primaryOnly = false)
    {
        try
        {
            return await work.RunAsync(
                primaryOnly ? CatalogCacheKey.PrimaryPhoto(entityId) : CatalogCacheKey.Photos(entityId),
                token => RunAsync(entityId, token, primaryOnly), cancellationToken);
        }
        catch (EnrichmentQueueFullException)
        {
            return new PhotoSection("temporarilyUnavailable", null, [], false, null, null, "photos_busy", 1);
        }
    }

    private async Task<PhotoSection?> RunAsync(Guid entityId, CancellationToken cancellationToken, bool primaryOnly)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(TimeSpan.FromSeconds(options.Value.TimeoutSeconds + 3));
        await using var scope = scopes.CreateAsyncScope();
        try
        {
            return await scope.ServiceProvider.GetRequiredService<PhotoEnrichmentService>()
                .GetAsync(entityId, deadline.Token, primaryOnly);
        }
        catch (OperationCanceledException) when (deadline.IsCancellationRequested &&
            !cancellationToken.IsCancellationRequested)
        {
            return new PhotoSection("temporarilyUnavailable", null, [], false, null, null, "photos_timeout");
        }
    }
}
