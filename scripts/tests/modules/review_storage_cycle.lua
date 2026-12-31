-----------------------------------
-- Storage depends on actual furniture. Exercise both whole and split moves.
-----------------------------------
describe('Furnished Storage round trip', function()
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

    it('deposits then withdraws and redeposits a whole stack after furnishing', function()
        player:addItem(crystal, 12)
        local free = player:getFreeSlotsCount(store)
        for _ = 1, 3 do
            move(crystal, inv, store, 12)
            assert(player:getFreeSlotsCount(store) == free - 1)
            move(crystal, store, inv, 12)
            assert(player:getFreeSlotsCount(store) == free)
        end
    end)

    it('deposits part of a stack with space remaining', function()
        player:addItem(crystal, 12)
        move(crystal, inv, store, 5)
        assert(player:findItem(crystal, inv):getQuantity() == 7)
    end)

    it('reuses a space after a full refusal and withdrawal', function()
        local free = player:getFreeSlotsCount(store)
        for _ = 1, free do
            player:addItem(crystal, 12)
            move(crystal, inv, store, 12)
        end

        assert(player:getFreeSlotsCount(store) == 0)
        player:addItem(xi.item.EARTH_CRYSTAL)
        local slot = player:findItem(xi.item.EARTH_CRYSTAL, inv):getSlotID()
        player.actions:moveItem(inv, slot, store, 1)
        assert(not player:findItem(xi.item.EARTH_CRYSTAL, store))
        move(crystal, store, inv, 12)
        assert(player:getFreeSlotsCount(store) == 1)
        move(xi.item.EARTH_CRYSTAL, inv, store, 1)
        assert(player:getFreeSlotsCount(store) == 0)
    end)

    it('restores a refused split and reuses the slot after a withdrawal', function()
        local free = player:getFreeSlotsCount(store)
        for _ = 1, free do
            player:addItem(crystal, 12)
            move(crystal, inv, store, 12)
        end

        local other = xi.item.EARTH_CRYSTAL
        player:addItem(other, 12)
        for _ = 1, 3 do
            local slot = player:findItem(other, inv):getSlotID()
            player.actions:moveItem(inv, slot, store, 3)
            assert(player:findItem(other, inv):getQuantity() == 12)
            assert(not player:findItem(other, store))
        end

        move(crystal, store, inv, 12)
        move(other, inv, store, 3)
        assert(player:findItem(other, inv):getQuantity() == 9)
        assert(player:getFreeSlotsCount(store) == 0)
    end)
end)
