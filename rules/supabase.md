---
paths:
  - "supabase/**"
  - "src/**/supabase*"
  - "src/integrations/**"
---
# Supabase conventions

- Every tenant-owned table (see the tenant boundary in .claude/workflow/stack.md) has a tenant scope column and RLS enabled. New tables ship with RLS policies in the same migration; never rely on client-side filtering for isolation.
- Policies derive the caller's tenant from `auth.uid()` server-side, never from a value the client sends.
- Schema changes go through new files in `supabase/migrations/`. Never edit a migration that has already been applied.
- Edge Functions run on Deno: use `npm:`/`jsr:` or URL imports, not Node APIs. Validate input with zod, check the caller's JWT, and keep the service-role key server-side only.
- AI-generation and batch functions: enforce per-tenant limits, make retries idempotent, and validate model output with zod before writing to the database.
- After schema changes, regenerate the TypeScript types and fix the resulting type errors before calling the work done.
