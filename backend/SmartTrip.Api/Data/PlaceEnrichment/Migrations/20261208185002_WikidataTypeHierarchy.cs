using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace SmartTrip.Api.Data.PlaceEnrichment.Migrations
{
    /// <inheritdoc />
    public partial class WikidataTypeHierarchy : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "TypeHierarchyJson",
                schema: "place_catalog",
                table: "Entities",
                type: "jsonb",
                nullable: false,
                defaultValue: "[]");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "TypeHierarchyJson",
                schema: "place_catalog",
                table: "Entities");
        }
    }
}
