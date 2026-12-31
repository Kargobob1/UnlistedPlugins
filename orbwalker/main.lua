local Cast = require("orb.cast")
local Files = require("orb.files")
local Hands = require("orb.hands")
local Lease = require("orb.lease")
local Pinguu = require("orb.pinguu")
local Report = require("orb.report")
local Rotation = require("orb.rotation")
local Setup = require("orb.setup")
local Skills = require("orb.skills")
local Targets = require("orb.targets")
local Trace = require("orb.trace")
local Walk = require("orb.walk")
local Ways = require("orb.ways")

local ui = core.ui
local P_KEYS, P_WALK, P_FIGHT = "Keys", "Orbwalk", "Fight"

local s = {
    fight_key = ui.keybind{ id = "fight_key", label = "Orbwalk (hold)", panel = P_KEYS, default = 0x06,
        tooltip = "While held the character walks to the cursor and uses your rotation on every enemy in reach on the way" },
    stand_key = ui.keybind{ id = "stand_key", label = "Only fight (hold): never walks", panel = P_KEYS, default = 0,
        tooltip = "While held your rotation plays and you walk yourself" },
    auto_key = ui.keybind{ id = "auto_key", label = "Switch 'Fight by itself' on and off", panel = P_KEYS, default = 0,
        tooltip = "Not needed with \"Fight while Pinguu's bot runs\" on the plugin's page" },
    lock_key = ui.keybind{ id = "lock_key", label = "Lock the enemy at the cursor (press)", panel = P_KEYS, default = 0,
        tooltip = "This enemy comes first whenever it is in reach. Press it again on the same enemy, or where none is, to let go" },
    stick = ui.checkbox{ id = "stick", label = "Stay on the enemy the cursor points at (melee)", panel = P_WALK, default = false,
        tooltip = "Walks up to that enemy and after it, instead of to the cursor. Point past it or away from it to leave" },
    early = ui.checkbox{ id = "early", label = "Send the next skill a little early (ping)", panel = P_WALK, default = true,
        tooltip = "It leaves so much earlier as the server takes to answer. Goes off by itself when the server does not take it" },
    step = ui.slider_int{ id = "step", label = "Walk between two skills (% of the skill's length)", panel = P_WALK, default = 30, min = 0, max = 150,
        tooltip = "More = more walking and fewer hits. 0 = no extra walking. With the cursor on your character it never walks" },
    windup = ui.slider_int{ id = "windup", label = "Wait after the hit before walking (ms)", panel = P_WALK, default = 80, min = 0, max = 300,
        tooltip = "Raise it when hits get lost because the character walks off too early" },
    zone = ui.slider_int{ id = "zone", label = "Stand still with the cursor this close (cells)", panel = P_WALK, default = 5, min = 0, max = 30 },
    target = ui.dropdown{ id = "target", label = "Which enemy first", panel = P_FIGHT,
        options = { "Strongest (unique, rare, magic)", "Nearest to me", "Nearest to the cursor" }, default = 0 },
    fight_from = ui.slider_int{ id = "fight_from", label = "'Fight from' in Pinguu's Map Bot (cells)", panel = P_FIGHT, default = 10, min = 0, max = 80,
        tooltip = "Set the same number here and there. Closer than this the character stands and fights, farther away Pinguu may walk closer between two skills. 0 = Pinguu keeps the distance" },
    dodge = ui.checkbox{ id = "dodge", label = "Let Pinguu dodge first", panel = P_FIGHT, default = true,
        tooltip = "While the character stands in a dangerous spot no new skill is started, so Pinguu can roll out of it" },
    far = ui.slider_int{ id = "far", label = "Range of the skills on your bar (cells)", panel = P_FIGHT, default = 45, min = 10, max = 120,
        tooltip = "For rotations that use the whole skill bar. Melee skills keep their own range. Lower it if the character walks to enemies by itself" },
    hud = ui.checkbox{ id = "hud", label = "Show the small panel", panel = P_FIGHT, default = true },
    hud_rows = ui.dropdown{ id = "hud_rows", label = "What the small panel shows", panel = P_FIGHT, options = { "Everything", "Only the essentials" }, default = 0 },
    hud_width = ui.slider_int{ id = "hud_width", label = "Width of the small panel", panel = P_FIGHT, default = 240, min = 140, max = 400 },
}

