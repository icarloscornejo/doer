#!/usr/bin/env bash
# wk plugin: cost per ticket helper (/wk:doer and /wk:bugfix).
# Spec: ${CLAUDE_PLUGIN_ROOT}/lib/state.md (cost_sessions, cost).
#
# The ticket cost is measured from the session transcripts the ticket worked in:
# tokens per model (deduplicated by message id across every registered session)
# priced with the table shipped in lib/cost-rates.json. This script holds no
# rates, no model names and no compaction parameter. The status line and
# multi-instance counters, when present, are only a cross-check (reported_usd),
# never the source. Data problems never make it exit non-zero.
#
#   sample                     {"id","ts","usd"} for the current session (counter cross-check)
#   enter <ID> [--file F]      register the current session for the ticket
#   record <ID> [--file F]     print the cost record (one JSON object, exit 0); .plan says how the
#                              plan was made (native plan mode or agent), its tokens and USD
#   unknown "<reason>"         print an unknown record (fallback for prose)
#   summary <ID> [--file F]    short text of the cost stored in the ticket metadata (exit 0)
#   sum [--from D] [--to D] [<repo root>...]   cost, tokens and wall time of the closed tickets summed per
#                              Jira project and per repo, one JSON object (exit 2 only for a bad flag or date)
#   floor <session.jsonl>      how much context one session re-sends on every call (exit 0)
#
# cost.sh floor <session.jsonl>: input is a main session file (projects/*/<session>.jsonl). A file whose
# assistant lines are all sidechain (a subagent file) prints "no assistant calls
# found". Streaming copies of one message count once (the copy with the largest
# output wins); synthetic and zero-context lines are not calls. Output:
#   floor: N calls                    the calls counted.
#   context per call: avg A, max M    context = fresh input + cache write + cache read,
#                                     the tokens the model reads on that call. The average
#                                     is rounded down.
#   weighted cost split (...)         each kind of token weighted by its price relative to
#                                     fresh input: fresh input 1x, cache read 0.1x, cache
#                                     write 2x, output 5x. Shares are whole percents and
#                                     can add to 99 or 101. A big cache read share means
#                                     every call re-sends a large context.
#   compactions: N, then one line each   a call whose context is more than 40% below the
#                                     previous call (exactly 40% is not). It prints the
#                                     minute, the context before and the context after,
#                                     which is the floor: what a fresh start already
#                                     costs once the compaction summary is loaded. A
#                                     timestamp that is not a date prints "?".
#   biggest pieces ...                the ten largest things loaded before the first
#                                     answer after the last compaction (or at session
#                                     start when there was none), grouped by attachment
#                                     type, summary or entry type. Sizes are an estimate:
#                                     characters of the stored JSON divided by 4, rounded
#                                     per entry. Only labels and numbers are printed, never
#                                     message or attachment text.
#
# What to do when the floor grows: read the biggest pieces and trim what loads
# at the start (instruction files, memory, skill and tool listings, hook output),
# then compact or start a fresh session earlier. Repeated compaction summaries
# raise the floor too, so a fresh session beats a third compaction.
#
# Sources (env overrides exist for tests):
#   COST_RATES_FILE            the rate table, default lib/cost-rates.json next to this helper
#   COST_PROJECTS_DIR          transcripts, projects/*/<session>.jsonl (+ <session>/subagents/*.jsonl)
#   COST_STATUSLINE_CACHE_DIR  daily-YYYY-MM-DD.json, {session: usd}   (cross-check only)
#   COST_MULTI_INSTANCE_DIR    <instance>.json snapshots and daily-*.json   (cross-check only)

HERE="$(cd "$(dirname "$0")" && pwd)"
SCOPE_TEXT="whole sessions; may include non-ticket work in them"
STATUSLINE_DIR="${COST_STATUSLINE_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/claude-statusline}"
MULTI_DIR="${COST_MULTI_INSTANCE_DIR:-$HOME/Library/Application Support/ai-multi-instance}"
ENGINE_LOADED=""

# load_engine: the session id, config folder, rate table and tool names of the engine. Only sample,
# enter and record need them: the other commands must work whatever the engine (stage-checks.sh
# pastes epoch-def into jq). On failure the reason is left in ENGINE_ERROR.
load_engine() {
  [ -z "$ENGINE_LOADED" ] || return 0
  local out
  # Only stdout is evaluated: a warning on stderr must never run as shell.
  out="$("$HERE/engine.py" env 2>/dev/null)" || { ENGINE_ERROR="$("$HERE/engine.py" env 2>&1 >/dev/null)"; return 1; }
  eval "$out"
  ENGINE_LOADED=1
  PROJECTS_DIR="${COST_PROJECTS_DIR:-$ENGINE_CONFIG_DIR/projects}"
  RATES_FILE="${COST_RATES_FILE:-$ENGINE_RATES_FILE}"
}

command -v jq >/dev/null 2>&1 || { echo "cost.sh requires jq" >&2; exit 0; }

# jq-compat:begin cost_lookup
# A daily file value of zero is not trusted (that writer logs zero for sessions
# it has no figure for); a snapshot zero is a real fresh session.
DAILY_HIT='if type == "object" and has($id) then (.[$id] | if type == "number" and . > 0 then . else null end) else empty end'
SNAPSHOT_HIT='if type == "object" and .sessionId == $id then (.sessionCostUsd | if type == "number" and . >= 0 then . else null end) else empty end'
BEST_VALUE='map(select(. != null)) | if length == 0 then null else max end'
SAMPLE_OBJECT='{id: $id, ts: $ts, usd: $usd}'
UNKNOWN_RECORD='{status: "unknown", total_usd: null, reason: $reason, scope: $scope, input_tokens: null, output_tokens: null, cache_read_tokens: null, cache_creation_tokens: null, sessions: [], by_stage: null, by_stage_reason: $reason, unassigned_usd: null, wall_seconds: null, active_seconds: null, model_seconds: null, tool_seconds: null, waiting_seconds: null, time_reason: $reason, plan: null, recorded_at: $ts}'
ENTER_STATE='if (.cost_sessions | type) != "array" then "untracked" elif any(.cost_sessions[]?; type == "object" and .id == $id) then "registered" else "missing" end'
SESSION_IDS='try ([.cost_sessions[]? | select(type == "object") | .id | select(type == "string")] | .[]) catch empty'
ONE_OBJECT='length == 1 and (.[0] | type == "object")'
NO_TRANSCRIPT='{sid: $sid, found: false, files: [], paths: []}'
TRANSCRIPT_SESSION='{sid: $sid, found: true, files: ., paths: $ARGS.positional}'
# jq-compat:end

# jq-compat:begin transcript_events
# One transcript file in, one object out: its assistant usage events (a message can
# be logged several times; the record step dedupes by message id across the ticket)
# and its compaction boundaries. A compaction records the last real assistant line
# of the SAME file and thread before it (same isSidechain value, a real model,
# non-zero usage), never a synthetic error line and never another file's line.
TRANSCRIPT_EVENTS='def amount: if type == "number" then . else 0 end;
[split("\n")[] | fromjson? | select(type == "object")
  | {type, subtype, uuid, timestamp, requestId, isSidechain, compactMetadata,
     message: (.message | if type == "object" then {id, model, usage,
       blocks: (.content | if type == "array" then [.[] | objects | {type, id, name, tool_use_id, is_error, file: (.input | if type == "object" then .file_path else null end)}] else [] end)} else null end)}] as $lines
