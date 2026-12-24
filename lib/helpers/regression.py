#!/usr/bin/env python3
# bash-edit-guard: tool (it writes its own run workspaces and results)
"""Regression set of past tickets (docs/regression.md).

  freeze NAME CLONE COMMIT... | run (--case ID | --all) --agent-cmd CMD | report RUN_A RUN_B"""
import argparse, hashlib, io, json, os, re, shutil, signal, subprocess, sys, tarfile, tempfile, time
from pathlib import Path

sys.dont_write_bytecode = True  # a first run must not leave a __pycache__ behind
sys.path.insert(0, str(Path(__file__).resolve().parent))
import engine as eng  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
ALLOWED_REPOS = ("doer", "plan-mode-crosscheck", "claude-multi-instance", "Claude-Status-Line", "icarloscornejo.com")
# repo -> (suites run when present at the accepted commit, tools they need)
SUITES = {"doer": (("tests/helpers.sh", "tests/hooks.sh"), "bash git jq python3"),
          "Claude-Status-Line": (("tests/run.sh",), "bash jq")}
TEST_DIRS = ("tests", "test", "test-helpers")
OVERLAY_FILES = ("CHANGELOG.md", "lib/state.md")  # wording checks must not decide a score
PLUGIN_DIRS = (".claude-plugin", "skills", "lib", "hooks")
# Built from pieces so this file never holds a literal squash-gate marker.
MARKER = re.compile("REPLAY ST" + "ART|REPLAY E" + "ND|REPLAY-OR" + "IG:|PROTOLOG_RESP" + "ONSE - |PROTOLOG" + " - ")
KEY = re.compile(r"\b[A-Z][A-Z0-9_]+-[0-9]+\b")
KEY_OK = re.compile(r"^(UTF-(8|16|32)|OOS-\d+|DOER-\d+)$")
PROMPT = ("/wk:doer {cid} --no-pr\n\n{title}\n\n{text}\n\nAcceptance criteria:\n{criteria}\n\n"
          "Nobody will answer questions, so do not ask. Intake uses this text, fetches nothing, uses the current "
          "branch, no prior work. Approve the criteria and the plan as written. The test command is {command}; "
          "there is no lint or typecheck command. Stop as soon as Stage 3 completes, open no lesson issue, publish nothing.\n")


class Refusal(Exception):
    """A refused request: printed as one line, exit 1."""


def git(repo, *args, ok=(0,)):
    # The only place git is started; the suite checks the subcommands used against an allowlist.
    env = dict(os.environ, GIT_AUTHOR_NAME="regression", GIT_AUTHOR_EMAIL="regression@example.invalid",
               GIT_COMMITTER_NAME="regression", GIT_COMMITTER_EMAIL="regression@example.invalid",
               GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_COUNT="1",
               GIT_CONFIG_KEY_0="core.hooksPath", GIT_CONFIG_VALUE_0="/dev/null")
    done = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, env=env)
    if done.returncode not in ok:
        raise Refusal(f"git {args[0]} failed: {done.stderr.decode(errors='replace').strip()}")
    return done.stdout


def home_dir():
    config = Path(eng.config_dir(eng.current()))
    return Path(os.environ.get("DOER_REGRESSION_HOME") or config / "wk" / "regression")


def read_json(path, default=None):
    try:
        return json.loads(Path(path).read_text())
    except OSError:
        return default
    except ValueError as err:
        raise Refusal(f"invalid JSON in {path}: {err}")


def save_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    partial = path.with_suffix(".partial")
    partial.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")
    os.replace(partial, path)  # atomic: a reader never sees half a file


def check_tools(name):
    if name not in ALLOWED_REPOS:
        raise Refusal(f"repo {name} is not on the allowlist")
    if name not in SUITES:
        raise Refusal(f"no test command for repo {name}")
    for tool in SUITES[name][1].split():
        if not shutil.which(tool):
            raise Refusal(f"missing tool: {tool}")


def exists_at(clone, commit, path):
    return bool(git(clone, "ls-tree", "--name-only", commit, path).strip())


