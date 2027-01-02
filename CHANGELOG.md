# Changelog

All notable changes to the Doer Work Kit. Follows SemVer. History for 1.x through 6.9.0 is archived at [`docs/CHANGELOG-archive-6x.md`](./docs/CHANGELOG-archive-6x.md).

## 7.45.0

### Added

- **Jira comments can be turned off (DOER-36).** `"jira_comments": false` in `.doer/config.json` or in the global preferences, and Doer posts no comment: a hard stop is only recorded in the ticket, a bugfix spike stays a file. Without the key nothing changes.

### Fixed

- **The device tester is trusted only after it was right about real failures (DOER-36).** `shadow-report.py` also asks for `min_true_fail` (3) reviewed results whose right answer was FAIL and where the tester said FAIL, says how many are missing (`missing_true_fail`) and whether the other checks pass (`met_without_min_true_fail`). A repo that met the rule may stop meeting it; `shadow_exit.min_true_fail: 0` gives the old rule.

## 7.44.1

### Fixed

- **The commits of the stages run the commit hooks of the repo (DOER-35).** `/wk:doer` and `/wk:bugfix` used `--no-verify` until the final squash, and the guard refused a commit without it. Now the guard refuses a commit that skips the hooks (`--no-verify`, `-n`, `core.hooksPath` in the command) in Claude Code, Codex and agy, and says how to commit instead. After each commit the session checks that it exists and fixes what a hook refused. Failing tests that a hook refuses stay staged and go in with the implementation. Only the `[TEMP]` commits of protologs and replay still skip the hooks. In Codex the check of each turn is now `git commit --no-verify --dry-run`. A repo without commit hooks sees no change.

## 7.44.0

### Added

- **Doer installs in Gemini, through the Antigravity CLI `agy` (DOER-33, part 1 of 2).** `agy plugin install` of this repo works, with the guards of `hooks/` run from `hooks.json`, and a ticket starts only on the account login of agy, never on a key billed by use. `plan` and `usage` use the contract's fallbacks. A session that cannot run `ps` no longer treats the locks of other sessions as dead. Nothing changes for a Claude Code session. The real ticket runs in agy are part 2.

## 7.43.0

### Added

- **Doer installs and works in Codex (DOER-32).** A second engine file, `lib/engines/codex.json`, and the manifest `.codex-plugin/plugin.json`; the guards are the same `hooks/hooks.json`. In Codex, `guide` stops on anything but the ChatGPT login (an API key, another model provider), and no plan author is checked. The README says how to install it, trust its hooks and what uses a fallback. Nothing changes for a Claude Code session.

## 7.42.0

### Changed

- **Skills and stages ask for a capability instead of naming a Claude tool or model (DOER-31, part 2 of 2).** They say `cap:ask`, `cap:subagent`, `cap:plan-enter` and the model roles `plan` and `light`, and `engine.py guide`, the first command of every skill, says what those are in the running engine. A test fails when an engine's tool, model or variable name appears outside its engine file. Each `SKILL.md` names the plugin folder once, in its `Doer root:` line. Nothing changes for a Claude Code session.

## 7.41.0

### Added

- **An engine contract, with Claude Code as the first engine that meets it (DOER-31, part 1 of 2).** `lib/engine-contract.md` lists what Doer needs from the program that runs the model and what it does when the engine cannot. `lib/engines/claude.json` holds what is only true of Claude Code, `WK_ENGINE` forces an engine, and `lib/helpers/engine-check <engine>` says per capability whether it is met, met with the fallback or missing. The scripts read the engine file instead of naming Claude Code; the stages and skills follow in part 2. Nothing changes for a Claude Code session.

## 7.40.1

### Fixed

- **A ticket without screens is no longer counted as a device tester that did not run (DOER-30).** With no `runtime_build_command`, or no acceptance criterion that can be seen on a screen (the new `ac.on_screen`), `stages.4.shadow` is `not_applicable` with its reason, and the shadow scorecard leaves it out of every number and says how many there were. A run that is due can no longer be skipped on the session's word: `device-tester.sh shadow-missing` refuses and prints the command to run, unless the tester was started and answered that it cannot run, and `shadow` records nothing when no run was tried. A diff with no runtime change is `not_applicable` too. Older records read as before.

## 7.40.0

### Added

- **A change to the plugin can no longer be merged without a version (DOER-29).** Installed plugins update by version, and DOER-28 was merged under "Unreleased" with the old one, so nobody got it. `tests/skills.sh` now fails when `skills`, `lib`, `hooks` or `commands` change and the version is not above the one on `origin/main`, when the files that carry the version disagree, or when text waits under "Unreleased". The failure names the next version and the files. A change only of tests or docs needs no version.
- Native plan mode for a ticket that runs alone (DOER-28). The run rule `plan_mode: native` now works with `--no-pr` and `unattended: true` in `/wk:doer` (Stage 2) and `/wk:bugfix` (Stage 4): the session calls `EnterPlanMode`, plans itself without an Opus agent, and asks nothing. `stage-checks.sh plan-model` checks that Opus wrote the plan and keeps the approved text in `plan.md`, so a resumed session does not plan again. In auto mode `Bash` may read inside plan mode. The cost record says how the plan was made (`plan.how`, `native` or `agent`) with its tokens and USD. Without the run rule the flow is as before.

## 7.39.1

### Fixed

- **Tickets worked with the 5.6 models have a cost again (DOER-27).** Claude Opus 5.6, Sonnet 5.6, Fable 5.2 and Mythos 5.2 were not in `lib/cost-rates.json`, so their tickets were recorded as `partial` with a total of 0. Rates read from the official page on 2026-12-22. A new model needs its row here before the profiles move to it.
- **Doer and bugfix refuse to build on a plan Opus did not write (DOER-26).** With a plan file, or in bugfix without plan mode, the session's own model wrote the plan, and nothing checked it. Now an Opus agent writes and corrects the plan file, and `stage-checks.sh plan` (doer Stage 2) and `plan-model` (bugfix, before Stage 5) read the session transcripts to see which model made the last write; native plan mode passes when that model wrote the plan in plan mode. The id is recorded as `plan_model`. A transcript that cannot be read stops with the reason. A ticket in flight with a Sonnet plan now stops, and so can one without `cost_sessions` resumed in a new session (only that session is searched). `plan_model: any` in `run-rules.md` turns the check off. Regression and rerun runs now plan with an Opus agent, so they are not comparable with older ones.

## 7.39.0

### Fixed

- **The shadow tester step can no longer be skipped silently (DOER-25).** The entry gate used to skip Stage 4 without looking at the shadow options, so a ticket that went from Stage 3 item 3 to item 4 lost the shadow run. With the skip configured, `device_tester`, `device_tester_shadow`, a `runtime_build_command` and no `stages.4.shadow`, `transition entry` now answers `shadow_pending: true` and skips nothing until the record exists. New `device-tester.sh shadow-missing <ID>` records `unavailable` ("shadow tester step did not run") when the run cannot start, and never overwrites a record. Defaults unchanged: no skip runs Stage 4, a skip without `device_tester` is plain.

### Added

- **The dream writes intake findings (DOER-24).** `dream.py --intake-out FILE` turns each proposal of the night into one finding in the format `drvr intake` reads (title, context, evidence, acceptance criteria with the testing approach line, kind, project, repo, fingerprint, source), built in the new `dream_intake.py` from the closed vocabulary, counts and ticket keys only. The fingerprint names the problem, not the night, so a later night comments on the open ticket. With `--intake-out` the branch is published only with `--branch`; `--dry-run --intake-out` prints the findings and writes nothing. `dream_state.py` gains `emit`, `branch` and `dry_run` on `apply_night`, and its line cap test moves from 399 to 450.

## 7.38.0

### Added

- **Shadow scorecard (DOER-22).** `shadow-report.py [--outcomes FILE] REPO_DIR...` reads the shadow records of every repo it is given (`stages.4.shadow`, and a shadow `device_verification` of a bugfix ticket) and prints per repo and in total: tickets, runtime ACs, PASS, FAIL, NOT_EXERCISED, median time, cost per ticket, false PASS and false FAIL against an outcomes file, and whether the repo's `shadow_exit` thresholds are met.

## 7.37.0

### Added

- **Bugfix Stage 6 calls the device tester (DOER-21).** With `device_tester` set, `device-tester.sh verify` runs the bug as one AC built from the signals, first on the base commit (it must show the bug) then on the fix build (it must not), and stores the redacted `device_verification` in `bugfix.json`. A FAIL returns to Stage 5, an unclear result is a question that an unattended run never self-approves, and `device_tester_shadow: true` records the result and changes nothing for the dev. Replay and protologs cleanups run on every path.

## 7.36.0

### Added

- **Device tester in Stage 4 (DOER-20).** `device_tester` (+ `device_tester_app_config`) runs a tester in place of the dev; its verdicts and the log analyzer's are merged by `device-tester.sh combine` (PASS needs both, a disagreement is one more round then a stop, FAIL from either returns to build). `unattended: true` never accepts a NOT_EXERCISED AC and stops with the question.
- **Shadow mode.** `device_tester_shadow: true` runs the tester after Stage 3 when Stage 4 is skipped by config and records `stages.4.shadow`; nothing blocks. Protologs cleanup runs on every path.
- `preferences.sh get-key`, and `options` prints `device_tester`, `device_tester_shadow` and `unattended`.

## 7.35.0

### Added

- **Plan in a file (DOER-18).** `plan_mode: file` (default for `--no-pr`): Stage 2 writes `plan.md` and crosschecks it instead of plan mode.
- **Small diffs skip the reviewer.** With a clean pre-review and a diff under `review_skip_lines` (40 for `--no-pr`), Stage 3 dispatches none (`stage-checks.sh review-size`).
- **Lessons outside the plugin.** `WK_LESSONS_DIR`, else `wk/lessons` in the Claude config dir (`lessons.sh dir`), so they survive updates. `lessons: skip` asks no lesson question.
- **Hard stops in bugfix.** Stages 5 and 6 run the budget, failure streak, scope, secrets and weakened-test checks on `bugfix.json`.

### Changed

- Less loaded text: the disabled AC reviewer is gone (`ac-graph.py no-review`), the AC chat render and the PR and lesson-issue steps live in files read only when there is a PR, and `bugfix` is split into one file per stage. A `--no-pr` ticket opens no lesson issue.

## 7.34.0

### Added

- **One call per stage change and per gate (DOER-18).** `stage-checks.sh transition <ID> <gate>` runs recheck, budget, credentials, the failure streak and scope, then at most one stop; for `pre-review` it derives the keys from the result itself. `stage-checks.sh options <ID>` resolves the run options.
- **Stage 4 can be off by config.** `skip_stages: [4]` in run rules, `.doer/config.json` or the global preferences (`preferences.sh set-skip-stages 4`): doer never loads the stage, records the skip as `config` or `run-rules` (never `dev`), and `status` says so.
- **One commit message, linted.** With `commit_message: single` (the default for `--no-pr` tickets) Stage 5 drafts one message without asking and `git-ops.sh squash --lint` checks the `KEY: ` prefix, the capital, the 72 character subject, U+2014, co-author and AI attribution.
- **Gate lock and crosscheck spend.** `gate_lock:` in run rules runs the pre-review and exit-gate tests through that command, `pre_review_is_gate: true` runs the suite once. `cost.sh record` adds `crosscheck_usd`, which `max_usd` counts.

### Fixed

- `created_at` is stamped by `metadata.sh init`, and budget reads it with the parser of `cost.sh`, so `+00:00` and fractional seconds no longer switch the timeout off.
- A budget line in run rules that does not parse now warns and is listed in `ignored` instead of silently falling back.

## 7.33.0

### Added

- **The cost record measures time, not only cost (DOER-16).** Each stage and the ticket carry `active_seconds`, `model_seconds`, `tool_seconds` and `waiting_seconds` next to `wall_seconds`, read from the session transcripts (a gap over 5 minutes is waiting). `cost.sh summary` prints them per stage, for example `44 min wall, 31 active (model 12, tools 19)`. A time that cannot be measured is null with `time_reason`, never 0. Running `cost.sh record` again fills them for tickets closed earlier (`lib/state.md` has the write-back).

## 7.32.0

### Added

- **A runner for private rerun sets (DOER-15).** `lib/helpers/rerun.py` (`check`, `run`, `compare`) reruns closed tickets from their parent commits under named harness variants, one change per variant, and writes the results as JSON. Each cell runs headless in a one-commit workspace with no remote, under a sandbox profile, with the hidden tests restored only at scoring time. It records hidden-test passes, cost, rework and a contamination scan, stops on a usage threshold or a budget cap, and `compare` decides each variant as `keep`, `drop` or `not decided` against the noise band. The manifest and the results of a private set stay outside this repo (`docs/regression.md`, "Private sets").

