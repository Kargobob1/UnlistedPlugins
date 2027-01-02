local Kinds = require("sort.kinds")
local Plan = require("sort.plan")
local Tabs = require("sort.tabs")
local Locks = require("locks")
local Run = {}

local GAP_MS, ANSWER_MS, TRIES, STALL = 80, 2500, 4, 80
local OPEN_MS, WALK_MS, LOAD_MS, AGAIN_MS, SHOW_MS, BUSY_MS, CLOSE_MS, PAGE_MS = 1500, 20000, 10000, 3000, 5000, 15000, 90000, 4000
local VK_INSERT = 0x2D
local KEEP_S = 14 * 24 * 3600

local function busy(why)
    why = tostring(why)
    for _, w in ipairs({ "busy", "queue_", "timeout", "stale_context", "rate_limited", "window_open" }) do if why:sub(1, #w) == w then return true end end
    return false
end

function Run.start(opts, memory, now)
    local refused = {}
    for k, at in pairs(memory.refused) do if os.time() - at < KEEP_S then refused[k] = at else memory.refused[k] = nil end end
    return {
        opts = opts, memory = memory, view = { pins = memory.pins, homes = memory.homes, refused = refused },
        phase = "read", next_at = now, moved_at = now, asked = {}, pages = {}, went = {}, skip = {}, missed = {}, notes = {}, boxes = {}, bag = {}, mine = {}, known = {},
        moves = 0, stored = 0, into = {}, fails = 0, left = 0, first = 0, renamed = {}, not_renamed = {}, keeps = {}, homeless = 0, text = "Starting",
    }
end

local function note(job, text)
    for _, n in ipairs(job.notes) do if n == text then return end end
    job.notes[#job.notes + 1] = text
end

local function same(a, it) return a and a.id == tostring(it.id) and a.x == it.x and a.y == it.y and a.stack == (it.stack or 1) end

local function refresh(job, record)
    local box = job.boxes[record]
    local items = core.stash.get_items({ record = record })
    if not items then return nil end
    local rows, changed, by_id = {}, #items ~= #box.rows, {}
    for _, r in ipairs(box.rows) do by_id[r.item_id] = r end
    for i, it in ipairs(items) do
        local r = by_id[it.item_id]
        if not same(r, it) then
            r = Kinds.row(it)
            changed = true
        end
        r.record = record
        job.known[r.key] = true
        if r.x + r.w > box.size or r.y + r.h > box.size then box.size, box.tab.size = 24, 24 end
        rows[i] = r
    end
    if changed then
        box.rows, box.occ = rows, {}
        for _, r in ipairs(rows) do for dx = 0, r.w - 1 do for dy = 0, r.h - 1 do box.occ[(r.y + dy) * box.size + r.x + dx] = r end end end
    end
    return changed
end

local function refresh_bag(job)
    local items = core.inventory.get_items("main")
    if not items then return nil end
    local rows, by_id, changed = {}, {}, #items ~= #job.bag
    for _, r in ipairs(job.bag) do by_id[r.item_id] = r end
    for i, it in ipairs(items) do
        local r = by_id[it.item_id]
        if not same(r, it) then
            r = Kinds.row(it)
            changed = true
        end
        r.bag, r.locked = true, Locks.holds(job.opts.locks, it)
        rows[i] = r
    end
    job.bag = rows
    return changed
end

local function look_again(job, where)
    if where == "bag" then return refresh_bag(job) end
    return refresh(job, where)
end

local function held()
    local c, why = core.cursor.get()
    if not c then return nil, why end
    if c.empty then return false end
    local item = (core.inventory.get_items("cursor") or {})[1] or c.item
    if not item then return nil, "the cursor could not be read" end
    return Kinds.row(item)
end

local function open_stash(job, now)
    job.open_since = job.open_since or now
    if now - job.open_since > WALK_MS then return nil, "The stash does not open" end
    if not job.opened_at or now - job.opened_at > OPEN_MS then
        job.opened_at = now
        local ok, why = core.stash.open("stash")
        if not ok and why == "no_stash_nearby" then return nil, "No stash nearby. Stand next to it" end
    end
    return "Opening the stash"
end

local function each_row(job, f)
    for _, box in pairs(job.list) do for _, r in ipairs(box.rows) do f(r) end end
    for _, r in ipairs(job.bag) do if r.kind and not r.locked and (job.opts.bag or job.mine[r.item_id]) then f(r) end end
end

local function target_of(job, r)
    if job.no_bag and not r.bag then return nil end
    return Plan.special(job.tabs, job.view, r)
end

local function assign(job)
    local rows, specials = {}, 0
    each_row(job, function(r)
        if target_of(job, r) then specials += 1 else rows[#rows + 1] = r end
    end)
    job.home, job.takes, job.mixed = Plan.assign(job.tabs, rows, job.view)
    for k, record in pairs(job.home) do job.memory.homes[k] = job.boxes[record].tab.key end
    return rows, specials
end

local function blocked(job)
    local out = {}
    for _, box in ipairs(job.list) do
        local cells = {}
        for cell, r in pairs(box.occ) do if not r.kind then cells[cell] = true end end
        out[box.tab.record] = cells
    end
    return out
end

local function goal_met(job, g)
    local r = job.boxes[g.record].occ[g.y * job.boxes[g.record].size + g.x]
    return r ~= nil and r.key == g.key and r.x == g.x and r.y == g.y and r or nil
end

local function make_goals(job, rows)
    job.goals, job.homeless = Plan.layout(job.tabs, rows, job.home, job.mixed, blocked(job))
    local open = 0
    for _, g in ipairs(job.goals) do if not goal_met(job, g) then open += 1 end end
    return open
end

local function kinds_for(t)
    local out = {}
    for _, k in ipairs(Kinds.list) do if k.special and t.type:find(k.special[1], 1, true) then out[#out + 1] = k.id end end
    table.sort(out, function(a, b)
        local x, y = Kinds.by_id[a], Kinds.by_id[b]
        if (x.affinity == nil) ~= (y.affinity == nil) then return x.affinity ~= nil end
        return x.order < y.order
    end)
    return out
end
Run.kinds_for = kinds_for

function Run.names(tabs, takes)
    local jobs, used = {}, {}
    for _, t in ipairs(tabs) do used[t.name] = t.can_edit ~= true or nil end
    for pass = 1, 2 do
        for _, t in ipairs(tabs) do
            local kinds = t.special and kinds_for(t) or takes[t.record] or {}
            local stays = Plan.name(t, kinds, {}) == t.name
            if stays == (pass == 1) then
                local to, set = Plan.name(t, kinds, used), {}
                if t.special then
                    for _, k in ipairs(kinds) do
                        local a = Kinds.by_id[k].affinity
                        if a and t.offered[a] and not t.affinities[a] then set[#set + 1] = a end
                    end
                end
                if t.can_edit and not t.parent and (to ~= t.name or #set > 0) then jobs[#jobs + 1] = { record = t.record, from = t.name, to = to, affinities = set } end
            end
        end
    end
    local sorted = {}
    for _, renames in ipairs({ true, false }) do for _, j in ipairs(jobs) do if (j.to ~= j.from) == renames then sorted[#sorted + 1] = j end end end
    return sorted
end

local function name_jobs(job)
    local out = {}
    for _, n in ipairs(Run.names(job.tabs, job.takes)) do if not job.keeps[n.record] then out[#out + 1] = n end end
    return out
end

local function read(job, now)
    if core.game_ui.is_open("stash") ~= true then
        job.moved_at = now
        return open_stash(job, now)
    end
    job.open_since, job.opened_at = nil, nil
    local tabs = Tabs.list()
    if not tabs then return "Reading your stash" end
    local wait, grids = {}, 0
    for _, t in ipairs(tabs) do
        if not t.special or t.layout == "slots" then
            grids += 1
            if not t.loaded and not job.skip[t.record] then wait[#wait + 1] = t end
        end
    end
    if #wait ~= job.waiting then job.waiting, job.moved_at = #wait, now end
    for _, t in ipairs(wait) do
        if now - job.moved_at > LOAD_MS then
            job.skip[t.record] = true
            if not t.special then job.missed[#job.missed + 1] = t.title end
        elseif not job.asked[t.record] or now - job.asked[t.record] > AGAIN_MS then
            job.asked[t.record] = now
            local _, why = core.stash.load_tab({ record = t.record })
            if why == "not_loadable" then job.skip[t.record] = true end
        end
    end
    if #wait > 0 then return "Reading your stash, tab " .. (grids - #wait + 1) .. " of " .. grids end
    job.slots = job.slots or {}
    for _, t in ipairs(tabs) do
        if t.layout == "slots" and job.slots[t.record] == nil then
            job.show_since = job.show_since or now
            local shown, list = core.stash.show_tab({ record = t.record }), nil
            if shown and shown.result == "shown" then list = core.inventory.get_stash_slots() end
            if list and #list > 0 then
                local ids = {}
                for _, s in ipairs(list) do ids[tostring(s.id)] = true end
                job.slots[t.record], job.show_since = ids, nil
            elseif now - job.show_since > SHOW_MS then
                job.slots[t.record], job.show_since = false, nil
            end
            return "Looking at " .. t.title
        end
    end
    job.tabs, job.list = {}, {}
    for _, t in ipairs(tabs) do
        if t.special then
            t.slots = job.slots[t.record] or nil
            job.tabs[#job.tabs + 1] = t
        elseif t.loaded and not job.skip[t.record] then
            local box = { tab = t, size = t.size, rows = {}, occ = {} }
            job.boxes[t.record] = box
            if refresh(job, t.record) == nil then return "Reading your stash" end
            job.tabs[#job.tabs + 1], job.list[#job.list + 1] = t, box
        end
    end
    if #job.list == 0 then return nil, "No normal stash tab could be read" end
    job.memory.slots = {}
    for _, t in ipairs(job.tabs) do if t.slots then job.memory.slots[t.key] = t.slots end end
    if refresh_bag(job) == nil then return nil, "Your bag could not be read" end
    for _, r in ipairs(job.bag) do if job.opts.bag and not r.locked then job.known[r.key] = true end end
    local rows, specials = assign(job)
    job.left = specials + make_goals(job, rows)
    job.first, job.began = job.left, now
    job.names = job.opts.rename and name_jobs(job) or {}
    job.phase = "special"
    return "Sorting"
end

local function place_of(r) return r.bag and "main" or { stash_tab = r.record } end

local function send(job, now, ok, why, touch, seen, fail)
    job.sent = { at = now, why = not ok and (why or "refused") or nil, touch = touch, seen = seen, fail = fail }
end

local function still(job, ...)
    local fine = true
    for _, where in ipairs({ ... }) do if look_again(job, where) ~= false then fine = false end end
    return fine
end

local function lift(job, now, r)
    if not still(job, r.bag and "bag" or r.record) then return end
    job.known[r.key] = true
    local ok, why = core.inventory.lift(place_of(r), r.item_id)
    send(job, now, ok, why, { r.bag and "bag" or r.record }, function(hand) return hand and hand.key == r.key end)
end

local function put(job, now, hand, record, x, y, fail)
    if not still(job, record) then return end
    local ok, why = core.inventory.place({ stash_tab = record }, x, y)
    send(job, now, ok, why, { record }, function(now_held)
        local box = job.boxes[record]
        local r = box.occ[y * box.size + x]
        return r ~= nil and r.key == hand.key and r.x == x and r.y == y and (now_held == false or now_held.key ~= hand.key or now_held.item_id ~= hand.item_id)
    end, fail)
end

local function free_place(job, w, h, level)
    local order, taken = {}, {}
    for _, box in ipairs(job.list) do
        if not box.tab.source_only then
            order[#order + 1] = box
            taken[box.tab.record] = {}
        end
    end
    table.sort(order, function(a, b)
        if #a.rows ~= #b.rows then return #a.rows < #b.rows end
        return a.tab.record < b.tab.record
    end)
    for _, g in ipairs(level == 1 and job.goals or level == 2 and { job.clear } or {}) do
        local cells = taken[g.record]
        for dx = 0, g.w - 1 do for dy = 0, g.h - 1 do if cells then cells[(g.y + dy) * job.boxes[g.record].size + g.x + dx] = true end end end
    end
    for _, box in ipairs(order) do
        local cells, size = taken[box.tab.record], box.size
        for y = 0, size - h do
            for x = 0, size - w do
                local free = true
                for dy = 0, h - 1 do for dx = 0, w - 1 do
                    local cell = (y + dy) * size + x + dx
                    if box.occ[cell] or cells[cell] then free = false end
                end end
                if free then return box.tab.record, x, y end
            end
        end
    end
    return nil
end

local function waiting_place(job, w, h)
    for level = 1, 3 do
        local record, x, y = free_place(job, w, h, level)
        if record then return record, x, y end
    end
    return nil
end

local function waiting_room(job)
    local sure = {}
    return function(r)
        local shape = r.w * 100 + r.h
        if sure[shape] == nil then sure[shape] = free_place(job, r.w, r.h, 1) ~= nil or Locks.space(job.opts.locks, r.w, r.h) ~= nil end
        return sure[shape] or free_place(job, r.w, r.h, 2) ~= nil
    end
end

local function give_back(job, now)
    for _, r in ipairs(job.bag) do
        if r.kind and job.mine[r.item_id] and waiting_place(job, r.w, r.h) then
            lift(job, now, r)
            return true
        end
    end
    return false
end

local function stopped(job, now)
    job.clear = nil
    if give_back(job, now) then return "Putting everything down" end
    return nil, job.stopping
end

local function set_aside(job, now, hand)
    local record, x, y = waiting_place(job, hand.w, hand.h)
    if record then
        put(job, now, hand, record, x, y)
        return "Sorting"
    end
    local cell = Locks.space(job.opts.locks, hand.w, hand.h)
    if not cell then return nil, "Your stash and your bag are full, there is no room to sort. The item is on your cursor" end
    local ok, why = core.inventory.place("main", cell.x, cell.y)
    send(job, now, ok, why, { "bag" }, function(now_held)
        for _, r in ipairs(job.bag) do
            if r.x == cell.x and r.y == cell.y and r.key == hand.key and now_held == false then
                job.mine[r.item_id] = true
                return true
            end
        end
        return false
    end)
    return "Sorting"
end

local function bag_item(job, c)
    for _, r in ipairs(job.bag) do if r.item_id == c.item_id then return r end end
    return nil
end

local function refuse(job, c, for_good)
    job.turned = job.turned or {}
    local key = c.to.key .. "|" .. c.slot_id
    job.view.refused[key] = os.time()
    if for_good then
        job.memory.refused[key] = os.time()
        local list = job.turned[c.to.record] or {}
        job.turned[c.to.record] = list
        if not table.find(list, c.name) then list[#list + 1] = c.name end
    end
    job.mine[c.item_id], job.carry = true, nil
end

local function page_of(c)
    for _, field in ipairs({ "id", "class" }) do
        for _, record in ipairs(c.pages or {}) do
            for _, it in ipairs(core.stash.get_items({ record = record }) or {}) do
                if tostring(it[field]) == c[field] and (it.rarity == "unique") == c.unique then return record end
            end
        end
    end
    return nil
end

local function asked_for(job, record, now, loaded)
    local since = job.pages[record]
    if since == true then return true end
    if loaded or since and now - since > PAGE_MS then
        job.pages[record] = true
    elseif not since then
        local sent, why = core.stash.load_tab({ record = record })
        job.pages[record] = (sent or why == "pending") and now or true
    end
    return job.pages[record] == true
end

local function pages_read(job, c, now)
    for _, t in ipairs(core.stash.get_tab_state() or {}) do
        if t.record == c.to.record and not asked_for(job, t.record, now, t.loaded) then return false end
    end
    c.pages = Tabs.pages(c.to.record)
    local ready = true
    for _, record in ipairs(c.pages) do
        if not asked_for(job, record, now, core.stash.get_items({ record = record }) ~= nil) then ready = false end
    end
    return ready
end

local function ways_in(job, c, now)
    local own, sure, straight = nil, true, { tab = { record = c.to.record }, affinity = false }
    local r = core.stash.resolve_deposit(c.item_id, { affinity = "only" })
    for _, t in ipairs(r and r.targets or {}) do
        if t.record == c.to.record then own = { affinity = "only" } else sure = false end
    end
    if not (own and sure) and not pages_read(job, c, now) then return nil end
    local page = page_of(c)
    local paged = page and { tab = { record = page }, affinity = false, page = page } or nil
    if own and sure then return { own, straight, paged or own } end
    return { c.unique and paged or straight, c.unique and straight or paged or straight, own or paged or straight }
end

local function carry(r, to, tries)
    return { item_id = r.item_id, id = r.id, slot_id = r.slot_id, key = r.key, name = r.name, kind = r.kind, class = r.class, unique = r.unique, to = to, tries = tries }
end

local function outside(job, key)
    local n = 0
    for _, box in ipairs(job.list) do for _, r in ipairs(box.rows) do if r.key == key then n += 1 end end end
    for _, r in ipairs(job.bag) do if r.key == key then n += 1 end end
    return n
end

local function came_back(job, r, to)
    local went = job.went[r.key .. "|" .. to.record]
    if not went then return 0 end
    if went.count and outside(job, r.key) >= went.count then
        went.count = nil
        job.stored, job.into[to.record] = job.stored - 1, (job.into[to.record] or 1) - 1
    end
    return went.count and 0 or went.tries
end

local function store(job, now)
    local c = job.carry
    local there = bag_item(job, c)
    if not there then
        job.carry = nil
        return "Sorting"
    end
    c.ways = c.ways or ways_in(job, c, now)
    if not c.ways then return "Looking into " .. c.to.title end
    local way = c.ways[math.min((c.tries or 0) + 1, #c.ways)]
    local shown, why = core.stash.show_tab({ record = way.page or c.to.record })
    if not shown or shown.result ~= "shown" then
        c.show_since = c.show_since or now
        if now - c.show_since > SHOW_MS then
            note(job, c.to.title .. " does not open" .. (why and " (" .. tostring(why) .. ")" or ""))
            refuse(job, c, false)
        end
        return "Opening " .. c.to.title
    end
    c.show_since = nil
    if not still(job, "bag") then return job.text end
    c.tries = (c.tries or 0) + 1
    local ok, reason = core.stash.deposit(c.item_id, { tab = way.tab, affinity = way.affinity })
    local stack, count = there.stack, outside(job, c.key)
    send(job, now, ok, reason, { "bag" }, function()
        local r = bag_item(job, c)
        if r and r.stack >= stack then return false end
        job.stored += 1
        job.into[c.to.record] = (job.into[c.to.record] or 0) + 1
        job.left = math.max(0, job.left - 1)
        if r then
            note(job, c.to.title .. " is full for " .. c.name)
            refuse(job, c, false)
        else
            job.went[c.key .. "|" .. c.to.record] = { count = count, tries = c.tries }
            job.carry = nil
        end
        return true
    end, function(said)
        if busy(said) then
            c.busy_at = c.busy_at or now
            if now - c.busy_at < BUSY_MS then
                c.tries -= 1
                return
            end
        end
        if c.tries >= 3 then refuse(job, c, true) end
    end)
    return "Putting " .. c.name .. " into " .. c.to.title
end

local function special(job, now, hand)
    if hand then
        local to = target_of(job, hand)
        local cell = to and Locks.space(job.opts.locks, hand.w, hand.h)
        if not cell or job.stopping then
            job.no_bag = job.no_bag or (to ~= nil and not cell)
            return set_aside(job, now, hand)
        end
        local ok, why = core.inventory.place("main", cell.x, cell.y)
        send(job, now, ok, why, { "bag" }, function(now_held)
            if now_held ~= false then return false end
            for _, r in ipairs(job.bag) do
                if r.x == cell.x and r.y == cell.y and r.key == hand.key then
                    job.carry = carry(r, to, came_back(job, r, to))
                    job.mine[r.item_id] = true
                    return true
                end
            end
            return false
        end)
        return "Sorting"
    end
    if job.carry then return store(job, now) end
    if job.stopping then return stopped(job, now) end
    local best, to = nil, nil
    each_row(job, function(r)
        local t = target_of(job, r)
        if t and (not to or (r.bag and not best.bag) or (r.bag == best.bag and t.record < to.record)) then best, to = r, t end
    end)
    if not best then
        job.phase = "merge"
        return "Sorting"
    end
    local tries = came_back(job, best, to)
    if tries >= 3 then
        refuse(job, carry(best, to), true)
        return "Sorting"
    end
    if best.bag then
        job.carry = carry(best, to, tries)
        return "Sorting"
    end
    if not Locks.space(job.opts.locks, best.w, best.h) then
        if job.opts.bag then
            for _, r in ipairs(job.bag) do
                if r.kind and not r.locked and waiting_place(job, r.w, r.h) then
                    lift(job, now, r)
                    return "Emptying your bag"
                end
            end
        end
        job.no_bag = true
        note(job, "Your bag has no free room, so nothing could go into " .. to.title)
        return "Sorting"
    end
    lift(job, now, best)
    return "Putting " .. best.name .. " into " .. to.title
end

local function merge(job, now, hand)
    local m = job.merge
    if hand then
        if m and (m.tried or 0) < TRIES then
            m.tried = (m.tried or 0) + 1
            local box = job.boxes[m.record]
            local into = box.occ[m.y * box.size + m.x]
            if into and into.id == hand.id and into.stack < into.max then
                local was = into.stack
                local ok, why = core.inventory.stack({ stash_tab = m.record }, into.item_id)
                send(job, now, ok, why, { m.record }, function(now_held)
                    local r = job.boxes[m.record].occ[m.y * box.size + m.x]
                    if not r or r.stack <= was or now_held and now_held.stack >= hand.stack then return false end
                    m.tried = TRIES
                    return true
                end, function() if m.tried >= TRIES then job.no_merge[hand.id] = true end end)
                return "Putting stacks together"
            end
        end
        if m and m.back and not job.boxes[m.back.record].occ[m.back.y * job.boxes[m.back.record].size + m.back.x] then
            put(job, now, hand, m.back.record, m.back.x, m.back.y)
            return "Putting stacks together"
        end
        return set_aside(job, now, hand)
    end
    job.merge = nil
    if job.stopping then return stopped(job, now) end
    job.no_merge = job.no_merge or {}
    local small, big = {}, {}
    each_row(job, function(r)
        if r.max > 1 and r.stack < r.max and r.kind and not job.no_merge[r.id] then
            local s, b = small[r.id], big[r.id]
            if not r.bag and not job.boxes[r.record].tab.source_only and (not b or r.stack > b.stack) then big[r.id] = r end
            if not s or r.stack < s.stack then small[r.id] = r end
        end
    end)
    local ids = {}
    for id in pairs(big) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local b, s = big[id], small[id]
        if s == b then
            each_row(job, function(r) if r.id == id and r ~= b and r.stack < r.max then s = r end end)
        end
        if s ~= b then
            job.merge = { record = b.record, x = b.x, y = b.y, back = not s.bag and { record = s.record, x = s.x, y = s.y } or nil }
            lift(job, now, s)
            return "Putting stacks together"
        end
    end
    local rows = assign(job)
    if job.opts.rename then job.names = name_jobs(job) end
    job.left = make_goals(job, rows)
    job.first = math.max(job.first, job.left + job.stored)
    job.limit = job.moves + 6 * #job.goals + 200
    job.least = nil
    job.phase = "layout"
    return "Tidying up"
end

local function in_the_way(job, g, but)
    local box, out, seen = job.boxes[g.record], {}, {}
    for dy = 0, g.h - 1 do for dx = 0, g.w - 1 do
        local r = box.occ[(g.y + dy) * box.size + g.x + dx]
        if r and r ~= but and not seen[r] then
            seen[r] = true
            out[#out + 1] = r
        end
    end end
    return out
end

local function layout(job, now, hand)
    local open, settled = {}, {}
    for _, g in ipairs(job.goals) do
        local r = goal_met(job, g)
        if r then settled[r] = true else open[#open + 1] = g end
    end
    job.left = #open
    if job.moves > job.limit and not job.stopping then job.stopping = "This takes too many moves, something keeps changing your stash" end
    if not job.least or #open < job.least then job.least, job.least_at = #open, job.moves end
    if job.moves - job.least_at > STALL then job.tight = true end
    local can_wait = waiting_room(job)
    local function takes_its_place(x, r, g)
        local apart = r.bag or r.record ~= g.record or r.x + r.w <= g.x or g.x + g.w <= r.x or r.y + r.h <= g.y or g.y + g.h <= r.y
        return apart and x.w <= r.w and x.h <= r.h
    end
    local function swap_failed()
        job.bad_swaps = (job.bad_swaps or 0) + 1
        job.no_swap = job.bad_swaps >= 3
    end
    if hand then
        if not job.stopping and not job.tight then
            for swap = 0, job.no_swap and 0 or 1 do
                for _, g in ipairs(open) do
                    if g.key == hand.key then
                        local way = in_the_way(job, g)
                        job.clear = g
                        if #way == swap and (swap == 0 or can_wait(way[1])) then
                            put(job, now, hand, g.record, g.x, g.y, swap == 1 and swap_failed or nil)
                            return "Tidying up"
                        end
                    end
                end
            end
        end
        return set_aside(job, now, hand)
    end
    if job.stopping then return stopped(job, now) end
    local loose = {}
    each_row(job, function(r)
        if not settled[r] and r.kind then
            loose[r.key] = loose[r.key] or {}
            table.insert(loose[r.key], r)
        end
    end)
    local function source(g)
        local list = loose[g.key]
        if not list then return nil end
        for _, r in ipairs(list) do if r.record ~= g.record then return r end end
        return list[1]
    end
    if not job.tight then
        job.clear = nil
        local wanted = {}
        for swap = 0, job.no_swap and 0 or 1 do
            for i, g in ipairs(open) do
                local r = source(g)
                if r then
                    local way = in_the_way(job, g, r)
                    job.clear = g
                    if #way == swap and (swap == 0 or can_wait(way[1]) or takes_its_place(way[1], r, g)) then
                        lift(job, now, r)
                        return "Tidying up"
                    end
                    if swap == 0 and #way > 0 then
                        local cells = 0
                        for _, w in ipairs(way) do cells += w.w * w.h end
                        wanted[#wanted + 1] = { g = g, way = way, cells = cells, i = i }
                    end
                end
            end
        end
        table.sort(wanted, function(a, b)
            if a.cells ~= b.cells then return a.cells < b.cells end
            return a.i < b.i
        end)
        for i, w in ipairs(wanted) do
            if i > 60 then break end
            job.clear = w.g
            for _, r in ipairs(w.way) do
                if can_wait(r) then
                    lift(job, now, r)
                    return "Making room"
                end
            end
        end
        job.clear = nil
        if #wanted > 0 then job.tight = true end
    end
    if job.tight then
        if give_back(job, now) then return "Putting everything down" end
        note(job, "Your tabs are too full to sort all of it, " .. #open .. " items are not in their place yet. Make some room and press again")
        job.phase, job.sorted = "names", true
        return "Done sorting"
    end
    if #open > 0 and (job.again or 0) < 2 then
        job.again = (job.again or 0) + 1
        for _, box in ipairs(job.list) do refresh(job, box.tab.record) end
        job.phase = "merge"
        return "Looking again"
    end
    if not job.checked then
        job.checked = true
        local seen, twice = {}, false
        each_row(job, function(r)
            if r.max > 1 and r.stack < r.max and not job.no_merge[r.id] then
                twice = twice or seen[r.id] == true
                seen[r.id] = true
            end
        end)
        if twice then
            job.phase = "merge"
            return "Putting stacks together"
        end
    end
    job.phase, job.sorted = "names", true
    return "Done sorting"
end

function Run.waiting(job)
    local n = 0
    for _, j in ipairs(job.names) do if j.from ~= j.to then n += 1 end end
    return n == 0 and "the affinities are set" or n == 1 and "1 tab gets its name" or n .. " tabs get their names"
end

local function names(job, now)
    if #job.names == 0 then
        if job.sorted then job.done = true else job.phase = job.after end
        return "Sorting"
    end
    if job.stopping then
        if job.editing then Tabs.stop(job.editing) end
        return nil, job.stopping
    end
    if not Tabs.can_type() then
        job.close_since = job.close_since or now
        if (job.closes or 0) < 3 and core.input.get_state().ui_open then
            if now - (job.closed_at or 0) > 900 then
                job.closes, job.closed_at = (job.closes or 0) + 1, now
                job.closed = core.input.press_key(VK_INSERT) or job.closed
            end
            return "Closing this menu, then " .. Run.waiting(job) .. ". Leave the mouse alone for a moment"
        end
        if now - job.close_since > CLOSE_MS then
            for _, n in ipairs(job.names) do job.not_renamed[#job.not_renamed + 1] = n end
            job.names = {}
            return "Done"
        end
        job.hint = true
        return "Close this menu now and leave the mouse alone for a moment, then " .. Run.waiting(job)
    end
    job.close_since, job.hint = nil, nil
    job.editing = job.editing or Tabs.start(job.names)
    local text = Tabs.step(job.editing, now)
    if text then return text end
    for _, n in ipairs(job.editing.done) do
        job.renamed[#job.renamed + 1] = n
        for _, t in ipairs(job.tabs) do
            if t.record == n.record then
                local old = t.key
                t.name, t.title = n.to, n.to
                for _, a in ipairs(n.affinities) do t.affinities[a] = true end
                for _, now_named in ipairs(Tabs.list() or {}) do if now_named.record == t.record then t.key = now_named.key end end
                job.memory.slots[t.key], job.memory.slots[old] = job.memory.slots[old], job.memory.slots[t.key]
                for _, list in ipairs({ job.memory.homes, job.memory.pins }) do for k, key in pairs(list) do if key == old then list[k] = t.key end end end
            end
        end
    end
    for _, f in ipairs(job.editing.failed) do
        job.not_renamed[#job.not_renamed + 1] = f.job
        job.keeps[f.job.record] = true
        core.log("ExStash: " .. f.job.from .. " keeps its name: " .. tostring(f.why))
    end
    if job.editing.wrong then note(job, "The game gave the name " .. job.editing.wrong.to .. " to the tab " .. job.editing.wrong.from .. " instead, please check it") end
    job.names, job.editing = {}, nil
    return "Sorting"
end

local PHASES = { special = special, merge = merge, layout = layout }

local function move(job, now)
    if core.game_ui.is_open("stash") ~= true then
        if job.stopping then return nil, job.stopping end
        return open_stash(job, now)
    end
    job.open_since, job.opened_at = nil, nil
    if job.phase == "names" then return names(job, now) end
    local hand, no_hand = held()
    local seen_all = hand ~= nil
    if job.sent then for _, where in ipairs(job.sent.touch) do if look_again(job, where) == nil then seen_all = false end end end
    if not seen_all then
        job.blind = job.blind or now
        if now - job.blind > ANSWER_MS * 2 then return nil, "Your stash could not be read" .. (no_hand and ": " .. tostring(no_hand) or "") end
        return job.text
    end
    job.blind = nil
    local sent = job.sent
    if sent then
        if sent.seen(hand) then
            job.sent, job.fails = nil, 0
            job.moves += 1
        elseif not sent.why and now - sent.at < ANSWER_MS then
            return job.text
        else
            job.sent = nil
            for _, box in ipairs(job.list) do refresh(job, box.tab.record) end
            refresh_bag(job)
            if sent.fail then sent.fail(sent.why) else job.fails += 1 end
            if job.fails >= TRIES then return nil, "The stash does not answer" .. (sent.why and " (" .. tostring(sent.why) .. ")" or "") end
            job.next_at = now + 400
            return job.text
        end
    end
    if hand and not job.known[hand.key] and not (job.merge and job.merge.tried) then return nil, "Something else is on your cursor. Put it away first" end
    if #job.names > 0 and hand == false and not job.carry and not job.merge and not job.stopping and Tabs.can_type() then
        job.phase, job.after = "names", job.phase
        return names(job, now)
    end
    return PHASES[job.phase](job, now, hand)
end

function Run.step(job, now)
    if now < job.next_at then return job.text end
    job.next_at = now + GAP_MS
    local text, why = (job.phase == "read" and read or move)(job, now)
    if text then job.text = text end
    return text, why
end

function Run.stop(job, why)
    if job.phase == "read" then return false end
    job.stopping = job.stopping or why
    return true
end

function Run.look(memory, old)
    local tabs = Tabs.list()
    if not tabs then return nil end
    local job = { boxes = {}, bag = {}, mine = {}, known = {}, opts = {}, into = old and old.into, tabs = tabs, list = {}, memory = memory, view = memory }
    local all = true
    for _, t in ipairs(tabs) do
        if t.layout == "slots" then
            t.slots = memory.slots[t.key]
            t.unsure = t.slots == nil
        end
        if not t.special then
            if t.loaded then
                local before = old and old.boxes[t.record]
                job.boxes[t.record] = before and before.size == t.size and { tab = t, size = t.size, rows = before.rows, occ = before.occ } or { tab = t, size = t.size, rows = {}, occ = {} }
                if refresh(job, t.record) ~= nil then job.list[#job.list + 1] = job.boxes[t.record] else job.boxes[t.record], all = nil, false end
            else
                all = false
            end
        end
    end
    job.complete = all and #job.list > 0
    if job.complete then
        local rows = {}
        each_row(job, function(r) if not target_of(job, r) then rows[#rows + 1] = r end end)
        job.home, job.takes, job.mixed = Plan.assign(tabs, rows, memory)
        job.names = Run.names(tabs, job.takes)
    end
    return job
end

return Run
