---
name: doer
description: >-
  Ticket execution orchestrator. Takes a pre-defined ticket (feature, bug,
  refactor) from acceptance criteria to implementation-ready code on a feature
  branch, in 5 stages. Invoke with "/doer <TICKET-ID>" to start a new ticket or
  resume an existing one (auto-detected). Other entry points: "/doer status <ID>",
  "/doer list", "/doer cleanup-history <ID>". Also
  activates implicitly when the user references an active /doer ticket in
  natural language ("continue", "pause", "keep going with ABC-123"). Stops
  before PR and deploy. Pass --no-pr at start ("/doer <ID> --no-pr") for a
  branch that merges straight to its base branch: no PR description, and the closing line
  says merge and push. For bug triage from a Jira ticket use /wk:bugfix instead.
  For locale or Jira config use /wk:setup, /wk:locale, or /wk:jira instead.
version: 7.45.0
user-invocable: true
allowed-tools: [Read, Write, Edit, Grep, Glob, Bash, AskUserQuestion, Agent, Skill, EnterPlanMode, ExitPlanMode]
---

# Doer. Ticket Execution Orchestrator

Doer root: ${CLAUDE_PLUGIN_ROOT}

Here and in every file this skill points at, `${DOER_ROOT}` is that path: write it out in each command and subagent prompt (no shell has the variable). If the line above still shows a variable, the path is two levels above this skill's folder. First command, before the locale: `"${DOER_ROOT}/lib/helpers/engine.py" guide`. It says what `cap:` words and model names mean here; on exit 1 or 2 stop and say why. A `cap:` word with no `guide` output in sight (after compaction) means run it again.

Executes a single ticket end-to-end on a feature branch: 5 sequential stages, a bounded doer/reviewer loop on the build stage, on-device runtime verification via `wk:protologs`, lessons that accumulate across projects. State persists on disk; closing the session is pausing. BDD-style throughout: ACs are captured as Given/When/Then scenarios and tests derive from them (Stage 1, Stage 3), unless the change is trivial/cosmetic.

**Scope:** one ticket, one branch, up to (but not including) PR and deploy.

## Protocols (read once, refer as needed)

| Concern | File |
|---|---|
| Core principles | `${DOER_ROOT}/lib/principles.md` |
| Transition Sync (unconditional re-hydration per stage transition / resume) | `${DOER_ROOT}/lib/sync.md` |
| Narration, turn boundaries, cap:ask vs chat, locale | `${DOER_ROOT}/lib/narration.md` |
| Workspace Guard + per-ticket lock (`lib/helpers/workspace-guard.sh`, run at every entry) | `${DOER_ROOT}/lib/workspace-guard.md` |
| Doer/Reviewer loop (severity buckets, iteration shapes, read budgets) | `${DOER_ROOT}/lib/loop.md` |
| `metadata.json` / `bugfix.json` schemas, `.doer/` layout, required fields, write discipline | `${DOER_ROOT}/lib/state.md` |
| Root-cause discipline for any fix | `${DOER_ROOT}/lib/debugging.md` |

## Stages

| Stage | File |
|---|---|
| 1. AC + Intake | `${DOER_ROOT}/skills/doer/stages/01-ac.md` |
| 2. Plan | `${DOER_ROOT}/skills/doer/stages/02-plan.md` |
| 3. Build (tests + code + review loop) | `${DOER_ROOT}/skills/doer/stages/03-build.md` |
| 4. Verify (on device, via wk:protologs) | `${DOER_ROOT}/skills/doer/stages/04-verify.md` |
| 5. Wrapup | `${DOER_ROOT}/skills/doer/stages/05-wrapup.md` |
| Resume flow | `${DOER_ROOT}/skills/doer/stages/_resume.md` |
| Aux commands (`status`, `list`, `cleanup-history`) | `${DOER_ROOT}/skills/doer/stages/_commands.md` |

**Stage transition rule.** Every stage transition and every resume runs the Transition Sync (`lib/sync.md`) as its first action, unconditionally: re-read `metadata.json`, run the transition check, then read ONLY the file for the current stage (on a resume the stage file is read only at `_resume.md` step 7, after that check). One stage file resident at a time; this keeps peak context bounded and re-hydrates instructions after any compaction. A finished stage auto-proceeds to N+1 in the same turn; stopping between stages without an explicit pause is a sync violation, not a resting point.

