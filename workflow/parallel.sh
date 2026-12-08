#!/usr/bin/env bash
# KedgeDev parallel builds: one git worktree + branch + window per approved plan.
# Run from the main checkout of the repo:
#   bash .claude/workflow/parallel.sh start <plan.md> [<plan.md> ...] [--vscode] [--base <branch>] [--no-open] [--no-install] [--force] [--own-db]
#     --own-db: each build gets its own local Supabase (shifted ports), so several database plans can build at once
#     with tmux: builds run in background tmux windows, and ONE coordinator window opens (--no-tmux: a Terminal window per plan)
#   bash .claude/workflow/parallel.sh status
#   bash .claude/workflow/parallel.sh clean <slug> [<slug> ...] | --all  [--force]
#     --all cleans only builds whose branch is merged; a running build is skipped; --force overrides both
#   bash .claude/workflow/parallel.sh unlock        # show the local-DB lock owner; remove the lock (asks if the owner still runs)
#   bash .claude/workflow/parallel.sh queue <plan.md> [<plan.md> ...] [--base <branch>] [--no-open] [--no-install] [--force]
#     builds the plans one after another in ONE window, each stacked on the previous plan's branch;
#     Mac notifications when a build waits for you, finishes, stops or crashes; every step logged
#     several queues can run at once; only one of them (or one parallel build) may have Data layer changes
#   bash .claude/workflow/parallel.sh queue-add <id> <plan.md> [<plan.md> ...] [--force]   # add plans to the end of a queue
#   bash .claude/workflow/parallel.sh queue-status | queue-log <id> | queue-resume <id> [--no-tmux]
#   bash .claude/workflow/parallel.sh coordinator    # open the one window that watches every build (tmux)
#   bash .claude/workflow/parallel.sh timings <slug> # how long each stage took, and how long it waited for you
set -euo pipefail

usage() { sed -n '2,18p' "$0"; exit "${1:-0}"; }
[ $# -ge 1 ] || usage 1
CMD="$1"; shift
case "$CMD" in -h|--help) usage 0 ;; esac

WF="$(cd "$(dirname "$0")" && pwd)"
# shellcheck disable=SC1091
. "$WF/lib.sh"
kedge_require_git || exit 1

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "Not in a git repo."; exit 1; }
MAIN_WT="$(git worktree list --porcelain | sed -n '1s/^worktree //p')"
[ "$ROOT" = "$MAIN_WT" ] || { echo "Run this from the main checkout ($MAIN_WT), not from a worktree."; exit 1; }
cd "$ROOT"
REPO="$(basename "$ROOT")"
WT_BASE="$(dirname "$ROOT")/${REPO}-worktrees"
COMMON="$(git rev-parse --path-format=absolute --git-common-dir)"
LOCK="$COMMON/kedge-db.lock"
QROOT="$COMMON/kedge-queue"
SDIR="$COMMON/kedge-state"
SESSION="$(kedge_session_name "$REPO")"

need_value() { [ "$2" -ge 2 ] || { echo "$1 needs a value."; exit 1; }; }

section_has_content() {  # $1 = section heading text; reads the plan on stdin. Heading match ignores case and trailing spaces.
  awk -v h="$(printf '%s' "## $1" | tr '[:upper:]' '[:lower:]')" '
    { line=$0; sub(/[ \t\r]+$/, "", line) }
    tolower(line)==h {on=1; next}
    on && /^##[ \t]/ {exit}
    on && NF {gsub(/^[ \t>*-]+|[ \t\r]+$/,""); l=tolower($0); if (l!="" && l !~ /^none([^a-z0-9]|$)/ && l !~ /^n\/a([^a-z0-9]|$)/ && $0 !~ /^\(.*\)$/) found=1}
    END {exit found?0:1}'
}
plan_at_base() { git show "$BASE:$1" 2>/dev/null; }   # plans are checked as committed on the base branch, not as in the work tree

worktrees() {  # prints "<path> <branch>" for KedgeDev worktrees
  git worktree list --porcelain | awk -v base="$WT_BASE/" '
    /^worktree /{p=substr($0,10)} /^branch /{b=substr($0,8); sub("refs/heads/","",b); if (index(p,base)==1) print p, b}'
}

