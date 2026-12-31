-----------------------------------
-- Dynamis Hourglass functions
-----------------------------------
xi = xi or {}
xi.dynamis = xi.dynamis or {}

xi.dynamis.makeGlass = function(player, zoneId, startTime, endTime)
    xi.dynamis.debugPrint(string.format('------------xi.dynamis.makeGlass------------'))
    xi.dynamis.debugPrint(string.format('Making glass for player %s | Start Time %s | End Time %s', player:getName(), startTime, endTime))

    player:addItem({
        id = xi.item.PERPETUAL_HOURGLASS,
        quantity = 1,
        exdata =
        {
            flags     = 0x01,
            startTime = startTime,
            endTime   = endTime,
            zoneId    = zoneId,
        },
    })
end

xi.dynamis.voidGlass = function(player, glassObj)
    glassObj:setExData({ flags = 0, startTime = 0, endTime = 0, zoneId = 0 })
end

-- Reads a given Perpetual Hourglass and returns the start time, end time, zone ID, and token
xi.dynamis.decypherGlass = function(glassObj)
    local exData = glassObj and glassObj:getExData()

    xi.dynamis.debugPrint(string.format('------------xi.dynamis.decypherGlass------------'))
    xi.dynamis.debugPrint('Decyphering glass with exData: ' .. tostring(exData))

    if
        not exData or
        not exData.startTime or
        not exData.endTime or
        not exData.zoneId or
        exData.endTime <= GetSystemTime() -- If glass is expired
    then
        return { startTime = 0, endTime = 0, zoneId = 0 }
    end

    return { startTime = exData.startTime, endTime = exData.endTime, zoneId = exData.zoneId }
end

-- A glass belongs to the run whose start time and zone it was minted with. The server's
-- expiration is the truth for how long that run has left, so a glass that missed a time
-- extension (its owner was outside the zone) is refreshed here rather than rejected.
local function validateHourglass(glassObj, runStartTime, runZoneId, runEndTime)
    local exData = glassObj and glassObj:getExData()

    if
        not exData or
        runStartTime == 0 or
        exData.startTime ~= runStartTime or
        exData.zoneId ~= runZoneId or
        runEndTime <= GetSystemTime()
    then
        return false
    end

    if exData.endTime ~= runEndTime then
        exData.endTime = runEndTime
        glassObj:setExData(exData)
    end

    return true
end

-- Pull the run's current expiration onto a glass so item checks see extensions made while its owner was away
local function refreshGlass(glassObj)
    local exData = glassObj and glassObj:getExData()
    if not exData or not exData.zoneId or not exData.startTime then
        return
    end

    local runStartTime = GetServerVariable(string.format('[DYNA]StartTime_%s', exData.zoneId))
    local runEndTime   = GetServerVariable(string.format('[DYNA]ExpirationTime_%s', exData.zoneId))
    validateHourglass(glassObj, runStartTime, exData.zoneId, runEndTime)
end

-- Verify hourglass trade and determine if NEW or REGISTERED
xi.dynamis.verifyTradeHourglass = function(player, zoneId, glassObj)
    local dynaZone = xi.dynamis.entryInfoEra[zoneId].dynaZone
    -- Check if the zone is valid for Dynamis
    if not dynaZone then
        return xi.dynamis.hourglassTradeResult.INVALID
    end

    xi.dynamis.debugPrint(string.format('------------xi.dynamis.verifyTradeHourglass------------'))

    local expectedStartTime = GetServerVariable(string.format('[DYNA]StartTime_%s', dynaZone))
    local expectedEndTime   = GetServerVariable(string.format('[DYNA]ExpirationTime_%s', dynaZone))
    xi.dynamis.debugPrint(string.format('Verifying hourglass trade for player %s in zone %s. Expected startTime: %s, expected endTime: %s', player:getName(), dynaZone, expectedStartTime, expectedEndTime))

    -- Validate the traded hourglass, not just any hourglass the player owns.
    if not validateHourglass(glassObj, expectedStartTime, dynaZone, expectedEndTime) then
        return xi.dynamis.hourglassTradeResult.INVALID
    end

    xi.dynamis.debugPrint('Player has a valid perpetual hourglass for this Dynamis zone')
    xi.dynamis.debugPrint(string.format('Checking if player %s is already registered for this session', player:getName()))

    -- Check if player is already registered in this session
    local instanceId   = GetServerVariable(string.format('[DYNA]InstanceID_%s', dynaZone))
    local participants = xi.dynamis.getParticipants(instanceId)
    if participants[player:getID()] then
        -- Player is already registered
        xi.dynamis.debugPrint(string.format('Player %s is already registered for this session', player:getName()))
        return xi.dynamis.hourglassTradeResult.REGISTERED
    end

    return xi.dynamis.hourglassTradeResult.NEW
