-----------------------------------
-- Alliances, positions (alliance_marks.lua): kiting along a route (design 7.2). The band maths, where a kiter joins the
-- route, the generated circle, the kite call, and a kite played out second by second against a monster that chases the
-- kiter: it stays inside the 10-20 yalm band, follows the route in order, and gives up when it should.
--   luajit test_alliance_marks_kite.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_marks_kite.lua <server root>')
local F = dofile(root .. '/modules/custom/tests/alliance_marks_fixture.lua')(root)
local check, A, M = F.check, F.A, F.M

local WAR, WHM, THF, PLD = 1, 3, 6, 7
local me = F.character(1, 'Sprinkles', WAR, false)
local oriel = F.character(21000001, 'Oriel', PLD, true)
local koten = F.character(21000002, 'Koten', THF, true)
local mira = F.character(21000003, 'Mira', WHM, true)
F.party(me, oriel, koten, mira)
local states = { [oriel:getID()] = { mode = 'follow' }, [koten:getID()] = { mode = 'follow' }, [mira:getID()] = { mode = 'follow' } }
xi.bots.state = function(id)
    return states[id]
end

-----------------------------------
-- the band: run when the monster is close, stand when it is far
-----------------------------------
local K = M.KITE
check(K.near == 10 and K.far == 20 and K.hp == 30, 'the defaults: a band of 10-20 yalms, give up under 30% HP')
check(K.run > K.near and K.stop < K.far and K.run < K.stop, 'it starts to run and stands inside the band')
check(M.kiteGo(9, false) == true and M.kiteGo(14.9, false) == true, 'the monster closer than the run line: it runs')
check(M.kiteGo(19, true) == false and M.kiteGo(30, true) == false, 'the monster at the stop line or beyond: it stands')
check(M.kiteGo(17, true) == true and M.kiteGo(17, false) == false, 'in between it keeps doing what it did')

-- the next point of the route
local square = { { x = 0, y = 0, z = 0 }, { x = 30, y = 0, z = 0 }, { x = 30, y = 0, z = 30 }, { x = 0, y = 0, z = 30 } }
check(M.kiteNext(square, 2, { x = 10, z = 0 }, K.reach) == 2, 'on its way to a point: that point')
check(M.kiteNext(square, 2, { x = 28, z = 1 }, K.reach) == 3, 'within reach of it: the next one')
check(M.kiteNext(square, 4, { x = 1, z = 29 }, K.reach) == 1, 'after the last point the first again: a loop')
check(M.kiteNext(square, 1, { x = 1, z = 1 }, K.reach, -1) == 4 and M.kiteNext(square, 3, { x = 29, z = 29 }, K.reach, -1) == 2, 'the other way round: the point before')

-- where it joins the route: never through the monster
local joinAt, way = M.kiteStart(square, { x = 14, z = 0 }, { x = 4, z = 0 })
check(joinAt == 2 and way == 1, 'the monster is behind it on its leg: on to the end of the leg, the route\'s way round')
joinAt, way = M.kiteStart(square, { x = 16, z = 0 }, { x = 26, z = 0 })
check(joinAt == 1 and way == -1, 'the monster is ahead on its leg: back to the start of the leg, the other way round')
check(M.kiteStart(square, { x = 20, z = 20 }, { x = 10, z = 10 }) == 3, 'it joins the leg it stands nearest to, away from the monster')

-- a circle around a mark
local circle = M.circle({ x = 100, y = 5, z = -50 }, 15)
local worst = 0
for _, p in ipairs(circle) do
    worst = math.max(worst, math.abs(math.sqrt((p.x - 100) ^ 2 + (p.z + 50) ^ 2) - 15))
end

