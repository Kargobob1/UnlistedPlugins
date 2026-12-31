local Invoke = require("orb.invoke")
local Lease = require("orb.lease")
local Needs = require("orb.needs")
local Skills = require("orb.skills")
local Trace = require("orb.trace")
local Ways = require("orb.ways")

local Cast = {}

local FLAGS = 0x0441
local WALKING_FLAGS = 0x0440
local ANSWER_MS = 1500
local START_MS = 600
local LOCAL_START_MS = 150
local LOST_MS, LOST_SELF_MS = 400, 5000
local LOST_MAX_MS = 5000
local INSTANT_MS = 250
local SWAP_MS, SWAP_BAN_MS = 1500, 3000
local AIM_MS = 120
local LONGEST_MS = 2000
local CHANNEL_S = 1.5
local PATIENCE, PATIENCE_SELF = 3, 1
local PASSING = { "^queue", "^stale", "^actor", "^not_focused", "^overlay", "^ui_", "^paused", "^rate_limited", "^loading", "^not_in_game", "^no answer", "^cut_lock", "^must_sprint", "^read_failed" }
local SAME_MS = 40
local TICK_MS = 33
local EARLY_MAX_MS, EARLY_LATE_MS = 250, 350
local EARLIER_MS, EARLIEST_MS, LATER_MS, GAIN_MS, LOOKS = TICK_MS, 120, TICK_MS, 6, 6
local SEARCH_MS = 120000
local EARLY_REST_MS = 60000
local AFTER_MS = 100
local EARLY_TRIES, EARLY_WORTH = 3, 4

local waiting, swing, holding, swap = nil, nil, nil, nil
local lost, swap_banned = {}, {}
local misses = {}
local last_start = nil
local current = nil
local lengths = {}
local trip = nil
local early = { good = 0, bad = 0, off = false, more = 0, most = EARLIEST_MS, sum = 0, n = 0, tried = {}, search_ms = SEARCH_MS, rest = EARLY_REST_MS }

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

local function ms_between(from, to)
    local d = (to - from) % 0x100000000
    return d >= 0x80000000 and d - 0x100000000 or d
end

local function mark_of(action)
    return { seq = action.sequence, token = action.action_start_token, ms = action.last_action_ms }
end

local function same_use(action, mark)
    if not mark then return false end
    if action.sequence ~= nil and action.sequence == mark.seq and action.action_start_token == mark.token then return true end
    if action.last_action_ms == nil or mark.ms == nil then
        if action.action_start_token ~= nil and mark.token ~= nil then return action.action_start_token == mark.token and action.sequence == mark.seq end
        return action.sequence == mark.seq
    end
    return math.abs(ms_between(mark.ms, action.last_action_ms)) <= SAME_MS
end

local function release(use)
    if use.vk then
        pcall(core.input.release_key, use.vk)
    else
        pcall(core.combat.release_skill, use.key, { queued = true })
    end
end

local function passing(why)
    for _, word in ipairs(PASSING) do
        if why:find(word) then return true end
    end
    return false
end

local function learn_length(now)
    local h = lengths[swing.id] or {}
    lengths[swing.id] = h
    local full = (swing.over or now) - swing.at
    local hit = (swing.released_at or swing.over or now) - swing.at
    h.full = h.full and math.abs(full - h.full) <= TICK_MS and math.min(full, h.full) or full
    h.hit = h.hit and math.abs(hit - h.hit) <= TICK_MS and math.max(hit, h.hit) or hit
    h.shown = h.shown or swing.released_at ~= nil
end

local function over_at(ends)
    local h = lengths[swing.id]
    return math.min(ends or math.huge, h and swing.at + h.full + TICK_MS or math.huge)
end

local function length_of(action)
    local skill = action and action.skill or {}
    return math.max(tonumber(skill.attack_time_ms) or 0, tonumber(skill.cast_time_ms) or 0)
end

local function settle(now)
    local best = nil
    for _, t in ipairs(early.tried) do
        if t.more <= early.most and (not best or t.pause < best) then best = t.pause end
    end
    for _, t in ipairs(early.tried) do
        if best and t.more <= early.most and t.pause <= best + GAIN_MS then
            early.more = t.more
            break
        end
    end
    early.settled, early.search_at = true, now + early.search_ms
