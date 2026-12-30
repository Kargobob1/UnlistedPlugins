local Analyse = require("recap.analyse")
local Card = require("recap.card")
local Example = require("recap.sample")
local Mods = require("recap.mods")
local Page = require("recap.page")
local Place = require("recap.place")
local Recorder = require("recap.recorder")
local Store = require("recap.store")

local ui = core.ui
local PANEL = "When you die"
local s = {
    card = ui.checkbox{ id = "card", label = "Show the card over the game", panel = PANEL, default = true },
    compact = ui.checkbox{ id = "compact", label = "Small card: killer and two tips", panel = PANEL, default = false },
    side = ui.dropdown{ id = "side", label = "Side of the screen", panel = PANEL, options = { "Right", "Left" }, default = 0,
        tooltip = "It moves to the other side by itself when the Resurrect window is in the way" },
    stay = ui.slider_int{ id = "stay", label = "Keep it after you are back (seconds)", panel = PANEL, default = 10, min = 0, max = 60 },
    again = ui.keybind{ id = "again", label = "Show the last death again", panel = PANEL, default = 0 },
}

local MODS_TRY_MS, MODS_GIVE_UP_MS = 1000, 15000
local SCREENS = { "inventory", "stash", "world_map", "atlas", "endgame_atlas", "passive_tree", "npc_dialog", "social", "character" }

local safe = nil
local mods, mods_from, mods_at = nil, nil, -math.huge
local dead, was_down, covered = false, false, false
local instances = {}

Store.load()

local function stay_ms() return s.stay:get() * 1000 end

local function area() return core.object_manager.get_current_area() end

local function is_safe()
    if safe == nil then
        local a = area()
        if not a then return true end
        safe = a:is_town() == true or a:is_hideout() == true
    end
    return safe
end

local function read_mods(now)
    if mods or not mods_from or now - mods_at < MODS_TRY_MS then return end
    mods_at = now
    local rows = core.league.get_area_mods()
    if (not rows or #rows == 0) and now - mods_from < MODS_GIVE_UP_MS then return end
    mods = Mods.pick(rows)
    if #mods == 0 then return end
    local a = area()
    local id = a and a:get_instance_id()
    if id and instances[id] then return end
    if id then instances[id] = true end
    Store.entered(mods)
end

local function report(me, now)
    Recorder.look(me, now, true)
    local rec = Analyse.run(Recorder.samples, { res = Recorder.res, mods = mods })
    Recorder.samples = {}
    if not rec then
        core.log("Death Recap: died, but there was too little to look at")
        return
    end
    local a = area()
    rec.at = core.get_utc_time().epoch
    rec.area, rec.area_level, rec.level = a and a:get_name() or nil, a and a:get_level() or nil, me:get_level()
    rec.mods = {}
    for i, m in ipairs(mods or {}) do rec.mods[i] = m.text end
    Store.add(rec, mods)
    Page.newest()
    if s.card:get() then Card.show(rec, now, stay_ms(), true) end
    local k = rec.killer
    core.log(string.format("Death Recap: %s, %s, biggest hit %d of %d, %d looks", k and (k.sure and "likely " or "possibly ") .. k.name or "cause unclear", rec.kind, rec.big and rec.big.loss or 0, rec.pool, #rec.line))
end

function on_death()
    if dead then return end
    local me = core.object_manager.get_local_player()
    if not me or not me:is_valid() or is_safe() then return end
    dead = true
    report(me, core.get_update_time())
end

function on_area_change()
    safe, mods, mods_from, mods_at = nil, nil, core.get_update_time(), -math.huge
    Recorder.reset()
end

function on_tick(stage)
    if stage ~= core.stage.IN_GAME then return end
    local now = core.get_update_time()
    local me = core.object_manager.get_local_player()
    if not me or not me:is_valid() then return end

    local vk = s.again:get()
    local down = vk ~= 0 and core.input.is_key_down(vk)
    if down and not was_down and Store.deaths[1] then Card.show(Store.deaths[1], now, math.max(stay_ms(), 5000), false) end
    was_down = down

    local alive = me:is_alive()
    if dead then
        if alive == true then
            dead = false
            Recorder.reset()
            Card.revived(now)
        elseif Card.rec then
            local w, h = core.render.screen_size()
            Place.search(w, h)
        end
    end
    covered = false
    if Card.rec and not dead then
        for _, name in ipairs(SCREENS) do
            if core.game_ui.is_open(name) == true then
                covered = true
                break
            end
        end
    end
    if dead or alive == false or is_safe() then return end
    if not mods_from then mods_from = now end
    read_mods(now)
    Recorder.look(me, now)
end

function on_render()
    if not Card.rec or covered or core.get_stage() ~= core.stage.IN_GAME then return end
    Card.draw(core.get_update_time(), s.side:get() == 1 and "left" or "right", s.compact:get())
end

function on_workspace()
    Page.draw(function() Card.show(Example, core.get_update_time(), 12000, false) end)
end
