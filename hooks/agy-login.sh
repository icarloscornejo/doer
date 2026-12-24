#!/usr/bin/env bash
# agy PreToolUse hook: a Doer ticket starts or resumes only on the account login of agy,
# never on a key or credits billed by use. A hook, because a command inside agy's
# sandbox cannot see the login.
# shortcut: a provider set with --settings and a business login billed by use look the
# same as the account login here; extend when agy reports the billing.
set -u

input="$(cat)"
command="$(printf '%s' "$input" | jq -r '.toolCall.args | .CommandLine // .Input // ""' 2>/dev/null)" || command="$input"

allow() { printf '{}\n'; exit 0; }
# The reason holds no quotes, and never the status text, which has the address.
deny() { printf '{"decision":"deny","reason":"wk: %s"}\n' "$1"; exit 0; }

# Every ticket start and resume runs one of these; acquire --no-lock starts no ticket.
command="${command//acquire --no-lock/}"
starts='lib/helpers/(workspace-guard\.sh[^[:alnum:]]+acquire|session\.sh[^[:alnum:]]+start)'
[[ "$command" =~ $starts ]] || allow

command -v agy >/dev/null 2>&1 || deny "agy is not on PATH, so its login cannot be checked. Add it to PATH."
code=0
status="$(agy login --status 2>/dev/null)" || code=$?
if [ "$code" -ne 0 ]; then
  deny "agy is not signed in. Run agy login with your account, then retry."
fi
case "$status" in
  *"(Google OAuth)"*) ;;
  *"API key"*) deny "agy is using an API key, which is billed by use. Run agy login with your account and remove the key provider from its settings, then retry." ;;
  *) deny "agy is signed in with a login that may be billed by use. Run agy login with your account, then retry." ;;
esac
if grep -Eq '"useG1Credits"[[:space:]]*:[[:space:]]*true' "$HOME/.gemini/antigravity-cli/settings.json" 2>/dev/null; then
  deny "agy is set to spend AI credits after the quota (useG1Credits). Turn it off, then retry."
fi
allow
