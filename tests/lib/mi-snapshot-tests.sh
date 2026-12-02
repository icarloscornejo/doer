# =====================================================================
# DOER-10: MI session data snapshot (lib/helpers/mi-snapshot.py)
# =====================================================================
# Sourced from tests/helpers.sh. MI_SESSION_DATA is unset by the suite and set
# only per command here, so a run inside MI never touches the real board.
# mi-workflow.schema.json is a copy of MI's docs/mi-2.0/contracts schema.
MS_PY="${REPO_ROOT}/lib/helpers/mi-snapshot.py"
MS_ROOT="$TMPDIR_TEST/mi-snapshot"
mkdir -p "$MS_ROOT/data dir"
MS_FILE="$MS_ROOT/data dir/session.json" # MI's path holds a space

cat > "$MS_ROOT/validate.py" <<'MS_VALIDATE_EOF'
import json, os, re, sys

def ok(value, schema):
    if "oneOf" in schema:
        return sum(ok(value, option) for option in schema["oneOf"]) == 1
    if "const" in schema:
        return value == schema["const"]
    if "enum" in schema:
        return value in schema["enum"]
    names = schema.get("type")
    names = [names] if isinstance(names, str) else names or []
    kinds = {"object": dict, "array": list, "string": str, "integer": int, "number": (int, float),
             "boolean": bool, "null": type(None)}
    if names and not any(isinstance(value, kinds[n]) and (n == "boolean" or not isinstance(value, bool)) for n in names):
        return False
    if isinstance(value, str):
        return (schema.get("minLength", 0) <= len(value) <= schema.get("maxLength", 10**9)
                and re.search(schema.get("pattern", ""), value) is not None)
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        return schema.get("minimum", value) <= value <= schema.get("maximum", value)
    if isinstance(value, list):
        if not schema.get("minItems", 0) <= len(value) <= schema.get("maxItems", 10**9):
            return False
        if schema.get("uniqueItems") and len({json.dumps(v) for v in value}) != len(value):
            return False
        return all(ok(v, schema.get("items", {})) for v in value)
    if isinstance(value, dict):
        props = schema.get("properties", {})
        if any(k not in value for k in schema.get("required", [])) or len(value) > schema.get("maxProperties", 10**9):
            return False
        extra = schema.get("additionalProperties", True)
        return all(ok(v, props[k]) if k in props else extra is not False and (extra is True or ok(v, extra))
                   for k, v in value.items())
    return True

path = sys.argv[1]
document = json.load(open(path, encoding="utf-8"))
problems = []
if not ok(document, json.load(open(sys.argv[2], encoding="utf-8"))):
    problems.append("schema")
if os.path.getsize(path) > 256 * 1024:
    problems.append("size")
if "stages" in document and document["stages"]["current"] >= len(document["stages"]["names"]):
    problems.append("current")
tabs = document.get("tabs", [])
names = [t["name"].strip().lower() for t in tabs]
if len(set(names + ["terminal", "details"])) != len(names) + 2:
    problems.append("tab names")
if any(len(row) != len(t["columns"]) for t in tabs if t["type"] == "table" for row in t["rows"]):
    problems.append("row width")
print(",".join(problems) or "valid")
MS_VALIDATE_EOF

ms_valid() { python3 "$MS_ROOT/validate.py" "$MS_FILE" "$REPO_ROOT/tests/lib/mi-workflow.schema.json" 2>&1 | tail -1; }
ms_get() { jq -c "$1" "$MS_FILE" 2>/dev/null; }
ms_on() { MI_SESSION_DATA="$MS_FILE" "$@"; }
ms_new() { # ms_new <name>: fresh project with ticket MS-1 at stage 1
  MS_DIR="$MS_ROOT/$1"
  mkdir -p "$MS_DIR/.doer/tickets/MS-1"
  cd "$MS_DIR" || exit 1
  jq -n '{ticket_id:"MS-1", status:"in_progress", current_stage:1, created_at:"2026-12-01T00:00:00Z",
    stages:{"1":{name:"ac",status:"pending"},"2":{name:"plan",status:"pending"},"3":{name:"build",status:"pending"},
            "4":{name:"verify",status:"pending"},"5":{name:"wrapup",status:"pending"}}, code_review:[]}' \
    > .doer/tickets/MS-1/metadata.json
  rm -f "$MS_FILE"
}
ms_ask() { printf '%s' "$1" | ms_on python3 "$MS_PY" question MS-1; }

