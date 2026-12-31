-- (2026-12-14, Discord Quaiton) pet command rules on your own character (!gambits on): the real abilities, with their
-- recast, level, range and items (player_pets.lua), reached through gambits_member.lua. The real player_pets.lua,
-- squad_pet_rule.lua, gambits_member.lua and the job checks (job_utils) are loaded with stand-ins for the engine.
--   luajit test_player_pets.lua <server root>
local SERVER = assert(arg[1], 'usage: test_player_pets.lua <server root>')
package.path = SERVER .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l)
    if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', l, '\n') end
end

local clock = 100000
os.time = function() return clock end
dofile(SERVER .. '/scripts/globals/gambits.lua')
xi = rawget(_G, 'xi') or {}
xi.recast = { ABILITY = 1, MAGIC = 2 }
xi.zoneMisc = { PET = 1 }
xi.magic = { spell = { GARUDA = 291 } }
xi.msg = { channel = { SYSTEM_3 = 1 } }
xi.squad = {}
xi.jobAbility = { CALL_WYVERN = 61, FIGHT = 69, HEEL = 70, LEAVE = 71, REWARD = 78, CALL_BEAST = 85, DISMISS = 87, ASSAULT = 88, RETREAT = 89,
    RELEASE = 90, ACTIVATE = 136, REPAIR = 137, DEPLOY = 138, DEACTIVATE = 139, RETRIEVE = 140 }
local ammo, animator = nil, true
local function needsPet(p) return p:getPet() and 0 or 215, 0 end
xi.job_utils = {
    beastmaster = { checkFight = function(p) return p.refuseFight and 1 or 0 end, checkCallBeast = function() return ammo == 'jug' and 0 or 1, 0 end, checkReward = function() return ammo == 'food' and 0 or 1, 0 end },
    dragoon = { abilityCheckCallWyvern = function() return 0, 0 end },
    puppetmaster = { onAbilityCheckActivate = function() return 0, 0 end, onAbilityCheckRepair = function() return ammo == 'oil' and 0 or 1, 0 end },
}
xi.automaton = { onManeuverCheck = function(p) return animator and needsPet(p) or 71, 0 end }
GetAbility = function(id) return { getRecastID = function() return id end } end
GetSpell = function() return { getMPCost = function() return 7 end } end
BotIsBot = function(id) return id >= 1000 end
SQUAD_PUPPET = { OVERLOAD_CAP = 40, maneuverAbility = function(e) return 140 + e end }
package.loaded['modules/custom/lua/bots_pets'] = { nextManeuver = function(_, _, which) return which or 5 end }

local R = require('modules/custom/lua/squad_pet_rule')
local PP = require('modules/custom/lua/player_pets')
local C = R.COMMANDS
local GM = dofile(SERVER .. '/modules/custom/lua/gambits_member.lua')
local ids = 0
local function foe(id) return { getID = function() return id end, isAlive = function() return true end } end
local function pet(hpp, target, other)
    return
    {
        getHPP = function() return hpp end,
        getTarget = function() return target end,
        isAutomaton = function() return not other end,
    }
