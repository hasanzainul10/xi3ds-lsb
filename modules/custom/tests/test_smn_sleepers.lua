-- (2026-12-21, the owner's DEV test: Shiva's Sleepga put an add to sleep, and a second later Shiva hit it) an avatar does not wake
-- what sleeps, on the real bots_pets.lua and squad_summoner.lua. The stand-in ends a pact as the map server does
-- (petskill_state.cpp, ai_container.h): an avatar that was fighting is sent at the pact's target and then the signal
-- WEAPONSKILL_STATE_EXIT comes; for one that was not, the signal comes first.
--   luajit test_smn_sleepers.lua <server root>
local ROOT = assert(arg[1], 'usage: test_smn_sleepers.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local clock = 100000
os.time = function() return clock end
xi = {
    job = { WAR = 1, BST = 9, DRG = 14, SMN = 15, PUP = 18 },
    petId = { CARBUNCLE = 8, FENRIR = 9, IFRIT = 10, TITAN = 11, LEVIATHAN = 12, GARUDA = 13, SHIVA = 14, RAMUH = 15, WYVERN = 48, AUTOMATON = 69 },
    magic = { spell = { CARBUNCLE = 296, FENRIR = 297, IFRIT = 298, TITAN = 299, LEVIATHAN = 300, GARUDA = 301, SHIVA = 302, RAMUH = 303 } },
    jobAbility = { SLEEPGA = 610, HASTEGA = 570, PUNCH = 520 }, mod = {},
    recast = { ABILITY = 1 }, animation = { NONE = 0, HEALING = 33 }, zoneMisc = { PET = 1 }, objType = { MOB = 2 },
    inv = { INVENTORY = 0 }, slot = { AMMO = 3 }, effect = { ASTRAL_FLOW = 55, SLEEP_I = 2, SLEEP_II = 19, LULLABY = 193 },
    settings = { main = {}, map = {} }, bots = { scrollsOn = function() return false end },
    job_utils = { summoner = { getBaseMPCost = function() return 20 end, canUseBloodPact = function() return 0 end } }, squad = { avatarHas = function() end },
}
package.preload['modules/custom/lua/squad_spell_jobs_data'] = function() return {} end

local players, bots, states, mobs = {}, {}, {}, {}
function GetPlayerByID(id) return players[id] end
function GetMobByID(id) return mobs[id] end
function BotIsBot(id) return id >= 16000000 end
function GetAbility() return { getRecastID = function() return 174 end, getRecast = function() return 60 end } end
function GetSpell() return { getMPCost = function() return 7 end, getLevel = function() return 1 end } end
function SquadHasPet(m) return m.pet ~= nil end
function SquadSmnEngine() end
function SquadPetAttack(m, t) if m.pet ~= nil and m.pet.target == nil then m.pet.target = t end end
function BotHeal(id, on) bots[id].anim = on and 33 or 0 return true end

local Pets = dofile(ROOT .. '/modules/custom/lua/bots_pets.lua')
local S = require('modules/custom/lua/squad_summoner')
xi.v2 = { member = { settingsId = function() return 7 end } }
xi.bots.state = function(id) return states[id] end

local function monster(id)
    local m = { fx = {}, alive = true, woken = 0 }
    function m:getID() return id end
    function m:getName() return 'Bunny' .. id end
    function m:isAlive() return self.alive end
    function m:isMob() return true end
    function m:getMod() return 0 end
    function m:getHitboxSize() return 0.5 end
    function m:getZoneID() return 1 end
    function m:getTarget() return self.foe end
    function m:hasStatusEffect(e) return self.fx[e] == true end
    mobs[id] = m
    return m
end

local owner = { cv = {} }
function owner:getID() return 4 end
function owner:getCharVar(k) return self.cv[k] or 0 end
function owner:setCharVar(k, v) self.cv[k] = v end
function owner:isEngaged() return true end
function owner:getLocalVar() return 0 end
function owner:printToPlayer() end
players[4] = owner

local function body(id)
    local b = { id = id, mp = 500, vars = { GAMBIT_LEADER = 4, SQUAD_ID = 7 }, anim = 0, rec = 0, retreats = 0, attacks = 0, master = owner }
    function b:getID() return self.id end
    function b:getName() return 'Mira' end
    function b:getPacketName() return 'Mira' end
    function b:getMainJob() return self.job or 15 end
    function b:getMainLvl() return 75 end
    function b:getLocalVar(k) return self.vars[k] or 0 end
    function b:setLocalVar(k, v) self.vars[k] = v end
    function b:getMP() return self.mp end
    function b:getMaxMP() return 500 end
    function b:getMPP() return 100 end
    function b:delMP() end
    function b:getMod() return 0 end
    function b:getHPP() return 100 end
    function b:isDead() return false end
    function b:isAlive() return true end
    function b:isMob() return false end
    function b:isEngaged() return true end
    function b:getZoneID() return 1 end
    function b:getHitboxSize() return 0.5 end
    function b:getAnimation() return self.anim end
    function b:canUseMisc() return true end
    function b:hasRecast() return clock < self.rec end
    function b:hasStatusEffect() return false end
    function b:getMaster() return self.master end
    function b:getParty() return { self } end
    function b:getPartyWithTrusts() return {} end
    function b:getGambitsEnabled() return true end
    function b:checkDistance() return 5 end
    function b:getPet() return self.pet end
    function b:despawnPet() self.pet = nil end
    function b:petAttack(t) self.attacks = self.attacks + 1 self.pet.target = t end
    function b:petRetreat() self.retreats = self.retreats + 1 self.pet.target = nil end
    function b:spawnPet(petId)
        local p = { listeners = {}, timers = {} }
        function p:getID() return 900 end
        function p:getName() for n, v in pairs(xi.petId) do if v == petId then return n end end end
        function p:getPetID() return petId end
        function p:isAlive() return true end
        function p:getHPP() return 100 end
        function p:getTarget() return self.target end
        function p:getCurrentAction() return self.target and 1 or 16 end
        function p:getHitboxSize() return 0.5 end
        function p:checkDistance() return 1 end
        function p:getMaster() return b end
        function p:addListener(event, name, fn) self.listeners[event .. name] = fn end
        function p:timer(_, fn) self.timers[#self.timers + 1] = fn end
        self.pet = p
    end
    bots[id], states[id] = b, {}
    return b
end

function BotAbility(id, ability, aim)
    bots[id].sent, bots[id].rec = { ability, aim }, clock + 60
    return true
end

-- the pact's action is over: hits lists what it put to sleep; then one step of the avatar, and what it swings at
local function land(b, hits)
    local pet, aim = b.pet, b.sent[2]
    for _, m in ipairs(hits) do m.fx[xi.effect.SLEEP_I] = true end
    local function signal() for _, fn in pairs(pet.listeners) do fn(pet, b.sent[1], true) end end
    local fighting = pet.target ~= nil
    if fighting then pet.target = aim signal() else signal() pet.target = aim end
    local at = fighting and pet.target or nil -- (an avatar that was fighting swings again in this very tick)
    local due = pet.timers
    pet.timers = {}
    for _, fn in ipairs(due) do fn(pet) end
    for _, m in ipairs({ at, pet.target }) do
        if m ~= nil and m.fx[xi.effect.SLEEP_I] then m.woken = m.woken + 1 end
    end
end

local function newSmn(settings)
    owner.cv = { [S.choiceVar(7)] = 6 } -- (Shiva)
    if settings then owner.cv[S.settingsVar(7)] = S.packSettings(settings) end
    local b = body(16000020)
    b:spawnPet(xi.petId.SHIVA)
    b.vars.SQUAD_HAS_SET, b.vars.SQUAD_PACT_RULES = 1, 1
    return b, states[b.id]
end

-- New: the add is the pact's target, as in the owner's fight
for _, was in ipairs({ 'fighting the add', 'fighting its own target', 'idle' }) do
    local mine, add, third = monster(777), monster(778), monster(779)
    local b, st = newSmn()
    Pets.fight(b, st, mine)
    clock = clock + 1
    b.pet.target = was == 'idle' and nil or was == 'fighting the add' and add or was ~= 'idle' and mine or nil
    check(Pets.usePact(b, add, 'SLEEPGA', 1) and b.sent[1] == 610, was .. ': Sleepga goes')
    clock = clock + 5
    st.petFightAt = clock
    land(b, { mine, add, third })
    check(add.woken == 0 and third.woken == 0, was .. ': the sleeping add is not hit: ' .. add.woken)
    check(b.pet.target == mine, was .. ': the avatar goes to the monster the group fights')
end

-- its own target slept: that one is fought on
do
    local mine = monster(777)
    local b, st = newSmn()
    Pets.fight(b, st, mine)
    clock = clock + 1
    Pets.usePact(b, mine, 'SLEEPGA', 1)
    land(b, { mine })
    check(b.pet.target == mine and b.retreats == 0, 'the target of the group slept: the avatar fights on')
end

-- an awake target of a pact: as before
do
    local mine, add = monster(777), monster(778)
    local b, st = newSmn()
    Pets.fight(b, st, mine)
    clock = clock + 1
    Pets.usePact(b, add, 'SLEEPGA', 1)
    land(b, {})
    check(b.pet.target == add, 'the add resisted: nothing changes')
end

-- normal attacks off; no fight; its own target dead
do
    local mine, add = monster(777), monster(778)
    local b, st = newSmn({ engage = false })
    Pets.fight(b, st, mine)
    clock = clock + 1
    Pets.usePact(b, add, 'SLEEPGA', 1)
    land(b, { add })
    check(b.pet.target == nil and add.woken == 0, 'normal attacks off: it comes back')
    b, st = newSmn()
    Pets.usePact(b, add, 'SLEEPGA', 1)
    land(b, { add })
    check(b.pet.target == nil and add.woken == 1 - 1, 'no fight of its own: it comes back')
    b, st = newSmn()
    Pets.fight(b, st, mine)
    clock = clock + 1
    Pets.usePact(b, add, 'SLEEPGA', 1)
    mine.alive = false
    land(b, { add })
    check(b.pet.target == nil, 'its own target died meanwhile: it comes back')
end

-- somebody else puts to sleep what the avatar is on: it leaves within a second; an awake one is left to the ten-second order
do
    local mine, add = monster(777), monster(778)
    local b, st = newSmn()
    Pets.fight(b, st, mine)
    b.pet.target = add
    clock = clock + 1
    Pets.fight(b, st, mine)
    check(b.pet.target == add, 'the add is awake: as before')
    add.fx[xi.effect.LULLABY] = true
    clock = clock + 1
    Pets.fight(b, st, mine)
    check(b.pet.target == mine, 'a Bard slept the add: the avatar leaves it at once')
    -- (sent in for the reach of a pact on a sleeper: not called back before it went)
    add.fx = { [2] = true }
    b.pet.target = add
    b.vars.BOT_PACT_WAIT, b.vars.BOT_PACT_WAIT_AT, b.vars.BOT_PACT_WAIT_FROM, b.vars.BOT_PACT_WAIT_AIM = 520, clock + 1, clock, 778
    clock = clock + 1
    st.petOrderAt = clock + 9
    Pets.fight(b, st, mine)
    check(b.pet.target == add, 'on its way for a pact on a sleeper: it goes on')
end

-- Classic: SquadPetAttack leaves an avatar that fights where it is
do
    local mine, add = monster(777), monster(778)
    local function mate(settings)
        owner.cv = { [S.choiceVar(7)] = 6 }
        if settings then owner.cv[S.settingsVar(7)] = S.packSettings(settings) end
        S.state = {}
        local m = body(100)
        m.vars.SQUAD_HAS_SET, m.vars.SQUAD_PACT_RULES = 1, 1
        m:spawnPet(xi.petId.SHIVA)
        m.pet.target = add
        clock = clock + 100
        return m
    end

    local m = mate()
    S.combatTick(m, owner, mine, clock, nil, nil)
    check(m.pet ~= nil and m.pet.target == add, 'Classic: on an awake add, as before')
    add.fx[2] = true
    m = mate()
    S.combatTick(m, owner, mine, clock, nil, nil)
    check(m.pet ~= nil and m.pet.target == mine, 'Classic: the add sleeps: to its own target')
    m = mate({ engage = false })
    S.combatTick(m, owner, mine, clock, nil, nil)
    check(m.pet ~= nil and m.pet.target == nil, 'Classic: normal attacks off: it comes back')
end

-- (2026-12-21, the owner's next test: "something went very wrong") a pact on an add with no avatar of it out: the engine asks its
-- rules every other second, and in the second between the pact was dropped (its target is neither the Summoner's own, itself nor a
-- member): the avatar went home or changed, the rule called it again, paid again, and the pact never went
do
    local function fight(choice, seconds, every, change)
        local mine, add = monster(777), monster(778)
        mine.foe, add.foe = owner, owner
        owner.cv = { [S.choiceVar(7)] = choice }
        local b = body(16000020)
        local st = states[b.id]
        b.vars.SQUAD_HAS_SET, b.vars.SQUAD_PACT_RULES = 1, 1
        local spawn, calls, sent = b.spawnPet, 0, 0
        function b:spawnPet(petId)
            calls = calls + 1
            spawn(self, petId)
            local p, from = self.pet, clock
            function p:getCurrentAction() return clock < from + 2 and 0 or self.target and 1 or 16 end -- (it is still appearing)
            function p:checkDistance() return self.target == add and 1 or 12 end
        end
        function b:delMP(n) self.mp = self.mp - n end
        local ability = BotAbility
        BotAbility = function(...) sent = sent + 1 return ability(...) end
        for i = 1, seconds do
            clock = clock + 1
            if change then change(i, mine, add, b) end
            if i % every == 1 % every and add.alive and not add.quiet then Pets.usePact(b, add, 'SLEEPGA', 2) end
            Pets.fight(b, st, mine)
        end
        BotAbility = ability
        return sent, calls, b
    end

    clock = clock + 1000
    for name, choice in pairs({ None = S.NONE, Garuda = 5, Shiva = 6 }) do
        for _, every in ipairs({ 1, 2, 3 }) do
            clock = clock + 1000
            local sent, calls, b = fight(choice, 14, every)
            check(sent == 1, string.format('avatar %s, rules every %d s: Sleepga on the add goes: %d', name, every, sent))
            check(calls <= 3, string.format('... without calling avatars over and over: %d called, %d MP left', calls, b.mp))
        end
    end

    -- the add is gone, asleep already, or fights nobody any more: the pact is dropped
    local gone = { dead = function(_, add) add.alive = false end, asleep = function(_, add) add.fx[2] = true end, ['let go'] = function(_, add) add.foe = nil end }
    for name, change in pairs(gone) do
        clock = clock + 1000
        local sent, _, b = fight(S.NONE, 12, 2, function(i, mine, add) if i == 2 then change(mine, add) add.quiet = true end end)
        check(sent == 0 and b.vars.BOT_PACT_WAIT == 0 and b.pet == nil, 'the add is ' .. name .. ': no pact, the avatar goes home')
    end
end

print(string.format('test_smn_sleepers: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
