# =====================================================================
# DOER-5: per-ticket budget and hard stops
# (stage-checks.sh budget | streak | credentials | scope | stop | recheck)
# =====================================================================
# Sourced from tests/helpers.sh, so it shares pass/fail/assert_eq and the
# counters. Neither the real cost.sh nor the real jira.sh is ever called: the
# helper reads WK_COST_SH and WK_JIRA_SH, and WK_NOW fixes the clock (epoch
# seconds). Fixtures carry no cost_sessions, so metadata.sh write never runs
# the real cost sampler. A missing subcommand makes every assertion fail.
HS_ROOT="$TMPDIR_TEST/hard-stops"
mkdir -p "$HS_ROOT"
HS_CREATED="2026-12-01T00:00:00Z"
hs_epoch() { date -u -d "$1" +%s 2>/dev/null || date -u -j -f %Y-%m-%dT%H:%M:%SZ "$1" +%s; }
HS_T0="$(hs_epoch "$HS_CREATED")"

cat > "$HS_ROOT/cost-stub.sh" <<'HS_COST_EOF'
#!/usr/bin/env bash
# Fake cost.sh: prints FAKE_COST_JSON, else an unknown record.
if [ -n "${FAKE_COST_JSON:-}" ]; then printf '%s\n' "$FAKE_COST_JSON"; else
  echo '{"status":"unknown","total_usd":null,"reason":"no data","by_stage":null}'; fi
HS_COST_EOF
cat > "$HS_ROOT/jira-stub.sh" <<'HS_JIRA_EOF'
#!/usr/bin/env bash
# Fake jira.sh: config answers FAKE_JIRA_CONFIG, comment logs the key and keeps the body.
case "$1" in
  config)
    [ "${FAKE_JIRA_CONFIG_RC:-0}" = "0" ] || { echo '{"error":"boom"}'; exit "$FAKE_JIRA_CONFIG_RC"; }
    unconfigured='{"base_url":null}'
    # The leak field carries the decoy credential value, so a helper that forwarded config verbatim would show it.
    printf '%s\n' "${FAKE_JIRA_CONFIG:-$unconfigured}" | jq -c --arg leak "${FAKE_JIRA_LEAK:-}" '. + {leak: $leak}' ;;
  comment)
    printf '%s\n' "comment $2" >> "$FAKE_JIRA_LOG"
    cat "$3" > "$FAKE_JIRA_BODY"
    [ "${FAKE_JIRA_COMMENT_RC:-0}" = "0" ] || { echo '{"error":"post failed"}'; exit "$FAKE_JIRA_COMMENT_RC"; }
    echo '{"commented":"x"}' ;;
  *) echo '{"error":"unexpected"}'; exit 2 ;;
esac
HS_JIRA_EOF
chmod +x "$HS_ROOT/cost-stub.sh" "$HS_ROOT/jira-stub.sh"
export WK_COST_SH="$HS_ROOT/cost-stub.sh" WK_JIRA_SH="$HS_ROOT/jira-stub.sh"
export FAKE_JIRA_LOG="$HS_ROOT/jira.log" FAKE_JIRA_BODY="$HS_ROOT/jira.body"
HS_JIRA_OK='{"base_url":"https://jira.example.com","token_env":"JIRA_HS_TOKEN","token_present":true,"auth_mode":"bearer","auth_email":null}'
HS_JIRA_NOTOKEN='{"base_url":"https://jira.example.com","token_env":"JIRA_HS_TOKEN","token_present":false,"auth_mode":"bearer","auth_email":null}'
HS_JIRA_CLOUD_NOEMAIL='{"base_url":"https://acme.atlassian.net","token_env":"JIRA_HS_TOKEN","token_present":true,"auth_mode":"bearer","auth_email":null}'
HS_COST_KNOWN='{"status":"known","total_usd":3.5,"reason":null,"by_stage":{"1":{"requests":40},"3":{"requests":60}}}'

