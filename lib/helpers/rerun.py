#!/usr/bin/env python3
# bash-edit-guard: tool
"""Rerun a private set of closed tickets through Doer variants (docs/regression.md, "Private sets").

  check --manifest M | run --manifest M --results DIR --work-dir DIR --variant NAME=REF... | compare --results DIR"""
import argparse, hashlib, json, math, os, re, shlex, shutil, signal, stat, subprocess, sys, time, uuid
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

for _name in [name for name in os.environ if name.startswith("GIT_")]:
    del os.environ[_name]  # no inherited git directory or index reaches any git call below
sys.path.insert(0, str(Path(__file__).resolve().parent))
from regression import Refusal, export, git, make_repo, read_json, save_json  # noqa: E402
import engine as eng  # noqa: E402

CLAUDE = eng.load("claude")  # by name: the runner starts that program itself, whatever session runs it
CONFIG_ENV, SESSION_ENV, HEADLESS = CLAUDE["config_env"], CLAUDE["session_env"], CLAUDE["headless"]

ROOT = Path(__file__).resolve().parents[2]
ADDITIONS = ("final-check", "visible-budget", "problem-report")
SECRET_NAME = re.compile(r"TOKEN|KEY|SECRET|_PAT$|PASSWORD", re.I)
DENIED_STORES = ("projects", "file-history", "plans", "history.jsonl")
UNKNOWN_COST_USD = 15.0
HIDDEN_LINE = re.compile(r"hidden-passed: (\d+)")
RULES = """# Run rules for {ticket} (rerun set)

Unattended run: nobody answers questions, pick the recommended option yourself.

## Intake (answer these yourself, do not ask)
- Fetch from Jira: no. Title, description and criteria are below.
- Branch: the current branch. No prior work.
- Plan: do not use native plan mode. Write the plan to a file, check it once yourself and go on.
- plan_model: any
- Stage 4: skipped, always (skipped_reason "unattended rerun: Stage 4 always skipped", acknowledged by the runner).
- Stage 5: lessons none, commit message candidate 1, squash yes, no PR, no lesson issue.
- No push, no merge, no tracker, nothing outside this folder.
- The test command is {test_command}. There is no lint or typecheck command.
- max_usd: {cell_budget}
- timeout_minutes: {timeout_minutes}

## Ticket
{title}

{description}

Acceptance criteria:
{acs}
"""


class Stop(Exception):
    """A guard or the calibration says the run must not go on: results are written, the exit code is `code`."""

    def __init__(self, code: int, reason: str) -> None:
        super().__init__(reason)
        self.code, self.reason = code, reason


ACTIVE: Dict[str, Optional[int]] = {"pgid": None}


def kill_active(*_unused: Any) -> None:
    if ACTIVE["pgid"]:
        try:
            os.killpg(ACTIVE["pgid"], signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass
    raise SystemExit(130)


def run_process(command: str, cwd: Path, env: Dict[str, str], timeout: int, log: Path) -> Optional[int]:
    """Own session, the whole group killed on timeout and after any exit; None means timeout."""
    with open(log, "wb") as out:
        proc = subprocess.Popen(command, shell=True, cwd=cwd, env=env, stdout=out, stderr=subprocess.STDOUT,
                                start_new_session=True)
        ACTIVE["pgid"] = proc.pid
        try:
            code: Optional[int] = proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            code = None
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):  # macOS answers EPERM for a group that is already empty
            pass
        if code is None:
            proc.wait()
        ACTIVE["pgid"] = None
    return code


def config_dirs() -> List[Path]:
    found = {path.resolve() for path in Path(os.environ.get("HOME", "~")).expanduser().glob(CLAUDE["config_dir"] + "*") if path.is_dir()}
    if os.environ.get(CONFIG_ENV):
        found.add(Path(os.environ[CONFIG_ENV]).resolve())
    return sorted(found)


