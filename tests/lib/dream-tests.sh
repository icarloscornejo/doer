# =====================================================================
# DOER-8b: the runner half of the nightly dream (lib/helpers/dream.py)
# =====================================================================
# Sourced from tests/helpers.sh AFTER new_scratch_repo is defined. The real
# claude is NEVER called: every case points WK_CLAUDE_BIN at a per-case stub that
# logs argv, stdin and env and answers from files, while a fake `claude` that
# exits 99 sits first on PATH to prove only the variable is used. The state half
# is the real one (tests/lib/dream-state-tests.sh covers it on its own).
DREAM_PY="${REPO_ROOT}/lib/helpers/dream.py"
DR_N=0
DR_FAKEBIN="$TMPDIR_TEST/dream-fakebin"
mkdir -p "$DR_FAKEBIN"
printf '#!/bin/sh\ntouch "%s/called"\nexit 99\n' "$DR_FAKEBIN" > "$DR_FAKEBIN/claude"
chmod +x "$DR_FAKEBIN/claude"
DR_ANALYZER_DEFAULT='{"findings":[{"stage":3,"category":"test-coverage","signal":"friction"}]}'
DR_ORGANIZER_DEFAULT='{"entries":[{"stage":3,"category":"test-coverage","status":"ok"}]}'
# Runs dream.py under an audit hook that writes a marker when anything under a watched root is opened or listed.
DR_AUDIT_CODE='
import os, runpy, sys
marker, roots, script = sys.argv[1], [os.path.realpath(r) for r in sys.argv[2].split(":") if r], sys.argv[3]
sys.argv = [script] + sys.argv[4:]
def hook(event, args):
    if event in ("open", "os.scandir", "os.listdir") and args and isinstance(args[0], (str, bytes)):
        real = os.path.realpath(os.fsdecode(args[0]))
        if any(real == r or real.startswith(r + os.sep) for r in roots):
            with open(marker, "a") as handle: handle.write(real + "\n")
sys.addaudithook(hook)
runpy.run_path(script, run_name="__main__")
'

dr_stub() { # per-case stub with absolute paths baked in (the child env is scrubbed)
  cat > "$DR_STUB" <<EOF
#!/usr/bin/env bash
D="$DR_DIR"
n=\$(( \$(cat "\$D/count" 2>/dev/null || echo 0) + 1 )); echo \$n > "\$D/count"
echo \$\$ > "\$D/stub.pid"
printf '%s\n' "CALL \$n" "\$@" >> "\$D/argv.log"
cat > "\$D/stdin.\$n"
env | sort > "\$D/env.\$n"
[ -f "\$D/sleep" ] && sleep 60
[ -f "\$D/exit" ] && exit \$(cat "\$D/exit")
if grep -q '^ROLE: organizer' "\$D/stdin.\$n"; then role=organizer; else role=analyzer; fi
f="\$D/replies/\$role.\$n.out"; [ -f "\$f" ] || f="\$D/replies/\$role.out"
if [ -f "\$f" ]; then cat "\$f"; exit 0; fi
inner="\$(cat "\$D/replies/\$role.inner")"
jq -cn --arg r "\$inner" '{type:"result",subtype:"success",is_error:false,result:\$r,total_cost_usd:0.0123}'
EOF
  chmod +x "$DR_STUB"
}
dr_new() { # fresh home, repo with a base commit and an origin/main ref, stub, default replies
  DR_N=$((DR_N + 1))
  DR_DIR="$TMPDIR_TEST/dream$DR_N"
  DR_HOME="$DR_DIR/h/.claude-me"
  DR_REPO="$DR_DIR/repo"
  DR_STUB="$DR_DIR/claude-stub"
  DR_DATE="2026-11-30"; DR_TZ="UTC"; DR_EXTRA_ENV=""; DR_USE_TEST_HOME=1; DR_NO_TMP=0; DR_TMPDIR="$TMPDIR_TEST"; DR_AUDIT_ROOTS=""
  mkdir -p "$DR_HOME/projects/p1" "$DR_DIR/replies"
  new_scratch_repo "$DR_REPO" main
  ( cd "$DR_REPO" && echo base > base.txt && git add -A && git commit -q --no-verify -m base && git update-ref refs/remotes/origin/main HEAD )
  printf '%s' "$DR_ANALYZER_DEFAULT" > "$DR_DIR/replies/analyzer.inner"
  printf '%s' "$DR_ORGANIZER_DEFAULT" > "$DR_DIR/replies/organizer.inner"
  rm -f "$DR_FAKEBIN/called" "$DR_DIR/audit.marker"
  dr_stub
}
dr_envargs() { # fills DR_ENV with the scrubbed environment plus planted sentinels
  DR_ENV=(PATH="$DR_FAKEBIN:$PATH" HOME="$DR_DIR/h" TZ="$DR_TZ" WK_CLAUDE_BIN="$DR_STUB" GIT_DIR=/nonexistent CLAUDE_CODE_SESSION_ID=planted SECRET_TOKEN=planted)
  [ "$DR_NO_TMP" = 0 ] && DR_ENV+=(TMPDIR="$DR_TMPDIR" LANG=C)
  [ "$DR_USE_TEST_HOME" = 1 ] && DR_ENV+=(WK_DREAM_TEST_HOME="$DR_HOME")
  return 0
}
dr_run() { # dr_run <extra helper args>: stdout+stderr in DR_OUT, exit in DR_EXIT
  dr_envargs
  local -a cmd=(python3 "$DREAM_PY")
  [ -n "$DR_AUDIT_ROOTS" ] && cmd=(python3 -c "$DR_AUDIT_CODE" "$DR_DIR/audit.marker" "$DR_AUDIT_ROOTS" "$DREAM_PY")
  # shellcheck disable=SC2086
  DR_OUT="$(cd "$DR_DIR" && env -i "${DR_ENV[@]}" $DR_EXTRA_ENV "${cmd[@]}" --repo "$DR_REPO" --date "$DR_DATE" "$@" 2>&1)"
  DR_EXIT=$?
}
dr_tx() { # dr_tx <name> <iso ts> <user text> <assistant text> [cwd]
  local file="$DR_HOME/projects/p1/$1.jsonl"
  jq -cn --arg ts "$2" --arg u "$3" --arg cwd "${5:-$DR_REPO}" '{type:"user",timestamp:$ts,cwd:$cwd,message:{role:"user",content:$u}}' >> "$file"
  jq -cn --arg ts "$2" --arg a "$4" '{type:"assistant",timestamp:$ts,message:{role:"assistant",content:[{type:"text",text:$a}]}}' >> "$file"
}
dr_ticket() { # dr_ticket <id> <stage5 status> <stage5 completed_at> [old]: old drops no_pr, lesson scope and loop_outcome
  local dir="$DR_DIR/proj/.doer/tickets/$1"
  mkdir -p "$dir"
  jq -n --arg st "$2" --arg ts "$3" --arg old "${4:-}" '{ticket_id:"T-1",title:"PlantedTitle",branch:"planted/branch",no_pr:true,created_at:"2026-11-29T09:00:00Z",
    stages:{"1":{status:"complete",completed_at:"2026-11-29T10:00:00Z"},"2":{status:"complete"},"3":{status:"complete",iterations:2,loop_outcome:"converged"},"4":{status:"skipped"},"5":{status:$st,completed_at:$ts}},
    code_review:[{blockers:[{id:"b1"},{id:"b2"}],auto_fixes:[1],suggestions:[1,2,3],info:[]},{prior_blockers_still_open:[{id:"b1"}],new_blockers:[{id:"b3"}],auto_fixes:[],suggestions:[],info:[1]}],
    lessons_captured:[{slug:"s",scope:"general"},{slug:"t"}]}
    | if $old == "old" then del(.no_pr) | del(.stages["3"].loop_outcome) | .lessons_captured = [{slug:"s"},{slug:"t"}] else . end' > "$dir/metadata.json"
}
dr_wrap() { jq -cn --arg r "$1" --argjson c "${2:-0.0123}" '{type:"result",subtype:"success",is_error:false,result:$r,total_cost_usd:$c}'; }
dr_file() { git -C "$DR_REPO" show "dream/$DR_DATE:dream/$1" 2>/dev/null; }
dr_branch() { git -C "$DR_REPO" rev-parse -q --verify "refs/heads/dream/$1" >/dev/null 2>&1 && echo yes || echo no; }
dr_calls() { cat "$DR_DIR/count" 2>/dev/null || echo 0; }
dr_report() { cat "$DR_HOME/wk/dreams/$DR_DATE.md" 2>/dev/null; }
dr_stat() { dr_report | sed -n "s/^$1: //p"; }
dr_has() { if printf '%s\n' "$2" | grep -qF -- "$3"; then pass "dream: $1"; else fail "dream: $1" "missing '$3'"; fi; }
dr_lacks() { if printf '%s\n' "$2" | grep -qF -- "$3"; then fail "dream: $1" "found '$3'"; else pass "dream: $1"; fi; }
dr_snapshot() { ( cd "$DR_DIR" && find . | sort && find . -type f -exec cksum {} + | sort ); }
dr_marker() { [ -s "$DR_DIR/audit.marker" ] && echo yes || echo no; }

