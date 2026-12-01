# =====================================================================
# DOER-9: Rust and Swift stacks in the gates (lib/helpers/stack-detect.sh
# detect/missing, and the tool-missing detail of stage-checks.sh pre-review)
# =====================================================================
# Sourced from tests/helpers.sh, so it shares pass/fail/assert_eq and the
# counters. No real cargo, swift or xcodebuild is ever run: every case builds an
# invented layout and a PATH made of the machine's own binaries MINUS the
# toolchain names, plus stubs written for that case, so a result never depends
# on what is installed where the suite runs.
STACK_DETECT_SH="${REPO_ROOT}/lib/helpers/stack-detect.sh"
SD_ROOT="$TMPDIR_TEST/stack-detect"
SD_BASE="$SD_ROOT/base-bin"
mkdir -p "$SD_BASE"
SD_EXCLUDED=" cargo cargo-clippy cargo-fmt swift swift-format swiftformat xcodebuild xcrun "
SD_OLD_IFS="$IFS"; IFS=':'
for sd_dir in $PATH; do
  [ -d "$sd_dir" ] || continue
  for sd_file in "$sd_dir"/*; do
    [ -f "$sd_file" ] && [ -x "$sd_file" ] || continue
    sd_name="${sd_file##*/}"
    case "$SD_EXCLUDED" in *" $sd_name "*) continue ;; esac
    [ -e "$SD_BASE/$sd_name" ] || ln -s "$sd_file" "$SD_BASE/$sd_name"
  done
done
IFS="$SD_OLD_IFS"

SD_CASE=0
sd_new_case() { # sd_new_case: fresh repo dir + stub dir, sets SD_DIR SD_STUBS
  SD_CASE=$((SD_CASE + 1))
  SD_DIR="$SD_ROOT/case$SD_CASE/repo"; SD_STUBS="$SD_ROOT/case$SD_CASE/stubs"
  mkdir -p "$SD_DIR" "$SD_STUBS"
}
sd_stub() { # sd_stub <name> [exit-code]: a tool that does nothing
  printf '#!/bin/sh\nexit %s\n' "${2:-0}" > "$SD_STUBS/$1"; chmod +x "$SD_STUBS/$1"
}
sd_stub_rust() { sd_stub cargo; sd_stub cargo-clippy; sd_stub cargo-fmt; }
sd_stub_xcode() { # sd_stub_xcode <list-json-file> <simctl-json-file> [xcodebuild-exit]
  cat > "$SD_STUBS/xcodebuild" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$SD_STUBS/xcodebuild.log"
[ "${3:-0}" = 0 ] || { echo "xcode-select: error: tool 'xcodebuild' requires Xcode" >&2; exit ${3:-0}; }
cat "$1"
EOF
  cat > "$SD_STUBS/xcrun" <<EOF
#!/bin/sh
cat "$2"
EOF
  chmod +x "$SD_STUBS/xcodebuild" "$SD_STUBS/xcrun"
}
sd_detect() { # sd_detect: run detect in SD_DIR with the case PATH, sets SD_OUT SD_RC
  SD_RC=0
  SD_OUT="$(cd "$SD_DIR" && PATH="$SD_STUBS:$SD_BASE" "$STACK_DETECT_SH" detect 2>/dev/null)" || SD_RC=$?
}
sd_field() { printf '%s' "$SD_OUT" | jq -r "$1"; }

SD_LIST_PROJECT='{"project":{"name":"App","schemes":["App","AppTests"],"targets":["App"]}}'
SD_LIST_WORKSPACE='{"workspace":{"name":"My App","schemes":["My App"]}}'
SD_SIMCTL_ONE='{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-16-0":[{"name":"iPhone Old","isAvailable":false}],"com.apple.CoreSimulator.SimRuntime.iOS-17-0":[{"name":"iPhone 15","isAvailable":true}]}}'
SD_SIMCTL_NONE='{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-17-0":[{"name":"iPhone 15","isAvailable":false}]}}'

bash -n "$STACK_DETECT_SH" 2>/dev/null && pass "stack-detect.sh parses" || fail "stack-detect.sh parses"

# --- Rust ---
sd_new_case; : > "$SD_DIR/Cargo.toml"; sd_stub_rust; sd_detect
assert_eq "stack-detect Rust: exit 0" "0" "$SD_RC"
assert_eq "stack-detect Rust: test command" "cargo test" "$(sd_field .test_command)"
assert_eq "stack-detect Rust: lint command" "cargo clippy -- -D warnings && cargo fmt --check" "$(sd_field .lint_command)"
assert_eq "stack-detect Rust: typecheck command" "cargo check" "$(sd_field .typecheck_command)"
assert_eq "stack-detect Rust: nothing missing, no problems" "[] []" "$(sd_field '[.missing_tools, .problems] | map(tostring) | join(" ")')"

