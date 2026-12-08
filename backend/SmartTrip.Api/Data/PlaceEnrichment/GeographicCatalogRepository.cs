using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using Npgsql;
using SmartTrip.Api.Features.PlaceEnrichment;

namespace SmartTrip.Api.Data.PlaceEnrichment;

public sealed class GeographicCatalogRepository(PlaceCatalogDbContext db, CatalogFetchRepository fetch,
    IOptions<CatalogCacheOptions> cache, TimeProvider clock) : IGeographicCatalog
{
    public async Task<WikidataEntity[]> FindAsync(ResolveRequest request, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var normalized = CatalogCacheKey.NormalizeName(request.Name);
        var qid = request.KnownIdentity?.ExternalId;
        var rows = await db.Entities.AsNoTracking().Where(x =>
            request.EntityId != null ? x.Id == request.EntityId : qid != null ? x.Provenance.SourceId == qid :
            x.ExpiresAt > now && db.Names.Any(n => n.EntityId == x.Id && n.ExpiresAt > now && n.NormalizedValue == normalized))
            .OrderBy(x => x.Id).Take(33).ToArrayAsync(ct);
        var ids = rows.Select(x => x.Id).ToArray();
        var names = await db.Names.AsNoTracking().Where(x => ids.Contains(x.EntityId) && x.ExpiresAt > now).ToArrayAsync(ct);
        var facts = await db.Facts.AsNoTracking().Where(x => ids.Contains(x.EntityId) && x.ExpiresAt > now).ToArrayAsync(ct);
        var links = await db.Sitelinks.AsNoTracking().Where(x => ids.Contains(x.EntityId) && x.ExpiresAt > now).ToArrayAsync(ct);
        var adminQids = facts.Where(x => x.PropertyId == "P131").Select(x => x.Value).ToArray();
        var adminNames = await (from name in db.Names.AsNoTracking() join entity in db.Entities.AsNoTracking() on name.EntityId equals entity.Id
            where adminQids.Contains(entity.Provenance.SourceId) && name.ExpiresAt > now
            select new { Qid = entity.Provenance.SourceId, name.Value }).ToArrayAsync(ct);
        var result = new List<WikidataEntity>();
        foreach (var row in rows)
        {
            var state = await fetch.FindFreshAsync(row.Id, CatalogSection.Facts, cancellationToken: ct);
            var values = facts.Where(x => x.EntityId == row.Id).GroupBy(x => x.PropertyId).ToDictionary(x => x.Key, x => x.Select(y => y.Value).ToArray());
            var admins = values.GetValueOrDefault("P131") ?? [];
            result.Add(new(row.Provenance.SourceId, row.Provenance.Revision ?? "", names.Where(x => x.EntityId == row.Id).Select(x => new WikidataName(x.Language, x.Value, x.IsPreferred)).ToArray(),
                values.GetValueOrDefault("P31") ?? [], values.GetValueOrDefault("P17") ?? [], row.CountryCode, admins,
                adminNames.Where(x => admins.Contains(x.Qid)).Select(x => x.Value).Distinct().ToArray(),
                row.Latitude is { } latitude && row.Longitude is { } longitude ? new(latitude, longitude) : null,
                values, links.Where(x => x.EntityId == row.Id).Select(x => new WikidataSitelink(x.Wiki, x.Title, x.Url)).ToArray(),
                row.Id, row.Kind, RetrievedAt: row.Provenance.RetrievedAt,
                ExpiresAt: state?.Outcome == FetchOutcome.Available ? (row.ExpiresAt < state.ExpiresAt ? row.ExpiresAt : state.ExpiresAt) : DateTimeOffset.MinValue,
                TypeHierarchy: JsonSerializer.Deserialize<WikidataTypeEvidence[]>(row.TypeHierarchyJson)));
        }
        return result.ToArray();
    }

    public async Task<Guid> SaveConfirmedAsync(WikidataEntity entity, GeoEntityKind kind, CancellationToken ct)
    {
        // Ordinary short SQL transactions/row locks, not distributed refresh leases.
        for (var attempt = 0; ; attempt++)
        {
            await using var transaction = await db.Database.BeginTransactionAsync(ct);
            try
            {
                Guid result = default;
                foreach (var item in (entity.ContextEntities ?? []).Append(entity).DistinctBy(x => x.Qid).OrderBy(x => x.Qid, StringComparer.Ordinal))
                {
                    var row = await db.Entities.FromSqlInterpolated($"SELECT * FROM place_catalog.\"Entities\" WHERE \"SourceId\" = {item.Qid} FOR UPDATE").SingleOrDefaultAsync(ct);
                    var retrieved = item.RetrievedAt == default ? clock.GetUtcNow() : item.RetrievedAt;
                    if (row is null)
                    {
                        row = new GeoEntity();
                        db.Entities.Add(row);
                    }
                    if (row.Provenance.RetrievedAt <= retrieved)
                    {
                        var expires = (item.TypeHierarchy ?? []).Select(x => x.RetrievedAt + cache.Value.FactsTtl)
                            .Append(retrieved + cache.Value.FactsTtl).Min();
                        Provenance Source() => new() { Provider = CatalogProvider.Wikidata, SourceId = item.Qid,
                            SourceUrl = "https://www.wikidata.org/wiki/" + item.Qid, Revision = string.IsNullOrEmpty(item.Revision) ? null : item.Revision,
                            License = "CC0-1.0", LicenseUrl = "https://creativecommons.org/publicdomain/zero/1.0/", RetrievedAt = retrieved };
                        row.TypeHierarchyJson = JsonSerializer.Serialize(item.TypeHierarchy ?? []);
                        row.Kind = item.Qid == entity.Qid ? kind : GeographicMatcher.Kind(item) ?? GeoEntityKind.Region;
                        row.Latitude = item.Coordinate?.Latitude; row.Longitude = item.Coordinate?.Longitude;
                        row.CountryCode = item.CountryCode; row.Provenance = Source(); row.ExpiresAt = expires;
                        await db.SaveChangesAsync(ct);
                        // Compact context responses must preserve earlier fresh localized names.
                        var languages = item.Names.Select(x => x.Language).Distinct().ToArray();
                        await db.Names.Where(x => x.EntityId == row.Id && (languages.Contains(x.Language) || x.ExpiresAt <= clock.GetUtcNow())).ExecuteDeleteAsync(ct);
                        await db.Facts.Where(x => x.EntityId == row.Id).ExecuteDeleteAsync(ct);
                        var wikis = item.Sitelinks.Select(x => x.Wiki).Distinct().ToArray();
                        await db.Sitelinks.Where(x => x.EntityId == row.Id && (wikis.Contains(x.Wiki) || x.ExpiresAt <= clock.GetUtcNow())).ExecuteDeleteAsync(ct);
                        foreach (var name in item.Names.GroupBy(x => new { x.Language, Value = CatalogCacheKey.NormalizeName(x.Value) }).Select(x => x.OrderByDescending(n => n.Preferred).First()))
                            db.Names.Add(new EntityName { EntityId = row.Id, Language = name.Language, Value = name.Value,
                                IsPreferred = name.Preferred, Provenance = Source(), ExpiresAt = expires });
                        foreach (var (property, values) in item.Facts)
                            foreach (var value in values.Distinct()) db.Facts.Add(new EntityFact { EntityId = row.Id, PropertyId = property, Value = value, Provenance = Source(), ExpiresAt = expires });
                        foreach (var link in item.Sitelinks.DistinctBy(x => x.Wiki)) db.Sitelinks.Add(new EntitySitelink { EntityId = row.Id,
                            Wiki = link.Wiki, Title = link.Title, Url = link.Url, Provenance = Source(), ExpiresAt = expires });
                        var identity = await db.ExternalIdentities.SingleOrDefaultAsync(x => x.EntityId == row.Id && x.Provider == CatalogProvider.Wikidata, ct);
                        if (identity is null) db.ExternalIdentities.Add(new ExternalIdentity { EntityId = row.Id, Provider = CatalogProvider.Wikidata, ExternalId = item.Qid, VerifiedAt = retrieved });
                        else identity.VerifiedAt = retrieved;
                        await db.SaveChangesAsync(ct);
                        await fetch.RecordAsync(row.Id, CatalogSection.Facts, FetchOutcome.Available, cancellationToken: ct);
                    }
                    if (item.Qid == entity.Qid) result = row.Id;
                }
                var root = await db.Entities.SingleAsync(x => x.Id == result, ct);
                var admins = await db.Facts.Where(x => x.EntityId == result && x.PropertyId == "P131").Select(x => x.Value).ToArrayAsync(ct);
                root.AdminEntityId = admins.Length == 1 ? await db.Entities.Where(x => x.Provenance.SourceId == admins[0] && x.Id != result)
                    .Select(x => (Guid?)x.Id).SingleOrDefaultAsync(ct) : null;
                await db.SaveChangesAsync(ct);
                await transaction.CommitAsync(ct);
                db.ChangeTracker.Clear();
                return result;
            }
            catch (DbUpdateException error) when (attempt < 2 && error.InnerException is PostgresException { SqlState: PostgresErrorCodes.UniqueViolation })
            {
                await transaction.RollbackAsync(ct);
                db.ChangeTracker.Clear();
            }
        }
    }
}
