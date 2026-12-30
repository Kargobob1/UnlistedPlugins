local Kinds = require("clean.kinds")
local Value = require("clean.value")
local kit = core.ui.kit
local Page = {}

local view = 1

local function toggle(cfg, S, name, label, tip)
    local changed, v = kit.toggle(label, cfg[name])
    if tip then kit.tooltip(tip) end
    if changed then
        cfg[name] = v
        S.save()
    end
end

local function number(cfg, S, name, label, opts)
    kit.field(label, function()
        local changed, v = kit.number(name, cfg[name], opts)
        if changed and v ~= cfg[name] then
            cfg[name] = v
            S.save()
        end
    end)
end

local function what(S, cfg)
    kit.card("What to clean", function()
        kit.grid(#Kinds.list, function(i)
            local k = Kinds.list[i]
            local changed, v = kit.toggle(k.name, cfg.kinds[k.id] == true)
            if changed then
                cfg.kinds[k.id] = v
                S.save()
            end
        end, { min = 260, gap = 4 })
    end)
end

local function limits(S, cfg)
    kit.card("How strict", function()
        number(cfg, S, "min_ex", "Keep from this price", { min = 0.1, max = 1000, step = 0.5, decimals = 1, unit = "ex" })
        kit.field("Magic and rare gear", function()
            local names = {}
            for i, p in ipairs(Value.STRICT) do names[i] = p.name end
            local changed, i = kit.dropdown("strict", names, cfg.strict)
            if changed then
                cfg.strict = i
                S.save()
            end
        end)
        number(cfg, S, "base_ilvl", "Keep normal bases from item level", { min = 1, max = 100 })
        number(cfg, S, "waystone_tier", "Sell waystones below tier", { min = 1, max = 17 })
        toggle(cfg, S, "cut_gems", "Sell cut gems without a price")
        toggle(cfg, S, "bag", "Clean the bag too")
        toggle(cfg, S, "auto", "Sell right after the check", "Without this you see the list first and press Sell yourself")
    end)
end

local function split(S)
    local sell, keep = {}, {}
    for _, r in ipairs(S.rows) do table.insert(S.will_sell(r) and sell or keep, r) end
    return sell, keep
end

local function results(S)
    local sell, keep = {}, {}
    if S.rows then sell, keep = split(S) end
    kit.card("Clean up", function()
        kit.callout(S.tone, S.text)
        if #S.missed > 0 then kit.callout("warning", "Not read: " .. table.concat(S.missed, ", ")) end
        if S.phase == "scanning" or S.phase == "selling" then
            if kit.button("Stop", { kind = "danger", icon = "x" }) then S.stop() end
        else
            if kit.button("Check", { kind = S.phase == "ready" and "secondary" or "primary", icon = "refresh-cw" }) then return S.check() end
            if S.phase == "ready" and #sell > 0 then
                kit.same_line()
                if kit.button("Sell " .. #sell .. " items", { kind = "primary", icon = "coins" }) then return S.sell() end
            end
        end
        if #S.left > 0 then
            kit.list("left", #S.left, function(i) return { title = S.left[i], icon = "x" } end, { rows = 4 })
        end
        if not S.rows then return end
        local changed, v = kit.tabs("view", { "Sell (" .. #sell .. ")", "Keep (" .. #keep .. ")" }, view)
        if changed then view = v end
        local rows = view == 1 and sell or keep
        if #rows == 0 then return end
        kit.text(view == 1 and "Click an item to keep it for good" or "Click an item to sell it", { muted = true })
        local clicked = kit.list("items" .. view, #rows, function(i)
            local r = rows[i]
            local mine = S.forced[r] and "you chose to sell it" or r.verdict.sell and view == 2 and "you keep it" or r.verdict.why
            return { title = r.stack > 1 and r.stack .. "x " .. r.name or r.name, detail = r.tab .. " · " .. mine, icon = view == 1 and "coins" or "check" }
        end, { rows = 12 })
        if clicked and rows[clicked] then S.flip(rows[clicked]) end
    end)
end

function Page.draw(S, cfg)
    kit.columns({ 1, 1 }, function(i)
        if i == 1 then
            what(S, cfg)
            limits(S, cfg)
        else
            results(S)
        end
    end)
end

return Page
