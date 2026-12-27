# =====================================================================
# DOER-20: Stage 4 calls the device tester, with shadow mode
# (stage-checks.sh options keys, device-tester.sh run | combine | shadow)
# =====================================================================
# Sourced from tests/helpers.sh. The tester is tests/lib/fake-tester.sh and the analyzer is
# a JSON file, so no device and no model is involved.
DT_SH="${REPO_ROOT}/lib/helpers/device-tester.sh"
DT_ROOT="$TMPDIR_TEST/device-tester"
DT_ACS='["AC-1: GIVEN a WHEN b THEN c","AC-2: GIVEN d WHEN e THEN f"]'
mkdir -p "$DT_ROOT"
export WK_PREFERENCES_FILE="$DT_ROOT/no-prefs.json"

# dt_new <name>: a project dir with ticket DT-1 (2 in-scope ACs, a build command), cd into it.
dt_new() {
  DT_DIR="$DT_ROOT/$1"
  rm -rf "$DT_DIR"; mkdir -p "$DT_DIR/.doer/tickets/DT-1" "$DT_DIR/fake"
  cd "$DT_DIR" || exit 1
  jq -n --argjson acs "$DT_ACS" '{ticket_id:"DT-1", status:"in_progress", current_stage:3, no_pr:true,
    created_at:"2026-12-01T00:00:00Z", runtime_build_command:"make run", ac:{in_scope:$acs},
    stages:{"3":{status:"complete"},"4":{name:"verify",status:"pending"}}}' > .doer/tickets/DT-1/metadata.json
  export FAKE_TESTER_DIR="$DT_DIR/fake" FAKE_TESTER_MODE=ok
  printf '%s\n' '{"verdicts":{"AC-1":"PASS","AC-2":"FAIL"},"evidence":{"AC-1":"PROTOLOG - ok","AC-2":"PROTOLOG - bad token=abc123"},"logs":"PROTOLOG - ok","recommendation":"RETURN_TO_BUILD","cost_usd":0.4}' > fake/response.json
  printf '%s\n' "device_tester: $REPO_ROOT/tests/lib/fake-tester.sh" > .doer/tickets/DT-1/run-rules.md
}
dt_state() { jq -c "$1" "$DT_DIR/.doer/tickets/DT-1/metadata.json"; }
dt_opts() { "$STAGE_CHECKS_SH" options DT-1 2>/dev/null; }
# dt_tester <json>: a tester result as `run` prints it; dt_analyzer likewise for the log analyzer.
dt_write() { printf '%s\n' "$2" > "$DT_DIR/$1.json"; }

# --- AC-1: options ---
dt_new options-none
: > .doer/tickets/DT-1/run-rules.md
assert_eq "device_tester options: unset means no tester, no shadow, not unattended" "null|false|false" "$(dt_opts | jq -r '"\(.device_tester)|\(.device_tester_shadow)|\(.unattended)"')"
printf '%s\n' 'device_tester: bash /x/tester.sh' 'device_tester_app_config: /x/app.json' 'device_tester_shadow: true' 'unattended: true' > .doer/tickets/DT-1/run-rules.md
assert_eq "device_tester options: run-rules give command, app config, shadow, unattended" '{"command":"bash /x/tester.sh","app_config":"/x/app.json"}|true|true' "$(dt_opts | jq -r '"\(.device_tester | tojson)|\(.device_tester_shadow)|\(.unattended)"')"
: > .doer/tickets/DT-1/run-rules.md
printf '%s' '{"device_tester":"cfg-tester","device_tester_shadow":true}' > .doer/config.json
assert_eq "device_tester options: config.json is read" "cfg-tester|null|true" "$(dt_opts | jq -r '"\(.device_tester.command)|\(.device_tester.app_config)|\(.device_tester_shadow)"')"
printf '%s\n' 'device_tester: rules-tester' > .doer/tickets/DT-1/run-rules.md
assert_eq "device_tester options: run-rules beat the config" "rules-tester" "$(dt_opts | jq -r '.device_tester.command')"
rm .doer/config.json; : > .doer/tickets/DT-1/run-rules.md
printf '%s' '{"device_tester":"pref-tester","device_tester_app_config":"/p/app.json","unattended":true}' > "$WK_PREFERENCES_FILE"
assert_eq "device_tester options: the global preferences are read last" "pref-tester|/p/app.json|true" "$(dt_opts | jq -r '"\(.device_tester.command)|\(.device_tester.app_config)|\(.unattended)"')"
rm -f "$WK_PREFERENCES_FILE"

