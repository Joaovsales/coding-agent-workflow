#!/bin/bash
# tests/test-cached-suite.sh — .agents/skills/build/scripts/cached-suite.sh
# (specs/fewer-full-suite-runs.md AC 1 and 2): a green run of a command on a
# working tree is recorded and reused; a red run, an edited or added file, or a
# different command runs again; the claim is a `mkdir` directory whose owner record is
# created exclusively, so a second invocation — or an abandoned claim left by a killed
# suite — refuses with exit 3, starts nothing, and is recovered by hand after new
# starts are paused across the clone.
. "$(dirname "$0")/lib.sh"

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/.agents/skills/build/scripts/cached-suite.sh"
BOX="$(fixture_dir)"

# A fixture repository with one committed file and one ignored path. The
# command under test lives outside it, so running it never changes the tree.
FIX="$(fixture_repo)"
printf 'one\n' > "$FIX/file.txt"
printf 'ignored.txt\n' > "$FIX/.gitignore"
git -C "$FIX" add -A
git -C "$FIX" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m init

RUNS="$BOX/runs"
: > "$RUNS"
cat > "$BOX/count.sh" <<'EOF'
printf 'x\n' >> "$RUNS"
printf 'ran %s\n' "${1:-}"
printf 'to stderr\n' >&2
case "${1:-}" in fail) exit 1 ;; seven) exit 7 ;; esac
exit 0
EOF
export RUNS
runs() { wc -l < "$RUNS" | tr -d ' '; }
cached() { (cd "$FIX" && bash "$SCRIPT" -- bash "$BOX/count.sh" "$@") 2>&1; }

# --- reuse (AC 1) ---------------------------------------------------------
OUT="$(cached)"; STATUS=$?
assert_eq "0" "$STATUS" "first run: exit status of the command passes through"
assert_contains "$OUT" "ran " "first run: the command's stdout passes through"
assert_contains "$OUT" "to stderr" "first run: the command's stderr passes through"
assert_eq "1" "$(runs)" "first run: the command ran once"

OUT="$(cached)"; STATUS=$?
assert_eq "0" "$STATUS" "second run: exits 0"
assert_contains "$OUT" "cached-suite: reused green run of bash $BOX/count.sh on tree " \
  "second run: names the reused green run"
assert_contains "$OUT" " UTC" "second run: names when the green run happened"
assert_not_contains "$OUT" "ran " "second run: the command did not run"
assert_eq "1" "$(runs)" "second run: the counter did not move"

OUT="$(cached seven)"; STATUS=$?
assert_eq "7" "$STATUS" "red run: a non-zero exit status passes through unchanged"
OUT="$(cached fail)"; STATUS=$?
assert_eq "1" "$STATUS" "red run: exit 1 passes through"
OUT="$(cached fail)"; STATUS=$?
assert_eq "4" "$(runs)" "red run: not recorded, so the same command runs again"

OUT="$(cached other)"
assert_contains "$OUT" "ran other" "different command on the same tree: runs"

printf 'two\n' >> "$FIX/file.txt"
OUT="$(cached)"
assert_contains "$OUT" "ran " "edited tracked file: runs again"
OUT="$(cached)"
assert_contains "$OUT" "cached-suite: reused green run" "edited tree, second time: reused"

printf 'new\n' > "$FIX/untracked.txt"
OUT="$(cached)"
assert_contains "$OUT" "ran " "added untracked file: runs again"

printf 'noise\n' > "$FIX/ignored.txt"
OUT="$(cached)"
assert_contains "$OUT" "cached-suite: reused green run" "ignored file only: the green record is reused"

assert_eq "" "$(git -C "$FIX" status --porcelain -- file.txt | grep -v '^ M' || true)" \
  "the real index is untouched (file.txt still unstaged)"
assert_eq "?? untracked.txt" "$(git -C "$FIX" status --porcelain -- untracked.txt)" \
  "the real index is untouched (untracked.txt still untracked)"
