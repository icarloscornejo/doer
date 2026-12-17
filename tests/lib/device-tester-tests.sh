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
