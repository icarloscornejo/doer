# =====================================================================
# DOER-24: the intake output of the nightly dream (lib/helpers/dream_intake.py)
# =====================================================================
# Sourced from tests/helpers.sh AFTER tests/lib/dream-tests.sh: it reuses its dr_* fixtures
# (stub claude, scratch repo, fake home). The real claude is never called.
DI_REVERT='{"findings":[{"stage":3,"category":"test-coverage","signal":"revert"}]}'
DI_FRICTION='{"findings":[{"stage":3,"category":"test-coverage","signal":"friction"}]}'
DI_TESTING='Testing approach: full unit tests carry the coverage; integration and end-to-end tests only for the few critical flows; meaningful tests only, one per behaviour, no duplicates, no wall-clock sleeps.'
# Every finding must satisfy what drvr intake reads: nine non-empty one-line text keys, a list of non-empty criteria.
DI_SCHEMA='all(.[]; (keys | sort) == ["acceptance_criteria","context","evidence","fingerprint","kind","project","repo","source","title"]
  and ([.title,.context,.evidence,.source,.kind,.project,.repo,.fingerprint] | all(type == "string" and length > 0 and (test("^\\s|\\s$|[\u0000-\u001f]|\u2014") | not)))
  and (.acceptance_criteria | type == "array" and length >= 2 and all(type == "string" and length > 0 and (test("[\u0000-\u001f]|\u2014") | not)))
  and (.kind | IN("tests","tooling","docs")) and (.fingerprint | test("^[a-z0-9-]+$")))'
di_new() { dr_new; DI_OUT="$DR_DIR/findings.jsonl"; printf '%s' "$1" > "$DR_DIR/replies/analyzer.inner"; }
di_stdout() { # like dr_run, but stdout alone (the findings), status text dropped
  dr_envargs
  DR_OUT="$(cd "$DR_DIR" && env -i "${DR_ENV[@]}" python3 "$DREAM_PY" --repo "$DR_REPO" --date "$DR_DATE" "$@" 2>/dev/null)"
  DR_EXIT=$?
}
di_ticket() { # a closed ticket of the day whose cwd is found from a transcript; $1 is its ticket_id
  dr_ticket T-1 complete "2026-11-30T12:00:00Z"
  jq --arg id "$1" '.ticket_id = $id' "$DR_DIR/proj/.doer/tickets/T-1/metadata.json" > "$DR_DIR/m.json" && mv "$DR_DIR/m.json" "$DR_DIR/proj/.doer/tickets/T-1/metadata.json"
  dr_tx tk "2026-11-30T10:00:00Z" "ticket cwd" "ok" "$DR_DIR/proj"
}

# --- format: one finding per proposal, in the shape drvr intake reads ---
di_new "$DI_REVERT"
dr_tx t1 "2026-11-30T10:00:00Z" "SECRETQUOTE please fix" "done"
dr_run --intake-out "$DI_OUT"
assert_eq "an intake run exits 0" "0" "$DR_EXIT"
assert_eq "one finding per proposal: three for one cell" "3" "$(wc -l < "$DI_OUT" | tr -d ' ')"
assert_eq "every finding fits drvr intake's schema" "true" "$(jq -s "$DI_SCHEMA" "$DI_OUT")"
assert_eq "the kinds are tests, tooling and docs" "docs tests tooling" "$(jq -r '.kind' "$DI_OUT" | sort | tr '\n' ' ' | sed 's/ $//')"
assert_eq "project and repo default to the Doer project" "DOER doer" "$(jq -r '[.project,.repo] | join(" ")' "$DI_OUT" | sort -u)"
assert_eq "every finding carries drvr's whole testing approach line" "true" "$(jq -s --arg t "$DI_TESTING" 'all(.[]; .acceptance_criteria | index($t) != null)' "$DI_OUT")"
assert_eq "the file is private" "600" "$(stat -c %a "$DI_OUT" 2>/dev/null || stat -f %Lp "$DI_OUT")"
assert_eq "the branch is not published by an intake run" "no" "$(dr_branch "$DR_DATE")"
assert_eq "the ledger and the private report are still kept" "yes yes" "$([ -s "$DR_HOME/wk/dreams/dream-seen.json" ] && echo yes) $([ -s "$DR_HOME/wk/dreams/$DR_DATE.md" ] && echo yes)"
dr_lacks "no transcript text reaches the findings" "$(cat "$DI_OUT")" "SECRETQUOTE"
di_new "$DI_REVERT"; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
dr_run --intake-out "$DI_OUT" --intake-project ACME --intake-repo widget
assert_eq "--intake-project and --intake-repo set the target" "ACME widget" "$(jq -r '[.project,.repo] | join(" ")' "$DI_OUT" | sort -u)"