# --- AC-2: run passes the request ---
dt_new run-request
printf '%s\n' "device_tester_app_config: /x/app.json" >> .doer/tickets/DT-1/run-rules.md
"$DT_SH" run DT-1 > run.json; DT_RC=$?
assert_eq "run: ok result carries the tester verdicts and status" "0|ok|RETURN_TO_BUILD|0.4" "$DT_RC|$(jq -r '"\(.status)|\(.recommendation)|\(.cost_usd)"' run.json)"
assert_eq "run: the request holds the ACs, build command, marker and artifacts folder" '["AC-1: GIVEN a WHEN b THEN c","AC-2: GIVEN d WHEN e THEN f"]|make run|PROTOLOG - |./.doer/tickets/DT-1/artifacts' "$(jq -r '"\(.acs | tojson)|\(.runtime_build_command)|\(.marker)|\(.artifacts_dir)"' fake/request.json)"
assert_eq "run: the app config goes as an argument" "--app-config /x/app.json" "$(cat fake/args.txt)"
assert_eq "run: persisted evidence is redacted, in the result and in the artifacts folder" "0|0" "$(jq -r '.evidence["AC-2"]' run.json | grep -c abc123 | tr -d ' ')|$(grep -rc abc123 .doer/tickets/DT-1/artifacts | awk -F: '{s+=$2} END {print s}')"
dt_new run-no-build-command
jq 'del(.runtime_build_command)' .doer/tickets/DT-1/metadata.json > m.tmp && mv m.tmp .doer/tickets/DT-1/metadata.json
"$DT_SH" run DT-1 > run.json
assert_eq "run: a missing build command is a failed result, the tester never starts" "failed|no" "$(jq -r '.status' run.json)|$([ -f fake/request.json ] && echo yes || echo no)"

# --- AC-6: run never fails the caller, so cleanup always follows ---
for mode in exit2 crash garbage hang; do
  dt_new "run-$mode"
  export FAKE_TESTER_MODE="$mode"
  if [ "$mode" = hang ]; then export DEVICE_TESTER_TIMEOUT=1; else unset DEVICE_TESTER_TIMEOUT; fi
  "$DT_SH" run DT-1 > run.json; DT_RC=$?
  want=failed; [ "$mode" != exit2 ] || want=unavailable
  assert_eq "run: tester $mode exits 0 with status $want and a reason" "0|$want|true" "$DT_RC|$(jq -r '.status' run.json)|$(jq -r '(.reason | length) > 0' run.json)"
done
unset DEVICE_TESTER_TIMEOUT
dt_new run-no-tester
: > .doer/tickets/DT-1/run-rules.md
"$DT_SH" run DT-1 > /dev/null 2>&1
assert_eq "run: without device_tester it is a usage error (exit 2)" "2" "$?"

