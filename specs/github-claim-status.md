---
implementation_paths:
  - .agents/skills/task-registry/scripts/task-registry.py
  - .agents/skills/task-registry/scripts/registry/providers/github.py
  - tests/test-routine-selectors.sh
  - tests/fixtures/task-registry/gh
  - docs/task-tracking.md
---

# Spec: GitHub claim status

## Summary

A successful GitHub issue claim keeps the configured claim label and also sets the issue's native status to `In progress` when GitHub supports issue statuses for that repository. Claim retries repair a missing native status without overwriting `In review` or later statuses. Local providers and dry runs perform no writes.

## Behavior

GitHub claim eligibility, label choice and approval remain unchanged. After the configured claim label is successfully written, the command requests native `In progress` status. If the issue already has the claim label, the command may repair native status but only when its current status is unset, `Backlog`, or `Todo`; later statuses are preserved. A native-status failure reports that the claim label succeeded and leaves the retry path usable. GitHub issue statuses are a public preview and unsupported repositories may ignore status updates, so the provider confirms the returned status before reporting success.

When GitHub Actions provides a valid `GITHUB_ACTIONS=true`, matching `GITHUB_REPOSITORY`, HTTPS `GITHUB_SERVER_URL`, and numeric `GITHUB_RUN_ID`, a concise claim comment links to that run. Other runtimes do not produce a comment. A matching existing claim comment suppresses duplicates.

## Inputs

The existing `task-registry claim <ref> --routine <name> --apply --approve` inputs and optional standard GitHub Actions environment variables.

## Outputs

The existing claim result includes whether the configured label and native issue status were written or already present. A partial failure identifies the successful label write and the status failure.

## Edge Cases

- An issue already in `In review`, `Done`, or another status beyond `Backlog`/`Todo` keeps that status.
- A successful label write followed by status failure is reported as partial success; retry can set status without duplicating the label.
- A status update ignored by a repository outside the preview is reported as unsupported/unconfirmed and remains retryable.
- A failed label write does not attempt status or comment writes.
- Missing, malformed, or mismatched runtime URL inputs produce no comment.
- Local providers and dry runs make no GitHub writes.

## Decisions

| # | Question | Decision | Source | Why |
|---|---|---|---|---|
| 1 | Which API expresses native issue status? | REST `PATCH /issues/{number}` with `status: In progress`; verify the returned status. | user + current GitHub docs | The endpoint documents statuses in public preview and says unsupported repositories may ignore the field. |
| 2 | Which runtime URL is shareable? | Only a matching, validated GitHub Actions run URL already supplied by environment variables. | user | Orca IDs are private and invented links are prohibited. |
| 3 | Which statuses may be changed on retry? | Only missing, `Backlog`, or `Todo`. | assumed | This repairs partial status writes while preserving review and later progress. |

## Acceptance Criteria

- AC1: A new eligible GitHub claim writes the configured label and requests native `In progress` status.
- AC2: Existing `In review` and later statuses are not reset, including on an idempotent retry.
- AC3: A failed status write after a successful label write reports partial success; retry can repair status.
- AC4: A valid matching Actions run URL creates one concise comment and retries do not duplicate it; private or malformed runtime values create no comment.
- AC5: Dry runs and local-provider claims perform no GitHub writes, and existing eligibility and approval gates remain intact.
- AC6: Focused fake-CLI regression evidence exercises the actual CLI without mutating a real issue.

## Implementation Paths

- `.agents/skills/task-registry/scripts/task-registry.py` — claim orchestration, safe retries and runtime URL selection.
- `.agents/skills/task-registry/scripts/registry/providers/github.py` — GitHub status and deduplicated comment operations through REST.
- `tests/test-routine-selectors.sh` — actual CLI regression coverage against its fake `gh` provider.
- `docs/task-tracking.md` — document configured claim label behavior and native status preview limitation.

## Build Order

Sizing: 1 slice. Ceiling: per `slice/references/sizing.md`. Over: none.

| # | Slice | Delivers | Surface | Blocked by | ACs | Verify | Size |
|---|-------|----------|---------|------------|-----|--------|------|
| 1 | GitHub claim write | Native status, safe retry, optional Actions comment, focused fake-CLI evidence and contract note | `.agents/skills/task-registry/scripts/task-registry.py`, `.agents/skills/task-registry/scripts/registry/providers/github.py`, `tests/test-routine-selectors.sh`, `tests/fixtures/task-registry/gh`, `docs/task-tracking.md` | — | 1, 2, 3, 4, 5, 6 | `bash tests/test-routine-selectors.sh` | 5 files · 1 system · 6 ACs |

## Plan

Invoke `/build` for `specs/github-claim-status.md`.
Plan: `## Plan: GitHub claim status` in `tasks/todo.md`, 1 slice, ready set 1.
Files: `.agents/skills/task-registry/scripts/task-registry.py`, `.agents/skills/task-registry/scripts/registry/providers/github.py`, `tests/test-routine-selectors.sh`, `tests/fixtures/task-registry/gh`, `docs/task-tracking.md`.
Instructions:
1. `/build`'s pre-flight links the feature issue: one upsert, only when `slice.py link` prints `unlinked <id>`. The planning session filed nothing.
2. Build the ready set, then each slice its blockers release. A slice edits only its Surface in § Build Order.
3. Follow § Decisions: every row is settled. A gap the spec leaves is an `[AMBIGUITY]` line, never a question to the user.
4. Close every slice with a `> Handover:` line; after the last one run `/wrap-up-session`.
Constraints: use PATCH issue status only when lower or absent and verify API response; comment only with validated matching Actions run URL; label success remains retryable on status failure.
