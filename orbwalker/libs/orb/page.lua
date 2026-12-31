local Files = require("orb.files")
local Lease = require("orb.lease")
local Look = require("orb.look")
local Pinguu = require("orb.pinguu")
local Rotation = require("orb.rotation")
local Setup = require("orb.setup")
local Skills = require("orb.skills")

local Page = {}

local kit = core.ui.kit
local TABS = { "Fight", "Walking", "With Pinguu-Pilot", "Own rotations" }
local FIRST = { "Strongest", "Nearest to me", "Nearest to the cursor" }
local WHO = {
    { title = Setup.MODES[1], text = "ExOrb fights, ExEvade dodges", icons = { "sparkles", "zap" } },
    { title = Setup.MODES[2], text = "ExOrb fights, Pinguu-Pilot dodges", icons = { "swords" } },
    { title = Setup.MODES[3], text = "Pinguu-Pilot fights, ExEvade dodges", icons = { "shield" } },
}
local USUAL_MS, HIT = 700, 0.6
local ROWS, FILES = 12, 8
local COPIED_MS = 1500
local REPORT = {}

local page = 1
local picked = nil
local open = nil
local copied, copied_at = nil, -math.huge

local function element(e) return function(v) e:set(v) end end

local function copy(text, now)
    core.imgui.set_clipboard_text(text)
    copied, copied_at = text, now
end

local function status(ctx, now)
    local theme = core.ui.theme()
    if Lease.holder and Lease.holder ~= "evade" then return Look.status(theme.warning, "Waiting", "The plugin " .. Lease.holder .. " drives the character, so no skill can be used") end
    if ctx.fighting then return Look.status(theme.success, "Fighting", ctx.status) end
    if ctx.auto then return Look.status(theme.success, "Fights by itself", ctx.status) end
    if ctx.follow then return Look.status(theme.accent, "Ready", Pinguu.is_on() and ctx.status or "Pinguu-Pilot is not running") end
    local key = ctx.s.fight_key:get()
    if key == 0 then return Look.status(theme.warning, "No key", "Set a key under \"Keys\", or let it fight by itself") end
    Look.status(theme.muted, "Ready", "Hold " .. Look.key_name(key) .. ": it walks to the cursor and fights on the way")
end

local function rotation(ctx)
    kit.card("Rotation", function()
        local files, names, index = Files.list(), {}, 0
        for i, e in ipairs(files) do
            names[i] = e.def and e.def.name or e.file
            if e.file == ctx.file then index = i end
        end
        if #files == 0 then
            kit.empty(Look.icon("book-open", "list"), "No rotation yet", Files.problem and "The folder could not be opened." or "Put a .lua file into the folder, see \"Own rotations\".")
            return
        end
        local e = Files.get(ctx.file)
        local def = e and e.def
        kit.field("Plays", function()
            local changed, to = kit.dropdown("rotation", names, index, { placeholder = "Pick a rotation" })
            if changed and files[to] then ctx.choose(files[to].file) end
        end, { detail = def and def.author and "By " .. def.author or nil })
        Look.choice("target", "Enemy to hit first", nil, ctx.s.target:get(), element(ctx.s.target), FIRST)
        if def and def.skills == "bar" then
            Look.number("far", "Range", "How far your skills reach", ctx.s.far:get(), element(ctx.s.far), { min = 10, max = 120, step = 5, unit = "cells" })
        elseif def then
            kit.text("This rotation sets the range of each skill itself.", { muted = true })
        end
        if def and def.about then kit.text(def.about, { muted = true }) end
        local missing = def and Rotation.missing() or {}
        if #missing > 0 then kit.callout("warning", table.concat(missing, ", "), { title = "Your character does not have" }) end
        if Rotation.error then kit.callout("error", Rotation.error, { title = "Mistake while playing" }) end
    end)
end

local function without_key(ctx)
    kit.card("Without a key", function()
        Look.switch("follow", "Together with Pinguu's bot", "With its Map Bot or Story bot", ctx.follow, ctx.set_follow)
        Look.switch("auto", "Always", "You walk and loot, it fights", ctx.auto, ctx.set_auto)
    end)
end

