# Stage 5. Wrapup

**Goal:** validate assumptions, capture lessons, check docs, deliver commit message + PR description, clean `.doer/` from branch history, close the ticket. Steps run in this order; 5 and 6 are the two the dev came for and are NEVER skipped silently (the dev may decline 6 with `skip`, which is recorded). In no-PR mode step 6 is skipped with a recorded one-line message instead of a reply.

## 1. Validate assumptions

For each `metadata.plan.assumptions` entry, mark `VALIDATED`, `INVALIDATED` (with a one-line reason), or `UNVERIFIED` based on what Stages 3-4 showed. Hold the result as `metadata.assumptions_validation` (persisted together with `lessons_captured` in step 2, one `metadata.sh write`).

## 2. Capture lessons

Read `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/stage-checks.sh" options "<TICKET-ID>"` first. With `lessons: skip` ask nothing and write no lesson: `lessons_captured` is `[]`; go to the step 1 and 2 write at the end of this step.

Otherwise scan the ticket for lesson signals before asking: the loop hit max iterations or needed 3; Stage 4 returned `RETURN_TO_BUILD`; an assumption was INVALIDATED; a security or data-integrity BLOCKER appeared late. Present any candidates (accept by number, `add: <lesson>`, `edit N: <text>`, or `none`); with no signals, ask once: *"Any lesson worth saving for future tickets? Reply with one, or `none`."*

**Classify each accepted lesson.** `scope: general` when the takeaway is about Doer itself (a stage, a rule, a helper, a skill) and stays true with the project's code removed; `scope: project` when it needs the repo it was working on to make sense. When in doubt, `scope: project`. A general lesson also records `stage: <1-5>`, the Doer stage where it happened. Both go in the frontmatter of the lesson file.

With a PR, before writing any lesson read "Lesson issues (step 2)" of `05-pr.md`: a re-entry reuses the slugs already prepared. Write each accepted lesson to the GLOBAL pool, `{slug}.md` in the folder `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/lessons.sh" dir` prints (English, cross-project; it survives plugin updates):

```markdown
---
slug: <kebab-case>
scope: general | project
stage: <1-5>   (general lessons only)
captured_from: <TICKET-ID>
captured_at: <ISO8601>
skill_version: <this SKILL.md's frontmatter version at capture time, e.g. "7.2.5">
when_it_applies: <short context>
---
## What happened
## Why it matters
## Takeaway
```

Reference them in `metadata.lessons_captured` (`[{slug, takeaway, scope, issue}]`). Drafting reads only metadata and `git log/diff`, never the codebase.

**With a PR** (`metadata.no_pr` false), general lessons also reach the Doer repo: follow "Lesson issues (step 2)" of `05-pr.md`. With no PR, record `issue: "not-opened: no PR"` and send nothing.

Persist steps 1 and 2 together in ONE `metadata.sh write`: `metadata.assumptions_validation` and `metadata.lessons_captured`, after every prompt above has finished.

## 3. Docs check (lightweight)

Grep README/CHANGELOG/docs for identifiers the diff removed or renamed, and note any new public surface (exports, CLI flags, routes, env vars) with no doc mention. Nothing found → narrate one line and move on. Something found → propose the specific edits, apply on approval, commit:

```bash
git add -A && git commit --no-verify -m "doer(<TICKET-ID>): sync documentation"
```

## 4. Summary

Draft `metadata.summary`: one paragraph in English (what was delivered, what actually changed, notable surprises). Hold it along with `metadata.status = "complete"` and `metadata.completed_at` for step 8's single write; do not persist yet (steps 5-7 still need to happen first).

## 5. Recommended commit message

In no-PR mode (`metadata.no_pr` is true) read "PR-ready" as: one commit on top of the base branch. Everything else in this step runs as written.

Read `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/stage-checks.sh" options "<TICKET-ID>"` first.

