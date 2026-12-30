local Others = { dodges = false, since = nil, fine = false }

local KNOWN = { pinguupilot = "Pinguu-Pilot", ["pinguupilot-custom"] = "Pinguu-Pilot Custom" }
local EVERY_MS, LIST_MS, CLEAR = 1500, 5000, 4
local at, list_at, names, calm = -math.huge, -math.huge, {}, 0

function Others.names()
    local now = core.get_update_time()
    if now - list_at < LIST_MS then return names end
    list_at, names = now, {}
    local ok, all = pcall(function() return core.host.get_plugins() end)
    if ok and type(all) == "table" then for _, p in ipairs(all) do if p.loaded and KNOWN[p.id] then names[#names + 1] = KNOWN[p.id] end end end
    return names
end

function Others.look(now, pos, covered)
    if not covered or now - at < EVERY_MS then return end
    at = now
    if #Others.names() == 0 then Others.dodges = false return end
    local ok, d = pcall(function() return core.nav.get_danger({ x = math.floor(pos.x), y = math.floor(pos.y) }) end)
    if not ok or type(d) ~= "table" then return end
    if d.in_danger then
        calm, Others.fine = 0, false
        if not Others.dodges then
            Others.dodges = true
            if not Others.since then
                Others.since = now
                core.log("ExEvade: " .. names[1] .. " has its own dodging switched on, too. Please switch it off there")
            end
        end
    else
        calm += 1
        if calm >= CLEAR then Others.dodges, Others.fine = false, true end
    end
end

return Others
