-- (2026-12-12) Pankration phase 5 part 2 (modules/pankration/lua/pankration_exhibition.lua): exhibition matches
-- between bot trainers in the Bloodlust and Carnage cages while a player is in The Colosseum, the lines watchers
-- hear, both monsters growing afterwards, and !pitwatch. The real module files are loaded with the same stand-ins as
-- test_pankration_bots.lua.
--   luajit test_pankration_exhibition.lua <server root>
local SERVER = assert(arg[1], 'usage: test_pankration_exhibition.lua <server root>')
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
local feralPick = 0
xi.pankration.prohibitedFamilies = { [99] = true }
xi.pankration.getRandomFeralSkill = function() return feralPick, xi.data.pankration.feralSkills[feralPick] end
zones = { [COLOSSEUM] = { text = { ITEM_OBTAINED = 6395 } } }

-- Bots (modules/custom/cpp/bots.cpp and lua/bots.lua): the roster, character variables, the tick and the news.
local charVars, varWrites = {}, 0
GetCharVar = function(id, name) return (charVars[id] or {})[name] or 0 end
SetCharVar = function(id, name, value) charVars[id] = charVars[id] or {}; charVars[id][name] = value; varWrites = varWrites + 1 end
local roster = {}
BotList = function() return roster end
local news, ticks = {}, 0
xi.bots = {
    onTick = function() ticks = ticks + 1 end,
    diary = function(bot, text, public) table.insert(news, { bot:getName(), text, public }) end,
}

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
-- The ladders' tick has its own test (test_pankration_ladder.lua); here it would take this test's random numbers.
xi.pankration.ladderTick = nil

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
    getPlayers = function() return {} end,
}
GetZone = function(id) return id == COLOSSEUM and zone or nil end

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
-- More of the game for phase 4: names read as the keys themselves, health, status effects, trades, added effects.
-----------------------------------
local function names() return setmetatable({}, { __index = function(_, key) return key end }) end
xi.mod, xi.effect, xi.element, xi.subEffect = names(), names(), names(), names()
xi.attackType = { MAGICAL = 2 }

local added = {}
xi.combat = { action = {
    executeAddEffectEnfeeblement = function(actor, target, params) table.insert(added, { 'status', params }); return 12, 160, params.effectId end,
    executeAddEffectDispel = function(actor, target, params) table.insert(added, { 'dispel', params }); return 0, 0, 0 end,
    executeAddEffectDamage = function(actor, target, params) table.insert(added, { 'damage', params }); return 1, 163, params.basePower end,
} }

local skillMob = newMob
newMob = function(id)
    local mob = skillMob(id)
    mob.effects, mob.maxHp, mob.maxMp, mob.healthUpdates = {}, 500, 100, 0
    mob.addStatusEffect = function(self, effect, t) self.effects[effect] = t end
    mob.delStatusEffect = function(self, effect) self.effects[effect] = nil end
    mob.updateHealth = function(self) self.healthUpdates = self.healthUpdates + 1 end
    mob.getMaxHP = function(self) return self.maxHp end
    mob.getMaxMP = function(self) return self.maxMp end
    mob.setHP = function(self, v) self.hp = v end
    mob.setMP = function(self, v) self.mp = v end
    return mob
end
resetSlots(4)

local screener = { name = 'Kadjayhal' }
zone.queryEntitiesByName = function(_, name)
    if name == 'Pit_Monster' then
        return slotList
    end
    if name == 'Zandjarl' then
        return { zandjarl }
    end
    return name == 'Kadjayhal' and { screener } or {}
end

local skillPlayer = newPlayer
newPlayer = function(data, id)
    local p = skillPlayer(data, id)
    p.confirmTrade = function(self) self.confirmed = true end
    return p
end

local PLATE = xi.item.SOUL_PLATE
local SKILL = xi.pankration.feralSkill

-- A trade window with the given items, each { itemId, item }.
local function tradeOf(entries)
    local t = { confirmedItems = {} }
    t.getItemCount = function() return #entries end
    t.getItemId = function(_, slot) local e = entries[slot + 1]; return e and e[1] end
    t.getItem = function(_, slot) local e = entries[slot + 1]; return e and e[2] end
    t.confirmItem = function(self, id, qty) self.confirmedItems[id] = qty end
    return t
end

local SKILL = xi.pankration.feralSkill
local BV = xi.pankration.botVars

-- A bot in the roster: online ones are characters you can find with GetPlayerByID.
local function newBot(id, name, zoneId, online_)
    roster[id] = { name = name, online = online_ ~= false, zone = zoneId }
    local bot = { id = id, zoneId = zoneId, listeners = {}, added = 0 }
    bot.getID = function(self) return self.id end
    bot.getName = function(self) return name end
    bot.getZoneID = function(self) return self.zoneId end
    bot.removeListener = function(self, key) self.listeners[key] = nil end
    bot.addListener = function(self, kind, key, fn) assert(kind == 'DEFEATED_MOB'); self.listeners[key] = fn; self.added = self.added + 1 end
    if online_ ~= false then
        online[id] = bot
    end
    return bot
end

