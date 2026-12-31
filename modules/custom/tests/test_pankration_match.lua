-- (2026-12-12) Pankration phase 2 (modules/pankration/lua/pankration_match.lua and pankration_data.lua): sign up at
-- Kaheema, Kanawawa starts the match, the two monsters fight for 3 minutes, and Kaheema confirms the result. The real
-- module files are loaded with stand-ins for the module system and the game.
--   luajit test_pankration_match.lua <server root>
local SERVER = assert(arg[1], 'usage: test_pankration_match.lua <server root>')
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
for _, file in ipairs({ 'pankration_bots', 'pankration_data', 'pankration_door', 'pankration_exhibition', 'pankration_ladder', 'pankration_match', 'pankration_orders', 'pankration_pools', 'pankration_reflectors', 'pankration_skills' }) do
    if file ~= 'pankration_door' then
        dofile(string.format('%s/modules/pankration/lua/%s.lua', SERVER, file))
    end
end
xi.pankration.JETTON_LIMIT = 100000000
-- The Pit ladders (pankration_ladder.lua) keep their ranks in server variables.
local ladderVars = {}
GetServerVariable = GetServerVariable or function(name) return ladderVars[name] or 0 end
SetServerVariable = SetServerVariable or function(name, value) ladderVars[name] = value end
local offlineVars = {}
GetCharVar = GetCharVar or function(id, name) return (offlineVars[id] or {})[name] or 0 end
SetCharVar = SetCharVar or function(id, name, value) offlineVars[id] = offlineVars[id] or {}; offlineVars[id][name] = value end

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

-----------------------------------
-- The numbers
-----------------------------------
local function exp(gap, result) return xi.pankration.matchExp(20, 20 + gap, result) end
check(exp(8, R.WIN) == 200 and exp(12, R.LOSS) == 100, '8+ higher: 200 / 100')
check(exp(7, R.WIN) == 175 and exp(6, R.LOSS) == 75, '6-7 higher: 175 / 75')
check(exp(5, R.WIN) == 150 and exp(4, R.LOSS) == 50, '4-5 higher: 150 / 50')
check(exp(3, R.WIN) == 125 and exp(2, R.LOSS) == 25, '2-3 higher: 125 / 25')
check(exp(1, R.WIN) == 100 and exp(0, R.WIN) == 100 and exp(-1, R.WIN) == 100 and exp(-1, R.LOSS) == 5, 'within 1: 100 / 5')
check(exp(-2, R.WIN) == 75 and exp(-3, R.WIN) == 75, '2-3 lower: 75')
check(exp(-4, R.WIN) == 50 and exp(-5, R.WIN) == 50, '4-5 lower: 50')
check(exp(-6, R.WIN) == 25 and exp(-7, R.WIN) == 25, '6-7 lower: 25')
check(exp(-8, R.WIN) == 5 and exp(-30, R.LOSS) == 5, '8+ lower: 5 / 5')
check(exp(0, R.DRAW) == 50 and exp(8, R.DRAW) == 100 and exp(-8, R.DRAW) == 2, 'a draw pays half the win')

local most = 0
for level = 1, xi.pankration.LEVEL_CAP do
    most = math.max(most, xi.pankration.expToNextLevel(level))
end
check(most <= 255, 'experience to the next level fits the reflector\'s 8 bits')

local level, left, gained = xi.pankration.gainExp(1, 0, 100)
check(level == 1 and left == 100 and gained == 0, '100 at level 1 is not a level yet')
level, left, gained = xi.pankration.gainExp(1, 100, 200)
check(level == 3 and left == 300 - 103 - 106 and gained == 2, 'experience can carry over two levels')
level, left = xi.pankration.gainExp(49, 200, 200)
check(level == 50 and left == 0, 'level 50 is the top, with no experience kept')
level, left, gained = xi.pankration.gainExp(50, 0, 200)
check(level == 50 and left == 0 and gained == 0, 'nothing past level 50')

local wins, level = 0, 1
local experience = 0
while level < 50 do
    level, experience = xi.pankration.gainExp(level, experience, 100)
    wins = wins + 1
end
check(wins > 60 and wins < 120, string.format('even matches from 1 to 50: %d wins', wins))

nextRandom = { -3, 1 }
local foe = xi.pankration.makeOpponent(2)
check(foe.level == 1 and foe.poolId == xi.pankration.opponentPools[1], 'the computer monster is never below level 1')
nextRandom = { 3 }
check(xi.pankration.makeOpponent(49).level == 50, 'nor above 50')

