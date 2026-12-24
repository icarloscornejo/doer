#!/usr/bin/env python3
"""The engine in use: detection, the values the helpers need and the conformance check.

engine.py name              the engine in use
engine.py env               shell assignments for the bash helpers
engine.py guide             what a stage needs to know about the engine
engine.py check <engine>    meets / meets with the fallback / missing, per capability

Exit 0 is fine, 1 is something missing (guide, check), 2 is an unknown engine or a bad file.
Contract: lib/engine-contract.md.
"""
import json
import os
import re
import shlex
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ENGINES = ROOT / "lib" / "engines"
CONTRACT = ROOT / "lib" / "engine-contract.md"
DEFAULT = "claude"
READABLE_TRANSCRIPTS = ("claude-jsonl",)


class EngineError(Exception):
    pass


def names():
    return sorted(path.stem for path in ENGINES.glob("*.json"))


def capabilities():
    """{id: fallback or None}, read from the contract table so the two cannot differ."""
    rows = {}
    for line in CONTRACT.read_text(encoding="utf-8").split("\n"):
        cells = [cell.strip() for cell in line.split("|")]
        found = re.fullmatch(r"`([a-z]+)`", cells[1]) if len(cells) == 5 else None
        if found:
            if not cells[2] or not cells[3]:
                raise EngineError("%s: the row of %s has an empty cell" % (CONTRACT.name, found.group(1)))
            rows[found.group(1)] = None if cells[3].startswith("None.") else cells[3]
    if not rows:
        raise EngineError("%s has no capability table" % CONTRACT.name)
    return rows


