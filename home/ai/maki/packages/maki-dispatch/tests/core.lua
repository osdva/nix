-- luajit tests/core.lua (from the package root)
package.path = "lua/?.lua;" .. package.path
local core = require("maki_dispatch.core")

local failures = 0
local function case(name, fn)
  local ok, err = pcall(fn)
  if not ok then
    failures = failures + 1
    print("FAIL " .. name .. ": " .. tostring(err))
  end
end
local function eq(a, b)
  if a ~= b then
    error(("expected %q, got %q"):format(tostring(b), tostring(a)), 2)
  end
end
local function has(s, sub)
  if not tostring(s):find(sub, 1, true) then
    error(("%q not found in:\n%s"):format(sub, tostring(s)), 2)
  end
end

case("slug", function()
  eq(core.slug("Admin MCP tool get_offer_coverage per Store!"), "admin-mcp-tool-get-offer-coverage-per-st")
  eq(core.slug("  ---  "), "task")
  eq(core.slug("Read-only Postgres role", 12), "read-only-po")
end)

case("names", function()
  eq(core.branch_name("bv2-ivrq.2", "Admin MCP tool"), "bv2-ivrq.2-admin-mcp-tool")
  eq(core.worktree_path("/w", "baratorama_v2", "bv2-ivrq.2"), "/w/baratorama_v2/bv2-ivrq.2")
  eq(core.worktree_path("/w", "r", "a/b c"), "/w/r/a-b-c")
  eq(core.basename("/home/x/dev/nix/"), "nix")
end)

case("bead task skips empty sections", function()
  local t = core.bead_task({ id = "x-1", title = " T ", description = "D", design = "", acceptance_criteria = "A" })
  has(t, "Bead x-1: T")
  has(t, "Description:\nD")
  has(t, "Acceptance:\nA")
  eq(t:find("Design:", 1, true), nil)
end)

case("prompt", function()
  local p = core.build_prompt({ repo = "/r", worktree = "/w", branch = "b", key = "k", task = "DO IT", brief = ".agents/briefs/worktree-agent.md" })
  has(p, "Worktree (your working directory): /w")
  has(p, "worktree-agent.md")
  has(p, "dispatch_message")
  has(p, "maki-dispatch-worker skill")
  has(p, "pass workdir=/w on every bash call")
  eq(p:sub(-5), "DO IT")
  local q = core.build_prompt({ repo = "/r", worktree = "/w", branch = "b", key = "k", task = "x" })
  eq(q:find("worktree-agent.md", 1, true), nil)
end)

