---
implementation_paths:
  - .agents/skills/task-registry/scripts/task-registry.py
  - .agents/skills/task-registry/scripts/registry/config.py
  - .agents/skills/task-registry/scripts/registry/providers/github.py
  - .agents/skills/task-registry/templates/task-tracking.md
  - tests/test-routine-selectors.sh
  - tests/fixtures/task-registry/gh
  - docs/task-tracking.md
---

# Spec: GitHub claim status

## Summary

A successful GitHub issue claim keeps the configured claim label and also sets the issue's native status to `In progress` when GitHub supports issue statuses for that repository. Claim retries repair a missing native status without overwriting `In review` or later statuses. Local providers and dry runs perform no writes.

## Behavior

GitHub claim eligibility, label choice and approval remain unchanged. Native status mirroring is opt-in through `[routines] mirror_claim_status = true`; absent or false settings make no status-mirroring reads or writes. When enabled, a successful claim requests native `In progress` only when a fresh read finds the issue open and its status unset, `Backlog`, or `Todo`. A 200 response with a null status is a non-fatal unsupported-preview skip; a failed write reports that the label succeeded and leaves status repair available. Existing `In review` and later statuses are preserved.

An already-claimed retry verifies routine ownership independently of the claim label. Without approval, it remains a successful no-op and explains that repair requires `--approve`. A closed issue is never newly claimed or status-mirrored. When GitHub Actions provides a matching GitHub.com repository and run context, a concise claim comment links to that run independently of the status mirror; deduplication is scoped to the run and authenticated GitHub user. If comment history is truncated or the authenticated author cannot be verified, attribution is skipped with a warning and the claim succeeds.

## Inputs

The existing claim command, optional `[routines] mirror_claim_status` boolean, and optional standard GitHub Actions environment variables.

## Outputs

The existing claim result always reports the configured label write. Native status results appear only when opted in. A partial status failure identifies the successful label write; optional attribution outcomes remain independent.

## Edge Cases

- An issue already in `In review`, `Done`, or another status beyond `Backlog`/`Todo` keeps that status.
- A successful label write followed by status failure is reported as partial success; retry can set status without duplicating the label.
- A status failure does not suppress independently eligible run attribution; repairing status on retry does not duplicate its comment.
- A status update ignored by a repository outside the preview is a non-fatal unsupported-status skip; an HTTP error remains a partial failure repairable by retry.
- A closed issue is refused before a fresh label write and is skipped before any status or attribution write.
- An absent or false `mirror_claim_status` setting skips all status-mirror reads and writes while leaving claim labels and optional attribution unchanged.
- A comment lookup over its safe page cap or without authenticated-user identity skips the optional comment without failing the claim.
- A failed label write does not attempt status or comment writes.
- Missing, malformed, or mismatched runtime URL inputs produce no comment.
- Local providers and dry runs make no GitHub writes.

## Decisions

| # | Question | Decision | Source | Why |
|---|---|---|---|---|
| 1 | Which API expresses native issue status? | REST `PATCH /issues/{number}` with `status: In progress`; verify the returned status. | user + current GitHub docs | The endpoint documents statuses in public preview and says unsupported repositories may ignore the field. |
| 2 | Which runtime URL is shareable? | Only a matching GitHub.com Actions repository/run URL with the actual `GH_HOST` and authenticated comment author verified. | user | Orca IDs, foreign HTTPS origins and unverified attribution are prohibited. |
| 3 | Which statuses may be changed on retry? | Only missing, `Backlog`, or `Todo`. | assumed | This repairs partial status writes while preserving review and later progress. |
| 4 | Can the status write be made conditional on the fresh issue state? | No; read immediately before `PATCH`, skip closed issues, and document the residual race. | assumed | GitHub documents conditional headers for safe reads and says unsafe-method conditionals are unsupported. |
| 5 | When is an Actions comment safe to post or deduplicate? | Matching GitHub.com repository/run URL, complete comment lookup, and authenticated GitHub user identity; otherwise skip. | user | This prevents foreign-origin links, spoofed markers, and duplicate comments. |
| 6 | Is native status mirroring enabled by default? | No; a repository must set `[routines] mirror_claim_status = true`. | user | The owner chose per-repository opt-in; absent and false settings leave native status untouched. |

## Risks

