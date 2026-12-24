#!/usr/bin/env python3
"""Which model wrote the plan, read from the session transcripts.

plan-model.py <state file> <plan_model> file <plan path>
plan-model.py <state file> <plan_model> native [<plan path>]

With a plan path, native keeps the approved plan there.

Exit 0 prints the model id. Exit 1: the plan is not plan_model's. Exit 2: cannot decide
(a transcript is missing or unreadable). 1 and 2 print one line on stderr.
"""
import datetime
import glob
import json
import os
import re
import sys

sys.dont_write_bytecode = True  # a first run must not leave a __pycache__ behind
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import engine as eng  # noqa: E402
from engine import matches  # noqa: E402


def stop(code, message):
    sys.stderr.write("plan gate: %s\n" % message)
    sys.exit(code)


try:
    ENGINE = eng.current()
except (eng.EngineError, OSError) as error:
    stop(2, str(error))
TOOLS = ENGINE.get("tools", {})
MODELS = ENGINE.get("models", {})
WRITERS = tuple(TOOLS.get("write", ()))
ENTER = TOOLS.get("plan_enter")
EXIT = TOOLS.get("plan_exit")
SUBAGENT = (TOOLS.get("subagent") or ["subagent"])[0]


def moment(text):
    try:
        # fromisoformat of the system Python 3.9 rejects a final Z.
        at = datetime.datetime.fromisoformat(re.sub(r"Z$", "+00:00", text))
    except (TypeError, ValueError):
        return None
    return at if at.tzinfo else at.replace(tzinfo=datetime.timezone.utc)


def lines_of(path):
    try:
        with open(path, encoding="utf-8", newline="") as handle:
            text = handle.read()
    except (OSError, UnicodeError) as error:
        stop(2, "%s cannot be read: %s" % (path, error))
    rows = text.split("\n")
    for number, row in enumerate(rows, 1):
        if not row.strip():
            continue
        try:
            yield json.loads(row)
        except ValueError:
            if number < len(rows):  # an unterminated last line is one still being written
                stop(2, "%s cannot be read: line %d is not JSON" % (path, number))


def calls_of(path, side):
    """The successful file writes and plan mode calls of one transcript."""
    pending, done, mode = {}, [], None
    for row in lines_of(path):
        if not isinstance(row, dict):
            continue
        if not side and row.get("permissionMode"):
            mode = row["permissionMode"]
        kind = row.get("type")
        message = row.get("message")
        content = message.get("content") if isinstance(message, dict) else None
        if not isinstance(content, list):
            continue
        for block in content:
            if not isinstance(block, dict):
                continue
            if kind == "assistant" and block.get("type") == "tool_use":
                if block.get("name") in WRITERS + (ENTER, EXIT):
                    pending[block.get("id")] = {
                        "id": block.get("id"), "name": block["name"], "input": block.get("input") or {},
                        "model": message.get("model"), "mode": mode, "side": side}
            elif kind == "user" and block.get("type") == "tool_result":
                call = pending.pop(block.get("tool_use_id"), None)
                if call is None or block.get("is_error"):
                    continue
                if call["name"] == ENTER:
                    mode = None if side else "plan"
                    continue
                if call["name"] == EXIT and not side:
                    mode = None
                result = row.get("toolUseResult")
                call["result_path"] = result.get("filePath") if isinstance(result, dict) else None
                call["plan"] = (result.get("plan") if isinstance(result, dict) else None) or call["input"].get("plan")
                call["edited"] = isinstance(result, dict) and bool(result.get("planWasEdited"))
                call["at"] = moment(row.get("timestamp"))
                done.append(call)
    return done


def collect(state):
    sessions = [s.get("id") for s in state.get("cost_sessions") or [] if isinstance(s, dict)]
    session_env = ENGINE.get("session_env", "")
    sessions.append(os.environ.get(session_env))
    sessions = [s for s in dict.fromkeys(sessions) if s and re.fullmatch(r"[A-Za-z0-9_-]+", s)]
    if not sessions:
        stop(2, "no session id to find a transcript with (%s is not set)" % session_env)
    config = eng.config_dir(ENGINE)
    root = os.path.join(glob.escape(config), "projects", "*")
    calls = {}  # by tool_use id: resumed and moved sessions leave copies of the same lines
    for session in sessions:
        main = sorted(glob.glob(os.path.join(root, session + ".jsonl")))
        if not main:
            stop(2, "no transcript found for session %s under %s/projects" % (session, config))
        sub = sorted(glob.glob(os.path.join(root, session, "subagents", "**", "*.jsonl"), recursive=True))
        for path in main + sub:
            for call in calls_of(path, path in sub):
                calls.setdefault(call["id"], call)
    for call in calls.values():
        if call["at"] is None or not call["model"]:
            stop(2, "a transcript call has no timestamp or no model, so its author is unknown")
    return sorted(calls.values(), key=lambda c: c["at"])


