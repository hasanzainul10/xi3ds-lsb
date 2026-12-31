-- (2026-12-12) Pankration phase 5 part 1 (modules/pankration/lua/pankration_bots.lua): bot trainers in the Pit. Bots
-- catch monsters they defeat, keep them in character variables, take the computer's place as your opponent when their
-- monster is near your monster's level, bring their feral skills, give orders by their style, and their monsters grow
-- from the match. !pitbots lists them and gives a bot a monster for testing. The real module files are loaded with the
-- same stand-ins as test_pankration_skills.lua, plus a bot roster.
--   luajit test_pankration_bots.lua <server root>
local SERVER = assert(arg[1], 'usage: test_pankration_bots.lua <server root>')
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
-- Keeping a bot's monster in its character variables
-----------------------------------
local biggest = {
    poolId = 8171, level = 50, temperament = 15, aggressiveness = 15, nameFirst = 31, nameLast = 31, exp = 249,
    discipline = 127, wins = 32767, losses = 32767,
    feralSkills = { { skillId = 3769, level = 50 }, { skillId = 1, level = 0 }, { skillId = 2000, level = 7 }, { skillId = 12, level = 49 } },
}
local packed = xi.pankration.packBotMonster(biggest)
local fits = true
for _, value in pairs(packed) do
    if value < 0 or value > 2147483647 or value ~= math.floor(value) then fits = false end
end
check(fits, 'every packed variable fits a character variable')
local back = xi.pankration.unpackBotMonster(function(name) return packed[name] or 0 end)
local same = back.poolId == 8171 and back.level == 50 and back.temperament == 15 and back.aggressiveness == 15 and
    back.nameFirst == 31 and back.nameLast == 31 and back.exp == 249 and back.discipline == 127 and back.wins == 32767 and back.losses == 32767
