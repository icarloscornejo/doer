# Stage 3. Build (Tests + Code + Review Loop)

**Goal:** implement the plan with tests, converge through the doer/reviewer loop, exit with the full suite green. Uses the loop pattern in `lib/loop.md` (max 3 iterations). Commits real code on the feature branch, one commit per step (tests, implementation, each round of review fixes), not a single commit at the end: per-step commits make it possible to tell exactly which step introduced a regression, and the wrapup squash (`05-wrapup.md` step 5) collapses them into one PR-ready commit anyway.

## Test order (one-line criterion, no ritual)

The change has observable behavior (user-facing flow, bug with repro, conditional logic, analytics with AC) → **tests first**: write failing Given/When/Then-derived tests, then the code that makes them pass. The change is trivial/cosmetic (label, copy, constant, config) → **code first**: implement, then add minimal passing regression tests in the same iteration. The orchestrator picks, narrates the choice in one line, and moves on. When in doubt, tests first.

## Iteration 1 (only the reviewer is a subagent)

Write the tests and the code yourself in this session, by steps 1 and 2.

**1. Tests** (skip only if tests were imported at Stage 1). Rules:

- One or more scenarios per AC; test names reference the scenario (`given_user_has_cart_when_bap_loads_then_promos_shown`); follow repo conventions (read 2-3 existing test files; budget 5 files).
- Tests-first mode: tests MUST currently fail. Code-first mode: tests MUST pass against the implemented change.
- For delete/remove tickets, assert absence via reflection (e.g. ClassNotFoundException); never exercise the code being deleted. For multi-condition guards (feature flags, eligibility), assert the side-effect fires (mock verification), not just state.
- NEVER include `AC-N` labels in test files (names, comments, KDoc); the `covers` field in the JSON output is the only place they belong. No `// RED:`-style meta comments. Em-dashes forbidden. Artifacts in English.

