-----------------------------------
-- The owner's pet rules use real abilities and equipped supplies.
-----------------------------------
local petRules = require('modules/custom/lua/squad_pet_rule')
local actions  = require('modules/custom/lua/player_pets')

describe('Player Beastmaster stock conditions', function()
    local player
    local pet
    local jug = xi.item.JUG_OF_CARROT_BROTH
    local food = xi.item.PET_FOOD_ALPHA_BISCUIT

    local function ticks(n)
        for _ = 1, n do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end
    end

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.BST, level = 75 })
        player:setUnkillable(true)
        player:addItem(jug, 2)
        player:addItem(food, 2)
    end)

    local function call()
        player:equipItem(jug, nil, xi.slot.AMMO)
        assert(player:getEquipID(xi.slot.AMMO) == jug, 'jug not equipped')
        actions.onRequest(player, petRules.COMMANDS.CALL)
        assert(player:getLocalVar('SQUAD_PET_DONE') == 1, 'Call Beast was refused')
        ticks(6)
        pet = player:getPet()
        assert(pet and player:hasJugPet(), 'no jug pet')
        assert(player:getItemCount(jug) == 1, 'Call Beast must consume one jug')
        -- The throttle uses wall time. Start a distinct command after the simulated ticks.
        player:setLocalVar('GAMBIT_PET_NEXT', 0)
    end


    local function start()
        local mob = player.entities:moveTo(17186864)
        mob:respawn()
        ticks(5)
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setUnkillable(true)
        mob:setAutoAttackEnabled(false)
        mob:setMaxHP(6000)
        mob:setHP(6000)
        player:setPos(mob:getXPos() + 2, mob:getYPos(), mob:getZPos())
        player:lookAt(mob:getPos())
        call()
        mob:updateClaim(player)
        mob:updateEnmity(player)
        player:engage(mob:getTargID())
        ticks(2)
        player:setGambitsEnabled(true)
        player:removeAllGambits()
        player:addListener('SQUAD_PET_REQUEST', 'TEST_PET_STOCK', actions.onRequest)
        return mob
    end

    it('orders Fight when the pet is not fighting the same enemy', function()
        local target = start()
        player:addGambit(ai.t.SELF, { ai.c.NOT_PET_FIGHTS_ENEMY, 0 }, { ai.r.PET, ai.s.SPECIFIC, petRules.COMMANDS.FIGHT })
        ticks(8)
        assert(player:getLocalVar('GAMBIT_PET_NEXT') > 0, 'Fight was never attempted')
        assert(pet:getTarget() and pet:getTarget():getID() == target:getID(), 'Fight did not use the current enemy')
    end)

    it('uses Reward from a pet HP condition only after equipping food', function()
        start()
        pet:setHP(math.floor(pet:getMaxHP() / 4))
        local hp = pet:getHP()
        player:addGambit(ai.t.SELF, { ai.c.HPP_LT + ai.subject.PET * ai.SUBJECT_STEP, 50 }, { ai.r.PET, ai.s.SPECIFIC, petRules.COMMANDS.REWARD })
        ticks(6)
        assert(player:getItemCount(food) == 2 and player:getLocalVar('GAMBIT_PET_NEXT') == 0)
        player:equipItem(food, nil, xi.slot.AMMO)
        assert(player:getEquipID(xi.slot.AMMO) == food)
        ticks(10)
        local report = player:getGambitReports()[1] or {}
        assert(player:getItemCount(food) == 1 and pet:getHP() > hp, string.format(
            'Reward refused %s, HP %d to %d, food %d', tostring(report.reason), hp, pet:getHP(), player:getItemCount(food)))
    end)
end)
