#!/usr/bin/env python3
"""wk plugin: the state half of the nightly dream (DOER-8a). Python 3.9+ stdlib only. See docs/dream.md.

Takes one night (analyzer tallies, organizer statuses, counts, cost) and publishes branch
dream/<date>: learnings, proposals and a counts-only report. Every committed line is rendered
here from a template over a closed vocabulary; what does not parse goes to a private quarantine.

  dream_state.py precheck --repo PATH --reports DIR --date YYYY-MM-DD
      Read-only. JSON {"status": "exists"} or {"status": "ready", "parent": ref, "previous": [lines]}.
  dream_state.py apply --repo PATH --reports DIR --date YYYY-MM-DD --night FILE
      FILE: {"tallies": [{"stage","category","friction","revert","sources"}],
      "statuses": [{"stage","category","status"}], "stats": {...}, "cost": N}. Locks, merges, publishes.
Exit: 0 done or nothing to do, 1 fatal, 2 usage.
"""
import argparse, datetime as dt, fcntl, json, os, re, signal, subprocess, sys, tempfile
from collections import Counter

CATS = ["ac-quality", "plan-gaps", "test-coverage", "review-loop", "scope-creep",
        "tooling", "verification", "wrapup", "process", "other"]
SIGNALS = ("friction", "revert")
CAP = 9999
PROPOSALS = {"test": "Add a test that covers {c} problems found in stage {s} (seen in {k} units, {r} reverts)",
             "rule": "Add a mechanical check for {c} problems found in stage {s} (seen in {k} units, {r} reverts)",
             "review-line": "REVIEW.md: Check {c} before closing stage {s} (seen in {k} units, {r} reverts)"}
LEARN_RE = re.compile(r"^- stage ([1-5]) \| ([a-z-]+) \| friction ([0-9]{1,4}), revert ([0-9]{1,4}) \| as of ([0-9]{4}-[0-9]{2}-[0-9]{2})( \| CONFLICT)?$")
SUPERSEDED_RE = re.compile(r"^## Superseded ([0-9]{4}-[0-9]{2}-[0-9]{2})$")
REPORT_RE = re.compile(r"^(# Dream report [0-9]{4}-[0-9]{2}-[0-9]{2}|[a-z_]+: [0-9.]+)$")
SOURCE_RE = re.compile(r"^[0-9a-f]{12}$")
STAT_KEYS = ["units_transcripts", "units_tickets", "skipped_budget", "skipped_other", "bad_lines", "calls",
             "findings_valid", "dropped_findings", "dropped_replies", "dropped_entries", "quarantined",
             "proposals", "cost_missing", "ledger_reset"]
IDENTITY = {"GIT_AUTHOR_NAME": "doer-dream", "GIT_AUTHOR_EMAIL": "doer-dream@localhost",
            "GIT_COMMITTER_NAME": "doer-dream", "GIT_COMMITTER_EMAIL": "doer-dream@localhost"}
HINT = ""


PROP_RES = {}
for _kind, _template in PROPOSALS.items():  # one strict regex per proposal template
    _text = re.escape(_template)
    for _key, _group in (("c", "([a-z-]+)"), ("s", "([1-5])"), ("k", "([0-9]+)"), ("r", "([0-9]+)")):
        _text = _text.replace(re.escape("{" + _key + "}"), _group)
    PROP_RES[_kind] = re.compile("^- " + _text + "$")


def die(message, code=1):
    print("dream: " + message + (HINT if code == 1 else ""), file=sys.stderr)
    sys.exit(code)


def is_int(value):
    return isinstance(value, int) and not isinstance(value, bool)


def loads(text):
    """Strict JSON: no duplicate keys, no NaN or Infinity literals."""
    def pairs(items):
        if len({key for key, _ in items}) != len(items):
            raise ValueError("duplicate key")
        return dict(items)

    def constant(name):
        raise ValueError(name)
    return json.loads(text, object_pairs_hook=pairs, parse_constant=constant)


