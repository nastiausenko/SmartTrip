using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace SmartTrip.Api.Data.PlaceEnrichment.Migrations
{
    /// <inheritdoc />
    public partial class WikipediaScenarioMetadata : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropCheckConstraint(
                name: "CK_EntitySitelink_Source",
                schema: "place_catalog",
                table: "Sitelinks");

            migrationBuilder.DropCheckConstraint(
                name: "CK_EntityName_Source",
                schema: "place_catalog",
                table: "Names");

            migrationBuilder.DropCheckConstraint(
                name: "CK_GeoEntity_Source",
                schema: "place_catalog",
                table: "Entities");

            migrationBuilder.AddColumn<string>(
                name: "WikipediaMetadataJson",
                schema: "place_catalog",
                table: "Entities",
                type: "jsonb",
                nullable: true);

            migrationBuilder.AddCheckConstraint(
                name: "CK_EntitySitelink_Source",
                schema: "place_catalog",
                table: "Sitelinks",
                sql: "\"SourceProvider\" IN ('Wikidata','Wikipedia')");

            migrationBuilder.AddCheckConstraint(
                name: "CK_EntityName_Source",
                schema: "place_catalog",
                table: "Names",
                sql: "\"SourceProvider\" IN ('Wikidata','Wikipedia')");

            migrationBuilder.AddCheckConstraint(
                name: "CK_GeoEntity_Source",
                schema: "place_catalog",
                table: "Entities",
                sql: "\"SourceProvider\" IN ('Wikidata','Wikipedia')");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropCheckConstraint(
                name: "CK_EntitySitelink_Source",
                schema: "place_catalog",
                table: "Sitelinks");

            migrationBuilder.DropCheckConstraint(
                name: "CK_EntityName_Source",
                schema: "place_catalog",
                table: "Names");

            migrationBuilder.DropCheckConstraint(
                name: "CK_GeoEntity_Source",
                schema: "place_catalog",
                table: "Entities");

            migrationBuilder.DropColumn(
                name: "WikipediaMetadataJson",
                schema: "place_catalog",
                table: "Entities");

            migrationBuilder.AddCheckConstraint(
                name: "CK_EntitySitelink_Source",
                schema: "place_catalog",
                table: "Sitelinks",
                sql: "\"SourceProvider\" IN ('Wikidata')");

            migrationBuilder.AddCheckConstraint(
                name: "CK_EntityName_Source",
                schema: "place_catalog",
                table: "Names",
                sql: "\"SourceProvider\" IN ('Wikidata')");

            migrationBuilder.AddCheckConstraint(
                name: "CK_GeoEntity_Source",
                schema: "place_catalog",
                table: "Entities",
                sql: "\"SourceProvider\" IN ('Wikidata')");
        }
    }
}
