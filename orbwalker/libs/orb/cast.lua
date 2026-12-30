local Invoke = require("orb.invoke")
local Lease = require("orb.lease")
local Skills = require("orb.skills")

local Cast = {}

local FLAGS = 0x0441
local WALKING_FLAGS = 0x0440
local ANSWER_MS = 1500
local START_MS = 600
local LOCAL_START_MS = 150
local LOST_MS, LOST_SELF_MS = 400, 5000
local INSTANT_MS = 250
local SWAP_MS, SWAP_BAN_MS = 1500, 3000
local AIM_MS = 120
local LONGEST_MS = 2000
local EARLY_MAX_MS, EARLY_LATE_MS = 200, 350
local EARLY_TRIES, EARLY_WORTH = 3, 4

local waiting, swing, holding, swap = nil, nil, nil, nil
local lost, swap_banned = {}, {}
local seq = nil
local trip = nil
local early = { good = 0, bad = 0, off = false }

Cast.last_at = -math.huge
Cast.ended_at = -math.huge
Cast.last = nil
Cast.moving = false
Cast.on_foot = false
Cast.note = nil
Cast.events = {}

local function context()
    return core.combat.get_context(Cast.unattended and { unattended = true } or nil)
end

local function walking(action)
    return action.moving == true or tostring(action.action or ""):lower():find("move", 1, true) ~= nil
end

local function casts(action)
    local id = action.skill and action.skill.active_skill_id
    return id ~= nil and not tostring(id):lower():find("^move") and not tostring(action.action or ""):lower():find("move", 1, true)
end

local function is_skill(action, id, key)
    local skill = action.skill or {}
    return key ~= nil and (action.skill_instance_id == key or skill.instance_id == key) or skill.active_skill_id == id
end

local function release(key) pcall(core.combat.release_skill, key, { queued = true }) end

local function started(action, now)
    local w = waiting
    waiting = nil
    Skills.note(w.id, w.key, true)
    Skills.outdate()
    if w.early then
        early.good += 1
        Cast.ended_at = now
    else
        trip = trip and trip * 0.7 + (now - w.at) * 0.3 or now - w.at
    end
    swing = { id = w.id, key = w.key, seq = action and action.sequence, at = now, me = w.self }
    if w.hold then
        holding = { id = w.id, key = w.key, till = now + w.hold * 1000, aim_at = now }
    else
        release(w.key)
    end
    Cast.events.started(w.id, now - w.at, w.early)
end

local function early_lost()
    early.bad += 1
    if early.off or early.bad < EARLY_TRIES or early.good >= early.bad * EARLY_WORTH then return end
    early.off = true
    core.log("ExOrb: the server does not take skills early, so it waits for the end of each one")
end

local function failed(why, now, was_ignored)
    local w = waiting
    waiting = nil
    Cast.note = Skills.name(w.id) .. ": " .. why
    if w.invoked then return Invoke.refused(w.id, why, now) end
    release(w.key)
    if w.early then return early_lost() end
    if was_ignored then
        Skills.note(w.id, w.key, false)
        lost[w.id] = now + (w.self and LOST_SELF_MS or LOST_MS)
    end
    Cast.events.ignored(w.id, was_ignored)
end

Invoke.over = function(use, now, went)
    lost[use.id] = now + (went and INSTANT_MS or LOST_MS)
    if went then
        Skills.note(use.id, use.way.key, true)
        Skills.outdate()
        Cast.events.started(use.id, now - use.at, nil, use)
    elseif went == false then
        Cast.note = Skills.name(use.id) .. ": did not go off"
        Cast.events.ignored(use.id, false)
    end
end

