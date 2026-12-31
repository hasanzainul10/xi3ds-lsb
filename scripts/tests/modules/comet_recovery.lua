-----------------------------------
-- Item use and disposal with inventory and recycle-bin pressure.
-----------------------------------
describe('Little Comet with a full inventory', function()
    -- getItemCount includes the recycle bin. Check the actual inventory slot.
    local function count(p, slot)
        local item = p:getStorageItem(xi.inv.INVENTORY, slot, 255)
        return item and item:getQuantity() or 0
    end

    local function fireworks()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
        xi.test.world:skipTime(5)
        assert(p:addItem(xi.item.LITTLE_COMET, 3))
        for _ = 1, p:getFreeSlotsCount() do
            assert(p:addItem(xi.item.BRONZE_DAGGER))
        end

        assert(p:getFreeSlotsCount() == 0)
        return p, p:findItem(xi.item.LITTLE_COMET):getSlotID()
    end

    it('drops one, uses one and drops the remainder with no free bag slots', function()
        local p, slot = fireworks()
        p.actions:dropItem(xi.inv.INVENTORY, slot, 1)
        xi.test.world:tick()
        local bin = p:getStorageItem(xi.inv.RECYCLE_BIN, 1, 255)
        assert(bin and bin:getID() == xi.item.LITTLE_COMET and bin:getQuantity() == 1)
        assert(count(p, slot) == 2)
        p.actions:useItem(p, slot)
        for _ = 1, 6 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end

        assert(count(p, slot) == 1)
        p.actions:dropItem(xi.inv.INVENTORY, slot, 1)
        xi.test.world:tick()
        assert(count(p, slot) == 0 and p:getFreeSlotsCount() == 1)
        assert(p:getItemCount(xi.item.LITTLE_COMET) == 2, 'recycle bin should hold both discarded fireworks')
    end)

    it('retries a refused partial discard after freeing a recycle slot', function()
        local p, slot = fireworks()
        for i = 1, 10 do
            p.actions:dropItem(xi.inv.INVENTORY, p:getItemInvSlot(xi.item.BRONZE_DAGGER, 1), 1)
            xi.test.world:tick()
            assert(p:getStorageItem(xi.inv.RECYCLE_BIN, i, 255))
        end

        p.packets:clear()
        p.actions:dropItem(xi.inv.INVENTORY, slot, 1)
        local reader = require('scripts.tests.helpers.packet_reader')
        local refreshed, completed
        for _, packet in ipairs(p.packets:getIncoming()) do
            local data = packet.data
            if packet.type == 0x020 and data[14] == xi.inv.INVENTORY and data[15] == slot then
                refreshed = reader.readU16(data, 12) == xi.item.LITTLE_COMET and reader.readU32(data, 4) == 3
            elseif packet.type == 0x01D and refreshed then
                completed = true
            end
        end

        assert(count(p, slot) == 3)
        assert(completed, 'refused partial discard left the stack unconfirmed')
        for i = 1, 10 do
            assert(p:getStorageItem(xi.inv.RECYCLE_BIN, i, 255):getID() == xi.item.BRONZE_DAGGER)
        end
        p.actions:moveItem(xi.inv.RECYCLE_BIN, 1, xi.inv.INVENTORY, 1)
        xi.test.world:tick()
        p.actions:dropItem(xi.inv.INVENTORY, slot, 1)
        xi.test.world:tick()
        assert(count(p, slot) == 2)
    end)

    it('can sell one remaining firework after a partial discard', function()
        local p, slot = fireworks()
        p.actions:dropItem(xi.inv.INVENTORY, slot, 1)
        xi.test.world:tick()
        assert(count(p, slot) == 2)
        local before = p:getGil()
        local ffi = require('ffi')
        local reader = require('scripts.tests.helpers.packet_reader')
        xi.shop.general(p, { { xi.item.POTION, 10 } })
        p.packets:clear()
        local request = ffi.new('uint8_t[12]')
        request[4] = 1
        request[8] = xi.item.LITTLE_COMET % 256
        request[9] = math.floor(xi.item.LITTLE_COMET / 256)
        request[10] = slot
        p.packets:send(0x084, request, 12)
        local price
        for _, packet in ipairs(p.packets:getIncoming()) do
            if packet.type == 0x03D and packet.data[8] == slot then
                price = reader.readU32(packet.data, 4)
            end
        end

        assert(price and price > 0, 'missing vendor quote')
        local confirm = ffi.new('uint8_t[8]')
        confirm[4] = 1
        p.packets:send(0x085, confirm, 8)
        assert(count(p, slot) == 1 and p:getGil() == before + price)
        assert(p:getStorageItem(xi.inv.RECYCLE_BIN, 1, 255):getQuantity() == 1)
    end)
end)
