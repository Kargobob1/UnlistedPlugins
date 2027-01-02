local Kinds = require("clean.kinds")
local Page = require("clean.page")
local Scan = require("clean.scan")
local Seller = require("clean.seller")
local Value = require("clean.value")
local Board = require("sort.page")
local Tidy = require("sort.tidy")

local LEASE = { priority = 10, ttl_ms = 3000, reason = "ExStash is selling" }

local cfg = { kinds = {}, min_ex = 1, strict = 2, base_ilvl = 80, waystone_tier = 5, cut_gems = false, bag = false, auto = false, delay = 200 }
for _, k in ipairs(Kinds.list) do cfg.kinds[k.id] = k.on == true end
local saved = core.storage.get("config")
if type(saved) == "table" then
    for name, default in pairs(cfg) do
        if type(saved[name]) == type(default) then
            if type(default) == "table" then for k, v in pairs(saved[name]) do default[k] = v == true end else cfg[name] = saved[name] end
        end
    end
end
local protected = core.storage.get("protected")
if type(protected) ~= "table" then protected = {} end
local rest = core.storage.get("rest")
if type(rest) ~= "table" then rest = {} end

local T = Tidy.new()

local S = { phase = "idle", text = "Choose what to clean, then press Check", tone = "info", rows = nil, missed = {}, left = {}, forced = {} }
local scan, seller = nil, nil
local opened_at, open_since = nil, nil

local function finish(phase, tone, text)
    if S.phase == "scanning" or S.phase == "selling" then core.actor.release() end
    scan, seller, opened_at, open_since = nil, nil, nil, nil
    S.phase, S.tone, S.text = phase, tone, text
    core.log("ExStash: " .. text)
end

function S.will_sell(row)
    if row.verdict.fixed then return false end
    if protected[row.key] then return false end
    return S.forced[row] == true or row.verdict.sell
end

function S.flip(row)
    if row.verdict.fixed or S.phase == "selling" then return end
    if S.will_sell(row) then
        S.forced[row] = nil
        protected[row.key] = row.name
    else
        protected[row.key] = nil
        if not row.verdict.sell then S.forced[row] = true end
    end
    core.storage.set("protected", protected)
end

function S.save()
    core.storage.set("config", cfg)
    if S.phase == "ready" then
        S.rows, S.phase, S.tone, S.text = nil, "idle", "info", "Settings changed, press Check again"
    end
end

function S.check()
    if S.phase == "scanning" or S.phase == "selling" then return end
    if T.job then
        S.tone, S.text = "warning", "Your stash is being tidied up, wait until that is done"
        return
    end
    local any_kind = false
    for _, on in pairs(cfg.kinds) do any_kind = any_kind or on end
    S.rows, S.left, S.missed, S.forced = nil, {}, {}, {}
    if not any_kind then return finish("idle", "warning", "Choose at least one kind of item") end
    scan = Scan.start(cfg, core.get_update_time(), rest, T.locks)
    S.phase, S.tone, S.text = "scanning", "info", "Starting"
end

