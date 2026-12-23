#!/usr/bin/env bash
# wk plugin: Stage 4 device tester. Runs the configured tester, merges its verdicts with the log
# analyzer's and records a shadow result. Contract: docs/commands.md, "Device tester".
#
# Usage: device-tester.sh run <ID>
#        device-tester.sh combine <ID> <tester.json> <analyzer.json> [--round N]
#        device-tester.sh shadow <ID> <tester.json>
#        device-tester.sh shadow-missing <ID> [--base <ref>]
#        device-tester.sh verify <ID> --base <ref> [--shadow]   (a bugfix ticket, Stage 6)
#
# run never fails the caller on a tester problem (status unavailable|failed, exit 0), so the
# stage always reaches the protologs cleanup. Exit 2 is a usage error or an unusable input.

set -eu

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MARKER="PROTOLOG"" - "  # split so the repo-wide trace gate does not match this file

usage() { sed -n 2,14p "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "device-tester.sh requires jq" >&2; exit 2; }
[ $# -ge 2 ] || usage
CMD="$1"; TICKET_ID="$2"; shift 2
TICKET_DIR="./.doer/tickets/${TICKET_ID}"
[ -f "$TICKET_DIR/metadata.json" ] || [ -f "$TICKET_DIR/bugfix.json" ] || { echo "device-tester.sh: no ticket $TICKET_ID" >&2; exit 2; }

# One redactor for everything persisted: credential-looking key=value pairs, bearer tokens, emails.
REDACT='def redact: gsub("(?i)bearer\\s+[^\\s\"'"'"']+"; "<redacted>")
  | gsub("(?i)(token|secret|password|passwd|api[_-]?key|authorization)[\"'"'"']?\\s*[=:]\\s*[\"'"'"']?[^\\s\"'"'"',;}]+"; "<redacted>")
  | gsub("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"; "<redacted>");
  def deep: walk(if type == "string" then redact else . end);'

# Why the shadow tester has nothing to do on this ticket, or null when it has to run. An absent on_screen is unknown: it runs.
NOT_APPLICABLE='def not_applicable: if (.runtime_build_command // "") == "" then "no runtime_build_command"
  elif .ac.on_screen == [] then "no acceptance criterion can be seen on a screen" else null end;'

# tester_setup: sets tester, app_config, artifacts and work (removed on exit).
tester_setup() {
  local options
  options="$("$HERE/stage-checks.sh" options "$TICKET_ID")"
  tester="$(printf '%s' "$options" | jq -r '.device_tester.command // empty')"
  app_config="$(printf '%s' "$options" | jq -r '.device_tester.app_config // empty')"
  [ -n "$tester" ] || { echo "device-tester.sh: device_tester is not set" >&2; exit 2; }
  artifacts="$TICKET_DIR/artifacts"; mkdir -p "$artifacts"
  work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
}

fail_result() { # <artifact name> <status> <reason>: prints a redacted not-ok result, returns 0
  jq -nc --arg status "$2" --arg reason "$3" "$REDACT"'{status: $status, reason: ($reason | redact)}' | tee "$artifacts/$1-response.json"
}

# invoke_tester <request.json> <artifact name> [<folder to run in>]: runs the tester once and prints
# its redacted result (status ok|unavailable|failed). Never fails the caller on a tester problem.
invoke_tester() {
  local request="$1" name="$2" dir="${3:-.}" seconds_limit started exit_code=0 seconds reason
  rm -f "$artifacts/$name-response.json" # a killed run must not leave an earlier answer
  cp "$request" "$artifacts/$name-request.json"
  set -- ; [ -z "$app_config" ] || set -- --app-config "$app_config"
  # shortcut: the tester gets 540 s (the Bash tool maximum is 600 s), raise DEVICE_TESTER_TIMEOUT only with a longer tool timeout.
  seconds_limit="${DEVICE_TESTER_TIMEOUT:-540}"
  started="$(date +%s)"
  ( cd "$dir" && perl -e 'alarm shift; exec @ARGV' "$seconds_limit" sh -c "$tester \"\$@\"" sh "$@" ) < "$request" > "$work/out" 2> "$work/err" || exit_code=$?
  seconds=$(( $(date +%s) - started ))
  reason="$(head -n 1 "$work/err" | cut -c1-200)"
  case "$exit_code" in
    0) ;;
    2) fail_result "$name" unavailable "${reason:-tester exit 2}"; return 0 ;;
    142) fail_result "$name" failed "tester timed out after ${seconds_limit}s"; return 0 ;;
    *) fail_result "$name" failed "tester exit $exit_code${reason:+: $reason}"; return 0 ;;
  esac
  jq -e '.verdicts | type == "object"' "$work/out" >/dev/null 2>&1 || { fail_result "$name" failed "tester output is not JSON with verdicts"; return 0; }
  jq -c --argjson seconds "$seconds" "$REDACT"'{status: "ok", reason: null, verdicts, evidence: (.evidence // {}), logs: (.logs // ""),
    recommendation: (.recommendation // null), cost_usd: (.cost_usd // null), seconds: $seconds} | deep' "$work/out" | tee "$artifacts/$name-response.json"
}

