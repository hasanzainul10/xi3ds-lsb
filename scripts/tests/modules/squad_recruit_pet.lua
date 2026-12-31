-----------------------------------
-- New squadmates keep the same character when their main job changes.
-----------------------------------
describe('Module: squad recruit pets', function()
    it('releases a wyvern on the move from Dragoon to Ninja and then Warrior', function()
        local member = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.DRG, level = 75 })
        member:spawnPet(xi.petId.WYVERN)
        assert(member:getPet(), 'the Dragoon needs a wyvern')

        xi.recruits.applyJobs(member, { mjob = xi.job.NIN }, false)
        assert(member:getMainJob() == xi.job.NIN)
        assert(member:getPet() == nil, 'the Ninja still has the wyvern')

        xi.recruits.applyJobs(member, { mjob = xi.job.WAR }, false)
        assert(member:getMainJob() == xi.job.WAR)
        assert(member:getPet() == nil, 'the Warrior still has the wyvern')
    end)

    it('keeps the same wyvern when only the support job changes', function()
        local member = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.DRG, level = 75 })
        member:spawnPet(xi.petId.WYVERN)
        local petId = member:getPet():getID()

        xi.recruits.applyJobs(member, { mjob = xi.job.DRG, sjob = xi.job.WHM }, false)
        assert(member:getSubJob() == xi.job.WHM)
        assert(member:getPet() and member:getPet():getID() == petId, 'support change dismissed the wyvern')
    end)
end)
