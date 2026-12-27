#!/usr/bin/env bash
# Meta-tests for tests/lib/skill-contract.sh: the FIRST test coverage for any
# skills/*/stages/*.md contract in this repo (mirrors the lesson tests/hooks.sh
# already learned in 7.7.0: "a contract nobody tests is a contract nobody
# notices going dead").
#
# Run from anywhere:
#   bash tests/skills.sh
#
# The checker is invoked directly against (1) the real repo, which must
# pass, and (2) a deliberately mutated temp copy per scenario, which must
# fail. Each mutated copy lives under its own mktemp -d, so nothing here
# touches the real working tree, and the checker (never tests/skills.sh) is
# what actually runs against it, so there is no recursion risk.
#
# No external frameworks: bash + python3 (for exact, unambiguous text
# substitution in the mutation fixtures; sed backreferences on strings full
# of backticks/parens/periods are an unnecessary way to get this wrong).

set -u
unset MI_SESSION_DATA

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECKER="${REPO_ROOT}/tests/lib/skill-contract.sh"
HELPER_CHECKER="${REPO_ROOT}/tests/lib/helper-contract.sh"
VERSION_CHECKER="${REPO_ROOT}/tests/lib/version-contract.sh"
AC_REL="skills/doer/stages/01-ac.md"
STATE_REL="lib/state.md"

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "PASS  $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL  $1"; }

TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

# replace_once <file> <old> <new>: exact substring replace, exactly one
# occurrence expected. Fails loudly (nonzero exit), not silently, if <old>
# is not found exactly once, since a silent no-op mutation would make its
# fixture meaningless.
replace_once() {
  python3 - "$1" "$2" "$3" <<'PY'
import sys
path, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path, encoding="utf-8").read()
n = text.count(old)
if n != 1:
    sys.stderr.write(f"replace_once: expected exactly 1 occurrence of {old!r} in {path}, found {n}\n")
    sys.exit(1)
open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
PY
}

# fixture_dir: a fresh temp copy of just the two files the checker reads,
# laid out at the same relative paths so the checker's own path-joining
# still works against ROOT=$tmp.
fixture_dir() {
  local tmp
  tmp="$(mktemp -d)"
  mkdir -p "$tmp/skills/doer/stages" "$tmp/lib"
  cp "$REPO_ROOT/$AC_REL" "$tmp/$AC_REL"
  cp "$REPO_ROOT/skills/doer/stages/_ac-render.md" "$tmp/skills/doer/stages/"
  cp "$REPO_ROOT/$STATE_REL" "$tmp/$STATE_REL"
  printf '%s' "$tmp"
}

# mutate_and_expect_fail <desc> <mutator-fn-name>: build a fixture, apply
# the named mutator function (it receives the fixture root as $1 and does
# its own replace_once calls), then assert the checker rejects the result.
# A mutator that fails to apply (replace_once found 0 or >1 occurrences) is
# itself a test failure, not a skip: it means the fixture text has drifted
# from the real file and is no longer testing what it claims to.
mutate_and_expect_fail() {
  local desc="$1" mutator="$2" tmp
  tmp="$(fixture_dir)"
  if ! "$mutator" "$tmp"; then
    fail "$desc (mutator failed to apply; fixture text has drifted from the real file)"
    rm -rf "$tmp"
    return
  fi
  if bash "$CHECKER" "$tmp" >/dev/null 2>&1; then
    fail "$desc (checker should have rejected this mutation but passed it)"
  else
    pass "$desc"
  fi
  rm -rf "$tmp"
}

mut_drop_distinctness_rule() {
  replace_once "$1/$AC_REL" \
    'Normalize every candidate to a six-position assertion tuple: `(actor, precondition, trigger, observable effect, channel/recipient, expected disposition)`.' \
    'Group candidates however seems reasonable.'
}

mut_id_domain_swap() {
  replace_once "$1/$AC_REL" \
    '"merge_into_candidate_id": "C-1"' \
    '"merge_into_candidate_id": "AC-1"'
}

mut_drop_candidates_from_state() {
  replace_once "$1/$STATE_REL" '"candidates": [], ' ''
}

mut_pause_leaves_pending() {
  replace_once "$1/$AC_REL" \
    'set `stages.1.status = "in_progress"`, never `pending`' \
    'leave `stages.1.status` as `pending`'
}

mut_reintroduce_numeric_range() {
  replace_once "$1/$AC_REL" \
    '**ACs**: one Given/When/Then per candidate' \
    '**ACs** (3-7): one Given/When/Then per candidate'
}

mut_table_shown_unconditionally() {
  replace_once "$1/$AC_REL" \
    'only when `intake.raw_acs != "derive"` (the ticket brought its own ACs), shown after the draft' \
    'always, shown after the draft'
}

mut_drop_bold_label_rule() {
  replace_once "$1/skills/doer/stages/_ac-render.md" \
    'the `AC-N` label is always bold, even on a trivial cosmetic bullet (`- **AC-1:** <plain cosmetic criterion>`).' \
    'the `AC-N` label is plain text.'
}

mut_collapse_clauses_one_line() {
  replace_once "$1/skills/doer/stages/_ac-render.md" \
    'each clause is its own markdown sub-bullet (plain ASCII hyphen-space) under the label,' \
    'all clauses stay on one line, joined by commas,'
}

# Reintroduces a U+00A0 indent into the example block, the exact regression
# 7.8.2 fixed (the model kept emitting a literal &nbsp; entity instead of the
# raw byte, so 7.8.2 replaced the invisible-character indent with plain
# ASCII sub-bullets). Uses python directly instead of replace_once because
# the replacement needs a literal U+00A0 character, awkward to pass through
# bash args.
mut_replace_nbsp_with_ascii_space() {
  python3 - "$1/skills/doer/stages/_ac-render.md" <<'PY'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
if text.count("- GIVEN") != 1:
    sys.stderr.write("mut_replace_nbsp_with_ascii_space: '- GIVEN' not found exactly once\n")
    sys.exit(1)
text = text.replace("- GIVEN", " - GIVEN", 1)
open(path, "w", encoding="utf-8").write(text)
PY
}

sec_checkers() {
# --- 1. Baseline: the real repo must pass the checker as-is. ---
BASELINE_OUT="$(mktemp)"
if bash "$CHECKER" "$REPO_ROOT" >"$BASELINE_OUT" 2>&1; then
  pass "checker passes against the real repo"
else
  fail "checker passes against the real repo"
  echo "--- checker output ---"
  cat "$BASELINE_OUT"
  echo "----------------------"
fi
rm -f "$BASELINE_OUT"

# --- 1b. tests/lib/helper-contract.sh: no dead helper subcommand, no
# leftover raw mechanical pattern anywhere in the real repo. Run directly
# against the real tree (not a copied fixture): unlike skill-contract.sh,
# it reads the whole skills/+lib/+hooks/ tree, not two named files, so a
# two-file fixture_dir() copy would not exercise it meaningfully; its own
# logic (a fixed table of known subcommands, fixed leftover-pattern
# strings) is simple enough not to need mutation coverage of its own.
HELPER_OUT="$(mktemp)"
if bash "$HELPER_CHECKER" "$REPO_ROOT" >"$HELPER_OUT" 2>&1; then
  pass "helper-contract.sh passes against the real repo"
else
  fail "helper-contract.sh passes against the real repo"
  echo "--- checker output ---"
  cat "$HELPER_OUT"
  echo "----------------------"
fi
rm -f "$HELPER_OUT"
}

sec_engine_names() {
# --- 1f. DOER-31: engine names live only in the engine files. Mutations run on a copy.
ENGINE_CHECKER="${REPO_ROOT}/tests/lib/engine-contract.sh"
if bash "$ENGINE_CHECKER" "$REPO_ROOT" >/dev/null 2>&1; then
  pass "engine-contract.sh passes against the real repo"
else
  fail "engine-contract.sh passes against the real repo"
  bash "$ENGINE_CHECKER" "$REPO_ROOT"
fi
# engine_mutation_fails <desc> <file> <line to append>
engine_mutation_fails() {
  local desc="$1" rel="$2" tmp out
  tmp="$(mktemp -d)"
  cp -R "$REPO_ROOT/skills" "$REPO_ROOT/lib" "$REPO_ROOT/hooks" "$tmp/"
  printf '%s\n' "$3" >> "$tmp/$rel"
  if out="$(bash "$ENGINE_CHECKER" "$tmp" 2>&1)" || ! printf '%s\n' "$out" | grep -qF -- "$rel"; then
    fail "$desc"
  else
    pass "$desc"
  fi
  rm -rf "$tmp"
}
engine_mutation_fails "engine names: a tool in a script fails" lib/helpers/lessons.sh '# ask with AskUserQuestion'
engine_mutation_fails "engine names: a model in a script fails" lib/helpers/stage-checks.sh 'planner=opus'
engine_mutation_fails "engine names: an engine variable in a hook fails" hooks/git-commit-no-verify-guard.sh '# CLAUDE_CONFIG_DIR'
engine_mutation_fails "engine names: the config folder of one engine fails" lib/helpers/lessons.sh 'dir="$HOME/.claude/wk"'
engine_mutation_fails "engine names: a tool in a stage fails" skills/doer/stages/01-ac.md 'Ask via `AskUserQuestion`.'
engine_mutation_fails "engine names: a second root variable in a SKILL.md fails" skills/jira/SKILL.md '"${CLAUDE_PLUGIN_ROOT}/lib/helpers/jira.sh" config'
engine_mutation_fails "engine names: a second root line in a SKILL.md fails" skills/jira/SKILL.md 'Doer root: ${CLAUDE_PLUGIN_ROOT}'
engine_mutation_fails "engine names: a cap: word that is not in the contract fails" skills/doer/stages/01-ac.md 'Confirm via `cap:teleport`.'
}

