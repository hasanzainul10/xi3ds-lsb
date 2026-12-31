-----------------------------------
-- The server can grant ownership before the target starts moving.
-----------------------------------
describe('Incoming PC claim on a Beadeaux Ooze', function()
    it('does not pick an already claimed but idle target beside the bot', function()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.BEADEAUX, job = xi.job.WAR, level = 75 })
        local ooze = p.entities:moveTo(17379352)
        ooze:respawn()
        xi.test.world:skipTime(5)
        local shared = { PLAYER_SPACE = 18, WATCH_RANGE = 12 }
        local env = setmetatable({}, { __index = _G })
        env._G = env
        setfenv(assert(loadfile('modules/custom/lua/bots_hunt_util.lua')), env)({}, shared)
        local bot = {}
        function bot:getID() return 21234567 end
        function bot:getPos() return p:getPos() end
        function bot:hasClaim() return false end
        local function available()
            return shared.freeMob(ooze, bot, { p }, { [bot:getID()] = true })
        end

        assert(available(), 'unclaimed Ooze should be available')
        ooze:updateClaim(p)
        assert(p:hasClaim(ooze) and not ooze:isEngaged(), 'expected ownership before engagement')
        assert(not available(), 'PC bot chose the player claim')
        assert(p:hasClaim(ooze), 'selection changed the original claim')
        function bot:hasClaim(target) return target:getID() == ooze:getID() end
        assert(available(), 'shared party claim was treated as a rival')
        function bot:hasClaim() return false end
        ooze:updateClaim(nil)
        assert(available(), 'released Ooze stayed excluded')
    end)
end)