def export(clone, commit, dest):
    dest.mkdir(parents=True, exist_ok=True)
    with tarfile.open(fileobj=io.BytesIO(git(clone, "archive", "--format=tar", commit))) as tar:
        tar.extractall(dest, **({"filter": "data"} if hasattr(tarfile, "data_filter") else {}))


def make_repo(dest):
    # One commit on main (Doer's base); the agent works on a branch so main never moves.
    git(dest, "init", "-q", "-b", "main")
    git(dest, "add", "-A")
    git(dest, "commit", "-q", "-m", "base")
    git(dest, "checkout", "-q", "-b", "work")


def clean_env(agent, extra=None, home=None):
    keep = ["PATH", "LANG", "TERM", "HOME"] + ([eng.current()["config_env"]] if agent else [])
    env = {key: os.environ[key] for key in keep if key in os.environ}
    env.update(WK_GH_BIN="/nonexistent/gh-disabled", GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1")
    env.update({"HOME": home} if home else {}, **(extra or {}))
    return env


def run_group(command, cwd, env, timeout, log):
    """Run in its own session; the whole group is killed on timeout and after any exit."""
    with open(log, "wb") as out:
        proc = subprocess.Popen(command, shell=True, cwd=cwd, env=env, stdout=out,
                                stderr=subprocess.STDOUT, start_new_session=True)
        try:
            code = proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            code = None
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        if code is None:
            proc.wait()
    return code


def test_command(name, clone, accepted):
    present = [suite for suite in SUITES[name][0] if exists_at(clone, accepted, suite)]
    if not present:
        raise Refusal("no test suite at the accepted commit")
    return " && ".join("bash " + suite for suite in present)


def score(files, name, clone, accepted, timeout):
    """pass (exit 0), fail (exit 1) or error (anything else) of the accepted tests on these files."""
    command = test_command(name, clone, accepted)
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        work, theirs = tmp / "work", tmp / "accepted"
        shutil.copytree(files, work, symlinks=True, ignore=shutil.ignore_patterns(".git", ".doer"))
        export(clone, accepted, theirs)
        for item in TEST_DIRS + OVERLAY_FILES:
            target, source = work / item, theirs / item
            target.unlink(missing_ok=True) if target.is_symlink() or not target.is_dir() else shutil.rmtree(target)
            if source.is_dir():
                shutil.copytree(source, target, symlinks=True)
            elif source.exists():
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, target)
        make_repo(work)
        (tmp / "home").mkdir()
        code = run_group(command, work, clean_env(False, home=str(tmp / "home")), timeout, tmp / "suite.log")
        tail = (tmp / "suite.log").read_text(errors="replace")
    status = "pass" if code == 0 else "fail" if code == 1 else "error"
    return status, "" if code in (0, 1) else "timeout" if code is None else f"exit {code}", tail


def check_text(home, *texts):
    blob = "\n".join(texts)
    if MARKER.search(blob):
        raise Refusal("text holds a squash-gate marker")
    for key in KEY.findall(blob):
        if not KEY_OK.match(key):
            raise Refusal(f"text holds a ticket key ({key})")
    deny = home / "deny.txt"  # private words, kept outside the repo
    for word in deny.read_text().split() if deny.exists() else []:
        if word.lower() in blob.lower():
            raise Refusal("text holds a deny.txt word")


def ticket_text(clone, accepted, ticket_file):
    if ticket_file:
        data = read_json(ticket_file, {})
        return data["title"], data["description"], list(data.get("criteria", []))
    subject = git(clone, "show", "-s", "--format=%s", accepted).decode().strip()
    body = git(clone, "show", "-s", "--format=%b", accepted).decode().strip()
    diff = git(clone, "show", "--format=", "-U0", accepted, "--", "CHANGELOG.md").decode()
    leads = [m.group(1).strip() for line in diff.splitlines() if line.startswith("+")
             for m in [re.search(r"\*\*(.+?)\*\*", line)] if m]
    return subject, body or subject, leads or [subject]


