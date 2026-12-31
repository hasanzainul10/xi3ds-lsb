-- squad_gearsets.lua (gear swaps stage 3, 2026-12-14): a player's named gear sets per job, over a stand-in for the map
-- server's three database functions.
--   luajit modules/custom/tests/test_squad_gearsets.lua   (from the server root)
local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then passed = passed + 1 else failed = failed + 1; print('FAIL  ' .. name .. (detail ~= nil and ('  -- ' .. tostring(detail)) or '')) end
end

local G = dofile('modules/custom/lua/squad_gearsets.lua')
local me = { getID = function() return 7 end }
local WHM, RDM = 3, 5

check('without the map server\'s functions: no engine, nothing to list, nothing saved', G.engine() == false and G.list(me, WHM) == nil
    and G.save(me, WHM, 'Cure', { [0] = 17000 }) == nil and G.delete(me, WHM, 'Cure') == false)

-- the stand-in database
local DB, READS, WRITES, broken = {}, 0, 0, false
local function rows(charId, job) DB[charId] = DB[charId] or {}; DB[charId][job] = DB[charId][job] or {}; return DB[charId][job] end
function GetSquadGearSets(charId, job)
    READS = READS + 1
    if broken then return nil end
    local out = {}
    for no, set in pairs(rows(charId, job)) do
        local items = {}
        for s, id in pairs(set.items) do items[s] = id end
        out[no] = { name = set.name, items = items }
    end
    return out
end
function SaveSquadGearSet(charId, job, no, name, items)
    WRITES = WRITES + 1
    if broken then return false end
    local copy = {}
    for s, id in pairs(items) do copy[s] = id end
    rows(charId, job)[no] = { name = name, items = copy }
    return true
end
function DeleteSquadGearSet(charId, job, no) WRITES = WRITES + 1; rows(charId, job)[no] = nil; return true end
G.forget()

check('the engine is found when it is asked, not when the file loaded', G.engine() == true)
check('no sets yet: an empty list', #G.list(me, WHM) == 0)

-- names
check('a name is tidied: "_" is a space, one space between words', G.cleanName('  MP__recovery ') == 'MP recovery')
check('no name, too long, odd letters, the "No change" choice', G.cleanName('') == nil and G.cleanName(string.rep('x', 17)) == nil
    and G.cleanName('Cure|x') == nil and G.cleanName('no_change') == nil and G.cleanName('Savage Blade +1') == nil and G.cleanName('Savage-Blade v.2') == 'Savage-Blade v.2')

-- save, find, list
local set, why = G.save(me, WHM, 'Cure', { [0] = 17000, [4] = 12500, [3] = 18100, [16] = 5, [5] = 0, x = 1 })
check('a new set gets the first number', set and set.no == 1 and set.name == 'Cure', why)
check('only what a set may hold is kept: no ammunition, no empty piece', set.items[0] == 17000 and set.items[4] == 12500 and set.items[3] == nil
    and set.items[16] == nil and set.items[5] == nil)
check('found by its name, whatever the capitals', G.find(me, WHM, 'cURE') ~= nil and G.find(me, WHM, 'cure').items[4] == 12500 and G.find(me, WHM, 'Cur') == nil)
check('a set is its job\'s and its player\'s', G.find(me, RDM, 'Cure') == nil and G.find(8, WHM, 'Cure') == nil)
G.save(me, WHM, 'TP', { [5] = 12600 })
G.save(me, WHM, 'idle', {})
local list = G.list(me, WHM)
check('the list is in number order', #list == 3 and list[1].name == 'Cure' and list[2].name == 'TP' and list[3].name == 'idle')
check('an empty set is a set', next(list[3].items) == nil)
local reads = READS
G.list(me, WHM); G.find(me, WHM, 'TP'); G.find(me, WHM, 'Cure')
check('read once, then kept until something is written', READS == reads)
set = G.save(me, WHM, 'CURE', { [4] = 12501 })
check('saving under a name that is there replaces that set and keeps its name and number', set.no == 1 and set.name == 'Cure' and set.items[0] == nil and set.items[4] == 12501
    and #G.list(me, WHM) == 3)
check('a weapon in a set is noticed', G.hasWeapon({ items = { [0] = 1 } }) and G.hasWeapon({ items = { [2] = 1 } }) and not G.hasWeapon({ items = { [4] = 1 } }) and not G.hasWeapon(nil))

-- one piece
set = G.setPiece(me, WHM, 'cure', 0, 17000)
check('one slot of a set', set and set.items[0] == 17000 and set.items[4] == 12501 and G.find(me, WHM, 'Cure').items[0] == 17000)
set = G.setPiece(me, WHM, 'Cure', 4, 0)
check('0 = no change there', set and set.items[4] == nil and set.items[0] == 17000)
check('no ammunition slot, no unknown set', G.setPiece(me, WHM, 'Cure', 3, 18100) == nil and G.setPiece(me, WHM, 'Nope', 4, 1) == nil)

-- rename, copy, delete
set, why = G.rename(me, WHM, 'tp', 'Melee TP')
check('rename keeps the number and the pieces', set and set.no == 2 and set.name == 'Melee TP' and set.items[5] == 12600 and G.find(me, WHM, 'TP') == nil, why)
check('rename to a name that is taken is refused', G.rename(me, WHM, 'Melee TP', 'CURE') == nil and G.find(me, WHM, 'Melee TP') ~= nil)
check('only the capitals changed: fine', G.rename(me, WHM, 'Melee TP', 'melee tp') ~= nil and G.find(me, WHM, 'MELEE TP').name == 'melee tp')
set, why = G.copy(me, WHM, 'Cure', 'Cure 2')
check('a copy gets the next free number and the same pieces', set and set.no == 4 and set.items[0] == 17000, why)
check('a copy under a name that is taken is refused', G.copy(me, WHM, 'Cure', 'idle') == nil)
check('delete', G.delete(me, WHM, 'IDLE') == true and G.find(me, WHM, 'idle') == nil and #G.list(me, WHM) == 3)
set = G.save(me, WHM, 'Rest', {})
check('a freed number is used again', set.no == 3)
check('delete what is not there', G.delete(me, WHM, 'Nope') == false)

-- the limit
for n = 1, 20 do G.save(me, RDM, 'Set ' .. n, {}) end
check('sixteen sets a job', #G.list(me, RDM) == 16 and G.find(me, RDM, 'Set 16') ~= nil and G.find(me, RDM, 'Set 17') == nil)
local _, full = G.save(me, RDM, 'One more', {})
check('the seventeenth is refused with the reason', tostring(full):find('at most 16', 1, true) ~= nil, full)
check('but a set that is there can still be saved again', G.save(me, RDM, 'set 3', { [4] = 1 }) ~= nil)

-- a database that cannot be read or written
broken = true
G.forget()
check('unreadable: nil, never an empty list', G.list(me, WHM) == nil and G.find(me, WHM, 'Cure') == nil)
local w = WRITES
local _, whyR = G.save(me, WHM, 'Cure', {})
check('and nothing is written over what could not be read', WRITES == w and tostring(whyR):find('could not be read', 1, true) ~= nil, whyR)
broken = false
G.forget()
check('readable again: the sets are as they were', G.find(me, WHM, 'Cure') ~= nil and G.find(me, WHM, 'Cure').items[0] == 17000)

print(string.format('test_squad_gearsets: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
