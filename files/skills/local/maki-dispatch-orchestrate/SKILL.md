---
name: maki-dispatch-orchestrate
description: Orchestrate parallel coding agents in maki with the dispatch tool: plan waves of beads, start tabs, answer their questions, read reports, review, merge and clean worktrees. Use when delegating beads or tasks to several agents, or when a "[dispatch report]" or "[dispatch <- ...]" message arrives.
---

# Orchestrating with maki-dispatch

You are the orchestrator. Each dispatched run is a maki tab with its own git worktree and branch from local `main`, on a profile (default `deepseek-max`: `ocgo/deepseek-v4.1-flash`, thinking max). Workers commit on their branch; you review, merge and close beads. The plugin never merges, pushes or closes beads.

## Steps

1. **Plan the wave.** Run `bd ready` in the repo. Pick beads that are unblocked and touch separate areas; one bead per tab. Runs beyond the limits wait in the queue. Done when every bead in the wave has acceptance criteria a worker can check alone.
2. **Start.** `dispatch` with `action=start`, `repo` = absolute path of the main checkout, `beads` = ids (or `prompt` + `title` for a repo without beads). The call returns at once; a `[dispatch <- dispatcher · status]` message lists the queued keys (an `error` one wakes you). The plugin claims each bead. Done when every key is queued.
3. **Wait.** End your turn. Questions and reports wake you; status notes wait for your next turn. Every wait of your own that can pass ~30 s (CI, deploy, a build, the gate on `main`) runs as `bash` with `background=true`, e.g. `gh run watch ID --exit-status`; then end your turn. A `sleep` loop in the foreground blocks the whole session.
4. **Answer.** A `[dispatch <- KEY · question #ID]` message blocks that worker until you answer: `dispatch_message` with `to=KEY`, `type=reply`, `reply_to=ID`. Done when every open question has a reply.
5. **Read the report.** One `[dispatch report]` batches the runs that stopped. The `gate:` line is the plugin's own run of the repo gate in the worktree; trust it over the worker's claim. The `git:` line counts commits on the branch and uncommitted paths: a WARNING there means the gate passed on work the branch does not hold, so commit it (or send it back) before merging. Done when each run is classified by state:
   - `done` + gate passed + reply: go to review.
   - `done` + gate failed: send the failure back with `dispatch_message type=task`, or `resume` with a prompt naming it.
   - `interrupted`: the turn was cancelled (`/reload`, Esc, restart). `dispatch action=resume key=KEY`.
   - `stalled` / `failed`: open the tab or read the summary, then `resume` with guidance or `clean` and redispatch.
6. **Review.** Read `git -C WORKTREE diff main...BRANCH` against the bead's acceptance. Done when every acceptance line is met by code and a test, or sent back.
7. **Merge and close.** Merge the branch into local `main` per the repo's policy, run the repo gate on `main` (parallel branches can conflict in generated files), then `bd close`. Push only when the user asked.
8. **Clean.** `dispatch action=clean key=KEY`. It refuses a branch with commits not in `main`; `force=true` drops them. Then plan the next wave from `bd ready`.

## Reference

- **status**: `dispatch action=status` lists every run with state, gate and worktree.
- **retune**: `dispatch action=retune key=KEY` with `profile`, or `model` and/or `thinking`. Applies from the tab's next model call. Use it to raise effort on a struggling run or drop it for mechanical work.
- **resume**: works on any stopped run whose tab is still open; optional `prompt` replaces the default "continue". When the limits are full the run queues and resumes when a slot frees.
- **Repo config** lives in each repo's `.agents/dispatch.json`: `gate` (command run in the worktree when a tab stops), `max_tabs` (that repo's tab limit) and `brief` (a repo-relative brief the worker follows), all optional. A repo without it runs with no gate and the report says so: add the file rather than guessing a gate. It is read when a run is prepared.
- **Machine limits** live in the package entry file `home/ai/maki/packages/maki-dispatch/plugin/dispatch.lua` in `~/dev/nix`: `max_concurrent` tabs across repos and `gate_slots` gates at once. A run waiting for the gate slot shows as gating.
- **Messaging a worker**: `dispatch_message to=KEY type=task` assigns extra work and wakes it; `type=status` informs without waking. Worker-to-worker messages reach you as copies.
- **Reload cancels every tab and kills your background tasks.** Before asking the user for `/reload` or a restart, list the running tabs and your background tasks that would stop, and get a yes. Afterwards `resume` each `interrupted` run and restart the waits. Prefer plugin or config changes between waves.
- **Worktrees** live in `~/.local/share/maki-dispatch/worktrees/<repo>/<key>`; state in `~/.local/share/maki-dispatch/runs.json`, which survives reloads.
- **Shared shell directory.** maki has one process-wide shell directory that `/cd` moves. The plugin pins each tab's `bash` workdir and relative write, edit, search and list paths to its worktree (not `read`), but your own bash calls should pass `workdir` too.
- **Focus.** Opening a tab switches focus briefly for its `/cd`; the plugin waits up to 30 s while the focused input holds a draft.
- **Tabs run in YOLO.** Keep production access, secrets and deploys out of worker tasks; do those yourself.
