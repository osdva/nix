-- maki-dispatch entry file: settings of this machine only. Each repo declares
-- its gate, tab limit and brief in its own .agents/dispatch.json.
require("maki_dispatch.plugin").setup({
  -- Tabs across all repos, and gates running at once on this machine.
  max_concurrent = 4,
  gate_slots = 1,
})
