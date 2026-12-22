# shellcheck shell=bash
# Plan author gate (DOER-26): stage-checks.sh plan / plan-model over invented fixture transcripts.
# Sourced by tests/helpers.sh (needs assert_eq, REPO_ROOT, TMPDIR_TEST, STAGE_CHECKS_SH).

PM_OPUS=claude-opus-9-9
PM_SONNET=claude-sonnet-9-9
PM_SAVED_CONFIG="${CLAUDE_CONFIG_DIR-}"
PM_SAVED_SESSION="${CLAUDE_CODE_SESSION_ID-}"
export CLAUDE_CONFIG_DIR CLAUDE_CODE_SESSION_ID

# pm_new <name>: a fresh project, config dir and session with one doer ticket PM-1 in file mode.
pm_new() {
  PM_DIR="$TMPDIR_TEST/plan-model/$1"
  CLAUDE_CONFIG_DIR="$PM_DIR/config"
  CLAUDE_CODE_SESSION_ID="pm-$1"
  PM_MAIN="$CLAUDE_CONFIG_DIR/projects/p/$CLAUDE_CODE_SESSION_ID.jsonl"
  PM_SUB="$CLAUDE_CONFIG_DIR/projects/p/$CLAUDE_CODE_SESSION_ID/subagents/agent-a.jsonl"
  mkdir -p "$PM_DIR/.doer/tickets/PM-1" "${PM_SUB%/*}"
  cd "$PM_DIR" || exit 1
  PM_PLAN="$PM_DIR/.doer/tickets/PM-1/plan.md"
  PM_N=0
  : > "$PM_MAIN"
  echo '{"no_pr":true,"created_at":"2030-01-01T00:00:00Z","ac":{"in_scope":[]}}' > .doer/tickets/PM-1/metadata.json
}

# pm_call <file> <model> <tool> <input json> [is_error]: one tool call and its result, a second apart.
pm_call() {
  PM_N=$((PM_N + 1))
  local ts
  ts="$(printf '2030-01-02T00:%02d:00.000Z' "$PM_N")"
  jq -nc --arg ts "$ts" --arg m "$2" --arg id "t$PM_N" --arg n "$3" --argjson in "$4" \
    '{type:"assistant",timestamp:$ts,message:{model:$m,content:[{type:"tool_use",id:$id,name:$n,input:$in}]}}' >> "$1"
  jq -nc --arg ts "$ts" --arg id "t$PM_N" --argjson err "${5:-false}" \
    '{type:"user",timestamp:$ts,message:{content:[{type:"tool_result",tool_use_id:$id,is_error:$err}]}}' >> "$1"
}
pm_write() { # pm_write <file> <model> <path> <content> [is_error]
  pm_call "$1" "$2" Write "$(jq -nc --arg p "$3" --arg c "$4" '{file_path:$p,content:$c}')" "${5:-false}"
}
pm_edit() { # pm_edit <file> <model> <path> <old> <new>
  pm_call "$1" "$2" Edit "$(jq -nc --arg p "$3" --arg o "$4" --arg n "$5" '{file_path:$p,old_string:$o,new_string:$n}')"
}
pm_mode() { printf '{"type":"permission-mode","permissionMode":"%s"}\n' "$1" >> "$PM_MAIN"; }
pm_approve() { # pm_approve <model> <plan path> [approved text] [edited]: an approved ExitPlanMode with the empty input some versions send
  pm_call "$PM_MAIN" "$1" ExitPlanMode '{}'
  jq -c --arg p "$2" --arg id "t$PM_N" --arg text "${3:-}" --argjson edited "${4:-false}" \
    'if .type == "user" and .message.content[0].tool_use_id == $id
     then .toolUseResult = ({filePath:$p} + (if $text == "" then {} else {plan:$text} end) + (if $edited then {planWasEdited:true} else {} end))
     else . end' \
    "$PM_MAIN" > "$PM_MAIN.tmp" && mv "$PM_MAIN.tmp" "$PM_MAIN"
}
# pm_run <cmd>: the gate on PM-1; PM_RC, PM_OUT, PM_ERR.
pm_run() {
  PM_RC=0
  if [ "$1" = plan ]; then
    PM_OUT="$(echo "${PM_PLAN_JSON:-{\}}" | "$STAGE_CHECKS_SH" plan PM-1 2>"$PM_DIR/err")" || PM_RC=$?
  else
    PM_OUT="$("$STAGE_CHECKS_SH" "$1" PM-1 2>"$PM_DIR/err")" || PM_RC=$?
  fi
  PM_ERR="$(cat "$PM_DIR/err")"
}
pm_recorded() { jq -r '.plan_model // "none"' ".doer/tickets/PM-1/${1:-metadata}.json"; }
pm_says() { case "$PM_ERR" in *"$1"*) echo yes ;; *) echo "$PM_ERR" ;; esac; }

