local Shape = {}

function Shape.depth(d, x, y)
    local dx, dy = x - d.x, y - d.y
    local shape = d.shape
    if shape == "circle" then return d.radius - math.sqrt(dx * dx + dy * dy) end
    if shape == "ring" then
        local r = math.sqrt(dx * dx + dy * dy)
        return math.min(d.radius - r, r - (d.inner_radius or 0))
    end
    if shape == "outside" then return math.sqrt(dx * dx + dy * dy) - d.radius end
    if shape == "gap" then return math.abs(dx * d.dir.y - dy * d.dir.x) - d.half_width end
    local along, side = dx * d.dir.x + dy * d.dir.y, math.abs(dx * d.dir.y - dy * d.dir.x)
    if shape == "sector" then
        local r = math.sqrt(dx * dx + dy * dy)
        local off = math.rad(d.arc) / 2 - math.atan2(side, along)
        local flank = off >= math.pi / 2 and r or off <= -math.pi / 2 and -r or r * math.sin(off)
        local depth = math.min(d.radius - r, flank)
        if d.inner_radius and d.inner_radius > 0 then depth = math.min(depth, r - d.inner_radius) end
        return depth
    end
    return math.min((d.half_width or d.radius) - side, along, d.length - along)
end

function Shape.known(r)
    local s = r.shape
    if s == "circle" or s == "ring" or s == "outside" then return r.radius ~= nil end
    if not r.dir then return false end
    if s == "gap" then return r.half_width ~= nil end
    if s == "sector" then return r.radius ~= nil and r.arc ~= nil end
    if s == "rectangle" or s == "capsule" then return r.length ~= nil and (r.half_width or r.radius) ~= nil end
    return false
end

return Shape
