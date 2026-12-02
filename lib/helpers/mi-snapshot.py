#!/usr/bin/env python3
"""wk plugin: the MI session data snapshot of a /wk:doer ticket.

MI gives a session the path of its data file in MI_SESSION_DATA. Every call rebuilds the WHOLE
document from metadata.json plus the sidecar .doer/tickets/<ID>/mi-state.json (what the metadata
does not keep: the open question, the gate runs, the last budget figures) and renames it over that
path. Without the variable every command does nothing. It always exits 0: MI never breaks Doer.

  write <ID> [--answered]                      snapshot; --answered drops the stored question
  question <ID>   stdin {"text", "options":[{"label","text"}]}, option text = what the dev would type
  gate <ID> <gate> [--failed k,k] [--missing k,k]    record one gate run
  cost <ID>       stdin: the JSON of stage-checks.sh budget
"""
import argparse, fcntl, json, os, sys, tempfile, time
from datetime import datetime
from pathlib import Path

MAX_BYTES = 256 * 1024
STAGES = ["ac", "plan", "build", "verify", "wrapup"]


def clip(value, limit):
    return str(value)[:limit]


def load(path):
    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return document if isinstance(document, dict) else {}


def atomic_write(path, data):
    handle, temporary = tempfile.mkstemp(dir=os.path.dirname(os.path.abspath(path)), prefix=".mi-", suffix=".tmp")
    try:
        with os.fdopen(handle, "wb") as stream:
            stream.write(data)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def encode(document):
    return json.dumps(document, ensure_ascii=False, separators=(",", ":")).encode("utf-8", "replace")


def records(value):
    """The objects of a list. Plans and reviews are typed by an agent: any other shape is skipped."""
    return [item for item in value if isinstance(item, dict)] if isinstance(value, list) else []


def epoch_ms(iso):
    try:
        return max(0, int(datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp() * 1000))
    except (AttributeError, ValueError):
        return None


def now_ms():
    return int(time.time() * 1000)


def question_of(metadata, state):
    stop = metadata.get("stop")
    if stop:
        parts = [stop.get("check_or_credential"), stop.get("detail")]
        return {"text": clip("Doer stopped: " + ". ".join([str(stop.get("reason"))] + [str(p) for p in parts if p])
                             + ". Fix the cause, then ask to retry.", 4096)}
    asked = state.get("question")
    if not asked or not asked.get("text"):
        return None
    question = {"text": clip(asked["text"], 4096)}
    options = [{"label": clip(o["label"], 80), "text": clip(o["text"], 4096)}
               for o in records(asked.get("options")) if o.get("label") and o.get("text")]
    if options:
        question["options"] = options[:12]
    return question


def events_of(metadata, state):
    found = []

    def add(when, text, severity):
        if when is not None:
            found.append({"time": when, "text": clip(text, 500), "severity": severity})

    add(epoch_ms(metadata.get("created_at")), "Ticket started", "neutral")
    for number, stage in sorted((metadata.get("stages") or {}).items()):
        if stage.get("status") in ("complete", "skipped"):
            add(epoch_ms(stage.get("completed_at")), f"Stage {stage.get('name') or number} {stage['status']}", "success")
    for run in state.get("gates") or []:
        severity = "error" if run["failed"] else "warning" if run["missing"] else "success"
        add(run["time"], f"Gate {run['gate']} {gate_result(run)}", severity)
    asked = state.get("question")
    if asked:
        add(asked.get("time"), "Question: " + str(asked.get("text")), "warning")
    stop = metadata.get("stop")
    if stop:
        add(epoch_ms(stop.get("stopped_at")), f"Stopped: {stop.get('reason')}", "error")
    return sorted(found, key=lambda event: event["time"])[-30:]


def gate_result(run):
    return "failed" if run["failed"] else "not set" if run["missing"] else "passed"


def plan_markdown(plan):
    sections = (
        ("Files", "files", lambda f: f"`{f.get('path')}` ({f.get('change')}): {f.get('reason')}"),
        ("Steps", "steps", lambda s: f"{s.get('verb')} {s.get('what')} in `{s.get('where')}`"),
        ("Tests", "tests", lambda t: f"{t.get('name')}: {t.get('what')}"),
        ("Risks", "risks", lambda r: f"{r.get('risk')} Mitigation: {r.get('mitigation')}"),
        ("Assumptions", "assumptions", lambda a: f"({a.get('risk')}) {a.get('statement')}"),
    )
    lines = []
    plan = plan if isinstance(plan, dict) else {}
    for title, key, render in sections:
        items = plan.get(key)
        if isinstance(items, list) and items:
            lines += [f"## {title}"] + ["- " + (render(i) if isinstance(i, dict) else str(i)) for i in items] + [""]
    return "\n".join(lines).strip()


def review_rows(reviews):
    """The findings still open after the LAST round (lib/loop.md), then one row per round: the table
    is trimmed from the top, so a flood of findings never pushes the rounds out."""
    rows, texts = [], {}
    keys = ("blockers", "prior_blockers_still_open", "new_blockers")
    open_findings = []
    for number, review in enumerate(records(reviews), 1):
        open_findings = [item for key in keys for item in review.get(key) or []]
        suggestions = len(review.get("suggestions") or [])
        for item in open_findings:
            if isinstance(item, dict):
                texts[item.get("id")] = item.get("text")
        rows.append([f"Round {number}", review.get("verdict") or "",
                     f"{len(open_findings)} open blockers, {suggestions} suggestions"])
    found = [item.get("id") if isinstance(item, dict) else item for item in open_findings]
    return [[str(f), "open", str(texts.get(f) or "")] for f in found][-100:] + rows