sd_new_case; mkdir "$SD_DIR/src-tauri"; : > "$SD_DIR/src-tauri/Cargo.toml"; sd_stub_rust; sd_detect
assert_eq "stack-detect Tauri: commands run from the repo root" "(cd src-tauri && cargo test)" "$(sd_field .test_command)"
assert_eq "stack-detect Tauri: lint is wrapped as one unit" "(cd src-tauri && cargo clippy -- -D warnings && cargo fmt --check)" "$(sd_field .lint_command)"

sd_new_case; : > "$SD_DIR/Cargo.toml"; mkdir "$SD_DIR/src-tauri"; : > "$SD_DIR/src-tauri/Cargo.toml"; sd_stub_rust; sd_detect
assert_eq "stack-detect Rust at the root plus Tauri: both gates, joined" "cargo check && (cd src-tauri && cargo check)" "$(sd_field .typecheck_command)"

sd_new_case; sd_detect
assert_eq "stack-detect: an empty repo proposes nothing" "null null null" "$(sd_field '[.test_command, .lint_command, .typecheck_command] | map(tostring) | join(" ")')"

# --- SwiftPM ---
sd_new_case; : > "$SD_DIR/Package.swift"; sd_stub swift; sd_stub swift-format; sd_detect
assert_eq "stack-detect SwiftPM: test command" "swift test" "$(sd_field .test_command)"
assert_eq "stack-detect SwiftPM: typecheck is swift build" "swift build" "$(sd_field .typecheck_command)"
assert_eq "stack-detect SwiftPM: swift-format lint is strict so findings fail the gate" "swift-format lint --strict --recursive ." "$(sd_field .lint_command)"

sd_new_case; : > "$SD_DIR/Package.swift"; : > "$SD_DIR/.swiftformat"; sd_stub swift; sd_stub swiftformat; sd_detect
assert_eq "stack-detect SwiftPM: a .swiftformat file switches the lint tool" "swiftformat --lint ." "$(sd_field .lint_command)"
assert_eq "stack-detect SwiftPM: the other lint tool is not required" "[]" "$(sd_field .missing_tools)"

# --- Xcode ---
printf '%s' "$SD_LIST_PROJECT" > "$SD_ROOT/list-project.json"; printf '%s' "$SD_LIST_WORKSPACE" > "$SD_ROOT/list-workspace.json"
printf '%s' "$SD_SIMCTL_ONE" > "$SD_ROOT/simctl-one.json"; printf '%s' "$SD_SIMCTL_NONE" > "$SD_ROOT/simctl-none.json"
printf 'not json at all' > "$SD_ROOT/garbage.json"

sd_new_case; mkdir "$SD_DIR/App.xcodeproj"; sd_stub_xcode "$SD_ROOT/list-project.json" "$SD_ROOT/simctl-one.json"; sd_stub swift-format; sd_detect
assert_eq "stack-detect Xcode: exact test command with the simulator destination" \
  "xcodebuild test -project 'App.xcodeproj' -scheme 'App' -destination 'platform=iOS Simulator,name=iPhone 15'" "$(sd_field .test_command)"
assert_eq "stack-detect Xcode: no typecheck, xcodebuild test already builds" "null" "$(sd_field .typecheck_command)"
assert_eq "stack-detect Xcode: the scheme lookup targets the project" "yes" \
  "$(grep -q -- '-list -json -project App.xcodeproj' "$SD_STUBS/xcodebuild.log" && echo yes || echo no)"

sd_new_case; mkdir "$SD_DIR/My App.xcodeproj" "$SD_DIR/My App.xcworkspace"; sd_stub_xcode "$SD_ROOT/list-workspace.json" "$SD_ROOT/simctl-one.json"; sd_stub swift-format; sd_detect
assert_eq "stack-detect Xcode: the workspace wins over the project and every value is quoted" \
  "xcodebuild test -workspace 'My App.xcworkspace' -scheme 'My App' -destination 'platform=iOS Simulator,name=iPhone 15'" "$(sd_field .test_command)"

sd_new_case; mkdir -p "$SD_DIR/Foo.xcodeproj/project.xcworkspace"; sd_stub_xcode "$SD_ROOT/list-project.json" "$SD_ROOT/simctl-one.json"; sd_detect
assert_eq "stack-detect Xcode: the workspace inside an .xcodeproj is ignored" "-project 'Foo.xcodeproj'" \
  "$(sd_field .test_command | grep -o -- "-project 'Foo.xcodeproj'")"

