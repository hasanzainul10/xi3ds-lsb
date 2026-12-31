-----------------------------------
-- A manually slept enemy is not an awake replacement for a marked sleeper.
-----------------------------------
describe('Squad awake replacement', function()
    it('ignores an unmarked Sleep II add when leaving a marked Lullaby add', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.BRD, level = 60 })
        local marked = player.entities:moveTo('Forest_Hare')
        local unmarked = player.entities:get('Wild_Rabbit')
        local awake = player.entities:get('Carrion_Worm')
        for _, mob in ipairs({ marked, unmarked, awake }) do
            mob:respawn()
        end

        xi.test.world:skipTime(5)
        marked:setLocalVar('ALLY_SLEPT', player:getID())
        assert(marked:addStatusEffect(xi.effect.LULLABY, { power = 1, duration = 60, origin = player }))
        assert(unmarked:addStatusEffect(xi.effect.SLEEP_II, { power = 1, duration = 60, origin = player }))
        local function member(id, target)
            return {
                getID = function() return id end,
                isEngaged = function() return true end,
                getTarget = function() return target end,
            }
        end

        local leader = {
            getAlliance = function() return { member(1, unmarked), member(2, awake) } end,
            checkDistance = function() return 6 end,
        }
        local chosen = xi.bots.awakeFoe(player, leader, marked)
        marked:setLocalVar('ALLY_SLEPT', 0)
        marked:delStatusEffect(xi.effect.LULLABY)
        unmarked:delStatusEffect(xi.effect.SLEEP_II)
        assert(chosen:getID() == awake:getID(), 'redirected onto a sleeping add')
    end)
end)
