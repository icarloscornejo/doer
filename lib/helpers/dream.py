#!/usr/bin/env python3
"""wk plugin: the nightly dream, runner half (DOER-8b). Python 3.9+ stdlib only. See docs/dream.md.

Reads one local day of the personal instance (transcripts, and Doer tickets closed that day), has
headless claude tag problems in a closed vocabulary (no tools, stdin only), and hands the validated
tallies and statuses to dream_state.py, which publishes branch dream/<date>.

Usage: dream.py [--date YYYY-MM-DD] [--repo PATH] [--analyzer-model M] [--organizer-model M]
                [--effort E] [--max-calls N] [--dry-run]
Exit: 0 done or nothing to do, 1 fatal, 2 usage. WK_DREAM_TEST_HOME replaces the home (tests only),
WK_CLAUDE_BIN the claude binary (no PATH fallback when set), WK_DREAM_TIMEOUT the 600 s per-call timeout.
"""
import argparse, atexit, datetime as dt, fcntl, hashlib, json, os, re, shutil, signal, subprocess, sys, tempfile
from collections import Counter
sys.dont_write_bytecode = True  # a first run must not leave a __pycache__ behind
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dream_state as ds  # noqa: E402
import dream_intake as di  # noqa: E402
import engine as eng  # noqa: E402
CLAUDE = eng.load("claude")  # by name: the runner starts that program itself, whatever session runs it
MARKER = "DOER-DREAM-INPUT"
STAGE_STATUSES = {"pending", "in_progress", "complete", "skipped", "imported"}
LOOP_OUTCOMES = {"converged", "accepted_with_residuals"}
STATE_FILES = ("dream.lock", "dream-seen.json", "dream-seen.json.tmp", "quarantine.txt")
RUNNER_STATS = ("units_transcripts", "units_tickets", "skipped_budget", "skipped_other", "bad_lines", "calls",
                "findings_valid", "dropped_findings", "dropped_replies", "dropped_entries", "cost_missing")
ANALYZER = ("You tag problems found in one work session or one closed ticket of a development workflow with "
            "stages 1 (acceptance criteria), 2 (plan), 3 (build), 4 (verify), 5 (wrapup). Reply with JSON only: "
            '{"findings":[{"stage":1-5,"category":"<one of %s>","signal":"friction or revert"}]}. '
            "friction is rework, a stall or a repeated correction; revert is work that was undone. At most 20 "
            "findings, no other keys, no free text; an empty list is fine." % ", ".join(ds.CATS))
ORGANIZER = ("You review tonight's counts per (stage, category) cell against the previous table. For every cell "
             'tonight touched, answer "ok", or "conflict" when it contradicts the previous table in a way you '
             'cannot settle. Reply with JSON only: {"entries":[{"stage":1-5,"category":"<one of %s>",'
             '"status":"ok or conflict"}]}. No other keys, no free text.' % ", ".join(ds.CATS))
_TS = re.compile(r"^(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}:\d{2})(\.\d+)?(Z|[+-]\d{2}:?\d{2})?$")


def parse_ts(value):
    """ISO 8601 with Z, offsets and any fraction, safe on Python 3.9; None when unparsable."""
    match = _TS.match(value) if isinstance(value, str) else None
    if not match:
        return None
    zone = match.group(4) or "Z"
    zone = "+00:00" if zone == "Z" else (zone if ":" in zone else zone[:3] + ":" + zone[3:])
    try:  # astimezone() here: a timestamp near the datetime limits must not overflow later
        return dt.datetime.fromisoformat("%sT%s.%s%s" % (match.group(1), match.group(2), ((match.group(3) or ".")[1:] + "000000")[:6], zone)).astimezone()
    except (ValueError, OverflowError):
        return None


def local_date(moment):
    return moment.date().isoformat()


def pick(value, allowed, default="other"):
    return value if isinstance(value, str) and value in allowed else default


# ---------------------------------------------------------------- path safety
def forbidden(path, work):
    """True when a path, as given or resolved, has a .claude-in component (any case) or lies in the work profile."""
    real = os.path.realpath(path)
    names = [p.lower() for c in (os.path.abspath(path), real) for p in c.split(os.sep)]
    return ".claude-in" in names or real == work or real.startswith(work + os.sep)