local function fight(ctx, now)
    local s = ctx.s
    status(ctx, now)
    kit.columns({ 1, 1 }, function(i)
        if i == 1 then
            rotation(ctx)
            without_key(ctx)
        else
            kit.card("Keys", function()
                Look.key("fight_key", "Walk and fight", "Hold it", s.fight_key:get(), element(s.fight_key))
                Look.key("stand_key", "Only fight", "Hold it, you walk yourself", s.stand_key:get(), element(s.stand_key))
                Look.key("lock_key", "Lock an enemy", "The one at the cursor comes first", s.lock_key:get(), element(s.lock_key))
                Look.key("auto_key", "\"Always\" on and off", "One press, nothing to hold", s.auto_key:get(), element(s.auto_key))
            end)
            kit.card("On your screen", function()
                Look.switch("hud", "Small panel", "Move it on Unlisted's Layout page", s.hud:get(), element(s.hud))
                if s.hud:get() then
                    Look.choice("hud_rows", "Shows", nil, s.hud_rows:get(), element(s.hud_rows), { "Everything", "Only the essentials" })
                    Look.number("hud_width", "Width", nil, s.hud_width:get(), element(s.hud_width), { min = 140, max = 400, step = 20, unit = "px" })
                end
            end)
            kit.card("Something not right?", function()
                if not ctx.report then
                    kit.text("Fight a little, then you can copy a report here.", { muted = true })
                    return
                end
                kit.text("Copies the last seconds of your fight, without your name. Paste it wherever you ask for help.", { muted = true })
                local fresh = copied == REPORT and now - copied_at < COPIED_MS
                if kit.button(fresh and "Copied" or "Copy fight report", { icon = Look.icon("copy") }) then
                    copy(ctx.report(), now)
                    copied = REPORT
                end
            end)
        end
    end)
end

local function walking(ctx)
    local s = ctx.s
    local key = s.fight_key:get()
    kit.card("While you hold " .. (key == 0 and "the key" or Look.key_name(key)), function()
        local theme = core.ui.theme()
        local length = (ctx.length and ctx.length >= 100 and ctx.length <= 5000 and ctx.length or USUAL_MS) / 1000
        local hit, wait = length * HIT, s.windup:get() / 1000
        local walk = s.step:get() == 0 and 0 or math.max(length - hit - wait, length * s.step:get() / 100)
        local rest = s.step:get() == 0 and math.max(0, length - hit - wait) or 0
        local parts = { { title = "Skill", seconds = hit, color = theme.accent }, { title = "Wait", seconds = wait, color = theme.muted } }
        if walk > 0 then parts[3] = { title = "Walk to the cursor", seconds = walk, color = theme.success } else parts[3] = { title = "Walk if the game lets it", seconds = rest, color = theme.muted } end
        Look.timeline(parts)
        kit.text(string.format("About %d skills in 10 seconds, with %s of %.1f s.", 10 / math.max(0.1, hit + wait + walk + rest) + 0.5, ctx.length and "your last skill" or "a skill", length), { muted = true })
    end)
    kit.columns({ 1, 1 }, function(i)
        if i == 1 then
            kit.card("Between two skills", function()
                Look.number("step", "Walk", "More walking, fewer hits", s.step:get(), element(s.step), { min = 0, max = 150, step = 5, unit = "% of the skill" })
                Look.number("windup", "Wait after the hit", "Raise it when hits get lost", s.windup:get(), element(s.windup), { min = 0, max = 300, step = 10, unit = "ms" })
                Look.switch("early", "Send the next skill early", "Makes up for your ping", s.early:get(), element(s.early))
            end)
        else
            kit.card("Where it walks", function()
                Look.number("zone", "Stand still near the cursor", "Cursor on you: most hits", s.zone:get(), element(s.zone), { min = 0, max = 30, unit = "cells" })
                Look.switch("stick", "Follow the enemy I point at", "For melee. Point past it to leave", s.stick:get(), element(s.stick))
            end)
        end
    end)
end

