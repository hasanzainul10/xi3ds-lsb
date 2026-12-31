-----------------------------------
-- New Year, phase 6: the left-out pieces (XI: Forever Offline seasonal event)
-----------------------------------
-- While the New Year runs (new_year.lua):
--  * Year of the Snake tokens (retail 2025, with the later years' prizes): a trade to Fortuitous Leviathan sometimes
--    brings 5 to 9 Pinches of Lamia Powder, a trade to Gleeful Gukumatz or Celebratory Kukulkan 5 to 9 Peiste
--    Concoctions. A Lapis Lazuli traded to any of them always brings 25. Using one turns you into a lamia or a peiste
--    for an hour (scripts/items/pinch_of_lamia_powder.lua, peiste_concoction.lua).
--  * Town decorations: the six nation cities' hidden decoration sets (the same list the Doll Festival uses,
--    doll_festival_spots.lua) that are marked as the New Year's are shown while it runs. Which ones those are can't be
--    told from the zone data, so you mark them in game:
--      !newyear peek            list the hidden sets in the city you stand in
--      !newyear peek <n>        show set n for a look (and say where the nearest one is)
--      !newyear peek hide       hide it again
--      !newyear peek on <n>     set n is a New Year decoration: shown every New Year from now on
--      !newyear peek off <n>    set n is not the New Year's
--    The marks are saved in new_year_marks.lua.
--  (Also phase 6, in other files: Chacharoon's daily Special Gobbiedial Key and Silver A.M.A.N. Voucher in
--  new_year_towns.lua, and using a New Year's Gift yourself in scripts/items/new_years_gift.lua.)
--
-- NOT FROM RETAIL CAPTURES: the token odds (retail only says "randomly"), the text, and the costume looks.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/npc_util')

local m = Module:new('new_year_extras')

xi = xi or {}
xi.newYear = xi.newYear or {}
local N = xi.newYear
local X = {}
N.extras = X

local ZONE = xi.zone or {}

X.ITEM =
{
    LAPIS_LAZULI = 795,
    LAMIA_POWDER = 6701,
    PEISTE_CONC  = 6702,
}
X.TOKEN_CHANCE = 0.25
X.TOKEN_MIN    = 5
X.TOKEN_MAX    = 9
X.TOKEN_LAPIS  = 25

X.MARKS_MODULE = 'modules/custom/lua/new_year_marks'
X.MARKS_FILE   = 'modules/custom/lua/new_year_marks.lua'

local CITY_NAME =
{
    [ZONE.SOUTHERN_SAN_DORIA or 230] = "Southern San d'Oria",
    [ZONE.NORTHERN_SAN_DORIA or 231] = "Northern San d'Oria",
    [ZONE.BASTOK_MINES       or 234] = 'Bastok Mines',
    [ZONE.BASTOK_MARKETS     or 235] = 'Bastok Markets',
    [ZONE.WINDURST_WATERS    or 238] = 'Windurst Waters',
    [ZONE.WINDURST_WOODS     or 241] = 'Windurst Woods',
}
X.CITY_NAME = CITY_NAME

local ZONE_SCRIPT =
{
    [ZONE.SOUTHERN_SAN_DORIA or 230] = 'Southern_San_dOria',
    [ZONE.NORTHERN_SAN_DORIA or 231] = 'Northern_San_dOria',
    [ZONE.BASTOK_MINES       or 234] = 'Bastok_Mines',
    [ZONE.BASTOK_MARKETS     or 235] = 'Bastok_Markets',
    [ZONE.WINDURST_WATERS    or 238] = 'Windurst_Waters',
    [ZONE.WINDURST_WOODS     or 241] = 'Windurst_Woods',
}

local state =
{
    shown = {}, -- [npcId] = true: shown by the New Year
    peek  = {}, -- [zoneId] = { index, ids }
}
X.state = state

local function active()
    return N.state ~= nil and N.state.active == true
end

local function tell(player, text)
    player:printToPlayer(text, (xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 29)
end

-----------------------------------
-- Year of the Snake tokens
-----------------------------------
X.creatureHook = function(player, npc, key, itemId)
    if key ~= 'snake' or N.LATER == false then
        return false
    end

    local leviathan = npc:getPacketName() == 'Fortuitous Leviathan'
    local token = leviathan and X.ITEM.LAMIA_POWDER or X.ITEM.PEISTE_CONC
    local qty = nil
    if itemId == X.ITEM.LAPIS_LAZULI then
        qty = X.TOKEN_LAPIS
    elseif math.random() < X.TOKEN_CHANCE then
        qty = math.random(X.TOKEN_MIN, X.TOKEN_MAX)
    end

    if not qty then
        return false
    end

    if npcUtil.giveItem(player, { { token, qty } }) then
        tell(player, string.format('The %s gives you %s. Use one to take its shape for a while.', npc:getPacketName(),
            leviathan and 'pinches of Lamia Powder' or 'Peiste Concoctions'))
        return true
    end

    return false
end

N.creatureHooks = N.creatureHooks or {}
table.insert(N.creatureHooks, X.creatureHook)

-----------------------------------
-- town decorations
-----------------------------------
local function spots()
    local ok, s = pcall(require, 'modules/custom/lua/doll_festival_spots')
    return ok and type(s) == 'table' and s or {}
end

X.sets = function(zoneId)
    return spots()[zoneId] or {}
end

X.loadMarks = function()
    package.loaded[X.MARKS_MODULE] = nil
    local ok, marks = pcall(require, X.MARKS_MODULE)
    if ok and type(marks) == 'table' then
        return marks
    end

    return {}
end

X.markOf = function(zoneId, model, marks)
    marks = marks or X.loadMarks()
    local zm = marks[zoneId]
    return type(zm) == 'table' and zm[model] or nil
end

local function setStatus(id, on)
    local npc = GetNPCByID(id)
    if npc then
        npc:setStatus(on and xi.status.NORMAL or xi.status.DISAPPEAR)
    end

    return npc
end

X.applyZone = function(zoneId, on)
    local marks = X.loadMarks()
    for _, set in ipairs(X.sets(zoneId)) do
        local show = on and X.markOf(zoneId, set.model, marks) == 'on'
        for _, id in ipairs(set.ids) do
            if show then
                setStatus(id, true)
                state.shown[id] = true
            elseif state.shown[id] then
                setStatus(id, false)
                state.shown[id] = nil
            end
        end
    end
end

X.applyAll = function(on)
    for zoneId in pairs(CITY_NAME) do
        pcall(X.applyZone, zoneId, on)
    end
end

X.saveMarks = function(marks)
    local zones = {}
    for zoneId in pairs(marks) do
        table.insert(zones, zoneId)
    end

    table.sort(zones)
    local out =
    {
        '-----------------------------------',
        '-- New Year: which hidden town decoration sets are the New Year\'s (written by !newyear peek on|off; new_year_extras.lua)',
        '-----------------------------------',
        "-- [zone id] = { [model] = 'on' (shown during the New Year) or 'off' (not the New Year's) }",
        '-----------------------------------',
        'return',
        '{',
    }
    for _, zoneId in ipairs(zones) do
        local models = {}
        for model in pairs(marks[zoneId]) do
            table.insert(models, model)
        end

        table.sort(models)
        local parts = {}
        for _, model in ipairs(models) do
            table.insert(parts, string.format("[%d] = '%s'", model, marks[zoneId][model]))
        end

        table.insert(out, string.format('    [%d] = { %s }, -- %s', zoneId, table.concat(parts, ', '), CITY_NAME[zoneId] or ''))
    end

    table.insert(out, '}')
    local handle = io.open(X.MARKS_FILE, 'w')
    if not handle then
        return false
    end

    handle:write(table.concat(out, '\n') .. '\n')
    handle:close()
    return true
end

local function hidePeek(zoneId)
    local p = state.peek[zoneId]
    if not p then
        return
    end

    for _, id in ipairs(p.ids) do
        if not state.shown[id] then
            setStatus(id, false)
        end
    end

    state.peek[zoneId] = nil
end

local function notes(zoneId, set, marks)
    local list = {}
    if set.seen ~= nil and set.seen ~= '' then
        table.insert(list, set.seen)
    end

    local D = xi.dollFestival
    if D and type(D.kindOf) == 'function' then
        local ok, kind = pcall(D.kindOf, zoneId, set.model)
        if ok and kind then
            table.insert(list, 'Doll Festival ' .. kind)
        end
    end

    local mark = X.markOf(zoneId, set.model, marks)
    if mark == 'on' then
        table.insert(list, 'New Year: yes')
    elseif mark == 'off' then
        table.insert(list, 'New Year: no')
    end

    return #list > 0 and (' (' .. table.concat(list, ', ') .. ')') or ''
end

X.peekCommand = function(player, a2, a3)
    local zoneId = player:getZoneID()
    local sets = X.sets(zoneId)
    if not CITY_NAME[zoneId] or #sets == 0 then
        tell(player, 'Stand in one of the six nation cities (the San d\'Oria, Bastok and Windurst towns) to peek at its hidden decorations.')
        return
    end

    local marks = X.loadMarks()
    if a2 == nil or a2 == '' or a2 == 'list' then
        tell(player, string.format('%s: %d hidden sets. !newyear peek <n> shows one, !newyear peek on <n> marks it as the New Year\'s.',
            CITY_NAME[zoneId], #sets))
        for i, set in ipairs(sets) do
            tell(player, string.format('  %d) model %d, %d of them%s', i, set.model, #set.ids, notes(zoneId, set, marks)))
        end

        return
    end

    if a2 == 'hide' then
        hidePeek(zoneId)
        tell(player, 'Hidden again.')
        return
    end

    if a2 == 'on' or a2 == 'off' then
        local index = tonumber(a3)
        local set = index and sets[index]
        if not set then
            tell(player, 'Usage: !newyear peek on <n> or !newyear peek off <n> (the numbers from !newyear peek)')
            return
        end

        marks[zoneId] = type(marks[zoneId]) == 'table' and marks[zoneId] or {}
        marks[zoneId][set.model] = a2
        if not X.saveMarks(marks) then
            tell(player, 'Could not write ' .. X.MARKS_FILE .. '.')
            return
        end

        hidePeek(zoneId)
        X.applyZone(zoneId, active())
        tell(player, string.format('Model %d in %s is %s.', set.model, CITY_NAME[zoneId],
            a2 == 'on' and 'now a New Year decoration' or 'not part of the New Year'))
        return
    end

    local index = tonumber(a2)
    local set = index and sets[index]
    if not set then
        tell(player, 'Usage: !newyear peek [list | <n> | hide | on <n> | off <n>]')
        return
    end

    hidePeek(zoneId)
    local nearest, best = nil, nil
    for _, id in ipairs(set.ids) do
        local npc = setStatus(id, true)
        if npc then
            local dist = player:checkDistance(npc)
            if not best or dist < best then
                nearest, best = npc, dist
            end
        end
    end

    state.peek[zoneId] = { index = index, ids = set.ids }
    if nearest then
        tell(player, string.format('Showing set %d (model %d, %d of them). The nearest is %.0f yalms away, at x %.1f, z %.1f.',
            index, set.model, #set.ids, best, nearest:getXPos(), nearest:getZPos()))
    else
        tell(player, string.format('Showing set %d (model %d).', index, set.model))
    end
end

N.extraCommands = N.extraCommands or {}
N.extraCommands.peek = function(player, a2, a3)
    X.peekCommand(player, a2, a3)
end

-----------------------------------
-- hooks
-----------------------------------
if N.onChange then
    N.onChange(function(on)
        X.applyAll(on)
    end)
end

for zoneId, zoneName in pairs(ZONE_SCRIPT) do
    m:addOverride('xi.zones.' .. zoneName .. '.Zone.onInitialize', function(zone)
        super(zone)
        if active() then
            pcall(X.applyZone, zoneId, true)
        end
    end)
end

return m
