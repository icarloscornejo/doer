## Stage 2 - Download & Convert

Skip with a note if `attachments[]` has no `.chls` and no screenshots (`stages.2 = "complete"`, note `"no attachments"`).

1. Download every attachment with a non-null `jira_url` via `jira.sh download <jira_url> "<artifacts_dir>/<path>"` (`path` is already ASCII-safe and deduped, computed by `attachments[]` in Stage 1 Step 4; `filename` stays the original, unsanitized name for display). A `.chls` mentioned in text with no matching attachment (`jira_url: null`) cannot be downloaded; log it in `notes` and continue.
2. Convert each `.chls` → `.har`, auto-detecting the converter:
   ```bash
   "${CLAUDE_PLUGIN_ROOT}/lib/helpers/har.py" convert "<artifacts_dir>/<in.chls>" "<artifacts_dir>/<out.har>"
   ```
   `NO_CONVERTER` on stderr (neither `makehar` nor Charles.app found) → note it, keep the `.chls` for manual conversion, continue (the investigation can still work from ticket text + screenshots).
3. Set `done` / `converted` per attachment, and `har` to the converted file's `path` (extension swapped to `.har`) whenever conversion succeeded; a failed or skipped conversion leaves `har: null` and `converted: false`. Mark stage 2 complete.