sd_new_case; mkdir "$SD_DIR/App.xcodeproj"; : > "$SD_DIR/Package.swift"; sd_stub_xcode "$SD_ROOT/list-project.json" "$SD_ROOT/simctl-one.json"; sd_stub swift; sd_stub swift-format; sd_detect
assert_eq "stack-detect: Package.swift beside an .xcodeproj uses SwiftPM" "swift test" "$(sd_field .test_command)"

sd_new_case; mkdir "$SD_DIR/App.xcodeproj"; sd_stub_xcode "$SD_ROOT/list-project.json" "$SD_ROOT/simctl-none.json"; sd_stub swift-format; sd_detect
assert_eq "stack-detect Xcode: no available simulator is not a failure of detect" "0" "$SD_RC"
assert_eq "stack-detect Xcode: no available simulator gives no test command" "null" "$(sd_field .test_command)"
case "$(sd_field '.problems | join(" ")')" in *"no available iOS simulator"*"Components"*) pass "stack-detect Xcode: the problem says how to get a simulator" ;; *) fail "stack-detect Xcode: the problem says how to get a simulator" "$(sd_field .problems)" ;; esac

sd_new_case; mkdir "$SD_DIR/App.xcodeproj"; sd_stub_xcode "$SD_ROOT/garbage.json" "$SD_ROOT/simctl-one.json"; sd_stub swift-format; sd_detect
assert_eq "stack-detect Xcode: non-JSON from xcodebuild gives null, detect still exits 0" "0 null" "$SD_RC $(sd_field .test_command)"

sd_new_case; mkdir "$SD_DIR/App.xcodeproj"; sd_stub_xcode "$SD_ROOT/list-project.json" "$SD_ROOT/simctl-one.json" 1; sd_stub swift-format; sd_detect
assert_eq "stack-detect Xcode: a failing xcodebuild gives null" "null" "$(sd_field .test_command)"
case "$(sd_field '.problems | join(" ")')" in *"requires Xcode"*) pass "stack-detect Xcode: the problem carries the tool's own error line" ;; *) fail "stack-detect Xcode: the problem carries the tool's own error line" "$(sd_field .problems)" ;; esac
case "$(sd_field '.problems | join(" ")')" in *"share a scheme"*|*"share one"*) fail "stack-detect Xcode: a tool failure is not reported as a scheme problem" ;; *) pass "stack-detect Xcode: a tool failure is not reported as a scheme problem" ;; esac

sd_new_case; mkdir "$SD_DIR/App.xcodeproj"; sd_stub swift-format; sd_detect
assert_eq "stack-detect Xcode: no xcodebuild on PATH gives no test command" "null" "$(sd_field .test_command)"
assert_eq "stack-detect Xcode: xcodebuild is listed as missing with a hint" "yes" \
  "$(sd_field '.missing_tools | map(select(.tool == "xcodebuild" and (.hint | length) > 0)) | length > 0' | sed 's/true/yes/;s/false/no/')"
assert_eq "stack-detect Xcode: lint is still proposed without xcodebuild" "swift-format lint --strict --recursive ." "$(sd_field .lint_command)"

# --- missing tools (the tool is simply not in the case PATH) ---
sd_new_case; : > "$SD_DIR/Cargo.toml"; sd_detect
assert_eq "stack-detect Rust without cargo: still proposes the command, it will fail loudly" "cargo test" "$(sd_field .test_command)"
assert_eq "stack-detect Rust without cargo: every Rust tool is missing" "cargo cargo-clippy cargo-fmt" "$(sd_field '.missing_tools | map(.tool) | join(" ")')"
case "$(sd_field '.missing_tools[0].hint')" in *rustup*) pass "stack-detect: the cargo hint names rustup" ;; *) fail "stack-detect: the cargo hint names rustup" ;; esac

sd_new_case; : > "$SD_DIR/Cargo.toml"; sd_stub cargo; sd_stub cargo-fmt; sd_detect
assert_eq "stack-detect Rust: a missing clippy component is reported while cargo is present" "cargo-clippy" "$(sd_field '.missing_tools | map(.tool) | join(" ")')"

sd_new_case; : > "$SD_DIR/Package.swift"; sd_stub swift; sd_detect
assert_eq "stack-detect SwiftPM: a missing swift-format is reported, swift is not" "swift-format" "$(sd_field '.missing_tools | map(.tool) | join(" ")')"

