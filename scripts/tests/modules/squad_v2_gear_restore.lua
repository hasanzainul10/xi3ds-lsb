-----------------------------------
-- Use the map's real inventory, equip rules and squad kit. Only test characters
-- wear these items. The call to put starts after the mode or rule is selected.
-----------------------------------
describe('Module: squad V2 gear restoration', function()
    local body

    after_each(function()
        if body then
            xi.v2.gearswap.forget(body:getID())
            body = nil
        end
    end)

    it('restores the saved Thief pair with Auto Gear off after a reversed pair', function()
        body = xi.test.world:spawnPlayer({ job = xi.job.THF, level = 75, zone = xi.zone.SOUTHERN_SAN_DORIA })
        body:changesJob(xi.job.NIN)
        body:setsLevel(37)
        body:setCharVar('SQUAD_AUTOEQUIP', 0)
        local main, sub = xi.item.BRONZE_DAGGER, xi.item.THIEFS_KNIFE
        body:addItem(main)
        body:addItem(sub)
        body:equipItem(sub, nil, xi.slot.MAIN)
        body:equipItem(main, nil, xi.slot.SUB)
        assert(body:getEquipID(xi.slot.MAIN) == sub and body:getEquipID(xi.slot.SUB) == main, 'need a reversed THF/NIN pair')

        local saved = { [xi.slot.MAIN] = main, [xi.slot.SUB] = sub }
        local mate = { mjob = xi.job.THF, equip = { [xi.job.THF] = saved } }
        local base = xi.squad.bodyGear(body, mate, { pick = true, synced = false })
        local swap = xi.v2.gearswap
        assert(swap.put(body, body, base, base) == 2)
        assert(body:getEquipID(xi.slot.MAIN) == main and body:getEquipID(xi.slot.SUB) == sub)
        assert(swap.put(body, body, base, base) == 0)
        assert(body:getItemCount(main) == 1 and body:getItemCount(sub) == 1)
    end)

    it('keeps the shield for a missing greatsword and takes it off when the weapon goes on', function()
        body = xi.test.world:spawnPlayer({ job = xi.job.WAR, level = 75, zone = xi.zone.SOUTHERN_SAN_DORIA })
        body:addItem(xi.item.BRONZE_SWORD)
        body:addItem(xi.item.LAUAN_SHIELD)
        body:equipItem(xi.item.BRONZE_SWORD, nil, xi.slot.MAIN)
        body:equipItem(xi.item.LAUAN_SHIELD, nil, xi.slot.SUB)
        local base = { [xi.slot.MAIN] = xi.item.BRONZE_SWORD, [xi.slot.SUB] = xi.item.LAUAN_SHIELD }
        local set = { [xi.slot.MAIN] = xi.item.GREATSWORD }
        local swap = xi.v2.gearswap
        assert(body:getEquipID(xi.slot.SUB) == xi.item.LAUAN_SHIELD)
        swap.put(body, body, base, set)
        assert(body:getEquipID(xi.slot.MAIN) == xi.item.BRONZE_SWORD and body:getEquipID(xi.slot.SUB) == xi.item.LAUAN_SHIELD)
        body:addItem(xi.item.GREATSWORD)
        swap.put(body, body, base, set)
        assert(body:getEquipID(xi.slot.MAIN) == xi.item.GREATSWORD and body:getEquipID(xi.slot.SUB) == 0)
        swap.put(body, body, base, base)
        assert(body:getEquipID(xi.slot.MAIN) == xi.item.BRONZE_SWORD and body:getEquipID(xi.slot.SUB) == xi.item.LAUAN_SHIELD)
    end)

    it('leaves headgear on until the cloak actually goes on', function()
        body = xi.test.world:spawnPlayer({ job = xi.job.WHM, level = 75, zone = xi.zone.SOUTHERN_SAN_DORIA })
        body:addItem(xi.item.COPPER_HAIRPIN)
        body:equipItem(xi.item.COPPER_HAIRPIN, nil, xi.slot.HEAD)
        local base = { [xi.slot.HEAD] = xi.item.COPPER_HAIRPIN }
        local set = { [xi.slot.BODY] = xi.item.VERMILLION_CLOAK }
        local swap = xi.v2.gearswap
        assert(body:getEquipID(xi.slot.HEAD) == xi.item.COPPER_HAIRPIN)
        swap.put(body, body, base, set)
        assert(body:getEquipID(xi.slot.HEAD) == xi.item.COPPER_HAIRPIN)
        body:addItem(xi.item.VERMILLION_CLOAK)
        swap.put(body, body, base, set)
        assert(body:getEquipID(xi.slot.HEAD) == 0 and body:getEquipID(xi.slot.BODY) == xi.item.VERMILLION_CLOAK)
        swap.put(body, body, base, base)
        assert(body:getEquipID(xi.slot.HEAD) == xi.item.COPPER_HAIRPIN and body:getEquipID(xi.slot.BODY) == 0)
    end)
end)