end
local function you(job, lvl, hasPet, target)
    ids = ids + 1
    local p = { id = ids, pet = hasPet, target = target, vars = {}, recasts = {}, used = {}, said = {}, listeners = {}, dist = 3, mp = 100, over = 0, area = true }
    function p:getID() return self.id end
    function p:getName() return 'Quaiton' end
    function p:getMainJob() return job end
    function p:getMainLvl() return lvl end
    function p:getPet() return self.pet end
    function p:getTarget() return self.target end
    function p:isDead() return false end
    function p:checkDistance() return self.dist end
    function p:canUseMisc() return self.area end
    function p:hasRecast(kind, id) return self.recasts[id] == true end
    function p:hasSpell(id) return id == 291 end
    function p:getMP() return self.mp end
    function p:getOverloadChance() return self.over end
    function p:getLocalVar(k) return self.vars[k] or 0 end
    function p:setLocalVar(k, v) self.vars[k] = v end
    function p:useJobAbility(id, t) self.used[#self.used + 1] = { id, t } end
    function p:castSpell(id) self.used[#self.used + 1] = { id } end
    function p:printToPlayer(text) self.said[#self.said + 1] = text end
    function p:addListener(e, n, fn) self.listeners[n] = fn end
    function p:removeListener(n) self.listeners[n] = nil end
    return p
end

-- the engine's request -> the ability used (or nil), through the listener the rule build puts on
local function ask(p, command)
    GM.proxy(p, p):addListener('SQUAD_PET_REQUEST', 'SQUAD_PET_REQUEST', function() error('the squad handler on a player') end)
    local n = #p.used
    clock = clock + 10
    p.listeners.SQUAD_PET_REQUEST(p, command)
    local u = #p.used > n and p.used[#p.used] or nil
    check((p:getLocalVar('SQUAD_PET_DONE') == 1) == (u ~= nil), 'the answer says whether it was used')
    return u and u[1], u and u[2]
end

local BST, DRG, SMN, PUP, WAR = 9, 14, 15, 18, 1
-- Quaiton's rules 1 and 2
local q = you(PUP, 30, nil)
check(ask(q, C.CALL) == 136, 'Call pet: Activate')
q.pet, q.target = pet(100), foe(7)
local id, at = ask(q, C.FIGHT)
check(id == 138 and at == q.target, 'Pet: fight: Deploy on your enemy')
q.pet = pet(100, foe(7))
check(ask(q, C.FIGHT) == nil, 'already on it: not again')
q.pet = pet(100, foe(8))
check(ask(q, C.FIGHT) == 138, 'on another enemy: sent over')
q.dist = 17
check(ask(q, C.FIGHT) == nil, 'too far for Deploy: waits')
check(ask(q, C.CALL) == nil, 'a pet is out: not called')
q = you(PUP, 30, nil) q.recasts[136] = true
check(ask(q, C.CALL) == nil and #q.said == 0, 'Activate on recast: waits, quietly')
check(ask(q, C.FIGHT) == nil and ask(q, C.RELEASE) == nil and ask(q, C.HEEL) == nil, 'no pet: no orders')
q = you(PUP, 30, nil)
q.listeners = {} ask(q, C.CALL) q.listeners.SQUAD_PET_REQUEST(q, C.CALL)
check(#q.used == 1 and q:getLocalVar('SQUAD_PET_DONE') == 0, 'not twice within a few seconds')
-- the rest
q = you(PUP, 30, pet(40, foe(7)))
check(ask(q, C.HEEL) == 140 and ask(q, C.RELEASE) == 139, 'Retrieve, Deactivate')
check(ask(q, C.REPAIR) == nil and ask(q, C.REPAIR) == nil and #q.said == 1, 'Repair without oil: said once')
ammo = 'oil'
check(ask(q, C.REPAIR) == 137, 'Repair with oil')

-- PUP/SMN with an avatar out. None of the automaton rules can act on it, even with oil equipped.
local other = you(PUP, 75, pet(40, foe(8), true), foe(7))
for _, command in ipairs({ C.FIGHT, C.HEEL, C.RELEASE, C.REPAIR, C.MANEUVER }) do
    check(ask(other, command) == nil, 'refuses automaton command ' .. command .. ' on a different pet')
end
check(#other.used == 0 and #other.said == 0 and other:getLocalVar('GAMBIT_PET_NEXT') == 0, 'no side effects on a different pet')

q.pet = pet(100)
check(ask(q, C.REPAIR) == nil, 'nothing to repair')
check(ask(q, C.MANEUVER) == 145 and ask(q, C.MANEUVER + R.WHICH_STEP * 7) == 147, 'maneuvers: the next one, the named one')
q.over = 60
check(ask(q, C.MANEUVER) == nil, 'overload chance too high')
q.over, animator = 0, false
check(ask(q, C.MANEUVER) == nil, 'no animator')
check(ask(you(PUP, 9, pet(40, foe(7))), C.HEEL) == nil, 'below the level of the ability')
ammo = nil
local b = you(BST, 50, nil)
check(ask(b, C.CALL) == nil and #b.said == 1, 'Call Beast without a jug: said')
ammo = 'jug'
check(ask(b, C.CALL) == 85, 'with one: Call Beast')
b.pet, b.target, ammo = pet(40), foe(7), 'food'
check(ask(b, C.FIGHT) == 69 and ask(b, C.REWARD) == 78 and ask(b, C.RELEASE) == 71, 'Fight, Reward, Leave')
-- The real useJobAbility has no return value. The engine can refuse to enter the ability state.
dofile(SERVER .. '/scripts/enum/action.lua')
local bst = you(BST, 50, pet(40), foe(7))
bst.action = xi.action.category.BASIC_ATTACK
function bst:getCurrentAction() return self.action end
function bst:useJobAbility(id, target)
    if self.accept then
        self.action = xi.action.category.JOBABILITY_FINISH
        self.used[#self.used + 1] = { id, target }
    end
end

ammo = nil
check(ask(bst, C.REWARD) == nil and bst.said[1]:find('Equip Pet Food in Ammo', 1, true), 'a player gets the equipped food requirement')
ammo = 'food'
check(ask(bst, C.REWARD) == nil and bst:getLocalVar('GAMBIT_PET_NEXT') == 0, 'a refused Reward leaves the pet timer open')
bst.accept, bst.refuseFight = true, true
check(ask(bst, C.FIGHT) == nil, 'Fight waits for a legal target')
bst.refuseFight = false
function bst:checkDistance(other) return other == self.pet and self.petDistance or 3 end
bst.petDistance = 25.1
check(ask(bst, C.FIGHT) == nil and bst:getLocalVar('GAMBIT_PET_NEXT') == 0,
    'an in-range enemy with a pet beyond the command radius does not consume Fight')
bst.action, bst.petDistance = xi.action.category.BASIC_ATTACK, 25
check(ask(bst, C.FIGHT) == 69, 'Fight enters a new ability state at the exact pet range boundary')
check(ask(bst, C.REWARD) == nil, 'a previous ability state is not a new success')
bst.action = xi.action.category.BASIC_ATTACK
check(ask(bst, C.REWARD) == 78, 'Reward retries when the player is free')
local d = you(DRG, 50, nil)
check(ask(d, C.CALL) == 61, 'Call Wyvern')
d.pet, d.target = pet(100), foe(7)
check(ask(d, C.FIGHT) == nil and ask(d, C.RELEASE) == 87, 'a wyvern takes no order to fight; Dismiss')
local s = you(SMN, 50, nil)
check(ask(s, C.CALL) == nil and #s.said == 1, 'an avatar without a name: says to name one')
check(ask(s, C.CALL + R.WHICH_STEP * 105) == 291, 'the named avatar: its spell')
s.mp = 3
check(ask(s, C.CALL + R.WHICH_STEP * 105) == nil, 'not enough MP')
check(ask(you(WAR, 50, nil), C.CALL) == nil, 'no pet job: nothing')

-- Use item / Blood Pact rules on your own character: said once, nothing said about a mate or bot
BotUseItem = nil
xi.squad.spawnRules = function(proxy) proxy:addGambit(0, {}, { ai.r.ITEM, 0, 4112 }) proxy:addGambit(0, {}, { ai.r.PACT, 0, 1 }) end
xi.mobMod = { TRUST_DISTANCE = 1 }
local function install(p)
    p.removeAllGambits, p.setTrustTPSkillSettings, p.addGambit = function() end, function() end, function() return 1 end
    p.timer = function() end
    pcall(GM.install, p, p)
    return #p.said
end
q = you(WAR, 50, nil)
check(install(q) == 2 and install(q) == 2, 'Use item and Blood Pact rules: said, once each')
local mate = you(WAR, 50, nil) mate.id = 1001
check(install(mate) == 0, 'nothing said for a bot')

io.write(string.format('test_player_pets: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)