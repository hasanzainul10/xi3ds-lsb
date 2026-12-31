-----------------------------------
-- A high-level body can arrive before its lower-level job record is applied.
-----------------------------------
describe('Recruit level announcements', function()
    local perk, notice
    before_each(function()
        perk, notice = xi.v2.member.perk, xi.alliance.notice
    end)
    after_each(function()
        xi.v2.member.perk, xi.alliance.notice = perk, notice
    end)

    it('does not tell a level 66 owner that a level 55 recruit plays at 66', function()
        local zone = xi.zone.WEST_RONFAURE
        local owner = xi.test.world:spawnPlayer({ zone = zone, job = xi.job.WAR, level = 66 })
        local body = xi.test.world:spawnPlayer({ zone = zone, job = xi.job.WAR, level = 75 })
        local job = { level = 55 }
        local card = { id = 7, mjob = xi.job.WAR, jobs = { [xi.job.WAR] = job } }
        local cache = { [owner:getID()] = { card } }
        local entry = { owner = owner:getID(), mate = card.id }
        local lines, state = {}, {}
        xi.v2.member.perk = function(_, name)
            return name == 'levelLimit'
        end
        xi.alliance.notice = function(_, key)
            lines[#lines + 1] = key
        end

        local function apply()
            xi.recruits.levelLimit(body, owner, state, entry, cache)
        end

        apply()
        assert(body:getMainLvl() == 66 and #lines == 0, 'stale login level must not be announced')
        body:setLevel(55)
        apply()
        assert(body:getMainLvl() == 55 and #lines == 0, 'level 55 must stay at 55')
        job.level = 75
        body:setLevel(75)
        apply()
        apply()
        assert(body:getMainLvl() == 66 and #lines == 1 and lines[1] == 'lvlcap:66', 'expected one true reduction')
    end)
end)
