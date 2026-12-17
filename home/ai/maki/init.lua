-- Global maki config, linked to ~/.config/maki/init.lua by home/ai/maki.nix.
-- Plugins live in ./lua/<name>.lua and load with require("<name>").

-- Start every session in YOLO mode (no permission prompts; deny rules still
-- apply).
-- A bash call that hits its timeout moves to the background instead of being
-- killed; its result arrives as a message.
maki.setup({
  always_yolo = true,
  plugins = {
    bash = { background_on_timeout = true },
  },
})

-- Claude subscription provider.
maki.pack.add({
  { src = "https://github.com/bzzimmy/maki-claude", version = "main" },
})

-- `$` in the chat input autocompletes skill names.
require("skill_mention")