def load(name):
    if not re.fullmatch(r"[a-z0-9-]+", name) or name not in names():
        raise EngineError("unknown engine %r (there is: %s)" % (name, ", ".join(names())))
    try:
        engine = json.loads((ENGINES / (name + ".json")).read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise EngineError("engine file of %s cannot be read: %s" % (name, error))
    if not isinstance(engine, dict) or engine.get("name") != name or not engine.get("command") \
            or not isinstance(engine.get("capabilities"), dict):
        raise EngineError("engine file of %s needs name, command and capabilities" % name)
    unknown = sorted(set(engine["capabilities"]) - set(capabilities()))
    if unknown:
        raise EngineError("engine file of %s: unknown capability %s" % (name, ", ".join(unknown)))
    return engine


def detect():
    """(engine name, how it was chosen)."""
    forced = os.environ.get("WK_ENGINE")
    if forced:
        load(forced)
        return forced, "forced by WK_ENGINE"
    found = [name for name in names() if any(os.environ.get(var) for var in load(name).get("detect", []))]
    if len(found) > 1:
        raise EngineError("this session matches %s: set WK_ENGINE to one of them" % " and ".join(found))
    return (found[0], "detected") if found else (DEFAULT, "default, none detected")


def current():
    return load(detect()[0])


def config_dir(engine):
    return os.environ.get(engine.get("config_env", "")) or os.path.join(os.path.expanduser("~"), engine.get("config_dir", ""))


def matches(model, wanted):
    """An alias such as one word of a model id, or a full id with or without its date."""
    if wanted == "any":
        return True

    def bare(value):
        return re.sub(r"-\d{8}$", "", value.lower().replace("[1m]", ""))
    if "-" not in wanted:
        return wanted.lower() in bare(model).split("-")
    return bare(model) == bare(wanted)


def fact_problem(engine, capability):
    """Why a declared capability does not hold, None when it does."""
    tools = engine.get("tools", {})
    models = engine.get("models", {})
    transcripts = None if engine.get("transcripts") in READABLE_TRANSCRIPTS else \
        "Doer cannot read the transcript format %r" % engine.get("transcripts")
    if capability in ("subagent", "ask"):
        return None if tools.get(capability) else "no tools.%s" % capability
    if capability == "plan":
        if not (tools.get("plan_enter") and tools.get("plan_exit")):
            return "no tools.plan_enter and tools.plan_exit"
        return transcripts
    if capability == "models":
        plan, execute = models.get("plan"), models.get("execute")
        return None if plan and execute and plan != execute else "models.plan and models.execute must differ"
    if capability == "guards":
        wiring = ROOT / engine.get("guards", "")
        if not wiring.is_file():
            return "no guards file"
        text = wiring.read_text(encoding="utf-8")
        for guard in sorted((ROOT / "hooks").glob("*-guard.sh")):
            if "/" + guard.name not in text or not os.access(guard, os.X_OK):
                return "%s is not wired and executable" % guard.name
        return None
    if capability == "files":
        if not engine.get("root_env"):
            return "no root_env"
        return None if (ROOT / "skills").is_dir() and (ROOT / "lib" / "helpers").is_dir() else "no skills or helpers"
    if not engine.get("session_env"):
        return "no session_env"
    if transcripts:
        return transcripts
    try:
        priced = json.loads((ROOT / engine.get("rates", "")).read_text(encoding="utf-8"))["models"]
    except (OSError, ValueError, KeyError):
        return "no rate table"
    for role in ("plan", "execute"):
        if not any(matches(model, models.get(role) or "none") for model in priced):
            return "no price for the %s model" % role
    return None


def check(name):
    engine = load(name)
    missing = 0
    for capability, fallback in capabilities().items():
        if capability in engine["capabilities"]:
            problem = fact_problem(engine, capability)
            verdict = "missing (%s)" % problem if problem else "meets"
        elif fallback:
            verdict = "meets with the fallback (%s)" % fallback
        else:
            verdict = "missing (not declared and there is no fallback)"
        missing += verdict.startswith("missing")
        print("%s: %s" % (capability, verdict))
    return 1 if missing else 0


def login_problem(engine):
    """Why this login must not be used, None when it is the flat-rate one. Never says a key or the
    output of the login command, which shows a masked one."""
    login = engine["login"]
    for variable in login.get("paid_env", []):
        if os.environ.get(variable):
            return "%s is set, a key paid by use: unset it and start again" % variable
    # shortcut: only the top of config.toml is read, so a profile in use or a -c flag that sets a
    # paid provider goes unseen; the engine's own forced login setting is the lock for those.
    try:
        with open(os.path.join(config_dir(engine), "config.toml"), encoding="utf-8") as config:
            top = re.split(r"(?m)^\s*\[[^\n]*\]\s*(?:#.*)?$", config.read(), maxsplit=1)[0]
    except FileNotFoundError:
        top = ""
    if login.get("paid_config") and re.search(login["paid_config"], top):
        return "config.toml sets another model provider, paid by use: remove that line and start again"
    try:
        status = subprocess.run(login["command"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                timeout=20, universal_newlines=True)
    except (OSError, subprocess.SubprocessError):
        status = None
    if status is None or status.returncode != 0 or login["ok"] not in status.stdout:
        return "`%s` does not say %r: log in that way and start again" % (" ".join(login["command"]), login["ok"])
    return None


def guide():
    name, how = detect()
    engine = load(name)
    models = engine.get("models", {})
    print("engine: %s (%s)" % (name, how))
    print("DOER_ROOT: %s" % ROOT)
    for role in ("plan", "execute", "light"):
        if models.get(role):
            print('model "%s" = %s' % (role, models[role]))
    if models.get("session"):
        print("session model = %s" % models["session"])
    stopped = 0
    for capability, fallback in capabilities().items():
        declared = engine["capabilities"].get(capability)
        if declared:
            print("%s: %s" % (capability, declared.get("how", "")))
        elif fallback:
            print("%s: FALLBACK %s" % (capability, fallback))
        else:
            stopped += 1
            print("%s: MISSING, there is no fallback: stop" % capability)
    problem = login_problem(engine) if "login" in engine else None
    if problem:
        print("login: STOP, %s" % problem)
    return 1 if stopped or problem else 0


def env():
    engine = current()
    models = engine.get("models", {})
    values = {
        "ENGINE_NAME": engine["name"],
        "ENGINE_SESSION_ID": os.environ.get(engine.get("session_env", ""), ""),
        "ENGINE_SESSION_VAR": engine.get("session_env", ""),
        "ENGINE_ROOT": os.environ.get(engine.get("root_env", ""), ""),
        "ENGINE_CONFIG_DIR": config_dir(engine),
        # Empty means no check: who wrote a plan is read from the transcripts.
        "ENGINE_PLAN_MODEL": models.get("plan", "") if "models" in engine["capabilities"]
        and engine.get("transcripts") in READABLE_TRANSCRIPTS else "",
        "ENGINE_PLAN_MODE": "" if "plan" in engine["capabilities"] else "file",
        # Every engine: a session of one must not take a live marker or lock of another.
        "ENGINE_PROCESSES": " ".join(filter(None, (load(name).get("process") for name in names()))),
        "ENGINE_TOOLS": json.dumps(engine.get("tools", {})),
        "ENGINE_RATES_FILE": str(ROOT / engine["rates"]) if engine.get("rates") else "",
    }
    for key, value in values.items():
        print("%s=%s" % (key, shlex.quote(value)))


def main(argv):
    try:
        if argv == ["name"]:
            print(detect()[0])
        elif argv == ["env"]:
            env()
        elif argv == ["guide"]:
            return guide()
        elif len(argv) == 2 and argv[0] == "check":
            return check(argv[1])
        else:
            sys.stderr.write(__doc__)
            return 2
    except (EngineError, OSError) as error:
        sys.stderr.write("engine: %s\n" % error)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
