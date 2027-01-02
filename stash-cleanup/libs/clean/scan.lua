local Kinds = require("clean.kinds")
local Value = require("clean.value")
local Locks = require("locks")
local Scan = {}

local PER_TICK = 8
local LOAD_MS, AGAIN_MS = 10000, 3000

function Scan.tabs()
    local all = core.stash.get_tab_state()
    if type(all) ~= "table" or #all == 0 then return nil end
    local names, folder, out = {}, {}, {}
    for _, t in ipairs(all) do names[t.record] = t.name end
    for _, t in ipairs(all) do if t.parent and not t.hidden then folder[t.parent] = true end end
    for _, t in ipairs(all) do
        if not t.hidden and not folder[t.record] then
            local name = tostring(t.name)
            if t.parent and names[t.parent] then name = names[t.parent] .. " / " .. name end
            out[#out + 1] = { record = t.record, name = name, loaded = t.loaded == true }
        end
    end
    return out
end

function Scan.start(cfg, now, rest, locks)
    return { cfg = cfg, locks = locks, rest = table.clone(rest), at = now, items = {}, missed = {}, queue = nil, next = 1, done = false, asked = {}, skip = {}, moved_at = now, waiting = 0, total = 0 }
end

local function add(job, item, tab, always)
    local kind = Kinds.of(item)
    if not kind or not (always or job.cfg.kinds[kind.id]) then return end
    job.queue[#job.queue + 1] = { item = item, kind = kind, record = tab and tab.record, tab = tab and tab.name or "Bag" }
end

function Scan.step(job, now)
    if not job.queue then
        local tabs = Scan.tabs()
        if not tabs then return "open", "Opening the stash" end
        local waiting = {}
        for _, t in ipairs(tabs) do if not t.loaded and not job.skip[t.record] then waiting[#waiting + 1] = t end end
        if #waiting ~= job.waiting then job.waiting, job.moved_at = #waiting, now end
        if #waiting > 0 then
            if core.game_ui.is_open("stash") ~= true then
                job.moved_at = now
                return "open", "Opening the stash"
            end
            for _, t in ipairs(waiting) do
                local asked = job.asked[t.record]
                if now - job.moved_at > LOAD_MS then
                    job.skip[t.record], job.missed[t.name] = true, true
                elseif not asked or now - asked > AGAIN_MS then
                    job.asked[t.record] = now
                    local _, why = core.stash.load_tab({ record = t.record })
                    if why == "not_loadable" then job.skip[t.record] = true end
                end
            end
            return "wait", "Reading your stash, tab " .. (#tabs - #waiting + 1) .. " of " .. #tabs
        end
        job.queue = {}
        for _, t in ipairs(tabs) do
            if t.loaded then
                local items = core.stash.get_items({ record = t.record }, { details = true })
                if not items then job.missed[t.name] = true end
                for _, item in ipairs(items or {}) do add(job, item, t) end
            end
        end
        for _, item in ipairs(core.inventory.get_items("main", { details = true }) or {}) do
            local key = Kinds.key(item)
            local left = (job.rest[key] or 0) > 0
            local locked = Locks.holds(job.locks, item)
            if left and not locked then job.rest[key] -= 1 end
            if (left or job.cfg.bag) and not locked then add(job, item, nil, left) end
        end
        job.total = #job.queue
        return "wait", "Checking " .. job.total .. " items"
    end
    for _ = 1, PER_TICK do
        local row = job.queue[job.next]
        if not row then
            job.done = true
            return "done"
        end
        job.next += 1
        local item = row.item
        row.key, row.id, row.item_id = Kinds.key(item), item.id, item.item_id
        row.w, row.h, row.stack = item.w or 1, item.h or 1, item.stack or 1
        row.name = tostring(item.unique_name or item.name or item.id)
        row.verdict = Value.judge(item, row.kind, job.cfg)
        row.item = nil
        job.items[#job.items + 1] = row
    end
    return "wait", "Checking item " .. math.min(job.next, job.total) .. " of " .. job.total
end

return Scan
