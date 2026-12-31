-- Diabolos for squad Summoners, and light / dark in the Weakness pact and in Auto (squad_summoner.lua, pets_data.lua):
--   * avatar choice 11 = Diabolos; 9 (keep) and 10 (none) mean what they did; stored pact rules keep their pact
--   * the Weakness pact (element) and Auto agree: only avatars with a pact of their own element count
--   * an Astral Flow with Diabolos uses Ruinous Omen; Auto never picks him for it
--   * the two pact scripts of his the server lacked (ultimate_terror.lua, ruinous_omen.lua), on stand-ins
--   luajit test_squad_diabolos.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_diabolos.lua <server folder>')
package.path = string.format('%s/?.lua;%s', SERVER, package.path)
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print('FAIL: ' .. label)
    end
end

-- the abilities and their ids, from data/abilities.yaml (the map server makes xi.jobAbility of it)
local function abilities()
    local out, name = {}, nil
    for line in io.lines(SERVER .. '/data/abilities.yaml') do
        name = string.match(line, '^%s+([%w_]+):%s*$') or name
        local id = string.match(line, '^%s+id:%s*(%d+)')
        if id and name then
            out[string.upper(name)] = tonumber(id)
            name = nil
        end
    end

    return out
end
xi = { settings = { main = { ENABLE_COP = 1 }, map = {} }, bots = { scrollsOn = function() return false end }, squad = {} }
xi.jobAbility = abilities()
-- (2026-12-26) the pet ids are data/pets.yaml now (the build makes xi.petId of it; scripts/enum/pet_id.lua went with the
-- pet tables). Read from the data file itself, so this needs no built server: each group's "pets:" block, name then id.
xi.petId = {}
do
    local inPets, name = false, nil
    for line in io.lines(SERVER .. '/data/pets.yaml') do
        local key = string.match(line, '^    ([%w_]+):%s*$')
        if key then
            inPets = key == 'pets'
        elseif string.match(line, '^  [%w_]+:%s*$') then
            inPets = false
        elseif inPets then
            name = string.match(line, '^      ([%w_]+):%s*$') or name
            local id = string.match(line, '^        id:%s*(%d+)')
            if id and name then
                xi.petId[string.upper(name)] = tonumber(id)
                name = nil
            end
        end
    end
end
xi.job = { WAR = 1, SMN = 15 }
xi.effect = { ASTRAL_FLOW = 55 }
xi.element = { FIRE = 1, ICE = 2, WIND = 3, EARTH = 4, THUNDER = 5, WATER = 6, LIGHT = 7, DARK = 8 }
xi.data = { element = { dataTable = {} } }
for _, id in pairs(xi.element) do
    xi.data.element.dataTable[id] = { 0, 0, 0, 0, 0, id * 10, id * 10 + 1, id * 10 + 2 }
end
package.preload['modules/custom/lua/squad_spell_jobs_data'] = function() return {} end

local S = require('modules/custom/lua/squad_summoner')
local D = require('modules/custom/lua/pets_data')
local E = xi.element

-- an enemy with resistance ranks: { [element] = rank } (negative = weak)
local function foe(ranks)
    local mods = {}
    for element, rank in pairs(ranks) do mods[element * 10] = rank end
    return { mods = mods, getMod = function(_, m) return mods[m] or 0 end, getID = function() return 5 end }
end

local function mate(level, avatar)
    local pet = avatar and { getPetID = function() return xi.petId[avatar] end, isAlive = function() return true end } or nil
    return { getMainLvl = function() return level end, getPet = function() return pet end, getID = function() return 1 end,
             getLocalVar = function() return 0 end }
end
function SquadHasPet(m) return m:getPet() ~= nil end