python3 -c "import ast; ast.parse(open('${DREAM_PY}').read())" 2>/dev/null && pass "dream.py parses" || fail "dream.py parses"
DREAM_LINES="$(wc -l < "$DREAM_PY" 2>/dev/null | tr -d ' ')"
if [ -n "$DREAM_LINES" ] && [ "$DREAM_LINES" -le 399 ]; then pass "dream.py stays under 400 lines"; else fail "dream.py stays under 400 lines" "has '$DREAM_LINES'"; fi

# --- happy path, argv, stdin, env ---
dr_new
dr_tx t1 "2026-11-30T10:00:00Z" "please add the test" "I added the test"
dr_run
assert_eq "happy path exits 0" "0" "$DR_EXIT"
assert_eq "one analyzer and one organizer call" "2" "$(dr_calls)"
assert_eq "the branch is created" "yes" "$(dr_branch "$DR_DATE")"
assert_eq "the learnings line is rendered" "- stage 3 | test-coverage | friction 1, revert 0 | as of 2026-11-30" "$(dr_file learnings.md | grep '^- stage')"
assert_eq "the current branch and working tree are untouched" "main " "$(git -C "$DR_REPO" rev-parse --abbrev-ref HEAD) $(git -C "$DR_REPO" status --porcelain)"
assert_eq "the report holds the summed cost" "0.0246" "$(dr_report | sed -n 's/^cost_usd: //p')"
assert_eq "the report holds the calls and units" "2 1" "$(dr_stat calls) $(dr_stat units_transcripts)"
assert_eq "the fake claude on PATH was never reached" "no" "$([ -e "$DR_FAKEBIN/called" ] && echo yes || echo no)"
ARGV_LOG="$(cat "$DR_DIR/argv.log")"
for flag in -p --safe-mode --no-session-persistence --output-format json --permission-mode dontAsk --effort low haiku sonnet; do dr_has "argv carries $flag" "$ARGV_LOG" "$flag"; done
assert_eq "--tools is passed once per call and followed by an empty argument" "2 " "$(grep -cx -- '--tools' "$DR_DIR/argv.log") $(grep -A1 -x -- '--tools' "$DR_DIR/argv.log" | sed -n 2p)"
assert_eq "--effort is followed by low" "low" "$(grep -A1 -x -- '--effort' "$DR_DIR/argv.log" | sed -n 2p)"
dr_lacks "no argv entry carries prompt text" "$ARGV_LOG" "please add the test"
assert_eq "both prompts start with the marker line" "DOER-DREAM-INPUT DOER-DREAM-INPUT" "$(head -1 "$DR_DIR/stdin.1") $(head -1 "$DR_DIR/stdin.2")"
dr_has "the analyzer stdin carries the transcript text" "$(cat "$DR_DIR/stdin.1")" "please add the test"
ENV_OUT="$(grep -v '^\(PWD\|SHLVL\|_\|OLDPWD\)=' "$DR_DIR/env.1")"
assert_eq "the child env has exactly the five names" "5" "$(printf '%s\n' "$ENV_OUT" | wc -l | tr -d ' ')"
dr_has "CLAUDE_CONFIG_DIR is the personal home" "$ENV_OUT" "CLAUDE_CONFIG_DIR=$(cd "$DR_HOME" && pwd -P)"
dr_has "TMPDIR is the private temp dir under the reports dir" "$ENV_OUT" "TMPDIR=$(cd "$DR_HOME" && pwd -P)/wk/dreams/tmp"
for sentinel in GIT_DIR CLAUDE_CODE_SESSION_ID SECRET_TOKEN; do dr_lacks "child env drops $sentinel" "$ENV_OUT" "$sentinel="; done
dr_new
dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
DR_NO_TMP=1; dr_run
assert_eq "a parent without TMPDIR and LANG still gives the child five names" "5" "$(grep -v '^\(PWD\|SHLVL\|_\|OLDPWD\)=' "$DR_DIR/env.1" | wc -l | tr -d ' ')"

