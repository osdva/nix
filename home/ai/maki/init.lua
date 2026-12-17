-- Global maki config, linked to ~/.config/maki/init.lua by home/ai/maki.nix.
-- Plugins live in ./lua/<name>.lua and load with require("<name>").

-- Start every session in YOLO mode (no permission prompts; deny rules still
-- apply).
maki.setup({
  always_yolo = true,
})

-- Claude subscription provider.
maki.pack.add({
  { src = "https://github.com/bzzimmy/maki-claude", version = "main" },
})

-- `$` in the chat input autocompletes skill names.
require("skill_mention")
