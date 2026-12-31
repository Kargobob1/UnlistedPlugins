local Needs = require("orb.needs")
local Skills = require("orb.skills")

local Ways = {}

local LINES = 12
local CORPSE_REACH = 25
local CURSOR_REACH = 12
local WAIT_MS, WAIT_MAX_MS = 2000, 15000
local MOUSE = { [1] = true, [2] = true, [4] = true, [5] = true, [6] = true }
local TEXT = { enemy = "on the enemy", ground = "on the ground", me = "on yourself", corpse = "on a corpse", cursor = "at the cursor" }

local states = {}

Ways.taken = nil

function Ways.state(of)
    states[of] = states[of] or { good = false, missed = 0, tries = 0, lines = 0, rounds = 0 }
    return states[of]
end

local function point_of(entity)
    local p = entity:get_world_position()
    return p and { x = p.x, y = p.y, z = p.z }
end

local function corpse_near(target)
    local ok, list = pcall(core.combat.get_corpses, { max_distance = target.distance + CORPSE_REACH, limit = 64 })
    local best, best_d = nil, CORPSE_REACH
    for _, e in ipairs(ok and list or {}) do
        local p = e:get_position()
        if p then
            local d = math.sqrt((p.x - target.x) ^ 2 + (p.y - target.y) ^ 2)
            if d < best_d then best, best_d = e, d end
        end
    end
    return best
end

function Ways.aims(row, on, target, me)
    local kinds = row.target_types
    local free = kinds == nil or #kinds == 0
    local function fits(...)
        if free then return true end
        for _, kind in ipairs({ ... }) do
            if table.find(kinds, kind) then return true end
        end
        return false
    end
    local out, rest = {}, {}
    local function add(name, ok, at)
        if at then table.insert(ok and out or rest, { name = name, at = at }) end
    end
    local on_self, on_ground = fits("ANYWHERE_SELF_TARGET"), fits("TARGETABLE_GROUND", "WALKABLE_GROUND")
    local cursor = nil
    if on == "cursor" then
        local c = core.input.get_cursor_world()
        cursor = c and { x = c.x, y = c.y, z = c.z }
        add("cursor", on_ground, cursor)
        if on_ground then return out end
    end
    if on == "me" then
        add("me", on_self, "self")
        if not on_self or free then add("ground", on_ground, point_of(me)) end
        if #out > 0 then return out end
    end
    if target then
        if not free and fits("CORPSE") and not fits("ENEMY") then
            local corpse = corpse_near(target)
            if not corpse then return {}, "no corpse near" end
            return { { name = "corpse", at = corpse } }
        end
        local entity, ground = target.entity, point_of(target.entity)
        if on == "ground" then
            add("ground", on_ground, ground)
            add("enemy", fits("ENEMY"), entity)
        else
            add("enemy", fits("ENEMY"), entity)
            add("ground", on_ground, ground)
            if on_ground and not fits("ENEMY") then add("enemy", true, entity) end
        end
    end
    if on ~= "me" and not free then add("me", on_self, "self") end
    return #out > 0 and out or rest
end

local function free_key(id, target, on_self)
    local input = core.input.get_state()
    if not input.game_focused or input.ui_open then return nil end
    if not on_self and target then
        local c = core.input.get_cursor_world()
        local g = c and c.grid
        if not g or math.sqrt((g.x - target.x) ^ 2 + (g.y - target.y) ^ 2) > CURSOR_REACH + (target.size or 0) then return nil end
    end
    for _, k in ipairs(Skills.keys(id)) do
        local combined = k.name and k.name:find("%a%s*%+%s*%S") ~= nil
        if not MOUSE[k.vk] and not combined and not core.input.is_key_down(k.vk) and not (Ways.taken and Ways.taken(k.vk)) then return k end
    end
    return nil
end

