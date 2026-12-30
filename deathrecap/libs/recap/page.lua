local Pen = require("recap.pen")
local Store = require("recap.store")
local View = require("recap.view")
local Words = require("recap.words")

local kit = core.ui.kit
local Page = {}

local TABS = { "Deaths", "Patterns" }
local tab, picked, asking, copied_at = 1, 1, false, -math.huge
local tall = 560
local RARITY = { unique = { 236, 146, 74, 255 }, rare = { 255, 216, 96, 255 } }

function Page.newest() picked = 1 end

local function deaths(preview)
    local list = Store.deaths
    if #list == 0 then
        kit.card("Your deaths", function()
            kit.empty("skull", "No deaths yet", "When you die in a map or in the campaign, the recap shows up here and next to the Resurrect window.")
            if kit.button("Show example in game", { icon = "sparkles", kind = "primary" }) then preview() end
        end)
        return
    end
    picked = math.clamp(picked, 1, #list)
    local now = core.get_utc_time().epoch
    kit.columns({ 2, 3 }, function(i)
        if i == 1 then
            kit.card("Last " .. #list .. (#list == 1 and " death" or " deaths"), function()
                local clicked = kit.list("deaths", #list, function(n)
                    local d = list[n]
                    return { title = d.killer and d.killer.name or "Cause unclear", detail = (d.area or "?") .. "  ·  " .. Words.ago(d.at, now), icon = "skull", icon_color = d.killer and RARITY[d.killer.rarity] or nil }
                end, { selected = picked, fill = true, rows = 12 })
                if clicked and list[clicked] then picked = clicked end
            end)
            return
        end
        kit.card("", function()
            local rec = list[picked]
            kit.canvas(nil, tall, function(p)
                local w = p:size()
                tall = View.draw(Pen.new(p, 0, 0, 1), w, rec, core.ui.theme(), { plain = true, still = true, foot = true, sources = 4, tips = 5, lines = 3, graph = 130 })
            end)
            local fresh = core.get_update_time() - copied_at < 2000
            if kit.button(fresh and "Copied" or "Copy as text", { icon = fresh and "check" or "copy" }) then
                core.imgui.set_clipboard_text(View.text(rec))
                copied_at = core.get_update_time()
            end
            kit.same_line()
            if kit.button("Remove", { icon = "trash-2", kind = "ghost" }) then Store.remove(picked) end
        end)
    end)
end

local function top_rows(list, most)
    local rows = {}
    for i = 1, math.min(most, #list) do rows[i] = { list[i].name, list[i].n } end
    return rows
end

local function patterns(preview)
    local s = Store.patterns()
    local kind = s.kinds[1]
    kit.grid(4, function(i)
        if i == 1 then kit.stat("Deaths kept", #Store.deaths, { icon = "skull" })
        elseif i == 2 then kit.stat("Maps with danger mods seen", Store.maps, { icon = "map" })
        elseif i == 3 then kit.stat("You mostly die to", kind and View.KINDS[kind.name] or "-", { icon = "zap" })
        else kit.stat("Most common damage", s.elements[1] and (s.elements[1].name:gsub("^%l", string.upper)) or "-", { icon = "flame" }) end
    end, { min = 200 })
    kit.columns({ 3, 2 }, function(i)
        if i == 1 then
            kit.card("Map mods you die to", function()
                if #s.mods == 0 then
                    kit.empty("map", "Nothing here yet", "Deaths in maps with dangerous mods are counted here.")
                    return
                end
                local rows = {}
                for n = 1, math.min(9, #s.mods) do
                    local m = s.mods[n]
                    rows[n] = { m.text, m.deaths, m.maps, m.maps >= 4 and { math.floor(m.rate * 100 + 0.5) .. "%", m.rate >= 0.4 and "bad" or m.rate >= 0.2 and "warning" or "muted" } or { "few maps", "muted" } }
                end
                kit.table("mods", { "Mod", "Deaths", "Maps", "Per map" }, rows, { weights = { 6, 1, 1, 1.3 } })
            end)
            return
        end
        kit.card("Who kills you", function()
            if #s.killers == 0 then kit.text("No clear killer yet.", { muted = true }) else kit.table("killers", { "Killer", "Deaths" }, top_rows(s.killers, 5), { weights = { 4, 1 } }) end
        end)
        kit.card("Where", function()
            if #s.areas == 0 then kit.text("No deaths yet.", { muted = true }) else kit.table("areas", { "Area", "Deaths" }, top_rows(s.areas, 4), { weights = { 4, 1 } }) end
        end)
    end)
    if kit.button("Show example in game", { icon = "sparkles" }) then preview() end
    kit.same_line()
    if not asking then
        if kit.button("Clear everything", { icon = "trash-2", kind = "ghost" }) then asking = true end
        return
    end
    if kit.button("Really clear", { icon = "trash-2", kind = "danger" }) then
        Store.clear()
        asking = false
    end
    kit.same_line()
    if kit.button("Keep it", { kind = "ghost" }) then asking = false end
end

function Page.draw(preview)
    kit.heading("Death Recap", { icon = "skull" })
    local _, t = kit.tabs("tabs", TABS, tab)
    tab = t
    if tab == 1 then deaths(preview) else patterns(preview) end
end

return Page
