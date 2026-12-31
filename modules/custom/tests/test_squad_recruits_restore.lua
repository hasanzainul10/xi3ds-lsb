-- (2026-12-24, Discord Hasuko: "Reloading a squadmate from backup creates a duplicate squadmate") A squad put back from a
-- backup (launcher_squad_backup.py restore) numbers every mate anew. The character made for a mate then had no card, and
-- the card got a second character at its next call: the first one gave up its name and stayed for good, one more with
-- every restore, and each kept its lines on the launcher's Merits list.
-- The real squad_recruits.lua with stand-ins for the map server: a card that no character serves finds the character
-- made for its mate (R.enlist, R.servedBefore); a character whose card is gone finds its mate's card (syncRecord, through
-- the pass); who is never taken for that; a card that was really deleted still sets its character aside; and a character
-- that is set aside loses its merit sheet.
--   luajit test_squad_recruits_restore.lua <server root>     (from a copy of the server root, never the real one)
local SERVER = assert(arg[1], 'usage: test_squad_recruits_restore.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local function has(text, needle) return tostring(text):find(needle, 1, true) ~= nil end

local logs = {}
print = function(s) logs[#logs + 1] = tostring(s) end
local function logged(needle)
    for _, line in ipairs(logs) do
        if has(line, needle) then return true end
    end
    return false
end
local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'
local STATE = tmp .. '/test_squad_recruits_restore_state.lua'
local RENAMES = tmp .. '/test_squad_recruits_restore_renames.txt'
for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp', RENAMES }) do os.remove(p) end

-- the map server: bot characters, who is online, the squad tables
local bots, vars, online, players, made, renames, logins, left = {}, {}, {}, {}, {}, {}, {}, {}
BotIsBot = function(id) return id >= 16000000 end
BotList = function()
    local out = {}
    for id, b in pairs(bots) do out[id] = { name = b.name, online = online[id] == true } end
    return out
end
BotRename = function(id, name)
    renames[#renames + 1] = { id, name }
    if online[id] then return false, 'it is online' end
    for other, b in pairs(bots) do
        if other ~= id and string.lower(b.name) == string.lower(name) then return false, 'that name is taken' end
    end
    bots[id].name = name
    return true, 'renamed'
end
BotNameTaken = function(name)
    for _, b in pairs(bots) do if string.lower(b.name) == string.lower(name) then return true end end
    return false
end
BotLogout = function(id) online[id] = nil; return true end
BotLogin = function(id) logins[#logins + 1] = id; return true end -- (stays offline here unless the test puts it online)
BotJoinParty = function() return true end
BotLeaveParty = function(id) left[#left + 1] = id end
BotPlace = function() return true end
BotCreateSquad = function(name)
    for _, b in pairs(bots) do if string.lower(b.name) == string.lower(name) then return 0, 'that name is taken' end end
    local id = 16000900 + #made + 1
    made[#made + 1] = name
    bots[id] = { name = name }
    return id, ''
end
GetCharVar = function(id, k) return (vars[id] or {})[k] or 0 end
SetCharVar = function(id, k, v) vars[id] = vars[id] or {}; vars[id][k] = (v ~= 0) and v or nil end
local serverVars = {}
GetServerVariable = function(k) return serverVars[k] or 0 end
SetServerVariable = function(k, v) serverVars[k] = v end
GetPlayerByID = function(id) return players[id] end
GetPlayerByName = function() return nil end

local mates, squadFails = {}, false
function GetSquad(charid)
    if squadFails then return nil end
    local out = {}
    for id, m in pairs(mates) do
        if m.charid == charid then
            out[#out + 1] = { id = id, slot = m.slot, name = m.name, race = m.race, face = m.face, mjob = m.mjob or 1, sjob = 0, nation = 0, jobs = {} }
        end
    end
    table.sort(out, function(a, b) return a.slot < b.slot end)
    return out
end
function SetSquadJob() end

package.preload['modules/module_utils'] = function()
    Module = { new = function(_, name) return setmetatable({ name = name }, { __index = function() return function() end end }) end }
    return true
end
package.preload['modules/custom/lua/bots_friends'] = function()
    return { isFriendBot = function() return false end, friendsOf = function() return {} end, botsOf = function() return {} end }
end
package.preload['modules/custom/lua/bots_life'] = function()
    return { logOut = function(id) BotLogout(id) end }
end

xi = { recruits = { STATE_PATH = STATE, RENAMES_PATH = RENAMES }, squad = { MAX_SLOTS = 18, alliancesOn = function() return false end },
    settings = { main = { SQUAD_BODIES = 2 } } }
xi.v2 = { pace = { beside = function() return 1, 0, 1 end } }
dofile(SERVER .. '/modules/custom/tests/squad_body_fixture.lua')
dofile(SERVER .. '/modules/custom/lua/squad_recruits.lua')
local R = xi.recruits
-- what the row brings to its character, and the merit sheets: seen here, not done
local kitPasses, forgotten = {}, {}
R.kit = { pass = function(_bot, _owner, _e, mate, why) kitPasses[#kitPasses + 1] = { mate.id, why } end }
R.merits = { forget = function(id) forgotten[#forgotten + 1] = id end, pass = function() end }

local function newPlayer(id, name)
    local pv, told = {}, {}
    local p = {
        vars = pv, told = told,
        getID = function() return id end,
        getName = function() return name end,
        getGMLevel = function() return 0 end,
        getCharVar = function(_, k) return pv[k] or 0 end,
        getCharVarsWithPrefix = function() return {} end,
        setCharVar = function(_, k, v) pv[k] = (v ~= 0) and v or nil end,
        printToPlayer = function(_, text) told[#told + 1] = text end,
        getPartyWithTrusts = function() return {} end,
        getParty = function() return {} end,
        isInMogHouse = function() return false end,
        getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end,
        getZoneID = function() return 100 end,
        getNation = function() return 0 end,
    }
    players[id] = p
    return p
end
local function toldText(p) return table.concat(p.told, '\n') end
local function clear(p) for i = #p.told, 1, -1 do p.told[i] = nil end end

-- a character in the world: answers what the pass asks of it; anything else it is asked is a no
local function body(id, owner)
    local b = setmetatable({
        getID = function() return id end,
        getName = function() return bots[id].name end,
        isEngaged = function() return false end,
        isDead = function() return false end,
        getHP = function() return 100 end,
        getPartyLeader = function() return owner end,
        getZoneID = function() return 100 end,
        getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end,
        getMainJob = function() return 1 end, getSubJob = function() return 0 end,
        getMainLvl = function() return 10 end, getSubLvl = function() return 0 end,
        getJobLevel = function() return 10 end,
        getNation = function() return 0 end,
        getCharVar = function(_, k) return GetCharVar(id, k) end,
        setCharVar = function(_, k, v) SetCharVar(id, k, v) end,
        getLocalVar = function() return 0 end,
        hasStatusEffect = function() return false end,
    }, { __index = function() return function() return nil end end })
    online[id], players[id] = true, b
    return b
end
local function offline(id) online[id], players[id] = nil, nil end

-- (on a server from before this, the checks below fail one by one instead of stopping at the first)
local function servedBefore(...)
    if type(R.servedBefore) ~= 'function' then return nil end
    return R.servedBefore(...)
end

local st = R.loadState()
local T = os.time()
local function pass(n)
    for _ = 1, n or 1 do
        T = T + 100 -- (past every wait)
        R.tick(T)
    end
end
local function restore(charid, numbers)
    -- what launcher_squad_backup.restore does to the rows: the same mates in the same slots, every one a new number
    local old = {}
    for id, m in pairs(mates) do
        if m.charid == charid then old[#old + 1] = { id, m } end
    end
    table.sort(old, function(a, b) return a[2].slot < b[2].slot end)
    for i, pair in ipairs(old) do
        mates[pair[1]] = nil
        mates[numbers[i]] = pair[2]
    end
end
local function countNamed(name)
    local n = 0
    for _, b in pairs(bots) do if b.name == name then n = n + 1 end end
    return n
end

-----------------------------------
-- 1. Called after a restore: the same characters serve, nobody new is made, no name changes
-----------------------------------
local p = newPlayer(22, 'Hasuko')
mates[1] = { charid = 22, slot = 1, name = 'Rodion', race = 2, face = 1 }
mates[2] = { charid = 22, slot = 2, name = 'Ryoshu', race = 4, face = 3 }
check(R.enlist(p, '1', true, 1) == true and R.enlist(p, '2', true, 2) == true and #made == 2, 'two squadmates get their characters')
local rodion, ryoshu = 16000901, 16000902
check(st[rodion].mate == 1 and st[ryoshu].mate == 2 and st[rodion].mn == 'Rodion' and st[rodion].lk == 2 * 256 + 1, 'each is linked to its card, with its mate\'s name and look')
st[rodion].out, st[ryoshu].out, st[rodion].built, st[ryoshu].built = 0, 0, 1, 1 -- (built, dismissed, logged out)
st[rodion].at, st[ryoshu].at = T - 500, T - 500
R.saveState()

restore(22, { 11, 12 })
check(servedBefore(22, GetSquad(22)[1], st, BotList()) == rodion, 'the card Rodion (now number 11) finds the character made for it')
check(servedBefore(22, GetSquad(22)[2], st, BotList()) == ryoshu, 'the card Ryoshu (now number 12) finds its own, not Rodion\'s')
logs = {}
check(R.enlist(p, '1', true, 11) == true, 'the card is called')
check(#made == 2 and countNamed('Rodion') == 1, 'no second character is made: ' .. #made)
check(#renames == 0 and bots[rodion].name == 'Rodion', 'nobody is renamed')
check(st[rodion].mate == 11 and st[rodion].off == 0 and st[rodion].out == 1 and st[rodion].owner == 22, 'its character serves the new number')
check(st[rodion].built == 0, 'and is built again from the row as it is now (the backup\'s jobs, levels and gear)')
check(logged('Rodion is enlisted again and on the way.') and #p.told == 0, 'said in the log only, as any call: ' .. toldText(p))
local saved = GetSquadBodies()[rodion]
check(saved and saved.mate == 11 and saved.owner == 22, 'the saved ownership row follows')
check(R.enlist(p, '2', true, 12) == true and #made == 2 and st[ryoshu].mate == 12, 'the second squadmate the same')
check(R.enlist(p, '1', true, 11) == false and has(p.told[#p.told], 'Rodion is enlisted already.'), 'a second call of the same card: it is enlisted already')

-- a second restore, with a character left behind by a restore before this fix in the way
clear(p)
st[rodion].out, st[rodion].built, st[rodion].at = 0, 1, T - 300
bots[16000801] = { name = 'Rodiona' } -- (the character an older restore left behind: set aside, its card long gone)
st[16000801] = { owner = 22, at = T - 900, out = 0, name = 'Rodiona', mj = 1, ml = 10, sj = 0, sl = 0, ws = {}, mate = 1, built = 1,
    off = 1, snap = '', g = 0, seen = T, on = 'Hasuko', mn = 'Rodion', lk = 2 * 256 + 1 }
restore(22, { 21, 22 })
check(servedBefore(22, GetSquad(22)[1], st, BotList()) == rodion, 'two were made for Rodion: the newest serves')
check(R.enlist(p, '1', true, 21) == true and st[rodion].mate == 21 and st[16000801].mate == 1 and st[16000801].off == 1 and #made == 2,
    'restored again: the same character again, the one left behind stays set aside')

-----------------------------------
-- 2. Who is never taken for the card's character
-----------------------------------
local card = { id = 31, slot = 3, name = 'Meursault', race = 1, face = 2, mjob = 1, sjob = 0, jobs = {} }
local function entry(id, name, fields)
    bots[id] = { name = name }
    local e = { owner = 22, at = T - 100, out = 0, name = name, mj = 1, ml = 10, sj = 0, sl = 0, ws = {}, mate = 5, built = 1, off = 0,
        snap = '', g = 0, seen = T, on = 'Hasuko', mn = 'Meursault', lk = 1 * 256 + 2 }
    for k, v in pairs(fields or {}) do e[k] = v end
    st[id] = e
    return e
end
local function served() return servedBefore(22, card, st, BotList()) end
entry(16000701, 'Meursault')
check(served() == 16000701, 'the plain case: its own card (5) is gone, the name and the look are the card\'s')
st[16000701].rec = 1
check(served() == nil, 'never a recruited bot player (its card was made from it; a deleted card frees it)')
st[16000701].rec, st[16000701].g = 0, 1
check(served() == nil, 'never a visitor\'s character (found by the two names, as before)')
st[16000701].g, st[16000701].owner = 0, 23
check(served() == nil, 'never another character\'s squadmate')
st[16000701].owner, st[16000701].mn = 22, 'Ricardo'
check(served() == nil, 'never one made for a mate of another name')
st[16000701].mn, st[16000701].lk = 'Meursault', 7 * 256 + 2
check(served() == nil, 'never one made for a mate of another look (another race: it is another mate)')
st[16000701].lk = 0
check(served() == 16000701, 'a character from before looks were kept: the name decides')
st[16000701].lk, st[16000701].mate = 1 * 256 + 2, 0
check(served() == nil, 'never one that was set aside as another mate\'s (no card number)')
st[16000701].mate = 5
mates[5] = { charid = 22, slot = 9, name = 'Meursault', race = 1, face = 2 }
check(served() == nil, 'never one whose own card is still there')
mates[5] = nil
squadFails = true
check(served() == nil, 'the squad cannot be read: nothing is concluded')
squadFails = false
st[16000701].mn = ''
check(served() == nil, 'no mate name on record: nothing to go by')
st[16000701].mn = 'Meursault'
bots[16000701] = nil
check(served() == nil, 'its character is not in this world')
bots[16000701] = { name = 'Meursault' }
entry(16000703, 'Nameless', { mn = '' }) -- (a character from before mate names were kept)
check(servedBefore(22, { id = 31, slot = 3, name = '', race = 1, face = 2 }, st, BotList()) == nil and
    servedBefore(0, card, st, BotList()) == nil, 'a card without a name, nobody\'s card: nothing')
st[16000703], bots[16000703] = nil, nil
st[16000701].off = 1
check(served() == 16000701, 'one that was already set aside when its card went missing serves again too')
st[16000701].off = 0
-- two equally new: the same one every time
entry(16000702, 'Meursaulta')
local first = served()
check(first == 16000702 and served() == first, 'two of the same age: always the same one (the later made)')
st[16000702], bots[16000702] = nil, nil

-- another look in the backup: a new character, as for any new mate (the old one is a deleted mate's and gives way)
mates[31] = { charid = 22, slot = 3, name = 'Meursault', race = 7, face = 2 }
local before = #made
check(R.enlist(p, '3', true, 31) == true and #made == before + 1 and st[16000701].mate == 5, 'another race under that name: a new character is made, the old one keeps its link')
mates[31], st[16000701], bots[16000701] = nil, nil, nil
for id, e in pairs(st) do if e.mate == 31 then st[id], bots[id] = nil, nil end end

-----------------------------------
-- 3. The limit of squadmates never stands in the way of a character that serves again
-----------------------------------
local q = newPlayer(24, 'Full')
for i = 1, R.MAX_OWNED do
    local id = 16001000 + i
    bots[id] = { name = 'Mate' .. string.char(96 + i) }
    mates[100 + i] = { charid = 24, slot = i, name = bots[id].name, race = 1, face = 1 }
    st[id] = { owner = 24, at = T - 100, out = 0, name = bots[id].name, mj = 1, ml = 10, sj = 0, sl = 0, ws = {}, mate = 100 + i, built = 1,
        off = 0, snap = '', g = 0, seen = T, on = 'Full', mn = bots[id].name, lk = 257 }
end
restore(24, { 201, 202, 203, 204, 205, 206, 207, 208, 209, 210, 211, 212, 213, 214, 215, 216, 217, 218 })
before = #made
do
    clear(q)
    local total, clashes, checked = R.conversionCheck(q)
    local text = toldText(q)
    check(checked and total == 18 and #clashes == 0 and not has(text, 'more than 18'),
        'conversion check counts a restored body once, even at the limit')
    check(has(text, 'Matea: keeps its previous character') and has(text, 'Mater: keeps its previous character'),
        'both ends of the restored roster show the existing character')
    check(#made == before and st[16001001].mate == 101 and st[16001018].mate == 118,
        'checking the roster neither enlists nor changes links')
    clear(q)
end
check(R.enlist(q, '1', true, 201) == true and st[16001001].mate == 201 and #made == before, 'a full squad of ' .. R.MAX_OWNED .. ', restored: its squadmates serve again: ' .. toldText(q))
check(R.enlist(q, '18', true, 218) == true and st[16001018].mate == 218 and #made == before, 'the last one too')
-- ... but one more than that is still refused
st[16001002].off = 1 -- (the second was set aside by an older server: bringing it back makes nineteen)
bots[16001900] = { name = 'Extra' }
st[16001900] = { owner = 24, at = T, out = 0, name = 'Extra', mj = 1, ml = 1, sj = 0, sl = 0, ws = {}, mate = 0, built = 1, off = 0, snap = '', rec = 1 }
clear(q)
R.conversionCheck(q)
check(has(toldText(q), 'Mateb: would stay as it is') and has(toldText(q), 'Matec: keeps its previous character'),
    'a released body still needs a free place, a counted one does not')
clear(q)
check(R.enlist(q, '2', true, 202) == false and has(toldText(q), 'which is the most one adventurer may have'), 'one that was set aside counts as one more: the limit holds: ' .. toldText(q))
st[16001900], bots[16001900] = nil, nil
check(R.enlist(q, '2', true, 202) == true and st[16001002].mate == 202 and st[16001002].off == 0 and #made == before, 'with room for it, it serves again')
-- A launcher deletion can leave the offline character registered. A restored card with
-- another ID is different, and must still count even before its first call.
do
    local a, b = st[16001001], st[16001002]
    a.out, b.out = 0, 0
    local first, second = 301, 302
    mates[201], mates[202] = nil, nil
    mates[first] = { charid = 24, slot = 1, name = a.name, race = 1, face = 2 }
    mates[second] = { charid = 24, slot = 2, name = 'Newtwo', race = 7, face = 2 }
    local oldQuery = BotLeftBehind
    BotLeftBehind = function()
        return 0
    end

    check(not R.enlist(q, '1', true, first), 'the cap holds without positive evidence of deletion')
    check(not R.call(q, '16001001') and a.out == 0, 'uncertain entries count but cannot be called even below overflow')
    BotLeftBehind = function(owner, mate)
        return owner == 24 and not mates[mate] and 2 or 0
    end

    check(#R.currentRoster(24) == 16, 'a changed face does not reuse the original, other restored profiles still count')
    local duplicate = {}
    for k, v in pairs(st[16001003]) do duplicate[k] = v end
    duplicate.at, duplicate.mate = duplicate.at - 10, 501
    st[16001500], bots[16001500] = duplicate, { name = 'Former' }
    local counted, allowed = R.currentRoster(24)
    check(#counted == 16 and #allowed == 16 and not R.call(q, '16001500'),
        'one restored card counts once and only its selected character may be called')
    check(R.call(q, '16001003') and duplicate.out == 0, 'the newest matching profile wins as in enlistment')
    st[16001003].out = 0
    st[16001500], bots[16001500] = nil, nil
    clear(q)
    R.list(q)
    check(has(toldText(q), '16 of 18.') and not has(toldText(q), a.name .. ' '), 'the text roster leaves out deleted entries')
    clear(q)
    R.panel(q)
    check(has(toldText(q), 'squadpanel:recend|16|18') and not has(toldText(q), 'squadpanel:rec|16001001|'),
        'the panel agrees with the list')
    check(not R.call(q, '16001001') and a.out == 0, 'a direct call cannot bring back the hidden character')
    check(R.call(q, 'all') and a.out == 0 and b.out == 0, 'call all skips both deleted entries')
    for i = 3, R.MAX_OWNED do st[16001000 + i].out = 0 end
    before = #made
    check(R.enlist(q, '1', true, first), 'the first replacement fits at the old 18-body limit')
    check(R.enlist(q, '2', true, second), 'the second replacement fits as well')
    check(#made == before + 2 and a.owner == 24 and b.owner == 24 and a.mate == 201 and b.mate == 202,
        'the two old bodies, owner and original references survive')
    local oldList = BotList
    BotList = function() error('unavailable') end
    check(#R.currentRoster(24) == 20, 'an unreadable bot list cannot open a place')
    check(not R.call(q, 'all') and a.out == 0 and b.out == 0, 'an unreadable bot list cancels calls')
    BotList = oldList
    a.out = 1
    check(#R.currentRoster(24) == 19, 'one still called counts even when offline')
    a.out = 0
    local ids = R.currentRoster(24)
    check(#ids == 18, 'the sixteen restored mates plus two new ones fill all eighteen places')
    online[16001001] = true
    check(#R.currentRoster(24) == 19, 'a body still online is counted conservatively')
    online[16001001] = nil
    a.g, b.rec = 1, 1
    check(#R.currentRoster(24) == 20, 'visitors and recruited bot players stay counted')
    a.g, b.rec = 0, 0
    squadFails = true
    check(#R.currentRoster(24) == 20, 'a failed roster read cannot open a place')
    check(not R.call(q, 'all') and a.out == 0 and b.out == 0, 'a failed roster read cannot resurrect either entry')
    squadFails = false
    local oldSquad, goodQuery = GetSquad, BotLeftBehind
    GetSquad = function() return {} end
    check(not R.call(q, 'all') and a.out == 0 and b.out == 0, 'an empty return also fails closed')
    GetSquad = oldSquad
    BotLeftBehind = function() return 0 end
    check(not R.call(q, 'all') and a.out == 0 and b.out == 0, 'an inconclusive deletion check blocks overflow')
    check(not R.enlist(q, '3', true, 203) and st[16001003].mate == 103, 'restoring an already counted character cannot bypass overflow')
    BotLeftBehind = function() error('unavailable') end
    check(not R.call(q, '16001001') and a.out == 0, 'a failed deletion query cannot make a hidden character callable')
    BotLeftBehind = goodQuery
    check(R.call(q, 'all') and a.out == 0 and b.out == 0 and #R.currentRoster(24) == 18,
        'once reads recover, only the actual eighteen are called')
    BotLeftBehind = oldQuery
    mates[first], mates[second] = nil, nil
    for id, body in pairs(st) do
        if body.owner == 24 and (body.mate == first or body.mate == second) then
            st[id], bots[id] = nil, nil
        end
    end
end

for i = 1, R.MAX_OWNED do st[16001000 + i], bots[16001000 + i], mates[200 + i] = nil, nil, nil end

-----------------------------------
-- 4. In the world before its card is called (it was out when its player left): it finds its mate's card by itself
-----------------------------------
local r = newPlayer(25, 'Outside')
mates[41] = { charid = 25, slot = 1, name = 'Ricardo', race = 3, face = 4 }
bots[16000501] = { name = 'Ricardo' }
st[16000501] = { owner = 25, at = T - 100, out = 1, name = 'Ricardo', mj = 1, ml = 10, sj = 0, sl = 0, ws = {}, mate = 41, built = 1, off = 0,
    snap = '', g = 0, seen = T, on = 'Outside', mn = 'Ricardo', lk = 3 * 256 + 4 }
R.saveState()
restore(25, { 51 })
local bot = body(16000501, r)
r.getParty = function() return { r, bot } end
logs, kitPasses, forgotten = {}, {}, {}
before = #made
local renamed = #renames
pass(3)
check(st[16000501].mate == 51 and st[16000501].off == 0 and st[16000501].out == 1, 'it serves its mate\'s card under the new number: ' .. tostring(st[16000501].mate))
check(not has(toldText(r), 'card was deleted') and #left == 0, 'it is not sent away: ' .. toldText(r))
check(logged('Ricardo serves squad mate 51 now'), 'the log says what happened')
check(#kitPasses >= 1 and kitPasses[1][1] == 51 and kitPasses[1][2] == 'apply', 'the row goes onto it at once, as at a log in (its outfit too)')
check(#made == before and countNamed('Ricardo') == 1 and #renames == renamed, 'nobody new, nobody renamed')
check(GetSquadBodies()[16000501].mate == 51, 'and it is saved')
check(R.callMate(r, GetSquad(25)[1], false) == true and #made == before, 'calling the card afterwards finds it there')

-- the same while it leaves (its player logs out right after the restore was read): linked, nothing put on it
restore(25, { 61 })
kitPasses = {}
st[16000501].out = 0
pass(2)
check(st[16000501].mate == 61 and st[16000501].off == 0 and not online[16000501], 'dismissed in that moment: linked before it logs out')
offline(16000501)

-----------------------------------
-- 5. A card that was really deleted: set aside for good, as before (2026-12-21), and its merit sheet goes
-----------------------------------
local d = newPlayer(26, 'Deleter')
mates[71] = { charid = 26, slot = 1, name = 'Sinclair', race = 5, face = 1 }
mates[72] = { charid = 26, slot = 2, name = 'Heathcliff', race = 5, face = 1 } -- (the same look as Sinclair, another name)
bots[16000601] = { name = 'Sinclair' }
st[16000601] = { owner = 26, at = T - 100, out = 1, name = 'Sinclair', mj = 1, ml = 10, sj = 0, sl = 0, ws = {}, mate = 71, built = 1, off = 0,
    snap = '', g = 0, seen = T, on = 'Deleter', mn = 'Sinclair', lk = 5 * 256 + 1 }
mates[71] = nil -- (the launcher's Delete; Heathcliff's card is still there and is no reason to keep Sinclair)
local gone = body(16000601, d)
d.getParty = function() return { d, gone } end
forgotten, left = {}, {}
pass(3)
check(st[16000601].off == 1 and st[16000601].out == 0 and st[16000601].mate == 71, 'set aside, its number kept (so its name is free)')
check(has(toldText(d), 'Sinclair\'s card was deleted, so it has left your squad for good.'), 'its player is told: ' .. toldText(d))
pass(2)
local n = 0
for _, id in ipairs(forgotten) do if id == 16000601 then n = n + 1 end end
check(n == 1, 'its lines on the Merits list go, once: ' .. n)
pass(3)
n = 0
for _, id in ipairs(forgotten) do if id == 16000601 then n = n + 1 end end
check(n == 1, 'and it is not asked for again on every pass: ' .. n)
-- a new mate of that name and look afterwards: the character serves again instead of a second Sinclair
offline(16000601)
mates[81] = { charid = 26, slot = 1, name = 'Sinclair', race = 5, face = 1 }
before = #made
check(R.enlist(d, '1', true, 81) == true and #made == before and st[16000601].mate == 81 and st[16000601].off == 0, 'made again under that name and look: its character serves again')

-- a recruited bot player whose card is gone is a free bot player again, as before
bots[16000602] = { name = 'Gregor' }
st[16000602] = { owner = 26, at = T - 100, out = 0, name = 'Gregor', mj = 1, ml = 10, sj = 0, sl = 0, ws = {}, mate = 91, built = 1, off = 0,
    snap = '', g = 0, seen = T, on = 'Deleter', mn = 'Gregor', lk = 257, rec = 1 }
mates[92] = { charid = 26, slot = 5, name = 'Gregor', race = 1, face = 1 } -- (a card of its name that is not its own)
clear(d)
pass(2)
check((st[16000602] == nil or st[16000602].owner == 0) and has(toldText(d), 'Gregor has no card in your squad any more'), 'a recruited bot player is freed, never linked to a card of its name: ' .. toldText(d))

-- ... also while it leaves with its player gone (the one moment the row check sees it before the pass frees it)
local o = newPlayer(27, 'Gone')
bots[16000603] = { name = 'Yisang' }
st[16000603] = { owner = 27, at = T - 100, out = 1, name = 'Yisang', mj = 1, ml = 10, sj = 0, sl = 0, ws = {}, mate = 93, built = 1, off = 0,
    snap = '', g = 0, seen = T, on = 'Gone', mn = 'Yisang', lk = 257, rec = 1 }
mates[94] = { charid = 27, slot = 1, name = 'Yisang', race = 1, face = 1 }
body(16000603, o)
players[27] = nil -- (its player has left the world)
pass(1)
check(st[16000603] ~= nil and st[16000603].mate == 0, 'its player gone, its card gone: it has no card (free at the next pass), not the card of its name: ' .. tostring(st[16000603] and st[16000603].mate))
offline(16000603)

-- A co-op passport takes the owner's medicine/juice counts, never the host bot's bag.
do
    local guest = newPlayer(33, 'Guest')
    mates[105] = { charid = 33, slot = 1, name = 'Buddy', race = 2, face = 1 }
    check(R.enlist(guest, '1', true, 105), 'enlist a disposable guest card')
    local id = 16000900 + #made
    local b = body(id, guest)
    local paid, level3 = 0, false
    R.kit.levelThree = function() return level3 end
    R.kit.supplyMoveBack = function(bot, owner, mateId)
        if bot == b and owner == guest and mateId == 105 then paid = paid + 1 end
    end
    R.dismiss(guest, tostring(id), true, 'player')
    check(paid == 0, 'a resident still keeps stock on its body')
    guest:setCharVar('COOP_GUEST', 1)
    level3, st[id].out = true, 1
    R.dismiss(guest, tostring(id), true, 'player')
    check(paid == 0, 'level 3 uses the actual bag')
    level3, st[id].out = false, 1
    R.dismiss(guest, tostring(id), true, 'player')
    check(paid == 1, 'a visiting owner gets unused marked supplies back on dismissal')
    offline(id)
end

for _, path in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp', RENAMES }) do os.remove(path) end
io.write(string.format('test_squad_recruits_restore: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
