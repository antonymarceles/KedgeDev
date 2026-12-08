#!/usr/bin/env bash
# KedgeDev installer: lean ECC + feature/audit/notes/regression commands, tailored to the
# detected stack. Run from the root of any git repo:
#   bash ~/kedge/install.sh [--tenant <name>] [--update] [--notes | --no-notes] [--no-egm]
# First run: installs ECC (pinned), prunes to the detected stack, adds the workflow.
# --update (or any later run): refreshes commands, rules and stack.md, adds components
# for newly detected stacks, never reinstalls or re-prunes ECC.
# Project notes: generated automatically with the Claude Code CLI when still a placeholder.
# --notes forces a refresh (keeps lines marked "(manual)"); --no-notes skips it.
# Installs Google's EGM design-review plugin for Claude Code (user-level); --no-egm skips it.
set -euo pipefail

KIT_VERSION="1.0.0"
ECC_TAG="v2.2.3"
ECC_SHA="c05b2d6614f62f6db0047669aa4eefb223d478f9"   # the commit of ECC_TAG; a moved tag cannot change what runs
EGM_SHA="72d06f52a2482885d9a64bd24b291c6e8628942c"   # pinned EGM plugin commit (google/elephant-goldfish-model)
KIT_DIR="$(cd "$(dirname "$0")" && pwd)"
TENANT=""
UPDATE=0
NOTES=auto
EGM=1
SKIP_GIT_CHECKS="${SKIP_GIT_CHECKS:-0}"

while [ $# -gt 0 ]; do
  case "$1" in
    --tenant) [ $# -ge 2 ] && [ -n "$2" ] || { echo "--tenant needs a value, e.g. --tenant organization"; exit 1; }
              TENANT="$2"; shift 2 ;;
    --update) UPDATE=1; shift ;;
    --notes) NOTES=force; shift ;;
    --no-notes) NOTES=skip; shift ;;
    --no-egm) EGM=0; shift ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

in_list() { case " $(echo $2) " in *" $1 "*) return 0;; *) return 1;; esac; }
has_file() { for f in "$@"; do [ -e "$f" ] && return 0; done; return 1; }

# ---- Preconditions ----------------------------------------------------------
TOP="$(git rev-parse --show-toplevel 2>/dev/null)" && [ "$(cd "$TOP" && pwd -P)" = "$(pwd -P)" ] \
  || { echo "Run this from a git repo root."; exit 1; }
GV="$(git --version | sed -n 's/^git version \([0-9]*\)\.\([0-9]*\).*/\1 \2/p')"
if [ "${GV% *}" -lt 2 ] || { [ "${GV% *}" -eq 2 ] && [ "${GV#* }" -lt 31 ]; }; then
  echo "KedgeDev needs git 2.31 or newer (found $(git --version))."; exit 1
fi
command -v node >/dev/null || { echo "Node 18+ is required."; exit 1; }
[ -f .claude-flow/config.yaml ] && { echo "Ruflo is installed in this repo. Remove it first; don't stack harnesses."; exit 1; }
[ -f .claude/ecc/install-state.json ] && UPDATE=1

if [ "$SKIP_GIT_CHECKS" != "1" ]; then
  [ -z "$(git status --porcelain)" ] || { echo "Commit or stash changes first."; exit 1; }
  BR="$(git rev-parse --abbrev-ref HEAD)"
  if [ "$BR" = "main" ] || [ "$BR" = "master" ]; then
    git checkout -b kedge-setup 2>/dev/null || git checkout kedge-setup
  fi
fi

# ---- Stack detection --------------------------------------------------------
HAS_REACT=0; HAS_VITE=0; HAS_TS=0; HAS_SUPABASE=0; HAS_PY=0
[ -f package.json ] && grep -q '"react"' package.json && HAS_REACT=1
has_file vite.config.ts vite.config.js vite.config.mts vite.config.mjs && HAS_VITE=1
has_file tsconfig.json && HAS_TS=1
has_file supabase/config.toml supabase/migrations && HAS_SUPABASE=1
has_file pyproject.toml requirements.txt setup.py Pipfile && HAS_PY=1