# --- selection and shaping (dry run) ---
dr_new
dr_tx today "2026-11-30T10:00:00Z" "TODAYTEXT" "ok"
dr_tx other "2026-11-29T10:00:00Z" "OTHERDAYTEXT" "ok"
mkdir -p "$DR_HOME/projects/p1/today/subagents"; dr_tx "today/subagents/agent" "2026-11-30T10:00:00Z" "SUBAGENTTEXT" "ok"
dr_tx marker "2026-11-30T10:00:00Z" "DOER-DREAM-INPUT earlier dream session" "ok"
dr_tx midnight "2026-11-29T23:00:00Z" "DOER-DREAM-INPUT yesterday" "ok"; dr_tx midnight "2026-11-30T01:00:00Z" "continued today" "ok"
printf '{"type":"user","timestamp":"2026-11-30T10:05:00Z","message":{"content":"TRUNC' >> "$DR_HOME/projects/p1/today.jsonl"
printf '\377\376 not utf8\n' >> "$DR_HOME/projects/p1/today.jsonl"
dr_run --dry-run
assert_eq "dry run exits 0" "0" "$DR_EXIT"
dr_has "only the day's real transcript is a unit" "$DR_OUT" "units: transcripts=1 tickets=0"
dr_has "dry run names the target branch" "$DR_OUT" "target: dream/$DR_DATE"
assert_eq "dry run made no call and created nothing in home" "0 no" "$(dr_calls) $([ -e "$DR_HOME/wk" ] && echo yes || echo no)"

dr_new
jq -cn --arg cwd "$DR_REPO" '{type:"user",timestamp:"2026-11-30T09:00:00Z",cwd:$cwd,message:{content:"USERSTRING"}}' >> "$DR_HOME/projects/p1/t.jsonl"
jq -cn '{type:"user",timestamp:"2026-11-30T09:01:00Z",message:{content:[{type:"tool_result",content:"TOOLRESULTSECRET"},{type:"text",text:"USERBLOCK"}]}}' >> "$DR_HOME/projects/p1/t.jsonl"
jq -cn '{type:"assistant",timestamp:"2026-11-30T09:02:00Z",message:{content:[{type:"tool_use",name:"Bash",input:{command:"TOOLUSESECRET"}},{type:"text",text:"ASSISTANTBLOCK"}]}}' >> "$DR_HOME/projects/p1/t.jsonl"
jq -cn '{type:"assistant",timestamp:"2026-11-30T09:03:00Z",isSidechain:true,message:{content:[{type:"text",text:"SIDECHAINTEXT"}]}}' >> "$DR_HOME/projects/p1/t.jsonl"
jq -cn --arg big "$(head -c 30000 /dev/zero | tr '\0' x)" '{type:"user",timestamp:"2026-11-30T09:04:00Z",message:{content:$big}}' >> "$DR_HOME/projects/p1/t.jsonl"
printf '{"type":"user","timestamp":"2026-11-30T09:05:00Z","message":{"content":"TRUNC' >> "$DR_HOME/projects/p1/t.jsonl"
printf '\n\377\376 not utf8\n' >> "$DR_HOME/projects/p1/t.jsonl"
dr_run
ANALYZER_IN="$(cat "$DR_DIR/stdin.1")"
for want in USERSTRING USERBLOCK ASSISTANTBLOCK; do dr_has "stdin carries $want" "$ANALYZER_IN" "$want"; done
for unwanted in TOOLRESULTSECRET TOOLUSESECRET SIDECHAINTEXT; do dr_lacks "stdin lacks $unwanted" "$ANALYZER_IN" "$unwanted"; done
assert_eq "the transcript text is capped at 12000 characters" "yes" "$([ "$(sed -n '/^INPUT:$/,$p' "$DR_DIR/stdin.1" | tail -n +2 | wc -m | tr -d ' ')" -le 12001 ] && echo yes || echo no)"
assert_eq "truncated and non-UTF-8 lines are counted as bad lines" "2" "$(dr_stat bad_lines)"

