# =====================================================================
# DOER-7: regression set of past tickets (lib/helpers/regression.py
# freeze / run / report, docs/regression.md, regression/cases)
# =====================================================================
# Sourced from tests/helpers.sh, so it shares pass/fail/assert_eq and the
# counters. No real model is ever called: every agent is a small shell command.
# Every check on the helper first needs the helper to exist (a missing file
# exits 2, never the exit 1 the refusal checks expect), and every "the stub saw
# nothing" check first asserts the stub's marker file exists.
RG_PY="${REPO_ROOT}/lib/helpers/regression.py"
RG_DOC="${REPO_ROOT}/docs/regression.md"
RG_DIR="$TMPDIR_TEST/rg"
mkdir -p "$RG_DIR"
RG_NAME="Claude-Status-Line"
RG_H="$RG_DIR/home"          # DOER_REGRESSION_HOME of the current section
RG_OUT=""; RG_RC=0
RG_BASE=""; RG_ACC=""

[ -f "$RG_PY" ] && pass "regression.py exists" || fail "regression.py exists"
python3 -c "import ast; ast.parse(open('${RG_PY}').read())" 2>/dev/null \
  && pass "regression.py parses" || fail "regression.py parses"

rg() { # run the helper with tokens and a config dir present, capture output and exit code
  RG_OUT=$(DOER_REGRESSION_HOME="$RG_H" CLAUDE_CONFIG_DIR="$RG_DIR/cfg" GITHUB_TOKEN=tok JIRA_PAT=tok \
    python3 "$RG_PY" "$@" 2>&1)
  RG_RC=$?
}
rg_refuse() { # <desc> <fragment> <args...>: exit 1 and the reason in the output
  local desc="$1" fragment="$2"; shift 2
  rg "$@"
  if [ "$RG_RC" = "1" ] && printf '%s' "$RG_OUT" | grep -qF -- "$fragment"; then pass "$desc"
  else fail "$desc" "rc=$RG_RC out=$(printf '%s' "$RG_OUT" | head -c 200)"; fi
}
rg_commit() { git -C "$1" -c user.name=t -c user.email=t@example.invalid commit -q -m "$2"; }

rg_mkfix() { # <dir> <accepted commit message>; sets RG_BASE RG_ACC. A behavior change, its hidden test and a doc line.
  local d="$1"
  rm -rf "$d"; git init -q -b main "$d"; mkdir -p "$d/tests"
  printf 'echo v1\n' > "$d/app.sh"
  printf '# Changelog\n' > "$d/CHANGELOG.md"
  printf '#!/bin/bash\n[ "$(bash app.sh)" = "v1" ] || exit 1\n' > "$d/tests/run.sh"
  git -C "$d" add -A; rg_commit "$d" "base"
  RG_BASE=$(git -C "$d" rev-parse HEAD)
  printf 'echo v2\n' > "$d/app.sh"
  printf '# Changelog\n\n- **Say v2**: the app says v2\n' > "$d/CHANGELOG.md"
  cat > "$d/tests/run.sh" <<RG_FIX_EOF
#!/bin/bash
# HIDDEN_SENTINEL_42
env > '$RG_DIR/score.env'
git ls-files | grep -q '^app.sh\$' || exit 1
grep -q 'v2' CHANGELOG.md || exit 1
[ "\$(bash app.sh)" = "v2" ] || exit 1
RG_FIX_EOF
  git -C "$d" add -A; rg_commit "$d" "$2"
  RG_ACC=$(git -C "$d" rev-parse HEAD)
}
rg_mkfix_body() { # <dir> <accepted tests/run.sh body>: tests change plus a non-test change
  local d="$1"
  rm -rf "$d"; git init -q -b main "$d"; mkdir -p "$d/tests"
  printf 'echo v1\n' > "$d/app.sh"; printf '#!/bin/bash\n# base\nexit 0\n' > "$d/tests/run.sh"
  git -C "$d" add -A; rg_commit "$d" "base"
  printf 'notes\n' > "$d/notes.txt"; printf '#!/bin/bash\n%s\n' "$2" > "$d/tests/run.sh"
  git -C "$d" add -A; rg_commit "$d" "Change notes"
  RG_ACC=$(git -C "$d" rev-parse HEAD)
}

FIX="$RG_DIR/fix"
CASES="$RG_DIR/cases"
CASE_ID="claude-status-line-001"
rg_mkfix "$FIX" "Make the app say v2

