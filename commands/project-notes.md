---
description: Generate or refresh the "## Project notes" section of .claude/workflow/stack.md from the actual repo
argument-hint: [optional focus, e.g. "tenancy" to refresh only that part]
---

Fill in the "## Project notes" section at the bottom of .claude/workflow/stack.md. Keep everything above that section unchanged and don't modify any other file.

Focus: $ARGUMENTS (if empty, all sections).

Read the top of .claude/workflow/stack.md first for the detected stack and tenant boundary. Then inspect the repo (package.json / pyproject scripts, test and build config, tsconfig, supabase/ or other backend folders, src/ structure, .env.example) and write short one-line bullets under these subheadings. Skip a subheading entirely if it doesn't apply to this stack.

1. **Commands:** exact scripts for dev, unit tests, a single test file, type check, lint, build. If one doesn't exist, write "none" (don't invent one).
2. **Backend / data:** where the DB client is created; generated types file and the exact command to regenerate it; backend functions or endpoints and what each does in a few words; shared backend code. For Supabase: edge function names, `supabase/functions/_shared`, how migrations are named.
3. **Tenancy** (only if a tenant boundary is set): tenant column name(s), the membership table, the helper/function access policies use to resolve the current user's tenant, and where the frontend reads the current tenant (context/hook name).
4. **Roles:** role names and where they're defined and checked.
5. **Structure:** where features, pages/routes, hooks, shared components and UI-library components live; path aliases (e.g. `@/`).
6. **Conventions:** data-fetching key pattern, how mutations invalidate, validation schema location, toast/error handling pattern.
7. **External services:** each integration and the function/module that talks to it (e.g. video token minting, whiteboard persistence, AI provider and which functions call it); required env vars by name only, never values.
8. **Gotchas:** anything non-obvious (generated files not to edit, migration naming, test setup quirks).

Rules:
- Only write what you can verify in the code. Mark anything uncertain with "(unverified)".
- If the section already has content, update it in place: keep every line marked "(manual)" exactly as written, fix lines that are now wrong, add what's missing, remove what no longer exists.
- Keep the whole section under 40 lines.
- Then show me the section.
