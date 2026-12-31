local Pilot = {}

local IDS = { "pinguupilot", "pinguupilot-custom" }
local BY_HAND = { hotkey = true, harness = true, ["scheduled stop"] = true }

function Pilot.parse(text)
    local out = { events = {} }
    for line in text:gmatch("[^\n]+") do
        local key, value = line:match("^(%w+)=(.*)$")
        if key and key:match("^e%d+$") then
            local at, what = value:match("^(%d%d:%d%d:%d%d) (.*)$")
            if at then out.events[#out.events + 1] = { at = at, text = what } end
        elseif key == "running" then out.running = value == "true"
        elseif key == "status" or key == "phase" or key == "task" then out[key] = value end
    end
    if out.running == nil then return nil end
    return out
end

function Pilot.read()
    local on, found = {}, nil
    for _, p in ipairs(core.host.get_plugins() or {}) do on[p.id] = p.enabled and p.loaded end
    for _, id in ipairs(IDS) do
        local text = on[id] and core.get_setting("lua." .. id .. ".bot_status")
        local bot = type(text) == "string" and Pilot.parse(text) or nil
        if bot and (not found or bot.running and not found.running) then
            bot.id = id
            found = bot
        end
    end
    return found
end

function Pilot.stopped(bot)
    local why = bot and not bot.running and bot.status and bot.status:match("^stopped: (.*)$") or nil
    return why, why ~= nil and BY_HAND[why] == true
end

return Pilot
