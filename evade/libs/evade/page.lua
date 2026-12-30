local Damage = require("evade.damage")
local Look = require("evade.look")
local Others = require("evade.others")
local Rules = require("evade.rules")
local Stats = require("evade.stats")
local Steer = require("evade.steer")

local Page = {}

local kit = core.ui.kit
local TABS = { "Dodging", "Fine tuning", "Single attacks" }
local STYLES = {
    { title = "Careful", text = "Dodges almost everything", icons = { "shield", "shield-check" } },
    { title = "Balanced", text = "Small hits only when tight", icons = { "scale", "target" } },
    { title = "Greedy", text = "Only what really hurts", icons = { "swords", "zap" } },
    { title = "Own settings", text = "Your rules from \"Fine tuning\"", icons = { "sliders-horizontal", "settings", "wand-sparkles" } },
}
local KINDS = { { "melee", "Plain swings" }, { "projectiles", "Projectiles" }, { "blasts", "Slams and blasts" }, { "ground", "Bad ground" }, { "arena", "Whole arena" } }
local MONSTERS = { { "normal", "Normal" }, { "magic", "Magic" }, { "rare", "Rare" }, { "boss", "Bosses" } }
local ROLLS = { "Whenever it helps", "Dangerous and deadly hits", "Only deadly hits", "Never" }
local FILL = { 1, 0.5, 0 }
local PICKS = { "By the rules", "Always", "Never" }
local ROWS = 11

local page = 1
local chosen = nil
local asking = false

local function element(e) return function(v) e:set(v) end end
local function rule(id) return function(v) Rules.change(id, v) end end

local function status(s, now)
    local theme, n = core.ui.theme(), Steer.dodges
    local so_far = n > 0 and "Dodged " .. (n == 1 and "once" or n .. " times") .. " since the start"
    if now.problem then return Look.status(theme.warning, "Waiting", now.problem) end
    if not s.steer:get() then return Look.status(theme.muted, "Off", "You dodge yourself") end
    if not now.playing or now.resting then return Look.status(theme.muted, "Ready", so_far or "Starts when you leave town") end
    if Steer.active then return Look.status(theme.accent, "Dodging", "Other plugins cannot move your character right now") end
    Look.status(theme.success, "On guard", so_far or "Takes over as soon as an attack would hit you")
end

local function only_one()
    local name = Others.names()[1]
    if not name or Others.fine then return end
    kit.callout(Others.dodges and "warning" or "info", "Open " .. name .. ", go to Fight > Safety and switch off \"Step out of danger\". Everything else in it can stay on.",
        { title = Others.dodges and name .. " is dodging, too" or "Only one plugin should dodge" })
end

local function range(id)
    local o = Rules.now
    if id == "light" then return "under " .. o.medium_from .. "% of your life" end
    if id == "medium" then return "from " .. o.medium_from .. "%" end
    if id == "dangerous" then return "from " .. o.dangerous_from .. "%" end
    return "from " .. o.deadly_from .. "%, or your last life"
end

