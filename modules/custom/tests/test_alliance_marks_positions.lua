-----------------------------------
-- Alliances, positions (alliance_marks.lua): the position calls. Where 6 and 18 members stand around a mark, "to" and
-- "layout" (a mark as the member's camp, the arrival line, a mark placed again), away / side / front / spread / stack
-- around the monster, a healer told to keep away that steps in, and "bring to". The real alliance.lua and
-- alliance_marks.lua on stand-ins; the bot movement functions record what they are told.
--   luajit test_alliance_marks_positions.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_marks_positions.lua <server root>')
local F = dofile(root .. '/modules/custom/tests/alliance_marks_fixture.lua')(root)
local check, A, M = F.check, F.A, F.M

local WAR, WHM, BLM, PLD = 1, 3, 4, 7
local me = F.character(1, 'Sprinkles', WAR, false)
local p1, p2, p3 = { me }, {}, {}
local all, states = {}, {}
local function member(list, n, name, job, back)
    local e = F.character(21000000 + #all + 1, name, job, true)
    e.back = back
    list[#list + 1] = e
    all[#all + 1] = e
    states[e:getID()] = { mode = 'follow' }
    return e
end

local oriel = member(p1, 1, 'Oriel', PLD)
local koten = member(p1, 1, 'Koten', WAR)
local mira = member(p1, 1, 'Mira', WHM, true)
local paku = member(p1, 1, 'Pakukaku', BLM, true)
local wabu = member(p1, 1, 'Wabubabu', BLM, true)
for i = 1, 6 do
    member(p2, 2, string.format('Second%c', 64 + i), i == 1 and WHM or WAR, i == 1)
end

for i = 1, 6 do
    member(p3, 3, string.format('Third%c', 64 + i), i <= 3 and BLM or WAR, i <= 3)
end

local party1 = F.party(unpack(p1))
local party2 = F.party(unpack(p2))
local party3 = F.party(unpack(p3))
F.ally(party1, party2, party3)
for _, e in ipairs(p2) do
    A.register(me, e, 2)
end

for _, e in ipairs(p3) do
    A.register(me, e, 3)
end

A.setFormed(me)
xi.bots.state = function(id)
    return states[id]
end

local function begin(e)
    M.begin(e, states[e:getID()], me)
    return states[e:getID()]
end

local function near(a, b, d)
    return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) <= (d or 0.01)
end

-----------------------------------
-- where members stand around a mark: nobody on anybody
-----------------------------------
for _, count in ipairs({ 6, 18 }) do
    local least = 100
    local spots = {}
    for i = 1, count do
        local x, z = M.ringSpot(i, 2.5)
        for _, other in ipairs(spots) do
            least = math.min(least, math.sqrt((x - other.x) ^ 2 + (z - other.z) ^ 2))
        end

        spots[i] = { x = x, z = z }
    end

    check(least >= 2.49, string.format('%d members around a mark stand at least 2.5 yalms apart (%.2f)', count, least))
end

local x0, z0 = M.ringSpot(1, 2.5)
local x19, z19 = M.ringSpot(19, 2.5)
check(x0 == 0 and z0 == 0 and math.abs(math.sqrt(x19 * x19 + z19 * z19) - 5) < 0.01, 'the first on the mark, the 19th still on the second ring')

-----------------------------------
-- "to <mark>": the mark is the member's camp
-----------------------------------
F.put(me, 0, 0)
M.command(me, 'mark', 'wall')
F.put(me, 100, 0)
M.command(me, 'mark', 'ledge')
F.put(me, 0, 100)
M.command(me, 'mark', 'stairs')
F.put(me, 0, 0)
for _, e in ipairs(all) do
    F.put(e, 50, 50)
end

local answer, problem = M.CALLS.to(me, p3, { 'lege' }, { { party = 3 } })
check(answer == nil and problem == 'no mark called lege', 'to a mark that is not there: says so')
answer, problem = M.CALLS.to(me, all, { 'recovery' }, { { all = true } })
check(problem == 'no recovery mark', 'to recovery with no recovery mark')
check(begin(p3[1]).markHold == nil, 'and nobody moves')

answer = M.CALLS.to(me, p3, { 'ledge' }, { { party = 3 } })
check(answer == 'to ledge' and A.call(p3[1], 'to') == 'ledge' and A.call(oriel, 'to') == nil, '/p pt3 to ledge: the call stands on party 3 only')
local st = begin(p3[1])
check(st.markHold == true and st.markCamp ~= nil and st.markRun == nil, 'a member sent to a mark holds it')
do
    local previous = xi.squad.campInfo
    local pull = { x = 0, y = 0, z = 0, state = 'pulling' }
    xi.squad.campInfo = function() return pull end
    check(begin(p3[1]).markCamp.pullCamp == pull, 'party 3 holds its mark but sees the real camp pull')
    xi.squad.campInfo = previous
    check(begin(p3[1]).markCamp.pullCamp == nil, 'lifting the real camp clears the pull at the mark')
end
check(st.markCamp.x == 100 and st.markCamp.z == 0 and st.markCamp.zone == 100, 'the mark is its camp this turn')
check(st.markCamp.fight == M.CAST_REACH and st.markCamp.back == true, 'one that stays back casts on what the group fights within reach of the mark')
check(begin(p3[5]).markCamp.fight == M.MELEE_REACH, 'one that fights up close attacks only what comes into reach')
check(near(st.campSpot, { x = 100, z = 0 }) and st.campSpot.cx == 100, 'the first of them stands on the mark (its camp spot)')
local spots = {}
for i, e in ipairs(p3) do
    spots[i] = begin(e).campSpot
end

local least = 100
for i = 1, 6 do
    for j = i + 1, 6 do
        least = math.min(least, math.sqrt((spots[i].x - spots[j].x) ^ 2 + (spots[i].z - spots[j].z) ^ 2))
    end
end

check(least >= 2.49, 'the six of them stand apart around the mark')
check(begin(oriel).markHold == nil, 'party 1 was not called: it follows as before')

-- they say when they arrive, once per group
F.said = {}
for _, e in ipairs(p3) do
    begin(e)
end

check(#F.said == 0, 'on their way: nothing is said yet')
for i, e in ipairs(p3) do
    F.put(e, spots[i].x, spots[i].z)
    if i < 6 then
        begin(e)
    end
end

check(#F.said == 0, 'five of six there: not yet')
begin(p3[6])
check(#F.said == 1 and F.said[1].text == 'pt3: at ledge', 'all there: "pt3: at ledge", once (' .. tostring(F.said[1] and F.said[1].text) .. ')')
for _, e in ipairs(p3) do
    begin(e)
end

check(#F.said == 1, 'and not again')

-- a call names the mark, not the spot
F.put(me, 120, 40)
M.command(me, 'mark', 'ledge')
F.put(me, 0, 0)
st = begin(p3[1])
check(st.markCamp.x == 120 and near(st.campSpot, { x = 120, z = 40 }), 'the mark is placed again: the members sent to it go to the new spot')
F.put(me, 120, 40, 30)
M.command(me, 'mark', 'ledge')
st = begin(p3[1])
check(st.markCamp.y == 30 and st.campSpot.y == 30, 'placing a mark on a different floor refreshes the resting spot')
F.put(me, 120, 40)
M.command(me, 'mark', 'ledge')
F.put(me, 0, 0)
st = begin(p3[1])

-- in a fight: the ones that stay back cast from their spot, the others fight as usual
local mob = F.monster(17000001, 'Tiamat')
F.put(mob, 124, 40)
F.put(p3[1], 110, 40)
F.moves = {}
check(M.turn(p3[1], st, me, mob, true) == true and F.moves[p3[1]:getID()].x == 120, 'a mage away from its spot walks back to it and casts from there')
F.put(p3[1], 120, 40)
F.moves, F.moving = {}, {}
check(M.turn(p3[1], st, me, mob, true) == true and F.moves[p3[1]:getID()] == nil and p3[1].looks > 0, 'on its spot it stands and faces the monster')
check(M.turn(p3[5], begin(p3[5]), me, mob, false) == false, 'a melee member at the mark fights what came into reach, as usual')

-- "stay" said after: it stays; "follow" ends it
states[p3[2]:getID()].mode = 'stay'
check(begin(p3[2]).markHold == nil, 'a member told to stay afterwards is not walked to the mark')
states[p3[2]:getID()].mode = 'follow'
A.follow(me, p3)
check(begin(p3[1]).markHold == nil and A.call(p3[1], 'to') == nil, '/p pt3 follow ends it: they follow again')
check(states[p3[1]:getID()].markSlotKey == nil, 'and nothing of the mark is left on the member')

-- "to" calls in a member that recovers from a Raise (alliance_form.lua)
local calledIn = {}
xi.alliance.form = { callIn = function(who)
    calledIn[#calledIn + 1] = who
end }
M.CALLS.to(me, { koten }, { 'wall' }, { { name = 'koten' } })
check(#calledIn == 1 and calledIn[1] == koten, 'a member sent to a mark is called in from its recovery')
M.CALLS.to(me, { koten }, { 'off' })
xi.alliance.form = nil

-- "to" takes a member out of "stay"
states[oriel:getID()].mode = 'stay'
M.CALLS.to(me, { oriel }, { 'wall' }, { { name = 'oriel' } })
check(states[oriel:getID()].mode == 'follow' and begin(oriel).markHold == true, 'a member that stayed and is sent to a mark goes')
F.said = {}
F.put(oriel, 0, 0)
begin(oriel)
check(#F.said == 1 and F.said[1].text == 'at wall' and F.said[1].id == oriel:getID(), 'a single member says it without a name in front')
check(M.CALLS.to(me, { oriel }, { 'off' }) == 'following' and A.call(oriel, 'to') == nil, '"to off" ends it too')

-- the controller goes to another area: the holds end
M.CALLS.to(me, p2, { 'stairs' }, { { party = 2 } })
check(begin(p2[1]).markHold == true, 'party 2 holds the stairs')
me.zone = 101
begin(p2[1])
check(A.call(p2[1], 'to') == nil and begin(p2[1]).markHold == nil, 'you leave the area: the call ends, they come along')
me.zone = 100
begin(p2[1])

-----------------------------------
-- "layout <name>": every party the layout names
-----------------------------------
M.command(me, 'layout', 'air', 'pt2', 'stairs,', 'pt3', 'ledge')
A.setCall(me, p1, 'away', 12)
answer = M.CALLS.layout(me, all, { 'air' }, { { all = true } })
-- (2026-12-14, the owner: one concept, marks) a layout (typed only) gives the parties it names those marks as their marks here
-- and sends them, as "To marks" does
check(answer == 'layout air: to marks: pt2 stairs, pt3 ledge', '/p layout air: ' .. tostring(answer))
check(A.call(p2[1], 'to') == 'stairs' and A.call(p3[1], 'to') == 'ledge' and A.call(oriel, 'to') == nil, 'the parties it names go to their marks')
check(M.assigned(me, 100)[2] == 'stairs' and M.assigned(me, 100)[3] == 'ledge', 'and those are their marks here now')
check(A.call(oriel, 'away') == 12, 'a party it does not name keeps its calls')
check(begin(p2[1]).markCamp.z == 100 and begin(p3[1]).markCamp.x == 120, 'each party goes to its own mark')
check(begin(oriel).markCamp == nil, 'party 1 is not placed by it')
F.said = {}
for _, e in ipairs(p2) do
    local spot = begin(e).campSpot
    F.put(e, spot.x, spot.z)
    begin(e)
end

check(#F.said == 1 and F.said[1].text == 'pt2: at stairs', 'each party says when it is there: ' .. tostring(F.said[1] and F.said[1].text))
M.command(me, 'layout', 'air', 'pt2', 'wall,', 'pt3', 'ledge')
M.CALLS.layout(me, all, { 'air' }, { { all = true } })
check(begin(p2[1]).markCamp.x == 0 and begin(p2[1]).markCamp.z == 0, 'the layout is changed and called again: the party goes to its new mark')
local _, why = M.CALLS.layout(me, all, { 'water' }, { { all = true } })
check(why == 'no layout called water', 'a layout that is not there: says so')
A.follow(me, all)
check(A.call(p2[1], 'to') == nil and A.call(oriel, 'away') == 12 and M.assigned(me, 100)[2] == 'wall', '"follow" ends the marks, not away (2026-12-17); each party\'s mark is kept')
A.endCalls(me, all, A.POSITION)

-- (code review 2026-12-15) a tactic's call sends a party, and leaves the plan's marks as the player set them: "to marks" in
-- the Defaults brings it back there when the tactic is turned off (alliance_calls.lua C.inTactic)
M.command(me, 'layout', 'fall', 'pt2', 'stairs,', 'pt3', 'wall')
A.record(me).dirty = false
local callsBefore = rawget(xi.alliance, 'calls')
xi.alliance.calls = { inTactic = 'fb' }
M.CALLS.to(me, p2, { 'stairs' }, { { party = 2 } })
check(A.call(p2[1], 'to') == 'stairs' and M.assigned(me, 100)[2] == 'wall' and not A.record(me).dirty,
    'a tactic\'s "pt2 to stairs": pt2 goes there, its mark stays wall, the plan is not changed')
answer = M.CALLS.layout(me, all, { 'fall' }, { { all = true } })
check(answer == 'layout fall: to marks: pt2 stairs, pt3 wall' and A.call(p3[1], 'to') == 'wall' and M.assigned(me, 100)[3] == 'ledge' and
    M.assigned(me, 100)[2] == 'wall' and not A.record(me).dirty, 'a tactic\'s layout: the parties go, their marks stay: ' .. tostring(answer))
xi.alliance.calls = callsBefore
answer = M.CALLS.to(me, all, { 'marks' }, { { all = true } })
check(A.call(p2[1], 'to') == 'wall' and A.call(p3[1], 'to') == 'ledge', '"to marks" after it: back to the plan\'s marks: ' .. tostring(answer))
M.CALLS.to(me, p2, { 'stairs' }, { { party = 2 } })
check(M.assigned(me, 100)[2] == 'stairs', 'a call of the player\'s own still makes it the party\'s mark')
M.CALLS.to(me, p2, { 'wall' }, { { party = 2 } })
A.follow(me, all)

-- "not at ledge yet": one called back since is not named, and one stuck short of the mark has not arrived
for _, e in ipairs(p3) do
    F.put(e, 50, 50)
end

M.CALLS.to(me, p3, { 'ledge' }, { { party = 3 } })
F.said = {}
for i, e in ipairs(p3) do
    local spot = begin(e).campSpot
    if i <= 4 then
        F.put(e, spot.x, spot.z)
        begin(e)
    end
end

-- (bots.lua campStuck: a member that cannot get closer makes where it stands its camp spot)
local stuck, calledBack = p3[5], p3[6]
local stuckSt = begin(stuck)
F.put(stuck, stuckSt.campSpot.x + 8, stuckSt.campSpot.z)
stuckSt.campSpot.x = stuckSt.campSpot.x + 8
A.follow(me, { calledBack })
for _, e in ipairs(p3) do
    begin(e)
end

check(#F.said == 0, 'four there, one stuck 8 yalms short, one called back: the group has not arrived')
F.clock = F.clock + M.ARRIVE_WAIT
begin(p3[1])
check(#F.said == 1 and F.said[1].text:find(string.format('%s not at ledge yet', stuck:getName()), 1, true) ~= nil and
    not F.said[1].text:find(calledBack:getName(), 1, true), 'after the wait the stuck member is named, the one called back is not: ' .. tostring(F.said[1] and F.said[1].text))
M.CALLS.to(me, { calledBack }, { 'wall' }, { { name = calledBack:getName() } })
A.follow(me, { calledBack })
F.said = {}
F.clock = F.clock + M.ARRIVE_WAIT
for _, e in ipairs(p3) do
    begin(e)
end

check(#F.said == 0 and M.pending[me:getID()] == nil, 'a group whose only member was called back says nothing and is forgotten')
A.follow(me, all)

-- a melee member on "position withyou" that is sent to a mark: bots.lua does not walk it to the player in a fight
local botsFile = assert(io.open(root .. '/modules/custom/lua/bots.lua', 'rb'))
local botsSrc = botsFile:read('*a'):gsub('\r\n', '\n')
botsFile:close()
check(botsSrc:find('xi.alliance.marks.turn(bot, st, leader, target, false) then\n', 1, true) ~= nil and
    botsSrc:find('bot:getLocalVar(\'SQUAD_POSITION\') == 3 and\n                    bot:getGambitsEnabled() and\n                    st.markCamp == nil\n', 1, true) ~= nil,
    'bots.lua: "withyou" follows the player only while no mark is the member\'s camp (st.markCamp)')
M.CALLS.to(me, { p3[5] }, { 'ledge' }, { { name = p3[5]:getName() } })
check(begin(p3[5]).markCamp ~= nil and M.turn(p3[5], states[p3[5]:getID()], me, mob, false) == false, '(the mark is its camp, and M.turn leaves a melee member there to bots.lua)')
A.follow(me, all)

-----------------------------------
-- positions around the monster
-----------------------------------
F.put(mob, 0, 0)
mob.target = oriel
F.put(oriel, 2, 0) -- (the monster faces +x)
local function placed(e, back)
    F.moves[e:getID()], F.moving[e:getID()] = nil, false
    states[e:getID()].markSpot = nil
    local ok = M.turn(e, begin(e), me, mob, back)
    return ok, F.moves[e:getID()]
end

-- nothing called: as before
local ok, move = placed(koten, false)
check(ok == false and move == nil, 'no position call: a member stands where it always did')

-- away
check(M.CALLS.away(me, { mira, koten }, { '18' }) == 'in fights, at least 18 yalms from the monster' and A.call(mira, 'away') == 18, '/p ... away 18')
F.put(mira, 0, 10)
ok, move = placed(mira, true)
check(ok and move ~= nil and math.abs(math.sqrt(move.x ^ 2 + move.z ^ 2) - 18) < 0.01 and near(move, { x = 0, z = 18 }), 'a mage 10 yalms from the monster steps back to 18, on the side it is on')
F.put(mira, 0, 18)
ok, move = placed(mira, true)
check(ok and move == nil, 'at 18 yalms it stands')
F.put(koten, 1, -1)
ok, move = placed(koten, false)
check(ok and move ~= nil and math.abs(math.sqrt(move.x ^ 2 + move.z ^ 2) - 18) < 0.01, 'a melee member told to keep away leaves the monster too')
A.setCall(me, { paku }, 'away', 8)
F.put(paku, 0, -15)
ok = placed(paku, true)
check(ok == false, 'away less than its usual distance changes nothing')
mob.target = mira
F.stops = {}
ok, move = placed(mira, true)
check(ok and move == nil, 'the monster is on it: it stands and casts')
mob.target = oriel

-- a healer told to keep away steps in to reach who it must cure, and back after
A.setCall(me, { mira }, 'away', 25)
F.put(mira, -25, 0)
oriel.hpp = 40
ok, move = placed(mira, true)
check(ok and move ~= nil and near(move, { x = -16, z = 0 }, 0.1), 'the tank is hurt and out of reach: the healer steps in to 18 yalms from it (' .. tostring(move and move.x) .. ')')
oriel.hpp = 100
F.put(mira, -16, 0)
ok, move = placed(mira, true)
check(ok and move ~= nil and near(move, { x = -25, z = 0 }, 0.1), 'cured: it steps back to 25')
check(M.CALLS.away(me, { mira, koten, paku }, { 'off' }) == 'away off' and A.call(mira, 'away') == nil, '"away off" ends it')
local _, awayWhy = M.CALLS.away(me, { mira }, {})
check(awayWhy ~= nil and A.call(mira, 'away') == nil, 'away without a distance asks for one')
for _, word in ipairs({ 'nan', 'inf', '-inf' }) do
    _, awayWhy = M.CALLS.away(me, { mira }, { word })
    check(awayWhy ~= nil and A.call(mira, 'away') == nil, string.format('"away %s" asks for a distance too', word))
end


-- side and front
check(M.CALLS.side(me, { koten, paku }, {}) == 'in fights, at the monster\'s side', '/p ... side')
ok, move = placed(koten, false)
check(ok and move ~= nil and math.abs(move.x) < 0.01 and math.abs(math.abs(move.z) - 1.8) < 0.01, 'a melee member goes to the monster\'s side, in reach')
local kz = move.z
F.put(paku, -14, 0)
ok, move = placed(paku, true)
check(ok and move ~= nil and math.abs(move.x) < 0.01 and math.abs(math.abs(move.z) - 15) < 0.01 and move.z * kz < 0, 'a mage to the other side, at its own distance')
check(M.CALLS.front(me, { koten }, {}) == 'in fights, in front of the monster' and A.call(koten, 'side') == nil and A.call(koten, 'front') == true, 'front replaces side')
ok, move = placed(koten, false)
check(ok and move ~= nil and near(move, { x = 1.8, z = 0 }), 'in front: between the monster and the one it attacks')
F.put(koten, 1.8, 0)
ok, move = placed(koten, false)
check(ok and move == nil, 'there: it stands and fights')
F.noWay[koten:getID()] = true
F.put(koten, -3, 0)
placed(koten, false)
states[koten:getID()].markSpot.at = F.clock - 5
M.turn(koten, states[koten:getID()], me, mob, false)
states[koten:getID()].markSpot.at = F.clock - 5
check(M.turn(koten, states[koten:getID()], me, mob, false) == false, 'no way to that spot: a melee member goes in as usual')
F.noWay = {}
A.follow(me, all)
check(A.call(koten, 'front') == true and A.call(paku, 'side') == true, '"follow" leaves side and front (2026-12-17): where they stand in a fight is no place')
A.endCalls(me, all, A.POSITION)

-- a change of area ends the calls that hold a place there (to, layout, bring, kite), not where a member stands around
-- the monster or among the others
M.CALLS.to(me, p3, { 'ledge' }, { { party = 3 } })
M.CALLS.layout(me, p2, { 'air' }, { { party = 2 } })
M.CALLS.away(me, { mira }, { '18' })
M.CALLS.side(me, { paku }, {})
M.CALLS.front(me, { koten }, {})
M.CALLS.spread(me, { wabu }, { '6' })
M.CALLS.stack(me, { oriel }, {})
A.setCall(me, { p3[2] }, 'bring', 'ledge')
A.setCall(me, { p3[3] }, 'kite', { mob = 17000001, route = 'loop' })
M.leftArea(me)
check(A.call(p3[1], 'to') == nil and A.call(p2[1], 'layout') == nil and A.call(p3[2], 'bring') == nil and A.call(p3[3], 'kite') == nil and M.pending[me:getID()] == nil,
    'a change of area ends to, layout, bring and kite')
check(A.call(mira, 'away') == 18 and A.call(paku, 'side') == true and A.call(koten, 'front') == true and A.call(wabu, 'spread') == 6 and A.call(oriel, 'stack') == true,
    'away, side, front, spread and stack go along')
A.follow(me, all)
check(A.call(mira, 'away') == 18 and A.call(wabu, 'spread') == 6 and A.call(oriel, 'stack') == nil, 'of these "follow" ends only the stack')
A.endCalls(me, all, A.POSITION)

-- spread
check(M.CALLS.spread(me, { mira }, { 'nan' }) == 'in fights, 6 yalms apart' and A.call(mira, 'spread') == 6, '"spread nan" is a word, not a number: the usual 6 yalms')
check(M.CALLS.spread(me, { mira }, { 'inf' }) == 'in fights, 6 yalms apart' and M.CALLS.spread(me, { mira }, { '999' }) == 'in fights, 30 yalms apart', '"spread inf" too; a large number is cut to the most')
check(M.CALLS.spread(me, { mira, paku, wabu }, { '6' }) == 'in fights, 6 yalms apart', '/p mages spread 6')
local at = {}
for i, e in ipairs({ mira, paku, wabu }) do
    F.put(e, -5, i)
    ok, move = placed(e, true)
    at[i] = move
    check(ok and move ~= nil and math.abs(math.sqrt(move.x ^ 2 + move.z ^ 2) - 15) < 0.01 and move.x < 0, e:getName() .. ' keeps its distance, behind the monster')
end

least = math.min(math.sqrt((at[1].x - at[2].x) ^ 2 + (at[1].z - at[2].z) ^ 2), math.sqrt((at[1].x - at[3].x) ^ 2 + (at[1].z - at[3].z) ^ 2),
    math.sqrt((at[2].x - at[3].x) ^ 2 + (at[2].z - at[3].z) ^ 2))
check(least >= 5.99, string.format('at least 6 yalms between them (%.2f)', least))
for _, case in ipairs({ { 6, 6, 15 }, { 4, 10, 12 }, { 18, 6, 15 } }) do
    local count, n, r = case[1], case[2], case[3]
    local pts, low = {}, 100
    for i = 1, count do
        local a = M.spreadAngle(i, count, n, r)
        for _, other in ipairs(pts) do
            low = math.min(low, math.sqrt((math.cos(a) * r - other.x) ^ 2 + (math.sin(a) * r - other.z) ^ 2))
        end

        pts[i] = { x = math.cos(a) * r, z = math.sin(a) * r }
    end

    local fits = count * 2 * math.asin(n / (2 * r)) <= 2 * math.pi
    check(low >= (fits and n - 0.01 or 2 * r * math.sin(math.pi / count) - 0.01), string.format('%d members, spread %d at %d yalms: %.2f apart', count, n, r, low))
end

-- at a mark, "spread" widens the spots and "stack" closes them
M.CALLS.to(me, { mira, paku, wabu }, { 'wall' })
local a1, a2 = begin(mira).campSpot, begin(paku).campSpot
check(math.abs(math.sqrt((a1.x - a2.x) ^ 2 + (a1.z - a2.z) ^ 2) - 6) < 0.01, 'spread 6 at a mark: 6 yalms between their spots')
-- (2026-12-14, the owner: the later call wins) "stack" after a mark: they leave it and come together; the mark is kept
check(M.CALLS.stack(me, { mira, paku, wabu }, {}) == 'stacking (their marks are kept: To marks sends them back)' and A.call(mira, 'spread') == nil,
    'stack replaces spread, and says the marks are kept')
check(A.call(mira, 'to') == nil and begin(mira).markCamp == nil, 'stack after a mark: they leave the mark')
A.follow(me, all)

-- stack while following: around one of them
M.CALLS.stack(me, { oriel, mira, paku }, {})
F.follows = {}
check(M.turn(mira, begin(mira), me, nil) == true and F.follows[mira:getID()].target == oriel and F.follows[mira:getID()].dist == 1.5, 'between fights the others close up on the tank')
check(M.turn(oriel, begin(oriel), me, nil) == false, 'the one they stack on moves as usual')
check(M.turn(paku, begin(paku), me, mob, true) == true and F.follows[paku:getID()].target == oriel, 'in a fight too')
check(M.turn(koten, begin(koten), me, nil) == false, 'a member that was not called is not placed')
check(M.CALLS.stack(me, { oriel, mira, paku }, { 'off' }) == 'stack off' and M.turn(mira, begin(mira), me, nil) == false, '"stack off" ends it')

-----------------------------------
-- "bring to <mark>": the main tank walks the monster there
-----------------------------------
F.put(mob, 50, 0)
F.put(oriel, 52, 0)
oriel.engaged, oriel.target, mob.target = true, mob, koten
answer, problem = M.CALLS.bring(me, all, { 'to', 'nomark' }, { { all = true } })
check(problem == 'no mark called nomark', 'bring to a mark that is not there')
answer = M.CALLS.bring(me, all, { 'to', 'wall' }, { { all = true } })
check(answer == 'bringing it to wall' and A.call(oriel, 'bring') == 'wall' and A.call(koten, 'bring') == nil, '/p bring to wall: the main tank has the call, nobody else')
st = begin(oriel)
check(st.markHold == true and st.markRun == 'bring', 'it is held by the call')
F.moves = {}
check(M.run(oriel, st, me) == false and F.moves[oriel:getID()] == nil, 'the monster is on someone else: the tank fights for its hate first')
mob.target = oriel
check(M.run(oriel, st, me) == true and near(F.moves[oriel:getID()], { x = 0, z = 0 }), 'the monster is on it: it walks to the mark')
F.put(oriel, 30, 0)
F.put(mob, 50, 0)
F.moving[oriel:getID()] = true
check(M.run(oriel, st, me) == true and F.moving[oriel:getID()] == false, 'the monster fell behind: it waits for it')
F.put(mob, 31, 0)
check(M.run(oriel, st, me) == true and near(F.moves[oriel:getID()], { x = 0, z = 0 }), 'and walks on when it comes')
F.put(oriel, 1, 0)
F.put(mob, 20, 0)
check(M.run(oriel, st, me) == true and A.call(oriel, 'bring') == 'wall', 'at the mark before the monster: it waits there')
F.put(mob, 4, 0)
F.said = {}
check(M.run(oriel, st, me) == false and A.call(oriel, 'bring') == nil and F.said[1].text == 'at wall', 'the monster is at the mark: the call is done and it says so')
check(begin(oriel).markRun == nil, 'and it fights on as usual')
answer = M.CALLS.bring(me, { koten }, { 'ledge' }, { { name = 'koten' } })
check(A.call(koten, 'bring') == 'ledge' and A.call(oriel, 'bring') == nil, 'a named member brings it instead of the main tank')
F.noWay[koten:getID()] = true
mob.target, koten.engaged, koten.target = koten, true, mob
F.put(koten, 5, 0)
st = begin(koten)
F.said = {}
for _ = 1, 3 do
    F.moving[koten:getID()] = false
    M.run(koten, st, me)
end

check(A.call(koten, 'bring') == nil and F.said[1].text == 'no way to ledge', 'no way to the mark: it gives up and says so')
F.noWay = {}

-- the status reads the calls
A.setCall(me, { koten }, 'to', 'wall')
A.setCall(me, { koten }, 'kite', { mob = mob:getID(), route = 'loop' })
check(A.describe.to('wall') == 'at wall' and A.describe.kite({ mob = mob:getID(), route = 'loop' }) == 'kiting Tiamat on loop', 'the calls read in the status')
check(A.describe.kite({ mob = mob:getID(), around = 'wall', radius = 15 }) == 'kiting Tiamat around wall (15 yalms)', 'a kite around a mark too')
A.reset(me, all)
check(A.call(koten, 'to') == nil and A.call(koten, 'kite') == nil and begin(koten).markHold == nil, '"reset" ends every position call and the kite')

-- (2026-12-15, review P2) a member at a mark with a call that acts in fights (side): its walk lasts from turn to turn, so
-- it arrives and stops, and a spot it has no way to is noticed
F.put(mob, 0, 0)
mob.target = oriel
F.put(oriel, 2, 0)
A.setCall(me, { koten }, 'to', 'ledge')
M.CALLS.side(me, { koten }, {})
F.put(koten, -10, 0)
F.moves, F.moving, F.noWay = {}, {}, {}
st = begin(koten)
check(st.markCamp ~= nil and M.turn(koten, st, me, mob, false) == true and F.moves[koten:getID()] ~= nil and F.moves[koten:getID()].n == 1,
    'at a mark, side in a fight: it walks to the monster\'s side')
local sideSpot = F.moves[koten:getID()]
F.clock = F.clock + 1
st = begin(koten)
M.turn(koten, st, me, mob, false)
check(F.moves[koten:getID()].n == 1, 'the next turn, still on its way: no new walk (the walk is not started again every turn)')
F.put(koten, sideSpot.x, sideSpot.z)
F.moving[koten:getID()] = false
st = begin(koten)
check(M.turn(koten, st, me, mob, false) == true and F.moves[koten:getID()].n == 1, 'it arrives and stops there')
F.put(koten, -10, 0)
F.noWay[koten:getID()] = true
local fellBack = nil
for _ = 1, 4 do
    F.clock = F.clock + 3
    st = begin(koten)
    fellBack = M.turn(koten, st, me, mob, false)
end

check(fellBack == false, 'no way to that spot: after three tries a melee member goes in as usual')
F.noWay = {}
A.reset(me, all)

F.finish('test_alliance_marks_positions')
