using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace TeamBuilder.Migrator.Migrations
{
    /// <inheritdoc />
    public partial class InitialCreate : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "Stories",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    RepositoryOwner = table.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: false),
                    RepositoryName = table.Column<string>(type: "nvarchar(100)", maxLength: 100, nullable: false),
                    IssueNumber = table.Column<long>(type: "bigint", nullable: false),
                    IssueUrl = table.Column<string>(type: "nvarchar(2048)", maxLength: 2048, nullable: false),
                    Title = table.Column<string>(type: "nvarchar(256)", maxLength: 256, nullable: false),
                    Body = table.Column<string>(type: "nvarchar(max)", nullable: true),
                    BranchName = table.Column<string>(type: "nvarchar(1024)", maxLength: 1024, nullable: true),
                    Priority = table.Column<string>(type: "nvarchar(16)", maxLength: 16, nullable: false),
                    Status = table.Column<string>(type: "nvarchar(32)", maxLength: 32, nullable: false),
                    HandoffNotes = table.Column<string>(type: "nvarchar(max)", nullable: true),
                    RevisionCount = table.Column<int>(type: "int", nullable: false),
                    ClaimToken = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    ClaimExpiresAt = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: true),
                    CreatedAt = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false),
                    UpdatedAt = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_Stories", x => x.Id);
                    table.CheckConstraint("CK_Stories_Claim", "([ClaimToken] IS NULL AND [ClaimExpiresAt] IS NULL) OR ([ClaimToken] IS NOT NULL AND [ClaimExpiresAt] IS NOT NULL)");
                    table.CheckConstraint("CK_Stories_IssueNumber", "[IssueNumber] > 0");
                    table.CheckConstraint("CK_Stories_Priority", "[Priority] IN ('High', 'Medium', 'Low')");
                    table.CheckConstraint("CK_Stories_RevisionCount", "[RevisionCount] >= 0");
                    table.CheckConstraint("CK_Stories_Status", "[Status] IN ('ReadyForPm', 'PmInProgress', 'PmBlocked', 'DevInProgress', 'QaInProgress', 'QaBlocked', 'AwaitingReview', 'Failed', 'Completed')");
                });

            migrationBuilder.CreateIndex(
                name: "IX_Stories_RepositoryOwner_RepositoryName_IssueNumber",
                table: "Stories",
                columns: new[] { "RepositoryOwner", "RepositoryName", "IssueNumber" },
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "Stories");
        }
    }
}
