-----------------------------------
-- Exercise real dynamic entities, including a refused reward and a second interaction.
-----------------------------------
describe('Extra casket rewards in Ghelsba', function()
    for _, area in ipairs({ xi.zone.GHELSBA_OUTPOST, xi.zone.FORT_GHELSBA }) do
        it('keeps refused temporary items and pays each reward once in zone ' .. area, function()
            local p = xi.test.world:spawnPlayer({ zone = area, job = xi.job.WAR, level = 25 })
            xi.commands.extracasket.onTrigger(p)
            local chest
            for _, npc in ipairs(p:getZone():queryEntitiesByName('DE_Extra_Casket')) do
                if npc:getLocalVar('PARTYID') == p:getLeaderID() then
                    chest = npc
                end
            end

            assert(chest, 'missing spawned extra casket')
            -- Control loot only. The trigger and temporary grants are the actual server handlers.
            for i = 1, 4 do
                chest:setLocalVar('ITEM' .. i, 0)
            end

            chest:setLocalVar('TEMP1', xi.item.POTION)
            chest:setLocalVar('TEMP2', 0)
            chest:setLocalVar('TEMP3', xi.item.ETHER)
            chest:setLocalVar('POTION', 0)
            local benefit = chest:getLocalVar('GIL')
            local before = p:getGil()
            assert(benefit > 0)
            assert(p:addTempItem(xi.item.POTION))
            local id = chest:getID()
            p.entities:gotoAndTrigger(id)
            p.events:expectNotInEvent()
            assert(p:getGil() == before + benefit, 'missing gil')
            assert(p:hasItem(xi.item.ETHER, xi.inv.TEMP_ITEMS), 'missing temporary reward')
            assert(chest:getLocalVar('TEMP_RETRY') == 1 and chest:getLocalVar('TEMP1') == xi.item.POTION)
            assert(chest:getLocalVar('TEMP3') == 0)
            local slot = p:findItem(xi.item.POTION, xi.inv.TEMP_ITEMS):getSlotID()
            p.actions:dropItem(xi.inv.TEMP_ITEMS, slot, 1)
            xi.test.world:tick()
            assert(not p:hasItem(xi.item.POTION, xi.inv.TEMP_ITEMS))
            p.entities:gotoAndTrigger(id)
            assert(p:hasItem(xi.item.POTION, xi.inv.TEMP_ITEMS), 'missing retried reward')
            assert(p:getGil() == before + benefit and chest:getLocalVar('TEMP_RETRY') == 0)
            xi.test.world:skipTime(5)
            xi.test.world:skipTime(3)
        end)
    end
end)
