-----------------------------------
-- What each rule of a member's Rule Set is doing now (2026-12-13, Gambits editor 0.4.40, cap rulestat1)
--
-- The engine notes for every rule what happened the last time it looked at it (gambits_rule_note.h, getGambitReports). It
-- knows its rules by the id addGambit gave, the player by the row of the Rule Set: squad.lua applyRules tells this file which
-- is which while it puts the rules in. One row can be several engine rules (Sneak + Trick Attack, then the weapon skill).
-----------------------------------
local N = {}

-- the numbers of gambits_rule_note.h Reason, and two of this file's own; squad_editor.lua M.RULE_STATES has the words
N.CONDITION, N.NOT_READY, N.REFUSED, N.TURN = 7, 9, 10, 11
N.LEFT_OUT = 20 -- not put in: the member cannot use it now (its level, sub job, an ability it does not have)
N.WAIT     = 21 -- waits the seconds its "Then wait" says
N.DETAIL   = { MP = 1, RECAST = 2, TP = 3, PREPARE = 4 }

N.ENTRY_SEP, N.FIELD_SEP = ';', ':'
N.MAX_SECONDS = 9999

-- kept on xi.squad, so that "!squad reload" (which loads this file again) does not forget the members that are out
xi.squad = xi.squad or {}
if type(rawget(xi.squad, 'ruleNoteMembers')) ~= 'table' then
    xi.squad.ruleNoteMembers = {}
end

local members = xi.squad.ruleNoteMembers -- [entity id] = { total = rules in the set, rows = { [row] = { { id, conds = { [group] = condition } } } } }

function N.ready()
    return type(rawget(_G, 'SquadRuleNoteEngine')) == 'function'
end

-- a member's rules are built now from this set (nil: it has none, nothing is known about it)
function N.start(mob, set)
    members[mob:getID()] = set ~= nil and { total = set.total or #set.rules, rows = {} } or nil
end

-- one rule went into the engine: rule = the row (or a part of one, _row = that row), id = what addGambit returned, conds =
-- which condition of the row each condition group begins with
function N.add(mob, rule, id, conds, rowOf)
    local m = members[mob:getID()]
    local row = rowOf ~= nil and rowOf[rule._row or rule] or nil
    if m == nil or row == nil or type(id) ~= 'string' or id == '' then
        return
    end

    m.rows[row] = m.rows[row] or {}
    table.insert(m.rows[row], { id = id, conds = conds })
end

-- what the numbers of one engine rule come to: state, argument
local function stateOf(report, conds)
    if (report.wait or 0) > 0 then
        return N.WAIT, report.wait
    elseif report.reason == N.CONDITION then
        return N.CONDITION, conds[(report.group or 0) + 1] or 0
    elseif report.reason == N.NOT_READY or report.reason == N.REFUSED then
        return report.reason, report.detail or 0
    elseif report.reason == N.TURN and report.detail == N.DETAIL.RECAST then
        return N.REFUSED, N.DETAIL.RECAST -- (it would not have gone in its turn either)
    end

    return report.reason, 0
end

-- the member's rules now: { total, looked = seconds since the engine looked (nil = never), rows = { { row, state, arg, used,
-- target } ... in order } }, or nil when nothing is known about it
function N.read(entity)
    local m = members[entity:getID()]
    if m == nil or not N.ready() then
        return nil
    end

    local byId = {}
    for _, report in ipairs(entity:getGambitReports()) do
        byId[report.id] = report
    end

    local out = { total = m.total, rows = {} }
    for row = 1, m.total do
        local entry = { row = row, state = N.LEFT_OUT, arg = 0 }
        for _, part in ipairs(m.rows[row] or {}) do
            local report = byId[part.id]
            if report ~= nil then
                -- (the last part is what the row is for: the weapon skill after Sneak and Trick Attack)
                entry.state, entry.arg = stateOf(report, part.conds)
                if report.used ~= nil and (entry.used == nil or report.used < entry.used) then
                    entry.used, entry.target = report.used, report.target
                end

                if report.checked ~= nil and (out.looked == nil or report.checked < out.looked) then
                    out.looked = report.checked
                end
            end
        end

        out.rows[row] = entry
    end

    return out
end

local function number(n)
    return string.format('%d', math.max(0, math.min(N.MAX_SECONDS, math.floor(tonumber(n) or 0))))
end

-- "row:state[:argument[:used s ago:on whom]]"
function N.entry(e)
    local fields = { number(e.row), number(e.state) }
    if e.used ~= nil then
        fields[3], fields[4] = number(e.arg), number(e.used)
        -- (2026-12-14, alliances: "Fafnir (kill order)", "Mira (support pt2)": the engine names what moved the target)
        -- (2026-12-15) the wider field (36, with the brackets of "(kill order)") only with alliances switched on: off, the
        -- release's 24
        if xi.squad.alliancesOn() then
            fields[5] = (string.gsub(string.gsub(tostring(e.target or ''), '_', ' '), '[^%w %-\'%(%)]', ''))
            fields[5] = string.sub(fields[5], 1, 36)
        else
            fields[5] = (string.gsub(string.gsub(tostring(e.target or ''), '_', ' '), '[^%w %-\']', ''))
            fields[5] = string.sub(fields[5], 1, 24)
        end
    elseif e.arg ~= 0 then
        fields[3] = number(e.arg)
    end

    return table.concat(fields, N.FIELD_SEP)
end

-- the entries in as few lines of at most `room` bytes as they fit in
function N.lines(rows, room)
    local out, line = {}, ''
    for _, e in ipairs(rows) do
        local text = N.entry(e)
        if line ~= '' and #line + #N.ENTRY_SEP + #text > room then
            out[#out + 1], line = line, ''
        end

        line = line == '' and text or (line .. N.ENTRY_SEP .. text)
    end

    if line ~= '' then
        out[#out + 1] = line
    end

    return out
end

return N
