#!/usr/bin/env bash
# KedgeDev: prepare a worktree for a tracked build (queue or parallel).
#   [KEDGE_BASE_REF=<branch>] build-hooks.sh <worktree> <slug> <plan> [<queue-id> <queue-dir> <pos> <total>]
# Writes <worktree>/.kedge-queue (identity, diff base, where to log) and merges into
# <worktree>/.claude/settings.local.json:
#   - KedgeDev's Claude Code hooks (notifications, state for the coordinator, and the guard that blocks
#     remote and destructive commands);
#   - the `permissions` rules from the main checkout's .claude/settings.local.json, plus allow rules for
#     the stack's local build commands, so a build does not stop at a permission prompt for each new command.
# Both files are git-excluded.
set -euo pipefail
WT="$1"; SLUG="$2"; PLAN="$3"; QID="${4:-}"; QDIR="${5:-}"; POS="${6:-}"; TOTAL="${7:-}"
MAIN_WT="$(git -C "$WT" worktree list --porcelain | sed -n '1s/^worktree //p')"
COMMON="$(git -C "$WT" rev-parse --path-format=absolute --git-common-dir)"
SDIR="$COMMON/kedge-state"; mkdir -p "$SDIR"
HOOK="$MAIN_WT/.claude/workflow/queue-hook.sh"
GUARD="$MAIN_WT/.claude/workflow/guard.sh"

# Diff base for reviews, regression rows and the handoff: where this branch left its base.
# For a queued build that is the previous plan's branch, so build N reviews only its own feature.
BASE_REF="${KEDGE_BASE_REF:-main}"
BASE_SHA="$(git -C "$WT" merge-base "$BASE_REF" HEAD 2>/dev/null || git -C "$WT" rev-parse HEAD)"

printf 'QID=%q\nSLUG=%q\nPLAN=%q\nQDIR=%q\nPOS=%q\nTOTAL=%q\nSDIR=%q\nWT=%q\nBASE_REF=%q\nBASE_SHA=%q\n' \
  "$QID" "$SLUG" "$PLAN" "$QDIR" "$POS" "$TOTAL" "$SDIR" "$WT" "$BASE_REF" "$BASE_SHA" > "$WT/.kedge-queue"
printf 'running %s started\n' "$(date +%s)" > "$SDIR/$SLUG.state.tmp.$$" && mv "$SDIR/$SLUG.state.tmp.$$" "$SDIR/$SLUG.state"
# A (re)started build has not finished or stopped yet: remove old markers, so later stops notify again.
rm -f "$SDIR/$SLUG.done" "$SDIR/$SLUG.stopped" "$SDIR/$SLUG.interrupt"   # .interrupt: last interruption the coordinator reported
rm -f "$SDIR/$SLUG.finished" "$SDIR/$SLUG.question"   # finish time and open question of an earlier run
[ -f "$SDIR/$SLUG.started" ] || date +%s > "$SDIR/$SLUG.started"   # first start; the coordinator uses it until progress.md has times
[ -n "$QDIR" ] && rm -f "$QDIR/$SLUG.done" "$QDIR/$SLUG.stopped"

STACK_LINE="$(sed -n 's/^- \*\*Detected stack:\*\*//p' "$WT/.claude/workflow/stack.md" 2>/dev/null | head -1 || true)"
mkdir -p "$WT/.claude"
HOOK_PATH="$HOOK" GUARD_PATH="$GUARD" SETTINGS="$WT/.claude/settings.local.json" \
MAIN_SETTINGS="$MAIN_WT/.claude/settings.local.json" STACK="$STACK_LINE" SLUG="$SLUG" python3 - <<'PY'
import json, os
f, hook, guard, slug = os.environ["SETTINGS"], os.environ["HOOK_PATH"], os.environ["GUARD_PATH"], os.environ["SLUG"]
stack = os.environ.get("STACK", "").split()
def load(p):
    try:
        with open(p) as fh:
            return json.load(fh)
    except Exception:
        return {}
d = load(f)

