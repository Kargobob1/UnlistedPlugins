local Arena = require("evade.arena")
local Planner = require("evade.planner")
local Rules = require("evade.rules")
local Shape = require("evade.shape")
local Wide = require("evade.wide")

local Steer = { active = false, arena = false, dodges = 0 }

local PRIORITY, TTL_MS = 20, 400
local WORTH = 1.2
local LOW_WORTH = 0.5
local ANY_WORTH = 0.05
local SPARE = 0.15
local LATELY_MS = 1500
local GAP_MS, STUCK_MS, ROLL_GAP_MS, LONGEST_MS, QUIET_MS = 120, 300, 700, 4000, 2000
local MOVED, THERE = 4, 1.5
local AHEAD_S, BARRED_MS = 0.8, 1500
local HURRY_MS = 160
local FAR_COST, WAY_COST, KEEP = 0.004, 0.002, 0.15
local LATE = 50
local SURE = 0.9
local LEAVE, SPARE_S = 2, 0.7
local LAST_S = 0.25
local HASTE_S, HELD_S = 0.3, 0.2
local DEATH = 10
local DRINK_MS = 300
local INSIDE, NEXT_REACH = 1, 12
local RETURN_S = 2.4
local LEAST_PACE = 5
local NEARER = 6
local LATER_S, LATER_SPARE, BESIDE = 0.15, 0.1, 3
local FLAGS = 0x400
local BOTS = { "lua.pinguupilot-custom.bot_status", "lua.pinguupilot.bot_status" }

local goal, sent_at, rolled_at, began = nil, -math.huge, -math.huge, nil
local ticket, handle, key, key_at = nil, nil, nil, -math.huge
local swing = { seq = nil, at = 0, long = nil, seen = -math.huge }
local bot, bot_at = false, -math.huge
local quiet = -math.huge
local barred = nil
local last = nil
local life_now, drunk_at = nil, -math.huge
local shelter = nil

