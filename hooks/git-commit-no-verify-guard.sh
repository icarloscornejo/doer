#!/usr/bin/env bash
# PreToolUse guard for Bash: deny a "git commit" that skips the commit hooks of
# the repo: --no-verify, -n, or core.hooksPath set in the same command.
#
# lib/principles.md #6: every commit runs the repo's hooks. Only the [TEMP]
# commits of protologs and replay may skip them, they never reach the base
# branch. A markdown instruction alone does not survive context drift across a
# long session, so this closes the gap at the tool-call level.
#
# Scoped to wk sessions only: this guard is inert unless a live session
# marker (./.doer/wk-session-<pid>.json) exists for the current process,
# written by lib/workspace-guard.md (doer/bugfix) or skills/protologs/SKILL.md
# (standalone) via lib/helpers/session.sh. A normal agent session with
# this plugin installed but no wk skill active is never affected.
#
# hooks/hooks.json wires it with no "if" filter: "git commit*" would miss
# `git -c core.hooksPath= commit`.
set -euo pipefail

[ -f "${WK_MARKER_DIR:-.}/.doer/wk-session-${WK_SESSION_PID:-$PPID}.json" ] || exit 0

input="$(cat)"
cmd="$(printf '%s' "$input" | jq -r '.tool_input.command // ""')"

case "$cmd" in
  *commit*) ;;
  *) exit 0 ;;
esac

# shortcut: script files, flags that come from a variable or from a command's output and here-documents fed to a shell are not read; add them if a session ever skips the hooks that way.
# -I: without it python would import a json.py of the user's repo.
python3 -I - "$cmd" <<'PY'
import json, re, sys

GIT_VALUE = {"-c", "-C", "--git-dir", "--work-tree", "--namespace", "--config-env"}
COMMIT_VALUE = {"--message", "--file", "--author", "--date", "--reuse-message", "--reedit-message",
                "--fixup", "--squash", "--template", "--trailer", "--cleanup", "--pathspec-from-file"}
HOOKS_PATH = re.compile(r"(-*[\w-]+=)?'?core\.hookspath", re.I)
HEREDOC = re.compile(r"<<-?[ \t]*(?:'([^'\n]+)'|\"([^\"\n]+)\"|\\?([^\s;&|()<>'\"]+))")
PLAIN = re.compile(r"[^\s\\'\"`#;&|()<>]+")


def read_shell(text, nested=False):
    """Every simple command of a shell text, also the ones in $(...), `...` and (...),
    as (words without quotes or redirections, whether it is inside another)."""
    commands, bodies, at = [], [], 0

    def double_quoted():
        nonlocal at
        value = ""
        while at < len(text):
            char = text[at]
            at += 1
            if char == '"':
                break
            if char == "\\":
                value += text[at:at + 1]
                at += 1
            elif char == "`" or text.startswith("$(", at - 1):
                at += char == "$"
                scan("`" if char == "`" else ")", True)
                value += "$"
            else:
                value += char
        return value

    def scan(closer, inside):
        nonlocal at
        words, word, target = [], None, False  # word None: not in one; target: it is a redirection's
        while True:
            plain = PLAIN.match(text, at)
            if plain:
                word = (word or "") + plain.group()
                at = plain.end()
            char = text[at:at + 1]
            at += 1
            dollar = char in ("'", '"') and plain and plain.group().endswith("$")  # $'...' and $"..."
            if dollar:
                word = word[:-1]
            if char == "\\":
                if text[at:at + 1] != "\n":
                    word = (word or "") + text[at:at + 1]
                at += 1
            elif char == '"':
                word = (word or "") + double_quoted()
            elif char == "'":
                quoted = re.compile(r"(?:\\.|[^'\\])*" if dollar else r"[^']*", re.S).match(text, at)
                word = (word or "") + quoted.group()
                at = quoted.end() + 1
            elif char == "#" and word is not None:
                word += char
            elif char == "#":
                at = (text.find("\n", at) + 1 or len(text) + 1) - 1
            elif char == "(" or (char == "`" and closer != "`"):
                target = target and word is not None  # <(...) is an argument
                scan(")" if char == "(" else "`", True)
                word = (word or "") + "$"
            else:  # the word ends here
                redirection = char in ("<", ">") or text.startswith("&>", at - 1)
                if word is not None and not target and not (redirection and word.isdigit()):
                    words.append(word)
                target = target and word is None
                word = None
                if redirection:
                    heredoc = HEREDOC.match(text, at - 1)
                    if heredoc and not text.startswith("<<<", at - 1):
                        bodies.append(heredoc.group(1) or heredoc.group(2) or heredoc.group(3))
                        at = heredoc.end()
                    else:
                        at = re.compile("[<>&|]*").match(text, at).end()
                        target = True
                elif char not in (" ", "\t", "\r"):
                    commands.append((words, inside))
                    words, target = [], False
                    while char == "\n" and bodies:
                        body = re.compile(r"(?:.*\n)*?[ \t]*%s[ \t]*(?=\n|\)|\Z)" % re.escape(bodies.pop(0))).match(text, at)
                        at = body.end() if body else at
                    if char in ("", closer):
                        return

    scan("", nested)
    return commands


