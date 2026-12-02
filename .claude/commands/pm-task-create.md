---
description: Create a new task issue (discovered during development)
---

# Create New Task

Create a new task that was discovered during development work. GitHub Issues is the only tracker.

## Usage

The user will provide:
- Task description/title
- Optional: Parent epic number
- Optional: Priority (0-4)
- Optional: Current issue being worked on (for dependency linking)

## Your Task

1. **Parse the user's request:**
   - Extract task title/description
   - Determine parent epic (if provided)
   - Determine priority (default: P2)
   - Determine type (task, bug, enhancement)
   - Determine relevant labels (backend, frontend, database, etc.)

2. **Create GitHub issue:**
   ```bash
   gh issue create \
     --label "task,P[0-4],[other-labels]" \
     --title "Task: [description]" \
     --body "Brief description of the task.

   Part of #[epic-number] (Epic: [name])
   Discovered during: #[current-issue] (if applicable)
   Blocked by #[N] (one line per dependency, if any)
   **Type:** [task/bug/enhancement]

   **Deliverables:**
   - [What needs to be done]
   - [Expected outcomes]

   **Context:**
   [Why this task is needed, what problem it solves]"
   ```
   Create the priority label first if it does not exist (`gh label create P2 --color FBCA04`).

3. **Link dependencies (if applicable):**
   - **If the new task blocks current work:** add a `Blocked by #[new-number]` line to the current issue's body and label it `blocked`:
     ```bash
     BODY=$(mktemp)
     gh issue view [current-issue] --json body --jq .body > "$BODY"
     printf '\nBlocked by #[new-number]\n' >> "$BODY"
     gh issue edit [current-issue] --body-file "$BODY" --add-label blocked
     ```
   - **If discovered during current work:** the `Discovered during: #[current-issue]` line in the new issue is the link. Also comment on the current issue:
     ```bash
     gh issue comment [current-issue] --body "Discovered new task: #[new-number] [description]"
     ```
   - **If it belongs to an epic:** add `- [ ] #[new-number]` to the epic's task checklist with `gh issue edit [epic-number] --body-file ...`.

4. **Report back:**
   - Show the created issue number
   - Show the GitHub URL
   - Indicate if it blocks current work
   - Suggest next action (continue current work, or switch to new task if blocker)

No git commit is needed: everything lives in GitHub Issues.

## Example Usage

**User:** "Create a task to add input validation to the signup form, priority 1, part of epic #1"

**You create:**
- GitHub Issue #7: "Task: Add input validation to signup form"
- Link to epic #1
- Priority label P1
- Labels: task, P1, frontend, validation

**Output:**
```
Created new task:
  GitHub: #7 - Task: Add input validation to signup form
  Epic: #1 (User Authentication System)
  Priority: P1
  Labels: task, P1, frontend, validation

  URL: https://github.com/[owner]/[repo]/issues/7

This task is now tracked and ready to be worked on.
```

## Task Types

- **task**: New feature or functionality
- **bug**: Something broken that needs fixing
- **enhancement**: Improvement to existing feature

## Priority Levels

- **P0**: Critical blocker, drop everything
- **P1**: High priority, core functionality
- **P2**: Normal priority (default)
- **P3**: Low priority, nice to have
- **P4**: Backlog, future consideration

## Dependency Scenarios

1. **Discovered during current work** (not blocking):
   - Create task with a `Discovered during: #N` line
   - Comment on the current issue
   - Continue current work
   - New task available for later

2. **Blocker for current work**:
   - Create task
   - Add `Blocked by #[new]` to the current issue and label it `blocked`
   - Ask user if they want to:
     a) Switch to new task first (unblock current)
     b) Mark current task as blocked, work on something else
     c) Continue anyway (if workaround possible)

3. **Related to epic but independent**:
   - Create task
   - Reference parent epic with `Part of #N`
   - No `Blocked by` lines
   - Shows up in ready work (open, unassigned, by priority)

Now create the task based on the user's request!
