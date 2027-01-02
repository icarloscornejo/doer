#!/usr/bin/env bash
# DOER-22: shadow-report.py on invented fixture folders (sourced from tests/helpers.sh).
SR_PY="${REPO_ROOT}/lib/helpers/shadow-report.py"
SR_ROOT="$TMPDIR_TEST/shadow-report"
mkdir -p "$SR_ROOT"

# sr_repo <name>: an empty repo folder with .doer/tickets, prints its path.
sr_repo() { mkdir -p "$SR_ROOT/$1/.doer/tickets"; echo "$SR_ROOT/$1"; }
# sr_stage4 <repo> <ticket> <in_scope ids json> <shadow json>
sr_stage4() {
  mkdir -p "$1/.doer/tickets/$2"
  jq -n --argjson ids "$3" --argjson shadow "$4" '{ac:{in_scope:($ids|map(.+": GIVEN a WHEN b THEN c"))},stages:{"4":{status:"skipped",shadow:$shadow}}}' > "$1/.doer/tickets/$2/metadata.json"
}
# sr_bugfix <repo> <ticket> <device_verification json>
sr_bugfix() { mkdir -p "$1/.doer/tickets/$2"; jq -n --argjson dv "$3" '{device_verification:$dv}' > "$1/.doer/tickets/$2/bugfix.json"; }
sr_run() { python3 "$SR_PY" "$@" 2>"$SR_ROOT/err"; }

# --- AC-1: counts per repo and in total ---
SR_A="$(sr_repo alpha)"; SR_B="$(sr_repo beta)"
sr_stage4 "$SR_A" T-1 '["AC-1","AC-2","AC-3"]' '{"status":"ok","ac_verdicts":{"AC-1":"PASS","AC-2":"FAIL","AC-4":"PASS"},"evidence":{"AC-1":"log line","AC-2":"bad"},"seconds":100,"cost_usd":0.5}'
sr_stage4 "$SR_A" T-2 '["AC-1"]' '{"status":"ok","ac_verdicts":{"AC-1":"PASS"},"evidence":{"AC-1":"  "},"seconds":300,"cost_usd":null}'
sr_stage4 "$SR_A" T-3 '["AC-1"]' '{"status":"unavailable","reason":"no device","ac_verdicts":null,"seconds":null,"cost_usd":null}'
sr_bugfix "$SR_B" B-1 '{"shadow":true,"outcome":"PASS","seconds":200,"cost_usd":1.5}'
sr_bugfix "$SR_B" B-2 '{"shadow":true,"outcome":"UNCLEAR","seconds":50,"cost_usd":0.5}'
sr_bugfix "$SR_B" B-3 '{"shadow":true,"outcome":"UNAVAILABLE","seconds":0,"cost_usd":null}'
sr_bugfix "$SR_B" B-4 '{"shadow":false,"outcome":"PASS","seconds":9,"cost_usd":9}'
mkdir -p "$SR_B/.doer/tickets/B-5"; printf '%s\n' '{"shadow":true,"outcome":"FAIL","seconds":10,"cost_usd":0.1}' > "$SR_B/.doer/tickets/B-5/device-verification.json"
printf '{broken' > "$SR_B/.doer/tickets/B-1/metadata.json"
REPORT="$(sr_run "$SR_A" "$SR_B")"
rj() { printf '%s' "$REPORT" | jq -c "$1"; }
assert_eq "shadow-report: alpha counts (missing AC and blank-evidence PASS are NOT_EXERCISED, outside AC ignored)" \
  '[3,1,4,1,1,2]' "$(rj '.repos.alpha | [.tickets,.not_ok,.runtime_acs,.PASS,.FAIL,.NOT_EXERCISED]')"
assert_eq "shadow-report: alpha median seconds and cost per ticket" '[true,0.5]' "$(rj '.repos.alpha | [.median_seconds == 200,.cost_per_ticket]')"
assert_eq "shadow-report: beta counts (UNCLEAR not exercised, UNAVAILABLE not ok, shadow false ignored, device-verification.json fallback, broken file skipped)" \
  '[4,1,3,1,1,1,1]' "$(rj '.repos.beta | [.tickets,.not_ok,.runtime_acs,.PASS,.FAIL,.NOT_EXERCISED,.skipped]')"
assert_eq "shadow-report: beta median seconds and cost per ticket" '[50,0.7]' "$(rj '.repos.beta | [.median_seconds,.cost_per_ticket]')"
assert_eq "shadow-report: total sums the repos" '[7,7,2,2,3,1]' "$(rj '.total | [.tickets,.runtime_acs,.PASS,.FAIL,.NOT_EXERCISED,.skipped]')"
assert_eq "shadow-report: total median over ok records only" '100' "$(rj '.total.median_seconds')"