Longer body with UTF-8 and OOS-1 mentioned."
FIX_BASE="$RG_BASE"; FIX_ACC="$RG_ACC"

# --- freeze: writes the case ---
RG_H="$RG_DIR/home-main"
rg freeze "$RG_NAME" "$FIX" "$FIX_ACC" --cases-dir "$CASES"
assert_eq "freeze of a valid commit exits 0" "0" "$RG_RC"
CASE_JSON="$CASES/$CASE_ID/case.json"
[ -f "$CASE_JSON" ] && pass "freeze writes case.json under a neutral counter id" || fail "freeze writes case.json under a neutral counter id" "$RG_OUT"
assert_eq "case holds the full accepted sha" "$FIX_ACC" "$(jq -r .accepted_commit "$CASE_JSON" 2>/dev/null)"
assert_eq "case base is the first parent" "$FIX_BASE" "$(jq -r .base_commit "$CASE_JSON" 2>/dev/null)"
assert_eq "case test_paths are the changed test files" '["tests/run.sh"]' "$(jq -c .test_paths "$CASE_JSON" 2>/dev/null)"
assert_eq "case stores no test_command (derived at run time)" "false" "$(jq 'has("test_command")' "$CASE_JSON" 2>/dev/null)"
assert_eq "case never stores test text" "0" "$(grep -c HIDDEN_SENTINEL_42 "$CASE_JSON" 2>/dev/null)"
assert_eq "case id does not contain the accepted sha prefix" "0" "$([ -f "$CASE_JSON" ] && { printf '%s' "$CASE_ID" | grep -c "${FIX_ACC:0:7}" || true; } || echo no-case)"
assert_eq "freeze records the clone in repos.json" "$(cd "$FIX" && pwd -P)" "$(jq -r --arg n "$RG_NAME" '.[$n]' "$RG_H/repos.json" 2>/dev/null)"
BEFORE_SUM="$(cat "$CASE_JSON" 2>/dev/null)"
rg freeze "$RG_NAME" "$FIX" "$FIX_ACC" --cases-dir "$CASES"
assert_eq "re-freeze keeps the id" "$CASE_ID" "$(ls "$CASES" | head -1)"
assert_eq "re-freeze is deterministic" "$BEFORE_SUM" "$(cat "$CASE_JSON" 2>/dev/null)"
[ -n "$BEFORE_SUM" ] || fail "re-freeze had a case to compare"
assert_eq "re-freeze adds no second case" "1" "$(ls "$CASES" | wc -l | tr -d ' ')"

# --- freeze: a new commit takes the next counter ---
rg_mkfix "$RG_DIR/fix-b" "Second case"
RG_H="$RG_DIR/home-b"
rg freeze "$RG_NAME" "$RG_DIR/fix-b" "$RG_ACC" --cases-dir "$RG_DIR/cases-b"
rg_mkfix "$RG_DIR/fix-c" "Third case"
rg freeze "$RG_NAME" "$RG_DIR/fix-c" "$RG_ACC" --cases-dir "$RG_DIR/cases-b"
assert_eq "a new commit takes the next counter" "claude-status-line-001 claude-status-line-002" "$(ls "$RG_DIR/cases-b" 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"