COMMON="$(git -C "$FIX" rev-parse --git-common-dir)"
case "$COMMON" in /*|?:*) ;; *) COMMON="$FIX/$COMMON" ;; esac
assert_eq "yes" "$([ -d "$COMMON/cached-suite" ] && echo yes)" \
  "records live under the git common dir"

NOREPO="$BOX/plain"
mkdir -p "$NOREPO"
OUT="$( (cd "$NOREPO" && GIT_CEILING_DIRECTORIES="$BOX" bash "$SCRIPT" -- bash "$BOX/count.sh" plain) 2>&1)"; STATUS=$?
assert_contains "$OUT" "cached-suite: not a git repository, running uncached" "outside a repo: says so"
assert_contains "$OUT" "ran plain" "outside a repo: the command still runs"
assert_eq "0" "$STATUS" "outside a repo: the exit status passes through"

(cd "$FIX" && bash "$SCRIPT" </dev/null >"$BOX/usage.out" 2>&1)
assert_eq "2" "$?" "usage: no -- and no command exits 2"
(cd "$FIX" && bash "$SCRIPT" -- </dev/null >"$BOX/usage.out" 2>&1)
assert_eq "2" "$?" "usage: -- with no command exits 2"

# Two worktrees at the same commit share one record store.
git -C "$FIX" worktree add -q --detach "$BOX/wt1" 2>/dev/null
git -C "$FIX" worktree add -q --detach "$BOX/wt2" 2>/dev/null
OUT="$( (cd "$BOX/wt1" && bash "$SCRIPT" -- bash "$BOX/count.sh" shared) 2>&1)"
assert_contains "$OUT" "ran shared" "worktrees: the first worktree runs"
OUT="$( (cd "$BOX/wt2" && bash "$SCRIPT" -- bash "$BOX/count.sh" shared) 2>&1)"
assert_contains "$OUT" "cached-suite: reused green run" \
  "worktrees: a second worktree on the same tree reuses the first one's record"

# A green run whose tree changed while it ran is not recorded.
printf 'printf x > "%s/made-during-run.txt"\n' "$FIX" > "$BOX/mutate.sh"
OUT="$( (cd "$FIX" && bash "$SCRIPT" -- bash "$BOX/mutate.sh") 2>&1)"
assert_contains "$OUT" "cached-suite: the working tree changed during the run, not recorded" \
  "mid-run edit: the green run is not recorded"
rm -f "$FIX/made-during-run.txt"

# --- environment in the key (AC 7) ------------------------------------------
# A green record is evidence for the platform, interpreter and tooling it ran
# on; another platform's record must not stand in for this one's run.
mkdir -p "$BOX/envbin"
printf '#!/bin/sh\necho "Python 9.1.1"\n' > "$BOX/py-a"
printf '#!/bin/sh\necho "Python 9.2.2"\n' > "$BOX/py-b"
printf '#!/bin/sh\necho FakeOS-A\n' > "$BOX/envbin/uname"
chmod +x "$BOX/py-a" "$BOX/py-b" "$BOX/envbin/uname"
env_cached() { (cd "$FIX" && TEST_PYTHON="$BOX/py-a" bash "$SCRIPT" -- bash "$BOX/count.sh" env "$@") 2>&1; }
OUT="$(env_cached)"
assert_contains "$OUT" "ran env" "environment: the first run in an environment runs"
OUT="$(env_cached)"
assert_contains "$OUT" "cached-suite: reused green run" "environment: the same environment reuses its record"
OUT="$( (cd "$FIX" && TEST_PYTHON="$BOX/py-b" bash "$SCRIPT" -- bash "$BOX/count.sh" env) 2>&1)"
assert_contains "$OUT" "ran env" "environment: another interpreter version is not a reuse"
OUT="$( (cd "$FIX" && PATH="$BOX/envbin:$PATH" TEST_PYTHON="$BOX/py-a" bash "$SCRIPT" -- bash "$BOX/count.sh" env) 2>&1)"
assert_contains "$OUT" "ran env" "environment: another uname -s is not a reuse"
OUT="$( (cd "$FIX" && TEST_PYTHON="$BOX/no-such-python" bash "$SCRIPT" -- bash "$BOX/count.sh" env) 2>&1)"
assert_contains "$OUT" "ran env" "environment: a missing interpreter keys as none and still runs"
assert_file_contains "$SCRIPT" 'command -v gh' "environment: the key includes whether gh is present"

# --- lock (AC 2): atomic claim, manual recovery -----------------------------
cat > "$BOX/slow.sh" <<'EOF'
printf 'started\n' >> "$BOX/starts-$1"
: > "$BOX/started-$1"
i=0
while [ ! -f "$BOX/release-$1" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
EOF
export BOX
CLAIM="$COMMON/cached-suite/lock"
free_claim() { rm -rf "$CLAIM"; }
bounded() {  # bounded <path> — up to 30 s for a background run to reach a state
  local i=0
  while [ ! -e "$1" ] && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
  [ -e "$1" ]
}

# Live contention: the claim is held while a suite runs, and the second run is
# refused without starting anything.
free_claim
rm -f "$BOX/started-live" "$BOX/release-live"
(cd "$FIX" && bash "$SCRIPT" -- bash "$BOX/slow.sh" live >/dev/null 2>&1) &
SLOW=$!
bounded "$BOX/started-live" || fail "the first suite never started"
BEFORE="$(runs)"
OUT="$(cached locked)"; STATUS=$?
assert_eq "3" "$STATUS" "concurrent: a second invocation exits 3"
assert_contains "$OUT" "cached-suite: a suite is already running (pid " \
  "concurrent: gives the documented live-refusal line"
assert_contains "$OUT" "since " "concurrent: names when it started"
assert_not_contains "$OUT" "rm -rf" \
  "concurrent: a live refusal never invites cleanup of a running suite's claim"
assert_contains "$OUT" "wait for it to finish and run again" "concurrent: says to wait"
NAMED="$(printf '%s' "$OUT" | sed -n 's/.*(pid \([0-9][0-9]*\), since .*/\1/p')"
assert_true "concurrent: the refusal names the live holder, which is still running" \
  -- kill -0 "$NAMED"
