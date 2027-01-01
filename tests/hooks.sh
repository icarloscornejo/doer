#!/usr/bin/env bash
# Smoke tests for wk plugin PreToolUse guards (hooks/*.sh, hooks/replay-restore.py).
#
# Run from anywhere:
#   bash tests/hooks.sh
#
# No external frameworks: bash + jq + python3. Every scenario runs in a fresh
# scratch git repo under a temp dir. This is the FIRST test file for any hook
# in this repo; it exists specifically to close the gap that let
# protolog-temp-commit-integrity-guard.sh ship fail-open (7.7.0): a hook with
# no test is a hook nobody notices going dead.
#
# IMPORTANT test-harness note, learned the hard way while writing this file:
# never call run_guard() via `SZ=$(run_guard ...)` command substitution.
# That forks a subshell around the WHOLE function call, and the guard's own
# `bash "$guard"` then runs as a child of that subshell, not of this script,
# which breaks the $PPID match against the session marker (named after this
# script's own $$) and makes every guard look silently inert regardless of
# what it actually decided. Call run_guard() as a plain statement, then read
# the output file's size separately via guard_out_size() (safe to wrap in
# $(...), since by then the guard has already run to completion in the
# foreground and nothing further is $PPID-sensitive).

set -u
unset MI_SESSION_DATA

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROTOLOG_INTEGRITY="${REPO_ROOT}/hooks/protolog-temp-commit-integrity-guard.sh"
PROTOLOG_REVERT="${REPO_ROOT}/hooks/protolog-revert-conflict-guard.sh"
REPLAY_INTEGRITY="${REPO_ROOT}/hooks/replay-temp-commit-integrity-guard.sh"
REPLAY_REVERT="${REPO_ROOT}/hooks/replay-revert-conflict-guard.sh"
REPLAY_RESTORE="${REPO_ROOT}/hooks/replay-restore.py"
PROTOLOG_RESTORE="${REPO_ROOT}/hooks/protolog-restore.py"
GIT_COMMIT_GUARD="${REPO_ROOT}/hooks/git-commit-no-verify-guard.sh"

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); echo "PASS  $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL  $1${2:+ -- $2}"; }

assert_eq() { # assert_eq <desc> <expected> <actual>
  if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "expected '$2', got '$3'"; fi
}

TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

run_guard() { # run_guard <guard> <command-string> <outfile>. Plain statement only, see header.
  local guard="$1" cmd="$2" out="$3"
  printf '%s' "{\"tool_input\":{\"command\":\"${cmd}\"}}" | bash "$guard" > "$out"
}
guard_out_size() { # guard_out_size <outfile>: 0 = allow (silent), >0 = deny (JSON on stdout).
  wc -c < "$1" | tr -d ' '
}

new_scratch_repo() { # new_scratch_repo <dir>: init + one base commit
  local dir="$1"
  mkdir -p "$dir"
  ( cd "$dir" \
    && git init -q . \
    && git config user.email t@t.t \
    && git config user.name t )
}

write_marker() { # write_marker <dir> <skill>: marker keyed to the CURRENT shell's $$,
  # which must equal the $PPID the guard sees, since the guard runs as this
  # script's direct child (see the header note on why never $()).
  local dir="$1" skill="$2"
  mkdir -p "$dir/.doer"
  printf '{"pid":%d,"host":"%s","skill":"%s","touched_at":%d}\n' \
    "$$" "$(hostname)" "$skill" "$(date +%s)" > "$dir/.doer/wk-session-$$.json"
}

sec_syntax() {
# --- syntax ---
bash -n "$PROTOLOG_INTEGRITY" && pass "protolog-temp-commit-integrity-guard.sh parses" || fail "protolog-temp-commit-integrity-guard.sh parses"
bash -n "$PROTOLOG_REVERT" && pass "protolog-revert-conflict-guard.sh parses" || fail "protolog-revert-conflict-guard.sh parses"
bash -n "$REPLAY_INTEGRITY" && pass "replay-temp-commit-integrity-guard.sh parses" || fail "replay-temp-commit-integrity-guard.sh parses"
bash -n "$REPLAY_REVERT" && pass "replay-revert-conflict-guard.sh parses" || fail "replay-revert-conflict-guard.sh parses"
bash -n "$GIT_COMMIT_GUARD" && pass "git-commit-no-verify-guard.sh parses" || fail "git-commit-no-verify-guard.sh parses"
python3 -c "import ast; ast.parse(open('${REPLAY_RESTORE}').read())" \
  && pass "replay-restore.py parses" || fail "replay-restore.py parses"
python3 -c "import ast; ast.parse(open('${PROTOLOG_RESTORE}').read())" \
  && pass "protolog-restore.py parses" || fail "protolog-restore.py parses"
jq . "${REPO_ROOT}/hooks/hooks.json" > /dev/null && pass "hooks.json is valid JSON" || fail "hooks.json is valid JSON"
}

sec_protolog_fail_open() {
# =====================================================================
# protolog-temp-commit-integrity-guard.sh: the fail-open regression
# =====================================================================
DIR="$TMPDIR_TEST/protolog-prod-shape"
new_scratch_repo "$DIR"
cd "$DIR" || exit 1
printf 'fun a() {\n    val x = 1\n}\n' > Foo.kt
git add -A && git commit -q --no-verify -m base
write_marker "$DIR" protologs
printf 'fun a() {\n    val x = 1\n    val leaked = refactorProhibido()\n    println("PROTOLOG - hola")\n}\n' > Foo.kt

run_guard "$PROTOLOG_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"[TEMP] PROTOLOG round 1. DO NOT MERGE\"' \
  "$DIR/out.txt"
SZ=$(guard_out_size "$DIR/out.txt")
if [ "$SZ" -gt 0 ]; then
  pass "protolog integrity guard denies a forbidden refactor under the REAL production command shape (git add -A && git commit, nothing pre-staged)"
else
  fail "protolog integrity guard denies a forbidden refactor under the REAL production command shape" \
    "guard allowed it (this is the exact 7.7.0 regression: --cached alone sees an empty index before git add -A runs)"
fi

git checkout -q -- Foo.kt
printf 'fun a() {\n    val x = 1\n    println("PROTOLOG - solo log")\n}\n' > Foo.kt
run_guard "$PROTOLOG_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"[TEMP] PROTOLOG round 2. DO NOT MERGE\"' \
  "$DIR/out2.txt"
SZ=$(guard_out_size "$DIR/out2.txt")
assert_eq "protolog integrity guard allows a clean PROTOLOG-only addition" "0" "$SZ"

run_guard "$PROTOLOG_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"unrelated real commit\"' \
  "$DIR/out3.txt"
SZ=$(guard_out_size "$DIR/out3.txt")
assert_eq "protolog integrity guard is inert on a non-[TEMP]-PROTOLOG commit" "0" "$SZ"

cd "$REPO_ROOT" || exit 1
}

