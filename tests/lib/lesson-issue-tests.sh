# =====================================================================
# DOER-3: Doer's own lessons open an issue on its GitHub repo
# (lib/helpers/lesson-issue.py prepare/send, lessons.sh find)
# =====================================================================
# Sourced from tests/helpers.sh, so it shares pass/fail/assert_eq and the
# counters. The real gh is NEVER called: every case points WK_GH_BIN at a stub
# that logs its arguments and answers from files, and the "gh missing" case
# runs with a PATH that holds only python3. A missing helper just makes the
# assertions fail.
LESSON_ISSUE_PY="${REPO_ROOT}/lib/helpers/lesson-issue.py"
LI_REPO="github.com/icarloscornejo/doer"
LI_STUB="$TMPDIR_TEST/li-fake-gh"
LI_CASE_COUNT=0

cat > "$LI_STUB" <<'LI_STUB_EOF'
#!/usr/bin/env bash
# Fake gh. Behavior comes from FAKE_GH_* variables; every call is logged.
printf '%s\n' "$*" >> "$FAKE_GH_LOG"
env | grep -c '^\(GITHUB_TOKEN\|GH_TOKEN\|GITHUB_ENTERPRISE_TOKEN\|GH_ENTERPRISE_TOKEN\|GH_HOST\)=' >> "$FAKE_GH_ENVLOG"
case "$1 $2" in
  "api user")
    case "$FAKE_GH_MODE" in nologin|offline) echo "gh: not logged in" >&2; exit 1 ;; esac
    if [ "${FAKE_GH_SWITCH:-0}" = "1" ] && [ "$(grep -c '^api user' "$FAKE_GH_LOG")" -gt 1 ]; then echo "bob"; else echo "alice"; fi ;;
  "issue list")
    [ "$FAKE_GH_MODE" = "listfail" ] && { echo "gh: HTTP 502" >&2; exit 1; }
    cat "${FAKE_GH_ISSUES:-/dev/null}" 2>/dev/null || echo "[]" ;;
  "issue create")
    cat > "$FAKE_GH_BODY"
    [ "$FAKE_GH_MODE" = "createfail" ] && { echo "gh: HTTP 500" >&2; exit 1; }
    [ "$FAKE_GH_MODE" = "createtimeout" ] && exec sleep 60
    echo "https://github.com/icarloscornejo/doer/issues/99" ;;
  "issue comment")
    cat > "$FAKE_GH_BODY"
    echo "https://github.com/icarloscornejo/doer/issues/$3#issuecomment-1" ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 2 ;;
esac
LI_STUB_EOF
chmod +x "$LI_STUB"

python3 -c "import ast; ast.parse(open('${LESSON_ISSUE_PY}').read())" 2>/dev/null \
  && pass "lesson-issue.py parses" || fail "lesson-issue.py parses"

li_new_case() { # fresh case dir, empty logs, stub defaults
  LI_CASE_COUNT=$((LI_CASE_COUNT + 1))
  LI_DIR="$TMPDIR_TEST/lesson-issue-case$LI_CASE_COUNT"
  mkdir -p "$LI_DIR"
  : > "$LI_DIR/gh.log"; : > "$LI_DIR/env.log"
  echo "[]" > "$LI_DIR/issues.json"
  LI_MODE="ok"; LI_SWITCH=0; LI_TIMEOUT=""; LI_GH_BIN="$LI_STUB"; LI_SANDBOX_PATH=""
}
li_write_lesson() { # <file> <scope-line> <slug> <stage-line> <what-happened-text> [skill-version]
  local lesson_file="$1" scope_line="$2" slug="$3" stage_line="$4" what_happened="$5" version="${6:-7.3.0}"
  {
    echo "---"
    echo "slug: $slug"
    [ -n "$scope_line" ] && echo "$scope_line"
    [ -n "$stage_line" ] && echo "$stage_line"
    echo "captured_from: ABC-123"
    echo "captured_at: 2026-11-30T10:00:00Z"
    echo "skill_version: \"$version\""
    echo "when_it_applies: Resuming a ticket in the wrapup stage."
    echo "---"
    echo "## What happened"
    printf '%s\n' "$what_happened"
    echo "## Why it matters"
    echo "A resumed wrapup repeated a step."
    echo "## Takeaway"
    echo "Check the saved state before repeating a step."
  } > "$lesson_file"
}
li_run() { # <helper args...>: run the helper against the stub, capture stdout and exit
  LI_OUT="$(
    cd "$LI_DIR" || exit 99
    export FAKE_GH_LOG="$LI_DIR/gh.log" FAKE_GH_ENVLOG="$LI_DIR/env.log" FAKE_GH_MODE="$LI_MODE" \
           FAKE_GH_ISSUES="$LI_DIR/issues.json" FAKE_GH_BODY="$LI_DIR/body.txt" FAKE_GH_SWITCH="$LI_SWITCH"
    export GITHUB_TOKEN=employer-token GH_TOKEN=employer-token GITHUB_ENTERPRISE_TOKEN=x GH_ENTERPRISE_TOKEN=x GH_HOST=ghe.example.com
    [ -n "$LI_TIMEOUT" ] && export WK_LESSON_ISSUE_TIMEOUT="$LI_TIMEOUT"
    if [ -n "$LI_SANDBOX_PATH" ]; then
      WK_GH_BIN="" PATH="$LI_SANDBOX_PATH" "$LI_SANDBOX_PYTHON" "$LESSON_ISSUE_PY" "$@" 2>&1
    else
      WK_GH_BIN="$LI_GH_BIN" python3 "$LESSON_ISSUE_PY" "$@" 2>&1
    fi
  )"
  LI_EXIT=$?
}
li_prepare() { li_run prepare "$LI_DIR/lesson.md" --out "$LI_DIR/prepared.json" "$@"; }
li_field() { printf '%s' "$LI_OUT" | jq -r --arg key "$1" '.[$key] // empty' 2>/dev/null; }
li_calls() { wc -l < "$LI_DIR/gh.log" | tr -d ' '; }
li_rehash() { # <prepared.json>: rewrite its sha256 so a deliberate edit stays hash-valid
  python3 -c '
import hashlib, json, sys
path = sys.argv[1]
doc = json.load(open(path))
doc.pop("sha256", None)
doc["sha256"] = hashlib.sha256(json.dumps(doc, sort_keys=True, ensure_ascii=False).encode("utf-8")).hexdigest()
open(path, "w").write(json.dumps(doc))
' "$1"
}
li_general() { # <what-happened-text> [extra prepare args]: general lesson + prepare
  local text="$1"; shift
  li_write_lesson "$LI_DIR/lesson.md" "scope: general" "resume-repeats-step" "stage: 5" "$text"
  li_prepare "$@"
}

