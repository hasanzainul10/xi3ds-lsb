-- (2026-12-18, Discord blitz "New squadmate merit abilities...") whose merits count for a squad mate's merit ability
-- (squad_ability_rules.lua A.meritHolder): a New body with the Owner Merits perk off its own, everything else its owner's.
-- No server, no database.
--   luajit test_squad_merit_holder.lua <server>/modules/custom/lua <server>/scripts/enum/job_ability.codegen.lua
local LUA, JA_ENUM = arg[1], arg[2]
assert(LUA and JA_ENUM, 'usage: test_squad_merit_holder.lua <lua folder> job_ability.codegen.lua')

local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
print = function() end

local perkOn = false
local BODY_ID = 16000020
xi = { objType = { PC = 1, TRUST = 2 }, v2 = { member = {
    heldBy = function(e) local id = type(e) == 'number' and e or e:getID() return id == BODY_ID and 21 or nil end,
    perk = function(e, name) return name == 'ownerMerits' and perkOn end,
} } }
dofile(JA_ENUM)
package.preload['modules/custom/lua/squad_ja_jobs_data'] = function() return dofile(LUA .. '/squad_ja_jobs_data.lua') end
local A = dofile(LUA .. '/squad_ability_rules.lua')
SQ_LOGIC = nil
local L = dofile(LUA .. '/sq_logic.lua')

-- merits: the owner has none, the body bought Warrior's Charge (merit 2048)
local owner = { getID = function() return 21 end, getObjType = function() return 1 end, merits = {} }
local body = { getID = function() return BODY_ID end, getObjType = function() return 1 end, merits = { [2048] = 1 },
    getMainJob = function() return 1 end, getMainLvl = function() return 75 end, getSubJob = function() return 0 end,
    getSubLvl = function() return 0 end, getMaster = function() return nil end }
local trust = { getID = function() return 900 end, getObjType = function() return 2 end }
SquadOwnerMerit = function(who, meritId) return who.merits[meritId] or 0 end

local CHARGE = xi.jobAbility.WARRIORS_CHARGE
check(CHARGE == 149, 'Warrior\'s Charge is 149')

check(A.meritHolder(owner, body) == body, 'a body, perk off: its own merits')
check(A.meritHolder(owner, { entity = body }) == body, 'the stand-in (gambits_member.lua M.proxy): its character')
check(A.meritHolder(owner, trust) == owner, 'a Classic mate (a trust): its owner\'s')
check(A.meritHolder(owner, owner) == owner, 'the player itself: its own (not a body)')
perkOn = true
check(A.meritHolder(owner, body) == owner, 'a body, perk on: its owner\'s')
perkOn = false

-- allowGambit through the stand-in: getMaster = the leader
local proxy = { entity = body, getMaster = function() return owner end }
for _, k in ipairs({ 'getMainJob', 'getMainLvl', 'getSubJob', 'getSubLvl' }) do proxy[k] = function(_) return body[k](body) end end
check(A.allowGambit(proxy, CHARGE) == true, 'allowGambit, perk off: the body\'s own Warrior\'s Charge counts')
perkOn = true
check(A.allowGambit(proxy, CHARGE) == false, 'allowGambit, perk on: the owner\'s (none) counts, as before')
perkOn = false

-- sq_logic.lua mayUse (party chat): a body has no master, its own merits count with the perk off
check(L.mayUse(body, CHARGE) == true, 'mayUse, perk off: the body\'s own merit')
perkOn = true
check(L.mayUse(body, CHARGE) == false, 'mayUse, perk on, no GetPlayerByID: needs its owner (unchanged refusal)')
GetPlayerByID = function(id) return id == 21 and owner or nil end
check(A.meritHolder(nil, body) == owner, 'a body asked directly, perk on: its owner by id')
check(L.mayUse(body, CHARGE) == false, 'mayUse, perk on: the owner\'s merits (none)')
owner.merits[2048] = 1
check(L.mayUse(body, CHARGE) == true, 'mayUse, perk on: the owner\'s merit counts')
owner.merits[2048] = nil
GetPlayerByID = nil
perkOn = false

io.write(string.format('\ntest_squad_merit_holder: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
