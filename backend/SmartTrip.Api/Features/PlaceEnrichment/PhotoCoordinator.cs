using Microsoft.Extensions.Options;
using SmartTrip.Api.Integrations.WikimediaCommons;

namespace SmartTrip.Api.Features.PlaceEnrichment;

public sealed class PhotoCoordinator(IServiceScopeFactory scopes, IOptions<CommonsOptions> options)
{
    private const int MaxFlights = 8;
    private readonly object sync = new();
    private readonly Dictionary<string, Task<PhotoSection?>> flights = [];

    public Task<PhotoSection?> GetAsync(Guid entityId, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var key = CatalogCacheKey.Photos(entityId);
        Task<PhotoSection?> task;
        lock (sync)
        {
            if (!flights.TryGetValue(key, out task!))
            {
                if (flights.Count >= MaxFlights)
                {
                    return Task.FromResult<PhotoSection?>(new PhotoSection("temporarilyUnavailable", null, [], false, null, null, "photos_busy", 1));
                }

                task = RunAsync(key, entityId);
                flights.Add(key, task);
            }
        }

        return task.WaitAsync(cancellationToken);
    }

    private async Task<PhotoSection?> RunAsync(string key, Guid entityId)
    {
        await Task.Yield();
        try
        {
            using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(options.Value.TimeoutSeconds + 3));
            await using var scope = scopes.CreateAsyncScope();
            try
            {
                return await scope.ServiceProvider.GetRequiredService<PhotoEnrichmentService>().GetAsync(entityId, deadline.Token);
            }
            catch (OperationCanceledException) when (deadline.IsCancellationRequested)
            {
                return new PhotoSection("temporarilyUnavailable", null, [], false, null, null, "photos_timeout");
            }
        }
        finally
        {
            lock (sync)
            {
                flights.Remove(key);
            }
        }
    }
}
