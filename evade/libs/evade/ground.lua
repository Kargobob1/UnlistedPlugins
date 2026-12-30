local Ground = {}

local LOOK_MS = 1000
local grid, stamp, at = nil, nil, -math.huge

function Ground.reset() grid, stamp, at = nil, nil, -math.huge end

function Ground.refresh(area, now)
    if now - at < LOOK_MS then return end
    at = now
    local new = area:get_terrain_stamp()
    if not new or new == stamp then return end
    local bits = area:get_walkable_bits()
    if bits then grid, stamp = bits, new end
end

function Ground.free(x, y)
    if not grid then return true end
    x, y = math.floor(x), math.floor(y)
    if x < 0 or y < 0 or x >= grid.width or y >= grid.height then return false end
    return bit32.extract(string.byte(grid.bits, y * grid.row_bytes + x // 8 + 1) or 0, x % 8) ~= 0
end

function Ground.room(pos, dx, dy, most)
    if not grid then return most end
    local bits, width, height, row = grid.bits, grid.width, grid.height, grid.row_bytes
    for s = 1, most do
        local x, y = math.floor(pos.x + dx * s), math.floor(pos.y + dy * s)
        if x < 0 or y < 0 or x >= width or y >= height then return s - 1 end
        if bit32.extract(string.byte(bits, y * row + x // 8 + 1) or 0, x % 8) == 0 then return s - 1 end
    end
    return most
end

return Ground