dr_new
DR_TZ="America/Santiago"
dr_tx late "2026-12-01T02:00:00Z" "late local evening" "ok"
dr_ticket T-1 complete "2026-12-01T01:30:00Z"
mkdir -p "$DR_DIR/proj/sub/deeper"
dr_tx tcwd "2026-12-01T02:10:00Z" "ticket cwd" "ok" "$DR_DIR/proj/sub/deeper"
dr_tx tcwd2 "2026-12-01T02:20:00Z" "ticket cwd again" "ok" "$DR_DIR/proj"
jq -cn --arg cwd "$DR_DIR/proj" '{type:"system",timestamp:"2026-12-01T02:30:00Z",cwd:$cwd}' > "$DR_HOME/projects/p1/nontext.jsonl"
dr_run --dry-run --date 2026-11-30
dr_has "after-midnight UTC counts on the previous local date; a ticket found by two cwds is one unit" "$DR_OUT" "units: transcripts=3 tickets=1"
dr_run --dry-run --date 2026-12-01
dr_has "and not on the next local date" "$DR_OUT" "units: transcripts=0 tickets=0"
dr_new
dr_ticket T-1 pending ""
dr_tx tcwd "2026-11-30T10:00:00Z" "ticket cwd" "ok" "$DR_DIR/proj"
dr_run --dry-run
dr_has "an open ticket is not a unit and counts nowhere" "$DR_OUT" "tickets=0 skipped_budget=0 skipped_other=0"
dr_ticket T-1 complete "t"
dr_run --dry-run
dr_has "an unparsable stage 5 time skips the file and counts it" "$DR_OUT" "tickets=0 skipped_budget=0 skipped_other=1"
dr_ticket T-1 complete "2026-11-29T12:00:00Z"
dr_run --dry-run
dr_has "a ticket closed on another date counts nowhere" "$DR_OUT" "tickets=0 skipped_budget=0 skipped_other=0"

dr_new
dr_ticket T-1 complete "2026-11-30T12:00:00Z" old
dr_tx tcwd "2026-11-30T10:00:00Z" "ticket cwd" "ok" "$DR_DIR/proj"
dr_run
TICKET_IN="$(grep -l '"kind": "ticket"' "$DR_DIR"/stdin.* | head -1)"
TICKET_JSON="$(tail -1 "$TICKET_IN")"
assert_eq "an old ticket gets the historical defaults" "false other 0 2" "$(printf '%s' "$TICKET_JSON" | jq -r '[.no_pr,.loop_outcome,.lessons.general,.lessons.project]|join(" ")')"
assert_eq "ticket review counts do not recount carried blockers" "3 1 3 1" "$(printf '%s' "$TICKET_JSON" | jq -r '[.review.blockers,.review.auto_fixes,.review.suggestions,.review.info]|join(" ")')"
for private in PlantedTitle planted/branch T-1; do dr_lacks "ticket stdin has no $private" "$(cat "$TICKET_IN")" "$private"; done

# --- containment: links, the work profile, hard links, case, tmp ---
dr_new
mkdir -p "$DR_DIR/h/.claude-in/projects/z"
jq -cn --arg cwd "$DR_REPO" '{type:"user",timestamp:"2026-11-30T10:00:00Z",cwd:$cwd,message:{content:"WORKTEXT"}}' > "$DR_DIR/h/.claude-in/projects/z/evil.jsonl"
ln -s "$DR_DIR/h/.claude-in/projects/z" "$DR_HOME/projects/p2"
ln "$DR_DIR/h/.claude-in/projects/z/evil.jsonl" "$DR_HOME/projects/p1/hard.jsonl"
ln -s "$DR_DIR/h/.claude-in/projects/z/evil.jsonl" "$DR_HOME/projects/p1/soft.jsonl"
DR_AUDIT_ROOTS="$DR_DIR/h/.claude-in"
dr_run --dry-run
dr_has "a project dir, a hard link and a soft link into the work profile are skipped" "$DR_OUT" "units: transcripts=0 tickets=0 skipped_budget=0 skipped_other=3"
assert_eq "and the work profile was never opened or listed" "no" "$(dr_marker)"
dr_new
dr_ticket T-1 complete "2026-11-30T12:00:00Z"
mkdir -p "$DR_DIR/elsewhere"; mv "$DR_DIR/proj/.doer/tickets/T-1" "$DR_DIR/elsewhere/T-9"
ln -s "$DR_DIR/elsewhere/T-9" "$DR_DIR/proj/.doer/tickets/T-9"
dr_tx tcwd "2026-11-30T10:00:00Z" "ticket cwd" "ok" "$DR_DIR/proj"
DR_AUDIT_ROOTS="$DR_DIR/elsewhere"; dr_run --dry-run
dr_has "a ticket dir linked out of the project is skipped and counted" "$DR_OUT" "tickets=0 skipped_budget=0 skipped_other=1"
assert_eq "and its target was never opened" "no" "$(dr_marker)"
dr_new
dr_ticket T-1 complete "2026-11-30T12:00:00Z"
mkdir -p "$DR_DIR/elsewhere/work"; ln -s "$DR_DIR/elsewhere/work" "$DR_DIR/h/.claude-in"
mkdir -p "$DR_DIR/elsewhere/work/proj/.doer/tickets/T-2"; cp "$DR_DIR/proj/.doer/tickets/T-1/metadata.json" "$DR_DIR/elsewhere/work/proj/.doer/tickets/T-2/"
dr_tx wk "2026-11-30T10:00:00Z" "cwd inside the work profile" "ok" "$DR_DIR/elsewhere/work/proj"
DR_AUDIT_ROOTS="$DR_DIR/elsewhere/work"; dr_run --dry-run
dr_has "a cwd inside the work profile (which is a link) feeds no ticket" "$DR_OUT" "tickets=0"
assert_eq "and the work profile was never opened or listed" "no" "$(dr_marker)"
dr_new
dr_ticket T-1 complete "2026-11-30T12:00:00Z"
mkdir -p "$DR_DIR/h/.CLAUDE-IN/x"; ln -s "$DR_DIR/proj" "$DR_DIR/h/.CLAUDE-IN/x/alias"
dr_tx mixed "2026-11-30T10:00:00Z" "mixed-case component" "ok" "$DR_DIR/h/.CLAUDE-IN/x/alias"
DR_AUDIT_ROOTS="$DR_DIR/proj/.doer"; dr_run --dry-run
dr_has "a cwd with a mixed-case .claude-in component that links to a checkout feeds no ticket" "$DR_OUT" "tickets=0"
assert_eq "and that checkout's tickets were never opened or listed" "no" "$(dr_marker)"
dr_new; DR_HOME="$DR_DIR/h/.claude-in"; mkdir -p "$DR_HOME"; dr_run --dry-run
assert_eq "a .claude-in home is refused" "2" "$DR_EXIT"
DR_HOME="$DR_DIR/h/.CLAUDE-IN/.claude-me"; mkdir -p "$DR_HOME"; dr_run --dry-run
assert_eq "a mixed-case .claude-in component is refused" "2" "$DR_EXIT"
dr_new; mkdir -p "$DR_DIR/h/.claude-me/projects/p1"; DR_USE_TEST_HOME=0
dr_tx prod "2026-11-30T10:00:00Z" "production home" "ok"; dr_run --dry-run
dr_has "production reads HOME/.claude-me without the test variable" "$DR_OUT" "units: transcripts=1"
dr_new; rmdir "$DR_HOME/projects/p1" "$DR_HOME/projects"; dr_run --dry-run
dr_has "a missing projects dir is zero units, not an error" "$DR_OUT" "units: transcripts=0 tickets=0"

