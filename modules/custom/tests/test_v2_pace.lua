-- (Squadmates V2, 2026-12-13, Discord blitz and Ryenoh) a bot keeps up with the player it follows: custom/v2/pace.lua
--   luajit test_v2_pace.lua <server root>
local ROOT = assert(arg[1], 'usage: test_v2_pace.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local clock = 1000
os.time = function() return clock end
local OV, WEIGHT = 169, 77
xi = { mod = { MOVE_SPEED_OVERRIDE = OV, MOVE_SPEED_WEIGHT_PENALTY = WEIGHT }, effect = { MOUNTED = 252 }, bots = {},
    v2 = { party = { alliancesOn = function() return true end } } } -- (2026-12-14: alliances switched on, squad.lua's switch)
local casting = false
xi.bots.isCasting = function() return casting end
local stops = 0
function BotStop() stops = stops + 1 end
local moving = true
function BotIsMoving() return moving end

local function char(id, base)
    local c = { id = id, zone = 100, x = 0, y = 0, z = 0, base = base, mods = {}, flags = {}, bonus = 0 }
    function c:getID() return self.id end
    function c:getZoneID() return self.zone end
    function c:inMogHouse() return self.flags.mog == true end
    function c:isDead() return self.flags.dead == true end
    function c:isEngaged() return self.flags.engaged == true end
    function c:getTarget() return self.mob end
    function c:isInEvent() return self.flags.event == true end
    function c:hasStatusEffect(e) return e == 252 and self.flags.mounted == true end
    function c:getBaseSpeed() return self.base end
    function c:getMod(m) return self.mods[m] or 0 end
    function c:setMod(m, v) self.mods[m] = v end
    function c:getSpeed() -- (CBattleEntity::UpdateSpeed, in the order it asks)
        if self.flags.mounted then return 40 end
        if self.base == 0 then return 0 end
        if self:getMod(OV) > 0 then return self:getMod(OV) end
        return self.base + self.bonus
    end
    function c:checkDistance(o) return math.sqrt((self.x - o.x) ^ 2 + (self.z - o.z) ^ 2) end
    function c:getPos() return { x = self.x, y = self.y, z = self.z, rot = 0 } end
    function c:setPos(x, y, z) self.x, self.y, self.z = x, y, z end
    function c:getXPos() return self.x end
    function c:getZPos() return self.z end
    function c:getAlliance() return GROUP end
    return c
end

local P = assert(loadfile(ROOT .. '/modules/custom/v2/pace.lua'))()
local you, a, st = char(5, 60), char(16000001, 60), {}
GROUP = { you, a }
function BotIsBot(id) return id >= 16000000 end
local function turn(far, follows) a.x, a.z = you.x - far, you.z; P.tick(a, st, you, follows ~= false); return a:getMod(OV) end

check(turn(3) == 0, 'close to you, the same pace: nothing is changed')
check(turn(10) == 75, '10 yalms behind: a quarter faster')
check(turn(20) == 96, '20 yalms behind: faster still')
check(turn(28) == 120, '28 yalms behind: twice your pace')
check(turn(3) == 0, 'caught up: its own pace again (its own is not taken from the faster one)')
you.bonus = 40
check(turn(3) == 100, 'your Flee or gear: it has your pace beside you')
you.bonus = -30
check(turn(3) == 0, 'you are slowed: it keeps its own')
check(turn(10) == 75, 'and still catches up from its own pace')
you.bonus = 0
you.base = 120; a.base = 120
turn(3)
check(turn(28) == 240, 'run speed 120')
you.mods[OV] = 200
check(turn(28) == 255, 'never above what the engine can hold')
you.mods[OV], you.base, a.base = 0, 60, 60
turn(3); turn(3)

you.flags.mounted = true
check(turn(3) == 80, 'you ride and it does not: your real pace')
a.flags.mounted = true
check(turn(20) == 0, 'it rides too: riding has its own pace')
you.flags.mounted, a.flags.mounted = nil, nil

local function lets(label, on, off)
    turn(20)
    on()
    check(turn(20) == 0, label)
    off()
end
turn(20); check(turn(20, false) == 0, 'not following (camp, stay, hunt): its own pace')
lets('in its own fight', function() a.flags.engaged = true end, function() a.flags.engaged = nil end)
lets('resting', function() st.resting = true end, function() st.resting = nil end)
lets('on an errand you asked for', function() st.requestUntil = clock + 5 end, function() st.requestUntil = nil end)
lets('bound', function() a.base = 0 end, function() a.base = 60 end)
lets('under Gravity', function() a.mods[WEIGHT] = 50 end, function() a.mods[WEIGHT] = 0 end)
lets('you are in your Mog House', function() you.flags.mog = true end, function() you.flags.mog = nil end)
lets('you have fallen', function() you.flags.dead = true end, function() you.flags.dead = nil end)
lets('another area', function() you.zone = 101 end, function() you.zone = 100 end)
turn(20); P.tick(a, st, nil, false)
check(a:getMod(OV) == 0, 'no player any more')

-- ---------------------------------------------------------------- put behind you
local function wait(far, seconds) for _ = 1, seconds do clock = clock + 1; turn(far) end end
you.x, you.z, st.farSince = 100, 50, nil
turn(40); clock = clock + 2; turn(40)
check(a.x == 60 and stops == 0, '40 yalms for 2 seconds: it runs')
clock = clock + 1; turn(40)
check(a:checkDistance(you) < 4 and a.x < you.x and stops == 1, '3 seconds: put behind you')
check(st.farSince == nil, 'and the count starts over')
turn(40); clock = clock + 2; turn(20); clock = clock + 2; turn(40)
check(a.x == 60, 'it was nearer in between: the count starts over')
local function stays(label, on, off)
    st.farSince = nil
    on(); wait(40, 8)
    check(a.x == 60, label)
    off()
end
stays('not while you fight', function() you.flags.engaged = true end, function() you.flags.engaged = nil end)
stays('not in your cutscene', function() you.flags.event = true end, function() you.flags.event = nil end)
stays('not while it casts', function() casting = true end, function() casting = false end)
stays('not while it rests', function() st.resting = true end, function() st.resting = nil end)
stays('not while you are in the Mog House', function() you.flags.mog = true end, function() you.flags.mog = nil end)
local forgot, spot = 0, nil
xi.navguard = { snap = function(ref, cand, anchor, prefer) spot = { anchor = anchor, prefer = prefer }; return cand.x, cand.y, cand.z, 'ok' end, forget = function() forgot = forgot + 1 end }
xi.navguard.check = function(ref, cand, anchor) spot = { anchor = anchor, prefer = 'anchor' }; return cand.x, cand.y, cand.z, 'ok' end
st.farSince = nil; wait(40, 4)
check(spot and spot.prefer == 'anchor' and spot.anchor.x == 100 and forgot == 1, 'placed on the walking map from your spot, in this area; the stuck guard starts over')

-- ---------------------------------------------------------------- you dropped off a ledge (Discord Jaymz)
local clear = false
xi.navguard.segClear = function() return clear end
local function ledge(dy, far) st.farSince, st.stuckSince, st.stuckFrom = nil, nil, nil; you.y = dy; a.y = 0; a.x = you.x - far end
local function seconds(n) for _ = 1, n do clock = clock + 1; P.tick(a, st, you, true) end end
moving = false
ledge(5, 6); seconds(4)
check(a.x == 94 and a.y == 0, 'on the ledge for a few seconds: it waits')
seconds(2)
check(a.y == 5 and a.x > 94, 'still there: put behind you, below the ledge')
a.x, a.y = 94, 0; seconds(10)
check(a.y == 0, 'once per place: it is not fetched again and again')
you.x = 110; seconds(5)
check(a.y == 5, 'you went on: again')
you.x = 100
ledge(5, 6); moving = true
for _ = 1, 10 do a.z = a.z + 3; seconds(1) end
a.z = you.z
check(a.y == 0, 'it is on its way round: left alone')
moving = false
ledge(5, 6); clear = true; seconds(10)
check(a.y == 0, 'a slope (a straight way between you): its place in the line')
clear = false
ledge(1, 12); seconds(10)
check(a.x == 88, 'the same level: its place in the line, also round a corner')
ledge(0, 22); seconds(6)
check(a.x > 94, 'standing still 22 yalms behind: put behind you')

-- realistic travel: it makes its way down; put there only where no way leads
local asked, leads, along = 0, true, false
local real = { catchUp = function() asked = asked + 1; return leads end, comesAlong = function() return along end }
xi.callTimer = { realistic = function() return real end }
ledge(5, 6); seconds(6)
check(asked == 1 and a.y == 0, 'realistic travel, you dropped off a ledge: it sets off after you')
ledge(0, 40); moving = true
for _ = 1, 10 do a.z = a.z + 3; seconds(1) end
a.z, moving = you.z, false
check(asked == 1 and a.x == you.x - 40, '... far behind and running: it runs on')
leads = false; ledge(5, 6); seconds(6)
check(asked == 2 and a.y == 5, '... no way down: put behind you')
leads = true; ledge(5, 6); you.flags.engaged = true; seconds(6); you.flags.engaged = nil
check(asked == 2 and a.y == 5, '... in your fight: put behind you, as in the other modes')
along = true; ledge(5, 6); seconds(6)
check(asked == 2 and a.y == 5, '... in an arena, or the game moved you: put behind you, as in the other modes')
ledge(0, 40); moving = true; seconds(4); moving = false
check(asked == 2 and a.x > 94, '... far behind there: put behind you')
along = false
xi.callTimer = nil

-- (2026-12-14, Discord Quaiton) in a fight too
local mob = char(9, 60)
local function fights(dy, mobY) ledge(dy, 6); you.flags.engaged, a.flags.engaged, a.mob = true, true, mob; mob.x, mob.y = 102, mobY end
ledge(5, 6); you.flags.engaged = true; seconds(6)
check(a.y == 5, 'you fight below and it has not joined: put behind you')
fights(5, 5); seconds(6)
check(a.y == 5, 'it cannot get down to its monster: put behind you')
fights(5, 0); seconds(10)
check(a.y == 0, 'its monster is up there with it: it fights on')
fights(0, 5); seconds(10)
check(a.x == 94, 'on your level, the monster above: left alone')
fights(5, 5); casting = true; seconds(10); casting = false
check(a.y == 0, 'not while it casts')
you.flags.engaged, a.flags.engaged, a.mob = nil, nil, nil
-- at an edge its route starts over again and again: "moving", but on the spot
ledge(5, 6); moving = true; seconds(6); moving = false
check(a.y == 5, 'moving on the spot counts as standing still')
-- the same place again, after a while
a.x, a.y = 94, 0; seconds(10)
check(a.y == 0, 'not again at once')
seconds(12)
check(a.y == 5, 'but again after a while')

-- the real map test (nav_guard.lua): upper floor up to x = 0, the lower one H yalms further down, no map 0.4 yalms from the edge
local NG = assert(loadfile(ROOT .. '/modules/custom/lua/nav_guard.lua'))()
local function floors(height) -- height(x) -> y, or nil where there is no map
    local z = { isNavigablePoint = function(_, p) local y = height(p.x); return y ~= nil and math.abs(p.y - y) <= 1 end }
    function z:findClosestNavPoint(p)
        local best, bd
        for x = p.x - 6, p.x + 6, 0.1 do
            local y = height(x)
            if y then
                local d = (x - p.x) ^ 2 + (y - p.y) ^ 2
                if not bd or d < bd then best, bd = { x = x, y = y, z = p.z }, d end
            end
        end
        return best
    end
    return z
end
for _, H in ipairs({ 2, 3, 4, 5, 8, -3 }) do
    local z = floors(function(x) if math.abs(x) < 0.4 then return nil end return x < 0 and 0 or H end)
    for _, at in ipairs({ { -0.5, 6 }, { -3, 3 }, { -5, 5 }, { -1, 10 } }) do
        check(NG.walkClear(z, { x = at[1], y = 0, z = 0 }, { x = at[2], y = H, z = 0 }) == false, 'a drop of ' .. H .. ' from ' .. at[1] .. ' to ' .. at[2] .. ' is seen')
    end
end
for _, slope in ipairs({ 0.2, 0.5, 1 }) do
    local z = floors(function(x) return x * slope end)
    check(NG.walkClear(z, { x = -5, y = -5 * slope, z = 0 }, { x = 5, y = 5 * slope, z = 0 }) == true, 'a slope of ' .. slope .. ' is a way')
end
local stairs = floors(function(x) return math.floor(x) * 0.5 end)
check(NG.walkClear(stairs, { x = -5, y = -2.5, z = 0 }, { x = 5, y = 2.5, z = 0 }) == true, 'stairs are a way')
local none = { isNavigablePoint = function() return true end, findClosestNavPoint = function() return nil end }
check(NG.walkClear(none, { x = 0, y = 0, z = 0 }, { x = 5, y = 5, z = 0 }) == nil, 'an area without a walking map: cannot be told')

-- ---------------------------------------------------------------- alliances: a place of its own beside you, the long line
you.x, you.y, you.z, a.y = 100, 0, 50, 0
local crowd = { you }
for i = 1, 17 do crowd[#crowd + 1] = char(16000100 + i, 60) end
for i = 2, 18 do crowd[i].x, crowd[i].z = 500, 500 end
GROUP = crowd
P.placed = {}
local seen, clash, behind = {}, 0, 0
for i = 2, 18 do
    local x, _, z = P.beside(crowd[i], you)
    for _, s in ipairs(seen) do
        if (s.x - x) ^ 2 + (s.z - z) ^ 2 < 1.2 * 1.2 then clash = clash + 1 end
    end
    seen[#seen + 1] = { x = x, z = z }
    behind = behind + (x <= you.x - 3 and 1 or 0)
end
check(clash == 0 and behind == 17, '17 members put beside you at once: each a place of its own, in rows behind you')
P.placed = {}
crowd[2].x, crowd[2].z = 97, 50
local bx, _, bz = P.beside(crowd[3], you)
check(not (bx == 97 and bz == 50), 'a place where a member stands is not given again')
P.placed = {}
crowd[2].x, crowd[2].z = 500, 500
xi.navguard.check = function(ref, cand, anchor) return cand.x, cand.y, cand.z, (cand.x < anchor.x - 1) and 'bad' or 'ok' end
bx, _, bz = P.beside(crowd[3], you)
check(bx >= you.x - 1 and math.abs(bz - you.z) >= 3, 'no walkable ground behind you (a wall, a ledge): at your side')
-- (2026-12-14, review 2-B finding 12) a corridor: no place is good as it is. Each arrival checks at most P.BESIDE.tries places
-- with one probe each and pulls the first free one in once; the place the search moved is kept
local checks, snaps = 0, 0
xi.navguard.check = function(ref, cand) checks = checks + 1; return cand.x, cand.y, cand.z, 'bad' end
xi.navguard.snap = function(ref, cand, anchor) snaps = snaps + 1; return anchor.x - 1, cand.y, anchor.z, 'moved' end
P.placed = {}
bx, _, bz = P.beside(crowd[3], you)
check(checks == P.BESIDE.tries and snaps == 1 and bx == you.x - 1 and bz == you.z,
    string.format('a corridor: %d checks and one search, its moved place is taken (%d checks, %d searches)', P.BESIDE.tries, checks, snaps))
xi.navguard.check = function(ref, cand) return cand.x, cand.y, cand.z, 'ok' end
xi.navguard.snap = function(ref, cand) return cand.x, cand.y, cand.z, 'ok' end
P.lines = {}
local far, still = P.line(you)
check(far > 2.5 + 17 * 1.9 and still > 2.5 + 17 * 1.9, 'with 17 followers "far behind" and "stuck" start past the end of the line behind you')
GROUP = { you, a }
P.lines = {}
far, still = P.line(you)
check(far == P.PLACE and still == P.STUCK, 'in one party: 30 and 20 yalms, as before')

-- ---------------------------------------------------------------- (2026-12-14) alliances switched off: as before them
xi.v2.party.alliancesOn = function() return false end
local crowdOff = {}
for i = 1, 17 do
    crowdOff[i] = char(16000300 + i, 60)
end

GROUP = { you, unpack(crowdOff) }
P.lines = {}
far, still = P.line(you)
check(far == P.PLACE and still == P.STUCK, 'off, 17 followers: 30 and 20 yalms, as before alliances')
local spotted = nil
xi.navguard.spot = function(ref, x, y, z, anchor) spotted = { ref = ref, anchor = anchor }; return x, y, z end
local ox, _, oz = P.beside(crowdOff[1], you)
local ox2, _, oz2 = P.beside(crowdOff[2], you)
check(ox == you.x + 1 and oz == you.z + 1 and ox2 == ox and oz2 == oz and spotted.ref == you:getZoneID() and spotted.anchor.x == you.x,
    'off: everyone put beside you goes to the one spot beside you on the walking map, as before alliances')
local setAt = nil
xi.navguard.setPos = function(e, x, y, z, rot, zone, anchor) setAt = { x = x, z = z, anchor = anchor }; e:setPos(x, y, z) end
forgot = 0
xi.navguard.forget = function() forgot = forgot + 1 end -- (v0.4.27: loading nav_guard.lua above put its own forget in)
a.x, a.z, st.farSince, st.stuckSince = you.x - 40, you.z, nil, nil
moving = true
wait(40, 4)
check(setAt ~= nil and setAt.anchor ~= nil and math.abs(setAt.x - (you.x - 3)) < 0.01 and forgot == 1,
    'off: one that fell far behind is put 3 yalms behind you through the walking map, as before alliances')
xi.v2.party.alliancesOn = function() return true end


-- (2026-12-18, the owner: V2 mates fall behind on worlds with a faster Run speed) the gap watch
do
    P.placed, P.lines = {}, {}
    local me, b, s2 = char(7, 100), char(16000009, 100), {}
    GROUP = { me, b }
    local function run(step, gap)               -- you run `step` yalms this turn and it ends `gap` yalms behind
        me.x = me.x + step
        b.x, b.z = me.x - gap, me.z
        P.tick(b, s2, me, true)
        return b:getMod(OV)
    end
    run(0, 5)
    check(run(10, 5) == 0, 'fast world, 5 yalms behind and holding: no change')
    check(run(10, 5) == 0, 'fast world, gap steady: still its own pace')
    local v1 = run(10, 6.5)
    check(v1 > 100, 'fast world, the gap opens while you run: a little faster (' .. v1 .. ')')
    local v2 = run(10, 7.5)
    check(v2 > v1, 'the gap keeps opening: faster again (' .. v2 .. ')')
    for _ = 1, 20 do run(10, 7.9 + _ * 0.8) end
    check(b:getMod(OV) <= 255 and (s2.gain or 1) <= P.GAIN.max + 1e-9, 'never past the top gain or the engine top speed')
    for _ = 1, 30 do run(10, 4) end
    check(b:getMod(OV) == 0 and (s2.gain or 1) == 1, 'holding its place again: back to its own pace')
    run(10, 6); run(10, 7.5)
    check((s2.gain or 1) > 1, 'gain up again')
    for _ = 1, 30 do run(0, 7.5) end
    check((s2.gain or 1) == 1, 'you stop: the gain settles back')
    run(10, 6); run(10, 7.5); P.tick(b, s2, me, false)
    check(s2.gain == nil and b:getMod(OV) == 0, 'told to stay: gain forgotten, own pace')
    GROUP = { you, a }
end

io.write(string.format('test_v2_pace: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
