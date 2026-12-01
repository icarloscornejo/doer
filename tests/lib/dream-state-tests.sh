# =====================================================================
# DOER-8a: the state half of the nightly dream (lib/helpers/dream_state.py)
# =====================================================================
# Sourced from tests/helpers.sh AFTER new_scratch_repo is defined, so it shares
# pass/fail/assert_eq and the counters. No model is involved at this level: a
# "night" is a JSON file of tallies (what the analyzers found) and statuses
# (what the organizer decided), exactly what the entry point will hand over.
DREAM_STATE_PY="${REPO_ROOT}/lib/helpers/dream_state.py"
DS_N=0

ds_new() { # fresh repo with a base commit and an origin/main ref, empty reports dir
  DS_N=$((DS_N + 1))
  DS_DIR="$TMPDIR_TEST/dstate$DS_N"
  DS_REPO="$DS_DIR/repo"
  DS_REPORTS="$DS_DIR/reports"
  DS_DATE="2026-11-30"
  mkdir -p "$DS_DIR"
  new_scratch_repo "$DS_REPO" main
  ( cd "$DS_REPO" && echo base > base.txt && git add -A && git commit -q --no-verify -m base && git update-ref refs/remotes/origin/main HEAD )
}
ds_night() { # ds_night <file> <friction> <revert> <source> [status]: one cell (stage 3, test-coverage)
  jq -n --argjson f "$2" --argjson r "$3" --arg s "$4" --arg st "${5:-}" '{
    tallies:[{stage:3,category:"test-coverage",friction:$f,revert:$r,sources:[$s]}],
    statuses:(if $st == "" then [] else [{stage:3,category:"test-coverage",status:$st}] end),
    stats:{units_transcripts:1,calls:2,findings_valid:1},cost:0.0246}' > "$1"
}
ds_run() { # ds_run <subcommand> [args]: scrubbed env plus planted GIT_ sentinels, stdout+stderr in DS_OUT
  local sub="$1"; shift
  # shellcheck disable=SC2086
  DS_OUT="$(cd "$DS_DIR" && env -i PATH="$PATH" HOME="$DS_DIR" TZ=UTC LANG=C GIT_DIR=/nonexistent GIT_INDEX_FILE=/nonexistent $DS_EXTRA_ENV \
    python3 "$DREAM_STATE_PY" "$sub" --repo "$DS_REPO" --reports "$DS_REPORTS" --date "$DS_DATE" "$@" 2>&1)"
  DS_EXIT=$?
}
DS_EXTRA_ENV=""
ds_apply() { ds_run apply --night "$1"; } # ds_apply <night file>
ds_file() { git -C "$DS_REPO" show "dream/$DS_DATE:dream/$1" 2>/dev/null; }
ds_branch() { git -C "$DS_REPO" rev-parse -q --verify "refs/heads/dream/$1" >/dev/null 2>&1 && echo yes || echo no; }
ds_has() { if printf '%s\n' "$2" | grep -qF -- "$3"; then pass "dream-state: $1"; else fail "dream-state: $1" "missing '$3'"; fi; }
ds_lacks() { if printf '%s\n' "$2" | grep -qF -- "$3"; then fail "dream-state: $1" "found '$3'"; else pass "dream-state: $1"; fi; }
ds_snapshot() { ( cd "$DS_DIR" && find . | sort && find . -type f -exec cksum {} + | sort ); }

python3 -c "import ast; ast.parse(open('${DREAM_STATE_PY}').read())" 2>/dev/null \
  && pass "dream_state.py parses" || fail "dream_state.py parses"
DREAM_STATE_LINES="$(wc -l < "$DREAM_STATE_PY" 2>/dev/null | tr -d ' ')"
if [ -n "$DREAM_STATE_LINES" ] && [ "$DREAM_STATE_LINES" -le 399 ]; then pass "dream_state.py stays under 400 lines"; else fail "dream_state.py stays under 400 lines" "has '$DREAM_STATE_LINES'"; fi

