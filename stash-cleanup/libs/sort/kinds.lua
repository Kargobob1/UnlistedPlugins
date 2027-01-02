local Kinds = {}

Kinds.list = {
    { id = "currency", name = "Currency", color = { 245, 196, 81 }, words = { "currenc", "^curr?$", "hrung" }, affinity = "CurrencyItems", special = { "currency" }, near = { "essence", "omen", "breach" } },
    { id = "essence", name = "Essences", color = { 56, 225, 214 }, words = { "essen" }, affinity = "Essences", special = { "essence", "currency" }, near = { "currency", "omen" } },
    { id = "omen", name = "Omens", color = { 214, 120, 255 }, words = { "omen", "ritual" }, affinity = "RitualItems", special = { "ritual", "currency" }, near = { "currency", "essence", "breach" } },
    { id = "breach", name = "Breach", color = { 168, 105, 255 }, words = { "breach", "splinter", "catalyst" }, affinity = "BreachItems", special = { "breach", "currency", "fragment" }, near = { "delirium", "abyss", "expedition", "currency", "essence", "omen" } },
    { id = "delirium", name = "Delirium", color = { 150, 168, 190 }, words = { "deliri", "emotion" }, affinity = "DeliriumItems", special = { "delirium", "currency" }, near = { "breach", "abyss", "expedition", "currency", "essence", "omen" } },
    { id = "abyss", name = "Abyss", color = { 92, 214, 128 }, words = { "abyss" }, affinity = "AbyssItems", special = { "abyss", "currency" }, near = { "breach", "delirium", "expedition", "currency", "essence", "omen" } },
    { id = "expedition", name = "Expedition", color = { 120, 190, 235 }, words = { "expedi", "verisium", "logbook" }, affinity = "ExpeditionItems", special = { "expedition", "currency", "fragment" }, near = { "breach", "delirium", "abyss", "currency", "essence", "omen" } },
    { id = "rune", name = "Runes", color = { 92, 158, 255 }, words = { "rune", "soul", "augment", "idol", "socket" }, affinity = "Socketables", special = { "socket", "rune", "augment" }, near = { "gem", "jewel", "currency" } },
    { id = "gem", name = "Gems", color = { 61, 214, 140 }, words = { "gem" }, affinity = "Gems", special = { "gem" }, near = { "rune", "jewel" } },
    { id = "jewel", name = "Jewels", color = { 255, 98, 190 }, words = { "jewels?%f[%A]", "juwel" }, near = { "jewellery", "gem", "rune" } },
    { id = "flask", name = "Flasks/Charms", color = { 255, 98, 110 }, words = { "flask", "charm" }, affinity = "Flasks", special = { "flask" }, near = { "belt", "jewellery", "gem" } },
    { id = "waystone", name = "Waystones", color = { 255, 168, 92 }, words = { "waystone", "map" }, affinity = "Maps", special = { "map" }, own_uniques = true, near = { "tablet", "fragment" } },
    { id = "tablet", name = "Tablets", color = { 255, 132, 62 }, words = { "tablet", "precursor", "map" }, special = { "fragment" }, own_uniques = true, near = { "waystone", "fragment" } },
    { id = "fragment", name = "Fragments", color = { 232, 92, 72 }, words = { "fragment", "barya", "keys?%f[%A]", "ultimatum" }, affinity = "Fragments", special = { "fragment" }, near = { "tablet", "waystone" } },
    { id = "relic", name = "Relics", color = { 205, 178, 130 }, words = { "relic" }, affinity = "Relics", special = { "relic" }, near = { "fragment" } },
    { id = "unique", name = "Uniques", color = { 214, 122, 60 }, words = { "uniq" }, affinity = "UniqueItems", special = { "unique" }, near = {} },
    { id = "weapon", name = "Weapons", color = { 226, 92, 92 }, words = { "weapon", "waffe", "sword", "mace", "bows?%f[%A]" }, near = { "offhand", "armour" } },
    { id = "offhand", name = "Shields", color = { 110, 142, 214 }, words = { "shield", "foci", "focus", "quiver", "off.?hand" }, near = { "armour", "weapon" } },
    { id = "armour", name = "Armour", color = { 128, 158, 196 }, words = { "armou?r", "r.+stung", "glove", "boots", "helm", "body" }, near = { "offhand", "weapon" } },
    { id = "jewellery", name = "Rings/Amulets", color = { 250, 214, 120 }, words = { "%f[%a]rings?%f[%A]", "amulet", "jewell", "accessor", "schmuck" }, near = { "belt", "jewel" } },
    { id = "belt", name = "Belts", color = { 176, 132, 92 }, words = { "belt" }, near = { "jewellery", "armour" } },
    { id = "other", name = "Mixed", color = { 120, 130, 152 }, words = { "mixed", "misc", "stuff", "dump", "sonst", "%f[%a]rest%f[%A]" }, near = {} },
}
Kinds.by_id = {}
for i, k in ipairs(Kinds.list) do
    k.order = i
    Kinds.by_id[k.id] = k