def safe(path, root, work):
    real = os.path.realpath(path)
    return (real == root or real.startswith(root + os.sep)) and not forbidden(path, work)


def real_dir(path, root, work, stats):
    """A real directory inside root; a link or an escape is counted once and refused, never listed."""
    if os.path.islink(path) or not safe(path, root, work):
        stats["skipped_other"] += os.path.lexists(path)
        return False
    return os.path.isdir(path)


def usable_file(path, root, work, stats):
    """A regular, unlinked, singly linked file inside root; anything else that exists is counted and refused."""
    try:
        ok = not os.path.islink(path) and safe(path, root, work) and os.path.isfile(path) and os.stat(path).st_nlink == 1
    except OSError:
        ok = False
    stats["skipped_other"] += (not ok) and os.path.lexists(path)
    return ok


def children(path, root, work, stats, is_dir, suffix=""):
    try:
        names = sorted(e.name for e in os.scandir(path) if e.name.endswith(suffix))
    except OSError:
        return []
    check = real_dir if is_dir else usable_file
    return [p for p in (os.path.join(path, n) for n in names) if check(p, root, work, stats)]


# ---------------------------------------------------------------- units
def message_text(record):
    message = record.get("message")
    content = message.get("content") if isinstance(message, dict) else None
    if record.get("type") not in ("user", "assistant"):
        return ""
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(b["text"] for b in content
                         if isinstance(b, dict) and b.get("type") == "text" and isinstance(b.get("text"), str))
    return ""


def read_transcript(path, date, stats):
    texts, cwds, first_user, stamp = [], set(), None, ""
    with open(path, "rb") as handle:
        for raw in handle:
            if not raw.strip():
                continue
            try:
                record = json.loads(raw.decode("utf-8"))
            except ValueError:  # includes bytes that do not decode
                stats["bad_lines"] += 1
                continue
            if not isinstance(record, dict) or record.get("isSidechain"):
                continue
            text = message_text(record)
            if text and record.get("type") == "user" and first_user is None:
                first_user = text
            moment = parse_ts(record.get("timestamp"))
            if moment is None or local_date(moment) != date:
                continue
            if isinstance(record.get("cwd"), str) and "\0" not in record["cwd"]:
                cwds.add(record["cwd"])
            if text:
                texts.append(text)
                stamp = max(stamp, moment.isoformat())
    return texts, cwds, first_user or "", stamp


def find_root(cwd, work):
    here = os.path.abspath(cwd)
    for _ in range(8):
        if forbidden(here, work) or not os.path.isdir(here):
            return None
        if os.path.isdir(os.path.join(here, ".doer", "tickets")):
            return os.path.realpath(here)
        here = os.path.dirname(here)
    return None


def project_ticket(path, date):
    """('unit', (projection text, stamp)), ('no', None) or ('bad', None)."""
    try:
        with open(path, encoding="utf-8") as handle:
            meta = json.load(handle)
    except (OSError, ValueError):
        return "bad", None
    if not isinstance(meta, dict) or any(k in meta and not isinstance(meta[k], t) for k, t in
                                         (("stages", dict), ("code_review", list), ("lessons_captured", list))):
        return "bad", None
    stages = meta.get("stages") or {}
    five = stages.get("5") if isinstance(stages.get("5"), dict) else {}
    if five.get("status") != "complete":
        return "no", None
    moment = parse_ts(five.get("completed_at"))
    three = stages.get("3") if isinstance(stages.get("3"), dict) else {}
    if moment is None or ("iterations" in three and not ds.is_int(three["iterations"])):
        return "bad", None
    if local_date(moment) != date:
        return "no", None
    reviews = [r for r in meta.get("code_review", []) if isinstance(r, dict)]
    size = lambda r, key: len(r[key]) if isinstance(r.get(key), list) else 0  # noqa: E731
    lessons = Counter("general" if isinstance(x, dict) and x.get("scope") == "general" else "project" for x in meta.get("lessons_captured", []))
    projection = {"kind": "ticket", "no_pr": meta.get("no_pr") is True, "iterations": min(99, max(0, three.get("iterations", 0))),
                  "statuses": {n: pick(stages[n].get("status") if isinstance(stages.get(n), dict) else None, STAGE_STATUSES) for n in "12345"},
                  "loop_outcome": pick(three.get("loop_outcome"), LOOP_OUTCOMES),
                  "review": {"blockers": sum(size(r, "blockers") for r in reviews[:1]) + sum(size(r, "new_blockers") for r in reviews[1:]),
                             "auto_fixes": sum(size(r, "auto_fixes") for r in reviews), "suggestions": sum(size(r, "suggestions") for r in reviews),
                             "info": sum(size(r, "info") for r in reviews)},
                  "lessons": {"general": lessons["general"], "project": lessons["project"]}}
    return "unit", (json.dumps(projection, sort_keys=True), moment.isoformat(), di.key_of(meta.get("ticket_id")))