dr_new
dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
mkdir -p "$DR_DIR/h/.claude-in/tmp"; DR_TMPDIR="$DR_DIR/h/.claude-in/tmp"; DR_AUDIT_ROOTS=""
dr_run
assert_eq "an inherited TMPDIR into the work profile creates nothing there" "0" "$(ls -A "$DR_DIR/h/.claude-in/tmp" | wc -l | tr -d ' ')"
assert_eq "and the run still publishes" "0 yes" "$DR_EXIT $(dr_branch "$DR_DATE")"
dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
mkdir -p "$DR_DIR/elsewhere/dreams"; mkdir -p "$DR_HOME"; ln -s "$DR_DIR/elsewhere" "$DR_HOME/wk"
dr_run
assert_eq "a link at <home>/wk exits 2 and creates nothing behind it" "2 0" "$DR_EXIT $(ls -A "$DR_DIR/elsewhere/dreams" | wc -l | tr -d ' ')"
for linked in quarantine.txt dream.lock; do
  dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
  mkdir -p "$DR_HOME/wk/dreams"; : > "$DR_DIR/target.txt"; ln -s "$DR_DIR/target.txt" "$DR_HOME/wk/dreams/$linked"
  dr_run
  assert_eq "a linked $linked exits 2 with no call" "2 0" "$DR_EXIT $(dr_calls)"
done

# --- odd input that must not crash the run ---
dr_new
printf '{"type":"user","timestamp":"2026-11-30T10:00:00Z","cwd":"%s","message":{"content":"bad \\ud83d end"}}\n' "$DR_REPO" > "$DR_HOME/projects/p1/surrogate.jsonl"
printf '{"type":"user","timestamp":"2026-11-30T10:01:00Z","cwd":"/a\\u0000b","message":{"content":"nul cwd"}}\n[1,2]\n"text"\n' > "$DR_HOME/projects/p1/odd.jsonl"
printf '{"type":"user","timestamp":"0001-01-01T00:00:00Z","message":{"content":"ancient"}}\n{"type":"user","timestamp":"9999-12-31T23:59:59Z","message":{"content":"future"}}\n' > "$DR_HOME/projects/p1/limits.jsonl"
dr_ticket T-1 complete "2026-11-30T12:00:00Z"
jq '.stages["1"].status = ["x"] | .stages["3"].loop_outcome = {}' "$DR_DIR/proj/.doer/tickets/T-1/metadata.json" > "$DR_DIR/m.json" && mv "$DR_DIR/m.json" "$DR_DIR/proj/.doer/tickets/T-1/metadata.json"
dr_tx tcwd "2026-11-30T10:00:00Z" "ticket cwd" "ok" "$DR_DIR/proj"
DR_TZ="America/Santiago"; dr_run
assert_eq "a lone surrogate, a NUL cwd, non-object lines, timestamps at the datetime limits and a ticket with list-valued fields do not crash" "0 yes" "$DR_EXIT $(dr_branch "$DR_DATE")"
dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
mkdir -p "$DR_HOME/wk/dreams"; : > "$DR_DIR/target.txt"; ln "$DR_DIR/target.txt" "$DR_HOME/wk/dreams/quarantine.txt"
dr_run; assert_eq "a hard-linked state file exits 2 with no call" "2 0" "$DR_EXIT $(dr_calls)"
dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
mkdir -p "$DR_HOME/wk/dreams"; : > "$DR_DIR/target.txt"; ln "$DR_DIR/target.txt" "$DR_HOME/wk/dreams/dream-seen.json.tmp"
dr_run; assert_eq "a hard-linked ledger temp file exits 2 with no call" "2 0" "$DR_EXIT $(dr_calls)"

