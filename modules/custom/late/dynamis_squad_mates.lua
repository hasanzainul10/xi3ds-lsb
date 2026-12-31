-----------------------------------
-- New squad mates in Dynamis (XI: Forever Offline, 2026-12-15, Discord Syfin)
--
-- In Dynamis - Bastok every New squad mate was sent to Bastok Mines 30-40 s after it came in, again after re-entry
-- and with a new hourglass. The era zone tick (scripts/globals/dynamis/dynamis_system.lua) asks
-- xi.dynamis.hasHourglass for every character inside every 10 s; that looks for a Perpetual Hourglass of this run in
-- the character's own items and ejects whoever has none. A mate's body follows its player in and holds no glass.
--
-- Here a squad mate's body passes that check while its player is in the same Dynamis zone and holds a glass of this
-- run (or is a GM, whom the tick never checks). Nothing goes into the mate's bag (it may be full) and nothing is kept
-- per run: every entry and every new hourglass is judged by the player's glass at that moment. A mate whose player
-- left, or whose player's glass is not for this run, gets the normal check and is ejected like anyone.
--
-- The era files are loaded by phoenix/dynamis/lua/ (modules/init.txt); custom/late is loaded last, so this wraps the
-- era hasHourglass. It only ever returns true early or hands the call on, so it stacks with another wrap.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('dynamis_squad_mates')

-- the player holding this squad mate's body, when that player may pass for it in this run; nil otherwise
local function vouchingOwner(player, expectedStartTime, expectedZoneId, zoneExpiration, recheckPersonalGlass)
    local members = xi.v2 ~= nil and xi.v2.member or nil
    if members == nil or type(members.heldBy) ~= 'function' then
        return nil
    end

    local ownerId = tonumber(members.heldBy(player)) or 0
    if ownerId <= 0 or ownerId == player:getID() then
        return nil
    end

    local owner = GetPlayerByID(ownerId)
    if
        owner == nil or
        owner:getZoneID() ~= player:getZoneID() or
        owner:getZoneID() ~= expectedZoneId or
        (tonumber(expectedStartTime) or 0) == 0 or
        (tonumber(zoneExpiration) or 0) <= GetSystemTime()
    then
        return nil
    end

    if xi.dynamis.isGM ~= nil and xi.dynamis.isGM(owner) then
        return owner
    end

    -- Admission may have restored the held body's own glass during grace.
    -- The ordinary check already accepts it. Keep that check responsible for
    -- refreshing its extension and only inspect the glass in the timer.
    if recheckPersonalGlass and #xi.dynamis.getMatchingGlasses(player, expectedZoneId, expectedStartTime) > 0 then
        return owner
    end

    -- read only (hasHourglass on the owner would eject the owner)
    if #xi.dynamis.getMatchingGlasses(owner, expectedZoneId, expectedStartTime) > 0 then
        return owner
    end

    return nil
end

m:addOverride('xi.dynamis.hasHourglass', function(player, expectedStartTime, expectedZoneId, zoneExpiration)
    local ok, owner = pcall(vouchingOwner, player, expectedStartTime, expectedZoneId, zoneExpiration)
    if ok and owner ~= nil then
        return true
    end

    return super(player, expectedStartTime, expectedZoneId, zoneExpiration)
end)

-- A mate can get its owner's clearance back between the warning and the grace timer.
-- Recheck that same run when the timer fires. Forced removal has no grace timer.
m:addOverride('xi.dynamis.executeGracePeriodEject', function(player, zoneId)
    local startKey = string.format('[DYNA]StartTime_%s', zoneId)
    local startTime = GetServerVariable(startKey)

    return super(player, zoneId, function(member)
        if startTime == 0 or GetServerVariable(startKey) ~= startTime then
            return false
        end

        local expiry = GetServerVariable(string.format('[DYNA]ExpirationTime_%s', zoneId))
        return vouchingOwner(member, startTime, zoneId, expiry, true) ~= nil
    end)
end)

