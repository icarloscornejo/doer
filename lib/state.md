# State: Schemas and Layout

Single source of truth for on-disk state. Control state is lean JSON; raw text and heavy artifacts live in files read on demand, never inlined into the JSON.

## Layout

```
${DOER_ROOT}/                 # plugin install (cross-project)
├── skills/{doer,bugfix,protologs,replay}/
├── lib/                               # protocols + helpers
└── lessons/{slug}.md                  # GLOBAL lessons pool, cross-project

<engine config folder>/wk/
└── preferences.json                   # locale only (personal, same in every repo); survives plugin upgrades

./.doer/                               # per-repo, excluded via .git/info/exclude
├── config.json                       # per-project Jira config (schema below)
├── entry-points.json                 # per-repo bugfix entry-point map (schema below)
├── wk-session-{pid}.json             # session marker (lib/helpers/session.sh), scopes PreToolUse guards
└── tickets/{TICKET-ID}/
    ├── metadata.json                  # doer tickets (schema below)
    ├── bugfix.json                    # bugfix tickets (schema in skills/bugfix/SKILL.md)
    ├── ticket.md                      # bugfix only: raw Jira description + comments
    ├── run-rules.md                   # optional, written by the dev or KESTRA: budget override lines (see "Hard stops state")
    ├── plan.md                        # the plan an agent wrote (plan_mode file), or the approved plan kept by plan-model with the run rule plan_mode: native; the session never edits it
    ├── ac-draft.json                  # Stage 1 scratch (skills/doer/stages/01-ac.md), deleted at Step 6
    ├── lesson-issue-<slug>.json       # prepared issue for a general lesson (05-wrapup.md step 2), deleted after the step 2 write
    ├── lesson-issue-<slug>.json.result # outcome of the send: `attempting` or the final line; kept, it is the resume guard
    ├── mi-state.json                  # only inside MI (MI_SESSION_DATA set): the open question, gate runs and last budget figures behind the snapshot of lib/helpers/mi-snapshot.py; the question is stored as asked, in the chat language, the one exception to English state
    └── lock.json                      # per-ticket lock (workspace-guard.md)

~/Downloads/doer/{TICKET-ID}/          # bugfix only: heavy artifacts
├── charles/  *.chls + *.har
└── screenshots/
```

## preferences.json

```json
{"locale": "es"}
```

Read and written only through `lib/helpers/preferences.sh`. Global and personal: the same locale applies whichever repo you're in. It also holds the global level of `skip_stages`, `device_tester` and `jira_comments`.

## .doer/wk-session-{pid}.json

```json
{"pid": 12345, "host": "example.local", "skill": "doer", "touched_at": 1737100000}
```

Read and written only through `lib/helpers/session.sh` (`start <skill>`, `stop`). One file
per live wk session in this repo, named by the session's long-lived claude process pid
(`$PPID` as seen by the session, same value the hook sees as its own `$PPID`). This
plugin's PreToolUse guards (`hooks/*.sh`) check for a live marker before doing anything
else, so a normal session with the plugin installed but no wk skill active is
never affected by them. Written by `lib/workspace-guard.md` step 4 (doer/bugfix) and by
`skills/protologs/SKILL.md` (standalone); released at each skill's wrapup, or pruned on
the next `start` in this repo if the process died without cleaning up.

## .doer/config.json

```json
{"jira_base_url": "https://jira.example.com", "jira_token_env": "JIRA_PROD_PAT", "jira_auth_email": null}
```

The Jira keys are read and written only through `lib/helpers/jira.sh` (`set-url`, `set-token-env`, `set-auth-email`, `config`); an optional hand-edited `budget` object (`max_turns`, `max_usd`, `timeout_minutes`) holds the per-project budget defaults and is read by `stage-checks.sh budget` (see "Hard stops state"). Per-project: different repos can point at different Jira instances. `jira_token_env` names the environment variable holding the token (default `JIRA_PAT` if absent); the token itself is never persisted, only its env var's name. `jira_auth_email` is optional and switches auth from Bearer (Jira Server/DC) to HTTP Basic `email:token` (required for Atlassian Cloud, `*.atlassian.net`). Set up guided via `/wk:setup`, or one-shot via `/wk:jira <url>`.

Optional, hand-edited `jira_comments`: `false` means Doer posts no comment in Jira (a hard stop is only recorded in the ticket, a bugfix spike stays a file); anything else, or absent, keeps them on. It resolves as this file, then the global `preferences.json`, and `jira.sh config` reports it as `comments`.

## .doer/entry-points.json

```json
{
  "version": 1,
  "entries": [
    {
      "topic": "home page offer banner",
      "keywords": ["offer banner", "hpmktg", "promotionlist", "home"],
      "paths": ["app/.../GetHomeUseCaseImpl.kt", "app/.../GetTransformedBeautyOffersContentUseCaseImpl.kt"],
      "note": "seccion CMS-driven, arrancar por el use case",
      "captured_from": ["PDE-2917"],
      "updated_at": "<ISO8601>"
    }
  ]
}
```