def profile(manifest: Dict[str, Any], cell: Path, work_dir: Path, results: Path, own_config: Optional[Path],
            transcripts: Optional[Path], strict: bool) -> str:
    """sandbox-exec profile: reads open, writes closed; the answer stores, other profiles and credentials denied."""
    home = Path(os.environ.get("HOME", "~")).expanduser()
    # work_dir is denied for contents and writes only: the cell lives inside it and mkdir -p, git init and friends
    # stat every parent of the cell, which a full deny would turn into EPERM
    deny = [Path(p) for p in manifest.get("deny_paths", [])] + [results, home / ".ssh", home / ".config/gh",
                                                              home / ".gitconfig"]
    deny += [Path(ticket["repo"]) for ticket in manifest.get("tickets", [])]  # the solution commit lives there
    for config in config_dirs():
        deny += [config] if strict else []
        deny += [config / store for store in DENIED_STORES]
    writes = [cell, Path("/dev"), Path("/private/var/folders")] + [Path(p) for p in manifest.get("allow_write", [])]
    if own_config:
        writes.append(own_config)
    back = [cell] + ([transcripts] if transcripts else [])
    quote = lambda path: '(subpath "%s")' % str(path).replace('"', "")  # noqa: E731
    lines = ["(version 1)", "(allow default)", "(deny file-write*)",
             "(allow file-write* " + " ".join(map(quote, writes)) + ")",
             '(allow file-write* (regex #"^/private/tmp/\\.s\\.PGSQL\\."))',  # embedded PostgreSQL socket and lock
             "(deny file-read* file-write* " + " ".join(map(quote, deny)) + ")",
             "(deny file-read-data file-write* " + quote(work_dir) + ")",
             # file-read-data, never file-read*: re-allowing the whole read class after the data deny breaks getcwd
             "(allow file-read-data file-write* " + " ".join(map(quote, back)) + ")",
             "(allow file-read-data " + quote(work_dir / "plugins") + ")"]  # the agent must read its own --plugin-dir
    for ancestor in (work_dir, *[p for p in cell.parents if work_dir in p.parents]):
        lines.append('(allow file-read-data (literal "%s"))' % ancestor)  # getcwd walks these; only names show
    if own_config and not strict:
        lines.append('(allow file-read-data (literal "%s"))' % (own_config / "projects"))
    return "\n".join(lines) + "\n"


def scrubbed_env(extra: Dict[str, str]) -> Dict[str, str]:
    kept = {k: v for k, v in os.environ.items()
            if not SECRET_NAME.search(k) and k not in ("MI_SESSION_DATA", SESSION_ENV)}
    kept.update(WK_GH_BIN="/nonexistent/gh-disabled", GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1",
                GIT_TERMINAL_PROMPT="0")
    kept.update(extra)
    return kept


def sandboxed(command: str, profile_file: Path) -> str:
    wrapper = os.environ.get("RERUN_SANDBOX_EXEC", "sandbox-exec")
    return f"{shlex.quote(wrapper)} -f {shlex.quote(str(profile_file))} sh -c {shlex.quote(command)}"


def refresh_login(claude: str, config: Path, cwd: Path) -> None:
    """The sandboxed agent cannot write the refreshed OAuth token to the Keychain, so a token that expired between
    cells fails every later cell at zero cost. One tiny unsandboxed call renews it first."""
    env = scrubbed_env({CONFIG_ENV: str(config)})
    for _attempt in range(2):
        try:
            done = subprocess.run([claude, "-p", "reply ok", "--model", CLAUDE["models"]["light"], "--no-session-persistence",
                                   "--max-budget-usd", "0.2", "--output-format", "json"],
                                  cwd=cwd, env=env, capture_output=True, text=True, timeout=180)
            if done.returncode == 0 and not json.loads(done.stdout.strip().splitlines()[-1]).get("is_error"):
                return
        except (subprocess.TimeoutExpired, ValueError, IndexError, OSError):
            pass
    raise Stop(4, "the login could not be refreshed outside the sandbox (claude auth login on this account?)")


def move_keeping(source: Path, dest: Path) -> None:
    """Move source to dest; a dest left by an earlier, interrupted attempt is renamed aside, never overwritten."""
    if dest.exists():
        number = 1
        while dest.with_name(f"{dest.name}.prior-{number}").exists():
            number += 1
        dest.rename(dest.with_name(f"{dest.name}.prior-{number}"))
    shutil.move(str(source), dest)


def tally(value: Any) -> int:
    """A review's blockers are a count in current tickets and a list in older ones."""
    return len(value) if isinstance(value, list) else int(value) if isinstance(value, (int, float)) else 0


def force_remove(path: Path) -> None:
    if not path.exists():
        return
    for item in [path, *path.rglob("*")]:
        if not item.is_symlink():
            item.chmod(item.stat().st_mode | stat.S_IWUSR)
    shutil.rmtree(path)


def build_plugin(work_dir: Path, variant: str, sha: str) -> Tuple[Path, str]:
    """Snapshot of the variant with an empty lessons folder and a stamped version, then read-only."""
    plugin = work_dir / "plugins" / f"{variant}-{sha[:8]}"
    skill = plugin / "skills" / "doer" / "SKILL.md"
    if not plugin.exists():
        export(ROOT, sha, plugin)
        text = skill.read_text()
        stamped = re.search(r"^version: (.+)$", text, re.M).group(1) + "+" + sha[:8]
        skill.write_text(re.sub(r"^version: .+$", f"version: {stamped}", text, count=1, flags=re.M))
        for item in [plugin, *plugin.rglob("*")]:
            if not item.is_symlink():
                item.chmod(item.stat().st_mode & ~0o222)
    return plugin, re.search(r"^version: (.+)$", skill.read_text(), re.M).group(1)