# --- classification: only general lessons go further, version and stage are data ---
li_new_case
li_general "The wrapup ran twice after a resume and wrote the lesson file twice."
assert_eq "lesson-issue: a clean general lesson with no duplicates is an open" "open" "$(li_field action)"
assert_eq "lesson-issue: prepare exits 0" "0" "$LI_EXIT"
assert_eq "lesson-issue: the account is the stub login" "alice" "$(li_field account)"
assert_eq "lesson-issue: title is built from the slug" "Doer lesson: resume-repeats-step" "$(li_field title)"
assert_eq "lesson-issue: sha256 is 64 hex chars" "yes" "$(li_field sha256 | grep -qE '^[0-9a-f]{64}$' && echo yes || echo no)"

li_new_case
li_write_lesson "$LI_DIR/lesson.md" "" "old-style-lesson" "" "No scope line at all, like every lesson saved before."
li_prepare
assert_eq "lesson-issue: a lesson with no scope is a project lesson (skip)" "skip" "$(li_field action)"
assert_eq "lesson-issue: a project lesson makes zero gh calls" "0" "$(li_calls)"
li_new_case
li_write_lesson "$LI_DIR/lesson.md" "scope: project" "repo-specific-thing" "" "About the repo being worked on."
li_prepare
assert_eq "lesson-issue: scope project is a skip" "skip" "$(li_field action)"
assert_eq "lesson-issue: scope project makes zero gh calls" "0" "$(li_calls)"

for bad_case in "slug|scope: general|Bad_Slug|stage: 3|7.3.0" "slug2|scope: general|../escape|stage: 3|7.3.0" \
                "stage|scope: general|ok-slug|stage: 9|7.3.0" "nostage|scope: general|ok-slug||7.3.0" \
                "version|scope: general|ok-slug|stage: 3|7.3.0-rc; rm"; do
  IFS='|' read -r bad_name bad_scope bad_slug bad_stage bad_version <<EOF
$bad_case
EOF
  li_new_case
  li_write_lesson "$LI_DIR/lesson.md" "$bad_scope" "$bad_slug" "$bad_stage" "Plain text." "$bad_version"
  li_prepare
  assert_eq "lesson-issue: bad $bad_name gives skip" "skip" "$(li_field action)"
  assert_eq "lesson-issue: bad $bad_name makes zero gh calls" "0" "$(li_calls)"
done

# --- issue content from an allow-list ---
li_new_case
li_general "The wrapup ran twice after a resume."
li_text="$(li_field text)"
for needle in "## What happened" "## Why it matters" "## Takeaway" "Doer 7.3.0, stage 5" "Lesson id: doer-lesson-resume-repeats-step" "Resuming a ticket in the wrapup stage."; do
  case "$li_text" in *"$needle"*) pass "lesson-issue: text carries '$needle'" ;; *) fail "lesson-issue: text carries '$needle'" ;; esac
done
case "$li_text" in *"ABC-123"*|*"captured_from"*|*"captured_at"*) fail "lesson-issue: text leaks captured_from" ;; *) pass "lesson-issue: text never carries captured_from" ;; esac

# --- privacy gate, one refusal per kind, zero gh calls, reason never echoes the match ---
li_refuse() { # <name> <expected-kind> <leak-needle> <text> [extra prepare args]
  local name="$1" kind="$2" needle="$3" text="$4"; shift 4
  li_new_case
  li_general "$text" "$@"
  assert_eq "lesson-issue privacy: $name is refused" "skip" "$(li_field action)"
  assert_eq "lesson-issue privacy: $name reason is exactly the kind" "privacy: $kind" "$(li_field reason)"
  case "$(li_field reason)" in *"$needle"*) fail "lesson-issue privacy: $name reason leaks the match" ;; *) pass "lesson-issue privacy: $name reason does not echo the match" ;; esac
  assert_eq "lesson-issue privacy: $name makes zero gh calls" "0" "$(li_calls)"
}
li_refuse "fenced code" "code" "secretcall" "$(printf 'Before.\n```\nsecretcall(x)\n```\nAfter.')"
li_refuse "inline code with code characters" "code" "isRetryDisabled" 'It had `if (!isRetryDisabled) onRetry()` in it.'
li_refuse "absolute path" "path" "someone" "It lived in /Users/someone/work/app and failed."
li_refuse "relative multi-segment path" "path" "NetworkClient" "The file app/src/main/NetworkClient was touched."
li_refuse "path with an extension" "path" "settings" "The file config/settings.json was touched."
li_refuse "windows path" "path" "Projects" 'It lived in C:\Projects\App and failed.'
li_refuse "ticket key" "ticket key" "XYZ-77" "It happened on XYZ-77 in the last sprint."
li_refuse "foreign url" "url" "example.org" "See https://example.org/page for details."
li_refuse "hostname" "hostname" "atlassian" "It was posted to acme.atlassian.net yesterday."
li_refuse "deny word" "deny word" "Contoso" "The Contoso app failed twice." --deny contoso
li_refuse "deny word inside the slug" "deny word" "resume-repeats-step" "Plain text." --deny repeats
li_refuse "ticket key inside an allowed url tail" "ticket key" "ABC-123" "See https://github.com/icarloscornejo/doer/issues?q=ABC-123 for it."

