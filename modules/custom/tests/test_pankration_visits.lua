-- (2026-12-13) Pankration phase 5 part 5 (modules/pankration/lua/pankration_visits.lua): bots that visit the Pit go to
-- a registrar and sign up there: for next week's tournament, for a ladder challenge, or for a match, waiting in the
-- queue for yours. The real module files are loaded with the same stand-ins as test_pankration_events.lua.
--   luajit test_pankration_visits.lua <server root>
local SERVER = assert(arg[1], 'usage: test_pankration_events.lua <server root>')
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
for _, file in ipairs({ 'pankration_bots', 'pankration_coop', 'pankration_data', 'pankration_door', 'pankration_exhibition', 'pankration_ladder', 'pankration_match', 'pankration_orders', 'pankration_pool_groups', 'pankration_pools', 'pankration_reflectors', 'pankration_skills', 'pankration_special', 'pankration_tournament', 'pankration_visits', 'pankration_zandjarl' }) do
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
GetServerVariable = function(name) return serverVars[name] or 0 end
SetServerVariable = function(name, value) serverVars[name] = value end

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
-- Setup: the four ladders filled, the title names
-----------------------------------
xi.title = { ANIMAL_TRAINER = 213, MASTER_TAMER = 989, MASTER_BRAWLER = 982, CHAMPION_OF_AHT_URHGAN = 518, ULTIMATE_CHAMPION_OF_THE_WORLD = 400 }
xi.pankration.fillLadders()
resetSlots(6)
local SV = xi.pankration.specialVars
local TV = xi.pankration.tourneyVars
local SPECIAL, TOURNEY = xi.pankration.SPECIAL, xi.pankration.TOURNEY
local function weekStart(week) return xi.pankration.LADDER_WEEK_OFFSET + week * 7 * 86400 + 100 end

local function trained(level, id)
    local data = { poolId = 18, nameFirst = 3, nameLast = 4, level = level, exp = 0, discipline = 40, temperament = 2, aggressiveness = 2, feralSkills = {} }
    for slot = 1, xi.pankration.FERAL_SLOTS do data.feralSkills[slot] = { skillId = 0, level = 0 } end
    data.feralSkills[xi.pankration.INNATE_SLOT] = { skillId = 1, level = 3 }
    data.feralSkills[1] = { skillId = 2, level = 2 }
    local p = newPlayer(data, id)
    p.gil = 0
    return p
end

local function labelsOf(p)
    local labels = {}
    for _, option in ipairs(p.menu.options) do table.insert(labels, option[1]) end
    return labels
end

local function hasLabel(p, text)
    for _, label in ipairs(labelsOf(p)) do
        if label:find(text, 1, true) then return label end
    end
    return nil
end


-----------------------------------
-- More of the game for part 5: the registrars where they stand, what bots say, bow and walk to.
-----------------------------------
local registrars = {}
for _, cage in pairs(xi.pankration.cages) do
    local npcX = cage.platform[1] < -530 and cage.platform[1] - 6 or cage.platform[1] + 6
    local entity = { name = cage.registrar, x = npcX, y = -5.6, z = cage.platform[3] }
    entity.getXPos = function(self) return self.x end
    entity.getYPos = function(self) return self.y end
    entity.getZPos = function(self) return self.z end
    registrars[cage.registrar] = entity
end
local baseQuery = zone.queryEntitiesByName
zone.queryEntitiesByName = function(self, name)
    if registrars[name] then return { registrars[name] } end
    return baseQuery(self, name)
end
local said, bows, walks = {}, {}, {}
BotChat = function(id, kind, text) table.insert(said, { id = id, kind = kind, text = text }) end
BotEmote = function(id, target, number) table.insert(bows, { id = id, target = target, number = number }) end
BotMoveTo = function(id, x, y, z) walks[id] = { x, y, z } end
xi.emote = { BOW = 7 }