for _, e in pairs(s) do e:set_visible(false) end

local AFTER_SKILL_MS = 100
local LOOK_MS = 100
local STRIKE_MS = 2000
local STICK_GAP = 3
local SET_OFF_MS = 250

local auto = core.storage.get("auto") == true
local follow = core.storage.get("follow") == true
local auto_was_down, lock_was_down = false, false
local state = { status = "Ready", target = nil, last = nil, error = nil, who = nil }
local safe_area = nil
local character = nil
local step_from = nil
local current, looked_at = nil, -math.huge
local in_flight = nil

local function set_auto(on)
    auto = on
    core.storage.set("auto", on)
    core.log("ExOrb: fight by itself " .. (on and "on" or "off"))
end

local function set_follow(on)
    follow = on
    core.storage.set("follow", on)
end

local function set_up(mode)
    Setup.press(mode, core.get_update_time())
    set_auto(false)
    set_follow(Setup.fights())
    s.dodge:set(not Setup.dodges())
    if Setup.fights() then s.auto_key:set(0) end
end

local function choices()
    local saved = core.storage.get("choices")
    return type(saved) == "table" and saved or {}
end

local function chosen_file()
    local saved = choices()
    local name = character and saved[character] or saved["*"]
    if Files.get(name) then return name end
    if Files.get("skill_bar.lua") then return "skill_bar.lua" end
    local first = Files.list()[1]
    return first and first.file
end

local function choose(file)
    local saved = choices()
    saved["*"] = file
    if character then saved[character] = file end
    core.storage.set("choices", saved)
    Cast.reset()
    Lease.open()
end

Cast.events.pace = Report.pace
Cast.events.started = function(id, wait, early, invoked)
    local now = core.get_update_time()
    local enemy = in_flight
    if invoked then
        enemy = invoked.enemy
    else
        Report.skill(wait, early)
        step_from = nil
    end
    if Cast.unattended then Setup.cast(true) end
    state.last = Skills.name(id)
    Rotation.used(id, enemy, now)
    if enemy then Targets.used(enemy, now) end
end
Cast.events.ignored = function(id, ignored)
    Report.ignored(Cast.note)
    if ignored then core.log("ExOrb: " .. tostring(Cast.note)) end
end

Rotation.far = function() return s.far:get() end

Ways.taken = function(vk) return vk == s.fight_key:get() or vk == s.stand_key:get() or vk == s.auto_key:get() or vk == s.lock_key:get() end

local function key_down(element, focused)
    local vk = element:get()
    return focused and vk ~= 0 and core.input.is_key_down(vk)
end

local function in_safe_area()
    if safe_area == nil then
        local area = core.object_manager.get_current_area()
        if not area then return true end
        safe_area = area:is_town() == true or area:is_hideout() == true
    end
    return safe_area
end

local function stop(status, keep_walking)
    if state.who then
        Cast.reset()
        Hands.reset()
        state.who = nil
    end
    if not keep_walking then Walk.stop() end
    Lease.open()
    current, looked_at, state.target, state.status = nil, -math.huge, nil, status
end

local function in_danger(me)
    local p = me:get_position()
    local d = p and core.nav.get_danger(p)
    return d ~= nil and d.in_danger == true and d.high == true
end

local function step_left(now)
    local last = Cast.last
    if not last or last.me then return 0 end
    local left = math.max(0, last.ready_at - now)
    local share = s.step:get() / 100
    if share <= 0 then return left end
    if not step_from and Cast.moving then step_from = now end
    if not step_from then return now - Cast.ended_at < SET_OFF_MS and math.huge or left end
    return math.max(left, last.full * share - (now - step_from))