assert_eq "mi: the validator rejects an unknown key" "schema" \
  "$(echo '{"nope":1}' > "$MS_FILE"; ms_valid)"

# --- variable absent or empty: nothing happens ---
ms_new off
"$METADATA_SH" write MS-1 '.current_stage = 2'
MI_SESSION_DATA="" "$METADATA_SH" write MS-1 '.current_stage = 2'
MS_OUT="$("$STAGE_CHECKS_SH" streak MS-1 suite --failed suite)"
printf '{"text":"q"}' | python3 "$MS_PY" question MS-1
assert_eq "mi off: question exits 0" "0" "$?"
assert_eq "mi off: no snapshot and no sidecar" "no:no" \
  "$([ -e "$MS_FILE" ] && echo yes || echo no):$([ -e .doer/tickets/MS-1/mi-state.json ] && echo yes || echo no)"
assert_eq "mi off: streak output unchanged" '{"counts":{"suite":1}}' "$MS_OUT"

# --- valid for each stage, atomic ---
ms_new stages
for ms_stage in 1 2 3 4 5; do
  ms_on "$METADATA_SH" write MS-1 ".current_stage = $ms_stage"
  assert_eq "mi: stage $ms_stage snapshot is valid" "valid" "$(ms_valid)"
  assert_eq "mi: stage $ms_stage is current" "$((ms_stage - 1))" "$(ms_get .stages.current)"
done
assert_eq "mi: Doer's own stage names" '["ac","plan","build","verify","wrapup"]' "$(ms_get .stages.names)"
ln "$MS_FILE" "$MS_ROOT/old-link"
ms_on "$METADATA_SH" write MS-1 '.current_stage = 2'
assert_eq "mi: replaced by rename, the old file is not rewritten" "4:1" \
  "$(jq .stages.current "$MS_ROOT/old-link"):$(ms_get .stages.current)"
rm -f "$MS_ROOT/old-link"
assert_eq "mi: no temp file left behind" "session.json" "$(ls -A "$MS_ROOT/data dir")"
rm -f "$MS_FILE"
ms_on "$METADATA_SH" init MS-2 <<'MS_INIT'
{"ticket_id":"MS-2","current_stage":1,"stages":{}}
MS_INIT
assert_eq "mi: init writes a valid snapshot" "valid" "$(ms_valid)"

# --- before the ticket exists ---
ms_new intake
rm .doer/tickets/MS-1/metadata.json
ms_ask '{"text":"Paste the description"}'
assert_eq "mi: a question before metadata is valid" 'valid:"Paste the description":0' "$(ms_valid):$(ms_get .question.text):$(ms_get .stages.current)"

# --- questions ---
ms_new question
MS_TEXT="Which one? It's \"quoted\" \$HOME"
ms_ask "$(jq -n --arg t "$MS_TEXT" '{text:$t, options:[{label:"Option 1",text:"1"},{label:"",text:"x"}]}')"
assert_eq "mi: exact question text" "$MS_TEXT" "$(jq -r .question.text "$MS_FILE")"
assert_eq "mi: option text is what the user types" '[{"label":"Option 1","text":"1"}]' "$(ms_get .question.options)"
assert_eq "mi: question event is a warning" '"warning"' "$(ms_get '.events[-1].severity')"
assert_eq "mi: question snapshot is valid" "valid" "$(ms_valid)"
ms_on python3 "$MS_PY" write MS-1 --answered
assert_eq "mi: --answered removes the question" "null" "$(ms_get .question)"
ms_ask '{"text":"again"}'
ms_on "$METADATA_SH" write MS-1 '.x = 1'
assert_eq "mi: a state write removes the question" "null" "$(ms_get .question)"
echo '{}' > .doer/tickets/MS-1/bugfix.json
ms_ask '{"text":"both files"}'
assert_eq "mi: a ticket with both files still publishes" '"both files"' "$(ms_get .question.text)"
rm .doer/tickets/MS-1/metadata.json "$MS_FILE"
ms_ask '{"text":"bugfix only"}'
assert_eq "mi: bugfix-only ticket publishes nothing" "no" "$([ -e "$MS_FILE" ] && echo yes || echo no)"

