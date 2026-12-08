---
description: Full read-only audit (code quality, security, database) with parallel specialist reviewers; writes docs/code-review/code-review-audit-<date>.md
argument-hint: [optional scope, e.g. a directory or feature area; empty = whole app]
---

Run a read-only audit of this app: code quality, security, and data layer. Do not modify any source files. The only file you write is the final report.

Scope: $ARGUMENTS (if empty, the whole app).

First read .claude/workflow/stack.md: it defines the stack, the tenant boundary, and the **Audit focus** checklists and reviewers for this project. If a tenant boundary is set, treat any path that lets one tenant read or write another tenant's data as Critical.

## PHASE 1 — Map (inline)
Use the code-explorer agent to produce a short map: directory layout, where tenant context is set and consumed (if multi-tenant), the auth flow, every table, access policy, migration, storage bucket and backend function/endpoint, and every place the client talks to the backend or an external service listed in stack.md. Keep the map under one page. Pass it to every agent in Phase 2 so none of them re-explores the repo.

## PHASE 2 — Specialist reviews (parallel)
Launch all of these agents in the same turn so they run concurrently. Give each the map, the scope, and its checklist from the Audit focus section of stack.md:

1. **database-reviewer** — the data layer checklist (skip if stack.md has no data layer).
2. **security-reviewer** — the security checklist plus the external-library checks, across the whole scope.
3. **The frontend reviewers listed in stack.md** (e.g. react-reviewer and typescript-reviewer), split by file set if useful — the frontend checklist (skip if no frontend).
4. **The backend language reviewer listed in stack.md** — the backend checklist (skip if it's already covered by item 3 on the same files).
5. **silent-failure-hunter** — backend functions and data-fetching code: swallowed errors, empty catches, missing error states in the UI, batch jobs that partially fail without reporting.
6. **code-reviewer** — overall architecture, duplication, dead code, and the riskiest modules by complexity times lack of tests.

## PHASE 3 — Consolidate (inline)
Deduplicate findings across agents and verify each Critical and High by re-reading the cited code. Drop anything you can't point to in a file and line. Create docs/code-review/ if it doesn't exist and write the report to docs/code-review/code-review-audit-<today as YYYY-MM-DD>.md; if that file exists, append -2, -3, etc. rather than overwriting. The report contains:
- **Summary:** counts by severity and the top 5 risks in one line each
- **Phase 1 codebase map**
- **Findings table:** ID, severity (Critical/High/Medium/Low), area (DB/Security/Frontend/Backend/Quality), file:line, issue, why it matters, suggested fix (one or two sentences, no code)
- **Tenant isolation** (multi-tenant projects only): every table, bucket and function with its isolation status: verified / gap / unclear
- **Fix plan:** prioritized batches, each sized to hand to `/feature-plan` one at a time

When the file is written, reply only with its path. Don't show the summary in chat, and don't start fixing anything.
