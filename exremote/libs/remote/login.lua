local Login = {}
Login.__index = Login

local ENTER = 0x0D
local PILOT_TIME = 120000
local WAITS = { 5, 30, 60, 120, 300, 600, 600, 600, 600, 600 }
local PICK_EVERY, PICK_TRIES = 3000, 12
local KICKED_SOON = 180000

function Login.new(raise) return setmetatable({ raise = raise, tries = 0, picks = 0, kicked = 0 }, Login) end

function Login:reset() self.tries, self.picks, self.at, self.picked, self.failed, self.text, self.need_focus = 0, 0, nil, nil, nil, nil, nil end

function Login:give_up(why)
    self.failed, self.text, self.forced = why, why, nil
    self.raise("warning", "login", "Could not log back in: " .. why)
end

function Login:force() self:reset() self.forced, self.kicked = true, 0 end
function Login:cancel() self:reset() self.forced = nil end

local function wait_text(front) return "Waiting for the game window to be in front" .. (front and front ~= "" and ": " .. front or "") end

function Login:login_screen(now, front)
    local wait = WAITS[self.tries + 1]
    if not wait then return self:give_up(("no luck after %d tries. Is the server down, or does the game want an update or your password?"):format(self.tries)) end
    if self.forced and self.tries == 0 then wait = 0 end
    self.at = self.at or now
    local left = self.at + wait * 1000 - now
    if left > 0 then
        self.text = ("Try %d in %d s"):format(self.tries + 1, math.ceil(left / 1000))
        return
    end
    if core.login.get_screen() == "waiting" then self.text = "Connecting" return end
    local ok, why = core.input.press_key(ENTER)
    if ok then
        self.tries, self.at, self.need_focus = self.tries + 1, now, nil
        self.text = ("Logging in, try %d"):format(self.tries)
        core.log("ExRemote: login try " .. self.tries)
    else
        self.need_focus = why == "not_focused"
        self.text = self.need_focus and wait_text(front) or "Cannot press Enter: " .. tostring(why)
    end
end

function Login:character_screen(now, name, front)
    if self.pick_at and now - self.pick_at < PICK_EVERY then return end
    self.pick_at = now
    if not name then return self:give_up("I do not know which character you played") end
    local list = core.login.get_characters()
    if not list or #list == 0 then self.text = "Waiting for the character list" return end
    local row
    for _, c in ipairs(list) do if c.name == name then row = c end end
    if not row then return self:give_up(name .. " is not in the character list") end
    if self.picks >= PICK_TRIES then return self:give_up("the game does not let " .. name .. " in") end
    local ok, why
    if row.selected or self.picked then
        ok, why = core.login.play()
        if not ok and why == "nothing_selected" then ok, why = core.input.press_key(ENTER) end
        if ok then self.picked = nil end
    else
        ok, why = core.login.select(name)
        self.picked = ok or nil
    end
    self.need_focus = not ok and why == "not_focused" or nil
    if not self.need_focus then self.picks += 1 end
    self.text = self.need_focus and wait_text(front) or "Entering with " .. name
    if not ok and not self.need_focus then core.log("ExRemote: character selection refused: " .. tostring(why)) end
end

function Login:step(s)
    local now, stage = s.now, core.stage
    if s.stage == stage.IN_GAME then
        local mine = self.tries > 0 or self.picks > 0
        if mine then self.back_at = now end
        self:reset()
        self.forced, self.since = nil, nil
        if self.back_at and now - self.back_at > KICKED_SOON then self.kicked = 0 end
        return mine
    end
    if s.stage ~= stage.LOGIN and s.stage ~= stage.CHARACTER_SELECT then self.need_focus = nil return false end
    if not self.since then
        self.since = now
        if self.back_at and now - self.back_at < KICKED_SOON then self.kicked += 1 end
    end
    if self.failed then return false end
    if not self.forced then
        if not (s.auto and s.wanted) then self.text, self.need_focus = nil, nil return false end
        if s.bot and s.bot.running and now - self.since < PILOT_TIME then self.text = "Pinguu-Pilot is logging in" return false end
        if self.kicked >= 2 then
            self:give_up("kicked out again right after logging in. Are you logged in somewhere else?")
            return false
        end
    end
    if s.stage == stage.LOGIN then self:login_screen(now, s.front) else self:character_screen(now, s.name, s.front) end
    return false
end

return Login
