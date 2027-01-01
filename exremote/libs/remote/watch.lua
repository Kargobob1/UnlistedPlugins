local Watch = {}
Watch.__index = Watch

local MOVED = 8
local WINDOW = 15 * 60000
local AGAIN = 30 * 60000
local LOGGED_OUT = 45000
local LOADING = 3 * 60000
local PILOT_GONE = 60000
local SAME_FAILURE = 3
local FAILURE_OVER = 5 * 60000

function Watch.new(raise) return setmetatable({ raise = raise, open = {}, deaths = {}, failures = {}, seen = {} }, Watch) end

function Watch:problem(kind, now, text)
    local last = self.open[kind]
    if last and now - last < AGAIN then return end
    self.open[kind] = now
    self.raise("warning", kind, text)
end

function Watch:solved(kind, text)
    if not self.open[kind] then return end
    self.open[kind] = nil
    if text then self.raise("good", kind, text) end
end

function Watch:failing(now, what)
    if not self.open.failing then self.failing_since = now end
    self.open.failing, self.failing_at = now, what
    if self.told and now - self.told < AGAIN then return end
    self.told = now
    self.raise("warning", "failing", ("Keeps failing: %s"):format(what))
end

function Watch:trouble(now)
    if self.open.stuck then return self.spot and self.spot.at or now end
    return self.open.failing and (self.failing_since or now) or nil
end

function Watch:gets_on() self.open.failing, self.failing_at = nil, nil end

local function recent(list, now)
    while list[1] and now - list[1] > WINDOW do table.remove(list, 1) end
    return #list
end

local function minutes(ms) return ("%d min"):format(math.floor(ms / 60000 + 0.5)) end

function Watch:died(now, limit, where)
    self.deaths[#self.deaths + 1] = now
    local n = recent(self.deaths, now)
    self.raise("info", "death", "Died" .. (where and " in " .. where or ""))
    if limit > 0 and n >= limit then
        self.deaths = {}
        self.raise("warning", "deaths", ("Died %d times within %s"):format(n, minutes(WINDOW)))
    end
end

function Watch:area(now)
    self.area_since, self.spot = now, nil
    self:gets_on()
end

function Watch:events(now, events)
    local seen = {}
    for i = #events, 1, -1 do
        local e = events[i]
        local key = e.at .. e.text
        seen[key] = true
        if not self.seen[key] and self.started then
            local what = e.text:match("^failed: (.*)$") or e.text:match("^gave up on (.*)$")
            if what then
                local list = self.failures[what] or {}
                self.failures[what] = list
                list[#list + 1] = now
                if what == self.failing_at then self.open.failing = now end
                if recent(list, now) >= SAME_FAILURE then
                    self.failures[what] = nil
                    self:failing(now, what)
                end
            end
        end
    end
    self.seen, self.started = seen, true
    if self.open.failing and now - self.open.failing > FAILURE_OVER then self:gets_on() end
end

function Watch:look(s)
    local now, stage = s.now, core.stage
    if s.stage ~= self.stage then self.stage, self.stage_since = s.stage, now end
    local since = now - self.stage_since
    local playing = s.stage == stage.IN_GAME or s.stage == stage.ESCAPE_MENU

    if s.bot then
        self.pilot_seen = now
        self:events(now, s.bot.events)
        self:solved("pilot")
    elseif s.wanted and self.pilot_seen and now - self.pilot_seen > PILOT_GONE then
        self:problem("pilot", now, "Pinguu-Pilot is switched off or did not load")
    end

    if s.stage == stage.LOGIN or s.stage == stage.CHARACTER_SELECT then
        self.spot = nil
        if s.wanted and since > LOGGED_OUT then
            self:problem("logged_out", now, s.stage == stage.LOGIN and "Logged out, at the login screen" or "At the character selection")
        end
        return
    end
    if s.stage == stage.LOADING then
        self.spot = nil
        if s.wanted and since > LOADING then self:problem("loading", now, "The loading screen hangs") end
        return
    end
    if not playing then return end
    self:solved("logged_out", "Back in the game")
    self:solved("loading", "Loading went on")

    if not (s.bot and s.bot.running and s.x) then
        self.spot, self.area_since = nil, now
        self.open.stuck, self.open.area = nil, nil
        self:gets_on()
        return
    end
    self.area_since = self.area_since or now
    local spot = self.spot
    if not spot or math.max(math.abs(s.x - spot.x), math.abs(s.y - spot.y)) > MOVED then
        self.spot = { x = s.x, y = s.y, at = now }
        self:solved("stuck", "Moving again")
    elseif now - spot.at > s.stuck_ms then
        self:problem("stuck", now, ("Stuck in %s: has not moved for %s. %s"):format(s.area or "this area", minutes(now - spot.at), s.bot.status or ""))
    end
    if s.area_ms > 0 and now - self.area_since > s.area_ms then
        self:problem("area", now, ("In %s for %s already. %s"):format(s.area or "the same area", minutes(now - self.area_since), s.bot.status or ""))
    elseif self.open.area and now - self.area_since < s.area_ms then
        self:solved("area", "In a new area")
    end
end

return Watch
