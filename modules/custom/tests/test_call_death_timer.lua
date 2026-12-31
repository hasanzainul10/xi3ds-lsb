-- The call/death timer as travel time (2026-12-19, the owner's travel-time decisions, the fixed delay):
-- modules/custom/lua/call_timer.lua, the town clear (late/call_timer_town.lua), its use in squad_recruits.lua (R.call, a
-- fall), bots.lua (backReady, the dead branch's trip home, an invite, an offline friend's log in), alliance_form.lua
-- (summon), squad.lua (V2 call dispatch) and the Dynamis re-entry rule (late/dynamis_squad_mates.lua, Q1). A
-- fixed clock, stand-ins for the game; no server, no database.
--   luajit test_call_death_timer.lua <server root>
local SERVER = assert(arg[1], 'usage: test_call_death_timer.lua <server root>')
package.path = string.format('%s/?.lua;%s', SERVER, package.path)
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

print = function() end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()
    return (text:gsub('\r\n', '\n'))
end

local function cut(text, from, to, name)
    local a = assert(text:find(from, 1, true), name .. ': start not found')
    local _, b = text:find(to, a, true)
    assert(b, name .. ': end not found')
    return text:sub(a, b)
end

local clock = 1000000
os.time = function()
    return clock
end

local STATE = string.format('%s/test_call_death_timer_state.lua', os.getenv('TEMP') or '.')
local function clean()
    for _, ending in ipairs({ '', '.bak', '.tmp' }) do
        os.remove(string.format('%s%s', STATE, ending))
    end
end

clean()

-- ---------------------------------------------------------------- the world
local cfg = { min = 5 }
package.preload['modules/custom/lua/squad_config'] = function() return { call_cooldown_min = cfg.min } end

local people, offline, cards = {}, {}, {} -- online characters; offline characters' vars; [bot id] = { mate, owner }
local CITY, FIELD = 230, 100

local function character(id, name, zone)
    local e = { id = id, name = name, zone = zone, vars = {}, engaged = false, hate = false, hp = 1000, party = {}, alliance = {} }
    function e:getID() return self.id end
    function e:getName() return self.name end
    function e:getObjType() return 1 end
    function e:getZoneID() return self.zone end
    function e:getZone()
        local town = self.zone == CITY
        return { getTypeMask = function() return town and 1 or 0 end }
    end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:setCharVar(k, v) self.vars[k] = v end
    function e:isEngaged() return self.engaged end
    function e:hasEnmity() return self.hate end
    function e:getHP() return self.hp end
    function e:isDead() return self.hp == 0 end
    function e:isAlive() return self.hp > 0 end
    function e:getParty() return self.party end
    function e:getPartyWithTrusts() return self.party end
    function e:getAlliance() return #self.alliance > 0 and self.alliance or self.party end
    function e:getPos() return { x = 0, y = 0, z = 0, rot = 0 } end
    function e:printToPlayer() end
    function e:getPreviousZone() return self.prev or 0 end
    e.locals = {}
    function e:getLocalVar(k) return self.locals[k] or 0 end
    function e:setLocalVar(k, v) self.locals[k] = v end
    people[id] = e
    return e
end

function GetPlayerByID(id) return people[id] end
function BotIsBot(id) return id >= 16000000 end
function GetCharVar(id, k) return (offline[id] or {})[k] or 0 end
function SetCharVar(id, k, v)
    offline[id] = offline[id] or {}
    offline[id][k] = v
end

xi = {
    objType = { PC = 1, TRUST = 4 },
    msg = { channel = { SYSTEM_3 = 29 } },
    zoneType = { CITY = 1 },
    v2 = {
        member = {
            cardOf = function(e)
                local id = type(e) == 'number' and e or e:getID()
                local c = cards[id]
                if c then
                    return c.mate, c.owner
                end
                return nil
            end,
            heldBy = function(e)
                local id = type(e) == 'number' and e or e:getID()
                return cards[id] and cards[id].owner or nil
            end,
        },
    },
}

local T = require('modules/custom/lua/call_timer')
check(xi.callTimer == T, 'call_timer.lua is xi.callTimer')
local function setTimer(min)
    cfg.min = min
    T.forget()
end

local you = character(21, 'You', FIELD)
local MATE = { mate = 7 }

local BACK = T.BOT_BACK
local body = character(16000020, 'Zelda', FIELD + 9)
local bot = character(16000030, 'Hollow', FIELD + 5)
local pt1 = character(16000031, 'Pt1', FIELD)
local pt2 = character(16000040, 'Pt2', FIELD)
local far = character(16000041, 'Far', FIELD + 1)
cards[body.id] = { mate = 7, owner = you.id }
xi.recruits = { bodyOf = function(ownerId, mateId) return (ownerId == you.id and mateId == 7) and body.id or nil end }

-- ---------------------------------------------------------------- 1. a call in the field: accepted, and it travels
check(T.seconds(you) == 300 and T.baseSeconds() == 300, 'the launcher\'s 5 minutes')
check(select(2, T.left(you, bot)) == nil, 'never called: no trip')
local how = T.arrive(you, bot.id, FIELD + 5)
local left, why = T.left(you, bot)
check(how == 'travel' and bot.vars[BACK] == clock + 300 and bot.vars['[Bot]CalledAt'] == clock and left == 300 and why == 'travel',
    'called in the field from another area: on its way, it arrives in 5 minutes ([Bot]BackAt), its call noted')
clock = clock + 100
check(T.arrive(you, bot.id, FIELD + 5) == 'travel' and bot.vars[BACK] == clock - 100 + 300 and T.left(you, bot) == 200,
    'called again while on its way: its trip is not restarted')
clock = clock + 200
left, why = T.left(you, bot)
check(left == 0 and why == nil, 'its trip is over: it may arrive')
you.engaged = true
left, why = T.left(you, bot)
check(left == 1 and why == 'fight', 'its trip is over and you fight: it waits for the end of the fight (a called member too)')
clock = clock + 30
you.party = { you, bot }
check(T.arrive(you, bot.id, FIELD + 5) == 'travel' and bot.vars[BACK] == clock - 30, '... called again meanwhile (it is in your party): its trip is not made longer')
you.party = {}
check(T.arrive(you, bot.id, FIELD + 5) == 'travel' and bot.vars[BACK] == clock + 300,
    '(review) kicked while its trip was due, invited again: a full trip, not an arrival booked in advance')
bot.vars[BACK] = clock - 30
clock = clock + T.FIGHT_HOLD_S
check(select(2, T.left(you, bot)) == nil, 'a trip due more than T.FIGHT_HOLD_S ago: no fight hold (never stuck)')
check(T.arrive(you, bot.id, FIELD + 5) == 'travel' and bot.vars[BACK] == clock + 300, '... and a call then is a new trip')
you.engaged = false
T.dismissed(bot.id)
check(bot.vars[BACK] == 0, 'dismissed: its trip ends at once')
check(T.arrive(you, bot.id, FIELD + 5) == 'travel' and bot.vars[BACK] == clock + 300, 'called again after a dismiss: a full trip')
check(T.arrive(you, bot.id, FIELD) == 'walk' and bot.vars[BACK] == 0, 'in your area: it walks over, no trip (one it had ends)')
check(T.about(300) == 'about 5 min' and T.about(120) == 'about 2 min' and T.about(90) == 'about 2 min' and T.about(59) == 'under a minute',
    'the trip in plain words')
bot.vars[BACK], bot.vars[T.BOT_TRIP] = clock + 200, clock + 200
T.dismissed(bot.id)
check(bot.vars[BACK] == clock + 200, 'a dismiss leaves a job-change trip alone')
bot.vars = {}

-- ---------------------------------------------------------------- 2. timer 0: no trip, but a fight is waited out
setTimer(0)
check(T.arrive(you, bot.id, FIELD + 5) == 'travel' and bot.vars[BACK] == clock and select(2, T.left(you, bot)) == nil,
    'timer 0: due at once')
you.engaged = true
check(select(2, T.left(you, bot)) == 'fight', 'timer 0, you fight: it still waits out the fight')
you.engaged = false
you.hate = true
check(select(2, T.left(you, bot)) == 'fight', 'a monster has you on its list: a fight too')
you.hate = false
bot.vars = {}
setTimer(5)

-- ---------------------------------------------------------------- 3. whose fight counts
you.party = { you, body, bot, pt1 }
you.alliance = { you, body, bot, pt1, pt2, far }
bot.vars[BACK] = clock - 10
body.zone = FIELD
for _, who in ipairs({ { body, 'a squadmate\'s body' }, { pt1, 'a bot player' }, { pt2, 'a member of party 2 of the alliance' } }) do
    who[1].engaged = true
    check(select(2, T.left(you, bot)) == 'fight', string.format('%s fights in your area: a fight', who[2]))
    who[1].engaged = false
end

body.zone = FIELD + 9
bot.engaged = true
check(select(2, T.left(you, bot)) == nil, 'the member on its way fights where it is: no fight here')
bot.engaged = false
far.engaged = true
check(select(2, T.left(you, bot)) == nil, 'an alliance member fighting in another area: no fight here')
far.engaged = false
bot.vars = {}
check(T.who(you, body).mate == 7 and T.who(you, bot).bot == bot.id, 'a body\'s call and fall are its squad row\'s, a bot player\'s its own')
check(T.bodyOf(you, MATE) == body.id and T.bodyOf(you, { mate = 99 }) == nil, 'a squad row travels as its body')

-- ---------------------------------------------------------------- 4. a fall: the trip home starts when it heads home
check(T.homeTrip(body, you) == clock + 300 and body.vars[BACK] == clock + 300 and you.vars.SQUAD_FELL_7 == clock and body.vars[T.HOME_TRIP] == 1,
    'a fallen squadmate heads home: its trip back starts now (5 minutes), its fall noted on its squad row, the trip flagged')
clock = clock + 100
check(T.left(you, MATE) == 200, 'the squad row\'s trip is its body\'s')
T.arrived(you, body)
check(you.vars.SQUAD_FELL_7 == 0 and body.vars[BACK] == 0, 'back with you (T.arrived): its fall and its trip are over')
body.vars[BACK], body.vars[T.BOT_TRIP] = clock + 50, clock + 50
T.arrived(you, body)
check(body.vars[BACK] == clock + 50, '... not a job-change trip')
body.vars = {}
T.homeTrip(bot, you)
check(bot.vars['[Bot]FellAt'] == clock and bot.vars[BACK] == clock + 300, 'a bot player: its fall kept on itself')
T.raised(you, bot)
check(bot.vars['[Bot]FellAt'] == 0, 'a Raise where it fell: no trip home')
local lone = character(16000090, 'Lone', FIELD + 3)
T.homeTrip(lone, nil)
check(lone.vars[BACK] == clock + 300, 'no player found (its player relogging as it heads home): the launcher\'s timer')
bot.vars = {}
you.zone = CITY
T.homeTrip(bot, you)
check(bot.vars[BACK] == clock, 'its player is in a town: no trip')
you.zone = FIELD
bot.vars = {}

-- ---------------------------------------------------------------- 5. Iron, Steel, Silver: 2 minutes after a fall at least
setTimer(0)
for mode = 1, 6 do
    you.vars['[HC]Mode'] = mode
    bot.vars = {}
    T.homeTrip(bot, you)
    local floor = (mode >= 1 and mode <= 3) and 120 or 0
    check(bot.vars[BACK] == clock + floor, string.format('timer 0, [HC]Mode %d: a trip of %d s after a fall', mode, floor))
end

you.vars['[HC]Mode'] = 2
you.zone = CITY
bot.vars = {}
T.homeTrip(bot, you)
check(bot.vars[BACK] == clock + 120, 'Steel in a town: the 2 minutes hold')
for _, case in ipairs({ { perma = 1, floor = 120 }, { perma = 0, floor = 0 } }) do
    you.vars['[HC]Mode'], you.vars['[HC]Perma'], bot.vars = 4, case.perma, {}
    T.homeTrip(bot, you)
    check(bot.vars[BACK] == clock + case.floor, string.format('Randomized, [HC]Perma %d: %d s after a fall (permadeath falls like Silver)', case.perma, case.floor))
end

you.vars['[HC]Mode'], you.vars['[HC]Perma'], you.zone = 1, 0, FIELD
bot.vars = {}
T.homeTrip(bot, you)
clock = clock + 30
T.dismissed(bot.id)
check(T.arrive(you, bot.id, FIELD + 5) == 'travel' and bot.vars[BACK] == clock - 30 + 120,
    'Iron, timer 0: dismissed and called 30 s after a fall: its 2 minutes still hold')
you.zone = CITY
check(T.arrive(you, bot.id, FIELD + 5) == 'town' and bot.vars[BACK] == clock - 30 + 120, 'Iron, called in a town: 2 minutes from the fall')
clock = clock + 100
T.arrive(you, bot.id, FIELD + 5)
check(bot.vars[BACK] == 0, 'Iron, the 2 minutes are over: at once')
you.zone, you.vars['[HC]Mode'] = FIELD, 0
bot.vars = {}
setTimer(5)

-- ---------------------------------------------------------------- 6. towns: no trip
you.zone = CITY
check(T.seconds(you) == 0 and T.arrive(you, bot.id, FIELD + 5) == 'town' and (bot.vars[BACK] or 0) == 0, 'in a town a call comes at once')
check(T.baseSeconds() == 300, '... the launcher\'s value is unchanged (a bot\'s job trip)')
bot.vars[BACK], bot.vars[T.BOT_TRIP] = clock + 200, clock + 200
T.arrive(you, bot.id, FIELD + 5)
check(bot.vars[BACK] == clock + 200, '... a bot on a job-change trip goes on with it')
you.zone = FIELD
bot.vars = {}

-- ---------------------------------------------------------------- 7. entering a town ends every running trip
local onGameIn = nil
Module = { new = function() return { addOverride = function(_, name, fn) if name == 'xi.player.onGameIn' then onGameIn = fn end end } end }
package.preload['modules/module_utils'] = function() return true end
super = function() return nil end
assert(loadfile(string.format('%s/modules/custom/late/call_timer_town.lua', SERVER)))()
check(type(onGameIn) == 'function', 'call_timer_town.lua wraps xi.player.onGameIn')

local MATE2, RECRUIT = 8, 16000050 -- a squad row out of the party; a recruit that is offline
local classicOnly = false
function GetSquad() return { { id = 7, slot = 1, name = 'Zelda' }, { id = MATE2, slot = 2, name = 'Ayame' } } end
xi.recruits = {
    loadState = function() return { [body.id] = { owner = you.id, mate = 7 }, [RECRUIT] = { owner = you.id, mate = 0 } } end,
    comesNew = function() return not classicOnly end,
    bodyOf = function(ownerId, mateId) return (ownerId == you.id and mateId == 7) and body.id or nil end,
}
local function stampAll(fell)
    you.vars.SQUAD_CALLED_7, you.vars.SQUAD_FELL_7 = clock, fell
    you.vars['SQUAD_CALLED_' .. MATE2] = clock
    body.vars[BACK] = fell + 300
    bot.vars['[Bot]CalledAt'], bot.vars['[Bot]FellAt'], bot.vars[BACK] = clock, fell, fell + 300
    offline[RECRUIT] = { ['[Bot]CalledAt'] = clock, [BACK] = clock + 300 }
end

stampAll(clock)
onGameIn(you, false, true)
check(you.vars.SQUAD_CALLED_7 == clock and body.vars[BACK] == clock + 300, 'zoning in the field: nothing ends')
you.zone = CITY
onGameIn(you, false, true)
check(you.vars.SQUAD_CALLED_7 == 0 and you.vars.SQUAD_FELL_7 == 0 and you.vars['SQUAD_CALLED_' .. MATE2] == 0,
    'into a town: every squad row\'s call and fall times end')
check(body.vars[BACK] == 0, '... a squadmate on its way arrives')
check(bot.vars['[Bot]CalledAt'] == 0 and bot.vars['[Bot]FellAt'] == 0 and bot.vars[BACK] == 0,
    '... and a bot player in your party (its trip too)')
check(offline[RECRUIT]['[Bot]CalledAt'] == 0 and offline[RECRUIT][BACK] == 0, '... and a recruit that is offline')
you.zone = FIELD
you.vars['[HC]Mode'] = 1
stampAll(clock - 30)
you.zone = CITY
onGameIn(you, true, false)
check(you.vars.SQUAD_CALLED_7 == 0 and you.vars.SQUAD_FELL_7 == clock - 30, 'Iron, logging in in a town: the calls end, the fall stays')
check(bot.vars['[Bot]FellAt'] == clock - 30 and bot.vars[BACK] == clock - 30 + 120,
    '... a fallen bot player arrives at the end of its 2 minutes')
check(body.vars[BACK] == clock - 30 + 120, '... and a fallen squadmate too (its fall on its squad row)')
you.vars['[HC]Mode'] = 0
classicOnly = true
stampAll(clock)
onGameIn(you, false, true)
check(you.vars.SQUAD_CALLED_7 == clock and you.vars.SQUAD_FELL_7 == clock, 'Classic squadmates keep their own timers (Q9)')
classicOnly = false
-- (the owner) a job-change trip is no call/death timer: a town leaves it (bot_job_request.lua marks it)
bot.vars[BACK], bot.vars[T.BOT_TRIP] = clock + 200, clock + 200
onGameIn(you, false, true)
check(bot.vars[BACK] == clock + 200, 'into a town: a bot\'s job-change trip goes on')
local corpse = character(16000070, 'Corpse', CITY)
corpse.vars[BACK] = clock + 100
onGameIn(corpse, true, false)
check(corpse.vars[BACK] == clock + 100 and corpse.locals.CT_DEAD_IN == nil, 'a bot entering a town ends nothing, and is not marked')
people[corpse.id] = nil
you.zone = FIELD
for k in pairs(you.vars) do you.vars[k] = 0 end
bot.vars, body.vars = {}, {}

-- ---------------------------------------------------------------- 8. the zone follow (bots.lua backReady)
local botsSrc = readAll(string.format('%s/modules/custom/lua/bots.lua', SERVER))
xi.bots = {}
assert(loadstring(cut(botsSrc, 'xi.bots.backReady = function(bot, leader)', '\nend\n', 'backReady')))()
bot.party = you.party
check(xi.bots.backReady(bot) == true, 'no trip (it was with you and follows you over a zone line): it comes')
you.engaged = true
check(xi.bots.backReady(bot) == true, '... in a fight too: only a member on its way waits out a fight')
you.engaged = false
T.arrive(you, bot.id, FIELD + 5)
check(xi.bots.backReady(bot) == false, 'called from another area: the zone follow waits')
clock = clock + 299
check(xi.bots.backReady(bot) == false, '... 1 s before its trip is over')
clock = clock + 1
you.engaged = true
check(xi.bots.backReady(bot) == false and bot.vars[BACK] == clock, 'its trip is over and you fight: a called member does not arrive in the fight')
you.engaged = false
pt1.engaged = true
check(xi.bots.backReady(bot) == false, '... nor while a member of your party fights beside you')
pt1.engaged = false
clock = clock + 40
check(xi.bots.backReady(bot) == true and bot.vars[BACK] == 0, 'the fight is over: it arrives')
-- a fall: the same rules
T.homeTrip(bot, you)
check(xi.bots.backReady(bot) == false, 'a fallen bot player at its Home Point: its trip back runs')
clock = clock + 300
you.engaged = true
check(xi.bots.backReady(bot) == false, '... over, you fight: it waits')
you.engaged = false
check(xi.bots.backReady(bot) == true and bot.vars[BACK] == 0, '... the fight is over: it arrives')
bot.vars[BACK] = clock - T.FIGHT_HOLD_S - 1
you.engaged = true
check(xi.bots.backReady(bot) == true, 'a trip due more than T.FIGHT_HOLD_S ago: a fight does not hold it (never stuck)')
you.engaged = false
bot.vars[BACK] = clock + 5000
check(xi.bots.backReady(bot) == true and bot.vars[BACK] == 0, 'a trip far ahead (a clock that went back): never stuck')
-- towns
you.zone = CITY
bot.vars['[Bot]FellAt'], bot.vars[BACK] = clock - 10, clock + 290
check(xi.bots.backReady(bot) == true and bot.vars[BACK] == 0, 'you are in a town, its trip back runs: it arrives at once')
bot.vars['[Bot]FellAt'], bot.vars[BACK] = 0, clock + 200
check(xi.bots.backReady(bot) == true and bot.vars[BACK] == 0, 'you are in a town, its trip from a call runs: it arrives at once')
you.vars['[HC]Mode'] = 1
bot.vars['[Bot]FellAt'], bot.vars[BACK] = clock - 10, clock + 290
check(xi.bots.backReady(bot) == false and bot.vars[BACK] == clock + 110, 'Iron, in a town: its trip is cut to 2 minutes from its fall')
clock = clock + 111
check(xi.bots.backReady(bot) == true, '... and it arrives then')
you.vars['[HC]Mode'] = 0
bot.vars['[Bot]FellAt'], bot.vars[BACK], bot.vars[T.BOT_TRIP] = 0, clock + 200, clock + 200
check(xi.bots.backReady(bot) == false, 'in a town: a job-change trip goes on')
you.zone = FIELD
bot.vars = {}
-- co-op: the player it follows answers the town rule and the fight
local other = character(22, 'Other', FIELD)
bot.vars[BACK] = clock + 200
you.zone = CITY
check(xi.bots.backReady(bot, other) == false and bot.vars[BACK] == clock + 200,
    'co-op: you are in a town, the player it follows is in the field: its trip goes on')
check(xi.bots.backReady(bot, you) == true, '... and when the one it follows is in the town, it arrives at once')
you.zone = FIELD
bot.vars = {}
-- co-op, Iron: your squadmate follows a player in a town: your floor after its fall still holds (its keeper is you)
you.vars['[HC]Mode'], other.zone = 1, CITY
T.homeTrip(body, you)
clock = clock + 20
check(xi.bots.backReady(body, other) == false and body.vars[BACK] == clock - 20 + 120,
    'co-op, Iron: your squadmate follows a player in a town: its trip is cut to your 2 minutes, not ended')
clock = clock + 101
check(xi.bots.backReady(body, other) == true, '... and it arrives once they are over')
you.vars['[HC]Mode'] = 0
check(xi.bots.backReady(body, other) == true, 'not Iron: following a player in a town, it arrives at once')
-- your recruit follows another player who fights
local recruit = character(16000050, 'Recruit', FIELD + 2)
cards[recruit.id] = { owner = you.id }
other.zone = FIELD
recruit.vars[BACK] = clock - 5
other.engaged = true
check(xi.bots.backReady(recruit, other) == false, 'co-op: the player it follows fights: your recruit waits')
other.engaged = false
you.engaged = true
check(xi.bots.backReady(recruit, other) == false, 'co-op: you, its keeper, fight: it waits too')
you.engaged = false
check(xi.bots.backReady(recruit, other) == true, '... no fight: it arrives')
cards[recruit.id], recruit.vars, body.vars = nil, {}, {}
for k in pairs(you.vars) do you.vars[k] = 0 end
check(botsSrc:find('pcall(xi.callTimer.arrived, owner, bot)', 1, true) ~= nil, 'the arrival also ends the fall on its owner\'s squad row')

-- (soak J4) the game's own party invite (bots.cpp asks xi.bots.onInvite): the same travel rule
assert(loadstring(cut(botsSrc, 'xi.bots.wayWords = function(player, id, how)', '\nend\n', 'wayWords')))()
local told = {}
-- (2026-12-20) the player's line comes from call_timer.lua T.tellOnWay, printed to the player
you.printToPlayer = function(_, text) told[#told + 1] = text end
local onInvite = assert(loadstring(string.format([[
local tell, tele, state = ...
%s
return xi.bots.onInvite]], cut(botsSrc, 'xi.bots.onInvite = function(bot, inviterName)', '\nend\n', 'onInvite'))))(
    function(_, text) told[#told + 1] = text end, nil, {})
local answers = {}
BotAnswerInvite = function(id, yes) answers[#answers + 1] = yes end
function GetPlayerByName(name) return name == 'You' and you or nil end
bot.timer = function() end
bot.vars = {}
bot.zone = FIELD + 5
onInvite(bot, 'You')
check(answers[1] == true and bot.vars[BACK] == clock + 300 and told[1] == '[Bots] Hollow accepts and is on the way: about 5 min.',
    'a party invite in the field from another area: it accepts and travels 5 minutes, you are told')
bot.vars, told = {}, {}
bot.zone = FIELD
onInvite(bot, 'You')
check((bot.vars[BACK] or 0) == 0 and #told == 0, 'a party invite in your area: it walks over')
you.zone = CITY
bot.zone = FIELD + 5
onInvite(bot, 'You')
check((bot.vars[BACK] or 0) == 0, 'a party invite in a town: at once')
you.zone, bot.zone, bot.vars = FIELD, FIELD + 5, {}

-- the dead branch: its trip back starts as it heads home
local dead = cut(botsSrc, '        if st.releaseNow then\n', '            BotHomepoint(id)\n', 'dead branch')
local release = assert(loadstring(string.format([[
local bot, st, leader, id, wait = ...
local since = st.deadAt
%s
            return 'home'
        end
        return 'waits'
]], dead)))
BotHomepoint = function() end
check(release(bot, { releaseNow = true, releaseBack = true, deadAt = clock - 100 }, you, bot.id, math.huge) == 'home' and
    bot.vars[BACK] == clock + 300, 'released after a wipe: its trip back starts as it heads home (5 minutes from now)')
check(bot.vars[T.HOME_TRIP] == 1, 'its trip to its Home Point is flagged (the Dynamis rule)')
bot.vars = {}
check(release(bot, { deadAt = clock - 600 }, you, bot.id, 180) == 'home' and bot.vars[BACK] == clock + 300,
    'it lay 10 minutes waiting for a Raise, then heads home: 5 minutes from now, not from its fall')
check(release(bot, { deadAt = clock - 10 }, you, bot.id, 180) == 'waits', 'still waiting for a Raise: no trip yet')
bot.vars, bot.party = {}, {}
release(bot, { releaseNow = true, deadAt = clock - 50, fellWithPlayer = true }, nil, bot.id, math.huge)
check(bot.vars[BACK] == clock + 300, 'its player relogging as it heads home: still a trip (the launcher\'s timer)')
bot.vars = {}
release(bot, { releaseNow = true, deadAt = clock - 50 }, nil, bot.id, math.huge)
check((bot.vars[BACK] or 0) == 0 and bot.vars[T.HOME_TRIP] == 1, 'a bot that fell with no player: no trip')
bot.vars, bot.party = {}, you.party
setTimer(0)
you.vars['[HC]Mode'] = 3
release(bot, { releaseNow = true, deadAt = clock - 10 }, you, bot.id, math.huge)
check(bot.vars[BACK] == clock + 120, 'Silver, timer 0: 2 minutes from when it heads home')
you.vars['[HC]Mode'] = 0
setTimer(5)
bot.vars = {}
-- (2026-12-20, the owner) Wait for Raise "Don't wait" (0 minutes): the dead branch from its wait to its trip home, with the plan's
-- 0 read through xi.bots.raiseWait. It heads home on its first look after the fall, its trip back starts then; a Raise being cast
-- or offered (xi.bots.raiseNear) still holds it
do
    local fromWait = cut(botsSrc, '        local wait = leader and (xi.bots.raiseWait(bot, leader)', '            BotHomepoint(id)\n', 'wait to home')
    local fallen = assert(loadstring(string.format([[
local bot, st, leader, id, holding, okR, offered = ...
local partyCanRaise = function() return true end
local DEAD_WITH_YOU, DEAD_NO_RAISE, DEAD_ALONE = 60, 30, { 60, 60 }
%s
            return 'home'
        end
        return 'waits'
]], fromWait)))
    local allianceWas, raiseWaitWas, raiseNearWas = xi.alliance, xi.bots.raiseWait, xi.bots.raiseNear
    local near = false
    xi.alliance = nil
    xi.bots.raiseWait = function() return 0 end
    xi.bots.raiseNear = function() return near end
    local homes = 0
    BotHomepoint = function() homes = homes + 1 end
    local st = { deadAt = clock, fellWithPlayer = true }
    check(fallen(bot, st, you, bot.id, false, true, false) == 'home' and homes == 1 and bot.vars[BACK] == clock + 300 and st.deadAt == nil,
        'Wait for Raise 0: it heads to its Home Point the moment it falls (no wait), its 5-minute trip back starts now')
    bot.vars, homes = {}, 0
    near = true
    check(fallen(bot, { deadAt = clock - 30 }, you, bot.id, false, true, true) == 'waits' and homes == 0 and (bot.vars[BACK] or 0) == 0,
        'Wait for Raise 0, a Raise offered or being cast on it: it still waits for that Raise')
    near = false
    check(fallen(bot, { deadAt = clock - 30 }, you, bot.id, true, true, true) == 'waits' and homes == 0, 'Wait for Raise 0 while it holds its Reraise: it holds')
    -- in an alliance (the real F.waitSince, planned: from its fall): out in the field it heads home at once; in a battlefield or an
    -- instance you are in (staysDown) it stays down
    local formSrc = readAll(string.format('%s/modules/custom/lua/alliance_form.lua', SERVER))
    local F = {}
    assert(loadstring(string.format('local F = ...\n%s', cut(formSrc, 'F.waitSince = function(bot, st, leader, stays, now)', '\nend\n', 'waitSince'))))(F)
    local stays = false
    xi.alliance = { form = { staysDown = function() return stays end, waitSince = F.waitSince } }
    local plannedWas = xi.bots.planned
    xi.bots.planned = function() return true end
    bot.vars, homes = {}, 0
    check(fallen(bot, { deadAt = clock, fellWithPlayer = true }, you, bot.id, false, true, false) == 'home' and homes == 1 and bot.vars[BACK] == clock + 300,
        'Wait for Raise 0 in a formed alliance, in the field: home at once, its trip back starts')
    stays, bot.vars, homes = true, {}, 0
    check(fallen(bot, { deadAt = clock - 600 }, you, bot.id, false, true, false) == 'waits' and homes == 0, 'Wait for Raise 0 in a battlefield or an instance you are in: it stays down')
    stays, xi.alliance, xi.bots.planned = false, nil, plannedWas
    xi.bots.raiseWait = function() return 180 end
    check(fallen(bot, { deadAt = clock - 30 }, you, bot.id, false, true, false) == 'waits', 'Wait for Raise 3: 30 seconds down, it still waits')
    xi.alliance, xi.bots.raiseWait, xi.bots.raiseNear = allianceWas, raiseWaitWas, raiseNearWas
    BotHomepoint = function() end
    bot.vars = {}
end
-- (2026-12-20, the owner: "Call back after a fall" retired) a bot player that lies fallen with you and is called (!bots come,
-- the Friends tab's Invite) is released now, as a squadmate called (bots.lua xi.bots.callFallen, call_timer.lua T.releaseOnCall)
do
    assert(loadstring(cut(botsSrc, 'xi.bots.callFallen = function(player, bot)', '\nend\n', 'callFallen')))()
    local homes, brains = {}, {}
    local savedState = xi.bots.state
    xi.bots.state = function(id) return brains[id] end
    BotHomepoint = function(id) homes[#homes + 1] = id end
    local partyWas, allianceBefore = you.party, you.alliance
    bot.vars, bot.hp, bot.zone, you.party, you.alliance = {}, 0, FIELD + 5, { you, bot }, {}
    brains[bot.id] = { deadAt = clock - 20, deadWait = 180, fellWithPlayer = true }
    local how, words = xi.bots.callFallen(you, bot)
    check(how == 'sent' and homes[1] == bot.id and bot.vars[BACK] == clock + 300 and bot.vars[T.HOME_TRIP] == 1 and
        words == 'Hollow is on the way: about 5 min.', 'a bot player fallen in your party, called: it heads home now and travels 5 minutes: ' .. tostring(words))
    check(brains[bot.id].deadAt == nil and brains[bot.id].fellWithPlayer == nil, '... its wait for a Raise is over (its brain does not send it twice)')
    homes, bot.vars = {}, {}
    local inside = { id = 1 }
    bot.getBattlefield, you.getBattlefield = function() return inside end, function() return inside end
    bot.zone = FIELD
    you.zone = FIELD
    how, words = xi.bots.callFallen(you, bot)
    check(how == 'stays' and #homes == 0 and words == 'Hollow is down and stays here until a Raise.', 'in a battlefield with you: it stays down for a Raise')
    brains[bot.id] = { getUpWait = 'safe' }
    how, words = xi.bots.callFallen(you, bot)
    check(how == 'held' and #homes == 0 and words == 'Hollow is down and holds its Raise: "/p Hollow get up" brings it up.',
        'it holds a Raise for "get up": not released, as a squadmate (in a battlefield too: "get up" is what brings it up)')
    bot.getBattlefield, you.getBattlefield = nil, nil
    brains[bot.id] = { raiseSeen = clock + 5 }
    bot.hasRaiseTractorMenu = function() return true end
    how, words = xi.bots.callFallen(you, bot)
    check(how == 'rising' and #homes == 0 and words == 'Hollow takes the Raise it was given and gets up where it lies.',
        '(review) a Raise is offered and it takes it in a moment: not thrown away for a trip home')
    bot.hasRaiseTractorMenu = nil
    brains[bot.id] = { raiseSeen = clock + 5 }
    xi.bots.callFallen(you, bot)
    check(#homes == 1 and brains[bot.id].raiseSeen == nil, '(review) released: a Raise it was about to take is forgotten with its wait')
    homes, bot.vars = {}, {}
    local accepts = BotHomepoint
    brains[bot.id] = { deadAt = clock - 20 }
    BotHomepoint = function() return false end
    check(xi.bots.callFallen(you, bot) == nil and next(bot.vars) == nil and brains[bot.id].deadAt == clock - 20,
        'the server refuses the way home: no trip starts and its wait for a Raise stays')
    BotHomepoint = accepts
    local allianceWas = xi.alliance
    xi.alliance = { playsWith = function(_, b) return b == bot and 'Visitor' or nil end }
    check(xi.bots.callFallen(you, bot) == nil and #homes == 0, '(review) co-op: one that plays with the other player is not yours to release')
    xi.alliance = allianceWas
    brains[bot.id] = {}
    you.party = { you }
    check(xi.bots.callFallen(you, bot) == nil and #homes == 0, 'not in your party or alliance: not yours to release')
    you.party, bot.hp = { you, bot }, 1000
    check(xi.bots.callFallen(you, bot) == nil and #homes == 0, 'alive: nothing')
    bot.vars, bot.zone, xi.bots.state, BotHomepoint = {}, FIELD + 5, savedState, function() end
    you.party, you.alliance = partyWas, allianceBefore
    check(botsSrc:find("    elseif action == 'come' then\n        local id, bot = botByName(a1)\n        if not id or not bot then\n" ..
        "            tell(player, 'Usage: !bots come <Name>  (the bot must be online)')\n            return\n        end\n\n" ..
        "        -- (2026-12-20, the owner) one that lies fallen with you is released now: it comes back from its Home Point\n" ..
        "        local fallen, words = xi.bots.callFallen(player, bot)", 1, true) ~= nil, 'bots.lua: !bots come releases one that lies fallen with you')
    local friendsSrc = readAll(string.format('%s/modules/custom/lua/bots_friends.lua', SERVER))
    check(friendsSrc:find('fallen, words = xi.bots.callFallen(player, bot)', 1, true) ~= nil, 'bots_friends.lua: the Friends tab\'s Invite too')
end

check(botsSrc:find('        if leader then\n            st.fellWithPlayer = true\n        end', 1, true) ~= nil and
    botsSrc:find('pcall(xi.callTimer.noteFall', 1, true) == nil, 'its fall is no trip yet: a fall with a player is remembered, nothing is stamped')

-- an offline friend invited in the field logs in where it was (bots.lua wakeBeside without the alliance module)
local placed, logins = {}, {}
local wakeBeside = assert(loadstring(string.format('%s\nreturn wakeBeside', cut(botsSrc, 'local function wakeBeside(player, id)', '\nend\n', 'wakeBeside'))))()
BotList = function() return { [RECRUIT] = { name = 'Rest', online = false, zone = FIELD + 3 } } end
BotPlace = function(id, zone) placed[#placed + 1] = zone end
BotLogin = function(id) logins[#logins + 1] = id return true end
xi.v2.pace = { beside = function() return 1, 2, 3 end }
check(wakeBeside(you, RECRUIT) == true and #placed == 0 and logins[1] == RECRUIT, 'in the field: it logs in where it was (no place beside you)')
you.zone = CITY
wakeBeside(you, RECRUIT)
check(placed[1] == CITY and #logins == 2, 'in a town: beside you, as before')
you.zone = FIELD

-- ---------------------------------------------------------------- 8b. (review) in your area already, Hardcore floors, never longer
body.zone, body.vars = FIELD, {}
you.vars['[HC]Mode'] = 1
T.homeTrip(body, you)
check(T.walkInWait(body, you) == true and body.vars[BACK] == clock + 120, 'Iron, its Home Point in your area: it waits there, its trip cut to the 2 minutes')
T.arrived(you, body)
check(you.vars.SQUAD_FELL_7 == clock and body.vars[BACK] == clock + 120, '... and being in your area does not end the floor')
clock = clock + 121
check(T.walkInWait(body, you) == false, '... the 2 minutes are over: it walks over')
T.arrived(you, body)
check(you.vars.SQUAD_FELL_7 == 0 and body.vars[BACK] == 0, '... and its fall and trip end as it does')
you.vars['[HC]Mode'] = 0
T.homeTrip(body, you)
check(T.walkInWait(body, you) == false, 'not Iron, its Home Point in your area, no fight: it walks over at once')
you.engaged = true
check(T.walkInWait(body, you) == true, '... while you fight it waits where it is')
you.engaged = false
body.vars, you.vars.SQUAD_FELL_7 = {}, 0
you.engaged = true
check(T.walkInWait(body, you) == false, 'no trip (it was with you): never held, a fight or not')
you.engaged = false
body.vars[BACK], body.vars[T.BOT_TRIP] = clock - 5, clock - 5
you.engaged = true
check(T.walkInWait(body, you) == false, 'a job-change trip: not held here')
you.engaged = false
body.vars, body.zone = {}, FIELD + 9
bot.vars, bot.zone = {}, FIELD
local partyBefore, allianceBefore = you.party, you.alliance
you.party, you.alliance = { you, body, pt1 }, {} -- (the bot is not with you yet)
you.engaged = true
check(T.arrive(you, bot.id, FIELD) == 'walk' and bot.vars[BACK] == clock and select(2, T.left(you, bot)) == 'fight',
    'called in your area during a fight: it waits the fight out')
check(xi.bots.wayWords(you, bot.id, 'walk') == 'once the fight is over', '... and you are told so')
clock = clock + 20
check(T.arrive(you, bot.id, FIELD) == 'walk' and bot.vars[BACK] == clock - 20, '(review 2) called again during the fight: the first hold and its bound are kept')
you.party, you.alliance = partyBefore, allianceBefore
bot.vars = {}
check(T.arrive(you, bot.id, FIELD) == 'walk' and (bot.vars[BACK] or 0) == 0 and T.walkInWait(bot, you) == false,
    '(review 2) already in your party in your area (an alliance moves it mid-fight): never held')
you.engaged = false
check(T.arrive(you, bot.id, FIELD) == 'walk' and (bot.vars[BACK] or 0) == 0 and xi.bots.wayWords(you, bot.id, 'walk') == nil, '... no fight: it walks over at once')
you.vars['[HC]Mode'] = 1
bot.vars['[Bot]FellAt'] = clock - 30
check(T.arrive(you, bot.id, FIELD) == 'walk' and bot.vars[BACK] == clock + 90, 'Iron, called in your area 30 s after a fall: it walks over once its 2 minutes are over')
bot.vars = { [BACK] = clock + 50 }
check(T.homeTrip(bot, you) == clock + 120 and bot.vars[BACK] == clock + 120 and bot.vars['[Bot]FellAt'] == clock,
    '(review 2) Iron, invited while it lay dead elsewhere, then it heads home: the floor wins, its fall is noted')
bot.vars = { [BACK] = clock + 200 }
check(T.homeTrip(bot, you) == clock + 200 and bot.vars[BACK] == clock + 200, '... a running trip longer than the floor is kept')
you.vars['[HC]Mode'] = 0
bot.vars = { [BACK] = clock + 50 }
check(T.homeTrip(bot, you) == clock + 50 and bot.vars[BACK] == clock + 50 and (bot.vars['[Bot]FellAt'] or 0) == 0,
    'not Hardcore: invited while it lay dead elsewhere, then it heads home: its trip is not made longer')
you.vars['[HC]Mode'] = 1
bot.vars = { ['[Bot]FellAt'] = clock - 30 }
T.homeTrip(bot, you)
check(bot.vars['[Bot]FellAt'] == clock - 30 and bot.vars[BACK] == clock + 300, 'Iron: a floor that runs is never moved later')
bot.vars, bot.zone = {}, FIELD
told = {}
you.vars['[HC]Mode'] = 0
partyBefore, allianceBefore = you.party, you.alliance
you.party, you.alliance = { you, body, pt1 }, {}
you.engaged = true
onInvite(bot, 'You')
check(told[1] == '[Bots] Hollow accepts and is on the way: once the fight is over.', 'a party invite in your area during a fight: it waits it out, you are told')
you.engaged = false
you.party, you.alliance = partyBefore, allianceBefore
bot.vars, bot.zone, told = {}, FIELD + 5, {}
you.zone, you.vars['[HC]Mode'] = CITY, 1
T.setBotVar(RECRUIT, '[Bot]FellAt', clock - 30)
placed = {}
wakeBeside(you, RECRUIT)
check(#placed == 0, 'Iron, in a town, its floor runs: an offline friend logs in where it was and travels (not beside you)')
T.setBotVar(RECRUIT, '[Bot]FellAt', 0)
you.zone, you.vars['[HC]Mode'] = FIELD, 0
check(botsSrc:find('pcall(xi.callTimer.walkInWait, bot, leader)', 1, true) ~= nil, 'bots.lua: the same-area follow asks T.walkInWait')
-- (the hold is bots.lua holdAndFightBack, shared with realistic travel)
check(botsSrc:find('local okF, foe = pcall(xi.bots.attackerOf, bot)\n        foe = okF and foe or', 1, true) ~= nil and
    botsSrc:find('if okW and waits == true then\n            holdAndFightBack(bot, id)', 1, true) ~= nil,
    '(review 2) bots.lua: held and attacked, it fights back where it stands')
assert(loadstring(cut(botsSrc, 'xi.bots.attackerOf = function(bot)', '\nend\n', 'attackerOf')))()
xi.bots.ATTACKER_RANGE = 15
local function mobAt(id, d, target, alive)
    return { getID = function() return id end, isAlive = function() return alive ~= false end, isEngaged = function() return target ~= nil end,
        getTarget = function() return target end, dist = d }
end
local mobs = {}
local bodyZone = body.getZone
body.getZone = function() return { getMobs = function() return mobs end } end
body.checkDistance = function(_, m) return m.dist end
mobs = { mobAt(1, 5, you), mobAt(2, 30, body), mobAt(3, 5, body, false) }
check(xi.bots.attackerOf(body) == nil, 'attackerOf: none on it within reach (another target, too far, dead)')
mobs[4] = mobAt(4, 8, body)
local bodyHated = body.hasEnmity
body.hasEnmity = function() return true end
check(xi.bots.attackerOf(body) == mobs[4], 'attackerOf: the monster on it within 15 yalms')
body.hasEnmity = function() return false end
check(xi.bots.attackerOf(body) == nil, '(review 3) attackerOf: nothing hates it, so no area scan')
body.getZone, body.checkDistance, body.hasEnmity = bodyZone, nil, bodyHated
check(botsSrc:find('pcall(xi.callTimer.arrive, leader, id, bot:getZoneID(), true)', 1, true) ~= nil, 'bots.lua joinAskedParty: the joined bot travels by the timer')
local formSrc = readAll(string.format('%s/modules/custom/lua/alliance_form.lua', SERVER))
check(formSrc:find('xi.callTimer.arrive(controller, id, bot ~= nil and bot:getZoneID() or row.zone)', 1, true) ~= nil,
    'alliance_form.lua summon: a line-up\'s bot player in the field travels the same way')
check(formSrc:find('if not who.untimed and (not xi.callTimer.atOnce(controller) or xi.callTimer.floor(controller, id) > 0) then', 1, true) ~= nil,
    'alliance_form.lua summon: a member put back at a log in (who.untimed) is neither delayed nor charged; in a town under a Hardcore floor it travels')
check(formSrc:find('waits for its call/death timer', 1, true) == nil, 'alliance_form.lua summon: no squadmate is refused for a timer')

-- ---------------------------------------------------------------- 9. squad_recruits.lua: calls travel, never refused
local MATE_ROW = { id = 7, slot = 1, name = 'Zelda', race = 6, face = 3, mjob = 5, sjob = 3, jobs = { [5] = { level = 30, exp = 0 } } }
function GetSquad() return { MATE_ROW } end
local online = {}
function BotList()
    return { [body.id] = { online = online[body.id] == true, name = 'Zelda', zone = FIELD + 9 },
        [RECRUIT] = { online = online[RECRUIT] == true, name = 'Rest', zone = FIELD + 3 } }
end
function BotLogin() return true end
function BotLogout() return true end
function BotJoinParty() return true end
function BotLeaveParty() end
for _, name in ipairs({ 'modules/custom/v2/member', 'modules/custom/v2/pace', 'modules/custom/v2/party' }) do
    package.preload[name] = function() return true end
end

local said = {}
you.printToPlayer = function(_, text) said[#said + 1] = text end
local function lastSaid(text)
    return tostring(said[#said] or ''):find(text, 1, true) ~= nil
end

local function saidAny(text)
    for _, line in ipairs(said) do
        if tostring(line):find(text, 1, true) ~= nil then
            return true
        end
    end

    return false
end

people[body.id], people[RECRUIT] = nil, nil
offline[body.id], offline[RECRUIT] = {}, {}
you.party, you.alliance = { you }, {}
xi.recruits = { STATE_PATH = STATE }
xi.squad = { MAX_SLOTS = 18, alliancesOn = function() return false end, plansOn = function() return false end }
xi.settings = { main = {}, map = {} }
xi.zoneMisc, xi.zone = {}, {}
local perks = {}
xi.v2.member.perk = function(_, name) return perks[name] ~= false end
function GetServerVariable(key)
    return key == xi.recruits.IMPORTED_VAR and 1 or 0
end

dofile(SERVER .. '/modules/custom/tests/squad_body_fixture.lua')
assert(loadfile(string.format('%s/modules/custom/lua/squad_recruits.lua', SERVER)))()
local R = xi.recruits
R.newBodies = function() return true end
local state = R.loadState()
state[body.id] = { owner = you.id, at = 1, out = 0, name = 'Zelda', mj = 5, ml = 30, sj = 1, sl = 15, ws = {}, mate = 7, built = 1,
    off = 0, snap = '', rec = 1, mn = 'Zelda', lk = 6 * 256 + 3 }
state[RECRUIT] = { owner = you.id, at = 1, out = 0, name = 'Rest', mj = 1, ml = 30, sj = 0, sl = 0, ws = {}, mate = 0, built = 1, off = 0 }
check(R.bodyOf(you.id, 7) == body.id and R.bodyOf(you.id, 8) == nil, 'R.bodyOf: a squad row\'s character')

R.call(you, tostring(body.id), true)
check(state[body.id].out == 1 and offline[body.id][BACK] == clock + 300 and you.vars.SQUAD_CALLED_7 == clock and
    lastSaid('Zelda is on the way: about 5 min.'), 'a squadmate called in the field: accepted at once, it travels 5 minutes')
check(T.left(you, MATE) == 300 and R.onItsWay(body.id, you) == true, '... its trip is its body\'s (T.left, R.onItsWay)')
offline[body.id][BACK] = clock - 5
check(R.onItsWay(body.id, you) == false, '(review) its trip is due and you do not fight: not held, it is brought')
you.engaged = true
check(R.onItsWay(body.id, you) == true, '... due while you fight: it waits where it is')
you.engaged = false
offline[body.id][BACK] = clock + 300
clock = clock + 60
R.call(you, tostring(body.id), true)
check(state[body.id].out == 1 and offline[body.id][BACK] == clock - 60 + 300 and lastSaid('Zelda is on the way: about 4 min.'),
    'called twice: not refused, its trip not restarted')
R.dismiss(you, tostring(body.id), nil, 'player')
check(state[body.id].out == 0 and offline[body.id][BACK] == 0, 'dismissed: at once, its trip ends')
R.call(you, tostring(body.id), true)
check(offline[body.id][BACK] == clock + 300, 'dismissed and called again: a full trip')
clock = clock + 30
R.dismiss(you, tostring(body.id), nil, 'mount')
check(offline[body.id][BACK] == clock - 30 + 300, 'held by the game a while (a mount): its trip goes on')
R.call(you, tostring(body.id), false)
check(state[body.id].out == 1 and offline[body.id][BACK] == clock - 30 + 300, '... brought back by the game: the same trip, no new one')
R.dismiss(you, tostring(body.id), nil, 'player')
you.vars.SQUAD_CALLED_7 = 0
R.call(you, tostring(body.id), false)
check(state[body.id].out == 1 and you.vars.SQUAD_CALLED_7 == 0 and offline[body.id][BACK] == 0,
    'brought back by the game (a town\'s edge, off a mount) with no trip: untimed, no stamp')
R.dismiss(you, tostring(body.id), nil, 'player')
you.zone = CITY
R.call(you, tostring(body.id), true)
check(state[body.id].out == 1 and offline[body.id][BACK] == 0 and lastSaid('Zelda is on the way.'), 'in a town: it comes at once')
you.zone = FIELD
R.dismiss(you, tostring(body.id), nil, 'player')
setTimer(0)
you.engaged = true
R.call(you, tostring(body.id), true)
check(state[body.id].out == 1 and offline[body.id][BACK] == clock and lastSaid('Zelda is on the way: once the fight is over.'),
    'timer 0, called while you fight: accepted, it arrives once the fight is over')
you.engaged = false
setTimer(5)
R.dismiss(you, tostring(body.id), nil, 'player')
check(not saidAny('not ready'), 'never "not ready to come out yet"')

R.call(you, 'Rest', true)
check(state[RECRUIT].out == 1 and offline[RECRUIT]['[Bot]CalledAt'] == clock and offline[RECRUIT][BACK] == clock + 300,
    'a recruited bot player (mate 0): the same trip, on itself (Q7)')
clock = clock + 60
R.call(you, 'Rest', true)
check(state[RECRUIT].out == 1 and offline[RECRUIT][BACK] == clock - 60 + 300 and lastSaid('Rest is on the way: about 4 min.'),
    '... called again: not refused, not restarted')
R.dismiss(you, 'Rest', nil, 'player')

-- the body online: in your area, in your party on its way, fallen in your party
local zelda = character(body.id, 'Zelda', FIELD)
zelda.getPartyLeader = function() return nil end
online[body.id] = true
R.call(you, tostring(body.id), true)
check(state[body.id].out == 1 and (zelda.vars[BACK] or 0) == 0 and lastSaid('Zelda is on the way.'), 'in your area: it walks over, no trip')
R.dismiss(you, tostring(body.id), nil, 'player')
zelda.zone = FIELD + 9
you.party = { you, zelda }
zelda.vars[BACK] = clock + 200
R.call(you, tostring(body.id), true)
check(state[body.id].out == 1 and zelda.vars[BACK] == clock + 200 and lastSaid('Zelda is on the way: about 3 min.'),
    'in your party in another area, on its way: its trip goes on, you are told how long')
zelda.vars = {}
zelda.hp, zelda.zone = 0, FIELD
local homes = {}
BotHomepoint = function(id) homes[#homes + 1] = id end
R.call(you, tostring(body.id), true)
check(homes[1] == body.id and zelda.vars[BACK] == clock + 300 and you.vars.SQUAD_FELL_7 == clock and lastSaid('Zelda is on the way: about 5 min.'),
    '(2026-12-20) called while it lies fallen: it heads home now and travels 5 minutes (no perk needed any more)')
-- (2026-12-20, the owner: "Call back after a fall" retired) a GM's old setting for it changes nothing
perks.callBack = false
zelda.vars, homes = {}, {}
R.call(you, tostring(body.id), true)
check(homes[1] == body.id and zelda.vars[BACK] == clock + 300 and lastSaid('Zelda is on the way: about 5 min.'),
    '... an old "callBack off" in saved data is ignored: released all the same')
perks.callBack = nil
-- (2026-12-20) in a formed alliance it was kept down for "release yes": a call is a release, it goes
local savedAlliance, savedBots = xi.alliance, xi.bots
xi.alliance = { form = { staysDown = function() return true end } }
zelda.vars, homes = {}, {}
R.call(you, tostring(body.id), true)
check(homes[1] == body.id and zelda.vars[BACK] == clock + 300, 'in an alliance that stands: the call releases it too (as "release yes")')
xi.alliance = savedAlliance
-- a battlefield or an instance you are in with it: it could not come back in, it stays down for a Raise
local inside = { id = 1 }
zelda.getBattlefield = function() return inside end
you.getBattlefield = function() return inside end
zelda.getInstance = function() return nil end
you.getInstance = function() return nil end
zelda.vars, homes = {}, {}
R.call(you, tostring(body.id), true)
check(#homes == 0 and (zelda.vars[BACK] or 0) == 0 and lastSaid('Zelda is down and stays here until a Raise.'), 'in a battlefield with you: it stays down, you are told so')
zelda.getBattlefield, you.getBattlefield = function() return nil end, function() return nil end
zelda.getInstance, you.getInstance = function() return inside end, function() return inside end
R.call(you, tostring(body.id), true)
check(#homes == 0 and lastSaid('Zelda is down and stays here until a Raise.'), '... in an instance with you: the same')
you.getInstance = function() return nil end
R.call(you, tostring(body.id), true)
check(homes[1] == body.id, '... you have left the instance: the call releases it')
zelda.getBattlefield, you.getBattlefield, zelda.getInstance, you.getInstance = nil, nil, nil, nil
-- it holds a Raise (or its own Reraise) for "get up": the player's Getting up choice, kept
xi.bots = { state = function(id) return id == body.id and { getUpWait = 'call' } or nil end }
zelda.vars, homes = {}, {}
R.call(you, tostring(body.id), true)
check(#homes == 0 and lastSaid('Zelda is down and holds its Raise: "/p Zelda get up" brings it up.'), 'it holds a Raise for "get up": not released, you are told so')
xi.bots = savedBots
-- (review) a Raise is offered and it takes it in a moment: it gets up where it lies, no trip home
zelda.hasRaiseTractorMenu = function() return true end
zelda.vars, homes = {}, {}
local came = R.call(you, tostring(body.id), true)
check(came == true and #homes == 0 and (zelda.vars[BACK] or 0) == 0 and lastSaid('Zelda takes the Raise it was given and gets up where it lies.'),
    'a Raise offered: it gets up where it lies, you are told so')
zelda.hasRaiseTractorMenu = nil
-- (review) the game bringing it back (off a mount, a town's edge: untimed) is no call: it keeps its wait for a Raise
zelda.vars, homes = {}, {}
R.call(you, tostring(body.id), false)
check(#homes == 0 and (zelda.vars[BACK] or 0) == 0 and lastSaid('Zelda is down: a Raise brings it back, or it heads home by itself'),
    'brought back by the game while it lies fallen: not released, it waits for a Raise as a bot player')
people[body.id], online[body.id], you.party = nil, nil, { you }
state[body.id].out = 0
-- (review) a town under a Hardcore floor tells the time left; one called in your area during a fight waits it out
you.vars['[HC]Mode'], you.vars.SQUAD_FELL_7, you.zone = 1, clock - 30, CITY
offline[body.id][BACK] = 0
R.call(you, tostring(body.id), true)
check(offline[body.id][BACK] == clock + 90 and lastSaid('Zelda is on the way: about 2 min.') and R.onItsWay(body.id, you) == true,
    'Iron, called in a town 30 s after its fall: on its way for the rest of its 2 minutes, you are told how long')
R.dismiss(you, tostring(body.id), nil, 'player')
you.vars['[HC]Mode'], you.vars.SQUAD_FELL_7, you.zone = 0, 0, FIELD + 3
you.engaged = true
R.call(you, 'Rest', true)
check(offline[RECRUIT][BACK] == clock and lastSaid('Rest is on the way: once the fight is over.') and R.onItsWay(RECRUIT, you) == true,
    'called in your area during a fight (offline, saved there): it waits the fight out where it is')
you.engaged = false
check(R.onItsWay(RECRUIT, you) == false, '... the fight is over: it walks over')
R.dismiss(you, 'Rest', nil, 'player')
you.zone = FIELD
you.vars.SQUAD_FELL_7 = 0
state[body.id].out = 0

-- its fall and a Raise (R.noteFall): no trip at the fall itself
local r = {}
zelda.hp = 0
R.chargeFall = function() end
R.noteFall(zelda, you, state[body.id], r)
check(r.fell ~= nil and (you.vars.SQUAD_FELL_7 or 0) == 0, 'it falls: nothing is stamped yet (its trip starts as it heads home)')
you.vars.SQUAD_FELL_7 = clock - 5
zelda.hp = 1000
R.returnFall = function() end
R.noteFall(zelda, you, state[body.id], r)
check(you.vars.SQUAD_FELL_7 == 0, 'up where it fell (a Raise): no trip home')

local recruitsSrc = readAll(string.format('%s/modules/custom/lua/squad_recruits.lua', SERVER))
check(recruitsSrc:find('if shutIn or (not (okW and way) and not here) then\n                place(id, owner)', 1, true) ~= nil and
    recruitsSrc:find('local shut = bit.bor(tonumber(zoneType.DYNAMIS) or 0x80, tonumber(zoneType.INSTANCED) or 0x100)', 1, true) ~= nil,
    'squad_recruits.lua: one on its way, or whose saved place is in your area (open field only: not Dynamis, an instance or a battlefield), logs in where it is')
check(recruitsSrc:find("if bot:getZoneID() ~= owner:getZoneID() and not way then", 1, true) ~= nil,
    'squad_recruits.lua: one on its way is not brought over: it joins your party where it is (the zone follow brings it)')

-- V2 first call: enlisted at once, whatever an older call timer on its card says (the timer is travel time).
local enlist, attempts = R.enlist, 0
R.enlist = function()
    attempts = attempts + 1
    return false
end
local ROW2 = { id = 9, slot = 2, name = 'Ayame', race = 1, face = 1, mjob = 1, sjob = 0, jobs = { [1] = { level = 30, exp = 0 } } }
you.vars.SQUAD_CALLED_9 = clock - 10
check(R.callMate(you, ROW2, true) == true and attempts == 1 and not lastSaid('not ready'), 'a timer never refuses a first call: it is enlisted')
you.vars.SQUAD_CALLED_9 = 0
check(R.callMate(you, ROW2, true) == true and attempts == 2, 'failed enlistment is handled without a Trust')
check(you.vars.SQUAD_CALLED_9 == 0, 'failed enlistment costs no call timer')
R.enlist = enlist
you.vars.SQUAD_FELL_7 = 0

-- ---------------------------------------------------------------- 10. No fallback to a Trust if the character call fails.
local squadSrc = readAll(string.format('%s/modules/custom/lua/squad.lua', SERVER))
local dispatch, restore = assert(loadstring(string.format([[
local function say(player, text) player:printToPlayer(text) end
%s
%s
return callWithCooldown, callMate]], cut(squadSrc, 'local function callMate(', '\nend\n', 'callMate'),
    cut(squadSrc, 'local function callWithCooldown(', '\nend\n', 'callWithCooldown'))))()
local callStamp, flags = clock - 10, {}
you.vars.SQUAD_CALLED_7 = callStamp
xi.recruits = nil
dispatch(you, MATE_ROW)
check(lastSaid('Squadmates V2 is unavailable'), 'a missing handler reports a failure and stops')
xi.recruits = {
    callMate = function(player, mate, timed)
        flags[#flags + 1] = timed
        return false
    end,
}
dispatch(you, MATE_ROW)
check(lastSaid('Could not call Zelda') and flags[1] == true, 'an older handler declining a timed call never requests a Trust')
restore(you, MATE_ROW)
check(lastSaid('Could not call Zelda') and flags[2] == false, 'an untimed return also requires V2')
xi.recruits.callMate = function()
    error('simulated character call failure')
end
local messages = #said
dispatch(you, MATE_ROW)
check(#said > messages and lastSaid('Could not call Zelda'), 'an exception stops the summon and tells the player')
check(you.vars.SQUAD_CALLED_7 == callStamp, 'dispatch never stamps a failed call')
xi.recruits = R
you.zone = FIELD

-- ---------------------------------------------------------------- 11. Dynamis: a member that walked out with you (Q1)
local overrides = {}
Module = { new = function() return { addOverride = function(_, name, fn) overrides[name] = fn end } end }
local DYNA, START = 186, 777000
local serverVars = { [string.format('[DYNA]StartTime_%d', DYNA)] = START }
function GetServerVariable(k) return serverVars[k] or 0 end
xi.dynamis = { dynaInfoEra = { [DYNA] = {} } }
super = function() return -1 end
assert(loadfile(string.format('%s/modules/custom/late/dynamis_squad_mates.lua', SERVER)))()
local zoneIn, gameIn = overrides['xi.dynamis.zoneOnZoneInEra'], overrides['xi.player.onGameIn']
check(type(zoneIn) == 'function' and type(gameIn) == 'function', 'dynamis_squad_mates.lua wraps zone in and game in')
local walker = character(16000060, 'Walker', FIELD)
walker.prev = DYNA
local entered = string.format('[DYNA]EnteredRun_%d', DYNA)
local leftKey = string.format('[DYNA]LeftRun_%d', DYNA)
you.party = { you, walker }
you.alliance = {}
walker.party = you.party
gameIn(walker, false, true)
check(walker.vars[leftKey] == START, 'zoned out of the run alive, beside its player: marked')
walker.zone, walker.vars[entered] = DYNA, START
zoneIn(walker, FIELD)
check(walker.vars[entered] == START and walker.vars[leftKey] == 0, 'back into the run, timer 5: the era\'s re-entry rule applies, the mark is used up')
walker.vars[leftKey] = START
setTimer(0)
zoneIn(walker, FIELD)
check(walker.vars[entered] == 0, 'timer 0: spared (#166)')
setTimer(5)
walker.zone, walker.vars = FIELD, {}
gameIn(walker, true, false)
check((walker.vars[leftKey] or 0) == 0, 'a log in (it was dismissed inside): not marked')
walker.vars[T.HOME_TRIP] = 1 -- (bots.lua sets it as it sends a fallen one to its Home Point)
gameIn(walker, false, true)
check((walker.vars[leftKey] or 0) == 0 and walker.vars[T.HOME_TRIP] == 0, 'at its Home Point after a fall: not marked, the flag used up')
walker.vars = {}
walker.zone = FIELD + 4
gameIn(walker, false, true)
check((walker.vars[leftKey] or 0) == 0, 'its player is elsewhere: not marked')
walker.zone = DYNA
walker.vars[entered] = START
zoneIn(walker, FIELD)
check(walker.vars[entered] == 0, 'an unmarked body: spared, as #165 / #166')

-- (soak) an invited bot player arriving outside: its party is not linked again yet; the player it played with is its
-- brain's (bots.lua st.withName), or it is looked at again a few seconds later
local guest = character(16000080, 'Guest', FIELD)
guest.prev = DYNA
local brains = {}
xi.bots = { state = function(id) return brains[id] end }
local later = {}
guest.timer = function(self, ms, fn) later[#later + 1] = fn end
brains[guest.id] = { withName = 'You' }
gameIn(guest, false, true)
check(guest.vars[leftKey] == START, 'an invited bot player with no party linked yet: its player from its brain, marked')
guest.vars, brains[guest.id] = {}, nil
gameIn(guest, false, true)
check((guest.vars[leftKey] or 0) == 0 and #later == 1, 'no player found at all: looked at again later')
guest.party = { you, guest }
later[1](guest)
check(guest.vars[leftKey] == START, '... and marked then, its party linked again')
guest.zone, guest.vars[entered] = DYNA, START
zoneIn(guest, FIELD)
check(guest.vars[entered] == START and guest.vars[leftKey] == 0, 'an invited bot player back into the run: the re-entry rule, as its player')

clean()
realPrint(string.format('test_call_death_timer: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
