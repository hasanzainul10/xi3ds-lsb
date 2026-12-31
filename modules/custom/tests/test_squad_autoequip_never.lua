-----------------------------------
-- (2026-12-16, Discord blitz: a given Sol Cap kept being put on) the player's own "never auto-equip" list
-- (!squad autoequip never | allow | list), the shipped list (Cassie Earring, the Judge's set) for given gear too, and the
-- lower Regen weight in squad_gear_score.lua. The real functions are cut out of squad.lua and run on stand-ins.
--   luajit test_squad_autoequip_never.lua <server root>
-----------------------------------
local ROOT = assert(arg and arg[1], 'usage: test_squad_autoequip_never.lua <server root>')
local passed, failed = 0, 0
local function check(c, label)
    if c then passed = passed + 1 else failed = failed + 1 print('FAIL: ' .. label) end
end

local function read(rel)
    local f = assert(io.open(ROOT .. '/' .. rel, 'rb'))
    local s = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return s
end

local squad = read('modules/custom/lua/squad.lua')
local function cut(from, to)
    local a = assert(squad:find(from, 1, true), from)
    local b = assert(squad:find(to, a + #from, true), to)
    assert(loadstring(squad:sub(a, b - 1), '=' .. from))()
end

-- ---------------------------------------------------------------- stand-ins
xi = { squad = {}, mod = {} }
local ITEMS, UNLOCKS, SET, LINES = {}, {}, {}, {}
function hasBit(mask, n) return math.floor((mask or 0) / (2 ^ n)) % 2 == 1 end
function levelsFor() return 50 end
function GetSquadUnlocks() return UNLOCKS end
function GetSquadItemInfo(id) return ITEMS[id] or { valid = false } end
ALL_GEAR = false
function squadAllGear() return ALL_GEAR end
function squadGearLocks() return 0 end
function squadWeaponType() return 0, 0 end
function squadSubConflict() return nil end
function squadCanDualWield() return false end
function squadRaceFits() return true end
function squadAutoAnimatorFits() return true end
function squadGearIsRare() return false end
function squadGearEraFits() return true end
SQUAD_TWO_HANDED, SQUAD_SHELVED_GEAR = {}, {}
function SetSquadEquip(_, _, slot, item) SET[slot] = item end
function say(_, msg) LINES[#LINES + 1] = msg end
function prettyItem(name)
    return (string.gsub(string.gsub(name, '_', ' '), '(%a)([%w]*)', function(first, rest) return string.upper(first) .. rest end))
end

cut('SQUAD_AUTO_NEVER = {', '-- (2026-12-11, Jaymz, FalconX51')
cut('function squadAutoPoolFits(info, race, job)', 'function squadGearPool(job)')
cut('function squadAutoEquip(player, mate', "-- (2026-11-19, from Jon Tanta's Squad Update) once a second")
cut('function squadAutoNeverCommand(player, wanted, words)', 'local function save(player, mate)')

local function character()
    local c = { vars = {} }
    function c:getID() return 1 end
    function c:getCharVar(k) return self.vars[k] or 0 end
    function c:setCharVar(k, v) self.vars[k] = (v ~= 0) and v or nil end
    return c
end

local HEAD, EAR = 2 ^ 4, 2 ^ 11
local function item(id, name, level, slot) ITEMS[id] = { valid = true, name = name, level = level, jobs = 0xFFFFFF, slot = slot } end
item(16144, 'sol_cap', 10, HEAD)
item(12440, 'leather_bandana', 7, HEAD)
item(12511, 'judges_hat', 60, HEAD) -- (a higher level than the others: it would win if not skipped)
item(14790, 'cassie_earring', 1, EAR)
item(16000, 'opal_earring', 1, EAR) -- (the same level and a higher id: the Cassie Earring would win a tie)

local function run(player, items)
    UNLOCKS, SET = {}, {}
    SQUAD_ITEM_INFO = {}
    for _, id in ipairs(items) do UNLOCKS[id] = true end
    local mate = { id = 1, mjob = 1, equip = { [1] = {} } }
    squadAutoEquip(player, mate)
    return mate.equip[1]
end

-- ---------------------------------------------------------------- given gear
print('== given gear')
local me = character()
local e = run(me, { 16144, 12440 })
check(e[4] == 16144, 'nothing on the list: the given Sol Cap (the higher level, no ratings here)')
squadAutoNeverSave(me, { 16144 })
check(me.vars.SQUAD_ANEVER_N == 1 and me.vars.SQUAD_ANEVER1 == 16144, 'saved in char vars')
e = run(me, { 16144, 12440 })
check(e[4] == 12440, 'on the list: the given Sol Cap is passed over')
e = run(me, { 16144 })
check(e[4] == nil and SET[4] == nil, 'on the list and nothing else: the head is left as it is')
local other = character()
check(run(other, { 16144, 12440 })[4] == 16144, 'another character\'s list is its own')
e = run(other, { 12511, 12440 })
check(e[4] == 12440, 'a given Judge\'s piece is skipped (shipped list)')
e = run(other, { 14790, 16000 })
check(e[11] == 16000, 'a given Cassie Earring is skipped now (shipped list, intended)')
e = run({ getID = function() return 1 end }, { 16144, 12440 })
check(e[4] == 16144, 'a stand-in player with no char vars: as before, no error')

-- the list is read once per auto-equip run
local reads = 0
local counted = character()
squadAutoNeverSave(counted, { 16144, 12440 })
local get = counted.getCharVar
counted.getCharVar = function(self, k) if k:find('^SQUAD_ANEVER') then reads = reads + 1 end return get(self, k) end
run(counted, { 16144, 12440, 14790, 16000 })
check(reads == 3, 'one read of the list per run (N and two ids): ' .. reads)

-- ---------------------------------------------------------------- "Squad gets all gear"
print('== Squad gets all gear')
ALL_GEAR = true
SQUAD_GEAR_SCORE = { rate = function(info) return (info.level or 0) * 0.1 end, ranks = {} }
local POOL = { [16144] = ITEMS[16144], [12440] = ITEMS[12440], [12511] = ITEMS[12511] }
function squadGearPool() return POOL end
e = run(other, {})
check(e[4] == 16144, 'nothing on the list: the pool\'s best head')
e = run(me, {})
check(e[4] == 12440, 'on the list: the pool\'s Sol Cap is passed over too')
ALL_GEAR, SQUAD_GEAR_SCORE = false, nil

-- ---------------------------------------------------------------- the command
print('== !squad autoequip never | allow | list')
local found = {}
function squadFindItem(_, words)
    local id = found[table.concat(words, ' ')]
    if id then return id, 'name', nil end
    return 0, 'notfound', 'Item not found.'
end
found['sol cap'], found['16144'], found['cassie earring'], found['potion'] = 16144, 16144, 14790, 4112
local p = character()
local function cmd(wanted, ...)
    LINES = {}
    squadAutoNeverCommand(p, wanted, { ... })
    return LINES[#LINES] or ''
end
local function allShort()
    for _, l in ipairs(LINES) do if #l > 150 then return false end end
    return true
end
check(cmd('list'):find('Judge', 1, true) and LINES[1]:find('empty', 1, true), 'list: empty, and the shipped pieces named')
check(cmd('never', 'sol', 'cap'):find('Sol Cap', 1, true) and p.vars.SQUAD_ANEVER1 == 16144 and allShort(), 'never: added')
check(cmd('never', '16144'):find('already', 1, true) and p.vars.SQUAD_ANEVER_N == 1, 'never twice: once')
check(cmd('never', 'potion'):find('Only equipment', 1, true) and p.vars.SQUAD_ANEVER_N == 1, 'not equipment: refused')
check(cmd('never', 'nothing'):find('not found', 1, true), 'unknown name: the finder\'s answer')
cmd('list')
check(LINES[1]:find('Sol Cap (16144)', 1, true) ~= nil and allShort(), 'list names it')
check(cmd('allow', 'cassie', 'earring'):find('always left off', 1, true), 'allow a shipped piece: says it is always left off')
check(cmd('allow', 'sol', 'cap'):find('again', 1, true) and p:getCharVar('SQUAD_ANEVER_N') == 0 and p.vars.SQUAD_ANEVER1 == nil,
    'allow: removed, its var cleared')
check(cmd('allow', 'sol', 'cap'):find('not on your', 1, true), 'allow twice: not on the list')
check(cmd('never'):find('never <item>', 1, true), 'no item: the usage line')

-- a long list: every line within 150 bytes, and the cap
for i = 1, SQUAD_ANEVER_MAX do
    local id = 20000 + i
    item(id, 'very_long_named_piece_of_gear_' .. i, 1, HEAD)
    found['piece ' .. i] = id
    cmd('never', 'piece', tostring(i))
end
check(p.vars.SQUAD_ANEVER_N == SQUAD_ANEVER_MAX, 'the list holds ' .. SQUAD_ANEVER_MAX)
check(cmd('never', 'sol', 'cap'):find('full', 1, true) and p.vars.SQUAD_ANEVER_N == SQUAD_ANEVER_MAX, 'full: refused')
cmd('list')
check(#LINES > 2 and allShort(), 'a long list: several lines, each within 150 bytes')
cmd('allow', 'piece', '1')
check(p.vars.SQUAD_ANEVER1 == 20002 and p.vars.SQUAD_ANEVER_N == SQUAD_ANEVER_MAX - 1 and p.vars['SQUAD_ANEVER' .. SQUAD_ANEVER_MAX] == nil,
    'allow the first: the rest move up, the last var is cleared')
local longest = 'Auto-equip will no longer put ' .. string.rep('W', 30) .. ' on your mates (by hand still works). Undo: !squad autoequip allow 65535'
check(#longest <= 150, 'the "never" line with a 30-letter name fits in 150 bytes')

-- the help lines
for line in squad:gmatch("say%(player, '(!squad autoequip never[^']*)'%)") do
    check(#line <= 150, 'help line within 150 bytes: ' .. line)
end
check(squad:find("elseif wanted == 'never' or wanted == 'allow' or wanted == 'list' then", 1, true) ~= nil, 'the command reaches it')

-- ---------------------------------------------------------------- the Regen weight
print('== squad_gear_score.lua: Regen')
package.preload['modules/module_utils'] = function() return true end
local names = { 'DEF', 'HP', 'MP', 'STR', 'DEX', 'VIT', 'AGI', 'INT', 'MND', 'CHR', 'EVA', 'REGEN', 'HPHEAL', 'MPHEAL', 'ENMITY',
    'CONVMPTOHP', 'CONVHPTOMP', 'HPP', 'MPP' }
for i, n in ipairs(names) do xi.mod[n] = i end
SQUAD_GEAR_SCORE = nil
assert(loadfile(ROOT .. '/modules/custom/late/squad_gear_score.lua'))()
local G = SQUAD_GEAR_SCORE
local function piece(level, mods)
    local m = {}
    for k, v in pairs(mods) do m[xi.mod[k]] = v end
    return { level = level, mods = m, slot = HEAD }
end
local sol = piece(10, { DEF = 3, REGEN = 1, HPHEAL = 1, MPHEAL = 1 })
local bascinet = piece(59, { DEF = 23 })
local hairpin = piece(24, { HP = -15, DEX = 3, AGI = 3, EVA = 10 })
local visor = piece(30, { DEF = 12, DEX = 1 })
local bandana = piece(7, { DEF = 3 })
local ironMask = piece(24, { DEF = 11 })
local healers = piece(54, { DEF = 21, MP = 13, MND = 4, ENMITY = -1 })
for _, lvl in ipairs({ 30, 60 }) do
    local s = G.rate(sol, 1, lvl)
    check(G.rate(bascinet, 1, lvl) > s, 'WAR ' .. lvl .. ': Bascinet beats Sol Cap')
    check(G.rate(hairpin, 1, lvl) > s, 'WAR ' .. lvl .. ': Emperor Hairpin beats Sol Cap')
    check(G.rate(visor, 1, lvl) > s, 'WAR ' .. lvl .. ': Centurion\'s Visor beats Sol Cap')
end
check(G.rate(sol, 1, 10) > G.rate(bandana, 1, 10) and G.rate(sol, 1, 24) > G.rate(ironMask, 1, 24),
    'Regen still counts: Sol Cap beats a Leather Bandana and an Iron Mask')
check(G.rate(healers, 3, 60) > G.rate(sol, 3, 60), 'WHM 60: Healer\'s Cap beats Sol Cap')
check(G.kinds.all.REGEN > 0, 'Regen still has a weight')

print(string.format('test_squad_autoequip_never: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
