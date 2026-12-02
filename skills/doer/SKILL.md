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
version: 7.29.0
user-invocable: true
allowed-tools: [Read, Write, Edit, Grep, Glob, Bash, AskUserQuestion, Agent, Skill, EnterPlanMode, ExitPlanMode]
---

# Doer. Ticket Execution Orchestrator

Executes a single ticket end-to-end on a feature branch: 5 sequential stages, a bounded doer/reviewer loop on the build stage, on-device runtime verification via `wk:protologs`, lessons that accumulate across projects. State persists on disk; closing the session is pausing. BDD-style throughout: ACs are captured as Given/When/Then scenarios and tests derive from them (Stage 1, Stage 3), unless the change is trivial/cosmetic.

**Scope:** one ticket, one branch, up to (but not including) PR and deploy.

## Protocols (read once, refer as needed)

| Concern | File |
|---|---|
| Core principles | `${CLAUDE_PLUGIN_ROOT}/lib/principles.md` |
| Transition Sync (unconditional re-hydration per stage transition / resume) | `${CLAUDE_PLUGIN_ROOT}/lib/sync.md` |
| Narration, turn boundaries, AskUserQuestion vs chat, locale | `${CLAUDE_PLUGIN_ROOT}/lib/narration.md` |
| Workspace Guard + per-ticket lock (`lib/helpers/workspace-guard.sh`, run at every entry) | `${CLAUDE_PLUGIN_ROOT}/lib/workspace-guard.md` |
| Doer/Reviewer loop (severity buckets, iteration shapes, read budgets) | `${CLAUDE_PLUGIN_ROOT}/lib/loop.md` |
| `metadata.json` / `bugfix.json` schemas, `.doer/` layout, required fields, write discipline | `${CLAUDE_PLUGIN_ROOT}/lib/state.md` |
| Root-cause discipline for any fix | `${CLAUDE_PLUGIN_ROOT}/lib/debugging.md` |

## Stages

| Stage | File |
|---|---|
| 1. AC + Intake | `${CLAUDE_PLUGIN_ROOT}/skills/doer/stages/01-ac.md` |
| 2. Plan | `${CLAUDE_PLUGIN_ROOT}/skills/doer/stages/02-plan.md` |
| 3. Build (tests + code + review loop) | `${CLAUDE_PLUGIN_ROOT}/skills/doer/stages/03-build.md` |
| 4. Verify (on device, via wk:protologs) | `${CLAUDE_PLUGIN_ROOT}/skills/doer/stages/04-verify.md` |
| 5. Wrapup | `${CLAUDE_PLUGIN_ROOT}/skills/doer/stages/05-wrapup.md` |
| Resume flow | `${CLAUDE_PLUGIN_ROOT}/skills/doer/stages/_resume.md` |
| Aux commands (`status`, `list`, `cleanup-history`) | `${CLAUDE_PLUGIN_ROOT}/skills/doer/stages/_commands.md` |

**Stage transition rule.** Every stage transition and every resume runs the Transition Sync (`lib/sync.md`) as its first action, unconditionally: re-read `metadata.json`, then read ONLY the file for the current stage. One stage file resident at a time; this keeps peak context bounded and re-hydrates instructions after any compaction. A finished stage auto-proceeds to N+1 in the same turn; stopping between stages without an explicit pause is a sync violation, not a resting point.

## Entry-point dispatch

Every `/doer ...` invocation, in order:

1. **Resolve locale** (first action): `LOCALE="$("${CLAUDE_PLUGIN_ROOT}/lib/helpers/preferences.sh" get-locale)"`. All chat output binds to it (persistent state stays English; see `lib/narration.md`).
2. **Route by command:**
   - `/doer list`, `/doer status <ID>`, `/doer cleanup-history <ID>` → read `_commands.md`, execute, end turn.
   - `/doer <ID> [--no-pr]` → strip `--no-pr` from the arguments first (it is not part of the ID), then check `./.doer/tickets/<ID>/metadata.json`:
     - Exists → read `_resume.md` and ONLY that file. Do NOT re-ask intake questions. A `--no-pr` typed here is ignored with a one-line narration: the mode is fixed when the ticket is created and lives in `metadata.no_pr`.
     - Missing → read `01-ac.md` and ONLY that file (intake lives there); hold whether `--no-pr` was given for its Step 3.
3. **Workspace Guard + lock** (ticket-scoped commands only, not `list`/`status`): run `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/workspace-guard.sh" acquire "<TICKET-ID>" doer` (contract: `lib/workspace-guard.md`) before touching metadata.

**Inside MI.** When `MI_SESSION_DATA` is set, publish each question before asking it (`lib/narration.md`, "Questions inside MI").

**Version stamp.** New tickets record `skill_version` from this frontmatter. On resume, `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/metadata.sh" version-check "<TICKET-ID>" "<this frontmatter's version>"` compares the ticket's MAJOR against the current MAJOR; on `incompatible <old> vs <current>` (exit 1), stop and narrate: the ticket was created with an incompatible schema; finish it by hand or recreate it. No auto-migration machinery exists; if a future 7.x change ever needs one, it will be written then.

**Implicit activation:** natural language ("keep going", "pause here") with an active ticket (`status == "in_progress"` under `./.doer/tickets/*/metadata.json`) is a directive to the orchestrator, not a new query. There is no `pause` command: state persists after every Agent return; `stop` / `wait` / `hold on` halts, anything else resumes, except while `.stop` is set (see "Hard stops": a bare `ok` only repeats the blocker).

**Stages cannot be skipped manually.** The only skip path is Stage 1's pre-existing-work detection; the orchestrator decides.