sec_prose_build() {
# --- 1c. Stage 3 weakened-tests contract: plain greps on the final text of
# 03-build.md (who may justify a removed test line, and when pre-review must
# be clean). Key phrases are fixed strings on purpose; they ARE the contract.
BUILD_MD="$REPO_ROOT/skills/doer/stages/03-build.md"
build_has() { # build_has <desc> <fixed-string>
  if grep -qF -- "$2" "$BUILD_MD"; then pass "03-build: $1"; else fail "03-build: $1"; fi
}
build_has "names the weakened-tests blocker kind" 'weakened-tests'
build_has "weakened-tests BLOCKERs go to the next fixer first" \
  'a `weakened-tests` BLOCKER goes to the next fixer first'
build_has "only STILL_OPEN weakened-tests items are escalated, by the orchestrator" \
  'only STILL_OPEN `weakened-tests` items are escalated to the dev, by the orchestrator'
build_has "the dev justifies only with an explicit reason, then pre-review re-runs" \
  'records the justification only on the dev'"'"'s explicit reason'
build_has "fixer prompts strip the registration command line" \
  'strip the registration command line from every `weakened-tests` BLOCKER inlined into a fixer prompt'
build_has "sub-agents never call metadata.sh write for justifications" \
  'sub-agents never see the registration command and never call `metadata.sh write`'
build_has "justifications are the orchestrator's alone" \
  "justifications are the orchestrator's alone"
build_has "loop state updated in the same single write" \
  'in that same single `metadata.sh write`'
build_has "justified id moves to prior_blockers_resolved" 'prior_blockers_resolved'
build_has "convergence requires a clean pre-review on the final HEAD" \
  'a clean `pre-review` on the final HEAD'
build_has "accepted_with_residuals exemption is stated" 'accepted_with_residuals'
build_has "residual BLOCKERs are recorded instead of re-entering the loop" \
  'recorded as residuals instead of re-entering the loop'
build_has "re-entry after iteration 3 goes to the escape hatch" \
  'never a 4th automatic iteration'
CONV_SECTION="$(awk '/^## On convergence/{grab=1} grab{print}' "$BUILD_MD")"
conv_line() { printf '%s\n' "$CONV_SECTION" | grep -nF -- "$1" | head -1 | cut -d: -f1; }
STRAGGLER_LINE="$(conv_line 'straggler')"
PRE_LINE="$(conv_line 'a clean `pre-review` on the final HEAD')"
COMPLETE_LINE="$(conv_line '--require 3:complete')"
if [ -n "$STRAGGLER_LINE" ] && [ -n "$PRE_LINE" ] && [ -n "$COMPLETE_LINE" ] \
   && [ "$STRAGGLER_LINE" -lt "$PRE_LINE" ] && [ "$PRE_LINE" -lt "$COMPLETE_LINE" ]; then
  pass "03-build: On convergence orders straggler step, then clean pre-review, then the 3:complete write"
else
  fail "03-build: On convergence orders straggler step, then clean pre-review, then the 3:complete write"
fi
if grep -qF 'test_weakening_justifications' "$REPO_ROOT/lib/state.md"; then
  pass "state.md documents metadata.test_weakening_justifications"
else
  fail "state.md documents metadata.test_weakening_justifications"
fi
}