check(#circle == 16 and worst < 0.001 and circle[1].y == 5, 'a circle of 15 yalms: 16 points on it')
check(#M.circle({ x = 0, y = 0, z = 0 }, 5) == 6, 'a small circle still has 6 points')

-----------------------------------
-- the call
-----------------------------------
F.put(me, 0, 0)
M.command(me, 'mark', 'alpha')
F.put(me, 40, 0)
M.command(me, 'mark', 'beta')
F.put(me, 40, 40)
M.command(me, 'mark', 'gamma')
F.put(me, 0, 40)
M.command(me, 'mark', 'delta')
F.put(me, 20, 20)
M.command(me, 'mark', 'pillar')
M.command(me, 'route', 'loop', 'alpha', 'beta', 'gamma', 'delta')
local mob = F.monster(17000001, 'Shark')
local members = { oriel, koten, mira }
local named = { { name = 'koten' } }

local answer, problem = M.CALLS.kite(me, { koten }, { target = mob }, named)
check(answer == nil and problem == 'kite where? give a route or around <mark>', 'no route: "kite where? give a route or around <mark>"')
answer, problem = M.CALLS.kite(me, { koten }, { 'loop' }, named)
check(problem == 'kite what? target the monster and use <t>', 'no target: asks for one')
answer, problem = M.CALLS.kite(me, members, { 'loop', target = mob }, { { all = true } })
check(problem ~= nil and string.find(problem, 'who kites?', 1, true) ~= nil, 'nobody named and no kiters role: asks who')
answer, problem = M.CALLS.kite(me, { koten }, { 'shark', 'around', 'nomark', '15', target = mob }, named)
check(problem == 'no mark called nomark', 'around a mark that is not there')
F.walkable = function(pos)
    return pos.x < 8
end

answer, problem = M.CALLS.kite(me, { koten }, { 'around', 'pillar', '15', target = mob }, named)
check(problem == 'no room for a circle of 15 yalms around pillar', 'no walkable ground for the circle: says so')
F.walkable = function()
    return true
end

M.spots = {}
answer = M.CALLS.kite(me, { koten }, { 'shark', 'around', 'pillar', '12', target = mob }, named)
local call = A.call(koten, 'kite')
check(answer == 'taking it first, then kiting it around pillar' and call.mob == mob:getID() and call.around == 'pillar' and call.radius == 12, 'kite <t> around pillar 12 (the monster\'s name from <t> is skipped): it says it takes it first')
check((koten.vars.ALLY_GATES or 0) == 0, '(2026-12-15) the Kiting gate waits until the kiter has the monster')
-- (fix 4, item 10) a radius of "nan" is no number: the default 15
M.spots = {}
M.CALLS.kite(me, { koten }, { 'shark', 'around', 'pillar', 'nan', target = mob }, named)
local nanCall = A.call(koten, 'kite')
check(nanCall ~= nil and nanCall.radius == 15, 'kite around pillar nan: the radius is 15, not nan')
M.spots = {}
M.CALLS.kite(me, { koten }, { 'shark', 'around', 'pillar', '12', target = mob }, named)
check((oriel.vars.ALLY_GATES or 0) == 0, 'and for nobody else')
answer = M.CALLS.kite(me, { koten }, { 'shark', 'loop', target = mob }, named)
call = A.call(koten, 'kite')
check(answer == 'taking it first, then kiting it on loop' and call.route == 'loop' and call.around == nil, 'Koten kite <t> loop')
A.setRole(me, 'kiters', { 'mira' })
M.CALLS.kite(me, members, { 'loop', target = mob }, { { all = true } })
check(A.call(mira, 'kite') ~= nil, 'nobody named: the first of the kiters role')
check(M.CALLS.kite(me, members, { 'off' }, { { all = true } }) == 'kite off' and A.call(mira, 'kite') == nil and A.call(koten, 'kite') == nil, 'kite off before anyone had the monster: no "bringing it back"')
check((koten.vars.ALLY_GATES or 0) == 0, 'the Kiting gate is off')
answer, problem = M.CALLS.kite(me, members, { 'off' }, { { all = true } })
check(answer == nil and problem == 'nobody is kiting', '(2026-12-15, play test) kite off with nobody kiting says so')

-----------------------------------
-- a kite played out: the kiter and the monster move, the kiter's turn runs once a second and its steps twice
-----------------------------------
local st = states[koten:getID()]
local function begin()
    M.begin(koten, st, me)
    return st
end

-- the game's part: both move for `dt` seconds; the monster runs at whoever it is after
local function move(dt, kiterSpeed, mobSpeed)
    local order = F.moves[koten:getID()]
    if order ~= nil and F.moving[koten:getID()] then
        local dx, dz = order.x - koten.x, order.z - koten.z
        local d = math.sqrt(dx * dx + dz * dz)
        local step = math.min(d, kiterSpeed * dt)
        if d > 0.001 then
            koten.x, koten.z = koten.x + dx / d * step, koten.z + dz / d * step
        end

        if d <= kiterSpeed * dt then
            F.moving[koten:getID()] = false
        end
    end

    local prey = mob.target
    if prey ~= nil then
        local dx, dz = prey.x - mob.x, prey.z - mob.z
        local d = math.sqrt(dx * dx + dz * dz)
        local step = math.min(math.max(0, d - 2), mobSpeed * dt)
        if d > 0.001 then
            mob.x, mob.z = mob.x + dx / d * step, mob.z + dz / d * step
        end
    end
end

local function second(kiterSpeed, mobSpeed)
    F.timers = {}
    begin()
    local busy = st.markRun ~= nil and M.run(koten, st, me)
    move(0.5, kiterSpeed, mobSpeed)
    for _, timer in ipairs(F.timers) do
        timer.fn(timer.who)
    end

    move(0.5, kiterSpeed, mobSpeed)
    F.clock = F.clock + 1
    return busy
end

F.put(koten, 20, -2)
F.put(mob, 20, -30)
mob.target = oriel
F.put(oriel, 20, -32)
M.CALLS.kite(me, { koten }, { 'loop', target = mob }, named)
check(begin().markRun == 'kite' and st.markHold == true, 'the kiter is held by its call: no pace, no following')

-- it takes the monster first, with nothing held: a member that fights up close goes into melee range and swings, one that
-- stays back casts from where its spells reach (2026-12-15, play test: held from the first second, it never drew the monster)
check(second(5, 0) == true and F.follows[koten:getID()] ~= nil and F.follows[koten:getID()].target == mob, 'the monster is on someone else and far: it goes to it')
check(F.attacks[koten:getID()] == mob and koten:isEngaged(), 'engaged on it, so its own rules run')
check((koten.vars.ALLY_GATES or 0) == 0 and M.kiters[koten:getID()].phase == 'take', 'while it takes the monster the Kiting gate is off: its melee and damage magic run')
F.put(koten, 20, -16)
check(second(5, 0) == true and F.follows[koten:getID()] ~= nil and F.follows[koten:getID()].dist <= K.melee, 'a melee kiter 14 yalms out: it walks into melee range to swing')
F.put(koten, 20, -28)
check(second(5, 0) == true and F.follows[koten:getID()] == nil and F.moves[koten:getID()] == nil, 'in melee range: it stands and fights')
koten.back = true
F.put(koten, 20, -16)
check(second(5, 0) == true and F.follows[koten:getID()] == nil and F.moves[koten:getID()] == nil, 'one that stays back, 14 yalms out: it stands and casts')
koten.back = nil
mob.target = koten
F.put(mob, 20, -8)
F.put(koten, 20, -2)
F.said = {}
second(6, 5)
check(M.kiters[koten:getID()].phase == 'run' and koten.vars.ALLY_GATES == A.GATE.KITE and A.call(koten, 'kite').taken == true, 'the monster is on it: it runs, and now the Kiting gate holds its damage')
check(#F.said == 1 and F.said[1].text == 'I have it, running it on loop', 'one line when it has it: ' .. tostring(F.said[1] and F.said[1].text))
second(6, 5)
check(#F.said == 1, 'and no more chat while it runs')

-- then it runs the route. A monster nearly as fast as the kiter cuts the corners and stays close: the kiter never
-- stops, and is never caught
local low, high, visited, order = 100, 0, {}, {}
for _ = 1, 120 do
    local busy = second(6, 5)
    check(busy == true or A.call(koten, 'kite') == nil, 'the kiter plays its own turn while it kites')
    local d = math.sqrt((koten.x - mob.x) ^ 2 + (koten.z - mob.z) ^ 2)
    low, high = math.min(low, d), math.max(high, d)
    local k = M.kiters[koten:getID()]
    if k ~= nil and order[#order] ~= k.index then
        order[#order + 1] = k.index
        visited[k.index] = true
    end
end

check(A.call(koten, 'kite') ~= nil, 'two minutes later it still kites')
check(visited[1] and visited[2] and visited[3] and visited[4], 'it went round the whole route')
local way = M.kiters[koten:getID()].dir
local inOrder = true
for i = 2, #order do
    inOrder = inOrder and order[i] == (order[i - 1] - 1 + way) % 4 + 1
end

check(inOrder and #order >= 8, 'point after point, one way round, more than once')
check(high <= K.far + 0.5, string.format('the monster is never more than the band behind (%.1f yalms at most)', high))
check(low >= 3.9, string.format('and it is never caught (%.1f yalms at least; it started 6 away, running across)', low))

-- with a real speed edge (Gravity on the monster) it gets ahead, and then keeps the band: it stands while the monster is
-- far behind and runs again before it is close
for _ = 1, 30 do
    second(6, 3)
end

local inBand, total, stood, held = 0, 0, 0, true
for _ = 1, 90 do
    second(6, 3)
    local d = math.sqrt((koten.x - mob.x) ^ 2 + (koten.z - mob.z) ^ 2)
    total = total + 1
    if d >= K.near and d <= K.far + 0.5 then -- (as above: the monster's last half-second step past a corner)
        inBand = inBand + 1
    end

    if not M.kiters[koten:getID()].go then
        stood = stood + 1
        held = held and (koten.vars.GAMBIT_PULLING or 0) == 0
    else
        held = held and (koten.vars.GAMBIT_PULLING or 0) > F.clock
    end
end

check(inBand == total, string.format('with a speed edge every second is inside the 10-20 yalm band (%d of %d)', inBand, total))
check(stood > 10 and stood < total, string.format('it stands part of the time, so its hate rules get their turn (%d of %d seconds)', stood, total))
check(held, '(2026-12-15, soak S) its rules wait while it runs (GAMBIT_PULLING ahead) and run while it stands (0)')

-- the route is placed again: it runs the new one
F.put(me, 80, 0)
M.command(me, 'mark', 'beta')
second(6, 5)
local k = M.kiters[koten:getID()]
check(k.points[2].x == 80, 'a mark of the route is placed again: the kiter runs the new route')

-- it loses the monster: it goes for its hate again
mob.target = oriel
for _ = 1, K.lost + 1 do
    second(6, 0)
end

check(M.kiters[koten:getID()].phase == 'take' and A.call(koten, 'kite') ~= nil, 'the monster turned to someone else: the kiter takes it again')
check((koten.vars.GAMBIT_PULLING or 0) == 0, 'its rules run again while it takes it')
check((koten.vars.ALLY_GATES or 0) == 0, 'and the Kiting gate is off while it does')
mob.target = koten
second(6, 5)
check(M.kiters[koten:getID()].phase == 'run' and koten.vars.ALLY_GATES == A.GATE.KITE, 'and runs again once it has it, the gate on')

-- when it fails
F.said = {}
koten.hpp = 25
check(second(6, 5) == false and A.call(koten, 'kite') == nil, 'under 30% HP the kite is over')
check(F.said[1] ~= nil and F.said[#F.said].text == 'kite broken, bringing it back' and F.said[1].id == koten:getID(), 'and it says so: "kite broken, bringing it back"')
check(begin().markRun == nil and st.markHold == nil and (koten.vars.ALLY_GATES or 0) == 0 and koten.vars.GAMBIT_PULLING == 0, 'it plays as usual again, the Kiting gate is off, its rules run')
koten.hpp = 100

local function restart()
    F.said = {}
    F.put(koten, 20, -2)
    F.put(mob, 20, -8)
    mob.target = koten
    M.CALLS.kite(me, { koten }, { 'loop', target = mob }, named)
    second(6, 5)
    second(6, 5)
end

restart()
koten.effects[xi.effect.BIND] = true
check(second(6, 5) == false and F.said[#F.said].text == 'kite broken, bringing it back', 'bound: the kite is broken')
koten.effects[xi.effect.BIND] = nil
restart()
koten.effects[xi.effect.WEIGHT] = true
check(second(6, 5) == false and A.call(koten, 'kite') == nil, 'weighed down (Gravity): broken too')
koten.effects[xi.effect.WEIGHT] = nil

-- (2026-12-15, soak S) a cast while it runs is no "stuck": standing still through two casts, then moving on, it still kites
restart()
F.casting[koten:getID()] = true
for _ = 1, 6 do
    second(0, 0)
end

F.casting[koten:getID()] = false
check(second(0, 0) == true and A.call(koten, 'kite') ~= nil, 'six seconds of casting in place: not stuck, the kite goes on')
koten.hpp = 100

restart()
F.noWay[koten:getID()] = true
local broke = false
for _ = 1, 6 do
    F.moving[koten:getID()] = false
    broke = broke or second(0, 0) == false
end

check(broke and A.call(koten, 'kite') == nil and F.said[#F.said].text == 'kite broken, bringing it back', 'the route is blocked: broken')
F.noWay = {}

restart()
koten.vars.SQUAD_FIGHT_ON_HOLD = F.clock + 30
check(second(6, 5) == false and F.said[#F.said].text == 'kite off, bringing it back', 'a plain "stop" ends the kite and brings the monster back')
koten.vars.SQUAD_FIGHT_ON_HOLD = 0

restart()
M.stop(me, { koten, oriel })
check(A.call(koten, 'kite') == nil and F.said[#F.said].text == 'kite off, bringing it back', 'M.stop does the same for the call handler')

restart()
mob.alive = false
local before = #F.said
check(second(6, 5) == false and A.call(koten, 'kite') == nil and #F.said == before, 'the monster is dead: the kite just ends')
mob.alive = true

-- a route that lost a mark
restart()
M.command(me, 'mark', 'delete', 'gamma')
F.said = {}
check(second(6, 5) == false and A.call(koten, 'kite') == nil and F.said[#F.said].text == 'route loop: no mark called gamma', 'a mark of the route is deleted: the kite ends and says why')

F.finish('test_alliance_marks_kite')
