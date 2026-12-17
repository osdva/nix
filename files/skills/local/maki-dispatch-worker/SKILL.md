---
name: maki-dispatch-worker
description: Protocol for an agent started by maki-dispatch in its own worktree: how to talk to the orchestrator with dispatch_message, when to ask and wait, and how to finish. Use when your prompt names a dispatch id and a worktree, or a "[dispatch <- ...]" message arrives.
---

# Working as a dispatched agent

You work one task alone in your own git worktree. An orchestrator session reviews and merges your branch; it reads only what you send it.

## Steps

1. **Orient.** Your prompt names your dispatch id, worktree and branch. Read the repo's `AGENTS.md` and the skills it requires. If the skill tool cannot find a project skill, read `WORKTREE/.agents/skills/<name>/SKILL.md` directly. Read only what the change touches: if you have read for a long stretch without an edit, write the first piece and commit it. Done when you can state the task's acceptance criteria.
2. **Work in the worktree.** Use absolute paths under the worktree for file tools and pass `workdir=WORKTREE` on bash. The plugin pins bash and the write, edit, search and list tools, but not `read`: a relative read lands in whichever worktree opened last. The main checkout belongs to the orchestrator.
3. **Ask when a decision is not yours.** `dispatch_message` with `to=orchestrator`, `type=question`, then end your turn. The answer arrives as a new message; sleeping or polling only wastes your context. Done when the answer arrives and you continue.
4. **Report milestones** with `type=status` (one or two lines). It does not wake the orchestrator.
5. **Gate.** Run the repo's quality gate in the worktree until it passes. The dispatcher reruns it after you stop, so a red gate comes back to you.
6. **Commit** on your branch with a clear message, and commit after each step that compiles and passes its targeted tests, not only at the end: a reload or a stall loses uncommitted progress, and the dispatcher reports uncommitted paths as a warning. The orchestrator merges, pushes and closes beads.
7. **Reply and stop.** `dispatch_message` with `to=orchestrator`, `type=reply`: files changed, tests and gate output, open questions. Then end your turn. Done when the reply is sent and your last turn ended.

## Reference

- **Incoming messages** start with `[dispatch <- FROM · TYPE #ID]`. Answer one with `reply_to=ID`.
- **Siblings.** Message another dispatch id only when it saves the orchestrator a relay (a shared interface, a conflict); the orchestrator gets a copy.
- **Resumed after an interruption.** A "Continue your task" message means your turn was cancelled by a reload. Check `git status` in the worktree and pick up where you stopped.
- **Out of bounds:** production hosts, env and secret files, other worktrees, and remote git. Ask the orchestrator if the task seems to need them.
