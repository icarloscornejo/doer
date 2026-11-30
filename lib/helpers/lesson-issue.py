#!/usr/bin/env python3
"""wk plugin: report a lesson about Doer itself as an issue on the Doer repo
(skills/doer/stages/05-wrapup.md step 2). Python 3 stdlib only; the only
external program is the user's own `gh`.

Usage:
  lesson-issue.py prepare <lesson.md> --out <prepared.json> [--deny WORD]...
      Decides what would be sent and prints ONE JSON line (also written to
      --out when there is something to send):
        {"action": "open|comment|skip", "repo", "slug", "stage",
         "skill_version", "account", "number", "title", "text", "sha256",
         "stored", "reason"}
      Always exits 0: a problem is a "skip" with a reason, never a failure,
      so a lesson can never block a ticket. `text` is exactly what `send`
      will post; the caller shows `title` and `text` to the user first.
        1. Offline, before any gh call: the lesson must say `scope: general`;
           the slug, skill_version and stage must be well formed; the privacy
           gate runs over everything derived from the lesson and the title.
        2. gh api user (the account that will post), then ONE list of the
           open issues of the fixed repo. The request carries nothing from
           the lesson; the comparison is local. An issue whose body has the
           line `Lesson id: doer-lesson-<slug>` is a duplicate: action
           "comment" on it. Otherwise action "open".
      <out>.result is the resume guard: a final result line comes back as a
      skip with "stored"; an empty or "attempting" file comes back as a skip
      because an earlier send may have reached GitHub.

  lesson-issue.py send <prepared.json> --sha <hash>
      Posts exactly the prepared title/text. Always exits 0 and prints
      `opened <url>`, `commented <url>` or `not-opened: <reason>`. Nothing is
      posted unless the document still hashes to --sha (the hash the caller
      saw at preview time) and to its stored sha256, the repo is the constant
      below, and the active gh account is still the prepared one. The write
      is claimed first with an exclusive <prepared.json>.result file, never
      retried, and left as "attempting" when its outcome is unknown.

Credential: only the login the user made with `gh auth login`. The token
variables gh would otherwise read from the environment (they can belong to an
employer account) are removed from every call. The repo and host are
constants, not arguments or environment. WK_GH_BIN replaces the gh binary and
WK_LESSON_ISSUE_TIMEOUT (seconds) replaces the 20 s per-call timeout; neither
can change the repo, the host or the credential.

Dedupe is best-effort: only the marker line counts (the ticket's slug label
cannot be applied by users without triage rights), and two machines that list
before either creates can both open an issue.

Privacy gate, best effort (the user's preview is the last gate). It REFUSES,
never strips, and its reason names only the kind: fenced code, inline code
with code characters, file paths (2+ slashes, a leading slash, ./ ../ ~/, an
extension, X:\\), ticket keys, URLs other than the Doer repo (bare, or
/issues/<digits>), bare hostnames, and any --deny word. Known limits: UTF-8
and Doer's own numbered criterion labels look like ticket keys, and a one-slash path such as
src/main is not recognised.
"""
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
from typing import Any, Dict, List, Optional, Tuple

REPO = "icarloscornejo/doer"
REPO_ARG = "github.com/" + REPO
HOST = "github.com"
TITLE_PREFIX = "Doer lesson: "
SECTION_NAMES = ["What happened", "Why it matters", "Takeaway"]
# gh reads these before its own login; on some machines they belong to an employer.
SCRUBBED_ENV = ["GITHUB_TOKEN", "GH_TOKEN", "GITHUB_ENTERPRISE_TOKEN", "GH_ENTERPRISE_TOKEN", "GH_HOST"]
LIST_LIMIT = 1000
# Words the helper never treats as private: they are the destination itself.
IGNORED_DENY_WORDS = {"doer", "icarloscornejo"}

