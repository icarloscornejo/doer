#!/usr/bin/env bash
# wk plugin: locale preferences helper.
# Spec: ${CLAUDE_PLUGIN_ROOT}/lib/narration.md and lib/state.md.
#
# Storage: <engine config folder>/wk/preferences.json (lib/engines/*.json)
# (override with $WK_PREFERENCES_FILE for tests). One file per engine
# config, lives outside the versioned plugin cache so it survives
# uninstall, install, and version upgrades. Locale is the only thing
# that belongs here: it's a personal preference, same in every repo.
# Jira config is per-project instead (see lib/helpers/jira.sh).

set -eu

usage() {
  cat >&2 <<EOF
Usage: preferences.sh <command> [args...]

Commands:
  get-locale                     Print resolved locale code (e.g. "es"). Falls back to "en".
  set-locale <code>              Persist locale to the global preferences file.
  get-skip-stages                Print the stages doer skips (space separated, empty for none).
  get-key <key>                  Print one string, boolean or number preference (empty when absent).
  set-skip-stages <4|"">         Persist them; only Stage 4 can be skipped, "" clears.
  path                           Print resolved preferences file path.
  init                           Create the preferences file with defaults if missing.

Notes:
  - Requires jq.
  - Storage path: <engine config folder>/wk/preferences.json
  - Override with \$WK_PREFERENCES_FILE.
  - All writes are atomic (write to .tmp then mv).
EOF
  exit 2
}

[ $# -ge 1 ] || usage

if ! command -v jq >/dev/null 2>&1; then
  echo "preferences.sh requires jq" >&2
  exit 2
fi

resolve_prefs_file() {
  if [ -n "${WK_PREFERENCES_FILE:-}" ]; then
    printf '%s\n' "$WK_PREFERENCES_FILE"
    return 0
  fi
  local ENGINE_ENV
  ENGINE_ENV="$("$(dirname "$0")/engine.py" env)" || exit 2
  eval "$ENGINE_ENV"
  printf '%s\n' "${ENGINE_CONFIG_DIR}/wk/preferences.json"
}

ensure_file() {
  local path="$1"
  local dir
  dir="$(dirname "$path")"
  [ -d "$dir" ] || mkdir -p "$dir"
  if [ ! -f "$path" ]; then
    printf '%s\n' '{"locale": null}' > "$path"
  fi
}

write_json_atomic() {
  local path="$1"
  local content="$2"
  local dir
  dir="$(dirname "$path")"
  [ -d "$dir" ] || mkdir -p "$dir"
  printf '%s\n' "$content" > "$path.tmp"
  mv "$path.tmp" "$path"
}

CMD="$1"
shift

case "$CMD" in
  path)
    resolve_prefs_file
    ;;

  init)
    PATH_FILE="$(resolve_prefs_file)"
    ensure_file "$PATH_FILE"
    printf '%s\n' "$PATH_FILE"
    ;;

  get-locale)
    PATH_FILE="$(resolve_prefs_file)"
    if [ ! -f "$PATH_FILE" ]; then
      printf '%s\n' "en"
      exit 0
    fi
    LOC="$(jq -r '.locale // empty' "$PATH_FILE" 2>/dev/null || true)"
    if [ -z "$LOC" ] || [ "$LOC" = "null" ]; then
      printf '%s\n' "en"
    else
      printf '%s\n' "$LOC"
    fi
    ;;

  get-skip-stages)
    PATH_FILE="$(resolve_prefs_file)"
    [ -f "$PATH_FILE" ] || exit 0
    jq -r '.skip_stages // [] | join(" ")' "$PATH_FILE" 2>/dev/null || true
    ;;

  get-key)
    [ $# -ge 1 ] || { echo "get-key requires <key>" >&2; exit 2; }
    PATH_FILE="$(resolve_prefs_file)"
    [ -f "$PATH_FILE" ] || exit 0
    jq -r --arg k "$1" '.[$k] | if type == "string" or type == "boolean" or type == "number" then tostring else empty end' "$PATH_FILE" 2>/dev/null || true
    ;;

  set-skip-stages)
    [ $# -ge 1 ] || { echo "set-skip-stages requires 4 or \"\"" >&2; exit 2; }
    case "$1" in
      4|"") ;;
      *) echo "set-skip-stages: only Stage 4 can be skipped" >&2; exit 2 ;;
    esac
    PATH_FILE="$(resolve_prefs_file)"
    ensure_file "$PATH_FILE"
    NEW="$(jq --arg s "$1" 'if $s == "" then del(.skip_stages) else .skip_stages = [($s | tonumber)] end' "$PATH_FILE")"
    write_json_atomic "$PATH_FILE" "$NEW"
    ;;

  set-locale)
    [ $# -ge 1 ] || { echo "set-locale requires <code>" >&2; exit 2; }
    CODE="$1"
    PATH_FILE="$(resolve_prefs_file)"
    ensure_file "$PATH_FILE"
    NEW="$(jq --arg c "$CODE" '.locale = $c' "$PATH_FILE")"
    write_json_atomic "$PATH_FILE" "$NEW"
    printf '%s\n' "$CODE"
    ;;

  *)
    usage
    ;;
esac
