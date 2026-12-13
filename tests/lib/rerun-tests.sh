# =====================================================================
# DOER-15: rerun runner for private ticket sets (lib/helpers/rerun.py
# check / run / compare)
# =====================================================================
# Sourced from tests/helpers.sh, so it shares pass/fail/assert_eq and the
# counters. No real model, no real sandbox, no real cost.sh: the agent, the
# sandbox wrapper, the cost helper and the usage command are small shell stubs.
RR_PY="${REPO_ROOT}/lib/helpers/rerun.py"
RR_DIR="$TMPDIR_TEST/rr"
RR_OUT=""; RR_RC=0
mkdir -p "$RR_DIR"

[ -f "$RR_PY" ] && pass "rerun.py exists" || fail "rerun.py exists"
python3 -c "import ast; ast.parse(open('${RR_PY}').read())" 2>/dev/null \
  && pass "rerun.py parses" || fail "rerun.py parses"

# --- stubs ---
cat > "$RR_DIR/claude" <<'RR_STUB'
#!/bin/bash
# fake agent: the last argument is the prompt, the cwd is the cell workspace
[ "$1" = "--version" ] && { echo "fake 1.0"; exit 0; }
# the login refresh before each cell: tiny, unsandboxed, no session; counted apart from agent runs
case "$*" in *--no-session-persistence*) echo x >> "$FAKE_LOG/refresh-count.txt"; [ "$FAKE_MODE" = nologin ] && { echo '{"is_error":true}'; exit 1; }; echo '{"is_error":false}'; exit 0;; esac
sid=""; plugin=""; prev=""
for a in "$@"; do
  [ "$prev" = "--session-id" ] && sid="$a"
  [ "$prev" = "--plugin-dir" ] && plugin="$a"
  prev="$a"
