local Kinds = require("sort.kinds")
local Run = require("sort.run")
local Locks = require("locks")
local Tidy = {}

local LOOK_MS, SEEN_MS = 1200, 700
local LEASE = { priority = 10, ttl_ms = 3000, reason = "ExStash is tidying up" }

local function stored(name, default)
    local saved = core.storage.get(name)
    if type(saved) ~= "table" then return default end
    for k, v in pairs(default) do if type(saved[k]) ~= type(v) then saved[k] = v end end
    return saved
end

function Tidy.new()
    local T = {
        cfg = stored("tidy", { bag = true, rename = true, version = 1, locks = {} }), memory = stored("places", { pins = {}, homes = {}, refused = {}, renames = {}, slots = {} }),
        text = "Open your stash and press the button", tone = "info", board = nil, job = nil, seen_at = nil, looked_at = 0,
    }

    if T.cfg.version < 2 then T.cfg.bag, T.cfg.version = true, 2 end

    T.locks = Locks.set(T.cfg.locks)

    function T.save()
        core.storage.set("tidy", T.cfg)
        core.storage.set("places", T.memory)
        T.looked_at = 0
    end

    local function finish(tone, text)
        local job = T.job
        T.job = nil
        if job then
            core.actor.release()
            if job.tabs then T.board = job end
            for _, n in ipairs(job.renamed) do if n.from ~= n.to then table.insert(T.memory.renames, 1, { from = n.from, to = n.to }) end end
            while #T.memory.renames > 12 do table.remove(T.memory.renames) end
            T.save()
        end
        T.tone, T.text = tone, text
        core.log("ExStash: " .. text)
    end

    local function report(why)
        local job, parts = T.job, {}
        local changed = 0
        for _, n in ipairs(job.renamed) do if n.from ~= n.to then changed += 1 end end
        if job.stored > 0 then parts[#parts + 1] = job.stored .. (job.stored == 1 and " item went" or " items went") .. " into special tabs" end
        if changed > 0 then parts[#parts + 1] = changed .. (changed == 1 and " tab renamed" or " tabs renamed") end
        local text = job.moves == 0 and changed == 0 and "Everything is in its place already" or "Tidied up with " .. job.moves .. " moves"
        if why then text = why .. ". " .. job.moves .. " moves made" end
        if #parts > 0 then text ..= ", " .. table.concat(parts, ", ") end
        local warn = why ~= nil
        local keeps = {}
        for _, n in ipairs(job.not_renamed) do if n.from ~= n.to then keeps[#keeps + 1] = n.from end end
        if #keeps > 0 then
            text ..= ". Not renamed: " .. table.concat(keeps, ", ")
            warn = true
        end
        if job.homeless > 0 then
            text ..= ". Your tabs are full, " .. job.homeless .. " items have no place"
            warn = true
        end
        if #job.missed > 0 then
            text ..= ". Not read: " .. table.concat(job.missed, ", ")
            warn = true
        end
        local carried = 0
        for _, r in ipairs(job.bag) do if job.mine[r.item_id] then carried += 1 end end
        if carried > 0 then
            text ..= ". " .. carried .. (carried == 1 and " item from your stash is" or " items from your stash are") .. " in your bag"
            warn = true
        end
        for _, t in ipairs(job.tabs or {}) do
            local names = job.turned and job.turned[t.record]
            if names then text ..= ". " .. t.title .. " has no place for " .. table.concat(names, ", ", 1, math.min(3, #names)) .. (#names > 3 and " and " .. (#names - 3) .. " more" or "") .. ", so a normal tab has it" end
        end
        for i, n in ipairs(job.notes) do if i <= 3 then text ..= ". " .. n end end
        if #job.notes > 3 then text ..= ", and " .. (#job.notes - 3) .. " more" end
        finish(warn and "warning" or "success", text)
        if job.closed and not why and not core.input.get_state().ui_open then core.input.press_key(0x2D) end
    end

    function T.lock(cells)
        local all = true
        for _, c in ipairs(cells) do all = all and T.locks[c] == true end
        for _, c in ipairs(cells) do T.locks[c] = not all or nil end
        T.cfg.locks = Locks.list(T.locks)
        T.save()
    end

    function T.start()
        if T.job then return end
        local c = core.cursor.get()
        if c and not c.empty then
            T.tone, T.text = "warning", "Put away the item on your cursor first"
            return
        end
        T.job = Run.start({ bag = T.cfg.bag, rename = T.cfg.rename, locks = T.locks }, T.memory, core.get_update_time())
    end

    function T.stop(why)
        if T.job and not Run.stop(T.job, why or "Stopped") then report(why or "Stopped") end
    end

    function T.abort(why) if T.job then report(why) end end

    function T.tick(now)
        local job = T.job
        if T.bag_seen_at and now - T.bag_seen_at < SEEN_MS and now - (T.bag_at or 0) > 400 then
            T.bag_at, T.bag = now, {}
            for i, it in ipairs(core.inventory.get_items("main") or {}) do T.bag[i] = Kinds.row(it) end
        end
        if not job then
            if T.seen_at and now - T.seen_at < SEEN_MS and now - T.looked_at > LOOK_MS and core.game_ui.is_open("stash") == true then
                T.looked_at = now
                T.board = Run.look(T.memory, T.board) or T.board
            end
            return
        end
        if core.input.get_state().paused then return report("Stopped by the panic key") end
        local claim, why = core.actor.claim(LEASE)
        if not claim and tostring(why):find("^owned_by") then return report("Another plugin controls the character (" .. tostring(why):sub(11) .. "). Stop it first") end
        local text, ended = Run.step(job, now)
        if job.tabs then T.board = job end
        if not text then return report(ended) end
        if job.done then report() end
    end

    function T.pin(tab, kinds)
        local was, mixed = {}, nil
        for _, k in ipairs(T.board and T.board.takes and T.board.takes[tab.record] or {}) do was[k] = true end
        for _, t in ipairs(T.board and T.board.tabs or {}) do if t.record == T.board.mixed then mixed = t.key end end
        for _, k in ipairs(Kinds.list) do
            if kinds[k.id] then
                T.memory.pins[k.id] = tab.key
            elseif was[k.id] or T.memory.pins[k.id] == tab.key then
                T.memory.pins[k.id] = k.id ~= "other" and mixed ~= tab.key and mixed or nil
                if T.memory.homes[k.id] == tab.key then T.memory.homes[k.id] = nil end
            end
        end
        T.save()
    end

    function T.forget()
        T.memory.pins, T.memory.homes, T.memory.refused = {}, {}, {}
        T.save()
    end

    return T
end

return Tidy
