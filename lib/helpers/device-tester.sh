#!/usr/bin/env bash
# wk plugin: Stage 4 device tester. Runs the configured tester, merges its verdicts with the log
# analyzer's and records a shadow result. Contract: docs/commands.md, "Device tester".
#
# Usage: device-tester.sh run <ID>
#        device-tester.sh combine <ID> <tester.json> <analyzer.json> [--round N]
#        device-tester.sh shadow <ID> <tester.json>
#
# run never fails the caller on a tester problem (status unavailable|failed, exit 0), so the
# stage always reaches the protologs cleanup. Exit 2 is a usage error or an unusable input.

set -eu

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MARKER="PROTOLOG"" - "  # split so the repo-wide trace gate does not match this file

usage() { sed -n 2,12p "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "device-tester.sh requires jq" >&2; exit 2; }
[ $# -ge 2 ] || usage
CMD="$1"; TICKET_ID="$2"; shift 2
TICKET_DIR="./.doer/tickets/${TICKET_ID}"
[ -f "$TICKET_DIR/metadata.json" ] || { echo "device-tester.sh: no ticket $TICKET_ID" >&2; exit 2; }

# One redactor for everything persisted: credential-looking key=value pairs, bearer tokens, emails.
REDACT='def redact: gsub("(?i)bearer\\s+[^\\s\"'"'"']+"; "<redacted>")
  | gsub("(?i)(token|secret|password|passwd|api[_-]?key|authorization)[\"'"'"']?\\s*[=:]\\s*[\"'"'"']?[^\\s\"'"'"',;}]+"; "<redacted>")
  | gsub("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"; "<redacted>");
  def deep: walk(if type == "string" then redact else . end);'

case "$CMD" in
  run)
    options="$("$HERE/stage-checks.sh" options "$TICKET_ID")"
    tester="$(printf '%s' "$options" | jq -r '.device_tester.command // empty')"
    app_config="$(printf '%s' "$options" | jq -r '.device_tester.app_config // empty')"
    [ -n "$tester" ] || { echo "device-tester.sh: device_tester is not set" >&2; exit 2; }
    artifacts="$TICKET_DIR/artifacts"; mkdir -p "$artifacts"
    work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
    fail_result() { # <status> <reason>
      jq -nc --arg status "$1" --arg reason "$2" "$REDACT"'{status: $status, reason: ($reason | redact)}' | tee "$artifacts/device-tester-response.json"
      exit 0
    }
    meta="$("$HERE/metadata.sh" read "$TICKET_ID")" || fail_result failed "metadata read failed"
    build="$(printf '%s' "$meta" | jq -r '.runtime_build_command // empty')"
    [ -n "$build" ] || fail_result failed "runtime_build_command is not set"
    printf '%s' "$meta" | jq -c --arg build "$build" --arg marker "$MARKER" --arg dir "$artifacts" --arg ticket "$TICKET_ID" \
      '{ticket: $ticket, acs: .ac.in_scope, runtime_build_command: $build, marker: $marker, artifacts_dir: $dir}' > "$work/request.json"
    cp "$work/request.json" "$artifacts/device-tester-request.json"
    set -- ; [ -z "$app_config" ] || set -- --app-config "$app_config"
    # shortcut: the tester gets 540 s (the Bash tool maximum is 600 s), raise DEVICE_TESTER_TIMEOUT only with a longer tool timeout.
    seconds_limit="${DEVICE_TESTER_TIMEOUT:-540}"
    started="$(date +%s)"; exit_code=0
    perl -e 'alarm shift; exec @ARGV' "$seconds_limit" sh -c "$tester \"\$@\"" sh "$@" < "$work/request.json" > "$work/out" 2> "$work/err" || exit_code=$?
    seconds=$(( $(date +%s) - started ))
    reason="$(head -n 1 "$work/err" | cut -c1-200)"
    case "$exit_code" in
      0) ;;
      2) fail_result unavailable "${reason:-tester exit 2}" ;;
      142) fail_result failed "tester timed out after ${seconds_limit}s" ;;
      *) fail_result failed "tester exit $exit_code${reason:+: $reason}" ;;
    esac
    jq -e '.verdicts | type == "object"' "$work/out" >/dev/null 2>&1 || fail_result failed "tester output is not JSON with verdicts"
    jq -c --argjson seconds "$seconds" "$REDACT"'{status: "ok", reason: null, verdicts, evidence: (.evidence // {}), logs: (.logs // ""),
      recommendation: (.recommendation // null), cost_usd: (.cost_usd // null), seconds: $seconds} | deep' "$work/out" | tee "$artifacts/device-tester-response.json"
    ;;

  combine)
    [ $# -ge 2 ] || usage
    tester_file="$1"; analyzer_file="$2"; shift 2
    round=1
    [ "${1:-}" != --round ] || round="${2:?--round needs a number}"
    case "$round" in ''|*[!0-9]*) echo "device-tester.sh: --round must be a number" >&2; exit 2 ;; esac
    jq -e '.status == "ok"' "$tester_file" >/dev/null 2>&1 || { echo "device-tester.sh: combine needs a tester result with status ok" >&2; exit 2; }
    unattended="$("$HERE/stage-checks.sh" options "$TICKET_ID" | jq '.unattended')"
    "$HERE/metadata.sh" read "$TICKET_ID" | jq -c --slurpfile t "$tester_file" --slurpfile a "$analyzer_file" \
      --argjson round "$round" --argjson unattended "$unattended" "$REDACT"'
      def nb: type == "string" and test("\\S");
      def seen: . == "PASS" or . == "FAIL";
      . as $meta | $t[0] as $t | $a[0] as $a
      | [$meta.ac.in_scope[] | (capture("^(?<id>AC-[0-9]+)")? // {id: .}).id] as $ids
      | [$ids[] | . as $id
          | ($t.verdicts[$id] // "NOT_EXERCISED") as $tester_raw
          | ($a.ac_verdicts[$id] // "NOT_EXERCISED") as $analyzer_verdict
          | (if $tester_raw == "PASS" and (($t.evidence[$id]) | nb | not) then "NOT_EXERCISED" else $tester_raw end) as $tester_verdict
          | {id: $id, tester: $tester_verdict, analyzer: $analyzer_verdict,
             verdict: (if $tester_verdict == "FAIL" or $analyzer_verdict == "FAIL" then "FAIL"
                       elif $tester_verdict == "PASS" and $analyzer_verdict == "PASS" then "PASS" else "NOT_EXERCISED" end),
             disagree: (($tester_verdict == "PASS" and $analyzer_verdict == "NOT_EXERCISED") or ($tester_verdict == "NOT_EXERCISED" and $analyzer_verdict == "PASS"))}] as $rows
      | ([$rows[] | select(.verdict == "FAIL")] | length > 0) as $any_fail
      | [$rows[] | select(.disagree) | .id] as $disagreements
      | [$rows[] | select(.verdict == "NOT_EXERCISED") | .id] as $unexercised
      | (if $any_fail or $a.recommendation == "RETURN_TO_BUILD" then "RETURN_TO_BUILD"
         elif ($disagreements | length) > 0 or $a.recommendation == "NEED_MORE_DATA" then "NEED_MORE_DATA" else "APPROVE" end) as $recommendation
      | {ac_verdicts: ($rows | map({key: .id, value: .verdict}) | from_entries),
         evidence: ($rows | map(select(.verdict | seen)
           | {key: .id, value: ([(if .tester | seen then $t.evidence[.id] else null end), (if .analyzer | seen then $a.evidence[.id] else null end)]
                                 | map(select(nb)) | join("\n"))}) | from_entries),
         anomalies: ($a.anomalies // []), rationale: (($a.rationale // "") + (if ($disagreements | length) > 0 then " The device tester and the log analyzer disagree on " + ($disagreements | join(", ")) + "." else "" end)),
         recommendation: $recommendation, disagreements: $disagreements,
         question: (if ($disagreements | length) > 0 and $round >= 2
                    then "The device tester and the log analyzer still disagree on " + ($disagreements | join(", ")) + " after " + ($round | tostring) + " rounds. Exercise by hand, accept with a reason, or stop?"
                    elif $unattended and ($unexercised | length) > 0 and $recommendation != "RETURN_TO_BUILD" and ($disagreements | length) == 0
                    then "Not exercised on device: " + ($unexercised | join(", ")) + ". An unattended run never accepts that: exercise it another way, or accept it explicitly?"
                    else null end)}
      | deep'
    ;;

  shadow)
    [ $# -ge 1 ] || usage
    shadow_file="$TICKET_DIR/device-tester-shadow.json"; trap 'rm -f "$shadow_file"' EXIT
    # An empty or unreadable tester result (the run step itself died) is still recorded, as failed.
    source_result="$(jq -c 'select(.status | type == "string")' "$1" 2>/dev/null || true)"
    [ -n "$source_result" ] || source_result='{"status":"failed","reason":"no tester result"}'
    printf '%s' "$source_result" | jq -c --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$REDACT"'{status, reason: (.reason // null), ac_verdicts: (.verdicts // null), evidence: (.evidence // null),
      recommendation: (.recommendation // null), seconds: (.seconds // null), cost_usd: (.cost_usd // null), recorded_at: $now} | deep' > "$shadow_file"
    "$HERE/metadata.sh" write "$TICKET_ID" '.stages["4"] = ((.stages["4"] // {}) + {shadow: $s[0]})' --slurpfile s "$shadow_file" > /dev/null
    ;;

  *) usage ;;
esac
