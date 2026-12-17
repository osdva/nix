-- maki_dispatch: run beads (or free prompts) in their own maki tabs and git
-- worktrees, rerun the repo gate when a tab stops, and let the tabs and the
-- orchestrator message each other in-process (inspired by maki-intercom).
--
-- Tools: dispatch (start | status | clean) and dispatch_message.
-- Command: /dispatch <repo> <bead...> | status | clean <repo> <key> [force].

local core = require("maki_dispatch.core")

local M = {}

local home = maki.uv.os_homedir()
local cfg = {
  profiles = {
    ["deepseek-max"] = { model = "ocgo/deepseek-v4.1-flash", thinking = "max", mode = "build" },
  },
  default_profile = "deepseek-max",
  max_concurrent = 4,
  gate_slots = 1,
  draft_wait_ms = 30000,
  stall_minutes = 120,
  poll_ms = 15000,
  report_delay_ms = 20000,
  gate_timeout_ms = 45 * 60 * 1000,
  worktree_root = home .. "/.local/share/maki-dispatch/worktrees",
  state_file = home .. "/.local/share/maki-dispatch/runs.json",
}

-- runs[key] = { key, repo, repo_name, bead, title, branch, worktree, profile,
--   caller, session, state, started_at, waiting, reply, summary, gate }
-- state: queued | running | gating | done | failed | stalled
local runs = {}
local queue = {}
local pending_reports = {}
local flush_scheduled = false
local msg_counter = math.floor(os.time())
local tab_lock = maki.async.semaphore(1)
local gate_lock

local function now()
  return os.time()
end

-- Status bar: every tab shows a summary of all runs; each worker tab shows
-- its own key and state instead.
local last_status = {}

local function set_segment(opts)
  local sig = maki.json.encode(opts)
  local slot = (opts.session or "*") .. "/" .. opts.id
  if last_status[slot] == sig then
    return
  end
  last_status[slot] = sig
  local a, b = maki.ui.status_segment(opts)
  maki.log.info("maki_dispatch: status " .. slot .. " = " .. tostring(opts.text) .. " -> " .. tostring(a) .. " " .. tostring(b))
end

local function refresh_status()
  local all = {}
  for key, r in pairs(runs) do
    all[key] = { caller = "*", state = r.state, waiting = r.waiting }
  end
  local counts = core.status_counts(all, "*")
  local text = core.status_text(counts)
  if text then
    set_segment({ id = "summary", text = text, style = counts.asking > 0 and "warning" or "status_dim" })
  else
    set_segment({ id = "summary", remove = true })
  end
  for _, r in pairs(runs) do
    if r.session then
      set_segment({ id = "summary", session = r.session, text = "dispatch " .. r.key .. " · " .. r.state })
    end
  end
end

local function save()
  local sok, serr = pcall(refresh_status)
  if not sok then
    maki.log.warn("maki_dispatch: status bar refresh failed: " .. tostring(serr))
  end
  local ok, err = pcall(function()
    maki.fs.mkdir(cfg.state_file:match("^(.*)/[^/]+$"), { parents = true })
    maki.fs.atomic_write(cfg.state_file, maki.json.encode({ runs = runs, queue = queue }))
  end)
  if not ok then
    maki.log.warn("maki_dispatch: save failed: " .. tostring(err))
  end
end

local function load()
  local text = maki.fs.read(cfg.state_file)
  if not text then
    return
  end
  local ok, data = pcall(maki.json.decode, text)
  if ok and type(data) == "table" then
    runs = type(data.runs) == "table" and data.runs or {}
    queue = type(data.queue) == "table" and data.queue or {}
  end
end

local function as_text(v)
  if type(v) == "table" then
    return table.concat(v, "\n")
  end
  return tostring(v or "")
end

