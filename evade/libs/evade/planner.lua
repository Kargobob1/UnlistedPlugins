local Shape = require("evade.shape")

local Planner = {}

local NEAR, WIDE = 3, 4
local ROLLED = 0.35
local SLACK, HORIZON, STEP = 0.08, 1.6, 0.05
local EARLY = 6
local LONGEST = 90
local DIRS, WALKS = 24, { 3, 6, 10, 15, 21, 28 }
local FAR, BEYOND = 25, 5
Planner.NEAR = NEAR
Planner.harm = nil
local SHARE, TRUST = 0.05, 4
local LIGHTEST, HEAVIEST = 0.1, 8
local TOUCHED = 0.25
local ROLL_COST, LENGTH_COST, REACH_COST = 0.06, 0.001, 0.002

local WAYS = {}
for i = 0, DIRS - 1 do WAYS[i + 1] = { x = math.cos(2 * math.pi * i / DIRS), y = math.sin(2 * math.pi * i / DIRS) } end

function Planner.when(r, depth)
    if r.kind == "ground" then
        local from = r.hits_in or 0
        return from, (r.permanent or not r.lasts) and HORIZON or from + r.lasts
    end
    if r.active then
        if not r.hits_player and depth > 0 then return nil end
        local from = r.reaches_in or 0
        return from, from + (r.lasts or 0)
    end
    if not r.hits_in then return nil end
    return r.hits_in, r.hits_in
end

local function weight(r)
    local w = r.boss and 3 or r.kind == "melee" and 1 or r.kind == "ground" and 0.75 or 1.5
    local share, n = nil, nil
    if Planner.harm and r.kind ~= "ground" then share, n = Planner.harm(r) end
    if share then w = math.clamp((w * TRUST + share / SHARE * n) / (TRUST + n), LIGHTEST, HEAVIEST) end
    return w
end

