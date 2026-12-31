-----------------------------------
-- Alliances, marks and the plan file (2026-12-15, review P4, P5, P6): a mark, route or layout the plan in use could not
-- keep is refused when it is made, with the reason, never dropped later at a save or a load; what the plan file's writer
-- writes its reader reads (the same limits); a change of the marks keeps the spots worked out for the other marks. The
-- real alliance.lua, alliance_marks.lua and alliance_plans.lua on stand-ins; files are kept in memory.
--   luajit test_alliance_marks_room.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_marks_room.lua <server root>')
local F = dofile(root .. '/modules/custom/tests/alliance_marks_fixture.lua')(root)
local check, A, M = F.check, F.A, F.M
dofile(root .. '/modules/custom/lua/alliance_plans.lua')
local plans = assert(rawget(xi.alliance, 'plans'), 'alliance_plans.lua did not load')

-- files in memory; the plan in use is not written by itself here (the timers of the game are not in this fixture)
local disk = {}
local fs =
{
    exists = function(path)
        return disk[path] ~= nil
    end,
    read = function(path)
        return disk[path]
    end,
    write = function(path, text)
        disk[path] = text
        return true
    end,
    rename = function(from, to)
        disk[to], disk[from] = disk[from], nil
        return true
    end,
    remove = function(path)
        disk[path] = nil
        return true
    end,
    replace = function(from, to)
        disk[to], disk[from] = disk[from], nil
        return true
    end,
}
plans.files = function()
    return fs
end

plans.keepSoon = function()
end

local WAR = 1
local me = F.character(1, 'Sprinkles', WAR, false)
F.party(me)

local function squad(action, ...)
    M.command(me, action, ...)
    return F.last(me)
end

local function has(text, part)
    return string.find(text, part, 1, true) ~= nil
end

-- the plan in use as it comes back after a restart: written as the store's entry, read back and made safe
local function afterRestart()
    local ok, why = plans.keep(me:getID(), plans.WORKING, plans.clean(A.plan(me), true))
    local store = plans.readStore()
    local entry = store and plans.saved(store, me:getID(), plans.WORKING) or nil
    return entry and entry.plan or nil, ok, why
end

local function marksIn(plan)
    local count = 0
    for _, zone in pairs(plan and plan.zones or {}) do
        for _ in pairs(zone.marks) do
            count = count + 1
        end
    end

    return count
end

-----------------------------------
-- P6: a change of the marks keeps the spots worked out for the others
-----------------------------------
me.zone = 100
F.put(me, 0, 0)
squad('mark', 'wall')
local wall = M.get(me, 100, 'wall')
M.slotSpot(F.zone, 100, wall, 2, M.GAP)
local key = string.format('%d:%.1f:%.1f:%.1f:%d:%.1f', 100, wall.x, wall.y, wall.z, 2, M.GAP)
check(M.spots[key] ~= nil, '(a spot at mark wall is worked out)')
F.put(me, 30, 30)
squad('mark', 'ledge')
check(M.spots[key] ~= nil, 'another mark is placed: the spots at wall are kept, not worked out again')
F.put(me, 10, 10)
squad('mark', 'wall')
local moved = M.get(me, 100, 'wall')
local movedKey = string.format('%d:%.1f:%.1f:%.1f:%d:%.1f', 100, moved.x, moved.y, moved.z, 2, M.GAP)
check(movedKey ~= key and M.slotSpot(F.zone, 100, moved, 2, M.GAP).x ~= M.spots[key].x, 'wall is placed again: its spots are new ones, from where it is now')
for i = 1, M.SPOTS_KEEP + 1 do
    M.spots[string.format('filler%d', i)] = {}
end

squad('mark', 'stairs')
check(next(M.spots) == nil, 'and the spots are all dropped once there are many')

-----------------------------------
-- P4: marks in more areas than a plan keeps: refused when made, with the reason
-----------------------------------
for zoneId = 101, 100 + plans.MAX_ZONES - 1 do
    me.zone = zoneId
    squad('mark', 'post')
end

local plan = A.plan(me)
check(M.get(me, 100 + plans.MAX_ZONES - 1, 'post') ~= nil, string.format('(marks in %d areas)', plans.MAX_ZONES))
me.zone = 100 + plans.MAX_ZONES
local said = squad('mark', 'post')
check(has(said, 'Mark not placed:') and has(said, string.format('%d areas at most', plans.MAX_ZONES)) and M.get(me, me.zone, 'post') == nil,
    'a mark in one area more: refused when it is made, and why: ' .. said)
