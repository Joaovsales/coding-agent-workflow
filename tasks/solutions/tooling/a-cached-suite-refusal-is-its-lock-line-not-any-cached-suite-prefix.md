---
title: A cached-suite refusal is its lock line, not any cached-suite prefix
date: 2026-11-18
problem_type: tooling
module: .agents/skills/build/scripts/cached-suite.sh; .agents/skills/build/scripts/slice_outcome.py
tags: [cached-suite, refusal, exit-status, three-outcomes]
applies_when: a script or skill must tell "the suite was refused, nothing ran" from "the suite ran and exited non-zero" when calling cached-suite.sh
---

## A cached-suite refusal is its lock line, not any cached-suite prefix

**Claim**: `cached-suite.sh` queues behind a live holder and emits a waiting
line before trying again. A timeout or unsafe claim exits 3 with
`cached-suite: a suite is already running` (`wait_for_slot`, `live_refusal`,
and `unsafe_claim` in `.agents/skills/build/scripts/cached-suite.sh`).
The wrapped command's own exit status passes through, so a test that exits 3
after a running or uncached note is still a failure.

**Rule**: match the lock-refusal text, not the bare `cached-suite:` prefix.
`slice_outcome.py` does this with
`REFUSAL_PREFIX = "cached-suite: a suite is already running"`, so only a held
lock reads as `verification_result=Unknown`; anything else that exits 3 is
`False` (`tests/test-slice-outcome.sh` § *verification comes only from a run*,
the `uncached.sh` case). The #441 quality gate caught the looser match.

**Operationally**: suite slots are shared across worktrees. An Orca worker
waits for its own queued background task and reports the timeout or manual
recovery if the wrapper refuses admission.