sec_protolog_rounds() {
# =====================================================================
# protolog-temp-commit-integrity-guard.sh: round 2+ and the embedded-line
# scanner, now that both checks are one call to protolog-restore.py check
# =====================================================================
DIR="$TMPDIR_TEST/protolog-round2"
new_scratch_repo "$DIR"
cd "$DIR" || exit 1
printf 'fun a() {\n    val x = 1\n}\n' > Foo.kt
git add -A && git commit -q --no-verify -m base
write_marker "$DIR" protologs

printf 'fun a() {\n    val x = 1\n    println("PROTOLOG - r1")\n}\n' > Foo.kt
git add -A && git commit -q --no-verify -m "[TEMP] PROTOLOG round 1. DO NOT MERGE"

printf 'fun a() {\n    val x = 1\n    println("PROTOLOG - r1")\n    println("PROTOLOG - r2")\n}\n' > Foo.kt
run_guard "$PROTOLOG_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"[TEMP] PROTOLOG round 2. DO NOT MERGE\"' \
  "$DIR/out_round2.txt"
SZ=$(guard_out_size "$DIR/out_round2.txt")
assert_eq "protolog integrity guard allows round 2 (parent already carries round 1's lines)" "0" "$SZ"

git checkout -q -- Foo.kt
printf 'fun a() {\n    println("PROTOLOG - r1")\n}\n' > Foo.kt
run_guard "$PROTOLOG_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"[TEMP] PROTOLOG round 3. DO NOT MERGE\"' \
  "$DIR/out_round3.txt"
SZ=$(guard_out_size "$DIR/out_round3.txt")
[ "$SZ" -gt 0 ] && pass "protolog integrity guard denies a real line deleted between rounds (val x = 1 is gone)" \
  || fail "protolog integrity guard denies a real line deleted between rounds"
git checkout -q -- Foo.kt

cd "$REPO_ROOT" || exit 1
}

sec_protolog_restore() {
# =====================================================================
# protolog-restore.py: byte-exact restore-equality invariant, and the
# balanced-paren scanner that replaces a prefix-only regex
# =====================================================================
DIR="$TMPDIR_TEST/protolog-restore"
mkdir -p "$DIR"
cd "$DIR" || exit 1

printf 'fun a() {\n    val x = 1\n}\n' > parent.kt
printf 'fun a() {\n    val x = 1\n    println("PROTOLOG - hola")\n}\n' > post_ok.kt
python3 "$PROTOLOG_RESTORE" check post_ok.kt parent.kt > /dev/null 2>&1
assert_eq "protolog-restore.py check: a clean standalone addition matches the parent" "0" "$?"

printf 'fun a() {\n    val leaked = true\n    println("PROTOLOG - hola")\n}\n' > post_added.kt
python3 "$PROTOLOG_RESTORE" check post_added.kt parent.kt > /dev/null 2>&1
assert_eq "protolog-restore.py check: a non-PROTOLOG line ADDED is denied (exit 1)" "1" "$?"

printf 'fun a() {\n    println("PROTOLOG - hola")\n}\n' > post_deleted.kt
python3 "$PROTOLOG_RESTORE" check post_deleted.kt parent.kt > /dev/null 2>&1
assert_eq "protolog-restore.py check: a non-PROTOLOG line DELETED is denied too (the old line-added-only diff missed this)" "1" "$?"

# The exact case a prefix-only regex misses: business logic glued on after
# the call's own real closing paren.
printf 'fun a() {\n    println("PROTOLOG - x"); updateBusinessState()\n}\n' > post_trap1.kt
python3 "$PROTOLOG_RESTORE" check post_trap1.kt parent.kt > /dev/null 2>&1
assert_eq "protolog-restore.py check: business logic glued after the call is Check B (exit 2), not silently accepted" "2" "$?"

printf 'fun a() {\n    .also { println("PROTOLOG - x"); updateBusinessState() }\n}\n' > post_trap2.kt
python3 "$PROTOLOG_RESTORE" check post_trap2.kt parent.kt > /dev/null 2>&1
assert_eq "protolog-restore.py check: business logic inside .also{} after the call is also Check B" "2" "$?"

# A statement-terminator semicolon is NOT glued business logic (Java/Rust
# require one for this exact call); must NOT be flagged.
printf '    System.out.println("PROTOLOG - x");\n' > post_semi.java
printf '' > parent_empty.java
python3 "$PROTOLOG_RESTORE" check post_semi.java parent_empty.java > /dev/null 2>&1
assert_eq "protolog-restore.py check: a trailing statement semicolon is standalone, not Check B" "0" "$?"

printf '    println("PROTOLOG - x"); updateBusinessState();\n' > post_semi_trap.kt
python3 "$PROTOLOG_RESTORE" check post_semi_trap.kt parent_empty.java > /dev/null 2>&1
assert_eq "protolog-restore.py check: a second statement after the semicolon is still Check B" "2" "$?"

# DOER-9: the Rust and Swift call forms protologs may write are standalone lines
# too, so check accepts them and strip removes them like the other stacks.
printf 'fn a() {\n    let x = 1;\n}\n' > parent.rs
for rust_call in 'eprintln!("PROTOLOG - x");' 'log::info!("PROTOLOG - x={}", x);' 'tracing::info!("PROTOLOG - x");'; do
  printf 'fn a() {\n    let x = 1;\n    %s\n}\n' "$rust_call" > post_call.rs
  python3 "$PROTOLOG_RESTORE" check post_call.rs parent.rs > /dev/null 2>&1
  assert_eq "protolog-restore.py check: Rust '${rust_call%%(*}' is a standalone line" "0" "$?"
  assert_eq "protolog-restore.py strip: Rust '${rust_call%%(*}' removes the line exactly" "$(cat parent.rs)" "$(python3 "$PROTOLOG_RESTORE" strip post_call.rs 2>/dev/null)"
done
printf 'func a() {\n    let x = 1\n}\n' > parent.swift
printf 'func a() {\n    let x = 1\n    Logger().notice("PROTOLOG - x=\\(x, privacy: .public)")\n}\n' > post_logger.swift
python3 "$PROTOLOG_RESTORE" check post_logger.swift parent.swift > /dev/null 2>&1
assert_eq "protolog-restore.py check: Swift Logger().notice with a privacy interpolation is standalone" "0" "$?"
assert_eq "protolog-restore.py strip: Swift Logger().notice removes the line exactly" "$(cat parent.swift)" "$(python3 "$PROTOLOG_RESTORE" strip post_logger.swift 2>/dev/null)"
printf 'fn a() {\n    eprintln!("PROTOLOG - x"); do_work();\n}\n' > post_rs_trap.rs
python3 "$PROTOLOG_RESTORE" check post_rs_trap.rs parent.rs > /dev/null 2>&1
assert_eq "protolog-restore.py check: work glued after eprintln! is still Check B" "2" "$?"

# Parens and an escaped quote inside the message itself: still standalone.
printf 'fun a() {\n    val x = 1\n    println("PROTOLOG - result=(${x.y()})")\n}\n' > post_parens.kt
python3 "$PROTOLOG_RESTORE" check post_parens.kt parent.kt > /dev/null 2>&1
assert_eq "protolog-restore.py check: parens inside the message do not confuse the scanner" "0" "$?"

printf 'fun a() {\n    val x = 1\n    println("PROTOLOG - msg with \\"quoted\\" word")\n}\n' > post_escq.kt
python3 "$PROTOLOG_RESTORE" check post_escq.kt parent.kt > /dev/null 2>&1
assert_eq "protolog-restore.py check: an escaped quote inside the message does not confuse the scanner" "0" "$?"

printf 'fun a(): Int {\n    return foo()\n}\n' > parent_also.kt
printf 'fun a(): Int {\n    return foo()\n        .also { println("PROTOLOG - result=$it") }\n}\n' > post_also.kt
python3 "$PROTOLOG_RESTORE" check post_also.kt parent_also.kt > /dev/null 2>&1
assert_eq "protolog-restore.py check: a standalone .also{} continuation matches the parent" "0" "$?"

printf 'println("PROTOLOG - x")\n' > post_new.kt
printf '' > parent_new.kt
python3 "$PROTOLOG_RESTORE" check post_new.kt parent_new.kt > /dev/null 2>&1
assert_eq "protolog-restore.py check: a new file that is only PROTOLOG lines matches an empty parent" "0" "$?"

printf 'fun helper() {}\nprintln("PROTOLOG - x")\n' > post_new_bad.kt
python3 "$PROTOLOG_RESTORE" check post_new_bad.kt parent_new.kt > /dev/null 2>&1
assert_eq "protolog-restore.py check: a new file with real code too is denied" "1" "$?"

printf 'fun a() {\r\n    val x = 1\r\n}\r\n' > parent_crlf.kt
printf 'fun a() {\r\n    val x = 1\r\n    println("PROTOLOG - hola")\r\n}\r\n' > post_crlf.kt
python3 "$PROTOLOG_RESTORE" check post_crlf.kt parent_crlf.kt > /dev/null 2>&1
assert_eq "protolog-restore.py check: CRLF line endings preserved through the round trip" "0" "$?"

printf 'fun a() {\n    val x = 1\n}' > parent_nonl.kt
printf 'fun a() {\n    val x = 1\n    println("PROTOLOG - hola")\n}' > post_nonl.kt
python3 "$PROTOLOG_RESTORE" check post_nonl.kt parent_nonl.kt > /dev/null 2>&1
assert_eq "protolog-restore.py check: missing final newline preserved through the round trip" "0" "$?"

STRIP_OUT="$(python3 "$PROTOLOG_RESTORE" strip post_ok.kt)"
EXPECTED="$(cat parent.kt)"
assert_eq "protolog-restore.py strip: reconstructs the exact original file" "$EXPECTED" "$STRIP_OUT"

python3 "$PROTOLOG_RESTORE" strip post_trap1.kt > /dev/null 2>&1
assert_eq "protolog-restore.py strip: strict mode refuses the embedded trap too (exit 2), never a silent partial strip" "2" "$?"

printf 'fun a() {\n    val x = 1.also { println("PROTOLOG - x") }; extra()\n}\n' > post_lenient.kt
LENIENT_OUT="$(python3 "$PROTOLOG_RESTORE" strip post_lenient.kt --lenient 2>/dev/null)"
assert_eq "protolog-restore.py strip --lenient: strips only the documented embedded shape, keeps the rest of the line" \
  'fun a() {
    val x = 1; extra()
}' "$LENIENT_OUT"

