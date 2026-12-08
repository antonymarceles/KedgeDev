#!/usr/bin/env bash
# KedgeDev build hook. Claude Code calls this (via .claude/settings.local.json, written by build-hooks.sh)
# inside a tracked build's worktree, queued or parallel. It never blocks Claude: it always exits 0.
#   question      PreToolUse on AskUserQuestion  -> state "question", Mac notification at once
#   answered      PostToolUse on AskUserQuestion -> state "running", record how long you took
#   activity      PostToolUse on any tool        -> after a permission prompt: record the wait, state "running";
#                                                   after a question: "running" only when the transcript has the answer
#                                                   (background sub-agents can run tools while a question is open)
#   replied       UserPromptSubmit               -> state "running", record how long the build waited
#   notification  Notification event             -> state "waiting" (permission prompt or idle input), notification;
#                                                   ignored when the build is already done or stopped
#   stop          Stop (Claude ended a turn)     -> log new progress lines; mark done/stopped; otherwise
#                                                   state "idle", and after KEDGE_WAIT_NOTIFY_DELAY (90s)
#                                                   with no activity, state "waiting" + notification
#   sync          (runner, after a session ends) -> like stop, without the waiting notification
# The log (<queue dir>/log.md, or <git common dir>/kedge-state/<slug>.log for parallel builds) stores
# question and notification text. `parallel.sh clean` removes the per-build log.
EVENT="${1:-}"
INPUT="$(cat 2>/dev/null || true)"
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh" 2>/dev/null || exit 0

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
[ -f "$ROOT/.kedge-queue" ] || exit 0
QID=""; QDIR=""; POS=""; TOTAL=""; SDIR=""; SLUG=""; PLAN=""
# shellcheck disable=SC1091
. "$ROOT/.kedge-queue"      # QID SLUG PLAN QDIR POS TOTAL SDIR WT BASE_REF BASE_SHA
[ -n "$SLUG" ] || exit 0
[ -n "$SDIR" ] || SDIR="$(git rev-parse --path-format=absolute --git-common-dir)/kedge-state"
mkdir -p "$SDIR" 2>/dev/null || exit 0
LOGF="$(kedge_build_log "$QDIR" "$SDIR" "$SLUG")"
MARK="${QDIR:-$SDIR}"        # where done/stopped markers live
MARK_RE='^[-*[:space:]]*QUEUE: (done|stopped)'

ts() { date '+%Y-%m-%d %H:%M:%S'; }
log() { printf '%s  %s\n' "$(ts)" "$*" >> "$LOGF"; }
notify() { kedge_build_notify "$@"; }                       # $1 title suffix, $2 message (lib.sh)
setstate() { kedge_write_state "$SDIR" "$SLUG" "$1" "${2:-}" "${3:-}"; }   # $1 state, $2 message, $3 start time
statefield() { awk -v n="$1" 'NR==1{print $n}' "$SDIR/$SLUG.state" 2>/dev/null; }
statemsg() { sed -n '1s/^[^ ]* [^ ]* \{0,1\}//p' "$SDIR/$SLUG.state" 2>/dev/null; }
json_field() {  # $1 = python expression on d (the parsed hook input); prints '' on any failure
  command -v python3 >/dev/null 2>&1 || { echo ""; return; }
  printf '%s' "$INPUT" | python3 -c "import sys,json
try:
  d=json.load(sys.stdin); v=$1
  print(v if isinstance(v,str) else '')
except Exception: print('')" 2>/dev/null
}
record_wait() {  # $1 kind: question|reply|permission — adds the seconds since the state began to the waits file
  local since now; since="$(statefield 2)"; now="$(date +%s)"
  [ -n "$since" ] && [ "$since" -le "$now" ] 2>/dev/null || return 0
  printf '%s %s %s\n' "$now" "$1" "$((now - since))" >> "$SDIR/$SLUG.waits"
}
wait_kind() { case "$(statemsg)" in *ermission*) echo permission ;; *) echo reply ;; esac; }
mtime() {  # file modification time in epoch seconds (GNU stat on Linux, BSD stat on macOS)
  if stat --version >/dev/null 2>&1; then stat -c %Y "$1" 2>/dev/null || echo 0; else stat -f %m "$1" 2>/dev/null || echo 0; fi
}

PLAN_DIR="$(dirname "$PLAN")"
PROGRESS="$ROOT/$PLAN_DIR/progress.md"

sync_progress() {  # copy progress.md lines not yet logged into the log
  [ -f "$PROGRESS" ] || return 0
  local seen_file="$SDIR/$SLUG.progress_lines" seen total
  seen="$(cat "$seen_file" 2>/dev/null || echo 0)"
  total="$(wc -l < "$PROGRESS" | tr -d ' ')"
  [ "$seen" -gt "$total" ] 2>/dev/null && seen="$total"   # lines were removed (e.g. an old QUEUE: stopped line)
  if [ "$total" -gt "$seen" ]; then
    tail -n "+$((seen + 1))" "$PROGRESS" | while IFS= read -r line; do
      [ -n "$line" ] && log "progress: $line"
    done
  fi
  echo "$total" > "$seen_file"
}

finished() { [ -f "$MARK/$SLUG.done" ] || [ -f "$MARK/$SLUG.stopped" ]; }   # markers win: hooks never reopen a finished build
mark_finish() { [ -f "$SDIR/$SLUG.finished" ] || date +%s > "$SDIR/$SLUG.finished"; }   # written once; `replied` removes it

