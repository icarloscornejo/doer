#!/usr/bin/env bash
# PreToolUse guard for Bash: deny any "git commit" that omits --no-verify.
#
# lib/principles.md #6: intermediate commits use --no-verify, pre-commit hooks
# interrupt mid-stage without value (intermediate states may fail a hook
# while correct for the stage). The final squash (git-ops.sh squash) is the
# commit that runs the hooks. A plain "git commit" without the flag can get silently cancelled by
# a repo's pre-commit hook, which looks like a no-op failure if you are not
# watching for it. The skill files already say --no-verify everywhere, but
# a markdown instruction alone does not survive context drift across a long
# session, so this closes the gap at the tool-call level.
#
# Scoped to wk sessions only: this guard is inert unless a live session
# marker (./.doer/wk-session-<pid>.json) exists for the current process,
# written by lib/workspace-guard.md (doer/bugfix) or skills/protologs/SKILL.md
# (standalone) via lib/helpers/session.sh. A normal agent session with
# this plugin installed but no wk skill active is never affected.
set -euo pipefail

[ -f "${WK_MARKER_DIR:-.}/.doer/wk-session-${WK_SESSION_PID:-$PPID}.json" ] || exit 0

input="$(cat)"
cmd="$(printf '%s' "$input" | jq -r '.tool_input.command // ""')"

# The final squash is the one commit that runs the hooks, and it commits inside
# git-ops.sh. Its message may mention "git commit", so the documented pipe is
# allowed: anchored at both ends, nothing in it can expand into a command.
squash_pipe="^printf '%s' (\"[^\"\$\`\\\\]*\"|'[^']*') \\| \"?((\\\$\\{(DOER|[A-Z]+_PLUGIN)_ROOT\\}|[A-Za-z0-9_./~-]*)/)?lib/helpers/git-ops\\.sh\"? squash [^;&|<>\$()\`[:cntrl:]]*\$"
[[ "$cmd" =~ $squash_pipe ]] && exit 0

case "$cmd" in
  *"git commit"*) ;;
  *) exit 0 ;;
esac

case "$cmd" in
  *"--no-verify"*|*"-n "*) exit 0 ;;
esac

jq -n '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "deny",
    permissionDecisionReason: "wk: every git commit you run must use --no-verify (see lib/principles.md #6). A commit without it can be silently cancelled by a pre-commit hook. Retry with --no-verify."
  }
}'
exit 0
