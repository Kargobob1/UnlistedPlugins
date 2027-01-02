local Kinds = require("sort.kinds")
local Plan = {}

local FRESH = 12
local FULL, OWN, FEW = 0.92, 20, 12

local function first_special(tabs, kind, row, refused, types)
    for _, want in ipairs(types or {}) do
        for _, t in ipairs(tabs) do
            if t.special and t.type:find(want, 1, true) and not refused[t.key .. "|" .. row.slot_id] and (not t.slots or t.slots[row.id]) and not (t.unsure and want ~= types[1]) then return t end
        end
    end
    return nil
end

local function pinned(tabs, memory, kind)
    local key = memory.pins[kind]
    if not key then return false end
    for _, t in ipairs(tabs) do if t.key == key and not t.special and not t.source_only then return true end end
    return false
end

function Plan.special(tabs, memory, row)
    if not row.kind then return nil end
    local refused = memory.refused
    local kind = Kinds.by_id[row.kind]
    if row.unique and kind.own_uniques and not pinned(tabs, memory, row.kind) then
        local t = first_special(tabs, row.kind, row, refused, kind.special)
        if t then return t end
    end
    if row.unique then
        if pinned(tabs, memory, "unique") then return nil end
        local t = first_special(tabs, "unique", row, refused, Kinds.by_id.unique.special)
        if t then return t end
    end
    if pinned(tabs, memory, row.kind) then return nil end
    return first_special(tabs, row.kind, row, refused, kind.special)
end