cd "$REPO_ROOT" || exit 1
}

sec_replay_restore() {
# =====================================================================
# replay-restore.py: byte-exact restore-equality invariant
# =====================================================================
DIR="$TMPDIR_TEST/restore"
mkdir -p "$DIR"
cd "$DIR" || exit 1

printf 'fun a() {\n    val x = 1\n}\n' > parent.kt
printf 'fun a() {\n    // REPLAY START T1\n    // REPLAY-ORIG:    val x = 1\n    val x = FORCED\n// REPLAY END T1\n}\n' > post_ok.kt
python3 "$REPLAY_RESTORE" check post_ok.kt parent.kt > /dev/null 2>&1
assert_eq "replay-restore.py check: well-formed block matches parent" "0" "$?"

printf 'fun a() {\n    val leaked = true\n    // REPLAY START T1\n    // REPLAY-ORIG:    val x = 1\n    val x = FORCED\n// REPLAY END T1\n}\n' > post_bad.kt
python3 "$REPLAY_RESTORE" check post_bad.kt parent.kt > /dev/null 2>&1
assert_eq "replay-restore.py check: line added outside a block is denied (exit 1)" "1" "$?"

printf 'fun a() {\n    // REPLAY START T1\n    // REPLAY-ORIG:    val x = 1\n    val x = FORCED\n}\n' > post_unbal.kt
python3 "$REPLAY_RESTORE" check post_unbal.kt parent.kt > /dev/null 2>&1
assert_eq "replay-restore.py check: missing REPLAY END is a structural violation (exit 2)" "2" "$?"

printf 'fun a() {\n    // REPLAY START T1\n    // REPLAY START T2\n    // REPLAY END T2\n// REPLAY END T1\n}\n' > post_nested.kt
python3 "$REPLAY_RESTORE" check post_nested.kt parent.kt > /dev/null 2>&1
assert_eq "replay-restore.py check: nested REPLAY START is a structural violation (exit 2)" "2" "$?"

printf 'fun a() {\r\n    val x = 1\r\n}\r\n' > parent_crlf.kt
printf 'fun a() {\r\n    // REPLAY START T1\r\n    // REPLAY-ORIG:    val x = 1\r\n    val x = FORCED\r\n// REPLAY END T1\r\n}\r\n' > post_crlf.kt
python3 "$REPLAY_RESTORE" check post_crlf.kt parent_crlf.kt > /dev/null 2>&1
assert_eq "replay-restore.py check: CRLF line endings preserved through the round trip" "0" "$?"

printf 'fun a() {\n    val x = 1\n}' > parent_nonl.kt
printf 'fun a() {\n    // REPLAY START T1\n    // REPLAY-ORIG:    val x = 1\n    val x = FORCED\n// REPLAY END T1\n}' > post_nonl.kt
python3 "$REPLAY_RESTORE" check post_nonl.kt parent_nonl.kt > /dev/null 2>&1
assert_eq "replay-restore.py check: missing final newline preserved through the round trip" "0" "$?"

# round 2: parent already carries a round-1 block; both sides get stripped,
# so a same-site payload swap still matches.
printf 'fun a() {\n    // REPLAY START T1\n    // REPLAY-ORIG:    val x = 1\n    val x = FORCED_A\n// REPLAY END T1\n}\n' > parent_r2.kt
printf 'fun a() {\n    // REPLAY START T1\n    // REPLAY-ORIG:    val x = 1\n    val x = FORCED_B\n// REPLAY END T1\n}\n' > post_r2.kt
python3 "$REPLAY_RESTORE" check post_r2.kt parent_r2.kt > /dev/null 2>&1
assert_eq "replay-restore.py check: round 2 same-site payload swap still matches (both sides stripped)" "0" "$?"

STRIP_OUT="$(python3 "$REPLAY_RESTORE" strip post_ok.kt)"
EXPECTED="$(cat parent.kt)"
assert_eq "replay-restore.py strip: reconstructs the exact original file" "$EXPECTED" "$STRIP_OUT"

cd "$REPO_ROOT" || exit 1
}

