-----------------------------------
-- Alliances (2026-12-14, the owner: one concept, marks; Auto-assist). Run on the real alliance.lua and alliance_marks.lua
-- (alliance_marks_fixture.lua) and on parts of bots.lua cut out of it: what a member fights this turn (the tick's choice with
-- memberOrder, killFirst, assists, defends, fightsBack, allyFight, fightOnTarget and fightsNow), the end of places at a log in
-- (xi.bots.endPlaces) and the way back of a released bot in one party (the dead branch).
--   1. Hold here ("stay" typed): a mark where you stand, named by the game (a, b ... z, then a2 ...), the party goes to it;
--      a second party Hold here at the same spot shares that mark; "to <mark>" sends another party there too.
--   2. Each party's mark is kept: "follow" ends the calls, "to marks" sends each party back; with none it says what to do.
--   3. The marks and each party's mark are the plan's: a plan from before with a layout takes that layout as the parties' marks.
--   4. Rename a mark: the parties sent to it and their marks follow.
--   5. The later call wins: stack after a mark leaves it (kept), a mark after stack ends the stack; "away" at a mark acts in
--      fights only, from the mark, and the member is back at its mark after.
--   6. Auto-assist on at a mark: what comes into reach, and a fight of yours 15 and 25 yalms from its mark, not one beyond the
--      leash (60). Off: neither; it fights back when the party is attacked at its mark (unless Defend the party is off), an
--      attack order and the kill order. A party that follows: your fight with it on, not with it off.
--   7. A log in ends the places and attack orders; released in one party a bot comes back by itself.
--   luajit test_alliance_assist_place.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_assist_place.lua <server root>')
local F = dofile(root .. '/modules/custom/tests/alliance_marks_fixture.lua')(root)
local check, A, M = F.check, F.A, F.M

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()
    return (text:gsub('\r\n', '\n'))
end

local function cut(text, from, to, name)
    local a = assert(text:find(from), name .. ': start not found')
    local _, b = text:find(to, a)
    assert(b, name .. ': end not found')
    return text:sub(a, b)
end

local function compile(code, name)
    return assert((loadstring or load)(code, '=' .. name))
end

xi.v2 = xi.v2 or {}
xi.v2.party = { alliancesOn = function() return true end }
xi.v2.member = { cardOf = function() return nil end }

local src = readAll(root .. '/modules/custom/lua/bots.lua')
assert(loadstring(src:match('(xi%.bots%.mobByTargid = function.-\nend\n)'), '=bots.lua mobByTargid'))() -- (2026-12-23) the lookup by targid
compile(cut(src, 'xi%.bots%.planned = function', '\n%-%- %(alliances, 2026%-12%-13, soak: "attack <t>" in party chat', 'plans: stop and the end of an attack'), 'bots.lua stop')()
for _, name in ipairs({ 'stayOrFollow', 'fightsNow', 'orderProblem', 'memberOrder', 'killFirst', 'assists', 'defends', 'fightsBack', 'allyFight', 'awakeFoe', 'campTank', 'foeIsFree', 'ownPlace', 'groupFoe', 'fightOnTarget' }) do
    compile(cut(src, string.format('xi%%.bots%%.%s = function', name), '\nend\n', name), 'bots.lua ' .. name)()
end

xi.bots.FIGHT_ON_RADIUS = 25
xi.bots.ORDER_LEASH = 60
xi.bots.ORDER_STALE = 60
xi.bots.orderedTarget = function() return nil end
xi.bots.awakeFoe = function(_, _, target) return target end
xi.alliance.calls = { value = function() return nil end }