local function dist(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

local function bot_runs(now)
    if now - bot_at < 1000 then return bot end
    bot_at, bot = now, false
    for _, id in ipairs(BOTS) do
        local ok, s = pcall(core.get_setting, id)
        if ok and type(s) == "string" and s:find("running=true", 1, true) then bot = true end
    end
    return bot
end

local function let_go()
    if handle then pcall(core.movement.release_request, handle) end
    goal, handle = nil, nil
end

function Steer.stop()
    let_go()
    began, last, barred, shelter = nil, nil, nil, nil
    if Steer.active and core.actor then core.actor.release() end
    Steer.active = false
end

local function drink()
    local now = core.get_update_time()
    if not Rules.flask or not life_now or life_now >= Rules.flask or now - drunk_at < DRINK_MS then return end
    drunk_at = now
    local me = core.object_manager.get_local_player()
    if not me or me:has_buff("flask_effect_life") == true or me:has_buff("grace_period") == true then return end
    for _, f in ipairs(core.flasks.get() or {}) do
        local full = f.charges == nil or f.per_use == nil or f.charges >= f.per_use
        if (f.type == "life" or f.type == "hybrid") and full and f.ready ~= false then
            core.flasks.activate(f.slot)
            return
        end
    end
end

local function hold()
    local ok = not core.actor or core.actor.claim({ priority = PRIORITY, ttl_ms = TTL_MS, reason = "ExEvade is dodging" }) ~= nil
    if ok and not Steer.active then Steer.dodges += 1 end
    Steer.active = ok
    if ok and core.actor then drink() end
    return ok
end

local function swinging(act, now)
    local s = act.busy and act.attacking ~= false and act.moving ~= true and act.skill or nil
    if not s or tostring(act.action or ""):lower():find("move", 1, true) then return nil end
    local ms = tonumber(s.attack_time_ms) or 0
    if ms <= 0 then ms = tonumber(s.cast_time_ms) or 0 end
    if ms <= 0 then return nil end
    local seq = act.sequence or act.action_start_token
    if swing.seq ~= seq then swing.seq, swing.at = seq, now end
    swing.long, swing.seen = math.min(ms / 1000, 2), now
    if act.released == true then return nil end
    local left = swing.long - (now - swing.at) / 1000
    return left > 0 and left or nil
end

local function dodge_key(now)
    if key and now - key_at < 10000 then return key end
    key_at = now
    local g = core.movement.get_sprint_guard()
    key = g and (g.roll_key or g.instance_id) or nil
    if key then return key end
    for _, s in ipairs(core.skill_book.get_skills() or {}) do
        if tostring(s.id):lower():find("dodge", 1, true) then key = s.skill_key or s.instance_id break end
    end
    return key
end

local function refuse(now)
    goal, sent_at = nil, now
end

local function send(way, pos, now)
    local x, y = pos.x + way.dx * way.len, pos.y + way.dy * way.len
    local w = core.nav.grid_to_world(x, y)
    local ctx = core.combat.get_context(bot_runs(now) and { unattended = true } or nil)
    if not w or not ctx then return refuse(now) end
    if way.kind == "roll" then
        local k = dodge_key(now)
        if not k then return refuse(now) end
        local r = core.combat.use_skill(k, w, ctx, { flags = FLAGS })
        if not r then return refuse(now) end
        core.combat.release_skill(r.instance_id or k, { queued = true })
        ticket, rolled_at = r.ticket, now
    else
        local r = core.combat.move_to(w, ctx, { flags = FLAGS })
        if not r then return refuse(now) end
        ticket, handle = r.ticket, r.handle
    end
    goal, sent_at = { x = x, y = y, roll = way.kind == "roll" }, now
    last = { t = now, x = pos.x, y = pos.y }
end

local function poll()
    if not ticket then return end
    local receipt, why = core.combat.poll_action(ticket)
    if not receipt and why == "pending" then return end
    ticket = nil
    if not receipt then goal = nil end
end

local function serious(plan, life, pos)
    local list, rank, must = {}, 0, false
    local spare = life - Rules.now.keep / 100
    for i = #plan.threats, 1, -1 do
        local t = plan.threats[i]
        local counts, r, any, need = Rules.counts(t, life, spare)
        if counts then table.insert(list, 1, t) end
        if (r > rank or any and not must or need > 0) and Planner.cost(pos, Planner.STAY, { t }, math.huge) > 0 then
            rank, must, spare = math.max(rank, r), must or any, spare - need
        end
    end
    return list, rank, must
end

local function worth(plan, pos, list)
    local arena = false
    local gain = Planner.cost(pos, Planner.STAY, list, math.huge) - Planner.cost(pos, plan.way, list, math.huge)
    for _, t in ipairs(list) do
        if t.kind == "arena" and Planner.cost(pos, Planner.STAY, { t }, math.huge) > 0 then arena = true end
    end
    return gain, arena
end

local function wait_here(now, pos, plan, s, list, least)
    if barred and now - barred.at > BARRED_MS then
        quiet, barred = now + BARRED_MS, nil
        return false
    end
    local to = barred
    if not to then
        local way = now >= quiet and #list > 0 and core.movement.get_pathfinding() or nil
        to = way and way.moving and way.dest or nil
    end
    local d = to and dist(pos, to) or 0
    if d <= THERE then return false end
    local way = { wait = 0, speed = s.speed, len = math.min(d, s.speed * AHEAD_S), dx = (to.x - pos.x) / d, dy = (to.y - pos.y) / d, kind = "walk" }
    if Planner.cost(pos, way, list, math.huge) < least then return false end
    if not hold() then return false end
    if not barred then
        barred = { x = to.x, y = to.y, at = now }
        send({ dx = way.dx, dy = way.dy, len = 1, kind = "walk" }, pos, now)
        goal = nil
    end
    return true
end

local function pace(now, pos, to, ms)
    if not last or now - last.t < ms then return nil end
    local p = (dist(last, to) - dist(pos, to)) / (now - last.t) * 1000
    last = { t = now, x = pos.x, y = pos.y }
    return p
end

local function choose(pos, place, s, others)
    local best, least = nil, math.huge
    for _, p in ipairs(place.spots) do
        local d = dist(pos, p)
        local over = d / s.speed + s.delay - place.left
        local c = p.far * FAR_COST + d * WAY_COST + (over > 0 and LATE + over * LATE or 0)
        if shelter and dist(shelter, p) < 1 then c -= KEEP end
        if c < least then
            local way = d > 0.5 and { wait = s.delay, speed = s.speed, len = d, dx = (p.x - pos.x) / d, dy = (p.y - pos.y) / d, kind = "walk" } or Planner.STAY
            c += Planner.cost(pos, way, others, least - c)
            if c < least then best, least = p, c end
        end
    end
    shelter = { x = best.x, y = best.y }
    return best, least
end

local function too_far(pos, way, place, s)
    local a = place.after
    if not a then return 0 end
    local need = (math.sqrt((a.x - pos.x - way.dx * way.len) ^ 2 + (a.y - pos.y - way.dy * way.len) ^ 2) - NEXT_REACH) / s.speed
    local over = need - (a.left - way.wait - way.len / way.speed)
    return over > 0 and WORTH + math.min(over, 1) or 0
end

local function lands_safe(pos, way, place)
    for _, off in ipairs({ -0.12, 0, 0.1 }) do
        local s = Planner.along(way, place.left + off)
        if Shape.depth(place.row, pos.x + way.dx * s, pos.y + way.dy * s) > -INSIDE then return false end
    end
    return true
end

local function gets_back(pos, way, place, s, spare)
    local out = math.max(0, Shape.depth(place.row, pos.x + way.dx * way.len, pos.y + way.dy * way.len)) + INSIDE
    local walk = way.len > 0 and way.wait + way.len / way.speed or 0
    return walk + out / s.speed + s.delay + (spare or SPARE_S) <= place.left
end

local function leap(pos, place, to, s, others, arena, held, late)
    local d, len = dist(pos, to), s.roll.len
    local dx, dy = (to.x - pos.x) / d, (to.y - pos.y) / d
    local function roll(x, y) return { wait = s.delay, speed = s.roll.speed, len = len, dx = x, dy = y, kind = "roll" } end
    if late and not held and d >= len - 2 then
        return s.room(pos, dx, dy, len) >= len and roll(dx, dy) or nil
    end
    if held and d >= len - 2 then
        return held + d / s.speed > place.left - HASTE_S and s.room(pos, dx, dy, len) >= len and roll(dx, dy) or nil
    end
    local all = others
    if arena and place.left < RETURN_S then
        all = table.clone(others)
        all[#all + 1] = table.clone(arena)
        all[#all].weight = DEATH
    end
    if held then
        local soon = math.huge
        for _, t in ipairs(all) do
            if t.from and t.from < soon and Planner.cost(pos, Planner.STAY, { t }, math.huge) >= LOW_WORTH then soon = t.from end
        end
        if held + d / s.speed < soon - HASTE_S then return nil end
    end
    local best, least = nil, Planner.cost(pos, Planner.STAY, all, math.huge) - LOW_WORTH
    for i = 0, 24 do
        local x, y = dx, dy
        if i > 0 then x, y = math.cos(math.pi * i / 12), math.sin(math.pi * i / 12) end
        if s.room(pos, x, y, len) >= len then
            local way = roll(x, y)
            local c = not lands_safe(pos, way, place) and not gets_back(pos, way, place, s) and math.huge or too_far(pos, way, place, s)
            if c < least then c += Planner.cost(pos, way, all, least - c) end
            if c < least then best, least = way, c end
        end
    end
    return best
end

local function rolls_later(pos, place, to, s)
    if not Arena.wide or not s.roll.ready then return false end
    local d = dist(pos, to)
    local step = s.speed * LATER_S
    if d <= step then return false end
    local x, y = pos.x + (to.x - pos.x) / d * step, pos.y + (to.y - pos.y) / d * step
    local burns = false
    for _, r in ipairs(Arena.rows) do
        burns = burns or r.kind == "ground"
        if r.kind == "ground" and (Shape.depth(r, pos.x, pos.y) > -BESIDE or Shape.depth(r, x, y) > -BESIDE) then return false end
    end
    if not burns then return false end
    local gets = Planner.along({ kind = "roll", len = s.roll.len, speed = s.roll.speed, wait = 0 }, place.left - LATER_S - s.delay - LATER_SPARE)
    return gets >= math.max(0, Shape.depth(place.row, pos.x, pos.y)) + INSIDE
end

local function run(now, pos, place, to, s, others, arena, left)
    barred, began = nil, nil
    if not hold() then return let_go() end
    local d = dist(pos, to)
    if d <= THERE then goal = nil return end
    local on = goal and not goal.roll and dist(goal, to) < MOVED
    local p = on and pace(now, pos, to, HURRY_MS) or nil
    local stuck = p ~= nil and p < LEAST_PACE
    local late = (math.max(0, Shape.depth(place.row, pos.x, pos.y)) + INSIDE) / s.speed + s.delay > place.left and not (not left and not stuck and rolls_later(pos, place, to, s))
    if on and not left and not stuck and not late then return end
    if s.roll.ready and now - rolled_at >= ROLL_GAP_MS and (left or stuck or late) then
        local way = leap(pos, place, to, s, others, arena, left or stuck and HELD_S or nil, late)
        if way then return send(way, pos, now) end
    end
    if now - sent_at < GAP_MS or on and not left and not stuck then return end
    send({ dx = (to.x - pos.x) / d, dy = (to.y - pos.y) / d, len = d, kind = "walk" }, pos, now)
end

local function wait_near(now, pos, spot, s, others)
    began, barred = nil, nil
    if not hold() then return let_go() end
    local d = dist(pos, spot)
    local dx, dy = (spot.x - pos.x) / d, (spot.y - pos.y) / d
    for len = math.floor(d), NEARER, -2 do
        local way = { wait = s.delay, speed = s.speed, len = len, dx = dx, dy = dy, kind = "walk" }
        if Planner.cost(pos, way, others, 0) == 0 then
            if now - sent_at >= GAP_MS and not (goal and dist(goal, { x = pos.x + dx * len, y = pos.y + dy * len }) < MOVED) then send(way, pos, now) end
            return
        end
    end
    let_go()
end

local function leave(now, pos, plan, s)
    began, barred = nil, nil
    if not hold() then return let_go() end
    local way = plan.way
    if way.len == 0 or now - sent_at < GAP_MS then return end
    if way.kind == "walk" and goal and not goal.roll then
        local d = dist(pos, goal)
        if d > THERE then
            local on = { wait = 0, speed = s.speed, len = d, dx = (goal.x - pos.x) / d, dy = (goal.y - pos.y) / d, kind = "walk" }
            local p = pace(now, pos, goal, STUCK_MS)
            if Planner.cost(pos, on, plan.threats, plan.cost + SPARE) <= plan.cost + SPARE and (not p or p >= LEAST_PACE) then return end
        end
    end
    send(way, pos, now)
end

local function round_it(now, pos, place, spot, s, left)
    if not left and rolls_later(pos, place, spot, s) then return false end
    local ask = { speed = s.speed, delay = s.delay, room = s.room, roll = { len = s.roll.len, speed = s.roll.speed, ready = s.roll.ready and now - rolled_at >= ROLL_GAP_MS } }
    local known = {}
    for _, r in ipairs(Arena.rows) do if r.kind ~= "arena" then known[#known + 1] = r end end
    local way = Wide.plan(pos, place, spot, ask, known, left, goal)
    if not way then return false end
    began, barred = nil, nil
    if not hold() then let_go() return true end
    if way.len == 0 then return true end
    local to = { x = pos.x + way.dx * way.len, y = pos.y + way.dy * way.len }
    if way.kind == "walk" and goal and not goal.roll and dist(goal, to) < MOVED then
        local p = pace(now, pos, goal, HURRY_MS)
        if not p or p >= LEAST_PACE then return true end
    end
    if now - sent_at >= GAP_MS then send(way, pos, now) end
    return true
end

function Steer.look(now, act, pos, plan, s, life, rolling, drops)
    poll()
    local left = swinging(act, now)
    local input = core.input.get_state()
    if input.paused or input.game_paused then return Steer.stop() end
    if rolling then
        if Steer.active then hold() end
        return
    end
    life_now = drops
    local list, rank, must = serious(plan, life, pos)
    local least = must and ANY_WORTH or life <= Rules.now.keep / 100 and LOW_WORTH or WORTH
    local place = Rules.now.arena and Arena.place(pos, s.speed) or nil
    if s.roll.ready and not Rules.rolls(place and 4 or rank) then
        s = table.clone(s)
        s.roll = table.clone(s.roll)
        s.roll.ready = false
        if plan.way.kind == "roll" then
            plan = table.clone(plan)
            plan.way, plan.cost = Planner.ways(s, plan.threats, 0, plan.stay)
        end
    end
    Steer.arena = place ~= nil
    if place then
        local others, arena = {}, nil
        for _, t in ipairs(list) do if t.kind == "arena" then arena = t else others[#others + 1] = t end end
        local spot, price = choose(pos, place, s, others)
        local least_price, spare = LEAVE, SPARE_S
        for _, t in ipairs(others) do
            if Shape.depth(t, spot.x, spot.y) > 0 then
                if t.kind == "ground" then spare = LAST_S end
                if t.row.confidence == "learned" then least_price = SURE end
            end
        end
        local outside = false
        if price >= least_price then
            local foot = { pos = s.pos, speed = s.speed, delay = s.delay, room = s.room, roll = { len = s.roll.len, speed = s.roll.speed, ready = false } }
            plan = { threats = others, stay = Planner.cost(pos, Planner.STAY, others, math.huge), way = Planner.STAY, cost = 0 }
            if plan.stay > 0 then plan.way, plan.cost = Planner.ways(foot, others, 0, plan.stay) end
            outside = plan.cost < price - LOW_WORTH and gets_back(pos, plan.way, place, foot, spare)
            if s.roll.ready and now - rolled_at >= ROLL_GAP_MS and (left or not outside or plan.cost > LOW_WORTH) then
                local way, c = Planner.ways(s, others, 0, price)
                if way.kind == "roll" and c < (outside and not left and plan.cost or price) - LOW_WORTH and gets_back(pos, way, place, s, spare) then
                    plan.way, plan.cost, outside = way, c, true
                end
            end
        end
        local free = place.left - dist(pos, spot) / s.speed - s.delay - (left or 0) > Rules.now.spare and not Arena.wide
        if outside then
            if plan.stay > 0 then return leave(now, pos, plan, s) end
            if free and spare ~= LAST_S then return Steer.stop() end
            return wait_near(now, pos, spot, s, others)
        end
        if Arena.wide and round_it(now, pos, place, spot, s, left) then return end
        if not free or price >= least_price then return run(now, pos, place, spot, s, others, arena, left) end
        plan = { threats = others, stay = Planner.cost(pos, Planner.STAY, others, math.huge), way = Planner.STAY, cost = 0 }
        if plan.stay > 0 then plan.way, plan.cost = Planner.ways(s, others, 0, plan.stay) end
        if plan.way.len > 0 and not gets_back(pos, plan.way, place, s) then return run(now, pos, place, spot, s, others, arena, left) end
        list = others
    else
        shelter = nil
    end
    if plan.stay == 0 then
        if not wait_here(now, pos, plan, s, list, least) then Steer.stop() end
        return
    end
    barred = nil
    local gain, arena = worth(plan, pos, list)
    local best = plan.way
    if best.len == 0 and not goal then return Steer.stop() end
    if now < quiet and not arena then return end
    if not goal and gain < least and not arena then return Steer.stop() end
    began = began or now
    if now - began > LONGEST_MS and not arena then
        quiet = now + QUIET_MS
        return Steer.stop()
    end

    if not goal and Rules.now.swing then
        local long = now - swing.seen < LATELY_MS and swing.long or nil
        local function after(wait) return select(2, Planner.ways(s, plan.threats, wait, plan.stay)) <= plan.cost + SPARE end
        if long and not arena and after((left or 0) + long) then return Steer.stop() end
        if left and after(left) then
            hold()
            return
        end
    end
    if not hold() then return let_go() end

    if goal and not goal.roll then
        local d = dist(pos, goal)
        if d > THERE then
            local way = { wait = 0, speed = s.speed, len = d, dx = (goal.x - pos.x) / d, dy = (goal.y - pos.y) / d, kind = "walk" }
            local fine = Planner.cost(pos, way, plan.threats, plan.cost + SPARE) <= plan.cost + SPARE
            local p = pace(now, pos, goal, STUCK_MS)
            if fine and (not p or p >= LEAST_PACE) then return end
            if fine and now - sent_at >= GAP_MS then return send(way, pos, now) end
        end
    end
    local way = best
    if way.len == 0 or now - sent_at < GAP_MS or way.kind == "roll" and now - rolled_at < ROLL_GAP_MS then return end
    if goal and not goal.roll and way.kind == "walk" and dist(goal, { x = pos.x + way.dx * way.len, y = pos.y + way.dy * way.len }) < MOVED and now - sent_at < STUCK_MS then return end
    send(way, pos, now)
end

return Steer
