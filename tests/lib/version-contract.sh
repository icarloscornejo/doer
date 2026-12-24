#!/usr/bin/env bash
# Contract checker for the plugin version. Installed plugins update by version, so a
# change merged without a new one reaches nobody (DOER-29):
# (a) every file that carries the version says the same one; (b) no changelog text
# waits under "Unreleased"; (c) a change in what the plugin ships has a version above
# the one on origin/main. A change only of tests or docs needs none.
#
# Usage: version-contract.sh <repo-root>   (run `git fetch origin` first)
#
# No external frameworks: bash + git + jq. Prints PASS/FAIL per check; exits
# non-zero on any failure.

set -u

ROOT="${1:?usage: version-contract.sh <repo-root>}"
VERSION_FILES=".claude-plugin/plugin.json .codex-plugin/plugin.json .antigravity-plugin/plugin.json skills/doer/SKILL.md skills/bugfix/SKILL.md README.md CHANGELOG.md"
MAIN_REF="refs/remotes/origin/main"

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "PASS  $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL  $1"; }

higher() { # higher <a> <b>: version a is above version b
  [ "$1" != "$2" ] && [ "$(printf '%s\n' "$1" "$2" | sort -V | tail -1)" = "$1" ]
}

SEMVER='^[0-9]+\.[0-9]+\.[0-9]+$'
VERSION="$(jq -r '.version' "$ROOT/.claude-plugin/plugin.json")"
if ! [[ "$VERSION" =~ $SEMVER ]]; then
  fail "plugin.json has no MAJOR.MINOR.PATCH version (found '$VERSION')"
  exit 1
fi

# The base is the merge-base, so a branch behind main answers only for its own changes. The diff
# reads the working tree: uncommitted edits count, a new file counts once it is added.
if BASE="$(git -C "$ROOT" merge-base "$MAIN_REF" HEAD 2>/dev/null)" \
  && CHANGED="$(git -C "$ROOT" diff --name-only "$BASE" -- skills lib hooks commands hooks.json .codex-plugin .antigravity-plugin ':(exclude)*.pyc')" \
  && MAIN_VERSION="$(git -C "$ROOT" show "$MAIN_REF:.claude-plugin/plugin.json" | jq -r '.version')" \
  && [[ "$MAIN_VERSION" =~ $SEMVER ]]; then
  COMPARED=1
else
  COMPARED=0
  MAIN_VERSION="$VERSION"
  fail "cannot compare with the version of origin/main: with a remote named origin, run 'git fetch origin main:$MAIN_REF' (add --unshallow in a shallow clone)"
fi

if higher "$VERSION" "$MAIN_VERSION"; then
  NEXT="$VERSION"
else
  IFS=. read -r MAJOR MINOR PATCH <<<"$MAIN_VERSION"
  NEXT="$MAJOR.$((MINOR + 1)).0 (or $MAJOR.$MINOR.$((PATCH + 1)) if it only fixes something)"
fi
TODO="the next version is $NEXT, write it in: $VERSION_FILES"

# --- (a) every file that carries the version agrees with plugin.json ---
for version_file in $VERSION_FILES; do
  case "$version_file" in
    .claude-plugin/*.json) continue ;;
    *.json) [ "$(jq -r '.version' "$ROOT/$version_file")" = "$VERSION" ] ;;
    */SKILL.md) grep -qxF -- "version: $VERSION" "$ROOT/$version_file" ;;
    README.md) grep -qF -- "Plugin version $VERSION. " "$ROOT/$version_file" ;;
    CHANGELOG.md) grep -qxF -- "## $VERSION" "$ROOT/$version_file" ;;
  esac
  if [ $? -eq 0 ]; then
    pass "$version_file has version $VERSION"
  else
    fail "$version_file does not have version $VERSION, the one in plugin.json"
  fi
done

# --- (b) no changelog text waits under "Unreleased" ---
if [ ! -r "$ROOT/CHANGELOG.md" ]; then
  fail "CHANGELOG.md cannot be read"
elif awk 'tolower($0) ~ /^## *\[?unreleased/ { inside = 1; next } /^## / { inside = 0 } inside && NF { found = 1 } END { exit !found }' "$ROOT/CHANGELOG.md"; then
  fail "CHANGELOG.md has text under Unreleased: $TODO"
else
  pass "CHANGELOG.md has no text under Unreleased"
fi

# --- (c) a change in what the plugin ships has a new version ---
if [ "$COMPARED" -eq 1 ]; then
  if [ -z "$CHANGED" ] || higher "$VERSION" "$MAIN_VERSION"; then
    pass "what the plugin ships is unchanged, or has a version above origin/main"
  else
    fail "what the plugin ships changed and version $VERSION is not above $MAIN_VERSION of origin/main: $TODO"
    printf '%s\n' "$CHANGED" | sed 's/^/      changed: /'
  fi
fi

echo
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
