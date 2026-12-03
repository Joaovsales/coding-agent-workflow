---
title: Independent best-effort effects need independent error boundaries
date: 2026-12-03
problem_type: pattern
module: .agents/skills/task-registry/scripts/task-registry.py, .agents/skills/task-registry/scripts/registry/providers/github.py
tags: [best-effort, partial-failure, error-boundary, side-effects]
applies_when: a workflow performs multiple optional side effects that have independent success and repair semantics
---

## The rule

Catch and record each optional side effect's error at that side effect's boundary, then continue with independent effects. Report the accumulated partial failure after all eligible work has had its attempt.

In GitHub claim follow-ups, native status and run attribution are independent. If the status request fails after the durable claim-label write, the status error must remain visible and make the command fail, but it must not suppress an eligible comment. `_claim_github_followups` keeps `status_error` while continuing to the attribution branch (`.agents/skills/task-registry/scripts/task-registry.py:704-720`). A retry can repair status while serial comment dedupe avoids a second comment (`registry/providers/github.py:378-418`).

## Why

A catch surrounding the whole follow-up chain accidentally turns execution order into dependency: failure in the first optional effect hides a successful or repairable second effect. That both loses useful work and can make a retry perform a different set of actions than the original attempt.

## Related

- [[one-return-value-for-several-outcomes-leaves-the-caller-nothing-to-branch-on]] — preserve distinct outcomes when the caller must report or recover from them differently.