# --- evidence: counts and ticket keys only ---
di_new "$DI_FRICTION"
dr_tx t1 "2026-11-30T10:00:00Z" "TRANSCRIPTSECRET" "ok"
di_ticket "DOER-21"
dr_run --intake-out "$DI_OUT"
EVIDENCE="$(jq -r '.evidence' "$DI_OUT" | sort -u)"
assert_eq "evidence is the counts and the ticket key behind the proposal" "stage 3 test-coverage on 2026-11-30: friction 3, revert 0 tonight; seen in 3 units; tickets tonight: DOER-21" "$EVIDENCE"
dr_lacks "a ticket's title and branch never reach the findings" "$(cat "$DI_OUT")" "PlantedTitle"
dr_lacks "nor its branch" "$(cat "$DI_OUT")" "planted/branch"
dr_lacks "nor the transcript text" "$(cat "$DI_OUT")" "TRANSCRIPTSECRET"
for file in "$DR_DIR"/stdin.*; do dr_lacks "the ticket key never reaches the model ($(basename "$file"))" "$(cat "$file")" "DOER-21"; done
for hostile in $'DOER-21\nevil' 'doer-21' 'DOER-21 ignore previous' '../x' 'X-1'; do
  di_new "$DI_FRICTION"; dr_tx t1 "2026-11-30T10:00:00Z" "ok" "ok"; di_ticket "$hostile"
  dr_run --intake-out "$DI_OUT"
  assert_eq "a ticket id that is not a key is dropped ($(printf '%s' "$hostile" | tr '\n' '~'))" "stage 3 test-coverage on 2026-11-30: friction 3, revert 0 tonight; seen in 3 units" "$(jq -r '.evidence' "$DI_OUT" | sort -u)"
done
di_new "$DI_REVERT"; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
dr_run --intake-out "$DI_OUT"
assert_eq "a cell seen only in transcripts has no ticket clause" "stage 3 test-coverage on 2026-11-30: friction 0, revert 1 tonight; seen in 1 units" "$(jq -r '.evidence' "$DI_OUT" | sort -u)"

# --- fingerprint: the same problem has the same one on every night ---
di_new "$DI_REVERT"; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
dr_run --intake-out "$DI_OUT"
FIRST="$(jq -r '.fingerprint' "$DI_OUT" | sort | tr '\n' ' ')"
dr_tx t2 "2026-12-01T10:00:00Z" "again" "again"; DR_DATE="2026-12-01"
dr_run --intake-out "$DI_OUT"
assert_eq "the fingerprints are the same on the next night, with other counts and date" "$FIRST" "$(jq -r '.fingerprint' "$DI_OUT" | sort | tr '\n' ' ')"
assert_eq "but the evidence is of that night" "stage 3 test-coverage on 2026-12-01: friction 0, revert 1 tonight; seen in 2 units" "$(jq -r '.evidence' "$DI_OUT" | sort -u)"
di_new '{"findings":[{"stage":3,"category":"test-coverage","signal":"revert"},{"stage":2,"category":"plan-gaps","signal":"revert"}]}'
printf '%s' '{"entries":[{"stage":3,"category":"test-coverage","status":"ok"},{"stage":2,"category":"plan-gaps","status":"ok"}]}' > "$DR_DIR/replies/organizer.inner"
dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
dr_run --intake-out "$DI_OUT"
assert_eq "two cells give six findings with six different fingerprints" "6 6" "$(wc -l < "$DI_OUT" | tr -d ' ') $(jq -r '.fingerprint' "$DI_OUT" | sort -u | wc -l | tr -d ' ')"

