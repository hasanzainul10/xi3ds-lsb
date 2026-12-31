-- Squad Summoners, Classic (squad_summoner.lua) and New (bots_pets.lua, gambits_member.lua), on stand-ins for the map server:
--   * a Rule Set's Blood Pacts change avatars as often as the Blood Pact timers allow, without swapping back and forth
--   * Astral Flow is followed by the Astral Flow pact, also with no avatar out
--   * an avatar named in party chat is an order: the saved choice stays
--   luajit test_squad_summoner_pacts.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_summoner_pacts.lua <server folder>')
package.path = string.format('%s/?.lua;%s', SERVER, package.path)
local passed, failed = 0, 0
local realPrint = print
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        realPrint(string.format('FAIL: %s', label))
    end
end

print = function() end

local clock = 100000
os.time = function()
    return clock
end

local ASTRAL_FLOW = 55
xi = {
    job        = { WAR = 1, BST = 9, DRG = 14, SMN = 15, PUP = 18 },
    petId      = { CARBUNCLE = 8, FENRIR = 9, IFRIT = 10, TITAN = 11, LEVIATHAN = 12, GARUDA = 13, SHIVA = 14, RAMUH = 15 },
    magic      = { spell = { CARBUNCLE = 296, FENRIR = 297, IFRIT = 298, TITAN = 299, LEVIATHAN = 300, GARUDA = 301, SHIVA = 302, RAMUH = 303 } },
    jobAbility = { HEALING_RUBY = 513, PUNCH = 520, HASTEGA = 573, AERIAL_ARMOR = 571,
                   SEARING_LIGHT = 701, INFERNO = 702, EARTHEN_FURY = 703, TIDAL_WAVE = 704, AERIAL_BLAST = 705, DIAMOND_DUST = 706,
                   JUDGMENT_BOLT = 707, HOWLING_MOON = 708 },
    recast     = { ABILITY = 1 },
    effect     = { ASTRAL_FLOW = ASTRAL_FLOW, HASTE = 33, BLINK = 36 },
    mod        = { PERPETUATION_REDUCTION = 1, REFRESH = 2, BP_DELAY = 3, BP_DELAY_II = 4 },
    animation  = { NONE = 0, HEALING = 33 },
    zoneMisc   = { PET = 1 },
    settings   = { main = {}, map = {} },
    bots       = { scrollsOn = function() return false end },
    squad      = { avatarHas = function() return nil end },
}
xi.job_utils = { summoner = {
    getBaseMPCost   = function(_, ability) return ability.id > 700 and 150 or 10 end,
    canUseBloodPact = function() return 0 end,
} }
ai = { tp = { ASAP = 0 }, s = { HIGHEST = 0 } }

local players, sent, spawned = {}, {}, {}
local refuse = false
function GetPlayerByID(id) return players[id] end
function BotIsBot(id) return id >= 16000000 end
function GetAbility(id) return { id = id, getRecastID = function() return id == 520 and 173 or 174 end, getRecast = function() return 60 end } end
function GetSpell() return { getMPCost = function() return 7 end, getLevel = function() return 1 end } end
function SquadHasPet(mob) return mob.pet ~= nil end
function SquadPetAttack() end
function SquadSmnEngine() end
package.preload['modules/custom/lua/squad_spell_jobs_data'] = function() return {} end

local function nameOf(petId)
    for name, id in pairs(xi.petId) do
        if id == petId then
            return name
        end
    end
end

