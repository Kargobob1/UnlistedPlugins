local Damage = require("evade.damage")
local Late = require("evade.late")
local Own = require("evade.own")
local Planner = require("evade.planner")
local Shape = require("evade.shape")
local Stats = require("evade.stats")

local Watch = {}

local SETTLE_MS, KEEP_MS = 650, 2600
local EARLY_MS, LATE_MS = 60, 250
local NEXT_HIT_MS, LAST_MS = 150, 100
local CLOSE, SIGHT = -3, -8
local LEAST, SURE = 0.01, 0.03
local STEADY_MS, STEADY = 600, 4

local tracked, impacts, losses = {}, {}, {}
local before, vitals_at = nil, -math.huge
local drain = {}
local was = nil

function Watch.reset()
    tracked, impacts, losses = {}, {}, {}
    before, drain, was = nil, {}, nil
end

local function measure(r, pos)
    if r.kind == "projectile" then
        if not r.speed or r.speed <= 0 or not r.dir or not r.radius or not r.length then return nil end
        local dx, dy = pos.x - r.x, pos.y - r.y
        local along = dx * r.dir.x + dy * r.dir.y
        if along <= 0 or along > r.length then return nil end
        return along / r.speed
    end
    return Planner.when(r, Shape.depth(r, pos.x, pos.y))
end

local function plain(r)
    return { kind = r.kind, shape = r.shape, x = r.x, y = r.y, dir = r.dir and { x = r.dir.x, y = r.dir.y }, radius = r.radius, inner_radius = r.inner_radius, arc = r.arc, length = r.length, half_width = r.half_width }
end

local function land(t, now, pos, rolling)
    t.done = true
    local at = pos
    if was and t.due < now and now > was.t then
        local f = math.clamp((t.due - was.t) / (now - was.t), 0, 1)
        at = { x = was.x + (pos.x - was.x) * f, y = was.y + (pos.y - was.y) * f }
    end
    local r, depth = t.row, nil
    if r.kind == "projectile" then
        local dx, dy = at.x - r.x, at.y - r.y
        depth = r.radius - math.abs(dx * r.dir.y - dy * r.dir.x)
    else
        depth = Shape.depth(r, at.x, at.y)
    end
    if depth < SIGHT then return end
    impacts[#impacts + 1] = { due = t.due, depth = depth, rolling = rolling, kind = t.kind, skill = t.skill, boss = t.boss, rarity = t.rarity, points = t.points, spell = t.spell }
end

local function follow(now, pos, rolling, rows)
    local here = {}
    for _, r in ipairs(rows) do
        if r.kind ~= "ground" and r.confidence ~= "unknown" and Shape.known(r) then
            local key = tostring(r.id) .. r.kind .. (r.active and "+" or "") .. (r.kind == "delayed" and math.floor(r.x) .. "," .. math.floor(r.y) or "")
            if not here[key] then
                here[key] = true
                local secs = measure(r, pos)
                local due = secs and now + secs * 1000
                local t = tracked[key]
                if t and due and due > t.due + NEXT_HIT_MS and due > now + 50 and (t.done or t.due <= now + LAST_MS) then
                    if not t.done then land(t, now, pos, rolling) end
                    t = nil
                end
                if not t and due then
                    t = { due = due, kind = r.kind, skill = r.skill, boss = r.boss == true, rarity = r.rarity }
                    tracked[key] = t
                end
                if t and not t.done then
                    if due then t.due, t.row = due, plain(r) end
                    if not t.points then t.points, t.spell = Damage.raw(r) end
                    if t.due <= now then land(t, now, pos, rolling) end
                end
            end
        end
    end
    for key, t in pairs(tracked) do
        if not here[key] then
            if not t.done and t.due <= now + LAST_MS then land(t, now, pos, rolling) end
            tracked[key] = nil
        end
    end
end

function Watch.vitals(now, v, rows, pos)
    local pool = math.max(0, v.life.current) + math.max(0, v.energy_shield and v.energy_shield.current or 0) + math.max(0, v.ward and v.ward.current or 0)
    local most = v.life.max + (v.energy_shield and v.energy_shield.max or 0) + (v.ward and v.ward.max or 0)
    local lost = before and now - vitals_at < 300 and most > 0 and (before - pool) / most or 0
    if lost > 0 then lost = lost - Own.share(lost * most, now - vitals_at, now) / most end
    before, vitals_at = pool, now
    local lately = {}
    for _, t in ipairs(drain) do if now - t < STEADY_MS then lately[#lately + 1] = t end end
    drain = lately
    local steady = #drain >= STEADY
    if lost > 0.001 then drain[#drain + 1] = now end
    if steady and lost > 0 then
        for i = #losses, 1, -1 do if not losses[i].done and losses[i].share < SURE and now - losses[i].t < STEADY_MS then table.remove(losses, i) end end
    end
    if lost >= (steady and SURE or LEAST) then
        local l = { t = now, share = lost, late = Late.near(now, pos) }
        for _, r in ipairs(rows) do
            if r.kind == "ground" and Shape.known(r) and Shape.depth(r, pos.x, pos.y) >= -1 then l.ground = true end
        end
        losses[#losses + 1] = l
    end
end

function Watch.look(now, pos, rolling, rows)
    follow(now, pos, rolling, rows)
    was = { t = now, x = pos.x, y = pos.y }
end

local function explain(l)
    local cause = nil
    for _, i in ipairs(impacts) do
        local late = l.t - i.due
        if late >= -EARLY_MS and late <= LATE_MS and i.depth >= CLOSE and (not cause or i.depth > cause.depth) then cause = i end
    end
    if not cause then
        if not l.ground then Late.blame(l.late, l.share) end
    elseif cause.kind == "late" then
        Late.blame(l.late, l.share, cause.skill)
    end
end

local function check(i)
    local mine = false
    for _, o in ipairs(impacts) do
        if o == i then
            mine = true
        elseif i.skill and o.skill == i.skill and o.kind == i.kind and math.abs(o.due - i.due) <= LATE_MS then
            if o.depth > i.depth or o.depth == i.depth and not mine then return end
        elseif math.abs(o.due - i.due) <= LATE_MS + EARLY_MS and o.depth >= CLOSE then return end
    end
    if i.depth < CLOSE or i.rolling then return end
    local share = 0
    for _, l in ipairs(losses) do
        local ms = l.t - i.due
        if ms >= -EARLY_MS and ms <= LATE_MS then share = l.share break end
    end
    Stats.harmed(i, share)
    Damage.learn(i.points, i.spell, share)
end

local function drop(list, now, field)
    local n = 0
    while list[n + 1] and now - list[n + 1][field] > KEEP_MS do n += 1 end
    if n > 0 then table.move(list, n + 1, #list + n, 1) end
end

function Watch.settle(now)
    for _, l in ipairs(losses) do
        if not l.done and now - l.t > SETTLE_MS then l.done = true explain(l) end
    end
    for _, i in ipairs(impacts) do
        if not i.done and now - i.due > SETTLE_MS then i.done = true check(i) end
    end
    drop(losses, now, "t")
    drop(impacts, now, "due")
end

return Watch
