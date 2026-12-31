-- Camp pull priority and the Valor page bonus (2026-12-16, Discord blitz "Camp pull priority", Takabe: GoV/FoV). The real
-- squad.lua's campPick (its test hook) runs with stand-ins for the engine, and squad_camp_prio.lua with the real generated
-- squad_regime_mobs.lua. Also: !squad camp priority|page on|off, !squad camp want order, the campprio panel line, and a sanity
-- check of the generated page data against the mob scripts. No server, no database; nothing is written.
--   luajit test_squad_camp_priority.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                       <server>/scripts/enum/job_ability.lua <server>/sql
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
local P = require('modules/custom/lua/squad_camp_prio')
SQUAD_LINK.on = false -- (links are their own tests; here every monster stands alone)

-- a monster at x yalms east of the camp
local nextId = 100
local function monster(name, x)
    nextId = nextId + 1
    local m = { id = nextId, name = name, x = x }
    function m:getID() return self.id end
    function m:getName() return self.name end
    function m:isAlive() return true end
    function m:isEngaged() return false end
    function m:isNM() return false end
    function m:getAllegiance() return 0 end
    function m:getMainLvl() return 70 end
    function m:getPos() return { x = self.x, y = 0, z = 0 } end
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
    return m and m:getName() or 'nothing', p, c
end

section('pull priority: off is today\'s pick, on is a capped bonus')
local A, B = 'Goblin_Thug', 'Wild_Rabbit'
check(pick({ monster(A, 15), monster(B, 10) }, A .. ',' .. B) == B, 'off (default): the nearest picked kind')
check(pick({ monster(A, 15), monster(B, 10) }, A .. ',' .. B, { SQUAD_CAMP_PRIO = 1 }) == A,
    'on: the first kind 5 yalms farther wins (8 yalms bonus)')
check(pick({ monster(A, 30), monster(B, 10) }, A .. ',' .. B, { SQUAD_CAMP_PRIO = 1 }) == B,
    'on: a much closer lower kind still wins (30 - 8 > 10)')
check(pick({ monster(A, 15), monster(B, 10) }, B .. ',' .. A, { SQUAD_CAMP_PRIO = 1 }) == B, 'on: the order is the list\'s')
check(pick({ monster(A, 15), monster(B, 10) }, A .. ',' .. B, { SQUAD_CAMP_PRIO = 0 }) == B, 'off (0): nearest again')
check(pick({ monster(A, 15), monster(A, 10) }, A, { SQUAD_CAMP_PRIO = 1 }) == A, 'one kind: nothing changes')
local five = 'K1,K2,K3,K4,K5'
check(pick({ monster('K1', 33), monster('K5', 10) }, five, { SQUAD_CAMP_PRIO = 1 }) == 'K1', 'first of five: 24 yalms (the cap) 33-24 < 10')
check(pick({ monster('K1', 35), monster('K5', 10) }, five, { SQUAD_CAMP_PRIO = 1 }) == 'K5', 'the cap holds: 35-24 > 10 (32 uncapped would win)')
check(pick({ monster(A, 70), monster(B, 50) }, A .. ',' .. B, { SQUAD_CAMP_PRIO = 1 }) == B, 'no bonus outside the pull range (60)')
check(P.rankBonus(1, 2) == 8 and P.rankBonus(2, 2) == 0 and P.rankBonus(1, 5) == 24 and P.rankBonus(nil, 3) == 0, 'rankBonus values')

section('the Valor page bonus (East Sarutabaruta, zone 116: page 89 = Mandragora, page 90 = Bumblebee)')
local page = { ['[regime]id'] = 89, ['[regime]needed1'] = 4, ['[regime]killed1'] = 1 }
local function with(t, extra) local o = {} for k, v in pairs(t) do o[k] = v end for k, v in pairs(extra or {}) do o[k] = v end return o end
local mobs = function() return { monster('Mandragora', 15), monster('River_Crab', 8) } end
check(pick(mobs(), nil, page) == 'River_Crab', 'page bonus off (default): the nearest')
check(pick(mobs(), nil, with(page, { SQUAD_CAMP_PAGE = 1 })) == 'Mandragora', 'on: the page\'s monster 7 yalms farther wins (10 bonus)')
check(pick({ monster('Mandragora', 25), monster('River_Crab', 8) }, nil, with(page, { SQUAD_CAMP_PAGE = 1 })) == 'River_Crab',
    'on: a much closer other monster still wins')