assert_eq "$BEFORE" "$(runs)" "concurrent: the second command started nothing"
: > "$BOX/release-live"
wait "$SLOW"
assert_file_absent "$CLAIM" "concurrent: the claim is removed when the run exits"

# A claim held by a live process that is not a suite at all: the refusal must be the
# live one, name that pid, and start nothing. The fixture holds the claim itself, so
# the case does not depend on winning a race with a background suite.
free_claim
mkdir -p "$CLAIM"
printf '%s %s\n' "$$" "2026-01-01T00:00:00Z" > "$CLAIM/owner"
HELD_BEFORE="$(cat "$CLAIM/owner")"
OUT="$(cached held-by-test)"; STATUS=$?
assert_eq "3" "$STATUS" "held claim: refused while its owner is alive"
assert_eq "$HELD_BEFORE" "$(cat "$CLAIM/owner" 2>/dev/null)" \
  "held claim: the refused run left the owner record unchanged"
assert_contains "$OUT" "paused-and-idle recovery procedure in specs/fewer-full-suite-runs.md" \
  "held claim: a live refusal names the verified-idle recovery procedure"
assert_not_contains "$OUT" "rm -rf" \
  "held claim: a live refusal still prints no removal command"
assert_contains "$OUT" "cached-suite: a suite is already running (pid $$," \
  "held claim: names the live owner"
assert_not_contains "$OUT" "rm -rf" "held claim: a live refusal never offers a cleanup"
assert_not_contains "$OUT" "ran held-by-test" "held claim: the command did not run"
free_claim

# Two starts that really overlap are covered by the live-contention case above, where
# a background suite is confirmed to be running before the second invocation. What a
# fixture can also show deterministically is that a legitimate second start is
# admitted once the first run's claim is gone: nothing here blocks reuse.
# Each run gets its own command, so neither can be answered from a green record.
for tag in sequential-a sequential-b; do
  rm -f "$BOX/started-$tag" "$BOX/starts-$tag" "$BOX/release-$tag"
  : > "$BOX/release-$tag"
  (cd "$FIX" && bash "$SCRIPT" -- bash "$BOX/slow.sh" "$tag" >/dev/null 2>&1); eval "STATUS_${tag//-/_}=$?"
  eval "STARTS_${tag//-/_}=$(wc -l < "$BOX/starts-$tag" 2>/dev/null | tr -d ' ' || printf '0')"
  assert_file_absent "$CLAIM" "sequential starts: $tag left no claim behind"
done
assert_eq "0 0" "$STATUS_sequential_a $STATUS_sequential_b" \
  "sequential starts: two runs in turn both succeed"