def case_id(cases, name, accepted):
    for path in cases.glob("*/case.json"):
        found = read_json(path)
        if found["repo"] == name and found["accepted_commit"] == accepted:
            return found["id"]
    used = [int(path.parent.name.rsplit("-", 1)[1]) for path in cases.glob(f"{name.lower()}-*/case.json")]
    return f"{name.lower()}-{max(used, default=0) + 1:03d}"


def freeze(args):
    check_tools(args.name)
    clone, home, cases = Path(args.clone).resolve(), home_dir(), Path(args.cases_dir)
    if len(args.commits) > 1 and (args.ticket_file or args.base):
        raise Refusal("--ticket-file and --base take a single commit")
    repos = read_json(home / "repos.json", {})
    repos[args.name] = str(clone)  # saved first: a refusal on a later commit keeps earlier cases runnable
    save_json(home / "repos.json", repos)
    for commit in args.commits:
        accepted = git(clone, "rev-parse", "--verify", commit + "^{commit}").decode().strip()
        base = git(clone, "rev-parse", "--verify", (args.base or accepted + "^") + "^{commit}").decode().strip()
        try:
            git(clone, "merge-base", "--is-ancestor", base, accepted)
        except Refusal:
            raise Refusal("the base is not an ancestor of the accepted commit")
        changed = [p for p in git(clone, "diff-tree", "--name-only", "-r", base, accepted).decode().split("\n") if p]
        tests = [p for p in changed if p.split("/")[0] in TEST_DIRS and exists_at(clone, accepted, p)]
        other = [p for p in changed if p.split("/")[0] not in TEST_DIRS]
        if not tests or not other:
            raise Refusal(f"{accepted[:7]}: no test path or no non-test change")
        title, text, criteria = ticket_text(clone, accepted, args.ticket_file)
        check_text(home, title, text, *criteria)
        with tempfile.TemporaryDirectory() as tmp:
            export(clone, base, Path(tmp) / "base")
            export(clone, accepted, Path(tmp) / "accepted")
            before, cause, tail = score(Path(tmp) / "base", args.name, clone, accepted, args.score_timeout)
            after = score(Path(tmp) / "accepted", args.name, clone, accepted, args.score_timeout)[0]
        for line in [l for l in tail.splitlines() if "FAIL" in l][:10]:
            print("base FAIL line:", line, file=sys.stderr)
        if before == "error":
            raise Refusal(f"base run is an error ({cause})")
        if before == "pass":
            raise Refusal("vacuous case: the accepted test passes on the base")
        if after != "pass":
            raise Refusal(f"the accepted test does not pass on the accepted commit ({after})")
        for path in [p for p in other if (ROOT / p).is_file() and exists_at(clone, accepted, p)]:
            if (ROOT / path).read_bytes() == git(clone, "show", f"{accepted}:{path}"):
                print(f"plugin-identical: {path}", file=sys.stderr)
        cid = case_id(cases, args.name, accepted)
        save_json(cases / cid / "case.json", {
            "id": cid, "repo": args.name, "base_commit": base, "accepted_commit": accepted,
            "title": title, "ticket_text": text, "criteria": criteria, "test_paths": tests})
        print(f"froze {cid}")


def tree_hash(paths):
    files = sorted(f for base in paths for f in base.rglob("*") if f.is_file() and "__pycache__" not in f.parts)
    return hashlib.sha256(b"".join(str(f.relative_to(ROOT)).encode() + f.read_bytes() for f in files)).hexdigest()


def agent_json(log):
    for line in reversed(log.read_text(errors="replace").strip().splitlines()):
        try:
            if isinstance(data := json.loads(line), dict):
                return data
        except ValueError:
            pass
    return {}


def stage3_problem(work, cid, stamped):
    data = read_json(work / ".doer" / "tickets" / cid / "metadata.json", {}) or {}
    if data.get("stages", {}).get("3", {}).get("status") != "complete":
        return "stage 3 not reached"
    return "" if data.get("skill_version") == stamped else "plugin copy not loaded"


