local item_sounds = require("__base__.prototypes.item_sounds")
local beamdata = require("__WePlayBeamLib__/datalib")

local space_age = mods["space-age"] ~= nil

---------------------------------------------------------------------------------------------------
-- Attack effects
--
-- Damage and the visuals are split:
--   * The chain and the damage beams are real prototypes, so damage, jumps and research bonuses
--     work exactly like any other weapon. The damage beams are invisible.
--   * Each hit also fires a script trigger. control.lua then draws the lightning with the WePlay
--     Beam Library: a jagged path of short visual-only beam pieces from waypoint to waypoint, with
--     dead-end branches sprouting off it, redrawn at irregular intervals while the zap lasts.
---------------------------------------------------------------------------------------------------
-- Lightning colours: a startup setting picks one palette. Each palette has its own sprite set
-- (white-hot core, palette-coloured glow) in graphics/entity/<palette>/, and only the chosen one
-- is loaded, so the other palettes cost nothing but download size.
local palette = settings.startup["wp-tesla-lightning-colors"].value
local gfx = "__WePlayTeslaEquipment__/graphics/entity/" .. palette .. "/"

-- Beam saturation (startup setting, 0 to 1): blends between the soft look (0, pale glows, more
-- white bolts: graphics/entity/<palette>/soft/) and the deep look (1, saturated glows with a dark
-- aura: graphics/entity/<palette>/). Lightning is drawn with additive light, so drawing the soft
-- sprite at (1 - s) brightness under the deep one at s brightness is an exact blend of the two.
-- At exactly 0 or 1 only one set is loaded and drawn; in between, each part draws two layers.
local saturation = settings.startup["wp-tesla-beam-saturation"].value
local looks = {}
if saturation < 1 then table.insert(looks, {folder = gfx .. "soft/", weight = 1 - saturation, deep = false}) end
if saturation > 0 then table.insert(looks, {folder = gfx, weight = saturation, deep = true}) end
local sfx = "__WePlayTeslaEquipment__/sound/"

-- Every animation in one beam must have the same number of frames.
-- Frame k of every body variation enters and exits at the same height, so the segments always
-- join up while the bolt jumps around from frame to frame. The two end pieces join the body at
-- that height and pinch to dead centre at the waypoints, so neighbouring path pieces connect.
local beam_frames = 8
local beam_height = 128
local body_width, end_width = 64, 32

-- Main bolt and branch (dead-end offshoot) sprite sets.
local sprite_sets =
{
  beam = {variations = 6, prefix = "wp-tesla-beam-"},
  branch = {variations = 4, prefix = "wp-tesla-branch-"}
}

-- Every visual beam comes in three animation speeds (frames advanced per tick). control.lua picks
-- one each time it redraws a bolt, so the flicker speeds up and slows down instead of ticking
-- along like a flip book. 0.1 = a new frame every 10 ticks, 0.4 = one every 2.5 ticks.
local speeds = {slow = 0.1, normal = 0.2, fast = 0.4}

-- If the path pieces visibly fail to meet at their corners, the head/tail ends are the other way
-- round from what we assumed: flip this.
local swap_beam_ends = false