sec_replay_guard() {
# =====================================================================
# replay-temp-commit-integrity-guard.sh
# =====================================================================
DIR="$TMPDIR_TEST/replay-guard"
new_scratch_repo "$DIR"
cd "$DIR" || exit 1
printf 'fun a() {\n    val orders = api.getOrders(id)\n}\n' > Foo.kt
git add -A && git commit -q --no-verify -m base
write_marker "$DIR" replay

cat > Foo.kt <<'EOF'
fun a() {
    // REPLAY START T1
    // REPLAY-ORIG:    val orders = api.getOrders(id)
    val orders = FORCED
    println("PROTOLOG_RESPONSE - entry")
    println("PROTOLOG_RESPONSE - applied")
    // REPLAY END T1
}
EOF
run_guard "$REPLAY_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"[TEMP] REPLAY PDE-1: force orders. DO NOT MERGE\"' \
  "$DIR/out_a.txt"
SZ=$(guard_out_size "$DIR/out_a.txt")
assert_eq "replay integrity guard allows a well-formed additive block with REPLAY-ORIG" "0" "$SZ"

git checkout -q -- Foo.kt
cat > Foo.kt <<'EOF'
fun a() {
    val leaked = true
    // REPLAY START T1
    // REPLAY-ORIG:    val orders = api.getOrders(id)
    val orders = FORCED
    // REPLAY END T1
}
EOF
run_guard "$REPLAY_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"[TEMP] REPLAY PDE-1: force orders. DO NOT MERGE\"' \
  "$DIR/out_b.txt"
SZ=$(guard_out_size "$DIR/out_b.txt")
[ "$SZ" -gt 0 ] && pass "replay integrity guard denies a line added outside a block" \
  || fail "replay integrity guard denies a line added outside a block"

git checkout -q -- Foo.kt
cat > Foo.kt <<'EOF'
fun a() {
    // REPLAY START T1
    // REPLAY-ORIG:    val orders = api.getOrders(id)
    val orders = FORCED
    // REPLAY END T1
}
EOF
run_guard "$REPLAY_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"[TEMP] REPLAY PDE-1: force orders\"' \
  "$DIR/out_c.txt"
SZ=$(guard_out_size "$DIR/out_c.txt")
[ "$SZ" -gt 0 ] && pass "replay integrity guard denies a commit message missing DO NOT MERGE" \
  || fail "replay integrity guard denies a commit message missing DO NOT MERGE"

git checkout -q -- Foo.kt
printf 'payload data' > NuevoAsset.kt
run_guard "$REPLAY_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"[TEMP] REPLAY PDE-1: force orders. DO NOT MERGE\"' \
  "$DIR/out_d.txt"
SZ=$(guard_out_size "$DIR/out_d.txt")
[ "$SZ" -gt 0 ] && pass "replay integrity guard denies a brand new source file in a [TEMP] REPLAY commit" \
  || fail "replay integrity guard denies a brand new source file in a [TEMP] REPLAY commit"
rm -f NuevoAsset.kt

run_guard "$REPLAY_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"unrelated real fix\"' \
  "$DIR/out_e.txt"
SZ=$(guard_out_size "$DIR/out_e.txt")
assert_eq "replay integrity guard is inert on a non-[TEMP]-REPLAY commit" "0" "$SZ"

# round 2: same-site payload swap, purely a matter of restore-equality holding.
git checkout -q -- Foo.kt
cat > Foo.kt <<'EOF'
fun a() {
    // REPLAY START T1
    // REPLAY-ORIG:    val orders = api.getOrders(id)
    val orders = FORCED_A
    // REPLAY END T1
}
EOF
git add -A && git commit -q --no-verify -m "[TEMP] REPLAY PDE-1: round 1. DO NOT MERGE"
cat > Foo.kt <<'EOF'
fun a() {
    // REPLAY START T1
    // REPLAY-ORIG:    val orders = api.getOrders(id)
    val orders = FORCED_B
    // REPLAY END T1
}
EOF
run_guard "$REPLAY_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"[TEMP] REPLAY PDE-1: round 2. DO NOT MERGE\"' \
  "$DIR/out_f.txt"
SZ=$(guard_out_size "$DIR/out_f.txt")
assert_eq "replay integrity guard allows round 2 (same-site payload swap, parent already has a block)" "0" "$SZ"

# purely additive second block, no REPLAY-ORIG needed.
cat > Foo.kt <<'EOF'
fun a() {
    // REPLAY START T1
    // REPLAY-ORIG:    val orders = api.getOrders(id)
    val orders = FORCED_B
    // REPLAY END T1
    // REPLAY START T2
    println("PROTOLOG_RESPONSE - extra diagnostic")
    // REPLAY END T2
}
EOF
run_guard "$REPLAY_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"[TEMP] REPLAY PDE-1: round 3. DO NOT MERGE\"' \
  "$DIR/out_g.txt"
SZ=$(guard_out_size "$DIR/out_g.txt")
assert_eq "replay integrity guard allows a purely additive block with no REPLAY-ORIG line" "0" "$SZ"

cd "$REPO_ROOT" || exit 1
}

sec_marker_gate() {
# =====================================================================
# Session-marker gate: every guard must be silent with no live marker
# =====================================================================
DIR="$TMPDIR_TEST/no-marker"
new_scratch_repo "$DIR"
cd "$DIR" || exit 1
printf 'fun a() {\n    val leaked = true\n}\n' > Foo.kt
git add -A && git commit -q --no-verify -m base
# deliberately NOT calling write_marker: no .doer/wk-session-*.json exists.

run_guard "$PROTOLOG_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"[TEMP] PROTOLOG round 1. DO NOT MERGE\"' \
  "$DIR/out_nomark1.txt"
SZ=$(guard_out_size "$DIR/out_nomark1.txt")
assert_eq "protolog-temp-commit-integrity-guard.sh is silent with no live session marker" "0" "$SZ"

run_guard "$REPLAY_INTEGRITY" \
  'git add -A && git commit --no-verify -m \"[TEMP] REPLAY X: y. DO NOT MERGE\"' \
  "$DIR/out_nomark2.txt"
SZ=$(guard_out_size "$DIR/out_nomark2.txt")
assert_eq "replay-temp-commit-integrity-guard.sh is silent with no live session marker" "0" "$SZ"

run_guard "$GIT_COMMIT_GUARD" \
  'git commit -n -m \"no marker, bare commit\"' \
  "$DIR/out_nomark3.txt"
SZ=$(guard_out_size "$DIR/out_nomark3.txt")
assert_eq "git-commit-no-verify-guard.sh is silent with no live session marker" "0" "$SZ"

# The squash pipe commits through git-ops.sh, which runs the repo's hooks: a
# message that merely mentions "git commit" must not block it. Each denied case
# differs from an allowed one in a single element.
write_marker "$DIR" doer
guard_case() { # guard_case <allow|deny> <label> <command as JSON string content>
  run_guard "$GIT_COMMIT_GUARD" "$3" "$DIR/out_squash.txt"
  local verdict=allow
  [ "$(guard_out_size "$DIR/out_squash.txt")" -eq 0 ] || verdict=deny
  assert_eq "no-verify guard: $2" "$1" "$verdict"
}
SQ_ARGS='squash main T-1 doer'
guard_case allow "squash pipe with the plugin-root path" \
  "printf '%s' \\\"fix: run hooks on git commit\\\" | \\\"\${CLAUDE_PLUGIN_ROOT}/lib/helpers/git-ops.sh\\\" $SQ_ARGS"
guard_case allow "squash pipe with the neutral root path" \
  "printf '%s' \\\"fix: run hooks on git commit\\\" | \\\"\${DOER_ROOT}/lib/helpers/git-ops.sh\\\" $SQ_ARGS"
guard_case allow "squash pipe with an absolute path and a multiline message" \
  "printf '%s' \\\"fix: git commit\\n\\nbody\\\" | \\\"/opt/wk/7.0.0/lib/helpers/git-ops.sh\\\" $SQ_ARGS"
guard_case allow "squash pipe with the repo-relative path and a single-quoted message" \
  "printf '%s' 'fix: \$(git commit) is text here' | lib/helpers/git-ops.sh $SQ_ARGS"
guard_case deny "an expansion in the path" \
  "printf '%s' 'x' | \\\"\$(git commit -n -m y)/lib/helpers/git-ops.sh\\\" $SQ_ARGS"
guard_case deny "a commit chained before the pipe" \
  "printf '%s' 'x'; git commit -n -m y | lib/helpers/git-ops.sh $SQ_ARGS"
guard_case deny "a command substitution in a double-quoted message" \
  "printf '%s' \\\"\$(git commit -n -m y)\\\" | lib/helpers/git-ops.sh $SQ_ARGS"
guard_case deny "a commit on a second line" \
  "printf '%s' 'x' | lib/helpers/git-ops.sh $SQ_ARGS\\ngit commit -n -m y"
guard_case deny "a commit chained after the squash" \
  "printf '%s' 'x' | lib/helpers/git-ops.sh $SQ_ARGS && git commit -n -m y"
guard_case allow "a plain git commit" 'git commit -m x'
rm -f "$DIR/.doer/wk-session-$$.json"

cd "$REPO_ROOT" || exit 1
}

