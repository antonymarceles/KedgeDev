## React (frontend)
- **Frontend tests:** Vitest (or the existing Jest setup) + React Testing Library; role-based queries, `userEvent`, mock network at the boundary. `/react-test` follows this flow.
- **Frontend reviewers:** react-reviewer and typescript-reviewer.
- **Data fetching:** if the project uses React Query, every query key includes the tenant ID (if multi-tenant) and every mutation invalidates affected keys.
- **Run specific tests:** Vitest: `npx vitest run <files> -t "<test name>"`; Jest: `npx jest <files> -t "<test name>"` (or the project's test script followed by `--` and the same arguments).
