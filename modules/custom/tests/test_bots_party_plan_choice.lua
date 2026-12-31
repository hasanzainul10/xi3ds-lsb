-- (fix 10, the owner: the plan in use is the player's working copy) "!bots gambit <Name> <num|off>" (bots_party.lua
-- P.setTemp, the Squads menu's Bots tab) chooses a Rule Set by hand for a bot of your party: like !squad ruleset, it hands the
-- choice to the plan in use (alliance_plans.lua plans.handChoice), which takes it into the bot's place while the plan's sets
-- are in force. The real bots_party.lua with stand-ins for the Rule Set module and the plans; nothing is written.
--   luajit test_bots_party_plan_choice.lua <server root>
local SERVER = assert(arg[1], 'usage: test_bots_party_plan_choice.lua <server root>')
local LUA = SERVER .. '/modules/custom/lua'
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
print = function() end

dofile(SERVER .. '/scripts/globals/gambits.lua')
xi = rawget(_G, 'xi') or {}
xi.recast = { ABILITY = 1 }
xi.magic = { spell = {} }
xi.objType = { PC = 1, MOB = 2 }
xi.effectFlag = { ERASABLE = 2 }
xi.squad = { profileFor = function() return {} end }
package.preload['modules/custom/lua/squad_jobs'] = function() return dofile(LUA .. '/squad_jobs.lua') end
local blmSet = { num = 7, id = 'user.1.7', job = 'BLM', name = 'Nukes', rules = { { action = { 'family', 'FIRE' } } } }
package.preload['modules/custom/lua/squad_rulesets'] = function()
    return {
        load = function() return { byNum = { [7] = blmSet } } end,
        jobName = function() return 'BLM' end,
        usableRules = function(set) return set.rules end,
        idHash = function(id) return #id * 1000 + 3 end,
        varName = function(id, job) return string.format('RS_%d_%d', id, job) end,
        hashVarName = function(id, job) return string.format('RSH_%d_%d', id, job) end,
    }
end
GetSpell = function() return nil end
GetAbility = function() return nil end

-- (the squad's party services: only the one P.setTemp asks for)
-- (alliances on: inPartyOf reads the alliance, xi.v2.party.alliancesOn since the alliance switch)
xi.v2 = { party = { profileFromRules = function(_, usable) return usable end, alliancesOn = function() return true end }, member = {} }
package.preload['modules/custom/v2/party'] = function() return xi.v2.party end
package.preload['modules/custom/v2/member'] = function() return xi.v2.member end
local P = dofile(LUA .. '/bots_party.lua')

local function entity(id, name)
    local e = { id = id, name = name, vars = {} }
    function e:getID() return self.id end
    function e:getName() return self.name end
    function e:getMainJob() return 4 end
    function e:getMainLvl() return 75 end
    function e:getSubJob() return 5 end
    function e:getSubLvl() return 37 end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:setCharVar(k, v) self.vars[k] = v end
    return e
end

local player, bot = entity(1, 'Zelko'), entity(21000101, 'Kelin')
local party = { player, bot }
function bot:getAlliance() return party end

local handed = {}
xi.alliance = { plans = { handChoice = function(controller, name, ref)
    handed[#handed + 1] = { controller = controller, name = name, ref = ref }
    return true
end } }

local ok, text = P.setTemp(player, bot, 7)
local one = handed[1] or {}
check(ok and #handed == 1 and one.controller == player and one.name == 'Kelin' and type(one.ref) == 'table' and one.ref.num == 7 and
    one.ref.hash == #blmSet.id * 1000 + 3 and one.ref.job == 'BLM' and one.ref.name == 'Nukes',
    string.format('!bots gambit Kelin 7: the plan in use is handed the set by reference (%s)', tostring(text)))
ok = P.setTemp(player, bot, nil)
check(ok and #handed == 2 and handed[2].ref == 'auto', '!bots gambit Kelin off: the plan in use is handed auto (back to its job rules)')
xi.alliance = nil
ok = P.setTemp(player, bot, 7)
check(ok and #handed == 2, 'without the alliance module: as before')

io.write(string.format('test_bots_party_plan_choice: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