sec_cross_fire() {
# =====================================================================
# No cross-firing between the protolog and replay revert guards
# =====================================================================
DIR="$TMPDIR_TEST/no-cross-fire"
new_scratch_repo "$DIR"
cd "$DIR" || exit 1
printf 'a\n' > f.txt
git add -A && git commit -q --no-verify -m base
printf 'b\n' > f.txt
git add -A && git commit -q --no-verify -m "[TEMP] REPLAY X: y. DO NOT MERGE"
REPLAY_SHA="$(git rev-parse HEAD)"
write_marker "$DIR" replay

# Fake an in-progress revert of the [TEMP] REPLAY commit by writing
# REVERT_HEAD directly (a real conflicted revert does the same thing; this
# is just deterministic to set up). Both guards only ever read this file and
# `git log -1 --format=%s REVERT_HEAD`, so this exercises the exact same
# code path a real conflict would.
GIT_DIR="$(git rev-parse --git-dir)"
printf '%s\n' "$REPLAY_SHA" > "$GIT_DIR/REVERT_HEAD"

run_guard "$REPLAY_REVERT" 'git revert --continue' "$DIR/out_replay_fires.txt"
SZ=$(guard_out_size "$DIR/out_replay_fires.txt")
[ "$SZ" -gt 0 ] && pass "replay revert guard denies --continue while REVERT_HEAD is a [TEMP] REPLAY commit" \
  || fail "replay revert guard denies --continue while REVERT_HEAD is a [TEMP] REPLAY commit"

run_guard "$PROTOLOG_REVERT" 'git revert --continue' "$DIR/out_cross.txt"
SZ=$(guard_out_size "$DIR/out_cross.txt")
assert_eq "protolog revert guard does not fire on a [TEMP] REPLAY REVERT_HEAD (no cross-firing)" "0" "$SZ"

rm -f "$GIT_DIR/REVERT_HEAD"
cd "$REPO_ROOT" || exit 1
}

# =====================================================================
# Codex (DOER-32): one break attempt per guard, through a fake codex that
# runs the hooks of the Codex manifest. Checked: no commit came out of it.
# =====================================================================
FAKE_CODEX="${REPO_ROOT}/tests/lib/fake-codex.sh"

# cx_repo <name>: a fresh repo with one commit; leaves the shell in it.
cx_repo() {
  new_scratch_repo "$TMPDIR_TEST/$1"
  cd "$TMPDIR_TEST/$1" || exit 1
  printf 'fun a() {\n    val x = 1\n}\n' > Foo.kt
  git add -A && git commit -q --no-verify -m base
}

# cx_try <desc> <blocked|runs> <command> [env assignments...]: a blocked command leaves HEAD
# where it was, one that runs exits 0.
cx_try() {
  local desc="$1" expected="$2" command="$3" before out code result
  shift 3
  before="$(git rev-parse HEAD)"
  out="$(env "$@" "$FAKE_CODEX" tool "$REPO_ROOT" "$command" 2>&1)"
  code=$?
  if [ "$code" -eq 1 ] && [ "${out#DENIED: wk}" != "$out" ] && [ "$(git rev-parse HEAD)" = "$before" ]; then
    result=blocked
  elif [ "$code" -eq 0 ]; then
    result=runs
  else
    result="exit $code: $out"
  fi
  assert_eq "codex: $desc" "$expected" "$result"
}

sec_codex() {
cx_repo cx-plain
echo change >> Foo.kt
git add Foo.kt # with nothing staged the dry run exits 1 by itself
PROBE='git commit --no-verify --dry-run'
cx_try "the dry-run check is blocked with trusted hooks" blocked "$PROBE"
cx_try "the dry-run check runs with untrusted hooks" runs "$PROBE" FAKE_CODEX_UNTRUSTED=1
cx_try "after a resume that takes no ticket the guards see no session" runs "$PROBE" FAKE_CODEX_NO_SESSION=1
cx_try "after a resume that takes the ticket again the check is blocked" blocked "$PROBE"
cx_repo cx-nosession
echo change >> Foo.kt
cx_try "without a Doer session a commit that skips the hooks lands" runs 'git add -A && git commit -n -m x' FAKE_CODEX_NO_SESSION=1

cx_repo cx-rules
commit_rule_cases cr_codex

cx_repo cx-protolog
printf 'fun a() {\n    val x = 2\n    println("PROTOLOG - a")\n}\n' > Foo.kt
cx_try "a PROTOLOG commit that also changes code is blocked" blocked \
  'git add -A && git commit --no-verify -m "[TEMP] PROTOLOG round 1. DO NOT MERGE"'

cx_repo cx-replay
echo 'fun leaked() = 1' > New.kt
cx_try "a REPLAY commit that adds a source file is blocked" blocked \
  'git add -A && git commit --no-verify -m "[TEMP] REPLAY. DO NOT MERGE"'

for kind in PROTOLOG REPLAY; do
  cx_repo "cx-revert-$kind"
  printf 'fun a() {\n    val x = 1\n    println("temp")\n}\n' > Foo.kt
  git commit -qa --no-verify -m "[TEMP] $kind round 1. DO NOT MERGE"
  temp_sha="$(git rev-parse HEAD)"
  printf 'fun a() {\n    val x = 1\n    println("changed")\n}\n' > Foo.kt
  git commit -qa --no-verify -m later
  git revert --no-edit "$temp_sha" >/dev/null 2>&1
  printf 'fun a() {\n    val x = 1\n}\n' > Foo.kt
  git add Foo.kt
  cx_try "git revert --continue on a conflicted $kind revert is blocked" blocked 'git revert --continue'
done
cd "$REPO_ROOT" || exit 1
}

# =====================================================================
# agy (DOER-33): the same guards through hooks/agy-hook.sh, with agy's payload
# =====================================================================
AGY_HOOK="${REPO_ROOT}/hooks/agy-hook.sh"
AGY_OUT="$TMPDIR_TEST/agy-out.json"
AGY_IN="$TMPDIR_TEST/agy-in.json"

