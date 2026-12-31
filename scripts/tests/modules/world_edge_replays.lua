-----------------------------------
-- Exercise the zone line, the NPC handlers and a recycled item with simulated clients.
-----------------------------------
local ffi = require('ffi')

describe('Bastok Mines own Mog House exit', function()
    it('sends the owner back to the Mines exit strip', function()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.SOUTH_GUSTABERG })
        p:setCharVar('HQuest[newCharacterCS]notSeen', 0)
        p:gotoZone(xi.zone.BASTOK_MINES)
        p:setNation(xi.nation.BASTOK)
        p:gotoMogHouse(xi.zone.BASTOK_MINES)
        if p:isInEvent() then
            p.events:finish()
        end

        assert(p:inMogHouse(xi.mogHouse.OWN))
        local packet = ffi.new('uint8_t[24]')
        ffi.copy(packet + 4, 'zmrq', 4)
        p.packets:send(0x05E, packet, assert(ffi.sizeof(packet)))
        for _ = 1, 4 do
            xi.test.world:skipTime(1)
        end

        assert(p:getZoneID() == xi.zone.BASTOK_MINES and not p:inMogHouse())
        assert(math.abs(p:getXPos() - 117) < 0.1 and math.abs(p:getYPos() - 0.99) < 0.1)
        assert(p:getZPos() >= -77 and p:getZPos() <= -67)
    end)
end)

describe('Moonlit Path NPC exchange', function()
    it('accepts at Leepe-Hoppe and exchanges the last whisper after the Kazham fork', function()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_SARUTABARUTA })
        p:setCharVar('HQuest[newCharacterCS]notSeen', 0)
        p:gotoZone(xi.zone.WINDURST_WATERS)
        p:setFame(xi.fameArea.WINDURST, xi.data.fame.rankPoints[9])
        p.entities:gotoAndTrigger('Leepe-Hoppe', { eventId = 842, finishOption = 2 })
        p.assert:hasQuest(xi.questLog.WINDURST, xi.quest.id.windurst.THE_MOONLIT_PATH)
        p:gotoZone(xi.zone.KAZHAM)
        p.entities:gotoAndTrigger('Ronta-Onta', { eventId = 270, finishOption = 1 })
        assert(p:hasKeyItem(xi.keyItem.TUNING_FORK_OF_FIRE))
        p:delKeyItem(xi.keyItem.TUNING_FORK_OF_FIRE)
        p:addKeyItem(xi.keyItem.WHISPER_OF_FLAMES)
        p:addKeyItem(xi.keyItem.WHISPER_OF_TREMORS)
        p:addKeyItem(xi.keyItem.WHISPER_OF_TIDES)
        p:addKeyItem(xi.keyItem.WHISPER_OF_GALES)
        p:addKeyItem(xi.keyItem.WHISPER_OF_FROST)
        p:gotoZone(xi.zone.WINDURST_WATERS)
        p.entities:gotoAndTrigger('Leepe-Hoppe', { eventId = 843 })
        p:addKeyItem(xi.keyItem.WHISPER_OF_STORMS)
        p.entities:gotoAndTrigger('Leepe-Hoppe', { eventId = 844, finishOption = 0 })
        assert(p:hasKeyItem(xi.keyItem.MOON_BAUBLE))
        assert(not p:hasKeyItem(xi.keyItem.WHISPER_OF_FLAMES))
    end)
end)

describe('Little Comet after recycling', function()
    it('moves a partial stack back, sorts and uses one from the restored stack', function()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
        xi.test.world:skipTime(5)
        p:addItem(xi.item.LITTLE_COMET, 3)
        local slot = p:findItem(xi.item.LITTLE_COMET):getSlotID()
        p.actions:dropItem(xi.inv.INVENTORY, slot, 1)
        xi.test.world:tick()
        p.actions:moveItem(xi.inv.RECYCLE_BIN, 1, xi.inv.INVENTORY, 1)
        xi.test.world:tick()
        p.actions:sortContainer(xi.inv.INVENTORY)
        xi.test.world:tick()
        local stack = p:findItem(xi.item.LITTLE_COMET, xi.inv.INVENTORY)
        assert(stack and stack:getQuantity() == 3)
        p.actions:useItem(p, stack:getSlotID())
        for _ = 1, 6 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end

        assert(p:getItemCount(xi.item.LITTLE_COMET) == 2)
    end)
end)
