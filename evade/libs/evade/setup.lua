local Setup = {}

local WISH, SEEN, EVERY_MS = "lua.orbwalker.setup", "setup_seen", 1000
local at = -math.huge

function Setup.look(now, switch)
    if now - at < EVERY_MS then return end
    at = now
    local wish = core.get_setting(WISH)
    if type(wish) ~= "string" or wish == core.storage.get(SEEN) then return end
    core.storage.set(SEEN, wish)
    local to = wish:match("^%d+ evade=(%a+)$")
    if to ~= "on" and to ~= "off" then return end
    switch:set(to == "on")
    core.log("ExEvade: \"Set up for me\" in ExOrb switched \"Dodge for me\" " .. to)
end

return Setup
