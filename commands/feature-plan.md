---
description: Plan a feature into docs/features/<slug>/plan.md, or a larger feature split into parts under docs/features/<group>/<part>/plan.md with a build order showing which parts can be built in parallel
argument-hint: <feature description, goals, acceptance criteria> [--review | --no-review] [--no-ask]
---

Plan this feature. Do not write any code or migrations in this command.

Feature request: $ARGUMENTS

(If the arguments include `--review` or `--no-review`, treat that as the design-review override in step 7, not as part of the feature request. `--no-ask` changes step 3: see there.)

1. Read .claude/workflow/stack.md (stack, tenant boundary, tooling), CLAUDE.md, and the newest report in docs/code-review/ if one exists, for known issues in the areas this touches.
2. Use the code-explorer agent to find the existing code, tables, policies and services this feature touches. Keep its findings short.
3. **Decision check (always do this step; never skip it).** Builds that stop to ask questions lose hours waiting, and a wrong assumption costs a rebuild. So every decision is made now, by me or from evidence.
   a. **Make the decision table.** List every decision the build needs, in these areas: roles and who may do each action; tenant scope; each acceptance criterion (what exactly passes); approach; data model (tables, columns, keys, policies); API shape; naming that users see; failure and error behavior; empty, loading and limit states; scope edges (what is in and out); and anything the code explorer found that conflicts with the request. Give each decision one source:
      - `request` — I said it in the feature request (quote the words);
      - `code` — the existing code decides it (give file:line; the code must show it, not only suggest it);
      - `assumed` — you chose it. A guess from naming, from "the usual way", or from a similar feature is `assumed`.
   b. **Show the table** to me (decision | choice | source), short, one line per decision.
   c. **Ask about every `assumed` decision** with the `AskUserQuestion` tool (not a question in plain text). Put your recommendation first, marked "(Recommended)", with one line on why. Up to 4 questions per call; make more calls until all are asked. Add a "Decide later" option only when the decision can wait until build start. Also ask when a `request` or `code` source conflicts with another source. If there are more than 12 `assumed` decisions, ask the 12 with the most impact one by one, then ask one last question that lists the rest with your recommendation for each: "Accept all these recommendations?" (options: accept all; I'll change some). Record accepted ones as `asked`.
   d. **No silent pass.** If no decision is `assumed`, write "No questions: every decision came from the request or the code." under the table, and continue.
   e. **Record.** Each decision goes into the plan's `## Decisions` section with its source and the date: `- YYYY-MM-DD: <decision> → <choice> (source: request | code <file:line> | asked)`. Only the decisions I answer with "Decide later" go under `## Open questions`, with the options and your recommendation; `parallel.sh start` and `queue` refuse a plan whose Open questions section isn't "None".
   f. **`--no-ask`** (for planning while I'm away): do steps a, b and e, but do not ask. Put every `assumed` decision under `## Open questions` with your recommendation. The build gate then stops the plan until I answer.
4. Write the plan using exactly the sections below. Location:
   - **Single feature:** docs/features/<short-kebab-slug>/plan.md
   - **Larger feature split into parts (step 5):** one subfolder per part inside a group folder: docs/features/<group-slug>/<part-slug>/plan.md, e.g. docs/features/billing-v2/1a-plans-table/plan.md. Each part's progress and handoff files live next to its plan.
   - Every plan's folder name (the slug) must be unique across all of docs/features, because it becomes the git branch `feat/<slug>`. Prefix parts with their order (1a-, 1b-…) or a short group prefix if needed.

   Write "None" for a section that doesn't apply; /feature-build skips those layers. The sections:

```
# <Feature name>
Status: draft
Review depth: <full | light> — <one-line reason>

## Goal
## Roles affected
## Acceptance criteria
(numbered, each one testable)

## Out of scope

## Data layer changes
(tables, columns, access policies per operation, indexes; tenant scoping for every new table if the project is multi-tenant)
## Backward compatibility
(can the currently deployed app keep working after these migrations run? If not, how we make it compatible)
## Backend changes
(functions/endpoints, inputs, auth checks, AI cost limits, output validation)
## API contract
(for each backend endpoint the frontend calls: request and response shape, as the validation schema both sides will share)
## Frontend changes
(routes, components, hooks, data-fetching keys and invalidation)
## New env vars / secrets

## Test cases
(per acceptance criterion, using the test tools listed in stack.md)

## Depends on
(slugs of other plans that must be built and merged first, or "None")
## Files touched
(expected files/directories this feature creates or changes, one per line; mark shared hotspots such as generated types, routing, navigation, lockfiles or the regression suite with "(shared)")

## Risks

## Decisions
(every decision from the decision check, with its source: `- YYYY-MM-DD: <decision> → <choice> (source: request | code <file:line> | asked)`; answers given at build start are added here too)

## Open questions
(only decisions I chose to decide later, or every `assumed` decision with --no-ask; options and your recommendation; must be "None" before the plan is approved)

## Design review
Status: <required | not needed | skipped (--no-review)> — <one-line reason>
```

4b. **Review depth.** Set `Review depth:` for each plan, with a one-line reason:
   - `full` if it has Data layer changes, or touches auth, roles, permissions, access policies/RLS, tenant isolation, billing, payments, quotas, AI spend, personal data, or security fixes. Every stage gets its reviewer pair, plus the final review.
   - `light` otherwise (UI-only changes, tooling, docs, small fixes): only the final review (Stage 5) runs; stages 1–3 skip their reviewer pairs.
   I confirm the depth when I approve the plan.

5. If the plan has more than ~8 implementation steps, propose splitting it into smaller features instead. When I agree to a split, create the group folder and write one plan per part inside it.

6. **Build order (whenever there are two or more plans).** Write docs/features/<group-slug>/build-order.md (in the group folder, next to the part folders) that groups the plans into waves. Plans in the same wave are built in parallel, one worktree each; waves run in order. Put two plans in the same wave only if all of these hold:
   - neither depends on the other (directly or through another plan);
   - their "Files touched" lists don't overlap, apart from these shared hotspots, which /feature-merge reconciles: the generated DB types file, lockfiles, and docs/regression/regression-suite.md;
   - at most one of them has Data layer changes (by default all builds share one local database). Exception: several data plans can share a wave when they don't depend on each other and their migrations don't touch the same tables; then the start command needs `--own-db` (each build gets its own local Supabase; about 1–1.5 GB of memory each);
   - neither changes a contract (API schema, shared component props, auth helper) that another in the wave consumes.
   For each wave, list the plans, a one-line reason they're safe together, and the exact command to start it:
   `bash .claude/workflow/parallel.sh start <plan path> <plan path> ...`
   For a single-plan wave, the command is just `/feature-build <plan path>`.
   **Lanes.** Also mark each plan's lane: `data` if it has Data layer changes, otherwise `app`. Data-lane plans that depend on each other must run one after another, so give the data lane as one queue command (`bash .claude/workflow/parallel.sh queue <plan> <plan> ...`, in dependency order). Independent data plans can instead run in the same wave with `parallel.sh start --own-db` (see above). App-lane plans that don't depend on an unmerged data-lane plan and don't overlap its Files touched can run alongside the queue with `parallel.sh start`, or, when they must run in order, as a second queue (several queues can run at once; only one may have Data layer changes); say which ones. If a data queue is already running, give `bash .claude/workflow/parallel.sh queue-add <queue id> <plan> ...` for new data-lane plans instead of a second data queue (`parallel.sh queue-status` shows the ids). When a large part mixes substantial data-layer work with substantial screens, suggest splitting it into a data part and a screens part, so the screens part can build in the app lane while the next data part runs (I decide whether to split). Note any plan whose details should be rechecked after an earlier wave merges (e.g. it consumes a helper built earlier).

7. **Design review (EGM goldfish review).** Decide for each plan whether it needs a fresh-context design review, and fill in its "Design review" section:
   - `required` if any of these hold: it's part of a group split into parts; it has Data layer changes or migrations; it touches auth, roles, permissions, access policies/RLS or tenant isolation; it touches billing, payments, quotas or AI spend. Give the reason.
   - `not needed` otherwise, with the reason.
   - `--review` in the arguments makes every plan `required`; `--no-review` makes every plan `skipped (--no-review)`.
   For a group with more than 3 plans marked required, ask me which ones to review (each review runs about ten agents).
   EGM's review commands can only be started by me, so don't try to run them. For each required plan, tell me to run, in order:
   1. `/egm:egm-review <plan path>`
   2. `/egm:egm-resolve` (agree the fixes; they edit plan.md)
   3. `/review-save <plan path>` (files the reports and marks the review done)
   If the EGM plugin isn't available in this session (no `egm:egm-review` command), say so and tell me to re-run KedgeDev's install.sh or install it with `claude plugin marketplace add google/elephant-goldfish-model` and `claude plugin install egm@egm`.

8. Reply with the plan path(s), a 5-line summary, the number of decisions by source (request / code / asked), each plan's review depth and lane, any open questions (there should be none unless I chose "Decide later" or you used --no-ask), which plans need a design review and the commands for each, and (if written) the build order path with the waves on one line each. Tell me to finish any required design reviews, review the plans, change "Status: draft" to "Status: approved", commit them to the base branch, then follow the build order (or run `/feature-build <plan path>` for a single plan).
