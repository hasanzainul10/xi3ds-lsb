-----------------------------------
-- HELM skills: gathering points in the 14 areas that have none in the game (main.HELM_SKILLS, custom/late/helm_skills.lua).
--
-- Each kind has 15 places in an area (custom/lua/helm_spots_data.lua) and five points standing at a time. The client has no
-- gathering scene for these areas, so the swing is the emote alone and the result comes as chat. Everything else, from the
-- skill an area asks for to the shop points, is helm_skills.lua's.
--
-- The places come from map files, not from the game. A GM checks them with:
--   !helmspots next             go to the next place nobody has checked, the doubtful ones first
--   !helmspots ok | here | drop keep it, keep it where you stand, or leave it out. Saved at once, and on to the next.
--   !helmspots back             the place before
--   !helmspots mining 4         one place in the area you are in. The numbers are the ones on the maps.
-- Marks are saved in custom/lua/helm_spots_marks.lua and count from the next server start.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('helm_areas')

local data  = require('modules/custom/lua/helm_skills_data')
local spots = require('modules/custom/lua/helm_spots_data')
local marks = require('modules/custom/lua/helm_spots_marks')

xi = xi or {}
xi.helmSkills = xi.helmSkills or {}
xi.helmSkills.placed = xi.helmSkills.placed or {}

local channel      = xi.msg.channel.SYSTEM_3
local positionVar  = '[HELM]PositionIndex' -- where a point stands, as the original keeps it
local nextSwingVar = 'HelmNextSwing'
local swingWait    = 4 -- seconds: no scene holds the player here
local standing     = 5 -- points of a kind at a time
local marksFile    = 'modules/custom/lua/helm_spots_marks.lua'

local zoneNames =
{
    [xi.zone.CAPE_TERIGGAN]          = 'Cape_Teriggan',
    [xi.zone.CRAWLERS_NEST]          = 'Crawlers_Nest',
    [xi.zone.DANGRUF_WADI]           = 'Dangruf_Wadi',
    [xi.zone.DAVOI]                  = 'Davoi',
    [xi.zone.EASTERN_ALTEPA_DESERT]  = 'Eastern_Altepa_Desert',
    [xi.zone.GUSTAV_TUNNEL]          = 'Gustav_Tunnel',
    [xi.zone.KUFTAL_TUNNEL]          = 'Kuftal_Tunnel',
    [xi.zone.LABYRINTH_OF_ONZOZO]    = 'Labyrinth_of_Onzozo',
    [xi.zone.MERIPHATAUD_MOUNTAINS]  = 'Meriphataud_Mountains',
    [xi.zone.QUICKSAND_CAVES]        = 'Quicksand_Caves',
    [xi.zone.SEA_SERPENT_GROTTO]     = 'Sea_Serpent_Grotto',
    [xi.zone.THE_BOYAHDA_TREE]       = 'The_Boyahda_Tree',
    [xi.zone.THE_SANCTUARY_OF_ZITAH] = 'The_Sanctuary_of_ZiTah',
    [xi.zone.WESTERN_ALTEPA_DESERT]  = 'Western_Altepa_Desert',
}

-- name: 15 letters at most, which is what a name the client does not know can have
local kinds =
{
    [xi.helmType.HARVESTING] = { name = 'Harvesting Spot', look = 2422, tool = 'a sickle'  },
    [xi.helmType.EXCAVATION] = { name = 'Excavation Spot', look = 2424, tool = 'a pickaxe' },
    [xi.helmType.LOGGING]    = { name = 'Logging Spot',    look = 2423, tool = 'a hatchet' },
    [xi.helmType.MINING]     = { name = 'Mining Spot',     look = 2424, tool = 'a pickaxe' },
}

-- What a GM found at a place: the mark of { helm type, zone id, number }, or nil
local function markOf(helmType, zoneId, number)
    for _, mark in ipairs(marks) do
        if mark.type == helmType and mark.zone == zoneId and mark.spot == number then
            return mark
        end
    end

    return nil
end

-----------------------------------
-- The points
-----------------------------------
local function onTrigger(player, helmType)
    local rule = xi.helmSkills.ruleFor(player, helmType)
    if not rule then
        player:printToPlayer('There is nothing here for you: this character gathers by the era\'s rules.', channel)
        return
    end

    player:printToPlayer(string.format('%s is possible here if you have %s.', data.skills[helmType].name, kinds[helmType].tool), channel)
    xi.helmSkills.tellNeed(player, helmType, rule)
end

local function onTrade(player, npc, trade, helmType)
    local tool = xi.helm.dataTable[helmType].tool
    if
        not xi.helmSkills.ruleFor(player, helmType) or
        not trade:hasItemQty(tool, 1) or
        trade:getItemCount() ~= 1
    then
        onTrigger(player, helmType)
        return
    end

    local now = GetSystemTime()
    if now < player:getLocalVar(nextSwingVar) then
        player:printToPlayer('Finish this swing first.', channel)
        return
    end

    -- A swing takes its time. A character that is turned away, by its skill or by a point with nothing left, has made none.
    if xi.helm.onTrade(player, npc, trade, helmType) then
        player:setLocalVar(nextSwingVar, now + swingWait)
    end