STACK=""
[ $HAS_REACT = 1 ] && STACK="$STACK react"
[ $HAS_VITE = 1 ] && STACK="$STACK vite"
[ $HAS_TS = 1 ] && STACK="$STACK typescript"
[ $HAS_SUPABASE = 1 ] && STACK="$STACK supabase"
[ $HAS_PY = 1 ] && STACK="$STACK python"
echo "Detected stack:${STACK:- (none — generic setup)}"

# ---- Keep lists (base + per stack) ------------------------------------------
SKILLS_CORE="tdd-workflow verification-loop strategic-compact continuous-learning \
continuous-learning-v2 e2e-testing error-handling git-workflow codebase-onboarding \
context-budget plan-canvas hookify-rules configure-ecc ecc-guide"
SKILLS_ADD="security-review api-design backend-patterns cost-aware-llm-pipeline"
AGENTS="planner architect code-architect code-explorer code-reviewer security-reviewer \
tdd-guide build-error-resolver refactor-cleaner silent-failure-hunter performance-optimizer e2e-runner"
COMMANDS="plan feature-dev code-review review-pr build-fix quality-gate test-coverage \
refactor-clean security-scan checkpoint save-session resume-session sessions learn learn-eval \
instinct-status evolve prune hookify hookify-configure hookify-help hookify-list plan-canvas \
ecc-guide update-docs aside cost-report"
RULES="common"
BACKEND_REVIEWER=""

if [ $HAS_REACT = 1 ]; then
  SKILLS_ADD="$SKILLS_ADD react-patterns react-performance react-testing frontend-patterns frontend-a11y"
  AGENTS="$AGENTS react-reviewer react-build-resolver typescript-reviewer"
  COMMANDS="$COMMANDS react-review react-build react-test"
  RULES="$RULES react"
fi
[ $HAS_VITE = 1 ] && SKILLS_ADD="$SKILLS_ADD vite-patterns"
if [ $HAS_TS = 1 ]; then
  AGENTS="$AGENTS typescript-reviewer"; RULES="$RULES typescript"; BACKEND_REVIEWER="typescript-reviewer"
fi
if [ $HAS_SUPABASE = 1 ]; then
  SKILLS_ADD="$SKILLS_ADD postgres-patterns database-migrations"
  AGENTS="$AGENTS database-reviewer typescript-reviewer"; BACKEND_REVIEWER="typescript-reviewer"
fi
if [ $HAS_PY = 1 ]; then
  SKILLS_ADD="$SKILLS_ADD python-patterns python-testing database-migrations"
  AGENTS="$AGENTS python-reviewer database-reviewer"; COMMANDS="$COMMANDS python-review"
  RULES="$RULES python"; BACKEND_REVIEWER="${BACKEND_REVIEWER:+$BACKEND_REVIEWER and }python-reviewer"
fi
SKILLS_ALL="$SKILLS_CORE $SKILLS_ADD"