use_tmux() { [ "${NO_TMUX:-0}" = 0 ] && command -v tmux >/dev/null 2>&1; }
ensure_session() {
  if ! $TMUXL has-session -t "=$SESSION" 2>/dev/null; then
    $TMUXL new-session -d -s "$SESSION" -n coordinator -c "$ROOT" "bash .claude/workflow/coordinator.sh"
    # KedgeDev's own tmux server: keep a finished build's window open (set before any build window exists,
    # so a build that exits at once still leaves its output, and no per-window option can fail).
    $TMUXL set-option -wg remain-on-exit on >/dev/null 2>&1 || true
    $TMUXL set-option -t "$SESSION" mouse on >/dev/null 2>&1 || true
    $TMUXL set-option -t "$SESSION" status-right " Ctrl-b 0: coordinator  Ctrl-b d: hide " >/dev/null 2>&1 || true
    $TMUXL set-option -t "$SESSION" status-right-length 60 >/dev/null 2>&1 || true
  elif ! $TMUXL list-windows -t "=$SESSION" -F '#W' | grep -qx coordinator; then
    $TMUXL new-window -d -t "=$SESSION" -n coordinator -c "$ROOT" "bash .claude/workflow/coordinator.sh"
  fi
}
has_window() { $TMUXL list-windows -t "=$SESSION" -F '#W' 2>/dev/null | grep -qxF "$1"; }
window_alive() { $TMUXL list-panes -t "=$SESSION:=$1" -F '#{pane_dead}' 2>/dev/null | grep -qx 0; }
open_view() {  # show the coordinator: attach in a new Terminal window unless a client is already attached
  if [ -n "$($TMUXL list-clients -t "=$SESSION" 2>/dev/null)" ]; then
    echo "The coordinator window is already open (Ctrl-b 0 in it shows the overview)."; return
  fi
  if command -v osascript >/dev/null 2>&1; then
    osascript -e "tell application \"Terminal\" to do script \"tmux -L kedge attach -t '=$SESSION'\"" -e 'tell application "Terminal" to activate' >/dev/null
    echo "Opened the coordinator window. Builds run in the background; type a build's number and press Enter there to answer it."
  else
    echo "Open the coordinator with: tmux -L kedge attach -t '=$SESSION'"
  fi
}
open_questions_gate() {  # $1 plan; refuse if its "## Open questions" section lists anything
  if section_has_content "Open questions" <<<"$(plan_at_base "$1")" && [ "${FORCE:-0}" = 0 ]; then
    echo "Plan $1 still has open questions (## Open questions). Record the answers under ## Decisions, set Open questions to None, commit, then retry (or use --force)."
    exit 1
  fi
}
check_plan() {  # $1 plan: committed, approved, design review and open questions gates
  [ -f "$1" ] || { echo "Plan not found: $1"; exit 1; }
  git cat-file -e "$BASE:$1" 2>/dev/null || { echo "Plan $1 is not committed on $BASE. Commit approved plans to $BASE first."; exit 1; }
  local text; text="$(plan_at_base "$1")"
  grep -q "^Status: approved" <<<"$text" || { echo "Plan $1 is not approved on $BASE (needs 'Status: approved')."; exit 1; }
  if grep -qE "^Status: required" <<<"$text" && [ "$FORCE" = 0 ]; then
    echo "Plan $1 still needs its design review (Design review: required). Run /egm:egm-review, /egm:egm-resolve and /review-save, commit, then retry (or use --force)."; exit 1
  fi
  open_questions_gate "$1"
}
runner_alive() { local pid; pid="$(cat "$1/runner.pid" 2>/dev/null || true)"; [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; }
queue_starting() {  # $1 queue dir: created or resumed in the last 2 minutes, runner not started yet
  case "$(cat "$1/status" 2>/dev/null)" in queued|resumed) ;; *) return 1 ;; esac
  local m; if stat --version >/dev/null 2>&1; then m="$(stat -c %Y "$1/status")"; else m="$(stat -f %m "$1/status")"; fi
  [ $(( $(date +%s) - m )) -lt 120 ]
}
plan_has_data() {  # $1 ref, $2 plan: true when the plan (as on that ref) has Data layer changes
  section_has_content "Data layer changes" <<<"$(git show "$1:$2" 2>/dev/null)"
}
queue_has_data() {  # $1 queue dir: prints 1 when one of its plans has Data layer changes (older queues: worked out from the plans)
  if [ -f "$1/data" ]; then cat "$1/data"; return; fi
  local b p; b="$(cat "$1/base" 2>/dev/null || echo main)"
  while IFS= read -r p; do [ -n "$p" ] && plan_has_data "$b" "$p" && { echo 1; return; }; done < "$1/plans"
  echo 0
}
running_data_builds() {  # $1 queue id to leave out (optional). Prints the running builds that change the SHARED local
  # database: queues with a data plan ("queue <id>") and parallel builds without --own-db ("build <slug>").
  local d q wt SLUG PLAN QID st
  if [ -d "$QROOT" ]; then
    for d in "$QROOT"/*/; do
      [ -d "$d" ] || continue; q="$(basename "$d")"
      [ "$q" = "${1:-}" ] && continue
      runner_alive "$d" || queue_starting "$d" || continue
      [ "$(queue_has_data "$d")" = 1 ] && echo "queue $q"
    done
  fi
  for wt in "$WT_BASE"/*/; do
    [ -f "$wt/.kedge-queue" ] && [ ! -f "$wt/.kedge-own-db" ] || continue
    SLUG=""; PLAN=""; QID=""
    # shellcheck disable=SC1090
    . "$wt/.kedge-queue"
    [ -n "$SLUG" ] && [ -z "$QID" ] || continue
    st="$(awk 'NR==1{print $1}' "$SDIR/$SLUG.state" 2>/dev/null || true)"
    case "$st" in running|question|waiting|idle) ;; *) continue ;; esac
    [ -f "$SDIR/$SLUG.done" ] && continue
    section_has_content "Data layer changes" < "$wt/$PLAN" 2>/dev/null && echo "build $SLUG"
  done
  return 0
}
osa_run() {  # open a Terminal window running $1
  local as; as="$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"
  osascript -e "tell application \"Terminal\" to do script \"$as\"" -e 'tell application "Terminal" to activate' >/dev/null
}

