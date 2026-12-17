#region

using System.Diagnostics;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Integrations.Wikipedia;

#endregion

namespace SmartTrip.Api.Features.PlaceEnrichment;

public sealed class GeographicResolver(IGeographicCatalog catalog,
    IGeographicSource source,
    TimeProvider clock,
    ILogger<GeographicResolver>? logger = null
)
{
    public async Task<ResolveResult> ResolveAsync(ResolveRequest request, CancellationToken ct)
    {
        GeographicMatchDiagnostics.Input(logger, request, "resolver");
        var total = Stopwatch.StartNew();
        var stage = Stopwatch.StartNew();
        GeographicEntitySnapshot[] local = await catalog.FindAsync(request, ct);
        logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs} count={Count}", "catalog.lookup",
            stage.Elapsed.TotalMilliseconds, local.Length);
        if (request.EntityId is { } knownId && request.KnownIdentity is { } identity &&
            local.Any(x => x.CatalogId == knownId && x.Qid != identity.ExternalId))
        {
            throw new ResolveIdentityConflictException();
        }

        GeographicEntitySnapshot[] eligibleLocal = local.Where(x => x.ExpiresAt > clock.GetUtcNow() &&
                (x.Provider == CatalogProvider.Wikidata ||
                    (x.Provider == CatalogProvider.Wikipedia && x.Metadata is not null && (request.Kind == "city" ||
                        (x.RetrievedAt.AddDays(7) > clock.GetUtcNow() && x.Metadata.Language == request.Language)))))
            .ToArray();
        (string Status, GeographicEntitySnapshot[] Candidates) localMatch =
            GeographicMatcher.Match(request, eligibleLocal, local.Length >= 33);
        GeographicMatchDiagnostics.Match(logger, request, eligibleLocal, localMatch, local.Length >= 33,
            "catalog.fresh", "catalog_candidate_limit");
        if (localMatch.Status == "resolved")
        {
            var known = localMatch.Candidates[0];
            if (request.Kind == "place" && known.Provider == CatalogProvider.Wikidata &&
                (known.Metadata is null || known.Metadata.Language != request.Language))
            {
                var localized = await source.LocalizeAsync(known, request.Language, ct);
                if (localized.Metadata is not null || localized.Sitelinks.Length != known.Sitelinks.Length)
                {
                    await catalog.SaveConfirmedAsync(localized, GeoEntityKind.Place, ct);
                }
            }

            return Result(request, localMatch.Status, localMatch.Candidates);
        }

        GeographicEntitySnapshot[] knownLocal = local.Where(x => x.ExpiresAt > clock.GetUtcNow()).ToArray();
        (string Status, GeographicEntitySnapshot[] Candidates) knownMatch =
            GeographicMatcher.Match(request, knownLocal, local.Length >= 33);
        GeographicMatchDiagnostics.Match(logger, request, knownLocal, knownMatch, local.Length >= 33,
            "catalog.identity", "catalog_candidate_limit");
        string? qid = request.KnownIdentity?.ExternalId ??
            local.FirstOrDefault(x => x.CatalogId == request.EntityId)?.Qid ??
            (request.Kind == "place" && knownMatch.Status == "resolved" ? knownMatch.Candidates[0].Qid : null);
        stage.Restart();
        string? canonical = qid is null
            ? null
            : local.FirstOrDefault(x => x.Qid == qid)?.Names.FirstOrDefault(x => x.Preferred)?.Value;
        var remote = await source.FindAsync(canonical is null
            ? request
            : request with
            {
                Name = canonical,
            }, qid, ct);
        logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs} count={Count}", "provider.resolve",
            stage.Elapsed.TotalMilliseconds, remote.Entities.Length);
        stage.Restart();
        GeographicEntitySnapshot[] candidates = remote.Entities.Select(x => x with
        {
            CatalogId = local.FirstOrDefault(l => l.Qid == x.Qid)?.CatalogId,
            CountryCode = x.CountryCode ?? local.FirstOrDefault(l => l.Qid == x.Qid)?.CountryCode,
        }).ToArray();
        HashSet<string> remoteIds = candidates.Select(x => x.Qid).ToHashSet();
        GeographicEntitySnapshot[] combined = candidates
            .Concat(local.Where(x => x.ExpiresAt > clock.GetUtcNow() && !remoteIds.Contains(x.Qid))).ToArray();
        (string Status, GeographicEntitySnapshot[] Candidates) match =
            GeographicMatcher.Match(request, combined, remote.Truncated || local.Length >= 33);
        GeographicMatchDiagnostics.Match(logger, request, combined, match, remote.Truncated || local.Length >= 33,
            "resolver.combined",
            remote.Truncated && local.Length >= 33 ? "provider_incomplete|catalog_candidate_limit" :
            remote.Truncated ? "provider_incomplete_see_wikidata_decision" : "catalog_candidate_limit");
        logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs} status={Status}", "candidate.match",
            stage.Elapsed.TotalMilliseconds, match.Status);
        if (match.Status == "resolved")
        {
            var candidate = match.Candidates[0];
            stage.Restart();
            var id = await catalog.SaveConfirmedAsync(candidate,
                request.Kind == "city" ? GeoEntityKind.City : GeoEntityKind.Place, ct);
            logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs}", "catalog.save",
                stage.Elapsed.TotalMilliseconds);
            match.Candidates[0] = candidate with
            {
                CatalogId = id,
            };
        }

        logger?.LogDebug("Enrichment stage={Stage} elapsedMs={ElapsedMs}", "resolve.total",
            total.Elapsed.TotalMilliseconds);
        return Result(request, match.Status, match.Candidates);
    }

    private static ResolveResult Result(ResolveRequest request, string status, GeographicEntitySnapshot[] entities)
    {
        return new ResolveResult(status,
            status == "resolved" ? entities[0].CatalogId : null, entities.Select(x => new ResolveCandidate(x.CatalogId,
                x.Qid,
                x.Names.FirstOrDefault(n => n.Preferred && n.Language == request.Language)?.Value ??
                x.Names.FirstOrDefault(n => n.Preferred && n.Language == "en")?.Value ??
                x.Names.FirstOrDefault()?.Value ?? x.Qid,
                GeographicMatcher.Kind(x) switch
                {
                    GeoEntityKind.City => "city", GeoEntityKind.Place => "place", _ => "unknown",
                }, x.Coordinate, x.CountryCode, x.AdminQids, x.AdminNames.Take(12).ToArray())).ToArray());
    }
}

