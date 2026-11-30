---------------------------------------------------------------------------------------------------
-- Lightning visuals
--
-- The real damage beams are invisible (see data.lua). Every hit fires a script trigger, and here we
-- draw the bolt with the WePlay Beam Library (beamlib.bolt + beamlib.arcs): a few random corners
-- between the two ends, each span bowed into an arc, drawn as short visual-only beam pieces, with
-- dead-end branches sprouting off the path.
--
-- Each zap keeps a shape (corners, bows, branches) measured relative to its two ends, so it follows
-- them as they move. While the zap lasts it is redrawn at irregular intervals driven by a "mood":
--   frantic: redraws every few ticks with a brand-new shape and fast flicker
--   normal:  medium pace, mostly new shapes, sometimes just a twitch
--   calm:    holds its shape for a while, only twitching it, with slow flicker
-- and the mood changes at random, so a bolt thrashes, settles, then thrashes again.
--
-- What stays here is Tesla-specific: the triggers, finding chain-jump sources, colours, the
-- quality setting and the list of live zaps.
---------------------------------------------------------------------------------------------------

local beamlib = require("__WePlayBeamLib__/beamlib")
local bolt, arcs, V = beamlib.bolt, beamlib.arcs, beamlib.vec

-- Tuning ------------------------------------------------------------------------------------------
-- Path shape (beamlib.bolt.new_shape options)
local SHAPE =
{
  segment_length = 1.6,      -- average distance between corners, in tiles
  jitter = 1,                -- the number of corners varies by up to this much each time
  max_corners = 6,           -- cap on corners per bolt
  swing = 0.3,               -- max sideways offset of a corner, as a fraction of the bolt's length
  max_swing = 2.5,           -- ...but never more than this many tiles
  bow = 0.35,                -- how far an "arc" span bulges, as a fraction of its length
  spread = 2,                -- 1 = corners spread evenly across the swing; 2 = most stay near
                             -- the middle and only a few reach the edge, so there's no hard edge
  swing_scale = {0.4, 1},    -- each new shape rolls its own swing (40-100% of the cap), so
                             -- overlapping bolts don't all share one outline
}
-- How the path is drawn (beamlib.bolt.points options)
local DRAW =
{
  style = "arc",             -- "arc": each span bows out, sharp kinks at corners
                             -- "smooth": one flowing curve through all corners
                             -- "straight": straight lines between corners
  piece_length = 1.25,       -- curves are drawn as straight pieces about this long, in tiles
}

-- Branches: dead-end offshoots (beamlib.bolt branch options)
local BRANCHES =
{
  per_tile = 0.2,            -- average branches per tile of bolt
  max = 5,                   -- cap on branches per bolt
  length = {1.0, 3.5},       -- tiles
  angle = {0.35, 1.25},      -- radians away from the bolt's direction, either side
  sub_chance = 0.35,         -- chance a branch grows a smaller branch of its own
  segment_length = 1.2,      -- average distance between corners on a branch
  swap_chance = 0.3,         -- on a twitch, chance one branch is replaced by a new one
}

-- Timing
local IRREGULAR = true       -- false = redraw every FIXED_INTERVAL ticks with a new shape (v0.3 feel)
local FIXED_INTERVAL = 6
-- interval = random ticks between redraws, reroll = chance of a brand-new shape (otherwise twitch),
-- speed = sprite flicker speed (matches the prototype names from data.lua), weight = how likely
-- the mood is chosen, stay = chance of keeping the mood at each redraw.
local MOODS =
{
  frantic = {interval = {2, 4},  reroll = 0.9,  speed = "fast",   weight = 3, stay = 0.6},
  normal  = {interval = {4, 8},  reroll = 0.65, speed = "normal", weight = 4, stay = 0.6},
  calm    = {interval = {8, 16}, reroll = 0.15, speed = "slow",   weight = 3, stay = 0.5},
}
-- How far a twitch moves things (beamlib.bolt.twitch options).
local TWITCH =
{
  along = 0.04,              -- corner position along the bolt (fraction)
  side = 0.3,                -- corner sideways offset (tiles)
  bow = 0.1,                 -- span bow (fraction of span length)
  angle = 0.2,               -- branch angle (radians)
}

