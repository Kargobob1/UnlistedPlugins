local Locks = { W = 12, H = 5 }

function Locks.set(list)
    local out = {}
    for _, cell in ipairs(type(list) == "table" and list or {}) do
        if type(cell) == "number" and cell >= 0 and cell < Locks.W * Locks.H then out[math.floor(cell)] = true end
    end
    return out
end

function Locks.list(set)
    local out = {}
    for cell in pairs(set) do out[#out + 1] = cell end
    table.sort(out)
    return out
end

function Locks.holds(set, item)
    if not set or next(set) == nil then return false end
    for dy = 0, (item.h or 1) - 1 do for dx = 0, (item.w or 1) - 1 do
        if set[(item.y + dy) * Locks.W + item.x + dx] then return true end
    end end
    return false
end

function Locks.block(x, y, size)
    local w, h = math.min(size, Locks.W), math.min(size, Locks.H)
    local left = math.clamp(x - (w - 1) // 2, 0, Locks.W - w)
    local top = math.clamp(y - (h - 1) // 2, 0, Locks.H - h)
    local out = {}
    for dy = 0, h - 1 do for dx = 0, w - 1 do out[#out + 1] = (top + dy) * Locks.W + left + dx end end
    return out, left, top, w, h
end

function Locks.space(set, w, h)
    if not set or next(set) == nil then return core.inventory.find_space(w, h, "main") end
    local items, why = core.inventory.get_items("main")
    if not items then return nil, why or "no answer" end
    local taken = table.clone(set)
    for _, it in ipairs(items) do for dy = 0, (it.h or 1) - 1 do for dx = 0, (it.w or 1) - 1 do taken[(it.y + dy) * Locks.W + it.x + dx] = true end end end
    for x = 0, Locks.W - w do
        for y = 0, Locks.H - h do
            local free = true
            for dy = 0, h - 1 do for dx = 0, w - 1 do free = free and not taken[(y + dy) * Locks.W + x + dx] end end
            if free then return { x = x, y = y } end
        end
    end
    return nil
end

return Locks