# --- AC-2: outcomes ---
printf '%s\n' '{"ticket":"T-1","ac":"AC-1","correct":"FAIL"}' '{"ticket":"T-1","ac":"AC-2","correct":"PASS"}' \
  '{"ticket":"B-1","ac":"AC-1","correct":"PASS"}' '{"ticket":"NOPE-1","ac":"AC-1","correct":"FAIL"}' \
  '{"ticket":"B-5","ac":"AC-1","correct":"PASS","repo":"alpha"}' 'not json' '{"ticket":"T-1","ac":"AC-3","correct":"MAYBE"}' > "$SR_ROOT/outcomes.jsonl"
REPORT="$(sr_run --outcomes "$SR_ROOT/outcomes.jsonl" "$SR_A" "$SR_B")"
assert_eq "shadow-report: false PASS, false FAIL and checked outcomes" '[1,1,2]' "$(rj '.repos.alpha | [.false_pass,.false_fail,.outcomes_checked]')"
assert_eq "shadow-report: a confirmed verdict is checked but not false" '[0,0,1]' "$(rj '.repos.beta | [.false_pass,.false_fail,.outcomes_checked]')"
assert_eq "shadow-report: unmatched (unknown ticket, wrong repo) and malformed lines are counted" '[2,2]' "$(rj '[.unmatched_outcomes,.bad_outcomes]')"
printf '%s\n' '{"ticket":"T-1","ac":"AC-1","correct":"PASS"}' '{"ticket":"T-1","ac":"AC-1","correct":"FAIL"}' > "$SR_ROOT/dup.jsonl"
REPORT="$(sr_run --outcomes "$SR_ROOT/dup.jsonl" "$SR_A")"
assert_eq "shadow-report: a later duplicate outcome line wins" '1' "$(rj '.repos.alpha.false_pass')"

# --- AC-3: the criterion ---
SR_C="$(sr_repo gamma)"
for n in 1 2 3; do sr_stage4 "$SR_C" "G-$n" '["AC-1","AC-2"]' '{"status":"ok","ac_verdicts":{"AC-1":"PASS","AC-2":"PASS"},"evidence":{"AC-1":"x","AC-2":"y"},"seconds":10,"cost_usd":0.1}'; done
printf '%s\n' '{"ticket":"G-1","ac":"AC-1","correct":"PASS"}' '{"ticket":"G-2","ac":"AC-1","correct":"PASS"}' > "$SR_ROOT/gamma.jsonl"
printf '%s\n' '{"shadow_exit":{"min_tickets":3,"min_runtime_acs":6,"min_outcomes":2}}' > "$SR_C/.doer/config.json"
REPORT="$(sr_run --outcomes "$SR_ROOT/gamma.jsonl" "$SR_C")"
assert_eq "shadow-report: a tester that always passes does not meet the rule" '[false,["min_true_fail"],3,true]' \
  "$(rj '.repos.gamma.criterion | [.met,.failed,.missing_true_fail,.met_without_min_true_fail]')"
assert_eq "shadow-report: total uses the defaults, so it is not met" '["min_tickets","min_runtime_acs","min_outcomes","min_true_fail"]' "$(rj '.total.criterion.failed')"
printf '%s\n' '{"shadow_exit":{"min_tickets":3,"min_runtime_acs":6,"min_outcomes":2,"min_true_fail":0}}' > "$SR_C/.doer/config.json"
REPORT="$(sr_run --outcomes "$SR_ROOT/gamma.jsonl" "$SR_C")"
assert_eq "shadow-report: min_true_fail 0 keeps the old rule" 'true' "$(rj '.repos.gamma.criterion.met')"
rm -f "$SR_C/.doer/config.json"
REPORT="$(sr_run "$SR_C")"
assert_eq "shadow-report: no outcomes means min_outcomes fails, exit 0" '0' "$?"
assert_eq "shadow-report: defaults apply without config" '["min_tickets","min_runtime_acs","min_outcomes","min_true_fail"]' "$(rj '.repos.gamma.criterion.failed')"

# --- DOER-36: the tester must have been right about failures ---
SR_E="$(sr_repo epsilon)"
for n in 1 2 3; do sr_stage4 "$SR_E" "E-$n" '["AC-1"]' '{"status":"ok","ac_verdicts":{"AC-1":"FAIL"},"evidence":{"AC-1":"bad"}}'; done
printf '%s\n' '{"shadow_exit":{"min_tickets":3,"min_runtime_acs":3,"min_outcomes":2}}' > "$SR_E/.doer/config.json"
printf '%s\n' '{"ticket":"E-1","ac":"AC-1","correct":"FAIL"}' '{"ticket":"E-2","ac":"AC-1","correct":"FAIL"}' > "$SR_ROOT/two.jsonl"
{ cat "$SR_ROOT/two.jsonl"; echo '{"ticket":"E-3","ac":"AC-1","correct":"FAIL"}'; } > "$SR_ROOT/three.jsonl"
REPORT="$(sr_run --outcomes "$SR_ROOT/three.jsonl" "$SR_E")"
assert_eq "shadow-report: a tester that found 3 failures meets the rule" '[true,3,0]' \
  "$(rj '.repos.epsilon | [.criterion.met,.true_fail,.criterion.missing_true_fail]')"
