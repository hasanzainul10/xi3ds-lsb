-- squad.lua auto-equip: a piece that takes other slots away (rslot: a robe the head, Track Pants the feet) leaves them
-- empty and is never chosen over a locked piece in them (2026-11-27, R1PFake: a hat on a mate in a robe).
-- The real squadAutoEquip is cut out of squad.lua and run on stand-ins.   luajit test_squad_covered_slots.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_covered_slots.lua <server folder>')
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local f = assert(io.open(SERVER .. '/modules/custom/lua/squad.lua', 'rb')); local source = f:read('*a'); f:close()
local a = assert(source:find('function squadAutoEquip(player, mate', 1, true))
local b = assert(source:find("-- (2026-11-19, from Jon Tanta's Squad Update) once a second", a, true))
local S = 2 ^ 4 -- slot bits: head 4, body 5, hands 6, legs 7, feet 8
local HEAD, BODY, HANDS, LEGS, FEET = 2 ^ 4, 2 ^ 5, 2 ^ 6, 2 ^ 7, 2 ^ 8
ITEMS, UNLOCKS, LOCKS, SET = {}, {}, 0, {}
function hasBit(mask, n) return math.floor((mask or 0) / (2 ^ n)) % 2 == 1 end
function levelsFor() return 50 end
function GetSquadUnlocks() return UNLOCKS end
function GetSquadItemInfo(id) return ITEMS[id] end
function squadAllGear() return false end
function squadGearLocks() return LOCKS end
function squadWeaponType() return 0, 0 end
function squadSubConflict() return nil end
function squadCanDualWield() return false end
function squadRaceFits() return true end -- (2026-11-30: the race check, tested in test_squad_race_gear.lua)
function squadAutoAnimatorFits() return true end
SQUAD_TWO_HANDED = {}
xi = xi or {}; xi.squad = xi.squad or {} -- (2026-12-06: squad bags level 3 is off here)
SQUAD_SHELVED_GEAR = {} -- (gear taken out of the game; none here)
function squadGearIsRare() return false end
function SetSquadEquip(id, job, slot, item) SET[slot] = item end
assert(loadstring(source:sub(a, b - 1), 'squadAutoEquip'))()
local function item(level, slot, rslot) return { valid = true, level = level, jobs = 0xFFFFFF, slot = slot, rslot = rslot } end
local function run(items, worn, locks, pool)
    ITEMS, UNLOCKS, LOCKS, SET = items, {}, locks or 0, {}
    SQUAD_ITEM_INFO = {}       -- (auto-equip keeps what an item is for the whole run: each case has its own items)
    for id in pairs(items) do if not pool or not pool[id] then UNLOCKS[id] = true end end
    local mate = { id = 1, mjob = 4, equip = { [4] = worn or {} } }
    squadAutoEquip({ getID = function() return 1 end }, mate)
    return mate.equip[4]
end

-- a robe (covers the head) and a hat: the robe is the better body, so no hat
local e = run({ [100] = item(40, BODY, HEAD), [200] = item(45, HEAD, 0), [300] = item(30, HANDS, 0) })
check(e[5] == 100 and e[4] == nil and e[6] == 300, 'a robe that covers the head: no hat beside it (hands still chosen)')
-- the same without rslot (an xi_map that does not send it): as before, both
e = run({ [100] = item(40, BODY, nil), [200] = item(45, HEAD, 0) })
check(e[5] == 100 and e[4] == 200, 'no rslot sent: hat and robe as before')
-- Track Pants (cover the feet) and boots
e = run({ [10] = item(1, LEGS, FEET), [11] = item(20, FEET, 0) })
check(e[7] == 10 and e[8] == nil, 'pants that cover the feet: no boots')
-- a hat locked on: a robe is never chosen, the best plain body is
e = run({ [100] = item(40, BODY, HEAD), [101] = item(20, BODY, 0), [200] = item(45, HEAD, 0) }, { [4] = 200 }, 2 ^ 4)
check(e[4] == 200 and e[5] == 101, 'a locked hat: the robe is passed over for a body that leaves the head free')
-- a locked robe: the head stays empty even with a hat to give
e = run({ [100] = item(40, BODY, HEAD), [200] = item(45, HEAD, 0) }, { [5] = 100 }, 2 ^ 5)
check(e[5] == 100 and e[4] == nil, 'a locked robe: no hat is put on')
-- a robe worn with a hat from before the fix: the hat comes off
e = run({ [100] = item(40, BODY, HEAD), [200] = item(45, HEAD, 0) }, { [4] = 200, [5] = 100 })
check(e[5] == 100 and e[4] == nil and SET[4] == 0, 'an old hat under a robe is taken off')

-- (2026-12-13, Discord Jaymz) locked ammunition decides what Ranged may hold
local RANGED, AMMO = 2 ^ 2, 2 ^ 3
local function weapon(level, slot, skill, kind)
    local w = item(level, slot, 0)
    w.skill, w.subskill = skill, kind
    return w
