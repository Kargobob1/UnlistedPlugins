local Targets = {}

local RANK = { normal = 1, magic = 2, rare = 3, unique = 4 }
local KEEP = 500
local SIGHT_CHECKS = 8
local ROWS, ROWS_FAR, WIDE = 40, 70, 50
local TRY_CASTS, TRY_MS, SKIP_MS = 6, 8000, 20000

local current = nil
local seen, seen_from = {}, nil
local around = {}
local locked = nil
local FAR = 20
local LOCK_RANGE, LOCK_NEAR = 90, 15
local FOLLOW_NEAR = 15
local tries, skipped = {}, {}

local function size_of(entity)
    local size = entity:get_object_size()
    return size and (size.footprint or size.size) or 0
end

local function can_hurt(row)
    local e = row.entity
    if not e or row.targetable == false or row.health_percent ~= nil and row.health_percent <= 0 then return false end
    if tostring(e:get_path() or ""):find("TormentedSpirits", 1, true) then return false end
    return e:is_alive() ~= false and e:is_targetable() == true and e:cannot_be_damaged() ~= true
end

local function in_sight(from, row)
    local dx, dy = from.x - row.x, from.y - row.y
    local d = math.sqrt(dx * dx + dy * dy)
    local to = { x = row.x, y = row.y }
    if row.size >= 8 and d > row.size then to = { x = row.x + dx / d * row.size, y = row.y + dy / d * row.size } end
    local ray = core.nav.raycast(from, to, { layer = "projectile" })
    return not ray or not ray.blocked
end

function Targets.pick(me, range, mode, now)
    local from = me:get_position()
    local rows = from and core.combat.get_threats({ range = range + 25, limit = range > WIDE and ROWS_FAR or ROWS })
    if not rows then
        current, seen, around = nil, {}, {}
        return nil
    end
    local cursor = mode == 2 and core.input.get_cursor_world() or nil
    local list = {}
    seen, seen_from, around = list, from, {}
    local lock = Targets.locked()
    for _, row in ipairs(rows) do
        if not (skipped[row.id] and now < skipped[row.id]) and can_hurt(row) then
            row.size = size_of(row.entity)
            row.gap = math.max(0, row.distance - row.size)
            if row.gap <= range + FAR then around[#around + 1] = row end
            if row.gap <= range then
                local score = -row.distance
                if mode == 0 then
                    score += (RANK[row.rarity] or 1) * 1000
                elseif cursor and cursor.grid then
                    score = -math.sqrt((row.x - cursor.grid.x) ^ 2 + (row.y - cursor.grid.y) ^ 2)
                end
                if row.id == current then score += mode == 0 and KEEP or 6 end
                if lock and row.id == lock.id then score += 1e6 end
                list[#list + 1] = { row = row, score = score }
            end
        end
    end
    table.sort(list, function(a, b) return a.score > b.score end)
    local blocked = {}
    local function first_in_sight()
        local checks = 0
        for _, item in ipairs(list) do
            local row = item.row
            if not blocked[row.id] then
                if in_sight(from, row) then return row end
                blocked[row.id] = true
                checks += 1
                if checks >= SIGHT_CHECKS then return nil end
            end
        end
    end
    local row = first_in_sight()
    if not row and #list > SIGHT_CHECKS then
        table.sort(list, function(a, b) return a.row.distance < b.row.distance end)
        row = first_in_sight()
    end
    if row then
        current = row.id
        local t = tries[row.id]
        if t and row.health_percent and row.health_percent < t.life then tries[row.id] = nil end
        return row
    end
    current = nil
    return nil
end

function Targets.locked()
    if locked and (not locked.entity:is_valid() or locked.entity:is_alive() == false) then locked = nil end
    return locked
end

function Targets.hovered()
    local e = core.object_manager.get_hovered_entity()
    local id = e and e:get_id()
    for _, row in ipairs(id and around or {}) do
        if row.id == id then return true end
    end
    return false
end

function Targets.toggle_lock()
    local cursor, before = core.input.get_cursor_world(), Targets.locked()
    local hovered = core.object_manager.get_hovered_entity()
    local under = hovered and hovered:get_id()
    local best, best_d = nil, LOCK_NEAR
    for _, row in ipairs(core.combat.get_threats({ range = LOCK_RANGE, limit = 60 }) or {}) do
        if can_hurt(row) then
            local d = row.id == under and -1 or cursor and cursor.grid and math.sqrt((row.x - cursor.grid.x) ^ 2 + (row.y - cursor.grid.y) ^ 2) or math.huge
            if d < best_d then best, best_d = row, d end
        end
    end
    locked = best and not (before and before.id == best.id) and { id = best.id, entity = best.entity, name = best.entity:get_name() or "Enemy" } or nil
    return locked
end

function Targets.follow(point)
    local best, best_score = nil, -math.huge
    local mine = (point.gx - point.px) ^ 2 + (point.gy - point.py) ^ 2
    for _, row in ipairs(around) do
        local d = (row.x - point.gx) ^ 2 + (row.y - point.gy) ^ 2
        if d < mine and d <= FOLLOW_NEAR ^ 2 then
            local score = -math.sqrt(d) + (row.id == current and 50 or 0) + (locked and row.id == locked.id and 1000 or 0)
            if score > best_score then best, best_score = row, score end
        end
    end
    return best
end

function Targets.nearest(other)
    local best = nil
    for _, entry in ipairs(seen) do
        local row = entry.row
        if row.id ~= other.id and (not best or row.gap < best.gap) then best = row end
    end
    return best and best.gap < other.gap and in_sight(seen_from, best) and best or nil
end

function Targets.used(row, now)
    if not row.health_percent then return end
    local t = tries[row.id]
    if not t then
        t = { n = 0, at = now, life = row.health_percent }
        tries[row.id] = t
    end
    t.n += 1
    if t.n >= TRY_CASTS and now - t.at >= TRY_MS then
        tries[row.id], skipped[row.id] = nil, now + SKIP_MS
        core.log("ExOrb: " .. tostring(row.entity:get_name() or row.variety) .. " takes no damage, leaving it alone for a while")
    end
end

function Targets.forget() current, seen, around, tries, skipped, locked = nil, {}, {}, {}, {}, nil end

return Targets
