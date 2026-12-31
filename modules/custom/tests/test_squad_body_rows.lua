-- (Squadmates V2 piece 2, 2026-12-11) a squad row for every recruited bot player. The real squad_recruits.lua and
-- squad_recruit_kit.lua are loaded with stand-ins for the map server: the squad tables in memory (GetSquad,
-- SaveSquadMate, SetSquadJob, DeleteSquadMate), a character read (SquadBodyCharacter) and an owner with char vars.
--   luajit test_squad_body_rows.lua <server root>
local SERVER = assert(arg[1], 'usage: test_squad_body_rows.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local logs = {}
print = function(s) logs[#logs + 1] = tostring(s) end

local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'
local STATE = tmp .. '/test_squad_body_rows_state.lua'
for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(p) end

-- the squad tables
local mates, jobs, nextId, squadFails = {}, {}, 100, false -- mates[id] = { charid, slot, name, race, face, nation, mjob, sjob }
function GetSquad(charid)
    if squadFails then return nil end
    local out = {}
    for id, m in pairs(mates) do
        if m.charid == charid then
            local j = {}
            for job, info in pairs(jobs[id] or {}) do j[job] = { level = info.level, exp = info.exp } end
            out[#out + 1] = { id = id, slot = m.slot, name = m.name, race = m.race, face = m.face, mjob = m.mjob, sjob = m.sjob, jobs = j }
        end
    end
    table.sort(out, function(a, b) return a.slot < b.slot end)
    return out
end
function SaveSquadMate(charid, slot, r)
    for id, m in pairs(mates) do
        if m.charid == charid and m.slot == slot then error('slot taken') end
    end
    nextId = nextId + 1
    mates[nextId] = { charid = charid, slot = slot, name = r.name, race = r.race, face = r.face, nation = r.nation, mjob = r.mjob, sjob = r.sjob }
    return nextId
end
function SetSquadJob(id, job, level, exp) jobs[id] = jobs[id] or {}; jobs[id][job] = { level = level, exp = exp } end
function DeleteSquadMate(charid, slot)
    for id, m in pairs(mates) do
        if m.charid == charid and m.slot == slot then mates[id], jobs[id] = nil, nil end
    end
end
function GetSquadExpNeeded() return 1000 end

-- a bot player's character in the database
local characters = {
    [16000009] = { race = 6, face = 3, nation = 1, mjob = 5, sjob = 3, jobs = { [5] = { level = 30, exp = 250 }, [3] = { level = 15, exp = 0 } } },
}
function SquadBodyCharacter(id)
    local c = characters[id]
    if not c then return nil end
    local j = {}
    for job, info in pairs(c.jobs) do j[job] = { level = info.level, exp = info.exp } end
    return { race = c.race, face = c.face, nation = c.nation, mjob = c.mjob, sjob = c.sjob, jobs = j }
end

-- the owner
local function newOwner(id, name)
    local vars = {}
    return {
        vars = vars,
        getID = function() return id end,
        getName = function() return name end,
        getCharVar = function(_, k) return vars[k] or 0 end,
        setCharVar = function(_, k, v) vars[k] = (v ~= 0) and v or nil end,
        getCharVarsWithPrefix = function(_, prefix)
            local out = {}
            for k, v in pairs(vars) do
                if k:sub(1, #prefix) == prefix then out[k] = v end
            end
            return out
        end,
    }
end

package.preload['modules/module_utils'] = function()
    Module = { new = function(_, name) return setmetatable({ name = name }, { __index = function() return function() end end }) end }
    return true
end

xi = { recruits = { STATE_PATH = STATE }, squad = { MAX_SLOTS = 18 } }
dofile(SERVER .. '/modules/custom/lua/squad_recruits.lua')
dofile(SERVER .. '/modules/custom/lua/squad_recruit_kit.lua')
local R = xi.recruits
check(type(R.giveRow) == 'function' and type(R.freeSlot) == 'function' and type(R.dropRow) == 'function', 'the row functions are there')

-- 1. a free slot: the first one not taken
local owner = newOwner(21, 'Wildthing')
mates[1] = { charid = 21, slot = 1, name = 'Ayame', race = 2, face = 1, mjob = 3, sjob = 0 }
mates[2] = { charid = 21, slot = 3, name = 'Kupipi', race = 7, face = 0, mjob = 3, sjob = 0 }
check(R.freeSlot(21) == 2, 'the first free slot is 2')
squadFails = true
local s, read = R.freeSlot(21)
check(s == nil and read == false, 'a squad that cannot be read: no slot, not "full"')
squadFails = false

-- 2. the row: made from the character, settings moved, entry marked
owner.vars['SQUAD_RANGE_16000009'] = 2
owner.vars['SQUAD_RS_16000009_5'] = 7
owner.vars['SQUAD_FOODU_4512'] = 1 -- (not a mate's)
local e = { owner = 21, at = 1, out = 1, name = 'Zelda', mj = 5, ml = 30, sj = 3, sl = 15, ws = {}, mate = 0, built = 0, off = 0, snap = '', rec = 0 }
local st = R.loadState()
st[16000009] = e
local mateId, slot = R.giveRow(owner, 16000009, e, nil, nil)
check(mateId ~= nil and slot == 2, 'a row in slot 2: ' .. tostring(mateId) .. ' ' .. tostring(slot))
local m = mates[mateId or 0] or {}
check(m.name == 'Zelda' and m.race == 6 and m.face == 3 and m.nation == 1 and m.mjob == 5 and m.sjob == 3, 'the row is the character: name, race, face, nation, jobs')
check(jobs[mateId] and jobs[mateId][5].level == 30 and jobs[mateId][5].exp == 250 and jobs[mateId][3].level == 15, 'its job levels and exp')
check(e.mate == mateId and e.rec == 1 and e.built == 1 and e.off == 0, 'the entry: mate, rec, built')
check(e.mn == 'Zelda' and e.lk == 6 * 256 + 3 and e.snap == '3:15:0;5:30:250', 'the entry: name, look and snapshot of the row: ' .. tostring(e.snap))
check(owner.vars['SQUAD_RANGE_' .. mateId] == 2 and owner.vars['SQUAD_RS_' .. mateId .. '_5'] == 7, 'its settings are the row\'s too')
check(owner.vars['SQUAD_RANGE_16000009'] == 2, 'the character\'s copy stays (the kit keeps them the same)')

-- 3. the rec field is saved and read back (file: an older map server)
check(R.saveState() == true, 'saved')
R.forgetState()
st = R.loadState()
check(st[16000009] and st[16000009].rec == 1 and st[16000009].mate == mateId, 'rec and mate read back from the file')

-- 4. a full squad: no row
for sl = 1, 18 do
    local taken = false
    for _, mm in pairs(mates) do if mm.charid == 21 and mm.slot == sl then taken = true end end
    if not taken then mates[500 + sl] = { charid = 21, slot = sl, name = 'Filler', race = 1, face = 0, mjob = 1, sjob = 0 } end
end
characters[16000011] = characters[16000009]
local e2 = { owner = 21, at = 2, out = 0, name = 'Nobody', ws = {}, mate = 0, built = 0, off = 0, snap = '', rec = 0 }
local id2, why = R.giveRow(owner, 16000011, e2, nil, nil)
check(id2 == nil and why == 'full' and e2.mate == 0, 'a full squad (18): no row, "full"')
for sl = 1, 18 do mates[500 + sl] = nil end

-- 5. a character that cannot be read: no row
local e3 = { owner = 21, at = 3, name = 'Ghost', ws = {}, mate = 0, built = 0, off = 0, snap = '', rec = 0 }
local id3, why3 = R.giveRow(owner, 16000099, e3, nil, nil)
check(id3 == nil and why3 == 'its character could not be read' and e3.mate == 0, 'no character: no row')

-- 6. release: the settings go back to the character, the row and its variables go
owner.vars['SQUAD_POS_' .. mateId] = 3 -- (set on the card after the move)
local ok = R.dropRow(owner, 16000009, st[16000009])
check(ok == true and mates[mateId] == nil and jobs[mateId] == nil, 'the row is removed')
check(owner.vars['SQUAD_POS_16000009'] == 3 and owner.vars['SQUAD_RANGE_16000009'] == 2, 'the settings are the character\'s again')
check(owner.vars['SQUAD_POS_' .. mateId] == nil and owner.vars['SQUAD_RANGE_' .. mateId] == nil and owner.vars['SQUAD_RS_' .. mateId .. '_5'] == nil,
    'nothing stays under the row\'s id')
check(owner.vars['SQUAD_FOODU_4512'] == 1, 'other squad variables are left alone')

-- 7. release refused while its squad bag holds something
local e4 = { owner = 21, at = 4, name = 'Bagger', ws = {}, mate = 0, built = 0, off = 0, snap = '', rec = 0 }
characters[16000012] = characters[16000009]
local id4 = R.giveRow(owner, 16000012, e4, nil, nil)
xi.squad.bags = { deleteBlock = function() return 'Empty its bag first.' end }
local ok4, why4 = R.dropRow(owner, 16000012, e4)
check(ok4 == nil and why4 == 'Empty its bag first.' and mates[id4] ~= nil, 'a row with a full bag is kept, and the reason is told')
xi.squad.bags = nil

-- 8. Existing rows always use V2, even before a per-character or world setting was saved.
BotIsBot = function() return true end
BotList = function() return {} end
BotJoinParty = function() return true end
BotLogin = function() return true end
BotLogout = function() return true end
local serverVars = {}
GetServerVariable = function(k) return serverVars[k] or 0 end
SetServerVariable = function(k, v) serverVars[k] = v end
local made = {}
BotCreateSquad = function(name)
    if not name:match('^%u%a%a+$') or #name > 15 then return 0, 'name must be 3-15 letters, starting with a capital' end
    made[#made + 1] = name
    return 16000100 + #made, ''
end
dofile(SERVER .. '/modules/custom/tests/squad_body_fixture.lua')
xi.objType = { TRUST = 4 }
local partyTrusts = {}
owner.getPartyWithTrusts = function() return partyTrusts end
local called, dismissed, enlisted = {}, {}, {}
R.call = function(_, word) called[#called + 1] = word; return true end
R.dismiss = function(_, word) dismissed[#dismissed + 1] = word; return true end
local realEnlist = R.enlist
R.enlist = function(_, word) enlisted[#enlisted + 1] = word; return false end

-- (one recruit with a row: e4, id4 slot; a squad mate with no recruit: slot 1, id 1)
st = R.loadState()
st[16000009] = nil -- (released in 6)
st[16000012] = e4
local mate4 = { id = id4, slot = mates[id4].slot, name = 'Zelda', race = 6, face = 3, mjob = 5, sjob = 3 }
local plain = { id = 1, slot = 1, name = 'Ayame', race = 2, face = 1, mjob = 3, sjob = 0 }
local mode, chosen = R.bodyMode(owner)
check(mode == 'new' and chosen, 'no previous choice: V2')
check(R.callMate(owner, mate4) == true and called[1] == tostring(16000012), 'an existing recruit comes as its character')
check(R.callMate(owner, plain) == true and enlisted[1] == '1', 'a refused enlistment never returns control to Trusts')
enlisted = {}

-- Old menu requests cannot change the mode, whether home or out.
partyTrusts = { { getObjType = function() return 4 end, getLocalVar = function(_, k) return k == 'SQUAD_ID' and 1 or 0 end, getName = function() return 'Ayame' end } }
check(R.setBodyMode(owner, 'classic') == false and owner.vars[R.BODY_VAR] == nil, 'a legacy Trust is out: no switch')
partyTrusts = {}
e4.out = 1
check(R.setBodyMode(owner, 'classic') == false, 'a recruit out as its character: no switch')
check(R.dismissMate(owner, mate4) == true and dismissed[1] == tostring(16000012), 'dismiss sends the character home')
e4.out = 0
check(R.setBodyMode(owner, 'classic') == false and owner.vars[R.BODY_VAR] == nil, 'everyone home: still V2')
owner.vars[R.BODY_VAR] = 1
mode, chosen = R.bodyMode(owner)
check(mode == 'new' and chosen == true, 'old Classic save uses V2')
called = {}
check(R.callMate(owner, mate4) == true and called[1] == tostring(16000012), 'old Classic choice uses the existing character')
check(R.callMate(owner, plain) == true and enlisted[1] == '1', 'old Classic choice tries enlistment, no Trust')
check(R.setBodyMode(owner, 'new') == false and owner.vars[R.BODY_VAR] == 1, 'no need to change a stored choice')
check(R.setBodyMode(owner, 'sideways') == false and owner.vars[R.BODY_VAR] == 1, 'an unknown word changes nothing')
local login = BotLogin
BotLogin = nil
check(R.callMate(owner, plain) == true and #enlisted == 1, 'no bot bindings: no enlistment and no Trust')
BotLogin = login

-- (2026-12-14, Era mode step P1) an Era character's squad is New only: no Classic, and no Trust when enlisting fails
xi.hardcore = { ERA = 6, ERA_LABEL = 'Era rules', mode = function(p) return p.vars['[HC]Mode'] or 0 end }
owner.vars['[HC]Mode'] = 6
owner.vars[R.BODY_VAR] = 1
mode, chosen = R.bodyMode(owner)
check(mode == 'new' and chosen == true, 'Era: New, whatever the switch says')
check(R.setBodyMode(owner, 'classic') == false and owner.vars[R.BODY_VAR] == 1, 'Era: Classic is refused')
enlisted = {}
check(R.callMate(owner, plain) == true and enlisted[1] == '1', 'Era: a plain squad mate is enlisted at its call; refused here, it does not come as a Trust')
local realReady = BotLogin
BotLogin = nil
check(R.callMate(owner, plain) == true, 'Era: no bot players running, no Trust either')
BotLogin = realReady
owner.vars['[HC]Mode'] = nil
owner.vars[R.BODY_VAR] = 2
xi.hardcore = nil

-- (2026-12-14) enlisted for real, with the map server's name rule (bots.cpp validName: a capital first)
do
    local bots, told = {}, {}
    BotList = function() return bots end
    local keeper = newOwner(23, 'Keeper')
    keeper.vars[R.BODY_VAR] = 2
    keeper.isInMogHouse = function() return false end
    keeper.getPartyWithTrusts = function() return {} end
    keeper.getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end
    keeper.getZoneID = function() return 100 end
    keeper.printToPlayer = function(_, text) told[#told + 1] = text end
    mates[901] = { charid = 23, slot = 1, name = 'test', race = 1, face = 0, mjob = 10, sjob = 13 }
    mates[902] = { charid = 23, slot = 2, name = 'Ayame', race = 2, face = 1, mjob = 3, sjob = 0 }
    mates[903] = { charid = 23, slot = 3, name = 'lina', race = 2, face = 1, mjob = 3, sjob = 0 }
    bots[16000050] = { name = 'Lina' }
    check(realEnlist(keeper, '1') == true and made[1] == 'Test', 'a mate named "test" is enlisted, as Test: ' .. tostring(told[#told]))
    check(not tostring(told[#told]):find('is taken', 1, true), '... and nothing about a taken name')
    local e901 = R.loadState()[16000101]
    check(e901 and e901.mate == 901 and e901.mn == 'test' and e901.name == 'Test', '... linked to its card, which keeps its own name')
    check(realEnlist(keeper, '1') == false and #made == 1, '... once only')
    check(realEnlist(keeper, '2') == true and made[2] == 'Ayame', 'a name with a capital: as before')
    check(realEnlist(keeper, '3') == true and made[3] == 'Linaa' and tostring(told[#told]):find('Lina is taken', 1, true) ~= nil, 'a taken name still gets a letter: ' .. tostring(told[#told]))
    BotList = function() return {} end
end

-- A first-time player has the same rule, regardless of the old conversion flag.
local other = newOwner(22, 'Other')
enlisted = {}
check(R.bodyMode(other) == 'new', 'no recruits or saved choice: V2')
check(R.callMate(other, plain) == true and enlisted[1] == '1', 'first call attempts enlistment, no Trust')
serverVars[R.CONVERT_VAR] = 1
check(R.bodyMode(other) == 'new', 'legacy conversion flag has no effect')

for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(p) end
io.write(string.format('test_squad_body_rows: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