# --- AC-3 and AC-4: combine ---
dt_ok='"status":"ok","reason":null'
dt_combine() { # dt_combine <tester verdicts+evidence JSON fragment> <analyzer JSON> [args...]
  local fragment="$1" analyzer="$2"; shift 2
  dt_write tester "{$dt_ok,$fragment}"; dt_write analyzer "$analyzer"
  DT_OUT="$("$DT_SH" combine DT-1 tester.json analyzer.json "$@" 2>/dev/null)"; DT_RC=$?
}
dt_new combine
T_PASS='"verdicts":{"AC-1":"PASS","AC-2":"PASS"},"evidence":{"AC-1":"PROTOLOG - t1","AC-2":"PROTOLOG - t2"}'
A_PASS='{"ac_verdicts":{"AC-1":"PASS","AC-2":"PASS"},"evidence":{"AC-1":"PROTOLOG - a1","AC-2":"PROTOLOG - a2"},"anomalies":["odd"],"recommendation":"APPROVE","rationale":"fine"}'
dt_combine "$T_PASS" "$A_PASS"
assert_eq "combine: both PASS is PASS, APPROVE, no question" "0|PASS PASS|APPROVE|null" "$DT_RC|$(printf '%s' "$DT_OUT" | jq -r '"\(.ac_verdicts["AC-1"]) \(.ac_verdicts["AC-2"])|\(.recommendation)|\(.question)"')"
assert_eq "combine: evidence is the tester evidence plus the analyzer lines" "PROTOLOG - t1
PROTOLOG - a1" "$(printf '%s' "$DT_OUT" | jq -r '.evidence["AC-1"]')"
assert_eq "combine: the analyzer anomalies and rationale pass through" "odd|fine" "$(printf '%s' "$DT_OUT" | jq -r '"\(.anomalies[0])|\(.rationale)"')"
dt_combine '"verdicts":{"AC-1":"PASS","AC-2":"FAIL"},"evidence":{"AC-1":"PROTOLOG - t1","AC-2":"PROTOLOG - t2 password=hunter2"}' "$A_PASS"
assert_eq "combine: FAIL from the tester wins and returns to build" "FAIL|RETURN_TO_BUILD" "$(printf '%s' "$DT_OUT" | jq -r '"\(.ac_verdicts["AC-2"])|\(.recommendation)"')"
assert_eq "combine: stored evidence is redacted" "0" "$(printf '%s' "$DT_OUT" | grep -c hunter2 | tr -d ' ')"
dt_combine "$T_PASS" '{"ac_verdicts":{"AC-1":"PASS","AC-2":"FAIL"},"evidence":{"AC-1":"a1","AC-2":"a2"},"recommendation":"RETURN_TO_BUILD","rationale":"r"}'
assert_eq "combine: FAIL from the analyzer wins and keeps both pieces of evidence" "FAIL|RETURN_TO_BUILD|PROTOLOG - t2
a2" "$(printf '%s' "$DT_OUT" | jq -r '"\(.ac_verdicts["AC-2"])|\(.recommendation)|\(.evidence["AC-2"])"')"
dt_combine '"verdicts":{"AC-1":"PASS","AC-2":"NOT_EXERCISED"},"evidence":{"AC-1":"t1"}' "$A_PASS"
assert_eq "combine: PASS against NOT_EXERCISED is a disagreement, NEED_MORE_DATA, no question in round 1" "NOT_EXERCISED|NEED_MORE_DATA|[\"AC-2\"]|null" "$(printf '%s' "$DT_OUT" | jq -r '"\(.ac_verdicts["AC-2"])|\(.recommendation)|\(.disagreements | tojson)|\(.question)"')"
dt_combine '"verdicts":{"AC-1":"PASS"},"evidence":{"AC-1":"t1"}' "$A_PASS"
assert_eq "combine: an AC the tester left out counts as NOT_EXERCISED for it" "NOT_EXERCISED|NEED_MORE_DATA" "$(printf '%s' "$DT_OUT" | jq -r '"\(.ac_verdicts["AC-2"])|\(.recommendation)"')"
dt_combine '"verdicts":{"AC-1":"PASS","AC-2":"PASS"},"evidence":{"AC-1":"t1","AC-2":"  "}' "$A_PASS"
assert_eq "combine: a tester PASS without evidence is no PASS" "NOT_EXERCISED|NEED_MORE_DATA" "$(printf '%s' "$DT_OUT" | jq -r '"\(.ac_verdicts["AC-2"])|\(.recommendation)"')"
dt_combine '"verdicts":{"AC-1":"PASS","AC-2":"NOT_EXERCISED"},"evidence":{"AC-1":"t1"}' "$A_PASS" --round 2
assert_eq "combine: a disagreement in round 2 is a stop with a question" "true" "$(printf '%s' "$DT_OUT" | jq -r '(.question | type) == "string" and (.question | contains("AC-2"))')"
NE_ANALYZER='{"ac_verdicts":{"AC-1":"PASS","AC-2":"NOT_EXERCISED"},"evidence":{"AC-1":"a1"},"recommendation":"APPROVE","rationale":"r"}'
dt_combine '"verdicts":{"AC-1":"PASS","AC-2":"NOT_EXERCISED"},"evidence":{"AC-1":"t1"}' "$NE_ANALYZER"
assert_eq "combine: attended, a shared NOT_EXERCISED asks nothing (the existing gate handles it)" "NOT_EXERCISED|null" "$(printf '%s' "$DT_OUT" | jq -r '"\(.ac_verdicts["AC-2"])|\(.question)"')"
printf '%s\n' 'unattended: true' >> .doer/tickets/DT-1/run-rules.md
dt_combine '"verdicts":{"AC-1":"PASS","AC-2":"NOT_EXERCISED"},"evidence":{"AC-1":"t1"}' "$NE_ANALYZER"
assert_eq "combine: unattended, a shared NOT_EXERCISED is a question, never accepted" "true" "$(printf '%s' "$DT_OUT" | jq -r '(.question | type) == "string" and (.question | contains("AC-2"))')"
dt_write tester '{"status":"failed","reason":"x"}'
"$DT_SH" combine DT-1 tester.json analyzer.json > /dev/null 2>&1
assert_eq "combine: a tester result that is not ok is exit 2" "2" "$?"

