local Arena = require("evade.arena")
local Damage = require("evade.damage")
local Ground = require("evade.ground")
local Late = require("evade.late")
local Motion = require("evade.motion")
local Others = require("evade.others")
local Own = require("evade.own")
local Page = require("evade.page")
local Planner = require("evade.planner")
local Rules = require("evade.rules")
local Setup = require("evade.setup")
local Stats = require("evade.stats")
local Steer = require("evade.steer")
local Twins = require("evade.twins")
local Watch = require("evade.watch")

local s = {
    steer = core.ui.checkbox{ id = "steer", label = "Dodge for me", panel = "Dodging", default = true },
    way = core.ui.checkbox{ id = "way", label = "Show where it goes", panel = "Dodging", default = false },
    sign = core.ui.checkbox{ id = "sign", label = "Show \"hands off\"", panel = "Dodging", default = true },
}
for _, e in pairs(s) do e:set_visible(false) end

local RANGE, LIMIT = 60, 96
local DELAY = 0.09
local SLOW_MS, HALF_MS = 2.5, 60
local RETRY_MS = 30000
local SIGN_MS = 250
local WARN_MS = 12000
local CELL = 250 / 23

local safe = nil
local at, cost, retry_at = -math.huge, 0, -math.huge
local problem, shown = nil, nil
local was_alive = true
local steered_at = -math.huge

Stats.load()
Rules.load()
Planner.harm = Damage.weigh

function on_area_change()
    safe, shown = nil, nil
    Ground.reset()
    Motion.reset()
    Watch.reset()
    Arena.reset()
    Damage.new_area()
    Late.reset()
    Own.reset()
    Steer.stop()
    Stats.save(core.get_update_time(), true)
end

function on_teleport()
    Watch.reset()
    Late.reset()
    Steer.stop()
end

function on_unload()
    Steer.stop()
    Stats.save(core.get_update_time(), true)
end

function on_tick(stage)
    local now = core.get_update_time()
    Setup.look(now, s.steer)
    if stage ~= core.stage.IN_GAME then return end
    if now - at < (cost > SLOW_MS and HALF_MS or 0) then return end
    local area = core.object_manager.get_current_area()
    local me = core.object_manager.get_local_player()
    if not area or not me or not me:is_valid() then return end
    if safe == nil then safe = area:is_town() == true or area:is_hideout() == true end
    if safe or now < retry_at then return end
    at = now
    shown = nil

    local v, p = me:get_vitals(), me:get_world_position()
    if not v or not v.life or not p then return end
    local pos = { x = p.x / CELL, y = p.y / CELL }
    local started = os.clock()
    local rows, why = core.combat.get_dangers({ max_distance = RANGE, limit = LIMIT })
    local read = os.clock() - started
    if not rows then
        Steer.stop()
        if tostring(why):find("unbound", 1, true) then
            retry_at = now + RETRY_MS
            problem = "Unlisted cannot read the attacks of this game version yet. It tries again every half minute."
        end
        return
    end
    problem = nil
    local shield, ward = v.energy_shield or {}, v.ward or {}
    Damage.most = v.life.max + (shield.max or 0) + (ward.max or 0)
    local share = Damage.most > 0 and (math.max(0, v.life.current) + math.max(0, shield.current or 0) + math.max(0, ward.current or 0)) / Damage.most or 1
    Rules.look()
    rows = Twins(rows)
    local act = me:get_action_state() or {}
    Own.look(act, now)
    Late.look(now, pos, rows)
    Arena.look(now, pos)
    if #Arena.rows > 0 then rows = table.move(rows, 1, #rows, #Arena.rows + 1, table.clone(Arena.rows)) end
    Watch.vitals(now, v, rows, pos)
    Watch.settle(now)
    local alive = me:is_alive() ~= false
    if was_alive and not alive then Watch.look(now, pos, false, rows) end
    if alive and not was_alive then Watch.reset() end
    was_alive = alive
    if not alive then return Steer.stop() end

    Ground.refresh(area, now)
    Motion.look(act, now, pos)
    if #Late.rows > 0 then table.move(Late.rows, 1, #Late.rows, #rows + 1, rows) end
    local ask = { pos = pos, speed = Motion.speed(), delay = DELAY, roll = Motion.roll(), room = Ground.room }
    started = os.clock()
    local plan = Planner.look(ask, rows)
    cost = cost * 0.9 + (read + os.clock() - started) * 100
    Watch.look(now, pos, Motion.rolling, rows)
    if s.steer:get() then
        Steer.look(now, act, pos, plan, ask, share, Motion.rolling, v.life.current / math.max(1, v.life.max))
        Others.look(now, pos, plan.stay >= 1)
        if Steer.active and Steer.arena then steered_at = now end
    elseif Steer.active then
        Steer.stop()
    end
    if plan.stay > 0 and plan.way.len > 0 then
        shown = { t = now, { x = pos.x, y = pos.y }, { x = pos.x + plan.way.dx * plan.way.len, y = pos.y + plan.way.dy * plan.way.len }, roll = plan.way.kind == "roll" }
    end
    Stats.save(now)
end

local function draw_line(text, height, size)
    local p = core.render.painter()
    if not p then return end
    local w, h = p:size()
    p:text(w / 2, h * height, text, { size = size, font = "bold", align = "center", shadow = true, color = { 255, 170, 60, 255 } })
end

function on_render()
    if core.get_stage() ~= core.stage.IN_GAME then return end
    local now = core.get_update_time()
    if s.sign:get() and now - steered_at < SIGN_MS then draw_line("EXEVADE IS DODGING: HANDS OFF", 0.22, 30) end
    if Others.since and Others.dodges and now - Others.since < WARN_MS then
        draw_line("ExEvade: " .. (Others.names()[1] or "another plugin") .. " is dodging, too. Please switch that off, see ExEvade's page", 0.27, 20)
    end
    if not s.way:get() or not shown or now - shown.t > 150 then return end
    local w = core.render.world()
    if w then w:path({ { x = shown[1].x, y = shown[1].y }, { x = shown[2].x, y = shown[2].y } }, { grid = true, width = 8, color = shown.roll and { 84, 206, 255, 220 } or { 90, 220, 140, 220 } }) end
end

function on_workspace() Page.draw(s, { problem = problem, resting = safe == true, playing = core.get_stage() == core.stage.IN_GAME }) end
