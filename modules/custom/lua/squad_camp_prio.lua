-----------------------------------
-- The camp puller's priorities (XI: Forever Offline, 2026-12-16; Discord blitz "Camp pull priority", Takabe: GoV/FoV).
--
-- Both are a bonus in yalms on the puller's choice, never a hard order (the owner: "a bonus, not strict and not very big"):
-- campPick (squad.lua) still takes the monster with the lowest score, and the score is still its distance from the camp.
--   priority  !squad camp priority on|off   the picked kinds keep their order (c.want); a kind higher on the list counts
--             as RANK_STEP yalms closer per place, at most RANK_CAP. A much closer monster of a lower kind can still win.
--   page      !squad camp page on|off       with a Grounds/Fields of Valor page taken, a monster the page still needs
--             counts as PAGE_BONUS yalms closer. Which monster counts for which page: squad_regime_mobs.lua, written by
--             tools/make_squad_regime_mobs.py from the mob scripts' xi.regime.checkRegime calls.
-- Both are off by default (char vars SQUAD_CAMP_PRIO / SQUAD_CAMP_PAGE = 1 when on): the puller picks as before.
-- Neither changes the pull range: a bonus only orders monsters that are already inside it.
-- This file defines no globals; squad.lua loads it with require.
-----------------------------------
local P = {}

P.RANK_STEP  = 8  -- yalms one place higher on the list is worth
P.RANK_CAP   = 24 -- the most a kind's place is worth (a long list does not send the puller far for the first kind)
P.PAGE_BONUS = 10 -- yalms a monster the page still needs is worth
P.PAGE_SLOTS = 4  -- a page names up to four kinds ([regime]needed1..4)

P.VAR_PRIO = 'SQUAD_CAMP_PRIO'
P.VAR_PAGE = 'SQUAD_CAMP_PAGE'

function P.prioOn(player)
    return player:getCharVar(P.VAR_PRIO) == 1
end

function P.pageOn(player)
    return player:getCharVar(P.VAR_PAGE) == 1
end

-- the bonus for the kind at place `rank` of `count` picked kinds: the last place gets 0
function P.rankBonus(rank, count)
    if rank == nil or count == nil or count < 2 or rank < 1 or rank >= count then
        return 0
    end

    return math.min(P.RANK_CAP, (count - rank) * P.RANK_STEP)
end

-- the page data (zone id -> mob name -> { { regime, index }, ... }); nil when the file is missing
function P.pageData()
    if P.data == nil then
        local ok, data = pcall(require, 'modules/custom/lua/squad_regime_mobs')
        P.data = (ok and type(data) == 'table') and data or false
    end

    return P.data or nil
end

-- the page the player has now: its regime id and the places still needed ({ [index] = true }), or nil
function P.pageNeeds(player)
    local id = player:getCharVar('[regime]id')
    if id == nil or id <= 0 then
        return nil
    end

    local need, any = {}, false
    for i = 1, P.PAGE_SLOTS do
        local needed = player:getCharVar('[regime]needed' .. i)
        if needed > 0 and player:getCharVar('[regime]killed' .. i) < needed then
            need[i], any = true, true
        end
    end

    return any and { id = id, need = need } or nil
end

-- does the page still need this monster? (zone id + mob name in the generated data)
function P.pageWants(page, zoneMobs, name)
    if page == nil or zoneMobs == nil or name == nil then
        return false
    end

    local list = zoneMobs[name] or zoneMobs[(tostring(name):gsub(' ', '_'))]
    for _, e in ipairs(list or {}) do
        if e[1] == page.id and page.need[e[2]] then
            return true
        end
    end

    return false
end

-- For one campPick: a function(mob, rank) -> yalms to take off the score, or nil when both are off (the old pick).
-- The char vars and the page are read once here, not once per monster.
function P.bonusFor(player, c, wantCount)
    local prio = P.prioOn(player) and (wantCount or 0) > 1
    local page, zoneMobs = nil, nil
    if P.pageOn(player) then
        page = P.pageNeeds(player)
        local data = page and P.pageData() or nil
        zoneMobs = data and data[player:getZoneID()] or nil
        if zoneMobs == nil then
            page = nil
        end
    end

    if not prio and page == nil then
        return nil
    end

    return function(mob, rank)
        local bonus = prio and P.rankBonus(rank, wantCount) or 0
        if page ~= nil and P.pageWants(page, zoneMobs, mob:getName()) then
            bonus = bonus + P.PAGE_BONUS
        end

        return bonus
    end
end

-- !squad camp want order <Monster_Name> <place>: move a picked kind to that place (1 = first). Returns the new list,
-- or nil and why. `list` is campWants(c); `matches` is campNameMatches.
function P.reorder(list, name, place, matches)
    local at = nil
    for i, existing in ipairs(list) do
        if matches(existing, name) then
            at = i
        end
    end

    if at == nil then
        return nil, 'not picked'
    end

    place = math.floor(tonumber(place) or 0)
    if place < 1 then
        return nil, 'bad place'
    end

    place = math.min(place, #list)
    local kind = table.remove(list, at)
    table.insert(list, place, kind)
    return list
end

-- squadpanel:campprio|<priority 1/0>|<page 1/0>: the two switches; the line itself tells the menu the server has them.
-- The order of the picked kinds is the order of the campwant line (an older menu reads that line as before).
-- (2026-12-16, plans: the Camp part's "You: No wait / Wait while I rest or am low on MP") with plans one more field, the
-- player's own wait (SQUAD_CAMP_WAIT, !squad camp wait on|off): |<wait 1/0>. Without plans the line is as before
function P.panelLine(player)
    local line = string.format('squadpanel:campprio|%d|%d', P.prioOn(player) and 1 or 0, P.pageOn(player) and 1 or 0)
    local squad = rawget(xi, 'squad')
    if
        type(squad) == 'table' and
        type(rawget(squad, 'plansOn')) == 'function' and
        squad.plansOn(player)
    then
        line = string.format('%s|%d', line, player:getCharVar('SQUAD_CAMP_WAIT') == 1 and 1 or 0)
    end

    return line
end

-- !squad camp priority on|off and !squad camp page on|off
function P.command(player, what, value, say)
    local var = what == 'priority' and P.VAR_PRIO or P.VAR_PAGE
    value = value and string.lower(value) or ''
    if value == 'on' or value == 'off' then
        player:setCharVar(var, value == 'on' and 1 or 0)
    end

    local on = player:getCharVar(var) == 1
    if what == 'priority' then
        say(player, on and string.format('Pull priority on: a picked kind higher on your list counts as up to %d yalms closer.', P.RANK_CAP) or
            'Pull priority off: the puller takes the nearest picked kind.')
        if on then
            say(player, 'Order: !squad camp want order <Monster_Name> <place>. Off: !squad camp priority off')
        end
    else
        say(player, on and string.format('Page bonus on: a monster your Grounds/Fields of Valor page still needs counts as %d yalms closer.', P.PAGE_BONUS) or
            'Page bonus off: your Valor page does not change what the puller takes.')
    end
end

return P