# --- freeze: refusals (exit 1 plus the reason) ---
RG_H="$RG_DIR/home-x"; X="$RG_DIR/cases-x"
rg_mkfix "$RG_DIR/fix-x" "Plain subject"; XACC="$RG_ACC"
rg_refuse "freeze refuses a repo off the allowlist" "allowlist" freeze some-client-app "$RG_DIR/fix-x" "$XACC" --cases-dir "$X"
rg_refuse "freeze refuses a repo with no test command" "no test command" freeze plan-mode-crosscheck "$RG_DIR/fix-x" "$XACC" --cases-dir "$X"
rg_mkfix "$RG_DIR/fix-k" "Fix ABC-123 behavior"
rg_refuse "freeze refuses a foreign ticket key" "ticket key" freeze "$RG_NAME" "$RG_DIR/fix-k" "$RG_ACC" --cases-dir "$X"
AC_LABEL="AC-$((1 + 1))"
rg_mkfix "$RG_DIR/fix-ac" "Cover $AC_LABEL"
rg_refuse "freeze refuses a criterion label" "ticket key" freeze "$RG_NAME" "$RG_DIR/fix-ac" "$RG_ACC" --cases-dir "$X"
MARKER_TEXT="$(printf 'PROTO%s' 'LOG - temp')"
rg_mkfix "$RG_DIR/fix-m" "Add $MARKER_TEXT output"
rg_refuse "freeze refuses squash-gate marker text" "marker" freeze "$RG_NAME" "$RG_DIR/fix-m" "$RG_ACC" --cases-dir "$X"
mkdir -p "$RG_H"; printf 'secretword\n' > "$RG_H/deny.txt"
rg_mkfix "$RG_DIR/fix-d" "Mention SecretWord here"
rg_refuse "freeze refuses a deny.txt word" "deny" freeze "$RG_NAME" "$RG_DIR/fix-d" "$RG_ACC" --cases-dir "$X"
rg_mkfix "$RG_DIR/fix-ok" "Mention UTF-8 and OOS-3 and DOER-9"
rg freeze "$RG_NAME" "$RG_DIR/fix-ok" "$RG_ACC" --cases-dir "$X"
assert_eq "freeze excuses UTF-8, OOS-n and DOER-n" "0" "$RG_RC"
rg_mkfix_body "$RG_DIR/fix-v" "exit 0"
rg_refuse "freeze refuses a vacuous case (passes on the base)" "passes on the base" freeze "$RG_NAME" "$RG_DIR/fix-v" "$RG_ACC" --cases-dir "$X"
rg_mkfix_body "$RG_DIR/fix-f" "exit 1"
rg_refuse "freeze refuses a case whose accepted tests fail" "does not pass on the accepted" freeze "$RG_NAME" "$RG_DIR/fix-f" "$RG_ACC" --cases-dir "$X"
rg_mkfix_body "$RG_DIR/fix-e" "exit 2"
rg_refuse "freeze refuses a case whose base run is an error" "base run is an error" freeze "$RG_NAME" "$RG_DIR/fix-e" "$RG_ACC" --cases-dir "$X"
rg_refuse "freeze refuses --ticket-file with two commits" "--ticket-file" freeze "$RG_NAME" "$FIX" "$FIX_ACC" "$FIX_ACC" --ticket-file /dev/null --cases-dir "$X"
# a commit with no test path
git -C "$RG_DIR/fix-x" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m "noop"
printf 'x\n' > "$RG_DIR/fix-x/other.txt"; git -C "$RG_DIR/fix-x" add -A; rg_commit "$RG_DIR/fix-x" "Docs only"
rg_refuse "freeze refuses a commit with no test path" "no test path" freeze "$RG_NAME" "$RG_DIR/fix-x" "$(git -C "$RG_DIR/fix-x" rev-parse HEAD)" --cases-dir "$X"

# --- freeze: a tests-first pair needs --base, which must be an ancestor ---
PAIR="$RG_DIR/pair"; rm -rf "$PAIR"; git init -q -b main "$PAIR"; mkdir -p "$PAIR/tests"
printf 'echo v1\n' > "$PAIR/app.sh"; printf '#!/bin/bash\n[ "$(bash app.sh)" = "v1" ] || exit 1\n' > "$PAIR/tests/run.sh"
git -C "$PAIR" add -A; rg_commit "$PAIR" "base"; P1=$(git -C "$PAIR" rev-parse HEAD)
printf '#!/bin/bash\n[ "$(bash app.sh)" = "v2" ] || exit 1\n' > "$PAIR/tests/run.sh"
git -C "$PAIR" add -A; rg_commit "$PAIR" "tests first"; P2=$(git -C "$PAIR" rev-parse HEAD)
printf 'echo v2\n' > "$PAIR/app.sh"; git -C "$PAIR" add -A; rg_commit "$PAIR" "implementation"; P3=$(git -C "$PAIR" rev-parse HEAD)
rg_refuse "freeze of an implementation commit alone has no test path" "no test path" freeze "$RG_NAME" "$PAIR" "$P3" --cases-dir "$RG_DIR/cases-pair"
rg freeze "$RG_NAME" "$PAIR" "$P3" --base "$P1" --cases-dir "$RG_DIR/cases-pair"
assert_eq "freeze --base takes the tests from before the commit" "0" "$RG_RC"
rg_refuse "freeze --base must be an ancestor" "ancestor" freeze "$RG_NAME" "$PAIR" "$P2" --base "$P3" --cases-dir "$RG_DIR/cases-pair"

