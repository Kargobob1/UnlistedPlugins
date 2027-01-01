local Record = {}
Record.__index = Record

local KEEP, AT_ONCE = 2000, 100
local TICK = 60000
local PRICE_WAIT = 90000
local PRICE_AGE = 24 * 3600
local DIVINE = "Metadata/Items/Currency/CurrencyModValues"
local RARITY = { [1] = "magic", [2] = "rare", [3] = "unique" }
local RARE = { magic = "magic", rare = "rare", unique = "unique" }
local PLACES = { "main", "cursor", "equipment", "flasks" }
local BAG_SOON, BAG_EVERY = 300, 5000
local GONE_AFTER = 5000
local TOO_MANY = 12
local BAD = { "^failed: ", "^gave up on ", "^no way ", "^ignoring ", "^disconnected", "^relogging: ", " failed: ", " took too long" }
local KNOWN = { "^entered ", "^back in ", "^died$" }

function Record.new() return setmetatable({ list = {}, number = 0, open = {}, bag_at = 0, ticked = -math.huge, rated = -math.huge }, Record) end

function Record:add(kind, r, at)
    self.number += 1
    r.n, r.k, r.t = self.number, kind, at or os.time()
    self.list[#self.list + 1] = r
    if #self.list > KEEP then table.remove(self.list, 1) end
end

function Record:batch() return table.move(self.list, 1, math.min(#self.list, AT_ONCE), 1, {}) end
function Record:sent(n) while self.list[1] and self.list[1].n <= n do table.remove(self.list, 1) end end

local function round(v, digits) local f = 10 ^ digits return math.floor(v * f + 0.5) / f end

local starts
local function progress(player)
    local level, exp = player:get_level(), player:get_experience()
    if not level then return nil end
    if not starts then
        starts = {}
        local ok, rows = pcall(core.data.sql, "SELECT Level, Experience FROM gd_ExperienceLevels")
        for _, r in ipairs(ok and rows or {}) do starts[r.Level] = r.Experience end
    end
    local from, to = starts[level], starts[level + 1]
    if not exp or not from or not to or to <= from then return level end
    return level + math.clamp(round((exp - from) / (to - from), 4), 0, 0.9999)
end

local function kills(self)
    local ok, k = pcall(core.kills.get)
    if not ok or type(k) ~= "table" then return nil end
    if not k.counter then return k.area and k.area.kills or nil end
    if not self.counted then self.counted = k.counter end
    return k.counter - self.counted
end

local function rate(self, now)
    if now - self.rated < TICK then return end
    self.rated = now
    local ok, st = pcall(core.economy.get_status)
    if not ok then return end
    if not st.started then pcall(core.economy.get_price, DIVINE) return end
    local mine = core.economy.get_character_league()
    self.other_league = mine and st.league and mine:lower() ~= st.league:lower() or false
    if not st.divine_chaos or not st.exalted_chaos or st.exalted_chaos <= 0 then return end
    self.exalted = st.exalted_chaos
    local divine = round(st.divine_chaos / st.exalted_chaos, 1)
    if not self.divine or math.abs(divine - self.divine) > self.divine * 0.01 then
        self.divine = divine
        self:add("rate", { divine = divine })
    end
end

local function price(self, find)
    if self.other_league then return nil, false end
    local ok, p, why = pcall(core.economy.get_price, find.row or find.base)
    if not ok then return nil, false end
    if not p then return nil, why == "loading" end
    if p.fetched and os.time() - p.fetched > PRICE_AGE then return nil, false end
    local ex = p.exalted or (self.exalted and p.chaos and p.chaos / self.exalted)
    return ex and round(ex, 3) or nil, ex == nil
end

local function for_quest(id, class)
    return class == "QuestItem" or class == "InstanceLocalItem" or tostring(id):find("QuestItem", 1, true) ~= nil
end

local function carried()
    local have = {}
    for _, place in ipairs(PLACES) do
        local ok, rows = pcall(core.inventory.get_items, place)
        rows = ok and type(rows) == "table" and rows or nil
        if place == "main" and not rows or place == "equipment" and (not rows or #rows == 0) then return nil end
        for _, r in ipairs(rows or {}) do
            if r.id and not for_quest(r.id, r.class) then
                local e = have[r.id] or { many = 0, rows = {}, ids = {} }
                have[r.id] = e
                e.many += math.max(1, r.stack or 1)
                local mark = place .. tostring(r.item_id)
                e.rows[#e.rows + 1] = { item = r, mark = mark }
                e.ids[mark] = true
            end
        end
    end
    return have
end

function Record:gained(e, was, many, now)
    local open = {}
    local function take(r, n)
        local rarity = RARE[r.rarity]
        local name = rarity == "unique" and r.unique_name or r.gem_name or r.name or tostring(r.id):match("([^/]+)$")
        local key = name .. tostring(rarity)
        if open[key] then
            open[key].many += n
        else
            open[key] = { at = os.time(), since = now, row = r, many = n, rarity = rarity, name = name }
            self.open[#self.open + 1] = open[key]
        end
        many -= n
    end
    for _, r in ipairs(e.rows) do
        if many > 0 and not (was and was.ids[r.mark]) then take(r.item, math.min(many, math.max(1, r.item.stack or 1))) end
    end
    if many > 0 then take(e.rows[#e.rows].item, many) end
end

function Record:bag(now, camp)
    if now < self.bag_at then return end
    self.bag_at = now + BAG_EVERY
    local known, have = self.known, carried()
    if not have then self.blind = true return end
    local quiet = camp or self.fresh or self.blind
    self.known, self.fresh, self.blind = have, false, false
    if not known then return end
    local gains = {}
    for id, e in have do
        local was = known[id]
        if e.many > (was and was.many or 0) then gains[#gains + 1] = { e, was, e.many - (was and was.many or 0) } end
    end
    for id, was in known do
        local e, low = have[id], was.low or now
        if not camp and was.many > (e and e.many or 0) and now - low < GONE_AFTER then
            have[id] = { many = was.many, low = low, rows = e and e.rows or {}, ids = e and e.ids or {} }
        end
    end
    if quiet or #gains > TOO_MANY then return end
    for _, g in ipairs(gains) do self:gained(g[1], g[2], g[3], now) end
end
function Record:bag_changed(place, now) if table.find(PLACES, place) then self.bag_at = math.min(self.bag_at, now + BAG_SOON) end end

function Record:found(info, now)
    if self.known and not self.blind or for_quest(info.base_id or info.path) then return end
    local find = { at = os.time(), since = now, base = info.base_id, many = math.max(1, info.stack or 1), rarity = RARITY[info.rarity or 0] }
    if find.base then
        local ok, rows = pcall(core.data.sql, "SELECT Name FROM gd_BaseItemTypes WHERE Id = ?", find.base)
        find.name = ok and rows and rows[1] and rows[1].Name or nil
    end
    find.name = find.name or tostring(info.path or "Something"):match("([^/]+)$")
    self.open[#self.open + 1] = find
end

function Record:finds(now)
    local later = {}
    for _, find in ipairs(self.open) do
        local each, wait
        if find.row or find.base and not find.rarity then each, wait = price(self, find) end
        if wait and now - find.since < PRICE_WAIT then
            later[#later + 1] = find
        else
            self:add("find", { name = find.name, many = find.many, each = each, rarity = find.rarity }, find.at)
            if each and self.area then self.area.worth += each * find.many end
        end
    end
    self.open = later
end

function Record:tick(now)
    self.ticked = now
    if self.level == self.told_level and self.kills == self.told_kills then return end
    self.told_level, self.told_kills = self.level, self.kills
    self:add("tick", { level = self.level, kills = self.kills })
end

function Record:died(now)
    self:tick(now)
    self:add("died", {})
    if self.area then self.area.deaths += 1 end
    self.ticked = now - TICK + 5000
end

function Record:entered() self.entering = true end

function Record:leave()
    local a = self.area
    self.area = nil
    if not a or a.camp then return end
    self:add("left", { name = a.name, s = a.last - a.at, kills = self.kills, worth = a.worth > 0 and round(a.worth, 2) or nil, deaths = a.deaths > 0 and a.deaths or nil, level = self.level }, a.last)
end

function Record:events(events)
    local known = {}
    for i = #events, 1, -1 do
        local e = events[i]
        known[e.at .. e.text] = true
        if self.heard and not self.heard[e.at .. e.text] then
            local skip, bad = false, false
            for _, p in ipairs(KNOWN) do skip = skip or e.text:find(p) ~= nil end
            for _, p in ipairs(BAD) do bad = bad or e.text:find(p) ~= nil end
            if not skip then self:add("bot", { text = e.text, bad = bad or nil }) end
        end
    end
    self.heard = known
end

function Record:look(s)
    local now, S, me = s.now, core.stage, s.me
    local inside = (s.stage == S.IN_GAME or s.stage == S.ESCAPE_MENU) and me.area_id ~= nil
    local out = s.stage == S.LOGIN or s.stage == S.CHARACTER_SELECT
    if s.bot then self:events(s.bot.events) end
    if inside then
        rate(self, now)
        if me.name and me.name ~= self.name then
            self.name = me.name
            self:add("who", { name = me.name })
        end
        if self.entering or not self.area or self.area.id ~= me.area_id then
            self:leave()
            self.entering, self.counted, self.kills = false, nil, nil
            self.fresh, self.bag_at = true, 0
            self.area = { id = me.area_id, name = me.area or me.area_id, camp = me.camp, at = os.time(), worth = 0, deaths = 0 }
            self:add("area", { name = self.area.name, id = me.area_id, camp = me.camp, key = me.instance })
        end
        self.area.last = os.time()
        self.level = progress(s.player) or self.level
        self.kills = not me.camp and kills(self) or nil
        self:bag(now, me.camp)
        self:finds(now)
        if now - self.ticked >= TICK then self:tick(now) end
    elseif out then
        self:leave()
    end

    local running, is = s.bot ~= nil and s.bot.running, nil
    if inside then
        is = running and s.trouble and "stuck" or not me.camp and "map" or (running or s.wanted) and "camp" or "off"
    elseif out then
        is = s.wanted and "away" or "off"
    end
    if is and is ~= self.is then
        local at = os.time()
        if is == "stuck" then at = math.max(at - math.floor((now - s.trouble) / 1000), self.is_at or 0, self.area.at) end
        self.is, self.is_at = is, at
        self:add("is", { is = is, bot = running }, at)
    end
end

return Record