function Ways.list(id, key, aims, quick)
    local out = {}
    for n, k in ipairs(quick and Skills.instances(id, key) or { key }) do
        for m, aim in ipairs(aims) do
            if quick and not Ways.state(id)["no" .. k] then out[#out + 1] = { name = "instant " .. aim.name .. k, kind = "instant", key = k, aim = aim.at, me = aim.name == "me", text = "an instant skill " .. TEXT[aim.name] } end
            if not quick then out[#out + 1] = { name = "press " .. aim.name .. k, kind = "press", key = k, aim = aim.at, me = aim.name == "me", text = "a skill " .. TEXT[aim.name] } end
        end
        if quick and aims[1] then out[#out + 1] = { name = "press" .. k, kind = "press", key = k, aim = aims[1].at, me = aims[1].name == "me", text = "a skill press" } end
        if n == 1 then out[#out + 1] = { name = "key", kind = "key", key = k, me = aims[1] ~= nil and aims[1].name == "me", text = "its key" } end
    end
    return out
end

function Ways.choose(id, of, list, target, blind)
    local s, from = Ways.state(of), 1
    for n, way in ipairs(list) do
        if way.name == s.way then from = n end
    end
    blind = blind and not s.good and s.tries >= #list
    for step = 0, #list - 1 do
        local way = list[(from - 1 + step) % #list + 1]
        if way.kind == "key" or blind then
            local k = free_key(id, target, way.me or blind)
            if k then return { name = "key", kind = "key", key = way.key, vk = k.vk, aim = way.aim, me = way.me, text = "its key " .. tostring(k.name or k.vk) } end
        end
        if way.kind ~= "key" then return way end
    end
    return nil
end

local function describe(id, key)
    local parts = {}
    for _, k in ipairs(Skills.instances(id, key)) do
        parts[#parts + 1] = "skill " .. k .. (k == key and " (chosen)" or "") .. " instant " .. Needs.stat(k, "skill_is_instant")
    end
    for _, k in ipairs(Skills.keys(id)) do parts[#parts + 1] = "key " .. tostring(k.name or k.vk) end
    local row = Skills.row(key)
    if row and row.target_types then parts[#parts + 1] = "targets " .. table.concat(row.target_types, " ") end
    local me, word = core.object_manager.get_local_player(), id:match("^%a+") or id
    for _, b in ipairs(me and me:get_buffs() or {}) do
        if b.name and b.name:find(word, 1, true) or b.name == "invocation_skill_ready" then parts[#parts + 1] = b.name .. " " .. tostring(b.charges) .. " of skill " .. tostring(b.skill_key) end
    end
    core.log("ExOrb: " .. Skills.name(id) .. ": " .. table.concat(parts, ", "))
end

function Ways.worked(id, of, way, ms)
    local s = Ways.state(of)
    if not s.good and (s.lines > 0 or way.kind ~= "press") then core.log("ExOrb: " .. Skills.name(id) .. " goes off as " .. way.text .. " (after " .. math.floor(ms) .. " ms)") end
    s.text = way.text
    s.way, s.good, s.missed, s.lines, s.rounds, s.tries = way.name, true, 0, 0, 0, s.tries + 1
end

function Ways.failed(id, of, way, list, why, first, later)
    local s = Ways.state(of)
    s.tries += 1
    s.missed += 1
    if s.good and (not later or s.missed < later) then return end
    if not s.good and s.missed < first then return end
    s.good, s.missed = false, 0
    local at = 0
    for n, w in ipairs(list) do
        if w.name == way.name then at = n end
    end
    s.way = #list > 0 and list[at % #list + 1].name or nil
    if at >= #list then s.rounds += 1 end
    if s.lines == 0 then describe(id, way.key) end
    s.lines += 1
    if s.lines <= LINES then
        core.log("ExOrb: " .. Skills.name(id) .. " did not go off as " .. way.text .. ": " .. why .. (#list > 1 and ". Trying another way" or ""))
    end
end

function Ways.pause(of)
    local s = states[of]
    if not s or s.good or s.rounds == 0 then return nil end
    return math.min(WAIT_MAX_MS, WAIT_MS * 2 ^ (s.rounds - 1))
end

function Ways.found()
    local out = {}
    for of, s in pairs(states) do
        if s.good and s.text then out[#out + 1] = Skills.name(of:match("^[^#]+")) .. ": " .. s.text end
    end
    table.sort(out)
    return out
end

function Ways.hopeless()
    local out = {}
    for of, s in pairs(states) do
        if s.rounds > 0 and not s.good and not s.blind then out[#out + 1] = Skills.name(of:match("^[^#]+")) end
    end
    table.sort(out)
    return out
end

function Ways.forget()
    for of, s in pairs(states) do
        if not s.quick then states[of] = nil end
    end
end

return Ways
