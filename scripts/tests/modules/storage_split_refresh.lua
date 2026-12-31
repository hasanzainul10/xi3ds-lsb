-----------------------------------
-- A refused deposit must refresh the Storage capacity and keep the item.
-----------------------------------
describe('Split deposit to Mog House Storage', function()
    it('reports the capacity on a refused split-stack deposit', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.SOUTH_GUSTABERG })
        if player:isInEvent() then
            player.events:finish()
        end

        player:gotoMogHouse(xi.zone.BASTOK_MINES)
        if player:isInEvent() then
            player.events:finish()
        end

        assert(player:getFreeSlotsCount(xi.inv.STORAGE) == 0)
        player:addItem(xi.item.FIRE_CRYSTAL, 12)
        local slot = player:findItem(xi.item.FIRE_CRYSTAL, xi.inv.INVENTORY):getSlotID()
        player.packets:clear()
        player.actions:moveItem(xi.inv.INVENTORY, slot, xi.inv.STORAGE, 1)
        assert(player:findItem(xi.item.FIRE_CRYSTAL, xi.inv.INVENTORY):getSlotID() == slot)

        assert(player:findItem(xi.item.FIRE_CRYSTAL, xi.inv.INVENTORY):getQuantity() == 12)
        assert(not player:findItem(xi.item.FIRE_CRYSTAL, xi.inv.STORAGE))
        local refreshed, complete
        for _, packet in ipairs(player.packets:getIncoming()) do
            if packet.type == 0x01C and packet.data[4 + xi.inv.STORAGE] == 1 then
                refreshed = true
            elseif refreshed and packet.type == 0x01D then
                complete = true
            end
        end

        assert(complete, 'missing capacity update before inventory completion')
    end)
end)