end

local function placePoints(zone, helmType, places)
    local zoneId    = zone:getID()
    local kind      = kinds[helmType]
    local rule      = data.zones[helmType][zoneId]
    local positions = {}
    local order     = {}
    for number, place in ipairs(places) do
        local mark = markOf(helmType, zoneId, number)
        if not mark or mark.found ~= 'drop' then
            table.insert(positions, mark and mark.found == 'here' and { mark.x, mark.y, mark.z } or place)
            table.insert(order, #positions)
        end
    end

    -- The original's table takes this area in, so its own code does the swing here too.
    xi.helm.dataTable[helmType].zone[zoneId] =
    {
        obtainRate = 0, -- helm_skills.lua rolls it
        breakRate  = rule.breakRate,
        drops      = rule.drops,
        points     = positions,
    }

    local npcIds = {}
    for count = 1, math.min(standing, #positions) do
        local index = table.remove(order, math.randomInt(1, #order))
        local point = zone:insertDynamicEntity({
            objtype    = xi.objType.NPC,
            name       = string.format('Helm%s%d', data.skills[helmType].name, count),
            packetName = kind.name,
            look       = kind.look,
            x          = positions[index][1],
            y          = positions[index][2],
            z          = positions[index][3],
            rotation   = 0,
            widescan   = 0, -- like the game's own points
            onTrigger  = function(player, npc)
                onTrigger(player, helmType)
            end,

            onTrade    = function(player, npc, trade)
                onTrade(player, npc, trade, helmType)
            end,
        })

        if point then
            point:setLocalVar(positionVar, index)
            table.insert(npcIds, point:getID())
        end
    end

    xi.helmSkills.placed[helmType] = xi.helmSkills.placed[helmType] or {}
    xi.helmSkills.placed[helmType][zoneId] = npcIds
end

xi.helmSkills.openArea = function(zone)
    for helmType, areas in pairs(spots) do
        if areas[zone:getID()] then
            placePoints(zone, helmType, areas[zone:getID()])
        end
    end
end

for _, zoneName in pairs(zoneNames) do
    m:addOverride(string.format('xi.zones.%s.Zone.onInitialize', zoneName), function(zone)
        super(zone)

        if xi.helmSkills.isOn() then
            xi.helmSkills.openArea(zone)
        end
    end)
end

-- The areas with points of their own forget a visit's limits on the way out. These have no such call.
m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    if zoning and zoneNames[player:getPreviousZone()] and xi.helmSkills.isOn() then
        xi.helm.onZoneOut(player)
    end

    return super(player, firstLogin, zoning)
end)

-----------------------------------
-- !helmspots
-----------------------------------
-- Every place, area by area. Logging comes first: the least sure ones are its places in Crawlers' Nest.
local allSpots = {}
for _, helmType in ipairs({ xi.helmType.LOGGING, xi.helmType.HARVESTING, xi.helmType.EXCAVATION, xi.helmType.MINING }) do
    local zoneIds = {}
    for zoneId in pairs(spots[helmType]) do
        table.insert(zoneIds, zoneId)
    end

    table.sort(zoneIds)
    for _, zoneId in ipairs(zoneIds) do
        for number, place in ipairs(spots[helmType][zoneId]) do
            table.insert(allSpots, { type = helmType, zone = zoneId, number = number, place = place, doubt = place[4] })
        end
    end
end

local current = {} -- [player id] = index in allSpots
local markers = {} -- [helm type][zone id] = npc id of the point that shows a place

local function goTo(player, index)
    local spot   = allSpots[index]
    local mark   = markOf(spot.type, spot.zone, spot.number)
    local x      = mark and mark.x or spot.place[1]
    local y      = mark and mark.y or spot.place[2]
    local z      = mark and mark.z or spot.place[3]
    local zone   = GetZone(spot.zone)
    if not zone then
        player:printToPlayer('That area is not running on this server.', channel)
        return
    end

    current[player:getID()] = index
    markers[spot.type]      = markers[spot.type] or {}

    local marker = markers[spot.type][spot.zone] and GetNPCByID(markers[spot.type][spot.zone])
    if marker then
        marker:setPos(x, y, z, 0)
        marker:hideNPC(1) -- the client draws it afresh instead of sliding it over
    else
        marker = zone:insertDynamicEntity({
            objtype    = xi.objType.NPC,
            name       = string.format('HelmSpotCheck%d', spot.type),
            packetName = 'Spot to check',
            look       = kinds[spot.type].look,
            x          = x,
            y          = y,
            z          = z,
            rotation   = 0,
            widescan   = 0,
        })

        markers[spot.type][spot.zone] = marker:getID()
    end

    -- A few steps away on the side with the most room, facing it
    local stand = { x = x, y = y, z = z }
    local room  = 0
    for step = 0, 7 do
        local side = GetFurthestValidPosition(marker, 3, step * math.pi / 4)
        if side and marker:checkDistance(side) > room then
            stand = side
            room  = marker:checkDistance(side)
        end
    end

    local rotation = (marker:getWorldAngle(stand.x, stand.y, stand.z) + 128) % 256
    if player:getZoneID() == spot.zone then
        player:setPos(stand.x, stand.y, stand.z, rotation)
    else
        player:setPos(stand.x, stand.y, stand.z, rotation, spot.zone)
    end

    player:printToPlayer(string.format('%s, %s %d%s.%s Good? !helmspots ok, here or drop.', data.zones[spot.type][spot.zone].name,
        string.lower(data.skills[spot.type].name), spot.number, mark and string.format(' (marked %s)', mark.found) or '',
        spot.doubt and string.format(' To look at: %s.', spot.doubt) or ''), channel)
end

-- The next place without a mark: the rest of this area first, then the doubtful ones, then all others
local function nextUnchecked(from)
    local here = allSpots[from]
    local best = nil
    for index, spot in ipairs(allSpots) do
        if not markOf(spot.type, spot.zone, spot.number) then
            local rank = 3
            if here and spot.zone == here.zone and spot.type == here.type then
                rank = 1
            elseif spot.doubt then
                rank = 2
            end

            if not best or rank < best.rank then
                best = { index = index, rank = rank }
            end
        end
    end

    return best and best.index
end

local function saveMark(player, spot, found)
    local mark = markOf(spot.type, spot.zone, spot.number)
    if not mark then
        mark = { type = spot.type, zone = spot.zone, spot = spot.number }
        table.insert(marks, mark)
    end

    mark.found = found
    if found == 'here' then
        mark.x = player:getXPos()
        mark.y = player:getYPos()
        mark.z = player:getZPos()
    elseif found == 'drop' then
        mark.x, mark.y, mark.z = nil, nil, nil
    end

    table.sort(marks, function(a, b)
        if a.zone ~= b.zone then
            return a.zone < b.zone
        elseif a.type ~= b.type then
            return a.type < b.type
        end

        return a.spot < b.spot
    end)

    local lines =
    {
        '-----------------------------------',
        '-- HELM skills: what a GM found at the places in helm_spots_data.lua (written by !helmspots, custom/late/helm_areas.lua)',
        '-----------------------------------',
        '-- type and zone as in xi.helmType and xi.zone. found: ok, drop (not used), or here (moved to x, y, z)',
        '-----------------------------------',
        'return',
        '{',
    }

    for _, entry in ipairs(marks) do
        table.insert(lines, string.format('    { type = %d, zone = %d, spot = %d, found = \'%s\'%s },', entry.type, entry.zone, entry.spot, entry.found,
            entry.x and string.format(', x = %.3f, y = %.3f, z = %.3f', entry.x, entry.y, entry.z) or ''))
    end

    table.insert(lines, '}')

    local file = io.open(marksFile, 'w')
    if not file then
        player:printToPlayer(string.format('Could not write %s.', marksFile), channel)
        return false
    end

    file:write(string.format('%s\n', table.concat(lines, '\n')))
    file:close()

    return true
end

local command = {}
command.cmdprops = { permission = 1, parameters = 'si' }

command.onTrigger = function(player, action, number)
    local index = current[player:getID()]
    local spot  = index and allSpots[index]

    if action == 'next' then
        index = nextUnchecked(index)
    elseif action == 'back' and index then
        index = math.max(1, index - 1)
    elseif (action == 'ok' or action == 'here' or action == 'drop') and spot then
        if player:getZoneID() ~= spot.zone then
            player:printToPlayer('You are not at the place you are marking. !helmspots next goes on.', channel)
            return
        elseif not saveMark(player, spot, action) then
            return
        end

        player:printToPlayer(string.format('Saved: %s. %d of %d checked.', action, #marks, #allSpots), channel)
        index = nextUnchecked(index)
    else
        index = nil
        for candidate, other in ipairs(allSpots) do
            if
                other.zone == player:getZoneID() and
                other.number == number and
                string.lower(data.skills[other.type].name) == string.lower(action or '')
            then
                index = candidate
            end
        end

        if not index then
            player:printToPlayer(string.format('%d of %d places checked. !helmspots next goes to one. There: ok keeps it, here moves it to your feet, drop leaves it out. !helmspots mining 4 goes to one in this area.', #marks, #allSpots), channel)
            return
        end
    end

    if index then
        goTo(player, index)
    else
        player:printToPlayer('Every place is checked. Restart the server to use the marks.', channel)
    end
end

xi.module.registerCommand('helmspots', command)

return m
