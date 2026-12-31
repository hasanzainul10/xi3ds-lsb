-----------------------------------
-- Trial-size quests should not depend on whether the last NPC gave generic dialogue.
-----------------------------------
describe('Summoner trial-size fork conversations', function()
    local trials =
    {
        { xi.zone.KAZHAM, 'Dodmos', 'FIRE', 286, 290, 272, 275 },
        { xi.zone.RABAO, 'Rahi_Fohlatti', 'WIND', 108, 112, 68, 71 },
        { xi.zone.MHAURA, 'Lacia', 'LIGHTNING', 10025, 10029, 10018, 10021 },
    }

    for _, trial in ipairs(trials) do
        local area, npc, element, first, replace, held, normal = unpack(trial)
        local item = xi.item['MINI_TUNING_FORK_OF_' .. element]

        it('offers and replaces exactly one mini fork of ' .. element, function()
            local p = xi.test.world:spawnPlayer({ zone = area, job = xi.job.SMN, level = 30 })
            for _, region in ipairs({ xi.fameArea.BASTOK, xi.fameArea.SANDORIA, xi.fameArea.WINDURST }) do
                p:setFame(region, xi.data.fame.rankPoints[5])
            end

            p.entities:gotoAndTrigger(npc, { eventId = first, finishOption = 1 })
            assert(p:getItemCount(item) == 1)
            p.entities:gotoAndTrigger(npc, { eventId = held })
            p:delItem(item, 1)
            p.entities:gotoAndTrigger(npc, { eventId = replace, finishOption = 1 })
            assert(p:getItemCount(item) == 1)
            assert(not p:hasKeyItem(xi.keyItem['TUNING_FORK_OF_' .. element]))
        end)

        it('keeps the greeting before level 20 for ' .. element, function()
            local p = xi.test.world:spawnPlayer({ zone = area, job = xi.job.SMN, level = 19 })
            p.entities:gotoAndTrigger(npc, { eventId = normal })
            assert(not p:hasItem(item))
        end)
    end
end)