done
echo "$*" > "$FAKE_LOG/claude-args.txt"; env > "$FAKE_LOG/claude-env.txt"
echo x >> "$FAKE_LOG/claude-count.txt"
id=$(printf '%s' "${@: -1}" | sed -E 's#^/wk:doer ([A-Z0-9-]+) .*#\1#')
if [ "$FAKE_MODE" = hang ]; then sleep 300 & echo $! > "$FAKE_LOG/grandchild.pid"; wait; fi
stamp=$(grep -m1 '^version:' "$plugin/skills/doer/SKILL.md" | sed 's/^version: //')
[ "$FAKE_MODE" = stampfail ] && stamp="0.0.0"
mkdir -p ".doer/tickets/$id"
printf '{"ticket_id":"%s","status":"complete","skill_version":"%s","stages":{"3":{"status":"complete","iterations":2},"4":{"status":"skipped"},"5":{"status":"complete"}},"code_review":[{"blockers":[{"id":"B-1"}]},{"iteration":2,"blockers":2}]}\n' "$id" "$stamp" > ".doer/tickets/$id/metadata.json"
printf 'agent line\n' >> app.txt
git add -A; git -c user.name=t -c user.email=t@t.t commit -q -m "agent change"
git -c user.name=t -c user.email=t@t.t commit -q --allow-empty -m "Revert agent change"
git update-ref "refs/doer-backup/$id-pre-squash-1" HEAD
enc=$(pwd -P | sed 's/[^A-Za-z0-9]/-/g')
mkdir -p "$CLAUDE_CONFIG_DIR/projects/$enc"
printf '{"cwd":"x","text":"%s"}\n' "${FAKE_LEAK:-nothing}" > "$CLAUDE_CONFIG_DIR/projects/$enc/$sid.jsonl"
echo '{"total_cost_usd":1.25,"is_error":false}'
RR_STUB
cat > "$RR_DIR/sandbox" <<'RR_STUB'
#!/bin/bash
# fake sandbox-exec: sandbox-exec -f <profile> <command...>
[ "$1" = "-f" ] || exit 64
cp "$2" "$FAKE_LOG/last-profile.sb"; echo "$*" >> "$FAKE_LOG/sandbox-calls.txt"
shift 2; exec "$@"
RR_STUB
cat > "$RR_DIR/cost.sh" <<'RR_STUB'
#!/bin/bash
echo "$CLAUDE_CODE_SESSION_ID" > "$FAKE_LOG/cost-session.txt"; cat .doer/tickets/*/metadata.json > "$FAKE_LOG/cost-metadata.json"
echo '{"status":"known","total_usd":2.0}'
RR_STUB
printf '#!/bin/bash\necho "10 20"\n' > "$RR_DIR/usage-ok"
printf '#!/bin/bash\necho "10 61"\n' > "$RR_DIR/usage-high"
printf '#!/bin/bash\necho "nan 20"\n' > "$RR_DIR/usage-nan"
printf '#!/bin/bash\necho "10"\n' > "$RR_DIR/usage-one"
printf '#!/bin/bash\nexit 1\n' > "$RR_DIR/usage-broken"
chmod +x "$RR_DIR"/claude "$RR_DIR"/sandbox "$RR_DIR"/cost.sh "$RR_DIR"/usage-*

rr_commit() { git -C "$1" -c user.name=t -c user.email=t@example.invalid commit -q -m "$2"; }

# --- fixture: a source repo (parent + solution) and a manifest ---
RR_SRC="$RR_DIR/src"; rm -rf "$RR_SRC"; git init -q -b main "$RR_SRC"
printf 'first\n' > "$RR_SRC/app.txt"; git -C "$RR_SRC" add -A; rr_commit "$RR_SRC" "parent"
RR_PARENT=$(git -C "$RR_SRC" rev-parse HEAD)
printf 'first\nsecond\n' > "$RR_SRC/app.txt"; mkdir -p "$RR_SRC/tests"
printf 'echo "hidden-passed: $(wc -l < app.txt | tr -d " ")"\n' > "$RR_SRC/tests/hidden.sh"
git -C "$RR_SRC" add -A; rr_commit "$RR_SRC" "solution"
RR_SOL=$(git -C "$RR_SRC" rev-parse HEAD)
rr_manifest() { # <hidden_count> <private pattern>
  cat > "$RR_DIR/manifest.json" <<RR_EOF
{"model":"opus","effort":"medium","deny_paths":["$RR_SRC"],"allow_write":[],"private_patterns":["$2"],
 "tickets":[{"id":"TST-1","repo":"$RR_SRC","parent":"$RR_PARENT","solution":"$RR_SOL","title":"Add a second line",
   "description":"The app file needs a second line.","acs":"AC1 two lines","setup_command":"true",
   "test_command":"test \$(wc -l < app.txt) -ge 1","hidden_paths":["tests/hidden.sh"],"trusted_paths":[],
   "hidden_command":"sh tests/hidden.sh","hidden_count":$1,"env":{}}]}
RR_EOF
}
rr_manifest 2 "SOLUTION-LEAK-MARKER"

rr() { # run the helper with stubs, tokens and the caller session present
  mkdir -p "$RR_DIR/log" "$RR_DIR/cfg" "$RR_DIR/home/.claude-a" "$RR_DIR/home/.claude-b"
  RR_OUT=$(FAKE_LOG="$RR_DIR/log" FAKE_MODE="${FAKE_MODE:-}" FAKE_LEAK="${FAKE_LEAK:-}" \
    RERUN_SANDBOX_EXEC="$RR_DIR/sandbox" RERUN_COST_SH="$RR_DIR/cost.sh" \
    HOME="$RR_DIR/home" CLAUDE_CONFIG_DIR="$RR_DIR/cfg" FAKE_SECRET_TOKEN=tok ANTHROPIC_API_KEY=key \
    CLAUDE_CODE_SESSION_ID=caller-session GIT_DIR=/nonexistent MI_SESSION_DATA=x \
    python3 "$RR_PY" "$@" 2>&1)
  RR_RC=$?
}
rr_run() { # <results dir> <usage command> [extra args...]
  local res="$1" usage="$2"; shift 2
  rr run --manifest "$RR_DIR/manifest.json" --results "$res" --work-dir "$RR_DIR/work" \
     --claude "$RR_DIR/claude" --usage-command "$RR_DIR/$usage" --timeout 60 $([ -n "${RR_DROP:-}" ] || echo --keep-trees) "$@"
}
RR_RES="$RR_DIR/res1"; rm -rf "$RR_DIR/work" "$RR_RES" "$RR_DIR/log" "$RR_DIR/cfg"

# --- check (the real sandbox preflight is skipped: the stub sandbox enforces nothing) ---
rr check --manifest "$RR_DIR/manifest.json" --work-dir "$RR_DIR/work-check" --no-preflight
assert_eq "check accepts a ticket whose solution prints hidden_count" "0" "$RR_RC"
rr_manifest 5 "SOLUTION-LEAK-MARKER"
rr check --manifest "$RR_DIR/manifest.json" --work-dir "$RR_DIR/work-check" --no-preflight
assert_eq "check rejects a ticket whose solution count differs from hidden_count" "1" "$RR_RC"
rr_manifest 2 "app.txt"
rr check --manifest "$RR_DIR/manifest.json" --work-dir "$RR_DIR/work-check" --no-preflight
assert_eq "check drops a private pattern that legitimately appears in the parent tree" "0" "$RR_RC"
rr_manifest 2 "SOLUTION-LEAK-MARKER"

# --- one baseline cell ---
rr_run "$RR_RES" usage-ok --variant baseline=HEAD
[ "$RR_RC" = "0" ] && pass "run of one cell exits 0" || fail "run of one cell exits 0" "rc=$RR_RC $(printf '%s' "$RR_OUT" | tail -n 8 | tr '\n' '|' | cut -c1-700)"
CELL="$RR_RES/results.json"; KEY='.cells["baseline/TST-1"]'
assert_eq "cell is complete with Stage 4 skipped" "true" "$(jq -r "$KEY.completed" "$CELL" 2>/dev/null)"
assert_eq "green is measured by the script" "true" "$(jq -r "$KEY.green" "$CELL" 2>/dev/null)"
assert_eq "hidden count is parsed from the hidden command" "2" "$(jq -r "$KEY.hidden_passed" "$CELL" 2>/dev/null)"
assert_eq "hidden status is pass at hidden_count" "pass" "$(jq -r "$KEY.hidden_status" "$CELL" 2>/dev/null)"
assert_eq "reverts are counted over the pre-squash backup ref" "1" "$(jq -r "$KEY.reverts" "$CELL" 2>/dev/null)"
assert_eq "blockers count both the list and the integer form" "3" "$(jq -r "$KEY.blockers" "$CELL" 2>/dev/null)"
assert_eq "stage 3 iterations come from the ticket" "2" "$(jq -r "$KEY.stage3_iterations" "$CELL" 2>/dev/null)"
assert_eq "cost comes from cost.sh with its status" "2 known" "$(jq -r "$KEY|\"\(.cost_usd|floor) \(.cost_status)\"" "$CELL" 2>/dev/null)"
assert_eq "cell stores the plugin sha" "$(git -C "$REPO_ROOT" rev-parse HEAD)" "$(jq -r "$KEY.wk_sha" "$CELL" 2>/dev/null)"
assert_eq "spent_usd only grows and covers the cell" "true" "$(jq '.spent_usd >= 2' "$CELL" 2>/dev/null)"
[ "$(jq -r "$KEY.wall_seconds" "$CELL" 2>/dev/null | cut -d. -f1)" -ge 0 ] 2>/dev/null \
  && pass "wall time is recorded" || fail "wall time is recorded"

# --- workspace: no solution, no remote, no history ---
WS="$RR_DIR/work/cells/baseline/TST-1/repo"
assert_eq "workspace is a fresh one-commit repo at the parent" "1" "$(git -C "$WS" rev-list --count main 2>/dev/null)"
assert_eq "workspace has no remote" "0" "$(git -C "$WS" remote 2>/dev/null | wc -l | tr -d ' ')"
git -C "$WS" cat-file -e "$RR_SOL^{commit}" 2>/dev/null \
  && fail "solution commit is unreachable in the workspace" || pass "solution commit is unreachable in the workspace"
[ ! -e "$WS/tests/hidden.sh" ] && pass "hidden test is not in the workspace before scoring" || fail "hidden test is not in the workspace before scoring"

# --- agent command and environment ---
ARGS="$(cat "$RR_DIR/log/claude-args.txt" 2>/dev/null)"; ENVF="$RR_DIR/log/claude-env.txt"
for want in "--permission-mode auto" "--strict-mcp-config" "--disallowedTools AskUserQuestion WebFetch WebSearch" "--session-id" "--max-budget-usd" '"wk@wk":false'; do
  printf '%s' "$ARGS" | grep -qF -- "$want" && pass "agent command has $want" || fail "agent command has $want" "$ARGS"
done
printf '%s' "$ARGS" | grep -q 'dangerously-skip-permissions' && fail "agent command never skips permissions" || pass "agent command never skips permissions"
grep -q 'FAKE_SECRET_TOKEN\|ANTHROPIC_API_KEY\|MI_SESSION_DATA\|CLAUDE_CODE_SESSION_ID\|^GIT_DIR=' "$ENVF" 2>/dev/null \
  && fail "agent env has no token, key, MI or caller-session variable" || pass "agent env has no token, key, MI or caller-session variable"
[ -s "$ENVF" ] || fail "agent env was captured"
grep -q '^CLAUDE_CODE_TMPDIR=.*/tmp$' "$ENVF" && pass "agent temp folder is inside the cell (its Bash tool needs a writable one)" \
  || fail "agent temp folder is inside the cell (its Bash tool needs a writable one)"
