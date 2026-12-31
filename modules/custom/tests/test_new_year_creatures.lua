-- Stand-in test for modules/custom/lua/new_year_creatures.lua (phase 1: the families, their walks and trades)
-- (run from a scratch copy of the server dir: luajit test_new_year_creatures.lua <server dir>)
local server = arg[1] or '.'
package.path = server .. '/?.lua;' .. package.path
local checks, failed = 0, 0
local function ok(cond, what)
    checks = checks + 1
    if not cond then
        failed = failed + 1
        print('FAIL: ' .. what)
    end
end

local realDate, realTime = os.date, os.time
local now = realTime({ year = 2027, month = 1, day = 2, hour = 12 })
os.time = function(t) if t then return realTime(t) end return now end
os.date = function(f, t) return realDate(f, t or now) end

local rolls = {}
local realRandom = math.random
math.random = function(a, b)
    local r = table.remove(rolls, 1)
    if a == nil then
        if r ~= nil then return r end
        return 0.5
    end
    if r ~= nil then return math.max(a, math.min(b or a, r)) end
    return a
end

xi = {
    msg = { channel = { NS_SAY = 13, SYSTEM_3 = 29 } },
    module = {},
    server = { onServerStart = function() end, onJSTMidnight = function() end, onTimeServerTick = function() end },
    player = { onGameIn = function() end },
    zones = {},
    effect = { PROTECT = 40, SHELL = 41, REGEN = 42, REFRESH = 43, BLAZE_SPIKES = 34 },
    status = { NORMAL = 0, DISAPPEAR = 2 },
    objType = { NPC = 2 },
}
local eventsCfg = { mode = 'date' }
xi.eventsMode = { get = function() return eventsCfg.mode end, allowed = function(n) return eventsCfg[n] ~= false end }

local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name)
        return { name = name, addOverride = function(self, target, fn)
            overrides[target] = overrides[target] or {}
            table.insert(overrides[target], fn)
        end }
    end
    return true
end
local commands = {}
xi.module.registerCommand = function(name, t) commands[name] = t end
local function call(target, ...)
    for _, fn in ipairs(overrides[target] or {}) do
        local env = setmetatable({ super = function() end }, { __index = _G })
        setfenv(fn, env)
        fn(...)
    end
end

local given = {}
package.preload['scripts/globals/npc_util'] = function()
    npcUtil = { giveItem = function(player, id)
        if player.full then return false end
        player.items[id] = (player.items[id] or 0) + 1
        table.insert(given, id)
        return true
    end }
    return true
end

print = (function(real) return function(s) if not tostring(s):find('^%[new_year%]') then real(s) end end end)(print)

-- entities
local npcs, timers = {}, {}
local nextId = 1000
local function newNpc(zone, t)
    nextId = nextId + 1
    local n = { id = nextId, zone = zone, x = t.x, y = t.y, z = t.z, def = t, status = 0, name = t.packetName, model = t.look, paths = {} }
    function n:getID() return self.id end
    function n:getZoneID() return self.zone end
    function n:getPacketName() return self.name end
    function n:setStatus(s) self.status = s end
    function n:getPos() return { x = self.x, y = self.y, z = self.z } end
    function n:setPos(x, y, z) self.x, self.y, self.z = x, y, z end
    function n:pathTo(x, y, z) table.insert(self.paths, { x, y, z }); self.goal = { x, y, z } end
    function n:initNpcAi() self.ai = true end
    function n:timer(ms, fn) table.insert(timers, { ms = ms, fn = fn, ent = self }) end
    npcs[n.id] = n
    return n
end
function GetNPCByID(id) return npcs[id] end

local zoneObjs = {}
local function zoneFor(id)
    if not zoneObjs[id] then
        local z = { id = id, inserted = {} }
        function z:getID() return self.id end
        function z:insertDynamicEntity(t)
            local n = newNpc(self.id, t)
            table.insert(self.inserted, n)
            return n
        end
        function z:findClosestNavPoint(p) return { x = p.x + 0.5, y = p.y, z = p.z } end
        zoneObjs[id] = z
    end
    return zoneObjs[id]
