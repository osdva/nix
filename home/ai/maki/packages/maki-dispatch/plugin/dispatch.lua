-- maki-dispatch entry file. Gates are the command each repo (by basename)
-- runs in a worktree when a dispatched tab stops.
require("maki_dispatch.plugin").setup({
  gates = {
    baratorama_v2 = "nix develop -c just check",
    nix = "cd home/ai/maki/packages/maki-dispatch && luajit tests/core.lua && cd - >/dev/null && nix flake check",
    vps = "nix flake check",
  },
})
