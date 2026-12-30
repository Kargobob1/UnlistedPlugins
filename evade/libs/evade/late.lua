local Shape = require("evade.shape")
local Stats = require("evade.stats")

local Late = { rows = {} }

local TWINS_MS = 150
local FIRST_S, LAST_S = 0.3, 2.4
local FROM = 0.05
local CLOSE = -3
local AFTER_MS = 200
local MOST = 40
local SKIP = { projectile = true, ground = true, delayed = true, area = true, late = true }

local groups = {}

function Late.reset() groups, Late.rows = {}, {} end

local function copy(r)
    return { x = r.x, y = r.y, shape = r.shape, dir = r.dir and { x = r.dir.x, y = r.dir.y }, radius = r.radius, inner_radius = r.inner_radius, arc = r.arc, length = r.length, half_width = r.half_width }
end

local function deepest(g, x, y)
    local best = -math.huge
    for _, r in pairs(g.areas) do best = math.max(best, Shape.depth(r, x, y)) end
    return best
end

function Late.look(now, pos, rows)
    for _, r in ipairs(rows) do
        if not SKIP[r.kind] and r.skill and (r.boss or r.rarity == "rare" or r.rarity == "unique") and r.confidence ~= "unknown" and Shape.known(r) then
            local mine, twin = nil, nil
            for _, g in ipairs(groups) do
                if g.areas[r.id] then mine = g break end
                if g.skill == r.skill and now - g.born <= TWINS_MS then twin = g end
            end
            mine = mine or twin
            if not mine and #groups < MOST then
                mine = { skill = r.skill, born = now, boss = r.boss, rarity = r.rarity, areas = {} }
                groups[#groups + 1] = mine
            end
            if mine then mine.areas[r.id] = copy(r) end
        end
    end
    local out, keep = {}, {}
    for _, g in ipairs(groups) do
        local age = (now - g.born) / 1000
        local due = Stats.late_time(g.skill)
        if due and age >= due and not g.passed then
            g.passed = true
            g.inside = deepest(g, pos.x, pos.y) >= CLOSE
        end
        if age <= LAST_S + AFTER_MS / 1000 then
            keep[#keep + 1] = g
            if due and age < due then
                for id, a in pairs(g.areas) do
                    local r = copy(a)
                    r.id, r.kind, r.skill, r.boss, r.rarity = "late" .. id, "late", g.skill, g.boss, g.rarity
                    r.confidence, r.active, r.permanent, r.hits_in = "learned", false, false, due - age
                    r.hits_player = Shape.depth(r, pos.x, pos.y) >= 0
                    out[#out + 1] = r
                end
            end
        elseif g.inside and not g.hurt then
            Stats.late(g.skill, nil)
        end
    end
    groups, Late.rows = keep, out
end

function Late.near(now, pos)
    local out = {}
    for _, g in ipairs(groups) do
        local age = (now - g.born) / 1000
        if age >= FIRST_S and age <= LAST_S then out[#out + 1] = { g = g, age = age, depth = deepest(g, pos.x, pos.y) } end
    end
    return out
end

function Late.blame(list, share, only)
    if share < FROM then return end
    for _, c in ipairs(list) do
        if not c.g.hurt and (not only or c.g.skill == only) then
            c.g.hurt = true
            Stats.late(c.g.skill, c.age, c.depth, share)
        end
    end
end

return Late
