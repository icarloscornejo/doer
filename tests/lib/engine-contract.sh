#!/usr/bin/env bash
# Contract checker (DOER-31): what is only true of one engine lives in its engine file.
# A tool, model, variable or program name of Claude Code outside lib/engines/ fails.
# shortcut: part 1 scans lib/helpers and hooks only; part 2 adds skills/, lib/*.md and the
# plugin root variable.
#
# Usage: engine-contract.sh <repo-root>
#
# Prints PASS/FAIL per check; exits non-zero on any failure.

set -u

ROOT="${1:?usage: engine-contract.sh <repo-root>}"
FAIL=0

TOOLS='AskUserQuestion|EnterPlanMode|ExitPlanMode|SendMessage|TodoWrite|TaskCreate|TaskUpdate|MultiEdit|NotebookEdit|WebFetch|WebSearch|subagent_type'
MODELS='[Oo]pus|[Ss]onnet|[Hh]aiku|[Ff]able|[Mm]ythos'
# The plugin root variable waits for part 2. The config folder pattern leaves out on purpose
# .claude-plugin and the two dream.py profile folders, which have a suffix.
VARS='(^|[^A-Za-z_])CLAUDE_[A-Z]|CLAUDECODE|claude -p|Claude Code|(^|[/"'\'' ~])\.claude([^A-Za-z0-9-]|$)'
AGENT='(^|[^A-Za-z_])Agent([^A-Za-z_]|$)'

# The file each engine names for its guards and its rates belongs to that engine.
EXEMPT="$(jq -r '.guards, .rates | select(. != null)' "$ROOT"/lib/engines/*.json 2>/dev/null)"
[ "$(jq -r '"\(.guards) \(.rates)"' "$ROOT/lib/engines/claude.json" 2>/dev/null)" = "hooks/hooks.json lib/cost-rates.json" ] \
  && echo "PASS  claude.json owns exactly hooks/hooks.json and lib/cost-rates.json" \
  || { echo "FAIL  claude.json owns exactly hooks/hooks.json and lib/cost-rates.json"; FAIL=1; }

HITS="$(
  cd "$ROOT" || exit 1
  find lib/helpers hooks -type f ! -path '*/__pycache__/*' | sort | while IFS= read -r file; do
    printf '%s\n' "$EXEMPT" | grep -qxF -- "$file" && continue
    sed 's/CLAUDE_PLUGIN_ROOT/PLUGIN_ROOT/g' "$file" | grep -nE -- "$TOOLS|$MODELS|$VARS|$AGENT" | sed "s|^|$file:|"
  done
)"
if [ -z "$HITS" ]; then
  echo "PASS  no engine name outside the engine files"
else
  printf '%s\n' "$HITS" | while IFS= read -r line; do echo "FAIL  engine name outside the engine files: $line"; done
  FAIL=1
fi

exit "$FAIL"
