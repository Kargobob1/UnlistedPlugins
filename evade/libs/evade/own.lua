local Own = {}

local BOOK_MS, AFTER_MS = 5000, 150
local FASTEST_MS = 200
local costs, read_at = {}, -math.huge
local token, cost, left, till = nil, 0, 0, -math.huge
local pace = nil

function Own.reset() token, cost, left, till, pace = nil, 0, 0, -math.huge, nil end

local function price(skill, now)
    if now - read_at > BOOK_MS then
        read_at, costs = now, {}
        for _, s in ipairs(core.skill_book.get_skills() or {}) do
            local life = s.cost and (s.cost.life or 0) + (s.cost.es or 0) or 0
            if life > 0 then
                if s.instance_id then costs[s.instance_id] = life end
                if s.id then costs[s.id] = math.max(costs[s.id] or 0, life) end
            end
        end
    end
    return costs[skill.instance_id] or costs[skill.active_skill_id] or 0
end

function Own.look(act, now)
    if act.busy and act.skill and act.action_start_token then
        if act.action_start_token ~= token then
            token, cost = act.action_start_token, price(act.skill, now)
            left, pace = cost, nil
        end
        till = now + AFTER_MS
    end
end

function Own.share(lost, ms, now)
    if left <= 0 or now > till then return 0 end
    local most = math.min(left, cost * ms / FASTEST_MS)
    local own = lost
    if lost > most then own = pace and math.min(most, pace * ms) or most elseif ms > 0 then pace = lost / ms end
    left -= own
    return own
end

return Own