local function saidBy(id, text)
    for _, line in ipairs(said) do
        if line.id == id and line.kind == 0 and line.text:find(text, 1, true) then return line.text end
    end
    return nil
end

local function botById(id)
    for _, bot in ipairs(bots) do if bot.id == id then return bot end end
    return nil
end

-- Brings a bot online, idle in a town.
local function wake(bot, zoneId)
    roster[bot.id].online = true
    online[bot.id] = bot
    bot.zoneId = zoneId or 231
    return bot
end

local function sleep(bot)
    roster[bot.id].online = false
    online[bot.id] = nil
end

local function near(pos, x, z, within) return pos and math.abs(pos[1] - x) <= within and math.abs(pos[3] - z) <= within end

-- One watcher in The Colosseum hears what's signed and booked.
local hana = newPlayer(nil, 9)
hana.getName = function() return 'Hana' end
watchers = { hana }

local function tick(seconds)
    now = now + seconds
    xi.pankration.visitTick(now)
end

-----------------------------------
-- Where a bot stands
-----------------------------------
check(xi.pankration.facing(0, 0, 1, 0) == 0 and xi.pankration.facing(0, 0, 0, 1) == 192 and xi.pankration.facing(0, 0, -1, 0) == 128, 'facing turns the way the game counts it')
local spot = xi.pankration.registrarSpot('annihilation')
local kaheema = registrars.Kaheema
local gap = math.sqrt((spot[1] - kaheema.x) ^ 2 + (spot[3] - kaheema.z) ^ 2)
check(math.abs(gap - xi.pankration.VISIT_STAND_DISTANCE) < 0.01 and spot[1] > kaheema.x, 'a bot stands two yalms from the registrar, on the platform\'s side')
check(spot[4] == xi.pankration.facing(spot[1], spot[3], kaheema.x, kaheema.z), 'facing the registrar')