# --- AC-5: shadow ---
dt_new shadow
"$DT_SH" run DT-1 > tester.json
"$DT_SH" shadow DT-1 tester.json > /dev/null; DT_RC=$?
assert_eq "shadow: writes verdicts, evidence, recommendation, time and cost under stages.4.shadow" "0|ok|FAIL|RETURN_TO_BUILD|0.4" "$DT_RC|$(dt_state '.stages["4"].shadow | "\(.status)|\(.ac_verdicts["AC-2"])|\(.recommendation)|\(.cost_usd)"' | tr -d '"')"
assert_eq "shadow: the evidence stored is redacted" "0" "$(dt_state '.stages["4"].shadow.evidence' | grep -c abc123 | tr -d ' ')"
assert_eq "shadow: the stage stays pending and current_stage is untouched" '"pending"|3' "$(dt_state '.stages["4"].status')|$(dt_state '.current_stage')"
"$METADATA_SH" skip-stage4 DT-1 --by config > /dev/null
assert_eq "shadow: survives the config skip and the skipped stage still passes its required fields" "skipped|FAIL|0" "$(dt_state '.stages["4"] | "\(.status)|\(.shadow.ac_verdicts["AC-2"])"' | tr -d '"')|$("$METADATA_SH" read DT-1 | "$METADATA_SH" check-required 4 skipped - >/dev/null 2>&1; echo $?)"
dt_new shadow-exit2
export FAKE_TESTER_MODE=exit2
"$DT_SH" run DT-1 > tester.json
"$DT_SH" shadow DT-1 tester.json > /dev/null; DT_RC=$?
assert_eq "shadow: a tester that exits 2 records the reason and blocks nothing" "0|unavailable|no device attached|null" "$DT_RC|$(dt_state '.stages["4"].shadow | "\(.status)|\(.reason)|\(.recommendation)"' | tr -d '"')"
export FAKE_TESTER_MODE=ok

# --- review fixes: redaction forms, a stricter analyzer, an empty tester result ---
dt_new review-fixes
dt_combine '"verdicts":{"AC-1":"PASS","AC-2":"PASS"},"evidence":{"AC-1":"Authorization: Bearer zz9top {\"token\":\"s3cr3t\"}","AC-2":"password = hunter2"}' "$A_PASS"
assert_eq "combine: bearer tokens, JSON-style keys and spaced assignments are redacted" "0" "$(printf '%s' "$DT_OUT" | grep -c -e zz9top -e s3cr3t -e hunter2 | tr -d ' ')"
dt_combine "$T_PASS" '{"ac_verdicts":{"AC-1":"PASS","AC-2":"PASS"},"evidence":{"AC-1":"a1","AC-2":"a2"},"recommendation":"RETURN_TO_BUILD","rationale":"r"}'
assert_eq "combine: an analyzer that returns to build is never softened to APPROVE" "RETURN_TO_BUILD" "$(printf '%s' "$DT_OUT" | jq -r '.recommendation')"
: > empty.json
"$DT_SH" run DT-1 > /dev/null # a run that died leaves its request behind
"$DT_SH" shadow DT-1 empty.json > /dev/null; DT_RC=$?
assert_eq "shadow: an empty tester result is recorded as failed, not blocked" "0|failed|no tester result" "$DT_RC|$(dt_state '.stages["4"].shadow | "\(.status)|\(.reason)"' | tr -d '"')"

# --- AC-7: one sample ticket, end to end with the fake tester and a fake analyzer ---
dt_new integration
printf '%s\n' 'unattended: true' 'device_tester_shadow: true' >> .doer/tickets/DT-1/run-rules.md
printf '%s\n' '{"verdicts":{"AC-1":"PASS","AC-2":"PASS"},"evidence":{"AC-1":"PROTOLOG - t1","AC-2":"PROTOLOG - t2"},"logs":"PROTOLOG - t1","recommendation":"APPROVE","cost_usd":0.2}' > fake/response.json
"$DT_SH" run DT-1 > tester.json
dt_write analyzer "$A_PASS"
"$DT_SH" combine DT-1 tester.json analyzer.json > combined.json
jq -n --slurpfile c combined.json '{rationale:$c[0].rationale}' > payload.json
"$METADATA_SH" write DT-1 '.stages["4"] += {status:"complete", completed_at:"2026-12-02T00:00:00Z", ac_verdicts:$c[0].ac_verdicts, evidence:$c[0].evidence, anomalies:$c[0].anomalies, recommendation:$c[0].recommendation, rationale:$c[0].rationale}' --slurpfile c combined.json --require 4:complete > /dev/null 2>&1
assert_eq "integration: the combined result completes Stage 4 through the required-fields check" "0|complete|APPROVE" "$?|$(dt_state '.stages["4"] | "\(.status)|\(.recommendation)"' | tr -d '"')"