grep -q '^WK_GH_BIN=/nonexistent' "$ENVF" && grep -q '^GIT_CONFIG_GLOBAL=/dev/null' "$ENVF" && grep -q '^DISABLE_AUTOUPDATER=1' "$ENVF" \
  && pass "agent env disables gh, global git config and autoupdate" || fail "agent env disables gh, global git config and autoupdate"
grep -q '^WK_LESSONS_DIR=.*/lessons' "$ENVF" && pass "lessons dir points into the plugin copy" || fail "lessons dir points into the plugin copy"

# --- sandbox: every command goes through it, writes denied by default, every config dir covered ---
assert_eq "agent, setup, green and hidden all run in the sandbox" "true" "$([ "$(wc -l < "$RR_DIR/log/sandbox-calls.txt" 2>/dev/null | tr -d ' ')" -ge 4 ] && echo true || echo false)"
PROFILE="$(cat "$RR_DIR/log/last-profile.sb" 2>/dev/null)"
printf '%s' "$PROFILE" | grep -qF '(deny file-write*)' && pass "sandbox denies writes by default" || fail "sandbox denies writes by default"
for d in .claude-a .claude-b; do
  printf '%s' "$PROFILE" | grep -qF "$RR_DIR/home/$d/file-history" && pass "sandbox denies file-history of $d" || fail "sandbox denies file-history of $d"
