-- Gathering points checked for the monsters around them (bots_hunt.lua H.nodeRisk). (2026-12-11)
local root = arg and arg[1] or '.'
local passed, failed = 0, 0
local function check(ok, label)
    if ok then passed = passed + 1 else failed = failed + 1; print('FAIL: ' .. label) end
end

local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua') -- bots_hunt.lua and its parts
local hunt = HT.text(root)
local a = hunt:find('H.NODE_ROAM = 15', 1, true)
local b = hunt:find('\n-- (2026-12-11) from SOLO_STOP', a, true)
assert(a and b, 'nodeRisk not found')
local H = {}
local senses = {
    aggroesOn = function(m, lvl) return m.aggro and m.lv > lvl - 4 end,
    noticeRange = function(i) return i.r end,
    info = function(m) return { r = m.aggro and (m.magicOnly and 0 or 15) or 0, aggressive = m.aggro, detects = m.magic and 0x20 or 0x02, magic = 20 } end,
}
local mobs = {}
local function mobsOf() return mobs end
local function isEnemy() return true end
local function d2(p, q) return (p.x - q.x) ^ 2 + (p.z - q.z) ^ 2 end
assert((loadstring or load)('local H, senses, mobsOf, isEnemy, d2 = ...\n' .. hunt:sub(a, b), '=node'))(H, senses, mobsOf, isEnemy, d2)

local function mob(name, lv, x, alive, aggro)
    return { lv = lv, aggro = aggro ~= false, getName = function() return name end, getMainLvl = function() return lv end,
             isAlive = function() return alive ~= false end, getPos = function() return { x = x, y = 0, z = 0 } end,
             getSpawnPos = function() return { x = x, y = 0, z = 0 } end }
end
local zone, node = {}, { x = 0, y = 0, z = 0 }

mobs = { mob('Seeker_Bats', 25, 20) }
check(H.nodeRisk(zone, node, 16) ~= nil, 'a Lv16 miner, a Lv25 bat 20 yalms off: unsafe')
check(H.nodeRisk(zone, node, 30) == nil, '... a Lv30 one: the bat checks too weak, safe')
mobs = { mob('Seeker_Bats', 25, 80) }
check(H.nodeRisk(zone, node, 16) == nil, 'the bat 80 yalms off (beyond notice + roaming): safe')
mobs = { mob('Seeker_Bats', 25, 25, false) }
check(H.nodeRisk(zone, node, 16) ~= nil, 'a dead bat whose spawn is 25 yalms off: unsafe (it comes back)')
mobs = { mob('Mandragora', 25, 10, true, false) }
check(H.nodeRisk(zone, node, 16) == nil, 'not aggressive: safe')
mobs = { mob('Veteran_Quadav', 14, 10), mob('Veteran_Quadav', 14, 20), mob('Veteran_Quadav', 15, 25) }
check(H.nodeRisk(zone, node, 17) ~= nil, 'three Lv14-15 Quadav for a Lv17: a gang, unsafe')
mobs = { mob('Veteran_Quadav', 14, 10), mob('Veteran_Quadav', 15, 25) }
check(H.nodeRisk(zone, node, 17) == nil, 'two of them: safe (it fights back)')
mobs = { mob('Goblin_Thug', 17, 10) }
check(H.nodeRisk(zone, node, 17) ~= nil, 'one at its own level (even match): unsafe')

-- (evening fix) spells and roamers: the Poltergeist that came to a Black Mage casting Fire
local polter = mob('Poltergeist', 19, 30)
polter.magic, polter.magicOnly = true, true
mobs = { polter }
check(H.nodeRisk(zone, node, 13) == nil, 'a monster that notices only spells, 30 yalms off: a Warrior is safe')
check(H.nodeRisk(zone, node, 13, { caster = true }) ~= nil, '... a Black Mage (it fights back with spells): unsafe')
mobs = { mob('Poltergeist', 19, 45) }
check(H.nodeRisk(zone, node, 13) == nil, 'a roamer up and about 45 yalms off: fine when choosing')
check(H.nodeRisk(zone, node, 13, { watch = true }) ~= nil, '... the watch at its point: it leaves before it comes')

-- (2026-12-12, the 17:32 session: Poltergeists Lv18-19 killed White Mages Lv20-21 at their points) a weak job alone
-- (opts.cap, its /check rule alone): anything over easy prey near is unsafe
local function checking(c) return { checkDifficulty = function() return c end } end
mobs = { mob('Poltergeist', 18, 20) }
check(H.nodeRisk(zone, node, 21) == nil, 'a Lv18 one near a Lv21: safe by the level rule')
check(H.nodeRisk(zone, node, 21, { cap = 2, bot = checking(3) }) ~= nil, '... a White Mage alone (decent challenge for it): unsafe')
check(H.nodeRisk(zone, node, 21, { cap = 2, bot = checking(2) }) == nil, '... easy prey for it: safe')
check(H.nodeRisk(zone, node, 21, { cap = 2, bot = { checkDifficulty = function() error('x') end } }) ~= nil, '... no /check: 3 levels under counts')

-- a gatherer killed at its work closes that zone's points for an hour (bots_craft.lua C.noteDeath / C.deathRisk)
local f = assert(io.open(root .. '/modules/custom/lua/bots_craft.lua', 'r'))
local craft = f:read('*a')
f:close()
a = craft:find('C.DEATH_BLOCK = 60 * 60', 1, true)
b = craft:find('local function safePoints', a, true)
assert(a and b, 'deathRisk not found')
local C, clock = {}, 1000
assert((loadstring or load)('local C, now = ...\n' .. craft:sub(a, b - 1), '=death'))(C, function() return clock end)
C.noteDeath(126, 21, 'Poltergeist', 18)
check(C.deathRisk(126, 21) ~= nil, 'a Lv21 died in the zone: closed to a Lv21')
check(C.deathRisk(126, 14) ~= nil, '... and to a Lv14')
check(C.deathRisk(126, 22) == nil, '... open to a Lv22')
check(C.deathRisk(115, 14) == nil, '... another zone stays open')
C.noteDeath(116, 14, 'Poltergeist', 19)
check(C.deathRisk(116, 19) ~= nil, 'killed by a Lv19: closed up to Lv19')
clock = clock + 3601
check(C.deathRisk(126, 14) == nil and C.deathRisk(116, 14) == nil, 'an hour later: open again')

print(string.format('%d passed, %d failed', passed, failed))
if failed > 0 then
    os.exit(1)
end