Commit the tests:
```bash
git add -A && git commit -m "doer(<TICKET-ID>): BDD scenarios + failing tests"
```
(code-first mode: no commit here, step 2's commit covers the tests too.)

After every commit of this stage, check that it exists and act on a hook that refused it (Core Principle 6). If the hook refused this one because the new tests fail, leave them staged and go to step 2: the implementation commit takes both. Add one line to `metadata.changelog` saying so.

**2. Code.** Rules:

- Implement the plan; scenario names are the contract in tests-first mode. Follow codebase conventions; no new dependencies unless the plan names them (flag in changelog if unavoidable).
- Run the full test suite after implementing; everything must pass.
- Comment economy: comments explain WHY, ~2 lines max, no restating code, no ticket numbers, no `AC-N` (Core Principle 10).
- When gating a function behind a flag or condition, grep ALL call sites before marking the step done (event observers are the most-missed). When updating a doc or comment block, scan the whole file for stale references to the changed concept.
- When fixing a failing test or broken behavior, include verbatim: *"Before proposing any fix: read `${DOER_ROOT}/lib/debugging.md` and follow the protocol. No fix without root cause."*
- If a planned step turns out technically impossible or inapplicable (an interface constraint, a type that "can't" support the planned shape, a pattern that "can't" be followed), do not silently skip it. Grep the real call sites and type/interface definitions that back the claim and cite them verbatim in the changelog (file:line, not a paraphrase). A deviation without cited evidence gets treated as unverified by the reviewer, not as a documented tradeoff.
- Read budget: 15 source files + lessons.

Commit once the suite is green:
```bash
git add -A && git commit -m "doer(<TICKET-ID>): implementation (BDD green)"
```
(code-first mode: `"doer(<TICKET-ID>): regression tests + implementation (direct)"`, covering both the tests and the code in one commit since they were written together.)

**3. Deterministic pre-review checks** (orchestrator, no LLM):

```bash
"${DOER_ROOT}/lib/helpers/stage-checks.sh" pre-review "<TICKET-ID>" "<base>"
```

Run it with the Bash tool timeout set to 600000 ms (it may wait for the `gate_lock`). Exit 2 with `the gate lock gave up waiting` on stderr is a timeout: report it and stop, it says nothing about the base. With `pre_review_is_gate` and a `tests` BLOCKER, rerun the suite once through the bounded command of "On convergence" item 2 to get the failure list for the fixer. Runs `metadata.test_command` / `lint_command` / `typecheck_command` (any failure, new or pre-existing, is a BLOCKER; a `missing[]` entry means that command was never persisted: run `"${DOER_ROOT}/lib/helpers/stack-detect.sh" detect`, offer its command for that key, else ask once, and persist it via a single `metadata.sh write` before re-running; a `missing[]` command that `detect` also returns null for (an Xcode typecheck, or a test command when no simulator exists) is never asked in Stage 3, it was offered in Stage 1 and stays null; a blocker whose detail starts with `tool missing` names the tool and its install hint, tell the dev to install it), scope (a plan file not touched is a BLOCKER; a file touched outside the plan is only INFO in this result, the scope stop below is what acts on it), secrets, and AC-N leaks (both BLOCKERs). Any BLOCKER skips the reviewer and goes straight to the next iteration's fixer; secrets are never auto-fixed (the dev rotates credentials), an AC-N leak's fixer removes the label and rewrites the comment in plain business language. Exit 2 means the base is unusable or git failed: stop and report it, never read it as an empty or clean result (no fixer can repair a wrong base, so the stage stops and asks the dev for the right one).

`weakened-tests` covers removed or commented-out assertions, newly disabled tests, assertions wrapped in a new block comment, and deleted tests not planned as `change: delete`. Order for each such BLOCKER:

1. Fixer step: a `weakened-tests` BLOCKER goes to the next fixer first, like any BLOCKER. The fixer restores the assertion or re-enables the test, or returns it STILL_OPEN with a reason that the removal is intentional. Because only the orchestrator may justify, strip the registration command line from every `weakened-tests` BLOCKER inlined into a fixer prompt: sub-agents never see the registration command and never call `metadata.sh write`, and the prompt states that justifications are the orchestrator's alone.
2. Then only STILL_OPEN `weakened-tests` items are escalated to the dev, by the orchestrator (never a sub-agent), in plain chat; the turn ends there. The orchestrator records the justification only on the dev's explicit reason, with the `metadata.sh write` command from the BLOCKER detail (when one reply justifies several findings, one write with the filter `.test_weakening_justifications = ((.test_weakening_justifications // []) + $j)` and `--argjson j '<array of {path,line_text,reason}>'`). The fixer and the dev never act on the same finding at once.
3. A justified item must be able to reach `loop_outcome: converged` with zero open blockers, so move the id of each BLOCKER just justified into `prior_blockers_resolved` (and out of `prior_blockers_still_open`) in that same single `metadata.sh write`: the orchestrator makes ONE write holding both the justification append and this loop-state update, and only then re-runs `pre-review` to confirm. If the confirm run still lists one of them, that is a new transition and a new write.

A planned test deletion is expressed in the plan as `change: delete`, not as a justification.

**Gate-check after every `pre-review` run** (iteration 1, the end of each later iteration, the confirm run of item 3 above and the final-HEAD run), before acting on its result: redirect the run's output to `.doer/tickets/<TICKET-ID>/pre-review.json`, then one call, on its own (`SKILL.md`, "Hard stops"): `"${DOER_ROOT}/lib/helpers/stage-checks.sh" transition "<TICKET-ID>" pre-review --base "<base>" --result .doer/tickets/<TICKET-ID>/pre-review.json` (a file of `base...HEAD` that is not exactly a `plan.files` path stops the run, `.doer/` excepted). Exit 2 means the base is unusable or git failed: stop and report, exit 2 means stop and report, never read it as clear. Exit 1 ends the turn.

**4. Reviewer** (only when pre-checks are clean). First run `"${DOER_ROOT}/lib/helpers/stage-checks.sh" review-size "<TICKET-ID>" "<base>"`: `skip: true` means the diff is under `review_skip_lines`, so dispatch no reviewer, narrate one line and converge; exit 2 stops and reports. Prompt inlines ac, plan, last 2 changelog entries, the diff. Scope, in order:

1. AC match: trace each AC to test + code.
2. Deviation verification: for any changelog entry that skips or reinterprets a planned step citing a technical constraint ("this interface can't...", "this type doesn't support..."), do not trust the stated justification. Read the cited call sites and type definitions yourself. If no real construction site in production code actually exercises the blocking condition, the deviation is a BLOCKER, not a documented tradeoff, regardless of how plausible the justification reads.
3. Correctness: edge cases, error paths, concurrency, null handling.
4. Test integrity: were tests weakened to pass?
5. Semantic error handling: are handlers specific and meaningful, or silent swallows?
6. One logical unit: does the diff mix unrelated work that should split?
7. Comment quality: stale/misleading comments, restated code, over-long comments → AUTO_FIX to SHORTEN (never to add caveats).

Findings come back as BLOCKER / AUTO_FIX / SUGGESTION / INFO per `lib/loop.md`. Read budget: 5 files beyond the diff.

## Iterations 2-3

One combined fixer-reviewer `cap:subagent` per `lib/loop.md` (prior findings inlined, re-scan only touched lines). Convergence = zero BLOCKERs; SUGGESTIONs never block. Run `pre-review` at the end of every iteration 2 and 3, with or without a commit, and then the gate-check above: a BLOCKER from that run prevents convergence whatever the fixer-reviewer's verdict and enters the next iteration, so a check that keeps failing counts once per iteration and the third consecutive failure stops the run before the escape hatch is offered.

Commit after each iteration's fixes, only if the fixer changed anything:
```bash
git add -A && git commit -m "doer(<TICKET-ID>): address code review"
```
No changes to commit (the reviewer had nothing left to flag) → skip, no empty commit.

## On convergence

1. If anything is left uncommitted (a stray edit outside the iteration loop), commit it as a straggler:
   ```bash
   git add -A && git commit -m "doer(<TICKET-ID>): address code review"
   ```
2. Read `"${DOER_ROOT}/lib/helpers/stage-checks.sh" options "<TICKET-ID>"`. With `pre_review_is_gate: true` and a `test_command`, skip this item: the final-HEAD `pre-review` of item 3 is the one suite run. With a `gate_lock`, the command below becomes `bounded.sh run --timeout 540 -- sh -c '<gate_lock> "$@"' _ sh -c '<metadata.test_command>'`, and exit code 75 (the lock gave up waiting) is treated like `timeout`, never as a failed suite. Otherwise run the full suite once more if anything changed since the last green run, through the bounded helper: `${DOER_ROOT}/lib/helpers/bounded.sh run --timeout 540 -- sh -c '<metadata.test_command>'` (write each `'` inside the command as `'\''`), with the Bash tool timeout set to 600000 ms. It prints at most 55 lines plus a FAIL section of at most 16,000 characters, total at most 27,000 characters; when the FAIL section does not fit, the `fails:` line says so and the full list is in `.doer/bounded-fails.txt`, which you Read with offset and limit. Act on `status:`: `ok` continues; `failed` re-enters the loop, do not advance; `timeout`, `error` or helper exit 2 are reported to the dev and the stage stops (never green, never a loop iteration). The tail is the raw last log lines, and a failure shape the helper does not recognize shows as `fails: unparsed` with that tail and the exit code. `last_green_test_command` is the raw `metadata.test_command`, never the `bounded.sh` wrapper. After each bounded run, before acting on `status:`, run the gate-check for the gate `suite` (`transition "<TICKET-ID>" suite`, adding `--failed suite` only when `status:` is `failed`).
3. Require a clean `pre-review` on the final HEAD (after any straggler commit; this also covers the one-more-iteration option and `RETURN_TO_BUILD` re-entry). A BLOCKER re-enters the loop, except: when `loop_outcome` is `accepted_with_residuals` the final-HEAD BLOCKERs are recorded as residuals instead of re-entering the loop, and re-entry after iteration 3 goes to the max-iteration escape hatch, never a 4th automatic iteration, so pre-existing lint failures or untouched planned files cannot deadlock the stage, unless the same check has failed 3 times in a row, which stops the run (hard stop) before the hatch is offered.
3b. **Shadow tester** (before the write of item 4, which is when the skip is not recorded yet): when `options` has `skip_stages` with 4, `device_tester` set and `device_tester_shadow: true`, first call `"${DOER_ROOT}/lib/helpers/device-tester.sh" shadow-missing "<TICKET-ID>" --base "<base>"`: exit 0 means there is a record (`not_applicable` with no `runtime_build_command`, no AC on a screen or no runtime change) and this step is done; exit 1 means do what it prints; exit 2 means the base is unusable or git failed: stop and report it. Then run the tester without blocking anything: invoke `wk:protologs` (inject), run `"${DOER_ROOT}/lib/helpers/device-tester.sh" run "<TICKET-ID>"` into `.doer/tickets/<TICKET-ID>/tester.json` (Bash tool timeout 600000 ms), then `wk:protologs cleanup` on every path, tester failure included, and only then `"${DOER_ROOT}/lib/helpers/device-tester.sh" shadow "<TICKET-ID>" .doer/tickets/<TICKET-ID>/tester.json`, which records `stages.4.shadow` (any status, `unavailable` included) and never changes the stage status. Nothing here asks the dev or stops the ticket: protologs takes its entry point from the plan and records gaps instead of asking. The stage stays skipped. This step is also run when the entry gate of the Transition Sync answers `shadow_pending: true` (it skips nothing until `stages.4.shadow` exists). Never decide that there is no device or emulator: run the tester and let it say so. Nothing else records a run that is due.
4. Build ONE jq filter that in a single pass sets `metadata.last_green_sha` (full 40-char `git rev-parse HEAD`), `metadata.last_green_test_command`, `current_stage: 4`, and `stages.3` complete (`completed_at`, `iterations`, `loop_outcome`); call `metadata.sh write "<TICKET-ID>" '<filter>' --require 3:complete` exactly once. `--require` validates the required fields per `lib/state.md` against the transformed document before swapping; on failure, back-fill and write again as a NEW transition. Narrate *"Stage 3 complete: converged in <i> iteration(s), <N>/<N> tests green. Continuing..."* (N is `results total` from the bounded run, else `counts: passed`; with neither, or when item 2 was skipped and the last green run gave none, say "suite green" with no count, never an invented N) and auto-proceed through the Transition Sync (`lib/sync.md`), which picks the next stage file: never read a Stage 4 file from here.

If 3 iterations do not converge, follow the max-iteration escape hatch in `lib/loop.md` (dev decides: one more, accept residuals, or pause).