# ---- Fetch ECC (pinned to a commit) -----------------------------------------
TMP="$(mktemp -d)"; ECC_DIR="$TMP/ecc"
trap 'rm -rf "$TMP"' EXIT
fetch_pinned() {  # $1 repo URL, $2 commit, $3 dir: fetch exactly that commit and check it
  mkdir -p "$3"
  git -C "$3" init -q
  git -C "$3" fetch -q --depth 1 "$1" "$2" || { echo "Could not fetch $1 at $2."; return 1; }
  git -C "$3" -c advice.detachedHead=false checkout -q FETCH_HEAD
  [ "$(git -C "$3" rev-parse HEAD)" = "$2" ] || { echo "Fetched $1 is not commit $2. Stopping."; return 1; }
}
# Update mode needs ECC only when a component is missing (a new stack, or a deleted file).
missing_components() {
  local s a c r
  for s in $SKILLS_ALL; do [ -d ".claude/skills/$s" ] || echo "skill $s"; done
  for a in $AGENTS; do [ -f ".claude/agents/$a.md" ] || echo "agent $a"; done
  for c in $COMMANDS; do [ -f ".claude/commands/$c.md" ] || echo "command $c"; done
  for r in $RULES; do [ -d ".claude/rules/ecc/$r" ] || echo "rules $r"; done
}
NEED_ECC=1
if [ $UPDATE = 1 ] && [ -z "$(missing_components)" ]; then NEED_ECC=0; fi
if [ $NEED_ECC = 1 ]; then
  fetch_pinned https://github.com/affaan-m/ECC "$ECC_SHA" "$ECC_DIR"
  # ECC's own dependencies are needed only to run its installer (first run)
  [ $UPDATE = 0 ] && { (cd "$ECC_DIR" && npm ci --ignore-scripts --no-audit --no-fund >/dev/null 2>&1) || true; }
else
  echo "All components present: ECC not fetched."
fi

# ---- First run: ECC core install + prune ------------------------------------
if [ $UPDATE = 0 ]; then
  # Names that exist before the ECC install belong to the user: the prune below never removes them.
  names() { local x; for x in "$@"; do [ -e "$x" ] && printf '%s ' "$(basename "$x" .md)"; done; return 0; }
  PRE_SKILLS="$(names .claude/skills/*/)"
  PRE_AGENTS="$(names .claude/agents/*.md)"
  PRE_COMMANDS="$(names .claude/commands/*.md)"
  echo "Installing ECC $ECC_TAG (core profile)..."
  node "$ECC_DIR/scripts/ecc.js" install --target claude-project --profile core --enable-hooks >/dev/null
  for d in .claude/skills/*/; do n="$(basename "$d")"
    [ -d "$ECC_DIR/skills/$n" ] && ! in_list "$n" "$SKILLS_ALL" && ! in_list "$n" "$PRE_SKILLS" && rm -rf "$d"; done
  for f in .claude/agents/*.md; do n="$(basename "$f" .md)"
    [ -f "$ECC_DIR/agents/$n.md" ] && ! in_list "$n" "$AGENTS" && ! in_list "$n" "$PRE_AGENTS" && rm -f "$f"; done
  for f in .claude/commands/*.md; do n="$(basename "$f" .md)"
    [ -f "$ECC_DIR/commands/$n.md" ] && ! in_list "$n" "$COMMANDS" && ! in_list "$n" "$PRE_COMMANDS" && rm -f "$f"; done
  for d in .claude/rules/ecc/*/; do n="$(basename "$d")"; in_list "$n" "$RULES" || rm -rf "$d"; done
  rm -f .claude/rules/ecc/README.md
  node -e '
  const fs=require("fs"),p=".claude/settings.json",s=JSON.parse(fs.readFileSync(p));
  s.env=Object.assign({},s.env,{ECC_SESSION_START_MAX_CHARS:"4000",ECC_MAX_INJECTED_INSTINCTS:"5",ECC_DISABLED_HOOKS:"stop:desktop-notify"});
  fs.writeFileSync(p,JSON.stringify(s,null,2)+"\n");'
else
  echo "Existing install found: updating workflow and adding any missing stack components."
fi

# ---- Remove ECC's Codex/other-harness bundle (both modes) -------------------
# ECC's agents-core module copies its .agents/ folder (a Codex plugin bundle with ~39
# unpruned skills) into .claude/.agents/. Claude Code doesn't use it; remove it.
if [ -f .claude/.agents/plugins/marketplace.json ] && grep -q '"ECC"' .claude/.agents/plugins/marketplace.json; then
  rm -rf .claude/.agents && echo "Removed unused .claude/.agents (ECC Codex bundle)."
fi

