-----------------------------------
-- The current hate holder and the physical Trick Attack anchor may differ.
-----------------------------------
describe('Squad physical Trick Attack', function()
    it('uses an assigned melee tank in the same party', function()
        local function spawn(job)
            return xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = job, level = 75 })
        end

        local thief = spawn(xi.job.THF)
        local pld   = spawn(xi.job.PLD)
        local war   = spawn(xi.job.WAR)
        for _, member in ipairs({ pld, war }) do
            thief.actions:inviteToParty(member)
            member.actions:acceptPartyInvite()
            xi.test.world:tick()
        end

        local mob = thief.entities:moveTo('Forest_Hare')
        mob:respawn()
        xi.test.world:skipTime(5)
        local x, y, z = mob:getXPos(), mob:getYPos(), mob:getZPos()
        war.actions:move(x + 2, y, z)
        pld.actions:move(x - 2, y, z)
        thief.actions:move(x + 2.7, y, z)
        pld:setLocalVar('SQUAD_ROLE', 17)
        war:setLocalVar('SQUAD_ROLE', 0)
        local function anchor()
            return xi.bots.trickAnchor(thief, mob, war):getID()
        end

        assert(anchor() == pld:getID(), 'expected tank role')
        pld:setLocalVar('SQUAD_ROLE', 18)
        assert(anchor() == war:getID(), 'expected attack target fallback')
        pld:setLocalVar('SQUAD_ROLE', 1)
        pld.actions:move(x - 6, y, z)
        assert(anchor() == war:getID(), 'tank is outside melee range')
        mob:respawn()
    end)
end)
