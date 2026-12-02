You are helping migrate an existing project to the CCPM workflow, with GitHub Issues as the only tracker. Guide the user through this interactively.

## Your Task

Follow this step-by-step migration process:

### Step 1: Understand Current State

Ask the user these questions (ask all at once):

1. **Do you have existing GitHub issues?** (yes/no)
2. **Do you have work tracked in docs** (CLAUDE.md, README, TODO files, etc.)? (yes/no)
3. **Do you have docs/PRD.md and docs/TAD.md?** (yes/no)
4. **Do you have any work in progress** (uncommitted changes, open PRs)? (yes/no)

Wait for their answers before proceeding.

---

### Step 2: Assess and Plan

Based on their answers, determine the migration scenario:
- **GitHub issues only:** Scenario 1
- **Docs only:** Scenario 2
- **Mixed:** Scenario 3
- **Nothing formal:** Scenario 4

Tell the user which scenario they're in and explain the migration plan:
1. What you'll scan/import
2. What you'll create
3. What you'll update
4. What they need to review/approve

Ask: **"Does this plan sound good? Ready to proceed?"**

---

### Step 3: Execute Migration

Based on the scenario, execute these steps:

#### For all scenarios:
1. **Check GitHub CLI access:**
   ```bash
   gh auth status
   gh repo view --json nameWithOwner
   ```
   If not authenticated, ask the user to run `gh auth login` first.

2. **Create the workflow labels if missing:**
   ```bash
   gh label list
   gh label create epic --description "Epic - large feature or phase" --color 8B5CF6
   gh label create task --description "Task - specific work item" --color 3B82F6
   gh label create P0 --color B60205
   gh label create P1 --color D93F0B
   gh label create P2 --color FBCA04
   gh label create P3 --color 0E8A16
   gh label create P4 --color C5DEF5
   gh label create in-progress --color FBCA04
   gh label create blocked --color 000000
   ```
   Skip any that already exist.

#### If they have GitHub issues:
1. **List all open issues:**
   ```bash
   gh issue list --limit 100
   ```

2. **Classify issues:** Review the list and propose which are epics vs tasks, and a priority for each. Ask user for confirmation.

3. **Label issues:**
   ```bash
   gh issue edit <number> --add-label "epic"
   gh issue edit <number> --add-label "task,P2"
   ```

4. **Set up relationships:** Ask user about relationships between issues, then edit the task bodies:
   - Parent epic: a `Part of #N (Epic: Name)` line in the task body
   - Dependencies: one `Blocked by #N` line per blocker in the task body
   - Epic checklist: `- [ ] #N` lines in the epic body
   ```bash
   gh issue edit <number> --body-file <edited-body-file>
   ```

#### If they have work in docs only:
1. **Scan documentation:**
   ```bash
   # Read these files to find TODOs and tasks
   cat CLAUDE.md README.md
   ```
   Also read any files in docs/ directory

2. **Extract and categorize:** Show user the tasks/TODOs you found, grouped as potential epics and tasks

3. **Get approval:** Show proposed GitHub issues to create. Ask: **"Should I create these issues?"**

4. **Create GitHub issues:**
   ```bash
   gh issue create --title "Epic: <name>" --label "epic" --body "<description>"
   gh issue create --title "Task: <name>" --label "task,P2" --body "<description>

   Part of #<epic-number>
   Blocked by #<N>"
   ```

5. **Clean up docs:** Remove task lists from CLAUDE.md/README, replace with note: "See GitHub issues for current work"

#### If they have mixed tracking:
1. Do both scans (GitHub issues + docs)
2. Show reconciliation: identify duplicates, conflicts, stale items
3. Ask user to clarify what's current
4. Consolidate everything into GitHub Issues

#### If they have nothing formal:
1. **Interview user:** Ask about:
   - What does the project do?
   - What features exist vs planned?
   - Known bugs or tech debt?
   - Technology stack?
   - Deployment/architecture?

2. **Create basic PRD:**
   Write a minimal docs/PRD.md based on their answers

3. **Create basic TAD:**
   Write a minimal docs/TAD.md based on their answers

4. **Break down into epics and tasks:**
   Based on PRD/TAD, propose epics and tasks. Get approval.

5. **Create issues:**
   Same as above scenarios (or run `/pm-epic-breakdown`)

---

### Step 4: Handle Work in Progress

If they have uncommitted changes or open PRs:

**For uncommitted changes:**
1. Show `git status`
2. Offer options:
   - Commit as WIP now
   - Stash during migration
   - Complete work first
3. Execute their choice

**For open PRs:**
1. List them: `gh pr list`
2. Ensure each has a GitHub issue, and that the PR body says `Closes #N`
3. Mark those issues in progress:
   ```bash
   gh issue edit <number> --add-assignee <pr-author> --add-label in-progress
   ```

---

### Step 5: Verify

1. **Show results:**
   ```bash
   gh issue list --label epic
   gh issue list --label task
   # Ready work: open, unassigned tasks, by priority label
   gh issue list --state open --label task --search "no:assignee" --json number,title,labels
   ```

2. **Commit any docs created or changed:**
   ```bash
   git add docs/
   git commit -m "chore: migrate to CCPM workflow

   - Created/imported GitHub issues
   - Set up project documentation
   - Established epic and task structure"
   ```

3. **Show user the mapping:** Display table of:
   - Epic -> Child Tasks (issue numbers)
   - Dependencies (`Blocked by` lines)
   - Current priorities

---

### Step 6: Update Project Files

1. **Update CLAUDE.md:**
   - Fill in placeholders (platform, stack, etc.) based on what you learned
   - Update specs list with actual files
   - Customize guidelines section
   - Ask user for any missing info

2. **Update README.md:**
   - Ensure it mentions the workflow
   - Update project description if needed

3. **Commit updates:**
   ```bash
   git add CLAUDE.md README.md
   git commit -m "docs: customize workflow for project"
   ```

---

### Step 7: Test and Finish

1. **Test the workflow:**
   ```bash
   # Session start protocol
   git pull --rebase
   /pm-status
   ```

2. **Show dashboard:**
   ```bash
   /pm-dashboard
   ```

3. **Provide next steps:**
   - "Migration complete."
   - Show available work
   - Suggest starting with highest priority task
   - Remind about session start/end protocols

4. **Push everything:**
   ```bash
   git push
   ```

---

## Important Guidelines

- **Ask before executing destructive actions** (creating many issues, labeling, closing issues)
- **Show what you'll do before doing it** when working with GitHub issues
- **If user is unsure about something,** describe the options and ask
- **If `gh` commands fail,** check `gh auth status` and that the repo has a GitHub remote
- **Keep commits logical:** separate migration structure from documentation updates
- **Validate at each step:** Don't proceed if something fails

---

## Remember

Migration is about **enabling the workflow**, not perfection. If user wants to keep things minimal (fewer docs, simpler tracking), that's fine. The core requirement is:
1. Work has GitHub issues, labeled `epic` or `task` with a priority
2. Dependencies are recorded as `Blocked by #N` lines
3. Session protocols can function

Everything else can evolve over time.
