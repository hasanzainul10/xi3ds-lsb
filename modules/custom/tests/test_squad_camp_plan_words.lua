-- The orders bar's Camp row (2026-12-16, plans: DESIGN-plan-menu.md "The owner's changes of 2026-12-16"): the chat words
-- behind Camp here, Camp: on / off, Pulling: on / off and the Puller. Only "camp on" at the plan's spot and the puller kept
-- in the plan are new, behind xi.squad.plansOn; with plans off "camp on" sets the camp where the player stands, as in
-- v0.4.29. The real squad.lua runs with stand-ins for the engine; no server, no database, nothing is written.
--   luajit test_squad_camp_plan_words.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                         <server>/scripts/enum/job_ability.lua <server>/sql
-- The stand-ins are those of test_squad_item_commands.lua: this file runs that file's set-up part and continues.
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
BotIsBot = function() return false end

local function player()
    local p = reset({})
    p.localVars = { SQUAD_PANEL_SEEN = os.time() }
    p.pos = { x = 1, y = 0, z = 2, rot = 0 }
    function p:getParty() return { self } end
    function p:getPartyWithTrusts() return { self } end
    function p:getPos() return self.pos end
    function p:getLocalVar(k) return self.localVars[k] or 0 end
    function p:setLocalVar(k, v) self.localVars[k] = v end
    return p
end

local function lastSaid(p, text)
    for i = #p.printed, 1, -1 do
        if has(p.printed[i], text) then
            return true
        end
    end

    return false
end

-- ================================================================= plans off: the release's words
section('plans off: the words are those of v0.4.29')
do
    rawset(xi, 'alliance', {}) -- (nothing of alliances: the stand-in xi would make a table of zeros when it is asked)
    local p = player()
    check(xi.squad.plansOn(p) == false, 'plans are off in this stand-in')
    run(p, 'camp', 'on')
    local c = camps[p:getID()]
    check(c ~= nil and c.x == 1 and c.z == 2 and c.paused == true and lastSaid(p, 'Camp set here.'), 'camp on without plans: the camp is set where you stand, as before')
    run(p, 'camp', 'start')
    check(camps[p:getID()].paused == false and lastSaid(p, 'Pulling starts.'), 'camp start: Pulling on')
    run(p, 'camp', 'pause')
    check(camps[p:getID()].paused == true and lastSaid(p, 'Pulls paused'), 'camp pause: Pulling off')
    run(p, 'pull', 'me')
    check(camps[p:getID()].puller == 0 and lastSaid(p, 'You pull.'), 'pull me: the Puller is you')
    p.pos = { x = 9, y = 0, z = 9, rot = 0 }
    run(p, 'camp', 'move')
    check(camps[p:getID()].x == 9 and lastSaid(p, 'Camp moved here.'), 'camp move: Camp here while a camp is on')
    run(p, 'camp', 'off')
    check(camps[p:getID()] == nil and lastSaid(p, 'Camp lifted.'), 'camp off: Camp: off')
    check(SQUAD_CAMPX.line(p) == 'squadpanel:campst|0|0|off|0|0|0', 'the state line says no camp')

    -- (review finding 8) a player without plans who has an alliance record: !squad pull <bot> makes a camp and leaves the
    -- plan's marks alone
    local placed = 0
    rawset(xi, 'alliance', { marks = { campPlaced = function() placed = placed + 1 end } })
    local dax = { vars = {} }
    function dax:getID() return 900 end
    function dax:getName() return 'Dax' end
    BotIsBot = function(id) return id == 900 end
    function p:getParty() return { self, dax } end
    run(p, 'pull', 'dax')
    check(camps[p:getID()] ~= nil and camps[p:getID()].pullerBot == 900 and placed == 0, 'pull <bot> without plans: a camp, no camp mark written')
    run(p, 'camp', 'off')
    BotIsBot = function() return false end
    rawset(xi, 'alliance', {})
end

-- ================================================================= plans on: camp on at the plan's spot, the puller kept
section('plans on: Camp: on at the plan\'s spot, the puller in the plan')
do
    local placed, plan = 0, {}
    local spot = { x = 30, y = 0, z = 40 }
    rawset(xi, 'alliance', {
        marks = {
            get = function(_, _, name) return name == 'camp' and spot or nil end,
            campPlaced = function() placed = placed + 1 end,
        },
        plans = { working = function() return plan end, campSoon = function() end },
        record = function() return {} end,
    })
    xi.squad.plansOn = function() return true end

    local p = player()
    run(p, 'pull', 'me')
    check(plan.campPuller == 'me', 'pull me: the plan keeps the puller')
    run(p, 'camp', 'off')
    run(p, 'pull', 'nobody')
    check(plan.campPuller == 'me', 'a word that names nobody is not kept')
    run(p, 'pull', '1')
    check(plan.campPuller == 'mira', 'pull <slot>: kept by the squadmate\'s name')
    plan.campPuller = 'me'
    run(p, 'camp', 'off')

    run(p, 'camp', 'on')
    local c = camps[p:getID()]
    check(c ~= nil and c.x == 30 and c.z == 40 and c.paused == true, 'camp on: at the plan\'s spot of this area, pulling waits for Start')
    check(lastSaid(p, 'Camp on at the plan\'s spot in this area.'), 'and says so')
    check(c.puller == 0 and lastSaid(p, 'You pull.'), 'the plan\'s puller pulls again')
    check(placed == 0, 'the spot is not moved')
    run(p, 'camp', 'on')
    check(lastSaid(p, 'The camp is on already'), 'camp on with a camp: said, nothing moves')
    run(p, 'camp', 'off')
    check(camps[p:getID()] == nil, 'camp off lifts the camp')

    spot = nil
    run(p, 'camp', 'on')
    c = camps[p:getID()]
    check(c ~= nil and c.x == 1 and placed == 1 and lastSaid(p, 'No camp spot in this area yet'), 'camp on with no spot here: set where you stand, the spot kept')
    run(p, 'camp', 'off')
    rawset(xi, 'alliance', nil)
end
end
]==]

local tail = '\nio.write(string.format("\\ntest_squad_camp_plan_words: %d passed, %d failed\\n", passed, failed))\nos.exit(failed == 0 and 0 or 1)\n'
assert(load(prefix .. body .. tail, '=test_squad_camp_plan_words'))()
