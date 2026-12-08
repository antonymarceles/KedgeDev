#!/usr/bin/env bash
# KedgeDev coordinator: one window that watches every tracked build (parallel and queued).
#   bash .claude/workflow/coordinator.sh            (parallel.sh start/queue open it in tmux window 0)
#   bash .claude/workflow/coordinator.sh --once     (draw one time and exit; for tests)
# Shows each build's state (QUESTION / waiting / running / idle / done / stopped), its last progress line,
# the time in the current stage and the total time of the build, and the question text when one is waiting.
# Keys: type a build's number and press Enter to open its window. Nothing opens without Enter.
#   l + Enter: the newest build that is not done.  /text + Enter: find a build by part of its slug.
#   Backspace: remove a digit.  Esc or c: clear.  q: hide this window (detaches; builds keep running).
# In tmux, Ctrl-b 0 brings you back here from a build window.
set -uo pipefail
# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
kedge_require_git || exit 1
MAIN_WT="$(git worktree list --porcelain | sed -n '1s/^worktree //p')"
cd "$MAIN_WT" || exit 1
COMMON="$(git rev-parse --path-format=absolute --git-common-dir)"
SDIR="$COMMON/kedge-state"; QROOT="$COMMON/kedge-queue"
mkdir -p "$SDIR"
REPO="$(basename "$MAIN_WT")"; WT_BASE="$(dirname "$MAIN_WT")/${REPO}-worktrees"
SESSION="$(kedge_session_name "$REPO")"
REFRESH="${KEDGE_COORD_REFRESH:-3}"
BUF_TIMEOUT="${KEDGE_COORD_BUFFER_TIMEOUT:-10}"   # seconds with no key before typed input is cleared
QUESTION_HEAL="${KEDGE_QUESTION_HEAL:-60}"          # seconds before the coordinator checks a QUESTION again
NUMS="$SDIR/coordinator.numbers"
ONCE="${1:-}"
HAVE_TMUX=0; command -v tmux >/dev/null 2>&1 && HAVE_TMUX=1

age() { kedge_age "$1"; }
mtime() { if stat --version >/dev/null 2>&1; then stat -c %Y "$1" 2>/dev/null || echo 0; else stat -f %m "$1" 2>/dev/null || echo 0; fi; }

# Builds from early private versions never wrote state files: read their state from progress.md instead.
legacy_state() {  # $1 progress.md; prints "<state>\037<since>\037<message>"
  local p="$1" last line since
  if [ ! -f "$p" ]; then printf 'unknown\037%s\037%s\n' "$(mtime "$wt/.kedge-queue")" "no progress.md; merged? run parallel.sh clean --all"; return; fi
  since="$(mtime "$p")"
  last="$(grep -E "$KEDGE_MARK_RE" "$p" | tail -1 | sed 's/^[-*[:space:]]*//')"
  line="$(grep . "$p" | tail -1)"
  case "$last" in
    "QUEUE: stopped"*)
      printf 'stopped\037%s\037%s\n' "$since" "$(printf '%s' "${last#QUEUE: stopped}" | sed 's/^[[:space:]:-]*//; s/^—[[:space:]]*//')"; return ;;
  esac
  if [ "${last#QUEUE: done}" != "$last" ] \
     || { printf '%s' "$line" | grep -qiE 'stage 7|handoff' && printf '%s' "$line" | grep -qiE '(^|[^a-z])(done|complete[d]?)([^a-z]|$)'; }; then
    printf 'done\037%s\037%s\n' "$since" "legacy build; merged? run parallel.sh clean --all"
  else
    printf 'unknown\037%s\037%s\n' "$since" "legacy build (no state file); merged? run parallel.sh clean --all"
  fi
}

