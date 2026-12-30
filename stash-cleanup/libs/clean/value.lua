local Value = {}

local MAX_AGE_S = 24 * 3600

local MODS = {
    { "to level of all", 4 }, { "to spirit", 3 }, { "increased spirit", 3 }, { "increased movement speed", 3 }, { "damage as extra", 3 },
    { "increased physical damage", 3 }, { "increased rarity of items", 2.5 }, { "increased attack speed", 2.5 }, { "increased cast speed", 2.5 },
    { "to maximum life", 2 }, { "increased maximum life", 2 }, { "energy shield", 2 }, { "to all elemental resistances", 2 }, { "to chaos resistance", 2 },
    { "critical", 2 }, { "adds %d+.* damage", 2 }, { "increased [%a ]*damage", 2 }, { "projectile", 2 }, { "to maximum.*resistance", 3 },
    { "resistance", 1.5 }, { "to all attributes", 1.5 }, { "to strength", 1 }, { "to dexterity", 1 }, { "to intelligence", 1 },
    { "to accuracy", 1 }, { "increased armour", 1 }, { "increased evasion", 1 }, { "to armour", 0.7 }, { "to evasion", 0.7 }, { "mana", 0.7 },
}

Value.STRICT = { { name = "Careful: keep anything half decent", keep = 2.5 }, { name = "Normal", keep = 4 }, { name = "Strict: keep only good items", keep = 6 } }

local function text_of(mod)
    local t = mod.text
    if type(t) == "table" then t = table.concat(t, " / ") end
    return type(t) == "string" and t:lower() or nil
end

local function tier_share(d)
    if not d or not d.tier or d.tier <= 0 or not d.tier_count or d.tier_count <= 1 then return 1 end
    local q = (d.tier_count - d.tier) / (d.tier_count - 1)
    return q >= 0.8 and 1 or q >= 0.6 and 0.6 or q >= 0.4 and 0.3 or 0
end

function Value.rate(item)
    if item.mods_complete == false or type(item.mods) ~= "table" then return nil end
    local ok, details = pcall(core.inventory.get_mod_details, item)
    details = ok and type(details) == "table" and details or {}
    local points = 0
    for i, mod in ipairs(item.mods) do
        if not mod.implicit and not mod.enchant and (mod.kind == "prefix" or mod.kind == "suffix") then
            local text = text_of(mod)
            if not text then return nil end
            local d = details[i]
            if d and d.id ~= mod.id then d = nil end
            for _, m in ipairs(MODS) do
                if text:find(m[1]) then
                    points += m[2] * tier_share(d)
                    break
                end
            end
        end
    end
    return points
end

function Value.price(item)
    local p, why = core.economy.get_price(item)
    if not p then return nil, why end
    if p.fetched and os.time() - p.fetched > MAX_AGE_S then return nil, "price is too old" end
    local ex = p.exalted
    if not ex then
        local rate = core.economy.get_status().exalted_chaos
        if not rate or rate <= 0 then return nil, "no exalted rate" end
        ex = p.chaos / rate
    end
    return ex * (item.stack or 1)
end

function Value.ready()
    local st = core.economy.get_status()
    if not st.started or (st.prices or 0) == 0 then
        core.economy.get_price("Metadata/Items/Currency/CurrencyModValues")
        return false, "Loading prices"
    end
    local mine = core.economy.get_character_league()
    if mine and st.league and mine:lower() ~= st.league:lower() then return false, "The prices are for " .. st.league .. ", your character plays in " .. mine end
    return true
end

local function socket_count(item)
    local s = item.sockets
    return type(s) == "number" and s or type(s) == "table" and #s or 0
end

local function worth(ex)
    return ex >= 10 and string.format("%.0f ex", ex) or string.format("%.2f ex", ex)
end

function Value.judge(item, kind, cfg)
    if item.locked_in_place then return { sell = false, why = "locked in place", fixed = true } end
    if item.bound_to_character or item.bound_to_account then return { sell = false, why = "bound to you" } end
    if item.rarity == nil and kind.how == "gear" then return { sell = false, why = "could not be read", fixed = true } end
    if item.identified == false then return { sell = false, why = "unidentified" } end
    if item.mirrored then return { sell = false, why = "mirrored" } end

    local rare = item.rarity == "magic" or item.rarity == "rare"
    local ex, why
    if not (kind.how == "gear" and rare) then ex, why = Value.price(item) end
    if ex and ex >= cfg.min_ex then return { sell = false, why = "worth " .. worth(ex), ex = ex } end

    if item.rarity == "unique" or kind.how == "price" then
        if ex then return { sell = true, why = worth(ex), ex = ex } end
        if kind.id == "gem" and cfg.cut_gems and why == "no_price" and not tostring(item.class):find("Uncut", 1, true) then return { sell = true, why = "cut gem without a price" } end
        return { sell = false, why = why == "no_price" and "no market price" or tostring(why) }
    end
    if not ex and why and why ~= "no_price" then return { sell = false, why = tostring(why) } end
    if kind.how == "simple" then return { sell = true, why = "no market value", ex = ex } end
    if kind.how == "waystone" then
        if not item.tier then return { sell = false, why = "tier unknown" } end
        return { sell = item.tier < cfg.waystone_tier, why = "tier " .. item.tier, ex = ex }
    end

    if (item.quality or 0) > 20 or socket_count(item) >= 3 then return { sell = false, why = "exceptional base" } end
    if item.fractured then return { sell = false, why = "fractured" } end
    if not rare then
        local high = (item.ilvl or 100) >= cfg.base_ilvl
        return { sell = not high, why = high and "base with item level " .. tostring(item.ilvl) or "plain base", ex = ex }
    end
    local points = Value.rate(item)
    if not points then return { sell = false, why = "mods could not be read" } end
    local need = (Value.STRICT[cfg.strict] or Value.STRICT[2]).keep
    return { sell = points < need, why = string.format("mods %.1f of %.1f points", points, need), points = points }
end

return Value
