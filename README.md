<p align="center"><img src="assets/logo.svg" alt="fleetbox" width="420"></p>

<p align="center"><b>Run a fleet of AI coding agents on one machine, without them crashing it or each other.</b></p>

---

One AI coding agent is easy (Claude Code, Codex, Gemini CLI, Aider, Cursor, anything that runs in a terminal). Six at once on one box is not: two typechecks start together and the
machine freezes, agents edit the same checkout, a test run kills the database, and every PR comes back from review
with the same five comments.

Fleetbox is the setup we run every day for that: a handful of small shell tools plus the rules our agents follow.
No daemon, no server, no account. It is plain bash on top of git worktrees and Linux cgroups.

## What you get

| Tool | What it does |
| --- | --- |
| `ticket` | One git worktree per task (`ticket new fix/login api web`), cut from the right base branch, deps installed. `ticket rm` refuses until everything is pushed. |
| `heavy` | A machine-wide line for big checks (typecheck, build, lint, install). One at a time, oldest first, each in its own memory-capped box. Waits for RAM instead of crashing. |
| `light` | Small test runs (named test files) run up to 3 together whenever no big check is waiting. Stops a run that grows past 4 GB and tells the agent to use `heavy`. |
| `capped` | Starts an agent in its own memory box (`capped claude`), so one runaway session can't starve the rest. |
| `oomwhy` | "Was that a memory kill?" Explains in plain words who was killed and why, so agents stop re-running the same crash. |
| `shots` | Every screenshot a PR needs in one headless run: desktop and phone, light and dark. |
| `rules/AGENTS.md` | The rules our agents follow: scope, correctness, evidence, review once, short reports, memory. |
| `agents/review-*` | Four read-only reviewer agents (correctness, product, architecture, ship) for one blind review of the finished work. |

## The ideas behind it

1. **Every task gets its own worktree.** Agents never share a checkout, and never touch the human's.
2. **Memory is the real limit, so it's managed.** Big checks queue, small ones share, everything is capped, and a
   kill is explained instead of retried.
3. **Show, then ship.** Before and after screenshots or real request output, checked by the human before the PR.
4. **Review once, blind.** Fresh agents that didn't write the code review the finished diff, each through one lens.
   Every finding is fixed with a failing test or disproved. One check of the fixes, then stop.
5. **Memory that only grows.** Each lesson is one note with its reason. Newer rules sit beside old ones; nothing is
   quietly deleted.

## Install

Linux with systemd and cgroups v2 (any recent Ubuntu, Debian or Fedora).

```sh
git clone https://github.com/maskjelly/fleetbox && cd fleetbox
./install.sh            # tools + review agents for your user
./install.sh --system   # optional: machine-wide memory caps and earlyoom (sudo)
```

Then give your agents the rules. Fleetbox works with any agent; only this step differs:

| Agent | Where the rules go |
| --- | --- |
| Claude Code | add `@/path/to/fleetbox/rules/AGENTS.md` to `~/.claude/CLAUDE.md` (the review agents are installed for you) |
| Codex, opencode, others reading `AGENTS.md` | paste `rules/AGENTS.md` into `~/.codex/AGENTS.md` or the repo's `AGENTS.md` |
| Gemini CLI | paste it into `~/.gemini/GEMINI.md` |
| Cursor, Aider, anything else | your tool's rules file; the review agents are plain prompts you can paste |

The tools themselves are plain commands, so any agent (or person) can use them. They don't care about language:
`heavy` takes any command, `light` knows JS/TS, Python, Go, Ruby and Rust test files.

## A day with it

```sh
capped claude                               # each agent in its own memory box
ticket new feat/csv-export api web          # agent: its own worktrees
heavy bun run typecheck                     # agent: waits in line if another big check runs
light bun test src/export.test.ts           # agent: small runs share the machine
shots /reports --out evidence/after         # agent: pictures for the PR
oomwhy                                      # "Killed"? find out why before retrying
ticket rm csv-export                        # after merge
```

## Settings

`~/.config/fleetbox/config` (made by the installer):

```sh
FLEETBOX_WORKSPACE=$HOME/code/my-product    # one repo, or a folder of repo clones
FLEETBOX_BASE_api=origin/staging            # base branch per repo; default is origin's default branch
FLEETBOX_ISOLATED_TESTS=/web/               # folders whose tests share no ports or DBs
```

Per run: `HEAVY_JOB_GB` (default 10) and `HEAVY_RESERVE_GB` (6) for big checks, `LIGHT_MAX_GB` (4) for small ones,
`CAPPED_HIGH` / `CAPPED_MAX` (14G / 16G) for agents.

## Status

We use this daily with 5-6 agents on a 62 GB box. It's shared as is: issues and PRs are welcome, support is best
effort. MIT licensed.
