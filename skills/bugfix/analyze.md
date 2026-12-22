# Stage 4 - Investigation, Analysis & Verdict

Read this only when you reach Stage 4. You are in **plan mode (Opus)**, or the Opus agent of Stage 4 without plan mode (you write `plan.md`, and `ExitPlanMode` does not apply). Goal: reach a defensible **root cause** and a **verdict**, then produce a `plan{}`. Do not edit code here - planning only. Plan mode is read-only tools only (`Read`/`Grep`/`Glob`). In a session in auto mode `Bash` is allowed too, only for commands that read; in every other permission mode never `Bash`, since plan mode does not inherit the session's own permission mode and a `Bash` call in here would prompt for approval on every invocation. Everything that needed `Bash` to write (downloading, converting, parsing the HARs) already ran in Stage 3, before `EnterPlanMode`.

Inputs already on disk: `bugfix.json` (`signals`, `attachments`, `entry_points`, `evidence` - the HAR/screenshot digest Stage 3 already built), `ticket.md` (raw description + comments). Do not re-parse `charles/*.har` or `screenshots/*.png` here; if the existing `evidence[]` is missing something only a re-parse would give, note the gap and its effect on confidence instead of parsing it here.

---

## 1. Correlate with the code

Locate the code that governs the observed behavior, using `Read`/`Grep`/`Glob` on the repo:
- If `entry_points` are real paths → start there. If it is `"search"` → find the owning code from `signals.technical` (grep for the flag/function/endpoint names).
- Trace from the network behavior in `evidence[]` back to the branch/gate/mapper that decides it. Identify the exact line(s) responsible.

### Sibling behaviors

Once the responsible gate/branch/mapper is identified, enumerate its **sibling behaviors**: the other states or values that same decision point handles today and that the fix's diff will pass through (logged-in vs logged-out, flag on/off, locales, user-type variants, null vs present). Read the conditional and its call sites with `Grep`, never from memory. Each sibling found becomes a behavior to shield in `plan.tests.regression` below. A fix that touches one branch of a conditional with siblings and does not list them is an incomplete plan; go back and finish this step before presenting.

---

## 2. Decide the verdict

Weigh the evidence honestly. The verdict is data-driven, not a default.

**`app_bug`** - the defect is in this codebase. Signals:
- A gate / mapper / branch / state handling in the app produces the wrong outcome for inputs that are themselves valid.
- The HAR shows the app sending a wrong/absent/malformed request, or mishandling a well-formed response.
- A code path at/above the entry points explains the repro and a plausible change fixes it.

**`not_app_bug`** - the app behaves correctly given its inputs; the fault is upstream/external. Signals:
- The API returns wrong/missing data, or a different status/shape than contracted.
- CMS/Contentful content is mis-flagged/mis-published (the app faithfully honors bad config).
- Backend/data/environment issue; the same build behaves differently only because upstream state changed.
- Already fixed by another change/ticket and no longer reproduces on the current branch.

If confidence is low, say so and state what additional evidence (a specific request, a build, a flag dump) would settle it - do not force a verdict.

---

## 3. Produce the plan

### verdict = `app_bug`
```json
"plan": {
  "type": "fix",
  "root_cause": "<one paragraph, cites the responsible file:line and the evidence>",
  "files": [{"path": "<repo-relative, test files included>", "change": "edit | new | delete"}],
  "sibling_behaviors": [{"behavior": "<one-line>", "where": "<File.kt:120-140>", "covered_today": true}],
  "steps": [{"order": 1, "what": "<change>", "where": "<File.kt:120-140>"}],
  "tests": {
    "bug": [{"name": "<test name>", "what": "<one-line>", "must_fail_before_fix": true}],
    "regression": [{"name": "<test name>", "sibling": "<matching sibling_behaviors.behavior>", "must_pass_before_fix": true}]
  }
}
```

`covered_today` marks whether that sibling already has a test in the repo; if not, its regression test is mandatory in `tests.regression`. Every entry in `sibling_behaviors` needs a matching entry in `tests.regression` unless `covered_today` is true and the existing test is confirmed still green after the fix.

### verdict = `not_app_bug`
```json
"plan": {
  "type": "spike",
  "root_cause": "<one paragraph: what actually fails and why it is not the app>",
  "spike_owner": "API | CMS | Backend | Data | Env"
}
```

---

## 4. Confirm

Present to the user, concisely:
- **Verdict** + confidence.
- **Root cause** with the key evidence (session delta, file:line).
- **Plan**: the fix steps + tests, or the spike owner + headline finding.
- **Sibling behaviors** (`app_bug` only): each one found, and which `tests.regression` entry shields it. This is the part the dev needs to be able to push back on before any code exists.

Get explicit confirmation (with the `plan_mode: native` run rule and `unattended: true`, the approved `ExitPlanMode` is the confirmation: ask nothing else). On approval → `ExitPlanMode` (in plan mode), then, with that run rule, `plan-model` and its block from `plan.md` (Stage 4, point 3), then ONE `metadata.sh write ... --file bugfix.json` that sets `verdict`, `plan`, `.cost = $cost[0]` and `stages.4 = "complete"` together. Before it, run `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/cost.sh" record "<KEY>" --file bugfix.json > .doer/tickets/<KEY>/cost-record.json` and pass `--slurpfile cost .doer/tickets/<KEY>/cost-record.json` (delete `cost-record.json` after the successful write; if the output is empty or not a JSON object use `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/cost.sh" unknown "<reason>"`); this is an early snapshot that the later close overwrites. If the user pushes back, revise within plan mode before exiting.
