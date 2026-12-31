-- Stand-in test for modules/custom/lua/new_year_cards.lua (phase 3: the Tenshodo card hunt)
-- (run from a scratch copy of the server dir: luajit test_new_year_cards.lua <server dir>)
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

local clock = 1000000
os.time = function(t) if t then return 0 end return clock end

local rolls = {}
math.random = function(a, b)
    local r = table.remove(rolls, 1)
    if a == nil then return r or 0.99 end
    if r ~= nil then return math.max(a, math.min(b or a, r)) end
    return a
end

xi = {
    msg = { channel = { NS_SAY = 13, SYSTEM_3 = 29 } },
    module = {},
    server = { onServerStart = function() end },
    status = { NORMAL = 0, DISAPPEAR = 2 },
    objType = { NPC = 2 },
    effect = { BIND = 11 },
    pathflag = { RUN = 1 },
}
local listeners = {}
xi.newYear = { state = { active = true }, onChange = function(fn) table.insert(listeners, fn) end }

local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function(self, t, fn) overrides[t] = fn end } end
    return true
end
xi.module.registerCommand = function() end
local function call(target, ...)
    local fn = overrides[target]
    setfenv(fn, setmetatable({ super = function() end }, { __index = _G }))
    return fn(...)
end

package.preload['scripts/globals/npc_util'] = function()
    npcUtil = { giveItem = function(player, items)
        if player.full then return false end
        local list = type(items) == 'number' and { items } or items
        for _, it in ipairs(list) do
            local id = type(it) == 'table' and it[1] or it
            player.inv[id] = (player.inv[id] or 0) + 1
        end
        return true
    end }
    return true
end

local handedOn = {}
InteractionGlobal = { onTrigger = function(player, npc) table.insert(handedOn, npc:getID()); return 0 end }

-- entities
local npcs, timers = {}, {}
local function makeNpc(id, zone)
    local n = { id = id, zone = zone, x = 0, y = 0, z = 0, status = 3, paths = {} }
    function n:getID() return self.id end
    function n:getZoneID() return self.zone end
    function n:setPos(x, y, z) self.x, self.y, self.z = x, y, z end
    function n:getPos() return { x = self.x, y = self.y, z = self.z } end
    function n:setStatus(s) self.status = s end
    function n:setModelId(mid) self.model = mid end
    function n:initNpcAi() self.ai = true end
    function n:pathTo(x, y, z, f) table.insert(self.paths, { x, y, z, f }); self.goal = { x, y, z } end
    function n:timer(ms, fn) table.insert(timers, { fn = fn, ent = self }) end
    function n:checkDistance(o) return math.sqrt((self.x - o.x) ^ 2 + (self.z - o.z) ^ 2) end
    npcs[id] = n
    return n
end
local bit = require('bit')
function GetNPCByID(id)
    if not npcs[id] then makeNpc(id, bit.band(bit.rshift(id, 12), 511)) end
    return npcs[id]
end

local zonePlayers = {}
local zones = {}
function GetZone(id)
    if not zones[id] then
        local z = { id = id, inserted = {} }
        function z:getPlayers() return zonePlayers[id] or {} end
        function z:insertDynamicEntity(t)
            local n = makeNpc(90000 + id, id)
            n.def = t
            n.x, n.y, n.z = t.x, t.y, t.z
            table.insert(self.inserted, n)
            return n
        end
        zones[id] = z
    end
    return zones[id]
end

local function runTimers(limit)
    local n = 0
    while #timers > 0 and n < (limit or 50) do
        local t = table.remove(timers, 1)
        t.fn(t.ent)
        n = n + 1
    end
end

local function newPlayer(zone)
    local p = { id = 1, zone = zone, inv = {}, said = {}, effects = {}, x = 0, y = 0, z = 0 }
    function p:getID() return self.id end
    function p:getZoneID() return self.zone end
    function p:hasItem(id) return (self.inv[id] or 0) > 0 end
    function p:printToPlayer(text, ch, who) table.insert(self.said, (who and (who .. ': ') or '') .. text) end
    function p:getPartyWithTrusts() return self.party or { self } end
    function p:checkDistance(o) return o.dist or math.sqrt((self.x - (o.x or 0)) ^ 2 + (self.z - (o.z or 0)) ^ 2) end
    function p:addStatusEffect(e, t) self.effects[e] = t end
    function p:confirmTrade() self.confirmed = true; return true end
    function p:setPos(x, y, z) self.x, self.y, self.z = x, y, z end
    function p:getXPos() return self.x end
    function p:getZPos() return self.z end
    return p
end
local function said(p, needle)
    for _, s in ipairs(p.said) do if s:find(needle, 1, true) then return true end end
    return false
end
local function newTrade(ids)
    local t = { items = {}, confirmed = {} }
    for _, id in ipairs(ids) do t.items[id] = (t.items[id] or 0) + 1 end
    function t:getItemQty(id) return self.items[id] or 0 end
    function t:getSlotCount() local n = 0 for _, q in pairs(self.items) do n = n + q end return n end
    function t:getGil() return 0 end
    function t:confirmItem(id, n) self.confirmed[id] = n; return true end
    return t
