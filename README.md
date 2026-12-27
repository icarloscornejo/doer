<h1 align="center">Doer Work Kit</h1>

<p align="center"><b>Ticket in. Tested code out.</b></p>

<p align="center">
  A Claude Code plugin that takes a ticket from acceptance criteria to a clean, reviewed commit, and stops before anything ships.
</p>

<p align="center">
  <img alt="Claude Code" src="https://img.shields.io/badge/Claude%20Code-plugin-D97757?logo=anthropic&logoColor=white">
  <img alt="Tests first" src="https://img.shields.io/badge/tests-first-5FA04E">
  <img alt="Never pushes" src="https://img.shields.io/badge/never-pushes-1d1d1f">
  <img alt="License" src="https://img.shields.io/badge/license-MIT-lightgrey">
</p>

Doer (`wk`) is four commands for the daily work of a developer in Claude Code.
Give it a ticket and it writes the acceptance criteria, plans with you, writes
the tests first, builds until they pass, has it reviewed, checks it on a real
device, and hands you a commit message. You approve every step that matters.
It never pushes.

```mermaid
flowchart LR
  T[Ticket] --> A[Acceptance criteria]
  A --> P[Plan, you approve]
  P --> B[Tests first, then code, then review]
  B --> V[Verify on device]
  V --> W[Commit message and lessons]
```

## Four commands. Every kind of work.

**`/wk:doer`: planned work.** A feature, a refactor or a planned bug goes from
ticket to implementation-ready code on its own branch, in 5 stages. Tests come
first, a reviewer checks every round, and the suite has to be green before it
moves on.

**`/wk:bugfix`: reported bugs.** Point it at a Jira ticket. It pulls the
ticket, the comments and any network captures, investigates in plan mode and
reaches a verdict. A real app bug gets fixed and verified on device. Not the
app's fault? You get an evidence-first write-up ready for Jira.

**`/wk:replay`: reproduce the impossible.** Force a captured network response,
or a feature flag, into the app's own code, so a bug shows up on your device
whatever the backend says today. One command removes every trace.

**`/wk:protologs`: see what really runs.** Temporary debug logs across the
path of your change, so you watch the real flow on a device. One command
removes every line.

**Rule of thumb:** planned work goes to `doer`, reported bugs to `bugfix`,
`replay` reproduces what your environment can't, and `protologs` is how you
check it on device.

## Get started

```bash
claude plugin marketplace add https://github.com/icarloscornejo/doer.git
claude plugin install wk@wk
```

Then, inside Claude Code, once:

```
/wk:setup
```

It asks three things, all optional: the language for chat narration, your Jira
URL for this project, and the name of the env var that holds your Jira token.
Then start a ticket:

```
/wk:doer ABC-123
```

Working on a branch that merges straight to its base branch, with no PR? Add
`--no-pr`: `/wk:doer ABC-123 --no-pr` (works for `/wk:bugfix` too).

Close the session whenever you want: every step is saved. Run the same command
again and it picks up where it stopped.

## Codex

Install (this changes nothing in Claude Code):

```bash
codex plugin marketplace add https://github.com/icarloscornejo/doer.git
codex plugin add wk@wk
```

Update:

```bash
codex plugin marketplace upgrade wk
codex plugin add wk@wk
```

Then:

1. **Trust the hooks.** Open Codex on screen, run `/hooks` and trust all the
   hooks of `wk`. Do it again after every update. Codex skips an untrusted hook
   without a message, so Doer checks it and stops when the guards are off.
2. **Start** with `codex -m gpt-6.2-sol --no-daemon --sandbox danger-full-access`,
   then `$wk:doer ABC-123` (`$wk:bugfix`, `$wk:replay`, `$wk:protologs` the same
   way). The default sandbox cannot write `.git`, so Doer could not commit.
   `--no-daemon` matters for every Doer session on screen: on the shared server a
   closed ticket leaves the guards on for later sessions of that repo, one
   session can turn off the guards of another, and the ticket lock does not tell
   them apart. `codex exec` takes the same `-m` and `--sandbox`.
3. **Login.** Doer uses the ChatGPT login Codex already has. It stops if it finds
   `CODEX_API_KEY`, another `model_provider` at the top of `config.toml`, or any
   other login. Set `forced_login_method = "chatgpt"` in `config.toml` so Codex
   itself refuses a key; it also covers a provider set by a profile or by `-c`,
   which Doer does not see.

Three things Codex cannot give Doer, and what Doer does instead:

- `ask`: questions come as a numbered list in the chat, and the turn ends.
- `plan`: the planning model writes `plan.md`, approved by a crosscheck or in
  the chat. The run rule `plan_mode: native` and a `plan_model` other than `any`
  are not supported.
- `usage`: the cost of a ticket is recorded as `unknown`.

## Gemini (agy)

Doer also installs in the Antigravity CLI (`agy`), seen on 1.6.4:

```bash
agy plugin install https://github.com/icarloscornejo/doer.git   # install, and run it again to update
agy plugin uninstall wk
```

This changes nothing in Claude Code. Then use `/setup` and `/doer ABC-123` in
agy.

