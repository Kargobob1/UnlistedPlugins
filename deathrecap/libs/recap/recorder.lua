local Words = require("recap.words")

local Recorder = { samples = {}, res = {} }

local KEEP_MS = 9000
local RANGE = 60
local MOST = 24
local FLASK_MS, NEAR_MS, RES_MS, DEBUFF_MS = 300, 300, 1000, 200
local NEAR_CELLS = 18
local RES = { "fire", "cold", "lightning", "chaos" }

local at = {}
local last = { near = 0, debuffs = {}, flask = nil }
local names, named = {}, 0

function Recorder.reset()
    Recorder.samples, Recorder.res, at = {}, {}, {}
    last = { near = 0, debuffs = {}, flask = nil }
    names, named = {}, 0
end

local function call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    return ok and value or nil
end

local function due(key, now, every)
    if now - (at[key] or -math.huge) < every then return false end
    at[key] = now
    return true
end

local function name_of(e)
    if not e then return nil end
    local id = call(e.get_id, e)
    if id and names[id] then return names[id] end
    local name = call(e.get_name, e)
    if type(name) ~= "string" or name == "" then return nil end
    name = Words.plain(name)
    if id then
        if named > 500 then names, named = {}, 0 end
        names[id] = name
        named += 1
    end
    return name
end

local function dangers()
    local out = {}
    for _, d in ipairs(call(core.combat.get_dangers, { max_distance = RANGE, limit = MOST }) or {}) do
        local hits = d.hits_player == true
        if hits or d.hits_in or (d.distance or 99) <= 8 then
            local ground = d.kind == "ground"
            out[#out + 1] = {
                id = tostring(d.id), kind = d.kind, skill = d.skill, rarity = d.rarity, boss = d.boss == true, hits = hits,
                hits_in = d.hits_in, active = d.active == true, distance = d.distance or 0,
                name = name_of(d.source) or not ground and name_of(d.entity) or nil,
                effect = ground and name_of(d.entity) or nil,
            }
        end
    end
    return out
end

local function ground()
    local out = {}
    for _, g in ipairs(call(core.combat.get_ground_effects, { max_distance = 4, hostile_only = true }) or {}) do
        if g.contains_player == true and g.harmful ~= false and not g.visual then
            local def = type(g.buff_definition) == "string" and g.buff_definition or nil
            local row = def and call(core.data.get, "BuffDefinitions:" .. def)
            local name = row and row.Name ~= "" and row.Name or def and Words.skill(def)
            out[#out + 1] = name and Words.plain(name) or "Harmful ground"
        end
    end
    return out
end

local function debuffs(me)
    local out = {}
    for _, b in ipairs(call(me.get_buff_details, me) or {}) do
        local name = b.display_name
        if b.debuff == true and type(name) == "string" and name ~= "" then
            local text = Words.plain(b.description)
            out[#out + 1] = { id = b.name or name, name = Words.plain(name), dot = text:lower():find("damage over time") ~= nil or b.name == "corrupted_blood", text = text }
        end
    end
    return out
end

local function life_flask()
    for _, f in ipairs(call(core.flasks.get) or {}) do
        if f.type == "life" or f.type == "hybrid" then
            return { ready = f.ready == true, active = f.active == true, charges = f.charges or 0, need = f.per_use or 0 }
        end
    end
    return nil
end

function Recorder.look(me, now, full)
    local v = call(me.get_vitals, me)
    if not v or not v.life then return nil end
    local es, ward = v.energy_shield or {}, v.ward or {}
    if full or due("debuffs", now, DEBUFF_MS) then last.debuffs = debuffs(me) end
    if full or due("flask", now, FLASK_MS) then last.flask = life_flask() end
    if full or due("near", now, NEAR_MS) then
        local p = call(me.get_position, me)
        last.near = p and call(core.combat.count_enemies, p, NEAR_CELLS) or last.near
    end
    if due("res", now, RES_MS) and (v.life.current or 0) > 0 then
        for _, r in ipairs(RES) do
            local n = call(me.get_stat, me, r .. "_damage_resistance_%")
            if n then Recorder.res[r] = n end
        end
    end
    local list = Recorder.samples
    local s = {
        t = now, life = math.max(0, v.life.current or 0), lmax = v.life.max or 0, es = math.max(0, es.current or 0), emax = es.max or 0, ward = math.max(0, ward.current or 0),
        dangers = dangers(), ground = ground(), debuffs = last.debuffs, flask = last.flask, near = last.near,
    }
    list[#list + 1] = s
    local drop = 0
    while list[drop + 1] and now - list[drop + 1].t > KEEP_MS do drop += 1 end
    if drop > 0 then
        table.move(list, drop + 1, #list + drop, 1)
    end
    return s
end

return Recorder