end

local function search_again(now)
    if now >= early.search_at then early.settled, early.more, early.most, early.tried, early.sum, early.n = false, 0, EARLIEST_MS, {}, 0, 0 end
end

local function skip_steps(now)
    if early.settled then search_again(now) end
    if early.settled then return end
    while trip - TICK_MS + early.more < 2 * TICK_MS and early.more + EARLIER_MS <= early.most do
        early.more, early.sum, early.n = early.more + EARLIER_MS, 0, 0
    end
end

local function sooner(pause, now)
    if early.settled then return search_again(now) end
    early.sum, early.n = early.sum + pause, early.n + 1
    if early.n < LOOKS then return end
    table.insert(early.tried, { more = early.more, pause = early.sum / early.n })
    early.sum, early.n = 0, 0
    if early.more + EARLIER_MS <= early.most then early.more += EARLIER_MS else settle(now) end
end

local function started(action, now)
    local w = waiting
    Trace.event("new")
    waiting = nil
    Skills.note(w.id, w.key, true)
    Ways.worked(w.id, w.of, w.way, now - w.at)
    misses[w.id] = nil
    for _, m in pairs(misses) do m.others = true end
    Skills.outdate()
    Skills.refresh(now, true)
    Skills.outdate()
    if swing and not w.disturbed then learn_length(now) end
    local mark = action and mark_of(action) or {}
    local pause = nil
    if last_start then
        local exact = mark.ms and last_start.ms and ms_between(last_start.ms, mark.ms)
        local pace, length = exact and exact > 0 and exact or now - last_start.at, Cast.length(last_start.id)
        Cast.events.pace(pace, length)
        length = last_start.length > 0 and last_start.length or length
        pause = length and pace - length
    end
    last_start = { id = w.id, at = now, ms = mark.ms, length = length_of(action) }
    if w.early then
        early.good += 1
        sooner(pause or now - w.early, now)
        Cast.ended_at = now
    else
        trip = trip and trip * 0.7 + (now - w.at) * 0.3 or now - w.at
        skip_steps(now)
    end
    swing = { id = w.id, key = w.key, mark = action and mark_of(action), at = now, me = w.self, ms = length_of(action) }
    if w.hold then
        holding = { id = w.id, key = w.key, vk = w.vk, till = now + w.hold * 1000, aim_at = now }
    else
        release(w)
    end
    if not w.loads then Cast.events.started(w.id, now - w.at, w.early) end
end

local function early_lost()
    Trace.event("lost")
    early.bad += 1
    early.more = math.max(0, early.more - LATER_MS)
    early.most, early.sum, early.n = early.more, 0, 0
    if not early.settled then early.search_ms *= 2 end
    settle(core.get_update_time())
    if early.off or early.bad < EARLY_TRIES or early.good >= early.bad * EARLY_WORTH then return end
    if early.rest == EARLY_REST_MS then core.log("ExOrb: the server does not take skills early, so it waits for the end of each one") end
    early.off, early.again_at = true, core.get_update_time() + early.rest
    early.rest *= 2
end

