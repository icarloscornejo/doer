# shellcheck shell=bash
# Engine contract (DOER-31): engine.py, engine-check and the callers that read the engine file.
# Sourced by tests/helpers.sh (needs pass, fail, assert_eq, REPO_ROOT, TMPDIR_TEST).

EG_ROOT="$TMPDIR_TEST/engine"
EG_PY="$REPO_ROOT/lib/helpers/engine.py"
EG_DEMO="$EG_ROOT/demo"
mkdir -p "$EG_DEMO"
cp -R "$REPO_ROOT/skills" "$REPO_ROOT/lib" "$REPO_ROOT/hooks" "$EG_DEMO/"
# The made-up engine lacks two capabilities: ask (has a fallback) and files (has none).
jq '.name = "demo" | .command = "demo" | .detect = ["DEMO_SESSION"] | .session_env = "DEMO_SESSION"
    | .process = "demoproc" | del(.capabilities.ask) | del(.capabilities.files)' \
  "$REPO_ROOT/lib/engines/claude.json" > "$EG_DEMO/lib/engines/demo.json"

# eg <env assignments...> -- <engine.py> <args...>: a run with only the named engine variables.
eg() {
  local vars=()
  while [ "$1" != "--" ]; do vars+=("$1"); shift; done
  shift
  env -u WK_ENGINE -u CLAUDECODE -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CONFIG_DIR -u DEMO_SESSION \
    ${vars[@]+"${vars[@]}"} "$@" 2>&1
}

EG_IDS="subagent ask plan models guards files usage"
assert_eq "engine file: claude.json names itself, its models and all seven capabilities" \
  "claude claude opus sonnet $(printf '%s\n' $EG_IDS | sort | tr '\n' ' ')" \
  "$(jq -r '"\(.name) \(.command) \(.models.plan) \(.models.execute) \(.capabilities | keys | join(" ")) "' "$REPO_ROOT/lib/engines/claude.json")"
jq '.name = "typo" | .capabilities.subagnet = {how: "x"}' "$EG_DEMO/lib/engines/demo.json" > "$EG_DEMO/lib/engines/typo.json"
EG_OUT="$(eg -- "$EG_DEMO/lib/helpers/engine.py" check typo)"
assert_eq "engine file: an unknown capability key is refused" "2 yes" \
  "$? $(printf '%s' "$EG_OUT" | grep -q subagnet && echo yes)"
rm "$EG_DEMO/lib/engines/typo.json"

assert_eq "detection: a Claude Code session and an empty environment both give claude" "claude claude" \
  "$(eg CLAUDE_CODE_SESSION_ID=s -- "$EG_PY" name) $(eg -- "$EG_PY" name)"
assert_eq "detection: the made-up engine is detected from its own variable" "demo" \
  "$(eg DEMO_SESSION=d -- "$EG_DEMO/lib/helpers/engine.py" name)"
assert_eq "detection: WK_ENGINE wins over the session" "claude" \
  "$(eg DEMO_SESSION=d WK_ENGINE=claude -- "$EG_DEMO/lib/helpers/engine.py" name)"
eg WK_ENGINE=nope -- "$EG_PY" name >/dev/null
assert_eq "detection: an unknown forced engine exits 2" "2" "$?"
EG_OUT="$(eg DEMO_SESSION=d CLAUDECODE=1 -- "$EG_DEMO/lib/helpers/engine.py" name)"
assert_eq "detection: two engines that match exit 2 and name WK_ENGINE" "2 yes" \
  "$? $(printf '%s' "$EG_OUT" | grep -q WK_ENGINE && echo yes)"

EG_ENV="$(eg HOME='/h o/it'\''s' CLAUDE_CODE_SESSION_ID=s1 -- "$EG_PY" env)"
assert_eq "env: a Claude Code session without a config variable gives today's values, quoted" \
  "claude|s1|/h o/it's/.claude|opus" \
  "$(eval "$EG_ENV"; printf '%s|%s|%s|%s' "$ENGINE_NAME" "$ENGINE_SESSION_ID" "$ENGINE_CONFIG_DIR" "$ENGINE_PLAN_MODEL")"
assert_eq "env: the config variable of the engine wins" "/cfg" \
  "$(eval "$(eg CLAUDE_CONFIG_DIR=/cfg -- "$EG_PY" env)"; printf '%s' "$ENGINE_CONFIG_DIR")"

assert_eq "contract: every capability row has an id, a need and a fallback or None" "7" \
  "$(awk -F'|' '/^\| *`[a-z]+` *\|/ { if ($3 ~ /[A-Za-z]/ && $4 ~ /[A-Za-z]/) n++ } END { print n+0 }' "$REPO_ROOT/lib/engine-contract.md")"

EG_OUT="$(eg DEMO_SESSION=d -- "$EG_DEMO/lib/helpers/engine.py" guide)"
assert_eq "guide: a lack with a fallback prints it, a lack without one exits 1" "1 yes yes" \
  "$? $(printf '%s\n' "$EG_OUT" | grep -q '^ask: FALLBACK .*numbered question' && echo yes) $(printf '%s\n' "$EG_OUT" | grep -q '^files: MISSING' && echo yes)"
EG_OUT="$(eg -- "$EG_PY" guide)"
assert_eq "guide claude: exit 0, the default is said, and the model and tool values are printed" "0 yes yes yes yes" \
  "$? $(printf '%s\n' "$EG_OUT" | grep -qF 'engine: claude (default, none detected)' && echo yes) $(printf '%s\n' "$EG_OUT" | grep -qF 'model "plan" = opus' && echo yes) $(printf '%s\n' "$EG_OUT" | grep -qF 'model "light" = haiku' && echo yes) $(printf '%s\n' "$EG_OUT" | grep -q '^ask: .*AskUserQuestion' && echo yes)"