case "$CMD" in
start)
  BASE="main"; OPEN=1; MODE=terminal; INSTALL=1; FORCE=0; PLANS=""; NO_TMUX=0; OWN_DB=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --own-db) OWN_DB=1; shift ;;
      --base) need_value --base $#; BASE="$2"; shift 2 ;;
      --no-open) OPEN=0; shift ;;
      --no-tmux) NO_TMUX=1; shift ;;
      --terminal) MODE=terminal; shift ;;
      --vscode) MODE=vscode; shift ;;
      --no-install) INSTALL=0; shift ;;
      --force) FORCE=1; shift ;;
      -*) echo "Unknown option $1"; usage 1 ;;
      *) PLANS="$PLANS $1"; shift ;;
    esac
  done
  [ -n "$PLANS" ] || { echo "Give at least one plan path."; exit 1; }
  git rev-parse --verify -q "$BASE" >/dev/null || { echo "Base branch '$BASE' not found."; exit 1; }
  [ -z "$(git status --porcelain)" ] || { echo "Commit or stash changes in the main checkout first."; exit 1; }

  DATA_PLANS=""
  for p in $PLANS; do
    check_plan "$p"
    if section_has_content "Data layer changes" <<<"$(plan_at_base "$p")"; then DATA_PLANS="$DATA_PLANS $p"; fi
  done
  NDATA=$(echo $DATA_PLANS | wc -w | tr -d ' ')
  if [ "$NDATA" -gt 1 ] && [ $FORCE = 0 ] && [ $OWN_DB = 0 ]; then
    echo "More than one plan has Data layer changes:$DATA_PLANS"
    echo "They'd share one local database and their migrations/types would conflict. Build them in separate waves, give each its own database with --own-db, or re-run with --force."
    exit 1
  fi
  if [ "$NDATA" -gt 0 ] && [ $FORCE = 0 ] && [ $OWN_DB = 0 ]; then
    OTHERS="$(running_data_builds | while read -r kind name; do
      [ "$kind" = build ] && case " $PLANS " in *"/$name/plan.md "*) continue ;; esac; echo "$kind $name"; done)"
    if [ -n "$OTHERS" ]; then
      echo "These plans have Data layer changes:$DATA_PLANS"
      echo "These running builds also change the shared local database:"
      echo "$OTHERS" | sed 's/^/  /'
      echo "Their migrations and types would conflict. Wait for them, add the plans to the queue with queue-add, give each build its own database with --own-db, or re-run with --force."
      exit 1
    fi
  fi

  mkdir -p "$WT_BASE"
  kedge_git_exclude "$COMMON"
  ENVLIST="$(kedge_env_files)"
  CREATED=""
  for p in $PLANS; do
    slug="$(basename "$(dirname "$p")")"; wt="$WT_BASE/$slug"; br="feat/$slug"
    if [ -d "$wt" ]; then echo "• $slug: worktree exists, reusing"; CREATED="$CREATED $slug"
      kedge_copy_env "$ROOT" "$wt" >/dev/null
      KEDGE_BASE_REF="$BASE" bash "$WF/build-hooks.sh" "$wt" "$slug" "$p" >/dev/null 2>&1 || true; continue; fi
    if git rev-parse --verify -q "$br" >/dev/null; then git worktree add -q "$wt" "$br"
    else git worktree add -q -b "$br" "$wt" "$BASE"; fi
    kedge_copy_env "$ROOT" "$wt" >/dev/null
    echo "• $slug: $wt ($br)"
    CREATED="$CREATED $slug"
    KEDGE_BASE_REF="$BASE" bash "$WF/build-hooks.sh" "$wt" "$slug" "$p" >/dev/null 2>&1 \
      || echo "  warn: could not write KedgeDev hooks for $slug (python3 needed); notifications and the command guard are off for it"
  done

  if [ $INSTALL = 1 ]; then
    SRC="$ROOT"; FIRST=""
    if [ -f "$ROOT/package.json" ] && [ ! -d "$ROOT/node_modules" ]; then
      FIRST="$(echo $CREATED | awk '{print $1}')"
      echo "The main checkout has no node_modules: installing in $FIRST first, then cloning it to the others..."
      bash "$WF/deps.sh" "$ROOT" "$WT_BASE/$FIRST" || true
      [ -d "$WT_BASE/$FIRST/node_modules" ] && SRC="$WT_BASE/$FIRST"
    else
      echo "Installing dependencies in each worktree (cloned from the main checkout where possible)..."
    fi
    for slug in $CREATED; do [ "$slug" = "$FIRST" ] || bash "$WF/deps.sh" "$SRC" "$WT_BASE/$slug" & done
    wait || true
    for slug in $CREATED; do
      [ -f "$WT_BASE/$slug/.kedge-install.failed" ] && echo "  warn: dependency install failed in $slug, see $WT_BASE/$slug/.kedge-install.log"
    done
  fi
  if [ $OWN_DB = 1 ]; then
    echo "Starting one local Supabase per build, in parallel..."
    PIDS=""; OD_FAIL=0
    for slug in $CREATED; do
      ( set -o pipefail; bash "$WF/own-db.sh" setup "$WT_BASE/$slug" "$slug" $ENVLIST 2>&1 | sed "s/^/  [$slug] /" ) &
      PIDS="$PIDS $!"
    done
    for pid in $PIDS; do wait "$pid" || OD_FAIL=1; done
    [ $OD_FAIL = 0 ] || { echo "An own database did not start (see the lines above). Fix it, then re-run the same start command."; exit 1; }
  fi

  echo
  if [ $MODE = terminal ] && use_tmux; then
    ensure_session
    for p in $PLANS; do
      slug="$(basename "$(dirname "$p")")"
      if has_window "$slug"; then echo "  [$slug] already has a window in the coordinator"; continue; fi
      $TMUXL new-window -d -t "=$SESSION" -n "$slug" -c "$WT_BASE/$slug" "${KEDGE_CLAUDE:-claude} --model sonnet $(printf %q "/feature-build $p")"
      $TMUXL set-option -w -t "=$SESSION:=$slug" remain-on-exit on >/dev/null 2>&1 || true
      echo "  [$slug] building in the background (window $slug)"
    done
    [ $OPEN = 1 ] && open_view || echo "Open the coordinator with: bash .claude/workflow/parallel.sh coordinator"
  elif [ $OPEN = 1 ] && [ $MODE = terminal ] && command -v osascript >/dev/null 2>&1; then
    for p in $PLANS; do
      slug="$(basename "$(dirname "$p")")"
      osa_run "cd $(printf %q "$WT_BASE/$slug") && claude --model sonnet $(printf %q "/feature-build $p")"
      echo "  [$slug] Terminal window opened, Claude Code running /feature-build $p"
    done
    echo "Answer each window's questions there. If a window shows Claude without the build started, type: /feature-build <plan path>"
  else
    if [ $OPEN = 1 ] && [ $MODE = vscode ] && command -v code >/dev/null 2>&1; then
      for slug in $CREATED; do code -n "$WT_BASE/$slug"; done
      echo "Next, in each VS Code window's Claude Code panel:"
    elif [ $OPEN = 1 ] && [ $MODE = vscode ]; then
      echo "(VS Code 'code' command not found: install it via Cmd+Shift+P → 'Shell Command: Install code command in PATH', or drop --vscode to use Terminal windows.)"
      echo "Next, in a separate terminal for each worktree:"
    else
      [ $MODE = terminal ] && [ $OPEN = 1 ] && echo "(Couldn't open Terminal windows automatically (macOS only); run these yourself, or use --vscode.)"
      echo "Next, in a separate terminal for each worktree:"
    fi
    for p in $PLANS; do slug="$(basename "$(dirname "$p")")"; echo "  [$slug]  cd $(printf %q "$WT_BASE/$slug") && claude --model sonnet \"/feature-build $p\""; done
  fi
  echo "Check progress: bash .claude/workflow/parallel.sh status   Merge when done: /feature-merge"
  ;;

