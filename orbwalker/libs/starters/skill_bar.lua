return [==[
local SKIP = { "HasReservation", "Persistent", "Herald", "Triggered", "Travel", "Movement", "Blink", "Guard" }
local PACK = 4
local LASTING = 5

local function wanted(skill, me, enemy)
    for _, kind in ipairs(SKIP) do
        if skill.is[kind] then return false end
    end
    if skill.corpse then return false end
    local big = enemy.rarity == "rare" or enemy.boss
    if skill.is.Warcry or (skill.is.Buff and not skill.is.Hit) then
        return (big or me.around(30) >= PACK) and not me.buff(skill.id) and me.since(skill.id) >= LASTING
    end
    if skill.is.Mark or skill.is.AppliesCurse then return big and me.since(skill.id) >= LASTING end
    if skill.is.SummonsTotem or skill.is.Orb or skill.is.Limit and not skill.is.Melee then return me.since(skill.id) >= LASTING end
    return true
end

return {
    name = "My skill bar",
    about = "For every character: plays the skills on your bar in their order.",
    author = "ExOrb",
    skills = "bar",
    next = function(me, enemy, rot)
        local list = {}
        for _, skill in ipairs(me.bar()) do
            if wanted(skill, me, enemy) then list[#list + 1] = skill.id end
        end
        return list
    end,
}
]==]
