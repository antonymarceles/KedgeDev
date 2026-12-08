---
description: Build an approved feature plan end to end — data layer, backend, frontend (test-first), parallel reviews, quality gate, regression registration, handoff
argument-hint: <path to plan.md, e.g. docs/features/<slug>/plan.md or docs/features/<group>/<slug>/plan.md> [--no-regression] [--queued]
---

Arguments: $ARGUMENTS — the plan path, optionally followed by `--no-regression` and/or `--queued` (set by `parallel.sh queue`; see "Queued mode").

Build the feature described in the plan. `<slug>` below means the plan's folder name, and `<plan dir>` the folder containing plan.md (which may be inside a group folder). Follow the stage order, except where this file says differently (skipped stages, Stages 2 and 3 in parallel, Stage 0 in queued mode).

## How to stop: ASK or HALT
This file uses two actions. Each gate below names the action it uses.
- **ASK:** use the `AskUserQuestion` tool (not a question in plain text), with your recommendation as the first option. Include a "Halt the build" option. Keep the session open and wait for the answer, then continue. In tracked builds, the hooks notify the user at once.
- **HALT:** append `QUEUE: stopped — <one-line reason>` to progress.md (only when a `.kedge-queue` file is at the worktree root), commit progress.md, explain what is wrong and what the user must do, and end the build. If the user chose "Halt the build" in an ASK, do a HALT.

