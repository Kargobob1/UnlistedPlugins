local Pilot = require("remote.pilot")
local Orders = {}
Orders.__index = Orders

local TIME = 15000
local KEY_DOWN, KEY_PAUSE = 150, 4000

function Orders.new(ctx) return setmetatable({ ctx = ctx, queue = {}, done = {} }, Orders) end

function Orders:add(list) for _, o in ipairs(list) do self.queue[#self.queue + 1] = { id = o.id, what = o.what } end end

local function switch(self, o, now, on)
    local bot = self.ctx.bot()
    if not bot then return false, "Pinguu-Pilot is not switched on" end
    if bot.running == on then return true, on and "The bot is running" or "The bot is stopped" end
    if self.held then return end
    if o.pressed and now - o.pressed < KEY_PAUSE then return end
    if (o.presses or 0) >= 2 then return false, "Pinguu-Pilot does not react to its key. Is the right key set on the ExRemote page?" end
    local vk = self.ctx.key()
    if vk == 0 then return false, "No start key is set on the ExRemote page" end
    local ok, why = core.input.hold_key(vk)
    if ok then
        self.held, o.pressed, o.presses = { vk = vk, at = now }, now, (o.presses or 0) + 1
    elseif why == "not_focused" then self.need_focus = true
    else return false, "The key was refused: " .. tostring(why) end
end

local function in_game(self) return self.ctx.stage() == core.stage.IN_GAME or self.ctx.stage() == core.stage.ESCAPE_MENU end
local function result(ok, why, text) if ok then return true, text end return false, "The game refused: " .. tostring(why) end

local DO = {}
function DO.run(self, o, now)
    if not in_game(self) then return false, "Not in the game. Log in first" end
    local ok, text = switch(self, o, now, true)
    if ok then self.ctx.want(true) end
    return ok, text
end
function DO.stop(self, o, now)
    if not o.begun then o.begun = true self.ctx.want(false) end
    return switch(self, o, now, false)
end
function DO.hideout(self)
    if not in_game(self) then return false, "Not in the game" end
    local ok, why = core.chat.command("hideout", nil, { direct = true })
    return result(ok, why, "On the way to the hideout")
end
function DO.revive(self)
    local ok, why = core.game_ui.resurrect()
    if why == "not_dead" then return false, "The character is not dead" end
    return result(ok, why, "Resurrected")
end
function DO.login(self)
    if in_game(self) then return true, "Already in the game" end
    self.ctx.login()
    return true, "Logging in"
end
function DO.logout(self, o, now)
    if not in_game(self) then return false, "Not in the game" end
    if not o.begun then o.begun = true self.ctx.want(false) end
    local bot = self.ctx.bot()
    if bot and bot.running then
        local ok, text = switch(self, o, now, false)
        if ok == false then return false, text end
        return
    end
    local ok, why = core.logout()
    return result(ok, why, "Logged out")
end
function DO.auto_on(self) self.ctx.auto(true) return true, "Logs back in by itself: on" end
function DO.auto_off(self) self.ctx.auto(false) return true, "Logs back in by itself: off" end

function Orders:release(now)
    if self.held and (not now or now - self.held.at >= KEY_DOWN) then
        core.input.release_key(self.held.vk)
        self.held = nil
    end
end

function Orders:step(now)
    self:release(now)
    self.need_focus = nil
    local o = self.queue[1]
    if not o then return end
    o.since = o.since or now
    local run = DO[o.what]
    local ok, text
    if run then ok, text = run(self, o, now) else ok, text = false, "Unknown order" end
    if ok == nil and now - o.since > TIME then
        local front = self.ctx.front()
        ok, text = false, not self.need_focus and "Took too long" or front and front ~= "" and front or "The game window did not come to the front"
    end
    if ok == nil then return end
    self:release()
    self.need_focus = nil
    table.remove(self.queue, 1)
    self.done[#self.done + 1] = { id = o.id, ok = ok, text = text }
    core.log("ExRemote: " .. tostring(o.what) .. ": " .. text)
end

return Orders