### Changed

- **Stage 3 writes inline and Stage 1 skips the AC reviewer (DOER-15).** A harness ablation reran closed tickets under single-change variants. Two changes were kept: the orchestrator writes the tests and the code itself instead of delegating to test-writer and code-writer sub-agents, and Stage 1 no longer runs the AC reviewer agent (fidelity stays `unreviewed`). Together they cost 24% less on 5 tickets (23.61 to 17.95 USD) with the same green and complete runs and 275 against 276 hidden tests. Caveats: one run per cell and two baselines; the per-ticket noise band that makes only these two variants pass was chosen after seeing the data. The Stage 3 reviewer, the full-suite ritual, the emphasis wording and the three tested additions (final check, visible budget, problem report) did not beat the noise and were not kept.

## 7.31.0

### Fixed

- **jq 1.7.1-apple, the `/usr/bin/jq` of macOS, works again (DOER-17).** `metadata.sh check-required` and `write --require` failed for every stage with "required-fields check could not run": that jq reads `X // [] as $paths` as `X // ([] as $paths | ...)`. `cost.sh sum` did not compile there either (an object value built with `+` needs parentheses). The suite now runs both commands with `/usr/bin/jq` when it exists, and fails on an unparenthesized `// ... as` binding anywhere under `lib/`.

## 7.30.3

### Fixed

- **The final squash runs the repo's commit hooks (DOER-14).** `git-ops.sh squash` no longer commits with `--no-verify`. A single-commit branch is re-created through the hooks too (same message and author, new SHA). When a hook or git refuses the commit, or the run is interrupted, the branch and index go back to where they were (exit 2, backup ref named, files a hook wrote are left in the working tree). Intermediate commits still skip hooks. The no-verify guard allows the documented squash pipe even when the message mentions `git commit`.

## 7.30.2

### Fixed

- **`metadata.sh init` refuses what is not one JSON object (DOER-13).** Empty or blank stdin, an array, a scalar, `null` or several values now exit 1 and create nothing. Before, empty input left a 0-byte metadata file that every later read and write tripped over. `init` and `write` share the same check.

## 7.30.1

### Fixed

- **Required-fields check fails closed (DOER-12).** `metadata.sh write --require` no longer lets the write through when the check cannot run (it exits non-zero, or its result is empty, not JSON or not a single count). `check-required` exits 2 with a message and nothing on stdout in the same cases. A stage and status pair outside the required-fields table (`3`, `1:done`, `3:skipped`) is refused instead of checking nothing, and `--require ''` is a usage error.
- **No more truncating writes.** `metadata.sh write`, with or without `--require`, refuses a transform whose output is empty or not a single JSON object and leaves the file untouched.

## 7.30.0

### Changed

- **Bugfix artifacts folder (DOER-11).** `/wk:bugfix` keeps Charles sessions, screenshots and the spike in `~/Downloads/doer/<KEY>/` instead of one top level folder per ticket in Downloads, and `/wk:replay` looks there too. A ticket already in progress keeps using the `artifacts_dir` stored in its `bugfix.json`, now also for conversion, digest, spike and the folder handed to replay. No new setting.

### Known limits

- Existing folders are not moved. A ticket in progress whose folder was moved by hand still points at the old path.

## 7.29.0

### Added

- **MI session data (DOER-10).** Inside MI 2.0 (`MI_SESSION_DATA` set), `lib/helpers/mi-snapshot.py` writes the whole snapshot of a `/wk:doer` ticket (stages, open question with its answers, cost and budget in USD, recent events, tabs Plan, Crosscheck and Gates) with a temp file and a rename, after every state write, gate run and budget check, and when a question is published. Crosscheck shows the Stage 3 review rounds. Without the variable nothing changes, and a failed snapshot never fails a command.

### Known limits

- Questions asked inside plan mode and the ones `wk:protologs` asks in Stage 4 are not published. Cost is as fresh as the last budget check. `/wk:bugfix` tickets are not covered.

## 7.28.0

### Added

- **The nightly dream runs (DOER-8, part b).** `lib/helpers/dream.py` reads one local day of the personal profile, the transcripts with text on that date and the Doer tickets whose stage 5 closed that day (structural counts only), calls `claude -p` once per unit on a cheap model and once for the organizer, each with no tools, the input on stdin only, `--safe-mode`, a fresh working directory and a scrubbed environment, and hands the validated tallies and statuses to `dream_state.py`, which publishes `dream/YYYY-MM-DD`. A failed, timed out or error call stops the run and nothing is published; a reply outside the closed vocabulary is dropped and counted. `--dry-run` prints the selection and writes nothing.
- **The work profile stays out.** A path with a `.claude-in` component in any letter case, or that resolves into the work profile (even through a link), is refused at every level before it is listed or opened; links, hard links and escapes are skipped and counted. Every temporary file lives in a private directory under the reports directory, whatever `TMPDIR` says. A run takes its lock and checks the night before it reads a transcript, so a rerun, a backfill or a missing parent read nothing.
- **Scheduling.** The README shows a launchd example (02:00) and says the job is not installed by anything here; a failed night is recovered by rerunning its `--date` before the next scheduled run. `docs/dream.md` states the preconditions: `--safe-mode` keeps the managed policy hooks of the personal profile, which the script cannot check, and the day's selected text goes to the inference service under the personal account.

### Known limits

- A ticket is analyzed only on the date its stage 5 closed, and a transcript that spans midnight is one unit per day. A total cost of 10**6 or more is reported as 0 and counted as missing.

## 7.27.0

### Added

- **The state half of the nightly dream (DOER-8, part a).** `lib/helpers/dream_state.py` takes one night (analyzer tallies, organizer statuses, counts, cost) and publishes branch `dream/YYYY-MM-DD` with `dream/learnings.md`, `dream/proposals.md` and a counts-only report. Duplicates are merged per (stage, category), a stale line is replaced with a date and the old one is kept under `## Superseded`, `CONFLICT` marks what could not be settled, and nothing is deleted. A cell seen by 2 or more distinct sources (counted across nights through a private ledger) or with a revert gets three proposals: a test, a mechanical check and a `REVIEW.md` line. `precheck` is read-only and says whether the night exists or what the previous table holds.
- **Nothing a model writes reaches git.** Every committed line is rendered from a template over a closed vocabulary (stages 1 to 5, ten categories, two signals); anything else is dropped and counted, and a line of a previous table that does not parse goes to a private quarantine and is never republished.
- **Git safety.** The commit is built with plumbing only (temporary index, no filters, no hooks, no signing, no inherited `GIT_*`), its parent is always `origin/main` (else `main`), and it never touches the current branch, the index or the working tree.
- A local report per run goes to `wk/dreams` under the personal profile, next to a mode 600 ledger and the quarantine, under a `flock` lock. `docs/dream.md` has the design, the privacy rule and the recovery window: rerun a failed night before the next scheduled run, or it can no longer be recovered.
- The model half (reading transcripts and closed tickets, the `claude -p` calls and the nightly entry point) is the next release.

## 7.26.0

### Added

- **A regression set of past tickets (DOER-7).** `lib/helpers/regression.py` has three subcommands. `freeze` turns closed tickets from repos whose content may be public into cases under `regression/cases/` (base commit, accepted commit, ticket text, criteria, the paths of the accepted tests; the tests themselves are never stored). `run` replays one case or the whole set through the current Doer and scores each on the accepted change's tests, recording status, cost and time. `report` compares two runs side by side, with REGRESSED, FIXED and UNSCORED verdicts, totals, and warnings when the corpus or the scorer differ. `docs/regression.md` documents the three, the command template, and the procedure for removing harness pieces with each new model: remove one at a time and keep a removal only if the mean score over 3 runs does not drop.
- **The agent cannot see the answer.** A case runs in a fresh one-commit repository (no later history, no remote) and a per-case plugin copy without tests, case files or docs, with a scrubbed environment and no token. Scoring happens on a copy where `tests/`, `CHANGELOG.md` and `lib/state.md` are replaced with the accepted commit's, so the agent's own tests and the documentation wording cannot decide the result. `freeze` refuses a case that is vacuous (the accepted test passes on the base), a base run that cannot start, text with a foreign ticket key, a criterion label, a squash-gate marker or a word from the private `deny.txt`.
- **Honest outcomes.** A crash, a timeout, a headless run that never completes Stage 3, a plugin copy that was not the one loaded, or a changed file identical to a plugin file is `error` or `copied` and is never scored as a failing behavior.
- **The frozen set.** 23 cases from two public repos (22 from this one, 1 from Claude-Status-Line), after the checks above refused the rest: commits whose accepted suite does not pass on this machine, commits whose tests do not fail on the base, and text with a private key.

### Changed

- **Deviation from the ticket, recorded as in 7.21.0:** the criterion says isolated worktrees. The runner builds a separate one-commit repository per case instead, because a worktree shares the object database and the accepted commit would stay reachable with `git log --all`.

### Known limits

- Confining the agent process is the operator's job through the required `--agent-cmd` (no default launches a real agent); the doc gives a template and a sandbox example. The agent still runs as the user, scoring runs agent-written code outside that wrapper, and for a Doer case the current plugin may already hold the final state of an old change (an exact copy is caught, a reworded one is not).
- The set is small and mostly Doer cases (the other public repos either track no tests or need an installed dependency tree), runs are not deterministic, and the headless flow of Doer needs one real calibration run before a baseline.

## 7.25.0

### Added

- **Rust and Swift repos get proposed gate commands (DOER-9).** The new `lib/helpers/stack-detect.sh detect [<repo root>]` looks at the root and at `src-tauri` and prints the commands Doer offers before it asks for them (`SKILL.md`, Stage 1 prior work and Stage 3 `missing[]`). Rust (`Cargo.toml`): `cargo test`, `cargo clippy -- -D warnings && cargo fmt --check`, `cargo check`. SwiftPM (`Package.swift`): `swift test`, `swift build`, and `swift-format lint --strict --recursive .` (`swiftformat --lint .` when the repo has a `.swiftformat`). Xcode (an `.xcworkspace` or `.xcodeproj` with no `Package.swift`, the workspace first): `xcodebuild test` with the first scheme from `xcodebuild -list -json` and the first available iPhone or iPad from `xcrun simctl`, every value single-quoted; no typecheck, since `xcodebuild test` builds. A `src-tauri` stack is wrapped as `(cd src-tauri && ...)` and several stacks are joined with `&&`. The output also carries `missing_tools` (tool and install hint) and `problems`.
- **A missing tool is named, never a pass.** When `xcodebuild`, a scheme or a simulator cannot be found, the Xcode `test_command` is `null` and `problems` says why (no simulator: install a runtime in Xcode > Settings > Components). For Rust and Swift a missing tool stays in the proposal so the gate fails loudly. `stack-detect.sh missing <command>` lists the known tools a command uses that are not on PATH, and `stage-checks.sh pre-review` calls it on any non-zero exit, so the BLOCKER detail reads `tool missing: cargo: install Rust with rustup: https://rustup.rs` (a missing `cargo clippy` or `cargo fmt` component does not exit 127). The blocker kind and the streak keys are unchanged.
- **protologs writes and cleans Rust and Swift calls.** Rust: `eprintln!("PROTOLOG - ...")`, or `log::info!` / `tracing::info!` (full path, no import) when the file already references that crate. Swift: `print`, or `Logger().notice(... privacy: .public)` only when the file already calls the os `Logger` (never with `import Logging`). `hooks/protolog-restore.py` knows the four new call prefixes, so the integrity guard and cleanup treat them like the other stacks; FORBIDDEN rule 3 and the "no logging framework" rule name the exceptions.

### Known limits

