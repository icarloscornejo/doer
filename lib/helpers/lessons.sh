#!/usr/bin/env bash
# wk plugin: global lessons-pool maintenance. Lessons live in the folder `dir`
# prints (outside the plugin, per-machine, never synced). A
# MAJOR skill_version bump can invalidate advice tied to the old pipeline
# (e.g. the 6.x -> 7.0.0 stage collapse), so a lesson never survives one.

set -eu

usage() {
  cat >&2 <<EOF
Usage: lessons.sh prune <current-major>
       lessons.sh find <keyword>

prune: deletes every lessons/*.md whose frontmatter skill_version field has a
MAJOR (the number before the first dot) lower than <current-major>, and any
lesson missing the field entirely (treated as MAJOR 0). Prints
"PRUNED <slug> <old-version>" per file removed, one per line; nothing on stdout
if none were pruned.

find: prints the path of up to 5 lessons whose BODY matches <keyword> (grep
regex, case-insensitive), one per line, in file name order. The frontmatter is
left out on purpose: its fixed keys and values (scope: project, for one) would
otherwise match ordinary keywords and push real hits out of the first five.

dir: prints the lessons directory, creating it.

Lessons directory: \${WK_LESSONS_DIR:-<engine config folder>/wk/lessons}.
EOF
  exit 2
}

[ $# -ge 1 ] || usage
CMD="$1"; shift
case "$CMD" in dir) ;; prune|find) [ $# -ge 1 ] || usage ;; *) usage ;; esac
ARG="${1:-}"

# Outside the versioned plugin cache, which an update replaces.
if [ -n "${WK_LESSONS_DIR:-}" ]; then
  LESSONS_DIR="$WK_LESSONS_DIR"
else
  ENGINE_ENV="$("$(dirname "$0")/engine.py" env)" || exit 2
  eval "$ENGINE_ENV"
  LESSONS_DIR="$ENGINE_CONFIG_DIR/wk/lessons"
fi
# The first use carries over what the old pools inside the plugin versions still hold.
if [ -z "${WK_LESSONS_DIR:-}" ] && [ ! -d "$LESSONS_DIR" ]; then
  mkdir -p "$LESSONS_DIR"
  # Each version installs in its own sibling folder, so all of them are read.
  # The engine's root variable is not exported to Bash calls, so the script's own place stands in.
  # Versions copy oldest first (the newest wins a slug); a checkout has no version siblings.
  root="${ENGINE_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
  version_roots="$root"
  case "$(basename "$root")" in
    [0-9]*.[0-9]*) version_roots="$(printf '%s\n' "$(dirname "$root")"/[0-9]*.[0-9]* | sort -V)" ;;
  esac
  while IFS= read -r version_root; do
    for f in "$version_root"/lessons/*.md; do
      if [ -e "$f" ]; then cp "$f" "$LESSONS_DIR/"; fi
    done
  done <<< "$version_roots"
fi
if [ "$CMD" = "dir" ]; then mkdir -p "$LESSONS_DIR" && printf '%s\n' "$LESSONS_DIR"; exit 0; fi

if [ "$CMD" = "find" ]; then
  [ -d "$LESSONS_DIR" ] || exit 0
  FOUND=0
  for f in "$LESSONS_DIR"/*.md; do
    [ -e "$f" ] || continue
    if awk 'NR==1 && $0=="---" {fm=1; next} fm && $0=="---" {fm=0; next} !fm' "$f" | grep -qi -- "$ARG"; then
      echo "$f"
      FOUND=$((FOUND + 1))
      [ "$FOUND" -lt 5 ] || break
    fi
  done
  exit 0
fi

CURRENT_MAJOR="$ARG"
case "$CURRENT_MAJOR" in ''|*[!0-9]*) echo "lessons.sh: <current-major> must be a plain integer" >&2; exit 2 ;; esac
[ -d "$LESSONS_DIR" ] || exit 0

for f in "$LESSONS_DIR"/*.md; do
  [ -e "$f" ] || continue
  RAW="$(grep -m1 '^skill_version:' "$f" 2>/dev/null || true)"
  VERSION="${RAW#skill_version:}"
  VERSION="${VERSION# }"
  VERSION="${VERSION%\"}"; VERSION="${VERSION#\"}"
  VERSION="${VERSION%\'}"; VERSION="${VERSION#\'}"
  MAJOR="${VERSION%%.*}"
  case "$MAJOR" in ''|*[!0-9]*) MAJOR=0 ;; esac
  if [ "$MAJOR" -lt "$CURRENT_MAJOR" ]; then
    SLUG="$(basename "$f" .md)"
    rm -f "$f"
    echo "PRUNED $SLUG ${VERSION:-none}"
  fi
done