end

local function strike(me, vitals, enemy, by_itself, now, in_ms)
    local list = Rotation.order(me, vitals, enemy, by_itself, now)
    if not list then return false, Rotation.error and "Mistake in the rotation" or "No rotation" end
    local why, went = nil, false
    for _, item in ipairs(list) do
        local ok, reason = Skills.ready(item.id, item.set, vitals and vitals.mana and vitals.mana.current)
        if ok and Cast.blocked(item.id, now) then ok, reason = false, "just ignored by the server" end
        if ok and (item.on == "enemy" or item.on == "ground") and enemy.gap > item.range then ok, reason = false, "out of range" end
        if ok then
            in_flight = enemy
            local sent, beside = Cast.use(item, enemy, me, now, in_ms)
            if sent and not beside then
                Walk.pause()
                return true
            end
            if sent then
                went = true
                continue
            end
            reason = Cast.note
            if in_ms then return went, reason end
        end
        why = why or Skills.name(item.id) .. ": " .. tostring(reason)
    end
    return went, why or "The rotation waits"
end

local function look(me, now)
    looked_at = now
    current = Targets.pick(me, Rotation.longest(), s.target:get(), now)
    state.target = current and { name = current.entity:get_name() or "Enemy", life = current.health_percent, rarity = current.rarity } or nil
end

local function fight(me, by_itself, steps, click, now)
    local vitals = me:get_vitals()
    if now - looked_at >= LOOK_MS then look(me, now) end
    local aim = current and current.entity:get_world_position() or nil
    local doing = Cast.update(me, aim and { x = aim.x, y = aim.y, z = aim.z }, now)
    if by_itself and Cast.foreign and not tostring(Cast.foreign):find("melee", 1, true) and (Skills.is(Cast.foreign, "Attack") or Skills.is(Cast.foreign, "Spell")) and not Skills.is(Cast.foreign, "Triggered") then
        Pinguu.saw(Skills.name(Cast.foreign), now)
        if Pinguu.runs(now) then Setup.cast(false) end
    end

    local danger = by_itself and s.dodge:get() and Pinguu.is_on() and in_danger(me)
    local drink = Pinguu.wants_to_drink(me, vitals, now)
    if doing ~= "free" then
        if doing == "busy" or danger or drink then Lease.open() else Lease.hold() end
        state.status = doing == "busy" and "Waiting for " .. (Cast.foreign and Skills.name(Cast.foreign) or "the character") or doing == "swapping" and "Swapping weapons" or "Casting"
        local lead = s.early:get() and not by_itself and doing == "casting" and (not steps or s.step:get() == 0) and Cast.lead() or 0
        local left = lead > 0 and not click and Cast.time_left(steps and s.windup:get() or 0, now)
        if left and left <= lead then
            look(me, now)
            if current and strike(me, vitals, current, by_itself, now, left) then return true end
        end
        return not (steps and doing == "casting" and Cast.may_walk(s.windup:get(), now))
    end
    if Cast.ended_at == now and not Cast.moving then Walk.again() end
    if not steps then step_from = nil elseif Cast.moving and not step_from then step_from = now end
    if not current then
        Lease.open()
        state.status = "No enemy in reach"
        return false
    end
    if click then
        Lease.open()
        state.status = "Your click goes first"
        return false
    end
    if drink then
        Lease.open()
        state.status = "Letting Pinguu drink"
        return not steps
    end
    if danger and now - Cast.last_at < STRIKE_MS then
        Lease.open()
        state.status = "Letting Pinguu dodge"
        return true
    end
    local left = steps and step_left(now) or 0
    if left > 0 then
        local due = s.early:get() and not Cast.last.tried and left <= Cast.lead()
        if due then look(me, now) end
        if due and current and strike(me, vitals, current, by_itself, now, left) then
            state.status = "Casting"
            return true
        end
        Lease.open()
        state.status = "Walking to the cursor"
        return false
    end
    local from = s.fight_from:get()
    if by_itself and from > 0 and current.distance - (current.size >= 8 and current.size or 0) > from and now - Cast.ended_at < AFTER_SKILL_MS then
        Lease.open()
        state.status = "Letting Pinguu walk closer"
        return true
    end

    if looked_at ~= now then look(me, now) end
    if not current then
        Lease.open()
        state.status = "No enemy in reach"
        return false
    end
    local done, why = strike(me, vitals, current, by_itself, now)
    if not done and not by_itself then
        local near = Targets.nearest(current)
        if near then done = strike(me, vitals, near, by_itself, now) end
    end
    if done then
        state.status = "Casting"
        return true
    end
    Lease.open()
    state.status = why
    return false