# hs_new <name>: a fresh project dir with one in-progress Jira ticket HS-1, cd into it.
hs_new() {
  HS_DIR="$HS_ROOT/$1"
  rm -rf "$HS_DIR"; mkdir -p "$HS_DIR/.doer/tickets/HS-1"
  cd "$HS_DIR" || exit 1
  jq -n --arg c "$HS_CREATED" '{ticket_id:"HS-1", status:"in_progress", created_at:$c,
    intake:{tracker:{kind:"jira", source_id:"HS-1", source_url:"https://jira.example.com/browse/HS-1"}},
    plan:{files:[{path:"a.txt", change:"edit", reason:"x"}]}}' > .doer/tickets/HS-1/metadata.json
  : > "$FAKE_JIRA_LOG"; rm -f "$FAKE_JIRA_BODY"
  unset FAKE_COST_JSON FAKE_JIRA_CONFIG FAKE_JIRA_CONFIG_RC FAKE_JIRA_COMMENT_RC
  export WK_NOW="$((HS_T0 + 600))"
  export FAKE_COST_JSON="$HS_COST_KNOWN" FAKE_JIRA_CONFIG="$HS_JIRA_OK"
}
hs_run() { HS_OUT="$("$STAGE_CHECKS_SH" "$@" 2>"$HS_DIR/stderr.txt")"; HS_RC=$?; }
hs_state() { jq -c "$1" "$HS_DIR/.doer/tickets/HS-1/metadata.json"; }
hs_rules() { printf '%s\n' "$@" > "$HS_DIR/.doer/tickets/HS-1/run-rules.md"; }

# --- budget: resolution and limits ---
hs_new budget-defaults
hs_run budget HS-1
assert_eq "budget: defaults are 300 turns, 20 USD, 240 minutes" '{"max_turns":300,"max_usd":20,"timeout_minutes":240}' "$(printf '%s' "$HS_OUT" | jq -c '.limits')"
assert_eq "budget: usage reads turns, USD and minutes" '{"turns":100,"usd":3.5,"minutes":10}' "$(printf '%s' "$HS_OUT" | jq -c '.usage')"
assert_eq "budget: below every limit exits 0 with no hit" "0:[]" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -c '.hit')"

hs_new budget-config
echo '{"budget":{"max_turns":50}}' > .doer/config.json
hs_run budget HS-1
assert_eq "budget: a config limit applies and exits 1" "1" "$HS_RC"
assert_eq "budget: the hit names the limit, value and max" '[{"limit":"max_turns","value":100,"max":50}]' "$(printf '%s' "$HS_OUT" | jq -c '.hit')"
assert_eq "budget: a partial config overrides only the keys it names" '{"max_turns":50,"max_usd":20,"timeout_minutes":240}' "$(printf '%s' "$HS_OUT" | jq -c '.limits')"
hs_rules '- max_turns: 120'
hs_run budget HS-1
assert_eq "budget: run-rules beat the config for that key (no hit at 100 of 120)" "0:120" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -r '.limits.max_turns')"
hs_rules 'max_usd = 5' 'timeout_minutes: 60'
hs_run budget HS-1
assert_eq "budget: run-rules accept = and no dash; other keys fall to the config" '{"max_turns":50,"max_usd":5,"timeout_minutes":60}' "$(printf '%s' "$HS_OUT" | jq -c '.limits')"

hs_new budget-bad-values
echo '{"budget":{"max_usd":0,"max_turns":"abc","timeout_minutes":-4}}' > .doer/config.json
hs_rules '- max_usd: -3' '- timeout_minutes: soon'
hs_run budget HS-1
assert_eq "budget: zero, negative and non-numeric values fall through to the defaults" '{"max_turns":300,"max_usd":20,"timeout_minutes":240}' "$(printf '%s' "$HS_OUT" | jq -c '.limits')"
hs_rules '- max_turns: 0500'
hs_run budget HS-1
assert_eq "budget: a leading zero is a number (500), not a crash" "0:500" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -r '.limits.max_turns')"
echo '{"budget": ' > .doer/config.json
hs_run budget HS-1
assert_eq "budget: malformed config JSON is exit 2" "2" "$HS_RC"

