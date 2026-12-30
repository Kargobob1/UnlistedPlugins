local Hands = {}

local CLICK = 0x01
local LEAST_MS, MOST_MS = 200, 1200
local WALKS = 3
local GAP_MS, MODE_MS = 200, 1000

local clicked_at = nil
local last = nil
local mode, mode_at = nil, -math.huge

function Hands.reset() clicked_at, last = nil, nil end

function Hands.busy(pos, now)
    local moves = false
    if last and pos and now > last.t and now - last.t <= GAP_MS then
        moves = math.sqrt((pos.x - last.x) ^ 2 + (pos.y - last.y) ^ 2) / (now - last.t) * 1000 > WALKS
    end
    if not last or not pos or now > last.t then last = pos and { t = now, x = pos.x, y = pos.y } or nil end
    if core.input.is_key_down(CLICK) then
        clicked_at = now
        return true
    end
    if not clicked_at then return false end
    local ago = now - clicked_at
    if ago < LEAST_MS or moves and ago < MOST_MS then return true end
    clicked_at = nil
    return false
end

function Hands.wasd(now)
    if now - mode_at >= MODE_MS then
        mode_at = now
        local ok, m = pcall(function() return core.movement.get_input_mode() end)
        mode = ok and type(m) == "table" and m.mode or nil
    end
    return mode == "wasd"
end

return Hands