local function dodging(s)
    kit.columns({ 1, 1 }, function(i)
        if i == 1 then
            kit.card("Dodging", function()
                Look.switch("steer", "Dodge for me", "Walks or rolls out of attacks", s.steer:get(), element(s.steer))
                Look.switch("flask", "Drink while it dodges", "Other plugins cannot in that moment", Rules.flask_on:get(), element(Rules.flask_on))
                kit.reveal("flask_at", Rules.flask_on:get(), function()
                    Look.number("flask_at", "Drink below", nil, Rules.flask_at:get(), element(Rules.flask_at), { min = 10, max = 90, step = 5, unit = "% life" })
                end)
            end)
        else
            kit.card("On your screen", function()
                Look.switch("way", "Show where it goes", "Green line: walk. Blue line: roll", s.way:get(), element(s.way))
                Look.switch("sign", "Show \"hands off\"", "When your own keys would be deadly", s.sign:get(), element(s.sign))
            end)
        end
    end)
    kit.card("How careful?", function()
        local tiles = {}
        for i, t in ipairs(STYLES) do tiles[i] = { title = t.title, text = t.text, icon = Look.icon(table.unpack(t.icons)) } end
        local to = Look.tiles(tiles, Rules.style() + 1)
        if to then Rules.set_style(to - 1) end
        kit.space(12)
        local o, steps, tight = Rules.now, {}, false
        for i = #Rules.CLASSES, 1, -1 do
            local id = Rules.CLASSES[i]
            steps[#steps + 1] = { title = Rules.NAMES[id], text = range(id), word = Rules.MODES[o[id] + 1], fill = FILL[o[id] + 1] }
            tight = tight or o[id] == 1
        end
        Look.scale(steps)
        if tight then kit.text("Tight: two such hits would leave you with less than " .. o.keep .. "% of your life.", { muted = true }) end
    end)
end

local function chips(list, min)
    local all = {}
    for i, x in ipairs(list) do all[i] = { id = x[1], title = x[2], on = Rules.now[x[1]] } end
    local id = Look.chips(all, min)
    if id then Rules.change(id, not Rules.now[id]) end
end

local function tuning()
    local o = Rules.now
    if Rules.style() ~= Rules.OWN then
        kit.callout("info", "Change anything here and it becomes your own settings.", { title = "These are the rules of \"" .. STYLES[Rules.style() + 1].title .. "\"" })
    end
    kit.columns({ 1, 1 }, function(i)
        if i == 1 then
            kit.card("Which hits", function()
                for _, id in ipairs(Rules.CLASSES) do Look.choice(id, Rules.NAMES[id], range(id), o[id], rule(id), Rules.MODES) end
                Look.number("keep", "Life to keep", "Less than this is tight", o.keep, rule("keep"), { min = 5, max = 95, step = 5, unit = "%" })
            end)
        else
            kit.card("How it dodges", function()
                Look.choice("roll", "Dodge roll", nil, o.roll, rule("roll"), ROLLS)
                Look.switch("swing", "Finish my attack first", "If there is time", o.swing, rule("swing"))
                Look.number("react", "Starts before a hit", "Lower: more attacks, more risk", o.react, rule("react"), { min = 0.3, max = 1.6, step = 0.1, decimals = 1, unit = "s" })
                Look.number("spare", "Time to spare", "Attacks on the whole arena", o.spare, rule("spare"), { min = 0.7, max = 3, step = 0.1, decimals = 1, unit = "s" })
            end)
        end
    end)
    kit.columns({ 1, 1 }, function(i)
        if i == 1 then
            kit.card("What counts", function()
                kit.section("Attacks")
                chips(KINDS, 145)
                kit.space(4)
                kit.section("From monsters")
                chips(MONSTERS, 100)
            end)
        else
            kit.card("Limits", function()
                Look.number("deadly_from", "Deadly from", nil, o.deadly_from, rule("deadly_from"), { min = 10, max = 100, unit = "% life" })
                Look.number("dangerous_from", "Dangerous from", nil, o.dangerous_from, rule("dangerous_from"), { min = 3, max = 90, unit = "% life" })
                Look.number("medium_from", "Medium from", nil, o.medium_from, rule("medium_from"), { min = 1, max = 50, unit = "% life" })
            end)
        end
    end)
end

local function attack(e)
    kit.card(Damage.title(e.skill), function()
        if e.who and e.who ~= "" then kit.kv("Used by", e.who) end
        if e.share then
            local class = Rules.class(e.share, 2)
            kit.kv("Takes", string.format("%s%.0f%% of your life", e.how == "measured" and "" or "about ", e.share * 100))
            kit.kv("Known from", e.how == "measured" and "hits you took" or "the game's data")
            kit.kv("By the rules", Rules.NAMES[class] .. ", " .. Rules.MODES[Rules.now[class] + 1]:lower())
        else
            kit.kv("Takes", "not known yet")
        end
        kit.space(6)
        kit.section("Dodge it")
        local word = Rules.picks[e.skill]
        local changed, i = kit.segmented("pick", PICKS, word == "always" and 2 or word == "never" and 3 or 1)
        if changed then Rules.pick(e.skill, i == 2 and "always" or i == 3 and "never" or nil) end
    end)
end

local function learned()
    kit.card("What it has learned", function()
        kit.text("How hard attacks hit your character. Start over with another character or very different gear.", { muted = true })
        if not asking then
            if kit.button("Start over", { icon = Look.icon("refresh-cw"), kind = "ghost" }) then asking = true end
            return
        end
        if kit.button("Really forget it", { icon = Look.icon("trash-2"), kind = "danger" }) then
            Stats.clear()
            Damage.seen, chosen, asking = {}, nil, false
        end
        kit.same_line()
        if kit.button("Keep it", { kind = "ghost" }) then asking = false end
    end)
end

local function attacks()
    local list, at = Damage.list(), nil
    local there = {}
    for _, e in ipairs(list) do there[e.skill] = true end
    for skill in pairs(Rules.picks) do if not there[skill] then list[#list + 1] = { skill = skill } end end
    if #list == 0 then
        kit.card("Attacks you met", function() kit.empty(Look.icon("target", "crosshair", "shield"), "Nothing yet", "Attacks you meet show up here. You can then dodge one always or never.") end)
        return
    end
    for i, e in ipairs(list) do if e.skill == chosen then at = i end end
    at = at or 1
    kit.columns({ 3, 2 }, function(i)
        if i == 2 then
            attack(list[at])
            learned()
            return
        end
        kit.card("Attacks you met, the hardest first", function()
            local theme = core.ui.theme()
            local color = { deadly = theme.error, dangerous = theme.warning, medium = theme.info, light = theme.muted }
            local clicked = kit.list("attacks", #list, function(k)
                local e = list[k]
                local word = Rules.picks[e.skill]
                return { title = Damage.title(e.skill), detail = (word and (word == "always" and "Always   " or "Never   ") or "") .. (e.share and string.format("%.0f%%", e.share * 100) or "?"), dot = e.share and color[Rules.class(e.share, 2)] or theme.muted }
            end, { rows = ROWS, selected = at })
            if clicked then chosen = list[clicked].skill end
        end)
    end)
end

function Page.draw(s, now)
    Rules.look()
    local changed, to = kit.tabs("page", TABS, page)
    if changed then page = to end
    if page == 1 then
        status(s, now)
        only_one()
        dodging(s)
    elseif page == 2 then
        tuning()
    else
        attacks()
    end
end

return Page
