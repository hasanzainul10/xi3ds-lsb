-----------------------------------
-- Exercise the engine pet bindings during the return to the Spire circle.
-----------------------------------
describe('Squad arena jug pet', function()
    it('keeps the same idle jug when the engine has removed the member from the fight', function()
        local owner = xi.test.world:spawnPlayer({ zone = xi.zone.SPIRE_OF_DEM, job = xi.job.WAR, level = 30 })
        local mate  = xi.test.world:spawnPlayer({ zone = xi.zone.SPIRE_OF_DEM, job = xi.job.BST, level = 30 })
        owner:setPos(0, -3.812, 243.999, 0)
        mate:setPos(owner:getPos())
        mate:spawnPet(xi.petId.TIGER_FAMILIAR)
        local pet = assert(mate:getPet(), 'missing level 30 jug')
        local id = pet:getID()
        pet:setPos(-240, 60, 0, 0)
        assert(pet:checkDistance(mate) > xi.v2.arena.LOST, 'the pet must start in the previous room')

        -- The owner and member are already at the circle. No bot movement or registration is needed.
        local state = { inArena = true }
        assert(not xi.v2.arena.tick(mate, state, owner))
        assert(mate:getPet():getID() == id and pet:checkDistance(mate) < 1, 'the existing jug must follow')
    end)
end)