end
local things = { [1] = weapon(50, RANGED, 25, 0), [2] = weapon(1, AMMO, 0, 0), [3] = weapon(40, AMMO, 25, 0),
    [4] = weapon(45, RANGED, 26, 1), [5] = weapon(30, RANGED, 26, 0), [6] = weapon(20, AMMO, 26, 0), [7] = weapon(10, RANGED, 25, 4) }
local comesNew = true
xi.recruits = { comesNew = function() return comesNew end }
e = run(things, { [3] = 2 }, 2 ^ 3)
check(e[2] == nil and e[3] == 2, 'stat ammunition locked: no bow beside it')
e = run(things, { [2] = 1, [3] = 2 }, 2 ^ 3)
check(e[2] == nil and SET[2] == 0 and e[3] == 2, 'stat ammunition locked: the bow worn from before comes off')
e = run(things, { [2] = 1, [3] = 2 }, 2 ^ 2 + 2 ^ 3)
check(e[2] == 1 and e[3] == 2, 'both locked: both stay, your choice')
e = run(things, { [3] = 3 }, 2 ^ 3)
check(e[2] == 1 and e[3] == 3, 'arrows locked: the bow')
e = run({ [3] = things[3], [7] = things[7] }, { [3] = 3 }, 2 ^ 3)
check(e[2] == 7, 'arrows locked: a bow of the other kind too')
e = run(things, { [3] = 6 }, 2 ^ 3)
check(e[2] == 5, 'bolts locked: the crossbow, not the gun of a higher level')
e = run({ [3] = things[3], [4] = things[4] }, { [2] = 4, [3] = 3 }, 2 ^ 3)
check(e[2] == 4, 'arrows locked and no bow: Ranged stays as it is')
e = run(things, {})
check(e[2] == 1 and e[3] == 3, 'nothing locked: the best bow and its arrows, as before')

-- Marksmanship uses two incompatible projectile types. Match charutils::EquipArmor.
local crossbow, gun = things[5], things[4]
local bolt, bullet = things[6], weapon(48, AMMO, 26, 1)
local highBolt, cheapBullet = weapon(48, AMMO, 26, 0), weapon(12, AMMO, 26, 1)
e = run({ [5] = crossbow, [6] = bolt, [10] = bullet }, {})
check(e[2] == 5 and e[3] == 6, 'the crossbow keeps the lower ranked bolt over a higher ranked bullet')
e = run({ [4] = gun, [6] = highBolt, [10] = cheapBullet }, { [2] = 4 }, RANGED)
check(e[2] == 4 and e[3] == 10, 'a locked gun chooses the bullet over higher ranked bolts')
e = run({ [5] = crossbow, [10] = bullet }, { [3] = 10 })
check(e[2] == 5 and not e[3] and SET[3] == 0, 'a crossbow with only the wrong ammo clears the incompatible bullet')
e = run({ [4] = gun, [6] = bolt }, {})
check(e[2] == 4 and not e[3], 'a gun with only bolts available leaves Ammo empty')
e = run({ [7] = things[7], [3] = things[3] }, {})
check(e[2] == 7 and e[3] == 3, 'bow subtype never restricts its arrows')
-- Bulk All Gear rows in v0.5.9 lack the subtype. Single-item data still has it.
do
    local items = { [4] = gun, [5] = crossbow, [6] = highBolt, [10] = cheapBullet }
    local pool = {}
    for id, i in pairs(items) do pool[id] = weapon(i.level, i.slot, i.skill, nil) end
    local old = squadAllGear
    SQUAD_GEAR_SCORE = { rate = function(i) return i.level end }
    function squadAllGear() return true end
    function squadGearPool() return pool end
    function squadAutoPoolFits() return true end
    function squadGearEraFits() return true end
    e = run(items, {}, 0, pool)
    check(e[2] == 4 and e[3] == 10, 'All Gear resolves both subtypes when the native pool omits them')
    e = run(items, { [3] = 6 }, AMMO, pool)
    check(e[2] == 5 and e[3] == 6, 'All Gear keeps a locked bolt beside the compatible crossbow')
    e = run(items, { [3] = 10 }, AMMO, pool)
    check(e[2] == 4 and e[3] == 10, 'All Gear can find a gun for locked bullets')
    squadAllGear, SQUAD_GEAR_SCORE, squadGearPool, squadAutoPoolFits, squadGearEraFits = old, nil, nil, nil, nil
