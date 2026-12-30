local Ground = require("evade.ground")
local Shape = require("evade.shape")

local Arena = { rows = {}, wide = false }

local BOSS, RANGE = "BreachClawBoss", 250
local AFTER = 0.08
local IDLE_MS = 300

local KNOWN = {
    flame_lane_warning = { clip = "warning_lane_animate", at = 1.65, skill = "GSDemonClawBossBulletHell", half_width = 10.5 },
    flame_seed_multi = { clip = "drop", at = 5.03, skill = "GSDemonClawBossFlameSeedDonutNuke", radius = 14 },
    flame_seed = { clip = "drop", at = 5.03, skill = "GSDemonClawBossFlameSeedDonutNuke", radius = 14 },
}
local BEAMS = {
    flame_vortex_beam_01 = { aims = 1.39, from = 1.7, till = 6.7, skill = "GSDemonClawBossFireVortex" },
    emerge_01 = { from = 8.9, till = 9.3, skill = "CTS1BossFightStart" },
    melee_ruckus_01 = { from = 4.0, till = 4.9, half_width = 22, skill = "GADemonClawBossMeleeSlamSeedsFwdBlast" },
    phase_two_beam_01 = { from = 2.4, till = 60, half_width = 18, skill = "phase_two_beam" },
}
local STEPS = {
    chasm_special_01 = { { at = 6.02, since = 5.2, kind = "slam", skill = "GADemonClawBossChasmBurst", shape = "circle", radius = 35, ahead = 0 } },
    chasm_special_end_short_01 = { { at = 1.2, kind = "slam", skill = "GADemonClawBossChasmSlam", shape = "circle", radius = 50, ahead = 0 } },
    chasm_special_end_medium_01 = { { at = 1.2, kind = "slam", skill = "GADemonClawBossChasmSlam", shape = "circle", radius = 50, ahead = 39 } },
    melee_ruckus_01 = {
        { at = 6.5, kind = "cone", skill = "GADemonClawBossMeleeSlamSeedsSwordCleave", shape = "sector", radius = 26, arc = 160, seed = -24 },
        { at = 8.41, kind = "slam", skill = "GADemonClawBossMeleeSlamSeedsStabSeed", shape = "circle", radius = 34, seed = 0 },
        { at = 11.12, kind = "beam", skill = "GADemonClawBossMeleeSlamSeedsGroundSlam", shape = "rectangle", length = 133, half_width = 11, seed = -14 },
    },
}
local WIDE = "melee_ruckus_01"
local SOON, TOLD = 3, 0.06
local BEAM_LENGTH, BEAM_WIDTH = 150, 6
Arena.KNOWN = KNOWN

local DEEP = 5
local SIDES = { 0, 5.5, -5.5, 8, -8 }
local ALONG = { 0, 12, -12, 24, -24, 40, -40, 60, -60 }
local RINGS, SPOKES = { 5, 9, 12 }, 16
local FARTHEST, RIM = 20, 2
local EDGE = 10
local APART, REACT = 2.1, 0.55
local at, any = -math.huge, false
local waiting, fallen = nil, {}
local seed, mark = nil, nil

function Arena.reset() at, any, Arena.rows, waiting, fallen, seed, mark, Arena.wide = -math.huge, false, {}, nil, {}, nil, nil, false end

