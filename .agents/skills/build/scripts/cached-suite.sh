#!/usr/bin/env bash
# Run a full-suite command at most once per working tree.
#
# A build session used to pay for the full suite five times on one tree
# (specs/fewer-full-suite-runs.md). This wraps any command: when a green run of
# the same command on the same working tree is on record, it says so and exits
# 0 without running anything; otherwise it runs the command, passes its output
# and exit status through, and records the run only when it was green.
#
# Usage:
#   .agents/skills/build/scripts/cached-suite.sh -- <command> [args...]
#
# The key is the working tree — tracked and untracked files, not ignored ones —
# hashed through a temporary index, plus the command and the environment it ran
# in: `uname -s`, the `${TEST_PYTHON:-python3} --version` line (`none` when the
# interpreter is missing) and whether `gh` is on PATH. A green record from
# another platform or toolchain is not evidence for this one, so it is not
# reused. Records and the lock live
# under `$(git rev-parse --git-common-dir)/cached-suite/`, shared by every
# worktree of the repository and never committed.
#
# One suite at a time: the claim is the directory
# `$(git rev-parse --git-common-dir)/cached-suite/lock`, created with `mkdir`, whose
# ownership is decided by creating its `owner` line exclusively (`set -C`, a builtin
# O_EXCL redirect). Nothing here trusts `mkdir`'s exit status for that decision — an
# affected `mkdir` can report success twice for one path under contention — and
# nothing here ever removes a claim it did not create. Two refusals, both exit 3
# and both starting nothing:
#
# * a live claim — its owner line names a process that is still running — prints
#   `cached-suite: a suite is already running (pid <n>, since <UTC time>)` and
#   asks you to wait. It never suggests cleaning anything up, because that claim
#   belongs to a suite that is running.
# * an indeterminate claim — the owner record is blank, holds no positive pid, or
#   cannot be read, or the path is a symlink or not a directory — and an abandoned
#   one, whose recorded process is gone, share the headline
#   `cached-suite: a suite is already running or a claim is in the way`, because
#   neither can rule out a wrapper that is starting; the line below says which case
#   it is. Then the claim's exact path and the manual recovery: pause new suite starts
#   in **every** worktree that shares this clone, confirm that every suite process
#   and every wrapper invocation has stopped, keep them paused until the claim is
#   gone, and remove that one directory yourself. A symlink at the claim path is
#   never followed and an owner record that is not a regular file is never opened.
#
# A claim directory with no owner line is not a claim: the next run creates the line
# and runs, removing nothing. A release unlinks only the record it wrote and then
# removes the directory only if it is still empty, so a handoff during release is
# safe.
#
# Both start with the same line so a caller recognises "nothing ran" from the first
# word of the message, whatever the reason.
#
# Recovering by guessing is what #415 removed; a human decides, with the starts
# paused, so no replacement claim can be created between the check and the
# removal.
#
# The checkpoint reads the refusal line, not the status: `slice_outcome.py` reports
# NOT_VERIFIED for status 3 with one of these lines on stderr, and a failed
# verification for any other non-zero status — including a setup failure, which exits
# 2 with no refusal line.
#
# Exit status: the command's own; 3 when the claim refuses the run — a suite is
# running, an abandoned claim is in the way, or the claim was gone before it could
# be inspected — with nothing started, so a checkpoint records no verification
# rather than a failed one; 2 on usage, on an unusable cache or scratch directory,
# or on a working tree that cannot be hashed. The command may exit 2 or 3 itself,
# so a caller tells a refusal apart by the `cached-suite:` line on stderr, never by
# the status alone. A green run whose tree changed while it
# ran is not recorded.
set -uo pipefail

die() { printf 'cached-suite: %s\n' "$1" >&2; exit 2; }