# --- the happy path ---
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
PARENT_SHA="$(git -C "$DS_REPO" rev-parse origin/main)"
ds_apply "$DS_DIR/n1.json"
assert_eq "apply exits 0" "0" "$DS_EXIT"
assert_eq "apply creates the branch" "yes" "$(ds_branch "$DS_DATE")"
assert_eq "the learnings line is rendered from the template" "- stage 3 | test-coverage | friction 1, revert 0 | as of 2026-11-30" "$(ds_file learnings.md | grep '^- stage')"
assert_eq "the commit's parent is origin/main" "$PARENT_SHA" "$(git -C "$DS_REPO" rev-parse "dream/$DS_DATE^")"
assert_eq "the branch holds exactly one new commit" "1" "$(git -C "$DS_REPO" rev-list --count "origin/main..dream/$DS_DATE")"
assert_eq "author and committer are doer-dream" "doer-dream doer-dream@localhost doer-dream doer-dream@localhost" "$(git -C "$DS_REPO" log -1 --format='%an %ae %cn %ce' "dream/$DS_DATE")"
assert_eq "the commit message is the fixed template" "dream: $DS_DATE" "$(git -C "$DS_REPO" log -1 --format=%s "dream/$DS_DATE")"
assert_eq "the current branch is untouched" "main" "$(git -C "$DS_REPO" rev-parse --abbrev-ref HEAD)"
assert_eq "the working tree is untouched" "" "$(git -C "$DS_REPO" status --porcelain)"
assert_eq "the three files are on the branch" "dream/learnings.md dream/proposals.md dream/report-$DS_DATE.md" "$(git -C "$DS_REPO" ls-tree -r --name-only "dream/$DS_DATE" -- dream | tr '\n' ' ' | sed 's/ $//')"
assert_eq "a single friction is not a proposal" "0" "$(ds_file proposals.md | grep -c '^- ')"
assert_eq "the local report matches the branch report" "$(ds_file "report-$DS_DATE.md")" "$(cat "$DS_REPORTS/$DS_DATE.md")"
ds_has "the report holds the cost with 4 decimals" "$(cat "$DS_REPORTS/$DS_DATE.md")" "cost_usd: 0.0246"
ds_has "the report holds the stats it was given" "$(cat "$DS_REPORTS/$DS_DATE.md")" "calls: 2"
assert_eq "the ledger is private (mode 600)" "600" "$(stat -f '%Lp' "$DS_REPORTS/dream-seen.json" 2>/dev/null || stat -c '%a' "$DS_REPORTS/dream-seen.json")"

# --- no findings: a report and no branch ---
ds_new
echo '{"tallies":[],"statuses":[],"stats":{"units_transcripts":0},"cost":0}' > "$DS_DIR/empty.json"
ds_apply "$DS_DIR/empty.json"
assert_eq "an empty night exits 0 with no branch" "0 no" "$DS_EXIT $(ds_branch "$DS_DATE")"
assert_eq "an empty night still writes the local report" "yes" "$([ -s "$DS_REPORTS/$DS_DATE.md" ] && echo yes || echo no)"