local function follow_waiting(action, busy, now)
    local w = waiting
    if not w.invoked and busy and is_skill(action, w.id, w.key) and action.sequence ~= w.seq then return started(action, now) end
    if w.ticket then
        local receipt, why = core.combat.poll_action(w.ticket)
        if receipt then
            w.ticket = nil
            if w.invoked then
                waiting = nil
                return Invoke.sent(w.id, now)
            end
            if receipt.started == true then return started(action, now) end
            w.till = w.early and w.early + EARLY_LATE_MS or now + (receipt.mode == "lockstep" and START_MS or LOCAL_START_MS)
        elseif why ~= "pending" then
            failed(tostring(why), now, false)
        elseif now - w.at > ANSWER_MS then
            failed("no answer from the game", now, false)
        end
        return
    end
    if now >= w.till then
        Skills.outdate()
        Skills.refresh(now, true)
        if Skills.spent(w.id, w.uses) then return started(action, now) end
        failed("ignored by the server", now, true)
    end
end

local function follow_holding(aim, now)
    local h = holding
    if h.ticket then
        local receipt, why = core.combat.poll_action(h.ticket)
        if receipt or why ~= "pending" then h.ticket = nil end
    end
    if not aim or now >= h.till then return Cast.let_go() end
    if not h.ticket and now - h.aim_at >= AIM_MS and Lease.hold() then
        h.aim_at = now
        local ctx = context()
        local answer = ctx and core.combat.update_action(h.key, aim, ctx)
        h.ticket = answer and answer.ticket
    end
end

function Cast.let_go()
    if not holding then return end
    release(holding.key)
    holding = nil
end

local function note_release(me, action, now)
    if swing.released_at or action.released ~= true then return end
    swing.released_at = now
    local skill = action.skill or {}
    local ms = math.max(tonumber(skill.attack_time_ms) or 0, tonumber(skill.cast_time_ms) or 0)
    local ends = ms > 0 and swing.at + ms or nil
    local p = me:get_action_progress()
    if p and p.active and p.remaining_s then ends = math.min(ends or math.huge, now + p.remaining_s * 1000) end
    if ends then swing.ready_at = math.clamp(ends, now, swing.at + LONGEST_MS) end
end

function Cast.may_walk(extra, now)
    return swing ~= nil and holding == nil and swing.released_at ~= nil and now - swing.released_at >= extra
end

function Cast.lead()
    if early.off or not trip then return 0 end
    return math.clamp(trip - 33, 0, EARLY_MAX_MS)
end

function Cast.early_counts() return early.good, early.bad end

function Cast.time_left(extra, now)
    if not Cast.may_walk(extra, now) or not swing.ready_at or swing.tried then return nil end
    return math.max(0, swing.ready_at - now)
end

function Cast.update(me, aim, now)
    local action = me:get_action_state()
    if not action then return "busy" end
    seq = action.sequence
    Cast.moving = walking(action)
    local busy = action.busy == true and (not Cast.moving or Cast.on_foot and casts(action))
    Cast.foreign = nil
    Invoke.update(me, now)
    if waiting then
        follow_waiting(action, busy, now)
        if waiting then return "waiting" end
    end
    if holding then follow_holding(aim, now) end
    if swing then
        if busy and (is_skill(action, swing.id, swing.key) or action.sequence == swing.seq) then
            note_release(me, action, now)
            return "casting"
        end
        Cast.let_go()
        local ready_at = Cast.moving and swing.ready_at or now
        Cast.last = { me = swing.me, full = math.max(ready_at, now) - swing.at, ready_at = ready_at }
        swing, Cast.ended_at = nil, now
        Skills.outdate()
    end
    if swap then
        if Skills.set() == swap.want then
            swap = nil
            Skills.outdate()
        elseif now - swap.at > SWAP_MS then
            swap_banned[swap.want], swap = now + SWAP_BAN_MS, nil
            Cast.note = "the weapon set did not change"
        else
            return "swapping"
        end
    end
    if busy then
        local skill = action.skill or {}
        Cast.foreign = skill.active_skill_id or action.action
        return "busy"
    end
    return "free"
end

function Cast.blocked(id, now) return Invoke.busy(id) or lost[id] ~= nil and now < lost[id] end

local function point_of(entity)
    local p = entity:get_world_position()
    return p and { x = p.x, y = p.y, z = p.z }
