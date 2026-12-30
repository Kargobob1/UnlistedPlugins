local Damage = require("evade.damage")

local Rules = {}

local ALWAYS, TIGHT, NEVER = 0, 1, 2
local OWN = 3
local TWICE = 2
local MODES = { "Always", "When it gets tight", "Never" }
Rules.OWN = OWN
Rules.CLASSES = { "deadly", "dangerous", "medium", "light" }
Rules.NAMES = { deadly = "Deadly", dangerous = "Dangerous", medium = "Medium", light = "Almost nothing" }
Rules.MODES = MODES
local RANK = { light = 1, medium = 2, dangerous = 3, deadly = 4 }

local function style(t)
    local all = { deadly = ALWAYS, dangerous = TIGHT, medium = TIGHT, light = TIGHT, keep = 40, deadly_from = 40, dangerous_from = 15, medium_from = 5,
        melee = true, projectiles = true, blasts = true, ground = true, arena = true, normal = true, magic = true, rare = true, boss = true,
        roll = 0, react = 1.6, spare = 1.3, swing = true }
    for k, v in pairs(t) do all[k] = v end
    return all
end
local STYLES = {
    [0] = style({ dangerous = ALWAYS, medium = ALWAYS, keep = 70, spare = 1.6 }),
    [1] = style({}),
    [2] = style({ medium = NEVER, light = NEVER, keep = 35, roll = 1 }),
}

local ui = core.ui
local function keep(e)
    e:set_visible(false)
    return e
end
local pick = keep(ui.dropdown{ id = "style", label = "Style", panel = "Dodging", options = { "Careful", "Balanced", "Greedy", "Own settings" }, default = 1 })
Rules.flask_on = keep(ui.checkbox{ id = "flask", label = "Drink a life flask while it dodges", panel = "Dodging", default = true })
Rules.flask_at = keep(ui.slider_int{ id = "flask_at", label = "Drink below (% of life)", panel = "Dodging", default = 50, min = 10, max = 90 })

local HARD, FROM, HOW = "Own settings: which hits", "Own settings: from what", "Own settings: how"
local own = {}
local function class(id, text) own[id] = keep(ui.dropdown{ id = id, label = text, panel = HARD, options = MODES, default = STYLES[1][id] }) end
class("deadly", "Deadly hits")
class("dangerous", "Dangerous hits")
class("medium", "Medium hits")
class("light", "Hits that do almost nothing")
local function number(id, text, least, most) own[id] = keep(ui.slider_int{ id = id, label = text, panel = HARD, default = STYLES[1][id], min = least, max = most }) end
number("keep", "Life I want to keep (%)", 5, 95)
number("deadly_from", "Deadly from (% of full life)", 10, 100)
number("dangerous_from", "Dangerous from (% of full life)", 3, 90)
number("medium_from", "Medium from (% of full life)", 1, 50)
for _, x in ipairs({ { "melee", "Plain swings" }, { "projectiles", "Projectiles" }, { "blasts", "Slams, blasts, cones and beams" }, { "ground", "Burning and other bad ground" }, { "arena", "Boss attacks on the whole arena" },
    { "normal", "Normal monsters" }, { "magic", "Magic monsters" }, { "rare", "Rare monsters" }, { "boss", "Bosses and unique monsters" } }) do
    own[x[1]] = keep(ui.checkbox{ id = "from_" .. x[1], label = x[2], panel = FROM, default = true })
end
own.roll = keep(ui.dropdown{ id = "roll", label = "Use the dodge roll", panel = HOW, options = { "Whenever it helps", "Dangerous and deadly hits", "Only deadly hits", "Never" }, default = 0 })
own.react = keep(ui.slider_float{ id = "react", label = "Starts at most so long before a hit (s)", panel = HOW, default = 1.6, min = 0.3, max = 1.6, step = 0.1 })
own.spare = keep(ui.slider_float{ id = "spare", label = "Time to spare for the only safe place (s)", panel = HOW, default = 1.3, min = 0.7, max = 3, step = 0.1 })
own.swing = keep(ui.checkbox{ id = "swing", label = "Finish my attack first when there is time", panel = HOW, default = true })

Rules.now = STYLES[1]
Rules.picks = {}

function Rules.load()
    local all = core.storage.get("picks")
    Rules.picks = type(all) == "table" and all or {}
end

function Rules.pick(skill, what)
    Rules.picks[skill] = what
    core.storage.set("picks", Rules.picks)
end

function Rules.look()
    local now = STYLES[pick:get()]
    if not now then
        now = {}
        for id, e in pairs(own) do now[id] = e:get() end
    end
    Rules.now = now
    Rules.flask = Rules.flask_on:get() and Rules.flask_at:get() / 100 or nil
    return now
end

function Rules.style() return pick:get() end
function Rules.set_style(i)
    pick:set(i)
    Rules.look()
end

function Rules.change(id, value)
    local from = STYLES[pick:get()]
    if from then
        for k, e in pairs(own) do e:set(from[k]) end
        pick:set(OWN)
    end
    own[id]:set(value)
    Rules.look()
end

function Rules.class(share, left)
    local o = Rules.now
    if share >= left or share * 100 >= o.deadly_from then return "deadly" end
    return share * 100 >= o.dangerous_from and "dangerous" or share * 100 >= o.medium_from and "medium" or "light"
end

local function wanted(t, o)
    local r = t.row
    local kind = t.kind == "melee" and "melee" or t.kind == "projectile" and "projectiles" or t.kind == "ground" and "ground" or "blasts"
    local who = (r.boss or r.rarity == "unique") and "boss" or r.rarity == "rare" and "rare" or r.rarity == "magic" and "magic" or (r.rarity == "normal" or r.rarity == "white") and "normal" or nil
    return o[kind] and (not who or o[who])
end

function Rules.counts(t, left, spare)
    local o, r = Rules.now, t.row
    local word = r.skill and Rules.picks[r.skill]
    if r.aiming or word == "never" then return false, 0, false, 0 end
    if t.kind == "arena" or r.confidence == "learned" then return o.arena or word == "always", 4, false, 0 end
    if word ~= "always" and not wanted(t, o) then return false, 0, false, 0 end
    if (r.kind == "projectile" and r.hits_in or t.from or 0) > o.react then return false, 0, false, 0 end
    if t.kind == "ground" then return true, 3, word == "always", 0 end
    local share, how = Damage.of(r)
    local name = share and Rules.class(share, left) or "dangerous"
    local mode = o[name]
    if word == "always" or mode == ALWAYS then return true, RANK[name], true, 0 end
    if mode == NEVER then return false, 0, false, 0 end
    if share and spare > 0 and share * TWICE <= spare then return false, 0, false, share * TWICE end
    return true, RANK[name], false, 0
end

function Rules.rolls(rank)
    local r = Rules.now.roll
    return r == 0 or r == 1 and rank >= 3 or r == 2 and rank >= 4
end

return Rules
