# Regression set of past tickets

Changes to Doer, its prompts or the model are measured, not guessed. A frozen set of closed tickets is replayed through the current Doer in isolated workspaces and scored on the accepted change's tests, which the agent never sees. Two runs are then compared side by side.

Everything lives in `lib/helpers/regression.py` (Python 3 standard library only). Frozen cases are data under `regression/cases/<id>/case.json`. Runs, the clone map and private words live outside the repo in `$DOER_REGRESSION_HOME` (default `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/wk/regression`).

## Freeze a case

```bash
regression.py freeze <repo-name> <path-to-clone> <accepted-commit>... [--base <commit>] [--ticket-file <file>]
```

- Only repos whose content may be public are accepted (doer, plan-mode-crosscheck, claude-multi-instance, Claude-Status-Line, icarloscornejo.com) and only repos with a test command in the helper (doer, Claude-Status-Line). Work and client repos can never enter the set.
- A case stores the base commit, the accepted commit, the ticket text, the criteria and the paths of the accepted tests. It never stores test text and no test command: the command is derived when it runs, from a table in the helper.
- The base is the first parent. Use `--base` when the tests landed in an earlier commit than the implementation (a tests-first pair); it must be an ancestor.
- The ticket text is the commit subject and body plus only the bold lead phrase of each changelog bullet the commit added. `--ticket-file` (one commit) replaces it with curated text from the original ticket (`title`, `description`, `criteria`). The changelog still describes the result, so some of the solution leaks into the text. That is a known limit.
- Freeze refuses text with a ticket key other than `DOER-<n>` (`UTF-8`, `OOS-<n>` are excused), a criterion label, squash-gate marker text, or a word listed in `deny.txt` (one private word per line, kept in `$DOER_REGRESSION_HOME`, never in the repo).
- It then proves the case is not vacuous: the accepted tests must fail on the base files (exit 1; any other failure to start is an error and refuses the case) and pass on the accepted files. It prints the base FAIL lines so you can read why it was red, and `plugin-identical: <file>` for a changed file that equals the current plugin's file (such a case can end as `copied`, you may drop it).
- Ids are `<repo>-<NNN>`, assigned by a counter, never derived from a commit. Freezing the same accepted commit again keeps its id.

## Run

```bash
regression.py run (--case <id> | --all) --agent-cmd '<command>' [--run-id <id>] [--timeout 1800] [--score-timeout 900]
```

There is no default agent: `--agent-cmd` is required, because confining the agent process (filesystem, network) is the operator's job. Per case the runner:

1. Builds a workspace from the base commit: a fresh one-commit repository with `main` at the base and the agent on branch `work`, no remote and no later history. This replaces the criterion's "isolated worktree" on purpose: a worktree shares the object database, so the accepted commit would stay reachable with `git log --all`.
2. Copies the working-tree `.claude-plugin`, `skills`, `lib` and `hooks` into a per-case plugin copy with an empty `lessons/` and the Doer version stamped with the copy's hash. No tests, history, case files or docs are in it.
3. Writes the prompt outside the workspace (`/wk:doer <case-id> --no-pr`, the ticket text, the test command, an answer for every question Doer asks, stop at the end of Stage 3).
4. Runs your command in its own session with a scrubbed environment (PATH, HOME, LANG, TERM, CLAUDE_CONFIG_DIR, `DOER_PROMPT_FILE`, `DOER_PLUGIN_DIR`, `WK_LESSONS_DIR`, `WK_PREFERENCES_FILE`, a dead `WK_GH_BIN`, and git configuration pointed at nothing; no token in the environment). Filesystem and stored logins are only kept out of reach by your sandbox, see below. The whole process group is killed on timeout and after any exit.
5. Decides in this order: a timeout, a non-zero exit or `is_error` in the JSON is `error` (not scored); no completed Stage 3 in the workspace metadata is `error`; a `skill_version` that is not the copy's is `error` (the plugin copy was not loaded); a changed file identical to a plugin file is `copied`; otherwise the case is scored.
6. Scores a copy of the files: `tests/`, `test/`, `test-helpers/`, `CHANGELOG.md` and `lib/state.md` are replaced with the accepted commit's, so agent-edited runners and documentation wording cannot decide the result, then the derived command runs under a temp HOME with the same scrubbed environment (minus the config dir and the plugin and prompt variables). Exit 0 is `pass`, exit 1 is `fail`, anything else or a timeout is `error`. Required tools (`jq`, `git`, `bash`, `python3` as the repo needs) are checked first.

