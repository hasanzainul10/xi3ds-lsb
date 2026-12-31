-- (2026-12-21, Discord mark devlin / tealeah, "In Game Command for SMN Not Working") the pet jobs of New squadmates, on the real
-- bots_pets.lua and squad_summoner.lua with a stand-in for the map server that refuses a pact as ability_state.cpp does: the
-- Summoner more than 20 yalms from the target, the avatar out of the pact's reach, no line of sight, seated.
--   1  two pact rules for two avatars: no swapping back and forth where the game refuses the pact
--   2  a rule at "MP >= 60 %": the summon takes the MP below it; the pact goes all the same, once
--   3  resting in a fight: the avatar goes home first, a Call rule does not bring it back (bots.lua fightPause)
--   4  "release": away for a minute; naming an avatar ends it
--   5  every pet job: "stop" stops the pet too; no pet where the game takes none (a town)
--   6  resting between fights at any MP below full (rest 100): a pact rule stands it up, the pact goes, then it sits again; a
--      rule that cannot act leaves it seated (the real turn of bots.lua)
--   7  an area pact for the party (Hastega) asked for another member: used on the Summoner itself, the only target the game takes
--   luajit test_bots_pets_1221.lua <server root>
local ROOT = assert(arg[1], 'usage: test_bots_pets_1221.lua <server root>')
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
xi.effect.LEAVEGAME = 1
function owner:hasStatusEffect()
    return false
end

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