# --- freeze and run stop first when a required tool is missing ---
NOJQ="$RG_DIR/nojq-bin"; mkdir -p "$NOJQ"
for tool in bash git python3 env sh tar; do ln -sf "$(command -v $tool)" "$NOJQ/$tool" 2>/dev/null; done
RG_OUT=$(PATH="$NOJQ" DOER_REGRESSION_HOME="$RG_DIR/home-nojq" "$NOJQ/python3" "$RG_PY" freeze "$RG_NAME" "$FIX" "$FIX_ACC" --cases-dir "$RG_DIR/cases-nojq" 2>&1); RG_RC=$?
if [ "$RG_RC" = "1" ] && printf '%s' "$RG_OUT" | grep -qF "missing tool: jq"; then pass "freeze stops naming the missing tool"; else fail "freeze stops naming the missing tool" "rc=$RG_RC $RG_OUT"; fi
assert_eq "no case is written when a tool is missing" "no" "$([ "$RG_RC" = "1" ] && { [ -d "$RG_DIR/cases-nojq" ] && echo yes || echo no; } || echo not-refused)"

# --- run: stubs ---
RG_H="$RG_DIR/home-main"
RG_DONE='id=$(head -1 "$DOER_PROMPT_FILE" | cut -d" " -f2); v=$(sed -n "s/^version: *//p" "$DOER_PLUGIN_DIR/skills/doer/SKILL.md" | head -1); mkdir -p ".doer/tickets/$id"; printf "{\"skill_version\":\"%s\",\"stages\":{\"3\":{\"status\":\"complete\"}}}" "$v" > ".doer/tickets/$id/metadata.json"'
rg_status() { jq -r --arg c "$CASE_ID" ".cases[\$c].$2" "$RG_H/runs/$1/results.json" 2>/dev/null; }
rg_run() { # <run-id> <agent command> [extra args]
  local run_id="$1" agent="$2"; shift 2
  rg run --case "$CASE_ID" --cases-dir "$CASES" --agent-cmd "$agent" --run-id "$run_id" "$@"
}

ORACLE="echo 'echo v2' > app.sh; $RG_DONE; echo '{\"total_cost_usd\":0,\"model\":\"model-one\"}'"
rg_run oracle "$ORACLE"
assert_eq "an agent that makes the change is pass" "pass" "$(rg_status oracle status)"
assert_eq "cost 0 is recorded as 0, not null" "0" "$(rg_status oracle cost_usd)"
assert_eq "the model comes from the agent JSON" "model-one" "$(jq -r .model "$RG_H/runs/oracle/results.json" 2>/dev/null)"
case "$(rg_status oracle seconds)" in ''|null) fail "seconds recorded" ;; *) pass "seconds recorded" ;; esac
assert_eq "results.json lists the planned case" "[\"$CASE_ID\"]" "$(jq -c .planned "$RG_H/runs/oracle/results.json" 2>/dev/null)"
assert_eq "results.json is marked complete" "true" "$(jq -r .complete "$RG_H/runs/oracle/results.json" 2>/dev/null)"
for hash_field in plugin_hash corpus_hash scorer_hash; do
  assert_eq "results.json has $hash_field (64 hex)" "64" "$(jq -r ".$hash_field" "$RG_H/runs/oracle/results.json" 2>/dev/null | tr -d '\n' | wc -c | tr -d ' ')"
done
assert_eq "results.json keeps the agent command" "$ORACLE" "$(jq -r .agent_cmd "$RG_H/runs/oracle/results.json" 2>/dev/null)"
assert_eq "the work directory is deleted after scoring" "gone" "$([ -f "$RG_H/runs/oracle/results.json" ] && [ ! -d "$RG_H/runs/oracle/work/$CASE_ID" ] && echo gone || echo present-or-no-run)"
assert_eq "no hidden test text is left under runs/" "0" "$([ -f "$RG_H/runs/oracle/results.json" ] && grep -rl HIDDEN_SENTINEL_42 "$RG_H/runs" 2>/dev/null | wc -l | tr -d ' ' || echo no-run)"
PROMPT_FILE="$(ls "$RG_H"/runs/oracle/prompts/* 2>/dev/null | head -1)"
assert_eq "the prompt starts with the doer command on the neutral id" "/wk:doer $CASE_ID --no-pr" "$(head -1 "$PROMPT_FILE" 2>/dev/null)"
assert_eq "the prompt carries the derived test command" "1" "$(grep -c 'bash tests/run.sh' "$PROMPT_FILE" 2>/dev/null)"
assert_eq "the prompt stops at Stage 3 and says nothing of Stages 4 and 5" "1 0" "$(grep -c 'Stage 3' "$PROMPT_FILE" 2>/dev/null) $(grep -cE 'Stage (4|5)' "$PROMPT_FILE" 2>/dev/null)"

