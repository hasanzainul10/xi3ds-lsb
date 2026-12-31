-- Realistic travel: the members of a player's party on their way (travel_party.lua, by call_timer.lua's hooks). First the
-- other two modes: nothing of it loads and every answer is the timed trip's or none. Then main.SQUAD_TRAVEL 2 on the generated
-- data: a call makes a trip by its route, a repeated one goes on; the player changes area, fights, stands in a battlefield, an
-- unknown area, a town, its Mog House; a member offline, fallen, left behind, lost, told to stay, dismissed, far off in the
-- player's area; the searches of one second; a fault in a trip. The pulls to the leader (pace.lua, nav_guard.lua) leave a
-- travelling member alone, and an invite no route reaches is declined (bots.lua). A fixed clock, stand-ins for the game; no
-- server.
--   luajit test_travel_party.lua <server root>
local serverRoot = assert(arg[1], 'usage: test_travel_party.lua <server root>')
package.path = string.format('%s/?.lua;%s', serverRoot, package.path)
local passed, failed = 0, 0
local realPrint = print

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        realPrint(string.format('FAIL: %s', label))
    end
end

print = function()
end

local clock = 1000000
os.time = function()
    return clock
end

function GetSystemTime()
    return clock
end

function VanadielTime()
    return clock - 1009810800
end

-- ---------------------------------------------------------------- the world
local cfg = { min = 5 }
package.preload['modules/custom/lua/squad_config'] = function()
    return { call_cooldown_min = cfg.min }
end

local laTheine, valkurm, westRonfaure, sandoria, selbina = 102, 103, 100, 230, 248
local people, offline = {}, {}
local told = {}

local function character(id, name, zone, x, y, z)
    local e =
    {
        id = id, name = name, zone = zone, pos = { x = x or 0, y = y or 0, z = z or 0, rot = 0 }, vars = {}, effects = {},
        engaged = false, hp = 1000, party = {}, level = 30, placed = {},
    }
    function e:getID()
        return self.id
    end

    function e:getName()
        return self.name
    end

    function e:getObjType()
        return 1
    end

    function e:getZoneID()
        return self.zone
    end

    function e:getZone()
        local town = self.zone == sandoria
        return {
            getTypeMask = function()
                return town and 1 or 0
            end,
        }
    end

    function e:getPos()
        return { x = self.pos.x, y = self.pos.y, z = self.pos.z, rot = 0 }
    end

    function e:setPos(px, py, pz, rot, zoneId)
        self.pos = { x = px, y = py, z = pz, rot = rot or 0 }
        self.zone = zoneId or self.zone
        table.insert(self.placed, { zone = self.zone, x = px })
    end

    function e:checkDistance(other)
        local o = other.getPos and other:getPos() or other
        local dx, dy, dz = o.x - self.pos.x, o.y - self.pos.y, o.z - self.pos.z
        return math.sqrt(dx * dx + dy * dy + dz * dz)
    end

    function e:getCharVar(k)
        return self.vars[k] or 0
    end

    function e:setCharVar(k, v)
        self.vars[k] = v
    end

    function e:getHPP()
        return self.hpp or 100
    end

    function e:getMaxMP()
        return 0
    end

    function e:getMPP()
        return 0
    end

    function e:isEngaged()
        return self.engaged
    end

    function e:hasEnmity()
        return false
    end

    function e:isAlive()
        return self.hp > 0
    end

    function e:getParty()
        return self.party
    end

    function e:getPartyWithTrusts()
        return self.party
    end

    function e:getAlliance()
        return self.party
    end

    function e:getMainLvl()
        return self.level
    end

    function e:printToPlayer(text)
        table.insert(told, text)
    end

    function e:hasStatusEffect(effect)
        return self.effects[effect] ~= nil
    end

    function e:addStatusEffect(effect, params)
        self.effects[effect] = params
    end

    function e:delStatusEffect(effect)
        self.effects[effect] = nil
    end

    function e:getPartySize()
        return #self.party
    end

    function e:getHP()
        return self.hp
    end

    function e:inMogHouse()
        return self.mog == true
    end

    function e:getPreviousZoneLineID()
        return self.line
    end

    -- the player's access (travel_ctx.lua)
    function e:getNation()
        return 0
    end

    function e:getRank()
        return 1
    end

    function e:getCurrentMission()
        return 0
    end

    function e:getMissionStatus()
        return 0
    end

    function e:hasCompletedMission()
        return false
    end

    function e:hasKeyItem()
        return false
    end

    function e:hasTeleport()
        return false
    end

    function e:getBattlefield()
        return self.fight
    end

    function e:getInstance()
        return self.instance
    end

    function e:getStatus()
        return self.status or 0
    end

    function e:isInEvent()
        return self.event == true
    end

    e.locals = {}
    function e:getLocalVar(key)
        return self.locals[key] or 0
    end

    function e:setLocalVar(key, value)
        self.locals[key] = value
    end

    people[id] = e
    return e
end

function GetPlayerByID(id)
    return people[id]
end

function BotIsBot(id)
    return id >= 16000000
end

function GetCharVar(id, k)
    return (offline[id] or {})[k] or 0
end

function SetCharVar(id, k, v)
    offline[id] = offline[id] or {}
    offline[id][k] = v
end

local moves, moving, rested = {}, {}, {}
local noWay = false
function BotTravelTo(id, x, y, z)
    if noWay then
        return 'none', 0, ''
    end

    moves[id] = moves[id] or {}
    table.insert(moves[id], { x = x, y = y, z = z })
    moving[id] = true
    return 'moving', 100, ''
end

