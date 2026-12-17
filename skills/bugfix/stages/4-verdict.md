## Stage 4 - Investigation, Analysis & Verdict (plan mode)

1. Remind: *"Stage 4 runs in plan mode; for the deepest analysis, make sure you're on opusplan."*
2. `EnterPlanMode`, then **read `analyze.md`** (this skill's directory) and follow it: code correlation at `entry_points` using the `evidence[]` already gathered in Stage 3, root cause per `lib/debugging.md`, the `app_bug` vs `not_app_bug` verdict criteria, and the `plan{}` shape. Read-only tools only (`Read`/`Grep`/`Glob`); no `Bash`, the evidence is already on disk in `bugfix.json`.
3. Present **root cause + verdict + plan**; on approval `ExitPlanMode`, then persist per `analyze.md`'s Confirm step (one batched `metadata.sh write`: `verdict` + `plan` + stage 4 complete).

