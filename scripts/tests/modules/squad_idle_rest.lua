-----------------------------------
-- A spell request can time out while Escape or Teleport is still casting.
-----------------------------------
describe('Module: squad idle rest', function()
    it('waits for the cast and distinguishes logout from intentional healing', function()
        local caster = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        local leader = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        local bot = {}
        function bot:getID()
            return caster:getID()
        end
        function bot:getCurrentAction()
            return xi.action.category.MAGIC_CASTING
        end

        assert(xi.bots.idleRestBusy(bot, leader, {}, false))
        assert(not xi.bots.idleRestBusy(caster, leader, {}, false))
        local leaving = {}
        function leaving:hasStatusEffect(effect)
            return effect == xi.effect.LEAVEGAME
        end

        assert(xi.bots.idleRestBusy(caster, leaving, {}, false))
        assert(xi.bots.idleRestBusy(caster, leaving, {}, true))
    end)
end)