## Entry-point dispatch

Every `/doer ...` invocation, in order:

1. **Resolve locale** (first action): `LOCALE="$("${DOER_ROOT}/lib/helpers/preferences.sh" get-locale)"`. All chat output binds to it (persistent state stays English; see `lib/narration.md`).
2. **Route by command:**
   - `/doer list`, `/doer status <ID>`, `/doer cleanup-history <ID>` → read `_commands.md`, execute, end turn.
   - `/doer <ID> [--no-pr]` → strip `--no-pr` from the arguments first (it is not part of the ID), then check `./.doer/tickets/<ID>/metadata.json`:
     - Exists → read `_resume.md` and ONLY that file. Do NOT re-ask intake questions. A `--no-pr` typed here is ignored with a one-line narration: the mode is fixed when the ticket is created and lives in `metadata.no_pr`.
     - Missing → read `01-ac.md` and ONLY that file (intake lives there); hold whether `--no-pr` was given for its Step 3.
3. **Workspace Guard + lock** (ticket-scoped commands only, not `list`/`status`): run `"${DOER_ROOT}/lib/helpers/workspace-guard.sh" acquire "<TICKET-ID>" doer` (contract: `lib/workspace-guard.md`) before touching metadata.

**Inside MI.** When `MI_SESSION_DATA` is set, publish each question before asking it (`lib/narration.md`, "Questions inside MI").

**Version stamp.** New tickets record `skill_version` from this frontmatter. On resume, `"${DOER_ROOT}/lib/helpers/metadata.sh" version-check "<TICKET-ID>" "<this frontmatter's version>"` compares the ticket's MAJOR against the current MAJOR; on `incompatible <old> vs <current>` (exit 1), stop and narrate: the ticket was created with an incompatible schema; finish it by hand or recreate it. No auto-migration machinery exists; if a future 7.x change ever needs one, it will be written then.

**Implicit activation:** natural language ("keep going", "pause here") with an active ticket (`status == "in_progress"` under `./.doer/tickets/*/metadata.json`) is a directive to the orchestrator, not a new query. There is no `pause` command: state persists after every subagent return; `stop` / `wait` / `hold on` halts, anything else resumes, except while `.stop` is set (see "Hard stops": a bare `ok` only repeats the blocker).

**Stages cannot be skipped manually.** The skip paths are Stage 1's pre-existing-work detection and a configured Stage 4 skip (`skip_stages`, recorded by `transition`, never by hand).

## Hard stops

A run stops on its own, and says why, instead of burning time and money. Doer cannot count on the engine to stop a run at a limit, so the checks run at the stage boundaries (Transition Sync, `lib/sync.md`, and step 5.5 of `_resume.md`) and after each gate run; a stop takes effect at the next check. The reasons are exactly `budget`, `repeated-failure`, `credential-missing` and `scope`. The budget (`max_turns`, `max_usd`, `timeout_minutes`) comes from the ticket's `run-rules.md`, then the `budget` block of `.doer/config.json`, then the built-in 300 / 20 / 240 (`lib/state.md`).

**gate-check.** After a gate run (Stage 2 `stage-checks.sh plan`; Stage 3 `pre-review`, and the exit-gate suite), ONE call, on its own, never piped or chained: `"${DOER_ROOT}/lib/helpers/stage-checks.sh" transition "<TICKET-ID>" <gate>`, with `<gate>` one of `plan`, `suite`, `pre-review`:
- `plan`: add `--failed plan --error "<text>"` when the check exited 1 (the text: `files_missing`, `files_unexpected`, `ac_uncovered`, failed high-risk assumption ids, and the `plan gate:` line of stderr).
- `suite`: add `--failed suite --error "<text>"` when the suite failed (the text: the `bounded.sh` `status:`, exit code and `fails:` line).
- `pre-review`: add `--base "<base>" --result <file holding the pre-review JSON>`. It derives the keys itself (`pre-review:<blocker kind>` as failed; a command in `missing[]` as missing, `test_command` to `pre-review:tests`, `lint_command` to `pre-review:lint`, `typecheck_command` to `pre-review:typecheck`) and takes the stored error from the chosen key only.