hs_new budget-limits
hs_rules '- max_usd: 20'
FAKE_COST_JSON='{"status":"known","total_usd":20,"reason":null,"by_stage":{"1":{"requests":5}}}'; export FAKE_COST_JSON
hs_run budget HS-1
assert_eq "budget: USD at the limit stops" "1:max_usd" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -r '.hit[0].limit')"
FAKE_COST_JSON='{"status":"known","total_usd":19.99,"reason":null,"by_stage":{"1":{"requests":5}}}'; export FAKE_COST_JSON
hs_run budget HS-1
assert_eq "budget: USD just below the limit does not stop" "0" "$HS_RC"
hs_rules '- max_turns: 100'
FAKE_COST_JSON="$HS_COST_KNOWN"; export FAKE_COST_JSON
hs_run budget HS-1
assert_eq "budget: turns at the limit stop (sum of by_stage requests)" "1:max_turns" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -r '.hit[0].limit')"
hs_rules '- timeout_minutes: 240'
WK_NOW="$((HS_T0 + 240 * 60))"; export WK_NOW
hs_run budget HS-1
assert_eq "budget: minutes since created_at at the limit stop" "1:timeout_minutes" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -r '.hit[0].limit')"
WK_NOW="$((HS_T0 + 240 * 60 - 1))"; export WK_NOW
hs_run budget HS-1
assert_eq "budget: minutes are floored, 239m59s does not stop" "0:239" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -r '.usage.minutes')"

hs_new budget-unknown
FAKE_COST_JSON='{"status":"unknown","total_usd":null,"reason":"no transcript found for x","by_stage":null}'; export FAKE_COST_JSON
hs_run budget HS-1
assert_eq "budget: unknown turns and USD are null, listed under unknown, and never a hit" "0:null:null" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -r '.usage.turns'):$(printf '%s' "$HS_OUT" | jq -r '.usage.usd')"
assert_eq "budget: unknown lists the figures that could not be read" '["turns","usd"]' "$(printf '%s' "$HS_OUT" | jq -c '.unknown')"
FAKE_COST_JSON='{"status":"partial","total_usd":25,"reason":"not priced: x","by_stage":{"1":{"requests":7}}}'; export FAKE_COST_JSON
hs_run budget HS-1
assert_eq "budget: a partial USD that already reaches the limit stops" "1:max_usd" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -r '.hit[0].limit')"
assert_eq "budget: a lower bound is still listed under unknown" "true" "$(printf '%s' "$HS_OUT" | jq '.unknown | index("usd") != null')"
hs_new budget-bad-created
jq '.created_at = "garbage"' .doer/tickets/HS-1/metadata.json > m.tmp && mv m.tmp .doer/tickets/HS-1/metadata.json
hs_run budget HS-1
assert_eq "budget: an unparseable created_at gives null minutes, listed under unknown, no hit" "0:null:true" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -r '.usage.minutes'):$(printf '%s' "$HS_OUT" | jq '.unknown | index("minutes") != null')"

# --- streak: three in a row ---
hs_new streak
hs_run streak HS-1 pre-review --failed pre-review:tests
assert_eq "streak: the first failure counts 1 and exits 0" "0:1" "$HS_RC:$(hs_state '.run.streaks["pre-review:tests"]')"
hs_run streak HS-1 pre-review --failed pre-review:tests
assert_eq "streak: the second failure counts 2" "0:2" "$HS_RC:$(hs_state '.run.streaks["pre-review:tests"]')"
hs_run streak HS-1 pre-review --failed pre-review:tests
assert_eq "streak: the third failure exits 1 and names the check" "1:pre-review:tests" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -r '.stop[0].check')"
assert_eq "streak: a hit writes nothing (the stored count stays 2)" "2" "$(hs_state '.run.streaks["pre-review:tests"]')"

hs_new streak-reset
hs_run streak HS-1 pre-review --failed pre-review:tests
hs_run streak HS-1 pre-review --failed pre-review:tests
hs_run streak HS-1 pre-review --failed pre-review:lint
assert_eq "streak: a different check failing resets the first and counts itself" '{"pre-review:lint":1,"pre-review:tests":0}' "$(hs_state '.run.streaks | to_entries | sort_by(.key) | from_entries')"
hs_run streak HS-1 pre-review
assert_eq "streak: a clean run resets every key of the gate" '{"pre-review:lint":0,"pre-review:tests":0}' "$(hs_state '.run.streaks | to_entries | sort_by(.key) | from_entries')"

