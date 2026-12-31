-----------------------------------
-- Alliances, positions (alliance_marks.lua): marks, routes and layouts. Placing and naming them (!squad mark | route |
-- layout), the reserved marks camp and recovery, a layout read per party, the camp's readiness checks across the alliance,
-- !squad position front | side | away, the ready check and the positions part of the plan check (the Draw In regions are
-- read from the real King Behemoth and Tiamat scripts). The real alliance.lua and alliance_marks.lua on stand-ins.
--   luajit test_alliance_marks_store.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_marks_store.lua <server root>')
local F = dofile(root .. '/modules/custom/tests/alliance_marks_fixture.lua')(root)
local check, A, M = F.check, F.A, F.M

local WAR, WHM, BLM, THF, PLD = 1, 3, 4, 6, 7
local me = F.character(1, 'Sprinkles', WAR, false)
local oriel = F.character(21000001, 'Oriel', PLD, true)
local koten = F.character(21000002, 'Koten', THF, true)
local mira = F.character(21000003, 'Mira', WHM, true)
local paku = F.character(21000004, 'Pakukaku', BLM, true)
local wabu = F.character(21000005, 'Wabubabu', BLM, true)
local p1 = F.party(me, oriel, koten, mira)

local function squad(action, ...)
    M.command(me, action, ...)
    return F.last(me)
end

local function has(text, part)
    return string.find(text, part, 1, true) ~= nil
end

