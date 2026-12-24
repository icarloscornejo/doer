---
name: bugfix
description: >-
  End-to-end bug triage from a Jira ticket. Invoke as "/wk:bugfix <jira-url-or-key>"
  (e.g. /wk:bugfix PDE-2779 or a full browse URL). Pulls the ticket (title,
  description, comments), downloads every Charles session (.chls) attached or
  mentioned in text, converts them to .har, distills the signals, digests the
  evidence, asks for entry points, then investigates in plan mode (read-only,
  code correlation and verdict only) to reach a verdict. A real app bug gets
  planned, fixed, and verified on device with /wk:replay (if the scenario needs
  a forced response or flag to reproduce) and /wk:protologs; a bug that is not
  the app's fault (API / CMS / backend / data / env) produces a mini-spike ready
  to post to Jira. Pass --no-pr at start for a branch that merges straight to
  its base branch (no PR description, merge-and-push closing line). Use /wk:doer for planned feature/refactor tickets instead.
version: 7.44.0
user-invocable: true
allowed-tools: [Read, Write, Edit, Grep, Glob, Bash, AskUserQuestion, WebFetch, EnterPlanMode, ExitPlanMode, Skill, Agent]
---

# /wk:bugfix - bug triage pipeline

Doer root: ${CLAUDE_PLUGIN_ROOT}

Here and in every file this skill points at, `${DOER_ROOT}` is that path: write it out in each command and subagent prompt (no shell has the variable). If the line above still shows a variable, the path is two levels above this skill's folder. First command, before the locale: `"${DOER_ROOT}/lib/helpers/engine.py" guide`. It says what `cap:` words and model names mean here; on exit 1 or 2 stop and say why. A `cap:` word with no `guide` output in sight (after compaction) means run it again.

A deterministic pipeline: **Jira ticket → ordered context → investigation (plan mode) → verdict → fix-or-spike**.