li_pass() { # <name> <text> [extra prepare args]
  local name="$1" text="$2"; shift 2
  li_new_case
  li_general "$text" "$@"
  assert_eq "lesson-issue privacy: $name passes" "open" "$(li_field action)"
}
li_pass "a doer command token" "Run /wk:doer again and then /doer status."
li_pass "a plain identifier code span" 'It called `metadata.sh write` twice.'
li_pass "the bare doer repo url" "See https://github.com/icarloscornejo/doer for details."
li_pass "a doer issue url" "See https://github.com/icarloscornejo/doer/issues/12 for details."
li_pass "a doer url ending a sentence" "It is tracked at https://github.com/icarloscornejo/doer."
li_pass "doer and the owner as deny words" "The Doer wrapup ran twice." --deny doer --deny icarloscornejo
for bad_tail in "?x=y" "/tree/x" "-private" "#frag" "/issues/12abc"; do
  li_new_case
  li_general "See https://github.com/icarloscornejo/doer$bad_tail for it."
  assert_eq "lesson-issue privacy: doer url with tail '$bad_tail' is refused" "skip" "$(li_field action)"
done

# --- own login, fixed repo, no env tokens; the list request carries nothing from the lesson ---
li_new_case
li_general "The wrapup ran twice after a resume."
assert_eq "lesson-issue: the stub was the gh that ran (calls logged)" "yes" "$([ "$(li_calls)" -ge 2 ] && echo yes || echo no)"
assert_eq "lesson-issue: no token variable reaches gh" "0" "$(awk '{s += $1} END {print s + 0}' "$LI_DIR/env.log")"
grep -q '^api user --hostname github.com' "$LI_DIR/gh.log" && pass "lesson-issue: gh api user is pinned to github.com" || fail "lesson-issue: gh api user is pinned to github.com"
list_line="$(grep '^issue list' "$LI_DIR/gh.log")"
case "$list_line" in *"-R $LI_REPO"*) pass "lesson-issue: the list call targets the fixed repo" ;; *) fail "lesson-issue: the list call targets the fixed repo" ;; esac
case "$list_line" in *"--state open"*"--limit 1000"*|*"--limit 1000"*"--state open"*) pass "lesson-issue: the list call is open issues, limit 1000" ;; *) fail "lesson-issue: the list call is open issues, limit 1000" "$list_line" ;; esac
case "$list_line" in *resume-repeats-step*|*"--label"*|*"--search"*|*"wrapup"*) fail "lesson-issue: the list call carries no lesson data" "$list_line" ;; *) pass "lesson-issue: the list call carries no slug, label, search or lesson text" ;; esac

# --- dedupe: only a body in the helper's own format counts, matched locally ---
# Pieces of the body prepare writes for li_general's lesson; negatives are made by changing one piece.
LI_CTX='Context: Resuming a ticket in the wrapup stage.'
LI_S1=$'## What happened\nThe wrapup ran twice after a resume.'
LI_S2=$'## Why it matters\nA resumed wrapup repeated a step.'
LI_S3=$'## Takeaway\nCheck the saved state before repeating a step.'
LI_STAMP='Doer 7.3.0, stage 5'
li_marker() { printf 'Lesson id: doer-lesson-%s' "${1:-resume-repeats-step}"; }
li_join() { # blocks joined by one blank line, like the helper does
  local joined="$1"; shift
  local block
  for block in "$@"; do joined+=$'\n\n'"$block"; done
  printf '%s' "$joined"
}
li_final_block() { printf '%s\n%s' "$LI_STAMP" "$(li_marker "${1:-}")"; }
LI_VALID_BODY="$(li_join "$LI_CTX" "$LI_S1" "$LI_S2" "$LI_S3" "$(li_final_block)")"
li_serve() { jq -n --argjson number "$1" --arg body "$2" '[{number: $number, body: $body}]' > "$LI_DIR/issues.json"; }
li_dedupe() { # <name> <expected-action> <body>: the issue list holds one issue (#7) with this body
  li_new_case
  li_serve 7 "$3"
  li_general "The wrapup ran twice after a resume."
  assert_eq "lesson-issue dedupe: $1" "$2" "$(li_field action)"
}
li_roundtrip() { # <name> <lesson text>: the issue the helper would open for this lesson is found again
  li_new_case
  li_general "$2"
  local opened_text; opened_text="$(li_field text)"
  li_serve 7 "$opened_text"
  li_prepare
  assert_eq "lesson-issue dedupe: $1" "comment:7" "$(li_field action):$(li_field number)"
}
li_new_case
li_general "The wrapup ran twice after a resume."
assert_eq "lesson-issue dedupe: the fixture body is exactly what prepare writes" "$LI_VALID_BODY" "$(li_field text)"
li_new_case
li_serve 7 "${LI_VALID_BODY//$'\n'/$'\r\n'}"
li_general "The wrapup ran twice after a resume."
assert_eq "lesson-issue dedupe: an issue with the marker is a comment" "comment" "$(li_field action)"
assert_eq "lesson-issue dedupe: the comment targets that issue (CRLF body)" "7" "$(li_field number)"
case "$(li_field text)" in "Seen again."*"Doer 7.3.0, stage 5"*"Lesson id: doer-lesson-resume-repeats-step"*) pass "lesson-issue dedupe: the comment text carries the version and marker lines" ;; *) fail "lesson-issue dedupe: the comment text carries the version and marker lines" "$(li_field text)" ;; esac
li_new_case
jq -n --arg longer "$(li_join "$LI_CTX" "$LI_S1" "$(li_final_block resume-repeats-step-and-more)")" \
  '[{number: 8, body: $longer}, {number: 9, body: "labelled but no marker"}]' > "$LI_DIR/issues.json"
