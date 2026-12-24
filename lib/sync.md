# Transition Sync

Unconditional re-hydration at every stage transition and every resume, so the orchestrator's instructions survive context compaction without relying on the model's own sense of whether its context is still fresh (a self-assessment that always answers "yes" once the anchor text is sitting in a conversation summary, even when the actual rules are gone).

**At every stage transition AND at every `/doer <ID>` invocation that resumes an existing ticket (including implicit resumes from natural language like "continue" or "keep going"), the orchestrator performs this as its FIRST action, before any stage logic. No skip path.**

1. Narrate one line: *"Transition Sync."* Then run `"${DOER_ROOT}/lib/helpers/engine.py" guide`, so a resume gets it too (exit 1 or 2: stop). A `cap:` word with no `guide` output in sight, as after a compaction in the middle of a stage, means run it again.
2. Read `./.doer/tickets/<TICKET-ID>/metadata.json` to re-establish `current_stage` and prior state (`changelog`, `code_review`, etc). A `/doer <ID>` resume stops here: it reads no stage file in the sync, only `_resume.md` step 7 does, after step 5.5.
3. Hard stops and configured skips, on a stage-to-stage transition of a live session (the branch is already checked out and the lock held). On `/doer <ID>` this is step 5.5 of `_resume.md`, after the checkout and the lock. A `complete` ticket runs nothing. Otherwise, once per stage change, on its own:
   `"${DOER_ROOT}/lib/helpers/stage-checks.sh" transition "<TICKET-ID>" entry`
   It runs recheck, budget and credentials, records at most one `stop`, and when `current_stage` is 4 and the run options skip Stage 4 it records the skip and moves to 5 (`skipped_stage: 4`: narrate *"Stage 4 skipped by config"* or *"by run-rules"*). With `shadow_pending: true` it records nothing and does not move: run item 3b of `03-build.md` (the shadow tester), then run this gate again; the sync does not complete before the skip is recorded. Exit 1 prints the blocker: narrate it, and a hard stop ends the turn, the one exception to auto-proceed below. Here too, exit 2 means stop and report, never clear.
4. Read `metadata.json` again (step 3 may have moved `current_stage`).
5. Read ONLY the stage file for `metadata.current_stage` (e.g. `current_stage: 4` → read `04-verify.md`, nothing else).
6. Continue with that stage's logic.

The stage file is read once per transition and never before step 3: a skipped stage's file is never loaded.

**A finished stage MUST auto-proceed to the next one in the same turn** (per `lib/narration.md`'s turn-boundary rule), except when a hard stop ends the turn. Stopping between stages without the dev having asked for a pause is a violation of this sync, not a valid resting point: the ticket counts as "done" only when Stage 5's closing narration (`05-wrapup.md`, Close step) has actually been shown, not when the orchestrator merely stops responding.
