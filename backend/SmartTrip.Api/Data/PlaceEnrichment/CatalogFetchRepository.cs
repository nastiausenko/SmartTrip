#region

using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SmartTrip.Api.Features.PlaceEnrichment;

#endregion

namespace SmartTrip.Api.Data.PlaceEnrichment;

public enum CatalogSection
{
    Facts,
    Profile,
    PrimaryImageFact,
    Description,
    Photos,
    Covers,
    PrimaryPhoto,
}

// Fetch state is stored separately from payloads. Callers persist successful payloads
// and this state in the same transaction; provider failures must not mark an absence.
public sealed class CatalogFetchRepository(PlaceCatalogDbContext db,
    IOptions<CatalogCacheOptions> options,
    TimeProvider clock
)
{
    public Task<FetchState?> FindFreshAsync(
        Guid entityId,
        CatalogSection section,
        string? language = null,
        CancellationToken cancellationToken = default)
    {
        string key = Key(entityId, section, language);
        var now = clock.GetUtcNow();
        return db.FetchStates.AsNoTracking()
            .SingleOrDefaultAsync(x => x.Key == key && x.ExpiresAt > now, cancellationToken);
    }

    public async Task RecordAsync(
        Guid entityId,
        CatalogSection section,
        FetchOutcome outcome,
        string? language = null,
        CancellationToken cancellationToken = default)
    {
        string key = Key(entityId, section, language);
        var now = clock.GetUtcNow();
        var ttl = outcome == FetchOutcome.NotFound
            ? options.Value.NegativeTtl
            : section switch
            {
                CatalogSection.Facts or CatalogSection.Profile or CatalogSection.PrimaryImageFact => options.Value
                    .FactsTtl,
                CatalogSection.Description => options.Value.DescriptionTtl,
                CatalogSection.Photos or CatalogSection.PrimaryPhoto => options.Value.PhotosTtl,
                CatalogSection.Covers => options.Value.CoversTtl,
                _ => throw new ArgumentOutOfRangeException(nameof(section)),
            };
        if (!Enum.IsDefined(outcome))
        {
            throw new ArgumentOutOfRangeException(nameof(outcome));
        }

        var expires = now + ttl;
        // Atomic upsert prevents duplicate states when independent requests finish together.
        await db.Database.ExecuteSqlInterpolatedAsync($"""
                                                       INSERT INTO place_catalog."FetchStates" ("Key", "EntityId", "Outcome", "FetchedAt", "ExpiresAt")
                                                       VALUES ({key}, {entityId}, {outcome.ToString()}, {now}, {expires})
                                                       ON CONFLICT ("Key") DO UPDATE SET "Outcome" = EXCLUDED."Outcome",
                                                           "FetchedAt" = EXCLUDED."FetchedAt", "ExpiresAt" = EXCLUDED."ExpiresAt"
                                                       WHERE "FetchStates"."FetchedAt" <= EXCLUDED."FetchedAt"
                                                       """, cancellationToken);
    }

    public async Task ReconcileFactsAsync(Guid entityId, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        DateTimeOffset? expires = await db.Facts.Where(x => x.EntityId == entityId && x.ExpiresAt > now)
            .Select(x => (DateTimeOffset?)x.ExpiresAt).MinAsync(ct);
        string key = CatalogCacheKey.Facts(entityId);
        if (expires is null)
        {
            // An unrequested/empty fact set is not a successful facts fetch.
            await db.FetchStates.Where(x => x.Key == key).ExecuteDeleteAsync(ct);
            return;
        }

        await RecordAsync(entityId, CatalogSection.Facts, FetchOutcome.Available, cancellationToken: ct);
        await db.FetchStates.Where(x => x.Key == key && x.ExpiresAt > expires.Value)
            .ExecuteUpdateAsync(set => set.SetProperty(x => x.ExpiresAt, expires.Value), ct);
    }

    private static string Key(Guid id, CatalogSection section, string? language)
    {
        return section switch
        {
            CatalogSection.Profile when language is null => $"profile:v1:{id:N}",
            CatalogSection.PrimaryImageFact when language is null => $"p18:v1:{id:N}",
            CatalogSection.Facts when language is null => CatalogCacheKey.Facts(id),
            CatalogSection.Description => CatalogCacheKey.Description(id,
                language ?? throw new ArgumentException("Description language is required.")),
            CatalogSection.PrimaryPhoto when language is null => CatalogCacheKey.PrimaryPhoto(id),
            CatalogSection.Photos when language is null => CatalogCacheKey.Photos(id),
            CatalogSection.Covers when language is null => CatalogCacheKey.Covers(id),
            _ => throw new ArgumentException("Invalid section or unexpected language."),
        };
    }
}