# Claude Code fires no hook when the user interrupts a turn (Esc). Read the build's tmux pane instead.
INTERRUPT_RE='Interrupted( by user|[[:space:]]*·)|What should Claude do instead\?'
check_interrupt() {  # $1 tmux target; uses SLUG POS TOTAL QDIR SDIR from .kedge-queue. True when it set "waiting".
  [ "$HAVE_TMUX" = 1 ] && [ -n "$1" ] || return 1
  local tail_txt n fp
  tail_txt="$($TMUXL capture-pane -p -t "$1" -S -15 2>/dev/null | grep -v '^[[:space:]]*$' | tail -n 20)" || return 1
  n="$(printf '%s\n' "$tail_txt" | grep -nE "$INTERRUPT_RE" | tail -1 | cut -d: -f1)"
  [ -n "$n" ] || return 1
  # Fingerprint: the interrupt line and the 3 lines above it. Lines above do not change when the pane
  # scrolls, so one interruption is reported once, also after you reply and before Claude prints more.
  fp="$(printf '%s\n' "$tail_txt" | sed -n "$((n > 3 ? n - 3 : 1)),${n}p" | cksum | cut -d' ' -f1)"
  [ "$(cat "$SDIR/$SLUG.interrupt" 2>/dev/null)" = "$fp" ] && return 1
  echo "$fp" > "$SDIR/$SLUG.interrupt"
  kedge_write_state "$SDIR" "$SLUG" waiting "interrupted: type continue in the build window"
  kedge_build_notify "waiting for you" "interrupted: type continue in the build window"
  return 0
}

# A QUESTION that stays after the question is closed (older versions, or `answered` did not run).
# True when it set "running". Uses SLUG QDIR SDIR; $1 = state since, $2 = progress.md.
heal_question() {
  local since="$1" prog="$2" now r why
  now="$(date +%s)"
  [ $((now - since)) -ge "$QUESTION_HEAL" ] || return 1
  [ -f "$QDIR/$SLUG.done" ] || [ -f "$SDIR/$SLUG.done" ] || [ -f "$QDIR/$SLUG.stopped" ] || [ -f "$SDIR/$SLUG.stopped" ] && return 1
  kedge_question_answered "$SDIR/$SLUG.question"; r=$?
  if [ $r = 0 ]; then why="the transcript has the answer"
  elif [ $r = 2 ] && [ -f "$prog" ] && [ "$(mtime "$prog")" -gt $((since + 5)) ]; then
    why="no question id; progress.md changed after the question"   # Claude does not write progress while it waits for you
  else return 1; fi
  rm -f "$SDIR/$SLUG.question"
  kedge_write_state "$SDIR" "$SLUG" running ""
  printf '%s  %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "coordinator: QUESTION cleared ($why)" >> "$(kedge_build_log "${QDIR:-}" "$SDIR" "$SLUG")"
  return 0
}

# Stable numbers: a build keeps its number while it is listed. A new build gets the lowest free number.
assign_numbers() {  # stdin: "<start epoch> <slug>" lines; writes $NUMS; prints "<n> <slug>" lines
  local live; live="$(cat)"
  python3 - "$NUMS" "$live" <<'PY'
import sys
path = sys.argv[1]
live = [l.split(None, 1) for l in sys.argv[2].splitlines() if l.strip()]
live = sorted(((int(t), s.strip()) for t, s in live), key=lambda x: (x[0], x[1]))
slugs = {s for _, s in live}
old = {}
try:
    for l in open(path):
        p = l.split()
        if len(p) == 2 and p[1] in slugs: old[p[1]] = int(p[0])
except FileNotFoundError: pass
used = set(old.values())
for _, s in live:
    if s not in old:
        n = 1
        while n in used: n += 1
        old[s] = n; used.add(n)
lines = [f"{n} {s}" for s, n in sorted(old.items(), key=lambda x: x[1])]
new = "\n".join(lines) + ("\n" if lines else "")
try: cur = open(path).read()
except FileNotFoundError: cur = None
if cur != new:
    with open(path + ".tmp", "w") as f: f.write(new)
    import os; os.replace(path + ".tmp", path)
sys.stdout.write(new)
PY
}

