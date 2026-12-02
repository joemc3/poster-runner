---
description: Quick project status summary (concise version of dashboard)
---

# Quick Project Status

Display a concise project status overview - faster than full dashboard. GitHub Issues is the only tracker.

## Your Task

1. **Gather essential data:**

   ```bash
   # Get task counts by status
   gh issue list --label task --state open --limit 500 --json number --jq length
   gh issue list --label task --state closed --limit 500 --json number --jq length

   # In progress: open tasks with an assignee or the in-progress label
   gh issue list --state open --label task --json number,title,assignees,labels \
     --jq '.[] | select((.assignees | length > 0) or ([.labels[].name] | index("in-progress")))'

   # Ready: open, unassigned tasks (drop ones with an open "Blocked by #N"), sorted by P0-P4 label
   gh issue list --state open --label task --search "no:assignee" --json number,title,labels,body

   # Blocked: "blocked" label, or a "Blocked by #N" line whose #N is still open
   gh issue list --state open --label blocked --json number,title
   gh issue list --state open --search "\"Blocked by\" in:body" --json number,title,body

   # Open PRs
   gh pr list --json number,title

   # Get current branch (if in worktree)
   git branch --show-current
   ```

2. **Calculate key metrics:**
   - Overall completion percentage
   - Tasks in progress count
   - Tasks ready to start count (show top 3 by priority label)
   - Tasks blocked count

3. **Display concise status.**

## Example Output Format

```
======================================
        PROJECT STATUS
======================================

Progress: 40% (6/15 tasks complete)

In Progress: 2
  #3: Implement user signup API
  #12: Implement data export

Ready: 3
  #4: Implement user login API (P1)
  #13: Add data import (P2)
  #18: Add error logging (P3)

Blocked: 4 tasks

Open PRs: 1

======================================

Next: Work on #4 (high priority, unblocks 2 tasks)

For detailed view: /pm-dashboard
```

## Current Context (if in worktree)

If the agent is currently in a worktree working on an issue, show additional context:

```
Currently Working On
  Issue: #3 - Implement user signup API
  Branch: feature/issue-3-signup-api
  Status: In progress (2 hours)
  Last sync: 1 hour ago (latest progress comment on the issue)

  Consider running: /pm-issue-sync 3
```

## When to Use This vs Dashboard

**Use /pm-status when:**
- Quick check-in at session start
- Want to know what to work on next
- Checking if anything is blocked
- Fast status update

**Use /pm-dashboard when:**
- Need full epic breakdown
- Planning next sprint
- Reviewing entire project
- Presenting to stakeholders
- Need detailed dependency view

## Next Action Suggestions

Based on current state, suggest ONE specific next action:

**Examples:**
- "Next: Complete #3 (signup API) - 80% done, blocks 3 tasks"
- "Next: Start #4 (login API) - high priority, ready to work"
- "Next: Review PR #20 - data management epic almost complete"
- "Next: Unblock #5 - resolve dependency on #4"
- "Warning: #3 in progress for 24 hours with no update - check status"

## Abbreviated Format (optional)

If user wants even more concise, provide one-liner:

```
Status: 40% | In Progress: 2 | Ready: 3 | Blocked: 4 | Next: #4
```

Now display the quick project status!