def discover(home, date, work):
    stats, units, cwds, roots = Counter(), [], set(), set()
    projects = os.path.join(home, "projects")
    for project in (children(projects, home, work, stats, True) if real_dir(projects, home, work, stats) else []):
        for path in children(project, home, work, stats, False, ".jsonl"):
            real = os.path.realpath(path)
            try:
                texts, found, first_user, stamp = read_transcript(real, date, stats)
            except OSError:
                stats["skipped_other"] += 1
                continue
            if first_user.startswith(MARKER):
                continue
            cwds |= found
            body = "\n".join(texts)
            if texts:
                body = body if len(body) <= 12000 else body[:5995] + "\n...\n" + body[-6000:]
                units.append({"kind": "transcript", "source": hashlib.sha256(("transcript" + real).encode()).hexdigest()[:12], "text": body, "stamp": stamp})
    roots = {r for r in (find_root(c, work) for c in cwds) if r}
    for root in sorted(roots):
        if not (real_dir(os.path.join(root, ".doer"), root, work, stats) and real_dir(os.path.join(root, ".doer", "tickets"), root, work, stats)):
            continue
        for tdir in children(os.path.join(root, ".doer", "tickets"), root, work, stats, True):
            meta = os.path.join(tdir, "metadata.json")
            if not usable_file(meta, root, work, stats):
                continue
            outcome, found = project_ticket(os.path.realpath(meta), date)
            if outcome == "bad":
                stats["skipped_other"] += 1
            elif outcome == "unit":
                units.append({"kind": "ticket", "source": hashlib.sha256(("ticket" + os.path.realpath(meta)).encode()).hexdigest()[:12], "text": found[0], "stamp": found[1], "key": found[2]})
    units.sort(key=lambda u: (u["stamp"], u["source"]), reverse=True)
    return units, stats


# ---------------------------------------------------------------- calls
def find_claude():
    path = os.environ.get("WK_CLAUDE_BIN")
    path = shutil.which("claude") if path is None else path  # when the variable is set there is no PATH fallback
    if not path or not os.path.isfile(path) or not os.access(path, os.X_OK):
        ds.die("claude was not found or is not executable")
    return os.path.abspath(path)


def call_claude(binary, model, effort, role, instructions, data, home, tmp, timeout, stats, costs):
    """One headless claude call; returns the result text, or None when the envelope is fine but the result is not text."""
    prompt = "%s\nROLE: %s\n%s\nINPUT:\n%s\n" % (MARKER, role, instructions, data)
    env = {"PATH": os.environ.get("PATH") or "/usr/bin:/bin", "HOME": os.environ.get("HOME") or home,
           "TMPDIR": tmp, "LANG": os.environ.get("LANG") or "C.UTF-8", CLAUDE["config_env"]: home}
    command = [binary, "-p", "--safe-mode", "--model", model, "--effort", effort, "--output-format", "json",
               "--no-session-persistence", "--tools", "", "--permission-mode", "dontAsk"]
    stats["calls"] += 1
    with tempfile.TemporaryDirectory() as workdir:
        try:
            done = subprocess.run(command, input=prompt, capture_output=True, text=True, encoding="utf-8", errors="replace",
                                  timeout=timeout, cwd=workdir, env=env)
        except subprocess.TimeoutExpired:
            ds.die("a claude call timed out")
        except OSError:
            ds.die("cannot run claude")
    if done.returncode != 0:
        ds.die("claude exited with %d" % done.returncode)
    try:
        envelope = ds.loads(done.stdout)
    except (ValueError, RecursionError):
        ds.die("claude returned an unreadable envelope")
    if not isinstance(envelope, dict) or envelope.get("is_error"):
        ds.die("claude reported an error")
    cost = envelope.get("total_cost_usd")
    if isinstance(cost, (int, float)) and not isinstance(cost, bool) and 0 <= cost < 10 ** 6:
        costs.append(float(cost))
    else:
        stats["cost_missing"] += 1
    return envelope["result"] if isinstance(envelope.get("result"), str) else None