# =====================================================================
# DOER-21: bugfix Stage 6 calls the device tester, with shadow mode
# (device-tester.sh verify: fails before, passes after, FAIL, unclear, shadow)
# =====================================================================
# dv_new <name>: a git repo with a base commit and a fix commit and bug ticket DV-1 with its signals;
# the fake tester answers per phase from response-before.json and response-after.json.
dv_answer() { # dv_answer <phase> <verdict> <evidence>
  jq -n --arg v "$2" --arg e "$3" '{verdicts:{"AC-1":$v}, evidence:{"AC-1":$e}, logs:"", cost_usd:0.1}' > "$DV_DIR/fake/response-$1.json"
}
dv_new() {
  DV_DIR="$DT_ROOT/$1"
  rm -rf "$DV_DIR"; mkdir -p "$DV_DIR/.doer/tickets/DV-1" "$DV_DIR/fake"
  cd "$DV_DIR" || exit 1
  git init -q . && git config user.email t@example.com && git config user.name t
  echo base > app.txt && git add app.txt && git commit -q -m base && DV_BASE="$(git rev-parse HEAD)"
  echo fix > app.txt && git commit -q -am fix
  jq -n '{ticket_id:"DV-1", status:"in_progress", no_pr:true, runtime_build_command:"make run",
    signals:{repro:["1- open the cart","2- tap pay"], expected:"the order is placed", actual:"the app freezes", env:"qa"},
    stages:{"6":"pending"}}' > .doer/tickets/DV-1/bugfix.json
  printf '%s\n' "device_tester: $REPO_ROOT/tests/lib/fake-tester.sh" > .doer/tickets/DV-1/run-rules.md
  export FAKE_TESTER_DIR="$DV_DIR/fake" FAKE_TESTER_MODE=ok
  unset FAKE_TESTER_MODE_BEFORE
  dv_answer before FAIL "PROTOLOG - froze"; dv_answer after PASS "PROTOLOG - order placed"
}
dv_verify() { DV_OUT="$("$DT_SH" verify DV-1 --base "$DV_BASE" "$@" 2>/dev/null)"; DV_RC=$?; }
dv_summary() { printf '%s' "$DV_OUT" | jq -r '.outcome + "|" + .next'; }
dv_field() { jq -r "$1" "$DV_DIR/.doer/tickets/DV-1/device-verification.json"; }

dv_new pass
dv_verify
assert_eq "verify: fails before and passes after is PASS and delivers" "0|PASS|deliver|null" "$DV_RC|$(printf '%s' "$DV_OUT" | jq -r '"\(.outcome)|\(.next)|\(.question)"')"
assert_eq "verify: the record holds the flags, both verdicts and the summed cost" "true|true|true|FAIL|PASS|0.2" "$(dv_field '[.base_build, .fails_before, .passes_after, .verdicts.before, .verdicts.after, .cost_usd] | map(tostring) | join("|")')"
assert_eq "verify: the AC is built from the signals" "true" "$(jq -r '.acs[0] | contains("qa") and contains("tap pay") and contains("the order is placed") and contains("the app freezes")' fake/request.json)"
assert_eq "verify: the fix build runs in the checkout and the base build in a worktree of the base commit" "$DV_DIR|fix|base" "$(cat fake/cwd-after.txt)|$(cat fake/seen-after.txt)|$(cat fake/seen-before.txt)"
assert_eq "verify: no worktree is left behind" "1" "$(git worktree list | wc -l | tr -d ' ')"
assert_eq "verify: the record carries a time and a one-line summary" "true" "$(dv_field '(.seconds | type) == "number" and (.summary | length) > 0 and (.summary | contains("\n") | not)')"

dv_new fail
dv_answer after FAIL "PROTOLOG - still froze"
dv_verify
assert_eq "verify: FAIL on the fix build stops delivery and returns to build with the evidence" "FAIL|return_to_build|false|PROTOLOG - still froze" "$(dv_summary)|$(dv_field '.passes_after')|$(dv_field '.evidence.after')"

dv_new not-reproduced
dv_answer before PASS "PROTOLOG - fine on base"
dv_verify
assert_eq "verify: a bug not seen on the base build is UNCLEAR and asks, never PASS" "UNCLEAR|ask|false" "$(dv_summary)|$(dv_field '.fails_before')"
dv_new not-exercised
dv_answer after NOT_EXERCISED ""
dv_verify
assert_eq "verify: NOT_EXERCISED on the fix build is UNCLEAR and asks" "UNCLEAR|ask" "$(dv_summary)"
dv_new pass-no-evidence
dv_answer after PASS "  "
dv_verify
assert_eq "verify: a PASS without evidence is UNCLEAR" "UNCLEAR" "$(printf '%s' "$DV_OUT" | jq -r '.outcome')"

dv_new no-base-build
export FAKE_TESTER_MODE_BEFORE=exit2
dv_verify
assert_eq "verify: a base build that cannot run checks only the fix and says so" "PASS|deliver|false|null|true" "$(dv_summary)|$(dv_field '[.base_build, .fails_before, (.note | test("only the fix"))] | map(tostring) | join("|")')"

