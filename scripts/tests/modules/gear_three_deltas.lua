-----------------------------------
-- Compare the equipped totals against the same character without the item.
-----------------------------------
describe('Equipment modifier corrections', function()
    local function wear(job, level, id, slot, mod, amount)
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = job, level = level })
        if p:getEquipID(slot) ~= 0 then
            p:unequipItem(slot)
        end

        assert(p:addItem(id), 'could not add the test item')
        local initial = p:getMod(mod)
        p:equipItem(id, nil, slot)
        assert(p:getEquipID(slot) == id, 'item did not equip')
        local gain = p:getMod(mod) - initial
        assert(gain == amount, string.format('item %d expected +%d, got %+d', id, amount, gain))
        p:unequipItem(slot)
        assert(p:getMod(mod) == initial, 'unequip did not restore the starting modifier')
    end

    it('adds two Store TP with Engetsuto +1', function()
        wear(xi.job.SAM, 70, 18116, xi.slot.MAIN, xi.mod.STORETP, 2)
    end)

    it('adds four Store TP with Nobushi Kyahan', function()
        wear(xi.job.SAM, 70, 11367, xi.slot.FEET, xi.mod.STORETP, 4)
    end)

    it('adds six percent cure potency with Ceres Spica', function()
        wear(xi.job.WHM, 43, 18607, xi.slot.MAIN, xi.mod.CURE_POTENCY, 6)
    end)
end)