case "$EVENT" in
question)
  q="$(json_field "d['tool_input']['questions'][0]['question']")"
  qid="$(json_field "d.get('tool_use_id','')")"; qtp="$(json_field "d.get('transcript_path','')")"
  printf '%s %s\n' "${qid:-}" "${qtp:-}" > "$SDIR/$SLUG.question"
  setstate question "${q:-a question}"
  notify "needs your answer" "${q:-A build question is waiting in its window.}"
  ;;
answered)
  finished && exit 0
  [ "$(statefield 1)" = question ] && record_wait question
  rm -f "$SDIR/$SLUG.question"
  setstate running
  ;;
activity)
  finished && exit 0
  case "$(statefield 1)" in
    waiting) record_wait "$(wait_kind)"; setstate running ;;
    idle) setstate running ;;
    question)   # also closes a QUESTION when `answered` did not run
      if kedge_question_answered "$SDIR/$SLUG.question"; then
        record_wait question; rm -f "$SDIR/$SLUG.question"; setstate running
        log "question closed (the transcript has the answer)"
      fi ;;
  esac
  ;;
replied)
  case "$(statefield 1)" in idle|waiting) record_wait "$(wait_kind)" ;; question) record_wait question ;; esac
  rm -f "$MARK/$SLUG.done" "$MARK/$SLUG.stopped" "$SDIR/$SLUG.finished" "$SDIR/$SLUG.question"   # the build continues
  setstate running
  ;;
notification)
  msg="$(json_field "d.get('message','')")"
  # A finished or stopped build stays DONE/STOPPED. Claude Code sends an idle notification about 60 s after
  # the last turn ends; without this check it turned a finished build into WAITING. The markers are removed
  # when you reply (`replied`), so a build you continue gets notifications again.
  if [ -f "$MARK/$SLUG.done" ] || [ -f "$MARK/$SLUG.stopped" ]; then
    case "$(statefield 1)" in done|stopped) ;; *) [ -f "$MARK/$SLUG.done" ] && setstate done || setstate stopped "$(cat "$MARK/$SLUG.stopped" 2>/dev/null)" ;; esac
    log "notification ignored (build already $( [ -f "$MARK/$SLUG.done" ] && echo done || echo stopped)): ${msg:-}"
    exit 0
  fi
  [ "$(statefield 1)" = question ] || setstate waiting "${msg:-Claude needs your attention}"
  notify "attention" "${msg:-Claude needs your attention in the build window.}"
  ;;
stop|sync)
  sync_progress
  last="$( [ -f "$PROGRESS" ] && grep -E "$MARK_RE" "$PROGRESS" | tail -1 | sed 's/^[-*[:space:]]*//' || true)"
  if [ -z "$last" ] && git -C "$ROOT" cat-file -e "HEAD:$PLAN_DIR/handoff.md" 2>/dev/null; then
    last="QUEUE: done"                                   # fallback: the handoff is committed, so the build finished
    [ -f "$MARK/$SLUG.done" ] || log "no 'QUEUE: done' line in progress.md, but handoff.md is committed: treating $SLUG as done"
  fi
  case "$last" in
    "QUEUE: done"*)
      setstate done
      mark_finish
      if [ ! -f "$MARK/$SLUG.done" ]; then
        touch "$MARK/$SLUG.done"; log "DONE marker written for $SLUG"
        [ -n "$QDIR" ] || notify "done" "Build finished. Handoff is ready."
      fi ;;
    "QUEUE: stopped"*)
      if [ ! -f "$MARK/$SLUG.stopped" ]; then
        mark_finish
        printf '%s\n' "${last#QUEUE: stopped}" | sed 's/^[[:space:]:-]*//; s/^—[[:space:]]*//' > "$MARK/$SLUG.stopped"
        setstate stopped "$(cat "$MARK/$SLUG.stopped")"
        notify "STOPPED" "Build stopped: $(cat "$MARK/$SLUG.stopped")."
      fi ;;
    *)
      # A turn can end while background agents (reviewers, sub-agents) still work; that is not "waiting for you".
      # So mark idle, then notify only if the session showed no activity for the delay.
      if [ "$EVENT" = stop ]; then
        stamp="$(date +%s)"; setstate idle; echo "$stamp" > "$SDIR/$SLUG.waitstamp"
        tp="$(json_field "d.get('transcript_path','')")"
        delay="${KEDGE_WAIT_NOTIFY_DELAY:-90}"
        ( exec </dev/null >/dev/null 2>&1
          # Claude Code can still write the transcript after this hook starts: take the baseline 3 s later.
          settle=3; [ "$delay" -lt "$settle" ] && settle="$delay"
          sleep "$settle"
          b_tp="$( [ -n "$tp" ] && mtime "$tp" || echo 0)"; b_pr="$(mtime "$PROGRESS")"
          sleep $((delay - settle))
          [ "$(cat "$SDIR/$SLUG.waitstamp" 2>/dev/null)" = "$stamp" ] || exit 0         # a newer turn ended since
          [ "$(statefield 1)" = idle ] || exit 0                                        # user replied / question / done
          { [ -f "$MARK/$SLUG.done" ] || [ -f "$MARK/$SLUG.stopped" ]; } && exit 0      # build finished/stopped
          [ -n "$tp" ] && [ "$(mtime "$tp")" != "$b_tp" ] && exit 0                     # any activity since?
          [ "$(mtime "$PROGRESS")" != "$b_pr" ] && exit 0
          setstate waiting "the build is waiting for your reply" "$stamp"
          notify "waiting for you" "The build has been waiting for your reply in its window for ${delay}s."
        ) &
      fi ;;
  esac
  ;;
esac
exit 0
