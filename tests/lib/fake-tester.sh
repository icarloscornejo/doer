#!/usr/bin/env bash
# Fake device tester for the DOER-20 tests: keeps the request and the arguments it got,
# then acts out FAKE_TESTER_MODE (ok, exit2, crash, garbage, hang).
printf '%s\n' "$*" > "$FAKE_TESTER_DIR/args.txt"
cat > "$FAKE_TESTER_DIR/request.json"
# DOER-21: a request with a phase (before|after) is answered from response-<phase>.json when it exists,
# FAKE_TESTER_MODE_BEFORE overrides the mode for the before phase, and the folder it ran in is recorded.
phase="$(jq -r '.phase // empty' "$FAKE_TESTER_DIR/request.json")"
mode="${FAKE_TESTER_MODE:-ok}"
if [ -n "$phase" ]; then
  pwd > "$FAKE_TESTER_DIR/cwd-$phase.txt"; cat app.txt > "$FAKE_TESTER_DIR/seen-$phase.txt" 2>/dev/null || true
  [ "$phase" != before ] || mode="${FAKE_TESTER_MODE_BEFORE:-$mode}"
  [ ! -f "$FAKE_TESTER_DIR/response-$phase.json" ] || cp "$FAKE_TESTER_DIR/response-$phase.json" "$FAKE_TESTER_DIR/response.json"
fi
case "$mode" in
  ok) cat "$FAKE_TESTER_DIR/response.json" ;;
  exit2) echo "no device attached" >&2; exit 2 ;;
  crash) echo "boom" >&2; exit 1 ;;
  garbage) echo "not json" ;;
  hang) sleep 30 ;;
esac