Read and written only through `lib/helpers/entrypoints.sh` (`match`, `list`, `save`, `forget`). Per-repo, used by `skills/bugfix/SKILL.md` Stage 3 to recover and offer known investigation entry points for a topic the dev has already mapped in a previous ticket. `captured_from` accumulates the ticket keys that confirmed or extended the entry; a path is validated (`test -f`) at recovery time and dropped/flagged if it no longer exists, since staleness here means the file moved or was renamed, not that the skill's pipeline shape changed.

This is a **different mechanism** from the cross-project lessons pool (`{slug}.md` in the folder `lessons.sh dir` prints): a lesson is narrative (`What happened / Why it matters / Takeaway`) and applies across any repo; an entry point is a structured topic-to-file-path mapping that is only ever valid in this exact checkout, so it lives per-repo in `.doer/`, not in the plugin install.

## Lessons pool and lesson issues

A lesson is `{slug}.md` in `WK_LESSONS_DIR`, else `<engine config folder>/wk/lessons` (the first use copies what the installed plugin versions still hold). It keeps its shape (slug, captured_from, captured_at, skill_version, when_it_applies, then What happened / Why it matters / Takeaway) plus two frontmatter lines written at capture (`05-wrapup.md` step 2): `scope: general|project` and, for a general lesson only, `stage: <1-5>`. A lesson without `scope` (every lesson saved before 7.21.0) is a project lesson. `lessons.sh` only reads `skill_version`, so the new lines change nothing for pruning, and `lessons.sh find` leaves the frontmatter out of its match.

A `general` lesson (about Doer itself) is also reported as an issue on github.com/icarloscornejo/doer by `lib/helpers/lesson-issue.py`, with the user's own `gh` login and only after the user sees the exact text and says yes. `prepare` writes `.doer/tickets/<ID>/lesson-issue-<slug>.json` (action, repo, slug, stage, skill_version, account, number, title, text, sha256), `send` posts exactly that document and writes `lesson-issue-<slug>.json.result`. The privacy gate refuses fenced or inline code, @mentions (and emails), IP addresses, file paths (any token with a slash, bar a few prose pairs), ticket keys, URLs other than the Doer repo, hostnames, bare file names (`config.yml`, `.env`, `archive.001`, unless the whole token is the name of a file under Doer's own lib, skills or hooks) and the deny words the caller passes; `UTF-8` and Doer's own `AC-n` and `OOS-n` labels are not ticket keys. Known limits: a project whose key is `AC` leaks its other `AC-n` keys, and the gate refuses more than it must (every `::`, `@Test`, `Node.js`, `2.5s`, `client/server`). Duplicates are found only when the whole body of an open issue is in the format the helper writes (optional Context, the known sections in order, the Doer version and stage line, then `Lesson id: doer-lesson-<slug>` last), so a hand-written issue that copies the marker line is not a duplicate; the marker is still not authenticated, and an issue that copies the full format matches (best effort across machines); no label is used. A lesson with no section text is not reported. `metadata.lessons_captured` entries are `{slug, takeaway, scope, issue}` where `issue` is `opened <url>`, `commented <url>`, `declined`, `not-opened: <reason>` or `n/a`.

## Nightly dream files

`lib/helpers/dream_state.py` (docs/dream.md) writes on the branch `dream/YYYY-MM-DD`, in `dream/`: `learnings.md`, `proposals.md` and `report-<date>.md`, every line rendered from a template over a closed vocabulary. Outside the repo it keeps, in `<home>/wk/dreams/` (the personal profile): `<date>.md` (the same report, one per run that did work), `dream-seen.json` (mode 600, `{"cells": {"<stage>|<category>": [source ids]}}`, a private ledger written atomically before the branch is created), `quarantine.txt` (previous-table lines that did not parse, never republished) and `dream.lock` (held with `flock`). With `dream.py --intake-out FILE` it also writes `FILE`, the findings for `drvr intake` (docs/dream.md, "Intake output"), and publishes no branch unless `--branch` is given. None of this is ticket state.

## metadata.json (doer ticket)

