# Commands in detail

Every stage of every command. Back to the [README](../README.md).

## Setup

```bash
/wk:setup
```

Guided, three steps: locale (global, personal; optional), Jira base URL for
this project (optional; needed for `/wk:bugfix` and doer's auto-fetch), and the
name of the env var holding your Jira token (defaults to `JIRA_PAT`; only
needed if your token already lives under another name). Or set each piece
individually:

```bash
/wk:locale es        # any ISO 639-1 code. Chat narration only; artifacts stay English. Global.
/wk:jira https://jira.your-company.com   # this project only
export JIRA_PAT="<your Jira PAT>"        # full-token, session-only, never written to disk
```

Locale is global and personal
(`${CLAUDE_CONFIG_DIR:-$HOME/.claude}/wk/preferences.json`, survives plugin
upgrades). Jira config is **per-project** (`./.doer/config.json`,
git-excluded), because different repos can point at different Jira instances.
The token itself is never stored anywhere; only the name of the env var that
holds it.

To keep Doer from writing comments in Jira, add `"jira_comments": false` by hand
to `./.doer/config.json` (one project) or to the global `preferences.json` (every
project); the project value wins. A stopped ticket then keeps the reason in its
folder only, and a bugfix spike stays a file. Without it, comments are on.

The engine (the program that runs the model) is detected from the session.
`WK_ENGINE=<name>` forces one, and `lib/helpers/engine-check <name>` says
whether it meets the contract (`lib/engine-contract.md`). There are two, Claude
Code and Codex (README, "Codex"). Codex started from inside a Claude Code
session matches both and needs `WK_ENGINE`.

To update the plugin: `/plugins` panel, `wk`, Update now; or
`claude plugin update wk@wk` and restart Claude Code.

## `/wk:doer` in 5 stages

```
1 AC + Intake  ->  2 Plan (native plan mode)  ->  3 Build (tests + code + review loop x3)
                                              ->  4 Verify (on device, via protologs)
                                              ->  5 Wrapup (lessons + commit msg + PR desc)
```

- **Stage 1** captures the ticket (paste or Jira auto-fetch), confirms testable
  ACs as Given/When/Then scenarios (BDD-style; a trivial cosmetic change gets a
  plain bullet instead), and detects pre-existing work (plan, tests or code you
  already had skip you ahead).
- **Stage 2** designs the plan in Claude Code's plan mode; your approval is the
  gate. With `--no-pr` (or `plan_mode: file` in the run rules) it writes the plan
  to a file, written by an Opus agent, and crosschecks it instead. The gate reads the
  session transcripts and fails a plan another model wrote (`plan_model: any` in the run
  rules turns that off). Assumptions get mechanical pre-flight checks. The run rule
  `plan_mode: native` uses plan mode also with `--no-pr` and `unattended: true`: the
  approved plan is kept in `plan.md` and the cost record says `plan.how`.
- **Stage 3** is the doer and reviewer loop (max 3 iterations): failing tests
  from the Given/When/Then scenarios first (or regression tests alongside a
  trivial change), then the code, and a reviewer that returns findings in 4
  buckets (BLOCKER, AUTO_FIX, SUGGESTION, INFO); the stage exits only with the
  full suite green. With `--no-pr` a diff under 40 lines with a clean
  pre-review gets no reviewer (`review_skip_lines`).
- **Lessons** live in `WK_LESSONS_DIR`, else `~/.claude*/wk/lessons`;
  `lessons: skip` in the run rules asks no lesson question.
- **Skipping Stage 4 everywhere:** `lib/helpers/preferences.sh set-skip-stages 4`
  (global), `"skip_stages": [4]` in `.doer/config.json` (per project) or a
  `skip_stages: [4]` line in a ticket's run rules; `""` clears the global one.
- **Stage 4** otherwise never auto-skips: it always asks, then instruments the vertical
  slice with `protologs`, you exercise the ACs on device, an analyzer maps logs
  to verdicts, and cleanup is verified.
- **Device tester** (optional, no default): `device_tester: <command>` plus
  `device_tester_app_config: <path>` in the run rules, `.doer/config.json` or the global
  preferences. Stage 4 then runs the tester instead of asking you, and a PASS needs the
  tester and the log analyzer to agree (a disagreement gets one more round, then a stop).
  `unattended: true` makes Stage 4 ask nothing and stop with the question on any
  NOT_EXERCISED AC. `device_tester_shadow: true` runs the tester after Stage 3 when Stage 4
  is skipped by config and only records `stages.4.shadow`; nothing blocks the ticket, but the
  entry gate (`stage-checks.sh transition <ID> entry`) answers `shadow_pending: true` and does not
  skip Stage 4 until that record exists, so the step cannot be forgotten. A ticket with no
  `runtime_build_command`, or whose `ac.on_screen` is `[]`, is recorded as `not_applicable` with
  its reason and nothing waits; so is a diff with no runtime change (`shadow-missing <ID> --base
  <ref>`). For any other ticket the session cannot say why there is no run: `shadow-missing`
  records `unavailable` ("shadow tester step did not run: ...") only when the tester was started
  and answered that it cannot run, else it exits 1 and prints the command to run. `shadow` records
  nothing when no run was tried, and no record is ever overwritten by `shadow-missing`. Doer
  never assumes a tester: no `skip_stages` runs Stage 4, a skip without `device_tester` is plain.
  Contract: `<command> [--app-config <path>]`, request JSON on stdin
  (`ticket`, `acs`, `runtime_build_command`, `marker`, `artifacts_dir`); exit 0 with stdout
  JSON `{verdicts, evidence, logs, recommendation, cost_usd}` (`verdicts` per AC:
  `PASS|FAIL|NOT_EXERCISED`), exit 2 when it cannot run (reason on stderr). Calls live in
  `lib/helpers/device-tester.sh`; the 540 s limit is `DEVICE_TESTER_TIMEOUT`.
  `/wk:bugfix` Stage 6 uses the same option: `device-tester.sh verify <KEY> --base <ref>`
  sends one AC built from the bug signals, with a `phase` of `before` (run in a throwaway
  worktree of the base commit, must show the bug) then `after` (the fix build with the
  injected logs, must not). The redacted result is `device_verification` in `bugfix.json`
  (`PASS`, `FAIL`, `UNCLEAR`, `UNAVAILABLE`, both flags, time, cost). A FAIL returns to
  Stage 5, an unclear result is a question, and `device_tester_shadow: true` only records it.
- **Shadow scorecard**: `lib/helpers/shadow-report.py [--outcomes FILE] REPO_DIR...` prints one
  JSON report, per repo (keyed by folder name) and `total`, from the shadow records under
  `<repo>/.doer/tickets/*`: `stages.4.shadow` (also on a ticket still open) and a shadow
  `device_verification` of a bugfix ticket (`bugfix.json`, else `device-verification.json`).
  Counts: `tickets`, `not_ok` (the tester was unavailable or failed), `runtime_acs`, `PASS`,
  `FAIL`, `NOT_EXERCISED`, `median_seconds` and `cost_per_ticket` (ok records only; a bugfix
  record adds its two runs), `outcomes_checked`, `false_pass`, `false_fail`, `true_fail` (a FAIL verdict whose `correct` is FAIL), `skipped` (unreadable
  files) and `not_applicable` (tickets with nothing to see, left out of every other number). A Stage 4 verdict follows the `combine` rule: ACs come from `ac.in_scope`, a missing
  verdict or a PASS without evidence is NOT_EXERCISED. A bugfix record is one `AC-1`; UNCLEAR
  counts as NOT_EXERCISED on purpose.
  The outcomes file has one JSON line per ticket and AC, filled by the orchestrator from later
  bugs and device checks: `{"ticket": "<ID>", "ac": "AC-1", "correct": "PASS|FAIL"[, "repo": "<folder>"]}`
  (what the AC really did; the last line for a ticket and AC wins). A PASS verdict whose `correct`
  is FAIL is a false PASS, a FAIL whose `correct` is PASS a false FAIL; only PASS and FAIL verdicts
  are checked. `unmatched_outcomes` and `bad_outcomes` count the lines that matched nothing or did
  not parse.
  The criterion is `criterion: {met, failed, thresholds}` per repo, from `shadow_exit` in the
  repo's `.doer/config.json`; `total` uses the defaults (placeholders until DOER-23 sets them):
  `min_tickets` 10, `min_runtime_acs` 30, `min_outcomes` 10, `min_true_fail` 3 (failures the tester
  was right about, so one that always says PASS never meets the rule), `max_false_pass` 0, `max_false_fail` 2,
  `max_not_exercised_pct` 30 (of `runtime_acs`), `max_not_ok_pct` 30 (of `tickets`). Without an
  outcomes file `min_outcomes` fails, so the criterion is never met blind. `criterion.missing_true_fail`
  says how many right failures are still missing, and `criterion.met_without_min_true_fail` whether the
  repo meets the other checks: `true` with `met` false is a repo that only lacks them. Exit 0 whatever the
  criterion says; exit 2 for a missing folder or outcomes file, two repos with one folder name, or a
  malformed config or threshold.
- **Stage 5** validates assumptions, captures lessons into the global pool,
  checks docs, and delivers a copy-paste commit message and PR description
  (with optional auto-squash).

### Day-to-day

| Command | Description |
|---|---|
| `/wk:doer <TICKET-ID>` | Start new or resume (auto-detected). |
| `/wk:doer <TICKET-ID> --no-pr` | Start a ticket on a branch that merges straight to the base branch: Stage 5 still squashes to one commit, skips the PR description, and closes with "merge and push when you approve". Per ticket, stored in the ticket, ignored on resume. `/wk:bugfix <KEY> --no-pr` does the same. |
| `/wk:doer status <TICKET-ID>` | Current stage, loop state, blockers. |
| `/wk:doer list` | All tickets (doer and bugfix) under `./.doer/tickets/`. |
| `/wk:doer cleanup-history <TICKET-ID>` | Scrub `.doer/` from branch history (auto-offered at wrapup). |

Stopping: close the session (state persists after every step) or write `stop`,
`wait` or `hold on`. Anything else at a turn boundary means "continue". Resume
anytime with `/wk:doer <TICKET-ID>`.

## `/wk:bugfix` in 7 stages

```
0 Init -> 1 Ingest Jira -> 2 Gather attachments -> 3 Digest evidence + entry points
       -> 4 Investigate (plan mode) -> verdict -> 5 Fix OR mini-spike -> 6 Verify on device
```

- Designed to run in **opusplan**: the mechanical stages run cheap, the
  investigation runs on the strongest model. Without plan mode an Opus agent writes the
  verdict and plan, and Stage 5 does not start until `stage-checks.sh plan-model` sees
  that Opus wrote them. The run rule `plan_mode: native` uses plan mode also for a ticket
  that runs alone and keeps the approved plan in `plan.md`.
- **Stage 2** is opportunistic: whatever evidence the ticket happens to have
  gets pulled in; a ticket with nothing attached just moves on to Stage 3.
  Network captures (Charles `.chls`, converted to `.har` via `makehar` or
  Charles.app when available) and screenshots are the common case, not a
  requirement.
- **Stage 3** digests the evidence by grepping for the ticket's technical
  signals, never read whole, before plan mode starts, so Stage 4 never needs
  `Bash`. It also recovers known investigation entry points for the ticket's
  topic from the per-repo `./.doer/entry-points.json` store (a "for X always
  start at file Y" mapping the dev builds up over tickets) and offers them by
  default, instead of asking cold every time.
- **The verdict is data-driven:** `app_bug` leads to plan, fix and `protologs`
  verification; `not_app_bug` (API, CMS, backend, data, env) leads to an
  evidence-first mini-spike in Jira markup, posted as a comment only with your
  explicit yes (never with `jira_comments: false`).

Control state lives in `./.doer/tickets/<KEY>/` (never reaches git); heavy
artifacts (network captures, screenshots, the spike) in `~/Downloads/doer/<KEY>/`
for easy manual inspection.

## `/wk:replay`

Emulates a bug scenario at full fidelity directly in the app's own source, so
it reproduces on a device regardless of the actual backend content, feature
flags, or A/B bucket.

- **Not a proxy, not an interceptor, not a mock server:** the forced data flows
  through the app's own parser and mappers, so the injection point is the
  deserialization seam (the app's own call site plus its own configured Gson,
  Moshi or kotlinx instance), never the transport layer.
- **Two techniques, combinable:** a captured Charles or HAR response forced at
  that seam, or an internal flag or kill switch forced at its read site.
- **Runs only after the real fix is already committed**, so its
  `[TEMP] REPLAY` commit's diff contains only the forced scaffolding.
- Exactly two log lines per forced site (`PROTOLOG_RESPONSE - `, entry and
  applied), never protologs' full density.
- `/wk:bugfix` Stage 6 offers it before `/wk:protologs`, but it works
  standalone in any repo with no dependency on `bugfix.json`.
- `cleanup` reverts its own commits (never protologs'), verified by a
  restore-equality check so a text-based fallback can catch the deletions the
  injection makes, not just additions.

## `/wk:protologs`

Instruments a targeted diagnostic slice of your current diff: entry point, then
boundary, then observable result, capped at 3 hops upward and cut at the first
external boundary downward.

- **Flat density:** function entry and exit, branches taken, catches, plus
  collections, nullables, suspend points and emits only when the value sits on
  the verified data path, using only the language's basic stdout with the tag
  `PROTOLOG - `.
- Hops cut by the hop budget are reported, not silently dropped, and you can
  ask for an extra round on any of them.
- Backs up the pre-inject state to /tmp, compiles what it touched, and prints
  the filter command (`adb logcat | grep "PROTOLOG - "`).
- `cleanup` deletes every tagged line, restores files it touched outside your
  diff, and verifies zero trace remains. Never commits or pushes.