- Everything here is tested with stubbed tools and invented layouts; this was not run against a real `cargo`, `swift-format` or Xcode. The `xcodebuild -list -json` and `simctl` JSON shapes, `swift-format --strict` exit codes and whether `--recursive .` walks `.build` are assumptions.
- Only the repo root and `src-tauri` are looked at (no Cargo workspace members elsewhere). The first Xcode scheme may have no test action (a Pods scheme); the dev confirms the proposal. `command -v` cannot see a tool that exists but is broken (the Command Line Tools `xcodebuild` shim, rustup's `cargo-clippy` stub without the component): the gate is still a BLOCKER, with the generic detail.
- A `missing[]` command that `detect` returns null for is asked at most once because the rule is written in `03-build.md`, not stored in the ticket.

## 7.24.0

### Added

- **The cost record keeps wall time and transcript paths, and `cost.sh sum` adds them up per product (DOER-6).** `cost.sh record` now returns `wall_seconds` (whole seconds from `created_at` to the stage 5 close, else to the time of the record; `null` when `created_at` is missing, unparseable or later than the end, and for bugfix tickets), `by_stage[N].wall_seconds` (the stage window, never negative) and `sessions[].transcripts` (absolute paths of the main and subagent transcript files read for that session). The new `cost.sh sum [--from YYYY-MM-DD] [--to YYYY-MM-DD] [<repo root>...]` reads the stored `cost` of every closed ticket (`.doer/tickets/*/metadata.json` and `bugfix.json`) of each root and prints one JSON object; it recomputes nothing, so there is no second cost source, price table or transcript parser.
- **Shape of `sum`, stable for scripts** (every key always present; an empty range gives zeros, empty maps and an empty list): `{"from", "to", "repos": [...], "totals": {"tickets", "partial", "unknown", "usd", "input_tokens", "output_tokens", "cache_read_tokens", "cache_creation_tokens", "wall_seconds", "without_wall"}, "by_project": {"<KEY>": {...}}, "by_repo": {"<repo>": {...}}, "unknown_tickets": [{"ticket_id", "repo", "reason"}]}`. Each `by_project` and `by_repo` entry has `tickets`, `partial`, `usd`, the four token counts and `wall_seconds`. `from` and `to` are `null` when not given. Exit 2 only for a bad flag, a date that is not a real calendar day or `--from` after `--to`; everything else exits 0 (no `jq` prints nothing: treat empty output as a failure).
- **Which ticket lands where.** A ticket counts when it is `complete`; its day is the UTC day of `cost.recorded_at` (else `completed_at`), both bounds inclusive. The project is the ticket id without its last `-<digits>`; the repo is the basename of the root's main working tree (a worktree reports its main repo, a non-git root its own directory name). A `known` or `partial` record is summed; a ticket with no record, an `unknown` one, no total or no usable day is listed once in `unknown_tickets` with its reason and adds nothing to the sums.

### Known limits

- `wall_seconds` counts pauses, and the stage windows start at the first session registration, so they do not add up to the ticket's figure. Tickets closed before 7.24.0 and bugfix tickets have no wall time: they are summed with 0 and counted in `totals.without_wall`; their records are not rebuilt.
- A range selects by the close day (`recorded_at`, so a re-record moves a ticket), not by when the work happened. Two different repos with the same basename share one `by_repo` key.
- Nothing dedupes tickets: a directory that holds both `metadata.json` and `bugfix.json`, or the same ticket directory reached through a main checkout and a worktree that both keep it, counts twice. The repo name is the parent of the common git dir, so a submodule or a `--separate-git-dir` repo is not named correctly. A missing root or an unparseable ticket file is skipped without a message, and the totals sum floats in group order (not rounded).

## 7.23.0

### Added

- **A run stops on its own and says why (DOER-5).** `stage-checks.sh` gains six subcommands: `budget`, `streak`, `credentials`, `scope`, `stop` and `recheck`. A ticket has a budget of `max_turns`, `max_usd` and `timeout_minutes`, resolved per key from `run-rules.md` of the ticket, then the `budget` block of `.doer/config.json`, then the built-in 300 turns, 20 USD, 240 minutes. Doer stops (reason `budget`, `repeated-failure`, `credential-missing` or `scope`) when a limit is reached, when the same check fails 3 times in a row (a pass or a different check resets the count; the keys are `plan`, `suite` and `pre-review:<kind>`), when a Jira-tracked ticket lacks its token variable (or `jira_auth_email` on Atlassian Cloud), or when `base...HEAD` holds a file that is not exactly a `plan.files` path. The blocker (reason, check or credential, last error, detail, cost so far) is written to `.stop` in the ticket state with one write and, when Jira is configured, its token is present and the ticket's `source_url` is on that Jira, posted as a Jira comment through `jira.sh comment`. A failed write exits 2 and posts nothing; a failed post still leaves the stop recorded. `recheck` clears a stop whose cause is gone; a bare "ok" only repeats the blocker.
- Tests cover every stop reason with a stubbed cost record and a stubbed Jira helper, and `tests/skills.sh` checks every call site and the resume order.

### Changed

- **The hard stop wins over the Stage 3 escape hatch.** `pre-review` and its check now run at the end of every iteration, with or without a commit, so a check that fails in three consecutive iterations stops the run before the dev is asked to accept residuals; a pre-existing failing check therefore stops the run until it is fixed. The scope clause of `pre-review` is unchanged (an out-of-plan file is still INFO there); the new `scope` check is what stops the run, and `plan.files` must list every path the ticket touches, test files included.
- `_resume.md` registers the cost session after the branch checkout and the lock (it wrote before the lock), then runs `recheck`, `budget` and `credentials`.

### Known limits

- There is no in-session hard limit: Claude Code gives Doer no turn or USD cap it can set from inside a session, so the budget is checked at every stage entry and resume, after each Stage 2 and Stage 3 gate run and after a Stage 4 quick fix, and a stop takes effect at the next check, not mid-request. Stage 5 is checked at its entry and on a resume, not inside it: the squash gate and the closing are not checked, and a wrapup resumed after the timeout stops.
- Turns are main-thread requests counted by `cost.sh record` (sub-agent requests do not count) and USD is the whole-session total, so both are a lower bound whenever the cost record is not `known`: they are listed as unknown, and a lower bound that reaches the limit still stops. The timeout counts from `created_at`, pauses included, so a ticket resumed after a long pause needs a larger `timeout_minutes` in `run-rules.md`.
- The last error is the gate's own message (the helper's blocker `detail`, the `bounded.sh` `fails:` line), not the output of the failed command. A `secrets`, `ac-leak` or `weakened-tests` finding is stored and posted as `withheld: diff text`.
- A ticket whose first Jira fetch failed has no tracker and is not credential-checked (Stage 1 ends the turn before the fetch when the token or `jira_auth_email` is missing, with no state to record it). An imported ticket with no `plan.files` is not scope-checked.

## 7.22.0

### Fixed