# --- merge across nights ---
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
ds_apply "$DS_DIR/n1.json"
ds_night "$DS_DIR/n2.json" 1 1 bbbbbbbbbbbb conflict
DS_DATE="2026-12-01"; ds_apply "$DS_DIR/n2.json"
assert_eq "night two's parent is origin/main, no dream commit is inherited" "$(git -C "$DS_REPO" rev-parse origin/main)" "$(git -C "$DS_REPO" rev-parse "dream/$DS_DATE^")"
assert_eq "counts add up across nights, the date is replaced, CONFLICT shows" "- stage 3 | test-coverage | friction 2, revert 1 | as of 2026-12-01 | CONFLICT" "$(ds_file learnings.md | grep '^- stage' | head -1)"
assert_eq "the stale line is kept under Superseded, never deleted" "- stage 3 | test-coverage | friction 1, revert 0 | as of 2026-11-30" "$(ds_file learnings.md | awk '/^## Superseded 2026-12-01/{g=1;next} g&&/^- stage/')"
PROPOSALS="$(ds_file proposals.md)"
ds_has "a revert makes the cell eligible: test line" "$PROPOSALS" "- Add a test that covers test-coverage problems found in stage 3 (seen in 2 units, 1 reverts)"
ds_has "rule line" "$PROPOSALS" "- Add a mechanical check for test-coverage problems found in stage 3 (seen in 2 units, 1 reverts)"
ds_has "review line" "$PROPOSALS" "- REVIEW.md: Check test-coverage before closing stage 3 (seen in 2 units, 1 reverts)"
ds_night "$DS_DIR/n3.json" 1 0 cccccccccccc
DS_DATE="2026-12-02"; ds_apply "$DS_DIR/n3.json"
assert_eq "an omitted touched cell keeps CONFLICT" "- stage 3 | test-coverage | friction 3, revert 1 | as of 2026-12-02 | CONFLICT" "$(ds_file learnings.md | grep '^- stage' | head -1)"
assert_eq "one active test line per cell" "1" "$(ds_file proposals.md | awk '/^## Superseded/{exit} /Add a test that covers/' | wc -l | tr -d ' ')"
ds_has "the active line carries the new K" "$(ds_file proposals.md | awk '/^## Superseded/{exit} /Add a test that covers/')" "(seen in 3 units, 1 reverts)"
ds_has "the old proposal moved under Superseded" "$(ds_file proposals.md | awk '/^## Superseded/{g=1} g')" "(seen in 2 units, 1 reverts)"
# a merged night wins over an older leftover branch
git -C "$DS_REPO" update-ref refs/remotes/origin/main "dream/2026-12-01"
git -C "$DS_REPO" branch -D "dream/2026-12-01" "dream/2026-12-02" > /dev/null
ds_night "$DS_DIR/n4.json" 1 0 dddddddddddd
DS_DATE="2026-12-03"; ds_apply "$DS_DIR/n4.json"
assert_eq "a merged night beats an older leftover branch" "friction 3, revert 1" "$(ds_file learnings.md | grep '^- stage' | head -1 | sed -E 's/.*(friction [0-9]+, revert [0-9]+).*/\1/')"
DS_DATE="2026-11-29"; ds_apply "$DS_DIR/n4.json"
assert_eq "an older date than an existing dream branch is refused (no backfill)" "2" "$DS_EXIT"

# --- precheck, rerun, rebuild ---
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
BEFORE="$(ds_snapshot)"
ds_run precheck
assert_eq "precheck on a fresh repo exits 0" "0" "$DS_EXIT"
ds_has "precheck says ready" "$DS_OUT" '"status": "ready"'
ds_has "precheck names the parent ref" "$DS_OUT" "refs/remotes/origin/main"
assert_eq "precheck is read-only (tree byte-identical, no reports dir)" "$BEFORE" "$(ds_snapshot)"
ds_apply "$DS_DIR/n1.json"
DS_DATE="2026-12-05"; ds_run precheck
ds_has "precheck of a later date lists the previous table" "$DS_OUT" "friction 1, revert 0"
DS_DATE="2026-11-30"; ds_run precheck
ds_has "precheck of an existing date says exists" "$DS_OUT" '"status": "exists"'
rm "$DS_REPORTS/$DS_DATE.md"
ds_run precheck
assert_eq "precheck rebuilds a deleted local report from the branch" "$(ds_file "report-$DS_DATE.md")" "$(cat "$DS_REPORTS/$DS_DATE.md")"

# --- previous state, quarantine, parent choice ---
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
( cd "$DS_REPO" && git checkout -q -b dream/2026-11-29 && mkdir dream
  printf '# Dream learnings\n\n- stage 1 | process | friction 4, revert 0 | as of 2026-11-29\nleaked /Users/secret/path line\n' > dream/learnings.md
  git add -A && git commit -q --no-verify -m prev && git checkout -q main )
