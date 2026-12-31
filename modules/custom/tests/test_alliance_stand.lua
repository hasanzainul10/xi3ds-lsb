-----------------------------------
-- (2026-12-17, the owner) Where they stand in a fight, for a player with plans: Tank, Melee and Ranged position, Ranged spacing
-- (alliance_stand.lua), played second by second in a small model of the game: members and the monster walk 5 yalms a second, the
-- monster looks at the one it attacks and goes to it. The ways of bots.lua around it (the order of a fighting turn, casterTurn, the
-- Thief's and the camp tank's) are cut out of the file; alliance.lua and alliance_marks.lua are the real ones.
-- First the fight of the owner's page: Fafnir, a cone in front and a tail behind, a tank swap. Each check is a player's sentence.
--   luajit test_alliance_stand.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_stand.lua <server root>')
local F = dofile(root .. '/modules/custom/tests/alliance_marks_fixture.lua')(root)
local check, A, M = F.check, F.A, F.M

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()
    return (text:gsub('\r\n', '\n'))
end

local src = readAll(root .. '/modules/custom/lua/bots.lua')
local function part(from, to)
    local a = assert(src:find(from, 1, true), 'not found: ' .. from)
    local b = assert(src:find(to, a + 1, true), 'not found: ' .. to)
    return src:sub(a, b - 1)
end

-----------------------------------
-- the pieces
-----------------------------------
local states, camp, plans = {}, nil, true
xi.v2 = { party = { alliancesOn = function() return true end, campInfo = function() return camp end }, member = { cardOf = function() return nil end } }
xi.bots.state = function(id) return states[id] end
xi.bots.planned = function() return plans end
xi.bots.steppingIn = function() return false end
xi.squad.plansOn = function() return plans end
xi.alliance.calls =
{
    plansFor = function() return plans end,
    planValue = function(bot, _, key) return plans and A.call(bot, key) or nil end,
}
xi.job.THF, xi.effect.SNEAK_ATTACK, xi.effect.TRICK_ATTACK, xi.settings = 6, 65, 87, { main = {} }
BotAbility = function() end
BotFoesOn = function() return 0 end
GetAbility = function(id) return { getRecastID = function() return id end } end

local stand = assert(loadfile(root .. '/modules/custom/lua/alliance_stand.lua'))()
check(A.stand == stand, 'alliance_stand.lua is there')
local partyPlay = package.loaded['modules/custom/lua/bots_party']

local turnOf = assert((loadstring or load)(table.concat({
    'local partyPlay, MELEE_STOP = ...\n',
    part('local thiefSpots = {}', '-- (2026-11-30, Discord SprinklesAK "Caster bots stand too far away"'),
    part('xi.bots.CASTER = {', '-- (unified gambits, 2026-12-05) a squad mate\'s engage delay'),
    part('-- stands: (2026-12-17, plans) the player chose this distance', '-- (2026-11-30, Discord SprinklesAK) a bot that died with you'),
    part('xi.bots.CAMP_TANK = {', '-- (2026-12-12) tell the camp that a pull is over'),
    'return function(bot, st, leader, target, camp, id)\n',
    part('                local stand = xi.bots.standBy(bot, leader)', '                -- the server only lets a character swing at'),
    '\nend',
}), '=bots.lua (a fighting turn)'))(partyPlay, 1.6)