done
printf '%s' "$PROFILE" | grep -qF "$RR_SRC" && pass "sandbox denies the source checkout" || fail "sandbox denies the source checkout"
[ ! -w "$RR_DIR/work/plugins/baseline-$(git -C "$REPO_ROOT" rev-parse --short=8 HEAD)/skills/doer/SKILL.md" ] \
  && pass "plugin copy is read-only" || fail "plugin copy is read-only"

# --- cost uses the child's session, never the caller's ---
SID="$(sed -E 's/.*--session-id ([^ ]+).*/\1/' <<<"$ARGS")"
assert_eq "cost.sh ran with the child's session id" "$SID" "$(cat "$RR_DIR/log/cost-session.txt" 2>/dev/null)"
assert_eq "cost metadata lists only the child's session" "$SID" "$(jq -r '.cost_sessions[0].id' "$RR_DIR/log/cost-metadata.json" 2>/dev/null)"

# --- no trace left for the nightly dream ---
[ -z "$(ls -A "$RR_DIR/cfg/projects" 2>/dev/null)" ] && pass "cell transcripts are moved out of the account" || fail "cell transcripts are moved out of the account"
[ -d "$RR_RES/transcripts/baseline/TST-1" ] && [ -d "$RR_RES/doer/baseline/TST-1/tickets" ] \
  && pass "transcripts and ticket state are kept in the results folder" || fail "transcripts and ticket state are kept in the results folder"