def parse_reply(text):
    fenced = re.match(r"^```[a-z]*\n(.*)\n```$", (text or "").strip(), re.S)
    try:
        value = ds.loads(fenced.group(1) if fenced else (text or ""))
    except (ValueError, RecursionError):
        return None
    return value if isinstance(value, dict) else None


# ---------------------------------------------------------------- main
def main(argv):
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    parser = argparse.ArgumentParser(prog="dream.py", description="Nightly dream for Doer, runner half.")
    parser.add_argument("--date")
    parser.add_argument("--repo")
    parser.add_argument("--analyzer-model", default=CLAUDE["models"]["light"])
    parser.add_argument("--organizer-model", default=CLAUDE["models"]["execute"])
    parser.add_argument("--effort", default="low")
    parser.add_argument("--max-calls", type=int, default=30)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--intake-out", help="write the findings for drvr intake here; the branch then needs --branch")
    parser.add_argument("--branch", action="store_true", help="publish dream/<date> even with --intake-out")
    parser.add_argument("--intake-project", default="DOER")
    parser.add_argument("--intake-repo", default="doer")
    args = parser.parse_args(argv)
    date = args.date or (dt.date.today() - dt.timedelta(days=1)).isoformat()
    models = (args.analyzer_model, args.organizer_model)
    if not ds.valid_date(date) or args.effort not in ("low", "medium", "high", "xhigh", "max") or args.max_calls < 2 \
            or not all(re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._\[\]-]*", m) for m in models):
        ds.die("bad --date, --effort, --max-calls or model id", 2)
    repo = ds.git(args.repo or os.getcwd(), "rev-parse", "--show-toplevel", check=False).strip()
    if not repo:
        ds.die("--repo is not a git repository", 2)
    work = os.path.realpath(os.path.expanduser("~/.claude-in"))
    home = os.path.realpath(os.environ.get("WK_DREAM_TEST_HOME") or os.path.expanduser("~/.claude-me"))
    reports = os.path.join(home, "wk", "dreams")
    if forbidden(home, work):
        ds.die("refusing a home that is, or is inside, the work profile", 2)
    problem = di.check_path(args.intake_out, lambda p: forbidden(p, work)) if args.intake_out else None
    if problem:
        ds.die(problem, 2)
    if args.dry_run and not args.intake_out:  # with --intake-out a dry run goes on to the model calls and prints the findings
        units, stats = discover(home, date, work)
        print("units: transcripts=%d tickets=%d skipped_budget=%d skipped_other=%d" % (
            sum(u["kind"] == "transcript" for u in units), sum(u["kind"] == "ticket" for u in units),
            max(0, len(units) - (args.max_calls - 1)), stats["skipped_other"]))
        print("parent: %s" % (ds.resolve_parent(repo)[0] or "none"))
        print("target: dream/" + date)
        return 0
    wk, tmp = os.path.join(home, "wk"), os.path.join(reports, "tmp")
    files = [os.path.join(reports, n) for n in STATE_FILES + (date + ".md", date + ".md.tmp")]
    if any(os.path.islink(p) for p in [wk, reports, tmp] + files) or not safe(reports, home, work) \
            or any(os.path.lexists(p) and os.stat(p).st_nlink > 1 for p in files):  # a hard link could write into another profile
        ds.die("refusing a link in the reports path", 2)
    dry, branch = args.dry_run, args.branch or not args.intake_out
    if dry:  # a dry run writes under no profile: its temp dir is private, goes away, and never lies in the work profile
        if any(forbidden(os.environ[v], work) for v in ("TMPDIR", "TEMP", "TMP") if os.environ.get(v)):
            ds.die("refusing a temp dir inside the work profile", 2)
        tmp = tempfile.mkdtemp()
        atexit.register(shutil.rmtree, tmp, True)
    else:
        os.makedirs(tmp, mode=0o700, exist_ok=True)
    tempfile.tempdir = tmp  # every temporary file, the child's and dream_state's, lives in the validated dir
    lock = None if dry else open(os.path.join(reports, "dream.lock"), "a")
    try:
        if lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        print("dream: another run holds the lock")
        return 0
    ds.HINT = " (rerun with --date %s before the next scheduled run, or this night cannot be recovered)" % date
    state = ds.precheck(repo, reports, date, branch and not dry)
    if state["status"] == "exists":
        print("dream: dream/%s exists%s" % (date, ", no findings written" if args.intake_out else ""))
        return 0
    units, stats = discover(home, date, work)
    stats["units_transcripts"] = sum(u["kind"] == "transcript" for u in units)
    stats["units_tickets"] = len(units) - stats["units_transcripts"]
    selected = units[:args.max_calls - 1]
    stats["skipped_budget"] = len(units) - len(selected)
    try:
        timeout = int(os.environ.get("WK_DREAM_TIMEOUT", "600"))
    except ValueError:
        timeout = 600
    binary = find_claude() if selected else None
    costs, tallies, statuses = [], {}, []
    for unit in selected:
        reply = parse_reply(call_claude(binary, models[0], args.effort, "analyzer", ANALYZER, unit["text"], home, tmp, timeout, stats, costs))
        items = reply.get("findings") if reply else None
        if not isinstance(items, list):
            stats["dropped_replies"] += 1
            continue
        kept = 0
        for item in items:
            cell, signal_name = ds.cell_of(item), item.get("signal") if isinstance(item, dict) else None
            if cell is None or signal_name not in ds.SIGNALS or kept >= 20:
                stats["dropped_findings"] += 1
                continue
            kept += 1
            tally = tallies.setdefault(cell, {"friction": 0, "revert": 0, "sources": set(), "keys": set()})
            tally[signal_name] = min(ds.CAP, tally[signal_name] + 1)
            tally["sources"].add(unit["source"])
            tally["keys"].update([unit["key"]] if unit.get("key") else [])
            stats["findings_valid"] += 1
    if tallies:
        data = json.dumps({"tonight": [{"stage": c[0], "category": c[1], "friction": t["friction"], "revert": t["revert"]} for c, t in sorted(tallies.items())],
                           "previous": state["previous"]}, sort_keys=True)
        reply = parse_reply(call_claude(binary, models[1], args.effort, "organizer", ORGANIZER, data, home, tmp, timeout, stats, costs))
        entries = reply.get("entries") if reply else None
        if not isinstance(entries, list):
            ds.die("the organizer reply is not usable")
        stats["dropped_entries"] += len(set(reply) - {"entries"})
        for entry in entries:
            cell = ds.cell_of(entry)
            if cell not in tallies or entry.get("status") not in ("ok", "conflict"):
                stats["dropped_entries"] += 1
                continue
            stats["dropped_entries"] += len(set(entry) - {"stage", "category", "status"})
            statuses.append({"stage": cell[0], "category": cell[1], "status": entry["status"]})
    night = {"tallies": [{"stage": c[0], "category": c[1], "friction": t["friction"], "revert": t["revert"], "sources": sorted(t["sources"])} for c, t in sorted(tallies.items())],
             "statuses": statuses, "stats": {k: stats[k] for k in RUNNER_STATS}, "cost": sum(costs)}
    with tempfile.TemporaryDirectory() as workdir:
        path = os.path.join(workdir, "night.json")
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(night, handle, allow_nan=False)
        keys = {c: sorted(t["keys"]) for c, t in tallies.items()}

        def emit(found):  # a dry run prints, a real run writes: before dream_state keeps anything, so a failed write is rerun
            text = di.dump(di.findings(found, keys, date, args.intake_project, args.intake_repo))
            try:
                sys.stdout.write(text) if dry else di.write(args.intake_out, text)
            except OSError:
                ds.die("cannot write the intake output")
        print(ds.apply_night(repo, reports, date, path, branch, dry, emit if args.intake_out else None), file=sys.stderr if dry else sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
