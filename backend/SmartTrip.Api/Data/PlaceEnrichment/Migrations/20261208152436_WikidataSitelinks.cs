using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace SmartTrip.Api.Data.PlaceEnrichment.Migrations
{
    /// <inheritdoc />
    public partial class WikidataSitelinks : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "Sitelinks",
                schema: "place_catalog",
                columns: table => new
                {
                    EntityId = table.Column<Guid>(type: "uuid", nullable: false),
                    Wiki = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: false),
                    Title = table.Column<string>(type: "character varying(512)", maxLength: 512, nullable: false),
                    Url = table.Column<string>(type: "character varying(4096)", maxLength: 4096, nullable: false),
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
                    table.PrimaryKey("PK_Sitelinks", x => new { x.EntityId, x.Wiki });
                    table.CheckConstraint("CK_EntitySitelink_Provenance", "length(btrim(\"SourceId\")) > 0 AND \"SourceUrl\" LIKE 'https://%' AND length(btrim(\"License\")) > 0 AND \"LicenseUrl\" LIKE 'https://%'");
                    table.CheckConstraint("CK_EntitySitelink_Source", "\"SourceProvider\" IN ('Wikidata')");
                    table.CheckConstraint("CK_EntitySitelink_Ttl", "\"ExpiresAt\" > \"RetrievedAt\"");
                    table.CheckConstraint("CK_Sitelinks_Values", "length(btrim(\"Wiki\")) > 0 AND length(btrim(\"Title\")) > 0 AND \"Url\" LIKE 'https://%'");
                    table.ForeignKey(
                        name: "FK_Sitelinks_Entities_EntityId",
                        column: x => x.EntityId,
                        principalSchema: "place_catalog",
                        principalTable: "Entities",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "IX_Names_NormalizedValue",
                schema: "place_catalog",
                table: "Names",
                column: "NormalizedValue");

            migrationBuilder.CreateIndex(
                name: "IX_Sitelinks_Wiki_Title",
                schema: "place_catalog",
                table: "Sitelinks",
                columns: new[] { "Wiki", "Title" },
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "Sitelinks",
                schema: "place_catalog");

            migrationBuilder.DropIndex(
                name: "IX_Names_NormalizedValue",
                schema: "place_catalog",
                table: "Names");
        }
    }
}
