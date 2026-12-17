## Stage 0 - Init & Resume

1. Parse the ticket **KEY** from the argument (full URL or bare key; regex `[A-Z]+-\d+`). Strip an optional `--no-pr` first (it is not part of the key) and hold whether it was given.
2. If `./.doer/tickets/<KEY>/bugfix.json` exists → **resume**: a `--no-pr` typed here is ignored with a one-line narration (the mode is fixed at creation and lives in `no_pr`; a file without the field is the PR flow). Read it, announce `current_stage`, jump to the next incomplete stage. Never redo work flagged `done`. First register this session for cost: `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/cost.sh" enter "<KEY>" --file bugfix.json` (writes only when the session is not yet in `cost_sessions`).
3. Otherwise run `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/workspace-guard.sh" acquire "<KEY>" bugfix` (contract: `lib/workspace-guard.md`), then create the folders and the initial `bugfix.json` (`status=in_progress`, `current_stage=0`, all stages pending, `artifacts_dir` set to the expanded absolute path, `/Users/<user>/Downloads/doer/<KEY>`, never a literal `$HOME`; `no_pr` true only when `--no-pr` was given, else false). `cost.sh enter` runs before `init` and leaves `cost-entry.json` for it; `--track-cost` adds `cost_sessions` with the current session:
   ```bash
   mkdir -p "$HOME/Downloads/doer/<KEY>/charles" "$HOME/Downloads/doer/<KEY>/screenshots" ".doer/tickets/<KEY>"
   "${CLAUDE_PLUGIN_ROOT}/lib/helpers/cost.sh" enter "<KEY>"
   echo '<full JSON document>' | "${CLAUDE_PLUGIN_ROOT}/lib/helpers/metadata.sh" init "<KEY>" --file bugfix.json --track-cost
   ```
4. Verify Jira access: `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/jira.sh" config`. On missing `base_url` or absent token, run the auto-detect pass (`jira.sh detect-token-env` for candidate env var NAMEs, plus project memory, never values); if nothing resolves, stop and point the user at `/wk:setup`.