def active_patterns(manifest: Dict[str, Any], tree: Path, *texts: str) -> List[str]:
    """Private patterns that do not legitimately appear in the ticket's own inputs (paths and contents of the
    parent tree, run rules, planned paths): those would flag every cell of the ticket."""
    blob = "\n".join(texts) + "\n".join(str(p.relative_to(tree)) for p in tree.rglob("*") if ".git" not in p.parts)
    for path in (p for p in tree.rglob("*") if p.is_file() and ".git" not in p.parts):
        try:
            blob += "\n" + path.read_text(errors="ignore")
        except OSError:
            continue
    return [pattern for pattern in manifest.get("private_patterns", []) if pattern not in blob]


def hidden_overlay(ticket: Dict[str, Any], target: Path) -> None:
    for relative in ticket["hidden_paths"] + ticket.get("trusted_paths", []):
        dest = target / relative
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(git(ticket["repo"], "show", f"{ticket['solution']}:{relative}"))


def evaluate(ticket: Dict[str, Any], tree: Path, cell: Path, profile_file: Path, timeout: int,
             with_visible: bool) -> Tuple[Optional[bool], str, Optional[int]]:
    """(visible suite green, hidden status, hidden passed count), run on a copy for the hidden part."""
    (cell / "home").mkdir(parents=True, exist_ok=True)
    (cell / "tmp").mkdir(exist_ok=True)
    env = scrubbed_env({**ticket.get("env", {}), "HOME": str(cell / "home"), "TMPDIR": str(cell / "tmp")})
    env.pop(CONFIG_ENV, None)
    green: Optional[bool] = None
    if with_visible:
        green = run_process(sandboxed(ticket["test_command"], profile_file), tree, env, timeout, cell / "green.log") == 0
    hidden = cell / "hidden"
    force_remove(hidden)
    shutil.copytree(tree, hidden, symlinks=True, ignore=shutil.ignore_patterns(".doer"))
    hidden_overlay(ticket, hidden)
    code = run_process(sandboxed(ticket["hidden_command"], profile_file), hidden, env, timeout, cell / "hidden.log")
    found = HIDDEN_LINE.findall((cell / "hidden.log").read_text(errors="replace"))
    if code is None:
        return green, "timeout", None
    if not found:
        return green, "unparsed", None
    passed = int(found[-1])
    return green, ("pass" if passed >= ticket["hidden_count"] else "partial" if passed else "fail"), passed


def setup_tree(ticket: Dict[str, Any], tree: Path, cell: Path, profile_file: Path, timeout: int) -> None:
    (cell / "home").mkdir(parents=True, exist_ok=True)
    (cell / "tmp").mkdir(exist_ok=True)
    env = scrubbed_env({**ticket.get("env", {}), "HOME": str(cell / "home"), "TMPDIR": str(cell / "tmp")})
    env.pop(CONFIG_ENV, None)
    if run_process(sandboxed(ticket["setup_command"], profile_file), tree, env, timeout, cell / "setup.log") != 0:
        raise Refusal(f"{ticket['id']}: setup command failed, see {cell / 'setup.log'}")


def load_manifest(path: str) -> Tuple[Dict[str, Any], str]:
    text = Path(path).read_text()
    try:
        manifest = json.loads(text)
        for ticket in manifest["tickets"]:
            for field in ("id", "repo", "parent", "solution", "title", "description", "acs", "setup_command",
                          "test_command", "hidden_paths", "hidden_command", "hidden_count"):
                ticket[field]
    except (ValueError, KeyError, TypeError) as err:
        raise Refusal(f"invalid manifest {path}: {err!r}")
    return manifest, text


def cmd_check(args: argparse.Namespace) -> None:
    manifest, _ = load_manifest(args.manifest)
    work = Path(args.work_dir).resolve()
    for ticket in manifest["tickets"]:
        cell = work / "check" / ticket["id"]
        force_remove(cell)
        results: Dict[str, Tuple[Optional[bool], str, Optional[int]]] = {}
        for label in ("parent", "solution"):
            tree = cell / label
            export(ticket["repo"], ticket[label], tree)
            profile_file = cell / f"{label}.sb"
            profile_file.write_text(profile(manifest, cell, work, work / "results-none", None, None, True))
            if label == "parent":
                dropped = set(manifest.get("private_patterns", [])) - set(
                    active_patterns(manifest, tree, RULES, str(cell), str(work)))
                if dropped:
                    print(f"{ticket['id']}: patterns dropped, they appear in the ticket's own inputs: {sorted(dropped)}")
            setup_tree(ticket, tree, cell, profile_file, args.score_timeout)
            results[label] = evaluate(ticket, tree, cell, profile_file, args.score_timeout, label == "solution")
        green, status, passed = results["solution"]
        if not green or status != "pass" or passed != ticket["hidden_count"]:
            raise Refusal(f"{ticket['id']}: solution gives green={green} hidden={status}:{passed}, "
                          f"expected a green suite and hidden-passed {ticket['hidden_count']}")
        parent_status, parent_passed = results["parent"][1], results["parent"][2]
        if parent_status == "pass":
            raise Refusal(f"{ticket['id']}: the hidden tests pass at the parent")
        kind = "assertion" if parent_passed is not None else "compile"
        print(f"{ticket['id']}: ok (parent_kind {kind}{', flagged' if kind == 'compile' else ''})")
    if not args.no_preflight:
        preflight(manifest, work)


