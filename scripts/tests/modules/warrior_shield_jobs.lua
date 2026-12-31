-----------------------------------
-- Exercise actual inventory slots and equip-set packets with the Phoenix job masks.
-----------------------------------
describe('Admiral and Ice Shield equip restrictions', function()
    local function tryShield(job, level, id, allowed)
        local player = xi.test.world:spawnPlayer({ job = job, level = level, zone = xi.zone.WEST_RONFAURE })
        player.events:expectNotInEvent()
        player:addItem(xi.item.BRONZE_SWORD)
        local sword = assert(player:findItem(xi.item.BRONZE_SWORD, xi.inv.INVENTORY))
        player.actions:equipSet({ { index = sword:getSlotID(), kind = xi.slot.MAIN, container = xi.inv.INVENTORY } })
        xi.test.world:skipTime(2)
        assert(player:getEquipID(xi.slot.MAIN) == xi.item.BRONZE_SWORD)
        player:addItem(id)
        local item = assert(player:findItem(id, xi.inv.INVENTORY))
        assert(player:getEquippedItem(xi.slot.SUB) == nil)
        player.actions:equipSet({ { index = item:getSlotID(), kind = xi.slot.SUB, container = xi.inv.INVENTORY } })
        xi.test.world:tick()
        assert(player:getEquipID(xi.slot.MAIN) == xi.item.BRONZE_SWORD)
        if allowed then
            assert(player:getEquipID(xi.slot.SUB) == id, string.format('shield %d was refused at level %d', id, level))
        else
            assert(player:getEquippedItem(xi.slot.SUB) == nil, string.format('shield %d equipped at level %d', id, level))
        end
    end

    it('refuses Admiral on WAR75 after the Phoenix override', function()
        tryShield(xi.job.WAR, 75, 12384, false)
    end)

    it('accepts Admiral on PLD69 and DRK69', function()
        tryShield(xi.job.PLD, 69, 12384, true)
        tryShield(xi.job.DRK, 69, 12384, true)
    end)

    it('refuses Ice on WAR71', function()
        tryShield(xi.job.WAR, 71, 12305, false)
    end)

    it('accepts Ice on WAR72 and WAR75', function()
        tryShield(xi.job.WAR, 72, 12305, true)
        tryShield(xi.job.WAR, 75, 12305, true)
    end)
end)