-----------------------------------
-- the model
-----------------------------------
local SPEED = 5
local me = F.character(1, 'Player', 1, false)
local names, all = {}, {}
local nextId = 21000001
local function member(name, job, back, range)
    local e = F.character(nextId, name, job, true)
    nextId = nextId + 1
    e.back, e.standOff, e.engaged = back, range, true
    e.getGambitsEnabled = function() return true end
    e.playsBySquadRules = function() return true end
    e.isBehind = function() return false end
    e.getCurrentAction, e.getSpeed = function() return 1 end, function() return 50 end -- (xi.bots.stuckTurn)
    states[e.id] = { mode = 'follow' }
    names[name], all[#all + 1] = e, e
    return e
end

xi.bots.usingItem = function() return false end
local koten, oriel = member('Koten', 7, false), member('Oriel', 7, false)
local sten, wabu = member('Sten', 1, false), member('Wabu', 1, false)
local mira, paku = member('Mira', 3, true, 15), member('Paku', 4, true, 15)
F.party(me, koten, oriel, sten, wabu, mira, paku)
for _, e in ipairs(all) do
    A.register(me, e, 1)
end

A.ensure(me)
A.setRole(me, 'tanks', { 'Koten', 'Oriel' })

local dragon = F.monster(0x1000000 + 100 * 4096 + 1, 'Fafnir')
dragon.hitbox = 4.2 -- (as in the game; most monsters have 1.8 or less)
local orders = {}
local function front()
    local t = dragon.target
    return math.atan2(t.z - dragon.z, t.x - dragon.x)
end

local function turned(a, b)
    return math.abs((a - b + math.pi) % (2 * math.pi) - math.pi)
end

-- degrees from where the monster looks
local function off(e)
    return math.deg(turned(math.atan2(e.z - dragon.z, e.x - dragon.x), front()))
end

local function far(a, b)
    return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
end

-- bots.cpp: nobody stands closer than 1.25 yalms to another (botnav::separated), a place given to one is kept for it while it walks and for five seconds, and
-- one that is taken is looked for again 0.8 yalms round it (reserveCombatDestination). The place next to a monster is the nearest
-- free one of sixteen round it, then of a second ring (chooseCombatPosition). BotMoveTo goes to the very point, when there is ground
local GAP = 1.25
local claims, searches = {}, 0
local function freeSpot(p, id)
    searches = searches + 1
    if not F.walkable(p) or far(p, me) < GAP then
        return false
    end

    for _, e in ipairs(all) do
        local claim = claims[e.id]
        if
            e.id ~= id and
            e.alive and
            ((not F.moving[e.id] and far(p, e) < GAP) or (claim ~= nil and (F.clock < claim.till or F.moving[e.id]) and far(p, claim) < GAP))
        then
            return false
        end
    end

    return true
end

local function ring(x, z, r, angle, id)
    for i = 0, 15 do
        local a = angle + (i == 0 and 0 or math.floor((i + 1) / 2) * (i % 2 == 1 and 1 or -1)) * math.pi / 8
        local p = { x = x + math.cos(a) * r, y = 0, z = z + math.sin(a) * r }
        if freeSpot(p, id) then
            return p
        end
    end

    return nil
end

local function goTo(id, p)
    claims[id] = { x = p.x, z = p.z, till = F.clock + 5 }
    F.moves[id], F.moving[id], F.follows[id] = { x = p.x, y = 0, z = p.z }, far(F.world[id], p) > 0.15, nil
    return true
end

BotMoveTo = function(id, x, y, z)
    orders[id] = (orders[id] or 0) + 1
    if F.noWay[id] or not F.walkable({ x = x, y = y, z = z }) then
        return false
    end

    claims[id] = nil
    F.moves[id], F.moving[id], F.follows[id] = { x = x, y = y, z = z }, true, nil
    return true
end

BotCombatMoveTo = function(id, x, y, z)
    orders[id] = (orders[id] or 0) + 1
    local e, wanted = F.world[id], { x = x, y = y, z = z }
    local p = not F.noWay[id] and ((freeSpot(wanted, id) and wanted) or ring(x, z, 0.8, math.atan2(e.z - z, e.x - x), id)) or nil
    if p == nil then
        claims[id], F.moves[id], F.follows[id], F.moving[id] = nil, nil, nil, false
        return false
    end

    return goTo(id, p)
end

local slots = {}
BotFollow = function(id, target, dist)
    if target.kind ~= xi.objType.MOB then
        F.follows[id], F.moves[id], F.moving[id] = { target = target, dist = dist }, nil, true
        return true
    end

    local e, slot = F.world[id], slots[id]
    local kept = slot ~= nil and slot.mob == target and { x = target.x + slot.x, z = target.z + slot.z } or nil
    local most = math.max(1.8, e:getMeleeRange(target) - 0.4)
    local near = math.min(math.max(1.8, math.max(dist, target.hitbox + 0.8)), most)
    local p = (kept ~= nil and freeSpot(kept, id) and kept) or nil
    for n = 0, p == nil and 1 or -1 do
        p = p or ring(target.x, target.z, math.min(near + n * 0.8, most), math.atan2(e.z - target.z, e.x - target.x), id)
    end

    if p == nil then
        F.moves[id], F.moving[id] = nil, false
        return true
    end

    slots[id] = { mob = target, x = p.x - target.x, z = p.z - target.z }
    return goTo(id, p)
end
BotCombatFollow = BotFollow
for _, e in ipairs(all) do
    e.getMeleeRange = function(_, target) return (target and target:getHitboxSize() or 1) + 2.4 end
end

local function step(e, to, stop, speed)
    local d = far(e, to)
    local go = math.min(speed, math.max(0, d - stop))
    if go > 0 then
        e.x, e.z = e.x + (to.x - e.x) * go / d, e.z + (to.z - e.z) * go / d
    end

    return d - go <= stop + 0.01
end

local inCone, most, hate = {}, 0, nil -- seconds in a cone, the most the monster turned in a second
local CONE = 45
local lastFront = nil
local second -- (each member fights e.mob, the dragon unless a test says another)
local others = {}
second = function()
    F.clock = F.clock + 1
    for _, c in pairs(A.records) do
        A.tickRecord(me, c, F.clock)
    end

    if hate ~= nil then
        hate()
    end

    for _, e in ipairs(all) do
        if e.alive then
            local st = states[e.id]
            local dragon = e.mob or dragon
            e.target = dragon
            M.begin(e, st, me)
            if st.markRun then
                M.run(e, st, me)
            elseif e.back then
                xi.bots.backTurn(e, st, me, dragon, camp, partyPlay)
            else
                turnOf(e, st, me, dragon, st.markCamp or camp, e.id)
            end
        end
    end

    for _ = 1, 4 do
        for _, e in ipairs(all) do
            local goal, f = F.moves[e.id], F.follows[e.id]
            if goal ~= nil and F.moving[e.id] and not F.casting[e.id] then
                if step(e, goal, 0, SPEED / 4) then
                    F.moving[e.id] = false
                end
            elseif f ~= nil and not F.casting[e.id] then
                F.moving[e.id] = not step(e, f.target, f.dist + (f.target.hitbox or 0), SPEED / 4)
            end
        end

        if dragon.target ~= nil and not dragon.still then
            step(dragon, dragon.target, dragon.hitbox + 2, SPEED / 4)
        end

        for _, mob in ipairs(others) do
            step(mob, mob.target, mob.hitbox + 2, SPEED / 4)
            mob.rot = (-math.atan2(mob.target.z - mob.z, mob.target.x - mob.x) / (2 * math.pi) * 256) % 256
        end
    end

    if dragon.target ~= nil then
        dragon.rot = (-front() / (2 * math.pi) * 256) % 256
        most = math.max(most, lastFront ~= nil and math.deg(turned(front(), lastFront)) or 0)
        lastFront = front()
        for _, e in ipairs(all) do
            local angle = off(e)
            if e.alive and (e.mob or dragon) == dragon and e ~= dragon.target and far(e, dragon) < 30 and (angle < CONE or angle > 180 - CONE) then
                inCone[e.name] = (inCone[e.name] or 0) + 1
            end
        end
    end
end

local function run(n)
    inCone, orders, most = {}, {}, 0
    for _ = 1, n do
        second()
    end
end

local function cones()
    local out = {}
    for name, n in pairs(inCone) do
        out[#out + 1] = string.format('%s %d s', name, n)
    end

    table.sort(out)
    return table.concat(out, ', ')
end

local function moved()
    local n = 0
    for _, k in pairs(orders) do
        n = n + k
    end

    return n
end

local function rows(tankpos, melee, ranged, spacing)
    A.setCall(me, all, 'tankpos', tankpos)
    A.setCall(me, all, 'meleepos', melee)
    A.setCall(me, all, 'rangedpos', ranged)
    A.setCall(me, all, 'spacing', spacing)
end

local function start(tank)
    for _, key in ipairs({ 'to', 'away', 'stack', 'pos' }) do
        A.clearCall(me, all, key)
    end

    for n, e in ipairs(all) do
        e.alive, e.effects, e.mob = true, {}, nil
        F.put(e, 30 + n * 1.2, -12 - n)
        states[e.id] = { mode = 'follow' }
        F.moves[e.id], F.follows[e.id], F.moving[e.id], F.casting[e.id] = nil, nil, false, nil
    end

    stand.mobs, stand.seconds, stand.swaps, stand.held, stand.given, M.cache, M.toldFar, others = {}, {}, {}, {}, {}, {}, {}, {}
    me.engaged, me.target, me.alive, me.vars.SQUAD_ROLE = false, nil, true, 2
    A.setRole(me, 'tanks', { 'Koten', 'Oriel' })
    camp, F.said, lastFront = nil, {}, nil
    F.blocked, F.walkable = function() return false end, function() return true end
    F.put(me, 30, -20)
    F.put(dragon, 22, 0)
    claims, slots, dragon.hitbox, dragon.effects = {}, {}, 4.2, {}
    dragon.alive, dragon.target, dragon.still, hate = true, tank, nil, nil
end

-- the new main tank takes the hate two seconds after it is the main tank (its Provoke)
local function provoke()
    local since = nil
    return function()
        local tank = A.mainTank(me)
        if tank ~= nil and tank ~= dragon.target then
            since = since or F.clock
            if F.clock - since >= 2 and far(tank, dragon) <= 20 then
                dragon.target, since = tank, nil
            end
        else
            since = nil
        end
    end
end

local store = A.plan(me)
store.zones = { [100] = { marks = { tank = { x = 0, y = 0, z = 0 }, back = { x = 4, y = 0, z = 15 } }, routes = {}, layouts = {} } }

-----------------------------------
-- Fafnir, as the page says: the tank on mark A, melee at the side, the others on mark B
-----------------------------------
start(koten)
rows('tank', 'side', 'any', 4)
A.setCall(me, { mira, paku }, 'to', 'back')
hate = provoke()
run(40)
check(far(koten, { x = 0, z = 0 }) <= 1.6, 'Koten took the dragon to mark A and stands there')
check(far(dragon, koten) <= dragon.hitbox + 2.1, 'the dragon came along')
for _, e in ipairs({ oriel, sten, wabu }) do
    check(off(e) > CONE and off(e) < 180 - CONE and far(e, dragon) <= dragon.hitbox + 2.4, string.format('%s stands at its side, in reach (%d degrees, %.1f yalms)', e.name, off(e), far(e, dragon)))
end

check(math.abs(far(mira, paku) - 4) <= 1.6 and far(mira, { x = 4, z = 15 }) <= 5, string.format('Mira and Paku stand around mark B, 4 yalms apart (%.1f)', far(mira, paku)))
run(60)
check(cones() == '', 'for a minute nobody but Koten is in front of it or behind it: ' .. cones())
check(moved() == 0, 'and nobody walks about: ' .. moved() .. ' walks')

local facing = front()
check(select(2, A.swap(me)) == 'coming' and A.mainTank(me) == koten, 'tank swap: Oriel is on the way, Koten still tanks')
run(1)
local there = nil
for n = 1, 14 do
    local before, d = A.mainTank(me), far(oriel, koten)
    second()
    if before == koten and A.mainTank(me) == oriel then
        there = { n = n, d = d } -- (where it stood when the swap was done, at the start of this second)
    end
end

check(there ~= nil and there.d <= 2.6, string.format('Oriel takes over only when it stands beside Koten (after %s s, %.1f yalms)', there and there.n or 'no', there and there.d or 99))
check(dragon.target == oriel, 'the dragon is on Oriel')
run(15)
local swapTurn = math.deg(turned(front(), facing))
check(math.deg(turned(front(), facing)) <= 25, string.format('the dragon looks the same way as before (%d degrees)', math.deg(turned(front(), facing))))
check(most <= 25, string.format('and hardly turned meanwhile (%d degrees in a second at most)', most))
check(far(oriel, { x = 0, z = 0 }) <= 3.2, 'Oriel stands on mark A')
run(40)
check(off(koten) > CONE and off(koten) < 180 - CONE, string.format('Koten went to its side (%d degrees)', off(koten)))
check(cones() == '', 'and nobody else is in a cone: ' .. cones())
check(moved() == 0, 'nobody walks about: ' .. moved())

-----------------------------------
-- the same without mark B: Ranged position Side, at 15 yalms
-----------------------------------
start(koten)
rows('tank', 'side', 'side', 4)
hate = provoke()
run(45)
local function ranged(text)
    for _, e in ipairs({ mira, paku }) do
        check(off(e) > CONE and off(e) < 180 - CONE and math.abs(far(e, dragon) - 18.2) <= 4, string.format('%s: %s at its side, 15 yalms from its edge (%d degrees, %.1f)', text, e.name, off(e), far(e, dragon)))
    end

    check(far(mira, paku) >= 3, string.format('%s: they keep their room (%.1f)', text, far(mira, paku)))
end

ranged('before the swap')
run(30)
check(cones() == '' and moved() == 0, 'nobody in a cone, nobody walks: ' .. cones() .. ' ' .. moved())
A.swap(me)
run(40)
check(A.mainTank(me) == oriel and dragon.target == oriel, '(the swap is done)')
ranged('after the swap')
run(30)
check(cones() == '' and moved() == 0, 'after the swap nobody in a cone: ' .. cones() .. ' ' .. moved())

-----------------------------------
-- (soak of round 4) Koten, Oriel, Koten, Oriel on a mark, more than a minute between: each is on it at once, and the dragon hardly turns
-----------------------------------
-- swaps to the other tank. -> the seconds until it has the monster on the mark, the most degrees the front was off, and the yalms the new
-- tank walked from the moment it was the main tank until the hate was its own
local function swapOver(mark)
    local old, looks = dragon.target, front()
    local new = old == koten and oriel or koten
    A.swap(me)
    local n, worst, hop, from, at = 0, 0, 0, nil, nil
    while n < 60 and at == nil do
        n = n + 1
        second()
        worst = math.max(worst, math.deg(turned(front(), looks)))
        if dragon.target == old and A.mainTank(me) == new then
            from = from or { x = new.x, z = new.z }
            hop = math.max(hop, far(new, from))
        end

        if dragon.target == new and far(new, mark) <= 3 then
            at = n
        end
    end

    for _ = 1, 20 do
        second()
        worst = math.max(worst, math.deg(turned(front(), looks)))
    end

    return at or 99, worst, hop
end

start(koten)
rows('tank', 'side', 'side', 4)
hate = provoke()
run(45)
for n = 1, 5 do
    local took, worst, hop = swapOver({ x = 0, z = 0 })
    check(took <= 12 and worst <= 15 and hop < 0.3, string.format('swap %d on a mark: there after %d s, the front at most %d degrees off, no place in between (%.1f yalms)', n, took, worst, hop))
    check(far(dragon.target, { x = 0, z = 0 }) <= 1.6, string.format('swap %d: it stands on the mark (%.1f yalms)', n, far(dragon.target, { x = 0, z = 0 })))
    run(70)
end

-- the same while I fight it too, and with Tank position "front"
for _, place in ipairs({ 'tank', 'front' }) do
    start(koten)
    rows(place, 'side', 'side', 4)
    me.engaged, me.target = true, dragon
    hate = provoke()
    run(45)
    for n = 1, 3 do
        local spot = place == 'tank' and { x = 0, z = 0 } or { x = dragon.target.x, z = dragon.target.z }
        local took, worst, hop = swapOver(spot)
        check(took <= 12 and worst <= 20 and hop < 0.3, string.format('I fight it, Tank position %s, swap %d: %d s, the front at most %d degrees off, %.1f yalms in between', place, n, took, worst, hop))
        run(70)
    end
end

me.engaged, me.target = false, nil

-- the old tank was not at the mark: the new one goes there from his place
start(koten)
rows('tank', 'side', 'any', 4)
hate = provoke()
run(45)
A.swap(me)
run(80)
A.setCall(me, { koten }, 'tankpos', 'front')
A.setCall(me, { oriel }, 'tankpos', 'front')
F.put(oriel, 0, 25)
run(30)
F.put(oriel, 0, 25)
F.put(dragon, 0, 31)
run(20)
A.setCall(me, all, 'tankpos', 'tank')
A.swap(me)
run(30)
check(dragon.target == koten and far(koten, { x = 0, z = 0 }) <= 3.1, string.format('a tank for the second time, away from the mark: he takes it there (%.1f yalms)', far(koten, { x = 0, z = 0 })))

-- hate that bounces for a second or two does not start the clock again: he gives up as before
start(koten)
rows('tank', 'side', 'any', 4)
dragon.still = true
local there, calm = 0, nil
for n = 1, 400 do
    dragon.target = n % 8 < 2 and sten or koten
    second()
    there = there + (far(koten, { x = 0, z = 0 }) <= 3 and 1 or 0)
end

check(there == 0 and F.heard('does not come to'), string.format('the hate bounces each few seconds: he still gives up the mark and says so (%d s there)', there))
orders = {}
for n = 1, 60 do
    dragon.target = n % 8 < 2 and sten or koten
    second()
end

check(far(koten, dragon) <= dragon.hitbox + 2.4, 'and holds it where it is')

-- a bound one at his second turn: he stays by it, and takes it to the mark when it is free
start(koten)
rows('tank', 'side', 'any', 4)
hate = provoke()
run(45)
A.swap(me)
run(80)
F.put(dragon, 14, 0)
F.put(oriel, 8.5, 0)
dragon.still, dragon.effects[xi.effect.BIND] = true, true
A.swap(me)
run(30)
check(dragon.target == koten and far(koten, dragon) <= dragon.hitbox + 2.4, string.format('a bound one at his second turn: he stays by it (%.1f yalms)', far(koten, dragon)))
dragon.still, dragon.effects[xi.effect.BIND] = nil, nil
run(12)
check(far(koten, { x = 0, z = 0 }) <= 3.1, string.format('free again: to the mark at once (%.1f yalms)', far(koten, { x = 0, z = 0 })))

-- (soak) he gets it 2.9 yalms from the mark: he steps onto it. One who stood on it and is pushed that far does not walk for it
start(koten)
rows('tank', 'side', 'any', 4)
F.put(koten, 0, 2.9)
dragon.target = koten
stand.seconds = {}
states[koten.id].tankMark, states[koten.id].standRole = nil, nil
run(8)
check(far(koten, { x = 0, z = 0 }) <= 1.6, string.format('2.9 yalms from the mark: he steps onto it (%.1f yalms)', far(koten, { x = 0, z = 0 })))
F.put(koten, 0, 2.5)
check(stand.holdMark(koten, states[koten.id], me, dragon) and far(koten, { x = 0, z = 0 }) > 2.4 and states[koten.id].tankMark.there == true, 'pushed 2.5 yalms off it: he stays')

-- (soak) his time for the mark is real time, also when his turns are four seconds apart; what the monster spent on somebody else does not count
start(koten)
rows('tank', 'side', 'any', 4)
F.put(koten, 12, 0)
F.put(dragon, 18, 0)
dragon.target, dragon.still = koten, true
states[koten.id].tankMark = nil
local function held(gap)
    F.clock = F.clock + gap
    stand.seconds = {}
    stand.holdMark(koten, states[koten.id], me, dragon)
    return F.clock - states[koten.id].tankMark.since
end

held(1)
local spent = 0
for _ = 1, 5 do
    F.put(koten, 12, 0)
    spent = held(4)
end

check(spent == 20, string.format('five turns four seconds apart are 20 s: %d', spent))
check(held(30) == 20, 'half a minute away from it does not count')
dragon.still = nil

-- no way to the mark: that stays, also at his second turn, and is said once
start(koten)
rows('tank', 'side', 'any', 4)
F.walkable = function(pos) return far(pos, { x = 0, z = 0 }) > 6 end
hate = provoke()
run(60)
local function saidNoWay(id)
    local k = 0
    for _, line in ipairs(F.said) do
        k = k + ((line.text:find('no way to', 1, true) and line.id == id) and 1 or 0)
    end

    return k
end

local noWays = saidNoWay(koten.id)
check(noWays >= 1, '(no way to the mark is said)')
A.swap(me)
run(80)
local both = saidNoWay(koten.id)
A.swap(me)
run(80)
check(dragon.target == koten and saidNoWay(koten.id) == both and states[koten.id].tankMark.noWay == true and far(koten, dragon) <= dragon.hitbox + 2.4,
    'no way to the mark: not tried again at his second turn, he holds it where the fight is')
F.walkable = function() return true end

-----------------------------------
-- a swap never hangs
-----------------------------------
start(koten)
rows('front', 'side', 'any', 3)
run(20)
F.noWay[oriel.id] = true
A.swap(me)
run(stand.SWAP.most + 1)
check(A.mainTank(me) == oriel, 'no way to the old tank: after 12 seconds Oriel takes over all the same')
F.noWay[oriel.id] = nil
start(koten)
rows('front', 'side', 'any', 3)
run(20)
A.swap(me)
run(1)
koten.alive = false
run(1)
check(A.mainTank(me) == oriel and stand.swaps[me.id] == nil, 'the old tank falls meanwhile: Oriel takes over at once')
start(koten)
rows('front', 'side', 'any', 3)
run(10)
dragon.target = paku
check(select(2, A.swap(me)) == nil and A.mainTank(me) == oriel, 'the dragon runs loose already: the swap is at once')
start(koten)
rows('front', 'side', 'any', 3)
run(20)
A.swap(me)
oriel.effects[xi.effect.WEAKNESS] = true
run(2)
check(A.mainTank(me) == koten and stand.swaps[me.id] == nil and F.heard('cannot take over now'), 'Oriel cannot take it any more: Koten keeps it, and it is said')

-----------------------------------
-- Behind, and the way there: never through its front
-----------------------------------
start(koten)
rows('front', 'behind', 'any', 3)
run(25)
for _, e in ipairs({ sten, wabu, oriel }) do
    check(off(e) >= 180 - 64, string.format('Melee position Behind: %s (%d degrees)', e.name, off(e)))
end

check(far(sten, wabu) >= GAP and far(sten, oriel) >= GAP, 'side by side, not on one spot')
-- it turns for a moment (an add, a spell) and back
run(5)
local keep = dragon.target
dragon.still, dragon.target = true, mira
run(1)
dragon.target = keep
run(6)
check(moved() == 0, 'it looks at Mira for a second: nobody walks (' .. moved() .. ')')
-- it turns for good: the tank runs round it
dragon.still = true
local at = { x = dragon.x - (koten.x - dragon.x), z = dragon.z - (koten.z - dragon.z) }
F.put(koten, at.x, at.z)
run(30)

for _, e in ipairs({ sten, wabu, oriel }) do
    check(off(e) >= 180 - 64, string.format('it turned round for good: %s walks behind it again (%d degrees)', e.name, off(e)))
end

local S = stand
local walk = {}
for _, place in ipairs(S.places('behind', math.rad(20), { 8 }, 1.3, 'melee')) do
    walk[#walk + 1] = place.a
end

check(walk[1] > math.rad(90) and walk[1] < math.rad(180), 'one that stands 20 degrees left of its front goes round on the left')
walk = S.places('behind', math.rad(340), { 8 }, 1.3, 'melee')
check(walk[1].a > math.rad(180) and walk[1].a < math.rad(270), 'one on the right goes round on the right')
dragon.still = nil

-----------------------------------
-- who is what: by what it does, not by its job
-----------------------------------
start(koten)
rows('front', 'side', 'behind', 3)
mira.back, mira.standOff = false, nil
run(30)
check(off(mira) > CONE and off(mira) < 180 - CONE and far(mira, dragon) <= 9, 'a White Mage with Range Melee stands close, at the Melee position, whether it hits or not')
check(off(paku) >= 180 - 60 and math.abs(far(paku, dragon) - 18.2) <= 4, 'a Black Mage with Range 15: at the Ranged position, Behind')
mira.back, mira.standOff = true, 15
run(30)
check(off(mira) >= 180 - 60 and far(mira, dragon) >= 14, 'her Range set to 15: she walks to the others by herself')
check(koten == dragon.target and off(koten) < 1, '(the active tank goes by its own row)')
A.setCall(me, { sten }, 'meleepos', 'behind')
run(20)
check(off(sten) >= 180 - 60 and off(wabu) < 180 - CONE, 'a row for one person: Sten behind, Wabu at the side')
A.setCall(me, { sten, paku }, 'pos', 6)
run(30)
check(off(sten) < 180 - CONE and off(paku) < 180 - CONE, '"position side" of a tactic counts at any Range')
A.clearCall(me, { sten, paku }, 'pos')

-----------------------------------
-- Any, and Ranged spacing
-----------------------------------
start(koten)
rows('front', 'any', 'any', 5)
run(15)
F.put(mira, dragon.x + 18, dragon.z + 2)
F.put(paku, dragon.x + 18, dragon.z + 3)
run(1)
local mx, mz = mira.x, mira.z
run(12)
check(far(mira, paku) >= 4.5 and far(mira, { x = mx, z = mz }) < 0.1, string.format('Any: Mira stays, Paku steps aside to 5 yalms (%.1f)', far(mira, paku)))
run(20)
check(moved() == 0, 'and they stay so: ' .. moved())
A.setCall(me, all, 'spacing', 0)
run(20)
check(far(mira, paku) <= 3.5, string.format('spacing 0: close together (%.1f)', far(mira, paku)))
-- not while it casts
F.put(paku, mira.x, mira.z)
A.setCall(me, all, 'spacing', 5)
F.casting[paku.id] = true
run(8)
check(moved() == 0, 'one that casts does not move')
F.casting[paku.id] = nil
run(10)
check(far(mira, paku) >= 4.5, 'after the spell it does')

-----------------------------------
-- no room, a mark, a camp
-----------------------------------
start(koten)
rows('front', 'any', 'side', 3)
F.walkable = function(pos) return pos.z - dragon.z < 6 end -- (a wall on one side)
run(40)
check(off(mira) > CONE and off(mira) < 180 - CONE and off(paku) > CONE and off(paku) < 180 - CONE and mira.z - dragon.z < 6 and paku.z - dragon.z < 6,
    string.format('a wall on one side: both stand on the other (%d, %d degrees)', off(mira), off(paku)))
start(koten)
rows('front', 'any', 'side', 3)
F.walkable = function(pos) return math.abs(pos.z - dragon.z) < 4 end -- (a narrow way)
run(40)
check(far(mira, dragon) > 12 and far(mira, dragon) < 25, string.format('no room at the sides at all: as with Any, at their distance (%.1f)', far(mira, dragon)))
F.walkable = function() return true end
start(koten)
rows('front', 'any', 'side', 3)
camp = { x = dragon.x, z = dragon.z, y = 0, zone = 100, fight = 20 }
F.put(mira, dragon.x - 20, dragon.z + 1)
local before = off(mira)
run(10)
check(states[mira.id].stand == nil or states[mira.id].stand.direction == 'any', 'at a camp the direction of those who stand back does not count')
camp = nil

-----------------------------------
-- the tank's mark: elsewhere, out of reach, a monster that does not come
-----------------------------------
start(koten)
rows('nowhere', 'side', 'any', 3)
run(20)
check(F.moving[koten.id] ~= true and far(koten, dragon) <= dragon.hitbox + 3, 'a mark this area does not have: the tank holds it where the fight is')
start(koten)
rows('tank', 'side', 'any', 3)
dragon.still = true
run(20)
check(far(koten, dragon) <= dragon.hitbox + 12, 'a monster that does not come: the tank does not run off alone')
start(koten)
rows('tank', 'side', 'any', 3)
F.noWay[koten.id] = true
run(10)
check(F.heard('no way to') and far(koten, dragon) <= dragon.hitbox + 12, 'no way to the mark: said, and it is held where the fight is')
F.noWay[koten.id] = nil

-----------------------------------
-- I tank it myself
-----------------------------------
local function iTank(role)
    start(me)
    rows('tank', 'side', 'side', 4)
    F.put(me, 30, 0)
    me.engaged, me.target, me.vars.SQUAD_ROLE = true, dragon, role
end

for role, text in pairs({ [1] = 'I have the role Tank', [2] = 'no role Tank, but nobody was told to take it' }) do
    iTank(role)
    run(40)
    check(select(1, stand.byPlayer(me)) and stand.of(koten, me, false, dragon) == 'melee', string.format('%s: I am the active tank', text))
    for _, e in ipairs({ koten, oriel, sten, wabu, mira, paku }) do
        check(off(e) > CONE and off(e) < 180 - CONE, string.format('%s: %s stands at its side, told from where it looks at me (%d degrees)', text, e.name, off(e)))
    end

    check(far(koten, { x = 0, z = 0 }) > 10, text .. ': Tank position moves nobody')
    run(30)
    check(cones() == '' and moved() == 0, string.format('%s: nobody in a cone, nobody walks (%s %d)', text, cones(), moved()))
    -- for a moment it looks at Koten, then at Mira
    dragon.still, dragon.target = true, koten
    run(2)
    dragon.target = me
    run(2)
    dragon.target = mira
    run(2)
    dragon.target, dragon.still = me, nil
    run(6)
    check(select(1, stand.byPlayer(me)) and moved() == 0, text .. ': it looks at Koten and Mira for two seconds each: I still tank, nobody walks')
end

-- what the rules of the members are told: for the monster I fight, who its tank is (0: the Tanks order says it)
local function toldTo(text, mob, tank)
    check(me:getLocalVar('ALLY_TANK_MOB') == mob and me:getLocalVar('ALLY_TANK_ID') == tank, string.format('told to the rules, %s: %d %d', text, me:getLocalVar('ALLY_TANK_MOB'), me:getLocalVar('ALLY_TANK_ID')))
end

iTank(1)
run(6)
toldTo('I tank with the role Tank', dragon.id, me.id)
A.setCall(me, { mira }, 'stack', true)
run(15)
check(far(mira, me) <= 3.3, '"Gather on the tank" gathers on me')
A.clearCall(me, { mira }, 'stack')
A.swap(me)
run(1)
toldTo('a swap, Koten on his way: still me', dragon.id, me.id)
run(10)
toldTo('after the swap: the order, so Koten', 0, 0)
iTank(1)
run(6)
dragon.target = oriel
run(6)
toldTo('the second tank took it and holds it', dragon.id, oriel.id)
me.alive, me.engaged = false, false
run(1)
toldTo('I fell: the order', 0, 0)
iTank(2)
run(6)
toldTo('without the role Tank', 0, 0)
iTank(1)
run(6)
plans = false
run(1)
toldTo('plans switched off', 0, 0)
plans = true

-- a swap
iTank(1)
run(40)
hate = function()
    local h = stand.held[me.id]
    if h ~= nil and h.told and dragon.target == me then
        dragon.target = koten
    end
end
check(select(2, A.swap(me)) == 'coming' and select(1, stand.byPlayer(me)), 'tank swap while I tank: the first of the order comes to me first, I tank until then')
run(8)
check(dragon.target == koten and not select(1, stand.byPlayer(me)) and stand.of(koten, me, false, dragon) == 'tank', 'then Koten is the active tank')
run(25)
check(far(koten, { x = 0, z = 0 }) <= 1.6, 'and takes it to the tank\'s mark')
hate = nil
dragon.target = me
run(5)
check(select(1, stand.byPlayer(me)), 'I have the role Tank and take it back for some seconds: I tank again')
iTank(2)
run(20)
A.swap(me)
hate = function()
    local h = stand.held[me.id]
    dragon.target = h ~= nil and h.told and koten or me
end
run(20)
hate = nil
dragon.target = me
run(10)
check(not select(1, stand.byPlayer(me)), 'without the role Tank it stays Koten\'s after the swap: I only drew it for a while')

-- its own rules take it
iTank(2)
run(20)
dragon.target = koten
run(2)
check(select(1, stand.byPlayer(me)), 'Koten\'s Provoke: two seconds are no change yet')
run(30)
check(not select(1, stand.byPlayer(me)) and far(koten, { x = 0, z = 0 }) <= 1.6, 'he keeps it: he is the active tank and takes it to the mark')
dragon.target = oriel
run(5)
check(stand.of(oriel, me, false, dragon) == 'tank', 'the second tank took it and holds it: it is he')

-- I fall
iTank(1)
run(20)
me.alive, me.engaged, dragon.target = false, false, oriel
run(3)
check(not select(1, stand.byPlayer(me)) and stand.of(koten, me, false, dragon) == 'tank', 'I fall: the first of the Tanks order at once')
me.alive = true

-----------------------------------
-- a mark far from the monster
-----------------------------------
local marks = store.zones[100].marks
marks.hill = { x = 4, y = 0, z = 30 }
marks.gate = { x = 4, y = 0, z = 70 }
start(koten)
rows('tank', 'side', 'any', 4)
A.setCall(me, { mira, paku }, 'to', 'hill')
run(40)
check(far(mira, marks.hill) <= 5 and far(paku, marks.hill) <= 5, string.format('a mark 30 yalms from the monster: Mira and Paku stand on it (%.0f and %.0f from it)', far(mira, dragon), far(paku, dragon)))
run(20)
check(moved() == 0 and not F.heard('out of reach'), 'they stay, nothing to say: their spells get there with a step in')
-- the engine asks for a step in (Cure on Koten): in, the cast, back
local castWalk = assert((loadstring or load)(table.concat({ 'local partyPlay = ...\n', part('xi.bots.castSteps = function', '-- (2026-12-06, the user: "are bots dying a lot'), '\nreturn xi.bots.castWalk' }),
    '=bots.lua (castWalk)'))(partyPlay)
xi.animation = xi.animation or { HEALING = 33 }
mira.getAnimation = function() return 0 end
mira.standOff = nil
check(castWalk(mira, states[mira.id], me) == false and mira.vars.GAMBIT_CAST_STEPS == 1, 'Mira, Range by job, on her mark: the engine is told that she may step in')
mira.vars.GAMBIT_CAST_TO, mira.vars.GAMBIT_CAST_AT, mira.vars.GAMBIT_CAST_NEAR = koten.id, F.clock, 180
for _ = 1, 4 do
    castWalk(mira, states[mira.id], me)
    for _ = 1, 4 do
        local f = F.follows[mira.id]
        if f ~= nil then step(mira, f.target, f.dist, SPEED / 4) end
    end
end
check(far(mira, koten) <= 18.1, string.format('she goes in as far as the Cure needs (%.1f)', far(mira, koten)))
mira.vars.GAMBIT_CAST_TO = 0
run(8)
check(far(mira, marks.hill) <= 5, 'and back to her mark')
mira.standOff = 15
-- an attack order
states[paku.id].order = dragon.id
run(8)
check(far(paku, dragon) <= 25 and far(mira, marks.hill) <= 5, 'an attack order for Paku: he leaves the mark for it, Mira stays')
states[paku.id].order = nil
run(12)
check(far(paku, marks.hill) <= 5, 'it is over: back to the mark')
A.setCall(me, { mira, paku }, 'to', 'gate')
F.said = {}
run(40)
local lines = 0
for _, line in ipairs(F.said) do
    lines = lines + (line.text:find('out of reach', 1, true) and 1 or 0)
end

check(far(mira, marks.gate) <= 5 and lines == 1, string.format('70 yalms: they stay there too, and one of them says once that it is out of reach (%d)', lines))
check(table.concat(M.planCheck(me), ';'):find('The mark gate is 70 yalms from the tank\'s mark tank: out of reach of their spells', 1, true) ~= nil, 'and the check says it before the fight')
A.setCall(me, { mira, paku }, 'to', 'hill')
check(table.concat(M.planCheck(me), ';'):find('The mark hill is 30 yalms from the tank\'s mark tank, and they fight 20 yalms from their mark: raise the Engage distance', 1, true) ~= nil,
    'a mark further away than they fight: the check names the Engage distance')

-----------------------------------
-- two parties on two monsters
-----------------------------------
start(koten)
rows('tank', 'side', 'side', 4)
local wyrm = F.monster(0x1000000 + 100 * 4096 + 2, 'Wyrm')
wyrm.hitbox, wyrm.target = 2, oriel
F.put(wyrm, 60, -40)
others = { wyrm }
for n, e in ipairs({ oriel, wabu, paku }) do
    e.mob = wyrm
    F.put(e, 64 + n, -40 - n)
end

local function wyrmOff(e)
    return math.deg(turned(math.atan2(e.z - wyrm.z, e.x - wyrm.x), math.atan2(oriel.z - wyrm.z, oriel.x - wyrm.x)))
end

run(45)
check(far(koten, { x = 0, z = 0 }) <= 1.6 and off(sten) > CONE and off(sten) < 180 - CONE and off(mira) > CONE and off(mira) < 180 - CONE, 'party 1: Koten on the mark, Sten and Mira at the side of the dragon')
check(wyrmOff(wabu) > CONE and wyrmOff(wabu) < 180 - CONE and wyrmOff(paku) > CONE and wyrmOff(paku) < 180 - CONE and far(wabu, wyrm) <= 5 and math.abs(far(paku, wyrm) - 16) <= 4,
    string.format('party 2: Wabu and Paku at the side of the wyrm (%d, %d degrees; %.1f, %.1f yalms)', wyrmOff(wabu), wyrmOff(paku), far(wabu, wyrm), far(paku, wyrm)))
local ox, oz = oriel.x, oriel.z
run(30)
check(far(oriel, { x = ox, z = oz }) < 0.1 and moved() == 0, 'Oriel holds the wyrm where it is: the tank\'s mark is for the active tank; nobody walks')
check(select(2, A.swap(me)) == nil and A.mainTank(me) == oriel and stand.swaps[me.id] == nil, 'a tank swap then is at once: Oriel does not walk off with the wyrm')
-- I hold the wyrm myself: Koten is the active tank of the dragon all the same
A.setRole(me, 'tanks', { 'Koten', 'Oriel' })
F.put(me, oriel.x, oriel.z)
wyrm.target, me.engaged, me.target = me, true, wyrm
F.put(koten, 6, 0)
run(15)
check(stand.of(koten, me, false, dragon) == 'tank' and far(koten, { x = 0, z = 0 }) <= 1.6 and stand.of(oriel, me, false, wyrm) == 'melee', 'I tank the wyrm: Koten still takes the dragon to the mark, Oriel is one of those up close')
others = {}

-----------------------------------
-- a small monster; stand back
-----------------------------------
start(koten)
rows('front', 'side', 'any', 3)
dragon.hitbox = 1.2
run(30)
check(off(sten) > CONE and off(sten) < 180 - CONE and far(sten, dragon) <= 4, string.format('a small monster: at its side, next to it (%.1f)', far(sten, dragon)))
dragon.hitbox = 4.2
A.setCall(me, { wabu }, 'away', '20')
run(20)
check(far(wabu, dragon) >= 22.5, string.format('"stand back 20" for Wabu: %.1f yalms', far(wabu, dragon)))
A.clearCall(me, { wabu }, 'away')
run(25)
check(far(wabu, dragon) <= 9, 'it ends: back to its place')
oriel.target = dragon
dragon.target = oriel
run(5)
check(F.moving[oriel.id] ~= true, 'an off tank the monster is on stands where it is')

-----------------------------------
-- (review of round 4) many up close, on every size of monster
-----------------------------------
local extra = {}
for n = 1, 9 do
    local e = member(string.format('X%s', string.char(96 + n)), 1, false)
    e.getMeleeRange = koten.getMeleeRange
    table.insert(me.party.members, e)
    e.party = me.party
    A.register(me, e, n % 2 + 1)
    extra[n] = e
end

local function melees(count)
    for n, e in ipairs(extra) do
        e.alive = n <= count
        F.put(e, e.alive and e.x or 500, e.z)
    end
end

for _, case in ipairs({ { 1.2, 3 }, { 1.2, 9 }, { 1.8, 9 }, { 4.2, 6 }, { 4.2, 9 } }) do
    for _, direction in ipairs({ 'behind', 'side' }) do
        start(koten)
        rows('front', direction, 'any', 3)
        dragon.hitbox = case[1]
        melees(case[2])
        run(60)
        local wrong, pushed, total = {}, 0, 0
        for _, e in ipairs(all) do
            if e.alive and not e.back and e ~= koten then
                local o = off(e)
                total = total + 1
                if (direction == 'behind' and o < (case[2] == 9 and 85 or 115)) or (direction == 'side' and (o < CONE or o > 180 - CONE)) or far(e, dragon) > case[1] + 2.4 then
                    wrong[#wrong + 1] = string.format('%s %d %.1f', e.name, o, far(e, dragon))
                end

                for _, other in ipairs(all) do
                    pushed = pushed + ((other ~= e and other.alive and far(other, e) < GAP - 0.05) and 1 or 0)
                end
            end
        end

        local least = case[1] < 2 and direction == 'side' and case[2] == 9 and 2 or 0 -- (12 at the sides of a small monster: a few stand further round)
        check(#wrong <= least, string.format('%d up close, hitbox %.1f, %s: all there and in reach (%s)', total, case[1], direction, table.concat(wrong, ', ')))
        check(pushed == 0, string.format('%d up close, hitbox %.1f, %s: nobody closer than %.2f yalms to another', total, case[1], direction, GAP))
        run(40)
        check(moved() == 0, string.format('%d up close, hitbox %.1f, %s: they stand still (%d walks)', total, case[1], direction, moved()))
    end
end

-- more than there is room for at the sides: outward, the front last
start(koten)
rows('front', 'side', 'any', 3)
dragon.hitbox = 1.2
melees(9)
run(60)
local front90 = 0
for _, e in ipairs(all) do
    front90 = front90 + ((e.alive and not e.back and e ~= koten and off(e) < CONE) and 1 or 0)
end

check(front90 == 0, 'twelve at the sides of a small monster: nobody in front of it')
melees(0)

-----------------------------------
-- (review) "stand back" stays back
-----------------------------------
for _, case in ipairs({ { 5, nil, 1.2, 15 }, { 5, nil, 4.2, 20 }, { 4, 15, 4.2, 20 } }) do
    start(koten)
    rows('front', 'behind', 'any', 3)
    dragon.hitbox = case[3]
    paku.job, paku.standOff = case[1], case[2]
    melees(0)
    run(30)
    A.setCall(me, all, 'away', tostring(case[4]))
    run(20)
    local least, most = 99, 0
    orders = {}
    for _ = 1, 25 do
        second()
        least, most = math.min(least, far(paku, dragon)), math.max(most, far(paku, dragon))
    end

    check(least >= case[4] + math.max(0, case[3] - 1) - 0.6 and most - least < 0.5 and moved() == 0,
        string.format('"stand back %d", hitbox %.1f: he stays there (%.1f to %.1f yalms, %d walks)', case[4], case[3], least, most, moved()))
end

paku.job, paku.standOff = 4, 15
start(koten)
rows('front', 'any', 'side', 3)
melees(0)
A.setCall(me, { mira, paku }, 'away', '20')
F.walkable = function(pos) return math.abs(pos.z - dragon.z) < 4 end
run(40)
orders = {}
run(20)
check(far(paku, dragon) >= 22 and moved() == 0, string.format('"stand back 20", a direction and no room there: he stays back all the same (%.1f, %d walks)', far(paku, dragon), moved()))
F.walkable = function() return true end

-----------------------------------
-- (review) the tank's mark and a monster that cannot come
-----------------------------------
start(koten)
rows('tank', 'side', 'any', 3)
melees(0)
dragon.still = true
local out = 0
for _ = 1, 300 do
    second()
    out = out + (far(koten, dragon) > dragon.hitbox + 2.4 and 1 or 0)
end

check(out <= 25, string.format('a monster that stands: its tank is out of its reach for %d of 300 seconds', out))
local times = 0
for _, line in ipairs(F.said) do
    times = times + (line.text:find('does not come', 1, true) and 1 or 0)
end

check(times == 1, 'and he says once that he holds it here')
start(koten)
rows('tank', 'side', 'any', 3)
dragon.still, dragon.effects[xi.effect.BIND] = true, true
out = 0
for _ = 1, 30 do
    second()
    out = out + (far(koten, dragon) > dragon.hitbox + 2.4 and 1 or 0)
end

check(out <= 8, string.format('a bound one is not left at all (%d s: his way to it)', out))
dragon.still, dragon.effects[xi.effect.BIND] = nil, nil
run(30)
check(far(koten, { x = 0, z = 0 }) <= 1.6, 'free again: to the mark')

-----------------------------------
-- (review) "Gather on the tank": everybody, and who still reaches the monster goes on hitting
-----------------------------------
start(koten)
rows('front', 'behind', 'side', 3)
run(30)
A.setCall(me, all, 'stack', true)
run(25)
for _, e in ipairs({ oriel, sten, wabu, mira, paku }) do
    check(far(e, koten) <= 3.3, string.format('gather: %s is by the tank (%.1f)', e.name, far(e, koten)))
end

for _, e in ipairs({ oriel, sten, wabu }) do
    check(far(e, dragon) <= dragon.hitbox + 2.4, string.format('gather: %s still reaches it (%.1f)', e.name, far(e, dragon)))
end

orders = {}
run(15)
check(moved() == 0, 'gathered they stand still: ' .. moved())
start(me)
rows('front', 'behind', 'any', 3)
F.put(me, 30, 0)
me.engaged, me.target, me.vars.SQUAD_ROLE = true, dragon, 2
run(20)
A.setCall(me, all, 'stack', true)
run(20)
check(far(koten, me) <= 3.3 and far(sten, me) <= 3.3 and far(mira, me) <= 3.3, 'while I tank they gather on me, Koten too')
A.clearCall(me, all, 'stack')

-----------------------------------
-- (review) spacing with a direction, one side for a party, a wall
-----------------------------------
start(koten)
rows('front', 'any', 'side', 0)
F.put(koten, 28, 0)
F.put(mira, 25, 17)
F.put(paku, 25, -17)
run(40)
check(far(mira, paku) <= 2.6, string.format('Side with spacing 0: together in one place (%.1f)', far(mira, paku)))
start(koten)
rows('front', 'any', 'side', 4)
F.put(mira, 25, 17)
F.put(paku, 25, -17)
run(40)
check((mira.z - dragon.z) * (paku.z - dragon.z) > 0 and far(mira, paku) >= 3.5, string.format('Side with spacing 4: the two of a party on one side (%.1f)', far(mira, paku)))
for _, spacing in ipairs({ 0, 3 }) do
    start(koten)
    rows('front', 'any', 'side', spacing)
    F.walkable = function(pos) return pos.z - dragon.z < 10 end
    F.put(mira, 9, 9)
    F.put(paku, 11, 9)
    run(60)
    check(off(mira) > CONE and off(mira) < 180 - CONE and off(paku) > CONE and off(paku) < 180 - CONE and mira.z < dragon.z and paku.z < dragon.z,
        string.format('a wall on the side they come from, spacing %d: both on the other side (%d, %d degrees)', spacing, off(mira), off(paku)))
end

for _, wall in ipairs({ 2, 6, 10 }) do
    start(koten)
    rows('front', 'any', 'behind', 3)
    paku.alive = false
    F.put(koten, 28, 0)
    F.put(mira, 40, wall - 0.2)
    F.walkable = function(pos) return pos.z - dragon.z < wall end
    run(60)
    check(off(mira) >= 130, string.format('a wall %d yalms off on the way round: she goes round the other way (%d degrees)', wall, off(mira)))
end

F.walkable = function() return true end

-----------------------------------
-- (review) a shooter stays within its shots, however the monster drifts
-----------------------------------
A.attackNow = function(bot) return { mode = bot == paku and 'ranged' or 'off' } end
start(koten)
rows('front', 'behind', 'any', 3)
paku.standOff = 20
run(30)
local away = far(paku, dragon)
dragon.still = true
F.put(dragon, dragon.x - (paku.x - dragon.x) / away * 3, dragon.z - (paku.z - dragon.z) / away * 3)
F.put(koten, dragon.x + 6, dragon.z)
run(30)
check(away <= 25 and far(paku, dragon) <= 25, string.format('Range 20 at a dragon: %.1f yalms, %.1f after it moved 3', away, far(paku, dragon)))
A.attackNow, paku.standOff = nil, 15

-----------------------------------
-- (review) fights end, orders repeated
-----------------------------------
start(me)
rows('front', 'side', 'any', 3)
me.engaged, me.target, me.vars.SQUAD_ROLE = true, dragon, 2
F.put(me, 30, 0)
run(10)
check(select(1, stand.byPlayer(me)), '(I tank it)')
F.clock = F.clock + 300
check(not select(1, stand.byPlayer(me)), 'the same monster five minutes later: a new fight, nothing is left of the first')
start(koten)
rows('front', 'side', 'any', 3)
run(20)
F.noWay[oriel.id] = true
for n = 1, 15 do
    if n % 5 == 0 or n == 1 then
        A.swap(me, 'oriel')
    end

    run(1)
end

check(A.mainTank(me) == oriel, 'the same swap ordered again and again: its twelve seconds do not start anew')
F.noWay[oriel.id] = nil

-----------------------------------
-- (soak of round 3) no way to a caster's places: it goes nearer until its spells reach, and stands there
-----------------------------------
start(koten)
rows('front', 'any', 'behind', 3)
F.put(paku, dragon.x + 45, dragon.z)
F.put(mira, dragon.x + 16, dragon.z + 2)
local mx = mira.x
F.noWay[paku.id], F.noWay[mira.id] = true, true
run(40)
check(far(paku, dragon) <= 24 + 3.3 and far(paku, dragon) >= 15, string.format('no way to his places: he goes nearer until his spells reach (%.0f yalms)', far(paku, dragon)))
check(mira.x == mx, string.format('one within reach does not start (%.0f yalms)', far(mira, dragon)))
local px, pz = paku.x, paku.z
run(60)
check(far(paku, { x = px, z = pz }) < 0.1, 'and no walking back and forth')
F.noWay[paku.id] = nil
run(60)
check(off(paku) >= 130 and far(paku, dragon) < 20, string.format('a way again: to his place (%d degrees, %.0f yalms)', off(paku), far(paku, dragon)))
start(koten)
rows('front', 'any', 'any', 3)
F.put(paku, dragon.x + 45, dragon.z)
F.noWay[paku.id] = true
A.setCall(me, { paku }, 'away', '20')
px = paku.x
run(40)
check(paku.x == px, 'told to stand back: he stays where he is')
A.clearCall(me, { paku }, 'away')
-- (review) told so on his way nearer: it ends at once
local canReach = F.zone.canReach
F.zone.canReach = function() return false end -- (no place of his own: nothing else ends the follow)
start(koten)
rows('front', 'any', 'any', 3)
F.put(paku, dragon.x + 60, dragon.z)
F.noWay[paku.id] = true
local begin = paku.x
for _ = 1, 30 do
    if paku.x == begin or far(paku, dragon) > 45 then
        second()
    end
end

check(paku.x ~= begin and far(paku, dragon) > 30, string.format('(he is on his way nearer: %.0f yalms)', far(paku, dragon)))
A.setCall(me, { paku }, 'away', '20')
second()
px = paku.x
run(20)
check(math.abs(paku.x - px) < 0.1 and far(paku, dragon) > 28, string.format('told to stand back on his way nearer: he stops (%.0f yalms)', far(paku, dragon)))
F.zone.canReach = canReach
A.clearCall(me, { paku }, 'away')
F.noWay[paku.id], F.noWay[mira.id] = nil, nil

-- A Plan member at Near range has stopped next to a pillar. Keep its
-- distance, but reject both a blind spot and a nearby blind arrival.
do
    start(koten)
    rows('front', 'behind', 'any', 3)
    dragon.hitbox = 1
    F.put(dragon, 0, 0)
    F.put(koten, 0, 2)
    F.put(paku, 15, 0)
    local state = states[paku.id]
    local function aim()
        return S.aim(paku, state, me, S.watch(me, dragon), dragon.id, 'back', 'any', { 15 }, 11, 19, 3, false)
    end

    check(aim() == 'stay', 'a Plan caster stays at its range with a clear view')
    function F.zone:lineOfSight(from, to)
        return math.abs(from.z - to.z) > 1
    end

    S.back(paku, state, me, dragon, 15)
    local point = F.moves[paku.id]
    check(point and F.zone:lineOfSight(point, dragon:getPos()), 'a pillar at 15 yalms sends the caster to a visible spot')
    F.moving[paku.id] = false
    local goal = state.stand.goal
    if goal then
        F.put(paku, goal.ground.x, goal.ground.z)
        function F.zone:lineOfSight()
            return false
        end

        check(aim() ~= 'stay' and state.stand.goal == nil, 'an arrival that lost sight is refused')
        check(aim() == nil, 'no visible alternative leaves the Plan fallback in charge')
    end

    F.zone.lineOfSight = nil
    dragon.hitbox = 4.2
end

-----------------------------------
-- without plans the release's ways
-----------------------------------
plans = false
check(xi.bots.standBy(sten, me) == nil and S.startSwap(me, koten, oriel) == false, 'no plans: none of it, a swap is at once')
plans = true

-----------------------------------
-- what it costs: eighteen members for five minutes
-----------------------------------
for n = 1, 2 do
    local e = member(string.format('M%s', string.char(96 + n)), n % 2 == 0 and 4 or 1, n % 2 == 0, n % 2 == 0 and 15 or nil)
    e.getMeleeRange = koten.getMeleeRange
    table.insert(me.party.members, e)
    e.party = me.party
    A.register(me, e, 2)
end

start(koten)
rows('tank', 'side', 'side', 2)
local clock = os.clock
local t0 = clock()
searches = 0
run(300)
local cost = (clock() - t0) / 300 * 1000
check(cost < 25, string.format('17 members: %.2f ms a second for all, the model included', cost))
run(60)
check(moved() == 0, 'and they stand still: ' .. moved())
local reached, canReach = 0, F.zone.canReach
F.zone.canReach = function(...)
    reached = reached + 1
    return canReach(...)
end
run(60)
check(reached == 0, 'and look for no place again: ' .. reached)
F.zone.canReach = canReach

io.write(string.format('(17 members: %.2f ms a second, the model included; the swap turned the dragon %.0f degrees)\n', cost, swapTurn))
F.finish('test_alliance_stand')
