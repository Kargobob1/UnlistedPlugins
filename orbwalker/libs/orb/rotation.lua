local Lang = require("orb.lang")
local Skills = require("orb.skills")

local Rotation = {}

local MEMORY = "rotation_memory"
local KEEP_MS = 120000
local SAMPLE_MS = 4000
local LOG_LENGTH = 40
local BLOCK, TESTS, TEST_AGAIN = 3, 3, 5
local ERROR_PAUSE_MS = 1000
local MELEE_RANGE = 14

local entry = nil
local fights = {}
local last_use = {}
local memory = nil
local last_sent, free_at = -math.huge, nil
local paused_until = -math.huge

Rotation.error = nil
Rotation.far = nil

function Rotation.choose(e)
    if entry and e and entry.file == e.file and entry.version == e.version then
        entry = e
        return
    end
    entry, fights, last_use = e, {}, {}
    Rotation.error, paused_until = nil, -math.huge
end

function Rotation.entry() return entry end

local function normal(id, o)
    return { id = id, range = o.range or 40, on = o.on or "enemy", set = o.set, hold = o.hold }
end

function Rotation.items()
    local def = entry and entry.def
    if not def then return {} end
    if def.skills ~= "bar" then
        if entry.items == nil or entry.items_of ~= def then
            entry.items, entry.items_of = {}, def
            for id, o in pairs(def.skills) do entry.items[id] = normal(id, o) end
        end
        return entry.items
    end
    local out = {}
    for _, skill in ipairs(Skills.bar()) do
        local on_me = Skills.targets(skill.id, "ANYWHERE_SELF_TARGET") and not skill.is.CrossbowAmmoSkill
        local hold = skill.is.Channel and 1.5 or nil
        out[skill.id] = { id = skill.id, on = on_me and "me" or "enemy", range = skill.is.Melee and MELEE_RANGE or Rotation.far(), hold = hold }
    end
    return out
end

function Rotation.longest()
    local far = 0
    for _, item in pairs(Rotation.items()) do
        if item.on ~= "me" and Skills.has(item.id) then far = math.max(far, item.range) end
    end
    return far > 0 and far or 40
end