local held, why = M.holdHere(me, { F.character(21000001, 'Oriel', WAR, true) }, nil)
check(held == nil and has(tostring(why), 'areas at most'), 'Hold here there too: no mark, and why: ' .. tostring(why))
me.zone = 100
check(not has(squad('mark', 'more'), 'not placed'), 'an area that has marks takes more')
local back = afterRestart()
check(marksIn(back) == marksIn(plan) and back.zones[100 + plans.MAX_ZONES - 1].marks.post ~= nil, 'after a restart every mark is there')

-----------------------------------
-- P5: as many marks as the plan file's reader takes, then refused; everything made comes back
-----------------------------------
for zoneId = 100, 100 + plans.MAX_ZONES - 1 do
    me.zone = zoneId
    for i = 1, M.MAX_MARKS do
        F.put(me, i, zoneId)
        squad('mark', string.format('k%d', i))
    end
end

io.write(string.format('marks placed: %d, plan text %d characters\n', marksIn(A.plan(me)), #plans.text(plans.clean(A.plan(me), true))))
local function routesIn(p)
    local count = 0
    for _, zone in pairs(p and p.zones or {}) do
        for _ in pairs(zone.routes) do
            count = count + 1
        end
    end

    return count
end

-- (routes of twenty marks: each is 21 values in the file; the most marks and routes in every area is more than the reader takes)
local marks20 = {}
for i = 1, 20 do
    marks20[i] = string.format('k%d', i)
end

local refused = nil
for zoneId = 100, 100 + plans.MAX_ZONES - 1 do
    me.zone = zoneId
    for r = 1, M.MAX_ROUTES do
        local line = squad('route', string.format('q%d', r), unpack(marks20))
        refused = refused or (has(line, 'Route not saved') and line or nil)
    end
end

check(refused ~= nil and has(refused, 'too big to keep'), 'marks and routes in every area up to the most: at some point refused, and why: ' .. tostring(refused))
local backAll, kept, keptWhy = afterRestart()
check(kept == true and marksIn(backAll) == marksIn(A.plan(me)) and routesIn(backAll) == routesIn(A.plan(me)) and routesIn(backAll) > 0,
    string.format('every mark and route that was made comes back after a restart: %d of %d marks, %d of %d routes (%s)', marksIn(backAll),
        marksIn(A.plan(me)), routesIn(backAll), routesIn(A.plan(me)), tostring(keptWhy)))
me.zone = 100
local mostNodes = plans.MAX_NODES
plans.MAX_NODES = 100 -- (a reader that takes less: no room for even a layout)
local layoutSaid = squad('layout', 'air', 'pt1', 'k1')
plans.MAX_NODES = mostNodes
check(has(layoutSaid, 'Layout not saved: the plan would be too big to keep') and M.layout(me, 100, 'air') == nil, 'a layout with no room: refused, and why: ' .. layoutSaid)

-- a route longer than a plan keeps: refused (it was cut to 20 marks at the next load)
A.plan(me).zones = {}
for i = 1, 22 do
    F.put(me, i, 0)
    squad('mark', string.format('r%d', i))
end

local long = {}
for i = 1, 21 do
    long[i] = string.format('r%d', i)
end

check(has(squad('route', 'long', unpack(long)), string.format('a route is %d marks at most', M.ROUTE_MARKS)) and M.route(me, 100, 'long') == nil,
    'a route of more marks than a plan keeps: refused')
long[21] = nil
check(not has(squad('route', 'long', unpack(long)), 'not saved') and #afterRestart().zones[100].routes.long == 20, 'twenty marks: kept, and all of them come back')

-----------------------------------
-- P5: the writer is held to the reader's limits: a plan the reader would refuse is not written
-----------------------------------
local before = disk[plans.PATH]
local huge = plans.empty()
local list = {}
for i = 1, plans.MAX_NODES do
    list[i] = i
end

huge.more = list
local ok, whyKeep = plans.keep(me:getID(), 'huge', huge)
check(ok == false and has(tostring(whyKeep), 'too big to keep') and disk[plans.PATH] == before, 'a plan the reader would not read is not written, and why: ' .. tostring(whyKeep))

F.finish('test_alliance_marks_room')
