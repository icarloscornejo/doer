#!/usr/bin/env bash
# The full suite: the sections of the three test files in one pool.
#   bash tests/all.sh            (WK_TEST_JOBS=4 bash tests/all.sh to use fewer)

set -u

TMPDIR_TEST="$(mktemp -d "${TMPDIR:-/tmp}/doer-tests.XXXXXX")" || exit 2 # a plain mktemp -d ignores TMPDIR on macOS
trap 'rm -rf "$TMPDIR_TEST"' EXIT

source "$(dirname "$0")/lib/parallel.sh"
run_pool helpers.sh hooks.sh skills.sh
