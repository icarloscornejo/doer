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
    -u ANTIGRAVITY_AGENT -u ANTIGRAVITY_CONVERSATION_ID \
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

# --- Codex (DOER-32) ---
CX_JSON="$REPO_ROOT/lib/engines/codex.json"
CX_MANIFEST="$REPO_ROOT/.codex-plugin/plugin.json"
CX_HOME="$EG_ROOT/codex-home"
CX_BIN="$EG_ROOT/codex-bin"
mkdir -p "$CX_HOME" "$CX_BIN" "$EG_ROOT/no-codex"
ln -s "$REPO_ROOT/tests/lib/fake-codex.sh" "$CX_BIN/codex"
EG_PYTHON="$(python3 -c 'import sys; print(sys.executable)')"

assert_eq "codex engine: a planning model and a different executing model" "yes" \
  "$(jq -r 'if .models.plan and .models.execute and .models.plan != .models.execute then "yes" else "no" end' "$CX_JSON")"
EG_OUT="$(eval "$(eg CODEX_THREAD_ID=t1 HOME=/h -- "$EG_PY" env)"; printf '%s|%s|%s|[%s]' "$ENGINE_NAME" "$ENGINE_SESSION_ID" "$ENGINE_CONFIG_DIR" "$ENGINE_PLAN_MODEL")"
assert_eq "codex engine: detected from its thread id, and no plan author is checked" "codex|t1|/h/.codex|[]" "$EG_OUT"
assert_eq "codex manifest: wk, and every path it names exists" "wk yes yes" \
  "$(jq -r .name "$CX_MANIFEST") $([ -d "$REPO_ROOT/$(jq -r .skills "$CX_MANIFEST")" ] && echo yes) $([ -f "$REPO_ROOT/$(jq -r .hooks "$CX_MANIFEST")" ] && echo yes)"

EG_OUT="$(eg -- "$REPO_ROOT/lib/helpers/engine-check" codex)"
assert_eq "engine-check codex: passes, with ask, plan and usage on the fallback" "0 ask plan usage " \
  "$? $(printf '%s\n' "$EG_OUT" | sed -n 's/^\([a-z]*\): meets with the fallback.*/\1/p' | tr '\n' ' ')"