function Planner.threats(rows, pos, far)
    far = far or FAR
    local out = {}
    for _, r in ipairs(rows) do
        if r.confidence ~= "unknown" and Shape.known(r) then
            local t = { kind = r.kind, shape = r.shape, x = r.x, y = r.y, dir = r.dir, radius = r.radius, inner_radius = r.inner_radius, arc = r.arc, length = r.length, half_width = r.half_width, row = r }
            t.weight = weight(r)
            if r.kind == "projectile" then
                if r.speed and r.speed > 0 and r.radius and r.dir then
                    local dx, dy = pos.x - r.x, pos.y - r.y
                    local along = math.clamp(dx * r.dir.x + dy * r.dir.y, 0, r.length)
                    local off = math.sqrt((dx - r.dir.x * along) ^ 2 + (dy - r.dir.y * along) ^ 2)
                    if off <= far + r.radius then
                        t.vx, t.vy, t.ends = r.dir.x * r.speed, r.dir.y * r.speed, math.min(HORIZON, r.length / r.speed)
                        t.near, t.wide = (r.radius + NEAR) ^ 2, (r.radius + WIDE) ^ 2
                        out[#out + 1] = t
                    end
                end
            else
                local depth = Shape.depth(t, pos.x, pos.y)
                local from, till = Planner.when(r, depth)
                local most = r.kind == "arena" and EARLY or HORIZON
                if from and from <= most and depth > -far then
                    t.from, t.till = math.max(0, from - SLACK), math.min(till + SLACK, most + SLACK)
                    t.weight *= 1 - 0.6 * math.clamp((from - 0.4) / 0.8, 0, 1)
                    out[#out + 1] = t
                end
            end
        end
    end
    local next_one = nil
    for _, t in ipairs(out) do if t.kind == "arena" and (not next_one or t.from < next_one.from) then next_one = t end end
    if next_one then for i = #out, 1, -1 do if out[i].kind == "arena" and out[i] ~= next_one then table.remove(out, i) end end end
    table.sort(out, function(a, b) return a.weight > b.weight end)
    return out
end

local function closest(x, y, vx, vy, seconds)
    local v = vx * vx + vy * vy
    local t = v > 0 and math.clamp(-(x * vx + y * vy) / v, 0, seconds) or 0
    return (x + vx * t) ^ 2 + (y + vy * t) ^ 2
end

local function shot(t, pos, way)
    local grazed = math.huge
    local x, y = pos.x - t.x, pos.y - t.y
    local first = way.len > 0 and math.min(way.wait, t.ends) or t.ends
    local q = closest(x, y, -t.vx, -t.vy, first)
    if first < t.ends then
        x, y = x - t.vx * first, y - t.vy * first
        local walk = math.min(way.len / way.speed, t.ends - first)
        local px, py = way.dx * way.speed, way.dy * way.speed
        local under = closest(x, y, px - t.vx, py - t.vy, walk)
        if way.kind == "roll" then grazed = under else q = math.min(q, under) end
        local rest = t.ends - first - walk
        if rest > 0 then q = math.min(q, closest(x + (px - t.vx) * walk, y + (py - t.vy) * walk, -t.vx, -t.vy, rest)) end
    end
    local hit = q <= t.near and 1 or q <= t.wide and 0.5 or 0
    return math.max(hit, (grazed <= t.near and 1 or grazed <= t.wide and 0.5 or 0) * ROLLED)
end

local CURVE = { 0, 0.3, 0.6, 0.77, 0.87, 0.96, 1 }
local function along(way, seconds)
    if way.len <= 0 then return 0 end
    local part = math.clamp((seconds - way.wait) * way.speed / way.len, 0, 1)
    if way.kind == "roll" then
        local i = math.min(math.floor(part * 6), 5)
        part = CURVE[i + 1] + (CURVE[i + 2] - CURVE[i + 1]) * (part * 6 - i)
    end
    return part * way.len
end
Planner.along = along

local function area(t, pos, way)
    local worst, at = 0, t.from
    if t.kind == "ground" then
        local sum, looks = 0, 0
        repeat
            local s = along(way, at)
            local depth = Shape.depth(t, pos.x + way.dx * s, pos.y + way.dy * s)
            sum, looks = sum + (depth >= -NEAR and 1 or depth >= -WIDE and 0.5 or 0), looks + 1
            at += STEP
        until at > t.till + 1e-6
        return sum > 0 and TOUCHED + (1 - TOUCHED) * sum / looks or 0
    end
    repeat
        local s = along(way, at)
        local depth = Shape.depth(t, pos.x + way.dx * s, pos.y + way.dy * s)
        local hit = depth >= -NEAR and 1 or depth >= -WIDE and 0.5 or 0
        if t.kind == "melee" and way.kind == "roll" and s > 0 and s < way.len then hit *= ROLLED end
        if hit == 1 then return 1 end
        worst = math.max(worst, hit)
        at += STEP
    until at > t.till + 1e-6
    return worst
end

local function cost(pos, way, threats, cap)
    local sum = 0
    for _, t in ipairs(threats) do
        sum += t.weight * (t.vx and shot(t, pos, way) or area(t, pos, way))
        if sum > cap then return sum end
    end
    return sum
end
Planner.cost = cost

local function shelter(t, pos, dir)
    local dx, dy = t.x - pos.x, t.y - pos.y
    if t.shape == "gap" then
        local across = dir.x * t.dir.y - dir.y * t.dir.x
        local len = math.abs(across) > 0.2 and (dx * t.dir.y - dy * t.dir.x) / across or -1
        return len > 1 and len <= LONGEST and len or nil
    end
    local len = dx * dir.x + dy * dir.y
    return len > 1 and len <= LONGEST and math.abs(dx * dir.y - dy * dir.x) < t.radius / 2 and len or nil
end

local STAY = { wait = 0, speed = 0, len = 0, dx = 0, dy = 0, kind = "stay" }
Planner.STAY = STAY

function Planner.ways(s, threats, wait, stay)
    local best, least, walk, roll = STAY, stay, false, false
    local pos, enemy = s.pos, s.enemy
    local function try(way, extra)
        local c = cost(pos, way, threats, least)
        if c == 0 then if way.kind == "walk" then walk = true else roll = true end end
        if c > least then return end
        extra += way.len * LENGTH_COST
        if enemy then
            local gap = math.sqrt((enemy.x - pos.x - way.dx * way.len) ^ 2 + (enemy.y - pos.y - way.dy * way.len) ^ 2)
            extra += math.max(0, gap - s.reach) * REACH_COST
        end
        if c + extra < least then best, least = way, c + extra end
    end
    for _, dir in ipairs(WAYS) do
        local room = s.room(pos, dir.x, dir.y, math.max(WALKS[#WALKS], s.roll.len))
        for _, len in ipairs(WALKS) do
            if len > room then break end
            try({ wait = wait + s.delay, speed = s.speed, len = len, dx = dir.x, dy = dir.y, kind = "walk" }, 0)
        end
        if s.roll.ready and room >= s.roll.len then
            try({ wait = wait + s.delay, speed = s.roll.speed, len = s.roll.len, dx = dir.x, dy = dir.y, kind = "roll" }, ROLL_COST)
        end
    end
    for _, t in ipairs(threats) do
        if t.kind == "arena" and Shape.depth(t, pos.x, pos.y) > -WIDE then
            for _, dir in ipairs(WAYS) do
                local len = shelter(t, pos, dir)
                if len and s.room(pos, dir.x, dir.y, math.ceil(len)) >= math.floor(len) then
                    try({ wait = wait + s.delay, speed = s.speed, len = len, dx = dir.x, dy = dir.y, kind = "walk" }, 0)
                end
            end
        end
    end
    return best, least, walk, roll
end

function Planner.look(s, rows)
    local threats = Planner.threats(rows, s.pos, math.max(FAR, s.roll.len + BEYOND))
    local stay = cost(s.pos, STAY, threats, math.huge)
    if stay == 0 then return { stay = 0, cost = 0, way = STAY, walk = true, roll = true, threats = threats } end
    local way, least, walk, roll = Planner.ways(s, threats, 0, stay)
    return { stay = stay, cost = least, way = way, walk = walk, roll = roll, threats = threats }
end

return Planner
