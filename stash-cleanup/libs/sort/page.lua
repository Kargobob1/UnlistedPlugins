local Kinds = require("sort.kinds")
local Run = require("sort.run")
local Locks = require("locks")
local kit = core.ui.kit
local Page = {}

local BOARD, GAP, HEAD, LINE = 270, 10, 34, 19
local HOLD_S = 1.6
local ICONS = { currency = "coins", waystone = "map", fragment = "layers", gem = "gem", flask = "flask-conical", essence = "sparkles", rune = "zap", unique = "star" }

local tiles, seen, pulse = {}, {}, {}
local selected, spotlight, last_time = nil, nil, nil
local BRUSH = { 1, 2, 4 }
local PLACE = 52
local brush, shade, wake, bag_time = 3, {}, {}, nil
local high, legend = BOARD, 1

local function faded(c, alpha) return { c[1], c[2], c[3], alpha } end
local function tint(kind, alpha) return faded((Kinds.by_id[kind] or Kinds.by_id.other).color, alpha) end
local function ease(from, to, dt, speed) return from + (to - from) * (1 - math.exp(-dt * speed)) end

function Page.share(job)
    if job.first == 0 then return job.sorted and 1 or 0 end
    return math.clamp((job.first - job.left) / job.first, 0, 1)
end

local function fit(p, text, width, opts)
    local font = { size = opts.size, font = opts.font }
    if p:measure(text, font) <= width then return text end
    while #text > 1 and p:measure(text .. "..", font) > width do text = text:sub(1, -2) end
    return text .. ".."
end

local function arrange(n, w, h)
    local best = nil
    for cols = math.min(n, 4), 14 do
        local rows = math.ceil(n / cols)
        local size = math.min((w - GAP * (cols - 1)) / cols, (h - GAP * (rows - 1)) / rows - HEAD)
        if size > 0 and (not best or size > best.size) then best = { cols = cols, size = size, rows = rows } end
    end
    local wide = (w - GAP * (best.cols - 1)) / best.cols
    local cards = {}
    for i = 1, n do
        local c, r = (i - 1) % best.cols, (i - 1) // best.cols
        cards[i] = { x = c * (wide + GAP), y = r * (best.size + HEAD + GAP), w = wide, h = best.size + HEAD, size = best.size - 6 }
    end
    return cards, best.rows * (best.size + HEAD) + GAP * (best.rows - 1)
end

local function kind_of(board, r) return r.unique and board.home and board.home.unique and "unique" or r.kind or "other" end