assert_eq "1 1" "$STARTS_sequential_a $STARTS_sequential_b" \
  "sequential starts: each run really ran its own command"

# Two contenders, bounded: the winner's wrapped command blocks until this fixture
# releases it, so any arrival during that window must be refused. The assertions are
# on observable facts — one command entry, one refusal, both exit statuses, the claim
# gone afterwards — not on timing.
free_claim
TAG="contend"
rm -f "$BOX/started-$TAG" "$BOX/starts-$TAG" "$BOX/release-$TAG"
( cd "$FIX" && exec bash "$SCRIPT" -- bash "$BOX/slow.sh" "$TAG" >"$BOX/contend-a.log" 2>&1 ) & CONTEND_A=$!
( cd "$FIX" && exec bash "$SCRIPT" -- bash "$BOX/slow.sh" "$TAG" >"$BOX/contend-b.log" 2>&1 ) & CONTEND_B=$!
i=0
while [ ! -s "$BOX/starts-$TAG" ] && [ "$i" -lt 400 ]; do sleep 0.05; i=$((i + 1)); done
assert_true "contenders: the winner started its command" -- [ -s "$BOX/starts-$TAG" ]
i=0
while { kill -0 "$CONTEND_A" 2>/dev/null && kill -0 "$CONTEND_B" 2>/dev/null; } && [ "$i" -lt 400 ]; do
  sleep 0.05; i=$((i + 1))
done
: > "$BOX/release-$TAG"
wait "$CONTEND_A"; CONTEND_STATUS_A=$?
wait "$CONTEND_B"; CONTEND_STATUS_B=$?
assert_eq "1" "$(wc -l < "$BOX/starts-$TAG" | tr -d ' ')" \
  "contenders: exactly one wrapped command ran"
assert_eq "1" "$(cat "$BOX/contend-a.log" "$BOX/contend-b.log" | grep -c 'cached-suite: a suite is already running')" \
  "contenders: exactly one start was refused"
assert_eq "0 3" "$(printf '%s\n%s\n' "$CONTEND_STATUS_A" "$CONTEND_STATUS_B" | sort -n | tr '\n' ' ' | sed 's/ $//')" \
  "contenders: one run succeeded and the other exited 3"
assert_file_absent "$CLAIM" "contenders: the claim is gone once both have finished"

# A handoff during release: the wrapped command rewrites the owner record to another
# live process while it still holds the claim, and the finishing run must leave that
# record in place instead of deleting the directory. That is the release side of the
# claim contract, exercised deterministically rather than by racing two starts.
free_claim
cat > "$BOX/handoff.sh" <<'EOF'
CLAIM="$(git rev-parse --path-format=absolute --git-common-dir)/cached-suite/lock"
printf '%s %s\n' "$STEAL_PID" "2026-01-01T00:00:00Z" > "$CLAIM/owner"
EOF
export STEAL_PID=$$
( cd "$FIX" && bash "$SCRIPT" -- bash "$BOX/handoff.sh" >"$BOX/handoff.log" 2>&1 )
assert_eq "0" "$?" "handoff: the run itself succeeds"
assert_file_exists "$CLAIM/owner" "handoff: an owner record written during release survives"
assert_eq "$$" "$(cut -d' ' -f1 "$CLAIM/owner")" "handoff: the surviving record is the new owner's"
assert_file_not_matches "$BOX/handoff.log" 'cannot remove' \
  "handoff: the finishing run prints no error about the claim it no longer owns"
free_claim

# The release window the contract promises is safe: a successor creates its record
# **after** the finishing run unlinks its own and **before** the directory is removed.
# A `rm` stub on PATH rewrites the record at exactly that moment, so the window is
# exercised deterministically rather than by racing two starts.
free_claim
SUCCESSOR="$BOX/handoff-stub"
mkdir -p "$SUCCESSOR"
cat > "$SUCCESSOR/rm" <<EOF
#!/bin/bash
$(command -v rm) "\$@"; status=\$?
# After the old owner's record is gone, install a successor's record for this claim.
for arg in "\$@"; do
  if [ "\$arg" = "$CLAIM/owner" ]; then
    printf '%s %s\\n' "\$STEAL_PID" "2026-01-01T00:00:00Z" > "$CLAIM/owner"
  fi