end

local BY_CLASS = {
    Map = "waystone", TowerAugmentation = "tablet", SoulCore = "rune", Jewel = "jewel", Belt = "belt", Ring = "jewellery", Amulet = "jewellery",
    LifeFlask = "flask", ManaFlask = "flask", UtilityFlask = "flask", Omen = "omen", BrequelFruit = "breach", Relic = "relic",
    MapFragment = "fragment", VaultKey = "fragment", ItemisedSanctum = "fragment", UltimatumKey = "fragment",
    Shield = "offhand", Buckler = "offhand", CrestShield = "offhand", Focus = "offhand", Quiver = "offhand",
    ["Body Armour"] = "armour", Helmet = "armour", Gloves = "armour", Boots = "armour",
}
local BY_PATH = {
    { "/Currency/[%a]*Essence", "essence" }, { "/Currency/DistilledEmotion", "delirium" }, { "/Currency/Abyssal", "abyss" }, { "/Currency/CurrencyVerisium", "expedition" }, { "/Expedition/", "expedition" },
    { "/Currency/CurrencyBreach", "breach" }, { "/Currency/CurrencyJewelleryQuality", "breach" }, { "/Brequel/", "breach" }, { "/Currency/", "currency" },
    { "/Gems?/", "gem" }, { "/SoulCores/", "rune" }, { "/Maps/", "waystone" }, { "/TowerAugment/", "tablet" }, { "/MapFragments/", "fragment" }, { "/Relics/", "relic" },
    { "/Jewels/", "jewel" }, { "/Flasks/", "flask" }, { "/Armours/Shields/", "offhand" }, { "/Armours/Foc", "offhand" }, { "/Quivers/", "offhand" }, { "/Armours/", "armour" },
    { "/Weapons/", "weapon" }, { "/Belts/", "belt" }, { "/Rings/", "jewellery" }, { "/Amulets/", "jewellery" },
}
function Kinds.of(item)
    local class, id = tostring(item.class or ""), tostring(item.id or "")
    if item.locked_in_place or class == "QuestItem" or id:find("/QuestItems/", 1, true) then return nil end
    local kind = class ~= "Omen" and id:find("/Expedition/", 1, true) and "expedition" or BY_CLASS[class] or class:find("Gem", 1, true) and "gem" or nil
    if not kind then
        for _, p in ipairs(BY_PATH) do
            if id:find(p[1]) then
                kind = p[2]
                break
            end
        end
    end
    kind = kind or "other"
    return kind, item.rarity == "unique"
end

function Kinds.key(item)
    local parts = { tostring(item.id), tostring(item.stack or 1), tostring(item.unique_name), tostring(item.rarity), tostring(item.ilvl), tostring(item.quality), tostring(item.identified), tostring(item.corrupted), tostring(item.gem_level) }
    for _, m in ipairs(item.mods or {}) do parts[#parts + 1] = tostring(m.id) .. "=" .. table.concat(m.values or {}, ",") end
    return table.concat(parts, "|")
end

local RARITY = { unique = 1, rare = 2, magic = 3, normal = 4 }

function Kinds.row(item)
    local kind, unique = Kinds.of(item)
    local id = tostring(item.id)
    return {
        item_id = item.item_id, id = id, slot_id = item.rarity == "unique" and id .. "#unique" or id, key = Kinds.key(item), kind = kind, unique = unique, x = item.x, y = item.y, w = item.w or 1, h = item.h or 1,
        stack = item.stack or 1, max = item.max_stack or 1, class = tostring(item.class), name = tostring(item.unique_name or item.name or id),
        rank = RARITY[item.rarity] or 5, level = item.tier or item.ilvl or 0, sort_id = (id:gsub("%d+", function(d) return string.format("%04d", 9999 - math.min(9999, tonumber(d) or 0)) end)),
    }
end

function Kinds.named(name, id)
    name = name:lower()
    for _, w in ipairs(Kinds.by_id[id].words) do if name:find(w) then return true end end
    return false
end

return Kinds
