local Needs = require("orb.needs")

local Skills = {}

local FAST_MS, SLOW_MS, BAR_MS = 250, 1000, 3000
local NOT_FIGHTING = { "townportal", "interact", "^move", "dodge", "sprint", "^walk$", "weapon_swap", "swap_weapon", "resurrect" }

local rows, on_bar, bar_keys, at, bar_at = {}, {}, {}, -math.huge, -math.huge
local worked, ignored = {}, {}

local function key_of(row) return row.skill_key or row.instance_id end

function Skills.refresh(now, fighting)
    if now - bar_at >= BAR_MS then
        local bar = core.skill_book.get_bar()
        if bar then
            on_bar, bar_keys, bar_at = {}, {}, now
            for place, slot in ipairs(bar) do
                if not slot.empty and slot.instance_id then
                    on_bar[slot.instance_id] = on_bar[slot.instance_id] or place
                    if slot.key then
                        bar_keys[slot.instance_id] = bar_keys[slot.instance_id] or {}
                        table.insert(bar_keys[slot.instance_id], { vk = slot.key, name = slot.key_name })
                    end
                end
            end
        end
    end
    if now - at < (fighting and FAST_MS or SLOW_MS) then return end
    local list = core.skill_book.get_skills()
    if not list then return end
    rows, at = {}, now
    for _, row in ipairs(list) do
        if row.id and key_of(row) then
            rows[row.id] = rows[row.id] or {}
            table.insert(rows[row.id], row)
        end
    end
end

function Skills.outdate() at = -math.huge end

function Skills.known() return next(rows) ~= nil end

function Skills.set() return core.weapon_sets.get_active() end

function Skills.pick(id, set)
    set = set or Skills.set() or 0
    local best, best_score = nil, -math.huge
    for _, row in ipairs(rows[id] or {}) do
        local key, score = key_of(row), 0
        if worked[id .. "#" .. set] == key then score += 100 end
        if ignored[key .. "#" .. set] then score -= 200 end
        if set > 0 and key % 2 == (set == 1 and 0 or 1) then score += 40 end
        if on_bar[key] or on_bar[row.instance_id] then score += 10 end
        if row.weapon_ok ~= false then score += 5 end
        if row.can_use ~= false then score += 2 end
        if score > best_score then best, best_score = row, score end
    end
    return best, best and key_of(best)
end

function Skills.note(id, key, works)
    local set = Skills.set() or 0
    Needs.learn(key, works)
    if works then
        worked[id .. "#" .. set] = key
        ignored[key .. "#" .. set] = nil
    elseif worked[id .. "#" .. set] ~= key and #(rows[id] or {}) > 1 then
        ignored[key .. "#" .. set] = true
    end
end

function Skills.has(id) return rows[id] ~= nil end

function Skills.name(id)
    local list = rows[id]
    return list and list[1].name or id
end

function Skills.uses(id, set)
    local row = Skills.pick(id, set)
    if not row then return 0 end
    if row.uses_left ~= nil then return row.uses_left end
    return (row.cooldown_ms or 0) <= 0 and 1 or 0
end

function Skills.ready(id, set, mana)
    local row = Skills.pick(id, set)
    if not row then return false, "not on this character" end
    if row.uses_left ~= nil and row.uses_left <= 0 or row.uses_left == nil and (row.cooldown_ms or 0) > 0 then return false, "on cooldown" end
    if mana and row.cost and (row.cost.mana or 0) > mana then return false, "not enough mana" end
    local in_hands = not set or set == Skills.set()
    if row.can_use == false and in_hands then return false, row.reason or "cannot be used" end
    local missing = in_hands and Needs.missing(row, key_of(row))
    if missing then return false, missing end
    return true
end

function Skills.spent(id, before) return Skills.uses(id) < before end

function Skills.row(key)
    for _, list in pairs(rows) do
        for _, row in ipairs(list) do
            if key_of(row) == key then return row end
        end
    end
end

function Skills.quick(id)
    if Skills.is(id, "Invocation") or Skills.is(id, "Instant") then return true end
    local _, key = Skills.pick(id)
    return key ~= nil and Needs.stat(key, "skill_is_instant") ~= 0
end

function Skills.loaded(row, key)
    if not row.types or not table.find(row.types, "CrossbowAmmoSkill") and not table.find(row.types, "CrossbowSkill") then return row, key, false end
    local ok, list = pcall(core.skill_book.get_ammo)
    for _, a in ipairs(ok and list or {}) do
        local ammo, shot = a.skill_key or a.instance_id, a.paired_skill_key or a.paired_instance_id
        if key == ammo or a.instance_id == key or key == shot then
            local mine = a.selected_skill_key == nil and a.loaded or a.selected_skill_key == ammo
            local want = mine and (a.live_current or a.current or 0) > 0 and shot or ammo
            local found = Skills.row(want)
            if found then return found, want, want == ammo end
        end
    end
    return row, key, false
end

function Skills.is(id, kind)
    local row = Skills.pick(id)
    return row ~= nil and row.types ~= nil and table.find(row.types, kind) ~= nil
end

function Skills.instances(id, first)
    local out = {}
    local function add(key)
        if key and not table.find(out, key) then out[#out + 1] = key end
    end
    for _, row in ipairs(rows[id] or {}) do
        if on_bar[key_of(row)] or on_bar[row.instance_id] then add(key_of(row)) end
    end
    add(first)
    for _, row in ipairs(rows[id] or {}) do add(key_of(row)) end
    return out
end

function Skills.keys(id)
    local out = {}
    for _, row in ipairs(rows[id] or {}) do
        local list = bar_keys[key_of(row)] or bar_keys[row.instance_id] or {}
        for _, k in ipairs(list) do
            local known = false
            for _, have in ipairs(out) do known = known or have.vk == k.vk end
            if not known then out[#out + 1] = k end
        end
    end
    return out
end

function Skills.targets(id, kind)
    local row = Skills.pick(id)
    return row ~= nil and row.target_types ~= nil and table.find(row.target_types, kind) ~= nil
end

local function fights(id)
    local low = id:lower()
    for _, word in ipairs(NOT_FIGHTING) do
        if low:find(word) then return false end
    end
    return true
end

function Skills.bar()
    local out, seen = {}, {}
    for id, list in pairs(rows) do
        for _, row in ipairs(list) do
            local place = on_bar[key_of(row)] or on_bar[row.instance_id]
            if place and fights(id) and not (seen[id] and seen[id].place <= place) then
                local is = {}
                for _, kind in ipairs(row.types or {}) do is[kind] = true end
                local entry = seen[id] or {}
                entry.id, entry.name, entry.is, entry.place = id, row.name or id, is, place
                entry.corpse = table.find(row.target_types or {}, "CORPSE") ~= nil
                if not seen[id] then
                    seen[id] = entry
                    out[#out + 1] = entry
                end
            end
        end
    end
    table.sort(out, function(a, b) return a.place < b.place end)
    return out
end

function Skills.all()
    local out = {}
    for id, list in pairs(rows) do
        local name = list[1].name
        if name and name:find("%w") and name:sub(1, 1) ~= "[" and fights(id) then out[#out + 1] = { id = id, name = name } end
    end
    table.sort(out, function(a, b) return a.name == b.name and a.id < b.id or a.name < b.name end)
    return out
end

function Skills.forget()
    worked, ignored = {}, {}
    Skills.outdate()
end

return Skills
