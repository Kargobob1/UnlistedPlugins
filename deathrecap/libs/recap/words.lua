local Words = {}

local ELEMENTS = {
    { "fire", { "fire", "flame", "burn", "lava", "molten", "ignit", "magma", "inferno", "ember", "scorch" } },
    { "cold", { "cold", "frost", "glacial", "freez", "frozen", "chill", "icicle", "snow", "%f[%a]ice" } },
    { "lightning", { "lightning", "shock", "storm", "spark", "thunder", "electr" } },
    { "chaos", { "chaos", "poison", "caustic", "toxic", "venom" } },
    { "physical", { "bleed", "physical", "corrupted blood" } },
}
local TAIL = { Main = true, Left = true, Right = true, Inner = true, Outer = true, Player = true, Projectile = true, Trigger = true, Triggered = true }

function Words.number(n)
    local s = tostring(math.floor(math.abs(n) + 0.5))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return (n < 0 and "-" or "") .. out
end

function Words.seconds(ms)
    return string.format("%.1f s", math.max(0, ms) / 1000)
end

function Words.plain(text)
    local out = tostring(text or ""):gsub("%[[^%[%]|]*|([^%[%]]*)%]", "%1"):gsub("%[([^%[%]]*)%]", "%1"):gsub("%s+", " ")
    return out
end

function Words.skill(id)
    if type(id) ~= "string" or id == "" then return nil end
    local s = id:gsub("^EmptyAction", ""):gsub("^%u%u+(%u%l)", "%1"):gsub("_", " ")
    s = s:gsub("(%l)(%u)", "%1 %2"):gsub("(%a)(%d)", "%1 %2"):gsub("(%d)(%a)", "%1 %2"):gsub("(%u)(%u%l)", "%1 %2")
    local list = {}
    for w in s:gmatch("%S+") do list[#list + 1] = w end
    while #list > 1 and (TAIL[list[#list]] or tonumber(list[#list])) do list[#list] = nil end
    while #list > 4 do table.remove(list, 1) end
    if #list == 0 then return nil end
    list[1] = list[1]:gsub("^%l", string.upper)
    return table.concat(list, " ")
end

function Words.element(...)
    for _, text in ipairs({ ... }) do
        local t = (type(text) == "string" and text or ""):gsub("(%l)(%u)", "%1 %2"):lower()
        for _, e in ipairs(ELEMENTS) do
            for _, word in ipairs(e[2]) do
                if t:find(word) then return e[1] end
            end
        end
    end
    return nil
end

function Words.ago(epoch, now)
    local s = math.max(0, now - (epoch or now))
    if s < 60 then return "just now" end
    if s < 3600 then return math.floor(s / 60) .. " min ago" end
    if s < 86400 then return math.floor(s / 3600) .. " h ago" end
    local d = math.floor(s / 86400)
    return d == 1 and "yesterday" or d .. " days ago"
end

return Words
