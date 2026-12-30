local Mods = {}

local SKIP = { "shrine", "hidden", "drop", "rarity", "experience" }
local DANGEROUS = {
    "damage_to_gain_as", "map_monsters_damage_", "monsters_critical_strike", "elemental_weakness", "enfeeble", "temporal_chains", "vulnerability",
    "player_maximum_resist", "players?_resist", "map_ground_", "base_ground_", "monsters_attack_speed", "monsters_cast_speed", "monsters_movement_speed",
    "attack_cast_and_movement", "recovery", "no_regeneration", "regeneration_rate", "flask", "additional_projectiles", "monsters_area_of_effect",
    "chance_to_poison", "chance_to_inflict_bleeding", "ailment_chance", "penetrat", "stun_multiplier", "armour_break", "player_cooldown", "monsters_additional_projectile",
}

local function has(id, list)
    for _, part in ipairs(list) do
        if id:find(part) then return true end
    end
    return false
end

function Mods.dangerous(stats)
    for _, id in ipairs(stats or {}) do
        if type(id) == "string" and not has(id, SKIP) and has(id, DANGEROUS) then return id end
    end
    return nil
end

function Mods.pick(rows)
    local out, seen = {}, {}
    for _, row in ipairs(rows or {}) do
        local key = type(row) == "table" and Mods.dangerous(row.stats)
        if key and not seen[key] and type(row.text) == "string" and row.text ~= "" then
            seen[key] = true
            out[#out + 1] = { key = key, text = (row.text:gsub("%s*\n%s*", ", ")) }
        end
    end
    return out
end

return Mods
