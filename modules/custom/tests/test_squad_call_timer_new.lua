-- The call/death timer for New squadmates (squad.lua callWithCooldown, squad_recruits.lua R.call). (2026-12-19, the owner's
-- travel-time decisions) it is the time the squadmate travels: a call by the player is accepted at once, whatever way it is
-- made, and in the field starts a trip (its body's [Bot]BackAt) unless one runs; the game bringing a squadmate back starts none.
--   luajit test_squad_call_timer_new.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_call_timer_new.lua <server folder>')
package.path = string.format('%s/?.lua;%s', SERVER, package.path)
local passed, failed = 0, 0
local realPrint = print
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        realPrint(string.format('FAIL: %s', label))
    end
end

print = function() end

local clock = 1000000
os.time = function()
    return clock
end

local STATE = string.format('%s/test_squad_call_timer_state.lua', os.getenv('TEMP') or '.')
local function clean()
    for _, ending in ipairs({ '', '.bak', '.tmp' }) do
        os.remove(string.format('%s%s', STATE, ending))
    end
end

clean()

-- ---------------------------------------------------------------- the world: one player, two New squadmates
local MATE, BODY, MATE2, BODY2 = 7, 16000020, 8, 16000021
local rows = {
    { id = MATE, slot = 1, name = 'Zelda', race = 6, face = 3, mjob = 5, sjob = 3, jobs = { [5] = { level = 30, exp = 0 } } },
    { id = MATE2, slot = 2, name = 'Ayame', race = 1, face = 1, mjob = 12, sjob = 1, jobs = { [12] = { level = 30, exp = 0 } } },
}
local online = {}
function GetSquad() return rows end
function BotIsBot(id) return id >= 16000000 end
function BotList() return { [BODY] = { online = online[BODY] == true }, [BODY2] = { online = online[BODY2] == true } } end
function BotLogin() return true end
function BotLogout() return true end
function BotJoinParty() return true end
function BotLeaveParty() end

Module = { new = function() return { addOverride = function() end } end }
for _, name in ipairs({ 'modules/module_utils', 'modules/custom/v2/member', 'modules/custom/v2/pace', 'modules/custom/v2/party' }) do
    package.preload[name] = function() return true end
end

package.preload['modules/custom/lua/squad_config'] = function() return { call_cooldown_min = 5 } end

local said, vars, people = {}, {}, {}
local you = {}
function you:getID() return 21 end
function you:getName() return 'You' end
function you:getCharVar(k) return vars[k] or 0 end
function you:setCharVar(k, v) vars[k] = v end
function you:getLocalVar() return 0 end
function you:setLocalVar() end
function you:getZoneID() return 100 end
function you:getGMLevel() return 0 end
function you:inMogHouse() return false end
function you:isAlive() return true end
function you:getParty() return { you } end
function you:getPartyWithTrusts() return { you } end
function you:printToPlayer(text) said[#said + 1] = text end
people[21] = you
function GetPlayerByID(id) return people[id] end
local offline = {} -- (the bodies are offline: their vars by id)
function GetCharVar(id, k) return (offline[id] or {})[k] or 0 end
function SetCharVar(id, k, v)
    offline[id] = offline[id] or {}
    offline[id][k] = v
end

xi = {
    msg = { channel = { SYSTEM_3 = 29 } },
    recruits = { STATE_PATH = STATE },
    squad = { MAX_SLOTS = 18, alliancesOn = function() return false end, plansOn = function() return false end, fallenWait = function() return nil end },
    settings = { main = {}, map = {} }, objType = { PC = 1, TRUST = 4 }, zoneMisc = {}, zone = {},
    v2 = { member = { perk = function() return false end }, pace = {} },
}
function GetServerVariable(key)
    return key == xi.recruits.IMPORTED_VAR and 1 or 0
end

dofile(SERVER .. '/modules/custom/tests/squad_body_fixture.lua')
assert(loadfile(string.format('%s/modules/custom/lua/squad_recruits.lua', SERVER)))()
local R = xi.recruits
R.newBodies = function() return true end
local state = R.loadState()
local function entry(mate)
    return { owner = 21, at = 1, out = 0, name = mate.name, mj = mate.mjob, ml = 30, sj = 1, sl = 15, ws = {}, mate = mate.id, built = 1, off = 0,
             snap = '', rec = 1, mn = mate.name, lk = mate.race * 256 + mate.face }
end

state[BODY], state[BODY2] = entry(rows[1]), entry(rows[2])

-- ---------------------------------------------------------------- squad.lua: the call timer's own lines, and the two ways to call
local f = assert(io.open(string.format('%s/modules/custom/lua/squad.lua', SERVER), 'rb'))
local squad = f:read('*a'):gsub('\r\n', '\n')
f:close()
local function cut(from)
    local at = assert(squad:find(from, 1, true), from)
    return squad:sub(at, select(2, squad:find('\nend\n', at, true)))
end

local code = string.format([[
local function say(player, text) player:printToPlayer(text) end
%s
%s
%s
return callWithCooldown, callMate]], cut('xi.squad.convertSupplyCounters = function('), cut('local function callMate('), cut('local function callWithCooldown('))
local call, bringBack = assert(loadstring(code))()

local function lastSaid(text)
    return tostring(said[#said] or ''):find(text, 1, true) ~= nil
end

-- seconds before its body arrives (0: no trip)
local function trip(id)
    local at = GetCharVar(id, '[Bot]BackAt')
    return at > 0 and at - clock or 0
end

local function home(id)
    state[id].out = 0
    online[id] = nil
end

local function saidAny(text)
    for _, line in ipairs(said) do
        if tostring(line):find(text, 1, true) ~= nil then
            return true
        end
    end

    return false
end

-- ---------------------------------------------------------------- the squad's Call: accepted, and it travels
check(trip(BODY) == 0, 'never called: no trip')
call(you, rows[1])
check(state[BODY].out == 1 and trip(BODY) == 300 and lastSaid('Zelda is on the way: about 5 min.'), 'called: it comes, on its way for 5 minutes')
check(trip(BODY2) == 0, 'each squadmate travels on its own')
clock = clock + 100
call(you, rows[1])
check(state[BODY].out == 1 and trip(BODY) == 200, 'called again on its way: its trip is not restarted')
R.dismiss(you, tostring(BODY), nil, 'player')
check(state[BODY].out == 0 and trip(BODY) == 0, 'dismissed: at once, its trip ends')
call(you, rows[1])
check(state[BODY].out == 1 and trip(BODY) == 300, 'dismissed and called again: accepted at once, a full trip')

-- ---------------------------------------------------------------- the game brings it back (a town's edge, off a mount)
home(BODY)
clock = clock + 100
bringBack(you, rows[1])
check(state[BODY].out == 1 and trip(BODY) == 200, 'the game brings it back: no new trip, the running one goes on')
R.dismiss(you, tostring(BODY), nil, 'player')
bringBack(you, rows[1])
check(state[BODY].out == 1 and trip(BODY) == 0, '... and with no trip running it comes as before')

-- ---------------------------------------------------------------- !recruit call and the alliance form
R.dismiss(you, tostring(BODY), nil, 'player')
R.command(you, 'call', 'Zelda')
check(state[BODY].out == 1 and trip(BODY) == 300, '!recruit call: accepted, the same trip')
R.command(you, 'call', 'Ayame')
check(state[BODY2].out == 1 and trip(BODY2) == 300, '... for each squadmate')
R.dismiss(you, tostring(BODY), nil, 'player')
local ok, why = R.call(you, tostring(BODY), true)
check(ok == true and why == nil, 'the plan\'s row: it comes, no reason to show')
check(not saidAny('not ready'), 'never "not ready to come out yet"')

-- ---------------------------------------------------------------- (2026-12-19) the call/death timer: none in a town
R.dismiss(you, tostring(BODY), nil, 'player')
you.getZone = function() return { getTypeMask = function() return 1 end } end
call(you, rows[1])
check(state[BODY].out == 1 and trip(BODY) == 0, 'in a town: it comes at once (test_call_death_timer.lua has the rest)')
you.getZone = nil

-- Level 3. The server moves older medicine and juice counters into the squad bag before
-- filling the V2 character's inventory. Refused counters remain available on a later call.
xi.squad.bags = require('modules/custom/lua/squad_bags')
xi.squad.meds = require('modules/custom/lua/squad_meds')
xi.squad.juice = require('modules/custom/lua/squad_juice')
xi.settings.main.XITROVE_ENABLED = true
R.kit = { levelThree = xi.squad.bags.worldOn }
local medicine, juice = xi.squad.meds.varName(MATE, 4151), xi.squad.juice.varName(MATE, 4422)
local other = xi.squad.meds.varName(MATE2, 4151)
vars[medicine], vars[juice], vars[other] = 3, 2, 7
local bag, carried = {}, {}
local available, full = false, true
function XiTroveBagsAvailable()
    return available
end

function XiTroveBagAdd(owner, id, item, qty, why, key)
    check(owner == you and id == MATE and why == 'migrate' and qty == vars[key], 'use this card and the existing counter transaction')
    if full and key == medicine then
        return { ok = false, code = 'full' }
    end

    bag[item] = (bag[item] or 0) + qty
    vars[key] = 0
    return { ok = true }
end

function XiTroveRecruitFill(owner, id, card)
    check(owner == you and id == BODY and card == MATE, 'fill the intended V2 character')
    for item, qty in pairs(bag) do
        carried[item] = (carried[item] or 0) + qty
    end

    bag = {}
    return { ok = true, moved = 0 }
end

R.fillBag(you, BODY, state[BODY])
check(vars[medicine] == 3 and vars[juice] == 2, 'below level 3 the counters stay in place')
xi.settings.main.XITROVE_SQUAD_BAGS = true
R.fillBag(you, BODY, state[BODY])
check(vars[medicine] == 3 and vars[juice] == 2, 'unavailable bags leave counters intact')
available = true
R.fillBag(you, BODY, state[BODY])
check(vars[medicine] == 3 and vars[juice] == 0 and carried[4422] == 2, 'a full stack stays in the counter while the other arrives immediately')
full = false
R.fillBag(you, BODY, state[BODY])
check(vars[medicine] == 0 and carried[4151] == 3, 'next call retries the previously refused counter')
R.fillBag(you, BODY, state[BODY])
check(vars[other] == 7 and carried[4151] == 3 and carried[4422] == 2, 'no duplicate or cross-card transfer')

clean()
realPrint(string.format('squad_call_timer_new: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
