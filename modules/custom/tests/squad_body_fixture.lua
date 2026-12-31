-- Stand-alone Lua tests only. Install after BotCreateSquad and the server variables are stubbed.
-- Use separate copies so mutating Lua's live roster cannot make a failed save appear to succeed.
local rows = {}

local function copy(row)
    local out = {}
    for k, v in pairs(row) do
        assert(type(v) ~= 'table', 'squad_body fields must be scalar')
        out[k] = v
    end

    return out
end

function SquadBodyEngine()
    return 1
end

function GetSquadBodies()
    local result = {}
    for id, row in pairs(rows) do
        result[id] = copy(row)
    end

    return result
end

function SaveSquadBodies(nextRows)
    local replacement = {}
    for id, row in pairs(nextRows) do
        replacement[id] = copy(row)
    end

    rows = replacement
    return true
end

local create = BotCreateSquad
if create then
    BotCreateSquad = function(name, race, face, job, nation, zone, x, y, z, row)
        local saved = copy(row)
        assert(saved.owner > 0 and saved.mate > 0 and saved.name == name, 'invalid V2 owner, card or name')
        local id, reason = create(name, race, face, job, nation, zone, x, y, z, row)
        if id and id > 0 then
            assert(not rows[id], 'V2 must never replace another character')
            rows[id] = saved
        end

        return id, reason
    end
end
