## Stage 1 - Ingest Jira (informational, no pause)

1. Fetch: `jira.sh fetch <KEY>` → lean JSON (title, status, description, comments, attachments, source_url).
2. Write **`ticket.md`** in `.doer/tickets/<KEY>/`: summary, type/status/priority, description verbatim, every comment (author · date · body). The ONLY place raw text lives.
3. Distill into `signals{}`: `repro` (numbered steps), `expected`, `actual`, `env`, `technical` (endpoint ids, context ids, flag/function names) stay judgment calls; `related_tickets` is mechanical, `jira.sh extract-keys ticket.md --exclude <KEY>` (unique `[A-Z]+-[0-9]+` mentions, excluding the ticket's own key).
4. Build `attachments[]`: `jira.sh attachments <fetch.json> ticket.md` returns the array ready to persist (kind by extension, every `.chls` mentioned in text cross-referenced against the fetched attachments, ASCII-safe deduped `path`, original `filename` preserved), no further transformation needed.
5. Recap one line (title, attachment count, Charles sessions detected) and continue. Mark stage 1 complete.

