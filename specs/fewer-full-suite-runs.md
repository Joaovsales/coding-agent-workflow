---
status: draft
implementation_paths:
  - .agents/skills/build/scripts/cached-suite.sh
  - .agents/skills/build/SKILL.md
  - .agents/skills/wrap-up-session/SKILL.md
  - .agents/skills/wrap-up-session/references/closure-actions.md
  - .agents/skills/yolo/SKILL.md
  - .agents/skills/auto-push/SKILL.md
  - AGENTS.md
  - tests/run.sh
  - tests/affected.sh
  - tests/test-cached-suite.sh
  - tests/test-affected.sh
  - tests/test-run-sh.sh
  - tests/test-doc-conventions.sh
  - tests/test-skill-invocation-chain.sh
  - .gitignore
---

# Spec: A build session runs the full suite at most twice

> Origin: [#178](https://github.com/Joaovsales/jplugin-agentic-development/issues/178).
> Its stretch criterion (the two slowest test files under 5 min each) is
> [#179](https://github.com/Joaovsales/jplugin-agentic-development/issues/179)
> and is out of scope here.
>
> Facts this spec rests on: the full suite takes ~30 min on the Windows dev
> machine and ~1 min on Linux CI. The last ten successful `tests.yml` runs took
> 45–64 s. The one CI cancellation (PR #177) was the self-exec'ing `python3`
> shim fixed in `89acf9c`, not the suite's duration. A build session today runs
> the full suite about five times: `/build` baseline, every task, every slice
> close, Phase 2, after the quality gate, then `/wrap-up-session` Step 6.

## Behavior

A build session pays for the full suite at most twice: once for the green
baseline and once pre-push in `/wrap-up-session` § *Full suite*. Every other
verification point runs only the **affected** test files. A second full-suite
request on a tree that already passed, for the same command, is answered from
a cached record instead of re-running.

- **Cached full runs.** Every full-suite run in `/build`, `/wrap-up-session`,
  `/yolo` and `/auto-push` goes through
  `.agents/skills/build/scripts/cached-suite.sh -- <full-suite command>`.
  The command is the `Full suite: <command>` line below the `AGENTS.md` end
  marker, used verbatim by every skill (in this repository,
  `bash tests/run.sh`); a project that declares none uses the runner `/build`
  identified. The script hashes the working tree (tracked and untracked, not ignored)
  together with the command. When a green record exists for that key, it
  prints `cached-suite: reused green run of <command> on tree <hash> from <UTC time>`
  and exits 0 without running anything. Otherwise it runs the command,
  passes its output and exit status through, and records the result only
  when the run is green and the tree still hashes the same after it; a tree
  edited during the run is not recorded. `/yolo` and `/auto-push` run no
  baseline of their own: `/plan` writes to the tree before `/build` starts, so
  theirs could never be reused, and `/build`'s baseline stops a red loop
  instead. A `/wrap-up-session` § *Full suite* on a tree already proved green costs
  nothing.
- **One suite at a time.** The claim is the directory
  `$(git rev-parse --git-common-dir)/cached-suite/lock`, created with `mkdir`, whose
  ownership is decided by **the exclusive creation of its `owner` line** —
  `set -C` (noclobber) makes the shell's own redirect an atomic exclusive create, so
  the decision needs no external command and does not depend on what `mkdir`
  reports. That matters: an affected `mkdir` binary can report success twice for one
  path under contention (observed here with uutils coreutils 0.10.0, where two of
  eight concurrent calls on one path returned success), and a claim that trusted the
  exit status would then admit two suites. The `owner` line holds
  `<pid> <ISO UTC start>`; whoever creates it owns the run, and no owner line is ever
  taken over. A directory with **no** owner line is not yet a claim — the next
  invocation creates the line and runs, which removes nothing and takes nothing that
  was decided (a slightly wider window than the `mkdir`-only design, and the one state
  that needs no manual recovery). A claim path that is a **symlink** is never
  followed, and an owner record that is **not a regular file** is never opened: a FIFO
  would block the wrapper and a device would swallow the record, so both are refusals
  with the recovery text. A release unlinks only the owner record it wrote and then
  removes the directory **only if it is still empty** (`rmdir`), so a claim another
  invocation installs during the release survives — a handoff is safe and no recursive
  delete ever runs on the shared path. A second invocation that cannot create the
  line exits 3, starts nothing, and says which of these it is. Every one of those
  refusals starts with the same line —
  `cached-suite: a suite is already running` — so a caller recognises "nothing
  ran" from the first words of the message whatever the reason, and the human
  detail follows on the lines below it:
  - **live** — the owner line names a positive pid of a process that is still
    running: `cached-suite: a suite is already running (pid <n>, since <UTC
    time>) — nothing was started`, then `cached-suite: wait for it to finish and
    run again`. It never prints a removal command and never authorizes removal from
    the pid, because that process may be the running suite — or an unrelated process
    that inherited a reassigned pid. For that second case the refusal only *names*
    the procedure the operator follows once the clone is verified idle (see
    *Manual recovery* below), which is where removal is authorized.
  - **indeterminate** — the owner record is blank, holds no canonical positive pid,
    or cannot be read, or the claim path is a symlink or not a directory: the run
    cannot tell whether a wrapper is starting, and says so rather than classifying
    the claim.
  - **abandoned** — the owner line names a process that is gone.

  Those two share one headline — `cached-suite: a suite is already running or a claim
  is in the way — nothing was started` — because neither can rule out a wrapper that
  is starting: an operator triaging the refusal must not read "abandoned" into it. The
  line below the headline says which it is, the claim's exact path follows as data,
  and the manual recovery above is printed with it.
  - **gone before it could be inspected** — `mkdir` failed and nothing is on the
    path, either because a holder released its claim normally in between or because
    the `mkdir` itself failed; Bash has no portable way to tell those apart:
    `cached-suite: a suite is already running (the claim was gone before it could
    be inspected) — nothing was started`, the `mkdir` diagnostic, and no cleanup
    command at all, because there is no claim to remove. It is a refusal, not an
    environment error, so no checkpoint reports it as a failed verification.
  **Nothing ever removes a claim it did not create.** Reclaiming by guessing is
  what let two suites run at once (#415), so the guess is gone and the decision
  belongs to an operator.
- **Manual recovery, and what it requires.** The wrapper prints the claim's path
  as data and, quoted so a path with a space or a quote stays one operand, the
  single `rm -rf` that removes it. Running it is the operator's decision, taken in
  this order:
  1. pause new suite starts in **every** worktree that shares this clone;
  2. confirm that **both** kinds of process are idle — every wrapper invocation
     (`cached-suite.sh`, which acquires the claim and hashes the tree *before* it
     launches anything) **and** every wrapped suite process it started. A wrapper
     that has taken its claim and is still hashing has no suite process to find, and
     it is exactly the process the removal must not overtake;
  3. keep the starts paused until the claim is gone, then remove it and resume.

  The pause is part of the procedure, not a courtesy: the same path can be taken
  again by another run at any moment, and a removal that lands after that deletes a
  live claim and lets a second suite start. Removing the claim while a wrapper is
  between acquisition and its command would do the same thing more slowly.
  The skills extend the same rule to every test run: no targeted file or
  affected-test run starts while a full suite is running. A refusal is not a
  test result: it is never handed to a debugger or counted as a fix attempt.
  When the running suite is the session's own background job, the session
  waits for its completion notification and runs again; when it belongs to
  another session or worktree, the session reports the pid and start time and
  stops.
- **No poll loops.** The skills launch the full suite as a background task
  (`run_in_background` on Claude Code) and wait for its completion
  notification. While it runs they do only work that leaves the working tree
  alone (reading the spec, drafting the PR body outside the repository), since
  the run's key was hashed when it started. They never wait in a foreground
  `sleep` or poll loop.
- **Affected tests between checkpoints.** After each task, at each slice
  close, at the parallel-dispatch barrier, in `/build` Phase 2 and after the
  quality gate, `/build` runs the project's declared affected-test command
  against the build's base SHA. A project declares it below the end marker
  of `AGENTS.md` as `Affected tests: <command with {base}>`. In this
  repository that is `bash tests/affected.sh --run {base}`. `/build` runs it
  through `cached-suite.sh` as well, so the lock refuses it beside a running
  suite and an unchanged tree reuses its green run. When a project
  declares none, the builder runs the test files that cover the changed
  paths and names them in its log line.
- **This repository's selector.** `tests/affected.sh <base>` prints one
  `tests/test-*.sh` path per line, sorted and unique. It includes every test
  file changed or added since `<base>` (committed, staged, unstaged or
  untracked), and every test file whose text contains a changed path verbatim.
  When a runner file changed (`tests/run.sh`, `tests/lib.sh` or
  `tests/affected.sh`), it prints every test file. `--run` passes the list to
  `tests/run.sh`. When the list is empty, it prints `affected: none` and
  exits 0 without running anything.
- **Named test files in `tests/run.sh`.** `bash tests/run.sh [--jobs N] [file ...]`
  runs only the named files. With no file arguments it runs every
  `tests/test-*.sh` as today. A named path that does not exist is a usage
  error (exit 2).

## Inputs

- The `Full suite:` line below the `AGENTS.md` end marker, passed after `--`
  on `cached-suite.sh` (in this repository, `bash tests/run.sh`).
- The build's base SHA, recorded by `/build` before its first task, passed
  to the affected-test command as `{base}`.
- The `Affected tests:` line below the `AGENTS.md` end marker.

## Outputs

- Records under `$(git rev-parse --git-common-dir)/cached-suite/`, one file
  per green key. The records are shared across the repository's worktrees and
  never committed.
- A claim directory `$(git rev-parse --git-common-dir)/cached-suite/lock`
  holding the running pid and start time, removed on exit.
- The wrapped command's stdout, stderr and exit status, unchanged, when the
  command runs.

## Edge Cases

- **Red run.** Not recorded. The next invocation on the same tree runs again.
- **Tree changes between runs.** Any edit, including an untracked new file,
  changes the key, so the run is real.
- **Ignored files** (`node_modules`, `.env*`) are not in the key. A change
  that only touches an ignored file can reuse a green record. This is
  accepted: `/build` Step 0.5 already treats env-file drift as a worktree
  bootstrap concern, not a suite concern.
- **Same tree, different command** (for example `--jobs 4` against serial):
  different key, real run.
- **Killed run.** No record was written, because only a finished green run writes
  one, and the claim is left where it is. The next invocation stops and says which
  directory to remove and what to confirm first. An operator clearing it by hand,
  after checking every worktree of the clone, is the whole recovery path — nothing
  is inferred from a pid, from an ownerless directory or from its age.
- **Worktrees still running the old wrapper.** Until this change the wrapper
  reclaimed a claim whose owner pid was dead, or that had no owner line and was
  over a minute old, and it removed the claim and re-created it in separate
  steps. Two consequences, both of which the rollout has to respect:
  - old wrappers keep the original race **among themselves**;
  - an old wrapper's reclaim is not atomic with its own check, so a stale claim it
    has decided to remove can already have been removed by an operator and taken
    again by a new run — the paused old wrapper then deletes that live claim, and
    a second suite can start. Its check cannot be trusted to mean "still stale".
  Updating every worktree that shares the lock is what ends this, and it is the
  only coordinating step this change asks for. Until then: treat the clone as
  single-version for suite runs, do not start a suite from a worktree whose wrapper
  is older than the others, and do not treat any refusal naming a dead pid as
  settled by the wrapper — it is the manual-recovery case.
- **Renamed file.** `tests/affected.sh` lists both the old and the new path,
  so a test naming the old one is selected.
- **Handoff logs.** `tasks/*.log` is ignored, so a Large-Artifact Handoff log
  written between two runs does not change the key.
- **Not a git repository.** `cached-suite.sh` runs the command uncached and
  prints `cached-suite: not a git repository, running uncached` to stderr.
- **Selector miss.** A test that builds paths dynamically (for example by
  looping over every skill) is not selected by a verbatim-path match. The
  pre-push full run and PR CI catch what the selector misses. This is the
  risk #178 accepted.
- **Local-merge path** (`.agents/skills/wrap-up-session/references/closure-actions.md` § *Local worktree merge*, no remote). The full
  run on the merged result is a new tree and runs for real. It is the one
  third full run, and it happens only when there is no PR to run CI.
- **CI timeout.** `tests.yml` keeps `timeout-minutes: 15`. It already
  exceeds the measured Linux suite time about 14×, so nothing changes in
  this spec.

## Decisions

| # | Question | Decision | Source | Why |
|---|---|---|---|---|
| 1 | Where the one pre-push full run happens | Locally, `/wrap-up-session` Step 6; `/build` Phase 2 and the post-quality-gate re-run become affected-test runs; PR CI stays the clean-checkout backstop | user | Matches #178's ACs; a push never goes out without a local green full run |
| 2 | How the baseline is cached | A script keyed on a hash of the working tree plus the command, records under the git common dir | user | Enforced key instead of an agent-written file; shared across worktrees |
| 3 | How affected files are chosen | A script, `tests/affected.sh`, with a full-suite fallback when a runner file changed | user | Deterministic and testable |
| 4 | The two slowest files (stretch AC) | Out of scope, filed as #179 | user | Keeps this change to rules plus small scripts |
| 5 | Where `cached-suite.sh` lives | `.agents/skills/build/scripts/`, beside `bootstrap-worktree.sh`, wrapping any command | assumed | `/build` ships to projects without `tests/run.sh`; the cache has to be generic, the selector does not |
| 6 | How a project names its affected-test command | An `Affected tests:` line below the `AGENTS.md` end marker, with `{base}` | assumed | Same pattern as `Task tracking instructions:`; survives `/sync` |
| 7 | Key on a clean `HEAD^{tree}` or on the working tree | Working tree, through a temporary index (`GIT_INDEX_FILE`, `git add -A`, `git write-tree`) | assumed | `/wrap-up-session` Step 6 runs on an uncommitted tree; a clean-tree-only key would never hit there |
| 8 | Enforce "one suite at a time" in code or prose | Both: the lock refuses a second full run; the skills forbid targeted runs beside a running suite | assumed | Only full runs pass through the script; the load-contention cost (2.4×) came from targeted loops beside a suite |
| 9 | CI timeout | Unchanged at 15 min | assumed | Linux suite runs in ~1 min; the cancellation had another cause, already fixed |
| 10 | How every skill spells the full-suite command | A `Full suite:` line beside `Affected tests:`, used verbatim; the affected-test command also runs through `cached-suite.sh` | assumed | The key hashes the command, so a hand-spelled variant is a silent cache miss; the lock then covers affected runs too |
| 14 | How a stale claim is recovered | By hand, and only after confirming that no suite is running in any worktree that shares the clone; the wrapper never removes a claim it did not create | #415 owner | Reclaiming by pid liveness or age is the race the issue was filed for; a human decision costs a stop, and a guess costs two suites running |

## Acceptance Criteria

1. `cached-suite.sh -- <cmd>` runs `<cmd>` and passes its output and exit
   status through. The second invocation on the same working tree with the
   same command prints `cached-suite: reused green run` and exits 0 without
   running `<cmd>`. A red run is not recorded. An edited or added file, or a
   different command, runs again (`tests/test-cached-suite.sh`).
2. A second `cached-suite.sh` invocation while one is running exits 3 with
   `cached-suite: a suite is already running` and starts nothing. A claim whose
   owner is gone is refused with the same first line, left intact, and reported
   with its exact path, the quoted removal command and the idle-across-worktrees
   condition. A failed acquisition with nothing on the path is a refusal as well —
   the claim may have been released normally, and Bash cannot read `mkdir`'s errno
   portably — so it too exits 3 with `cached-suite: a suite is already running` and
   no removal command. The checkpoint's rule is the refusal line, not the status:
   `slice_outcome.py` reports `NOT_VERIFIED` when the exit status is 3 **and** one of
   these lines is on stderr, and `VERIFICATION_FAILED` for any other non-zero exit —
   including a setup failure such as usage, an unusable cache or scratch directory,
   or an unhashable tree, which exit 2 without a refusal line
   (`tests/test-cached-suite.sh`, `tests/test-slice-outcome.sh`).
3. `tests/affected.sh <base>` prints the changed or added test files plus the
   test files that contain a changed path verbatim. It prints every test file
   when a runner file changed. With no changes it prints `affected: none`.
   `--run` executes the list through `tests/run.sh`, and `tests/run.sh file ...`
   runs only the named files (`tests/test-affected.sh`, `tests/test-run-sh.sh`).
4. `/build` runs the full suite only in its pre-flight baseline, through
   `cached-suite.sh`. The per-task run, the slice close, the parallel barrier,
   Phase 2 and the post-quality-gate run use the declared affected-test
   command against the base SHA, and Key Principles no longer says "Full test
   suite after every task" (`tests/test-doc-conventions.sh`).
5. `/wrap-up-session` § *Full suite* and the local worktree merge's merged-result run go through
   `cached-suite.sh`, and `/yolo` and `/auto-push` leave their baseline to
   `/build`'s cached pre-flight run (`tests/test-doc-conventions.sh`).
6. `/build` and `/wrap-up-session` forbid starting any test run while a suite
   is running, treat a lock refusal as no test result, and forbid foreground
   `sleep` or poll loops. The full suite is
   launched in the background and waited on through its completion
   notification (`tests/test-doc-conventions.sh`).
7. `AGENTS.md` below the end marker declares
   `Full suite: bash tests/run.sh` and
   `Affected tests: bash tests/affected.sh --run {base}`; `/build`, `/yolo`,
   `/auto-push` and `/wrap-up-session` read the `Full suite:` line, and
   `/build` runs the affected-test command through `cached-suite.sh`
   (`tests/test-doc-conventions.sh`).
8. `tests.yml`'s `timeout-minutes: 15` exceeds the measured Linux suite time:
   the last ten successful `tests.yml` runs each take under 2 min
   (`gh run list --workflow tests.yml --status success --limit 10`).

## Implementation Paths

- `.agents/skills/build/scripts/cached-suite.sh` — the tree-keyed cache and the one-suite lock around any full-suite command
- `.agents/skills/build/SKILL.md` — baseline through the cache; affected tests at every other checkpoint; the concurrency and no-poll rules
- `.agents/skills/wrap-up-session/SKILL.md` — § Full suite through the cache; the concurrency and no-poll rules
- `.agents/skills/wrap-up-session/references/closure-actions.md` — § Local worktree merge, the merged-result run through the cache
- `.agents/skills/yolo/SKILL.md`, `.agents/skills/auto-push/SKILL.md` — pre-flight baseline through the cache, so `/build`'s baseline reuses it
- `AGENTS.md` — this repository's `Affected tests:` declaration below the end marker
- `tests/run.sh` — optional named-file arguments
- `tests/affected.sh` — this repository's affected-test selector
- `tests/test-cached-suite.sh` — AC 1 and 2
- `tests/test-affected.sh`, `tests/test-run-sh.sh` — AC 3
- `tests/test-doc-conventions.sh` — AC 4 to 7

## Build Order

Sizing: 4 slices. Ceiling: per `slice/references/sizing.md`. Over: slice 2: its four `tests/` files count as four systems under the container rule, but they are one runner, its selector and their two tests; slice 4: three skills plus the tests file, because each skill edit is one or two sentences naming `cached-suite.sh`.

| # | Slice | Delivers | Surface | Blocked by | ACs | Verify | Size |
|---|-------|----------|---------|------------|-----|--------|------|
| 1 | Cached suite runner | `cached-suite.sh` reuses a green run per working tree and command, and refuses a second concurrent suite | `.agents/skills/build/scripts/cached-suite.sh`, `tests/test-cached-suite.sh` | — | 1, 2 | `bash tests/test-cached-suite.sh` | 2 files · 2 systems · 2 ACs |
| 2 | Affected-test selector | `tests/affected.sh` lists and runs the test files a change touches; `tests/run.sh` takes named files | `tests/affected.sh`, `tests/run.sh`, `tests/test-affected.sh`, `tests/test-run-sh.sh` | — | 3 | `bash tests/test-affected.sh && bash tests/test-run-sh.sh` | 4 files · 4 systems · 1 AC |
| 3 | Build runs affected tests | `/build` runs the full suite only at its cached baseline and the declared affected-test command everywhere else | `.agents/skills/build/SKILL.md`, `AGENTS.md`, `tests/test-doc-conventions.sh` | 1, 2 | 4, 7 | `bash tests/test-doc-conventions.sh` | 3 files · 3 systems · 2 ACs |
| 4 | Wrap-up and pipelines use the cache | `/wrap-up-session`, `/yolo` and `/auto-push` run full suites through the cache; `/build` and `/wrap-up-session` forbid concurrent test runs and poll loops | `.agents/skills/wrap-up-session/SKILL.md`, `.agents/skills/yolo/SKILL.md`, `.agents/skills/auto-push/SKILL.md`, `.agents/skills/build/SKILL.md`, `tests/test-doc-conventions.sh` | 3 | 5, 6, 8 | `bash tests/test-doc-conventions.sh && gh run list --workflow tests.yml --status success --limit 10` | 5 files · 5 systems · 3 ACs |

Build prompt:

```
Invoke `/build` for `specs/fewer-full-suite-runs.md`.
Plan: `## Plan: fewer-full-suite-runs` in `tasks/todo.md`, 4 slices, ready set 1, 2.
Files: .agents/skills/build/scripts/cached-suite.sh, .agents/skills/build/SKILL.md, .agents/skills/wrap-up-session/SKILL.md, .agents/skills/yolo/SKILL.md, .agents/skills/auto-push/SKILL.md, AGENTS.md, tests/run.sh, tests/affected.sh, tests/test-cached-suite.sh, tests/test-affected.sh, tests/test-run-sh.sh, tests/test-doc-conventions.sh.
Instructions:
1. `/build`'s pre-flight links the feature issue: one upsert, only when `slice.py link` prints `unlinked <id>`. The planning session filed nothing.
2. Build the ready set, then each slice its blockers release. A slice edits only its Surface in § Build Order.
3. Follow § Decisions. An `open` row is an `[AMBIGUITY]` line, never a question to the user.
4. Close every slice with a `> Handover:` line; after the last one run `/wrap-up-session`.
Constraints: `cached-suite.sh` wraps any command and knows nothing about `tests/run.sh` (Decision 5).
Constraints: the cache key is the working tree through a temporary index, never a clean `HEAD^{tree}` (Decision 7).
Constraints: `tests.yml` is not edited (Decision 9).
```
