using Microsoft.Extensions.Options;
using SmartTrip.Api.Integrations.WikimediaCommons;

namespace SmartTrip.Api.Features.PlaceEnrichment;

public sealed class PhotoCoordinator(IServiceScopeFactory scopes, IOptions<CommonsOptions> options)
{
    private readonly SharedEnrichmentWork<PhotoSection?> work = new();

    public async Task<PhotoSection?> GetAsync(Guid entityId, CancellationToken cancellationToken)
    {
        try
        {
            return await work.RunAsync(CatalogCacheKey.Photos(entityId), token => RunAsync(entityId, token), cancellationToken);
        }
        catch (EnrichmentQueueFullException)
        {
            return new PhotoSection("temporarilyUnavailable", null, [], false, null, null, "photos_busy", 1);
        }
    }

    private async Task<PhotoSection?> RunAsync(Guid entityId, CancellationToken cancellationToken)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(TimeSpan.FromSeconds(options.Value.TimeoutSeconds + 3));
        await using var scope = scopes.CreateAsyncScope();
        try
        {
            return await scope.ServiceProvider.GetRequiredService<PhotoEnrichmentService>().GetAsync(entityId, deadline.Token);
        }
        catch (OperationCanceledException) when (deadline.IsCancellationRequested && !cancellationToken.IsCancellationRequested)
        {
            return new PhotoSection("temporarilyUnavailable", null, [], false, null, null, "photos_timeout");
        }
    }
}