-- Bolt colours. Each palette has four hue slots (a to d). Every visual beam exists in every slot,
-- bright and dim; bolts pick one each (control.lua: white slot a less often than the colours),
-- so the lightning is carried by deep, saturated shades and only a few strands go white. Overlapping
-- bolts mix shades instead of all adding up to the same flat colour, and dim bolts sit "behind"
-- bright ones for depth. Tinting reuses the same sprite sheets (no extra VRAM).
-- Shades of the deep look (beam saturation 1).
local palette_tints =
{
  classic = -- white, ice, electric blue, violet
  {
    a = {r = 1.0,  g = 1.0,  b = 1.0},
    b = {r = 0.55, g = 0.88, b = 1.0},
    c = {r = 0.25, g = 0.45, b = 1.0},
    d = {r = 0.5,  g = 0.3,  b = 1.0},
  },
  plasma = -- white, pink, magenta, violet
  {
    a = {r = 1.0,  g = 1.0,  b = 1.0},
    b = {r = 1.0,  g = 0.55, b = 0.9},
    c = {r = 0.85, g = 0.25, b = 1.0},
    d = {r = 0.55, g = 0.25, b = 1.0},
  },
  toxic = -- white, lime, green, teal
  {
    a = {r = 1.0,  g = 1.0,  b = 1.0},
    b = {r = 0.7,  g = 1.0,  b = 0.3},
    c = {r = 0.25, g = 0.95, b = 0.3},
    d = {r = 0.2,  g = 0.9,  b = 0.7},
  },
  solar = -- white, gold, orange, amber
  {
    a = {r = 1.0,  g = 1.0,  b = 1.0},
    b = {r = 1.0,  g = 0.85, b = 0.4},
    c = {r = 1.0,  g = 0.55, b = 0.15},
    d = {r = 1.0,  g = 0.7,  b = 0.1},
  },
  crimson = -- white, light red, deep red, orange-red
  {
    a = {r = 1.0,  g = 1.0,  b = 1.0},
    b = {r = 1.0,  g = 0.45, b = 0.35},
    c = {r = 0.9,  g = 0.12, b = 0.1},
    d = {r = 1.0,  g = 0.35, b = 0.12},
  },
  white = -- white, cool white, steel, warm white
  {
    a = {r = 1.0,  g = 1.0,  b = 1.0},
    b = {r = 0.92, g = 0.95, b = 1.0},
    c = {r = 0.78, g = 0.8,  b = 0.88},
    d = {r = 1.0,  g = 0.95, b = 0.86},
  },
}
-- Shades of the soft look (beam saturation 0): paler, as in 0.6.0.
local soft_tints =
{
  classic = -- white, ice, electric blue, violet
  {
    a = {r = 1.0,  g = 1.0,  b = 1.0},
    b = {r = 0.65, g = 0.95, b = 1.0},
    c = {r = 0.45, g = 0.62, b = 1.0},
    d = {r = 0.78, g = 0.55, b = 1.0},
  },
  plasma = -- white, pink, magenta, violet
  {
    a = {r = 1.0,  g = 1.0,  b = 1.0},
    b = {r = 1.0,  g = 0.7,  b = 0.95},
    c = {r = 0.95, g = 0.5,  b = 1.0},
    d = {r = 0.7,  g = 0.5,  b = 1.0},
  },
  toxic = -- white, lime, green, teal
  {
    a = {r = 1.0,  g = 1.0,  b = 1.0},
    b = {r = 0.85, g = 1.0,  b = 0.5},
    c = {r = 0.5,  g = 1.0,  b = 0.6},
    d = {r = 0.5,  g = 1.0,  b = 0.85},
  },
  solar = -- white, gold, orange, amber
  {
    a = {r = 1.0,  g = 1.0,  b = 1.0},
    b = {r = 1.0,  g = 0.9,  b = 0.55},
    c = {r = 1.0,  g = 0.7,  b = 0.4},
    d = {r = 1.0,  g = 0.8,  b = 0.3},
  },
  crimson = -- white, light red, deep red, orange-red
  {
    a = {r = 1.0,  g = 1.0,  b = 1.0},
    b = {r = 1.0,  g = 0.55, b = 0.48},
    c = {r = 1.0,  g = 0.32, b = 0.28},
    d = {r = 1.0,  g = 0.48, b = 0.25},
  },
  white = -- white, cool white, steel, warm white
  {
    a = {r = 1.0,  g = 1.0,  b = 1.0},
    b = {r = 0.95, g = 0.97, b = 1.0},
    c = {r = 0.85, g = 0.88, b = 0.95},
    d = {r = 1.0,  g = 0.97, b = 0.92},
  },
}

local dim_strength = 0.5 -- dim versions are this bright

-- Sounds -------------------------------------------------------------------------------------------
-- Procedurally generated (tools/make_discharge.py): no samples or recordings.
-- Fire: a strike, then the low end drops out and charges back up in steps, so the next shot (one
-- 60-tick cooldown later) strikes right at the peak. Jump: a short burst at each chain target.
-- Aggregation caps how many play at once, so a crowd of units roars instead of turning to hiss.
local function variations(name, count, volume)
  local list = {}
  for i = 1, count do
    list[i] = {filename = sfx .. name .. "-" .. i .. ".ogg", volume = volume}
  end
  return list
end

local fire_sound =
{
  variations = variations("tesla-fire", 8, 0.55),
  aggregation = {max_count = 6, remove = true, count_already_playing = true},
}

local jump_sound =
{
  variations = variations("tesla-jump", 8, 0.32),
  aggregation = {max_count = 4, remove = true, count_already_playing = true},
}