local function match(board, now)
    local changed = false
    for _, box in ipairs(board.list) do changed = changed or seen[box.tab.record] ~= box.rows end
    if not changed then return end
    seen = {}
    local open = {}
    for _, box in ipairs(board.list) do
        seen[box.tab.record] = box.rows
        for _, r in ipairs(box.rows) do open[box.tab.record * 1000 + r.y * box.size + r.x] = r end
    end
    local loose = {}
    for _, t in ipairs(tiles) do
        local r = not t.gone and open[t.slot]
        if r and r.key == t.key then
            open[t.slot] = nil
        elseif not t.into then
            t.gone = t.gone or now
            loose[t.key] = loose[t.key] or {}
            table.insert(loose[t.key], t)
        end
    end
    for slot, r in pairs(open) do
        local t = loose[r.key] and table.remove(loose[r.key])
        if not t then
            t = { key = r.key, size = 0 }
            tiles[#tiles + 1] = t
        end
        t.slot, t.row, t.record, t.gone = slot, r, r.record, nil
    end
end

local function header(p, theme, board, t, card, kinds, on)
    local name, to = t.title, nil
    for _, n in ipairs(board.names or {}) do if n.record == t.record and n.to ~= n.from then to = n.to end end
    local opts = { size = 12.5, font = "semibold", color = theme.text }
    if to then
        local old = fit(p, name, card.w * 0.35, opts)
        local w = p:measure(old, { size = 12.5, font = "semibold" })
        p:text(card.x + 9, card.y + 5, old, { size = 12.5, font = "semibold", color = theme.muted })
        p:icon(card.x + 11 + w, card.y + 7, "chevron-right", { size = 12, color = theme.accent })
        p:text(card.x + 25 + w, card.y + 5, fit(p, to, card.w - w - 34, opts), { size = 12.5, font = "semibold", color = theme.accent })
    else
        p:text(card.x + 9, card.y + 5, fit(p, name, card.w - 18, opts), opts)
    end
    local x = card.x + 10
    if #kinds == 0 then
        p:text(x, card.y + 19, "Free", { size = 10.5, color = theme.muted })
        return
    end
    for i, k in ipairs(kinds) do
        local text = Kinds.by_id[k].name
        local w = p:measure(text, { size = 10.5 })
        if x + 9 + w > card.x + card.w - 8 then
            if i == 1 then text = fit(p, text, card.w - 30, { size = 10.5 }) else break end
        end
        p:circle(x + 3, card.y + 26, 2.6, { color = tint(k, 255) })
        p:text(x + 9, card.y + 19, text, { size = 10.5, color = on and theme.text2 or theme.muted })
        x += 17 + w
    end
end

local function waiting(p, theme, w, h)
    local cards
    cards, h = arrange(14, w, h)
    local sweep = (p:time() * 0.55) % 1.6 - 0.3
    for i, c in ipairs(cards) do
        local near = math.max(0, 1 - math.abs((c.x + c.w / 2) / w - sweep) * 5)
        p:rect(c.x, c.y, c.w, c.h, { color = faded(theme.text, 7 + 12 * near), rounding = 12, border = faded(theme.accent, 18 + 120 * near), border_width = 1 })
        for k = 0, 2 do p:rect(c.x + 10, c.y + 12 + k * 15, (c.w - 20) * ({ 0.55, 0.8, 0.4 })[(i + k) % 3 + 1], 6, { color = faded(theme.text, 10 + 20 * near), rounding = 3 }) end
    end
    p:rect(w / 2 - 150, h / 2 - 44, 300, 80, { color = faded(theme.ink, 240), rounding = 14, border = faded(theme.accent, 90), border_width = 1 })
    p:text(w / 2, h / 2 - 27, "Open your stash", { size = 19, font = "bold", color = theme.text, align = "center" })
    p:text(w / 2, h / 2 + 3, "Then all your tabs show up here", { size = 13, color = theme.text2, align = "center" })
end

local function draw_board(T)
    local hovered = nil
    kit.canvas(nil, high + 8 + legend * LINE, function(p)
        local theme, board = core.ui.theme(), T.board
        local w = p:size()
        local now = p:time()
        local dt = last_time and math.clamp(now - last_time, 0, 0.1) or 0
        if last_time and now - last_time > 1 then tiles, seen = {}, {} end
        last_time = now
        if theme.reduce_motion then dt = 10 end
        if not board or #(board.tabs or {}) == 0 then return waiting(p, theme, w, high) end
        local cards, need = arrange(#board.tabs, w, BOARD)
        local tall = math.min(high, need)
        if need > high + 0.5 then cards = arrange(#board.tabs, w, high) end
        high = need
        local by_record, size_of = {}, {}
        for i, t in ipairs(board.tabs) do by_record[t.record] = cards[i] end
        for _, box in ipairs(board.list) do size_of[box.tab.record] = box.size end
        match(board, now)
        local job = T.job
        local into = board.into or {}
        local function spot(t)
            local card, n = by_record[t.record], size_of[t.record]
            if not card or not n then return nil end
            local pitch = card.size / n
            return card.x + (card.w - card.size) / 2 + t.row.x * pitch, card.y + HEAD + t.row.y * pitch, pitch
        end

        for i, t in ipairs(board.tabs) do
            local c = cards[i]
            local over, clicked = p:hit(c.x, c.y, c.w, c.h)
            if clicked then selected = t.key end
            local on = selected == t.key
            local kinds = t.special and Run.kinds_for(t) or board.takes and board.takes[t.record] or {}
            local main = tint(kinds[1] or "other", 255)
            pulse[t.record] = ease(pulse[t.record] or 0, 0, dt, 3)
            local glow = pulse[t.record]
            if on or glow > 0.05 then p:glow(c.x, c.y, c.w, c.h, { color = faded(main, math.floor(math.max(on and 46 or 0, glow * 150))), size = 14, rounding = 12 }) end
            p:rect(c.x, c.y, c.w, c.h, { gradient = { faded(main, on and 40 or over and 30 or 20), faded(theme.ink, 210) }, vertical = true, rounding = 12, border = on and faded(main, 210) or faded(theme.text, over and 60 or 24), border_width = 1 })
            header(p, theme, board, t, c, kinds, on or over)
            local left, top = c.x + (c.w - c.size) / 2, c.y + HEAD
            if t.special then
                local cx, cy, r = c.x + c.w / 2, top + c.size / 2, c.size * 0.27
                for k = 1, 3 do p:circle(cx, cy, r * (0.9 + k * 0.28 + glow * 0.35), { color = faded(main, math.floor(20 - k * 5 + glow * 30)) }) end
                p:ring(cx, cy, r, (now * 0.12) % 1, { thickness = 2, color = faded(main, job and 220 or 90), track = faded(main, 40) })
                p:icon(cx, cy - r * 0.45, ICONS[kinds[1] or ""] or "package", { size = r * 0.9, color = main, align = "center" })
                if into[t.record] then p:text(cx, top + c.size - 17, "+" .. into[t.record], { size = 12.5, font = "bold", color = theme.text, align = "center" }) end
            elseif not size_of[t.record] then
                p:text(c.x + c.w / 2, top + c.size / 2 - 8, "Not read yet", { size = 11.5, color = theme.muted, align = "center" })
            else
                p:rect(left, top, c.size, c.size, { color = faded(theme.text, 9), rounding = 6 })
            end
        end

        for i = #tiles, 1, -1 do
            local t = tiles[i]
            if t.gone and not t.into then
                local carry = job and job.carry
                if carry and carry.id == t.row.id and by_record[carry.to.record] then
                    t.into = carry.to.record
                elseif now - t.gone > HOLD_S then
                    t.into = -1
                end
            end
            local x, y, pitch = spot(t)
            if t.into == -1 or not x then
                t.size = ease(t.size, 0, dt, 9)
                if t.size < 0.04 or not x then table.remove(tiles, i) end
            elseif t.into then
                local c = by_record[t.into]
                local gx, gy = c.x + c.w / 2 - pitch / 2, c.y + HEAD + c.size / 2 - pitch / 2
                t.x, t.y = ease(t.x or x, gx, dt, 8), ease(t.y or y, gy, dt, 8)
                if math.abs(t.x - gx) + math.abs(t.y - gy) < 6 then
                    pulse[t.into] = 1
                    table.remove(tiles, i)
                end
            else
                if not t.gone then t.x, t.y = t.x and ease(t.x, x, dt, 12) or x, t.y and ease(t.y, y, dt, 12) or y end
                t.size = ease(t.size, t.gone and 1.25 or 1, dt, 10)
            end
        end
        for pass = 1, 2 do
            for _, t in ipairs(tiles) do
                local x, y, pitch = spot(t)
                if x and t.x then
                    local flying = t.gone ~= nil or math.abs(t.x - x) + math.abs(t.y - y) > 1.5
                    if flying == (pass == 2) then
                        local kind = kind_of(board, t.row)
                        local off = spotlight ~= nil and spotlight ~= kind and not flying
                        local inset = pitch > 7 and 0.7 or 0.35
                        local tw, th = (t.row.w * pitch - inset * 2) * t.size, (t.row.h * pitch - inset * 2) * t.size
                        local tx = math.clamp(t.x + inset + (t.row.w * pitch - inset * 2 - tw) / 2, 0, w - tw)
                        local ty = math.clamp(t.y + inset + (t.row.h * pitch - inset * 2 - th) / 2, 0, tall - th)
                        local over = not flying and p:hit(t.x, t.y, t.row.w * pitch, t.row.h * pitch)
                        if over then hovered = t.row end
                        if flying then p:glow(tx, ty, tw, th, { color = tint(kind, 170), size = 9, rounding = 3 }) end
                        p:rect(tx, ty, tw, th, { gradient = { tint(kind, off and 26 or over and 255 or 225), tint(kind, off and 16 or over and 230 or 150) }, vertical = true, rounding = math.min(3, pitch * 0.28), border = (over or flying) and faded(theme.text, 220) or nil, border_width = (over or flying) and 1 or nil })
                    end
                end
            end
        end

        local there = {}
        for _, t in ipairs(tiles) do if t.row.kind then there[kind_of(board, t.row)] = true end end
        local x, y, lit, lines = 2, tall + 8, nil, 1
        for _, k in ipairs(Kinds.list) do
            if there[k.id] then
                local tw = p:measure(k.name, { size = 11.5 })
                if x + tw + 14 > w then x, y, lines = 2, y + LINE, lines + 1 end
                if lines <= legend then
                    if p:hit(x - 4, y - 2, tw + 20, LINE) then lit = k.id end
                    p:circle(x + 4, y + 8, 3.5, { color = tint(k.id, 255) })
                    p:text(x + 12, y, k.name, { size = 11.5, color = spotlight == k.id and theme.text or theme.muted })
                end
                x += tw + 26
            end
        end
        spotlight, legend = lit, lines
    end)
    return hovered
end

local function control(T, busy, hovered)
    local job = T.job
    if job then
        kit.callout(job.hint and "warning" or "info", job.text)
        kit.meter(Page.share(job))
        if kit.button(job.stopping and "Stopping" or "Stop", { kind = "danger", icon = "x" }) then T.stop() end
    elseif busy then
        kit.callout("info", "The selling side is at work. Wait until it is done.")
    else
        local go = kit.button("Tidy my stash", { kind = "primary", icon = "sparkles" })
        kit.callout(T.tone, T.text)
        if go then return T.start() end
    end
    if hovered then
        local kind = Kinds.by_id[hovered.kind or "other"]
        kit.text((hovered.stack > 1 and hovered.stack .. "x " or "") .. hovered.name .. ": " .. (hovered.kind and kind.name or "stays where it is"), { color = faded(kind.color, 255) })
    end
end

local function options(T)
    local changed, v = kit.toggle("Name tabs after what is in them", T.cfg.rename)
    if changed then
        T.cfg.rename = v
        T.save()
    end
    changed, v = kit.toggle(#T.cfg.locks > 0 and "Sort in the bag, except " .. #T.cfg.locks .. " locked places" or "Sort in the bag too", T.cfg.bag)
    if changed then
        T.cfg.bag = v
        T.save()
    end
    if #T.memory.renames > 0 then
        local list = {}
        for i, n in ipairs(T.memory.renames) do if i <= 6 then list[i] = n.from .. " is now " .. n.to end end
        kit.text(table.concat(list, ", ") .. ". Other plugins need the new names.", { muted = true })
    end
end

local function places(T)
    local board, tab = T.board, nil
    for _, t in ipairs(board and board.tabs or {}) do
        if t.key == selected then tab = t end
    end
    if not tab then
        kit.text("Click a tab on the board to choose what goes into it. Until then the plugin decides by what is in it and by its name, and remembers it.", { muted = true })
    elseif tab.special then
        local names = {}
        for _, k in ipairs(Run.kinds_for(tab)) do names[#names + 1] = Kinds.by_id[k].name end
        kit.text(tab.title .. " is a special tab" .. (#names > 0 and " for: " .. table.concat(names, ", ") or ""))
        kit.text("Whatever fits goes in there first.", { muted = true })
    elseif not T.job then
        local names, on, now = {}, {}, {}
        for _, k in ipairs(board.takes and board.takes[tab.record] or {}) do now[k] = true end
        for i, k in ipairs(Kinds.list) do
            names[i] = k.name
            if now[k.id] or T.memory.pins[k.id] == tab.key then on[i] = true end
        end
        kit.field(fit({ measure = function(_, t) return #t * 6.6 end }, tab.title .. " takes", 180, {}), function()
            local changed, picked = kit.multiselect("takes", names, on, { placeholder = "Nothing yet", max_label = 2 })
            if changed then
                local kinds = {}
                for i, k in ipairs(Kinds.list) do if picked[i] then kinds[k.id] = true end end
                T.pin(tab, kinds)
            end
        end)
        if not tab.can_edit then kit.text("The game does not let anyone rename free tabs, so this one keeps its name.", { muted = true }) end
    end
    if not T.job and (next(T.memory.pins) or next(T.memory.homes)) then
        if kit.button("Forget all places", { kind = "ghost", icon = "refresh-cw" }) then T.forget() end
        kit.tooltip("The next run decides again what goes where")
    end
end

local function bag_picture(T)
    local under = nil
    kit.canvas(nil, PLACE * Locks.H, function(p)
        local theme, w, now = core.ui.theme(), p:size(), p:time()
        local dt = bag_time and now - bag_time < 1 and math.clamp(now - bag_time, 0, 0.1) or 10
        bag_time = now
        if theme.reduce_motion then dt = 10 end
        local pitch = math.min(w / Locks.W, PLACE)
        local x0 = (w - pitch * Locks.W) / 2
        local over, hit = nil, false
        for cell = 0, Locks.W * Locks.H - 1 do
            local x, y = cell % Locks.W, cell // Locks.W
            local on, clicked = p:hit(x0 + x * pitch, y * pitch, pitch, pitch)
            if on then over, hit = { x, y }, clicked end
            p:rect(x0 + x * pitch + 2, y * pitch + 2, pitch - 4, pitch - 4, { color = faded(theme.text, 9), rounding = 7, border = faded(theme.text, 16), border_width = 1 })
        end
        for _, r in ipairs(T.bag or {}) do
            local kind = r.unique and "unique" or r.kind or "other"
            p:rect(x0 + r.x * pitch + 5, r.y * pitch + 5, r.w * pitch - 10, r.h * pitch - 10, { gradient = { tint(kind, 225), tint(kind, 130) }, vertical = true, rounding = 6 })
            if over and over[1] >= r.x and over[1] < r.x + r.w and over[2] >= r.y and over[2] < r.y + r.h then under = r end
        end
        for cell = 0, Locks.W * Locks.H - 1 do
            local want = T.locks[cell] and 1 or 0
            if now >= (wake[cell] or 0) or dt == 10 then shade[cell] = ease(shade[cell] or 0, want, dt, 14) end
            local s = shade[cell] or 0
            if s > 0.03 then
                local x, y = x0 + (cell % Locks.W) * pitch, (cell // Locks.W) * pitch
                local inset = 2 + (1 - s) * pitch * 0.3
                p:rect(x + inset, y + inset, pitch - inset * 2, pitch - inset * 2, { color = faded(theme.ink, math.floor(120 * s)), rounding = 7, border = faded(theme.accent, math.floor(190 * s)), border_width = 1.5 })
                p:icon(x + pitch / 2, y + pitch / 2 - pitch * 0.19 * s, "lock", { size = pitch * 0.38 * s, color = faded(theme.accent, math.floor(255 * s)), align = "center" })
            end
        end
        if over then
            local cells, left, top, bw, bh = Locks.block(over[1], over[2], BRUSH[brush])
            local open = true
            for _, c in ipairs(cells) do open = open and T.locks[c] == true end
            local color = open and theme.warning or theme.accent
            p:rect(x0 + left * pitch + 1, top * pitch + 1, bw * pitch - 2, bh * pitch - 2, { color = faded(color, 34), rounding = 8, border = faded(color, 255), border_width = 2 })
            if hit then
                for _, c in ipairs(cells) do wake[c] = now + (math.abs(c % Locks.W - over[1]) + math.abs(c // Locks.W - over[2])) * 0.03 end
                T.lock(cells)
            end
        end
    end)
    return under
end

function Page.bag(T)
    T.bag_seen_at = core.get_update_time()
    kit.columns({ 2.3, 1 }, function(i)
        if i == 1 then
            kit.card("Your bag", function()
                local under = bag_picture(T)
                local text = "Click to lock places or to open them again."
                if under then text = (under.stack > 1 and under.stack .. "x " or "") .. under.name .. (Locks.holds(T.locks, under) and ": stays in your bag" or T.cfg.bag and ": goes into your stash" or ": stays, the bag is not sorted in") end
                kit.text(text, { muted = true })
            end)
        else
            kit.card("Locked places", function()
                local changed, v = kit.segmented("brush", { "1", "2 x 2", "4 x 4" }, brush)
                if changed then brush = v end
                kit.kv("Locked", #T.cfg.locks .. " of " .. Locks.W * Locks.H)
                kit.text("What lies in a locked place stays there. Nothing is put in, and nothing in it is sold.", { muted = true })
                if #T.cfg.locks > 0 and kit.button("Unlock all", { kind = "ghost", icon = "x" }) then T.lock(table.clone(T.cfg.locks)) end
            end)
        end
    end)
end

local function numbers(job)
    local left = "..."
    if job.moves >= 40 and job.left > 0 then
        local s = (core.get_update_time() - job.began) / job.moves * job.left * 2.2 / 1000
        left = s < 50 and "under a minute" or "about " .. math.ceil(s / 60) .. " min"
    end
    kit.kv("Moves", job.moves)
    kit.kv("Put into special tabs", job.stored)
    kit.kv("Still to sort", job.left)
    kit.kv("Time left", job.left > 0 and left or "done")
    if #(job.names or {}) > 0 and not job.hint then kit.text("When everything is in its place, this menu closes for a moment and " .. Run.waiting(job) .. ".", { muted = true }) end
end

function Page.draw(T, busy)
    T.seen_at = core.get_update_time()
    local hovered = draw_board(T)
    local run = T.job and T.job.began
    kit.columns(run and { 1, 1 } or { 1.25, 1, 1 }, function(i)
        if i == 1 then
            kit.card("Tidy up", function() control(T, busy, hovered) end)
        elseif run then
            kit.card("Right now", function() numbers(T.job) end)
        elseif i == 3 then
            kit.card("Options", function() options(T) end)
        else
            kit.card("What goes where", function() places(T) end)
        end
    end)
end

return Page