# Time: only user and assistant lines are conversation events (a system note written while
# nobody is there would split a real wait).
| [$lines[] | select(.type == "user" or .type == "assistant")] as $talk
# A subagent launch is measured by its own file; a question to the dev is waiting, not a tool.
| ([$talk[] | select(.type == "assistant") | .timestamp as $at | (.message.blocks // [])[]
    | select(.type == "tool_use" and (.id | type) == "string" and (.name as $name | ($tools.subagent + $tools.ask + [$tools.plan_exit]) | any(.[]; . == $name) | not))
    | {key: .id, value: $at}] | from_entries) as $calls
| [$talk[] | .timestamp as $at | ($under_subagents or .isSidechain == true) as $side | (.message.blocks // [])[] | . + {at: $at, side: $side}] as $plan_blocks
| [$plan_blocks[] | select(.type == "tool_result" and .is_error == true) | .tool_use_id] as $failed
| ($lines | to_entries) as $all
| {events: [$all[] | select(.value.type == "assistant" and (.value.message | type) == "object" and (.value.message.usage | type) == "object")
      | .value as $line | $line.message.usage as $usage
      | ($usage.cache_creation | if type == "object" then (.ephemeral_1h_input_tokens | amount) else 0 end) as $write_1h
      | ($usage.cache_creation_input_tokens | amount) as $write_total
      | {mid: $line.message.id, rid: $line.requestId, ts: $line.timestamp, model: $line.message.model,
         side: ($under_subagents or $line.isSidechain == true),
         fast: ($usage.speed == "fast"),
         search: (($usage.server_tool_use | if type == "object" then (.web_search_requests | amount) else 0 end) > 0),
         i: ($usage.input_tokens | amount), o: ($usage.output_tokens | amount), cr: ($usage.cache_read_input_tokens | amount),
         c5: ($usage.cache_creation | if type == "object" and (.ephemeral_5m_input_tokens | type) == "number" then .ephemeral_5m_input_tokens else ([$write_total - $write_1h, 0] | max) end),
         c1: $write_1h}],
   compactions: [$all[] | select(.value.type == "system" and .value.subtype == "compact_boundary" and (.value.compactMetadata | type) == "object")
      | .key as $at | .value as $boundary
      | ([$all[] | select(.key < $at and .value.type == "assistant" and (.value.message | type) == "object" and (.value.message.usage | type) == "object"
            and ((.value.isSidechain == true) == ($boundary.isSidechain == true))
            and (.value.message.model | type == "string" and . != "<synthetic>")
            and ((.value.message.usage | [.input_tokens, .output_tokens, .cache_read_input_tokens, .cache_creation_input_tokens] | map(amount) | add) > 0))] | last) as $previous
      | {ckey: ($boundary.uuid // ("ts:" + ($boundary.timestamp | tostring) + "|" + ($boundary.compactMetadata | tojson))),
         side: ($under_subagents or $boundary.isSidechain == true),
         ts: $boundary.timestamp, pre: ($boundary.compactMetadata.preTokens | amount), post: ($boundary.compactMetadata.postTokens | amount),
         model: $previous.value.message.model, prev_ts: $previous.value.timestamp,
         prev_1h: ($previous.value.message.usage.cache_creation | if type == "object" then (.ephemeral_1h_input_tokens | amount) else 0 end)}],
   # From the result of entering plan mode to the approved exit.
   # shortcut: a planning pass that was never approved is not counted; count open spans when that cost matters.
   plan_spans: (reduce ($plan_blocks[] | select(.side | not)) as $block ({names: {}, from: null, spans: []};
      if $block.type == "tool_use" and ($block.id | type) == "string" and ($block.name == $tools.plan_enter or $block.name == $tools.plan_exit) then .names[$block.id] = $block.name
      elif $block.type == "tool_result" and $block.is_error != true and ($block.tool_use_id | type) == "string" then
        .names[$block.tool_use_id] as $name
        | if $name == $tools.plan_enter then .from = $block.at
          elif $name == $tools.plan_exit and .from != null then .spans += [[.from, $block.at]] | .from = null
          else . end
      else . end) | .spans),
   plan_writes: [$plan_blocks[] | select(.side and .type == "tool_use" and (.name as $name | $tools.write | any(.[]; . == $name))
      and (.file | type) == "string" and (.file | endswith($plan_path))) | select(.id as $id | any($failed[]; . == $id) | not) | .at],
   ticks: [$talk[].timestamp],
   # From the line before each answer, in the same thread, to the answer.
   model_spans: [(true, false) as $side | [$talk[] | select((.isSidechain == true) == $side)] as $thread
      | range(1; $thread | length) as $i | select($thread[$i].type == "assistant" and $thread[$i].message.model != "<synthetic>")
      | [$thread[$i - 1].timestamp, $thread[$i].timestamp]],
   tool_spans: [$talk[] | select(.type == "user") | .timestamp as $at | (.message.blocks // [])[]
      | select(.type == "tool_result" and (.tool_use_id | type) == "string") | .tool_use_id as $id | select($calls | has($id)) | [$calls[$id], $at]]}'
# jq-compat:end

# jq-compat:begin epoch
# Shared by the record and the sum programs: an ISO 8601 timestamp with seconds to epoch seconds.
EPOCH_DEFS='
def epoch_raw:
  if type != "string" then null else
    (capture("^(?<y>[0-9]{4})-(?<mo>[0-9]{2})-(?<d>[0-9]{2})T(?<h>[0-9]{2}):(?<mi>[0-9]{2}):(?<s>[0-9]{2})(?<f>\\.[0-9]+)?(?<z>Z|[+-][0-9]{2}:?[0-9]{2})$") // null) as $p
    | if $p == null then null else
        ($p.z | if . == "Z" then 0 else (((if .[0:1] == "-" then -1 else 1 end)) * ((.[1:3] | tonumber) * 3600 + (.[-2:] | tonumber) * 60)) end) as $offset
        | (if $p.f == null then 0 else ("0" + $p.f | tonumber) end) as $fraction
        | ([($p.y | tonumber), ($p.mo | tonumber) - 1, ($p.d | tonumber), ($p.h | tonumber), ($p.mi | tonumber), ($p.s | tonumber), 0, 0] | mktime) - $offset + $fraction
      end
  end;
def epoch: try epoch_raw catch null;
'
# jq-compat:end

# jq-compat:begin record
RECORD_PROGRAM='
def total(f): (map(f) | add) // 0;
# A model matches its table key exactly, or the key followed by -YYYYMMDD; never by prefix.
def rate_for($table; $model):
  if ($model | type) != "string" then null else
    ([$table.models | to_entries[] | .key as $listed
      | select($listed == $model or ($model | startswith($listed + "-") and (ltrimstr($listed + "-") | test("^[0-9]{8}$"))))
      | .value] | .[0])
  end;
# Price one event; usd null means "tokens counted, not priced", with the reason in flags.
def event_cost($table):
  if (.i + .o + .cr + .c5 + .c1) == 0 then {usd: 0, flags: [], cr_rate: null} else
    rate_for($table; .model) as $base
    | if $base == null then {usd: null, flags: [(.model | if type == "string" then . else "unknown model" end)], cr_rate: null}
      elif .fast and (($base.fast_multiplier | type) != "number") then {usd: null, flags: ["\(.model) (fast mode)"], cr_rate: null}
      else
        (.i + .cr + .c5 + .c1) as $prompt
        | (if ($base.long_prompt | type) == "object" and $prompt > $base.long_prompt.over_tokens then $base.long_prompt else $base end) as $r
        | (if .fast then $base.fast_multiplier else 1 end) as $multiplier
        | {usd: ((.i * $r.input + .o * $r.output + .cr * $r.cache_read + .c5 * $r.cache_write_5m + .c1 * $r.cache_write_1h) * $multiplier / $table.per_tokens),
           flags: (if .search then ["\(.model) (web search fee)"] else [] end),
           cr_rate: ($r.cache_read * $multiplier / $table.per_tokens)}
      end
  end;
# The cache lives as long as the tier the previous request of the thread wrote: a request
# with 1-hour tokens keeps it warm for the 1-hour threshold and a cold input is a 1-hour
# write; any other previous request means the 5-minute threshold and a 5-minute write.
# The tier is inferred from that one line (a mixed write counts as 1-hour, a line with no
# cache write counts as 5-minute). A warm input is a cache read; the output is taken as
# postTokens (the real output is not recorded anywhere).
def compaction_cost($table):
  if .model == null or .prev_ts == null then {usd: null, flag: "no previous request (compaction)"} else
    rate_for($table; .model) as $base
    | if $base == null then {usd: null, flag: "\(.model) (compaction)"} else
        ((.ts | epoch) as $at | (.prev_ts | epoch) as $before | if $at == null or $before == null then null else $at - $before end) as $gap
        | if $gap == null then {usd: null, flag: "\(.model) (compaction time)"} else
            (if ($base.long_prompt | type) == "object" and .pre > $base.long_prompt.over_tokens then $base.long_prompt else $base end) as $r
            | (.prev_1h > 0) as $one_hour
            | (if $one_hour then ($table.compaction.cold_after_seconds_1h | if type == "number" then . else $table.compaction.cold_after_seconds end) else $table.compaction.cold_after_seconds end) as $cold_after
            | (if $gap <= $cold_after then $r.cache_read elif $one_hour then $r.cache_write_1h else $r.cache_write_5m end) as $input_rate
            | {usd: ((.pre * $input_rate + .post * $r.output) / $table.per_tokens), flag: null}
          end
      end
  end;

# A stage window is (lo, hi]; an element with no parseable time is in none.
def in_window($window): .t != null and .t > $window.lo and .t <= $window.hi;
def outside_all($windows): map(select(. as $item | ($windows | any(.[]; . as $window | $item | in_window($window))) | not));
def usd_sum: [.[] | .usd | select(. != null)] | add // 0;
def real_main: (.side | not) and (.i + .o + .cr + .c5 + .c1) > 0 and .model != "<synthetic>";
def context: .i + .cr + .c5 + .c1;

# Seconds of (lo, hi] covered by the [from, to] spans; overlapping spans count once.
def covered($lo; $hi):
  reduce (sort[]) as $span ({total: 0, upto: $lo};
    ([$span[0], .upto] | max) as $from | ([$span[1], $hi] | min) as $to
    | {total: (.total + ([$to - $from, 0] | max)), upto: ([.upto, $to] | max)})
  | .total | floor;
# A span with an unreadable end is dropped.
def parsed: [.[] | [(.[0] | epoch), (.[1] | epoch)] | select(.[0] != null and .[1] != null)];
# A time that cannot be measured is null with its reason, never 0.
def times($time; $lo; $hi; $wall; $why):
  (if $why != null then $why
   elif $hi <= $lo or ($time.ticks | length) == 0 or $hi <= $time.ticks[0] or $lo >= $time.ticks[-1] then "no transcript events in this window"
   else null end) as $reason
  | if $reason != null then {active_seconds: null, model_seconds: null, tool_seconds: null, waiting_seconds: null, time_reason: $reason}
    else ($time.active | covered($lo; $hi)) as $active
      | {active_seconds: $active, model_seconds: ($time.model | covered($lo; $hi)), tool_seconds: ($time.tools | covered($lo; $hi)),
         waiting_seconds: ($wall - $active), time_reason: null}
    end;

. as $doc
| ($doc.skill_version // "" | tostring | split(".") | map(tonumber? // 0)) as $version
| ($doc | cost_merge($sample)) as $merged
| ($doc.cost_sessions) as $raw
| ((($raw | type) == "array") and all($raw[]; type == "object" and (.id | type) == "string" and (.usd == null or (.usd | type) == "number"))) as $valid
| (if $valid then $merged.cost_sessions else [] end) as $sessions
| (($rates | type) == "object" and (try (($rates.models | type) == "object" and ($rates.models | length) > 0 and ($rates.per_tokens | type) == "number" and $rates.per_tokens > 0 and ($rates.compaction.cold_after_seconds | type) == "number") catch false)) as $table_ok
| ($transcripts | map({key: .sid, value: .}) | from_entries) as $by_sid
| ($sessions | map(select((($by_sid[.id] // {found: false}).found) == true))) as $with_transcript
| (if ($raw | type) == "null" then
     [if $version < [7, 13, 0] then "ticket predates cost tracking" else "ticket created without cost tracking" end]
   elif ($valid | not) then ["cost_sessions is malformed"]
   elif ($sessions | length) == 0 then ["no sessions registered"]
   else
     [$sessions[] | select((($by_sid[.id] // {found: false}).found) != true) | "no transcript found for \(.id)"]
   end) as $time_reasons
# A rate table problem hides the dollars, not the times.
| ($time_reasons + (if $table_ok or ($sessions | length) == 0 then [] else ["rate table unreadable or malformed"] end)) as $reasons
| (if ($time_reasons | length) > 0 then ($time_reasons | join("; ")) else null end) as $time_why
# A gap of more than 5 minutes between two events is waiting (not the cache threshold of the rates).
| ([$transcripts[] | .files[]? ]) as $time_files
| ([$time_files[].ticks[] | epoch | select(. != null)] | sort) as $ticks
| {ticks: $ticks,
   active: [range(1; $ticks | length) as $i | [$ticks[$i - 1], $ticks[$i]] | select(.[1] - .[0] <= 5 * 60)],
   model: ([$time_files[].model_spans[]] | parsed),
   tools: ([$time_files[].tool_spans[]] | parsed)} as $time
# Registration order (the closing session last), then file order, is the pool order; the
# same message in several files or sessions counts once, at its largest output, attributed
# to the earliest occurrence.
| ([$sessions[] | . as $session | ($by_sid[$session.id] // {found: false, files: []}) | select(.found == true) | .files[]
    | .plan_writes as $plan_writes
    | {events: (.events | map(. + {sid: $session.id, plan_writes: $plan_writes})), compactions: (.compactions | map(. + {sid: $session.id, plan_writes: $plan_writes}))}]) as $files
| ([$files[].events[]] | to_entries | map(.value + {pool_pos: .key})
    | group_by(if .mid == null then ["position", .pool_pos] else ["message", .mid] end)
    | map(sort_by([-(.o), .pool_pos]) | .[0])
    | sort_by(.pool_pos)) as $events
| ($events | map(. + (if $table_ok then event_cost($rates) else {usd: null, flags: [], cr_rate: null} end))) as $priced
| ([$files[].compactions[]] | to_entries | map(.value + {pool_pos: .key})
    | group_by(.ckey)
    | map(sort_by([(if .model == null then 1 else 0 end), .pool_pos]) | .[0])
    | sort_by(.pool_pos)) as $boundaries
| ($boundaries | map(. + (if $table_ok then compaction_cost($rates) else {usd: null, flag: null} end))) as $compactions
| ((($priced | map(.flags[])) + ($compactions | map(.flag // empty))) | unique) as $unpriced
| ([$compactions[] | .usd | select(. != null)] | add // 0) as $compaction_usd
| ($priced | map(select(.i + .o + .cr + .c5 + .c1 > 0))) as $real
| ($priced | map(. + {t: (.ts | epoch)})) as $timed
| ($compactions | map(. + {t: (.ts | epoch)})) as $compactions_at
# Entry context E of a session: its first real main request after the session was registered.
# A null registration time (empty or unparseable) leaves E null, which means "no known baseline".
| ($sessions | map(. as $session | (.ts | epoch) as $reg
    | ($timed | map(select(.sid == $session.id and real_main and $reg != null and .t != null and .t > $reg)) | sort_by([.t, .pool_pos]) | .[0]) as $first
    | {id: $session.id, reg: $reg, entry: (if $first == null then null else ($first | context) end), entry_t: $first.t})) as $infos
# Split every event into inherited and own cache read. Sidechain reads start from an empty
# context so they are all own; main requests at or before registration are all inherited.
| ($timed | map(. as $e
    | (($infos | map(select(.id == $e.sid)) | .[0]) // {reg: null, entry: null, entry_t: null}) as $info
    | (if $e.side then {own: $e.cr, counted: false}
       elif $info.reg == null then {own: $e.cr, counted: ($e | real_main)}
       elif $e.t == null or $e.t <= $info.reg then {own: 0, counted: false}
       elif ($e | real_main | not) or $info.entry == null then {own: $e.cr, counted: false}
       else
         # After a main-thread compaction following E the inherited part cannot exceed what the compaction kept.
         ([$compactions_at[] | select(.sid == $e.sid and (.side | not) and .t != null and .t > $info.entry_t and .t <= $e.t)] | sort_by([.t, .pool_pos]) | last) as $boundary
         | (if $boundary == null then $info.entry else ([$info.entry, $boundary.post] | min) end) as $baseline
         | {own: ([0, $e.cr - $baseline] | max), counted: true}
       end) as $split
    | $e + {own: $split.own, counted: $split.counted, ctx: ($e | context),
            own_usd: (if ($e.cr_rate | type) == "number" then $split.own * $e.cr_rate else null end)})) as $priced_at
| ($now | epoch) as $now_epoch
| ($sessions | map(.ts | epoch) | map(select(. != null)) | min) as $start
| (($doc.stages) as $stages
   | if ($sessions | length) == 0 then {value: null, reason: "no sessions registered"}
     elif ($stages | type) != "object" then {value: null, reason: "ticket has no stages object"}
     elif any($stages | to_entries[]; (.value | type) != "object") then {value: null, reason: "stage values are not objects"}
     elif ($with_transcript | length) == 0 then {value: null, reason: "no transcript found"}
     else
       # During the close the ticket is still in progress, and an old ticket may have no stage 5 object yet:
       # stage 5 is implied then, so the closing work is not pushed into unassigned_usd.
       ($stages | to_entries | map(select(.key | test("^[0-9]+$")))
         | if $doc.status == "in_progress" and ($stages | has("5") | not) then . + [{key: "5", value: {}}] else . end
         | sort_by(.key | tonumber)) as $entries
       | ($entries | map({key: .key, has: (.key == "5" or .value.completed_at != null), t: (if .key == "5" then (.value.completed_at | epoch) // $now_epoch else (.value.completed_at | epoch) end)}) | map(select(.has))) as $present
       | ($present | map(.t)) as $closes
       | ($entries | map(select(.key != "5" and (.value.status == "complete" or .value.status == "skipped") and .value.completed_at == null) | .key)) as $closed_without_time
       # Only the closes are checked against each other; the first registration is the lower bound of every window.
       | if ($closed_without_time | length) > 0 then {value: null, reason: "stage \($closed_without_time[0]) is closed without completed_at"}
         elif (([$start] + $closes) | map(select(. == null)) | length) > 0 then {value: null, reason: "timestamps are not parseable"}
         elif $closes != ($closes | sort) then {value: null, reason: "timestamps are out of order"}
         else
           # Tokens always show; the dollar fields follow total_usd and are null whenever it is.
           ([range(0; $present | length) as $position | {key: $present[$position].key, lo: (if $position == 0 then $start else ([$closes[$position - 1], $start] | max) end), hi: $closes[$position]}]) as $windows
           | {value: ($windows | map(. as $window
                 | ($priced_at | map(select(in_window($window)))) as $in_stage
                 | ($compactions_at | map(select(in_window($window)))) as $compactions_in_stage
                 | ($in_stage | map(select(.counted)) | group_by(.sid) | map(sort_by([.t, .pool_pos]) | {first: .[0].ctx, last: .[-1].ctx})) as $per_session
                 | {key: $window.key,
                    value: (([$window.hi - $window.lo, 0] | max | floor) as $stage_wall
                           | {wall_seconds: $stage_wall} + times($time; $window.lo; $window.hi; $stage_wall; $time_why) + {
                            requests: ($in_stage | map(select(.counted)) | length),
                            context_entry: (if ($per_session | length) == 1 then $per_session[0].first else null end),
                            context_exit: (if ($per_session | length) == 1 then $per_session[0].last else null end),
                            growth_tokens: (if ($per_session | length) == 0 then null else ($per_session | total(.last - .first)) end),
                            inherited_cache_read_tokens: ($in_stage | total(.cr - .own)),
                            own_cache_read_tokens: ($in_stage | total(.own)),
                            own_cache_read_usd: (if ($reasons | length) > 0 then null else ([$in_stage[] | .own_usd | select(. != null)] | add // 0) end),
                            input_tokens: ($in_stage | total(.i)), output_tokens: ($in_stage | total(.o)), cache_read_tokens: ($in_stage | total(.cr)), cache_creation_tokens: ($in_stage | total(.c5) + total(.c1)),
                            usd: (if ($reasons | length) > 0 then null else ($in_stage | usd_sum) end),
                            compaction_usd: (if ($reasons | length) > 0 then null else ($compactions_in_stage | usd_sum) end),
                            unpriced_models: (([$in_stage[] | .flags[]] + [$compactions_in_stage[] | .flag // empty]) | unique)})}) | from_entries),
              reason: null,
              unassigned: (if ($reasons | length) > 0 then null else (($priced_at | outside_all($windows) | usd_sum) + ($compactions_at | outside_all($windows) | usd_sum)) end)}
         end
     end) as $stage_result
# The ticket ends at its stage 5 close when it has one (a later re-record must not measure up to today);
# stages is guarded because a bugfix ticket keeps strings there.
| (($doc.stages | if type == "object" then .["5"] else null end) | if type == "object" then (.completed_at | epoch) else null end) as $stage5_end
# How the plan was made. No usable created_at means no window, and only registered sessions count.
| ($doc.created_at | epoch) as $plan_from | ($stage5_end // $now_epoch) as $plan_until
| def in_plan_time: . != null and $plan_from != null and . >= $plan_from and . <= $plan_until;
  ([$sessions[] | .id as $sid | ($by_sid[$sid] // {files: []}) | .files[] | {sid: $sid, plan_spans, plan_writes}]) as $plan_files
| ([$plan_files[] | .sid as $sid | .plan_spans[] | {sid: $sid, lo: (.[0] | epoch), hi: (.[1] | epoch)}
    | select((.lo | in_plan_time) and (.hi | in_plan_time))]) as $plan_spans
| ([$plan_files[].plan_writes[] | epoch | select(in_plan_time)] | max) as $agent_at
| ([$plan_spans[].hi] | max) as $native_at
# The later of the last approval and the last agent write made the plan in force.
| (if $agent_at == null and $native_at == null then null
   elif $native_at == null or ($agent_at != null and $agent_at > $native_at) then "agent"
   else "native" end) as $plan_how
| def planning: map(select(. as $item | if $plan_how == "agent"
      then ($item.t | in_plan_time) and any($item.plan_writes[]; epoch | in_plan_time)
      else any($plan_spans[]; . as $span | $span.sid == $item.sid and ($item | in_window($span))) end));
  (if $plan_how == null then null else
    ($timed | planning) as $planned | ($compactions_at | planning) as $plan_compactions
    | {stage: $plan_stage, how: $plan_how,
       input_tokens: ($planned | total(.i)), output_tokens: ($planned | total(.o)),
       cache_read_tokens: ($planned | total(.cr)), cache_creation_tokens: ($planned | total(.c5) + total(.c1)),
       usd: (if ($reasons | length) > 0 then null else ($planned | usd_sum) + ($plan_compactions | usd_sum) end),
       unpriced_models: (([$planned[] | .flags[]] + [$plan_compactions[] | .flag // empty]) | unique)}
  end) as $plan
| (($doc.created_at | epoch) as $created | ($stage5_end // $now_epoch) as $end
   | if $created == null or $end == null or $end < $created then null else ($end - $created | floor) end) as $wall
| (($doc.created_at | epoch) as $created
   | times($time; $created // 0; ($created // 0) + ($wall // 0); $wall; $time_why // (if $wall == null then "ticket wall time unknown" else null end))) as $ticket_times
| {wall_seconds: $wall} + $ticket_times + {
    status:(if ($reasons | length) > 0 then "unknown" elif ($unpriced | length) > 0 then "partial" else "known" end),
    total_usd: (if ($reasons | length) > 0 then null else (([$priced[] | .usd | select(. != null)] | add // 0) + $compaction_usd) end),
    reason: (if ($reasons | length) > 0 then ($reasons | join("; ")) elif ($unpriced | length) > 0 then "not priced: \($unpriced | join(", "))" else null end),
    scope: $scope,
    input_tokens: (if ($with_transcript | length) == 0 then null else ($events | total(.i)) end),
    output_tokens: (if ($with_transcript | length) == 0 then null else ($events | total(.o)) end),
    cache_read_tokens: (if ($with_transcript | length) == 0 then null else ($events | total(.cr)) end),
    cache_creation_tokens: (if ($with_transcript | length) == 0 then null else ($events | total(.c5) + total(.c1)) end),
    sessions: ($sessions | map(. as $session
      | (($by_sid[$session.id] // {found: false}).found == true) as $found
      | ($priced | map(select(.sid == $session.id))) as $mine
      | {id: $session.id,
         entry_context_tokens: (($infos | map(select(.id == $session.id)) | .[0].entry) // null),
         cost_usd: (if $found and $table_ok then (([$mine[] | .usd | select(. != null)] | add // 0) + ([$compactions[] | select(.sid == $session.id) | .usd | select(. != null)] | add // 0)) else null end),
         input_tokens: (if $found then ($mine | total(.i)) else null end),
         output_tokens: (if $found then ($mine | total(.o)) else null end),
         transcripts: (($by_sid[$session.id] // {}).paths // [])})),
    by_stage: $stage_result.value,
    by_stage_reason: $stage_result.reason,
    unassigned_usd: $stage_result.unassigned,
    plan: $plan,
    by_model: ($real | group_by(.model // "unknown model")
      | map({key: (.[0].model // "unknown model"),
             value: {input_tokens: total(.i), output_tokens: total(.o), cache_read_tokens: total(.cr), cache_creation_tokens: (total(.c5) + total(.c1)),
                     usd: ([.[] | .usd | select(. != null)] | if length == 0 then null else add end)}})
      | from_entries),
    unpriced_models: $unpriced,
    compactions: {count: ($compactions | length), estimated_usd: $compaction_usd},
    rates: (if $table_ok then {taken_on: $rates.taken_on, source: $rates.source} else null end),
    reported_usd: (if $valid and ($sessions | length) > 0 and all($sessions[]; .reset != true and (.usd | type) == "number") then ($sessions | map(.usd) | add) else null end),
    recorded_at: $now
  }'
# jq-compat:end

# jq-compat:begin crosscheck
# Spend of crosscheck audits run for this repo while the ticket was open. No usable
# created_at means no window, so nothing is added.
# shortcut: matched by directory name and time, so a reused checkout counts other tickets' audits
# run since created_at; narrow to the ticket's session windows when that trips max_usd.
CROSSCHECK_PROGRAM='($doc[0].created_at | epoch) as $from | ($doc[0].completed_at | epoch) as $to
  | ([$lines | split("\n")[] | fromjson? | objects
      | select($from != null and .type == "run" and .repo == $repo and (.cost_usd | type) == "number"
          and (.started_at | type) == "number" and .started_at >= $from and ($to == null or .started_at <= $to))
      | .cost_usd] | add // 0) as $spent
  | if $spent > 0 then .crosscheck_usd = $spent else . end'
# jq-compat:end

# add_crosscheck <record>: the record, with crosscheck_usd when audits cost something.
add_crosscheck() {
  local metrics top
  metrics="${COST_CROSSCHECK_METRICS:-$ENGINE_CONFIG_DIR/plan-mode-crosscheck/metrics.jsonl}"
  top="$(git rev-parse --show-toplevel 2>/dev/null)"
  if [ -n "$top" ] && [ -f "$metrics" ]; then
    printf '%s' "$1" | jq -c --arg repo "$(basename "$top")" --rawfile lines "$metrics" --slurpfile doc "$TARGET" \
      "${EPOCH_DEFS}${CROSSCHECK_PROGRAM}" 2>/dev/null && return 0
  fi
  printf '%s\n' "$1"
}

# jq-compat:begin summary
# Reads the whole file (-s) so trailing garbage or a second document never yields a partial
# summary. Tenths of millions: a token count over one hundred thousand, rounded.
SUMMARY_PROGRAM='def usd: if type == "number" then (. * 100 | round) as $cents | ($cents % 100 | tostring) as $rest
    | "$\($cents / 100 | floor).\(if ($rest | length) == 1 then "0" + $rest else $rest end)" else "n/a" end;
def millions: if type == "number" then (. / 100000 | round) as $tenths | "\($tenths / 10 | floor).\($tenths % 10)M" else "n/a" end;
def minutes: if type == "number" then (. / 60 | round | tostring) else "n/a" end;
def times: (if (.wall_seconds | type) == "number" then "\(.wall_seconds | minutes) min wall" else "wall n/a" end) + ", "
  + (if (.active_seconds | type) == "number" then "\(.active_seconds | minutes) active (model \(.model_seconds | minutes), tools \(.tool_seconds | minutes))" else "active n/a" end);
if length != 1 then "cost: ticket file is not a single JSON document" else
  first as $doc
  | ($doc | if type == "object" then .cost else null end) as $cost
  | if ($cost | type) != "object" then "cost: ticket has no cost record"
    elif $cost.status == "unknown" then
      "cost: \($cost.reason | if type == "string" and length > 0 then gsub("[\r\n]+"; " ") else "cost record is unknown" end)"
    else
      "status: \($cost.status // "n/a")",
      "total: \($cost.total_usd | usd)",
      (if ($cost.by_stage | type) == "object" then
        ($cost.by_stage | to_entries | sort_by(.key | tonumber? // 0)[]
          | .key as $stage | (.value | if type == "object" then . else {} end) as $row
          | "stage \($stage): \($row.usd | usd), \($row | times), inherited \($row.inherited_cache_read_tokens | millions), own \($row.own_cache_read_tokens | millions) cache read, own cache read \($row.own_cache_read_usd | usd)")
      else empty end)
    end
end'
# jq-compat:end

cmd_summary() {
  local output
  [ $# -ge 1 ] || { echo "cost: no ticket id given"; return 0; }
  parse_ticket_args "$@"
  [ -f "$TARGET" ] || { echo "cost: ticket file not found: $TARGET"; return 0; }
  # Print only a complete result: a jq failure must leave exactly the one fallback line.
  if output="$(jq -rs "$SUMMARY_PROGRAM" "$TARGET" 2>/dev/null)" && [ -n "$output" ]; then
    printf '%s\n' "$output"
  else
    echo "cost: could not read the cost record"
  fi
  return 0
}

# cost.sh sum: reads only the cost already stored in each closed ticket, never recomputes it.
# A file is kept only when it holds exactly one JSON object; every jq program here sits in a block
# because the compat sweep only scans marked parts.
# jq-compat:begin sum
SUM_FILE='if length == 1 and (.[0] | type) == "object" then {repo: $repo, dir: $dir, doc: .[0]} else empty end'
SUM_REPOS='$ARGS.positional | unique'
# A real calendar day: the round trip refuses 2026-02-30 (it comes back as March) and a bad month raises.
SUM_DATE_OK='def date_ok:
  . as $text | type == "string" and ($text | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$"))
  and ((try ($text | strptime("%Y-%m-%d") | mktime | strftime("%Y-%m-%d")) catch null) == $text);
'
SUM_PROGRAM='def amount: if type == "number" then . else 0 end;
def day_of: if type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") then (if date_ok then . else null end)
  else (epoch | if . == null then null else (floor | strftime("%Y-%m-%d")) end) end;
def sums: {tickets: length, partial: (map(select(.partial)) | length), usd: ((map(.cost.total_usd) | add) // 0),
  input_tokens: ((map(.cost.input_tokens | amount) | add) // 0), output_tokens: ((map(.cost.output_tokens | amount) | add) // 0),
  cache_read_tokens: ((map(.cost.cache_read_tokens | amount) | add) // 0), cache_creation_tokens: ((map(.cost.cache_creation_tokens | amount) | add) // 0),
  wall_seconds: ((map(.cost.wall_seconds | amount) | add) // 0)};
def grouped(f): group_by(f) | map({key: (.[0] | f), value: sums}) | from_entries;
[.[] | select(.doc.status == "complete")
  | .doc as $doc | (.doc.cost | if type == "object" then . else null end) as $cost
  | (if ($doc.ticket_id | type) == "string" then $doc.ticket_id else .dir end) as $id
  | (if $cost == null then {ok: false, reason: "ticket has no cost record"}
     elif $cost.status == "unknown" then {ok: false, reason: ($cost.reason | if type == "string" and length > 0 then . else "cost record is unknown" end)}
     elif ($cost.status == "known" or $cost.status == "partial") and ($cost.total_usd | type) == "number" then {ok: true}
     else {ok: false, reason: "cost record has no total"} end) as $kind
  | {repo, id: $id, project: ($id | sub("-[0-9]+$"; "")), cost: $cost, kind: $kind, partial: ($cost.status == "partial"),
     day: ([$cost.recorded_at, $doc.completed_at] | map(day_of) | map(select(. != null)) | .[0])}] as $rows
| ($rows | map(select(.day != null and ($from == "" or .day >= $from) and ($to == "" or .day <= $to)))) as $inrange
| ($inrange | map(select(.kind.ok))) as $summed
| ((($rows | map(select(.day == null)) | map({ticket_id: .id, repo, reason: "no usable date"}))
    + ($inrange | map(select(.kind.ok | not)) | map({ticket_id: .id, repo, reason: .kind.reason}))) | sort_by([.repo, .ticket_id])) as $unknown
| {from: (if $from == "" then null else $from end), to: (if $to == "" then null else $to end), repos: $repos,
   totals: (($summed | sums) + {unknown: ($unknown | length), without_wall: ($summed | map(select((.cost.wall_seconds | type) != "number")) | length)}),
   by_project: ($summed | grouped(.project)), by_repo: ($summed | grouped(.repo)), unknown_tickets: $unknown}'
# jq-compat:end

sum_date_ok() { jq -ne --arg text "$1" "${SUM_DATE_OK}\$text | date_ok" > /dev/null 2>&1; }

# sum [--from YYYY-MM-DD] [--to YYYY-MM-DD] [<repo root>...]: exit 2 for a bad flag or date, 0 otherwise.
cmd_sum() {
  local from="" to="" roots=() names=() seen="" root physical common base name file dir repos_json
  while [ $# -gt 0 ]; do
    case "$1" in
      --from|--to)
        [ $# -ge 2 ] || { echo "cost.sh sum: $1 needs a date" >&2; return 2; }
        sum_date_ok "$2" || { echo "cost.sh sum: $1 is not a date (YYYY-MM-DD): $2" >&2; return 2; }
        if [ "$1" = "--from" ]; then from="$2"; else to="$2"; fi
        shift 2 ;;
      -*) echo "Usage: cost.sh sum [--from YYYY-MM-DD] [--to YYYY-MM-DD] [<repo root>...]" >&2; return 2 ;;
      *) roots+=("$1"); shift ;;
    esac
  done
  if [ -n "$from" ] && [ -n "$to" ] && [[ "$from" > "$to" ]]; then
    echo "cost.sh sum: --from is after --to" >&2; return 2
  fi
  [ ${#roots[@]} -gt 0 ] || roots=(.)
  WORK="$(mktemp -d)" || return 0
  : > "$WORK/sum.jsonl"
  for root in "${roots[@]}"; do
    physical="$(cd "$root" 2>/dev/null && pwd -P)" || continue
    case "$seen" in *"|$physical|"*) continue ;; esac
    seen="$seen|$physical|"
    # The common git dir is relative to the root in a main checkout and absolute in a linked worktree.
    common="$(cd "$physical" && git rev-parse --git-common-dir 2>/dev/null)"
    if [ -n "$common" ] && base="$(cd "$physical" && cd "$common/.." 2>/dev/null && pwd -P)"; then
      name="$(basename "$base")"
    else
      name="$(basename "$physical")"
    fi
    names+=("$name")
    for file in "$physical"/.doer/tickets/*/metadata.json "$physical"/.doer/tickets/*/bugfix.json; do
      [ -f "$file" ] || continue
      dir="$(basename "$(dirname "$file")")"
      jq -cs --arg repo "$name" --arg dir "$dir" "$SUM_FILE" "$file" >> "$WORK/sum.jsonl" 2>/dev/null || true
    done
  done
  repos_json="$(jq -nc "$SUM_REPOS" --args "${names[@]}")"
  jq -cs --arg from "$from" --arg to "$to" --argjson repos "$repos_json" "${EPOCH_DEFS}${SUM_DATE_OK}${SUM_PROGRAM}" "$WORK/sum.jsonl"
  rm -rf "$WORK"
  return 0
}

# jq-compat:begin floor
# Reads the whole file as one string (-R -s). ponytail: the whole file sits in memory,
# so the ceiling is a transcript that fits in RAM; stream it per line when that bites.
# Parsed lines keep only the fields the report needs; the text of a window line is
# parsed again by position, and only to measure its size.
FLOOR_PROGRAM='def amount: if type == "number" then . else 0 end;
def safe_label($fallback): if type == "string" and test("^[A-Za-z0-9_:.-]{1,40}$") then . else $fallback end;
def pad_left($width): tostring | ([range($width - length)] | map(" ") | join("")) + .;
def percent($part; $whole): ($part * 100 / $whole) | round;
["file-history-snapshot", "api-request-blob", "api-request-shape", "api-request", "last-prompt", "session-owner",
 "bridge-session", "pr-link", "frame-link", "queue-operation", "custom-title", "agent-name", "mode",
 "permission-mode", "atis-latch"] as $bookkeeping
| split("\n") as $raw
| [$raw | to_entries[] | .key as $at | (.value | fromjson? | select(type == "object"))
    | (.message | if type == "object" then {id, model, usage} else {} end) as $message
    | {at: $at, type, subtype, summary: (.isCompactSummary == true), side: (.isSidechain == true), ts: .timestamp,
       attachment: ((.attachment | type) == "object"), attachment_type: (.attachment | if type == "object" then .type else null end),
       has_message: has("message"), message_id: $message.id, model: $message.model, usage: $message.usage}] as $lines
# The copy with the largest output wins, at the earliest position; a line with no id counts alone.
| ([$lines[] | select(.type == "assistant" and (.usage | type) == "object" and (.side | not) and .model != "<synthetic>")
    | .usage as $usage
    | {at, ts, mid: .message_id, i: ($usage.input_tokens | amount), o: ($usage.output_tokens | amount),
       cr: ($usage.cache_read_input_tokens | amount), cw: ($usage.cache_creation_input_tokens | amount)}
    | . + {context: (.i + .cr + .cw)} | select(.context > 0)]
   | group_by(if .mid == null then ["position", .at] else ["message", .mid] end)
   | map(sort_by([-(.o), .at]) | .[0])
   | sort_by(.at)) as $calls
| if ($calls | length) == 0 then "floor: no assistant calls found in \($path)" else
    ($calls | length) as $count
    | ($calls | map(.context)) as $contexts
    | ([{name: "cache read", weight: (($calls | map(.cr) | add) * 1)},
        {name: "cache write", weight: (($calls | map(.cw) | add) * 20)},
        {name: "output", weight: (($calls | map(.o) | add) * 50)},
        {name: "fresh input", weight: (($calls | map(.i) | add) * 10)}]) as $parts
    | ($parts | map(.weight) | add) as $whole
    # A drop of more than 40% between two calls only happens on a compaction.
    | [range(1; $count) | {before: $contexts[. - 1], after: $contexts[.], ts: $calls[.].ts} | select(.after * 10 < .before * 6)] as $drops
    | ($lines | map(select(.summary or (.type == "system" and .subtype == "compact_boundary"))) | last | .at) as $marker
    | ($marker // 0) as $start
    | (([$lines[] | select(.type == "assistant" and .at >= $start) | .at] | first) // ($raw | length)) as $stop
    | ($lines | map(select(.at >= $start and .at < $stop
          and (. as $line | $bookkeeping | any(.[]; . == $line.type) | not)
          and (.type == "summary" and (.summary | not) | not)
          and (.type == "system" and .subtype == "compact_boundary" | not)))
      | map(. as $line | ($raw[.at] | fromjson) as $entry
          | (if $line.attachment then $entry.attachment elif $line.has_message then $entry.message else $entry end) as $payload
          | {label: (if $line.attachment then "attachment:" + ($line.attachment_type | safe_label("unknown"))
                     elif $line.summary then "summary"
                     else ($line.type | safe_label("unknown")) end),
             size: (($payload | tojson | length) / 4 | floor)})
      | group_by(.label) | map({label: .[0].label, size: (map(.size) | add)})
      | sort_by([-(.size), .label]) | .[0:10]) as $pieces
    | ([
        "floor: \($count) calls",
        "context per call: avg \($contexts | add / $count | floor), max \($contexts | max)",
        "weighted cost split (fresh input = 1x): \($parts | map("\(.name) \(percent(.weight; $whole))%") | join(", "))"]
       + (if ($drops | length) == 0 then ["compactions: none"] else
            ["compactions: \($drops | length)"] + ($drops | map("  \(.ts | if type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}") then .[0:16] else "?" end) context \(.before) -> floor \(.after)"))
          end)
       + [if $marker == null then "biggest pieces at session start (estimated tokens):" else "biggest pieces after the last compaction (estimated tokens):" end]
       + ($pieces | map("  \(.size | pad_left(7))  \(.label)"))) | .[]
  end'
# jq-compat:end

cmd_floor() {
  local output
  [ $# -ge 1 ] || { echo "floor: no session file given"; return 0; }
  [ -f "$1" ] || { echo "floor: session file not found: $1"; return 0; }
  # Same capture as summary: a jq failure leaves exactly the one fallback line, never half a report.
  if output="$(jq -rRs --arg path "$1" "$FLOOR_PROGRAM" "$1" 2>/dev/null)" && [ -n "$output" ]; then
    printf '%s\n' "$output"
  else
    echo "floor: could not read the session file"
  fi
  return 0
}

now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# first_hit <program> <sid> <file>...: value from the first (newest) file that
# holds the id. Unreadable or malformed files are skipped.
first_hit() {
  local program="$1" sid="$2" file out
  shift 2
  for file in "$@"; do
    out="$(jq -c --arg id "$sid" "$program" "$file" 2>/dev/null)" || continue
    if [ -n "$out" ]; then printf '%s' "$out"; return 0; fi
  done
  return 0
}

# dated_files <dir>: daily-*.json newest first. The date in the name orders them.
dated_files() {
  local file
  DATED=()
  for file in "$1"/daily-*.json; do
    [ -f "$file" ] && DATED=("$file" ${DATED[@]+"${DATED[@]}"})
  done
  return 0
}

# fresh_cost <sid>: the largest usable counter value across the three sources, or null.
# ponytail: reads whole files per source, fine for a week of daily files.
fresh_cost() {
  local sid="$1" file cache_hit multi_hit snapshot_hit
  [ -n "$sid" ] || { echo null; return 0; }
  dated_files "$STATUSLINE_DIR"
  cache_hit="$(first_hit "$DAILY_HIT" "$sid" ${DATED[@]+"${DATED[@]}"})"
  dated_files "$MULTI_DIR"
  multi_hit="$(first_hit "$DAILY_HIT" "$sid" ${DATED[@]+"${DATED[@]}"})"
  local snapshots=() candidates=()
  # filter on the basename: a daily-* component in the directory path must not drop every snapshot
  for file in "$MULTI_DIR"/*.json; do
    [ -f "$file" ] || continue
    case "$(basename "$file")" in daily-*) continue ;; esac
    candidates+=("$file")
  done
  if [ "${#candidates[@]}" -gt 0 ]; then
    while IFS= read -r file; do
      [ -n "$file" ] && snapshots+=("$file")
    done < <(ls -t "${candidates[@]}" 2>/dev/null)
  fi
  snapshot_hit="$(first_hit "$SNAPSHOT_HIT" "$sid" ${snapshots[@]+"${snapshots[@]}"})"
  printf '%s\n' $cache_hit $multi_hit $snapshot_hit | jq -s "$BEST_VALUE" 2>/dev/null || echo null
}

cmd_sample() {
  local sid="" usd
  ! load_engine || sid="$ENGINE_SESSION_ID"
  usd="$(fresh_cost "$sid")"
  jq -nc --arg id "$sid" --arg ts "$(now_iso)" --argjson usd "${usd:-null}" "$SAMPLE_OBJECT"
}

cmd_unknown() {
  jq -nc --arg reason "${1:-unknown}" --arg scope "$SCOPE_TEXT" --arg ts "$(now_iso)" "$UNKNOWN_RECORD"
}

# parse_ticket_args <ticket> [--file F]: sets TICKET and TARGET.
parse_ticket_args() {
  TICKET="$1"; shift
  local file_name="metadata.json"
  if [ "${1:-}" = "--file" ] && [ -n "${2:-}" ]; then file_name="$2"; fi
  TARGET=".doer/tickets/${TICKET}/${file_name}"
  TARGET_FILE_NAME="$file_name"
}

cmd_enter() {
  local sid state
  load_engine || return 0
  sid="$ENGINE_SESSION_ID"
  [ $# -ge 1 ] && [ -n "$sid" ] || return 0
  parse_ticket_args "$@"
  if [ -f "$TARGET" ]; then
    # Untracked tickets stay untracked; a registered session needs no write.
    state="$(jq -r --arg id "$sid" "$ENTER_STATE" "$TARGET" 2>/dev/null)"
    [ "$state" = "missing" ] && "$HERE/metadata.sh" write "$TICKET" . --file "$TARGET_FILE_NAME" > /dev/null 2>&1
  else
    # The ticket file does not exist yet: leave a scratch for init --track-cost.
    mkdir -p "$(dirname "$TARGET")" && cmd_sample > "$(dirname "$TARGET")/cost-entry.json"
  fi
  return 0
}

record_inner() {
  [ $# -ge 1 ] || { cmd_unknown "no ticket id given"; return 0; }
  parse_ticket_args "$@"
  [ -f "$TARGET" ] || { cmd_unknown "ticket file not found: $TARGET"; return 0; }
  local sid="$ENGINE_SESSION_ID" sample="null" merge_def id file rates_json found paths
  [ -z "$sid" ] || sample="$(cmd_sample)"
  merge_def="$("$HERE/metadata.sh" cost-merge-def)"
  # An unreadable rate table is passed as null: the program then answers unknown with that reason.
  rates_json="$(jq -c . "$RATES_FILE" 2>/dev/null)" || rates_json=""
  [ -n "$rates_json" ] || rates_json="null"
  # Transcripts of every registered session in registration order (the closing session last),
  # each file parsed on its own so a compaction never pairs with another file's lines.
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    case "$id" in */*) continue ;; esac
    : > "$WORK/files.jsonl"
    found=0
    paths=()
    for file in "$PROJECTS_DIR"/*/"$id".jsonl "$PROJECTS_DIR"/*/"$id"/subagents/*.jsonl; do
      [ -f "$file" ] || continue
      found=1
      # The record keeps the trace, so the path must not depend on the directory it was recorded from.
      case "$file" in /*) paths+=("$file") ;; *) paths+=("$PWD/$file") ;; esac
      # Subagent files start from an empty context, so their lines are sidechain even without the flag.
      case "$file" in */subagents/*) under_subagents=true ;; *) under_subagents=false ;; esac
      # No leading slash, so a relative write of plan.md matches too.
      jq -cRs --argjson under_subagents "$under_subagents" --arg plan_path ".doer/tickets/$TICKET/plan.md" --argjson tools "$ENGINE_TOOLS" "$TRANSCRIPT_EVENTS" "$file" >> "$WORK/files.jsonl" 2>/dev/null || true
    done
    if [ "$found" -eq 1 ]; then
      jq -cs --arg sid "$id" "$TRANSCRIPT_SESSION" "$WORK/files.jsonl" --args "${paths[@]}"
    else
      jq -nc --arg sid "$id" "$NO_TRANSCRIPT"
    fi
  done < <({ jq -r "$SESSION_IDS" "$TARGET" 2>/dev/null; echo "$sid"; } | awk 'NF && !seen[$0]++') > "$WORK/transcripts.json"
  local record plan_stage=2
  [ "$TARGET_FILE_NAME" != bugfix.json ] || plan_stage=4
  record="$(jq -c --argjson sample "$sample" --arg now "$(now_iso)" --arg scope "$SCOPE_TEXT" --arg plan_stage "$plan_stage" \
    --argjson rates "$rates_json" \
    --slurpfile transcripts "$WORK/transcripts.json" "${merge_def}${EPOCH_DEFS}${RECORD_PROGRAM}" "$TARGET")" || return 1
  add_crosscheck "$record"
}

cmd_record() {
  local output cause
  load_engine || { cmd_unknown "cost.sh record failed: $ENGINE_ERROR"; return 0; }
  WORK="$(mktemp -d)" || { cmd_unknown 'cost.sh record failed: mktemp'; return 0; }
  output="$(record_inner "$@" 2>"$WORK/error.txt")"
  if [ "$(printf '%s' "$output" | jq -s "$ONE_OBJECT" 2>/dev/null)" = "true" ]; then
    printf '%s\n' "$output"
  else
    cause="$(head -n 1 "$WORK/error.txt" 2>/dev/null)"
    cmd_unknown "cost.sh record failed: ${cause:-no output}"
  fi
  rm -rf "$WORK"
  return 0
}

case "${1:-}" in
  sample) cmd_sample ;;
  enter) shift; cmd_enter "$@" ;;
  record) shift; cmd_record "$@" ;;
  unknown) shift; cmd_unknown "$@" ;;
  epoch-def) printf '%s' "$EPOCH_DEFS" ;; # the date parser, shared with stage-checks.sh budget
  summary) shift; cmd_summary "$@" ;;
  sum) shift; cmd_sum "$@"; exit $? ;; # the status of sum must reach the caller, the last line is exit 0
  floor) shift; cmd_floor "$@" ;;
  *) echo "Usage: cost.sh sample | enter <ID> [--file F] | record <ID> [--file F] | unknown \"<reason>\" | summary <ID> [--file F] | sum [--from D] [--to D] [<repo root>...] | floor <session.jsonl>" >&2; exit 2 ;;
esac
exit 0