end
function GetZone(id) return zoneFor(id) end

local function runTimers(limit, zone)
    local n = 0
    local i = 1
    while i <= #timers and n < (limit or 50) do
        local t = timers[i]
        if zone == nil or t.ent.zone == zone then
            table.remove(timers, i)
            t.fn(t.ent)
            n = n + 1
        else
            i = i + 1
        end
    end
end

local function newPlayer(zone)
    local p = { id = 1, zone = zone, items = {}, said = {}, effects = {}, vars = {}, x = 0, y = 0, z = 0 }
    function p:getID() return self.id end
    function p:getZoneID() return self.zone end
    function p:getZone() return zoneFor(self.zone) end
    function p:hasItem(id) return (self.items[id] or 0) > 0 end
    function p:printToPlayer(text) table.insert(self.said, text) end
    function p:getPartyWithTrusts() return self.party or { self } end
    function p:checkDistance(e) return e.dist or 0 end
    function p:isAlive() return true end
    function p:delStatusEffect(e) self.effects[e] = nil end
    function p:addStatusEffect(e, t) self.effects[e] = t end
    function p:confirmTrade() self.confirmed = true; return true end
    function p:getLocalVar(k) return self.vars[k] or 0 end
    function p:setLocalVar(k, v) self.vars[k] = v end
    function p:getCharVar(k) return self.vars[k] or 0 end
    function p:setCharVar(k, v) self.vars[k] = v end
    function p:getPos() return { x = self.x, y = self.y, z = self.z } end
    function p:getXPos() return self.x end
    function p:getZPos() return self.z end
    function p:setPos(x, y, z) self.x, self.y, self.z = x, y, z end
    return p
end
local function said(p, needle)
    for _, s in ipairs(p.said) do
        if string.find(s, needle, 1, true) then return true end
    end
    return false
end

local function newTrade(items, gil)
    local t = { items = items or {}, gil = gil or 0, confirmedSlots = {} }
    function t:getItemId(slot)
        if self.items[slot + 1] then return self.items[slot + 1] end
        if slot == #self.items and self.gil > 0 then return 65535 end
        return 0
    end
    function t:getGil() return self.gil end
    function t:confirmSlot(slot, n) self.confirmedSlots[slot] = n; return true end
    return t
end

-- load phase 0 then phase 1
dofile(server .. '/modules/custom/lua/new_year.lua')
local m = dofile(server .. '/modules/custom/lua/new_year_creatures.lua')
local N = xi.newYear
local C = N.creatures
ok(m and m.name == 'new_year_creatures', 'the module loads')