# --- stack-detect.sh missing <command> ---
sd_missing() { # sd_missing <command>: sets SD_OUT SD_RC with the current case stubs
  SD_RC=0; SD_OUT="$(PATH="$SD_STUBS:$SD_BASE" "$STACK_DETECT_SH" missing "$1" 2>/dev/null)" || SD_RC=$?
}
sd_new_case; sd_missing "cargo test"
assert_eq "stack-detect missing: a command with its tool absent exits 1" "1" "$SD_RC"
case "$SD_OUT" in "cargo: "*rustup*) pass "stack-detect missing: prints the tool and its hint" ;; *) fail "stack-detect missing: prints the tool and its hint" "$SD_OUT" ;; esac
sd_new_case; sd_stub swift; sd_missing "swift-format lint --strict --recursive ."
assert_eq "stack-detect missing: swift is never matched inside swift-format" "swift-format" "${SD_OUT%%:*}"
sd_new_case; sd_missing "swift test"
assert_eq "stack-detect missing: swift test with no swift reports swift" "swift" "${SD_OUT%%:*}"
sd_new_case; sd_stub cargo; sd_missing "(cd src-tauri && cargo clippy -- -D warnings && cargo fmt --check)"
assert_eq "stack-detect missing: cargo clippy and cargo fmt map to their own binaries" "cargo-clippy cargo-fmt" "$(printf '%s' "$SD_OUT" | cut -d: -f1 | tr '\n' ' ' | sed 's/ $//')"
sd_new_case; sd_stub_rust; sd_missing "cargo clippy -- -D warnings && cargo fmt --check"
assert_eq "stack-detect missing: everything present exits 0 with no output" "0|" "$SD_RC|$SD_OUT"
sd_new_case; sd_missing "make test"
assert_eq "stack-detect missing: an unknown tool is not this helper's business" "0|" "$SD_RC|$SD_OUT"

# --- stage-checks.sh pre-review names the missing tool ---
SD_REPO="$SD_ROOT/pre-review-repo"
mkdir -p "$SD_REPO"
( cd "$SD_REPO" && git init -q -b main . && git config user.email t@t.t && git config user.name t && printf 'a\n' > f.txt && git add -A && git commit -q --no-verify -m base && git checkout -q -b feature/x \
  && printf 'b\n' > f.txt && git add -A && git commit -q --no-verify -m work )
sd_pre_review() { # sd_pre_review <test> <lint> <typecheck>: sets SD_OUT SD_RC (pre-review of the repo above)
  mkdir -p "$SD_REPO/.doer/tickets/SDT-1"
  jq -n --arg t "$1" --arg l "$2" --arg c "$3" \
    '{test_command:$t,lint_command:$l,typecheck_command:$c,plan:{files:[{path:"f.txt",change:"edit"}]}}' > "$SD_REPO/.doer/tickets/SDT-1/metadata.json"
  SD_RC=0
  SD_OUT="$(cd "$SD_REPO" && PATH="$SD_STUBS:$SD_BASE" "$STAGE_CHECKS_SH" pre-review SDT-1 main 2>/dev/null)" || SD_RC=$?
}
sd_blocker() { printf '%s' "$SD_OUT" | jq -r --arg k "$1" '[.blockers[] | select(.kind == $k) | .detail] | join("|")'; }

sd_new_case; sd_pre_review "cargo test" "true" "true"
assert_eq "pre-review: a missing tool is a BLOCKER (exit 1), never exit 2" "1" "$SD_RC"
case "$(sd_blocker tests)" in "tool missing: cargo: "*) pass "pre-review: the detail says which tool is missing, with its hint" ;; *) fail "pre-review: the detail says which tool is missing, with its hint" "$(sd_blocker tests)" ;; esac

sd_new_case; printf '#!/bin/sh\n[ "$1" = clippy ] && { echo "error: no such command: clippy" >&2; exit 101; }\nexit 0\n' > "$SD_STUBS/cargo"; chmod +x "$SD_STUBS/cargo"; sd_stub cargo-fmt
sd_pre_review "true" "cargo clippy -- -D warnings && cargo fmt --check" "true"
assert_eq "pre-review: a non-127 failure with a missing component is still a BLOCKER" "1" "$SD_RC"
case "$(sd_blocker lint)" in "tool missing: cargo-clippy: "*) pass "pre-review: a missing cargo component is named on any non-zero exit" ;; *) fail "pre-review: a missing cargo component is named on any non-zero exit" "$(sd_blocker lint)" ;; esac

sd_new_case; sd_pre_review "false" "true" "true"
assert_eq "pre-review: a plain failing command keeps the old detail" "test command failed" "$(sd_blocker tests)"
sd_new_case; sd_stub_rust; sd_stub cargo 1; sd_pre_review "cargo test" "true" "true"
assert_eq "pre-review: a failing tool that is present keeps the old detail" "test command failed" "$(sd_blocker tests)"
sd_new_case; sd_pre_review "true" "true" "true"
assert_eq "pre-review: green commands still pass the gate" "0" "$SD_RC"
cd "$REPO_ROOT" || exit 1
