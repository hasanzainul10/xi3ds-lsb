-- The camp's pull pick and links on the way home (2026-12-22, the owner: two Siege Bats stood close to the camp, the puller
-- took a third one a little farther out and dragged it past the two: all three came). The real squad.lua's campPick (its
-- test hook), SQUAD_CAMPX.pathLinks and SQUAD_CAMPX.pickWhyText run with stand-ins for the engine. No server, no database;
-- nothing is written.
--   luajit test_squad_camp_pull_path.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                        <server>/scripts/enum/job_ability.lua <server>/sql
-- The stand-ins are those of test_squad_item_commands.lua: this file runs that file's set-up part and continues.
local here = (arg[0]:match('^(.*)[/\\][^/\\]*$') or '.')
local f = assert(io.open(here .. '/test_squad_item_commands.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ give\n'), 'test_squad_item_commands.lua: the first section was not found')
local prefix = base:sub(1, cut)
    :gsub("for _, m in ipairs%({ 'squad_starter_gear',", "for _, m in ipairs({ 'squad_camp_prio', 'squad_regime_mobs', 'squad_starter_gear',", 1)
    :gsub('__SQUAD_TEST = {}\n', "rawset(xi, 'squad', {})\n__SQUAD_TEST = {}\n", 1)

local body = [==[
do
local camps, campPick = H.camps, H.campPick
assert(type(campPick) == 'function' and type(camps) == 'table', 'squad.lua without the campPick test hook')
SQUAD_LINK.on = true

-- a monster at (x, z), yalms from the camp at 0,0; party = nil: its link party is unknown (getParty is not a table)
local nextId = 100
local function monster(name, x, z)
    nextId = nextId + 1
    local m = { id = nextId, name = name, x = x, z = z or 0 }
    function m:getID() return self.id end
    function m:getName() return self.name end
    function m:isAlive() return true end
    function m:isEngaged() return false end
    function m:isNM() return false end
    function m:getAllegiance() return 0 end
    function m:getMainLvl() return 70 end
    function m:getPos() return { x = self.x, y = 0, z = self.z } end
    function m:getParty() return self.party end
    return setmetatable(m, { __index = function() return function() return 0 end end })
end

local function world(mobs, want, vars)
    local p = reset({})
    for k, v in pairs(vars or {}) do p.vars[k] = v end
    function p:getPartyWithTrusts() return { self } end
    function p:getPos() return { x = 0, y = 0, z = 0 } end
    local zone = { mobs = mobs }
    function zone:getMobs() return self.mobs end
    function zone:getPlayers() return { p } end
    function p:getZone() return zone end
    camps[p:getID()] = { zone = 116, x = 0, y = 0, z = 0, puller = 8, state = 'idle', pulls = 0, nextPull = 0, want = want }
    return p, camps[p:getID()]
end

local function pick(mobs, want, vars)
    local p, c = world(mobs, want, vars)
    local m = campPick(p, c)
    return m, c
end

local BAT = 'Siege_Bat'

section('the owner\'s pull: two bats together near the camp, a third farther out behind them')
local A, B, C = monster(BAT, 20, 3), monster(BAT, 24, -3), monster(BAT, 44, 0)
local m, c = pick({ A, B, C }, BAT)
check(m == A, 'the nearest of the two is pulled, not the one dragged past them (was the far one: 44 < 20 + 25)')
check(c.pickWhy ~= nil and c.pickWhy:find('passes 2 on the way back', 1, true) ~= nil, 'the log line says why: ' .. tostring(c.pickWhy))
check(c.pickWhy:find('link: 1 beside it', 1, true) ~= nil, 'and the near ones count their neighbour')

section('a monster clean beside itself and on its way home still wins')
m, c = pick({ monster(BAT, 20, 3), monster(BAT, 24, -3), monster(BAT, 0, 40) }, BAT)
check(m ~= nil and m.x == 0 and m.z == 40, 'the lone bat off to the side (40 < 20 + 25): ' .. tostring(c.pickWhy))
check(c.pickWhy:find(BAT .. ' 40 (clean)', 1, true) == 1, 'it heads the log line as clean')

section('only monsters that can link with it count on the way')
m = pick({ monster(BAT, 44, 0), monster('Borer_Beetle', 22, 0) }, BAT)
check(m ~= nil and m.x == 44, 'another kind (link party unknown) on the way does not count')
m = pick({ monster(BAT, 44, 0), monster(BAT, -20, 0) }, BAT)
check(m ~= nil and m.x == -20, 'the nearer of two lone bats on opposite sides')
local far = monster(BAT, 44, 0)
local passed = monster(BAT, 20, 30)
check(SQUAD_CAMPX.pathLinks({ { id = passed.id, name = BAT, x = 20, z = 30 } }, far, far:getPos(), { x = 0, z = 0 }) == 0,
    'a bat 30 yalms off the line is not on the way')
check(SQUAD_CAMPX.pathLinks({ { id = 999, name = BAT, x = 22, z = 10 } }, far, far:getPos(), { x = 0, z = 0 }) == 1,
    'one 10 yalms off the line is')
check(SQUAD_CAMPX.pathLinks({ { id = 999, name = BAT, x = -20, z = 0 } }, far, far:getPos(), { x = 0, z = 0 }) == 0,
    'one 20 yalms behind the camp is not')

section('with the link party known, it decides')
local target = monster(BAT, 44, 0)
local friend, stranger = monster('Gigas_Thug', 22, 2), monster(BAT, 25, -2)
target.party = { target, friend }
local pool = { { id = friend.id, name = friend.name, x = friend.x, z = friend.z }, { id = stranger.id, name = BAT, x = stranger.x, z = stranger.z } }
local n, who = SQUAD_CAMPX.pathLinks(pool, target, target:getPos(), { x = 0, z = 0 })
check(n == 1 and who == 'Gigas_Thug', 'a party member of another kind counts, a same-kind monster outside the party does not')

section('Avoid links on: one whose way home passes a link is skipped too')
m, c = pick({ monster(BAT, 20, 3), monster(BAT, 24, -3), monster(BAT, 44, 0) }, BAT, { SQUAD_LINK_AVOID = 10 })
check(m == nil and c.avoidedLinks == 3, 'all three skipped (two together, one dragged past them): ' .. tostring(c.avoidedLinks))
m, c = pick({ monster(BAT, 20, 3), monster(BAT, 24, -3), monster(BAT, 0, 40) }, BAT, { SQUAD_LINK_AVOID = 10 })
check(m ~= nil and m.z == 40, 'the lone one off to the side is pulled')

section('nothing near: the pick is as before')
m, c = pick({ monster(BAT, 30, 0), monster(BAT, 0, -50) }, BAT)
check(m ~= nil and m.x == 30, 'the nearest')
check(c.pickWhy == BAT .. ' 30 (clean) | ' .. BAT .. ' 50 (clean)', 'log line: ' .. tostring(c.pickWhy))
section('(2026-12-26, Discord Dragus) Avoid links 12: a pair near the camp and a third one deeper in, at any distance')
for _, gap in ipairs({ 8, 13, 16, 19, 22, 30 }) do
    m, c = pick({ monster(BAT, 20, 2), monster(BAT, 24, -2), monster(BAT, 24 + gap, 0) }, BAT, { SQUAD_LINK_AVOID = 12 })
    check(m == nil, string.format('%d yalms behind the pair: not pulled (13 was)', gap))
end
m = pick({ monster(BAT, 30, 0), monster(BAT, 46, 0) }, BAT, { SQUAD_LINK_AVOID = 12 })
check(m ~= nil and m.x == 30, 'two 16 yalms apart, one behind the other: the near one, the other stands behind it')

section('(2026-12-26) the real way home: round a bend, and walls')
-- the tunnel: from the monster at (40, 0) up to (40, 40), over to (0, 40) and down to the camp at (0, 0)
local WAY, asked = nil, 0
SquadPathPoints = function() asked = asked + 1; return WAY end
local function bend()
    local w = {}
    for z = 0, 40, 4 do w[#w + 1] = { x = 40, y = 0, z = z } end
    for x = 36, 0, -4 do w[#w + 1] = { x = x, y = 0, z = 40 } end
    for z = 36, 0, -4 do w[#w + 1] = { x = 0, y = 0, z = z } end
    return w
end
local function zoneOf(sight) return { lineOfSight = function(_, a, b) return sight(a, b) end } end
local function count(o, way, sight)
    local mob = monster(BAT, 40, 0)
    return (SQUAD_CAMPX.pathLinks({ { id = 999, name = BAT, x = o[1], y = 0, z = o[2] } }, mob, mob:getPos(), { x = 0, z = 0 },
        way and function() return way end, zoneOf(sight or function() return true end)))
end
check(count({ 20, 44 }) == 0 and count({ 20, 44 }, bend()) == 1, 'one round the bend: missed by the straight line, seen on the real way')
check(count({ 20, 0 }) == 1 and count({ 20, 0 }, bend()) == 0, 'one on the straight line that the way goes far round: no longer counted')
check(count({ 20, 30 }, bend(), function() return false end) == 0, 'behind a wall all along the way: not a risk')
check(count({ 20, 30 }, bend(), function(_, p) return p.x == 20 end) == 1, 'behind a wall but for one opening: a risk')
check(count({ 20, 30 }, bend(), function() error('no mesh') end) == 1, 'the sight cannot be told: counted')
check(count({ 58, 0 }, bend()) == 0, 'one 18 yalms on the far side of it: not passed')

local p2, c2 = world({}, BAT)
local far2 = monster(BAT, 40, 0)
WAY, asked = bend(), 0
local w1 = SQUAD_CAMPX.wayHome(p2, c2, far2, far2:getPos())
SQUAD_CAMPX.wayHome(p2, c2, far2, { x = 41, y = 0, z = 0 })
check(w1 == WAY and asked == 1, 'the way is kept while it stands still')
SQUAD_CAMPX.wayHome(p2, c2, far2, { x = 44, y = 0, z = 0 })
check(asked == 2, 'and searched again when it moved')
WAY = nil
check(SQUAD_CAMPX.wayHome(p2, c2, far2, { x = 80, y = 0, z = 0 }) == nil, 'no way')
SquadPathLength = nil
m, c = pick({ monster(BAT, 20, 3), monster(BAT, 24, -3), monster(BAT, 44, 0) }, BAT, { SQUAD_LINK_AVOID = 10 })
check(m == nil, 'without a way the pick measures the straight line')
SquadPathPoints = nil
end
]==]

local tail = '\nio.write(string.format("\\n%d passed, %d failed\\n", passed, failed))\nos.exit(failed == 0 and 0 or 1)\n'
assert(load(prefix .. body .. tail, '=test_squad_camp_pull_path'))()