check(pick(mobs(), nil, with(page, { SQUAD_CAMP_PAGE = 1, ['[regime]killed1'] = 4 })) == 'River_Crab', 'page done for that kind: no bonus')
check(pick(mobs(), nil, with(page, { SQUAD_CAMP_PAGE = 1, ['[regime]id'] = 90 })) == 'River_Crab', 'another page: no bonus')
check(pick(mobs(), nil, { SQUAD_CAMP_PAGE = 1 }) == 'River_Crab', 'no page taken: no bonus')
check(pick(mobs(), 'Mandragora,River_Crab', with(page, { SQUAD_CAMP_PAGE = 1 })) == 'Mandragora', 'with picked kinds too')
local far = function() return { monster('Mandragora', 25), monster('River_Crab', 8) } end
check(pick(far(), 'Mandragora,River_Crab', with(page, { SQUAD_CAMP_PAGE = 1 })) == 'River_Crab', 'page alone: 25 - 10 > 8')
check(pick(far(), 'Mandragora,River_Crab', with(page, { SQUAD_CAMP_PRIO = 1 })) == 'River_Crab', 'priority alone: 25 - 8 > 8')
check(pick(far(), 'Mandragora,River_Crab', with(page, { SQUAD_CAMP_PAGE = 1, SQUAD_CAMP_PRIO = 1 })) == 'Mandragora',
    'both add up: 25 - 8 - 10 < 8')
]==] .. [==[
end

do
section('commands and the panel line')
local camps = H.camps
local p, c = (function()
    local p = reset({})
    camps[p:getID()] = { zone = 116, x = 0, y = 0, z = 0, puller = 8, state = 'idle', pulls = 0, nextPull = 0 }
    return p, camps[p:getID()]
end)()
local out = run(p, 'camp', 'priority', 'on')
check(p.vars.SQUAD_CAMP_PRIO == 1 and has(out, 'Pull priority on'), 'camp priority on: ' .. out)
out = run(p, 'camp', 'page', 'on')
check(p.vars.SQUAD_CAMP_PAGE == 1 and has(out, 'Page bonus on'), 'camp page on: ' .. out)
for line in (run(p, 'camp', 'priority') .. '\n' .. run(p, 'camp', 'page')):gmatch('[^\n]+') do
    check(#line <= 150, 'at most 150 bytes: ' .. line)
end
check(require('modules/custom/lua/squad_camp_prio').panelLine(p) == 'squadpanel:campprio|1|1', 'panel line: both on')
run(p, 'camp', 'priority', 'off')
run(p, 'camp', 'page', 'off')
check(p.vars.SQUAD_CAMP_PRIO == 0 and p.vars.SQUAD_CAMP_PAGE == 0, 'both off again')
check(require('modules/custom/lua/squad_camp_prio').panelLine(p) == 'squadpanel:campprio|0|0', 'panel line: both off')

run(p, 'camp', 'want', 'Goblin_Thug')
run(p, 'camp', 'want', 'Wild_Rabbit')
run(p, 'camp', 'want', 'Tunnel_Worm')
check(c.want == 'Goblin_Thug,Wild_Rabbit,Tunnel_Worm', 'picks keep the order they were made in: ' .. tostring(c.want))
out = run(p, 'camp', 'want', 'order', 'Tunnel_Worm', '1')
check(c.want == 'Tunnel_Worm,Goblin_Thug,Wild_Rabbit' and has(out, 'Pull order: Tunnel Worm, Goblin Thug, Wild Rabbit'), 'order to 1: ' .. out)
run(p, 'camp', 'want', 'order', 'tunnel worm', '9')
check(c.want == 'Goblin_Thug,Wild_Rabbit,Tunnel_Worm', 'order past the end: last (names as the menu or a player types them)')
out = run(p, 'camp', 'want', 'order', 'Crawler', '1')
check(c.want == 'Goblin_Thug,Wild_Rabbit,Tunnel_Worm' and has(out, 'not picked'), 'a kind not picked: unchanged')
out = run(p, 'camp', 'want', 'order', 'Wild_Rabbit', 'x')
check(c.want == 'Goblin_Thug,Wild_Rabbit,Tunnel_Worm' and has(out, 'place 1 = first'), 'a bad place: unchanged')
run(p, 'camp', 'want', 'Wild_Rabbit')
check(c.want == 'Goblin_Thug,Tunnel_Worm', 'a pick still toggles off as before')

local src = assert(io.open(LUA .. '/squad.lua', 'rb')):read('*a')
check(src:find("say(player, 'squadpanel:campwant|' .. (c.want or '-'))", 1, true) ~= nil, 'the campwant line is as before (older menus)')
check(src:find("require('modules/custom/lua/squad_camp_prio').panelLine(player)", 1, true) ~= nil, 'the panel sends campprio')
end

do
section('the generated page data (squad_regime_mobs.lua)')
local D = require('modules/custom/lua/squad_regime_mobs')
local zones, mobs, bad = 0, 0, 0
for zid, list in pairs(D) do
    zones = zones + 1
    if type(zid) ~= 'number' or zid < 1 or zid > 300 then bad = bad + 1 end
    for name, entries in pairs(list) do
        mobs = mobs + 1
        if type(name) ~= 'string' or #entries == 0 then bad = bad + 1 end
        for _, e in ipairs(entries) do
            if type(e[1]) ~= 'number' or e[1] < 1 or type(e[2]) ~= 'number' or e[2] < 1 or e[2] > 4 then bad = bad + 1 end
        end
    end
end
check(zones >= 50 and mobs >= 800 and bad == 0, string.format('%d zones, %d mobs, %d bad entries', zones, mobs, bad))
-- one entry against its mob script
local SERVER = LUA:gsub('[/\\]modules[/\\]custom[/\\]lua[/\\]?$', '')
local g = io.open(SERVER .. '/scripts/zones/Batallia_Downs/mobs/Goblin_Digger.lua', 'rb')
local script = g and g:read('*a') or ''
if g then g:close() end
local found = false
for _, e in ipairs((D[105] or {}).Goblin_Digger or {}) do found = found or (e[1] == 74 and e[2] == 2) end
check(script:find('checkRegime(player, mob, 74, 2,', 1, true) ~= nil and found, 'Batallia Downs (105) Goblin_Digger = page 74, place 2')
check(D[116] and D[116].Mandragora and D[116].Mandragora[1][1] == 89, 'East Sarutabaruta (116) Mandragora = page 89')
end
]==]

local tail = '\nio.write(string.format("\\n%d passed, %d failed\\n", passed, failed))\nos.exit(failed == 0 and 0 or 1)\n'
assert(load(prefix .. body .. tail, '=test_squad_camp_priority'))()
