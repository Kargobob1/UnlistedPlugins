local PLACE, TIME, TURN = 1, 0.1, 0.99

local function same(a, b)
    return a.kind == b.kind and a.shape == b.shape and math.abs(a.x - b.x) <= PLACE and math.abs(a.y - b.y) <= PLACE
        and (a.hits_in == nil) == (b.hits_in == nil) and math.abs((a.hits_in or 0) - (b.hits_in or 0)) <= TIME and (a.active == true) == (b.active == true)
        and (not a.dir or not b.dir or a.dir.x * b.dir.x + a.dir.y * b.dir.y >= TURN)
        and math.abs((a.radius or 0) - (b.radius or 0)) <= PLACE and math.abs((a.inner_radius or 0) - (b.inner_radius or 0)) <= PLACE
end

return function(rows)
    local out, by = {}, {}
    for _, r in ipairs(rows) do
        local twin = false
        if r.skill and r.kind ~= "projectile" and r.kind ~= "ground" and r.kind ~= "delayed" then
            local list = by[r.skill]
            if not list then
                by[r.skill] = { r }
            else
                for _, o in ipairs(list) do if same(o, r) then twin = true break end end
                if not twin then list[#list + 1] = r end
            end
        end
        if not twin then out[#out + 1] = r end
    end
    return out
end
