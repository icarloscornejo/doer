#!/usr/bin/env bash
# wk plugin: per-repo session marker helper.
# Spec: lib/state.md, lib/workspace-guard.md.
#
# Storage: ./.doer/wk-session-<pid>.json (per-clone, excluded via the
# repo's info/exclude file, never committed).
#
# Every PreToolUse guard shipped by this plugin (git-commit-no-verify-guard.sh,
# protolog-temp-commit-integrity-guard.sh, protolog-revert-conflict-guard.sh,
# replay-temp-commit-integrity-guard.sh, replay-revert-conflict-guard.sh)
# checks for a live marker before doing anything else, so a normal agent
# session with the plugin installed but no wk skill running is never affected.
# $PPID is the long-lived claude process for the session (same pid the hook
# sees as its own $PPID, since the hook runs as a child of the same process
# that issued the Bash tool call); $$ is this transient shell and must not be
# recorded.

set -eu

usage() {
  cat >&2 <<EOF
Usage: session.sh <command> [args...]

Commands:
  start <skill>   Write ./.doer/wk-session-\$PPID.json ({"pid","host","skill","touched_at"}),
                  ensuring .doer/ is git-excluded first. Also prunes markers whose pid
                  is no longer a live claude process on this host.
  ensure-exclude  Add .doer/ to the repo's git exclude file (worktree-safe). Idempotent.
  stop            Remove ./.doer/wk-session-\$PPID.json for the current session.
  active          Exit 0 if any live marker exists in this repo, exit 1 otherwise.

Notes:
  - Requires jq.
  - All writes are atomic (write to .tmp then mv).
EOF
  exit 2
}

[ $# -ge 1 ] || usage

if ! command -v jq >/dev/null 2>&1; then
  echo "session.sh requires jq" >&2
  exit 2
fi

# The single implementation of the .doer/ exclude rule (workspace-guard.sh
# calls it via `ensure-exclude`). --git-path resolves the right file in a
# normal clone and in a linked worktree, where .git is a file and the shared
# exclude lives in the common git dir.
ensure_exclude() {
  local exclude_file
  exclude_file="$(git rev-parse --git-path info/exclude)"
  mkdir -p "$(dirname "$exclude_file")"
  [ -f "$exclude_file" ] || touch "$exclude_file"
  grep -qxF '.doer/' "$exclude_file" || echo '.doer/' >> "$exclude_file"
}

is_live_claude_pid() {
  local pid="$1" host="$2"
  [ "$host" = "$(hostname)" ] || return 1
  local comm name ENGINE_ENV ENGINE_PROCESSES
  # Without the engine files nothing is known to be dead: keep the marker.
  ENGINE_ENV="$("$(dirname "${BASH_SOURCE[0]}")/engine.py" env)" || return 0
  eval "$ENGINE_ENV"
  local ps_rc=0
  comm="$(ps -o comm= -p "$pid" 2>/dev/null)" || ps_rc=$?
  if [ "$ps_rc" -gt 1 ]; then # ps cannot run (a sandbox): only a pid that does not exist is dead
    case "$(LC_ALL=C kill -0 "$pid" 2>&1)" in *"No such process"*) return 1 ;; *) return 0 ;; esac
  fi
  for name in $ENGINE_PROCESSES; do
    case "$comm" in *"$name"*) return 0 ;; esac
  done
  return 1
}

prune_dead_markers() {
  local f pid host
  for f in .doer/wk-session-*.json; do
    [ -e "$f" ] || continue
    pid="$(jq -r '.pid // empty' "$f" 2>/dev/null || true)"
    host="$(jq -r '.host // empty' "$f" 2>/dev/null || true)"
    [ -n "$pid" ] && [ -n "$host" ] || { rm -f "$f"; continue; }
    is_live_claude_pid "$pid" "$host" || rm -f "$f"
  done
}

CMD="$1"
shift

case "$CMD" in
  start)
    [ $# -ge 1 ] || { echo "start requires <skill>" >&2; exit 2; }
    SKILL="$1"
    ensure_exclude
    mkdir -p .doer
    prune_dead_markers
    TMP=".doer/wk-session-${PPID}.json.tmp"
    OUT=".doer/wk-session-${PPID}.json"
    jq -n --arg skill "$SKILL" --arg host "$(hostname)" --argjson pid "$PPID" --argjson t "$(date +%s)" \
      '{pid: $pid, host: $host, skill: $skill, touched_at: $t}' > "$TMP"
    mv "$TMP" "$OUT"
    ;;

  ensure-exclude)
    ensure_exclude
    ;;

  stop)
    rm -f ".doer/wk-session-${PPID}.json"
    ;;

  active)
    prune_dead_markers 2>/dev/null || true
    ls .doer/wk-session-*.json >/dev/null 2>&1
    ;;

  *)
    usage
    ;;
esac