It runs recheck, budget, credentials, the failure streak and (with `--base`) scope, then records at most one `stop`, the first of budget, credential-missing, scope, repeated-failure. A `secrets`, `ac-leak` or `weakened-tests` error is stored and posted as `withheld: diff text`. Exit 1: narrate the blocker and end the turn. Exit 2 means stop and report, never clear ("exit 2 means stop and report"); Exit 2 means the base is unusable or git failed when `--base` was given.

**Stage entry.** `lib/sync.md` and step 5.5 of `_resume.md` run `"${DOER_ROOT}/lib/helpers/stage-checks.sh" transition "<TICKET-ID>" entry` once (it covers a Jira ticket whose token variable, or `jira_auth_email` on Atlassian Cloud, is missing). Stage 5 is checked at its entry and on a resume, not inside it. The single commands `recheck`, `budget`, `credentials`, `streak`, `scope` and `stop` stay available; a `"${DOER_ROOT}/lib/helpers/stage-checks.sh" stop` by hand is never needed after `transition`, and `"${DOER_ROOT}/lib/helpers/stage-checks.sh" recheck "<TICKET-ID>"` is how the dev retries a cleared cause. `stop` is called at most once per gate-check.

**Run options.** `"${DOER_ROOT}/lib/helpers/stage-checks.sh" options "<TICKET-ID>"` prints `commit_message`, `plan_mode`, `skip_stages`, `gate_lock`, `pre_review_is_gate`, `device_tester`, `device_tester_shadow`, `unattended` and `plan_model` (`lib/state.md`, "Run options"); stages read it instead of parsing run rules.

**Clearing a stop.** While `.stop` is set a bare `ok`, an empty reply or an unrelated comment only repeats the blocker and how to clear it; `recheck` runs on `/doer <ID>` or on the dev's explicit instruction to retry. A budget stop clears when the limit is raised in `run-rules.md` (the timeout counts from `created_at`, so a long pause needs it too); a credential stop when the variable is exported; a scope stop by reverting the files and committing the revert as `doer(<TICKET-ID>): revert out-of-scope <path>` (the check reads `base...HEAD`, an uncommitted revert is invisible), or, on the dev's explicit instruction, by one `metadata.sh write` that does append `{path, change: "edit", reason}` to `plan.files`; then `recheck`. A repeated-failure stop clears without a re-run and resets only its gate. The Jira comment on a stop is authorized by the ticket's own criterion (Jira configured, token present, the ticket's `source_url` on the configured Jira, and `jira_comments` is not `false`); otherwise the stop is only recorded.

## Subagent invocation contract

Sub-agents receive the relevant `metadata.json` slices inlined in their prompt (no sidecar reads), write real artifacts directly to the working tree, and return JSON with a `changelog_appendix` plus stage-specific output. Doer subagents also return `{"status": "success" | "failed", "summary": "<one line>"}`. Sub-agents never use `cap:ask`; the orchestrator is the sole user-facing voice. Reviewing and log analysis go through `cap:subagent`; a plan file is written and corrected by a subagent on `model: "plan"` and plan mode plans in the orchestrator (`02-plan.md`); writing tests and code happens in the orchestrator; the orchestrator itself only does state reads/writes (via `lib/helpers/metadata.sh`, never a direct `Edit`/`Write` on `metadata.json`), deterministic validation, narration, and transitions.

## Error handling

- **Subagent error:** narrate it, end turn; the user decides (retry max 3, or pause).
- **Git failure:** narrate, present options (resolve manually, pause, abort stage).
- **Test command unknown:** run `"${DOER_ROOT}/lib/helpers/stack-detect.sh" detect` first (Rust, SwiftPM and Xcode layouts), offer its non-null commands as the proposal and narrate its `missing_tools` (with their install hints) and `problems`; otherwise ask once. Persist the confirmed commands as `metadata.test_command` (and `lint_command` / `typecheck_command`) via a single `metadata.sh write`.
- **Halt signal:** narrate current position and stop. Resume later with `/doer <ID>`.
