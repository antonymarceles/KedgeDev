#!/usr/bin/env bash
# KedgeDev: give a worktree its own local Supabase stack, so database builds can run at the same time.
#   own-db.sh setup <worktree> <slug> [<env file> ...]
#       allocate a slot, shift the local ports (54000-54999) in supabase/config.toml by slot*100,
#       rename the project, point the worktree's env files at the new ports, then `supabase start` there.
#       Env files: the ones given (relative to the worktree; parallel.sh passes the ones it copied),
#       otherwise every git-ignored .env* file in the worktree.
#   own-db.sh start <worktree> <slug>    `supabase start` only (setup has run)
#   own-db.sh sync-config <worktree> <slug>
#       stage the build's real config.toml edits: reverse the port shift on a copy, compare it with HEAD,
#       and put the reversed copy in the index (the shifted file stays in the work tree, hidden by skip-worktree).
#       /feature-build runs this before each commit in an own-database worktree.
#   own-db.sh stop  <worktree> <slug>    `supabase stop --no-backup` there and free the slot
# Each stack runs its own Docker containers (expect ~1-1.5 GB of memory each without Studio and logging).
# KEDGE_OWN_DB_EXCLUDE (default studio,imgproxy,logflare,vector) lists the services not started.
set -euo pipefail
ACTION="${1:-}"; WT="${2:-}"; SLUG="${3:-}"
[ -n "$ACTION" ] && [ -n "$WT" ] && [ -n "$SLUG" ] || { echo "usage: own-db.sh setup|start|sync-config|stop <worktree> <slug>"; exit 1; }
shift 3
WT="$(cd "$WT" && pwd)"
COMMON="$(git -C "$WT" rev-parse --path-format=absolute --git-common-dir)"
SLOTS="$COMMON/kedge-own-db"; mkdir -p "$SLOTS"
CFG="$WT/supabase/config.toml"
MARKER="$WT/.kedge-own-db"

start_stack() {
  local ex="${KEDGE_OWN_DB_EXCLUDE-studio,imgproxy,logflare,vector}"
  echo "Starting the own database for $SLUG (first start can take a few minutes)..."
  if [ -n "$ex" ] && ( cd "$WT" && supabase start -x "$ex" ) > "$WT/.kedge-own-db.log" 2>&1; then :
  elif ( cd "$WT" && supabase start ) >> "$WT/.kedge-own-db.log" 2>&1; then :   # older CLI without -x, or unknown service names
  else echo "supabase start failed for $SLUG; see $WT/.kedge-own-db.log"; return 1; fi
  echo "Own database for $SLUG is running."
}

