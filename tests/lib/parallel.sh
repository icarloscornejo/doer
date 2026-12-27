# Sourced as the last step of each test file (and by tests/all.sh): runs its sections at the same
# time. A section is a function named sec_*; each one runs in a fresh process, because the lock
# tests compare $$ with a child's $PPID and because a fresh process exposes hidden dependencies.
# Code inside a section is not indented, so heredocs and blame stay as they are. No assert may sit
# outside a section. WK_TEST_JOBS lowers the number of sections at once (default: the cores).
# No trap here: bash keeps one EXIT trap per shell, and the caller's removes TMPDIR_TEST.

run_pool() { # run_pool <file>...: files of the folder of the script that was started
  local tests_dir pool jobs file list line index=0 passed=0 failed=0 counts code seconds name section
  local failed_sections=()
  tests_dir="$(cd "$(dirname "$0")" && pwd)"
  jobs="${WK_TEST_JOBS:-$(getconf _NPROCESSORS_ONLN)}"
  case "$jobs" in
    ''|*[!0-9]*|0*) echo "WK_TEST_JOBS must be a whole number from 1, got '$jobs'" >&2; exit 2 ;;
  esac
  pool="$TMPDIR_TEST/pool"
  mkdir -p "$pool" || exit 2
  : > "$pool/list"
  for file in "$@"; do
    list="$(bash "$tests_dir/$file" --list)" || { echo "cannot list the sections of $file" >&2; exit 2; }
    [ -n "$list" ] || { echo "no sections in $file" >&2; exit 2; }
    while IFS= read -r line; do
      if ! [[ "$line" =~ ^"$file "sec_[a-z0-9_]+$ ]]; then
        echo "bad section line from $file: $line" >&2; exit 2
      fi
      index=$((index + 1))
      printf '%s %s\n' "$index" "$line" >> "$pool/list"
    done <<< "$list"
  done

  # Each job writes its own files and always exits 0, so xargs never stops early.
  xargs -P "$jobs" -n 3 bash -c '
    start=$SECONDS
    bash "$0/$3" "$4" > "$1/$2.out" 2>&1
    code=$?
    echo "$code $((SECONDS - start))" > "$1/$2.code"
  ' "$tests_dir" "$pool" < "$pool/list"

  while read -r index name section; do
    code=1 seconds=0
    [ -f "$pool/$index.code" ] && read -r code seconds < "$pool/$index.code"
    echo "=== $name $section (${seconds}s) ==="
    # Only the last Results line counts and it is dropped: bounded.sh sums every one it sees.
    counts="$(grep -n '^Results: [0-9]* passed, [0-9]* failed' "$pool/$index.out" 2>/dev/null | tail -n 1)"
    if [ -n "$counts" ]; then
      sed "${counts%%:*}d" "$pool/$index.out"
      read -r _ section_passed _ section_failed _ <<< "${counts#*:}"
    else
      cat "$pool/$index.out" 2>/dev/null
      section_passed=0 section_failed=0
    fi
    passed=$((passed + section_passed))
    failed=$((failed + section_failed))
    if [ -z "$counts" ] || [ $((section_passed + section_failed)) -eq 0 ] || { [ "$code" -ne 0 ] && [ "$section_failed" -eq 0 ]; }; then
      echo "FAIL  $name $section -- exit $code, did not finish"
      failed=$((failed + 1))
      failed_sections+=("$name $section")
    elif [ "$section_failed" -gt 0 ]; then
      failed_sections+=("$name $section")
    fi
  done < "$pool/list"

  echo
  for section in ${failed_sections[@]+"${failed_sections[@]}"}; do echo "failed section: $section"; done
  echo "Results: $passed passed, $failed failed"
  [ "$failed" -eq 0 ]
}

section_main() { # section_main [--list | sec_name]: the last line of every test file
  local name
  name="$(basename "$0")"
  unset CLAUDE_CODE_SESSION_ID
  export PYTHONDONTWRITEBYTECODE=1 # no test may write __pycache__ while another copies lib/
  if [ "$PASS" -ne 0 ] || [ "$FAIL" -ne 0 ]; then
    echo "$name: an assert sits outside a sec_ function" >&2; exit 2
  fi
  case "${1:-}" in
    '') run_pool "$name"; exit ;;
    --list) compgen -A function sec_ | sed "s/^/$name /"; exit 0 ;;
    *)
      declare -F "$1" > /dev/null && [[ "$1" == sec_* ]] || { echo "$name: unknown section '$1'" >&2; exit 2; }
      cd "$TMPDIR_TEST" || exit 2 # never the repo, never the folder of another section
      "$1"
      echo
      echo "Results: $PASS passed, $FAIL failed"
      [ "$FAIL" -eq 0 ]
      exit ;;
  esac
}