# --- cost, budget, stop ---
ms_new cost
printf '#!/bin/sh\necho %s\n' "'{\"status\":\"known\",\"total_usd\":25.5,\"by_stage\":{}}'" > "$MS_ROOT/cost-stub.sh"
chmod +x "$MS_ROOT/cost-stub.sh"
ms_on "$METADATA_SH" write MS-1 '.x = 1'
assert_eq "mi: unknown cost and budget are omitted" "null:null" "$(ms_get .cost):$(ms_get .budget)"
WK_COST_SH="$MS_ROOT/cost-stub.sh" ms_on "$STAGE_CHECKS_SH" budget MS-1 > /dev/null
assert_eq "mi: budget over the limit still exits 1" "1" "$?"
assert_eq "mi: cost and budget from Doer's figures" "25.5:20" "$(ms_get .cost):$(ms_get .budget)"
WK_COST_SH="$MS_ROOT/cost-stub.sh" WK_JIRA_SH=false ms_on "$STAGE_CHECKS_SH" stop MS-1 budget --check max_usd --detail "usd 25.5 >= 20" > /dev/null
assert_eq "mi: a stop is shown as the question" "yes" "$(ms_get '.question.text | test("budget.*usd 25.5 >= 20")' | sed 's/true/yes/')"
assert_eq "mi: a stop is an error event" '"error"' "$(ms_get '.events[-1].severity')"
assert_eq "mi: stop snapshot is valid" "valid" "$(ms_valid)"
WK_COST_SH="$MS_ROOT/cost-stub.sh" ms_on "$STAGE_CHECKS_SH" recheck MS-1 > /dev/null
assert_eq "mi: recheck keeps the exit status and the stop" "1:budget" "$?:$(jq -r .stop.reason .doer/tickets/MS-1/metadata.json)"
ms_on "$METADATA_SH" write MS-1 'del(.stop) | .cost = {status:"known", total_usd: 30}'
assert_eq "mi: a closed ticket's cost wins" "30:null" "$(ms_get .cost):$(ms_get .question)"

# --- gates, tabs, events ---
ms_new tabs
ms_on "$STAGE_CHECKS_SH" streak MS-1 plan > /dev/null
ms_on "$STAGE_CHECKS_SH" streak MS-1 pre-review --failed pre-review:tests --missing pre-review:lint > /dev/null
assert_eq "mi: gate rows" '[["plan","passed",""],["pre-review","failed","pre-review:tests; not set: pre-review:lint"]]' \
  "$(ms_get '[.tabs[] | select(.name=="Gates") | .rows[] | .[1:]]')"
assert_eq "mi: only tabs with data" '["Gates"]' "$(ms_get '[.tabs[].name]')"
ms_on "$METADATA_SH" write MS-1 '.run.streaks.suite = 2'
ms_on "$STAGE_CHECKS_SH" streak MS-1 suite --failed suite > /dev/null
assert_eq "mi: the third failure is recorded though streak writes nothing" '"suite"' \
  "$(ms_get '.tabs[] | select(.name=="Gates") | .rows[-1][1]')"
ms_on "$METADATA_SH" write MS-1 '.plan = {files:[{path:"a.sh",change:"edit",reason:"r"}], steps:[{order:1,verb:"add",what:"w",where:"a.sh"}],
    tests:[{name:"t",what:"w"}], risks:[{risk:"r",mitigation:"m"}], assumptions:[{statement:"s",risk:"low"}]}
  | .stages."1" |= (.status="complete")
  | .code_review = [
      {iteration:1, verdict:"needs_revision", blockers:[{id:"B-1",text:"old one"},{id:"B-2",text:"still here"}]},
      {iteration:2, verdict:"needs_revision", prior_blockers_resolved:["B-1"], prior_blockers_still_open:["B-2"], new_blockers:[{id:"B-3",text:"fresh"}]}]'
