---
description: Merge finished feature branches (e.g. from parallel worktrees) into the base branch in order, reconciling shared files and re-running the quality gate after each merge (once at the end for a stacked queue chain)
argument-hint: [build-order file or feature slugs; empty = all finished feat/* branches] [--base <branch>]
---

Merge finished feature branches into the base branch. Arguments: $ARGUMENTS

## Ground rules
- Run in the main checkout (not a worktree), on the base branch (default `main`; `--base <branch>` overrides). The working tree must be clean; if it isn't, stop.
- Local only: never push, deploy, or touch remote environments. Follow .claude/workflow/stack.md, including its forbidden commands.
- Run each local database command through the lock script: `bash .claude/workflow/dblock.sh run merge -- <command>`.
- If a step fails after 3 fix attempts, or a conflict needs a product decision, stop and report. Don't abort merges that are already complete.

## 1. Decide what to merge, and in what order
- If a build-order file is given, use its waves in order; within a wave, merge the plan with the smallest diff first.
- If slugs are given, merge `feat/<slug>` for each, in dependency order from each plan's "Depends on".
- If nothing is given, take every `feat/*` branch whose progress.md shows the Handoff stage completed, ordered by "Depends on", then smallest diff first.
- **Read progress.md from the branch, not from the work tree:** the file exists only on the feature branch until it is merged. Find the plan folder with `git ls-tree -r --name-only feat/<slug> -- docs/features | grep '/<slug>/plan.md$'`, then read `git show feat/<slug>:<plan dir>/progress.md` (and handoff.md the same way).
- Skip any branch whose progress.md doesn't show Handoff completed, and list it as not ready. Skip branches already merged.
- **Stacked chains:** branches from `parallel.sh queue` are stacked: each one contains the previous one (`git merge-base --is-ancestor feat/<a> feat/<b>` is true). Merge a chain in its queue order.
- Show me the merge order and the skipped branches, then proceed without waiting.

## 2. For each branch, in order
1. `git merge --no-ff feat/<slug> -m "merge: <slug>"`.
2. Resolve conflicts:
   - **Mechanical, resolve yourself:** generated DB types file → take either side, then regenerate it after the merge with stack.md's command; lockfiles → take the base side, then reinstall to regenerate; docs/regression/regression-suite.md → keep every row from both sides and renumber the incoming branch's duplicate IDs to the next free numbers (update those IDs in that feature's handoff.md too); migrations → never edit their SQL, but if two new migrations would apply in the wrong order or share a timestamp, rename the incoming one to the next timestamp; additive lists (routes, navigation, exports, registries) → keep both entries.
   - **Anything else** (both sides changed the same logic): stop, show me the conflict and each feature's intent from its plan, and wait.
3. Quality gate after the merge. For a stacked chain, skip this step for every branch except the last one of the chain: each branch already contains the earlier ones, so one gate after the last merge tests them all. Otherwise: if any merged branch so far added migrations, run the stack's reset + data-layer tests (with the lock); run the type check and the tests for areas this feature touched. If something fails, fix it only if the cause is the interaction between merged features (not a bug inside one feature), commit as `fix(merge): <slug> <what>`, and re-run; otherwise stop and report.
4. Record the result.

## 3. Finish
- Run the full quality gate once (tests, type check, lint, build).
- Write the merge log to the group folder when a build-order file was given (docs/features/<group>/merge-log-<today as YYYY-MM-DD>.md), otherwise docs/features/merge-log-<today as YYYY-MM-DD>.md (append -2, -3 if it exists): branches merged in order with merge commits, conflicts and how each was resolved, regression IDs renumbered, quality-gate results, branches skipped and why.
- Reply with the merge-log path and one line per branch (merged / skipped / stopped). Tell me to run `bash .claude/workflow/parallel.sh clean --all` to remove merged worktrees, and to do each feature's manual checks from its handoff.md before promoting the base branch to production.
