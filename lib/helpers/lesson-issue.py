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
           the lesson; the comparison is local. An issue is a duplicate only
           when its whole body is in the format this helper writes (see
           is_own_issue_format) and ends with `Lesson id: doer-lesson-<slug>`:
           action "comment" on it. Otherwise action "open". A lesson with no
           section text at all is a skip (its body could never be matched).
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

Dedupe is best-effort: only the marker counts (the ticket's slug label cannot
be applied by users without triage rights), and two machines that list before
either creates can both open an issue. The marker is not authenticated: the
whole body must be in this helper's format, which stops a hand-written issue
that copies the marker line, but anyone who reproduces the full structure
(optional Context, the known sections in order, the version and stage line,
the marker) with any text in it is still taken for a duplicate. Issues the
7.21.0 helper opened from a lesson without sections no longer match.

Privacy gate, best effort (the user's preview is the last gate). It REFUSES,
never strips, and its reason names only the kind: fenced code, inline code
with code characters, @mentions (and emails), IP address (v4, and v6 by `::`
or 7+ colons), ticket keys, any --deny word, URLs other than the Doer repo
(bare, or /issues/<digits>), file paths (any token with a slash except a few
prose pairs such as and/or, fractions and the Doer repo name; X:\\ too),
bare hostnames, and bare file names (name.ext, .dotfile, name.001) unless the
whole token is the name of a file under Doer's own lib/, skills/ or hooks/.
UTF-8/16/32 and Doer's own AC-n and OOS-n labels are not ticket keys.
Known limits and accepted false refusals: a real project key AC leaks its
other AC-n keys; a numeric extension on a name with a digit before the dot
is refused only when the name starts with a letter; every `::` (Foo::bar),
annotations (@Test), email addresses, Node.js, a.m., 2.5s, client/server, plan.md and
CHANGELOG.md (only lib/, skills/ and hooks/ names are excused) and a word glued
to the next sentence (step.Next) are refused; IPv6 text with neither `::` nor 7
colons and no IPv4 tail is not recognised; names with no extension (Makefile,
id_rsa), spaced-out forms (`10 . 0 . 0 . 1`) and look-alike Unicode characters
(a fullwidth @ or /) are not recognised.
"""
import argparse
import functools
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
MENTION_PATTERN = re.compile(r"@[A-Za-z0-9]")
# Lookahead rejects a fifth octet (1.2.3.4.5) but not a sentence's full stop.
IPV4_PATTERN = re.compile(r"(?<![0-9.])[0-9]{1,3}(?:\.[0-9]{1,3}){3}(?!\.?[0-9])")
HEX_RUN_PATTERN = re.compile(r"[0-9A-Fa-f:.]+")
# Doer's own labels and the common encodings are not ticket keys.
KEY_PREFIXES_THAT_ARE_NOT_KEYS = {"AC", "OOS"}
ENCODING_KEYS = {"UTF-8", "UTF-16", "UTF-32"}
# One-slash tokens that are prose, not paths.
PROSE_SLASH_TOKENS = {
    "and/or", "yes/no", "true/false", "read/write", "on/off", "pass/fail", "either/or", "n/a", "i/o",
    REPO,
}
DIGITS_SLASH_PATTERN = re.compile(r"[0-9]+/[0-9]+")
# File names are found by scanning runs of name characters, so markdown stars,
# a leading flag or a :line suffix cannot hide one. \w is Unicode on str.
NAME_RUN_PATTERN = re.compile(r"[\w.-]+")
FILE_NAME_PATTERNS = [
    # name.ext: the extension needs a letter, so 7.3.0 and 1.2.3.4.5 never match
    re.compile(r"(?<![\w.-])\w[\w.-]*\.(?=[^\W_]*[^\W\d_])[^\W_]+(?![^\W_]|-)"),
    # .dotfile: needs a letter, so .5 and an ellipsis never match
    re.compile(r"(?<![\w.-])\.(?=[\w-]*[^\W\d_])[\w-]+"),
    # name.001, a name that starts with a letter; v7.3.0 never matches
    re.compile(r"(?<![\w.-])[^\W\d_][\w-]*\.[0-9]+(?![\w-]|\.[0-9])"),
]
STAMP_PATTERN = re.compile(r"Doer [0-9]+\.[0-9]+\.[0-9]+, stage [1-5]")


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


@functools.lru_cache(maxsize=None)
def doer_file_names() -> frozenset:
    """Basenames under Doer's own lib/, skills/ and hooks/ (a lesson may name them).

    Not walked: lessons/, .doer/ and the repo root, which can hold private or generic names.
    A walk error yields fewer names, so the gate refuses more, never less.
    """
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    names = set()
    for folder in ("lib", "skills", "hooks"):
        for _, _, file_names in os.walk(os.path.join(root, folder)):
            names.update(file_names)
    return frozenset(names)


def has_ip_address(text: str) -> bool:
    if IPV4_PATTERN.search(text):
        return True
    # Every IPv6 text has `::` or 7+ colons, except the IPv4-tail form the rule above catches.
    return any("::" in run or run.count(":") >= 7 for run in HEX_RUN_PATTERN.findall(text))


def has_file_name(text: str) -> bool:
    for run in NAME_RUN_PATTERN.findall(text):
        run = run.lstrip("-").rstrip(".-")
        if run.lower() in ("e.g", "i.e") or run in doer_file_names():
            continue
        if any(pattern.search(run) for pattern in FILE_NAME_PATTERNS):
            return True
    return False


def privacy_kind(text: str, deny_words: List[str]) -> Optional[str]:
    """Returns the kind of the first refusal, or None. Never returns the match."""
    if "```" in text:
        return "code"
    for span in INLINE_CODE_PATTERN.findall(text):
        if CODE_CHARACTERS & set(span):
            return "code"
    # Mentions, addresses and keys run on the full text first so an allowed URL cannot hide one in its tail.
    if MENTION_PATTERN.search(text):
        return "mention"
    if has_ip_address(text):
        return "ip address"
    for key_match in TICKET_KEY_PATTERN.finditer(text):
        key = key_match.group(0)
        if key not in ENCODING_KEYS and key.rsplit("-", 1)[0] not in KEY_PREFIXES_THAT_ARE_NOT_KEYS:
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
        # exactly one slash: a path unless it is a known prose pair or a fraction
        if token.lower() not in PROSE_SLASH_TOKENS and not DIGITS_SLASH_PATTERN.fullmatch(token):
            return "path"
    if HOSTNAME_PATTERN.search(remaining):
        return "hostname"
    if has_file_name(remaining):
        return "file name"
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


def is_own_issue_format(body: str, slug: str) -> bool:
    """True only for a body this helper's compose_text("open", ...) could have written.

    The body is parsed (optional Context line, 1 to 3 known sections in order, the
    final stamp and marker block) and REBUILT from trimmed parts; equality with the
    input is what rejects padding, empty sections, doubled blank lines and any text
    the helper would not have written. Blank lines inside a section are kept as is.
    """
    text = body.replace("\r\n", "\n").rstrip("\n")
    head, separator, final_block = text.rpartition("\n\n")
    final_lines = final_block.split("\n")
    marker = "Lesson id: doer-lesson-" + slug
    if not separator or len(final_lines) != 2 or not STAMP_PATTERN.fullmatch(final_lines[0]) or final_lines[1] != marker:
        return False
    lines = head.split("\n")
    context: Optional[str] = None
    if lines[0].startswith("Context: "):
        context = lines[0][len("Context: "):].strip()
        if not context or len(lines) < 2 or lines[1] != "":
            return False
        lines = lines[2:]
    names: List[str] = []
    bodies: List[List[str]] = []
    last_index = -1
    for line in lines:
        # A `## ` line right after a heading is content: parse_lesson strips an indented one to that shape.
        if bodies and not bodies[-1]:
            bodies[-1].append(line)
        elif line.startswith("## "):
            name = line[3:]
            if name not in SECTION_NAMES or SECTION_NAMES.index(name) <= last_index:
                return False
            last_index = SECTION_NAMES.index(name)
            names.append(name)
            bodies.append([])
        elif not bodies:
            return False  # text before the first section
        else:
            bodies[-1].append(line)
    if not names:
        return False
    blocks: List[str] = [] if context is None else ["Context: " + context]
    for name, body_lines in zip(names, bodies):
        section_text = "\n".join(body_lines).strip()
        if not section_text:
            return False
        blocks.append("## {}\n{}".format(name, section_text))
    blocks.append(final_block)
    return "\n\n".join(blocks) == text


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
    if not any(sections.get(name) for name in SECTION_NAMES):
        return skip("lesson has no sections")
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

    duplicate: Optional[int] = None
    for issue in open_issues:
        if is_own_issue_format(str(issue.get("body") or ""), slug):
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