li_general "The wrapup ran twice after a resume."
assert_eq "lesson-issue dedupe: a longer slug marker and an unmarked issue do not match" "open" "$(li_field action)"
li_new_case
LI_MODE="listfail"
li_general "The wrapup ran twice after a resume."
assert_eq "lesson-issue dedupe: a failing issue list is a skip, never an open" "skip" "$(li_field action)"
assert_eq "lesson-issue dedupe: the stub was reached" "yes" "$([ "$(li_calls)" -ge 2 ] && echo yes || echo no)"
li_new_case
jq -n -c '[range(1000) | {number: ., body: "x"}]' > "$LI_DIR/issues.json"
li_general "The wrapup ran twice after a resume."
assert_eq "lesson-issue dedupe: exactly 1000 open issues is a skip (possibly truncated)" "skip" "$(li_field action)"

# positives: the helper's own body is found again, however the lesson text is shaped
li_dedupe "the helper's own body is a duplicate" "comment" "$LI_VALID_BODY"
li_dedupe "trailing newlines on the issue body do not matter" "comment" "$LI_VALID_BODY"$'\n\n'
li_roundtrip "a section with two paragraphs and a doubled blank line round-trips" $'Para one.\n\n\nPara two.'
li_roundtrip "a section that quotes the marker line as content round-trips" $'Line.\nLesson id: doer-lesson-resume-repeats-step\nmore'
li_roundtrip "an indented heading as the first body line round-trips" $'  ## Notes\nbody'
li_new_case
printf -- '---\nslug: resume-repeats-step\nscope: general\nstage: 5\nskill_version: "7.3.0"\n---\n## Takeaway\nOnly one section.\n' > "$LI_DIR/lesson.md"
li_prepare
li_sparse_text="$(li_field text)"
li_serve 7 "$li_sparse_text"
li_prepare
assert_eq "lesson-issue dedupe: a single section and no context round-trips" "comment:7" "$(li_field action):$(li_field number)"
# negatives: each differs from the helper's format in one piece, so each opens a new issue
li_dedupe "the old shape (intro, marker, more text) is not a duplicate" "open" $'intro\r\nLesson id: doer-lesson-resume-repeats-step\r\nmore'
li_dedupe "a marker alone is not a duplicate" "open" "$(li_marker)"
li_dedupe "a stamp and marker with no section is not a duplicate" "open" "$(li_final_block)"
li_dedupe "text after the marker is not a duplicate" "open" "$LI_VALID_BODY"$'\nextra'
li_dedupe "a second marker line before the final marker is not a duplicate" "open" "$(li_join "$LI_CTX" "$LI_S1" "$LI_S2" "$LI_S3" "$LI_STAMP"$'\n'"$(li_marker)"$'\n'"$(li_marker)")"
li_dedupe "an unknown heading before the first section is not a duplicate" "open" "$(li_join "$LI_CTX" $'## Notes\nx' "$LI_S1" "$LI_S2" "$LI_S3" "$(li_final_block)")"
li_dedupe "an unknown heading line after a paragraph is not a duplicate" "open" "$(li_join "$LI_CTX" "$LI_S1"$'\n## Notes\nmore' "$LI_S2" "$LI_S3" "$(li_final_block)")"
li_dedupe "sections out of order are not a duplicate" "open" "$(li_join "$LI_CTX" "$LI_S2" "$LI_S1" "$LI_S3" "$(li_final_block)")"
li_dedupe "a repeated heading is not a duplicate" "open" "$(li_join "$LI_CTX" "$LI_S1" "$LI_S1" "$LI_S3" "$(li_final_block)")"
# (a heading directly followed by another heading reads as content by design, so the empty section sits last)
li_dedupe "an empty last section is not a duplicate" "open" "$(li_join "$LI_CTX" "$LI_S1" "$LI_S2" '## Takeaway' "$(li_final_block)")"
li_dedupe "a whitespace-only section is not a duplicate" "open" "$(li_join "$LI_CTX" $'## What happened\n   ' "$LI_S2" "$LI_S3" "$(li_final_block)")"
li_dedupe "a Seen again block in front is not a duplicate" "open" $'Seen again.\n\n'"$LI_VALID_BODY"
li_dedupe "an intro paragraph before the first section is not a duplicate" "open" "$(li_join "$LI_CTX" "An intro paragraph." "$LI_S1" "$LI_S2" "$LI_S3" "$(li_final_block)")"
li_dedupe "a context with no blank line after it is not a duplicate" "open" "$(li_join "$LI_CTX"$'\n'"$LI_S1" "$LI_S2" "$LI_S3" "$(li_final_block)")"
li_dedupe "an empty context is not a duplicate" "open" "$(li_join 'Context: ' "$LI_S1" "$LI_S2" "$LI_S3" "$(li_final_block)")"
li_dedupe "a padded context is not a duplicate" "open" "$(li_join 'Context:  Resuming a ticket in the wrapup stage.' "$LI_S1" "$LI_S2" "$LI_S3" "$(li_final_block)")"
li_dedupe "a doubled blank line before the stamp is not a duplicate" "open" "$(li_join "$LI_CTX" "$LI_S1" "$LI_S2" "$LI_S3"$'\n' "$(li_final_block)")"
li_dedupe "a doubled blank line between sections is not a duplicate" "open" "$(li_join "$LI_CTX" "$LI_S1"$'\n' "$LI_S2" "$LI_S3" "$(li_final_block)")"
li_dedupe "an invalid stamp is not a duplicate" "open" "$(li_join "$LI_CTX" "$LI_S1" "$LI_S2" "$LI_S3" $'Doer x, stage 9\n'"$(li_marker)")"
li_dedupe "a padded marker line is not a duplicate" "open" "$LI_VALID_BODY "
li_dedupe "another slug's body is not a duplicate" "open" "$(li_join "$LI_CTX" "$LI_S1" "$LI_S2" "$LI_S3" "$(li_final_block some-other-slug)")"
li_new_case
printf -- '---\nslug: resume-repeats-step\nscope: general\nstage: 5\nskill_version: "7.3.0"\n---\n## What happened\n\n## Why it matters\n   \n## Takeaway\n' > "$LI_DIR/lesson.md"
li_prepare
assert_eq "lesson-issue: a lesson with no section text is a skip" "skip" "$(li_field action)"
case "$(li_field reason)" in *"no sections"*) pass "lesson-issue: the no-sections reason is explicit" ;; *) fail "lesson-issue: the no-sections reason is explicit" "$(li_field reason)" ;; esac
assert_eq "lesson-issue: a lesson with no section text makes zero gh calls" "0" "$(li_calls)"

