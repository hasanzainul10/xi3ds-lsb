package.path = './?.lua;' .. package.path
local overrides = {}
Module = { new = function() return { addOverride = function(self, name, fn) overrides[name] = fn end } end }
package.loaded['modules/module_utils'] = true
xi = { job = setmetatable({}, { __index = function(t,k) local v = ({WAR=1,MNK=2,WHM=3,BLM=4,RDM=5,THF=6,PLD=7,DRK=8,BST=9,BRD=10,RNG=11,SAM=12,NIN=13,DRG=14,SMN=15,DNC=19})[k] return v end }),
  objType = { TRUST = 99 }, questLog = { OUTLANDS = 5 }, quest = { id = { outlands = { FORGE_YOUR_DESTINY = 1 } } }, petId = { WYVERN = 48 },
  settings = { main = { AF1_QUEST_LEVEL = 40 } }, module = { modifyInteractionEntry = function() error('not loaded') end }, questStatus = { QUEST_AVAILABLE = 0 }, zone = { PORT_BASTOK = 236 } }
InteractionGlobal = { lookup = { removeContainer = function() end, addContainer = function() end } }
-- the real quest shape: no job in the check, the job in Oggbi's trigger
local started = 0
local quest = { sections = { { check = function(player, status) return status == 0 end,
  [236] = { ['Oggbi'] = { onTrigger = function(player, npc)
      if player:getMainJob() == xi.job.MNK and player:getMainLvl() >= xi.settings.main.AF1_QUEST_LEVEL then return 'event231' end end },
    onEventFinish = { [231] = function(player) started = started + 1 end } } } } }
package.loaded['scripts/quests/bastok/MNK_AF1_Ghosts_of_the_Past'] = quest
local m = dofile('modules/custom/lua/af_party.lua')
super = function() end
xi.afParty.wrapAll('test: ')
local function char(id, job, lvl, typ, party) local c = { id = id }
  function c:getID() return id end function c:getMainJob() return job end function c:getSubJob() return 0 end function c:getMainLvl() return lvl end
  function c:getObjType() return typ end function c:getPartyWithTrusts() return party end function c:hasCompletedQuest() return false end function c:getPet() return nil end
  return c end
local pass, fail = 0, 0
local function check(ok, what) if ok then pass = pass + 1 else fail = fail + 1 print('FAIL: ' .. what) end end
local trig = quest.sections[1][236].Oggbi.onTrigger
local party = {}
local me = char(1, 4, 75, 1, party); local mnk = char(2, 2, 75, 99, party); local whm = char(3, 3, 75, 99, party)
party[1] = me
check(trig(me, {}) == nil, 'BLM alone: no quest')
party[2] = whm
check(trig(me, {}) == nil, 'BLM with a WHM mate: no quest')
party[3] = mnk
check(trig(me, {}) == 'event231', 'BLM 75 with a MNK mate out: Oggbi starts the quest')
local low = char(4, 4, 30, 1, { }) ; local p2 = { low, mnk } ; low.getPartyWithTrusts = function() return p2 end
check(trig(low, {}) == nil, 'level 30 with a MNK mate: the level rule is still yours')
local own = char(5, 2, 40, 1, {}) ; own.getPartyWithTrusts = function() return { own } end
check(trig(own, {}) == 'event231', 'a real MNK 40: as before')
print(string.format('%d passed, %d failed', pass, fail))
