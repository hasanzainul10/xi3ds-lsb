-----------------------------------
-- Level Sync must not overwrite the earned job record.
-----------------------------------
describe('Squad panel level sync', function()
    it('shows the effective main level while retaining the earned level', function()
        local zone = xi.zone.WEST_RONFAURE
        local member = xi.test.world:spawnPlayer({ job = xi.job.WAR, level = 60, zone = zone })
        local target = xi.test.world:spawnPlayer({ job = xi.job.WAR, level = 25, zone = zone })
        local card = { mjob = xi.job.WAR, sjob = 0, jobs = { [xi.job.WAR] = { level = 60 } } }
        member.actions:inviteToParty(target)
        target.actions:acceptPartyInvite()
        xi.test.world:tick()
        assert(member:getPartySize() == 2, 'party not formed')
        member.actions:setLevelSync(target)
        xi.test.world:tick()
        assert(member:getMainLvl() == 25, 'Level Sync failed')
        assert(xi.squad.panelLevels(target, card, member) == 25, 'live panel must match the party level')
        assert(xi.squad.panelLevels(target, card, nil) == 60, 'absent member must show earned level')
        assert(card.jobs[xi.job.WAR].level == 60, 'earned level must not change')
    end)
end)