dv_new unavailable
export FAKE_TESTER_MODE=exit2
dv_verify
assert_eq "verify: attended, a tester that cannot run falls back to the dev" "UNAVAILABLE|manual" "$(dv_summary)"
printf '%s\n' 'unattended: true' >> .doer/tickets/DV-1/run-rules.md
dv_verify
assert_eq "verify: unattended, a tester that cannot run is a question stop" "UNAVAILABLE|ask|string" "$(dv_summary)|$(printf '%s' "$DV_OUT" | jq -r '.question | type')"

dv_new shadow
dv_answer after FAIL "PROTOLOG - froze"
dv_verify --shadow
assert_eq "verify: shadow records the result and blocks nothing, even on FAIL" "FAIL|deliver|true" "$(dv_summary)|$(dv_field '.shadow')"

dv_new redaction
dv_answer after PASS "PROTOLOG - ok token=abc123 mail me@example.com"
dv_verify
assert_eq "verify: the stored record is redacted" "0" "$(grep -c -e abc123 -e me@example.com .doer/tickets/DV-1/device-verification.json | tr -d ' ')"

# AC-7 integration: one sample bug end to end with the fake tester, a real git worktree and the real bugfix.json write.
dv_new integration
dv_verify
"$METADATA_SH" write DV-1 '.device_verification = $dv[0] | .stages["6"] = "complete"' --slurpfile dv .doer/tickets/DV-1/device-verification.json --file bugfix.json > /dev/null; DV_RC=$?
assert_eq "integration: the record lands in bugfix.json in one write" "0|PASS|complete" "$DV_RC|$(jq -r '.device_verification.outcome' .doer/tickets/DV-1/bugfix.json)|$(jq -r '.stages["6"]' .doer/tickets/DV-1/bugfix.json)"

# =====================================================================
# DOER-25: the entry gate holds Stage 4 until the shadow tester has left its record
# (stage-checks.sh transition entry: shadow_pending; device-tester.sh shadow-missing)
# =====================================================================
export WK_NOW="$(jq -n '"2026-12-01T00:10:00Z" | fromdate')"  # the fixture is dated 2026-12-01: pin the clock so the budget gate stays clear
dt_gate() { # dt_gate <name> [<run-rules line>...]: a ticket at current_stage 4 with the shadow options set
  dt_new "$1"; shift
  printf '%s\n' 'skip_stages: [4]' 'device_tester_shadow: true' "$@" >> .doer/tickets/DT-1/run-rules.md
  "$METADATA_SH" write DT-1 '.current_stage = 4' > /dev/null
  DT_OUT="$("$STAGE_CHECKS_SH" transition DT-1 entry 2>/dev/null)"; DT_RC=$?
}
dt_gate gate-pending
assert_eq "entry gate: shadow options, build command and no record give shadow_pending and no skip" "0|true|4|pending" "$DT_RC|$(printf '%s' "$DT_OUT" | jq -r '.shadow_pending')|$(dt_state '.current_stage')|$(dt_state '.stages["4"].status' | tr -d '"')"
FAKE_TESTER_MODE=exit2 "$DT_SH" run DT-1 > /dev/null
DT_OUT="$("$STAGE_CHECKS_SH" transition DT-1 entry 2>/dev/null)"
assert_eq "entry gate: once a record exists the skip goes through" "5|skipped|4" "$(dt_state '.current_stage')|$(dt_state '.stages["4"].status' | tr -d '"')|$(printf '%s' "$DT_OUT" | jq -r '.skipped_stage')"
dt_gate gate-recorded
"$DT_SH" run DT-1 > tester.json; "$DT_SH" shadow DT-1 tester.json > /dev/null
DT_OUT="$("$STAGE_CHECKS_SH" transition DT-1 entry 2>/dev/null)"
assert_eq "entry gate: a real shadow record is not pending" "null|4" "$(printf '%s' "$DT_OUT" | jq -r '.shadow_pending')|$(printf '%s' "$DT_OUT" | jq -r '.skipped_stage')"
dt_gate gate-no-build
"$METADATA_SH" write DT-1 'del(.runtime_build_command) | .current_stage = 4' > /dev/null
DT_OUT="$("$STAGE_CHECKS_SH" transition DT-1 entry 2>/dev/null)"
assert_eq "entry gate: no runtime_build_command is not pending" "null|4" "$(printf '%s' "$DT_OUT" | jq -r '.shadow_pending')|$(printf '%s' "$DT_OUT" | jq -r '.skipped_stage')"
dt_new gate-no-shadow-option
printf '%s\n' 'skip_stages: [4]' >> .doer/tickets/DT-1/run-rules.md
"$METADATA_SH" write DT-1 '.current_stage = 4' > /dev/null
DT_OUT="$("$STAGE_CHECKS_SH" transition DT-1 entry 2>/dev/null)"
assert_eq "entry gate: without device_tester_shadow it skips as before" "null|4" "$(printf '%s' "$DT_OUT" | jq -r '.shadow_pending')|$(printf '%s' "$DT_OUT" | jq -r '.skipped_stage')"