done
exit \$status
EOF
chmod +x "$SUCCESSOR/rm"
export STEAL_PID=$$
( cd "$FIX" && PATH="$SUCCESSOR:$PATH" bash "$SCRIPT" -- true >"$BOX/release-window.log" 2>&1 )
assert_eq "0" "$?" "release window: the finishing run succeeds"
assert_file_exists "$CLAIM/owner" "release window: the successor's record survives the removal attempt"
assert_eq "$$" "$(cut -d' ' -f1 "$CLAIM/owner")" "release window: the surviving record is the successor's"
assert_file_not_matches "$BOX/release-window.log" 'cannot remove|Directory not empty' \
  "release window: the finishing run prints no error about the successor's claim"
free_claim

# Special paths at the claim: a symlink is never followed, and an owner record that is
# not a regular file is never opened — a FIFO would block the wrapper forever.
free_claim
mkdir -p "$CACHE"
mkdir -p "$BOX/symlink-target"
if ln -s "$BOX/symlink-target" "$CLAIM" 2>/dev/null && [ -L "$CLAIM" ]; then
  OUT="$(cached symlink-claim)"; STATUS=$?
  assert_eq "3" "$STATUS" "symlink claim: refused"
  assert_contains "$OUT" "it is a symlink, which this script never follows" "symlink claim: says why"
  assert_contains "$OUT" "rm -rf " "symlink claim: offers the manual recovery"
  assert_true "symlink claim: the link is left alone" -- [ -L "$CLAIM" ]
  assert_true "symlink claim: nothing was written through the link" -- [ -z "$(ls -A "$BOX/symlink-target")" ]
  rm -f "$CLAIM"
else
  # A host that cannot make a genuine symlink (the documented Git Bash host turns it
  # into a real file) is a capability gap of the fixture, not a wrapper failure.
  rm -rf "$CLAIM" "$BOX/symlink-target"
  skip "symlink claim: this host cannot create a genuine symlink, so the case cannot run"
fi

if mkfifo "$BOX/fifo-probe" 2>/dev/null && [ -p "$BOX/fifo-probe" ]; then
  rm -f "$BOX/fifo-probe"
  free_claim
  mkdir -p "$CLAIM"
  mkfifo "$CLAIM/owner"
  OUT="$( ( cd "$FIX" && timeout 20 bash "$SCRIPT" -- bash "$BOX/count.sh" fifo-claim ) 2>&1 )"; STATUS=$?
  assert_eq "3" "$STATUS" "FIFO owner record: refused without opening it, so it cannot block"
  assert_contains "$OUT" "its owner record is not a regular file" "FIFO owner record: says why"
  assert_not_contains "$OUT" "ran fifo-claim" "FIFO owner record: the command did not run"
  free_claim
else
  skip "FIFO owner record: this host cannot create a FIFO, so the case cannot run"
fi

# Ownership is decided by the claim's exclusive owner line, not by what `mkdir`
# reports: a `mkdir` that "succeeds" on a path whose owner line already exists must
# not win the claim. The stub reproduces exactly that — it creates the directory and
# plants an owner line naming a live process, then exits 0 — so a wrapper that
# trusted `mkdir`'s status would run its command here.
STUBDIR="$BOX/claim-stub"
mkdir -p "$STUBDIR"
cat > "$STUBDIR/mkdir" <<EOF
#!/bin/bash
$(command -v mkdir) "\$@" || exit \$?
if [ "\${1:-}" = "$CLAIM" ]; then
  printf '%s %s\n' "$$" "2026-01-01T00:00:00Z" > "$CLAIM/owner"
fi
exit 0
EOF
chmod +x "$STUBDIR/mkdir"
free_claim
BEFORE="$(runs)"
OUT="$( (cd "$FIX" && PATH="$STUBDIR:$PATH" bash "$SCRIPT" -- bash "$BOX/count.sh" mkdir-lied) 2>&1 )"; STATUS=$?
assert_eq "3" "$STATUS" \
  "mkdir that claimed success cannot take an owner line that already exists"
assert_contains "$OUT" "cached-suite: a suite is already running" "mkdir lie: refused with the refusal line"
assert_not_contains "$OUT" "ran mkdir-lied" "mkdir lie: the command did not run"
assert_eq "$BEFORE" "$(runs)" "mkdir lie: nothing ran"
assert_file_exists "$CLAIM/owner" "mkdir lie: the existing owner line is left in place"
free_claim