hs_new streak-gates
hs_run streak HS-1 plan --failed plan
hs_run streak HS-1 pre-review --failed pre-review:tests
hs_run streak HS-1 pre-review
assert_eq "streak: another gate's key is untouched" "1" "$(hs_state '.run.streaks.plan')"
hs_run streak HS-1 pre-review --failed pre-review:lint
hs_run streak HS-1 pre-review --failed pre-review:lint
hs_run streak HS-1 pre-review --missing pre-review:lint --failed pre-review:tests
assert_eq "streak: a missing command leaves its key untouched" "2:1" "$(hs_state '.run.streaks["pre-review:lint"]'):$(hs_state '.run.streaks["pre-review:tests"]')"

# --- credentials ---
hs_new credentials
# Built at run time so no literal in this file looks like a credential to the secrets check.
HS_DECOY="decoy-$(printf 'v%s' alue)-1234"
HS_VAR="JIRA_HS_$(printf 'TOK%s' EN)"
export "$HS_VAR=$HS_DECOY" FAKE_JIRA_LEAK="$HS_DECOY"
FAKE_JIRA_CONFIG="$HS_JIRA_NOTOKEN"; export FAKE_JIRA_CONFIG
hs_run credentials HS-1
assert_eq "credentials: a Jira ticket with no token exits 1 and names the variable" '1:["JIRA_HS_TOKEN"]' "$HS_RC:$(printf '%s' "$HS_OUT" | jq -c '.missing')"
assert_eq "credentials: the output never carries a token value" "no" "$(printf '%s' "$HS_OUT" | grep -q "$HS_DECOY" && echo yes || echo no)"
FAKE_JIRA_CONFIG="$HS_JIRA_OK"; export FAKE_JIRA_CONFIG
hs_run credentials HS-1
assert_eq "credentials: a present token is clear" '0:[]' "$HS_RC:$(printf '%s' "$HS_OUT" | jq -c '.missing')"
FAKE_JIRA_CONFIG="$HS_JIRA_CLOUD_NOEMAIL"; export FAKE_JIRA_CONFIG
hs_run credentials HS-1
assert_eq "credentials: Atlassian Cloud with no email names jira_auth_email" '1:["jira_auth_email"]' "$HS_RC:$(printf '%s' "$HS_OUT" | jq -c '.missing')"
FAKE_JIRA_CONFIG='{"base_url":null,"token_env":"JIRA_PAT","token_present":false,"auth_mode":"bearer","auth_email":null}'; export FAKE_JIRA_CONFIG
hs_run credentials HS-1
assert_eq "credentials: Jira not configured is clear" "0" "$HS_RC"
FAKE_JIRA_CONFIG="$HS_JIRA_NOTOKEN"; export FAKE_JIRA_CONFIG
jq '.intake.tracker = null' .doer/tickets/HS-1/metadata.json > m.tmp && mv m.tmp .doer/tickets/HS-1/metadata.json
hs_run credentials HS-1
assert_eq "credentials: a ticket not tracked in Jira never stops for a credential" "0" "$HS_RC"
jq '.intake.tracker = {kind:"Jira", source_id:"HS-1"}' .doer/tickets/HS-1/metadata.json > m.tmp && mv m.tmp .doer/tickets/HS-1/metadata.json
hs_run credentials HS-1
assert_eq "credentials: the tracker kind matches case-insensitively" "1" "$HS_RC"
FAKE_JIRA_CONFIG_RC=1; export FAKE_JIRA_CONFIG_RC
hs_run credentials HS-1
assert_eq "credentials: jira.sh config failing is exit 2" "2" "$HS_RC"
unset JIRA_HS_TOKEN