# AC6: skip_stages is the caller's configuration, Doer never assumes a device tester.
dt_new gate-no-skip
printf '%s\n' 'device_tester_shadow: true' >> .doer/tickets/DT-1/run-rules.md
"$METADATA_SH" write DT-1 '.current_stage = 4' > /dev/null
DT_OUT="$("$STAGE_CHECKS_SH" transition DT-1 entry 2>/dev/null)"
assert_eq "entry gate: no skip runs Stage 4, tester and shadow set or not" "null|null|4|pending" "$(printf '%s' "$DT_OUT" | jq -r '.shadow_pending')|$(printf '%s' "$DT_OUT" | jq -r '.skipped_stage')|$(dt_state '.current_stage')|$(dt_state '.stages["4"].status' | tr -d '"')"
dt_new gate-skip-no-tester
printf '%s\n' 'skip_stages: [4]' 'device_tester_shadow: true' > .doer/tickets/DT-1/run-rules.md
"$METADATA_SH" write DT-1 '.current_stage = 4' > /dev/null
DT_OUT="$("$STAGE_CHECKS_SH" transition DT-1 entry 2>/dev/null)"
assert_eq "entry gate: a skip without device_tester is a plain skip, nothing pending" "null|4|5|skipped" "$(printf '%s' "$DT_OUT" | jq -r '.shadow_pending')|$(printf '%s' "$DT_OUT" | jq -r '.skipped_stage')|$(dt_state '.current_stage')|$(dt_state '.stages["4"].status' | tr -d '"')"

dt_new shadow-missing
mkdir -p .doer/tickets/DT-1/artifacts
printf '%s\n' '{"status":"unavailable","reason":"no device token=abc123"}' > .doer/tickets/DT-1/artifacts/device-tester-response.json
"$DT_SH" shadow-missing DT-1 > /dev/null; DT_RC=$?
assert_eq "shadow-missing: stores what stopped the run, redacted" "0|unavailable|shadow tester step did not run: no device <redacted>" "$DT_RC|$(dt_state '.stages["4"].shadow | "\(.status)|\(.reason)"' | tr -d '"')"
"$METADATA_SH" write DT-1 '.stages["4"].shadow.reason = "kept"' > /dev/null
"$DT_SH" shadow-missing DT-1 > /dev/null; DT_RC=$?
assert_eq "shadow-missing: never overwrites an existing record" "0|kept" "$DT_RC|$(dt_state '.stages["4"].shadow.reason' | tr -d '"')"

# DOER-30: a ticket with nothing to see on a screen is not_applicable, and a due run needs a reason.
dt_record() { dt_state '.stages["4"].shadow | "\(.status)|\(.reason)"' | tr -d '"'; }
dt_case() { dt_new "$1"; "$METADATA_SH" write DT-1 "$2" > /dev/null; }
for DT_CASE in 'del(.runtime_build_command)' '.runtime_build_command = null' '.runtime_build_command = ""'; do
  dt_case na-build "$DT_CASE"
  "$DT_SH" shadow-missing DT-1 > /dev/null 2>&1; DT_RC=$?
  assert_eq "shadow-missing: no build command is not_applicable ($DT_CASE)" "0|not_applicable|no runtime_build_command" "$DT_RC|$(dt_record)"
done
dt_case na-screen '.ac.on_screen = []'
"$DT_SH" shadow-missing DT-1 > /dev/null 2>&1; DT_RC=$?
assert_eq "shadow-missing: no criterion on a screen is not_applicable" "0|not_applicable|no acceptance criterion can be seen on a screen" "$DT_RC|$(dt_record)"
for DT_CASE in '.' '.ac.on_screen = ["AC-1"]'; do
  dt_case due "$DT_CASE"
  "$DT_SH" shadow-missing DT-1 > /dev/null 2> err; DT_RC=$?
  assert_eq "shadow-missing: a due run never tried prints the run command ($DT_CASE)" "1|1|null" "$DT_RC|$(grep -c 'device-tester.sh run DT-1' err | tr -d ' ')|$(dt_state '.stages["4"].shadow')"