end
-- a Classic mate is a Trust and wears both, as before 2026-12-13
comesNew = false
local harp = { [2] = things[2], [8] = weapon(40, RANGED, 41, 0), [9] = weapon(20, RANGED, 41, 0) }
e = run(harp, { [2] = 8, [3] = 2 }, 2 ^ 3)
check(e[2] == 8 and e[3] == 2, 'Classic, stat ammunition locked: a Bard keeps its instrument')
e = run(harp, { [3] = 2 }, 2 ^ 3)
check(e[2] == 8 and e[3] == 2, 'Classic, stat ammunition locked: the best instrument is still put on')
e = run({ [3] = things[3], [4] = things[4] }, { [2] = 4, [3] = 3 }, 2 ^ 3)
check(e[2] == 4, 'Classic, arrows locked and no bow: Ranged stays as it is')
e = run(things, { [3] = 3 }, 2 ^ 3)
check(e[2] == 1, 'Classic, arrows locked: the bow')
xi.recruits = nil
e = run(harp, { [2] = 8, [3] = 2 }, 2 ^ 3)
check(e[2] == 8, 'a server without recruits: as Classic')
comesNew, xi.recruits = true, { comesNew = function() return true end }
e = run(harp, { [2] = 8, [3] = 2 }, 2 ^ 3)
check(e[2] == nil and SET[2] == 0, 'New, stat ammunition locked: the instrument comes off')
-- (2026-12-15, Discord tealeah_) nothing in Ranged: Ammo takes stat ammunition, never arrows or bolts
e = run({ [2] = things[2] }, {})
check(e[2] == nil and e[3] == 2, 'no ranged weapon: the stat ammunition (a tathlum) is put on')
e = run({ [3] = things[3] }, {})
check(e[3] == nil, 'no ranged weapon: arrows are not put on')
e = run({ [2] = things[2], [3] = things[3] }, {})
check(e[3] == 2, 'no ranged weapon: the tathlum, not the arrows of a higher level')
e = run({ [2] = things[2] }, {}, 2 ^ 2)
check(e[3] == 2, 'Ranged locked empty: the tathlum')
e = run({ [2] = things[2], [8] = harp[8] }, { [2] = 8 }, 2 ^ 2)
check(e[2] == 8 and e[3] == nil, 'an instrument locked in Ranged: no stat ammunition beside it')
e = run({ [2] = things[2], [6] = things[6] }, { [3] = 6 }, 2 ^ 3)
check(e[3] == 6, 'bolts locked in Ammo: they stay')
-- (2026-12-15, code review of r175) a Ninja's shuriken in Ammo (throwing, skill 27) and nothing in Ranged: it stays
local shuriken = { [2] = things[2], [9] = weapon(30, AMMO, 27, 0) }
e = run(shuriken, { [3] = 9 })
check(e[3] == 9 and SET[3] == nil, 'shuriken worn in Ammo, nothing in Ranged: it stays, no tathlum over it')
e = run({ [10] = weapon(1, AMMO, 0, 0), [11] = weapon(30, AMMO, 0, 0) }, { [3] = 10 })
check(e[3] == 11, 'weaker stat ammunition worn: the better one')
-- (2026-12-28, Discord Yurial) a fishing rod (skill 48) is never chosen, and one worn from before comes off
do
    local oldSkill = xi.skill
    xi.skill = { FISHING = 48 }
    local rods = { [2] = things[2], [12] = weapon(1, RANGED, 48, 0) }
    e = run(rods, {})
    check(e[2] == nil and e[3] == 2, 'a rod and a tathlum given: the tathlum')
    e = run(rods, { [2] = 12 })
    check(e[2] == nil and SET[2] == 0 and e[3] == 2, 'a rod worn from before: it comes off and the tathlum goes on')
    e = run({ [12] = rods[12], [300] = item(30, HANDS, 0) }, { [2] = 12 })
    check(e[2] == nil and SET[2] == 0 and e[3] == nil, 'a rod worn and nothing else for Ranged or Ammo: it still comes off')
    e = run(rods, { [2] = 12 }, RANGED)
    check(e[2] == 12 and SET[2] == nil and e[3] == nil, 'a rod in a locked Ranged stays, no tathlum beside it')
    e = run({ [1] = things[1], [2] = things[2], [3] = things[3], [12] = rods[12] }, { [2] = 12 })
    check(e[2] == 1 and e[3] == 3, 'a rod worn and a bow to wear: the bow and its arrows')
    e = run({ [2] = things[2], [8] = harp[8] }, { [2] = 8 })
    check(e[2] == 8 and e[3] == nil, 'an instrument in Ranged is no rod: it stays')
    xi.skill = oldSkill
end
-- Use the full module so this check also exercises missing, 0 and 1 launcher values.
package.preload['modules/module_utils'] = function()
    Module = { new = function(_, name) return setmetatable({ name = name }, { __index = function() return function() end end }) end }
    return true
end
local function yes() return true end
BotIsBot, BotList, BotJoinParty, BotLogin, BotLogout = yes, function() return {} end, yes, yes, yes
xi.settings = { main = {} }
xi.recruits = { STATE_PATH = (os.getenv('TEMP') or os.getenv('TMP') or '.') .. '/test_squad_covered_slots_state.lua' }
dofile(SERVER .. '/modules/custom/lua/squad_recruits.lua')
local R = xi.recruits
for _, world in ipairs({ false, 0, 1, 2 }) do
    xi.settings.main.SQUAD_BODIES = world or nil
    for choice = 0, 2 do
        local owner = { getID = function() return 1 end, getCharVar = function() return choice end }
        check(R.comesNew(owner, { id = 5 }) == true, 'V2 equipment rules, world ' .. tostring(world) .. ', choice ' .. choice)
        check(R.comesNew(owner, nil) == false, 'no mate')
    end
end
io.write(string.format('passed %d, failed %d\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