end

local m = dofile(server .. '/modules/custom/lua/new_year_cards.lua')
local K = xi.newYear.cards
local DATA = require('modules/custom/lua/new_year_cards_data')
ok(m and m.name == 'new_year_cards', 'the module loads')

-- the data: 12 zones, 24 soils with 24 spots, riders
local zc = 0
for id, d in pairs(DATA) do
    zc = zc + 1
    ok(#d.soils == 24 and #d.spots == 24, d.script .. ': 24 soils and 24 spots')
    ok(#d.riders >= 2, d.script .. ': Goblin Riders')
    for _, sid in ipairs(d.soils) do
        ok(bit.band(bit.rshift(sid, 12), 511) == id, d.script .. ': soil ' .. sid .. ' belongs to the zone')
    end
end
ok(zc == 12, 'the 12 card-hunt zones of 2005')

call('xi.server.onServerStart')
ok(InteractionGlobal.newYearCardsWrapped, 'clicks are wrapped at server start')

-- on: soils placed and shown, riders shown with the right model, moogles made
listeners[1](true)
local wr = DATA[100]
local s1 = GetNPCByID(wr.soils[1])
ok(s1.status == 0 and s1.x == wr.spots[1][1], 'a soil is shown on its spot')
local r1 = GetNPCByID(wr.riders[1])
ok(r1.status == 0 and r1.model == 1249 and r1.ai, 'a Goblin Rider shows, on its chocobo, and can walk')
for zoneId, nation in pairs(K.NATION) do
    local z = GetZone(zoneId)
    ok(#z.inserted == 1 and z.inserted[1].def.packetName == 'Moogle' and z.inserted[1].status == 0, 'a card moogle in zone ' .. zoneId)
end

-- digging: a card
local p = newPlayer(100)
rolls = { 0.9, 0.9, 1 } -- no worm, no Ebisu, first common (Bishamon)
InteractionGlobal.onTrigger(p, s1)
ok(p.inv[1750] == 1, 'a soil gives a card (Bishamon)')
ok(s1.status == 2 and not K.state.soils[s1.id].up, 'and is dug')
local before = 0
for _ in pairs(p.inv) do before = before + 1 end
InteractionGlobal.onTrigger(p, s1)
local after = 0
for _ in pairs(p.inv) do after = after + 1 end
ok(after == before, 'a dug soil gives nothing')

-- the worm
local s2 = GetNPCByID(wr.soils[2])
rolls = { 0.1 }
InteractionGlobal.onTrigger(p, s2)
ok(p.effects[11] and p.effects[11].duration == 10 and said(p, 'Wayward Worm'), 'a Wayward Worm binds you')

-- a card you have: left in the ground
local s3 = GetNPCByID(wr.soils[3])
p.said = {}
rolls = { 0.9, 0.9, 1 }
InteractionGlobal.onTrigger(p, s3)
ok(p.inv[1750] == 1 and said(p, 'you already carry one'), 'a card you already have is left behind')

-- Ebisu
local s4 = GetNPCByID(wr.soils[4])
rolls = { 0.9, 0.01 }
InteractionGlobal.onTrigger(p, s4)
ok(p.inv[1749] == 1, 'sometimes the rare Ebisu')

-- the party: five others in range give a second card
local q = newPlayer(100)
local mates = {}
for i = 1, 5 do mates[i] = { getID = function() return 100 + i end, dist = 10 } end
q.party = { q, mates[1], mates[2], mates[3], mates[4], mates[5] }
ok(K.partyNear(q) == 6, 'squad mates in range count')
mates[5].dist = 40
ok(K.partyNear(q) == 5, 'one far away does not')
mates[5].dist = 10
local s5 = GetNPCByID(wr.soils[5])
rolls = { 0.9, 0.9, 1, 0.4, 0.9, 2 } -- first Bishamon, extra roll 0.4 < 0.5, second Benten
InteractionGlobal.onTrigger(q, s5)
ok(q.inv[1750] == 1 and q.inv[1752] == 1 and said(q, 'another card'), 'a full party finds a second card')
local solo = newPlayer(100)
local s6 = GetNPCByID(wr.soils[6])
rolls = { 0.9, 0.9, 1, 0.01, 0.9, 2 }
InteractionGlobal.onTrigger(solo, s6)
ok(solo.inv[1752] == nil, 'alone: no second card')

-- goblins: a rider runs to a soil and digs it
local zoneId = 100
local rider = GetNPCByID(wr.riders[1])
timers = {}
rolls = { 7 }
K.riderTick(rider, K.state.gen)
local target = K.state.riders[rider.id].target
ok(target ~= nil and #rider.paths >= 1 and rider.paths[#rider.paths][4] == 1, 'a rider runs to a soil')
local soil = GetNPCByID(target)
rider.x, rider.z = soil.x + 1, soil.z
local watcher = newPlayer(100)
watcher.x, watcher.z = soil.x + 10, soil.z
zonePlayers[100] = { watcher }
runTimers(1)
ok(not K.state.soils[target].up and soil.status == 2, 'it digs the soil first')
ok(said(watcher, 'Goblin Rider gets to the Overturned Soil first'), 'players nearby see it')

-- a stuck rider gives up on its soil
runTimers(1)
local t2 = K.state.riders[rider.id].target
for i = 1, K.STUCK_TICKS + 1 do runTimers(1) end
ok(K.state.riders[rider.id].target ~= t2 or K.state.riders[rider.id].target == nil, 'a stuck rider picks another soil')

-- dug soils come back
clock = clock + K.RESPAWN_S + 1
K.respawnSoils(100)
ok(K.state.soils[s1.id].up and s1.status == 0, 'a dug soil comes back after a while')

-- the card moogle
local sandMoogle = GetZone(231).inserted[1]
local c = newPlayer(231)
sandMoogle.def.onTrigger(c, sandMoogle)
ok(said(c, 'Bishamon, Benten and Daikoku for a stove'), 'the moogle explains the sets')
c.inv = { [1750] = 1, [1752] = 1, [1753] = 1 }
local tr = newTrade({ 1750, 1752, 1753 })
sandMoogle.def.onTrade(c, sandMoogle, tr)
ok(c.confirmed and c.inv[365] == 1, 'Bishamon, Benten, Daikoku: San d\'Oria\'s stove')
c.confirmed = false
sandMoogle.def.onTrade(c, sandMoogle, newTrade({ 1755, 1751, 1754 }))
ok(c.inv[15297] == 1, 'Fukurokuju, Hotei, Jurojin: the Rabbit Belt')
c.confirmed = false
sandMoogle.def.onTrade(c, sandMoogle, newTrade({ 1750, 1752, 1753, 1755, 1751, 1754, 1749 }))
ok(c.inv[13179] == 1, 'all seven: the Kingdom Stables Collar')
c.confirmed = false
sandMoogle.def.onTrade(c, sandMoogle, newTrade({ 1750, 1752, 1753 }))
ok(not c.confirmed and said(c, 'already have that one'), 'a prize you have: cards kept')
sandMoogle.def.onTrade(c, sandMoogle, newTrade({ 1750, 1752 }))
ok(not c.confirmed and said(c, 'not a set'), 'not a set: nothing taken')
sandMoogle.def.onTrade(c, sandMoogle, newTrade({ 1750, 1752, 1753, 4096 }))
ok(not c.confirmed, 'a set plus something else: nothing taken')
local bastMoogle = GetZone(234).inserted[1]
local b = newPlayer(234)
bastMoogle.def.onTrade(b, bastMoogle, newTrade({ 1750, 1752, 1753 }))
ok(b.inv[366] == 1, 'Bastok Mines: the Kanonenofen')
local windMoogle = GetZone(238).inserted[1]
local w = newPlayer(238)
windMoogle.def.onTrade(w, windMoogle, newTrade({ 1755, 1751, 1754 }))
ok(w.inv[15299] == 1, 'Windurst Waters: the Mandragora Belt')

-- with phase 4 loaded, talking opens its stall menu first
local towns = {}
xi.newYear.towns = { moogleMenu = function(pl, n, cardsTalk) table.insert(towns, cardsTalk) end }
sandMoogle.def.onTrigger(c, sandMoogle)
ok(#towns == 1 and towns[1] == K.moogleTrigger, 'with phase 4: the stall menu, with the card talk behind it')
xi.newYear.towns = nil

-- !newyear soil
local g = newPlayer(100)
xi.newYear.extraCommands.soil(g)
ok(said(g, '24 soil spots here'), '!newyear soil lists the spots')
xi.newYear.extraCommands.soil(g, '5')
ok(g.x == wr.spots[5][1] and g.z == wr.spots[5][3], '!newyear soil 5 takes you there')
local town = newPlayer(231)
xi.newYear.extraCommands.soil(town)
ok(said(town, 'no card hunt'), 'no card hunt in a town')

-- other NPCs are untouched; off: everything hides and clicks pass through
handedOn = {}
InteractionGlobal.onTrigger(p, GetNPCByID(17187518))
ok(handedOn[1] == 17187518, 'other NPCs: handed on')
listeners[1](false)
xi.newYear.state.active = false
ok(s1.status == 2 and rider.status == 2 and sandMoogle.status == 2, 'off: soils, riders and moogles hide')
handedOn = {}
InteractionGlobal.onTrigger(p, s1)
ok(handedOn[1] == s1.id, 'off: soil clicks pass through')
timers = {}
K.riderTick(rider, K.state.gen - 1)
ok(#timers == 0, 'an old rider loop stops')

print(string.format('%d checks, %d failed', checks, failed))
os.exit(failed == 0 and 0 or 1)