def valid_date(text):
    try:
        return dt.datetime.strptime(text, "%Y-%m-%d").strftime("%Y-%m-%d") == text
    except (ValueError, TypeError):
        return False


def cell_of(item):
    if isinstance(item, dict) and is_int(item.get("stage")) and 1 <= item["stage"] <= 5 and item.get("category") in CATS:
        return item["stage"], item["category"]
    return None


def clean(text):
    """Last gate: every line about to be committed must match a fixed template."""
    ok = [LEARN_RE, SUPERSEDED_RE, REPORT_RE, re.compile(r"^(# Dream (learnings|proposals)|## (test|rule|review-line))?$")] + list(PROP_RES.values())
    if not all(any(rx.match(line) for rx in ok) for line in text.splitlines()):
        die("internal error: a rendered line is outside the templates")
    return text


# ---------------------------------------------------------------- git
def git(repo, *args, stdin=None, index=None, check=True):
    """Plumbing only: no hooks, no fsmonitor, no signing, no inherited GIT_* or global config."""
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(IDENTITY, GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL="/dev/null")
    if index:
        env["GIT_INDEX_FILE"] = index
    done = subprocess.run(["git", "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false",
                           "-c", "commit.gpgsign=false", "-C", repo] + list(args),
                          input=stdin, capture_output=True, text=True, encoding="utf-8", errors="replace", env=env)
    if check and done.returncode != 0:
        die("git %s failed" % args[0])
    return done.stdout


def resolve_parent(repo):
    for ref in ("refs/remotes/origin/main", "refs/heads/main"):
        sha = git(repo, "rev-parse", "--verify", "-q", ref + "^{commit}", check=False).strip()
        if sha:
            return ref, sha
    return None, None


def read_blob(repo, ref, path):
    listing = git(repo, "ls-tree", ref, "--", path)
    if not listing.strip():
        return ""
    if not listing.startswith("100644 blob "):
        die("%s is not a regular file in %s" % (path, ref))
    return git(repo, "show", "%s:%s" % (ref, path))


def dream_branches(repo):
    names = git(repo, "for-each-ref", "--format=%(refname)", "refs/heads/dream/").split()
    return sorted(n[17:] for n in names if re.match(r"^refs/heads/dream/[0-9]{4}-[0-9]{2}-[0-9]{2}$", n) and valid_date(n[17:]))


def previous_ref(repo, parent_sha, branches):
    """Where last night's tables live: the newest dream branch, unless main already holds a newer merged night."""
    if not branches:
        return parent_sha
    listing = git(repo, "ls-tree", "--name-only", parent_sha, "dream/").split()
    merged = [m.group(1) for m in (re.match(r"^dream/report-([0-9]{4}-[0-9]{2}-[0-9]{2})\.md$", n) for n in listing)
              if m and valid_date(m.group(1))]
    return parent_sha if merged and max(merged) > branches[-1] else "refs/heads/dream/" + branches[-1]


def publish(repo, parent_sha, date, files):
    with tempfile.TemporaryDirectory() as tmp:
        index = os.path.join(tmp, "index")
        git(repo, "read-tree", parent_sha, index=index)
        for name, text in files.items():
            oid = git(repo, "hash-object", "-w", "--no-filters", "--stdin", stdin=text).strip()
            git(repo, "update-index", "--add", "--cacheinfo", "100644,%s,dream/%s" % (oid, name), index=index)
        tree = git(repo, "write-tree", index=index).strip()
        commit = git(repo, "commit-tree", tree, "-p", parent_sha, "-m", "dream: " + date).strip()
    git(repo, "update-ref", "refs/heads/dream/" + date, commit, "")  # empty old value: create only