- **Best run on the session model** that `guide` prints. Stages 0-3 and 5-6 are mechanical. Stage 4 uses `cap:plan-enter` so the investigation runs on the strongest model; execution drops back on `cap:plan-exit`. The skill cannot force the session model; at the top of Stage 4 it reminds the user, and before Stage 5 `stage-checks.sh plan-model` refuses a plan the planning model did not write. Without plan mode, a subagent on `model: "plan"` writes the verdict and plan. Everything that needs `Bash` (downloads, `.chls` conversion, HAR parsing) runs before Stage 4, in Stages 0-3, since plan mode only reads, as `cap:plan-enter` says. Stage 4 works on the already-gathered evidence and the codebase. With `plan_mode: native` in `run-rules.md` the approved plan is kept in `plan.md`, also for a ticket that runs alone.
- **Single source of truth:** one lean `bugfix.json` per ticket. Heavy raw data (full description, comments, HAR bodies) lives in files on disk and is read **on demand only**, never inlined into the JSON.
- **Jira access** goes through `"${DOER_ROOT}/lib/helpers/jira.sh"`, configured **per-project** at `./.doer/config.json` (git-excluded), via `/wk:setup` or `/wk:jira <url>`. The token is full-env: `$JIRA_PAT` by default, or whatever `jira_token_env` names; never persisted. If `jira.sh config` reports missing `base_url` or `token_present: false`, run the auto-detect pass (candidate env var NAMEs only, never values; see `/wk:setup`'s `SKILL.md`) before giving up and pointing the user at `/wk:setup`.

## Storage layout (hybrid)

```
./.doer/tickets/<KEY>/          # control state (Workspace Guard keeps it out of git)
├── bugfix.json                 # LEAN control file: state + signals + evidence + plan
├── ticket.md                   # raw description + comments (read on demand only)
└── lock.json

~/Downloads/doer/<KEY>/         # heavy artifacts, easy to inspect manually
├── charles/                    # <name>.chls + <name>.har
├── screenshots/                # <name>.png
└── spike.md                    # only when verdict = not_app_bug
```

### `bugfix.json` schema

```json
{
  "ticket_id": "PDE-2779",
  "title": "<summary>",
  "url": "<source_url from jira.sh>",
  "status": "in_progress",
  "current_stage": 0,
  "verdict": null,
  "artifacts_dir": "/Users/<user>/Downloads/doer/PDE-2779",
  "signals": {
    "repro": ["1- ...", "2- ..."],
    "expected": "...", "actual": "...", "env": "qa4",
    "related_tickets": ["PDE-2680"],
    "technical": ["BO-6x3Srun...", "isP13NEnabled"]
  },
  "attachments": [
    {"filename": "x.chls", "kind": "charles", "source": "attachment", "jira_url": "...",
     "path": "charles/x.chls", "har": "charles/x.har", "done": false, "converted": false}
  ],
  "evidence": [],
  "entry_points": [],
  "entry_points_topic": null,
  "plan": null,
  "replay": null,
  "runtime_build_command": null,
  "device_verification": null,
  "no_pr": false,
  "commit_message": null, "pr_description": null,
  "stages": {"0": "pending", "1": "pending", "2": "pending", "3": "pending", "4": "pending", "5": "pending", "6": "pending"},
  "notes": []
}
```

`entry_points[]` can arrive pre-populated from `./.doer/entry-points.json` (per-repo store, see `lib/state.md` and Stage 3 Step 2 below), not just from the dev typing them fresh. `entry_points_topic` holds the matched/chosen topic key from that store when applicable (`null` when `entry_points` is `"search"` or came from an ad hoc answer with no stored topic); Stage 5/6 close uses it to offer refining the stored entry.

`replay` is informational only: `null` when Stage 6 never invoked `/wk:replay`, otherwise a short record of what was forced (`{"technique": "network | flags | both", "summary": "<one line>"}`). `/wk:replay` itself never reads or writes this field; it anchors on the repo's own git history (`PRE_REPLAY_SHA`), not on `bugfix.json`, precisely so it keeps working standalone with no ticket at all.

`runtime_build_command` is the command that builds and runs the app on device (asked once in Stage 6, only when a device tester is set). `device_verification` is `null` unless the device tester ran in Stage 6: `{shadow, outcome: PASS|FAIL|UNCLEAR|UNAVAILABLE, base_build, fails_before, passes_after, verdicts, evidence, note, summary, seconds, cost_usd, recorded_at}`, all redacted, written by `device-tester.sh verify` (`docs/commands.md`, "Device tester").

**Rule:** after each stage, update `bugfix.json` in ONE `"${DOER_ROOT}/lib/helpers/metadata.sh" write "<KEY>" '<filter>' --file bugfix.json` call (`current_stage`, `stages[n]="complete"`, the fields that stage owns, all in the same jq filter). Never `Write`/`Edit` `bugfix.json` directly, and never split one stage's close into two writes: see `lib/state.md`, "Writing metadata.json" (applies equally to `bugfix.json`), for why. Keep it lean; raw text goes to `ticket.md`, network dumps stay as `.har`.

## Stages

Read ONLY the file of the current stage, when you reach it. `stages/0-init.md` is always read first, resumes included; a resume then reads the file of `current_stage`.

| Stage | File |
|---|---|
| 0. Init and resume | `stages/0-init.md` |
| 1. Ingest Jira | `stages/1-ingest.md` |
| 2. Download and convert | `stages/2-download.md` |
| 3. Evidence and entry points | `stages/3-evidence.md` |
| 4. Investigation and verdict | `stages/4-verdict.md` |
| 5. Execute | `stages/5-execute.md` |
| 6. Verify and deliver (`app_bug`) | `stages/6-deliver.md` |

## Notes

- Keep `bugfix.json` lean at all times; this is a token-cost guardrail.
- On resume, trust the `done`/`converted`/stage flags; never redo completed work.
- Every external or irreversible action (posting to Jira) requires an explicit user yes.
- Narration, turn boundaries, and locale follow `lib/narration.md`.
