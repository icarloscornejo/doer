#!/usr/bin/env bash
# wk plugin: propose the gate commands of a Rust or Swift repo, and name the
# toolchain a command needs. Doer asks the dev for test/lint/typecheck commands
# once; for these stacks it offers the commands below first.

set -eu

usage() {
  cat >&2 <<EOF
Usage: stack-detect.sh detect [<repo-root>]
       stack-detect.sh missing <command>

detect: looks in <repo-root> (default .) and in <repo-root>/src-tauri for
Cargo.toml, Package.swift and an .xcworkspace/.xcodeproj (Xcode only when there
is no Package.swift). Prints one JSON object:
  {"stacks":[{"kind","dir","test_command","lint_command","typecheck_command"}],
   "test_command","lint_command","typecheck_command"   (stacks joined with &&, null when none),
   "missing_tools":[{"tool","hint"}], "problems":["..."]}
Commands run from <repo-root>; a src-tauri stack is wrapped as (cd src-tauri && ...).
A missing tool is listed with its install hint and its command is still proposed,
so the gate fails loudly; an Xcode test command is null when xcodebuild or a
simulator cannot be found, with the reason in problems. Exit 0 unless usage is wrong.

missing: prints "<tool>: <install hint>" for every known tool (cargo, cargo-clippy,
cargo-fmt, swift, swift-format, swiftformat, xcodebuild, xcrun) that the command
uses and that is not on PATH. Exit 1 when any is missing, 0 otherwise.
EOF
  exit 2
}

tool_hint() {
  case "$1" in
    cargo) echo "install Rust with rustup: https://rustup.rs" ;;
    cargo-clippy|cargo-fmt) echo "run: rustup component add clippy rustfmt" ;;
    swift) echo "install Xcode or the Swift toolchain: https://www.swift.org/install" ;;
    swift-format) echo "run: brew install swift-format" ;;
    swiftformat) echo "run: brew install swiftformat" ;;
    xcodebuild|xcrun) echo "install Xcode, then run: xcode-select --install" ;;
    *) echo "install $1" ;;
  esac
}

KNOWN_TOOLS=" cargo cargo-clippy cargo-fmt swift swift-format swiftformat xcodebuild xcrun "

missing_command() {
  local words word tool previous="" seen=" " rc=0
  # set -f: a word such as '*' must not expand against the working directory.
  set -f
  words="$(printf '%s' "$1" | tr '();|&' ' ')"
  for word in $words; do
    case "$previous:$word" in
      cargo:clippy) tool=cargo-clippy ;;
      cargo:fmt) tool=cargo-fmt ;;
      *) tool="$word" ;;
    esac
    previous="$word"
    case "$KNOWN_TOOLS" in *" $tool "*) ;; *) continue ;; esac
    case "$seen" in *" $tool "*) continue ;; esac
    seen="$seen$tool "
    command -v "$tool" >/dev/null 2>&1 && continue
    printf '%s: %s\n' "$tool" "$(tool_hint "$tool")"
    rc=1
  done
  set +f
  return "$rc"
}

STACKS="[]"; MISSING="[]"; PROBLEMS="[]"
ERR_FILE=""

need() { # need <tool>: record it as missing once, return 1 when absent
  command -v "$1" >/dev/null 2>&1 && return 0
  MISSING="$(printf '%s' "$MISSING" | jq -c --arg t "$1" --arg h "$(tool_hint "$1")" \
    'if any(.[]; .tool == $t) then . else . + [{tool: $t, hint: $h}] end')"
  return 1
}
problem() { PROBLEMS="$(printf '%s' "$PROBLEMS" | jq -c --arg p "$1" '. + [$p]')"; }

# add_stack <kind> <dir> <test> <lint> <typecheck>: "" means no command.
add_stack() {
  local wrap_prefix="" wrap_suffix=""
  [ "$2" = "." ] || { wrap_prefix="(cd $2 && "; wrap_suffix=")"; }
  STACKS="$(printf '%s' "$STACKS" | jq -c --arg k "$1" --arg d "$2" --arg p "$wrap_prefix" --arg s "$wrap_suffix" \
    --arg t "$3" --arg l "$4" --arg c "$5" \
    'def w($x): if $x == "" then null else $p + $x + $s end;
     . + [{kind: $k, dir: $d, test_command: w($t), lint_command: w($l), typecheck_command: w($c)}]')"
}

