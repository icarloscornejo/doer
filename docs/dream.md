# The nightly dream

Doer learns from its own runs. Every night a job reads what happened the day before, tags the problems it finds, and proposes what to change as a branch for a human to accept or drop. This repo is public, so the one rule everything bends around is: **nothing a model writes as free text ever reaches git.**

The dream ships in two releases. The state half (`lib/helpers/dream_state.py`, this page's sections "Branch", "Files", "Privacy", "Recovery") lands first, with its own tests, and takes a "night" file. The model half (reading transcripts and tickets, calling `claude -p`, the nightly entry point and the scheduling example) lands in the next release.

## How it works

1. **Read.** One local day of the personal instance only: its transcripts and the Doer tickets that closed that day. Never the work instance.
2. **Analyze.** One `claude -p` call per unit on a cheap model, with no tools, input on stdin only. The reply is a list of findings in a closed vocabulary: a stage (1 to 5), a category from a fixed list, and a signal (`friction` or `revert`).
3. **Organize.** One more call decides, per touched cell, `ok` or `conflict`. It decides nothing else: counts, repeats and proposals are computed by the script.
4. **Publish.** The script merges the night into the previous tables and commits them on a branch `dream/YYYY-MM-DD` built on `origin/main` (else `main`). The current branch, the index and the working tree are never touched. A human merges the branch or deletes it.

## Branch

`dream_state.py apply` builds the commit with git plumbing only (a temporary index, `hash-object --no-filters`, `commit-tree`, then `update-ref` that only creates): no checkout, no worktree, no hook (`core.hooksPath` and `core.fsmonitor` are switched off on every call), no filter, no signing, no inherited `GIT_*` variable. Author and committer are `doer-dream`. The parent is always `origin/main` (else `main`, else the run stops), so no dream commit, no quarantined line and no private local commit is ever inherited.

The previous night's tables are read as content, never as history: from the newest `dream/YYYY-MM-DD` branch (strict name that is a real calendar date), unless the parent already holds a newer merged `dream/report-<date>.md`, in which case the parent wins. Every old line is parsed with the strict templates and re-rendered.

## Files

On the branch, in `dream/`:

- `learnings.md`: one line per (stage, category), `- stage N | <category> | friction F, revert R | as of YYYY-MM-DD`, plus ` | CONFLICT` when the organizer could not settle it. Counts are the old ones plus the night's tallies. A line whose counts or status changed is replaced with today's date and the old line is moved under `## Superseded <date>`: nothing is deleted.
- `proposals.md`: for a cell that is a repeat (seen by 2 or more distinct sources, counted across nights) or has a revert, three lines: a test to add, a mechanical check to add, and a `REVIEW.md` line to paste. Sections `test`, `rule`, `review-line`, then `## Superseded <date>`. A line whose numbers changed is replaced in place and the old one is superseded.
- `report-<date>.md`: counts only (units read, skipped, dropped, quarantined, calls, proposals, cost).

Outside the repo, in `<home>/wk/dreams/` (the reports directory, `wk/dreams` under the personal profile):

- `<date>.md`: the same report, written by every run that did work, including days with no findings and no branch. This is the file a status script lists.
- `dream-seen.json` (mode 600): per cell, the private source ids already seen, so a finding seen once on two nights is a repeat. Written atomically right before the branch is created; the union is idempotent, so a rerun of the same night adds nothing new.
- `quarantine.txt`: lines of the previous tables that do not match a template. They are never republished.
- `dream.lock`: held with `flock` for the whole run; a second run exits 0 and says so.

## Privacy

A committed line is made only of a stage digit, a category from the closed vocabulary, integers, a date and fixed words. The categories are `ac-quality`, `plan-gaps`, `test-coverage`, `review-loop`, `scope-creep`, `tooling`, `verification`, `wrapup`, `process` and `other`. Anything else a model returns (a path, a name, an extra field, a number out of range) is dropped and counted. A last gate re-checks every rendered line against the templates before anything is written. Tests feed hostile nights and assert that none of the planted strings reaches the three files, the commit message or the branch name.

Known limit: a line that is sent to the quarantine stays reachable in the parent's blob only if someone with merge rights hand-edited a dream file, because the parent is always the public trunk.

## Recovery

A failed night is recovered by rerunning that `--date` before the next scheduled run produces a later `dream/<date>`; after that the no-backfill rule refuses the older date and the night cannot be recovered. A ticket is analyzed only on the date its stage 5 closed, so removing its linked worktree before the run loses it too, and tickets that never close are never analyzed. After a rejected night (its branch deleted) the ledger still holds that night's source ids, so a repeat count can include sources whose tallies were dropped; it only gates which cells get proposals.