# --- 1d. DOER-3 cost per ticket: contract greps on the prose call sites. Fixed
# strings on purpose; they ARE the contract between the skills and cost.sh.
# md_section <file> <heading-prefix>: from the heading line up to (excluding)
# the next heading of the same or a shallower level.
md_section() {
  awk -v prefix="$2" '
    function level(line,   n) { n = 0; while (substr(line, n + 1, 1) == "#") n++; return n }
    index($0, prefix) == 1 && !grab { grab = 1; lvl = level($0); print; next }
    grab && /^#+ / && level($0) <= lvl { grab = 0 }
    grab { print }
  ' "$1"
}
# Read by both prose sections.
AC_STEP3="$(md_section "$REPO_ROOT/skills/doer/stages/01-ac.md" '## Step 3.')"
# The dispatcher plus its stage files, read as one document.
BUGFIX_MD="$TMPDIR_TEST/bugfix.md"
cat "$REPO_ROOT/skills/bugfix/SKILL.md" "$REPO_ROOT"/skills/bugfix/stages/*.md > "$BUGFIX_MD"
BUGFIX_STAGE0="$(md_section "$BUGFIX_MD" '## Stage 0')"
BUGFIX_SPIKE="$(md_section "$BUGFIX_MD" '### `not_app_bug`')"
BUGFIX_STAGE6="$(md_section "$BUGFIX_MD" '## Stage 6')"

sec_prose_stages() {
cost_has() { # cost_has <desc> <text> <fixed-string>
  if printf '%s\n' "$2" | grep -qF -- "$3"; then pass "cost prose: $1"; else fail "cost prose: $1"; fi
}
COST_ENTER='lib/helpers/cost.sh" enter'
COST_RECORD='lib/helpers/cost.sh" record'
COST_UNKNOWN='lib/helpers/cost.sh" unknown'
COST_SLURP='--slurpfile cost'
COST_SET='.cost = $cost[0]'

AC_STEP1="$(md_section "$REPO_ROOT/skills/doer/stages/01-ac.md" '## Step 1.')"
cost_has "01-ac.md Step 1 registers the session with cost.sh enter" "$AC_STEP1" "$COST_ENTER"
cost_has "01-ac.md Step 3 init passes --track-cost" "$AC_STEP3" 'init "<TICKET-ID>" --track-cost'
cost_has "_resume.md registers the session with cost.sh enter" "$(cat "$REPO_ROOT/skills/doer/stages/_resume.md")" "$COST_ENTER"

WRAPUP_STEP8="$(md_section "$REPO_ROOT/skills/doer/stages/05-wrapup.md" '## 8.')"
cost_has "05-wrapup.md Step 8 runs cost.sh record" "$WRAPUP_STEP8" "$COST_RECORD"
cost_has "05-wrapup.md Step 8 falls back to cost.sh unknown" "$WRAPUP_STEP8" "$COST_UNKNOWN"
cost_has "05-wrapup.md Step 8 passes the record with --slurpfile cost" "$WRAPUP_STEP8" "$COST_SLURP"
cost_has "05-wrapup.md Step 8 stores it as .cost = \$cost[0]" "$WRAPUP_STEP8" "$COST_SET"
cost_has "05-wrapup.md Step 8 says a close is never blocked by cost" "$WRAPUP_STEP8" 'never blocked by cost'

cost_has "bugfix Stage 0 init passes --track-cost" "$BUGFIX_STAGE0" '--file bugfix.json --track-cost'
cost_has "bugfix Stage 0 resume registers the session with cost.sh enter" "$BUGFIX_STAGE0" "$COST_ENTER"
cost_has "bugfix Stage 0 creates the scratch with cost.sh enter before init" "$BUGFIX_STAGE0" 'cost-entry.json'
cost_has "bugfix spike close records cost with cost.sh record" "$BUGFIX_SPIKE" "$COST_RECORD"
cost_has "bugfix spike close stores .cost = \$cost[0]" "$BUGFIX_SPIKE" "$COST_SET"
cost_has "bugfix spike close falls back to cost.sh unknown" "$BUGFIX_SPIKE" "$COST_UNKNOWN"
cost_has "bugfix Stage 6 close records cost with cost.sh record" "$BUGFIX_STAGE6" "$COST_RECORD"
cost_has "bugfix Stage 6 close stores .cost = \$cost[0]" "$BUGFIX_STAGE6" "$COST_SET"
cost_has "bugfix Stage 6 close falls back to cost.sh unknown" "$BUGFIX_STAGE6" "$COST_UNKNOWN"

# DOER-13: bounded suite output. Prose contract between the stage files and bounded.sh.
bp_has() { # bp_has <desc> <text> <fixed-string>
  if printf '%s\n' "$2" | grep -qF -- "$3"; then pass "bounded prose: $1"; else fail "bounded prose: $1"; fi
}
bp_lacks_re() { # bp_lacks_re <desc> <text> <extended-regex>
  if printf '%s\n' "$2" | grep -qE -- "$3"; then fail "bounded prose: $1"; else pass "bounded prose: $1"; fi
}
BP_PLAN_FILE="$REPO_ROOT/skills/doer/stages/02-plan.md"
BP_AC_FILE="$REPO_ROOT/skills/doer/stages/01-ac.md"
BP_BUILD_FILE="$REPO_ROOT/skills/doer/stages/03-build.md"
BP_WRAPUP_FILE="$REPO_ROOT/skills/doer/stages/05-wrapup.md"
BP_BUGFIX_FILE="$BUGFIX_MD"
BP_PLAN_SECTION="$(md_section "$BP_PLAN_FILE" '## Mechanical steps through scripts')"
BP_AC_STEP4="$(md_section "$BP_AC_FILE" '## Step 4.')"
BP_BUILD_CONV="$(md_section "$BP_BUILD_FILE" '## On convergence')"
BP_BUGFIX_SUITE="$(grep '^4\. Run the full relevant suite' "$BP_BUGFIX_FILE")"
BP_BUGFIX_WRITE="$(grep '^1\. Write every test' "$BP_BUGFIX_FILE")"

bp_has "02-plan.md has the Mechanical steps section" "$BP_PLAN_SECTION" '## Mechanical steps through scripts'
bp_has "02-plan section states the 8,000 character threshold" "$BP_PLAN_SECTION" '8,000 characters'
bp_has "02-plan section states the 3 or more chained calls rule" "$BP_PLAN_SECTION" '3 or more'
bp_has "02-plan section holds the inventory table header" "$BP_PLAN_SECTION" '| Step | Raw output | (a) | (b) | Decision |'
bp_has "02-plan section states the 55 line cap" "$BP_PLAN_SECTION" '55 lines'
bp_has "02-plan section states the 16,000 character FAIL section" "$BP_PLAN_SECTION" '16,000'
bp_has "02-plan section states the 27,000 character total" "$BP_PLAN_SECTION" '27,000'
bp_has "02-plan section names the fails file" "$BP_PLAN_SECTION" '.doer/bounded-fails.txt'
bp_has "02-plan section is honest about the redaction limit" "$BP_PLAN_SECTION" 'not guaranteed'
bp_has "02-plan section names the redaction marker" "$BP_PLAN_SECTION" '[REDACTED]'
bp_lacks_re "02-plan section carries no ticket id" "$BP_PLAN_SECTION" 'DOER-'
bp_lacks_re "02-plan section carries no requirement label" "$BP_PLAN_SECTION" '\bAC-[0-9]+\b'
for bp_file in "$BP_PLAN_FILE" "$BP_AC_FILE"; do
  bp_lacks_re "$(basename "$(dirname "$bp_file")")/$(basename "$bp_file") never names the pre-review script call literally" "$(cat "$bp_file")" 'stage-checks\.sh"? pre-review'
done

for bp_pair in "03-build On convergence:$BP_BUILD_CONV" "01-ac Step 4:$BP_AC_STEP4" "bugfix full suite step:$BP_BUGFIX_SUITE"; do
  bp_name="${bp_pair%%:*}"
  bp_text="${bp_pair#*:}"
  bp_has "$bp_name calls bounded.sh run" "$bp_text" 'bounded.sh run'
  bp_has "$bp_name uses the 540 second timeout" "$bp_text" '--timeout 540'
  bp_has "$bp_name uses the sh -c single-quoted form" "$bp_text" "sh -c '"
  bp_has "$bp_name states the failed status" "$bp_text" '`failed`'
  bp_has "$bp_name states the timeout status" "$bp_text" '`timeout`'
  bp_has "$bp_name states the error status" "$bp_text" '`error`'
  bp_lacks_re "$bp_name carries no requirement label" "$bp_text" '\bAC-[0-9]+\b'
done

bp_lacks_re "bugfix run-the-tests-first step does not call bounded.sh" "$BP_BUGFIX_WRITE" 'bounded\.sh'
bp_lacks_re "05-wrapup.md does not mention bounded.sh" "$(cat "$BP_WRAPUP_FILE")" 'bounded\.sh'
bp_has "03-build keeps the raw test command for last_green_test_command" "$(cat "$BP_BUILD_FILE")" \
  '`last_green_test_command` is the raw `metadata.test_command`, never the `bounded.sh` wrapper'
BP_ASK_LINE="$(printf '%s\n' "$BP_AC_STEP4" | grep -niE -m1 'ask once' | cut -d: -f1)"
BP_CALL_LINE="$(printf '%s\n' "$BP_AC_STEP4" | grep -nF -m1 'bounded.sh run' | cut -d: -f1)"
if [ -n "$BP_ASK_LINE" ] && [ -n "$BP_CALL_LINE" ] && [ "$BP_ASK_LINE" -le "$BP_CALL_LINE" ]; then
  pass "bounded prose: 01-ac Step 4 applies the ask-once persist rule before the call"
else
  fail "bounded prose: 01-ac Step 4 applies the ask-once persist rule before the call"
fi

# DOER-9: the stage files offer the detected stack commands before asking, and the
# protologs skill names the Rust and Swift calls that protolog-restore.py cleans up.
SD_SKILL_TEXT="$(cat "$REPO_ROOT/skills/doer/SKILL.md")"
SD_PROTOLOGS_TEXT="$(cat "$REPO_ROOT/skills/protologs/SKILL.md")"
bp_has "SKILL.md offers the detected commands before asking" "$SD_SKILL_TEXT" 'stack-detect.sh" detect'
bp_has "03-build offers the detected commands before asking" "$(cat "$BP_BUILD_FILE")" 'stack-detect.sh" detect'
bp_has "01-ac Step 4 offers the detected commands before asking" "$BP_AC_STEP4" 'stack-detect.sh" detect'
bp_has "03-build never asks for a command detect also returned null for" "$(cat "$BP_BUILD_FILE")" 'is never asked in Stage 3'
bp_has "03-build names the missing tool detail" "$(cat "$BP_BUILD_FILE")" 'tool missing'
SD_AC_ASK="$(printf '%s\n' "$BP_AC_STEP4" | grep -niE -m1 'ask once' | cut -d: -f1)"
SD_AC_DETECT="$(printf '%s\n' "$BP_AC_STEP4" | grep -nF -m1 'stack-detect.sh" detect' | cut -d: -f1)"
if [ -n "$SD_AC_ASK" ] && [ -n "$SD_AC_DETECT" ] && [ "$SD_AC_ASK" -le "$SD_AC_DETECT" ] && [ "$SD_AC_ASK" -le "$BP_CALL_LINE" ]; then
  pass "stack prose: 01-ac Step 4 keeps ask once ahead of the detect call and the bounded call"
else
  fail "stack prose: 01-ac Step 4 keeps ask once ahead of the detect call and the bounded call"
fi
bp_lacks_re "01-ac Step 4 stays free of requirement labels with the detect text" "$BP_AC_STEP4" '\bAC-[0-9]+\b'
bp_has "protologs names the Rust log macro" "$SD_PROTOLOGS_TEXT" 'log::info!("PROTOLOG - '
bp_has "protologs names the Rust tracing macro" "$SD_PROTOLOGS_TEXT" 'tracing::info!("PROTOLOG - '
bp_has "protologs names the Rust eprintln fallback" "$SD_PROTOLOGS_TEXT" 'eprintln!("PROTOLOG - '
bp_has "protologs names the Swift Logger call" "$SD_PROTOLOGS_TEXT" 'Logger().notice("PROTOLOG - '
bp_has "protologs says the Swift Logger needs the os import and not swift-log" "$SD_PROTOLOGS_TEXT" 'import Logging'
bp_has "protologs says how to see Swift Logger lines" "$SD_PROTOLOGS_TEXT" 'log stream --predicate'
bp_lacks_re "protologs rule 3 no longer forbids the Rust and Swift calls" "$SD_PROTOLOGS_TEXT" 'only permitted change is println/print/console\.log lines'
bp_has "CHANGELOG has a 7.25.0 heading" "$(cat "$REPO_ROOT/CHANGELOG.md")" '## 7.25.0'

# DOER-10: only the two PR-description writers run on the light model (read budget 0, no code written or judged);
# the clause keeps a prompt that could pass the long-prompt threshold on the session model.
HAIKU_MODEL='`cap:subagent` with `model: "light"` on every dispatch of this writer, rewrite rounds included'
HAIKU_CLAUSE='omit `model`'
HAIKU_LIMIT='100 KB'
WRAPUP_STEP6="$(md_section "$REPO_ROOT/skills/doer/stages/05-pr.md" '## PR description')"
for haiku_section in "WRAPUP_STEP6:05-wrapup.md Step 6 PR writer" "BUGFIX_STAGE6:bugfix Stage 6 PR writer"; do
  haiku_var="${haiku_section%%:*}"
  haiku_text="${!haiku_var}"
  haiku_desc="${haiku_section#*:}"
  for haiku_needle in "$HAIKU_MODEL" "$HAIKU_CLAUSE" "$HAIKU_LIMIT"; do
    if printf '%s\n' "$haiku_text" | grep -qF -- "$haiku_needle"; then pass "model prose: $haiku_desc names $haiku_needle"; else fail "model prose: $haiku_desc names $haiku_needle"; fi
  done
done
HAIKU_FILES="$(cd "$REPO_ROOT" && grep -rlF 'model: "' skills lib 2>/dev/null | sort | tr '\n' ' ')"
if [ "$HAIKU_FILES" = "skills/bugfix/SKILL.md skills/bugfix/stages/4-verdict.md skills/bugfix/stages/6-deliver.md skills/doer/SKILL.md skills/doer/stages/02-plan.md skills/doer/stages/05-pr.md " ]; then
  pass "model prose: only the planners and the PR writers name a subagent model"
else
  fail "model prose: only the planners and the PR writers name a subagent model (found: $HAIKU_FILES)"
fi
for plan_doc in skills/doer/stages/02-plan.md skills/bugfix/stages/4-verdict.md; do
  if grep -qF 'model: "plan"' "$REPO_ROOT/$plan_doc"; then pass "plan author: $plan_doc dispatches the planning model"; else fail "plan author: $plan_doc dispatches the planning model"; fi
done
if [ "$(jq -r '.models.plan + " " + .models.light' "$REPO_ROOT/lib/engines/claude.json")" = "opus haiku" ]; then
  pass "plan author: Claude Code still plans on opus and writes PR text on haiku"
else
  fail "plan author: Claude Code still plans on opus and writes PR text on haiku"
fi
if sed '/^Branch on `verdict`/,$d' "$REPO_ROOT/skills/bugfix/stages/5-execute.md" | grep -qF 'stage-checks.sh" plan-model'; then
  pass "plan author: bugfix Stage 5 calls plan-model before branching"
else
  fail "plan author: bugfix Stage 5 calls plan-model before branching"
fi

ANALYZE_CONFIRM="$(md_section "$REPO_ROOT/skills/bugfix/analyze.md" '## 4. Confirm')"
cost_has "analyze.md Confirm write records cost with cost.sh record" "$ANALYZE_CONFIRM" "$COST_RECORD"
cost_has "analyze.md Confirm write stores .cost = \$cost[0]" "$ANALYZE_CONFIRM" "$COST_SET"
cost_has "analyze.md Confirm write falls back to cost.sh unknown" "$ANALYZE_CONFIRM" "$COST_UNKNOWN"
cost_has "analyze.md Confirm write passes --slurpfile cost" "$ANALYZE_CONFIRM" "$COST_SLURP"

if grep -qF 'cost_sessions' "$REPO_ROOT/lib/state.md"; then
  pass "state.md documents cost_sessions"
else
  fail "state.md documents cost_sessions"
fi
}

sec_helper_contract() {
# --- 1e. DOER-5: helper-contract.sh rejects a squash gate chained with the squash,
# and a check whose exit 2 is not explained. Each mutation runs on a copy of
# skills/, lib/ and hooks/ and must fail with the specific contract line; the
# unmutated copy must pass, so a failure cannot come from an unrelated check.
contract_dir() {
  local tmp
  tmp="$(mktemp -d)"
  cp -R "$REPO_ROOT/skills" "$REPO_ROOT/lib" "$REPO_ROOT/hooks" "$tmp/"
  printf '%s' "$tmp"
}

# contract_mutation_fails <desc> <expected FAIL fragment> <file> <old> <new>
contract_mutation_fails() {
  local desc="$1" expected="$2" rel="$3" old="$4" new="$5" tmp out
  tmp="$(contract_dir)"
  if ! replace_once "$tmp/$rel" "$old" "$new"; then
    fail "$desc (mutation did not apply; the text it targets is missing or ambiguous)"
    rm -rf "$tmp"
    return
  fi
  out="$(bash "$HELPER_CHECKER" "$tmp" 2>&1)"
  if [ $? -ne 0 ] && printf '%s\n' "$out" | grep -qF -- "FAIL  $expected"; then
    pass "$desc"
  else
    fail "$desc" "expected the line 'FAIL  $expected'"
  fi
  rm -rf "$tmp"
}

CONTRACT_COPY="$(contract_dir)"
if bash "$HELPER_CHECKER" "$CONTRACT_COPY" >/dev/null 2>&1; then
  pass "helper-contract.sh passes on an unmutated copy of the tree"
else
  fail "helper-contract.sh passes on an unmutated copy of the tree"
fi
rm -rf "$CONTRACT_COPY"

GATE_CHAIN=' && "${DOER_ROOT}/lib/helpers/git-ops.sh" squash <base> T-1 doer'
contract_mutation_fails "contract: the gate chained with the squash in the 05-wrapup fence is rejected" \
  'squash-gate contract: skills/doer/stages/05-wrapup.md' \
  skills/doer/stages/05-wrapup.md 'squash-gate <base>' "squash-gate <base>$GATE_CHAIN"
contract_mutation_fails "contract: the gate chained with the squash in the indented bugfix fence is rejected" \
  'squash-gate contract: skills/bugfix/stages/6-deliver.md' \
  skills/bugfix/stages/6-deliver.md 'squash-gate <base>' "squash-gate <base>$GATE_CHAIN"
contract_mutation_fails "contract: the gate chained in inline code in prose is rejected" \
  'squash-gate contract: skills/doer/stages/05-wrapup.md' \
  skills/doer/stages/05-wrapup.md 'Exit 1 or 2: STOP.' 'Exit 1 or 2: STOP. (Shortcut: `git-checks.sh" squash-gate <base> && git-ops.sh squash`.)'
contract_mutation_fails "contract: the gate chained on an indented code line is rejected" \
  'squash-gate contract: skills/doer/stages/05-wrapup.md' \
  skills/doer/stages/05-wrapup.md 'Exit 1 or 2: STOP.' '    git-checks.sh" squash-gate <base> && git-ops.sh squash
Exit 1 or 2: STOP.'
contract_mutation_fails "contract: a gate split by a line continuation is rejected" \
  'squash-gate contract: skills/bugfix/stages/6-deliver.md' \
  skills/bugfix/stages/6-deliver.md 'squash-gate <base>' 'squash-gate <base> \
   && git-ops.sh" squash <base> T-1 bugfix'
contract_mutation_fails "contract: dropping 'as its own Bash command' from the bugfix skill is rejected" \
  "squash-gate contract: skills/bugfix/stages/6-deliver.md: missing the sentence 'as its own Bash command'" \
  skills/bugfix/stages/6-deliver.md 'as its own Bash command' 'alone'
contract_mutation_fails "contract: dropping the exit 2 sentence from _commands.md is rejected" \
  'exit-2 contract: skills/doer/stages/_commands.md' \
  skills/doer/stages/_commands.md 'Exit 2 means the base is unusable or git failed' 'Exit codes are documented elsewhere'
contract_mutation_fails "contract: piping doer-history in 05-wrapup is rejected" \
  'exit-2 contract: skills/doer/stages/05-wrapup.md' \
  skills/doer/stages/05-wrapup.md 'git-checks.sh" doer-history <base>' 'git-checks.sh" doer-history <base> | wc -l'
}

sec_mutations() {
# --- 2. Mutation fixtures, one per finding from the crosscheck rounds. ---
mutate_and_expect_fail "mutation: distinctness rule removed from Step 5" mut_drop_distinctness_rule
mutate_and_expect_fail "mutation: merge_into_candidate_id domain swapped C- -> AC-" mut_id_domain_swap
mutate_and_expect_fail "mutation: candidates catalog dropped from lib/state.md" mut_drop_candidates_from_state
mutate_and_expect_fail "mutation: pause leaves the stage pending instead of in_progress" mut_pause_leaves_pending
mutate_and_expect_fail "mutation: 3-7 numeric AC range reintroduced" mut_reintroduce_numeric_range
mutate_and_expect_fail "mutation: bold AC label requirement dropped" mut_drop_bold_label_rule
mutate_and_expect_fail "mutation: GIVEN/WHEN/THEN collapsed to one line" mut_collapse_clauses_one_line
mutate_and_expect_fail "mutation: three-U+00A0 indent replaced with plain ASCII spaces" mut_replace_nbsp_with_ascii_space
mutate_and_expect_fail "mutation: correspondence table shown unconditionally (raw_acs gate dropped)" mut_table_shown_unconditionally
}

sec_prose_rest() {
# --- 1e. Per-ticket --no-pr parameter: prose contracts. Fixed strings on
# purpose; they ARE the contract between the skills, lib/state.md and metadata.sh.
np_has() { # np_has <desc> <text> <fixed-string>
  if printf '%s\n' "$2" | grep -qF -- "$3"; then pass "no-pr prose: $1"; else fail "no-pr prose: $1"; fi
}
np_lacks() { # np_lacks <desc> <text> <fixed-string>
  if printf '%s\n' "$2" | grep -qF -- "$3"; then fail "no-pr prose: $1"; else pass "no-pr prose: $1"; fi
}
# np_closing_line <desc> <text>: the one no-PR closing line (merge <branch> into <base>)
# must offer a push on approval and never mention a PR. Absent line fails.
np_closing_line() {
  local line
  line="$(printf '%s\n' "$2" | grep -F 'merge `<branch>` into `<base>`')"
  if [ -n "$line" ] && printf '%s' "$line" | grep -qF 'push' && printf '%s' "$line" | grep -qF 'when you approve' \
     && ! printf '%s' "$line" | grep -qF 'PR'; then pass "no-pr prose: $1"; else fail "no-pr prose: $1"; fi
}

DOER_SKILL_MD="$REPO_ROOT/skills/doer/SKILL.md"
WRAPUP_MD="$REPO_ROOT/skills/doer/stages/05-wrapup.md"
DOER_FRONT="$(awk 'NR==1&&/^---$/{f=1;next} f&&/^---$/{exit} f' "$DOER_SKILL_MD")"
DOER_DISPATCH="$(md_section "$DOER_SKILL_MD" '## Entry-point dispatch')"
np_has "doer description mentions --no-pr" "$DOER_FRONT" '--no-pr'
np_has "doer dispatch shows <ID> [--no-pr]" "$DOER_DISPATCH" '<ID> [--no-pr]'
np_has "doer dispatch mentions --no-pr" "$DOER_DISPATCH" '--no-pr'
np_has "doer dispatch says a resume --no-pr is ignored" "$DOER_DISPATCH" 'ignored'
np_has "01-ac Step 3 records no_pr" "$AC_STEP3" 'no_pr'

STATE_TEXT="$(cat "$REPO_ROOT/$STATE_REL")"
np_has "state.md documents no_pr" "$STATE_TEXT" 'no_pr'
if grep -F 'no_pr' "$REPO_ROOT/$STATE_REL" | grep -qF 'absent'; then pass "no-pr prose: state.md says absent no_pr means the PR flow"; else fail "no-pr prose: state.md says absent no_pr means the PR flow"; fi

WRAPUP_INTRO="$(sed -n 3p "$WRAPUP_MD")"
WRAPUP_STEP5="$(md_section "$WRAPUP_MD" '## 5.')"
WRAPUP_STEP6="$(md_section "$WRAPUP_MD" '## 6.'; md_section "$REPO_ROOT/skills/doer/stages/05-pr.md" '## PR description')"
WRAPUP_TEXT="$(cat "$WRAPUP_MD")"
WRAPUP_NOPR_PARA="$(printf '%s\n' "$WRAPUP_STEP6" | grep -F '**No-PR.**')"
np_has "wrapup intro says step 6 is skipped in no-PR mode" "$WRAPUP_INTRO" 'In no-PR mode step 6 is skipped with a recorded one-line message instead of a reply.'
np_has "wrapup step 5 defines PR-ready for no-PR mode" "$WRAPUP_STEP5" 'In no-PR mode (`metadata.no_pr` is true) read "PR-ready" as: one commit on top of the base branch.'
np_has "wrapup step 5 keeps the three candidates" "$WRAPUP_STEP5" 'Draft THREE candidates'
np_has "wrapup step 5 keeps the squash gate offer" "$WRAPUP_STEP5" 'Squash gate, then offer to squash now'
np_has "wrapup step 5 keeps the squash command" "$WRAPUP_STEP5" 'git-ops.sh" squash <base> <TICKET-ID> doer'
np_has "wrapup step 5 keeps the squash sentence" "$WRAPUP_STEP5" 'The dev squashes the per-stage commits into one PR-ready commit.'
np_has "wrapup step 6 has a No-PR paragraph" "$WRAPUP_NOPR_PARA" '**No-PR.**'
np_has "wrapup step 6 No-PR paragraph keys on metadata.no_pr" "$WRAPUP_NOPR_PARA" 'metadata.no_pr'
np_has "wrapup step 6 No-PR paragraph prints the skip message" "$WRAPUP_NOPR_PARA" 'PR description skipped: this ticket has no PR'
np_has "wrapup step 6 No-PR paragraph records via metadata.sh write" "$WRAPUP_NOPR_PARA" 'metadata.sh write'
np_has "wrapup step 6 No-PR paragraph stores \"skipped\"" "$WRAPUP_NOPR_PARA" '"skipped"'
np_has "wrapup step 6 keeps pr-templates" "$WRAPUP_STEP6" 'git-checks.sh" pr-templates'
np_has "wrapup step 6 keeps the writer Agent dispatch" "$WRAPUP_STEP6" 'Dispatch a PR-description writer `cap:subagent`'
np_has "wrapup step 6 keeps the approval question" "$WRAPUP_STEP6" 'keep it as is, or want changes?'
np_has "wrapup step 8 precondition accepts \"skipped\"" "$(md_section "$WRAPUP_MD" '## 8.')" 'Precondition: step 6 has the dev'"'"'s explicit approval of the PR description (or `"skipped"`)'
np_has "wrapup keeps the default closing line" "$WRAPUP_TEXT" 'Run your pre-commit checks, use the commit message and PR description above, then push and open the PR manually (or keep everything as is).'
np_closing_line "wrapup has a no-PR closing line without PR wording" "$WRAPUP_TEXT"

BUGFIX_FRONT="$(awk 'NR==1&&/^---$/{f=1;next} f&&/^---$/{exit} f' "$BUGFIX_MD")"
BUGFIX_TEXT="$(cat "$BUGFIX_MD")"
np_has "bugfix description mentions --no-pr" "$BUGFIX_FRONT" '--no-pr'
np_has "bugfix Stage 0 mentions --no-pr" "$BUGFIX_STAGE0" '--no-pr'
np_has "bugfix Stage 0 records no_pr" "$BUGFIX_STAGE0" 'no_pr'
np_has "bugfix Stage 0 says a resume --no-pr is ignored" "$BUGFIX_STAGE0" 'ignored'
np_has "bugfix schema carries \"no_pr\": false" "$BUGFIX_TEXT" '"no_pr": false'
np_has "bugfix Stage 6 has a No-PR clause" "$BUGFIX_STAGE6" '**No-PR.**'
np_has "bugfix Stage 6 prints the skip message" "$BUGFIX_STAGE6" 'PR description skipped: this ticket has no PR'
np_has "bugfix Stage 6 stores \"skipped\"" "$BUGFIX_STAGE6" '"skipped"'
np_has "bugfix Stage 6 keeps pr-templates" "$BUGFIX_STAGE6" 'pr-templates'
np_has "bugfix Stage 6 keeps the approval question" "$BUGFIX_STAGE6" 'keep it as is, or want changes?'
np_has "bugfix Stage 6 keeps the squash gate offer" "$BUGFIX_STAGE6" 'Squash gate, then offer to squash now'
np_has "bugfix Stage 6 step 10 precondition accepts \"skipped\"" "$BUGFIX_STAGE6" 'Precondition: step 9 has the dev'"'"'s explicit approval (or `"skipped"`)'
np_closing_line "bugfix Stage 6 has a no-PR closing line without PR wording" "$BUGFIX_STAGE6"
np_lacks "bugfix never says open the PR" "$BUGFIX_TEXT" 'open the PR'

np_has "README mentions --no-pr" "$(cat "$REPO_ROOT/README.md")" '--no-pr'
np_has "Stage 4 runs the cleanup on every tester path" "$(cat "$REPO_ROOT/skills/doer/stages/04-verify.md")" 'Cleanup (step 5) runs on every path, tester failure included'
np_has "Stage 3 shadow step runs the cleanup on every path" "$(cat "$REPO_ROOT/skills/doer/stages/03-build.md")" '`wk:protologs cleanup` on every path, tester failure included'
CHANGELOG_718="$(awk '/^## 7\.18\.0/{g=1;next} g&&/^## /{exit} g' "$REPO_ROOT/CHANGELOG.md")"
np_has "CHANGELOG has a 7.18.0 heading" "$(cat "$REPO_ROOT/CHANGELOG.md")" '## 7.18.0'
np_has "CHANGELOG 7.18.0 entry mentions --no-pr" "$CHANGELOG_718" '--no-pr'
np_has "CHANGELOG keeps the 7.17.1 heading" "$(cat "$REPO_ROOT/CHANGELOG.md")" '## 7.17.1'

# --- DOER-3: lessons about Doer open an issue on its repo (prose contract on 05-wrapup step 2, 01-ac, state, CHANGELOG) ---
# The step 2 template holds "## " headings inside a fence, so md_section would cut it short: take the range instead.
LI_WRAPUP_STEP2="$(awk '/^## 2\./{g=1} /^## 3\./{g=0} g' "$REPO_ROOT/skills/doer/stages/05-wrapup.md"; md_section "$REPO_ROOT/skills/doer/stages/05-pr.md" '## Lesson issues')"
li_prose() { # li_prose <desc> <text> <fixed-string>
  if printf '%s\n' "$2" | grep -qF -- "$3"; then pass "lesson-issue prose: $1"; else fail "lesson-issue prose: $1" "missing '$3'"; fi
}
li_prose_lacks() { # li_prose_lacks <desc> <text> <fixed-string>
  if printf '%s\n' "$2" | grep -qF -- "$3"; then fail "lesson-issue prose: $1" "found '$3'"; else pass "lesson-issue prose: $1"; fi
}
li_prose "step 2 classifies lessons as general or project" "$LI_WRAPUP_STEP2" 'general'
li_prose "step 2 writes scope: general into the frontmatter" "$LI_WRAPUP_STEP2" 'scope: general'
li_prose "step 2 writes scope: project into the frontmatter" "$LI_WRAPUP_STEP2" 'scope: project'
li_prose "step 2 records the stage where a general lesson happened" "$LI_WRAPUP_STEP2" 'stage: <1-5>'
for existing_key in 'slug:' 'captured_from:' 'captured_at:' 'skill_version:' 'when_it_applies:'; do
  li_prose "step 2 still lists the $existing_key frontmatter key" "$LI_WRAPUP_STEP2" "$existing_key"
done
li_prose "step 2 writes the lesson file before any issue work" "$LI_WRAPUP_STEP2" 'The lesson file is written before any of this'
li_prose "step 2 runs lesson-issue.py prepare" "$LI_WRAPUP_STEP2" 'lib/helpers/lesson-issue.py" prepare'
li_prose "step 2 runs lesson-issue.py send" "$LI_WRAPUP_STEP2" 'lib/helpers/lesson-issue.py" send'
li_prose "step 2 keeps the prepared file under .doer/tickets" "$LI_WRAPUP_STEP2" '.doer/tickets/<TICKET-ID>/lesson-issue-<slug>.json'
li_prose "step 2 passes the previewed hash to send" "$LI_WRAPUP_STEP2" '--sha'
li_prose "step 2 passes deny words" "$LI_WRAPUP_STEP2" '--deny'
li_prose "step 2 shows the title and text verbatim before asking" "$LI_WRAPUP_STEP2" 'title` AND `text` verbatim'
li_prose "step 2 names the account in a Yes/No question" "$LI_WRAPUP_STEP2" 'post as @'
li_prose "step 2 treats Other as a decline" "$LI_WRAPUP_STEP2" 'Other'
li_prose "step 2 says a decline sends nothing" "$LI_WRAPUP_STEP2" 'nothing was sent'
li_prose "step 2 says an unopened issue is narrated" "$LI_WRAPUP_STEP2" 'issue not opened'
li_prose "step 2 says the issue never blocks the ticket" "$LI_WRAPUP_STEP2" 'never blocks'
li_prose "step 2 says only the account and a lesson-free list happen before confirmation" "$LI_WRAPUP_STEP2" 'carrying nothing from the lesson'
li_prose "step 2 recovers prior results when re-entered" "$LI_WRAPUP_STEP2" 'lesson-issue-*.result'
li_prose "step 2 reuses a stored result" "$LI_WRAPUP_STEP2" 'stored'
li_prose "step 2 records scope and issue in lessons_captured" "$LI_WRAPUP_STEP2" '`issue`'
AC_STEP5="$(md_section "$REPO_ROOT/skills/doer/stages/01-ac.md" '## Step 5.')"
li_prose "01-ac Step 5 finds lessons with lessons.sh find" "$AC_STEP5" 'lib/helpers/lessons.sh" find'
li_prose_lacks "01-ac Step 5 no longer greps whole lesson files" "$AC_STEP5" 'grep -li'
li_prose "state.md documents the scope frontmatter field" "$(cat "$REPO_ROOT/lib/state.md")" 'scope: general|project'
li_prose "state.md documents the lesson-issue files" "$(cat "$REPO_ROOT/lib/state.md")" 'lesson-issue-<slug>.json'
CHANGELOG_721="$(awk '/^## 7\.21\.0/{g=1;next} g&&/^## /{exit} g' "$REPO_ROOT/CHANGELOG.md")"
li_prose "CHANGELOG has a 7.21.0 entry about lesson issues" "$CHANGELOG_721" 'issue'
li_prose "CHANGELOG 7.21.0 states the dedupe is the marker line, not a label" "$CHANGELOG_721" 'marker'
li_prose "CHANGELOG 7.21.0 states the label change to the ticket" "$CHANGELOG_721" 'label'
li_prose "AGENTS.md lists lesson-issue.py" "$(cat "$REPO_ROOT/AGENTS.md")" 'lesson-issue.py'
CHANGELOG_722="$(awk '/^## 7\.22\.0/{g=1;next} g&&/^## /{exit} g' "$REPO_ROOT/CHANGELOG.md")"
li_prose "CHANGELOG has a 7.22.0 entry about the privacy gate" "$CHANGELOG_722" 'privacy gate'
li_prose "CHANGELOG 7.22.0 names the new refusal kinds" "$CHANGELOG_722" 'IP address'
li_prose "CHANGELOG 7.22.0 names the mention rule" "$CHANGELOG_722" '@mention'
li_prose "CHANGELOG 7.22.0 states the spoofed-marker limit that remains" "$CHANGELOG_722" 'not authenticated'
li_prose "CHANGELOG 7.22.0 says old issues without sections stop deduplicating" "$CHANGELOG_722" 'without sections'
li_prose "CHANGELOG 7.22.0 states the remaining gate limits" "$CHANGELOG_722" 'Known limits'
CHANGELOG_726="$(awk '/^## 7\.26\.0/{g=1;next} g&&/^## /{exit} g' "$REPO_ROOT/CHANGELOG.md")"
li_prose "CHANGELOG has a 7.26.0 entry about the regression set" "$CHANGELOG_726" 'regression set'
li_prose "CHANGELOG 7.26.0 records the isolated-worktree deviation" "$CHANGELOG_726" 'worktree'
li_prose "AGENTS.md lists regression.py" "$(cat "$REPO_ROOT/AGENTS.md")" 'regression.py'

# --- DOER-5: per-ticket budget and hard stops (prose call sites, order, CHANGELOG limits) ---
hs_prose() { # hs_prose <desc> <text> <fixed-string>
  if printf '%s\n' "$2" | grep -qF -- "$3"; then pass "hard-stops prose: $1"; else fail "hard-stops prose: $1" "missing '$3'"; fi
}
hs_line() { # hs_line <file> <fixed-string>: first line number holding it, empty if none
  grep -nF -- "$2" "$1" | head -1 | cut -d: -f1
}
HS_DOER_DIR="$REPO_ROOT/skills/doer"
HS_SKILL_SECTION="$(md_section "$DOER_SKILL_MD" '## Hard stops')"
for hs_cmd in transition options stop recheck; do
  hs_prose "SKILL.md Hard stops names stage-checks.sh $hs_cmd" "$HS_SKILL_SECTION" "stage-checks.sh\" $hs_cmd"
done
hs_prose "SKILL.md calls stop at most once per gate-check" "$HS_SKILL_SECTION" 'at most once'
hs_prose "SKILL.md names the gate-check procedure" "$HS_SKILL_SECTION" 'gate-check'
hs_prose "SKILL.md maps test_command to its streak key" "$HS_SKILL_SECTION" '`test_command` to `pre-review:tests`'
hs_prose "SKILL.md maps lint_command to its streak key" "$HS_SKILL_SECTION" '`lint_command` to `pre-review:lint`'
hs_prose "SKILL.md maps typecheck_command to its streak key" "$HS_SKILL_SECTION" '`typecheck_command` to `pre-review:typecheck`'
hs_prose "SKILL.md says exit 2 means stop and report" "$HS_SKILL_SECTION" 'exit 2 means stop and report'
hs_prose "SKILL.md keeps the git exit-2 sentence for scope" "$HS_SKILL_SECTION" 'Exit 2 means the base is unusable or git failed'
hs_prose "SKILL.md clears a scope stop with a committed revert" "$HS_SKILL_SECTION" 'doer(<TICKET-ID>): revert out-of-scope <path>'
hs_prose "SKILL.md clears a scope stop by appending to plan.files" "$HS_SKILL_SECTION" 'append `{path, change: "edit", reason}`'
hs_prose "SKILL.md never passes a secrets detail to stop" "$HS_SKILL_SECTION" 'withheld'
hs_prose "SKILL.md implicit activation: a bare ok does not run recheck" "$(cat "$DOER_SKILL_MD")" 'while `.stop` is set'
SYNC_TEXT="$(cat "$REPO_ROOT/lib/sync.md")"
hs_prose "sync.md runs one transition per stage change" "$SYNC_TEXT" 'stage-checks.sh" transition "<TICKET-ID>" entry'
hs_prose "sync.md reads no stage file on a resume" "$SYNC_TEXT" 'it reads no stage file in the sync'
hs_prose "SKILL.md reads the stage file on a resume only after the transition" "$(cat "$DOER_SKILL_MD")" 'only at `_resume.md` step 7'
hs_prose "03-build never treats a lock that gave up as a failed suite" "$(cat "$HS_DOER_DIR/stages/03-build.md")" 'exit code 75'
if grep -qF '04-verify.md' "$HS_DOER_DIR/stages/03-build.md"; then fail "hard-stops prose: 03-build never names the Stage 4 file"; else pass "hard-stops prose: 03-build never names the Stage 4 file"; fi
hs_prose "sync.md says a hard stop ends the turn" "$SYNC_TEXT" 'a hard stop ends the turn'
hs_prose "sync.md says exit 2 means stop and report" "$SYNC_TEXT" 'exit 2 means stop and report'
NARRATION_TEXT="$(cat "$REPO_ROOT/lib/narration.md")"
hs_prose "narration.md lists the hard stop as a turn-ending event" "$NARRATION_TEXT" 'A hard stop'
hs_prose "narration.md: a bare ok only repeats the blocker" "$NARRATION_TEXT" 'only repeats the blocker'
hs_prose "narration.md says exit 2 means stop and report" "$NARRATION_TEXT" 'exit 2 means stop and report'
RESUME_MD="$HS_DOER_DIR/stages/_resume.md"
hs_acquire="$(hs_line "$RESUME_MD" 'workspace-guard.sh" acquire')"; hs_enter="$(hs_line "$RESUME_MD" 'cost.sh" enter')"
hs_transition="$(hs_line "$RESUME_MD" 'stage-checks.sh" transition')"
hs_reread="$(hs_line "$RESUME_MD" 'Read `metadata.json` again')"; hs_stagefile="$(hs_line "$RESUME_MD" "read the current stage's file")"
if [ -n "$hs_acquire" ] && [ -n "$hs_enter" ] && [ -n "$hs_transition" ] && [ -n "$hs_reread" ] && [ -n "$hs_stagefile" ] \
   && [ "$hs_acquire" -lt "$hs_enter" ] && [ "$hs_enter" -lt "$hs_transition" ] && [ "$hs_transition" -lt "$hs_reread" ] && [ "$hs_reread" -lt "$hs_stagefile" ]; then
  pass "hard-stops prose: _resume.md orders acquire, cost enter, transition, re-read, stage file"
else
  fail "hard-stops prose: _resume.md orders acquire, cost enter, transition, re-read, stage file" "lines: $hs_acquire $hs_enter $hs_transition $hs_reread $hs_stagefile"
fi
hs_prose "_resume.md: a blocked ticket never calls stop again" "$(cat "$RESUME_MD")" 'never calls `stop`'
hs_prose "_resume.md says exit 2 means stop and report" "$(cat "$RESUME_MD")" 'exit 2 means stop and report'
PLAN_STAGE_TEXT="$(cat "$HS_DOER_DIR/stages/02-plan.md")"
hs_prose "02-plan runs the gate-check after the plan gate" "$PLAN_STAGE_TEXT" 'gate-check'
hs_prose "02-plan lists test files in plan.files" "$PLAN_STAGE_TEXT" 'test files included'
BUILD_STAGE_TEXT="$(cat "$HS_DOER_DIR/stages/03-build.md")"
hs_prose "03-build runs pre-review at the end of every iteration" "$BUILD_STAGE_TEXT" 'at the end of every iteration'
hs_prose "03-build says with or without a commit" "$BUILD_STAGE_TEXT" 'with or without a commit'
hs_prose "03-build runs the gate-check after each gate" "$BUILD_STAGE_TEXT" 'gate-check'
hs_prose "03-build keeps the residuals sentence and adds the 3-in-a-row stop" "$BUILD_STAGE_TEXT" 'unless the same check has failed 3 times in a row'
hs_prose "03-build replaces the INFO clause with the scope stop" "$BUILD_STAGE_TEXT" 'pre-review --base "<base>"'
if printf '%s\n' "$BUILD_STAGE_TEXT" | grep -qF 'is INFO for the reviewer'; then fail "hard-stops prose: 03-build no longer calls an out-of-plan file INFO"; else pass "hard-stops prose: 03-build no longer calls an out-of-plan file INFO"; fi
VERIFY_STAGE_TEXT="$(cat "$HS_DOER_DIR/stages/04-verify.md")"
hs_prose "04-verify runs budget after a quick fix" "$VERIFY_STAGE_TEXT" 'stage-checks.sh" budget'
hs_prose "04-verify runs scope after cleanup" "$(printf '%s\n' "$VERIFY_STAGE_TEXT" | grep -F 'stage-checks.sh" scope')" 'after cleanup'
AC_STAGE_TEXT="$(cat "$HS_DOER_DIR/stages/01-ac.md")"
hs_prose "01-ac pins the tracker kind literal" "$AC_STAGE_TEXT" 'kind: "jira"'
hs_prose "01-ac checks the Jira credentials before the fetch" "$AC_STAGE_TEXT" 'jira_auth_email'
if printf '%s\n' "$AC_STAGE_TEXT" | grep -qF 'stage-checks.sh" budget'; then fail "hard-stops prose: 01-ac has no budget call (the first checkpoint is the Sync into Stage 2)"; else pass "hard-stops prose: 01-ac has no budget call (the first checkpoint is the Sync into Stage 2)"; fi
hs_prose "loop.md says the hard stop wins over the iteration-3 hatch" "$(cat "$REPO_ROOT/lib/loop.md")" 'hard stop'
HS_STATE_TEXT="$(cat "$REPO_ROOT/lib/state.md")"
for hs_word in 'run-rules.md' 'timeout_minutes' 'run.streaks' '.stop' 'streak_keys'; do
  hs_prose "state.md documents $hs_word" "$HS_STATE_TEXT" "$hs_word"
done
hs_prose "jira.sh usage says the hard-stop comment is authorized" "$(cat "$REPO_ROOT/lib/helpers/jira.sh")" 'hard stop'
CHANGELOG_723="$(awk '/^## 7\.23\.0/{g=1;next} g&&/^## /{exit} g' "$REPO_ROOT/CHANGELOG.md")"
hs_prose "CHANGELOG has a 7.23.0 entry about the budget" "$CHANGELOG_723" 'budget'
hs_prose "CHANGELOG 7.23.0 states there is no in-session hard limit" "$CHANGELOG_723" 'in-session'
hs_prose "CHANGELOG 7.23.0 defines a turn and USD as lower bounds" "$CHANGELOG_723" 'lower bound'
hs_prose "CHANGELOG 7.23.0 says the timeout counts from created_at" "$CHANGELOG_723" 'created_at'
hs_prose "CHANGELOG 7.23.0 says the Stage 5 squash gate is not checked" "$CHANGELOG_723" 'squash'
hs_prose "CHANGELOG 7.23.0 says imported tickets without plan files are not scope-checked" "$CHANGELOG_723" 'not scope-checked'
hs_prose "CHANGELOG 7.23.0 states the escape hatch change" "$CHANGELOG_723" 'escape hatch'
hs_prose "CHANGELOG 7.23.0 says the last error is the gate's message" "$CHANGELOG_723" 'last error'

# --- DOER-8a: the state half of the nightly dream (CHANGELOG, docs, AGENTS, state prose) ---
CHANGELOG_727="$(awk '/^## 7\.27\.0/{g=1;next} g&&/^## /{exit} g' "$REPO_ROOT/CHANGELOG.md")"
hs_prose "CHANGELOG has a 7.27.0 entry about the dream state helper" "$CHANGELOG_727" 'dream_state.py'
hs_prose "CHANGELOG 7.27.0 names the branch" "$CHANGELOG_727" 'dream/YYYY-MM-DD'
hs_prose "CHANGELOG 7.27.0 says nothing is deleted" "$CHANGELOG_727" 'nothing is deleted'
hs_prose "CHANGELOG 7.27.0 states the closed vocabulary" "$CHANGELOG_727" 'closed vocabulary'
hs_prose "CHANGELOG 7.27.0 says the model half comes next" "$CHANGELOG_727" 'next release'
DREAM_DOC="$(cat "$REPO_ROOT/docs/dream.md" 2>/dev/null)"
hs_prose "docs/dream.md says where the reports live" "$DREAM_DOC" 'wk/dreams'
hs_prose "docs/dream.md states the recovery window" "$DREAM_DOC" 'before the next scheduled run'
hs_prose "docs/dream.md says a removed worktree loses its ticket" "$DREAM_DOC" 'worktree'
hs_prose "docs/dream.md states the privacy rule" "$DREAM_DOC" 'closed vocabulary'
hs_prose "AGENTS.md lists dream_state.py" "$(cat "$REPO_ROOT/AGENTS.md")" 'dream_state.py'
hs_prose "state.md documents the dream files" "$(cat "$REPO_ROOT/lib/state.md")" 'dream-seen.json'

# --- DOER-8b: the runner half of the nightly dream (CHANGELOG, README, docs, AGENTS prose) ---
CHANGELOG_728="$(awk '/^## 7\.28\.0/{g=1;next} g&&/^## /{exit} g' "$REPO_ROOT/CHANGELOG.md")"
hs_prose "CHANGELOG has a 7.28.0 entry about the dream runner" "$CHANGELOG_728" 'dream.py'
hs_prose "CHANGELOG 7.28.0 says there is no tool for the model" "$CHANGELOG_728" 'no tools'
hs_prose "CHANGELOG 7.28.0 says nothing is installed" "$CHANGELOG_728" 'not installed'
hs_prose "CHANGELOG 7.28.0 states the recovery window" "$CHANGELOG_728" 'before the next scheduled run'
hs_prose "CHANGELOG 7.28.0 keeps the work profile out" "$CHANGELOG_728" 'work profile'
README_TEXT="$(cat "$REPO_ROOT/README.md")"
hs_prose "README has a Nightly dream section" "$README_TEXT" '## Nightly dream'
hs_prose "README shows a launchd example" "$README_TEXT" 'launchd'
hs_prose "README says nothing is installed" "$README_TEXT" 'Nothing is installed'
hs_prose "README tells to rerun a failed night" "$README_TEXT" 'before the next scheduled run'
hs_prose "README asks to check the managed policy hooks first" "$README_TEXT" 'managed policy'
DREAM_DOC_B="$(cat "$REPO_ROOT/docs/dream.md" 2>/dev/null)"
hs_prose "docs/dream.md describes the runner" "$DREAM_DOC_B" 'lib/helpers/dream.py'
hs_prose "docs/dream.md states the managed policy precondition" "$DREAM_DOC_B" 'managed policy'
hs_prose "docs/dream.md says the text goes to the inference service" "$DREAM_DOC_B" 'inference service'
hs_prose "docs/dream.md no longer says the model half is next" "$(printf '%s' "$DREAM_DOC_B" | grep -c 'next release')" '0'
hs_prose "AGENTS.md lists dream.py" "$(cat "$REPO_ROOT/AGENTS.md")" 'dream.py'

# --- DOER-11: bugfix artifacts live in ~/Downloads/doer/<KEY>/ ---
dl_has() { # dl_has <desc> <text> <fixed-string>
  if printf '%s\n' "$2" | grep -qF -- "$3"; then pass "downloads: $1"; else fail "downloads: $1"; fi
}
# Per occurrence, not per line: the Stage 0 mkdir holds two paths on one line.
DL_ALL="$(git -C "$REPO_ROOT" grep --no-line-number -ohE 'Downloads/.{0,5}' -- . ':(exclude)CHANGELOG.md' ':(exclude)docs/CHANGELOG-archive-6x.md' ':(exclude).doer' ':(exclude)tests/skills.sh')"
# An empty match list means git grep itself broke, so it fails too.
if [ -n "$DL_ALL" ] && ! printf '%s\n' "$DL_ALL" | grep -qv '^Downloads/doer/'; then pass "downloads: no path outside Downloads/doer/"; else fail "downloads: no path outside Downloads/doer/"; fi

# Run the Stage 0 mkdir for real, with HOME and cwd inside a temp dir.
DL_MKDIR="$(printf '%s\n' "$BUGFIX_STAGE0" | grep -F 'mkdir -p' | sed 's/<KEY>/ABC-1/g')"
DL_TMP="$(mktemp -d)"
if [ "$(printf '%s\n' "$DL_MKDIR" | grep -c 'mkdir -p')" = "1" ] && (cd "$DL_TMP" && HOME="$DL_TMP" bash -c "$DL_MKDIR") \
   && [ -d "$DL_TMP/Downloads/doer/ABC-1/charles" ] && [ -d "$DL_TMP/Downloads/doer/ABC-1/screenshots" ] \
   && [ ! -e "$DL_TMP/Downloads/ABC-1" ]; then
  pass "downloads: Stage 0 mkdir creates charles and screenshots under Downloads/doer/<KEY>"
else
  fail "downloads: Stage 0 mkdir creates charles and screenshots under Downloads/doer/<KEY>"
fi
rm -rf "$DL_TMP"

# --- DOER-28: native plan mode in a ticket that runs alone ---
for plan_doc in skills/doer/stages/02-plan.md skills/bugfix/stages/4-verdict.md; do
  plan_text="$(cat "$REPO_ROOT/$plan_doc")"
  for fixed in 'plan_mode: native' 'plan-model' 'cap:plan-enter' 'cap:plan-exit' 'no subagent' 'ask nothing'; do
    hs_prose "$plan_doc: native run rule says '$fixed'" "$plan_text" "$fixed"
  done
done
for plan_doc in skills/doer/stages/02-plan.md skills/bugfix/stages/4-verdict.md skills/bugfix/analyze.md; do
  plan_text="$(cat "$REPO_ROOT/$plan_doc")"
  hs_prose "$plan_doc: points at what plan mode allows" "$plan_text" '`cap:plan-enter`'
done
PLAN_HOW="$(jq -r '.capabilities.plan.how' "$REPO_ROOT/lib/engines/claude.json")"
hs_prose "claude.json: Bash in auto mode only reads" "$PLAN_HOW" 'only to read: no redirection to a file, no install, no git write'
hs_prose "claude.json: Bash stays banned in other modes" "$PLAN_HOW" 'In every other permission mode never run a shell command'
MI_PLAN_LINE="$(grep -F 'cap:plan-enter' "$REPO_ROOT/lib/narration.md")"
hs_prose "narration.md: the unpublished plan question needs the native rule" "$MI_PLAN_LINE" 'plan_mode: native'
hs_prose "narration.md: the unpublished plan question needs unattended" "$MI_PLAN_LINE" 'unattended: true'
hs_prose "state.md documents cost.plan" "$STATE_TEXT" 'cost.plan'
hs_prose "state.md documents the kept plan" "$STATE_TEXT" 'approved plan kept'
hs_prose "CHANGELOG has a DOER-28 entry" "$(cat "$REPO_ROOT/CHANGELOG.md")" 'DOER-28'

dl_has "bugfix.json example artifacts_dir" "$BUGFIX_TEXT" '"artifacts_dir": "/Users/<user>/Downloads/doer/PDE-2779"'
dl_has "Stage 0 stores the expanded path" "$BUGFIX_STAGE0" '`/Users/<user>/Downloads/doer/<KEY>`, never a literal `$HOME`'
dl_has "Stage 2 downloads under artifacts_dir" "$(md_section "$BUGFIX_MD" '## Stage 2')" '"<artifacts_dir>/<path>"'
dl_has "Stage 2 converts under artifacts_dir" "$(md_section "$BUGFIX_MD" '## Stage 2')" '"<artifacts_dir>/<in.chls>" "<artifacts_dir>/<out.har>"'
dl_has "Stage 3 digests under artifacts_dir" "$(md_section "$BUGFIX_MD" '## Stage 3')" 'digest "<artifacts_dir>/<charles/name.har>"'
dl_has "Stage 3 reads screenshots under artifacts_dir" "$(md_section "$BUGFIX_MD" '## Stage 3')" '<artifacts_dir>/screenshots/'
dl_has "spike is written under artifacts_dir" "$BUGFIX_SPIKE" 'write `<artifacts_dir>/spike.md`'
dl_has "Jira comment reads the spike under artifacts_dir" "$(printf '%s\n' "$BUGFIX_SPIKE" | grep -F 'jira.sh" comment')" '"<artifacts_dir>/spike.md"'
dl_has "mini-spike template output path" "$(cat "$REPO_ROOT/skills/bugfix/templates/mini-spike.md")" '<artifacts_dir>/spike.md'
dl_has "Stage 6 hands replay the captures folder" "$BUGFIX_STAGE6" '`<artifacts_dir>/charles/`'
dl_has "replay prefers the handed folder, else the new default" "$(md_section "$REPO_ROOT/skills/replay/SKILL.md" '### Step 2 - Locate')" 'the folder `/wk:bugfix` hands over, else `~/Downloads/doer/<KEY>/charles/`'
CHANGELOG_730="$(awk '/^## 7\.30\.0/{g=1;next} g&&/^## /{exit} g' "$REPO_ROOT/CHANGELOG.md")"
dl_has "CHANGELOG has a 7.30.0 entry naming the new folder" "$CHANGELOG_730" 'Downloads/doer'
}

sec_version() {
# --- DOER-29: version-contract.sh on the real repo and on invented ones. ---
VERSION_OUT="$(bash "$VERSION_CHECKER" "$REPO_ROOT" 2>&1)"
if [ $? -eq 0 ]; then
  pass "version-contract.sh passes against the real repo"
else
  fail "version-contract.sh passes against the real repo"
  printf '%s\n' "$VERSION_OUT"
fi

vc_release() { # vc_release <version>: writes it in every file that carries it, in the current directory
  printf '{\n  "version": "%s"\n}\n' "$1" | tee .codex-plugin/plugin.json .antigravity-plugin/plugin.json > .claude-plugin/plugin.json
  printf -- '---\nversion: %s\n---\n' "$1" | tee skills/doer/SKILL.md > skills/bugfix/SKILL.md
  printf 'Plugin version %s. MIT licensed.\n' "$1" > README.md
  printf '# Changelog\n\n## %s\n\n- Entry.\n' "$1" > CHANGELOG.md
}
vc_commit() { git add -A && git commit -q --no-verify -m "$1"; }

# vc_case <desc> <expected exit> <expected output fragment> <commands>: runs the commands on a
# branch of a fresh repo whose origin/main is at version 1.2.3, then the checker.
vc_case() {
  local desc="$1" expected="$2" fragment="$3" commands="$4" tmp out code
  tmp="$(mktemp -d)"
  out="$(
    cd "$tmp" && git init -q -b main . && git config user.email t@example.test && git config user.name t \
      && mkdir -p .claude-plugin .codex-plugin .antigravity-plugin skills/doer skills/bugfix lib hooks tests docs && vc_release 1.2.3 \
      && echo base > lib/tool.sh && vc_commit base \
      && git update-ref refs/remotes/origin/main HEAD && git checkout -q -b work \
      && eval "$commands" && bash "$VERSION_CHECKER" "$tmp" 2>&1
  )"
  code=$?
  if [ "$code" -eq "$expected" ] && printf '%s\n' "$out" | grep -qF -- "$fragment"; then
    pass "version-contract: $desc"
  else
    fail "version-contract: $desc"
    printf '%s\n' "exit $code" "$out"
  fi
  rm -rf "$tmp"
}

VC_TODO='the next version is 1.3.0 (or 1.2.4 if it only fixes something), write it in: .claude-plugin/plugin.json .codex-plugin/plugin.json .antigravity-plugin/plugin.json skills/doer/SKILL.md skills/bugfix/SKILL.md README.md CHANGELOG.md'
vc_case "a tree equal to origin/main passes" 0 "0 failed" ':'
for shipped_dir in skills lib hooks commands; do
  vc_case "a change in $shipped_dir with the version of main fails and says what to do" 1 "of origin/main: $VC_TODO" \
    "mkdir -p $shipped_dir && echo new > $shipped_dir/new.md && vc_commit change"
done
vc_case "a change only in the Codex manifest needs a new version" 1 "changed: .codex-plugin/plugin.json" \
  'printf "{\n  \"version\": \"1.2.3\",\n  \"name\": \"x\"\n}\n" > .codex-plugin/plugin.json && vc_commit change'
vc_case "another version in the Codex manifest fails and names it" 1 "FAIL  .codex-plugin/plugin.json does not have version 1.3.0" \
  'vc_release 1.3.0 && printf "{\"version\": \"1.2.3\"}\n" > .codex-plugin/plugin.json && vc_commit change'
for shipped_path in hooks.json .antigravity-plugin/plugin.json; do
  vc_case "a change in $shipped_path with the version of main fails" 1 "of origin/main: $VC_TODO" \
    "mkdir -p \$(dirname $shipped_path) && echo new > $shipped_path && vc_commit change"
done
vc_case "an uncommitted change counts" 1 "changed: lib/tool.sh" 'echo edit > lib/tool.sh'
vc_case "a change with a higher version in every file passes" 0 "0 failed" \
  'echo edit > lib/tool.sh && vc_release 1.10.0 && vc_commit change'
vc_case "a new version missing in one file fails and names it" 1 "FAIL  README.md does not have version 1.3.0" \
  'vc_release 1.3.0 && echo "Plugin version 1.2.3. MIT licensed." > README.md && vc_commit change'
vc_case "a change only of tests and docs needs no version" 0 "0 failed" \
  'echo new > tests/new.sh && echo new > docs/new.md && vc_commit change'
vc_case "text under Unreleased fails and says what to do" 1 "text under Unreleased: $VC_TODO" \
  'printf "\n## Unreleased\n\n- Waiting.\n" >> CHANGELOG.md && vc_commit change'
VC_MAIN_MOVES='git checkout -q main && echo main > lib/other.sh && vc_release 1.3.0 && vc_commit main && git update-ref refs/remotes/origin/main HEAD && git checkout -q work'
vc_case "a branch behind main answers only for its own changes" 0 "0 failed" \
  "$VC_MAIN_MOVES && echo new > docs/new.md && vc_commit change"
vc_case "a version main already took fails with the one after it" 1 "the next version is 1.4.0" \
  "$VC_MAIN_MOVES && echo edit > lib/tool.sh && vc_release 1.3.0 && vc_commit change"
vc_case "without origin/main it fails and says how to fetch it" 1 "git fetch origin main:refs/remotes/origin/main" \
  'git update-ref -d refs/remotes/origin/main'
vc_case "text under Unreleased with the version already raised names that version" 1 \
  "text under Unreleased: the next version is 1.3.0, write it in" \
  'echo edit > lib/tool.sh && vc_release 1.3.0 && printf "\n## Unreleased\n\n- Waiting.\n" >> CHANGELOG.md && vc_commit change'
vc_case "an empty Unreleased heading passes" 0 "0 failed" \
  'printf "\n## Unreleased\n" >> CHANGELOG.md && vc_commit change'
vc_case "a compiled Python file needs no version" 0 "0 failed" \
  'echo x > lib/tool.pyc && git add -f lib/tool.pyc && vc_commit change'
}

sec_parallel() {
# --- 1f. DOER-34: the suite runs in parallel. Stub test files around the real all.sh and
# parallel.sh; no test here runs a real test file, so nothing can start the suite again. The
# stubs are written with printf, so no line of this source starts with a stub function.
PAR_DIR="$TMPDIR_TEST/par"
mkdir -p "$PAR_DIR"
par_stub() { # par_stub <dir> <file> <section> <body>...: one stub test file, or one more section
  local file="$1/$2" name="$3"; shift 3
  if [ ! -f "$file" ]; then
    printf '%s\n' '#!/usr/bin/env bash' 'PASS=0' 'FAIL=0' \
      'pass() { PASS=$((PASS + 1)); echo "PASS  $1"; }' 'fail() { FAIL=$((FAIL + 1)); echo "FAIL  $1"; }' \
      'TMPDIR_TEST="$(mktemp -d "${TMPDIR:-/tmp}/doer-tests.XXXXXX")"' "trap 'rm -rf \"\$TMPDIR_TEST\"' EXIT" \
      'here="$(cd "$(dirname "$0")" && pwd)"' > "$file"
  fi
  printf '%s() {\n' "$name" >> "$file"
  printf '%s\n' "$@" '}' >> "$file"
}
par_suite() { # par_suite <name>: a folder with the real runner; prints it
  mkdir -p "$PAR_DIR/$1/lib" "$PAR_DIR/$1/out" "$PAR_DIR/$1/tmp"
  cp "$REPO_ROOT/tests/all.sh" "$PAR_DIR/$1/all.sh"
  cp "$REPO_ROOT/tests/lib/parallel.sh" "$PAR_DIR/$1/lib/parallel.sh"
  printf '%s\n' "$PAR_DIR/$1"
}
par_end() { # par_end <dir>: the last lines of every stub file
  local file
  for file in helpers.sh hooks.sh skills.sh; do
    printf '%s\n' 'source "$here/lib/parallel.sh"' 'section_main "$@"' >> "$1/$file"
  done
}
par_run() { # par_run <dir> [env assignments]: PAR_OUT and PAR_CODE
  local dir="$1"; shift
  PAR_OUT="$(env -u WK_TEST_JOBS TMPDIR="$dir/tmp" "$@" bash "$dir/all.sh" 2>&1)"
  PAR_CODE=$?
}
par_is() { # par_is <desc> <expected> <actual>
  if [ "$2" = "$3" ]; then pass "parallel: $1"; else fail "parallel: $1 (expected '$2', got '$3')"; fi
}

if [ -f "$REPO_ROOT/tests/all.sh" ] && [ -f "$REPO_ROOT/tests/lib/parallel.sh" ]; then
  # Meeting: four sections over three files wait for each other, so one at a time never passes.
  MEET='touch "$here/out/in-$name"; n=0; while [ "$(ls "$here/out" | grep -c "^in-")" -lt 4 ] && [ $n -lt 600 ]; do sleep 0.1; n=$((n + 1)); done'
  SEEN='printf "%s\n%s\n" "$TMPDIR_TEST" "$(ls -d "$TMPDIR"/doer-tests.*/pool 2>/dev/null)" > "$here/out/dirs-$name"'
  MET='[ "$(ls "$here/out" | grep -c "^in-")" -eq 4 ] && pass "met $name" || fail "met $name"'
  D="$(par_suite meet)"
  for spec in helpers.sh:a helpers.sh:b hooks.sh:c skills.sh:d; do
    par_stub "$D" "${spec%:*}" "sec_${spec#*:}" "name=${spec#*:}" "$SEEN" "$MEET" "$MET"
  done
  par_end "$D"
  printf '#!/bin/sh\necho 4\n' > "$D/out/getconf"; chmod +x "$D/out/getconf"
  par_run "$D" PATH="$D/out:$PATH"
  par_is "the sections of the three files run at the same time" "0|Results: 4 passed, 0 failed" \
    "$PAR_CODE|$(printf '%s\n' "$PAR_OUT" | grep '^Results:')"
  par_is "every section temp folder is under TMPDIR" "4" "$(grep -l "^$D/tmp/" "$D"/out/dirs-* | wc -l | tr -d ' ')"
  par_is "the pool folder is under TMPDIR" "4" "$(grep -l "^$D/tmp/.*/pool$" "$D"/out/dirs-* | wc -l | tr -d ' ')"
  par_is "no temporary folder is left behind after a pass" "" "$(ls "$D/tmp")"

  # One job: the start and end log never overlaps.
  D="$(par_suite one)"
  LOG='echo "start $name" >> "$here/out/log"; sleep 0.2; echo "end $name" >> "$here/out/log"; pass "$name"'
  for spec in helpers.sh:a helpers.sh:b hooks.sh:c skills.sh:d; do
    par_stub "$D" "${spec%:*}" "sec_${spec#*:}" "name=${spec#*:}" "$LOG"
  done
  par_end "$D"
  par_run "$D" WK_TEST_JOBS=1
  par_is "WK_TEST_JOBS=1 runs one section at a time" \
    "0|start a,end a,start b,end b,start c,end c,start d,end d," "$PAR_CODE|$(tr '\n' ',' < "$D/out/log")"
  rm "$D/out/log"
  printf '#!/bin/sh\necho 1\n' > "$D/out/getconf"; chmod +x "$D/out/getconf"
  par_run "$D" PATH="$D/out:$PATH"
  par_is "the number of sections at once follows the cores" \
    "0|start a,end a,start b,end b,start c,end c,start d,end d," "$PAR_CODE|$(tr '\n' ',' < "$D/out/log")"
  par_run "$D" WK_TEST_JOBS=0
  par_is "WK_TEST_JOBS=0 is refused" "2" "$PAR_CODE"

  # A failing section and one that dies before its results.
  D="$(par_suite bad)"
  par_stub "$D" helpers.sh sec_bad 'echo first line; sleep 0.2; fail "broken check"; echo last line'
  par_stub "$D" hooks.sh sec_dies 'pass "before dying"; exit 3'
  par_stub "$D" skills.sh sec_good 'echo other; pass "fine"'
  par_end "$D"
  par_run "$D"
  par_is "a failing section exits 1" "1" "$PAR_CODE"
  par_is "a failing section prints whole" "first line,FAIL  broken check,last line," \
    "$(printf '%s\n' "$PAR_OUT" | grep -A2 '^first line$' | tr '\n' ',')"
  par_is "a failing section is named" "yes" \
    "$(printf '%s\n' "$PAR_OUT" | grep -q '^failed section: helpers.sh sec_bad$' && echo yes)"
  par_is "a section that dies before its results is a named failure" "yes" \
    "$(printf '%s\n' "$PAR_OUT" | grep -q '^FAIL  hooks.sh sec_dies -- exit 3, did not finish$' && echo yes)"
  par_is "one total line counts the failures" "Results: 1 passed, 2 failed" "$(printf '%s\n' "$PAR_OUT" | grep '^Results:')"
  par_is "no temporary folder is left behind after a failure" "" "$(ls "$D/tmp")"

  # A file that prints while it loads, or asserts outside a section, is refused.
  for loose in 'echo "loading"' 'pass "outside any section"'; do
    D="$(par_suite "loose-${loose%% *}")"
    for file in helpers.sh hooks.sh skills.sh; do par_stub "$D" "$file" sec_a 'pass a'; done
    printf '%s\n' "$loose" >> "$D/hooks.sh"
    par_end "$D"
    par_run "$D"
    par_is "a file with '${loose%% *}' outside a section is refused" "2" "$PAR_CODE"
  done

  # A section run directly still hides the session id and writes no bytecode.
  D="$(par_suite direct)"
  par_stub "$D" helpers.sh sec_env 'echo "seen:${CLAUDE_CODE_SESSION_ID:-unset}:${PYTHONDONTWRITEBYTECODE:-unset}"; pass env'
  par_stub "$D" hooks.sh sec_a 'pass a'
  par_stub "$D" skills.sh sec_a 'pass a'
  par_end "$D"
  par_is "a section run directly gets the same environment" "seen:unset:1" \
    "$(env -u PYTHONDONTWRITEBYTECODE CLAUDE_CODE_SESSION_ID=abc TMPDIR="$D/tmp" bash "$D/helpers.sh" sec_env 2>&1 | grep '^seen:')"
else
  fail "parallel: tests/all.sh and tests/lib/parallel.sh exist"
fi
for file in helpers.sh hooks.sh skills.sh; do
  par_is "$file ends in section_main" 'section_main "$@"' "$(tail -n 1 "$REPO_ROOT/tests/$file")"
  par_is "$file has more than one section" "yes" \
    "$([ "$(grep -E '^sec_[a-z0-9_]+\(\) \{' "$REPO_ROOT/tests/$file" | grep -vc '^sec_parallel()')" -gt 1 ] && echo yes)"
done
# A second definition would replace the first one and its tests would vanish with a green run.
par_is "no section is defined twice" "" \
  "$(grep -hoE '^sec_[a-z0-9_]+\(\)' "$REPO_ROOT"/tests/*.sh "$REPO_ROOT"/tests/lib/*.sh | sort | uniq -d)"
}

source "$REPO_ROOT/tests/lib/parallel.sh"
section_main "$@"