# --- hooks ---
hooks = d.setdefault("hooks", {})
def add(event, cmd, matcher=None):
    entries = hooks.setdefault(event, [])
    for e in entries:
        if any(h.get("command") == cmd for h in e.get("hooks", [])):
            return
    e = {"hooks": [{"type": "command", "command": cmd}]}
    if matcher:
        e["matcher"] = matcher
    entries.append(e)
q = lambda arg: f'bash "{hook}" {arg}'
add("PreToolUse", f'bash "{guard}"', "Bash")
add("PreToolUse", q("question"), "AskUserQuestion")
add("PostToolUse", q("answered"), "AskUserQuestion")
add("PostToolUse", q("activity"))
add("UserPromptSubmit", q("replied"))
add("Notification", q("notification"))
add("Stop", q("stop"))

# --- permissions ---
perms = d.setdefault("permissions", {})
def merge(key, items):
    cur = perms.setdefault(key, [])
    for i in items:
        if i not in cur:
            cur.append(i)
main = load(os.environ["MAIN_SETTINGS"]).get("permissions", {})
for key in ("allow", "deny", "ask"):
    merge(key, main.get(key, []))
if main.get("additionalDirectories"):
    merge("additionalDirectories", main["additionalDirectories"])

allow = ["Bash(git add:*)", "Bash(git commit:*)", "Bash(git status:*)", "Bash(git diff:*)", "Bash(git log:*)",
         "Bash(git show:*)", "Bash(git rev-parse:*)", "Bash(git merge-base:*)", "Bash(git ls-files:*)",
         "Bash(date:*)", "Bash(mkdir -p .kedge-logs)", "Bash(tail:*)",
         "Bash(bash .claude/workflow/dblock.sh status)",
         f"Bash(bash .claude/workflow/own-db.sh sync-config . {slug})"]
locked = []   # commands that run inside the database lock: bash .claude/workflow/dblock.sh run <slug> -- <cmd>
node = ["Bash(npm test:*)", "Bash(npm run test:*)", "Bash(npm run lint:*)", "Bash(npm run build:*)", "Bash(npm run typecheck:*)",
        "Bash(npx vitest:*)", "Bash(npx jest:*)", "Bash(npx tsc:*)", "Bash(npx eslint:*)", "Bash(npx playwright test:*)",
        "Bash(pnpm test:*)", "Bash(pnpm run test:*)", "Bash(pnpm run lint:*)", "Bash(pnpm run build:*)", "Bash(pnpm exec vitest:*)",
        "Bash(yarn test:*)", "Bash(yarn lint:*)", "Bash(yarn build:*)", "Bash(bun test:*)", "Bash(bun run test:*)"]
if os.path.exists(os.path.join(os.path.dirname(os.path.dirname(f)), "package.json")):
    allow += node
    locked += ["npx vitest", "npm test", "npm run test", "pnpm test", "yarn test", "npx jest"]
if "supabase" in stack:
    allow += ["Bash(supabase migration new:*)", "Bash(supabase migration list --local:*)", "Bash(supabase status:*)",
              "Bash(supabase db lint --local:*)", "Bash(deno test:*)", "Bash(deno check:*)", "Bash(deno lint:*)", "Bash(deno fmt:*)"]
    locked += ["supabase migration up", "supabase test db", "supabase gen types typescript --local", "supabase db reset", "deno test"]
if "python" in stack:
    allow += ["Bash(pytest:*)", "Bash(python -m pytest:*)", "Bash(python3 -m pytest:*)", "Bash(uv run pytest:*)",
              "Bash(ruff check:*)", "Bash(mypy:*)", "Bash(pyright:*)"]
    locked += ["pytest", "python -m pytest", "python3 -m pytest"]
allow += [f"Bash(bash .claude/workflow/dblock.sh run {slug} -- {c}:*)" for c in locked]
merge("allow", allow)
merge("deny", ["Bash(git push:*)", "Bash(supabase db push:*)", "Bash(supabase functions deploy:*)", "Bash(supabase secrets:*)",
               "Bash(supabase link:*)", "Bash(supabase stop:*)", "Bash(supabase config push:*)",
               "Bash(supabase migration repair:*)", "Bash(supabase db pull:*)"])

tmp = f + ".tmp"
with open(tmp, "w") as fh:
    json.dump(d, fh, indent=2)
os.replace(tmp, f)
PY