case("routing", function()
  local r = core.route("bv2-1", "orchestrator")
  eq(#r, 1)
  eq(r[1], "orchestrator")
  r = core.route("orchestrator", "bv2-1")
  eq(#r, 1)
  r = core.route("bv2-1", "bv2-2")
  eq(#r, 2)
  eq(r[2], "orchestrator")
end)

case("validate", function()
  eq(core.validate_message({ to = "", content = "x" }), "to is required")
  eq(core.validate_message({ to = "a", type = "nope", content = "x" }), "type must be task, reply, question or status")
  eq(core.validate_message({ to = "a", content = " " }), "content is required")
  eq(core.validate_message({ to = "a", content = "x" }), nil)
  eq(core.WAKING.status, nil)
  eq(core.WAKING.question, true)
end)

case("message format", function()
  local m = core.format_message("bv2-1", "reply", "00ff", " hi ", "a31f")
  eq(m, "[dispatch <- bv2-1 · reply #00ff] (re #a31f)\nhi")
end)

case("gate summary", function()
  eq(core.gate_summary(nil).status, "none")
  local g = core.gate_summary("just check", 0, "a\nb\nc\n", "", 2)
  eq(g.status, "passed")
  has(g.text, "just check -> passed (exit 0)\nb\nc")
  eq(core.gate_summary("x", 2, "", "boom").status, "failed")
end)

case("last assistant text", function()
  local msgs = {
    { role = "user", content = { { type = "text", text = "go" } } },
    { role = "assistant", content = { { type = "text", text = "done here" } } },
    { role = "assistant", content = { { type = "tool_use", name = "bash" } } },
  }
  eq(core.last_assistant_text(msgs), "done here")
  eq(core.last_assistant_text({}), "")
end)

case("pin path", function()
  eq(core.pin_path("apps/x.ex", "/w"), "/w/apps/x.ex")
  eq(core.pin_path("./a", "/w"), "/w/a")
  eq(core.pin_path(".", "/w"), "/w")
  eq(core.pin_path("/abs", "/w"), "/abs")
  eq(core.pin_path("~/x", "/w"), "~/x")
  eq(core.pin_path(nil, "/w"), nil)
end)

case("cancelled", function()
  eq(core.was_cancelled({ { role = "user", content = { { type = "text", text = "[Cancelled by user]" } } } }), true)
  eq(core.was_cancelled({ { role = "assistant", content = { { type = "text", text = "done" } } } }), false)
  eq(core.was_cancelled({}), false)
end)

case("report", function()
  local r = core.format_report({
    { key = "k1", state = "done", branch = "b1", worktree = "/w1", gate = { text = "g ok" }, reply = "R" },
    { key = "k2", state = "stalled", branch = "b2", worktree = "/w2", summary = "S" },
  })
  has(r, "2 run(s) finished")
  has(r, "## k1 (done)")
  has(r, "gate: g ok")
  has(r, "reply:\nR")
  has(r, "last message (no reply sent):\nS")
end)

case("status", function()
  local runs = {
    a = { caller = "o", state = "running" },
    b = { caller = "o", state = "running", waiting = true },
    c = { caller = "o", state = "queued" },
    d = { caller = "o", state = "done" },
    e = { caller = "other", state = "running" },
  }
  local c = core.status_counts(runs, "o")
  eq(c.running, 1)
  eq(c.asking, 1)
  eq(c.stopped, 1)
  eq(core.status_text(c), "dispatch 1 running · 1 asking · 1 queued · 1 to review")
  eq(core.status_text(core.status_counts({}, "o")), nil)
end)

case("git state", function()
  local g = core.git_state(0, " M a.ex\n?? b.ex\n")
  eq(g.dirty, 2)
  eq(g.warn, "no commits on the branch, 2 uncommitted path(s)")
  eq(core.git_state(3, "").warn, nil)
  eq(core.git_state(1, " M x\n").warn, "1 uncommitted path(s)")
  local r = core.format_report({ { key = "k", state = "done", branch = "b", worktree = "/w", git = g } })
  has(r, "git: 0 commit(s), 2 uncommitted -- WARNING: no commits on the branch")
end)

case("queue limits", function()
  local runs = {
    r1 = { repo_name = "big", state = "running", max_tabs = 2 },
    r2 = { repo_name = "big", state = "gating", max_tabs = 2 },
    q1 = { repo_name = "big", state = "queued", max_tabs = 2 },
    q2 = { repo_name = "small", state = "queued" },
    q3 = { repo_name = "small", state = "queued" },
    d1 = { repo_name = "small", state = "done" },
  }
  local p = core.pick_startable({ "q1", "q2", "q3" }, runs, { total = 4 })
  eq(#p, 2)
  eq(p[1], "q2")
  eq(p[2], "q3")
  p = core.pick_startable({ "q2", "q3" }, runs, { total = 3 })
  eq(#p, 1)
  eq(p[1], "q2")
  eq(#core.pick_startable({ "missing" }, runs, { total = 4 }), 0)
end)

case("repo config", function()
  local decode = function(s)
    return load("return " .. s:gsub('"([%w_]+)":', "%1="):gsub("%[", "{"):gsub("%]", "}"))()
  end
  local c = core.parse_repo_config('{"gate": "just check", "max_tabs": 3, "brief": "b.md"}', decode)
  eq(c.gate, "just check")
  eq(c.max_tabs, 3)
  eq(c.brief, "b.md")
  eq(next(core.parse_repo_config(nil, decode)), nil)
  local _, err = core.parse_repo_config('{"max_tabs": 0}', decode)
  has(err, "max_tabs must be a positive integer")
  _, err = core.parse_repo_config('{"gates": "x"}', decode)
  has(err, "unknown key gates")
  _, err = core.parse_repo_config("nope", decode)
  has(err, "not a JSON object")
end)

if failures > 0 then
  print(failures .. " failure(s)")
  os.exit(1)
end
print("ok")