queue)
  BASE="main"; OPEN=1; INSTALL=1; FORCE=0; PLANS=""; NO_TMUX=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --base) need_value --base $#; BASE="$2"; shift 2 ;;
      --no-open) OPEN=0; shift ;;
      --no-tmux) NO_TMUX=1; shift ;;
      --no-install) INSTALL=0; shift ;;
      --force) FORCE=1; shift ;;
      -*) echo "Unknown option $1"; usage 1 ;;
      *) PLANS="$PLANS $1"; shift ;;
    esac
  done
  [ -n "$PLANS" ] || { echo "Give the plans to queue, in build order."; exit 1; }
  command -v python3 >/dev/null 2>&1 || { echo "The queue needs python3 (to write Claude Code hooks)."; exit 1; }
  git rev-parse --verify -q "$BASE" >/dev/null || { echo "Base branch '$BASE' not found."; exit 1; }
  [ -z "$(git status --porcelain)" ] || { echo "Commit or stash changes in the main checkout first."; exit 1; }
  NEWDATA=0
  for p in $PLANS; do
    check_plan "$p"
    [ -d "$WT_BASE/$(basename "$(dirname "$p")")" ] && { echo "A worktree for $(basename "$(dirname "$p")") already exists. Finish or clean that build first."; exit 1; }
    plan_has_data "$BASE" "$p" && NEWDATA=1
  done
  if [ -d "$QROOT" ]; then
    for d in "$QROOT"/*/; do
      [ -f "$d/status" ] && [ "$(cat "$d/status")" = running ] || continue
      runner_alive "$d" && continue
      echo "stopped" > "$d/status"; echo "Note: queue $(basename "$d") said 'running', but its runner is gone. Marked it stopped (resume it with queue-resume)."
    done
  fi
  # Several queues can run at once, but only one of them (or one parallel build) may change the shared local database.
  if [ $NEWDATA = 1 ] && [ $FORCE = 0 ]; then
    OTHERS="$(running_data_builds)"
    if [ -n "$OTHERS" ]; then
      echo "This queue has plans with Data layer changes, and these running builds also change the shared local database:"
      echo "$OTHERS" | sed 's/^/  /'
      echo "Their migrations and types would conflict. Wait for them, add the plans to the running queue with"
      echo "  bash .claude/workflow/parallel.sh queue-add <id> <plan.md> ...,"
      echo "or re-run with --force."
      exit 1
    fi
  fi
  QID="$(date +%Y%m%d-%H%M%S)"; while [ -e "$QROOT/$QID" ]; do sleep 1; QID="$(date +%Y%m%d-%H%M%S)"; done
  QDIR="$QROOT/$QID"; mkdir -p "$QDIR"
  for p in $PLANS; do echo "$p" >> "$QDIR/plans"; done
  echo "$BASE" > "$QDIR/base"; echo "$INSTALL" > "$QDIR/install"; echo 0 > "$QDIR/state"; echo "queued" > "$QDIR/status"
  echo "$NEWDATA" > "$QDIR/data"
  { echo "# KedgeDev queue $QID"; echo "Base: $BASE"; echo "Plans, in order:"; n=0; for p in $PLANS; do n=$((n+1)); echo "  $n. $p"; done; echo; } > "$QDIR/log.md"
  kedge_git_exclude "$COMMON"
  echo "Queue $QID: $(echo $PLANS | wc -w | tr -d ' ') plan(s), each stacked on the previous one's branch, starting from $BASE$( [ $NEWDATA = 1 ] && echo " (data lane: uses the shared local database)" || echo " (app lane: no Data layer changes)")."
  RUN="cd $(printf %q "$ROOT") && bash .claude/workflow/queue-runner.sh $QID"
  if use_tmux; then
    ensure_session
    $TMUXL new-window -d -t "=$SESSION" -n "q-$QID" -c "$ROOT" "bash .claude/workflow/queue-runner.sh $QID"
    $TMUXL set-option -w -t "=$SESSION:=q-$QID" remain-on-exit on >/dev/null 2>&1 || true
    echo "The queue runs in the background (window q-$QID)."
    [ $OPEN = 1 ] && open_view || echo "Open the coordinator with: bash .claude/workflow/parallel.sh coordinator"
  elif [ $OPEN = 1 ] && command -v osascript >/dev/null 2>&1; then
    osa_run "$RUN"
    echo "Opened a Terminal window running the queue. Answer build questions there; Mac notifications will tell you when it waits, finishes or stops."
  else
    echo "Run this in its own terminal: $RUN"
  fi
  echo "Log: bash .claude/workflow/parallel.sh queue-log $QID     Status: bash .claude/workflow/parallel.sh queue-status"
  ;;

queue-add)
  QARG=""; FORCE=0; PLANS=""
  for a in "$@"; do case "$a" in --force) FORCE=1 ;; -*) echo "Unknown option $a"; exit 1 ;; *) if [ -z "$QARG" ]; then QARG="$a"; else PLANS="$PLANS $a"; fi ;; esac; done
  [ -n "$QARG" ] && [ -n "$PLANS" ] || { echo "Usage: parallel.sh queue-add <queue id> <plan.md> [<plan.md> ...] (see queue-status for ids)"; exit 1; }
  QDIR="$QROOT/$QARG"; [ -d "$QDIR" ] || { echo "No queue $QARG."; exit 1; }
  BASE="$(cat "$QDIR/base")"
  LAST="$(basename "$(dirname "$(grep . "$QDIR/plans" | tail -1)")")"
  if [ "$(cat "$QDIR/status" 2>/dev/null)" = done ] && ! runner_alive "$QDIR"; then
    echo "Queue $QARG is complete. Start a new queue on top of its last branch instead:"
    echo "  bash .claude/workflow/parallel.sh queue --base feat/$LAST$PLANS"; exit 1
  fi
  NEWDATA=0
  for p in $PLANS; do
    check_plan "$p"
    grep -qxF "$p" "$QDIR/plans" && { echo "$p is already in queue $QARG."; exit 1; }
    [ -d "$WT_BASE/$(basename "$(dirname "$p")")" ] && { echo "A worktree for $(basename "$(dirname "$p")") already exists. Finish or clean that build first."; exit 1; }
    plan_has_data "$BASE" "$p" && NEWDATA=1
  done
  if [ $NEWDATA = 1 ] && [ "$(queue_has_data "$QDIR")" != 1 ] && [ $FORCE = 0 ]; then
    OTHERS="$(running_data_builds "$QARG")"
    if [ -n "$OTHERS" ]; then
      echo "The plans have Data layer changes, and these running builds also change the shared local database:"
      echo "$OTHERS" | sed 's/^/  /'
      echo "Add the plans to that queue instead, wait, or re-run with --force."; exit 1
    fi
  fi
  [ "$(queue_has_data "$QDIR")" = 1 ] || echo "$NEWDATA" > "$QDIR/data"
  { cat "$QDIR/plans"; for p in $PLANS; do echo "$p"; done; } > "$QDIR/plans.tmp" && mv -f "$QDIR/plans.tmp" "$QDIR/plans"
  { printf '%s  Added by user:' "$(date '+%Y-%m-%d %H:%M:%S')"; for p in $PLANS; do printf ' %s' "$p"; done; echo; } >> "$QDIR/log.md"
  echo "Added $(echo $PLANS | wc -w | tr -d ' ') plan(s) to queue $QARG. They build after $LAST, each stacked on the previous plan's branch."
  if runner_alive "$QDIR" || queue_starting "$QDIR"; then echo "The queue is running: it picks them up when it gets to them."
  else echo "The queue is not running ($(cat "$QDIR/status" 2>/dev/null || echo unknown)). Start it again with: bash .claude/workflow/parallel.sh queue-resume $QARG"; fi
  ;;

queue-status)
  [ -d "$QROOT" ] && [ -n "$(ls -A "$QROOT" 2>/dev/null)" ] || { echo "No queues."; exit 0; }
  for d in "$QROOT"/*/; do
    q="$(basename "$d")"; total="$(grep -c . "$d/plans")"; st="$(cat "$d/state" 2>/dev/null || echo 0)"
    qs="$(cat "$d/status" 2>/dev/null || echo unknown)"
    [ "$qs" = running ] && ! runner_alive "$d" && qs="running? (runner is gone: resume with queue-resume $q)"
    echo "Queue $q: $qs, $st of $total finished, $( [ "$(queue_has_data "$d")" = 1 ] && echo "data lane" || echo "app lane")"
    n=0; while IFS= read -r p; do n=$((n+1)); slug="$(basename "$(dirname "$p")")"
      if [ $n -le "$st" ]; then m="done"; elif [ -f "$d/$slug.stopped" ]; then m="STOPPED: $(cat "$d/$slug.stopped")"; elif [ $n -eq $((st+1)) ]; then m="current"; else m="waiting"; fi
      printf '  %d. %-34s %s\n' "$n" "$slug" "$m"; done < "$d/plans"
    echo "  last log lines:"; tail -n 3 "$d/log.md" | sed 's/^/    /'
  done
  ;;