local function sh(argv, cwd, timeout_ms)
  local id, err = maki.fn.jobstart(argv, { cwd = cwd, tail = 400 })
  if not id then
    return nil, err
  end
  local res, werr = maki.fn.jobwait(id, timeout_ms or 60000)
  if not res then
    maki.fn.jobstop(id)
    return nil, werr
  end
  return { code = res.exit_code, out = as_text(res.stdout), err = as_text(res.stderr) }
end

local function run_by_session(session_id)
  for _, r in pairs(runs) do
    if r.session == session_id then
      return r
    end
  end
  return nil
end

local function deliver(session_id, text, wake)
  if wake then
    local res, err = maki.session.prompt(text, { session = session_id })
    if res then
      return true
    end
    maki.log.warn("maki_dispatch: prompt failed, falling back to notify: " .. tostring(err))
  end
  return maki.session.notify(text, { session = session_id, wake = wake == true })
end

-- Reports ------------------------------------------------------------------

local function flush_reports()
  local by_caller = {}
  for _, r in ipairs(pending_reports) do
    -- A run resumed before the batch flushed is live again: its stop is stale.
    local live = runs[r.key]
    local stale = live and live.finished_at == nil and r.state ~= live.state
    if not stale then
      by_caller[r.caller] = by_caller[r.caller] or {}
      table.insert(by_caller[r.caller], r)
    end
  end
  pending_reports = {}
  for caller, list in pairs(by_caller) do
    local ok, err = deliver(caller, core.format_report(list), true)
    if not ok then
      maki.log.error("maki_dispatch: report delivery failed: " .. tostring(err))
    end
  end
end

local function queue_report(run)
  table.insert(pending_reports, {
    key = run.key,
    caller = run.caller,
    state = run.state,
    branch = run.branch,
    worktree = run.worktree,
    gate = run.gate,
    git = run.git,
    reply = run.reply,
    summary = run.summary,
  })
  if flush_scheduled then
    return
  end
  flush_scheduled = true
  maki.async.spawn(function()
    maki.async.sleep(cfg.report_delay_ms)
    flush_scheduled = false
    flush_reports()
  end)
end

-- Lifecycle ----------------------------------------------------------------

local pump

local function finish(run, state)
  local msgs = maki.session.messages({ session = run.session })
  run.summary = msgs and core.last_assistant_text(msgs) or ""
  if state == "done" and msgs and core.was_cancelled(msgs) then
    state = "interrupted"
    run.summary = "turn was cancelled (Esc, /reload or restart); resume with dispatch action=resume. Last message: "
      .. run.summary
  end
  if state == "done" or state == "stalled" then
    local ahead = sh({ "git", "-C", run.worktree, "rev-list", "--count", "main..HEAD" }, run.worktree)
    local dirty = sh({ "git", "-C", run.worktree, "status", "--porcelain", "--untracked-files=normal" }, run.worktree)
    run.git = core.git_state(ahead and tonumber(core.trim(ahead.out)), dirty and dirty.out)
  end
  if state == "done" then
    run.state = "gating"
    save()
    local cmd = run.gate_cmd
    if cmd then
      -- Gates are the heavy part (compilers, test runners): one machine-wide
      -- slot by default, so parallel tabs queue here instead of thrashing.
      local permit = gate_lock:acquire()
      local ok, res, err = pcall(sh, cmd, run.worktree, cfg.gate_timeout_ms)
      permit:release()
      if ok and res then
        run.gate = core.gate_summary(cmd, res.code, res.out, res.err)
      else
        run.gate = { status = "failed", text = cmd .. " -> did not finish: " .. tostring(ok and err or res) }
      end
    else
      run.gate = core.gate_summary(nil)
    end
  end
  run.state = state
  run.finished_at = now()
  save()
  queue_report(run)
  pump()
end

