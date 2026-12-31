-- "Pull my target" on the orders bar's Camp row (2026-12-16, plans; the owner: "turn off auto pulling and execute pulls as
-- orders"): !squad camp pull. The camp's puller pulls the player's target once, through the camp's own pull path
-- (xi.squad.campNextPull hands it the monster, bots.lua campPullTurn runs it), with pulling paused or running, with no camp
-- (brought to where the player stands), and every refusal. Without plans "camp pull" is the release's word: it sets the camp
-- where the player stands, as in v0.4.29. The real squad.lua runs with stand-ins for the engine; nothing is written.
--   luajit test_squad_camp_pull_order.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                         <server>/scripts/enum/job_ability.lua <server>/sql
-- The stand-ins are those of test_squad_item_commands.lua: this file runs that file's set-up part and continues. It finds that
-- file through arg[0] (this file's path): a runner that does not set arg[0] (luarun.py) needs a first line arg[0] = '<path>'
-- or a starter that sets it and runs this file (dofile).
local here = (arg[0]:match('^(.*)[/\\][^/\\]*$') or '.')
local f = assert(io.open(here .. '/test_squad_item_commands.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ give\n'), 'test_squad_item_commands.lua: the first section was not found')
local prefix = base:sub(1, cut):gsub('__SQUAD_TEST = {}\n', "rawset(xi, 'squad', {})\n__SQUAD_TEST = {}\n", 1)

local body = [==[
do
local camps = H.camps
assert(type(camps) == 'table', 'squad.lua without the camp test hooks')
rawset(xi, 'objType', { PC = 1, MOB = 2, TRUST = 3 })
local bots = {}
BotIsBot = function(id) return bots[id] ~= nil end
GetPlayerByID = function(id) return bots[id] end

-- a monster: name, where, who it fights
local function monster(id, name, x, z)
    local m = { id = id, name = name, x = x, z = z, alive = true, target = nil }
    function m:getID() return self.id end
    function m:getTargID() return self.id end
    function m:getName() return self.name end
    function m:getObjType() return xi.objType.MOB end
    function m:isAlive() return self.alive end
    function m:isEngaged() return rawget(self, 'target') ~= nil end
    function m:getTarget() return rawget(self, 'target') end
    function m:getPos() return { x = self.x, y = 0, z = self.z } end
    function m:getZoneID() return 116 end
    function m:getMainLvl() return 30 end
    return m
end

-- a character of the party: a squadmate's body (card) or a bot player
local function char(id, name, card)
    local e = { id = id, name = name, hp = 100, mp = 100, alive = true, card = card }
    function e:getID() return self.id end
    function e:getName() return self.name end
    function e:getObjType() return xi.objType.PC end
    function e:getZoneID() return 116 end
    function e:isAlive() return self.alive end
    function e:getHP() return self.hp end
    function e:getMaxHP() return 100 end
    function e:getMP() return self.mp end
    function e:getMaxMP() return 100 end
    function e:getMainJob() return 3 end
    function e:getLocalVar() return 0 end
    function e:isEngaged() return false end
    bots[id] = e
    return e
end

rawset(xi, 'v2', { member = { cardOf = function(m) if m.card then return m.card, 4 end return nil end } })
local mira = char(500, 'Mira', 7)   -- (a squadmate's body: card 7 of the player)
local dax = char(501, 'Dax', nil)   -- (a bot player in the party)

local function player(target)
    local p = reset({})
    p.localVars = { SQUAD_PANEL_SEEN = os.time() }
    p.target = target
    p.members = { p, mira, dax }
    function p:getParty() return self.members end
    function p:getPartyWithTrusts() return self.members end
    function p:getAlliance() return self.members end
    function p:getPos() return { x = 0, y = 0, z = 0, rot = 0 } end
    function p:getTarget() return nil end -- (not engaged: no battle target)
    function p:getCursorTarget() return rawget(self, 'target') or nil end
    function p:getLocalVar(k) return self.localVars[k] or 0 end
    function p:setLocalVar(k, v) self.localVars[k] = v end
    function p:isEngaged() return false end
    return p
end

local function said(p, text)
    for i = #p.printed, 1, -1 do
        if has(p.printed[i], text) then
            return true
        end
    end

    return false
end

local function camp(p, paused, pullerBot)
    camps[p:getID()] = { zone = 116, x = 0, y = 0, z = 0, puller = 0, pullerBot = pullerBot, state = 'idle', pulls = 0, paused = paused }
    return camps[p:getID()]
end

-- ================================================================= plans off: the release's word
section('plans off: "camp pull" is the release\'s word')
do
    rawset(xi, 'alliance', {})
    local p = player(monster(90, 'Goblin Thug', 30, 0))
    check(xi.squad.plansOn(p) == false, 'plans are off in this stand-in')
    run(p, 'camp', 'pull')
    local c = camps[p:getID()]
    check(c ~= nil and c.order == nil and c.paused == true and said(p, 'Camp set here.'), 'camp pull without plans: the camp is set here, as in v0.4.29')
    camps[p:getID()] = nil
end

-- ================================================================= plans on
section('plans on: the ordered pull')
local plan = {}
rawset(xi, 'alliance', { plans = { working = function() return plan end, campSoon = function() end }, record = function() return {} end })
xi.squad.plansOn = function() return true end
do
    -- pulling paused: the order opens the camp for this one pull, the camp's own path takes it, then it is paused again
    local thug = monster(90, 'Goblin Thug', 30, 0)
    local p = player(thug)
    local c = camp(p, true, mira:getID())
    run(p, 'camp', 'pull')
    check(c.order ~= nil and c.paused == false and c.orderPause == true and said(p, 'Mira pulls Goblin Thug by your order and brings it to camp.'),
        'paused camp: the order is taken, the camp opens for it')
    check(xi.squad.campNextPull(p, dax, false) == nil, 'another character is not handed the ordered monster')
    local got = xi.squad.campNextPull(p, mira, false)
    check(got == thug and c.state == 'pulling' and c.targetEnt == thug and c.pulls == 1, 'the camp\'s pull path hands the puller the target')
    check(xi.squad.campNextPull(p, mira, false) == nil, 'nothing else is picked while it is out')
    run(p, 'camp', 'pull')
    check(said(p, 'A pull is under way'), 'a second order while one is out: refused in one line')
    thug.target = mira
    xi.squad.campPullEnd(p, thug)
    check(c.order == nil and c.paused == true and c.orderPause == nil and c.state == 'fighting', 'brought in: the camp is paused again and fights it')
    check(p.localVars.SQUAD_CAMP_FOCUS == thug:getID() and (p.localVars.SQUAD_ATTACK_TARGET or 0) == 0, 'what was brought is the camp\'s focus, no attack order: Join fights decides who takes it')
    check(xi.squad.campNextPull(p, mira, false) == nil, 'and nothing more is pulled while paused')
    camps[p:getID()] = nil
end

do
    -- pulling running: it is simply the next pull, whatever the waits; who would have held it is named
    local bee = monster(91, 'Bee', 20, 5)
    local p = player(bee)
    local c = camp(p, false, dax:getID())
    mira.mp = 10
    run(p, 'camp', 'pull')
    check(c.orderPause == nil and said(p, 'Dax pulls Bee by your order and brings it to camp, though Mira is at 10% MP.'),
        'running camp, a bot player pulls; the short member is named: ' .. tostring(p.printed[#p.printed]))
    check(xi.squad.campNextPull(p, dax, false) == bee, 'the next pull is the ordered one, the MP wait does not hold it')
    mira.mp = 100
    xi.squad.campPullEnd(p, nil, 5)
    check(c.order == nil and c.paused == false and said(p, 'The ordered pull was given up.'), 'given up: said, the camp runs on as before')
    camps[p:getID()] = nil
end

do
    -- no camp: the plan's puller brings it to where you stand, by a camp of this one pull
    local crab = monster(92, 'Crab', 15, 0)
    local p = player(crab)
    plan.campPuller = 'dax'
    run(p, 'camp', 'pull')
    local c = camps[p:getID()]
    check(c ~= nil and c.temp == true and c.pullerBot == dax:getID() and c.x == 0 and said(p, 'brings it to where you stand'),
        'no camp: a camp of this pull where you stand, the plan\'s puller')
    check(xi.squad.campNextPull(p, dax, false) == crab, 'the camp\'s pull path takes it')
    crab.target = dax
    xi.squad.campPullEnd(p, crab)
    check(camps[p:getID()] == nil and (p.localVars.SQUAD_ATTACK_TARGET or 0) == 0, 'brought: the camp of the pull is lifted, Join fights decides who takes it')
end

do
    -- a pull the puller never starts is dropped
    local p = player(monster(93, 'Bat', 10, 0))
    local c = camp(p, true, mira:getID())
    run(p, 'camp', 'pull')
    c.order.at = os.time() - SQUAD_CAMPX.ORDER_WAIT - 1
    c.keepAt = 0
    xi.squad.campKeep(p)
    check(c.order == nil and c.paused == true and said(p, 'The ordered pull was dropped: the puller did not go.'), 'not started in time: dropped, paused again')
    camps[p:getID()] = nil
end

-- ================================================================= refusals
section('plans on: the refusals')
do
    local p = player(nil)
    camp(p, true, mira:getID())
    run(p, 'camp', 'pull')
    check(said(p, 'Target a monster first'), 'no target')
    p.target = dax
    run(p, 'camp', 'pull')
    check(said(p, 'Target a monster first'), 'a target that is not a monster')
    local dead = monster(94, 'Dead Bee', 5, 5)
    dead.alive = false
    p.target = dead
    run(p, 'camp', 'pull')
    check(said(p, 'Dead Bee is dead'), 'a dead monster')
    local taken = monster(95, 'Taken', 5, 5)
    taken.target = { getID = function() return 999 end }
    p.target = taken
    run(p, 'camp', 'pull')
    check(said(p, 'Taken is fought by someone else'), 'a monster someone else fights')
    taken.target = mira
    run(p, 'camp', 'pull')
    check(said(p, 'Taken is fighting your party already'), 'a monster on the party already')
    local far = monster(96, 'Far', 400, 0)
    p.target = far
    run(p, 'camp', 'pull')
    check(said(p, 'Far is 400 yalms from camp, past the pull range'), 'past the pull range')
    SquadPathLength = function() return -1 end
    p.target = monster(97, 'Below', 20, 0)
    run(p, 'camp', 'pull')
    check(said(p, 'There is no way on foot to Below from camp'), 'no way on foot (the camp\'s own path check)')
    SquadPathLength = nil
    mira.alive = false
    run(p, 'camp', 'pull')
    check(said(p, 'Mira is knocked out'), 'the puller is down')
    mira.alive = true
    camps[p:getID()].pullerBot = nil
    run(p, 'camp', 'pull')
    check(said(p, 'You are the puller, so there is nobody to send'), '"you pull": nobody to send')
    camps[p:getID()] = nil
    plan.campPuller = 'zed'
    run(p, 'camp', 'pull')
    check(said(p, 'zed is not out: call it first'), 'no camp, the plan\'s puller is not out')
    plan.campPuller = nil
    run(p, 'camp', 'pull')
    check(said(p, 'You are the puller') and camps[p:getID()] == nil, 'no camp and no puller: refused, no camp made')

    section('(review) the player\'s own word during an ordered pull is the last')
    local thug = monster(95, 'Orc', 30, 0)
    p = player(thug)
    local c = camp(p, true, mira:getID())
    run(p, 'camp', 'pull')
    xi.squad.campNextPull(p, mira, false)
    run(p, 'camp', 'resume')
    thug.target = mira
    xi.squad.campPullEnd(p, thug)
    check(c.paused == false, 'resumed during the pull of a paused camp: it stays resumed when the monster is brought in')
    camps[p:getID()] = nil
    local crab2 = monster(96, 'Crab2', 15, 0)
    local p2 = player(crab2)
    plan.campPuller = 'dax'
    run(p2, 'camp', 'pull')
    run(p2, 'camp', 'move')
    xi.squad.campNextPull(p2, dax, false)
    crab2.target = dax
    xi.squad.campPullEnd(p2, crab2)
    check(camps[p2:getID()] ~= nil, 'the camp of an ordered pull moved by the player: a real camp, kept after the pull')
    camps[p2:getID()] = nil
    -- (round 4) asking, switching options and "pull off" do not make it a camp the player chose
    package.loaded['modules/custom/lua/squad_camp_prio'] = dofile(LUA .. '/squad_camp_prio.lua')
    -- ((2026-12-16, review) nor does a pull word that is refused or names nobody to send: your own name)
    for _, words in ipairs({ { 'pull', 'off' }, { 'camp', 'page' }, { 'camp', 'priority' }, { 'camp', 'range' }, { 'pull', '@you' } }) do
        local crab3 = monster(97, 'Crab3', 15, 0)
        local p3 = player(crab3)
        run(p3, 'camp', 'pull')
        run(p3, words[1], words[2] == '@you' and p3:getName() or words[2])
        xi.squad.campNextPull(p3, dax, false)
        crab3.target = dax
        xi.squad.campPullEnd(p3, crab3)
        check(camps[p3:getID()] == nil, string.format('!squad %s %s during the pull: the pull\'s camp is lifted after it', words[1], words[2]))
        camps[p3:getID()] = nil
    end

    plan.campPuller = nil
end
end
]==]

local tail = '\nio.write(string.format("\\ntest_squad_camp_pull_order: %d passed, %d failed\\n", passed, failed))\nos.exit(failed == 0 and 0 or 1)\n'
assert(load(prefix .. body .. tail, '=test_squad_camp_pull_order'))()
