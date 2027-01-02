## Stage 5 - Execute

First, before any test, code or spike: `"${DOER_ROOT}/lib/helpers/stage-checks.sh" plan-model "<KEY>"`. It reads the transcripts to see that the plan was written by `plan_model` (default: the planning model) and records it. Exit 1: start nothing of this stage, redo the plan as its line says. Exit 2: stop and report.

Branch on `verdict`:

### `app_bug`

Tests first, TDD order, driven by `plan.tests` from Stage 4:

1. Write every test in `plan.tests.bug` and `plan.tests.regression`. Run them: `tests.bug` entries **must fail** (they exercise the not-yet-fixed defect); `tests.regression` entries **must pass** (they lock the sibling behaviors that already work today). A `bug` test that already passes means the root cause is wrong, go back to `lib/debugging.md`, do not proceed. A `regression` test that already fails is a distinct pre-existing bug, narrate it and let the dev decide before continuing.
2. Commit the tests:
   ```bash
   git add -A && git commit -m "<KEY>: <subject>"
   ```
   Check that the commit exists; both commits of this stage follow Core Principle 6 (`${DOER_ROOT}/lib/principles.md`). If a hook refused it, read its output, fix the cause (the commit message too, when that is what it refuses) and commit again. If it refused because the `bug` tests fail, leave the tests staged and go to step 3: the commit of step 5 takes both. Write that in `notes`.
3. Implement `plan.steps`. Follow repo conventions and `lib/debugging.md` (no fix without root cause).
4. Run the full relevant suite: everything green, `bug` and `regression` tests together. Run it through `${DOER_ROOT}/lib/helpers/bounded.sh run --timeout 540 -- sh -c '<relevant-suite command you pick, not persisted>'` (write each `'` inside it as `'\''`) with the Bash tool timeout set to 600000 ms; it prints at most 55 lines plus a FAIL section of at most 16,000 characters, total at most 27,000 characters, with the full list in `.doer/bounded-fails.txt` (Read it with offset and limit) when the `fails:` line reports a cut; `ok` continues, `failed` means do not advance and fix first per the rule below, `timeout`, `error` or helper exit 2 are reported and the stage stops. Green regressions after the fix are the evidence nothing sibling broke; a regression going red means the fix broke that sibling, fix it before advancing, never weaken the test to make it pass. After each suite run, before acting on it, its gate-check ("Hard stops").
5. Commit the fix, separate from the tests commit (one commit with both when a hook kept the tests staged):
   ```bash
   git add -A && git commit -m "<KEY>: <subject>"
   ```
   Check that it exists, as in step 2.
6. Run `pre-review` once, over the commits of this stage, then its gate-check ("Hard stops"). `<base>` is the branch base; ask once if unclear:
   ```bash
   "${DOER_ROOT}/lib/helpers/stage-checks.sh" pre-review "<KEY>" "<base>" > .doer/tickets/<KEY>/pre-review.json
   ```
   Exit 2 means the base is unusable or git failed: stop and report it. A BLOCKER keeps Stage 5 open: secrets are never auto-fixed (the dev rotates credentials); a `weakened-tests` one goes to the dev, and its justification is written with `--file bugfix.json`.

**Hard stops.** The same checks and rules as Doer (`skills/doer/SKILL.md`, "Hard stops"), on `bugfix.json`. A stop is recorded, with no Jira comment or credential check (`bugfix.json` has no tracker). The first command runs after each suite run of step 4, the second after step 6, each on its own (exit 1 ends the turn, exit 2 means stop and report):
```bash
"${DOER_ROOT}/lib/helpers/stage-checks.sh" transition "<KEY>" suite
"${DOER_ROOT}/lib/helpers/stage-checks.sh" transition "<KEY>" pre-review --base "<base>" --result .doer/tickets/<KEY>/pre-review.json
```
Add `--failed suite` to the first only when the suite failed. The scope check reads `plan.files`.

Record what changed in `notes`.

The commits of this stage land before Stage 6 runs (working messages; the PR-ready message is chosen in Stage 6). They must stay separate from anything Stage 6 adds. Both `wk:replay`'s `[TEMP] REPLAY` commit and `wk:protologs`' `[TEMP] PROTOLOG` commit assume the fix underneath is already committed, so each one's diff contains only its own scaffolding and cleanup's revert is a clean no-op. An uncommitted fix gets tangled with the injected code in the same working-tree diff and has to be split apart by hand afterward.

Mark stage 5 complete → Stage 6.

### `not_app_bug`

1. Read `templates/mini-spike.md` (this skill's directory) and write `<artifacts_dir>/spike.md` (`artifacts_dir` from `bugfix.json`) in Jira wiki markup, filled from `signals`, `evidence`, the root cause, and `plan.spike_owner`.
2. Iterate with the user on content and formatting; rewrite `spike.md` each round.
3. **Entry-points refinement (2c).** If `entry_points_topic` is set and the root cause in `plan.root_cause` names a file not already in that topic's stored `paths`, ask once whether to add it (`entrypoints.sh save --topic <entry_points_topic> --paths <existing+new> --from <KEY>`). Skip silently when `entry_points_topic` is `null`, or the root-cause file is already covered.
4. When `"${DOER_ROOT}/lib/helpers/jira.sh" config` says `comments: false`, do not ask and do not post: give the user the path of `spike.md` and go on with the close. Otherwise, when satisfied, **ask** whether to post it as a Jira comment. Only on explicit yes:
   ```bash
   "${DOER_ROOT}/lib/helpers/jira.sh" comment <KEY> "<artifacts_dir>/spike.md"
   ```
   Close in ONE `metadata.sh write ... --file bugfix.json` that sets `status=complete` and the cost: run `"${DOER_ROOT}/lib/helpers/cost.sh" record "<KEY>" --file bugfix.json > .doer/tickets/<KEY>/cost-record.json`, add `.cost = $cost[0]` to the filter and pass `--slurpfile cost .doer/tickets/<KEY>/cost-record.json`, deleting `cost-record.json` after the successful write. If the record output is empty or not a JSON object, use `"${DOER_ROOT}/lib/helpers/cost.sh" unknown "<reason>"` instead; never store `cost: null` and never let cost block the close. Then release the lock and session marker: `"${DOER_ROOT}/lib/helpers/workspace-guard.sh" release "<KEY>"`. **A spike does not
   go to device; stop here.**

