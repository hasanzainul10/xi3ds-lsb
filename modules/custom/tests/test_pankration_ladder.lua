-- (2026-12-12) Pankration phase 5 part 3 (modules/pankration/lua/pankration_ladder.lua): the four Pit ladders filled by
-- bot trainers, joining and challenging at the cage's registrar, a challenge played out in the cage, the Diablo title,
-- the ladders moving while you're away, the weekly standings, bots visiting the Pit and !pitladder. The real module
-- files are loaded with the same stand-ins as test_pankration_exhibition.lua.
--   luajit test_pankration_ladder.lua <server root>
local SERVER = assert(arg[1], 'usage: test_pankration_ladder.lua <server root>')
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
for _, file in ipairs({ 'pankration_bots', 'pankration_coop', 'pankration_data', 'pankration_door', 'pankration_exhibition', 'pankration_ladder', 'pankration_match', 'pankration_orders', 'pankration_pool_groups', 'pankration_pools', 'pankration_reflectors', 'pankration_skills', 'pankration_special', 'pankration_tournament', 'pankration_zandjarl' }) do
    if file ~= 'pankration_door' then
        dofile(string.format('%s/modules/pankration/lua/%s.lua', SERVER, file))
    end
end
xi.pankration.JETTON_LIMIT = 100000000

local function call(target, ...)
    local fn = assert(overrides[target], 'no override for ' .. target)
    setfenv(fn, setmetatable({ super = function() end }, { __index = _G }))
    return fn(...)
end

