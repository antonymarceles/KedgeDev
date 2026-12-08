# Changelog

KedgeDev uses [semantic versioning](https://semver.org): MAJOR.MINOR.PATCH. The version is `KIT_VERSION` in `install.sh`.

## 1.0.0 — 2026-12-08 — First public release

KedgeDev 1.0.0 is the first public version. It has the same code as private build 1.8.5, which was named Ripple.

- **Name:** Ripple is now **KedgeDev** (repository `antonymarceles/KedgeDev`). Scripts and settings use the short name `kedge`: settings are `KEDGE_*`, state folders are `kedge-state` and `kedge-queue`, the tmux server is `tmux -L kedge`, and the scribe agent is `kedge-scribe`.

- **Process:** `/feature-plan` (decision check, design-review flag, review depth, waves and lanes), `/review-save`, `/feature-build` (stages 0–7, test-first, gates, resume from progress.md), `/feature-merge`, `/code-audit`, `/regression-run`, `/project-notes`.
- **Stack-aware install:** detects React, Vite, TypeScript, Supabase and Python; installs a pinned, pruned ECC and the pinned EGM design-review plugin.
- **Parallel builds and queues:** git worktrees, stacked queue branches, data and app lanes, `queue-add`, shared database lock, optional separate Supabase stacks (`--own-db`), fast `node_modules` copies.
- **Coordinator:** one tmux window for all builds; states, stage and total times, open with number + Enter, `l` and `/` search, stable numbers, queue windows named after the current build.
- **Safety:** guard hook against remote and destructive commands, local env files only, permission rules copied from the main checkout, limits on fix attempts.
- **Docs:** README for public use, MIT `LICENSE`, third-party notice.

## Development history before 1.0

These private builds led to 1.0.0. They were named Ripple. Their numbers are not public releases.

### Private build 1.8.5 — 2026-12-08
Coordinator timers, open with number + Enter, stale QUESTION fix.

#### A. Timer columns
- coordinator.sh: two columns. `stage`: time in the current stage (live). `total`: time since this build started (live), or start to finish for DONE and STOPPED (frozen; it no longer grows after the build ends). A queued build's start is its own start, not the queue's. KedgeDev 1.7 builds show `~` plus an estimate from progress.md, or `—`.
- The start is the first progress.md timestamp, the same source as `parallel.sh timings`, so both agree. Before a build has timed lines, the start is `<state dir>/<slug>.started` (build-hooks.sh writes it once).
- queue-hook.sh: writes the finish time once to `<state dir>/<slug>.finished` when a build is done or stopped. Your reply removes it with the markers, so a build you continue runs its timer again. queue-runner.sh writes it for a build that was already finished.
- Help line: "Per-stage times: parallel.sh timings <slug>".

#### B. Open a build with number + Enter
- coordinator.sh: digits go into an input buffer; only Enter opens a build (1–99). Backspace, Esc or `c`, a 10 s timeout (`KEDGE_COORD_BUFFER_TIMEOUT`), "no build N" for numbers that are not listed. The buffer stays across screen refreshes. `l` shows the newest build that is not DONE (all queues and parallel builds), Enter opens it. `/text` + Enter finds a build by part of its slug and lists the numbers when several match.
- Numbers: a build keeps its number while it is listed (`<state dir>/coordinator.numbers`); a new build gets the lowest free number. 1.8.4 numbered by slug, so a new build could shift the others.
- queue-runner.sh: renames its tmux window to `q<short id>:<slug>` for each build (also plans from `queue-add`), with automatic-rename off, and stores the window id in `<queue dir>/window`.
- lib.sh `kedge_queue_window`: finds a queue's window by its id (only when the window still has a name of that queue), else by name. coordinator.sh (open, interrupt check) and `queue-resume` use it.

#### C. Stale QUESTION
- Cause: QUESTION is set by PreToolUse on AskUserQuestion and cleared only by PostToolUse on AskUserQuestion or by your reply. When that PostToolUse hook did not run, nothing cleared the state.
- queue-hook.sh `question` saves the tool_use_id and transcript path in `<state dir>/<slug>.question`. `activity` (any tool) clears QUESTION only when the transcript (or a sub-agent transcript) has the tool_result for that id; background sub-agents can run tools while a question is open.
- coordinator.sh: a QUESTION older than 60 s (`KEDGE_QUESTION_HEAL`) is checked the same way; for a question with no saved id (from 1.8.4), it clears when progress.md changed after the question. It writes a log line.
- `answered`, `activity` and the coordinator check never change a build that has a done or stopped marker.
- The AskUserQuestion menu text in a tmux pane was not used: the transcript check needs no screen text.

#### Other
- `parallel.sh clean` also removes `.started`, `.finished` and `.question`.
- README, CHANGELOG, `install.sh` help and `/feature-plan`: examples use neutral names (a team app with a billing feature; `--tenant organization`).
- README rewritten for public use: requirements, limitations, install, usage, coordinator, queues, safety, settings, troubleshooting, command reference, third-party software. MIT `LICENSE` added.
- Kept from 1.8.4: finished builds stay DONE, several queues with one data lane, `queue-add`.

### Private build 1.8.4 — 2026-11-17
- queue-hook.sh: a finished build stays DONE. Claude Code sends an idle notification about 60 s after the last turn; the `notification` hook set every state except `question` to WAITING, so a finished build showed WAITING. The hook now ignores notifications while the build's `.done` or `.stopped` marker exists (it logs them). Your reply still removes the markers, so a build you continue gets notifications again.
- coordinator.sh: shows DONE for a build in state waiting or idle that has its done marker or a `QUEUE: done` line, and writes the state back. Builds that 1.8.3 left in WAITING show DONE after the update without a restart.
- parallel.sh: **several queues can run at once.** Only one of them (or one parallel build without `--own-db`) can have plans with Data layer changes, because all builds share one local database. `queue` refuses a second data queue, and `start` refuses a data plan while a data queue or a shared-database data build runs (`--force` overrides; `start --own-db` is allowed). Each queue records its lane in `<queue dir>/data`; queues from 1.8.3 have their lane worked out from their plans. `queue-status` shows the lane. A queue refuses a plan whose worktree already exists. Queue ids stay unique when two queues start in the same second.
- parallel.sh: new **`queue-add <id> <plan> [<plan> ...] [--force]`** appends plans to a queue. The same checks as `queue` apply (approved, committed on the base branch, open questions, design review, data lane). A stopped queue tells you to run `queue-resume`; a complete queue tells you to start a new queue with `--base feat/<last slug>`. `queue-resume` accepts a complete queue that got new plans.
- queue-runner.sh: reads the plan list again before each build, so added plans run after the current last plan. When a plan is not on the previous plan's branch, it copies the plan folder from the base branch and commits it (`docs(plans): add <slug> plan (from <base>)`). If plans are added in the moment the queue finishes, it notifies you to run `queue-resume`.
- feature-plan.md: lanes text: app-lane plans can run as a second queue; new data-lane plans go into a running data queue with `queue-add`.
- README.md: "Several queues at once" and "Add plans to a running queue".

### Private build 1.8.3 — 2026-11-17
- coordinator.sh: a worktree without a state file (a KedgeDev 1.7 build) no longer shows as "running 0s". Its state comes from progress.md: a `QUEUE: done` line or a final Stage 7/handoff line marked done → DONE; a `QUEUE: stopped` line → STOPPED with the reason; otherwise a grey UNKNOWN badge. The age is the progress.md modification time, and DONE/UNKNOWN legacy worktrees show "merged? run parallel.sh clean --all".
- coordinator.sh: detects an interrupted build. Claude Code fires no hook when you press Esc, so for each build in state running or idle the coordinator reads the end of its tmux window (the queue window for the current queued build). When it finds "Interrupted · What should Claude do instead?", it sets the state to waiting ("interrupted: type continue in the build window") and sends one notification. A fingerprint (`<slug>.interrupt` in the state folder) stops repeats for the same interruption; the hooks reset the state on your next reply or Claude's next activity.
- lib.sh: notification, log and state-file helpers now shared by queue-hook.sh, queue-runner.sh and coordinator.sh.
- build-hooks.sh: no longer fails when the worktree has no `.claude/workflow/stack.md`; clears the interrupt fingerprint on start. `parallel.sh clean` removes it.
- Coordinator help line and README: "When you open a build, don't press Esc: it interrupts Claude. Use Ctrl-b 0 to go back."

### Private build 1.8.2 — 2026-11-16
- feature-plan.md: step 3 is now a mandatory **decision check**. The planner shows a table of every decision the build needs, each with a source (`request`, `code` with file:line, or `assumed`). It asks about every `assumed` decision with `AskUserQuestion`, recommendation first, and records each decision with its source under `## Decisions`. If nothing is assumed, it says so instead of passing in silence. Only "Decide later" answers go to `## Open questions`.
- feature-plan.md: new `--no-ask` flag for unattended planning; assumed decisions go to `## Open questions`, so the build gate stops the plan until you answer.
- feature-plan.md: the reply shows the number of decisions by source.
- README.md: Step 1 describes the decision check.

### Private build 1.8.1 — 2026-11-15
Fixes from the review of 1.8.0. IDs refer to that review.

#### New files
- `workflow/dblock.sh` — the local database lock as one command: `dblock.sh run <slug> -- <cmd>`. It writes its PID, releases in a trap, releases only its own lock, takes a lock whose owner PID is dead, polls every 2 s, and exits 75 after 20 minutes (B1, P12).
- `workflow/guard.sh` — PreToolUse hook on Bash in build worktrees. Blocks `git push`, deploy and publish commands, remote Supabase commands, `supabase stop`, and remote database URLs (B2).
- `workflow/lib.sh` — shared helpers: git version check, tmux server and session name, env allow list, progress.md marker patterns, git-exclude list.

#### Scripts
- build-hooks.sh: guard hook; `permissions` merged from the main checkout plus allow rules for local stack commands (P1); `BASE_SHA` in `.kedge-queue` (P2); clears old done/stopped markers (B6); generic PostToolUse `activity` hook (B12).
- queue-hook.sh: permission prompts set state `waiting` and their wait is recorded (B12); 3 s settle before the idle check (B13); cut before escape (B25); atomic state writes, line count fix, one done notification (B26); `replied` clears markers (B6); list-style `QUEUE:` lines and a committed handoff.md count (B11).
- queue-runner.sh: `runner.pid` and EXIT/HUP/TERM trap (B5); env allow list without overwrite (B4); state `done` on the skip path (B32); diff base per build (P2); clones `node_modules` from the previous queued worktree (P13); marker patterns (B11); cut before escape (B25).
- parallel.sh: session names sanitized (B8); exact window targets `=name` (B9); headings matched in lower case from `$BASE:<plan>` (B10); `timings` after `clean` (B18); window options cannot stop the loop (B19); install failures from `.kedge-install.failed` (B24); `clean` removes all per-build state and logs (B6, B27); `clean --all` skips unmerged and running builds, `--force` overrides (B7); `--base` without a value (B29); git version check (B30); `queue`/`queue-resume` check the runner PID (B5); own databases start in parallel (P10); one install, then clones (P13); `usage` lines (B32); `unlock` uses dblock.sh.
- coordinator.sh: `q` detaches only; own tmux server without the user's tmux.conf (B31); exact window match (B9); session name (B8).
- own-db.sh: `sync-config` stages real config.toml edits with the original ports (B3); rewrites the env files that the worktree got, also in subfolders (B15); shifts only ports 54000–54999 and never `[auth.email.smtp]` (B20); marker first with a pending state, skip-worktree before the write, recovery on rerun (B21); atomic slot claim (B22); starts without studio, imgproxy, logflare, vector (P10).
- deps.sh: clones every `node_modules` (workspaces) (B16); pnpm offline install (B16); `rm -rf` before each copy fallback (B23); `.kedge-install.failed` (B24); any source checkout (P13).
- install.sh: ECC and EGM pinned to commit SHAs and checked (B17); user files with ECC names kept, warnings for missing agents and commands (B28); `--tenant` value check and worktree-safe root check (B29); git 2.31 check (B30); update mode fetches ECC only when a component is missing, `npm ci` only on first install (P14); installs every workflow script.

#### Instructions
- feature-build.md: ASK (AskUserQuestion, session stays) and HALT (`QUEUE: stopped`) for each gate (I2, P12); stage order rule (I3); background reviewers (I4); "existing migration" defined (I5); lock for every test that uses local Supabase (I6); answers go to `## Decisions` (I7); "fork" removed, sub-agents only above ~5 files (I8, P7); `started` progress lines (I9); resume reads `git status` (I10); progress lines without hash, committed with the code, Stage 7 commit (I1); diff base for reviews (P2); `migration up` and reset rules (P3); Stage 5 re-runs by area (P4); tests written per stage, one red run (P5); tests run directly with `tail -n 60`, scribe only for paperwork (P6); reviewer brief and earlier findings for Stage 5 (P8); long commands as background jobs (P9); own-db `sync-config` before commits (B3).
- feature-merge.md: progress.md read with `git show feat/<slug>:...` (I1); one gate at the end of a stacked chain (P11); dblock.sh.
- feature-plan.md: `## Decisions` section (I7); `--own-db` for independent data plans (I11).
- review-save.md: only reports from this review are moved (I12).
- regression-run.md: dblock.sh.
- kedge-scribe.md: diff base, paperwork only (P2, P6).
- stack/supabase.md: `migration up`, pgTAP by file, lock, full forbidden list (P3, B2).
- README.md: command list, window wording, new features, privacy note for the log, worktree trust check (I12, B27, B14).

#### Not changed
- B14 (trust prompt in new worktrees) is not verified. The README tells you how to check it one time.
- P8 option "security-reviewer once after Stage 2" is not applied: it risks rework after the Stage 1 commit.
- B5: the runner traps EXIT, HUP and TERM, not INT. A Ctrl-C in Claude Code also reaches the runner, and an INT trap would stop the queue after a normal interrupt. A runner killed by INT still runs the EXIT trap.