# --- privacy gate, the 7.22.0 kinds: IP addresses, bare file names, one-slash paths, mentions, key prefixes ---
li_refuse "ipv4" "ip address" "10.20.30.40" "It reached 10.20.30.40 first."
li_refuse "ipv4 with a port" "ip address" "10.0.0.1" "It listened on 10.0.0.1:8080 only."
li_refuse "ipv4 ending a sentence" "ip address" "10.0.0.1" "The host was 10.0.0.1."
li_refuse "ipv6" "ip address" "2001" "It reached 2001:db8::1 first."
li_refuse "ipv6 loopback" "ip address" "::1" "It bound to ::1 only."
li_refuse "ipv6 unspecified" "ip address" "::" "It bound to :: only."
li_refuse "ipv6 mapped in hex" "ip address" "ffff" "It was ::ffff:a00:1 here."
li_refuse "ipv6 prefix" "ip address" "fe80" "The prefix was fe80:: here."
li_refuse "ipv6 before a full stop" "ip address" "2001" "It was 2001:db8::."
li_refuse "ipv6 before a colon" "ip address" "2001" "It was 2001:db8::1: refused."
li_refuse "ipv6 with an ipv4 tail" "ip address" "192.0.2.1" "It was 1:2:3:4:5:6:192.0.2.1 here."
li_refuse "ipv6 glued to a word" "ip address" "2001" "See ip:2001:db8::1 for it."
li_refuse "ipv6 after a host colon" "ip address" "fe80" "See host:fe80::1. then."
li_refuse "ipv6 with eight groups" "ip address" "node:1" "See node:1:2:3:4:5:6:7:8 here."
li_refuse "bare file name" "file name" "config.yml" "Edit config.yml and retry."
li_refuse "file name with a line number" "file name" "config" "It failed in config.yml:12 once."
li_refuse "camel case file name" "file name" "LoginViewModel" "It crashed in LoginViewModel.kt today."
li_refuse "file name in bold" "file name" "config" "It was **config.yml** again."
li_refuse "file name in italics" "file name" "config" "It was _config.yml_ again."
li_refuse "file name after a flag" "file name" "config" "It ran with --file=config.yml here."
li_refuse "dotfile" "file name" "env" "Read the .env first."
li_refuse "dotfile with a suffix" "file name" "local" "Read .env.local first."
li_refuse "gitignore" "file name" "gitignore" "The .gitignore was edited."
li_refuse "dotfile that starts with a digit" "file name" "1password" "The .1password folder was read."
li_refuse "non-ascii dotfile" "file name" "秘密" "The .秘密 file was read."
li_refuse "numeric extension" "file name" "archive" "It wrote archive.001 twice."
li_refuse "numeric extension on a name with a digit" "file name" "part2" "It wrote part2.001 twice."
li_refuse "doer file name with a suffix" "file name" "sh_backup" "It kept metadata.sh_backup around."
li_refuse "doer file name with a numeric extension" "file name" "sh.001" "It kept metadata.sh.001 around."
li_refuse "extension that starts with a digit" "file name" "backup" "It wrote backup.7z today."
li_refuse "gradle file" "file name" "gradle" "It changed build.gradle once."
li_refuse "readme" "file name" "README" "See README.md for it."
li_refuse "duration (accepted false refusal)" "file name" "2.5s" "It took 2.5s to finish."
li_refuse "one-slash path" "path" "src/main" "The code lived in src/main yesterday."
li_refuse "one-slash pair that is not prose" "path" "client/server" "The client/server split failed."
li_refuse "mention" "mention" "someone" "Ask @someone about it."
li_refuse "mention after a full stop" "mention" "alice" "Hola.@alice said so."
li_refuse "team mention" "mention" "org/team" "Ping @org/team please."
li_refuse "email" "mention" "jane" "Mail jane@acme.de about it."
li_refuse "hostname keeps its kind" "hostname" "acme" "See acme.io for it."
li_refuse "ticket key that is not a Doer label" "ticket key" "UTF-9" "It cited UTF-9 there."
# The criterion label is built at run time: the gate's data is a label, and a literal one in a test file reads as a leak.
LI_CRITERION="AC""-1"
li_refuse "real key next to a criterion label" "ticket key" "ABC-9" "The $LI_CRITERION case and ABC-9 both appeared."
li_refuse "criterion label with its own deny word" "deny word" "$LI_CRITERION" "The $LI_CRITERION case failed." --deny "$LI_CRITERION"
li_refuse "OOS label with its own deny word" "deny word" "OOS-2" "The OOS-2 item failed." --deny OOS
li_pass "UTF-8" "The file was UTF-8 encoded."
li_pass "UTF-16" "The file was UTF-16 encoded."
li_pass "UTF-32" "The file was UTF-32 encoded."
li_pass "a criterion label" "The $LI_CRITERION case passed."
li_pass "an out of scope label" "The OOS-2 item passed."
li_pass "a clock time" "It was logged at 12:30:45 today."
li_pass "a stage with a trailing colon" "Stage 3: done."
li_pass "a mac address" "It was aa:bb:cc:dd:ee:ff here."
li_pass "versions" "It moved from v7.3.0 to 7.4.0 there."
li_pass "a five part number" "It was 1.2.3.4.5 there."
li_pass "e.g." "Use a retry, e.g. a backoff."
li_pass "and/or" "Use a retry and/or a backoff."
li_pass "yes/no" "The answer was yes/no."
li_pass "a fraction" "It was 3/5 done."
li_pass "a doer helper file name" "The metadata.sh helper ran twice."
li_pass "a doer python file name" "The lesson-issue.py helper ran twice."
li_pass "a doer doc file name" "Read state.md first."
li_pass "the doer repo as owner/name" "See icarloscornejo/doer for it."
li_pass "a lone at sign" "Meet @ noon."
li_pass "an ellipsis" "It ended... then it stopped."

