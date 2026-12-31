-----------------------------------
-- Kill and page shares use the same V2 record path before a limit break.
-----------------------------------
describe('Squad exp before the final limit break', function()
    it('banks exp on the job row up to one short of level 71', function()
        local owner = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, level = 70 })
        local body  = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, level = 70, job = xi.job.WAR })
        owner:setLevelCap(70)
        local id = SaveSquadMate(owner:getID(), 1, { name = 'Bank', race = xi.race.HUME_M, face = 0, nation = 0, mjob = xi.job.WAR, sjob = 0, template = 0 })
        assert(id and id > 0, 'expected a squad record')
        SetSquadJob(id, xi.job.WAR, 70, 0)
        local needed = GetSquadExpNeeded(70)
        assert(needed > 300, 'expected a level 70 exp table')

        -- Use a player as the body. The award already knows its squad id.
        assert(xi.v2.body.page(owner, body, id, 300))
        local job = GetSquad(owner:getID())[1].jobs[xi.job.WAR]
        assert(job.level == 70 and job.exp == 300, 'the first payment should go to the squad record')
        assert(xi.v2.body.page(owner, body, id, needed))
        job = GetSquad(owner:getID())[1].jobs[xi.job.WAR]
        assert(job.level == 70 and job.exp == needed - 1, 'the record should stop at 1 TNL')

        owner:setLevelCap(75)
        local after = AddSquadExp(id, xi.job.WAR, 1, owner:getLevelCap())
        assert(after.level == 71 and after.exp == 0, 'one more point should level the mate after the break')
    end)
end)
