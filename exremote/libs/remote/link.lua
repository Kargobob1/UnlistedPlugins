local Link = { VERSION = "1.0.3" }
Link.__index = Link

local OUT, IN = "to-program.json", "to-plugin.json"
local EVERY, WHEN_DOWN, PATIENCE, LOOK = 1500, 5000, 5000, 250
local QUICK, QUICK_FOR = 400, 6000

function Link.new(session) return setmetatable({ session = tostring(session), turn = 0, next = 0 }, Link) end

function Link:down(why, now)
    self.asked, self.up, self.next = nil, false, now + WHEN_DOWN
    if self.error ~= why then core.log_warning("ExRemote: no connection to the program: " .. why) end
    self.error = why
end

function Link:step(now, make, sent)
    if self.asked then
        if now < self.look then return end
        self.look = now + LOOK
        local text = core.storage.read_export(IN)
        local answer = text and core.http.json_decode(text)
        if type(answer) == "table" and answer.id == self.id then
            if not self.up then core.log("ExRemote: connected to the program") end
            if type(answer.orders) == "table" and next(answer.orders) then self.quick = now + QUICK_FOR end
            self.asked, self.up, self.error, self.info = nil, true, nil, answer
            self.next = now + (self.quick and now < self.quick and QUICK or EVERY)
            sent(answer)
        elseif now - self.asked > PATIENCE then
            self:down("the program does not answer", now)
        end
        return
    end
    if now < self.next then return end
    self.turn += 1
    self.id = self.session .. "." .. self.turn
    local report = make()
    report.id = self.id
    local body, why = core.http.json_encode(report)
    local path = nil
    if body then path, why = core.storage.export_file(OUT, body) end
    if not path then return self:down("the report could not be written: " .. tostring(why), now) end
    self.asked, self.look = now, now + LOOK
end

return Link
