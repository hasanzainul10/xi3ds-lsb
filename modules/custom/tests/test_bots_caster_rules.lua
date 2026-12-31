-- (2026-11-30, Discord SprinklesAK "Caster bots stand too far away") the squad mates' placing rules for bots that stay back:
-- xi.bots.casterTurn, run from bots.lua itself with stand-ins for the bot functions.
--   luajit test_bots_caster_rules.lua <server root>
local ROOT = assert(arg[1], 'usage: test_bots_caster_rules.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local function readAll(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end

local src = readAll(ROOT .. '/modules/custom/lua/bots.lua')
local a = assert(src:find('xi%.bots%.CASTER = {'))
local b = assert(src:find('\n%-%- %(bots%.cpp registers BotList', a))
xi = { bots = { planned = function() return false end } } -- (plans: test_bots_plain_places.lua)
assert(loadfile(ROOT .. '/modules/custom/lua/call_timer.lua'))() -- (2026-12-19) xi.callTimer: the call/death timer
local clock = 1000
os.time = function() return clock end
local foes, moving, casting = 0, false, false
local moves, stops = {}, 0
BotFoesOn = function() return foes end
BotIsMoving = function() return moving end
BotStop = function() stops = stops + 1; moving = false end
BotCombatMoveTo = function(id, x, y, z) moves[#moves + 1] = { x = x, z = z }; moving = true end
xi.bots.isCasting = function() return casting end
assert((loadstring or load)(src:sub(a, b), '=bots.lua casterTurn'))()

local function entity(id, x, z, job)
    local e = { id = id, p = { x = x, y = 0, z = z }, job = job, alive = true }
    function e:getID() return self.id end
    function e:getPos() return { x = self.p.x, y = self.p.y, z = self.p.z, rot = 0 } end
    function e:isAlive() return self.alive end
    function e:getMainJob() return self.job end
    function e:lookAt() end
    function e:getTarget() return self.tgt end
    return e
end

local function reset() moves, stops, moving, casting, foes = {}, 0, false, false, 0; clock = clock + 100 end
local function dist(m, p) return math.sqrt((m.x - p.x) ^ 2 + (m.z - p.z) ^ 2) end

-- 1. a BLM 3 yalms from the monster goes out to 15, on its own line (it keeps its side)
reset()
local mob = entity(1, 0, 0)
local blm = entity(2, 3, 0, 4)
local st = {}
xi.bots.casterTurn(blm, st, mob, nil)
check(#moves == 1 and math.abs(dist(moves[1], mob.p) - 15) < 0.01 and moves[1].x > 0 and math.abs(moves[1].z) < 0.01,
    'BLM: walks out to 15 yalms on its own line to the monster')

-- 2. within the tolerance (4 yalms) it stays
reset()
blm.p = { x = 12, y = 0, z = 0 }
xi.bots.casterTurn(blm, st, mob, nil)
check(#moves == 0, 'BLM at 12 (15 - 3): stays (moves only beyond 4 yalms)')

-- 3. a monster on it: it stands still (stops a walk) and does not move
reset()
moving, foes = true, 1
blm.p = { x = 3, y = 0, z = 0 }
xi.bots.casterTurn(blm, st, mob, nil)
check(stops == 1 and #moves == 0, 'a monster attacking it: it stops and does not walk off')

-- 4. at most every 3 s
reset()
blm.p = { x = 2, y = 0, z = 0 }
local st2 = {}
xi.bots.casterTurn(blm, st2, mob, nil)
xi.bots.casterTurn(blm, st2, mob, nil)
check(#moves == 1, 'a second move in the same second waits (every 3 s)')
clock = clock + 3
xi.bots.casterTurn(blm, st2, mob, nil)
check(#moves == 2, '... and comes 3 s later')

-- 5. mid / far: the Bots tab distance
reset()
local st3 = {}
blm.p = { x = 3, y = 0, z = 0 }
xi.bots.casterTurn(blm, st3, mob, 20)
check(#moves == 1 and math.abs(dist(moves[1], mob.p) - 20) < 0.01, 'far (20): walks out to 20 yalms')

-- 6. RDM: its own squad range (9)
reset()
local rdm = entity(3, 2, 0, 5)
xi.bots.casterTurn(rdm, {}, mob, nil)
check(#moves == 1 and math.abs(dist(moves[1], mob.p) - 9) < 0.01, 'RDM: 9 yalms, the squad range')

-- 7. (2026-12-18, Discord Tetsu) the free spot nearest to its distance. GetFurthestValidPosition stands in for the navmesh:
-- from the monster outwards (theta as nearPosition turns it, facing 0) until the ground ends (`free`)
local queries = 0
local function ground(free)
    GetFurthestValidPosition = function(from, distance, theta)
        queries = queries + 1
        local p = from:getPos()
        local angle = 2 * math.pi - theta
        local last = { x = p.x, y = 0, z = p.z }
        for i = 1, math.floor(distance * 10) do
            local x, z = p.x + math.cos(angle) * i / 10, p.z + math.sin(angle) * i / 10
            if not free(x, z) then
                break
            end

            last = { x = x, y = 0, z = z }
        end

        return last
    end
end

local nearer = 0
local goNearerBefore = xi.bots.goNearer
xi.bots.goNearer = function(_, _, _, _, refused)
    nearer = nearer + (refused and 1 or 0)
    return false
end

-- 7a. a wall on its own line (nothing beyond x = 1): another direction, still at 15, and the one nearest its own line
reset()
ground(function(x) return x <= 1 end)
blm.p = { x = 0.5, y = 0, z = 0.5 }
local st4 = {}
xi.bots.casterTurn(blm, st4, mob, nil)
check(#moves == 1 and math.abs(dist(moves[1], mob.p) - 15) < 0.2 and moves[1].x <= 1,
    'a wall on its own line: another direction, at the full 15 yalms (' .. (moves[1] and string.format('%.1f, %.1f', moves[1].x, moves[1].z) or 'no move') .. ')')
check(queries == 12, '12 surface queries, no path searched but the one it walks (' .. queries .. ')')

-- 7b. a corridor along x (walls beyond 2 yalms each side): down the corridor at 15, not in melee
reset()
ground(function(_, z) return math.abs(z) <= 2 end)
blm.p = { x = 0, y = 0, z = 1.5 }
local st6 = {}
xi.bots.casterTurn(blm, st6, mob, nil)
check(#moves == 1 and math.abs(dist(moves[1], mob.p) - 15) < 0.2 and math.abs(moves[1].z) <= 2,
    'a corridor: it goes 15 yalms down the corridor (' .. (moves[1] and string.format('%.1f, %.1f', moves[1].x, moves[1].z) or 'no move') .. ')')

-- 7c. a small room (nothing beyond 7 yalms of the monster): the farthest it can get, below its job's 8
reset()
ground(function(x, z) return math.sqrt(x * x + z * z) <= 7 end)
blm.p = { x = 2, y = 0, z = 0 }
local st7 = {}
xi.bots.casterTurn(blm, st7, mob, nil)
check(#moves == 1 and math.abs(dist(moves[1], mob.p) - 7) < 0.2 and moves[1].x > 6.5, 'a small room: 7 yalms, on its own side')
blm.p = { x = moves[1].x, y = 0, z = moves[1].z }
clock = clock + 3
xi.bots.casterTurn(blm, st7, mob, nil)
check(#moves == 1, '... and stays there: no new walk every 3 s')

-- 7d. the server refuses the best spots (members on them): the next ones, at most 3 paths asked
reset()
ground(function() return true end)
local asked = 0
BotCombatMoveTo = function(id, x, y, z)
    asked = asked + 1
    if asked <= 2 then
        return false
    end

    moves[#moves + 1] = { x = x, z = z }
    return true
end
blm.p = { x = 3, y = 0, z = 0 }
xi.bots.casterTurn(blm, {}, mob, nil)
check(#moves == 1 and asked == 3 and math.abs(dist(moves[1], mob.p) - 15) < 0.2, 'two spots taken: the third, 3 paths asked')
asked, nearer = -10, 0
xi.bots.casterTurn(blm, {}, mob, nil)
check(nearer == 1, 'three refused: it goes nearer (xi.bots.goNearer), no more paths asked')

-- 7e. a spot it got nowhere at (a door, a ledge): left out next time
reset()
ground(function() return true end)
BotCombatMoveTo = function(id, x, y, z) moves[#moves + 1] = { x = x, z = z }; return true end -- (taken, it never moves)
blm.p = { x = 3, y = 0, z = 0 }
local st8 = {}
xi.bots.casterTurn(blm, st8, mob, nil)
clock = clock + 3
xi.bots.casterTurn(blm, st8, mob, nil)
check(#moves == 2 and dist(moves[1], moves[2]) > 1 and math.abs(dist(moves[2], mob.p) - 15) < 0.2,
    'got nowhere: the next walk goes to another spot at 15')
clock = clock + 41
xi.bots.casterTurn(blm, st8, mob, nil)
check(dist(moves[#moves], moves[1]) < 0.2, 'after 40 s every spot is tried again: the first one')

-- 7f. no navmesh answer (an area without one): its own line, as before
reset()
GetFurthestValidPosition = function() return nil end
BotCombatMoveTo = function(id, x, y, z) moves[#moves + 1] = { x = x, z = z }; moving = true end
blm.p = { x = 3, y = 0, z = 0 }
xi.bots.casterTurn(blm, {}, mob, nil)
check(#moves == 1 and math.abs(moves[1].x - 15) < 0.01 and math.abs(moves[1].z) < 0.01, 'no navmesh: its own line at 15')
GetFurthestValidPosition = nil
xi.bots.goNearer = goNearerBefore

-- 8. a White Mage in cure reach (17) of the one the monster is on
reset()
local whm = entity(4, 15, 0, 3)
local tank = entity(5, -5, 0, 1)
mob.tgt = tank
local st5 = {}
xi.bots.casterTurn(whm, st5, mob, nil)
check(st5.space.want == 13, 'WHM 20 yalms from the tank: its range comes in 2 (15 -> 13)')
mob.tgt = nil

-- A tank across the arena. The WHM is inside the monster's stand-off
-- tolerance even after its preferred distance drops to the minimum.
reset()
ground(function() return true end)
do
    local mage, ally = entity(14, -12, 0, 3), entity(15, 16, 0, 7)
    local state = {}
    mob.tgt = ally
    xi.bots.casterTurn(mage, state, mob, nil)
    check(#moves == 1, 'auto range steps inside cure reach even from the tolerance band')
    check(moves[1] and dist(moves[1], ally.p) <= 17, 'destination can reach the ally')
    check(moves[1] and dist(moves[1], mob.p) >= 8, 'destination avoids melee')
    reset()
    xi.bots.casterTurn(mage, {}, mob, 12, true)
    check(#moves == 0, 'explicit plan distance wins')
    reset()
    casting = true
    xi.bots.casterTurn(mage, {}, mob, nil)
    check(#moves == 0, 'a cast must not be interrupted')
    reset()
    ground(function() return false end)
    xi.bots.casterTurn(mage, {}, mob, nil)
    check(#moves == 0, 'no safe cure spot, no blind step into melee')
    mob.tgt = nil
    GetFurthestValidPosition = nil
end

-- 9. a new monster starts from the full range again
reset()
local mob2 = entity(9, 50, 50)
blm.p = { x = 50, y = 0, z = 53 }
xi.bots.casterTurn(blm, st4, mob2, nil)
check(st4.space.want == 15 and st4.space.foe == 9, 'a new monster: the full range again')

-- 9b. (2026-12-13, Discord tealeah) at a camp: the same distance as anywhere, not its camp spot
reset()
do
    local vars, follows, steps, behind = {}, 0, 0, false
    local whmFar = entity(7, 3, 0, 3)
    function whmFar:getLocalVar(k) return vars[k] or 0 end
    function whmFar:getGambitsEnabled() return true end
    local you = entity(8, 0, 1, 1)
    local far = { standOff = function() return 20 end }
    local camp = { x = 0, y = 0, z = 0, zone = 1 }
    xi.bots.steppingIn = function() return vars.STEP == 1 end
    xi.bots.stepIn = function() steps = steps + 1 end
    xi.bots.behindTurn = function() return false end -- (test_bots_behind_arc.lua)
xi.bots.behindTankTurn = function(_, _, radius) behind = radius return vars.TANK == 1 end
    BotFollow = function() follows = follows + 1 end
    xi.bots.backTurn(whmFar, {}, you, mob, camp, far)
    check(#moves == 1 and math.abs(dist(moves[1], mob.p) - 20) < 0.01, 'camp, Range far: 20 yalms from the monster')
    reset()
    xi.bots.backTurn(whmFar, {}, you, mob, camp, { standOff = function() return nil end })
    check(#moves == 1 and math.abs(dist(moves[1], mob.p) - 15) < 0.01, 'camp, Range auto: its job\'s 15 yalms')
    reset()
    moving, foes = true, 1
    xi.bots.backTurn(whmFar, {}, you, mob, camp, far)
    check(stops == 1 and #moves == 0, 'camp, a monster on it: it stands still')
    reset()
    -- Read the saved Far value through the real range selector, then run backTurn.
    do
        local spec = readAll(ROOT .. '/modules/custom/lua/squad.lua'):gsub('\r\n', '\n')
        local party = readAll(ROOT .. '/modules/custom/lua/bots_party.lua'):gsub('\r\n', '\n')
        local oldSpec, oldPlayer, oldPlan = SQUAD_RANGE_SPEC, GetPlayerByID, xi.bots.planned
        assert(loadstring(assert(spec:match('(SQUAD_RANGE_SPEC = {.-\n})'))))()
        local range = assert(party:match('(local function squadRange%(bot%).-\nend\n)'))
        local selectRange = assert(party:match('(function P%.standOff%(bot%).-\nend\n)'))
        local play = assert(loadstring('local P = {}\nlocal function settingsId(b) return b:getID() end\n' ..
                                      range .. selectRange .. '\nreturn P'))()
        GetPlayerByID = function(id) return id == you.id and you or nil end
        vars.GAMBIT_LEADER = you.id
        function you:getCharVar(name) return name == 'SQUAD_RANGE_7' and SQUAD_RANGE_SPEC.byName.far or 0 end
        check(play.standOff(whmFar) == 20, 'saved Range Far resolves to twenty yalms')
        local state = {}
        whmFar.p.x, mob.tgt = -20, entity(30, 16, 0, 7)
        reset()
        ground(function() return true end)
        xi.bots.backTurn(whmFar, state, you, mob, nil, play)
        check(#moves == 1, 'Far WHM takes a new angle when the ally is thirty-six yalms away')
        check(moves[1] and math.abs(dist(moves[1], mob.p) - 20) < 0.2, 'a clear Far arc keeps twenty yalms')
        check(moves[1] and dist(moves[1], mob.tgt.p) <= 17, 'the new angle puts the ally inside Cure reach')
        xi.bots.backTurn(whmFar, state, you, mob, nil, play)
        check(#moves == 1, 'Far correction still observes the movement cooldown')
        reset()
        xi.bots.planned = function() return true end
        xi.bots.backTurn(whmFar, {}, you, mob, nil, play)
        check(#moves == 0, 'a fixed plan takes precedence')
        xi.bots.planned = oldPlan
        reset()
        casting = true
        xi.bots.backTurn(whmFar, {}, you, mob, nil, play)
        check(#moves == 0, 'Far recovery never interrupts a cast')
        reset()
        ground(function() return false end)
        state = {}
        for _ = 1, 5 do
            xi.bots.backTurn(whmFar, state, you, mob, nil, play)
            clock = clock + 3
        end

        check(#moves == 0 and state.space.want == 14, 'Far never accepts a blocked step into melee')
        reset()
        ground(function() return true end)
        mob.tgt.p.x, state = 1.5, {}
        xi.bots.backTurn(whmFar, state, you, mob, nil, play)
        check(#moves == 0 and state.space.want == 18, 'no valid twenty-yalm ray, try eighteen next turn')
        clock = clock + 3
        xi.bots.backTurn(whmFar, state, you, mob, nil, play)
        check(#moves == 1 and dist(moves[1], mob.tgt.p) <= 17 and dist(moves[1], mob.p) >= 17.8,
              'a shorter safe ray is used when twenty cannot reach')
        reset()
        whmFar.playsBySquadRules = function() return true end
        mob.tgt.p.x = 4
        xi.bots.backTurn(whmFar, {}, you, mob, nil, play)
        check(#moves == 0, 'a squad healer already able to Cure at twenty-four stays at Far')
        reset()
        mob.tgt.p.x = 16
        xi.bots.backTurn(whmFar, {}, you, mob, camp, play)
        check(#moves == 1 and dist(moves[1], mob.tgt.p) <= 23 and dist(moves[1], mob.p) >= 19.8,
              'a Far squad healer at camp can reach both the ally and monster')
        reset()
        whmFar.playsBySquadRules, whmFar.p.x, mob.tgt = nil, 3, nil
        vars.GAMBIT_LEADER = nil
        SQUAD_RANGE_SPEC, GetPlayerByID, GetFurthestValidPosition = oldSpec, oldPlayer, nil
    end

    vars.STEP = 1
    xi.bots.backTurn(whmFar, {}, you, mob, camp, far)
    check(steps == 0 and #moves == 1, 'camp: it does not walk to you for an area spell')
    xi.bots.backTurn(whmFar, {}, you, mob, nil, far)
    check(steps == 1, 'no camp: it does, as before')
    reset()
    vars.STEP, vars.SQUAD_POSITION = 0, 3
    xi.bots.backTurn(whmFar, {}, you, mob, camp, far)
    check(follows == 1 and #moves == 0, 'camp, position with you: at your side')
    vars.SQUAD_POSITION, vars.TANK = 4, 1
    xi.bots.backTurn(whmFar, {}, you, mob, camp, far)
    check(behind == 20 and #moves == 0, 'camp, position behind the tank: with its own distance')
end

-- 10. a dead bot back from its Home Point waits for the call timer ([Bot]BackAt) before following again
reset()
check(xi.bots.backWaitSec() == 300, 'call timer without squad_config: 5 minutes (' .. tostring(xi.bots.backWaitSec()) .. ')')
local vars = {}
local dead = entity(6, 0, 0, 1)
function dead:getCharVar(k) return vars[k] or 0 end
function dead:setCharVar(k, v) vars[k] = v end
check(xi.bots.backReady(dead), 'never died: follows at once')
vars['[Bot]BackAt'] = clock + 300
check(not xi.bots.backReady(dead), 'just went home: waits')
clock = clock + 299
check(not xi.bots.backReady(dead), '... still waits at 299 s')
clock = clock + 1
check(xi.bots.backReady(dead) and vars['[Bot]BackAt'] == 0, '... follows at 300 s and clears the mark')
vars['[Bot]BackAt'] = clock + 5000
check(xi.bots.backReady(dead), 'a mark too far ahead (clock went back): never stuck')
-- (2026-12-19, the owner's travel-time decisions, Q3) a member on its way never arrives while its player, party or alliance fight
local fighting = true
local player = { getID = function() return 21 end, getZoneID = function() return 100 end, isEngaged = function() return fighting end,
    getCharVar = function() return 0 end, hasEnmity = function() return false end }
xi.callTimer.playerOf = function() return player end
vars['[Bot]BackAt'] = clock - 10
check(not xi.bots.backReady(dead), 'its trip is over, but its player fights: it does not arrive')
fighting = false
check(xi.bots.backReady(dead) and vars['[Bot]BackAt'] == 0, 'the fight is over: it arrives, and its trip is done')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