pm_new opus-subagent
printf 'plan v1\n' > "$PM_PLAN"
pm_write "$PM_SUB" "$PM_OPUS" "$PM_PLAN" $'plan v1\n'
pm_run plan
assert_eq "plan model: an Opus subagent wrote plan.md, the gate passes and records it" "0:$PM_OPUS" "$PM_RC:$(pm_recorded)"

pm_new sonnet-main
printf 'plan v1\n' > "$PM_PLAN"
pm_write "$PM_MAIN" "$PM_SONNET" "$PM_PLAN" $'plan v1\n'
PM_PLAN_JSON='{"files":[{"path":"nope.kt","change":"edit"}]}' pm_run plan
assert_eq "plan model: a Sonnet main session plan fails the gate" "1:none" "$PM_RC:$(pm_recorded)"
assert_eq "plan model: the failure names who wrote it" "yes" "$(pm_says "last written by $PM_SONNET")"
assert_eq "plan model: the other findings are still printed" '["nope.kt"]' "$(printf '%s' "$PM_OUT" | jq -c .files_missing)"

pm_new sonnet-edit
printf 'plan v2\n' > "$PM_PLAN"
pm_write "$PM_SUB" "$PM_OPUS" "$PM_PLAN" $'plan v1\n'
pm_edit "$PM_MAIN" "$PM_SONNET" "$PM_PLAN" v1 v2
pm_run plan
assert_eq "plan model: an Opus plan edited later by Sonnet fails" "1" "$PM_RC"
printf 'plan v3\n' > "$PM_PLAN"
pm_edit "$PM_SUB" "$PM_OPUS" "$PM_PLAN" v2 v3
pm_run plan
assert_eq "plan model: the last edit by Opus passes" "0" "$PM_RC"
printf 'hand edited\n' > "$PM_PLAN"
pm_run plan
assert_eq "plan model: plan.md changed outside Write/Edit fails" "1:yes" "$PM_RC:$(pm_says 'changed outside Write/Edit')"

pm_new failed-write
printf 'plan v1\n' > "$PM_PLAN"
pm_write "$PM_SUB" "$PM_OPUS" "$PM_PLAN" $'plan v1\n'
pm_write "$PM_MAIN" "$PM_SONNET" "$PM_PLAN" $'other\n' true
printf '{"type":"assist' >> "$PM_MAIN"
pm_run plan
assert_eq "plan model: a failed Write and an unterminated last line are ignored" "0" "$PM_RC"
printf '\n' >> "$PM_MAIN"
pm_run plan
assert_eq "plan model: a corrupt line stops with the reason" "2:yes" "$PM_RC:$(pm_says 'cannot be read')"

pm_new no-transcript
printf 'plan v1\n' > "$PM_PLAN"
rm "$PM_MAIN"
pm_run plan
assert_eq "plan model: a missing transcript stops, never passes" "2:yes" "$PM_RC:$(pm_says 'no transcript found')"
printf -- '- plan_model: Any\n' > .doer/tickets/PM-1/run-rules.md
pm_run plan
assert_eq "plan model: any skips the check and records nothing" "0:none" "$PM_RC:$(pm_recorded)"
pm_run options
assert_eq "plan model: options reports the run rule" "any" "$(printf '%s' "$PM_OUT" | jq -r .plan_model)"
rm .doer/tickets/PM-1/run-rules.md
pm_run options
assert_eq "plan model: options defaults to opus" "opus" "$(printf '%s' "$PM_OUT" | jq -r .plan_model)"

# native: no_pr absent, the plan file is the one the approval names.
pm_native() {
  pm_new "$1"
  echo '{"created_at":"2030-01-01T00:00:00Z","ac":{"in_scope":[]}}' > .doer/tickets/PM-1/metadata.json
  PM_NATIVE="$CLAUDE_CONFIG_DIR/plans/$1.md"
}
pm_native native-opus
pm_mode plan
pm_write "$PM_MAIN" "$PM_OPUS" "$PM_NATIVE" 'p'
pm_approve "$PM_OPUS" "$PM_NATIVE"
pm_run plan
assert_eq "plan model: native plan mode by Opus passes" "0:$PM_OPUS" "$PM_RC:$(pm_recorded)"
echo '{"ac":{"in_scope":[]}}' > .doer/tickets/PM-1/metadata.json
pm_run plan
assert_eq "plan model: native without created_at stops" "2" "$PM_RC"
echo '{"created_at":"2031-01-01T00:00:00+00:00","ac":{"in_scope":[]}}' > .doer/tickets/PM-1/metadata.json
pm_run plan
assert_eq "plan model: an approval older than the ticket does not count" "1" "$PM_RC"