git -C "$DS_REPO" branch dream/foo dream/2026-11-29
git -C "$DS_REPO" branch dream/2026-02-30 dream/2026-11-29
ds_apply "$DS_DIR/n1.json"
LEARNINGS="$(ds_file learnings.md)"
ds_has "a valid old line is carried forward" "$LEARNINGS" "- stage 1 | process | friction 4, revert 0 | as of 2026-11-29"
ds_lacks "a non-template old line is never republished" "$LEARNINGS" "leaked"
ds_has "it goes to the private quarantine" "$(cat "$DS_REPORTS/quarantine.txt" 2>/dev/null)" "leaked /Users/secret/path line"
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
( cd "$DS_REPO" && git checkout -q -b dream/foo && mkdir dream && printf '# Dream learnings\n\n- stage 1 | process | friction 9, revert 0 | as of 2026-01-01\n' > dream/learnings.md && git add -A && git commit -q --no-verify -m x && git checkout -q main )
git -C "$DS_REPO" branch dream/2026-02-30 dream/foo
ds_apply "$DS_DIR/n1.json"
ds_lacks "dream/foo and an impossible calendar date are ignored" "$(ds_file learnings.md)" "friction 9"
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
mkdir -p "$DS_REPORTS/quarantine.txt"
( cd "$DS_REPO" && git checkout -q -b dream/2026-11-29 && mkdir dream && printf 'bad line\n' > dream/learnings.md && git add -A && git commit -q --no-verify -m x && git checkout -q main )
ds_apply "$DS_DIR/n1.json"
assert_eq "a quarantine write failure aborts before any ref" "1 no" "$DS_EXIT $(ds_branch "$DS_DATE")"

ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
( cd "$DS_REPO" && echo private > private.txt && git add -A && git commit -q --no-verify -m "private local work" )
ds_apply "$DS_DIR/n1.json"
assert_eq "an unpushed local main commit is not in the new commit's history" "no" "$(git -C "$DS_REPO" merge-base --is-ancestor main "dream/$DS_DATE" && echo yes || echo no)"
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
git -C "$DS_REPO" checkout -q -b work && git -C "$DS_REPO" branch -D main > /dev/null
ds_apply "$DS_DIR/n1.json"
assert_eq "with origin/main and no local main the parent is origin/main" "$(git -C "$DS_REPO" rev-parse origin/main)" "$(git -C "$DS_REPO" rev-parse "dream/$DS_DATE^")"
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
git -C "$DS_REPO" update-ref -d refs/remotes/origin/main
ds_apply "$DS_DIR/n1.json"
assert_eq "with no origin the local main is the parent" "$(git -C "$DS_REPO" rev-parse main)" "$(git -C "$DS_REPO" rev-parse "dream/$DS_DATE^")"
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
git -C "$DS_REPO" update-ref -d refs/remotes/origin/main
git -C "$DS_REPO" checkout -q -b work && git -C "$DS_REPO" branch -D main > /dev/null
ds_run precheck
assert_eq "precheck with no origin and no main exits 1" "1" "$DS_EXIT"
ds_apply "$DS_DIR/n1.json"
assert_eq "apply with no origin and no main exits 1, no branch" "1 no" "$DS_EXIT $(ds_branch "$DS_DATE")"

# --- proposals ---
ds_new
echo '{"tallies":[{"stage":3,"category":"test-coverage","friction":2,"revert":0,"sources":["aaaaaaaaaaaa","bbbbbbbbbbbb"]}],"statuses":[],"stats":{},"cost":0}' > "$DS_DIR/two.json"
ds_apply "$DS_DIR/two.json"
assert_eq "two sources with the same finding are a repeat: three templates" "3" "$(ds_file proposals.md | grep -c '^- ')"
ds_has "K counts distinct sources" "$(ds_file proposals.md)" "(seen in 2 units, 0 reverts)"
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
ds_apply "$DS_DIR/n1.json"
DS_DATE="2026-12-01"; ds_apply "$DS_DIR/n1.json"
assert_eq "one source across two dates never reaches K 2" "0" "$(ds_file proposals.md | grep -c '^- ')"
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
ds_apply "$DS_DIR/n1.json"
ds_night "$DS_DIR/n2.json" 1 0 bbbbbbbbbbbb
DS_DATE="2026-12-01"; ds_apply "$DS_DIR/n2.json"
assert_eq "two sources on two nights are a repeat through the ledger" "3" "$(ds_file proposals.md | grep -c '^- ')"

# --- git safety: hooks, filters, inherited index, ref collision ---
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
printf '* filter=leak\n' > "$DS_REPO/.gitattributes"
git -C "$DS_REPO" add .gitattributes && git -C "$DS_REPO" commit -q --no-verify -m attrs && git -C "$DS_REPO" update-ref refs/remotes/origin/main HEAD
mkdir -p "$DS_DIR/hooks"
for hook in reference-transaction post-index-change pre-commit post-checkout; do
  printf '#!/bin/sh\ntouch "%s/hook-%s"\nexit 1\n' "$DS_DIR" "$hook" > "$DS_DIR/hooks/$hook"
  cp "$DS_DIR/hooks/$hook" "$DS_REPO/.git/hooks/$hook"
  chmod +x "$DS_DIR/hooks/$hook" "$DS_REPO/.git/hooks/$hook"
