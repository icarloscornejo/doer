#!/usr/bin/env bash
# Runs one Doer guard for agy: agy's PreToolUse payload in, agy's decision out.
# Usage: agy-hook.sh ./hooks/<guard>   (agy starts it in the plugin folder)
# agy lets a call through when a hook breaks, so a failure denies, but only in a repo
# with a Doer session of this process: any other session is never touched.
set -u

guard="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
input="$(cat)"

allow() { printf '{}\n'; exit 0; }
# Fixed text, so it works without jq.
deny_broken() { printf '{"decision":"deny","reason":"wk: a guard could not check this command, so it is refused. Check that jq runs and that the working folder exists."}\n'; exit 0; }

broken=""
call_dir=""
command=""
if cwd="$(printf '%s' "$input" | jq -r '.cwd // ""' 2>/dev/null)"; then
  call_dir="$(printf '%s' "$input" | jq -r '.toolCall.args.Cwd // ""')"
  command="$(printf '%s' "$input" | jq -r '.toolCall.args | .CommandLine // .Input // ""')" || broken=yes
else
  broken=yes
  cwd=""
  cwd_field='"cwd":[[:space:]]*"([^"\]*)"'
  [[ "$input" =~ $cwd_field ]] && cwd="${BASH_REMATCH[1]}"
fi

absolute() { [ -n "$1" ] && [ -d "$1" ] && (cd "$1" && pwd -P); }
root_of() { git -C "$1" rev-parse --show-toplevel 2>/dev/null || printf '%s\n' "$1"; }
# Doer keeps its marker in the folder it was started in: that one, or any above it up to the repo top.
marker_dir() {
  [ -n "$1" ] || return 1
  local dir="$1" top
  top="$(root_of "$dir")"
  while :; do
    [ ! -f "$dir/.doer/wk-session-${PPID}.json" ] || { printf '%s\n' "$dir"; return 0; }
    [ "$dir" != "$top" ] && [ "$dir" != / ] || return 1
    dir="$(dirname "$dir")"
  done
}

cwd_dir="$(absolute "$cwd")" || cwd_dir=""
call_abs=""
if [ -n "$call_dir" ]; then
  [[ "$call_dir" == /* ]] || call_dir="$cwd/$call_dir"
  call_abs="$(absolute "$call_dir")" || broken=yes
fi

if marker="$(marker_dir "$call_abs")"; then
  here="$call_abs"
elif marker="$(marker_dir "$cwd_dir")"; then
  here="$cwd_dir"
else
  [ -n "$cwd_dir$call_abs" ] || echo "wk agy-hook: no working folder in the call, nothing was checked" >&2
  allow
fi
[ -z "$broken" ] || deny_broken

# The guard runs at the repo top, where the paths git prints are valid.
export WK_SESSION_PID="$PPID" WK_MARKER_DIR="$marker"
out="$(cd "$(root_of "$here")" && jq -nc --arg c "$command" '{tool_input: {command: $c}}' | bash "$guard")" || deny_broken
[ -n "$out" ] || allow
printf '%s' "$out" | jq -ec '.hookSpecificOutput | select(.permissionDecision == "deny") | {decision: "deny", reason: .permissionDecisionReason}' || deny_broken