EG_OUT="$(eg -- "$REPO_ROOT/lib/helpers/engine-check" claude)"
assert_eq "engine-check claude: seven meets, exit 0" "0 7" \
  "$? $(printf '%s\n' "$EG_OUT" | grep -c ': meets$')"
EG_OUT="$(eg -- "$EG_DEMO/lib/helpers/engine-check" demo)"
assert_eq "engine-check demo: ask meets with the fallback, files is missing, exit 1" "1 yes yes" \
  "$? $(printf '%s\n' "$EG_OUT" | grep -q '^ask: meets with the fallback' && echo yes) $(printf '%s\n' "$EG_OUT" | grep -q '^files: missing' && echo yes)"
jq '.transcripts = "other"' "$EG_DEMO/lib/engines/demo.json" > "$EG_DEMO/lib/engines/other.json"
jq '.name = "other"' "$EG_DEMO/lib/engines/other.json" > "$EG_DEMO/tmp.json" && mv "$EG_DEMO/tmp.json" "$EG_DEMO/lib/engines/other.json"
EG_OUT="$(eg -- "$EG_DEMO/lib/helpers/engine-check" other)"
assert_eq "engine-check: a transcript format Doer cannot read makes usage and plan missing" "yes yes" \
  "$(printf '%s\n' "$EG_OUT" | grep -q '^usage: missing' && echo yes) $(printf '%s\n' "$EG_OUT" | grep -q '^plan: missing' && echo yes)"
rm "$EG_DEMO/lib/engines/other.json"
chmod -x "$EG_DEMO/hooks/git-commit-no-verify-guard.sh"
EG_OUT="$(eg -- "$EG_DEMO/lib/helpers/engine-check" demo)"
assert_eq "engine-check: a declared capability with a false fact is missing, not a fallback" "yes" \
  "$(printf '%s\n' "$EG_OUT" | grep -q '^guards: missing .*git-commit-no-verify-guard' && echo yes)"
chmod +x "$EG_DEMO/hooks/git-commit-no-verify-guard.sh"
eg -- "$REPO_ROOT/lib/helpers/engine-check" nope >/dev/null
assert_eq "engine-check: an unknown engine exits 2" "2" "$?"

# A live process of any engine counts: one engine must not remove the marker or take the lock of another.
mkdir -p "$EG_ROOT/live" "$EG_ROOT/bin"
printf '#!/bin/sh\necho demoproc\n' > "$EG_ROOT/bin/ps"; chmod +x "$EG_ROOT/bin/ps"
(
  cd "$EG_ROOT/live" && git init -q . && mkdir -p .doer/tickets/EG-1
  printf '{"pid": 4242, "host": "%s", "touched_at": %d}\n' "$(hostname)" "$(date +%s)" > .doer/tickets/EG-1/lock.json
  cp .doer/tickets/EG-1/lock.json .doer/wk-session-4242.json
  PATH="$EG_ROOT/bin:$PATH" "$EG_DEMO/lib/helpers/session.sh" start doer >/dev/null 2>&1
  PATH="$EG_ROOT/bin:$PATH" "$EG_DEMO/lib/helpers/workspace-guard.sh" acquire EG-1 doer > lock.out 2>&1
  echo "$?" > lock.rc
  [ -f .doer/wk-session-4242.json ] && echo yes > marker.kept
  # The recorded process is gone: ps exits 1 and the lock is taken over.
  printf '#!/bin/sh\nexit 1\n' > "$EG_ROOT/bin/ps"
  PATH="$EG_ROOT/bin:$PATH" "$EG_DEMO/lib/helpers/workspace-guard.sh" acquire EG-1 doer > dead.out 2>&1
  echo "$? $(jq -r '.pid == 4242' .doer/tickets/EG-1/lock.json)" > dead.rc
)
assert_eq "session and lock: a live process of another engine is live" "yes 1 yes" \
  "$(cat "$EG_ROOT/live/marker.kept" 2>/dev/null) $(cat "$EG_ROOT/live/lock.rc") $(grep -q '^LOCKED' "$EG_ROOT/live/lock.out" && echo yes)"
assert_eq "lock: a lock of a dead process is taken over" "0 false" "$(cat "$EG_ROOT/live/dead.rc")"

assert_eq "cost: with an unknown engine, epoch-def is unchanged and sample keeps its shape" "same true" \
  "$([ "$(eg -- "$REPO_ROOT/lib/helpers/cost.sh" epoch-def)" = "$(eg WK_ENGINE=nope -- "$REPO_ROOT/lib/helpers/cost.sh" epoch-def)" ] && echo same) $(eg WK_ENGINE=nope -- "$REPO_ROOT/lib/helpers/cost.sh" sample | jq -r '.id == "" and .usd == null')"
(cd "$EG_ROOT/live" && echo '{}' > .doer/tickets/EG-1/metadata.json)
EG_OUT="$(cd "$EG_ROOT/live" && eg WK_ENGINE=nope -- "$REPO_ROOT/lib/helpers/cost.sh" record EG-1)"
assert_eq "cost: record with an unknown engine is an unknown record with the reason, exit 0" "0 unknown yes" \
  "$? $(printf '%s' "$EG_OUT" | jq -r '.status') $(printf '%s' "$EG_OUT" | jq -r '.reason' | grep -q nope && echo yes)"