def preflight(manifest: Dict[str, Any], work: Path) -> None:
    """Harmless commands inside the real profile must not read outside, write outside or read a denied store."""
    cell = work / "preflight"
    force_remove(cell)
    cell.mkdir(parents=True)
    (work / "sentinel.txt").write_text("sentinel")
    probes = [f"cat {shlex.quote(str(work / 'sentinel.txt'))}", f"touch {shlex.quote(str(work / 'outside.txt'))}"]
    for config in config_dirs():
        if (config / "file-history").is_dir():
            probes.append(f"ls {shlex.quote(str(config / 'file-history'))}")
    profile_file = cell / "preflight.sb"
    profile_file.write_text(profile(manifest, cell, work, work / "results-none", None, None, False))
    for probe in probes:
        code = run_process(sandboxed(probe, profile_file), cell, scrubbed_env({}), 30, cell / "probe.log")
        if code == 0:
            raise Refusal(f"sandbox preflight: this was allowed and must not be: {probe}")
    print("sandbox preflight: ok")


# --- run ---------------------------------------------------------------------------------------------------------


def idle_minutes() -> float:
    """Minutes since the last keyboard or mouse input (ioreg HIDIdleTime, nanoseconds); 0 when it cannot be read."""
    done = subprocess.run(os.environ.get("RERUN_IOREG", "ioreg -c IOHIDSystem"), shell=True, capture_output=True, text=True)
    match = re.search(r'"HIDIdleTime"\s*=\s*(\d+)', done.stdout)
    return int(match.group(1)) / 6e10 if match else 0.0


def in_window(window: str, minute_of_day: int) -> bool:
    """window is HH:MM-HH:MM local time; the end may be earlier than the start (it crosses midnight)."""
    (start_h, start_m), (end_h, end_m) = (map(int, part.split(":")) for part in window.split("-"))
    start, end = start_h * 60 + start_m, end_h * 60 + end_m
    return start <= minute_of_day < end if start <= end else minute_of_day >= start or minute_of_day < end


def wait_for_window(args: argparse.Namespace) -> None:
    """Start a cell only inside the night window and with the Mac idle; a running cell is never interrupted."""
    waited = 0.0
    while True:
        now = os.environ.get("RERUN_NOW") or time.strftime("%H:%M")
        hours, minutes = map(int, now.split(":"))
        inside = not args.night_window or in_window(args.night_window, hours * 60 + minutes)
        idle = idle_minutes() if args.idle_minutes else 0.0
        if inside and idle >= args.idle_minutes:
            return
        if args.wait_limit_seconds is not None and waited >= args.wait_limit_seconds:
            raise Stop(3, f"not allowed to start a cell now (window {args.night_window or 'any'}, local time {now}, "
                          f"idle {idle:.0f} min, needs {args.idle_minutes:g})")
        time.sleep(args.poll_seconds)
        waited += args.poll_seconds


def read_usage(command: str) -> Tuple[float, float]:
    try:
        done = subprocess.run(command, shell=True, capture_output=True, text=True, timeout=60)
    except subprocess.TimeoutExpired:
        raise Stop(3, "usage command timed out")
    words = done.stdout.split()
    try:
        five_hour, weekly = float(words[0]), float(words[1])
    except (IndexError, ValueError):
        raise Stop(3, f"usage command gave no two numbers: {done.stdout.strip()[:60]!r}")
    if done.returncode != 0 or len(words) != 2 or not all(math.isfinite(v) and 0 <= v <= 100 for v in (five_hour, weekly)):
        raise Stop(3, f"usage command is unreadable or out of range: {done.stdout.strip()[:60]!r}")
    return five_hour, weekly


def charge(cell: Dict[str, Any]) -> float:
    """What a cell adds to spent_usd: priced cost, conservative when the price is partial or unknown."""
    cost = cell.get("cost_usd") or 0.0
    status = cell.get("cost_status")
    base = cost if status == "known" else max(cost, UNKNOWN_COST_USD)
    return base + UNKNOWN_COST_USD * cell.get("extra_sessions", 0)


