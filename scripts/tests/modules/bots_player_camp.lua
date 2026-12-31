-----------------------------------
-- A monster can walk away from its spawn while a player stays there.
-----------------------------------
describe('Bot camp spacing around players', function()
    local function findCamp(spawnX, snapX, size, botOnly, occupied)
        local zone = {}
        local player = {}
        local mob = {}
        local function point(x)
            return { x = x, y = 0, z = 0 }
        end

        function zone:getID()
            return xi.zone.VALKURM_DUNES
        end

        function zone:getPlayers()
            return { player }
        end

        function zone:getMobs()
            return { mob }
        end

        function zone:isNavigablePoint()
            return true
        end

        function zone:findClosestNavPoint(pos)
            return snapX and point(snapX) or pos
        end

        function player:getID()
            return 1
        end

        function player:getPos()
            return point(0)
        end

        function mob:getAllegiance()
            return xi.allegiance.MOB
        end

        function mob:getID()
            return 2
        end

        function mob:getMainLvl()
            return 15
        end

        function mob:isAlive()
            return true
        end

        function mob:isNM()
            return false
        end

        function mob:getName()
            return 'Snipper'
        end

        function mob:getPos()
            return point(95)
        end

        function mob:getSpawnPos()
            return point(spawnX)
        end

        local env = setmetatable({}, { __index = _G })
        env.GetZone = function()
            return zone
        end
        env.BotIsBot = function()
            return botOnly == true
        end
        local senses = {}
        function senses.campRisk()
            return {}
        end

        env.require = function(name)
            return name == 'modules/custom/lua/bots_senses' and senses or {}
        end
        env.math = setmetatable({}, { __index = math })
        env.math.random = function()
            return 0 -- place the camp 12 yalms east of the spawn every time
        end

        local hunt = {}
        local shared = { onSetup = {}, onSetCraft = {} }
        for _, part in ipairs({ 'data', 'util', 'camps', 'fight' }) do
            local path = string.format('modules/custom/lua/bots_hunt_%s.lua', part)
            setfenv(assert(loadfile(path)), env)(hunt, shared)
        end

        return hunt.findCamp(zone:getID(), 15, size, 15, occupied and { point(95) } or {})
    end

    it('rejects a fallback camp on a player even when the monster walked away', function()
        assert(findCamp(38, nil, 3) == nil)
    end)

    it('checks the final navigation point for a solo bot too', function()
        assert(findCamp(73, 80, nil) == nil)
    end)

    it('keeps a valid camp just outside the player buffer', function()
        assert(findCamp(73, 81, 3).x == 81)
    end)

    it('still allows a fallback near other bots', function()
        assert(findCamp(38, nil, 3, true, true).x == 50)
    end)
end)
