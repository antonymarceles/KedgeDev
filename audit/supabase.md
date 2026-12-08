**Data layer (database-reviewer), Supabase / Postgres:**
- Every tenant-owned table has RLS enabled, with SELECT/INSERT/UPDATE/DELETE policies scoped by tenant derived server-side (`auth.uid()` → membership), never from a client-supplied value
- Policies using `true`, missing WITH CHECK on insert/update, SECURITY DEFINER functions that bypass RLS without their own checks
- Storage bucket policies scoped per tenant
- Missing indexes on tenant/foreign-key columns used in policies or joins; N+1 patterns; migrations edited after being applied

**Security, Edge Functions:**
- JWT verification and tenant membership checks before acting; zod validation of input; service-role key never reachable from the client; CORS
- Rate/cost limits on AI generation and batch endpoints; validation of model output before DB writes
