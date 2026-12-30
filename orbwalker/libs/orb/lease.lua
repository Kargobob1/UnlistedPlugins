local Lease = {}

local TTL_MS = 400
local PRIORITY = 10

local held = false
Lease.holder = nil

local function available()
    return core.actor ~= nil and core.actor.claim ~= nil
end

function Lease.hold()
    if not available() then return true end
    local ok, claim, why = pcall(core.actor.claim, { priority = PRIORITY, ttl_ms = TTL_MS, reason = "ExOrb is casting" })
    if ok and claim then
        held, Lease.holder = true, nil
        return true
    end
    held = false
    local owner = tostring(why):match("^owned_by: (.+)")
    Lease.holder = owner
    return owner == nil
end

function Lease.open()
    if not held then return end
    held = false
    pcall(core.actor.release)
end

function Lease.is_held() return held end

return Lease