done
git -C "$DS_REPO" config core.hooksPath "$DS_DIR/hooks"
printf '#!/bin/sh\ntouch "%s/filter-ran"\ncat\n' "$DS_DIR" > "$DS_DIR/filter.sh"; chmod +x "$DS_DIR/filter.sh"
git -C "$DS_REPO" config filter.leak.clean "$DS_DIR/filter.sh"
rm -f "$DS_DIR"/hook-* "$DS_DIR/filter-ran"
ds_apply "$DS_DIR/n1.json"
assert_eq "the branch is created with hooks, filters and an inherited GIT_INDEX_FILE" "0 yes" "$DS_EXIT $(ds_branch "$DS_DATE")"
assert_eq "no hook ran" "" "$(ls "$DS_DIR" | grep '^hook-')"
assert_eq "no filter ran (belt and braces: hash-object --stdin applies none anyway)" "no" "$([ -e "$DS_DIR/filter-ran" ] && echo yes || echo no)"

ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
git -C "$DS_REPO" branch dream
ds_apply "$DS_DIR/n1.json"
assert_eq "a ref collision makes the run fail and leaves no branch" "1 no" "$DS_EXIT $(ds_branch "$DS_DATE")"
LEDGER_AFTER_FAIL="$(cat "$DS_REPORTS/dream-seen.json")"
git -C "$DS_REPO" branch -D dream > /dev/null
ds_apply "$DS_DIR/n1.json"
assert_eq "after the collision is gone the rerun of that date succeeds" "0 yes" "$DS_EXIT $(ds_branch "$DS_DATE")"
assert_eq "and tallies the same night again" "- stage 3 | test-coverage | friction 1, revert 0 | as of 2026-11-30" "$(ds_file learnings.md | grep '^- stage')"
assert_eq "the ledger gained nothing on the rerun (the union is idempotent)" "$LEDGER_AFTER_FAIL" "$(cat "$DS_REPORTS/dream-seen.json")"

# --- lock and bad input ---
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
mkdir -p "$DS_REPORTS"
python3 -c 'import fcntl,sys,time; f=open(sys.argv[1],"a"); fcntl.flock(f,fcntl.LOCK_EX); print("held",flush=True); time.sleep(20)' "$DS_REPORTS/dream.lock" > "$DS_DIR/lock.out" &
LOCK_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do grep -q held "$DS_DIR/lock.out" && break; sleep 0.25; done
ds_apply "$DS_DIR/n1.json"
assert_eq "a held lock exits 0 and publishes nothing" "0 no" "$DS_EXIT $(ds_branch "$DS_DATE")"
ds_has "and says why" "$DS_OUT" "lock"
kill "$LOCK_PID" 2>/dev/null; wait "$LOCK_PID" 2>/dev/null
ds_new
DS_DATE="2026-02-30"; ds_run precheck
assert_eq "an impossible date exits 2" "2" "$DS_EXIT"
DS_DATE="2026-11-30"; ds_apply "$DS_DIR/missing.json"
assert_eq "a missing night file exits 2" "2" "$DS_EXIT"
echo 'not json' > "$DS_DIR/bad.json"; ds_apply "$DS_DIR/bad.json"
assert_eq "an unreadable night file exits 2" "2" "$DS_EXIT"
DS_OUT="$(cd "$DS_DIR" && python3 "$DREAM_STATE_PY" precheck --repo "$DS_DIR" --reports "$DS_REPORTS" --date 2026-11-30 2>&1)"; DS_EXIT=$?
assert_eq "a non-git repo exits 2" "2" "$DS_EXIT"

# --- privacy: hostile night, valid outer shape, the branch IS created ---
ds_new
cat > "$DS_DIR/hostile.json" <<'HOSTILE_EOF'
{"tallies":[
 {"stage":3,"category":"test-coverage","friction":1,"revert":0,"sources":["aaaaaaaaaaaa","/Users/secret/AcmeClientRepo"]},
 {"stage":3,"category":"test-coverage","friction":1,"revert":0,"sources":["bbbbbbbbbbbb"],"extra":"AcmeClientRepo"},
 {"stage":3,"category":"/Users/secret/AcmeClientRepo","friction":1,"revert":0,"sources":["cccccccccccc"]},
 {"stage":9,"category":"test-coverage","friction":1,"revert":0,"sources":["dddddddddddd"]},
 {"stage":3,"category":"made-up","friction":1,"revert":0,"sources":["eeeeeeeeeeee"]},
 {"stage":3,"category":"test-coverage\nINJECTED","friction":1,"revert":0,"sources":["ffffffffffff"]}],
 "statuses":[{"stage":3,"category":"AcmeClientRepo","status":"ok"},{"stage":3,"category":"test-coverage","status":"AcmeClientRepo"}],
 "stats":{"AcmeClientRepo":3,"calls":"AcmeClientRepo"},"cost":"AcmeClientRepo","note":"AcmeClientRepo"}
