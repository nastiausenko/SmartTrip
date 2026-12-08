using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace SmartTrip.Api.Data.PlaceEnrichment.Migrations
{
    /// <inheritdoc />
    public partial class InitialPlaceCatalog : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.EnsureSchema(
                name: "place_catalog");

            migrationBuilder.CreateTable(
                name: "Entities",
                schema: "place_catalog",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    Kind = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    Latitude = table.Column<double>(type: "double precision", nullable: true),
                    Longitude = table.Column<double>(type: "double precision", nullable: true),
                    CountryCode = table.Column<string>(type: "character varying(2)", maxLength: 2, nullable: true),
                    AdminEntityId = table.Column<Guid>(type: "uuid", nullable: true),
                    SourceProvider = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    SourceId = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: false),
                    SourceUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
                    SourceRevision = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: true),
                    License = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: false),
                    LicenseUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
                    RetrievedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    ExpiresAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Entities", x => x.Id);
                    table.CheckConstraint("CK_Entities_Admin", "\"AdminEntityId\" IS NULL OR \"AdminEntityId\" <> \"Id\"");
                    table.CheckConstraint("CK_Entities_Coordinates", "(\"Latitude\" IS NULL AND \"Longitude\" IS NULL) OR (\"Latitude\" IS NOT NULL AND \"Longitude\" IS NOT NULL AND \"Latitude\" BETWEEN -90 AND 90 AND \"Longitude\" BETWEEN -180 AND 180)");
                    table.CheckConstraint("CK_Entities_Country", "\"CountryCode\" IS NULL OR \"CountryCode\" ~ '^[A-Z]{2}$'");
                    table.CheckConstraint("CK_Entities_Kind", "\"Kind\" IN ('City','Place','Region')");
                    table.CheckConstraint("CK_GeoEntity_Provenance", "length(btrim(\"SourceId\")) > 0 AND \"SourceUrl\" LIKE 'https://%' AND length(btrim(\"License\")) > 0 AND \"LicenseUrl\" LIKE 'https://%'");
                    table.CheckConstraint("CK_GeoEntity_Source", "\"SourceProvider\" IN ('Wikidata')");
                    table.CheckConstraint("CK_GeoEntity_Ttl", "\"ExpiresAt\" > \"RetrievedAt\"");
                    table.ForeignKey(
                        name: "FK_Entities_Entities_AdminEntityId",
                        column: x => x.AdminEntityId,
                        principalSchema: "place_catalog",
                        principalTable: "Entities",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "Images",
                schema: "place_catalog",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    Url = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
                    ThumbnailUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: true),
                    DownloadTrackingUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: true),
                    Width = table.Column<int>(type: "integer", nullable: false),
                    Height = table.Column<int>(type: "integer", nullable: false),
                    AltText = table.Column<string>(type: "character varying(2048)", maxLength: 2048, nullable: true),
                    Author = table.Column<string>(type: "character varying(1024)", maxLength: 1024, nullable: false),
                    AuthorUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: true),
                    Attribution = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
                    Checksum = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: true),
                    ChecksumAlgorithm = table.Column<string>(type: "character varying(8)", maxLength: 8, nullable: true),
                    SourceProvider = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    SourceId = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: false),
                    SourceUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
                    SourceRevision = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: true),
                    License = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: false),
                    LicenseUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
                    RetrievedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    ExpiresAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Images", x => x.Id);
                    table.CheckConstraint("CK_ImageAsset_Provenance", "length(btrim(\"SourceId\")) > 0 AND \"SourceUrl\" LIKE 'https://%' AND length(btrim(\"License\")) > 0 AND \"LicenseUrl\" LIKE 'https://%'");
                    table.CheckConstraint("CK_ImageAsset_Source", "\"SourceProvider\" IN ('WikimediaCommons','Unsplash')");
                    table.CheckConstraint("CK_ImageAsset_Ttl", "\"ExpiresAt\" > \"RetrievedAt\"");
                    table.CheckConstraint("CK_Images_Checksum", "(\"Checksum\" IS NULL AND \"ChecksumAlgorithm\" IS NULL) OR (\"Checksum\" IS NOT NULL AND \"ChecksumAlgorithm\" IS NOT NULL AND \"ChecksumAlgorithm\" IN ('sha1','sha256'))");
                    table.CheckConstraint("CK_Images_Dimensions", "\"Width\" > 0 AND \"Height\" > 0");
                    table.CheckConstraint("CK_Images_Metadata", "length(btrim(\"Author\")) > 0 AND length(btrim(\"Attribution\")) > 0");
                    table.CheckConstraint("CK_Images_Url", "\"Url\" LIKE 'https://%' AND (\"ThumbnailUrl\" IS NULL OR \"ThumbnailUrl\" LIKE 'https://%') AND (\"DownloadTrackingUrl\" IS NULL OR \"DownloadTrackingUrl\" LIKE 'https://%')");
                });

            migrationBuilder.CreateTable(
                name: "Descriptions",
                schema: "place_catalog",
                columns: table => new
                {
                    EntityId = table.Column<Guid>(type: "uuid", nullable: false),
                    Language = table.Column<string>(type: "character varying(35)", maxLength: 35, nullable: false),
                    Text = table.Column<string>(type: "character varying(8000)", maxLength: 8000, nullable: false),
                    IsAdapted = table.Column<bool>(type: "boolean", nullable: false),
                    SourceProvider = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    SourceId = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: false),
                    SourceUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
                    SourceRevision = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: true),
                    License = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: false),
                    LicenseUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
                    RetrievedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    ExpiresAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Descriptions", x => new { x.EntityId, x.Language });
                    table.CheckConstraint("CK_Descriptions_Text", "length(btrim(\"Text\")) > 0");
                    table.CheckConstraint("CK_LocalizedDescription_Provenance", "length(btrim(\"SourceId\")) > 0 AND \"SourceUrl\" LIKE 'https://%' AND length(btrim(\"License\")) > 0 AND \"LicenseUrl\" LIKE 'https://%'");
                    table.CheckConstraint("CK_LocalizedDescription_Source", "\"SourceProvider\" IN ('Wikipedia','Wikidata')");
                    table.CheckConstraint("CK_LocalizedDescription_Ttl", "\"ExpiresAt\" > \"RetrievedAt\"");
                    table.ForeignKey(
                        name: "FK_Descriptions_Entities_EntityId",
                        column: x => x.EntityId,
                        principalSchema: "place_catalog",
                        principalTable: "Entities",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "ExternalIdentities",
                schema: "place_catalog",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    EntityId = table.Column<Guid>(type: "uuid", nullable: false),
                    Provider = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    ExternalId = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: false),
                    VerifiedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_ExternalIdentities", x => x.Id);
                    table.CheckConstraint("CK_ExternalIdentities_Id", "length(btrim(\"ExternalId\")) > 0");
                    table.CheckConstraint("CK_ExternalIdentities_Provider", "\"Provider\" IN ('Wikidata','Wikipedia','WikimediaCommons')");
                    table.ForeignKey(
                        name: "FK_ExternalIdentities_Entities_EntityId",
                        column: x => x.EntityId,
                        principalSchema: "place_catalog",
                        principalTable: "Entities",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "Facts",
                schema: "place_catalog",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    EntityId = table.Column<Guid>(type: "uuid", nullable: false),
                    PropertyId = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    Value = table.Column<string>(type: "character varying(512)", maxLength: 512, nullable: false),
                    SourceProvider = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    SourceId = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: false),
                    SourceUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
                    SourceRevision = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: true),
                    License = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: false),
                    LicenseUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
                    RetrievedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    ExpiresAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Facts", x => x.Id);
                    table.CheckConstraint("CK_EntityFact_Provenance", "length(btrim(\"SourceId\")) > 0 AND \"SourceUrl\" LIKE 'https://%' AND length(btrim(\"License\")) > 0 AND \"LicenseUrl\" LIKE 'https://%'");
                    table.CheckConstraint("CK_EntityFact_Source", "\"SourceProvider\" IN ('Wikidata')");
                    table.CheckConstraint("CK_EntityFact_Ttl", "\"ExpiresAt\" > \"RetrievedAt\"");
                    table.CheckConstraint("CK_Facts_Value", "\"PropertyId\" ~ '^P[1-9][0-9]*$' AND length(btrim(\"Value\")) > 0");
                    table.ForeignKey(
                        name: "FK_Facts_Entities_EntityId",
                        column: x => x.EntityId,
                        principalSchema: "place_catalog",
                        principalTable: "Entities",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "FetchStates",
                schema: "place_catalog",
                columns: table => new
                {
                    Key = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: false),
                    EntityId = table.Column<Guid>(type: "uuid", nullable: false),
                    Outcome = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    FetchedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    ExpiresAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_FetchStates", x => x.Key);
                    table.CheckConstraint("CK_FetchStates_Outcome", "\"Outcome\" IN ('Available','NotFound')");
                    table.CheckConstraint("CK_FetchStates_Ttl", "\"ExpiresAt\" > \"FetchedAt\"");
                    table.ForeignKey(
                        name: "FK_FetchStates_Entities_EntityId",
                        column: x => x.EntityId,
                        principalSchema: "place_catalog",
                        principalTable: "Entities",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "Names",
                schema: "place_catalog",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    EntityId = table.Column<Guid>(type: "uuid", nullable: false),
                    Language = table.Column<string>(type: "character varying(35)", maxLength: 35, nullable: false),
                    Value = table.Column<string>(type: "character varying(512)", maxLength: 512, nullable: false),
                    NormalizedValue = table.Column<string>(type: "character varying(512)", maxLength: 512, nullable: false),
                    IsPreferred = table.Column<bool>(type: "boolean", nullable: false),
                    SourceProvider = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    SourceId = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: false),
                    SourceUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
                    SourceRevision = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: true),
                    License = table.Column<string>(type: "character varying(256)", maxLength: 256, nullable: false),
                    LicenseUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
                    RetrievedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    ExpiresAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Names", x => x.Id);
                    table.CheckConstraint("CK_EntityName_Provenance", "length(btrim(\"SourceId\")) > 0 AND \"SourceUrl\" LIKE 'https://%' AND length(btrim(\"License\")) > 0 AND \"LicenseUrl\" LIKE 'https://%'");
                    table.CheckConstraint("CK_EntityName_Source", "\"SourceProvider\" IN ('Wikidata')");
                    table.CheckConstraint("CK_EntityName_Ttl", "\"ExpiresAt\" > \"RetrievedAt\"");
                    table.CheckConstraint("CK_Names_Value", "length(btrim(\"Value\")) > 0 AND length(btrim(\"NormalizedValue\")) > 0");
                    table.ForeignKey(
                        name: "FK_Names_Entities_EntityId",
                        column: x => x.EntityId,
                        principalSchema: "place_catalog",
                        principalTable: "Entities",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "EntityImages",
                schema: "place_catalog",
                columns: table => new
                {
                    EntityId = table.Column<Guid>(type: "uuid", nullable: false),
                    ImageId = table.Column<Guid>(type: "uuid", nullable: false),
                    Role = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    Relation = table.Column<string>(type: "character varying(32)", maxLength: 32, nullable: false),
                    Rank = table.Column<int>(type: "integer", nullable: false),
                    EvidenceUrl = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
                    VerifiedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    ExpiresAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_EntityImages", x => new { x.EntityId, x.ImageId, x.Role });
                    table.CheckConstraint("CK_EntityImages_Evidence", "\"EvidenceUrl\" LIKE 'https://%'");
                    table.CheckConstraint("CK_EntityImages_Rank", "\"Rank\" >= 0");
                    table.CheckConstraint("CK_EntityImages_Relation", "\"Relation\" IN ('DepictsEntity','CityContext','DecorativeCover') AND (\"Role\" <> 'PlacePhoto' OR \"Relation\" = 'DepictsEntity')");
                    table.CheckConstraint("CK_EntityImages_Role", "\"Role\" IN ('PlacePhoto','DestinationCover','TripCover')");
                    table.ForeignKey(
                        name: "FK_EntityImages_Entities_EntityId",
                        column: x => x.EntityId,
                        principalSchema: "place_catalog",
                        principalTable: "Entities",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_EntityImages_Images_ImageId",
                        column: x => x.ImageId,
                        principalSchema: "place_catalog",
                        principalTable: "Images",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "IX_Descriptions_ExpiresAt",
                schema: "place_catalog",
                table: "Descriptions",
                column: "ExpiresAt");

            migrationBuilder.CreateIndex(
                name: "IX_Entities_AdminEntityId",
                schema: "place_catalog",
                table: "Entities",
                column: "AdminEntityId");

            migrationBuilder.CreateIndex(
                name: "IX_Entities_ExpiresAt",
                schema: "place_catalog",
                table: "Entities",
                column: "ExpiresAt");

            migrationBuilder.CreateIndex(
                name: "IX_Entities_Latitude_Longitude",
                schema: "place_catalog",
                table: "Entities",
                columns: new[] { "Latitude", "Longitude" });

            migrationBuilder.CreateIndex(
                name: "IX_Entities_SourceId",
                schema: "place_catalog",
                table: "Entities",
                column: "SourceId",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_EntityImages_EntityId_Role_Rank",
                schema: "place_catalog",
                table: "EntityImages",
                columns: new[] { "EntityId", "Role", "Rank" });

            migrationBuilder.CreateIndex(
                name: "IX_EntityImages_ImageId",
                schema: "place_catalog",
                table: "EntityImages",
                column: "ImageId");

            migrationBuilder.CreateIndex(
                name: "IX_ExternalIdentities_EntityId_Provider",
                schema: "place_catalog",
                table: "ExternalIdentities",
                columns: new[] { "EntityId", "Provider" },
                unique: true,
                filter: "\"Provider\" = 'Wikidata'");

            migrationBuilder.CreateIndex(
                name: "IX_ExternalIdentities_Provider_ExternalId",
                schema: "place_catalog",
                table: "ExternalIdentities",
                columns: new[] { "Provider", "ExternalId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_Facts_EntityId_PropertyId_Value",
                schema: "place_catalog",
                table: "Facts",
                columns: new[] { "EntityId", "PropertyId", "Value" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_FetchStates_EntityId",
                schema: "place_catalog",
                table: "FetchStates",
                column: "EntityId");

            migrationBuilder.CreateIndex(
                name: "IX_FetchStates_ExpiresAt",
                schema: "place_catalog",
                table: "FetchStates",
                column: "ExpiresAt");

            migrationBuilder.CreateIndex(
                name: "IX_Images_ChecksumAlgorithm_Checksum",
                schema: "place_catalog",
                table: "Images",
                columns: new[] { "ChecksumAlgorithm", "Checksum" });

            migrationBuilder.CreateIndex(
                name: "IX_Images_ExpiresAt",
                schema: "place_catalog",
                table: "Images",
                column: "ExpiresAt");

            migrationBuilder.CreateIndex(
                name: "IX_Images_SourceProvider_SourceId",
                schema: "place_catalog",
                table: "Images",
                columns: new[] { "SourceProvider", "SourceId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_Names_EntityId_Language",
                schema: "place_catalog",
                table: "Names",
                columns: new[] { "EntityId", "Language" },
                unique: true,
                filter: "\"IsPreferred\"");

            migrationBuilder.CreateIndex(
                name: "IX_Names_EntityId_Language_NormalizedValue",
                schema: "place_catalog",
                table: "Names",
                columns: new[] { "EntityId", "Language", "NormalizedValue" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_Names_Language_NormalizedValue",
                schema: "place_catalog",
                table: "Names",
                columns: new[] { "Language", "NormalizedValue" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "Descriptions",
                schema: "place_catalog");

            migrationBuilder.DropTable(
                name: "EntityImages",
                schema: "place_catalog");

            migrationBuilder.DropTable(
                name: "ExternalIdentities",
                schema: "place_catalog");

            migrationBuilder.DropTable(
                name: "Facts",
                schema: "place_catalog");

            migrationBuilder.DropTable(
                name: "FetchStates",
                schema: "place_catalog");

            migrationBuilder.DropTable(
                name: "Names",
                schema: "place_catalog");

            migrationBuilder.DropTable(
                name: "Images",
                schema: "place_catalog");

            migrationBuilder.DropTable(
                name: "Entities",
                schema: "place_catalog");
        }
    }
}
