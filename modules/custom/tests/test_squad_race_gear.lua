-- squad.lua: squad mates only wear gear made for their race (and sex), like players (2026-11-30, Jaymz: a Tarutaru
-- mate in the Mithran RSE set; TheGreatCacnea: gender-locked gear). The real helpers, squadGearConflict,
-- squadOutfitFix and squadAutoEquip are cut out of squad.lua and run on stand-ins.
--   luajit test_squad_race_gear.lua <server folder>
function squadAutoAnimatorFits() return true end -- (squad.lua: a Puppetmaster's animator; not tested here)
local SERVER = assert(arg[1], 'usage: test_squad_race_gear.lua <server folder>')
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local f = assert(io.open(SERVER .. '/modules/custom/lua/squad.lua', 'rb')); local source = f:read('*a'); f:close()
local function cut(from, to)
    local a = assert(source:find(from, 1, true), from)
    local b = assert(source:find(to, a + 1, true), to)
    assert(loadstring(source:sub(a, b - 1), from))()
end

xi = { mod = { EQUIPMENT_ONLY_RACE = 276 }, squad = {} } -- (squad = {}: squad bags level 3 off, 2026-12-06)
ITEMS, UNLOCKS, SET = {}, {}, {}
function hasBit(mask, n) return math.floor((mask or 0) / (2 ^ n)) % 2 == 1 end
function GetSquadItemInfo(id) return ITEMS[id] end
function squadGearIsRare() return false end
function squadSubConflict() return nil end
cut('SQUAD_RACE_NAMES = {', '-- callMate: leaves out pieces')
cut('function squadOutfitFix(', '-- (2026-11-22, the user: with the launcher')

local HUME_M, HUME_F, TARU_M, MITHRA, GALKA = 1, 2, 5, 7, 8
local function item(name, only, slot)
    return { valid = true, name = name, level = 30, jobs = 0xFFFFFF, slot = slot or 2 ^ 5, mods = only and { [276] = only } or {} }
end
ITEMS = {
    [1] = item('mithran_separates', 64),                     -- Mithra only
    [2] = item('custom_top', 149),                           -- Hume M, Elvaan M, Tarutaru M, Galka
    [3] = item('leather_vest', nil),                         -- anyone
    [4] = item('magna_top', 106),                            -- Hume F, Elvaan F, Tarutaru F, Mithra
}

-- the rule itself
check(squadRaceFits(ITEMS[1], MITHRA), 'Mithra wears the Mithran RSE')
check(not squadRaceFits(ITEMS[1], TARU_M), 'a Tarutaru does not')
check(squadRaceFits(ITEMS[3], GALKA) and squadRaceFits(ITEMS[3], TARU_M), 'unrestricted gear fits everyone')
check(squadRaceFits(ITEMS[2], HUME_M) and not squadRaceFits(ITEMS[2], HUME_F), 'male-only: Hume male yes, Hume female no')
check(squadRaceFits(ITEMS[4], HUME_F) and not squadRaceFits(ITEMS[4], GALKA), 'female-only: Hume female yes, Galka no')
check(squadRaceFits(ITEMS[2], 0) and not squadRaceFits(ITEMS[4], 0), 'no race chosen = a Hume male')
check(squadRaceFits(item('odd', nil), TARU_M) and squadRaceFits({ name = 'x' }, TARU_M), 'no mods: fits')
check(squadRaceFitsId(1, MITHRA) and not squadRaceFitsId(1, GALKA) and squadRaceFitsId(999, GALKA), 'by id (unknown ids are not refused)')

-- !squad equip (squadGearConflict)
local why = squadGearConflict({}, 5, 1, ITEMS[1], false, TARU_M)
check(why == 'mithran_separates is made for Mithra only', 'equip refused with the reason: ' .. tostring(why))
check(squadGearConflict({}, 5, 1, ITEMS[1], false, MITHRA) == nil, 'equip allowed for a Mithra')
check(squadGearConflict({}, 5, 1, ITEMS[1], false, nil) == nil, 'no race given: old behaviour')
why = squadGearConflict({}, 5, 2, ITEMS[2], false, MITHRA)
check(why == 'custom_top is made for Hume males, Elvaan males, Tarutaru males and Galka only', 'list of races: ' .. tostring(why))

-- a call (squadOutfitFix): saved gear and looks made for another race come off
local outfit = { [5] = 1, [6] = 3 }
local looks = { [5] = 4, [7] = 3 }
local _, fixed, gone = squadOutfitFix(outfit, false, GALKA, looks)
check(outfit[5] == nil and outfit[6] == 3, 'the RSE body is left off, the vest stays')
check(looks[5] == nil and looks[7] == 3, 'a female-only look is left off a Galka')
check(#gone == 2 and not fixed, 'two pieces reported for race, no other clash')
local gear, look
for _, g in ipairs(gone) do if g.look then look = g else gear = g end end
check(gear and gear.slot == 5 and gear.id == 1 and gear.why:find('Mithra only', 1, true), 'gear note')
check(look and look.slot == 5 and look.id == 4, 'look note')
outfit = { [5] = 1 }
_, _, gone = squadOutfitFix(outfit, false, MITHRA, {})
check(outfit[5] == 1 and #gone == 0, 'a Mithra keeps it')
outfit = { [5] = 1 }
_, _, gone = squadOutfitFix(outfit, false)
check(outfit[5] == 1 and #gone == 0, 'no race given: old behaviour')

-- auto-equip: given gear made for another race is never chosen
function levelsFor() return 50 end
function GetSquadUnlocks() return UNLOCKS end
function squadAllGear() return false end
function squadGearLocks() return 0 end
function squadWeaponType() return 0, 0 end
function squadCanDualWield() return false end
SQUAD_TWO_HANDED = {}
SQUAD_SHELVED_GEAR = {} -- (gear taken out of the game; none here)
function SetSquadEquip(id, job, slot, item) SET[slot] = item end
cut('function squadAutoEquip(player, mate', "-- (2026-11-19, from Jon Tanta's Squad Update) once a second")
local function auto(race)
    ITEMS[1].level, ITEMS[3].level = 50, 1
    UNLOCKS, SET, SQUAD_ITEM_INFO = { [1] = true, [3] = true }, {}, {}
    squadAutoEquip({ getID = function() return 1 end, getCharVar = function() return 0 end }, { id = 1, mjob = 4, race = race, equip = { [4] = {} } })
    return SET[5]
end
check(auto(MITHRA) == 1, 'auto-equip: a Mithra gets the RSE body (the better piece)')
check(auto(TARU_M) == 3, 'auto-equip: a Tarutaru gets the vest instead')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