SLUG_PATTERN = re.compile(r"^[a-z0-9][a-z0-9-]*$")
VERSION_PATTERN = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+$")
TICKET_KEY_PATTERN = re.compile(r"(?<![A-Za-z0-9_])[A-Z][A-Z0-9_]+-[0-9]+(?![A-Za-z0-9_])")
INLINE_CODE_PATTERN = re.compile(r"`([^`\n]+)`")
CODE_CHARACTERS = set("(){};=<>")
# The only URL form allowed: the repo itself or one of its issues, ending cleanly.
ALLOWED_URL_PATTERN = re.compile(
    r"https://github\.com/icarloscornejo/doer(/issues/[0-9]+)?(?=$|[\s)\],;:!]|\.(?:\s|$))"
)
URL_PATTERN = re.compile(r"https?://\S+|www\.\S+", re.IGNORECASE)
WINDOWS_PATH_PATTERN = re.compile(r"[A-Za-z]:\\")
HOSTNAME_PATTERN = re.compile(
    r"(?<![A-Za-z0-9-])[a-z0-9-]+(\.[a-z0-9-]+)*\.(com|net|org|io|dev|app|co|cloud)(?![A-Za-z0-9-])", re.IGNORECASE
)
DOER_COMMAND_PATTERN = re.compile(r"^/(wk:[A-Za-z0-9_-]+|doer)$")
TOKEN_PATTERN = re.compile(r"[^\s`'\"()\[\],;]+")
FILE_EXTENSION_PATTERN = re.compile(r"\.[A-Za-z0-9]{1,5}$")


class GhUnavailable(Exception):
    """gh is missing, timed out or could not be started."""


def timeout_seconds() -> int:
    raw_value = os.environ.get("WK_LESSON_ISSUE_TIMEOUT", "")
    return int(raw_value) if re.fullmatch(r"[0-9]+", raw_value) and int(raw_value) > 0 else 20