queue-log)
  [ $# -ge 1 ] || { ls "$QROOT" 2>/dev/null || echo "No queues."; exit 0; }
  [ -f "$QROOT/$1/log.md" ] || { echo "No queue $1."; exit 1; }
  cat "$QROOT/$1/log.md"
  ;;

queue-resume)
  QARG=""; NO_TMUX=0
  for a in "$@"; do case "$a" in --no-tmux) NO_TMUX=1 ;; -*) echo "Unknown option $a"; exit 1 ;; *) QARG="$a" ;; esac; done
  [ -n "$QARG" ] || { echo "Give the queue id (see queue-status)."; exit 1; }
  QDIR="$QROOT/$QARG"; [ -d "$QDIR" ] || { echo "No queue $QARG."; exit 1; }
  if [ "$(cat "$QDIR/status" 2>/dev/null)" = done ] && [ "$(cat "$QDIR/state" 2>/dev/null || echo 0)" -ge "$(grep -c . "$QDIR/plans")" ]; then
    echo "Queue $QARG is already complete."; exit 0; fi
  runner_alive "$QDIR" && { echo "Queue $QARG is still running (runner PID $(cat "$QDIR/runner.pid")). Nothing to resume."; exit 1; }
  echo "resumed" > "$QDIR/status"; printf '%s  Queue resumed by user\n' "$(date '+%Y-%m-%d %H:%M:%S')" >> "$QDIR/log.md"
  RUN="cd $(printf %q "$ROOT") && bash .claude/workflow/queue-runner.sh $QARG"
  if use_tmux; then
    ensure_session
    oldwin="$(kedge_queue_window "$SESSION" "$QDIR" "$QARG")"   # the runner renames its window: find it by id
    [ -n "$oldwin" ] && { $TMUXL kill-window -t "$oldwin" 2>/dev/null || true; }
    rm -f "$QDIR/window"
    $TMUXL new-window -d -t "=$SESSION" -n "q-$QARG" -c "$ROOT" "bash .claude/workflow/queue-runner.sh $QARG"
    $TMUXL set-option -w -t "=$SESSION:=q-$QARG" remain-on-exit on >/dev/null 2>&1 || true
    echo "Resumed queue $QARG in the background (window q-$QARG)."; open_view
  elif command -v osascript >/dev/null 2>&1; then
    osa_run "$RUN"
    echo "Resumed queue $QARG in a new Terminal window (continues from the build that stopped)."
  else echo "Run: $RUN"; fi
  ;;

