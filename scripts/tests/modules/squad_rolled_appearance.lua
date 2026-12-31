-----------------------------------
-- Real test character, disposable in-memory owner, roster and Fate result.
-- The existing character needs a visual refresh even at the same job level.
-----------------------------------
describe('Module: squad rolled appearance', function()
    local function fixture()
        local body = xi.test.world:spawnPlayer({ job = xi.job.WAR, level = 30, zone = xi.zone.SOUTHERN_SAN_DORIA })
        local job = body:getMainJob()
        local card =
        {
            id = 7, slot = 1, race = 1, face = 0, mjob = job, sjob = body:getSubJob(),
            jobs = { [job] = { level = body:getJobLevel(job) } },
        }
        local owner = { manual = 0 }
        function owner:getCharVar(key)
            assert(key == 'SQUAD_LOOK_7')
            return self.manual
        end

        local env =
        {
            xi = { recruits = {}, squad = {}, hardcore = {} }, Module = {},
            math = math, string = string, table = table, os = { time = os.time },
            next = next, rawget = rawget, pairs = pairs, ipairs = ipairs,
            pcall = pcall, type = type, tonumber = tonumber, tostring = tostring,
        }
        env._G = env
        function env.require()
            return {}
        end

        function env.Module:new()
            return { addOverride = function() end }
        end

        function env.xi.hardcore.randomSquadLook(player, mate)
            assert(player == owner and mate.id == card.id)
            return owner.race, owner.face
        end

        function env.SquadBodyEngine()
            return 1
        end

        function env.GetSquadBodies()
            return { [body:getID()] = { owner = 21, mate = card.id, built = 1, off = 0, out = 1 } }
        end

        function env.SaveSquadBodies()
            error('display refresh cannot save the roster')
        end

        function env.GetPlayerByID(id)
            assert(id == 21)
            return owner
        end

        function env.GetSquad(id)
            assert(id == 21)
            return { card }
        end

        setfenv(assert(loadfile('modules/custom/lua/squad_recruits.lua')), env)()
        local race = body:getRace()
        return owner, card, function()
            assert(env.xi.recruits.rebuild(body) == false)
            assert(body:getRace() == race)
            return body:getLocalVar('SQUAD_CARD_MODEL')
        end
    end

    it('shows the roll and a later race choice without consuming a manual pick', function()
        local owner, card, read = fixture()
        owner.race, owner.face = 7, 14
        assert(read() == 7 * 256 + 14)
        owner.race, owner.face = 8, 0
        assert(read() == 8 * 256)
        assert(owner.manual == 0 and card.race == 1 and card.face == 0)
        owner.face = 16
        assert(read() == 0)
    end)

    it('only mirrors a normal card after a confirmed look', function()
        local owner, card, read = fixture()
        card.race, card.face = 6, 3
        assert(read() == 0)
        owner.manual = 1
        assert(read() == 6 * 256 + 3)
        card.race = 0
        assert(read() == 0)
    end)

    it('prefers a valid roll and keeps a confirmed choice when a roll is unavailable', function()
        local owner, card, read = fixture()
        owner.manual, card.race, card.face = 1, 6, 3
        owner.race, owner.face = 8, 0
        assert(read() == 8 * 256)
        owner.face = 16
        assert(read() == 6 * 256 + 3)
        owner.race, owner.face = nil, nil
        assert(read() == 6 * 256 + 3)
        assert(owner.manual == 1 and card.race == 6 and card.face == 3)
    end)
end)