-----------------------------------
-- nothing set: nothing kept, nothing changed (principle 9)
-----------------------------------
check(M.get(me, 100, 'wall') == nil and #M.list(me, 100) == 0, 'no marks: nothing is found')
check(M.route(me, 100, 'loop') == nil and M.layout(me, 100, 'air') == nil and M.recoverySpot(me, 100) == nil, 'no routes, layouts or recovery mark')
local st = { mode = 'follow' }
M.begin(oriel, st, me)
check(st.markHold == nil and st.markCamp == nil and st.markRun == nil, 'a member without a call is not held')
check(M.turn(oriel, st, me, nil) == false and M.run(oriel, st, me) == false, 'and no position call places it')
me.zone, oriel.zone = 101, 101
M.begin(oriel, st, me)
me.zone, oriel.zone = 100, 100
M.begin(oriel, st, me)
check(A.record(me) == nil, 'asking for marks, or changing area, makes no record for a player who uses none of it')
check(has(squad('mark'), 'No marks in this area'), '!squad mark alone, none yet: says how to place one')
xi.squad.campInfo = function()
    return { zone = 100, x = 1, y = 0, z = 1 }
end

M.campPlaced(me)
check(A.record(me) == nil and M.get(me, 100, 'camp').x == 1, 'a camp alone makes no record either; the mark camp still finds it')
xi.squad.campInfo = nil

-----------------------------------
-- placing marks
-----------------------------------
F.put(me, 10, 20)
check(has(squad('mark', 'wall'), 'Mark wall placed where you stand'), '!squad mark wall: where you stand')
local wall = M.get(me, 100, 'wall')
check(wall ~= nil and wall.x == 10 and wall.z == 20, 'the mark is kept with its spot')
check(A.plan(me).zones[100].marks.wall.x == 10 and A.record(me).dirty == true, 'in the working plan of this area, and the plan is marked changed')
check(M.get(me, 101, 'wall') == nil, 'marks belong to their area')
check(M.get(me, 100, 'WALL') ~= nil, 'a name is read in any case')

F.put(me, 30, 20)
check(has(squad('mark', 'wall'), 'Mark wall moved to where you stand') and M.get(me, 100, 'wall').x == 30, 'placing it again moves it')

-- where a member, a monster or an NPC stands
F.put(koten, -40, 5)
check(has(squad('mark', 'ledge', 'Koten'), 'Mark ledge placed at Koten') and M.get(me, 100, 'ledge').x == -40, '!squad mark ledge Koten: where the member stands')
local statueFar = F.monster(17000001, 'Vanguard_Eye')
local statueNear = F.monster(17000002, 'Vanguard_Eye')
F.put(statueFar, 200, 200)
F.put(statueNear, 40, 25)
check(has(squad('mark', 'pillar', 'Vanguard', 'Eye'), 'placed at Vanguard Eye') and M.get(me, 100, 'pillar').x == 40, 'several monsters of one name: the nearest')
me.cursor = statueFar
squad('mark', 'pillar', 'Vanguard', 'Eye')
check(M.get(me, 100, 'pillar').x == 200, 'your target when it has that name')
me.cursor = oriel
squad('mark', 'pillar', 'Vanguard', 'Eye')
check(M.get(me, 100, 'pillar').x == 40, 'your target has another name: the nearest again')
-- (the Squads menu's "Mark at my target" sends <t> unread; a macro may say it, or target)
me.cursor = statueFar
for _, word in ipairs({ '<t>', 'it', 'target' }) do
    M.get(me, 100, 'pillar').x = 0
    squad('mark', 'pillar', word)
    check(M.get(me, 100, 'pillar').x == 200, '!squad mark pillar ' .. word .. ': where your target stands')
end
me.cursor = nil
check(has(squad('mark', 'pillar', '<t>'), 'Nobody and nothing called'), 'with nothing targeted <t> names nothing')
squad('mark', 'pillar', 'Vanguard', 'Eye')
local npc = F.monster(17000900, 'Moogle', xi.objType.NPC)
F.put(npc, 5, 5)
check(has(squad('mark', 'stairs', 'moogle'), 'placed at Moogle') and M.get(me, 100, 'stairs').x == 5, 'an NPC by name')
check(has(squad('mark', 'nowhere', 'Fafnir'), 'Nobody and nothing called fafnir') and M.get(me, 100, 'nowhere') == nil, 'a name nobody has: no mark')

-- on walkable ground only
F.walkable = function(pos)
    return pos.x < 500
end

F.put(me, 600, 0)
check(has(squad('mark', 'cliff'), 'no walkable ground') and M.get(me, 100, 'cliff') == nil, 'no walkable point near: refused')
F.walkable = function()
    return true
end

local keep = F.zone.findClosestNavPoint
F.zone.findClosestNavPoint = function(_, pos)
    return { x = pos.x + 2, y = pos.y, z = pos.z }
end

F.put(me, 60, 0)
squad('mark', 'edge')
check(M.get(me, 100, 'edge').x == 62, 'the mark is put on the nearest walkable point')
F.zone.findClosestNavPoint = function(_, pos)
    return { x = pos.x + 9, y = pos.y, z = pos.z }
end

check(has(squad('mark', 'far'), 'no walkable ground') and M.get(me, 100, 'far') == nil, 'the nearest walkable point is too far: refused')
F.zone.findClosestNavPoint = keep

-- names
check(has(squad('mark', 'burn'), 'burn is a spell'), 'a spell name is refused')
check(has(squad('mark', 'koten'), 'koten is a member'), 'a member name is refused')
check(has(squad('mark', 'side'), 'side is a position'), 'a position word is refused')
check(has(squad('mark', 'follow'), 'follow is a call'), 'a call is refused')
check(has(squad('mark', 'spread'), 'spread is a call') and has(squad('mark', 'kite'), 'kite is a call'), 'the position calls are reserved')
check(has(squad('mark', 'camp'), '!squad camp here'), 'camp is placed by !squad camp here')
F.put(me, 0, -30)
check(has(squad('mark', 'recovery'), 'Mark recovery placed') and M.recoverySpot(me, 100).z == -30, 'recovery is a reserved mark the player places')

-- the list
F.put(me, 30, 20)
local listed = squad('mark')
check(has(me.told[#me.told], 'Marks here') or has(listed, 'Marks here'), '!squad mark alone lists them')
local line = ''
for _, text in ipairs(me.told) do
    if has(text, 'Marks here') then
        line = text
    end
end

check(has(line, 'wall (here)') and has(line, 'ledge (72 yalms W)') and has(line, 'recovery (58 yalms SW)'), 'with distance and direction from you: ' .. line)
check(M.direction({ x = 0, z = 0 }, { x = 0, z = 10 }) == 'N' and M.direction({ x = 0, z = 0 }, { x = 10, z = -10 }) == 'SE', 'north is +z, east is +x')

-- delete
check(has(squad('mark', 'delete', 'edge'), 'edge deleted') and M.get(me, 100, 'edge') == nil, '!squad mark delete')
check(has(squad('mark', 'delete', 'edge'), 'No mark called edge'), 'deleting one that is not there says so')

-----------------------------------
-- routes
-----------------------------------
check(has(squad('route', 'loop', 'ledge', 'pillar', 'wall'), 'Route loop: ledge, pillar, wall'), '!squad route loop ledge pillar wall')
local route = M.route(me, 100, 'loop')
check(route ~= nil and #route.points == 3 and route.points[2].name == 'pillar' and route.points[2].x == 40 and #route.missing == 0, 'the route gives its marks in order')
check(has(squad('route', 'bad', 'ledge', 'nomark'), 'no mark called nomark') and M.route(me, 100, 'bad') == nil, 'a route through a mark that is not there is refused')
check(has(squad('route', 'one', 'ledge'), 'two marks or more'), 'a route needs two marks')
check(has(squad('route', 'wall', 'ledge', 'pillar'), 'wall is a mark'), 'marks and routes share their names')
check(has(squad('mark', 'loop'), 'loop is a route'), 'both ways')
check(has(squad('route'), 'Routes here: loop (ledge, pillar, wall)'), '!squad route alone lists them')
check(has(squad('mark', 'delete', 'pillar'), 'Still named by: route loop'), 'deleting a mark a route names says so')
route = M.route(me, 100, 'loop')
check(#route.points == 2 and route.missing[1] == 'pillar', 'the route then reports the missing mark')
F.put(me, 40, 25)
squad('mark', 'pillar')
check(has(squad('route', 'delete', 'loop'), 'Route loop deleted') and M.route(me, 100, 'loop') == nil, '!squad route delete')
squad('route', 'loop', 'ledge', 'pillar', 'wall')

-----------------------------------
-- layouts
-----------------------------------
check(has(squad('layout', 'ground', 'pt1', 'wall,', 'pt2', 'stairs,', 'pt3', 'ledge'), 'Layout ground: pt1 at wall, pt2 at stairs, pt3 at ledge'), '!squad layout ground pt1 wall, pt2 stairs, pt3 ledge')
local layout = M.layout(me, 100, 'ground')
check(layout[1] == 'wall' and layout[2] == 'stairs' and layout[3] == 'ledge', 'each party has its mark')
squad('layout', 'air', 'pt2', 'ledge', 'party', '3', 'ledge')
layout = M.layout(me, 100, 'air')
check(layout[1] == nil and layout[2] == 'ledge' and layout[3] == 'ledge', 'a layout may leave a party out; "party 3" is read too')
check(has(squad('layout', 'bad', 'pt1', 'nomark'), 'no mark called nomark') and M.layout(me, 100, 'bad') == nil, 'a layout with a mark that is not there is refused')
check(has(squad('layout', 'bad', 'wall', 'pt1'), 'is not a party followed by a mark'), 'a party comes before its mark')
for _, word in ipairs({ 'nan', 'inf', '4', '0' }) do
    local okLayout, out = pcall(squad, 'layout', 'bad', 'party', word, 'wall')
    check(okLayout and has(out, 'is not a party followed by a mark') and M.layout(me, 100, 'bad') == nil, string.format('"party %s" is no party', word))
end

check(has(squad('layout', 'hold', 'pt1', 'wall'), 'hold is a call'), 'a layout name is checked as every name')
check(has(squad('layout'), 'Layouts here: air, ground'), '!squad layout alone lists them')
-- as many routes and layouts as a saved plan keeps (20 in an area): one more is refused, not lost at the next load
local zonePlan = A.plan(me).zones[100]
local keptRoutes, keptLayouts = zonePlan.routes, zonePlan.layouts
zonePlan.routes, zonePlan.layouts = {}, {}
for i = 1, M.MAX_ROUTES do
    zonePlan.routes[string.format('r%d', i)] = { 'wall', 'ledge' }
    zonePlan.layouts[string.format('l%d', i)] = { 'wall' }
end

check(has(squad('route', 'onemore', 'wall', 'ledge'), string.format('Route not saved: %d routes is the most in one area', M.MAX_ROUTES)) and zonePlan.routes.onemore == nil,
    'the 21st route of an area is refused, and the player is told')
check(has(squad('route', 'r3', 'ledge', 'wall'), 'Route r3: ledge, wall') and zonePlan.routes.r3[1] == 'ledge', 'one of the twenty can still be changed')
check(has(squad('layout', 'onemore', 'pt1', 'wall'), string.format('Layout not saved: %d layouts is the most in one area', M.MAX_ROUTES)) and zonePlan.layouts.onemore == nil,
    'the 21st layout too')
check(has(squad('layout', 'l3', 'pt2', 'ledge'), 'Layout l3: pt2 at ledge'), 'and one of the twenty can still be changed')
zonePlan.routes, zonePlan.layouts = keptRoutes, keptLayouts
check(has(squad('layout', 'delete', 'air'), 'Layout air deleted') and M.layout(me, 100, 'air') == nil, '!squad layout delete')

-----------------------------------
-- the camp: one camp, the mark name `camp` resolves to it
-----------------------------------
local camps = {}
xi.squad.campInfo = function(player)
    return camps[player:getID()]
end

check(M.get(me, 100, 'camp') == nil, 'no camp set: no camp mark')
camps[1] = { zone = 100, x = 70, y = 0, z = 70, paused = true }
check(M.get(me, 100, 'camp').x == 70, 'the camp you set is the mark camp')
M.campPlaced(me)
check(A.plan(me).zones[100].marks.camp.x == 70, '!squad camp here writes it into the plan')
camps[1] = nil
check(M.get(me, 100, 'camp').x == 70, 'the camp is lifted: the plan still knows the spot (a layout named camp keeps working)')
camps[1] = { zone = 100, x = 75, y = 0, z = 70 }
check(M.get(me, 100, 'camp').x == 75, 'the camp you hold now comes first')
check(has(squad('layout', 'camp', 'pt1', 'camp'), 'camp is a mark the squad keeps'), 'a layout cannot be called camp by the name rules of alliance.lua')
check(has(squad('layout', 'home', 'pt1', 'camp'), 'Layout home: pt1 at camp'), 'a layout may place a party at the camp')

-----------------------------------
-- the camp's readiness checks count all three parties
-----------------------------------
SQUAD_CAMPX = {}
function SQUAD_CAMPX.isBody(member)
    return member.body == true
end

local p2 = F.party(paku, wabu)
F.ally(p1, p2)
local everyone = { me, oriel, koten, mira }
M.campWiden(me, everyone, false)
check(#everyone == 4, 'no alliance formed: the camp checks the party, as before')
check(M.campWaitText(me, 'pc21000004', 'waiting for Pakukaku: HP 40%') == 'waiting for Pakukaku: HP 40%', 'and its line is unchanged')
A.register(me, paku, 2)
A.register(me, wabu, 2)
A.setFormed(me)
wabu.body = true
M.campWiden(me, everyone, false)
check(#everyone == 6 and everyone[5] == paku, 'an alliance: the members of the other parties are checked too')
local mates = { oriel }
M.campWiden(me, mates, true)
check(#mates == 2 and mates[2] == wabu, 'the squadmates of the other parties are among the mates it waits for')
check(M.campWaitText(me, 'pc21000004', 'waiting for Pakukaku: HP 40%') == 'pt2: waiting for Pakukaku: HP 40%', 'the line names the party that holds up the next pull')
check(M.campWaitText(me, 'pops', 'waiting for pops') == 'waiting for pops', 'a line about nobody is unchanged')

-----------------------------------
-- !squad position <slot> front | side | away <n>
-----------------------------------
check(M.positionChoice('front') == 5 and M.positionChoice('side') == 6 and M.positionChoice('away', '18') == 118, 'front, side and away 18 as position values')
check(M.positionChoice('away') == nil and M.positionChoice('away', '99') == nil and M.positionChoice('behind') == nil, 'away needs its yalms; other words are not ours')
check(M.positionChoice('away', 'nan') == nil and M.positionChoice('away', 'inf') == nil, 'nor are "nan" and "inf" yalms')
check(M.positionWord(5) == 'front' and M.positionWord(118) == 'away 18' and M.positionWord(2) == nil, 'and back to words')
check(has(M.positionText(118), 'at least 18 yalms'), 'what the choice does, in words')
koten.vars.SQUAD_POSITION = 118
local mode = M.modeOf(koten)
check(mode ~= nil and mode.away == 18 and mode.bearing == nil, 'the position choice is read as "away 18"')
koten.vars.SQUAD_POSITION = 6
check(M.modeOf(koten).bearing == 'side', 'and side')
A.setCall(me, { koten }, 'front', true)
check(M.modeOf(koten).bearing == 'front', 'a call comes before the choice')
A.follow(me, { koten })
check(M.modeOf(koten).bearing == 'front', '"follow" does not end the call "front" (2026-12-17)')
M.CALLS.front(me, { koten }, { 'off' })
check(M.modeOf(koten).bearing == 'side', '"front off" does; the choice stays')
koten.vars.SQUAD_POSITION = 4
check(M.modeOf(koten) == nil, 'the older choices (tank, withyou ...) are not ours')
koten.vars.SQUAD_POSITION = 0

-----------------------------------
-- ready check: one short line per party
-----------------------------------
for _, member in ipairs({ oriel, koten, mira, paku, wabu }) do
    member.effects[xi.effect.RERAISE] = true
end

mira.maxMp, paku.maxMp, wabu.maxMp = 800, 900, 900
F.put(me, 0, 0)
for _, member in ipairs({ oriel, koten, mira, paku, wabu }) do
    F.put(member, 3, 3)
end

local function ready(members)
    local out = {}
    for i, entry in ipairs(M.readyLines(me, members)) do
        out[i] = entry.line
    end

    return out
end

local lines = ready()
check(#lines == 2 and lines[1] == 'pt1: all ready' and lines[2] == 'pt2: all ready', 'everyone ready: ' .. table.concat(lines, ' / '))
check(M.readyLines(me)[1].level == 'g', 'the ready light of a ready party is green')
-- (fix 4, item 13) an alliance where everyone is fine answers in one line
F.said = {}
M.readyCheck(me)
check(#F.said == 1 and F.said[1].text == 'all 2 parties ready', 'all fine: one line for the alliance: ' .. tostring(F.said[1] and F.said[1].text))
paku.effects[xi.effect.RERAISE] = nil
check(ready()[2] == 'pt2: all ready | no Reraise: Pakukaku', 'a party all fine but one Reraise short: ' .. ready()[2])
F.said = {}
M.readyCheck(me)
check(#F.said == 1 and F.said[1].text == 'all 2 parties ready | no Reraise: Pakukaku', 'and the one line names the missing Reraise: ' .. tostring(F.said[1] and F.said[1].text))
paku.effects[xi.effect.RERAISE] = true
koten.alive = false
mira.effects[xi.effect.WEAKNESS] = true
mira.mpp = 20
oriel.recasts[xi.recastID.SPECIAL] = true
paku.effects[xi.effect.RERAISE] = nil
F.put(wabu, 80, 0)
lines = ready()
check(lines[1] == 'pt1: Koten dead; Mira weak, MP 20% | 2hr down: Oriel', 'dead, weak, low MP, two-hour on recast: ' .. lines[1])
-- (2026-12-14, soak S) low MP is said only for a job that uses MP for its role: not a Thief with a sub job's small pool
koten.alive = true
koten.maxMp, koten.mpp = 100, 5
check(ready()[1] == 'pt1: Mira weak, MP 20% | 2hr down: Oriel', 'a Thief at 5% MP is not listed: ' .. ready()[1])
koten.alive = false
check(lines[2] == 'pt2: Wabubabu out of range | no Reraise: Pakukaku', 'out of range, missing Reraise: ' .. lines[2])
check(M.readyLines(me)[1].level == 'r', 'a party with someone dead: red')
F.put(wabu, 3, 3)
check(M.readyLines(me)[2].level == 'g', '(2026-12-14) a party where only a Reraise is missing: green, the line says it')
koten.alive = true
check(M.readyLines(me)[1].level == 'a', 'weak and low MP, nobody dead: amber (the two-hour on recast changes no light)')
koten.alive = false
local keepEntry = xi.alliance.entry
xi.alliance.entry = { inside = function() return { paku } end }
check(ready()[2]:find('Pakukaku not inside', 1, true) ~= nil and M.readyLines(me)[2].level == 'r', 'a member not inside the battlefield is named so: red')
xi.alliance.entry = keepEntry
F.put(wabu, 80, 0)
lines = ready({ paku, wabu })
check(#lines == 1 and lines[1] == 'pt2: Wabubabu out of range | no Reraise: Pakukaku', 'asked of one party: that party\'s line only')
F.said = {}
local answer, problem = M.readyCheck(me)
check(answer == nil and problem == nil and #F.said == 2, '/p readycheck: each party answers with its own line')
check(F.said[1].id == oriel:getID() and F.said[2].id == paku:getID() and F.said[2].text == lines[1], 'said by a member of that party that is alive and here')
koten.alive, mira.mpp = true, 100
mira.effects[xi.effect.WEAKNESS] = nil
oriel.recasts[xi.recastID.SPECIAL] = nil
paku.effects[xi.effect.RERAISE] = true
F.put(wabu, 3, 3)

-----------------------------------
-- plan check, the positions part
-----------------------------------
camps[1] = nil
A.plan(me).zones[100].marks.camp = nil
squad('layout', 'delete', 'home')
F.put(me, 30, 20)
lines = M.planCheck(me)
check(#lines == 0, 'a plan with nothing wrong: no lines (' .. table.concat(lines, ' / ') .. ')')
squad('mark', 'delete', 'recovery')
A.setCall(me, { oriel }, 'to', 'gone')
A.plan(me).zones[100].routes.loop[2] = 'vanished'
F.blocked = function(a, b)
    return a.x == -40 or b.x == -40 -- (the ledge is cut off)
end

A.setCall(me, { mira }, 'away', 25)
A.setRole(me, 'kiters', { 'koten', 'pakukaku' })
koten.level = 20
lines = table.concat(M.planCheck(me), ' / ')
check(has(lines, 'Marks missing in this area: gone (Oriel), vanished (route loop)'), 'missing marks, with who names them: ' .. lines)
check(has(lines, 'No recovery mark in this area'), 'no recovery mark in an alliance')
check(has(lines, 'Cannot be reached on foot from where you stand: ledge'), 'a mark that cannot be walked to')
check(has(lines, 'Route loop is blocked between ledge and wall'), 'a route with a leg that cannot be walked')
check(has(lines, 'Mira (healer): away 25 is beyond a Cure\'s range (20 yalms)'), 'a healer told to keep away beyond Cure range')
check(has(lines, 'Koten (kiter) has no speed tool') and has(lines, 'Pakukaku (kiter) has no speed tool'), 'kiters without a speed tool')
koten.level = 75
paku.spells[xi.magic.spell.GRAVITY] = true
lines = table.concat(M.planCheck(me), ' / ')
check(not has(lines, 'no speed tool'), 'Flee (Thief 25) or Gravity is a speed tool')
F.blocked = function()
    return false
end

-- Draw In regions, read from the monsters' scripts
local dominion = { name = 'Behemoths_Dominion' }
function dominion:getName()
    return self.name
end

local behemoth = F.monster(17297441, 'King_Behemoth')
function dominion:getMobs()
    return { behemoth, F.monster(17297442, 'Not_A_Script') }
end

M.scriptRoot = root .. '/' -- (the server reads mob scripts from its working folder; the test may run from anywhere)
local regions = M.drawIn(dominion)
check(#regions == 1 and regions[1].name == 'King Behemoth', 'King Behemoth\'s Draw In region is read from its script')
check(M.drawnIn(regions[1], { x = -170, y = 0, z = 60 }) == true, 'a spot its script draws in from (x > -180 and z > 53)')
check(M.drawnIn(regions[1], { x = -250, y = 0, z = 30 }) == false, 'a spot inside the region')
local chasm = { name = 'Attohwa_Chasm' }
function chasm:getName()
    return self.name
end

function chasm:getMobs()
    return { F.monster(16806227, 'Tiamat') }
end

regions = M.drawIn(chasm)
check(#regions == 1 and M.drawnIn(regions[1], { x = -520, y = 0, z = 40 }) == true and M.drawnIn(regions[1], { x = -530, y = 0, z = 0 }) == false, 'Tiamat\'s region, from her script')
F.mobs[17297441], F.mobs[17297442], F.mobs[16806227] = nil, nil, nil
local function testRegion(target)
    return { target:getXPos() > 35 }
end

M.regions.Test_Zone = { { name = 'Test Boss', conditions = testRegion } }
lines = table.concat(M.planCheck(me), ' / ')
check(has(lines, 'Outside Test Boss\'s Draw In region (it pulls anyone there back to it): pillar'), 'marks outside a Draw In region are listed: ' .. lines)

-- (2026-12-16) with plans the menu reads at once what became of a mark edit: alno|mark|<name>|-|<why> for a refusal, and
-- alok|mark|<the marks of this area> for a mark placed, moved, renamed or deleted. Without plans: neither line
local function told(prefix)
    for i = #me.told, 1, -1 do
        if string.sub(me.told[i], 1, #prefix) == prefix then
            return me.told[i]
        end
    end

    return nil
end

local function marksHere()
    return #M.list(me, me:getZoneID())
end

xi.squad.plansOn = function() return true end
me.told = {}
squad('mark', 'delete', 'nothere')
check(told('squadpanel:alno|mark|nothere|-|No mark called nothere here.') ~= nil, 'plans: a refused delete says alno|mark')
me.told = {}
squad('mark', 'rename', 'nothere', 'other')
check(told('squadpanel:alno|mark|nothere|-|No mark called nothere here.') ~= nil, 'plans: a refused rename says alno|mark')
me.told = {}
squad('mark', 'camp')
check(told('squadpanel:alno|mark|camp|-|') ~= nil, 'plans: the camp is not a mark: alno|mark')
me.told = {}
squad('mark', 'spot9', 'Nobody_Here')
check(told('squadpanel:alno|mark|spot9|-|Nobody and nothing called') ~= nil, 'plans: a mark at a target that is not there: alno|mark')
me.told = {}
squad('mark', 'spot9')
check(told(string.format('squadpanel:alok|mark|%d', marksHere())) ~= nil, 'plans: a mark placed: alok|mark|<marks here>')
me.told = {}
squad('mark', 'rename', 'spot9', 'spotnine')
check(told(string.format('squadpanel:alok|mark|%d', marksHere())) ~= nil and M.get(me, me:getZoneID(), 'spotnine') ~= nil, 'plans: renamed: alok|mark')
me.told = {}
squad('mark', 'delete', 'spotnine')
check(told(string.format('squadpanel:alok|mark|%d', marksHere())) ~= nil and M.get(me, me:getZoneID(), 'spotnine') == nil, 'plans: deleted: alok|mark')
xi.squad.plansOn = function() return false end
me.told = {}
squad('mark', 'delete', 'nothere')
squad('mark', 'spot10')
check(told('squadpanel:') == nil, 'without plans: no menu line, as before')
xi.squad.plansOn = nil

F.finish('test_alliance_marks_store')