```json
{
  "ticket_id": "ABC-123",
  "title": "<title>",
  "branch": "<feature branch>",
  "status": "in_progress | complete",
  "current_stage": 1,
  "skill_version": "7.2.5",
  "created_at": "<ISO8601>", "completed_at": null,
  "intake": {"description": "...", "raw_acs": "... | derive", "context": "...",
              "prior_work": {"exists": false}, "tracker": null},
  "ac": {"in_scope": ["AC-1: ..."], "on_screen": ["AC-1"], "candidates": [], "out_of_scope": [], "open_questions_resolved": [],
          "merged": [], "source_map": [], "discarded_intake_items": [],
          "applicable_lessons": [], "self_review": {"ran": false, "reason": "disabled"}},
  "plan": {"files": [], "steps": [], "tests": [], "risks": [], "assumptions": []},
  "stages": {
    "1": {"name": "ac",     "status": "pending"},
    "2": {"name": "plan",   "status": "pending"},
    "3": {"name": "build",  "status": "pending"},
    "4": {"name": "verify", "status": "pending"},
    "5": {"name": "wrapup", "status": "pending"}
  },
  "changelog": [], "code_review": [],
  "test_command": null, "lint_command": null, "typecheck_command": null,
  "runtime_build_command": null,
  "last_green_sha": null, "last_green_test_command": null,
  "assumptions_validation": [], "lessons_captured": [],
  "no_pr": false,
  "summary": null, "commit_message": null, "pr_description": null,
  "cost_sessions": [{"id": "<session id>", "ts": "<ISO8601>", "usd": 4.2}],
  "cost": null
}
```

Cost tracking (`lib/helpers/cost.sh`): `cost_sessions` lists the sessions that worked the ticket, each with the last counter reading `usd` (or `null`) and `reset: true` when a later reading went lower. It exists only on tickets created with `init --track-cost`; every `metadata.sh write` on such a ticket folds a sample of the current session into the same write. `cost` is written once at close by `cost.sh record` (only its time fields can be filled later, below), and it is measured from the session transcripts, not from counters: tokens per model, deduplicated by `message.id` across every registered session (registration order, the closing session last, decides which session a copied message belongs to), priced with `lib/cost-rates.json` (the only price table: one entry per model with input, output, cache read, 5m and 1h cache write rates, the date the rates were taken and their source URL; a model matches its key exactly or with a `-YYYYMMDD` suffix; the table also says which models have a long-prompt tier or a fast-mode multiplier). Fields: `status` (`known | partial | unknown`), `total_usd`, `reason`, `scope` (always `"whole sessions; may include non-ticket work in them"`), token totals, per-session figures, `by_model` (tokens and usd per model), `unpriced_models`, `compactions` (`count` and `estimated_usd`), `rates` (`taken_on`, `source`), `reported_usd`, `by_stage` (per stage: the four token counts, `usd` for its events, `compaction_usd` for the compactions whose timestamp falls in its window, and `unpriced_models`; or `null` with `by_stage_reason`), `unassigned_usd` (events and compactions in no stage window; `null` with `by_stage`), where `usd` plus `compaction_usd` over all stages plus `unassigned_usd` equals `total_usd`, and the three dollar fields are `null` whenever `total_usd` is (tokens still show) and `recorded_at`. `partial` means some model, fast-mode call or search fee was not priced: its tokens are counted, `total_usd` covers the rest and `unpriced_models` names the cause; `unknown` means no total (no tracking, a session without a transcript, an unreadable rate table). Compaction calls are billed but are not messages in the transcript; each `compact_boundary` is estimated from its `compactMetadata` (input `preTokens` as a cache read when the previous request of the thread is within the threshold of its cache tier, else as a cache write of that tier: a previous request that wrote 1-hour tokens means `compaction.cold_after_seconds_1h` and the 1-hour write rate, any other means `compaction.cold_after_seconds` and the 5-minute write rate; output taken as `postTokens`, so the real output can be underestimated) and `total_usd` includes that estimate, with `compactions.estimated_usd` showing how much of it is an estimate. `reported_usd` is the sum of the counters the status line and multi-instance persisted (`null` unless every session has one that did not go backwards): an optional cross-check, never the source of `total_usd` or `status`. Sessions are counted whole, so a session shared by two tickets counts in each; tickets created before 7.13.0 record `unknown`.

How the plan was made (`cost.plan`, additive): `{stage, how, input_tokens, output_tokens, cache_read_tokens, cache_creation_tokens, usd, unpriced_models}`, `stage` `2` (doer) or `4` (bugfix), `how` `native` or `agent`, the later of the last approval and the last agent write of `plan.md`. `native` counts what the session spent from the accepted entry into plan mode to the approved exit, search subagents and carried context included, all approved rounds summed; `agent` counts the whole transcript of every subagent that wrote `plan.md`. It is `null` when neither is in the registered sessions (for example a plan the main session wrote in file mode, or plan mode entered by hand), and without a usable `created_at`. A planning pass that was never approved is not counted; crosscheck runs are in `crosscheck_usd`.