local function monitor(run)
  maki.async.spawn(function()
    while run.state == "running" do
      maki.async.sleep(cfg.poll_ms)
      local st = maki.session.read({ session = run.session })
      if not st or st.status == "stored" then
        finish(run, "failed")
        return
      end
      if st.status == "working" then
        if run.waiting then
          run.waiting = false
          save()
        end
      elseif st.status == "needs_input" and not run.flagged_input then
        run.flagged_input = true
        deliver(run.caller, core.format_message(run.key, "status", "input", "tab needs input (permission or question prompt)"), true)
      elseif st.status == "idle" and not run.waiting then
        finish(run, "done")
        return
      end
      if now() - run.started_at > cfg.stall_minutes * 60 then
        finish(run, "stalled")
        return
      end
    end
  end)
end

local function wait_until(pred, tries)
  for _ = 1, tries or 40 do
    if pred() then
      return true
    end
    maki.async.sleep(250)
  end
  return pred()
end

local function cwd_of(session_id)
  local st = maki.session.read({ session = session_id })
  return st and st.cwd
end

-- /cd acts on whichever tab is focused when the command runs, so focus must
-- have landed before it is sent, and the caller's cwd is restored after.
local function cd_focused(session_id, dir)
  if not wait_until(function()
    return maki.session.current() == session_id
  end) then
    return nil, "focus did not reach " .. session_id
  end
  local ok, err = maki.api.run_command("/cd " .. dir)
  if not ok then
    return nil, "/cd: " .. tostring(err)
  end
  if not wait_until(function()
    return cwd_of(session_id) == dir
  end) then
    return nil, "cwd of " .. session_id .. " is " .. tostring(cwd_of(session_id)) .. ", expected " .. dir
  end
  return true
end

-- Opening a tab steals focus for the /cd. Wait while someone is typing in the
-- focused tab, up to draft_wait_ms, so the switch does not land mid-sentence.
local function wait_for_empty_draft()
  local deadline = cfg.draft_wait_ms
  while deadline > 0 do
    local st = maki.ui.input()
    if not st or core.trim(st.text) == "" then
      return
    end
    maki.async.sleep(500)
    deadline = deadline - 500
  end
end

local function open_tab(run)
  local permit = tab_lock:acquire()
  wait_for_empty_draft()
  local caller_cwd = run.caller and cwd_of(run.caller)
  local ok, err = pcall(function()
    local profile = cfg.profiles[run.profile]
    local id, nerr = maki.session.new({
      model = profile.model,
      thinking = profile.thinking,
      mode = profile.mode or "build",
      title = run.key,
      focus = true,
    })
    if not id then
      error("session.new: " .. tostring(nerr))
    end
    run.session = id
    local cd_ok, cd_err = cd_focused(id, run.worktree)
    if not cd_ok then
      error(cd_err)
    end
    local res, perr = maki.session.prompt(run.prompt, { session = id })
    if not res then
      error("prompt: " .. tostring(perr))
    end
  end)
  if run.caller then
    maki.session.focus(run.caller)
    if caller_cwd and cwd_of(run.caller) ~= caller_cwd then
      local rok, rerr = cd_focused(run.caller, caller_cwd)
      if not rok then
        maki.log.warn("maki_dispatch: could not restore caller cwd: " .. tostring(rerr))
      end
    end
  end
  if run.session and cwd_of(run.session) ~= run.worktree then
    ok, err = false, "tab cwd moved to " .. tostring(cwd_of(run.session))
  end
  permit:release()
  if not ok then
    return false, err
  end
  return true
end

local function start(run)
  run.state = "running"
  run.started_at = now()
  save()
  if run.resume_text then
    local text = run.resume_text
    run.resume_text = nil
    local res, err = maki.session.prompt(text, { session = run.session })
    if not res then
      run.summary = "could not resume the tab: " .. tostring(err)
      run.state = "failed"
      run.finished_at = now()
      save()
      queue_report(run)
      return
    end
    save()
    monitor(run)
    return
  end
  local ok, err = open_tab(run)
  if not ok then
    run.summary = "could not open the tab: " .. tostring(err)
    run.state = "failed"
    run.finished_at = now()
    save()
    queue_report(run)
    return
  end
  save()
  monitor(run)
