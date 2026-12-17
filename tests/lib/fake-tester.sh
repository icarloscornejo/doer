#!/usr/bin/env bash
# Fake device tester for the DOER-20 tests: keeps the request and the arguments it got,
# then acts out FAKE_TESTER_MODE (ok, exit2, crash, garbage, hang).
printf '%s\n' "$*" > "$FAKE_TESTER_DIR/args.txt"
cat > "$FAKE_TESTER_DIR/request.json"
case "${FAKE_TESTER_MODE:-ok}" in
  ok) cat "$FAKE_TESTER_DIR/response.json" ;;
  exit2) echo "no device attached" >&2; exit 2 ;;
  crash) echo "boom" >&2; exit 1 ;;
  garbage) echo "not json" ;;
  hang) sleep 30 ;;
esac
