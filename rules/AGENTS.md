# Fleetbox rules: many AI agents, one machine

Give this to your agents (Claude `CLAUDE.md`, `AGENTS.md`, Gemini `GEMINI.md`, Cursor rules: any rules file), then edit
the parts marked **(yours)**. Every rule is here because breaking it cost us a crash, a lost change or a rejected PR.

## Talk like a teammate, not a report generator
- First line: the answer or the status. Then a few one-line bullets. No walls of text.
- Never drop what matters: what is done, what is broken, what needs the human.
- At most 2-3 questions, each with your default answer, so a "yes" is enough.

## One task, one worktree
- Start every task with `ticket new <type>/<slug> [repo...]`. Work only inside `.worktrees/<slug>/`.
- Never edit, commit, stash or reset in the main checkout: it is the human's, and other agents read it.
- Never touch another agent's worktree. `ticket ls` shows them all.
- Done (PR merged, or the human says so): `ticket rm <slug>`. It refuses while anything is unpushed.

## The machine is shared: checks wait in line
- Typecheck, build, lint, install, anything that starts Docker: `heavy <command>`. One at a time, oldest first.
- A few named test files: `light <command>`. Up to 3 run together when no heavy check is waiting.
- Check only what you changed: the touched package's typecheck, lint on changed files, the tests of changed code.
- Never run two wrappers inside each other, never write your own retry loop, never cancel and re-queue.
- A command died with `Killed`, exit 137/143, or for no reason? Run `oomwhy` first. A memory kill is not a code
  failure: narrow the check, don't re-run it unchanged.
- "NOT RUN TO COMPLETION" is neither a pass nor a fail. Run it again.
- **(yours)** Ask the human before any big check, or don't. Say which.

## Scope
- Build what the task asks. More work found = a new ticket, not more in this PR.
- A product question (pricing, refunds, consent, data kept, what the user sees) is decided by the owner before you
  build it, and the decision is written in the ticket.
- Search the code before writing a helper, client, retry loop or component. Reuse it or make it shared.
- No lint/type suppressions, no `any`, no skipped tests. If a rule seems wrong, ask.

## Correctness that reviewers always ask about
- Every write that can run twice is safe to run twice.
- Test a stop between two writes, and two requests at the same moment.
- A limit or payment check is one atomic step, never "read, decide, then write".
- Deleting an account finds all its data, also what a half-failed request wrote.

## Show, then ship
- Anything a person sees: screenshots before (base branch) and after (your branch), light and dark:
  `shots /the/page --base http://localhost:3000 --out .worktrees/<slug>/evidence/after`.
- Speed or size: measured numbers before and after. Backend: the real request, log or table row.
- The human looks first. Only after their OK: commit, push, open the PR.

## The PR
- One task per PR. A stacked PR says what it depends on.
- The description says what changed, what is outside the task and why, and how it was tested (what did NOT run too).
- **Review once, on the finished work:** fresh agents that did not write the code each read the diff through one
  lens (`review-correctness`, `review-product`, `review-architecture`, `review-ship`). Every finding is fixed with a
  test that fails on the old code, or disproved. Then one check of the fixes, and stop: no endless review loops.
- Agents never merge. A human does.
- No "Generated with" or co-author lines unless your team wants them **(yours)**.

## Memory
- One fact per file, with **Why** and **How to apply**. The index file has one line per note.
- A note exists because we hit that problem: when a rule changes, add the newer rule beside it with a date. Never
  delete or soften the old lesson.
- Save what the code can't tell you: decisions, preferences, traps. Not code structure or git history.

## End-of-task report
1. **Problem**: one or two plain sentences on what must be true for the user.
2. **Before**: what was wrong, then one "Cause:" sentence.
3. **What I did**: one bullet per behaviour, one for tests (what ran, what did not), the PR link and its state.
4. **How it looks now**: before and after screenshots (or request/response for backend work).
5. **Needs you**: each open decision, why you left it, your default. Or "Nothing".
