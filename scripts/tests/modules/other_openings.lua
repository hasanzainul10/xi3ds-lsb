-----------------------------------
-- Visit every standard starting district outside Bastok.
-----------------------------------
describe('Windurst and San dOria opening cutscenes', function()
    local previous
    before_each(function()
        previous = xi.settings.main.NEW_CHARACTER_CUTSCENE
        xi.settings.main.NEW_CHARACTER_CUTSCENE = 1
    end)

    after_each(function()
        xi.settings.main.NEW_CHARACTER_CUTSCENE = previous
    end)

    for _, route in ipairs({
        { xi.nation.SANDORIA, xi.zone.NORTHERN_SAN_DORIA, 535 },
        { xi.nation.SANDORIA, xi.zone.SOUTHERN_SAN_DORIA, 503 },
        { xi.nation.SANDORIA, xi.zone.PORT_SAN_DORIA,     500 },
        { xi.nation.WINDURST, xi.zone.WINDURST_WATERS,    531 },
        { xi.nation.WINDURST, xi.zone.WINDURST_WOODS,     367 },
        { xi.nation.WINDURST, xi.zone.PORT_WINDURST,      305 },
    }) do
        local nation, area, event = unpack(route)
        it('returns control and grants one coupon for zone ' .. area, function()
            local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
            p:setNation(nation)
            p:setCharVar('HQuest[newCharacterCS]nations', 0)
            p:setCharVar('HQuest[newCharacterCS]notSeen', 1)
            p:gotoZone(area)
            p.events:expect({ eventId = event, finishOption = 0 })
            p.events:expectNotInEvent()
            assert(p:getCharVar('HQuest[newCharacterCS]notSeen') == 0)
            assert(utils.mask.getBit(p:getCharVar('HQuest[newCharacterCS]nations'), nation))
            assert(p:getItemCount(xi.item.ADVENTURER_COUPON) == 1)
            p:gotoZone(xi.zone.WEST_RONFAURE)
            p:gotoZone(area)
            p.events:expectNotInEvent()
            assert(p:getItemCount(xi.item.ADVENTURER_COUPON) == 1)
        end)
    end
end)
