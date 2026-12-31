-----------------------------------
-- Squad mates out as characters, and towns (XI: Forever Offline, 2026-12-12; Discord blitz: "Town: wait is ignored")
--
-- The owner's decision: a character comes into towns with you, unless you chose that the squad waits outside
-- (!squad town on: char var SQUAD_TOWN_WAIT = 1; SQUAD_TOWN_FOLLOW alone cannot tell a choice from the default). Then it
-- goes home instead of following you into the town (bots.lua asks xi.squad.townWait), and is called again in the next area
-- that is not a town, as after !squad mount wait. Called by hand in a town, it comes.
-- Your own visit to a town is enough for what a character gets in one: the time of it is kept (SQUAD_TOWN_AT), and
-- squad_recruit_kit.lua K.townVisit gives it its free Rare items again. (A job change waiting for a town is made when it
-- comes back anyway.)
-- With realistic travel nobody waits: they come in (xi.squad.alwaysAlong).
-- Trust mates: squad.lua has their own town wait; nothing here touches them.
-----------------------------------
require('modules/module_utils')

local m = Module:new('squad_town')

xi.squad = xi.squad or {}

local BACK_AFTER_MS = 3000
local waiting = {} -- [player id] = { [mate id] = true }: the characters that wait outside

local function isBot(player)
    return BotIsBot ~= nil and BotIsBot(player:getID())
end

local function inTown(player)
    return type(squadInTown) == 'function' and squadInTown(player)
end

-- does this player want the characters to wait outside the town it is in?
xi.squad.townKeepsOut = function(player)
    return player:getCharVar('SQUAD_TOWN_WAIT') == 1 and not xi.squad.alwaysAlong() and inTown(player)
end

-- this mate waits outside until the player has left town
xi.squad.townHold = function(player, mateId)
    local list = waiting[player:getID()] or {}
    waiting[player:getID()] = list
    list[mateId] = true
end

-- dismissed by you: nobody (or not this mate) waits any more
xi.squad.townForget = function(player, mateId)
    if mateId == nil then
        waiting[player:getID()] = nil
    elseif waiting[player:getID()] then
        waiting[player:getID()][mateId] = nil
    end
end

-- bots.lua, before a character follows its leader into another area: true when it goes home instead
xi.squad.townWait = function(player, member)
    if not xi.squad.townKeepsOut(player) then
        return false
    end

    local mateId, ownerId = xi.v2.member.cardOf(member)
    local recruits = rawget(xi, 'recruits')
    if mateId == nil or ownerId ~= player:getID() or type(recruits) ~= 'table' or not recruits.dismissMate then
        return false
    end

    for _, mate in ipairs(GetSquad(ownerId) or {}) do
        if mate.id == mateId and recruits.dismissMate(player, mate, 'town') then
            if next(waiting[ownerId] or {}) == nil then
                xi.squad.say(player, 'Your squad waits outside town and comes back when you leave (!squad town off: they come in with you).')
            end

            xi.squad.townHold(player, mateId)
            return true
        end
    end

    return false
end

-- is this mate with the player already, in this area or on its way?
local function isOut(player, mateId)
    for _, member in pairs(player:getParty() or {}) do
        if member:getID() ~= player:getID() and xi.v2.member.cardOf(member) == mateId then
            return true
        end
    end

    return xi.squad.isSummoned(player, mateId)
end

local function comeBack(player)
    local list = waiting[player:getID()]
    waiting[player:getID()] = nil
    local n = 0
    for _, mate in ipairs(xi.squad.orderedSquad(player, GetSquad(player:getID())) or {}) do
        if list and list[mate.id] then
            player:timer(BACK_AFTER_MS + n * (xi.squad.CALL_GAP_MS or 1500), function(entity)
                if entity:inMogHouse() or xi.squad.townKeepsOut(entity) then
                    xi.squad.townHold(entity, mate.id)
                elseif not isOut(entity, mate.id) then
                    xi.squad.callMate(entity, mate)
                end
            end)
            n = n + 1
        end
    end
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    local ok, err = pcall(function()
        if isBot(player) then
            return
        end

        if inTown(player) then
            player:setCharVar('SQUAD_TOWN_AT', os.time())
        end

        if not zoning then
            waiting[player:getID()] = nil -- (a new login: nobody is out)
        elseif waiting[player:getID()] and not player:inMogHouse() and not xi.squad.townKeepsOut(player) then
            comeBack(player)
        end
    end)

    if not ok then
        print('[squad_town] ' .. tostring(err))
    end

    return result
end)

return m
