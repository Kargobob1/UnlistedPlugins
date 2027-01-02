local Kinds = require("clean.kinds")
local Locks = require("locks")
local Seller = {}

local ANSWER_MS, TRIES = 2000, 3
local OPEN_MS, WALK_MS = 1500, 20000
local BUSY_MS = 15000

local function busy(why)
    why = tostring(why)
    for _, w in ipairs({ "busy", "queue_", "timeout", "stale_context", "cursor_not_empty", "window_open", "trade_open" }) do
        if why:sub(1, #w) == w then return true end
    end
    return false
end

local function bag() return core.inventory.get_items("main") end

local function count(items)
    local out = {}
    for _, it in ipairs(items) do
        local k = Kinds.key(it)
        out[k] = (out[k] or 0) + 1
    end
    return out
end

local function shop_line(npc)
    for _, t in ipairs(core.npc.get_talks(npc) or {}) do
        if t.category == "BuyItems" and t.enabled ~= false then return true end
    end
    return false
end

local function find_vendor(bad)
    local best, best_d = nil, math.huge
    for _, e in ipairs(core.object_manager.get_entities({ kind = "npc", max_distance = 300 }) or {}) do
        if not bad[e:get_id()] and e:is_targetable() == true and shop_line(e) then
            local d = e:distance() or 9999
            if d < best_d then best, best_d = e, d end
        end
    end
    return best
end

function Seller.start(rows, now, locks)
    local items, why = bag()
    if not items then return nil, "Your bag could not be read: " .. tostring(why) end
    if not find_vendor({}) then return nil, "No vendor nearby. Go to a town and stand near the stash" end
    local job = { locks = locks, todo = {}, mine = {}, took = {}, phase = "fetch", sold = 0, planned = #rows, left = {}, bad = {}, next_at = now, since = now, gold = core.town.get_gold() }
    local own = count(items)
    for _, r in ipairs(rows) do
        if not r.record then
            if (own[r.key] or 0) > 0 then own[r.key] -= 1 end
            job.mine[r.key], job.took[r.key] = r.name, true
        end
    end
    for _, r in ipairs(rows) do
        if r.record then
            if r.key:sub(1, 6) == "stack|" and (own[r.key] or 0) > 0 then
                job.left[#job.left + 1] = r.name .. ": the same kind is in your bag"
            else
                job.todo[#job.todo + 1] = r
            end
        end
    end
    job.own = own
    if #job.todo == 0 then job.phase = "vendor" end
    return job
end

local function from_list(job, keys)
    local items = bag()
    if not items then return nil end
    local seen, out, order = {}, {}, {}
    for pass = 1, 2 do for _, it in ipairs(items) do if Locks.holds(job.locks, it) == (pass == 1) then order[#order + 1] = it end end end
    for _, it in ipairs(order) do
        local k = Kinds.key(it)
        if keys[k] and not it.locked_in_place then
            seen[k] = (seen[k] or 0) + 1
            if seen[k] > (job.own[k] or 0) then out[#out + 1] = { item = it, key = k } end
        end
    end
    return out
end
local function to_sell(job) return from_list(job, job.mine) end

function Seller.rest(job)
    local out, n = {}, 0
    for _, r in ipairs(from_list(job, job.took) or {}) do
        if r.key:sub(1, 6) ~= "stack|" then out[r.key], n = (out[r.key] or 0) + 1, n + 1 end
    end
    return out, n
end

local function skip(job, name, why)
    job.left[#job.left + 1] = name .. ": " .. tostring(why)
end

local function enter(job, phase, now)
    job.phase, job.since, job.opened_at, job.wait = phase, now, nil, nil
end

local function in_tab(row)
    local items, why = core.stash.get_items({ record = row.record })
    if not items then return nil, why end
    for _, it in ipairs(items) do if it.item_id == row.item_id and Kinds.key(it) == row.key then return it end end
    return false
end

local function fetch(job, now)
    local row = job.todo[1]
    if not row then
        enter(job, "vendor", now)
        return "Going to the vendor"
    end
    if core.game_ui.is_open("stash") ~= true then
        if now - job.since > WALK_MS then return nil, "The stash does not open" end
        if not job.opened_at or now - job.opened_at > OPEN_MS then
            job.opened_at = now
            local ok, why = core.stash.open("stash")
            if not ok and why == "no_stash_nearby" then return nil, "No stash nearby" end
        end
        return "Opening the stash"
    end
    job.since = now
    local item, why = in_tab(row)
    if item == nil then
        skip(job, row.name, why)
        table.remove(job.todo, 1)
        return "Skipping " .. row.name
    end
    if item == false then
        if row.sent then job.mine[row.key] = row.name else skip(job, row.name, "no longer in the tab") end
        table.remove(job.todo, 1)
        return "Took " .. row.name
    end
    if row.sent and now - row.sent < ANSWER_MS then return "Taking " .. row.name end
    if (row.tries or 0) >= TRIES then
        skip(job, row.name, row.why or "the stash did not give it")
        table.remove(job.todo, 1)
        return "Skipping " .. row.name
    end
    local cell, no_cell = core.inventory.find_space(row.w, row.h, "main")
    if not cell then
        if no_cell then return nil, "Your bag could not be read: " .. tostring(no_cell) end
        local mine = to_sell(job)
        if not mine or #mine == 0 then return nil, "Your bag is full" end
        enter(job, "vendor", now)
        return "Bag full, going to the vendor"
    end
    local shown = core.stash.show_tab({ record = row.record })
    if not shown or shown.result ~= "shown" then
        job.show_since = job.show_since or now
        if now - job.show_since > ANSWER_MS * 2 then
            row.why, row.tries, job.show_since = "its tab does not open", TRIES, nil
        end
        return "Opening the tab " .. row.tab
    end
    job.show_since = nil
    row.tries = (row.tries or 0) + 1
    local sent, reason = core.stash.withdraw(item, { tab = { record = row.record } })
    if sent then
        row.sent, row.busy_at, job.took[row.key] = now, nil, true
        return "Taking " .. row.name
    end
    row.why = reason
    if busy(reason) then
        row.busy_at = row.busy_at or now
        if now - row.busy_at < BUSY_MS then row.tries -= 1 end
        if reason == "window_open" then
            core.game_ui.close_panels()
            job.opened_at = nil
        end
        return "Waiting for the game"
    end
    return "Taking " .. row.name
end

local function next_vendor(job, now, why)
    if job.npc then job.bad[job.npc] = true end
    core.log("ExStash: vendor given up: " .. why)
    job.npc, job.since, job.opened_at = nil, now, nil
end

local function open_shop(job, now)
    if now - job.since > WALK_MS then next_vendor(job, now, "the shop did not open") end
    local npc = nil
    if job.npc then npc = core.object_manager.get_entity(job.npc) end
    if not npc or not npc:is_valid() then
        npc = find_vendor(job.bad)
        if not npc then return nil, "No vendor opens a shop here" end
        job.npc, job.since = npc:get_id(), now
    end
    if job.opened_at and now - job.opened_at < OPEN_MS then return "Walking to the vendor" end
    job.opened_at = now
    local dialog = core.npc.get_dialog()
    if dialog then
        for _, c in ipairs(dialog.choices or {}) do
            if c.kind == "BuyItems" and c.enabled ~= false then
                core.npc.pick(c.index)
                return "Opening the shop"
            end
        end
        for _, c in ipairs(dialog.choices or {}) do
            if c.kind == "Continue" or c.kind == "Back" then
                core.npc.pick(c.kind)
                return "Listening to the vendor"
            end
        end
    end
    core.game_ui.close_panels()
    local ctx, why = core.combat.get_context({ unattended = true })
    if ctx then _, why = core.combat.interact(npc, ctx) end
    if why then job.note = tostring(why) end
    return "Walking to the vendor"
end

local function sell(job, now)
    local list = to_sell(job)
    if not list then return "Reading your bag" end
    local w = job.wait
    if w then
        if #list < w.before then
            job.sold += w.before - #list
            job.wait = nil
        end
        if job.wait then
            if now - w.at < ANSWER_MS then return "Selling " .. w.name end
            if w.tries >= TRIES and not (busy(w.why) and now - w.first < BUSY_MS) then
                skip(job, w.name, "still in your bag, the vendor did not take it" .. (w.why and " (" .. tostring(w.why) .. ")" or ""))
                job.mine[w.key], job.wait = nil, nil
                return "Skipping " .. w.name
            end
        end
    end
    local first = list[1]
    if not first then
        core.game_ui.close_panels()
        if #job.todo == 0 then
            job.done = true
            return "Done"
        end
        enter(job, "fetch", now)
        return "Back to the stash"
    end
    local mode = core.vendor.get_mode()
    if mode == nil then return open_shop(job, now) end
    if mode ~= "buy" then
        next_vendor(job, now, "its shop is a " .. mode .. " shop")
        core.game_ui.close_panels()
        return "Looking for another vendor"
    end
    job.since = now
    local again = job.wait and job.wait.key == first.key
    local name = job.mine[first.key]
    local sent, why = core.vendor.sell(first.item)
    job.wait = { key = first.key, name = name, before = #list, first = again and job.wait.first or now, at = sent and now or now - ANSWER_MS + 500, tries = again and job.wait.tries + 1 or 1, why = why }
    return "Selling " .. name
end

function Seller.step(job, now, delay)
    if now < job.next_at then return job.text or "Working" end
    job.next_at = now + delay
    local text, why = (job.phase == "fetch" and fetch or sell)(job, now)
    if text then job.text = text end
    return text, why
end

return Seller
