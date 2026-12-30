local Planner = require("evade.planner")
local Shape = require("evade.shape")

local Wide = {}

local STEP = 0.07
local MARGIN = 3
local BURN, HIT, DEAD = 2, 0.35, 5
local SPARE, DEEP = 0.22, 4
local FAR, NEAR = 0.0004, 0.0012
local KEEP = 0.04
local WORTH = 0.3
local DIRS, WALKS = 24, { 4, 8, 12, 17, 23, 30, 38, 48 }

local function hurt(rows, place, left, sum, least)
    for _, r in ipairs(rows) do
        local at = r.hits_in or 0
        if r.kind == "ground" then
            local t, till = math.max(0, at), math.min(left, at + (r.lasts or 0))
            while t < till and sum < least do
                local step = math.min(STEP, till - t)
                local x, y = place(t + step / 2)
                if Shape.depth(r, x, y) >= -MARGIN then sum += BURN * step end
                t += STEP
            end
        elseif at >= 0 and at < left then
            local x, y = place(at)
            if Shape.depth(r, x, y) >= -MARGIN then sum += HIT end
        end
        if sum >= least then break end
    end
    return sum
end

function Wide.plan(pos, place, spot, s, rows, held, goal)
    local left, best, least = place.left, nil, math.huge
    local function try(way, bonus)
        local px, py = pos.x + way.dx * way.len, pos.y + way.dy * way.len
        local there = way.len > 0 and way.wait + way.len / way.speed or held or 0
        local bx, by = spot.x - px, spot.y - py
        local back = math.sqrt(bx * bx + by * by)
        local ux, uy = back > 0 and bx / back or 0, back > 0 and by / back or 0
        local need = math.max(0, back - DEEP) / s.speed + s.delay
        local go = back > 0.5 and math.max(there, left - SPARE - need) or math.huge
        local c = way.len * FAR + math.max(0, back - 14) * NEAR - (bonus or 0)
        c = hurt(rows, function(t)
            if t < there or go == math.huge then
                local d = Planner.along(way, t)
                return pos.x + way.dx * d, pos.y + way.dy * d
            end
            local d = math.clamp((t - go - s.delay) * s.speed, 0, back)
            return px + ux * d, py + uy * d
        end, left, c, least)
        if c >= least then return c end
        local d = go == math.huge and back or math.clamp((left - 0.05 - go - s.delay) * s.speed, 0, back)
        local over = Shape.depth(place.row, px + ux * d, py + uy * d) + 1
        if over > 0 then c += DEAD + over / s.speed end
        if c < least then
            least, best = c, way
            way.go, way.cost = go, c
        end
        return c
    end
    local wait = math.max(s.delay, held or 0)
    local function walk(x, y, bonus, running)
        local dx, dy = x - pos.x, y - pos.y
        local d = math.sqrt(dx * dx + dy * dy)
        if d < 1 or s.room(pos, dx / d, dy / d, math.ceil(d)) < math.floor(d) then return end
        return try({ dx = dx / d, dy = dy / d, len = d, kind = "walk", wait = running and 0 or wait, speed = s.speed }, bonus)
    end
    local straight = walk(spot.x, spot.y)
    if not straight or straight < WORTH then return nil end
    try({ dx = 0, dy = 0, len = 0, kind = "stay", wait = 0, speed = s.speed }, 0)
    if goal and not goal.roll then walk(goal.x, goal.y, KEEP, not held) end
    for i = 0, DIRS - 1 do
        local x, y = math.cos(2 * math.pi * i / DIRS), math.sin(2 * math.pi * i / DIRS)
        local room = s.room(pos, x, y, WALKS[#WALKS])
        for _, len in ipairs(WALKS) do
            if len > room then break end
            try({ dx = x, dy = y, len = len, kind = "walk", wait = wait, speed = s.speed })
        end
        if s.roll.ready and room >= s.roll.len then try({ dx = x, dy = y, len = s.roll.len, kind = "roll", wait = s.delay, speed = s.roll.speed }, -0.03) end
    end
    return best and best.cost < straight - WORTH and best or nil
end

return Wide