## Ground rules
- Read .claude/workflow/stack.md first. It defines this project's tenant boundary, the exact commands for each stage, the reviewers to use, and the commands you must never run. Where this file says "the stack's ...", use what stack.md specifies.
- Read the plan. If it does not contain "Status: approved": HALT and tell me to approve it.
- **Open questions gate (ASK):** if the plan has a "## Open questions" section that isn't "None", ask me each question. Record each answer as a dated line in the plan's `## Decisions` section (create it above `## Open questions` if it is missing), set Open questions to "None", commit the plan, and continue. Never put decisions in the Open questions section. Older plans with a combined "Risks and open questions" section aren't gated.
- **Review depth:** read the plan's `Review depth:` line. `full` (or a missing line): run every reviewer pair below. `light`: skip the reviewer pairs in Stages 1–3 and keep Stage 5's final review. If a `light` plan turns out to touch anything listed for `full` in /feature-plan (data layer, auth, roles, RLS, tenant isolation, billing, AI spend, personal data), switch to `full`, say so in one line and record it in progress.md.
- **Test scope (speed):**
  - Run tests directly (not through an agent), with a short reporter, and keep the output short: `<command> 2>&1 | tail -n 60`. Read the full log only when the tail does not show the error.
  - During Stages 1–3 and while fixing review findings, run only the tests that cover what you changed: the new or changed test files, and the tests for changed modules (stack.md "Run specific tests"; Vitest: `npx vitest related <changed files> --run`; pgTAP: `supabase test db <changed test files>`).
  - Write all the tests for a stage (or for one sub-agent's unit) first. Run them one time to confirm they fail for the right reason. Then implement, and run them again. Do not run a red-green cycle for each component.
  - Run the full suites, type check, lint and build once, in Stage 4.
- **Timings:** at the start of each stage, append `<stage> | started | <time>` to progress.md. At the end, append `<stage> | <status> | <start> → <finish>`. Get times with `date '+%Y-%m-%dT%H:%M:%S'`. Read the start time back from progress.md (do not keep it in memory: context compaction can lose it). `parallel.sh timings <slug>` reads the finish lines; the coordinator shows the last line, so it shows the current stage.
- **Design review gate (ASK):** if the plan's "## Design review" section says `Status: required` (not done), ask me whether to build without the review. Recommend halting, so I can run `/egm:egm-review <plan path>`, `/egm:egm-resolve`, then `/review-save <plan path>`. Continue if it says `done`, `not needed` or `skipped`, or if I accept building without the review (then record `skipped (accepted at build)` in the plan).
- **Branch (automatic):** the base branch is `main` (or `master` if there is no `main`; Project notes in stack.md may name another).
  - If you're on a branch other than the base (including a worktree's `feat/<slug>`), build there.
  - If you're on the base branch:
    1. If there are uncommitted changes **only under docs/features/** (new or edited plans), commit them to the base branch as `docs(plans): add <group or slug> plans`, so every plan is available to later branches and parallel worktrees. If there are uncommitted changes anywhere else: ASK what to do with them.
    2. If `feat/<slug>` already exists, switch to it (resuming); otherwise create it from the base branch: `git checkout -b feat/<slug>`.
    3. Tell me in one line which branch you're building on, then continue without waiting.
- **Diff base:** if the worktree root has a `.kedge-queue` file, its `BASE_SHA=` line is the commit this branch started from (for a queued build: the tip of the previous plan's branch). Otherwise use `git merge-base <base branch> HEAD`. Use `git diff <diff base>...HEAD` wherever this file says "the branch diff", so a review covers only this feature.
- Local only. Never deploy, never `git push`, never touch remote environments or production data, and never run anything stack.md lists as forbidden. In tracked worktrees, a guard hook blocks these commands. If the guard blocks a command, do not try another form of it.
- **Stay inside the plan (ASK).** If something requires changing the plan (new table, new scope, a different approach), ask me. Don't improve code the plan doesn't mention.
- **Fix limit (HALT).** If a stage's tests or checks still fail after 3 fix attempts, HALT and report what's failing and why.
- **Commits:** at the end of each stage, append the finish line to <plan dir>/progress.md, then commit the stage's code and progress.md together as `feat(<slug>): <stage>`. The progress line has no commit hash, so nothing stays uncommitted after a stage. Stage 7 commits too.
- **Resume:** if I run this command again, first read `git status`, then progress.md. Continue from the first stage without a finish line. If there is uncommitted work (for example, a stop during parallel Stages 2 and 3), continue from that work; do not discard it or start the stage again.
- Skip any stage whose plan section says "None", and record it as skipped.
- **Worktrees:** this command may run in a git worktree created by `.claude/workflow/parallel.sh` (branch `feat/<slug>`), alongside other builds. Work only inside the current worktree.
- **Migrations:** an "existing" migration is a migration that is on the base branch (in the diff base). Never edit one; add a new migration. Until the Stage 1 commit, edit the migration this build created (Stage 1 review fixes included); do not add one migration for each finding. After the Stage 1 commit, add a new migration for a schema fix, and put all fixes of one review round into that one migration.
- **Local database lock:** run each command that uses the local database through the lock script, from the worktree root:
  `bash .claude/workflow/dblock.sh run <slug> -- <command>`
  - This includes resets, `supabase migration up`, data-layer tests, type generation from the local database, and each test run that connects to local Supabase (backend, integration and end-to-end tests).
  - The script waits for the lock, runs the command, and releases the lock, also when the command fails. When the owner of the lock is not running any more, the script takes the lock at once. Never acquire or delete the lock in other ways.
  - If it exits with status 75 (the lock was busy for 20 minutes), run `bash .claude/workflow/dblock.sh status` and ASK what to do.
  - **Own database:** if the worktree root has a `.kedge-own-db` file (`parallel.sh start --own-db`), this build has its own local Supabase stack, and the lock script uses a lock for this worktree only. Run every database command from this worktree. Before each commit, run `bash .claude/workflow/own-db.sh sync-config . <slug>`: it stages your real `supabase/config.toml` changes with the base branch's ports (the shifted file stays hidden from git).
- **Long commands:** the Bash tool stops a command after its time limit, and a stopped command must run again. Run the full suites, the build, and any command that can take more than 2 minutes as a background job (Bash `run_in_background`), with output to a log file in `.kedge-logs/` (git-excluded). Check the log until the job ends. Run independent jobs at the same time.
- **Parallel reviews:** wherever a stage lists two reviewer agents (and the review depth runs them), start both as background agents in the same turn. Continue with work that does not depend on their findings (for example, the next stage's tests). Collect their results before the fix step. Reviewers only read code, so they never conflict.
- **Reviewer brief:** give each reviewer exactly: the diff command (`git diff <diff base>...HEAD -- <files>`), the plan path, the list of files to review, what to check, and an output limit (at most 15 findings, Critical and High first, each with file:line and a one-line fix; no summary of the code). Tell it not to explore files outside the list unless a finding needs it. Keep a short list of the findings you fixed in each stage, in progress.md notes or in memory, for Stage 5.

## Speed: parallel work inside the build
Do independent work at the same time. Every sub-agent below gets the plan path and an explicit list of files it owns; two sub-agents never edit the same file, and none of them commits (you commit after merging their results). If a sub-agent needs a change outside its files, it reports back instead of making it.
- **Size limit.** A sub-agent start costs time, and each one reads the plan and stack.md again. Give a unit to a sub-agent only when it has more than about 5 files. Do smaller units yourself in this session.
- **Backend and frontend together.** If the plan has both Backend changes and Frontend changes, and both are above the size limit: finish Stage 2 step 1 (the shared validation schemas and contract) and commit it. Then run Stage 2 (steps 2–3) and Stage 3 (steps 1–2) as two parallel sub-agents: one owns the backend files (e.g. `supabase/functions/`), the other the frontend files (e.g. `src/`). The contract files are frozen while they run. Then integrate, run the affected tests across both, and run Stage 2's and Stage 3's reviewer pairs together in one turn (when the review depth runs them). Record Stage 2 and Stage 3 as separate progress lines with their own times.
- **Split large stages.** When a stage covers three or more independent units with disjoint files, and each unit is above the size limit, give each unit to its own sub-agent (at most four at once), then merge, test and review them together.
- **Paperwork on the fast model.** Use the `kedge-scribe` agent (fast model) only to draft Stage 6's regression rows and Stage 7's handoff. Start it when Stage 5's reviewers start, in the same turn, with the plan path, progress.md, the diff base and the files to write. After the reviews are fixed and the affected checks pass, correct and finish its drafts. It never writes code, migrations or tests.

## Queued mode (`--queued`)
`parallel.sh queue` runs this command with `--queued`, one plan after another in a single window. Each queued plan's branch is stacked on the previous plan's branch, so earlier queued plans' migrations and code are already in your branch. The diff base (`BASE_SHA` in `.kedge-queue`) is the previous plan's branch tip. In this mode, in addition to everything else in this file:
- **Stage 0 — Recheck (before Stage 1, every queued build).** The plan was written before the earlier queued plans existed in code. Check it against the current branch:
  1. Every "Depends on" item is present in this branch's history (merged earlier, or built by an earlier queued plan).
  2. Files, functions, tables, policies and line references the plan names still exist and still match what it says (re-grep; read the current definitions).
  3. Any new migration's timestamp is later than the newest migration in this branch.
  4. Nothing an earlier queued plan changed contradicts this plan's steps or acceptance criteria.
  If only mechanical details drifted (moved line numbers, renamed helper with the same behaviour, a later timestamp), update the plan's text with a dated "Queued recheck" note, append `Stage 0 recheck | done | <start> → <finish>` to progress.md, and commit both as `docs(<slug>): queued recheck`. If anything material no longer fits (a dependency is missing, a table or policy differs in a way that changes the design, an acceptance criterion conflicts): HALT with the reason `recheck: <one-line reason>`.
- **ASK keeps the queue waiting; HALT stops it.** An ASK sends a notification and the session waits for the answer. Ask only when a decision is necessary; don't ask for confirmations you don't need. After a HALT, the queue runner closes the session about 20 seconds later and stops the queue.
- **Ending the build.** In Stage 7, append the line `QUEUE: done` (at the start of the line, not as a list item) to progress.md, and commit it with handoff.md and the Stage 7 progress line as `feat(<slug>): handoff (queued)`. The queue runner then closes this session and starts the next plan, so don't wait for a reply.
- **Resuming.** The user fixes the cause of a HALT and resumes the queue. The runner reruns this command and removes the old `QUEUE: stopped` line; continue from progress.md and `git status` (see Resume).
- **Tracked parallel builds** (a `.kedge-queue` file at the worktree root, written by `parallel.sh start`, without `--queued`): use the same `QUEUE: done` and HALT lines, so the coordinator shows the build as done or stopped. Stage 0 runs only in queued mode. If you continue after a HALT, remove the `QUEUE: stopped` line first.

## Stage 1 — Data layer
1. Write a new migration using the stack's migration tool, with access policies for every operation in the same migration.
2. Write the stack's data-layer tests proving tenant isolation (if multi-tenant): users of tenant A cannot select, insert, update or delete tenant B's rows; each role can do only what the plan says.
3. Apply the migration locally with the stack's "apply new migrations" command (Supabase: `supabase migration up`), through the lock script. Run the data-layer tests for what changed. Fix until green. Use a full reset only when you edit this build's migration after it was applied, or when `migration up` cannot apply it.
4. Regenerate types if stack.md says to (through the lock script). Fix type errors.
5. (Review depth `full`) In parallel: database-reviewer and security-reviewer on the new migration and tests (see Reviewer brief). Fix all Critical and High findings, re-run the affected tests.

## Stage 2 — Backend
1. Implement the plan's API contract as shared validation schemas first.
2. Write the stack's backend tests first for: invalid input rejected, missing/invalid auth, wrong-tenant access, and (for AI calls) malformed model output. Run them once and confirm they fail for the right reason.
3. Implement until green. AI calls need per-tenant rate/cost limits, idempotent retries, and validation of model output before any write.
4. (Review depth `full`) In parallel: security-reviewer and the stack's backend language reviewer on the changed code. Fix Critical and High findings.

## Stage 3 — Frontend (test-first)
1. Write the stack's frontend tests for the components, hooks and logic modules in the plan (or in this unit). Run them once and confirm they fail for the right reason. Then implement until green (follow the tdd-workflow skill).
2. Consume backend responses through the shared schemas from Stage 2. Data-fetching keys include the tenant ID (if multi-tenant); mutations invalidate what they affect; every data-loading view has loading and error states.
3. (Review depth `full`) In parallel: the stack's frontend reviewers on the changed files. Fix Critical and High findings.

## Stage 4 — Quality gate
Run the stack's test suites, type check and lint at the same time, as background jobs with log files (see Long commands). Then run the production build once they pass. Fix until everything passes.

## Stage 5 — Final review
In parallel: code-reviewer and silent-failure-hunter on the branch diff (`git diff <diff base>...HEAD`), with the plan as context (see Reviewer brief). Give them the list of findings already fixed in Stages 1–3, and tell them not to report those again. Check every acceptance criterion is implemented and tested. Fix Critical and High findings.
Then re-run checks by area, not the full gate:
- Run the database suites only if the fixes changed files under `supabase/` (migrations, tests, functions) or another data-layer folder.
- Run the frontend suites, type check, lint and production build only if the fixes changed frontend code (for example `src/`).
- Run the backend suites only if the fixes changed backend code.
- If the fixes changed only tests, run only the changed tests.

## Stage 6 — Register regression tests (do not run them)
If the arguments include `--no-regression`, skip this stage and record it in progress.md as `skipped (--no-regression)`.

Add this feature's lasting tests to the regression suite in docs/regression/regression-suite.md. If the file doesn't exist, create it from the template at the end of this command.
1. Register tests that protect behavior worth keeping: each acceptance criterion, tenant isolation, auth/role checks, security fixes, bug fixes, and backend contract validation. Don't register tests of implementation details, snapshots, or trivial rendering.
2. For each one, add a row to the right runner table: next free ID (R-001, R-002, …; parallel builds may pick the same IDs — /feature-merge renumbers them), area, test file path and test name, what it protects (feature slug + acceptance criterion or finding ID), and today's date. One row per test file is fine when every test in it qualifies; list test names when only some do.
3. Add the handoff's manual checks that should be repeated before future releases (tenant isolation, roles, real-time) to the Manual cases table with steps and expected result.
4. Update rows instead of duplicating them if this feature changed or moved a test already in the suite; mark removed tests' rows as `retired` with the date.
5. Don't run the suite. Commit with the progress line as `test(<slug>): register regression tests`.

## Stage 7 — Handoff (then stop)
Write <plan dir>/handoff.md containing:
- **Manual test checklist**, specific to this feature: if multi-tenant, two users from different tenants (separate browsers) confirming neither sees the other's data, including after switching tenant; each affected role; real-time or collaborative features with two participants; error paths (offline, slow network, AI failure).
- **Acceptance criteria → tests** mapping, with the regression IDs registered in Stage 6 (or a note that registration was skipped with --no-regression).
- **Review findings** left unfixed (Medium/Low) with file:line.
- **PR description** ready to paste: summary, migrations, new secrets, deploy order (from stack.md), backward compatibility, and rollback plan.

Append the Stage 7 progress line (and `QUEUE: done` in queued or tracked builds), then commit handoff.md and progress.md together as `feat(<slug>): handoff` (`feat(<slug>): handoff (queued)` in queued mode). Reply with the handoff path and a short status. Do not deploy, push, or open the PR.

## Regression suite template (Stage 6, only when creating the file)
```
# Regression suite
Registered by /feature-build. Run with /regression-run. Runner commands come from .claude/workflow/stack.md ("Run specific tests").

## <Runner name, e.g. Vitest>
| ID | Area | Test file :: test name | Protects | Added | Status |
|---|---|---|---|---|---|

(one section per runner used in this project: e.g. Vitest, pgTAP, Deno, pytest)

## Manual cases
| ID | Area | Steps | Expected result | Protects | Added | Status |
|---|---|---|---|---|---|---|
```
Status is `active` or `retired (<date>)`.
