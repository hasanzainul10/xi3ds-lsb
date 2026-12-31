-- (2026-12-18) bots_hunt.lua / bots.lua: a tell like "go away", "this is my spot" or "scram" to any member of a bot
-- party camped near you: it finishes its fight, then takes another camp, another zone, or ends (H.onMoveAsk,
-- H.moveAway). Words, not the chat AI.
--   luajit test_bots_move_ask.lua <server root>
local root = assert(arg[1], 'usage: test_bots_move_ask.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, detail ~= nil and ('  -- ' .. tostring(detail)) or '', '\n')
    end
end

local function read(name)
    local f = assert(io.open(root .. '/modules/custom/lua/' .. name, 'rb'))
    local s = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return s
end

local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua') -- bots_hunt.lua and its parts
local hunt, bots = HT.text(root), read('bots.lua')
check(HT.compiles(root), 'bots_hunt.lua compiles (60 upvalues, 200 locals)')
check((loadstring or load)(bots, '=bots.lua') ~= nil, 'bots.lua compiles')
local moveAt = bots:find('local okM, handled = pcall(hunt.onMoveAsk, bot, t.from, t.text)', 1, true)
local joinAt = bots:find('partyAsk(t.text) and joinAskedParty(bot, t.from)', 1, true)
local talkAt = bots:find('talk.onTell(bot, t.from, t.text or', 1, true)
check(moveAt and joinAt and talkAt and moveAt < joinAt and moveAt < talkAt, 'bots.lua: the move request is read before the chat answer')
local thinkAt = hunt:find('if h.moveAsk then\n        local moved = H.moveAway(bot, st, h, party)', 1, true)
local timeAt = hunt:find('-- time is up: back to town (the party breaks up)', 1, true)
check(thinkAt and timeAt and thinkAt < timeAt, 'H.think: a move request is handled before the time-up check')

-- the helpers
local a = assert(hunt:find('\n-- (2026-12-18) a player asks a bot party to move', 1, true))
local _, b = assert(hunt:find('\nfunction H%.moveAway%(.-\nend\n', a))
local H, state, said, told, T = { wayDanger = {}, ROOM_WAIT = 1200 }, {}, {}, {}, 1000
local players, camps, left, stopped, blocked = {}, {}, {}, {}, {}
local function d2(p, q) return (p.x - q.x) ^ 2 + (p.z - q.z) ^ 2 end
local env = {
    H = H, state = state, now = function() return T end, d2 = d2, print = function(s) said[#said + 1] = s end,
    isBot = function(e) return e.bot == true end,
    partyBots = function(l) return l.party or { l } end,
    GetPlayerByName = function(n) return players[n] end,
    BotTell = function(id, to, text) told[#told + 1] = { id = id, to = to, text = text } end,
    findCamp = function() return table.remove(camps, 1) end,
    senses = nil,
    stopHunt = function(bot) stopped[#stopped + 1] = bot:getName() return 'home' end,
    BotLeaveParty = function(id) left[#left + 1] = id end,
    BotStop = function() end,
    grounded = function(_, p) return p end,
    GetZone = function(z) return { getName = function() return 'Zone' .. z end } end,
}
local names = {}
for k in pairs(env) do names[#names + 1] = k end
local args = {}
for i, k in ipairs(names) do args[i] = env[k] end
local chunk = assert((loadstring or load)('local ' .. table.concat(names, ', ') .. ' = ...\n' .. hunt:sub(a, b), '=move'))
chunk(unpack(args))
H.partyLevels = function() return nil end
H.onWayBlockSpot = function(z, camp, lvl, untilT) blocked[#blocked + 1] = { z = z, lvl = lvl, untilT = untilT } end
H.partyEndSay = function(bot, h, party, t, why) said[#said + 1] = 'END ' .. why end

-- the words
for _, line in ipairs({ 'go away', 'Go away!', 'move away pls', 'get lost', 'move now', 'this is my spot', "I'm camping here",
    'Im camping here!!', 'Scram', 'scram!', 'shoo', 'can you move?', 'could you guys move please', 'find another camp',
    'this is our camp', "you're in my spot", 'beat it', 'take a hike', 'move', 'Move please', 'leave', 'mine',
    'please go somewhere else', 'get outta here', 'I was here first', 'This camp is mine.', 'leave camp', 'Leave the camp please',
    'leave my camp', 'leave our camp', 'leave this camp', 'leave the spot', 'leave my spot', 'leave this spot', 'leave this area',
    'can you leave here?' }) do
    check(H.isMoveAsk(line) == true, 'asks to move: "' .. line .. '"')
end
for _, line in ipairs({ 'hi', 'how are you?', 'join my party', "don't move", 'dont leave yet', 'nice pull',
    'where do you camp?', 'where is our camp?', 'is my spot free', 'can you heal me?', 'what level are you', 'moving soon?', 'lol' }) do
    check(H.isMoveAsk(line) == false, 'not a move request: "' .. line .. '"')
end

-- a bot party, its leader and a member; you near its camp
local function ent(name, id, bot, zone, pos)
    return { bot = bot, getName = function() return name end, getID = function() return id end,
        getZoneID = function() return zone end, getPos = function() return pos end,
        getMainLvl = function() return 15 end, getPartySize = function(e) return e.party and #e.party or 1 end,
        isEngaged = function(e) return e.engaged == true end, getPartyLeader = function(e) return e.leader end,
        setPos = function(e, x, y, z, r, zone2) e.zoneTo = zone2 end }
end
local camp = { x = 0, y = 0, z = 0 }
local leader = ent('Leader', 1, true, 103, { x = 2, y = 0, z = 0 })
local member = ent('Member', 2, true, 103, { x = 4, y = 0, z = 0 })
local member2 = ent('Member2', 5, true, 103, { x = 6, y = 0, z = 0 })
leader.party = { leader, member, member2 }
member.party, member2.party = leader.party, leader.party
member.leader, member2.leader = leader, leader
local h = { leaderOf = true, zone = 103, camp = camp, huntLvl = 15 }
state[1] = { hunt = h }
state[2] = { hunt = { zone = 103, camp = camp, phase = 'member' } }
state[5] = { hunt = { zone = 103, camp = camp, phase = 'member' } }
local you = ent('Adventurer', 99, false, 103, { x = 30, y = 0, z = 0 })
players.Adventurer = you

check(H.onMoveAsk(member, 'Adventurer', 'nice pull') == false, 'not a move request: left to the other answers')
check(H.onMoveAsk(member, 'Adventurer', 'go away') == true, 'a tell to a member: taken')
check(h.moveAsk and h.moveAsk.by == 'Adventurer', 'the request is on the party leader')
check(told[#told] and told[#told].to == 'Adventurer' and told[#told].id == 2, 'the bot you told answers you by tell', told[#told] and told[#told].text)
check(said[#said]:find("asks Leader's party to move (30 yalms from its camp)", 1, true) ~= nil, 'the log line', said[#said])
check(not said[#said]:find('%%'), 'no percent sign in it')
check(#H.wayDanger[103] == 1 and H.wayDanger[103][1].lvl == 99 and H.wayDanger[103][1].untilT == T + 3600, 'its camp closed to every party for an hour')
check(#blocked == 1 and blocked[1].z == 103, '... the camp table spot too')
check(H.onMoveAsk(member, 'Adventurer', 'go away') == true and told[#told].text ~= nil and h.moveAsk.by == 'Adventurer', 'asked again: "already moving", once')

-- it finishes its fight
leader.engaged = true
check(H.moveAway(leader, state[1], h, leader.party) == nil and h.moveAsk ~= nil, 'in a fight: nothing yet')
leader.engaged = nil

-- another camp in the zone
camps = { { x = 200, y = 0, z = 0 } }
check(H.moveAway(leader, state[1], h, leader.party) == nil and h.camp.x == 200 and h.moveAsk == nil, 'then: another camp in the zone')
check(said[#said]:find('moves away, as Adventurer asked: a camp elsewhere in the zone', 1, true) ~= nil, 'and says so', said[#said])

-- too far, not camping, cooldown
T = T + 10
you.getPos = function() return { x = 500, y = 0, z = 0 } end
check(H.onMoveAsk(leader, 'Adventurer', 'scram') == true and h.moveAsk == nil, 'not near its camp: it says so and stays')
you.getPos = function() return { x = 210, y = 0, z = 0 } end
check(H.onMoveAsk(leader, 'Adventurer', 'scram') == true and h.moveAsk == nil, 'asked again within MOVE_EVERY: no new move')
T = T + 200
check(H.onMoveAsk(leader, 'Adventurer', 'scram') == true and h.moveAsk ~= nil, 'after MOVE_EVERY: asked again, it moves again')

-- no camp here: another zone with room
H.bandFull = function() return false end
H.partyCamp = function() return 104, { x = 5, y = 0, z = 5 } end
check(H.moveAway(leader, state[1], h, leader.party) == 'zoning' and h.zone == 104 and state[2].hunt.zone == 104, 'no camp here: another zone, the members follow')
check(said[#said]:find('it leaves for Zone104', 1, true) ~= nil, 'and says so', said[#said])

-- no camp, every zone full: the party ends
h.zone, h.camp = 103, camp
T = T + 200
you.getPos = function() return { x = 10, y = 0, z = 0 } end
check(H.onMoveAsk(leader, 'Adventurer', 'this is my spot') == true and h.moveAsk ~= nil, 'asked on the new camp')
H.bandFull = function() return true end
check(H.moveAway(leader, state[1], h, leader.party) == 'home', 'no camp, every zone full: the party ends')
check(said[#said - 1] == 'END asked to move by Adventurer, no room for it anywhere' or said[#said] == 'END asked to move by Adventurer, no room for it anywhere', 'the party-end line says why')
check(left[#left - 1] == 2 and left[#left] == 5 and state[2].goHome == true and state[2].noRoomUntil == T + 1200, 'its members leave, go home and do something else')

-- a party with a real player in it: not taken
local mate = ent('Mate', 3, true, 103, { x = 1, y = 0, z = 0 })
mate.party = { mate, you }
mate.leader = you
state[3] = { hunt = { phase = 'member' } }
check(H.onMoveAsk(mate, 'Adventurer', 'go away') == false, 'your own party: not a bot party, left to the other answers')
-- a bot alone with no camp anywhere
local solo = ent('Solo', 4, true, 103, { x = 1, y = 0, z = 0 })
state[4] = {}
check(H.onMoveAsk(solo, 'Adventurer', 'go away') == true and told[#told].to == 'Adventurer', 'a bot not camping: it says so')


-- (2026-12-19) safeguards: a party under MOVE_MIN (3) bots stays; you must be within MOVE_NEAR (50) yalms of its camp
check(H.MOVE_MIN == 3 and H.MOVE_NEAR == 50, 'MOVE_MIN 3, MOVE_NEAR 50')
local dcamp = { x = 1000, y = 0, z = 0 }
local dLead = ent('DuoA', 10, true, 103, { x = 1000, y = 0, z = 0 })
local dMate = ent('DuoB', 11, true, 103, { x = 1002, y = 0, z = 0 })
dLead.party, dMate.party, dMate.leader = { dLead, dMate }, { dLead, dMate }, dLead
local dh = { leaderOf = true, zone = 103, camp = dcamp, huntLvl = 15 }
state[10], state[11] = { hunt = dh }, { hunt = { zone = 103, camp = dcamp, phase = 'member' } }
you.getPos = function() return { x = 1020, y = 0, z = 0 } end
local n, closed = #told, #H.wayDanger[103]
check(H.onMoveAsk(dMate, 'Adventurer', 'go away') == true and dh.moveAsk == nil and #H.wayDanger[103] == closed,
    'a duo: answers, stays, its camp is not closed')
check(#told == n + 1 and told[#told].id == 11, 'the duo member you told answers', told[#told].text)
local smallLine = false
for _, l in ipairs(H.MOVE_SAY.small) do smallLine = smallLine or l == told[#told].text end
check(smallLine, 'with a "there is room" line')
local sLead = ent('Lonely', 12, true, 103, { x = 1000, y = 0, z = 0 })
state[12] = { hunt = { leaderOf = true, zone = 103, camp = dcamp, huntLvl = 15 } }
check(H.onMoveAsk(sLead, 'Adventurer', 'scram') == true and state[12].hunt.moveAsk == nil, 'a lone bot camping: stays')
local soloLine = false
for _, l in ipairs(H.MOVE_SAY.solo) do soloLine = soloLine or l == told[#told].text end
check(soloLine, 'with its own "just me" line', told[#told].text)
state[12] = nil

-- 60 yalms from a 3-bot camp: too far now (was fine under 100)
T = T + 1000
h.zone, h.camp, h.moveAsk = 103, { x = 0, y = 0, z = 0 }, nil
you.getPos = function() return { x = 60, y = 0, z = 0 } end
check(H.onMoveAsk(member, 'Adventurer', 'go away') == true and h.moveAsk == nil, '60 yalms away: too far, stays')
you.getPos = function() return { x = 45, y = 0, z = 0 } end
check(H.onMoveAsk(member2, 'Adventurer', 'go away') == true and h.moveAsk ~= nil, '45 yalms away: it moves')
h.moveAsk = nil


io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
