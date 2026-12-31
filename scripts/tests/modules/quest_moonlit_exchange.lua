-----------------------------------
-- The Moonlit Path exchanges six trial whispers for a bauble, then a moon whisper for a reward.
-----------------------------------
local moduleTest = require('scripts.tests.helpers.modules')

describe('The Moonlit Path exchanges', function()
    it('rechecks all six whispers and preserves the moon whisper on a refused reward', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WINDURST_WATERS })
        local quest  = moduleTest.container('scripts/quests/windurst/The_Moonlit_Path')
        local waters = quest.sections[2][xi.zone.WINDURST_WATERS]
        local win    = quest.sections[2][xi.zone.FULL_MOON_FOUNTAIN].onEventFinish[32001]
        local whispers =
        {
            xi.keyItem.WHISPER_OF_FLAMES,
            xi.keyItem.WHISPER_OF_TREMORS,
            xi.keyItem.WHISPER_OF_TIDES,
            xi.keyItem.WHISPER_OF_GALES,
            xi.keyItem.WHISPER_OF_FROST,
            xi.keyItem.WHISPER_OF_STORMS,
        }

        player:addQuest(xi.questLog.WINDURST, xi.quest.id.windurst.THE_MOONLIT_PATH)
        for _, whisper in ipairs(whispers) do
            player:addKeyItem(whisper)
        end

        assert(waters['Leepe-Hoppe'].onTrigger(player, nil).id == 844)
        waters.onEventFinish[844](player, 844, -1, nil)
        for _, whisper in ipairs(whispers) do
            assert(player:hasKeyItem(whisper), 'cancelling lost a whisper')
        end

        player:delKeyItem(xi.keyItem.WHISPER_OF_GALES)
        waters.onEventFinish[844](player, 844, 0, nil)
        assert(not player:hasKeyItem(xi.keyItem.MOON_BAUBLE))
        for _, whisper in ipairs(whispers) do
            if whisper ~= xi.keyItem.WHISPER_OF_GALES then
                assert(player:hasKeyItem(whisper), 'a partial set was consumed')
            end
        end

        player:addKeyItem(xi.keyItem.WHISPER_OF_GALES)
        waters.onEventFinish[844](player, 844, 0, nil)
        assert(player:hasKeyItem(xi.keyItem.MOON_BAUBLE))
        for _, whisper in ipairs(whispers) do
            assert(not player:hasKeyItem(whisper))
        end

        win(player, 32001, 0, nil)
        assert(player:hasKeyItem(xi.keyItem.MOON_BAUBLE))
        player:setLocalVar('battlefieldWin', xi.battlefield.id.MOONLIT_PATH)
        win(player, 32001, 0, nil)
        assert(not player:hasKeyItem(xi.keyItem.MOON_BAUBLE))
        assert(player:hasKeyItem(xi.keyItem.WHISPER_OF_THE_MOON))

        for _ = 1, player:getFreeSlotsCount() do
            player:addItem(xi.item.BRONZE_DAGGER)
        end

        assert(player:getFreeSlotsCount() == 0)
        waters.onEventFinish[846](player, 846, 1, nil)
        assert(player:hasKeyItem(xi.keyItem.WHISPER_OF_THE_MOON))
        assert(not player:hasItem(xi.item.FENRIRS_STONE))
        assert(not player:hasCompletedQuest(xi.questLog.WINDURST, xi.quest.id.windurst.THE_MOONLIT_PATH))
        player:delItem(xi.item.BRONZE_DAGGER, 1)
        waters.onEventFinish[846](player, 846, 1, nil)
        assert(player:hasItem(xi.item.FENRIRS_STONE))
        assert(not player:hasKeyItem(xi.keyItem.WHISPER_OF_THE_MOON))
        assert(player:hasCompletedQuest(xi.questLog.WINDURST, xi.quest.id.windurst.THE_MOONLIT_PATH))
    end)
end)
