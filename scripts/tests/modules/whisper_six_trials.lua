-----------------------------------
-- Obtain each whisper from a trial victory, without adding the forks or whispers directly.
-----------------------------------
describe('The Moonlit Path through all six cloisters', function()
    local function trialsAndExchange(withArtifact)
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_SARUTABARUTA, job = xi.job.WAR, level = 75 })
        p:setCharVar('HQuest[newCharacterCS]notSeen', 0)
        p:setUnkillable(true)
        for _, fame in ipairs({ xi.fameArea.WINDURST, xi.fameArea.SANDORIA, xi.fameArea.BASTOK, xi.fameArea.NORG }) do
            p:setFame(fame, xi.data.fame.rankPoints[9])
        end

        if withArtifact then
            p:addQuest(xi.questLog.WINDURST, xi.quest.id.windurst.CARBUNCLE_DEBACLE)
            p:setCharVar('CarbuncleDebacleProgress', 6)
            assert(p:addItem(xi.item.WIND_PENDULUM))
        end

        p:gotoZone(xi.zone.WINDURST_WATERS)
        p.entities:gotoAndTrigger('Leepe-Hoppe', { eventId = 842, finishOption = 2 })
        p.assert:hasQuest(xi.questLog.WINDURST, xi.quest.id.windurst.THE_MOONLIT_PATH)
        local trials =
        {
            { xi.zone.KAZHAM,             'Ronta-Onta',   270,   'FIRE',      'FLAMES',  'FP_Entrance' },
            { xi.zone.PORT_BASTOK,        'Juroro',       249,   'EARTH',     'TREMORS', 'EP_Entrance' },
            { xi.zone.RABAO,              'Agado-Pugado', 66,    'WIND',      'GALES',   'WP_Entrance' },
            { xi.zone.NORG,               'Edal-Tahdal',  109,   'WATER',     'TIDES',   'WP_Entrance' },
            { xi.zone.NORTHERN_SAN_DORIA, 'Gulmama',      706,   'ICE',       'FROST',   'IP_Entrance' },
            { xi.zone.MHAURA,             'Ripapa',       10016, 'LIGHTNING', 'STORMS',  'LP_Entrance' },
        }

        for _, trial in ipairs(trials) do
            local area, npc, cs, element, reward, entry = unpack(trial)
            local fork = xi.keyItem['TUNING_FORK_OF_' .. element]
            local whisper = xi.keyItem['WHISPER_OF_' .. reward]
            p:gotoZone(area)
            p.entities:gotoAndTrigger(npc, { eventId = cs, finishOption = 1 })
            assert(p:hasKeyItem(fork), element .. ' fork missing')
            p:gotoZone(xi.zone['CLOISTER_OF_' .. reward])
            p.bcnm:enter(entry, xi.battlefield.id['TRIAL_BY_' .. element])
            p.bcnm:killMobs()
            p.bcnm:expectWin()
            assert(p:hasKeyItem(whisper), reward .. ' whisper missing after the win')
            assert(not p:hasKeyItem(fork), element .. ' fork survived entry')
            if withArtifact and element == 'FIRE' then
                p:gotoZone(xi.zone.KAZHAM)
                p.entities:gotoAndTrigger('Ronta-Onta', { eventId = 273, finishOption = 0 })
                assert(p:hasKeyItem(whisper), 'canceling a reward consumed the whisper')
                p:gotoZone(xi.zone.WINDURST_WATERS)
                p.entities:gotoAndTrigger('Leepe-Hoppe', { eventId = 843 })
            end
        end

        p:gotoZone(xi.zone.WINDURST_WATERS)
        p.entities:gotoAndTrigger('Leepe-Hoppe', { eventId = 844, finishOption = 0 })
        assert(p:hasKeyItem(xi.keyItem.MOON_BAUBLE))
        for _, trial in ipairs(trials) do
            assert(not p:hasKeyItem(xi.keyItem['WHISPER_OF_' .. trial[5]]))
        end

        if withArtifact then
            assert(p:getCharVar('CarbuncleDebacleProgress') == 6)
            assert(p:hasItem(xi.item.WIND_PENDULUM))
        end
    end

    it('exchanges six battlefield rewards with Leepe-Hoppe', function()
        trialsAndExchange(false)
    end)

    it('retains a canceled Kazham reward and completes the exchange during Carbuncle Debacle', function()
        trialsAndExchange(true)
    end)
end)
