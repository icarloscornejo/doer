# Doer Work Kit (`wk`)

Claude Code plugin with four work skills: `/wk:doer` (ticket execution, 5 stages), `/wk:bugfix` (bug triage from Jira, fix-or-spike), `/wk:replay` (force a captured network response or internal flag into the app's source to reproduce a bug on device), `/wk:protologs` (temporary runtime debug logs). Plus three config skills: `/wk:setup` (guided), `/wk:locale`, `/wk:jira`.

## Install

```bash
claude plugin marketplace add https://github.com/icarloscornejo/doer.git
claude plugin install wk@wk
claude plugin list
```

Initial setup (locale, per-project Jira config) is in `docs/commands.md` → Setup.

## Repo structure

```
doer/
|- .claude-plugin/{plugin,marketplace}.json
|- .codex-plugin/plugin.json             # the manifest Codex reads (same version; the marketplace file is shared)
|- skills/
|  |- doer/SKILL.md                    # 5-stage orchestrator (lean dispatcher)
|  |  |- stages/                       # per-stage protocols, loaded on demand
|  |  |  |- 01-ac.md 02-plan.md 03-build.md 04-verify.md 05-wrapup.md
|  |  |  |- _resume.md, _commands.md
|  |- bugfix/{SKILL.md, analyze.md, templates/mini-spike.md}
|  |- replay/SKILL.md                  # forces a network response or flag to reproduce a bug on device
|  |- protologs/SKILL.md
|  |- setup/SKILL.md, locale/SKILL.md, jira/SKILL.md   # config skills
|- lib/                                # shared protocols
|  |- principles.md                    # core principles (10)
|  |- narration.md                     # turn boundaries + locale + em-dash rule
|  |- workspace-guard.md               # .doer/ exclusion + per-ticket lock (contract; implemented by helpers/workspace-guard.sh)
|  |- state.md                         # schemas: metadata.json, bugfix.json, layout, required fields
|  |- loop.md                          # doer/reviewer convergence pattern (Stage 3)
|  |- debugging.md                     # no fix without root cause
|  |- helpers/                         # deterministic scripts every skill above calls into, never reimplements
|     |- preferences.sh, jira.sh, metadata.sh, entrypoints.sh, session.sh
|     |- engine.py, engine-check        # which engine runs, its values, and the conformance check (lib/engine-contract.md, lib/engines/*.json)
|     |- vocab-guard.sh, git-checks.sh, git-ops.sh, workspace-guard.sh, stage-checks.sh, lessons.sh, bounded.sh
|     |- plan-model.py                  # which model wrote the plan, from the session transcripts, and keeps an approved plan mode plan (stage-checks.sh plan / plan-model)
|     |- stack-detect.sh                # proposes Rust/Swift/Xcode gate commands (detect), names a missing toolchain (missing)
|     |- mi-snapshot.py                 # inside MI (MI_SESSION_DATA): writes the session data snapshot (stages, question, cost, events, tabs)
|     |- lesson-issue.py                # reports a general lesson as an issue on the Doer repo (prepare/send, stubbed gh in tests)
|     |- dream.py                       # nightly dream, runner half: reads the day, calls claude -p without tools, hands a night to dream_state.py
|     |- dream_state.py                 # nightly dream, state half: merges a night and publishes branch dream/<date> (precheck/apply)
|     |- dream_intake.py                # nightly dream, intake output: proposals as `drvr intake` findings (--intake-out)
|     |- har.py, ac-graph.py            # HAR/Charles helpers; Stage 1 AC-graph (validate/merge/split/render-table)
|     |- shadow-report.py               # shadow scorecard: counts, false PASS/FAIL and the exit criterion over the device tester's shadow records (docs/commands.md)
|     |- regression.py                  # regression set: freeze cases from closed tickets, run them through Doer, report two runs (docs/regression.md, regression/cases/)
|- hooks/                              # PreToolUse guards (see hooks/hooks.json)
|  |- git-commit-no-verify-guard.sh
|  |- protolog-temp-commit-integrity-guard.sh, protolog-revert-conflict-guard.sh
|  |- replay-temp-commit-integrity-guard.sh, replay-revert-conflict-guard.sh
|  |- replay-restore.py                # canonical REPLAY block stripper, shared by the guard and cleanup's fallback
|  |- protolog-restore.py              # canonical PROTOLOG line stripper, same role for the protolog pair
|  |- agy-hook.sh, agy-login.sh        # agy only, wired in ./hooks.json: runs one guard, checks the login
|- hooks.json, .antigravity-plugin/    # what agy reads (lib/engines/gemini.json; same version as the others)
|- lessons/                            # global, cross-project
|- tests/all.sh                        # the full suite: the sections of the three files below in one pool
|- tests/lib/parallel.sh               # the pool; a test goes inside a sec_* function
|- tests/helpers.sh                    # smoke tests for lib/helpers/*
|- tests/hooks.sh                      # smoke tests for the PreToolUse guards + hooks/*-restore.py
|- tests/skills.sh                     # meta-tests for tests/lib/{skill,helper,version}-contract.sh (real repo passes, mutations fail)
|- tests/lib/fake-codex.sh             # fake codex for the engine and guard tests
|- tests/lib/skill-contract.sh         # contract checker for skills/doer/stages/01-ac.md + lib/state.md
|- tests/lib/helper-contract.sh        # contract checker: every helper subcommand is called from somewhere, no leftover raw pattern remains
|- tests/lib/version-contract.sh       # contract checker: a shipped change has a version above origin/main, nothing waits under Unreleased
|- docs/CHANGELOG-archive-6x.md        # archived 1.x-6.x history
|- AGENTS.md, README.md, CHANGELOG.md, LICENSE
```

Personal preference (locale only) lives OUTSIDE the repo at `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/wk/preferences.json`, global across every project. Jira config (base URL + token env var name; the token itself is never stored) is per-project at `./.doer/config.json`, since different repos can point at different Jira instances. The bugfix entry-points map (topic -> investigation files) is also per-project, at `./.doer/entry-points.json`: unlike the global lessons pool, its paths only ever resolve inside this exact checkout.

## For a Claude session that received this repo

- "Install this" → run the ritual above.
- "Help me use it" → read `skills/doer/SKILL.md` (dispatcher; it points at the per-stage files).
- "Add a feature to the plugin" → read `CHANGELOG.md` for the latest version, propose a new SemVer bump with a descriptive slug, and raise it in the same commit, in the files listed in `README.md` (Working on the plugin). There is no migration machinery: if a change breaks the `metadata.json` schema, bump MAJOR (in-flight tickets refuse to resume across MAJORs and say so).

## License

MIT. See `LICENSE`.