end

local function updatePlayerHourglassExdata(player, expectedStartTime, expectedZoneId, zoneExpiration)
    local perpetualHourglass = xi.item.PERPETUAL_HOURGLASS

    xi.dynamis.debugPrint(string.format('------------updatePlayerHourglassExdata------------'))
    xi.dynamis.debugPrint(string.format('updatePlayerHourglassExdata - expectedStartTime: %s, expectedZoneId: %s, zoneExpiration: %s', expectedStartTime, expectedZoneId, zoneExpiration))

    for _, item in ipairs(player:findItems(perpetualHourglass)) do
        local exdata = item:getExData()
        local startTime = exdata and exdata.startTime or 0
        local zoneId    = exdata and exdata.zoneId or 0

        xi.dynamis.debugPrint(string.format('Found hourglass with exdata: startTime=%s, endTime=%s, zoneId=%s', startTime, exdata and exdata.endTime or 0, zoneId))

        -- Verify this is the correct hourglass by checking startTime and zoneId
        if
            exdata and
            startTime == expectedStartTime and
            zoneId == expectedZoneId
        then
            xi.dynamis.debugPrint(string.format('Hourglass validated. Updating exdata endTime from %s to %s', exdata.endTime, zoneExpiration))
            exdata.endTime = zoneExpiration

            item:setExData(exdata)
        else
            xi.dynamis.debugPrint(string.format('Hourglass mismatch. Expected startTime: %s, got: %s. Expected zoneId: %s, got: %s', expectedStartTime, startTime, expectedZoneId, zoneId))
        end
    end
end

xi.dynamis.updatePlayerHourglass = function(player)
    if not player:hasItem(xi.item.PERPETUAL_HOURGLASS) then
        xi.dynamis.debugPrint('Player does not have a perpetual hourglass, skipping update')
        return
    end

    local zoneId = player:getZoneID()

    if not player:isInDynamis() then
        zoneId = xi.dynamis.entryInfoEra[zoneId].dynaZone
    end

    -- Grab the vars from the new updated vars in order to update the glass.
    local zoneStartTime  = GetServerVariable(string.format('[DYNA]StartTime_%s', zoneId))
    local zoneExpiration = GetServerVariable(string.format('[DYNA]ExpirationTime_%s', zoneId))

    xi.dynamis.debugPrint(string.format('------------xi.dynamis.updatePlayerHourglass------------'))
    xi.dynamis.debugPrint(string.format('Updating player hourglass with StartTime %s | EndTime %s', zoneStartTime, zoneExpiration))
    xi.dynamis.debugPrint(string.format('DEBUG: zoneExpiration retrieved from server variable: %s', zoneExpiration))

    -- Update hourglass exdata with new timepoint
    updatePlayerHourglassExdata(player, zoneStartTime, zoneId, zoneExpiration)
end

-- This updates the players hourglass if you are outside dynamis
xi.dynamis.updatePlayerHourglassForAll = function(zone)
    local zoneId        = zone:getID()
    local parentZone    = GetZone(xi.dynamis.dynaIDLookup[zoneId].entryZone)

    if not parentZone then
        return
    end

    local playersInZone = parentZone:getPlayers()
    for _, player in pairs(playersInZone) do
        xi.dynamis.updatePlayerHourglass(player)
    end
end