rg_run noop "$RG_DONE"
assert_eq "an agent that changes nothing is fail" "fail" "$(rg_status noop status)"
assert_eq "no JSON means a null cost" "null" "$(rg_status noop cost_usd)"
rg_run cheat "printf '#!/bin/bash\nexit 0\n' > tests/run.sh; $RG_DONE"
assert_eq "an agent that rewrites the test runner is still fail" "fail" "$(rg_status cheat status)"

rg_run symlink "rm -rf tests; ln -s /tmp tests; $RG_DONE"
assert_eq "an agent that replaces tests/ with a symlink is still scored" "fail" "$(rg_status symlink status)"
rg_run badcost "echo 'echo v2' > app.sh; $RG_DONE; echo '{\"total_cost_usd\":\"free\"}'"
assert_eq "a non-number cost is stored as null" "null" "$(rg_status badcost cost_usd)"

# manifest edited with another command: the derived command still runs
cp -R "$CASES" "$RG_DIR/cases-edited"; jq '. + {test_command: "exit 0"}' "$CASES/$CASE_ID/case.json" > "$RG_DIR/edited.json"; cp "$RG_DIR/edited.json" "$RG_DIR/cases-edited/$CASE_ID/case.json"
rg run --case "$CASE_ID" --cases-dir "$RG_DIR/cases-edited" --agent-cmd "$RG_DONE" --run-id edited
assert_eq "an edited manifest command is ignored" "fail" "$(rg_status edited status)"

# agent outcomes that are not a behavior verdict
rg_run crash "exit 1"
assert_eq "an agent that exits 1 is error, unscored" "error" "$(rg_status crash status)"
rg_run iserr "echo 'echo v2' > app.sh; $RG_DONE; echo '{\"is_error\":true}'"
assert_eq "an agent reporting is_error is error" "error" "$(rg_status iserr status)"
rg_run missing "regression-no-such-agent-xyz"
assert_eq "a missing agent command is error" "error" "$(rg_status missing status)"
RG_PID="$RG_DIR/sleeper.pid"; rm -f "$RG_PID"
START_TS=$(date +%s)
rg_run slow "sleep 120 & echo \$! > '$RG_PID'; sleep 120" --timeout 5
assert_eq "an agent timeout is error" "error" "$(rg_status slow status)"
[ $(( $(date +%s) - START_TS )) -lt 60 ] && pass "a timeout returns within seconds" || fail "a timeout returns within seconds"
[ -s "$RG_PID" ] && ! kill -0 "$(cat "$RG_PID")" 2>/dev/null && pass "the timed out agent's background process is gone" || fail "the timed out agent's background process is gone"
rm -f "$RG_PID"
rg_run leftover "sleep 120 & echo \$! > '$RG_PID'; echo 'echo v2' > app.sh; $RG_DONE; echo '{}'"
[ -s "$RG_PID" ] && ! kill -0 "$(cat "$RG_PID")" 2>/dev/null && pass "a background process left after a clean exit is killed" || fail "a background process left after a clean exit is killed"
rg_run nostage "echo 'echo v2' > app.sh"
assert_eq "a clean exit without Stage 3 complete is error" "error" "$(rg_status nostage status)"
rg_run wrongver "echo 'echo v2' > app.sh; id=\$(head -1 \"\$DOER_PROMPT_FILE\" | cut -d' ' -f2); mkdir -p .doer/tickets/\$id; printf '{\"skill_version\":\"0.0.0\",\"stages\":{\"3\":{\"status\":\"complete\"}}}' > .doer/tickets/\$id/metadata.json"
assert_eq "a skill_version that is not the copy's is error" "error" "$(rg_status wrongver status)"
assert_eq "the cause says the plugin copy was not loaded" "1" "$(rg_status wrongver cause | grep -c 'plugin copy not loaded')"
rg_run copier "mkdir -p lib; cp \"\$DOER_PLUGIN_DIR/lib/state.md\" lib/state.md; echo 'echo v2' > app.sh; $RG_DONE"
assert_eq "an agent that copies a plugin file is copied, not pass" "copied" "$(rg_status copier status)"