- **The lesson issue privacy gate refuses more (DOER-4).** On top of the 7.21.0 rules, `lesson-issue.py` now refuses IP addresses (IPv4, and IPv6 by `::` or 7 or more colons, plus IPv4 tails), bare file names (`config.yml`, `.env`, `archive.001`, also in bold, with a `:12` suffix or after a flag; a file under Doer's own lib, skills or hooks such as `metadata.sh` is still fine as a whole token), one-slash paths (`src/main`; fractions and prose pairs such as `and/or` pass) and @mentions (an email address counts too, since a mention notifies that GitHub user). The reason still names only the kind. `UTF-8`, `UTF-16`, `UTF-32` and Doer's own `AC-n` and `OOS-n` labels are no longer taken for ticket keys, and a `--deny` word still refuses them.
- **A hand-written issue cannot capture reports by copying the marker (DOER-4).** Dedupe now matches only an open issue whose whole body is in the format the helper writes: an optional `Context:` line, the known sections in order (each non-empty, trimmed, one blank line between blocks), then the Doer version and stage line and `Lesson id: doer-lesson-<slug>` as the last line. Extra text, an unknown heading, padding or a marker anywhere else makes it a new issue. A lesson with no section text at all is now skipped ("lesson has no sections"), so the helper never writes a body it could not match; issues 7.21.0 opened from such a lesson, without sections, no longer deduplicate.

### Known limits

- The marker is not authenticated: anyone who reproduces the full structure (Context, sections, version line, marker) with any text in it is still taken for a duplicate, and a "Seen again" comment lands on that issue. What is closed is copying the marker line alone.
- Gate limits and accepted false refusals: a project whose key is `AC` (under 3 characters, so not a deny word) leaks its other `AC-n` keys; every `::` (`Foo::bar`), annotations (`@Test`), `Node.js`, `a.m.`, durations such as `2.5s`, `client/server` and a word glued to the next sentence (`step.Next`) are refused; `plan.md` and `CHANGELOG.md` (only names under Doer's lib, skills and hooks are excused); IPv6 text with neither `::` nor 7 colons and no IPv4 tail is not recognised; names with no extension (`Makefile`), spaced-out forms and look-alike Unicode characters are not recognised; the preview stays the last gate.

## 7.21.0

### Added

- **Lessons about Doer itself open an issue on its GitHub repo (DOER-3).** Wrapup step 2 now classifies every lesson it saves as `scope: general` (about Doer: a stage, a rule, a helper, a skill) or `scope: project` (about the repo being worked on), written in the lesson's frontmatter together with `stage: <1-5>` for a general one. For a general lesson the new `lib/helpers/lesson-issue.py` (`prepare`, `send`) builds an issue from the lesson text, the Doer version and the stage, shows the exact title and text, and posts it to github.com/icarloscornejo/doer only after a yes, with the user's own `gh` login (the token variables `gh` would read from the environment are removed from every call, and the repo is a constant). A project lesson stays in the pool and nothing is sent; lessons saved before this version have no `scope` and count as project lessons.
- **Privacy gate.** The issue is built from the lesson fields only (never `captured_from`). The helper refuses, with a reason that names only the kind, fenced or inline code, file paths, ticket keys, URLs other than the Doer repo, hostnames and the deny words the wrapup passes (git toplevel name, `origin` owner and name, ticket id and project key). Known limits: `UTF-8` and Doer's own numbered criterion labels look like ticket keys and a one-slash path such as `src/main` is not recognised, so the preview stays the last gate.
- **No duplicates, by the marker line instead of a label.** Every issue carries the line `Lesson id: doer-lesson-<slug>`. Before opening, the helper lists the open issues of the repo (one request that carries nothing from the lesson) and, if one has that line, posts a "Seen again" comment on it instead. This changes the ticket's acceptance criterion that asked for a slug label: users without triage rights cannot apply labels, a label cut to 50 characters can collide, and a label request would send the slug before the user agrees, so no label is sent or read (approved by KESTRA). Across machines the dedupe is best effort.
- **Never blocks.** The lesson file is written first. Without a `gh` login, without network, on a duplicate check that cannot finish, or when the user declines, the lesson stays saved and Doer says "issue not opened". A write whose outcome is unknown is never retried: `<prepared>.result` stays `attempting` and a resumed Stage 5 reports it instead of posting twice. `send` refuses a document changed after the preview (`--sha`) or a `gh` account that changed.
- `lessons.sh find <keyword>` replaces the `grep -li ... | head -5` of Stage 1 and leaves the frontmatter out of the match, so the new `scope:` line cannot push real hits out of the first five.

## 7.20.0

### Fixed

- **`metadata.sh write` stamps the close time of every stage from the clock (DOER-1).** `cost.by_stage` was null on many closed tickets because the model wrote each stage's `completed_at` by hand, rounded, date-only or as a placeholder, and `cost.sh record` could not split the sessions by stage. A stage that changes into `complete` or `skipped` (a skipped Stage 4 included) now gets the current UTC time with seconds in the same write, before `--require` validates, whatever the filter passes. A stage that was already closed keeps its value, a typed value on an open or `imported` stage is dropped, and writes that do not touch stages change nothing. Known limit: when RETURN_TO_BUILD closes Stage 3 a second time, Stage 3 keeps its first close time and the second build round counts toward Stage 4. Bugfix files are untouched. A `--require N:<status>` write whose filter leaves the stage open is now refused (it used to pass on a typed time).
- **Old tickets close with a reason instead of a silent gap (DOER-1).** `cost.sh record` now returns a null `by_stage` with the reason `stage <N> is closed without completed_at` when a closed stage has no time (it used to drop the stage without a word), and `cost.sh unknown` and the failure fallback fill `by_stage_reason`. Only the stage closes are checked for order: a first session registered after the first closes no longer gives "timestamps are out of order", the registration is the lower bound of the windows. While the ticket is in progress a missing stage 5 object is implied, so the closing work lands in stage 5.

### Changed

- Rebuilding `by_stage` for tickets that are already closed is not part of this release; it moved to its own ticket.

## 7.19.0

### Added

- **`cost.sh floor <session.jsonl>` measures how much context a session re-sends on every call (DOER-16).** For one main session transcript it prints the number of calls, the average and max context per call, the weighted cost split (cache read, cache write, output and fresh input, weighted by price relative to fresh input), every compaction with its floor (the context of the first call after it), and the ten biggest pieces loaded before the first answer after the last compaction, with estimated tokens. Streaming copies of one message count once, sidechain and synthetic lines are not calls, and only labels and numbers are printed, never message text. Data problems print one line and exit 0. The usage and what to do when the floor grows are documented in the helper header and `lib/state.md`.

## 7.18.0

### Added

- **`--no-pr` for `/wk:doer` and `/wk:bugfix` (DOER-15).** `/wk:doer <ID> --no-pr` marks a ticket whose branch merges straight into the base branch. It is per ticket only (no repo or global default), stored as `no_pr` in `metadata.json` / `bugfix.json` when the ticket is created, and ignored if typed again on a resume. In no-PR mode the wrap-up still drafts three commit messages and squashes to one commit, but it skips template detection, the writer agent and the approval round (`pr_description` is recorded as `"skipped"`), and the closing line says to merge the branch into the base branch and push when the dev approves instead of "open the PR". The kit still never merges or pushes. Without the flag, and for tickets whose metadata has no `no_pr`, the PR flow is unchanged.

### Fixed

- README stated "Plugin version 7.9.0"; it now follows the release version.

## 7.17.1

### Fixed

- **`bounded.sh run` reads ANSI-colored suite output correctly (DOER-14).** A suite that colored its FAIL and Results lines was not recognized by the line anchors, so a run with exit 0 and colored FAIL lines could read `ok` and escape bytes reached the summary and `.doer/bounded-fails.txt`. The helper now strips ANSI escape sequences (CSI including colon sub-parameters, OSC, charset and 2-byte escapes, and any lone ESC) from the output before parsing, redaction and printing, so colored and plain output give the same summary and redaction applies to the stripped text. If the strip step itself fails, the status is `error` and the output is withheld, never `ok`. Documented in the helper's usage text. Out of scope and unchanged: JSON-quoted or spaced keyword=value redaction, the output budget, the call sites and the stage text.

## 7.17.0

### Added

- **`bounded.sh run [--timeout SECONDS] -- <command...>` runs the repo suite and prints a bounded, redacted summary (DOER-13).** The orchestrator's three direct suite runs (Stage 1 prior work, the Stage 3 exit gate, the bugfix full relevant suite) now go through it as `bounded.sh run --timeout 540 -- sh -c '<command>'` instead of reading the raw output. The output has a fixed shape: `status:` (`ok`, `failed`, `timeout`, `error`), exit code, line count, pass and fail counts, a `fails:` line, the last `Results:` lines with their `results total`, every FAIL line with up to 5 non-PASS/FAIL lines after it, and a raw tail. Budget: at most 55 lines plus a FAIL section of 16,000 characters, 27,000 characters in total; when the FAIL section does not fit, the `fails:` line says so and the full redacted list is in `.doer/bounded-fails.txt`. `ok` needs exit 0 and zero FAIL lines; a failure in a shape the helper does not recognize reads `fails: unparsed` with the exit code and a 40-line tail, never green. Exit codes: 0 only for `ok`, 1 otherwise, 2 when it cannot start. The suite runs in its own process group, killed on timeout, INT and TERM but not after a clean run.
- **`02-plan.md` carries the qualification rule and the inventory** for turning a mechanical step into a script: one invocation above 8,000 characters, or 3 or more chained tool calls a script call replaces, plus Bash available to the orchestrator and a cap below the raw output. Result of the inventory: only the three direct suite runs convert; the bugfix check that bug tests fail and regression tests pass, code searches (plan mode forbids Bash) and file reads stay plain tool calls. The Stage 3 `last_green_test_command` stays the raw `metadata.test_command`, never the wrapper.

### Documented limits (approved by the ticket owner)

- Redaction covers values and `KEY=value` texts of `.env*` files anywhere in the worktree (except under `.git`) and environment values of secret-named variables (6 or more characters), applied to the whole line before any cut. Secrets under other names or in other files cannot be detected, and a non-secret value that collides with test text shows as `[REDACTED]`.
- The helper reads and writes only inside the worktree, but the configured test command is the project's own and cannot be sandboxed. SIGKILL of the helper leaves the suite running. The 27,000 budget assumes the Bash tool cuts very large output above it, and the 540 s default assumes the 600000 ms Bash maximum.

## 7.16.1

### Added

- **`cost.sh summary <ID> [--file F]` prints a short text of the stored cost record.** It reads the `cost` already in the ticket metadata (nothing is recomputed, `cost.sh record` and the record shape are unchanged): `status:`, `total:` and one line per stage with USD, inherited and own cache-read tokens in millions with one decimal, and own cache-read USD. A record with `by_stage: null` prints only status and total. A ticket with no cost, an `unknown` record (its reason on one line), a missing file or a file that is not exactly one JSON document prints a single `cost: <reason>` line. It always exits 0, like the other cost subcommands. Documented in `lib/state.md`.

## 7.16.0

### Added

- **The cost record separates the context a session carried in from the ticket's own cost.** Each `cost.by_stage[N]` now carries `requests`, `context_entry`, `context_exit` and `growth_tokens` (context of a request = input + cache read + cache write), `inherited_cache_read_tokens` and `own_cache_read_tokens` (they add up to the stage's `cache_read_tokens`) and `own_cache_read_usd` (own reads priced at the cache-read rate of each event, long-prompt tier included). Each `cost.sessions[]` carries `entry_context_tokens`, the context of the first real main request after the session was registered. The baseline of a request is that entry context, lowered to `min(entry, postTokens)` after a main-thread compaction that came after it; reads above the baseline are the ticket's own. Subagent reads are all own and never count as main requests, a request before a session's registration is inherited, and a stage that two sessions worked reports the sum of their growths with `context_entry` and `context_exit` null. Stage 5 now ends at `stages.5.completed_at` when it parses (the in-run record, where it is still null, is unchanged), so work after close lands in `unassigned_usd`.
- **Post-hoc procedure** (documented in `lib/state.md`): run `cost.sh record` from a scratch directory with a copy of the ticket's metadata and `env -u CLAUDE_CODE_SESSION_ID`, otherwise the invoking session is added to the ticket being measured.
- **Measured on the DOER-10 transcript** (one session that entered the ticket with 279,282 tokens of earlier context): of the 70.7M cache-read tokens in the ticket's stages, 47.2M (67%) were inherited and 23.5M were the ticket's own; priced, the ticket's own cache read is 2.33 USD of the 14.29 USD the record shows. Stage 2 alone: 44.5M read, 32.7M inherited (73%), 11.9M own (1.18 USD of its 6.22 USD). Most of the orchestrator's cache-read cost in that ticket was context inherited from earlier work in the session, not work done in the ticket.

### Documented limits

- The entry context is the first request after `cost.sh enter`, so it includes `SKILL.md` and the first stage file already read, and any work the session did between the `/doer` start and `enter`. A fresh `/doer` run measured 73,632 tokens; a baseline above 92,000 (1.25 times that) is not accepted as fresh.
- After a compaction the baseline falls to `min(entry, postTokens)`; it cannot tell which part of the kept summary came from the inherited context.
- `total_usd` and `sessions[].cost_usd` still count whole sessions; comparisons between runs use the per-stage figures.

## 7.15.0

### Changed

- **The two PR-description writers run on Haiku 5.5.** The writer of `05-wrapup.md` step 6 and the one of the bugfix flow now pass `model: "haiku"` to the Agent tool, on every dispatch of that writer (rewrite rounds included). They are the dispatches that only turn inlined text into text (read budget 0, no code written, no code judged). Every other dispatch is unchanged and inherits the session model: the AC reviewer, test-writer, code-writer, reviewer, fixer, the Stage 4 log-analyzer (mechanical too, but kept on the session model on purpose: its verdict decides whether a fix passes on device), and the protologs and replay agents (they edit code). If the whole inlined prompt would pass 100 KB the instruction is to omit `model` and never trim.
- **Measured before adopting** (controlled A/B, real Agent calls, same prompt, session model Sonnet 5.5 against Haiku 5.5, three runs per arm on three inputs, cost of each subagent transcript priced alone, real model read from the transcript): Haiku was cheaper in all 9 pairings (18 calls). Mean cost per call: 0.0030 against 0.0434 USD (doer ticket), 0.0021 against 0.0291 (a second doer ticket), 0.0036 against 0.0565 (bugfix fixture); a cold prefix 0.0059 against 0.1057, a warm one 0.0013 to 0.0019 against 0.0119 to 0.0148. All 18 outputs passed the mechanical rubric (no internal labels, no em-dash, the five template sections, `vocab-guard.sh`). Per PR description the saving is about 0.01 USD with a warm prefix on Sonnet 5.5 (under 1% of a ticket of 2.5 to 7 USD) and about 0.10 cold (1% to 4% of such a ticket); on a pricier session model it is larger.
- **Every subagent carries about 37.6k fixed tokens.** The first request of a subagent given a 3 KB prompt is 38.6k prompt tokens: the system prompt and tool definitions are charged on every dispatch, whatever the model. That fixed part is what dominates a small dispatch, it counts toward the 100k-token long-prompt threshold of Haiku 5.5, and it is why the writer limit is 100 KB (about 33k tokens, 71k with the overhead) and not larger. It also means the first Haiku dispatch in a ticket is always a cold write (about 0.006) while a session-model dispatch is usually warm after the earlier agents of the ticket.

### Documented limits

- The Stage 4 log-analyzer was evaluated and left out: its input is unbounded (cumulative logs), it cannot run on a real ticket without a device, and the saving does not justify the risk to the verdict.
- The A/B used two real doer tickets and one fixture for the bugfix writer (that ticket went through the doer flow); the rubric is mechanical plus a read of the facts, with no human preference test. On a Spanish input the session model answered in Spanish twice and in English once while Haiku answered in English each time, because the prompt does not fix a language.
- The stage-by-stage comparison with the baseline stays indicative: stage totals are dominated by the orchestrator and tickets are not comparable.

## 7.14.1

### Fixed

- **Compaction cost no longer overestimates long sessions.** A compaction was priced as cold after one fixed threshold (`compaction.cold_after_seconds`, 5 minutes) and always at the 5-minute cache-write rate. Claude Code writes its conversation cache with a 1-hour TTL, so a gap between 5 minutes and 1 hour is still a cache hit, and a truly cold input costs the 1-hour write rate. Now the tier of the cache is read from the previous request of the thread: if it wrote 1-hour tokens (`cache_creation.ephemeral_1h_input_tokens` above zero), the compaction is warm up to `compaction.cold_after_seconds_1h` (3600) and a cold input is priced at `cache_write_1h`; otherwise the 5-minute threshold and the 5-minute write rate apply as before. A gap equal to the threshold is warm. Both values live in `lib/cost-rates.json`; the script still holds no rate and no threshold. A rate table without the new key (or with a non-numeric one) falls back to `cold_after_seconds`, with the 1-hour write rate for a 1-hour tier.
- Measured on session transcripts against Claude Code's own counter read inside the same `cost.sh record` run (computed vs reported): the session that motivated the ticket went from +9.9% to +4.7%; three other sessions with 6 or 7 compactions each stay inside 5% (-4.1% to -0.6% before, -4.3% to -2.1% after). Tickets with no compactions price exactly as before.

### Documented limits

- The tier is inferred from the last eligible assistant line before the boundary, not from the real cache state: a mixed 5-minute and 1-hour write counts as a 1-hour cache, and a previous request that wrote nothing counts as 5-minute. In all 22 compactions of the four calibration sessions the previous request wrote only 1-hour tokens.
- The margins are small (the motivating session stays at about 4.7%, and it keeps growing). The output of the compaction is still `postTokens`; the real output is not recorded, so a session whose compactions summarize much less than `postTokens` can still read high.
- This replaces the "roughly 9%" accuracy note of 7.13.0 for sessions with compactions: the measured error on the four calibration sessions is within 5%.

## 7.14.0

### Added

- **USD per stage in the ticket cost record.** `cost.by_stage[N]` now carries `usd` next to its token counts: the sum of that stage's events priced with the same `event_cost` and the same rate table as `total_usd`, so the long-prompt tier and fast mode apply per event exactly as in the total. Compactions are attributed to the stage whose window holds their timestamp, in a separate `compaction_usd`, so `usd` stays comparable with the tokens. Each stage also lists its own `unpriced_models` (same wording as the top-level list); a stage with an unpriced model still counts its tokens and prices the rest.
- **`unassigned_usd`.** Events and compactions that fall in no stage window (before the earliest session start, with an unparseable timestamp, or after the last closed stage when there is no Stage 5) are reported in a top-level `unassigned_usd` instead of being dropped. The identity is: all stages' `usd` plus `compaction_usd` plus `unassigned_usd` equals `total_usd`.
- **No new failure modes.** Where `by_stage` is `null` it stays `null` with the same `by_stage_reason`, and `unassigned_usd` is `null`. When `total_usd` is `null` but `by_stage` is an object (a registered session without a transcript, an unreadable rate table), the tokens still show and the three new dollar fields are `null`. `total_usd`, `by_model`, `sessions` and `compactions` are computed as before.

### Documented limits

- Events and compactions outside every window count in the top-level `unpriced_models` but in no stage list, so the stage lists combined can be shorter than the top-level one.
- Stage windows and ticket membership are unchanged: sessions are counted whole, and a stage window runs from the earliest registered session start to the stage's `completed_at` (Stage 5 closes at the recording time).

## 7.13.4

### Fixed

- **`git-ops.sh` fails closed.** Same pattern DOER-5 fixed in `git-checks.sh`, in the commands that change or discard work. `restore-phantoms` with an unusable base or any git error computed an empty "intended" list, so every dirty file counted as a phantom and was restored; it now classifies every phantom first (changing nothing), revalidates the clean ones right before a single `git restore`, and exits 2 on any git error. `squash` read a failing `git status` as a clean tree and went ahead; it now exits 2, as it does for an unusable base (before, exit 1), a failing `rev-list`, `stripspace`, `update-ref`, `reset` or `commit` (after the backup ref was printed, the message names it and the rollback). `revert-temp` printed `NONE` and exited 0 when `git log` failed, and aborted a revert the dev had started; it now exits 2 in both cases. `scrub-history` validates its base and refuses on a dirty tree (exit 1, no BACKUP line) before creating the backup ref. Every spot that stays open on purpose carries a `fail-open ok` comment, and a test fails if a new one appears without it.
- **The squash gate can run on a repo that documents the markers.** `.doer-gate-ignore` at the repo root lists, one glob per line, the paths where the marker text is legitimate. The gate reads it from the BASE branch (so a branch cannot exempt its own marker), skips only those paths and still fails on a marker anywhere else; no file means no exemptions. This kit ships its own list (changelog, readme, the two restore hooks, the gate itself, `docs`/`lib`/`skills` markdown and `tests` scripts, never whole directories). The gate and `restore-phantoms` now work from the repo root, so running them from a subdirectory or with `diff.relative` or `GIT_LITERAL_PATHSPECS` set cannot hide a marker.
- Callers now say what each exit means: `scrub-history` exit 1 with no BACKUP line is a dirty-tree refusal (nothing to roll back), exit 2 after a BACKUP line names the ref, and the helper contract test checks it.

### Documented limits

- The branch that introduces `.doer-gate-ignore` does not see it (the gate reads the base), so it still fails the gate once; every branch cut after it is merged passes.
- `git-checks.sh trace` (the repo-wide grep after cleanup) is a different check and is unchanged.

## 7.13.3

### Fixed

- **The cost of a ticket no longer depends on other tools.** 7.13.0 took the dollar figure only from counters the status line and multi-instance persist; on a subscription account the status line writes nothing, so every ticket recorded `unknown`. `cost.sh record` now prices the tokens of the session transcripts (subagents included) with `lib/cost-rates.json`, the only price table: one entry per model and token kind (input, output, cache read, 5m and 1h cache writes), the date the rates were taken (2026-11-03) and their source URL. Models match their key exactly or with a `-YYYYMMDD` suffix. Haiku 5.5 has its long-prompt tier, Opus 5.5, 5 and 4.8 their fast-mode multiplier.
- **Messages count once.** A message logged several times (streaming, retries) counts once at its final usage, and a message copied into a resumed or forked session counts once across all the ticket's registered sessions, attributed to the session registered first.
- **`partial` instead of a wrong or missing number.** A model not in the table, a fast-mode call on a model without a fast multiplier, or a web-search fee is flagged in `unpriced_models`: its tokens are counted, `total_usd` covers the rest, and `status` is `partial`. `unknown` remains for a missing transcript or an unreadable rate table.
- **Compaction is included, as an estimate.** Compaction calls are billed but are not messages in the transcript, which made long sessions come out 3% to 10% low. Each `compact_boundary` is now priced from its `compactMetadata`: `preTokens` as a cache write (a cache read when the previous request of the thread was within `compaction.cold_after_seconds`), output taken as `postTokens`. `total_usd` includes it and `compactions.estimated_usd` shows how much of the total is an estimate.
- The status line and multi-instance counters stay only as an optional cross-check (`reported_usd`); they never decide `total_usd` or `status`. `status` and `list` show the `partial` line with the models that were not priced.

### Documented limits

- Rates are those of the table date; there is no network update. Haiku 5.5 over 100,000 prompt tokens and fast mode use the documented tiers; anything else billed outside token usage (other server tools) is not priced.
- **The compaction part is an estimate and can be off in long sessions.** The real output of a compaction call is not recorded anywhere, so using `postTokens` can undercount sessions with many compactions, and whether a compaction hit the cache is decided only by the time since the previous request. In the other direction it can overestimate: measured against Claude Code's own counter, 14 of 15 calibration sessions were within 2.8% (including one with 7 compactions at -2.32%), but one long session with two compactions (counters read 13.70 at 2026-11-02T22:01:25Z and 19.64 at 2026-11-03T08:16:29Z) came out +9.37% and +8.22%, and an earlier sample of another (22c5a403) showed the opposite, a cold compaction that the counter did charge in full. Treat the total of a session with compactions as accurate to roughly 9%; `compactions.estimated_usd` tells how much of it is an estimate.

## 7.13.2

### Fixed

- **`git-checks.sh squash-gate` no longer fails on a marker the branch did not add.** It searched the whole `git diff`, so an unchanged line containing `PROTOLOG - ` (as context or in a `@@ ... @@ <function context>` hunk header) or a marker the branch removed made it exit 1 with no real trace. It now looks only at added lines and prints `<file>: <line>`.
- **A failed gate stops the flow.** The doer and bugfix instructions now require running `squash-gate` as its own Bash command and stopping on exit 1 or 2 (report to the dev, no squash), even when the match looks like a false positive. `tests/lib/helper-contract.sh` fails if a stage chains the gate with the squash, hides it behind a pipe, or stops saying what exit 2 means.
- **Git checks fail closed.** `diff-files`, `secrets`, `ac-leak`, `squash-gate`, `phantoms`, `classify-diff`, `doer-history`, `temp-rounds`, `trace`, `revert-in-progress`, `stage-checks.sh pre-review` and `git-ops.sh scrub-history` used to hide a git failure (`2>/dev/null`, `|| true`) so an unusable base or a git error read as an empty, clean result (for example `classify-diff` answered `non-runtime` and Stage 4 recommended skipping). They now exit 2. `pre-review` stops with exit 2 on an unusable base instead of reporting a fixable `weakened-tests` BLOCKER. Every parsed diff pins `--no-ext-diff --no-textconv --no-color`, so `color.diff=always` or `diff.external` can no longer blind `ac-leak` or the gate. `base-candidates` and the untracked half of `trace` stay tolerant on purpose (suggestions only; one unreadable file must not make the check unusable).
- **`doer-history` and `scrub-history` listed `.doer` commits from the whole history.** Their revision range sat after `--`, so git read it as a path. The range now comes first.

## 7.13.1

### Fixed

- **The Workspace Guard now works inside a git worktree.** In a linked worktree `.git` is a file, so the hardcoded `mkdir -p .git/info` in `ensure_exclude` failed with `Not a directory` and `/wk:doer` and `/wk:bugfix` could not start. The exclude rule now resolves its file with `git rev-parse --git-path info/exclude` (the shared exclude of the clone), and lives in one place: `session.sh ensure-exclude`, which `workspace-guard.sh` calls instead of keeping its own copy. The squash failure seen in worktrees had the same cause (`.doer/` showed up untracked, so `git-ops.sh squash` refused the dirty tree); `squash` itself needed no change.
- `tests/lib/helper-contract.sh` now fails if any helper script hardcodes `.git/info` again, and `tests/helpers.sh` covers the guard, session marker and squash inside a worktree.

## 7.13.0

### Added

- **Cost per ticket, recorded automatically.** `lib/helpers/cost.sh` (`sample`, `enter`, `record`, `unknown`) tracks the sessions that worked a `/wk:doer` ticket or `/wk:bugfix` run in `cost_sessions`, and the close writes a `cost` record (`known` total in USD, or `unknown` with the reason) plus deduplicated token totals and a per-stage token split. `metadata.sh init --track-cost` registers the first session, every later `metadata.sh write` folds in a sample in the same single write, and `--require 5:complete` now requires a `cost` object. `status` and `list` show it. Dollars come only from counters other tools already persist (status line cache, multi-instance snapshots and daily files); there is no price table.

### Documented limits

- Sessions are counted whole: the figure may include non-ticket work done in them, and a session shared by two tickets counts in each. The record's `scope` says so.
- A session that ended without a later write keeps its last saved value (possibly a bit low). A counter that goes backwards, or a session with no data, makes the record `unknown` instead of a doubtful number.
- Tickets created before 7.13.0 (or without `--track-cost`) record `unknown`. Multi-instance sources exist only on macOS with multi-instance.

## 7.12.0

### Added

- **`git-checks.sh weakened-tests <base>` and a matching `pre-review` check.** "Were tests weakened to pass?" was only a reviewer question. It is now also a deterministic gate: removed or commented-out assertions, newly disabled tests (`@Ignore`, `@Disabled`, `xit(`, `it.skip(`, `XCTSkip`, Swift Testing `.disabled(`), assertions wrapped in a new block comment, and deleted or renamed-away test files are `weakened-tests` BLOCKERs. Moves between files cancel out, `.doer/**` is ignored, a planned `change: delete` exempts a deleted test, and an unusable base is a BLOCKER instead of a clean pass.
- **Justified removals.** A removed assertion is downgraded to INFO only by an entry in `metadata.test_weakening_justifications` (`{path, line_text, reason}`), matched by count. The BLOCKER detail carries the exact `metadata.sh write` command to record it.

### Changed

- **Stage 3 routes `weakened-tests` BLOCKERs fixer first, dev second, and requires a clean `pre-review` on the final HEAD before `3:complete`.** Only the orchestrator records justifications, and `accepted_with_residuals` records final-HEAD BLOCKERs as residuals instead of re-entering the loop.

## 7.11.0

### Added

- **Stage 4 now persists its verification evidence.** `stages.4` on complete carries per-AC `evidence`, `anomalies`, `rationale`, and, when needed, `accepted_not_exercised` and `override`. All text is redacted before it is stored, and reaches the write only through `--slurpfile` from `.doer/tickets/<ID>/stage4-payload.json`. `/doer status` shows a `Verify evidence:` block for a completed Stage 4 (`(none recorded)` for older tickets).

### Changed

- **`metadata.sh write --require 4:complete` and `check-required 4 complete` enforce it.** Evidence is required for every PASS/FAIL AC, `recommendation` and verdicts use a closed vocabulary, every in-scope AC needs a verdict, a non-APPROVE recommendation needs an override reason, and every NOT_EXERCISED AC needs an explicit acceptance with a reason. Malformed fields are reported by path instead of an internal jq failure, and other stages are unaffected.
- **Stage 4 gates NOT_EXERCISED on any path to Finalize**, dry-runs the Finalize filter before cleanup, and ends the turn when asking the dev for an acceptance or override reason (new turn-ending event in `lib/narration.md`). The analyzer receives the cumulative logs of the current run.

## 7.10.1

### Fixed

- **`git-ops.sh squash` now strips any `Co-Authored-By` trailer from the commit message and verifies none survives, instead of committing whatever the model drafted verbatim.** The platform's own attribution guidance nudges the model to append `Co-Authored-By: Claude ...` to every commit, and on a machine where the dev's local rule against that wasn't in effect, a `wk:doer` squash landed a commit carrying it. Both `wk:doer` (`skills/doer/stages/05-wrapup.md`) and `wk:bugfix` (`skills/bugfix/SKILL.md`) route every final squash through this one script, so the fix lives there instead of depending on per-machine config. `squash` now strips a trailer (matching whitespace before the colon too, since git's own trailer parser accepts that) from the drafted message before committing, re-validates the message is non-empty after stripping (before creating the backup ref or resetting, so a message that was only a trailer never leaves the working tree mid-operation), amends a single pre-existing commit that already carries the trailer (announcing a backup ref first, same as a real squash), and re-reads the final commit's message after committing to catch a repo-side `prepare-commit-msg` hook re-injecting the trailer (`--no-verify` does not skip that hook), failing loudly instead of silently letting it through. A base commit with zero commits ahead of it (`COUNT == 0`) is left untouched either way, since it belongs to the base branch, not the ticket.

