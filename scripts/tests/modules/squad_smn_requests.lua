-----------------------------------
-- Summoner orders on New squadmates.
-----------------------------------
describe('Module: squad Summoner requests', function()
    it('uses the master command distance for pacts and the ability distance for Steal', function()
        local requests = require('modules/custom/v2/requests')
        local steal = GetAbility(xi.jobAbility.STEAL)
        assert(requests.abilityRange(GetAbility(xi.jobAbility.POISON_NAILS)) == 20)
        assert(requests.abilityRange(GetAbility(xi.jobAbility.AERIAL_ARMOR)) == 20)
        assert(requests.abilityRange(steal) == steal:getRange())
    end)

    it('lets a temporary Carbuncle order expire without rewriting Auto', function()
        local pets = require('modules/custom/lua/bots_pets')
        local smn = require('modules/custom/lua/squad_summoner')
        local owner = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
        local member = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.SMN, level = 75 })
        local choice = smn.choiceVar(member:getID())
        owner:setCharVar(choice, 0)
        member:setLocalVar('GAMBIT_LEADER', owner:getID())
        member:setLocalVar('SMN_ORDER_LEADER', owner:getID())
        member:setLocalVar('SMN_ORDER', smn.indexOf('CARBUNCLE'))
        member:setLocalVar('SMN_MANUAL_UNTIL', os.time() + smn.MANUAL_SECONDS)
        assert(pets.smnPrefs(member).choice == smn.indexOf('CARBUNCLE'))
        assert(owner:getCharVar(choice) == 0)
        member:setLocalVar('SMN_MANUAL_UNTIL', os.time() - 1)
        assert(pets.smnPrefs(member).choice == 0)
    end)

    it('holds the physical weakness avatar only on the enemy that requested it', function()
        local pets = require('modules/custom/lua/bots_pets')
        local smn = require('modules/custom/lua/squad_summoner')
        local member = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.SMN, level = 35 })
        local target = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
        member:addSpell(xi.magic.spell.SHIVA)
        member:addSpell(xi.magic.spell.IFRIT)
        member:spawnPet(xi.petId.CARBUNCLE)
        target:setMod(xi.mod.PIERCE_SDT, 2500)
        target:setMod(xi.mod.ICE_RES_RANK, -3)
        local prefs = { S = smn, choice = 0 }
        local state =
        {
            smnPhysicalFoe    = target:getID(),
            smnPhysicalAvatar = 'CARBUNCLE',
            smnPhysicalUntil  = os.time() + smn.PENDING_SECONDS,
        }

        assert(smn.weakPhysicalPact(member, nil, target) == 'POISON_NAILS')
        assert(smn.betterAvatar(target, member:getMainLvl(), pets.avatarHas(member), 'CARBUNCLE') == 'SHIVA')
        assert(not pets.smnSettle(member, state, prefs, target))
        assert(member:getPet():getPetID() == xi.petId.CARBUNCLE)
        state.smnPhysicalFoe = member:getID()
        assert(pets.smnSettle(member, state, prefs, target))
        assert(member:getPet():getPetID() == xi.petId.SHIVA)
    end)
end)