coordinator)
  if use_tmux; then ensure_session; open_view; else bash .claude/workflow/coordinator.sh; fi
  ;;

timings)
  [ $# -ge 1 ] || { echo "Give a build slug (see status)."; exit 1; }
  slug="$1"; DIRS=()
  for d in "docs/features" "$WT_BASE/$slug/docs/features"; do [ -d "$d" ] && DIRS+=("$d"); done
  prog=""
  [ ${#DIRS[@]} -gt 0 ] && prog="$(find "${DIRS[@]}" -type d -name "$slug" -exec test -f {}/progress.md \; -print 2>/dev/null | tail -1 || true)"
  [ -n "$prog" ] && [ -f "$prog/progress.md" ] || { echo "No progress.md for $slug."; exit 1; }
  PROG="$prog/progress.md" WAITS="$SDIR/$slug.waits" python3 - <<'PY'
import os, re, datetime as dt
pat = re.compile(r"(\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(?::\d{2})?)")
def parse(t): return dt.datetime.fromisoformat(t.replace(" ", "T"))
def fmt(sec):
    sec = int(sec); h, m = divmod(sec // 60, 60)
    return f"{h}h{m:02d}m" if h else f"{m}m{sec % 60:02d}s" if m else f"{sec}s"
rows, first, last = [], None, None
for line in open(os.environ["PROG"]):
    ts = pat.findall(line)
    if len(ts) >= 2:
        a, b = parse(ts[-2]), parse(ts[-1])
        rows.append((line.split("|")[0].strip()[:40], (b - a).total_seconds(), a, b))
        first = a if first is None or a < first else first
        last = b if last is None or b > last else last
if not rows:
    print("No timed stages in progress.md yet (builds record start and finish times per stage)."); raise SystemExit
print(f"{'Stage':42} {'Took':>8}")
for name, sec, *_ in rows: print(f"{name:42} {fmt(sec):>8}")
waits = {"question": 0, "reply": 0, "permission": 0}
try:
    for l in open(os.environ["WAITS"]):
        t, kind, s = l.split()
        when = dt.datetime.fromtimestamp(int(t))
        if first and last and first <= when <= last + dt.timedelta(hours=1):
            waits[kind if kind in waits else "reply"] += int(s)
except FileNotFoundError: pass
total = (last - first).total_seconds(); w = sum(waits.values())
print(f"\nElapsed {fmt(total)}; waiting for you: {fmt(w)} (questions {fmt(waits['question'])}, replies {fmt(waits['reply'])}, permission prompts {fmt(waits['permission'])}); working: {fmt(max(total - w, 0))}")
PY
  ;;

status)
  found=0
  while read -r path br; do
    [ -n "$path" ] || continue; found=1
    slug="$(basename "$path")"
    prog="$(find "$path/docs/features" -type d -name "$slug" -exec test -f {}/plan.md \; -print -quit 2>/dev/null || true)/progress.md"
    last="$( [ -f "$prog" ] && grep . "$prog" | tail -1 || echo 'not started')"
    dirty="$(git -C "$path" status --porcelain | wc -l | tr -d ' ')"
    printf '%-28s %-34s %s (uncommitted: %s)\n' "$slug" "$br" "$last" "$dirty"
  done <<EOF
$(worktrees)
EOF
  [ $found = 1 ] || echo "No KedgeDev worktrees under $WT_BASE."
  [ -d "$LOCK" ] && bash "$WF/dblock.sh" status | sed -n '2p' | sed 's/^/Local DB lock: /'
  [ -d "$QROOT" ] && [ -n "$(ls -A "$QROOT" 2>/dev/null)" ] && echo "Queues: bash .claude/workflow/parallel.sh queue-status"
  true
  ;;

clean)
  ALL=0; FORCE=0; TARGETS=""
  for a in "$@"; do case "$a" in --all) ALL=1 ;; --force) FORCE=1 ;; -*) echo "Unknown option $a"; exit 1 ;; *) TARGETS="$TARGETS $a" ;; esac; done
  [ $ALL = 1 ] || [ -n "$TARGETS" ] || { echo "Give slugs or --all."; exit 1; }
  [ $ALL = 1 ] && TARGETS="$(worktrees | awk '{print $1}' | while IFS= read -r p; do basename "$p"; done)"
  HERE="$(git rev-parse --abbrev-ref HEAD)"
  for slug in $TARGETS; do
    wt="$WT_BASE/$slug"; br="feat/$slug"
    [ -d "$wt" ] || { echo "• $slug: no worktree"; continue; }
    if [ -n "$(git -C "$wt" status --porcelain | grep -vE "$KEDGE_LOCAL_RE" || true)" ]; then
      echo "• $slug: has uncommitted changes, skipped"; continue; fi
    st="$(awk 'NR==1{print $1}' "$SDIR/$slug.state" 2>/dev/null || true)"
    running=0
    case "$st" in running|question|waiting|idle)
      qid="$(sed -n 's/^QID=//p' "$wt/.kedge-queue" 2>/dev/null | tr -d "'\"" || true)"
      if command -v tmux >/dev/null 2>&1 && window_alive "$slug"; then running=1
      elif [ -n "$qid" ] && runner_alive "$QROOT/$qid"; then running=1; fi ;;
    esac
    if [ $FORCE = 0 ] && [ $running = 1 ]; then
      echo "• $slug: build is still running (state $st), skipped. Stop it first, or use --force."; continue; fi
    if [ $FORCE = 0 ] && [ $ALL = 1 ] && ! git merge-base --is-ancestor "$br" HEAD 2>/dev/null; then
      echo "• $slug: $br is not merged into $HERE, skipped (name it, or use --force)"; continue; fi
    bash "$WF/own-db.sh" stop "$wt" "$slug" 2>/dev/null || true
    rm -f "$wt/.kedge-install.log" "$wt/.kedge-install.failed" "$wt/.kedge-queue" "$wt/.kedge-own-db" "$wt/.kedge-own-db.log"
    rm -rf "$wt/.kedge-logs"
    command -v tmux >/dev/null 2>&1 && { $TMUXL kill-window -t "=$SESSION:=$slug" 2>/dev/null || true; }
    rm -f "$SDIR/$slug".state "$SDIR/$slug".state.tmp.* "$SDIR/$slug".waitstamp "$SDIR/$slug".progress_lines \
          "$SDIR/$slug".done "$SDIR/$slug".stopped "$SDIR/$slug".waits "$SDIR/$slug".log "$SDIR/$slug".interrupt \
          "$SDIR/$slug".started "$SDIR/$slug".finished "$SDIR/$slug".question
    git worktree remove "$wt" --force && echo "• $slug: worktree removed"
    if git branch -d "$br" >/dev/null 2>&1; then echo "  branch $br deleted (merged)"
    else echo "  branch $br kept (not merged into $HERE)"; fi
  done
  rmdir "$WT_BASE" 2>/dev/null || true
  ;;

unlock)
  bash "$WF/dblock.sh" unlock
  ;;

*) echo "Unknown command: $CMD"; usage 1 ;;
esac