def commit_skips(args):
    """Whether these arguments of git commit skip the hooks, and the first message."""
    skips, message, args = False, "", list(args)
    while args:
        arg = args.pop(0)
        if arg == "--":
            break
        if arg.startswith("--"):
            name, equals, value = arg.partition("=")
            skips = skips or re.fullmatch("--no-veri(fy?)?", name) is not None  # git takes a short form
            if name in COMMIT_VALUE and not equals:
                value = args.pop(0) if args else ""
            if name == "--message":
                message = message or value
        elif arg.startswith("-"):
            for at, letter in enumerate(arg[1:], 2):
                skips = skips or letter == "n"
                if letter in "mFCctSu":  # the rest of the cluster is its value
                    value = arg[at:]
                    if not value and letter not in "Su":
                        value = args.pop(0) if args else ""
                    if letter == "m":
                        message = message or value
                    break
    return skips, message


def refused(text):
    commits = hooks_path = False
    commands = read_shell(text)
    for words, inside in commands:  # grows with what sh -c and eval run
        names = ["" if re.match(r"\w+=", word) else word.rsplit("/", 1)[-1] for word in words]
        start = names.index("git") + 1 if "git" in names else len(words)
        at = start
        while at < len(words) and words[at].startswith("-"):
            at += 2 if words[at] in GIT_VALUE else 1
        if words[at:at + 1] == ["commit"]:
            commits = True
            skips, message = commit_skips(words[at + 1:])
            # Only where the integrity guards see it: they look for this same text, in a command that
            # starts with git (the "if" of hooks.json).
            temporary = (not inside and at == start and words[start - 1] == "git" and not any(names[:start - 1])
                         and re.match(r"\[TEMP\] (PROTOLOG|REPLAY)\b", message)
                         and re.search(r"git commit.*\[TEMP\] (PROTOLOG|REPLAY)\b", text, re.S))
            if skips and not temporary:
                return True
            words = words[:at]
        hooks_path = hooks_path or any(HOOKS_PATH.match(word) for word in words)
        for position, word in enumerate(words):
            if word == "eval":
                commands += read_shell(" ".join(words[position + 1:]), True)
            elif re.fullmatch("-[a-z]*c", word) and {"sh", "bash", "zsh"} & set(names[:position]):
                commands += read_shell("".join(words[position + 1:position + 2]), True)
    return commits and hooks_path


if refused(sys.argv[1]):
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "deny",
        "permissionDecisionReason": "wk: this commit skips the commit hooks of the repo (--no-verify, -n or "
        "core.hooksPath). Commit with the hooks on: git add -A && git commit -m \"<message>\". If a hook refuses it, "
        "read its message, fix the cause and commit again. Tests that fail on purpose stay staged and go in with the "
        "implementation commit (lib/principles.md #6). Only the [TEMP] commits of protologs and replay may skip the hooks.",
    }}))
PY
