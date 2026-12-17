#region

using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using SmartTrip.Api.Features.PlaceEnrichment;

#endregion

namespace SmartTrip.Api.Data.PlaceEnrichment;

public sealed class PlaceCatalogDbContext(DbContextOptions<PlaceCatalogDbContext> options)
    : DbContext(options)
{
    public DbSet<EntitySitelink> Sitelinks => Set<EntitySitelink>();
    public DbSet<GeoEntity> Entities => Set<GeoEntity>();
    public DbSet<ExternalIdentity> ExternalIdentities => Set<ExternalIdentity>();
    public DbSet<EntityName> Names => Set<EntityName>();
    public DbSet<EntityFact> Facts => Set<EntityFact>();
    public DbSet<LocalizedDescription> Descriptions => Set<LocalizedDescription>();
    public DbSet<ImageAsset> Images => Set<ImageAsset>();
    public DbSet<EntityImage> EntityImages => Set<EntityImage>();
    public DbSet<FetchState> FetchStates => Set<FetchState>();

    protected override void OnModelCreating(ModelBuilder model)
    {
        model.HasDefaultSchema("place_catalog");
        EntityTypeBuilder<GeoEntity> entity = model.Entity<GeoEntity>();
        entity.ToTable("Entities", t =>
        {
            t.HasCheckConstraint("CK_Entities_Coordinates",
                "(\"Latitude\" IS NULL AND \"Longitude\" IS NULL) OR (\"Latitude\" IS NOT NULL AND \"Longitude\" IS NOT NULL AND \"Latitude\" BETWEEN -90 AND 90 AND \"Longitude\" BETWEEN -180 AND 180)");
            t.HasCheckConstraint("CK_Entities_Kind", "\"Kind\" IN ('City','Place','Region')");
            t.HasCheckConstraint("CK_Entities_Country", "\"CountryCode\" IS NULL OR \"CountryCode\" ~ '^[A-Z]{2}$'");
            t.HasCheckConstraint("CK_Entities_Admin", "\"AdminEntityId\" IS NULL OR \"AdminEntityId\" <> \"Id\"");
        });
        entity.HasKey(x => x.Id);
        entity.Property(x => x.TypeHierarchyJson).HasColumnType("jsonb").HasDefaultValue("[]");
        entity.Property(x => x.Kind).HasConversion<string>().HasMaxLength(16);
        entity.Property(x => x.CountryCode).HasMaxLength(2);
        entity.HasOne(x => x.AdminEntity).WithMany().HasForeignKey(x => x.AdminEntityId)
            .OnDelete(DeleteBehavior.Restrict);
        entity.HasIndex(x => new
        {
            x.Latitude, x.Longitude,
        });
        Provenance(entity, "Wikidata", "Wikipedia");
        entity.Property(x => x.WikipediaMetadataJson).HasColumnType("jsonb");
        entity.OwnsOne(x => x.Provenance).HasIndex(x => x.SourceId).IsUnique();
        entity.HasIndex(x => x.ExpiresAt);

        EntityTypeBuilder<ExternalIdentity> identity = model.Entity<ExternalIdentity>();
        identity.ToTable("ExternalIdentities", t =>
        {
            t.HasCheckConstraint("CK_ExternalIdentities_Provider",
                "\"Provider\" IN ('Wikidata','Wikipedia','WikimediaCommons')");
            t.HasCheckConstraint("CK_ExternalIdentities_Id", "length(btrim(\"ExternalId\")) > 0");
        });
        identity.HasKey(x => x.Id);
        identity.Property(x => x.Provider).HasConversion<string>().HasMaxLength(32);
        identity.Property(x => x.ExternalId).HasMaxLength(256).IsRequired();
        identity.HasIndex(x => new
        {
            x.Provider, x.ExternalId,
        }).IsUnique();
        identity.HasIndex(x => new
        {
            x.EntityId, x.Provider,
        }).IsUnique().HasFilter("\"Provider\" = 'Wikidata'");
        identity.HasOne(x => x.Entity).WithMany().HasForeignKey(x => x.EntityId).OnDelete(DeleteBehavior.Cascade);

        EntityTypeBuilder<EntityName> name = model.Entity<EntityName>();
        name.ToTable("Names",
            t => t.HasCheckConstraint("CK_Names_Value",
                "length(btrim(\"Value\")) > 0 AND length(btrim(\"NormalizedValue\")) > 0"));
        name.HasKey(x => x.Id);
        name.Property(x => x.Language).HasMaxLength(35).IsRequired();
        name.Property(x => x.Value).HasMaxLength(512).IsRequired();
        name.Property(x => x.NormalizedValue).HasMaxLength(512).IsRequired();
        name.HasIndex(x => new
        {
            x.EntityId, x.Language, x.NormalizedValue,
        }).IsUnique();
        name.HasIndex(x => new
        {
            x.EntityId, x.Language,
        }).IsUnique().HasFilter("\"IsPreferred\"");
        name.HasIndex(x => new
        {
            x.Language, x.NormalizedValue,
        });
        name.HasIndex(x => x.NormalizedValue);
        name.HasOne(x => x.Entity).WithMany().HasForeignKey(x => x.EntityId).OnDelete(DeleteBehavior.Cascade);
        Provenance(name, "Wikidata", "Wikipedia");

        EntityTypeBuilder<EntityFact> fact = model.Entity<EntityFact>();
        fact.ToTable("Facts",
            t => t.HasCheckConstraint("CK_Facts_Value",
                "\"PropertyId\" ~ '^P[1-9][0-9]*$' AND length(btrim(\"Value\")) > 0"));
        fact.HasKey(x => x.Id);
        fact.Property(x => x.PropertyId).HasMaxLength(32).IsRequired();
        fact.Property(x => x.Value).HasMaxLength(512).IsRequired();
        fact.HasIndex(x => new
        {
            x.EntityId, x.PropertyId, x.Value,
        }).IsUnique();
        fact.HasOne(x => x.Entity).WithMany().HasForeignKey(x => x.EntityId).OnDelete(DeleteBehavior.Cascade);
        Provenance(fact, "Wikidata");

        EntityTypeBuilder<LocalizedDescription> description = model.Entity<LocalizedDescription>();
        description.ToTable("Descriptions",
            t => t.HasCheckConstraint("CK_Descriptions_Text", "length(btrim(\"Text\")) > 0"));
        description.HasKey(x => new
        {
            x.EntityId, x.Language,
        });
        description.Property(x => x.Language).HasMaxLength(35).IsRequired();
        description.Property(x => x.Text).HasMaxLength(8000).IsRequired();
        description.HasOne(x => x.Entity).WithMany().HasForeignKey(x => x.EntityId).OnDelete(DeleteBehavior.Cascade);
        description.HasIndex(x => x.ExpiresAt);
        Provenance(description, "Wikipedia", "Wikidata");

        EntityTypeBuilder<ImageAsset> image = model.Entity<ImageAsset>();
        image.ToTable("Images", t =>
        {
            t.HasCheckConstraint("CK_Images_Dimensions", "\"Width\" > 0 AND \"Height\" > 0");
            t.HasCheckConstraint("CK_Images_Metadata",
                "length(btrim(\"Author\")) > 0 AND length(btrim(\"Attribution\")) > 0");
            t.HasCheckConstraint("CK_Images_Url",
                "\"Url\" LIKE 'https://%' AND (\"ThumbnailUrl\" IS NULL OR \"ThumbnailUrl\" LIKE 'https://%') AND (\"DownloadTrackingUrl\" IS NULL OR \"DownloadTrackingUrl\" LIKE 'https://%')");
            t.HasCheckConstraint("CK_Images_Checksum",
                "(\"Checksum\" IS NULL AND \"ChecksumAlgorithm\" IS NULL) OR (\"Checksum\" IS NOT NULL AND \"ChecksumAlgorithm\" IS NOT NULL AND \"ChecksumAlgorithm\" IN ('sha1','sha256'))");
        });
        image.HasKey(x => x.Id);
        image.Property(x => x.Url).HasMaxLength(4096).IsRequired();
        image.Property(x => x.ThumbnailUrl).HasMaxLength(4096);
        image.Property(x => x.DownloadTrackingUrl).HasMaxLength(4096);
        image.Property(x => x.Author).HasMaxLength(1024).IsRequired();
        image.Property(x => x.AuthorUrl).HasMaxLength(4096);
        image.Property(x => x.Attribution).HasMaxLength(4096).IsRequired();
        image.Property(x => x.AltText).HasMaxLength(2048);
        image.Property(x => x.Checksum).HasMaxLength(64);
        image.Property(x => x.ChecksumAlgorithm).HasMaxLength(8);
        image.HasIndex(x => new
        {
            x.ChecksumAlgorithm, x.Checksum,
        });
        image.HasIndex(x => x.ExpiresAt);
        Provenance(image, "WikimediaCommons", "Unsplash");
        image.OwnsOne(x => x.Provenance).HasIndex(x => new
        {
            x.Provider, x.SourceId,
        }).IsUnique();

        EntityTypeBuilder<EntityImage> link = model.Entity<EntityImage>();
        link.ToTable("EntityImages", t =>
        {
            t.HasCheckConstraint("CK_EntityImages_Rank", "\"Rank\" >= 0");
            t.HasCheckConstraint("CK_EntityImages_Role", "\"Role\" IN ('PlacePhoto','DestinationCover','TripCover')");
            t.HasCheckConstraint("CK_EntityImages_Relation",
                "\"Relation\" IN ('DepictsEntity','CityContext','DecorativeCover') AND (\"Role\" <> 'PlacePhoto' OR \"Relation\" = 'DepictsEntity')");
            t.HasCheckConstraint("CK_EntityImages_Evidence", "\"EvidenceUrl\" LIKE 'https://%'");
        });
        link.HasKey(x => new
        {
            x.EntityId, x.ImageId, x.Role,
        });
        link.Property(x => x.Role).HasConversion<string>().HasMaxLength(32);
        link.Property(x => x.Relation).HasConversion<string>().HasMaxLength(32);
        link.Property(x => x.EvidenceUrl).HasMaxLength(4096).IsRequired();
        link.HasOne(x => x.Entity).WithMany().HasForeignKey(x => x.EntityId).OnDelete(DeleteBehavior.Cascade);
        link.HasOne(x => x.Image).WithMany().HasForeignKey(x => x.ImageId).OnDelete(DeleteBehavior.Cascade);
        link.HasIndex(x => new
        {
            x.EntityId, x.Role, x.Rank,
        });

        EntityTypeBuilder<EntitySitelink> sitelink = model.Entity<EntitySitelink>();
        sitelink.ToTable("Sitelinks",
            t => t.HasCheckConstraint("CK_Sitelinks_Values",
                "length(btrim(\"Wiki\")) > 0 AND length(btrim(\"Title\")) > 0 AND \"Url\" LIKE 'https://%'"));
        sitelink.HasKey(x => new
        {
            x.EntityId, x.Wiki,
        });
        sitelink.Property(x => x.Wiki).HasMaxLength(64);
        sitelink.Property(x => x.Title).HasMaxLength(512).IsRequired();
        sitelink.Property(x => x.Url).HasMaxLength(4096).IsRequired();
        sitelink.HasIndex(x => new
        {
            x.Wiki, x.Title,
        }).IsUnique();
        sitelink.HasOne(x => x.Entity).WithMany().HasForeignKey(x => x.EntityId).OnDelete(DeleteBehavior.Cascade);
        Provenance(sitelink, "Wikidata", "Wikipedia");

        EntityTypeBuilder<FetchState> fetch = model.Entity<FetchState>();
        fetch.ToTable("FetchStates", t =>
        {
            t.HasCheckConstraint("CK_FetchStates_Outcome", "\"Outcome\" IN ('Available','NotFound')");
            t.HasCheckConstraint("CK_FetchStates_Ttl", "\"ExpiresAt\" > \"FetchedAt\"");
        });
        fetch.HasKey(x => x.Key);
        fetch.Property(x => x.Key).HasMaxLength(256);
        fetch.Property(x => x.Outcome).HasConversion<string>().HasMaxLength(16);
        fetch.HasOne(x => x.Entity).WithMany().HasForeignKey(x => x.EntityId).OnDelete(DeleteBehavior.Cascade);
        fetch.HasIndex(x => x.ExpiresAt);
    }

    private static void Provenance<T>(EntityTypeBuilder<T> builder, params string[] providers) where T : class
    {
        builder.OwnsOne(typeof(Provenance), "Provenance", source =>
        {
            source.Property(nameof(Features.PlaceEnrichment.Provenance.Provider)).HasColumnName("SourceProvider")
                .HasConversion<string>().HasMaxLength(32);
            source.Property(nameof(Features.PlaceEnrichment.Provenance.SourceId)).HasColumnName("SourceId")
                .HasMaxLength(256).IsRequired();
            source.Property(nameof(Features.PlaceEnrichment.Provenance.SourceUrl)).HasColumnName("SourceUrl")
                .HasMaxLength(4096).IsRequired();
            source.Property(nameof(Features.PlaceEnrichment.Provenance.Revision)).HasColumnName("SourceRevision")
                .HasMaxLength(256);
            source.Property(nameof(Features.PlaceEnrichment.Provenance.License)).HasColumnName("License")
                .HasMaxLength(256).IsRequired();
            source.Property(nameof(Features.PlaceEnrichment.Provenance.LicenseUrl)).HasColumnName("LicenseUrl")
                .HasMaxLength(4096).IsRequired();
            source.Property(nameof(Features.PlaceEnrichment.Provenance.RetrievedAt)).HasColumnName("RetrievedAt");
        });
        builder.Navigation("Provenance").IsRequired();
        builder.ToTable(t =>
        {
            t.HasCheckConstraint($"CK_{typeof(T).Name}_Source",
                $"\"SourceProvider\" IN ({string.Join(',', providers.Select(p => $"'{p}'"))})");
            t.HasCheckConstraint($"CK_{typeof(T).Name}_Provenance",
                "length(btrim(\"SourceId\")) > 0 AND \"SourceUrl\" LIKE 'https://%' AND length(btrim(\"License\")) > 0 AND \"LicenseUrl\" LIKE 'https://%'");
            t.HasCheckConstraint($"CK_{typeof(T).Name}_Ttl", "\"ExpiresAt\" > \"RetrievedAt\"");
        });
    }

    private void NormalizeEntries()
    {
        foreach (var entry in ChangeTracker.Entries().Where(e => e.State is EntityState.Added or EntityState.Modified)
            .ToArray())
        {
            if (entry.Entity is EntityName name)
            {
                name.Language = CatalogCacheKey.Language(name.Language);
                name.NormalizedValue = CatalogCacheKey.NormalizeName(name.Value);
            }

            if (entry.Entity is LocalizedDescription description)
            {
                description.Language = CatalogCacheKey.Language(description.Language);
            }
        }
    }

    public override int SaveChanges(bool acceptAllChangesOnSuccess)
    {
        NormalizeEntries();
        return base.SaveChanges(acceptAllChangesOnSuccess);
    }

    public override Task<int> SaveChangesAsync(
        bool acceptAllChangesOnSuccess,
        CancellationToken cancellationToken = default)
    {
        NormalizeEntries();
        return base.SaveChangesAsync(acceptAllChangesOnSuccess, cancellationToken);
    }
}