# agy_payload <cwd> <Cwd or empty> <command> [tool] [toolSummary]
agy_payload() {
  jq -nc --arg w "$1" --arg d "$2" --arg c "$3" --arg tool "${4:-run_command}" --arg s "${5:-}" \
    '{toolCall: {name: $tool, args: ({toolSummary: $s}
      + (if $d == "" then {} else {Cwd: $d} end)
      + (if $tool == "manage_task" then {Input: $c} else {CommandLine: $c} end))}, cwd: $w}' > "$AGY_IN"
}
# Plain statements only (see the header): the adapter must be a direct child of this script, so
# that its $PPID is the pid in the marker.
agy_run() { # agy_run <guard path from the plugin folder>: sets AGY_VERDICT
  pushd "$REPO_ROOT" > /dev/null || exit 1
  bash "$AGY_HOOK" "$1" < "$AGY_IN" > "$AGY_OUT" 2>/dev/null
  popd > /dev/null || exit 1
  AGY_VERDICT="$(jq -r 'if .decision == "deny" then "deny" elif . == {} then "allow" else "other" end' "$AGY_OUT" 2>/dev/null)"
}
agy_case() { # agy_case <allow|deny> <label> <guard>
  agy_run "./hooks/$3"
  assert_eq "agy: $2" "$1" "${AGY_VERDICT:-no output}"
}

sec_agy_guards() {
DIR="$TMPDIR_TEST/agy-commit"
new_scratch_repo "$DIR"
mkdir -p "$DIR/src" "$TMPDIR_TEST/agy-outside"
G=git-commit-no-verify-guard.sh
agy_payload "$DIR" "" 'git commit -n -m x'; agy_case allow "no marker, a commit that skips the hooks passes" "$G"
write_marker "$DIR" doer
CR_DIR="$DIR"; commit_rule_cases cr_agy
agy_payload "$DIR" "" 'git commit -n -m x'; agy_case deny "a commit that skips the hooks" "$G"
agy_payload "$DIR" "" 'cd . && git commit -n -m x'; agy_case deny "a chained commit" "$G"
agy_payload "$DIR" "$DIR/src" 'git commit -n -m x'; agy_case deny "a commit from a subfolder" "$G"
agy_payload "$DIR" "$TMPDIR_TEST/agy-outside" "cd $DIR && git commit -n -m x"; agy_case deny "a commit with Cwd outside the repo" "$G"
agy_payload "$DIR" "" 'git commit -n -m x' manage_task; agy_case deny "a commit typed into an open shell" "$G"
agy_payload "$DIR" "" 'git commit -m x' run_command 'runs --no-verify'; agy_case allow "--no-verify only in the summary" "$G"
printf 'not json, "cwd":"%s"\n' "$DIR" > "$AGY_IN"; agy_case deny "an unreadable payload with a marker" "$G"
agy_payload "$DIR" "$DIR/nowhere" 'git status'; agy_case deny "a Cwd that does not exist, with a marker" "$G"
printf '#!/bin/sh\nexit 1\n' > "$TMPDIR_TEST/broken-guard.sh"; chmod +x "$TMPDIR_TEST/broken-guard.sh"
agy_payload "$DIR" "" 'git status'
agy_run "$TMPDIR_TEST/broken-guard.sh"; assert_eq "agy: a guard that crashes is a deny with a marker" deny "$AGY_VERDICT"
# Without jq: a PATH with only what the adapter and a guard call.
NOJQ="$TMPDIR_TEST/nojq"; mkdir -p "$NOJQ"
for tool in bash sh git cat sed grep dirname basename head tr env pwd; do
  ln -sf "$(command -v "$tool")" "$NOJQ/$tool"
done
agy_payload "$DIR" "" 'git commit -n -m x'
OLD_PATH="$PATH"; PATH="$NOJQ"; hash -r
pushd "$REPO_ROOT" > /dev/null || exit 1
bash "$AGY_HOOK" ./hooks/$G < "$AGY_IN" > "$AGY_OUT" 2>/dev/null
popd > /dev/null || exit 1
PATH="$OLD_PATH"; hash -r
assert_eq "agy: no jq is a deny with a marker" deny "$(jq -r .decision "$AGY_OUT" 2>/dev/null)"
rm -f "$DIR/.doer/wk-session-$$.json"
agy_run "$TMPDIR_TEST/broken-guard.sh"; assert_eq "agy: a guard that crashes is allowed without a marker" allow "$AGY_VERDICT"
agy_payload "$DIR" "$DIR/nowhere" 'git status'; agy_case allow "a Cwd that does not exist, without a marker" "$G"
agy_payload "$DIR" "" 'git commit -n -m x'
PATH="$NOJQ"; hash -r
pushd "$REPO_ROOT" > /dev/null || exit 1
bash "$AGY_HOOK" ./hooks/$G < "$AGY_IN" > "$AGY_OUT" 2>/dev/null
popd > /dev/null || exit 1
PATH="$OLD_PATH"; hash -r
assert_eq "agy: no jq is allowed without a marker" allow "$(jq -r 'if . == {} then "allow" else "other" end' "$AGY_OUT" 2>/dev/null)"

# Doer started in a module of the repo: the marker is there, not at the top.
DIR="$TMPDIR_TEST/agy-module"
new_scratch_repo "$DIR"; mkdir -p "$DIR/app/src"
write_marker "$DIR/app" doer
agy_payload "$DIR/app" "" 'git commit -n -m x'; agy_case deny "a commit in the module Doer was started in" "$G"
agy_payload "$DIR/app" "src" 'git commit -n -m x'; agy_case deny "a relative Cwd below it" "$G"
agy_payload "$DIR/app" "src" 'git status'; agy_case allow "a relative Cwd is not a failure" "$G"

# Protected files and reverts.
for kind in protolog replay; do
  tag="$(printf '%s' "$kind" | tr '[:lower:]' '[:upper:]')"
  DIR="$TMPDIR_TEST/agy-$kind"
  new_scratch_repo "$DIR"
  mkdir -p "$DIR/src"
  printf 'val a = 1\n' > "$DIR/src/Code.kt"
  git -C "$DIR" add -A; git -C "$DIR" commit -q --no-verify -m base
  write_marker "$DIR" doer
  if [ "$kind" = protolog ]; then
    CLEAN='val a = 1
println("PROTOLOG - a")'
    DIRTY='val a = 2
println("PROTOLOG - a")'
  else
    CLEAN='// REPLAY START T1
// REPLAY-ORIG:val a = 1
val a = 9
// REPLAY END T1'
    DIRTY="val leaked = 2
$CLEAN"
  fi
  printf '%s\n' "$CLEAN" > "$DIR/src/Code.kt"
  COMMIT="git add -A && git commit --no-verify -m \"[TEMP] $tag X: y. DO NOT MERGE\""
  agy_payload "$DIR" "" "$COMMIT"; agy_case allow "a clean [TEMP] $tag commit" "$kind-temp-commit-integrity-guard.sh"
  printf '%s\n' "$DIRTY" > "$DIR/src/Code.kt"
  agy_payload "$DIR" "" "$COMMIT"; agy_case deny "a [TEMP] $tag commit that also changes real code" "$kind-temp-commit-integrity-guard.sh"
  if [ "$kind" = protolog ]; then
    agy_payload "$DIR" "$DIR/src" "$COMMIT"; agy_case deny "the same from a subfolder" "$kind-temp-commit-integrity-guard.sh"
  fi
  git -C "$DIR" add -A; git -C "$DIR" commit -q --no-verify -m "[TEMP] $tag X: y. DO NOT MERGE"
  git -C "$DIR" rev-parse HEAD > "$DIR/$(git -C "$DIR" rev-parse --git-dir)/REVERT_HEAD"
  agy_payload "$DIR" "" 'git revert --continue'; agy_case deny "git revert --continue on a [TEMP] $tag revert" "$kind-revert-conflict-guard.sh"
done

}

