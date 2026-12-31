-----------------------------------
-- Storage depends on actual furniture. Exercise both whole and split moves.
-----------------------------------
describe('Furnished Storage merge', function()
    local player
    local inv = xi.inv.INVENTORY
    local store = xi.inv.STORAGE
    local safe = xi.inv.MOG_SAFE
    local crystal = xi.item.FIRE_CRYSTAL

    local function move(id, from, to, count)
        local item = assert(player:findItem(id, from), 'source missing')
        player.actions:moveItem(from, item:getSlotID(), to, count)
        local moved = assert(player:findItem(id, to), 'destination missing')
        assert(moved:getQuantity() == count, 'quantity changed')
    end

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.SOUTH_GUSTABERG })
        if player:isInEvent() then
            player.events:finish()
        end

        player:gotoMogHouse(xi.zone.BASTOK_MINES)
        if player:isInEvent() then
            player.events:finish()
        end

        local box = xi.item.ARMOR_BOX
        player:addItem(box)
        move(box, inv, safe, 1)
        local placed = player:findItem(box, safe)
        player.actions:placeFurniture(safe, placed:getSlotID(), 0, 0)
        player.actions:finishFurnishing()
        assert(placed:isInstalled() and player:getFreeSlotsCount(store) > 0, 'no Storage from Armor Box')
    end)


    it('merges a withdrawn stack into its original slot even with every slot occupied', function()
        local free = player:getFreeSlotsCount(store)
        player:addItem(crystal, 12)
        move(crystal, inv, store, 12)
        local slot = player:findItem(crystal, store):getSlotID()
        for _ = 2, free do
            player:addItem(xi.item.BRONZE_DAGGER)
            move(xi.item.BRONZE_DAGGER, inv, store, 1)
        end

        assert(player:getFreeSlotsCount(store) == 0)
        move(crystal, store, inv, 3)
        local source = player:findItem(crystal, inv):getSlotID()
        assert(player:findItem(crystal, store):getQuantity() == 9)
        player.packets:clear()
        player.actions:moveItem(inv, source, store, 3, slot)
        assert(player:findItem(crystal, store):getQuantity() == 12)
        assert(not player:findItem(crystal, inv))
        local complete = false
        for _, packet in ipairs(player.packets:getIncoming()) do
            if packet.type == 0x01D then
                complete = true
            end
        end

        assert(complete, 'no completion after a merge')
    end)

    for _, full in ipairs({ false, true }) do
        it('moves part of a stack into the selected Storage slot, full = ' .. tostring(full), function()
            local free = player:getFreeSlotsCount(store)
            player:addItem(crystal, 12)
            move(crystal, inv, store, 12)
            local slot = player:findItem(crystal, store):getSlotID()
            if full then
                for _ = 2, free do
                    player:addItem(xi.item.BRONZE_DAGGER)
                    move(xi.item.BRONZE_DAGGER, inv, store, 1)
                end
            end

            move(crystal, store, inv, 6)
            local source = player:findItem(crystal, inv):getSlotID()
            local before = player:getFreeSlotsCount(store)
            player.packets:clear()
            player.actions:moveItem(inv, source, store, 2, slot)
            local stored = player:getStorageItem(store, slot, 255):getQuantity()
            assert(stored == 8, 'selected stack contains ' .. stored)
            assert(player:getStorageItem(inv, source, 255):getQuantity() == 4)
            assert(player:getFreeSlotsCount(store) == before)
            local complete = false
            for _, packet in ipairs(player.packets:getIncoming()) do
                if packet.type == 0x01D then
                    complete = true
                end
            end

            assert(complete, 'no completion after a partial merge')
        end)
    end

    it('refreshes both slots and completes a partial move refused by a stale target', function()
        local reader = require('scripts.tests.helpers.packet_reader')
        local dagger = xi.item.BRONZE_DAGGER
        player:addItem(dagger)
        move(dagger, inv, store, 1)
        player:addItem(crystal, 6)
        local source = player:findItem(crystal, inv):getSlotID()
        local target = player:findItem(dagger, store):getSlotID()
        local free = player:getFreeSlotsCount(store)
        player.packets:clear()
        player.actions:moveItem(inv, source, store, 2, target)
        assert(player:getStorageItem(inv, source, 255):getQuantity() == 6)
        assert(player:getStorageItem(store, target, 255):getID() == dagger)
        assert(player:getStorageItem(store, target, 255):getQuantity() == 1)
        assert(player:getFreeSlotsCount(store) == free and not player:findItem(crystal, store))
        local sawSource, sawTarget, complete
        for _, packet in ipairs(player.packets:getIncoming()) do
            if packet.type == 0x020 then
                local data = packet.data
                local item, count = reader.readU16(data, 12), reader.readU32(data, 4)
                if data[14] == inv and data[15] == source then
                    sawSource = item == crystal and count == 6
                elseif data[14] == store and data[15] == target then
                    sawTarget = item == dagger and count == 1
                end
            elseif packet.type == 0x01D and sawSource and sawTarget then
                complete = true
            end
        end

        assert(complete, 'expected both slot refreshes before inventory completion')
        move(dagger, store, inv, 1)
        move(crystal, inv, store, 2)
        assert(player:getStorageItem(inv, source, 255):getQuantity() == 4)
    end)

    it('limits a partial merge to the remaining space and leaves a full stack alone', function()
        player:addItem(crystal, 11)
        move(crystal, inv, store, 11)
        local slot = player:findItem(crystal, store):getSlotID()
        player:addItem(crystal, 5)
        local source = player:findItem(crystal, inv):getSlotID()
        local free = player:getFreeSlotsCount(store)
        for _ = 1, 2 do
            player.actions:moveItem(inv, source, store, 2, slot)
            assert(player:getStorageItem(store, slot, 255):getQuantity() == 12)
            assert(player:getStorageItem(inv, source, 255):getQuantity() == 4)
            assert(player:getFreeSlotsCount(store) == free)
        end
    end)

    it('merges a partial withdrawal into the selected Inventory stack', function()
        player:addItem(crystal, 12)
        move(crystal, inv, store, 12)
        move(crystal, store, inv, 1)
        local source = player:findItem(crystal, store):getSlotID()
        local slot = player:findItem(crystal, inv):getSlotID()
        local free = player:getFreeSlotsCount(inv)
        player.actions:moveItem(store, source, inv, 3, slot)
        assert(player:getStorageItem(store, source, 255):getQuantity() == 8)
        assert(player:getStorageItem(inv, slot, 255):getQuantity() == 4)
        assert(player:getFreeSlotsCount(inv) == free)
    end)

    it('keeps a second deposit possible after zoning home with furniture', function()
        player:addItem(crystal, 12)
        move(crystal, inv, store, 12)
        local free = player:getFreeSlotsCount(store)
        player:gotoZone(xi.zone.SOUTH_GUSTABERG)
        player:gotoMogHouse(xi.zone.BASTOK_MINES)
        if player:isInEvent() then
            player.events:finish()
        end

        assert(player:getFreeSlotsCount(store) == free, 'Storage size changed after returning')
        move(crystal, store, inv, 12)
        move(crystal, inv, store, 12)
        assert(player:getFreeSlotsCount(store) == free, 'capacity changed after reuse')
    end)
end)