assert_eq "mi: three tabs" '["Plan","Crosscheck","Gates"]' "$(ms_get '[.tabs[].name]')"
assert_eq "mi: plan is markdown naming the file" "true" "$(ms_get '.tabs[0] | .type == "markdown" and (.content | test("a.sh"))')"
assert_eq "mi: rounds and open findings with earlier text" \
  '[["B-2","open"],["B-3","open"],["Round 1","needs_revision"],["Round 2","needs_revision"]]:"still here"' \
  "$(ms_get '[.tabs[1].rows[] | .[0:2]]'):$(ms_get '.tabs[1].rows[0][2]')"
assert_eq "mi: a closed stage is a success event" "true" "$(ms_get 'any(.events[]; .severity=="success" and (.text|test("ac")))')"
assert_eq "mi: tabs snapshot is valid" "valid" "$(ms_valid)"
ms_on "$METADATA_SH" write MS-1 '.code_review += [{iteration:1, verdict:"needs_revision", blockers:[{id:"B-1",text:"reused id"}]}]'
assert_eq "mi: open findings come from the last round only" '[["B-1","open","reused id"]]' \
  "$(ms_get '[.tabs[1].rows[] | select(.[1]=="open")]')"

# --- limits ---
ms_new big
ms_on "$METADATA_SH" write MS-1 '.plan = {files: [range(400) | {path: ("p\(.)/" + ("é" * 400)), change:"edit", reason:"r"}]}
  | .code_review = [{iteration:1, verdict:"needs_revision", blockers:[range(300) | {id:"B-\(.)", text:("€" * 900)}]}]'
for ms_i in $(seq 1 35); do ms_on "$STAGE_CHECKS_SH" streak MS-1 suite > /dev/null; done
assert_eq "mi: a huge ticket stays within the schema and 256 KiB" "valid" "$(ms_valid)"
assert_eq "mi: events are a short tail" "30" "$(ms_get '.events | length')"

# --- shapes typed by an agent never freeze the snapshot ---
ms_new shapes
ms_on "$METADATA_SH" write MS-1 '.plan = {steps:["do x"], files:"a.sh"} | .code_review = ["text", {verdict:"converged"}]'
assert_eq "mi: an off-shape plan and review still give a valid snapshot" 'valid:["Plan","Crosscheck"]' "$(ms_valid):$(ms_get '[.tabs[].name]')"
ms_ask '{"text":"q","options":["1",{"label":"Yes","text":"yes"}]}'
assert_eq "mi: an off-shape option is dropped" '[{"label":"Yes","text":"yes"}]' "$(ms_get .question.options)"
ms_new flood
ms_on "$METADATA_SH" write MS-1 '.code_review = [{verdict:"needs_revision", blockers:[range(300) | {id:"B-\(.)", text:"t"}]}]'
assert_eq "mi: many findings never push the rounds out" '"Round 1"' "$(ms_get '.tabs[0].rows[-1][0]')"

# --- a failure never reaches Doer ---
ms_new broken
mkdir -p "$MS_ROOT/is-a-folder"
MI_SESSION_DATA="$MS_ROOT/is-a-folder" "$METADATA_SH" write MS-1 '.current_stage = 3'
assert_eq "mi: an unwritable target leaves write succeeding" "0:3" "$?:$(jq .current_stage .doer/tickets/MS-1/metadata.json)"
MS_OUT="$(MI_SESSION_DATA="$MS_ROOT/is-a-folder" "$STAGE_CHECKS_SH" streak MS-1 suite --failed suite)"
assert_eq "mi: an unwritable target leaves streak unchanged" '0:{"counts":{"suite":1}}' "$?:$MS_OUT"
echo 'not json' > .doer/tickets/MS-1/mi-state.json
ms_on "$METADATA_SH" write MS-1 '.x = 1'
assert_eq "mi: a corrupt sidecar is ignored" "valid" "$(ms_valid)"

# --- the orchestrator is told to publish questions ---
assert_eq "mi: narration says how to publish a question" "yes" \
  "$(grep -qF 'mi-snapshot.py" question' "$REPO_ROOT/lib/narration.md" && grep -qF -- '--answered' "$REPO_ROOT/lib/narration.md" && echo yes)"
cd "$REPO_ROOT" || exit 1