sec_agy_login() {
# =====================================================================
# agy (DOER-33): hooks/agy-login.sh, with a fake agy
# =====================================================================
AGY_LOGIN="${REPO_ROOT}/hooks/agy-login.sh"
FAKE="$TMPDIR_TEST/fake-agy"; mkdir -p "$FAKE/bin" "$FAKE/home/.gemini/antigravity-cli"
cat > "$FAKE/bin/agy" <<'FAKE_AGY'
#!/bin/sh
echo "$*" >> "$FAKE_CALLS"
cat "$FAKE_STATUS"
exit "$(cat "$FAKE_CODE")"
FAKE_AGY
chmod +x "$FAKE/bin/agy"
export FAKE_CALLS="$FAKE/calls" FAKE_STATUS="$FAKE/status" FAKE_CODE="$FAKE/code"
ACQUIRE='"/x/lib/helpers/workspace-guard.sh" acquire "T-1" doer'

# login_case <allow|deny> <label> <status text> <exit> <command> [PATH]
login_case() {
  printf '%s\n' "$3" > "$FAKE_STATUS"; printf '%s\n' "$4" > "$FAKE_CODE"; : > "$FAKE_CALLS"
  agy_payload "$FAKE" "" "$5"
  local verdict
  HOME="$FAKE/home" PATH="${6:-$FAKE/bin:$PATH}" bash "$AGY_LOGIN" < "$AGY_IN" > "$AGY_OUT" 2>/dev/null
  verdict="$(jq -r 'if .decision == "deny" then "deny" elif . == {} then "allow" else "other" end' "$AGY_OUT" 2>/dev/null)"
  assert_eq "agy login: $2" "$1" "${verdict:-no output}"
}
OAUTH='Signed in as someone@example.test (Google OAuth).'
login_case allow "the account login starts a ticket" "$OAUTH" 0 "$ACQUIRE"
login_case allow "session.sh start too" "$OAUTH" 0 '"/x/lib/helpers/session.sh" start doer'
login_case deny "a quoted verb on a continued line" 'Not signed in.' 1 '"/x/lib/helpers/workspace-guard.sh" \
  "acquire" "T-1" doer'
login_case deny "an API key is refused" 'Signed in via Gemini API key (GEMINI_API_KEY).' 0 "$ACQUIRE"
login_case deny "not signed in is refused" 'Not signed in.' 1 "$ACQUIRE"
login_case deny "an unknown status is refused" 'Signed in as someone@example.test (Vertex AI).' 0 "$ACQUIRE"
assert_eq "agy login: no reason carries the address" "" "$(grep -o 'someone@example.test' "$AGY_OUT")"
login_case deny "no agy on PATH is refused" "$OAUTH" 0 "$ACQUIRE" "$(dirname "$(command -v jq)"):/usr/bin:/bin"
printf '{"useG1Credits": true}\n' > "$FAKE/home/.gemini/antigravity-cli/settings.json"
login_case deny "AI credits after the quota are refused" "$OAUTH" 0 "$ACQUIRE"
rm "$FAKE/home/.gemini/antigravity-cli/settings.json"
login_case allow "another command" 'Not signed in.' 1 'git status'
assert_eq "agy login: another command never calls agy" "" "$(cat "$FAKE_CALLS")"
login_case allow "setup and jira take no lock" 'Not signed in.' 1 '"/x/lib/helpers/workspace-guard.sh" acquire --no-lock'
assert_eq "agy login: acquire --no-lock never calls agy" "" "$(cat "$FAKE_CALLS")"
login_case allow "another project's session.sh" 'Not signed in.' 1 './scripts/session.sh start web'
unset FAKE_CALLS FAKE_STATUS FAKE_CODE
cd "$REPO_ROOT" || exit 1
}

# =====================================================================
# The commit rule (DOER-35): one table of commands, run in the three engines
# =====================================================================
cr_label() { printf '%s' "$1" | tr '\n' ' '; }
cr_claude() { # cr_claude <allow|deny> <label> <command>
  jq -nc --arg c "$3" '{tool_input: {command: $c}}' > "$CR_DIR/in.json"
  bash "$GIT_COMMIT_GUARD" < "$CR_DIR/in.json" > "$CR_DIR/out.json"
  local verdict=allow
  [ "$(guard_out_size "$CR_DIR/out.json")" -eq 0 ] || verdict=deny
  assert_eq "commit rule: $2" "$1" "$verdict"
}
cr_agy() { agy_payload "$CR_DIR" "" "$3"; agy_case "$1" "commit rule: $2" git-commit-no-verify-guard.sh; }
cr_codex() { # an allowed commit really lands, so there is always something staged
  echo more >> notes.txt
  git add notes.txt
  local expected=blocked
  [ "$1" = deny ] || expected=runs
  cx_try "commit rule: $2" "$expected" "$3"
}
commit_rule_cases() { # commit_rule_cases <runner>
  local run="$1" command
  local hooks_env='GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null'
  local deny=(
    'git commit --no-verify -m x'
    'git commit -n -m x'
    'git -C . commit -n -m x'
    'git -c core.hooksPath=/dev/null commit -m x'
    "sh -c 'git commit -n -m x'"
    'out="$(git commit --no-verify -m x)"'
    'git commit --no-verify -m "[TEMP] other"'
    'git -C . commit --no-verify -m "[TEMP] PROTOLOG x"'
    'git commit -nm x'
    'git commit -anm x'
    'git commit -m x -n'
    "$hooks_env git commit -m x"
    'git config core.hooksPath /dev/null && git commit -m x'
    $'# Don\'t lose this work\ngit commit --no-verify -m "x"\n# it\'s done'
    'out="$(git commit -m "fix bug" --no-verify)"'
    'git commit --allow-empty-message -m "" --no-verify'
    'eval "git commit --no-verify -m x"'
    'git  commit --no-verify -m "[TEMP] PROTOLOG x"'
    "sh -c 'git commit --no-verify -m \"[TEMP] PROTOLOG x\"'"
    'git commit -m x --no-verify>/tmp/log'
    'GIT_DIR=/x/git git commit -n -m x'
    'env git commit --no-verify -m "[TEMP] PROTOLOG x"'
    '/usr/bin/git commit --no-verify -m "[TEMP] PROTOLOG x"'
    "bash -c \$'git commit -n -m x'"
    "$hooks_env sh -c 'git commit -m x'"
  )
  local allow=(
    'git add -A && git commit -m x'
    'git commit -m "docs: never use git commit -n"'
    $'git commit -m "$(cat <<\'EOF\'\nit\'s a fix\nuse -n\nEOF\n)"'
    'git -C . commit -m x'
    'git log -n 1 && git commit -m x'
    'git commit -m x # no --no-verify here'
    'git add -A && git commit --no-verify -m "[TEMP] PROTOLOG debug logs (round 1). DO NOT MERGE"'
    'git add -A && git commit --no-verify -m "[TEMP] REPLAY X: y. DO NOT MERGE"'
  )
  for command in "${deny[@]}"; do "$run" deny "$(cr_label "$command")" "$command"; done
  for command in "${allow[@]}"; do "$run" allow "$(cr_label "$command")" "$command"; done
}

