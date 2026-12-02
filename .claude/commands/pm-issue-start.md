---
description: Start work on a GitHub issue (creates feature branch and worktree)
---

# Start Work on Issue

Begin work on a specific GitHub issue by creating a feature branch and git worktree. GitHub Issues is the only tracker.

## Usage

User provides: Issue number (e.g., `/pm-issue-start 2`)

## Your Task

1. **Fetch and validate the issue:**
   ```bash
   gh issue view <number> --json title,number,state,labels,assignees,body
   ```
   - Verify issue exists
   - Check if it's already closed
   - Get issue title for branch naming
   - Read any `Blocked by #N` lines in the body and check each blocker:
     ```bash
     gh issue view <N> --json number,title,state
     ```
     If a blocker is still open, tell the user and ask whether to proceed.

2. **Create feature branch:**
   ```bash
   # Sanitize issue title for branch name (lowercase, replace spaces with -, remove special chars)
   BRANCH_NAME="feature/issue-<number>-<sanitized-title>"

   git checkout -b "$BRANCH_NAME"
   ```

3. **Create git worktree (optional but recommended):**
   ```bash
   # Create worktree in parent directory
   WORKTREE_PATH="../issue-<number>-<sanitized-name>"

   git worktree add "$WORKTREE_PATH" "$BRANCH_NAME"

   # Change to worktree directory
   cd "$WORKTREE_PATH"
   ```

4. **Mark the issue in progress on GitHub:**
   ```bash
   gh issue edit <number> --add-assignee @me --add-label in-progress
   ```
   (Create the `in-progress` label first if it does not exist: `gh label create in-progress --color FBCA04`.)

5. **Post comment to GitHub issue:**
   ```bash
   gh issue comment <number> --body "**Started Work**

   Agent started working on this issue.
   Branch: \`$BRANCH_NAME\`
   Started: $(date)

   Claude Code"
   ```

6. **Push the branch:**
   ```bash
   git push -u origin "$BRANCH_NAME"
   ```

7. **Display context to user:**
   - Show issue title and number
   - Show GitHub issue body (for context)
   - Show branch name
   - Show worktree path (if created)
   - Show current directory
   - List blockers (`Blocked by #N` in this issue) and what it blocks (open issues whose body says `Blocked by #<number>`):
     ```bash
     gh issue list --state open --search "\"Blocked by #<number>\" in:body" --json number,title
     ```

## Example Output

```
Started work on Issue #2

Issue: Task: Design authentication database schema
GitHub: https://github.com/owner/repo/issues/2

Branch created: feature/issue-2-design-auth-schema
Worktree created: /Users/joemc3/tmp/issue-2-design-auth-schema
Current directory: /Users/joemc3/tmp/issue-2-design-auth-schema

Status: assigned to you, labeled in-progress
Blocked by: None (ready to work)
Blocks: 4 other tasks (#3, #4, #5, #6)

Issue Description:
---
Design and implement database schema for users, sessions, and password resets.

Deliverables:
- User table (id, email, password_hash, created_at, updated_at)
- Session table (id, user_id, token, expires_at)
- Password reset table (id, user_id, token, expires_at)
- Database migration files
- Indexes for performance
---

Ready to work! What would you like to do first?
```

## Error Handling

**If issue doesn't exist:**
```
Error: Issue #<number> not found
Please check the issue number and try again.

Available issues:
[show ready work: open, unassigned task issues, ordered by priority label]
```
```bash
gh issue list --state open --label task --search "no:assignee" --json number,title,labels,body
```
Drop the ones with an open `Blocked by #N`, then sort by `P0`-`P4` (unlabeled counts as P2).

**If issue is already closed:**
```
Issue #<number> is already closed
Do you want to:
1. Reopen this issue
2. Work on a different issue

Available issues:
[show ready work]
```

**If already in worktree:**
```
You're already in a worktree for issue #<current>
Do you want to:
1. Finish current work first (recommended)
2. Switch to issue #<new> (will leave current work in progress)
3. Work on both in parallel (advanced - creates second worktree)
```

**If the issue is assigned to someone else:**
```
Issue #<number> is already assigned to <user>
Do you want to:
1. Work on it anyway (add yourself as assignee)
2. Work on a different issue
```

## Branch Naming Convention

`feature/issue-<number>-<sanitized-title>`

Examples:
- `feature/issue-2-design-auth-schema`
- `feature/issue-7-implement-signup-api`
- `feature/issue-15-add-password-validation`

## Worktree Benefits

- No branch switching needed
- Multiple agents can work in parallel on different issues
- Each issue has isolated workspace
- Can switch between issues by changing directories
- Prevents merge conflicts from accidental work on wrong branch

## After Starting

You should now:
1. Review the issue description and deliverables
2. Check any linked specs or documentation
3. Ask user what specific part to start with
4. Begin implementation
5. Periodically run `/pm-issue-sync <number>` to update GitHub

Now start work on the issue!
