local Store = { deaths = {}, mods = {}, maps = 0, rev = 0 }

local MOST_DEATHS, MOST_MODS = 40, 120

function Store.load()
    local d, m = core.storage.get("deaths"), core.storage.get("mods")
    Store.deaths = type(d) == "table" and d or {}
    Store.mods = type(m) == "table" and m or {}
    Store.maps = tonumber(core.storage.get("maps")) or 0
    Store.rev += 1
end

local function save_mods()
    local list = {}
    for key, row in pairs(Store.mods) do list[#list + 1] = { key, row } end
    if #list > MOST_MODS then
        table.sort(list, function(a, b) return a[2].maps > b[2].maps end)
        for i = MOST_MODS + 1, #list do Store.mods[list[i][1]] = nil end
    end
    core.storage.set("mods", Store.mods)
end

function Store.entered(mods)
    Store.maps += 1
    for _, m in ipairs(mods) do
        local row = Store.mods[m.key] or { maps = 0, deaths = 0 }
        row.maps += 1
        row.text = m.text
        Store.mods[m.key] = row
    end
    core.storage.set("maps", Store.maps)
    save_mods()
    Store.rev += 1
end

function Store.add(rec, mods)
    table.insert(Store.deaths, 1, rec)
    while #Store.deaths > MOST_DEATHS do table.remove(Store.deaths) end
    for _, m in ipairs(mods or {}) do
        local row = Store.mods[m.key]
        if row then row.deaths += 1 end
    end
    core.storage.set("deaths", Store.deaths)
    save_mods()
    Store.rev += 1
end

function Store.remove(i)
    table.remove(Store.deaths, i)
    core.storage.set("deaths", Store.deaths)
    Store.rev += 1
end

function Store.clear()
    Store.deaths, Store.mods, Store.maps = {}, {}, 0
    for _, key in ipairs({ "deaths", "mods", "maps" }) do core.storage.set(key, nil) end
    Store.rev += 1
end

local function count(pick)
    local by, out = {}, {}
    for _, d in ipairs(Store.deaths) do
        local name = pick(d)
        if name then
            if not by[name] then
                by[name] = { name = name, n = 0 }
                out[#out + 1] = by[name]
            end
            by[name].n += 1
        end
    end
    table.sort(out, function(a, b) return a.n == b.n and a.name < b.name or a.n > b.n end)
    return out
end

local shown, shown_rev = nil, nil
function Store.patterns()
    if shown_rev == Store.rev then return shown end
    local mods = {}
    for _, row in pairs(Store.mods) do
        if row.deaths > 0 then mods[#mods + 1] = { text = row.text or "?", maps = row.maps, deaths = row.deaths, rate = row.deaths / math.max(1, row.maps) } end
    end
    table.sort(mods, function(a, b)
        if a.deaths ~= b.deaths then return a.deaths > b.deaths end
        if a.rate ~= b.rate then return a.rate > b.rate end
        return a.text < b.text
    end)
    shown = {
        killers = count(function(d) return d.killer and d.killer.name end), kinds = count(function(d) return d.kind end),
        elements = count(function(d) return d.killer and d.killer.element end), areas = count(function(d) return d.area end), mods = mods,
    }
    shown_rev = Store.rev
    return shown
end

return Store
