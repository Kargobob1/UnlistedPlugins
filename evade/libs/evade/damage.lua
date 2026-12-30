local Stats = require("evade.stats")

local Damage = { most = nil, seen = {} }

local LEFT, TRUST, LONGEST = 0.4, 5, 30
local SPELL = 3.885209
local STRONGER = { magic = 1.3, rare = 1.6 }
local UNSURE = 1.25
local MEASURED = 3
local TOP = 0.75
local GUESS = { normal = 0.04, white = 0.04, magic = 0.06 }
local AGAIN_MS = 5000
local SKILL = [[SELECT p._row AS r, p.BaseMultiplier AS m, s.BaseEffectiveness AS be, s.IncrementalEffectiveness AS ie, s.DamageIncrementalEffectiveness AS de
 FROM gd_GrantedEffects g JOIN gd_GrantedEffectStatSets s ON s._row = g.StatSet JOIN gd_GrantedEffectStatSetsPerLevel p ON p.StatSet = s._row
 WHERE g.Id = ? ORDER BY p.GemLevel DESC LIMIT 1]]
local FLOATS = [[SELECT t.Id AS s, v.value AS v FROM gd_GrantedEffectStatSetsPerLevel__FloatStats f
 JOIN gd_GrantedEffectStatSetsPerLevel__FloatStatsValues v ON v._row = f._row AND v.idx = f.idx JOIN gd_Stats t ON t._row = f.value WHERE f._row = ?]]
local MORE = [[SELECT t.Id AS s, v.value AS v FROM gd_GrantedEffectStatSetsPerLevel__AdditionalStats f
 JOIN gd_GrantedEffectStatSetsPerLevel__AdditionalStatsValues v ON v._row = f._row AND v.idx = f.idx JOIN gd_Stats t ON t._row = f.value WHERE f._row = ?]]
local MONSTER = "SELECT DamageMultiplier AS d, Name AS n FROM gd_MonsterVarieties WHERE Id = ?"
local LEVELS = "SELECT DisplayLevel AS l, Damage AS d FROM gd_DefaultMonsterStats"

local skills, monsters, levels = {}, {}, nil
local raws = {}
local asked, off_until = nil, -math.huge

local function sql(query, ...)
    local data = core.data
    if not data or not data.sql then off_until = math.huge return nil end
    local ok, rows = pcall(data.sql, query, ...)
    if ok and type(rows) == "table" then return rows end
    off_until = core.get_update_time() + AGAIN_MS
    return nil
end

local function skill(name)
    if skills[name] ~= nil then return skills[name] end
    local now = core.get_update_time()
    if asked == now or now < off_until then return nil end
    asked = now
    local rows = sql(SKILL, name)
    if not rows then return nil end
    local row = rows[1]
    if not row then skills[name] = false return false end
    local floats, more = sql(FLOATS, row.r), sql(MORE, row.r)
    if not floats or not more then return nil end
    local s = { times = 1 + (tonumber(row.m) or 0) / 10000, spell = 0, ie = tonumber(row.ie) or 0, de = tonumber(row.de) or 0 }
    for _, list in ipairs({ floats, more }) do
        for _, x in ipairs(list) do
            local v = tonumber(x.v) or 0
            if x.s == "active_skill_damage_+%_final" then s.times *= 1 + v / 100
            elseif tostring(x.s):find("^spell_m%a+_base_") then s.spell += v / 2 end
        end
    end
    s.spell *= (tonumber(row.be) or 0) * SPELL
    skills[name] = s
    return s
end

local function monster(path)
    if monsters[path] ~= nil then return monsters[path] end
    if core.get_update_time() < off_until then return nil end
    local rows = sql(MONSTER, path)
    if not rows then return nil end
    monsters[path] = rows[1] and { times = (tonumber(rows[1].d) or 100) / 100, name = tostring(rows[1].n or "") } or false
    return monsters[path]
end

local function base(level)
    if not levels then
        if core.get_update_time() < off_until then return nil end
        local rows = sql(LEVELS)
        if not rows then return nil end
        levels = {}
        for _, r in ipairs(rows) do levels[tonumber(r.l) or 0] = tonumber(r.d) end
    end
    return levels[math.clamp(math.floor(level), 1, 100)]
end