-- Colour and depth
local COLORFUL = true        -- false = every bolt uses the palette's main shade (slot a)
-- How often each of the palette's four shades is picked. Slot a is the white-hot one; keeping it
-- rarer lets the deep colours carry the lightning, with a few white strands whipping through.
-- the palette itself is the "Lightning colors" startup setting (see data.lua).
-- Blended by the "Beam saturation" startup setting: 0 = more white bolts (a 4, b 3, c 2, d 2),
-- 1 = colour leads (a 2, b 3, c 3, d 3).
local SATURATION = settings.startup["wp-tesla-beam-saturation"].value
local HUE_WEIGHTS = {a = 4 - 2 * SATURATION, b = 3, c = 2 + SATURATION, d = 2 + SATURATION}
local DIM_CHANCE = {main = 0.15, jump = 0.6} -- chance a bolt is dim (sits "behind" the bright ones)
local HUE_SHIFT_CHANCE = 0.15 -- on a brand-new shape, chance the bolt also changes hue

-- Zaps
local MAIN_DURATION = 60     -- ticks: shooter -> first target (matches the damage beam)
local JUMP_DURATION = 30     -- ticks: each chain jump (matches the damage beam)
local MAX_JUMP = 9.5         -- tiles: farthest a chain jump can reach (chain range + a margin)
local SHOOTER_OFFSET = {x = 0, y = -1.3} -- bolt leaves from around the character's shoulders
local MAX_ZAPS = 200         -- safety cap on bolts being drawn at once

-- Peak limiter: most of the script cost is creating beam pieces. When a big chain fight would
-- create more than this many pieces in one tick, bolts that are already on screen wait a tick
-- before redrawing (new bolts always draw at once). The lightning flickers anyway, so a bolt
-- that's a tick late is hard to spot, and the spikes flatten out. Set by the visuals preset.
local PIECE_BUDGET = 100

-- Per-suit visual cap: a suit fires once per second per unit, so cost grows with every unit.
-- Past this many shots from the same shooter in one second, the extra shots (and the chain jumps
-- they set off) are drawn light: no branches, longer pieces, calmer redraws, and only some of
-- their chain jumps drawn at all. Damage is untouched; with this many units the screen is already
-- full of lightning, so the extra bolts mostly add cost.
local FULL_UNITS = 8         -- shots per shooter per second drawn in full (map setting, below)
local LIGHT =
{
  draw = {style = "arc", piece_length = 1.5},
  branches = {per_tile = 0},
  jump_chance = 0.5,         -- share of a light shot's chain jumps that get drawn
  moods =
  {
    frantic = {interval = {3, 6},   reroll = 0.9,  speed = "fast",   weight = 3, stay = 0.6},
    normal  = {interval = {6, 10},  reroll = 0.65, speed = "normal", weight = 4, stay = 0.6},
    calm    = {interval = {10, 18}, reroll = 0.15, speed = "slow",   weight = 3, stay = 0.5},
  },
}
local LIGHT_MEMORY = 45      -- ticks an enemy hit by a light bolt passes "light" on to its jumps
-----------------------------------------------------------------------------------------------------

