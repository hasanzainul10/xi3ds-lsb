-- (Gambits-only plan, unified gambits) a bot's pet by its Rule Set, as a squad mate's: the engine's pet commands (Call,
-- Fight, Heel, Reward, Repair, Release, Maneuver) reach a bot through gambits_member.lua SQUAD_PET_REQUEST and bots_pets.lua
-- Pets.command; bots_pets.lua's own pet loop stands down while the rules decide (Pets.byRules); a Summoner bot calls the
-- avatar the squad Summoner would (squad_summoner.lua S.allowed / S.bestFor) and pays its MP. The real bots_pets.lua,
-- squad_pet_rule.lua, pets_data.lua and gambits_member.lua are loaded with stand-ins for the engine.
--   luajit test_bots_pet_rules.lua <server root>
local SERVER = assert(arg[1], 'usage: test_bots_pet_rules.lua <server root>')
package.path = SERVER .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l)
    if c then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', l, '\n')
    end
end

local clock = 100000
os.time = function()
    return clock
end

local logs = {}
print = function(s)
    logs[#logs + 1] = tostring(s)
end

dofile(SERVER .. '/scripts/globals/gambits.lua')
xi = rawget(_G, 'xi') or {}
xi.recast = { ABILITY = 1 }
xi.job = { BST = 9, DRG = 14, SMN = 15, PUP = 18, WAR = 1 }
xi.petId = { WYVERN = 48, AUTOMATON = 69, CARBUNCLE = 8, IFRIT = 10, GARUDA = 13, HARE_FAMILIAR = 22, COURIER_CARRIE = 21,
    SHEEP_FAMILIAR = 23, CRAB_FAMILIAR = 24, TIGER_FAMILIAR = 25, AMIGO_SABOTENDER = 70 }
xi.magic = { spell = { CARBUNCLE = 296, IFRIT = 288, GARUDA = 291 } }
xi.effect = { OVERLOAD = 299, FIRE_MANEUVER = 300, ICE_MANEUVER = 301, WIND_MANEUVER = 302, EARTH_MANEUVER = 303,
    THUNDER_MANEUVER = 304, WATER_MANEUVER = 305, LIGHT_MANEUVER = 306, DARK_MANEUVER = 307 }
xi.petType = { AUTOMATON = 3 }
xi.petName = { MK_IV = 1 }
xi.item = { HARLEQUIN_FRAME = 1, HARLEQUIN_HEAD = 2, VALOREDGE_FRAME = 3, VALOREDGE_HEAD = 4, ANIMATOR = 17859 }
xi.slot = { RANGED = 2, AMMO = 3 }
-- (2026-12-11, Gambits on bot bodies E) Reward is the real ability: Pet Food in the ammo slot
xi.jobAbility = xi.jobAbility or {}
xi.jobAbility.REWARD = 78
xi.job_utils = { beastmaster = { petFoodData = { [17016] = {} } } }
xi.inv = { INVENTORY = 0 }
xi.automaton = { frame = { HARLEQUIN = 32, VALOREDGE = 33 }, head = { HARLEQUIN = 1, VALOREDGE = 2 } }
local scrolls = false
xi.bots = { scrollsOn = function()
    return scrolls
end }
xi.squad = {}

local MP_COST = { [296] = 5, [288] = 7, [291] = 7 }
GetSpell = function(id)
    return { getMPCost = function()
        return MP_COST[id]
    end }
end

local recastOf = {}
GetAbility = function(id)
    return { getRecastID = function()
        return 210 + (recastOf[id] or 0)
    end }
end

local abilities = {}
BotAbility = function(id, abilityId, target)
    abilities[#abilities + 1] = { id = id, ability = abilityId, target = target }
    return true
end

BotIsBot = function(id)
    return id >= 1000
end

-- the squad Summoner's choice (its pure functions; the real file needs the whole squad)
local bestCalls = {}
local bestAvatar = nil
package.loaded['modules/custom/lua/squad_summoner'] = {
    LEVEL = { CARBUNCLE = 1, IFRIT = 10, GARUDA = 10 },
    allowed = function(name, level, has)
        local need = ({ CARBUNCLE = 1, IFRIT = 10, GARUDA = 10 })[name]
        if need == nil or level < need then
            return false
        end

        return has == nil or name == 'CARBUNCLE' or has(name)
    end,

    bestFor = function(target, level, has)
        bestCalls[#bestCalls + 1] = { target = target, level = level, has = has }
        return bestAvatar
    end,
}

-- squad_puppet.lua's shared pieces a bot reads (SQUAD_PUPPET)
SQUAD_PUPPET = {
    REPAIR_LEVEL = 15,
    REPAIR_PART = 0.35,
    OVERLOAD_CAP = 40,
    ELEMENTS = { 'fire', 'ice', 'wind', 'earth', 'thunder', 'water', 'light', 'dark' },
    PRESET_ORDER = { 'melee', 'harlequin' },
    PRESETS = {
        melee = { frame = 'valoredge', maneuvers = { 'fire', 'thunder', 'wind' } },
        harlequin = { frame = 'harlequin', maneuvers = { 'fire', 'wind', 'light' } },
    },
    FRAMES = { harlequin = { id = 32 }, valoredge = { id = 33 } },
    HEADS = { harlequin = { id = 1 }, valoredge = { id = 2 } },
    presetWanted = function(name)
        return { maneuvers = name == 'melee' and { 1, 5, 3 } or { 1, 3, 7 } }
    end,
    maneuverAbility = function(e)
        return 140 + e
    end,
}
function SQUAD_PUPPET.nextManeuver(wanted, have)
    local need = {}
    for _, e in ipairs(wanted) do
        need[e] = (need[e] or 0) + 1
        if (have[e] or 0) < need[e] then
            return e
        end
    end

    return nil
end

local function pet(t)
    local p = { hp = t.hp or 100, maxHp = 1000, target = t.target, petId = t.petId }
    function p:getHPP()
        return math.floor(self.hp * 100 / self.maxHp)
    end
    function p:getMaxHP()
        return self.maxHp
    end
    function p:addHP(n)
        self.hp = math.min(self.maxHp, self.hp + n)
    end
    function p:getTarget()
        return self.target
    end
    function p:getPetID()
        return self.petId
    end
    function p:getName()
        return 'Pet'
    end

    return p
end

local function mob(id)
    local m = { id = id, alive = true }
    function m:getID()
        return self.id
    end
    function m:isAlive()
        return self.alive
    end

    return m
end

local function bot(t)
    local b = { id = t.id or 1001, job = t.job, lvl = t.lvl or 50, vars = t.vars or {}, engine = t.engine or false, mp = t.mp or 500,
        maxMp = t.maxMp or 500, pet = t.pet, target = t.target, effects = t.effects or {}, recasts = {}, spawned = {}, attacked = {},
        retreats = 0, despawns = 0, spells = t.spells or {}, overload = t.overload or 0, charVars = { ['[Bot]Puppet'] = t.puppet or 0 },
        attach = {}, bag = {}, ranged = t.ranged or 0, subSkill = t.subSkill or 0 }
    function b:getID()
        return self.id
    end
    function b:getName()
        return 'Bot'
    end
    function b:getMainJob()
        return self.job
    end
    function b:getMainLvl()
        return self.lvl
    end
    function b:getSubJob()
        return 0
    end
    function b:getSubLvl()
        return 0
    end
    function b:isDead()
        return false
    end
    function b:getPet()
        return self.pet
    end
    function b:spawnPet(id)
        self.spawned[#self.spawned + 1] = id
        self.pet = pet({ petId = id })
    end
    function b:despawnPet()
        self.despawns = self.despawns + 1
        self.pet = nil
    end
    function b:petAttack(target)
        self.attacked[#self.attacked + 1] = target
        if self.pet then
            self.pet.target = target
        end
    end
    function b:petRetreat()
        self.retreats = self.retreats + 1
        if self.pet then
            self.pet.target = nil
        end
    end
    function b:getTarget()
        return self.target
    end
    function b:getLocalVar(k)
        return self.vars[k] or 0
    end
    function b:setLocalVar(k, v)
        self.vars[k] = v
    end
    function b:getCharVar(k)
        return self.charVars[k] or 0
    end
    function b:setCharVar(k, v)
        self.charVars[k] = v
    end
    function b:getGambitsEnabled()
        return self.engine
    end
    function b:getMP()
        return self.mp
    end
    function b:getMaxMP()
        return self.maxMp
    end
    function b:getMPP()
        return math.floor(self.mp * 100 / self.maxMp)
    end
    function b:delMP(n)
        self.mp = self.mp - n
    end
    function b:hasSpell(id)
        return self.spells[id] == true
    end
    function b:hasStatusEffect(e)
        return (self.effects[e] or 0) > 0
    end
    function b:countEffect(e)
        return self.effects[e] or 0
    end
    function b:hasRecast(_, id)
        return self.recasts[id] == true
    end
    function b:getOverloadChance()
        return self.overload
    end
    function b:getAutomatonName()
        return 'Mk'
    end
    function b:hasAttachment(id)
        return self.attach[id] == true
    end
    function b:unlockAttachment(id)
        self.attach[id] = true
    end
    function b:getAutomatonFrame()
        return 0
    end
    function b:setAutomatonFrame()
    end
    function b:getAutomatonHead()
        return 0
    end
    function b:setAutomatonHead()
    end
    function b:getWeaponSubSkillType()
        return self.subSkill
    end
    function b:hasItem(id)
        return self.bag[id] == true
    end
    function b:addItem(id)
        self.bag[id] = true
        return true
    end
    function b:equipItem(id, _, slot)
        if self.bag[id] and slot == xi.slot.RANGED then
            self.ranged = id
            self.subSkill = 10
        end
    end
    function b:getMainJobLvl()
        return self.lvl
    end
    function b:addListener(event, name, fn)
        self.listeners = self.listeners or {}
        self.listeners[event] = fn
    end
    function b:removeListener()
    end

    return b
end

local Pets = dofile(SERVER .. '/modules/custom/lua/bots_pets.lua')

-- a Beastmaster bot with Pet Food in its ammo slot (Reward), and whether Reward was used since mark
local function fed(b)
    b.getEquipID = function() return 17016 end
    b.getItems = function() return {} end
    return b
end

local function rewarded(from)
    for i = from + 1, #abilities do
        if abilities[i].ability == 78 then
            return true
        end
    end

    return false
end

package.loaded['modules/custom/lua/bots_pets'] = Pets
local petRule = dofile(SERVER .. '/modules/custom/lua/squad_pet_rule.lua')
package.loaded['modules/custom/lua/squad_pet_rule'] = petRule
local C = petRule.COMMANDS
local RULED = { SQUAD_HAS_SET = 1, SQUAD_PET_BYRULES = 1 }

local function copy(t)
    local out = {}
    for k, v in pairs(t) do
        out[k] = v
    end

    return out
end

-- 1. who decides the pet
check(not Pets.byRules(bot({ job = xi.job.BST, vars = copy(RULED) })), 'engine off: bots_pets.lua decides')
check(Pets.byRules(bot({ job = xi.job.BST, engine = true, vars = copy(RULED) })), 'BST with a set on the engine: the rules decide')
check(Pets.byRules(bot({ job = xi.job.PUP, engine = true, vars = copy(RULED) })), 'PUP with a set: the rules decide')
check(not Pets.byRules(bot({ job = xi.job.BST, engine = true, vars = { SQUAD_PET_BYRULES = 1 } })), 'no set: bots_pets.lua decides')
check(not Pets.byRules(bot({ job = xi.job.SMN, engine = true, vars = copy(RULED) })),
    'SMN with a set but no pet command: its avatar is called as before (as squad_summoner.lua petByRules)')
local smnRuled = copy(RULED)
smnRuled.SQUAD_PET_RULES = 2
check(Pets.byRules(bot({ job = xi.job.SMN, engine = true, vars = smnRuled })), 'SMN whose set holds pet commands: the rules decide')

-- 2. the old loop stands down under the rules, and runs as before without them
local enemy = mob(5001)
local b = bot({ job = xi.job.BST, engine = true, vars = copy(RULED), lvl = 30 })
Pets.fight(b, {}, enemy)
check(#b.spawned == 0 and #b.attacked == 0, 'ruled: no pet called or sent by bots_pets.lua')
b = bot({ job = xi.job.BST, lvl = 30 })
Pets.fight(b, {}, enemy)
check(#b.spawned == 1 and #b.attacked == 1, 'not ruled: the pet is called and sent as before')
do
    local bst = bot({ job = xi.job.BST, lvl = 30, pet = pet({}), target = enemy })
    local st, attempts, blocked = {}, 0, true
    function bst:petAttack(target)
        attempts = attempts + 1
        if not blocked then self.pet.target = target end
    end

    Pets.fight(bst, st, enemy)
    check(attempts == 1 and not bst.pet.target, 'a blocked petAttack returns normally without engaging')
    blocked, clock = false, clock + 1
    Pets.fight(bst, st, enemy)
    check(attempts == 2 and bst.pet.target == enemy, 'the first free turn retries instead of waiting ten seconds')
    clock = clock + 1
    Pets.fight(bst, st, enemy)
    check(attempts == 2, 'a successful order retains the ordinary resend interval')
    blocked, bst.target = true, mob(5002)
    check(not Pets.command(bst, C.FIGHT) and bst.pet.target == enemy, 'a blocked switch must not start a Gambit wait')
    blocked = false
    check(Pets.command(bst, C.FIGHT) and bst.pet.target == bst.target, 'the next Fight can switch to the requested target')
    blocked, bst.pet.target = true, nil
    check(not Pets.command(bst, C.FIGHT), 'a blocked first Fight must not count as done')
end
b = fed(bot({ job = xi.job.BST, lvl = 30, pet = pet({ hp = 300 }) }))
local mark = #abilities
Pets.fight(b, {}, enemy)
check(rewarded(mark), 'not ruled: a hurt pet is tended as before (the real Reward)')
mark = #abilities
b = bot({ job = xi.job.BST, engine = true, vars = copy(RULED), lvl = 30, pet = pet({ hp = 300 }) })
Pets.fight(b, {}, enemy)
check(b.pet.hp == 300 and not rewarded(mark), 'ruled: no tending without a Reward rule')

-- 3. Call
b = bot({ job = xi.job.BST, lvl = 30, engine = true, vars = copy(RULED) })
check(Pets.command(b, C.CALL) == true and b.spawned[1] ~= nil, 'BST Call: a jug pet for its level')
local hare = 0
for i, name in ipairs(petRule.JUGS) do
    if name == 'HARE_FAMILIAR' then
        hare = i
    end
end
b = bot({ job = xi.job.BST, lvl = 30 })
check(Pets.command(b, C.CALL + petRule.WHICH_STEP * hare) == true and b.spawned[1] == xi.petId.HARE_FAMILIAR, 'BST Call: the named jug pet')
local sabo = 0
for i, name in ipairs(petRule.JUGS) do
    if name == 'AMIGO_SABOTENDER' then
        sabo = i
    end
end
b = bot({ job = xi.job.BST, lvl = 30 })
check(Pets.command(b, C.CALL + petRule.WHICH_STEP * sabo) == false and #b.spawned == 0,
    'BST Call: a named jug pet above its level gives no pet (as a mate)')
b = bot({ job = xi.job.BST, lvl = 30, pet = pet({}) })
check(Pets.command(b, C.CALL) == false and #b.spawned == 0, 'Call with a pet out: nothing')
b = bot({ job = xi.job.DRG, lvl = 30 })
check(Pets.command(b, C.CALL) == true and b.spawned[1] == xi.petId.WYVERN, 'DRG Call: its wyvern')
b = bot({ job = xi.job.PUP, lvl = 30 })
check(Pets.command(b, C.CALL) == true and b.spawned[1] == xi.petId.AUTOMATON, 'PUP Call: its automaton')

-- 3b. a Puppetmaster gets the job quest's Animator once and wears it (the game refuses maneuvers without one)
b = bot({ job = xi.job.PUP, lvl = 30 })
Pets.command(b, C.CALL)
check(b.ranged == xi.item.ANIMATOR and b:getCharVar('[Bot]Animator') == 1, 'PUP Call: the Animator is given and worn')
b = bot({ job = xi.job.PUP, lvl = 30 })
b.charVars['[Bot]Animator'] = 1
Pets.command(b, C.CALL)
check(b.ranged == 0 and not b.bag[xi.item.ANIMATOR], 'PUP Call: a bot that had its Animator once gets no second one')
b = bot({ job = xi.job.PUP, lvl = 30 })
b.charVars['[Bot]Animator'] = 1
b.bag[xi.item.ANIMATOR] = true
Pets.command(b, C.CALL)
check(b.ranged == xi.item.ANIMATOR, 'PUP Call: its own Animator from the bag is put back on')

-- 4. a Summoner: the squad's choice, paid
bestAvatar = 'IFRIT'
b = bot({ job = xi.job.SMN, lvl = 30, target = enemy, mp = 400 })
check(Pets.command(b, C.CALL) == true and b.spawned[1] == xi.petId.IFRIT, 'SMN Call: the avatar the enemy is weakest to (S.bestFor)')
check(bestCalls[#bestCalls].target == enemy and bestCalls[#bestCalls].level == 30, 'S.bestFor asked with its enemy and level')
check(b.mp == 393, 'SMN Call: the summon MP is paid')
bestAvatar = nil
b = bot({ job = xi.job.SMN, lvl = 30, target = enemy })
check(Pets.command(b, C.CALL + petRule.WHICH_STEP * 105) == true and b.spawned[1] == xi.petId.GARUDA, 'SMN Call: the named avatar')
b = bot({ job = xi.job.SMN, lvl = 5, target = enemy })
check(Pets.command(b, C.CALL + petRule.WHICH_STEP * 105) == false and #b.spawned == 0, 'SMN Call: a named avatar above its level: none')
scrolls = true
b = bot({ job = xi.job.SMN, lvl = 30, target = enemy })
check(Pets.command(b, C.CALL + petRule.WHICH_STEP * 105) == false, 'SMN Call: spells from scrolls, no pact with Garuda: none')
b = bot({ job = xi.job.SMN, lvl = 30, target = enemy, spells = { [291] = true } })
check(Pets.command(b, C.CALL + petRule.WHICH_STEP * 105) == true, 'SMN Call: spells from scrolls, the pact won: Garuda')
scrolls = false
-- (2026-12-09) a Rule Set's Call needs only the summon's MP, as a squad Summoner's (the 50% reserve is the bot's own choice)
b = bot({ job = xi.job.SMN, lvl = 30, mp = 100, maxMp = 500 })
check(Pets.command(b, C.CALL) == true and #b.spawned == 1, 'SMN Call by a rule at 20% MP: called, as a squad Summoner')
b = bot({ job = xi.job.SMN, lvl = 30, mp = 3, maxMp = 500 })
check(Pets.command(b, C.CALL) == false and #b.spawned == 0, 'SMN Call: less MP than the summon costs: none')

-- 5. Fight, Heel, Release
b = bot({ job = xi.job.DRG, pet = pet({}), target = enemy })
check(Pets.command(b, C.FIGHT) == true and b.attacked[1] == enemy, 'Fight: the pet is sent at its enemy')
check(Pets.command(b, C.FIGHT) == false, 'Fight: already on it')
b = bot({ job = xi.job.DRG, pet = pet({}) })
check(Pets.command(b, C.FIGHT) == false, 'Fight: no enemy')
b = bot({ job = xi.job.DRG, pet = pet({ target = enemy }) })
check(Pets.command(b, C.HEEL) == true and b.retreats == 1, 'Heel: the pet comes back')
check(Pets.command(b, C.HEEL) == false, 'Heel: an idle pet: nothing')
b = bot({ job = xi.job.SMN, pet = pet({}) })
check(Pets.command(b, C.RELEASE) == true and b.despawns == 1, 'Release: the pet is sent away')
check(Pets.command(b, C.RELEASE) == false, 'Release: no pet')

-- 6. Reward, Repair
b = fed(bot({ job = xi.job.BST, lvl = 30, pet = pet({ hp = 400 }) }))
mark = #abilities
check(Pets.command(b, C.REWARD) == true and rewarded(mark), 'Reward: the pet is tended (the real ability, Pet Food in the ammo slot)')
b = bot({ job = xi.job.BST, lvl = 30, pet = pet({ hp = 400 }) })
b.getItems = function() return {} end
b.getEquipID = function() return 0 end
mark = #abilities
check(Pets.command(b, C.REWARD) == true and not rewarded(mark) and b.pet.hp > 400,
    'Reward: no Pet Food: the pet is tended as before (no Reward)')
local hpAfter = b.pet.hp
check(Pets.command(b, C.REWARD) == false and b.pet.hp == hpAfter, 'Reward: no Pet Food: the free tending waits Reward\'s 90 s before the next')
-- a crystal next to the Pet Food in the bag: only the Pet Food's level is asked (getReqLvl on a crystal crashes the map
-- server), and the Pet Food is put on for Reward
b = bot({ job = xi.job.BST, lvl = 30, pet = pet({ hp = 400 }) })
b.getEquipID = function() return 0 end
local askedCrystal, equipped = false, nil
b.getEquipID = function() return equipped or 0 end
local crystal = { getID = function() return 4096 end, getReqLvl = function() askedCrystal = true return 0 end }
local food = { getID = function() return 17016 end, getReqLvl = function() return 12 end }
b.getItems = function() return { crystal, food } end
b.equipItem = function(_, id) equipped = id end
mark = #abilities
check(Pets.command(b, C.REWARD) == true and rewarded(mark) and equipped == 17016, 'Reward: Pet Food found in a bag with a crystal')
check(not askedCrystal, 'Reward: the crystal\'s level is never asked (getReqLvl is for gear only)')
do
    local oldAbility, calls = BotAbility, 0
    -- equipItem returns no success value. A refused swap leaves the jug in Ammo.
    equipped = 17860
    b.equipItem = function() end
    mark = #abilities
    check(not Pets.command(b, C.REWARD) and not rewarded(mark), 'Reward waits if the jug stays equipped')
    check(b.pet.hp == 400 and b:getLocalVar('BOT_PET_TEND_AT') == 0, 'a pending swap gives no free heal')
    b.equipItem = function(_, id) equipped = id end
    BotAbility = function() calls = calls + 1 return false end
    check(not Pets.command(b, C.REWARD) and calls == 1 and equipped == 17016, 'a rejected Reward is still pending')
    check(b.pet.hp == 400 and b:getLocalVar('BOT_PET_TEND_AT') == 0, 'rejected packets do not grant free healing')
    BotAbility = oldAbility
    check(Pets.command(b, C.REWARD) and rewarded(mark), 'Reward retries once food and ability are available')
    local original, foods = xi.equipment, xi.job_utils.beastmaster.petFoodData
    foods[17017], equipped = {}, 17017
    xi.equipment = { getUsableEquipID = function() return equipped == 17017 and 0 or equipped end }
    check(Pets.command(b, C.REWARD) and equipped == 17016, 'after level sync, replace unusable pet food')
    xi.equipment, foods[17017] = original, nil
end
b = fed(bot({ job = xi.job.BST, lvl = 30, pet = pet({ hp = 400 }) }))
b.hasRecast = function() return true end
mark = #abilities
check(Pets.command(b, C.REWARD) == false and not rewarded(mark) and b.pet.hp == 400, 'Reward: recharging: no Reward and no free tending')
b = bot({ job = xi.job.BST, pet = pet({ hp = 1000 }) })
check(Pets.command(b, C.REWARD) == false, 'Reward: a pet at full HP: nothing')
b = bot({ job = xi.job.DRG, pet = pet({ hp = 400 }) })
check(Pets.command(b, C.REWARD) == false, 'Reward: not a Beastmaster')
b = bot({ job = xi.job.PUP, lvl = 20, pet = pet({ hp = 400 }) })
check(Pets.command(b, C.REPAIR) == true and b.pet.hp == 750, 'Repair: the squad Puppetmaster\'s share')
b = bot({ job = xi.job.PUP, lvl = 10, pet = pet({ hp = 400 }) })
check(Pets.command(b, C.REPAIR) == false, 'Repair: below level 15')

-- 7. Maneuver: the real ability, the next missing one of its frame's preset
abilities = {}
b = bot({ job = xi.job.PUP, lvl = 30, pet = pet({}), puppet = 21 })
b.effects[xi.effect.FIRE_MANEUVER] = 1
check(Pets.command(b, C.MANEUVER) == true and abilities[1].ability == 145, 'Maneuver: Valoredge melee preset, fire up: thunder next')
abilities = {}
check(Pets.command(b, C.MANEUVER + petRule.WHICH_STEP * 7) == true and abilities[1].ability == 147, 'Maneuver: the named element')
abilities = {}
b.overload = 60
check(Pets.command(b, C.MANEUVER) == false and #abilities == 0, 'Maneuver: overload chance too high')
b.overload = 0
b.effects[xi.effect.OVERLOAD] = 1
check(Pets.command(b, C.MANEUVER) == false, 'Maneuver: Overloaded')
b.effects[xi.effect.OVERLOAD] = 0
b.recasts[210] = true
check(Pets.command(b, C.MANEUVER) == false, 'Maneuver: on recast')

-- 8. the engine's request reaches it through the bot stand-in, and the answer is SQUAD_PET_DONE
local GM = dofile(SERVER .. '/modules/custom/lua/gambits_member.lua')
local handler = GM.BOT_LISTENERS.SQUAD_PET_REQUEST
check(type(handler) == 'function', 'gambits_member.lua answers SQUAD_PET_REQUEST for a bot')
b = bot({ job = xi.job.DRG, lvl = 30 })
handler(b, C.CALL)
check(b:getLocalVar('SQUAD_PET_DONE') == 1 and b.spawned[1] == xi.petId.WYVERN, 'request: done = 1 when the pet came out')
handler(b, C.CALL)
check(b:getLocalVar('SQUAD_PET_DONE') == 0, 'request: done = 0 when nothing was done')
b = bot({ job = xi.job.WAR, lvl = 30 })
handler(b, C.CALL)
check(b:getLocalVar('SQUAD_PET_DONE') == 0, 'request: a job with no pet: done = 0')

-- 9. the rule build's listener is put on a bot, not reported as unsupported
local leader = bot({ id = 1, job = xi.job.WAR })
b = bot({ id = 1002, job = xi.job.DRG })
local proxy = GM.proxy(b, leader)
logs = {}
proxy:addListener('SQUAD_PET_REQUEST', 'SQUAD_PET_REQUEST', function()
end)
check(b.listeners ~= nil and b.listeners.SQUAD_PET_REQUEST == handler, 'the build\'s pet listener becomes the bot handler')
local unsupported = false
for _, line in ipairs(logs) do
    if line:find('SQUAD_PET_REQUEST', 1, true) then
        unsupported = true
    end
end
check(not unsupported, 'no "unsupported listener" line for pet commands')

-- 10. the source: no read of the removed squad_ws.lua, no bot in squad.lua's skillchain roles
local function read(path)
    local f = assert(io.open(SERVER .. path, 'rb'))
    local s = f:read('*a')
    f:close()
    return s
end
-- (2026-12-10, #77) the old squad_ws module (skillchain roles, WS settings) only; squad_ws_pref (the preferred list) is allowed
check(not read('/modules/custom/lua/gambits_member.lua'):find("'modules/custom/lua/squad_ws'", 1, true), 'gambits_member.lua: no squad_ws.lua')
check(not read('/modules/custom/lua/bots_party.lua'):find('xi.squad.skillchainRoles', 1, true), 'bots_party.lua: no skillchain roles call')
-- (#69 removed the skillchain roles: weapon skill rules open and close skillchains, for mates and engine-run bots alike)
check(not read('/modules/custom/lua/squad.lua'):find('local function skillchainRoles', 1, true), 'squad.lua: no skillchain roles')

print = io.write
io.write(string.format('test_bots_pet_rules: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