-- From part 4 a registrar opens on the cage's main menu (the ladder, the special ladder, the tournament, a live match):
-- these tests go straight on to the cage's ladder.
local baseCall = call
call = function(target, p, ...)
    local result = baseCall(target, p, ...)
    if type(p) == 'table' and p.menu and p.menu.title and p.menu.title:find('cage\'s registrar', 1, true) then
        local first = p.menu.options[1]
        p.menu = nil
        first[2](p)
    end
    return result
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
    p.titles = {}
    p.addTitle = function(self, t) self.titles[t] = true end
    p.hasItem = function(self, itemId) return self:findItem(itemId) ~= nil end
    p.addItem = function(self, t) table.insert(self.items, newItem(t.id)); return self.items[#self.items] end
    p.addGil = function(self, n) self.gil = (self.gil or 0) + n end
    p.getGMLevel = function() return 0 end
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
-- More of the game for part 3: server variables, bots that can be sent somewhere, the four cages' NPCs.
-----------------------------------
local serverVars = {}
local reads, writes = 0, 0
GetServerVariable = function(name)
    reads = reads + 1
    return serverVars[name] or 0
end

SetServerVariable = function(name, value)
    writes = writes + 1
    serverVars[name] = value
end

local moveBot = newBot
newBot = function(id, name, zoneId, online_)
    local bot = moveBot(id, name, zoneId, online_)
    bot.party, bot.engaged = 1, false
    bot.getPartySize = function(self) return self.party end
    bot.isEngaged = function(self) return self.engaged end
    bot.setPos = function(self, x, y, z, r, zoneTo) self.pos = { x, y, z, r }; self.zoneId = zoneTo or self.zoneId end
    return bot
end

local L = xi.pankration.ladders
local LV = xi.pankration.ladderVars
local pitladder = commands.pitladder
local SALYADH, NIWAWA = 'xi.zones.The_Colosseum.npcs.Salyadh', 'xi.zones.The_Colosseum.npcs.Niwawa'

local function ranks(index) return xi.pankration.ladderRanks(index) end

-- Sixty bots, offline unless said otherwise, none with a Pit monster of its own.
local bots = {}
for i = 1, 60 do
    bots[i] = newBot(17000000 + i, string.format('Bot%02d', i), 230, false)
end

-----------------------------------
-- The ladders
-----------------------------------
check(#L == 4 and L[1].key == 'novice' and L[4].key == 'champion', 'four ladders, Novice to Champion')
check(L[1].cage == 'annihilation' and L[2].cage == 'bloodlust' and L[3].cage == 'carnage' and L[4].cage == 'diablo', 'one ladder per cage')
check(L[1].ranks == 10 and L[2].ranks == 15 and L[3].ranks == 20 and L[4].ranks == 10, 'ladder sizes')
check(xi.pankration.rankLevel(1, 1) == 15 and xi.pankration.rankLevel(1, 10) == 1, 'Novice: rank 1 at level 15, rank 10 at level 1')
check(xi.pankration.rankLevel(4, 1) == 50 and xi.pankration.rankLevel(4, 10) == 45, 'Champion: level 50 down to 45')
local climbing = true
for index = 1, 4 do
    for rank = 2, L[index].ranks do
        if xi.pankration.rankLevel(index, rank) > xi.pankration.rankLevel(index, rank - 1) then climbing = false end
    end
end
check(climbing, 'a higher rank never has a lower level')
check(xi.pankration.challengeChance(500, 500) == 50 and xi.pankration.challengeChance(900, 100) == 90 and xi.pankration.challengeChance(100, 900) == 10, 'away challenges: even at equal strength, clamped 10 to 90')
check(xi.pankration.weekOf(4 * 86400) == 0 and xi.pankration.weekOf(4 * 86400 - 1) == -1 and xi.pankration.weekOf(11 * 86400) == 1, 'weeks start on Monday 00:00 UTC')

-----------------------------------
-- Filling them with bot trainers
-----------------------------------
xi.pankration.fillLadders()
local seen, dupes, filled = {}, 0, true
for index = 1, 4 do
    local list = ranks(index)
    if #list ~= L[index].ranks then filled = false end
    for _, id in ipairs(list) do
        if seen[id] then dupes = dupes + 1 end
        seen[id] = true
    end
end
local champ = xi.pankration.champion()
check(filled, 'every rank of every ladder has a trainer')
check(dupes == 0 and champ > 0 and not seen[champ], 'a bot trains on one ladder at most, and the champion on none')
local novice1 = xi.pankration.ladderMonster(1, ranks(1)[1])
local champMon = xi.pankration.ladderMonster(4, champ)
check(novice1 and #novice1.feralSkills == 1 and novice1.discipline <= 20, 'a Novice monster: 1 or 2 feral skills, little discipline')
check(champMon and #champMon.feralSkills == 5 and champMon.discipline >= 100, 'a Champion monster: 5 feral skills, discipline 100 or more')
xi.pankration.ladderCache = {}
local reread = xi.pankration.ladderMonster(4, champ)
check(reread and reread.poolId == champMon.poolId and #reread.feralSkills == 5 and reread.feralSkills[5].skillId == champMon.feralSkills[5].skillId, 'a ladder monster is kept in the bot\'s character variables')
check(GetCharVar(champ, BV.MONSTER) == 0, 'and not in place of the bot\'s own Pit monster')
local before = ranks(1)[3]
reads, writes = 0, 0
xi.pankration.fillLadders()
local slots = 1 -- the champion
for _, ladder in ipairs(L) do
    slots = slots + ladder.ranks + 1
end

check(reads == slots and writes == 0, string.format('full ladders read once and left alone (%d reads, %d writes)', reads, writes))
check(ranks(1)[3] == before, 'filling again changes nothing')
local goneBot = ranks(1)[4]
roster[goneBot] = nil
xi.pankration.fillLadder(1)
check(#ranks(1) == 10 and xi.pankration.ladderRankOf(1, goneBot) == nil, 'a bot that left the roster leaves the ladder and another takes the empty rank')

-----------------------------------
-- Joining at the registrar
-----------------------------------
resetSlots(6)
local hurami = newPlayer({ poolId = 18, nameFirst = 3, nameLast = 4, level = 5, exp = 0, discipline = 10, temperament = 2, aggressiveness = 2, feralSkills = {} }, 7)
call(KAHEEMA .. '.onTrigger', hurami, npc)
check(hurami.menu and hurami.menu.title:find('Novice ladder', 1, true), 'Kaheema offers the Novice ladder')
pick(hurami, 'Join the Novice ladder')
check(#ranks(1) == 11 and ranks(1)[11] == hurami.id and hurami.vars[LV.LADDER] == 1, 'you join below the last rank')
check(lineWith(hurami, 'You joined the Novice ladder'), 'and are told so')

local veteranTry = newPlayer({ poolId = 18, nameFirst = 1, nameLast = 1, level = 20, exp = 0, discipline = 0, temperament = 2, aggressiveness = 2, feralSkills = {} }, 8)
check(not xi.pankration.joinLadder(veteranTry, 2) and lineWith(veteranTry, '10 Pit wins'), 'Veteran needs a Novice top 3 or 10 wins')
veteranTry.vars[VARS.WINS] = 10
check(xi.pankration.joinLadder(veteranTry, 2), 'with 10 wins it opens')
check(not xi.pankration.joinLadder(veteranTry, 1) and lineWith(veteranTry, 'level 1 to 15'), 'a level 20 monster can\'t join Novice')
xi.pankration.leaveLadder(veteranTry)
check(#ranks(2) == 15 and veteranTry.vars[LV.LADDER] == nil, 'leaving takes you off the ladder')
online[veteranTry.id] = nil

-----------------------------------
-- Challenging
-----------------------------------
check(#xi.pankration.challengeTargets(1, 11, 5, 0) == 2, 'from below the last rank you can challenge ranks 9 and 10')
local targets = xi.pankration.challengeTargets(1, 5, 20, 0)
check(#targets == 2 and targets[1] == 3 and #xi.pankration.challengeTargets(1, 3, 20, 0) == 0, 'a monster over the ladder\'s top level stops at rank 3')

call(KAHEEMA .. '.onTrigger', hurami, npc)
local labels = {}
for _, option in ipairs(hurami.menu.options) do table.insert(labels, option[1]) end
check(#labels == 5 and labels[1]:find('Challenge rank 9', 1, true) and labels[2]:find('Challenge rank 10', 1, true), 'the menu offers ranks 9 and 10, standings, leaving and never mind')
local rank10 = ranks(1)[10]
pick(hurami, labels[2])
check(hurami.vars[VARS.BOOKED] == 1 and hurami.vars[VARS.CHALLENGE] == 110 and hurami.vars[LV.TARGET] == rank10, 'the challenge is booked in Annihilation')

-- Someone else moves the ranks before the match starts.
local list = ranks(1)
list[10], list[9] = list[9], list[10]
xi.pankration.saveLadderRanks(1, list)
call(KANAWAWA .. '.onTrigger', hurami, npc)
check(xi.pankration.matches[hurami.id] == nil and (hurami.vars[VARS.BOOKED] or 0) == 0, 'a stale challenge doesn\'t start, and the booking clears')
list[10], list[9] = list[9], list[10]
xi.pankration.saveLadderRanks(1, list)

check(xi.pankration.bookChallenge(hurami, 1, 10), 'booked again')
call(KANAWAWA .. '.onTrigger', hurami, npc)
local match = xi.pankration.matches[hurami.id]
check(match and match.challenge and match.challenge.rank == 10 and match.challenge.targetId == rank10, 'the challenge starts')
check(match and match.foeLevel == xi.pankration.rankLevel(1, 10) and match.bots.foe.ladder == 'novice' and match.bots.foe.ownPercent == 70, 'against the trainer\'s ladder monster, with Novice orders')
check(xi.pankration.isBotBusy(rank10), 'the trainer is busy for the match')
mobs[match.foeId]:die()
check(ranks(1)[10] == hurami.id and #ranks(1) == 10 and xi.pankration.ladderRankOf(1, rank10) == nil, 'a win takes rank 10, and the beaten bot drops off the ladder')
check(lineWith(hurami, 'You took rank 10 of the Novice ladder') and lineWith(hurami, 'First time at rank 10'), 'you\'re told, and paid jettons for a new best')
check(hurami.vars[LV.BEST .. 1] == 10 and hurami.jettons >= L[1].rankJettons, 'your best rank is kept')
check(not xi.pankration.isBotBusy(rank10) and xi.pankration.ladderMonster(1, rank10).losses == 1, 'the bot\'s ladder record counts the loss')
check(GetCharVar(rank10, BV.MONSTER) == 0, 'and its own Pit monster isn\'t made or grown')

hurami.vars[VARS.RESULT] = nil
local rank9 = ranks(1)[9]
check(xi.pankration.bookChallenge(hurami, 1, 9), 'challenge rank 9')
call(KANAWAWA .. '.onTrigger', hurami, npc)
match = xi.pankration.matches[hurami.id]
mobs[match.allyId]:die()
check(ranks(1)[9] == rank9 and ranks(1)[10] == hurami.id and hurami.vars[LV.BLOCK] == rank9, 'a loss keeps the ranks, and you wait one match to challenge that trainer again')
hurami.vars[VARS.RESULT] = nil
check(not xi.pankration.bookChallenge(hurami, 1, 9), 'so rank 9 can\'t be booked now')
xi.pankration.onLadderMatchEnd({}, R.WIN, hurami.id, hurami)
check(hurami.vars[LV.BLOCK] == nil, 'any other match clears the wait')

-----------------------------------
-- Clearing a ladder
-----------------------------------
local list1 = ranks(1)
table.remove(list1, 10)
table.insert(list1, 2, hurami.id)
xi.pankration.saveLadderRanks(1, list1)
hurami.gil = 0
hurami.addGil = function(self, n) self.gil = self.gil + n end
local rank1 = ranks(1)[1]
local notes = table.concat(xi.pankration.onLadderMatchEnd({ challenge = { ladder = 1, rank = 1, targetId = rank1 } }, R.WIN, hurami.id, hurami), ' | ')
check(ranks(1)[1] == hurami.id and ranks(1)[2] == rank1, 'beating rank 1 swaps you to the top')
check(hurami.gil == L[1].clearGil and notes:find('the Veteran ladder is open to you', 1, true), 'the first rank 1 pays gil and opens Veteran')
check(xi.pankration.ladderOpenTo(hurami, 2), 'Veteran is open')

-----------------------------------
-- While you're away
-----------------------------------
online[hurami.id] = nil
hurami.vars[VARS.CHALLENGE] = nil
-- Your strength as kept when you booked; a much stronger bot beats you from rank 2.
charVars[hurami.id] = { [LV.LADDER] = 1, [LV.POWER] = 1, [LV.SEEN] = 1 }
nextRandom = { 2, 1, 1 }
check(xi.pankration.ladderStep(1, now) and ranks(1)[2] == hurami.id, 'a bot from rank 2 beats you and takes rank 1')
check(GetCharVar(hurami.id, LV.DROP_DAY) == math.floor(now / 86400), 'the day is kept')
nextRandom = { 3, 1, 1 }
check(not xi.pankration.ladderStep(1, now) and ranks(1)[3] ~= hurami.id, 'you drop at most once a day')
nextRandom = { 3, 1, 1 }
check(not xi.pankration.ladderStep(1, now + 86400 - (now % 86400) - 1), 'still the same day')
local bot3 = ranks(1)[3]
nextRandom = { 3, 1, 1 }
check(xi.pankration.ladderStep(1, now + 86400) and ranks(1)[3] == hurami.id and ranks(1)[2] == bot3, 'the next day another bot can beat you')
nextRandom = { 5, 2, 1 }
check(not xi.pankration.ladderStep(1, now + 2 * 86400) and ranks(1)[3] == hurami.id, 'a bot two ranks below you doesn\'t challenge you')
nextRandom = { 6, 1, 100 }
local six, five = ranks(1)[6], ranks(1)[5]
xi.pankration.ladderStep(1, now)
check(ranks(1)[6] == six and ranks(1)[5] == five, 'a bot that loses stays where it was')
nextRandom = { 6, 1, 1 }
xi.pankration.ladderStep(1, now)
check(ranks(1)[5] == six and ranks(1)[6] == five, 'a bot that wins swaps places')

online[hurami.id] = hurami
hurami.vars = charVars[hurami.id]
hurami.lines = {}
pitladder.onTrigger(hurami)
check(lineWith(hurami, 'you\'re rank 3 now (you were 1)'), '!pitladder says what changed while you were away')
check(lineWith(hurami, 'Novice (Annihilation cage): 1.') and lineWith(hurami, 'You: rank 3.') and lineWith(hurami, 'Diablo champion: '), 'and shows each ladder\'s top 3, your rank and the champion')
hurami.lines = {}
pitladder.onTrigger(hurami)
check(not lineWith(hurami, 'While you were away'), 'the news shows once')

-----------------------------------
-- Catching up and the weekly reset
-----------------------------------
local start = 3 * 7 * 86400 + 4 * 86400 + 100 -- just after a Monday
now = start
serverVars = {}
xi.pankration.ladderFilled = false
xi.pankration.nextVisit = now + 100000
xi.pankration.ladderTick()
check(serverVars['[PitLadder]LastStep'] == start and serverVars['[PitLadder]Week'] == xi.pankration.weekOf(start), 'the first tick notes the time and the week')
local steps = 0
local baseStep = xi.pankration.ladderStep
xi.pankration.ladderStep = function(index) if index <= 4 then steps = steps + 1 end; return false end
local STEP = xi.pankration.LADDER_STEP_SECONDS
now = start + 5 * STEP + 30
xi.pankration.ladderTick()
check(steps == 1 and serverVars['[PitLadder]LastStep'] == start, 'one ladder a tick: a day away never holds up the server')
for _ = 2, 6 do xi.pankration.ladderTick() end
check(steps == 4 and serverVars['[PitLadder]LastStep'] == start + STEP, 'the time is kept after each step (four ladders, the special one, the champion)')
-- (the server stops here: the next start goes on, it doesn't begin again)
for _ = 1, 3 do xi.pankration.ladderTick() end
xi.pankration.ladderPart = 0
for _ = 1, 100 do xi.pankration.ladderTick() end
check(steps == 20 + 3 and serverVars['[PitLadder]LastStep'] == start + 5 * STEP, 'steps missed while away are caught up (5 per ladder), and a stop halfway only plays that step again')
steps = 0
now = now + 365 * 86400
for _ = 1, 6 * xi.pankration.LADDER_CATCH_UP + 50 do xi.pankration.ladderTick() end
check(steps == 4 * xi.pankration.LADDER_CATCH_UP, 'at most a day of them')
-- A ladder that fails is passed over: the others go on and the weekly reset still runs.
xi.pankration.ladderStep = function(index) if index == 1 then error('a fault') end; steps = steps + 1; return false end
steps = 0
local realPrint = print
print = function() end
now = now + STEP
serverVars['[PitLadder]Week'] = nil
for _ = 1, 6 do xi.pankration.ladderTick() end
print = realPrint
check(steps >= 3 and serverVars['[PitLadder]LastStep'] == now and serverVars['[PitLadder]Week'] == xi.pankration.weekOf(now), 'a fault on one ladder stops neither the others nor the week')
xi.pankration.ladderStep = baseStep

-- A match writes one variable for each monster, not the whole monster.
local recordRow = ranks(2)
varWrites = 0
nextRandom = { 6, 1, 100 }
local winsBefore = xi.pankration.ladderMonster(2, recordRow[5]).wins
reads, writes = 0, 0
xi.pankration.ladderStep(2, now)
check(reads == L[2].ranks + 1 and writes == 0, string.format('a loss reads one ladder once (%d reads, %d writes)', reads, writes))
check(varWrites == 2, 'a match between two bots writes only their two records (' .. varWrites .. ')')
xi.pankration.ladderCache = {}
check(xi.pankration.ladderMonster(2, recordRow[5]).wins == winsBefore + 1, 'and the win is read back from its variables')

nextRandom = { 6, 1, 1 }
reads, writes = 0, 0
check(xi.pankration.ladderStep(2, now), 'the challenger wins the rematch')
check(reads == L[2].ranks + 1 and writes == 2, string.format('a win only writes the swapped ranks (%d reads, %d writes)', reads, writes))
check(ranks(2)[5] == recordRow[6] and ranks(2)[6] == recordRow[5], 'both new ranks persist')

-- Leave a hole before the next pair. Their packed positions differ from the stored slots.
serverVars['[PitLadder]veteran:1'] = 0
nextRandom = { 5, 1, 1 }
check(xi.pankration.ladderStep(2, now), 'a challenge on a ladder with a gap')
check(serverVars['[PitLadder]veteran:1'] == recordRow[2] and serverVars['[PitLadder]veteran:15'] == 0, 'saving closes the gap and clears the old tail')
check(ranks(2)[4] == recordRow[5] and ranks(2)[5] == recordRow[6], 'the right trainers swap while the gap closes')
xi.pankration.saveLadderRanks(2, recordRow)

-- Weekly standings: you're Novice rank 3; online you're paid at once, offline when you next look.
serverVars['[PitLadder]Week'] = xi.pankration.weekOf(now) - 1
local list3 = ranks(1)
for r, id in ipairs(list3) do if id == hurami.id then table.remove(list3, r) end end
table.insert(list3, 3, hurami.id)
xi.pankration.saveLadderRanks(1, list3)
online[hurami.id] = nil
xi.pankration.ladderTick()
check(GetCharVar(hurami.id, LV.OWED_GIL) == L[1].weeklyGil[3] and GetCharVar(hurami.id, LV.OWED_JETTON) == L[1].weeklyJettons[3], 'offline, rank 3\'s weekly pay waits')
online[hurami.id] = hurami
hurami.gil, hurami.lines = 0, {}
pitladder.onTrigger(hurami)
check(hurami.gil == L[1].weeklyGil[3] and lineWith(hurami, 'pay that waited for you') and GetCharVar(hurami.id, LV.OWED_GIL) == 0, 'and is paid when you next look')
xi.pankration.ladderTick()
check(hurami.gil == L[1].weeklyGil[3], 'one week pays once')

-----------------------------------
-- The Diablo title
-----------------------------------
local champIndex = 4
local listN = ranks(1)
for r, id in ipairs(listN) do if id == hurami.id then table.remove(listN, r) end end
xi.pankration.saveLadderRanks(1, listN)
xi.pankration.fillLadder(1)
local list4 = ranks(champIndex)
local oldRank1 = list4[1]
list4[1] = hurami.id
xi.pankration.saveLadderRanks(champIndex, list4)
hurami.vars[LV.LADDER] = champIndex
hurami.vars[VARS.RESULT] = nil
hurami.items[1].data.level = 48
local champion = xi.pankration.champion()
call(SALYADH .. '.onTrigger', hurami, npc)
local titleOption
for _, option in ipairs(hurami.menu.options) do if option[1] == 'Challenge for the Diablo title' then titleOption = option end end
check(titleOption, 'Champion rank 1 can challenge for the Diablo title at Salyadh')
pick(hurami, 'Challenge for the Diablo title')
check(hurami.vars[VARS.BOOKED] == 4 and hurami.vars[VARS.CHALLENGE] == 501, 'the title bout is booked in Diablo')
call(NIWAWA .. '.onTrigger', hurami, npc)
match = xi.pankration.matches[hurami.id]
check(match and match.cage.key == 'diablo' and match.foeLevel == 50 and match.bots.foe.counter, 'the bout starts in Diablo, against a level 50 monster whose trainer answers your orders')
mobs[match.foeId]:die()
check(xi.pankration.champion() == hurami.id and ranks(champIndex)[1] == champion and (hurami.vars[LV.LADDER] or 0) == 0, 'you take the title, and the old champion takes your place at Champion rank 1')
check(lineWith(hurami, 'hold the Diablo title'), 'you\'re told')
hurami.vars[VARS.RESULT] = nil
check(not xi.pankration.joinLadder(hurami, 1), 'the champion climbs no ladder')

serverVars['[PitLadder]Week'] = xi.pankration.weekOf(now) - 1
hurami.gil = 0
xi.pankration.ladderTick()
check(hurami.gil == xi.pankration.CHAMPION_WEEKLY_GIL, 'the title pays every week')

-- A bot takes the title while you're away.
online[hurami.id] = nil
charVars[hurami.id][LV.POWER] = 1
charVars[hurami.id][LV.SEEN] = 99
charVars[hurami.id][LV.DROP_DAY] = nil
nextRandom = { 1 }
check(xi.pankration.championStep(now) and xi.pankration.champion() == champion and ranks(champIndex)[1] == hurami.id, 'Champion rank 1 can take it back, and you go to Champion rank 1')
check(not xi.pankration.championStep(now), 'at most once a day')
online[hurami.id] = hurami
hurami.lines = {}
pitladder.onTrigger(hurami)
check(lineWith(hurami, 'took the Diablo title from you'), 'you hear about it')

-----------------------------------
-- Bots visiting the Pit
-----------------------------------
local visitor = newBot(17100001, 'Visitor', 231)
giveMonster(visitor, 30)
local busyBot = newBot(17100002, 'Busy', 231)
giveMonster(busyBot, 30)
busyBot.engaged = true
local away = newBot(17100003, 'Away', 100)
giveMonster(away, 30)
check(xi.pankration.sendVisitor() == visitor.id and visitor.zoneId == COLOSSEUM, 'an idle town bot with a Pit monster goes to The Colosseum')
check(visitor.pos and math.abs(visitor.pos[1] + 551) <= 2, 'and stands by a command platform')
check(xi.pankration.sendVisitor() == nil, 'a bot that\'s fighting, or away from town, stays')
watchers = {}
for i = 1, xi.pankration.LADDER_VISITS_MOST do table.insert(watchers, newBot(17200000 + i, 'Watcher', COLOSSEUM)) end
busyBot.engaged = false
check(xi.pankration.sendVisitor() == nil, 'no more once enough bots are there')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
