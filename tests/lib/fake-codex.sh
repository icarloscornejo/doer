#!/usr/bin/env bash
# Fake codex for the tests of DOER-32. Behaviour copied from Codex 0.179.0.
#
#   login status               what FAKE_CODEX_LOGIN says: chatgpt (default), apikey, none
#   tool <plugin root> <cmd>   one turn of a new session in the current folder: takes ticket T-1,
#                              runs the PreToolUse hooks of the Codex manifest, then the command
#                              unless one denies. FAKE_CODEX_UNTRUSTED=1 skips the hooks,
#                              FAKE_CODEX_NO_SESSION=1 does not take the ticket.

case "${1:-}" in
  login)
    case "${FAKE_CODEX_LOGIN:-chatgpt}" in
      chatgpt) echo "Logged in using ChatGPT" >&2 ;;
      apikey) echo "API key configured - sk-fake***masked" >&2 ;;
      *) echo "Not logged in" >&2; exit 1 ;;
    esac
    ;;
  tool)
    root="$2" command="$3"
    unset CLAUDECODE CLAUDE_CODE_SESSION_ID CLAUDE_PLUGIN_ROOT WK_ENGINE
    export CODEX_THREAD_ID=fake-thread
    if [ -z "${FAKE_CODEX_NO_SESSION:-}" ]; then
      "$root/lib/helpers/workspace-guard.sh" acquire T-1 doer >/dev/null || exit 3
    fi
    if [ -z "${FAKE_CODEX_UNTRUSTED:-}" ]; then
      wiring="$root/$(jq -r '.hooks' "$root/.codex-plugin/plugin.json")"
      payload="$(jq -n --arg command "$command" --arg cwd "$PWD" \
        '{hook_event_name: "PreToolUse", tool_name: "Bash", cwd: $cwd, tool_input: {command: $command}}')"
      while IFS= read -r hook; do
        # Run the script as a direct child: a guard finds the session by its parent process.
        answer="$(mktemp)"
        printf '%s' "$payload" | env -u CODEX_THREAD_ID CLAUDE_PLUGIN_ROOT="$root" PLUGIN_ROOT="$root" \
          "${hook//'${CLAUDE_PLUGIN_ROOT}'/$root}" > "$answer"
        denied="$(jq -r 'select(.hookSpecificOutput.permissionDecision == "deny") | .hookSpecificOutput.permissionDecisionReason' "$answer")"
        rm -f "$answer"
        [ -z "$denied" ] || { echo "DENIED: $denied"; exit 1; }
      done < <(jq -r '.hooks.PreToolUse[] | select(.matcher as $m | "Bash" | test($m)) | .hooks[].command' "$wiring")
    fi
    GIT_EDITOR=true bash -c "$command"
    ;;
  *) exit 2 ;;
esac
