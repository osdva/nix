-- maki-dispatch entry file. Gates are the command each repo (by basename)
-- runs in a worktree when a dispatched tab stops.
require("maki_dispatch.plugin").setup({
  -- Tabs across all repos, tabs per repo, and gates running at once on this
  -- machine. baratorama_v2's gate (mix test + vitest) saturates the CPU.
  max_concurrent = 4,
  repo_limits = { baratorama_v2 = 3 },
  gate_slots = 1,
  gates = {
    baratorama_v2 = "nix develop -c just check",
    nix = "cd home/ai/maki/packages/maki-dispatch && luajit tests/core.lua && cd - >/dev/null && nix flake check",
    vps = "nix flake check",
  },
})