# A claim whose owner is gone is not reclaimed: the run stops and says what to do.
DEAD="$(bash -c 'printf %s $$')"   # a pid that has already exited, not a guessed one
free_claim
BEFORE="$(runs)"
mkdir -p "$CLAIM"
printf '%s 2026-01-01T00:00:00Z\n' "$DEAD" > "$CLAIM/owner"
OWNER_BEFORE="$(cat "$CLAIM/owner")"
OWNER_MODE_BEFORE="$(ls -ld "$CLAIM/owner" | cut -c1-10)"
OUT="$(cached dead-claim)"; STATUS=$?
assert_eq "3" "$STATUS" "dead claim: refused, never reclaimed"
assert_eq "$OWNER_BEFORE" "$(cat "$CLAIM/owner" 2>/dev/null)" \
  "dead claim: the refused run left the owner record byte-for-byte unchanged"
assert_eq "$OWNER_MODE_BEFORE" "$(ls -ld "$CLAIM/owner" | cut -c1-10)" \
  "dead claim: the refused run did not replace the record (its mode is unchanged)"
assert_contains "$OUT" "cached-suite: a suite is already running" \
  "dead claim: keeps the line a caller recognises as nothing-ran"
assert_contains "$OUT" "a claim is in the way" "dead claim: headline does not claim a live suite"
assert_contains "$OUT" "and that process is not running" "dead claim: says its owner is gone"
assert_contains "$OUT" "pid $DEAD, since 2026-01-01T00:00:00Z" "dead claim: names the recorded owner"
assert_contains "$OUT" "and that process is not running" "dead claim: says the owner is gone"
assert_contains "$OUT" "pause new suite starts in EVERY worktree that shares this clone" \
  "dead claim: requires the starts to be paused across the clone"
assert_contains "$OUT" "confirm that every suite process AND every wrapper invocation has stopped" \
  "dead claim: requires confirming that nothing is running"
assert_contains "$OUT" "keep the starts paused until" \
  "dead claim: keeps them paused until the claim is gone"
# The reported path is checked on its own, so the diagnostic and the removal
# operand cannot drift apart: both must round-trip to the one claim path.
REPORTED="$(printf '%s\n' "$OUT" | sed -n 's/^cached-suite: the claim is //p')"
assert_eq "$CLAIM" "$(eval printf '%s' "$REPORTED")" \
  "dead claim: the reported claim path is the claim and nothing else"
# Exactly one removal command, and its operand is the claim path as a single word.
RM_LINE="$(printf '%s\n' "$OUT" | sed -n 's/^  rm -rf //p')"
assert_eq "1" "$(printf '%s\n' "$OUT" | grep -c '^  rm -rf ')" \
  "dead claim: prints exactly one removal command"
assert_eq "$CLAIM" "$(eval printf '%s' "$RM_LINE")" \
  "dead claim: the removal command's operand is the claim path and nothing else"
assert_file_exists "$CLAIM/owner" "dead claim: the claim is left intact"
assert_eq "$BEFORE" "$(runs)" "dead claim: nothing ran"

# A directory with no owner line is not yet a claim: the owner line is the decision,
# so the first invocation to create it owns the run — nothing is removed to get
# there, and nothing an owner line names can ever be taken over. Age is irrelevant.
free_claim
mkdir -p "$CLAIM"
touch -t 202001010000 "$CLAIM" 2>/dev/null
assert_true "ownerless claim: the fixture really aged the directory" \
  -- [ -n "$(find "$CLAIM" -maxdepth 1 -mmin +1 2>/dev/null)" ]
OUT="$(cached ownerless)"; STATUS=$?
assert_eq "0" "$STATUS" "ownerless claim: the next run takes it and runs"
assert_contains "$OUT" "ran ownerless" "ownerless claim: the command ran"
assert_file_absent "$CLAIM" "ownerless claim: it is released with the run"

# A blank owner record is indeterminate: the wrapper cannot tell whether a wrapper is
# starting, so it says so and does not decide the claim's fate.
free_claim
mkdir -p "$CLAIM"
printf '\n' > "$CLAIM/owner"
OUT="$(cached blank-owner)"; STATUS=$?
assert_eq "3" "$STATUS" "blank owner record: refused"
assert_contains "$OUT" "its owner record is empty or unreadable" \
  "blank owner record: reported as indeterminate, not as a dead owner"
