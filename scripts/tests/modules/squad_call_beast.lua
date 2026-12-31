-----------------------------------
-- XI: Forever Offline: a squad mate that is a Beastmaster and uses Call Beast or Bestial Loyalty must not take the map
-- server down (2026-11-29, Art-Machine: "Frequent R0 suddenly").
--
-- beastmaster.lua getValidJugPetID asks getWeaponSubSkillType(xi.slot.AMMO). That was a static_cast to a player
-- without a type check, so for a squad mate (a trust) it read past the end of the entity and crashed in
-- CItem::isType. Now it answers 0 for anything that is not a player, and the squad ability rules
-- (squad_ability_rules.lua) never let a mate use those two abilities in the first place.
-----------------------------------
local squadSlot = 0

local function squadApi(name)
    local fn = rawget(_G, name)
    assert(type(fn) == 'function', 'the squad module function ' .. name .. ' is missing')
    return fn
end

local function spawnPlayer(job)
    local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = job or xi.job.WAR, level = 75, race = xi.race.HUME_M })
    player:setUnkillable(true)
    return player
end

local function spawnMate(player, job)
    squadSlot = squadSlot + 1
    local id = squadApi('SaveSquadMate')(player:getID(), squadSlot, { name = 'Beast' .. squadSlot, race = xi.race.HUME_M, face = 0, nation = 0, mjob = job, sjob = 0, template = 0 })
    assert(id ~= nil and id > 0, 'no squad record')
    local mate = squadApi('SpawnSquadMate')(player, { id = id, mjob = job, sjob = 0, mlevel = 75, slevel = 0, template = 0, race = xi.race.HUME_M, face = 0, equip = { [xi.slot.MAIN] = xi.item.HEAVY_AXE } })
    assert(mate ~= nil, 'the squad mate was not spawned')
    mate:setLocalVar('SQUAD_ID', id)
    xi.test.world:tickEntity(player)
    xi.test.world:skipTime(2)
    return mate
end

describe('Squad Beastmaster: Call Beast', function()
    it('getWeaponSubSkillType is 0 for a squad mate, for every slot', function()
        local player = spawnPlayer()
        local mate   = spawnMate(player, xi.job.BST)

        for _, slot in ipairs({ xi.slot.MAIN, xi.slot.SUB, xi.slot.RANGED, xi.slot.AMMO }) do
            assert(mate:getWeaponSubSkillType(slot) == 0, 'slot ' .. slot .. ': not 0 for a squad mate')
        end
    end)

    it('the Call Beast and Bestial Loyalty scripts run on a squad mate without a crash and call no pet', function()
        local player = spawnPlayer()
        local mate   = spawnMate(player, xi.job.BST)
        assert(mate:getPet() == nil, 'the mate already has a pet')

        xi.job_utils.beastmaster.useCallBeast(mate, mate, nil)
        xi.job_utils.beastmaster.useBestialLoyalty(mate, mate, nil)
        xi.test.world:skipTime(1)

        assert(mate:getPet() == nil, 'a pet was called without a jug')
    end)

    it('a real player cannot use the bot order to call without a jug', function()
        local player = spawnPlayer(xi.job.BST)
        player:setLocalVar('GAMBIT_LEADER', player:getID())
        player:setLocalVar('BOT_BEAST_ORDER', player:getID())
        assert(xi.job_utils.beastmaster.checkCallBeast(player, player, nil) == xi.msg.basic.NO_JUG_PET_ITEM)
        xi.job_utils.beastmaster.useCallBeast(player, player, nil)
        assert(player:getPet() == nil)
    end)

    it('a player still reads the jug pet of the jug in the ammo slot', function()
        local player = spawnPlayer(xi.job.BST)
        player:addItem(xi.item.JUG_OF_CARROT_BROTH)
        player:equipItem(xi.item.JUG_OF_CARROT_BROTH)
        xi.test.world:tickEntity(player)

        local jug = player:getEquippedItem(xi.slot.AMMO)
        assert(jug ~= nil and jug:getID() == xi.item.JUG_OF_CARROT_BROTH, 'the jug was not equipped')
        -- (item_weapon.sql: carrot_broth has sub skill type 22, the pet id Call Beast calls)
        assert(player:getWeaponSubSkillType(xi.slot.AMMO) == 22, 'the jug pet id was not read for a player: ' .. tostring(player:getWeaponSubSkillType(xi.slot.AMMO)))
    end)

    it('the squad ability rules leave Call Beast and Bestial Loyalty out for a Beastmaster mate, Reward stays', function()
        local rules = require('modules/custom/lua/squad_ability_rules')
        local player = spawnPlayer()
        local mate   = spawnMate(player, xi.job.BST)

        assert(rules.allowGambit(mate, xi.jobAbility.CALL_BEAST) == false, 'Call Beast is allowed for a squad mate')
        assert(rules.allowGambit(mate, xi.jobAbility.BESTIAL_LOYALTY) == false, 'Bestial Loyalty is allowed for a squad mate')
        assert(rules.allowGambit(mate, xi.jobAbility.REWARD) == true, 'Reward is no longer allowed')
    end)
end)