def copied_files(work, plugin):
    found = []
    for src in plugin.rglob("*"):
        rel = src.relative_to(plugin)
        if not src.is_file() or rel.parts[0] == "lessons" or not (work / rel).is_file() \
                or (work / rel).read_bytes() != src.read_bytes():
            continue
        try:
            unchanged = git(work, "show", f"main:{rel.as_posix()}") == src.read_bytes()
        except Refusal:
            unchanged = False  # not in the base tree: the agent added it
        if not unchanged:
            found.append(rel.as_posix())
    return found


def run_case(case, clone, rundir, args, plugin_hash):
    cid = case["id"]
    work, plugin = rundir / "work" / cid, rundir / "plugin" / cid
    export(clone, case["base_commit"], work)
    make_repo(work)
    for name in PLUGIN_DIRS:
        shutil.copytree(ROOT / name, plugin / name, ignore=shutil.ignore_patterns("__pycache__"))
    (plugin / "lessons").mkdir()
    skill = plugin / "skills" / "doer" / "SKILL.md"
    stamped = re.search(r"^version: (.+)$", skill.read_text(), re.M).group(1) + "+" + plugin_hash[:8]
    skill.write_text(re.sub(r"^version: .+$", f"version: {stamped}", skill.read_text(), count=1, flags=re.M))
    command = test_command(case["repo"], clone, case["accepted_commit"])
    prompt, prefs, log = rundir / "prompts" / f"{cid}.md", rundir / "preferences.json", rundir / "logs" / f"{cid}.out"
    for path in (prompt, log):
        path.parent.mkdir(parents=True, exist_ok=True)
    prompt.write_text(PROMPT.format(cid=cid, title=case["title"], text=case["ticket_text"], command=command,
                                    criteria="\n".join("- " + c for c in case["criteria"])))
    prefs.write_text('{"locale": "en"}\n')
    env = clean_env(True, {"DOER_PROMPT_FILE": str(prompt), "DOER_PLUGIN_DIR": str(plugin),
                           "WK_LESSONS_DIR": str(plugin / "lessons"), "WK_PREFERENCES_FILE": str(prefs)})
    started = time.time()
    code = run_group(args.agent_cmd, work, env, args.timeout, log)
    data = agent_json(log)
    cost = data.get("total_cost_usd")
    result = {"agent_rc": code, "cause": "", "seconds": round(time.time() - started, 1),
              "cost_usd": cost if isinstance(cost, (int, float)) and not isinstance(cost, bool) else None}
    problem = ("agent timeout" if code is None else f"agent exit {code}" if code else
               "agent reported an error" if data.get("is_error") else stage3_problem(work, cid, stamped))
    copies = [] if problem else copied_files(work, plugin)
    if problem:
        result.update(status="error", cause=problem)
    elif copies:
        result.update(status="copied", cause="identical to plugin files: " + ", ".join(copies))
    else:
        result["status"], result["cause"], _ = score(work, case["repo"], clone, case["accepted_commit"], args.score_timeout)
    shutil.rmtree(work, ignore_errors=True)
    return result, data.get("model") or next(iter(data.get("modelUsage") or {}), None)


def run(args):
    if not args.case and not args.all:
        raise Refusal("use --case ID or --all")
    cases = {c["id"]: c for c in (read_json(p) for p in sorted(Path(args.cases_dir).glob("*/case.json")))}
    ids = [args.case] if args.case else list(cases)
    if not ids or any(cid not in cases for cid in ids):
        raise Refusal("case not found")
    for name in {cases[cid]["repo"] for cid in ids}:
        check_tools(name)
    home = home_dir()
    repos = read_json(home / "repos.json", {})
    rundir = home / "runs" / (args.run_id or time.strftime("%Y%m%d-%H%M%S"))
    shutil.rmtree(rundir, ignore_errors=True)
    plugin_hash = tree_hash([ROOT / d for d in PLUGIN_DIRS])
    corpus = "".join(Path(args.cases_dir, cid, "case.json").read_text() for cid in sorted(cases))
    results = {"run_id": rundir.name, "agent_cmd": args.agent_cmd, "plugin_hash": plugin_hash,
               "corpus_hash": hashlib.sha256(corpus.encode()).hexdigest(),
               "scorer_hash": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
               "doer_version": read_json(ROOT / ".claude-plugin" / "plugin.json")["version"],
               "model": None, "planned": ids, "complete": False, "cases": {}}
    for cid in ids:
        clone = repos.get(cases[cid]["repo"])
        if not clone or not Path(clone).is_dir():
            results["cases"][cid] = {"status": "error", "cause": "clone path unknown", "seconds": 0, "cost_usd": None}
        else:
            results["cases"][cid], model = run_case(cases[cid], Path(clone), rundir, args, plugin_hash)
            results["model"] = model or results["model"]  # keep the model seen earlier when a case has none
        results["complete"] = len(results["cases"]) == len(ids)
        save_json(rundir / "results.json", results)
        print(f"{cid}: {results['cases'][cid]['status']}")


