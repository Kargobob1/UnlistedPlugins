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

function Look.tiles(list, selected, min)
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
    end, { min = min or 190, gap = 10 })
    return picked
end

local ESC, LAST_KEY = 0x1B, 0xFE
local NAMES = { [0x01] = "Left mouse", [0x02] = "Right mouse", [0x04] = "Middle mouse", [0x05] = "Mouse 4", [0x06] = "Mouse 5", [0x08] = "Backspace", [0x09] = "Tab", [0x0D] = "Enter", [0x10] = "Shift", [0x11] = "Ctrl", [0x12] = "Alt",
    [0x13] = "Pause", [0x14] = "Caps Lock", [0x20] = "Space", [0x21] = "Page Up", [0x22] = "Page Down", [0x23] = "End", [0x24] = "Home", [0x25] = "Left", [0x26] = "Up", [0x27] = "Right", [0x28] = "Down", [0x2D] = "Insert", [0x2E] = "Delete" }
local SKIP = { [0x01] = true, [0x5B] = true, [0x5C] = true, [0x5D] = true }
for vk = 0xA0, 0xA5 do SKIP[vk] = true end
local asked, held = nil, {}

function Look.key_name(vk)
    if NAMES[vk] then return NAMES[vk] end
    if vk >= 0x30 and vk <= 0x39 or vk >= 0x41 and vk <= 0x5A then return string.char(vk) end
    if vk >= 0x60 and vk <= 0x69 then return "Num " .. vk - 0x60 end
    if vk >= 0x70 and vk <= 0x87 then return "F" .. vk - 0x6F end
    return "Key " .. vk
end

local function pressed()
    for vk = 1, LAST_KEY do
        if not SKIP[vk] then
            local down = core.input.is_key_down(vk)
            if down and not held[vk] then return vk end
            held[vk] = down
        end
    end
    return nil
end

function Look.key(id, label, detail, vk, set)
    kit.field(label, function()
        if asked == id then
            local new = pressed()
            if new then
                asked = nil
                if new ~= ESC then
                    vk = new
                    set(new)
                end
            end
        end
        kit.canvas(nil, 34, function(p)
            local theme, waits = core.ui.theme(), asked == id
            local w, h = p:size()
            local off = vk ~= 0 and not waits and select(2, p:hit(w - 32, 0, 32, h))
            local over, clicked = p:hit(0, 0, vk ~= 0 and w - 32 or w, h)
            if off then set(0) end
            if clicked then
                asked, held = not waits and id or nil, {}
                for k = 1, LAST_KEY do held[k] = core.input.is_key_down(k) end
            end
            p:rect(1, 1, w - 2, h - 2, { color = waits and faded(theme.accent, 40) or faded(theme.text, over and 18 or 8), rounding = 8, border = waits and faded(theme.accent, 255) or faded(theme.text, 34), border_width = 1 })
            p:text(12, h / 2 - 8, waits and "Press a key, Esc cancels" or vk == 0 and "No key" or Look.key_name(vk), { size = 13, font = vk ~= 0 and "semibold" or nil, color = waits and theme.text or vk == 0 and theme.muted or theme.text })
            local cross = Look.icon("x")
            if vk ~= 0 and not waits then
                if cross then p:icon(w - 25, h / 2 - 7, cross, { size = 14, color = theme.muted }) else p:text(w - 22, h / 2 - 8, "x", { size = 13, color = theme.muted }) end
            end
        end)
    end, { detail = detail })
end

function Look.timeline(parts)
    kit.canvas(nil, 74, function(p)
        local theme = core.ui.theme()
        local w = p:size()
        local all, least, gap = 0, 74, 4
        for _, c in ipairs(parts) do all += c.seconds end
        local room = w - #parts * least - gap * (#parts - 1)
        local x = 0
        for _, c in ipairs(parts) do
            local wide = least + room * c.seconds / math.max(all, 0.01)
            write(p, x, 2, c.title, wide, { size = 13, font = "semibold", color = theme.text })
            p:rect(x, 26, wide, 22, { color = faded(c.color, 90), rounding = 6, border = faded(c.color, 200), border_width = 1 })
            write(p, x, 54, string.format("%.2f s", c.seconds), wide, { size = 12, font = "mono", color = theme.muted })
            x += wide + gap
        end
    end)
end

function Look.step(title, where, done, open)
    local tick, line = false, false
    kit.canvas(nil, 36, function(p)
        local theme = core.ui.theme()
        local w, h = p:size()
        local over_tick, a = p:hit(0, 0, 40, h)
        local over, b = p:hit(40, 0, w - 40, h)
        tick, line = a, b
        if over or over_tick or open then p:rect(0, 0, w, h, { color = faded(theme.text, open and 14 or 9), rounding = 8 }) end
        local mark = Look.icon("check")
        if done then
            p:circle(20, h / 2, 9, { color = faded(theme.success, 255) })
            if mark then p:icon(14, h / 2 - 6, mark, { size = 12, color = theme.ink }) end
        else
            p:circle(20, h / 2, 9, { color = faded(theme.text, over_tick and 40 or 8), border = faded(theme.muted, 200), border_width = 1.5 })
        end
        local side = p:measure(where, { size = 12 })
        write(p, 42, h / 2 - 8, title, w - side - 66, { size = 13, font = open and "semibold" or nil, color = done and theme.muted or theme.text })
        p:text(w - side - 12, h / 2 - 7, where, { size = 12, color = theme.muted })
    end)
    return tick, line
end

return Look