**`commit_message: single`.** Draft ONE message in the format below (no three candidates, no question, never ask): validate the subject after `<TICKET-ID>: ` and the body with `vocab-guard.sh`, persist it to `metadata.commit_message`, run the squash gate, and on a clean gate squash with `git-ops.sh squash <base> <TICKET-ID> doer --lint` (no squash question). A lint exit 1 names what is wrong and changed nothing: fix the message yourself, persist it again and retry. The rest of this step (gate, squash outcomes) applies as written.

**`commit_message: choose`.** The dev squashes the per-stage commits into one PR-ready commit. Draft THREE candidates,
each `<TICKET-ID>: <Subject ≤72 chars>` with the subject starting uppercase, specific to the actual change, in plain business
language. Each candidate takes a genuinely different angle (the user-visible behavior, the
component changed, the problem solved), not rewordings of the same sentence. Validate all
three before presenting (Core Principle 10):

```bash
printf '%s\n' "<candidate-1>" "<candidate-2>" "<candidate-3>" | "${CLAUDE_PLUGIN_ROOT}/lib/helpers/vocab-guard.sh"
```

A match means an internal label leaked; rewrite that candidate and re-validate, never
present a matching draft. Present the three candidates in the chat as plain text, numbered
1-3, each in its own fenced code block. Drafts NEVER go inside `AskUserQuestion`, only the
selection does. Ask via `AskUserQuestion` with short labels (`Option 1` / `Option 2` /
`Option 3`), marking the strongest `(Recommended)`; the tool's auto-appended "Other" is the
edit path, and a plain-chat reply (`1`, `2`, `3`, `edit: <text>`) is equally valid. Re-run
`vocab-guard.sh` on any edited text before accepting it. Persist ONLY the chosen message to
`metadata.commit_message` via a single `metadata.sh write`.