-- Presets for the "Lightning visuals" map setting -------------------------------------------------
-- Quality is the tuning above. Performance draws fewer, longer pieces, no branches, and redraws less
-- often. Each preset lists the values it uses for these settings.
local SETTING = "wp-tesla-lightning-quality"
local PRESETS =
{
  quality =
  {
    segment_length = SHAPE.segment_length,
    max_corners = SHAPE.max_corners,
    piece_length = DRAW.piece_length,
    branches_per_tile = BRANCHES.per_tile,
    piece_budget = 100,
    moods = MOODS
  },
  performance =
  {
    segment_length = 2.0,
    max_corners = 4,
    piece_length = 1.5,
    branches_per_tile = 0,
    piece_budget = 50,
    moods =
    {
      frantic = {interval = {3, 6},   reroll = 0.9,  speed = "fast",   weight = 3, stay = 0.6},
      normal  = {interval = {6, 10},  reroll = 0.65, speed = "normal", weight = 4, stay = 0.6},
      calm    = {interval = {10, 18}, reroll = 0.15, speed = "slow",   weight = 3, stay = 0.5},
    }
  }
}

local function apply_preset()
  local setting = settings.global[SETTING]
  local preset = PRESETS[setting and setting.value or "quality"] or PRESETS.quality
  SHAPE.segment_length = preset.segment_length
  SHAPE.max_corners = preset.max_corners
  DRAW.piece_length = preset.piece_length
  BRANCHES.per_tile = preset.branches_per_tile
  PIECE_BUDGET = preset.piece_budget
  MOODS = preset.moods
  local full = settings.global["wp-tesla-full-units"]
  FULL_UNITS = full and full.value or 8
end
-----------------------------------------------------------------------------------------------------

local on_tick -- defined further down

-- Idle sleep: the per-tick handler only runs while there are bolts to draw or recent hits to
-- forget. It switches itself off when everything is done and back on with the next shot. This
-- only depends on storage, so every multiplayer client agrees on it.
local function update_tick_handler()
  local busy = storage.zaps and (next(storage.zaps) or next(storage.recent or {}))
  script.on_event(defines.events.on_tick, busy and on_tick or nil)
end

local function init_storage()
  storage.zaps = storage.zaps or {}
  storage.recent = storage.recent or {}
  storage.shots = storage.shots or {}        -- shooter unit_number -> ticks of recent shots
  storage.light_units = storage.light_units or {} -- enemy unit_number -> tick its "light" ends
end

-- Current position of one end of a zap. Follows the entity while it's alive, then stays where it
-- last was.
local function end_position(e, entity_key, pos_key, offset)
  local ent = e[entity_key]
  if ent and ent.valid then
    local p = ent.position
    local q = e[pos_key]
    if not q then
      q = {}
      e[pos_key] = q
    end
    q.x, q.y = p.x, p.y
    if offset then q.x, q.y = q.x + offset.x, q.y + offset.y end
  end
  return e[pos_key]
end

