---
title: Codex hook launcher changes leave stale SessionStart registrations
date: 2026-11-30
problem_type: bug
module: scripts/render-codex.py; scripts/install-codex.sh
tags: [codex, installer, hooks, virtualenv, idempotency]
symptoms: Reinstalling with a different Python interpreter registers the same SessionStart adapter twice and leaves a deleted virtual environment in the startup command.
root_cause: Hook merging compared whole command strings while the installer persisted the Python executable selected from the active PATH.
resolution: Reconcile Python invocations by the exact installed adapter operand and install using the interpreter base executable instead of the disposable virtual environment.
---

Status: fixed — 2026-11-30. Issue: https://github.com/Joaovsales/jplugin-agentic-development/issues/510

The direct synthetic merger reproduction produced two SessionStart groups when only the launcher changed. The installer regression then failed because the stored command referenced the disposable environment. Both failed before the fix and pass afterward in `tests/test-codex-install.sh`.

The regression covers quoted adapter and interpreter paths with spaces, duplicate launchers, a separate adapter path, unrelated hook order and group metadata, byte-identical reinstall, and execution after deleting the activating environment. Match the installed adapter path rather than its basename; preserve hooks belonging to other installations.

Independent review found that matching the final pathname also replaced an unrelated Python script receiving that pathname as data. Reconciliation now requires a simple direct adapter invocation or a Python launcher with exactly the adapter script operand; personal scripts and compound shell commands remain unchanged. The public reviewer reproduction and the installer preservation fixture fail on the first PR head and pass after the correction.
