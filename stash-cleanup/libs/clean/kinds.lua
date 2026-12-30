local Kinds = {}

Kinds.list = {
    { id = "armour", name = "Body armours, helmets, gloves, boots", how = "gear", on = true },
    { id = "offhand", name = "Shields, foci, quivers", how = "gear", on = true },
    { id = "weapon", name = "Weapons", how = "gear", on = true },
    { id = "belt", name = "Belts", how = "gear", on = true },
    { id = "jewellery", name = "Rings and amulets", how = "gear", on = true },
    { id = "gem", name = "Gems", how = "price" },
    { id = "jewel", name = "Jewels", how = "price" },
    { id = "rune", name = "Runes and soul cores", how = "price" },
    { id = "essence", name = "Essences", how = "price" },
    { id = "flask", name = "Flasks", how = "simple" },
    { id = "charm", name = "Charms", how = "simple" },
    { id = "waystone", name = "Waystones", how = "waystone" },
    { id = "tablet", name = "Tablets", how = "price" },
}
Kinds.by_id = {}
for _, k in ipairs(Kinds.list) do Kinds.by_id[k.id] = k end

local BY_CLASS = {
    ["Body Armour"] = "armour", Helmet = "armour", Gloves = "armour", Boots = "armour",
    Shield = "offhand", Buckler = "offhand", Focus = "offhand", Quiver = "offhand",
    Belt = "belt", Ring = "jewellery", Amulet = "jewellery", Jewel = "jewel", SoulCore = "rune",
    LifeFlask = "flask", ManaFlask = "flask", UtilityFlask = "charm", Map = "waystone", TowerAugmentation = "tablet",
}

local BY_PATH = {
    { "Metadata/Items/Armours/Shields/", "offhand" }, { "Metadata/Items/Armours/Foc", "offhand" }, { "Metadata/Items/Armours/", "armour" },
    { "Metadata/Items/Quivers/", "offhand" }, { "Metadata/Items/Weapons/", "weapon" }, { "Metadata/Items/Belts/", "belt" },
    { "Metadata/Items/Rings/", "jewellery" }, { "Metadata/Items/Amulets/", "jewellery" }, { "Metadata/Items/Gem/", "gem" }, { "Metadata/Items/Gems/", "gem" },
    { "Metadata/Items/SoulCores/", "rune" }, { "Metadata/Items/Jewels/", "jewel" },
}

function Kinds.of(item)
    local class, id = tostring(item.class or ""), tostring(item.id or "")
    if class == "QuestItem" or id:find("/QuestItems/", 1, true) then return nil end
    local kind = BY_CLASS[class]
    if kind then return Kinds.by_id[kind] end
    if class:find("Gem", 1, true) then return Kinds.by_id.gem end
    for _, p in ipairs(BY_PATH) do
        if id:sub(1, #p[1]) == p[1] then return Kinds.by_id[p[2]] end
    end
    if id:sub(1, 24) == "Metadata/Items/Currency/" and id:find("Essence", 1, true) then return Kinds.by_id.essence end
    return nil
end

function Kinds.stacks(item)
    return (item.max_stack or 1) > 1 or (item.stack or 1) > 1
end

function Kinds.key(item)
    if Kinds.stacks(item) then return "stack|" .. tostring(item.id) end
    local parts = { tostring(item.id), tostring(item.unique_name or item.name), tostring(item.rarity), tostring(item.ilvl), tostring(item.quality), tostring(item.identified), tostring(item.corrupted), tostring(item.gem_level) }
    for _, m in ipairs(item.mods or {}) do parts[#parts + 1] = tostring(m.id) .. "=" .. table.concat(m.values or {}, ",") end
    return table.concat(parts, "|")
end

return Kinds
