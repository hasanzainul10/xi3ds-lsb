-- The camp's pull pick and height (2026-12-19, Discord Jaymz "pullers are vertically blind": a THF puller kept going for a
-- Yagudo on a rock ledge above the camp, close on the flat, that nobody can walk up to). The real squad.lua's campPick (its
-- test hook) and SQUAD_CAMPX.noWalk run with stand-ins for the engine: SquadPathLength answers as the server's does (yalms
-- walked, -1 no path, -2 a path that stops short of the monster) and zone:findClosestNavPoint gives the walkable ground nearest
-- to a monster. No server, no database; nothing is written.
--   luajit test_squad_camp_pull_height.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                          <server>/scripts/enum/job_ability.lua <server>/sql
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
SQUAD_LINK.on = false -- (links are their own tests; here every monster stands alone)

-- a monster x yalms east of the camp, y yalms up; walk: what SquadPathLength says for it; ground: the walkable point nearest
-- to it, in game coordinates (nil: where it stands). As in the game, y grows downward: getPos gives -y for "y yalms up".
local nextId = 100
local function monster(name, x, y, walk, ground)
    nextId = nextId + 1
    local m = { id = nextId, name = name, x = x, y = y, walk = walk, ground = ground }
    function m:getID() return self.id end
    function m:getName() return self.name end
    function m:isAlive() return true end
    function m:isEngaged() return false end
    function m:isNM() return false end
    function m:getAllegiance() return 0 end
    function m:getMainLvl() return 70 end
    function m:getPos() return { x = self.x, y = -self.y, z = 0 } end
    return setmetatable(m, { __index = function() return function() return 0 end end })
end

local paths, asked = {}, 0
local function world(mobs)
    local p = reset({})
    function p:getPartyWithTrusts() return { self } end
    function p:getPos() return { x = 0, y = 0, z = 0 } end
    local zone = { mobs = mobs }
    function zone:getMobs() return self.mobs end
    function zone:getPlayers() return { p } end
    function zone:findClosestNavPoint(pos)
        for _, m in ipairs(self.mobs) do
            if m.x == pos.x and -m.y == pos.y and m.ground then
                return { x = m.ground.x, y = m.ground.y, z = m.ground.z }
            end
        end

        return { x = pos.x, y = pos.y, z = pos.z }
    end
    function p:getZone() return zone end
    paths = {}
    for _, m in ipairs(mobs) do
        paths[m.x .. ',' .. -m.y] = m.walk
    end

    SquadPathLength = function(_, _, _, _, x, y, _)
        asked = asked + 1
        return paths[x .. ',' .. y] or math.abs(x)
    end
    camps[p:getID()] = { zone = 116, x = 0, y = 0, z = 0, puller = 8, state = 'idle', pulls = 0, nextPull = 0 }
    return p, camps[p:getID()]
end

local function pick(mobs)
    local p, c = world(mobs)
    local m = campPick(p, c)
    return m and m:getName() or 'nothing', c, p
end

section('a ledge above the camp (the report)')
check(pick({ monster('Yagudo_Interrogator', 8, 10, -2), monster('Yagudo_Votary', 30, 0) }) == 'Yagudo_Votary',
    'a monster 10 yalms up whose path stops short of it (-2) is not picked; the one on the camp\'s ground is')
local name, c = pick({ monster('Yagudo_Interrogator', 8, 10, -2) })
check(name == 'nothing' and c.noWay == 1, 'the ledge alone: nothing to pull, counted as no way on foot')
check(pick({ monster('Yagudo_Interrogator', 8, 10, 12, { x = 8, y = 0, z = 0 }), monster('Yagudo_Votary', 30, 0) }) == 'Yagudo_Votary',
    'a monster off the walkable ground (the path ends 10 yalms under it) is not picked')
check(pick({ monster('Yagudo_Interrogator', 8, 10, -1), monster('Yagudo_Votary', 30, 0) }) == 'Yagudo_Votary', 'no path at all: as before')
check(pick({ monster('Yagudo_Interrogator', 8, 4, 80), monster('Yagudo_Votary', 30, 0) }) == 'Yagudo_Votary',
    'a way far longer than the straight line: as before')