# --- failures never block, the stub proves what ran ---
for failure_mode in nologin offline; do
  li_new_case; LI_MODE="$failure_mode"
  li_general "The wrapup ran twice after a resume."
  assert_eq "lesson-issue failure: $failure_mode is a skip" "skip" "$(li_field action)"
  assert_eq "lesson-issue failure: $failure_mode exits 0" "0" "$LI_EXIT"
  case "$(li_field reason)" in *"GitHub login or no network"*) pass "lesson-issue failure: $failure_mode reason is explicit" ;; *) fail "lesson-issue failure: $failure_mode reason is explicit" "$(li_field reason)" ;; esac
  assert_eq "lesson-issue failure: $failure_mode reached the stub" "yes" "$([ "$(li_calls)" -ge 1 ] && echo yes || echo no)"
done
li_new_case
li_sandbox="$LI_DIR/onlypython"; mkdir -p "$li_sandbox"
LI_SANDBOX_PYTHON="$(python3 -c 'import sys; print(sys.executable)')"
ln -s "$LI_SANDBOX_PYTHON" "$li_sandbox/python3"
LI_SANDBOX_PATH="$li_sandbox"
li_general "The wrapup ran twice after a resume."
assert_eq "lesson-issue failure: no gh binary at all is a skip" "skip" "$(li_field action)"
assert_eq "lesson-issue failure: no gh binary exits 0" "0" "$LI_EXIT"
assert_eq "lesson-issue failure: no gh binary never reached the stub" "0" "$(li_calls)"
assert_eq "lesson-issue failure: the lesson file is still there" "yes" "$([ -f "$LI_DIR/lesson.md" ] && echo yes || echo no)"

