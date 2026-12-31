-- First calls against the actual V2 Lua module with a stand-in for the atomic map binding.
-- No map server, files or real database. Run with LuaJIT and a server root argument.
local server = assert(arg[1])
local checks = 0
local function check(value, why)
    assert(value, why)
    checks = checks + 1
end

package.preload['modules/module_utils'] = function()
    Module = { new = function()
        return { addOverride = function() end }
    end }
    return true
end

local card = { id = 54, name = 'Mate', race = 2, face = 3, slot = 1, mjob = 4, sjob = 2, nation = 1,
    jobs = { [4] = { level = 41, exp = 940 }, [2] = { level = 21, exp = 86 } } }
local vars = { SQUAD_BODYMODE = 1, SQUAD_RANGE_54 = 17, SQUAD_CIPHER_54 = 7 }
local messages, bots, db = {}, {}, {}
local id, calls, writes = 16000200, 0, 0
local imported, fault, guest = 0, nil, false
local player = {
    getID = function() return 41 end,
    getName = function() return 'Owner' end,
    getPartyWithTrusts = function() return {} end,
    getGMLevel = function() return 5 end,
    getZoneID = function() return 100 end,
    getPos = function() return { x = 0, y = 0, z = 0 } end,
    getCharVar = function(_, k) return vars[k] or 0 end,
    setCharVar = function(_, k, value) vars[k] = value end,
    printToPlayer = function(_, text) messages[#messages + 1] = text end,
}
xi = {
    recruits = { STATE_PATH = 'nonexistent-test-path/first_call.lua' },
    squad = { MAX_SLOTS = 18 },
    settings = { main = { SQUAD_BODIES = 1 } },
    coop = { isGuest = function() return guest end },
}

function BotIsBot(n) return n >= 16000000 end
function BotList() return bots end
function BotJoinParty() return true end
function BotLogin() return true end
function BotLogout() return true end
function GetPlayerByID() return nil end
function GetSquad(n) return n == 41 and { card } or {} end
function SetSquadJob() error('first call should never overwrite card progress') end
function SquadBodyEngine() return 1 end
function GetServerVariable() return imported end
function SetServerVariable(_, value) imported = value end
function GetSquadBodies()
    if fault == 'read' then
        return nil
    end

    return db
end

function SaveSquadBodies(rows)
    writes = writes + 1
    if fault == 'write' then
        return false
    end

    db = rows
    return true
end

function BotCreate() error('must never call ordinary bot creation') end
function BotCreateSquad(name, race, face, job, nation, zone, x, y, z, entry)
    calls = calls + 1
    check(name == card.name and entry.name == name and entry.mn == name, 'original names')
    check(entry.owner == 41 and entry.mate == card.id and entry.on == 'Owner', 'real owner and card')
    check(entry.mj == 4 and entry.ml == 41 and entry.built == 0 and entry.out == 1, 'job and build')
    check(race == 2 and face == 3 and job == 4 and nation == 1 and zone == 100, 'appearance and zone')
    if fault == 'create' then
        return 0, 'could not save the character and its ownership', ''
    end

    check(not db[id] and not bots[id], 'no duplicate character')
    db[id], bots[id] = entry, { name = name, online = false }
    if fault == 'unknown' then
        return 0, 'uncertain commit', 'uncertain'
    end

    return id, 'created', ''
end

dofile(server .. '/modules/custom/lua/squad_recruits.lua')
local R = xi.recruits
local T = require('modules/custom/lua/call_timer')
T.baseSeconds = function() return 600 end
local function call()
    messages = {}
    check(R.callMate(player, card, true), 'never fall back to a Trust')
end

local function unchanged()
    check(vars.SQUAD_CALLED_54 == nil and vars.SQUAD_RANGE_54 == 17 and vars.SQUAD_CIPHER_54 == 7, 'no timer or option lost')
    check(card.jobs[4].exp == 940 and card.jobs[2].level == 21, 'no progress lost')
    check(not table.concat(messages):find('on the way', 1, true), 'no false success')
end

check(R.worldBodies() == 'new' and R.newBodies(player), 'both saved Classic settings ignored')
R.conversionCheck(player)
check(calls == 0 and writes == 0 and imported == 0, 'preview cannot trigger an import')
fault = 'read'
call()
unchanged()
check(calls == 0 and writes == 0 and #messages > 0, 'failed read blocks creation')
fault = nil
local atomic = BotCreateSquad
BotCreateSquad = nil
call()
unchanged()
check(calls == 0 and next(db) == nil and #messages > 0, 'old map cannot create an orphan')
BotCreateSquad = atomic
-- The call/death timer is travel time: an older timer on the card refuses no first call (creation fails here on purpose).
fault = 'create'
vars.SQUAD_CALLED_54 = os.time()
call()
R.command(player, 'enlist', '1')
check(calls == 2, 'an existing call timer refuses neither a first call nor the old shortcut')
vars.SQUAD_CALLED_54 = nil
vars.SQUAD_FELL_54 = os.time()
call()
check(calls == 3, 'nor does an existing fall timer')
vars.SQUAD_FELL_54 = nil
fault, calls = nil, 0
xi.squad.ventures = { away = function() return 'away' end }
call()
unchanged()
check(calls == 0, 'no enlistment during a venture')
xi.squad.ventures = nil
fault = 'create'
call()
unchanged()
check(calls == 1 and not next(db) and not next(R.loadState()), 'creation rolled back before publishing')
fault = nil
R.forgetState()
call()
check(calls == 2 and db[id] and db[id].mate == 54 and db[id].owner == 41, 'retry created one durable link')
check((vars.SQUAD_CALLED_54 or 0) > 0, 'successful first call started timer')
R.forgetState()
call()
check(calls == 2 and #R.of(41) == 1, 'repeat after restart reuses original link')
local before = writes
R.command(player, 'conversion', 'undo')
R.command(player, 'body', 'classic')
check(db[id].mate == 54 and db[id].off == 0 and writes == before, 'no destructive bulk undo')
vars.SQUAD_CALLED_54 = nil
bots[id] = nil
call()
unchanged()
check(calls == 2 and db[id].mate == 54, 'missing bot does not erase the link or spawn a replacement')
bots[id] = { name = card.name, online = false }
db[id].off, db[id].out = 1, 0
fault = 'write'
R.forgetState()
call()
unchanged()
check(R.loadState()[id].off == 1 and R.loadState()[id].out == 0, 'failed kept link restored')
db[id].g, db[id].owner, db[id].mate = 1, 611, 700
guest = true
R.forgetState()
call()
unchanged()
check(R.loadState()[id].owner == 611 and R.loadState()[id].mate == 700, 'old visitor IDs restored on failure')
fault = nil
call()
check(db[id].owner == 41 and db[id].mate == 54 and db[id].off == 0 and calls == 2, 'visitor reuses previous character')
guest, db, bots, vars.SQUAD_CALLED_54 = false, {}, {}, nil
R.forgetState()
fault = 'unknown'
call()
unchanged()
fault = nil
call()
check(calls == 3 and #R.of(41) == 1, 'unknown commit reloads link before next attempt')
-- A mixed full roster including one occupied name and a second visit after restart.
local roster, made = {}, 0
db, bots, vars = {}, {}, { SQUAD_BODYMODE = 1 }
R.forgetState()
for i = 1, R.MAX_OWNED do
    local mate = { id = 200 + i, slot = i, name = 'Mira' .. string.char(96 + i), race = 1, face = 1,
        mjob = 1, sjob = 2, nation = 0, jobs = { [1] = { level = i + 1, exp = 20 * i } } }
    roster[i] = mate
    if i % 2 == 0 then
        db[id + i] = { owner = 41, mate = mate.id, name = mate.name, mn = mate.name, lk = 257,
            built = 1, out = 0, off = 0, at = i, rec = i == 2 and 1 or 0, on = 'Owner', ws = '' }
        bots[id + i] = { name = mate.name, online = false }
    end
end

GetSquad = function() return roster end
local occupied = id + 90
db[occupied] = { owner = 33, mate = 998, name = roster[1].name, off = 0, out = 0, ws = '' }
bots[occupied] = { name = roster[1].name, online = false }
BotCreateSquad = function(name, race, face, job, nation, zone, x, y, z, entry)
    local nextId = id + entry.mate - 200
    check(not db[nextId] and name ~= bots[occupied].name, 'must not replace another owner or a previously linked mate')
    db[nextId], bots[nextId] = entry, { name = name, online = false }
    made = made + 1
    return nextId, 'created', ''
end

for pass = 1, 2 do
    R.forgetState()
    for slot, mate in ipairs(roster) do
        check(R.callMate(player, mate, true), 'full roster call accepted')
        local entry = db[id + slot]
        check(entry and entry.owner == 41 and entry.mate == mate.id and entry.mn == mate.name, 'slot and original name retained')
        check(mate.jobs[1].exp == 20 * slot and mate.jobs[1].level == slot + 1, 'roster job unchanged')
    end

    check(#R.of(41) == R.MAX_OWNED and made == 9, 'nine first calls complete all 18 without duplicates')
    check(db[id + 1].name ~= roster[1].name and db[occupied].owner == 33, 'only the new character receives a suffix')
    R.command(player, 'conversion', 'undo')
    check(db[id + 2].rec == 1 and db[id + 2].mate == 202, 'retired undo leaves the recruited bot in the full roster')
end

io.write(string.format('test_squad_first_call: %d passed, 0 failed\n', checks))
