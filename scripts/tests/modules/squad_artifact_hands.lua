-----------------------------------
-- Guslam shares event 155 across the fifteen Borghertz quests.
-----------------------------------
describe('Module: squad artifact hands', function()
    local jeuno = xi.quest.id.jeuno
    local sandy = xi.quest.id.sandoria

    -- A stub() is a userdata here, and af_party.lua only follows a heldBy that is a function.
    -- Use a plain function and put the real one back after each test.
    local realHeldBy

    after_each(function()
        if realHeldBy ~= nil then
            xi.v2.member.heldBy = realHeldBy
            realHeldBy = nil
        end
    end)

    local function redMageWithDragoon()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.RDM, level = 75 })
        local mate   = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.DRG, level = 75 })
        player.actions:inviteToParty(mate)
        mate.actions:acceptPartyInvite()
        xi.test.world:tick()
        assert(player:getPartySize() == 2)
        realHeldBy = xi.v2.member.heldBy
        xi.v2.member.heldBy = function(member)
            if member:getID() == mate:getID() then
                return player:getID()
            end

            return realHeldBy(member)
        end

        return player
    end

    for _, both in ipairs({ false, true }) do
        it('starts Vermillion for an unaccompanied Red Mage with both prerequisites = ' .. tostring(both), function()
            local player = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.RDM, level = 55 })
            assert(player:getPartySize() == 1 and #player:getPartyWithTrusts() == 1)
            player:addQuest(xi.questLog.SANDORIA, sandy.ENVELOPED_IN_DARKNESS)
            if both then
                player:addQuest(xi.questLog.SANDORIA, sandy.CHASING_QUOTAS)
            end

            xi.quest.setVar(player, xi.questLog.JEUNO, jeuno.BORGHERTZS_DRAGON_HANDS, 'Option', xi.job.DRG)
            player.entities:gotoAndTrigger('Guslam', { eventId = 155 })
            player.assert:hasQuest(xi.questLog.JEUNO, jeuno.BORGHERTZS_VERMILLION_HANDS)
            player.assert.no:hasQuest(xi.questLog.JEUNO, jeuno.BORGHERTZS_DRAGON_HANDS)
        end)
    end

    it('starts only the eligible main job when both jobs qualify', function()
        local player = redMageWithDragoon()
        player:addQuest(xi.questLog.SANDORIA, sandy.ENVELOPED_IN_DARKNESS)
        player:addQuest(xi.questLog.SANDORIA, sandy.CHASING_QUOTAS)
        player.entities:gotoAndTrigger('Guslam', { eventId = 155 })
        player.assert:hasQuest(xi.questLog.JEUNO, jeuno.BORGHERTZS_VERMILLION_HANDS)
        player.assert.no:hasQuest(xi.questLog.JEUNO, jeuno.BORGHERTZS_DRAGON_HANDS)
    end)

    it('still allows the mate when only the mate qualifies', function()
        local player = redMageWithDragoon()
        player:addQuest(xi.questLog.SANDORIA, sandy.CHASING_QUOTAS)
        player.entities:gotoAndTrigger('Guslam', { eventId = 155 })
        player.assert:hasQuest(xi.questLog.JEUNO, jeuno.BORGHERTZS_DRAGON_HANDS)
        player.assert.no:hasQuest(xi.questLog.JEUNO, jeuno.BORGHERTZS_VERMILLION_HANDS)
    end)

    it('ignores an old option for a job missing its prerequisite', function()
        local player = redMageWithDragoon()
        player:addQuest(xi.questLog.SANDORIA, sandy.ENVELOPED_IN_DARKNESS)
        xi.quest.setVar(player, xi.questLog.JEUNO, jeuno.BORGHERTZS_DRAGON_HANDS, 'Option', xi.job.DRG)
        player.entities:gotoAndTrigger('Guslam', { eventId = 155 })
        player.assert:hasQuest(xi.questLog.JEUNO, jeuno.BORGHERTZS_VERMILLION_HANDS)
        player.assert.no:hasQuest(xi.questLog.JEUNO, jeuno.BORGHERTZS_DRAGON_HANDS)
    end)
end)
