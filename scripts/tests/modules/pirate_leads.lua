-----------------------------------
-- Port Bastok leads between Ryoma and the Altepa encounter.
-----------------------------------
describe('20 in Pirate Years in Port Bastok', function()
    local function ninja(step)
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.SOUTH_GUSTABERG, job = xi.job.NIN, level = 55 })
        p:setCharVar('HQuest[newCharacterCS]notSeen', 0)
        p:gotoZone(xi.zone.PORT_BASTOK)
        p:completeQuest(xi.questLog.BASTOK, xi.quest.id.bastok.AYAME_AND_KAEDE)
        p:addQuest(xi.questLog.OUTLANDS, xi.quest.id.outlands.TWENTY_IN_PIRATE_YEARS)
        p:setCharVar('twentyInPirateYearsCS', step)
        return p
    end

    it('follows the lead from Kagetora straight to Ensetsu', function()
        local p = ninja(1)
        p.entities:gotoAndTrigger('Kagetora', { eventId = 261 })
        assert(p:getCharVar('twentyInPirateYearsCS') == 2)
        p.entities:gotoAndTrigger('Ensetsu', { eventId = 262 })
        assert(p:getCharVar('twentyInPirateYearsCS') == 3)
    end)

    it('sends a returning Ninja to Altepa on the first conversation', function()
        local p = ninja(2)
        p.entities:gotoAndTrigger('Ensetsu', { eventId = 262 })
        assert(p:getCharVar('twentyInPirateYearsCS') == 3)
    end)

    it('recognizes the Trick Box on return', function()
        local p = ninja(4)
        p:addKeyItem(xi.keyItem.TRICK_BOX)
        p.entities:gotoAndTrigger('Ensetsu', { eventId = 263 })
        assert(p:hasKeyItem(xi.keyItem.TRICK_BOX))
    end)

    it('still gives both ordinary greetings before the quests', function()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.SOUTH_GUSTABERG })
        p:setCharVar('HQuest[newCharacterCS]notSeen', 0)
        p:gotoZone(xi.zone.PORT_BASTOK)
        p.entities:gotoAndTrigger('Kagetora', { eventId = 23 })
        p.entities:gotoAndTrigger('Ensetsu', { eventId = 27 })
    end)
end)