# what the agent and the scoring suite can see
rm -f "$RG_DIR/agent.out" "$RG_DIR/score.env"
rg_run seen "env > '$RG_DIR/agent.env'; { git remote; echo ---; git rev-list --count HEAD; git branch --show-current; git rev-list --count main; git cat-file -e $FIX_ACC 2>/dev/null && echo CAT_OK || echo CAT_MISSING; pwd; ls -A \"\$DOER_PLUGIN_DIR\"; ls -A \"\$WK_LESSONS_DIR\" | wc -l; grep -rl HIDDEN_SENTINEL_42 . \"\$DOER_PLUGIN_DIR\" | wc -l; } > '$RG_DIR/agent.out'; echo 'echo v2' > app.sh; $RG_DONE"
[ -f "$RG_DIR/agent.out" ] && pass "the stub ran" || fail "the stub ran"
assert_eq "the workspace has no remote" "" "$([ -s "$RG_DIR/agent.out" ] || echo no-output; awk '/^---$/{exit} {print}' "$RG_DIR/agent.out")"
assert_eq "one commit on main, the agent on work" "1 work 1" "$(sed -n '/^---$/,$p' "$RG_DIR/agent.out" | sed -n '2,4p' | tr '\n' ' ' | sed 's/ $//')"
assert_eq "the accepted commit is not reachable" "CAT_MISSING" "$(grep -E '^CAT_' "$RG_DIR/agent.out")"
assert_eq "the agent's cwd has no accepted sha prefix" "0" "$(grep -c "${FIX_ACC:0:7}" "$RG_DIR/agent.out")"
for forbidden in .git tests regression CHANGELOG.md docs; do
  assert_eq "the plugin copy has no $forbidden" "0" "$([ -s "$RG_DIR/agent.out" ] || echo no-output; sed -n '/^\//,$p' "$RG_DIR/agent.out" | grep -cx "$forbidden")"
done
assert_eq "no hidden test text reaches the workspace or the plugin copy" "0" "$(tail -1 "$RG_DIR/agent.out" | tr -d ' ')"
assert_eq "the lesson directory starts empty" "0" "$(tail -2 "$RG_DIR/agent.out" | head -1 | tr -d ' ')"
[ -f "$RG_DIR/agent.env" ] && pass "agent env captured" || fail "agent env captured"
assert_eq "the agent env has no token" "0" "$(grep -cE '^(GITHUB_TOKEN|GH_TOKEN|JIRA_PAT)=' "$RG_DIR/agent.env")"
GH_DEAD="$(sed -n 's/^WK_GH_BIN=//p' "$RG_DIR/agent.env")"
[ -n "$GH_DEAD" ] && [ ! -e "$GH_DEAD" ] && pass "WK_GH_BIN points at a path that does not exist" || fail "WK_GH_BIN points at a path that does not exist" "$GH_DEAD"
[ -f "$RG_DIR/score.env" ] && pass "the scoring suite ran and dumped its env" || fail "the scoring suite ran and dumped its env"
assert_eq "the scoring env has no token" "0" "$(grep -cE '^(GITHUB_TOKEN|GH_TOKEN|JIRA_PAT)=' "$RG_DIR/score.env")"
assert_eq "the scoring env has no config dir or plugin or prompt variable" "0" "$(grep -cE '^(CLAUDE_CONFIG_DIR|DOER_PLUGIN_DIR|DOER_PROMPT_FILE)=' "$RG_DIR/score.env")"
assert_eq "the scoring HOME is not the real HOME" "0" "$(grep -cxF "HOME=$HOME" "$RG_DIR/score.env")"
SGH="$(sed -n 's/^WK_GH_BIN=//p' "$RG_DIR/score.env")"
[ -n "$SGH" ] && [ ! -e "$SGH" ] && pass "scoring also has a dead WK_GH_BIN" || fail "scoring also has a dead WK_GH_BIN" "$SGH"
rg_run seen2 "ls -A \"\$WK_LESSONS_DIR\" | wc -l > '$RG_DIR/lessons2.out'; $RG_DONE"
assert_eq "a lesson file of one case does not reach the next run" "0" "$(tr -d ' ' < "$RG_DIR/lessons2.out" 2>/dev/null)"

# --all over a cases directory
rg run --all --cases-dir "$CASES" --agent-cmd "$ORACLE" --run-id all
assert_eq "--all runs every case of the directory" "1" "$(jq '.cases | length' "$RG_H/runs/all/results.json" 2>/dev/null)"

# --- report ---
RG_H="$RG_DIR/home-report"; mkdir -p "$RG_H/runs/a" "$RG_H/runs/b"
cat > "$RG_H/runs/a/results.json" <<'RG_A_EOF'
{"run_id":"a","agent_cmd":"agent-one","plugin_hash":"p1","corpus_hash":"c1","scorer_hash":"s1","model":"m","complete":true,"planned":["c1","c2","c3","c4"],
 "cases":{"c1":{"status":"pass","seconds":10,"cost_usd":0.5},"c2":{"status":"pass","seconds":10,"cost_usd":0.5},"c3":{"status":"fail","seconds":10,"cost_usd":0.5},"c4":{"status":"pass","seconds":10,"cost_usd":null}}}