def table(name, columns, rows):
    return {"name": name, "type": "table", "columns": columns,
            "rows": [[clip(cell, 500) for cell in row] for row in rows[-200:]]}


def tabs_of(metadata, state):
    tabs = []
    content = plan_markdown(metadata.get("plan") or {})
    if content:
        tabs.append({"name": "Plan", "type": "markdown", "content": clip(content, 65536)})
    if metadata.get("code_review"):
        tabs.append(table("Crosscheck", ["Item", "Status", "Detail"], review_rows(metadata["code_review"])))
    rows = []
    for run in state.get("gates") or []:
        checks = ", ".join(run["failed"])
        if run["missing"]:
            checks += ("; " if checks else "") + "not set: " + ", ".join(run["missing"])
        when = time.strftime("%Y-%m-%d %H:%M:%SZ", time.gmtime(run["time"] / 1000))
        rows.append([when, run["gate"], gate_result(run), checks])
    if rows:
        tabs.append(table("Gates", ["Time", "Gate", "Result", "Checks"], rows))
    return tabs


def snapshot(metadata, state):
    stages = metadata.get("stages") or {}
    names = [clip((stages.get(str(n)) or {}).get("name") or default, 80) for n, default in enumerate(STAGES, 1)]
    current = metadata.get("current_stage")
    current = min(max(current - 1, 0), len(names) - 1) if isinstance(current, int) else 0
    document = {"version": 1, "stages": {"names": names, "current": current},
                "events": events_of(metadata, state)}
    question = question_of(metadata, state)
    if question:
        document["question"] = question
    # The closed ticket's record wins; a stop's own figure is only the fallback, budget reruns after it.
    figures = {"cost": [(metadata.get("cost") or {}).get("total_usd"), state.get("cost"),
                        (metadata.get("stop") or {}).get("cost_usd")],
               "budget": [state.get("budget")]}
    for key, candidates in figures.items():
        for value in candidates:
            if isinstance(value, (int, float)) and value >= 0:
                document[key] = value
                break
    tabs = tabs_of(metadata, state)
    if tabs:
        document["tabs"] = tabs
    # Over the cap: halve the largest tab until it fits, drop it once there is nothing left to halve.
    while len(encode(document)) > MAX_BYTES and document.get("tabs"):
        largest = max(document["tabs"], key=lambda tab: len(encode(tab)))
        part = "content" if largest["type"] == "markdown" else "rows"
        if len(largest[part]) > 1:
            largest[part] = largest[part][len(largest[part]) // 2:] if part == "rows" else largest[part][:len(largest[part]) // 2]
        else:
            document["tabs"].remove(largest)
    return document


def run(args, target):
    folder = Path(".doer/tickets") / args.ticket
    metadata_file = folder / "metadata.json"
    if (folder / "bugfix.json").exists() and not metadata_file.exists():
        return
    folder.mkdir(parents=True, exist_ok=True)
    # Gate, budget and write can run side by side: one at a time, so none drops another's change.
    # The lock is the folder itself (no extra file) and ends with the process.
    fcntl.flock(os.open(folder, os.O_RDONLY), fcntl.LOCK_EX)
    metadata = load(metadata_file)
    state = load(folder / "mi-state.json")
    before = dict(state)
    if args.command == "write" and args.answered:
        state.pop("question", None)
    elif args.command == "question":
        asked = json.load(sys.stdin)
        state["question"] = {"text": str(asked["text"]), "options": records(asked.get("options")), "time": now_ms()}
    elif args.command == "gate":
        gate_run = {"time": now_ms(), "gate": args.gate,
                    "failed": [k for k in args.failed.split(",") if k],
                    "missing": [k for k in args.missing.split(",") if k]}
        state["gates"] = ((state.get("gates") or []) + [gate_run])[-200:]
    elif args.command == "cost":
        result = json.load(sys.stdin)
        if result["usage"]["usd"] is not None:  # an unreadable record keeps the last known figure
            state["cost"] = result["usage"]["usd"]
        state["budget"] = result["limits"]["max_usd"]
    if state != before:
        atomic_write(folder / "mi-state.json", encode(state))
    atomic_write(target, encode(snapshot(metadata, state)))


def main():
    target = os.environ.get("MI_SESSION_DATA")
    if not target:
        return
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["write", "question", "gate", "cost"])
    parser.add_argument("ticket")
    parser.add_argument("gate", nargs="?")
    parser.add_argument("--answered", action="store_true")
    parser.add_argument("--failed", default="")
    parser.add_argument("--missing", default="")
    try:
        run(parser.parse_args(), target)
    except Exception as error:  # the one catch-all: a display file must never fail a Doer command
        print(f"mi-snapshot.py: not written ({type(error).__name__}: {error})", file=sys.stderr)


if __name__ == "__main__":
    main()
