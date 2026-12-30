local Setup = {}

Setup.MODES = { "ExOrb and ExEvade", "Only ExOrb", "Only ExEvade" }
local FIGHTS, DODGES = { true, true, false }, { true, false, true }

local KEY = "setup"
local LOOK_MS, LIST_MS = 300, 1000
local RANGE, LIMIT = 40, 32
local SOON_S, LATE_S = 0.15, 0.8
local CLEAN_ATTACKS, CLEAN_CASTS = 3, 10
local MARKED = { slam = true, nova = true, cone = true, beam = true }

local data = core.storage.get(KEY)
if type(data) ~= "table" or not Setup.MODES[data.mode] then data = nil end
local at, listed_at = -math.huge, -math.huge
local evade = nil
local attacks, last_attack, casts = 0, nil, 0

function Setup.mode() return data and data.mode end
function Setup.fights() return data ~= nil and FIGHTS[data.mode] end
function Setup.dodges() return data ~= nil and DODGES[data.mode] end

function Setup.casts_seen() return data and data.casts end
function Setup.dodge_seen() return data and data.dodge end

function Setup.evade(now)
    if now - listed_at < LIST_MS then return evade end
    listed_at, evade = now, nil
    for _, p in ipairs(core.host.get_plugins({ all = true }) or {}) do
        if p.id == "evade" then evade = p.loaded and "on" or "off" end
    end
    return evade
end

function Setup.evade_steers()
    local ok, on = pcall(core.get_setting, "lua.evade.steer")
    return not (ok and on == false)
end

function Setup.press(mode, now)
    data = { mode = mode, done = data and data.done }
    attacks, last_attack, casts = 0, nil, 0
    core.storage.set(KEY, data)
    listed_at = -math.huge
    local wish = DODGES[mode] and "on" or Setup.evade(now) and "off" or "keep"
    core.set_setting("setup", os.time() .. " evade=" .. wish)
    core.log("ExOrb: set up with Pinguu-Pilot: " .. Setup.MODES[mode])
end

function Setup.done(step) return data ~= nil and type(data.done) == "table" and data.done[step] == true end
function Setup.tick(step)
    if not data then return end
    if type(data.done) ~= "table" then data.done = {} end
    data.done[step] = not data.done[step] or nil
    core.storage.set(KEY, data)
end

local function note(what, value)
    if data[what] == value then return end
    data[what] = value
    core.storage.set(KEY, data)
end

function Setup.cast(own)
    if not Setup.fights() then return end
    if not own then
        casts = 0
        return note("casts", "bad")
    end
    casts += 1
    if casts >= CLEAN_CASTS then note("casts", "ok") end
end

local function attack_on_me()
    if not core.combat.get_dangers then return nil end
    for _, r in ipairs(core.combat.get_dangers({ max_distance = RANGE, limit = LIMIT }) or {}) do
        local strong = r.boss or r.rarity == "rare" or r.rarity == "unique"
        if r.hits_player and strong and MARKED[r.kind] and r.confidence ~= "unknown" and r.hits_in and r.hits_in >= SOON_S and r.hits_in <= LATE_S then return r.id end
    end
    return nil
end

function Setup.watch(me, now)
    if not Setup.dodges() or now - at < LOOK_MS then return end
    at = now
    local p = me:get_position()
    local d = p and core.nav.get_danger(p)
    if not d then return end
    if d.in_danger then
        attacks = 0
        return note("dodge", "bad")
    end
    if data.dodge == "ok" then return end
    local id = attack_on_me()
    if not id or id == last_attack then return end
    last_attack = id
    attacks += 1
    if attacks >= CLEAN_ATTACKS then note("dodge", "ok") end
end

return Setup
