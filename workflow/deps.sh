#!/usr/bin/env bash
# KedgeDev: install a worktree's dependencies fast.
#   deps.sh <source checkout> <worktree>     (output goes to <worktree>/.kedge-install.log)
# The source is the main checkout, or another worktree that already has node_modules.
# npm, yarn, bun: clone every node_modules folder of the source (the root and each workspace package;
# APFS clone on macOS: seconds, almost no disk), then run the package manager only if the lockfile differs.
# pnpm: `pnpm install --offline --frozen-lockfile` (links from the pnpm store), then a normal install if that fails.
# Without node_modules in the source: a normal install.
# On failure it writes <worktree>/.kedge-install.failed (parallel.sh and the queue runner check it).
set -uo pipefail
SRC="$1"; WT="$2"
LOG="$WT/.kedge-install.log"
FAILED="$WT/.kedge-install.failed"
rm -f "$FAILED"

clone_dir() {  # copy-on-write clone where supported, plain copy otherwise; a failed try leaves no partial target
  rm -rf "$2"; cp -cR "$1" "$2" 2>/dev/null && return 0
  rm -rf "$2"; cp -R --reflink=auto "$1" "$2" 2>/dev/null && return 0
  rm -rf "$2"; cp -R "$1" "$2"
}
lockfile() { for f in package-lock.json pnpm-lock.yaml yarn.lock bun.lockb bun.lock; do [ -f "$1/$f" ] && { echo "$f"; return; }; done; }
full_install() {
  ( cd "$WT" || exit 1
    if   [ -f package-lock.json ]; then npm ci --no-audit --no-fund
    elif [ -f pnpm-lock.yaml ];    then pnpm install --frozen-lockfile
    elif [ -f yarn.lock ];         then yarn install --frozen-lockfile
    elif [ -f bun.lockb ] || [ -f bun.lock ]; then bun install
    elif [ -f package.json ];      then npm install --no-audit --no-fund
    fi )
}
quick_install() {  # after a clone, bring node_modules in line with this worktree's lockfile
  ( cd "$WT" || exit 1
    if   [ -f package-lock.json ]; then npm install --prefer-offline --no-audit --no-fund
    elif [ -f yarn.lock ];         then yarn install --prefer-offline
    elif [ -f bun.lockb ] || [ -f bun.lock ]; then bun install
    fi )
}

{
  [ -f "$WT/package.json" ] || { echo "no package.json, nothing to install"; exit 0; }
  [ -d "$WT/node_modules" ] && { echo "node_modules already present"; exit 0; }
  lf="$(lockfile "$WT")"
  rc=0
  if [ "$lf" = pnpm-lock.yaml ]; then
    echo "pnpm: offline install from the store"
    ( cd "$WT" && pnpm install --offline --frozen-lockfile ) || { echo "offline install failed: normal install"; full_install; } || rc=$?
  elif [ -d "$SRC/node_modules" ]; then
    n=0
    while IFS= read -r d; do
      rel="${d#"$SRC"/}"; parent="$(dirname "$rel")"
      [ -f "$WT/$parent/package.json" ] || continue     # this package does not exist in the worktree
      echo "cloning $rel"
      clone_dir "$d" "$WT/$rel" || { echo "clone failed: $rel"; rc=1; }
      n=$((n + 1))
    done <<EOF
$(find "$SRC" \( -name .git -o -name .kedge-logs \) -prune -o -type d -name node_modules -prune -print 2>/dev/null)
EOF
    echo "cloned $n node_modules folder(s) from $SRC"
    if [ "$rc" = 0 ] && [ -n "$lf" ] && cmp -s "$SRC/$lf" "$WT/$lf"; then
      echo "lockfile identical to the source: done"
    else
      echo "lockfile differs from the source (or a clone failed): updating"; quick_install || rc=$?
    fi
  else
    echo "source has no node_modules: full install"; full_install || rc=$?
  fi
  if [ "$rc" != 0 ]; then echo "install failed (exit $rc)"; echo "$rc" > "$FAILED"; exit "$rc"; fi
  echo "install finished"
} > "$LOG" 2>&1