local function failed(why, now, was_ignored)
    local w = waiting
    waiting = nil
    Cast.note = Skills.name(w.id) .. ": " .. why
    if w.invoked then return Invoke.refused(w.id, why, now) end
    release(w)
    if w.early then return early_lost() end
    Trace.event("lost")
    local lacked = Needs.lacked(w.key)
    if lacked then
        Cast.note = Cast.note .. ", " .. lacked
        Needs.learn(w.key, false)
    elseif was_ignored then
        Skills.note(w.id, w.key, false)
    end
    if was_ignored and w.disturbed then
        Cast.note = nil
        return Cast.events.ignored(w.id, false)
    end
    if was_ignored then
        local m = misses[w.id] or { n = 0 }
        if m.others and Ways.state(w.of).good then m.n += 1 end
        m.others, misses[w.id] = false, m
        lost[w.id] = now + (w.self and LOST_SELF_MS or math.min(LOST_MAX_MS, LOST_MS * 2 ^ m.n))
    end
    if not lacked and (was_ignored and not w.disturbed or not was_ignored and not passing(why)) then
        Ways.failed(w.id, w.of, w.way, w.list, why, w.self and PATIENCE_SELF or PATIENCE)
        local pause = Ways.pause(w.of)
        if pause then lost[w.id] = math.max(lost[w.id] or 0, now + pause) end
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
    if not w.invoked and busy and is_skill(action, w.id, w.key) and not same_use(action, w.before) then return started(action, now) end
    local other = busy and not is_skill(action, w.id, w.key) and not same_use(action, w.before)
    if other or action.stunned == true then
        w.disturbed = true
    elseif w.disturbed and not w.after then
        w.after = true
        w.till = math.min(w.till, now + AFTER_MS)
    end
    if w.ticket then
        local receipt, why = core.combat.poll_action(w.ticket)
        if receipt then
            w.ticket = nil
            if w.invoked then
                waiting = nil
                return Invoke.sent(w.id, now)
            end
            if receipt.started == true and not (is_skill(action, w.id, w.key) and same_use(action, w.before)) then return started(action, now) end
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
    if not h.vk and not h.ticket and now - h.aim_at >= AIM_MS and Lease.hold() then
        h.aim_at = now
        local ctx = context()
        local answer = ctx and core.combat.update_action(h.key, aim, ctx)
        h.ticket = answer and answer.ticket
    end
end

function Cast.let_go()
    if not holding then return end
    release(holding)
    holding = nil
end

local function note_release(me, action, now)
    if swing.released_at or action.released ~= true then return end
    swing.released_at = now
    local ms = length_of(action)
    local ends = ms > 0 and swing.at + ms or nil
    local p = me:get_action_progress()
    if p and p.active and p.remaining_s then ends = math.min(ends or math.huge, now + p.remaining_s * 1000) end
    ends = over_at(ends)
    if ends < math.huge then swing.ready_at = math.clamp(ends, now, swing.at + LONGEST_MS) end
end

function Cast.length(id) return lengths[id] and lengths[id].full or nil end

function Cast.may_walk(extra, now)
    return swing ~= nil and holding == nil and swing.released_at ~= nil and now - swing.released_at >= extra
end

function Cast.lead()
    if early.off and core.get_update_time() >= early.again_at then early.off, early.good, early.bad = false, 0, 0 end
    if early.off or not trip then return 0 end
    return math.clamp(trip - TICK_MS + early.more, 0, EARLY_MAX_MS)
end

function Cast.learned()
    return string.format("server answers after %d ms, sends %d ms earlier (%s), early %d taken %d lost%s", trip or 0, early.more, early.settled and "found" or "still trying", early.good, early.bad, early.off and ", switched off" or "")
end

function Cast.time_left(extra, now)
    if not swing or holding or swing.tried then return nil end
    if swing.released_at then
        if not Cast.may_walk(extra, now) or not swing.ready_at then return nil end
        return math.max(0, swing.ready_at - now)
    end
    local h = lengths[swing.id]
    if extra > 0 or not h or not trip then return nil end
    if now + trip - TICK_MS + (h.shown and math.min(early.more, TICK_MS) or early.more) < swing.at + h.hit then return nil end
    return math.max(0, over_at(swing.ms > 0 and swing.at + swing.ms or nil) - now)
end

function Cast.update(me, aim, now)
    local action = me:get_action_state()
    if not action then return "busy" end
    current = mark_of(action)
    Cast.moving = walking(action)
    local busy = action.busy == true and (not Cast.moving or Cast.on_foot and casts(action))
    Cast.foreign = nil
    if waiting or swing then Trace.look(me, action, now) end
    Invoke.update(me, now)
    if waiting then
        if swing and busy and same_use(action, swing.mark) then note_release(me, action, now) elseif swing then swing.over = swing.over or now end
        follow_waiting(action, busy, now)
        if waiting then return "waiting" end
    end
    if holding then follow_holding(aim, now) end
    if swing then
        if busy and (is_skill(action, swing.id, swing.key) or same_use(action, swing.mark)) then
            note_release(me, action, now)
            return "casting"
        end
        Cast.let_go()
        if not busy and (not Cast.moving or Cast.on_foot) and action.stunned ~= true then learn_length(now) end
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