function Plan.assign(tabs, rows, memory)
    local grids, by_key, by_record = {}, {}, {}
    for _, t in ipairs(tabs) do
        by_record[t.record] = t
        if not t.special and not t.source_only then
            grids[#grids + 1] = t
            by_key[t.key] = t
        end
    end
    local home, load, count = {}, {}, {}
    for _, t in ipairs(grids) do load[t.record], count[t.record] = 0, 0 end
    if #grids == 0 then return home, {}, nil end

    local area, inside = {}, {}
    local function measure()
        area, inside = {}, {}
        for _, r in ipairs(rows) do
            if r.kind then
                local k = r.unique and home.unique and "unique" or r.kind
                local cells = r.w * r.h
                area[k] = (area[k] or 0) + cells
                if r.record then
                    inside[r.record] = inside[r.record] or {}
                    inside[r.record][k] = (inside[r.record][k] or 0) + cells
                end
            end
        end
    end
    local function held(t, k) return inside[t.record] and inside[t.record][k] or 0 end
    local function settle(k, t)
        if home[k] or not t then return end
        home[k] = t.record
        load[t.record] += area[k] or 0
        count[t.record] += 1
    end
    local function best(score)
        local found, top = nil, 0
        for _, t in ipairs(grids) do
            local s = score(t)
            if s and s > top then found, top = t, s end
        end
        return found
    end
    local function chosen(k)
        return by_key[memory.pins[k] or ""] or best(function(t) return Kinds.by_id[k].affinity and t.affinities[Kinds.by_id[k].affinity] and 1 or nil end)
            or by_key[memory.homes[k] or ""]
    end

    measure()
    settle("unique", chosen("unique") or best(function(t) return Kinds.named(t.title, "unique") and 1 or nil end))
    measure()
    if home.unique then load[home.unique] = area.unique or 0 end
    local order = {}
    for _, k in ipairs(Kinds.list) do if area[k.id] and k.id ~= "other" and k.id ~= "unique" then order[#order + 1] = k.id end end
    table.sort(order, function(a, b)
        if area[a] ~= area[b] then return area[a] > area[b] end
        return a < b
    end)
    for _, k in ipairs(order) do settle(k, chosen(k)) end
    for _, k in ipairs(order) do
        settle(k, best(function(t) return Kinds.named(t.title, k) and 1 + held(t, k) or nil end))
    end
    local mixed = by_key[memory.pins.other or ""] or by_key[memory.homes.other or ""] or best(function(t) return Kinds.named(t.title, "other") and 1 or nil end) or best(function(t)
        if count[t.record] > 0 then return nil end
        local kinds, cells = 0, 0
        for _, c in pairs(inside[t.record] or {}) do kinds, cells = kinds + 1, cells + c end
        return kinds >= 4 and cells <= 0.4 * t.size * t.size and kinds * 1000 - cells or nil
    end)
    local function related(t, k)
        for other, record in pairs(home) do
            if record == t.record then
                for _, n in ipairs(Kinds.by_id[k].near) do if n == other then return true end end
                for _, n in ipairs(Kinds.by_id[other].near) do if n == k then return true end end
            end
        end
        return false
    end
    local function used(t)
        local cells = 0
        for _, c in pairs(inside[t.record] or {}) do cells += c end
        return cells
    end
    for _, k in ipairs(order) do
        if not home[k] then
            settle(k, best(function(t)
                local mine = held(t, k)
                if mine < 0.4 * area[k] or mine == 0 or t == mixed or count[t.record] == 0 and area[k] < FEW and mine < 0.7 * used(t) then return nil end
                if count[t.record] > 0 and (load[t.record] + area[k] > FULL * t.size * t.size or not related(t, k)) then return nil end
                for other, cells in pairs(inside[t.record]) do if cells > mine and not home[other] then return nil end end
                return mine
            end))
        end
    end
    if not mixed then
        mixed = best(function(t)
            if count[t.record] > 0 then return nil end
            local kinds, cells = 0, 0
            for _, c in pairs(inside[t.record] or {}) do kinds, cells = kinds + 1, cells + c end
            return 1000 + kinds * 100 - cells * 0.1
        end) or best(function(t) return 1e6 + t.size * t.size - load[t.record] end)
    end
    home.other = mixed.record
    count[mixed.record] += 1
    load[mixed.record] += area.other or 0
    for _, k in ipairs(order) do
        if not home[k] and area[k] >= OWN then
            settle(k, best(function(t) return count[t.record] == 0 and 1000 + held(t, k) or nil end))
        end
    end
    for _, k in ipairs(order) do
        if not home[k] then
            for _, other in ipairs(Kinds.by_id[k].near) do
                local t = home[other] and by_record[home[other]]
                if t and t ~= mixed and load[t.record] + area[k] <= FULL * t.size * t.size then
                    settle(k, t)
                    break
                end
            end
            settle(k, mixed)
        end
    end
    local takes = {}
    for _, t in ipairs(grids) do takes[t.record] = {} end
    for k, record in pairs(home) do if area[k] or k == "other" or memory.pins[k] then table.insert(takes[record], k) end end
    for _, list in pairs(takes) do
        table.sort(list, function(a, b)
            local x, y = a == "other" and -1 or area[a] or 0, b == "other" and -1 or area[b] or 0
            if x ~= y then return x > y end
            return a < b
        end)
    end
    return home, takes, mixed.record
end

function Plan.name(t, kinds, used)
    local stays = #kinds == 0 or not t.can_edit or t.parent ~= nil
    for _, k in ipairs(kinds) do stays = stays or Kinds.named(t.title, k) end
    if stays then
        used[t.name] = true
        return t.name
    end
    local name = Kinds.by_id[kinds[1]].name
    for i = 2, math.min(3, #kinds) do
        local more = Kinds.by_id[kinds[i]].name
        if kinds[i] ~= "other" and #name + #more < 24 then name = name .. "/" .. more end
    end
    local free, n = name, 1
    while used[free] do
        n += 1
        free = name .. " " .. n
    end
    used[free] = true
    return free
end

local function before(a, b)
    if a.place ~= b.place then return a.place < b.place end
    if a.class ~= b.class then return a.class < b.class end
    if a.h * a.w ~= b.h * b.w then return a.h * a.w > b.h * b.w end
    if a.sort_id ~= b.sort_id then return a.sort_id < b.sort_id end
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.level ~= b.level then return a.level > b.level end
    if a.stack ~= b.stack then return a.stack > b.stack end
    return a.key < b.key
end
local function by_size(a, b)
    if a.h ~= b.h then return a.h > b.h end
    if a.w ~= b.w then return a.w > b.w end
    return before(a, b)
end

function Plan.pack(list, size, blocked, group)
    local taken, goals, left = table.clone(blocked), {}, {}
    local from, bottom, last = 0, 0, nil
    local start = {}
    for _, r in ipairs(list) do
        local now = group and group(r)
        if last ~= nil and now ~= last then from, start = bottom, {} end
        last = now
        local shape, found = r.w * 100 + r.h, nil
        for cell = math.max(from * size, start[shape] or 0), size * size - 1 do
            local x, y = cell % size, cell // size
            if y + r.h > size then break end
            if x + r.w <= size then
                local free = true
                for dy = 0, r.h - 1 do
                    for dx = 0, r.w - 1 do
                        if taken[cell + dy * size + dx] then
                            free = false
                            break
                        end
                    end
                    if not free then break end
                end
                if free then
                    found = cell
                    break
                end
            end
        end
        if found then
            start[shape] = found
            local x, y = found % size, found // size
            for dy = 0, r.h - 1 do for dx = 0, r.w - 1 do taken[found + dy * size + dx] = true end end
            bottom = math.max(bottom, y + r.h)
            goals[#goals + 1] = { x = x, y = y, w = r.w, h = r.h, key = r.key }
        else
            left[#left + 1] = r
        end
    end
    return goals, left, taken
end

local function lay(list, size, blocked)
    table.sort(list, before)
    local goals, left, taken
    for _, group in ipairs({ function(r) return r.place .. r.class end, function(r) return r.place end, false }) do
        goals, left, taken = Plan.pack(list, size, blocked, group or nil)
        if #left == 0 then return goals, left, taken end
    end
    local tight = table.clone(list)
    table.sort(tight, by_size)
    return Plan.pack(tight, size, blocked, nil)
end

local function keep(list, record, size, blocked)
    local here, new = {}, {}
    for _, r in ipairs(list) do table.insert(r.record == record and not r.bag and here or new, r) end
    if #here == 0 or #new > FRESH + #here * 0.35 then return nil end
    local taken, all, spot = table.clone(blocked), here, {}
    local function settle(r, x, y)
        spot[r] = { x = x, y = y, w = r.w, h = r.h, key = r.key }
        for dy = 0, r.h - 1 do for dx = 0, r.w - 1 do taken[(y + dy) * size + x + dx] = true end end
    end
    for _, r in ipairs(here) do settle(r, r.x, r.y) end
    table.sort(all, before)
    table.sort(new, before)
    for _, r in ipairs(new) do
        local at = #all + 1
        for i, other in ipairs(all) do
            if before(r, other) then
                at = i
                break
            end
        end
        local like = spot[all[at - 1] or all[at]]
        local best, bx, by = math.huge, nil, nil
        for y = 0, size - r.h do
            for x = 0, size - r.w do
                local far = math.abs(y - like.y) * 3 + math.abs(x - like.x)
                if far < best then
                    local free = true
                    for dy = 0, r.h - 1 do for dx = 0, r.w - 1 do free = free and not taken[(y + dy) * size + x + dx] end end
                    if free then best, bx, by = far, x, y end
                end
            end
        end
        if not bx then return nil end
        settle(r, bx, by)
        table.insert(all, at, r)
    end
    local lines, goals, jumps = table.clone(all), {}, 0
    table.sort(lines, function(a, b) return spot[a].y * size + spot[a].x < spot[b].y * size + spot[b].x end)
    for i, r in ipairs(lines) do
        goals[i] = spot[r]
        if i > 1 and before(r, lines[i - 1]) then jumps += 1 end
    end
    if jumps > math.max(6, #lines * 0.2) then return nil end
    return goals, {}, taken
end

function Plan.layout(tabs, rows, home, mixed, blocked)
    local lists, goals = {}, {}
    local grids = {}
    for _, t in ipairs(tabs) do
        if not t.special and not t.source_only then
            grids[#grids + 1] = t
            lists[t.record] = {}
        end
    end
    if #grids == 0 then return goals, #rows end
    for _, r in ipairs(rows) do
        if r.kind then
            local k = r.unique and home.unique and "unique" or r.kind
            r.place = string.format("%02d", Kinds.by_id[k].order)
            table.insert(lists[home[k] or mixed], r)
        end
    end
    local done, room, own, homeless = {}, {}, {}, {}
    for _, t in ipairs(grids) do
        local over
        own[t.record] = #lists[t.record]
        done[t.record], over, room[t.record] = keep(lists[t.record], t.record, t.size, blocked[t.record] or {})
        if not done[t.record] then done[t.record], over, room[t.record] = lay(lists[t.record], t.size, blocked[t.record] or {}) end
        for _, r in ipairs(over) do homeless[#homeless + 1] = r end
    end
    if #homeless > 0 then
        local free = {}
        for _, t in ipairs(grids) do
            free[t.record] = t.size * t.size
            for _, g in ipairs(done[t.record]) do free[t.record] -= g.w * g.h end
        end
        table.sort(grids, function(a, b)
            local x = (own[a.record] == 0 and 1e6 or 0) + (a.record == mixed and 1e5 or 0) + free[a.record]
            local y = (own[b.record] == 0 and 1e6 or 0) + (b.record == mixed and 1e5 or 0) + free[b.record]
            if x ~= y then return x > y end
            return a.record < b.record
        end)
        for _, t in ipairs(grids) do
            if #homeless == 0 then break end
            table.sort(homeless, before)
            local more, left, taken = Plan.pack(homeless, t.size, room[t.record], nil)
            for _, g in ipairs(more) do table.insert(done[t.record], g) end
            homeless, room[t.record] = left, taken
        end
    end
    table.sort(grids, function(a, b) return a.record < b.record end)
    for _, t in ipairs(grids) do
        for _, g in ipairs(done[t.record]) do
            g.record = t.record
            goals[#goals + 1] = g
        end
    end
    return goals, #homeless
end

return Plan
