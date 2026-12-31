-----------------------------------
-- Real NPC interactions. No forced event starts.
-----------------------------------
describe('Norg quest conversations', function()
    local quests = xi.quest.id.outlands
    local log = xi.questLog.OUTLANDS

    local function spawn(job)
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.NORG, job = job, level = 55 })
        p:setFame(xi.fameArea.NORG, 0)
        return p
    end

    it('starts 20 in Pirate Years and accepts the Trick Box', function()
        local p = spawn(xi.job.NIN)
        p.entities:gotoAndTrigger('Ryoma', { eventId = 133 })
        p.assert:hasQuest(log, quests.TWENTY_IN_PIRATE_YEARS)
        p:addKeyItem(xi.keyItem.TRICK_BOX)
        p.entities:gotoAndTrigger('Ryoma', { eventId = 134 })
        assert(p:hasCompletedQuest(log, quests.TWENTY_IN_PIRATE_YEARS))
        assert(p:hasItem(xi.item.ANJU) and p:hasItem(xi.item.ZUSHIO))
    end)

    it('replaces a missing mini water fork once', function()
        local p = spawn(xi.job.SMN)
        p:addQuest(log, quests.TRIAL_SIZE_TRIAL_BY_WATER)
        p.entities:gotoAndTrigger('Verctissa', { eventId = 203, finishOption = 1 })
        p.entities:gotoAndTrigger('Verctissa', { eventId = 111 })
        assert(p:getItemCount(xi.item.MINI_TUNING_FORK_OF_WATER) == 1)
    end)

    it('shows both Tuning Out hints', function()
        local p = spawn(xi.job.SMN)
        p:setCharVar('TuningOut_Progress', 6)
        p.entities:gotoAndTrigger('Comitiolus', { eventId = 206 })
        p:setCharVar('TuningOut_Progress', 7)
        p.entities:gotoAndTrigger('Comitiolus', { eventId = 208 })
    end)

    it('gives the gold beastcoin reminder during Everyones Grudge', function()
        local p = spawn(xi.job.WAR)
        p:addQuest(log, quests.EVERYONES_GRUDGE)
        p:setCharVar('EveryonesGrudgeStarted', 1)
        p.entities:gotoAndTrigger('Magephaud', { eventId = 117 })
    end)

    it('shows Stray Cloud dialogue for a completed pledge', function()
        local p = spawn(xi.job.WAR)
        p:completeQuest(log, quests.AN_UNDYING_PLEDGE)
        p.entities:gotoAndTrigger('Stray_Cloud', { eventId = 230 })
    end)

    it('preserves ordinary conversations', function()
        local p = spawn(xi.job.WAR)
        p.entities:gotoAndTrigger('Ryoma', { eventId = 94 })
        p.entities:gotoAndTrigger('Magephaud', { eventId = 115 })
        p.entities:gotoAndTrigger('Verctissa', { eventId = 114 })
        p.entities:gotoAndTrigger('Comitiolus', { eventId = 72 })
        p.entities:gotoAndTrigger('Stray_Cloud', { eventId = 231 })
    end)
end)