Inherited versus own context (additive fields). Context of a request is input + cache read + cache creation. A real main request is not from a subagent file or a sidechain line, has non-zero usage and a model other than `<synthetic>`. A line is sidechain when its file lives under a `subagents/` directory or it has `isSidechain: true`. `cost.sessions[].entry_context_tokens` is E, the context of the session's first real main request strictly after its registration `ts`; `null` when `ts` is empty or unparseable (no known baseline: all its cache reads are own) or when the session has no real main request after `ts`. The baseline B of a request is E, or `min(E, postTokens)` after a main-thread compaction that came after E's request. A request's `own = max(0, cache_read - B)` and the rest is inherited; sidechain cache reads are all own, and main requests at or before a parseable `ts` are all inherited and are not counted as requests. Each `by_stage` entry adds `requests`, `context_entry`, `context_exit`, `growth_tokens` (sum of per-session growths, `null` when no real main request), `inherited_cache_read_tokens`, `own_cache_read_tokens` (the two sum to `cache_read_tokens`) and `own_cache_read_usd` (own reads at each event's cache-read rate, long-prompt tier included, skipping unpriced events; `null` whenever `usd` is). `context_entry` and `context_exit` are `null` when more than one session has real main requests in the window. Stage 5 ends at a parseable `stages.5.completed_at`, else at the time `record` runs.

Stage windows and old tickets: only the stage closes are checked against each other for order; the first session registration is the lower bound of every window (a window whose close comes before it is empty, and the events up to the registration stay in `unassigned_usd`), so a session registered late no longer turns ordered closes into "timestamps are out of order". A numeric stage that is `complete` or `skipped` but has no `completed_at` makes `by_stage` null with the reason `stage <N> is closed without completed_at` (an `imported` stage without a time still merges forward). While the ticket is `in_progress`, which is when the close runs `record`, a missing stage 5 object is implied and ends at the record time, so the closing work lands in stage 5 and the close write then creates it. The `unknown` record (`cost.sh unknown`, and the fallback when `record` fails) puts its cause in `by_stage_reason` too. Whenever `by_stage` cannot be computed the close goes on, with the reason stored.

Post-hoc measurement of a finished ticket: `cd <scratch dir holding a copy of .doer/tickets/<ID>/metadata.json> && eval "$(engine.py env)" && env -u "$ENGINE_SESSION_VAR" cost.sh record <ID>`. Without `env -u`, `record` adds the invoking session to the sessions it reads and its requests land in Stage 5 and `total_usd`; the copy keeps the real ticket untouched. Work a registered session does after close falls in no stage (`unassigned_usd`), so compare per-stage figures. Limits: E can include work the session did between `/doer` start and `enter`, and the first request after `enter` already includes SKILL.md and 01-ac.md. The fresh-session ceiling is E of a measured fresh `/doer` run times 1.25: the first measured fresh `/doer` run (7.16.0 development, started from a cross-session prompt) had E = 73,632 tokens, so the ceiling is 92,000 tokens; a baseline above it is rejected as not fresh.

Reading a stored record: `cost.sh summary <ID> [--file F]` prints a short text of the `cost` already stored in the ticket metadata (it never recomputes anything and never changes the ticket). A known or partial record prints `status: <status>`, `total: $<usd>` and, when `by_stage` is an object, one line per stage in numeric order: `stage <N>: $<usd>, <W> min wall, <A> active (model <M>, tools <T>), inherited <X.X>M, own <X.X>M cache read, own cache read $<usd>` (dollars with two decimals, tokens in millions with one decimal, times in rounded minutes, `n/a` for a missing number: `wall n/a`, `active n/a`). A `by_stage` of `null` prints only the status and total. A ticket with no `cost`, an `unknown` record (its `reason`, newlines flattened to spaces), a missing ticket file or one that is not exactly one JSON document prints a single `cost: <reason>` line. Like the other cost subcommands it always exits 0.

Wall time and transcript paths (additive fields of the record). `wall_seconds` is the whole seconds from `created_at` to the close of stage 5 (`stages.5.completed_at`, else the time `record` runs, so a later re-record does not measure up to today); `null` when `created_at` is missing or unparseable, when the end is earlier, and for an older bugfix ticket without `created_at` (`metadata.sh init` stamps it today; its stages are strings). `by_stage[N].wall_seconds` is the length of that stage's window, whole seconds, never negative (a window that closed before the first session registration is 0). Stage windows start at the first session registration, not at `created_at`, so they do not add up to the ticket's `wall_seconds`; both include pauses. `sessions[].transcripts` lists the absolute paths of the transcript files read for that session (main file first, then its subagent files), `[]` when none was found. The `unknown` record has `wall_seconds: null` and no sessions. Records stored before 7.24.0 lack these fields.

Time per stage (additive fields, at ticket level and in each `by_stage` entry, over the same window as its `wall_seconds`). The events are the `user` and `assistant` lines of every registered session's main and subagent transcripts. `active_seconds` adds the gaps between consecutive events, where a gap over 5 minutes counts as waiting; `waiting_seconds` is wall minus active; `model_seconds` runs from the line before each assistant message (same file and thread) to that message; `tool_seconds` runs from each `tool_use` to its `tool_result` (not a subagent, question or plan mode exit tool: a subagent is measured by its own lines and a question is waiting). Overlapping spans count once and a span is clipped to the window. Model and tools are not a partition of active: they can overlap, and a single tool run or model call over 5 minutes counts as waiting in `active_seconds`, so either can exceed it. A time that cannot be measured is `null` with `time_reason` (no sessions, a session without a transcript, unknown ticket wall time, no events around the window), never 0. An unreadable rate table does not hide the times. Records stored before 7.33.0 lack these fields.

