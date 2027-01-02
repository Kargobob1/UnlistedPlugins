local Tabs = {}

local FOLDER = 16
local STEP_MS, TAB_MS, TRIES = 250, 20000, 2
local BLIND_MS, SETTLE_MS = 3000, 1000
local VK_BACK, VK_SHIFT, VK_SPACE, VK_END = 0x08, 0x10, 0x20, 0x23
local KEYS = { [" "] = VK_SPACE, ["/"] = 0x6F, ["-"] = 0x6D, ["+"] = 0x6B }

local PARTS = { field = "tab_editor/1/2/3/2/1", text = "tab_editor/1/2/3/2/1/1", boxes = "tab_editor/1/2/8/2", apply = "tab_editor/1/2/11/1", close = "tab_editor/1/1" }
local BOXES = { CurrencyItems = "Currency", Essences = "Essence", RitualItems = "Ritual", BreachItems = "Breach", DeliriumItems = "Delirium", AbyssItems = "Abyss", ExpeditionItems = "Expedition", Socketables = "Augment", Gems = "Gem", Flasks = "Flask", Maps = "Waystone", Fragments = "Fragment", Relics = "Relics", UniqueItems = "Unique" }

function Tabs.list()
    local all = core.stash.get_tab_state()
    if type(all) ~= "table" or #all == 0 then return nil end
    local bar, names, out, seen = {}, {}, {}, {}
    for _, t in ipairs(core.stash.get_tabs() or {}) do if t.record then bar[t.record] = t end end
    for _, t in ipairs(all) do names[t.record] = tostring(t.name) end
    for _, t in ipairs(all) do
        if t.hidden ~= true and t.type_id ~= FOLDER and t.layout ~= "unsupported" then
            local e, b = core.stash_editor.get_tab(t.record) or {}, bar[t.record] or {}
            local own = { record = t.record, name = tostring(t.name), layout = t.layout, loaded = t.loaded == true, index = b.index, source_only = b.remove_only == true, can_edit = e.can_edit == true, parent = t.parent, affinities = {}, offered = {} }
            own.type = (tostring(b.type or "") .. " " .. tostring(e.type or "")):lower()
            own.special = t.layout ~= "grid"
            own.size = own.type:find("quad", 1, true) and 24 or 12
            own.title = t.parent and names[t.parent] and names[t.parent] .. " / " .. own.name or own.name
            for _, a in ipairs(e.affinities or {}) do own.affinities[a] = true end
            for _, a in ipairs(e.offered or {}) do own.offered[a] = true end
            local key = tostring(e.type or b.type) .. ":" .. own.title
            seen[key] = (seen[key] or 0) + 1
            own.key = seen[key] > 1 and key .. "#" .. seen[key] or key
            out[#out + 1] = own
        end
    end
    return out
end

function Tabs.pages(record)
    local out = {}
    for _, t in ipairs(core.stash.get_tab_state() or {}) do
        if t.hidden and t.parent == record then out[#out + 1] = t.record end
    end
    return out
end

function Tabs.can_type()
    local st = core.input.get_state()
    return st.ui_open ~= true and st.game_focused ~= false
end

function Tabs.start(jobs) return { jobs = jobs, at = 1, next_at = 0, done = {}, failed = {}, trace = {} } end

local function trace(r, what, answer)
    local line = what .. ": " .. tostring(answer)
    r.told = r.told or {}
    if not r.told[line] and #r.trace < 30 then
        r.told[line] = true
        r.trace[#r.trace + 1] = line
    end
end

local function part(path, with)
    local ok, e = pcall(core.game_ui.get_element, path, with)
    return ok and type(e) == "table" and e.on_screen and e.rect and e or nil
end

local function press(e)
    if not e then return false, "not on screen" end
    return core.input.click("left", math.floor(e.rect.x + e.rect.w / 2), math.floor(e.rect.y + e.rect.h / 2))
end

local function field_text()
    local e = part(PARTS.text)
    return e and tostring(e.text or "") or nil
end

local function shut(r)
    local ok, why = core.stash_editor.close()
    r.shuts = (r.shuts or 0) + 1
    if ok and r.shuts < 3 then return end
    local done, no = press(part(PARTS.close))
    if not ok then trace(r, "close", tostring(why) .. ", own click " .. (done and "ok" or tostring(no))) end
end

local function next_try(r)
    r.stage, r.since, r.toggled, r.named, r.shown_at, r.opened_at, r.refused, r.typing, r.edit_at, r.shuts, r.pressed, r.why = nil, nil, nil, nil, nil, nil, 0, nil, nil, nil, nil, nil
    r.right, r.ticked = nil, nil
end

local function what_for(job) return job.to ~= job.from and "renaming " .. job.from .. " to " .. job.to or "setting up " .. job.from end

local function give_up(r, job, why)
    if core.stash_editor.is_open() then shut(r) end
    trace(r, "gave up " .. job.from, why)
    r.tries = (r.tries or 0) + 1
    next_try(r)
    r.told = nil
    if r.tries >= TRIES then
        r.failed[#r.failed + 1] = { job = job, why = why }
        r.at, r.tries = r.at + 1, 0
        core.log("ExStash: " .. what_for(job) .. " did not work. " .. table.concat(r.trace, " | "))
        r.trace = {}
        if #r.failed >= 2 and #r.done == 0 then
            for i = r.at, #r.jobs do r.failed[#r.failed + 1] = { job = r.jobs[i], why = why } end
            r.at = #r.jobs + 1
        end
    end
end

local function names_now()
    local out = {}
    for _, t in ipairs(core.stash.get_tab_state() or {}) do if not t.hidden then out[t.record] = tostring(t.name) end end
    return out
end

local function look(r, job)
    local st, why = core.stash_editor.get_state()
    if st then
        if st.record ~= job.record or (st.list and st.list ~= "personal") then return nil, "the editor opened for another tab" end
        local ticked = {}
        for _, a in ipairs(st.pending and st.pending.affinities or st.affinities or {}) do ticked[a] = true end
        return { ticked = ticked, name = st.name, typed = st.pending and st.pending.name_typed, sure = true }
    end
    trace(r, "state", why)
    local ticked, field = {}, nil
    local c, no = core.stash_editor.get_controls()
    if c then
        for _, a in ipairs(c.affinities or {}) do if a.checked then ticked[tostring(a.id)] = true end end
        local f = c.name_field
        field = f and f.shown ~= false and f.w and { rect = f } or nil
    else
        trace(r, "controls", no)
        for _, a in ipairs((core.stash_editor.get_tab(job.record) or {}).affinities or {}) do ticked[a] = true end
        field = part(PARTS.field)
        if not field then
            trace(r, "window", "not found")
            return nil
        end
    end
    return { ticked = ticked, name = job.now or job.from, typed = field_text(), field = field }
end

local function type_name(r, job, seen, now)
    local t = r.typing
    if not t or not t.ready then
        if t and core.game_ui.has_keyboard() == true then
            t.ready, t.left, t.at_letter = true, #job.from + #job.to + 4, 1
        else
            if t and now - t.at < SETTLE_MS then return false, "waiting for the name field" end
            if t and t.clicks >= 3 then return false, "the name field does not take the keyboard" end
            if not seen.field then return false, "no name field" end
            local ok, why = press(seen.field)
            r.typing = { clicks = (t and t.clicks or 0) + (ok and 1 or 0), at = now, caps = t and t.caps }
            return false, ok and "clicked the name field" or why
        end
    end
    if core.game_ui.has_keyboard() ~= true then
        r.typing = { clicks = t.clicks, at = now - SETTLE_MS, caps = t.caps }
        return false, "the name field lost the keyboard"
    end
    if t.wrote then
        local text = field_text()
        if text == job.to or text == nil or text == (job.now or job.from) then return true end
        if now - t.wrote < SETTLE_MS then return false, "typing" end
        trace(r, "typing gave", text == "" and "nothing" or text)
        r.typing = { clicks = 0, at = now - SETTLE_MS, caps = (t.caps == true) ~= (text:lower() == job.to:lower()) }
        return false, "the name field shows " .. text
    end
    if not t.home then
        t.home = core.input.press_key(VK_END)
        return false, "typing"
    end
    if not t.clean and t.left > 0 and seen.typed ~= "" then
        for _ = 1, math.min(5, t.left) do
            if not core.input.press_key(VK_BACK) then break end
            t.left -= 1
        end
        return false, "typing"
    end
    t.clean = true
    for _ = 1, 5 do
        local c = job.to:sub(t.at_letter, t.at_letter)
        if c == "" then break end
        local big = c:match("%a") ~= nil and (c:match("%u") ~= nil) ~= (t.caps == true)
        if big and not core.input.hold_key(VK_SHIFT) then break end
        local ok = core.input.press_key(KEYS[c] or string.byte(c:upper()))
        if big then core.input.release_key(VK_SHIFT) end
        if not ok then break end
        t.at_letter += 1
    end
    if t.at_letter > #job.to then t.wrote = now end
    return false, "typing"
end

local function tick_box(r, affinity)
    local ok, why = core.stash_editor.toggle_affinity(affinity)
    if ok then return true end
    local boxes = part(PARTS.boxes, { children = true })
    for _, row in ipairs(boxes and boxes.children or {}) do
        local label = part(PARTS.boxes .. "/" .. row.index .. "/1")
        if label and label.text == BOXES[affinity] then return press(part(PARTS.boxes .. "/" .. row.index .. "/2")) end
    end
    return false, why
end

function Tabs.step(r, now)
    local job = r.jobs[r.at]
    if not job then return nil end
    local text = job.to ~= job.from and "Renaming " .. job.from .. " to " .. job.to or "Setting up " .. job.from
    if now < r.next_at then return text end
    r.next_at = now + STEP_MS
    r.since = r.since or now
    if now - r.since > TAB_MS then
        give_up(r, job, r.why or "the tab editor did not answer")
        return text
    end
    local editor = core.stash_editor
    if r.stage == "sent" then
        local t = editor.get_tab(job.record)
        if t and t.name == job.to and not editor.is_open() then
            r.done[#r.done + 1] = job
            r.at, r.tries, r.trace, r.told = r.at + 1, 0, {}, nil
            next_try(r)
            return text
        end
        for record, name in pairs(names_now()) do
            if record ~= job.record and name == job.to and r.before[record] ~= name then
                core.log("ExStash: the game gave the name " .. job.to .. " to the tab " .. tostring(r.before[record]))
                for i = r.at, #r.jobs do r.failed[#r.failed + 1] = { job = r.jobs[i], why = "the game renamed another tab: " .. tostring(r.before[record]) } end
                r.at, r.wrong = #r.jobs + 1, { from = tostring(r.before[record]), to = name }
                return text
            end
        end
        if editor.is_open() and not r.pressed and now - r.sent_at > SETTLE_MS then
            r.pressed = true
            local ok, why = press(part(PARTS.apply))
            trace(r, "apply, own click", ok and "ok" or why)
        end
        if now - r.sent_at > 3000 then
            job.now = t and t.name
            give_up(r, job, "the game did not take the change, the tab is called " .. tostring(t and t.name))
        end
        return text
    end
    if not r.stage then
        if editor.is_open() then
            shut(r)
            return text
        end
        r.stage, r.shown_at = "show", now
    end
    if r.stage == "show" then
        local shown, why = core.stash.show_tab({ record = job.record })
        if shown and shown.result == "shown" or now - r.shown_at > 2500 then
            r.stage, r.next_at = "open", now + 350
            if not shown or shown.result ~= "shown" then trace(r, "show", why or shown and shown.result) end
        end
        return text
    end
    if r.stage == "open" then
        if editor.is_open() then
            r.stage, r.edit_at, r.shuts = "edit", now, nil
            return text
        end
        if r.opened_at and now - r.opened_at < 1200 then return text end
        local index = nil
        for _, t in ipairs(core.stash.get_tabs() or {}) do if t.record == job.record then index = t.index end end
        if not index then
            r.why = "the tab is not in the tab bar"
            return text
        end
        r.opened_at = now
        local ok, why = editor.open(index)
        trace(r, "open " .. index, ok and "ok" or why)
        if not ok then r.why = why end
        return text
    end
    if not editor.is_open() then
        give_up(r, job, "the editor was closed")
        return text
    end
    local seen, wrong = look(r, job)
    if wrong then
        give_up(r, job, wrong)
        return text
    end
    if not seen then
        r.why = "the tab editor cannot be read"
        if now - r.edit_at > BLIND_MS then give_up(r, job, r.why) end
        return text
    end
    if not r.right and not seen.sure and seen.typed and seen.typed ~= (job.now or job.from) then
        if now - r.edit_at > SETTLE_MS * 1.5 then give_up(r, job, "the editor opened for the tab " .. seen.typed) end
        return text
    end
    r.right = true
    if job.to ~= seen.name and not r.named then
        local ok, why
        if (r.refused or 0) < 3 then
            ok, why = editor.set_name(job.to)
            if not ok and tostring(why):find("^unsupported") then r.refused = 3 end
            if not ok and why ~= "rate_limited" and (why ~= "focusing" or now - r.edit_at > SETTLE_MS * 2) then r.refused = (r.refused or 0) + 1 end
            trace(r, "name", ok and "typed" or why)
            if ok then r.named = now end
        else
            ok, why = type_name(r, job, seen, now)
            trace(r, "own typing", ok and "typed" or why)
            if ok then r.named = "own" end
        end
        if not ok and why ~= "focusing" then r.why = why end
        return text
    end
    if type(r.named) == "number" and seen.typed and seen.typed ~= job.to then
        if now - r.named > SETTLE_MS then
            trace(r, "the field shows", seen.typed)
            r.named, r.refused = nil, (r.refused or 0) + 1
        end
        return text
    end
    for _, a in ipairs(job.affinities) do
        if not seen.ticked[a] and not (r.toggled and r.toggled[a]) then
            r.toggled = r.toggled or {}
            r.toggled[a] = true
            local ok, why = tick_box(r, a)
            trace(r, "affinity " .. a, ok and "ok" or why)
            r.ticked = r.ticked or ok
            return text
        end
    end
    if job.to == job.from and not r.ticked then
        give_up(r, job, "the affinity could not be set")
        return text
    end
    r.before = names_now()
    local ok, why = editor.apply()
    trace(r, "apply", ok and "ok" or why)
    if not ok then
        ok, why = press(part(PARTS.apply))
        trace(r, "apply, own click", ok and "ok" or why)
        r.pressed = ok
    end
    if ok then r.stage, r.sent_at = "sent", now else r.why = why end
    return text
end

function Tabs.stop(r)
    if core.stash_editor.is_open() then shut(r) end
    if #r.trace > 0 then core.log("ExStash: renaming was stopped. " .. table.concat(r.trace, " | ")) end
end

return Tabs