-- One part of a beam (head, a body variation, tail, spark): one layer per look in use, each
-- tinted with that look's shade for the slot, scaled by its weight and by the dim strength.
local function animation(file, width, height, y, slot, dim, speed)
  local layers = {}
  for _, look in pairs(looks) do
    local c = (look.deep and palette_tints or soft_tints)[palette][slot]
    local k = look.weight * (dim and dim_strength or 1)
    table.insert(layers,
    {
      filename = look.folder .. file,
      width = width,
      height = height,
      y = y or 0,
      frame_count = beam_frames,
      line_length = beam_frames,
      scale = 0.5,
      animation_speed = speed,
      tint = {r = c.r * k, g = c.g * k, b = c.b * k, a = 1},
      blend_mode = "additive",
      draw_as_glow = true,
      priority = "extra-high"
    })
  end
  if #layers == 1 then return layers[1] end
  return {layers = layers}
end

local function sprite_set(set, slot, dim, speed)
  local info = sprite_sets[set]
  local body = {}
  for row = 0, info.variations - 1 do
    table.insert(body, animation(info.prefix .. "body.png", body_width, beam_height, row * beam_height, slot, dim, speed))
  end
  local head = animation(info.prefix .. "source-end.png", end_width, beam_height, 0, slot, dim, speed)
  local tail = animation(info.prefix .. "target-end.png", end_width, beam_height, 0, slot, dim, speed)
  if swap_beam_ends then head, tail = tail, head end
  return head, body, tail
end

-- Visual-only beam pieces: every shade slot (a-d, bright and dim) and speed, each built by the
-- library in the four path positions (first / middle / last / single), named like
-- "wp-tesla-arc-c-dim-fast-first".
for _, slot in pairs({"a", "b", "c", "d"}) do
  for _, dim in pairs({false, true}) do
    for speed_name, speed in pairs(speeds) do
      local suffix = "-" .. slot .. (dim and "-dim" or "") .. "-" .. speed_name

      -- Main bolt: spark bursts at the shooter (first/single) and the target (last/single).
      local head, body, tail = sprite_set("beam", slot, dim, speed)
      beamdata.make_path_beams{
        name = "wp-tesla-arc" .. suffix,
        head = head,
        body = body,
        tail = tail,
        start = animation("wp-tesla-beam-start.png", 96, 96, 0, slot, dim, speed),
        ending = animation("wp-tesla-beam-ending.png", 96, 96, 0, slot, dim, speed),
      }

      -- Branches: dimmer, thinner sprites, no sparks, and the last piece fades out instead of
      -- pinching.
      local bhead, bbody, btail = sprite_set("branch", slot, dim, speed)
      beamdata.make_path_beams{
        name = "wp-tesla-branch" .. suffix,
        head = bhead,
        body = bbody,
        tail = btail,
        tail_last = animation("wp-tesla-branch-tip.png", end_width, beam_height, 0, slot, dim, speed),
      }
    end
  end
end

local damage_beam =
{
  type = "beam",
  name = "wp-tesla-equipment-beam",
  flags = {"not-on-map"},
  hidden = true,
  width = 0.5,
  damage_interval = 20,
  graphics_set = beamdata.invisible_beam_graphics(),
  action =
  {
    type = "direct",
    action_delivery =
    {
      type = "instant",
      target_effects =
      {
        {type = "damage", damage = {amount = 40, type = "electric"}}
      }
    }
  }
}

local chain =
{
  type = "chain-active-trigger",
  name = "wp-tesla-equipment-chain",
  max_jumps = 6,
  max_range_per_jump = 8,
  jump_delay_ticks = 6,
  fork_chance = 0.25,
  action =
  {
    -- Tell control.lua about the jump first, so it can draw the bolt.
    {
      type = "direct",
      action_delivery =
      {
        type = "instant",
        target_effects =
        {
          {type = "script", effect_id = "wp-tesla-zap-jump"},
          {type = "play-sound", sound = jump_sound, play_on_target_position = true}
        }
      }
    },
    {
      type = "direct",
      action_delivery =
      {
        type = "beam",
        beam = "wp-tesla-equipment-beam",
        max_length = 9,
        duration = 30,
        add_to_shooter = false,
        destroy_with_source_or_target = false
      }
    }
  }
}

data:extend({damage_beam, chain})

-- Tesla weapon research with Space Age, laser weapon research without it.
local ammo_category = space_age and "tesla" or "laser"
local chain_name = "wp-tesla-equipment-chain"
local beam_name = "wp-tesla-equipment-beam"

