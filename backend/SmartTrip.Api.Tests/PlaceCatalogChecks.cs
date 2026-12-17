#region

using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;
using Npgsql;
using SmartTrip.Api.Data.PlaceEnrichment;
using SmartTrip.Api.Features.PlaceEnrichment;

#endregion

internal static class PlaceCatalogChecks
{
    public static async Task RunAsync(bool postgres)
    {
        var entityId = Guid.NewGuid();
        Require(CatalogCacheKey.Description(entityId, "UK") == CatalogCacheKey.Description(entityId, "uk"),
            "Canonical language casing");
        Require(CatalogCacheKey.Description(entityId, "uk") != CatalogCacheKey.Description(entityId, "en"),
            "Languages are isolated");
        Require(CatalogCacheKey.Description(entityId, "zh-Hant") != CatalogCacheKey.Description(entityId, "zh-Hans"),
            "Script distinction preserved");
        Require(new CatalogCacheOptions().IsValid() && !new CatalogCacheOptions
        {
            NegativeTtl = TimeSpan.Zero,
        }.IsValid(), "TTL validation");
        var services = new ServiceCollection();
        services.AddPlaceCatalog(new ConfigurationBuilder().Build());
        Require(services.All(x => x.ServiceType != typeof(PlaceCatalogDbContext)),
            "No database requirement for AI-only deployments");
        using (var model = Db("Host=localhost;Database=model_only"))
        {
            Require(!model.Database.HasPendingModelChanges(), "Migration snapshot matches current model");
            string sql = model.Database.GenerateCreateScript();
            Require(sql.Contains("CK_GeoEntity_Source") && sql.Contains("CK_ImageAsset_Source"),
                "Source checks generated");
        }

        Console.WriteLine("Place catalog configuration/model checks passed.");
        if (!postgres)
        {
            return;
        }

        string adminConnection = Environment.GetEnvironmentVariable("SMARTTRIP_TEST_POSTGRES")
            ?? throw new InvalidOperationException(
                "Set SMARTTRIP_TEST_POSTGRES to a local PostgreSQL admin connection.");
        // Create and drop only a uniquely named database owned by this test run.
        string name = "smarttrip_catalog_test_" + Guid.NewGuid().ToString("N");
        await using var admin = new NpgsqlConnection(adminConnection);
        await admin.OpenAsync();
        await using (var create = new NpgsqlCommand($"CREATE DATABASE {name}", admin))
        {
            await create.ExecuteNonQueryAsync();
        }

        string connection = new NpgsqlConnectionStringBuilder(adminConnection)
        {
            Database = name, Pooling = false,
        }.ConnectionString;
        try
        {
            await using (var db = Db(connection))
            {
                await db.Database.MigrateAsync();
                await db.Database.MigrateAsync();
                var entity = Entity(entityId);
                db.Entities.Add(entity);
                db.ExternalIdentities.Add(new ExternalIdentity
                {
                    EntityId = entityId, Provider = CatalogProvider.Wikidata, ExternalId = "Q90", VerifiedAt = Now,
                });
                db.Names.Add(new EntityName
                {
                    EntityId = entityId,
                    Language = "UK",
                    Value = "  Париж  ",
                    IsPreferred = true,
                    Provenance = Source(),
                    ExpiresAt = Now.AddDays(30),
                });
                db.Descriptions.Add(new LocalizedDescription
                {
                    EntityId = entityId,
                    Language = "uk",
                    Text = "Місто у Франції.",
                    Provenance = Source(CatalogProvider.Wikipedia),
                    ExpiresAt = Now.AddDays(7),
                });
                db.Descriptions.Add(new LocalizedDescription
                {
                    EntityId = entityId,
                    Language = "en",
                    Text = "City in France.",
                    Provenance = Source(CatalogProvider.Wikipedia),
                    ExpiresAt = Now.AddDays(7),
                });
                db.Images.Add(Image());
                await db.SaveChangesAsync();
                db.ChangeTracker.Clear();
                var storedName = await db.Names.SingleAsync();
                Require(storedName.Language == "uk" && storedName.NormalizedValue == "париж",
                    "Persisted canonical name");
                Require(await db.Descriptions.CountAsync() == 2, "Localized descriptions coexist");
                var imageId = await db.Images.Select(x => x.Id).SingleAsync();
                db.EntityImages.Add(new EntityImage
                {
                    EntityId = entityId,
                    ImageId = imageId,
                    Role = ImageRole.PlacePhoto,
                    Relation = ImageRelation.DepictsEntity,
                    EvidenceUrl = "https://www.wikidata.org/wiki/Q90",
                    VerifiedAt = Now,
                    ExpiresAt = Now.AddDays(7),
                });
                await db.SaveChangesAsync();
            }

            await Reject(connection, db => db.ExternalIdentities.Add(new ExternalIdentity
            {
                EntityId = entityId, Provider = CatalogProvider.Wikidata, ExternalId = "Q90", VerifiedAt = Now,
            }), PostgresErrorCodes.UniqueViolation);
            await Reject(connection, db => db.Entities.Add(Entity(Guid.NewGuid())), PostgresErrorCodes.UniqueViolation);
            await Reject(connection, db =>
            {
                var bad = Image();
                bad.Provenance.SourceId = "checksum-test";
                bad.Checksum = "abc";
                db.Images.Add(bad);
            }, PostgresErrorCodes.CheckViolation);
            await Reject(connection, db => db.Images.Add(Image()), PostgresErrorCodes.UniqueViolation);
            await Reject(connection, db =>
            {
                var bad = Entity(Guid.NewGuid());
                bad.Latitude = 100;
                db.Entities.Add(bad);
            }, PostgresErrorCodes.CheckViolation);
            await Reject(connection, db =>
            {
                var bad = Entity(Guid.NewGuid());
                bad.Provenance.Provider = (CatalogProvider)99;
                db.Entities.Add(bad);
            }, PostgresErrorCodes.CheckViolation);
            await Reject(connection, db => db.ExternalIdentities.Add(new ExternalIdentity
            {
                EntityId = Guid.NewGuid(), Provider = CatalogProvider.Wikidata, ExternalId = "Q1", VerifiedAt = Now,
            }), PostgresErrorCodes.ForeignKeyViolation);
            await Reject(connection, db =>
            {
                var bad = Entity(Guid.NewGuid());
                bad.ExpiresAt = Now.AddMinutes(-1);
                db.Entities.Add(bad);
            }, PostgresErrorCodes.CheckViolation);
            await Reject(connection, db => db.Names.Add(new EntityName
            {
                EntityId = entityId,
                Language = "uk",
                Value = "ПАРИЖ",
                Provenance = Source(),
                ExpiresAt = Now.AddDays(7),
            }), PostgresErrorCodes.UniqueViolation);

            var clock = new TestClock(Now);
            await using (var db = Db(connection))
            {
                var repository = new CatalogFetchRepository(db, Options.Create(new CatalogCacheOptions()), clock);
                await repository.RecordAsync(entityId, CatalogSection.Description, FetchOutcome.NotFound, "uk");
                Require(
                    (await repository.FindFreshAsync(entityId, CatalogSection.Description, "UK"))?.Outcome ==
                    FetchOutcome.NotFound, "Negative cache reused");
                Require(await repository.FindFreshAsync(entityId, CatalogSection.Description, "en") is null,
                    "Negative cache does not cross languages");
                clock.Now = Now.AddHours(6);
                Require(await repository.FindFreshAsync(entityId, CatalogSection.Description, "uk") is null,
                    "Negative TTL expires at boundary");
                await repository.RecordAsync(entityId, CatalogSection.Description, FetchOutcome.Available, "uk");
                Require(await db.FetchStates.CountAsync() == 1, "Upsert deduplicates state");
                Require(
                    (await repository.FindFreshAsync(entityId, CatalogSection.Description, "uk"))?.Outcome ==
                    FetchOutcome.Available, "Success replaces absence");
            }

            clock.Now = Now.AddHours(6).AddDays(7);
            await using (var expired = Db(connection))
            {
                Require(
                    await new CatalogFetchRepository(expired, Options.Create(new CatalogCacheOptions()), clock)
                        .FindFreshAsync(entityId, CatalogSection.Description, "uk") is null,
                    "Positive TTL expires at boundary");
            }

            await Task.WhenAll(Enumerable.Range(0, 4).Select(async _ =>
            {
                await using var db = Db(connection);
                await new CatalogFetchRepository(db, Options.Create(new CatalogCacheOptions()), clock).RecordAsync(
                    entityId, CatalogSection.Photos, FetchOutcome.NotFound);
            }));
            await using (var db = Db(connection))
            {
                Require(await db.FetchStates.CountAsync() == 2, "Concurrent cache upserts deduplicated");
                await db.Entities.Where(x => x.Id == entityId).ExecuteDeleteAsync();
                Require(
                    !await db.EntityImages.AnyAsync() && !await db.Descriptions.AnyAsync() &&
                    !await db.FetchStates.AnyAsync(), "Catalog dependent rows cascade");
                Require(await db.Images.CountAsync() == 1, "Shared image survives entity deletion");
                var migrator = db.GetService<IMigrator>();
                await migrator.MigrateAsync("0");
                await migrator.MigrateAsync();
                Require(!await db.Entities.AnyAsync(), "Migration rollback and reapply");
            }

            await GeographicSourceChecks.PersistenceChecks(connection);
            await CommonsChecks.PersistenceChecks(connection);
            Console.WriteLine("Place catalog PostgreSQL migration, constraint, deduplication and TTL checks passed.");
        }
        finally
        {
            await using var drop = new NpgsqlCommand($"DROP DATABASE {name} WITH (FORCE)", admin);
            await drop.ExecuteNonQueryAsync();
        }
    }