local function being(id)
    local b = { id = id, vars = {}, cv = {}, mp = 1000, engaged = true, effects = {}, recasts = {}, said = {} }
    function b:getID() return id end
    function b:getName() return 'Lina' end
    function b:getPacketName() return 'Lina' end
    function b:getMainJob() return xi.job.SMN end
    function b:getMainLvl() return 75 end
    function b:getLocalVar(k) return self.vars[k] or 0 end
    function b:setLocalVar(k, v) self.vars[k] = v end
    function b:getCharVar(k) return self.cv[k] or 0 end
    function b:setCharVar(k, v) self.cv[k] = v end
    function b:getMP() return self.mp end
    function b:getMaxMP() return 1000 end
    function b:getMPP() return self.mp / 10 end
    function b:delMP(n) self.mp = self.mp - n end
    function b:getHP() return 1000 end
    function b:getHPP() return 100 end
    function b:getMod() return 0 end
    function b:isEngaged() return self.engaged end
    function b:isAlive() return true end
    function b:isDead() return false end
    function b:isMob() return false end
    function b:getAnimation() return 0 end
    function b:canUseMisc() return true end
    function b:hasStatusEffect(e) return self.effects[e] == true end
    function b:hasRecast(_, recast) return (self.recasts[recast] or 0) > clock end
    function b:getGambitsEnabled() return true end
    function b:getPartyWithTrusts() return {} end
    function b:printToPlayer(text) self.said[#self.said + 1] = text end
    function b:getMaster() return self.master end
    function b:getPet() return self.pet end
    function b:petAttack() end
    function b:despawnPet() self.pet = nil end
    function b:spawnPet(petId)
        spawned[#spawned + 1] = nameOf(petId)
        local pet = { getID = function() return 9 end, isAlive = function() return true end, getPetID = function() return petId end,
                      getName = function() return nameOf(petId) end, getCurrentAction = function() return 16 end,
                      checkDistance = function() return 0 end, getHPP = function() return 100 end }
        pet.usePetAbility = function(_, abilityId) sent[#sent + 1] = abilityId end
        self.pet = pet
    end
    return b
end

function SquadSpawnPet(mob, petId)
    mob:spawnPet(petId)
    return true
end

local function out(who)
    return who.pet and who.pet:getName() or 'none'
end

-- the pact of a bot goes off at once: its timer runs, the Astral Flow pact takes all MP
function BotAbility(id, abilityId)
    if refuse then
        return true -- (asked for, but the game refuses it)
    end

    sent[#sent + 1] = abilityId
    players[id].recasts[GetAbility(abilityId):getRecastID()] = clock + 60
    if abilityId > 700 then
        players[id].mp = 0
    end

    return true
end

local S = require('modules/custom/lua/squad_summoner')
local Pets = require('modules/custom/lua/bots_pets')
local Member = require('modules/custom/lua/gambits_member')
xi.v2 = { member = { settingsId = function() return 7 end } }

local enemy = { getID = function() return 777 end, getName = function() return 'Crab' end, isAlive = function() return true end, isMob = function() return true end,
                getMod = function() return 0 end }
local you = being(4)
players[4] = you

-- ---------------------------------------------------------------- Classic
local nextId = 100
local function classic(choice)
    nextId = nextId + 1
    local mate = being(nextId)
    mate.master = you
    mate.vars.SQUAD_ID = 7
    mate.vars.SQUAD_PACT_RULES = 2
    mate.vars.SQUAD_HAS_SET = 1
    you.cv[S.choiceVar(7)] = choice
    sent, spawned = {}, {}
    return mate
end

local function tick(mate, seconds)
    for _ = 1, seconds do
        clock = clock + 1
        S.combatTick(mate, you, enemy, clock, nil, nil)
        local pact = S.state[mate.id] and S.state[mate.id].sent
        if pact then
            S.onPactDone(mate, pact.id, clock)
            if pact.id > 700 then
                mate.mp = 0
            end
        end
    end
end

local mate = classic(S.NONE)
check(S.requestFromEngine(mate, you, xi.jobAbility.HASTEGA, 1), 'Classic: a Hastega rule is taken on')
tick(mate, 2)
check(sent[1] == xi.jobAbility.HASTEGA, 'Classic: Garuda comes and uses it')
check(S.requestFromEngine(mate, enemy, xi.jobAbility.PUNCH, 2), 'Classic: right after it a Punch rule may have Ifrit (Rage has its own timer)')
tick(mate, 2)
check(sent[2] == xi.jobAbility.PUNCH, 'Classic: ... and Ifrit uses it')
check(not S.requestFromEngine(mate, you, xi.jobAbility.HASTEGA, 1), 'Classic: no second Hastega before the Ward timer is ready')

mate = classic(S.NONE)
tick(mate, 5)
check(out(mate) == 'none', 'Classic: with avatar None nothing is called by itself')
mate.effects[ASTRAL_FLOW] = true
tick(mate, 3)
check(sent[1] ~= nil and sent[1] > 700, 'Classic: Astral Flow with no avatar out: one is called and uses its Astral Flow pact')
tick(mate, 30)
check(#sent == 1, 'Classic: ... once')

mate = classic(6) -- (Shiva)
S.state = {}
tick(mate, 1)
check(out(mate) == 'SHIVA', 'Classic: the saved choice is Shiva')
check(S.chat(you, { mate }, false, true, { 'garuda' }, nil) and out(mate) == 'GARUDA', 'Classic: "Lina Garuda" brings Garuda')
check(you.cv[S.choiceVar(7)] == 6, 'Classic: ... and Shiva stays the saved choice')
tick(mate, 60)
check(out(mate) == 'GARUDA', 'Classic: ... Garuda stays while the order holds')
tick(mate, S.MANUAL_SECONDS)
check(out(mate) == 'SHIVA', 'Classic: ... then Shiva comes back')
S.chat(you, { mate }, false, true, { 'garuda' }, nil)
S.chat(you, { mate }, false, true, { 'auto' }, nil)
tick(mate, 2)
check(out(mate) == 'SHIVA' and you.cv[S.choiceVar(7)] == 6, 'Classic: "Lina auto" ends the order')
S.command(you, { { id = 7, name = 'Lina', mjob = xi.job.SMN } }, 'lina', 'garuda', { [7] = mate }, nil)
check(you.cv[S.choiceVar(7)] == 5, 'Classic: !squad avatar is the setting and still saves')

-- A failed chat order must not let the next rule undo a Classic mate's release.
do
    local low = classic(S.indexOf('CARBUNCLE'))
    local level = 9
    function low:getMainLvl() return level end
    S.chat(you, { low }, false, true, { 'carbuncle' }, nil)
    S.chat(you, { low }, false, true, { 'release' }, nil)
    local untilTime = low.vars.SMN_RELEASED_UNTIL
    check(out(low) == 'none' and untilTime == clock + S.RELEASE_SECONDS, 'Classic: release starts its full minute')
    S.chat(you, { low }, false, true, { 'garuda' }, nil)
    check(low.vars.SMN_RELEASED_UNTIL == untilTime and low.vars.SMN_ORDER == 0,
          'Classic: refused level 9 Garuda keeps the release and leaves no override')
    check(not S.ruleCall(low, you, enemy, clock, nil, 'CARBUNCLE'), 'Classic: automatic Carbuncle still waits')
    low.mp = 0
    S.chat(you, { low }, false, true, { 'carbuncle' }, nil)
    check(low.vars.SMN_RELEASED_UNTIL == untilTime and out(low) == 'none', 'Classic: insufficient MP keeps the release')
    low.mp, level = 100, 10
    local spawn = SquadSpawnPet
    SquadSpawnPet = function() return false end
    S.chat(you, { low }, false, true, { 'garuda' }, nil)
    SquadSpawnPet = spawn
    check(low.vars.SMN_RELEASED_UNTIL == untilTime and low.mp == 100, 'Classic: failed spawn preserves release and MP')
    S.chat(you, { low }, false, true, { 'garuda' }, nil)
    check(low.vars.SMN_RELEASED_UNTIL == 0 and out(low) == 'GARUDA' and low.mp == 100 - S.summonCost('GARUDA'),
          'Classic: eligible level 10 Garuda ends release and charges once')
    check(you.cv[S.choiceVar(7)] == S.indexOf('CARBUNCLE'), 'Classic: chat leaves the saved avatar alone')
end

-- ---------------------------------------------------------------- New
local request = Member.BOT_LISTENERS.SQUAD_PACT_REQUEST
local function new(choice)
    nextId = nextId + 1
    local body = being(16000000 + nextId)
    players[body.id] = body
    body.vars.GAMBIT_LEADER = 4
    body.vars.SQUAD_HAS_SET = 1
    body.vars.SQUAD_PACT_RULES = 2
    body.getParty = function(self) return { self, you } end
    body.getZoneID = function() return 1 end
    you.getZoneID = body.getZoneID
    you.cv[S.choiceVar(7)] = choice
    sent, spawned, refuse = {}, {}, false
    return body, {}
end

-- each second the fight's own turn; every two seconds the rules, in their order
local function fight(body, st, seconds, rules)
    for i = 1, seconds do
        clock = clock + 1
        if i % 2 == 0 then
            for n, rule in ipairs(rules) do
                request(body, rule.aim, rule.pact, n)
                if body.vars.SQUAD_PACT_ACCEPTED == 1 then
                    break
                end
            end
        end

        Pets.fight(body, st, enemy)
    end
end

local hastega, punch = { aim = you, pact = xi.jobAbility.HASTEGA }, { aim = enemy, pact = xi.jobAbility.PUNCH }
-- A release order outlives a refused named avatar. A valid new order may end it.
do
    local low, state = new(0)
    function low:getMainLvl()
        return 9
    end

    local carbuncle = S.indexOf('CARBUNCLE')
    check(Pets.orderAvatar(low, carbuncle) and out(low) == 'CARBUNCLE', 'level 9 Carbuncle is available')
    check(Pets.orderRelease(low, state) and out(low) == 'none', 'release sends Carbuncle home')
    local untilTime = low.vars.SMN_RELEASED_UNTIL
    check(not Pets.orderAvatar(low, S.indexOf('GARUDA')), 'level 9 Garuda order refused')
    check(low.vars.SMN_RELEASED_UNTIL == untilTime, 'rejected Garuda order leaves release active')
    check(not Pets.swapTo(low, 'CARBUNCLE', true), 'no automatic summon after refusal')
    low.mp = 0
    check(not Pets.orderAvatar(low, carbuncle) and low.vars.SMN_RELEASED_UNTIL == untilTime, 'no MP leaves release active')
    low.mp = 100
    check(Pets.orderAvatar(low, carbuncle) and low.vars.SMN_RELEASED_UNTIL == 0, 'valid order ends the release')
    check(Pets.orderAvatar(low, carbuncle) and low.mp == 100 - S.summonCost('CARBUNCLE'), 'same order does not cost more MP')
end

local body, st = new(S.NONE)
fight(body, st, 6, { hastega })
check(sent[1] == xi.jobAbility.HASTEGA, 'New: with avatar None, Garuda stays until she has used Hastega')
fight(body, st, 14, { hastega, punch })
check(sent[2] == xi.jobAbility.PUNCH, 'New: Ifrit is called a few seconds later, not after 45')
fight(body, st, 600, { hastega, punch })
check(#sent >= 18 and #spawned <= #sent + 1, string.format('New: 10 minutes of two rules: about one of each a minute (%d pacts, %d avatars called)', #sent, #spawned))

body, st = new(S.NONE)
refuse = true
fight(body, st, 600, { hastega, punch })
check(#spawned <= 60, string.format('New: pacts the game refuses do not make it swap at every look (%d avatars called in 10 minutes)', #spawned))

body, st = new(S.NONE)
fight(body, st, 5, {})
check(out(body) == 'none' and #sent == 0, 'New: with avatar None nothing is called by itself')
body.effects[ASTRAL_FLOW] = true
fight(body, st, 5, { punch })
check(sent[1] ~= nil and sent[1] > 700, 'New: Astral Flow with no avatar out: one is called and uses its Astral Flow pact, before a Rage rule')
fight(body, st, 60, {})
check(#sent == 1, 'New: ... once')

realPrint(string.format('squad_summoner_pacts: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
