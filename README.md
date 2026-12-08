# KedgeDev: Process Development for AI Projects

> A **kedge** is a small anchor. A crew sets it ahead of the ship and pulls the ship forward to it: one controlled step at a time, and steady in rough water. KedgeDev does the same for AI-assisted development.
>
> **Name:** the product is **KedgeDev**. Commands, settings and folders use the short name **`kedge`** (for example `~/kedge`, `KEDGE_*` settings and `tmux -L kedge`).

KedgeDev is a setup kit for [Claude Code](https://docs.claude.com/en/docs/claude-code/overview). One command adds a complete feature workflow to a git repository: plan a feature, build it test-first, review it, merge it, audit the codebase and run a regression suite. KedgeDev can also build several features at the same time, or one after another in a queue, and shows all running builds in one terminal window.

KedgeDev installs a lean, stack-specific part of [ECC (Everything Claude Code)](https://github.com/affaan-m/ECC) and adds its own commands and scripts on top. It installs only the parts that fit your stack, so Claude's context stays small and token use stays low.

**Contents**

2. [What KedgeDev does](#2-what-kedgedev-does)
3. [Requirements](#3-requirements)
4. [Limitations](#4-limitations)
5. [Install KedgeDev on your machine](#5-install-kedgedev-on-your-machine)
6. [Add KedgeDev to a project](#6-add-kedgedev-to-a-project)
7. [Build one feature](#7-build-one-feature)
8. [Build several features at the same time](#8-build-several-features-at-the-same-time)
9. [Queue builds that must run in order](#9-queue-builds-that-must-run-in-order)
10. [The coordinator window](#10-the-coordinator-window)
11. [Merge, clean up and deploy](#11-merge-clean-up-and-deploy)
12. [Audit the codebase](#12-audit-the-codebase)
13. [Regression testing](#13-regression-testing)
14. [Safety guards](#14-safety-guards)
15. [Models and cost](#15-models-and-cost)
16. [Customize a project](#16-customize-a-project)
17. [Settings (environment variables)](#17-settings-environment-variables)
18. [Update KedgeDev](#18-update-kedgedev)
19. [Uninstall](#19-uninstall)
20. [Troubleshooting](#20-troubleshooting)
21. [Command reference](#21-command-reference)
22. [What is in this repository](#22-what-is-in-this-repository)
23. [Third-party software](#23-third-party-software)
24. [License](#24-license)

---

## 1. Why KedgeDev: process-based development

An AI agent writes code fast. But the result is only as reliable as the process around the agent. KedgeDev is built on that idea. It does not give Claude more freedom; it gives every feature the **same fixed process**, with **gates** between the steps and **evidence** in the repository.

```
request ─► decision check ─► plan ─► design review (risky plans) ─► you approve
        ─► build:  recheck ─► data layer ─► backend ─► frontend ─► quality gate
                   ─► final review ─► regression tests ─► handoff
        ─► merge ─► your manual checks ─► you deploy
```

### The principles

- **One path for every feature.** A small fix and a large feature go through the same steps. Only the depth changes (`Review depth: full` or `light`).
- **Gates between the steps.** A build does not start until the plan is approved, has no open questions, and has its design review (when required). A stage does not finish until its tests pass. A merge does not finish until the quality gate passes.
- **Decisions are recorded with their source.** Every decision in a plan says where it came from: your request, the code (file and line), or an assumption you confirmed. Claude does not guess in silence.
- **Evidence in plain files.** `plan.md`, `progress.md` (with times for each stage), `handoff.md`, the regression suite, audit reports and merge logs are Markdown files in your repository. You review them in a pull request. There is no database, server or dashboard to run.
- **You stay in charge of risk.** Claude asks when it needs a decision and stops when the plan must change. It never deploys, pushes or touches a remote database.
- **The process scales without change.** One feature, a wave of parallel features, or a queue of dependent features all use the same plan and build steps.
- **Small context.** KedgeDev installs only the parts that fit your stack, and gives each reviewer a diff, a file list and an output limit.

### How KedgeDev compares

Many good tools help with AI-assisted development. Most of them focus on one part of the work. The table shows the focus of each kind of tool, not its quality. Some of these tools can be used together with KedgeDev.

| Kind of tool | Examples | Their main focus | KedgeDev's focus |
|---|---|---|---|
| Spec-driven and method toolkits | [GitHub Spec Kit](https://github.com/github/spec-kit), [BMAD Method](https://github.com/bmad-code-org/BMAD-METHOD) | Specifications, planning and role-based agents, for many AI coding tools | One delivery process for Claude Code from request to merge: decision check, build gates, test-first stages, regression registry, handoff and ordered merges |
| Parallel agent managers | [Claude Squad](https://github.com/smtg-ai/claude-squad), [workmux](https://github.com/raine/workmux), [dmux](https://github.com/formkit/dmux) | Many agent sessions in separate git worktrees and terminal windows, for any task | Approved plans built in parallel or in queues, with data and app lanes, a database lock, stacked branches, a plan recheck, and a coordinator that knows each build's stage |
| Agent orchestration platforms | [Ruflo (Claude Flow)](https://github.com/ruvnet/ruflo) | Swarms of many agents, shared memory and MCP tools | No swarm and no server: shell scripts and Markdown in your repository, with a few agents in fixed roles at fixed stages |
| Skill and agent collections | [ECC](https://github.com/affaan-m/ECC) | A large library of skills, agents, rules and hooks | KedgeDev installs a pruned part of ECC and adds the process on top |

### When KedgeDev fits

- You build features in an existing app with Claude Code, and you want the same quality steps every time.
- Your app is multi-tenant, or it has data, auth or billing risk, and you want those checks on every feature.
- You want to build several features at the same time without losing track of them.

### When another tool may fit better

- You use a coding agent other than Claude Code.
- You want free-form agent work with no fixed steps, or a large multi-agent swarm.
- Your stack is far from the supported stacks and you do not want to describe your commands in the project notes.

---

## 2. What KedgeDev does

### Commands inside Claude Code

| Command | What it does |
|---|---|
| `/feature-plan <description>` | Reads the code, checks every decision the build needs with you, and writes a structured plan to `docs/features/<slug>/plan.md`. It splits a large feature into parts and writes a build order that shows which parts can be built at the same time. |
| `/feature-build <plan>` | Builds an approved plan from start to finish: data layer, backend, frontend (tests first), reviews, quality gate, regression tests and a handoff checklist. It commits after each stage and can resume after a crash. |
| `/review-save <plan>` | After an optional design review, saves the review reports in the plan's folder and marks the review done. |
| `/feature-merge [build order or slugs]` | Merges finished feature branches in order, fixes mechanical conflicts, and runs the quality gate after each merge. |
| `/code-audit [scope]` | Read-only audit with parallel specialist reviewers. Writes a dated report with a fix plan. |
| `/regression-run [filter]` | Runs the registered regression tests and writes a report with failure triage. It never changes code. |
| `/project-notes [focus]` | Reads the repository and writes the project notes that all KedgeDev commands use (commands, data layer, tenancy, roles, conventions). |

### Scripts in the terminal

| Script | What it does |
|---|---|
| `parallel.sh start` | Builds several approved plans at the same time, each in its own git worktree and branch. |
| `parallel.sh queue` | Builds plans one after another. Each plan builds on the branch of the plan before it. |
| `parallel.sh coordinator` | Opens one window that shows every running build, its state and its times. You open a build from there to answer its questions. |
| `parallel.sh status`, `timings`, `clean` | Shows progress, shows the time of each stage, and removes finished worktrees. |

### Main features

- **Stack detection.** KedgeDev detects React, Vite, TypeScript, Supabase and Python. It installs only the matching skills, agents, rules and audit checklists.
- **Decision check.** Before it writes a plan, Claude lists every decision the build needs and shows where each one came from: your request, the code, or an assumption. It asks you about each assumption.
- **Test-first builds.** Each stage writes its tests, shows them failing, and then implements.
- **Tenant isolation.** For multi-tenant apps, plans, builds and audits check that one tenant cannot read or change another tenant's data.
- **Local only.** Builds never deploy, push, or touch a remote database. A guard hook blocks those commands.
- **Parallel and queued builds** with a shared database lock, optional separate databases, Mac notifications and a full log.

---

## 3. Requirements

| Item | Version | Needed for |
|---|---|---|
| macOS or Linux | Any | Everything. On Windows, use WSL (Windows Subsystem for Linux). |
| [Claude Code](https://docs.claude.com/en/docs/claude-code/overview) CLI (`claude`) | current | All commands. The installer also uses it to add the design-review plugin and to write project notes. |
| git | 2.31 or newer | Install, worktrees |
| Node.js | 18 or newer | Install (ECC setup) |
| Python 3 | any current version | Hooks, coordinator, timings |
| bash | 3.2 or newer (macOS default is fine) | All scripts |
| tmux | any recent version (`brew install tmux`) | Optional. Needed for the coordinator window. |
| Supabase CLI | current | Only for Supabase projects |

A Claude plan or API key with enough usage for your work. Builds use many tokens; see [Models and cost](#15-models-and-cost).

If git has never been used on the machine, set your identity first. Commits fail without it.

```bash
git config --global user.name "Your Name"
git config --global user.email "you@example.com"
```

---

## 4. Limitations

Read these before you start.

- **Terminal only.** KedgeDev runs Claude Code from a terminal. The parallel builds, queues, notifications and the coordinator need a terminal (and tmux for the coordinator). They do not work from Claude on the web, the Claude desktop app, or a mobile app. You can use the Claude Code VS Code extension for the single-feature commands (`/feature-plan`, `/feature-build` and so on), but parallel builds still start from a terminal.
- **macOS is the main platform.** Linux works, but some features are macOS-only:
  - Notifications use `osascript` (macOS only). On Linux there are no notifications; use the coordinator or the logs.
  - A new Terminal window per build (without tmux) uses macOS Terminal. On Linux, use tmux or `--no-open`.
  - Fast `node_modules` copies use copy-on-write (APFS on macOS). Other file systems copy the files, which is slower and uses more disk.
- **Windows** works only through WSL (Windows Subsystem for Linux), which runs a Linux terminal inside Windows 10 and 11.
- **Supported stacks:** React, Vite, TypeScript, Supabase (Postgres, Edge Functions) and Python. Other stacks get a generic setup: the workflow still works, but stage commands and audit checklists are generic, and you should describe your commands in the project notes.
- **One shared local database.** Parallel builds share your local database by default. Only one build with database changes can run at a time, unless you use `--own-db`.
- **No deploys.** KedgeDev never deploys, pushes or opens pull requests. You do these steps from the handoff checklist.
- **Cost.** Parallel builds save time, not tokens. Four builds at the same time cost the same as four builds in a row, and they reach usage limits faster.
- **Folder trust prompt.** Claude Code can ask you to trust each new worktree folder. Hooks (and so notifications and coordinator states) do not run until you accept. See [Troubleshooting](#20-troubleshooting).

---

## 5. Install KedgeDev on your machine

Clone this repository to `~/kedge`. The examples in this README use that path, but any folder works.

```bash
git clone https://github.com/antonymarceles/KedgeDev.git ~/kedge
```

Check the tools:

```bash
node -v && git --version && python3 --version && claude --version
```

Nothing is installed globally at this point. KedgeDev changes a project only when you run `install.sh` inside it.

---

## 6. Add KedgeDev to a project

Go to the **root of the project's git repository**. Commit or stash your changes first: the installer needs a clean working tree.

```bash
cd ~/code/my-app
bash ~/kedge/install.sh                         # single-tenant app
bash ~/kedge/install.sh --tenant organization   # multi-tenant app
```

`--tenant <name>` names the thing that separates your customers' data (organization, workspace, team, account). It turns on tenant-isolation checks in planning, building and auditing. Leave it out for a single-tenant app.

### Installer options

| Option | Effect |
|---|---|
| `--tenant <name>` | Multi-tenant app: name the tenant boundary. |
| `--update` | Update mode. KedgeDev selects it automatically when it is already installed. |
| `--notes` | Write the project notes again (keeps lines that end with `(manual)`). |
| `--no-notes` | Do not write project notes. |
| `--no-egm` | Do not install the EGM design-review plugin. |

### What the installer does

1. If you are on `main` or `master`, it creates a `kedge-setup` branch.
2. It downloads ECC at a fixed commit, checks the commit, and removes the parts that do not fit your stack.
3. It adds KedgeDev's commands to `.claude/commands/`, the scripts to `.claude/workflow/`, writes `.claude/workflow/stack.md`, and adds a short section to `CLAUDE.md`.
4. It installs Google's EGM (Elephant-Goldfish Model) plugin for Claude Code, at user level, for design reviews of risky plans.
5. If the `claude` CLI is available, it runs `/project-notes` to fill in the project notes.
6. It prints a summary.

### After the install

```bash
git status                                    # changes are under .claude/ and in CLAUDE.md
git add -A && git commit -m "Install KedgeDev"
```

Start a new Claude Code session in the project and type `/`. You should see `/feature-plan`, `/feature-build` and `/code-audit`. Merge the `kedge-setup` branch when you are satisfied.

**Check `stack.md` first.** Open `.claude/workflow/stack.md`. Make sure the detected stack, the tenant and the project notes are correct, especially the Tenancy section. Fix anything that is wrong. End your own lines with `(manual)` so that later updates keep them.

---

## 7. Build one feature

### Step 1: Plan (use Opus: `/model opus`)

Describe the feature: goal, roles, acceptance criteria and what is out of scope.

```text
/feature-plan Feature: Weekly activity summary
Goal: team members see the 10 tasks they completed this week
Roles affected: members, admins
Acceptance criteria:
- Summary shows up to 10 completed tasks for the current project and week
- Members only see their own organization's projects
- Admins can hide the summary per project
Out of scope: badges, email digests
```

Claude reads the code, then does a **decision check**. It shows a table of every decision the build needs (roles, tenant scope, acceptance criteria, approach, data model, failure behavior, scope edges). Each decision has a source: `request` (you said it), `code` (with file and line) or `assumed`. Claude asks you about each `assumed` decision with multiple-choice questions, with its recommendation first. Answer them carefully: this step prevents most rework.

Then Claude writes `docs/features/weekly-summary/plan.md`. The plan has these sections: Goal, Roles, Acceptance criteria, Out of scope, Data layer changes, Backward compatibility, Backend changes, API contract, Frontend changes, Env vars and secrets, Test cases, Depends on, Files touched, Risks, Decisions, Open questions, Design review and Review depth.

Options:

| Option | Effect |
|---|---|
| `--no-ask` | Plan without questions. Assumed decisions go to `## Open questions`, and no build starts until you answer them. |
| `--review` / `--no-review` | Require a design review for every plan, or for none. |

A large feature is split into parts in a group folder, with a `build-order.md` file (see section 8). When independent database plans can build at the same time, the build order tells you to start them with `--own-db`.

### Step 2: Design review for risky plans (optional, EGM)

`/feature-plan` marks the design review as `required` when a plan is part of a group, changes the database, or touches auth, roles, access policies, tenant isolation, billing, payments, quotas or AI spend. For such a plan, it gives you three commands:

```text
/egm:egm-review docs/features/<...>/plan.md    fresh reviewers critique the plan
/egm:egm-resolve                                you choose which fixes to apply
/review-save docs/features/<...>/plan.md        saves the reports and marks the review done
```

The reviewers read the plan and the code without the planning conversation, so they find assumptions that the planning session cannot see. EGM lets only you start its review commands, so KedgeDev gives you the commands and does not run them. A review runs about ten agents, so use it only where a design mistake is expensive.

A build refuses a plan whose design review is still `required`. You can accept the risk when `/feature-build` asks, or use `--force` with `parallel.sh`.

### Step 3: Approve

Read the plan. Check the **Data layer**, **Backward compatibility**, **API contract** and **Test cases** sections carefully. Edit what is wrong. Then change `Status: draft` to `Status: approved`.

Keep features small. If a plan has more than about 8 implementation steps, split it.

### Step 4: Build (Sonnet is enough: `/model sonnet`)

```text
/feature-build docs/features/weekly-summary/plan.md
```

You do not need to create a branch. If you run it on `main`, it commits the new plan files to `main` and then builds on `feat/<slug>`. If you have other uncommitted changes, it stops and asks. On any other branch, it builds on that branch.

The build runs these stages and commits after each one:

| Stage | What happens |
|---|---|
| 0. Recheck | Queued builds only: checks the plan against the current branch. |
| 1. Data layer | Migration with access policies, tenant-isolation tests, local migration, type generation, database and security review. |
| 2. Backend | Shared API schemas, tests first, implementation, security and language review. |
| 3. Frontend | Tests first, implementation, frontend reviews. |
| 4. Quality gate | Full tests, type check, lint, then the production build. |
| 5. Final review | Code review and silent-failure review of the whole branch against the plan. |
| 6. Regression tests | Adds the feature's lasting tests to the regression suite (does not run them). |
| 7. Handoff | Writes `handoff.md`: manual test checklist, PR description, deploy order and rollback. |

Stages whose plan section says "None" are skipped. Add `--no-regression` to skip stage 6, for example for a throwaway spike.

Progress goes to `progress.md` in the plan's folder, with a start and finish time for each stage. If a session stops, run the same command again. The build continues from `progress.md` and `git status`.

The build **asks you** (and waits) when it needs a decision. It **stops** when the plan must change, when the plan is not approved, or after 3 failed fix attempts on one stage. It never loops without end.

### Step 5: Finish the work yourself (from `handoff.md`)

- **Manual tests.** For a multi-tenant app, always sign in as users of two different tenants in two browsers. Confirm that neither user sees the other tenant's data. This is the most important check.
- **Pull request.** Open it with the PR description from the handoff.
- **Deploy** in the order that the handoff gives. For Supabase: secrets, then `supabase db push`, then `supabase functions deploy`, then the frontend. Then test in production and check the logs.

---

## 8. Build several features at the same time

### Groups and build orders

When `/feature-plan` splits a large feature, it puts the parts in a group folder:

```
docs/features/
├── weekly-summary/                single feature
│   ├── plan.md  progress.md  handoff.md
└── billing-v2/                    large feature, split into parts
    ├── build-order.md
    ├── 1a-plans-table/  plan.md  progress.md  handoff.md
    ├── 1b-checkout/     ...
    └── 1c-webhooks/     ...
```

Each part name must be unique in `docs/features`, because it becomes the branch `feat/<part>`. `build-order.md` puts the plans in **waves**. Plans in one wave can build at the same time; waves run in order. Two plans share a wave only when:

- neither depends on the other,
- their files do not overlap (except generated types, lockfiles and the regression suite, which `/feature-merge` reconciles),
- at most one of them changes the database,
- neither changes a contract that the other uses.

Each plan also has a **lane**: `data` (changes the database; build these one at a time, in a queue) or `app` (can build next to the data queue).

### Start a wave

1. Approve the plans of the wave and **commit them to `main`**. Worktrees start from `main`, so uncommitted plans are not in them.
2. From the main checkout, run the command from the build order:

   ```bash
   bash .claude/workflow/parallel.sh start docs/features/billing-v2/1b-checkout/plan.md docs/features/billing-v2/1c-webhooks/plan.md
   ```

For each plan, `start`:

- creates a git worktree in `../<repo>-worktrees/<slug>` on the branch `feat/<slug>`,
- copies only your local env files (`.env`, `.env.local`, `.env.development*`, `.env.test*`) into it, never `.env.production`, and warns when a database URL is not local,
- copies `node_modules` (copy-on-write where possible) and installs only when the lockfile is different,
- starts Claude Code on Sonnet with `/feature-build <plan>`.

Where the builds run:

| Setup | Where each build runs |
|---|---|
| tmux installed (default) | A background tmux window. One **coordinator window** opens (section 10). |
| `--no-tmux` on macOS | A new Terminal window for each build. |
| `--vscode` | A new VS Code window for each build. Run `/model sonnet` and `/feature-build <plan>` in its Claude Code panel. |
| `--no-open` | Nothing opens. KedgeDev prints a `cd … && claude …` command for each build. |

Other `start` options: `--base <branch>` (start from another branch), `--no-install`, `--force` (skip the checks; not recommended), `--own-db`.

Check progress from the main checkout:

```bash
bash .claude/workflow/parallel.sh status
bash .claude/workflow/parallel.sh timings <slug>
```

### The shared database lock

All builds use one local database by default. So every local database command goes through a lock: `.claude/workflow/dblock.sh run <slug> -- <command>`. A build waits for the lock (it checks every 2 seconds), runs its command, and releases the lock, also when the command fails. If the build that holds the lock no longer runs, the next build takes the lock at once. After 20 minutes of waiting, a build asks you what to do. `parallel.sh unlock` shows the owner and removes the lock.

### Separate databases (`--own-db`, Supabase)

`parallel.sh start --own-db <plan> <plan>` gives each build its own local Supabase stack, so several database plans can build at the same time. KedgeDev shifts each stack's ports by 100 (only ports 54000–54999) and changes the build's env files to the new ports. The changed config never goes into a commit. Each stack starts without Studio and logging and needs about 1–1.5 GB of memory. `clean` stops it.

---

## 9. Queue builds that must run in order

Plans that change the database, or that depend on each other, cannot build at the same time. Queue them:

```bash
bash .claude/workflow/parallel.sh queue docs/features/a/plan.md docs/features/b/plan.md docs/features/c/plan.md
```

- **One window** runs the plans in the given order.
- **Stacked branches.** Each plan gets its own worktree and branch, which starts from the branch of the plan before it (the first plan starts from `main`, or from `--base <branch>`). So each plan sees the migrations and code of the plans before it.
- **Stage 0 recheck.** Each queued build first checks its plan against its branch. It fixes small drift (moved lines, renamed helpers) and notes it in the plan. If something important does not fit, it stops the queue.
- **Questions wait; only a stop stops.** A build that has a question sends a notification and waits for your answer. The queue stops only when a recheck fails, a plan is not approved, or checks still fail after 3 fix attempts.
- **Several queues.** You can run more than one queue. Only one of them can contain database plans, because builds share one database. `queue` refuses a second data queue. `queue-status` shows the lane of each queue.

### Queue commands

| Command | What it does |
|---|---|
| `queue <plan> …` | Starts a queue. Options: `--base`, `--no-open`, `--no-install`, `--force`. |
| `queue-add <id> <plan> …` | Adds plans to the end of a queue. The runner reads the list again before each build. If a plan is only on the base branch, the runner copies the plan folder into the new branch. |
| `queue-status` | Shows all queues, their state, lane and last log lines. |
| `queue-log <id>` | Shows the full log of a queue. |
| `queue-resume <id>` | Continues a stopped queue after you fix the cause. It refuses to start a second runner for a queue that still runs. |

A complete queue cannot take new plans. Start a new queue with `--base feat/<last slug>` instead.

### Notifications (macOS)

You get a notification when a build asks a question (at once), when a build waits for your reply for 90 seconds, when a build finishes or stops, when Claude exits before a build finishes, and when the whole queue is done. A turn that ends while background reviewers still work does not send a notification.

### Logs

Every step goes to `<git common dir>/kedge-queue/<id>/log.md`, outside the worktrees, so the log survives a closed window. Parallel builds log to `<git common dir>/kedge-state/<slug>.log`. The logs contain the text of build questions and notifications. `clean` removes a build's state and log; delete a queue's folder yourself when you no longer need it.

---

## 10. The coordinator window

With tmux installed, `start` and `queue` run each build in a background tmux window and open **one coordinator window**. Reopen it at any time:

```bash
bash .claude/workflow/parallel.sh coordinator
```

```
  #  state      build                          stage   total  last progress
  4   QUESTION  1b-checkout                       3m     41m  Stage 2 backend — started
          ↳ Should a failed payment retry?
  2   running   1a-plans-table                    7m     22m  Stage 1 data layer — started
  1   DONE      weekly-summary                           52m  Stage 7 handoff — done
```

### States

| State | Meaning |
|---|---|
| QUESTION | The build asked you a question. The question text shows below the row. |
| WAITING | The build ended its turn and waits for your reply, or it was interrupted. |
| STOPPED | The build stopped. The reason shows below the row. |
| running / idle | The build works, or background agents work after the turn ended. |
| DONE | The build finished. |
| UNKNOWN | KedgeDev cannot tell the state (for example, a build from an old version). |

Builds that need you move to the top. Each build keeps its number while it is listed.

### Times

- `stage`: time in the current stage (live while the build runs).
- `total`: time since this build started. For DONE and STOPPED builds, it is frozen at start to finish.

The times come from the same `progress.md` timestamps that `parallel.sh timings <slug>` uses. `timings` also shows each stage and the time the build waited for you.

### Keys

| Key | Action |
|---|---|
| number + **Enter** | Open that build's window. Nothing opens without Enter, so `1` `2` Enter opens build 12. |
| **Backspace** | Remove the last digit. |
| **Esc** or `c` | Clear the input. Input also clears after 10 seconds with no key. |
| `l` + **Enter** | Open the newest build that is not done. |
| `/` + text + **Enter** | Open the build whose name contains the text. If several match, the coordinator lists their numbers. |
| `q` | Hide the coordinator. Builds continue. |
| **Ctrl-b 0** | (in a build window) Go back to the coordinator. |
| **Ctrl-b w** | (tmux) List all windows. Queue windows are named `q<id>:<current build>`. |
| **Ctrl-b d** | (tmux) Hide everything. Builds continue. |

> **Do not press Esc in a build window.** Esc interrupts Claude. Use **Ctrl-b 0** to go back. If you interrupt a build by mistake, the coordinator shows WAITING ("interrupted: type continue in the build window"); type `continue` in that window.

KedgeDev uses its own tmux server (`tmux -L kedge`) and ignores your `~/.tmux.conf`, so the keys are always the tmux defaults. The session is named `kedge-<repo>`. To attach by hand: `tmux -L kedge attach -t kedge-<repo>`.

### How states are kept correct

- Claude Code hooks in each worktree write the state: question, answer, tool activity, reply, notification and turn end.
- When you answer a question, the build returns to running. If that hook does not run, the next tool call or the coordinator (after 60 seconds) checks Claude Code's transcript for your answer and clears the question.
- A finished build stays DONE. Claude Code's later idle notification does not change it. If you reply in a finished build's window, the build continues and its timer runs again.

---

## 11. Merge, clean up and deploy

When the builds of a wave or a queue have finished, go to the main checkout on `main` and run:

```text
/feature-merge docs/features/<group>/build-order.md
```

or name the slugs. It:

- merges finished branches in order and skips builds that are not done,
- fixes mechanical conflicts itself: generated types, lockfiles, duplicate regression IDs, route and navigation lists, migration timestamps,
- stops on real logic conflicts,
- runs the quality gate after each merge (once at the end of a stacked queue),
- writes `merge-log-<date>.md`. It never pushes.

Then remove the worktrees and the merged branches:

```bash
bash .claude/workflow/parallel.sh clean --all
```

`clean --all` skips worktrees with uncommitted work, branches that are not merged, and builds that still run. `clean <slug>` cleans one build, merged or not. `--force` also cleans running or unmerged builds, but never a build with uncommitted work.

Do the manual checks from each handoff before you deploy. Deploy each plan in order: some plans must be live before the next one.

---

## 12. Audit the codebase

Use Opus for audits (`/model opus`).

```text
/code-audit                      # whole app
/code-audit supabase/            # one area (cheaper)
/code-audit src/features/billing
```

The audit maps the codebase, runs specialist reviewers in parallel (database, security, frontend, backend, silent failures, overall quality) with the checklists in `stack.md`, and checks every Critical and High finding against the code. For multi-tenant apps, it adds a table of every table, bucket and function with its isolation status. It writes `docs/code-review/code-review-audit-YYYY-MM-DD.md` and never changes code.

The report ends with a **fix plan in batches**. Give each batch to `/feature-plan` and build it like a feature.

The audit adds library-specific checks when these packages appear in your dependencies or Edge Function imports: twilio-video, twilio, tldraw, katex, marked, react-markdown, stripe, openai, @anthropic-ai/sdk. To add a check, add a line `package-name|what to check` to `audit/libs.txt` in KedgeDev and run the installer again.

---

## 13. Regression testing

Each `/feature-build` registers its lasting tests in `docs/regression/regression-suite.md`: one table per test runner (Vitest, pgTAP, Deno, pytest and others) with an ID (`R-001`), the test file and name, what it protects, the date and its status. A **Manual cases** table lists checks that a person must repeat, for example the two-tenant test. Registering never runs the tests.

Run the suite before a release, after a large merge, or after a dependency upgrade:

```text
/regression-run                  # all active tests
/regression-run tenancy          # one area
/regression-run weekly-summary   # one feature
/regression-run pgTAP            # one runner
/regression-run R-004,R-010      # specific tests
```

It checks the suite for stale entries, checks each runner's prerequisites (and skips a runner with a reason when they are missing), runs failures again once to find flaky tests, triages each failure read-only, and writes `docs/regression/runs/regression-run-YYYY-MM-DD.md` with the manual cases as a checklist. It never changes code or tests.

By default it does not reset your local database. To allow that, add this line to the project notes: `Regression runs may reset the local database (manual)`.

---

## 14. Safety guards

- **Local only.** Builds never deploy, push, set secrets or touch remote databases.
- **Guard hook.** In each build worktree, a hook blocks: `git push`; deploy and publish commands; remote Supabase commands (`db push`, `db pull`, `config push`, `migration repair`, `link`, `secrets`, `--linked`, `--db-url`, `gen types --project-id`); `supabase stop`; and database URLs that are not local. Run such a command yourself if you need it.
- **Permissions.** Each worktree gets the permission rules from your main checkout's `.claude/settings.local.json`, plus allow rules for the stack's local build commands. Builds do not stop at a permission prompt for each new command.
- **Env files.** Worktrees get only local env files, never `.env.production`.
- **Limits.** A build stops after 3 failed fix attempts on one stage, and when the plan must change.
- **Gates.** Builds refuse plans that are not approved, plans with open questions, and plans with a required design review that is not done.

---

## 15. Models and cost

| Work | Model |
|---|---|
| `/feature-plan`, `/code-audit` | Opus (`/model opus`) |
| `/feature-build`, `/feature-merge`, `/regression-run` | Sonnet (`/model sonnet`). Parallel and queued builds start on Sonnet. |
| database-reviewer, security-reviewer | Opus (set by KedgeDev) |
| Other reviewers | Sonnet |
| kedge-scribe (regression rows, handoff drafts) | Fast model |

How KedgeDev keeps cost down:

- Only the ECC parts that fit your stack are installed.
- **Review depth:** each plan is `full` (database, auth, billing, AI spend, personal data, security) or `light` (UI, tooling, docs, small fixes). Light plans skip the reviewer pairs in stages 1–3 and keep the final review.
- Stages 1–3 run only the tests for what changed. The full suites run once, in stage 4.
- Backend and frontend run as two parallel sub-agents after the shared schemas are committed. Sub-agents are used only for units of more than about 5 files.
- Reviewers get the diff, the plan, a file list and an output limit. Queued builds review only their own changes.

Parallel builds save wall-clock time, not tokens.

---

## 16. Customize a project

- **`.claude/workflow/stack.md`** describes the stack, the tenant boundary, the command for each stage, forbidden commands, the deploy order and the audit checklists. The installer writes it again on each run, **except** the `## Project notes` section at the end. Fill in the notes with `/project-notes` (or the installer), then edit them freely. Lines that end with `(manual)` are always kept.
- **`CLAUDE.md`** is yours. KedgeDev adds one short marked section.
- **`.claude/rules/supabase.md`** (Supabase projects only) loads only when Claude works on Supabase files.

---

## 17. Settings (environment variables)

Set these in your shell before you run a script. All are optional.

| Variable | Default | Effect |
|---|---|---|
| `KEDGE_WAIT_NOTIFY_DELAY` | `90` | Seconds a build waits for your reply before a "waiting" notification. |
| `KEDGE_COORD_REFRESH` | `3` | Seconds between coordinator refreshes. |
| `KEDGE_COORD_BUFFER_TIMEOUT` | `10` | Seconds with no key before the coordinator clears typed input. |
| `KEDGE_QUESTION_HEAL` | `60` | Seconds before the coordinator checks again whether a question was answered. |
| `KEDGE_LOCK_WAIT` | `1200` | Seconds a build waits for the database lock before it asks you. |
| `KEDGE_LOCK_POLL` | `2` | Seconds between lock checks. |
| `KEDGE_QUEUE_POLL` | `5` | Seconds between checks for a finished queued build. |
| `KEDGE_QUEUE_GRACE` | `15` | Seconds the runner waits after a queued build finishes before it closes the session. |
| `KEDGE_OWN_DB_EXCLUDE` | `studio,imgproxy,logflare,vector` | Supabase services that `--own-db` stacks do not start. |
| `KEDGE_CLAUDE` | `claude` | Command that starts Claude Code (for tests). |

---

## 18. Update KedgeDev

**Get a new version of KedgeDev:**

```bash
cd ~/kedge && git pull
```

**Update a project** (new KedgeDev version, or the project has a new stack):

```bash
bash ~/kedge/install.sh
```

You can run it at any time. It never installs or prunes ECC again. It refreshes the commands, scripts, rules and `stack.md`, adds parts for newly detected stacks, and keeps your tenant setting and project notes.

> Update a project only when no build or queue runs in it. Bash reads a running script from disk, so a changed script can break a running build.

**Upgrade ECC:** change `ECC_TAG` and `ECC_SHA` in `install.sh` (get the commit of a tag with `git ls-remote https://github.com/affaan-m/ECC 'refs/tags/<tag>^{}'`). Test on one project first. EGM is pinned the same way (`EGM_SHA`). Do not use ECC's own update or repair commands in a KedgeDev project: they restore parts that KedgeDev removed.

The current version is `KIT_VERSION` in `install.sh`. See [CHANGELOG.md](CHANGELOG.md) for the changes in each version.

---

## 19. Uninstall

1. Remove the build worktrees: `bash .claude/workflow/parallel.sh clean --all`.
2. Revert the install commit (`git revert <commit>`), or delete these parts of `.claude/`: `skills/`, `agents/`, `commands/`, `rules/ecc/`, `rules/supabase.md`, `workflow/`, `ecc/`, `hooks/`, `scripts/`, and the hook and env entries in `settings.json`. Also remove the `<!-- kedge -->` section from `CLAUDE.md`.
3. Optional: remove the EGM plugin with Claude Code's plugin commands (`/plugin`), and delete `~/.kedge`.

---

## 20. Troubleshooting

| Problem | Fix |
|---|---|
| `Commit or stash changes first` | Commit or stash, then run the installer again. |
| `Run this from a git repo root` | `cd` to the top folder of the repository. |
| `KedgeDev needs git 2.31 or newer` | Upgrade git. |
| `Author identity unknown` | Set `git config --global user.name` and `user.email` (section 3). |
| `Ruflo is installed in this repo` | Remove Claude Flow (Ruflo) first. Two harnesses double the hooks and the context. |
| `warning: refs/tags/... is not a commit!` | Harmless (annotated git tag). |
| Commands do not show in Claude Code | Start a new Claude Code session (or reload the VS Code window). Check that `.claude/commands/` exists in the folder you opened. |
| Wrong stack or tenant in `stack.md` | Run the installer again with the correct `--tenant`. Add missing details to the project notes. |
| `/feature-build` stops on `main` | You have uncommitted changes outside `docs/features`. Commit or stash them. |
| `start` or `queue` says a plan is not approved or not committed | Set `Status: approved`, commit the plans to `main`, and try again. |
| A plan has open questions | Answer them, record the answers under `## Decisions`, set Open questions to `None`, and commit. |
| `/egm:egm-review` is missing | Start a new session. If it is still missing: `claude plugin marketplace add google/elephant-goldfish-model`, then `claude plugin install egm@egm`. |
| No notifications, and coordinator states do not change | Claude Code may wait for you to trust the worktree folder; hooks do not run until you accept. Open a build window and accept, or run `cd ../<repo>-worktrees && claude` once and accept. Keeping repos under a folder you already trust also helps. |
| A build waits for the database lock | `parallel.sh status` shows the owner. A lock whose owner has stopped is taken at once. After 20 minutes the build asks you. `parallel.sh unlock` removes the lock. |
| A command is blocked in a build | The guard blocks remote and destructive commands in build worktrees. Run the command yourself if you need it. |
| A build shows WAITING "interrupted" | Someone pressed Esc in the build window. Type `continue` there. |
| A build shows QUESTION but works | It clears within 60 seconds. If it stays, reply in the build window. |
| Terminal windows do not open (macOS) | Allow your terminal to control Terminal in System Settings → Privacy & Security → Automation, or use `--no-open`. |
| `--vscode` windows do not open | Install the `code` command: in VS Code, Cmd+Shift+P → "Shell Command: Install 'code' command in PATH". |
| The coordinator does not open | Install tmux, or use `--no-tmux`. Attach by hand: `tmux -L kedge attach -t kedge-<repo>`. |

---

## 21. Command reference

### Claude Code commands

```text
/feature-plan <description> [--review | --no-review] [--no-ask]
/feature-build <plan> [--no-regression]
/review-save <plan>
/feature-merge [build-order.md | slug ...]
/code-audit [scope]
/regression-run [filter]
/project-notes [focus]
```

### Installer

```bash
bash ~/kedge/install.sh [--tenant <name>] [--update] [--notes | --no-notes] [--no-egm]
```

### `parallel.sh` (run from the project's main checkout)

```bash
bash .claude/workflow/parallel.sh start <plan> ... [--vscode] [--base <branch>] [--no-open] [--no-tmux] [--no-install] [--force] [--own-db]
bash .claude/workflow/parallel.sh queue <plan> ... [--base <branch>] [--no-open] [--no-tmux] [--no-install] [--force]
bash .claude/workflow/parallel.sh queue-add <id> <plan> ... [--force]
bash .claude/workflow/parallel.sh queue-status
bash .claude/workflow/parallel.sh queue-log <id>
bash .claude/workflow/parallel.sh queue-resume <id> [--no-tmux]
bash .claude/workflow/parallel.sh coordinator
bash .claude/workflow/parallel.sh status
bash .claude/workflow/parallel.sh timings <slug>
bash .claude/workflow/parallel.sh clean <slug> ... | --all [--force]
bash .claude/workflow/parallel.sh unlock
```

### Useful ECC commands (installed with KedgeDev)

| Command | Use |
|---|---|
| `/plan` | Quick plan for a small change, with no plan file |
| `/code-review` | Review your uncommitted changes |
| `/react-review`, `/react-test` | React review; test-first React work (React projects) |
| `/python-review` | Python review (Python projects) |
| `/build-fix` | Fix a broken build |
| `/quality-gate` | Run tests, types, lint and build |
| `/save-session`, `/resume-session` | Pause and continue work across sessions |
| `/learn`, `/instinct-status` | Save a lesson for later sessions; see what was learned |

You can also call agents directly, for example: *"Use the database-reviewer agent on supabase/migrations/<file>.sql"*.

---

## 22. What is in this repository

```
kedge/
├── install.sh              installer: detect the stack, install and prune ECC, add the workflow
├── commands/               feature-plan, feature-build, feature-merge, review-save,
│                           code-audit, project-notes, regression-run
├── workflow/
│   ├── parallel.sh         worktrees, parallel builds and queues
│   ├── queue-runner.sh     runs a queue, one build after another
│   ├── queue-hook.sh       Claude Code hooks: build state, notifications, logs
│   ├── build-hooks.sh      prepares a build worktree (hooks, permissions)
│   ├── coordinator.sh      the coordinator window
│   ├── dblock.sh           local database lock
│   ├── guard.sh            blocks remote and destructive commands in builds
│   ├── deps.sh             fast node_modules copies
│   ├── own-db.sh           a separate local Supabase stack for each build
│   └── lib.sh              shared helpers
├── agents/kedge-scribe.md fast-model helper for regression rows and handoffs
├── stack/                  per-stack commands, written into stack.md
├── audit/                  per-stack audit checklists and libs.txt
└── rules/supabase.md       Supabase conventions (loaded only for Supabase files)
```

### What each detected stack adds

| Detected by | Adds |
|---|---|
| `"react"` in package.json | React skills, react-reviewer, `/react-review`, `/react-test`, React rules, frontend audit checks |
| `vite.config.*` | Vite patterns |
| `tsconfig.json` | typescript-reviewer, TypeScript rules |
| `supabase/config.toml` or `supabase/migrations` | Postgres and migration skills, database-reviewer, Supabase rule, Supabase stage commands and audit checks |
| `pyproject.toml`, `requirements.txt`, `setup.py` or `Pipfile` | Python skills, python-reviewer, `/python-review`, Python rules and audit checks |

Always included: ECC core hooks (session memory and learned instincts, with context injection capped at 4,000 characters), test-first and verification skills, planner, architect, explorer and reviewer agents, security review, and LLM cost patterns.

### Files that KedgeDev writes in a project

| Path | Content |
|---|---|
| `.claude/` | ECC parts, KedgeDev commands, scripts, rules and `stack.md` |
| `docs/features/<slug>/` | `plan.md`, `progress.md`, `handoff.md`, design-review reports |
| `docs/regression/` | The regression suite and run reports |
| `docs/code-review/` | Audit reports |
| `../<repo>-worktrees/` | Build worktrees (removed by `clean`) |
| `<git common dir>/kedge-state/`, `kedge-queue/` | Build state, logs and queues (not committed) |
| `~/.kedge/egm/` | The pinned EGM plugin |

---

## 23. Third-party software

KedgeDev does **not** include third-party code. `install.sh` downloads these projects from their own repositories at install time, pinned to exact commits. Each one stays under its own license.

| Project | License | How KedgeDev uses it |
|---|---|---|
| [ECC (Everything Claude Code)](https://github.com/affaan-m/ECC) | MIT | Downloaded into each project's `.claude/` folder and pruned to the detected stack. |
| [EGM (Elephant-Goldfish Model)](https://github.com/google/elephant-goldfish-model) by Google | Apache 2.0 | Installed as a Claude Code plugin at user level, for design reviews. Skip with `--no-egm`. |

KedgeDev also runs tools that you install yourself, under their own terms: Claude Code, git, Node.js, Python, tmux and the Supabase CLI. KedgeDev is not affiliated with or endorsed by Anthropic, Google or the ECC authors.

---

## 24. License

KedgeDev is released under the [MIT License](LICENSE). Copyright (c) 2026 Antony Marceles.