`results.json` is rewritten atomically after each case with the run id, the agent command, the plugin, corpus and scorer hashes, the Doer version, the model, the planned ids, `complete`, and per case the status, cause, agent exit code, seconds and cost. Cost is `total_cost_usd` from the agent's JSON (0 counts), else null. The runner starts no push, merge or tracker call, and the agent has no token, no remote and a dead `gh`.

### Command template

Read the prompt in the outer shell, then wrap the agent in an operator sandbox. Block `$DOER_REGRESSION_HOME` except this case's workspace and plugin copy, and block the clone paths and the source repos:

```bash
regression.py run --all --run-id baseline-1 --agent-cmd \
  'claude -p --model <model-id> --output-format json --plugin-dir "$DOER_PLUGIN_DIR" \
     --permission-mode acceptEdits --allowedTools Read Edit Write Bash Glob Grep Agent Skill \
     --disallowedTools AskUserQuestion --strict-mcp-config "$(cat "$DOER_PROMPT_FILE")"'
```

On macOS wrap that with `sandbox-exec -f <profile>` whose profile denies reads under `$DOER_REGRESSION_HOME` and the clone paths except the case's own two directories. Pin `--model`: the procedure below needs the same model across runs.

### Residual limits

- The agent still runs as you. Without a wrapper its Bash tool can read your home directory, the clone map and the source clones, and use stored logins.
- Scoring runs agent-written code (the accepted suites execute the agent's `lib/` files) outside your wrapper. The scoring environment has no token and a temp HOME, but it is not a sandbox.
- The current Doer's own `lib/`, `skills/` and `hooks/` are the plugin under test, so for a Doer case the final state of an old change may already be in the plugin copy. The `copied` check catches an exact copy, not a reworded one.
- Exact-wording checks on files other than `CHANGELOG.md` and `lib/state.md` still decide a case.
- The headless flow (plan mode tools, Agent dispatches, authentication through HOME, an installed `wk` plugin loading next to `--plugin-dir`) is not tested here. The version stamp turns "the copy was not loaded" into an `error`, never into a silent pass.
- The set is small, mostly Doer cases, and runs are not deterministic.

## Compare two runs

```bash
regression.py report <run-a> <run-b>
```

Each argument is a run id or a path to a `results.json`. It prints one header per run (agent command, plugin hash, model, `complete` or `INCOMPLETE`), `DIFFERENT CORPUS` or `DIFFERENT SCORER` when the hashes differ, one row per case with both statuses, seconds and cost, a verdict (`REGRESSED` pass to fail, `FIXED` fail to pass, `UNSCORED` pass to error or copied) and the totals of both runs. A cost total ends in `?` when a case has no cost. A missing or invalid input exits 1.

## Private sets

A set built from your own projects must not live in this repo. Keep the manifest (tickets, parent and solution commits, test commands, hidden paths) and every result in a private folder, and run the generic runner against it:

```bash
rerun.py check   --manifest M --work-dir W
rerun.py run     --manifest M --results R --work-dir W --variant NAME=REF [--usage-command CMD]
rerun.py compare --results R
```

`check` builds each workspace and proves the setup and test commands work before any agent runs. `run` executes one cell at a time (never in parallel), stops with exit 3 when the usage command reports a window past the threshold, and with exit 4 when the calibration stamp does not match. `compare` prints `keep`, `drop` or `not decided` per variant from the noise band of the baseline repeats.

Residual limits of the runner: the sandbox profile denies the answer stores, the ticket repos and the credentials it knows, but does not block the network; the agent writes the tree that the hidden command scores, so list every harness file the hidden command loads in `trusted_paths`; a process that leaves its process group with `setsid` escapes the kill; the budget and usage checks run between cells, not inside one.

## Removing harness pieces for a new model

Do this with each new model, one harness piece at a time (a hook, a gate, a stage rule, a prompt paragraph):

1. Run one real case first, a calibration run, and check that the headless flow reaches the end of Stage 3 and that the plugin copy was the one loaded. Fix the command until it does; never take a baseline before.
2. Baseline: run the full set 3 times with the unmodified harness, same model, same corpus and same scorer. The mean pass count of those runs is the baseline mean, and their spread is the noise you are working in.
3. Remove one piece. Run the full set 3 times, with the same model, corpus hash and scorer hash as the baseline.
4. Rule: keep the removal only if the mean pass count over 3 complete runs is at least the baseline mean and the mean of errors plus copied is not higher. Otherwise restore the piece. The repeats measure noise, they are never an excuse to accept a drop.
5. A kept removal becomes the new baseline for the next piece. If a contract test under `tests/` fails because it guards the removed piece, update that test in the same step.
6. Write each decision (piece, baseline mean, new mean, kept or restored) in the CHANGELOG.

Runs with a different model, corpus hash or scorer hash are not comparable: start a new baseline.