end

local function aim_for(item, target, me)
    if item.on == "me" then
        if Skills.targets(item.id, "ANYWHERE_SELF_TARGET") then return "self" end
        return point_of(me)
    elseif item.on == "cursor" then
        local c = core.input.get_cursor_world()
        return c and { x = c.x, y = c.y, z = c.z }
    elseif item.on == "ground" then
        return target and point_of(target.entity)
    end
    return target and target.entity
end

local function swap_to(set, now)
    if swap_banned[set] and now < swap_banned[set] then return false end
    if not Lease.hold() then return false end
    local ctx, why = context()
    local answer
    if ctx then answer, why = core.combat.swap_weapons(ctx) end
    if not answer then
        Cast.note = "weapon swap: " .. tostring(why)
        swap_banned[set] = now + SWAP_BAN_MS
        return false
    end
    swap = { want = set, at = now }
    return true
end

local function invoke(item, key, aim, target, me, now)
    local ground = item.on == "enemy" and target and point_of(target.entity) or nil
    local way = Invoke.way(item.id, key, aim, ground)
    if not way then return false end
    local ctx, why = context()
    if not ctx then
        Cast.note = Skills.name(item.id) .. ": " .. tostring(why)
        return false
    end
    Invoke.begin(way, item.id, target, me, now)
    if way.kind == "key" then
        local ok, reason = Invoke.press(item.id, way, now)
        if not ok then
            Invoke.refused(item.id, reason, now)
            return false
        end
    else
        local flags = Cast.on_foot and Skills.is(item.id, "UsableWhileMoving") and WALKING_FLAGS or FLAGS
        local ok, answer, reason = pcall(core.combat.use_skill, way.key, way.aim, ctx, way.kind == "press" and { flags = flags } or { path = "instant" })
        if not ok or not answer then
            Invoke.refused(item.id, tostring(ok and reason or answer), now)
            return false
        end
        waiting = { id = item.id, key = way.key, ticket = answer.ticket, seq = seq, at = now, invoked = true }
    end
    Cast.note = nil
    Cast.last_at = now
    return true, way.kind ~= "press"
end

function Cast.use(item, target, me, now, in_ms)
    local row, key = Skills.pick(item.id, item.set)
    local invoked = Skills.is(item.id, "Invocation")
    if in_ms and not invoked then
        local before = swing or Cast.last
        if before then before.tried = true end
    end
    if item.set and Skills.set() ~= item.set then
        if in_ms then return false end
        return swap_to(item.set, now)
    end
    if not row then return false end
    local aim = aim_for(item, target, me)
    if not aim then return false end
    if not Lease.hold() then
        Cast.note = Lease.holder == "evade" and "ExEvade is dodging" or "another plugin drives the character: " .. tostring(Lease.holder)
        return false
    end
    if invoked then return invoke(item, key, aim, target, me, now) end
    local ctx, why = context()
    local answer = nil
    if ctx then
        local flags = Cast.on_foot and Skills.is(item.id, "UsableWhileMoving") and WALKING_FLAGS or FLAGS
        local ok, a, b = pcall(core.combat.use_skill, key, aim, ctx, { flags = flags })
        if ok then answer, why = a, b else why = a end
    end
    if not answer then
        Cast.note = Skills.name(item.id) .. ": " .. tostring(why)
        if in_ms then early_lost() end
        return false
    end
    Cast.note = nil
    Cast.last_at = now
    waiting = { id = item.id, key = key, ticket = answer.ticket, seq = seq, at = now, till = now + START_MS, uses = Skills.uses(item.id), hold = item.hold, self = item.on == "me", early = in_ms and now + in_ms or nil }
    return true
end

function Cast.reset()
    Cast.let_go()
    Invoke.reset()
    if waiting and not waiting.invoked then release(waiting.key) end
    waiting, swing, swap, Cast.last = nil, nil, nil, nil
    lost, swap_banned = {}, {}
    Cast.foreign, Cast.note = nil, nil
end

return Cast
