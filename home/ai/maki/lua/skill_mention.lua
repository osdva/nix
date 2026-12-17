-- `$name` mentions for skills in the chat input.
--
-- Adds a `$` source to the bundled completion popup, so typing `$` at the
-- start of a word lists the skills maki can load, ranked by fuzzy match on the
-- name, with the description dimmed next to it. A prompt hint tells the model
-- that a `$name` in the message means "load that skill first".

local TTL_SECS = 30
local LIMIT = 50
local FRONTMATTER_LINES = 60

local home = maki.uv.os_homedir()
local GLOBAL_DIRS = {
  home .. "/.config/maki/skills",
  home .. "/.claude/skills",
  home .. "/.config/opencode/skills",
  home .. "/.agents/skills",
}
local PROJECT_SUBDIRS = { ".maki/skills", ".claude/skills", ".opencode/skills", ".agents/skills" }
local BUILTIN = {
  name = "maki-plugin-dev",
  description = "Write or modify maki plugins or init.lua config in Lua.",
}

local function one_line(s)
  return (tostring(s or ""):gsub("%s+", " "):match("^%s*(.-)%s*$"))
end

local function read_meta(dir, fallback)
  local text = maki.fs.read(dir .. "/SKILL.md", { limit = FRONTMATTER_LINES })
  if not text then
    return nil
  end
  local name, desc = fallback, ""
  local fm = text:match("^%-%-%-\r?\n(.-)\r?\n%-%-%-")
  if fm then
    local ok, data = pcall(maki.yaml.decode, fm)
    if ok and type(data) == "table" then
      if type(data.name) == "string" and data.name ~= "" then
        name = data.name
      end
      if type(data.description) == "string" then
        desc = data.description
      end
    else
      name = fm:match("\nname:%s*([^\n]+)") or fm:match("^name:%s*([^\n]+)") or name
      desc = fm:match("description:%s*([^\n]+)") or desc
    end
  end
  return { name = one_line(name), description = one_line(desc) }
end

local function scan(dir, into)
  local entries = maki.fs.dir(dir)
  if not entries then
    return
  end
  for _, e in ipairs(entries) do
    local entry, kind = e[1], e[2]
    if (kind == "directory" or kind == "link") and entry:sub(1, 1) ~= "." then
      local meta = read_meta(dir .. "/" .. entry, entry)
      if meta and meta.name ~= "" then
        into[meta.name] = meta
      end
    end
  end
end

-- Same lookup order as maki's skill tool: later sources win, and project dirs
-- go from the git root down to the cwd so the nearest one wins.
local function project_dirs(cwd)
  local root = maki.fs.root(cwd, ".git")
  local chain = { cwd }
  if root then
    for _, p in ipairs(maki.fs.parents(cwd)) do
      if #p < #root then
        break
      end
      table.insert(chain, p)
    end
  end
  local dirs = {}
  for i = #chain, 1, -1 do
    for _, sub in ipairs(PROJECT_SUBDIRS) do
      table.insert(dirs, chain[i] .. "/" .. sub)
    end
  end
  return dirs
end

local cache = {}

local function skills_for(cwd)
  local now = maki.uv.gettimeofday()
  local hit = cache[cwd]
  if hit and now - hit.at < TTL_SECS then
    return hit
  end
  local by_name = { [BUILTIN.name] = BUILTIN }
  for _, d in ipairs(GLOBAL_DIRS) do
    scan(d, by_name)
  end
  for _, d in ipairs(project_dirs(cwd)) do
    scan(d, by_name)
  end
  local list, names = {}, {}
  for name, meta in pairs(by_name) do
    table.insert(list, meta)
  end
  table.sort(list, function(a, b)
    return a.name < b.name
  end)
  for i, meta in ipairs(list) do
    names[i] = meta.name
  end
  hit = { at = now, list = list, names = names }
  cache[cwd] = hit
  return hit
end

maki.api.set_slot("completion.sources", function(prev, sources)
  table.insert(sources, {
    trigger = "$",
    name = "skills",
    complete = function(query, ctx)
      local skills = skills_for(ctx.cwd or maki.uv.cwd())
      local items = {}
      for _, m in ipairs(maki.text.fuzzy_list(query, skills.names, { limit = LIMIT })) do
        local meta = skills.list[m.index]
        table.insert(items, {
          text = "$" .. meta.name,
          label = meta.description,
          score = LIMIT - #items,
        })
      end
      return items
    end,
  })
  return prev(sources)
end)

maki.api.register_prompt_hint({
  slot = "tool_usage",
  content = "- A `$name` token in the user's message (e.g. `$matt-tdd`) names a skill: "
    .. "load it with the **skill** tool before acting, and follow it.",
})