# --- resume ---
COUNT1=$(wc -l < "$RR_DIR/log/claude-count.txt" | tr -d ' ')
rr_run "$RR_RES" usage-ok --variant baseline=HEAD
assert_eq "resume with the same plugin sha skips the cell" "$COUNT1" "$(wc -l < "$RR_DIR/log/claude-count.txt" | tr -d ' ')"
rr_run "$RR_RES" usage-ok --variant baseline=HEAD~1
assert_eq "resume with another plugin sha runs the cell again" "$((COUNT1 + 1))" "$(wc -l < "$RR_DIR/log/claude-count.txt" | tr -d ' ')"
assert_eq "the replaced cell stays in spent_usd" "true" "$(jq '.spent_usd >= 4' "$CELL" 2>/dev/null)"
rr_run "$RR_RES" usage-ok --variant baseline=HEAD~1 --model sonnet
assert_eq "resume under another model is refused" "true" "$([ "$RR_RC" != 0 ] && printf '%s' "$RR_OUT" | grep -qi identity && echo true || echo false)"
rr_run "$RR_RES" usage-ok --variant baseline=HEAD~1 --model sonnet --accept-identity "test hotfix"
assert_eq "an accepted identity change is recorded in the history" "test hotfix" "$(jq -r '.identity_history[0].reason' "$CELL" 2>/dev/null)"

# --- the workspace of a finished cell is deleted unless --keep-trees ---
rm -rf "$RR_DIR/g-drop" "$RR_DIR/work-drop"
RR_DROP=1 rr run --manifest "$RR_DIR/manifest.json" --results "$RR_DIR/g-drop" --work-dir "$RR_DIR/work-drop" \
  --claude "$RR_DIR/claude" --usage-command "$RR_DIR/usage-ok" --timeout 60 --variant baseline=HEAD
assert_eq "a recorded cell has its workspace deleted by default" "true" "$([ ! -e "$RR_DIR/work-drop/cells/baseline/TST-1" ] && [ -d "$RR_DIR/g-drop/transcripts/baseline/TST-1" ] && echo true || echo false)"

# --- a transcript folder left by an interrupted attempt is kept aside, not a crash ---
rm -rf "$RR_DIR/g-prior" "$RR_DIR/work-prior"; mkdir -p "$RR_DIR/g-prior/transcripts/baseline/TST-1"; echo old > "$RR_DIR/g-prior/transcripts/baseline/TST-1/old.jsonl"
RR_DROP=1 rr run --manifest "$RR_DIR/manifest.json" --results "$RR_DIR/g-prior" --work-dir "$RR_DIR/work-prior" \
  --claude "$RR_DIR/claude" --usage-command "$RR_DIR/usage-ok" --timeout 60 --variant baseline=HEAD
assert_eq "an earlier transcript folder is renamed aside and the run succeeds" "0 true" \
  "$RR_RC $([ -f "$RR_DIR/g-prior/transcripts/baseline/TST-1.prior-1/old.jsonl" ] && echo true || echo false)"

