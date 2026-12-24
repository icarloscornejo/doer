#!/usr/bin/env bash
# Contract checker (DOER-31): what is only true of one engine lives in its engine file.
# A tool, model, variable or program name of Claude Code anywhere in skills/, lib/ or hooks/
# fails, except in the engine files, in the file each engine names for its guards and rates, and
# in two lines of a SKILL.md: the allowed-tools frontmatter and the root line the loader fills in.
# Read, Write, Edit, Bash, Grep, Glob and Skill are not forbidden: they name an action, see
# lib/engine-contract.md.
#
# Usage: engine-contract.sh <repo-root>
#
# Prints PASS/FAIL per check; exits non-zero on any failure.

set -u

ROOT="${1:?usage: engine-contract.sh <repo-root>}"
FAIL=0

TOOLS='AskUserQuestion|EnterPlanMode|ExitPlanMode|SendMessage|TodoWrite|TaskCreate|TaskUpdate|MultiEdit|NotebookEdit|WebFetch|WebSearch|subagent_type'
MODELS='[Oo]pus|[Ss]onnet|[Hh]aiku|[Ff]able|[Mm]ythos'
# The config folder pattern leaves out on purpose .claude-plugin and the dream.py profile
# folders, which have a suffix, and attributes such as args.claude.
VARS='(^|[^A-Za-z_])CLAUDE_[A-Z]|CLAUDECODE|claude -p|Claude Code|(^|[/"'\'' ~])\.claude([^A-Za-z0-9-]|$)'
AGENT='(^|[^A-Za-z_])Agent([^A-Za-z_]|$)'
ROOT_LINE='Doer root: ${CLAUDE_PLUGIN_ROOT}'

report() { # report <desc> <offending lines>
  if [ -z "$2" ]; then
    echo "PASS  $1"
  else
    printf '%s\n' "$2" | while IFS= read -r line; do echo "FAIL  $1: $line"; done
    FAIL=1
  fi
}

# The file each engine names for its guards and its rates belongs to that engine.
EXEMPT="$(jq -r '.guards, .rates | select(. != null)' "$ROOT"/lib/engines/*.json 2>/dev/null)"
PINNED="$(jq -r '"\(.guards) \(.rates)"' "$ROOT/lib/engines/claude.json" 2>/dev/null)"
[ "$PINNED" = "hooks/hooks.json lib/cost-rates.json" ]
report "claude.json owns exactly hooks/hooks.json and lib/cost-rates.json" "$([ $? -eq 0 ] || echo "$PINNED")"

cd "$ROOT" || exit 1
HITS="$(
  find skills lib hooks -type f ! -path '*/__pycache__/*' ! -path 'lib/engines/*' | sort | while IFS= read -r file; do
    printf '%s\n' "$EXEMPT" | grep -qxF -- "$file" && continue
    case "$file" in
      */SKILL.md) awk -v root="$ROOT_LINE" 'NR==1 && $0=="---" {fm=1} NR>1 && fm && $0=="---" {fm=0}
                     (fm && /^allowed-tools:/) || $0==root {$0=""} {print}' "$file" ;;
      *) cat "$file" ;;
    esac | grep -nE -- "$TOOLS|$MODELS|$VARS|$AGENT" | sed "s|^|$file:|"
  done
)"
report "no engine name outside the engine files" "$HITS"

report "every SKILL.md has the root line once" "$(
  for file in skills/*/SKILL.md; do
    [ "$(grep -cxF -- "$ROOT_LINE" "$file")" = 1 ] || echo "$file"
  done
)"

# cap:<word> is how a stage asks for a capability; the word before "-" is a contract id.
IDS="$(sed -nE 's/^\| *`([a-z]+)` *\|.*/\1/p' lib/engine-contract.md)"
report "every cap: word names a capability of the contract" "$(
  grep -rnoE 'cap:[a-z]+(-[a-z]+)?' skills lib --include='*.md' | while IFS= read -r hit; do
    word="${hit##*cap:}"
    printf '%s\n' "$IDS" | grep -qx -- "${word%%-*}" || echo "$hit"
  done
)"

exit "$FAIL"