function Arena.place(pos, speed)
    local first, second = nil, nil
    for _, r in ipairs(Arena.rows) do
        if r.kind == "arena" and r.hits_in > 0 then
            if not first or r.hits_in < first.hits_in then first, second = r, first elseif not second or r.hits_in < second.hits_in then second = r end
        end
    end
    if not first then return nil end
    local spots = {}
    local function add(x, y, far) if Ground.free(x, y) then spots[#spots + 1] = { x = x, y = y, far = far } end end
    if first.shape == "gap" then
        local d = first.dir
        local off = (pos.x - first.x) * d.y - (pos.y - first.y) * d.x
        local want = math.clamp(off, DEEP - first.half_width, first.half_width - DEEP)
        for _, a in ipairs(ALONG) do
            local function lane(side, far) add(pos.x - (off - side) * d.y + d.x * a, pos.y + (off - side) * d.x + d.y * a, far) end
            lane(want, 0)
            for _, side in ipairs(SIDES) do lane(side, math.abs(side) > DEEP + 1 and EDGE or 0) end
        end
        if #spots == 0 then spots[1] = { x = pos.x - (off - want) * d.y, y = pos.y + (off - want) * d.x, far = 0 } end
        return { row = first, left = first.hits_in, spots = spots }
    end
    local next_one = second and second.shape == "outside" and second or nil
    local to = next_one or waiting or pos
    local dx, dy = to.x - first.x, to.y - first.y
    local len = math.sqrt(dx * dx + dy * dy)
    local out = math.min(len, DEEP)
    if to ~= pos then
        local secs = next_one and next_one.hits_in - first.hits_in or APART
        local need = len - (secs - REACT) * speed - first.radius + 3
        out = need > FARTHEST and first.radius - RIM or math.clamp(need, 0, first.radius - DEEP)
    end
    local bx, by = first.x, first.y
    if len > 0.5 then bx, by = first.x + dx / len * out, first.y + dy / len * out end
    add(bx, by, 0)
    add(first.x, first.y, out)
    for _, r in ipairs(RINGS) do
        for k = 0, SPOKES - 1 do
            local a = 2 * math.pi * k / SPOKES
            local x, y = first.x + math.cos(a) * r, first.y + math.sin(a) * r
            add(x, y, math.sqrt((x - bx) ^ 2 + (y - by) ^ 2) + (first.radius - r < DEEP - 1 and EDGE or 0))
        end
    end
    if #spots == 0 then spots[1] = { x = bx, y = by, far = 0 } end
    local after = to ~= pos and { x = to.x, y = to.y, left = next_one and next_one.hits_in or first.hits_in + APART } or nil
    return { row = first, left = first.hits_in, spots = spots, after = after }
end

local function steps(t, clip, pos_s, f, pos, out)
    if not mark or mark.clip ~= clip or pos_s < mark.at then mark = { clip = clip, x = t.x, y = t.y } end
    mark.at = pos_s
    for i, h in ipairs(STEPS[clip] or {}) do
        local left = h.at - pos_s
        local from = h.seed and seed or not h.seed and (h.since and t or mark) or nil
        if from and left > TOLD and left <= SOON and pos_s >= (h.since or 0) then
            local far = h.seed or h.ahead
            local r = { id = "step" .. i .. tostring(t.id), kind = h.kind, skill = h.skill, boss = true, rarity = "unique", shape = h.shape, x = from.x + f.x * far, y = from.y + f.y * far, dir = { x = f.x, y = f.y },
                radius = h.radius, arc = h.arc, length = h.length, half_width = h.half_width, hits_in = left, active = false, permanent = false, confidence = "learned" }
            r.hits_player = Shape.depth(r, pos.x, pos.y) >= 0
            out[#out + 1] = r
        end
    end
end

function Arena.look(now, pos)
    if not any and now - at < IDLE_MS then return end
    at = now
    local list = core.object_manager.get_entities({ ao_contains = BOSS, max_distance = RANGE }) or {}
    any = #list > 0
    local out = {}
    waiting, Arena.wide = nil, false
    for _, e in ipairs(list) do
        local name = tostring(e:get_animated_path()):match("([^/]+)%.ao$") or ""
        local k = KNOWN[name]
        local anim = k and e:get_animation()
        if k and k.radius then
            local id = e:get_id()
            if name == "flame_seed" and anim and anim.name == k.clip then seed = e:get_position() or seed end
            if anim and anim.name == k.clip then fallen[id] = true
            elseif not fallen[id] and (not waiting or id < waiting.id) then
                local p = e:get_position()
                if p then waiting = { id = id, x = p.x, y = p.y } end
            end
        end
        if anim and anim.name and anim.name ~= "predrop" and (not k.clip or anim.name == k.clip) and anim.position_s and anim.position_s < k.at + AFTER then
            local p, f = e:get_position(), e:get_facing()
            if p and (f or k.radius) then
                local r = { id = "arena" .. tostring(e:get_id()), kind = "arena", skill = k.skill, boss = true, rarity = "unique", x = p.x, y = p.y, hits_in = math.max(0, k.at - anim.position_s), active = false, permanent = false, confidence = "learned" }
                if k.radius then r.shape, r.radius = "outside", k.radius else r.shape, r.half_width, r.dir = "gap", k.half_width, { x = f.x, y = f.y } end
                r.hits_player = Shape.depth(r, pos.x, pos.y) >= 0
                out[#out + 1] = r
            end
        end
    end
    for _, t in ipairs(any and core.combat.get_targets({ range = BEAM_LENGTH, limit = 20 }) or {}) do
        local anim = t.rarity == "unique" and t.entity:get_animation()
        local clip, secs = anim and anim.name, anim and anim.position_s
        local f = clip and secs and (BEAMS[clip] or STEPS[clip]) and tostring(t.entity:get_path()):find("DemonClawBoss", 1, true) and t.entity:get_facing() or nil
        if f and clip == WIDE then Arena.wide = true end
        if f then steps(t, clip, secs, f, pos, out) end
        local b = f and BEAMS[clip]
        if b and secs < b.till then
            local start = math.max(0, b.from - secs)
            local r = { id = "beam" .. tostring(t.id), kind = "ground", skill = b.skill, boss = true, rarity = "unique", shape = "rectangle", x = t.x, y = t.y, dir = { x = f.x, y = f.y }, length = BEAM_LENGTH, half_width = b.half_width or BEAM_WIDTH,
                hits_in = start, lasts = b.till - math.max(secs, b.from), active = start == 0, permanent = false, confidence = "learned", aiming = b.aims ~= nil and secs < b.aims }
            r.hits_player = Shape.depth(r, pos.x, pos.y) >= 0
            out[#out + 1] = r
        end
    end
    Arena.rows = out
end

return Arena
