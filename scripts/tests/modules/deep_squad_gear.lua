-----------------------------------
-- Isolated xi_test. Real character equipment, learned abilities and weapon skill dispatch.
-----------------------------------
describe('Deep squad gear and job controls', function()
    it('uses preferred Penta Thrust as WAR75 NIN37 with a polearm', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 75 })
        xi.recruits.applyJobs(player,
        {
            mjob = xi.job.WAR,
            sjob = xi.job.NIN,
            jobs = { [xi.job.WAR] = { level = 75 }, [xi.job.NIN] = { level = 37 } },
        }, true)
        assert(player:getMainLvl() == 75 and player:getSubJob() == xi.job.NIN and player:getSubLvl() == 37, 'job setup')
        player:setSkillLevel(xi.skill.POLEARM, 2000)
        player:addItem(xi.item.SPEAR)
        player:equipItem(xi.item.SPEAR, nil, xi.slot.MAIN)
        assert(player:getEquipID(xi.slot.MAIN) == xi.item.SPEAR, 'spear not equipped')
        local ws = xi.weaponskill.PENTA_THRUST
        local known = false
        for _, entry in ipairs(GetSquadWeaponSkillIds(player)) do
            known = known or entry.id == ws
        end

        assert(known, 'Penta Thrust missing from usable list')
        player:setUnkillable(true)
        local mob = player.entities:moveTo('Wild_Rabbit')
        mob:spawn()
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setUnkillable(true)
        xi.test.world:skipTime(1)
        mob:updateClaim(player)
        player:setPos(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())
        player:lookAt(mob:getPos())
        player:setGambitsEnabled(true)
        player:removeAllGambits()
        assert(SquadPreferWeaponSkills(player, { ws }) == 1, 'preferred Penta Thrust rejected')
        local used = {}
        player:addListener('WEAPONSKILL_USE', 'DEEP_PENTA', function(_, _, skill)
            used[#used + 1] = skill:getID()
        end)
        player:addGambit(ai.t.SELF, { ai.c.TP_GTE, 1000 }, { ai.r.WS, ai.s.HIGHEST, 0 })
        player:setTP(3000)
        mob:updateEnmity(player)
        player:engage(mob:getTargID())
        for _ = 1, 8 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end

        assert(used[1] == ws, string.format('first skill was %s', tostring(used[1])))
    end)

    it('wears both copies of a nonrare ring and earring through the squad kit', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 75 })
        local outfit =
        {
            [xi.slot.RING1] = xi.item.BRASS_RING, [xi.slot.RING2] = xi.item.BRASS_RING,
            [xi.slot.EAR1] = xi.item.BONE_EARRING, [xi.slot.EAR2] = xi.item.BONE_EARRING,
        }

        for _, item in pairs(outfit) do
            player:addItem(item)
        end

        local changed, missing = xi.recruits.kit.wear(player, outfit, true)
        assert(changed and missing == 0, 'an owned pair failed to equip')
        for slot, item in pairs(outfit) do
            assert(player:getEquipID(slot) == item, string.format('empty paired slot %d', slot))
        end
    end)

    it('equips the selected Acid Bolt stack on THF64 despite spare Rusty Bolts', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.THF, level = 64 })
        player:addItem(xi.item.RUSTY_BOLT, 10)
        local outfit = { [xi.slot.RANGED] = xi.item.CROSSBOW, [xi.slot.AMMO] = xi.item.ACID_BOLT }
        local card = { mjob = xi.job.THF, mlvl = 64, equip = { [xi.job.THF] = outfit } }
        local changed, missing = xi.recruits.kit.outfit(player, card, true, nil, outfit)
        assert(changed and missing == 0, 'shared outfit was not issued')
        assert(player:getEquipID(xi.slot.RANGED) == xi.item.CROSSBOW, 'crossbow missing')
        assert(player:getEquipID(xi.slot.AMMO) == xi.item.ACID_BOLT, 'wrong stack on THF64')
        assert(player:getItemCount(xi.item.RUSTY_BOLT) == 10, 'unrelated stack changed')
    end)

    it('equips Vermillion Cloak and clears the head immediately on WHM59', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WHM, level = 59 })
        player:addItem(xi.item.SILVER_HAIRPIN)
        player:equipItem(xi.item.SILVER_HAIRPIN, nil, xi.slot.HEAD)
        assert(player:getEquipID(xi.slot.HEAD) == xi.item.SILVER_HAIRPIN)
        player:addItem(xi.item.VERMILLION_CLOAK)
        local changed, missing = xi.recruits.kit.wear(player, { [xi.slot.BODY] = xi.item.VERMILLION_CLOAK }, true)
        assert(changed and missing == 0, 'cloak was not worn in the first pass')
        assert(player:getEquipID(xi.slot.HEAD) == 0 and player:getEquipID(xi.slot.BODY) == xi.item.VERMILLION_CLOAK)
    end)

    it('consults native COR eligibility for Puppet and Drachen Roll at era levels', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.COR, level = 35 })
        local party = require('modules/custom/lua/bots_party')
        local puppet = { ability = xi.jobAbility.PUPPET_ROLL, lvl = 23 }
        local drachen = { ability = xi.jobAbility.DRACHEN_ROLL, lvl = 52 }
        assert(party.rollReady(player, puppet, 35), 'COR35 cannot learn Puppet Roll')
        assert(not party.rollReady(player, drachen, 35), 'COR35 tried to learn Drachen Roll')
        player:setLevel(52)
        assert(party.rollReady(player, drachen, 52), 'COR52 cannot learn Drachen Roll')
    end)
end)