# --- send: the previewed bytes are what is sent, once ---
li_prepare_ready() { li_new_case; li_general "The wrapup ran twice after a resume."; LI_SHA="$(li_field sha256)"; LI_PREP_CALLS="$(li_calls)"; }
li_send() { li_run send "$LI_DIR/prepared.json" --sha "${1:-$LI_SHA}"; }
li_prepare_ready
li_send
case "$LI_OUT" in "opened https://github.com/icarloscornejo/doer/issues/99") pass "lesson-issue send: an unedited document is opened" ;; *) fail "lesson-issue send: an unedited document is opened" "$LI_OUT" ;; esac
assert_eq "lesson-issue send: exactly one issue create" "1" "$(grep -c '^issue create' "$LI_DIR/gh.log")"
create_line="$(grep '^issue create' "$LI_DIR/gh.log")"
case "$create_line" in *"-R $LI_REPO"*"--title Doer lesson: resume-repeats-step"*"--body-file -"*) pass "lesson-issue send: create uses the fixed repo, the title and a body from stdin" ;; *) fail "lesson-issue send: create uses the fixed repo, the title and a body from stdin" "$create_line" ;; esac
case "$create_line" in *"--label"*) fail "lesson-issue send: never passes --label" ;; *) pass "lesson-issue send: never passes --label" ;; esac
jq -j '.text' "$LI_DIR/prepared.json" > "$LI_DIR/preview.txt"
cmp -s "$LI_DIR/preview.txt" "$LI_DIR/body.txt" && pass "lesson-issue send: the body is byte-equal to the previewed text" || fail "lesson-issue send: the body is byte-equal to the previewed text"
li_send
case "$LI_OUT" in "not-opened"*) pass "lesson-issue send: a second send on the same file does not publish" ;; *) fail "lesson-issue send: a second send on the same file does not publish" "$LI_OUT" ;; esac
assert_eq "lesson-issue send: still exactly one create after the second send" "1" "$(grep -c '^issue create' "$LI_DIR/gh.log")"
li_prepare
assert_eq "lesson-issue resume: a finished send comes back as a skip with stored" "skip" "$(li_field action)"
assert_eq "lesson-issue resume: stored holds the final result line" "opened https://github.com/icarloscornejo/doer/issues/99" "$(li_field stored)"

li_prepare_ready
li_send "0000000000000000000000000000000000000000000000000000000000000000"
case "$LI_OUT" in "not-opened"*) pass "lesson-issue send: a wrong --sha is refused" ;; *) fail "lesson-issue send: a wrong --sha is refused" "$LI_OUT" ;; esac
assert_eq "lesson-issue send: a wrong --sha makes zero gh calls" "$LI_PREP_CALLS" "$(li_calls)"
for edit in '.text += " extra"' '.title = "Doer lesson: other"' '.number = 3'; do
  li_prepare_ready
  jq -c "$edit" "$LI_DIR/prepared.json" > "$LI_DIR/edited.json" && mv "$LI_DIR/edited.json" "$LI_DIR/prepared.json"
  li_send
  case "$LI_OUT" in "not-opened"*) pass "lesson-issue send: an edit after the preview ($edit) is refused" ;; *) fail "lesson-issue send: an edit after the preview ($edit) is refused" "$LI_OUT" ;; esac
  assert_eq "lesson-issue send: edit ($edit) makes zero gh calls" "$LI_PREP_CALLS" "$(li_calls)"
done
li_prepare_ready
jq -c '.repo = "someone/else"' "$LI_DIR/prepared.json" > "$LI_DIR/edited.json" && mv "$LI_DIR/edited.json" "$LI_DIR/prepared.json"
li_rehash "$LI_DIR/prepared.json"; li_send "$(jq -r .sha256 "$LI_DIR/prepared.json")"
assert_eq "lesson-issue send: a hash-valid document with another repo makes zero gh calls" "$LI_PREP_CALLS" "$(li_calls)"
li_prepare_ready
jq -c '.action = "skip"' "$LI_DIR/prepared.json" > "$LI_DIR/edited.json" && mv "$LI_DIR/edited.json" "$LI_DIR/prepared.json"
li_rehash "$LI_DIR/prepared.json"; li_send "$(jq -r .sha256 "$LI_DIR/prepared.json")"
assert_eq "lesson-issue send: a skip document sends nothing" "$LI_PREP_CALLS" "$(li_calls)"
li_prepare_ready; LI_SWITCH=1
li_send
case "$LI_OUT" in "not-opened"*) pass "lesson-issue send: an account switched after the preview is refused" ;; *) fail "lesson-issue send: an account switched after the preview is refused" "$LI_OUT" ;; esac
assert_eq "lesson-issue send: a switched account makes only the account lookup" "$((LI_PREP_CALLS + 1))" "$(li_calls)"
assert_eq "lesson-issue send: a switched account never created an issue" "0" "$(grep -c '^issue create' "$LI_DIR/gh.log")"

li_new_case
li_serve 7 "$LI_VALID_BODY"
li_general "The wrapup ran twice after a resume."; LI_SHA="$(li_field sha256)"
li_send
case "$LI_OUT" in "commented https://github.com/icarloscornejo/doer/issues/7#issuecomment-1") pass "lesson-issue send: a comment document comments" ;; *) fail "lesson-issue send: a comment document comments" "$LI_OUT" ;; esac
assert_eq "lesson-issue send: a comment never creates an issue" "0" "$(grep -c '^issue create' "$LI_DIR/gh.log")"
grep -q "^issue comment 7 -R $LI_REPO" "$LI_DIR/gh.log" && pass "lesson-issue send: the comment targets the fixed repo and number" || fail "lesson-issue send: the comment targets the fixed repo and number"

# --- resume: an unconfirmed write is never repeated ---
for write_failure in createtimeout createfail; do
  li_prepare_ready; LI_MODE="$write_failure"; LI_TIMEOUT=3
  li_send
  case "$LI_OUT" in "not-opened: unconfirmed"*) pass "lesson-issue send: $write_failure is reported as unconfirmed" ;; *) fail "lesson-issue send: $write_failure is reported as unconfirmed" "$LI_OUT" ;; esac
  assert_eq "lesson-issue send: $write_failure exits 0" "0" "$LI_EXIT"
  assert_eq "lesson-issue send: $write_failure makes exactly one create" "1" "$(grep -c '^issue create' "$LI_DIR/gh.log")"
  assert_eq "lesson-issue send: $write_failure leaves attempting behind" "attempting" "$(cat "$LI_DIR/prepared.json.result")"
  li_prepare
  assert_eq "lesson-issue resume: $write_failure makes the next prepare a skip" "skip" "$(li_field action)"
  case "$(li_field reason)" in *"not confirmed"*) pass "lesson-issue resume: $write_failure reason says to check the repo" ;; *) fail "lesson-issue resume: $write_failure reason says to check the repo" "$(li_field reason)" ;; esac
  li_send
  assert_eq "lesson-issue send: $write_failure then another send makes no second create" "1" "$(grep -c '^issue create' "$LI_DIR/gh.log")"