Filling the times of an already closed ticket (only the time fields are merged, so the stored dollars stay as they were; run it from the repo root with `ID` set and `engine.py`, `cost.sh` and `metadata.sh` on `PATH`):

<!-- cost-time-backfill -->
```bash
eval "$(engine.py env)" &&
env -u "$ENGINE_SESSION_VAR" cost.sh record "$ID" > ".doer/tickets/$ID/cost-times.json" &&
[ -s ".doer/tickets/$ID/cost-times.json" ] &&
env -u "$ENGINE_SESSION_VAR" metadata.sh write "$ID" 'def times: {wall_seconds, active_seconds, model_seconds, tool_seconds, waiting_seconds, time_reason};
  # keep the stored record when there is none, or when it has times and the transcripts are gone now
  if (.cost | type) != "object" or ($new[0].active_seconds == null and (.cost.active_seconds | type) == "number") then . else
    .cost += ($new[0] | times)
    | if (.cost.by_stage | type) == "object" then .cost.by_stage |= with_entries(.key as $stage | .value += (($new[0].by_stage[$stage] // null) | if . == null then {} else times end)) else . end
  end' \
  --slurpfile new ".doer/tickets/$ID/cost-times.json"
rm -f ".doer/tickets/$ID/cost-times.json"
```

Summing per product: `cost.sh sum [--from YYYY-MM-DD] [--to YYYY-MM-DD] [<repo root>...]` (default root `.`) reads, per root, `.doer/tickets/*/metadata.json` and `.doer/tickets/*/bugfix.json` and prints one JSON object. It reads the stored `cost` only, recomputes nothing and writes nothing. Exit 2 (usage on stderr) for an unknown flag, a flag without a value, a date that is not a real calendar day, or `--from` after `--to`; every data problem exits 0 (a file that is not exactly one JSON object is skipped, a missing root is skipped; with no `jq` there is no output at all, which a caller must treat as a failure). A ticket counts when `status` is `complete`. Its day is the UTC day of the first of `cost.recorded_at` and `completed_at` that parses (a date-only value is accepted as that day), both bounds inclusive; a complete ticket with no usable day is always listed under `unknown_tickets` (reason `no usable date`), whatever the range. The Jira project is the `ticket_id` (the directory name when the file has none) without its last `-<digits>`. The repo is the basename of the main working tree of the root (a linked worktree reports its main repo; a root that is not a git repository, its own directory name), roots that resolve to the same directory are read once, and two repos with the same basename share one `by_repo` key. Output, every key always present (an empty range gives zeros, empty maps and an empty list):

```json
{"from": "2026-12-01", "to": null, "repos": ["doer"],
 "totals": {"tickets": 0, "partial": 0, "unknown": 0, "usd": 0, "input_tokens": 0, "output_tokens": 0,
            "cache_read_tokens": 0, "cache_creation_tokens": 0, "wall_seconds": 0, "without_wall": 0},
 "by_project": {"DOER": {"tickets": 0, "partial": 0, "usd": 0, "input_tokens": 0, "output_tokens": 0,
                "cache_read_tokens": 0, "cache_creation_tokens": 0, "wall_seconds": 0}},
 "by_repo": {"doer": {"...": "same keys as by_project"}},
 "unknown_tickets": [{"ticket_id": "DOER-1", "repo": "doer", "reason": "no transcript found"}]}
```