# ---- Add missing stack components (both modes) ------------------------------
mkdir -p .claude/skills .claude/agents .claude/commands .claude/rules/ecc
for s in $SKILLS_ALL; do
  [ -d ".claude/skills/$s" ] || { [ -d "$ECC_DIR/skills/$s" ] && cp -R "$ECC_DIR/skills/$s" .claude/skills/ || echo "warn: skill $s not in ECC $ECC_TAG"; }
done
for a in $AGENTS; do
  [ -f ".claude/agents/$a.md" ] || { [ -f "$ECC_DIR/agents/$a.md" ] && cp "$ECC_DIR/agents/$a.md" .claude/agents/ || echo "warn: agent $a not in ECC $ECC_TAG"; }
done
for c in $COMMANDS; do
  [ -f ".claude/commands/$c.md" ] || { [ -f "$ECC_DIR/commands/$c.md" ] && cp "$ECC_DIR/commands/$c.md" .claude/commands/ || echo "warn: command /$c not in ECC $ECC_TAG"; }
done
for r in $RULES; do
  if [ ! -d ".claude/rules/ecc/$r" ] && [ -d "$ECC_DIR/rules/$r" ]; then
    cp -R "$ECC_DIR/rules/$r" .claude/rules/ecc/
    find ".claude/rules/ecc/$r" -name '*.md' -exec perl -pi -e 's#\(\.\./\.\./skills/#(../../../skills/#g' {} +
  fi
done

# Database and security reviewers on Opus (highest-stakes findings)
for a in database-reviewer security-reviewer; do
  [ -f ".claude/agents/$a.md" ] && perl -pi -e 's/^model: sonnet\s*$/model: opus\n/' ".claude/agents/$a.md"
done

# ---- Workflow commands + rules (always refreshed) ---------------------------
cp "$KIT_DIR/agents/kedge-scribe.md" .claude/agents/kedge-scribe.md
cp "$KIT_DIR/commands/feature-plan.md" "$KIT_DIR/commands/feature-build.md" "$KIT_DIR/commands/code-audit.md" "$KIT_DIR/commands/project-notes.md" "$KIT_DIR/commands/regression-run.md" "$KIT_DIR/commands/feature-merge.md" "$KIT_DIR/commands/review-save.md" .claude/commands/
[ $HAS_SUPABASE = 1 ] && cp "$KIT_DIR/rules/supabase.md" .claude/rules/supabase.md

# ---- Library-specific audit checks -----------------------------------------
LIB_CHECKS=""
DEP_FILES=""
for f in package.json pyproject.toml requirements.txt Pipfile; do [ -f "$f" ] && DEP_FILES="$DEP_FILES $f"; done
while IFS='|' read -r pkg check; do
  [ -z "$pkg" ] && continue
  found=0
  for f in $DEP_FILES; do grep -qE "[\"' ]$pkg[\"'=<>~ @]|^$pkg([=<>~ ]|$)" "$f" 2>/dev/null && found=1; done
  [ -d supabase/functions ] && grep -rqE "(npm:|/)$pkg(@|[\"'/])" supabase/functions 2>/dev/null && found=1 || true
  if [ $found = 1 ]; then
    case "$LIB_CHECKS" in *"$check"*) ;; *) LIB_CHECKS="${LIB_CHECKS:+$LIB_CHECKS
}- $check" ;; esac
  fi
done < "$KIT_DIR/audit/libs.txt"

