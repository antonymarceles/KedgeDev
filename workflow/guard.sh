#!/usr/bin/env bash
# KedgeDev guard: Claude Code PreToolUse hook on Bash, written into each build worktree by build-hooks.sh.
# It blocks commands that reach remote environments or destroy the shared local database:
# git push, deploy and publish commands, remote Supabase commands, `supabase stop`, and database
# URLs that are not local. Exit 2 blocks the command and shows the reason to Claude.
# Test a command by hand:  bash guard.sh --check "supabase db push"
if [ "${1:-}" = "--check" ]; then
  INPUT="$(python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]}}))' "$2")"
else
  INPUT="$(cat 2>/dev/null || true)"
fi
command -v python3 >/dev/null 2>&1 || exit 0
printf '%s' "$INPUT" | python3 -c '
import json, re, shlex, sys
try:
    cmd = json.load(sys.stdin).get("tool_input", {}).get("command", "")
except Exception:
    sys.exit(0)
if not isinstance(cmd, str) or not cmd.strip():
    sys.exit(0)

LOCAL = re.compile(r"^(localhost|127\.0\.0\.1|0\.0\.0\.0|host\.docker\.internal|\[::1\]|::1|db|postgres|supabase_db_[\w-]*)$", re.I)
reasons = []
def J(s): return " ".join(s)

# Database URLs anywhere in the command
for m in re.finditer(r"postgres(?:ql)?://(?:[^@\s\"\x27/]*@)?(\[[^\]]+\]|[^:/?\s\"\x27]+)", cmd):
    if not LOCAL.match(m.group(1)):
        reasons.append(f"database URL with the remote host {m.group(1)}")

# Split into simple commands
parts = re.split(r"\|\||&&|[;|&\n]|\$\(|`|\(|\)", cmd)
WRAPPERS = {"sudo", "command", "time", "exec", "env", "nohup", "npx", "bunx", "xargs"}
def words(p):
    try:
        return shlex.split(p, posix=True)
    except ValueError:
        return p.split()
def subcmd(w, n, skip_opts_with_value=()):
    out, i = [], 1
    while i < len(w) and len(out) < n:
        t = w[i]
        if t.startswith("-"):
            if t in skip_opts_with_value: i += 1
        else:
            out.append(t)
        i += 1
    return out

