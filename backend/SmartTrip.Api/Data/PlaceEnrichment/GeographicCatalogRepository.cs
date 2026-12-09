using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using Npgsql;
using SmartTrip.Api.Features.PlaceEnrichment;

namespace SmartTrip.Api.Data.PlaceEnrichment;

public sealed class GeographicCatalogRepository(PlaceCatalogDbContext db, CatalogFetchRepository fetch,
    IOptions<CatalogCacheOptions> cache, TimeProvider clock) : IGeographicCatalog
{
    public async Task<GeographicEntitySnapshot[]> FindAsync(ResolveRequest request, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var normalized = CatalogCacheKey.NormalizeName(request.Name);
        var baseName = request.Kind == "place" ? GeographicMatcher.NameWithoutQualifier(normalized) : normalized;
        var qid = request.KnownIdentity?.ExternalId;
        var rows = await db.Entities.AsNoTracking().Where(x =>
            request.EntityId != null ? x.Id == request.EntityId : qid != null ? x.Provenance.SourceId == qid :
            x.ExpiresAt > now && db.Names.Any(n => n.EntityId == x.Id && n.ExpiresAt > now && (n.NormalizedValue == normalized || request.Kind == "place" && (n.NormalizedValue == baseName || n.NormalizedValue.StartsWith(baseName + " (") && n.NormalizedValue.EndsWith(")")))))
            .OrderBy(x => x.Id).Take(33).ToArrayAsync(ct);
        var ids = rows.Select(x => x.Id).ToArray();
        var names = await db.Names.AsNoTracking().Where(x => ids.Contains(x.EntityId) && x.ExpiresAt > now).ToArrayAsync(ct);
        var links = await db.Sitelinks.AsNoTracking().Where(x => ids.Contains(x.EntityId) && x.ExpiresAt > now).ToArrayAsync(ct);
        var descriptions = await db.Descriptions.AsNoTracking().Where(x => ids.Contains(x.EntityId) && x.Language == request.Language && x.ExpiresAt > now).ToArrayAsync(ct);
        var result = new List<GeographicEntitySnapshot>();
        foreach (var row in rows)
        {
            var state = await fetch.FindFreshAsync(row.Id, CatalogSection.Profile, cancellationToken: ct);
            var metadata = row.WikipediaMetadataJson is null ? null : JsonSerializer.Deserialize<WikipediaMetadata>(row.WikipediaMetadataJson);
            if (row.Provenance.Provider == CatalogProvider.Wikidata && row.Kind == GeoEntityKind.Place)
            {
                var descriptionState = await fetch.FindFreshAsync(row.Id, CatalogSection.Description, request.Language, ct);
                var text = descriptions.FirstOrDefault(x => x.EntityId == row.Id);
                metadata = descriptionState is null ? null : new WikipediaMetadata(null, text?.Text, request.Language,
                    text?.Provenance.SourceUrl ?? links.FirstOrDefault(x => x.EntityId == row.Id && x.Wiki == request.Language.Split('-')[0] + "wiki")?.Url ?? "https://www.wikidata.org/wiki/" + row.Provenance.SourceId);
            }
            result.Add(new(row.Provenance.SourceId, row.Provenance.Revision ?? "", names.Where(x => x.EntityId == row.Id).Select(x => new GeographicName(x.Language, x.Value, x.IsPreferred)).ToArray(),
                [], [], row.CountryCode, [], [],
                row.Latitude is { } latitude && row.Longitude is { } longitude ? new(latitude, longitude) : null,
                [], links.Where(x => x.EntityId == row.Id).Select(x => new GeographicSitelink(x.Wiki, x.Title, x.Url)).ToArray(),
                row.Id, row.Kind, RetrievedAt: row.Provenance.RetrievedAt,
                ExpiresAt: state?.Outcome == FetchOutcome.Available ? (row.ExpiresAt < state.ExpiresAt ? row.ExpiresAt : state.ExpiresAt) : DateTimeOffset.MinValue,
                Provider: row.Provenance.Provider, Metadata: metadata));
        }
        return result.ToArray();
    }

    public async Task<Guid> SaveConfirmedAsync(GeographicEntitySnapshot entity, GeoEntityKind kind, CancellationToken ct)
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
                    var storedKind = row?.Kind;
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
                        Provenance Source() => new() { Provider = item.Provider, SourceId = item.Qid,
                            SourceUrl = item.Provider == CatalogProvider.Wikipedia ? item.Metadata?.Url ?? "https://www.wikipedia.org" : "https://www.wikidata.org/wiki/" + item.Qid, Revision = string.IsNullOrEmpty(item.Revision) ? null : item.Revision,
                            License = item.Provider == CatalogProvider.Wikipedia ? "CC BY-SA 4.0" : "CC0-1.0", LicenseUrl = item.Provider == CatalogProvider.Wikipedia ? "https://creativecommons.org/licenses/by-sa/4.0/" : "https://creativecommons.org/publicdomain/zero/1.0/", RetrievedAt = retrieved };
                        row.WikipediaMetadataJson = item.Metadata is null ? row.WikipediaMetadataJson : JsonSerializer.Serialize(item.Metadata);
                        row.TypeHierarchyJson = item.TypeHierarchy is null ? row.TypeHierarchyJson : JsonSerializer.Serialize(item.TypeHierarchy);
                        var newKind = item.Qid == entity.Qid ? kind : GeographicMatcher.Kind(item) ?? GeoEntityKind.Region;
                        // A generic geographic Place result is not evidence that a
                        // previously confirmed city stopped being a Destination.
                        row.Kind = storedKind == GeoEntityKind.City && newKind == GeoEntityKind.Place ? GeoEntityKind.City : newKind;
                        row.Latitude = item.Coordinate?.Latitude; row.Longitude = item.Coordinate?.Longitude;
                        row.CountryCode = item.CountryCode ?? row.CountryCode; row.Provenance = Source(); row.ExpiresAt = expires;
                        await db.SaveChangesAsync(ct);
                        // Compact context responses must preserve earlier fresh localized names.
                        var languages = item.Names.Select(x => x.Language).Distinct().ToArray();
                        await db.Names.Where(x => x.EntityId == row.Id && (languages.Contains(x.Language) || x.ExpiresAt <= clock.GetUtcNow())).ExecuteDeleteAsync(ct);
                        var properties = item.Facts.Keys.ToArray();
                        await db.Facts.Where(x => x.EntityId == row.Id && properties.Contains(x.PropertyId)).ExecuteDeleteAsync(ct);
                        var wikis = item.Sitelinks.Select(x => x.Wiki).Distinct().ToArray();
                        await db.Sitelinks.Where(x => x.EntityId == row.Id && (wikis.Contains(x.Wiki) || x.ExpiresAt <= clock.GetUtcNow())).ExecuteDeleteAsync(ct);
                        foreach (var name in item.Names.GroupBy(x => new { x.Language, Value = CatalogCacheKey.NormalizeName(x.Value) }).Select(x => x.OrderByDescending(n => n.Preferred).First()))
                            db.Names.Add(new EntityName { EntityId = row.Id, Language = name.Language, Value = name.Value,
                                IsPreferred = name.Preferred, Provenance = Source(), ExpiresAt = expires });
                        foreach (var (property, values) in item.Facts)
                            foreach (var value in values.Distinct()) db.Facts.Add(new EntityFact { EntityId = row.Id, PropertyId = property, Value = value, Provenance = Source(), ExpiresAt = expires });
                        foreach (var link in item.Sitelinks.DistinctBy(x => x.Wiki)) db.Sitelinks.Add(new EntitySitelink { EntityId = row.Id,
                            Wiki = link.Wiki, Title = link.Title, Url = link.Url, Provenance = Source(), ExpiresAt = expires });
                        if (item.Metadata is { } metadata && kind == GeoEntityKind.Place)
                        {
                            await db.Descriptions.Where(x => x.EntityId == row.Id && x.Language == metadata.Language).ExecuteDeleteAsync(ct);
                            if (!string.IsNullOrWhiteSpace(metadata.Description))
                            {
                                db.Descriptions.Add(new LocalizedDescription { EntityId = row.Id, Language = metadata.Language,
                                    Text = metadata.Description, Provenance = new Provenance { Provider = CatalogProvider.Wikipedia, SourceId = item.Qid, SourceUrl = metadata.Url, License = "CC BY-SA 4.0", LicenseUrl = "https://creativecommons.org/licenses/by-sa/4.0/", RetrievedAt = clock.GetUtcNow() }, ExpiresAt = clock.GetUtcNow() + cache.Value.DescriptionTtl });
                            }
                            await fetch.RecordAsync(row.Id, CatalogSection.Description, string.IsNullOrWhiteSpace(metadata.Description) ? FetchOutcome.NotFound : FetchOutcome.Available, metadata.Language, ct);
                        }
                        var identity = await db.ExternalIdentities.SingleOrDefaultAsync(x => x.EntityId == row.Id && x.Provider == CatalogProvider.Wikidata, ct);
                        if (identity is null) db.ExternalIdentities.Add(new ExternalIdentity { EntityId = row.Id, Provider = CatalogProvider.Wikidata, ExternalId = item.Qid, VerifiedAt = retrieved });
                        else identity.VerifiedAt = retrieved;
                        await db.SaveChangesAsync(ct);
                        await fetch.RecordAsync(row.Id, CatalogSection.Profile, FetchOutcome.Available, cancellationToken: ct);
                        await fetch.ReconcileFactsAsync(row.Id, ct);
                        if (item.Facts.TryGetValue("P18", out var files))
                        {
                            await fetch.RecordAsync(row.Id, CatalogSection.PrimaryImageFact, files.Length > 0 ? FetchOutcome.Available : FetchOutcome.NotFound, cancellationToken: ct);
                            var full = CatalogCacheKey.Photos(row.Id);
                            var primary = CatalogCacheKey.PrimaryPhoto(row.Id);
                            await db.FetchStates.Where(x => x.EntityId == row.Id && x.Outcome == FetchOutcome.NotFound && (x.Key == full || x.Key == primary)).ExecuteDeleteAsync(ct);
                        }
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