local function prey(level, poolId, familyId, zoneId)
    return {
        getMainLvl = function() return level end,
        getPool = function() return poolId end,
        getFamily = function() return familyId or 10 end,
        getZoneID = function() return zoneId or 100 end,
    }
end


-----------------------------------
-- More of the game for part 2: who is in The Colosseum, and where they stand.
-----------------------------------
local watchers = {}
zone.getPlayers = function() return watchers end
BotIsBot = function(id) return roster[id] ~= nil end

local watchPlayer = newPlayer
newPlayer = function(data, id)
    local p = watchPlayer(data, id)
    p.x, p.z = 0, 0
    p.getXPos = function(self) return self.x end
    p.getZPos = function(self) return self.z end
    return p
end

local function giveMonster(bot, level, exp)
    local m = monster(level, exp)
    m.wins, m.losses = 0, 0
    xi.pankration.saveBotMonster(bot.id, m)
    return m
end

local function lineWith(p, text)
    for _, line in ipairs(p.lines) do
        if line:find(text, 1, true) then
            return line
        end
    end
    return nil
end

local BLOODLUST, CARNAGE = 'exhibition:bloodlust', 'exhibition:carnage'
local EX = xi.pankration.exhibitionCages
local pitwatch = commands.pitwatch
resetSlots(6)

-----------------------------------
-- Nobody watching, nobody fights
-----------------------------------
local ayame = newBot(16000001, 'Ayame', 100)
local naji  = newBot(16000002, 'Naji', 100)
local kaede = newBot(16000003, 'Kaede', 100)
charVars[ayame.id] = { ['[Bot]Style'] = 1 }
charVars[naji.id]  = { ['[Bot]Style'] = 4 }
giveMonster(ayame, 20, xi.pankration.expToNextLevel(20) - 1)
giveMonster(naji, 22)
giveMonster(kaede, 40)

check(EX.bloodlust and EX.carnage and EX.bloodlust.name == 'Bloodlust' and EX.carnage.name == 'Carnage', 'two exhibition cages')
check(xi.pankration.cages.bloodlust == EX.bloodlust and xi.pankration.cages.diablo and not EX.diablo, 'part 3: they are also cages you sign up for; Diablo runs no exhibitions')
xi.bots.onTick()
check(xi.pankration.matches[BLOODLUST] == nil and xi.pankration.matches[CARNAGE] == nil, 'with nobody in The Colosseum, no exhibition starts')

local botInZone = { getID = function() return ayame.id end }
watchers = { botInZone }
xi.bots.onTick()
check(xi.pankration.matches[BLOODLUST] == nil, 'a bot in The Colosseum doesn\'t count as someone watching')

-----------------------------------
-- An exhibition starts
-----------------------------------
local p = newPlayer(monster(20))
p.x, p.z = -554, -43
watchers = { p, botInZone }
nextRandom = { 1, 1 }
xi.bots.onTick()
local match = xi.pankration.matches[BLOODLUST]
check(match and match.exhibition == 'bloodlust' and match.cage == EX.bloodlust, 'an exhibition starts in Bloodlust')
check(match and match.bots.ally.id == ayame.id and match.bots.foe.id == naji.id, 'Ayame and Naji, whose monsters are 2 levels apart')
check(match and match.bots.ally.style.name == 'hunter' and match.bots.foe.style.name == 'merchant', 'each bot gives orders in its own style')
local ally, foe = mobs[match.allyId], mobs[match.foeId]
check(ally.spawned and foe.spawned and ally.level == 20 and foe.level == 22, 'both monsters come up at their levels')
check(ally.spawnAt[1] == -568 and ally.spawnAt[3] == -34 and foe.spawnAt[3] == -46, 'in the Bloodlust cage')
check(ally.side == xi.allegiance.PLAYER and foe.side == xi.allegiance.MOB and ally.enmity[foe.id] and foe.enmity[ally.id], 'on opposite sides, at each other')
check(match.brains and match.brains.ally.temperament == 2, 'they fight with their temperament, as yours does')
check(xi.pankration.isBotBusy(ayame.id) and xi.pankration.isBotBusy(naji.id) and not xi.pankration.isBotBusy(kaede.id), 'both bots are busy')
check(xi.pankration.findBotOpponent(21) == nil, 'so neither can take your match now')
local started = lineWith(p, 'Exhibition in the Bloodlust cage: Ayame\'s ')
check(started and started:find('against Naji\'s', 1, true) and started:find('!pitwatch bloodlust', 1, true), 'the Colosseum hears it start: ' .. tostring(started))
check(xi.pankration.matches[CARNAGE] == nil and xi.pankration.exhibitions.carnage == now + xi.pankration.EXHIBITION_RETRY_SECONDS, 'Kaede has nobody near her level, so Carnage waits and looks again later')