-- The hue weights only change with a startup setting, so sort and total them once.
local HUE_NAMES, HUE_TOTAL = {}, 0
for name, weight in pairs(HUE_WEIGHTS) do
  HUE_NAMES[#HUE_NAMES + 1] = name
  HUE_TOTAL = HUE_TOTAL + weight
end
table.sort(HUE_NAMES)

local function pick_hue()
  local r = math.random() * HUE_TOTAL
  for _, name in ipairs(HUE_NAMES) do
    r = r - HUE_WEIGHTS[name]
    if r <= 0 then return name end
  end
  return "a"
end

-- Pieces created so far this tick, for the peak limiter. Reset whenever the tick changes, so it
-- never carries anything across a save or a multiplayer join.
local budget_tick, budget_used = -1, 0
local function budget_left(tick)
  if tick ~= budget_tick then budget_tick, budget_used = tick, 0 end
  return budget_used < PIECE_BUDGET
end

-- Tint part of the prototype names, e.g. "c" or "b-dim".
local function tint_name(zap)
  if not COLORFUL then return "a" end
  return zap.hue .. (zap.dim and "-dim" or "")
end

local function next_step(zap)
  if zap.light then return bolt.next_step(zap, LIGHT.moods) end
  if not IRREGULAR then return {speed = "normal", interval = FIXED_INTERVAL, reroll = true} end
  return bolt.next_step(zap, MOODS)
end

local function draw(zap, tick)
  local surface = game.get_surface(zap.surface)
  if not surface then return false end
  local remaining = zap.expires - tick
  if remaining <= 0 then return false end

  -- Over budget this tick: a bolt that's already been drawn waits a tick (new bolts always draw).
  if zap.shape and not budget_left(tick) then
    zap.next_draw = tick + 1
    return true
  end

  local a = end_position(zap, "source", "source_pos", zap.offset)
  local b = end_position(zap, "target", "target_pos")
  local step = next_step(zap)
  zap.next_draw = tick + step.interval
  if not a or not b or V.dist(a, b) < 0.3 then return true end

  local d = V.dist(a, b)
  if step.reroll or not zap.shape then
    if zap.shape and math.random() < HUE_SHIFT_CHANCE then zap.hue = pick_hue() end
    zap.shape = bolt.new_shape(d, SHAPE)
    zap.branches = bolt.new_branches(d, zap.light and LIGHT.branches or BRANCHES)
  else
    bolt.twitch(zap.shape, TWITCH)
    bolt.twitch_branches(zap.branches, zap.light and LIGHT.branches or BRANCHES, TWITCH)
  end

  -- Prototype names: "wp-tesla-arc-<slot>[-dim]-<speed>" plus -first / -last / -single from the
  -- library, e.g. "wp-tesla-arc-c-dim-fast-first".
  local suffix = "-" .. tint_name(zap) .. "-" .. step.speed
  local duration = math.min(step.interval, remaining)
  local draw_opts = zap.light and LIGHT.draw or DRAW
  local points = bolt.points(a, b, zap.shape, draw_opts)
  arcs.spawn(surface, "wp-tesla-arc" .. suffix, points, duration, MAX_JUMP * 3)
  local pieces = #points - 1
  for _, branch_points in pairs(bolt.branch_paths(points, zap.branches, draw_opts)) do
    arcs.spawn(surface, "wp-tesla-branch" .. suffix, branch_points, duration, MAX_JUMP * 3)
    pieces = pieces + #branch_points - 1
  end
  budget_left(tick)
  budget_used = budget_used + pieces
  return true
end

local function remember_hit(surface_index, pos, tick, light)
  local list = storage.recent[surface_index]
  if not list then
    list = {}
    storage.recent[surface_index] = list
  end
  table.insert(list, {x = pos.x, y = pos.y, tick = tick, light = light or nil})
end

-- Counts this shooter's shots in the last second; true once it's past FULL_UNITS.
local function over_cap(shooter, tick)
  local id = shooter and shooter.valid and shooter.unit_number
  if not id then return false end
  local list = storage.shots[id]
  if not list then
    list = {}
    storage.shots[id] = list
  end
  for i = #list, 1, -1 do
    if tick - list[i] >= 60 then table.remove(list, i) end
  end
  list[#list + 1] = tick
  return #list > FULL_UNITS
end

local function is_light_unit(entity, tick)
  local id = entity and entity.valid and entity.unit_number
  local until_tick = id and storage.light_units[id]
  return until_tick ~= nil and until_tick > tick
end

-- The trigger system doesn't always report the source we'd expect for a chain jump, so if it looks
-- wrong, use the nearest thing the lightning hit in the last moment instead.
local function find_jump_source(event, target_pos, tick)
  local s = event.source_entity
  if s and s.valid and s ~= event.target_entity and s.type ~= "character" then
    local d = V.dist(s.position, target_pos)
    if d > 0.3 and d <= MAX_JUMP then
      return s, {x = s.position.x, y = s.position.y}, is_light_unit(s, tick)
    end
  end
  local best, best_d
  for _, hit in pairs(storage.recent[event.surface_index] or {}) do
    if tick - hit.tick <= 45 then
      local d = V.dist(hit, target_pos)
      if d > 0.3 and d <= MAX_JUMP and (not best_d or d < best_d) then
        best, best_d = hit, d
      end
    end
  end
  if best then return nil, {x = best.x, y = best.y}, best.light end
end

local function add_zap(zap, tick)
  if #storage.zaps >= MAX_ZAPS then return end
  if draw(zap, tick) then
    table.insert(storage.zaps, zap)
  end
end

local function on_script_trigger_effect(event)
  local id = event.effect_id
  if id ~= "wp-tesla-zap" and id ~= "wp-tesla-zap-jump" then return end
  init_storage()
  local tick = event.tick

  local target = event.target_entity
  if target and not target.valid then target = nil end
  local target_pos
  if target then
    target_pos = {x = target.position.x, y = target.position.y}
  elseif event.target_position then
    local p = V.pos(event.target_position)
    target_pos = {x = p.x, y = p.y}
  end
  if not target_pos then return end

  local source, source_pos, offset, duration, light
  if id == "wp-tesla-zap" then
    source = event.source_entity or event.cause_entity
    if source and not source.valid then source = nil end
    light = over_cap(source, tick)
    if source then
      offset = SHOOTER_OFFSET
      local p = source.position
      source_pos = {x = p.x + offset.x, y = p.y + offset.y}
    elseif event.source_position then
      local p = V.pos(event.source_position)
      source_pos = {x = p.x, y = p.y}
    end
    duration = MAIN_DURATION
  else
    source, source_pos, light = find_jump_source(event, target_pos, tick)
    duration = JUMP_DURATION
  end

  remember_hit(event.surface_index, target_pos, tick, light)
  if light and target and target.unit_number then
    storage.light_units[target.unit_number] = tick + LIGHT_MEMORY
  end
  update_tick_handler()
  if not source_pos then return end
  -- A light shot only draws some of its chain jumps.
  if light and id ~= "wp-tesla-zap" and math.random() >= LIGHT.jump_chance then return end

  local kind = id == "wp-tesla-zap" and "main" or "jump"
  add_zap({
    hue = pick_hue(),
    dim = math.random() < DIM_CHANCE[kind],
    surface = event.surface_index,
    source = source,
    source_pos = source_pos,
    offset = offset,
    target = target,
    target_pos = target_pos,
    light = light or nil,
    expires = tick + duration
  }, tick)
end

on_tick = function(event)
  local zaps = storage.zaps
  if not zaps then return end
  local tick = event.tick
  for i = #zaps, 1, -1 do
    local zap = zaps[i]
    if tick >= zap.expires then
      table.remove(zaps, i)
    elseif tick >= zap.next_draw then
      if not draw(zap, tick) then table.remove(zaps, i) end
    end
  end
  -- Forget old hits.
  for surface_index, list in pairs(storage.recent) do
    for i = #list, 1, -1 do
      if tick - list[i].tick > 45 then table.remove(list, i) end
    end
    if #list == 0 then storage.recent[surface_index] = nil end
  end
  -- Forget old shot counts and "light" marks every couple of seconds.
  if tick % 120 == 0 then
    for id, list in pairs(storage.shots or {}) do
      if not list[#list] or tick - list[#list] >= 60 then storage.shots[id] = nil end
    end
    for id, until_tick in pairs(storage.light_units or {}) do
      if until_tick <= tick then storage.light_units[id] = nil end
    end
  end
  if not next(zaps) and not next(storage.recent) then update_tick_handler() end
end

script.on_init(function()
  init_storage()
  apply_preset()
  update_tick_handler()
end)
script.on_load(function()
  apply_preset()
  update_tick_handler()
end)
script.on_configuration_changed(function()
  init_storage()
  storage.zaps = {} -- bolts from an older version may not match the current shape data
  apply_preset()
  update_tick_handler()
end)
script.on_event(defines.events.on_runtime_mod_setting_changed, function(event)
  if event.setting == SETTING or event.setting == "wp-tesla-full-units" then apply_preset() end
end)
script.on_event(defines.events.on_script_trigger_effect, on_script_trigger_effect)