def writes_to(calls, path):
    target = os.path.realpath(path)
    return [c for c in calls if c["name"] in WRITERS
            and os.path.realpath(str(c["input"].get("file_path") or "")) == target]


def replay(writes):
    """The content the writes leave behind, None when they do not add up."""
    content = None
    for call in writes:
        given = call["input"]
        if call["name"] == "Write":
            content = given.get("content")
            continue
        for edit in given.get("edits") or [given]:
            old = edit.get("old_string")
            if content is None or old is None or old not in content:
                content = None
                break
            content = content.replace(old, edit.get("new_string") or "", -1 if edit.get("replace_all") else 1)
    return content


def check_file(calls, plan, wanted):
    try:
        with open(plan, encoding="utf-8", newline="") as handle:
            disk = handle.read()
    except (OSError, UnicodeError) as error:
        stop(2, "%s cannot be read: %s" % (plan, error))
    redo = "have an %s with model %s read it and rewrite it with one Write, then run the gate again" % (SUBAGENT, wanted)
    writes = writes_to(calls, plan)
    if not writes or replay(writes) != disk:
        stop(1, "%s was changed outside Write/Edit, so its author is unknown: %s" % (plan, redo))
    last = writes[-1]
    if not matches(last["model"], wanted):
        where = "subagent" if last["side"] else "main session"
        stop(1, "%s was last written by %s (%s), plan_model is %s: %s" % (plan, last["model"], where, wanted, redo))
    if any(c["name"] == EXIT and c["at"] > last["at"] for c in calls):
        stop(1, "%s is older than a plan approved in plan mode: delete it to use that one, or %s" % (plan, redo))
    return last["model"]


def keep_plan(approved, writes, keep, redo):
    """Leaves the approved text in keep. Only a copy of an earlier approval is replaced."""
    written = replay(writes)
    text = approved[-1]["plan"] or written
    if not text or (text != written and not approved[-1]["edited"]):
        stop(1, "the approved plan is not what the transcripts show written in plan mode: %s" % redo)
    try:
        with open(keep, encoding="utf-8", newline="") as handle:
            disk = handle.read()
    except FileNotFoundError:
        disk = None
    except (OSError, UnicodeError) as error:
        stop(2, "%s cannot be read: %s" % (keep, error))
    if disk == text:
        return
    # An earlier approval may carry no text either: the same fallback as above.
    earlier = [call["plan"] or replay([c for c in writes if c["at"] <= call["at"]]) for call in approved[:-1]]
    if disk is not None and disk not in earlier:
        stop(1, "%s is not the approved plan: delete it and run this again to keep the approved one, or %s" % (keep, redo))
    try:
        with open(keep, "w", encoding="utf-8", newline="") as handle:
            handle.write(text)
    except OSError as error:
        stop(2, "%s cannot be written: %s" % (keep, error))


def check_native(calls, state, wanted, keep=None):
    since = moment(state.get("created_at"))
    if since is None:
        stop(2, "the ticket has no readable created_at, so an approved plan cannot be matched to it")
    redo = "go back to plan mode on %s (%s), write the plan there and get it approved" % (wanted, MODELS.get("session") or wanted)
    approved = [c for c in calls if c["name"] == EXIT and not c["side"] and c["at"] >= since]
    if not approved:
        stop(1, "no plan was approved in plan mode for this ticket: %s" % redo)
    plan = approved[-1]["result_path"] or approved[-1]["input"].get("planFilePath")
    if not plan:
        stop(1, "the approved plan names no plan file: %s" % redo)
    writes = writes_to(calls, plan)
    if keep:  # a later draft nobody approved does not count
        writes = [c for c in writes if c["at"] <= approved[-1]["at"]]
    if not writes:
        stop(1, "no write of the plan file %s is in the transcripts: %s" % (plan, redo))
    last = writes[-1]
    if not matches(last["model"], wanted) or last["mode"] != "plan":
        where = "in plan mode" if last["mode"] == "plan" else "outside plan mode"
        stop(1, "%s was last written by %s %s, plan_model is %s: %s" % (plan, last["model"], where, wanted, redo))
    if keep:
        keep_plan(approved, writes, keep, redo)
    return last["model"]


def main(argv):
    if len(argv) not in (3, 4) or argv[2] not in ("file", "native") or (argv[2] == "file" and len(argv) != 4):
        stop(2, "usage: plan-model.py <state file> <plan_model> file <plan path> | native [<plan path>]")
    try:
        with open(argv[0], encoding="utf-8") as handle:
            state = json.load(handle)
    except (OSError, ValueError) as error:
        stop(2, "%s cannot be read: %s" % (argv[0], error))
    calls = collect(state)
    keep = argv[3] if len(argv) == 4 else None
    print(check_file(calls, keep, argv[1]) if argv[2] == "file" else check_native(calls, state, argv[1], keep))


if __name__ == "__main__":
    main(sys.argv[1:])
