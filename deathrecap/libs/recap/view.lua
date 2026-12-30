local Pen = require("recap.pen")
local Words = require("recap.words")

local View = { W = 420 }

local alpha = Pen.alpha
local PAD = 20
local WINDOW = 5000
local RARITY = { unique = { 236, 146, 74, 255 }, rare = { 255, 216, 96, 255 }, magic = { 136, 158, 255, 255 } }
local ELEMENT = { fire = { 255, 122, 64, 255 }, cold = { 104, 190, 255, 255 }, lightning = { 255, 226, 92, 255 }, chaos = { 206, 98, 226, 255 }, physical = { 214, 190, 170, 255 } }
local SHIELD = { 104, 164, 255, 255 }
local ICONS = { ground = "flame", debuff = "droplets", projectile = "target", melee = "swords", unknown = "info" }
View.KINDS = { hit = "One big hit", burst = "Burst", dot = "Damage over time", worn = "Worn down" }

local function plural(n, one, many) return n == 1 and one or many end

local function headline(rec)
    local k = rec.killer
    if not k then return "CAUSE UNCLEAR", "No clear killer" end
    return k.sure and "MOST LIKELY KILLED BY" or "POSSIBLY KILLED BY", k.name
end

local function header(pen, w, rec, th, o)
    local tone = th.error
    if not o.plain then
        pen:rect(1, 1, w - 2, 118, { gradient = { alpha(tone, 74), alpha(tone, 0) }, vertical = true, rounding = 17 })
    end
    local beat = 0.5 + 0.5 * math.sin((o.time or 0) * 3)
    pen:circle(46, 48, 38, { color = alpha(tone, o.still and 70 or 50 + 40 * beat), edge = alpha(tone, 0) })
    pen:circle(46, 48, 23, { color = alpha(th.ink, 210), border = alpha(tone, 230), border_width = 1.6 })
    pen:icon(34, 36, "skull", 24, tone)
    local label, name = headline(rec)
    local killer = rec.killer or {}
    local room = w - 84 - (o.close and 52 or PAD)
    pen:text(84, 19, label, 10.5, tone, { font = "bold" })
    pen:text(84, 33, pen:fit(name, room, 21, "bold"), 21, RARITY[killer.rarity] or th.text, { font = "bold" })
    local parts = {}
    if killer.skill and killer.skill ~= killer.name then parts[1] = killer.skill end
    parts[#parts + 1] = View.KINDS[rec.kind]
    local x = 84
    if killer.element then
        local word = killer.element:gsub("^%l", string.upper)
        local tw = pen:width(word, 11, "semibold") + 16
        local c = ELEMENT[killer.element]
        pen:rect(x, 62, tw, 19, { color = alpha(c, 38), rounding = 9.5, border = alpha(c, 120) })
        pen:text(x + 8, 64.5, word, 11, c, { font = "semibold" })
        x += tw + 8
    end
    pen:text(x, 63.5, pen:fit(table.concat(parts, "  ·  "), w - x - PAD, 12.5, "medium"), 12.5, th.text2, { font = "medium" })
    return 100
end

local function graph(pen, w, y, rec, th, h)
    local x0, gw = PAD, w - PAD * 2
    pen:rect(x0, y, gw, h, { color = alpha(th.raised, 110), rounding = 10, border = alpha(th.muted, 40) })
    local ix, iw, top, ih = x0 + 10, gw - 20, y + 22, h - 42
    pen:line(ix, top + ih / 2, ix + iw, top + ih / 2, 1, alpha(th.muted, 45))
    local pool = math.max(1, rec.pool or 1)
    local function px(dt) return ix + iw * math.clamp(1 + dt / WINDOW, 0, 1) end
    local function snap(v) return (math.floor(pen.x + v * pen.k + 0.5) - pen.x) / pen.k end
    local function py(v) return top + ih * (1 - math.clamp(v / pool, 0, 1)) end
    local line, curve = rec.line or {}, {}
    for i, q in ipairs(line) do
        local a, sum = px(q[1]), q[2] + q[3]
        curve[i] = { a, py(sum) }
        local b = line[i + 1] and snap(px(line[i + 1][1]))
        a = snap(a)
        if b and b > a then
            local mid, base = py(q[2]), top + ih
            if base - mid > 0.3 then pen:rect(a, mid, b - a, base - mid, { gradient = { alpha(th.error, 150), alpha(th.error, 28) }, vertical = true }) end
            if q[3] > 0 and mid - py(sum) > 0.3 then pen:rect(a, py(sum), b - a, mid - py(sum), { color = alpha(SHIELD, 110) }) end
        end
    end
    pen:poly(curve, 2, th.error)
    for i = #(rec.hits or {}), 1, -1 do
        local hit = rec.hits[i]
        local at, level = px(hit.at), nil
        for _, q in ipairs(line) do
            if q[1] <= hit.at then level = q[2] + q[3] end
        end
        local cy = py(level or 0)
        pen:circle(at, cy, i == 1 and 4.5 or 3, { color = th.text, border = th.error, border_width = 1.5 })
        if i == 1 then
            local text = "-" .. Words.number(hit.loss)
            local half = pen:width(text, 12.5, "bold") / 2
            local cx = math.clamp(at, ix + half, ix + iw - half)
            pen:text(cx, y + 5, text, 12.5, th.text, { font = "bold", align = "center" })
            if cy - 6 > y + 21 then pen:line(at, y + 21, at, cy - 6, 1, alpha(th.text, 70)) end
        end
    end
    pen:text(ix, y + h - 16, "5 s before", 10.5, th.muted)
    pen:text(ix + iw, y + h - 16, "death", 10.5, th.muted, { align = "right" })
    return y + h
end

local function tiles(pen, w, y, rec, th)
    local list = {
        { rec.big and Words.number(rec.big.loss) or "-", "Biggest hit", rec.big and math.floor(rec.big.loss / math.max(1, rec.pool) * 100 + 0.5) .. "%" },
        { Words.seconds(rec.fell or 0), rec.fell and rec.fell >= WINDOW - 200 and "Never at full" or "From full to dead" },
        { tostring(rec.near or 0), plural(rec.near, "Enemy close", "Enemies close") },
    }
    local gap = 8
    local tw = (w - PAD * 2 - gap * 2) / 3
    for i, t in ipairs(list) do
        local x = PAD + (i - 1) * (tw + gap)
        pen:rect(x, y, tw, 52, { color = alpha(th.raised, 130), rounding = 10, border = alpha(th.muted, 35) })
        pen:text(x + 11, y + 7, t[1], 18, th.text, { font = "bold" })
        if t[3] then pen:text(x + 17 + pen:width(t[1], 18, "bold"), y + 12.5, t[3], 11.5, th.error, { font = "semibold" }) end
        pen:text(x + 11, y + 32, pen:fit(t[2], tw - 16, 11), 11, th.muted)
    end
    return y + 52
end

local function caption(pen, y, text, th)
    pen:text(PAD, y, text, 10.5, th.muted, { font = "bold" })
    return y + 19
end

local function sources(pen, w, y, rec, th, most)
    y = caption(pen, y, "WHAT HIT YOU", th)
    for i = 1, math.min(most, #(rec.sources or {})) do
        local s = rec.sources[i]
        local c = RARITY[s.rarity] or th.text
        local right = "-" .. Words.number(s.loss) .. "   " .. s.share .. "%"
        local rw = pen:width(right, 12, "semibold")
        pen:icon(PAD, y + 1, ICONS[s.kind] or "zap", 14, th.text2)
        pen:text(PAD + 21, y, pen:fit(s.name, w - PAD * 2 - 33 - rw, 12.5, "medium"), 12.5, c, { font = "medium" })
        pen:text(w - PAD, y, right, 12, th.text2, { font = "semibold", align = "right" })
        pen:rect(PAD, y + 20, w - PAD * 2, 3, { color = alpha(th.muted, 45), rounding = 1.5 })
        pen:rect(PAD, y + 20, math.max(3, (w - PAD * 2) * math.min(1, s.share / 100)), 3, { gradient = { th.error, alpha(th.error, 120) }, rounding = 1.5 })
        y += 31
    end
    return y
end

local function tips(pen, w, y, rec, th, most, lines)
    y = caption(pen, y, "WHAT WOULD HAVE HELPED", th)
    local list = rec.tips or {}
    if #list == 0 then list = { { icon = "info", text = "Nothing stands out. Look at the graph and the hits above." } } end
    for i = 1, math.min(most, #list) do
        local rows = pen:wrap(list[i].text, w - PAD * 2 - 36, 12.5, lines)
        local h = math.max(26, #rows * 16)
        pen:circle(PAD + 13, y + 13, 13, { color = alpha(th.accent, 44) })
        pen:icon(PAD + 6, y + 6, list[i].icon, 14, th.accent)
        local ty = y + (h - #rows * 16) / 2
        for n, row in ipairs(rows) do pen:text(PAD + 36, ty + (n - 1) * 16, row, 12.5, th.text) end
        y += h + 9
    end
    return y
end

function View.draw(pen, w, rec, th, o)
    local y = header(pen, w, rec, th, o)
    if not o.small then
        y = graph(pen, w, y, rec, th, o.graph or 112) + 8
        y = tiles(pen, w, y, rec, th) + 15
        if #(rec.sources or {}) > 0 then y = sources(pen, w, y, rec, th, o.sources or 3) + 6 end
    end
    y = tips(pen, w, y, rec, th, o.small and 2 or o.tips or 3, o.lines or 2)
    if o.foot then
        pen:line(PAD, y + 1, w - PAD, y + 1, 1, alpha(th.muted, 45))
        pen:icon(PAD, y + 11, "map-pin", 13, th.muted)
        pen:text(PAD + 19, y + 10, pen:fit(View.place(rec), w - PAD * 2 - 19, 11.5), 11.5, th.text2)
        y += 39
    end
    return y
end

function View.place(rec)
    local parts = { rec.area or "Unknown area" }
    if rec.area_level then parts[2] = "area level " .. rec.area_level end
    if rec.level then parts[#parts + 1] = "you were level " .. rec.level end
    return table.concat(parts, "  ·  ")
end

function View.text(rec)
    local label, name = headline(rec)
    local out = { "**Death Recap**: " .. View.place(rec), (label:sub(1, 1) .. label:sub(2):lower()) .. ": " .. (rec.killer and name .. (rec.killer.skill and " (" .. rec.killer.skill .. ")" or "") or "-") .. ", " .. (View.KINDS[rec.kind] or ""):lower() }
    if rec.big then out[#out + 1] = "Biggest hit " .. Words.number(rec.big.loss) .. " of " .. Words.number(rec.pool) .. ", from full to dead in " .. Words.seconds(rec.fell) end
    for _, s in ipairs(rec.sources or {}) do out[#out + 1] = "- " .. s.name .. ": " .. Words.number(s.loss) .. " (" .. s.share .. "%)" end
    for _, t in ipairs(rec.tips or {}) do out[#out + 1] = "> " .. t.text end
    return table.concat(out, "\n")
end

return View