pm_native native-sonnet
pm_mode plan
pm_write "$PM_MAIN" "$PM_SONNET" "$PM_NATIVE" 'p'
pm_approve "$PM_SONNET" "$PM_NATIVE"
pm_run plan
assert_eq "plan model: native plan mode by Sonnet fails" "1" "$PM_RC"

pm_native native-outside
pm_mode auto
pm_write "$PM_MAIN" "$PM_OPUS" "$PM_NATIVE" 'p'
pm_approve "$PM_OPUS" "$PM_NATIVE"
pm_run plan
assert_eq "plan model: a plan written outside plan mode fails in native" "1:yes" "$PM_RC:$(pm_says 'plan mode')"

pm_native native-nowrite
pm_approve "$PM_OPUS" "$PM_NATIVE"
pm_run plan
assert_eq "plan model: an approval with no write fails" "1" "$PM_RC"

# bugfix: plan-model picks bugfix.json, also with metadata.json beside it.
pm_new bugfix
printf 'plan v1\n' > "$PM_PLAN"
echo '{"created_at":"2030-01-01T00:00:00Z"}' > .doer/tickets/PM-1/bugfix.json
pm_write "$PM_SUB" "$PM_OPUS" "$PM_PLAN" $'plan v1\n'
pm_run plan-model
assert_eq "plan model: plan-model records in bugfix.json only" "0:$PM_OPUS:none" "$PM_RC:$(pm_recorded bugfix):$(pm_recorded)"
assert_eq "plan model: plan-model prints the model" "$PM_OPUS" "$(printf '%s' "$PM_OUT" | jq -r .plan_model)"
pm_mode plan
pm_write "$PM_MAIN" "$PM_SONNET" "$PM_DIR/native.md" 'p'
pm_approve "$PM_SONNET" "$PM_DIR/native.md"
pm_run plan-model
assert_eq "plan model: a later native plan is not hidden by an old plan.md" "1" "$PM_RC"

# The run rule plan_mode: native: the approved plan is checked and kept in plan.md.
# pm_rule_native <name> [bugfix]: a ticket that runs alone; the plan mode file is PM_NATIVE.
pm_rule_native() {
  pm_new "$1"
  PM_NATIVE="$CLAUDE_CONFIG_DIR/plans/$1.md"
  if [ "${2:-}" = bugfix ]; then
    echo '{"no_pr":true,"created_at":"2030-01-01T00:00:00Z"}' > .doer/tickets/PM-1/bugfix.json
    rm .doer/tickets/PM-1/metadata.json
  fi
  printf 'plan_mode: native\nunattended: true\n' > .doer/tickets/PM-1/run-rules.md
}
# pm_plan_pass <model> <text> [approved text] [edited] [is_error]: enter, write, approve (or refuse).
pm_plan_pass() {
  pm_call "$PM_MAIN" "$1" EnterPlanMode '{}'
  pm_write "$PM_MAIN" "$1" "$PM_NATIVE" "$2"
  if [ "${5:-false}" = true ]; then
    pm_call "$PM_MAIN" "$1" ExitPlanMode '{}' true
  else
    pm_approve "$1" "$PM_NATIVE" "${3-$2}" "${4:-false}"
  fi
}
pm_kept() { [ -f "$PM_PLAN" ] && cat "$PM_PLAN" || echo none; }

for pm_kind in metadata bugfix; do
  pm_rule_native "rule-opus-$pm_kind" "$([ "$pm_kind" = bugfix ] && echo bugfix)"
  pm_mode auto
  pm_plan_pass "$PM_OPUS" 'approved plan'
  pm_run plan-model
  assert_eq "plan mode rule ($pm_kind): an approved Opus plan passes, is recorded and kept" \
    "0:$PM_OPUS:approved plan" "$PM_RC:$(pm_recorded "$pm_kind"):$(pm_kept)"

  pm_rule_native "rule-sonnet-$pm_kind" "$([ "$pm_kind" = bugfix ] && echo bugfix)"
  pm_plan_pass "$PM_SONNET" 'sonnet plan'
  pm_run plan-model
  assert_eq "plan mode rule ($pm_kind): a Sonnet plan is refused and not kept" \
    "1:none:none" "$PM_RC:$(pm_recorded "$pm_kind"):$(pm_kept)"