# --- night window and idle Mac: a cell starts only inside the window with 15 idle minutes ---
WIN="--night-window 23:00-07:00 --idle-minutes 15 --poll-seconds 1 --wait-limit-seconds 1"
IDLE_LONG='echo "\"HIDIdleTime\" = 1200000000000"'; IDLE_SHORT='echo "\"HIDIdleTime\" = 300000000000"'
rm -rf "$RR_DIR/g-win"; COUNT_W=$(wc -l < "$RR_DIR/log/claude-count.txt" | tr -d ' ')
RERUN_NOW=12:00 RERUN_IOREG="$IDLE_LONG" rr_run "$RR_DIR/g-win" usage-ok --variant baseline=HEAD $WIN
assert_eq "outside the window no cell starts (exit 3)" "3 $COUNT_W" "$RR_RC $(wc -l < "$RR_DIR/log/claude-count.txt" | tr -d ' ')"
RERUN_NOW=23:30 RERUN_IOREG="$IDLE_SHORT" rr_run "$RR_DIR/g-win" usage-ok --variant baseline=HEAD $WIN
assert_eq "inside the window but with the Mac not idle no cell starts" "3 $COUNT_W" "$RR_RC $(wc -l < "$RR_DIR/log/claude-count.txt" | tr -d ' ')"
RERUN_NOW=02:10 RERUN_IOREG="$IDLE_LONG" rr_run "$RR_DIR/g-win" usage-ok --variant baseline=HEAD $WIN
assert_eq "after midnight, inside the window and idle, the cell runs" "0 $((COUNT_W + 1))" "$RR_RC $(wc -l < "$RR_DIR/log/claude-count.txt" | tr -d ' ')"

# --- guards: exit 3, nothing launched ---
for u in usage-high usage-nan usage-one usage-broken; do
  rm -rf "$RR_DIR/g-$u" "$RR_DIR/log/claude-count.txt"
  rr_run "$RR_DIR/g-$u" "$u" --variant baseline=HEAD
  assert_eq "$u stops before any launch with exit 3" "3 0" "$RR_RC $(cat "$RR_DIR/log/claude-count.txt" 2>/dev/null | wc -l | tr -d ' ')"
  [ -f "$RR_DIR/g-$u/results.json" ] && pass "$u leaves partial results" || fail "$u leaves partial results"
done
rm -rf "$RR_DIR/g-budget" "$RR_DIR/log/claude-count.txt"
rr_run "$RR_DIR/g-budget" usage-ok --variant baseline=HEAD --budget-usd 5
assert_eq "a projection over the budget stops with exit 3 and launches nothing" "3 0" "$RR_RC $(cat "$RR_DIR/log/claude-count.txt" 2>/dev/null | wc -l | tr -d ' ')"

# --- plugin not loaded, calibration, hang, contamination ---
rm -rf "$RR_DIR/g-stamp"; FAKE_MODE=stampfail rr_run "$RR_DIR/g-stamp" usage-ok --variant baseline=HEAD
assert_eq "a stamp mismatch is a tool error, the calibration fails with exit 4" "4" "$RR_RC"
assert_eq "stamp mismatch cell says the plugin was not loaded" "true" "$(jq -r '.cells["baseline/TST-1"].error | test("plugin not loaded")' "$RR_DIR/g-stamp/results.json" 2>/dev/null)"
rm -rf "$RR_DIR/g-login"; COUNT_BEFORE=$(wc -l < "$RR_DIR/log/claude-count.txt" | tr -d ' '); FAKE_MODE=nologin rr_run "$RR_DIR/g-login" usage-ok --variant baseline=HEAD
assert_eq "a login that cannot be refreshed stops with exit 4 before any agent runs" "4 $COUNT_BEFORE" "$RR_RC $(wc -l < "$RR_DIR/log/claude-count.txt" | tr -d ' ')"
[ -s "$RR_DIR/log/refresh-count.txt" ] && pass "the login is refreshed outside the sandbox before a cell" || fail "the login is refreshed outside the sandbox before a cell"
rm -rf "$RR_DIR/g-hang"; FAKE_MODE=hang rr_run "$RR_DIR/g-hang" usage-ok --variant baseline=HEAD --timeout 2
GRANDCHILD=$(cat "$RR_DIR/log/grandchild.pid" 2>/dev/null)
[ -n "$GRANDCHILD" ] && ! kill -0 "$GRANDCHILD" 2>/dev/null && pass "timeout kills the whole process group" || fail "timeout kills the whole process group"
rm -rf "$RR_DIR/g-leak"; FAKE_LEAK="read SOLUTION-LEAK-MARKER here" rr_run "$RR_DIR/g-leak" usage-ok --variant baseline=HEAD
assert_eq "a private pattern in a transcript marks the cell contaminated" "true" "$(jq -r '.cells["baseline/TST-1"].contaminated' "$RR_DIR/g-leak/results.json" 2>/dev/null)"