-- the stored numbers
check(S.AVATARS[8] == 'FENRIR' and S.AVATARS[9] == nil and S.AVATARS[10] == nil and S.AVATARS[11] == 'DIABOLOS', 'choices: 8 Fenrir, 9 and 10 no avatar, 11 Diabolos')
check(S.KEEP == 9 and S.NONE == 10, 'Keep is 9 and None is 10, as saved before')
check(S.indexOf('diabolos') == 11 and S.indexOf('fenrir') == 8 and S.indexOf('auto') == nil, 'the name said in chat gives 11')
check(S.PACT_LIST[61] == 'THUNDER_IV' and S.PACT_LIST[62] == 'CAMISADO', 'pacts are appended: stored rules keep theirs')
check(#S.PACT_LIST <= 127, 'the pact list fits the seven bits of a stored rule')
local seen = {}
for i, name in ipairs(S.PACT_LIST) do
    check(S.PACTS[name] ~= nil and xi.jobAbility[name] ~= nil and not seen[name], 'pact ' .. name .. ' is known once, with its ability')
    seen[name] = i
    local f = io.open(string.format('%s/scripts/actions/abilities/pets/%s.lua', SERVER, name:lower()))
    check(f ~= nil, 'pact ' .. name .. ' has a script on the server')
    if f then f:close() end
end
for name in pairs(S.PACTS) do check(seen[name] ~= nil, 'pact ' .. name .. ' is in the list') end
for _, name in ipairs(S.ORDER) do
    check(S.nameOfPet(xi.petId[name]) == name and D.avatarName(xi.petId[name]) == name, name .. ' is known by its pet id in both files')
    check(S.LEVEL[name] and S.ELEMENT[name] and S.SUMMON_MP[name] and S.WARDS[name], name .. ' has its level, element, cost and wards')
end
for _, rule in ipairs({ { 'NETHER_BLAST', 'ENEMY' }, { 'NIGHTMARE', 'ENEMY' }, { 'DREAM_SHROUD', 'PARTY' } }) do
    local v, why = S.encodeRule({ on = true, pact = rule[1], target = rule[2], cond = 'ALWAYS', when = 'COMBAT' })
    local back = v and S.decodeRule(v)
    check(back and back.pact == rule[1] and back.target == rule[2], rule[1] .. ' rule: stored and read back ' .. tostring(why))
end

-- who may call him
check(S.allowed('DIABOLOS', 60, nil) == true and S.allowed('DIABOLOS', 59, nil) == false, 'from level 60, as Fenrir')
check(S.allowed('DIABOLOS', 75, function() return false end) == false, 'scrolls on: only with his pact')
xi.settings.main.ENABLE_COP = 0
check(S.allowed('DIABOLOS', 75, nil) == false and S.allowed('FENRIR', 75, nil) == true, 'not on a server without Chains of Promathia')
xi.settings.main.ENABLE_COP = 1

-- a Goblin: light -3, the six elements -2, dark 0 (mob_resistances 133)
local goblin = foe({ [1] = -2, [2] = -2, [3] = -2, [4] = -2, [5] = -2, [6] = -2, [E.LIGHT] = -3 })
check(S.weakElementPact(mate(75), nil, goblin) == 'METEORITE', 'Goblin, 75: the Weakness pact is Meteorite')
check(S.bestFor(goblin, 75, nil) == 'CARBUNCLE', 'Goblin, 75: Auto takes Carbuncle too')
check(S.weakElementPact(mate(54), nil, goblin) == 'FIRE_II', 'Goblin, 54: no Meteorite yet, a magic pact of the six')
check(S.bestFor(goblin, 54, nil) ~= 'CARBUNCLE', 'Goblin, 54: Auto does not take Carbuncle for a weakness he cannot use')
check(S.betterAvatar(goblin, 54, nil, 'CARBUNCLE') == nil or S.betterAvatar(goblin, 54, nil, 'CARBUNCLE') == 'IFRIT', 'Goblin, 54: with Carbuncle out, one of the six at most')
check(S.weakElementPact(mate(75, 'GARUDA'), nil, foe({ [1] = -2, [2] = -2, [3] = -2, [4] = -2, [5] = -2, [6] = -2 })) == 'AERO_IV', 'six alike: the avatar that is out stays')
check(S.weakElementPact(mate(75, 'IFRIT'), nil, foe({ [E.LIGHT] = -2, [E.FIRE] = -2 })) == 'FIRE_IV', 'light and fire alike with Ifrit out: Fire IV')
check(S.weakElementPact(mate(75), nil, foe({ [E.LIGHT] = -2, [E.FIRE] = -2 })) == 'FIRE_IV', 'light and fire alike, no avatar: one of the six first')

local dark = foe({ [E.DARK] = -2 })
check(S.weakElementPact(mate(75), nil, dark) == 'NETHER_BLAST' and S.bestFor(dark, 75, nil) == 'DIABOLOS', 'weak to dark, 75: Nether Blast, and Auto takes Diabolos')
check(S.bestFor(dark, 64, nil) == nil and S.weakElementPact(mate(64), nil, dark) ~= 'NETHER_BLAST', 'weak to dark, 64: neither (Nether Blast is 65)')
check(S.bestFor(dark, 75, function(n) return n ~= 'DIABOLOS' end) == nil, 'weak to dark without his pact: Auto finds nothing, never Fenrir')
check(S.betterAvatar(foe({ [E.DARK] = -2, [E.ICE] = -2 }), 64, nil, 'FENRIR') == 'SHIVA', 'Fenrir out against a dark weakness he has no pact for: Shiva for the ice')
local absorbs = foe({ [E.LIGHT] = -3, [E.ICE] = -1 })
absorbs.mods[E.LIGHT * 10 + 2] = 100
check(S.weakElementPact(mate(75), nil, absorbs) == 'BLIZZARD_IV' and S.bestFor(absorbs, 75, nil) == 'SHIVA', 'an enemy that absorbs light: never Meteorite')

-- the other pacts of the era: Lunar Roar, Sleepga and the six merit pacts
local owned, asked = {}, nil
function SquadOwnerMerit(who, merit) asked = who return owned[merit] or 0 end
local A = require('modules/custom/lua/squad_ability_rules')
local mine = { getID = function() return 2 end }
for _, name in ipairs({ 'METEOR_STRIKE', 'GEOCRUSH', 'GRAND_FALL', 'WIND_BLADE', 'HEAVENLY_STRIKE', 'THUNDERSTORM' }) do
    local info = A.info(xi.jobAbility[name])
    check(info and info.merit and S.PACTS[name].merit and S.PACTS[name][3] == 75, name .. ': level 75, with its merit in the table')
    check(S.merited(name, nil, mine) == false, name .. ': not without the merit')
    owned[info.merit] = 1
    check(S.merited(name, nil, mine) == true and asked == mine, name .. ': with it, the owner is asked')
    check(S.bestRage(S.PACTS[name][1], 75) ~= name, name .. ': never picked without a rule')
end
check(S.merited('METEOR_STRIKE', nil, nil) == false, 'nobody to ask: no')
check(S.merited('LUNAR_ROAR', nil, nil) and S.merited('SLEEPGA', nil, nil), 'the others need no merit')
for name, info in pairs(S.PACTS) do
    local row = A.info(xi.jobAbility[name])
    check(row and (row.merit ~= nil) == (info.merit == true), name .. ': needs a merit exactly when the ability table says so')
    check(row and (row.level == info[3] or info[2] == 'astral'), name .. ': the level of the ability table')
end
local function usable(level, holder)
    local n = {}
    for _, e in ipairs(S.catalog(level, nil, holder)) do n[e.name] = e.usable end
    return n
end
check(usable(75, mine).GEOCRUSH and usable(75, mine).SLEEPGA and not usable(74, mine).GEOCRUSH, 'the editor list: usable at 75')
check(not usable(75, nil).GEOCRUSH and usable(75, nil).LUNAR_ROAR, 'the editor list: not without a holder')
check(S.weakElementPact(mate(75), nil, foe({ [E.FIRE] = -2 })) == 'FIRE_IV', 'the Weakness pact stays at Fire IV')

-- magic bursts are as before
check(#S.BURST_ORDER == 6 and S.BURST_PACTS.LIGHT == nil and S.BURST_PACTS.DARK == nil, 'the Burst pact keeps its six elements')

-- Astral Flow
check(S.astralAvatar(goblin, 75, nil, 'DIABOLOS') == 'DIABOLOS' and S.ASTRAL.DIABOLOS == 'RUINOUS_OMEN', 'Astral Flow with Diabolos out or chosen: Ruinous Omen')
check(S.bestFor(dark, 75, nil, nil, S.astralFits) == 'FENRIR', 'Auto against a dark weakness: Fenrir, not Diabolos')
check(S.astralAvatar(foe({}), 75, nil, nil) == 'CARBUNCLE', 'nothing stands out and no avatar: the first')
check(S.astralAvatar(goblin, 75, nil, 'FENRIR') == 'FENRIR', 'a chosen avatar that has one keeps it')

-- the random pick never is Diabolos; his strongest Rage
local random = false
for _ = 1, 300 do
    local _, name = D.avatarFor(75, nil)
    random = random or name == 'DIABOLOS'
end
check(not random, 'the random pick is never Diabolos')
check(S.bestRage('DIABOLOS', 64) == 'CAMISADO' and S.bestRage('DIABOLOS', 65) == 'NETHER_BLAST', 'his Rage by level')
check(D.rageFor(xi.petId.DIABOLOS, 75) == xi.jobAbility.NETHER_BLAST, 'the same for a bot')

-- the Call rule
local P = require('modules/custom/lua/squad_pet_rule')
local R = require('modules/custom/lua/squad_rulesets')
for i, name in ipairs(S.ORDER) do
    local arg = R.petArg('CALL__' .. name)
    local _, which = P.split(arg)
    check(R.PET_AVATAR_NAMES[i] == name and which == name, 'Call ' .. name .. ' reaches the mate')
end

-- the pact scripts: a stand-in enemy and avatar, the rolls given here
local roll, resist, attack, magic, printed = 0, 1, 1, { hitsLanded = 1, damage = 700 }, nil
utils = { shuffle = function(t) local o = {} for i, v in ipairs(t) do o[i] = v end return o end,
          clamp = function(v, a, b) return math.max(a, math.min(b, v)) end, handleStoneskin = function(_, d) return d end }
math.randomInt = function(a, b) return math.max(a, math.min(b, roll)) end
for i, n in ipairs({ 'STR', 'DEX', 'VIT', 'AGI', 'INT', 'MND', 'CHR' }) do
    xi.effect[n .. '_DOWN'], xi.effect[n .. '_BOOST'] = 135 + i, 118 + i
end
xi.mod, xi.attackType, xi.damageType = { INT = 12 }, { MAGICAL = 2 }, { DARK = 8 }
xi.msg = { basic = { JA_MISS_2 = 'miss', JA_NO_EFFECT_2 = 'none', ACTOR_USES_ABILITY_NUMBER_TARGET_ATTRIBUTES_DRAINED = 'drained', USES_JA_TAKE_DAMAGE = 'damage' } }
xi.summon = { getSummoningSkillOverCap = function() return 0 end }
xi.job_utils = { summoner = { onUseBloodPact = function() end } }
xi.combat = { magicHitRate = { calculateResistRate = function() return resist end } }
xi.data.statusEffect = { isTargetImmune = function() return false end, isTargetResistant = function() return false end, isEffectNullified = function() return false end }
xi.spells = { damage = { calculateMagicBonusDiff = function() return attack end } }
xi.mobskills = { shadowBehavior = { WIPE_SHADOWS = 1 }, mobMagicalMove = function() return { hitsLanded = magic.hitsLanded, damage = magic.damage } end,
                 processDamage = function(_, _, _, _, info) return info.damage > 0 end }
local function being(hp, nm)
    local b = { hp = hp, effects = {}, mp = 500 }
    function b:getMainLvl() return 75 end
    function b:getHP() return self.hp end
    function b:isNM() return nm == true end
    function b:takeDamage(d) self.hp = self.hp - d end
    function b:setMP(v) self.mp = v end
    function b:canGainStatusEffect() return true end
    function b:addStatusEffect(id, e) self.effects[id] = e return true end
    function b:delStatusEffectSilent(id) self.effects[id] = nil end
    function b:getStatusEffect(id) local e = self.effects[id] return e and { getPower = function() return e.power end } end
    function b:count() local n = 0 for _ in pairs(self.effects) do n = n + 1 end return n end
    return b
end
local skill = { setMsg = function(_, m) printed = m end }
local terror = dofile(SERVER .. '/scripts/actions/abilities/pets/ultimate_terror.lua')
local omen = dofile(SERVER .. '/scripts/actions/abilities/pets/ruinous_omen.lua')

local one, two, him = being(1000), being(1000), being(1)
roll = 3
check(terror.onPetAbility(one, him, skill) == 3 and one:count() == 3 and him:count() == 3 and printed == 'drained', 'Ultimate Terror: three attributes from the enemy to Diabolos')
check(one.effects[136].power == 21 and one.effects[136].tick == 3 and one.effects[136].duration == 90, '... 21 points each, fading every 3 seconds')
terror.onPetAbility(two, him, skill)
check(him.effects[119].power == 42 and two.effects[136].power == 21, '... from two enemies: added up on Diabolos')
one, him, roll = being(1000), being(1), 0
check(terror.onPetAbility(one, him, skill) == 0 and one:count() == 0 and printed == 'none', '... none rolled: no effect')
roll, resist = 7, 0.25
check(terror.onPetAbility(one, him, skill) == 0 and one:count() == 0 and printed == 'miss', '... resisted: nothing at all')
resist = 0.5
check(terror.onPetAbility(one, him, skill) == 7 and one.effects[142].duration == 45, '... half resisted: all seven, 45 seconds')

resist, roll = 1, 40
local master
one, master = being(2000), being(1)
check(omen.onPetAbility(one, him, skill, master) == 800 and one.hp == 1200 and master.mp == 0, 'Ruinous Omen: 40 % of the HP, all MP')
one, roll, attack = being(2000), 50, 3
omen.onPetAbility(one, him, skill, master)
check(one.hp == 1000, '... never more than half, whatever the magic attack')
one, attack = being(30000, true), 1
omen.onPetAbility(one, him, skill, master)
check(one.hp == 29400, '... 2 % at most from a notorious monster')
one = being(1)
omen.onPetAbility(one, him, skill, master)
check(one.hp == 1, '... it never defeats an enemy')
one, magic = being(2000), { hitsLanded = 1, damage = 0 }
omen.onPetAbility(one, him, skill, master)
check(one.hp == 2000, '... nullified: nothing')

print(string.format('squad_diabolos: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
