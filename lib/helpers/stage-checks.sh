#!/usr/bin/env bash
# wk plugin: deterministic stage-close gates for doer Stage 2 (plan) and
# Stage 3 (build pre-review). Both are explicitly documented as "no LLM"
# checks in their stage file; this is their one implementation.

set -eu

usage() {
  cat >&2 <<EOF
Usage: stage-checks.sh <cmd> <TICKET-ID> [args...]

Commands:
  plan <TICKET-ID> [--plan <file>]
      Reads the proposed plan object from stdin (or --plan <file>: the plan
      is not persisted yet at this point in Stage 2, so there is nothing in
      metadata.json to validate against; this checks exactly what is about
      to be written). Reads metadata.ac.in_scope from
      ./.doer/tickets/<TICKET-ID>/metadata.json.
      Prints {"files_missing":[],"files_unexpected":[],"ac_uncovered":[],
      "assumptions":[{"id","result":"pass|fail|skipped","risk"}]}.
      Exit 0 when the three lists are empty and no assumption is both
      "fail" and "high" risk; exit 1 otherwise. Then the plan-model check below runs: its line
      goes to stderr, and it fails the gate (1) or cannot decide (2).

  plan-model <TICKET-ID>
      Which model wrote the plan, from the session transcripts, against the run rule plan_model
      (default the engine's planning model; "any" skips). Records .plan_model and prints {"plan_model": "<model id>"}.
      Exit 0, 1 another model wrote it, 2 a transcript cannot be read. Uses bugfix.json when there.
      With the run rule line "plan_mode: native" it also keeps the approved plan in plan.md, and
      exit 1 before planning means there is no approved plan yet.

  pre-review <TICKET-ID> <base>
      Prints {"blockers":[{"kind":"tests|lint|typecheck|scope|secrets|ac-leak|weakened-tests",
      "detail"}],"info":[...],"missing":["lint_command",...]}.
      Runs metadata.test_command / lint_command / typecheck_command (never
      autodetects: that stays a judgment call for the caller); composes
      git-checks.sh secrets, ac-leak and weakened-tests (removed assertions
      are downgraded to INFO only by metadata.test_weakening_justifications;
      an unusable base or a failed check stops the stage with exit 2); compares the
      diff's file list against plan.files[].path. Exit 0 with zero blockers, 1 with
      blockers, 2 when the base is unusable or a git command failed (no result is printed).

Hard stops. All print one JSON object; exit 0 clear, 1 a stop condition, 2 cannot decide.
Test seams: WK_COST_SH (cost.sh), WK_JIRA_SH (jira.sh), WK_NOW (epoch seconds).
  budget <ID>                      limits, usage, hit[] and unknown[]; exit 1 when a limit is reached.
  streak <ID> <gate> [--failed k,k] [--missing k,k]
                                   count consecutive failures per check key of a gate
                                   (plan, suite, pre-review); exit 1 (writing nothing) when one reaches 3.
  credentials <ID>                 {"missing":[names]} for a Jira-tracked ticket; exit 1 when not empty.
  scope <ID> <base>                {"outside":[files]} touched outside plan.files; exit 1 when not empty.
  stop <ID> <reason> [--check N] [--error T] [--detail T] [--base R] [--streak-keys k,k]
                                   record the blocker in .stop and comment on Jira when configured.
  recheck <ID>                     clear .stop when its cause no longer holds; exit 1 when it still does.
  options <ID>                     commit_message, plan_mode, review_skip_lines, lessons, skip_stages,
                                   skip_by, gate_lock, pre_review_is_gate, device_tester,
                                   device_tester_shadow, unattended, plan_model.
  review-size <ID> <base>          {"diff_lines","limit","skip"}: skip the Stage 3 reviewer under the limit.
  transition <ID> <entry|plan|suite|pre-review> [--base R] [--failed k,k] [--missing k,k]
             [--error T] [--detail T] [--result F]
                                   recheck, budget, credentials, streak, scope and at most one stop.
EOF
  exit 2
}

[ $# -ge 2 ] || usage
command -v jq >/dev/null 2>&1 || { echo "stage-checks.sh requires jq" >&2; exit 2; }

CMD="$1"; shift
TICKET_ID="$1"; shift
TARGET="./.doer/tickets/${TICKET_ID}/metadata.json"
HERE="$(cd "$(dirname "$0")" && pwd)"
# A bugfix ticket keeps its state in bugfix.json: the same checks run on it, and every write names it.
FILE_FLAG=""
if [ ! -f "$TARGET" ] && [ -f "./.doer/tickets/${TICKET_ID}/bugfix.json" ]; then
  TARGET="./.doer/tickets/${TICKET_ID}/bugfix.json"
  FILE_FLAG="--file bugfix.json"
fi

# run_with_timeout <seconds> <shell-command-string>
run_with_timeout() {
  if command -v timeout >/dev/null 2>&1; then
    timeout "$1" sh -c "$2"
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$1" sh -c "$2"
  else
    perl -e 'alarm shift(@ARGV); exec "sh", "-c", shift(@ARGV)' "$1" "$2"
  fi
}

# --- hard stops (DOER-5): budget, streak, credentials, scope, stop, recheck ---
COST_SH="${WK_COST_SH:-$HERE/cost.sh}"
JIRA_SH="${WK_JIRA_SH:-$HERE/jira.sh}"
CONFIG_FILE="./.doer/config.json"
RULES_FILE="./.doer/tickets/${TICKET_ID}/run-rules.md"
UNKNOWN_COST='{"status":"unknown","total_usd":null,"reason":"cost record unavailable","by_stage":null}'
# What max_usd checks: the transcripts plus the crosscheck audits. An unknown total stays unknown.
SPENT_DEF='def spent: if (.total_usd | type) == "number" then .total_usd + (.crosscheck_usd // 0) else null end;'

need_ticket() { # prints the reason on stderr and returns 2 when there is no ticket file
  [ -f "$TARGET" ] || { echo "stage-checks.sh: $TARGET does not exist" >&2; return 2; }
}

# ISO 8601 (offsets and fractions included) to epoch seconds, with the parser of cost.sh; empty
# when it does not parse. Never through COST_SH: a test stub prints a record, not jq.
iso_to_epoch() {
  jq -rn --arg at "$1" "$("$HERE/cost.sh" epoch-def)"' $at | epoch // empty | floor'
}

# The value of the first "key: value" (or "=") line of run-rules.md, trimmed; empty when none.
rule_value() {
  [ -f "$RULES_FILE" ] || return 0
  sed -nE "s/^[[:space:]]*[-*]?[[:space:]]*$1[[:space:]]*[:=][[:space:]]*(.*[^[:space:]])[[:space:]]*\$/\1/p" "$RULES_FILE" | head -n 1
}

# ignored_limits: a key line of run-rules.md that is not a positive number, one JSON array.
ignored_limits() {
  local key line value out="[]"
  for key in max_turns max_usd timeout_minutes; do
    [ -f "$RULES_FILE" ] || break
    while IFS= read -r line; do
      value="$(printf '%s' "$line" | sed -nE "s/^[[:space:]]*[-*]?[[:space:]]*${key}[[:space:]]*[:=][[:space:]]*([0-9]+(\.[0-9]+)?)[[:space:]]*\$/\1/p")"
      positive_number "$value" && continue
      echo "stage-checks.sh budget: warning: ignored $key line in run-rules.md: $line" >&2
      out="$(printf '%s' "$out" | jq -c --arg k "$key" --arg l "$line" '. + [{key: $k, line: $l}]')"
    done < <(grep -E "^[[:space:]]*[-*]?[[:space:]]*${key}[[:space:]]*[:=]" "$RULES_FILE" || true)
  done
  printf '%s' "$out"
}

positive_number() { [ -n "$1" ] && awk -v v="$1" 'BEGIN { exit !(v + 0 > 0) }'; }

# limit_value <key> <built-in default>: run-rules line, then the config budget block, then the default.
# A value that is not a positive number falls to the next tier.
limit_value() {
  local key="$1" fallback="$2" value=""
  if [ -f "$RULES_FILE" ]; then
    value="$(sed -nE "s/^[[:space:]]*[-*]?[[:space:]]*${key}[[:space:]]*[:=][[:space:]]*([0-9]+(\.[0-9]+)?)[[:space:]]*\$/\1/p" "$RULES_FILE" | head -1)"
  fi
  positive_number "$value" \
    || value="$(jq -r --arg k "$key" '(.budget[$k] // empty) | if type == "number" then tostring else empty end' "$CONFIG_FILE" 2>/dev/null || true)"
  positive_number "$value" || value="$fallback"
  # awk normalizes a leading zero ("050"), which is not a JSON number for jq.
  awk -v v="$value" 'BEGIN { printf "%s", v + 0 }'
}

# Turns are a lower bound whenever the cost record is not "known" (a session without a transcript,
# an unpriced model), so a figure from such a record is listed under unknown but may still hit.
budget_run() {
  need_ticket || return 2
  if [ -f "$CONFIG_FILE" ] && ! jq -e . "$CONFIG_FILE" >/dev/null 2>&1; then
    echo "stage-checks.sh budget: .doer/config.json is not valid JSON" >&2
    return 2
  fi
  local max_turns max_usd timeout_minutes record created created_epoch now minutes result
  max_turns="$(limit_value max_turns 300)"
  max_usd="$(limit_value max_usd 20)"
  timeout_minutes="$(limit_value timeout_minutes 240)"
  record="$("$COST_SH" record "$TICKET_ID" $FILE_FLAG 2>/dev/null || true)"
  printf '%s' "$record" | jq -e 'type == "object"' >/dev/null 2>&1 || record="$UNKNOWN_COST"
  created="$(jq -r '.created_at // ""' "$TARGET")"
  created_epoch="$(iso_to_epoch "$created")"
  now="${WK_NOW:-$(date -u +%s)}"
  minutes=null
  if [ -n "$created_epoch" ]; then
    minutes=$(( (now - created_epoch) / 60 ))
    [ "$minutes" -ge 0 ] || minutes=0
  fi
  result="$(jq -nc --argjson rec "$record" --argjson minutes "$minutes" --argjson ignored "$(ignored_limits)" \
    --argjson mt "$max_turns" --argjson mu "$max_usd" --argjson tm "$timeout_minutes" "$SPENT_DEF"'
    ($rec.by_stage | if type == "object" then ([.[] | (.requests // 0)] | add // 0) else null end) as $turns
    | ($rec | spent) as $usd
    | ($rec.status == "known") as $known
    | {limits: {max_turns: $mt, max_usd: $mu, timeout_minutes: $tm},
       usage: {turns: $turns, usd: $usd, minutes: $minutes},
       hit: ([{limit: "max_turns", value: $turns, max: $mt},
              {limit: "max_usd", value: $usd, max: $mu},
              {limit: "timeout_minutes", value: $minutes, max: $tm}]
             | map(select(.value != null and .value >= .max))),
       unknown: [(if $turns == null or ($known | not) then "turns" else empty end),
                 (if $usd == null or ($known | not) then "usd" else empty end),
                 (if $minutes == null then "minutes" else empty end)],
       ignored: $ignored}')"
  printf '%s\n' "$result"
  [ -z "${MI_SESSION_DATA:-}" ] || printf '%s' "$result" | "$HERE/mi-snapshot.py" cost "$TICKET_ID" >/dev/null 2>&1 || true
  [ "$(printf '%s' "$result" | jq '.hit | length')" -eq 0 ]
}

# streak_run <gate> [--failed k,k] [--missing k,k]: each failed key +1, each missing key untouched,
# every other key of the gate reset. A key reaching 3 writes nothing: stop is the only write of that event.
streak_run() {
  local gate="${1:-}" failed="" missing="" counts hits
  [ -n "$gate" ] || usage
  shift
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || { echo "stage-checks.sh streak: $1 needs a value" >&2; return 2; }
    case "$1" in
      --failed) failed="$2" ;;
      --missing) missing="$2" ;;
      *) echo "stage-checks.sh streak: unknown option $1" >&2; return 2 ;;
    esac
    shift 2
  done
  need_ticket || return 2
  # Every gate run ends here, so this is where MI learns of it, before a third failure returns.
  [ -z "${MI_SESSION_DATA:-}" ] \
    || "$HERE/mi-snapshot.py" gate "$TICKET_ID" "$gate" --failed "$failed" --missing "$missing" >/dev/null 2>&1 || true
  counts="$(jq -c --arg gate "$gate" --arg f "$failed" --arg m "$missing" '
    ($f | if . == "" then [] else split(",") end) as $failed
    | ($m | if . == "" then [] else split(",") end) as $missing
    | (.run.streaks // {}) as $s
    | ([($s | keys[] | select(. == $gate or startswith($gate + ":")))] + $failed + $missing | unique) as $keys
    | reduce $keys[] as $k ({}; .[$k] = (if ($failed | index($k)) != null then (($s[$k] // 0) + 1)
        elif ($missing | index($k)) != null then ($s[$k] // 0) else 0 end))' "$TARGET")" || return 2
  hits="$(printf '%s' "$counts" | jq -c '[to_entries[] | select(.value >= 3) | {check: .key, count: .value}]')"
  if [ "$hits" != "[]" ]; then
    jq -nc --argjson h "$hits" '{stop: $h}'
    return 1
  fi
  "$HERE/metadata.sh" write "$TICKET_ID" '.run.streaks = ((.run.streaks // {}) + $c)' --argjson c "$counts" $FILE_FLAG >/dev/null || return 2
  jq -c '{counts: .run.streaks}' "$TARGET"
}

credentials_run() {
  need_ticket || return 2
  local kind cfg missing
  kind="$(jq -r '(.intake.tracker.kind // "") | ascii_downcase' "$TARGET")"
  if [ "$kind" != "jira" ]; then echo '{"missing":[]}'; return 0; fi
  cfg="$("$JIRA_SH" config 2>/dev/null)" || { echo "stage-checks.sh credentials: jira.sh config failed" >&2; return 2; }
  printf '%s' "$cfg" | jq -e 'type == "object"' >/dev/null 2>&1 \
    || { echo "stage-checks.sh credentials: jira.sh config gave no JSON" >&2; return 2; }
  # Names only, never a value. Jira not configured (no base_url) is not a missing credential.
  missing="$(printf '%s' "$cfg" | jq -c '[select((.base_url // "") != "") | (
      (if .token_present == true then empty else (.token_env // "JIRA_PAT") end),
      (if ((.base_url | test("^https?://[^/]*atlassian\\.net(/|$)")) and ((.auth_email // "") == "")) then "jira_auth_email" else empty end))]')"
  jq -nc --argjson m "$missing" '{missing: $m}'
  [ "$(printf '%s' "$missing" | jq 'length')" -eq 0 ]
}

# scope_run <base>: files of base...HEAD that are not exactly a plan.files path (.doer/ excluded).
# No plan.files array at all (an imported ticket) is not checkable and is skipped, never a stop.
scope_run() {
  need_ticket || return 2
  local base="${1:-}" diff_files outside
  if ! jq -e '(.plan.files | type) == "array"' "$TARGET" >/dev/null 2>&1; then
    echo '{"outside":[],"skipped":"no plan files"}'
    return 0
  fi
  if ! { git rev-parse --verify -q "${base}^{commit}" >/dev/null 2>&1 && git merge-base "$base" HEAD >/dev/null 2>&1; }; then
    echo "stage-checks.sh scope: unusable base '$base'" >&2
    return 2
  fi
  diff_files="$(git -c core.quotePath=false diff --no-renames "$base"...HEAD --name-only -- . ':(exclude).doer/**')" \
    || { echo "stage-checks.sh scope: git diff failed" >&2; return 2; }
  outside="$(printf '%s\n' "$diff_files" | jq -Rnc --slurpfile t "$TARGET" '
    [inputs | select(length > 0)] as $d | ($t[0].plan.files | map(.path)) as $p
    | [$d[] | select(. as $f | ($p | index($f)) == null)]')"
  jq -nc --argjson o "$outside" '{outside: $o}'
  [ "$(printf '%s' "$outside" | jq 'length')" -eq 0 ]
}

# stop_run <reason> [--check N] [--error T] [--detail T] [--base R] [--streak-keys k,k]
# One metadata.sh write sets .stop; only after it succeeds is Jira told. The text of a check whose
# output holds diff lines is never stored or posted (a secrets finding carries the matched value).
stop_run() {
  [ $# -ge 1 ] || usage
  local reason="$1" check="" error="" detail="" base="" keys="" record blocker werr jira_status
  shift
  case "$reason" in
    budget|repeated-failure|credential-missing|scope) ;;
    *) echo "stage-checks.sh stop: unknown reason '$reason'" >&2; return 2 ;;
  esac
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || { echo "stage-checks.sh stop: $1 needs a value" >&2; return 2; }
    case "$1" in
      --check) check="$2" ;;
      --error) error="$2" ;;
      --detail) detail="$2" ;;
      --base) base="$2" ;;
      --streak-keys) keys="$2" ;;
      *) echo "stage-checks.sh stop: unknown option $1" >&2; return 2 ;;
    esac
    shift 2
  done
  need_ticket || return 2
  if [ "$reason" = "scope" ] && [ -z "$base" ]; then
    echo "stage-checks.sh stop: a scope stop needs --base (recheck re-runs scope on it)" >&2
    return 2
  fi
  # The check and every key that reached 3 are looked at: text of a diff-line check never goes out.
  case "$check,$keys," in
    *secrets,*|*ac-leak,*|*weakened-tests,*)
      [ -z "$error" ] || error="withheld: diff text"
      [ -z "$detail" ] || detail="withheld: diff text" ;;
  esac
  error="${error:0:500}"
  detail="${detail:0:500}"
  record="$("$COST_SH" record "$TICKET_ID" $FILE_FLAG 2>/dev/null || true)"
  printf '%s' "$record" | jq -e 'type == "object"' >/dev/null 2>&1 || record="$UNKNOWN_COST"
  blocker="$(jq -nc --arg reason "$reason" --arg check "$check" --arg error "$error" --arg detail "$detail" \
    --arg base "$base" --arg keys "$keys" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson rec "$record" "$SPENT_DEF"'
    def nul: if . == "" then null else . end;
    {reason: $reason, check_or_credential: ($check | nul), last_error: ($error | nul), detail: ($detail | nul),
     base: ($base | nul), cost_usd: ($rec | spent),
     cost_reason: ($rec.reason // null), streak_keys: ($keys | if . == "" then [] else split(",") end), stopped_at: $at}')"
  if ! werr="$("$HERE/metadata.sh" write "$TICKET_ID" '.stop = $blocker' --argjson blocker "$blocker" $FILE_FLAG 2>&1)"; then
    printf '%s\n' "$werr" >&2
    return 2
  fi
  jira_status="$(stop_jira "$blocker")"
  jq -nc --argjson b "$blocker" --arg j "$jira_status" '{blocker: $b, jira: $j}'
}

# stop_jira <blocker-json>: posts the stored blocker as a Jira comment, prints commented, failed or
# "skipped: <why>". The ticket's own criterion ("when Jira is configured") authorizes the automatic post.
stop_jira() {
  local blocker="$1" cfg base_url source_id source_url expected body_file
  [ "$(jq -r '(.intake.tracker.kind // "") | ascii_downcase' "$TARGET")" = "jira" ] || { echo "skipped: ticket is not tracked in Jira"; return 0; }
  cfg="$("$JIRA_SH" config 2>/dev/null)" || cfg=""
  [ "$(printf '%s' "$cfg" | jq -r '.comments' 2>/dev/null || true)" != "false" ] || { echo "skipped: Jira comments are off"; return 0; }
  base_url="$(printf '%s' "$cfg" | jq -r '.base_url // ""' 2>/dev/null || true)"
  [ -n "$base_url" ] || { echo "skipped: Jira is not configured"; return 0; }
  [ "$(printf '%s' "$cfg" | jq -r '.token_present')" = "true" ] || { echo "skipped: Jira token is missing"; return 0; }
  if printf '%s' "$base_url" | grep -qE '^https?://[^/]*atlassian\.net(/|$)' \
     && [ -z "$(printf '%s' "$cfg" | jq -r '.auth_email // ""')" ]; then
    echo "skipped: jira_auth_email is missing"; return 0
  fi
  source_id="$(jq -r '.intake.tracker.source_id // .ticket_id // ""' "$TARGET")"
  source_url="$(jq -r '.intake.tracker.source_url // ""' "$TARGET")"
  expected="${base_url%/}/browse/${source_id}"
  if [ -n "$source_url" ] && [ "$source_url" != "$expected" ]; then
    echo "skipped: the ticket url is not on the configured Jira"; return 0
  fi
  body_file="./.doer/tickets/${TICKET_ID}/stop-comment.txt"
  printf '%s' "$blocker" | jq -r '"Doer stopped " + $id + ": " + .reason
    + (if .check_or_credential then "\nCheck or credential: " + .check_or_credential else "" end)
    + (if .detail then "\nDetail: " + .detail else "" end)
    + (if .last_error then "\nLast error: " + .last_error else "" end)
    + "\nCost so far: " + (if .cost_usd == null then "unknown (" + (.cost_reason // "no reason") + ")" else "USD " + (.cost_usd | tostring) end)' \
    --arg id "$TICKET_ID" > "$body_file"
  if "$JIRA_SH" comment "$source_id" "$body_file" >/dev/null 2>&1; then echo "commented"; else echo "failed"; fi
  rm -f "$body_file"
}

# recheck_run: clears .stop when the cause no longer holds. A repeated-failure stop has no re-run
# (the next gate run counts again) and resets only the gates of its keys.
recheck_run() {
  need_ticket || return 2
  local stop reason rc=0 reset=false
  stop="$(jq -c '.stop // null' "$TARGET")"
  if [ "$stop" = "null" ]; then echo '{"stop":null,"cleared":false}'; return 0; fi
  reason="$(printf '%s' "$stop" | jq -r '.reason')"
  case "$reason" in
    budget) budget_run >/dev/null || rc=$? ;;
    credential-missing) credentials_run >/dev/null || rc=$? ;;
    scope) scope_run "$(printf '%s' "$stop" | jq -r '.base // ""')" >/dev/null || rc=$? ;;
    repeated-failure) reset=true ;;
    *) echo "stage-checks.sh recheck: unknown stop reason '$reason'" >&2; rc=2 ;;
  esac
  [ "$rc" -ne 2 ] || return 2
  if [ "$rc" -eq 1 ]; then
    jq -nc --argjson s "$stop" '{stop: $s, cleared: false}'
    return 1
  fi
  "$HERE/metadata.sh" write "$TICKET_ID" '
    (if $reset then ((.stop.streak_keys // []) | map(split(":")[0])) else [] end) as $g
    | (if (.run.streaks | type) == "object"
       then .run.streaks |= with_entries((.key | split(":")[0]) as $gate | if ($g | index($gate)) != null then .value = 0 else . end)
       else . end)
    | del(.stop)' --argjson reset "$reset" $FILE_FLAG >/dev/null || return 2
  echo '{"stop":null,"cleared":true}'
}

# options_run: the run options of a ticket, resolved in this one place (lib/state.md, "Run options").
options_run() {
  need_ticket || return 2
  local commit_message skip_rules skip_config stage skip="[]" by="null" gate_lock is_gate
  commit_message="$(rule_value commit_message)"
  case "$commit_message" in
    single|choose) ;;
    *)
      [ -z "$commit_message" ] || echo "stage-checks.sh options: warning: unknown commit_message '$commit_message'" >&2
      commit_message="$(jq -r 'if .no_pr == true then "single" else "choose" end' "$TARGET")" ;;
  esac
  skip_rules="$(rule_value skip_stages | grep -oE '[0-9]+' || true)"
  skip_config="$( { jq -r '.skip_stages // [] | .[]' "$CONFIG_FILE" 2>/dev/null || true; "$HERE/preferences.sh" get-skip-stages | tr ' ' '\n'; } | grep -E '^[0-9]+$' || true)"
  for stage in $skip_rules $skip_config; do
    [ "$stage" = 4 ] || echo "stage-checks.sh options: warning: only Stage 4 can be skipped, ignored $stage" >&2
  done
  if printf '%s\n' "$skip_rules" | grep -qx 4; then skip="[4]" by='"run-rules"'
  elif printf '%s\n' "$skip_config" | grep -qx 4; then skip="[4]" by='"config"'; fi
  gate_lock="$(rule_value gate_lock)"
  is_gate=false
  [ "$(rule_value pre_review_is_gate)" != true ] || is_gate=true
  local plan_mode lines lessons no_pr
  no_pr="$(jq -r '.no_pr == true' "$TARGET")"
  plan_mode="$(plan_mode_rule)" || return 2
  case "$plan_mode" in
    native|file) ;;
    *) [ -z "$plan_mode" ] || echo "stage-checks.sh options: warning: unknown plan_mode '$plan_mode'" >&2
       plan_mode=native; [ "$no_pr" != true ] || plan_mode=file ;;
  esac
  lines="$(rule_value review_skip_lines)"
  case "$lines" in
    ''|*[!0-9]*) [ -z "$lines" ] || echo "stage-checks.sh options: warning: unknown review_skip_lines '$lines'" >&2
                 lines=0; [ "$no_pr" != true ] || lines=40 ;;
  esac
  lessons=ask
  [ "$(rule_value lessons)" != skip ] || lessons=skip
  local tester tester_config shadow unattended planner
  planner="$(plan_model_rule)" || return 2
  tester="$(option_value device_tester)"
  tester_config="$(option_value device_tester_app_config)"
  shadow=false; [ "$(option_value device_tester_shadow)" != true ] || shadow=true
  unattended=false; [ "$(option_value unattended)" != true ] || unattended=true
  jq -nc --arg cm "$commit_message" --arg pm "$plan_mode" --arg lines "$lines" --arg lessons "$lessons" \
    --argjson skip "$skip" --argjson by "$by" --arg lock "$gate_lock" --argjson gate "$is_gate" \
    --arg tester "$tester" --arg tester_config "$tester_config" --argjson shadow "$shadow" --argjson unattended "$unattended" --arg planner "$planner" \
    '{commit_message: $cm, plan_mode: $pm, review_skip_lines: ($lines | tonumber), lessons: $lessons, skip_stages: $skip,
      skip_by: $by, gate_lock: (if $lock == "" then null else $lock end), pre_review_is_gate: $gate,
      device_tester: (if $tester == "" then null else {command: $tester, app_config: (if $tester_config == "" then null else $tester_config end)} end),
      device_tester_shadow: $shadow, unattended: $unattended, plan_model: $planner}'
}

# The run rule plan_mode, or file when the engine has no plan mode.
plan_mode_rule() {
  local ENGINE_ENV ENGINE_PLAN_MODE
  ENGINE_ENV="$("$HERE/engine.py" env)" || return 2
  eval "$ENGINE_ENV"
  if [ "$ENGINE_PLAN_MODE" = file ]; then echo file; else rule_value plan_mode; fi
}

# The run rule plan_model, lower case: the model that must write the plan, or any.
plan_model_rule() {
  local wanted
  wanted="$(rule_value plan_model | tr '[:upper:]' '[:lower:]')"
  if [ -z "$wanted" ]; then
    local ENGINE_ENV ENGINE_PLAN_MODEL
    ENGINE_ENV="$("$HERE/engine.py" env)" || return 2
    eval "$ENGINE_ENV"
    wanted="${ENGINE_PLAN_MODEL:-any}"
  fi
  printf '%s\n' "$wanted"
}

# plan_model_run: the plan was written by plan_model (plan-model.py reads the transcripts). Doer
# takes the plan mode from the options; bugfix has a plan file exactly when plan.md exists.
# With the run rule line plan_mode: native both keep the approved plan in plan.md.
plan_model_run() {
  need_ticket || return 2
  local wanted rule mode plan model rc=0 how=(native)
  wanted="$(plan_model_rule)" || return 2
  rule="$(plan_mode_rule)" || return 2
  plan="./.doer/tickets/${TICKET_ID}/plan.md"
  # The native path of the skills reads exit 0 as "a plan is already approved".
  if [ "$rule" = file ] && [ "$(rule_value plan_mode)" = native ] && [ ! -f "$plan" ]; then
    echo "stage-checks.sh plan-model: no plan mode here: the planning model writes plan-draft.md in the ticket folder, run the crosscheck on it, and save it unchanged as plan.md only after the approval" >&2
    return 1
  fi
  [ "$wanted" != any ] || [ "$rule" = native ] || return 0
  if [ "$rule" = native ]; then
    how=(native "$plan")
  elif [ -n "$FILE_FLAG" ]; then
    [ ! -f "$plan" ] || how=(file "$plan")
  else
    mode="$(options_run | jq -r '.plan_mode')" || return 2
    [ "$mode" != file ] || how=(file "$plan")
  fi
  model="$("$HERE/plan-model.py" "$TARGET" "$wanted" "${how[@]}")" || rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  [ "$wanted" != any ] || return 0
  "$HERE/metadata.sh" write "$TICKET_ID" '.plan_model = $m' --arg m "$model" $FILE_FLAG >/dev/null || return 2
  jq -nc --arg m "$model" '{plan_model: $m}'
}

# option_value <key>: run-rules, then .doer/config.json, then the global preferences (first non-empty wins).
option_value() {
  local value
  value="$(rule_value "$1")"
  [ -n "$value" ] || value="$(jq -r --arg k "$1" '.[$k] | if type == "string" or type == "boolean" then tostring else empty end' "$CONFIG_FILE" 2>/dev/null || true)"
  [ -n "$value" ] || value="$("$HERE/preferences.sh" get-key "$1")"
  printf '%s\n' "$value"
}

# review_size_run <base>: whether the diff is small enough to skip the Stage 3 reviewer.
review_size_run() {
  need_ticket || return 2
  local base="${1:-}" options numstat
  git merge-base "$base" HEAD >/dev/null 2>&1 || { echo "stage-checks.sh review-size: unusable base '$base'" >&2; return 2; }
  options="$(options_run)" || return 2
  numstat="$(git diff --numstat --no-renames "$base"...HEAD -- . ':(exclude).doer/**')" \
    || { echo "stage-checks.sh review-size: git diff failed" >&2; return 2; }
  # A binary file reports "-": its size is unknown, so the reviewer runs.
  printf '%s\n' "$numstat" | jq -Rnc --argjson limit "$(printf '%s' "$options" | jq '.review_skip_lines')" '
    [inputs | select(length > 0) | split("\t")] as $rows
    | (any($rows[]; .[0] == "-")) as $binary
    | ([$rows[] | (.[0] | tonumber? // 0) + (.[1] | tonumber? // 0)] | add // 0) as $lines
    | {diff_lines: $lines, limit: $limit, skip: ($limit > 0 and ($binary | not) and $lines < $limit)}'
}

# transition_run <gate> [--base R] [--failed k,k] [--missing k,k] [--error T] [--detail T] [--result F]:
# recheck, budget, credentials, streak, scope, then at most one stop, in one call. --result takes the
# JSON of pre-review and derives the failed and missing keys from it, and the stored error from the
# chosen key only. Gate "entry" also records a configured Stage 4 skip. Exit 0 clear, 1 stopped, 2.
transition_run() {
  local gate="${1:-}" base="" failed="" missing="" error="" detail="" result="" out rc
  local budget_out="" budget_rc=0 cred_out="" cred_rc=0 streak_out="" streak_rc=0 scope_out="" scope_rc=0 check keys
  case "$gate" in entry|plan|suite|pre-review) ;; *) usage ;; esac
  shift
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || { echo "stage-checks.sh transition: $1 needs a value" >&2; return 2; }
    case "$1" in
      --base) base="$2" ;;
      --failed) failed="$2" ;;
      --missing) missing="$2" ;;
      --error) error="$2" ;;
      --detail) detail="$2" ;;
      --result) result="$2" ;;
      *) echo "stage-checks.sh transition: unknown option $1" >&2; return 2 ;;
    esac
    shift 2
  done
  need_ticket || return 2
  if [ -n "$result" ]; then
    jq -e '(.blockers | type) == "array" and (.missing | type) == "array"' "$result" >/dev/null 2>&1 \
      || { echo "stage-checks.sh transition: $result is not a pre-review result" >&2; return 2; }
    failed="$(jq -r '[.blockers[].kind | "pre-review:" + .] | unique | join(",")' "$result")"
    missing="$(jq -r '[.missing[] | {test_command: "tests", lint_command: "lint", typecheck_command: "typecheck"}[.] // empty
      | "pre-review:" + .] | join(",")' "$result")"
  fi

  rc=0; out="$(recheck_run)" || rc=$?
  [ "$rc" -ne 2 ] || return 2
  if [ "$rc" -eq 1 ]; then printf '%s' "$out" | jq -c '{stop: .stop}'; return 1; fi
  budget_out="$(budget_run)" || budget_rc=$?
  cred_out="$(credentials_run)" || cred_rc=$?
  # Every gate run counts, a clean one too (it resets the streak); entry is not a gate run.
  if [ "$gate" != entry ]; then streak_out="$(streak_run "$gate" --failed "$failed" --missing "$missing")" || streak_rc=$?; fi
  if [ -n "$base" ]; then scope_out="$(scope_run "$base")" || scope_rc=$?; fi
  [ "$budget_rc" -ne 2 ] && [ "$cred_rc" -ne 2 ] && [ "$streak_rc" -ne 2 ] && [ "$scope_rc" -ne 2 ] || return 2

  set --
  if [ "$budget_rc" -eq 1 ]; then
    set -- budget --check "$(printf '%s' "$budget_out" | jq -r '.hit[0].limit')"
  elif [ "$cred_rc" -eq 1 ]; then
    set -- credential-missing --check "$(printf '%s' "$cred_out" | jq -r '.missing[0]')"
  elif [ "$scope_rc" -eq 1 ]; then
    set -- scope --check scope --base "$base" --detail "$(printf '%s' "$scope_out" | jq -r '.outside | join(", ")')"
  elif [ "$streak_rc" -eq 1 ]; then
    check="$(printf '%s' "$streak_out" | jq -r '.stop[0].check')"
    keys="$(printf '%s' "$streak_out" | jq -r '[.stop[].check] | join(",")')"
    [ -z "$result" ] || error="$(jq -r --arg k "$check" '[.blockers[] | select("pre-review:" + .kind == $k) | .detail] | join("; ")' "$result")"
    set -- repeated-failure --check "$check" --streak-keys "$keys" --error "$error" --detail "$detail"
  fi
  if [ $# -gt 0 ]; then
    out="$(stop_run "$@")" || return 2
    printf '%s' "$out" | jq -c '{stop: .blocker, jira: .jira}'
    return 1
  fi

  if [ "$gate" = entry ] && jq -e '.current_stage == 4 and ((.stages["4"].status // "pending") == "pending")' "$TARGET" >/dev/null 2>&1; then
    out="$(options_run)" || return 2
    if printf '%s' "$out" | jq -e '.skip_stages | index(4) != null' >/dev/null; then
      # A configured skip with the shadow tester on waits for its record (device-tester.sh shadow or shadow-missing).
      if printf '%s' "$out" | jq -e '.device_tester != null and .device_tester_shadow == true' >/dev/null; then
        # shadow-missing owns the rule: 0 is a record (kept or not_applicable), 1 means the tester has to run or its result is not recorded.
        local missing=0
        "$HERE/device-tester.sh" shadow-missing "$TICKET_ID" >/dev/null 2>&1 || missing=$?
        case "$missing" in
          0) ;;
          1) echo '{"stop":null,"shadow_pending":true}'; return 0 ;;
          *) return 2 ;;
        esac
      fi
      "$HERE/metadata.sh" skip-stage4 "$TICKET_ID" --by "$(printf '%s' "$out" | jq -r '.skip_by')" >/dev/null || return 2
      echo '{"stop":null,"skipped_stage":4}'
      return 0
    fi
  fi
  echo '{"stop":null}'
}