# ---------------------------------------------------------------- state files
def parse_learnings(text, quarantine):
    active, superseded, section = {}, [], None
    for line in text.splitlines():
        if line in ("", "# Dream learnings"):
            continue
        heading = SUPERSEDED_RE.match(line)
        if heading and valid_date(heading.group(1)):
            section = heading.group(1)
            continue
        m = LEARN_RE.match(line)
        if not (m and m.group(2) in CATS and valid_date(m.group(5))):
            quarantine.append(line)
            continue
        row = (int(m.group(1)), m.group(2), int(m.group(3)), int(m.group(4)), m.group(5), bool(m.group(6)))
        if section:
            superseded.append((section, row))
        elif row[:2] in active:
            quarantine.append(line)  # a second active line for one cell is never silently dropped
        else:
            active[row[:2]] = row
    return active, superseded


def parse_proposals(text, quarantine):
    active, superseded, kind, section = {}, [], None, None
    for line in text.splitlines():
        heading, sup = re.match(r"^## (test|rule|review-line)$", line), SUPERSEDED_RE.match(line)
        if line in ("", "# Dream proposals"):
            continue
        if heading or (sup and valid_date(sup.group(1))):
            kind, section = (heading.group(1), None) if heading else (None, sup.group(1))
            continue
        hit = None
        for name, rx in PROP_RES.items():
            m = rx.match(line)
            if m and m.group(1) in CATS and (section or kind == name):
                hit = (name, int(m.group(2)), m.group(1), int(m.group(3)), int(m.group(4)))
        if not hit:
            quarantine.append(line)
        elif section:
            superseded.append((section,) + hit)
        elif hit[:3] in active:
            quarantine.append(line)
        else:
            active[hit[:3]] = hit[3:]
    return active, superseded


def row_line(row):
    return "- stage %d | %s | friction %d, revert %d | as of %s%s" % (row[0], row[1], row[2], row[3], row[4], " | CONFLICT" if row[5] else "")


def prop_line(kind, stage, category, k, r):
    return "- " + PROPOSALS[kind].format(c=category, s=stage, k=k, r=r)


def render_learnings(active, superseded):
    out = ["# Dream learnings", ""] + [row_line(active[key]) for key in sorted(active)]
    for day in sorted({d for d, _ in superseded}):
        out += ["", "## Superseded " + day] + [row_line(r) for r in sorted(r for d, r in superseded if d == day)]
    return clean("\n".join(out) + "\n")


def render_proposals(active, superseded):
    out = ["# Dream proposals"]
    for kind in PROPOSALS:
        out += ["", "## " + kind] + [prop_line(kind, key[1], key[2], *active[key]) for key in sorted(active) if key[0] == kind]
    for day in sorted({entry[0] for entry in superseded}):
        out += ["", "## Superseded " + day] + [prop_line(*e[1:]) for e in sorted(superseded) if e[0] == day]
    return clean("\n".join(out) + "\n")


def render_report(date, stats, cost):
    body = "".join("%s: %d\n" % (key, stats[key]) for key in STAT_KEYS)
    return clean("# Dream report %s\n\n%scost_usd: %.4f\n" % (date, body, cost))


def load_ledger(path, stats):
    try:
        with open(path, encoding="utf-8") as handle:
            cells = json.load(handle).get("cells")
    except (OSError, ValueError, AttributeError) as error:
        stats["ledger_reset"] += not isinstance(error, FileNotFoundError)  # a missing ledger is normal, a corrupt one is counted
        return {}
    if not isinstance(cells, dict):
        return {}
    return {k: {x for x in v if isinstance(x, str)} for k, v in cells.items() if isinstance(v, list)}


def write_private(path, text):
    tmp = path + ".tmp"
    with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as handle:
        handle.write(text)
    os.replace(tmp, path)


