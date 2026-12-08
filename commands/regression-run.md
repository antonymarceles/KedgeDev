---
description: Run the regression suite in docs/regression/regression-suite.md and write a results report (no fixes)
argument-hint: [optional filter: area, feature slug, runner, or IDs like R-004,R-010; empty = all active tests]
---

Run the regression suite. Do not modify source code, tests, or the suite file in this command; the only file you write is the results report.

Filter: $ARGUMENTS (if empty, every row with status `active`).

1. **Load.** Read docs/regression/regression-suite.md and .claude/workflow/stack.md (its "Run specific tests" commands and Project notes). If the suite file doesn't exist, stop and tell me no tests have been registered yet. Apply the filter by area, feature slug, runner name, or IDs.

2. **Check the suite.** For each selected row, confirm the test file exists and, where a test name is given, that the test still exists. Mark missing ones as `stale` in the report and don't try to run them.

3. **Preflight.** Make sure each runner can work locally (e.g. for pgTAP, `supabase status` shows local Supabase running). If a runner's prerequisite is missing, skip that runner, record why, and continue with the others. Never start, reset, or touch remote environments, and never run anything stack.md lists as forbidden. Run every command that touches the local database through the shared lock used by /feature-build, since parallel builds may be using it: `bash .claude/workflow/dblock.sh run regression -- <command>`. If it exits with status 75 (lock busy for 20 minutes), skip that runner and record why. A local `supabase db reset` is allowed only if stack.md's Project notes say the regression run may reset the local database.

4. **Run.** For each runner, run only the selected test files (and test names, using the runner's name filter) with the command stack.md gives. Run independent runners concurrently (e.g. Vitest and Deno as parallel shell jobs); keep anything that uses the local database sequential.

5. **Recheck failures once.** Rerun only the failing tests one time. Tests that pass on rerun are `flaky`; tests that fail again are `failed`.

6. **Triage (read-only).** For each failed test, read the test and the code it exercises and give a one-line likely cause: real regression, outdated test after an intended change, environment/setup issue, or unclear. Use `git log` on the relevant files to name the most recent commit that touched them. Don't fix anything.

7. **Report.** Create docs/regression/runs/ if needed and write regression-run-<today as YYYY-MM-DD>.md (append -2, -3, … if it exists) containing:
   - **Summary:** counts of passed / failed / flaky / stale / skipped, the filter used, the commit it ran against (`git rev-parse --short HEAD`), and the runners skipped with reasons
   - **Failures:** ID, test file :: test name, error excerpt (a few lines), likely cause, last commit touching the code
   - **Flaky** and **Stale** tests, each with ID and file
   - **Manual cases** for the selected scope as an unchecked checklist (steps and expected results) for me to run by hand
   - **Suggested next steps:** which failures to fix first, and stale rows to update or retire in the suite

Reply with the report path and one line: passed / failed / flaky / stale / skipped counts.