HOSTILE_EOF
ds_apply "$DS_DIR/hostile.json"
assert_eq "a hostile night still publishes a branch from its valid part" "0 yes" "$DS_EXIT $(ds_branch "$DS_DATE")"
ALL_COMMITTED="$(ds_file learnings.md; ds_file proposals.md; ds_file "report-$DS_DATE.md"; git -C "$DS_REPO" log -1 --format='%B %an' "dream/$DS_DATE"; echo "dream/$DS_DATE")"
for planted in AcmeClientRepo /Users/secret INJECTED made-up; do ds_lacks "no planted string in committed content: $planted" "$ALL_COMMITTED" "$planted"; done
BAD_LINES=0
while IFS= read -r line; do
  [ -z "$line" ] && continue
  printf '%s\n' "$line" | grep -Eq '^(# Dream learnings|## Superseded [0-9]{4}-[0-9]{2}-[0-9]{2}|- stage [1-5] \| [a-z-]+ \| friction [0-9]+, revert [0-9]+ \| as of [0-9]{4}-[0-9]{2}-[0-9]{2}( \| CONFLICT)?)$' || BAD_LINES=$((BAD_LINES + 1))
done < <(ds_file learnings.md)
assert_eq "every learnings line matches the fixed template" "0" "$BAD_LINES"
BAD_LINES=0
while IFS= read -r line; do
  [ -z "$line" ] && continue
  printf '%s\n' "$line" | grep -Eq '^(# Dream proposals|## (test|rule|review-line)|## Superseded [0-9]{4}-[0-9]{2}-[0-9]{2}|- Add a test that covers [a-z-]+ problems found in stage [1-5] \(seen in [0-9]+ units, [0-9]+ reverts\)|- Add a mechanical check for [a-z-]+ problems found in stage [1-5] \(seen in [0-9]+ units, [0-9]+ reverts\)|- REVIEW\.md: Check [a-z-]+ before closing stage [1-5] \(seen in [0-9]+ units, [0-9]+ reverts\))$' || BAD_LINES=$((BAD_LINES + 1))
done < <(ds_file proposals.md)
assert_eq "every proposals line matches the fixed template" "0" "$BAD_LINES"
BAD_LINES=0
while IFS= read -r line; do
  [ -z "$line" ] && continue
  printf '%s\n' "$line" | grep -Eq '^(# Dream report [0-9-]{10}|[a-z_]+: [0-9.]+)$' || BAD_LINES=$((BAD_LINES + 1))
done < <(ds_file "report-$DS_DATE.md")
assert_eq "every report line is a label and a number" "0" "$BAD_LINES"

# --- review fixes: corrupt previous files, odd ids, odd costs, cap, duplicates ---
ds_prev_branch() { # ds_prev_branch <date> <printf format for learnings.md>: a previous dream branch
  ( cd "$DS_REPO" && git checkout -q -b "dream/$1" && mkdir dream && printf -- "$2" > dream/learnings.md \
    && git add -A && git commit -q --no-verify -m prev && git checkout -q main )
}
ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
ds_prev_branch 2026-11-29 '\377\376 junk bytes\n- stage 1 | process | friction 4, revert 0 | as of 2026-11-29\n'
ds_apply "$DS_DIR/n1.json"
assert_eq "a previous file with non-UTF-8 bytes does not crash the run" "0 yes" "$DS_EXIT $(ds_branch "$DS_DATE")"
ds_has "its valid line is carried forward" "$(ds_file learnings.md)" "- stage 1 | process | friction 4, revert 0 | as of 2026-11-29"
assert_eq "its junk goes to the quarantine" "1" "$(grep -c 'junk bytes' "$DS_REPORTS/quarantine.txt")"

