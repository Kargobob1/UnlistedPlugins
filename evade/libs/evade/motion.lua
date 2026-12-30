local Stats = require("evade.stats")

local Motion = { rolling = false, ready = true }

local WINDOW_MS, GAP_MS = 250, 200
local LEAST_PACE = 3
local MOST_ROLL = 45
local FRESH_MS, SLOWEST = 8000, 1.5
local walk, roll = nil, nil
local slow = { roll_at = -math.huge, secs = nil, walk_at = -math.huge }
local last = nil

local function walks(act, pace)
    if act.moving ~= nil then return act.moving end
    if act.busy then return tostring(act.action or ""):lower():find("move", 1, true) ~= nil end
    return pace > LEAST_PACE
end

function Motion.reset()
    walk, roll, last = nil, nil, nil
    Motion.rolling, Motion.walking, Motion.action, Motion.now = false, false, nil, nil
end

local function gap(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

function Motion.look(act, now, pos)
    if last and (now - last.t > GAP_MS or gap(last, pos) > MOST_ROLL) then Motion.reset() end
    local dodge = core.movement.get_dodge_roll()
    local rolling = dodge ~= nil and dodge.active == true
    if rolling and not roll and last then
        roll = { t = last.t, x = last.x, y = last.y }
    elseif not rolling and roll then
        local len, secs = gap(roll, pos), (now - roll.t) / 1000
        if len > 2 and secs < 2 then
            Stats.roll(len, secs)
            slow.roll_at, slow.secs = now, secs
        end
        roll = nil
    end
    Motion.rolling, Motion.ready = rolling, dodge == nil or dodge.ready ~= false

    local moving = walks(act, last and now > last.t and gap(last, pos) / (now - last.t) * 1000 or 0)
    local walking = moving and not rolling and act.attacking ~= true
    Motion.walking, Motion.action = walking, act.busy and (act.action or "busy") or nil
    if not walking or not last then
        walk = nil
    else
        walk = walk or { t = last.t, way = 0 }
        walk.way += gap(last, pos)
        local ms = now - walk.t
        if ms >= WINDOW_MS then
            Motion.now = walk.way / ms * 1000
            Stats.speed(Motion.now)
            slow.walk_at = now
            walk = { t = now, way = 0 }
        end
    end

    last = { t = now, x = pos.x, y = pos.y }
end

function Motion.speed() return math.clamp(Motion.now or Stats.walking() or 14, 6, 60) end

function Motion.roll()
    local len, secs = Stats.rolling()
    len, secs = len or 20, secs or 0.5
    local now, usual = last and last.t or 0, Stats.walking()
    if slow.secs and now - slow.roll_at < FRESH_MS then secs = math.clamp(slow.secs, secs, secs * SLOWEST)
    elseif usual and Motion.now and Motion.now > LEAST_PACE and now - slow.walk_at < FRESH_MS then secs *= math.clamp(usual / Motion.now, 1, SLOWEST) end
    return { len = len, speed = len / math.max(secs, 0.05), ready = Motion.ready and not Motion.rolling }
end

return Motion
