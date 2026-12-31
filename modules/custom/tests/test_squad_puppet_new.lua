-- The puppet setup of a New squadmate (a character): the maneuvers picked in it, nothing beside its Rule Set that uses others,
-- and !squad puppet off. And your own Puppetmaster: the maneuvers of the automaton it has on. The real squad_puppet.lua,
-- squad_recruit_kit.lua, bots_pets.lua and bots_party.lua on stand-ins for the map server.
--   luajit test_squad_puppet_new.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_puppet_new.lua <server folder>')
package.path = string.format('%s/?.lua;%s', SERVER, package.path)
local LUA = string.format('%s/modules/custom/lua', SERVER)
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

dofile(string.format('%s/scripts/globals/gambits.lua', SERVER))
xi = rawget(_G, 'xi') or {}
local ELEMENTS = { 'FIRE', 'ICE', 'WIND', 'EARTH', 'THUNDER', 'WATER', 'LIGHT', 'DARK' }
xi.job = { WAR = 1, BST = 9, DRG = 14, SMN = 15, PUP = 18 }
xi.objType = { PC = 1, TRUST = 4 }
xi.effect = { OVERLOAD = 299, REFRESH = 43, FOOD = 251 }
xi.jobAbility = {}
for i, name in ipairs(ELEMENTS) do
    xi.effect[string.format('%s_MANEUVER', name)] = 299 + i
    xi.jobAbility[string.format('%s_MANEUVER', name)] = 140 + i
end

xi.recast = { ABILITY = 1 }
xi.inv = { INVENTORY = 0 }
xi.slot = { RANGED = 2 }
xi.item = { ANIMATOR = 17859 }
xi.petId = { AUTOMATON = 69 }
xi.petType = { AUTOMATON = 3 }
xi.petName = { MK_IV = 1 }
xi.automaton = { frame = { HARLEQUIN = 32, VALOREDGE = 33, SHARPSHOT = 34, STORMWAKER = 35 },
                 head = { HARLEQUIN = 1, VALOREDGE = 2, SHARPSHOT = 3, STORMWAKER = 4, SOULSOOTHER = 5, SPIRITREAVER = 6 } }
xi.bots = {}
xi.squad = {}
xi.v2 = { party = {}, member = { settingsId = function(bot) return bot:getID() end, perk = function() return false end } }
Module = { new = function() return { addOverride = function() end } end }
for _, name in ipairs({ 'modules/module_utils', 'modules/custom/v2/party', 'modules/custom/v2/member' }) do
    package.preload[name] = function() return true end
end

package.preload['modules/custom/lua/squad_bags'] = function() return { worldOn = function() return false end } end
for _, name in ipairs({ 'squad_food', 'squad_juice', 'squad_meds', 'bots_consumables' }) do
    package.preload[string.format('modules/custom/lua/%s', name)] = function() return { enabled = false, items = {} } end
end

SQUAD_MATE_AUTOMATON = 1
function squadAllGear() return true end
function GetSquadUnlocks() return {} end
function GetAbility(id) return { getRecastID = function() return id end } end
function BotSetAttachments() return 0 end