done

pm_rule_native rule-gate
pm_plan_pass "$PM_OPUS" 'p'
PM_PLAN_JSON='{"files":[{"path":"nope.kt","change":"edit"}]}' pm_run plan
assert_eq "plan mode rule: the plan gate still checks the files" '1:["nope.kt"]' "$PM_RC:$(printf '%s' "$PM_OUT" | jq -c .files_missing)"
pm_run plan
assert_eq "plan mode rule: the plan gate passes a good plan object" "0" "$PM_RC"

pm_rule_native rule-resume
pm_plan_pass "$PM_OPUS" 'earlier plan'
jq -c '.cost_sessions=[{id:"pm-rule-resume"}]' .doer/tickets/PM-1/metadata.json > m.tmp && mv m.tmp .doer/tickets/PM-1/metadata.json
CLAUDE_CODE_SESSION_ID=pm-rule-resume-2
: > "$CLAUDE_CONFIG_DIR/projects/p/$CLAUDE_CODE_SESSION_ID.jsonl"
pm_run plan-model
assert_eq "plan mode rule: a resumed session finds the approved plan" "0:earlier plan" "$PM_RC:$(pm_kept)"

pm_rule_native rule-refused
pm_plan_pass "$PM_OPUS" 'refused' '' false true
pm_run plan-model
assert_eq "plan mode rule: a refused approval keeps nothing" "1:none" "$PM_RC:$(pm_kept)"
pm_plan_pass "$PM_OPUS" 'good'
pm_plan_pass "$PM_OPUS" 'later draft' '' false true
pm_run plan-model
assert_eq "plan mode rule: a draft nobody approved does not replace the approved text" "0:good" "$PM_RC:$(pm_kept)"

pm_rule_native rule-replace
pm_plan_pass "$PM_OPUS" 'first'
pm_run plan-model
pm_plan_pass "$PM_OPUS" 'second'
pm_run plan-model
assert_eq "plan mode rule: a new approval replaces the kept plan" "0:second" "$PM_RC:$(pm_kept)"
printf 'hand edited' > "$PM_PLAN"
pm_run plan-model
assert_eq "plan mode rule: a hand edit of plan.md fails and is left alone" "1:hand edited" "$PM_RC:$(pm_kept)"

pm_rule_native rule-notext
pm_plan_pass "$PM_OPUS" 'first' ''
pm_run plan-model
pm_plan_pass "$PM_OPUS" 'second' ''
pm_run plan-model
assert_eq "plan mode rule: approvals without the plan text fall back to the writes" "0:second" "$PM_RC:$(pm_kept)"

pm_rule_native rule-mismatch
pm_plan_pass "$PM_OPUS" 'written' 'something else'
pm_run plan-model
assert_eq "plan mode rule: an approved text that the writes do not show fails" "1:none" "$PM_RC:$(pm_kept)"
pm_plan_pass "$PM_OPUS" 'written' 'edited by the approver' true
pm_run plan-model
assert_eq "plan mode rule: a plan the approver edited is kept as approved" "0:edited by the approver" "$PM_RC:$(pm_kept)"

pm_rule_native rule-any
printf 'plan_model: any\n' >> .doer/tickets/PM-1/run-rules.md
pm_plan_pass "$PM_SONNET" 'any model'
pm_run plan-model
assert_eq "plan mode rule: plan_model any still keeps plan.md" "0:none:any model" "$PM_RC:$(pm_recorded):$(pm_kept)"

pm_native rule-absent
pm_mode plan
pm_write "$PM_MAIN" "$PM_OPUS" "$PM_NATIVE" 'p'
pm_approve "$PM_OPUS" "$PM_NATIVE" 'p'
pm_run plan
assert_eq "plan mode without the rule: native passes and writes no plan.md" "0:none" "$PM_RC:$(pm_kept)"

cd "$REPO_ROOT" || exit 1
if [ -n "$PM_SAVED_CONFIG" ]; then CLAUDE_CONFIG_DIR="$PM_SAVED_CONFIG"; else unset CLAUDE_CONFIG_DIR; fi
if [ -n "$PM_SAVED_SESSION" ]; then CLAUDE_CODE_SESSION_ID="$PM_SAVED_SESSION"; else unset CLAUDE_CODE_SESSION_ID; fi