function Damage.raw(r)
    if not r.skill or not r.source then return nil end
    local got = raws[r.id]
    if got ~= nil then if got then return got[1], got[2] end return nil end
    local s = skill(r.skill)
    if s == nil then return nil end
    local ok, path = pcall(function() return r.source:get_path() end)
    if not s or not ok or type(path) ~= "string" then raws[r.id] = false return nil end
    local level = tonumber(path:match("@(%d+)$"))
    if not level then
        local area = core.object_manager.get_current_area()
        level = area and area:get_level() or nil
    end
    local m = monster((path:gsub("@%d+$", "")))
    if m == nil then return nil end
    local b = level and base(level)
    if not m or not b then raws[r.id] = false return nil end
    local points = b * m.times * s.times
    if s.spell > 0 then points = s.spell * (1 + s.ie * (level - 1)) * (1 + s.de) ^ (level - 1) * s.times end
    raws[r.id] = { points * (STRONGER[r.rarity] or 1), s.spell > 0 }
    local seen = Damage.seen[r.skill]
    if seen then seen.who = m.name end
    return raws[r.id][1], raws[r.id][2]
end

local function left(spell)
    local t = Stats.data.taken and Stats.data.taken[spell and "spell" or "attack"]
    return t and math.exp(t.log) or LEFT
end

local function estimate(r)
    local points, spell = Damage.raw(r)
    if not points or not Damage.most or Damage.most <= 0 then return nil end
    return points * left(spell) / Damage.most
end

function Damage.learn(points, spell, share)
    if not points or points <= 0 or share <= 0.005 or not Damage.most then return end
    local part = math.clamp(share * Damage.most / points, 0.03, 3)
    Stats.data.taken = Stats.data.taken or {}
    local key = spell and "spell" or "attack"
    local t = Stats.data.taken[key] or { n = 0, log = math.log(LEFT) }
    t.n += 1
    t.log += (math.log(part) - t.log) / math.min(t.n + TRUST, LONGEST)
    Stats.data.taken[key] = t
    Stats.touch()
end

function Damage.of(r)
    local seen = r.skill and Damage.seen[r.skill]
    if r.skill and not seen then
        seen = { boss = r.boss == true }
        Damage.seen[r.skill] = seen
    end
    local hits, sum, top = Stats.hits(r)
    local share, how = nil, nil
    if hits >= MEASURED then
        share, how = sum / hits, "measured"
        share = r.skill and math.max(share, top * TOP) or share * UNSURE
    else
        local e = estimate(r)
        if e then share, how = (e * UNSURE + sum) / (1 + hits), "estimated"
        elseif (r.kind == "melee" or r.kind == "projectile") and not r.boss and r.rarity ~= "rare" and r.rarity ~= "unique" then share, how = GUESS[r.rarity or "normal"] or GUESS.normal, "guess" end
    end
    if seen then seen.share, seen.how = share, how end
    return share, how
end

function Damage.weigh(r)
    local share, n = Stats.harm(r)
    if share and n >= MEASURED then return share, n end
    local e = estimate(r)
    if e then return e, MEASURED end
    return share, n
end

function Damage.new_area() raws = {} end

function Damage.title(skill)
    local s = skill:gsub("^[GEM][ASPT][ASAT]*(%u%l)", "%1"):gsub("(%l)(%u)", "%1 %2"):gsub("(%u)(%u%l)", "%1 %2"):gsub("(%a)(%d)", "%1 %2")
    return s
end

function Damage.list()
    local by = {}
    for skill, s in pairs(Damage.seen) do by[skill] = { skill = skill, share = s.share, how = s.how, who = s.who, hits = 0 } end
    for key, h in pairs(Stats.data.harm) do
        local skill = key:match("^(.-)%+?/")
        if h.hits and skill ~= "projectile" and skill ~= "melee" then
            local e = by[skill] or { skill = skill, hits = 0 }
            by[skill] = e
            e.hits += h.hits
            if h.hits >= MEASURED or not e.share then
                local share = math.max(h.got / h.hits, h.top * TOP)
                if e.how ~= "measured" or share > e.share then e.share, e.how = share, "measured" end
            end
        end
    end
    local out = {}
    for _, e in pairs(by) do out[#out + 1] = e end
    table.sort(out, function(a, b)
        local x, y = a.share or -1, b.share or -1
        return x ~= y and x > y or x == y and a.skill < b.skill
    end)
    return out
end

return Damage