done
li_prepare_ready
: > "$LI_DIR/prepared.json.result"
calls_before="$(li_calls)"
li_prepare
assert_eq "lesson-issue resume: an empty .result counts as unconfirmed" "skip" "$(li_field action)"
assert_eq "lesson-issue resume: an empty .result makes no gh call" "$calls_before" "$(li_calls)"

# --- prepare never crashes: odd input is a skip with exit 0, and a stale prepared file is removed ---
li_new_case
printf -- '---\nslug: bad-bytes\nscope: general\nstage: 3\nskill_version: "7.3.0"\n---\n## What happened\n\377\376 bytes\n' > "$LI_DIR/lesson.md"
li_prepare
assert_eq "lesson-issue: a lesson with invalid UTF-8 is a skip, exit 0" "skip:0" "$(li_field action):$LI_EXIT"
li_new_case
li_write_lesson "$LI_DIR/lesson.md" "scope: general" "digit-stage" "stage: $(printf '\302\262')" "Plain."
li_prepare
assert_eq "lesson-issue: a unicode digit as stage is a skip, exit 0" "skip:0" "$(li_field action):$LI_EXIT"
li_new_case
jq -n --arg body "$LI_VALID_BODY" '[{body: $body}]' > "$LI_DIR/issues.json"
li_general "The wrapup ran twice after a resume."
assert_eq "lesson-issue: a malformed issue entry from gh is a skip, exit 0" "skip:0" "$(li_field action):$LI_EXIT"
li_new_case
li_general "The wrapup ran twice after a resume."
li_write_lesson "$LI_DIR/lesson.md" "scope: general" "resume-repeats-step" "stage: 5" "It lived in /Users/someone/app."
li_prepare
assert_eq "lesson-issue: a prepare that skips removes the stale prepared file" "no" "$([ -f "$LI_DIR/prepared.json" ] && echo yes || echo no)"
li_new_case; LI_MODE="ok"
li_general "The wrapup ran twice after a resume."; LI_SHA="$(li_field sha256)"
printf '#!/usr/bin/env bash\ncase "$1 $2" in "api user") echo alice ;; *) cat > /dev/null; echo "warning: something" ;; esac\n' > "$LI_DIR/odd-gh"
chmod +x "$LI_DIR/odd-gh"
LI_GH_BIN="$LI_DIR/odd-gh"
li_run send "$LI_DIR/prepared.json" --sha "$LI_SHA"
case "$LI_OUT" in "not-opened: unconfirmed"*) pass "lesson-issue send: a success exit without the issue URL is unconfirmed" ;; *) fail "lesson-issue send: a success exit without the issue URL is unconfirmed" "$LI_OUT" ;; esac

# --- lessons.sh find: body only, frontmatter excluded (the new scope line must not crowd Stage 1) ---
FIND_DIR="$TMPDIR_TEST/lessons-find"; mkdir -p "$FIND_DIR"
for index in 1 2 3 4 5; do
  printf -- '---\nslug: plain-%s\nscope: project\nskill_version: "7.3.0"\n---\n## What happened\nNothing relevant.\n' "$index" > "$FIND_DIR/a-plain-$index.md"
done
printf -- '---\nslug: real-hit\nscope: general\nskill_version: "7.3.0"\n---\n## What happened\nThe Project plan was wrong.\n' > "$FIND_DIR/z-real-hit.md"
printf -- '---\nslug: old\nskill_version: "7.3.0"\n---\n## What happened\nNo scope line, mentions retry.\n' > "$FIND_DIR/y-old.md"
FIND_OUT="$(WK_LESSONS_DIR="$FIND_DIR" "$LESSONS_SH" find project 2>&1)"
assert_eq "lessons find: a keyword only in the scope line matches nothing, the body hit is returned" "$FIND_DIR/z-real-hit.md" "$FIND_OUT"
assert_eq "lessons find: lessons without scope still match on the body" "$FIND_DIR/y-old.md" "$(WK_LESSONS_DIR="$FIND_DIR" "$LESSONS_SH" find RETRY 2>&1)"
for index in 1 2 3 4 5 6 7; do printf -- '---\nslug: many-%s\n---\n## What happened\nretry again\n' "$index" > "$FIND_DIR/m-many-$index.md"; done
assert_eq "lessons find: at most five files" "5" "$(WK_LESSONS_DIR="$FIND_DIR" "$LESSONS_SH" find retry | wc -l | tr -d ' ')"
FIND_NONE_OUT="$(WK_LESSONS_DIR="$TMPDIR_TEST/no-such-lessons-dir" "$LESSONS_SH" find x 2>&1)"; FIND_NONE_EXIT=$?
assert_eq "lessons find: a missing lessons dir is empty output and exit 0" "0:" "$FIND_NONE_EXIT:$FIND_NONE_OUT"
