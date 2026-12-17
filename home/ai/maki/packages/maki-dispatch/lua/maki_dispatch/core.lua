-- Pure helpers for maki_dispatch: names, prompts, messages, reports.
-- No `maki` calls here, so tests run under plain luajit.

local M = {}

M.TYPES = { task = true, reply = true, question = true, status = true }
M.WAKING = { task = true, reply = true, question = true }
M.ORCHESTRATOR = "orchestrator"

function M.trim(s)
  return (tostring(s or ""):match("^%s*(.-)%s*$"))
end

function M.slug(s, max)
  local out = tostring(s or ""):lower()
  out = out:gsub("[^%w]+", "-")
  out = out:gsub("^%-+", "")
  out = out:gsub("%-+$", "")
  max = max or 40
  if #out > max then
    out = out:sub(1, max)
    out = out:gsub("%-+$", "")
  end
  if out == "" then
    out = "task"
  end
  return out
end

function M.branch_name(key, title)
  return key .. "-" .. M.slug(title, 32)
end

function M.worktree_path(root, repo_name, key)
  local safe = tostring(key):gsub("[^%w%._-]", "-")
  return root .. "/" .. repo_name .. "/" .. safe
end

function M.basename(path)
  local p = tostring(path or ""):gsub("/+$", "")
  return p:match("([^/]+)$") or p
end