def load_night(path, stats):
    """Validate a night file; whatever does not fit the closed vocabulary is dropped and counted."""
    try:
        with open(path, encoding="utf-8") as handle:
            raw = loads(handle.read())
    except (OSError, ValueError):
        die("the night file is missing or unreadable", 2)
    if not isinstance(raw, dict):
        die("the night file is not an object", 2)
    stats["dropped_entries"] += len(set(raw) - {"tallies", "statuses", "stats", "cost"})
    given = raw.get("stats") if isinstance(raw.get("stats"), dict) else {}
    for key, value in given.items():
        if key in STAT_KEYS and is_int(value) and 0 <= value <= 10 ** 6:
            stats[key] += value
        else:
            stats["dropped_entries"] += 1
    cost = raw.get("cost")
    if not (isinstance(cost, (int, float)) and not isinstance(cost, bool) and 0 <= cost < 10 ** 6):  # also rejects NaN and inf
        cost = 0.0
        stats["cost_missing"] += 1
    tallies, statuses = {}, {}
    for item in raw.get("tallies") if isinstance(raw.get("tallies"), list) else []:
        cell = cell_of(item)
        if cell is None or not all(is_int(item.get(k)) and 0 <= item[k] <= CAP for k in SIGNALS) or not (item["friction"] or item["revert"]):
            stats["dropped_entries"] += 1
            continue
        sources = item.get("sources") if isinstance(item.get("sources"), list) else []
        good = {s for s in sources if isinstance(s, str) and SOURCE_RE.fullmatch(s)}
        stats["dropped_entries"] += len(sources) - len(good) + len(set(item) - {"stage", "category", "friction", "revert", "sources"})
        tally = tallies.setdefault(cell, {"friction": 0, "revert": 0, "sources": set()})
        for signal_name in SIGNALS:
            tally[signal_name] = min(CAP, tally[signal_name] + item[signal_name])
        tally["sources"] |= good
    for item in raw.get("statuses") if isinstance(raw.get("statuses"), list) else []:
        cell = cell_of(item)
        if cell not in tallies or item.get("status") not in ("ok", "conflict"):
            stats["dropped_entries"] += 1
            continue
        stats["dropped_entries"] += len(set(item) - {"stage", "category", "status"})
        statuses.setdefault(cell, set()).add(item["status"])
    return tallies, statuses, float(cost) + 0.0  # + 0.0 turns -0.0 into 0.0


# ---------------------------------------------------------------- the two operations
def existing(repo, reports, date):
    """True when dream/<date> exists; rebuilds the local report from it when that copy is missing."""
    if not git(repo, "rev-parse", "-q", "--verify", "refs/heads/dream/" + date, check=False).strip():
        return False
    local = os.path.join(reports, date + ".md")
    blob = "" if os.path.exists(local) else read_blob(repo, "refs/heads/dream/" + date, "dream/report-%s.md" % date)
    if blob:
        os.makedirs(reports, exist_ok=True)
        write_private(local, clean(blob))
    return True


def plan(repo, date, rerun=False):
    """Parent commit and where last night's tables live; dies on a backfill or with nothing to build on.
    rerun: the night's own branch may exist and is not history (an intake-only run or a dry run)."""
    branches = dream_branches(repo)
    if branches and date < branches[-1]:
        die("dream/%s already exists, so %s can no longer be recovered" % (branches[-1], date), 2)
    parent_ref, parent_sha = resolve_parent(repo)
    if not parent_sha:
        die("neither origin/main nor main exists to build on")
    return parent_ref, parent_sha, previous_ref(repo, parent_sha, [b for b in branches if b < date] if rerun else branches)


def precheck(repo, reports, date, check_existing=True):
    if check_existing and existing(repo, reports, date):
        return {"status": "exists"}
    parent_ref, _, source = plan(repo, date, not check_existing)
    learned, _ = parse_learnings(read_blob(repo, source, "dream/learnings.md"), [])
    return {"status": "ready", "parent": parent_ref, "previous": [row_line(learned[k]) for k in sorted(learned)]}