-----------------------------------
-- Watching: orders nearby, !pitwatch
-----------------------------------
p.said = {}
nextRandom = { 1, 100, 1, 1, 1 }
timerOf(ally, xi.pankration.ORDER_SECONDS * 1000).fn(ally)
check(#p.said == 1 and match.bots.ally.orders == 1, 'standing on the platform, you hear Ayame\'s order')
p.x, p.z = 0, 0
nextRandom = { 1, 100, 1, 1, 1 }
timerOf(ally, xi.pankration.ORDER_SECONDS * 1000).fn(ally)
check(#p.said == 1 and match.bots.ally.orders == 2, 'across the Colosseum, you don\'t')

p.lines = {}
foe.hpp = 40
pitwatch.onTrigger(p, '')
check(lineWith(p, 'Bloodlust: Ayame\'s ') and lineWith(p, 'at 40%') and lineWith(p, '3:00 to the gong'), '!pitwatch shows the match: ' .. tostring(p.lines[1]))
check(lineWith(p, 'Carnage: no match now'), 'and the empty cage')
pitwatch.onTrigger(p, 'Carnage')
check(p.pos and p.pos[1] == -502 and p.pos[3] == 43, '!pitwatch carnage takes you to its platform')
p.lines = {}
pitwatch.onTrigger(p, 'diablo')
check(lineWith(p, 'bloodlust or carnage'), 'a cage that isn\'t one says which are')
p.zoneId, p.pos = 50, nil
pitwatch.onTrigger(p, 'bloodlust')
check(p.pos == nil and lineWith(p, 'from The Colosseum only'), 'only from The Colosseum')
p.zoneId = COLOSSEUM

-----------------------------------
-- The end
-----------------------------------
p.lines = {}
foe:die()
check(xi.pankration.matches[BLOODLUST] == nil and match.over, 'Naji\'s monster falls and the match ends')
local aMon, nMon = xi.pankration.botMonster(ayame.id), xi.pankration.botMonster(naji.id)
check(aMon.wins == 1 and aMon.losses == 0 and nMon.wins == 0 and nMon.losses == 1, 'Ayame wins, Naji loses')
check(aMon.level == 21 and nMon.level == 22 and nMon.exp > 0, 'both monsters gain experience; Ayame\'s gains a level')
check(aMon.discipline > 0 and nMon.discipline == 0, 'discipline grows only for a bot that gave orders')
check(lineWith(p, 'The gong sounds in the Bloodlust cage: Ayame\'s ') and lineWith(p, 'beats Naji\'s'), 'the Colosseum hears who won')
check(lineWith(p, 'reached level 21'), 'and of the new level')
local lastNews = news[#news]
check(lastNews and lastNews[1] == 'Ayame' and lastNews[2]:find('won an exhibition match in the Pit\'s Bloodlust cage', 1, true), 'the server hears of Ayame\'s win')
check(not ally.spawned and not foe.spawned, 'the cage is cleared')
check(not xi.pankration.isBotBusy(ayame.id) and not xi.pankration.isBotBusy(naji.id), 'both bots are free again')
check(xi.pankration.findBotOpponent(21) ~= nil, 'so either can take your match')
check(xi.pankration.exhibitions.bloodlust == now + xi.pankration.EXHIBITION_GAP_SECONDS, 'the next one waits a minute')

xi.bots.onTick()
check(xi.pankration.matches[BLOODLUST] == nil, 'not before the minute is up')

-----------------------------------
-- The gong, and a match that runs past it
-----------------------------------
now = now + xi.pankration.EXHIBITION_GAP_SECONDS
nextRandom = { 1, 1 }
xi.bots.onTick()
match = xi.pankration.matches[BLOODLUST]
check(match and match.bots.ally.id == ayame.id, 'a minute later the next one starts')
ally, foe = mobs[match.allyId], mobs[match.foeId]
ally.hpp, foe.hpp = 30, 80
p.lines = {}
timerOf(ally, xi.pankration.ROUND_SECONDS * 1000).fn(ally)
check(xi.pankration.matches[BLOODLUST] == nil and lineWith(p, 'Naji\'s ') and lineWith(p, 'beats Ayame\'s'), 'at the gong, more HP left wins')

now = now + xi.pankration.EXHIBITION_GAP_SECONDS
nextRandom = { 1, 1 }
xi.bots.onTick()
match = xi.pankration.matches[BLOODLUST]
check(match ~= nil, 'and another')
ally, foe = mobs[match.allyId], mobs[match.foeId]
watchers = {}
now = now + xi.pankration.ROUND_SECONDS + 11
xi.bots.onTick()
check(xi.pankration.matches[BLOODLUST] == nil and not ally.spawned and not foe.spawned, 'one that ran past the gong while nobody was there is ended')
check(not xi.pankration.isBotBusy(ayame.id), 'and its bots are free')
local before = xi.pankration.botMonster(ayame.id).wins + xi.pankration.botMonster(ayame.id).losses
timerOf(ally, xi.pankration.ROUND_SECONDS * 1000).fn(ally)
check(xi.pankration.botMonster(ayame.id).wins + xi.pankration.botMonster(ayame.id).losses == before, 'its own gong, late, changes nothing')

-----------------------------------
-- A busy mark from a match that's gone
-----------------------------------
xi.pankration.botBusy[kaede.id] = 'exhibition:gone'
check(not xi.pankration.isBotBusy(kaede.id) and xi.pankration.botBusy[kaede.id] == nil, 'a mark with no match behind it is cleared')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