local function section(lines, title, body)
  body = M.trim(body)
  if body ~= "" then
    lines[#lines + 1] = ""
    lines[#lines + 1] = title .. ":"
    lines[#lines + 1] = body
  end
end

function M.bead_task(bead)
  local lines = { "Bead " .. bead.id .. ": " .. M.trim(bead.title) }
  section(lines, "Description", bead.description)
  section(lines, "Design", bead.design)
  section(lines, "Acceptance", bead.acceptance_criteria)
  section(lines, "Notes", bead.notes)
  return table.concat(lines, "\n")
end

-- opts: repo, worktree, branch, key, task (string), brief (repo-relative path or nil)
function M.build_prompt(opts)
  local lines = {
    "You are a dispatched coding agent. You work alone in your own git worktree; an orchestrator session reviews and merges your work.",
    "",
    "Worktree (your working directory): " .. opts.worktree,
    "Branch: " .. opts.branch .. " (from local main)",
    "Main checkout (never edit it): " .. opts.repo,
    "Your dispatch id: " .. opts.key,
    "",
    "Load the maki-dispatch-worker skill first: it is your protocol with the orchestrator.",
    "",
    "Rules:",
    "- The shell's default directory is shared with other tabs and may be another worktree: pass workdir=" .. opts.worktree .. " on every bash call and use absolute paths under the worktree for every file tool.",
    "- Edit files only inside the worktree. Do not push, merge into main, delete branches, or close or update beads: the orchestrator does that.",
    "- Do not ssh to production hosts and do not read env or secret files (.env, /etc/*.env, sops secrets).",
    "- First read AGENTS.md (and the AGENTS.md of the area you touch) and follow its work rules; load every skill it requires with the skill tool.",
  }
  if opts.brief then
    lines[#lines + 1] = "- Follow " .. opts.brief .. "."
  end
  local tail = {
    "- Run the repository quality gate before you finish. The dispatcher reruns it on its own after you stop.",
    "- Commit your work on your branch with a clear message.",
    "- Talk to the orchestrator with the dispatch_message tool (to = \"orchestrator\"). Use type=question when you need a decision you cannot make, then end your turn and wait for the answer. Use type=status for short progress notes. Message a sibling by its dispatch id only when it saves the orchestrator a relay.",
    "- Finish with dispatch_message type=reply to the orchestrator: files changed, tests and gate output, open questions. Then end your turn.",
    "",
    "Task:",
    "",
    opts.task,
  }
  for _, l in ipairs(tail) do
    lines[#lines + 1] = l
  end
  return table.concat(lines, "\n")
end

function M.message_header(from, mtype, id)
  return "[dispatch <- " .. from .. " · " .. mtype .. " #" .. id .. "]"
end

function M.format_message(from, mtype, id, content, reply_to)
  local head = M.message_header(from, mtype, id)
  if reply_to and reply_to ~= "" then
    head = head .. " (re #" .. reply_to .. ")"
  end
  return head .. "\n" .. M.trim(content)
end

-- Returns list of recipients and whether the orchestrator gets a copy.
function M.route(from, to)
  if to == M.ORCHESTRATOR then
    return { M.ORCHESTRATOR }
  end
  if from == M.ORCHESTRATOR then
    return { to }
  end
  return { to, M.ORCHESTRATOR }
end

function M.validate_message(input)
  if type(input.to) ~= "string" or M.trim(input.to) == "" then
    return "to is required"
  end
  local mtype = input.type or "task"
  if not M.TYPES[mtype] then
    return "type must be task, reply, question or status"
  end
  if M.trim(input.content) == "" then
    return "content is required"
  end
  return nil
end

function M.tail_lines(text, n)
  local lines = {}
  for line in (tostring(text or "") .. "\n"):gmatch("(.-)\n") do
    lines[#lines + 1] = line
  end
  while #lines > 0 and M.trim(lines[#lines]) == "" do
    lines[#lines] = nil
  end
  local first = math.max(1, #lines - n + 1)
  local out = {}
  for i = first, #lines do
    out[#out + 1] = lines[i]
  end
  return table.concat(out, "\n")
end

function M.gate_summary(cmd, code, stdout, stderr, max_lines)
  if not cmd then
    return { status = "none", text = "no gate configured: add a \"gate\" to " .. M.REPO_CONFIG .. " in the repo" }
  end
  local status = code == 0 and "passed" or "failed"
  local body = M.tail_lines((stdout or "") .. "\n" .. (stderr or ""), max_lines or 15)
  return { status = status, text = cmd .. " -> " .. status .. " (exit " .. tostring(code) .. ")\n" .. body }
end

local function text_of(content)
  if type(content) == "string" then
    return content
  end
  local parts = {}
  for _, block in ipairs(content or {}) do
    if type(block) == "table" and block.type == "text" and block.text then
      parts[#parts + 1] = block.text
    end
  end
  return table.concat(parts, "\n")
end

function M.last_assistant_text(messages)
  for i = #(messages or {}), 1, -1 do
    local m = messages[i]
    if m.role == "assistant" then
      local t = M.trim(text_of(m.content))
      if t ~= "" then
        return t
      end
    end
  end
  return ""
end

function M.was_cancelled(messages)
  local last = messages and messages[#messages]
  if not last or last.role ~= "user" then
    return false
  end
  return M.trim(text_of(last.content)) == "[Cancelled by user]"
end

-- A relative path, or nil, resolves under the worktree. Absolute and ~ paths
-- are left alone.
function M.pin_path(path, worktree)
  if type(path) ~= "string" or path == "" then
    return path
  end
  local first = path:sub(1, 1)
  if first == "/" or first == "~" then
    return path
  end
  if path == "." then
    return worktree
  end
  return worktree .. "/" .. path:gsub("^%./", "")
end

function M.clip(s, max)
  s = tostring(s or "")
  if #s <= max then
    return s
  end
  return s:sub(1, max) .. "\n[...]"
end

-- run: key, branch, worktree, state, reply, summary, gate
-- Commits on the branch and uncommitted paths in the worktree, with a warning
-- when the gate would run on work the branch does not hold.
function M.git_state(commits, porcelain)
  local dirty = 0
  for line in tostring(porcelain or ""):gmatch("[^\n]+") do
    if M.trim(line) ~= "" then
      dirty = dirty + 1
    end
  end
  local warn
  if commits == 0 then
    warn = "no commits on the branch"
  elseif dirty > 0 then
    warn = dirty .. " uncommitted path(s)"
  end
  if commits == 0 and dirty > 0 then
    warn = warn .. ", " .. dirty .. " uncommitted path(s)"
  end
  return { commits = commits, dirty = dirty, warn = warn }
end

function M.format_report(runs)
  local out = { "[dispatch report] " .. #runs .. " run(s) finished", "" }
  for _, r in ipairs(runs) do
    out[#out + 1] = "## " .. r.key .. " (" .. r.state .. ")"
    out[#out + 1] = "branch: " .. r.branch .. "  worktree: " .. r.worktree
    if r.git then
      local line = "git: " .. tostring(r.git.commits) .. " commit(s), " .. r.git.dirty .. " uncommitted"
      if r.git.warn then
        line = line .. " -- WARNING: " .. r.git.warn .. "; the gate ran on uncommitted work"
      end
      out[#out + 1] = line
    end
    if r.gate then
      out[#out + 1] = "gate: " .. r.gate.text
    end
    local body = r.reply or r.summary
    if body and body ~= "" then
      out[#out + 1] = (r.reply and "reply:" or "last message (no reply sent):")
      out[#out + 1] = M.clip(body, 2000)
    end
    out[#out + 1] = ""
  end
  return table.concat(out, "\n")
end

local OCCUPYING = { running = true, gating = true }

M.REPO_CONFIG = ".agents/dispatch.json"

-- Parses a repo's dispatch.json text. Missing file (nil text) is an empty
-- config. Returns config or nil, error.
function M.parse_repo_config(text, decode)
  if text == nil then
    return {}
  end
  local ok, data = pcall(decode, text)
  if not ok or type(data) ~= "table" then
    return nil, M.REPO_CONFIG .. " is not a JSON object"
  end
  local out = {}
  for key, value in pairs(data) do
    if key == "gate" or key == "brief" then
      if type(value) ~= "string" or M.trim(value) == "" then
        return nil, M.REPO_CONFIG .. ": " .. key .. " must be a non-empty string"
      end
      out[key] = value
    elseif key == "max_tabs" then
      if type(value) ~= "number" or value < 1 or value % 1 ~= 0 then
        return nil, M.REPO_CONFIG .. ": max_tabs must be a positive integer"
      end
      out.max_tabs = value
    else
      return nil, M.REPO_CONFIG .. ": unknown key " .. tostring(key)
    end
  end
  return out
end

-- Queued keys that may start now, in queue order. limits.total caps all
-- repos; each run's max_tabs (from its repo's dispatch.json) caps its repo.
-- Running and gating runs hold a slot; a full repo does not block others.
function M.pick_startable(queue, runs, limits)
  local total, by_repo = 0, {}
  for _, r in pairs(runs) do
    if OCCUPYING[r.state] then
      total = total + 1
      by_repo[r.repo_name] = (by_repo[r.repo_name] or 0) + 1
    end
  end
  local picked = {}
  for _, key in ipairs(queue) do
    local r = runs[key]
    if r and r.state == "queued" then
      local cap = r.max_tabs or limits.total
      local used = by_repo[r.repo_name] or 0
      if total < limits.total and used < cap then
        picked[#picked + 1] = key
        total = total + 1
        by_repo[r.repo_name] = used + 1
      end
    end
  end
  return picked
end

local ACTIVE = { running = true, gating = true, queued = true }

-- Counts one caller's runs for its status bar segment.
function M.status_counts(runs, caller)
  local c = { running = 0, gating = 0, queued = 0, asking = 0, stopped = 0 }
  for _, r in pairs(runs) do
    if r.caller == caller then
      if r.state == "running" and r.waiting then
        c.asking = c.asking + 1
      elseif ACTIVE[r.state] then
        c[r.state] = c[r.state] + 1
      else
        c.stopped = c.stopped + 1
      end
    end
  end
  return c
end

function M.status_text(c)
  local parts = {}
  local order = {
    { "running", "running" },
    { "asking", "asking" },
    { "gating", "gating" },
    { "queued", "queued" },
    { "stopped", "to review" },
  }
  for _, o in ipairs(order) do
    if c[o[1]] > 0 then
      parts[#parts + 1] = c[o[1]] .. " " .. o[2]
    end
  end
  if #parts == 0 then
    return nil
  end
  return "dispatch " .. table.concat(parts, " · ")
end

function M.short_id(n)
  return string.format("%04x", n % 65536)
end

return M
