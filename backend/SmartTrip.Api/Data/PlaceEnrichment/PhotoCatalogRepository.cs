#region

using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using Npgsql;
using SmartTrip.Api.Features.PlaceEnrichment;

#endregion

namespace SmartTrip.Api.Data.PlaceEnrichment;

public sealed class PhotoCatalogRepository(PlaceCatalogDbContext db,
    CatalogFetchRepository fetch,
    IOptions<CatalogCacheOptions> cache,
    TimeProvider clock
) : IPhotoCatalog
{
    public Task<PhotoCache?> ReadAsync(Guid entityId, CancellationToken cancellationToken)
    {
        return ReadAsync(entityId, false, cancellationToken);
    }

    public async Task<PhotoCache?> ReadAsync(Guid entityId, bool primaryOnly, CancellationToken cancellationToken)
    {
        var entity = await db.Entities.AsNoTracking().SingleOrDefaultAsync(x => x.Id == entityId, cancellationToken);
        if (entity is null)
        {
            return null;
        }

        var now = clock.GetUtcNow();
        bool confirmed = entity.Provenance.Provider is CatalogProvider.Wikidata or CatalogProvider.Wikipedia &&
            ResolveContract.QidPattern().IsMatch(entity.Provenance.SourceId) &&
            await db.ExternalIdentities.AnyAsync(
                x => x.EntityId == entityId && x.Provider == CatalogProvider.Wikidata &&
                    x.ExternalId == entity.Provenance.SourceId, cancellationToken);
        var factsState =
            await fetch.FindFreshAsync(entityId, CatalogSection.Profile, cancellationToken: cancellationToken);
        var wiki = entity.WikipediaMetadataJson is null
            ? null
            : JsonSerializer.Deserialize<WikipediaMetadata>(entity.WikipediaMetadataJson);
        var p18State = await fetch.FindFreshAsync(entityId, CatalogSection.PrimaryImageFact,
            cancellationToken: cancellationToken);
        string[] p18 = await db.Facts.AsNoTracking()
            .Where(x => x.EntityId == entityId && x.PropertyId == "P18" && x.ExpiresAt > now).Select(x => x.Value)
            .ToArrayAsync(cancellationToken);
        var context = new PhotoEntityContext(entityId, entity.Provenance.SourceId,
            p18.Length > 0 ? p18 : wiki?.Image is { } filename ? [filename] : [],
            [],
            confirmed && entity.ExpiresAt > now && factsState?.Outcome == FetchOutcome.Available, primaryOnly,
            p18.Length > 0 ? "https://www.wikidata.org/wiki/" + entity.Provenance.SourceId : wiki?.Url,
            p18State is not null || p18.Length > 0);
        var state = await fetch.FindFreshAsync(entityId, CatalogSection.Photos, cancellationToken: cancellationToken);
        if (primaryOnly && state is null)
        {
            state = await fetch.FindFreshAsync(entityId, CatalogSection.PrimaryPhoto,
                cancellationToken: cancellationToken);
        }

        if (state?.Outcome == FetchOutcome.NotFound && !context.P18Checked)
        {
            state = null;
        }

        var role = entity.Kind == GeoEntityKind.City ? ImageRole.DestinationCover : ImageRole.PlacePhoto;
        EntityImage[] links = await db.EntityImages.AsNoTracking().Include(x => x.Image).Where(x =>
                x.EntityId == entityId &&
                (x.Role == role || x.Role == ImageRole.PlacePhoto) && x.Relation == ImageRelation.DepictsEntity &&
                x.ExpiresAt > now &&
                x.Image.ExpiresAt > now && x.Image.Provenance.Provider == CatalogProvider.WikimediaCommons)
            .OrderBy(x => x.Rank).ThenBy(x => x.ImageId).ToArrayAsync(cancellationToken);
        EntityImage[] unique = links.Where(x => x.Image.ThumbnailUrl is not null)
            .DistinctBy(x =>
                x.Image.Checksum is { } sum ? x.Image.ChecksumAlgorithm + ":" + sum : x.Image.Provenance.SourceId)
            .ToArray();
        EnrichmentPhoto[] photos = unique.Select(x => new EnrichmentPhoto(x.ImageId, "wikimediaCommons",
            x.Image.Provenance.SourceId,
            x.Image.Url, x.Image.ThumbnailUrl!, x.Image.Width, x.Image.Height, x.Image.Author, x.Image.AuthorUrl,
            x.Image.Provenance.License, x.Image.Provenance.LicenseUrl, x.Image.Attribution,
            x.Image.Provenance.SourceUrl,
            x.Image.AltText, x.EvidenceUrl)).ToArray();
        List<DateTimeOffset> expiries =
            unique.Select(x => x.ExpiresAt < x.Image.ExpiresAt ? x.ExpiresAt : x.Image.ExpiresAt).ToList();
        if (state is not null)
        {
            expiries.Add(state.ExpiresAt);
        }

        return new PhotoCache(context, state, photos, expiries.Count > 0 ? expiries.Min() : null);
    }

    public Task SaveAsync(Guid entityId, CommonsLookup lookup, CancellationToken cancellationToken)
    {
        return SaveAsync(entityId, lookup, false, cancellationToken);
    }

    public async Task SaveAsync(
        Guid entityId,
        CommonsLookup lookup,
        bool primaryOnly,
        CancellationToken cancellationToken)
    {
        for (int attempt = 0;; attempt++)
        {
            await using var transaction = await db.Database.BeginTransactionAsync(cancellationToken);
            try
            {
                var entity = await db.Entities
                    .FromSqlInterpolated(
                        $"SELECT * FROM place_catalog.\"Entities\" WHERE \"Id\" = {entityId} FOR UPDATE")
                    .SingleAsync(cancellationToken);
                var role = entity.Kind == GeoEntityKind.City ? ImageRole.DestinationCover : ImageRole.PlacePhoto;
                if (lookup.P18 is { } files)
                {
                    await db.Facts.Where(x => x.EntityId == entityId && x.PropertyId == "P18")
                        .ExecuteDeleteAsync(cancellationToken);
                    foreach (string filename in files.Distinct())
                    {
                        db.Facts.Add(new EntityFact
                        {
                            EntityId = entityId,
                            PropertyId = "P18",
                            Value = filename,
                            ExpiresAt = clock.GetUtcNow() + cache.Value.FactsTtl,
                            Provenance = new Provenance
                            {
                                Provider = CatalogProvider.Wikidata,
                                SourceId = entity.Provenance.SourceId,
                                SourceUrl = "https://www.wikidata.org/wiki/" + entity.Provenance.SourceId,
                                License = "CC0-1.0",
                                LicenseUrl = "https://creativecommons.org/publicdomain/zero/1.0/",
                                RetrievedAt = clock.GetUtcNow(),
                            },
                        });
                    }

                    await db.SaveChangesAsync(cancellationToken);
                    await fetch.RecordAsync(entityId, CatalogSection.PrimaryImageFact,
                        files.Length > 0 ? FetchOutcome.Available : FetchOutcome.NotFound,
                        cancellationToken: cancellationToken);
                    await fetch.ReconcileFactsAsync(entityId, cancellationToken);
                    if (files.Length > 0)
                    {
                        string full = CatalogCacheKey.Photos(entityId);
                        string primary = CatalogCacheKey.PrimaryPhoto(entityId);
                        await db.FetchStates
                            .Where(x => x.EntityId == entityId && x.Outcome == FetchOutcome.NotFound &&
                                (x.Key == full || x.Key == primary)).ExecuteDeleteAsync(cancellationToken);
                    }
                }

                CommonsPhoto[] photos = lookup.Photos.DistinctBy(x => x.ProviderId).ToArray();
                Dictionary<string, ImageAsset> stored = new();
                foreach (var photo in photos.OrderBy(x => x.ProviderId, StringComparer.Ordinal))
                {
                    var image = await db.Images
                        .FromSqlInterpolated(
                            $"SELECT * FROM place_catalog.\"Images\" WHERE \"SourceProvider\" = 'WikimediaCommons' AND \"SourceId\" = {photo.ProviderId} FOR UPDATE")
                        .SingleOrDefaultAsync(cancellationToken);
                    if (image is null)
                    {
                        image = new ImageAsset();
                        db.Images.Add(image);
                    }

                    if (image.Provenance.RetrievedAt <= photo.RetrievedAt)
                    {
                        image.Url = photo.OriginalUrl;
                        image.ThumbnailUrl = photo.ThumbnailUrl;
                        image.Width = photo.Width;
                        image.Height = photo.Height;
                        image.Author = photo.Author;
                        image.AuthorUrl = photo.AuthorUrl;
                        image.Attribution = photo.Attribution;
                        image.AltText = photo.AltText;
                        image.Checksum = photo.Checksum;
                        image.ChecksumAlgorithm = photo.Checksum is null ? null : "sha1";
                        image.Provenance = new Provenance
                        {
                            Provider = CatalogProvider.WikimediaCommons,
                            SourceId = photo.ProviderId,
                            SourceUrl = photo.SourceUrl,
                            Revision = photo.Revision,
                            License = photo.License,
                            LicenseUrl = photo.LicenseUrl,
                            RetrievedAt = photo.RetrievedAt,
                        };
                        image.ExpiresAt = photo.RetrievedAt + cache.Value.PhotosTtl;
                    }

                    stored[photo.ProviderId] = image;
                }

                await db.SaveChangesAsync(cancellationToken);
                if (lookup.Complete && !primaryOnly)
                {
                    await db.EntityImages.Where(x => x.EntityId == entityId &&
                            (x.Role == role || x.Role == ImageRole.PlacePhoto) &&
                            x.Image.Provenance.Provider == CatalogProvider.WikimediaCommons)
                        .ExecuteDeleteAsync(cancellationToken);
                }

                int rank = 0;
                // Preserve distinct source/licensing records, but do not show byte-identical files twice.
                foreach (var photo in photos.OrderByDescending(x => x.IsPrimary)
                    .DistinctBy(x => x.Checksum is { } checksum ? "sha1:" + checksum : x.ProviderId))
                {
                    var image = stored[photo.ProviderId];
                    var link = await db.EntityImages.SingleOrDefaultAsync(
                        x => x.EntityId == entityId && x.ImageId == image.Id && x.Role == role, cancellationToken);
                    if (link is null)
                    {
                        link = new EntityImage
                        {
                            EntityId = entityId, ImageId = image.Id, Role = role,
                        };
                        db.EntityImages.Add(link);
                    }

                    link.Relation = ImageRelation.DepictsEntity;
                    link.Rank = rank++;
                    link.EvidenceUrl = photo.EvidenceUrl;
                    link.VerifiedAt = photo.RetrievedAt;
                    link.ExpiresAt = photo.RetrievedAt + cache.Value.PhotosTtl;
                }

                await db.SaveChangesAsync(cancellationToken);
                if (photos.Length > 0)
                {
                    string fullKey = CatalogCacheKey.Photos(entityId);
                    string primaryKey = CatalogCacheKey.PrimaryPhoto(entityId);
                    await db.FetchStates.Where(x => x.EntityId == entityId && x.Outcome == FetchOutcome.NotFound &&
                        (x.Key == fullKey || x.Key == primaryKey)).ExecuteDeleteAsync(cancellationToken);
                }

                if (lookup.Complete)
                {
                    await fetch.RecordAsync(entityId, primaryOnly ? CatalogSection.PrimaryPhoto : CatalogSection.Photos,
                        photos.Length == 0 ? FetchOutcome.NotFound : FetchOutcome.Available,
                        cancellationToken: cancellationToken);
                }

                await transaction.CommitAsync(cancellationToken);
                db.ChangeTracker.Clear();
                return;
            }
            catch (DbUpdateException error) when (attempt < 2 && error.InnerException is PostgresException
                {
                    SqlState: PostgresErrorCodes.UniqueViolation,
                })
            {
                await transaction.RollbackAsync(cancellationToken);
                db.ChangeTracker.Clear();
            }
        }
    }
}
