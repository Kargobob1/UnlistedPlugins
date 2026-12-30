local Pen = {}
Pen.__index = Pen

local cache, kept = {}, 0

function Pen.alpha(c, a)
    return { c[1], c[2], c[3], math.floor(math.clamp(a, 0, 255)) }
end

function Pen.new(p, x, y, k, o)
    o = o or {}
    return setmetatable({ p = p, x = x, y = y, k = k, fade = o.fade or 1, dry = o.dry == true }, Pen)
end

function Pen:tint(c)
    if self.fade >= 1 then return c end
    return Pen.alpha(c, (c[4] or 255) * self.fade)
end

function Pen:rect(x, y, w, h, o)
    if self.dry then return end
    local k = self.k
    local q = { vertical = o.vertical, rounding = (o.rounding or 0) * k }
    if o.color then q.color = self:tint(o.color) end
    if o.gradient then q.gradient = { self:tint(o.gradient[1]), self:tint(o.gradient[2]) } end
    if o.border then q.border, q.border_width = self:tint(o.border), math.max(1, (o.border_width or 1) * k) end
    self.p:rect(self.x + x * k, self.y + y * k, w * k, h * k, q)
end

function Pen:glass(x, y, w, h, rounding, ink)
    if self.dry then return end
    local k = self.k
    self.p:glass(self.x + x * k, self.y + y * k, w * k, h * k, { rounding = rounding * k, ink = ink * self.fade })
end

function Pen:glow(x, y, w, h, color, size, rounding)
    if self.dry then return end
    local k = self.k
    self.p:glow(self.x + x * k, self.y + y * k, w * k, h * k, { color = self:tint(color), size = size * k, rounding = rounding * k })
end

function Pen:circle(x, y, r, o)
    if self.dry then return end
    local k, q = self.k, {}
    if o.color then q.color = self:tint(o.color) end
    if o.edge then q.edge = self:tint(o.edge) end
    if o.border then q.border, q.border_width = self:tint(o.border), math.max(1, (o.border_width or 1) * k) end
    self.p:circle(self.x + x * k, self.y + y * k, r * k, q)
end

function Pen:line(x0, y0, x1, y1, thickness, color)
    if self.dry then return end
    local k = self.k
    self.p:line(self.x + x0 * k, self.y + y0 * k, self.x + x1 * k, self.y + y1 * k, { thickness = math.max(1, thickness * k), color = self:tint(color) })
end

function Pen:poly(points, thickness, color)
    if self.dry or #points < 2 then return end
    local k, out = self.k, {}
    for i, q in ipairs(points) do out[i] = { self.x + q[1] * k, self.y + q[2] * k } end
    self.p:polyline(out, { thickness = thickness * k, color = self:tint(color) })
end

function Pen:text(x, y, text, size, color, o)
    if self.dry then return end
    local k = self.k
    self.p:text(self.x + x * k, self.y + y * k, text, { size = size * k, color = self:tint(color), font = o and o.font, align = o and o.align })
end

function Pen:icon(x, y, name, size, color)
    if self.dry then return end
    local k = self.k
    self.p:icon(self.x + x * k, self.y + y * k, name, { size = size * k, color = self:tint(color) })
end

local function keep(id, value)
    if kept > 2000 then cache, kept = {}, 0 end
    cache[id] = value
    kept += 1
    return value
end

function Pen:width(text, size, font)
    local id = "w" .. self.k .. "|" .. size .. (font or "") .. "|" .. text
    return cache[id] or keep(id, (self.p:measure(text, { size = size * self.k, font = font })) / self.k)
end

local function cut(text, n)
    return text:sub(1, utf8.offset(text, n + 1) - 1)
end

function Pen:fit(text, limit, size, font)
    if self:width(text, size, font) <= limit then return text end
    local id = "f" .. self.k .. "|" .. size .. (font or "") .. "|" .. limit .. "|" .. text
    if cache[id] then return cache[id] end
    local low, high = 0, utf8.len(text) or 0
    if high == 0 then return text end
    while low < high do
        local mid = math.ceil((low + high) / 2)
        if (self.p:measure(cut(text, mid) .. "…", { size = size * self.k, font = font })) / self.k <= limit then low = mid else high = mid - 1 end
    end
    return keep(id, (cut(text, low):gsub("%s+$", "")) .. "…")
end

function Pen:wrap(text, limit, size, most, font)
    local id = "r" .. self.k .. "|" .. size .. (font or "") .. "|" .. limit .. "|" .. most .. "|" .. text
    if cache[id] then return cache[id] end
    local lines, line = {}, ""
    local words = {}
    for w in text:gmatch("%S+") do words[#words + 1] = w end
    for i, w in ipairs(words) do
        local try = line == "" and w or line .. " " .. w
        if line ~= "" and self:width(try, size, font) > limit then
            if #lines == most - 1 then
                lines[most] = self:fit(line .. " " .. table.concat(words, " ", i), limit, size, font)
                return keep(id, lines)
            end
            lines[#lines + 1] = line
            line = w
        else
            line = try
        end
    end
    lines[#lines + 1] = self:fit(line, limit, size, font)
    return keep(id, lines)
end

return Pen