-- (2026-12-19, Discord Albe: "if you dismiss all and call all without anybody dead in Dynamis they all come back with
-- raise sickness") the era rule gives 10 minutes of Weakness to a character that comes back into a run it already
-- entered (dynamis_system.lua onRunEntry, REENTRY_WEAKNESS): it stops a player leaving and coming back. A New squad
-- mate's body logs out when it is dismissed and logs in again when it is called, so every call after the first was a
-- re-entry; a bot player in your party that fell came back from its Home Point the same way. The owner's choice: no bot
-- body gets it (squad mates and bot players alike). Their way back is limited by the squad call timer instead.
-- (2026-12-19, the owner's call/death timer decisions, Q1) except one that walked out of the run with its player: most
-- Dynamis entrances are in or beside a town, where the call/death timer ends, so a member that left alive and came back
-- in would skip its timer. Such a body is marked when it arrives outside ([DYNA]LeftRun_<zone> = the run's start, below)
-- and gets the era's re-entry Weakness as its player does, unless the call/death timer is 0. A body dismissed and called
-- back while its player stayed inside (it logged out), or one that fell and came back from its Home Point, is not marked.
m:addOverride('xi.dynamis.zoneOnZoneInEra', function(player, prevZone)
    if type(BotIsBot) == 'function' and BotIsBot(player:getID()) then
        local zoneId = player:getZoneID()
        local left = string.format('[DYNA]LeftRun_%s', zoneId)
        local startTime = GetServerVariable(string.format('[DYNA]StartTime_%s', zoneId))
        local marked = startTime ~= 0 and player:getCharVar(left) == startTime
        local timer = rawget(xi, 'callTimer')
        if marked then
            player:setCharVar(left, 0)
        end

        if not (marked and type(timer) == 'table' and timer.baseSeconds() > 0) then
            player:setCharVar(string.format('[DYNA]EnteredRun_%s', zoneId), 0)
        end
    end

    return super(player, prevZone)
end)

-- (Q1) a bot body arrives outside a running Dynamis it was in, alive and by a change of area (not a log in, not its Home
-- Point after a fall: bots.lua and squad_recruits.lua flag that trip, [Bot]HomeTrip), where its player is: it walked out of
-- the run with its player
local markLeftRun
markLeftRun = function(player, again)
    local timer = rawget(xi, 'callTimer')
    if type(timer) ~= 'table' then
        return
    end

    -- (the Home Point flag is used up at every arrival)
    local homeTrip = not again and player:getCharVar(timer.HOME_TRIP) ~= 0
    if homeTrip then
        player:setCharVar(timer.HOME_TRIP, 0)
    end

    local prev = tonumber(player:getPreviousZone()) or 0
    local info = xi.dynamis ~= nil and xi.dynamis.dynaInfoEra or nil
    if type(info) ~= 'table' or info[prev] == nil or prev == player:getZoneID() then
        return
    end

    local startTime = GetServerVariable(string.format('[DYNA]StartTime_%s', prev))
    if startTime == 0 or homeTrip or player:getHP() == 0 then
        return
    end

    -- (2026-12-19, soak) a bot player in your party: its party may not be linked again yet as it arrives (call_timer.lua
    -- T.playerOf then asks its brain); not found, it is looked at once more a few seconds later
    local owner = timer.playerOf(player)
    if owner == nil and not again then
        player:timer(3000, function(bot)
            local ok, err = pcall(markLeftRun, bot, true)
            if not ok then
                print(string.format('[dynamis_squad_mates] left run: %s', tostring(err)))
            end
        end)

        return
    end

    if owner == nil or owner:getZoneID() ~= player:getZoneID() then
        return
    end

    player:setCharVar(string.format('[DYNA]LeftRun_%s', prev), startTime, startTime + 86400)
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if type(BotIsBot) == 'function' and BotIsBot(player:getID()) then
        -- (a log in is no walk out; it ends a Home Point flag left over)
        local ok, err = pcall(function()
            if zoning then
                markLeftRun(player)
            elseif rawget(xi, 'callTimer') ~= nil and player:getCharVar(xi.callTimer.HOME_TRIP) ~= 0 then
                player:setCharVar(xi.callTimer.HOME_TRIP, 0)
            end
        end)

        if not ok then
            print(string.format('[dynamis_squad_mates] left run: %s', tostring(err)))
        end
    end

    return result
end)

return m