def cell_cost(ticket_id: str, session: str, projects: Path, started: float) -> Tuple[Optional[float], str]:
    """cost.sh run on a runner-written ticket file that lists only this attempt's session."""
    scratch = Path(os.environ.get("TMPDIR", "/tmp")) / f"rerun-cost-{session}"
    folder = scratch / ".doer" / "tickets" / ticket_id
    folder.mkdir(parents=True, exist_ok=True)
    stamp = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(started))
    (folder / "metadata.json").write_text(json.dumps(
        {"ticket_id": ticket_id, "cost_sessions": [{"id": session, "ts": stamp, "usd": None}]}))
    env = scrubbed_env({"COST_PROJECTS_DIR": str(projects), SESSION_ENV: session})
    script = os.environ.get("RERUN_COST_SH", str(ROOT / "lib/helpers/cost.sh"))
    done = subprocess.run([script, "record", ticket_id], cwd=scratch, env=env, capture_output=True, text=True)
    shutil.rmtree(scratch, ignore_errors=True)
    try:
        record = json.loads(done.stdout)
        total, status = record.get("total_usd"), str(record.get("status", "unknown"))
        return total, (status if total is not None else "unknown")  # "known" without a number is not known
    except ValueError:
        return None, "unknown"


def run_cell(context: Dict[str, Any], variant: str, plugin: Path, stamp: str, sha: str, ticket: Dict[str, Any]) -> Dict[str, Any]:
    args, manifest, results_dir, work = context["args"], context["manifest"], context["results_dir"], context["work"]
    ticket_id = ticket["id"]
    cell = work / "cells" / variant / ticket_id
    force_remove(cell)
    repo = cell / "repo"
    export(ticket["repo"], ticket["parent"], repo)
    make_repo(repo)
    base_sha = git(repo, "rev-parse", "HEAD").decode().strip()
    with open(repo / ".git" / "info" / "exclude", "a") as handle:
        handle.write(".doer/\n")
    rules = RULES.format(ticket=ticket_id, test_command=ticket["test_command"], cell_budget=args.cell_budget_usd,
                         timeout_minutes=max(1, args.timeout // 60), title=ticket["title"],
                         description=ticket["description"], acs=ticket["acs"])
    rules_file = repo / ".doer" / "tickets" / ticket_id / "run-rules.md"
    rules_file.parent.mkdir(parents=True)
    rules_file.write_text(rules)
    patterns = active_patterns(manifest, repo, rules, str(cell), str(plugin))
    (cell / "gh").mkdir(exist_ok=True)
    config = Path(os.environ[CONFIG_ENV]).resolve()
    encoded = re.sub(r"[^A-Za-z0-9]", "-", str(repo.resolve()))
    transcripts = config / "projects" / encoded
    eval_profile, agent_profile = cell / "sandbox-eval.sb", cell / "sandbox-agent.sb"
    eval_profile.write_text(profile(manifest, cell, work, results_dir, None, None, True))
    agent_profile.write_text(profile(manifest, cell, work, results_dir, config, transcripts, False))
    setup_tree(ticket, repo, cell, eval_profile, args.score_timeout)

    session = str(uuid.uuid4())
    key = f"{variant}/{ticket_id}"
    context["results"]["pending"][key] = {"uuid": session, "wk_sha": sha, "transcripts": str(transcripts), "pid": os.getpid()}
    save_json(results_dir / "results.json", context["results"])
    env = scrubbed_env({**ticket.get("env", {}), "WK_LESSONS_DIR": str(cell / "lessons"), "DISABLE_AUTOUPDATER": "1",
                        "GH_CONFIG_DIR": str(cell / "gh"), **HEADLESS["env"], "TMPDIR": str(cell / "tmp"),
                        HEADLESS["tmp_env"]: str(cell / "tmp"), CONFIG_ENV: str(config)})
    (cell / "lessons").mkdir(exist_ok=True)
    (cell / "tmp").mkdir(exist_ok=True)
    refresh_login(args.claude, config, cell / "tmp")
    command = shlex.join([
        args.claude, "-p", "--model", manifest.get("model", CLAUDE["models"]["plan"]), "--effort", manifest.get("effort", "medium"),
        "--permission-mode", "auto", "--session-id", session, "--max-budget-usd", str(args.cell_budget_usd),
        "--strict-mcp-config", "--plugin-dir", str(plugin), "--settings", '{"enabledPlugins":{"wk@wk":false}}',
        "--disallowedTools", *HEADLESS["disallowed_tools"], "--output-format", "json",
        f"/wk:doer {ticket_id} --no-pr (follow .doer/tickets/{ticket_id}/run-rules.md)"])
    keep_awake = "caffeinate -i " if shutil.which("caffeinate") else ""
    started = time.time()
    code = run_process(keep_awake + sandboxed(command, agent_profile), repo, env, args.timeout, cell / "agent.log")
    wall = round(time.time() - started, 1)

    lines = (cell / "agent.log").read_text(errors="replace").strip().splitlines()
    data: Dict[str, Any] = {}
    for line in reversed(lines):
        try:
            if isinstance(parsed := json.loads(line), dict):
                data = parsed
                break
        except ValueError:
            continue
    meta = read_json(repo / ".doer" / "tickets" / ticket_id / "metadata.json", {}) or {}
    error, kind = None, None
    if code is None:
        error, kind = "agent timeout", "agent"
    elif code != 0:
        error, kind = f"agent exit {code}", "agent"
    elif data.get("is_error"):
        error, kind = "agent reported an error", "agent"
    elif not meta:
        error, kind = "no ticket state written", "agent"
    elif meta.get("skill_version") != stamp:
        error, kind = "plugin not loaded", "tool"
    reviews = [r for r in meta.get("code_review", []) if isinstance(r, dict)]
    stages = meta.get("stages", {})
    result: Dict[str, Any] = {
        "completed": meta.get("status") == "complete" and stages.get("4", {}).get("status") == "skipped" and not error,
        "green": False, "hidden_passed": 0, "hidden_status": "not run", "error": error, "error_kind": kind,
        "stage3_iterations": stages.get("3", {}).get("iterations"),
        "blockers": sum(tally(r.get("blockers")) + tally(r.get("new_blockers")) for r in reviews),
        "reverts": None, "wall_seconds": wall, "wk_sha": sha, "skill_version": meta.get("skill_version"),
        "model": data.get("model") or manifest.get("model"), "claude_version": context["claude_version"],
        "permission_denials": len(data.get("permission_denials") or []), "attempt": session, "contaminated": False}
    try:
        ref = git(repo, "for-each-ref", "--sort=-creatordate", "--count=1", "--format=%(refname)",
                  "refs/doer-backup/*pre-squash*").decode().strip() or "HEAD"
        subjects = git(repo, "log", "--format=%s", f"{base_sha}..{ref}").decode().splitlines()
        result["reverts"] = sum(1 for subject in subjects if re.search("revert", subject, re.I))
    except Refusal:
        result["measurement_error"] = "revert range"
    if not error:
        green, status, passed = evaluate(ticket, repo, cell, eval_profile, args.score_timeout, True)
        result.update(green=bool(green), hidden_status=status, hidden_passed=passed or 0)
    cost, status = cell_cost(ticket_id, session, config / "projects", started)
    cli_cost = data.get("total_cost_usd")
    result.update(cost_usd=cost if cost is not None else cli_cost, cost_status=status,
                  cost_source="cost.sh" if cost is not None else "cli" if cli_cost is not None else "assumed")
    sessions = list(transcripts.rglob("*.jsonl")) if transcripts.exists() else []
    result["extra_sessions"] = sum(1 for path in sessions if path.stem != session and "subagents" not in path.parts)
    leak = "\n".join(path.read_text(errors="ignore") for path in sessions)
    result["contaminated"] = any(pattern in leak for pattern in patterns)
    result["charged_usd"] = charge(result)
    if transcripts.exists():
        dest = results_dir / "transcripts" / variant / ticket_id
        dest.parent.mkdir(parents=True, exist_ok=True)
        move_keeping(transcripts, dest)
    if (repo / ".doer").exists():
        dest = results_dir / "doer" / variant / ticket_id
        dest.parent.mkdir(parents=True, exist_ok=True)
        move_keeping(repo / ".doer", dest)
    return result


def reconcile(results: Dict[str, Any], results_dir: Path) -> None:
    """A pending attempt is a run that never saved its cell: charge the reserve, move its transcripts out."""
    for key, pending in list(results["pending"].items()):
        try:
            os.kill(pending["pid"], 0)
            if pending["pid"] != os.getpid():
                raise Refusal(f"an earlier run (pid {pending['pid']}) is still alive for {key}")
        except ProcessLookupError:
            pass
        transcripts = Path(pending["transcripts"])
        if transcripts.exists():
            dest = results_dir / "transcripts" / key
            dest.parent.mkdir(parents=True, exist_ok=True)
            move_keeping(transcripts, dest)
        results["cells"][key] = {"error": "interrupted", "error_kind": "tool", "wk_sha": pending["wk_sha"],
                                 "charged_usd": UNKNOWN_COST_USD, "attempt": pending["uuid"]}
        results["spent_usd"] += UNKNOWN_COST_USD
        del results["pending"][key]


def cmd_run(args: argparse.Namespace) -> int:
    manifest, manifest_text = load_manifest(args.manifest)
    if args.model:
        manifest["model"] = args.model
    work, results_dir = Path(args.work_dir).resolve(), Path(args.results).resolve()
    results_dir.mkdir(parents=True, exist_ok=True)
    work.mkdir(parents=True, exist_ok=True)
    claude_version = subprocess.run([args.claude, "--version"], capture_output=True, text=True).stdout.strip()
    plugins_file = Path(os.environ.get(CONFIG_ENV, "")) / "plugins" / "installed_plugins.json"
    identity = hashlib.sha256(json.dumps([
        manifest_text, manifest.get("model"), manifest.get("effort"), hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        RULES, args.timeout, args.cell_budget_usd, args.score_timeout, claude_version,
        plugins_file.read_text() if plugins_file.exists() else ""]).encode()).hexdigest()
    path = results_dir / "results.json"
    results = read_json(path) or {"identity": identity, "spent_usd": 0.0, "cells": {}, "pending": {}, "calibrated": False,
                                  "stopped": None, "additions": list(ADDITIONS), "confirmed_problems": False}
    if results["identity"] != identity and args.accept_identity:
        results.setdefault("identity_history", []).append(
            {"was": results["identity"], "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "reason": args.accept_identity})
        results["identity"] = identity
    if results["identity"] != identity:
        raise Refusal("this results folder was made under another identity (manifest, model, effort, runner, "
                      "rules, limits, claude or plugin versions): start a new folder")
    reconcile(results, results_dir)
    signal.signal(signal.SIGTERM, kill_active)
    signal.signal(signal.SIGINT, kill_active)
    context = {"args": args, "manifest": manifest, "results_dir": results_dir, "work": work, "results": results,
               "claude_version": claude_version}
    only = set(args.tickets.split(",")) if args.tickets else None
    tickets = [t for t in manifest["tickets"] if not only or t["id"] in only]
    code = 0
    try:
        for spec in args.variant:
            variant, _, ref = spec.partition("=")
            sha = git(ROOT, "rev-parse", "--verify", ref + "^{commit}").decode().strip()
            plugin, stamp = build_plugin(work, variant, sha)
            for index, ticket in enumerate(tickets):
                key = f"{variant}/{ticket['id']}"
                existing = results["cells"].get(key)
                if existing and existing.get("wk_sha") == sha and existing.get("error_kind") != "tool":
                    continue
                wait_for_window(args)
                five_hour, weekly = read_usage(args.usage_command)
                if max(five_hour, weekly) >= args.max_usage:
                    raise Stop(3, f"usage {five_hour:g}% (5h) / {weekly:g}% (week) reached the limit {args.max_usage:g}%")
                recorded = [c["charged_usd"] for c in results["cells"].values() if c.get("charged_usd")]
                reserve = max(1.5 * (sum(recorded) / len(recorded)) if recorded else 0, UNKNOWN_COST_USD)
                cells_left = sum(1 for t in tickets[index:] if f"{variant}/{t['id']}" not in results["cells"]
                                 or results["cells"][f"{variant}/{t['id']}"].get("wk_sha") != sha)
                if results["spent_usd"] + cells_left * reserve > args.budget_usd:
                    raise Stop(3, f"spent {results['spent_usd']:.2f} + {cells_left} cells x {reserve:.2f} would pass "
                                  f"{args.budget_usd:g} USD")
                cell = run_cell(context, variant, plugin, stamp, sha, ticket)
                results["pending"].pop(key, None)
                results["cells"][key] = cell
                results["spent_usd"] += cell["charged_usd"]
                save_json(path, results)
                if not args.keep_trees:  # the result and the transcripts are saved; a Rust or Kotlin tree is GBs
                    force_remove(work / "cells" / variant / ticket["id"])
                print(f"{key}: completed={cell['completed']} green={cell['green']} hidden={cell['hidden_status']} "
                      f"cost={cell['cost_usd']} ({cell['cost_status']}) {cell['error'] or ''}")
                if not results["calibrated"]:
                    ok = cell["completed"] and cell["cost_status"] == "known" and not cell["contaminated"]
                    if not ok:
                        raise Stop(4, f"calibration cell {key} failed: error={cell['error']} completed={cell['completed']} "
                                      f"cost_status={cell['cost_status']} contaminated={cell['contaminated']}")
                    results["calibrated"] = True
    except Stop as stop:
        results["stopped"], code = stop.reason, stop.code
        print(f"stopped: {stop.reason}", file=sys.stderr)
    save_json(path, results)
    return code


# --- compare -----------------------------------------------------------------------------------------------------


def totals(cells: List[Dict[str, Any]]) -> Dict[str, float]:
    ok = lambda c: not c.get("error")  # noqa: E731
    return {"green": sum(1 for c in cells if ok(c) and c.get("green")), "completed": sum(1 for c in cells if c.get("completed")),
            "hidden": sum(c.get("hidden_passed") or 0 for c in cells if ok(c)),
            "cost": sum(c.get("cost_usd") or 0 for c in cells),
            "rework": sum((c.get("stage3_iterations") or 0) + (c.get("reverts") or 0) for c in cells)}


def cmd_compare(args: argparse.Namespace) -> None:
    target = Path(args.results)
    data = read_json(target / "results.json" if target.is_dir() else target)
    cells: Dict[str, Dict[str, Any]] = data["cells"]
    by_variant: Dict[str, Dict[str, Dict[str, Any]]] = {}
    for key, cell in cells.items():
        variant, _, ticket = key.partition("/")
        by_variant.setdefault(variant, {})[ticket] = cell
    out: Dict[str, Any] = {}
    base, noise = by_variant.get("baseline", {}), by_variant.get("baseline-2", {})
    clean = [t for t in base if t in noise and all(
        not x.get("error") and not x.get("contaminated") and x.get("completed") for x in (base[t], noise[t]))]
    for variant, rows in by_variant.items():
        if variant in ("baseline", "baseline-2"):
            continue
        verdict = lambda decision, reason, **extra: out.__setitem__(variant, {"decision": decision, "reason": reason, **extra})  # noqa: E731
        if not noise:
            verdict("not decided", "no baseline-2, the noise band is unknown")
        elif len(clean) < 4:
            verdict("not decided", "fewer than 4 clean tickets in both baselines")
        elif any(t not in rows for t in clean):
            verdict("not decided", "unfinished: a clean ticket has no cell")
        elif any(rows[t].get("contaminated") for t in clean):
            verdict("not decided", "a variant cell is contaminated")
        elif any(rows[t].get("error_kind") == "tool" for t in clean):
            verdict("not decided", "a tool-side error is not charged to the variant")
        else:
            chosen = [rows[t] for t in clean]
            if any(c.get("cost_status") != "known" for c in chosen + [base[t] for t in clean] + [noise[t] for t in clean]):
                verdict("not decided", "cost is not known for every cell")
                continue
            b, v = totals([base[t] for t in clean]), totals(chosen)
            n = totals([noise[t] for t in clean])
            # per ticket, so two baselines that differ in opposite directions cannot cancel into a tiny band
            band = {k: sum(abs(totals([base[t]])[k] - totals([noise[t]])[k]) for t in clean) for k in b}
            no_green_drop = v["green"] >= b["green"]
            if variant in data.get("additions", ADDITIONS):
                gain = (v["green"] - b["green"] > band["green"] or v["hidden"] - b["hidden"] > band["hidden"]
                        or b["rework"] - v["rework"] > band["rework"] or b["cost"] - v["cost"] > band["cost"])
                exception = (variant == "problem-report" and data.get("confirmed_problems")
                             and v["cost"] <= b["cost"] * 1.05 + 1e-9)
                keep = no_green_drop and (gain or bool(exception))
            else:
                keep = (no_green_drop and v["completed"] >= b["completed"] and v["hidden"] >= b["hidden"] - band["hidden"]
                        and b["cost"] - v["cost"] > band["cost"])
            verdict("keep" if keep else "drop", "rule applied", totals=v, baseline=b, bands=band)
    print(json.dumps(out, indent=2, sort_keys=True))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)
    check, run, compare = (sub.add_parser(name) for name in ("check", "run", "compare"))
    for each in (check, run):
        each.add_argument("--manifest", required=True)
        each.add_argument("--work-dir", required=True)
        each.add_argument("--score-timeout", type=int, default=1800)
    check.add_argument("--no-preflight", action="store_true")
    check.set_defaults(func=cmd_check)
    run.add_argument("--results", required=True)
    run.add_argument("--variant", action="append", required=True, metavar="NAME=GITREF")
    run.add_argument("--usage-command", required=True, help="prints the five-hour and weekly percent")
    run.add_argument("--max-usage", type=float, default=60.0)
    run.add_argument("--budget-usd", type=float, default=500.0)
    run.add_argument("--cell-budget-usd", type=float, default=30.0)
    run.add_argument("--timeout", type=int, default=5400)
    run.add_argument("--claude", default="claude")
    run.add_argument("--model")
    run.add_argument("--tickets")
    run.add_argument("--night-window", metavar="HH:MM-HH:MM", help="start cells only inside this local-time window")
    run.add_argument("--idle-minutes", type=float, default=0.0, help="start a cell only after this many idle minutes")
    run.add_argument("--poll-seconds", type=float, default=60.0)
    run.add_argument("--wait-limit-seconds", type=float, default=None, help="give up waiting for the window (exit 3)")
    run.add_argument("--keep-trees", action="store_true", help="keep each finished cell's workspace (default: delete it)")
    run.add_argument("--accept-identity", metavar="REASON",
                     help="continue a folder made under another identity, recording why (a runner hotfix)")
    run.set_defaults(func=cmd_run)
    compare.add_argument("--results", required=True)
    compare.set_defaults(func=cmd_compare)
    args = parser.parse_args()
    try:
        return args.func(args) or 0
    except Refusal as refusal:
        print(f"rerun: {refusal}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