for cap in ask plan usage; do
  assert_eq "README lists the Codex fallback of $cap" "yes" "$(grep -q "^- \`$cap\`" "$REPO_ROOT/README.md" && echo yes)"
done
for command in 'codex plugin marketplace add' 'codex plugin add wk@wk' 'codex plugin marketplace upgrade wk'; do
  assert_eq "README has: $command" "yes" "$(grep -qF "$command" "$REPO_ROOT/README.md" && echo yes)"
done
cp "$CX_JSON" "$EG_DEMO/lib/engines/codex.json"
jq 'del(.hooks.PreToolUse[].hooks[] | select(.command | endswith("/replay-revert-conflict-guard.sh")))' \
  "$REPO_ROOT/hooks/hooks.json" > "$EG_DEMO/hooks/hooks.json"
EG_OUT="$(eg -- "$EG_DEMO/lib/helpers/engine-check" codex)"
assert_eq "engine-check codex: an unwired guard is missing" "yes" \
  "$(printf '%s\n' "$EG_OUT" | grep -q '^guards: missing .*replay-revert' && echo yes)"
rm "$EG_DEMO/lib/engines/codex.json"
cp "$REPO_ROOT/hooks/hooks.json" "$EG_DEMO/hooks/hooks.json"

CX_HOW="$(jq -r .capabilities.guards.how "$CX_JSON")"
assert_eq "codex guards text: retakes the ticket and checks, and session.sh start only for protologs and replay" \
  "yes yes protologs replay " \
  "$(printf '%s' "$CX_HOW" | grep -qF 'workspace-guard.sh acquire' && echo yes) $(printf '%s' "$CX_HOW" | grep -qF 'git commit --no-verify --dry-run' && echo yes) $(printf '%s' "$CX_HOW" | grep -oE 'session\.sh start [a-z<]+' | awk '{print $3}' | sort -u | tr '\n' ' ')"

# cx_guide <env...>: guide in a Codex session with the fake codex; prints "<exit> <login line or ok>".
cx_guide() {
  local out code
  out="$(eg CODEX_THREAD_ID=t1 CODEX_HOME="$CX_HOME" PATH="$CX_BIN:$PATH" "$@" -- "$EG_PY" guide)"
  code=$?
  case "$out" in
    *masked*|*sk-fake*|*sk-value*) echo "leaked a key" ;;
    *) echo "$code $(printf '%s\n' "$out" | grep -q '^login: STOP' && echo stop || echo ok)" ;;
  esac
}
assert_eq "login: ChatGPT passes" "0 ok" "$(cx_guide FAKE_CODEX_LOGIN=chatgpt)"
assert_eq "login: an API key stops" "1 stop" "$(cx_guide FAKE_CODEX_LOGIN=apikey)"
assert_eq "login: no login stops" "1 stop" "$(cx_guide FAKE_CODEX_LOGIN=none)"
assert_eq "login: CODEX_API_KEY stops even next to a ChatGPT login" "1 stop" "$(cx_guide CODEX_API_KEY=sk-value)"
assert_eq "login: without codex in PATH it stops" "1 stop" "$(cx_guide PATH="$EG_ROOT/no-codex" "$EG_PYTHON")"
printf 'model_provider = "paid"\n' > "$CX_HOME/config.toml"
assert_eq "login: another model provider stops" "1 stop" "$(cx_guide)"
printf 'developer_instructions = """\n[note] a line of text\n"""\nmodel_provider = "paid"\n' > "$CX_HOME/config.toml"
assert_eq "login: a line that only starts with a bracket is not a table" "1 stop" "$(cx_guide)"
printf 'model_provider = "openai"\n[profiles.other]\nmodel_provider = "paid"\n' > "$CX_HOME/config.toml"
assert_eq "login: the openai provider and an unused profile pass" "0 ok" "$(cx_guide)"
rm "$CX_HOME/config.toml"

mkdir -p "$EG_ROOT/plan/.doer/tickets/CX-1"
echo '{}' > "$EG_ROOT/plan/.doer/tickets/CX-1/metadata.json"
(cd "$EG_ROOT/plan" && git init -q . && eg CODEX_THREAD_ID=t1 -- "$REPO_ROOT/lib/helpers/stage-checks.sh" plan-model CX-1 >/dev/null)
assert_eq "plan gate: in Codex nobody's transcript is asked for" "0" "$?"

# --- Gemini (DOER-33). ---
assert_eq "engine file: gemini.json plans and executes with two different models" "gemini agy yes" \
  "$(jq -r '"\(.name) \(.command) \(if .models.plan != .models.execute and (.models.plan | length) > 0 then "yes" else "no" end)"' "$REPO_ROOT/lib/engines/gemini.json" 2>/dev/null)"
assert_eq "manifest: agy finds a plugin named wk" "wk" \
  "$(jq -r .name "$REPO_ROOT/.antigravity-plugin/plugin.json" 2>/dev/null)"
assert_eq "detection: an agy session is gemini" "gemini" "$(eg ANTIGRAVITY_AGENT=1 -- "$EG_PY" name)"
EG_OUT="$(eg ANTIGRAVITY_AGENT=1 ANTIGRAVITY_CONVERSATION_ID=c1 -- "$EG_PY" env)"
assert_eq "env: agy has no plan author check, plans in a file and lives in .gemini" "gemini|c1||file|.gemini" \
  "$(eval "$EG_OUT"; printf '%s|%s|%s|%s|%s' "$ENGINE_NAME" "$ENGINE_SESSION_ID" "$ENGINE_PLAN_MODEL" "$ENGINE_PLAN_MODE" "${ENGINE_CONFIG_DIR##*/}")"
assert_eq "env: Claude Code keeps its plan mode" "" \
  "$(eval "$(eg CLAUDE_CODE_SESSION_ID=s -- "$EG_PY" env)"; printf '%s' "${ENGINE_PLAN_MODE-unset}")"
EG_OUT="$(eg ANTIGRAVITY_AGENT=1 -- "$EG_PY" guide)"
assert_eq "guide gemini: exit 0, models are printed, plan and usage are fallbacks" "0 yes yes yes" \
  "$? $(printf '%s\n' "$EG_OUT" | grep -q '^model "plan" = gemini-' && echo yes) $(printf '%s\n' "$EG_OUT" | grep -q '^plan: FALLBACK' && echo yes) $(printf '%s\n' "$EG_OUT" | grep -q '^usage: FALLBACK' && echo yes)"

EG_OUT="$(eg -- "$REPO_ROOT/lib/helpers/engine-check" gemini)"
assert_eq "engine-check gemini: exit 0, only plan and usage use the fallback" "0 plan usage " \
  "$? $(printf '%s\n' "$EG_OUT" | awk -F: '/meets with the fallback/ {printf "%s ", $1}')"
EG_README="$(awk '/^## Gemini/{g=1;next} g&&/^## /{exit} g' "$REPO_ROOT/README.md")"
assert_eq "README: the Gemini section has the install command and names each fallback" "yes yes yes" \
  "$(printf '%s' "$EG_README" | grep -qF 'agy plugin install https://github.com/icarloscornejo/doer.git' && echo yes) $(printf '%s' "$EG_README" | grep -qF '`plan`' && echo yes) $(printf '%s' "$EG_README" | grep -qF '`usage`' && echo yes)"
mkdir -p "$EG_ROOT/gem"
cp -R "$REPO_ROOT/skills" "$REPO_ROOT/lib" "$REPO_ROOT/hooks" "$EG_ROOT/gem/"
jq '(.. | objects | select(has("hooks") and has("matcher")) | .hooks) |= map(select(.command | contains("replay-revert") | not))' \
  "$REPO_ROOT/hooks.json" > "$EG_ROOT/gem/hooks.json" 2>/dev/null
EG_OUT="$(eg -- "$EG_ROOT/gem/lib/helpers/engine-check" gemini)"
assert_eq "engine-check gemini: a guard left out of hooks.json is missing" "yes" \
  "$(printf '%s\n' "$EG_OUT" | grep -q '^guards: missing .*replay-revert' && echo yes)"

# agy itself, against a home of its own. Skipped, and never counted as passed, without agy.
if command -v agy >/dev/null 2>&1; then
  EG_PLUGIN="$EG_ROOT/plugin"; EG_HOME="$EG_ROOT/home"
  mkdir -p "$EG_PLUGIN" "$EG_HOME"
  (cd "$REPO_ROOT" && git ls-files -z --cached --others --exclude-standard | xargs -0 tar -cf - 2>/dev/null) | tar -xf - -C "$EG_PLUGIN"
  HOME="$EG_HOME" agy plugin validate "$EG_PLUGIN" >/dev/null 2>&1
  assert_eq "agy plugin validate passes on the repo" "0" "$?"
  HOME="$EG_HOME" agy plugin install "$EG_PLUGIN" >/dev/null 2>&1 && HOME="$EG_HOME" agy plugin install "$EG_PLUGIN" >/dev/null 2>&1
  eg_install_rc=$?
  EG_INSTALLED="$EG_HOME/.gemini/config/plugins/wk"
  assert_eq "agy install and reinstall put the skills and hooks in place and touch no Claude folder" "0 7 yes no" \
    "$eg_install_rc $(ls -d "$EG_INSTALLED"/skills/*/ 2>/dev/null | wc -l | tr -d ' ') $([ -f "$EG_INSTALLED/hooks.json" ] && echo yes) $([ -e "$EG_HOME/.claude" ] && echo yes || echo no)"
else
  echo "SKIP  agy is not installed: validate and install were not checked"
fi

mkdir -p "$EG_ROOT/plan"
(
  cd "$EG_ROOT/plan" && git init -q . && mkdir -p .doer/tickets/GM-1 .doer/tickets/GM-2
  printf '{"ticket_id":"GM-1"}\n' > .doer/tickets/GM-1/metadata.json
  printf '{"ticket_id":"GM-2"}\n' > .doer/tickets/GM-2/bugfix.json
)
gm() { (cd "$EG_ROOT/plan" && eg WK_PREFERENCES_FILE="$EG_ROOT/plan/prefs.json" "$@"); }
assert_eq "options in agy without run rules: a plan file, any author" "file any" \
  "$(gm ANTIGRAVITY_AGENT=1 -- "$REPO_ROOT/lib/helpers/stage-checks.sh" options GM-1 | jq -r '"\(.plan_mode) \(.plan_model)"')"
assert_eq "options in Claude Code without run rules: unchanged" "native opus" \
  "$(gm CLAUDECODE=1 -- "$REPO_ROOT/lib/helpers/stage-checks.sh" options GM-1 | jq -r '"\(.plan_mode) \(.plan_model)"')"
for gm_id in GM-1 GM-2; do
  printf -- '- plan_mode: native\n' > "$EG_ROOT/plan/.doer/tickets/$gm_id/run-rules.md"
  EG_OUT="$(gm ANTIGRAVITY_AGENT=1 -- "$REPO_ROOT/lib/helpers/stage-checks.sh" plan-model "$gm_id")"
  gm_none=$?
  echo draft > "$EG_ROOT/plan/.doer/tickets/$gm_id/plan-draft.md"
  gm ANTIGRAVITY_AGENT=1 -- "$REPO_ROOT/lib/helpers/stage-checks.sh" plan-model "$gm_id" >/dev/null
  gm_draft=$?
  echo plan > "$EG_ROOT/plan/.doer/tickets/$gm_id/plan.md"
  gm ANTIGRAVITY_AGENT=1 -- "$REPO_ROOT/lib/helpers/stage-checks.sh" plan-model "$gm_id" >/dev/null
  gm_plan=$?
  assert_eq "native plan mode in agy ($gm_id): no plan and a draft exit 1 with the file path, an approved plan 0" "1 yes 1 0" \
    "$gm_none $(printf '%s' "$EG_OUT" | grep -q 'plan-draft.md' && echo yes) $gm_draft $gm_plan"
done

# ps that cannot run (a sandbox) says nothing about a pid: kill -0 decides.
mkdir -p "$EG_ROOT/nops" "$EG_ROOT/nopsbin"
printf '#!/bin/sh\nexit 126\n' > "$EG_ROOT/nopsbin/ps"; chmod +x "$EG_ROOT/nopsbin/ps"
sleep 300 & EG_LIVE=$!
sh -c : & EG_DEAD=$!; wait "$EG_DEAD"
(
  cd "$EG_ROOT/nops" && git init -q . && mkdir -p .doer/tickets/EG-2 .doer/tickets/EG-3
  for pair in "EG-2 $EG_LIVE" "EG-3 $EG_DEAD"; do
    set -- $pair
    printf '{"pid": %d, "host": "%s", "touched_at": %d}\n' "$2" "$(hostname)" "$(date +%s)" > ".doer/tickets/$1/lock.json"
    PATH="$EG_ROOT/nopsbin:$PATH" "$REPO_ROOT/lib/helpers/workspace-guard.sh" acquire "$1" doer >/dev/null 2>&1
    echo "$?" > "$1.rc"
  done
  for pid in "$EG_LIVE" "$EG_DEAD"; do
    printf '{"pid": %d, "host": "%s"}\n' "$pid" "$(hostname)" > ".doer/wk-session-$pid.json"
  done
  PATH="$EG_ROOT/nopsbin:$PATH" "$REPO_ROOT/lib/helpers/session.sh" start doer >/dev/null 2>&1
  [ -f ".doer/wk-session-$EG_LIVE.json" ] && echo live > markers
  [ -f ".doer/wk-session-$EG_DEAD.json" ] || echo gone >> markers
)
kill "$EG_LIVE" 2>/dev/null
assert_eq "lock without ps: a live pid keeps its lock, a dead one is taken over" "1 0" \
  "$(cat "$EG_ROOT/nops/EG-2.rc") $(cat "$EG_ROOT/nops/EG-3.rc")"
assert_eq "marker without ps: a live pid keeps its marker, a dead one loses it" "live gone " \
  "$(tr '\n' ' ' < "$EG_ROOT/nops/markers")"
