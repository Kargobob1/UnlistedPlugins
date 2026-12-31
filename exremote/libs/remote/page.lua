local Page = {}

local known
local function icon(...)
    if not known then
        known = {}
        for _, n in ipairs(core.ui.icons()) do known[n] = true end
    end
    for _, n in ipairs({ ... }) do if known[n] then return n end end
    return "check"
end

local function setup(kit, s)
    if s.old then kit.callout("warning", "The program on this PC is from another version of ExRemote. Do these steps again.") end
    kit.text("1.  Create the program. It comes with this plugin, nothing is downloaded.")
    if kit.button(s.file and "Create it again" or "Create the program", { kind = s.file and "secondary" or "primary" }) then s.write() end
    if s.file_error then kit.callout("error", "It could not be written: " .. s.file_error) end
    kit.text("2.  Open its folder in Windows Explorer and double-click ExRemote.cmd.")
    if s.file then
        local folder = s.file:match("^(.*)[/\\][^/\\]+$") or s.file
        kit.text(folder, { mono = true, muted = true })
        if kit.button("Copy the folder's path", { kind = "primary", icon = icon("copy") }) then core.imgui.set_clipboard_text((folder:gsub("/", "\\"))) end
    end
    kit.text("3.  Scan the code in its window with your phone.")
    if s.link.error then kit.text("Not connected to the program yet: " .. s.link.error, { muted = true }) end
end

local function connected(kit, s)
    kit.callout("success", "The program on this PC is running.")
    kit.kv("Address", s.link.info.url or "-", { mono = true })
    kit.kv("Telegram", s.link.info.telegram and "connected" or "not set up")
    kit.kv("Discord", s.link.info.discord and "connected" or "not set up")
    kit.text("To add a phone, click the ExRemote icon next to the Windows clock.", { muted = true })
end

function Page.draw(s)
    local kit = core.ui.kit
    kit.columns({ 1, 1 }, function(i)
        if i == 1 then
            kit.card("Your phone", function() if s.link.up and not s.old then connected(kit, s) else setup(kit, s) end end)
        else
            kit.card("Right now", function()
                kit.kv("Bot", not s.bot and "Pinguu-Pilot is not on" or s.bot.running and "running" or "stopped")
                kit.kv("Doing", s.bot and s.bot.status or "-")
                kit.kv("Login", s.login or (s.wanted and "logs back in when needed" or "nothing to do"))
            end)
        end
    end)
    kit.card("What happened", function()
        if #s.log == 0 then return kit.empty(icon("bell", "message-circle"), "Nothing yet", "Warnings and orders from your phone show up here.") end
        kit.list("log", #s.log, function(n)
            local e = s.log[n]
            return { title = e.text, detail = os.date("%H:%M", e.at), icon = e.level == "warning" and icon("triangle-alert", "alert-triangle", "zap") or icon("bell", "message-circle") }
        end, { fill = true })
    end)
end

return Page
