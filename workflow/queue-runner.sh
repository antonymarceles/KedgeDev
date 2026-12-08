#!/usr/bin/env bash
# KedgeDev queue runner. Started by `parallel.sh queue` / `queue-resume` in a Terminal window:
#   bash .claude/workflow/queue-runner.sh <queue-id>
# Builds the queue's plans one after another. Each plan gets its own worktree and branch,
# stacked on the previous plan's branch (the first on the base branch). Claude Code runs
# interactively in this window, so you answer build questions here; Mac notifications tell
# you when a build waits for you, finishes, stops or crashes. Everything is logged to
# <git common dir>/kedge-queue/<id>/log.md (read it with `parallel.sh queue-log <id>`).
set -uo pipefail
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
kedge_require_git || exit 1

QID="${1:?queue id}"
CLAUDE_BIN="${KEDGE_CLAUDE:-claude}"          # override for tests
ROOT="$(git rev-parse --show-toplevel)" || exit 1
MAIN_WT="$(git worktree list --porcelain | sed -n '1s/^worktree //p')"
cd "$MAIN_WT" || exit 1
COMMON="$(git rev-parse --path-format=absolute --git-common-dir)"
QDIR="$COMMON/kedge-queue/$QID"
[ -d "$QDIR" ] || { echo "No queue $QID."; exit 1; }
REPO="$(basename "$MAIN_WT")"
WT_BASE="$(dirname "$MAIN_WT")/${REPO}-worktrees"
HOOK="$MAIN_WT/.claude/workflow/queue-hook.sh"
BASE="$(cat "$QDIR/base")"
INSTALL="$(cat "$QDIR/install" 2>/dev/null || echo 1)"
# The plan list is read again before each build, so `parallel.sh queue-add` can append plans while the queue runs.
load_plans() { PLANS=(); while IFS= read -r l; do [ -n "$l" ] && PLANS+=("$l"); done < "$QDIR/plans"; TOTAL=${#PLANS[@]}; }
load_plans

ts() { date '+%Y-%m-%d %H:%M:%S'; }
log() { printf '%s  %s\n' "$(ts)" "$*" | tee -a "$QDIR/log.md"; }
notify() { kedge_osa_notify "$1" "$2"; log "NOTIFY [$1] $2"; }   # $1 title, $2 message
fail() { notify "KedgeDev queue STOPPED" "$1"; echo "stopped" > "$QDIR/status"; log "Queue stopped. Fix the cause, then: bash .claude/workflow/parallel.sh queue-resume $QID"; exit 1; }

# One runner per queue. A runner that ends any other way (window closed, killed) marks the queue stopped,
# so `queue` and `queue-resume` do not wait for a runner that is gone.
if [ -f "$QDIR/runner.pid" ] && kill -0 "$(cat "$QDIR/runner.pid" 2>/dev/null)" 2>/dev/null \
   && [ "$(cat "$QDIR/runner.pid")" != "$$" ]; then
  echo "Queue $QID already has a runner (PID $(cat "$QDIR/runner.pid"))."; exit 1
fi
echo "$$" > "$QDIR/runner.pid"
on_exit() {
  if [ "$(cat "$QDIR/status" 2>/dev/null)" = running ]; then
    echo "stopped" > "$QDIR/status"
    notify "KedgeDev queue STOPPED" "The queue runner ended (window closed or process killed). Resume: parallel.sh queue-resume $QID"
  fi
  [ "$(cat "$QDIR/runner.pid" 2>/dev/null)" = "$$" ] && rm -f "$QDIR/runner.pid"
}
trap on_exit EXIT
trap 'exit 129' HUP
trap 'exit 143' TERM

echo "running" > "$QDIR/status"
START="$(cat "$QDIR/state" 2>/dev/null || echo 0)"
log "Queue $QID running in this window: plan $((START + 1)) to $TOTAL of $TOTAL (base $BASE)."

mkdir -p "$WT_BASE"
SDIR="$COMMON/kedge-state"; mkdir -p "$SDIR"

# In tmux, store this window's id (the coordinator and queue-resume find the window by id, because
# the runner renames it to the current build), and name the window after the build it runs.
WIN_ID=""
if [ -n "${TMUX_PANE:-}" ] && command -v tmux >/dev/null 2>&1; then
  WIN_ID="$($TMUXL display-message -p -t "$TMUX_PANE" '#{window_id}' 2>/dev/null || true)"
  [ -n "$WIN_ID" ] && echo "$WIN_ID" > "$QDIR/window"
fi
name_window() {  # $1 = slug
  [ -n "$WIN_ID" ] || return 0
  $TMUXL rename-window -t "$WIN_ID" "q${QID##*-}:$1" 2>/dev/null || true
  $TMUXL set-option -w -t "$WIN_ID" automatic-rename off >/dev/null 2>&1 || true
}

i=$START
while :; do
  load_plans
  [ "$i" -lt "$TOTAL" ] || break
  plan="${PLANS[$i]}"; slug="$(basename "$(dirname "$plan")")"
  wt="$WT_BASE/$slug"; br="feat/$slug"; pos=$((i + 1))
  if [ "$i" -eq 0 ]; then prev="$BASE"; else prev="feat/$(basename "$(dirname "${PLANS[$((i - 1))]}")")"; fi

  log "▶ [$pos/$TOTAL] $slug: starting (branch $br on top of $prev)"
  name_window "$slug"
  if [ -d "$wt" ]; then
    log "  worktree exists, resuming in it"
  elif git rev-parse --verify -q "$br" >/dev/null; then
    git worktree add -q "$wt" "$br" || fail "$slug: could not add worktree for existing branch $br"
  else
    git rev-parse --verify -q "$prev" >/dev/null || fail "$slug: base branch $prev not found"
    git worktree add -q -b "$br" "$wt" "$prev" || fail "$slug: could not create worktree from $prev"
  fi
  # A plan added with queue-add (or committed after the queue started) is on the base branch but not on the
  # previous plan's branch. Bring its folder in from the base branch, so /feature-build can read it.
  if ! git -C "$wt" cat-file -e "HEAD:$plan" 2>/dev/null; then
    git -C "$wt" checkout "$BASE" -- "$(dirname "$plan")" \
      && git -C "$wt" commit -q --no-verify -m "docs(plans): add $slug plan (from $BASE)" -- "$(dirname "$plan")" \
      || fail "$slug: the plan is not on $prev and could not be copied from $BASE"
    log "  plan folder copied from $BASE into $br (it was not on $prev)"
  fi
  kedge_copy_env "$MAIN_WT" "$wt" >/dev/null     # allowed env files only; never overwrites the build's edits
  KEDGE_BASE_REF="$prev" bash "$MAIN_WT/.claude/workflow/build-hooks.sh" "$wt" "$slug" "$plan" "$QID" "$QDIR" "$pos" "$TOTAL" \
    || fail "$slug: could not write Claude Code hooks (python3 needed)"

  prog="$wt/$(dirname "$plan")/progress.md"
  if [ -f "$prog" ] && grep -qE "$KEDGE_DONE_RE" "$prog"; then
    log "  already finished earlier (progress.md says QUEUE: done), moving on"
    printf 'done %s\n' "$(date +%s)" > "$SDIR/$slug.state"; touch "$QDIR/$slug.done"
    [ -f "$SDIR/$slug.finished" ] || { if stat --version >/dev/null 2>&1; then stat -c %Y "$prog"; else stat -f %m "$prog"; fi; } > "$SDIR/$slug.finished" 2>/dev/null || true
    i=$((i + 1)); echo "$i" > "$QDIR/state"; continue
  fi
  if [ "$INSTALL" = 1 ] && [ ! -d "$wt/node_modules" ] && [ -f "$wt/package.json" ]; then
    src="$MAIN_WT"   # clone from the previous queued worktree when it has node_modules (closest lockfile)
    if [ "$i" -gt 0 ]; then
      pwt="$WT_BASE/$(basename "$(dirname "${PLANS[$((i - 1))]}")")"
      [ -d "$pwt/node_modules" ] && src="$pwt"
    fi
    log "  installing dependencies (from $(basename "$src"))"
    bash "$MAIN_WT/.claude/workflow/deps.sh" "$src" "$wt"
    [ -f "$wt/.kedge-install.failed" ] && log "  warn: dependency install failed, see $wt/.kedge-install.log"
  fi

  rm -f "$QDIR/$slug.done" "$QDIR/$slug.stopped" "$QDIR/$slug.pid"
  if [ -f "$prog" ] && grep -qE "$KEDGE_STOP_RE" "$prog"; then   # resuming after a stop: clear the old stop line
    grep -vE "$KEDGE_STOP_RE" "$prog" > "$prog.tmp"; mv "$prog.tmp" "$prog"
    log "  cleared the earlier 'QUEUE: stopped' line from progress.md (resuming)"
  fi
  echo
  echo "────────────────────────────────────────────────────────────────────"
  echo " KedgeDev queue $QID — build $pos of $TOTAL: $slug"
  echo " Answer this build's questions here. You'll get a Mac notification when it waits for you."
  echo "────────────────────────────────────────────────────────────────────"

  # Watcher: once the build has written its done/stopped marker, give it a moment, then end the session.
  (
    while :; do
      sleep "${KEDGE_QUEUE_POLL:-5}"
      pid="$(cat "$QDIR/$slug.pid" 2>/dev/null || true)"
      [ -n "$pid" ] || continue
      kill -0 "$pid" 2>/dev/null || exit 0
      if [ -f "$QDIR/$slug.done" ] || [ -f "$QDIR/$slug.stopped" ]; then
        sleep "${KEDGE_QUEUE_GRACE:-15}"
        kill -TERM "$pid" 2>/dev/null; sleep "${KEDGE_QUEUE_POLL:-5}"; kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null
        exit 0
      fi
    done
  ) &
  WATCHER=$!

  ( cd "$wt" && sh -c 'echo $$ > "$1"; shift; exec "$@"' sh "$QDIR/$slug.pid" \
      "$CLAUDE_BIN" --model sonnet "/feature-build $plan --queued" )
  kill "$WATCHER" 2>/dev/null; wait "$WATCHER" 2>/dev/null

  # Final sync of progress lines (the Stop hook may not have run after the last line).
  ( cd "$wt" && bash "$HOOK" sync </dev/null >/dev/null 2>&1 ) || true

  if [ -f "$QDIR/$slug.done" ] || { [ -f "$prog" ] && grep -qE "$KEDGE_DONE_RE" "$prog"; }; then
    hand="$wt/$(dirname "$plan")/handoff.md"
    log "✔ [$pos/$TOTAL] $slug: build finished. Handoff: $hand"
    bash "$MAIN_WT/.claude/workflow/parallel.sh" timings "$slug" 2>/dev/null | sed 's/^/  timings: /' | tee -a "$QDIR/log.md" >/dev/null || true
    load_plans   # plans added while this build ran count for "next"
    notify "KedgeDev queue: $slug done ($pos/$TOTAL)" "Build finished. $([ $pos -lt $TOTAL ] && echo "Starting the next build." || echo "That was the last one.")"
    i=$((i + 1)); echo "$i" > "$QDIR/state"
  elif [ -f "$QDIR/$slug.stopped" ]; then
    fail "$slug ($pos/$TOTAL) stopped: $(cat "$QDIR/$slug.stopped")"
  elif [ -f "$prog" ] && grep -qE "$KEDGE_STOP_RE" "$prog"; then
    fail "$slug ($pos/$TOTAL) stopped: $(grep -E "$KEDGE_STOP_RE" "$prog" | tail -1 | sed -E 's/^[-*[:space:]]*QUEUE: stopped[[:space:]:—-]*//')"
  else
    fail "$slug ($pos/$TOTAL): Claude exited before the build finished (crash, or the session was closed). Its work so far is committed in $br; resume to continue from progress.md."
  fi
done

echo "done" > "$QDIR/status"
rm -f "$QDIR/runner.pid"
load_plans
if [ "$i" -lt "$TOTAL" ]; then   # queue-add appended a plan in the moment the queue finished
  notify "KedgeDev queue $QID" "Plans were added as the queue finished. Run: parallel.sh queue-resume $QID"
  exit 0
fi
log "■ Queue $QID complete: $TOTAL build(s) finished. Next: /feature-merge in the main checkout (merges them in order), then deploy in order."
notify "KedgeDev queue complete" "All $TOTAL builds finished. Next: /feature-merge, then deploy in order."