local people, used = {}, {}
function BotIsBot(id) return id >= 1000 end
function GetPlayerByID(id) return people[id] end
function BotAbility(_, id)
    used[#used + 1] = id
    return true
end

local function character(id, job, frame, head)
    local c = { cv = {}, vars = {}, effects = {}, engaged = true }
    function c:getID() return id end
    function c:getName() return 'Lina' end
    function c:getMainJob() return job end
    function c:getMainLvl() return 75 end
    function c:getSubLvl() return 0 end
    function c:getObjType() return 1 end
    function c:isDead() return false end
    function c:isAlive() return true end
    function c:isEngaged() return self.engaged end
    function c:getCharVar(k) return self.cv[k] or 0 end
    function c:setCharVar(k, v) self.cv[k] = v end
    function c:getCharVarsWithPrefix() return {} end
    function c:getLocalVar(k) return self.vars[k] or 0 end
    function c:setLocalVar(k, v) self.vars[k] = v end
    function c:getMaxMP() return 0 end
    function c:hasStatusEffect(e) return e == xi.effect.FOOD or (self.effects[e] or 0) > 0 end
    function c:countEffect(e) return self.effects[e] or 0 end
    function c:getOverloadChance() return 0 end
    function c:hasRecast() return false end
    function c:getGambitsEnabled() return true end
    function c:getTarget() return nil end
    function c:hasAttachment() return true end
    function c:getItems() return {} end
    function c:getAutomatonName() return 'Mk' end
    function c:getAutomatonFrame() return frame end
    function c:getAutomatonHead() return head end
    function c:setAutomatonFrame() end
    function c:setAutomatonHead() end
    function c:getWeaponSubSkillType() return 10 end
    function c:getPet() return self.pet end
    function c:despawnPet() self.pet = nil end
    function c:spawnPet()
        self.pet = { isAlive = function() return true end, getAutomatonFrame = function() return frame end, getHPP = function() return 100 end }
    end
    function c:printToPlayer() end
    people[id] = c
    return c
end

dofile(string.format('%s/squad_puppet.lua', LUA))
local PU = SQUAD_PUPPET
xi.recruits = {}
dofile(string.format('%s/squad_recruit_kit.lua', LUA))
local OWNER, BODY, MATE = 4, 1001, 12
xi.recruits.mateOf = function(id) return id == BODY and MATE or nil end
xi.recruits.ownerOf = function(id) return id == BODY and OWNER or nil end
xi.recruits.mateRow = function() return { id = MATE, mjob = 18, jobs = { [18] = { level = 75 } } } end
local Pets = require('modules/custom/lua/bots_pets')
local Party = dofile(string.format('%s/bots_party.lua', LUA))
local commands = require('modules/custom/lua/squad_pet_rule').COMMANDS

-- the next three maneuvers it uses, each one staying on
local function three(who, go)
    used = {}
    who.effects = {}
    for _ = 1, 3 do
        clock = clock + 15
        go()
        local id = used[#used]
        if id ~= nil then
            who.effects[id + 159] = (who.effects[id + 159] or 0) + 1
        end
    end

    return table.concat(used, ',')
end

local owner = character(OWNER, xi.job.WAR)
owner.cv[string.format('SQUAD_PUPM_%d', MATE)] = 228 -- (ice, ice, dark, as the puppet setup saves them)
local lina = character(BODY, xi.job.PUP, 33, 2)
lina:spawnPet()
lina.vars.SQUAD_HAS_SET, lina.vars.SQUAD_PET_BYRULES = 1, 1
check(three(lina, function() Pets.command(lina, commands.MANEUVER) end) == '142,142,148', string.format('a Maneuver rule uses the three you picked (%s)', table.concat(used, ',')))

local st = {}
check(three(lina, function() Party.upkeep(lina, st, owner) end) == '', string.format('with a Rule Set that decides the pet nothing else uses maneuvers (%s)', table.concat(used, ',')))

owner.cv[string.format('SQUAD_PUPM_%d', MATE)] = 9
PU.forget(owner)
check(three(lina, function() Pets.command(lina, commands.MANEUVER) end) == '', 'maneuvers off in the setup: none')

lina.vars.SQUAD_HAS_SET, lina.vars.SQUAD_PET_BYRULES = 1, 1
owner.cv.SQUAD_PUP_OFF = 1
PU.forget(owner)
clock = clock + 15
Party.upkeep(lina, st, owner)
check(lina.pet == nil, '!squad puppet off: the automaton goes away')
Pets.command(lina, commands.CALL)
check(lina.pet == nil, '... and a Call rule brings none')
owner.cv.SQUAD_PUP_OFF = 0
PU.forget(owner)
Pets.command(lina, commands.CALL)
check(lina.pet ~= nil, '!squad puppet on: called again')

-- an invited bot player keeps its own build
local guest = character(1002, xi.job.PUP, 33, 2)
guest.cv['[Bot]Puppet'] = 22
guest:spawnPet()
check(three(guest, function() Pets.command(guest, commands.MANEUVER) end) == '141,145,143', 'an invited bot player: the ones of its frame, as before')

-- your own character with Gambits on (player_pets.lua asks Pets.nextManeuver)
local function own(frame, head)
    local you = character(5, xi.job.PUP, frame, head)
    local first = Pets.nextManeuver(you, PU, nil)
    return PU.ELEMENTS[first or 0], Pets.nextManeuver(you, PU, 7)
end

check(own(33, 2) == 'fire' and own(34, 3) == 'wind' and own(35, 6) == 'ice' and own(35, 5) == 'light', 'your own automaton: the ones of its frame and head')
local _, named = own(35, 6)
check(named == 7, 'the element a rule names comes first')

realPrint(string.format('squad_puppet_new: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