-----------------------------------
-- The tournament
-----------------------------------
local MASTER, NOVICE = xi.pankration.ladderIndex('master'), xi.pankration.ladderIndex('novice')
local master = wake(botById(ranks(MASTER)[5]))
nextRandom = { 1 }
check(xi.pankration.sendVisitor() == master.id and master.zoneId == COLOSSEUM, 'a Master ladder bot idle in town visits the Pit')
local tadeewa = registrars.Tadeewa
check(near(master.pos, tadeewa.x, tadeewa.z, 2.1), 'and goes to Tadeewa, Carnage\'s registrar')
check(#said == 0, 'it says nothing before it gets there')
tick(1)
tick(xi.pankration.VISIT_TALK_SECONDS)
check(bows[1] and bows[1].id == master.id and bows[1].target == tadeewa, 'it bows to Tadeewa')
check(saidBy(master.id, 'Tadeewa, put me down for next week\'s tournament'), 'and asks to sign up, in /say')
check(xi.pankration.tourneySignups()[1] == master.id, 'it is signed up')
check(lineWith(hana, 'signs up for next week\'s tournament with Tadeewa'), 'everyone in The Colosseum hears it')
check(xi.pankration.visits[master.id] == nil, 'its business is done')
check(not xi.pankration.tourneyBotCanSignUp(master.id), 'once')

-- Bots take at most TOURNEY_BOT_SEATS seats; players always find room.
local masterList = ranks(MASTER)
for i = 1, xi.pankration.TOURNEY_BOT_SEATS - 1 do
    serverVars[TV.SIGN .. (i + 1)] = masterList[i + 5]
end
check(not xi.pankration.tourneyBotCanSignUp(masterList[15]), 'no more bots once eight have signed up')
for i = 2, xi.pankration.TOURNEY_BOT_SEATS do serverVars[TV.SIGN .. i] = 0 end
check(not xi.pankration.tourneyBotCanSignUp(ranks(NOVICE)[1]), 'a Novice ladder bot can\'t: its monster is under level 30')

-- The draw: a bot that signed up fights with its Master ladder monster.
local hurami = trained(40, 7)
hurami.jettons = 500
xi.pankration.tourneySignUp(hurami)
xi.pankration.drawBracket(xi.pankration.tourneySignups())
local seatOf = {}
for seat = 1, 16 do seatOf[serverVars[TV.SEAT .. seat] or 0] = seat end
local masterSeat = seatOf[master.id]
check(masterSeat and serverVars[TV.FROM .. masterSeat] == MASTER and serverVars[TV.LEVEL .. masterSeat] == xi.pankration.rankLevel(MASTER, 5), 'the bot that signed up is drawn with its Master ladder monster')
check(seatOf[hurami.id] and serverVars[TV.FROM .. seatOf[hurami.id]] == 0, 'and you with yours')
for i = 1, 16 do serverVars[TV.SIGN .. i] = 0; serverVars[TV.SEAT .. i] = 0 end
sleep(master)

-----------------------------------
-- A ladder challenge
-----------------------------------
-- Played out on the monsters' strength here; test_pankration_bouts.lua fights them in a cage (part 6).
xi.pankration.BOUTS_LIVE = false
local novice = ranks(NOVICE)
local climber = wake(botById(novice[4]))
local third = novice[3]
said, bows, hana.lines = {}, {}, {}
nextRandom = { 1, 1 }
check(xi.pankration.sendVisitor() == climber.id, 'a Novice ladder bot visits')
check(xi.pankration.visits[climber.id].kind == 'challenge' and xi.pankration.visits[climber.id].holder == third, 'to challenge the trainer above it')
check(near(climber.pos, kaheema.x, kaheema.z, 2.1), 'at Kaheema, the Novice ladder\'s registrar')
tick(1)
tick(xi.pankration.VISIT_TALK_SECONDS)
check(saidBy(climber.id, 'Kaheema, I challenge Bot'), 'it books the challenge out loud')
check(lineWith(hana, 'for rank 3 of the Novice ladder'), 'The Colosseum hears it')
local platform = xi.pankration.cages.annihilation.platform
check(near(walks[climber.id], platform[1], platform[3], 1.6), 'it walks to the command platform')
check(xi.pankration.visits[climber.id].phase == 'bout', 'and waits for the result')
nextRandom = { 1 }
tick(xi.pankration.VISIT_BOUT_SECONDS)
check(ranks(NOVICE)[3] == climber.id and ranks(NOVICE)[4] == third, 'a win swaps their places')
check(lineWith(hana, 'takes rank 3 of the Novice ladder'), 'and The Colosseum hears it')
check(saidBy(climber.id, 'That rank is mine'), 'the bot is pleased')
check(xi.pankration.visits[climber.id] == nil, 'its visit is done')
local mon = xi.pankration.ladderMonster(NOVICE, climber.id)
check(mon and mon.wins >= 1, 'the win counts on its ladder monster')

-- A loss keeps the ranks.
climber.zoneId = 231
local second = ranks(NOVICE)[2]
hana.lines = {}
nextRandom = { 1, 1 }
xi.pankration.sendVisitor()
tick(1)
tick(xi.pankration.VISIT_TALK_SECONDS)
nextRandom = { 100 }
tick(xi.pankration.VISIT_BOUT_SECONDS)
check(ranks(NOVICE)[2] == second and ranks(NOVICE)[3] == climber.id, 'a loss keeps the ranks')
check(lineWith(hana, 'holds rank 2 of the Novice ladder'), 'and The Colosseum hears that too')

-- A player who is here isn't challenged; one who's away defends as on the ladder.
local list = ranks(NOVICE)
local kept = list[2]
list[2] = hurami.id
xi.pankration.saveLadderRanks(NOVICE, list)
hurami.zoneId = COLOSSEUM
nextRandom = { 1 }
local business = xi.pankration.chooseBusiness(climber.id, now)
check(business and business.kind == 'challenge' and business.holder == list[1], 'a player who is here is passed over for the rank above')
hurami.zoneId = 230
nextRandom = { 1 }
business = xi.pankration.chooseBusiness(climber.id, now)
check(business and business.holder == hurami.id, 'a player who is away can be challenged from directly below')
hurami.vars[LV.DROP_DAY] = math.floor(now / 86400)
nextRandom = { 1 }
business = xi.pankration.chooseBusiness(climber.id, now)
check(business and business.holder == list[1], 'but not twice in a day')
hurami.vars[LV.DROP_DAY] = nil
list[2] = kept
xi.pankration.saveLadderRanks(NOVICE, list)
sleep(climber)

-- A visit that never arrives is dropped.
local lost = wake(botById(ranks(NOVICE)[6]))
nextRandom = { 1, 1 }
xi.pankration.sendVisitor()
lost.zoneId = 231
tick(xi.pankration.VISIT_ARRIVE_MOST + 1)
check(xi.pankration.visits[lost.id] == nil, 'a bot that never comes in is forgotten')
sleep(lost)

-----------------------------------
-- The queue
-----------------------------------
local queuer = wake(newBot(17300001, 'Queuer', 231))
giveMonster(queuer, 20)
local other = newBot(17300002, 'Other', COLOSSEUM)
giveMonster(other, 20)
said, hana.lines = {}, {}
nextRandom = { 1, 2 }
check(xi.pankration.sendVisitor() == queuer.id and xi.pankration.visits[queuer.id].kind == 'queue', 'a bot with a Pit monster and no ladder business visits to sign up for a match')
local rayeewa = registrars.Rayeewa
check(near(queuer.pos, rayeewa.x, rayeewa.z, 2.1), 'at a cage\'s registrar')
tick(1)
tick(xi.pankration.VISIT_TALK_SECONDS)
check(saidBy(queuer.id, 'Rayeewa, sign me up for a match'), 'it signs up out loud')
check(xi.pankration.isWaitingBot(queuer.id) and not xi.pankration.isWaitingBot(other.id), 'and waits in the queue')
local bloodlust = xi.pankration.cages.bloodlust.platform
check(near(walks[queuer.id], bloodlust[1], bloodlust[3], 1.6), 'by the cage\'s command platform')
nextRandom = { 1 }
local opponent = xi.pankration.chooseOpponent(21)
check(opponent and opponent.trainerId == queuer.id, 'your match is against the waiting bot, before other bot trainers')
check(not xi.pankration.isWaitingBot(queuer.id), 'which leaves the queue')
nextRandom = { 2 }
opponent = xi.pankration.chooseOpponent(21)
check(opponent and opponent.trainerId == other.id, 'with nobody waiting, any bot trainer near your level, as before (here the second of two)')

xi.pankration.waitingBots[queuer.id] = { cage = 'bloodlust', expires = now + xi.pankration.QUEUE_SECONDS }
tick(xi.pankration.QUEUE_SECONDS)
check(xi.pankration.waitingBots[queuer.id] == nil, 'a bot waits at most QUEUE_SECONDS')
xi.pankration.waitingBots[queuer.id] = { cage = 'bloodlust', expires = now + xi.pankration.QUEUE_SECONDS }
queuer.zoneId = 231
check(not xi.pankration.isWaitingBot(queuer.id), 'and leaves the queue when it goes home')

-- A bot with nothing to do at the Pit doesn't go.
sleep(queuer)
sleep(other)
local idle = wake(newBot(17300003, 'Idle', 231))
local isVisitor = false
for _, id in ipairs(xi.pankration.visitorIds()) do if id == idle.id then isVisitor = true end end
check(not isVisitor, 'a bot with no Pit monster and no ladder isn\'t a visitor')
check(xi.pankration.sendVisitor() == nil and idle.zoneId == 231, 'and stays in town')

-- The ladder's tick runs the visits.
local ran = false
local realTick = xi.pankration.visitTick
xi.pankration.visitTick = function() ran = true end
xi.pankration.ladderTick()
xi.pankration.visitTick = realTick
check(ran, 'the ladder\'s tick runs the visits every second')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