# --- scope ---
hs_new scope
git init -q -b main . && git config user.email t@example.com && git config user.name t
echo a > a.txt; echo b > b.txt; git add a.txt b.txt && git commit -q -m base
git checkout -q -b feat
echo a2 >> a.txt; git commit -q -am planned
hs_run scope HS-1 main
assert_eq "scope: only planned files changed is clear" '0:[]' "$HS_RC:$(printf '%s' "$HS_OUT" | jq -c '.outside')"
echo c > c.txt; mkdir -p .doer/tickets/HS-1; echo n > .doer/tickets/HS-1/note.txt
git add -f c.txt .doer/tickets/HS-1/note.txt && git commit -q -m unplanned
hs_run scope HS-1 main
assert_eq "scope: an unplanned file exits 1 and is named (.doer/ is ignored)" '1:["c.txt"]' "$HS_RC:$(printf '%s' "$HS_OUT" | jq -c '.outside')"
jq 'del(.plan.files)' .doer/tickets/HS-1/metadata.json > m.tmp && mv m.tmp .doer/tickets/HS-1/metadata.json
hs_run scope HS-1 main
assert_eq "scope: a missing plan.files is skipped (exit 0, reason given)" '0:no plan files' "$HS_RC:$(printf '%s' "$HS_OUT" | jq -r '.skipped')"
jq '.plan.files = []' .doer/tickets/HS-1/metadata.json > m.tmp && mv m.tmp .doer/tickets/HS-1/metadata.json
hs_run scope HS-1 main
assert_eq "scope: an empty plan.files authorizes nothing, every changed path is outside" '1:["a.txt","c.txt"]' "$HS_RC:$(printf '%s' "$HS_OUT" | jq -c '.outside | sort')"
hs_run scope HS-1 no-such-base
assert_eq "scope: an unusable base is exit 2" "2" "$HS_RC"

# --- stop: the state and the Jira comment ---
hs_new stop
export "$HS_VAR=$HS_DECOY"
FAKE_COST_JSON='{"status":"known","total_usd":21.5,"reason":null,"by_stage":{"1":{"requests":5}}}'; export FAKE_COST_JSON
hs_run stop HS-1 budget --check max_usd --detail "usd 21.5 >= 20"
assert_eq "stop: exits 0 after recording" "0" "$HS_RC"
assert_eq "stop: the state holds the blocker fields" '{"reason":"budget","check_or_credential":"max_usd","last_error":null,"detail":"usd 21.5 >= 20","base":null,"cost_usd":21.5,"cost_reason":null}' \
  "$(hs_state '.stop | del(.stopped_at, .streak_keys)')"
assert_eq "stop: stopped_at is set from the clock" "true" "$(hs_state '.stop.stopped_at | type == "string"')"
assert_eq "stop: the ticket stays in_progress" '"in_progress"' "$(hs_state '.status')"
assert_eq "stop: Jira is told once, on the tracker's own key" "comment HS-1" "$(cat "$FAKE_JIRA_LOG")"
assert_eq "stop: the comment names the reason, the check and the cost" "yes" "$(grep -q 'budget' "$FAKE_JIRA_BODY" && grep -q 'max_usd' "$FAKE_JIRA_BODY" && grep -q '21.5' "$FAKE_JIRA_BODY" && echo yes || echo no)"
assert_eq "stop: the output says the comment was posted" "commented" "$(printf '%s' "$HS_OUT" | jq -r '.jira')"
assert_eq "stop: the token value is nowhere in state or comment" "no" "$(grep -rq "$HS_DECOY" .doer "$FAKE_JIRA_BODY" && echo yes || echo no)"

hs_new stop-unknown-cost
unset FAKE_COST_JSON
hs_run stop HS-1 credential-missing --check JIRA_HS_TOKEN
assert_eq "stop: an unknown cost is null with the record's reason" 'null:"no data"' "$(hs_state '.stop.cost_usd'):$(hs_state '.stop.cost_reason')"
assert_eq "stop: fields that do not apply are null" 'null:null' "$(hs_state '.stop.last_error'):$(hs_state '.stop.base')"
hs_run stop HS-1 repeated-failure --check pre-review:lint --error "$(printf 'x%.0s' $(seq 1 600))" --streak-keys pre-review:lint
assert_eq "stop: last_error is cut to 500 characters" "500" "$(hs_state '.stop.last_error | length')"
assert_eq "stop: the keys that reached 3 are kept in the same write" '["pre-review:lint"]' "$(hs_state '.stop.streak_keys')"
hs_run stop HS-1 scope --check src --detail "c.txt" --base main
assert_eq "stop: a scope stop stores its base as its own field and replaces the earlier stop" 'scope:main' "$(hs_state '.stop.reason' | tr -d '"'):$(hs_state '.stop.base' | tr -d '"')"
hs_run stop HS-1 whatever
assert_eq "stop: a reason outside the four is exit 2" "2" "$HS_RC"