[ "${1:-}" = "--" ] || die "usage: cached-suite.sh -- <command> [args...]"
shift
[ $# -ge 1 ] || die "usage: cached-suite.sh -- <command> [args...]"

if ! git rev-parse --git-dir >/dev/null 2>&1; then
  printf 'cached-suite: not a git repository, running uncached\n' >&2
  "$@"
  exit $?
fi

STORE="$(git rev-parse --path-format=absolute --git-common-dir)/cached-suite"
LOCK="$STORE/lock"
mkdir -p "$STORE" || die "cannot create $STORE"
SCRATCH="$(mktemp -d "$STORE/tmp.XXXXXX")" || die "mktemp failed under $STORE"
OWNS_LOCK=0
cleanup() {
  rm -rf "$SCRATCH"
  # Release is the mirror of acquisition: unlink only the owner record this
  # invocation wrote, then remove the directory only if it is still empty. A
  # recursive delete never runs on the shared path, so a claim another invocation
  # installed in the meantime survives — a handoff during release is safe — and no
  # error is printed for it.
  if [ "$OWNS_LOCK" -eq 1 ] && [ -f "$LOCK/owner" ] && [ ! -L "$LOCK/owner" ] \
     && read -r owner _ 2>/dev/null < "$LOCK/owner" && [ "$owner" = "$$" ]; then
    rm -f "$LOCK/owner"
    rmdir "$LOCK" 2>/dev/null || true
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

utc_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# working_tree_hash: the tree object `git add -A` would commit right now,
# written through a copy of the index so the real one is never touched.
working_tree_hash() {
  index="$(git rev-parse --path-format=absolute --git-path index)"
  # -p keeps the index's mtime, so git's racy-entry check still re-hashes
  # files modified in the same second the index was written.
  [ -f "$index" ] && cp -p "$index" "$SCRATCH/index"
  top="$(git rev-parse --show-toplevel)"
  # safecrlf off: a mixed-line-ending file must not make the tree unhashable.
  GIT_INDEX_FILE="$SCRATCH/index" git -c core.safecrlf=false -C "$top" add -A 2>"$SCRATCH/add.err" \
    || { cat "$SCRATCH/add.err" >&2; return 1; }
  GIT_INDEX_FILE="$SCRATCH/index" git -C "$top" write-tree
}

# The claim: the directory `<common-dir>/cached-suite/lock` with an `owner` record
# inside it. `mkdir` creates the directory an operator sees and removes; the decision
# of who owns it is the **exclusive creation of the owner record** (`set -C`, a
# builtin `O_EXCL` redirect), never `mkdir`'s exit status — an affected `mkdir` binary
# reports success twice for one path under contention, and a claim that trusted it
# admitted two suites.
#
# Nothing removed here is ever removed by a guess: a claim whose owner line exists is
# never taken over, and every claim refusal starts with
# `cached-suite: a suite is already running` — the line `slice_outcome.py` recognises
# as "nothing ran" — with the human detail on the lines below it.

# claim_shape: what is at the claim path, decided **without opening anything**. A
# symlink is never followed, and an owner entry that is not a regular file is never
# opened: opening a FIFO for writing would block forever, and a device would swallow
# the record.
claim_shape() {
  if [ -L "$LOCK" ]; then printf 'symlink\n'; return; fi
  if [ -e "$LOCK" ] && [ ! -d "$LOCK" ]; then printf 'not-directory\n'; return; fi
  if [ -d "$LOCK" ] && { [ -L "$LOCK/owner" ] || { [ -e "$LOCK/owner" ] && [ ! -f "$LOCK/owner" ]; }; }; then
    printf 'owner-not-regular\n'; return
  fi
  printf 'ok\n'
}

# claim_owner_create: create the owner record only if it does not exist yet, writing it
# in the same redirection so the record is never published empty for longer than the
# write itself.
claim_owner_create() {
  ( set -C; printf '%s %s\n' "$$" "$(utc_now)" > "$LOCK/owner" ) 2>/dev/null
}

take_lock() {
  local failure="" mine="" shape=""
  failure="$(mkdir "$LOCK" 2>&1)" || true
  shape="$(claim_shape)"
  if [ "$shape" = "ok" ] && claim_owner_create; then
    OWNS_LOCK=1
    # Confirm the record really is this invocation's before running anything: one that
    # vanished or changed in the window is not a claim this run holds.
    if [ -f "$LOCK/owner" ] && read -r mine _ 2>/dev/null < "$LOCK/owner" && [ "$mine" = "$$" ]; then
      return 0
    fi
    OWNS_LOCK=0
  fi
  # Nothing is at the path: either a holder released normally in between or `mkdir`
  # failed for its own reason, and Bash has no portable way to read that errno.
  if [ ! -e "$LOCK" ] && [ ! -L "$LOCK" ]; then
    {
      printf 'cached-suite: a suite is already running (the claim was gone before it could be inspected) — nothing was started\n'
      printf 'cached-suite: the claim %s is not there now: it was taken and released while this run tried\n' \
        "$(printf '%q' "$LOCK")"
      printf 'cached-suite: to create it, or it could not be created at all — mkdir said: %s\n' \
        "${failure:-nothing}"
      printf 'cached-suite: run again in a moment; nothing needs cleaning up\n'
    } >&2
    exit 3
  fi

  local pid="" since="" owner=0 why=""
  case "$shape" in
    symlink) why="it is a symlink, which this script never follows" ;;
    not-directory) why="it is not a directory this script created" ;;
    owner-not-regular) why="its owner record is not a regular file" ;;
  esac
  if [ -z "$why" ]; then
    # A usable record holds a canonical decimal positive pid: digits only, no leading
    # zero. Anything else — empty, not a number, `0`, `00`, `007` — is not an owner,
    # and `kill -0` must never see it: `kill -0 0` would probe this process's own
    # group and report a live suite that need not exist.
    if [ -f "$LOCK/owner" ] && read -r pid since 2>/dev/null < "$LOCK/owner"; then
      case "${pid:-}" in
        ''|*[!0-9]*|0*) pid="" ;;
        *) owner=1 ;;
      esac
    fi
    if [ "$owner" -eq 1 ] && kill -0 "$pid" 2>/dev/null; then
      printf 'cached-suite: a suite is already running (pid %s, since %s) — nothing was started\n' \
        "$pid" "${since:-unknown}" >&2
      printf 'cached-suite: wait for it to finish and run again\n' >&2
      # A live pid is never enough to remove a claim: it may be a suite that is
      # running, and it may be an unrelated process that now holds a reassigned pid.
      # So this prints no removal command and authorizes nothing from the pid — it
      # only names the procedure for an operator who has verified the clone is idle.
      printf 'cached-suite: if you know that pid is not a suite (a reassigned pid), the clone-wide\n' >&2
      printf 'cached-suite: paused-and-idle recovery procedure in specs/fewer-full-suite-runs.md\n' >&2
      printf 'cached-suite: § Manual recovery is how this claim is cleared: pause new starts in every\n' >&2
      printf 'cached-suite: worktree, confirm that every wrapper and every suite process is idle,\n' >&2
      printf 'cached-suite: then remove the claim directory named in %s\n' \
        "$(printf '%q' "$LOCK")" >&2
      exit 3
    fi
  fi

  {
    printf 'cached-suite: a suite is already running or a claim is in the way — nothing was started\n'
    if [ -n "$why" ]; then
      printf 'cached-suite: %s\n' "$why"
    elif [ "$owner" -eq 1 ]; then
      printf 'cached-suite: it records pid %s, since %s, and that process is not running\n' \
        "$pid" "${since:-unknown}"
    elif [ -f "$LOCK/owner" ]; then
      printf 'cached-suite: its owner record is empty or unreadable, so this run cannot tell whether a wrapper is starting\n'
      printf 'cached-suite: run again in a moment if you started a suite just now\n'
    else
      printf 'cached-suite: it has no owner record yet, so this run cannot tell whether a wrapper is starting\n'
    fi
    # The path is printed as data — `%q` renders it as the single word a shell would
    # read back — so a checkout whose path holds a space, a quote or a glob character
    # still has exactly one claim path, here and in the command below.
    printf 'cached-suite: the claim is %s\n' "$(printf '%q' "$LOCK")"
    printf 'cached-suite: to recover, pause new suite starts in EVERY worktree that shares this clone,\n'
    printf 'cached-suite: confirm that every suite process AND every wrapper invocation has stopped,\n'
    printf 'cached-suite: and keep the starts paused until the claim is gone — another run could take the\n'
    printf 'cached-suite: claim in between. Then remove that one directory yourself, and only then:\n'
    printf '  rm -rf %s\n' "$(printf '%q' "$LOCK")"
  } >&2
  exit 3
}

