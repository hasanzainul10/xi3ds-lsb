-----------------------------------
-- Windurst contacts shared with other Summoner quests.
-----------------------------------
describe('Summoner artifact conversations in Windurst', function()
    local function student(zone)
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_SARUTABARUTA, job = xi.job.SMN, level = 60 })
        p:setCharVar('HQuest[newCharacterCS]notSeen', 0)
        p:gotoZone(zone)
        p:addQuest(xi.questLog.WINDURST, xi.quest.id.windurst.CLASS_REUNION)
        p:setCharVar('ClassReunionProgress', 3)
        return p
    end

    for _, contact in ipairs({
        { 'Fuepepe', 817, 'ClassReunion_TalkedToFupepe' },
        { 'Furakku-Norakku', 816, 'ClassReunion_TalkedToFurakku' },
    }) do
        local name, event, flag = unpack(contact)
        it('records the first interview with ' .. name, function()
            local p = student(xi.zone.WINDURST_WATERS)
            p.entities:gotoAndTrigger(name, { eventId = event })
            assert(p:getCharVar(flag) == 1)
        end)
    end

    it('preserves the competing Curses offer and then continues Class Reunion', function()
        local p = student(xi.zone.WINDURST_WALLS)
        p.entities:gotoAndTrigger('Shantotto', { eventId = 171, finishOption = 0 })
        p.entities:gotoAndTrigger('Shantotto', { eventId = 409 })
        assert(p:getCharVar('ClassReunionProgress') == 4)
    end)

    it('continues Class Reunion after completing the first Curses quest', function()
        local p = student(xi.zone.WINDURST_WALLS)
        p:completeQuest(xi.questLog.WINDURST, xi.quest.id.windurst.CURSES_FOILED_AGAIN_1)
        p:setFame(xi.fameArea.WINDURST, 0)
        p.entities:gotoAndTrigger('Shantotto', { eventId = 409 })
        assert(p:getCharVar('ClassReunionProgress') == 4)
    end)

    it('reaches Koru-Moru during Carbuncle Debacle', function()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.WINDURST_WALLS, job = xi.job.SMN, level = 60 })
        p:addQuest(xi.questLog.WINDURST, xi.quest.id.windurst.CARBUNCLE_DEBACLE)
        p:setCharVar('CarbuncleDebacleProgress', 4)
        p.entities:gotoAndTrigger('Koru-Moru', { eventId = 417 })
        assert(p:getCharVar('CarbuncleDebacleProgress') == 5)
    end)

    it('ignores stale Debacle progress without an active quest', function()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.WINDURST_WALLS })
        p:setCharVar('CarbuncleDebacleProgress', 2)
        p.entities:gotoAndTrigger('Koru-Moru', { eventId = 193 })
        p.entities:gotoAndTrigger('Koru-Moru', { eventId = 193 })
        assert(p:getCharVar('CarbuncleDebacleProgress') == 2)
    end)

    it('finishes Tuning Out with Leepe-Hoppe', function()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_SARUTABARUTA })
        p:setCharVar('HQuest[newCharacterCS]notSeen', 0)
        p:gotoZone(xi.zone.WINDURST_WATERS)
        p:completeQuest(xi.questLog.WINDURST, xi.quest.id.windurst.TUNING_IN)
        p:addQuest(xi.questLog.WINDURST, xi.quest.id.windurst.TUNING_OUT)
        p:setCharVar('TuningOut_Progress', 8)
        p.entities:gotoAndTrigger('Leepe-Hoppe', { eventId = 897 })
        assert(p:hasItem(xi.item.CACHE_NEZ))
        assert(p:getCharVar('TuningOut_Progress') == 0)
    end)
end)