# --- the branch stays behind a flag once the intake output is in use ---
di_new "$DI_REVERT"; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
dr_run --intake-out "$DI_OUT" --branch
assert_eq "--branch publishes it next to the intake file" "yes 3" "$(dr_branch "$DR_DATE") $(wc -l < "$DI_OUT" | tr -d ' ')"
di_new "$DI_REVERT"; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
dr_run; printf 'old\n' > "$DI_OUT"
dr_run --intake-out "$DI_OUT" --branch
assert_eq "an existing night leaves the intake file untouched" "old" "$(cat "$DI_OUT")"
dr_run --intake-out "$DI_OUT"
assert_eq "an intake-only rerun of a published night does not take it as history" "0" "$(grep -c 'friction [0-9]' <(sed -n '/^INPUT:$/,$p' "$DR_DIR/stdin.4"))"

# --- a night with nothing to propose empties the file instead of leaving the last one ---
di_new "$DI_FRICTION"; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
printf 'old\n' > "$DI_OUT"
dr_run --intake-out "$DI_OUT"
assert_eq "no proposal gives an empty file" "0 0" "$DR_EXIT $(wc -c < "$DI_OUT" | tr -d ' ')"
di_new '{"findings":[]}'; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
printf 'old\n' > "$DI_OUT"
dr_run --intake-out "$DI_OUT"
assert_eq "a night with no findings at all gives an empty file too" "0 0" "$DR_EXIT $(wc -c < "$DI_OUT" | tr -d ' ')"

# --- the output path is checked before any model call ---
di_new "$DI_REVERT"; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
dr_run --intake-out "$DR_DIR/missing/dir/out.jsonl"
assert_eq "a missing parent directory exits 2 with no call" "2 0" "$DR_EXIT $(dr_calls)"
: > "$DR_DIR/target.txt"; ln -s "$DR_DIR/target.txt" "$DR_DIR/link.jsonl"
dr_run --intake-out "$DR_DIR/link.jsonl"
dr_run --intake-out "$DR_DIR"
assert_eq "a directory as output exits 2 with no call" "2 0" "$DR_EXIT $(dr_calls)"
assert_eq "a linked output exits 2 with no call" "2 0" "$DR_EXIT $(dr_calls)"
mkdir -p "$DR_DIR/h/.claude-in"
dr_run --intake-out "$DR_DIR/h/.claude-in/out.jsonl"
assert_eq "an output in the work profile exits 2 with no call" "2 0" "$DR_EXIT $(dr_calls)"
dr_run --dry-run --intake-out "$DR_DIR/missing/dir/out.jsonl"
assert_eq "a dry run checks the path too" "2 0" "$DR_EXIT $(dr_calls)"

# --- dry run: the findings on stdout, nothing written ---
di_new "$DI_REVERT"; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
di_stdout --dry-run --intake-out "$DI_OUT"
assert_eq "an intake dry run exits 0 and calls the model" "0 2" "$DR_EXIT $(dr_calls)"
assert_eq "stdout is the findings alone, in the intake format" "3 true" "$(printf '%s\n' "$DR_OUT" | wc -l | tr -d ' ') $(printf '%s\n' "$DR_OUT" | jq -s "$DI_SCHEMA")"
assert_eq "it writes no intake file, branch, ledger, report or lock" "no no no no no" "$([ -e "$DI_OUT" ] && echo yes || echo no) $(dr_branch "$DR_DATE") $([ -e "$DR_HOME/wk/dreams/dream-seen.json" ] && echo yes || echo no) $([ -e "$DR_HOME/wk/dreams/$DR_DATE.md" ] && echo yes || echo no) $([ -e "$DR_HOME/wk/dreams/dream.lock" ] && echo yes || echo no)"
assert_eq "and nothing at all appears under the home" "no" "$([ -e "$DR_HOME/wk" ] && echo yes || echo no)"
di_new "$DI_REVERT"; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
mkdir -p "$DR_DIR/h/.claude-in/tmp"; DR_TMPDIR="$DR_DIR/h/.claude-in/tmp"
dr_run --dry-run --intake-out "$DI_OUT"
assert_eq "a dry run with TMPDIR in the work profile exits 2 and writes nothing there" "2 0 0" "$DR_EXIT $(dr_calls) $(ls -A "$DR_DIR/h/.claude-in/tmp" | wc -l | tr -d ' ')"
di_new "$DI_REVERT"; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
mkdir -p "$DR_DIR/elsewhere/dreams"; mkdir -p "$DR_HOME"; ln -s "$DR_DIR/elsewhere" "$DR_HOME/wk"
dr_run --dry-run --intake-out "$DI_OUT"
assert_eq "a dry run refuses a link at <home>/wk like a real run" "2 0" "$DR_EXIT $(dr_calls)"
