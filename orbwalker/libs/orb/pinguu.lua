local Pinguu = {}

local LOOK_MS = 1000
local RUN_MS = 250
local GAP_MS, GAP_EVERY_MS = 100, 400

local id, at = nil, -math.huge
local gap_until, gap_at = -math.huge, -math.huge
local cast_of_its_own = nil
local runs, runs_at = false, -math.huge

Pinguu.version = nil

function Pinguu.look(now)
    if now - at < LOOK_MS then return end
    at, id = now, nil
    for _, p in ipairs(core.host.get_plugins() or {}) do
        if p.loaded and p.id:find("^pinguupilot") then id, Pinguu.version = p.id, p.version end
    end
end

function Pinguu.is_on() return id ~= nil end

local function setting(name, default)
    local ok, value = pcall(core.get_setting, "lua." .. id .. "." .. name)
    if ok and value ~= nil then return value end
    return default
end

function Pinguu.runs(now)
    if not id then return false end
    if now - runs_at >= RUN_MS then
        runs_at = now
        runs = tostring(setting("bot_status", "")):find("running=true", 1, true) ~= nil
    end
    return runs
end

function Pinguu.idle(now)
    if not id then return true end
    return not Pinguu.runs(now) and tostring(setting("bot_status", "")):find("running=false", 1, true) ~= nil
end

function Pinguu.combos() return id ~= nil and setting("use_combos", false) == true end

local function pool(p) return p and p.max and p.max > 0 and p.current / p.max * 100 or 100 end

function Pinguu.wants_to_drink(me, vitals, now)
    if not id or not vitals then return false end
    if now < gap_until then return true end
    if now - gap_at < GAP_EVERY_MS then return false end
    local life = pool(setting("use_es", false) and vitals.energy_shield or vitals.life)
    local need_life = setting("life_on", true) and life <= setting("life_pct", 70) or setting("life_spam", false)
    local need_mana = setting("mana_on", true) and pool(vitals.mana) <= setting("mana_pct", 50) or setting("mana_spam", false)
    if need_life and me:has_buff("flask_effect_life") and life > 35 then need_life = false end
    if need_mana and me:has_buff("flask_effect_mana") then need_mana = false end
    if not need_life and not need_mana then return false end
    for _, flask in ipairs(core.flasks.get() or {}) do
        local charged = flask.charges == nil or flask.per_use == nil or flask.charges >= flask.per_use
        if charged and (need_life and (flask.type == "life" or flask.type == "hybrid") or need_mana and (flask.type == "mana" or flask.type == "hybrid")) then
            gap_at, gap_until = now, now + GAP_MS
            return true
        end
    end
    return false
end

function Pinguu.saw(skill, now)
    if skill then cast_of_its_own = { skill = skill, at = now } end
end

function Pinguu.own_cast(now)
    return cast_of_its_own and now - cast_of_its_own.at < 60000 and cast_of_its_own.skill or nil
end

return Pinguu
