**Security (security-reviewer), always:**
- Secrets committed to the repo; client-exposed env vars (`VITE_`, `NEXT_PUBLIC_`, etc.) that shouldn't be public
- Auth/session handling; role and permission checks enforced on the server, not only in the UI
- Any user-controlled input reaching queries, shell commands, file paths or AI prompts without validation (including prompt injection into LLM calls, and validation of model output before writes)
