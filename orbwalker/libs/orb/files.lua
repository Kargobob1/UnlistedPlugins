local Lang = require("orb.lang")
local Starters = require("starters.list")

local Files = {}

local EVERY_MS = 2000
local MAX_BYTES = 256 * 1024
local WRITTEN = "starters_written"

Files.dir, Files.problem = nil, nil
local loaded = {}
local order = {}
local at = -math.huge

local ON = { me = true, enemy = true, ground = true, cursor = true }

local function check(def, file)
    if type(def) ~= "table" then return "the file must end with: return { name = ..., skills = ..., next = ... }" end
    if type(def.next) ~= "function" then return "next must be a function(me, enemy, rot)" end
    if type(def.name) ~= "string" or def.name == "" then def.name = (file:gsub("%.lua.*$", "")) end
    if def.about ~= nil and type(def.about) ~= "string" then return "about must be a text" end
    if def.author ~= nil and type(def.author) ~= "string" then return "author must be a text" end
    if def.skills == "bar" then return nil end
    if type(def.skills) ~= "table" or next(def.skills) == nil then return 'skills must be a list like { fireball = { range = 50 } } or "bar"' end
    for id, o in pairs(def.skills) do
        if type(id) ~= "string" or type(o) ~= "table" then return "skills must look like { fireball = { range = 50 } }" end
        if o.on ~= nil and not ON[o.on] then return id .. ': on must be "enemy", "me", "ground" or "cursor"' end
        if o.range ~= nil and (type(o.range) ~= "number" or not (o.range > 0 and o.range <= 150)) then return id .. ": range must be a number from 1 to 150" end
        if o.set ~= nil and o.set ~= 1 and o.set ~= 2 then return id .. ": set must be 1 or 2" end
        if o.hold ~= nil and (type(o.hold) ~= "number" or not (o.hold > 0 and o.hold <= 20)) then return id .. ": hold must be seconds from 0.1 to 20" end
    end
    return nil
end

function Files.read(file, text)
    local program, def = Lang.run(text, function(line) core.log("Rotation " .. file .. ": " .. line) end)
    if not program then return nil, nil, def end
    local why = check(def, file)
    if why then return nil, nil, why end
    return def, program, nil
end

local function write_starters(all)
    local written = core.storage.get(WRITTEN)
    if type(written) ~= "table" then written = {} end
    local have = {}
    for _, f in ipairs(core.storage.list_exports()) do have[f.name] = true end
    local changed = false
    for _, starter in ipairs(Starters) do
        if not have[starter.file] and (all or not written[starter.file]) then
            local path, why = core.storage.export_file(starter.file, starter.text)
            if not path then error(tostring(why), 0) end
        end
        if not written[starter.file] then written[starter.file], changed = true, true end
    end
    if changed then core.storage.set(WRITTEN, written) end
end

function Files.restore()
    local ok, why = pcall(write_starters, true)
    if not ok then Files.problem = tostring(why) end
    at = -math.huge
end

local function open_folder()
    if Files.dir then return true end
    local ok, dir = pcall(function()
        local path = core.storage.export_dir()
        write_starters(false)
        return path
    end)
    if not ok then
        Files.problem = tostring(dir)
        return false
    end
    Files.dir, Files.problem = dir, nil
    return true
end

local function is_rotation(name)
    local low = name:lower()
    return low:find("%.lua$") ~= nil or low:find("%.lua%.txt$") ~= nil
end

local function scan()
    local fresh, names = {}, {}
    for _, f in ipairs(core.storage.list_exports()) do
        if is_rotation(f.name) then
            names[#names + 1] = f.name
            local old = loaded[f.name]
            local text, why = nil, nil
            if f.name:find("[^%w._-]") then
                why = "rename the file: only letters, digits, - _ and . are allowed, no spaces"
            elseif f.size > MAX_BYTES then
                why = "the file is too big"
            else
                text, why = core.storage.read_export(f.name)
                why = not text and tostring(why) or nil
            end
            if text and old and old.text == text then
                fresh[f.name] = old
            elseif text then
                local def, program, wrong = Files.read(f.name, text)
                fresh[f.name] = {
                    file = f.name, text = text, def = def or old and old.def, program = program or old and old.program, error = wrong,
                    version = def and (old and old.version or 0) + 1 or old and old.version or 0,
                }
                if wrong then
                    core.log_warning("ExOrb: " .. f.name .. ": " .. wrong)
                else
                    core.log("ExOrb: loaded " .. f.name .. " (" .. def.name .. ")")
                end
            else
                fresh[f.name] = { file = f.name, text = old and old.text, def = old and old.def, program = old and old.program, version = old and old.version or 0, error = why }
            end
        end
    end
    table.sort(names, function(a, b) return a:lower() < b:lower() end)
    loaded, order = fresh, names
end

function Files.poll(now)
    if now - at < EVERY_MS then return end
    at = now
    if not open_folder() then return end
    local ok, why = pcall(scan)
    Files.problem = not ok and tostring(why) or nil
end

function Files.look_now() at = -math.huge end

function Files.list()
    local out = {}
    for i, name in ipairs(order) do out[i] = loaded[name] end
    return out
end

function Files.get(name) return name and loaded[name] or nil end

return Files