    private static readonly DateTimeOffset Now = new(2026, 12, 8, 12, 0, 0, TimeSpan.Zero);

    private static PlaceCatalogDbContext Db(string connection)
    {
        return new PlaceCatalogDbContext(new DbContextOptionsBuilder<PlaceCatalogDbContext>().UseNpgsql(connection)
            .Options);
    }

    private static GeoEntity Entity(Guid id)
    {
        return new GeoEntity
        {
            Id = id,
            Kind = GeoEntityKind.City,
            CountryCode = "FR",
            Latitude = 48.85,
            Longitude = 2.35,
            Provenance = Source(),
            ExpiresAt = Now.AddDays(30),
        };
    }

    private static Provenance Source(CatalogProvider provider = CatalogProvider.Wikidata)
    {
        return new Provenance
        {
            Provider = provider,
            SourceId = "Q90",
            SourceUrl = "https://www.wikidata.org/wiki/Q90",
            Revision = "1",
            License = "CC0",
            LicenseUrl = "https://creativecommons.org/publicdomain/zero/1.0/",
            RetrievedAt = Now,
        };
    }

    private static ImageAsset Image()
    {
        return new ImageAsset
        {
            Url = "https://upload.wikimedia.org/example.jpg",
            Width = 800,
            Height = 600,
            Author = "Example",
            Attribution = "Example / CC0",
            Provenance = Source(CatalogProvider.WikimediaCommons),
            ExpiresAt = Now.AddDays(7),
        };
    }

    private static async Task Reject(string connection, Action<PlaceCatalogDbContext> write, string sqlState)
    {
        await using var db = Db(connection);
        write(db);
        try
        {
            await db.SaveChangesAsync();
        }
        catch (DbUpdateException error) when (error.InnerException is PostgresException pg && pg.SqlState == sqlState)
        {
            return;
        }

        throw new InvalidOperationException($"Expected PostgreSQL constraint rejection {sqlState}.");
    }

    private static void Require(bool condition, string message)
    {
        if (!condition)
        {
            throw new InvalidOperationException(message);
        }
    }

    private sealed class TestClock(DateTimeOffset now) : TimeProvider
    {
        public DateTimeOffset Now { get; set; } = now;

        public override DateTimeOffset GetUtcNow()
        {
            return Now;
        }
    }
}
