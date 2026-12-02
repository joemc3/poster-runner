---
description: Break down PRD/specs into epics and tasks, creating GitHub issues
---

# Epic Breakdown - Automated Task Creation

You are being asked to break down the project requirements into actionable epics and tasks. GitHub Issues is the only tracker.

## Your Task

1. **Read the specifications:**
   - Load and read @docs/PRD.md
   - Load and read @docs/TAD.md
   - Load any relevant spec files from @docs/specs/

2. **Identify epics:**
   - Identify major features or functional areas (3-8 epics typically)
   - Each epic should represent a significant deliverable
   - Examples: "User Authentication", "Data Management", "Reporting Dashboard"

3. **Break down each epic into tasks:**
   - For each epic, identify 3-10 concrete tasks
   - Tasks should be specific, actionable work items
   - Consider dependencies (e.g., "DB schema" must come before "API endpoints")
   - Include both backend and frontend work where applicable

4. **Make sure the labels exist:**
   ```bash
   gh label list
   # Create any missing priority label, for example:
   gh label create P1 --description "High priority" --color B60205
   ```
   Priority labels are `P0` (critical) to `P4` (backlog).

5. **Create GitHub issues:**
   - For each epic, create a GitHub issue with label `epic`
   - For each task, create a GitHub issue with labels `task`, a priority label (`P0`-`P4`), and appropriate domain labels
   - Include in each task issue body:
     - Clear title: "Task: [specific action]"
     - Description of deliverables
     - Reference to parent epic: `Part of #N (Epic: Name)`
     - Dependencies: one `Blocked by #M` line per dependency, if any
   ```bash
   gh issue create --title "Task: [specific action]" --label "task,P1" --body "[deliverables]

   Part of #N (Epic: Name)
   Blocked by #M"
   ```
   - Create tasks in dependency order so the `Blocked by` numbers exist when you write them
   - Ensure no circular dependencies

6. **Link tasks from the epic:**
   - Edit each epic's body to list its tasks as a checklist (`- [ ] #2`, `- [ ] #3`, ...)
   ```bash
   gh issue edit <epic-number> --body "[epic description]

   ## Tasks
   - [ ] #2 Design authentication database schema
   - [ ] #3 Implement user signup API endpoint"
   ```

7. **Present the breakdown:**
   - Show a hierarchical view of epics and their tasks
   - Include GitHub issue numbers and priority labels
   - Highlight which tasks are ready to start (no open blockers)
   - Ask user for approval or adjustments

No git commit is needed: everything lives in GitHub Issues.

## Example Output Format

```
Project Breakdown Complete!

Epic #1: User Authentication System
  |- #2: Task: Design authentication database schema [P1, Ready]
  |- #3: Task: Implement user signup API endpoint [P1, Blocked by #2]
  |- #4: Task: Implement user login API endpoint [P1, Blocked by #2]
  |- #5: Task: Implement password reset flow [P2, Blocked by #2, #4]
  `- #6: Task: Create authentication UI components [P2, Blocked by #3, #4, #5]

Epic #7: [Next Epic Name]
  `- ...

Ready to start:
- Issue #2: Design authentication database schema (no blockers)

Total: 3 epics, 15 tasks
GitHub: https://github.com/[owner]/[repo]/issues
```

## Important Notes

- ALWAYS create GitHub issues for BOTH epics and tasks (not just epics)
- ALWAYS record dependencies as `Blocked by #N` lines in the task body
- Task issues should reference their parent epic: `Part of #N`
- Include all necessary labels for filtering (epic, task, P0-P4, domain labels)
- Priority: P0 (critical) to P4 (backlog)
- Ask user before proceeding if the breakdown seems unclear

Now proceed with breaking down the project based on the PRD, TAD, and specs!