end

pump = function()
  local keys = core.pick_startable(queue, runs, { total = cfg.max_concurrent })
  local picked = {}
  for _, key in ipairs(keys) do
    picked[key] = true
  end
  local rest = {}
  for _, key in ipairs(queue) do
    if not picked[key] and runs[key] and runs[key].state == "queued" then
      rest[#rest + 1] = key
    end
  end
  queue = rest
  for _, key in ipairs(keys) do
    local run = runs[key]
    if run and run.state == "queued" then
      -- Take the slot now, so the next pump counts it before start() runs.
      run.state = "running"
      maki.async.spawn(function()
        start(run)
      end)
    end
  end
  save()
end

-- Preparing a run ------------------------------------------------------------

local function bead_json(repo, id)
  local res, err = sh({ "bd", "show", id, "--json" }, repo)
  if not res or res.code ~= 0 then
    return nil, "bd show " .. id .. ": " .. tostring(err or res.err)
  end
  local ok, data = pcall(maki.json.decode, res.out)
  if not ok then
    return nil, "bd show " .. id .. ": bad json"
  end
  if data[1] then
    data = data[1]
  end
  return data
end

local function ensure_worktree(repo, branch, worktree)
  if maki.fs.metadata(worktree) then
    return true
  end
  maki.fs.mkdir(worktree:match("^(.*)/[^/]+$"), { parents = true })
  local exists = sh({ "git", "-C", repo, "rev-parse", "--verify", "--quiet", "refs/heads/" .. branch }, repo)
  local argv
  if exists and exists.code == 0 then
    argv = { "git", "-C", repo, "worktree", "add", worktree, branch }
  else
    argv = { "git", "-C", repo, "worktree", "add", "-b", branch, worktree, "main" }
  end
  local res, err = sh(argv, repo)
  if not res or res.code ~= 0 then
    return nil, "git worktree add: " .. tostring(err or (res.err .. res.out))
  end
  return true
end

-- spec: { repo, bead?, prompt?, title?, profile?, caller }
local function prepare(spec)
  local repo = spec.repo:gsub("/+$", "")
  if not maki.fs.metadata(repo .. "/.git") then
    return nil, repo .. " is not a git checkout"
  end
  local profile = spec.profile or cfg.default_profile
  if not cfg.profiles[profile] then
    return nil, "unknown profile " .. tostring(profile)
  end
  local repo_name = core.basename(repo)
  local repo_cfg, cerr = core.parse_repo_config(maki.fs.read(repo .. "/" .. core.REPO_CONFIG), maki.json.decode)
  if not repo_cfg then
    return nil, cerr
  end
  local key, title, task
  if spec.bead then
    local bead, err = bead_json(repo, spec.bead)
    if not bead then
      return nil, err
    end
    key, title, task = spec.bead, bead.title, core.bead_task(bead)
  else
    title = spec.title or spec.prompt
    key = "dispatch-" .. os.date("%m%d%H%M%S") .. "-" .. core.slug(title, 16)
    task = spec.prompt
  end
  local existing = runs[key]
  if existing and (existing.state == "queued" or existing.state == "running" or existing.state == "gating") then
    return nil, key .. " is already " .. existing.state
  end
  local branch = core.branch_name(key, title)
  local worktree = core.worktree_path(cfg.worktree_root, repo_name, key)
  local ok, werr = ensure_worktree(repo, branch, worktree)
  if not ok then
    return nil, werr
  end
  if spec.bead then
    sh({ "bd", "update", spec.bead, "--claim", "--json" }, repo)
  end
  local run = {
    key = key,
    repo = repo,
    repo_name = repo_name,
    bead = spec.bead,
    title = title,
    branch = branch,
    worktree = worktree,
    profile = profile,
    caller = spec.caller,
    gate_cmd = repo_cfg.gate,
    max_tabs = repo_cfg.max_tabs,
    state = "queued",
    prompt = core.build_prompt({
      repo = repo,
      worktree = worktree,
      branch = branch,
      key = key,
      task = task,
      brief = repo_cfg.brief,
    }),
  }
  runs[key] = run
  table.insert(queue, key)
  return run
end

local function dispatch_start(input, caller)
  local lines, errors = {}, {}
  local specs = {}
  for _, id in ipairs(input.beads or {}) do
    table.insert(specs, { repo = input.repo, bead = id, profile = input.profile, caller = caller })
  end
  if input.prompt and core.trim(input.prompt) ~= "" then
    table.insert(specs, { repo = input.repo, prompt = input.prompt, title = input.title, profile = input.profile, caller = caller })
  end
  if #specs == 0 then
    return nil, "give beads or prompt"
  end
  for _, spec in ipairs(specs) do
    local run, err = prepare(spec)
    if run then
      table.insert(lines, run.key .. " queued: " .. run.branch .. " @ " .. run.worktree)
    else
      table.insert(errors, tostring(spec.bead or "prompt") .. ": " .. tostring(err))
    end
  end
  save()
  pump()
  local out = table.concat(lines, "\n")
  if #errors > 0 then
    out = out .. (out ~= "" and "\n" or "") .. "errors:\n" .. table.concat(errors, "\n")
  end
  out = out .. "\nReports arrive here when tabs finish; workers reach you with dispatch_message."
  return out, nil, #lines == 0
end

local function dispatch_resume(input)
  local run = runs[input.key]
  if not run or not run.session then
    return nil, "no run with a tab: " .. tostring(input.key)
  end
  if run.state == "running" or run.state == "gating" or run.state == "queued" then
    return nil, run.key .. " is already " .. run.state
  end
  local st = maki.session.read({ session = run.session })
  if not st or st.status == "stored" then
    return nil, run.key .. "'s tab is closed; clean it and dispatch again"
  end
  local text = input.prompt
  if not text or core.trim(text) == "" then
    text = "Continue your task from where you stopped. Remember: workdir=" .. run.worktree .. " on every bash call."
  end
  run.gate, run.reply, run.finished_at, run.flagged_input = nil, nil, nil, nil
  run.resume_text = text
  run.state = "queued"
  table.insert(queue, 1, run.key)
  save()
  pump()
  if run.state == "queued" then
    return run.key .. " queued for resume (repo or total limit reached)"
  end
  return run.key .. " resumed"
end

local function dispatch_retune(input, return_to)
  local run = runs[input.key]
  if not run or not run.session then
    return nil, "no live run " .. tostring(input.key)
  end
  local opts = {}
  if input.profile then
    local profile = cfg.profiles[input.profile]
    if not profile then
      return nil, "unknown profile " .. input.profile
    end
    opts.spec, opts.thinking = profile.model, profile.thinking
    run.profile = input.profile
  end
  if input.model then
    opts.spec = input.model
  end
  if input.thinking then
    opts.thinking = input.thinking
  end
  if not opts.spec and not opts.thinking then
    return nil, "give profile, model or thinking"
  end
  local permit = tab_lock:acquire()
  local state, err
  local ok, perr = pcall(function()
    maki.session.focus(run.session)
    if not wait_until(function()
      return maki.session.current() == run.session
    end) then
      err = "focus did not reach " .. run.session
      return
    end
    state, err = maki.model.set(opts)
  end)
  if return_to then
    maki.session.focus(return_to)
  end
  permit:release()
  if not ok then
    return nil, tostring(perr)
  end
  if not state then
    return nil, "model.set: " .. tostring(err)
  end
  save()
  return run.key .. " now on " .. tostring(state.spec) .. " thinking " .. tostring(state.thinking)
    .. " (applies from its next model call)"
end

local function dispatch_status()
  local rows = {}
  for _, r in pairs(runs) do
    table.insert(rows, r)
  end
  table.sort(rows, function(a, b)
    return (a.started_at or 0) > (b.started_at or 0)
  end)
  if #rows == 0 then
    return "no runs"
  end
  local out = {}
  for _, r in ipairs(rows) do
    local extra = r.waiting and " (waiting for an answer)" or ""
    local gate = r.gate and (" gate=" .. r.gate.status) or ""
    table.insert(out, r.key .. " " .. r.state .. extra .. gate .. " " .. r.branch .. " " .. r.worktree)
  end
  return table.concat(out, "\n")
end

local function dispatch_clean(input)
  local run = runs[input.key]
  if not run then
    return nil, "unknown run " .. tostring(input.key)
  end
  if run.state == "running" or run.state == "gating" or run.state == "queued" then
    return nil, run.key .. " is still " .. run.state
  end
  local ahead = sh({ "git", "-C", run.repo, "log", "--oneline", "main.." .. run.branch }, run.repo)
  if ahead and core.trim(ahead.out) ~= "" and not input.force then
    return nil, run.branch .. " has commits not in main:\n" .. ahead.out .. "\npass force to delete anyway"
  end
  local res = sh({ "git", "-C", run.repo, "worktree", "remove", "--force", run.worktree }, run.repo)
  if not res or res.code ~= 0 then
    return nil, "worktree remove failed: " .. tostring(res and res.err)
  end
  sh({ "git", "-C", run.repo, "branch", "-D", run.branch }, run.repo)
  if run.session then
    pcall(maki.ui.status_segment, { id = "summary", session = run.session, remove = true })
  end
  runs[run.key] = nil
  save()
  return "removed " .. run.worktree .. " and " .. run.branch
end

-- Messaging ------------------------------------------------------------------

local function send_message(sender_session, input)
  local err = core.validate_message(input)
  if err then
    return nil, err
  end
  local mtype = input.type or "task"
  local sender_run = run_by_session(sender_session)
  local from = sender_run and sender_run.key or core.ORCHESTRATOR
  msg_counter = msg_counter + 1
  local id = core.short_id(msg_counter)
  local text = core.format_message(from, mtype, id, input.content, input.reply_to)
  local delivered = {}
  for i, to in ipairs(core.route(from, input.to)) do
    local is_copy = i > 1
    local target
    if to == core.ORCHESTRATOR then
      if not sender_run then
        return nil, "you are the orchestrator; address a dispatch id"
      end
      target = sender_run.caller
      if not is_copy and mtype == "reply" and sender_run.state == "running" then
        sender_run.reply = core.trim(input.content)
        save()
        table.insert(delivered, "orchestrator (held: delivered with the gate result when you stop)")
        target = nil
      elseif not is_copy and mtype == "question" then
        sender_run.waiting = true
        save()
      end
    else
      local run = runs[to]
      if not run or not run.session then
        return nil, "no live run " .. to
      end
      target = run.session
      if run.waiting then
        run.waiting = false
        save()
      end
    end
    if target then
      local wake = (not is_copy) and core.WAKING[mtype] == true
      local ok, derr = deliver(target, text, wake)
      if not ok then
        return nil, "delivery to " .. to .. " failed: " .. tostring(derr)
      end
      table.insert(delivered, to .. (is_copy and " (copy)" or ""))
    end
  end
  return "#" .. id .. " sent to " .. table.concat(delivered, ", ")
end

-- Pin dispatched tabs to their worktree. maki keeps one shell directory per
-- process, which /cd moves for every tab, so relative paths and bash calls
-- without workdir would land in whichever worktree was opened last.
-- read is left out: while any plugin hooks it, code_execution loses open()
-- in every session, the orchestrator's included. Workers use absolute reads.
local PATH_TOOLS = { write = true, edit = true, multiedit = true, edit_lines = true, index = true }
local DIR_TOOLS = { grep = true, glob = true, list = true }

local function pin_input(input, ctx)
  local run = ctx and ctx.session_id and run_by_session(ctx.session_id)
  if not run or type(input) ~= "table" then
    return nil
  end
  local tool = ctx.tool
  if tool == "bash" then
    if input.workdir == nil or input.workdir == "" then
      input.workdir = run.worktree
      return input
    end
    local rewritten = core.pin_path(input.workdir, run.worktree)
    if rewritten ~= input.workdir then
      input.workdir = rewritten
      return input
    end
    return nil
  end
  if PATH_TOOLS[tool] or DIR_TOOLS[tool] then
    local path = input.path
    if (path == nil or path == "") and DIR_TOOLS[tool] then
      input.path = run.worktree
      return input
    end
    local rewritten = core.pin_path(path, run.worktree)
    if rewritten ~= path then
      input.path = rewritten
      return input
    end
  end
  return nil
end

local function register_pins()
  local tools = { "bash" }
  for name in pairs(PATH_TOOLS) do
    tools[#tools + 1] = name
  end
  for name in pairs(DIR_TOOLS) do
    tools[#tools + 1] = name
  end
  for _, name in ipairs(tools) do
    maki.api.set_slot("tool." .. name .. ".input", function(prev, input, ctx)
      local pinned = pin_input(input, ctx)
      return prev(pinned or input, ctx)
    end)
  end
end

-- Registration ---------------------------------------------------------------

local function register()
  maki.api.register_tool({
    name = "dispatch",
    description = [[Run beads or a free prompt in their own maki tabs, each in its own git worktree and branch from local main, on a model profile (default deepseek-max).
- action=start: repo (absolute path of the main checkout) plus beads (ids) and/or prompt. Returns at once; a batched report with each run's reply and gate result arrives in this session when tabs stop.
- action=status: list runs.
- action=clean: remove a finished run's worktree and branch (key; force=true to drop unmerged commits).
- action=resume: prompt a finished, interrupted or stalled run's tab to continue (key; optional prompt) and watch it again.
- action=retune: change a running tab's model and/or thinking (key plus profile, or model and/or thinking); applies from its next model call.
The dispatcher never merges, pushes or closes beads. Message running tabs with dispatch_message.]],
    audiences = { "main" },
    schema = {
      type = "object",
      properties = {
        action = { type = "string", enum = { "start", "status", "clean", "retune", "resume" }, description = "What to do (default start)" },
        thinking = { type = "string", description = "retune: thinking level (off, low, high, max, ...)" },
        model = { type = "string", description = "retune: model spec, e.g. ocgo/deepseek-v4.1-flash" },
        repo = { type = "string", description = "Absolute path of the repository main checkout" },
        beads = { type = "array", items = { type = "string" }, description = "Bead ids to dispatch, one tab each" },
        prompt = { type = "string", description = "Free task prompt for one tab" },
        title = { type = "string", description = "Short title for a free prompt run" },
        profile = { type = "string", description = "Profile name (default deepseek-max)" },
        key = { type = "string", description = "Run key for clean, retune and resume" },
        force = { type = "boolean", description = "clean even with commits not in main" },
      },
    },
    handler = function(input, ctx)
      local action = input.action or "start"
      local caller = ctx:session_id()
      if action == "status" then
        return dispatch_status()
      end
      if action == "retune" then
        local out, err = dispatch_retune(input, caller)
        if err then
          return { llm_output = "error: " .. err, is_error = true }
        end
        return out
      end
      -- start, resume and clean run git, bd and tab switches: validate here,
      -- do the work in a plugin task, and report back as a message.
      local work
      if action == "resume" or action == "clean" then
        if not runs[input.key or ""] then
          return { llm_output = "error: unknown run " .. tostring(input.key), is_error = true }
        end
        work = function()
          if action == "resume" then
            return dispatch_resume(input)
          end
          return dispatch_clean(input)
        end
      else
        if not input.repo or not maki.fs.metadata(input.repo:gsub("/+$", "") .. "/.git") then
          return { llm_output = "error: repo must be the absolute path of a git checkout", is_error = true }
        end
        if #(input.beads or {}) == 0 and core.trim(input.prompt) == "" then
          return { llm_output = "error: give beads or prompt", is_error = true }
        end
        work = function()
          return dispatch_start(input, caller)
        end
      end
      maki.async.spawn(function()
        local ok, out, err, failed = pcall(work)
        local text, is_error
        if not ok then
          text, is_error = "error: " .. tostring(out), true
        elseif err then
          text, is_error = "error: " .. tostring(err), true
        else
          text, is_error = out, failed == true
        end
        msg_counter = msg_counter + 1
        local header_type = is_error and "error" or "status"
        deliver(caller, core.format_message("dispatcher", header_type, core.short_id(msg_counter), action .. ": " .. text), is_error)
      end)
      return action .. " accepted; the result arrives as a [dispatch <- dispatcher] message."
    end,
  })

  maki.api.register_tool({
    name = "dispatch_message",
    description = [[Message between dispatched tabs and their orchestrator, in this maki process.
- to: "orchestrator" or a dispatch id (a bead id such as bv2-ivrq.2).
- type: task (assign work), question (you need a decision: send it, then end your turn and wait), status (short progress note, does not wake the receiver), reply (answer a task; a worker's final reply to the orchestrator is held and delivered with its gate result).
A message between two workers also goes to the orchestrator as a copy.]],
    schema = {
      type = "object",
      properties = {
        to = { type = "string", description = "orchestrator or a dispatch id" },
        type = { type = "string", enum = { "task", "reply", "question", "status" }, description = "Message type (default task)" },
        content = { type = "string", description = "Message body; markdown is fine" },
        reply_to = { type = "string", description = "Message id this answers" },
      },
      required = { "to", "content" },
    },
    handler = function(input, ctx)
      local out, err = send_message(ctx:session_id(), input)
      if err then
        return { llm_output = "error: " .. err, is_error = true }
      end
      return out
    end,
  })

  maki.api.register_command({
    name = "/dispatch",
    description = "Dispatch beads to tabs: /dispatch <repo> <bead...> | status | clean <repo> <key> [force]",
    nargs = "*",
    handler = function(opts)
      local a = opts.fargs or {}
      local out, err
      if a[1] == "status" or #a == 0 then
        out = dispatch_status()
      elseif a[1] == "clean" then
        out, err = dispatch_clean({ key = a[3] or a[2], force = a[4] == "force" or a[3] == "force" })
      else
        local repo = a[1]:gsub("^~", home)
        local beads = {}
        for i = 2, #a do
          beads[#beads + 1] = a[i]
        end
        out, err = dispatch_start({ repo = repo, beads = beads }, maki.session.current())
      end
      maki.ui.flash(err and ("dispatch: " .. err) or "dispatch: done")
      maki.log.info("maki_dispatch: " .. tostring(err or out))
      if out then
        maki.session.notify(out, { session = maki.session.current(), display = "dispatch: " .. out:match("^[^\n]*") })
      end
    end,
  })
end

function M.setup(opts)
  for k, v in pairs(opts or {}) do
    if k == "profiles" then
      for name, value in pairs(v) do
        cfg[k][name] = value
      end
    else
      cfg[k] = v
    end
  end
  gate_lock = maki.async.semaphore(cfg.gate_slots)
  register()
  register_pins()
  maki.async.spawn(function()
    load()
    for _, run in pairs(runs) do
      -- Runs saved before repo configs existed carry no gate or tab limit.
      if run.repo and run.gate_cmd == nil and run.max_tabs == nil then
        local repo_cfg = core.parse_repo_config(maki.fs.read(run.repo .. "/" .. core.REPO_CONFIG), maki.json.decode)
        if repo_cfg then
          run.gate_cmd, run.max_tabs = repo_cfg.gate, repo_cfg.max_tabs
        end
      end
      if run.state == "gating" then
        run.state = "running"
      end
      if run.state == "running" and run.session then
        monitor(run)
      end
    end
    pump()
  end)
end

return M
