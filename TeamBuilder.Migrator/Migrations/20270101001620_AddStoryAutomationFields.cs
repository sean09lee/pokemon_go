using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace TeamBuilder.Migrator.Migrations
{
    /// <inheritdoc />
    public partial class AddStoryAutomationFields : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "AcceptanceCriteria",
                table: "Stories",
                type: "nvarchar(max)",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "CommitSha",
                table: "Stories",
                type: "nvarchar(64)",
                maxLength: 64,
                nullable: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "AcceptanceCriteria",
                table: "Stories");

            migrationBuilder.DropColumn(
                name: "CommitSha",
                table: "Stories");
        }
    }
}
