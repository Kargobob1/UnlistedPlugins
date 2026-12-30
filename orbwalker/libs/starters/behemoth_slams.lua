return [==[
local BREAKER, SUNDER, SHATTER = "armour_breaker", "new_sunder", "earthshatter"
local INFERNAL, ANCESTRAL, LEAP = "infernal_cry", "ancestral_cry", "leap_slam"
local CRIES = { INFERNAL, ANCESTRAL }

local USE_CRIES = true

local BREAKER_REACH = 17
local SLAM_REACH = 35
local CRY_REACH = 35

local MEASURE = 2
local BREAK_BOSS = 8
local BREAK_RARE = 12
local MAX_BREAKERS = 5
local WALK_IN = 1.0
local HURT = 50
local REFRESH = 4

local LEAP_FROM = 20
local LEAP_REACH = 35
local LEAP_LIFE = 60
local LEAP_EVERY = 6
local LEAP_CROWD = 5

local ADDS = 4
local PILLARS = 3
local MAX_PILLARS = 6
local PILLAR_SECONDS = 7.5

local CRY_PACK = 5
local NEARLY_DEAD = 3

local function big(enemy)
    return enemy.boss or enemy.rarity == "rare"
end

local function slams_left(enemy)
    local a, b = enemy.hits_left(SUNDER), enemy.hits_left(SHATTER)
    return a and b and math.min(a, b) or a or b
end

local function tanky(enemy)
    if not big(enemy) then return false end
    local memo = enemy.memo
    if not memo.tanky and enemy.casts(SUNDER) >= MEASURE then
        local hits = enemy.hits_left(SUNDER)
        memo.tanky = hits ~= nil and hits >= (enemy.boss and BREAK_BOSS or BREAK_RARE)
    end
    return memo.tanky == true
end

local function wants_break(enemy)
    local memo, hits = enemy.memo, enemy.casts(BREAKER)
    if enemy.broken or enemy.sundered then
        memo.breaker_base = hits
        return false
    end
    if memo.gave_up or enemy.unbreakable then return false end
    if hits - (memo.breaker_base or 0) >= MAX_BREAKERS then
        memo.gave_up = true
        return false
    end
    return true
end

local function wants_sunder(enemy)
    local memo, casts = enemy.memo, enemy.casts(SUNDER)
    if not enemy.broken then
        memo.sunder_base = nil
        return false
    end
    if enemy.sundered then
        memo.sunder_base = casts
        return enemy.sundered_left > 0 and enemy.sundered_left < REFRESH
    end
    memo.sunder_base = memo.sunder_base or casts
    return casts - memo.sunder_base < 2
end

local skills = {
    [BREAKER] = { range = BREAKER_REACH },
    [SUNDER] = { range = SLAM_REACH },
    [SHATTER] = { range = SLAM_REACH },
    [LEAP] = { range = LEAP_REACH },
}
if USE_CRIES then
    for _, id in ipairs(CRIES) do skills[id] = { range = CRY_REACH, on = "me" } end
end

local function with_cries(me, enemy, slams, pillars)
    if not USE_CRIES or enemy.distance > CRY_REACH then return slams end
    local hits = slams_left(enemy)
    local lasts = big(enemy) and not (hits and hits < NEARLY_DEAD)
    local pack = me.around(CRY_REACH) >= CRY_PACK
    local out = {}
    if (lasts or pack) and not me.buff(ANCESTRAL) and me.ready(ANCESTRAL) then out[1] = ANCESTRAL end
    local wait = pillars ~= nil and pillars < PILLARS and enemy.casts(SHATTER) > 0
    if (lasts and not wait or pack) and me.ready(INFERNAL) then out[#out + 1] = INFERNAL end
    for _, id in ipairs(slams) do out[#out + 1] = id end
    return out
end

local function should_leap(me, enemy)
    return me.walks and big(enemy) and enemy.distance >= LEAP_FROM and enemy.distance <= LEAP_REACH
        and (me.life or 100) >= LEAP_LIFE and me.has(LEAP) and me.since(LEAP) >= LEAP_EVERY
        and enemy.around() < LEAP_CROWD
end

local function next_skill(me, enemy, rot)
    if not enemy then return nil end

    if not tanky(enemy) then
        if should_leap(me, enemy) then return { LEAP, SUNDER, SHATTER } end
        return with_cries(me, enemy, { SUNDER, SHATTER })
    end

    enemy.memo.breaker_reach = BREAKER_REACH
    local pillars = enemy.recent(SHATTER, PILLAR_SECONDS, CRIES)
    local slam
    if enemy.around() >= ADDS then
        slam = SUNDER
    elseif USE_CRIES and me.has(INFERNAL) then
        slam = pillars >= MAX_PILLARS and SUNDER or SHATTER
    else
        slam = rot.best(SHATTER, SUNDER)
    end
    local slams = { slam, slam == SHATTER and SUNDER or SHATTER }

    if USE_CRIES and pillars >= PILLARS and enemy.distance <= CRY_REACH and me.ready(INFERNAL) then return { INFERNAL, slams[1], slams[2] } end
    local hits = slams_left(enemy)
    if hits and hits < NEARLY_DEAD then return slams end

    if wants_break(enemy) then
        local far = enemy.distance > BREAKER_REACH
        if not far then return { BREAKER, SUNDER, SHATTER } end
        if should_leap(me, enemy) then return { LEAP, SUNDER, SHATTER } end
        local hurt = me.life ~= nil and me.life < HURT
        if me.walks and not hurt then
            rot.stay(BREAKER_REACH)
            enemy.memo.walk_from = enemy.memo.walk_from or rot.now
            if rot.now - enemy.memo.walk_from <= WALK_IN then return BREAKER end
        end
        return with_cries(me, enemy, { SUNDER, SHATTER })
    end
    if wants_sunder(enemy) then return { SUNDER, SHATTER } end
    return with_cries(me, enemy, slams, slam == SHATTER and pillars or nil)
end

return {
    name = "Behemoth slams",
    about = "Sunder on everything. Warcries for packs, rares and bosses. Armour Breaker and Earthshatter for what takes many slams.",
    author = "Kargobob1",
    skills = skills,
    next = next_skill,
}
]==]