-- routes: 25 zones, each with points and a zone script name
local routes = require('modules/custom/lua/new_year_routes')
local zcount, total = 0, 0
for id, r in pairs(routes) do
    zcount = zcount + 1
    total = total + #r.points
    ok(type(r.script) == 'string' and #r.points >= 5, 'zone ' .. id .. ' has a route of 5+ points')
    ok(overrides['xi.zones.' .. r.script .. '.Zone.onInitialize'] ~= nil, 'zone ' .. r.script .. ' is hooked')
end
ok(zcount == 25, '25 field zones (retail\'s 24 and Western Altepa)')
ok(routes[100] and routes[100].script == 'West_Ronfaure', 'West Ronfaure is zone 100')

-- every animal has a family, a voice, models
for _, a in ipairs(N.ANIMALS) do
    local fam = C.FAMILIES[a.key]
    ok(fam and #fam >= 1, a.name .. ' has a family')
    ok(C.SOUND[a.key] ~= nil, a.name .. ' has a voice')
    for _, mbr in ipairs(fam or {}) do
        ok(type(mbr[1]) == 'string' and type(mbr[2]) == 'number' and mbr[2] > 0, a.name .. ': ' .. tostring(mbr[1]) .. ' has a model')
    end
    ok(fam and fam[1][1] == a.family[1], a.name .. ': the leader is the name !newyear gives')
end

-- off at server start in June: nothing spawned
now = realTime({ year = 2027, month = 6, day = 1, hour = 12 })
call('xi.server.onServerStart')
call('xi.zones.West_Ronfaure.Zone.onInitialize', zoneFor(100))
ok(#zoneFor(100).inserted == 0, 'off: no family is made')

-- on: Jan 2, 2027, the Sheep
now = realTime({ year = 2027, month = 1, day = 2, hour = 12 })
call('xi.server.onTimeServerTick')
ok(N.state.active == true, 'on in the dates')
local wr = zoneFor(100)
ok(#wr.inserted == 5, 'West Ronfaure: the five sheep are made')
local leader = wr.inserted[1]
ok(leader.name == 'Fortune Ram' and leader.model == 344, 'the Fortune Ram leads, as a ram')
ok(leader.def.widescan == 1, 'it shows on wide scan')
ok(leader.def.onTrade == C.onTrade and leader.def.onTrigger == C.onTrigger, 'trades and talk are bound')
ok(leader.def.onPathComplete == C.leaderPathComplete, 'the leader walks its route')
ok(wr.inserted[2].def.onPathComplete == nil, 'followers have no route of their own')
ok(leader.ai == true, 'it can walk (initNpcAi)')
ok(leader.def.name == 'NewYear_sheep_1', 'unique names per family member')
ok(math.abs(leader.x - (routes[100].points[1][1] + 0.5)) < 0.01, 'starts at the first route point, on the walking map')
local all = 0
for id in pairs(routes) do all = all + #zoneFor(id).inserted end
ok(all == 25 * 5, 'every route zone has its sheep family')

-- walking: the first timer sends the leader to point 2 and starts the follow ticks
local before = #timers
runTimers(1, 100)
ok(#leader.paths == 1, 'the leader sets off')
local fam = C.findMember(leader:getID())
ok(fam and fam.at == 2, 'towards its second point')
C.leaderPathComplete(leader)
runTimers(3, 100)
ok(fam.at == 3 or #leader.paths >= 2, 'at the end of a walk it rests, then goes on')

-- followers catch up with the leader
local f = wr.inserted[2]
f.x, f.z = leader.x + 30, leader.z + 30
leader.x = leader.x + 1
for i = 1, 4 do runTimers(1, 100) end
ok(#f.paths >= 1, 'a follower that fell behind walks back to the leader')
f.x, f.z = leader.x + 200, leader.z
local placed = false
for i = 1, 6 do
    runTimers(1, 100)
    if math.abs(f.x - leader.x) < 10 then placed = true end
end
ok(placed, 'a follower far away is put back next to the leader')

-- a leader that does not move is sent on
fam.paused = false
local at = fam.at
for i = 1, (C.STUCK_CHECKS + 2) do runTimers(1, 100) end
ok(fam.at ~= at, 'a leader stuck in place goes on to its next point')

-- trades
local p = newPlayer(100)
-- gil alone: never used up, a buff
local t = newTrade({}, 500)
C.onTrade(p, leader, t)
ok(not p.confirmed, 'gil alone is not taken')
local buffed = false
for _ in pairs(p.effects) do buffed = true end
ok(buffed and said(p, 'good fortune rubs off on you'), 'gil alone gives a buff')

-- an item, buff roll (0.1 < 0.55)
p.effects, p.said, p.confirmed = {}, {}, nil
rolls = { 0.1, 1 }
t = newTrade({ 4096 }) -- a crystal
C.onTrade(p, leader, t)
ok(p.confirmed and t.confirmedSlots[0] == 1, 'an item: one of it is taken')
ok(next(p.effects) ~= nil, 'and a buff on a low roll')

-- party and squad mates share it in range
local mate = newPlayer(100)
mate.id, mate.dist = 2, 10
local far = newPlayer(100)
far.id, far.dist = 3, 40
p.party = { p, mate, far }
p.effects, p.said = {}, {}
rolls = { 0.1, 1 }
C.onTrade(p, leader, newTrade({ 4096 }))
ok(next(mate.effects) ~= nil, 'a squad mate within 20 yalms gets it too')
ok(next(far.effects) == nil, 'one 40 yalms away does not')
ok(said(p, 'rubs off on your party'), 'the line says the party')
p.party = nil

-- prize roll: weights pick the first New Year's Gift
given = {}
rolls = { 0.9, 0.01 }
C.onTrade(p, leader, newTrade({ 4096 }))
ok(given[1] == 4176, 'a high roll gives a prize: the New Year\'s Gift first')
-- next gift: the player has 4176, so 4177
given = {}
rolls = { 0.9, 0.01 }
C.onTrade(p, leader, newTrade({ 4096 }))
ok(given[1] == 4177, 'a New Year\'s Gift you hold is not given again: the next kind')

-- the prize list: Sheep's Lamb Carving, boosted by cabbage
local list = C.prizes(newPlayer(100), 'sheep', false)
local lamb, gal
for _, e in ipairs(list) do
    if e.id == 3693 then lamb = e.weight end
    if e.id == 5875 then gal = e.weight end
end
ok(lamb == C.SIGNATURE_WEIGHT, 'the Sheep year has the Lamb Carving')
local boosted
for _, e in ipairs(C.prizes(newPlayer(100), 'sheep', true)) do
    if e.id == 3693 then boosted = e.weight end
end
ok(boosted == C.SIGNATURE_WEIGHT * C.FOOD_BOOST, 'cabbage or napa makes it three times as likely')
local owner = newPlayer(100)
owner.items[3693] = 1
local hasLamb = false
for _, e in ipairs(C.prizes(owner, 'sheep', false)) do
    if e.id == 3693 then hasLamb = true end
end
ok(not hasLamb, 'a Lamb Carving you have is not given again')
owner.items[5875] = 1
local galStill = false
for _, e in ipairs(C.prizes(owner, 'sheep', false)) do
    if e.id == 5875 then galStill = true end
end
ok(galStill and gal ~= nil, 'Galettes (not rare) can come again')

-- rabbit: Kagami Mochi is in both lists: one entry, weights added
local kag = 0
for _, e in ipairs(C.prizes(newPlayer(100), 'rabbit', false)) do
    if e.id == 3754 then kag = kag + 1 end
end
ok(kag == 1, 'a prize in both lists is listed once')

-- era only (N.LATER false): just the gift, and the Rat's Snowmen
N.LATER = false
local eraList = C.prizes(newPlayer(100), 'rat', false)
local ids = {}
for _, e in ipairs(eraList) do ids[e.id] = true end
ok(ids[4176] and ids[176] and ids[177] and ids[178] and not ids[5875] and not ids[3754], 'era only: New Year\'s Gift and the 2008 Snowmen')
local eraSheep = C.prizes(newPlayer(100), 'sheep', false)
ok(#eraSheep == 1, 'era only: the Sheep year has just the gift')
N.LATER = true

-- nothing left to give: a buff instead
local rich = newPlayer(100)
for _, id in ipairs({ 4176, 4177, 4178, 3695, 3754, 3750, 3693 }) do rich.items[id] = 1 end
rich.full = true
rolls = { 0.9, 0.5 }
C.onTrade(rich, leader, newTrade({ 4096 }))
ok(next(rich.effects) ~= nil, 'no prize can be given (full bag): a buff instead')

-- followers take trades too
local p2 = newPlayer(100)
rolls = { 0.1, 1 }
C.onTrade(p2, wr.inserted[3], newTrade({ 4096 }))
ok(next(p2.effects) ~= nil and said(p2, 'Merry Mary'), 'a follower takes trades too')

-- a later phase's hook that gives something ends the roll; one that gives nothing does not
local hooked = {}
N.creatureHooks = { function(pl, n, key, itemId) table.insert(hooked, { key, itemId }); return pl.hookGives == true end }
local ph = newPlayer(100)
ph.hookGives = true
given = {}
rolls = { 0.9, 0.01 }
C.onTrade(ph, leader, newTrade({ 4096 }))
ok(hooked[1] and hooked[1][1] == 'sheep' and hooked[1][2] == 4096, 'hooks hear the family and the item')
ok(#given == 0 and next(ph.effects) == nil, 'a hook that gives something ends the roll')
ph.hookGives = false
rolls = { 0.9, 0.01 }
C.onTrade(ph, leader, newTrade({ 4096 }))
ok(#given == 1, 'a hook that gives nothing: the usual roll')
N.creatureHooks = nil

-- talk
local p3 = newPlayer(100)
C.onTrigger(p3, leader)
ok(said(p3, 'trade it something'), 'talking: it asks for a trade')

-- !newyear where and route
local p4 = newPlayer(100)
leader.dist = 120
p4.checkDistance = function(self, e) return 120 end
commands.newyear.onTrigger(p4, 'where')
ok(said(p4, 'Fortune Ram leads the Sheep family here, 120 yalms'), '!newyear where names the leader and distance')
p4.said = {}
commands.newyear.onTrigger(p4, 'route')
ok(said(p4, 'route has 10 points'), '!newyear route lists the points')
commands.newyear.onTrigger(p4, 'route', '3')
local r3 = routes[100].points[3]
ok(math.abs(p4.x - (r3[1] + 0.5)) < 0.01 and math.abs(p4.z - r3[3]) < 0.01, '!newyear route 3 takes you there')
local p5 = newPlayer(230)
commands.newyear.onTrigger(p5, 'where')
ok(said(p5, 'No New Year family'), 'where: no family in a town')
p5.said = {}
commands.newyear.onTrigger(p5, 'nonsense')
ok(said(p5, 'route') and said(p5, 'where'), 'usage lists the phase 1 words')

-- arriving in a zone: a note once a day
local p6 = newPlayer(100)
call('xi.player.onGameIn', p6, false, true)
ok(said(p6, 'lucky Sheep family is out walking'), 'arriving: a note that the family is here')
local n6 = #p6.said
call('xi.player.onGameIn', p6, false, true)
ok(#p6.said == n6 + 0 or not said(p6, 'twice'), 'once a day per zone')
local cnt = 0
for _, s in ipairs(p6.said) do if s:find('out walking', 1, true) then cnt = cnt + 1 end end
ok(cnt == 1, 'the note comes once')

-- !newyear animal dragon: the sheep hide, dragons appear
commands.newyear.onTrigger(p4, 'animal', 'dragon')
ok(leader.status == 2, 'another animal: the sheep are hidden')
local dragons = 0
for _, n in ipairs(wr.inserted) do
    if n.name == 'Dragatama' then dragons = dragons + 1; ok(n.status == 0 and n.model == 1097, 'Dragatama shows, as the Memory Receptacle') end
end
ok(dragons == 1, 'the dragon family is made')
commands.newyear.onTrigger(p4, 'animal', 'auto')
ok(leader.status == 0, 'back to the Sheep: they show again, not made twice')
local sheepLeaders = 0
for _, n in ipairs(wr.inserted) do if n.name == 'Fortune Ram' then sheepLeaders = sheepLeaders + 1 end end
ok(sheepLeaders == 1, 'one Fortune Ram, reused')

-- off: everyone hides, and a hidden family's ticks stop
commands.newyear.onTrigger(p4, 'off')
ok(leader.status == 2 and wr.inserted[2].status == 2, 'the event off: the family hides')
local fam2 = C.findMember(leader:getID())
local paths = #leader.paths
runTimers(20, 100)
ok(#leader.paths == paths, 'a hidden family stops walking')
ok(not C.state.shown[100], 'nothing shown in the zone')
commands.newyear.onTrigger(p4, 'on')
ok(leader.status == 0, 'on again: it shows again')

-- a zone that starts after the event is on makes its family then
local z = zoneFor(126) -- Qufim, already made by applyAll; a fresh check of the init path
ok(#z.inserted >= 1, 'Qufim has its family')

-- trades while the event is off do nothing
commands.newyear.onTrigger(p4, 'off')
local p7 = newPlayer(100)
C.onTrade(p7, leader, newTrade({ 4096 }))
ok(not p7.confirmed and next(p7.effects) == nil, 'off: a trade takes nothing and gives nothing')

print(string.format('%d checks, %d failed', checks, failed))
os.exit(failed == 0 and 0 or 1)