`tickets` counts the summed tickets (`known` and `partial` records with a numeric `total_usd`); `partial` counts those whose record is `partial`; a missing or non-numeric token count or `wall_seconds` counts as 0, and `without_wall` counts the summed tickets with no numeric `wall_seconds` (old records and bugfix tickets). A complete ticket in the range with a `null`, `unknown` or total-less cost is not summed and appears once in `unknown_tickets` (`reason`: the record's own reason, `ticket has no cost record` or `cost record has no total`), sorted by repo then ticket id; `totals.unknown` is its length.

Measuring the context a session re-sends: `cost.sh floor <session.jsonl>` reads one main session transcript (never a ticket file) and prints `floor: <N> calls`, `context per call: avg <A>, max <M>`, the weighted cost split (cache read, cache write, output, fresh input, as whole percents), `compactions: none` or `compactions: <N>` with one `<minute> context <before> -> floor <after>` line each, and the ten biggest pieces loaded before the first answer after the last compaction (or at session start) with estimated tokens. Only labels and numbers are printed, never message text. A missing argument, a missing file, a file with no assistant calls or an unreadable one prints a single `floor: <reason>` line. It always exits 0.

`no_pr` (since 7.18.0): `true` when the ticket was started with `--no-pr` (a branch that merges straight to the base branch). It is set once at creation and the field is absent on older tickets, where absent means `false`, the PR flow. In no-PR mode Stage 5 writes `pr_description = "skipped"` (so the Stage 5 required fields below still validate) and closes with a merge-and-push line; the squash is unchanged. `bugfix.json` carries the same field.

Stage statuses: `pending | in_progress | complete | skipped | imported`. `ac`, `plan`, and later fields start absent and are written by their owning stage. `last_green_sha` is always the full 40-char `git rev-parse HEAD` output (string-equality comparisons break on abbreviation). Stage 1 can also persist `metadata.ac` in a deliberately INCOMPLETE state, with `stages.1.status = "in_progress"` and a `metadata.ac.pause_reason` set (`01-ac.md`, "Pausing Stage 1"): an obligation the dev's own edits left uncovered still needs a disposition, and only the dev can supply one. This is the same "leave the stage `in_progress` for a later resume" pattern `lib/loop.md` uses for the Stage 3 loop; `stages.1.status = "complete"` is reserved for a draft that passed the deterministic integrity pass in full.

Optional `test_weakening_justifications`: an array of `{path, line_text, reason}` (trimmed removed line text, non-blank reason) written only by the Stage 3 orchestrator after the dev gives an explicit reason. `stage-checks.sh pre-review` downgrades a `weakened-tests` removed-assertion BLOCKER to INFO by count per `(path, line_text)`. Exit 2 means the base is unusable or git failed: stop and report it, never read it as an empty or clean result.

Since 7.9.0, each `ac.source_map` row also carries `origins` (the ticket bullet(s) it came from, with section), `added_by` (which self-review finding or dev edit introduced it, if not from Step 5), and `fidelity` (how well the landed AC restates it). Tickets created before 7.9.0 have `source_map` rows without these fields; `01-ac.md`'s Present renders them with Section `unknown` and Fidelity `unreviewed`, which counts as needing attention.

## Run options (stage-checks.sh options)

`options` resolves them once, from key lines of `.doer/tickets/<ID>/run-rules.md` (`key: value`), then defaults:

| Key | Values | Default |
|---|---|---|
| `commit_message` | `single`, `choose` | `single` when `no_pr`, else `choose` |
| `skip_stages` | `[4]` (only Stage 4); run-rules, `.doer/config.json` or the global preferences (`preferences.sh set-skip-stages 4`) | none |
| `plan_mode` | `file` (Stage 2 writes `plan.md` and crosschecks it), `native` (plan mode). The explicit line `native` also works with `--no-pr` and `unattended`, in doer Stage 2 and bugfix Stage 4 (bugfix reads only the line, never the default), and leaves the approved plan kept in `plan.md` | `file` when `no_pr`, else `native` |
| `review_skip_lines` | Stage 3 dispatches no reviewer for a diff under this many lines with a clean pre-review; `0` never skips | `40` when `no_pr`, else `0` |
| `plan_model` | the model that must write the plan (the engine's planning model, or a full model id), or `any` (no check). The plan gate and the `plan-model` command read the session transcripts and record the id that wrote it as `plan_model` in metadata.json or bugfix.json (not written with `any`; with the run rule `plan_mode: native` the approved plan is still kept) | the engine's planning model, or `any` when Doer cannot read the engine's transcripts |
| `lessons` | `ask`, `skip` (Stage 5 asks nothing and captures none) | `ask` |
| `gate_lock` | a command that runs another command, such as `bash /path/gate-lock.sh` | none |
| `pre_review_is_gate` | `true`: Stage 3 runs the suite once, in the final-HEAD `pre-review` | `false` |
| `device_tester` (+ `device_tester_app_config`) | a command, optionally with an app config path. Resolves per key: run-rules, `.doer/config.json`, then the global preferences (`preferences.sh get-key`). Printed as `{command, app_config}` | none: Stage 4 is unchanged |
| `device_tester_shadow` | `true`: with Stage 4 skipped by config and a runtime diff, the tester still runs after Stage 3 and only records `stages.4.shadow`. The `transition entry` gate enforces it: with Stage 4 skipped by config, `device_tester`, this option and no `stages.4.shadow`, a ticket with no `runtime_build_command` or with `ac.on_screen: []` (absent means unknown) is recorded as `not_applicable`; any other answers `shadow_pending: true` and skips nothing until the record exists (`device-tester.sh shadow`, or `shadow-missing` when the tester itself answered `unavailable`). A diff with no runtime change is also `not_applicable` (`shadow-missing --base`). Without a `skip_stages` entry Stage 4 runs; without `device_tester` a configured skip is plain | `false` |
| `unattended` | `true`: nobody answers, so Stage 4 asks nothing, never accepts a NOT_EXERCISED AC and stops with the question; with the run rule `plan_mode: native`, Stage 2 (bugfix Stage 4) asks nothing either. Only ever set explicitly (a `run-rules.md` alone does not mean it) | `false` |

`stages.4.shadow` (written by `device-tester.sh shadow` and `shadow-missing`, never required): `{status: ok|unavailable|failed|not_applicable, reason, ac_verdicts, evidence, recommendation, seconds, cost_usd, recorded_at}`, all redacted. `.doer/tickets/<ID>/artifacts/` holds the redacted tester request and response.

A skipped Stage 4 has `skipped_acknowledged_by` `config` or `run-rules` (never `dev`), set by `metadata.sh skip-stage4`.

`metadata.sh init` stamps `created_at` itself (UTC, `YYYY-MM-DDTHH:MM:SSZ`), whatever the input says; `budget` parses it with the date parser of `cost.sh` (offsets and fractions too). `cost.sh record` adds `crosscheck_usd` (the `claude` / `codex` audits of this repo's directory since `created_at`, from the crosscheck `metrics.jsonl`) when above 0; `max_usd` checks `total_usd + crosscheck_usd`. A limit line of `run-rules.md` that does not parse is warned about and listed in `ignored`.

## Hard stops state (stage-checks.sh budget, streak, credentials, scope, stop, recheck)

`intake.tracker.kind` is the literal `"jira"` for a ticket fetched from Jira (the hard-stop checks compare it case-insensitively); `source_id` is the Jira key used for the comment and `source_url` must equal `<base_url>/browse/<source_id>` for the comment to be posted.

Budget, per ticket and cumulative. `max_turns`, `max_usd` and `timeout_minutes` resolve per key: a line `- max_turns: 120` (the dash and `=` instead of `:` optional, one key per line) in `.doer/tickets/<ID>/run-rules.md`, else the same key in the `budget` object of `.doer/config.json` (hand-edited, no setter), else the built-in 300 turns, 20 USD, 240 minutes. A value that is not a positive number is ignored; a malformed config is exit 2. A turn is one main-thread request counted by `cost.sh record` (the sum of `by_stage[].requests`; sub-agent requests do not count) and USD is `total_usd` of whole sessions, so both are lower bounds when the record's `status` is not `known`: they are listed under `unknown` but a lower bound that reaches the limit still stops. `timeout_minutes` counts wall-clock minutes since `created_at`, pauses included (a best-effort start: an unparseable one is `unknown`). `.stop` and `run.streaks` below are written only by `stage-checks.sh`. Each of its hard-stop commands exits 0 clear, 1 on a stop condition and 2 when it cannot decide: exit 2 means stop and report, never clear.

```json
"run": {"streaks": {"plan": 0, "suite": 1, "pre-review:tests": 2}},
"stop": {"reason": "budget | repeated-failure | credential-missing | scope", "check_or_credential": "max_usd", "last_error": null,
         "detail": "usd 21.5 >= 20", "base": null, "cost_usd": 21.5, "cost_reason": null,
         "streak_keys": [], "stopped_at": "<ISO8601>"}
```

`run.streaks` counts consecutive failed gate runs per check key (`plan`, `suite`, `pre-review:<blocker kind>`); a pass or a different check failing resets a key, a command that is not set leaves it as it is, and a third failure writes nothing there (the `stop` write records the keys in `streak_keys`). `.stop` holds the one blocker of the run: `last_error` and `detail` are cut to 500 characters and are `withheld: diff text` for the `secrets`, `ac-leak` and `weakened-tests` checks (their text is diff lines, a secret's matched value among them), `cost_usd` is null with the record's `cost_reason` when unknown, and `base` is set for a scope stop so `recheck` can re-run it. The ticket stays `in_progress`. `recheck` deletes `.stop` when its cause no longer holds (a repeated-failure stop clears without a re-run and resets only its gate's keys). The same fields go to Jira as a comment when the ticket is Jira-tracked, `base_url` is set, the token is present (Atlassian Cloud also needs `jira_auth_email`) `source_url` matches and `jira_comments` is not `false`; otherwise the stop is only recorded.

## Writing metadata.json (and bugfix.json)

ALWAYS through `lib/helpers/metadata.sh` (`init` to create, `write` to update), NEVER via direct `Edit`/`Write` tool calls on the file, and NEVER more than once per logical stage transition. Applies equally to `bugfix.json` (`metadata.sh ... --file bugfix.json`). Batch every field of one transition (stage status, `completed_at`, the stage's payload, `current_stage` advance) into a SINGLE jq filter and call `write` exactly once; a correction after a successful write is a NEW write, never a retry of the same transition. `init` refuses stdin that is not a single JSON object (empty included) and creates nothing.

Stage close times: `metadata.sh write` stamps `completed_at` itself, from the clock (UTC ISO 8601 with seconds), when a stage changes into `complete` or `skipped`, in the same write and before `--require` validates; any `completed_at` the filter passes is replaced on a closing stage and dropped on every other stage, so the filter does not need to set it (the Stage 4 dry run through `check-required` still does, because that check never stamps). A stage that was already closed keeps its stored value, so a repeated or corrective write cannot move a boundary past a later stage. Known limit: when RETURN_TO_BUILD closes Stage 3 a second time, Stage 3 keeps its first close time and the second build round is attributed to Stage 4. A `--require N:<status>` write whose filter leaves the stage open has no stamp to satisfy the check and is refused. Bugfix files (string stages) are untouched. This is what keeps `cost.by_stage` computable: the model used to type these times rounded, date-only or as a placeholder.

Rationale: `.doer/` is a hidden directory, and rapid successive rewrites of the same file from an automated process is a known trigger for corporate EDR ransomware heuristics, which can lock the file at the OS level (observed: macOS `com.apple.provenance` tag + EPERM on all further access, including read, rename, and even creating a new file with the same name — but not other files in the same directory). This is unrelated to and unfixable via git/filesystem permissions. `metadata.sh write` uses tmp-file + atomic `mv` (a single `rename()` syscall, never an in-place rewrite) precisely to minimize this risk.

If `metadata.sh` reports a `write` failure (exit 2, mv failed):
1. STOP. Do not retry the same write.
2. Do NOT attempt to self-heal via `mv`, `xattr`, `chflags`, or `rm` on the locked file from inside the session — these are exactly the operations that can escalate or fail to resolve an EDR lock, and in the worst case make it look more suspicious, not less.
3. Narrate the failure plainly and tell the dev: this is very likely an OS/EDR lock unrelated to the ticket's code. They can check Console.app (filter `endpointsecurity`) around the failure timestamp, or simply wait — these locks are usually time-boxed — and ask you to retry `metadata.sh write` later.
4. Continue reporting stage results in chat even if the write is blocked; the code/tests are the source of truth, metadata.json is bookkeeping.

## Required fields before marking a stage `complete`

Deterministic presence check (no LLM), implemented by `metadata.sh write --require <stage>:<complete|skipped>` (validates the transformed document before swapping) and standalone by `metadata.sh check-required <stage> <complete|skipped> [<file>|-]`. If a field is missing, back-fill it from the best available source (git log timestamp, current time) and write again as a NEW transition, narrating the correction; only then does the status land.

A check that cannot run is a failure, never a pass: a stage and status pair outside the table below, or no valid result, makes `check-required` exit 2 and `write --require` exit 1 without swapping. That refusal names no fields and is not fixed by back-filling: stop and report it. `write`, with or without `--require`, also refuses a transform whose output is not a single JSON object.

| Stage | Required when `complete` | Required when `skipped` |
|---|---|---|
| 1 ac | `completed_at`, `metadata.ac` populated | n/a |
| 2 plan | `completed_at`, `metadata.plan` populated | n/a |
| 3 build | `completed_at`, `iterations`, `loop_outcome`, `metadata.last_green_sha` | n/a (never skipped) |
| 4 verify | `completed_at`, `ac_verdicts`, `recommendation`, `evidence`, `anomalies`, `rationale`; see "Stage 4 payload" below | `skipped_reason`, `skipped_acknowledged_by` = `dev`, `config` or `run-rules` |
| 5 wrapup | `completed_at`, `metadata.summary`, `metadata.commit_message`, `metadata.pr_description` (or `"skipped"`), `metadata.cost` (an object with a `status`) | n/a |

### Stage 4 payload

`stages.4` on complete: `ac_verdicts` (`PASS|FAIL|NOT_EXERCISED` per in-scope AC), `recommendation` (the analyzer's value, verbatim: `APPROVE|RETURN_TO_BUILD|NEED_MORE_DATA`), `evidence` (non-blank string per PASS/FAIL AC), `anomalies` (array, may be empty), `rationale`, plus when needed `accepted_not_exercised` (`[{ac, reason}]`, one entry with a non-blank reason per NOT_EXERCISED AC) and `override` (`{reason}`, required unless the recommendation is `APPROVE`). `null` counts as absent for the last two. All text is already redacted (`<redacted>` for credential-looking or personal values).

Free text (evidence, anomalies, rationale, acceptance and override reasons) reaches the write only through `--slurpfile` from `.doer/tickets/<ID>/stage4-payload.json`, never as a literal in the filter or the shell command; the file is deleted only after the write succeeds. When `--require` refuses on evidence or acceptance, never back-fill a placeholder (exception to the generic back-fill advice above): re-dispatch the analyzer on the pasted logs, or ask the dev again.

When the ticket itself transitions to `complete`: `completed_at` set, `summary` non-empty, lock file removed.