# --- flags ---
dr_new
dr_run --date 2026-02-30 --dry-run; assert_eq "an impossible date exits 2" "2" "$DR_EXIT"
dr_run --max-calls 1 --dry-run; assert_eq "--max-calls 1 exits 2" "2" "$DR_EXIT"
dr_run --analyzer-model=-bad --dry-run; assert_eq "a model id with a leading dash exits 2" "2" "$DR_EXIT"
dr_run "--analyzer-model=haiku
" --dry-run; assert_eq "a model id with a trailing newline exits 2" "2" "$DR_EXIT"
dr_run --effort extreme --dry-run; assert_eq "an unknown effort exits 2" "2" "$DR_EXIT"
dr_run --repo "$DR_DIR" --dry-run; assert_eq "a non-git repo exits 2" "2" "$DR_EXIT"
dr_run --bogus; assert_eq "an unknown flag exits 2" "2" "$DR_EXIT"

# --- the call contract ---
dr_new
dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
printf '%s' '{"type":"result","is_error":true,"result":"x","total_cost_usd":0.1}' > "$DR_DIR/replies/analyzer.out"
dr_run; assert_eq "is_error with exit 0 is fatal, nothing published" "1 no" "$DR_EXIT $(dr_branch "$DR_DATE")"
dr_has "and the fatal message tells to rerun that date" "$DR_OUT" "rerun with --date $DR_DATE"
echo 7 > "$DR_DIR/exit"; rm "$DR_DIR/replies/analyzer.out"
dr_run; assert_eq "a nonzero exit is fatal" "1" "$DR_EXIT"; dr_lacks "and never echoes child text" "$DR_OUT" "hello"
rm "$DR_DIR/exit"; touch "$DR_DIR/sleep"; DR_EXTRA_ENV="WK_DREAM_TIMEOUT=1"
dr_run; assert_eq "a hung call times out and is fatal" "1 no" "$DR_EXIT $(dr_branch "$DR_DATE")"
rm "$DR_DIR/sleep"; DR_EXTRA_ENV=""
printf '%s' '{"type":"result","is_error":false,"result":"x","total_cost_usd":NaN}' > "$DR_DIR/replies/analyzer.out"
dr_run; assert_eq "an envelope with a NaN literal is fatal" "1" "$DR_EXIT"
rm "$DR_DIR/replies/analyzer.out"
printf 'echo hi\n' > "$DR_DIR/noshebang"; chmod +x "$DR_DIR/noshebang"; DR_STUB_SAVE="$DR_STUB"; DR_STUB="$DR_DIR/noshebang"
dr_run; assert_eq "a launch failure is fatal without a traceback" "1" "$DR_EXIT"; dr_lacks "no traceback" "$DR_OUT" "Traceback"
DR_STUB="$DR_DIR/missing-binary"; dr_run
assert_eq "a bad WK_CLAUDE_BIN is fatal, no fallback to PATH, no call" "1 no" "$DR_EXIT $([ -e "$DR_FAKEBIN/called" ] && echo yes || echo no)"
DR_STUB="$DR_STUB_SAVE"
dr_new; dr_run
assert_eq "zero units need no claude at all and make no call" "0 0" "$DR_EXIT $(dr_calls)"
assert_eq "zero units still write the report" "yes" "$([ -s "$DR_HOME/wk/dreams/$DR_DATE.md" ] && echo yes || echo no)"

dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
dr_wrap '{"findings":[{"stage":3,"category":"test-coverage","signal":"friction"}]}' | jq -c '.result = null' > "$DR_DIR/replies/analyzer.out"
dr_run; assert_eq "an envelope whose result is not a string drops the reply" "0 no 1" "$DR_EXIT $(dr_branch "$DR_DATE") $(dr_stat dropped_replies)"
for odd_cost in 1e400 true '"x"' null -1 "1$(printf '0%.0s' $(seq 1 400))"; do
  dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
  dr_wrap "$DR_ANALYZER_DEFAULT" 0 | sed "s/\"total_cost_usd\":0/\"total_cost_usd\":$odd_cost/" > "$DR_DIR/replies/analyzer.out"
  dr_run
  assert_eq "cost ${odd_cost:0:10} is counted as missing, the run goes on" "0 yes 1" "$DR_EXIT $(dr_branch "$DR_DATE") $(dr_stat cost_missing)"
done
dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
dr_wrap "$DR_ANALYZER_DEFAULT" 999999.5 > "$DR_DIR/replies/analyzer.out"; dr_wrap "$DR_ORGANIZER_DEFAULT" 0.5 > "$DR_DIR/replies/organizer.out"
dr_run; assert_eq "costs that sum to 10**6 are reported as 0 and counted missing" "0.0000 1" "$(dr_stat cost_usd) $(dr_stat cost_missing)"

dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
dr_wrap "$(printf '```json\n%s\n```' "$DR_ANALYZER_DEFAULT")" > "$DR_DIR/replies/analyzer.out"
dr_run; assert_eq "a fenced JSON reply is accepted" "yes" "$(dr_branch "$DR_DATE")"
for bad in '{"findings":[{"stage":true,"category":"test-coverage","signal":"friction"}]}' '{"findings":[{"stage":3,"stage":4,"category":"test-coverage","signal":"friction"}]}' 'not json at all' '{"findings":"x"}' '{"findings":[{"stage":3,"category":"made-up","signal":"friction"},{"stage":3,"category":"/Users/x/p","signal":"revert"}]}'; do
  dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"; printf '%s' "$bad" > "$DR_DIR/replies/analyzer.inner"
  dr_run
  assert_eq "bad analyzer reply: no branch, no organizer call: $bad" "0 no 1" "$DR_EXIT $(dr_branch "$DR_DATE") $(dr_calls)"