ds_new
printf '{"tallies":[{"stage":3,"category":"test-coverage","friction":1,"revert":0,"sources":["aaaaaaaaaaaa","aaaaaaaaaaaa\\n"]}],"statuses":[],"stats":{},"cost":0}' > "$DS_DIR/nl.json"
ds_apply "$DS_DIR/nl.json"
assert_eq "an id with a trailing newline is not a second source" "0" "$(ds_file proposals.md | grep -c '^- ')"

for odd_cost in -0.0 1e400 "1$(printf '0%.0s' $(seq 1 400))" -3 '"x"'; do
  ds_new
  printf '{"tallies":[{"stage":3,"category":"test-coverage","friction":1,"revert":0,"sources":["aaaaaaaaaaaa"]}],"statuses":[],"stats":{},"cost":%s}' "$odd_cost" > "$DS_DIR/c.json"
  ds_apply "$DS_DIR/c.json"
  assert_eq "cost ${odd_cost:0:12} does not crash the run" "0 yes" "$DS_EXIT $(ds_branch "$DS_DATE")"
  ds_has "cost ${odd_cost:0:12} renders as 0.0000" "$(cat "$DS_REPORTS/$DS_DATE.md")" "cost_usd: 0.0000"
done

ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
ds_prev_branch 2026-11-29 '# Dream learnings\n\n- stage 1 | process | friction 4, revert 0 | as of 2026-11-29\n\n## Superseded 2026-99-99\n- stage 1 | process | friction 1, revert 0 | as of 2026-11-01\n\n## Superseded \xd9\xa2\xd9\xa0\xd9\xa2\xd9\xa6-11-29\n'
ds_apply "$DS_DIR/n1.json"
assert_eq "an impossible Superseded heading date is not republished" "0" "$(ds_file learnings.md | grep -c '2026-99-99')"
assert_eq "a Superseded heading with non-ASCII digits is not republished" "0" "$(ds_file learnings.md | LC_ALL=C grep -c "$(printf '\xd9\xa2')")"
assert_eq "both headings went to the quarantine" "2" "$(grep -c '^## Superseded' "$DS_REPORTS/quarantine.txt")"

ds_new
echo '{"tallies":[{"stage":3,"category":"test-coverage","friction":0,"revert":0,"sources":["aaaaaaaaaaaa"]}],"statuses":[],"stats":{},"cost":0}' > "$DS_DIR/zero.json"
ds_apply "$DS_DIR/zero.json"
assert_eq "a tally with no friction and no revert is dropped: no branch" "0 no" "$DS_EXIT $(ds_branch "$DS_DATE")"

ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
ds_prev_branch 2026-11-29 '- stage 3 | test-coverage | friction 9999, revert 0 | as of 2026-11-29\n'
ds_apply "$DS_DIR/n1.json"
assert_eq "counts stop at 9999" "friction 9999, revert 0" "$(ds_file learnings.md | grep '^- stage 3' | head -1 | sed -E 's/.*(friction [0-9]+, revert [0-9]+).*/\1/')"

ds_new
ds_night "$DS_DIR/n1.json" 1 0 aaaaaaaaaaaa
ds_prev_branch 2026-11-29 '- stage 1 | process | friction 4, revert 0 | as of 2026-11-29\n- stage 1 | process | friction 7, revert 0 | as of 2026-11-28\n'
ds_apply "$DS_DIR/n1.json"
assert_eq "a second active line for one cell is quarantined, not silently dropped" "- stage 1 | process | friction 7, revert 0 | as of 2026-11-28" "$(cat "$DS_REPORTS/quarantine.txt")"

ds_new
echo '{"tallies":[{"stage":3,"category":"test-coverage","friction":1,"revert":0,"sources":["aaaaaaaaaaaa"]}],"statuses":[{"stage":3,"category":"test-coverage","status":"ok"},{"stage":3,"category":"test-coverage","status":"conflict"}],"stats":{},"cost":0}' > "$DS_DIR/both.json"
ds_apply "$DS_DIR/both.json"
assert_eq "contradictory statuses for one cell give CONFLICT" "- stage 3 | test-coverage | friction 1, revert 0 | as of 2026-11-30 | CONFLICT" "$(ds_file learnings.md | grep '^- stage')"
