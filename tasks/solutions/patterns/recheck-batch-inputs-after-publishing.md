---
title: Recheck batch inputs after publishing
date: 2026-12-04
problem_type: pattern
module: .agents/skills/wrap-up-session/scripts/batch.py
tags: [batch-close, pull-requests, git, concurrency, rollback]
applies_when: publishing a tested integration branch and changing readiness on its pull requests
---

Git accepts a lease on the integration ref. GitHub's readiness mutation
accepts a PR ID and offers no head-SHA precondition. Close rechecks the base
and tested heads after publication. If it detects drift, it restores the
affected drafts and withdraws its published ref under a lease for the tested
commit. Holding worker heads through close keeps readiness changes tied to
the revisions the coordinator tested.

The batch fixture changes the base at the integration push and changes a PR
head at its readiness request. Both paths fail close and withdraw the
integration ref. The readiness race also verifies the restored draft state.
