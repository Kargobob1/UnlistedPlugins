local Trace = {}

local LINES = 100
local TOKENS = 500

local lines, first, events = {}, nil, {}
local tokens, count = {}, 0
local last = nil
local total = { sent = 0, new = 0, lost = 0 }

local function add(text)
    lines[#lines + 1] = text
    if #lines > LINES then table.remove(lines, 1) end
end

function Trace.event(what)
    total[what] += 1
    events[#events + 1] = what
end

local function short(token)
    if token == nil then return "-" end
    if not tokens[token] then
        if count >= TOKENS then tokens, count = {}, 0 end
        count += 1
        tokens[token] = count
    end
    return tostring(tokens[token])
end

function Trace.look(me, action, now)
    first = first or { at = now, ms = action.last_action_ms }
    if first.ms == nil then first.ms = action.last_action_ms end
    local skill = action.skill or {}
    local start = action.last_action_ms and first.ms and action.last_action_ms - first.ms
    local state = string.format("%s%s%s%s %s", action.busy and "b" or "-", action.moving and "m" or "-", action.released and "r" or "-", action.stunned and "s" or "-", tostring(skill.active_skill_id or action.action or "none"))
    local ids = string.format("seq %s tok %s", tostring(action.sequence), short(action.action_start_token))
    if state == (last and last.state) and ids == last.ids and math.abs((start or 0) - (last.start or 0)) <= 10 and #events == 0 then return end
    last = { state = state, ids = ids, start = start }
    local p = me:get_action_progress()
    add(string.format("%d %s %s start %s run %s of %s told %s/%s%s", now - first.at, state, ids, tostring(start), p and p.elapsed_s and math.floor(p.elapsed_s * 1000) or "-",
        p and p.elapsed_s and p.remaining_s and math.floor((p.elapsed_s + p.remaining_s) * 1000) or "-", tostring(skill.cast_time_ms or "-"), tostring(skill.attack_time_ms or "-"),
        #events > 0 and " | " .. table.concat(events, " ") or ""))
    events = {}
end

function Trace.empty() return #lines == 0 end

function Trace.text(head)
    return table.concat(head, "\n") .. string.format("\nsent %d, counted %d, lost %d\n", total.sent, total.new, total.lost) .. table.concat(lines, "\n")
end

return Trace