## 7.10.0

### Changed

- **Every deterministic step that used to live as bash or python prose inside a `SKILL.md` or stage file now lives as a versioned, tested helper under `lib/helpers/`.** The model was re-deriving and retyping the same mechanical transformations on every run (forbidden-vocabulary greps duplicated across three files, the Workspace Guard's setup block copied into every entry point, the AC graph's integrity pass simulated by eye, Stage 3's pre-review checks marked "no LLM" but run by hand, HAR heredocs retyped from scratch), which cost tokens and drifted. `vocab-guard.sh` is now the single implementation of Core Principle 10's forbidden-label regex. `git-checks.sh` covers all read-only git queries used by `wk:doer`, `wk:bugfix`, `wk:protologs`, and `wk:replay` (base-branch candidates, diff files, secret/AC-leak scanning, squash-gate, tag tracing, phantom files, diff classification, temp-commit counts, PR templates). `git-ops.sh` covers the history-rewriting operations (squash, scrub-history, revert-temp with auto-abort on conflict, phantom restore), always writing a `refs/<kind>-backup/...` ref before touching anything. `metadata.sh` gained `write --require <stage>:<status>` (validates the transformed document before the atomic swap, so a stage never closes with missing required fields), `check-required`, `version-check`, `status`, and `list`. `jira.sh` gained `detect-token-env`, `extract-keys`, and `attachments` (builds `bugfix.json`'s `attachments[]` array with the exact persisted shape). `lessons.sh prune` drops stale-MAJOR lesson files from the global pool. `workspace-guard.sh` replaces the inline Workspace Guard bash block copied into every entry point (`acquire`/`acquire --no-lock`/`release`), ending in an `exec` handoff to `session.sh` so `$PPID` identity is preserved. `stage-checks.sh` covers Stage 2's plan validation and Stage 3's pre-review gate. `har.py` owns Charles-to-HAR conversion, HAR entry listing/head/digest/secret-scan, and byte-exact per-language literal splicing (Kotlin/Swift/TypeScript/Python/Go) for `wk:replay`'s network-response technique. `ac-graph.py` runs Stage 1's integrity pass, merge/split/renumber, and the ticket AC correspondence table render, operating on a new `ac-draft.json` scratch file so Stage 1 no longer holds the whole candidate/obligation graph in the model's own working state between Step 5 and the single `metadata.json` write at Step 6.
- **The `.md` files keep every ounce of judgment prose** (what to ask, how to narrate, what the dev decides) and only delegate the mechanical part to these helpers; none of the doer/bugfix/replay/protologs skill contracts changed in substance.

### Changed (behavior)

- **The `wk:protologs` commit guard now also denies deleted lines, symmetric with `wk:replay`'s guard.** The previous regex-based check only anchored the start of a line, so `println("PROTOLOG - x"); updateBusinessState()` (real logic glued after the log call on the same physical line) passed the guard despite being explicitly forbidden by the skill; it also never caught a real code line silently deleted alongside a PROTOLOG line. The new `hooks/protolog-restore.py` (mirroring `hooks/replay-restore.py`) uses a balanced-paren, string-state scanner to find the log call's real closing paren before deciding whether anything non-whitespace follows it, and compares stripped-post against stripped-parent byte for byte, so both the glued-logic case and a deleted business line are now caught (`[Check B]` and `[Check A]` respectively) instead of silently passing or being silently cleaned up.

### Added

- `tests/helpers.sh` grew from 4 to 232 assertions, covering every new and extended helper (`vocab-guard.sh`, `git-checks.sh`, `git-ops.sh`, `metadata.sh`, `jira.sh`, `lessons.sh`, `workspace-guard.sh`, `stage-checks.sh`, `har.py`, `ac-graph.py`).
- `tests/hooks.sh` grew to 50 assertions, adding full `protolog-restore.py` coverage (all call-prefix shapes, `.also{}` variants, the trailing-semicolon allowance, the glued-logic rejection, round-2 semantics across successive PROTOLOG rounds, CRLF and missing-trailing-newline handling).
- `tests/lib/helper-contract.sh` (new, wired into `tests/skills.sh`): verifies every helper subcommand is actually invoked from either `skills/`/`lib/` prose or composed internally by another helper, and that no raw pre-refactor mechanical pattern (`git filter-branch -f --index-filter`, `git reset --soft`, a bare `makehar` invocation, etc.) is still sitting in `skills/*.md` prose.

## 7.9.0

### Added

- **`wk:doer` Stage 1 now shows a ticket AC correspondence table whenever the ticket brought its own ACs.** The dev previously had to ask by hand which generated `AC-N` matched which original ticket AC. `01-ac.md` Step 5 now records `origins` (the exact ticket bullet and section it came from) on every parsed obligation, and Step 5.5's reviewer returns a per-obligation `fidelity` verdict (`match | partial | diverges`) measuring how faithfully the landed AC restates it, grouping per the distinctness rule never counted against fidelity. Every Present in Step 5.5 (normal, post-edit-cap, self-review-failure fallback, and a resumed Stage 1) renders a `Ticket AC correspondence` table when `intake.raw_acs != "derive"`, one row per original bullet, showing where it landed (`AC-N`/`OOS-N`/`Q-N`) and its fidelity. Any row needing attention (`partial`, `diverges`, `unreviewed`, or a ticket AC that landed outside `in_scope`) triggers a dev-facing choice: re-run self-review on the current draft, edit by hand, or approve as is, instead of silently letting a mismatch through.
- A `fidelity` verdict is tied to the exact AC text the reviewer saw: any later merge, split, structural fix, or dev edit resets it to `unreviewed` rather than carrying a stale verdict forward. A `source_map` row can also gain a new `O-N` after Step 5 (an obligation the self-review or a dev edit surfaces from Scope/Description), tracked via `added_by` so the table never misattributes a dev's own addition as a ticket quote.
- `tests/lib/skill-contract.sh` and `tests/skills.sh` gain coverage for `origins`, `fidelity`, the correspondence table's `raw_acs != "derive"` gate, and the edit-cap interaction (never auto-advances with attention pending).

### Fixed

- **`tests/lib/skill-contract.sh` had gone stale against 7.8.2's own render contract change.** 7.8.2 replaced the U+00A0-indent chat render contract with ASCII markdown sub-bullets, but the checker (and two `tests/skills.sh` mutators) still asserted the old U+00A0 wording, five checks failing outright. Both are now rewritten against the current contract text.

## 7.8.2

### Changed

- **`wk:doer` Stage 1's AC chat render switched from a U+00A0 (non-breaking space) indent to plain ASCII markdown sub-bullets.** The U+00A0 approach from 7.8.1 was unreliable in practice: the model would emit the literal `&nbsp;` entity instead of the raw byte, since both collapse to the same visual concept during generation, silently breaking the render contract. Each GIVEN/WHEN/THEN clause is now its own markdown sub-bullet (plain ASCII hyphen-space), which needs no invisible character and avoids the ASCII-space collapse chat clients apply to a plain-space indent.

## 7.8.1

### Changed

- **`wk:doer` Stage 1 now renders each AC in chat with a fixed, legible layout instead of a run-on paragraph.** `01-ac.md` previously only said "one Given/When/Then per candidate" with no render contract, so the label, GIVEN, WHEN, and THEN routinely came out as a single wrapped block, separated by commas, exactly at the moment the dev has to read closely to approve or request edits. Step 5 now specifies a chat render contract: the `AC-N` label is always bold, even on the trivial-cosmetic escape hatch; each clause sits on its own line, indented with exactly three U+00A0 (non-breaking space) characters. Plain ASCII spaces were rejected (they collapse in chat rendering), as was the `&nbsp;` HTML entity (renders literally instead of producing a space), a blockquote (renders in italics in at least one chat client), and a fenced code block (kills the bold label), all confirmed against a real chat client through live trial and error before landing on the U+00A0 approach. This is a chat presentation contract only: the persisted `metadata.ac.in_scope` strings that downstream gates read (`02-plan.md`, `03-build.md`, `04-verify.md`, the `05-wrapup.md` PR-writer projection) stay the existing flat, single-line form, no bold markers, no line breaks, no U+00A0. Step 5.5 now states explicitly that every presentation and re-presentation path in that step (the normal post-self-review Present, the final presentation after the edit cap, the raw fallback on self-review failure, and a resumed Stage 1 re-entering via `_resume.md`) uses the same Step 5 renderer, so none of those paths can drift into its own layout.
- `tests/lib/skill-contract.sh` and `tests/skills.sh` gain coverage for the new render contract, following the same "a contract nobody tests is a contract nobody notices going dead" lesson `7.7.0` applied to hooks. The three-U+00A0 indent is checked with a Python codepoint assertion, not `grep -P` (unavailable on macOS's BSD grep) and not a plain text match (which a plain-space or `&nbsp;` stand-in would pass while failing the actual contract). Three new mutation fixtures assert the checker rejects a dropped bold-label rule, clauses collapsed back onto one line, and the U+00A0 indent silently swapped for ASCII spaces.

## 7.8.0

### Changed

- **`wk:doer` Stage 1 no longer restates the ticket into 3-7 ACs; it consolidates it, with a criterion instead of a number.** `01-ac.md`'s AC bullet said "restate `raw_acs` as Given/When/Then" with a `3-7` count, which pushed one AC per ticket bullet and gave no way to tell whether two bullets were one behavior or two. ACs now normalize to a six-position assertion tuple (actor, precondition, trigger, observable effect, channel, disposition); candidates that differ only in data values (locale copy, a timeout vs a 500 that both show the same error) collapse into one AC with the variation enumerated as Then rows, while candidates whose effect, channel, or disposition differ stay separate ACs even if the wording is nearly identical, and the fallback is always to keep them separate. A companion completeness rule, "every obligation in the ticket maps to exactly one AC, Out-of-Scope entry, or resolved open question", exists specifically so that dropping the numeric floor cannot silently trade overproduction for under-specification: no gate past Stage 1 checks anything but `ac.in_scope`, so a missed obligation would otherwise vanish for good. Jira checklist bullets, previously extracted as ACs unfiltered, are now classified as observable obligations or implementation/admin tasks, with discards narrated, not silently dropped.
- **Step 5.5's self-review can now shrink the draft, not only grow it.** Its taxonomy was `affirmation`/`gap`/`blocker`, asymmetric by construction: a category for "something is missing", none for "this already says what AC-2 says". Two findings are added, `redundant` (auto-merged and narrated, in both review rounds, using an explicit `survivor_text` payload so a merge can never silently drop a data row the surviving AC still owes) and `overscoped` (auto-moved to Out of Scope only when the ticket excludes it explicitly, otherwise a narrated proposal, since that is a scope decision the coverage gate downstream would otherwise never see). The reviewer also returns a `source_map`, one row per source obligation, so inspection coverage no longer rides on "at least one affirmation per AC" (a rule that rewarded longer AC lists with more apparent validation); affirmations are capped at 3 for the whole draft instead. A deterministic integrity pass closes every round: unique, contiguous `AC-N`; every merge and source-map reference resolving to a persisted definition; no merge chains (an AC merged into an already-merged AC has its inbound edge flattened to the final survivor, never left dangling). If the developer's own edits exhaust the 3-round edit cap while an obligation is still uncovered, Stage 1 no longer proceeds anyway: it pauses, persisting the incomplete draft with `stages.1.status = "in_progress"` so a same-session or later resume re-enters the resolution step directly, never intake. The Workspace Guard lock now exempts a lock already owned by the current session's own PID/host, so pausing and resuming in the same live process never blocks on itself.
- **The PR-description writer stops seeing Stage 1's internal state.** It previously received all of `metadata.ac`; now it gets a plain projection (`in_scope` behaviors, `out_of_scope` text) with `candidates`/`merged`/`source_map`/`discarded_intake_items`/`self_review` excluded outright, and the internal-label leak grep (`05-wrapup.md`) is extended to catch the new `O-`/`C-`/`OOS-`/`Q-`/`R<n>-F<m>` ID families alongside the existing `AC-N`/`PROTOLOG`/`REPLAY`/`DOER` check.
- New `tests/skills.sh` and `tests/lib/skill-contract.sh`: the first test coverage for any `skills/*/stages/*.md` contract in this repo, following the same "a contract nobody tests is a contract nobody notices going dead" lesson `tests/hooks.sh` (7.7.0) already learned for hooks. The checker takes an explicit fixture root instead of deriving one from its own path, so the meta-tests in `tests/skills.sh` can run it against deliberately mutated copies of `01-ac.md` and `lib/state.md` without recursing into themselves; each mutation (dropping a rule from one of the two steps, weakening an ID domain, permitting a forbidden auto-apply) is asserted to make the checker fail, not just that the unmutated repo passes.

## 7.7.0

### Added

- **New skill `wk:replay` emulates a bug scenario directly in the app's own source, so it reproduces on device in any environment.** `wk:bugfix` reaches a verdict and `wk:protologs` verifies runtime behavior, but neither helps when the bug depends on a specific backend payload, a CMS entry, a feature flag, or an A/B bucket that simply does not exist on the dev's own build; Stage 6's "run it on device and confirm the fix behaves" was unverifiable for exactly those tickets. `wk:replay` closes the gap with two combinable techniques chosen with the dev: network response replay (a body captured in a Charles/HAR session, forced at the deserialization seam, never the transport layer, reusing the app's own configured parser instance so naming strategy and custom adapters still apply) and flag/kill-switch forcing (forced at the read site, never the definition/registry site). The injection point is engine-agnostic by design: it targets whatever function first turns the already-fetched raw response into typed models, not any specific HTTP client. Every edit is wrapped in a `// REPLAY START`/`// REPLAY END` sentinel block that preserves any line it replaces behind a `REPLAY-ORIG:` marker, which makes cleanup an exact, provable operation (`hooks/replay-restore.py`, shared verbatim by the new integrity guard and by cleanup's own fallback) instead of a text-match guess; a protologs-style additive-only check would have missed this, since replay legitimately deletes lines. Exactly two `PROTOLOG_RESPONSE - ` log lines per forced site (entry and applied), deliberately far short of protologs' full density, since protologs covers the rest of the slice when the dev asks for it. Runs only after the real fix is committed, and before `wk:protologs` when `wk:bugfix` Stage 6 invokes both. Two new `PreToolUse` hooks, `replay-temp-commit-integrity-guard.sh` and `replay-revert-conflict-guard.sh`, mirror the protolog pair's protection (restore-equality before every `[TEMP] REPLAY` commit, and an auto-abort backstop on a conflicted revert).

### Fixed

- **`wk:protologs`' own commit-integrity guard was fail-open on its only real invocation shape and had never actually fired in production.** `protolog-temp-commit-integrity-guard.sh` is a `PreToolUse` hook, so it runs BEFORE the command it guards; that command is `git add -A && git commit --no-verify -m "[TEMP] PROTOLOG ..."`, and reading only `git diff --cached` at hook time saw an empty, HEAD-equal index every single time, since `git add -A` had not executed yet. Verified empirically in a scratch repo: a deliberate forbidden-refactor violation was silently permitted under the real command shape and only caught when the file was staged by hand first, which is not how the skill invokes the guard. The guard now reads the union of the index, the working-tree diff against HEAD, and untracked files, so it is correct regardless of how or when the caller stages. This shipped undetected because there were no tests for any hook in this repo; `tests/hooks.sh` is new in this release specifically to close that gap, starting with a regression test that pins down the exact production command shape rather than a hand-staged approximation of it.

## 7.6.0

### Changed

- **`wk:protologs` inject no longer saturates the slice.** The logger-agent's prompt opened with "PHILOSOPHY: MORE IS BETTER" and mandated an 11-point checklist "for EVERY function in the slice (not just the changed ones)", with no cap on how many files it could read to trace the slice ("no file limit; completeness is the stopping criterion"). A single round on a diff spanning a few layers routinely took 30+ minutes and six figures of tokens, most of it reading source files that had nothing to do with the behavior being verified. Density is now flat for the whole slice (entry/exit/branch-taken/catch, mandatory; collections/nullables/suspend-points/emits/flow-values, only when the value sits on the data path being verified), and the upward trace is capped at 3 hops from the diff to the entry point (downward still stops at the first external boundary, unchanged). A user-specified entry point still overrides the hop cap, since it is authoritative. Hops cut by the budget are never silently dropped: they land in `slice_coverage.gaps` with `"reason": "hop budget"`, distinct from the pre-existing "technically impossible" gaps, and Step 5 offers the dev an extra round anchored at any of them (landing as `[TEMP]` round N+1, same mechanism as any other follow-up round).
- **The inviolable line-shape and no-refactor rules now open the logger-agent's prompt instead of closing it.** They previously arrived after the exhaustive scope and density instructions (over 250 lines in), which is why `Step 4.5` existed as a post-hoc correction loop letting the orchestrator patch the agent's files. The agent now reads the rules first, and runs its own copy of Check A/B on every file it touches before it compiles or returns (`self_check` field in the JSON contract, `"clean"` or what it found and fixed). `Step 4.5` is retitled to what it actually is, an integrity backstop right before the `[TEMP]` commit, not a "before compiling" step (the agent already compiled inside Step 4, so that ordering was never actually possible): it runs the same two checks once, and on a hit it stops and reports rather than editing files or looping, matching the single-pass, no-auto-retry compile gate from `7.3.1`.
- **`Step 6`'s optional second compile pass is removed.** It offered a re-verification build justified by "the agent already compiled and auto-fixed any PROTOLOG syntax errors before returning", an auto-fix behavior `7.3.1` removed months ago; the step had been stale ever since. The `compile_errors` JSON field's own doc comment had the same leftover wording ("after the one retry" with no retry in the flow) and is corrected to "after the single pass".

## 7.4.0

### Added

- **`wk:bugfix` entry points now persist across tickets, per repo.** Previously Stage 3 asked "do you have entry points to focus the investigation" fresh on every ticket, and the answer died with `bugfix.json` once the ticket closed, even for a topic the dev had already mapped by hand in a prior ticket ("for X always start at file Y"). A new per-repo store, `./.doer/entry-points.json` (git-excluded, same as `config.json`), holds a topic -> keywords/paths/note mapping, written only through a new helper, `lib/helpers/entrypoints.sh` (`match`/`list`/`save`/`forget`, atomic tmp+`mv` writes, same pattern as `metadata.sh`). Stage 3 now recovers matching entries before asking (validating stored paths still exist on disk, since staleness here means a file moved, not that the skill's pipeline shape changed) and offers them as the default. Capture is context-aware, not a blanket extra question: a brand-new topic prompts once to save it as a standing rule; a repeat topic where the dev accepts the stored paths as-is asks nothing and just records the confirming ticket; only a genuine change (new/different paths) prompts what to do with them. Stage 5/6 close also offers, once, to fold in a root-cause file that Stage 4 found but wasn't in the stored set, so the mapping improves with use instead of freezing at the first guess. This is a separate mechanism from `wk:doer`'s cross-project lessons pool: an entry point is a structured, per-repo file-path mapping (only ever valid in this checkout), not narrative cross-project advice.

## 7.3.0

### Fixed

- **`wk:bugfix` Stage 4's `EnterPlanMode` no longer meant one-shot.** `analyze.md` ran the HAR evidence digest, iterative `python3` parsing of network captures, inside plan mode. Plan mode does not inherit the session's own permission mode, so every one of those `Bash` calls prompted for approval individually, turning the investigation into a click-through instead of an unattended pass, even for a dev running in an auto-accept mode outside plan mode. The digest now runs in a new Stage 3 step (`Evidence Digest & Entry Points`), before `EnterPlanMode` is ever called; Stage 4 and `analyze.md` are read-only tools only (`Read`/`Grep`/`Glob`) against the codebase and the evidence Stage 3 already gathered. `wk:doer` Stage 2's `EnterPlanMode` block was audited too: it was already read-only-only (`Read`/`Grep` against the project, no `Bash`), so only the instruction wording was tightened to make that explicit and prevent the same drift.

## 7.2.6

### Fixed

- **`wk:protologs` cleanup Step 2's conflict rule was a single prose sentence, and got skipped when a conflict looked trivial.** A real incident: a `[TEMP] PROTOLOG` revert conflicted with a later fix commit touching the same lines, and instead of aborting per the existing instruction, an agent resolved the conflict by hand and ran `git revert --continue`. The end state was correct, but through an unverified mechanism: Step 3b skips phantom reconciliation on the revert path because it assumes a revert is exact by construction, and a hand-resolved revert breaks that assumption silently. Step 2 now wraps every revert in an auto-abort (`git revert --no-edit <sha> || { git revert --abort; ...; }`), so a conflicted state never persists to be resolved by hand, and states the rule as a FORBIDDEN list with the reasoning behind it. A new `PreToolUse` hook (`hooks/protolog-revert-conflict-guard.sh`) denies `git revert --continue`/`--quit` or `git commit` while `REVERT_HEAD` points at a `[TEMP] PROTOLOG` commit, as a backstop to the prose. Cleanup Step 3 also now refuses to verify or report success while a revert is still in progress.
- **This plugin's `PreToolUse` guards applied to every Claude Code session with the plugin installed, including ones with no wk skill running.** `git-commit-no-verify-guard.sh` and `protolog-temp-commit-integrity-guard.sh` denied bare `git commit` and non-`--no-verify` commits regardless of whether `wk:doer`, `wk:bugfix`, or `wk:protologs` were actually active, which surprised normal sessions doing unrelated work in a repo with the plugin installed. All three guards (plus the new revert-conflict guard above) now check for a live session marker (`./.doer/wk-session-<pid>.json`, written by `lib/helpers/session.sh`) before doing anything else, and are inert without one. The marker is written by `lib/workspace-guard.md` (doer/bugfix, keyed to the session's `$PPID`) and by `skills/protologs/SKILL.md` (standalone), and released at each skill's own wrapup.
- **`wk:bugfix`'s `not_app_bug` path never released the per-ticket lock or session marker.** It set `status=complete` and stopped without the `rm -f lock.json` / `session.sh stop` that every other terminal path runs, leaving both alive until they aged out. Its close step now releases both, matching `app_bug`'s Stage 6.

### Added

- **`wk:bugfix` Stage 6 now delivers a PR-ready commit message and PR description, same as `wk:doer`'s wrapup.** The `app_bug` path used to squash with an inline, unreviewed `<KEY>: <subject>` and never produced a PR description at all. Stage 6 now runs the delivery mechanics after `wk:protologs cleanup` and before the squash, so the squash uses the reviewed message: grep-validated candidates, then the existing squash offer with backup ref, then a PR-description writer Agent (read budget 0, template auto-detection) fed from `signals`, `plan`, and `notes`. Both land in `bugfix.json` (new `commit_message`/`pr_description` fields) in the single Stage 6 close write. `not_app_bug` is unchanged: a spike ends in a Jira comment, there is no PR to describe.
- **Commit messages are now a 3-way choice in both `wk:doer` and `wk:bugfix`, and drafts stay in plain chat.** Both skills draft THREE candidates from genuinely different angles, all grep-validated for leaked internal labels, presented as numbered plain text in the chat (never inside `AskUserQuestion`, per this plugin's golden rule on drafts). The pick itself is a short-label `AskUserQuestion` (`Option 1` / `Option 2` / `Option 3`) or an equally valid plain-chat reply. PR descriptions now present wrapped in a four-backtick fence, since the previous "fenced code block" wording left the fence width ambiguous and a triple-backtick fence breaks on a description containing its own triple-backtick "how to test" snippet.

## 7.2.5

### Fixed

- **`wk:protologs` Step 4.5's Check A/B existed but nothing forced them to actually run.** A real incident: the logger-agent violated the "no refactor" rules in 5 files (expression to block conversions, an empty `init {}`, a println split across lines, a `when` block rewrapped), and deleting only the `PROTOLOG - ` tagged lines afterward did not restore the files, it left dangling empty blocks and broken syntax. The checks that exist to catch exactly this were never run before the `[TEMP]` commit landed; a markdown "MUST run this" instruction does not survive a long session. Ships as a `PreToolUse` hook (`hooks/protolog-temp-commit-integrity-guard.sh`) that intercepts any `git commit` with a `[TEMP] PROTOLOG` message and re-runs both checks against the staged diff itself, denying the commit if a forbidden refactor or a PROTOLOG line glued to real code slips through. Applies to `wk:doer` Stage 4 and `wk:bugfix` Stage 6 alike, since both go through the same commit message pattern.
- **A code-writer's "this is technically impossible" excuse for skipping a planned step went unverified.** A real incident: a code-writer skipped implementing an interface on a new component, claiming a non-null property made it "legitimately" impossible; the reviewer traced the actual call graph and found the one production construction site always passed a non-null value, so the excuse was false and the skipped step was trivial. `wk:doer` Stage 3's code-writer now must cite real call sites and type definitions (file:line, not a paraphrase) in the changelog when claiming a planned step is inapplicable; the reviewer's scope gained a dedicated "Deviation verification" check that reads those citations itself before accepting the deviation as anything other than a BLOCKER.

### Added

- **The global lessons pool now self-prunes by MAJOR version.** `lessons/` is gitignored and local per machine, so a manual cleanup on one clone never reached any other machine with the plugin installed. Each lesson captured at `wk:doer` wrapup now stamps a `skill_version` field; Stage 1's AC confirm step, the only point in the pipeline that scans the full pool, deletes any lesson whose MAJOR is behind the current skill's MAJOR (or missing the field entirely) before loading applicable lessons. A schema/architecture rework (e.g. the 6.x to 7.0.0 collapse from 9 stages to 5) can invalidate lesson advice tied to the old pipeline, so a lesson no longer outlives a MAJOR bump on any machine that runs a ticket past it.

## 7.2.4

### Fixed

- **Plugin failed to load: "Duplicate hooks file detected."** 7.2.3 added an explicit `"hooks": "./hooks/hooks.json"` entry to `.claude-plugin/plugin.json`, but `hooks/hooks.json` is auto-discovered by convention; declaring it again in the manifest made Claude Code try to load it twice. Removed the manifest entry, the file at the standard path is enough on its own.

## 7.2.3

### Fixed

- **`wk:bugfix` Stage 5 never committed the fix before Stage 6 handed off to `wk:protologs`.** `wk:protologs`' `[TEMP]` commit mechanism (inject Step 4.6) assumes the fix underneath it is already committed, so its diff contains only PROTOLOG lines and cleanup's revert is a clean no-op. With no commit at the end of Stage 5, the fix and the injected logs landed in the same working-tree diff and had to be split apart by hand after cleanup (field incident on PDE-2841). Stage 5's `app_bug` branch now commits the fix (`--no-verify`) before Stage 6 runs.
- **`wk:bugfix` Stage 6 never squashed after `wk:protologs cleanup`.** Cleanup's revert path already documented that collapsing each `[TEMP]`/revert pair is "left to the wrapup squash (doer) or to the dev directly (standalone)" (`skills/protologs/SKILL.md`), but standalone `wk:bugfix` had no squash step of its own, leaving `[TEMP]`/revert pairs sitting in history. Stage 6 now offers the same squash-and-backup-ref pattern as `wk:doer`'s wrapup step 5.

### Added

- **`git commit` without `--no-verify` is now denied at the tool-call level**, not just documented (`lib/principles.md` #6). Ships as a plugin `PreToolUse` hook (`hooks/hooks.json` + `hooks/git-commit-no-verify-guard.sh`) so it travels with the plugin to every machine it's installed on, instead of relying on a markdown instruction surviving context drift across a long session. A commit without the flag can be silently cancelled by a repo's own pre-commit hook, which looks like a no-op failure if you're not watching for it.

## 7.2.2

### Fixed

- **Per-ticket lock could get stuck for 30 minutes on a killed session, which invited an unsafe manual bypass.** Ctrl+C never releases `lock.json` (only wrapup does), so the next session had to wait out the full staleness window even though the other process was provably dead. Worse: without a way to prove that, a session was seen improvising `rm -f lock.json` on the dev's unverifiable word that the other session was closed, exactly the "no retry, no prompt" bypass the Workspace Guard forbids, and a real risk if that word is ever wrong (two sessions racing on the same `metadata.json`). Fixed with a liveness check: the lock now records `$PPID` (the long-lived `claude` process, not the transient per-Bash-call `$$`, which dies within the same command and would make every lock look dead instantly) and, on the same host, checks it's still a `claude` process via `ps -o comm=` before honoring the 30-minute window. A dead recorded process (same host) is stolen immediately, no waiting, no trust required; a different/absent host still falls back to the original 30-minute rule, never weaker than before. `lib/workspace-guard.md` also now explicitly forbids deleting or rewriting `lock.json` by hand to route around a `LOCKED` result. Note: locks written by 7.2.1 and earlier record a shell PID that's already dead by the time they're read, so they'll be stolen immediately after upgrading; no migration needed.

## 7.2.1

### Fixed

- **`metadata.sh` threw "unbound variable" on macOS's system bash.** `init`, `read`, and `path` (any call whose `ARGS` ends up empty, i.e. no trailing jq-args) failed under `/bin/bash` (3.2, frozen there for licensing reasons) because expanding an empty array under `set -u` throws in bash 3.2, unlike bash >=4. `write` happened to dodge it since its `ARGS` is never empty. Switched to the array-safe expansion idiom `"${ARGS[@]+"${ARGS[@]}"}"`. Added a regression test that runs the affected commands under `/bin/bash` explicitly, since the rest of the suite runs under `$PATH`'s (usually newer) bash and never exercised this.

## 7.2.0

### Fixed

- **`metadata.json` / `bugfix.json` writes could get OS/EDR-locked.** Persisting a stage transition as two or more separate `Edit` calls on the same file, inside the hidden `.doer/` directory, matches a corporate EDR ransomware heuristic (automated process + hidden folder + rapid rewrite of the same inode). Observed in the field: the file got tagged `com.apple.provenance` on macOS and locked at the kernel level (EPERM on read, write, rename, even re-creation under the same name), leaving the ticket's `stages.4` inconsistent with `current_stage`. Fixed at the root with a new **`lib/helpers/metadata.sh`** helper (`init`/`read`/`write`/`path`, shared by `metadata.json` and, via `--file bugfix.json`, `wk:bugfix`'s state file): every write is one `jq` transform swapped in atomically via temp-file + `mv` (a single `rename()` syscall, never an in-place rewrite). Every stage's "Finalize"/"Persist" instruction now batches all of that transition's fields into a single `metadata.sh write` call instead of several `Edit` calls. `lib/state.md` gained a "Writing metadata.json" section: always through the helper, never a direct `Edit`/`Write`, and an explicit protocol if a write still fails (stop, do not self-heal via `mv`/`xattr`/`chflags`/`rm`, point the dev at Console.app's `endpointsecurity` filter or a cooldown retry).

### Added

- **`wk:protologs` entry point restored.** Step 2.5 asks (plain chat, optional) for an entry point/root point anchoring the vertical-slice trace, complementing the git-diff-based scope; skipped when the invoker (`wk:doer` Stage 4, `wk:bugfix` Stage 6) already supplies one.

## 7.1.0

Fixes from the first round of 7.0.0 field reports: an auth gap, a cleanup incident, and three things "the great slimming" cut too close.

### Fixed

- **`jira.sh` now supports Atlassian Cloud.** It only spoke Bearer auth (Jira Server/DC); Cloud (`*.atlassian.net`) rejects Bearer with a 403 and requires HTTP Basic (`email:api_token`). New optional config key `jira_auth_email` + `jira.sh set-auth-email <email>` switches the three curl calls (fetch/download/comment) to Basic; unset, behavior is unchanged. Errors now point Cloud users at the right fix.
- **Protologs cleanup could corrupt code.** The inject agent sometimes wrote `.also { println("PROTOLOG - ...") }` glued to the same line as a `when` branch or a constructor's closing paren; the cleanup `sed` deleted the whole line, taking real code with it, and the Step 4.5 safety check didn't catch it because the offending line does contain the `PROTOLOG - ` tag. Fixed on three fronts: the skill now only allows two line shapes (a bare `println(...)`, or a bare `.also { println(...) }` on its OWN line continuing the previous expression); Step 4.5 gained a second check that flags any `PROTOLOG - ` line that isn't one of those two shapes; and inject now commits each round of logs as a `[TEMP]` commit, so cleanup reverts them instead of text-matching with `sed` (sed remains a fallback for sessions with no `[TEMP]` commit). Multiple rounds of "more logs" and any fix requested mid-verification each land in their own commit, so a revert never touches the other. Cleanup no longer reports success without a clean `git grep` AND a clean compile.

### Restored (regressions from 7.0.0's slimming)

- **Per-step commits in Stage 3 (Build).** The convergence commit collapsed tests + implementation + review fixes into one commit; restored to one commit per step (tests, implementation, each review-fix round) so a regression traces to the exact step, same as pre-7.0.0. The wrapup squash still collapses everything before the PR.
- **AC self-review (Stage 1).** A cheap agent-based review comparing the AC draft against the original description/ACs, one round (a second only if it found something structural), applying safe fixes and promoting real contradictions to Open Questions before the dev ever sees the draft.
- **Transition Sync.** A minimal, unconditional re-hydration step (`lib/sync.md`) at every stage transition and resume: re-read metadata, re-read the current stage file, and now an explicit rule that a finished stage auto-proceeds in the same turn instead of silently stopping (the failure mode that had devs asking manually whether a ticket had actually finished).

## 7.0.0

The great slimming. Doer 6.x had grown to ~58,000 words of protocol and its maintenance cost outgrew its value; 7.0.0 rebuilds the kit around what actually earned its keep, and absorbs the two standalone skills that outperformed it in daily use.

### Added

- **`/wk:bugfix`** (absorbed and generalized): bug triage pipeline from a Jira ticket. Fetch, Charles session digest, plan-mode investigation, data-driven `app_bug` / `not_app_bug` verdict, fix-or-spike execution, on-device verification. Jira is full-token (no MCP): base URL is configurable per-project, credential is a plain env var (`JIRA_PAT` by default, name overridable per-project for people who already export theirs under another name); the token itself is never persisted. Charles→HAR conversion auto-detects `makehar` / Charles.app and degrades gracefully. Hybrid storage: control state in `./.doer/tickets/<KEY>/`, heavy artifacts in `~/Downloads/<KEY>/`.
- **`/wk:protologs`** (absorbed): temporary `PROTOLOG` debug logs over the full vertical slice of the current diff, with saturation-density checklist, forbidden-refactor detection, compile verification, and trace-free cleanup. Replaces the old Stage 7 (runtime-verify) machinery and remains standalone. Compile verification generalized beyond Gradle.
- **`lib/helpers/jira.sh`**: generic Jira REST helper (fetch / download / comment / config / set-url / set-token-env), owner of the per-project `./.doer/config.json`, shared by bugfix and doer's optional intake auto-fetch.
- **`/wk:setup`, `/wk:locale`, `/wk:jira`**: three top-level config skills. `/wk:setup` guides one-time setup for locale (global) and Jira base URL + token env var name (per-project), with an auto-detect fallback pass for the token env var name (candidates only, never values); `/wk:locale <code>` and `/wk:jira <url>` are the one-shot equivalents for a single piece.
- **`lib/state.md`**: single lean source of truth for schemas, layout, and per-stage required fields.

### Changed

- **Pipeline collapsed 9 → 5 stages:** AC + Intake (merged), Plan (now uses native plan mode instead of a planner sub-agent + deterministic check ritual), Build (tests + code + review merged into one doer/reviewer loop; the quality gate is the loop's exit criterion), Verify (delegates to protologs), Wrapup (lessons + docs check + commit message + PR description).
- **Direct/BDD strategy ritual replaced** by a one-line tests-first vs code-first criterion the orchestrator applies silently; the BDD approach itself survives (ACs as Given/When/Then, tests derived from those scenarios), what died was the ceremony of picking a strategy.
- **Per-ticket lock** reduced from a protocol + helper to ~10 lines of inline bash in the Workspace Guard (same protection: fresh lock blocks, stale lock steals, wrapup releases).
- `metadata.json` schema redesigned lean (bugfix.json style); `AC-N`/`DOER` leak prevention now also covers the `PROTOLOG` tag.
- Total protocol size: ~58,000 → ~11,000 words.

### Removed

- Satellite skills `load`, `advise`, `review`, `publish` and the advisor personas (unused in practice; `load`'s useful fetch logic lives on in `jira.sh`).
- Cost tracking (protocol, rates, reconciler, ~900 lines of bash). The harness reports cost natively.
- Migration machinery (570 lines + legacy archive). `skill_version` is still stamped; resuming a ticket across a MAJOR bump now stops with a clear message instead of auto-migrating. 9 of 10 6.x migrations were version-bump-only, evidence the machinery was overhead.
- Heartbeat / Transition Sync (compaction defense obsoleted by the harness; the stage-transition re-read rule preserves the useful part).
- Inter-stage inbox (with 5 stages, plan-to-build advisories travel inside `metadata.plan.assumptions`).
- Opt-in flags (`stage1_ac_self_review`, `stage4_per_task_gate`, `stage4_parallel_subagents`, `stage5_advisor_personas`), locale auto-detection heuristic, startup version check.

### Migration from 6.x

Completed tickets need nothing. In-flight 6.x tickets cannot resume under 7.0.0: finish them by hand or recreate them. Global lessons carry over unchanged.