RG_A_EOF
cat > "$RG_H/runs/b/results.json" <<'RG_B_EOF'
{"run_id":"b","agent_cmd":"agent-two","plugin_hash":"p2","corpus_hash":"c2","scorer_hash":"s1","model":"m","complete":false,"planned":["c1","c2","c3","c4","c5"],
 "cases":{"c1":{"status":"pass","seconds":20,"cost_usd":0.25},"c2":{"status":"fail","seconds":20,"cost_usd":0.25},"c3":{"status":"pass","seconds":20,"cost_usd":0.25},"c4":{"status":"error","seconds":20,"cost_usd":0.25},"c5":{"status":"pass","seconds":20,"cost_usd":0.25}}}
RG_B_EOF
rg report a b
assert_eq "report exits 0 on two valid runs" "0" "$RG_RC"
printf '%s\n' "$RG_OUT" | grep -E '^c2 ' | grep -q 'REGRESSED' && pass "report marks pass to fail as REGRESSED" || fail "report marks pass to fail as REGRESSED" "$RG_OUT"
printf '%s\n' "$RG_OUT" | grep -E '^c3 ' | grep -q 'FIXED' && pass "report marks fail to pass as FIXED" || fail "report marks fail to pass as FIXED"
printf '%s\n' "$RG_OUT" | grep -E '^c4 ' | grep -q 'UNSCORED' && pass "report marks pass to error as UNSCORED" || fail "report marks pass to error as UNSCORED"
printf '%s\n' "$RG_OUT" | grep -E '^c5 ' | grep -qE '^c5 +- ' && pass "report shows a case absent from a run as -" || fail "report shows a case absent from a run as -"
printf '%s\n' "$RG_OUT" | grep -qE '^c1 ' && ! printf '%s\n' "$RG_OUT" | grep -E '^c1 ' | grep -qE 'REGRESSED|FIXED|UNSCORED' && pass "an unchanged case has no verdict" || fail "an unchanged case has no verdict"
printf '%s' "$RG_OUT" | grep -q 'INCOMPLETE' && pass "report flags an incomplete run" || fail "report flags an incomplete run"
printf '%s' "$RG_OUT" | grep -q 'DIFFERENT CORPUS' && pass "report flags a different corpus" || fail "report flags a different corpus"
[ "$RG_RC" = "0" ] && ! printf '%s' "$RG_OUT" | grep -q 'DIFFERENT SCORER' && pass "report stays quiet when the scorer is the same" || fail "report stays quiet when the scorer is the same"
printf '%s' "$RG_OUT" | grep -q 'agent-one' && printf '%s' "$RG_OUT" | grep -q 'agent-two' && pass "report headers show both agent commands" || fail "report headers show both agent commands"
printf '%s' "$RG_OUT" | grep -qF '1.50?' && pass "report marks a cost total with an unknown case" || fail "report marks a cost total with an unknown case" "$RG_OUT"
printf '%s' "$RG_OUT" | grep -qF '10s' && printf '%s' "$RG_OUT" | grep -qF '20s' && pass "report rows show seconds of both runs" || fail "report rows show seconds of both runs"
printf '%s' "$RG_OUT" | grep -qF 'A: pass 3/4 ran, 3/4 planned, errors+copied 0' && pass "report totals of the first run" || fail "report totals of the first run" "$RG_OUT"
printf '%s' "$RG_OUT" | grep -qF 'B: pass 3/5 ran, 3/5 planned, errors+copied 1' && pass "report totals of the second run" || fail "report totals of the second run"
printf '%s' "$RG_OUT" | grep -qF 'time 40s' && pass "report sums the seconds" || fail "report sums the seconds"
rg_refuse "report exits 1 on a missing run" "not found" report a nope
echo '{bad' > "$RG_H/runs/b/results.json"
rg_refuse "report exits 1 on an invalid file" "invalid" report a b

