local Pen = require("recap.pen")
local Place = require("recap.place")
local View = require("recap.view")

local Card = { rec = nil }

local IN_MS, OUT_MS = 280, 320
local PANE = {
    no_title_bar = true, no_resize = true, no_move = true, no_scrollbar = true, no_scroll_with_mouse = true, no_collapse = true,
    no_background = true, no_focus_on_appearing = true, no_bring_to_front_on_focus = true, no_nav = true,
}
local alpha = Pen.alpha

local came, leaves, stays = 0, nil, 8000
local sizes = {}

function Card.show(rec, now, stay_ms, dead)
    Card.rec, came, stays, sizes = rec, now, stay_ms, {}
    leaves = not dead and now + stay_ms or nil
    Card.dead = dead
    Place.reset()
end

function Card.revived(now)
    if Card.rec and Card.dead then
        Card.dead = false
        leaves = now + stays
    end
end

function Card.close(now)
    if Card.rec then
        Card.dead = false
        leaves = math.min(leaves or math.huge, now + OUT_MS)
    end
end

local function cross(x, y, size)
    local ui = core.imgui
    ui.set_next_window_pos(x, y, "always")
    ui.set_next_window_size(size, size, "always")
    ui.push_style_var("window_padding", 0, 0)
    ui.push_style_var("window_border_size", 0)
    ui.push_style_var("window_min_size", 1, 1)
    local press, over = false, false
    if ui.begin_window("##deathrecap_close", PANE) then
        press = ui.invisible_button("close", size, size)
        over = ui.is_item_hovered()
    end
    ui.end_window()
    ui.pop_style_var(3)
    return press, over
end

function Card.draw(now, side, compact)
    local rec = Card.rec
    if not rec then return end
    if leaves and now >= leaves then
        Card.rec = nil
        return
    end
    local th = core.ui.theme()
    local p = core.render.painter()
    local sw, sh, bar = core.render.screen_size()
    if not sw or sw < 200 or sh < 200 then return end
    local k = math.clamp(sh / 1080, 0.7, 2.2)
    local function size(small)
        small = small or compact
        local id = (small and "s" or "l") .. k
        if not sizes[id] then sizes[id] = View.draw(Pen.new(p, 0, 0, k, { dry = true }), View.W, rec, th, { small = small, foot = true, close = true }) end
        return View.W, sizes[id]
    end
    local x, y, s, small = Place.pick(sw, sh, bar or 0, k, side, size)
    if not x then return end
    small = small or compact
    local _, h = size(small)

    local fade = 1
    if not th.reduce_motion then
        local a = math.clamp((now - came) / IN_MS, 0, 1)
        local b = leaves and math.clamp((leaves - now) / OUT_MS, 0, 1) or 1
        fade = (1 - (1 - a) ^ 3) * b
        x += (x > sw / 2 and 1 or -1) * (1 - fade) * 36 * s
    end
    if core.render.set_depth then core.render.set_depth("top") end
    local pen = Pen.new(p, x, y, s, { fade = fade })
    pen:glow(0, 0, View.W, h, alpha(th.error, 70), 22, 18)
    pen:glass(0, 0, View.W, h, 18, 0.86)
    pen:rect(0, 0, View.W, h, { color = alpha(th.ink, 150), rounding = 18, border = alpha(th.error, 110), border_width = 1.2 })
    View.draw(pen, View.W, rec, th, { small = small, foot = true, close = true, time = now / 1000, still = th.reduce_motion })
    if leaves and stays > 0 then
        local left = math.clamp((leaves - now) / stays, 0, 1)
        pen:rect(20, h - 4, (View.W - 40) * left, 2, { color = alpha(th.error, 150), rounding = 1 })
    end
    local press, over = cross(x + (View.W - 42) * s, y + 14 * s, 28 * s)
    pen:rect(View.W - 42, 14, 28, 28, { color = alpha(th.raised, over and 255 or 120), rounding = 9, border = alpha(over and th.text or th.muted, over and 170 or 50) })
    pen:icon(View.W - 35, 21, "x", 14, over and th.text or th.text2)
    if core.render.set_depth then core.render.set_depth() end
    if press then Card.close(now) end
end

return Card
