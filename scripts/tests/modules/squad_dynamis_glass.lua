-----------------------------------
-- An older recruit kit could set a Dynamis run glass aside for the owner as loot.
-----------------------------------
describe('Squad bag cleanup in Dynamis', function()
    it('keeps a marked run glass on the member and returns ordinary loot', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        local member = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        local kit    = xi.recruits.kit
        local glass  = xi.item.PERPETUAL_HOURGLASS
        local zone   = xi.zone.DYNAMIS_XARCABARD
        local now    = GetSystemTime()

        member:changeContainerSize(xi.inv.MOG_CASE, 30)
        local item = member:addItem({ id = glass, quantity = 1 })
        assert(item)
        item:setExData({ flags = 0x01, startTime = now, endTime = now + 1800, zoneId = zone })
        assert(member:addItem(xi.item.BONE_CHIP, 1))
        for _, id in ipairs({ glass, xi.item.BONE_CHIP }) do
            local slot = member:findItem(id, xi.inv.INVENTORY):getSlotID()
            member.actions:moveItem(xi.inv.INVENTORY, slot, xi.inv.MOG_CASE, 1)
            assert(member:findItem(id, xi.inv.MOG_CASE))
            member:setCharVar(string.format('%s%d', kit.CASE_PREFIX, id), 1)
        end

        kit.caseBack(member, player)
        assert(player:getItemCount(xi.item.BONE_CHIP) == 1, 'the owner should get ordinary loot')
        assert(player:getItemCount(glass) == 0, 'the owner should not get a blank glass')
        local kept = member:findItem(glass, xi.inv.MOG_CASE)
        assert(kept, 'the member should keep the original glass')
        local data = kept:getExData()
        assert(data.zoneId == zone and data.startTime == now and data.endTime == now + 1800)
    end)
end)