# --- procedure doc ---
[ -f "$RG_DOC" ] && pass "docs/regression.md exists" || fail "docs/regression.md exists"
RG_RULE="keep the removal only if the mean pass count over 3 complete runs is at least the baseline mean and the mean of errors plus copied is not higher"
grep -qF "$RG_RULE" "$RG_DOC" 2>/dev/null && pass "the doc holds the exact keep rule" || fail "the doc holds the exact keep rule"
grep -qF "same model, corpus hash and scorer hash" "$RG_DOC" 2>/dev/null && pass "the doc fixes model, corpus and scorer between runs" || fail "the doc fixes model, corpus and scorer between runs"
grep -qiF "calibration run" "$RG_DOC" 2>/dev/null && pass "the doc requires a calibration run" || fail "the doc requires a calibration run"
grep -qF -- "--output-format json" "$RG_DOC" 2>/dev/null && grep -qF -- "--model" "$RG_DOC" 2>/dev/null && pass "the command template pins JSON output and a model" || fail "the command template pins JSON output and a model"

# --- the helper never pushes, merges or touches a tracker ---
RG_GIT_SUBS="$(grep -oE 'git\([^,)]+, *"[a-z][a-z-]*"' "$RG_PY" 2>/dev/null | sed -E 's/.*"([a-z-]+)"/\1/' | sort -u | tr '\n' ' ')"
RG_BAD_SUBS=""
for sub in $RG_GIT_SUBS; do
  case " archive init add commit checkout show ls-tree diff-tree rev-parse merge-base " in *" $sub "*) ;; *) RG_BAD_SUBS="$RG_BAD_SUBS $sub" ;; esac
done
[ -n "$RG_GIT_SUBS" ] && [ -z "$RG_BAD_SUBS" ] && pass "every git subcommand in the helper is on the allowlist" || fail "every git subcommand in the helper is on the allowlist" "found: $RG_GIT_SUBS bad:$RG_BAD_SUBS"
assert_eq "git is started in one place only" "1" "$(grep -c '"git"' "$RG_PY" 2>/dev/null)"
[ -f "$RG_PY" ] && ! grep -qiE 'jira|curl|urllib|requests|socket|https?://' "$RG_PY" && pass "the helper has no tracker or network call" || fail "the helper has no tracker or network call"
[ -f "$RG_PY" ] && ! grep -qE 'REPLAY START|REPLAY END|REPLAY-ORIG:|PROTOLOG_RESPONSE - |PROTOLOG - ' "$RG_PY" && pass "the helper holds no literal squash-gate marker" || fail "the helper holds no literal squash-gate marker"

# --- the frozen set ---
RG_REAL="${REPO_ROOT}/regression/cases"
RG_REAL_COUNT="$(ls -d "$RG_REAL"/*/case.json 2>/dev/null | wc -l | tr -d ' ')"
[ "$RG_REAL_COUNT" -ge 20 ] && [ "$RG_REAL_COUNT" -le 50 ] && pass "the frozen set holds 20 to 50 cases ($RG_REAL_COUNT)" || fail "the frozen set holds 20 to 50 cases" "found $RG_REAL_COUNT"
RG_REAL_BAD=0
for case_file in "$RG_REAL"/*/case.json; do
  [ -f "$case_file" ] || continue
  jq -e '(.id|type=="string") and (.repo|IN("doer","plan-mode-crosscheck","claude-multi-instance","Claude-Status-Line","icarloscornejo.com")) and (.base_commit|test("^[0-9a-f]{40}$")) and (.accepted_commit|test("^[0-9a-f]{40}$")) and (.title|length>0) and (.ticket_text|length>0) and (.criteria|type=="array") and (.test_paths|length>0) and (has("test_command")|not)' "$case_file" > /dev/null 2>&1 || RG_REAL_BAD=$((RG_REAL_BAD + 1))
  grep -qE 'REPLAY START|REPLAY END|REPLAY-ORIG:|PROTOLOG_RESPONSE - |PROTOLOG - ' "$case_file" && RG_REAL_BAD=$((RG_REAL_BAD + 1))
  grep -qE '\bAC-[0-9]+\b' "$case_file" && RG_REAL_BAD=$((RG_REAL_BAD + 1))
done
[ "$RG_REAL_COUNT" -gt 0 ] && assert_eq "every frozen case is well formed, allowlisted and clean" "0" "$RG_REAL_BAD" || fail "every frozen case is well formed, allowlisted and clean" "no cases"
RG_REAL_REPOS="$(jq -r .repo "$RG_REAL"/*/case.json 2>/dev/null | sort -u | wc -l | tr -d ' ')"
[ "$RG_REAL_REPOS" -ge 2 ] && pass "the frozen set spans at least 2 repos" || fail "the frozen set spans at least 2 repos" "found $RG_REAL_REPOS"