assert_contains "$OUT" "every wrapper invocation has stopped" \
  "blank owner record: the recovery requires idle wrappers as well as idle commands"
assert_file_exists "$CLAIM/owner" "blank owner record: left intact"

# A record the process cannot read at all is the same indeterminate case. Making it
# unreadable needs a non-root user: the owner of a file can always chmod it back, but
# cannot read it while the mode denies it.
if [ "$(id -u)" != "0" ]; then
  free_claim
  mkdir -p "$CLAIM"
  printf '4242 2026-01-01T00:00:00Z\n' > "$CLAIM/owner"
  chmod 000 "$CLAIM/owner"
  OUT="$(cached unreadable-owner)"; STATUS=$?
  chmod 644 "$CLAIM/owner"
  assert_eq "3" "$STATUS" "unreadable owner record: refused"
  assert_contains "$OUT" "its owner record is empty or unreadable" \
    "unreadable owner record: reported as indeterminate"
  assert_not_contains "$OUT" "Permission denied" \
    "unreadable owner record: the wrapper's own stderr stays clean"
  assert_file_exists "$CLAIM/owner" "unreadable owner record: left intact"
else
  skip "unreadable owner record: this user can always read its own file, so the case cannot run"
fi
free_claim

# An owner record with pid 0 would probe this process's own group, so it is not an
# owner: the claim is abandoned, and the recovery is shown.
free_claim
mkdir -p "$CLAIM"
printf '0 2026-01-01T00:00:00Z\n' > "$CLAIM/owner"
OUT="$(cached zero-pid)"; STATUS=$?
assert_eq "3" "$STATUS" "pid 0 in the owner record: refused as abandoned"
assert_contains "$OUT" "its owner record is empty or unreadable" \
  "pid 0: never probed as a live owner"
assert_contains "$OUT" "rm -rf " "pid 0: the recovery instructions are shown"
assert_file_exists "$CLAIM/owner" "pid 0: the claim is left intact"

# A claim path that is a symlink nobody can follow is still a claim on disk: the
# wrapper describes it, offers the recovery, and leaves the link alone.
free_claim
if ln -s "$BOX/no-such-target" "$CLAIM" 2>/dev/null && [ -L "$CLAIM" ]; then
  OUT="$(cached dangling-claim)"; STATUS=$?
  assert_eq "3" "$STATUS" "dangling claim: refused"
  assert_contains "$OUT" "it is a symlink, which this script never follows" \
    "dangling claim: describes what it found"
  assert_contains "$OUT" "rm -rf " "dangling claim: the recovery instructions are shown"
  assert_true "dangling claim: the link is left intact" -- [ -L "$CLAIM" ]
else
  rm -rf "$CLAIM"
  skip "dangling claim: this host cannot create a genuinely dangling symlink"
fi
free_claim

# A failed acquisition whose claim is not on disk: the wrapper cannot tell a holder
# that released normally from a `mkdir` that failed for its own reason, so it is a
# refusal — nothing ran — and it prints no cleanup command, because there is no
# claim. The failure is a real one: a `mkdir` stub on PATH fails for this one path
# and delegates everything else, so the wrapper's own branch runs.
STUBDIR="$BOX/mkdir-stub"
mkdir -p "$STUBDIR"
cat > "$STUBDIR/mkdir" <<EOF
#!/bin/bash
if [ "\${1:-}" = "$CLAIM" ]; then
  printf 'mkdir: cannot create directory %s: Input/output error\n' "\$1" >&2
  exit 1
fi
exec $(command -v mkdir) "\$@"
EOF
chmod +x "$STUBDIR/mkdir"
free_claim
OUT="$( (cd "$FIX" && PATH="$STUBDIR:$PATH" bash "$SCRIPT" -- bash "$BOX/count.sh" absent-claim) 2>&1 )"; STATUS=$?
assert_eq "3" "$STATUS" "absent claim: a refusal, so the checkpoint records no verification"
assert_contains "$OUT" "cached-suite: a suite is already running" \
  "absent claim: keeps the line a caller recognises"