-- (Al'Taieu: no route here begins with the warp scroll)
local home = { 33, 569, 0, 410, 1 } -- Al'Taieu, where no route here begins with the warp scroll
function BotHome(id)
    return unpack(home)
end

-- (asleep: the areas of a switched off expansion nobody has entered)
local asleep = {}
function GetZone(zone)
    return asleep[zone] == nil and {} or nil
end

-- (offline[id].place: where it is saved)
function BotSavedPlace(id)
    local place = (offline[id] or {}).place
    if place == nil then
        return 0, 0, 0, 0
    end

    return place.zone, place.x, place.y, place.z
end

function BotHeal(id, on)
    rested[id] = on
    return true
end

-- (bots.cpp nationHome)
local nationHomes = { [0] = { 232, -66.077, -4, -104.948 }, [1] = { 234, 39, 0, -43 }, [2] = { 241, 9, -2, 0 } }
function BotNationHome(nation)
    return unpack(nationHomes[nation])
end

function BotIsMoving(id)
    return moving[id] == true
end

function BotStop(id)
    moving[id] = false
end

xi =
{
    objType  = { PC = 1, TRUST = 4 },
    v2       =
    {
        party  = {},
        member = { heldBy = function() end },
        arena  =
        {
            closed = function(who) -- (fight.open: its fight has not begun)
                return who.instance ~= nil and 'instance' or who.fight ~= nil and not who.fight.open and 'begun' or nil
            end,
        },
    },
    msg      = { channel = { SYSTEM_3 = 29 } },
    status   = { DISAPPEAR = 2 },
    zoneType = { CITY = 1 },
    effect   = { SNEAK = 71, INVISIBLE = 69, MOUNTED = 252 },
    mount    = { CHOCOBO = 0 },
    settings =
    {
        main = { HOMEPOINT_TELEPORT = 1, ENABLE_SURVIVAL_GUIDE = 1, JEUNO_OP_WARP = 0, MOUNTS = 0 },
        map  = { BASE_SPEED = 40, MOUNT_SPEED = 80 },
    },
    teleport = { type = { HOMEPOINT = 1, SURVIVAL = 2 } },
    nation   = { SANDORIA = 0 },
    keyItem  = setmetatable({}, {
        __index = function(_, name)
            return name
        end,
    }),
    mission  =
    {
        log_id = { SANDORIA = 0, COP = 6 },
        area   = { [0] = 'sandoria', [6] = 'cop' },
        id     = { sandoria = { THE_HEIR_TO_THE_LIGHT = 15 }, cop = {} },
    },
}
dofile(string.format('%s/scripts/enum/zone.codegen.lua', serverRoot))

local backVar = '[Bot]BackAt'
local timer = require('modules/custom/lua/call_timer')
local you = character(1, 'You', valkurm, 138, -8, 97)
local ayame = character(16000001, 'Ayame', laTheine, 774, 28, -19)

local function mode(value)
    xi.settings.main.SQUAD_TRAVEL = value
    timer.forget()
end

-- ---------------------------------------------------------------- the other two modes: nothing of it loads
for _, case in ipairs({ { nil, 300 }, { 1, 300 }, { 7, 300 }, { 0, 0 } }) do
    mode(case[1])
    ayame.vars = {}
    local label = string.format('SQUAD_TRAVEL %s', tostring(case[1]))
    check(timer.realistic() == nil and timer.seconds(you) == case[2] and timer.maxTrip() == 1800, string.format('%s: a trip of %d s', label, case[2]))
    check(timer.arrive(you, ayame.id, laTheine) == 'travel' and ayame.vars[backVar] == clock + case[2], string.format('... %s: a call', label))
    check(timer.refusal(you, ayame.id, laTheine) == nil and timer.turn(ayame, you, {}) == nil, string.format('... %s: nothing refused, no turn', label))
end

mode(1)
ayame.vars = { [backVar] = clock + 300 }
check(timer.onWayAbout(you, ayame.id) == timer.about(300), 'timed: how long, no route')
you.zone = sandoria
check(timer.atOnce(you) and timer.seconds(you) == 0, 'timed: at once in a town')
you.zone = valkurm
check(package.loaded['modules/custom/lua/travel_party'] == nil and package.loaded['modules/custom/lua/bot_travel'] == nil and
    package.loaded['modules/custom/lua/travel_route'] == nil, 'no file of realistic travel is loaded')

-- a file that does not load: the timed trip, said once
package.preload['modules/custom/lua/travel_party'] = function()
    error('broken')
end

mode(2)
check(timer.realistic() == nil and timer.seconds(you) == 300 and timer.arrive(you, ayame.id, laTheine) == 'travel', 'realistic travel that does not load: timed')
package.preload['modules/custom/lua/travel_party'] = nil
package.loaded['modules/custom/lua/travel_party'] = nil

-- ---------------------------------------------------------------- realistic travel
mode(2)
local party = timer.realistic()
local travel = xi.botTravel
check(party ~= nil and timer.maxTrip() == timer.REAL_MAX_S, 'SQUAD_TRAVEL 2: travel_party.lua')
for minutes, want in pairs({ [0] = 300, [30] = 300 }) do
    cfg.min = minutes
    timer.forget()
    check(timer.seconds(you) == want, string.format('... the timer (%d min) is not used', minutes))
end

local st = { mode = 'follow' }
local function turn()
    clock = clock + 1
    return timer.turn(ayame, you, st)
end

local function reset(zone, x, y, z)
    travel.cancel(ayame.id, 'test')
    ayame.zone, ayame.pos, ayame.vars, ayame.placed, ayame.effects = zone, { x = x, y = y, z = z, rot = 0 }, {}, {}, {}
    ayame.hp, ayame.engaged = 1000, false
    st = { mode = 'follow' }
    told, moves[ayame.id], moving[ayame.id] = {}, {}, false
    clock = clock + 200
end

local field = { x = 61, y = -3.2, z = -151, rot = 0 }

-- a call
you.pos = field
reset(laTheine, 774, 28, -19)
check(timer.arrive(you, ayame.id, laTheine) == 'travel', 'a call from another area: travel')
local trip = travel.get(ayame.id)
check(trip ~= nil and trip.phase == 'away' and trip.to.zone == valkurm and #ayame.placed == 0, '... a trip, from where it stands')
check(ayame.vars[backVar] == clock + math.ceil(trip.res.total), '... [Bot]BackAt: the route\'s estimate')
local full, short = timer.onWayAbout(you, ayame.id), timer.onWayAbout(you, ayame.id, true)
check(full:find(short, 1, true) == 1 and full:find(trip.res.summary, 1, true) ~= nil and not short:find('(', 1, true),
    string.format('... "%s", for many "%s"', full, short))
clock = clock + 5
check(timer.arrive(you, ayame.id, laTheine) == 'travel' and travel.get(ayame.id) == trip, 'called again: the same trip goes on')
check(turn() == 'moves' and #moves[ayame.id] == 1 and ayame.effects[xi.effect.SNEAK] ~= nil, 'its turn: the travel layer walks it')
ayame.engaged = true
check(turn() == 'holds' and not moving[ayame.id], 'attacked: it holds (bots.lua fights back)')
ayame.engaged = false
check(turn() == 'moves', '... and goes on')
clock = ayame.vars[backVar] + 5
turn()
check(ayame.vars[backVar] > clock and ayame.zone == laTheine, 'its estimate is up: kept ahead, never put at the arrival')

-- you change area: planned again from where it stands
ayame.pos = { x = 600, y = 20, z = -100, rot = 0 }
you.zone, you.pos = westRonfaure, { x = -437, y = -20, z = -219, rot = 0 }
told = {}
check(turn() == 'moves' and trip.to.zone == westRonfaure and trip.res.from.x == 600, 'you changed area: planned again from where it stands')
check(ayame.vars[backVar] == clock + math.ceil(trip.res.total), '... [Bot]BackAt follows')
check(told[1] ~= nil and told[1]:find('Ayame changes course: about', 1, true) == 1, string.format('... you are told: %s', tostring(told[1])))
you.zone, you.pos = valkurm, field
ayame.pos = { x = 774, y = 28, z = -19, rot = 0 }

-- to the end (every move gets there at once)
local turns, zoned = 0, 0
repeat
    turns = turns + 1
    zoned = zoned + (turn() == 'ends' and 1 or 0)
    local list = moves[ayame.id]
    if moving[ayame.id] and list[#list] ~= nil then
        ayame.pos = { x = list[#list].x, y = list[#list].y, z = list[#list].z, rot = 0 }
        moving[ayame.id] = false
    end
until ayame.zone == valkurm or turns > 300
check(ayame.zone == valkurm and zoned == 1 and trip.phase == 'landing', string.format('it comes into your area by its route (%d turns, one zone change)', turns))
check(turn() == 'moves', '... and walks in')
check(told[#told] == 'Ayame has arrived in Valkurm Dunes.', string.format('... you are told: %s', tostring(told[#told])))
you.engaged = true
check(turn() == 'moves', 'you fight: it comes on all the same')
ayame.vars['[Bot]BackAt'] = clock - 5
check(xi.callTimer.walkInWait(ayame, you) == false and select(2, xi.callTimer.left(you, ayame.id)) == nil, '... its time has come: no fight holds it')
you.engaged = false
ayame.vars['[Bot]FellAt'] = clock - 500
ayame.pos = { x = you.pos.x + 1, y = you.pos.y, z = you.pos.z, rot = 0 }
check(turn() == nil and not travel.travelling(ayame.id) and ayame.vars[backVar] == 0, '... beside you: arrived, its trip over')
check(ayame.vars['[Bot]FellAt'] == 0 and ayame.effects[xi.effect.SNEAK] == nil, '... its fall too, Sneak off')

-- called, sent home before it set off, called again from further away: a new trip and a new estimate, not what is left of the old
reset(laTheine, 774, 28, -19)
timer.arrive(you, ayame.id, laTheine)
local fresh = ayame.vars[backVar] - clock
travel.cancel(ayame.id, 'left')
ayame.vars[backVar] = clock + 5
check(timer.arrive(you, ayame.id, laTheine) == 'travel' and travel.travelling(ayame.id) and ayame.vars[backVar] - clock == fresh,
    string.format('called again after its trip was dropped: %d s, not 5', ayame.vars[backVar] - clock))
trip, clock = travel.get(ayame.id), clock + 5
check(timer.arrive(you, ayame.id, laTheine) == 'travel' and travel.get(ayame.id) == trip and ayame.vars[backVar] - clock == fresh - 5,
    '... called once more on its way: the same trip goes on')

-- no way on from where it stands (the walking map is cut there): the timed trip
reset(laTheine, 774, 28, -19)
timer.arrive(you, ayame.id, laTheine)
noWay, turns = true, 0
repeat
    clock, turns = clock + 1, turns + 1
    turn()
until not travel.travelling(ayame.id) or turns > 600
check(not travel.travelling(ayame.id) and ayame.vars[backVar] > clock and turn() == nil and not travel.travelling(ayame.id),
    'no way on: the timed trip, not a wait without end')
check(told[#told]:find("^Ayame can't find its way in La Theine Plateau.*%. It will take a while longer%.$") ~= nil, string.format('... you are told: %s', told[#told]))
noWay = false

-- a call into a battlefield, an unknown area
reset(laTheine, 774, 28, -19)
you.zone = 146
local how, why = timer.arrive(you, ayame.id, laTheine)
check(how == 'refused' and why:find("can't join you in", 1, true) == 1 and not travel.travelling(ayame.id) and
    (ayame.vars['[Bot]CalledAt'] or 0) == 0, string.format('into a battlefield: refused, nothing noted: %s', tostring(why)))
check(timer.refusal(you, ayame.id, laTheine) == why, '... asked before the call: the same words')
you.zone = 9999
check(timer.arrive(you, ayame.id, laTheine) == 'travel' and not travel.travelling(ayame.id) and ayame.vars[backVar] == clock + 300,
    'an area the travel data does not know: the timed trip')

-- offline: planned from its area
you.zone, you.pos = valkurm, field
reset(laTheine, 774, 28, -19)
people[ayame.id], offline = nil, {}
check(timer.arrive(you, ayame.id, laTheine) == 'travel' and travel.travelling(ayame.id) and GetCharVar(ayame.id, backVar) > clock, 'offline: its trip starts')
people[ayame.id] = ayame
ayame.vars[backVar] = GetCharVar(ayame.id, backVar)
check(turn() == 'moves', '... and it goes on from where it logged in')
check(travel.get(ayame.id).res.from.x == 774 and travel.get(ayame.id).data.unseen == nil, '... planned again from there, once')

-- a fall: from its Home Point
reset(valkurm, 700, -8, 400)
ayame.hp, home = 0, { 231, 10, -0.2, 95, 0 }
local told231 = timer.homeTrip(ayame, you) - clock
home = { 33, 569, 0, 410, 1 }
check(turn() == nil and not travel.travelling(ayame.id), 'fallen: no trip while it lies there')
ayame.zone, ayame.pos, ayame.hp = 231, { x = 10, y = -0.2, z = 95, rot = 0 }, 1000
check(turn() == 'moves' and travel.get(ayame.id).res.from.zone == 231, '... at its Home Point: on its way from there')
check(ayame.vars[backVar] == clock + math.ceil(travel.get(ayame.id).res.total), '... [Bot]BackAt: by its route')
check(math.abs(told231 - travel.get(ayame.id).res.total) <= 1, '... as you were told when it fell')

-- lost again and again
reset(laTheine, 774, 28, -19)
timer.arrive(you, ayame.id, laTheine)
local step = travel.step
travel.step = function()
    return 'lost'
end

turns = 0
while travel.travelling(ayame.id) and turns < 10 do
    turns = turns + 1
    turn()
end

travel.step = step
check(turns == party.LOST_MAX + 1 and ayame.vars[backVar] == clock + 300, string.format('lost %d times in a row: the timed trip from there', turns))
check(turn() == nil and not travel.travelling(ayame.id), '... bots.lua\'s zone follow brings it')

-- a town is an area like any other
reset(laTheine, 774, 28, -19)
you.zone, you.pos = sandoria, { x = 0, y = -2, z = 40, rot = 0 }
check(not timer.atOnce(you) and timer.arrive(you, ayame.id, laTheine) == 'travel' and travel.get(ayame.id).to.zone == sandoria, 'you are in a town: a trip')

-- in your Mog House your position is the room's: it comes to the door
you.mog, you.pos = true, { x = 0, y = 0, z = 0, rot = 0 }
local door = party.spotOf(you)
check(door.door and math.abs(door.x - 162.591) < 0.01 and door.zone == sandoria, 'you are in your Mog House: its door')
reset(sandoria, 100, -2, 100)
check(timer.arrive(you, ayame.id, sandoria) == 'walk' and travel.travelling(ayame.id), '... from inside the town too')
turn()
ayame.pos = { x = door.x + 1, y = door.y, z = door.z, rot = 0 }
check(turn() == 'holds' and not travel.travelling(ayame.id) and turn() == 'holds', '... there it waits outside')
reset(sandoria, 100, -2, 100)
check(turn() == 'moves' and travel.travelling(ayame.id), 'one that was with you goes to the door')
you.zone, you.line = 235, 1634889082
check(party.spotOf(you).z > 0, 'two doors: the first')
you.line = 1668443514
check(party.spotOf(you).z < 0, '... the second')
you.mog = false

-- left behind
reset(sandoria, 160, -4, 160)
you.zone, you.pos = valkurm, field
check(turn() == 'moves' and travel.get(ayame.id).to.zone == valkurm, 'you left for another area without it: it makes the trip')
check(#told == 1 and told[1]:find('Ayame makes its own way to you', 1, true) == 1, string.format('... you are told: %s', tostring(told[1])))
reset(sandoria, 0, -4, 50)
you.zone, you.pos = 231, { x = 0, y = -2.3, z = -30, rot = 0 }
check(turn() == nil and not travel.travelling(ayame.id), 'close behind you at a zone line: right after you')
reset(249, 0, 0, 0)
you.zone = 221
check(turn() == nil and not travel.travelling(ayame.id), 'you are aboard a ship: along with you')
ayame.vars[backVar] = clock + 50
clock = clock + party.ASK_AGAIN_S
check(turn() == 'holds' and travel.get(ayame.id).phase == 'blocked' and told[#told]:find('It waits where it is', 1, true) ~= nil,
    '... called: it waits where it is')
local asks, plan = 0, travel.plan
travel.plan = function(...)
    asks = asks + 1
    return plan(...)
end

for _ = 1, party.ASK_AGAIN_S - 5 do
    turn()
end

check(asks == 0 and #told == 1, '... and does not look for a way each turn')
you.zone, you.pos = selbina, { x = 0, y = 0, z = 0, rot = 0 }
check(turn() == 'moves' and asks == 1, '... you landed: it comes')
travel.plan = plan

-- left behind with a Home Point in Bastok Markets
local altaieu, markets, spire, pashhow = home, { 235, -330, -15, -77, 1 }, 17, 109
home = markets
reset(spire, 0, 0, 0)
you.zone, you.pos = laTheine, { x = 420, y = 19, z = 20, rot = 0 }
check(turn() == nil and not travel.travelling(ayame.id), 'you left an arena no route leads out of: it comes along, no warp home')
reset(pashhow, -112, 24.5, -170)
you.zone, you.pos = 234, { x = 0, y = 0, z = 0, rot = 0 }
check(turn() == 'moves' and travel.get(ayame.id).res.stretches[1].how == 'scroll', '... where a way leads out, the scroll may be the faster')
home = altaieu

-- a trip dropped on the way goes on
reset(laTheine, 774, 28, -19)
you.zone, you.pos = valkurm, field
timer.arrive(you, ayame.id, laTheine)
st.mode = 'stay'
check(turn() == nil and not travel.travelling(ayame.id), 'told to stay: its trip ends')
st.mode = 'follow'
check(turn() == 'moves' and travel.get(ayame.id).to.zone == valkurm, '... to follow again: it goes on')

-- many at once: a few searches a second
reset(laTheine, 774, 28, -19)
you.zone, you.pos = valkurm, field
clock = clock + 1
for k = 1, travel.SEARCHES_PER_S do
    travel.plan({ zone = laTheine, x = 500 + k * 20, y = 20, z = -100 }, { zone = valkurm, x = 0, y = 0, z = 0 }, {}, clock)
end

check(timer.turn(ayame, you, st) == 'holds' and not travel.travelling(ayame.id), 'others look for their way this second: it waits its turn')
check(turn() == 'moves' and travel.travelling(ayame.id), '... and sets off')

-- far off in your area, and you came to it
reset(valkurm, 700, -8, 400)
check(turn() == nil and not travel.travelling(ayame.id), 'far off in your area, not called: as in the other modes')
check(timer.arrive(you, ayame.id, valkurm) == 'walk' and travel.travelling(ayame.id) and turn() == 'moves', '... called: it walks in')
you.pos = { x = 705, y = -8, z = 400, rot = 0 }
travel.get(ayame.id).phase = 'away'
check(turn() == nil and not travel.travelling(ayame.id), 'you came to it on its way: met')
you.pos = field

-- it follows you and you dropped off a ledge
reset(valkurm, field.x + 6, field.y - 5, field.z)
check(party.catchUp(you, ayame) and travel.travelling(ayame.id) and #told == 0, 'cut off from you: it sets off, no word said')
check(turn() == 'moves' and #ayame.placed == 0, '... on foot, not placed')
ayame.pos.x, ayame.pos.y = field.x + 1, field.y
check(turn() == nil and not travel.travelling(ayame.id), '... with you again')
ayame.pos.x, ayame.pos.y = field.x + 6, field.y - 5
check(not party.catchUp(you, ayame) and not travel.travelling(ayame.id), '... there again at once: the walk is no help')
clock = clock + party.ASK_AGAIN_S
check(party.catchUp(you, ayame) and timer.botVar(ayame.id, timer.BOT_BACK) == 0, '... later it tries again, and still counts as with you')
you.engaged = true
check(turn() == nil and not travel.travelling(ayame.id), '... you fight: the trip is over, it fights with you')
you.engaged = false
clock = clock + party.ASK_AGAIN_S
noWay = true
check(party.catchUp(you, ayame), '... no way down on foot')
local since = clock
while travel.travelling(ayame.id) and clock < since + 60 do
    clock = clock + 1
    turn()
end

check(clock - since <= travel.STUCK_S and #told == 0, '... it gives up soon, with no word and no way round by its scroll')
check(not party.catchUp(you, ayame), '... and is put behind you instead (pace.lua)')
noWay = false
clock = clock + party.ASK_AGAIN_S * 3
check(not party.catchUp(you, ayame), '... also later, as long as you stay there')
you.pos = { x = field.x + 9, y = field.y, z = field.z, rot = 0 }
check(party.catchUp(you, ayame), '... you went on: it tries again')
travel.cancel(ayame.id, 'test')
you.pos = field

-- it goes after you on foot, unless you ride; past the ledge, with a straight way to you, it follows again
do
    local access, planned = require('modules/custom/lua/travel_ctx'), nil
    local plan, guard = travel.plan, xi.navguard
    local mounts = xi.settings.main.MOUNTS
    xi.settings.main.MOUNTS = 1
    access.forget()
    travel.plan = function(from, to, ctx, now)
        planned = ctx
        return plan(from, to, ctx, now)
    end

    reset(valkurm, field.x + 6, field.y - 5, field.z)
    party.catchUp(you, ayame)
    check(planned ~= nil and not planned.mounts and not planned.chocoboLicense, 'you are on foot: so is it')
    local onFoot = planned.key
    reset(valkurm, field.x + 6, field.y - 5, field.z)
    you.effects = you.effects or {}
    you.effects[xi.effect.MOUNTED] = true
    party.catchUp(you, ayame)
    check(planned.mounts and planned.key ~= onFoot, 'you ride: it may ride, and the two ways are not mixed up')
    you.effects[xi.effect.MOUNTED] = nil

    local open = false
    xi.navguard = setmetatable({ segClear = function() return open end, walkClear = function() return open end }, { __index = guard })
    reset(valkurm, field.x + 30, field.y - 5, field.z)
    party.catchUp(you, ayame)
    ayame.pos.x = field.x + 20
    check(turn() == 'moves' and travel.travelling(ayame.id), 'the ledge is still between you: it goes on')
    open = true
    check(turn() == nil and not travel.travelling(ayame.id), 'a straight way to you: it follows again')

    xi.navguard, travel.plan, xi.settings.main.MOUNTS = guard, plan, mounts
    access.forget()
end

-- the game moves you: your members come along as in the other modes
local route = require('modules/custom/lua/travel_route')
local portal = { x = field.x + 200, y = field.y, z = field.z, rot = 0 }
reset(valkurm, field.x + 2, field.y, field.z)
turn()
check(not party.comesAlong(you), 'you stand there with it: nothing moved you')
you.pos = { x = field.x + 9, y = field.y, z = field.z, rot = 0 }
turn()
check(not party.comesAlong(you), '... you ran on: no')
you.pos = portal
check(turn() == nil and party.comesAlong(you), '... 191 yalms in a second, a portal: it comes along')
clock = clock + party.JUMP_KEEP_S + 1
check(not party.comesAlong(you), '... for a while only')
you.pos = field
turn()
you.pos = portal
clock = clock + party.JUMP_S + 5
turn()
check(not party.comesAlong(you), 'not looked at for some seconds: not known to be a portal')
you.pos = field

for _, inside in ipairs({ 'fight', 'instance' }) do
    reset(valkurm, field.x + 6, field.y - 5, field.z)
    check(party.catchUp(you, ayame) and travel.travelling(ayame.id), string.format('%s: it walks after you ...', inside))
    you[inside] = {}
    check(turn() == nil and not travel.travelling(ayame.id), '... you are inside: its trip ends, v2/arena.lua takes it in')
    ayame[inside] = you[inside]
    check(turn() == nil and party.comesAlong(you), '... both inside: it keeps up as in the other modes')
    you[inside] = nil
    check(turn() == nil and not travel.travelling(ayame.id), '... you are out and it is not: no trip')
    ayame[inside] = nil
end

reset(valkurm, 700, -8, 400)
check(timer.arrive(you, ayame.id, valkurm) == 'walk' and travel.travelling(ayame.id), 'called, it walks in ...')
turn()
you.fight = {}
you.pos = { x = 0, y = 0, z = 0, rot = 0 } -- (the arena is elsewhere on the map)
turn()
check(turn() == 'moves' and travel.travelling(ayame.id), '... you enter an arena in the open field: it goes on to where you did')
ayame.pos = { x = field.x + 3, y = field.y, z = field.z, rot = 0 }
local first, second = turn(), turn()
check(first == 'holds' and second == nil and ayame.vars[backVar] == 0 and not travel.travelling(ayame.id),
    string.format("... there: the rest is v2/arena.lua's matter (%s, %s)", tostring(first), tostring(second)))
you.fight, you.pos = nil, field

-- (Balga's Dais, and out of it to where the exit puts you)
you.zone, you.pos = 146, { x = 0, y = 0, z = 0, rot = 0 }
reset(146, 1, 0, 1)
check(route.closedArea(146) and not route.closedArea(valkurm) and turn() == nil and party.comesAlong(you), 'in an arena with you')
you.zone, you.pos = valkurm, field
check(turn() == nil and not travel.travelling(ayame.id) and #told == 0, '... you are put out of it: it comes along')

-- (Cloister of Frost: the exit puts you on the other side, and no way on foot joins the two. One that waited where you went in)
you.zone, you.pos = 203, { x = 500.9, y = -0.3, z = 528.1, rot = 0 }
reset(203, 502, -0.3, 528)
turn()
you.fight, you.pos = {}, { x = 0, y = 0, z = 0, rot = 0 }
turn()
you.fight, you.pos = nil, { x = -453, y = -20.4, z = -400, rot = 0 }
clock = clock + party.JUMP_KEEP_S * 2
check(turn() == nil and party.comesAlong(you) and not travel.travelling(ayame.id), 'you come out on the other side: it is put beside you, also later')
you.zone, you.pos = 204, { x = 245, y = -24.4, z = 60, rot = 0 }
check(turn() == nil and not travel.travelling(ayame.id) and #told == 0, '... and you leave by that side: it comes along')
you.zone, you.pos = valkurm, field

-- (a scene that ends in another area; one place is far from every route point, the other beside one)
local wild, crystal = { x = 700, y = -8, z = 400, rot = 0 }, nil
for _, point in ipairs(route.routePoints()) do
    if point.zone == westRonfaure and point.kind == 'entry' then
        crystal = { x = point.x + 3, y = point.y, z = point.z, rot = 0 }
    end
end

check(not route.nearPoint(valkurm, wild, party.LANDED_YALMS) and route.nearPoint(westRonfaure, crystal, party.LANDED_YALMS), 'the places of these tests')
for _, case in ipairs({
    { true, valkurm, wild, false, 'a scene puts you where no way of travel leads to: it comes along' },
    { false, valkurm, wild, true, 'you went there with no scene: it makes its own way' },
    { 'over', valkurm, wild, false, 'the scene was over a moment before you were gone: the same' },
    { true, westRonfaure, crystal, true, 'a scene that ends at a point of travel (a warp, a gate): it makes its own way' },
}) do
    you.zone, you.pos, you.event = laTheine, { x = 770, y = 28, z = -19, rot = 0 }, case[1] ~= false
    reset(laTheine, 774, 28, -19)
    check(turn() == nil, 'with you')
    if case[1] == 'over' then
        you.event = false
        turn()
    end

    you.zone, you.pos, you.event = case[2], case[3], false
    turn()
    check(travel.travelling(ayame.id) == case[4], case[5])
end

you.zone, you.pos = valkurm, field

-- a gate that leads into its own area: you are in no area for a while, and it was with you all the time
local function gate(to)
    reset(valkurm, field.x + 2, field.y, field.z)
    you.pos = field
    turn()
    clock = clock + 6 -- (bots.lua gives it no travel turn while you are in no area)
    you.locals = {}
    you.pos = to
    return turn()
end

check(gate(wild) == nil and party.comesAlong(you), 'a gate into its own area: it comes along')
clock = clock + party.JUMP_KEEP_S + 1
check(gate({ x = field.x + 9, y = field.y, z = field.z, rot = 0 }) == nil and not party.comesAlong(you), '... you come back where you were: nothing moved you')
you.pos = field

-- a Home Point inside the area
local hp = nil
for _, point in ipairs(route.routePoints()) do
    hp = hp or (point.zone == 231 and point.kind == 'hp' and point or nil)
end

you.zone, you.pos = 231, { x = hp.x + 200, y = hp.y, z = hp.z, rot = 0 }
reset(231, hp.x + 201, hp.y, hp.z)
turn()
you.pos = { x = hp.x + 2, y = hp.y, z = hp.z, rot = 0 }
turn()
check(not party.comesAlong(you), 'you warp to a Home Point of the same area: not moved by the game')
you.zone, you.pos = valkurm, field

-- You are in an arena, an instance or Dynamis (146: Balga's Dais, 185: Dynamis): one on its way goes on to
-- where you were last in the open
for _, inside in ipairs({ 146, 185 }) do
    you.zone, you.pos = valkurm, field
    reset(laTheine, 774, 28, -19)
    timer.arrive(you, ayame.id, laTheine)
    turn()
    you.pos, you.status = { x = 300, y = -124, z = 346, rot = 0 }, xi.status.DISAPPEAR -- (on its way there: the place is the next area's)
    turn()
    you.zone, you.pos, you.status, told = inside, { x = 0, y = 0, z = 0, rot = 0 }, nil, {}
    local trip = travel.get(ayame.id)
    check(turn() == 'moves' and travel.get(ayame.id) == trip and trip.to.zone == valkurm and #told == 0,
        string.format('on its way, you stand in area %d: it goes on to where you went in', inside))
    ayame.zone, ayame.pos = valkurm, { x = field.x + 4, y = field.y, z = field.z, rot = 0 }
    check(trip.to.x == field.x, '... the place in your last area, not the one in the next')
    travel.cancel(ayame.id, 'test')
    turn()
    check(ayame.vars[backVar] == 0 and turn() == nil, '... there: it has arrived, and comes in after you (bots.lua)')

    reset(231, 0, 0, 0)
    timer.homeTrip(ayame, you)
    check(turn() == 'moves' and travel.get(ayame.id).to.zone == valkurm, '... fallen there and at its Home Point: the same')
end

for _, inside in ipairs({ 'fight', 'instance' }) do
    you.zone, you.pos, you.fight, you.instance = valkurm, field, nil, nil
    reset(laTheine, 774, 28, -19)
    timer.arrive(you, ayame.id, laTheine)
    turn()
    you.zone, you.pos, told = 146, { x = 0, y = 0, z = 0, rot = 0 }, {}
    you[inside] = {}
    check(turn() == 'moves' and travel.get(ayame.id).to.zone == valkurm and #told == 1 and
        told[1] == 'Ayame goes on to where you went in and waits there. So do any others on their way.',
        string.format('shut in (%s): it goes on to where you went in, and you are told: %s', inside, tostring(told[1])))
    turn()
    check(#told == 1, '... once')
    travel.cancel(ayame.id, 'test')
    ayame.zone, ayame.pos = valkurm, { x = field.x + 4, y = field.y, z = field.z, rot = 0 }
    check(turn() == 'holds' and turn() == 'holds' and not travel.travelling(ayame.id), '... there it waits')
    if inside == 'fight' then
        you.fight.open = true
        check(turn() == nil, '... a fight that has not begun: it comes in')
        you.fight.open = nil
    end

    ayame.pos = { x = 700, y = -8, z = 400, rot = 0 }
    clock = clock + party.ASK_AGAIN_S
    check(turn() == 'moves' and travel.travelling(ayame.id), '... further off, with no trip: it goes there')
    travel.cancel(ayame.id, 'test')
    ayame.pos = { x = field.x + 4, y = field.y, z = field.z, rot = 0 }
    you[inside] = nil
    turn()
    check(turn() == nil, '... you are out in the arena\'s hall: it comes to you')
    you.zone, you.pos = valkurm, field
    check(turn() == nil and not travel.travelling(ayame.id), '... you come out where you went in: it is with you')
end

-- Promyvion-Holla: you went up a memory stream while it was on its way: it goes to where you left the first floor, and waits
-- there, also when you go on into the Spire (17)
do
    local floorOne, floorTwo = { x = -20, y = 0, z = 73, rot = 0 }, { x = -115, y = 0, z = 0, rot = 0 }
    you.zone, you.pos = 16, floorOne
    reset(16, 92, 0, 80)
    check(not route.pastFirstFloor(party.spotOf(you)) and timer.arrive(you, ayame.id, 16) == 'walk' and turn() == 'moves',
        'Promyvion: you are on the first floor: it walks over')
    you.pos = floorTwo
    check(route.pastFirstFloor(party.spotOf(you)) and turn() == 'moves' and #told == 1 and
        told[1]:find('Ayame goes on to where you went in and waits there', 1, true) == 1, '... you went up: it goes to where you did')
    for _ = 1, 200 do
        turn()
        local goal = moves[ayame.id][#moves[ayame.id]]
        ayame.pos = goal ~= nil and { x = goal.x, y = goal.y, z = goal.z, rot = 0 } or ayame.pos
    end

    check(turn() == 'holds' and not travel.travelling(ayame.id) and math.abs(ayame.pos.x - floorOne.x) <= party.DOOR_YALMS and
        ayame.vars[backVar] == 0 and #told == 1, string.format('... there it waits (%d, %d)', ayame.pos.x, ayame.pos.z))
    you.zone, you.pos = 17, { x = 0, y = 0, z = 0, rot = 0 }
    check(turn() == 'holds', '... you are in the Spire: it still waits')
    you.zone, you.pos = 16, floorOne
    check(turn() == nil, '... you come back down: it is with you')
    ayame.pos = { x = floorOne.x + 80, y = 0, z = floorOne.z, rot = 0 }
    you.pos = floorTwo
    check(turn() == nil, 'you go up while it is with you: it runs up after you')
    clock = clock + party.STREAM_S + 1
    check(turn() ~= nil, '... later it does not')
    travel.cancel(ayame.id, 'test')
    ayame.pos = { x = floorOne.x, y = 0, z = floorOne.z, rot = 0 }
    ayame.vars[backVar] = 0
    local sat = {}
    local heal = BotHeal
    BotHeal = function(_, on)
        sat[#sat + 1] = on
    end

    ayame.hpp = 60
    check(turn() == 'holds' and turn() == 'holds' and #sat == 2 and sat[1] and sat[2], '... it waits below, hurt: it sits')
    you.zone, you.pos = 17, { x = 0, y = 0, z = 0, rot = 0 }
    check(turn() == 'holds', '... you go on into the Spire: it waits')
    ayame.hpp = nil
    check(turn() == 'holds' and turn() == 'holds' and #sat == 4 and sat[3] and not sat[4], '... well again: it stands up')
    BotHeal = heal
    you.zone, you.pos = 16, floorOne
    turn()
    you.pos = floorTwo
    ayame.pos = { x = floorTwo.x + 3, y = 0, z = 0, rot = 0 }
    check(turn() == nil, 'one that went up with you: with you')
    you.zone, you.pos = 17, { x = 0, y = 0, z = 0, rot = 0 }
    clock = clock + party.STREAM_S + 1
    ayame.zone, ayame.pos = 17, { x = 2, y = 0, z = 0, rot = 0 }
    turn()
    you.zone, you.pos = 16, { x = 180, y = -2, z = -23, rot = 0 }
    check(turn() == nil and not travel.travelling(ayame.id), 'out of the Spire again, up there: it comes along')
    -- it reaches the place you went up from while the stream is still open: it was not with you, so it waits below
    you.pos = floorOne
    reset(16, 92, 0, 80)
    timer.arrive(you, ayame.id, 16)
    turn()
    you.pos = floorTwo
    turn()
    ayame.pos = { x = floorOne.x, y = 0, z = floorOne.z, rot = 0 }
    check(turn() == 'holds' and ayame.vars[backVar] == 0 and turn() == 'holds' and turn() == 'holds', 'late, with the stream still open: it waits below')
    -- everybody was with you on the way up; one falls and comes back while you are in the Spire
    you.pos = floorOne
    reset(16, 92, 0, 80)
    turn()
    you.zone, you.pos = 17, { x = 0, y = 0, z = 0, rot = 0 }
    timer.arrive(you, ayame.id, 16)
    turn()
    travel.cancel(ayame.id, 'test')
    ayame.pos = { x = floorOne.x, y = 0, z = floorOne.z, rot = 0 }
    ayame.vars[backVar] = clock + 5
    turn()
    clock = clock + 5
    check(turn() == 'holds' and turn() == 'holds', 'called while you are in the Spire: it waits on the first floor')
end

-- with a Hardcore floor after its fall it does not go in before that time
you.zone, you.pos = valkurm, field
reset(valkurm, field.x + 4, field.y, field.z)
turn()
you.zone, ayame.vars[backVar] = 185, clock + 90
local floorOf = timer.floor
timer.floor = function()
    return ayame.vars[backVar] > clock and ayame.vars[backVar] or 0
end

check(turn() == 'holds' and ayame.vars[backVar] > clock, 'at the way in before its Hardcore floor: it waits')
clock = clock + 90
turn()
timer.floor = floorOf
check(ayame.vars[backVar] == 0 and turn() == nil, '... and goes in after it')
you.zone, you.pos = valkurm, field

-- it was on its way when it came in with you: no longer on its way
reset(valkurm, 700, -8, 400)
you.zone, you.pos = valkurm, field
timer.arrive(you, ayame.id, valkurm)
you.fight, ayame.fight = {}, {}
check(turn() == nil and not travel.travelling(ayame.id) and ayame.vars[backVar] == 0, 'both in the battlefield: it has arrived')
you.fight, ayame.fight = nil, nil
ayame.fight = {}
check(not party.walkSafe(ayame, you), 'sent home inside a battlefield: it logs out there')
ayame.fight = nil

-- a fault in its trip ends it
reset(valkurm, 700, -8, 400)
timer.arrive(you, ayame.id, valkurm)
local walk = travel.walk
travel.walk = function()
    error('broken')
end

check(turn() == nil and not travel.travelling(ayame.id), 'an error in its trip: it ends, the member is not stuck on its way')
travel.walk = walk

-- a fault that lasts: the timed trip is over in its time, and no new trip is tried meanwhile
for _, why in ipairs({ 'error', 'lost' }) do
    reset(laTheine, 774, 28, -19)
    timer.arrive(you, ayame.id, laTheine)
    local step, tries = travel.step, 0
    travel.step = function()
        tries = tries + 1
        if why == 'error' then
            error('broken')
        end

        return 'lost'
    end

    local due = nil
    for _ = 1, 3000 do
        turn()
        if ayame.vars[backVar] <= clock then
            due = clock
            break
        end
    end

    check(due ~= nil and not travel.travelling(ayame.id) and tries <= party.LOST_MAX + 2, string.format('%s again and again: the timed trip, once (%d tries)', why, tries))
    travel.step = step
end

-- held up: said so, also when the time it was told is over
reset(laTheine, 774, 28, -19)
timer.arrive(you, ayame.id, laTheine)
travel.get(ayame.id).phase = 'blocked'
ayame.vars[backVar] = clock - 5
check(timer.onWayAbout(you, ayame.id) == 'held up, no way to you yet' and timer.onWayAbout(you, ayame.id, true) == 'held up, no way to you yet', 'held up: not "is on the way"')

-- you change area: what barred its way is still barred for a new plan, with a fresh number of ways round
reset(laTheine, 774, 28, -19)
timer.arrive(you, ayame.id, laTheine)
local trip = travel.get(ayame.id)
local barred = { zone = laTheine, from = { x = 774, z = -19 }, to = { x = 0, z = 0 }, till = clock + 100 }
trip.closed, trip.detours = { barred, { zone = laTheine, goal = true, till = clock + 100 }, { zone = laTheine, till = clock - 1 } }, 3
local planned = {}
travel.plan = function(_, _, ctx)
    planned[#planned + 1] = ctx.closed or {}
    return plan({ zone = laTheine, x = 774, y = 28, z = -19 }, { zone = westRonfaure, x = 0, y = 0, z = 0 }, nil, clock)
end

you.zone = westRonfaure
turn()
travel.plan = plan
check(planned[1] ~= nil and #planned[1] == 1 and planned[1][1] == barred and trip.detours == nil, 'a new plan keeps off the walk a monster bars')
you.zone, you.pos = valkurm, field

-- its player is gone
reset(laTheine, 774, 28, -19)
timer.arrive(you, ayame.id, laTheine)
turn()
local kept = you
you = nil
check(turn() == 'moves' and travel.travelling(ayame.id), 'no player to follow for a moment (it changes area): its trip stays')
local life = { place = { zone = sandoria, x = 0, y = -2, z = 40, rot = 9 } }
package.preload['modules/custom/lua/bots_life'] = function()
    return {
        homePlace = function()
            return life.place
        end,
    }
end

people[1] = nil
clock = clock + party.LEFT_S + 1
check(turn() == 'moves' and travel.travelling(ayame.id) and not travel.onErrand(ayame.id), '... nowhere (a long load): its trip stays')
people[1], you = kept, kept
check(turn() == 'moves' and travel.travelling(ayame.id), '... and goes on when you are back')
you, people[1] = nil, nil
turn()
clock = clock + party.GONE_S
turn()
check(not travel.travelling(ayame.id) or travel.onErrand(ayame.id), '... nowhere for long: its trip to you ends')
people[1], you = kept, kept
reset(laTheine, 774, 28, -19)
timer.arrive(you, ayame.id, laTheine)
turn()
you = nil
turn()
clock = clock + party.LEFT_S
check(turn() == 'moves' and travel.onErrand(ayame.id) and travel.get(ayame.id).to.zone == sandoria, '... sent home: it walks to a town of its nation')
check(turn() == 'moves', '... an errand of its own')
you = kept
check(turn() == 'moves' and not travel.onErrand(ayame.id), '... in a party again: the errand ends')
travel.cancel(ayame.id)
xi.v2.member.heldBy = function()
    return 1
end

reset(laTheine, 774, 28, -19)
turn()
travel.cancel(ayame.id)
you, clock = nil, clock + 1
turn()
clock = clock + party.LEFT_S
check(turn() == 'holds' and not travel.travelling(ayame.id), 'a squadmate sent home: no plans of its own until it logs out (squad_recruits.lua)')
local alone = ayame.party
st.hunt, ayame.party = {}, { ayame, kept }
check(turn() == nil and not travel.travelling(ayame.id), '... in a party a bot leads: it does what that party does')
st.hunt, ayame.party = nil, alone
local errand = travel.turn
travel.turn = function()
    return nil
end

travel.start(ayame.id, travel.plan({ zone = laTheine, x = 774, y = 28, z = -19 }, { zone = sandoria, x = 0, y = -2, z = 40 }, {}, clock), { own = true, now = clock })
check(travel.onErrand(ayame.id) and turn() == 'holds', '... its walk to a safe place is over: it stands until it logs out')
travel.turn = errand
travel.cancel(ayame.id)
you = kept

-- ---------------------------------------------------------------- what the reviews of 2026-12-26 found
-- it falls on its way: told, it starts again; the second time it stays at its Home Point until it is called again or you move on
reset(laTheine, 774, 28, -19)
timer.arrive(you, ayame.id, laTheine)
turn()
ayame.hp, told = 0, {}
turn()
turn()
check(#told == 1 and told[1] == 'Ayame fell in La Theine Plateau on its way to you. Unless raised, it starts again from its Home Point.', string.format('it falls: told once: %s', tostring(told[1])))
ayame.hp, ayame.zone, ayame.pos = 1000, westRonfaure, { x = -437, y = -20, z = -219, rot = 0 }
turn()
check(turn() == 'moves' and travel.travelling(ayame.id), '... from its Home Point it sets off again')
ayame.hp, told = 0, {}
turn()
check(not travel.travelling(ayame.id) and #told == 1 and told[1]:find('Ayame fell again on its way to you, in West Ronfaure', 1, true) == 1, string.format('it falls again: %s', tostring(told[1])))
ayame.hp, ayame.vars[backVar], ayame.pos = 1000, clock + 300, { x = 569, y = 0, z = 410, rot = 0 }
check(turn() == 'holds' and turn() == 'holds' and not travel.travelling(ayame.id) and ayame.vars[backVar] == 0, '... it stays there')
local writes, setVar = 0, timer.setBotVar
timer.setBotVar = function(...)
    writes = writes + 1
    return setVar(...)
end

turn()
timer.setBotVar = setVar
check(writes == 0, '... and writes nothing to the database every turn')
check(party.heldUp(ayame.id) ~= nil, '... and the lists say so')
check(timer.arrive(you, ayame.id, westRonfaure) == 'travel' and travel.travelling(ayame.id) and turn() == 'moves', '... called again: a new trip')
travel.get(ayame.id).data.falls, ayame.hp = 1, 0
turn()
ayame.hp, you.zone, you.pos = 1000, sandoria, { x = 0, y = -2, z = 40, rot = 0 }
check(turn() == 'moves' and travel.travelling(ayame.id), '... you are in another area: it tries again')
you.zone, you.pos = valkurm, field

-- called while it still lies there: it sets off from its Home Point; dismissed: nothing is kept
for _, how in ipairs({ 'called', 'dismissed' }) do
    reset(laTheine, 774, 28, -19)
    timer.arrive(you, ayame.id, laTheine)
    turn()
    travel.get(ayame.id).data.falls, ayame.hp = 1, 0
    turn()
    check(party.waitsForCall(ayame.id), 'down for the second time: it waits for a call')
    if how == 'called' then
        BotHomepoint = function()
        end

        ayame.isDead = function()
            return true
        end

        check(timer.releaseOnCall(ayame, you) == 'sent', '... called as it lies there: sent home')
        ayame.isDead = nil
        ayame.hp, ayame.zone, ayame.pos = 1000, westRonfaure, { x = -437, y = -20, z = -219, rot = 0 }
        check(turn() == 'moves' and travel.travelling(ayame.id), '... and on its way again from there')
    else
        timer.dismissed(ayame.id)
        ayame.hp = 1000
    end

    check(not party.waitsForCall(ayame.id) and party.heldUp(ayame.id) == nil, string.format('... %s: no longer waiting for a call', how))
end

-- raised where it fell for the second time: it goes on
reset(laTheine, 774, 28, -19)
timer.arrive(you, ayame.id, laTheine)
turn()
travel.get(ayame.id).data.falls, ayame.hp = 1, 0
turn()
ayame.hp, ayame.vars[backVar] = 1000, clock + 300
check(turn() == 'moves' and travel.travelling(ayame.id), 'raised after its second fall: it goes on from there')

-- called while offline in your own area: it walks in by the travel layer once it is there, hidden
reset(valkurm, 700, -8, 400)
people[ayame.id] = nil
timer.arrive(you, ayame.id, valkurm)
people[ayame.id] = ayame
check(turn() == 'moves' and travel.travelling(ayame.id) and ayame.effects[xi.effect.SNEAK] ~= nil, 'called while offline, far off in your area: a trip')
reset(valkurm, 700, -8, 400)
check(turn() == nil, '... one that only ran behind you keeps running')
st.mode = 'stay'
turn()
st.mode = 'follow'
check(turn() == 'moves' and travel.travelling(ayame.id), '... told to stay and then to follow: a trip')

-- offline in another area: the time from where it is saved, not from the best place of that area
offline[16000002] = { place = { zone = laTheine, x = 774, y = 28, z = -19 } }
local exact = party.wayTo(you, 16000002, laTheine).res
local there = travel.plan({ zone = laTheine, x = 774, y = 28, z = -19 }, { zone = valkurm, x = field.x, y = field.y, z = field.z }, exact.ctx, clock)
check(exact.ok and math.abs(exact.total - there.total) < 60, string.format('offline: planned from its saved place (%d s, %d s)', exact.total, there.total))
offline[16000002].place = { zone = westRonfaure, x = 0, y = 0, z = 0 }
check(party.wayTo(you, 16000002, laTheine).res.from.x ~= 774, '... a place saved in another area is not used')

-- no way on for now: it stays hidden, and rests when hurt
reset(laTheine, 774, 28, -19)
timer.arrive(you, ayame.id, laTheine)
turn()
local blockedTrip = travel.get(ayame.id)
blockedTrip.phase, blockedTrip.res, blockedTrip.leg, ayame.effects = 'blocked', nil, nil, {}
blockedTrip.data.askedAt = clock + 100
check(turn() == 'holds' and ayame.effects[xi.effect.INVISIBLE] ~= nil, 'no way on: its Sneak and Invisible are kept up')
ayame.hpp = 40
turn()
check(rested[ayame.id] == true, '... hurt, it rests')
ayame.hpp, rested[ayame.id] = nil, nil

-- one travelling beside it is attacked: it stands by it
reset(laTheine, 774, 28, -19)
timer.arrive(you, ayame.id, laTheine)
local bram = character(16000003, 'Bram', laTheine, 780, 28, -19)
local rat = { isAlive = function() return true end, x = 780 }
function rat.getPos()
    return { x = rat.x, y = 28, z = -19 }
end

xi.bots = { ATTACKER_RANGE = 15 }
bram.engaged, bram.getTarget = true, function()
    return rat
end

ayame.party = { ayame, bram }
check(turn() == 'moves', 'a member beside it fights, but does not travel: it goes on')
travel.start(bram.id, travel.plan({ zone = laTheine, x = 774, y = 28, z = -19 }, { zone = valkurm, x = 138, y = -8, z = 97 }, {}, clock), { now = clock })
check(turn() == 'holds' and travel.friendsFoe(ayame) == rat, 'a member travelling beside it is attacked: it holds, that monster is its foe')
ayame.engaged = true
turn()
moving[ayame.id] = true
check(turn() == 'holds' and moving[ayame.id], '... engaged, its steps up to the monster go on')
moving[ayame.id], ayame.engaged = false, false
rat.x = 900
check(turn() == 'moves', '... too far off: it goes on')
travel.cancel(bram.id)
ayame.party, people[bram.id] = { ayame }, nil

-- its timed trip, or a job's, while you are in Dynamis: as in the other modes, not a wait without end
reset(laTheine, 774, 28, -19)
turn()
you.zone, ayame.vars[backVar] = 185, clock + 60
party.timedInstead(ayame, you, 'lost')
clock = ayame.vars[backVar] + 10
check(turn() == nil, 'a timed trip, you are in Dynamis: over in its time')
you.zone, you.pos = valkurm, field
turn()

-- a fault that comes back every turn: one timed trip, over in its time
reset(laTheine, 774, 28, -19)
local realTurn, timedInstead, begun = party.turn, party.timedInstead, 0
party.turn = function()
    error('a fault')
end

party.timedInstead = function(...)
    local begins = timedInstead(...)
    begun = begun + (begins and 1 or 0)
    return begins
end

turn()
local due = ayame.vars[backVar]
for _ = 1, 30 do
    clock = clock + 1
    turn()
end

check(due > 0 and ayame.vars[backVar] == due and begun == 1, string.format('a fault every turn: its arrival stays (%d timed trips)', begun))
party.turn, party.timedInstead = realTurn, timedInstead

-- in your party although no way leads to you: it waits where it is and is not put beside you
reset(laTheine, 774, 28, -19)
local realWay = party.wayTo
party.wayTo = function(...)
    local way = realWay(...)
    way.res = { ok = false, reason = 'none', why = 'no way', total = 0, stretches = {} }
    return way
end

check(timer.arrive(you, ayame.id, laTheine) == 'refused' and (ayame.vars[backVar] or 0) == 0, 'no way: refused, nothing noted')
check(timer.arrive(you, ayame.id, laTheine, true) == 'refused' and ayame.vars[backVar] == clock, '... it joins all the same: it counts as called')
party.wayTo = realWay
check(turn() ~= nil and travel.travelling(ayame.id), '... so it sets off once a way is there')

-- many come at once: the first line, then one for the others
told = {}
reset(laTheine, 774, 28, -19)
local five = {}
for i = 1, 8 do
    five[i] = character(16000010 + i, string.format('Mate%d', i), laTheine, 774, 28, -19)
    timer.arrive(you, five[i].id, laTheine)
    local one = travel.get(five[i].id)
    one.onEvent(one, 'landing', { zone = valkurm })
end

check(#told == 1 and told[1] == 'Mate1 has arrived in Valkurm Dunes.', 'eight arrive together: the first is told at once')
clock = clock + party.GROUP_S + 1
turn()
check(told[2] == 'Also in Valkurm Dunes now: Mate2, Mate3, Mate4, Mate5, Mate6, Mate7 and 1 more.', string.format('... the others in one line: %s', table.concat(told, ' / ')))
clock, told = clock + 1, {}
for i = 1, 3 do
    local one = travel.get(five[i].id)
    one.onEvent(one, 'blocked', { res = { ok = false, reason = 'access', name = 'Arrapago Reef', why = 'needs a boarding permit' } })
end

clock = clock + party.GROUP_S + 1
turn()
check(told[1] == "Mate1 can't reach you in Arrapago Reef (needs a boarding permit). It waits where it is and comes when you are somewhere it can reach." and
    told[2] == 'It is the same for: Mate2, Mate3.', string.format('no way for many: told once, with the names: %s', table.concat(told, ' / ')))
for i = 1, 8 do
    travel.cancel(five[i].id)
    people[five[i].id] = nil
end

-- ---------------------------------------------------------------- bots.lua: an invite no route reaches is declined
local f = assert(io.open(string.format('%s/modules/custom/lua/bots.lua', serverRoot), 'rb'))
local botsSrc = f:read('*a')
f:close()
local function cut(from, to)
    local a = assert(botsSrc:find(from, 1, true), string.format('start not found: %s', from))
    local _, b = assert(botsSrc:find(to, a, true))
    return botsSrc:sub(a, b)
end

local lines = {}
local function tell(_, line)
    lines[#lines + 1] = line
end

xi.bots = xi.bots or {}
local onInvite = assert(loadstring(string.format('local tell, tele, state = ...\n%s\nreturn xi.bots.onInvite',
    cut('xi.bots.onInvite = function(bot, inviterName)', '\nend\n'))))(tell, nil, {})
local answers = {}
function BotAnswerInvite(_, yes)
    answers[#answers + 1] = yes
end

function GetPlayerByName(name)
    return name == 'You' and you or nil
end

ayame.timer = function()
end

reset(laTheine, 774, 28, -19)
you.zone = 146
onInvite(ayame, 'You')
check(answers[1] == false and lines[1]:find("Ayame can't join you in", 1, true) == 1, string.format('an invite into a battlefield: declined: %s', tostring(lines[1])))
you.zone = valkurm
onInvite(ayame, 'You')
check(answers[2] == true and travel.travelling(ayame.id), 'an invite from the field: accepted, on its way')

-- the way closes between its answer and its join
reset(laTheine, 774, 28, -19)
local join = assert(loadstring(string.format([[
local tell, state, joinTicket, joinLive, joinEnded, plansOn, BotJoinParty, BotMakeLeader, BotFollow, BotLeaveParty = ...
%s
return joinAskedParty]], cut('local function joinAskedParty(bot, from, after)', '\n    tryJoin(1)\n    return true\nend\n'))))(
    tell, {}, {}, {}, function() end, function() return false end, function() return true end, function() end, function() end, function() end)
ayame.getPartyLeader = function()
    return nil
end

you.getPartyLeader = ayame.getPartyLeader
BotTell = function()
end

local refusal = timer.refusal
timer.refusal = function()
    return nil
end

you.zone, lines = 146, {}
local toldWay = nil
join(ayame, 'You', function(value)
    toldWay = value
end)
check(toldWay == true and #lines == 1 and lines[1]:find("Ayame can't join you in", 1, true) == 1, 'refused at its join: told why, and nothing more')
timer.refusal, lines = refusal, {}
join(ayame, 'You')
check(#lines == 1 and lines[1]:find("Ayame can't join you in", 1, true) == 1, 'asked by tell: told why, it does not join')

-- logged out in an area that sleeps now: it comes back at its Home Point, and its way is planned from there
offline[ayame.id] = { place = { zone = laTheine, x = 774, y = 28, z = -19 } }
local from = travel.placeOf(ayame.id, laTheine)
check(from.zone == laTheine and from.x == 774, 'logged out in an area that is awake: from its saved place')
asleep[laTheine] = true
from = travel.placeOf(ayame.id, laTheine)
check(from.zone == home[1] and from.x == home[2] and from.home.zone == home[1], '... in one that sleeps: from its Home Point')
asleep[home[1]] = true
from = travel.placeOf(ayame.id, laTheine)
check(from.zone == 234 and from.x == 39, '... its Home Point sleeps too: from the crystal of its nation')
asleep = {}
check(travel.placeOf(ayame.id, 0).zone == home[1], '... in area 0: from its Home Point')
offline[ayame.id] = nil

-- ---------------------------------------------------------------- sent home, a squadmate walks to a safe place and logs out there
do
    local id, mate = 17000060, {}
    local errand, starts, over, walks = true, 0, 0, true
    local sat, sits, refuses, room, arena, instance, pet = 0, false, false, false, nil, nil, nil
    local was = { party.walkSafe, travel.onErrand, travel.cancel, BotHeal, xi.effect, xi.job }
    party.walkSafe = function()
        starts = starts + 1
        return walks
    end

    travel.onErrand = function()
        return errand
    end

    travel.cancel = function()
        over = over + 1
    end

    BotHeal = function(_, down)
        if not down then
            sits = false
            return true
        end

        sat, sits = sat + 1, not refuses
        return sits
    end

    xi.effect, xi.job = { HEALING = 0 }, { SMN = 15 }
    function mate:inMogHouse()
        return room
    end

    function mate:getBattlefield()
        return arena
    end

    function mate:getInstance()
        return instance
    end

    function mate:getMainJob()
        return 15
    end

    function mate:getPet()
        return pet
    end

    function mate:despawnPet()
        pet = nil
    end

    function mate:hasStatusEffect(effect)
        return effect == 0 and sits
    end

    local function logsOff(r, now)
        return party.logsOff(id, mate, you, r, now)
    end

    local longest = 1000 + party.WALK_OFF_S
    local r = { sent = true }
    check(logsOff(r, 1000) and logsOff(r, 1010) and starts == 1, 'dismissed: it walks to a safe place, set off once')
    check(sat == 0 and logsOff(r, longest) and over == 1 and sat == 1, '... never longer than WALK_OFF_S: its walk ends, it sits down')
    errand = false
    check(logsOff(r, longest + party.LOG_OUT_S - 1) and sat == 1, '... it sits for LOG_OUT_S')
    check(not logsOff(r, longest + party.LOG_OUT_S) and r.sitsTill == nil, '... then it logs out')
    errand, r = true, { sent = true }
    logsOff(r, 1000)
    party.staysOn(id, r)
    check(over == 2 and r.walkOff == nil, '... called again on the way: its walk ends')
    r = { sent = true }
    logsOff(r, 1000)
    errand = false
    check(logsOff(r, 1010) and r.sitsTill == 1010 + party.LOG_OUT_S, '... there (its errand over): it sits down')
    sits = false
    check(not logsOff(r, 1012), '... hit there: it logs out at once')
    walks, r, pet = false, { sent = true }, {}
    check(logsOff(r, 1000) and pet == nil, 'safe where it stands, or no way: it sits down there, its avatar goes')
    party.staysOn(id, r)
    check(r.sitsTill == nil and r.walkOff == nil and not sits, '... called again: it stands up and stays')
    arena = {}
    check(not logsOff({ sent = true }, 1000), 'in a battlefield: at once')
    arena, instance = nil, {}
    check(not logsOff({ sent = true }, 1000), 'in an instance: at once')
    instance, room = nil, true
    check(not logsOff({ sent = true }, 1000), 'in a Mog House: at once')
    room, refuses = false, true
    check(not logsOff({ sent = true }, 1000), 'it cannot sit (dead, poisoned): at once')
    refuses, errand, walks, r = false, true, 'busy', { sent = true }
    check(logsOff(r, 1000) and r.sent, 'others look for their way: it asks again')
    check(not logsOff({}, 1000) and not party.logsOff(id, nil, you, { sent = true }, 1000), 'not sent home, or no body: at once')
    party.walkSafe, travel.onErrand, travel.cancel, BotHeal, xi.effect, xi.job = unpack(was)
end

realPrint(string.format('test_travel_party: %d passed, %d failed', passed, failed))
