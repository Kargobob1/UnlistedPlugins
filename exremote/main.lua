local Link = require("remote.link")
local Login = require("remote.login")
local Orders = require("remote.orders")
local Page = require("remote.page")
local Pilot = require("remote.pilot")
local Program = require("remote.program")
local Record = require("remote.record")
local Watch = require("remote.watch")

local LOOK_EVERY = 500
local START_AFTER = 6000
local KEEP = 40
local RESTART = 30000

local set = {
    auto = core.ui.checkbox{ id = "auto", label = "Log back in by itself", panel = "ExRemote", default = true, tooltip = "Only when the bot was running. Uses the login the game has saved." },
    key = core.ui.keybind{ id = "key", label = "Pinguu's start and stop key", panel = "ExRemote", default = 0x75 },
    stuck = core.ui.slider_int{ id = "stuck", label = "Stuck after standing still for minutes", panel = "ExRemote", default = 3, min = 1, max = 15 },
    area = core.ui.slider_int{ id = "area", label = "Warn after minutes in one area (0 = never)", panel = "ExRemote", default = 25, min = 0, max = 90 },
    deaths = core.ui.slider_int{ id = "deaths", label = "Warn after deaths within 15 minutes (0 = never)", panel = "ExRemote", default = 3, min = 0, max = 10 },
}

local session, began = core.util.fnv1a(os.time() .. "/" .. core.get_update_time()), os.time()
local name = core.storage.get("character")
local news, number, log = {}, 0, {}
local bot, was_running, wanted, back_at, reloaded = nil, false, false, nil, nil
local waiting
local me, player = {}, nil
local looked = -math.huge

local function raise(level, kind, text)
    number += 1
    news[#news + 1] = { n = number, at = os.time(), level = level, kind = kind, text = text }
    if #news > KEEP then table.remove(news, 1) end
    table.insert(log, 1, { at = os.time(), level = level, text = text })
    if #log > KEEP then table.remove(log) end
    core.log("ExRemote: " .. text)
end

local link, watch, login, record = Link.new(session), Watch.new(raise), Login.new(raise), Record.new()
local orders = Orders.new({
    bot = function() return bot end,
    key = function() return set.key:get() end,
    stage = core.get_stage,
    front = function() return link.info and link.info.front end,
    want = function(on) wanted, back_at, reloaded = on, nil, nil if not on then login:cancel() end end,
    login = function() login:force() end,
    auto = function(on) set.auto:set(on) end,
})

local function read_player(stage)
    local p = (stage == core.stage.IN_GAME or stage == core.stage.ESCAPE_MENU) and core.object_manager.get_local_player() or nil
    if not p or not p:is_valid() then me, player = { name = me.name, level = me.level }, nil return end
    local at, area = p:get_position(), core.object_manager.get_current_area()
    me = { name = p:get_name() or me.name, level = p:get_level() or me.level, life = p:get_health_percent(), area = area and area:get_name() or nil, x = at and at.x, y = at and at.y }
    if area then me.area_id, me.camp, me.instance = area:get_id(), area:is_town() == true or area:is_hideout() == true, area:get_instance_id() end
    player = p
    if me.name and me.name ~= name then
        name = me.name
        core.storage.set("character", name)
    end
end

local function follow_bot(stage, now)
    bot = Pilot.read()
    if not bot then return end
    if bot.running then
        reloaded = nil
        if stage == core.stage.IN_GAME then wanted, back_at = true, nil end
    elseif was_running or reloaded then
        local why, by_hand = Pilot.stopped(bot)
        if not why and now - (reloaded or now) < RESTART then
            reloaded = reloaded or now
        else
            reloaded = nil
            if by_hand then
                wanted = false
            elseif stage == core.stage.IN_GAME or stage == core.stage.ESCAPE_MENU then
                wanted = false
                raise("warning", "stopped", why and "The bot stopped: " .. why or "The bot did not start again after Pinguu-Pilot was loaded anew")
            end
        end
    end
    was_running = bot.running
end

local function report()
    local stage, S = core.get_stage(), core.stage
    local where = stage == S.LOGIN and "login" or stage == S.CHARACTER_SELECT and "characters" or stage == S.LOADING and "loading"
        or (stage == S.IN_GAME or stage == S.ESCAPE_MENU) and "game" or "unknown"
    local events = core.http.json_array({})
    for i, e in ipairs(bot and bot.events or {}) do events[i] = e.at .. " " .. e.text end
    return {
        v = 1, session = session, where = where, name = me.name, level = me.level, life = me.life, area = me.area,
        bot = bot and { running = bot.running, status = bot.status, task = bot.task, events = events } or nil,
        wanted = wanted, auto = set.auto:get(), login = login.text, problem = next(watch.open) ~= nil or login.failed ~= nil,
        focus = login.need_focus and (login.forced and "now" or "auto") or orders.need_focus and "now" or nil,
        began = began, rec = core.http.json_array(record:batch()),
        news = core.http.json_array(table.clone(news)), done = core.http.json_array(table.clone(orders.done)),
    }
end

function on_tick(stage)
    local now = core.get_update_time()
    if now - looked >= LOOK_EVERY then
        looked = now
        read_player(stage)
        follow_bot(stage, now)
        watch:look({ now = now, stage = stage, x = me.x, y = me.y, area = me.area, bot = bot, wanted = wanted, stuck_ms = set.stuck:get() * 60000, area_ms = set.area:get() * 60000 })
        record:look({ now = now, stage = stage, me = me, player = player, bot = bot, wanted = wanted, trouble = watch:trouble(now) })
        if login:step({ now = now, stage = stage, auto = set.auto:get(), wanted = wanted, name = name, bot = bot, front = link.info and link.info.front }) then
            raise("good", "login", "Logged back in")
            back_at = wanted and now or nil
        end
        local text = login.need_focus and login.text or nil
        if text and text ~= waiting then core.log("ExRemote: " .. text) end
        waiting = text
        if back_at and stage == core.stage.IN_GAME and now - back_at > START_AFTER then
            back_at = nil
            if bot and not bot.running then orders:add({ { id = "restart", what = "run" } }) end
        end
    end
    orders:step(now)
    link:step(now, report, function(answer)
        while news[1] and news[1].n <= (tonumber(answer.news) or 0) do table.remove(news, 1) end
        record:sent(tonumber(answer.rec) or 0)
        local got = {}
        for _, id in ipairs(answer.done or {}) do got[id] = true end
        for i = #orders.done, 1, -1 do if got[orders.done[i].id] then table.remove(orders.done, i) end end
        orders:add(answer.orders or {})
    end)
end

function on_area_change()
    watch:area(core.get_update_time())
    record:entered()
end
function on_death()
    watch:died(core.get_update_time(), set.deaths:get(), me.area)
    record:died(core.get_update_time())
end
function on_inventory_changed(place) record:bag_changed(place, core.get_update_time()) end
function on_item_picked_up(info) record:found(info, core.get_update_time()) end
function on_level_up(level) raise("info", "level", "Level " .. level) end
function on_unload() orders:release() end

local file, file_error
local function write_program()
    file, file_error = core.storage.export_file("ExRemote.cmd", (Program:gsub("\n", "\r\n")))
    if not file then core.log_warning("ExRemote: could not write the program: " .. tostring(file_error)) end
end

function on_workspace()
    Page.draw({ link = link, old = link.up and link.info.version ~= Link.VERSION, bot = bot, login = login.text, wanted = wanted and set.auto:get(), log = log,
        file = file, file_error = file_error, write = write_program })
end