local function steps(ctx)
    local list = {}
    local function add(id, title, where, text) list[#list + 1] = { id = id, title = title, where = where, text = text } end
    if Setup.fights() then
        add("profile", "Copy your profile", "Settings > Profiles", "Type the name **ExOrb** and press **Copy the one in use**. From now on you only change the copy. A click on your old profile brings everything back.")
        add("rotation", "Add a rotation with one attack", "Fight > Skills", "Press **New rotation** and add **one** attack of yours.")
        add("never", "Make sure that attack is never used", "Fight > Skills", "Open it in the list, press **Add condition**, choose **My life >= %** and enter **500**. That never happens. Do not leave it out: without any skill the Story bot uses your skill bar.")
        add("delete", "Delete all other rotations", "Fight > Skills", "Also those called Leveling. Your old profile still has them.")
        if Pinguu.combos() then add("combos", "Switch \"Use combos\" off", "Fight > Skills > Combos", "Combos run before every rotation.") end
        add("from", "Set \"Fight from\" to " .. ctx.s.fight_from:get(), "Fight > Targets", "The same number as here on the left.")
    end
    if Setup.dodges() then add("dodge", "Switch \"Step out of danger\" off", "Fight > Safety", "Everything else there can stay on.") end
    return list
end

local function is_done(id)
    if id == "dodge" then return Setup.dodge_seen() == "ok" or Setup.dodge_seen() ~= "bad" and Setup.done(id) end
    if Setup.casts_seen() == "ok" and id ~= "from" and id ~= "combos" then return true end
    return Setup.done(id)
end

local function choose_who(ctx)
    kit.card("Who plays with the bot?", function()
        local tiles, now = {}, picked or Setup.mode() or 1
        for i, t in ipairs(WHO) do tiles[i] = { title = t.title, text = t.text, icon = Look.icon(table.unpack(t.icons)) } end
        picked = Look.tiles(tiles, now, 320) or picked
        if kit.button("Set up for me", { kind = "primary", icon = Look.icon("wand-sparkles", "check") }) then
            ctx.set_up(picked or now)
            picked, open = nil, nil
        end
    end)
end

local function together(ctx, now)
    local s = ctx.s
    kit.card("Together with the bot", function()
        Look.number("fight_from", "Fight from", "Same number as in Pinguu", s.fight_from:get(), element(s.fight_from), { min = 0, max = 80, unit = "cells" })
        Look.switch("dodge", "Let Pinguu dodge first", "Not needed with ExEvade", s.dodge:get(), element(s.dodge))
    end)
end

local function warnings(ctx, now)
    if not Pinguu.is_on() then kit.callout("info", "ExOrb works without it as long as you walk yourself.", { title = "Pinguu-Pilot is not running" }) end
    if Lease.holder and Lease.holder ~= "evade" then kit.callout("warning", "The plugin " .. Lease.holder .. " drives the character, so no skill can be used.") end
    if not Setup.mode() then return end
    local fights, dodges, evade = Setup.fights(), Setup.dodges(), Setup.evade(now)
    if fights and not ctx.auto and not ctx.follow then kit.callout("warning", "Press \"Set up for me\" once more.", { title = "ExOrb was switched off again" }) end
    if fights and not Rotation.entry() then kit.callout("warning", "Pick one on the tab \"Fight\".", { title = "No rotation" }) end
    if dodges and not evade then
        kit.callout("warning", "It is not installed, so nothing dodges once Pinguu's own dodging is off.", { title = "ExEvade is missing" })
    elseif dodges and evade == "off" then
        kit.callout("warning", "Switch the plugin on in Unlisted.", { title = "ExEvade is switched off" })
    elseif evade == "on" and dodges ~= Setup.evade_steers() then
        kit.callout("warning", "Open it and switch \"Dodge for me\" " .. (dodges and "on." or "off."), { title = "ExEvade is set differently" })
    end
    if fights and Setup.casts_seen() == "bad" then kit.callout("warning", "Pinguu still uses " .. (Pinguu.own_cast(now) or "skills") .. " by itself. Check the steps under Fight > Skills.", { title = "Two rotations at once" }) end
    if dodges and Setup.dodge_seen() == "bad" then kit.callout("warning", "Pinguu still dodges by itself. Check the step under Fight > Safety.", { title = "Two plugins dodge" }) end
end

local function result()
    local casts, dodge = Setup.fights() and Setup.casts_seen(), Setup.dodges() and Setup.dodge_seen()
    if casts == "ok" then kit.callout("success", "Every skill comes from ExOrb.", { title = "Seen in the fights" }) end
    if dodge == "ok" then kit.callout("success", "Pinguu leaves the dodging to ExEvade.", { title = "Seen in the fights" }) end
    if Setup.fights() and not casts or Setup.dodges() and not dodge then kit.text("Then start the bot. After the first fights this page tells you whether it worked.", { muted = true }) end
end

local function left_to_do(ctx)
    if not Setup.mode() then
        kit.card("Then in Pinguu-Pilot", function()
            kit.empty(Look.icon("list", "check"), "Choose and press the button", "It sets ExOrb and ExEvade. What is left to do in Pinguu-Pilot is then listed here.")
        end)
        return
    end
    local list, count, next_one = steps(ctx), 0, nil
    for _, x in ipairs(list) do
        if is_done(x.id) then count += 1 elseif not next_one then next_one = x.id end
    end
    local shown = open or next_one
    kit.card("In Pinguu-Pilot, once: " .. count .. " of " .. #list .. " done", function()
        kit.meter(count / #list)
        kit.space(2)
        for _, x in ipairs(list) do
            local done = is_done(x.id)
            local tick, line = Look.step(x.title, x.where, done, shown == x.id)
            if tick then
                Setup.tick(x.id)
                open = nil
            end
            if line then open = shown == x.id and "" or x.id end
            kit.reveal("step_" .. x.id, shown == x.id, function() kit.markdown(x.text) end)
        end
        local major = tonumber(tostring(Pinguu.version):match("^(%d+)"))
        if major and major < 6 then kit.callout("info", "You have " .. Pinguu.version .. ", where some menus are called differently.", { title = "These are the menus of Pinguu-Pilot 6" }) end
        result()
    end)
end

local function with_pinguu(ctx, now)
    warnings(ctx, now)
    kit.columns({ 2, 3 }, function(i)
        if i == 1 then
            choose_who(ctx)
            together(ctx, now)
        else
            left_to_do(ctx)
        end
    end)
end

local function folder(ctx, now)
    kit.card("Files in your folder", function()
        if Files.problem then kit.callout("error", Files.problem) end
        local theme, list = core.ui.theme(), Files.list()
        local at = nil
        for i, e in ipairs(list) do if e.file == ctx.file then at = i end end
        local clicked = kit.list("files", #list, function(i)
            local e = list[i]
            return { title = e.file, detail = e.error and "has a mistake" or e.def and e.def.name or nil, dot = e.error and theme.error or theme.success }
        end, { rows = FILES, selected = at })
        if clicked and list[clicked].def then ctx.choose(list[clicked].file) end
        for _, e in ipairs(list) do if e.error then kit.callout("error", e.error, { title = e.file }) end end
        if #list == 0 then kit.empty(Look.icon("book-open", "list"), "The folder is empty", "Every .lua file you put there shows up within two seconds.") end
    end)
    kit.card("The folder", function()
        if Files.dir then kit.text(Files.dir, { mono = true, muted = true }) end
        if Files.dir and kit.button(copied == Files.dir and now - copied_at < COPIED_MS and "Copied" or "Copy path", { icon = Look.icon("copy") }) then copy(Files.dir, now) end
        kit.same_line()
        if kit.button("Bring back the supplied ones", { kind = "ghost", icon = Look.icon("refresh-cw") }) then Files.restore() end
        kit.text("How to write a rotation: see the README. A file is read again whenever you save it.", { muted = true })
    end)
end

local function skills(now)
    kit.card("Ids of your skills: a click copies", function()
        local list = Skills.all()
        if #list == 0 then
            kit.empty(Look.icon("swords", "list"), "No skills read yet", "Enter the game with your character.")
            return
        end
        local clicked = kit.list("skills", #list, function(i)
            local id = list[i].id
            return { title = list[i].name, detail = id == copied and now - copied_at < COPIED_MS and "Copied" or id }
        end, { rows = ROWS })
        if clicked and list[clicked] then copy(list[clicked].id, now) end
    end)
end

function Page.draw(ctx)
    local now = core.get_update_time()
    Files.poll(now)
    local changed, to = kit.tabs("page", TABS, page)
    if changed then page = to end
    if page == 1 then
        fight(ctx, now)
    elseif page == 2 then
        walking(ctx)
    elseif page == 3 then
        with_pinguu(ctx, now)
    else
        kit.columns({ 1, 1 }, function(i) if i == 1 then folder(ctx, now) else skills(now) end end)
    end
end

return Page