Two capabilities of [the engine contract](lib/engine-contract.md) use their
fallback (`lib/helpers/engine-check gemini` shows them):

- `plan`: agy has no plan mode the model can enter. The planning model writes
  `plan.md`, and a crosscheck or you approve it. Which model wrote it is not
  checked.
- `usage`: Doer cannot read agy's transcripts, so a ticket's cost is `unknown`.

Rules and limits:

- A ticket starts or resumes only on your `agy login` account. An API key,
  another billing login or `useG1Credits` is refused with the reason.
- At the usage limit agy stops. After the reset, run `/doer <ID>`, in a new
  session or in `agy --conversation <id>`. In a resumed conversation make it the
  first message: until it runs, the guards are off and the login is unchecked.
- agy's command sandbox blocks writes to `.git`, so git commands run outside it,
  after you or agy's review approve them.
- The guards run from `hooks.json`. Known gaps: a guard that agy stops at 60
  seconds lets the command through, no guard sees `send_command_input`, and the
  login check does not see a provider passed with `--settings` or a business
  login billed by use.

## Built for the team you work with.

**Nothing internal leaks.** Ticket state lives in `.doer/`, which never
reaches git. Internal labels and debug tags never appear in commits, commit
messages or PR text: every artifact is checked before you see it.

**You stay in charge.** Your approval gates the plan. The on-device check
always asks first. Commits stay local, and pushing is always your call.

**It learns.** Each ticket can leave a lesson, and every future ticket, in any
repo, reads the ones that apply before it plans.

**Your token stays yours.** The Jira token is read from an env var and never
written to disk.

## Nightly dream

Doer can learn from its own runs: every night `lib/helpers/dream.py` reads the day's sessions and closed tickets of your personal Claude profile, tags the problems it finds and publishes a branch `dream/YYYY-MM-DD` with learnings and proposals for you to merge or delete (see [the design](docs/dream.md)). Nothing is installed for you (the scheduler job is yours to add); to schedule it with launchd, save this as `~/Library/LaunchAgents/doer.dream.plist` (use the absolute paths of your Python 3.9 or later and your checkout) and load it:

```xml
<plist version="1.0"><dict>
  <key>Label</key><string>doer.dream</string>
  <key>ProgramArguments</key><array>
    <string>/usr/local/bin/python3</string>
    <string>/path/to/doer/lib/helpers/dream.py</string>
    <string>--repo</string><string>/path/to/doer</string>
  </array>
  <key>EnvironmentVariables</key><dict>
    <key>PATH</key><string>/usr/local/bin:/usr/bin:/bin:/path/to/dir/with/claude</string>
  </dict>
  <key>StartCalendarInterval</key><dict>
    <key>Hour</key><integer>2</integer><key>Minute</key><integer>0</integer>
  </dict>
</dict></plist>
```

Before you enable it, check that the managed policy hooks and commands that apply to your personal profile cannot read the work profile: `--safe-mode` keeps them and the script cannot check. A failed night is recovered by running `dream.py --date YYYY-MM-DD` again before the next scheduled run; after that it can no longer be recovered. `dream.py --dry-run` shows what would be read and writes nothing. `dream.py --intake-out FILE` writes each proposal as a finding for `drvr intake` instead of a branch (add `--branch` for both; with `--dry-run` it prints the findings and writes nothing).

## Working on the plugin

Installed plugins update by version, so a change merged without a new one
reaches nobody. Every change in `skills`, `lib`, `hooks`, `commands`, `hooks.json`,
`.codex-plugin` or `.antigravity-plugin` raises
the version above the one on `origin/main`, in the same commit: a minor for
something new, a patch for a fix, a major when the `metadata.json` schema
breaks. Write it in `.claude-plugin/plugin.json`, `.codex-plugin/plugin.json`,
`.antigravity-plugin/plugin.json`, `skills/doer/SKILL.md`,
`skills/bugfix/SKILL.md`, the last line of this README and a new heading in
`CHANGELOG.md`; never leave text under "Unreleased". The `version` of the other
skills is their own, a release does not touch it. A change only of tests or
docs needs no version and no changelog entry.

Run `git fetch origin`, then the tests. They fail when a version is missing and
say which one comes next:

```bash
bash tests/all.sh
```

It runs every section of the three files at the same time, one per core
(`WK_TEST_JOBS=4 bash tests/all.sh` to use fewer). Each file also runs alone
(`bash tests/hooks.sh`), and so does one section of it
(`bash tests/hooks.sh --list`, then `bash tests/hooks.sh sec_codex`). A new test
goes inside a `sec_*` function and owns its folder, files and ports.

## Learn more

- [Commands in detail](docs/commands.md): setup, the 5 stages of `doer`, the 7
  stages of `bugfix`, `replay` and `protologs`, and the day-to-day commands.
- [Design and state](docs/design.md): where state lives, the design rules, and
  upgrading from 6.x.
- [The nightly dream](docs/dream.md): how Doer learns from its own runs, and
  the privacy rule that keeps model text out of git.
- [Changelog](CHANGELOG.md)

---

<p align="center"><sub>Plugin version 7.44.0. MIT licensed.</sub></p>
