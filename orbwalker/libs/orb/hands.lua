local Hands = {}

local CLICK = 0x01
local LEAST_MS, MOST_MS = 200, 1200
local WALKS = 3
local GAP_MS, MODE_MS = 200, 1000
local SHORT_MS = 300
local KEYS_MS = 100
local STEPS = { 0x57, 0x41, 0x53, 0x44, 0x25, 0x26, 0x27, 0x28 }

local clicked_at, pressed_at, free_at = nil, nil, nil
local last = nil
local mode, mode_at = nil, -math.huge

function Hands.reset() clicked_at, pressed_at, free_at, last = nil, nil, nil, nil end

local function steps()
    for _, vk in ipairs(STEPS) do
        if core.input.is_key_down(vk) then return true end
    end
    return false
end

function Hands.busy(pos, now, wasd, on_enemy, casting)
    local moves = false
    if last and pos and now > last.t and now - last.t <= GAP_MS then
        moves = math.sqrt((pos.x - last.x) ^ 2 + (pos.y - last.y) ^ 2) / (now - last.t) * 1000 > WALKS
    end
    if not last or not pos or now > last.t then last = pos and { t = now, x = pos.x, y = pos.y } or nil end
    local keys = wasd and steps()
    if core.input.is_key_down(CLICK) then
        pressed_at = pressed_at or now
        if wasd and (now - pressed_at > (keys and KEYS_MS or SHORT_MS) or on_enemy()) then
            clicked_at = nil
            return false
        end
        clicked_at, free_at = now, now
        return true
    end
    pressed_at = nil
    if not clicked_at then return false end
    if casting and not keys and now - clicked_at < MOST_MS then free_at = now end
    local ago = now - free_at
    if ago < (keys and KEYS_MS or LEAST_MS) or not keys and moves and ago < MOST_MS then return true end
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