assert_contains "$OUT" "(the claim was gone before it could be inspected)" \
  "absent claim: says truthfully that it could not be inspected"
assert_contains "$OUT" "Input/output error" "absent claim: passes mkdir's own diagnostic through"
assert_not_contains "$OUT" "rm -rf" "absent claim: no cleanup command for a path that is not there"
assert_not_contains "$OUT" "ran absent-claim" "absent claim: the command did not run"
assert_file_absent "$CLAIM" "absent claim: the path is still absent afterwards"

# A file where the claim should be is not a claim this script made.
free_claim
printf 'not a lock\n' > "$CLAIM"
OUT="$(cached odd-claim)"; STATUS=$?
assert_eq "3" "$STATUS" "a non-directory claim: refused"
assert_contains "$OUT" "it is not a directory this script created" "a non-directory claim: says so"
assert_file_exists "$CLAIM" "a non-directory claim: left intact"

# A checkout whose path holds a space: the diagnostic still names exactly one claim
# path, and the printed command's operand is that one path — checked in a
# disposable fixture by reading the rendering back, never by running it.
SPACED="$BOX/with space'and quote/repo"
# A copy of the library's fixture repository, at a path holding a space and a quote:
# the invariant in tests/test-lib.sh keeps repository creation inside the library, so
# this case reuses the library's repository instead of making its own.
mkdir -p "${SPACED%/*}"
cp -r "$FIX/." "$SPACED/" || fail "spaced checkout: the fixture copy failed"
# The claim this case writes and clears is derived from the copy's own `.git`, never
# from Git discovery: if the copy left an empty directory, discovery would climb to the
# enclosing repository and a recursive delete would then remove *this clone's* claim.
# Git is asked to confirm the copied repository's directory instead of choosing it.
assert_eq "$SPACED/.git" \
  "$(git -C "$SPACED" rev-parse --path-format=absolute --git-common-dir)" \
  "space-and-quote checkout: git resolves the copy's own repository directory"
SPACED_CLAIM="$SPACED/.git/cached-suite/lock"
SPACED_DEAD="$(bash -c 'printf %s $$')"
rm -rf "$SPACED/.git/cached-suite"
mkdir -p "$SPACED_CLAIM"
printf '%s 2026-01-01T00:00:00Z\n' "$SPACED_DEAD" > "$SPACED_CLAIM/owner"
OUT="$( (cd "$SPACED" && bash "$SCRIPT" -- true) 2>&1 )"; STATUS=$?
assert_eq "3" "$STATUS" "spaced checkout: the abandoned claim is refused"
assert_eq "1" "$(printf '%s\n' "$OUT" | grep -c '^  rm -rf ')" \
  "space-and-quote checkout: exactly one removal command is printed"
SPACED_RM="$(printf '%s\n' "$OUT" | sed -n 's/^  rm -rf //p')"
assert_eq "$SPACED_CLAIM" "$(eval printf '%s' "$SPACED_RM")" \
  "space-and-quote checkout: the printed operand is the claim path and nothing else"
SPACED_REPORTED="$(printf '%s\n' "$OUT" | sed -n 's/^cached-suite: the claim is //p')"
assert_eq "$SPACED_CLAIM" "$(eval printf '%s' "$SPACED_REPORTED")" \
  "space-and-quote checkout: the reported claim path is the claim and nothing else"
assert_file_exists "$SPACED_CLAIM/owner" "space-and-quote checkout: the claim is left intact"

# Cleanup is the owner's alone: a claim written by this invocation goes, one that
# merely names this pid must not be touched by anything else.
free_claim
OUT="$(cached owner-cleanup)"; STATUS=$?
assert_eq "0" "$STATUS" "owner cleanup: the command runs"
assert_contains "$OUT" "ran owner-cleanup" "owner cleanup: the command ran"
assert_file_absent "$CLAIM" "owner cleanup: the claim is gone after a green run"
OUT="$(cached fail)"; STATUS=$?
assert_eq "1" "$STATUS" "owner cleanup: a failing command's status passes through"
assert_file_absent "$CLAIM" "owner cleanup: the claim is gone after a failure too"
(cd "$FIX" && bash "$SCRIPT" -- : >/dev/null 2>&1)
assert_file_absent "$CLAIM" "owner cleanup: a bare success leaves no claim"

finish