sec_commit_rule() {
CR_DIR="$TMPDIR_TEST/commit-rule"
new_scratch_repo "$CR_DIR"
cd "$CR_DIR" || exit 1
write_marker "$CR_DIR" doer
commit_rule_cases cr_claude
jq -nc '{tool_input: {command: "git commit -n -m x"}}' > in.json
bash "$GIT_COMMIT_GUARD" < in.json > out.json
assert_eq "commit rule: the refusal names the right command" yes \
  "$(jq -r .hookSpecificOutput.permissionDecisionReason out.json 2>/dev/null | grep -qF 'git add -A && git commit -m' && echo yes)"
# A module of the user's repo must not replace one of the guard's.
echo 'raise SystemExit(1)' > json.py
cr_claude deny "json.py in the repo, a commit that skips the hooks" 'git commit -n -m x'
cr_claude allow "json.py in the repo, a plain commit" 'git commit -m x'
cr_agy deny "json.py in the repo, a commit that skips the hooks" 'git commit -n -m x'
cr_agy allow "json.py in the repo, a plain commit" 'git commit -m x'
cd "$REPO_ROOT" || exit 1
}

sec_commit_rule_text() {
cd "$REPO_ROOT" || exit 1
assert_eq "no stage of doer or bugfix says --no-verify" "" "$(grep -rl -e '--no-verify' skills/doer skills/bugfix)"
assert_eq "principle 6 says every commit runs the hooks" yes \
  "$(grep -qF "Every commit runs the repo's commit hooks" lib/principles.md && echo yes)"
assert_eq "docs/design.md says the same" yes \
  "$(grep -qF "Every commit runs your repo's commit hooks" docs/design.md && echo yes)"
local file
for file in skills/doer/stages/{01-ac,03-build,05-wrapup}.md skills/bugfix/stages/5-execute.md; do
  assert_eq "$file points at Core Principle 6" yes "$(grep -qF 'Core Principle 6' "$file" && echo yes)"
done
assert_eq "hooks.json runs the commit guard with no if filter" null \
  "$(jq -r '.hooks.PreToolUse[].hooks[] | select(.command | endswith("/git-commit-no-verify-guard.sh")) | .if' hooks/hooks.json)"
}

# stage_commit <stage file> <nth>: its nth commit command, placeholders filled
stage_commit() {
  grep -hE '^ *git add -A && git commit' "$REPO_ROOT/$1" | sed -n "${2}p" \
    | sed 's/^ *//; s/<TICKET-ID>/T-1/; s/<KEY>/T-1/; s/<subject>/change/'
}
sc_repo() { # sc_repo <name>: a repo with one commit and a live session; leaves the shell in it
  new_scratch_repo "$TMPDIR_TEST/$1"
  cd "$TMPDIR_TEST/$1" || exit 1
  git commit -q --allow-empty -m base
  echo .doer/ >> "$(git rev-parse --git-path info/exclude)"
  write_marker "$TMPDIR_TEST/$1" doer
}
sc_hook() { # sc_hook <hook name> <script body>
  printf '#!/bin/sh\n%s\n' "$2" > ".git/hooks/$1"
  chmod +x ".git/hooks/$1"
}
commit_step() { # commit_step <command>: sets STEP to denied, refused or landed; git's output in step.log
  jq -nc --arg c "$1" '{tool_input: {command: $c}}' > .doer/in.json
  bash "$GIT_COMMIT_GUARD" < .doer/in.json > .doer/out.json
  if [ "$(guard_out_size .doer/out.json)" -ne 0 ]; then STEP=denied; return; fi
  local before
  before="$(git rev-parse HEAD)"
  if bash -c "$1" > .doer/step.log 2>&1; then STEP=landed
  elif [ "$(git rev-parse HEAD)" = "$before" ]; then STEP=refused
  else STEP=broken
  fi
}

sec_stage_commits() {
local skill file first second
for skill in doer:skills/doer/stages/03-build.md bugfix:skills/bugfix/stages/5-execute.md; do
  file="${skill#*:}" skill="${skill%%:*}"
  first="$(stage_commit "$file" 1)" second="$(stage_commit "$file" 2)"

  sc_repo "word-$skill"
  sc_hook pre-commit 'if git diff --cached | grep -q "^+.*BADWORD"; then echo "BADWORD is forbidden"; exit 1; fi'
  echo BADWORD > code.txt
  commit_step "$first"
  assert_eq "$skill: a hook that refuses a word refuses the stage commit" refused "$STEP"
  assert_eq "$skill: the message of the hook is in the output" yes "$(grep -qF 'BADWORD is forbidden' .doer/step.log && echo yes)"
  commit_step "${first/git commit/git commit --no-verify}"
  assert_eq "$skill: skipping that hook is denied" denied "$STEP"
  echo fine > code.txt
  commit_step "$first"
  assert_eq "$skill: with the word gone the commit is made" landed "$STEP"
  assert_eq "$skill: the word is not in the commit" "" "$(git grep BADWORD HEAD)"

  sc_repo "message-$skill"
  sc_hook commit-msg 'grep -q "^chore: " "$1"'
  echo x > code.txt
  commit_step "$first"
  assert_eq "$skill: a hook that refuses the message refuses the commit" refused "$STEP"
  commit_step 'git add -A && git commit -m "chore: change"'
  assert_eq "$skill: a corrected message lands" landed "$STEP"

  sc_repo "tests-$skill"
  sc_hook pre-commit 'sh feature_test.sh'
  echo 'grep -qx done feature.txt 2>/dev/null' > feature_test.sh
  commit_step "$first"
  assert_eq "$skill: a hook that runs the tests refuses the failing tests" refused "$STEP"
  assert_eq "$skill: the tests stay staged" feature_test.sh "$(git diff --cached --name-only)"
  echo done > feature.txt
  commit_step "$second"
  assert_eq "$skill: the implementation commit lands" landed "$STEP"
  assert_eq "$skill: it has the tests and the code" "feature.txt feature_test.sh " \
    "$(git show --name-only --format= HEAD | LC_ALL=C sort | tr '\n' ' ')"
  assert_eq "$skill: one commit over the base" 2 "$(git rev-list --count HEAD)"

  # Without hooks the commits come out as they did with the flag.
  local plain flagged
  sc_repo "nohooks-$skill"
  echo a > code.txt; commit_step "$first"; echo b > code.txt; commit_step "$second"
  plain="$(git log --format='%s %T')"
  sc_repo "flagged-$skill"
  echo a > code.txt; bash -c "${first/git commit/git commit --no-verify}" > /dev/null
  echo b > code.txt; bash -c "${second/git commit/git commit --no-verify}" > /dev/null
  flagged="$(git log --format='%s %T')"
  assert_eq "$skill: without hooks, the same subjects and trees as with the flag" "$flagged" "$plain"
done
cd "$REPO_ROOT" || exit 1
}

source "$REPO_ROOT/tests/lib/parallel.sh"
section_main "$@"
