-----------------------------------
-- Run the real preview with a test owner. Keep its roster, file and import
-- interfaces private to this copy of the module, even on an unpatched map.
-----------------------------------
describe('Module: squad recruit preview', function()
    local function preview(count)
        local player = xi.test.world:spawnPlayer({ job = xi.job.WAR, level = 75, zone = xi.zone.SOUTHERN_SAN_DORIA })
        local ownerId = player:getID()
        local cards, bodies, bots, messages = {}, {}, {}, {}
        local reads, writes = 0, 0
        for slot = 1, count do
            local id = 16001000 + slot
            local name = string.format('Mate%s', string.char(96 + slot))
            cards[slot] = { id = 200 + slot, slot = slot, name = name, race = 1, face = 1 }
            bodies[id] = { owner = ownerId, mate = 100 + slot, name = name, mn = name, lk = 257, at = 1, off = 0, out = 0 }
            bots[id] = { name = name, online = false }
        end

        local owner = {}
        function owner:getID()
            return ownerId
        end

        function owner:printToPlayer(line)
            messages[#messages + 1] = line
        end

        local function unexpectedWrite()
            writes = writes + 1
            return false
        end

        local env =
        {
            xi = { recruits = {}, squad = {} },
            Module = {},
            io = {},
            math = math, string = string, table = table,
            next = next, rawget = rawget, pairs = pairs, ipairs = ipairs,
            pcall = pcall, type = type, tonumber = tonumber, tostring = tostring,
            BotLogin = unexpectedWrite, BotLogout = unexpectedWrite, BotJoinParty = unexpectedWrite,
            SaveSquadBodies = unexpectedWrite, SetServerVariable = unexpectedWrite,
        }
        env._G = env
        function env.require()
            return {}
        end

        function env.Module:new()
            return { addOverride = function() end }
        end

        function env.io.open(_, mode)
            assert(mode == 'r')
            return nil
        end

        function env.SquadBodyEngine()
            return 1
        end

        function env.GetServerVariable()
            return 0
        end

        function env.GetSquadBodies()
            reads = reads + 1
            return bodies
        end

        function env.GetSquad(id)
            assert(id == ownerId)
            return cards
        end

        function env.BotIsBot(id)
            return bots[id] ~= nil
        end

        function env.BotList()
            return bots
        end

        setfenv(assert(loadfile('modules/custom/lua/squad_recruits.lua')), env)()
        local total, clashes, checked = env.xi.recruits.conversionCheck(owner)
        assert(checked and total == count and #clashes == 0)
        assert(writes == 0, 'a conversion preview must not import or mark the roster')
        assert(reads == 1, 'the read-only roster must be used throughout the preview')
        for slot = 1, count do
            assert(bodies[16001000 + slot].mate == 100 + slot and cards[slot].id == 200 + slot)
        end

        return table.concat(messages, '\n')
    end

    it('does not start a legacy import on an empty first preview', function()
        assert(preview(0):find('0 squad mates', 1, true))
    end)

    it('counts all eighteen restored characters once without relinking them', function()
        local text = preview(18)
        assert(not text:find('more than 18', 1, true))
        for slot = 1, 18 do
            assert(text:find(string.format('Mate%s: keeps its previous character', string.char(96 + slot)), 1, true))
        end
    end)
end)
