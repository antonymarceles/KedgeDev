**Frontend (react-reviewer + typescript-reviewer):**
- Data-fetching keys (e.g. React Query) that omit the tenant ID (cross-tenant cache bleed when switching tenant), missing invalidation, stale data after mutations
- Context misuse causing app-wide re-renders, effect bugs, memory leaks (subscriptions, media tracks, editor/canvas instances not cleaned up)
- `any`, unsafe casts, unvalidated API data reaching components, generated DB types out of date
- `dangerouslySetInnerHTML` and any other raw HTML rendering