case "$CMD" in
  options) hs_rc=0; options_run || hs_rc=$?; exit "$hs_rc" ;;
  transition) hs_rc=0; transition_run "$@" || hs_rc=$?; exit "$hs_rc" ;;
  review-size) hs_rc=0; review_size_run "${1:-}" || hs_rc=$?; exit "$hs_rc" ;;
  budget) hs_rc=0; budget_run || hs_rc=$?; exit "$hs_rc" ;;
  streak) hs_rc=0; streak_run "$@" || hs_rc=$?; exit "$hs_rc" ;;
  credentials) hs_rc=0; credentials_run || hs_rc=$?; exit "$hs_rc" ;;
  scope) hs_rc=0; scope_run "${1:-}" || hs_rc=$?; exit "$hs_rc" ;;
  stop) hs_rc=0; stop_run "$@" || hs_rc=$?; exit "$hs_rc" ;;
  recheck) hs_rc=0; recheck_run || hs_rc=$?; exit "$hs_rc" ;;
  plan-model)
    # Bugfix only: its state wins over a metadata.json in the same folder.
    if [ -f "./.doer/tickets/${TICKET_ID}/bugfix.json" ]; then
      TARGET="./.doer/tickets/${TICKET_ID}/bugfix.json"
      FILE_FLAG="--file bugfix.json"
    fi
    hs_rc=0; plan_model_run || hs_rc=$?; exit "$hs_rc" ;;
  plan)
    PLAN_FILE="-"
    if [ "${1:-}" = "--plan" ]; then
      [ $# -ge 2 ] || usage
      PLAN_FILE="$2"
    fi
    [ -f "$TARGET" ] || { echo "stage-checks.sh: $TARGET does not exist" >&2; exit 2; }
    if [ "$PLAN_FILE" = "-" ]; then
      PLAN_JSON="$(cat)"
    else
      [ -f "$PLAN_FILE" ] || { echo "stage-checks.sh: plan file not found: $PLAN_FILE" >&2; exit 2; }
      PLAN_JSON="$(cat "$PLAN_FILE")"
    fi
    printf '%s' "$PLAN_JSON" | jq . > /dev/null || { echo "stage-checks.sh: plan is not valid JSON" >&2; exit 2; }

    # Files: every "edit"|"delete" path exists; every "new" path does not.
    # One compact JSON object per line, not @tsv: bash's `read` treats tab as
    # "IFS whitespace" and collapses consecutive delimiters REGARDLESS of what
    # IFS is set to, so an empty field (a null .check, below) silently shifts
    # every field after it. jq -c sidesteps that class of bug entirely.
    FILES_MISSING="[]"
    FILES_UNEXPECTED="[]"
    while IFS= read -r ROW; do
      [ -n "$ROW" ] || continue
      PLAN_PATH="$(printf '%s' "$ROW" | jq -r '.path')"
      CHANGE="$(printf '%s' "$ROW" | jq -r '.change')"
      case "$CHANGE" in
        edit|delete)
          [ -e "$PLAN_PATH" ] || FILES_MISSING="$(printf '%s' "$FILES_MISSING" | jq --arg p "$PLAN_PATH" '. + [$p]')"
          ;;
        new)
          [ ! -e "$PLAN_PATH" ] || FILES_UNEXPECTED="$(printf '%s' "$FILES_UNEXPECTED" | jq --arg p "$PLAN_PATH" '. + [$p]')"
          ;;
      esac
    done < <(printf '%s' "$PLAN_JSON" | jq -c '(.files // [])[]')

    # Coverage: every AC-N in metadata.ac.in_scope appears in some tests[].covers.
    IN_SCOPE_ACS="$(jq -r '(.ac.in_scope // [])[] | capture("^(?<id>AC-[0-9]+)").id' "$TARGET" 2>/dev/null || true)"
    COVERED_ACS="$(printf '%s' "$PLAN_JSON" | jq -r '[(.tests // [])[].covers[]?] | unique[]' 2>/dev/null || true)"
    AC_UNCOVERED="[]"
    if [ -n "$IN_SCOPE_ACS" ]; then
      while IFS= read -r AC; do
        [ -n "$AC" ] || continue
        printf '%s\n' "$COVERED_ACS" | grep -qFx "$AC" || AC_UNCOVERED="$(printf '%s' "$AC_UNCOVERED" | jq --arg a "$AC" '. + [$a]')"
      done <<< "$IN_SCOPE_ACS"
    fi

    # Assumptions: run every non-null check from the repo root, 10s timeout each.
    ASSUMPTIONS="[]"
    while IFS= read -r ROW; do
      [ -n "$ROW" ] || continue
      AID="$(printf '%s' "$ROW" | jq -r '.id')"
      CHECK="$(printf '%s' "$ROW" | jq -r '.check // ""')"
      RISK="$(printf '%s' "$ROW" | jq -r '.risk')"
      if [ -z "$CHECK" ]; then
        ASSUMPTIONS="$(printf '%s' "$ASSUMPTIONS" | jq --arg id "$AID" --arg risk "$RISK" '. + [{id: $id, result: "skipped", risk: $risk}]')"
        continue
      fi
      if run_with_timeout 10 "$CHECK" >/dev/null 2>&1; then
        RESULT="pass"
      else
        RESULT="fail"
      fi
      ASSUMPTIONS="$(printf '%s' "$ASSUMPTIONS" | jq --arg id "$AID" --arg r "$RESULT" --arg risk "$RISK" '. + [{id: $id, result: $r, risk: $risk}]')"
    done < <(printf '%s' "$PLAN_JSON" | jq -c '(.assumptions // [])[]')

    RESULT_JSON="$(jq -n --argjson fm "$FILES_MISSING" --argjson fu "$FILES_UNEXPECTED" \
      --argjson au "$AC_UNCOVERED" --argjson asm "$ASSUMPTIONS" \
      '{files_missing: $fm, files_unexpected: $fu, ac_uncovered: $au, assumptions: $asm}')"
    printf '%s\n' "$RESULT_JSON"

    HIGH_FAIL="$(printf '%s' "$RESULT_JSON" | jq '[.assumptions[] | select(.result == "fail" and .risk == "high")] | length')"
    EMPTY_OK="$(printf '%s' "$RESULT_JSON" | jq '(.files_missing | length) == 0 and (.files_unexpected | length) == 0 and (.ac_uncovered | length) == 0')"
    author_rc=0
    plan_model_run >/dev/null || author_rc=$?
    [ "$author_rc" -ne 2 ] || exit 2
    [ "$author_rc" -eq 0 ] && [ "$EMPTY_OK" = "true" ] && [ "$HIGH_FAIL" -eq 0 ]
    ;;

  pre-review)
    [ $# -ge 1 ] || usage
    BASE="$1"
    [ -f "$TARGET" ] || { echo "stage-checks.sh: $TARGET does not exist" >&2; exit 2; }
    # A base that does not resolve is not something a fixer can fix: stop here
    # (exit 2) before running any command, never report a clean or partial result.
    if ! { git rev-parse --verify -q "${BASE}^{commit}" >/dev/null 2>&1 \
           && git merge-base "$BASE" HEAD >/dev/null 2>&1; }; then
      echo "stage-checks.sh pre-review: unusable base '$BASE'" >&2
      exit 2
    fi

    BLOCKERS="[]"
    INFO="[]"
    MISSING="[]"

    # run_gate <kind> <label> <metadata key>: a failed command is a BLOCKER of that kind. When a
    # toolchain binary it uses is not on PATH (any non-zero exit, a missing cargo component does not
    # exit 127), the detail names the tool and its install hint instead of the generic text.
    run_gate() {
      local command_text gate_rc=0 missing_rc=0 missing_out lock
      command_text="$(jq -r --arg k "$3" '.[$k] // empty' "$TARGET")"
      if [ -z "$command_text" ]; then
        MISSING="$(printf '%s' "$MISSING" | jq --arg k "$3" '. + [$k]')"
        return 0
      fi
      lock=""
      [ "$1" != tests ] || lock="$(rule_value gate_lock)"
      if [ -n "$lock" ]; then
        # The command is an argument of the lock, so its quotes survive. 75 is the lock giving up:
        # the tests never ran, which is not a test failure.
        sh -c "$lock \"\$@\"" _ sh -c "$command_text" >/dev/null 2>&1 || gate_rc=$?
        [ "$gate_rc" -ne 75 ] || { echo "stage-checks.sh pre-review: the gate lock gave up waiting" >&2; exit 2; }
      else
        sh -c "$command_text" >/dev/null 2>&1 || gate_rc=$?
      fi
      [ "$gate_rc" -ne 0 ] || return 0
      missing_out="$("$HERE/stack-detect.sh" missing "$command_text" 2>/dev/null)" || missing_rc=$?
      if [ "$missing_rc" -eq 1 ] && [ -n "$missing_out" ]; then
        missing_out="tool missing: $(printf '%s' "$missing_out" | paste -sd ';' - | sed 's/;/; /g')"
      else
        missing_out="$2 command failed"
      fi
      BLOCKERS="$(printf '%s' "$BLOCKERS" | jq --arg k "$1" --arg d "$missing_out" '. + [{kind: $k, detail: $d}]')"
    }
    run_gate tests test test_command
    run_gate lint lint lint_command
    run_gate typecheck typecheck typecheck_command

    # --no-renames so a renamed test shows both old and new paths against plan.files.
    DIFF_FILES="$(git -c core.quotePath=false diff --no-renames "$BASE"...HEAD --name-only -- . ':(exclude).doer/**')" || {
      echo "stage-checks.sh pre-review: git diff failed" >&2; exit 2; }
    PLAN_FILES="$(jq -r '(.plan.files // [])[].path' "$TARGET" 2>/dev/null || true)"
    if [ -n "$PLAN_FILES" ]; then
      while IFS= read -r PF; do
        [ -n "$PF" ] || continue
        printf '%s\n' "$DIFF_FILES" | grep -qFx "$PF" \
          || BLOCKERS="$(printf '%s' "$BLOCKERS" | jq --arg p "$PF" '. + [{kind: "scope", detail: ("plan file not touched: " + $p)}]')"
      done <<< "$PLAN_FILES"
    fi
    if [ -n "$DIFF_FILES" ]; then
      while IFS= read -r DF; do
        [ -n "$DF" ] || continue
        printf '%s\n' "$PLAN_FILES" | grep -qFx "$DF" \
          || INFO="$(printf '%s' "$INFO" | jq --arg p "$DF" '. + [{kind: "scope", detail: ("touched outside the plan: " + $p)}]')"
      done <<< "$DIFF_FILES"
    fi

    # Exit 1 means "found something" (a BLOCKER); any higher exit is a failed check and stops the stage.
    SECRETS_RC=0
    SECRETS_OUT="$("$HERE/git-checks.sh" secrets "$BASE" 2>/dev/null)" || SECRETS_RC=$?
    [ "$SECRETS_RC" -le 1 ] || { echo "stage-checks.sh pre-review: the secrets check failed" >&2; exit 2; }
    if [ -n "$SECRETS_OUT" ]; then
      BLOCKERS="$(printf '%s' "$BLOCKERS" | jq --arg d "$SECRETS_OUT" '. + [{kind: "secrets", detail: $d}]')"
    fi

    ACLEAK_RC=0
    ACLEAK_OUT="$("$HERE/git-checks.sh" ac-leak "$BASE" 2>/dev/null)" || ACLEAK_RC=$?
    [ "$ACLEAK_RC" -le 1 ] || { echo "stage-checks.sh pre-review: the ac-leak check failed" >&2; exit 2; }
    if [ -n "$ACLEAK_OUT" ]; then
      BLOCKERS="$(printf '%s' "$BLOCKERS" | jq --arg d "$ACLEAK_OUT" '. + [{kind: "ac-leak", detail: $d}]')"
    fi

    # Any exit other than 0/1 means the check itself failed: stop the stage, never report "clean".
    WEAK_RC=0
    WEAK_OUT="$("$HERE/git-checks.sh" weakened-tests "$BASE" 2>/dev/null)" || WEAK_RC=$?
    [ "$WEAK_RC" -le 1 ] || { echo "stage-checks.sh pre-review: the weakened-tests check failed" >&2; exit 2; }
    if [ -n "$WEAK_OUT" ]; then
      # A removal is excused only by recorded {path, line_text, reason} entries, matched by
      # count per (path, line_text); a file is excused once they cover its assertion deficit.
      # Heredoc keeps the single quotes of the shell command inside the jq program intact.
      WEAK_JQ="$(cat <<'JQ'
        def trim: gsub("^\\s+|\\s+$"; "");
        def q: "'" + gsub("'"; "'\\''") + "'";
        ($just | map(select(type == "object" and (.path | type) == "string" and (.line_text | type) == "string" and (.reason | type) == "string")
                     | {path, line_text: (.line_text | trim), reason: (.reason | trim)}
                     | select(.line_text != "" and .reason != ""))) as $J
        | def covered($g): ($g | group_by(.text)
              | map(. as $same | [($same | length),
                    ([$J[] | select(.path == $same[0].file and .line_text == $same[0].text)] | length)] | min)
              | add // 0) >= $g[0].deficit;
          def reason($f): ([$J[] | select(.path == $f.file and .line_text == $f.text)][0]
                           // [$J[] | select(.path == $f.file)][0]).reason;
          def cmd($f): "\"${DOER_ROOT}/lib/helpers/metadata.sh\" write " + $id + $ff
              + " '.test_weakening_justifications = ((.test_weakening_justifications // []) + [{path: $p, line_text: $t, reason: $r}])'"
              + " --arg p " + ($f.file | q) + " --arg t " + ($f.text | q) + " --arg r '<why>'";
          def head($f): $f.kind + " " + $f.file + ":" + $f.line + " " + $f.text;
        [split("\n")[] | select(length > 0) | split("\t")
         | {kind: .[0], file: .[1], line: .[2], text: .[3], deficit: (.[4] | tonumber)}] as $F
        | ($F | map(select(.kind == "removed-assertion" or .kind == "block-commented"))
              | group_by([.kind, .file]) | map(select(covered(.))) | add // []) as $ok
        | {blockers: [$F[] | . as $f
              | select(.kind == "disabled"
                       or (.kind == "deleted-test" and ($dels | index($f.file) | not))
                       or ((.kind == "removed-assertion" or .kind == "block-commented")
                           and ($ok | index($f) | not)))
              | {kind: "weakened-tests",
                 detail: (head($f) + (if .kind == "disabled" or .kind == "deleted-test" then ""
                    else " | several findings in one write: filter '.test_weakening_justifications = ((.test_weakening_justifications // []) + $j)' with --argjson j '<array of {path,line_text,reason}>' | this one: " + cmd($f) end))}],
           info: [$ok[] | . as $f | {kind: "weakened-tests", detail: (head($f) + " (justified: " + reason($f) + ")")}]}
JQ
)"
      WEAK_JSON="$(printf '%s\n' "$WEAK_OUT" | jq -R -s -c \
        --arg id "$TICKET_ID" --arg ff "${FILE_FLAG:+ $FILE_FLAG}" \
        --argjson just "$(jq -c 'if (.test_weakening_justifications | type) == "array" then .test_weakening_justifications else [] end' "$TARGET")" \
        --argjson dels "$(jq -c '[(.plan.files // [])[] | select(.change == "delete") | .path]' "$TARGET")" \
        "$WEAK_JQ")"
      BLOCKERS="$(jq -n -c --argjson a "$BLOCKERS" --argjson w "$WEAK_JSON" '$a + $w.blockers')"
      INFO="$(jq -n -c --argjson a "$INFO" --argjson w "$WEAK_JSON" '$a + $w.info')"
    fi

    RESULT_JSON="$(jq -n --argjson b "$BLOCKERS" --argjson i "$INFO" --argjson m "$MISSING" \
      '{blockers: $b, info: $i, missing: $m}')"
    printf '%s\n' "$RESULT_JSON"
    [ "$(printf '%s' "$BLOCKERS" | jq 'length')" -eq 0 ]
    ;;

  *)
    usage
    ;;
esac