REPORT="$(sr_run --outcomes "$SR_ROOT/two.jsonl" "$SR_E")"
assert_eq "shadow-report: too few failures found says how many are missing" '[false,1]' "$(rj '.repos.epsilon.criterion | [.met,.missing_true_fail]')"

printf '%s\n' '{"shadow_exit":{"max_false_pass":0,"max_false_fail":0,"max_not_exercised_pct":10,"max_not_ok_pct":0,"min_tickets":1,"min_runtime_acs":1,"min_outcomes":0,"min_true_fail":0}}' > "$SR_C/.doer/config.json"
sr_stage4 "$SR_C" G-4 '["AC-1"]' '{"status":"failed","reason":"x"}'
sr_stage4 "$SR_C" G-5 '["AC-1","AC-2"]' '{"status":"ok","ac_verdicts":{},"evidence":{},"seconds":1}'
printf '%s\n' '{"ticket":"G-1","ac":"AC-1","correct":"FAIL"}' '{"ticket":"G-2","ac":"AC-1","correct":"PASS"}' '{"ticket":"G-2","ac":"AC-2","correct":"PASS"}' > "$SR_ROOT/gamma2.jsonl"
REPORT="$(sr_run --outcomes "$SR_ROOT/gamma2.jsonl" "$SR_C")"
assert_eq "shadow-report: each failing threshold is named" '["max_false_pass","max_not_exercised_pct","max_not_ok_pct"]' "$(rj '.repos.gamma.criterion.failed')"

# --- bad input ---
printf '%s\n' '{"shadow_exit":{"min_tickets":"many"}}' > "$SR_C/.doer/config.json"
sr_run "$SR_C" >/dev/null; assert_eq "shadow-report: a non-numeric threshold is exit 2" '2' "$?"
printf '{broken' > "$SR_C/.doer/config.json"
sr_run "$SR_C" >/dev/null; assert_eq "shadow-report: a malformed config is exit 2" '2' "$?"
rm -f "$SR_C/.doer/config.json"
sr_run "$SR_ROOT/missing" >/dev/null; assert_eq "shadow-report: a missing repo is exit 2" '2' "$?"
sr_run --outcomes "$SR_ROOT/nope.jsonl" "$SR_A" >/dev/null; assert_eq "shadow-report: a missing outcomes file is exit 2" '2' "$?"
mkdir -p "$SR_ROOT/other/alpha/.doer/tickets"
sr_run "$SR_A" "$SR_ROOT/other/alpha" >/dev/null; assert_eq "shadow-report: two repos with one name is exit 2" '2' "$?"
REPORT="$(sr_run "$SR_A" "$SR_A/")"; assert_eq "shadow-report: the same repo twice counts once" '3' "$(rj '.repos.alpha.tickets')"

# --- DOER-30: not_applicable is out of every count ---
SR_N="$(sr_repo delta)"
SR_NA='{"status":"not_applicable","reason":"no runtime_build_command"}'
sr_stage4 "$SR_N" N-1 '["AC-1"]' "$SR_NA"
sr_stage4 "$SR_N" N-2 '["AC-1"]' "$SR_NA"
sr_stage4 "$SR_N" N-3 '["AC-1"]' "$SR_NA"
sr_stage4 "$SR_N" N-4 '["AC-1"]' '{"status":"ok","ac_verdicts":{"AC-1":"PASS"},"evidence":{"AC-1":"log line"}}'
REPORT="$(sr_run "$SR_N")"
assert_eq "shadow-report: not_applicable is out of every count and is reported" '[1,0,1,3]' "$(rj '.repos.delta | [.tickets,.not_ok,.runtime_acs,.not_applicable]')"
assert_eq "shadow-report: not_applicable tickets do not fail max_not_ok_pct" 'false' "$(rj '.repos.delta.criterion.failed | index("max_not_ok_pct") != null')"
sr_stage4 "$SR_N" N-5 '["AC-1"]' '{"status":"unavailable","reason":"shadow tester step did not run"}'
REPORT="$(sr_run "$SR_N")"
assert_eq "shadow-report: an old unavailable record still counts as not_ok" '[2,1]' "$(rj '.repos.delta | [.tickets,.not_ok]')"
sr_bugfix "$SR_N" N-1 '{"shadow":true,"outcome":"PASS"}'
REPORT="$(sr_run "$SR_N")"
assert_eq "shadow-report: a not_applicable metadata.json does not hide the bugfix record" '[3,2]' "$(rj '.repos.delta | [.tickets,.not_applicable]')"