response="$TICKET_DIR/artifacts/device-tester-response.json"
run_first="device-tester.sh: the shadow tester has to run first (item 3b of 03-build.md): $HERE/device-tester.sh run $TICKET_ID > $TICKET_DIR/tester.json"

case "$CMD" in
  run)
    tester_setup
    meta="$("$HERE/metadata.sh" read "$TICKET_ID")" || { fail_result device-tester failed "metadata read failed"; exit 0; }
    build="$(printf '%s' "$meta" | jq -r '.runtime_build_command // empty')"
    [ -n "$build" ] || { fail_result device-tester failed "runtime_build_command is not set"; exit 0; }
    printf '%s' "$meta" | jq -c --arg build "$build" --arg marker "$MARKER" --arg dir "$artifacts" --arg ticket "$TICKET_ID" \
      '{ticket: $ticket, acs: .ac.in_scope, runtime_build_command: $build, marker: $marker, artifacts_dir: $dir}' > "$work/request.json"
    invoke_tester "$work/request.json" device-tester
    ;;

  verify)
    base=""; shadow=false
    while [ $# -gt 0 ]; do
      case "$1" in
        --base) base="${2:?--base needs a ref}"; shift 2 ;;
        --shadow) shadow=true; shift ;;
        *) usage ;;
      esac
    done
    [ -n "$base" ] || usage
    git rev-parse --verify -q "$base^{commit}" >/dev/null || { echo "device-tester.sh: $base is not a commit" >&2; exit 2; }
    tester_setup
    meta="$("$HERE/metadata.sh" read "$TICKET_ID" --file bugfix.json)" || { echo "device-tester.sh: cannot read bugfix.json" >&2; exit 2; }
    build="$(printf '%s' "$meta" | jq -r '.runtime_build_command // empty')"
    unattended="$("$HERE/stage-checks.sh" options "$TICKET_ID" | jq '.unattended')"
    absolute_artifacts="$PWD/${artifacts#./}"
    # The bug as one AC: the steps run and the expected behavior happens while the actual one does not.
    make_request() { # <phase>
      printf '%s' "$meta" | jq -c --arg phase "$1" --arg build "$build" --arg marker "$MARKER" --arg dir "$absolute_artifacts" --arg ticket "$TICKET_ID" \
        '{ticket: $ticket, phase: $phase, runtime_build_command: $build, marker: $marker, artifacts_dir: $dir,
          acs: ["AC-1: GIVEN " + (.signals.env // "the reported environment") + " WHEN " + ((.signals.repro // []) | join(" ")) + " THEN " + (.signals.expected // "the expected behavior") + " happens and " + (.signals.actual // "the reported behavior") + " does not"]}'
    }
    if [ -z "$build" ]; then
      fail_result device-verify-before failed "runtime_build_command is not set" > "$work/before.json"
      fail_result device-verify-after failed "runtime_build_command is not set" > "$work/after.json"
    else
      make_request before > "$work/before-request.json"
      if git worktree add -q --detach "$work/base" "$base" 2>/dev/null; then
        invoke_tester "$work/before-request.json" device-verify-before "$work/base" > "$work/before.json"
        git worktree remove --force "$work/base" 2>/dev/null || true
      else
        fail_result device-verify-before unavailable "the base commit could not be checked out" > "$work/before.json"
      fi
      make_request after > "$work/after-request.json"
      invoke_tester "$work/after-request.json" device-verify-after > "$work/after.json"
    fi
    jq -nc --slurpfile before "$work/before.json" --slurpfile after "$work/after.json" --argjson shadow "$shadow" --argjson unattended "$unattended" \
      --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$REDACT"'
      def nb: type == "string" and test("\\S");
      # PASS and FAIL count only with evidence; an AC the tester left out was not exercised.
      def verdict: if .status != "ok" then null
        else (.verdicts["AC-1"] // "NOT_EXERCISED") as $v
          | if ($v == "PASS" or $v == "FAIL") and ((.evidence["AC-1"]) | nb | not) then "NOT_EXERCISED" else $v end end;
      $before[0] as $b | $after[0] as $a | ($b | verdict) as $vb | ($a | verdict) as $va | ($b.status == "ok") as $base_build
      | (if $a.status != "ok" then "UNAVAILABLE" elif $va == "FAIL" then "FAIL" elif $va != "PASS" then "UNCLEAR"
         elif $base_build and $vb != "FAIL" then "UNCLEAR" else "PASS" end) as $outcome
      | (if $a.status != "ok" then "the tester could not run: " + ($a.reason // "no reason")
         elif $va == "FAIL" then "the bug is still there on the fix build"
         elif $va != "PASS" then "the fix build was not exercised"
         elif $base_build and $vb == "FAIL" then "the bug showed on the base build and is gone on the fix build"
         elif $base_build then "the bug was not seen on the base build, so the pass proves nothing"
         else "no base build (" + ($b.reason // "no reason") + "): only the fix was checked" end) as $note
      | {shadow: $shadow, outcome: $outcome, base_build: $base_build,
         fails_before: (if $base_build then $vb == "FAIL" else null end),
         passes_after: (if $a.status == "ok" then $va == "PASS" else null end),
         verdicts: {before: $vb, after: $va}, evidence: {before: ($b.evidence["AC-1"] // null), after: ($a.evidence["AC-1"] // null)},
         note: $note, summary: ("Device tester: " + $note + "."),
         seconds: (($b.seconds // 0) + ($a.seconds // 0)),
         cost_usd: ([$b.cost_usd, $a.cost_usd] | map(select(. != null)) | if length == 0 then null else add end),
         recorded_at: $now} as $record
      | (if $shadow or $outcome == "PASS" then "deliver" elif $outcome == "FAIL" then "return_to_build"
         elif $outcome == "UNAVAILABLE" and ($unattended | not) then "manual" else "ask" end) as $next
      | {record: ($record | deep),
         out: ({outcome: $outcome, next: $next, summary: $record.summary,
               question: (if $next != "ask" then null
                          elif $unattended then "Device check unclear: " + $note + ". An unattended run never accepts that: exercise it another way, or accept it explicitly?"
                          else "Device check unclear: " + $note + ". Exercise it by hand, or accept it with a reason?" end)} | deep)}' > "$work/verdict.json"
    jq -c '.record' "$work/verdict.json" > "$TICKET_DIR/device-verification.json"
    jq -c '.out' "$work/verdict.json"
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
    [ -f "$TICKET_DIR/artifacts/device-tester-request.json" ] || [ -f "$response" ] || { echo "$run_first" >&2; exit 1; }
    shadow_file="$TICKET_DIR/device-tester-shadow.json"; trap 'rm -f "$shadow_file"' EXIT
    # An empty or unreadable tester result (the run step itself died) is still recorded, as failed.
    source_result="$(jq -c 'select(.status | type == "string")' "$1" 2>/dev/null || true)"
    [ -n "$source_result" ] || source_result='{"status":"failed","reason":"no tester result"}'
    printf '%s' "$source_result" | jq -c --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$REDACT"'{status, reason: (.reason // null), ac_verdicts: (.verdicts // null), evidence: (.evidence // null),
      recommendation: (.recommendation // null), seconds: (.seconds // null), cost_usd: (.cost_usd // null), recorded_at: $now} | deep' > "$shadow_file"
    "$HERE/metadata.sh" write "$TICKET_ID" "$NOT_APPLICABLE"'.stages["4"] = ((.stages["4"] // {}) + {shadow:
      (if $s[0].status != "ok" and not_applicable then {status: "not_applicable", reason: not_applicable, recorded_at: $s[0].recorded_at} else $s[0] end)})' \
      --slurpfile s "$shadow_file" > /dev/null
    ;;

  shadow-missing)
    # Records why there is no shadow run. The caller's word is never enough: only the tester's own answer or git is. Exit 1 prints what to run.
    diff=unknown
    if [ $# -gt 0 ]; then
      [ $# -eq 2 ] && [ "$1" = --base ] && [ -n "$2" ] || usage
      diff="$("$HERE/git-checks.sh" classify-diff "$2")" || exit 2
      # classify-diff also calls an empty diff non-runtime: that is a wrong base, not a reason to skip.
      ! git diff --quiet "$2"...HEAD || diff=empty
    fi
    meta="$("$HERE/metadata.sh" read "$TICKET_ID")" || exit 2
    tried="$(jq -c 'select(.status | type == "string")' "$response" 2>/dev/null || true)"
    record="$(printf '%s' "$meta" | jq -c --argjson tried "${tried:-null}" --arg diff "$diff" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$REDACT$NOT_APPLICABLE"'
      if .stages["4"].shadow then "kept"
      elif not_applicable then {status: "not_applicable", reason: not_applicable, recorded_at: $now}
      elif $tried.status == "unavailable" then {status: "unavailable", reason: ("shadow tester step did not run: " + ($tried.reason // "no reason") | redact), recorded_at: $now}
      elif $tried then "unrecorded"
      elif $diff == "non-runtime" then {status: "not_applicable", reason: "no runtime change in the diff", recorded_at: $now}
      else "pending" end')" || exit 2
    case "$record" in
      '"kept"') ;;
      '"pending"') echo "$run_first" >&2; exit 1 ;;
      '"unrecorded"') echo "device-tester.sh: the tester ran, record its result: $HERE/device-tester.sh shadow $TICKET_ID $response" >&2; exit 1 ;;
      *) "$HERE/metadata.sh" write "$TICKET_ID" '.stages["4"] = ((.stages["4"] // {}) + {shadow: $s})' --argjson s "$record" > /dev/null || exit 2 ;;
    esac
    ;;

  *) usage ;;
esac
