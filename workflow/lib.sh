#!/usr/bin/env bash
# KedgeDev shared helpers. Sourced by parallel.sh, queue-runner.sh and coordinator.sh (not run directly).

# Git 2.31+ is needed: older git prints `--path-format=absolute` as a path, with no error.
kedge_require_git() {
  local v maj min
  v="$(git --version 2>/dev/null | sed -n 's/^git version \([0-9][0-9]*\)\.\([0-9][0-9]*\).*/\1 \2/p')"
  maj="${v% *}"; min="${v#* }"
  if [ -z "$v" ] || [ "$maj" -lt 2 ] || { [ "$maj" -eq 2 ] && [ "$min" -lt 31 ]; }; then
    echo "KedgeDev needs git 2.31 or newer (found: $(git --version 2>/dev/null || echo none))." >&2
    return 1
  fi
}

# One tmux server for KedgeDev, with no user tmux.conf (so base-index, prefix and other settings are the defaults).
TMUXL="tmux -L kedge -f /dev/null"

# tmux changes '.' and other characters in session names, so `has-session` would not find it again.
kedge_session_name() { printf 'kedge-%s' "$(printf %s "$1" | tr -c 'A-Za-z0-9_-' '_')"; }

# Env files a worktree gets from the main checkout. Production and other env files stay out,
# so tests in a worktree cannot reach a hosted database by accident.
kedge_env_allowed() {  # $1 = path; true for .env, .env.local, .env.development*, .env.test*
  case "$(basename "$1")" in
    .env|.env.local|.env.development|.env.development.*|.env.test|.env.test.*) return 0 ;;
    *) return 1 ;;
  esac
}

kedge_env_files() {  # run in the main checkout: prints the ignored env files a worktree gets
  git ls-files --others --ignored --exclude-standard 2>/dev/null | while IFS= read -r f; do
    case "$f" in */node_modules/*|node_modules/*) continue ;; esac
    if kedge_env_allowed "$f" && [ -f "$f" ]; then printf '%s\n' "$f"; fi
  done || true
  return 0
}

# Copy the allowed env files into a worktree. Never overwrites a file the build may have edited.
# Prints the relative paths it copied or found present (one per line) to stdout, warnings to stderr.
kedge_copy_env() {  # $1 = main checkout, $2 = worktree
  local src="$1" dst="$2" f
  ( cd "$src" && kedge_env_files ) | while IFS= read -r f; do
    mkdir -p "$dst/$(dirname "$f")"
    [ -e "$dst/$f" ] || cp "$src/$f" "$dst/$f"
    kedge_warn_remote_env "$dst/$f" "$f"
    printf '%s\n' "$f"
  done || true
  return 0
}

kedge_warn_remote_env() {  # $1 = file, $2 = label; warn when a Supabase or database URL is not local
  grep -E '^[[:space:]]*(export[[:space:]]+)?[A-Za-z0-9_]*(SUPABASE_URL|DATABASE_URL|DB_URL)[A-Za-z0-9_]*[[:space:]]*=' "$1" 2>/dev/null \
    | grep -vE 'localhost|127\.0\.0\.1|0\.0\.0\.0|host\.docker\.internal|\[::1\]|=[[:space:]]*["'"'"']?[[:space:]]*$' \
    | sed -E 's/[[:space:]]*=.*//; s/^[[:space:]]*(export[[:space:]]+)?//' | sort -u | while IFS= read -r var; do
      echo "  warn: $2 sets $var to a host that is not local. Tests in the worktree can reach it." >&2
    done || true
  return 0
}

# progress.md markers. The model sometimes writes them as list items ("- QUEUE: done"), so accept that.
KEDGE_DONE_RE='^[-*[:space:]]*QUEUE: done'
KEDGE_STOP_RE='^[-*[:space:]]*QUEUE: stopped'
KEDGE_MARK_RE='^[-*[:space:]]*QUEUE: (done|stopped)'

# Files KedgeDev writes into a worktree. They are git-excluded, and `clean` ignores them when it checks for uncommitted work.
KEDGE_LOCAL_FILES=".kedge-install.log .kedge-install.failed .kedge-queue .claude/settings.local.json .kedge-own-db .kedge-own-db.log .kedge-own-db.cfg .kedge-own-db.tmp .kedge-logs/"
KEDGE_LOCAL_RE='(^|/)(\.kedge-install\.(log|failed)|\.kedge-queue|\.claude/settings\.local\.json|\.kedge-own-db(\.log|\.cfg|\.tmp)?|\.kedge-logs/.*)$'
kedge_git_exclude() {  # $1 = git common dir
  local excl="$1/info/exclude" pat
  mkdir -p "$1/info"
  for pat in $KEDGE_LOCAL_FILES; do grep -qxF "$pat" "$excl" 2>/dev/null || echo "$pat" >> "$excl"; done
}

