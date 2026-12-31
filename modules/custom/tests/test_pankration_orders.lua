-- (2026-12-12) Pankration phase 3 (modules/pankration/lua/pankration_orders.lua): the speaking tubes' 9 orders,
-- discipline and the obey chance, temperament and aggressiveness steering the monsters' TP moves and stance, the
-- training a match leaves on the reflector, and the !pitreset service at Zandjarl. The real module files are loaded
-- with stand-ins for the module system and the game (the same stand-ins as test_pankration_match.lua).
--   luajit test_pankration_orders.lua <server root>
local SERVER = assert(arg[1], 'usage: test_pankration_orders.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local COLOSSEUM, WHITEGATE = 71, 50
local OFFICIAL = 2500
local PLAYER_SIDE, MOB_SIDE = 1, 0

xi = {
    item = { SOUL_PLATE = 2477, SOUL_REFLECTOR = 2478, OFFICIAL_SOUL_REFLECTOR = OFFICIAL, ICE_CRYSTAL = 4097 },
    zone = { THE_COLOSSEUM = COLOSSEUM },
    msg = { channel = { SAY = 0, SYSTEM_3 = 29 } },
    mobMod = { SKILL_LIST = 1, NO_DROPS = 2, NO_AGGRO = 3, NO_LINK = 4, ADD_EFFECT = 45 },
    roamFlag = { SCRIPTED = 512 },
    allegiance = { MOB = MOB_SIDE, PLAYER = PLAYER_SIDE },
    action = { category = { NONE = 0, MAGIC_CASTING = 30, MOBABILITY_USING = 34 } },
    mod = { ATTP = 62, DEFP = 63 },
    module = {},
}
dofile(SERVER .. '/scripts/enum/pankration.lua')
dofile(SERVER .. '/scripts/data/pankration.lua')
xi.pankration.prohibitedFamilies = {}
zones = { [COLOSSEUM] = { text = { ITEM_OBTAINED = 6395 } } }

local nextRandom = {}
math.randomInt = function(lo, hi) local v = table.remove(nextRandom, 1) or lo; assert(v >= lo and v <= hi, 'random out of range'); return v end

local overrides, commands = {}, {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function(self, target, fn) overrides[target] = fn end } end
    xi.module.registerCommand = function(name, command) commands[name] = command end
    return true
end

-- The folder's files, in the order the module loader reads them.
for _, file in ipairs({ 'pankration_bots', 'pankration_data', 'pankration_door', 'pankration_exhibition', 'pankration_ladder', 'pankration_match', 'pankration_orders', 'pankration_pools', 'pankration_reflectors', 'pankration_skills', 'pankration_zandjarl' }) do
    if file ~= 'pankration_door' then
        dofile(string.format('%s/modules/pankration/lua/%s.lua', SERVER, file))
    end
end
xi.pankration.JETTON_LIMIT = 100000000
-- The Pit ladders (pankration_ladder.lua) keep their ranks in server variables.
local ladderVars = {}
GetServerVariable = GetServerVariable or function(name) return ladderVars[name] or 0 end
SetServerVariable = SetServerVariable or function(name, value) ladderVars[name] = value end

local function call(target, ...)
    local fn = assert(overrides[target], 'no override for ' .. target)
    setfenv(fn, setmetatable({ super = function() end }, { __index = _G }))
    return fn(...)
end

-- The game: Pit monster slots, players, time
local now = 1000000
os.time = function() return now end

local mobs, slotList = {}, {}
local function newMob(id)
    local mob = { id = id, spawned = false, alive = false, hpp = 100, listeners = {}, timers = {}, mods = {}, enmity = {} }
    mob.getID = function(self) return self.id end
    mob.isSpawned = function(self) return self.spawned end
    mob.isAlive = function(self) return self.alive end
    mob.getHPP = function(self) return self.hpp end
    mob.setModelId = function(self, v) self.model = v end
    mob.setModelSize = function(self, v) self.size = v end
    mob.setHitboxSize = function(self, v) self.hitbox = v end
    mob.setMobMod = function(self, k, v) self.mods[k] = v end
    mob.setRoamFlags = function(self, v) self.roam = v end
    mob.renameEntity = function(self, v) self.name = v end
    mob.setSpawn = function(self, x, y, z, r) self.spawnAt = { x, y, z, r } end
    mob.spawn = function(self) self.spawned = true; self.alive = true; self.hpp = 100 end
    mob.setAllegiance = function(self, v) self.side = v end
    mob.setMobLevel = function(self, v) self.level = v end
    mob.setDelay = function(self, v) self.delay = v end
    mob.removeListener = function(self, name) self.listeners[name] = nil end
    mob.addListener = function(self, kind, name, fn) self.listeners[name] = fn end
    mob.addEnmity = function(self, target) self.enmity[target.id] = true end
    mob.timer = function(self, ms, fn) table.insert(self.timers, { ms = ms, fn = fn }) end
    mob.setMobAbilityEnabled = function(self, v) self.abilities = v end
    mob.addMod = function(self, k, v) self.stats = self.stats or {}; self.stats[k] = (self.stats[k] or 0) + v end
    mob.delMod = function(self, k, v) self.stats = self.stats or {}; self.stats[k] = (self.stats[k] or 0) - v end
    mob.die = function(self) self.alive = false; self.spawned = false; self.hpp = 0; local fn = self.listeners.PANKRATION_DEATH; if fn then fn(self) end end
    return mob
end

local function resetSlots(count)
    mobs, slotList = {}, {}
    for i = 1, count do
        local mob = newMob(17068032 + i)
        mobs[mob.id] = mob
        table.insert(slotList, mob)
    end
end

GetMobByID = function(id) return mobs[id] end

-- The newest timer of this length on a monster (the monsters also think every second, phase 3).
local function timerOf(mob, ms)
    for i = #mob.timers, 1, -1 do
        if mob.timers[i].ms == ms then
            return mob.timers[i]
        end
    end
    return nil
end
DespawnMob = function(id) mobs[id].spawned = false; mobs[id].alive = false end
DisallowRespawn = function() end

local online = {}
GetPlayerByID = function(id) return online[id] end

local zone = {
    queryEntitiesByName = function(_, name) return name == 'Pit_Monster' and slotList or {} end,
    findClosestNavPoint = function() return nil end,
}

local function newItem(id, data)
    local item = { id = id, data = data or {} }
    item.getExData = function(self) return self.data end
    item.setExData = function(self, t) for k, v in pairs(t) do self.data[k] = v end end
    return item
end

local function newPlayer(data, id)
    local p = { id = id or 7, lines = {}, said = {}, items = {}, vars = {}, expiry = {}, jettons = 0, zoneId = COLOSSEUM }
    if data then
        table.insert(p.items, newItem(OFFICIAL, data))
    end
    p.getID = function(self) return self.id end
    p.printToPlayer = function(self, text, channel, name)
        if name then table.insert(self.said, text) else table.insert(self.lines, text) end
    end
    p.findItem = function(self, itemId) for _, i in ipairs(self.items) do if i.id == itemId then return i end end return nil end
    p.getCharVar = function(self, k) return self.vars[k] or 0 end
    p.setCharVar = function(self, k, v, expires) self.vars[k] = (v ~= 0) and v or nil; self.expiry[k] = expires end
    p.getCurrency = function(self) return self.jettons end
    p.addCurrency = function(self, kind, n) assert(kind == 'jetton'); self.jettons = self.jettons + n end
    p.getZone = function() return zone end
    p.getZoneID = function(self) return self.zoneId end
    p.setPos = function(self, x, y, z, r) self.pos = { x, y, z, r } end
    p.startEvent = function(self, csid, params) self.event = { csid, params } end
    online[p.id] = p
    return p
end

local function newTrade(itemIds)
    return {
        getItemCount = function() return #itemIds end,
        hasItemQty = function(_, id, qty) local n = 0; for _, e in ipairs(itemIds) do if e == id then n = n + 1 end end; return n == qty end,
    }
end

local npc = { getPacketName = function() return 'Kaheema' end }
local KAHEEMA, KANAWAWA = 'xi.zones.The_Colosseum.npcs.Kaheema', 'xi.zones.The_Colosseum.npcs.Kanawawa'
local VARS = xi.pankration.vars
local R = xi.pankration.result

local function monster(level, exp)
    return { poolId = 18, nameFirst = 3, nameLast = 4, level = level, exp = exp or 0, discipline = 0, temperament = 2, aggressiveness = 2, feralSkills = {} }
end

-- More of the game for phase 3: monsters' TP and moves, the speaking tube menu, Zandjarl, spending jettons.
local baseMob = newMob
newMob = function(id)
    local mob = baseMob(id)
    mob.tp, mob.action, mob.used = 0, 1, 0
    mob.getTP = function(self) return self.tp end
    mob.getCurrentAction = function(self) return self.action end
    mob.useMobAbility = function(self) self.used = self.used + 1 end
    return mob
end
resetSlots(4)

local zandjarl = { name = 'Zandjarl' }
zone.queryEntitiesByName = function(_, name)
    if name == 'Pit_Monster' then
        return slotList
    end
    return name == 'Zandjarl' and { zandjarl } or {}
end

local baseNewPlayer = newPlayer
newPlayer = function(data, id)
    local p = baseNewPlayer(data, id)
    p.distance = 2
    p.getName = function() return 'Hurami' end
    p.timer = function(self, ms, fn) fn(self) end
    p.customMenu = function(self, menu) self.menu = menu end
    p.checkDistance = function(self) return self.distance end
    p.delCurrency = function(self, kind, n) assert(kind == 'jetton'); self.jettons = self.jettons - n end
    return p
end

local TUBES = 'xi.zones.The_Colosseum.npcs.Speaking_Tubes'
local ORDERS = xi.pankration.orders

local function pick(p, label)
    for _, option in ipairs(p.menu.options) do
        if option[1] == label then
            local menu = p.menu
            p.menu = nil
            option[2](p)
            return menu
        end
    end
    error('no menu option ' .. label)
end

local function think(mob)
    timerOf(mob, xi.pankration.THINK_MS).fn(mob)
end

local function order(p, text, roll)
    now = now + xi.pankration.ORDER_SECONDS
    nextRandom = { roll }
    call(TUBES .. '.onTrigger', p, npc)
    for _, entry in ipairs(ORDERS) do
        if entry.text == text then
            if entry.own then
                pick(p, text)
            else
                pick(p, entry.lean .. ' orders')
                pick(p, text)
            end
        end
    end
end

local function startMatch(p, randoms)
    call(KAHEEMA .. '.onTrade', p, npc, newTrade({ OFFICIAL }))
    nextRandom = randoms
    call(KANAWAWA .. '.onTrigger', p, npc)
    local match = xi.pankration.matches[p.id]
    return match, mobs[match.allyId], mobs[match.foeId]
end

-----------------------------------
-- The numbers
-----------------------------------
local leanOf = xi.pankration.leanOf
check(leanOf(0, 0) == -1 and leanOf(15, 0) == 1 and math.abs(leanOf(8, 0) - 1 / 15) < 1e-9, 'raw 0 is fully tame, 15 fully wild, 8 just past the middle')
check(leanOf(15, 1) == 1 and leanOf(0, -1) == -1 and math.abs(leanOf(2, 1) - (1 - 5.5 / 7.5)) < 1e-9, 'an order pushes the lean, never past the ends')
check(xi.pankration.tpThreshold(1) == 1000 and xi.pankration.tpThreshold(-1) == 3000 and xi.pankration.tpThreshold(0) == 2000, 'wild at 1000 TP, tame at 3000')
check(xi.pankration.obeyChance(0) == 25 and xi.pankration.obeyChance(127) == 95 and xi.pankration.obeyChance(200) == 95, 'obeys 25% at no discipline, 95% at the most')
check(xi.pankration.obeyChance(64) > 25 and xi.pankration.obeyChance(64) < 95, 'and in between on the way up')
check(xi.pankration.trainedValue(8, 1) == 9 and xi.pankration.trainedValue(8, -0.5) == 7 and xi.pankration.trainedValue(8, 0.25) == 8, 'training moves a point per strong order, rounded')
check(xi.pankration.trainedValue(8, 5) == 10 and xi.pankration.trainedValue(8, -9) == 6, 'at most 2 points a match')
check(xi.pankration.trainedValue(1, -2) == 0 and xi.pankration.trainedValue(15, 2) == 15, 'and never off the scale')

local perLean, own = {}, 0
for _, entry in ipairs(ORDERS) do
    if entry.own then
        own = own + 1
    else
        perLean[entry.lean] = (perLean[entry.lean] or 0) + 1
    end
end
check(#ORDERS == 9 and own == 1 and perLean.Tame == 2 and perLean.Wild == 2 and perLean.Defensive == 2 and perLean.Aggressive == 2, '9 orders: two for each lean and "You\'re on your own!"')
check(ORDERS[#ORDERS].own, '"You\'re on your own!" comes last')

-----------------------------------
-- A match with orders
-----------------------------------
local p = newPlayer(monster(20, 0), 21)
call(TUBES .. '.onTrigger', p, npc)
check(p.menu == nil and p.lines[#p.lines]:find('during a match'), 'outside a match the tube only explains itself')

-- level +0, pool 1, names 1 and 1, temperament 15 (fully wild), aggressiveness 0 (fully defensive)
local match, ally, enemy = startMatch(p, { 0, 1, 1, 1, 15, 0 })
check(match.brains.ally.temperament == 2 and match.brains.foe.temperament == 15 and match.brains.foe.aggressiveness == 0, 'each monster fights with its own temperament')
check(ally.abilities == false and enemy.abilities == false, 'the core no longer picks when they use TP moves')
check(timerOf(ally, 1000) and timerOf(enemy, 1000), 'both monsters think every second')
check(p.lines[#p.lines]:find('speaking tube'), 'the start of the match points to the speaking tubes')

call(TUBES .. '.onTrigger', p, npc)
check(p.menu and #p.menu.options == 5 and p.menu.options[5][1] == 'You\'re on your own!', 'the tube offers the four leans and "You\'re on your own!"')
local leanMenu = pick(p, 'Tame orders') and p.menu
check(leanMenu and #leanMenu.options == 3 and leanMenu.options[1][1] == 'Think, and then think again!' and leanMenu.options[3][1] == 'Back', 'a lean lists its two orders and Back')
pick(p, 'Back')
check(p.menu and #p.menu.options == 5, 'Back returns to the leans')
p.menu = nil

order(p, 'Think, and then think again!', 1)
check(p.said[#p.said] == '"Think, and then think again!"' and p.lines[#p.lines]:find('heeds'), 'you call the order and your monster heeds it')
check(match.brains.ally.temperPush == -1 and match.training.temper == -1 and match.training.orders == 1, 'a strong tame order pushes it fully tame')

nextRandom = { 1 }
call(TUBES .. '.onTrigger', p, npc)
pick(p, 'Wild orders')
pick(p, 'Don\'t think, kill!')
check(p.lines[#p.lines]:find('still taking in') and match.brains.ally.temperPush == -1, 'orders less than 10 seconds apart are not passed on')

-- Tame: TP is kept to 3000, but spent at once to answer the opponent's move
ally.tp = 1500
think(ally)
check(ally.used == 0, 'a tame monster keeps 1500 TP')
enemy.action = xi.action.category.MOBABILITY_USING
think(ally)
check(ally.used == 1, 'and uses it when the opponent readies a move')
enemy.action = 1
think(ally); think(ally)
ally.tp = 3000
think(ally)
check(ally.used == 1, 'it rests three thoughts after a move')
think(ally)
check(ally.used == 2, 'and uses a full 3000 TP')

-- Wild: a strong wild order on a tame monster leaves it a little wild
order(p, 'Don\'t think, kill!', 25)
check(match.brains.ally.temperPush == 1 and match.training.temper == 0, 'the latest order on a lean replaces the last one')
ally.tp = 1800
think(ally); think(ally); think(ally)
think(ally)
check(ally.used == 3, 'now it uses 1800 TP without waiting')

-- The foe is fully wild: it goes at 1000 TP
enemy.tp = 1000
think(enemy)
check(enemy.used == 1, 'the fully wild computer monster uses its move at 1000 TP')

-- Low HP: anyone uses a ready move
ally.tp, ally.hpp = 1200, 20
think(ally); think(ally); think(ally)
think(ally)
check(ally.used == 4, 'at low HP the move goes at once')
ally.hpp = 100

-- Stance
check((enemy.stats or {})[xi.mod.ATTP] == -15 and enemy.stats[xi.mod.DEFP] == 15, 'a fully defensive monster gives up 15% attack for 15% defense')
order(p, 'Show no mercy!!!', 2)
think(ally)
local attack = math.floor(15 * leanOf(2, 1) + 0.5)
check(ally.stats[xi.mod.ATTP] == attack and ally.stats[xi.mod.DEFP] == -attack, 'an aggressive order raises attack and lowers defense')

-- Disobeying: with no discipline, a roll over 25 is ignored
order(p, 'Guard! Block! Parry! Hold!', 26)
check(p.lines[#p.lines]:find('ignores') and match.brains.ally.aggroPush == 1 and match.training.aggro == 1 and match.training.orders == 4, 'an ignored order changes nothing but still counts as given')
order(p, 'You\'re on your own!', 1)
check(match.brains.ally.temperPush == 0 and match.brains.ally.aggroPush == 0 and match.training.temper == 0, '"You\'re on your own!" drops the orders without training')
think(ally)
check(ally.stats[xi.mod.ATTP] == -11 and ally.stats[xi.mod.DEFP] == 11, 'the stance goes back to its own (somewhat defensive: -11% attack, +11% defense)')

-- The end: training goes on the reflector, the monsters are cleared
local before = #p.lines
enemy:die()
check(#p.lines == before + 2 and p.lines[before + 1]:find('gong') and p.lines[before + 2]:find('Your orders trained'), 'the gong, then what the match taught')
local data = p.items[1].data
check(data.discipline == 4 and data.temperament == 2 and data.aggressiveness == 3, 'discipline +4, temperament even, aggressiveness +1')
check(ally.stats[xi.mod.ATTP] == 0 and ally.stats[xi.mod.DEFP] == 0 and enemy.stats[xi.mod.ATTP] == 0 and ally.abilities and enemy.abilities, 'stances off and TP moves back to the core')
local loops = #ally.timers
think(ally)
check(#ally.timers == loops, 'a finished match stops the thinking')
call(KAHEEMA .. '.onTrigger', p, npc)

nextRandom = { 1 }
xi.pankration.giveOrder(p, ORDERS[1])
check(p.lines[#p.lines]:find('silent'), 'no orders after the match')

-- A match with no orders teaches nothing
match, ally, enemy = startMatch(p, { 0, 1, 1, 1, 7, 7 })
before = #p.lines
timerOf(ally, 180000).fn(ally)
check(#p.lines == before + 1 and p.items[1].data.discipline == 4, 'no orders, no training')
call(KAHEEMA .. '.onTrigger', p, npc)

-- At most two points a match, even after many orders
match, ally, enemy = startMatch(p, { 0, 1, 1, 1, 7, 7 })
match.training.discipline = 127
for _ = 1, 5 do
    order(p, 'Think, and then think again!', 95)
end
check(match.training.temper == -5, 'five strong tame orders obeyed at full discipline')
enemy:die()
check(p.items[1].data.temperament == 0 and p.items[1].data.discipline == 8, 'temperament moves 2 at most, and discipline keeps rising')
call(KAHEEMA .. '.onTrigger', p, npc)

-- Training with the reflector gone writes nothing
match, ally, enemy = startMatch(p, { 0, 1, 1, 1, 7, 7 })
order(p, 'Show no mercy!!!', 1)
local reflector = table.remove(p.items, 1)
before = #p.lines
enemy:die()
check(#p.lines == before + 1 and reflector.data.aggressiveness == 3, 'no reflector, no training')
table.insert(p.items, reflector)
call(KAHEEMA .. '.onTrigger', p, npc)

-----------------------------------
-- !pitreset at Zandjarl
-----------------------------------
local reset = commands.pitreset
reset.onTrigger(p, 'everything')
check(p.lines[#p.lines]:find('Usage') and p.lines[#p.lines]:find('500'), 'the usage names both services and the price')
p.distance = 20
reset.onTrigger(p, 'discipline')
check(p.lines[#p.lines]:find('Stand by Zandjarl') and p.items[1].data.discipline == 8, 'only by Zandjarl')
p.distance = 2
p.jettons = 499
reset.onTrigger(p, 'discipline')
check(p.lines[#p.lines]:find('costs 500') and p.items[1].data.discipline == 8 and p.jettons == 499, 'not without 500 jettons')
p.jettons = 1200
reset.onTrigger(p, 'Discipline')
check(p.items[1].data.discipline == 0 and p.jettons == 700, 'discipline back to the lowest for 500 jettons')
reset.onTrigger(p, 'temperament')
check(p.items[1].data.temperament == 7 and p.items[1].data.aggressiveness == 7 and p.jettons == 200, 'temperament and aggressiveness back to the middle')

match = startMatch(p, { 0, 1, 1, 1, 7, 7 })
reset.onTrigger(p, 'discipline')
check(p.lines[#p.lines]:find('Finish your match') and p.jettons == 200, 'not during a match')
enemy = mobs[match.foeId]
enemy:die()

local q = newPlayer(nil, 22)
q.jettons = 1000
reset.onTrigger(q, 'discipline')
check(q.lines[#q.lines]:find('Bring the official') and q.jettons == 1000, 'not without the reflector')

-- The probe comes first at a speaking tube too
commands.pitevent.onTrigger(p, '4321', '0')
call(TUBES .. '.onTrigger', p, npc)
check(p.event and p.event[1] == 4321, 'an armed probe starts its event at a speaking tube')
call(TUBES .. '.onEventUpdate', p, 4321, 7, npc)
check(p.lines[#p.lines]:find('update: option 7'), 'and reports its answers')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
