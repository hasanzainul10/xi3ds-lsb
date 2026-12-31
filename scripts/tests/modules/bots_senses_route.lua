-----------------------------------
-- A bot can receive a stale zone entry when checking a pull.
-----------------------------------
describe('Bot route with a missing monster position', function()
    it('ignores only the missing position and still checks other hazards', function()
        local senses = dofile('modules/custom/lua/bots_senses.lua')
        local start  = { x = 0, y = 0, z = 0 }
        local goal   = { x = 30, y = 0, z = 0 }
        local gone   = {}

        function gone:getPos()
            return nil
        end

        local way = senses.route(start, goal, { gone })
        assert(way and #way == 1 and way[1] == goal)

        local block = { x = 30, z = 0, r = 5 }
        assert(senses.route(start, goal, { gone }, nil, nil, nil, { block }) == nil)
    end)
end)
