describe('Phomiuna Aqueducts Minotaur draw-in', function()
    it('only draws in alliance members still in the Aqueducts', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.PHOMIUNA_AQUEDUCTS })
        local remote = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO })
        local fight  = xi.zones.Phomiuna_Aqueducts.mobs.Minotaur.onMobFight
        local drawIn = stub('DrawIn')
        local moves  = 0

        -- Model a mixed-zone roster while the Minotaur still has a local target.
        local target =
        {
            getObjType = function()
                return xi.objType.PC
            end,
            getAlliance = function()
                return { player, remote }
            end,
        }

        local mob =
        {
            getZoneID = function()
                return xi.zone.PHOMIUNA_AQUEDUCTS
            end,
            useMobAbility = function()
                moves = moves + 1
            end,
        }

        player:setPos(60, 1, 290)
        remote:setPos(0, 0, 20)
        local expired = GetSystemTime() - 1
        remote:setLocalVar('[Draw-In]WaitTime', expired)
        fight(mob, target)
        drawIn:called(0)
        assert(moves == 0, 'a remote member triggered a TP move')
        assert(remote:getLocalVar('[Draw-In]WaitTime') == expired, 'remote timer changed')

        player:setPos(60, 1, 280)
        player:setLocalVar('[Draw-In]WaitTime', expired)
        fight(mob, target)
        drawIn:called(1)
        assert(drawIn.calls[1].args[1]:getID() == player:getID(), 'wrong member drawn in')
        assert(moves == 1, 'local draw-in should trigger one TP move')
    end)
end)
