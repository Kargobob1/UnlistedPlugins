local Stats = { data = nil }

local VERSION, SAVE_MS = 1, 10000
local KEPT = { "speeds", "rolls", "harm", "late", "taken" }
local dirty, saved_at = false, -math.huge
local MOST_HARM, MOST_LATE = 200, 80
local LATE_STEP, LATE_SPAN = 0.1, 0.3
local LATE_LEAST, LATE_SHARE = 2, 0.34
local LATE_SEEN = {
    GSEzomyteReaperLightningStrike = { [5] = 4, [6] = 2 },
    GABaronWolfBloodTeleSlam = { [9] = 1, [10] = 3 }, GABaronCorruptWolfBloodTeleSlam = { [10] = 2 },
    GABaronHumanLacerateSlamRight = { [19] = 1, [20] = 1 },
    GSWifeMonsterDelayedBlast = { [15] = 2 }, GSWifeMonsterDelayedBlastLarge = { [15] = 2 },
}

local function fresh()
    return { v = VERSION, speeds = {}, rolls = { n = 0, len = 0, secs = 0 }, harm = {}, late = {} }
end

local function room(all, most, worth)
    local n, name, least = 0, nil, math.huge
    for k, e in pairs(all) do
        n += 1
        local w = worth(e)
        if w and w < least then name, least = k, w end
    end
    if n < most then return true end
    if not name then return false end
    all[name] = nil
    return true
end

local function numbered(t)
    local out = {}
    for k, n in pairs(t) do
        k = tonumber(k)
        if k then out[k] = (out[k] or 0) + n end
    end
    return out
end

function Stats.load()
    local old = core.storage.get("stats")
    Stats.data = fresh()
    if type(old) ~= "table" or old.v ~= VERSION then return end
    for _, k in ipairs(KEPT) do if type(old[k]) == "table" then Stats.data[k] = old[k] end end
    Stats.data.speeds = numbered(Stats.data.speeds)
    for _, l in pairs(Stats.data.late) do l.ages = numbered(l.ages) end
end

function Stats.clear()
    Stats.data = fresh()
    core.storage.set("stats", Stats.data)
    dirty = false
end

function Stats.touch() dirty = true end

function Stats.save(now, must)
    if not dirty or not must and now - saved_at < SAVE_MS then return end
    dirty, saved_at = false, now
    core.storage.set("stats", Stats.data)
end

function Stats.speed(cells)
    local step = math.floor(cells * 2 + 0.5)
    if step < 1 or step > 200 then return end
    Stats.data.speeds[step] = (Stats.data.speeds[step] or 0) + 1
    dirty = true
end

function Stats.roll(len, secs)
    local r = Stats.data.rolls
    r.n, r.len, r.secs = r.n + 1, r.len + len, r.secs + secs
    dirty = true
end

local function harm_key(r) return (r.skill or r.kind) .. (r.kind == "late" and "+" or "") .. "/" .. (r.boss and "boss" or r.rarity or "-") end
function Stats.harmed(r, share)
    local all, key = Stats.data.harm, harm_key(r)
    if not all[key] then
        if not room(all, MOST_HARM, function(h) return h.n end) then return end
        all[key] = { n = 0, share = 0 }
    end
    local h = all[key]
    h.n += 1
    h.share += share
    if share > 0.003 then h.hits, h.got, h.top = (h.hits or 0) + 1, (h.got or 0) + share, math.max(h.top or 0, share) end
    dirty = true
end
function Stats.hits(r)
    local h = Stats.data.harm[harm_key(r)]
    if not h or not h.hits then return 0, 0, 0 end
    return h.hits, h.got, h.top
end
function Stats.harm(r)
    local h = Stats.data.harm[harm_key(r)]
    if h then return h.share / h.n, h.n end
    return nil
end

local function late_row(skill)
    local all = Stats.data.late
    if not all[skill] then
        if not room(all, MOST_LATE, function(l) return l.hurt end) then return nil end
        local l = { ages = {}, hurt = 0, safe = 0, n = 0, depth = 0, share = 0 }
        for step, n in pairs(LATE_SEEN[skill] or {}) do l.ages[step] = n l.hurt += n end
        all[skill] = l
    end
    return all[skill]
end
function Stats.late(skill, age, depth, share)
    local l = late_row(skill)
    if not l then return end
    dirty = true
    if not age then l.safe += 1 return end
    local step = math.floor(age / LATE_STEP + 0.5)
    l.ages[step] = (l.ages[step] or 0) + 1
    l.hurt, l.n, l.depth, l.share = l.hurt + 1, l.n + 1, l.depth + math.clamp(depth, -99, 99), l.share + share
end
function Stats.late_time(skill)
    local l = Stats.data.late[skill] or LATE_SEEN[skill] and late_row(skill)
    if not l then return nil end
    local most, sum = 0, 0
    for first in pairs(l.ages) do
        local n, s = 0, 0
        for step = first, first + LATE_SPAN / LATE_STEP - 1 do
            local c = l.ages[step] or 0
            n, s = n + c, s + c * step
        end
        if n > most or n == most and s < sum then most, sum = n, s end
    end
    if most < LATE_LEAST or most < l.hurt / 2 or most / (most + l.safe) < LATE_SHARE then return nil end
    return sum / most * LATE_STEP
end

function Stats.walking()
    local best, most = nil, 2
    for step, n in pairs(Stats.data.speeds) do if n > most then best, most = step / 2, n end end
    return best
end

function Stats.rolling()
    local r = Stats.data.rolls
    if r.n < 3 then return nil end
    return r.len / r.n, r.secs / r.n
end

return Stats
