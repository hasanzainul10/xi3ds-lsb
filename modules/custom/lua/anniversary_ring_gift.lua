-----------------------------------
-- XI: Forever Offline (2026-12-13, Hurami: "everyone should get the anniversary ring, send another copy if we need to")
--
-- Every player character that holds no Anniversary Ring in any bag, storage or wardrobe gets one in the delivery box
-- at its next log in, once. Hardcore and Randomized characters too (items the server sends reach them; only
-- player-to-player sending is closed to them), so characters that missed the opening-cutscene ring (TOS King Tae's
-- remade Silver character, the v0.4.21 Windows update that moved two server files away) have one again.
-- A character that still has its ring is only marked. Not given: to bot players.
-- Marker: char var [Gift]AnniRing1213 (1 = checked or sent). A clear failure (2 = no such player, 3 = no such item,
-- 4 = database error) is tried again at the next log in.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('anniversary_ring_gift')

local ITEM  = 15793 -- Anniversary Ring
local GIVEN = '[Gift]AnniRing1213'

local function isBot(player)
    if player:getCharVar('[Bot]Started') ~= 0 then
        return true
    end

    return BotIsBot ~= nil and BotIsBot(player:getID()) and true or false
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if zoning or player:getCharVar(GIVEN) ~= 0 or isBot(player) then
        return result
    end

    -- A brand-new character gets its ring from the opening cutscene (anniversary_ring.lua); this is for everyone else.
    if firstLogin then
        return result
    end

    -- marked first, so a send can never repeat at every log in
    player:setCharVar(GIVEN, 1)
    if player:hasItem(ITEM) then
        return result
    end

    local code = tonumber(SendItemToDeliveryBox(player:getName(), ITEM, 1, 'Forever Offline'))
    if code ~= nil and code >= 2 then
        player:setCharVar(GIVEN, 0)
        print(string.format('[anniversary_ring_gift] delivery box send for %s failed (code %d)', player:getName(), code))
    else
        player:printToPlayer('A gift from the XI: Forever Offline team is waiting in your delivery box: an Anniversary Ring.', xi.msg.channel.SYSTEM_3)
    end

    return result
end)

return m
