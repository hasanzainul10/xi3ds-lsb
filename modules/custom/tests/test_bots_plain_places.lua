-----------------------------------
-- (2026-12-17, the "plain meaning" audit) A Position of a Thief and the Range of a White Mage are where they stand, for a player who
-- uses plans: xi.bots.thiefTurn and xi.bots.backTurn, cut out of bots.lua, with the real squad_jobs.lua J.thiefManaged. Each check is
-- a player's sentence; without plans both are the release's way.
--   luajit test_bots_plain_places.lua <server root>
-----------------------------------
local ROOT = assert(arg[1], 'usage: test_bots_plain_places.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local file = assert(io.open(ROOT .. '/modules/custom/lua/bots.lua', 'rb'))
local src = file:read('*a'):gsub('\r\n', '\n')
file:close()
local function part(from, to)
    local a = assert(src:find(from, 1, true), 'not found: ' .. from)
    return src:sub(a, assert(src:find(to, a, true), 'not found: ' .. to) - 1)
end

local function run(code)
    return assert((loadstring or load)(code, '=bots.lua'))()
end

-- the thief part of squad_jobs.lua alone (the whole file asks the engine for more)
local jobs = assert(io.open(ROOT .. '/modules/custom/lua/squad_jobs.lua', 'rb'))
local jobsSrc = jobs:read('*a'):gsub('\r\n', '\n')
jobs:close()
local at = assert(jobsSrc:find('function J.thiefManaged', 1, true))
local J = assert((loadstring or load)('local J = { SA = 44, TA = 76, REQUEST_SECS = 8, BACKOFF_SECS = 10, inSwingReach = function() return false end }\n' ..
    jobsSrc:sub(at, select(2, jobsSrc:find('\nend\n', at, true))) .. '\nreturn J', '=squad_jobs.lua'))()
package.loaded['modules/custom/lua/squad_jobs'] = J

local clock, plans, moves, moving = 1000, true, {}, false
os.time = function() return clock end
xi = { bots = { isCasting = function() return false end, planned = function() return plans end, steppingIn = function() return false end },
    job = { THF = 6 }, effect = { SNEAK_ATTACK = 65, TRICK_ATTACK = 87 }, recast = { ABILITY = 1 }, jobAbility = { TRICK_ATTACK = 76 }, settings = { main = {} } }
BotMoveTo = function(_, x, _, z) moves[#moves + 1] = { x = x, z = z } return true end
BotCombatMoveTo = BotMoveTo
BotAbility = function() end
BotIsMoving = function() return moving end
BotStop = function() end
BotFoesOn = function() return 0 end
BotFollow = function() end
GetAbility = function(id) return { getRecastID = function() return id end } end

run(src:match('(xi%.bots%.campTank = function.-\nend\n)'))
run(part('local thiefSpots = {}', 'local FLANK_ANGLES'))
run(part('xi.bots.CASTER = {', '-- (2026-11-30, Discord SprinklesAK) a bot that died with you'))

local function entity(id, job, x, z)
    local e = { id = id, job = job, x = x, z = z, vars = {}, rot = 0 }
    function e:getID() return self.id end
    function e:getMainJob() return self.job end
    function e:getSubJob() return 0 end
    function e:getMainLvl() return 75 end
    function e:getSubLvl() return 0 end
    function e:getPos() return { x = self.x, y = 0, z = self.z, rot = self.rot } end
    function e:getTarget() return self.target end
    function e:getWorldAngle(o)
        local raw = -math.atan2(o.z - self.z, o.x - self.x) * 128 / math.pi
        return (raw < 0 and math.ceil(raw) or math.floor(raw)) % 256
    end
    function e:getZoneID() return 1 end
    function e:isAlive() return true end
    function e:checkDistance(o) return math.sqrt((self.x - o.x) ^ 2 + (self.z - o.z) ^ 2) end
    function e:isBehind() return false end
    function e:hasRecast() return false end
    function e:hasStatusEffect() return false end
    function e:playsBySquadRules() return true end
    function e:getGambitsEnabled() return true end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    function e:setLocalVar(k, v) self.vars[k] = v end
    function e:getTP() return 0 end
    function e:lookAt() end
    return e
end

-- the monster at 0,0 looks along +x at the tank; you stand at 0,5
local crab, tank, me = entity(100, 1, 0, 0), entity(2, 7, 2, 0), entity(1, 1, 0, 5)
crab.target = tank
local thief = entity(3, 6, 1, -2)
thief.vars.SQUAD_SATA_MANAGED = 1
local function turn()
    moves, clock = {}, clock + 5
    return xi.bots.thiefTurn(thief, crab, me), moves[1]
end

-----------------------------------
-- Position: behind, with a Sneak Attack rule in the set
-----------------------------------
thief.vars.SQUAD_POSITION = 1
local moved, spot = turn()
check(not moved, 'Position "behind" while it prepares no Sneak Attack: a direction like everybody\'s (alliance_stand.lua, test_alliance_stand.lua)')
thief.vars.SQUAD_POSITION = 2
moved, spot = turn()
check(moved and spot ~= nil and spot.z > 1 and math.abs(spot.x) < 0.1, 'Position "Trick Attack partner": between the monster and me')
thief.vars.SQUAD_SATA_REQ, thief.vars.SQUAD_SATA_REQ_AT = 76, clock + 5
moved, spot = turn()
check(moved and spot ~= nil and spot.x > 2, 'its rule asks for Trick Attack: behind the tank, the Position waits')
thief.vars.SQUAD_SATA_REQ = 0
moved, spot = turn()
check(moved and spot ~= nil and spot.z > 1, '... and back to its Position after it')
thief.vars.SQUAD_POSITION = 0
check(turn() == false, 'Position "normal": the usual places')
thief.vars.SQUAD_POSITION = 1
crab.target = thief
check(turn() == false, 'the monster is on the Thief: there is no behind')
crab.target = tank
plans = false
moved, spot = turn()
check(moved and spot ~= nil and spot.x < -1 and math.abs(spot.z) < 0.1, 'without plans: "behind" is a place behind the monster (test_bots_behind_arc.lua)')
plans = true

-- The engine sets REQ and REQ_AT for a new rule. Lua owns the target of
-- the request, so an earlier cancellation must release that target too.
do
    local oldAbility = GetAbility
    xi.objType = { PC = 1 }
    GetAbility = function(id) return { getRecastID = function() return id == 76 and 66 or 64 end } end
    for _, id in ipairs({ 44, 76 }) do
        local member = entity(9, 6, 2.7, 0)
        local nextMob = entity(101, 1, 0, 0)
        nextMob.target = tank
        function member:getObjType() return xi.objType.PC end
        function member:hasRecast(_, recast) return recast == self.cd end
        local v = member.vars
        v.SQUAD_SATA_MANAGED, v.SQUAD_SATA_REQ, v.SQUAD_SATA_REQ_AT = 1, id, clock
        xi.bots.thiefTurn(member, crab, me)
        check(v.SQUAD_SATA_TGT == crab.id, 'ability first targets the crab ' .. id)
        member.cd = GetAbility(id):getRecastID()
        xi.bots.thiefTurn(member, crab, me)
        check(v.SQUAD_SATA_REQ == 0 and v.SQUAD_SATA_READY == 0 and v.SQUAD_SATA_TGT == 0,
            'a cooldown clears the old target and readiness ' .. id)
        member.cd, v.SQUAD_SATA_REQ, v.SQUAD_SATA_REQ_AT = nil, 76, clock
        xi.bots.thiefTurn(member, nextMob, me)
        check(v.SQUAD_SATA_READY == 76 and v.SQUAD_SATA_TGT == nextMob.id,
            'the first valid Trick Attack on a new enemy is ready ' .. id)
    end
    xi.objType, GetAbility = nil, oldAbility
end

-- Physical TA. A Warrior has hate but the assigned tank is on the opposite side.
do
    local pld = entity(4, 7, -2, 0)
    pld.vars.SQUAD_ROLE = 17
    function thief:getPartyWithTrusts() return { tank, pld, self } end
    local function ask()
        thief.vars.SQUAD_SATA_REQ, thief.vars.SQUAD_SATA_REQ_AT = 76, clock + 5
        return turn()
    end

    thief.x, thief.z = 2.7, 0
    moved, spot = ask()
    check(moved and spot and spot.x < -2, 'heads behind the designated tank, not the hate holder')
    check(thief.vars.SQUAD_SATA_READY == 0, 'not ready while still behind the Warrior')
    thief.x = -2.7
    ask()
    check(thief.vars.SQUAD_SATA_READY == 76, 'ready after reaching the designated tank')
    -- A tank changes direction but remains within two yalms of the thief.
    -- battleutils::areInLine still rejects the old angle.
    pld.z, moving = 0.65, true
    local previousMove, gaps = BotCombatMoveTo, {}
    BotCombatMoveTo = function(id, x, y, z, partner, gap)
        gaps[#gaps + 1] = gap or 0
        if gap then return false end
        return previousMove(id, x, y, z, partner)
    end
    moved, spot = ask()
    BotCombatMoveTo = previousMove
    check(thief.vars.SQUAD_SATA_READY == 0 and thief.vars.SQUAD_SATA_REQ == 76, 'moving out of line suspends readiness without cancelling')
    check(moved and spot and spot.z > 0.65, 'a small tank shift replans the path before arrival')
    check(gaps[1] == 0.5 and gaps[2] == 0, 'tries the smaller combat gap first and keeps the fallback if obstructed')
    thief.x, thief.z, moving = -2.66, 0.8645, false
    ask()
    check(thief.vars.SQUAD_SATA_READY == 76, 'ready when realigned with the moved tank')
    local bearing = crab.getWorldAngle
    function crab:getWorldAngle(who) return who == thief and 253 or 5 end
    ask()
    check(thief.vars.SQUAD_SATA_READY == 76, 'eight units across zero is in line')
    function crab:getWorldAngle(who) return who == thief and 253 or 6 end
    ask()
    check(thief.vars.SQUAD_SATA_READY == 0, 'nine units across zero is out of line')
    crab.getWorldAngle = bearing
    pld.x, pld.z, thief.x, thief.z = -3.5, 0, -2.7, 0
    moved, spot = ask()
    check(spot and spot.x < -3.5 and spot.x >= -4, 'a tank at maximum distance leaves the thief inside the four-yalm readiness check')
    pld.x = -5
    moved, spot = ask()
    check(moved and spot and spot.x > 2, 'out of reach, use the current front line')
    pld.x, pld.vars.SQUAD_ROLE = -2, 18
    moved, spot = ask()
    check(moved and spot and spot.x > 2, 'a non-tank role is not a candidate')
    pld.vars.SQUAD_ROLE = 1
    function pld:isAlive() return false end
    moved, spot = ask()
    check(moved and spot and spot.x > 2, 'a fallen tank is not a candidate')
    function pld:isAlive() return true end
    function pld:getZoneID() return 2 end
    moved, spot = ask()
    check(moved and spot and spot.x > 2, 'a remote tank is not a candidate')
    function pld:getZoneID() return 1 end
    tank.vars.SQUAD_ROLE = 1
    moved, spot = ask()
    check(moved and spot and spot.x > 2, 'an active designated tank keeps precedence')
    tank.vars.SQUAD_ROLE = 0
    thief.vars.SQUAD_SATA_MANAGED, thief.vars.SQUAD_POSITION = 0, 0
    thief.x = 2.7
    function thief:hasRecast(_, id) return id == 64 end
    moved, spot = turn()
    check(moved and spot and spot.x < -2, 'without a rule the same tank is used')
    local used, previousAbility = 0, BotAbility
    BotAbility = function() used = used + 1 end
    pld.x, thief.x, thief.z = -1, -1.7, 0.55
    moved, spot = turn()
    check(used == 0 and moved and spot and spot.z == 0, 'near the spot but off line: no automatic Trick Attack either')
    thief.z = 0
    turn()
    check(used == 1, 'automatic Trick Attack once on line')
    pld.x, thief.x = -3.5, -4.05
    moved, spot = turn()
    check(moved and spot and spot.x >= -3.85 and used == 1, 'just outside reach, keep closing with room for the movement tolerance')
    thief.x = -4
    turn()
    check(used == 2, 'automatic Trick Attack accepts the same four-yalm endpoint as the rule')
    thief.x = -3.4
    moved, spot = turn()
    check(moved and spot and spot.x < -3.5 and used == 2, 'on the near side of the tank, line up before acting')
    BotAbility = previousAbility
    thief.getPartyWithTrusts = nil
end

-----------------------------------
-- Range of a White Mage
-----------------------------------
local whm = entity(4, 3, -20, 0)
local far = { standOff = function() return 20 end }
local st = {}
local function stand(range, times)
    for _ = 1, times do
        clock = clock + 4
        xi.bots.backTurn(whm, st, me, crab, nil, range)
    end

    return st.space.want
end

check(stand(far, 8) == 20, 'Range 20: my White Mage stays at 20, though the tank is 22 yalms from it')
st = {}
whm.x = -15
check(stand({ standOff = function() return nil end }, 2) < 15 + 0.1, '(Range auto: its job\'s 15)')
tank.x = 5
st = {}
whm.x = -14
check(stand({ standOff = function() return nil end }, 4) < 15, 'Range auto: it still steps in to its Cure range')
plans = false
st = {}
whm.x = -20
check(stand(far, 8) < 20, 'without plans: as the release, it steps in from the Range too')

-----------------------------------
-- ... and steps in for a spell that does not reach from there
-----------------------------------
do
    local steps, follows, stops, casting = assert(loadstring('local partyPlay = ...\n' .. part('xi.bots.freshMarks = function', '-- (2026-12-06, the user: "are bots dying a lot') ..
        '\nreturn true')), nil, 0, false
    local range = 20
    local back = true
    steps({ standOff = function() return range end, stayBack = function() return back end })
    local fighting = true
    function whm:isEngaged() return fighting end
    function me:isEngaged() return fighting end
    plans = true
    GetPlayerByID = function(id) return id == tank:getID() and tank or nil end
    GetMobByID = function() return nil end
    BotFollow = function(_, whom, near) follows = { whom, near } end
    BotStop = function() stops = stops + 1 end
    BotHeal = function() end
    xi.animation = { HEALING = 33 }
    xi.bots.isCasting = function() return casting end
    function whm:getAnimation() return 0 end
    whm.x, tank.x = -24, 5
    st = {}
    check(xi.bots.castWalk(whm, st, me) == false and whm.vars.GAMBIT_CAST_STEPS == 1, 'a chosen Range: the engine is told that it may step in; nothing to reach: it stands')
    whm.vars.GAMBIT_CAST_TO, whm.vars.GAMBIT_CAST_AT, whm.vars.GAMBIT_CAST_NEAR = tank:getID(), clock, 240
    check(xi.bots.castWalk(whm, st, me) == true and follows[1] == tank and math.abs(follows[2] - 23.5) < 0.1, 'its Cure does not reach the tank 29 yalms away: it goes to 24 from it')
    whm.x, moving = -19, true
    check(xi.bots.castWalk(whm, st, me) == true and stops == 1, 'there it stands still for the cast')
    casting = true
    check(xi.bots.castWalk(whm, st, me) == true and stops == 1, 'and while it casts')
    casting, clock, moving = false, clock + 6, false
    check(xi.bots.castWalk(whm, st, me) == false, 'the cast is out: back to its Range')
    range = nil
    check(xi.bots.castWalk(whm, st, me) == false and whm.vars.GAMBIT_CAST_STEPS == 2, 'Range auto: it may step in too, not as far')
    -- (2026-12-19, the owner) without plans as well, at any Range
    range, plans = 20, false
    whm.vars.GAMBIT_CAST_AT, whm.x = clock, -24
    check(xi.bots.castWalk(whm, st, me) == true and whm.vars.GAMBIT_CAST_STEPS == 2, 'no plans: the Cure that does not reach is walked to')
    whm.vars.GAMBIT_CAST_TO, back = 0, false
    check(xi.bots.castWalk(whm, st, me) == false and whm.vars.GAMBIT_CAST_STEPS == 3, 'one that fights up close: only to help or to sleep (the engine)')
    for name, told in pairs({ stay = { mode = 'stay' }, mark = { markCamp = { x = 0, z = 0 } }, hold = { markHold = true } }) do
        check(xi.bots.castWalk(whm, told, me) == false and whm.vars.GAMBIT_CAST_STEPS == 0, 'told to stay (' .. name .. '): it stays')
    end
    fighting, st = false, {}
    xi.bots.castWalk(whm, st, me)
    check(whm.vars.GAMBIT_CAST_STEPS == 0, 'no fight, I may be on my way: nobody steps aside')
    clock = clock + 3
    xi.bots.castWalk(whm, st, me)
    check(whm.vars.GAMBIT_CAST_STEPS == 3, 'I stand still: now they do')
    me.x = 9
    xi.bots.castWalk(whm, st, me)
    check(whm.vars.GAMBIT_CAST_STEPS == 0, 'I walk on: no more')
    fighting, back = true, true
    -- (review) a turn that something else owns (weak and resting, a kite) does not come to castWalk: its engine must not wait for it
    plans = true
    xi.bots.castWalk(whm, st, me)
    whm.vars.SQUAD_REST_RULES = 1
    xi.bots.freshMarks(whm, me)
    check(whm.vars.GAMBIT_CAST_STEPS == 0 and whm.vars.SQUAD_REST_RULES == 1, 'each turn starts with no step-in: only targets in reach')
    xi.bots.castWalk(whm, st, me)
    st.requestUntil = clock + 9
    xi.bots.freshMarks(whm, me)
    check(xi.bots.castWalk(whm, st, me) == false and whm.vars.GAMBIT_CAST_STEPS == 0, 'nor while it does what I asked for')
    plans = false
    xi.bots.freshMarks(whm, nil)
    check(whm.vars.SQUAD_REST_RULES == 0, 'it left my party: no mark stays on it')
    check(src:find('local leader = realLeader(bot)\n    xi.bots.freshMarks(bot, leader)', 1, true) ~= nil, '(at the start of its turn, before anything can end it)')
end

print(string.format('test_bots_plain_places: %d passed, %d failed', passed, failed))
if failed > 0 then
    error('test_bots_plain_places failed')
end