function Cast.working() return waiting ~= nil or swing ~= nil or Cast.foreign ~= nil end

function Cast.blocked(id, now) return Invoke.busy(id) or lost[id] ~= nil and now < lost[id] end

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

local function invoke(item, key, aims, target, me, now)
    local way, list = Invoke.way(item.id, key, aims, target)
    if not way then return false end
    local ctx, why = context()
    if not ctx then
        Cast.note = Skills.name(item.id) .. ": " .. tostring(why)
        return false
    end
    Invoke.begin(way, list, item.id, target, me, now)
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
        if way.kind == "press" then
            waiting = { id = item.id, key = way.key, ticket = answer.ticket, before = current, at = now, invoked = true }
        else
            Invoke.follow(item.id, answer.ticket)
        end
    end
    Cast.note = nil
    Cast.last_at = now
    return true, way.kind ~= "press"
end

local function press(way)
    local called, ok, why = pcall(core.input.hold_key, way.vk)
    if called and ok then return {} end
    return nil, called and why or ok
end

function Cast.use(item, target, me, now, in_ms)
    local row, key = Skills.pick(item.id, item.set)
    local quick = Skills.quick(item.id)
    if in_ms and not quick then
        local before = swing or Cast.last
        if before then before.tried = true end
    end
    if item.set and Skills.set() ~= item.set then
        if in_ms then return false end
        return swap_to(item.set, now)
    end
    if not row then return false end
    local loads
    row, key, loads = Skills.loaded(row, key)
    local aims, nothing = Ways.aims(row, loads and "me" or item.on, target, me)
    if #aims == 0 then
        Cast.note = Skills.name(item.id) .. ": " .. (nothing or "nothing to aim at")
        return false
    end
    if not Lease.hold() then
        Cast.note = Lease.holder == "evade" and "ExEvade is dodging" or "another plugin drives the character: " .. tostring(Lease.holder)
        return false
    end
    Needs.sent(row, key)
    if quick then return invoke(item, key, aims, target, me, now) end
    local of = item.id .. "#" .. key
    local list = Ways.list(item.id, key, aims)
    local way = Ways.choose(item.id, of, list, target)
    if not way then return false end
    local ctx, why = context()
    local answer = nil
    if ctx and way.kind == "key" then
        if in_ms then return false end
        answer, why = press(way)
    elseif ctx then
        local flags = Cast.on_foot and Skills.is(item.id, "UsableWhileMoving") and WALKING_FLAGS or FLAGS
        local ok, a, b = pcall(core.combat.use_skill, key, way.aim, ctx, { flags = flags })
        if ok then answer, why = a, b else why = a end
    end
    if not answer then
        why = tostring(why)
        Cast.note = Skills.name(item.id) .. ": " .. why
        if in_ms then
            early_lost()
        elseif not passing(why) then
            lost[item.id] = now + LOST_MS
            Ways.failed(item.id, of, way, list, why, PATIENCE)
        end
        return false
    end
    Cast.note = nil
    Cast.last_at = now
    Trace.event("sent")
    local hold = item.hold or Skills.is(item.id, "Channel") and CHANNEL_S or nil
    waiting = {
        id = item.id, key = key, vk = way.vk, ticket = answer.ticket, before = current, at = now, till = now + START_MS, uses = Skills.uses(item.id), hold = hold, self = way.me == true, loads = loads,
        early = in_ms and now + in_ms or nil, way = way, list = list, of = of,
    }
    return true
end

function Cast.reset()
    Cast.let_go()
    Invoke.reset()
    if waiting and not waiting.invoked then release(waiting) end
    waiting, swing, swap, Cast.last, last_start = nil, nil, nil, nil, nil
    lost, swap_banned, misses = {}, {}, {}
    Cast.foreign, Cast.note = nil, nil
end

return Cast
