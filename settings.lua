data:extend({
  {
    -- Map setting: the lightning is drawn with real entities, so every player must use the same one.
    type = "string-setting",
    name = "wp-tesla-lightning-quality",
    setting_type = "runtime-global",
    default_value = "quality",
    allowed_values = {"quality", "performance"},
    order = "a"
  },
  {
    -- Startup setting: picks which palette's sprites and tints are built. Only the chosen palette
    -- is loaded. Factorio syncs startup settings in multiplayer; changing it needs a restart.
    type = "string-setting",
    name = "wp-tesla-lightning-colors",
    setting_type = "startup",
    default_value = "classic",
    allowed_values = {"classic", "plasma", "toxic", "solar", "crimson", "white"},
    order = "b"
  },
  {
    -- Startup setting: 0 = soft look (pale glows, more white bolts), 1 = deep look (saturated glows,
    -- colour leads). In between blends the two exactly by drawing both, each at its share.
    type = "double-setting",
    name = "wp-tesla-beam-saturation",
    setting_type = "startup",
    default_value = 0.5,
    minimum_value = 0,
    maximum_value = 1,
    order = "c"
  },
  {
    -- Map setting: how many units per suit are drawn in full each second. Shots past this are drawn
    -- light (no branches, fewer chain-jump bolts). Damage is never affected.
    type = "int-setting",
    name = "wp-tesla-full-units",
    setting_type = "runtime-global",
    default_value = 8,
    minimum_value = 1,
    maximum_value = 100,
    order = "d"
  }
})
