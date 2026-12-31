-----------------------------------
-- Run with luajit modules/custom/tests/test_smn_leg_scores.lua <server root>.
-- Read the two real pieces and the current scoring code. Give only these two
-- choices to the squad picker. No world, database or saved squad required.
-----------------------------------
local root = arg[1] or '.'
local spats, slops = 14228, 15618
local summoner, legs = 15, 7
local items = { [spats] = { mods = {}, avatar = {} }, [slops] = { mods = {}, avatar = {} } }
xi = { squad = {}, job = { SMN = summoner } }
package.loaded['modules/module_utils'] = true
dofile(string.format('%s/scripts/enum/mod.codegen.lua', root))
dofile(string.format('%s/modules/custom/late/squad_gear_score.lua', root))

for line in io.lines(string.format('%s/sql/item_equipment.sql', root)) do
    local id, name, level, jobs, slot, rslot = line:match("VALUES %((%d+),'([^']+)',(%d+),%d+,(%d+),%d+,%d+,%d+,(%d+),(%d+),")
    local info = items[tonumber(id)]
    if info then
        info.name, info.level, info.jobs = name, tonumber(level), tonumber(jobs)
        info.slot, info.rslot, info.valid = tonumber(slot), tonumber(rslot), true
    end
end

for line in io.lines(string.format('%s/sql/item_mods.sql', root)) do
    local id, mod, value = line:match('VALUES %((%d+),(%d+),([%-0-9]+)%)')
    if items[tonumber(id)] then
        items[tonumber(id)].mods[tonumber(mod)] = tonumber(value)
    end
end

for line in io.lines(string.format('%s/sql/item_mods_pet.sql', root)) do
    local id, mod, value = line:match('VALUES %((%d+),(%d+),([%-0-9]+),1%)')
    if items[tonumber(id)] then
        items[tonumber(id)].avatar[tonumber(mod)] = tonumber(value)
    end
end

local score = SQUAD_GEAR_SCORE
for _, id in ipairs({ spats, slops }) do
    local info = items[id]
    assert(info.valid and info.slot == 2 ^ legs and bit.band(info.jobs, 2 ^ (summoner - 1)) ~= 0)
    for _, line in ipairs(score.explain(info, summoner, 75)) do
        print(line)
    end
end
assert(items[spats].avatar[xi.mod.ACC] == 10 and items[spats].avatar[xi.mod.ENMITY] == -2)
assert(items[spats].mods[xi.mod.EVASION] == 10 and items[spats].mods[xi.mod.EVA] == nil)
assert(next(items[slops].avatar) == nil)
assert(score.rate(items[spats], summoner, 75) < score.rate(items[slops], summoner, 75))

-- Use the same isolated auto-equip function as test_squad_covered_slots.
items[spats].avatarAccuracy = items[spats].avatar[xi.mod.ACC]
assert(score.rate(items[spats], summoner, 75) > score.rate(items[slops], summoner, 75))

local file = assert(io.open(string.format('%s/modules/custom/lua/squad.lua', root), 'rb'))
local source = file:read('*a')
file:close()
local first = assert(source:find('function squadAutoEquip(player, mate', 1, true))
local last = assert(source:find('-- V1 BEGIN:', first, true))
assert(loadstring(source:sub(first, last - 1), 'squadAutoEquip'))()
local level, locks = 75, 0
SQUAD_TWO_HANDED, SQUAD_SHELVED_GEAR = {}, {}
function levelsFor()
    return level
end

function hasBit(mask, index)
    return bit.band(mask, bit.lshift(1, index)) ~= 0
end

function GetSquadUnlocks()
    return items
end

function GetSquadItemInfo(id)
    return items[id]
end

function squadAllGear()
    return false
end

function squadGearLocks()
    return locks
end

function squadGearIsRare(id)
    return id == spats
end

function squadWeaponType()
    return 0, 0
end

function squadRaceFits()
    return true
end

function squadAutoAnimatorFits()
    return true
end

local owner = {}
function owner:getID()
    return 1
end

local mate = { id = 1, mjob = summoner, equip = { [summoner] = {} } }
function SetSquadEquip(id, job, slot, item)
    assert(id == mate.id and job == summoner and slot == legs and items[item])
end

for _, row in ipairs({
    { 52, 0, spats }, { 70, 0, spats }, { 71, 2 ^ legs, spats }, { 71, 0, spats }, { 75, 0, spats },
}) do
    level, locks = row[1], row[2]
    squadAutoEquip(owner, mate)
    assert(mate.equip[summoner][legs] == row[3], string.format('SMN %d, locks %d', level, locks))
end
print('SMN legs passed five picker cases. Avatar ACC +10 and enmity -2 stay separate.')
