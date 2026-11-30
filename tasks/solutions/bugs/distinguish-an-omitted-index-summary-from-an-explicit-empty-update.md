---
title: Distinguish an omitted index summary from an explicit empty update
date: 2026-11-30
problem_type: bug
module: task registry upsert
tags: [task-registry, cli, persistence]
symptoms: An existing index summary disappeared when upsert omitted the summary option.
root_cause: The CLI supplied an empty string for both omission and clearing.
resolution: Preserve the existing index summary on omission and validate the resulting row before provider writes.
status: fixed — 2026-11-30
---

Issue: https://github.com/Joaovsales/jplugin-agentic-development/issues/497

The CLI carries the option's presence separately from the task body
(`.agents/skills/task-registry/scripts/task-registry.py:337`).
Existing-row refresh validates the compact projection before the provider write
(`.agents/skills/task-registry/scripts/registry/upsert.py:279`).
The CLI fixture exercises omitted, explicit and overflow updates as well as
creation with an issue URL assigned by the provider (`tests/test-task-registry-cli.sh:520`).