---------------------------------------------------------------------------------------------------
-- Equipment + item
---------------------------------------------------------------------------------------------------
data:extend({
  {
    type = "active-defense-equipment",
    name = "wp-personal-tesla-defense-equipment",
    sprite =
    {
      filename = "__WePlayTeslaEquipment__/graphics/icon/wp-personal-tesla-equipment.png",
      width = 128,
      height = 128,
      priority = "medium",
      scale = 0.5
    },
    shape =
    {
      width = 2,
      height = 2,
      type = "full"
    },
    energy_source =
    {
      type = "electric",
      usage_priority = "secondary-input",
      buffer_capacity = "1MJ"
    },

    attack_parameters =
    {
      type = "beam",
      cooldown = 60,
      sound = fire_sound,
      range = 20,
      range_mode = "center-to-bounding-box",
      fire_penalty = 0.9,
      damage_modifier = 1.1,
      source_direction_count = 64,
      source_offset = {0, -0.55},
      ammo_category = ammo_category,
      ammo_type =
      {
        energy_consumption = "110kJ",
        action =
        {
          type = "direct",
          action_delivery =
          {
            type = "instant",
            target_effects =
            {
              -- Script first so control.lua knows about this hit before any chain jumps from it
              {type = "script", effect_id = "wp-tesla-zap"},
              -- Chain effect must go before the beam in case the beam kills the target
              {
                type = "nested-result",
                action =
                {
                  type = "direct",
                  action_delivery =
                  {
                    type = "chain",
                    chain = chain_name,
                  }
                }
              },
              {
                type = "nested-result",
                action =
                {
                  type = "direct",
                  action_delivery =
                  {
                    type = "beam",
                    beam = beam_name,
                    max_length = 20,
                    duration = 60,
                    add_to_shooter = false,
                    destroy_with_source_or_target = false,
                    source_offset = {0, -1.55}
                  }
                }
              }
            }
          }
        }
      }
    },

    automatic = true,
    categories = {"armor"}
  },
  {
    type = "item",
    name = "wp-personal-tesla-defense-equipment",
    icon = "__WePlayTeslaEquipment__/graphics/icon/wp-personal-tesla-equipment.png",
    icon_size = 128,
    place_as_equipment_result = "wp-personal-tesla-defense-equipment",
    subgroup = "military-equipment",
    order = "b[active-defense]-z[personal-laser-defense-equipment]",
    inventory_move_sound = item_sounds.turret_inventory_move,
    pick_sound = item_sounds.turret_inventory_pickup,
    drop_sound = item_sounds.turret_inventory_move,
    stack_size = 20,
    weight = 200*kg
  }
})

---------------------------------------------------------------------------------------------------
-- Recipe
---------------------------------------------------------------------------------------------------
local recipe =
{
  type = "recipe",
  name = "wp-personal-tesla-defense-equipment",
  subgroup = "equipment",
  order = "zz",
  energy_required = 20,
  results = {
    {type = "item", name = "wp-personal-tesla-defense-equipment", amount = 1}
  },
  enabled = false
}

if space_age then
  recipe.categories = {"electromagnetics"}
  recipe.ingredients = {
    { type = "item", name = "processing-unit", amount = 1},
    { type = "item", name = "low-density-structure", amount = 2},
    { type = "item", name = "battery", amount = 4},
    { type = "item", name = "superconductor", amount = 1},
    { type = "item", name = "teslagun", amount = 1}
  }
else
  -- No category set: uses the default "crafting" category, so it works in any assembler or by hand.
  recipe.ingredients = {
    { type = "item", name = "processing-unit", amount = 5},
    { type = "item", name = "low-density-structure", amount = 5},
    { type = "item", name = "battery", amount = 10},
    { type = "item", name = "personal-laser-defense-equipment", amount = 1}
  }
end

data:extend({recipe})

---------------------------------------------------------------------------------------------------
-- Technology unlock
---------------------------------------------------------------------------------------------------
local function add_unlock(tech)
  tech.effects = tech.effects or {}
  table.insert(tech.effects, {type = "unlock-recipe", recipe = "wp-personal-tesla-defense-equipment"})
end

local function find_tech_unlocking(recipe_name)
  for _, tech in pairs(data.raw["technology"]) do
    for _, effect in pairs(tech.effects or {}) do
      if effect.type == "unlock-recipe" and effect.recipe == recipe_name then
        return tech
      end
    end
  end
end

local unlock_tech
if space_age then
  unlock_tech = data.raw["technology"]["tesla-weapons"]
end
-- Fallback: whatever tech unlocks personal laser defense (works with overhaul mods that move it)
unlock_tech = unlock_tech or find_tech_unlocking("personal-laser-defense-equipment")

if unlock_tech then
  add_unlock(unlock_tech)
else
  -- No suitable tech found: just make the recipe available from the start
  data.raw["recipe"]["wp-personal-tesla-defense-equipment"].enabled = true
end
