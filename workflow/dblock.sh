#!/usr/bin/env bash
# KedgeDev local-database lock. One command acquires the lock, runs the command, and releases the lock.
#   dblock.sh run <slug> -- <command> [args...]   wait for the lock, run the command, release (also on failure)
#   dblock.sh status                             print the lock path, its owner and whether the owner is alive
#   dblock.sh unlock [--yes]                     remove the lock (asks first when its owner is still alive)
#   dblock.sh path                               print the lock path this checkout uses
# The lock is a directory. It holds the PID of the dblock.sh process that owns it. The script
# releases only its own lock (trap on exit, hang-up, interrupt, terminate). When the owner PID is
# dead (a closed window, a killed session), the next build takes the lock at once.
# Shared lock: <git common dir>/kedge-db.lock. A worktree with its own database (.kedge-own-db)
# uses <its git dir>/kedge-db.lock, so other builds never wait for it.
# Exit status: the command's status; 75 when the lock stayed busy for KEDGE_LOCK_WAIT seconds (default 1200).
set -uo pipefail

TOP="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "dblock: not in a git repo" >&2; exit 2; }
if [ -f "$TOP/.kedge-own-db" ]; then L="$(git rev-parse --absolute-git-dir)/kedge-db.lock"
else L="$(git rev-parse --path-format=absolute --git-common-dir)/kedge-db.lock"; fi
POLL="${KEDGE_LOCK_POLL:-2}"
WAIT="${KEDGE_LOCK_WAIT:-1200}"

mtime() { if stat --version >/dev/null 2>&1; then stat -c %Y "$1" 2>/dev/null || echo 0; else stat -f %m "$1" 2>/dev/null || echo 0; fi; }
owner() { cat "$L/owner" 2>/dev/null || echo "unknown"; }
owner_pid() { cat "$L/pid" 2>/dev/null || true; }
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null; }

stale() {  # true when the lock exists and its owner is gone
  [ -d "$L" ] || return 1
  local pid; pid="$(owner_pid)"
  if [ -z "$pid" ]; then   # an owner writes its PID right after mkdir; give it 30 s
    [ $(( $(date +%s) - $(mtime "$L") )) -gt 30 ]
    return
  fi
  ! alive "$pid"
}

reclaim() {  # remove a stale lock; a second directory stops two waiters from removing a fresh lock
  local m="$L.reclaim"
  if ! mkdir "$m" 2>/dev/null; then
    [ $(( $(date +%s) - $(mtime "$m") )) -gt 60 ] && rmdir "$m" 2>/dev/null
    return 0
  fi
  if stale; then
    echo "dblock: taking the lock from a build that is no longer running ($(owner))" >&2
    rm -rf "$L"
  fi
  rmdir "$m" 2>/dev/null || true
}

case "${1:-}" in
run)
  shift; SLUG="${1:?dblock.sh run <slug> -- <command>}"; shift
  [ "${1:-}" = "--" ] && shift
  [ $# -ge 1 ] || { echo "dblock: give the command after --" >&2; exit 2; }
  mkdir -p "$(dirname "$L")"
  start="$(date +%s)"; said=0
  until mkdir "$L" 2>/dev/null; do
    if stale; then reclaim; continue; fi
    waited=$(( $(date +%s) - start ))
    if [ "$waited" -ge "$WAIT" ]; then
      echo "dblock: the local database lock is still busy after ${waited}s. Owner: $(owner). Lock: $L" >&2
      exit 75
    fi
    if [ "$said" = 0 ] || [ $(( waited - said )) -ge 60 ]; then
      said="$waited"; [ "$said" = 0 ] && said=1
      echo "dblock: waiting for the local database lock (owner: $(owner))" >&2
    fi
    sleep "$POLL"
  done
  echo "$$" > "$L/pid"
  echo "$SLUG pid $$ since $(date '+%Y-%m-%d %H:%M:%S')" > "$L/owner"
  release() { [ "$(owner_pid)" = "$$" ] && rm -rf "$L"; }
  trap release EXIT
  trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
  "$@"
  exit $?
  ;;
status)
  echo "Lock: $L"
  if [ -d "$L" ]; then
    pid="$(owner_pid)"
    if alive "$pid"; then echo "Held by: $(owner) (running)"; else echo "Held by: $(owner) (owner is not running: the next build takes it)"; fi
  else echo "Free."; fi
  ;;
unlock)
  [ -d "$L" ] || { echo "No lock held."; exit 0; }
  pid="$(owner_pid)"
  if alive "$pid" && [ "${2:-}" != "--yes" ]; then
    echo "Lock owner: $(owner) — that process is still running."
    printf 'Remove the lock anyway? [y/N] '; read -r a
    [ "$a" = "y" ] || exit 0
  fi
  rm -rf "$L" && echo "Lock removed."
  ;;
path) echo "$L" ;;
*) sed -n '2,13p' "$0"; exit 2 ;;
esac