case "$ACTION" in
setup)
  [ -f "$CFG" ] || { echo "No supabase/config.toml in $WT; --own-db needs a Supabase project."; exit 1; }
  command -v supabase >/dev/null 2>&1 || { echo "Supabase CLI not found."; exit 1; }
  # Slot: this slug's slot if it has one, otherwise the first free one (noclobber makes the claim atomic).
  slot=""
  for n in 1 2 3 4 5 6 7 8 9; do [ "$(cat "$SLOTS/$n" 2>/dev/null)" = "$SLUG" ] && { slot=$n; break; }; done
  if [ -z "$slot" ]; then
    for n in 1 2 3 4 5 6 7 8 9; do
      if ( set -o noclobber; echo "$SLUG" > "$SLOTS/$n" ) 2>/dev/null; then slot=$n; break; fi
    done
  fi
  [ -n "$slot" ] || { echo "All 9 own-database slots are in use; clean finished builds first."; exit 1; }

  if [ $# -gt 0 ]; then ENVS="$(printf '%s\n' "$@")"
  else ENVS="$(git -C "$WT" ls-files --others --ignored --exclude-standard 2>/dev/null | grep -E '(^|/)\.env[^/]*$' | grep -v node_modules || true)"; fi
  MAIN_WT="$(git -C "$WT" worktree list --porcelain | sed -n '1s/^worktree //p')"

  if [ -f "$MARKER" ] && ! grep -qx 'state=done' "$MARKER"; then
    # An earlier setup stopped half way: start again from the committed config and the main checkout's env files.
    echo "Earlier own-db setup for $SLUG did not finish: redoing it."
    git -C "$WT" show HEAD:supabase/config.toml > "$CFG"
    while IFS= read -r f; do [ -n "$f" ] && [ -f "$MAIN_WT/$f" ] && cp "$MAIN_WT/$f" "$WT/$f"; done <<< "$ENVS"
    rm -f "$MARKER"
  fi
  if [ ! -f "$MARKER" ]; then
    CFG="$CFG" SLOT="$slot" SLUG="$SLUG" WT="$WT" MARKER="$MARKER" ENVS="$ENVS" python3 - <<'PY'
import os, re
cfg, slot, slug, wt, marker = os.environ["CFG"], int(os.environ["SLOT"]), os.environ["SLUG"], os.environ["WT"], os.environ["MARKER"]
text = open(cfg).read()
# Shift only local service ports (54000-54999). Other ports (e.g. [auth.email.smtp] port, a remote server) stay.
moved, out, section = {}, [], ""
for line in text.splitlines(keepends=True):
    h = re.match(r'^\s*\[([^\]]+)\]', line)
    if h: section = h.group(1).strip()
    m = re.match(r'^(\s*[A-Za-z_]*port\s*=\s*)(\d+)(.*)$', line, flags=re.S)
    if m and not section.startswith("auth.email.smtp") and 54000 <= int(m.group(2)) <= 54999:
        old = int(m.group(2)); new = old + slot * 100
        moved[old] = new
        line = f"{m.group(1)}{new}{m.group(3)}"
    out.append(line)
new_text = "".join(out)
new_text = re.sub(r'^(\s*project_id\s*=\s*")([^"]*)(")', lambda m: f'{m.group(1)}{m.group(2)}-{slug}{m.group(3)}', new_text, count=1, flags=re.M)
# 1. marker first (state=pending), so a failure later is detected and redone, never shifted twice
with open(marker, "w") as f:
    f.write(f"slot={slot}\nslug={slug}\n" + "".join(f"port {o} -> {n}\n" for o, n in sorted(moved.items())) + "state=pending\n")
open(os.path.join(wt, ".kedge-own-db.tmp"), "w").write(new_text)
PY
    # 2. hide the shifted file from git, 3. write config.toml, 4. env files, 5. state=done
    git -C "$WT" update-index --skip-worktree supabase/config.toml
    mv "$WT/.kedge-own-db.tmp" "$CFG"
    MARKER="$MARKER" WT="$WT" ENVS="$ENVS" python3 - <<'PY'
import os, re
marker, wt = os.environ["MARKER"], os.environ["WT"]
moved = {int(a): int(b) for a, b in re.findall(r'^port (\d+) -> (\d+)$', open(marker).read(), flags=re.M)}
if moved:
    pat = re.compile(r'((?:127\.0\.0\.1|localhost):)(' + "|".join(str(p) for p in moved) + r')\b')
    for rel in [l for l in os.environ["ENVS"].splitlines() if l.strip()]:
        p = os.path.join(wt, rel)
        if not os.path.isfile(p): continue
        s = open(p).read()
        t = pat.sub(lambda m: f"{m.group(1)}{moved[int(m.group(2))]}", s)   # one pass: a port is never shifted twice
        if t != s:
            open(p, "w").write(t); print(f"  {rel}: ports moved to slot")
open(marker, "a").write("state=done\n")
PY
  fi
  echo "Own database for $SLUG: slot $slot (local ports +$((slot * 100)))."
  [ "${KEDGE_OWN_DB_NO_START:-0}" = 1 ] || start_stack
  ;;
start)
  start_stack
  ;;
sync-config)
  [ -f "$MARKER" ] || { echo "No own database in this worktree; nothing to do."; exit 0; }
  CFG="$CFG" MARKER="$MARKER" SLUG="$SLUG" python3 - > "$WT/.kedge-own-db.cfg" <<'PY'
import os, re, sys
marker = open(os.environ["MARKER"]).read()
back = {int(b): int(a) for a, b in re.findall(r'^port (\d+) -> (\d+)$', marker, flags=re.M)}
slug = re.search(r'^slug=(.*)$', marker, flags=re.M)
slug = slug.group(1) if slug else os.environ["SLUG"]
out, section = [], ""
for line in open(os.environ["CFG"]).read().splitlines(keepends=True):
    h = re.match(r'^\s*\[([^\]]+)\]', line)
    if h: section = h.group(1).strip()
    m = re.match(r'^(\s*[A-Za-z_]*port\s*=\s*)(\d+)(.*)$', line, flags=re.S)
    if m and not section.startswith("auth.email.smtp") and int(m.group(2)) in back:
        line = f"{m.group(1)}{back[int(m.group(2))]}{m.group(3)}"
    out.append(line)
text = re.sub(r'^(\s*project_id\s*=\s*")([^"]*?)-' + re.escape(slug) + r'(")', r'\g<1>\g<2>\g<3>', "".join(out), count=1, flags=re.M)
sys.stdout.write(text)
PY
  if git -C "$WT" show HEAD:supabase/config.toml 2>/dev/null | cmp -s - "$WT/.kedge-own-db.cfg"; then
    echo "supabase/config.toml: no real changes."
  else
    blob="$(git -C "$WT" hash-object -w "$WT/.kedge-own-db.cfg")"
    git -C "$WT" update-index --cacheinfo "100644,$blob,supabase/config.toml"
    git -C "$WT" update-index --skip-worktree supabase/config.toml
    echo "supabase/config.toml: staged the build's changes (ports and project_id as on the base branch)."
  fi
  rm -f "$WT/.kedge-own-db.cfg"
  ;;
stop)
  if [ -f "$MARKER" ]; then ( cd "$WT" && supabase stop --no-backup ) >/dev/null 2>&1 || true; fi
  for n in 1 2 3 4 5 6 7 8 9; do [ "$(cat "$SLOTS/$n" 2>/dev/null)" = "$SLUG" ] && rm -f "$SLOTS/$n"; done
  true
  ;;
*) echo "usage: own-db.sh setup|start|sync-config|stop <worktree> <slug>"; exit 1 ;;
esac
