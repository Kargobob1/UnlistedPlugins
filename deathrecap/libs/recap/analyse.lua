local Words = require("recap.words")

local Analyse = { WINDOW_MS = 5000 }

local LOOKBACK_MS = 1500
local ON_TIME_MS, NEARLY_MS = 150, 350
local FLOOR = 0.01
local HELD = { frozen = "Frozen", stunned = "Stunned", heavy_stun = "Heavy stunned", pinned = "Pinned", electrocuted = "Electrocuted", petrified = "Petrified" }
local ATTACK = { melee = "Melee hit", nova = "Area attack", slam = "Slam", cone = "Cone attack", beam = "Beam", area = "Area attack", projectile = "Projectile", delayed = "Delayed blast", ground = "Ground effect" }

local function pool(s) return s.life + s.es + s.ward end

local function rank(d) return (d.boss or d.rarity == "unique") and 1.3 or d.rarity == "rare" and 1.15 or 1 end

local function outside(t, from, to)
    if t < from then return from - t end
    if t > to then return t - to end
    return 0
end

local function title(d)
    return d.name or d.effect or ATTACK[d.kind] or "Unknown attack"
end

local function suspects(samples, i, share)
    local t0, t1 = samples[i - 1].t, samples[i].t
    local seen, out = {}, {}
    for j = i, 1, -1 do
        local s = samples[j]
        if t1 - s.t > LOOKBACK_MS then break end
        for _, d in ipairs(s.dangers) do
            local c = seen[d.id]
            if not c then
                c = { d = d, aimed = false, score = 0 }
                seen[d.id] = c
                out[#out + 1] = c
            end
            c.aimed = c.aimed or d.hits and t1 - s.t <= 600
            local score = 0
            if d.hits_in then
                local off = outside(s.t + d.hits_in * 1000, t0, t1)
                score = off <= ON_TIME_MS and 3 or off <= NEARLY_MS and 1.5 or 0
            elseif t1 - s.t <= 400 and d.distance <= 2 then
                score = 1.2
            end
            if d.active and d.kind == "ground" and t1 - s.t <= 300 and (d.hits or d.distance <= 0) then
                score = math.max(score, share < 0.15 and 2 or 1)
            end
            c.score = math.max(c.score, score)
        end
    end
    local list = {}
    for _, c in ipairs(out) do
        local score = c.score * (c.aimed and 1 or 0.35) * rank(c.d)
        if score >= 0.4 then
            list[#list + 1] = { name = title(c.d), kind = c.d.kind, skill = c.d.skill, rarity = c.d.rarity, boss = c.d.boss, id = c.d.id, score = score }
        end
    end
    for _, name in ipairs(samples[i].ground) do
        list[#list + 1] = { name = name, kind = "ground", id = "ground:" .. name, score = share < 0.15 and 2 or 0.8 }
    end
    if share < 0.12 then
        for _, b in ipairs(samples[i].debuffs) do
            if b.dot then list[#list + 1] = { name = b.name, kind = "debuff", id = "debuff:" .. b.id, score = 1.6 } end
        end
    end
    table.sort(list, function(a, b) return a.score > b.score end)
    return list
end

local function gather(samples, first, full)
    local hits, by, order = {}, {}, {}
    for i = first + 1, #samples do
        local before, after = samples[i - 1], samples[i]
        local loss = pool(before) - pool(after)
        local share = loss / full
        if share >= FLOOR then
            local list = suspects(samples, i, share)
            local best, sum = list[1], 0
            local used = {}
            for _, c in ipairs(list) do
                if c.score < best.score * 0.6 then break end
                used[#used + 1] = c
                sum += c.score
            end
            if #used == 0 then
                used, sum = { { name = "Unknown", kind = "unknown", score = 1, blind = true } }, 1
            end
            for _, c in ipairs(used) do
                local key = c.name
                local row = by[key]
                if not row then
                    row = { name = c.name, kind = c.kind, rarity = c.rarity, boss = c.boss, loss = 0, weight = 0, skills = {}, ids = {}, blind = c.blind }
                    by[key] = row
                    order[#order + 1] = row
                end
                local part = loss * c.score / sum
                row.loss += part
                row.weight += part * (c.blind and 0 or c.score)
                if c.id then row.ids[c.id] = true end
                if c.skill then row.skills[c.skill] = (row.skills[c.skill] or 0) + part end
            end
            hits[#hits + 1] = { t = after.t, gap = after.t - before.t, loss = loss, before = pool(before), name = used[1].name, kind = used[1].kind }
        end
    end
    for _, row in ipairs(order) do
        local most = 0
        for id, part in pairs(row.skills) do
            if part > most then row.skill, most = id, part end
        end
    end
    table.sort(order, function(a, b) return a.loss > b.loss end)
    return hits, order
end

local function lasted(samples, ms, check)
    local stop, total = samples[#samples].t, 0
    for i = 2, #samples do
        if stop - samples[i].t <= ms and check(samples[i - 1]) then total += math.min(500, samples[i].t - samples[i - 1].t) end
    end
    return total
end

local function warning(samples, row, hit)
    if not row or row.blind or not hit then return 0 end
    local from = nil
    for _, s in ipairs(samples) do
        if s.t <= hit.t then
            for _, d in ipairs(s.dangers) do
                if row.ids[d.id] and d.hits and d.hits_in and d.kind ~= "ground" and math.abs(s.t + d.hits_in * 1000 - hit.t) <= NEARLY_MS then from = from or s.t end
            end
        end
    end
    return from and hit.t - from or 0
end

local function advice(samples, out, ctx)
    local tips = {}
    local function add(rank_, icon, text) tips[#tips + 1] = { rank = rank_, icon = icon, text = text } end
    local top, big = out.killer, out.big

    local stood, where = 0, nil
    local counts = {}
    for i = 2, #samples do
        for _, name in ipairs(samples[i - 1].ground) do
            if samples[#samples].t - samples[i].t <= Analyse.WINDOW_MS then
                counts[name] = (counts[name] or 0) + math.min(500, samples[i].t - samples[i - 1].t)
                if counts[name] > stood then stood, where = counts[name], name end
            end
        end
    end
    if stood >= 1000 then add(out.kind == "dot" and 1 or 4, "flame", "You stood in " .. where .. " for " .. Words.seconds(stood) .. ". Step out of it first, then fight.") end

    for id, word in pairs(HELD) do
        local ms = lasted(samples, 2500, function(s)
            for _, b in ipairs(s.debuffs) do
                if b.id == id then return true end
            end
            return false
        end)
        if ms >= 300 then add(2, "lock", word .. " for " .. Words.seconds(ms) .. " right before you died. A charm or more threshold against it helps.") end
    end

    local drank, idle, dry = false, 0, 0
    for i = 2, #samples do
        local s = samples[i - 1]
        if s.flask then
            if s.flask.active then drank = true end
            if s.lmax > 0 and s.life > 0 and s.life < s.lmax * 0.5 then
                local ms = math.min(500, samples[i].t - s.t)
                if s.flask.ready then idle += ms elseif not s.flask.active and s.flask.charges < s.flask.need then dry += ms end
            end
        end
    end
    if not drank and idle >= 400 then
        add(3, "flask-conical", "Your life flask was ready below half life for " .. Words.seconds(idle) .. " and was not used.")
    elseif dry >= 400 then
        add(5, "flask-conical", "Your life flask was empty when you dropped below half life.")
    end

    if big and out.kind == "hit" then
        local left = big.before
        if left >= out.pool * 0.9 then
            add(2.5, "shield", "One moment took " .. Words.number(big.loss) .. " of your " .. Words.number(out.pool) .. ". More life, energy shield or mitigation is the only way to take that.")
        else
            add(4.5, "shield", "You had " .. Words.number(left) .. " left of " .. Words.number(out.pool) .. " when the big hit came. Full life may have saved you.")
        end
    end

    if out.warning >= 500 then
        add(3.5, "zap", "The attack could be seen " .. Words.seconds(out.warning) .. " before it landed. That is enough time for a dodge roll.")
    end

    local res = top and top.element and ctx.res and tonumber(ctx.res[top.element])
    if res and res < 75 then
        add(res < 50 and 2.2 or 4.2, "shield", "This looks like " .. top.element .. " damage, and your " .. top.element .. " resistance was " .. math.floor(res) .. "%. The usual cap is 75%.")
    end

    if out.near >= 8 then add(6, "swords", out.near .. " enemies were close to you. Fight from the edge of a pack, not from the middle.") end
    for i, m in ipairs(ctx.mods or {}) do
        if i > 2 then break end
        local fits = top and top.element and Words.element(m.key) == top.element
        add(fits and 3.8 or 6 + i, "map", "Map mod: " .. m.text)
    end

    table.sort(tips, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.text < b.text
    end)
    local list = {}
    for i = 1, math.min(5, #tips) do list[i] = { icon = tips[i].icon, text = tips[i].text } end
    return list
end

function Analyse.run(samples, ctx)
    local n = #samples
    if n < 2 then return nil end
    local stop = samples[n].t
    local first = n
    while first > 1 and stop - samples[first - 1].t <= Analyse.WINDOW_MS do first -= 1 end
    if first == n then return nil end
    local full, lmax = 0, 0
    for i = first, n do
        full = math.max(full, samples[i].lmax + samples[i].emax, pool(samples[i]))
        lmax = math.max(lmax, samples[i].lmax)
    end
    if full <= 0 then return nil end

    local hits, order = gather(samples, first, full)
    local total, big, slow = 0, nil, 0
    for _, h in ipairs(hits) do
        total += h.loss
        if not big or h.loss > big.loss then big = h end
        if h.kind == "ground" or h.kind == "debuff" then slow += h.loss end
    end

    local fell = stop - samples[first].t
    for i = n, first, -1 do
        if pool(samples[i]) >= full * 0.9 then
            fell = stop - samples[i].t
            break
        end
    end
    local quick = nil
    for i = first, n do
        if stop - samples[i].t <= 1500 then
            quick = math.max(quick or 0, pool(samples[i]))
        end
    end

    local out = { pool = math.floor(full), near = 0, big = big }
    out.kind = big and big.loss >= full * 0.55 and big.gap <= 400 and "hit"
        or total > 0 and slow >= total * 0.6 and "dot"
        or (quick or 0) >= full * 0.6 and "burst" or "worn"
    for i = first, n do
        if stop - samples[i].t <= 1000 then out.near = math.max(out.near, samples[i].near or 0) end
    end

    local killer = nil
    for _, row in ipairs(order) do
        if not row.blind then
            killer = row
            break
        end
    end
    if killer and killer.loss < total * 0.15 then killer = nil end
    if killer then
        local sure = killer.weight / killer.loss >= 2 and killer.loss >= total * 0.5
        out.killer = { name = killer.name, skill = Words.skill(killer.skill), kind = killer.kind, rarity = killer.rarity, boss = killer.boss or nil, sure = sure, element = Words.element(killer.skill, killer.name) }
        local worst = nil
        for _, h in ipairs(hits) do
            if h.name == killer.name and (not worst or h.loss > worst.loss) then worst = h end
        end
        out.warning = warning(samples, killer, worst)
    else
        out.warning = 0
    end
    out.tips = advice(samples, out, ctx or {})

    out.sources = {}
    for i = 1, math.min(5, #order) do
        local r = order[i]
        out.sources[i] = { name = r.name, skill = Words.skill(r.skill), kind = r.kind, rarity = r.rarity, loss = math.floor(r.loss + 0.5), share = math.floor(r.loss / math.max(1, total) * 100 + 0.5) }
    end
    out.line, out.hits = {}, {}
    for i = first, n do
        local s = samples[i]
        out.line[#out.line + 1] = { math.floor(s.t - stop), math.floor(s.life), math.floor(s.es + s.ward) }
    end
    table.sort(hits, function(a, b) return a.loss > b.loss end)
    for i = 1, math.min(4, #hits) do
        out.hits[i] = { at = math.floor(hits[i].t - stop), loss = math.floor(hits[i].loss + 0.5), name = hits[i].name }
    end
    out.big = big and { loss = math.floor(big.loss + 0.5), at = math.floor(big.t - stop) } or nil
    out.fell = math.floor(fell)
    out.debuffs = {}
    for _, b in ipairs(samples[n - 1].debuffs) do
        if #out.debuffs < 6 and not table.find(out.debuffs, b.name) then out.debuffs[#out.debuffs + 1] = b.name end
    end
    out.warning = math.floor(out.warning)
    return out
end

return Analyse
