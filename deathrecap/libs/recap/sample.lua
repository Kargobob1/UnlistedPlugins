local line = {}
do
    local shape = { { -5000, 1980, 420 }, { -3600, 1980, 420 }, { -3500, 1980, 160 }, { -2600, 1980, 200 }, { -2500, 1500, 0 }, { -1500, 1560, 0 }, { -1400, 1190, 0 }, { -500, 1260, 0 }, { -400, 1260, 0 }, { -100, 1230, 0 }, { 0, 0, 0 } }
    for i, a in ipairs(shape) do
        local b = shape[i + 1]
        line[#line + 1] = a
        if b then
            for t = a[1] + 100, b[1] - 100, 100 do
                local f = (t - a[1]) / (b[1] - a[1])
                line[#line + 1] = { t, math.floor(a[2] + (b[2] - a[2]) * f), math.floor(a[3] + (b[3] - a[3]) * f) }
            end
        end
    end
end
return {
    example = true, kind = "burst", pool = 2400, near = 6, fell = 3500, warning = 900, area = "Example Map", area_level = 74, level = 72, line = line,
    killer = { name = "Example Boss", skill = "Magma Slam", kind = "slam", rarity = "unique", sure = true, element = "fire" },
    big = { loss = 1230, at = 0 },
    hits = { { at = 0, loss = 1230, name = "Example Boss" }, { at = -2500, loss = 680, name = "Example Boss" }, { at = -1400, loss = 370, name = "Burning Ground" } },
    sources = { { name = "Example Boss", skill = "Magma Slam", kind = "slam", rarity = "unique", loss = 1910, share = 75 }, { name = "Burning Ground", kind = "ground", loss = 370, share = 15 }, { name = "Example Archer", kind = "projectile", rarity = "rare", loss = 260, share = 10 } },
    tips = {
        { icon = "shield", text = "This looks like fire damage, and your fire resistance was 48%. The usual cap is 75%." },
        { icon = "flask-conical", text = "Your life flask was ready below half life for 0.9 s and was not used." },
        { icon = "zap", text = "The attack could be seen 0.9 s before it landed. That is enough time for a dodge roll." },
    },
    debuffs = { "Ignited" },
}