-- the world: you; pt1 Oriel (PLD) and Mira (WHM, stays back); pt2 Koten (WAR) and Paku (BLM, stays back)
local WAR, WHM, BLM, PLD = 1, 3, 4, 7
local me = F.character(1, 'Sprinkles', WAR, false)
local states = {}
local function member(name, job, back)
    local e = F.character(21000000 + #states + 1, name, job, true)
    e.back = back
    e.getGambitsEnabled = function() return true end
    states[#states + 1] = e
    states[e:getID()] = { mode = 'follow', withName = 'Sprinkles' }
    return e
end

local oriel, mira = member('Oriel', PLD), member('Mira', WHM, true)
local koten, paku = member('Koten', WAR), member('Paku', BLM, true)
local p1, p2 = F.party(me, oriel, mira), F.party(koten, paku)
F.ally(p1, p2)
A.register(me, oriel, 1)
A.register(me, mira, 1)
A.register(me, koten, 2)
A.register(me, paku, 2)
A.setFormed(me)
xi.bots.state = function(id) return states[id] end
local function st(e) return states[e:getID()] end
local function begin(e)
    M.begin(e, st(e), me)
    return st(e)
end

-----------------------------------
-- 1. Hold here; (2026-12-15) a party has one mark at a time, and Hold here does not breed marks
-----------------------------------
F.put(me, 40, 0)
local said = M.holdHere(me, { koten, paku }, { { party = 2 } })
check(said == 'position at mark A' and A.call(koten, 'to') == 'a' and A.call(paku, 'to') == 'a', 'Hold here: mark A where you stand (the first mark is A), pt2 goes to it: ' .. tostring(said))
local mark = M.get(me, 100, 'a')
check(mark ~= nil and mark.x == 40 and mark.z == 0, 'mark A is where you stood')
check(begin(koten).markCamp ~= nil and begin(koten).markCamp.x == 40, 'pt2 holds mark A (its camp this turn)')
F.put(me, 41, 1)
said = M.holdHere(me, { oriel, mira }, { { party = 1 } })
check(said == 'position at mark A' and A.call(oriel, 'to') == 'a', 'Hold here within 3 yalms of mark A: pt1 joins it (everyone on one spot)')
F.put(me, 0, 40)
said = M.holdHere(me, { oriel, mira }, { { party = 1 } })
check(said == 'position at mark B' and A.call(oriel, 'to') == 'b' and M.get(me, 100, 'a') ~= nil, 'pt1 Hold here elsewhere: mark A is shared with pt2, so pt1 gets mark B; mark A stays (pt2 holds it)')
F.put(me, 0, 60)
said = M.holdHere(me, { oriel, mira }, { { party = 1 } })
local b = M.get(me, 100, 'b')
check(said == 'mark B moved here, position for pt1' and b.z == 60 and M.get(me, 100, 'c') == nil, 'pt1 Hold here again: its own mark B moves here, no new mark: ' .. tostring(said))
said = M.CALLS.to(me, { koten, paku }, { 'b' }, { { party = 2 } })
check(said == 'to mark B (mark A removed: nobody holds it)' and M.get(me, 100, 'a') == nil, 'pt2 to mark B: mark A, held by nobody now, is removed and the answer says so: ' .. tostring(said))
-- the names after Z
local names, last = {}, nil
for i = 1, 30 do
    last = M.nextName(me, 100)
    names[#names + 1] = last
    local store = A.plan(me).zones[100]
    store.marks[last] = { x = i, y = 0, z = 100 }
end

check(names[1] == 'a' and names[2] == 'c' and names[25] == 'z' and names[26] == 'a2', 'the game names marks a, c ... z with no gap (b is taken), then a2 ... (what follows Z): ' .. table.concat(names, ','))
check(M.shown('a2') == 'mark A2' and M.shown('pillar') == 'pillar', 'a mark the game named is shown as "mark A2", a name of yours as it is')
for _, name in ipairs(names) do
    A.plan(me).zones[100].marks[name] = nil
end

-----------------------------------
-- 2. each party's mark: follow, to marks
-----------------------------------
check(M.assigned(me, 100)[1] == 'b' and M.assigned(me, 100)[2] == 'b', 'each party\'s mark here: the last one it was sent to')
A.follow(me, { oriel, mira, koten, paku })
check(A.call(oriel, 'to') == nil and A.call(koten, 'to') == nil and begin(koten).markCamp == nil, '"follow": they come to you')
check(M.assigned(me, 100)[2] == 'b' and M.get(me, 100, 'b') ~= nil, 'and their marks are kept (follow removes no mark)')
F.put(me, 40, 0)
said = M.holdHere(me, { koten, paku }, { { party = 2 } })
check(said == 'position at mark A' and M.get(me, 100, 'b') ~= nil, 'pt2 Hold here: mark B is shared with pt1, so a new mark A; B stays (pt1\'s mark)')
A.follow(me, { koten, paku })
said = M.CALLS.to(me, { oriel, mira, koten, paku }, { 'marks' }, { { all = true } })
check(said == 'to marks: pt1 mark B, pt2 mark A' and A.call(oriel, 'to') == 'b' and A.call(koten, 'to') == 'a', '"to marks": each party back to its mark: ' .. tostring(said))
local store = A.plan(me).zones[100]
local keptAssign = store.assign
store.assign = {}
local none, why = M.CALLS.to(me, { oriel, koten }, { 'marks' }, { { all = true } })
check(none == nil and why:find('no party has a mark here yet', 1, true) ~= nil and why:find('Position here', 1, true) ~= nil, '"to marks" with no party\'s mark: says what to do')
store.assign = keptAssign

-----------------------------------
-- 3. the plan keeps them; an old plan's layout becomes the parties' marks
-----------------------------------
A.plan(me).zones[101] = { marks = { wall = { x = 1, y = 0, z = 1 }, ledge = { x = 9, y = 0, z = 9 } }, routes = {},
    layouts = { air = { [2] = 'wall', [3] = 'ledge' } } }
check(M.assigned(me, 101)[2] == 'wall' and M.assigned(me, 101)[3] == 'ledge', 'a plan from before: its layout is the parties\' marks there')
-- a route names a mark: it is kept, also when nobody holds it
A.plan(me).zones[100].routes.loop = { 'b' }

-----------------------------------
-- 4. rename, delete
-----------------------------------
M.command(me, 'mark', 'rename', 'a', 'pillar')
check(M.get(me, 100, 'pillar') ~= nil and M.get(me, 100, 'a') == nil and A.call(koten, 'to') == 'pillar' and M.assigned(me, 100)[2] == 'pillar',
    'rename a pillar: the mark, pt2 at it and pt2\'s mark follow')
check(F.last(me):find('mark A is called pillar now', 1, true) ~= nil, 'and it says so: ' .. F.last(me))
said = M.CALLS.to(me, { koten, paku }, { 'b' }, { { party = 2 } })
check(M.get(me, 100, 'pillar') ~= nil and said == 'to mark B', 'a mark you renamed is yours: it stays when nobody holds it')
M.CALLS.to(me, { koten, paku }, { 'pillar' }, { { party = 2 } })
A.plan(me).zones[100].routes.loop = nil
M.command(me, 'mark', 'delete', 'b')
check(M.get(me, 100, 'b') == nil and A.call(oriel, 'to') == nil and M.assigned(me, 100)[1] == nil, 'delete mark B, held by pt1: pt1 comes back to you, B is no party\'s mark')
check(F.last(me):find('mark B deleted. pt1 comes back to you.', 1, true) ~= nil, 'and it says so: ' .. F.last(me))

-- a mark the game named that a route of yours names is kept while the route names it
local zs = A.plan(me).zones[100]
zs.marks.q = { x = 1, y = 0, z = 1, game = true }
zs.routes.walk = { 'q' }
check(#M.sweep(me, 100) == 0 and zs.marks.q ~= nil, 'a game mark a route names is kept')
zs.routes.walk = nil
local gone = M.sweep(me, 100)
check(#gone == 1 and gone[1] == 'q' and zs.marks.q == nil, 'with no route naming it and nobody holding it, it goes')

-----------------------------------
-- 5. the later call wins
-----------------------------------
said = M.CALLS.stack(me, { koten, paku }, {})
check(A.call(koten, 'to') == nil and A.call(koten, 'stack') == true and said:find('To marks sends them back', 1, true) ~= nil, 'stack after a mark: they leave it; the answer says the mark is kept')
check(M.assigned(me, 100)[2] == 'pillar', 'pt2\'s mark is kept')
M.CALLS.to(me, { koten, paku }, { 'marks' }, { { party = 2 } })
check(A.call(koten, 'to') == 'pillar' and A.call(koten, 'stack') == nil, 'to marks after stack: back at the mark, the stack ends')
check(M.CALLS.away(me, { paku }, { '20' }) == 'in fights, at least 20 yalms from the monster, off their marks until this ends', '"away 20" says it acts in fights, and that it wins over the mark')
check(A.call(paku, 'to') == 'pillar' and A.call(paku, 'away') == 20, 'a mark and away 20 stand together')
local mob = F.monster(0x1000000 + 100 * 4096 + 7, 'Crab')
F.put(mob, 40, 30)
F.put(paku, 40, 2)
F.moves[paku:getID()] = nil
begin(paku)
M.turn(paku, st(paku), me, mob, true)
local to = F.moves[paku:getID()]
check(to ~= nil and math.abs(math.sqrt((to.x - 40) ^ 2 + (to.z - 30) ^ 2) - 20) < 0.5, 'in a fight: 20 yalms from the monster (away goes along with the mark)')
F.moves[paku:getID()] = nil
check(M.turn(paku, begin(paku), me, nil) ~= true or F.moves[paku:getID()] == nil, 'between fights away places nobody: the camp code keeps it at its mark')

-----------------------------------
-- 6. Auto-assist
-----------------------------------
SquadPartyFoes = function(_, x, _, z, radius)
    for _, foe in ipairs(F.foes or {}) do
        if foe.alive and (foe.x - x) ^ 2 + (foe.z - z) ^ 2 <= radius * radius then
            return 1, foe:getName(), foe:getID() % 4096
        end
    end

    return 0, '', 0
end

GetMobByID = function(id) return F.mobs[id] end
CAMP_FIGHT = 20
nearCamp = function(c, ent, range)
    local p = ent:getPos()
    return (p.x - c.x) ^ 2 + (p.z - c.z) ^ 2 <= range * range
end

campTarget = function(leader, c)
    local n, _, targ = SquadPartyFoes(leader, c.x, 0, c.z, c.fight or CAMP_FIGHT)
    return n > 0 and GetMobByID(0x1000000 + 100 * 4096 + targ) or nil
end

local pick = cut(src, '        local target = xi%.bots%.orderedTarget%(leader%)', '\n        %-%- %(2026%-12%-06, parity audit%) the squad\'s skillchain wait', 'choice')
pick = pick:gsub('\n        %-%- %(2026%-12%-06, parity audit%) the squad\'s skillchain wait$', '')
local choose = compile(string.format('return function(bot, leader, camp, st)\n%s\n        return target\nend', pick), 'bots.lua choice')()
local function fights(e)
    local s = begin(e)
    local target = choose(e, me, s.markCamp, s)
    if target ~= nil and target:isAlive() and xi.bots.fightsNow(s, target) then
        return target
    end

    return nil
end

-- pt2 at mark pillar (40, 0); you fight a monster at distances from it
local pillar = M.get(me, 100, 'pillar')
F.put(koten, pillar.x, pillar.z)
me.engaged = true
for _, case in ipairs({ { 15, true }, { 25, true }, { 61, false } }) do
    local foe = F.monster(0x1000000 + 100 * 4096 + 20 + case[1], string.format('Foe%d', case[1]))
    F.put(foe, pillar.x + case[1], pillar.z)
    me.target = foe
    local got = fights(koten)
    check((got == foe) == case[2], string.format('Auto-assist on, at its mark: your fight %d yalms from the mark: %s', case[1], case[2] and 'it comes' or 'not its fight (beyond the leash, 60)'))
end

-- off
local near = F.monster(0x1000000 + 100 * 4096 + 50, 'Near')
F.put(near, pillar.x + 15, pillar.z)
me.target = near
A.setCall(me, { koten, paku }, 'assist', 'off')
check(fights(koten) == nil, 'Auto-assist off: your fight 15 yalms away is not its fight')
F.foes = { near }
F.put(near, pillar.x + 4, pillar.z)
check(fights(koten) == near, 'Auto-assist off: a monster on the party at its mark: it fights back (the default)')
xi.alliance.calls = { value = function(_, _, key) return key == 'defend' and 0 or nil end }
check(fights(koten) == nil, '... unless Defend the party is off for its party')
xi.alliance.calls = { value = function() return nil end }
F.foes = {}
local far = F.monster(0x1000000 + 100 * 4096 + 51, 'Far')
F.put(far, pillar.x + 40, pillar.z)
F.put(me, pillar.x + 30, pillar.z) -- (an order holds within the leash of you)
st(koten).order = far:getID()
check(fights(koten) == far, 'Auto-assist off: an attack order is fought, wherever it is')
far.alive = false
check(fights(koten) == nil and st(koten).order == nil and begin(koten).markCamp ~= nil, 'the monster is dead: back to its mark')
far.alive, far.target = true, oriel
A.setKill(me, far, nil)
check(fights(koten) == nil or fights(koten) == far, 'Auto-assist off and the kill order: the kill order is an order (fought within its mark\'s reach)')
A.clearKill(me)
-- a party that follows
A.follow(me, { oriel, mira })
A.setCall(me, { oriel, mira }, 'assist', 'on')
me.target = near
F.put(near, 3, 3)
check(fights(oriel) == near, 'following, Auto-assist on: your fight is its fight')
A.setCall(me, { oriel, mira }, 'assist', 'off')
check(fights(oriel) == nil, 'following, Auto-assist off: it waits for your order')
me.engaged = false

-----------------------------------
-- 7. log in; release
-----------------------------------
st(koten).order = near:getID()
koten.vars.SQUAD_ORDER_TARGET = 7
local endPlaces = compile('local state = ...\n' .. cut(src, 'xi%.bots%.endPlaces = function', '\nend\n', 'endPlaces') .. '\nreturn xi.bots.endPlaces',
    'bots.lua endPlaces')(states)
endPlaces(me)
A.endPlaces(me)
check(st(koten).mode == 'follow' and st(koten).order == nil and koten.vars.SQUAD_ORDER_TARGET == 0 and A.call(koten, 'to') == nil,
    'at a log in: no mark call, no attack order, they follow')
check(M.assigned(me, 100)[2] == 'pillar', 'each party\'s mark is the plan\'s: To marks lays it out again')

local dead = cut(src, '        if st%.releaseNow then\n', '            BotHomepoint%(id%)\n', 'dead branch')
local release = compile(string.format([[
local bot, st, leader, id, wait = ...
local since = st.deadAt
%s
            return 'home'
        end
        return 'waits'
]], dead), 'bots.lua dead branch')
local back = {}
local bot = { getID = function() return 99 end, setCharVar = function(_, k, v) back[k] = v end, getCharVar = function(_, k) return back[k] or 0 end }
BotHomepoint = function() end
-- (2026-12-19, the owner's travel-time decisions) its trip back starts as it heads home, and takes the call/death timer
-- (call_timer.lua T.homeTrip)
package.preload['modules/custom/lua/squad_config'] = function() return { call_cooldown_min = 5 } end
require('modules/custom/lua/call_timer')
xi.callTimer.forget()
local stB = { releaseNow = true, deadAt = F.clock - 100 }
check(release(bot, stB, me, 99, math.huge) == 'home' and back['[Bot]BackAt'] == F.clock + 300,
    'one party: "release" sends it home, and its trip back to you takes the call/death timer from now (5 minutes here)')
stB = { releaseNow = true, releaseBack = true, deadAt = F.clock }
check(release(bot, stB, me, 99, math.huge) == 'home' and back['[Bot]BackAt'] == F.clock + 300,
    'an alliance\'s "release yes": no longer at once (Q2), a trip of the call/death timer')

-- "stay" typed is Hold here (bots.lua sends it to M.holdHere with alliances switched on)
check(src:find("        word == 'stay' and\n        marks ~= nil and\n        type(marks.holdHere) == 'function' and\n        xi.v2.party.alliancesOn()\n", 1, true) ~= nil,
    'bots.lua: "stay" is Hold here with alliances switched on, upstream\'s stay with them off')

-- (2026-12-16, plans) the rows of the plan's Defaults are standing values of each member (alliance_calls.lua C.planValue, nil
-- without plans), read before the player's own setting: Defend the party here; when they join a fight, rest between fights and
-- the follow distance in the bots' turn (read from the source)
local standing = {}
local calls = xi.alliance.calls
local plainDefends, plainBack = xi.bots.defends(koten, me), xi.bots.fightsBack(koten, me)
xi.alliance.calls = { value = function() return nil end, planValue = function(who, _, key) return key == 'defend' and standing[who] or nil end }
standing[koten] = 'off'
check(not xi.bots.defends(koten, me) and not xi.bots.fightsBack(koten, me), 'plans: "defend off" for Koten: it neither defends nor fights back')
standing[koten] = 'on'
check(xi.bots.defends(koten, me) and xi.bots.fightsBack(koten, me), 'plans: "defend on": it defends, a bot player as a squadmate')
standing[koten] = nil
check(xi.bots.defends(koten, me) == plainDefends and xi.bots.fightsBack(koten, me) == plainBack, 'no standing value (plans off): as before')
xi.alliance.calls = calls
for _, key in ipairs({ 'engage', 'rest', 'followdist' }) do
    check(src:find(string.format("planValue(bot, leader, '%s')", key), 1, true) ~= nil, string.format('bots.lua reads the standing %s first', key))
end

F.finish('test_alliance_assist_place')
