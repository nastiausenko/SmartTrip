using System.Diagnostics;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Integrations.Wikipedia;

namespace SmartTrip.Api.Features.PlaceEnrichment;

public sealed class GeographicResolver(IGeographicCatalog catalog, IGeographicSource source, TimeProvider clock, ILogger<GeographicResolver>? logger = null)
{
    public async Task<ResolveResult> ResolveAsync(ResolveRequest request, CancellationToken ct)
    {
        var total = Stopwatch.StartNew();
        var stage = Stopwatch.StartNew();
        var local = await catalog.FindAsync(request, ct);
        logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs} count={Count}", "catalog.lookup", stage.Elapsed.TotalMilliseconds, local.Length);
        if (request.EntityId is { } knownId && request.KnownIdentity is { } identity && local.Any(x => x.CatalogId == knownId && x.Qid != identity.ExternalId))
            throw new ResolveIdentityConflictException();
        var localMatch = GeographicMatcher.Match(request, local.Where(x => x.ExpiresAt > clock.GetUtcNow() && x.Provider == CatalogProvider.Wikipedia && x.Metadata is not null && (request.Kind == "city" || x.RetrievedAt.AddDays(7) > clock.GetUtcNow())), local.Length >= 33);
        if (localMatch.Status == "resolved") return Result(request, localMatch.Status, localMatch.Candidates);
        var qid = request.KnownIdentity?.ExternalId ?? local.FirstOrDefault(x => x.CatalogId == request.EntityId)?.Qid;
        stage.Restart();
        var canonical = qid is null ? null : local.FirstOrDefault(x => x.Qid == qid)?.Names.FirstOrDefault(x => x.Preferred)?.Value;
        var remote = await source.FindAsync(canonical is null ? request : request with { Name = canonical }, qid, ct);
        logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs} count={Count}", "provider.resolve", stage.Elapsed.TotalMilliseconds, remote.Entities.Length);
        stage.Restart();
        var candidates = remote.Entities.Select(x => x with { CatalogId = local.FirstOrDefault(l => l.Qid == x.Qid)?.CatalogId }).ToArray();
        var remoteIds = candidates.Select(x => x.Qid).ToHashSet();
        var combined = candidates.Concat(local.Where(x => x.ExpiresAt > clock.GetUtcNow() && !remoteIds.Contains(x.Qid))).ToArray();
        var match = GeographicMatcher.Match(request, combined, remote.Truncated || local.Length >= 33);
        logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs} status={Status}", "candidate.match", stage.Elapsed.TotalMilliseconds, match.Status);
        if (match.Status == "resolved")
        {
            var candidate = match.Candidates[0];
            stage.Restart();
            var id = await catalog.SaveConfirmedAsync(candidate, request.Kind == "city" ? GeoEntityKind.City : GeoEntityKind.Place, ct);
            logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs}", "catalog.save", stage.Elapsed.TotalMilliseconds);
            match.Candidates[0] = candidate with { CatalogId = id };
        }
        logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs}", "resolve.total", total.Elapsed.TotalMilliseconds);
        return Result(request, match.Status, match.Candidates);
    }

    private static ResolveResult Result(ResolveRequest request, string status, GeographicEntitySnapshot[] entities) => new(status,
        status == "resolved" ? entities[0].CatalogId : null, entities.Select(x => new ResolveCandidate(x.CatalogId, x.Qid,
            x.Names.FirstOrDefault(n => n.Preferred && n.Language == request.Language)?.Value ?? x.Names.FirstOrDefault(n => n.Preferred && n.Language == "en")?.Value ?? x.Names.FirstOrDefault()?.Value ?? x.Qid,
            GeographicMatcher.Kind(x) switch { GeoEntityKind.City => "city", GeoEntityKind.Place => "place", _ => "unknown" }, x.Coordinate, x.CountryCode, x.AdminQids, x.AdminNames.Take(12).ToArray())).ToArray());
}

// Process-wide coordination. Each shared operation owns a scope and deadline;
// cancellation of one HTTP waiter cannot dispose another waiter's DbContext.
public sealed class ResolveCoordinator(IServiceScopeFactory scopes, IOptions<WikimediaOptions> options,
    IOptions<CatalogCacheOptions> cache, TimeProvider clock)
{
    private readonly object sync = new();
    private readonly SharedEnrichmentWork<ResolveResult> work = new();
    private readonly Dictionary<string, (ResolveResult Result, DateTimeOffset Expires)> negatives = [];
    public Task<ResolveResult> ResolveAsync(ResolveRequest request, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        var normalized = ResolveContract.Normalize(request);
        var key = CatalogCacheKey.Resolve(normalized);
        lock (sync)
        {
            if (negatives.TryGetValue(key, out var hit))
            {
                if (hit.Expires > clock.GetUtcNow()) return Task.FromResult(hit.Result);
                negatives.Remove(key);
            }
        }
        return EnqueueAsync(key, normalized, ct);
    }

    private async Task<ResolveResult> EnqueueAsync(string key, ResolveRequest request, CancellationToken caller)
    {
        try
        {
            return await work.RunAsync(key, token => RunAsync(key, request, token), caller);
        }
        catch (EnrichmentQueueFullException)
        {
            throw new GeographicProviderUnavailableException("place_resolver_busy", 1);
        }
    }
    private async Task<ResolveResult> RunAsync(string key, ResolveRequest request, CancellationToken cancellationToken)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(TimeSpan.FromSeconds(options.Value.TimeoutSeconds + 2));
        await using var scope = scopes.CreateAsyncScope();
        ResolveResult result;
        try
        {
            result = await scope.ServiceProvider.GetRequiredService<GeographicResolver>().ResolveAsync(request, deadline.Token);
        }
        catch (OperationCanceledException) when (deadline.IsCancellationRequested && !cancellationToken.IsCancellationRequested)
        {
            throw new GeographicProviderUnavailableException("place_resolver_timeout");
        }
        if (result.Status != "resolved")
        {
            lock (sync)
            {
                foreach (var expired in negatives.Where(x => x.Value.Expires <= clock.GetUtcNow()).Select(x => x.Key).ToArray())
                {
                    negatives.Remove(expired);
                }
                if (negatives.Count >= 512)
                {
                    negatives.Remove(negatives.Keys.First());
                }
                negatives[key] = (result, clock.GetUtcNow() + (result.Status == "notFound" ? cache.Value.NegativeTtl : TimeSpan.FromMinutes(15)));
            }
        }
        return result;
    }
}
