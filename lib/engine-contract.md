# Engine contract

An engine is the program that runs the model. Doer asks the engine for the capabilities below and for nothing else. What is only true of one engine lives in its file, `lib/engines/<name>.json`.

Nothing is skipped in silence: for each capability an engine meets it, Doer does the fallback below and says so, or Doer stops.

| Id | Doer needs | When the engine cannot |
|---|---|---|
| `subagent` | Start a subagent with a task and a model, and read what it returns. | The main session does the work itself, one role after the other, and says the review was not independent. |
| `ask` | Ask the person a question with options and wait for the answer. | A numbered question in plain chat, and the turn ends. |
| `plan` | Plan before writing: a read-only planning phase with an approval. | The planning model writes `plan.md`; it is approved by a crosscheck, or in chat. This is the `plan_mode: file` path. |
| `models` | One model plans and another one executes. | One model plans and executes. The plan gate default becomes `any`, and Doer says so. |
| `guards` | Run the guard scripts of `hooks/` before a git commit and a git revert. | The main session runs the guard scripts itself before each git commit and git revert, and stops on a deny. |
| `files` | Find Doer's own files from the skill text. | None. Doer stops and says so: without its files there is nothing to run. |
| `usage` | Report what a ticket cost and used. | The cost is recorded as `unknown` with the reason (`cost.sh unknown`) and the budget shows it as unknown. |

## Words the stages use

"Plan mode" is the contract's own word for read-only planning with an approval. Read, Grep, Glob, Edit, Write, Bash and Skill name an action (read a file, search, change a file, run a command, open another skill), which each engine does with what it has.

## Which engine is in use

`WK_ENGINE` forces one. Without it, the engine whose `detect` variables are set in the session is used, and `claude` when none is. Two engines that match are an error that names `WK_ENGINE`. `lib/helpers/engine.py name` prints the answer.

## Login

An engine file may have `login`, for an engine that can also run on a key paid by use: `command` (says how it is logged in), `ok` (the text of a flat-rate login), `paid_env` (variables that hold such a key) and `paid_config` (a pattern of the top of its `config.toml` that picks another provider). `engine.py guide` then prints `login: STOP, <why>` and exits 1 when that key or provider is there, or the command does not say `ok`. It never prints a key.

With transcripts Doer cannot read, nobody can say who wrote a plan: the default of the run rule `plan_model` is `any`.

## Adding an engine

1. Write `lib/engines/<name>.json` with the keys of `claude.json`. Leave out a capability the engine does not have; an unknown capability id is an error.
2. Run `lib/helpers/engine-check <name>`. It prints `meets`, `meets with the fallback` or `missing` for each capability and exits 0 when nothing is missing, 1 when something is, 2 for an unknown engine or a bad file.

No stage changes. The check reads the file against the repo and does not start the engine; the proof in a real session is the regression set (`docs/regression.md`).

The transcript format Doer can read today is `claude-jsonl`. An engine with another one declares it and gets `missing` for `plan` and `usage`, until a parser for it exists, or leaves them out and gets the fallback.