collect() {  # prints (unit-separated): priority slug target state stage total progress message start
  local now; now="$(date +%s)"
  for wt in "$WT_BASE"/*/; do
    [ -f "$wt/.kedge-queue" ] || continue
    local SLUG="" PLAN="" QID="" QDIR="" POS="" TOTAL="" st="unknown" since="$now" msg="" target="" prio stage prog cur
    local first last start fin tstage ttotal legacy=0
    # shellcheck disable=SC1090
    . "$wt/.kedge-queue"
    [ -n "$SLUG" ] || continue
    if [ "$HAVE_TMUX" = 1 ]; then
      if [ -n "$QID" ]; then target="$(kedge_queue_window "$SESSION" "$QDIR" "$QID")"
      else target="=$SESSION:=$SLUG"; fi
    fi
    prog="$wt/$(dirname "$PLAN")/progress.md"
    if [ -f "$SDIR/$SLUG.state" ]; then
      read -r st since msg < "$SDIR/$SLUG.state" || true
      # A finished build must not show as waiting (older versions let Claude Code's idle notification
      # overwrite DONE). The done marker is removed when you reply, so a build you continue is not affected.
      case "$st" in waiting|idle)
        if [ -f "${QDIR:-$SDIR}/$SLUG.done" ] || { [ -f "$prog" ] && grep -qE "$KEDGE_DONE_RE" "$prog"; }; then
          since="$(mtime "${QDIR:-$SDIR}/$SLUG.done")"; [ "$since" = 0 ] && since="$(mtime "$prog")"
          st=done; msg=""; kedge_write_state "$SDIR" "$SLUG" done "" "$since"
        fi ;;
      esac
    else
      legacy=1
      IFS=$'\037' read -r st since msg <<<"$(legacy_state "$prog")"
    fi
    case "$st" in running|idle)
      cur="$SLUG"
      if [ -n "$QID" ] && [ -f "$QDIR/plans" ]; then   # the queue window shows only its current build
        cur="$(sed -n "$(( $(cat "$QDIR/state" 2>/dev/null || echo 0) + 1 ))p" "$QDIR/plans")"
        cur="$(basename "$(dirname "$cur")")"
      fi
      if [ "$cur" = "$SLUG" ] && check_interrupt "$target"; then
        read -r st since msg < "$SDIR/$SLUG.state" || true
      fi ;;
      question)
        if heal_question "${since:-$now}" "$prog"; then read -r st since msg < "$SDIR/$SLUG.state" || true; fi ;;
    esac

    # Times. Start: first timestamp in progress.md (the same source as `parallel.sh timings`),
    # else the build's start file, else the state time. Finish: written once when the build ends.
    read -r first last <<<"$(kedge_progress_times "$prog")"
    start="$first"
    [ "${start:-0}" -gt 0 ] 2>/dev/null || start="$(cat "$SDIR/$SLUG.started" 2>/dev/null || echo "${since:-$now}")"
    tstage=""; ttotal=""
    case "$st" in
      running|question|waiting|idle)
        if [ "${last:-0}" -gt 0 ] 2>/dev/null; then tstage="$(age $((now - last)))"; else tstage="$(age $((now - start)))"; fi
        ttotal="$(age $((now - start)))" ;;
      done|stopped)
        fin="$(cat "$SDIR/$SLUG.finished" 2>/dev/null || true)"
        if [ -z "$fin" ] && [ "$legacy" = 0 ]; then
          fin="$(mtime "${QDIR:-$SDIR}/$SLUG.$st")"; [ "$fin" = 0 ] && fin=""
        fi
        if [ -n "$fin" ]; then ttotal="$(age $((fin - start)))"
        elif [ "${first:-0}" -gt 0 ] 2>/dev/null; then ttotal="~$(age $(( $(mtime "$prog") - first )))"
        else ttotal="—"; fi ;;
      *)
        if [ "${first:-0}" -gt 0 ] 2>/dev/null; then ttotal="~$(age $(( $(mtime "$prog") - first )))"; else ttotal="—"; fi ;;
    esac

    stage="$( [ -f "$prog" ] && grep -vE "$KEDGE_MARK_RE" "$prog" | grep . | tail -1 | awk -F'|' '{n=$1; s=$2; gsub(/^[ \t]+|[ \t]+$/,"",n); gsub(/^[ \t]+|[ \t]+$/,"",s); print n (s!="" ? " — " s : "")}' | cut -c1-50)"
    [ -n "$stage" ] || stage="starting"
    case "$st" in question) prio=0;; waiting) prio=1;; stopped) prio=2;; idle) prio=3;; running) prio=4;; done) prio=5;; *) prio=6;; esac
    printf '%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\n' "$prio" "$SLUG" "$target" "$st" "$tstage" "$ttotal" "$stage" "$msg" "$start"
  done | sort -t$'\037' -k1,1n -k2,2
}

# Key input state (kept across screen refreshes).
MODE=num        # num: digits for a build number; find: text after /; latest: l was pressed
BUF=""          # typed digits or find text
LATEST=""       # slug picked by l
NOTE=""; NOTE_UNTIL=0
LAST_KEY="$(date +%s)"
note() { NOTE="$1"; NOTE_UNTIL=$(( $(date +%s) + ${2:-3} )); }
clear_input() { MODE=num; BUF=""; LATEST=""; }

draw() {
  local rows n nums
  rows="$(collect)"
  # Numbers: by build start time; a build keeps its number while it is listed.
  nums="$(printf '%s\n' "$rows" | awk -F$'\037' 'NF>=9 && $2!="" {print $9, $2}' | assign_numbers)"
  SLUGS=(); TARGETS=(); STATES=(); STARTS=()
  while IFS=$'\037' read -r _p slug target st _s _t _g _m start; do
    [ -n "$slug" ] || continue
    n="$(printf '%s\n' "$nums" | awk -v s="$slug" '$2==s{print $1}')"
    SLUGS[$n]="$slug"; TARGETS[$n]="$target"; STATES[$n]="$st"; STARTS[$n]="$start"
  done <<EOF3
$rows
EOF3
  printf '\033[H\033[2J'
  printf 'KedgeDev coordinator — %s   %s\n\n' "$REPO" "$(date '+%H:%M:%S')"
  if [ -z "$rows" ]; then echo "  No tracked builds. Start some with parallel.sh start or parallel.sh queue."; fi
  [ -n "$rows" ] && printf '\033[2m  #  %-10s %-30s %6s %7s  %s\033[0m\n' "state" "build" "stage" "total" "last progress"
  while IFS=$'\037' read -r _prio slug _target st tstage ttotal stage msg _start; do
    [ -n "$slug" ] || continue
    n="$(printf '%s\n' "$nums" | awk -v s="$slug" '$2==s{print $1}')"
    case "$st" in
      question) badge=$'\033[1;37;41m QUESTION \033[0m';;
      waiting)  badge=$'\033[1;30;43m WAITING  \033[0m';;
      stopped)  badge=$'\033[1;37;45m STOPPED  \033[0m';;
      idle)     badge=$'\033[2m idle     \033[0m';;
      done)     badge=$'\033[1;30;42m DONE     \033[0m';;
      running)  badge=$'\033[1;37;44m running  \033[0m';;
      *)        badge=$'\033[1;37;100m UNKNOWN  \033[0m';;
    esac
    printf ' %2s  %s %-30s %6s %7s  %s\n' "$n" "$badge" "${slug:0:30}" "$tstage" "$ttotal" "$stage"
    case "$st" in running|idle) ;; *) [ -n "$msg" ] && printf '          ↳ %s\n' "${msg:0:110}" ;; esac
  done <<EOF2
$rows
EOF2
  echo
  if [ -n "${TMUX:-}" ]; then
    echo " number + Enter open · l latest · / find · Esc clear · q hide.  Ctrl-b 0 returns here from a build."
  else
    echo " (Not inside tmux: read-only view. Start builds with parallel.sh to open them from here.)  q: quit"
  fi
  echo " When you open a build, don't press Esc: it interrupts Claude. Use Ctrl-b 0 to go back."
  echo " Per-stage times: parallel.sh timings <slug>"
  # Input line
  if [ "$(date +%s)" -lt "$NOTE_UNTIL" ]; then printf '\n \033[1;33m%s\033[0m\n' "$NOTE"
  else
    case "$MODE" in
      num)    [ -n "$BUF" ] && printf '\n \033[1mopen: %s_\033[0m  (Enter to open, Esc to clear)\n' "$BUF" ;;
      find)   printf '\n \033[1mfind: %s_\033[0m  (Enter to search, Esc to cancel)\n' "$BUF" ;;
      latest) printf '\n \033[1mlatest: %s\033[0m  (Enter to open, Esc to cancel)\n' "${LATEST:-none}" ;;
    esac
  fi
}

open_build() {  # $1 = number
  local n="$1" t="${TARGETS[$1]:-}"
  if [ -z "${SLUGS[$n]:-}" ]; then note "no build $n"; return; fi
  if [ -z "${TMUX:-}" ]; then note "not inside tmux: open ${SLUGS[$n]} in its own window"; return; fi
  if [ -z "$t" ]; then note "no window found for ${SLUGS[$n]}"; return; fi
  $TMUXL select-window -t "$t" 2>/dev/null || note "could not open the window of ${SLUGS[$n]}"
}

pick_latest() {  # newest build (by start time) that is not done
  local n best="" bt=-1
  for n in "${!SLUGS[@]}"; do
    [ "${STATES[$n]}" = done ] && continue
    [ "${STARTS[$n]:-0}" -gt "$bt" ] 2>/dev/null && { bt="${STARTS[$n]}"; best="$n"; }
  done
  echo "$best"
}

find_builds() {  # $1 = text; prints matching numbers
  local n q; q="$(printf %s "$1" | tr '[:upper:]' '[:lower:]')"
  for n in "${!SLUGS[@]}"; do
    case "$(printf %s "${SLUGS[$n]}" | tr '[:upper:]' '[:lower:]')" in *"$q"*) echo "$n" ;; esac
  done
}

on_enter() {
  local m list
  case "$MODE" in
    num) [ -n "$BUF" ] && open_build "$((10#$BUF))"; clear_input ;;
    latest) if [ -n "$LATEST" ]; then open_build "$LATEST_N"; else note "no build that is not done"; fi; clear_input ;;
    find)
      [ -n "$BUF" ] || { clear_input; return; }
      m="$(find_builds "$BUF")"
      case "$(printf '%s\n' "$m" | grep -c .)" in
        0) note "no build matches '$BUF'" ;;
        1) open_build "$m" ;;
        *) list="$(for n in $m; do printf '%s %s   ' "$n" "${SLUGS[$n]}"; done)"
           note "matches: ${list}— type the number + Enter" 8 ;;
      esac
      clear_input ;;
  esac
}

handle_key() {  # $1 = key ("" = Enter), $2 = read status
  local k="$1"
  LAST_KEY="$(date +%s)"
  if [ -z "$k" ]; then on_enter; return; fi
  case "$k" in
    $'\e') [ "${BASH_VERSINFO[0]}" -ge 4 ] && { read -r -s -n 5 -t 0.05 _ 2>/dev/null || true; }   # an arrow key's rest
            clear_input; return ;;   # Esc (macOS bash 3.2 has no timeout below 1 s; the rest of an arrow key is ignored below)
    '['|A|B|C|D) [ "$MODE" = find ] || return ;;
    $'\x7f'|$'\b') BUF="${BUF%?}"; [ "$MODE" = find ] || [ -n "$BUF" ] || clear_input; return ;;
  esac
  if [ "$MODE" = find ]; then BUF="$BUF$k"; [ ${#BUF} -gt 40 ] && BUF="${BUF:0:40}"; return; fi
  case "$k" in
    q|Q) if [ -n "${TMUX:-}" ]; then $TMUXL detach-client 2>/dev/null || true; else exit 0; fi ;;   # in tmux: detach only
    [0-9]) [ "$MODE" = num ] || clear_input; [ ${#BUF} -lt 2 ] && BUF="$BUF$k" ;;
    c|C) clear_input ;;
    l|L) clear_input; LATEST_N="$(pick_latest)"; LATEST="${SLUGS[$LATEST_N]:-}"; MODE=latest ;;
    /) clear_input; MODE="find" ;;
  esac
}

[ "$ONCE" = "--once" ] && { draw; exit 0; }
LATEST_N=""
next_draw=0
while :; do
  now="$(date +%s)"
  if [ "$now" -ge "$next_draw" ]; then draw; next_draw=$((now + REFRESH)); fi
  key=""
  if IFS= read -r -s -n 1 -t 1 key; then
    handle_key "$key"; draw; next_draw=$(( $(date +%s) + REFRESH ))
  elif [ -n "$BUF" ] || [ "$MODE" != num ]; then
    if [ $(( $(date +%s) - LAST_KEY )) -ge "$BUF_TIMEOUT" ]; then clear_input; next_draw=0; fi
  fi
done
