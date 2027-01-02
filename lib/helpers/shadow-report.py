#!/usr/bin/env python3
"""Shadow scorecard: is the device tester good enough to stop skipping Stage 4? (docs/commands.md, "Shadow scorecard")

  shadow-report.py [--outcomes FILE] REPO_DIR...

Prints one JSON report (per repo and total) from the shadow records under <REPO_DIR>/.doer/tickets/*.
Exit 0 whatever the criterion says; exit 2 for an unusable input."""
import argparse, json, os, re, statistics, sys
from typing import Any, Dict, List, Optional, Tuple

# Placeholders: DOER-23 sets the real defaults. A repo overrides any of them under "shadow_exit" in .doer/config.json.
DEFAULTS: Dict[str, float] = {"min_tickets": 10, "min_runtime_acs": 30, "min_outcomes": 10, "min_true_fail": 3,
                              "max_false_pass": 0, "max_false_fail": 2, "max_not_exercised_pct": 30, "max_not_ok_pct": 30}
VERDICTS = ("PASS", "FAIL", "NOT_EXERCISED")


def die(message: str) -> None:
    print("shadow-report.py: " + message, file=sys.stderr)
    sys.exit(2)


def read_json(path: str) -> Any:
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def has_text(value: Any) -> bool:
    return isinstance(value, str) and value.strip() != ""


def stage4_record(meta: Dict[str, Any]) -> Optional[Dict[str, Any]]:
    shadow = ((meta.get("stages") or {}).get("4") or {}).get("shadow")
    if not isinstance(shadow, dict):
        return None
    if shadow.get("status") == "not_applicable":
        return {"not_applicable": True}
    if shadow.get("status") != "ok":
        return {"ok": False}
    verdicts, evidence = shadow.get("ac_verdicts") or {}, shadow.get("evidence") or {}
    ids = [m.group(1) for m in (re.match(r"(AC-[0-9]+)", text) for text in (meta.get("ac") or {}).get("in_scope") or []) if m]
    result: Dict[str, str] = {}
    for ac_id in ids:  # the combine rule: a missing verdict, or a PASS without evidence, was not exercised
        verdict = verdicts.get(ac_id)
        if verdict == "PASS" and not has_text(evidence.get(ac_id)):
            verdict = "NOT_EXERCISED"
        result[ac_id] = verdict if verdict in ("PASS", "FAIL") else "NOT_EXERCISED"
    return {"ok": True, "verdicts": result, "seconds": shadow.get("seconds"), "cost": shadow.get("cost_usd")}


def bugfix_record(record: Any) -> Optional[Dict[str, Any]]:
    if not isinstance(record, dict) or record.get("shadow") is not True:
        return None
    outcome = record.get("outcome")
    if outcome == "UNAVAILABLE":
        return {"ok": False}
    verdict = outcome if outcome in ("PASS", "FAIL") else "NOT_EXERCISED"  # UNCLEAR is not exercised, on purpose
    return {"ok": True, "verdicts": {"AC-1": verdict}, "seconds": record.get("seconds"), "cost": record.get("cost_usd")}


def read_ticket(folder: str) -> Tuple[Optional[Dict[str, Any]], int]:
    """(record or None, unreadable files)."""
    skipped = 0
    nothing_to_see = None  # kept only when no other file holds a run
    for name in ("metadata.json", "bugfix.json", "device-verification.json"):
        path = os.path.join(folder, name)
        if not os.path.isfile(path):
            continue
        try:
            data = read_json(path)
            record = (stage4_record(data) if name == "metadata.json"
                      else bugfix_record(data.get("device_verification") if name == "bugfix.json" else data))
        except (OSError, ValueError, AttributeError):
            skipped += 1
            continue
        if record and record.get("not_applicable"):
            nothing_to_see = record
        elif record:
            return record, skipped
    return nothing_to_see, skipped


def load_outcomes(path: Optional[str]) -> Tuple[Dict[Tuple[str, str], Dict[str, Any]], int]:
    outcomes: Dict[Tuple[str, str], Dict[str, Any]] = {}  # (ticket, ac) -> line; a later line wins
    bad = 0
    if not path:
        return outcomes, bad
    try:
        lines = open(path, encoding="utf-8").read().splitlines()
    except OSError as error:
        die("cannot read outcomes file: %s" % error)
    for line in filter(str.strip, lines):
        try:
            entry = json.loads(line)
            if entry["correct"] not in ("PASS", "FAIL") or not has_text(entry["ticket"]) or not has_text(entry["ac"]):
                raise ValueError
        except (ValueError, KeyError, TypeError):
            bad += 1
            continue
        outcomes[(entry["ticket"], entry["ac"])] = entry
    return outcomes, bad


def thresholds(repo_dir: str) -> Dict[str, float]:
    path = os.path.join(repo_dir, ".doer", "config.json")
    merged = dict(DEFAULTS)
    if not os.path.isfile(path):
        return merged
    try:
        override = (read_json(path) or {}).get("shadow_exit") or {}
        for key, value in override.items():
            if key in DEFAULTS:
                if isinstance(value, bool) or not isinstance(value, (int, float)):
                    raise ValueError(key)
                merged[key] = value
    except (OSError, ValueError, AttributeError) as error:
        die("%s: unusable shadow_exit config (%s)" % (path, error))
    return merged