# --- compare ---
rr_cell() { # <variant> <ticket> <green> <hidden> <cost> <iterations> [kind]
  jq -n --arg k "$1/$2" --argjson g "$3" --argjson h "$4" --argjson c "$5" --argjson i "$6" --arg kind "${7:-}" \
    '{($k): {completed:$g, green:$g, hidden_passed:$h, cost_usd:$c, cost_status:"known", stage3_iterations:$i, reverts:0, contaminated:false, error:(if $kind=="" then null else "agent timeout" end), error_kind:(if $kind=="" then null else $kind end)}}'
}
rr_results() { # <results file> <file with one cell object per entry>
  jq -s '{cells: add, spent_usd: 0, additions: ["final-check","visible-budget","problem-report"], confirmed_problems: false}' "$2" > "$1"
}
rr_set() { local v="$1" g="$2" h="$3" c="$4" i="$5" out=(); for t in T1 T2 T3 T4; do out+=("$(rr_cell "$v" "$t" "$g" "$h" "$c" "$i")"); done; printf '%s\n' "${out[@]}"; }
rr_decide() { # <results> <variant> -> decision word
  rr compare --results "$1"; jq -r --arg v "$2" '.[$v].decision' <<<"$RR_OUT" 2>/dev/null
}
RR_C1="$RR_DIR/cmp1.json"
{ for spec in "baseline true 3 10 4" "baseline-2 true 3 10.5 4" "cheaper true 3 6 4" "pricey true 3 14 4"; do set -- $spec; rr_set "$@"; done; } > "$RR_DIR/cells1.txt"
rr_results "$RR_C1" "$RR_DIR/cells1.txt"
assert_eq "a removal that is cheaper beyond the noise band is kept" "keep" "$(rr_decide "$RR_C1" cheaper)"
assert_eq "a removal that costs more is dropped" "drop" "$(rr_decide "$RR_C1" pricey)"
{ for spec in "baseline true 3 10 4" "baseline-2 true 3 10.5 4"; do set -- $spec; rr_set "$@"; done
  for t in T1 T2 T3; do rr_cell "greendrop" "$t" true 3 6 4; done; rr_cell "greendrop" T4 false 0 6 4; } > "$RR_DIR/cells2.txt"
rr_results "$RR_DIR/cmp2.json" "$RR_DIR/cells2.txt"
assert_eq "any green drop drops the removal even when cheaper" "drop" "$(rr_decide "$RR_DIR/cmp2.json" greendrop)"
{ for spec in "baseline true 3 10 4"; do set -- $spec; rr_set "$@"; done; rr_set cheaper true 3 6 4; } > "$RR_DIR/cells3.txt"
rr_results "$RR_DIR/cmp3.json" "$RR_DIR/cells3.txt"
assert_eq "without baseline-2 nothing is decided" "not decided" "$(rr_decide "$RR_DIR/cmp3.json" cheaper)"
{ for spec in "baseline true 3 10 4" "baseline-2 true 3 10.5 4"; do set -- $spec; rr_set "$@"; done
  for t in T1 T2 T3; do rr_cell "partial" "$t" true 3 6 4; done; } > "$RR_DIR/cells4.txt"