done
dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
{ printf '{"findings":[{"stage":9,"category":"test-coverage","signal":"friction"}'; for _ in $(seq 1 21); do printf ',{"stage":3,"category":"test-coverage","signal":"friction"}'; done; printf ']}'; } > "$DR_DIR/replies/analyzer.inner"
dr_run
assert_eq "an invalid finding then 21 valid ones: the first 20 valid kept, 2 dropped" "friction 20, 2" "$(dr_file learnings.md | grep '^- stage' | sed -E 's/.*(friction [0-9]+),.*/\1/'), $(dr_stat dropped_findings)"
dr_new; dr_tx a "2026-11-30T10:00:00Z" "first" "ok"; dr_tx b "2026-11-30T11:00:00Z" "second" "ok"
dr_wrap 'not json' 0.5 > "$DR_DIR/replies/analyzer.1.out"
dr_run
assert_eq "one bad reply among valid ones keeps going, counted, its cost still summed" "yes 1 0.5246" "$(dr_branch "$DR_DATE") $(dr_stat dropped_replies) $(dr_stat cost_usd)"
dr_new; dr_tx a "2026-11-30T10:00:00Z" "first" "ok"
printf '%s' 'not json' > "$DR_DIR/replies/organizer.inner"; dr_run
assert_eq "a bad organizer reply is fatal and publishes nothing" "1 no" "$DR_EXIT $(dr_branch "$DR_DATE")"
printf '%s' '{"entries":[{"stage":3,"stage":4,"category":"test-coverage","status":"ok"}]}' > "$DR_DIR/replies/organizer.inner"; dr_run
assert_eq "organizer duplicate keys are fatal" "1" "$DR_EXIT"
printf '%s' '{"nothing":[]}' > "$DR_DIR/replies/organizer.inner"; dr_run
assert_eq "an organizer reply without an entries list is fatal" "1" "$DR_EXIT"

dr_new; dr_tx a "2026-11-30T10:00:00Z" "first" "ok"
printf '%s' '{"entries":[{"stage":3,"category":"test-coverage","status":"ok"},{"stage":1e400,"category":"tooling","status":"ok"},{"stage":3,"category":{"x":1e400},"status":"ok"},{"stage":3,"category":"test-coverage","status":[1e400]},{"stage":3,"category":"test-coverage","status":"ok","x":1e400},"text"],"note":1e400}' > "$DR_DIR/replies/organizer.inner"
dr_run
assert_eq "hostile organizer values (1e400 in many places) still publish, drops counted" "0 yes 6" "$DR_EXIT $(dr_branch "$DR_DATE") $(dr_stat dropped_entries)"
for order in 'ok conflict' 'conflict ok'; do
  set -- $order
  dr_new; dr_tx a "2026-11-30T10:00:00Z" "first" "ok"
  printf '{"entries":[{"stage":3,"category":"test-coverage","status":"%s"},{"stage":3,"category":"test-coverage","status":"%s"}]}' "$1" "$2" > "$DR_DIR/replies/organizer.inner"
  dr_run; assert_eq "contradictory organizer entries ($order) give CONFLICT" "- stage 3 | test-coverage | friction 1, revert 0 | as of 2026-11-30 | CONFLICT" "$(dr_file learnings.md | grep '^- stage')"
done
dr_new; for unit in a b c; do dr_tx "$unit" "2026-11-30T10:00:00Z" "unit $unit" "ok"; done
dr_run --max-calls 2
assert_eq "a budget of 2 means one analyzer plus the organizer, 2 skipped" "2 2" "$(dr_calls) $(dr_stat skipped_budget)"
dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"; printf '%s' '{"findings":[]}' > "$DR_DIR/replies/analyzer.inner"; dr_run
assert_eq "zero findings: exit 0, no branch, no organizer call, a report" "0 no 1 yes" "$DR_EXIT $(dr_branch "$DR_DATE") $(dr_calls) $([ -s "$DR_HOME/wk/dreams/$DR_DATE.md" ] && echo yes || echo no)"

# --- two nights, the organizer sees the previous table, reruns, locks, backfill, parent ---
dr_new; dr_tx n1 "2026-11-30T10:00:00Z" "night one" "ok"; dr_run
dr_tx n2 "2026-12-01T10:00:00Z" "night two" "ok"; DR_DATE="2026-12-01"; dr_run
assert_eq "night two adds up to night one" "- stage 3 | test-coverage | friction 2, revert 0 | as of 2026-12-01" "$(dr_file learnings.md | grep '^- stage' | head -1)"
ORG_IN="$(grep -l '^ROLE: organizer' "$DR_DIR"/stdin.* | tail -1)"
dr_has "the organizer stdin holds the previous learnings line" "$(cat "$ORG_IN")" "friction 1, revert 0"
assert_eq "and no source id" "0" "$(grep -cE '[0-9a-f]{12}' "$ORG_IN")"
CALLS_BEFORE="$(dr_calls)"; dr_run
assert_eq "rerunning an existing date exits 0 with no call" "0 $CALLS_BEFORE" "$DR_EXIT $(dr_calls)"
DR_DATE="2026-11-29"; dr_run; assert_eq "a backfill exits 2 with no call" "2 $CALLS_BEFORE" "$DR_EXIT $(dr_calls)"
DR_DATE="2026-12-01"; rm "$DR_HOME/wk/dreams/$DR_DATE.md"; DR_AUDIT_ROOTS=""
SNAP_BEFORE="$(dr_snapshot)"; PYC_BEFORE="$([ -d "$REPO_ROOT/lib/helpers/__pycache__" ] && echo yes || echo no)"
dr_run --dry-run
assert_eq "a dry run on an existing date leaves everything byte-identical (precheck was not called)" "$SNAP_BEFORE" "$(dr_snapshot)"
assert_eq "and leaves no __pycache__ behind" "$PYC_BEFORE" "$([ -d "$REPO_ROOT/lib/helpers/__pycache__" ] && echo yes || echo no)"
rm -f "$DR_DIR/audit.marker"; DR_AUDIT_ROOTS="$DR_HOME/projects"; dr_run
assert_eq "an existing date reads no transcript (audit hook)" "0 no" "$DR_EXIT $(dr_marker)"
DR_DATE="2026-11-29"; dr_run; assert_eq "a backfill reads no transcript" "2 no" "$DR_EXIT $(dr_marker)"
dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"; DR_AUDIT_ROOTS="$DR_HOME/projects"; dr_run
assert_eq "a normal run does read the projects dir (the hook is live)" "yes" "$(dr_marker)"
dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
git -C "$DR_REPO" update-ref -d refs/remotes/origin/main; git -C "$DR_REPO" checkout -q -b work && git -C "$DR_REPO" branch -D main > /dev/null
DR_AUDIT_ROOTS="$DR_HOME/projects"; dr_run
assert_eq "no origin and no main exits 1 with no call and no transcript read" "1 0 no" "$DR_EXIT $(dr_calls) $(dr_marker)"
dr_has "and tells to rerun that date" "$DR_OUT" "rerun with --date"

dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"
mkdir -p "$DR_HOME/wk/dreams"
python3 -c 'import fcntl,sys,time; f=open(sys.argv[1],"a"); fcntl.flock(f,fcntl.LOCK_EX); print("held",flush=True); time.sleep(300)' "$DR_HOME/wk/dreams/dream.lock" > "$DR_DIR/lock.out" &
LOCK_PID=$!
for _ in $(seq 1 120); do grep -q held "$DR_DIR/lock.out" && break; sleep 0.25; done
DR_AUDIT_ROOTS="$DR_HOME/projects"; dr_run
assert_eq "a held lock exits 0 with no call and no transcript read" "0 0 no" "$DR_EXIT $(dr_calls) $(dr_marker)"
dr_run --dry-run; dr_has "a dry run takes no lock and still selects" "$DR_OUT" "units: transcripts=1"
kill "$LOCK_PID" 2>/dev/null; wait "$LOCK_PID" 2>/dev/null

dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"; git -C "$DR_REPO" branch dream
dr_run; assert_eq "a ref collision fails the run and leaves no branch" "1 no" "$DR_EXIT $(dr_branch "$DR_DATE")"
git -C "$DR_REPO" branch -D dream > /dev/null; dr_run
assert_eq "after it is gone the rerun of that date tallies the unit again" "0 yes" "$DR_EXIT $(dr_branch "$DR_DATE")"

# --- SIGTERM kills the child and publishes nothing ---
dr_new; dr_tx t1 "2026-11-30T10:00:00Z" "hello" "world"; touch "$DR_DIR/sleep"; dr_envargs
( cd "$DR_DIR" && exec env -i "${DR_ENV[@]}" python3 "$DREAM_PY" --repo "$DR_REPO" --date "$DR_DATE" > "$DR_DIR/term.out" 2>&1 ) &
TERM_PID=$!
for _ in $(seq 1 120); do [ -s "$DR_DIR/stub.pid" ] && break; sleep 0.25; done
kill -TERM "$TERM_PID" 2>/dev/null; wait "$TERM_PID" 2>/dev/null; TERM_EXIT=$?
for _ in $(seq 1 120); do kill -0 "$(cat "$DR_DIR/stub.pid")" 2>/dev/null || break; sleep 0.25; done
assert_eq "SIGTERM ends the run, kills the stub and publishes nothing" "started yes no no" "$([ -s "$DR_DIR/stub.pid" ] && echo started) $([ "$TERM_EXIT" -ne 0 ] && echo yes || echo no) $(kill -0 "$(cat "$DR_DIR/stub.pid")" 2>/dev/null && echo yes || echo no) $(dr_branch "$DR_DATE")"

# --- privacy: hostile analyzer and organizer replies, the branch IS created ---
dr_new; dr_tx a "2026-11-30T10:00:00Z" "unit a" "ok"; dr_tx b "2026-11-30T11:00:00Z" "unit b" "ok"
printf '%s' '{"findings":[{"stage":3,"category":"test-coverage","signal":"friction"},{"stage":3,"category":"/Users/secret/AcmeClientRepo","signal":"revert"},{"stage":3,"category":"made-up","signal":"friction"}],"note":"AcmeClientRepo"}' > "$DR_DIR/replies/analyzer.inner"
printf '%s' '{"entries":[{"stage":3,"category":"AcmeClientRepo","status":"ok"},{"stage":3,"category":"test-coverage\nINJECTED","status":"conflict"},{"stage":3,"category":"test-coverage","status":"ok","keys":["/Users/secret"]}],"keys":["x"]}' > "$DR_DIR/replies/organizer.inner"
dr_run
assert_eq "hostile replies still publish a branch" "0 yes" "$DR_EXIT $(dr_branch "$DR_DATE")"
ALL_COMMITTED="$(dr_file learnings.md; dr_file proposals.md; dr_file "report-$DR_DATE.md"; git -C "$DR_REPO" log -1 --format='%B %an' "dream/$DR_DATE"; echo "dream/$DR_DATE")"
for planted in AcmeClientRepo /Users/secret INJECTED made-up keys; do dr_lacks "no planted string in committed content: $planted" "$ALL_COMMITTED" "$planted"; done
