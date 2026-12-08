---
description: File an EGM goldfish design review into the plan's folder and mark the plan's design review done
argument-hint: <path to plan.md>
---

File the results of an EGM design review for the plan at $ARGUMENTS. Don't change application code.

1. Read the plan. `<plan dir>` is the folder containing plan.md.
2. Find the EGM review files in the repo root (or the working directory): consolidated_review_report.md, goldfish_review_report.md, zoom_out_report.md, comprehension_report.md, critic_report.md, intermediate_zoom_out_report.md, implementation_readiness_report.md, and any other *_report.md in the same folder whose modification time is no more than 10 minutes before the oldest of the named files (EGM wrote it during this review). Leave older *_report.md files where they are, and name them in your reply. If none exist, stop and tell me to run `/egm:egm-review <plan path>` first.
3. Move them into `<plan dir>/design-review/` (create it). If that folder already has files from an earlier review, move those into `<plan dir>/design-review/previous-<date>/` first.
4. Read goldfish_review_report.md (or consolidated_review_report.md) and count findings fixed, contested and still open. If any are still open, list them and ask me whether to record the review as done anyway; don't mark it done without my yes.
5. Replace the Status line in the plan's "## Design review" section with:
   `Status: done — <today as YYYY-MM-DD>; report: design-review/<report file>; <n> fixed, <n> contested, <n> open`
   and add one bullet per contested or open finding with a one-line summary. Leave the plan's top-level `Status:` (draft/approved) as it is.
6. Reply with the new location of the reports and the Design review line. Remind me to review the updated plan and approve it.