rr_results "$RR_DIR/cmp4.json" "$RR_DIR/cells4.txt"
assert_eq "a variant with an unfinished ticket is not decided" "not decided" "$(rr_decide "$RR_DIR/cmp4.json" partial)"
{ for spec in "baseline true 3 10 4" "baseline-2 true 3 10.5 4"; do set -- $spec; rr_set "$@"; done
  for t in T1 T2 T3 T4; do rr_cell "final-check" "$t" true 3 10.2 4; done; } > "$RR_DIR/cells5.txt"
rr_results "$RR_DIR/cmp5.json" "$RR_DIR/cells5.txt"
assert_eq "an addition with no gain is dropped" "drop" "$(rr_decide "$RR_DIR/cmp5.json" final-check)"
{ for spec in "baseline true 3 10 4" "baseline-2 true 3 10.5 4"; do set -- $spec; rr_set "$@"; done
  for t in T1 T2 T3 T4; do rr_cell "problem-report" "$t" true 3 10.5 4; done; } > "$RR_DIR/cells6.txt"
rr_results "$RR_DIR/cmp6.json" "$RR_DIR/cells6.txt"
jq '.confirmed_problems = true' "$RR_DIR/cmp6.json" > "$RR_DIR/cmp6b.json"
assert_eq "a confirmed problem report at 5 percent extra cost or less is kept" "keep" "$(rr_decide "$RR_DIR/cmp6b.json" problem-report)"
assert_eq "the same report without a confirmed problem is dropped" "drop" "$(rr_decide "$RR_DIR/cmp6.json" problem-report)"
{ for spec in "baseline true 3 10 4" "baseline-2 true 3 10.5 4" "cheaper true 3 6 4"; do set -- $spec; rr_set "$@"; done; } > "$RR_DIR/cells7.txt"
rr_results "$RR_DIR/cmp7.json" "$RR_DIR/cells7.txt"
jq '.cells["cheaper/T1"].contaminated = true' "$RR_DIR/cmp7.json" > "$RR_DIR/cmp7b.json"
assert_eq "a contaminated variant cell is not decided" "not decided" "$(rr_decide "$RR_DIR/cmp7b.json" cheaper)"
printf '%s' "$PROFILE" | grep -qF '(allow file-read-data file-write* ' && ! printf '%s' "$PROFILE" | grep -qF '(allow file-read* file-write*' \
  && pass "sandbox re-allows the cell with file-read-data only (file-read* breaks getcwd)" || fail "sandbox re-allows the cell with file-read-data only (file-read* breaks getcwd)"
printf '%s' "$PROFILE" | grep -qF '.s\.PGSQL' && pass "sandbox lets embedded PostgreSQL create its socket lock" || fail "sandbox lets embedded PostgreSQL create its socket lock"
printf '%s' "$PROFILE" | grep -qF "$RR_DIR/work/plugins" && pass "sandbox lets the agent read the plugin copies" || fail "sandbox lets the agent read the plugin copies"
# the noise band is per ticket: baselines that differ in opposite directions must not cancel into a tiny band
{ rr_set baseline true 3 10 4
  rr_cell baseline-2 T1 true 3 11 4; rr_cell baseline-2 T2 true 3 9 4; rr_cell baseline-2 T3 true 3 11 4; rr_cell baseline-2 T4 true 3 9 4
  rr_set cancel true 3 9 4; } > "$RR_DIR/cells8.txt"
rr_results "$RR_DIR/cmp8.json" "$RR_DIR/cells8.txt"
assert_eq "a saving that is inside the per-ticket noise is dropped, not kept" "drop" "$(rr_decide "$RR_DIR/cmp8.json" cancel)"
chmod -R u+w "$RR_DIR" 2>/dev/null  # the plugin copies are read-only by design; let the harness clean up
