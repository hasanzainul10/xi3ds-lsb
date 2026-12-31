-- (2026-12-22, review: travel time) where and when a called squad mate's character logs in (squad_recruits.lua step), with the
-- real squad_recruits.lua and call_timer.lua and stand-ins for the engine. No server, no database, nothing is written.
--   luajit test_call_login_places.lua <server root>
local server = assert(arg[1])
local passed, failed = 0, 0
local function check(ok, what)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ' .. what .. '\n')
    end
end

package.path = server .. '/?.lua;' .. package.path
package.preload['modules/module_utils'] = function()
    Module = { new = function()
        return { addOverride = function() end }
    end }
    return true
end

local clock = 1000000
os.time = function() return clock end
print = function() end

local BODY, FIELD, DYNAMIS, ENTRANCE = 16000200, 100, 185, 234

-- a squad mate never called before, called in this area, in a fight or not: -> what happens
local function called(zone, mask, fighting)
    local w = { fight = fighting, placed = {}, logins = {} }
    local bots, db, vars, botVars = {}, {}, {}, {}
    local card = { id = 54, name = 'Mate', race = 2, face = 3, slot = 1, mjob = 4, sjob = 2, nation = 1, jobs = { [4] = { level = 41, exp = 0 } } }
    local you = {
        getID = function() return 41 end,
        getName = function() return 'Owner' end,
        getGMLevel = function() return 0 end,
        getZoneID = function() return zone end,
        getZone = function() return { getTypeMask = function() return mask end } end,
        getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end,
        getCharVar = function(_, k) return vars[k] or 0 end,
        setCharVar = function(_, k, v) vars[k] = v end,
        printToPlayer = function() end,
        isEngaged = function() return w.fight end,
        hasEnmity = function() return w.fight end,
        getBattlefield = function() end,
        getInstance = function() end,
        isInMogHouse = function() return false end,
    }
    you.getParty = function() return { you } end
    you.getAlliance, you.getPartyWithTrusts = you.getParty, you.getParty
    xi = {
        recruits = { STATE_PATH = 'none/x.lua' },
        squad = { MAX_SLOTS = 18 },
        settings = { main = {} },
        zoneType = { CITY = 1, DYNAMIS = 0x80, INSTANCED = 0x100 },
        objType = { PC = 1 },
        v2 = { pace = { beside = function() return 1, 2, 3 end } },
        alliance = { entry = { loginSpot = function(z, x, y, zz, r)
            if z == DYNAMIS then
                return ENTRANCE, 9, 9, 9, 0
            end

            return z, x, y, zz, r
        end } },
    }
    BotIsBot = function(n) return n >= 16000000 end
    BotList = function() return bots end
    BotJoinParty = function() return true end
    BotLogin = function(id)
        w.logins[#w.logins + 1] = bots[id].zone
        return true
    end
    BotPlace = function(id, z)
        w.placed[#w.placed + 1], bots[id].zone = z, z
        return true
    end
    BotLogout = function() end
    GetPlayerByID = function(n) return n == 41 and you or nil end
    GetPlayerIDByName = function() return 0 end
    GetSquad = function() return { card } end
    SetSquadJob = function() end
    SquadBodyEngine = function() return 1 end
    GetServerVariable = function() return 1 end
    SetServerVariable = function() end
    GetSquadBodies = function() return db end
    SaveSquadBodies = function(rows)
        db = rows
        return true
    end
    BotCreate = function() error('never an ordinary bot') end
    GetCharVar = function(id, k) return (botVars[id] or {})[k] or 0 end
    SetCharVar = function(id, k, v)
        botVars[id] = botVars[id] or {}
        botVars[id][k] = v
    end
    BotCreateSquad = function(name, _, _, _, _, z, _, _, _, entry)
        db[BODY], bots[BODY] = entry, { name = name, online = false, zone = z }
        return BODY, 'created', ''
    end

    package.loaded['modules/custom/lua/call_timer'] = nil
    dofile(server .. '/modules/custom/lua/squad_recruits.lua')
    xi.callTimer.baseSeconds = function() return 300 end
    xi.recruits.callMate(you, card, true)
    w.pass = function(seconds)
        clock = clock + seconds
        xi.recruits.tick(clock)
    end
    w.pass(100)
    return w
end

local w = called(FIELD, 0x02, false)
check(#w.placed == 0 and w.logins[1] == FIELD, 'a first call in the field: it logs in where it was saved, beside you')

w = called(FIELD, 0x02, true)
check(#w.logins == 0, 'a first call during your fight: it is not beside you while you fight')
w.pass(100)
check(#w.logins == 0, '... however often it is looked at')
w.fight = false
w.pass(10)
check(w.logins[1] == FIELD, '... it comes once the fight is over')

w = called(FIELD, 0x02, true)
w.pass(xi.callTimer.FIGHT_HOLD_S)
check(w.logins[1] == FIELD, 'a fight without an end holds it for FIGHT_HOLD_S at most')

w = called(DYNAMIS, 0x80, false)
check(w.placed[1] == ENTRANCE and w.logins[1] == ENTRANCE, 'in Dynamis: through the entrance')

w = called(DYNAMIS, 0x80, true)
w.fight = false
w.pass(10)
check(w.placed[1] == ENTRANCE and w.logins[1] == ENTRANCE, 'called during a fight in Dynamis: through the entrance too')

-- a character of before, saved in that Dynamis, whose trip waits out the fight: not logged in inside
for _, fight in ipairs({ true, false }) do
    w = called(DYNAMIS, 0x80, true)
    GetSquadBodies()[BODY].built = 1
    xi.recruits.forgetState()
    w.fight = fight
    w.pass(10)
    check(w.logins[1] == ENTRANCE, string.format('a character of before in Dynamis (%s): through the entrance', fight and 'fight' or 'no fight'))
end

io.write(string.format('test_call_login_places: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
