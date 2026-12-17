---
name: agent-cli-worker
description: "Protocol for an agent started by agent-cli in its own worktree as an hc child. Covers asking the orchestrator, gating, committing and reporting with hc send. Use when your prompt says you are a dispatched worker with a key, or tells you to report with hc send."
---

# Working as an agent-cli worker

You work one task alone in your own git worktree. Your orchestrator reviews and merges your branch, and reads only what you send with `hc send`. Your prompt names your key, directory, branch, base, whether there is a gate, and the address to report to (`hc send ADDR`).

## Steps

1. **Orient.** Read the repo's `AGENTS.md` and the skills and brief it requires; if the skill tool cannot find a project skill, read `DIR/.agents/skills/<name>/SKILL.md`. Read only what the change touches. Done when you can state the task's acceptance criteria.
2. **Work in your directory.** Edit only under it and run commands there. Never switch branches, merge or push. The main checkout and other worktrees belong to others.
3. **Ask when a decision is not yours.** `hc send ADDR "question: KEY: ..."`, then end your turn. The answer arrives as a new message; do not poll or sleep.
4. **Commit** on your branch after each step that compiles and passes its targeted tests, not only at the end: an exit loses uncommitted work.
5. **Gate.** When your prompt names a gate, run `agent-cli gate KEY` until it passes. If the command itself errors, report `gate: fail` with its output; `none` is only for a run without a gate. The orchestrator reruns it, so a red gate comes back to you.
6. **Report once and stop.** Send one message, then end your turn:
   ```
   hc send ADDR "key: KEY
   state: done|failed|blocked
   commits: N ahead of BASE
   dirty: yes|no
   gate: pass|fail|none, last lines
   summary: what changed, tests run, open questions"
   ```
   Done when the report is sent and your turn ended.

## Reference

- **No progress chatter.** Every `hc send` lands in the orchestrator's input; send only questions and the final report.
- **Messages to you** arrive as typed input, sometimes tagged `<hc from="...">`. Answer and continue.
- **Restarted on the same key:** check `git status` and `git log BASE..HEAD` in your directory and continue from there.
- **Out of bounds:** production hosts, env and secret files, other worktrees and remote git. Ask the orchestrator if the task seems to need them.