local missing = 0
for _, poolId in ipairs(xi.pankration.opponentPools) do
    local pool = xi.pankration.pools[poolId]
    if not pool or pool[1] == 0 then
        missing = missing + 1
    end
end
check(#xi.pankration.opponentPools > 100 and missing == 0, 'every computer monster has a look')

-----------------------------------
-- Signing up and starting
-----------------------------------
check(xi.zones.The_Colosseum.npcs.Kaheema and xi.zones.The_Colosseum.npcs.Kanawawa and xi.zones.The_Colosseum.mobs.Pit_Monster, 'scriptless tables are made')
for _, target in ipairs({ KAHEEMA .. '.onTrigger', KAHEEMA .. '.onTrade', KAHEEMA .. '.onEventFinish', KANAWAWA .. '.onTrigger', KANAWAWA .. '.onEventUpdate' }) do
    check(overrides[target], target)
end

resetSlots(4)
local p = newPlayer(monster(20, 100))
call(KANAWAWA .. '.onTrigger', p, npc)
check(p.said[#p.said]:find('Sign up with Kaheema'), 'the cage official wants a booking first')

call(KAHEEMA .. '.onTrade', p, npc, newTrade({ 4097 }))
check(p.vars[VARS.BOOKED] == nil and p.said[#p.said]:find('Only an official'), 'only the official reflector signs up')

local q = newPlayer({ poolId = 999999, nameFirst = 1, nameLast = 1, level = 5 }, 8)
call(KAHEEMA .. '.onTrade', q, npc, newTrade({ OFFICIAL }))
check(q.vars[VARS.BOOKED] == nil and q.said[#q.said]:find('can\'t'), 'a monster with no known look can\'t sign up')

call(KAHEEMA .. '.onTrade', p, npc, newTrade({ OFFICIAL }))
check(p.vars[VARS.BOOKED] == 1 and #p.items == 1, 'the reflector signs up and stays with you')
call(KAHEEMA .. '.onTrigger', p, npc)
check(p.said[#p.said]:find('booked'), 'Kaheema says the match is booked')

nextRandom = { 2, 5, 7, 9, 4 }
call(KANAWAWA .. '.onTrigger', p, npc)
local ally, enemy = slotList[1], slotList[2]
local match = xi.pankration.matches[p.id]
check(match and match.allyId == ally.id and match.foeId == enemy.id, 'two free slots are taken for the match')
check(ally.spawned and enemy.spawned and ally.level == 20 and enemy.level == 22, 'your monster at its level, the computer\'s at 20 + 2')
check(ally.model == xi.pankration.pools[18][1] and ally.mods[xi.mobMod.SKILL_LIST] == xi.pankration.pools[18][4], 'your monster has its pool\'s look and moves')
check(enemy.model == xi.pankration.pools[xi.pankration.opponentPools[5]][1], 'the computer\'s monster has its pool\'s look')
check(ally.side == PLAYER_SIDE and enemy.side == MOB_SIDE and ally.enmity[enemy.id] and enemy.enmity[ally.id], 'opposite sides, and each goes for the other')
check(ally.mods[xi.mobMod.NO_AGGRO] == 1 and enemy.mods[xi.mobMod.NO_DROPS] == 1 and ally.delay == xi.pankration.MONSTER_DELAY, 'no aggro, no drops, an ordinary swing')
check(ally.name == string.format('%s %s', xi.pankration.enumName(xi.pankration.firstName, 3), xi.pankration.enumName(xi.pankration.secondName, 4)) and not ally.name:find('#'), 'your monster carries its name')
local platform = xi.pankration.cages.annihilation.platform
check(p.pos and p.pos[1] == platform[1] and p.pos[3] == platform[3], 'you go to the command platform')
check(timerOf(ally, 180000) and timerOf(enemy, 120000) and not timerOf(ally, 120000) and not timerOf(enemy, 180000), 'a 3 minute round with a one minute warning')

call(KANAWAWA .. '.onTrigger', p, npc)
check(p.said[#p.said]:find('under way') and slotList[3].spawned == false, 'no second match while one runs')

-----------------------------------
-- The result
-----------------------------------
timerOf(enemy, 120000).fn(enemy)
check(p.lines[#p.lines] == 'One minute to the gong.', 'the warning comes a minute early')
enemy:die()
check(xi.pankration.matches[p.id] == nil and not ally.spawned, 'a knockout ends the match and clears the cage')
check(p.vars[VARS.RESULT] == R.WIN and p.vars[VARS.EXP] == 125 and p.vars[VARS.BOOKED] == nil, 'a win over a level 22 at level 20 waits as 125')
check(p.expiry[VARS.RESULT] == now + 3 * 24 * 60 * 60, 'the result waits 3 days')
check(p.pos[1] == xi.pankration.cages.annihilation.exit[1], 'you are sent back out')
timerOf(ally, 180000).fn(ally)
check(p.vars[VARS.RESULT] == R.WIN, 'the gong after a knockout changes nothing')

call(KAHEEMA .. '.onTrade', p, npc, newTrade({ OFFICIAL }))
check(p.vars[VARS.BOOKED] == nil and p.said[#p.said]:find('confirming'), 'a waiting result comes before a new sign-up')

p.jettons = 10
call(KAHEEMA .. '.onTrigger', p, npc)
local data = p.items[1].data
check(data.level == 21 and data.exp == 100 + 125 - xi.pankration.expToNextLevel(20), 'the monster levels up and keeps the rest')
check(p.jettons == 135 and p.vars[VARS.RESULT] == nil and p.vars[VARS.EXP] == nil, 'the same number of jettons, and the result is used up')
check(p.lines[#p.lines]:find('now level 21'), 'you hear about the level')
check(p.vars[VARS.WINS] == 1 and p.lines[#p.lines - 1] == 'Pit wins so far: 1.', 'a confirmed win counts toward the skill rings')

-- A gong decides by HP; a draw pays half
call(KAHEEMA .. '.onTrade', p, npc, newTrade({ OFFICIAL }))
nextRandom = { 0, 1, 1, 1, 1 }
call(KANAWAWA .. '.onTrigger', p, npc)
match = xi.pankration.matches[p.id]
ally, enemy = mobs[match.allyId], mobs[match.foeId]
ally.hpp, enemy.hpp = 40, 40
timerOf(ally, 180000).fn(ally)
check(p.vars[VARS.RESULT] == R.DRAW and p.vars[VARS.EXP] == 50 and not ally.spawned and not enemy.spawned, 'equal HP at the gong is a draw at half pay')
call(KAHEEMA .. '.onTrigger', p, npc)

call(KAHEEMA .. '.onTrade', p, npc, newTrade({ OFFICIAL }))
nextRandom = { 0, 1, 1, 1, 1 }
call(KANAWAWA .. '.onTrigger', p, npc)
match = xi.pankration.matches[p.id]
ally, enemy = mobs[match.allyId], mobs[match.foeId]
local oldGong = timerOf(ally, 180000)
ally:die()
check(p.vars[VARS.RESULT] == R.LOSS and p.vars[VARS.EXP] == 5, 'your monster falling is a loss')
call(KAHEEMA .. '.onTrigger', p, npc)
check(p.vars[VARS.WINS] == 1, 'a draw and a loss do not count as wins')

-- A gong left over from an earlier match doesn't end the next one in the same slot
call(KAHEEMA .. '.onTrade', p, npc, newTrade({ OFFICIAL }))
nextRandom = { 0, 1, 1, 1, 1 }
call(KANAWAWA .. '.onTrigger', p, npc)
check(xi.pankration.matches[p.id] and xi.pankration.matches[p.id].allyId == ally.id, 'the next match reuses the slot')
oldGong.fn(ally)
check(xi.pankration.matches[p.id] ~= nil, 'the old gong is ignored')
match = xi.pankration.matches[p.id]
ally, enemy = mobs[match.allyId], mobs[match.foeId]
ally.hpp, enemy.hpp = 70, 30
online[p.id] = nil
timerOf(ally, 180000).fn(ally)
check(xi.pankration.matches[p.id] == nil and not ally.spawned, 'a match ends even if you went offline')
online[p.id] = p

-- Jettons stop at the limit; level 50 stays at 50
p = newPlayer(monster(50), 9)
p.jettons = xi.pankration.JETTON_LIMIT - 30
p.vars[VARS.RESULT], p.vars[VARS.EXP] = R.WIN, 100
call(KAHEEMA .. '.onTrigger', p, npc)
check(p.jettons == xi.pankration.JETTON_LIMIT and p.items[1].data.level == 50 and p.items[1].data.exp == 0, 'jettons stop at the limit; level 50 stays put')
check(p.lines[#p.lines]:find('highest'), 'you hear it is the top level')

p = newPlayer(nil, 10)
p.vars[VARS.RESULT], p.vars[VARS.EXP] = R.WIN, 100
call(KAHEEMA .. '.onTrigger', p, npc)
check(p.vars[VARS.RESULT] == R.WIN and p.said[#p.said]:find('Bring your official'), 'the result waits for the reflector')

-- Full cages, and the probe
resetSlots(1)
p = newPlayer(monster(10), 11)
call(KAHEEMA .. '.onTrade', p, npc, newTrade({ OFFICIAL }))
call(KANAWAWA .. '.onTrigger', p, npc)
check(xi.pankration.matches[p.id] == nil and p.vars[VARS.BOOKED] == 1 and p.said[#p.said]:find('in use'), 'no free cage keeps the booking')

commands.pitevent.onTrigger(p, '1234', '1')
call(KANAWAWA .. '.onTrigger', p, npc)
check(p.event and p.event[1] == 1234 and xi.pankration.matches[p.id] == nil, 'an armed probe comes first')
call(KANAWAWA .. '.onEventFinish', p, 1234, 4, npc)
check(p.lines[#p.lines]:find('finish: option 4'), 'the probe reports Kanawawa\'s answers')

-----------------------------------
-- After the gong you stand by your own cage's registrar (Pochy, Dec 13: every cage sent you to Annihilation's exit)
-----------------------------------
local registrars = {}
local function registrarAt(name, x, y, z)
    registrars[name] = { getXPos = function() return x end, getYPos = function() return y end, getZPos = function() return z end }
end
registrarAt('Kaheema', -560.0, -5.0, 52.0)
registrarAt('Rayeewa', -560.0, -5.0, -52.0)
registrarAt('Tadeewa', -496.0, -5.0, 52.0)
registrarAt('Salyadh', -496.0, -5.0, -52.0)
local pitQuery = zone.queryEntitiesByName
zone.queryEntitiesByName = function(self, name)
    if registrars[name] then return { registrars[name] } end
    return pitQuery(self, name)
end

local function near(spot, x, z, within)
    return math.abs(spot[1] - x) <= within and math.abs(spot[3] - z) <= within
end

local exitPlayer = newPlayer(nil, 31)
for key, cage in pairs(xi.pankration.cages) do
    local reg  = registrars[cage.registrar]
    local spot = xi.pankration.cageExit(exitPlayer, cage)
    local dist = math.sqrt((spot[1] - reg.getXPos()) ^ 2 + (spot[3] - reg.getZPos()) ^ 2)
    check(math.abs(dist - xi.pankration.EXIT_STAND_DISTANCE) < 0.01 and spot[2] == reg.getYPos(), key .. ': you stand 2 yalms from its own registrar')
    local toPlatform = math.sqrt((spot[1] - cage.platform[1]) ^ 2 + (spot[3] - cage.platform[3]) ^ 2)
    local regToPlatform = math.sqrt((reg.getXPos() - cage.platform[1]) ^ 2 + (reg.getZPos() - cage.platform[3]) ^ 2)
    check(toPlatform < regToPlatform, key .. ': on the side toward the cage')
    check(spot[4] >= 0 and spot[4] <= 255, key .. ': a facing the game takes')
    local rivalSpot = xi.pankration.cageExit(exitPlayer, cage, true)
    local rivalDist = math.sqrt((rivalSpot[1] - reg.getXPos()) ^ 2 + (rivalSpot[3] - reg.getZPos()) ^ 2)
    check(math.abs(rivalDist - xi.pankration.EXIT_STAND_DISTANCE - 1.5) < 0.01, key .. ': a co-op rival stands a little further out')
end

local annihilationExit = xi.pankration.cages.annihilation.exit
for _, key in ipairs({ 'bloodlust', 'carnage', 'diablo' }) do
    local spot = xi.pankration.cageExit(exitPlayer, xi.pankration.cages[key])
    check(not near(spot, annihilationExit[1], annihilationExit[3], 5), key .. ': not sent to the Novice cage\'s exit')
end

-- Facing: standing east of the registrar you face west (128), north of it (+z) you face 192.
registrarAt('Rayeewa', -560.0, -5.0, -43.0)
local west = xi.pankration.cageExit(exitPlayer, xi.pankration.cages.bloodlust)
check(west[4] == 128 and math.abs(west[1] - (-558.0)) < 0.01 and math.abs(west[3] - (-43.0)) < 0.01, 'east of the registrar, facing west toward them')

-- No registrar in the zone: the cage's own exit.
registrars = {}
check(xi.pankration.cageExit(exitPlayer, xi.pankration.cages.carnage) == xi.pankration.cages.carnage.exit, 'no registrar: the cage\'s exit')
zone.queryEntitiesByName = pitQuery

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