-- 1. the game refuses the pact
local b = withSet(newBot(15, 25)) run(b, 60, TWO)
check(b.summons == 0 and #b.pacts == 0, 'the Summoner 25 yalms off: no avatar called for a pact that cannot go: ' .. b.summons)
b.dist = 14 run(b, 4, TWO)
check(b.summons == 1 and #b.pacts == 1 and b.pacts[1] == 568, '... it steps to 14 yalms: Garuda, sent in, Claw')
b = withSet(newBot(15, 5)) run(b, 30, TWO)
check(b.summons == 1 and #b.pacts == 1, 'near: one avatar, one pact on the shared timer: ' .. b.summons .. ', ' .. #b.pacts)
b = withSet(newBot(15, 10)) b.sight = false run(b, 60, TWO)
check(#b.pacts == 0 and b.summons <= 2, 'no line of sight for a minute: no swapping (before: every few seconds): ' .. b.summons)
b.sight = true run(b, 45, TWO)
check(#b.pacts >= 1, '... and the pact goes once it sees the target')
b = withSet(newBot(15, 5)) b.anim = 33 run(b, 5, TWO)
check(b.anim == 0 and b.summons == 1 and #b.pacts == 1, 'seated, and its rule may act: up, one avatar, one pact')
b = withSet(newBot(15, 25)) b.anim = 33 run(b, 20, TWO)
check(b.anim == 33 and b.summons == 0, 'seated and too far for the pact: it stays seated')
b = newBot(15, 5) b.anim, b.mp = 33, 26 run(b, 20, { { pact = 'CLAW' } })
check(b.anim == 33 and b.summons == 0, 'seated, too little MP for the summon and the pact: it stays seated')
b = withSet(newBot(15, 5)) b.anim, b.recast = 33, clock + 40 run(b, 20, TWO)
check(b.anim == 33 and b.summons == 0, 'seated, the pact not ready: it stays seated')
b = newBot(15, 5) b.anim, b.pets = 33, false run(b, 20, { { pact = 'CLAW' } })
check(b.anim == 33 and b.summons == 0, 'seated in a town: it stays seated')
b.pets = true
check(Pets.swapTo(b, 'GARUDA', true) == false and b.anim == 33, 'no pact asks for it: a seated one calls nothing and stays seated')

-- 2. the rule stops asking after the summon
b = withSet(newBot(15, 10)) b.stable, b.mp = false, 62 run(b, 5, { { pact = 'CLAW', mp = 60 } })
check(b.summons == 1 and #b.pacts == 1, 'MP 62 %, rule at 60 %: called, and its pact went: ' .. b.summons .. ', ' .. #b.pacts)
run(b, 20, { { pact = 'CLAW', mp = 60 } })
check(b.pet == nil and b.summons == 1, '... then it goes home (avatar None), and is not called again')
b = withSet(newBot(15, 10)) b.stable, b.mp = false, 62 run(b, 1, { { pact = 'CLAW', mp = 60 } })
check(b.vars.BOT_PACT_WAIT == 568, 'its pact waits')
foe.alive = false run(b, 2, nil, false) foe.alive = true
check(b.vars.BOT_PACT_WAIT == 0 and #b.pacts == 0, '... the enemy is gone: the pact is dropped')
-- (normal attacks off: sent in for the reach, back after it)
owner.cv[S.settingsVar(16000020)], owner.cv[S.choiceVar(16000020)] = S.packSettings({ engage = false }), 5
b = withSet(newBot(15, 12)) run(b, 6, { { pact = 'CLAW' } })
check(#b.pacts == 1 and b.pet.target == foe, 'normal attacks off: the avatar is sent in for Claw')
run(b, 12)
check(b.retreats == 1 and b.pet.target == nil, '... and comes back after it')
owner.cv = {}

-- 7. an area pact for the party
owner.cv = { [S.choiceVar(16000020)] = S.NONE }
local mate = { getID = function() return 55 end, isAlive = function() return true end, getZoneID = function() return 1 end, getHitboxSize = function() return 0.5 end }
b = withSet(newBot(15, 10))
for _ = 1, 5 do clock = clock + 1 Pets.usePact(b, mate, 'HASTEGA', 1) Pets.fight(b, states[b.id], foe) end
check(#b.pacts == 1 and b.pacts[1] == 570 and b.summons == 1, 'Hastega for a member without Haste: it goes: ' .. #b.pacts)
b = withSet(newBot(15, 10))
clock = clock + 1 Pets.usePact(b, mate, 'HASTEGA', 1) run(b, 5)
check(#b.pacts == 1 and b.pacts[1] == 570, '... also when its rule stops asking after the summon')
owner.cv = {}

-- 3. resting in a fight
do
    local f = assert(io.open(ROOT .. '/modules/custom/lua/bots.lua', 'rb'))
    local text = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local from = assert(text:find('xi.bots.REST_FIGHT = ', 1, true))
    local _, to = text:find('\nend\n', assert(text:find('xi.bots.fightPause = function', from, true)), true)
    assert(loadstring(text:sub(from, to)))()
    package.loaded['modules/custom/lua/bots_pets'] = Pets
    xi.v2.party = { alliancesOn = function() return false end }
    xi.bots.isCasting = function() return false end
    BotFoesOn, BotIsMoving, BotStop = function() return 0 end, function() return false end, function() end
    BotAttackOff = function() end
    local r = newBot(15, 10)
    function r:isEngaged() return false end
    function r:getHP() return 100 end
    function owner:getPos() return { x = 0, y = 0, z = 0 } end
    r.vars.SQUAD_RESTFIGHT, r.mp = 30, 20
    r:spawnPet(13)
    states[r.id].petFightAt = clock
    check(xi.bots.fightPause(r, states[r.id], owner, foe) == true and r.anim == 33 and r.pet == nil, 'Rest in fights: it sits, its avatar went home')
    local calls = require('modules/custom/lua/squad_pet_rule').COMMANDS
    check(Pets.command(r, calls.CALL) == false and r.pet == nil, '... a Call rule does not bring it back while it rests')
    -- (a "Wake to act" pact while it rests in the fight: up, the pact, the avatar home, down again)
    r.mp, r.despawns = 40, 0
    owner.cv[S.choiceVar(r.id)] = S.NONE
    r.vars.SQUAD_RESTFIGHT = 60
    Pets.usePact(r, foe, 'CLAW', 1)
    check(r.anim == 0 and r.pet ~= nil, 'a pact that may wake it: up, its avatar called')
    for _ = 1, 4 do clock = clock + 1 xi.bots.fightPause(r, states[r.id], owner, foe) end
    check(#r.pacts == 1 and r.anim == 0, '... the pact goes, though its rules do not ask again, and it does not sit down before that')
    for _ = 1, 14 do clock = clock + 1 xi.bots.fightPause(r, states[r.id], owner, foe) end
    check(r.anim == 33 and r.pet == nil and #r.pacts == 1, '... then the avatar goes home and it rests on')
    owner.cv = {}
    states[r.id].restFight, r.anim, r.mp = nil, 0, 100
    check(Pets.command(r, calls.CALL) == true and r.pet ~= nil, '... up again it does')
end

-- 4. "release"
b = newBot(15, 5) b:spawnPet(13)
check(Pets.orderRelease(b, states[b.id]) == true and b.pet == nil, 'release: the avatar goes home')
b.stable = true run(b, S.RELEASE_SECONDS - 2, TWO)
check(b.pet == nil and b.summons == 1, '... and none comes for a minute, not for a rule either')
run(b, 4)
check(b.pet ~= nil, '... then as before')
Pets.orderRelease(b, states[b.id])
check(Pets.orderAvatar(b, 5) == true and b.pet ~= nil and b.pet.name == 'GARUDA', 'an avatar named after "release" comes at once')
check(Pets.orderRelease(newBot(15), {}) == false and Pets.orderRelease(newBot(9), {}) == false, 'no avatar out, or no Summoner: nothing to release')

-- 5. every pet job
for name, job in pairs({ BST = 9, DRG = 14, SMN = 15, PUP = 18 }) do
    b = newBot(job) b:spawnPet(13) b.pet.target = foe
    states[b.id].petTarget = 777
    check(Pets.heel(b, states[b.id]) == true and b.pet.target == nil and states[b.id].petTarget == nil, name .. ', "stop": its pet stops too')
    check(Pets.heel(b, states[b.id]) == false and b.retreats == 1, name .. ': one that does not fight is left alone')
end
check(Pets.heel(newBot(1), {}) == false, 'WAR: no pet, nothing')
for name, job in pairs({ DRG = 14, SMN = 15 }) do
    b = newBot(job) b.pets = false
    local CALL = require('modules/custom/lua/squad_pet_rule').COMMANDS.CALL
    check(Pets.command(b, CALL) == false and b.summons == 0, name .. ': no pet in a town, not by a rule either')
    b.pets = true
    check(Pets.command(b, CALL) == true and b.summons == 1, name .. ': outside it comes')
end

-- 6. resting between fights: the turn of bots.lua, cut out of the file as test_bots_rest_first.lua does
do
    local f = assert(io.open(ROOT .. '/modules/custom/lua/bots.lua', 'rb'))
    local text = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local function between(from, to)
        local a = assert(text:find(from, 1, true), from)
        return text:sub(a, assert(text:find(to, a, true), to) - 1)
    end

    SquadRestRulesEngine = function() return 1 end
    assert(loadstring(between('xi.bots.REST_AGAIN = 4', 'xi.bots.fightPause = function')))()
    xi.bots.steppingIn = function() return false end
    xi.bots.REST_NEAR = 20
    xi.v2.party = { alliancesOn = function() return true end }
    xi.alliance = { calls = { planValue = function(_, _, key) return key == 'rest' and 100 or nil end, value = function() return nil end } }
    function owner:getAnimation() return 0 end
    function owner:getLocalVar() return 0 end
    BotFollow, BotMoveTo = function() end, function() end
    local turn = assert(loadstring([[
local petsMod, partyPlay, REST_STILL_S, campSpot, campStuck = ...
return function(bot, st, leader, camp, id)
]] .. between('            -- resting with you: when you /heal, or when it is low', '\n        end\n    elseif st.attacking then\n        if bot:isEngaged() then') .. '\nend'))(
        Pets, { engineDrives = function() return true end, juice = function() return false end, act = function() end }, 8,
        function() return { x = 0, y = 0, z = 0 } end, function() return false end)

    -- Earthen Ward's place is taken by Claw on the Summoner itself: a pact out of a fight, asked while nobody has it yet
    for _, start in ipairs({ { 60, 'seated at 60 % MP' }, { 100, 'standing with full MP' } }) do
        local s = newBot(15, 5)
        s.mp = start[1]
        function s:getHPP() return 100 end
        function s:getPos() return { x = 0, y = 0, z = 0 } end
        owner.cv[S.choiceVar(s.id)] = S.NONE
        local st = states[s.id]
        st.mode = 'follow'
        local asks, sits, was, down = false, 0, 0, 0
        local function seconds(n)
            for _ = 1, n do
                clock = clock + 1
                if asks and #s.pacts == 0 then Pets.usePact(s, s, 'CLAW', 1) end
                Pets.idle(s, st)
                turn(s, st, owner, nil, s.id)
                if s.anim == 33 and was ~= 33 then sits = sits + 1 end
                was, down = s.anim, down + (s.anim == 33 and 1 or 0)
                s.mp = math.min(100, s.mp + (s.anim == 33 and 1 or 0) - (s.pet and 1 or 0))
            end
        end

        seconds(12)
        check((s.anim == 33) == (start[1] < 100), 'rest 100, ' .. start[2] .. ': as it should be before')
        asks = true
        seconds(6)
        check(#s.pacts == 1 and s.summons == 1, '... its pact rule: one avatar, the pact goes: ' .. s.summons .. ', ' .. #s.pacts)
        seconds(20)
        check(s.anim == 33 and s.pet == nil and #s.pacts == 1, '... the avatar goes home and it rests')
        down = 0
        seconds(20)
        check(down == 20 or s.mp == 100, '... and stays down')
        check(sits <= 2, '... no sitting down and standing up: ' .. sits)
    end

    -- a rule that never can (no line of sight stands for any refusal): up a moment, then a long rest, not up and down
    local s = newBot(15, 5)
    s.mp, s.vars.SQUAD_X = 60, 0
    function s:getHPP() return 100 end
    function s:getPos() return { x = 0, y = 0, z = 0 } end
    s.sight = false
    local st, sits, was = states[s.id], 0, 0
    st.mode = 'follow'
    foe.getZoneID = function() return 1 end
    for _ = 1, 120 do
        clock = clock + 1
        Pets.usePact(s, foe, 'CLAW', 1)
        Pets.idle(s, st)
        turn(s, st, owner, nil, s.id)
        if s.anim == 33 and was ~= 33 then sits = sits + 1 end
        was = s.anim
        s.mp = math.min(100, s.mp + (s.anim == 33 and 1 or 0))
    end
    check(#s.pacts == 0 and s.summons <= 4 and sits <= 5, 'a pact the game refuses for two minutes: few tries: ' .. s.summons .. ', sat ' .. sits)
end

-- Raven (Bird): piercing and ice. The two Stock Summoner rules share the Rage timer.
do
    local request = require('modules/custom/lua/gambits_member').BOT_LISTENERS.SQUAD_PACT_REQUEST
    local stock = require('modules/custom/lua/squad_default_sets').sets.SMN
    xi.jobAbility.POISON_NAILS, xi.jobAbility.BLIZZARD_II, xi.jobAbility.FIRE_II = 513, 609, 545
    xi.mod = { PIERCE_SDT = 1, ICE_RES_RANK = 2, FIRE_RES_RANK = 3 }
    xi.element = { ICE = 1, FIRE = 2 }
    xi.data = { element = { dataTable = { [1] = { [6] = 2 }, [2] = { [6] = 3 } } } }
    local mods = { 2500, -3, -2 }
    function foe:getMod(m)
        return mods[m] or 0
    end

    local function fight(choice, seconds, blocked)
        local member = withSet(newBot(xi.job.SMN, 14))
        member.sight = not blocked
        function member:getMainLvl()
            return 35
        end

        function member:isEngaged()
            return true
        end

        owner.cv[S.choiceVar(member.id)] = choice
        for tick = 1, seconds do
            clock = clock + 1
            if tick % 2 == 0 then
                for index, rule in ipairs(stock.rules) do
                    local id = S.WEAK_IDS[rule.action[2]]
                    if id and rule.on and member.mp >= rule.conds[1][2] then
                        request(member, foe, id, index)
                    end
                end
            end

            Pets.fight(member, states[member.id], foe)
            member.mp = 100
        end

        return member
    end

    local member = fight(0, 180)
    local nails = xi.jobAbility.POISON_NAILS
    check(#member.pacts == 3 and member.pacts[1] == nails and member.pacts[2] == nails and member.pacts[3] == nails,
        'Stock physical rule still wins on all three Rage recasts')
    check(member.summons == 1 and member.pet and member.pet.name == 'CARBUNCLE', 'Auto keeps the active piercing avatar across recasts')
    run(member, S.PENDING_SECONDS + 1)
    check(member.pet and member.pet.name == 'SHIVA', 'Auto resumes when the physical rule stops asking')
    member = fight(0, 180, true)
    check(member.summons == 1 and #member.pacts == 0, 'no line of sight: Auto does not send away the requested avatar')
    member = fight(0, 50)
    local other = setmetatable({}, { __index = foe })
    function other:getID()
        return 778
    end

    Pets.fight(member, states[member.id], other)
    check(member.pet and member.pet.name == 'SHIVA', 'Auto can switch on a different enemy')
    member = fight(S.indexOf('SHIVA'), 50)
    check(member.pet and member.pet.name == 'SHIVA' and #member.pacts == 1, 'a fixed Shiva still comes back after the pact')
    member = fight(stock.smnSettings.avatar, 50)
    check(member.pet == nil and #member.pacts == 1, 'Stock None still releases after the pact')
end

print(string.format('test_bots_pets_1221: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
