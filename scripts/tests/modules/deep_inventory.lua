-----------------------------------
-- Use client actions on a clean inventory, not direct item-script calls.
-----------------------------------
describe('Little Comet inventory actions', function()
    local function fireworks()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
        xi.test.world:skipTime(5)
        p:addItem(xi.item.LITTLE_COMET, 2)
        assert(p:getItemCount(xi.item.LITTLE_COMET) == 2)
        return p, p:findItem(xi.item.LITTLE_COMET):getSlotID()
    end

    it('discards a single Little Comet from a stack', function()
        local p, slot = fireworks()
        p.actions:dropItem(xi.inv.INVENTORY, slot, 1)
        xi.test.world:tick()
        local rest = p:getStorageItem(xi.inv.INVENTORY, slot, 255)
        local bin = p:getStorageItem(xi.inv.RECYCLE_BIN, 1, 255)
        assert(rest and rest:getQuantity() == 1 and bin and bin:getQuantity() == 1,
            string.format('inventory %d, recycle %d', rest and rest:getQuantity() or 0, bin and bin:getQuantity() or 0))
        p.actions:moveItem(xi.inv.RECYCLE_BIN, 1, xi.inv.INVENTORY, 1)
        xi.test.world:tick()
        assert(p:getStorageItem(xi.inv.RECYCLE_BIN, 1, 255) == nil and p:getItemCount(xi.item.LITTLE_COMET) == 2, 'recover the second firework')
    end)

    it('discards a full Little Comet stack to an empty recycle bin', function()
        local p, slot = fireworks()
        p.actions:dropItem(xi.inv.INVENTORY, slot, 2)
        xi.test.world:tick()
        local bin = p:getStorageItem(xi.inv.RECYCLE_BIN, 1, 255)
        assert(bin and bin:getID() == xi.item.LITTLE_COMET and bin:getQuantity() == 2)
    end)

    it('preserves the entire stack if the quantity is zero', function()
        local p, slot = fireworks()
        p.actions:dropItem(xi.inv.INVENTORY, slot, 0)
        xi.test.world:tick()
        assert(p:getStorageItem(xi.inv.RECYCLE_BIN, 1, 255) == nil and p:getItemCount(xi.item.LITTLE_COMET) == 2, 'zero-count moved a stack')
    end)

    it('keeps both stacks intact when a partial discard would evict a recycled item', function()
        local p, slot = fireworks()
        for i = 1, 10 do
            p:addItem(xi.item.BRONZE_DAGGER)
            local invSlot = p:getItemInvSlot(xi.item.BRONZE_DAGGER, 1)
            p.actions:dropItem(xi.inv.INVENTORY, invSlot, 1)
            xi.test.world:tick()
            assert(p:getStorageItem(xi.inv.RECYCLE_BIN, i, 255), 'failed to fill the recycle bin')
        end
        p.actions:dropItem(xi.inv.INVENTORY, slot, 1)
        xi.test.world:tick()
        assert(p:getItemCount(xi.item.LITTLE_COMET) == 2, 'stack moved with the bin full')
        for i = 1, 10 do
            assert(p:getStorageItem(xi.inv.RECYCLE_BIN, i, 255):getID() == xi.item.BRONZE_DAGGER)
        end
    end)

    it('consumes a Little Comet on self use', function()
        local p, slot = fireworks()
        p.actions:useItem(p, slot)
        for _ = 1, 6 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end
        assert(p:getItemCount(xi.item.LITTLE_COMET) == 1)
    end)
end)
