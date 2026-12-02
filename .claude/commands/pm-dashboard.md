---
description: Display comprehensive project dashboard (epics, tasks, progress, status)
---

# Project Dashboard

Display a comprehensive overview of the entire project status. GitHub Issues is the only tracker.

## Conventions

- **Priority:** labels `P0` (critical) to `P4` (backlog). Unlabeled tasks count as P2.
- **In progress:** an open issue that has an assignee or the `in-progress` label.
- **Blocked:** an open issue whose body has a `Blocked by #N` line where #N is still open, or that carries the `blocked` label.
- **Ready:** an open `task` issue, not assigned, not blocked. Order by priority label.

## Your Task

1. **Gather all project data:**

   ```bash
   # All epics and tasks, with what is needed to compute status
   gh issue list --label epic --state all --limit 200 --json number,title,state,labels,body
   gh issue list --label task --state all --limit 500 --json number,title,state,labels,assignees,body,updatedAt

   # In-progress work (open tasks with an assignee, plus anything labeled in-progress)
   gh issue list --state open --label task --json number,title,assignees,updatedAt \
     --jq '.[] | select(.assignees | length > 0)'
   gh issue list --state open --label in-progress --json number,title,assignees,updatedAt

   # Ready candidates (unassigned open tasks); drop the blocked ones afterwards
   gh issue list --state open --label task --search "no:assignee" --json number,title,labels,body

   # Open PRs
   gh pr list --json number,title,author,headRefName,body
   ```

   For each open task, parse `Blocked by #N` lines from the body and check whether each #N is still open (`gh issue view N --json state`). Parse `Part of #N` to group tasks under epics.

2. **Calculate metrics:**
   - Total epics (open vs closed)
   - Total tasks (open vs closed)
   - Completion percentage per epic
   - Overall project completion
   - Tasks ready to start
   - Tasks in progress (and by whom)
   - Tasks blocked
   - Open pull requests

3. **Organize by epic:**
   - Group tasks under their parent epics (from `Part of #N`)
   - Show completion status for each epic
   - Highlight blocked tasks
   - Show task dependencies (from `Blocked by #N`)

4. **Display dashboard.**

## Example Output Format

```
=======================================================
                    PROJECT DASHBOARD
=======================================================

OVERALL PROGRESS
  Total Epics:     3 (2 open, 1 closed)
  Total Tasks:     15 (9 open, 6 closed)
  Completion:      40% (6/15 tasks complete)

CURRENT ACTIVITY
  In Progress:     2 tasks
  Ready to Start:  3 tasks
  Blocked:         4 tasks
  Open PRs:        1

=======================================================

EPIC #1: User Authentication System [OPEN] 20% (1/5)
|- [done]    #2: Design authentication database schema
|            PR #7 merged | Completed 2024-01-15
|- [active]  #3: Implement user signup API endpoint
|            Branch: feature/issue-3 | Assignee: joemc3
|- [ready]   #4: Implement user login API endpoint
|- [blocked] #5: Implement password reset flow (by #4)
`- [blocked] #6: Create authentication UI components (by #3, #4, #5)

EPIC #8: Data Management [OPEN] 60% (3/5)
|- [done]    #9: Design data models
|- [done]    #10: Implement CRUD APIs
|- [done]    #11: Add data validation
|- [active]  #12: Implement data export
`- [ready]   #13: Add data import

EPIC #14: Reporting Dashboard [CLOSED] 100% (5/5)
`- All tasks completed

=======================================================

READY TO START (no blockers, unassigned, by priority)
1. #4: Implement user login API endpoint (P1)
2. #13: Add data import (P2)
3. #18: Add error logging (P3)

IN PROGRESS
1. #3: Implement user signup API endpoint
   Assignee: joemc3 | Branch: feature/issue-3 | updated 2 hours ago
2. #12: Implement data export
   Assignee: joemc3 | Branch: feature/issue-12 | updated 30 mins ago

BLOCKED
1. #5: Implement password reset flow
   Blocked by: #4 (Login API)
2. #6: Create authentication UI components
   Blocked by: #3, #4, #5

OPEN PULL REQUESTS
1. PR #20: feat(data): CRUD APIs [OPEN]
   Closes #10 | 3 files changed | Ready for review

=======================================================

RECOMMENDATIONS

Priority actions:
1. Complete #3 (signup API) - blocks 2 other tasks
2. Start #4 (login API) - blocks 2 other tasks
3. Merge PR #20 to close out data management epic

Bottlenecks:
- Epic #1 (Auth) is critical path - 4 tasks blocked

=======================================================

Quick Links
  GitHub Issues: https://github.com/owner/repo/issues
  Pull Requests: https://github.com/owner/repo/pulls

Last updated: 2024-01-15 14:45
```

## Legend

- `[done]` Completed (closed)
- `[active]` In progress (assigned or `in-progress` label)
- `[ready]` Ready to start
- `[blocked]` Blocked by an open issue

## Additional Features

**If user requests specific epic:**
```bash
/pm-dashboard --epic 1
```
Show detailed view of just that epic with all task details.

**If user requests just stats:**
```bash
/pm-dashboard --summary
```
Show just the top summary section without detailed epic breakdowns.

**If user requests priorities:**
```bash
/pm-dashboard --priorities
```
Show tasks ordered by priority label (P0 to P4) instead of by epic.

## Smart Recommendations

Based on current state, suggest:
- Critical path tasks (blocks most other work)
- Quick wins (high-value, low-effort tasks ready to start)
- Parallel work opportunities (tasks that can be done simultaneously)
- Bottlenecks (epics or tasks blocking significant work)
- Stale work (tasks in progress for >24 hours with no updates)

## Data Sources

- **GitHub Issues**: Epics, tasks, priority labels, assignees, `Part of #N` and `Blocked by #N` lines, progress comments
- **Git**: Branch status, PRs, commits

Now display the project dashboard!
