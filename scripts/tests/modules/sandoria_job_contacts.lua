-----------------------------------
-- The Holy Crest, Knight Stalker and A Boy's Dream share NPCs with ambient dialogue.
-----------------------------------
describe('San d Oria job quest contacts', function()
    local function student(zone, job)
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = job, level = 60 })
        p:setCharVar('HQuest[newCharacterCS]notSeen', 0)
        p:gotoZone(zone)
        p:completeQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.FATHER_AND_SON)
        p:completeQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.A_SQUIRES_TEST)
        p:completeQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.A_SQUIRES_TEST_II)
        return p
    end

    it('follows the first Holy Crest lead at Novalmauge', function()
        local p = student(xi.zone.BOSTAUNIEUX_OUBLIETTE, xi.job.WAR)
        p:completeQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.THE_RUMOR)
        p:setCharVar('TheHolyCrest_Event', 1)
        p.entities:gotoAndTrigger('Novalmauge', { eventId = 6 })
        assert(p:getCharVar('TheHolyCrest_Event') == 2)
        p.entities:gotoAndTrigger('Novalmauge', { eventId = 7 })
        assert(p:getCharVar('theHolyCrestCheck') == 1)
        p.entities:gotoAndTrigger('Novalmauge', { eventId = 14 })
    end)

    it('starts The Holy Crest on the first visit to Morjean', function()
        local p = student(xi.zone.NORTHERN_SAN_DORIA, xi.job.WAR)
        p:setCharVar('TheHolyCrest_Event', 2)
        p.entities:gotoAndTrigger('Morjean', { eventId = 65 })
        assert(p:getCharVar('TheHolyCrest_Event') == 3)
        assert(p:getQuestStatus(xi.questLog.SANDORIA, xi.quest.id.sandoria.THE_HOLY_CREST) == xi.questStatus.QUEST_ACCEPTED)
    end)

    it('recognizes the Wyvern Egg on the first return to Morjean', function()
        local p = student(xi.zone.NORTHERN_SAN_DORIA, xi.job.WAR)
        p:addQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.THE_HOLY_CREST)
        p:setCharVar('TheHolyCrest_Event', 3)
        assert(p:addItem(xi.item.WYVERN_EGG))
        p.entities:gotoAndTrigger('Morjean', { eventId = 62, finishOption = 0 })
        assert(p:getCharVar('TheHolyCrest_Event') == 4)
    end)

    it('keeps the ordinary greeting without a Holy Crest lead', function()
        local p = student(xi.zone.NORTHERN_SAN_DORIA, xi.job.WAR)
        p.entities:gotoAndTrigger('Morjean', { eventId = 601 })
        assert(p:getCharVar('TheHolyCrest_Event') == 0)
    end)

    it('continues Knight Stalker at Balasiel', function()
        local p = student(xi.zone.SOUTHERN_SAN_DORIA, xi.job.DRG)
        p:completeQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.A_KNIGHTS_TEST)
        p:addQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.KNIGHT_STALKER)
        p:setCharVar('KnightStalker_Progress', 2)
        p.entities:gotoAndTrigger('Balasiel', { eventId = 63 })
        assert(p:getCharVar('KnightStalker_Progress') == 3)
    end)

    it('starts A Boys Dream on the first visit to Ailbeche', function()
        local p = student(xi.zone.NORTHERN_SAN_DORIA, xi.job.PLD)
        p:completeQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.SHARPENING_THE_SWORD)
        p.entities:gotoAndTrigger('Ailbeche', { eventId = 41, finishOption = 1 })
        assert(p:getCharVar('aBoysDreamCS') == 2)
        assert(p:getQuestStatus(xi.questLog.SANDORIA, xi.quest.id.sandoria.A_BOYS_DREAM) == xi.questStatus.QUEST_ACCEPTED)
    end)

    it('continues A Boys Dream at Exoroche', function()
        local p = student(xi.zone.SOUTHERN_SAN_DORIA, xi.job.PLD)
        p:addQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.A_BOYS_DREAM)
        p:setCharVar('aBoysDreamCS', 2)
        p.entities:gotoAndTrigger('Exoroche', { eventId = 50 })
        assert(p:getCharVar('aBoysDreamCS') == 3)
    end)

    it('allows a declined Paladin offer on the next visit', function()
        local p = student(xi.zone.NORTHERN_SAN_DORIA, xi.job.PLD)
        p:completeQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.SHARPENING_THE_SWORD)
        p.entities:gotoAndTrigger('Ailbeche', { eventId = 41, finishOption = 0 })
        assert(p:getCharVar('aBoysDreamCS') == 1)
        p.entities:gotoAndTrigger('Ailbeche', { eventId = 40, finishOption = 1 })
        assert(p:getCharVar('aBoysDreamCS') == 2)
    end)

    -- Stand in for an owned recruit in a real party and restore the membership lookup.
    local realHeldBy
    after_each(function()
        if realHeldBy then
            xi.v2.member.heldBy = realHeldBy
            realHeldBy = nil
        end
    end)

    for _, paladin in ipairs({ 'owner', 'mate' }) do
        it('offers A Boys Dream with a Paladin ' .. paladin .. ' in the party', function()
            local p = student(xi.zone.NORTHERN_SAN_DORIA, paladin == 'owner' and xi.job.PLD or xi.job.WAR)
            local mate = student(xi.zone.NORTHERN_SAN_DORIA, paladin == 'owner' and xi.job.WAR or xi.job.PLD)
            p.actions:inviteToParty(mate)
            mate.actions:acceptPartyInvite()
            xi.test.world:tick()
            assert(p:getPartySize() == 2)
            realHeldBy = xi.v2.member.heldBy
            xi.v2.member.heldBy = function(member)
                if member:getID() == mate:getID() then
                    return p:getID()
                end

                return realHeldBy(member)
            end

            p:completeQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.SHARPENING_THE_SWORD)
            p.entities:gotoAndTrigger('Ailbeche', { eventId = 41, finishOption = 1 })
            assert(p:getCharVar('aBoysDreamCS') == 2)
        end)
    end
end)