# ---- Notifications and build state (shared by queue-hook.sh, queue-runner.sh and coordinator.sh) ----
kedge_osa_notify() {  # $1 title, $2 message. Mac notification; cut first, then escape (a cut must not split \")
  command -v osascript >/dev/null 2>&1 || return 0
  local t m
  t="$(printf '%s' "${1:0:120}" | sed 's/\\/\\\\/g; s/"/\\"/g')"
  m="$(printf '%s' "${2:0:220}" | sed 's/\\/\\\\/g; s/"/\\"/g')"
  osascript -e "display notification \"$m\" with title \"$t\" sound name \"Glass\"" >/dev/null 2>&1 || true
}
kedge_write_state() {  # $1 state dir, $2 slug, $3 state, $4 message, $5 start time (default now). Atomic.
  local tmp="$1/$2.state.tmp.$$"
  printf '%s %s %s\n' "$3" "${5:-$(date +%s)}" "${4:-}" > "$tmp" && mv -f "$tmp" "$1/$2.state"
}
kedge_build_log() {  # $1 queue dir (may be empty), $2 state dir, $3 slug: the build's log file
  if [ -n "$1" ] && [ -d "$1" ]; then echo "$1/log.md"; else echo "$2/$3.log"; fi
}
kedge_build_notify() {  # $1 title suffix, $2 message. Uses SLUG POS TOTAL QDIR SDIR from the caller (.kedge-queue).
  local t="KedgeDev: $SLUG"
  [ -n "${POS:-}" ] && t="$t ($POS/$TOTAL)"
  [ -n "$1" ] && t="$t — $1"
  kedge_osa_notify "$t" "$2"
  printf '%s  %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "NOTIFY [$1] $2" >> "$(kedge_build_log "${QDIR:-}" "$SDIR" "$SLUG")"
}

# ---- Question check, build times ----
# A build question is closed when Claude Code's transcript has a tool_result for the AskUserQuestion call.
# queue-hook.sh `question` saves "<tool_use_id> <transcript_path>" in <state dir>/<slug>.question.
# Sub-agent transcripts are in a folder next to the main transcript, so search that folder too.
kedge_question_answered() {  # $1 = .question file. Exit 0: answered; 1: still open; 2: cannot tell
  local f="$1" id tp dir
  [ -f "$f" ] || return 2
  read -r id tp < "$f" || true
  [ -n "$id" ] && [ -n "$tp" ] && [ -f "$tp" ] || return 2
  dir="${tp%.jsonl}"
  if grep -F "$id" "$tp" 2>/dev/null | grep -q '"tool_result"'; then return 0; fi
  if [ -d "$dir" ] && grep -rhF --include='*.jsonl' "$id" "$dir" 2>/dev/null | grep -q '"tool_result"'; then return 0; fi
  return 1
}

# Times for the coordinator, from progress.md lines "<stage> | started | <time>" and
# "<stage> | <status> | <start> → <finish>" (the same lines `parallel.sh timings` reads).
# Prints "<first> <last>" in epoch seconds: the first timestamp in the file and the last timestamp
# on the last timed line. Prints "0 0" when there are no timestamps.
kedge_progress_times() {  # $1 = progress.md
  [ -f "$1" ] || { echo "0 0"; return; }
  python3 - "$1" <<'PY' 2>/dev/null || echo "0 0"
import re, sys, datetime as dt
pat = re.compile(r"(\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}(?::\d{2})?)")
first = last = 0
for line in open(sys.argv[1], errors="replace"):
    ts = pat.findall(line)
    if not ts:
        continue
    t = [int(dt.datetime.fromisoformat(x.replace(" ", "T")).timestamp()) for x in ts]
    first = min(t) if not first else min(first, min(t))
    last = t[-1]
print(first, last)
PY
}

kedge_age() {  # $1 = seconds
  local s=$1; [ "$s" -lt 0 ] && s=0
  if [ "$s" -lt 60 ]; then echo "${s}s"; elif [ "$s" -lt 3600 ]; then echo "$((s/60))m"; else echo "$((s/3600))h$(((s%3600)/60))m"; fi
}

# The tmux window of a queue. The runner renames it to "q<short id>:<slug>" and stores its id in
# <queue dir>/window. Use the id only when the window still has a name of this queue (a tmux server
# restart can give the id to another window). Prints a target for -t, or nothing.
kedge_queue_window() {  # $1 = session, $2 = queue dir, $3 = queue id
  local id short line wid wname
  id="$(cat "$2/window" 2>/dev/null || true)"; short="q${3##*-}:"
  while IFS= read -r line; do
    wid="${line%% *}"; wname="${line#* }"
    if [ -n "$id" ] && [ "$wid" = "$id" ] && { [ "$wname" = "q-$3" ] || [ "${wname#"$short"}" != "$wname" ]; }; then
      echo "$wid"; return; fi
  done <<EOW
$($TMUXL list-windows -t "=$1" -F '#{window_id} #{window_name}' 2>/dev/null)
EOW
  while IFS= read -r line; do   # no id (queue from an older version): find it by name
    wid="${line%% *}"; wname="${line#* }"
    if [ "$wname" = "q-$3" ] || [ "${wname#"$short"}" != "$wname" ]; then echo "$wid"; return; fi
  done <<EOW
$($TMUXL list-windows -t "=$1" -F '#{window_id} #{window_name}' 2>/dev/null)
EOW
}
