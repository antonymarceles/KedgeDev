## General
- **Data layer and backend tools:** not auto-detected. Use the project's existing migration tool, test framework and conventions; check CLAUDE.md and package/config files before choosing. If none exist for a stage, stop and ask.
- **Forbidden:** any deploy, publish or release command; any command against production or a remote database.
- **Deploy order:** describe it from the project's own deploy setup; data migrations before code that depends on them.
- **Run specific tests:** use the project's test runner with file paths and its test-name filter; check package/config files for the runner.