end

function on_tick(stage)
    local now = core.get_update_time()
    if stage ~= core.stage.IN_GAME then return stop("Not in the game") end
    local input = core.input.get_state()
    local focused = input.game_focused and not (input.ui_open and input.ui_waits)
    local down = key_down(s.auto_key, focused)
    if down and not auto_was_down then set_auto(not auto) end
    auto_was_down = down

    local me = core.object_manager.get_local_player()
    if not me or not me:is_valid() then return stop("No character") end
    character = me:get_name() or character
    Pinguu.look(now)
    local runs = Pinguu.runs(now)
    if runs and me:is_alive() and not in_safe_area() then Setup.watch(me, now) end
    local bot = auto or follow and runs
    down = key_down(s.lock_key, focused)
    if down and not lock_was_down then
        local lock = Targets.toggle_lock()
        core.log("ExOrb: " .. (lock and "locked " .. lock.name or "no enemy locked"))
        looked_at = -math.huge
    end
    lock_was_down = down
    local file = chosen_file()
    Rotation.choose(Files.get(file))

    local walk = key_down(s.fight_key, focused)
    local hand = walk or key_down(s.stand_key, focused)
    if hand then Report.tick(now, "held")
    elseif auto and not runs and not in_safe_area() then Report.tick(now, "always on")
    else Report.done() end
    if not current and (not hand or #Files.list() == 0) then Files.poll(now) end
    Skills.refresh(now, hand or bot and current ~= nil)
    if not hand and not bot then return stop(follow and "Waits for Pinguu's bot" or "Waits for your key") end
    if input.paused then return stop("Paused (panic key)") end
    if input.game_paused then return stop("The game is paused") end
    if not me:is_alive() then return stop("Dead") end
    if core.game_ui.is_open("chat") == true then return stop("Chat is open") end
    local point, away = nil, 0
    if walk then point, away = Walk.cursor(me) end
    if away <= s.zone:get() then point = nil end
    local prey = point and s.stick:get() and Targets.follow(point)
    if prey then
        local p = prey.entity:get_world_position()
        if prey.gap <= STICK_GAP then
            point = nil
        elseif p then
            point = { x = p.x, y = p.y, z = p.z, gx = prey.x, gy = prey.y, px = point.px, py = point.py, exact = true }
        end
    end
    local rotation = Rotation.entry()
    if in_safe_area() or not rotation or not rotation.def then
        stop(in_safe_area() and "In town" or "No rotation", point ~= nil)
        local action = me:get_action_state()
        if point then Walk.go(point, action ~= nil and action.moving == true, now) end
        return
    end

    local who = hand and "hand" or "auto"
    if state.who and state.who ~= who then Cast.reset() end
    state.who = who
    Cast.unattended = who == "auto"
    local driven = who == "auto" and not Pinguu.idle(now)
    local yours = not driven and not walk
    local wasd = Hands.wasd(now)
    Cast.on_foot = yours and wasd
    local own = s.stand_key:get() == 1 or s.auto_key:get() == 1
    local click = yours and not own and not input.ui_pointer and Hands.busy(me:get_position(), now, wasd, Targets.hovered, Cast.working())
    local stay = fight(me, driven, point ~= nil, click, now)
    if point and not stay then
        if state.status == "No enemy in reach" then state.status = "Walking to the cursor" end
        Walk.go(point, Cast.moving, now)
    elseif not point then
        Walk.stop()
    end
end

function on_area_change()
    Report.done()
    safe_area = nil
    Cast.reset()
    Walk.stop()
    Lease.open()
    Targets.forget()
    Rotation.forget()
    Skills.forget()
    Ways.forget()
    current, looked_at, in_flight = nil, -math.huge, nil
end

function on_unload()
    pcall(Report.done)
    pcall(Cast.reset)
    pcall(Walk.stop)
    pcall(Lease.open)
end

local function make_panel(width) return core.hud.panel{ id = "orbwalker", title = "ExOrb", x = 24, y = 120, width = width } end

local panel_width = s.hud_width:get()
local panel = make_panel(panel_width)

function on_render()
    if core.get_stage() ~= core.stage.IN_GAME then return end
    local theme = core.ui.theme()
    local lock = Targets.locked()
    local at = lock and lock.entity:get_world_position()
    local ground = at and core.render.world()
    if ground then ground:ring(at.x, at.y, 60, { width = 4, glow = 8, color = theme.accent }) end
    if not s.hud:get() then return end
    if panel_width ~= s.hud_width:get() then
        panel_width = s.hud_width:get()
        local ok, made = pcall(make_panel, panel_width)
        if ok and made then panel = made end
    end
    local all = s.hud_rows:get() == 0
    local e = Rotation.entry()
    if all then panel:value("Rotation", e and e.def and e.def.name or "none") end
    local bot = auto or follow and Pinguu.runs(core.get_update_time())
    panel:value("Fight by itself", bot and "ON" or follow and "WITH PINGUU" or "OFF", { color = bot and theme.success or theme.muted })
    if lock then panel:value("Locked", lock.name, { color = theme.accent }) end
    if all and state.target then panel:meter(state.target.name, (state.target.life or 100) / 100) end
    panel:value("Now", state.status, { color = theme.muted })
    if all and state.last then panel:value("Last skill", state.last) end
    local pace = all and Report.recent()
    if pace then panel:value("Pace", string.format("a skill every %.2f s", pace.ms / 1000)) end
    local lame = Ways.hopeless()
    if #lame > 0 then panel:value("Does not go off", table.concat(lame, ", "), { color = theme.error }) end
    if Rotation.error then panel:text(Rotation.error, { color = theme.error }) end
end

local Page = require("orb.page")

local function report()
    local version = "?"
    for _, p in ipairs(core.host.get_plugins() or {}) do
        if p.id == "orbwalker" then version = tostring(p.version) end
    end
    local e, pace = Rotation.entry(), Report.recent()
    local head = {
        "ExOrb " .. version .. " fight report",
        string.format("rotation %s, range %d, %s, %s", e and e.def and e.def.name or "none", s.far:get(), Hands.wasd(core.get_update_time()) and "WASD" or "mouse", auto and "always on" or follow and "with Pinguu" or "with a key"),
        pace and string.format("a skill every %d ms, the last one took about %d ms", pace.ms, pace.length or 0) or "no pace yet",
        Cast.learned(),
    }
    for _, line in ipairs(Ways.found()) do head[#head + 1] = line end
    for _, name in ipairs(Ways.hopeless()) do head[#head + 1] = name .. ": does not go off" end
    return Trace.text(head)
end

function on_workspace()
    Page.draw({
        s = s, auto = auto, set_auto = set_auto, follow = follow, set_follow = set_follow, set_up = set_up, file = chosen_file(), choose = choose, status = state.status,
        report = not Trace.empty() and report or nil, fighting = state.who ~= nil, length = Cast.last and Cast.last.full,
    })
end