**Squash gate, then offer to squash now** (`AskUserQuestion`: `Yes` / `No, I'll squash manually`). If this ticket ever ran `/wk:replay` or `/wk:protologs` standalone against this branch, gate on content before offering, since a legitimate `[TEMP]`/revert pair can remain in history even after a clean cleanup, so grepping commit subjects proves nothing. Run the squash gate as its own Bash command, never chained with the squash or any other step (`&&`, `;`, `||` or a pipe): its exit code is the decision.
```bash
"${CLAUDE_PLUGIN_ROOT}/lib/helpers/git-checks.sh" squash-gate <base>
```
Exit 1 or 2: STOP. Do not squash and do not offer the squash. Report the printed lines to the dev (and to the orchestrator when one is driving), even when the match looks like a false positive; only the dev decides what happens next. Exit 1 means a marker was added by the branch (the printed lines name the file); exit 2 means the base is unusable or git failed. A repo that documents or tests the markers (this kit does) lists the paths where that text is legitimate in `.doer-gate-ignore` at its base branch; the gate skips only those paths and still fails on a marker anywhere else. Only on a clean gate (exit 0, or when neither skill ever ran on this branch), proceed in a separate command: on yes,
```bash
printf '%s' "<chosen message>" | "${CLAUDE_PLUGIN_ROOT}/lib/helpers/git-ops.sh" squash <base> <TICKET-ID> doer
```
prints `SKIP: 1 commit` alone (nothing to commit) or `BACKUP <ref>` followed by the squash itself (backup ref, `reset --soft`, commit with the repo's commit hooks, verify exactly 1 commit remains); a single commit is re-created the same way through the hooks (new SHA) and its output ends with `SKIP: 1 commit`. Hooks can be slow: run it with the Bash tool timeout set to 600000 ms. By outcome:
- Exit 0: narrate the backup ref, if one was printed (rollback: `git reset --hard <ref>`).
- Exit 1 with no `BACKUP` line: it refused for a stated reason (dirty tree, base not an ancestor) and changed nothing. Exit 1 after a `BACKUP` line: the squash commit landed and then failed verification; narrate the ref and the rollback and stop.
- Exit 2 with `commit refused` and `branch restored`: do not reset (that would discard what a hook wrote). Report the hook output to the dev (and to the orchestrator when one is driving); only the dev decides whether to fix and squash again, running the squash gate first as its own command. Never bypass the hook.
- Exit 2 with `interrupted` and `branch restored`: report that the hooks did not finish and stop.
- Any other exit 2 after a `BACKUP` line: a git step failed after the backup; narrate the ref and the rollback and stop.

Never append a `Co-Authored-By` trailer to any candidate; `git-ops.sh squash` strips one and prints `STRIPPED Co-Authored-By trailer`, and exits 1 if a repo-side git hook re-injects it.

## 6. PR description

**No-PR.** When `metadata.no_pr` is true, do not detect templates, dispatch the writer or ask for approval: narrate one line, "PR description skipped: this ticket has no PR", and persist the literal `"skipped"` to `metadata.pr_description` with one `metadata.sh write`, the same way a `skip` reply does. Then go to step 7. Step 8's self-check reads the saved field, so it must be written here.

With a PR, follow "PR description (step 6)" of `05-pr.md`.

## 7. History cleanup

```bash
"${CLAUDE_PLUGIN_ROOT}/lib/helpers/git-checks.sh" doer-history <base>
```

Exit 2 means the base is unusable or git failed: stop and report it, never read it as an empty or clean result. Empty (the normal case with the Workspace Guard active from intake) → skip. Otherwise confirm with the dev (destructive, rewrites SHAs), then:

```bash
"${CLAUDE_PLUGIN_ROOT}/lib/helpers/git-ops.sh" scrub-history <base> <TICKET-ID> doer
```

Prints `BACKUP <ref>` before rewriting anything, then backs up, runs `filter-branch` scoped to `<base>..HEAD` only, drops `refs/original/refs/heads/<branch>`, and verifies the log is now empty. Files on disk are never touched, only history. Read the exit code with the output: exit 1 with no BACKUP line means the working tree is dirty and `scrub-history` refused before touching anything (there is nothing to roll back and no reset is to be offered: ask the dev to commit or stash, then run it again); exit 1 after a `BACKUP <ref>` line means `.doer/` somehow survived the rewrite, so narrate the backup ref (rollback: `git reset --hard <ref>`); exit 2 after a `BACKUP <ref>` line means a git step failed mid-rewrite, so narrate the ref and the rollback and stop.

## 8. Close

Precondition: step 6 has the dev's explicit approval of the PR description (or `"skipped"`); if not, this step does not run. Release the lock and the session marker: `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/workspace-guard.sh" release "<TICKET-ID>"`. Self-check: `metadata.commit_message` and `metadata.pr_description` are non-null (or `"skipped"`); if either is missing, jump back to that step now, before any closing narration. Record the cost first: `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/cost.sh" record "<TICKET-ID>" > .doer/tickets/<TICKET-ID>/cost-record.json` (prints one JSON object, never fails). If that output is empty or not a JSON object, use `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/cost.sh" unknown "<reason>"` instead, so a close is never blocked by cost. Build ONE jq filter that in a single pass sets `metadata.summary`, `metadata.status = "complete"`, `metadata.completed_at` (all held from step 4), `.cost = $cost[0]` and `stages.5` complete (`completed_at`); call `metadata.sh write "<TICKET-ID>" '<filter>' --slurpfile cost .doer/tickets/<TICKET-ID>/cost-record.json --require 5:complete` exactly once, then delete `cost-record.json` after the successful write. `--require` validates the required fields per `lib/state.md` against the transformed document before swapping; on failure, back-fill and write again as a NEW transition.

Closing narration (in the operating locale): render `metadata.summary`, then: *"Ticket <TICKET-ID> complete. <N> commit(s) on `<branch>`. Run your pre-commit checks, use the commit message and PR description above, then push and open the PR manually (or keep everything as is)."*

With `metadata.no_pr` true, say this instead of the line above:

*"Ticket <TICKET-ID> complete. <N> commit(s) on `<branch>`. Run your pre-commit checks, use the commit message above, then merge `<branch>` into `<base>` and push when you approve (or keep everything as is)."*
