-- (2026-12-21, the owner's DEV test of the new pacts) New Summoners, on the real bots_pets.lua and squad_summoner.lua:
--   1  two Summoners with a Hastega rule: one uses it, the other only when somebody still lacks Haste after it
--   2  a fight begins: no avatar of its own that a rule sends away the same second
--   3  equal weaknesses: Auto and the Weakness rule mean the same avatar; the avatar the player chose wins the tie
--   luajit test_smn_wards_ties.lua <server root>
local ROOT = assert(arg[1], 'usage: test_smn_wards_ties.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local clock = 100000
os.time = function() return clock end

xi = {
    job = { WAR = 1, BST = 9, DRG = 14, SMN = 15, PUP = 18 },
    petId = { CARBUNCLE = 8, FENRIR = 9, IFRIT = 10, TITAN = 11, LEVIATHAN = 12, GARUDA = 13, SHIVA = 14, RAMUH = 15, WYVERN = 48, AUTOMATON = 69 },
    magic = { spell = { CARBUNCLE = 296, FENRIR = 297, IFRIT = 298, TITAN = 299, LEVIATHAN = 300, GARUDA = 301, SHIVA = 302, RAMUH = 303 } },
    jobAbility = { PUNCH = 520, CLAW = 568, HASTEGA = 570 },
    recast = { ABILITY = 1 }, animation = { NONE = 0, HEALING = 33 }, zoneMisc = { PET = 1 },
    inv = { INVENTORY = 0 }, slot = { AMMO = 3 }, effect = { ASTRAL_FLOW = 55 },
    settings = { main = {} }, bots = { scrollsOn = function() return false end },
    job_utils = { summoner = { getBaseMPCost = function() return 20 end } }, squad = {},
}
xi.v2 = { member = { settingsId = function(entity) return entity:getID() end } }

local bots, players, states = {}, {}, {}
function GetPlayerByID(id) return players[id] end
function BotIsBot(id) return id >= 16000000 end
function GetAbility() return { getRecastID = function() return 173 end } end
function GetSpell() return { getMPCost = function() return 7 end, getLevel = function() return 1 end } end
xi.bots.state = function(id) return states[id] end

local Pets = dofile(ROOT .. '/modules/custom/lua/bots_pets.lua')
local S = require('modules/custom/lua/squad_summoner')
xi.v2.member.settingsId = function(entity) return entity:getID() end

local owner = { cv = {} }
function owner:getID() return 4 end
function owner:getCharVar(k) return self.cv[k] or 0 end
function owner:isEngaged() return true end
players[4] = owner

local foe = { alive = true }
function foe:getID() return 777 end
function foe:isAlive() return self.alive end
function foe:isMob() return true end
function foe:getHitboxSize() return 0.5 end
function foe:getZoneID() return 1 end

-- one bot; dist: yalms to the enemy; the pact really goes when its action is over, one second after it was sent
local function newBot(job, dist)
    local b = { id = 16000020, job = job, mp = 100, vars = {}, dist = dist or 5, anim = 0, summons = 0, pacts = {}, recast = 0, retreats = 0, sight = true, pets = true }
    b.vars.GAMBIT_LEADER = 4
    function b:getID() return self.id end
    function b:getName() return 'Body' end
    function b:getMainJob() return self.job end
    function b:getMainLvl() return 75 end
    function b:getLocalVar(k) return self.vars[k] or 0 end
    function b:setLocalVar(k, v) self.vars[k] = v end
    function b:getMP() return self.mp end
    function b:getMaxMP() return 100 end
    function b:getMPP() return self.mp end
    function b:delMP(n) self.mp = self.mp - n end
    function b:isDead() return false end
    function b:isAlive() return true end
    function b:getZoneID() return 1 end
    function b:getHitboxSize() return 0.5 end
    function b:getAnimation() return self.anim end
    function b:canUseMisc() return self.pets end
    function b:hasRecast() return clock < self.recast end
    function b:hasStatusEffect() return false end
    function b:getTarget() return foe end
    function b:getParty() return { self } end
    function b:getGambitsEnabled() return true end
    function b:checkDistance() return self.dist end
    function b:getPet() return self.pet end
    function b:despawnPet() self.pet = nil end
    function b:petAttack(t) self.pet.target = t; self.pet.dist = 2 end
    function b:petRetreat() self.retreats = self.retreats + 1; self.pet.target = nil; self.pet.dist = self.dist end
    function b:spawnPet(petId)
        local name = 'OTHER'
        for n, v in pairs(xi.petId) do name = v == petId and n or name end
        self.summons = self.summons + 1
        local p = { name = name, dist = self.dist }
        function p:getName() return self.name end
        function p:getID() return 900 end
        function p:isAlive() return true end
        function p:getHPP() return 100 end
        function p:getTarget() return self.target end
        function p:getPetID() return petId end
        function p:getCurrentAction() return self.target and 1 or 16 end
        function p:getHitboxSize() return 0.5 end
        function p:checkDistance() return self.dist end
        self.pet = p
    end
    bots[b.id], states[b.id] = b, {}
    return b
end

BotHeal = function(id, on) bots[id].anim = on and 33 or 0 return true end
function BotAbility(id, ability, aim)
    local b = bots[id]
    if b.anim == 33 then return true end -- (the packet goes in, the game refuses it: BotAbility cannot tell)
    if ability == xi.jobAbility.HASTEGA and aim ~= b then return true end -- (abilities.yaml: self only)
    if aim == foe and (b.dist > 21 or b.pet.dist > 4 or not b.sight) then return true end
    b.pacts[#b.pacts + 1], b.recast, b.mp = ability, clock + 60, b.mp - 20
    return true
end

local function run(b, seconds, rules, target)
    for _ = 1, seconds do
        clock = clock + 1
        for i, rule in ipairs(rules or {}) do
            if b.mp >= (rule.mp or 0) then Pets.usePact(b, foe, rule.pact, i) end
        end
        if target ~= false then Pets.fight(b, states[b.id], foe) else Pets.idle(b, states[b.id]) end
        b.mp = b.stable and 100 or b.mp
    end
end
local TWO = { { pact = 'CLAW' }, { pact = 'PUNCH' } }
local function withSet(b) b.vars.SQUAD_HAS_SET, b.vars.SQUAD_PACT_RULES, b.stable = 1, 1, true return b end
owner.cv[S.choiceVar(16000020)] = S.NONE


xi.petId.DIABOLOS, xi.magic.spell.DIABOLOS = 16, 304
xi.jobAbility = { HASTEGA = 570, THUNDER_IV = 624, WATER_IV = 576, NETHER_BLAST = 663, METEORITE = 519, FIRE_IV = 544, AERO_IV = 575, BLIZZARD_IV = 608, STONE_IV = 560, EARTHEN_WARD = 555 }
xi.effect.HASTE, xi.effect.STONESKIN = 33, 37
local WARD = { [570] = true, [555] = true }
function GetAbility(id) return { getRecastID = function() return WARD[id] and 174 or 173 end } end
local rank = {}
S.elementScore = function(_, e) return -(rank[e] or 0) end

-- a Summoner of its own, in the party of leader; its Hastega lands 6 seconds after it was sent
local landed, hasted, all = {}, {}, {}
local function smn(id, leader)
    local b = newBot(15, 10)
    bots[b.id], states[b.id] = nil, nil
    b.id, b.rec, b.sent = id, {}, {}
    bots[id], states[id] = b, {}
    b.vars.SQUAD_HAS_SET = 1
    function b:hasRecast(_, rid) return clock < (self.rec[rid] or 0) end
    function b:getPartyLeader() return leader end
    all[#all + 1] = b
    return b
end
local function vars(e)
    e.lv = {}
    function e:getLocalVar(k) return self.lv[k] or 0 end
    function e:setLocalVar(k, v) self.lv[k] = v end
    return e
end
vars(owner)
function BotAbility(id, ability, aim)
    local b, k = bots[id], WARD[ability] and 174 or 173
    if clock < (b.rec[k] or 0) or (aim == foe and b.pet.dist > 4) then return true end
    b.rec[k] = clock + 60
    b.sent[#b.sent + 1] = { ability, clock }
    if ability == 570 then landed[#landed + 1] = { at = clock + 6, by = b } end
    return true
end
local function second(lacks, reach)
    clock = clock + 1
    for i = #landed, 1, -1 do
        if clock >= landed[i].at then reach(landed[i].by) table.remove(landed, i) end
    end
    for _, b in ipairs(all) do
        b.mp = 100
        Pets.fight(b, states[b.id], foe)
        if lacks(b) then Pets.usePact(b, b, 'HASTEGA', 1) end
    end
end
local function count(b, id) local n = 0 for _, s in ipairs(b.sent) do n = n + (s[1] == id and 1 or 0) end return n end

-- 1. Hastega from two
owner.cv = { [S.choiceVar(501)] = S.NONE, [S.choiceVar(502)] = S.NONE }
local one, two = smn(501, owner), smn(502, owner)
local done = false
for _ = 1, 40 do second(function() return not done end, function() done = true end) end
check(count(one, 570) + count(two, 570) == 1, 'two Summoners, nobody hasted: Hastega once: ' .. count(one, 570) .. ' + ' .. count(two, 570))
check(two.summons == 0, '... and the other one calls no Garuda for it')

all, landed = {}, {}
owner.lv, clock = {}, clock + 1000
one, two = smn(501, owner), smn(502, owner)
local lands = 0
for _ = 1, 40 do second(function() return lands < 2 end, function() lands = lands + 1 end) end
check(count(one, 570) == 1 and count(two, 570) == 1, 'the first one missed somebody: the other one follows')
check(two.sent[1] and one.sent[1] and two.sent[1][2] >= one.sent[1][2] + 6, '... after the first has landed')

all, landed = {}, {}
owner.lv, clock = {}, clock + 1000
local other = vars({ getID = function() return 9 end })
one, two = smn(501, owner), smn(502, other)
done = {}
for _ = 1, 30 do second(function(b) return not done[b] end, function(b) done[b] = true end) end
check(count(one, 570) == 1 and count(two, 570) == 1 and two.sent[1][2] <= one.sent[1][2] + 1, 'two parties of an alliance: each its own Hastega, at once')

all, landed = {}, {}
owner.lv, clock = {}, clock + 1000
one, two, done = smn(501, owner), smn(502, owner), false
one.pets = false -- (it cannot call an avatar here)
for _ = 1, 20 do second(function() return not done end, function() done = true end) end
check(count(two, 570) == 1, 'one that cannot do it does not hold it for the other')

all, landed = {}, {}
owner.lv, clock = {}, clock + 1000
one, two, done = smn(501, owner), smn(502, owner), false
S.reserve(owner, S.wardKey('HASTEGA'), 7, clock, 30) -- (a Classic mate's own reservation, squad id 7)
for _ = 1, 20 do second(function() return not done end, function() done = true end) end
check(count(one, 570) + count(two, 570) == 0, 'a Classic Summoner is at it: they wait')

-- 2. the start of a fight
local function start(choice, hastega, set)
    all, landed, owner.lv, clock = {}, {}, {}, clock + 1000
    owner.cv = { [S.choiceVar(501)] = choice }
    local b = smn(501, owner)
    b.vars.SQUAD_HAS_SET = set or 1
    local seen, from = {}, clock
    for _ = 1, 60 do -- (Auto may switch again after S.SWAP_SECONDS)
        clock = clock + 1
        b.mp = 100
        Pets.fight(b, states[b.id], foe)
        if b.pet and seen[#seen] ~= b.pet.name then seen[#seen + 1] = b.pet.name seen.at = seen.at or clock - from end
        if hastega and #b.sent == 0 then Pets.usePact(b, b, 'HASTEGA', 5) end
        if b.pet and seen[#seen] ~= b.pet.name then seen[#seen + 1] = b.pet.name seen.at = seen.at or clock - from end
    end
    return table.concat(seen, ' '), seen.at
end
rank = { FIRE = -2, ICE = -1, WIND = -2, EARTH = -1, THUNDER = -3, WATER = -3, LIGHT = -1, DARK = -3 } -- (mob_resistances.sql: Rabbit)
local names, at = start(11, true)
check(names == 'GARUDA DIABOLOS', 'Diabolos chosen, Hastega wanted: Garuda, then Diabolos: ' .. names)
names, at = start(0, true)
check(names == 'GARUDA RAMUH', 'Auto, Hastega wanted: Garuda, then the avatar for the weakness: ' .. names)
names, at = start(11, false)
check(names == 'DIABOLOS' and at <= 1 + Pets.RULES_FIRST, 'no rule wants another: its own avatar after ' .. tostring(at) .. ' seconds')
names, at = start(11, false, 0)
check(names == 'DIABOLOS' and at == 1, 'no Rule Set: its own avatar at once')

-- 3. equal weaknesses
local has = nil
local bare = smn(503, owner)
check(S.bestFor(foe, 75, has) == 'RAMUH' and S.weakElementPact(bare, nil, foe, has) == 'THUNDER_IV', 'thunder, water and dark alike: Auto and the rule both Ramuh')
check(S.weakElementPact(bare, nil, foe, has, 'DIABOLOS') == 'NETHER_BLAST', '... Diabolos chosen: Nether Blast')
check(S.weakElementPact(bare, nil, foe, has, 'IFRIT') == 'THUNDER_IV', '... Ifrit chosen, fire less weak: the weakest element')
bare:spawnPet(xi.petId.LEVIATHAN)
check(S.weakElementPact(bare, nil, foe, has) == 'WATER_IV', '... Leviathan out: no switch')
check(S.weakElementPact(bare, nil, foe, has, 'DIABOLOS') == 'NETHER_BLAST', '... Leviathan out, Diabolos chosen: Diabolos')
for _, e in ipairs(S.WEAK_ORDER) do
    for _, f in ipairs(S.WEAK_ORDER) do
        rank = { [e] = -3, [f] = -3 }
        local pact = S.weakElementPact(smn(504, owner), nil, foe, has)
        check(pact and S.PACTS[pact][1] == S.bestFor(foe, 75, has), 'weak to ' .. e .. ' and ' .. f .. ': Auto and the rule agree')
    end
end

local order = {}
for _, n in ipairs(S.TIE_ORDER) do order[n] = true end
for _, n in ipairs(S.ORDER) do check(order[n], n .. ' is in the tie order') end
check(#S.TIE_ORDER == #S.ORDER, 'the tie order has each avatar once')

-- a rule of a New mate knows the avatar its player chose
do
    local f = assert(io.open(ROOT .. '/modules/custom/lua/gambits_member.lua', 'rb'))
    local text = f:read('*a')
    f:close()
    check(text:find('S.rulePact(bot, nil, aim, abilityId, pets.avatarHas(bot), prefs and S.AVATARS[prefs.choice] or nil)', 1, true) ~= nil, 'gambits_member.lua passes the chosen avatar')
end

print(string.format('test_smn_wards_ties: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