def run_gh(arguments: List[str], stdin_text: Optional[str] = None) -> Tuple[int, str]:
    """Runs gh with the token variables removed; returns (exit code, stdout)."""
    environment = {name: value for name, value in os.environ.items() if name not in SCRUBBED_ENV}
    binary = os.environ.get("WK_GH_BIN") or "gh"
    try:
        completed = subprocess.run(
            [binary] + arguments,
            input=stdin_text,
            capture_output=True,
            text=True,
            env=environment,
            timeout=timeout_seconds(),
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        raise GhUnavailable(type(error).__name__)
    return completed.returncode, completed.stdout


def canonical_hash(document: Dict[str, Any]) -> str:
    """One definition for prepare and send: the document without sha256."""
    without_hash = {key: value for key, value in document.items() if key != "sha256"}
    serialized = json.dumps(without_hash, sort_keys=True, ensure_ascii=False)
    return hashlib.sha256(serialized.encode("utf-8")).hexdigest()


def parse_lesson(path: str) -> Tuple[Dict[str, str], Dict[str, str]]:
    """Returns (frontmatter, sections). Quotes around values are removed."""
    with open(path, "r", encoding="utf-8") as lesson_file:
        lines = lesson_file.read().splitlines()
    frontmatter: Dict[str, str] = {}
    body_start = 0
    if lines and lines[0].strip() == "---":
        for index in range(1, len(lines)):
            if lines[index].strip() == "---":
                body_start = index + 1
                break
            key, separator, value = lines[index].partition(":")
            if separator:
                frontmatter[key.strip()] = value.strip().strip("\"'")
    sections: Dict[str, List[str]] = {}
    current: Optional[str] = None
    for line in lines[body_start:]:
        if line.startswith("## "):
            current = line[3:].strip()
            sections[current] = []
        elif current is not None:
            sections[current].append(line)
    return frontmatter, {name: "\n".join(body).strip() for name, body in sections.items()}


def privacy_kind(text: str, deny_words: List[str]) -> Optional[str]:
    """Returns the kind of the first refusal, or None. Never returns the match."""
    if "```" in text:
        return "code"
    for span in INLINE_CODE_PATTERN.findall(text):
        if CODE_CHARACTERS & set(span):
            return "code"
    # Keys and names run on the full text first so an allowed URL cannot hide one in its tail.
    if TICKET_KEY_PATTERN.search(text):
        return "ticket key"
    for word in deny_words:
        if len(word) >= 3 and word.lower() not in IGNORED_DENY_WORDS:
            if re.search(r"(?<![A-Za-z0-9_])" + re.escape(word) + r"(?![A-Za-z0-9_])", text, re.IGNORECASE):
                return "deny word"
    remaining = ALLOWED_URL_PATTERN.sub(" ", text)
    if URL_PATTERN.search(remaining):
        return "url"
    if WINDOWS_PATH_PATTERN.search(remaining):
        return "path"
    for token in TOKEN_PATTERN.findall(remaining):
        token = token.rstrip(".:!?")
        if "/" not in token or DOER_COMMAND_PATTERN.match(token):
            continue
        slash_count = token.count("/")
        if token.startswith(("/", "~/", "./", "../")) or slash_count >= 2:
            return "path"
        if FILE_EXTENSION_PATTERN.search(token):
            return "path"
    if HOSTNAME_PATTERN.search(remaining):
        return "hostname"
    return None


def skip(reason: str, **extra: Any) -> Dict[str, Any]:
    document: Dict[str, Any] = {"action": "skip", "reason": reason}
    document.update(extra)
    return document


def compose_text(action: str, frontmatter: Dict[str, str], sections: Dict[str, str], slug: str, stage: int) -> str:
    when_it_applies = frontmatter.get("when_it_applies", "").strip()
    scaffolding = "Doer {}, stage {}\nLesson id: doer-lesson-{}".format(frontmatter["skill_version"], stage, slug)
    blocks: List[str] = []
    if action == "comment":
        blocks.append("Seen again.")
    if when_it_applies:
        blocks.append("Context: " + when_it_applies)
    wanted = SECTION_NAMES if action == "open" else SECTION_NAMES[:1]
    for name in wanted:
        if sections.get(name):
            blocks.append("## {}\n{}".format(name, sections[name]))
    blocks.append(scaffolding)
    return "\n\n".join(blocks)


def read_stored_result(result_path: str) -> Optional[Dict[str, Any]]:
    if not os.path.exists(result_path):
        return None
    with open(result_path, "r", encoding="utf-8") as result_file:
        stored = result_file.read().strip()
    if stored in ("", "attempting"):
        return skip("an earlier send was not confirmed, check {} before trying again".format(REPO_ARG))
    return skip("already sent", stored=stored)


def prepare(lesson_path: str, out_path: str, deny_words: List[str]) -> Dict[str, Any]:
    """Never raises: any unexpected input is a skip, so a lesson cannot block a ticket."""
    try:
        # A prepared file left by an earlier run must not outlive a prepare that now skips.
        if os.path.exists(out_path):
            os.remove(out_path)
        return prepare_checked(lesson_path, out_path, deny_words)
    except (OSError, ValueError, KeyError, AttributeError, TypeError) as error:
        return skip("could not prepare the issue ({})".format(type(error).__name__))


def prepare_checked(lesson_path: str, out_path: str, deny_words: List[str]) -> Dict[str, Any]:
    stored = read_stored_result(out_path + ".result")
    if stored is not None:
        return stored
    try:
        frontmatter, sections = parse_lesson(lesson_path)
    except (OSError, ValueError):
        return skip("lesson file not readable")
    if frontmatter.get("scope") != "general":
        return skip("project lesson")
    slug = frontmatter.get("slug", "")
    if not SLUG_PATTERN.match(slug):
        return skip("slug is not a kebab-case identifier")
    if not VERSION_PATTERN.match(frontmatter.get("skill_version", "")):
        return skip("skill_version is not a version number")
    stage_text = frontmatter.get("stage", "")
    if not (re.fullmatch(r"[0-9]+", stage_text) and 1 <= int(stage_text) <= 5):
        return skip("stage is missing or not 1 to 5")
    stage = int(stage_text)
    title = TITLE_PREFIX + slug
    derived = "\n".join([title, frontmatter.get("when_it_applies", "")] + [sections.get(name, "") for name in SECTION_NAMES])
    kind = privacy_kind(derived, deny_words)
    if kind is not None:
        return skip("privacy: " + kind)

    try:
        exit_code, login_output = run_gh(["api", "user", "--hostname", HOST, "--jq", ".login"])
    except GhUnavailable:
        exit_code, login_output = 1, ""
    account = login_output.strip()
    if exit_code != 0 or not account:
        return skip("no GitHub login or no network")
    # The request carries nothing from the lesson: the match below is local.
    try:
        exit_code, listing = run_gh(
            ["issue", "list", "-R", REPO_ARG, "--state", "open", "--limit", str(LIST_LIMIT), "--json", "number,body"]
        )
        open_issues = json.loads(listing) if exit_code == 0 else None
    except (GhUnavailable, ValueError):
        open_issues = None
    if not isinstance(open_issues, list) or len(open_issues) >= LIST_LIMIT:
        return skip("could not check for duplicates")

    marker = "Lesson id: doer-lesson-" + slug
    duplicate: Optional[int] = None
    for issue in open_issues:
        body_lines = [line.rstrip() for line in str(issue.get("body") or "").splitlines()]
        if marker in body_lines:
            duplicate = int(issue["number"])
            break
    action = "comment" if duplicate is not None else "open"
    document: Dict[str, Any] = {
        "action": action,
        "repo": REPO_ARG,
        "slug": slug,
        "stage": stage,
        "skill_version": frontmatter["skill_version"],
        "account": account,
        "number": duplicate,
        "title": title,
        "text": compose_text(action, frontmatter, sections, slug, stage),
    }
    document["sha256"] = canonical_hash(document)
    with open(out_path, "w", encoding="utf-8") as out_file:
        out_file.write(json.dumps(document, ensure_ascii=False) + "\n")
    return document


def not_opened(reason: str) -> str:
    return "not-opened: " + reason


def send(prepared_path: str, expected_hash: str) -> str:
    try:
        with open(prepared_path, "r", encoding="utf-8") as prepared_file:
            document = json.loads(prepared_file.read())
    except (OSError, ValueError):
        return not_opened("the prepared file is not readable")
    if not isinstance(document, dict):
        return not_opened("the prepared file is not a document")
    if not (canonical_hash(document) == document.get("sha256") == expected_hash):
        return not_opened("the document changed after the preview, prepare it again")
    action = document.get("action")
    title = document.get("title")
    text = document.get("text")
    number = document.get("number")
    if action not in ("open", "comment"):
        return not_opened("nothing to send")
    if document.get("repo") != REPO_ARG:
        return not_opened("the target repo is not the Doer repo")
    if not isinstance(title, str) or not title.startswith(TITLE_PREFIX) or not isinstance(text, str):
        return not_opened("the title or text is not valid")
    if action == "comment" and not (isinstance(number, int) and not isinstance(number, bool) and number > 0):
        return not_opened("the issue number is not valid")

    try:
        exit_code, login_output = run_gh(["api", "user", "--hostname", HOST, "--jq", ".login"])
    except GhUnavailable:
        return not_opened("no GitHub login or no network")
    if exit_code != 0 or login_output.strip() != document.get("account"):
        return not_opened("the GitHub account changed since the preview, prepare it again")

    result_path = prepared_path + ".result"
    try:
        descriptor = os.open(result_path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    except FileExistsError:
        return not_opened("already sent or attempted")
    except OSError:
        return not_opened("could not record the attempt")
    with os.fdopen(descriptor, "w", encoding="utf-8") as result_file:
        result_file.write("attempting")

    unconfirmed = not_opened("unconfirmed, check {} before trying again".format(REPO_ARG))
    try:
        if action == "open":
            exit_code, output = run_gh(["issue", "create", "-R", REPO_ARG, "--title", title, "--body-file", "-"], text)
            verb = "opened"
        else:
            exit_code, output = run_gh(["issue", "comment", str(number), "-R", REPO_ARG, "--body-file", "-"], text)
            verb = "commented"
    except GhUnavailable:
        return unconfirmed
    lines = output.strip().splitlines()
    # gh prints the URL last; anything else is not proof the post happened.
    if exit_code != 0 or not lines or not lines[-1].strip().startswith("https://" + REPO_ARG + "/"):
        return unconfirmed
    final_result = "{} {}".format(verb, lines[-1].strip())
    try:
        with open(result_path, "w", encoding="utf-8") as result_file:
            result_file.write(final_result)
    except OSError:
        pass  # the file keeps "attempting", which a later prepare reads as unconfirmed
    return final_result


def main(argv: List[str]) -> int:
    parser = argparse.ArgumentParser(description="Report a Doer lesson as an issue on the Doer repo")
    commands = parser.add_subparsers(dest="command", required=True)
    prepare_parser = commands.add_parser("prepare")
    prepare_parser.add_argument("lesson")
    prepare_parser.add_argument("--out", required=True)
    prepare_parser.add_argument("--deny", action="append", default=[])
    send_parser = commands.add_parser("send")
    send_parser.add_argument("prepared")
    send_parser.add_argument("--sha", required=True)
    arguments = parser.parse_args(argv)
    if arguments.command == "prepare":
        print(json.dumps(prepare(arguments.lesson, arguments.out, arguments.deny), ensure_ascii=False))
    else:
        print(send(arguments.prepared, arguments.sha))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