xi.dynamis.hasHourglass = function(player, expectedStartTime, expectedZoneId, zoneExpiration)
    local zoneId = player:getZoneID()

    for _, item in ipairs(player:findItems(xi.item.PERPETUAL_HOURGLASS)) do
        if validateHourglass(item, expectedStartTime, expectedZoneId, zoneExpiration) then
            return true
        end
    end

    xi.dynamis.debugPrint(string.format('Player %s does not have a matching active hourglass', player:getName()))

    if xi.dynamis.isGM(player) then
        player:setCharVar(string.format('[DYNA]EjectPlayer_%s', zoneId), zoneExpiration) -- Player is a GM and can bypass the hourglass requirement.
    else
        xi.dynamis.debugPrint(string.format('Ejecting player: %s', player:getName()))
        xi.dynamis.ejectPlayer(player)
    end

    return false
end

xi.dynamis.getMatchingGlasses = function(player, zoneId, startTime)
    local matchingGlasses = { }

    for _, item in ipairs(player:findItems(xi.item.PERPETUAL_HOURGLASS)) do
        local exData = item:getExData()
        if
            exData and
            exData.zoneId == zoneId and
            exData.startTime == startTime
        then
            table.insert(matchingGlasses, item)
        end
    end

    return matchingGlasses
end

xi.dynamis.isGlassExpired = function(glassObj)
    local glassData = xi.dynamis.decypherGlass(glassObj)
    if glassData.endTime > GetSystemTime() then
        return false
    end

    xi.dynamis.debugPrint(string.format('Glass is expired. Current time: %s, glass expiration time: %s', GetSystemTime(), glassData.endTime))
    return true
end

xi.dynamis.onGlassCheck = function(player, glassObj)
    xi.dynamis.debugPrint('onGlassCheck called')
    if not glassObj then
        return xi.msg.basic.ITEM_UNABLE_TO_USE
    end

    xi.dynamis.debugPrint('Glass object found, checking validity')
    refreshGlass(glassObj)
    if xi.dynamis.isGlassExpired(glassObj) then
        xi.dynamis.voidGlass(player, glassObj)
        return xi.msg.basic.ITEM_UNABLE_TO_USE
    end

    xi.dynamis.debugPrint('Glass is valid, allowing use')
    if player:getFreeSlotsCount() <= 1 then -- <= 1 is not a typo -- see onGlassUse
        return xi.msg.basic.ITEM_NO_USE_INVENTORY
    end

    xi.dynamis.debugPrint('Player has enough inventory space, allowing use')
    return 0
end

xi.dynamis.onGlassUse = function(player, glassObj)
    xi.dynamis.debugPrint('onGlassUse called')
    if not glassObj then
        return
    end

    local glassData = xi.dynamis.decypherGlass(glassObj)
    if
        not glassData or
        glassData.endTime < GetSystemTime()
    then
        xi.dynamis.voidGlass(player, glassObj)
        return
    end

    -- Using the glass consumes it, so we need to make two new ones
    for _ = 1, 2 do
        if player:getFreeSlotsCount() == 0 then
            break
        end

        xi.dynamis.makeGlass(player, glassData.zoneId, glassData.startTime, glassData.endTime)
    end
end

xi.dynamis.onGlassDrop = function(player, glassObj)
    -- If the player is not in dynamis return
    if not xi.dynamis.isValidDynamisZone(player:getZoneID()) then
        return
    end

    -- A glass from a different zone or an older run did not grant this clearance.
    local zoneId    = player:getZoneID()
    local startTime = GetServerVariable(string.format('[DYNA]StartTime_%s', zoneId))
    local exData    = glassObj and glassObj:getExData()
    if not exData or startTime == 0 or exData.zoneId ~= zoneId or exData.startTime ~= startTime then
        return
    end

    if #xi.dynamis.getMatchingGlasses(player, zoneId, startTime) == 0 then
        xi.dynamis.debugPrint('------------onGlassDrop------------')
        xi.dynamis.debugPrint('Ejecting Player: ' .. player:getName())
        xi.dynamis.ejectPlayer(player)
    end
end