// Process-wide coordination. Each shared operation owns a scope and deadline;
// cancellation of one HTTP waiter cannot dispose another waiter's DbContext.
public sealed class ResolveCoordinator(IServiceScopeFactory scopes,
    IOptions<WikimediaOptions> options,
    IOptions<CatalogCacheOptions> cache,
    TimeProvider clock,
    ILogger<ResolveCoordinator>? logger = null
)
{
    private readonly object sync = new();
    private readonly SharedEnrichmentWork<ResolveResult> work = new();
    private readonly Dictionary<string, (ResolveResult Result, DateTimeOffset Expires)> negatives = [];

    public Task<ResolveResult> ResolveAsync(ResolveRequest request, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        var normalized = ResolveContract.Normalize(request);
        GeographicMatchDiagnostics.Input(logger, normalized, "coordinator");
        string key = CatalogCacheKey.Resolve(normalized);
        lock (sync)
        {
            if (negatives.TryGetValue(key, out var hit))
            {
                if (hit.Expires > clock.GetUtcNow() && hit.Result.Status == "notFound")
                {
                    logger?.LogInformation(
                        "Geo decision stage=coordinator source=memory_negative status={Status} cachedQids={Qids} expiresAt={ExpiresAt} ambiguousReason={Reason}",
                        hit.Result.Status,
                        string.Join(',', hit.Result.Candidates.Select(x => x.Qid)), hit.Expires,
                        hit.Result.Status == "ambiguous" ? "cached_previous_ambiguous_not_recomputed" : "none");
                    return Task.FromResult(hit.Result);
                }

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
            result = await scope.ServiceProvider.GetRequiredService<GeographicResolver>()
                .ResolveAsync(request, deadline.Token);
        }
        catch (OperationCanceledException) when (deadline.IsCancellationRequested &&
            !cancellationToken.IsCancellationRequested)
        {
            throw new GeographicProviderUnavailableException("place_resolver_timeout");
        }

        if (result.Status == "notFound")
        {
            lock (sync)
            {
                foreach (string expired in negatives.Where(x => x.Value.Expires <= clock.GetUtcNow()).Select(x => x.Key)
                    .ToArray())
                {
                    negatives.Remove(expired);
                }

                if (negatives.Count >= 512)
                {
                    negatives.Remove(negatives.Keys.First());
                }

                negatives[key] = (result, clock.GetUtcNow() + cache.Value.NegativeTtl);
            }
        }

        return result;
    }
}