| ID | Risk | Likelihood | Impact | Mitigation | Slice |
|---|---|---|---|---|---|
| R1 | A concurrent close or later-status change lands after the fresh GET but before `PATCH`. | L | M | Skip already-closed/non-queue states and document that GitHub REST does not support conditional PATCH; return this limit for critic judgment. | 1 |
| R2 | An Actions `GITHUB_TOKEN` may not be authorized for `GET /user`, preventing verification of the authenticated comment author. | M | L | Skip optional attribution with a warning while allowing the claim; track a follow-up to assess a trustworthy Actions identity path. | 1 |

## Acceptance Criteria

- AC1: A new eligible GitHub claim always writes the configured label; it requests native `In progress` only when `mirror_claim_status` is true.
- AC2: Existing `In review` and later statuses are not reset, including on an idempotent retry.
- AC3: A failed status write after a successful label write reports partial success; retry can repair status.
- AC4: A valid matching Actions run URL creates one concise comment and retries do not duplicate it; private or malformed runtime values create no comment.
- AC5: Dry runs and local-provider claims perform no GitHub writes, and existing eligibility and approval gates remain intact.
- AC6: Focused fake-CLI regression evidence exercises the actual CLI without mutating a real issue.
- AC7: Unsupported status responses are non-fatal; status request failures preserve the successful label, report partial failure, and do not block eligible attribution or retry repair.
- AC8: Closed issues and retries owned by another routine trigger no status or attribution writes; an unapproved already-claimed retry remains a successful no-op.
- AC9: Comment dedupe is run-scoped and authenticated-author-scoped; truncated history and foreign HTTPS origins skip attribution without failing the claim.
- AC10: Missing and explicit false settings cause no native status-mirror API reads or writes; run attribution remains separately available; explicit true retains guarded mirroring behavior.

## Implementation Paths

- `.agents/skills/task-registry/scripts/task-registry.py` — claim orchestration, safe retries and runtime URL selection.
- `.agents/skills/task-registry/scripts/registry/config.py` — load the per-repository, opt-in mirror setting with a false default.
- `.agents/skills/task-registry/scripts/registry/providers/github.py` — GitHub status and deduplicated comment operations through REST.
- `.agents/skills/task-registry/templates/task-tracking.md` — document the opt-in configuration switch.
- `tests/test-routine-selectors.sh` — actual CLI regression coverage against its fake `gh` provider.
- `docs/task-tracking.md` — document configured claim label behavior and native status preview limitation.

## Build Order

Sizing: 1 slice. Ceiling: per `slice/references/sizing.md`. Over: none.

| # | Slice | Delivers | Surface | Blocked by | ACs | Verify | Size |
|---|-------|----------|---------|------------|-----|--------|------|
| 1 | GitHub claim write | Opt-in native status, safe retry, optional Actions comment, focused fake-CLI evidence and contract note | `.agents/skills/task-registry/scripts/task-registry.py`, `.agents/skills/task-registry/scripts/registry/config.py`, `.agents/skills/task-registry/scripts/registry/providers/github.py`, `.agents/skills/task-registry/templates/task-tracking.md`, `tests/test-routine-selectors.sh`, `tests/fixtures/task-registry/gh`, `docs/task-tracking.md` | — | 1–10 | `bash tests/test-routine-selectors.sh` | 7 files · 1 system · 10 ACs |

## Plan

Invoke `/build` for `specs/github-claim-status.md`.
Plan: `## Plan: GitHub claim status` in `tasks/todo.md`, 1 slice, ready set 1.
Files: `.agents/skills/task-registry/scripts/task-registry.py`, `.agents/skills/task-registry/scripts/registry/config.py`, `.agents/skills/task-registry/scripts/registry/providers/github.py`, `.agents/skills/task-registry/templates/task-tracking.md`, `tests/test-routine-selectors.sh`, `tests/fixtures/task-registry/gh`, `docs/task-tracking.md`.
Instructions:
1. `/build`'s pre-flight links the feature issue: one upsert, only when `slice.py link` prints `unlinked <id>`. The planning session filed nothing.
2. Build the ready set, then each slice its blockers release. A slice edits only its Surface in § Build Order.
3. Follow § Decisions: every row is settled. A gap the spec leaves is an `[AMBIGUITY]` line, never a question to the user.
4. Close every slice with a `> Handover:` line; after the last one run `/wrap-up-session`.
Constraints: use PATCH issue status only when lower or absent and verify API response; comment only with validated matching Actions run URL; label success remains retryable on status failure.