def percent(part: int, whole: int) -> float:
    return 100.0 * part / whole if whole else 0.0


def criterion(stats: Dict[str, Any], limits: Dict[str, float]) -> Dict[str, Any]:
    checks = {
        "min_tickets": stats["tickets"] >= limits["min_tickets"],
        "min_runtime_acs": stats["runtime_acs"] >= limits["min_runtime_acs"],
        "min_outcomes": stats["outcomes_checked"] >= limits["min_outcomes"],
        "min_true_fail": stats["true_fail"] >= limits["min_true_fail"],
        "max_false_pass": stats["false_pass"] <= limits["max_false_pass"],
        "max_false_fail": stats["false_fail"] <= limits["max_false_fail"],
        "max_not_exercised_pct": percent(stats["NOT_EXERCISED"], stats["runtime_acs"]) <= limits["max_not_exercised_pct"],
        "max_not_ok_pct": percent(stats["not_ok"], stats["tickets"]) <= limits["max_not_ok_pct"],
    }
    failed = [name for name, passed in checks.items() if not passed]
    return {"met": not failed, "failed": failed, "thresholds": limits,
            "missing_true_fail": max(0, limits["min_true_fail"] - stats["true_fail"]),
            "met_without_min_true_fail": not set(failed) - {"min_true_fail"}}


def summarize(tickets: List[Dict[str, Any]], skipped: int, bad_limits: Dict[str, float]) -> Dict[str, Any]:
    total = len(tickets)
    tickets = [ticket for ticket in tickets if not ticket.get("not_applicable")]
    counts = {verdict: 0 for verdict in VERDICTS}
    for ticket in tickets:
        for verdict in ticket.get("verdicts", {}).values():
            counts[verdict] += 1
    seconds = [t["seconds"] for t in tickets if t["ok"] and isinstance(t.get("seconds"), (int, float))]
    costs = [t["cost"] for t in tickets if isinstance(t.get("cost"), (int, float))]
    stats: Dict[str, Any] = {
        "tickets": len(tickets), "not_ok": sum(1 for t in tickets if not t["ok"]), "runtime_acs": sum(counts.values()), **counts,
        "median_seconds": statistics.median(seconds) if seconds else None,
        "cost_per_ticket": round(sum(costs) / len(costs), 4) if costs else None,
        "outcomes_checked": sum(t.get("checked", 0) for t in tickets),
        "false_pass": sum(t.get("false_pass", 0) for t in tickets), "false_fail": sum(t.get("false_fail", 0) for t in tickets),
        "true_fail": sum(t.get("true_fail", 0) for t in tickets),
        "not_applicable": total - len(tickets), "skipped": skipped}
    stats["criterion"] = criterion(stats, bad_limits)
    return stats


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--outcomes")
    parser.add_argument("repos", nargs="+", metavar="REPO_DIR")
    args = parser.parse_args()
    outcomes, bad_outcomes = load_outcomes(args.outcomes)
    used: set = set()
    names: Dict[str, str] = {}
    per_repo: Dict[str, Tuple[List[Dict[str, Any]], int, Dict[str, float]]] = {}
    for repo_dir in dict.fromkeys(os.path.realpath(path) for path in args.repos):
        tickets_dir = os.path.join(repo_dir, ".doer", "tickets")
        if not os.path.isdir(tickets_dir):
            die("%s has no .doer/tickets" % repo_dir)
        name = os.path.basename(repo_dir)
        if name in names:
            die("two repos named %s: %s and %s" % (name, names[name], repo_dir))
        names[name] = repo_dir
        records: List[Dict[str, Any]] = []
        skipped = 0
        for ticket_id in sorted(os.listdir(tickets_dir)):
            record, bad = read_ticket(os.path.join(tickets_dir, ticket_id))
            skipped += bad
            if not record:
                continue
            for ac_id, verdict in record.get("verdicts", {}).items():
                entry = outcomes.get((ticket_id, ac_id))
                if entry and entry.get("repo") in (None, name) and verdict in ("PASS", "FAIL") and (ticket_id, ac_id) not in used:
                    used.add((ticket_id, ac_id))
                    record["checked"] = record.get("checked", 0) + 1
                    record["false_pass"] = record.get("false_pass", 0) + (verdict == "PASS" and entry["correct"] == "FAIL")
                    record["false_fail"] = record.get("false_fail", 0) + (verdict == "FAIL" and entry["correct"] == "PASS")
                    record["true_fail"] = record.get("true_fail", 0) + (verdict == "FAIL" and entry["correct"] == "FAIL")
            records.append(record)
        per_repo[name] = (records, skipped, thresholds(repo_dir))
    every = [record for records, _, _ in per_repo.values() for record in records]
    report = {"repos": {name: summarize(records, skipped, limits) for name, (records, skipped, limits) in per_repo.items()},
              "total": summarize(every, sum(skipped for _, skipped, _ in per_repo.values()), dict(DEFAULTS)),
              "unmatched_outcomes": len(outcomes) - len(used), "bad_outcomes": bad_outcomes}
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
