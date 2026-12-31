local Walk = require("orb.walk")

local Report = {}

local PAUSE_MAX_MS = 1000

local r = nil
local recent = nil

function Report.tick(now, how)
    if r and r.how ~= how then Report.done() end
    if not r then
        r = { how = how, from = now, last = now, gap = 0, skills = 0, ignored = 0, wait = 0, orders = Walk.orders, refused = Walk.refused, note = nil, early = 0 }
    end
    r.gap, r.last = math.max(r.gap, now - r.last), now
end

function Report.skill(wait, early)
    if not r then return end
    r.skills += 1
    if early then r.early += 1 else r.wait, r.sum, r.n = math.max(r.wait, wait), (r.sum or 0) + wait, (r.n or 0) + 1 end
end

function Report.pace(ms, length)
    if ms - (length or 0) > PAUSE_MAX_MS then return end
    recent = { ms = recent and recent.ms * 0.8 + ms * 0.2 or ms, length = length or recent and recent.length }
    if not r then return end
    r.pace, r.paces = (r.pace or 0) + ms, (r.paces or 0) + 1
    r.length = length or r.length
end

function Report.ignored(note) if r then r.ignored, r.note = r.ignored + 1, note end end

function Report.done()
    if not r then return end
    local seconds = (r.last - r.from) / 1000
    if seconds >= 1 and (r.skills > 0 or r.how == "held") then
        core.log(string.format("ExOrb: %s %.1f s: %d skills (%d sent early, wait for the server %d ms, longest %d ms, %d refused), one skill every %d ms (the last one takes about %d ms), %d walk orders (%d refused), longest gap between two looks %d ms%s",
            r.how, seconds, r.skills, r.early, (r.sum or 0) / math.max(1, r.n or 0), r.wait, r.ignored, (r.pace or 0) / math.max(1, r.paces or 0), r.length or 0, Walk.orders - r.orders, Walk.refused - r.refused, r.gap, (r.note or Walk.note) and "; last refusal: " .. tostring(r.note or Walk.note) or ""))
    end
    r = nil
end

function Report.recent() return recent end

return Report
