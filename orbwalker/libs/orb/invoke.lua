local Skills = require("orb.skills")

local Invoke = {}

local READY = "invocation_skill_ready"
local PROOF_MS = 700
local HOLD_MS = 120
local LOOK_MS = 90
local MISSES = 3
local LINES = 12
local MOUSE = { [1] = true, [2] = true, [4] = true, [5] = true, [6] = true }

local ways_of = {}
local seen = {}
local refused = {}
local watches = {}

Invoke.over = nil
Invoke.taken = nil

local function state_of(id)
    ways_of[id] = ways_of[id] or { good = false, missed = 0, tries = 0, lines = 0 }
    return ways_of[id]
end

local function stored(me, id, key)
    local list = me:get_buffs()
    if not list then return nil end
    local own, any = nil, 0
    for _, b in ipairs(list) do
        if b.name == READY then
            local n = tonumber(b.charges) or 0
            if b.skill_key == key or b.skill_instance_id == key then own = (own or 0) + n end
            any += n
        end
    end
    local n = own or any
    if n > 0 then seen[id] = true end
    return n
end

local function free_key(id)
    local input = core.input.get_state()
    if not input.game_focused or input.ui_open then return nil end
    for _, k in ipairs(Skills.keys(id)) do
        local combined = k.name and k.name:find("%a%s*%+%s*%S") ~= nil
        if not MOUSE[k.vk] and not combined and not core.input.is_key_down(k.vk) and not (Invoke.taken and Invoke.taken(k.vk)) then return k end
    end
    return nil
end

local function all_ways(id, key)
    local out = {}
    for n, k in ipairs(Skills.instances(id, key)) do
        if not refused[id .. "#" .. k] then
            out[#out + 1] = { name = "enemy#" .. k, kind = "enemy", key = k, text = "an instant skill" }
            out[#out + 1] = { name = "ground#" .. k, kind = "ground", key = k, text = "an instant skill on the ground" }
        end
        out[#out + 1] = { name = "press#" .. k, kind = "press", key = k, text = "a skill press" }
        if n == 1 then out[#out + 1] = { name = "key", kind = "key", key = k, text = "its key" } end
    end
    return out
end

function Invoke.way(id, key, aim, ground)
    local s, list = state_of(id), all_ways(id, key)
    local from = 1
    for n, way in ipairs(list) do
        if way.name == s.way then from = n end
    end
    local blind = not s.good and not seen[id] and s.tries >= #list
    for step = 0, #list - 1 do
        local way = list[(from - 1 + step) % #list + 1]
        way.aim = way.kind == "ground" and ground or aim
        if way.kind == "key" or blind then
            local k = free_key(id)
            if k then
                way.kind, way.name, way.vk, way.text = "key", "key", k.vk, "its key " .. tostring(k.name or k.vk)
                return way
            end
        end
        if way.kind ~= "key" and (way.kind ~= "ground" or ground) then return way end
    end
    return nil
end

local function describe(me, id, key)
    local parts = {}
    for _, k in ipairs(Skills.instances(id, key)) do
        local ok, instant = pcall(core.skill_book.get_skill_stat, k, "skill_is_instant")
        parts[#parts + 1] = "skill " .. k .. (k == key and " (chosen)" or "") .. " instant " .. tostring(ok and instant or "?")
    end
    for _, k in ipairs(Skills.keys(id)) do parts[#parts + 1] = "key " .. tostring(k.name or k.vk) end
    local word = id:match("^%a+")
    for _, b in ipairs(me:get_buffs() or {}) do
        if b.name and (b.name:find("invocation", 1, true) or b.name:find(word, 1, true)) then parts[#parts + 1] = b.name .. " " .. tostring(b.charges) .. " of skill " .. tostring(b.skill_key) end
    end
    core.log("ExOrb: " .. Skills.name(id) .. ": " .. table.concat(parts, ", "))
end

local function let_go(use)
    if not use.release_at then return end
    use.release_at = nil
    if use.way.vk then
        pcall(core.input.release_key, use.way.vk)
    else
        pcall(core.combat.release_skill, use.way.key, { queued = true })
    end
end

function Invoke.begin(way, id, enemy, me, now)
    local s = state_of(id)
    if s.tries == 0 then describe(me, id, way.key) end
    s.way, s.tries = way.name, s.tries + 1
    local n = stored(me, id, way.key)
    watches[id] = { id = id, way = way, enemy = enemy, at = now, before = n, last = n, uses = Skills.uses(id), till = math.huge, looked = now, release_at = way.kind == "press" and math.huge or nil }
end

function Invoke.sent(id, now)
    local use = watches[id]
    if not use then return end
    use.till = now + PROOF_MS
    if use.way.kind == "press" or use.way.kind == "key" then use.release_at = now + HOLD_MS end
end

function Invoke.press(use_id, way, now)
    local called, ok, why = pcall(core.input.hold_key, way.vk)
    if called and ok then
        Invoke.sent(use_id, now)
        return true
    end
    return false, tostring(called and why or ok)
end

local function next_way(use, why)
    local s, list = state_of(use.id), all_ways(use.id, use.way.key)
    s.missed += 1
    if s.good and s.missed < MISSES then return end
    s.good, s.missed = false, 0
    local at = 0
    for n, way in ipairs(list) do
        if way.name == use.way.name then at = n end
    end
    s.way = list[at % #list + 1].name
    s.lines += 1
    if s.lines <= LINES then core.log("ExOrb: " .. Skills.name(use.id) .. " did not go off as " .. use.way.text .. ": " .. why .. ". Trying another way") end
end

local function over(use, now, went, why)
    watches[use.id] = nil
    let_go(use)
    local s = state_of(use.id)
    if went then
        if not s.good then core.log("ExOrb: " .. Skills.name(use.id) .. " goes off as " .. use.way.text .. " (after " .. math.floor(now - use.at) .. " ms)") end
        s.good, s.missed, s.lines = true, 0, 0
    elseif went == false then
        next_way(use, why)
    end
    Invoke.over(use, now, went)
end

function Invoke.refused(id, why, now)
    local use = watches[id]
    if not use then return end
    if why:find("not_instant", 1, true) then refused[id .. "#" .. use.way.key] = true end
    over(use, now, false, why)
end

function Invoke.update(me, now)
    for id, use in pairs(watches) do
        if use.release_at and now >= use.release_at then let_go(use) end
        local n = stored(me, id, use.way.key)
        local went = n ~= nil and use.last ~= nil and n < use.last
        use.last = n or use.last
        if not went and not seen[id] and now - use.looked >= LOOK_MS then
            use.looked = now
            Skills.outdate()
            Skills.refresh(now, true)
            went = Skills.spent(id, use.uses)
        end
        if went then
            over(use, now, true)
        elseif now >= use.till then
            if seen[id] and (use.before or 0) == 0 then
                over(use, now, nil)
            else
                over(use, now, false, seen[id] and "stored uses stay at " .. tostring(use.last) or "the game shows no change")
            end
        end
    end
end

function Invoke.busy(id) return watches[id] ~= nil end

function Invoke.reset()
    for id, use in pairs(watches) do
        let_go(use)
        watches[id] = nil
    end
end

return Invoke