done
dt_new reason-flag
"$DT_SH" shadow-missing DT-1 --reason "no emulator" > /dev/null 2>&1; DT_RC=$?
assert_eq "shadow-missing: the caller cannot give the reason" "2|null" "$DT_RC|$(dt_state '.stages["4"].shadow')"
dt_new tried-exit2
FAKE_TESTER_MODE=exit2 "$DT_SH" run DT-1 > /dev/null
"$DT_SH" shadow-missing DT-1 > /dev/null 2>&1; DT_RC=$?
assert_eq "shadow-missing: the tester answered that it cannot run" "0|unavailable|shadow tester step did not run: no device attached" "$DT_RC|$(dt_record)"
for DT_MODE in ok crash; do
  dt_new "tried-$DT_MODE"
  FAKE_TESTER_MODE="$DT_MODE" "$DT_SH" run DT-1 > /dev/null
  "$DT_SH" shadow-missing DT-1 > /dev/null 2> err; DT_RC=$?
  assert_eq "shadow-missing: a run that is $DT_MODE goes through shadow" "1|1|null" "$DT_RC|$(grep -c 'device-tester.sh shadow DT-1' err | tr -d ' ')|$(dt_state '.stages["4"].shadow')"
done
dt_new shadow-untried
"$DT_SH" shadow DT-1 nothing.json > /dev/null 2>&1; DT_RC=$?
assert_eq "shadow: without a tried run nothing is recorded" "1|null" "$DT_RC|$(dt_state '.stages["4"].shadow')"
dt_new stale-response
FAKE_TESTER_MODE=exit2 "$DT_SH" run DT-1 > /dev/null
printf '%s\n' 'device_tester: ls .doer/tickets/DT-1/artifacts > seen.txt; exit 2' > .doer/tickets/DT-1/run-rules.md
"$DT_SH" run DT-1 > /dev/null
assert_eq "run: the older response is gone when the tester starts" "device-tester-request.json" "$(tr '\n' ' ' < seen.txt | sed 's/ $//')"
# --base: the helper asks git itself whether the diff has anything to run.
dt_new base-diff
git init -q . && git config user.email t@example.com && git config user.name t && echo .doer/ > .gitignore && git add .gitignore && git commit -q -m base
DT_BASE="$(git rev-parse HEAD)"
"$DT_SH" shadow-missing DT-1 --base nope > /dev/null 2>&1
assert_eq "shadow-missing: an unusable base is exit 2" "2" "$?"
"$DT_SH" shadow-missing DT-1 --base HEAD > /dev/null 2>&1
assert_eq "shadow-missing: an empty diff keeps the run due" "1|null" "$?|$(dt_state '.stages["4"].shadow')"
echo x > app.py && git add app.py && git commit -q -m code
"$DT_SH" shadow-missing DT-1 --base "$DT_BASE" > /dev/null 2>&1
assert_eq "shadow-missing: a runtime diff keeps the run due" "1|null" "$?|$(dt_state '.stages["4"].shadow')"
DT_BASE="$(git rev-parse HEAD)"; echo y > README.md && git add README.md && git commit -q -m docs
"$DT_SH" shadow-missing DT-1 --base "$DT_BASE" > /dev/null 2>&1; DT_RC=$?
assert_eq "shadow-missing: a diff with no runtime change is not_applicable" "0|not_applicable|no runtime change in the diff" "$DT_RC|$(dt_record)"
for DT_CASE in 'del(.runtime_build_command)' '.ac.on_screen = []'; do
  dt_new gate-na
  printf '%s\n' 'skip_stages: [4]' 'device_tester_shadow: true' >> .doer/tickets/DT-1/run-rules.md
  "$METADATA_SH" write DT-1 "$DT_CASE | .current_stage = 4" > /dev/null
  "$STAGE_CHECKS_SH" transition DT-1 entry > /dev/null 2>&1
  assert_eq "entry gate: nothing to see records not_applicable and skips ($DT_CASE)" "not_applicable|skipped" "$(dt_state '.stages["4"].shadow.status' | tr -d '"')|$(dt_state '.stages["4"].status' | tr -d '"')"
done
dt_case na-shadow 'del(.runtime_build_command)'
"$DT_SH" run DT-1 > tester.json; "$DT_SH" shadow DT-1 tester.json > /dev/null
assert_eq "shadow: a run without a build command is not_applicable, not failed" "not_applicable|no runtime_build_command" "$(dt_record)"
dt_new gate-no-shadow-record
printf '%s\n' 'skip_stages: [4]' >> .doer/tickets/DT-1/run-rules.md
"$METADATA_SH" write DT-1 'del(.runtime_build_command) | .current_stage = 4' > /dev/null
"$STAGE_CHECKS_SH" transition DT-1 entry > /dev/null 2>&1
assert_eq "entry gate: without the shadow option no shadow record is written" "null" "$(dt_state '.stages["4"].shadow')"
