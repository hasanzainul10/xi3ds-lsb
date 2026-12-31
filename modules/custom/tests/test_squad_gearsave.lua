-- squad_gearsave.lua (2026-12-14): the Gear view's Save, a whole outfit or look in one "!squad gearsave" line. The real
-- file runs on stand-ins; squadSubConflict and the race rule are cut out of squad.lua, so the rules are the game's own.
--   luajit test_squad_gearsave.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_gearsave.lua <server folder>')
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', tostring(label), '\n') end end
local function section(n) io.write('== ', n, '\n') end
local f = assert(io.open(SERVER .. '/modules/custom/lua/squad.lua', 'rb')); local source = f:read('*a'); f:close()
local function cut(from, to)
    local a = assert(source:find(from, 1, true), from)
    local b = assert(source:find(to, a + 1, true), to)
    assert(loadstring(source:sub(a, b - 1), from))()
end

local function hasBit(mask, n) return math.floor((mask or 0) / (2 ^ n)) % 2 == 1 end
_G.hasBit = hasBit
xi = { mod = { EQUIPMENT_ONLY_RACE = 276 }, squad = { bagGear = false } }
SQUAD_TWO_HANDED = { [4] = true, [6] = true, [7] = true, [8] = true, [10] = true, [12] = true }
SQUAD_LS_SLOTS = { [0] = true, [1] = true, [2] = true, [4] = true, [5] = true, [6] = true, [7] = true, [8] = true }
cut('function squadSubConflict(', '-- (2026-11-30, Jaymz: a Tarutaru squad mate')
cut('SQUAD_RACE_NAMES = {', '-- !squad equip check: worn = ')

-- the world
local ITEMS, RARE, UNLOCKS, ALL_GEAR = {}, {}, {}, false
local SAVED, LOCKS, LOOKS, LINES, AUTO = {}, {}, {}, {}, 0
local WAR, MAIN, SUB, HEAD, BODY, RING1, RING2 = 1, 0, 1, 4, 5, 13, 14
local function item(id, name, slots, o)
    o = o or {}
    local mask = 0
    for _, s in ipairs(slots) do mask = mask + 2 ^ s end
    ITEMS[id] = { valid = true, name = name, level = o.level or 1, jobs = o.jobs or 0xFFFFFF, slot = mask, skill = o.skill or 0,
        shield = o.shield or 0, rslot = o.rslot or 0, mods = o.only and { [276] = o.only } or {} }
    UNLOCKS[id] = not o.notGiven or nil
    RARE[id] = o.rare or nil
end
item(100, 'bronze_sword', { MAIN, SUB }, { skill = 3 })
item(101, 'great_axe', { MAIN }, { skill = 6 })
item(102, 'buckler', { SUB }, { shield = 1 })
item(103, 'pole_grip', { SUB })
item(104, 'excalibur', { MAIN, SUB }, { skill = 3, rare = true })
item(200, 'bronze_cap', { HEAD })
item(201, 'vermillion_cloak', { BODY }, { rslot = 2 ^ HEAD })
item(202, 'leather_vest', { BODY })
item(203, 'haubergeon', { BODY }, { level = 59 })
item(204, 'mithran_separates', { BODY }, { only = 64 })
item(205, 'mage_robe', { BODY }, { jobs = 2 ^ 3 }) -- (Black Mage only)
item(300, 'rajas_ring', { RING1, RING2 }, { rare = true })
item(301, 'brass_ring', { RING1, RING2 })
item(302, 'sniper_ring', { RING1, RING2 })
item(303, 'secret_ring', { RING1, RING2 }, { notGiven = true })
for n = 0, 15 do item(1000 + n, 'piece_' .. n, { n }, { shield = n == SUB and 1 or 0 }) end

