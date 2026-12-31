-----------------------------------
-- Trial by Fire and The Moonlit Path at their shared fame boundary.
-----------------------------------
describe('Kazham fork recovery during Summoner artifact work', function()
    local function traveler(fame)
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_SARUTABARUTA, job = xi.job.SMN, level = 60 })
        p:setCharVar('HQuest[newCharacterCS]notSeen', 0)
        p:addQuest(xi.questLog.WINDURST, xi.quest.id.windurst.CARBUNCLE_DEBACLE)
        p:setCharVar('CarbuncleDebacleProgress', 6)
        assert(p:addItem(xi.item.WIND_PENDULUM))
        p:setFame(xi.fameArea.WINDURST, xi.data.fame.rankPoints[fame])
        assert(p:getFameLevel(xi.fameArea.WINDURST) == fame)
        return p
    end

    it('shows the ordinary Kazham dialogue at fame five and offers a fork at six', function()
        local p = traveler(5)
        p:gotoZone(xi.zone.KAZHAM)
        p.entities:gotoAndTrigger('Ronta-Onta', { eventId = 274 })
        assert(not p:hasKeyItem(xi.keyItem.TUNING_FORK_OF_FIRE))
        p:setFame(xi.fameArea.WINDURST, xi.data.fame.rankPoints[6])
        p.entities:gotoAndTrigger('Ronta-Onta', { eventId = 270, finishOption = 1 })
        assert(p:hasKeyItem(xi.keyItem.TUNING_FORK_OF_FIRE))
        p.entities:gotoAndTrigger('Ronta-Onta', { eventId = 271 })
    end)

    it('replaces a lost fork and exchanges six whispers with Tuning Out active', function()
        local p = traveler(6)
        p:addQuest(xi.questLog.WINDURST, xi.quest.id.windurst.TUNING_OUT)
        p:setCharVar('TuningOut_Progress', 1)
        p:gotoZone(xi.zone.WINDURST_WATERS)
        p.entities:gotoAndTrigger('Leepe-Hoppe', { eventId = 842, finishOption = 2 })
        p:gotoZone(xi.zone.KAZHAM)
        p.entities:gotoAndTrigger('Ronta-Onta', { eventId = 270, finishOption = 1 })
        p:delKeyItem(xi.keyItem.TUNING_FORK_OF_FIRE)
        p.entities:gotoAndTrigger('Ronta-Onta', { eventId = 285 })
        assert(p:hasKeyItem(xi.keyItem.TUNING_FORK_OF_FIRE))
        p:delKeyItem(xi.keyItem.TUNING_FORK_OF_FIRE)
        for _, ki in ipairs({ 'FLAMES', 'TREMORS', 'FROST', 'TIDES', 'GALES', 'STORMS' }) do
            p:addKeyItem(xi.keyItem['WHISPER_OF_' .. ki])
        end

        p:gotoZone(xi.zone.WINDURST_WATERS)
        p.entities:gotoAndTrigger('Leepe-Hoppe', { eventId = 844, finishOption = 0 })
        assert(p:hasKeyItem(xi.keyItem.MOON_BAUBLE))
        assert(p:getCharVar('TuningOut_Progress') == 1 and p:getCharVar('CarbuncleDebacleProgress') == 6)
        assert(p:hasItem(xi.item.WIND_PENDULUM))
        p:gotoZone(xi.zone.KAZHAM)
        p.entities:gotoAndTrigger('Ronta-Onta', { eventId = 285 })
        assert(p:hasKeyItem(xi.keyItem.TUNING_FORK_OF_FIRE))
    end)
end)