def load_run(ref):
    path = Path(ref) if Path(ref).is_file() else home_dir() / "runs" / ref / "results.json"
    if not path.is_file():
        raise Refusal(f"run not found: {ref}")
    try:
        return json.loads(path.read_text())
    except ValueError:
        raise Refusal(f"invalid results file: {path}")


def report(args):
    runs = [load_run(args.run_a), load_run(args.run_b)]
    for tag, data in zip("AB", runs):
        print(f"{tag}: {data.get('run_id')} cmd={data.get('agent_cmd')} plugin={str(data.get('plugin_hash'))[:12]} "
              f"model={data.get('model')} {'complete' if data.get('complete') else 'INCOMPLETE'}")
    for field, label in (("corpus_hash", "DIFFERENT CORPUS"), ("scorer_hash", "DIFFERENT SCORER")):
        if runs[0].get(field) != runs[1].get(field):
            print(label)
    cell = lambda e: "-" if not e else f"{e['seconds']:g}s ${'?' if e['cost_usd'] is None else format(e['cost_usd'], '.2f')}"
    for cid in sorted(set(runs[0]["cases"]) | set(runs[1]["cases"])):
        one, two = (data["cases"].get(cid) for data in runs)
        status = [e["status"] if e else "-" for e in (one, two)]
        verdict = ("REGRESSED" if status == ["pass", "fail"] else "FIXED" if status == ["fail", "pass"] else
                   "UNSCORED" if status[0] == "pass" and status[1] in ("error", "copied") else "")
        print(f"{cid:<24} {status[0]:<8} {status[1]:<8} {verdict:<10} {cell(one)} | {cell(two)}")
    for tag, data in zip("AB", runs):
        entries = list(data["cases"].values())
        passed, costs = sum(e["status"] == "pass" for e in entries), [e["cost_usd"] for e in entries]
        print(f"{tag}: pass {passed}/{len(entries)} ran, {passed}/{len(data.get('planned', []))} planned, "
              f"errors+copied {sum(e['status'] in ('error', 'copied') for e in entries)}, "
              f"cost ${sum(c for c in costs if c is not None):.2f}{'?' if None in costs else ''}, "
              f"time {sum(e['seconds'] for e in entries):g}s")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)
    fz, rn, rp = (sub.add_parser(name) for name in ("freeze", "run", "report"))
    fz.set_defaults(func=freeze), rn.set_defaults(func=run), rp.set_defaults(func=report)
    for parser_, names in ((fz, ("name", "clone")), (rp, ("run_a", "run_b"))):
        for name in names:
            parser_.add_argument(name)
    fz.add_argument("commits", nargs="+")
    for option in ("--base", "--ticket-file"):
        fz.add_argument(option)
    for option in ("--case", "--run-id"):
        rn.add_argument(option)
    rn.add_argument("--all", action="store_true")
    rn.add_argument("--agent-cmd", required=True)
    rn.add_argument("--timeout", type=int, default=1800)
    for each in (fz, rn):
        each.add_argument("--cases-dir", default=str(ROOT / "regression" / "cases"))
        each.add_argument("--score-timeout", type=int, default=900)
    args = parser.parse_args()
    try:
        args.func(args)
    except Refusal as refusal:
        print(f"regression: {refusal}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
