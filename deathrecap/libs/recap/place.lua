local Place = { rect = nil }

local GAP = 18
local READS, MAX_READS, MAX_CHILDREN, MAX_DEPTH = 10, 900, 120, 12
local queue, head, found, spot = nil, 1, nil, nil

function Place.reset()
    Place.rect, queue, head, found, spot = nil, nil, 1, nil, nil
end

local function element(path, children)
    local ok, el = pcall(core.game_ui.get_element, #path == 0 and "" or path, children and { children = true } or nil)
    return ok and type(el) == "table" and el or nil
end

local function child(path, i)
    local out = table.clone(path)
    out[#out + 1] = i
    return out
end

local function real(r) return type(r) == "table" and (r.w or 0) > 4 and (r.h or 0) > 4 end

local function window(path, sw, sh)
    local best = nil
    for n = #path, 1, -1 do
        local el = element(table.move(path, 1, n, 1, {}))
        local r = el and el.rect
        if real(r) then
            if r.w > sw * 0.6 or r.h > sh * 0.75 then break end
            if not best then best = { x = r.x, y = r.y, w = r.w, h = r.h } else
                local x, y = math.min(best.x, r.x), math.min(best.y, r.y)
                best = { x = x, y = y, w = math.max(best.x + best.w, r.x + r.w) - x, h = math.max(best.y + best.h, r.y + r.h) - y }
            end
        end
    end
    return best
end

local function merge(a, b)
    if not a then return b end
    if not b then return a end
    local x, y = math.min(a.x, b.x), math.min(a.y, b.y)
    return { x = x, y = y, w = math.max(a.x + a.w, b.x + b.w) - x, h = math.max(a.y + a.h, b.y + b.h) - y }
end

function Place.search(sw, sh)
    if Place.rect and not queue then return end
    if not queue then queue, head = { {} }, 1 end
    for _ = 1, READS do
        local path = queue[head]
        if not path or head > MAX_READS then
            if found then Place.rect = found else head = #queue + 1 end
            return
        end
        head += 1
        local el = element(path, true)
        for _, c in ipairs(el and el.children or {}) do
            local text = (tostring(c.text or "") .. " " .. tostring(c.name or "")):lower()
            if c.on_screen == true and real(c.rect) and text:find("resurrect", 1, true) then
                found = merge(found, window(child(path, c.index), sw, sh))
                Place.rect = found
            end
            if c.visible and (c.child_count or 0) > 0 and c.child_count <= MAX_CHILDREN and #path < MAX_DEPTH then queue[#queue + 1] = child(path, c.index) end
        end
    end
end

local function touches(a, b, gap)
    return a.x < b.x + b.w + gap and b.x < a.x + a.w + gap and a.y < b.y + b.h + gap and b.y < a.y + a.h + gap
end
Place.touches = touches

function Place.middle(sw, sh, k)
    local w = math.max(sw * 0.36, 620 * k)
    return { x = (sw - w) / 2, y = 0, w = w, h = sh }
end

function Place.pick(sw, sh, bar, k, side, size)
    local taken = Place.rect or Place.middle(sw, sh, k)
    local key = table.concat({ sw, sh, bar, k, side }, "|")
    local function free(r)
        if r.x < 0 or r.y < 0 or r.x + r.w > sw or r.y + r.h > sh then return false end
        return not touches(r, taken, GAP * k)
    end
    if spot and spot.key == key and free(spot) then return spot.x, spot.y, spot.k, spot.small end
    local sides = side == "left" and { "left", "right" } or { "right", "left" }
    for _, small in ipairs({ false, true }) do
        for _, zoom in ipairs({ 1, 0.88, 0.76 }) do
            local w, h = size(small)
            local s = k * zoom
            w, h = w * s, h * s
            for _, where in ipairs(sides) do
                local x = where == "right" and sw - bar - w - 24 * k or bar + 24 * k
                local r = { x = x, y = math.max(12 * k, (sh - h) * 0.46), w = w, h = h, k = s, small = small, key = key }
                if free(r) then
                    spot = r
                    return r.x, r.y, r.k, r.small
                end
            end
        end
    end
    spot = nil
    return nil
end

return Place
