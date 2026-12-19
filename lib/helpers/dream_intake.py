"""wk plugin: the nightly dream's intake output (DOER-24). Python 3.9+ stdlib only. See docs/dream.md.

Turns the proposals a night would write into findings in the format `drvr intake` reads: one JSON object
per line with title, context, evidence, acceptance_criteria, kind, project, repo, fingerprint and source.
Every text is a template over the closed vocabulary of dream_state.py, integers, the date and ticket keys
that match KEY_RE: nothing a model or a transcript wrote can reach a finding.
"""
import json, os, re, tempfile

KEY_RE = re.compile(r"[A-Z][A-Z0-9_]{1,15}-[0-9]{1,6}")  # fullmatch: a trailing newline must not pass
# The wording drvr adds by itself when a finding has no such line, so it does not add a second one.
TESTING = ("Testing approach: full unit tests carry the coverage; integration and end-to-end tests only for the few "
           "critical flows; meaningful tests only, one per behaviour, no duplicates, no wall-clock sleeps.")
# proposal kind -> (drvr kind, title, what the proposal asks for, first acceptance criterion)
KINDS = {"test": ("tests", "Add a test for recurring {c} problems in stage {s}", "a test that covers them",
                  "A new automated test covers the {c} problem seen in stage {s} and fails without the fix"),
         "rule": ("tooling", "Add a mechanical check for recurring {c} problems in stage {s}", "a mechanical check for them",
                  "A mechanical check flags the {c} problem of stage {s} before the work is closed"),
         "review-line": ("docs", "Add a REVIEW.md check on {c} before closing stage {s}", "one REVIEW.md line about them",
                         "REVIEW.md carries one line that asks for the {c} check before closing stage {s}")}


def key_of(value):
    return value if isinstance(value, str) and KEY_RE.fullmatch(value) else None


def findings(found, keys, date, project, repo):
    """found: dicts {kind, stage, category, friction, revert, units} (tonight's tallies); keys: {(stage, category): [ticket keys]}."""
    out = []
    for item in found:
        drvr_kind, title, ask, criterion = KINDS[item["kind"]]
        fields = {"c": item["category"], "s": item["stage"]}
        tickets = keys.get((item["stage"], item["category"]), [])
        evidence = "stage %d %s on %s: friction %d, revert %d tonight; seen in %d units" % (
            item["stage"], item["category"], date, item["friction"], item["revert"], item["units"])
        out.append({"source": "dream " + date, "title": title.format(**fields),
                    "context": "The nightly dream of %s tagged %s problems in stage %d of the Doer workflow in %d units and proposes %s." % (
                        date, item["category"], item["stage"], item["units"], ask),
                    "evidence": evidence + ("; tickets tonight: " + ", ".join(tickets) if tickets else ""),
                    "acceptance_criteria": [criterion.format(**fields), TESTING], "kind": drvr_kind,
                    "project": project, "repo": repo,
                    # the problem only, never the night: the same one on a later night is a comment, not a second ticket
                    "fingerprint": "dream-%s-s%d-%s" % (item["kind"], item["stage"], item["category"])})
    return out


def dump(items):
    return "".join(json.dumps(item, sort_keys=True) + "\n" for item in items)


def check_path(path, forbidden):
    """None when path can be written; else the reason it cannot (no model has been called yet)."""
    parent = os.path.dirname(os.path.abspath(path))
    if os.path.islink(path) or os.path.isdir(path) or forbidden(path) or forbidden(parent):
        return "refusing a linked, directory or work-profile --intake-out"
    return None if os.path.isdir(parent) else "the directory of --intake-out does not exist"


def write(path, text):
    """Atomic, mode 600 (mkstemp), and never through a link: the target is replaced, not opened."""
    handle, tmp = tempfile.mkstemp(prefix=".intake-", dir=os.path.dirname(os.path.abspath(path)))
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as out:
            out.write(text)
        os.replace(tmp, path)
    except OSError:
        os.unlink(tmp)
        raise
