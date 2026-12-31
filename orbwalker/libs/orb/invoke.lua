local Needs = require("orb.needs")
local Skills = require("orb.skills")
local Ways = require("orb.ways")

local Invoke = {}

local PROOF_MS = 700
local HOLD_MS = 120
local LOOK_MS = 90
local ANSWER_MS = 1500
local MISSES = 3

local seen = {}
local watches = {}

Invoke.over = nil

local function let_go(use)
    if not use.release_at then return end
    use.release_at = nil
    if use.way.vk then
        pcall(core.input.release_key, use.way.vk)
    else
        pcall(core.combat.release_skill, use.way.key, { queued = true })
    end
end

local function marks(me, key)
    local out = {}
    for _, b in ipairs(me:get_buffs() or {}) do
        if b.skill_key == key or b.skill_instance_id == key then out[#out + 1] = tostring(b.name) .. ":" .. tostring(b.charges) end
    end
    table.sort(out)
    return table.concat(out, " ")
end

function Invoke.way(id, key, aims, target)
    local s, blind = Ways.state(id), not seen[id] and not Needs.shows(id)
    s.quick, s.blind = true, blind
    local list = Ways.list(id, key, aims, true)
    return Ways.choose(id, id, list, nil, blind), list
end

function Invoke.begin(way, list, id, enemy, me, now)
    local n = Skills.is(id, "Invocation") and Needs.stored(id, way.key) or nil
    watches[id] = {
        id = id, way = way, list = list, enemy = enemy, at = now, before = n, last = n, uses = Skills.uses(id), marks = marks(me, way.key),
        till = math.huge, looked = now, release_at = way.kind == "press" and math.huge or nil,
    }
end

function Invoke.sent(id, now)
    local use = watches[id]
    if not use then return end
    use.till = now + PROOF_MS
    if use.way.kind ~= "instant" then use.release_at = now + HOLD_MS end
end

function Invoke.follow(id, ticket) watches[id].ticket = ticket end

function Invoke.press(id, way, now)
    local called, ok, why = pcall(core.input.hold_key, way.vk)
    if called and ok then
        Invoke.sent(id, now)
        return true
    end
    return false, tostring(called and why or ok)
end

local function over(use, now, went, why)
    watches[use.id] = nil
    let_go(use)
    if went then
        Ways.worked(use.id, use.id, use.way, now - use.at)
    elseif went == false and Needs.lacked(use.way.key) then
        Needs.learn(use.way.key, false)
        went = nil
    elseif went == false then
        Ways.failed(use.id, use.id, use.way, use.list, why, 1, MISSES)
    end
    Invoke.over(use, now, went)
end

function Invoke.refused(id, why, now)
    local use = watches[id]
    if not use then return end
    if why:find("not_instant", 1, true) then Ways.state(id)["no" .. use.way.key] = true end
    over(use, now, false, why)
end

local function went_off(use, me, now)
    if use.last then
        local n = Needs.stored(use.id, use.way.key)
        local fewer = n ~= nil and n < use.last
        use.last = n or use.last
        if fewer then return true end
    end
    if Needs.shows(use.id) or now - use.looked < LOOK_MS then return false end
    use.looked = now
    Skills.outdate()
    Skills.refresh(now, true)
    return Skills.spent(use.id, use.uses) or marks(me, use.way.key) ~= use.marks
end

function Invoke.update(me, now)
    for id, use in pairs(watches) do
        if use.release_at and now >= use.release_at then let_go(use) end
        local why = nil
        if use.ticket then
            local receipt, reason = core.combat.poll_action(use.ticket)
            if receipt then
                use.ticket = nil
                Invoke.sent(id, now)
            elseif reason ~= "pending" then
                why = tostring(reason)
            elseif now - use.at > ANSWER_MS then
                why = "no answer from the game"
            end
        end
        if why then
            Invoke.refused(id, why, now)
        elseif went_off(use, me, now) then
            seen[id] = true
            over(use, now, true)
        elseif now >= use.till then
            local shows = Needs.shows(id)
            if shows and (use.before or 0) == 0 then
                over(use, now, nil)
            else
                over(use, now, false, shows and "stored uses stay at " .. tostring(use.last) or "the game shows no change")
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
