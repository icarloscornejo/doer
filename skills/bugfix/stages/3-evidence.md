## Stage 3 - Evidence Digest & Entry Points

Runs entirely outside plan mode, since it is the stage that does the actual `Bash`-heavy parsing.

1. **HAR evidence digest** (skip with a note if `attachments[]` has no converted `.har` and no screenshots; `evidence` stays `[]`). For each converted `.har`, extract ONLY the requests that matter, filter by `signals.technical` (endpoint ids, BO/context ids, flag names). Never read a whole HAR into context; they are huge.

   ```bash
   "${CLAUDE_PLUGIN_ROOT}/lib/helpers/har.py" digest "<artifacts_dir>/<charles/name.har>" "<term1>" "<term2>"
   ```

   Refine iteratively: grep response bodies for the specific identifiers (e.g. a context id present in one session and absent in another; a flag value; a status code). Distill each finding into a **one-line** entry in `evidence[]`:

   ```json
   {"session": "repro",  "finding": "context=6x3Srun... never appears as a p13n request (0 calls)"}
   {"session": "fixed",  "finding": "context=6x3Srun... fires x6 (logout+login, en-US/en-CA/fr-CA)"}
   ```

   Prefer a comparative shape when the ticket has a repro vs fixed/working session, the delta between sessions is usually the whole story. Read screenshots (under `<artifacts_dir>/screenshots/`) only if they add signal the HARs and text don't (UI state, error copy, toggle states); fold anything relevant into `evidence[]` the same way.

2. **Entry points**, in three steps:

   **2a. Recover before asking.** Run `"${CLAUDE_PLUGIN_ROOT}/lib/helpers/entrypoints.sh" match <terms>` with `signals.technical` terms plus keywords from `title`. For each hit, validate every path with `test -f`: a path that no longer exists gets narrated plainly (`"<path> from the '<topic>' entry point no longer exists, was it moved/renamed?"`) and the dev is offered to fix or drop it right there, in the same turn. This replaces MAJOR-version pruning (what `wk:doer`'s lessons pool uses): an entry point does not go stale because the skill got a version bump, it goes stale because the file moved. Surviving paths become the **recommended** option in the `AskUserQuestion` below, shown with their `topic` and `captured_from` so the dev knows where they came from.

      No hits → fall back to the current behavior: offer the area inferred from `signals`/`evidence` and "search the codebase yourself".

   **2b. Ask.** One `AskUserQuestion` offering: the recovered paths (if any, recommended), the inferred area, and "search the codebase yourself". Save the answer into `entry_points[]` (paths, or the literal `"search"`).

      Then, only when the answer is real paths (never on `"search"`), a **second, conditional** question about persisting it, one case at a time:
      - **No stored entry for this topic** and the dev gave real paths: ask whether to save it as a standing rule for future tickets on `<proposed topic>` (options: *save* / *just this ticket*; the tool's "Other" is the edit-the-topic path). On save → `entrypoints.sh save --topic <t> --paths <p> --keywords <k> --from <KEY>`; set `entry_points_topic` to `<t>`.
      - **Stored entry exists and the dev accepted its paths as-is:** ask nothing. Just `entrypoints.sh save --topic <t> --paths <same paths> --from <KEY>` (a no-op merge that appends `<KEY>` to `captured_from`, confirming the entry without friction) and set `entry_points_topic` to `<t>`.
      - **Stored entry exists and the dev gave additional or different paths:** ask what to do, showing the current stored count (options: *merge the new ones in* / *replace* / *leave the stored entry as-is*). Apply via `entrypoints.sh save --topic <t> --paths <p> --from <KEY> [--mode replace]`, or skip the write on "leave as-is"; set `entry_points_topic` to `<t>` whenever a write happened.

   **2c. Refinement hook for later.** Stage 5/6 close checks whether Stage 4's root cause lives in a file that was NOT in the `entry_points_topic` entry's stored `paths`; if so it offers, once, adding it (see Stage 5/6).

3. **Persist.** ONE `metadata.sh write` sets `evidence[]`, `entry_points[]`, `entry_points_topic`, and `stages.3 = "complete"` together.