check(same, 'the largest values come back as they went in')
check(#back.feralSkills == 4 and back.feralSkills[1].skillId == 3769 and back.feralSkills[1].level == 50 and back.feralSkills[2].skillId == 1 and back.feralSkills[4].level == 49, 'skills come back in order')

local small = { poolId = 5, level = 1, temperament = 0, aggressiveness = 0, nameFirst = 0, nameLast = 0, exp = 0, discipline = 0, wins = 0, losses = 0, feralSkills = {} }
back = xi.pankration.unpackBotMonster(function(name) return xi.pankration.packBotMonster(small)[name] or 0 end)
check(back and back.poolId == 5 and back.level == 1 and #back.feralSkills == 0, 'the smallest monster comes back, with no skills')
check(xi.pankration.unpackBotMonster(function() return 0 end) == nil, 'no variables, no monster')

-----------------------------------
-- The tick and the catch listener
-----------------------------------
check(xi.bots.onTick == xi.pankration.wrappedBotTick, 'the bots\' tick is wrapped')
local ayame = newBot(16000001, 'Ayame', 100)
local sleeper = newBot(16000002, 'Naji', 100, false)
charVars[ayame.id] = { ['[Bot]Style'] = 1 }
xi.bots.onTick()
check(ticks == 1, 'the bots\' own tick still runs')
check(ayame.listeners.PANKRATION_CATCH and ayame.added == 1, 'an online bot listens for its kills')
check(xi.pankration.botHooks[sleeper.id] == nil, 'an offline bot is left alone')
xi.bots.onTick()
check(ayame.added == 1 and ticks == 2, 'checked again only every 5 seconds')
now = now + xi.pankration.CATCH_SCAN_SECONDS
xi.bots.onTick()
check(ayame.added == 1, 'same zone, same listener')
ayame.zoneId = 101
now = now + xi.pankration.CATCH_SCAN_SECONDS
xi.bots.onTick()
check(ayame.added == 2 and xi.pankration.botHooks[ayame.id] == 101, 'a new zone, a new listener')

-----------------------------------
-- Catching
-----------------------------------
local catch = ayame.listeners.PANKRATION_CATCH
feralPick = SKILL.DOUBLE_ATTACK
nextRandom = { 4 }
catch(prey(37, 18))
check(xi.pankration.botMonster(ayame.id) == nil and varWrites == 0, 'no catch above 3%')
nextRandom = { 1 }
catch(prey(37, 18, 99))
check(xi.pankration.botMonster(ayame.id) == nil, 'a prohibited family can\'t be caught')
nextRandom = { 1 }
catch(prey(37, 999999))
check(xi.pankration.botMonster(ayame.id) == nil, 'a monster with no known look can\'t be caught')
nextRandom = { 1 }
catch(prey(37, 18, 10, COLOSSEUM))
check(xi.pankration.botMonster(ayame.id) == nil, 'nothing is caught in the Pit itself')

nextRandom = { 3, 12, 14, 5, 6 }
catch(prey(37, 18))
local mon = xi.pankration.botMonster(ayame.id)
check(mon and mon.poolId == 18 and mon.level == 3 and mon.exp == 0, 'a level 37 monster makes a level 3 Pit monster')
check(mon and mon.temperament == 12 and mon.aggressiveness == 14 and mon.discipline == 8, 'a hunter\'s monster leans wild and aggressive')
check(mon and #mon.feralSkills == 1 and mon.feralSkills[1].skillId == SKILL.DOUBLE_ATTACK and mon.feralSkills[1].level == 3, 'its innate skill, at its level')
check(charVars[ayame.id][BV.MONSTER] > 0 and charVars[ayame.id][BV.SKILL .. '1'] > 0, 'it is kept in the bot\'s variables')
check(#news == 1 and news[1][1] == 'Ayame' and news[1][2]:find('caught a monster for the Pankration Pit and named it ' .. xi.pankration.botMonsterName(mon), 1, true) and news[1][3] == true, 'the server hears about the catch')
xi.pankration.botCache[ayame.id] = nil
local reread = xi.pankration.botMonster(ayame.id)
check(reread and reread.level == 3 and reread.temperament == 12 and reread.feralSkills[1].level == 3, 'read back from the variables after a restart')
nextRandom = { 1 }
catch(prey(60, 20))
check(xi.pankration.botMonster(ayame.id).poolId == 18, 'a bot keeps one monster')

-----------------------------------
-- A bot trainer as your opponent
-----------------------------------
local p = newPlayer(monster(20))
local match, ally, foe = startMatch(p, { 0, 1, 1, 1, 7, 7 })
check(match.bots == nil and foe.level == 20 and not p.lines[#p.lines]:find('\'s'), 'no bot near level 20: the computer\'s monster, as before')
foe:die()
call(KAHEEMA .. '.onTrigger', p, npc)

mon = xi.pankration.botMonster(ayame.id)
mon.level = 23
mon.feralSkills[2] = { skillId = SKILL.POISONING_ATTACK, level = 10 }
xi.pankration.saveBotMonster(ayame.id, mon)
check(xi.pankration.findBotOpponent(19) == nil, 'a bot 4 levels away isn\'t matched')

mon.poolId = 999999
xi.pankration.saveBotMonster(ayame.id, mon)
check(xi.pankration.findBotOpponent(20) == nil, 'a bot monster with no known look isn\'t matched')
mon.poolId = 18
mon.level = 21
xi.pankration.saveBotMonster(ayame.id, mon)

p.lines = {}
match, ally, foe = startMatch(p, { 1 })
check(match.bots and match.bots.foe and match.bots.foe.id == ayame.id and match.bots.foe.name == 'Ayame' and match.bots.foe.style.name == 'hunter', 'Ayame\'s monster takes the other side')
check(foe.level == 21 and foe.name == xi.pankration.botMonsterName(mon), 'her monster at its level, with its name')
check(p.lines[#p.lines]:find('against Ayame\'s ' .. xi.pankration.botMonsterName(mon) .. ' %(level 21%)'), 'the start line names the trainer: ' .. tostring(p.lines[#p.lines]))
check(match.brains.foe.temperament == 12 and match.brains.foe.aggressiveness == 14, 'her monster fights with its own temperament')
check(foe.stats.DOUBLE_ATTACK and foe.stats.DOUBLE_ATTACK > 0, 'her monster\'s feral skills are on it')
check(foe.mods[xi.mobMod.ADD_EFFECT] == 1 and xi.pankration.addedEffects[foe.id] and xi.pankration.addedEffects[foe.id][1].effect == 'POISON', 'and its added effects')
check(ally.mods[xi.mobMod.ADD_EFFECT] == 0 and xi.pankration.addedEffects[ally.id] == nil, 'your monster keeps only its own')

-----------------------------------
-- The bot's orders
-----------------------------------
local ORDER_MS = xi.pankration.ORDER_SECONDS * 1000
local function botTurn(randoms)
    nextRandom = randoms
    local timer = timerOf(foe, ORDER_MS)
    local count = #foe.timers
    timer.fn(foe)
    return #foe.timers > count
end
local brain = match.brains.foe
p.said = {}
check(botTurn({ 61 }) and #p.said == 0, 'no order this time (a hunter gives one 60% of the time), and the bot waits for the next turn')
check(botTurn({ 60, 16, 2, 2, 1 }) and p.said[#p.said] == '"Show no mercy!!!"' and brain.aggroPush == 1, 'a hunter presses the attack, and its monster obeys')
check(match.bots.foe.orders == 1, 'the order is counted')
check(botTurn({ 1, 16, 1, 1, 1 }) and p.said[#p.said] == '"Less thinking, more striking!"' and brain.temperPush == 0.5 and brain.aggroPush == 1, 'or goes wild')
foe.hpp = 20
check(botTurn({ 1, 16, 2, 1 }) and p.said[#p.said] == '"Back off a bit!"' and brain.aggroPush == -0.5, 'with its monster hurt, it holds back')
foe.hpp = 100
ally.hpp = 20
check(botTurn({ 1, 16, 1, 100 }) and p.said[#p.said] == '"Give \'em a little more bite!"' and brain.aggroPush == -0.5, 'with yours hurt, it presses, but its monster ignores it')
ally.hpp = 100
check(botTurn({ 1, 15, 1 }) and p.said[#p.said] == '"You\'re on your own!"' and brain.temperPush == 0 and brain.aggroPush == 0, 'sometimes it lets its monster fight its own way')
check(match.bots.foe.orders == 5, 'every order given counts, obeyed or not')

-----------------------------------
-- After the match
-----------------------------------
foe:die()
mon = xi.pankration.botMonster(ayame.id)
check(mon.losses == 1 and mon.wins == 0 and mon.level == 21 and mon.exp == xi.pankration.matchExp(21, 20, R.LOSS), 'her monster lost, and gains a loser\'s experience')
check(mon.discipline == 8 + xi.pankration.DISCIPLINE_PER_MATCH, 'giving orders trained its discipline')
check(mon.feralSkills[1].level == 4 and mon.feralSkills[2].level == 11, 'its skills gained a level')
check(GetCharVar(ayame.id, BV.RECORD) == 1, 'the record is saved')
check((foe.stats.DOUBLE_ATTACK or 0) == 0 and xi.pankration.addedEffects[foe.id] == nil and foe.mods[xi.mobMod.ADD_EFFECT] == 0, 'her skills come off the reused cage slot')
check(#news == 1, 'a loss isn\'t news')
check(p.vars[VARS.RESULT] == R.WIN, 'you won')
call(KAHEEMA .. '.onTrigger', p, npc)

mon.exp = xi.pankration.expToNextLevel(21) - 50
xi.pankration.saveBotMonster(ayame.id, mon)
match, ally, foe = startMatch(p, { 1 })
nextRandom = { 1, 1 }
ally:die()
mon = xi.pankration.botMonster(ayame.id)
check(mon.wins == 1 and mon.level == 22 and mon.exp == 50, 'a win levels her monster up')
check(mon.discipline == 12, 'no orders, no discipline')
check(#mon.feralSkills == 3, 'a new level taught it a feral skill')
local learned = mon.feralSkills[3]
local cost = xi.pankration.skillCost(learned.skillId)
check(cost and cost <= xi.pankration.fpCapacity(22) - xi.pankration.skillCost(SKILL.POISONING_ATTACK) and xi.pankration.skillEffect(learned.skillId, 1), 'one that fits its feral points and does something in the Pit')
check(learned.level == (xi.pankration.skillLevels(learned.skillId) and 1 or 0), 'at level 1 if it levels')
check(#news == 2 and news[2][2] == 'won a Pankration match against Hurami\'s ' .. ally.name and news[2][3] == true, 'a win is news: ' .. tostring(news[2] and news[2][2]))
check(p.vars[VARS.RESULT] == R.LOSS, 'you lost')
call(KAHEEMA .. '.onTrigger', p, npc)

match, ally, foe = startMatch(p, { 1 })
nextRandom = {}
xi.pankration.endMatch(p.id, nil)
mon = xi.pankration.botMonster(ayame.id)
check(mon.wins == 1 and mon.losses == 1, 'a draw changes neither record')
call(KAHEEMA .. '.onTrigger', p, npc)

local full = { level = 50, feralSkills = { {}, {}, {}, {} } }
for i = 1, 4 do full.feralSkills[i] = { skillId = SKILL.DOUBLE_ATTACK + i, level = 0 } end
check(xi.pankration.botSkillToLearn(full) == nil, 'no fifth skill')
local tiny = { level = 1, feralSkills = { { skillId = 0, level = 0 } } }
nextRandom = {}
local skillId = xi.pankration.botSkillToLearn(tiny)
check(skillId and xi.pankration.skillCost(skillId) <= xi.pankration.fpCapacity(1), 'a level 1 monster learns only what fits')

-----------------------------------
-- !pitbots
-----------------------------------
local pitbots = commands.pitbots
check(pitbots and pitbots.cmdprops.permission == 0, '!pitbots is registered')
p.lines = {}
pitbots.onTrigger(p)
check(p.lines[1] == 'Bot trainers in the Pit: 1.' and p.lines[2]:find('^Ayame: ' .. xi.pankration.botMonsterName(mon) .. ', level 22, 3 feral skills, 1 wins and 1 losses%.'), 'the list shows Ayame\'s monster: ' .. tostring(p.lines[2]))

p.lines = {}
pitbots.onTrigger(p, 'catch', 'nobody')
check(p.lines[1]:find('^Usage'), 'catch wants a bot\'s name')
pitbots.onTrigger(p, 'catch', 'ayame')
check(p.lines[2]:find('already has a monster'), 'a bot keeps one monster')
local zeid = newBot(16000003, 'Zeid', 100)
feralPick = SKILL.POISONING_ATTACK
nextRandom = { 2, 5, 6, 1, 2 }
pitbots.onTrigger(p, 'catch', 'Zeid')
local zmon = xi.pankration.botMonster(zeid.id)
check(zmon and zmon.level == p:findItem(OFFICIAL).data.level and zmon.level > 1 and zmon.poolId == xi.pankration.opponentPools[2] and zmon.temperament == 5 and zmon.aggressiveness == 6, 'Zeid gets a monster at your monster\'s level, middling by default')
check(p.lines[3]:find('^Zeid caught'), 'and you hear about it')

p.lines = {}
pitbots.onTrigger(p)
check(p.lines[1] == 'Bot trainers in the Pit: 2.' and p.lines[2]:find('^Ayame') and p.lines[3]:find('^Zeid'), 'highest level first')

roster = {}
p.lines = {}
pitbots.onTrigger(p)
check(p.lines[1]:find('No bot has caught'), 'with no bot trainers, the list says so')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
