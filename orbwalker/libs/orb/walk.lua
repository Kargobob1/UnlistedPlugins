local Lease = require("orb.lease")

local Walk = {}

local EVERY_MS, STUCK_MS, ANSWER_MS = 200, 400, 1500
local AHEAD = 28
local ALMOST = 8
local TURN = math.cos(math.rad(22))
local STEER_MS = 100
local MOVED = 4

local ticket, handle = nil, nil
local sent_at, goal = -math.huge, nil
local pressed = false

Walk.note = nil
Walk.orders, Walk.refused = 0, 0

function Walk.cursor(me)
    local c, p = core.input.get_cursor_world(), me:get_position()
    if not c or not c.grid or not p then return nil, 0 end
    local dx, dy = c.grid.x - p.x, c.grid.y - p.y
    return { x = c.x, y = c.y, z = c.z, gx = c.grid.x, gy = c.grid.y, px = p.x, py = p.y }, math.sqrt(dx * dx + dy * dy)
end

local function refuse(why)
    Walk.note, goal = tostring(why), nil
    Walk.refused += 1
end

local function open_ticket(now)
    if not ticket then return false end
    local receipt, why = core.combat.poll_action(ticket)
    if not receipt and why == "pending" and now - sent_at < ANSWER_MS then return true end
    ticket = nil
    if receipt then Walk.note = nil else refuse(why) end
    return false
end

local function on_the_way(point)
    if not goal then return false end
    if point.exact then return (goal.gx - point.gx) ^ 2 + (goal.gy - point.gy) ^ 2 <= MOVED ^ 2 end
    local gx, gy = goal.gx - point.px, goal.gy - point.py
    local cx, cy = point.gx - point.px, point.gy - point.py
    local left, want = math.sqrt(gx * gx + gy * gy), math.sqrt(cx * cx + cy * cy)
    if left < ALMOST or want < 0.5 then return false end
    return (gx * cx + gy * cy) / (left * want) >= TURN
end

local function reach_out(point)
    if point.exact then return { x = point.x, y = point.y, z = point.z }, point.gx, point.gy end
    local dx, dy = point.gx - point.px, point.gy - point.py
    local d = math.sqrt(dx * dx + dy * dy)
    if d < AHEAD and d > 0.5 then
        local x, y = math.floor(point.px + dx / d * AHEAD + 0.5), math.floor(point.py + dy / d * AHEAD + 0.5)
        local ray = core.nav.raycast({ x = point.px, y = point.py }, { x = x, y = y }, { layer = "walk" })
        local w = ray and not ray.blocked and core.nav.grid_to_world(x, y)
        if w then return { x = w.x, y = w.y, z = w.z }, x, y end
    end
    return { x = point.x, y = point.y, z = point.z }, point.gx, point.gy
end

function Walk.go(point, moving, now)
    if open_ticket(now) then return end
    if handle then
        if now - sent_at < STEER_MS then return end
    else
        if now - sent_at < EVERY_MS then return end
        if on_the_way(point) and (moving or now - sent_at < STUCK_MS) then return end
    end
    local ctx = core.combat.get_context()
    if not ctx or not Lease.hold() then return end
    local to, gx, gy = reach_out(point)
    local answer, why = nil, nil
    if handle then answer = core.movement.update_request(handle, to, ctx) end
    if answer and (answer.state == "arrived" or answer.state == "cancelled" or answer.state == "failed") then answer = nil end
    if not answer then
        handle = nil
        answer, why = core.combat.move_to(to, ctx)
        Walk.orders += 1
        if answer then
            ticket, handle = answer.ticket, answer.handle
            pressed = handle == nil
        end
    end
    Lease.open()
    sent_at = now
    if answer then goal = { gx = gx, gy = gy } else refuse(why) end
end

function Walk.again() goal, sent_at = nil, -math.huge end

local function let_go()
    if handle then pcall(core.movement.release_request, handle) end
    handle, goal = nil, nil
end

function Walk.pause() let_go() end

function Walk.stop()
    let_go()
    if not pressed then return end
    pressed = false
    for _, row in ipairs(core.skill_book.get_skills() or {}) do
        if tostring(row.id):lower() == "move" then
            pcall(core.combat.release_skill, row.skill_key or row.instance_id, { queued = true })
            return
        end
    end
end

return Walk
