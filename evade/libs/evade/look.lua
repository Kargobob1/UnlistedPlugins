local Look = {}

local kit = core.ui.kit
local names = nil

function Look.icon(...)
    if not names or next(names) == nil then
        names = {}
        for _, name in ipairs(core.ui.icons() or {}) do names[name] = true end
    end
    for _, name in ipairs({ ... }) do if names[name] then return name end end
    return nil
end

local function faded(c, a) return { c[1], c[2], c[3], a } end

local function write(p, x, y, text, room, o)
    if p:measure(text, { size = o.size, font = o.font }) > room then
        while #text > 1 and p:measure(text .. "...", { size = o.size, font = o.font }) > room do text = text:sub(1, -2) end
        text = text:gsub("[%s,.:]+$", "") .. "..."
    end
    p:text(x, y, text, o)
end

function Look.switch(id, label, detail, value, set)
    kit.field(label, function()
        local changed, to = kit.switch(id, value == true)
        if changed then set(to) end
    end, { detail = detail })
end

function Look.number(id, label, detail, value, set, o)
    kit.field(label, function()
        local changed, to = kit.number(id, value, o)
        if changed then set(to) end
    end, { detail = detail })
end

function Look.choice(id, label, detail, value, set, options)
    kit.field(label, function()
        local changed, i = kit.dropdown(id, options, value + 1)
        if changed then set(i - 1) end
    end, { detail = detail })
end

function Look.status(color, title, detail)
    kit.canvas(nil, 52, function(p)
        local theme = core.ui.theme()
        local w, h = p:size()
        p:rect(1, 1, w - 2, h - 2, { color = faded(color, 22), rounding = 12, border = faded(color, 90), border_width = 1 })
        p:circle(24, h / 2, 9, { color = faded(color, 50) })
        p:circle(24, h / 2, 4.5, { color = faded(color, 255) })
        local size = p:measure(title, { size = 15, font = "semibold" })
        p:text(44, h / 2 - 10, title, { size = 15, font = "semibold", color = theme.text })
        write(p, 44 + size + 14, h / 2 - 8, detail, w - size - 74, { size = 13, color = theme.text2 })
    end)
end

function Look.tiles(list, selected)
    local picked = nil
    kit.grid(#list, function(i)
        kit.canvas(nil, 68, function(p)
            local theme, tile, on = core.ui.theme(), list[i], i == selected
            local w, h = p:size()
            local over, clicked = p:hit(0, 0, w, h)
            if clicked then picked = i end
            p:rect(1, 1, w - 2, h - 2, { color = on and faded(theme.accent, 38) or faded(theme.text, over and 18 or 8), rounding = 12, border = on and faded(theme.accent, 255) or faded(theme.text, over and 70 or 28), border_width = on and 2 or 1 })
            local x = 16
            if tile.icon then
                p:icon(x, h / 2 - 10, tile.icon, { size = 20, color = on and theme.accent or theme.text2 })
                x = 48
            end
            write(p, x, h / 2 - 20, tile.title, w - x - 34, { size = 14, font = "semibold", color = theme.text })
            write(p, x, h / 2 + 2, tile.text, w - x - 12, { size = 12, color = on and theme.text2 or theme.muted })
            if on then p:circle(w - 19, 19, 5, { color = faded(theme.accent, 255) }) end
        end)
    end, { min = 190, gap = 10 })
    return picked
end

function Look.chips(list, min)
    local picked = nil
    kit.grid(#list, function(i)
        kit.canvas(nil, 34, function(p)
            local theme, chip = core.ui.theme(), list[i]
            local w, h = p:size()
            local over, clicked = p:hit(0, 0, w, h)
            if clicked then picked = chip.id end
            local mark = Look.icon("check")
            p:rect(1, 1, w - 2, h - 2, { color = chip.on and faded(theme.accent, over and 60 or 40) or faded(theme.text, over and 16 or 6), rounding = 8, border = chip.on and faded(theme.accent, 150) or faded(theme.text, 30), border_width = 1 })
            if chip.on and mark then p:icon(11, h / 2 - 7, mark, { size = 14, color = theme.accent }) else p:circle(18, h / 2, chip.on and 4 or 3, { color = chip.on and faded(theme.accent, 255) or faded(theme.muted, 120) }) end
            write(p, 34, h / 2 - 8, chip.title, w - 44, { size = 13, color = chip.on and theme.text or theme.muted })
        end)
    end, { min = min, gap = 8 })
    return picked
end

function Look.scale(list)
    kit.canvas(nil, 72, function(p)
        local theme = core.ui.theme()
        local w = p:size()
        local wide, gap = (w - 14 * (#list - 1)) / #list, 14
        for i, c in ipairs(list) do
            local x = (i - 1) * (wide + gap)
            local mark = p:measure(c.word, { size = 12, font = "medium" })
            write(p, x, 4, c.title, wide, { size = 13, font = "semibold", color = c.fill > 0 and theme.text or theme.muted })
            write(p, x, 24, c.text, wide, { size = 12, color = theme.muted })
            p:rect(x, 46, wide, 6, { color = faded(theme.text, 20), rounding = 3 })
            if c.fill > 0 then p:rect(x, 46, wide * c.fill, 6, { color = faded(theme.accent, c.fill >= 1 and 255 or 150), rounding = 3 }) end
            if mark <= wide then p:text(x, 56, c.word, { size = 12, font = "medium", color = c.fill > 0 and theme.text2 or theme.muted }) end
        end
    end)
end

return Look