## Hard stops

A run stops on its own, and says why, instead of burning time and money. Claude Code has no turn or USD limit Doer can set from inside a session, so the checks run at the stage boundaries (Transition Sync, `lib/sync.md`, and step 5.5 of `_resume.md`) and after each gate run; a stop takes effect at the next check. The reasons are exactly `budget`, `repeated-failure`, `credential-missing` and `scope`. The budget (`max_turns`, `max_usd`, `timeout_minutes`) comes from the ticket's `run-rules.md`, then the `budget` block of `.doer/config.json`, then the built-in 300 / 20 / 240 (`lib/state.md`).

**gate-check.** After a gate run (Stage 2 `stage-checks.sh plan`; Stage 3 `pre-review`, and the exit-gate suite), each command on its own, never piped or chained:
1. `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/stage-checks.sh" streak "<TICKET-ID>" <gate> --failed <keys> --missing <keys>`. The gates are `plan`, `suite` and `pre-review`; the key of `plan` and `suite` is the gate name and the keys of `pre-review` are `pre-review:<blocker kind>` (`tests`, `lint`, `typecheck`, `scope`, `secrets`, `ac-leak`, `weakened-tests`). Pass every kind with a BLOCKER as failed. A command that is not set is passed as missing, mapped `test_command` to `pre-review:tests`, `lint_command` to `pre-review:lint` and `typecheck_command` to `pre-review:typecheck`.
2. Stage 3 only: `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/stage-checks.sh" scope "<TICKET-ID>" "<base>"`. Exit 2 means the base is unusable or git failed; no plan files at all is a skip, not a stop.
3. `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/stage-checks.sh" budget "<TICKET-ID>"`.

Run all three before acting on the gate result. If any exits 1, call `stop` at most once, for the first in the order budget, scope, repeated-failure: `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/stage-checks.sh" stop "<TICKET-ID>" <reason> --check <name> --error "<text>" --detail "<text>"` (scope adds `--base "<base>"`, a repeated-failure adds `--streak-keys <keys>` with the keys `streak` printed). `--check` carries the key (`pre-review:tests`, `max_usd`, the credential variable name). The `--error` text is the gate's own message: for `plan` the helper's `files_missing`, `files_unexpected`, `ac_uncovered` and failed high-risk assumption ids; for `pre-review` the `detail` of the blocker whose key is the `--check` and of no other; for the suite the `bounded.sh` `status:`, exit code and `fails:` line. Never put the diff text of a `secrets`, `ac-leak` or `weakened-tests` finding in `--error` or `--detail`: `stop` replaces both with `withheld: diff text` for those checks, and nothing else of them is stored or posted. Then narrate the blocker and end the turn. Exit 2 means stop and report, never clear, for every command in this section ("exit 2 means stop and report").

**Stage entry.** `lib/sync.md` and step 5.5 of `_resume.md` run, each on its own, `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/stage-checks.sh" recheck "<TICKET-ID>"` (clears a stop whose cause is gone, exit 1 narrates it and never calls `stop`), then `budget`, then `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/stage-checks.sh" credentials "<TICKET-ID>"` (a ticket tracked in Jira whose token variable, or `jira_auth_email` on Atlassian Cloud, is missing); an exit 1 from `budget` or `credentials` calls `stop` once. Stage 5 is checked at its entry and on a resume, not inside it.

**Clearing a stop.** While `.stop` is set a bare `ok`, an empty reply or an unrelated comment only repeats the blocker and how to clear it; `recheck` runs on `/doer <ID>` or on the dev's explicit instruction to retry. A budget stop clears when the limit is raised in `run-rules.md` (the timeout counts from `created_at`, so a long pause needs it too); a credential stop when the variable is exported; a scope stop by reverting the files and committing the revert as `doer(<TICKET-ID>): revert out-of-scope <path>` (the check reads `base...HEAD`, an uncommitted revert is invisible), or, on the dev's explicit instruction, by one `metadata.sh write` that does append `{path, change: "edit", reason}` to `plan.files`; then `recheck`. A repeated-failure stop clears without a re-run and resets only its gate. The Jira comment on a stop is authorized by the ticket's own criterion (Jira configured, token present, the ticket's `source_url` on the configured Jira); otherwise the stop is only recorded.

## Agent invocation contract

Sub-agents receive the relevant `metadata.json` slices inlined in their prompt (no sidecar reads), write real artifacts directly to the working tree, and return JSON with a `changelog_appendix` plus stage-specific output. Doer agents also return `{"status": "success" | "failed", "summary": "<one line>"}`. Sub-agents never call `AskUserQuestion`; the orchestrator is the sole user-facing voice. Heavy artifact work (planning happens in plan mode; test/code writing, reviewing, log analysis go through Agent) is delegated; the orchestrator itself only does state reads/writes (via `lib/helpers/metadata.sh`, never a direct `Edit`/`Write` on `metadata.json`), deterministic validation, narration, and transitions.

## Error handling

- **Agent error:** narrate it, end turn; the user decides (retry max 3, or pause).
- **Git failure:** narrate, present options (resolve manually, pause, abort stage).
- **Test command unknown:** run `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/stack-detect.sh" detect` first (Rust, SwiftPM and Xcode layouts), offer its non-null commands as the proposal and narrate its `missing_tools` (with their install hints) and `problems`; otherwise ask once. Persist the confirmed commands as `metadata.test_command` (and `lint_command` / `typecheck_command`) via a single `metadata.sh write`.
- **Halt signal:** narrate current position and stop. Resume later with `/doer <ID>`.