take_lock
TREE="$(working_tree_hash)" || die "could not hash the working tree"
# environment_key: the facts about this machine a green run depends on.
environment_key() {
  printf '%s\n' "$(uname -s)"
  "${TEST_PYTHON:-python3}" --version 2>/dev/null || printf 'none\n'
  if command -v gh >/dev/null 2>&1; then printf 'gh present\n'; else printf 'gh absent\n'; fi
}
COMMAND_HASH="$( { environment_key; printf '%s\0' "$@"; } | git hash-object --stdin)"
RECORD="$STORE/$TREE-$COMMAND_HASH"

if [ -f "$RECORD" ]; then
  printf 'cached-suite: reused green run of %s on tree %s from %s\n' "$*" "$TREE" "$(cat "$RECORD")"
  exit 0
fi

"$@"
status=$?
if [ "$status" -eq 0 ]; then
  # A tree edited during the run was not the tree that was tested.
  if [ "$(working_tree_hash)" = "$TREE" ]; then
    printf '%s UTC\n' "$(date -u '+%Y-%m-%d %H:%M:%S')" > "$SCRATCH/record" && mv "$SCRATCH/record" "$RECORD"
  else
    printf 'cached-suite: the working tree changed during the run, not recorded\n' >&2
  fi
fi
exit "$status"
