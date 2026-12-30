local Walk = require("orb.walk")

local Report = {}

local r = nil

function Report.tick(now)
    if not r then
        r = { from = now, last = now, gap = 0, skills = 0, ignored = 0, wait = 0, orders = Walk.orders, refused = Walk.refused, note = nil, early = 0 }
    end
    r.gap, r.last = math.max(r.gap, now - r.last), now
end

function Report.skill(wait, early)
    if not r then return end
    r.skills += 1
    if early then r.early += 1 else r.wait, r.sum, r.n = math.max(r.wait, wait), (r.sum or 0) + wait, (r.n or 0) + 1 end
end
function Report.ignored(note) if r then r.ignored, r.note = r.ignored + 1, note end end

function Report.done()
    if not r then return end
    local seconds = (r.last - r.from) / 1000
    if seconds >= 1 then
        core.log(string.format("ExOrb: held %.1f s: %d skills (%d sent early, wait for the server %d ms, longest %d ms, %d refused), %d walk orders (%d refused), longest gap between two looks %d ms%s",
            seconds, r.skills, r.early, (r.sum or 0) / math.max(1, r.n or 0), r.wait, r.ignored, Walk.orders - r.orders, Walk.refused - r.refused, r.gap, (r.note or Walk.note) and "; last refusal: " .. tostring(r.note or Walk.note) or ""))
    end
    r = nil
end

return Report