def norm(w):
    while w and (re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", w[0]) or w[0] in WRAPPERS or w[0] in ("-y", "--yes")):
        w = w[1:]
    if w and w[0] == "timeout":
        w = w[1:]
        while w and w[0].startswith("-"): w = w[1:]
        w = w[1:]
        return norm(w)
    if len(w) >= 2 and w[0] in ("pnpm", "yarn") and w[1] in ("dlx", "exec"):
        w = w[2:]
    if w:
        w = [w[0].rsplit("/", 1)[-1]] + w[1:]
    return w

def check(w):
    w = norm(w)
    if not w:
        return
    if w[0] in ("bash", "sh") and len(w) > 2 and w[1].endswith("dblock.sh") and "--" in w:
        check(w[w.index("--") + 1:])
        return
    tool, flags = w[0], [t.split("=", 1)[0] for t in w if t.startswith("--")]
    if tool == "git":
        s = subcmd(w, 1, ("-C", "-c", "--git-dir", "--work-tree"))
        if s[:1] == ["push"]:
            reasons.append("git push (builds are local only)")
    elif tool == "supabase":
        s = subcmd(w, 3, ("--workdir", "-o", "--output", "--schema", "-s", "--profile"))
        local = "--local" in flags
        for f in ("--linked", "--db-url", "--project-ref", "--project-id"):
            if f in flags:
                reasons.append(f"supabase with {f} (remote project)")
        s2 = s[:2]
        if s[:1] == ["stop"]:
            reasons.append("supabase stop (stops the shared local database; --no-backup deletes its data)")
        elif s[:1] in (["link"], ["unlink"], ["secrets"], ["projects"], ["branches"], ["orgs"], ["sso"], ["domains"], ["vanity-subdomains"], ["network-bans"], ["network-restrictions"], ["ssl-enforcement"], ["postgres-config"], ["snippets"], ["backups"], ["encryption"]):
            reasons.append(f"supabase {s[0]} (remote project)")
        elif s2 in (["db", "push"], ["db", "pull"], ["db", "remote"], ["functions", "deploy"], ["functions", "delete"], ["functions", "download"], ["config", "push"], ["migration", "repair"], ["migration", "fetch"], ["migration", "squash"]):
            reasons.append(f"supabase {s2[0]} {s2[1]} (remote project or applied migrations)")
        elif s2 in (["db", "dump"], ["inspect", "db"], ["storage", "ls"], ["storage", "cp"], ["storage", "mv"], ["storage", "rm"]) or s[:1] == ["storage"]:
            if not local:
                reasons.append(f"supabase {J(s2)} without --local (defaults to the linked remote project)")
    elif tool in ("vercel", "heroku", "flyctl", "fly", "netlify", "firebase", "wrangler", "railway", "serverless", "sls", "amplify", "eas", "terraform", "kubectl", "helm"):
        s = subcmd(w, 2)
        deny = {
            "vercel": lambda s: not s or s[0] in ("deploy", "--prod", "promote", "redeploy", "alias", "rollback", "env", "remove", "rm"),
            "heroku": lambda s: True,
            "flyctl": lambda s: s[:1] in (["deploy"], ["secrets"], ["apps"], ["machine"], ["scale"]),
            "netlify": lambda s: s[:1] in (["deploy"], ["env:set"], ["env:unset"]),
            "firebase": lambda s: s[:1] in (["deploy"], ["hosting:channel:deploy"]) or (s and s[0].startswith("functions:")),
            "wrangler": lambda s: s[:1] in (["deploy"], ["publish"], ["secret"]) or s[:2] in (["pages", "deploy"], ["d1", "execute"]),
            "railway": lambda s: s[:1] in (["up"], ["redeploy"], ["variables"]),
            "serverless": lambda s: s[:1] in (["deploy"], ["remove"]),
            "amplify": lambda s: s[:1] in (["publish"], ["push"]),
            "eas": lambda s: s[:1] in (["submit"], ["update"]),
            "terraform": lambda s: s[:1] in (["apply"], ["destroy"], ["import"]),
            "kubectl": lambda s: s[:1] in (["apply"], ["delete"], ["create"], ["replace"], ["patch"], ["rollout"], ["scale"], ["set"]),
            "helm": lambda s: s[:1] in (["install"], ["upgrade"], ["uninstall"], ["rollback"]),
        }
        deny["fly"] = deny["flyctl"]; deny["sls"] = deny["serverless"]
        if deny[tool](s):
            reasons.append(f"{tool} {J(s)} (deploy or remote change)".rstrip())
    elif tool == "gh":
        s = subcmd(w, 2, ("-R", "--repo"))
        if s[:2] in (["pr", "create"], ["pr", "merge"], ["release", "create"], ["repo", "sync"], ["secret", "set"], ["workflow", "run"]):
            reasons.append(f"gh {J(s)} (remote change)")
    elif tool in ("npm", "pnpm", "yarn", "bun"):
        s = subcmd(w, 2, ("--prefix", "-C", "--filter", "-w", "--workspace", "--cwd"))
        if s[:1] == ["publish"] or s[:2] == ["npm", "publish"]:
            reasons.append(f"{tool} publish")
        script = s[1] if s[:1] in (["run"], ["run-script"]) and len(s) > 1 else (s[0] if tool in ("yarn", "pnpm", "bun") and s else "")
        if re.match(r"^(deploy|release|publish|ship)([:._-]|$)", script or ""):
            reasons.append(f"{tool} script {script} (deploy or release)")
    elif tool in ("psql", "pg_dump", "pg_restore", "pg_dumpall"):
        for i, t in enumerate(w):
            host = None
            if t in ("-h", "--host") and i + 1 < len(w): host = w[i + 1]
            elif t.startswith("--host="): host = t.split("=", 1)[1]
            elif t.startswith("-h") and len(t) > 2: host = t[2:]
            if host and not LOCAL.match(host):
                reasons.append(f"{tool} to the remote host {host}")

for p in parts:
    check(words(p))

if reasons:
    seen = []
    for r in reasons:
        if r not in seen: seen.append(r)
    print("KedgeDev guard blocked this command: " + "; ".join(seen) + ". Builds work locally only (see the Forbidden list in .claude/workflow/stack.md). Do not try another form of this command. If the user needs it, tell the user to run it.", file=sys.stderr)
    sys.exit(2)
sys.exit(0)
'
