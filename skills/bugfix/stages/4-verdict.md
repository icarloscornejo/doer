## Stage 4 - Investigation, Analysis & Verdict (plan mode)

**Without plan mode** (`run-rules.md` sets `plan_mode: file` or forbids plan mode; never the `plan_mode` of `stage-checks.sh options`, which says `file` for every `--no-pr`): do not investigate or write the plan yourself. Call Agent (`general-purpose`, `model: "opus"`, or the `plan_model` of the run rules) to follow `analyze.md` sections 1 to 3, change no code, and write verdict, root cause and plan to `.doer/tickets/<KEY>/plan.md` with the Write tool, ending with one fenced JSON block `{"verdict": ..., "plan": {...}}`. Every correction, crosscheck findings included, is written by an Opus agent with Write or Edit. Copy the block into `bugfix.json` verbatim with step 3's write, and skip steps 1 and 2 and `ExitPlanMode`.

**With `plan_mode: native` in `run-rules.md`** (with `--no-pr` and `unattended: true` too; `unattended` comes from `stage-checks.sh options`):

1. First run `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/stage-checks.sh" plan-model "<KEY>"`. Exit 0: a plan is already approved and in `plan.md`; do not plan again, go to the Confirm write of `analyze.md`. This shortcut is only for a resume: when the approved plan is known to be wrong (a disproved root cause, a `bug` test that passes before the fix) go straight to point 5. Exit 1: plan now, or do what its line says. Exit 2: stop and report.
2. Run steps 2 and 3 below yourself, no Opus agent (the reminder of step 1 is skipped when unattended). End the plan file with one fenced JSON block `{"verdict": ..., "plan": {...}}`.
3. After the approval run the same command again: it checks that Opus wrote the plan and writes the approved text to `plan.md`. Never write or edit `plan.md` yourself. Copy the block into `bugfix.json` verbatim with the Confirm write. On exit 1 do what its line says; a second exit 1 after an approval is a blocker, reported with that line.
4. With `unattended: true` ask nothing. A doubt that blocks goes to the conductor the way the run rules say, and sending it is the only thing you may run in plan mode that does not read; with no such rule, stop with the question. A hook that refuses `ExitPlanMode` and says to ask the user is not a question either: do the audit it offers and call `ExitPlanMode` again.
5. Every correction goes back through `EnterPlanMode` and a new approval.

1. Remind: *"Stage 4 runs in plan mode; for the deepest analysis, make sure you're on opusplan."*
2. `EnterPlanMode`, then **read `analyze.md`** (this skill's directory) and follow it: code correlation at `entry_points` using the `evidence[]` already gathered in Stage 3, root cause per `lib/debugging.md`, the `app_bug` vs `not_app_bug` verdict criteria, and the `plan{}` shape. Read-only tools only (`Read`/`Grep`/`Glob`). In a session in auto mode `Bash` is allowed too, only for commands that read; in every other permission mode never `Bash`. The evidence is already on disk in `bugfix.json` and is not parsed again.
3. Present **root cause + verdict + plan**; on approval `ExitPlanMode`, then persist per `analyze.md`'s Confirm step (one batched `metadata.sh write`: `verdict` + `plan` + stage 4 complete).