# ---- Parallel build helper --------------------------------------------------
mkdir -p .claude/workflow
cp "$KIT_DIR"/workflow/*.sh .claude/workflow/ && chmod +x .claude/workflow/*.sh
command -v tmux >/dev/null 2>&1 || echo "tip: install tmux (brew install tmux) so parallel builds and queues run in one coordinator window"

# ---- stack.md (tenant preserved across updates) -----------------------------
mkdir -p .claude/workflow
STACK_FILE=".claude/workflow/stack.md"
if [ -z "$TENANT" ] && [ -f "$STACK_FILE" ]; then
  TENANT="$(sed -n 's/^- \*\*Tenant boundary:\*\* \(.*\)$/\1/p' "$STACK_FILE" | head -1)"
  [ "$TENANT" = "none (single-tenant)" ] && TENANT=""
fi
{
  echo "# Project stack and workflow tooling"
  echo "<!-- Generated by KedgeDev $KIT_VERSION (ECC $ECC_TAG). Re-run install.sh to regenerate; edit the Project notes section freely. -->"
  echo
  echo "- **Detected stack:**${STACK:- generic}"
  echo "- **Tenant boundary:** ${TENANT:-none (single-tenant)}"
  [ -n "$TENANT" ] && echo "- Treat any path that lets one $TENANT read or write another $TENANT's data as Critical."
  echo "- **Backend language reviewer:** ${BACKEND_REVIEWER:-code-reviewer}"
  echo
  [ $HAS_SUPABASE = 1 ] && { cat "$KIT_DIR/stack/supabase.md"; echo; }
  [ $HAS_REACT = 1 ] && { cat "$KIT_DIR/stack/react.md"; echo; }
  [ $HAS_TS = 1 ] && { cat "$KIT_DIR/stack/typescript.md"; echo; }
  [ $HAS_PY = 1 ] && { cat "$KIT_DIR/stack/python.md"; echo; }
  [ $HAS_SUPABASE = 0 ] && { cat "$KIT_DIR/stack/generic.md"; echo; }
  echo "## Audit focus (used by /code-audit)"
  echo
  cat "$KIT_DIR/audit/base.md"; echo
  [ $HAS_SUPABASE = 1 ] && { cat "$KIT_DIR/audit/supabase.md"; echo; }
  [ $HAS_REACT = 1 ] && { cat "$KIT_DIR/audit/react.md"; echo; }
  [ $HAS_PY = 1 ] && { cat "$KIT_DIR/audit/python.md"; echo; }
  if [ -n "$LIB_CHECKS" ]; then
    echo "**External libraries (security-reviewer), detected in dependencies:**"
    printf '%s\n' "$LIB_CHECKS"
    echo
  fi
} > "$STACK_FILE.new"
# Keep any hand-written project notes from a previous stack.md
if [ -f "$STACK_FILE" ] && grep -q '^## Project notes' "$STACK_FILE"; then
  sed -n '/^## Project notes/,$p' "$STACK_FILE" >> "$STACK_FILE.new"
else
  printf '## Project notes\n- (Add project-specific commands, gotchas or conventions here; they survive updates.)\n' >> "$STACK_FILE.new"
fi
mv "$STACK_FILE.new" "$STACK_FILE"

# ---- CLAUDE.md pointer (once) -----------------------------------------------
if ! grep -qE "<!-- (kedge|claude-dev-kit) -->" CLAUDE.md 2>/dev/null; then
  cat >> CLAUDE.md <<'EOF'

<!-- kedge -->
## Feature workflow
- New features: `/feature-plan <description>` → I approve the plan → `/feature-build <plan path>`. When asked to build a feature, suggest this flow instead of coding directly.
- Stack, tenant boundary and tooling: .claude/workflow/stack.md
EOF
fi

# ---- EGM (Elephant-Goldfish Model) design-review plugin ---------------------
# Installed for your Claude Code user (all projects), from Google's repo.
# Pinned: the marketplace is a local copy of one checked commit (~/.kedge/egm/<commit>), not the moving GitHub branch.
EGM_STATUS="skipped (--no-egm)"
if [ $EGM = 1 ]; then
  if command -v claude >/dev/null 2>&1; then
    EGM_DIR="$HOME/.kedge/egm/$EGM_SHA"
    if [ "$(git -C "$EGM_DIR" rev-parse HEAD 2>/dev/null)" != "$EGM_SHA" ]; then
      rm -rf "$EGM_DIR"; fetch_pinned https://github.com/google/elephant-goldfish-model "$EGM_SHA" "$EGM_DIR" >"$TMP/egm.log" 2>&1 || true
    fi
    if [ "$(git -C "$EGM_DIR" rev-parse HEAD 2>/dev/null)" != "$EGM_SHA" ]; then
      EGM_STATUS="not installed: could not fetch EGM commit $EGM_SHA ($(tail -1 "$TMP/egm.log" | head -c 120))"
    else
      PINNED=1
      claude plugin marketplace add "$EGM_DIR" >>"$TMP/egm.log" 2>&1 \
        || claude plugin marketplace list 2>/dev/null | grep -qF "$EGM_DIR" || PINNED=0
      if claude plugin install egm@egm >>"$TMP/egm.log" 2>&1; then
        if [ $PINNED = 1 ]; then EGM_STATUS="installed or already present, pinned to ${EGM_SHA:0:12} (start a new Claude Code session to load it)"
        else EGM_STATUS="installed, but maybe NOT pinned: an 'egm' marketplace from another source may exist. To pin: claude plugin marketplace remove egm, then re-run install.sh"; fi
      else
        EGM_STATUS="install failed — run: claude plugin marketplace add $EGM_DIR && claude plugin install egm@egm ($(tail -1 "$TMP/egm.log" | head -c 120))"
      fi
    fi
  else
    EGM_STATUS="Claude Code CLI not found — re-run install.sh after installing it (EGM is pinned to ${EGM_SHA:0:12})"
  fi
fi

# ---- Project notes (Claude Code CLI, headless) ------------------------------
PLACEHOLDER="- (Add project-specific commands, gotchas or conventions here; they survive updates.)"
NOTES_STATUS="kept"
if grep -qF -- "$PLACEHOLDER" "$STACK_FILE"; then NOTES_EMPTY=1; else NOTES_EMPTY=0; fi
if [ "$NOTES" = "force" ] || { [ "$NOTES" = "auto" ] && [ $NOTES_EMPTY = 1 ]; }; then
  if command -v claude >/dev/null 2>&1; then
    echo "Generating project notes with Claude Code (Sonnet, read-only tools + edit)..."
    if claude -p "Follow the instructions in .claude/commands/project-notes.md exactly, with an empty focus. Edit only .claude/workflow/stack.md." \
         --model sonnet --allowedTools "Read" "Glob" "Grep" "Edit" >/dev/null 2>"$TMP/notes.err"; then
      if grep -qF -- "$PLACEHOLDER" "$STACK_FILE"; then
        NOTES_STATUS="not written (run /project-notes in Claude Code)"
      else
        NOTES_STATUS="generated (review them)"
      fi
    else
      NOTES_STATUS="failed: $(head -c 200 "$TMP/notes.err" | tr '\n' ' ') — run /project-notes in Claude Code"
    fi
  else
    NOTES_STATUS="Claude Code CLI not found — run /project-notes in Claude Code"
  fi
elif [ $NOTES_EMPTY = 1 ]; then
  NOTES_STATUS="skipped — run /project-notes in Claude Code"
fi

echo
echo "KedgeDev $KIT_VERSION done."
echo "  skills:   $(ls -d .claude/skills/*/ 2>/dev/null | wc -l | tr -d ' ')"
echo "  agents:   $(ls .claude/agents/*.md 2>/dev/null | wc -l | tr -d ' ')"
echo "  commands: $(ls .claude/commands/*.md 2>/dev/null | wc -l | tr -d ' ')"
echo "  rules:    $(ls .claude/rules/ecc 2>/dev/null | tr '\n' ' ')$( [ $HAS_SUPABASE = 1 ] && echo '+ supabase.md')"
echo "  tenant:   ${TENANT:-none}"
echo "  notes:    $NOTES_STATUS"
echo "  EGM:      $EGM_STATUS"
echo "Review the diff, commit, then reload VS Code. Check .claude/workflow/stack.md."