for hs_kind in secrets ac-leak weakened-tests; do
  hs_new "stop-withhold-$hs_kind"
  hs_run stop HS-1 repeated-failure --check "pre-review:$hs_kind" --error "+ key=AKIAFAKESECRETVALUE" --detail "line AKIAFAKESECRETVALUE"
  assert_eq "stop: a $hs_kind check never stores its diff text" "no" "$(grep -rq AKIAFAKESECRETVALUE .doer && echo yes || echo no)"
  assert_eq "stop: a $hs_kind check never posts its diff text" "no" "$(grep -q AKIAFAKESECRETVALUE "$FAKE_JIRA_BODY" && echo yes || echo no)"
  assert_eq "stop: a $hs_kind check stores the withheld marker" "withheld: diff text" "$(hs_state '.stop.last_error' | tr -d '"')"
done

hs_new stop-withhold-keys
hs_run stop HS-1 repeated-failure --check pre-review:tests --streak-keys pre-review:tests,pre-review:secrets --error "key=AKIAFAKESECRETVALUE" --detail "AKIAFAKESECRETVALUE"
assert_eq "stop: a diff-line key among the keys that reached 3 withholds the text whatever --check says" "0:no:no" \
  "$HS_RC:$(grep -rq AKIAFAKESECRETVALUE .doer && echo yes || echo no):$(grep -q AKIAFAKESECRETVALUE "$FAKE_JIRA_BODY" && echo yes || echo no)"
hs_run stop HS-1 scope --check src --detail c.txt
assert_eq "stop: a scope stop without --base is exit 2 (recheck could never clear it)" "2" "$HS_RC"

hs_new stop-write-fails
if [ "$(id -u)" -ne 0 ]; then
  chmod 555 .doer/tickets/HS-1
  hs_run stop HS-1 budget --check max_usd
  chmod 755 .doer/tickets/HS-1
  assert_eq "stop: a failed state write is exit 2" "2" "$HS_RC"
  assert_eq "stop: a failed state write posts nothing to Jira" "0" "$(wc -l < "$FAKE_JIRA_LOG" | tr -d ' ')"
fi

hs_new stop-jira-skipped
FAKE_JIRA_CONFIG="$HS_JIRA_NOTOKEN"; export FAKE_JIRA_CONFIG
hs_run stop HS-1 budget --check max_usd
assert_eq "stop: no token means no comment, the stop is still recorded" "0:skipped:true" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -r '.jira | split(":")[0]'):$(hs_state '.stop != null')"
assert_eq "stop: no comment was attempted without a token" "0" "$(wc -l < "$FAKE_JIRA_LOG" | tr -d ' ')"
FAKE_JIRA_CONFIG='{"base_url":null,"token_env":"JIRA_PAT","token_present":false,"auth_mode":"bearer","auth_email":null}'; export FAKE_JIRA_CONFIG
hs_run stop HS-1 budget --check max_usd
assert_eq "stop: Jira not configured posts nothing and still records" "0:true" "$(wc -l < "$FAKE_JIRA_LOG" | tr -d ' '):$(hs_state '.stop != null')"
FAKE_JIRA_CONFIG="$HS_JIRA_CLOUD_NOEMAIL"; export FAKE_JIRA_CONFIG
jq '.intake.tracker.source_url = "https://acme.atlassian.net/browse/HS-1"' .doer/tickets/HS-1/metadata.json > m.tmp && mv m.tmp .doer/tickets/HS-1/metadata.json
hs_run stop HS-1 budget --check max_usd
assert_eq "stop: Cloud with no email posts nothing" "0" "$(wc -l < "$FAKE_JIRA_LOG" | tr -d ' ')"
FAKE_JIRA_CONFIG="$HS_JIRA_OK"; export FAKE_JIRA_CONFIG
jq '.intake.tracker.source_url = "https://jira.example.com.evil.example/browse/HS-1"' .doer/tickets/HS-1/metadata.json > m.tmp && mv m.tmp .doer/tickets/HS-1/metadata.json
hs_run stop HS-1 budget --check max_usd
assert_eq "stop: a source_url that only shares a prefix with the base posts nothing" "0" "$(wc -l < "$FAKE_JIRA_LOG" | tr -d ' ')"
jq '.intake.tracker.source_url = "https://jira.example.com/browse/HS-1"' .doer/tickets/HS-1/metadata.json > m.tmp && mv m.tmp .doer/tickets/HS-1/metadata.json
FAKE_JIRA_COMMENT_RC=1; export FAKE_JIRA_COMMENT_RC
hs_run stop HS-1 budget --check max_usd
assert_eq "stop: a failed post still exits 0, says failed and keeps the state" "0:failed:true" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -r '.jira'):$(hs_state '.stop != null')"
unset JIRA_HS_TOKEN FAKE_JIRA_COMMENT_RC