section('what still pulls')
check(pick({ monster('Yagudo_Interrogator', 8, 6, 14), monster('Yagudo_Votary', 30, 0) }) == 'Yagudo_Interrogator',
    'up a ramp: 6 yalms higher, a walk of 14 yalms, the nearer one is picked')
check(pick({ monster('Yagudo_Interrogator', 8, 3, 9, { x = 8, y = -0.5, z = 0 }) }) == 'Yagudo_Interrogator',
    'the walkable ground 2.5 yalms under it (a raised spot, a hovering monster): picked')
check(pick({ monster('Sea_Monk', 12, 0, 9, { x = 4, y = 0, z = 0 }) }) == 'Sea_Monk',
    '(review 2026-12-19) out over water: the walkable ground 8 yalms beside it at the same height: picked')
check(pick({ monster('Yagudo_Interrogator', 8, 7, 9, { x = 8, y = 0, z = 0 }) }) == 'nothing',
    'the walkable ground 7 yalms under it (a ledge too small to walk): not picked')
check(pick({ monster('Far_Bird', 120, 0, -2) }) == 'nothing', '(past the pull range: never asked)')
local p, c2 = world({ monster('Far_Bird', 120, 0, -2) })
p.vars.SQUAD_PULL_RANGE = 200
check(campPick(p, c2) ~= nil, 'a path that stops short of a monster more than PATH_SURE yalms away (a long walk the search gave up on): as before')
local noFn = SquadPathLength
SquadPathLength = nil
check(SQUAD_CAMPX.noWalk(p, { x = 0, y = 0, z = 0 }, { x = 8, y = 10, z = 0 }, 8, nil) == false, 'no SquadPathLength: as before')
SquadPathLength = function() error('boom') end
check(SQUAD_CAMPX.noWalk(p, { x = 0, y = 0, z = 0 }, { x = 8, y = 10, z = 0 }, 8, nil) == false, 'SquadPathLength fails: as before')
SquadPathLength = function() return 9 end
check(SQUAD_CAMPX.noWalk(p, { x = 0, y = 0, z = 0 }, { x = 8, y = 10, z = 0 }, 8, nil) == false, 'no zone for the ground check: as before')
SquadPathLength = noFn

section('only the would-be pick is asked')
asked = 0
local many = {}
for i = 1, 20 do
    many[#many + 1] = monster('Yagudo_Votary', 60 - i * 2, 0)
end
pick(many)
check(asked <= 20, string.format('%d path searches for 20 monsters nearest-first is at most one each', asked))

section('a neighbour on another floor must not send the puller past a safe target')
SQUAD_LINK.on = true
local close = monster('Crawler', 8, 0)
local far = monster('Rabbit', 31, 0)
local upstairs = monster('Crawler', 8, 24)
function close:getParty()
    return { self, upstairs }
end

local player, camp = world({ far, close, upstairs })
check(campPick(player, camp) == close, 'a crawler 24 yalms above does not add the 25-yalm penalty')
player.vars.SQUAD_LINK_AVOID = 12
check(campPick(player, camp) == close and camp.avoidedLinks == 0, 'Avoid links ignores the other floor')
upstairs.y = 0
check(campPick(player, camp) == far and camp.avoidedLinks > 0, 'Avoid links still rejects a nearby linked crawler')
player.vars.SQUAD_LINK_AVOID = 0
check(campPick(player, camp) == far, 'a close pair still gets the ordinary proximity penalty')
upstairs.y = 24
xi.mobMod.SUPERLINK = 26
function close:getMobMod(mod)
    return mod == xi.mobMod.SUPERLINK and 1 or 0
end

check(campPick(player, camp) == far, 'a forced link keeps the old conservative penalty')
player.vars.SQUAD_LINK_AVOID = 12
check(campPick(player, camp) == far and camp.avoidedLinks > 0, 'a forced link keeps the Avoid links check')
end
]==]

local tail = '\nio.write(string.format("\\n%d passed, %d failed\\n", passed, failed))\nos.exit(failed == 0 and 0 or 1)\n'
assert(load(prefix .. body .. tail, '=test_squad_camp_pull_height'))()
