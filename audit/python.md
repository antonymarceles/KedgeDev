**Backend (python-reviewer):**
- Unvalidated request data (missing pydantic/serializer validation), raw SQL built from input, missing authorization checks per endpoint, tenant filtering missing from queries (if multi-tenant)
- Blocking calls in async code, unbounded queries, N+1 ORM access, broad `except` clauses hiding failures
