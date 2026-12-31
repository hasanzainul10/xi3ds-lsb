-----------------------------------
-- Confirm that hidden rewards never consume the moon whisper.
-----------------------------------
local moduleTest = require('scripts.tests.helpers.modules')

describe('Era Moonlit Path reward eligibility', function()
    local function eligible(repeatQuest, job)
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WINDURST_WATERS, job = job, level = 75 })
        player:addQuest(xi.questLog.WINDURST, xi.quest.id.windurst.THE_MOONLIT_PATH)
        player:addKeyItem(xi.keyItem.WHISPER_OF_THE_MOON)
        local quest = moduleTest.container('scripts/quests/windurst/The_Moonlit_Path')
        if repeatQuest then
            quest:setVar(player, 'Repeat', 1)
        end

        return player, quest.sections[2][xi.zone.WINDURST_WATERS]
    end

    for _, event in ipairs({ 846, 850 }) do
        it('retains the whisper for a hidden mount at event ' .. event, function()
            local p, waters = eligible(event == 850, xi.job.WAR)
            p:addKeyItem(xi.keyItem.TRAINERS_WHISTLE)
            local offer = waters['Leepe-Hoppe'].onTrigger(p, nil)
            assert(offer.id == event and utils.mask.getBit(offer.options[5], 7))
            waters.onEventFinish[event](p, event, 8, nil)
            assert(not p:hasKeyItem(xi.keyItem.FENRIR_WHISTLE), 'an era-hidden mount was granted')
            assert(p:hasKeyItem(xi.keyItem.WHISPER_OF_THE_MOON))
            waters.onEventFinish[event](p, event, 1, nil)
            assert(p:hasItem(xi.item.FENRIRS_STONE) and not p:hasKeyItem(xi.keyItem.WHISPER_OF_THE_MOON))
        end)

        it('retains the whisper for a hidden pact at event ' .. event, function()
            local p, waters = eligible(event == 850, xi.job.WAR)
            assert(not p:hasJob(xi.job.SMN))
            local offer = waters['Leepe-Hoppe'].onTrigger(p, nil)
            assert(offer.id == event and utils.mask.getBit(offer.options[5], 6))
            waters.onEventFinish[event](p, event, 7, nil)
            assert(not p:hasSpell(xi.magic.spell.FENRIR), 'a hidden pact was granted')
            assert(p:hasKeyItem(xi.keyItem.WHISPER_OF_THE_MOON))
        end)
    end

    it('awards the available pact to a Summoner', function()
        local p, waters = eligible(false, xi.job.SMN)
        local offer = waters['Leepe-Hoppe'].onTrigger(p, nil)
        assert(not utils.mask.getBit(offer.options[5], 6))
        waters.onEventFinish[846](p, 846, 7, p.entities:get('Leepe-Hoppe'))
        assert(p:hasSpell(xi.magic.spell.FENRIR))
        assert(not p:hasKeyItem(xi.keyItem.WHISPER_OF_THE_MOON))
    end)
end)