def apply_night(repo, reports, date, night_path, branch=True, dry_run=False, emit=None):
    """branch=False publishes no branch; dry_run writes nothing; emit(found) gets every proposal the night
    makes (dicts of kind, stage, category, tonight's friction and revert, units) before any state is written."""
    stats = Counter()
    tallies, status_sets, cost = load_night(night_path, stats)
    check = branch and not dry_run
    if check and existing(repo, reports, date):
        return "dream: dream/%s exists" % date
    _, parent_sha, source = plan(repo, date, not check)
    found, quarantine = [], []
    learned, learned_sup = parse_learnings(read_blob(repo, source, "dream/learnings.md"), quarantine)
    proposed, proposed_sup = parse_proposals(read_blob(repo, source, "dream/proposals.md"), quarantine)
    ledger_path = os.path.join(reports, "dream-seen.json")
    ledger = load_ledger(ledger_path, stats)
    for cell, tally in sorted(tallies.items()):
        key = "%d|%s" % cell
        ledger.setdefault(key, set()).update(tally["sources"])
        old, seen = learned.get(cell), status_sets.get(cell)
        conflict = ("conflict" in seen) if seen else (old[5] if old else False)
        new = (cell[0], cell[1], min(CAP, (old[2] if old else 0) + tally["friction"]),
               min(CAP, (old[3] if old else 0) + tally["revert"]), date, conflict)
        if old and old != new:
            learned_sup.append((date, old))
        learned[cell] = new
        repeats = len(ledger[key])
        if repeats >= 2 or new[3] >= 1:
            for kind in PROPOSALS:
                pkey, value = (kind,) + cell, (repeats, new[3])
                found.append({"kind": kind, "stage": cell[0], "category": cell[1], "friction": tally["friction"], "revert": tally["revert"], "units": repeats})
                if proposed.get(pkey) != value:
                    if pkey in proposed:
                        proposed_sup.append((date, kind, cell[0], cell[1]) + proposed[pkey])
                    proposed[pkey] = value
                    stats["proposals"] += 1
    stats["quarantined"] = len(quarantine)
    if emit:  # before any write: a failed emit leaves the night to be rerun
        emit(found)
    if dry_run:
        return "dream: dry run, nothing written"
    if quarantine:
        try:
            with open(os.path.join(reports, "quarantine.txt"), "a", encoding="utf-8") as handle:
                handle.write("\n".join(quarantine) + "\n")
        except OSError:
            die("cannot write the quarantine")
    report = render_report(date, stats, cost)
    local = os.path.join(reports, date + ".md")
    if not tallies:
        write_private(local, report)
        return "dream: no findings, report only"
    files = {"learnings.md": render_learnings(learned, learned_sup), "proposals.md": render_proposals(proposed, proposed_sup),
             "report-%s.md" % date: report} if branch else None
    write_private(ledger_path, json.dumps({"cells": {k: sorted(v) for k, v in ledger.items()}}, sort_keys=True))
    if branch:
        publish(repo, parent_sha, date, files)
    write_private(local, report)
    return "dream: created dream/" + date if branch else "dream: no branch published"


def main(argv):
    global HINT
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    parser = argparse.ArgumentParser(prog="dream_state.py", description="State half of the nightly dream.")
    parser.add_argument("command", choices=("precheck", "apply"))
    parser.add_argument("--repo", required=True)
    parser.add_argument("--reports", required=True)
    parser.add_argument("--date", required=True)
    parser.add_argument("--night")
    args = parser.parse_args(argv)
    if not valid_date(args.date) or (args.command == "apply" and not args.night):
        die("bad --date, or apply without --night", 2)
    repo, reports = git(args.repo, "rev-parse", "--show-toplevel", check=False).strip(), os.path.abspath(args.reports)
    if not repo:
        die("--repo is not a git repository", 2)
    if args.command == "precheck":
        print(json.dumps(precheck(repo, reports, args.date), indent=1))
        return 0
    os.makedirs(reports, exist_ok=True)
    lock = open(os.path.join(reports, "dream.lock"), "a")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        print("dream: another run holds the lock")
        return 0
    HINT = " (rerun with --date %s before the next scheduled run, or this night cannot be recovered)" % args.date
    print(apply_night(repo, reports, args.date, args.night))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
