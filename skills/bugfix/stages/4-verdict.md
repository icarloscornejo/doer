## Stage 4 - Investigation, Analysis & Verdict (plan mode)

**Without plan mode** (`run-rules.md` sets `plan_mode: file` or forbids plan mode; never the `plan_mode` of `stage-checks.sh options`, which says `file` for every `--no-pr`): do not investigate or write the plan yourself. Call Agent (`general-purpose`, `model: "opus"`, or the `plan_model` of the run rules) to follow `analyze.md` sections 1 to 3, change no code, and write verdict, root cause and plan to `.doer/tickets/<KEY>/plan.md` with the Write tool, ending with one fenced JSON block `{"verdict": ..., "plan": {...}}`. Every correction, crosscheck findings included, is written by an Opus agent with Write or Edit. Copy the block into `bugfix.json` verbatim with step 3's write, and skip steps 1 and 2 and `ExitPlanMode`.

1. Remind: *"Stage 4 runs in plan mode; for the deepest analysis, make sure you're on opusplan."*
2. `EnterPlanMode`, then **read `analyze.md`** (this skill's directory) and follow it: code correlation at `entry_points` using the `evidence[]` already gathered in Stage 3, root cause per `lib/debugging.md`, the `app_bug` vs `not_app_bug` verdict criteria, and the `plan{}` shape. Read-only tools only (`Read`/`Grep`/`Glob`); no `Bash`, the evidence is already on disk in `bugfix.json`.
3. Present **root cause + verdict + plan**; on approval `ExitPlanMode`, then persist per `analyze.md`'s Confirm step (one batched `metadata.sh write`: `verdict` + `plan` + stage 4 complete).

