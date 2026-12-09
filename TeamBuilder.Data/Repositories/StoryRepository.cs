using Microsoft.EntityFrameworkCore;
using TeamBuilder.Data.Context;
using TeamBuilder.Data.Contracts;
using TeamBuilder.Data.Entities;
using TeamBuilder.Data.Enums;

namespace TeamBuilder.Data.Repositories;

public sealed class StoryRepository(ApplicationContext db) : IStoryRepository
{
    public Task<Story?> GetAsync(Guid id, CancellationToken cancellationToken) =>
        db.Stories.AsNoTracking().SingleOrDefaultAsync(story => story.Id == id, cancellationToken);

    public async Task<bool> UpdateStateAsync(Guid id, StoryStatus expected, StoryStatus next, string? handoffNotes,
        string? branchName, int revisionIncrement, DateTimeOffset updatedAt, CancellationToken cancellationToken)
    {
        var affected = await db.Stories.Where(story => story.Id == id && story.Status == expected)
            .ExecuteUpdateAsync(update => update
                .SetProperty(story => story.Status, next)
                .SetProperty(story => story.HandoffNotes, story => handoffNotes ?? story.HandoffNotes)
                .SetProperty(story => story.BranchName, story => branchName ?? story.BranchName)
                .SetProperty(story => story.RevisionCount, story => story.RevisionCount + revisionIncrement)
                .SetProperty(story => story.UpdatedAt, updatedAt), cancellationToken);
        return affected == 1;
    }
}
