-----------------------------------
-- The owner's pet rules use real abilities and equipped supplies.
-----------------------------------
local petRules = require('modules/custom/lua/squad_pet_rule')
local actions  = require('modules/custom/lua/player_pets')

describe('Player Beastmaster pet rules', function()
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

    local function addRule(command)
        player:setGambitsEnabled(true)
        player:removeAllGambits()
        player:addListener('SQUAD_PET_REQUEST', 'PET_RULE_TEST', actions.onRequest)
        player:addGambit(ai.t.SELF, { ai.c.HAS_PET, 0 }, { ai.r.PET, ai.s.SPECIFIC, command })
    end

    it('keeps a carried jug untouched until it is equipped', function()
        actions.onRequest(player, petRules.COMMANDS.CALL)
        assert(player:getLocalVar('SQUAD_PET_DONE') == 0 and not player:getPet())
        assert(player:getItemCount(jug) == 2)
        call()
    end)

    it('sends a jug pet to the current enemy through a Has Pet rule', function()
        local target = player.entities:moveTo('Wild_Rabbit')
        target:spawn()
        target:setMobMod(xi.mobMod.NO_MOVE, 1)
        target:setUnkillable(true)
        player:setPos(target:getXPos() + 3, target:getYPos(), target:getZPos())
        player:lookAt(target:getPos())
        call()
        target:updateClaim(player)
        addRule(petRules.COMMANDS.FIGHT)
        player:engage(target:getTargID())
        ticks(8)
        assert(player:isEngaged(), 'the character must engage')
        assert(player:getLocalVar('GAMBIT_PET_NEXT') > 0, 'Fight did not start')
        assert(pet:getTarget() and pet:getTarget():getID() == target:getID(), 'Fight missed the current enemy')
    end)

    it('waits for equipped food and spends one biscuit to heal an injured jug pet', function()
        call()
        pet:setHP(math.floor(pet:getMaxHP() / 3))
        local hp = pet:getHP()
        actions.onRequest(player, petRules.COMMANDS.REWARD)
        assert(player:getLocalVar('SQUAD_PET_DONE') == 0 and player:getItemCount(food) == 2)
        player:equipItem(food, nil, xi.slot.AMMO)
        assert(player:getEquipID(xi.slot.AMMO) == food, 'food not equipped')
        actions.onRequest(player, petRules.COMMANDS.REWARD)
        assert(player:getLocalVar('SQUAD_PET_DONE') == 1, 'Reward was refused')
        ticks(5)
        assert(pet:getHP() > hp and player:getItemCount(food) == 1, 'Reward must heal and consume one biscuit')
    end)
end)
