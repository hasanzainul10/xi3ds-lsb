-----------------------------------
-- Use XI_MAIN_SQUAD_ALLIANCES=1 for this case. The launcher writes the marker and jobs together.
-----------------------------------
if not xi.squad or not xi.squad.alliancesOn() then
    return
end

describe('Venture jobs in an active alliance plan', function()
    local player
    local key

    after_each(function()
        if key then
            player:setCharVar(key, 0)
            DeleteSquadMate(player:getID(), 1)
        end
    end)

    it('uses a marked card at login and during play, but honours an explicit plan load', function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 75 })
        local plans = xi.alliance.plans
        local settings = xi.alliance.memberSettings
        assert(plans.on(player))

        local function saveCard(main, support)
            return SaveSquadMate(player:getID(), 1,
            {
                name = 'Voyager', race = xi.race.HUME_M, face = 0, nation = xi.nation.SANDORIA,
                mjob = main, sjob = support, template = 0,
            })
        end

        local function originalPlan()
            local plan = plans.empty()
            plan.name = 'voyages'
            plan.lineup[1][1] = 'voyager'
            plan.slots[1][1] = { name = 'voyager', job = 'WHM', sub = 'BLM' }
            return plan
        end

        local id = saveCard(xi.job.BLM, xi.job.RDM)
        key = string.format('SQUAD_VJOB_%d', id)
        player:setCharVar(key, xi.job.BLM * 32 + xi.job.RDM)
        local login = originalPlan()
        plans.use(player, login, 'log in')
        assert(login.slots[1][1].job == 'BLM' and login.slots[1][1].sub == 'RDM', 'login lost the phone edit')
        local card = settings.mateRow(player, id)
        assert(card.mjob == xi.job.BLM and card.sjob == xi.job.RDM, 'login rewrote the card')

        assert(saveCard(xi.job.WAR, xi.job.MNK) == id)
        player:setCharVar(key, xi.job.WAR * 32 + xi.job.MNK)
        settings.ventureJobs(player, GetSquad(player:getID()))
        local current = xi.alliance.record(player).plan.slots[1][1]
        assert(current.job == 'WAR' and current.sub == 'MNK', 'poll missed the new jobs')

        plans.use(player, originalPlan(), 'plan load')
        card = settings.mateRow(player, id)
        assert(card.mjob == xi.job.WHM and card.sjob == xi.job.BLM, 'plan load lost its explicit jobs')
        settings.ventureJobs(player, GetSquad(player:getID()))
        current = xi.alliance.record(player).plan.slots[1][1]
        assert(current.job == 'WHM' and current.sub == 'BLM', 'stale marker overwrote the new plan')
    end)
end)