function S.sell()
    if S.phase ~= "ready" or T.job then return end
    local rows = {}
    for _, r in ipairs(S.rows) do if S.will_sell(r) then rows[#rows + 1] = r end end
    if #rows == 0 then return end
    local job, why = Seller.start(rows, core.get_update_time(), T.locks)
    if not job then
        S.tone, S.text = "warning", tostring(why)
        return
    end
    seller, S.phase, S.tone, S.text = job, "selling", "info", "Starting"
end

local function keep_rest()
    local n
    rest, n = Seller.rest(seller)
    core.storage.set("rest", rest)
    return n
end

local function report(why)
    local got = seller.gold and core.town.get_gold()
    local text = "Sold " .. seller.sold .. " of " .. seller.planned .. " items"
    if got and got > seller.gold then text ..= " for " .. (got - seller.gold) .. " gold" end
    S.left = seller.left
    S.rows = nil
    local n = keep_rest()
    if n > 0 then text ..= ". " .. n .. " items from the list are still in your bag, the next check includes them" end
    if why then text = why .. ". " .. text end
    finish("idle", (why or #S.left > 0) and "warning" or "success", text)
end

function S.stop(why)
    why = why or "Stopped"
    if S.phase == "selling" then report(why) elseif S.phase == "scanning" then finish("idle", "warning", why) end
end

local function open_stash(now)
    open_since = open_since or now
    if now - open_since > 20000 then return "The stash does not open" end
    if core.game_ui.is_open("stash") ~= true and (not opened_at or now - opened_at > 1500) then
        opened_at = now
        local ok, why = core.stash.open("stash")
        if not ok and why == "no_stash_nearby" then return "No stash nearby" end
    end
    return nil
end

local function scanning(now)
    local ok, why = Value.ready()
    if not ok then
        S.text = why
        if now - scan.at > 60000 or not why:find("^Loading") then S.stop(why) end
        return
    end
    local what, text = Scan.step(scan, now)
    if what == "open" then
        local failed = open_stash(now)
        if failed then return S.stop(failed) end
    end
    S.text = text or S.text
    if what ~= "done" then return end
    local rows, n = scan.items, 0
    table.sort(rows, function(a, b)
        local x, y = a.verdict.ex or a.verdict.points or 0, b.verdict.ex or b.verdict.points or 0
        if x ~= y then return x > y end
        if a.name ~= b.name then return a.name < b.name end
        return (a.item_id or 0) < (b.item_id or 0)
    end)
    for name in pairs(scan.missed) do S.missed[#S.missed + 1] = name end
    S.rows = rows
    for _, r in ipairs(rows) do if S.will_sell(r) then n += 1 end end
    finish("ready", "info", #rows .. " items checked, " .. n .. " to sell")
    if cfg.auto and n > 0 then S.sell() end
end

function on_tick(stage)
    local now = core.get_update_time()
    if stage ~= core.stage.IN_GAME then
        if stage ~= core.stage.ESCAPE_MENU then
            S.stop("Left the game")
            T.abort("Left the game")
        end
        return
    end
    if not scan and not seller then
        if T.job and S.phase == "ready" then S.rows, S.phase, S.tone, S.text = nil, "idle", "info", "Your stash was tidied up, press Check again" end
        return T.tick(now)
    end
    if core.input.get_state().paused then return S.stop("Stopped by the panic key") end
    local claim, why = core.actor.claim(LEASE)
    if not claim and tostring(why):find("^owned_by") then return S.stop("Another plugin controls the character (" .. tostring(why):sub(11) .. "). Stop it first") end
    if scan then return scanning(now) end
    local text, failed = Seller.step(seller, now, cfg.delay)
    if not text then return report(failed) end
    S.text, S.done, S.planned = text, seller.sold, seller.planned
    if seller.done then report() end
end

function on_area_change()
    S.stop("The area changed")
    T.abort("The area changed")
end

function on_unload()
    if seller then pcall(keep_rest) end
    if scan or seller or T.job then pcall(core.actor.release) end
end

local panel = core.hud.panel{ id = "stash-cleanup", title = "ExStash", x = 24, y = 320, width = 240 }

function on_render()
    if T.job then
        panel:text(T.job.text)
        if T.job.first > 0 then panel:meter("In place", Board.share(T.job), { text = math.floor(Board.share(T.job) * 100) .. "%" }) end
        return
    end
    if S.phase ~= "scanning" and S.phase ~= "selling" then return end
    if S.phase == "selling" then panel:value("Sold", (S.done or 0) .. " / " .. (S.planned or 0)) end
    panel:text(S.text)
end

local view = 1

function on_workspace()
    local changed, v = core.ui.kit.tabs("side", { "Tidy up", "Locked places", "Sell junk" }, view)
    if changed then view = v end
    if view == 1 then Board.draw(T, S.phase == "scanning" or S.phase == "selling") elseif view == 2 then Board.bag(T) else Page.draw(S, cfg) end
end