function GetSquadItemInfo(id) return ITEMS[id] or { valid = false } end
function GetSquadUnlocks() return UNLOCKS end
function squadGearIsRare(id) return RARE[id] == true end
function squadAllGearAllows() return ALL_GEAR end
function squadNotGivenWhy(info) return info.name .. ' has not been given to your squad yet.' end
function squadCanDualWield() return false end
function squadGearLocked(_, _, _, s) return LOCKS[s] == true end
function squadGearLockSet(_, _, _, s, on) LOCKS[s] = on end
function squadLockstyleSet(_, _, s, id) LOOKS[s] = id end
function SetSquadEquip(_, _, s, id) SAVED[#SAVED + 1] = { s, id } end
SQUAD_CAMPX = { lookApply = function() return 'Dismiss and call them again to apply.' end }

local M = dofile(SERVER .. '/modules/custom/lua/squad_gearsave.lua')
local player = { getID = function() return 7 end, getCharVar = function(_, name) return name == 'SQUAD_AUTOEQUIP' and AUTO or 0 end }
local BODY_OUT = nil
local deps = {
    say = function(_, line) LINES[#LINES + 1] = line end,
    levelsFor = function() return 50, 0, 0 end, hasBit = hasBit, jobNames = { [1] = 'WAR' },
    slotNames = { [0] = 'main', 'sub', 'range', 'ammo', 'head', 'body', 'hands', 'legs', 'feet', 'neck', 'waist', 'ear1', 'ear2', 'ring1', 'ring2', 'back' },
    requireUnlock = true, mateBody = function() return BODY_OUT end,
}
local mate
local function fresh(worn)
    mate = { id = 5, slot = 3, name = 'Alla', mjob = WAR, race = 1, equip = { [WAR] = worn or {} } }
    SAVED, LOCKS, LOOKS, LINES = {}, {}, {}, {}
end
local function send(kind, last, pieces)
    local list = {}
    for _, p in ipairs(pieces) do list[#list + 1] = { slot = p[1], id = p[2] } end
    M.command(player, mate, M.encode(kind, last, list), deps)
end
local function savedAt(s) local v; for _, p in ipairs(SAVED) do if p[1] == s then v = p[2] end end return v end
local function line(prefix) for _, l in ipairs(LINES) do if l:find(prefix, 1, true) == 1 then return l end end end
local function verdict() local l = line('squadpanel:gsv|') or ''; local a, b, c, d = l:match('|(%d+)|(%d+)|(%d+)|(%d+)$'); return tonumber(a), tonumber(b), tonumber(c), tonumber(d) end

section('the line')
local kind, last, pieces = M.parse('e1' .. 'd008c' .. 'e0000')
check(kind == 'e' and last == true and #pieces == 2 and pieces[1].slot == 13 and pieces[1].id == 300 and pieces[2].slot == 14 and pieces[2].id == 0,
    'e1 + ring1 = 300, ring2 = off')
check(M.encode('e', true, { { slot = 13, id = 300 }, { slot = 14, id = 0 } }) == 'e1d008ce0000', 'the menu\'s line: ' .. M.encode('e', true, { { slot = 13, id = 300 }, { slot = 14, id = 0 } }))
check(M.parse('E0F00RS') == 'e', 'capital letters are read too')
check(M.parse('x1d008c') == nil and M.parse('e1d008') == nil and M.parse('e2') == nil and M.parse('') == nil and M.parse(nil) == nil, 'a line that is not one, or cut off')
check(M.parse('e1d008cd008c') == nil, 'a slot named twice')
local sixteen = {}
for n = 0, 15 do sixteen[#sixteen + 1] = { slot = n, id = 65535 } end
check(#('!squad gearsave 12 ' .. M.encode('e', true, sixteen)) <= 120, 'sixteen pieces fit the addon channel\'s 120 characters: '
    .. #('!squad gearsave 12 ' .. M.encode('e', true, sixteen)))

section('sixteen slots, one command')
fresh()
local all = {}
for n = 0, 15 do all[#all + 1] = { n, 1000 + n } end
send('e', true, all)
local ok16 = #SAVED == 16
for n = 0, 15 do ok16 = ok16 and savedAt(n) == 1000 + n end
local sv, rf, off, shown = verdict()
check(ok16 and sv == 65535 and rf == 0 and off == 0 and shown == 0 and #LINES == 1, 'all sixteen saved, one answer line')

section('two lines (a typed chat line is kept short)')
fresh()
send('e', false, { { 0, 1000 }, { 4, 1004 } })
check(#SAVED == 0 and #LINES == 0, 'the first line waits')
send('e', true, { { 5, 1005 } })
sv = verdict()
check(#SAVED == 3 and sv == 2 ^ 0 + 2 ^ 4 + 2 ^ 5, 'the second line saves both')
fresh()
local realTime = os.time
send('e', false, { { 0, 1000 } })
os.time = function() return realTime() + M.PART_WAIT + 5 end
send('e', true, { { 5, 1005 } })
os.time = realTime
check(#SAVED == 1 and savedAt(5) == 1005, 'a first line that is too old is forgotten')

section('a refused piece does not stop the rest')
fresh({ [BODY] = 202 })
send('e', true, { { HEAD, 200 }, { BODY, 203 }, { RING1, 301 } })
sv, rf = verdict()
check(savedAt(HEAD) == 200 and savedAt(RING1) == 301 and savedAt(BODY) == nil, 'the cap and the ring are saved, the body stays')
check(sv == 2 ^ HEAD + 2 ^ RING1 and rf == 2 ^ BODY, 'masks: saved, refused')
check(line('squadpanel:gsr|3|e|5|203|haubergeon needs level 59, but Alla is level 50 as WAR') ~= nil, 'the reason: ' .. tostring(line('squadpanel:gsr|')))
fresh()
send('e', true, { { BODY, 204 }, { HEAD, 200 } })
check(savedAt(HEAD) == 200 and line('squadpanel:gsr|3|e|5|204|mithran_separates is made for Mithra only') ~= nil, 'another race\'s piece')
fresh()
send('e', true, { { BODY, 205 }, { RING1, 303 }, { HEAD, 202 }, { RING2, 9999 } })
sv, rf = verdict()
check(sv == 0 and rf == 2 ^ BODY + 2 ^ RING1 + 2 ^ HEAD + 2 ^ RING2 and #SAVED == 0, 'job, not given, wrong slot, no such item: all four refused')
check(line('squadpanel:gsr|3|e|5|205|mage_robe cannot be worn by WAR') and line('squadpanel:gsr|3|e|13|303|secret_ring has not been given to your squad yet')
    and line('squadpanel:gsr|3|e|4|202|leather_vest does not fit that slot') and line('squadpanel:gsr|3|e|14|9999|that is not an equippable item'), 'each with its reason')
ALL_GEAR = true
fresh()
send('e', true, { { RING1, 303 } })
check(savedAt(RING1) == 303, '"Squad gets all gear": a piece that was not given is fine')
ALL_GEAR = false

section('a Rare ring moves from one finger to the other in one Save')
fresh({ [RING1] = 300, [RING2] = 301 })
send('e', true, { { RING1, 0 }, { RING2, 300 } })
sv, rf = verdict()
check(savedAt(RING1) == 0 and savedAt(RING2) == 300 and rf == 0, 'off ring1, on ring2')
fresh({ [RING1] = 300, [RING2] = 301 })
send('e', true, { { RING2, 300 }, { RING1, 301 } })
sv, rf = verdict()
check(savedAt(RING1) == 301 and savedAt(RING2) == 300 and rf == 0, 'the two rings change places, whatever the order sent')
fresh({ [RING1] = 300 })
send('e', true, { { RING2, 300 } })
sv, rf = verdict()
check(#SAVED == 0 and rf == 2 ^ RING2 and line('squadpanel:gsr|3|e|14|300|rajas_ring is Rare: it is already worn in another slot'), 'worn twice: the new one is refused')
fresh()
send('e', true, { { RING1, 300 }, { RING2, 300 } })
sv, rf = verdict()
check(savedAt(RING1) == 300 and savedAt(RING2) == nil and rf == 2 ^ RING2, 'two new ones: the first slot keeps it')
fresh({ [RING1] = 301 })
send('e', true, { { RING2, 301 } })
check(savedAt(RING2) == 301, 'a ring that is not Rare may be worn twice')
fresh({ [RING1] = 300 })
send('e', true, { { RING1, 203 }, { RING2, 300 } })
sv, rf = verdict()
check(#SAVED == 0 and rf == 2 ^ RING1 + 2 ^ RING2, 'the piece for ring1 is refused, so the Rare ring stays there and ring2 is refused too')

section('Main and Sub')
fresh({ [MAIN] = 100, [SUB] = 102 })
send('e', true, { { MAIN, 101 } })
sv, rf, off = verdict()
check(savedAt(MAIN) == 101 and savedAt(SUB) == 0 and off == 2 ^ SUB and sv == 2 ^ MAIN, 'a two-handed Main takes the shield off')
check(line('squadpanel:gso|3|e|1|a two-handed weapon takes both hands') ~= nil, 'and says why: ' .. tostring(line('squadpanel:gso|')))
fresh({ [MAIN] = 100 })
send('e', true, { { SUB, 103 } })
sv, rf = verdict()
check(#SAVED == 0 and rf == 2 ^ SUB and line('squadpanel:gsr|3|e|1|103|a grip needs a two-handed weapon in Main'), 'a grip beside a sword is refused')
fresh({ [MAIN] = 100, [SUB] = 102 })
send('e', true, { { SUB, 103 }, { MAIN, 101 } })
sv, rf, off = verdict()
check(savedAt(MAIN) == 101 and savedAt(SUB) == 103 and rf == 0 and off == 0, 'great axe and grip together, Sub sent first')
fresh({ [MAIN] = 100, [SUB] = 102 })
send('e', true, { { MAIN, 101 }, { SUB, 100 } })
sv, rf, off = verdict()
check(savedAt(MAIN) == 101 and savedAt(SUB) == 0 and rf == 2 ^ SUB and off == 2 ^ SUB, 'great axe and a sword in Sub: the sword is refused, the old shield comes off')
fresh({ [MAIN] = 100, [SUB] = 104 })
send('e', true, { { MAIN, 104 }, { SUB, 103 } })
sv, rf = verdict()
check(#SAVED == 0 and rf == 2 ^ MAIN + 2 ^ SUB, 'the grip is refused, so the Rare sword stays in Sub and is not worn twice')
fresh({ [MAIN] = 101, [SUB] = 103 })
send('e', true, { { HEAD, 200 } })
check(#SAVED == 1 and savedAt(HEAD) == 200, 'weapons that were not touched are left alone')

section('a cloak and a hat')
fresh({ [HEAD] = 200, [BODY] = 202 })
send('e', true, { { BODY, 201 } })
sv, rf, off = verdict()
check(savedAt(BODY) == 201 and savedAt(HEAD) == 0 and off == 2 ^ HEAD and line('squadpanel:gso|3|e|4|vermillion_cloak covers that slot'), 'a new cloak takes the hat off')
fresh({ [BODY] = 201 })
send('e', true, { { HEAD, 200 } })
sv, rf, off = verdict()
check(savedAt(HEAD) == 200 and savedAt(BODY) == 0 and off == 2 ^ BODY and line('squadpanel:gso|3|e|5|it covers head'), 'a new hat takes the cloak off')
fresh({ [HEAD] = 1004 })
send('e', true, { { BODY, 201 }, { HEAD, 200 } })
sv, rf, off = verdict()
check(savedAt(BODY) == 201 and savedAt(HEAD) == 0 and rf == 2 ^ HEAD and off == 2 ^ HEAD, 'both new: the cloak stays, the hat is refused, the old hat comes off')
fresh({ [HEAD] = 200, [BODY] = 201 })
send('e', true, { { RING1, 301 } })
check(#SAVED == 1, 'an old outfit with both is not touched by another slot\'s change')

section('Auto-equip: a slot chosen by hand is locked')
AUTO = 1
fresh({ [HEAD] = 200 })
send('e', true, { { HEAD, 0 }, { RING1, 301 }, { BODY, 203 } })
check(LOCKS[HEAD] == true and LOCKS[RING1] == true and LOCKS[BODY] == nil, 'the emptied slot and the new ring are locked, the refused body is not')
AUTO = 0
fresh()
send('e', true, { { RING1, 301 } })
check(next(LOCKS) == nil, 'Auto-equip off: nothing is locked')

section('level 3: only what lies in its bag, as often as it is worn')
local STOCK = { [301] = 1, [302] = 2, [200] = 1 }
-- the real squad_bag_gear.lua (its own G.on / G.canWear / G.canShow), over a stand-in for the bags themselves
package.loaded['modules/custom/lua/squad_bags'] = { mode = function() return true end, stock = function() return STOCK, {} end }
xi.squad.bagGear = dofile(SERVER .. '/modules/custom/lua/squad_bag_gear.lua')
check(type(xi.squad.bagGear.canWear) == 'function' and xi.squad.bagGear.on(player) == true, 'squad_bag_gear.lua itself decides')
fresh({ [RING1] = 301 })
send('e', true, { { RING1, 0 }, { RING2, 301 } })
sv, rf = verdict()
check(savedAt(RING2) == 301 and rf == 0, 'its one brass ring moves to the other finger')
fresh({ [RING1] = 301 })
send('e', true, { { RING2, 301 } })
sv, rf = verdict()
check(#SAVED == 0 and rf == 2 ^ RING2 and line('squadpanel:gsr|3|e|14|301|Alla has only 1 brass_ring in its bag, and wears it already'), 'one ring is not worn twice')
fresh()
send('e', true, { { RING1, 302 }, { RING2, 302 }, { BODY, 202 } })
sv, rf = verdict()
check(savedAt(RING1) == 302 and savedAt(RING2) == 302 and rf == 2 ^ BODY and line('squadpanel:gsr|3|e|5|202|leather_vest is not in Alla\'s bag'), 'two of two; a piece that is not in the bag')
fresh({ [RING2] = 301 })
send('e', true, { { RING1, 301 }, { RING2, 203 } })
sv, rf = verdict()
check(#SAVED == 0 and rf == 2 ^ RING1 + 2 ^ RING2, 'ring2\'s piece is refused, so its ring stays and ring1 has none left')
fresh()
send('l', true, { { HEAD, 200 }, { BODY, 202 } })
sv, rf = verdict()
check(LOOKS[HEAD] == 200 and LOOKS[BODY] == nil and rf == 2 ^ BODY, 'a look must lie in the bag too')
xi.squad.bagGear = false

section('a mate out as a character puts it on now')
local nowCalls, nowAnswer = 0, true
xi.recruits = { kit = { now = function(body) nowCalls = nowCalls + 1; check(body == BODY_OUT, 'K.now gets its body'); return nowAnswer end } }
BODY_OUT = { name = 'body' }
fresh()
send('e', true, { { HEAD, 200 } })
sv, rf, off, shown = verdict()
check(nowCalls == 1 and shown == 1, 'out of a fight: worn now')
nowAnswer = false
fresh()
send('e', true, { { HEAD, 200 } })
sv, rf, off, shown = verdict()
check(shown == 2, 'in a fight: once it is over')
BODY_OUT = nil
fresh()
send('e', true, { { HEAD, 200 } })
sv, rf, off, shown = verdict()
check(nowCalls == 2 and shown == 0, 'a Classic mate, or one that is away: at its next call')
xi.recruits = nil

section('the look')
fresh()
send('l', true, { { HEAD, 200 }, { 3, 1003 }, { BODY, 204 }, { MAIN, 0 }, { 6, 200 } })
sv, rf = verdict()
check(LOOKS[HEAD] == 200 and LOOKS[MAIN] == 0 and LOOKS[3] == nil and LOOKS[BODY] == nil and LOOKS[6] == nil, 'the cap is shown, Main shows its own again')
check(sv == 2 ^ HEAD + 2 ^ MAIN and rf == 2 ^ 3 + 2 ^ BODY + 2 ^ 6, 'ammo does not show, another race\'s body, a cap on the hands')
check(line('squadpanel:gsv|3|l|') ~= nil and line('squadpanel:gsr|3|l|3|1003|that slot does not show on a character') ~= nil, 'answered as a look')
fresh()
send('l', true, { { BODY, 303 } })
check(LOOKS[BODY] == nil and line('squadpanel:gsr|3|l|5|303|'), 'a look that was not given')

section('a line that cannot be read changes nothing')
fresh()
M.command(player, mate, 'e1zz', deps)
check(#SAVED == 0 and line('squadpanel:gsx|3|') ~= nil, 'gsx, nothing saved')
fresh()
send('e', true, {})
check(#SAVED == 0 and line('squadpanel:gsv|3|e|0|0|0|0') ~= nil, 'no piece: an empty answer')

section('no answer line is longer than a chat line')
fresh()
ITEMS[203].name = string.rep('very_long_name_', 12)
send('e', true, { { BODY, 203 } })
local longest = 0
for _, l in ipairs(LINES) do longest = math.max(longest, #l) end
check(longest <= 150, 'longest line: ' .. longest)

section('squad.lua hands it over and offers it')
check(source:find("require('modules/custom/lua/squad_gearsave').command(player, mate, arg2, xi.squad.gearSave)", 1, true) ~= nil, '!squad gearsave')
check(source:find("(xi.squad.gearSave ~= nil and ',gearsave1' or '')", 1, true) ~= nil, 'the capability word')
check(source:find('xi.squad.gearSave = { say = say, levelsFor = levelsFor, hasBit = hasBit, jobNames = jobNames, slotNames = equipSlotNames,', 1, true) ~= nil, 'its helpers')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