swift_lint_command() { # swift_lint_command <stack dir>: sets LINT_COMMAND, notes the tool it needs
  if [ -e "$1/.swiftformat" ]; then
    need swiftformat || true; LINT_COMMAND="swiftformat --lint ."
  else
    # --strict: without it swift-format exits 0 on findings and the gate never fails.
    need swift-format || true; LINT_COMMAND="swift-format lint --strict --recursive ."
  fi
}

sq() { printf '%s' "$1" | sed "s/'/'\\\\''/g"; } # single-quote body for the shell

xcode_test_command() { # xcode_test_command <stack dir> <container file>: sets TEST_COMMAND, "" when not possible
  local dir="$1" container="$2" flag name scheme device
  TEST_COMMAND=""
  case "$container" in *.xcworkspace) flag=-workspace ;; *) flag=-project ;; esac
  name="${container##*/}"
  if ! need xcodebuild; then
    problem "xcodebuild is not installed, so no scheme can be read: install Xcode"; return 0
  fi
  if ! scheme="$(cd "$dir" && xcodebuild -list -json "$flag" "$name" 2>"$ERR_FILE" \
      | jq -r '(.workspace // .project).schemes[0] // empty' 2>/dev/null)" || [ -z "$scheme" ]; then
    if [ -s "$ERR_FILE" ]; then
      problem "xcodebuild -list failed: $(head -n 1 "$ERR_FILE"); install Xcode and run xcode-select -s <path to Xcode.app>"
    else
      problem "no scheme found in $name: share one in Xcode (Product > Scheme > Manage Schemes)"
    fi
    return 0
  fi
  if ! need xcrun || ! device="$(xcrun simctl list devices available -json 2>/dev/null \
      | jq -r '[.devices[][] | select(.isAvailable != false) | select(.name | test("^(iPhone|iPad)"))][0].name // empty' 2>/dev/null)" \
      || [ -z "$device" ]; then
    problem "no available iOS simulator: install a runtime in Xcode > Settings > Components, then list it with xcrun simctl list devices available"
    return 0
  fi
  TEST_COMMAND="xcodebuild test $flag '$(sq "$name")' -scheme '$(sq "$scheme")' -destination 'platform=iOS Simulator,name=$(sq "$device")'"
}

detect() {
  local root="${1:-.}" dir container
  [ -d "$root" ] || { echo "stack-detect.sh: $root is not a directory" >&2; exit 2; }
  cd "$root"
  ERR_FILE="$(mktemp)"; trap 'rm -f "$ERR_FILE"' EXIT
  for dir in . src-tauri; do
    [ -d "$dir" ] || continue
    if [ -e "$dir/Cargo.toml" ]; then
      need cargo || true; need cargo-clippy || true; need cargo-fmt || true
      add_stack rust "$dir" "cargo test" "cargo clippy -- -D warnings && cargo fmt --check" "cargo check"
    fi
    if [ -e "$dir/Package.swift" ]; then
      need swift || true; swift_lint_command "$dir"
      add_stack swiftpm "$dir" "swift test" "$LINT_COMMAND" "swift build"
    else
      container="$(ls -d "$dir"/*.xcworkspace 2>/dev/null | head -n 1 || true)"
      [ -n "$container" ] || container="$(ls -d "$dir"/*.xcodeproj 2>/dev/null | head -n 1 || true)"
      if [ -n "$container" ]; then
        xcode_test_command "$dir" "$container"
        swift_lint_command "$dir"
        add_stack xcode "$dir" "$TEST_COMMAND" "$LINT_COMMAND" ""
      fi
    fi
  done
  jq -n --argjson stacks "$STACKS" --argjson missing "$MISSING" --argjson problems "$PROBLEMS" \
    'def joined($k): [$stacks[][$k] | select(. != null)] | if length == 0 then null else join(" && ") end;
     {stacks: $stacks, test_command: joined("test_command"), lint_command: joined("lint_command"),
      typecheck_command: joined("typecheck_command"), missing_tools: $missing, problems: $problems}'
}

[ $# -ge 1 ] || usage
case "$1" in
  detect) command -v jq >/dev/null 2>&1 || { echo "stack-detect.sh requires jq" >&2; exit 2; }; detect "${2:-.}" ;;
  missing) [ $# -eq 2 ] || usage; missing_command "$2" ;;
  *) usage ;;
esac