function Rotation.missing()
    local out = {}
    local def = entry and entry.def
    if not def or def.skills == "bar" or not Skills.known() then return out end
    for id in pairs(def.skills) do
        if not Skills.has(id) then out[#out + 1] = id end
    end
    table.sort(out)
    return out
end

local function fight_of(row, now)
    local f = fights[row.id]
    if not f then
        f = { first = now, casts = {}, log = {}, loss = {}, n = {}, memo = {} }
        fights[row.id] = f
    end
    f.seen = now
    f.life = row.health_percent or f.life
    return f
end

local function add_buffs(t, entity)
    local map = nil
    local function get(name)
        if not map then
            map = {}
            for _, b in ipairs(entity:get_buffs() or {}) do
                local left, stacks = tonumber(b.time_left) or 0, tonumber(b.charges) or 0
                local old = map[b.name]
                if old then
                    old.count += 1
                    old.left, old.stacks = math.max(old.left, left), math.max(old.stacks, stacks)
                else
                    map[b.name] = { left = left, stacks = stacks, count = 1 }
                end
            end
        end
        return map[name]
    end
    t.buff = function(name) return get(name) ~= nil end
    t.buff_left = function(name)
        local b = get(name)
        return b and b.left or 0
    end
    t.stacks = function(name)
        local b = get(name)
        return b and math.max(b.stacks, b.count) or 0
    end
end

local function percent(pool)
    if not pool or not pool.max or pool.max <= 0 then return 100 end
    return pool.current / pool.max * 100
end

local function make_me(player, vitals, walks, now)
    local items = Rotation.items()
    local me = {
        life = percent(vitals and vitals.life), mana = percent(vitals and vitals.mana), shield = vitals and vitals.energy_shield and (vitals.energy_shield.max or 0) > 0 and percent(vitals.energy_shield) or 0,
        idle = (now - last_sent) / 1000, free = (now - (free_at or now)) / 1000, walks = walks,
    }
    add_buffs(me, player)
    me.has = function(id) return Skills.has(id) end
    me.ready = function(id) return (Skills.ready(id, items[id] and items[id].set, vitals and vitals.mana and vitals.mana.current)) end
    me.uses = function(id) return Skills.uses(id, items[id] and items[id].set) end
    me.since = function(id) return last_use[id] and (now - last_use[id]) / 1000 or math.huge end
    me.around = function(cells)
        local p = player:get_position()
        return p and core.combat.count_enemies(p, tonumber(cells) or 20) or 0
    end
    me.bar = Skills.bar
    return me
end

local function make_enemy(row, f, now)
    local e = {
        id = row.id, name = row.entity:get_name() or row.variety_name or "?", rarity = row.rarity or "normal",
        boss = row.boss == true or row.rarity == "unique", life = row.health_percent or 100, distance = row.gap,
        fight = (now - f.first) / 1000, memo = f.memo,
    }
    add_buffs(e, row.entity)
    e.broken = e.buff("broken_armour_debuff")
    e.sundered = e.buff("sundered_armour")
    e.sundered_left = e.buff_left("sundered_armour")
    e.unbreakable = e.buff("armour_break_immunity")
    e.around = function(cells) return math.max(0, (core.combat.count_enemies({ x = row.x, y = row.y }, tonumber(cells) or 20) or 1) - 1) end
    e.casts = function(id) return f.casts[id] or 0 end
    e.loss = function(id)
        local n = f.n[id] or 0
        return n > 0 and f.loss[id] / n or nil
    end
    e.hits_left = function(id)
        local best = id and e.loss(id) or nil
        if not id then
            for k in pairs(f.n) do
                local loss = e.loss(k)
                if loss and (not best or loss > best) then best = loss end
            end
        end
        if not best then return nil end
        return best > 0 and e.life / best or math.huge
    end
    e.recent = function(id, seconds, after)
        local n, from = 0, now - (tonumber(seconds) or 0) * 1000
        for i = #f.log, 1, -1 do
            local cast = f.log[i]
            if cast.at < from or cast.id == after or type(after) == "table" and table.find(after, cast.id) then break end
            if cast.id == id then n += 1 end
        end
        return n
    end
    return e
end

local function remembered()
    if not memory then
        local saved = core.storage.get(MEMORY)
        memory = type(saved) == "table" and saved or {}
    end
    return memory
end

local function better(f, a, b)
    if type(a) ~= "string" or type(b) ~= "string" then error("rot.best needs two skill ids", 0) end
    if not Skills.has(b) then return a end
    if not Skills.has(a) then return b end
    local key = entry.file .. "|" .. a .. "|" .. b
    local m = remembered()[key]
    if type(m) ~= "table" then
        m = { tests = 0, skipped = 0, edge = 0 }
        remembered()[key] = m
    end
    f.tests = f.tests or {}
    local t = f.tests[key]
    if not t then
        t = { on = m.tests < TESTS or m.skipped >= TEST_AGAIN, from_a = f.casts[a] or 0, from_b = f.casts[b] or 0, [a] = { loss = 0, time = 0 }, [b] = { loss = 0, time = 0 } }
        if not t.on then m.skipped += 1 end
        f.tests[key] = t
    end
    if t.winner then return t.winner end
    if not t.on then return m.edge >= 0 and a or b end
    if (f.casts[a] or 0) - t.from_a < BLOCK then return a end
    if (f.casts[b] or 0) - t.from_b < BLOCK then return b end
    local rate_a, rate_b = t[a].time > 0 and t[a].loss / t[a].time or 0, t[b].time > 0 and t[b].loss / t[b].time or 0
    if rate_a <= 0 and rate_b <= 0 then
        t.winner = m.edge >= 0 and a or b
        return t.winner
    end
    t.winner = rate_a >= rate_b and a or b
    local edge = math.clamp(math.log(math.max(rate_a, 1e-9) / math.max(rate_b, 1e-9)), -2, 2)
    m.edge = m.tests == 0 and edge or (m.edge + edge) / 2
    m.tests, m.skipped = m.tests + 1, 0
    core.storage.set(MEMORY, remembered())
    core.log(string.format("ExOrb: %s takes %.2f%% life per second, %s %.2f%%", a, rate_a * 1000, b, rate_b * 1000))
    return t.winner
end

local function went_wrong(text, now)
    paused_until = now + ERROR_PAUSE_MS
    if Rotation.error ~= text then
        Rotation.error = text
        core.log_warning("ExOrb: " .. entry.file .. ": " .. text)
    end
    return nil
end

function Rotation.order(player, vitals, row, walks, now)
    if not entry or not entry.def or now < paused_until then return nil end
    free_at = free_at or now
    for id, f in pairs(fights) do
        if now - f.seen > KEEP_MS then fights[id] = nil end
    end
    local items = Rotation.items()
    local f = fight_of(row, now)
    local rot = {
        now = now / 1000,
        best = function(a, b) return better(f, a, b) end,
        stay = function() end,
    }
    local ok, answer = Lang.call(entry.program, entry.def.next, make_me(player, vitals, walks, now), make_enemy(row, f, now), rot)
    if not ok then return went_wrong(answer, now) end
    if answer == nil then return {} end
    if type(answer) == "string" then answer = { answer } end
    if type(answer) ~= "table" then return went_wrong("next must return a skill id, a list of them or nil, not a " .. type(answer), now) end
    local out = {}
    for _, id in ipairs(answer) do
        local item = items[id]
        if not item then return went_wrong("next returned " .. tostring(id) .. ", which is not in skills", now) end
        out[#out + 1] = item
    end
    return out
end

function Rotation.used(id, row, now)
    last_use[id], last_sent, free_at = now, now, nil
    if not row then return end
    local f = fight_of(row, now)
    local prev = f.log[#f.log]
    if prev and prev.life and f.life and now - prev.at <= SAMPLE_MS and prev.life >= f.life then
        f.loss[prev.id] = (f.loss[prev.id] or 0) + prev.life - f.life
        f.n[prev.id] = (f.n[prev.id] or 0) + 1
        for _, t in pairs(f.tests or {}) do
            local sum = t.on and not t.winner and t[prev.id]
            if type(sum) == "table" then sum.loss, sum.time = sum.loss + prev.life - f.life, sum.time + now - prev.at end
        end
    end
    f.casts[id] = (f.casts[id] or 0) + 1
    f.log[#f.log + 1] = { id = id, at = now, life = f.life }
    if #f.log > LOG_LENGTH then table.remove(f.log, 1) end
end

function Rotation.forget() fights = {} end

return Rotation
