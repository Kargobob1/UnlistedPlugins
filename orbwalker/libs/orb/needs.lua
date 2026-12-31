local Needs = {}

local KEEP_MS = 5000
local READY = "invocation_skill_ready"
local TRIALS, TRIAL_MS = 2, 10000

local CHARGES = {
    { stat = "active_skill_requires_X_frenzy_charges", name = "frenzy charges", from = { "frenzy_charge" } },
    { stat = "active_skill_requires_X_power_charges", name = "power charges", from = { "power_charge" } },
    { stat = "active_skill_requires_X_endurance_charges", name = "endurance charges", from = { "endurance_charge" } },
    { stat = "active_skill_requires_X_power_or_endurance_charges", name = "power or endurance charges", from = { "power_charge", "endurance_charge" } },
}

local numbers = {}
local trials = {}
local buffs, buffs_at = nil, -math.huge
local shows = {}

function Needs.stat(key, id)
    local now = core.get_update_time()
    local have = numbers[key]
    if not have or now - have.at > KEEP_MS then
        have = { at = now }
        numbers[key] = have
    end
    if have[id] == nil then
        local ok, v = pcall(core.skill_book.get_skill_stat, key, id)
        have[id] = ok and tonumber(v) or 0
    end
    return have[id]
end

local function my_buffs()
    local now = core.get_update_time()
    if buffs_at ~= now then
        local me = core.object_manager.get_local_player()
        buffs, buffs_at = me and me:get_buffs() or nil, now
    end
    return buffs
end

local function has(row, kind) return row.types ~= nil and table.find(row.types, kind) ~= nil end

local function charges(names)
    local list, n = my_buffs(), 0
    if not list then return math.huge end
    for _, b in ipairs(list) do
        if table.find(names, b.name) then n += (tonumber(b.charges) or 0) > 0 and b.charges or math.huge end
    end
    return n
end

local function glory(key)
    local need = Needs.stat(key, "active_skill_requires_X_glory")
    if need <= 0 then need = Needs.stat(key, "virtual_amount_of_glory_required") end
    if need <= 0 then return nil end
    local ok, g = pcall(core.skill_book.get_glory, key)
    if not ok or not g or not g.amount then return nil end
    need = g.required or need
    if g.amount < need then return string.format("not enough glory (%d of %d)", g.amount, need) end
end

local function combo(key, row)
    if not has(row, "HasUsageCondition") and not has(row, "ComboStacking") then return nil end
    local ok, c = pcall(core.skill_book.get_combo, key)
    if not ok or not c or not c.required or not c.stacks then return nil end
    if c.stacks < c.required then return string.format("not enough combo (%d of %d)", c.stacks, c.required) end
end

local function lacking(row, key)
    local why = glory(key) or combo(key, row)
    if why then return why end
    if not has(row, "RequiresCharges") and not has(row, "HasUsageCondition") then return nil end
    for _, c in ipairs(CHARGES) do
        local need = Needs.stat(key, c.stat)
        if need > 0 then
            local n = charges(c.from)
            if n < need then return string.format("not enough %s (%d of %d)", c.name, n, need) end
        end
    end
end

function Needs.stored(id, key)
    local list = my_buffs()
    if not list then return nil end
    local own, any = nil, 0
    for _, b in ipairs(list) do
        if b.name == READY then
            local n = tonumber(b.charges) or 0
            if b.skill_key == key or b.skill_instance_id == key then own = (own or 0) + n end
            any += n
        end
    end
    local n = own or any
    if n > 0 then shows[id] = true end
    return n
end

function Needs.shows(id) return shows[id] == true end

function Needs.missing(row, key)
    if has(row, "Invocation") then
        local n = Needs.stored(row.id, key)
        return n == 0 and shows[row.id] and "nothing is stored" or nil
    end
    if Needs.stat(key, "skill_is_triggered") ~= 0 then return "goes off by itself" end
    if has(row, "HasReservation") or has(row, "Persistent") then
        for _, b in ipairs(my_buffs() or {}) do
            if b.skill_key == key or b.skill_instance_id == key then return "is on already" end
        end
    end
    local why = lacking(row, key)
    if not why then return nil end
    local t = trials[key]
    if not t or t.none then return nil end
    if t.n < TRIALS and core.get_update_time() - t.at >= TRIAL_MS then return nil end
    return why
end

function Needs.sent(row, key)
    local why = lacking(row, key)
    if not why then return end
    trials[key] = trials[key] or { n = 0 }
    trials[key].at, trials[key].open = core.get_update_time(), why
end

function Needs.lacked(key)
    local t = trials[key]
    return t and t.open or nil
end

function Needs.learn(key, went)
    local t = trials[key]
    if not t or not t.open then return end
    t.open = nil
    if went then t.none = true else t.n += 1 end
end

return Needs