# --- recheck: clearing a stop ---
hs_new recheck
hs_run recheck HS-1
assert_eq "recheck: a ticket without .stop is untouched" '0:false' "$HS_RC:$(printf '%s' "$HS_OUT" | jq -c '.cleared')"
hs_run stop HS-1 budget --check max_turns
hs_rules '- max_turns: 50'
hs_run recheck HS-1
assert_eq "recheck: a budget stop that still hits stays and exits 1" "1:true" "$HS_RC:$(hs_state '.stop != null')"
assert_eq "recheck: it prints the stored blocker" "budget" "$(printf '%s' "$HS_OUT" | jq -r '.stop.reason')"
hs_rules '- max_turns: 500'
hs_run recheck HS-1
assert_eq "recheck: a raised limit clears the stop" "0:true:false" "$HS_RC:$(printf '%s' "$HS_OUT" | jq -c '.cleared'):$(hs_state '.stop != null')"

hs_new recheck-streaks
hs_run streak HS-1 pre-review --failed pre-review:tests
hs_run streak HS-1 pre-review --failed pre-review:tests
hs_run stop HS-1 budget --check max_turns
hs_run recheck HS-1
assert_eq "recheck: clearing a budget stop leaves the streak counts as stored" "2" "$(hs_state '.run.streaks["pre-review:tests"]')"
hs_run streak HS-1 plan --failed plan
hs_run stop HS-1 repeated-failure --check pre-review:tests --streak-keys pre-review:tests
hs_run recheck HS-1
assert_eq "recheck: a repeated-failure stop clears without a re-run and resets only its gate" "0:0:1" "$HS_RC:$(hs_state '.run.streaks["pre-review:tests"]'):$(hs_state '.run.streaks.plan')"

hs_new recheck-credential
export "$HS_VAR=$HS_DECOY"
FAKE_JIRA_CONFIG="$HS_JIRA_NOTOKEN"; export FAKE_JIRA_CONFIG
hs_run stop HS-1 credential-missing --check JIRA_HS_TOKEN
hs_run recheck HS-1
assert_eq "recheck: a credential still missing keeps the stop" "1" "$HS_RC"
FAKE_JIRA_CONFIG="$HS_JIRA_OK"; export FAKE_JIRA_CONFIG
hs_run recheck HS-1
assert_eq "recheck: a credential now present clears it" "0:false" "$HS_RC:$(hs_state '.stop != null')"
unset JIRA_HS_TOKEN

hs_new recheck-scope
git init -q -b main . && git config user.email t@example.com && git config user.name t
echo a > a.txt; git add a.txt && git commit -q -m base
git checkout -q -b feat; echo c > c.txt; git add c.txt && git commit -q -m unplanned
hs_run stop HS-1 scope --check src --detail c.txt --base main
hs_run recheck HS-1
assert_eq "recheck: a scope stop re-runs scope on the stored base and stays" "1" "$HS_RC"
jq '.plan.files += [{path:"c.txt", change:"edit", reason:"approved"}]' .doer/tickets/HS-1/metadata.json > m.tmp && mv m.tmp .doer/tickets/HS-1/metadata.json
hs_run recheck HS-1
assert_eq "recheck: once the path is in plan.files the scope stop clears" "0:false" "$HS_RC:$(hs_state '.stop != null')"

hs_new recheck-exit2
hs_run stop HS-1 budget --check max_turns
echo '{"budget": ' > .doer/config.json
hs_run recheck HS-1
assert_eq "recheck: a check that exits 2 makes recheck exit 2 and changes nothing" "2:true" "$HS_RC:$(hs_state '.stop != null')"

cd "$REPO_ROOT" || exit 1
unset WK_COST_SH WK_JIRA_SH WK_NOW FAKE_COST_JSON FAKE_JIRA_CONFIG FAKE_JIRA_CONFIG_RC FAKE_JIRA_COMMENT_RC FAKE_JIRA_LOG FAKE_JIRA_BODY
