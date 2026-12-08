## Python
- **Backend tests:** pytest (follow the existing layout and fixtures).
- **Backend language reviewer:** python-reviewer.
- **Migrations:** use the project's existing tool (Alembic, Django migrations, etc.); never edit an applied migration.
- **Quality gate:** the project's test, type-check (mypy/pyright if configured) and lint (ruff/flake8 if configured) commands.
- **Run specific tests:** `pytest <file>::<test name>` (or `pytest <files> -k "<name>"`).
