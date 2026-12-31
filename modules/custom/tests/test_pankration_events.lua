-- (2026-12-12) Pankration phase 5 part 4: the registrars' main menu, this week's special ladder
-- (pankration_special.lua), the weekly tournament (pankration_tournament.lua), co-op matches between two trainers
-- (pankration_coop.lua), and the Pit's titles and the Mythril Trophy. The real module files are loaded with the same
-- stand-ins as test_pankration_ladder.lua.
--   luajit test_pankration_events.lua <server root>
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
-- The special ladder: the rules of each week
-----------------------------------
check(xi.pankration.specialOffset(1) == 3 and xi.pankration.specialOffset(10) == -2 and xi.pankration.specialOffset(5) == 1, 'special opponents: 3 levels above you at rank 1, 2 below at rank 10')
local rule0, family0 = xi.pankration.specialRuleOf(0)
local rule5, family5 = xi.pankration.specialRuleOf(5)
check(rule0.key == 'family' and family0.key == 'beast' and rule5.key == 'family' and family5.key == 'vermin', 'family weeks come every 5 weeks, a different family each time')
check(xi.pankration.specialRuleOf(1).key == 'bare' and xi.pankration.specialRuleOf(2).key == 'silent' and xi.pankration.specialRuleOf(3).key == 'upset' and xi.pankration.specialRuleOf(4).key == 'fresh', 'then bare hands, silent trainers, upset and fresh catch')
check(#xi.pankration.ecosystemPools.beast > 50 and xi.pankration.poolFamily(xi.pankration.ecosystemPools.vermin[1]) == 'vermin', 'every family has its pools')

local bare = xi.pankration.buildSpecial(1)
check(bare.rules.bare and not bare.fits({ poolId = 18, feralSkills = { 1, 2 } }) and bare.fits({ poolId = 18, feralSkills = { 1 } }), 'bare hands: a bot\'s monster keeps one skill')
local adjusted = bare.adjust({ level = 40, feralSkills = { { skillId = 1 }, { skillId = 2 } } }, { level = 20 }, 1)
check(adjusted.level == 23 and #adjusted.feralSkills == 1, 'the opponent follows your level (rank 1: 3 above) and fights bare handed too')
local upset = xi.pankration.buildSpecial(3)
check(upset.adjust({ level = 1, feralSkills = {} }, { level = 48 }, 10).level == 50, 'upset week: 5 more levels, at most 50')
local silent = xi.pankration.buildSpecial(2)
check(silent.orderChance == 0 and silent.rules.silent and silent.adjust({ level = 1, feralSkills = {} }, { level = 10 }, 1).orderChance == 0, 'silent week: no orders on either side')

-----------------------------------
-- The special ladder: a silent week, joined and climbed
-----------------------------------
local week = 102 -- 102 % 5 == 2: silent trainers
now = weekStart(week)
xi.pankration.specialTick(now)
local sl = xi.pankration.specialLadder
local special = xi.pankration.ladderRanks(SPECIAL)
check(sl and sl.rule == 'silent' and sl.week == week and serverVars['[PitSpecial]Week'] == week + 1, 'the first tick of a week sets up its special ladder')
local allBots = #special == 10
for _, id in ipairs(special) do if not BotIsBot(id) or not xi.pankration.ladderMonster(SPECIAL, id) then allBots = false end end
check(allBots, 'ten bot trainers fill it, each with a monster for the week')

local hurami = trained(30, 7)
call(KAHEEMA .. '.onTrigger', hurami, npc)
check(hurami.menu and hurami.menu.title == 'The Annihilation cage\'s registrar', 'the registrar opens on the cage\'s menu')
check(hasLabel(hurami, 'The Novice ladder') and hasLabel(hurami, 'This week\'s special ladder: Silent trainers') and hasLabel(hurami, 'The weekly tournament') and hasLabel(hurami, 'Challenge someone here'), 'the cage\'s ladder, the special ladder, the tournament and a live match')
pick(hurami, 'This week\'s special ladder: Silent trainers')
check(hurami.menu.title == 'Special ladder: Silent trainers' and hasLabel(hurami, 'Join the special ladder'), 'the special ladder\'s menu')
pick(hurami, 'Join the special ladder')
special = xi.pankration.ladderRanks(SPECIAL)
check(#special == 11 and special[11] == hurami.id and hurami.vars[SV.MEMBER] == SPECIAL and (hurami.vars[SV.POWER] or 0) > 0, 'you join below rank 10')
xi.pankration.specialMenu(hurami, xi.pankration.cages.annihilation)
check(hasLabel(hurami, 'Challenge rank 9') and hasLabel(hurami, 'Challenge rank 10') and hurami.menu.title:find('below rank 10', 1, true), 'you can challenge ranks 9 and 10')
local rank10 = special[10]
pick(hurami, hasLabel(hurami, 'Challenge rank 10'))
check(hurami.vars[VARS.BOOKED] == 1 and hurami.vars[VARS.CHALLENGE] == SPECIAL * 100 + 10 and hurami.vars[LV.TARGET] == rank10, 'the challenge is booked in the cage you asked at')

call(KANAWAWA .. '.onTrigger', hurami, npc)
local match = xi.pankration.matches[hurami.id]
check(match and match.silent and match.foeLevel == 28 and match.challenge.ladder == SPECIAL, 'the match starts: a level 28 opponent (rank 10: 2 below yours), no orders')
check(lineWith(hurami, 'No orders this week.'), 'and you\'re told there are no orders')
hurami.lines = {}
xi.pankration.giveOrder(hurami, ORDERS[1])
check(lineWith(hurami, 'fought without orders') and match.training.orders == 0, 'the speaking tube is closed')
mobs[match.foeId]:die()
special = xi.pankration.ladderRanks(SPECIAL)
check(special[10] == hurami.id and special[11] == nil, 'a win takes the rank, and the bot below rank 10 leaves')
hurami.vars[VARS.RESULT] = nil

-- The other weeks' rules for who may fight.
xi.pankration.specialLadder = xi.pankration.buildSpecial(3)
check(not xi.pankration.specialAllows(hurami, { poolId = 18, level = 46 }) and xi.pankration.specialAllows(hurami, { poolId = 18, level = 45 }), 'upset week: up to level 45')
xi.pankration.specialLadder = xi.pankration.buildSpecial(4)
check(not xi.pankration.specialAllows(hurami, { poolId = 18, level = 30 }), 'fresh catch: not a monster made official before this week')
hurami.vars[VARS.OFFICIAL_WEEK] = 5
check(xi.pankration.specialAllows(hurami, { poolId = 18, level = 30 }), 'but one made official this week may')
hurami.vars[VARS.OFFICIAL_WEEK] = nil
xi.pankration.specialLadder = xi.pankration.buildSpecial(0)
local beastPool = xi.pankration.ecosystemPools.beast[1]
check(xi.pankration.specialAllows(hurami, { poolId = beastPool, level = 30 }) and (xi.pankration.poolFamily(18) == 'beast' or not xi.pankration.specialAllows(hurami, { poolId = 18, level = 30 })), 'family week: only that family')
xi.pankration.specialLadder = sl

-- The week ends: ranks 1-3 are paid, and the ladder starts over.
special = xi.pankration.ladderRanks(SPECIAL)
for rank, id in ipairs(special) do if id == hurami.id then table.remove(special, rank) break end end
table.insert(special, 1, hurami.id)
xi.pankration.saveLadderRanks(SPECIAL, special)
local gilBefore, jettonsBefore = hurami.gil, hurami.jettons
-- (2026-12-14) the same week change with the server down over it: no special ladder in memory at the first tick
do
    local keepServer, keepVars = {}, {}
    for k, v in pairs(serverVars) do keepServer[k] = v end
    for k, v in pairs(hurami.vars) do keepVars[k] = v end
    now = weekStart(week + 1)
    xi.pankration.specialLadder = nil
    local ok = pcall(xi.pankration.specialTick, now)
    check(ok and serverVars['[PitSpecial]Week'] == week + 2 and xi.pankration.specialLadder.week == week + 1, 'restarted after the week changed: the new week is set up')
    check(hurami.gil == gilBefore + 1500 and hurami.jettons == jettonsBefore + 300 and xi.pankration.specialRank(hurami.id) == nil, '... the old week is paid, and the ladder starts over')
    check(pcall(xi.pankration.specialTick, now + 1) and hurami.gil == gilBefore + 1500, '... once only')
    for k in pairs(serverVars) do serverVars[k] = nil end
    for k, v in pairs(keepServer) do serverVars[k] = v end
    for k in pairs(hurami.vars) do hurami.vars[k] = nil end
    for k, v in pairs(keepVars) do hurami.vars[k] = v end
    hurami.gil, hurami.jettons, xi.pankration.specialLadder = gilBefore, jettonsBefore, sl
end
hurami.lines = {}
now = weekStart(week + 1)
xi.pankration.specialTick(now)
check(hurami.gil == gilBefore + 1500 and hurami.jettons == jettonsBefore + 300 and lineWith(hurami, 'rank 1 of the special ladder'), 'rank 1 is paid 1500 gil and 300 jettons')
check((hurami.vars[SV.MEMBER] or 0) == 0 and xi.pankration.specialRank(hurami.id) == nil and xi.pankration.specialLadder.rule == 'upset', 'everyone starts over on next week\'s ladder')
check(#xi.pankration.ladderRanks(SPECIAL) == 10, 'which bots fill again')
hurami.lines = {}
commands.pitladder.onTrigger(hurami, 'special')
check(lineWith(hurami, 'This week\'s special ladder, Upset week'), '!pitladder special shows it')

-----------------------------------
-- The weekly tournament
-----------------------------------
local low = trained(20, 8)
low.jettons = 500
check(not xi.pankration.tourneySignUp(low) and lineWith(low, 'level 30 or more'), 'monsters under level 30 can\'t sign up')
online[low.id] = nil
hurami.jettons = 150
check(xi.pankration.tourneySignUp(hurami) and hurami.jettons == 50 and xi.pankration.tourneySignups()[1] == hurami.id, 'signing up costs 100 jettons')
check(not xi.pankration.tourneySignUp(hurami) and lineWith(hurami, 'signed up already'), 'once')
check(xi.pankration.tourneyWithdraw(hurami) and hurami.jettons == 150 and #xi.pankration.tourneySignups() == 0, 'withdrawing gives the jettons back')
xi.pankration.tourneySignUp(hurami)
check(hurami.vars['[PitMine]Monster'] ~= nil, 'signing up keeps your monster as it is now, to fight while you\'re away')

serverVars[TV.WEEK] = nil
now = weekStart(week + 1)
xi.pankration.tourneyTick(now)
check(serverVars[TV.WEEK] == week + 2 and (serverVars[TV.ROUND] or 0) == 0 and #xi.pankration.tourneySignups() == 1, 'the first tick only notes the week, and sign-ups wait')

now = weekStart(week + 2)
xi.pankration.tourneyTick(now)
local champion = xi.pankration.champion()
check(serverVars[TV.ROUND] == 1 and serverVars[TV.MATCH] == 1 and #xi.pankration.tourneySignups() == 0, 'the next week starts the tournament')
check(serverVars[TV.SEAT .. 1] == champion and serverVars[TV.SEAT .. 16] == hurami.id, 'the Diablo champion is seed 1 and you, the only sign-up, seed 2 (the other half)')
local full, distinct = true, {}
for seat = 1, 16 do
    local id = serverVars[TV.SEAT .. seat] or 0
    if id == 0 or distinct[id] then full = false end
    distinct[id] = true
end
check(full, 'bots from the Champion and Master ladders fill the other 14 seats')

-- Round 1: the bots' matches are played out, a minute apart.
local seat1, seat2 = xi.pankration.tourneyPair(1, 1)
nextRandom = { 1 }
now = now + 60
xi.pankration.tourneyTick(now)
check(serverVars[TV.WIN .. '1_1'] == seat1 and serverVars[TV.MATCH] == 2, 'a bot match is played out: the stronger roll wins')
for m = 2, 7 do
    now = now + 60
    xi.pankration.tourneyTick(now)
end
check(serverVars[TV.MATCH] == 8, 'one match a minute')

-- Your match is offered while you're here and free.
hurami.vars[VARS.RESULT] = nil
hurami.lines = {}
now = now + 60
xi.pankration.tourneyTick(now)
local other = serverVars[TV.SEAT .. 15]
check(hurami.vars[VARS.BOOKED] == 4 and hurami.vars[VARS.CHALLENGE] == TOURNEY * 100 + 20 + 8 and hurami.vars[LV.TARGET] == other, 'your match is booked in the Diablo cage')
check(lineWith(hurami, 'your match against') and serverVars[TV.WHO] == hurami.id, 'and offered to you')
now = now + 120
xi.pankration.tourneyTick(now)
check(serverVars[TV.MATCH] == 8, 'the tournament waits for you')
call(NIWAWA .. '.onTrigger', hurami, npc)
match = xi.pankration.matches[hurami.id]
check(match and match.cage.key == 'diablo' and match.challenge.ladder == TOURNEY and match.foeLevel == serverVars[TV.LEVEL .. 15], 'Niwawa starts it against your opponent\'s monster at its ladder level')
now = now + 30
xi.pankration.tourneyTick(now)
check(serverVars[TV.MATCH] == 8, 'and waits for the gong')
local jettonsBefore2 = hurami.jettons
mobs[match.foeId]:die()
check(serverVars[TV.WIN .. '1_8'] == hurami.id and serverVars[TV.ROUND] == 2 and serverVars[TV.MATCH] == 1, 'your win is recorded, and the quarter-finals begin')
check(hurami.jettons == jettonsBefore2 + 100 and lineWith(hurami, 'You beat'), 'with 100 jettons for the win')
hurami.vars[VARS.RESULT] = nil

-- An offer that isn't taken: your monster fights on its own.
for m = 1, 3 do
    now = now + 60
    nextRandom = { 1 }
    xi.pankration.tourneyTick(now)
end
now = now + 60
hurami.lines = {}
xi.pankration.tourneyTick(now)
check(serverVars[TV.WHO] == hurami.id and hurami.vars[VARS.BOOKED] == 4, 'your quarter-final is offered')
now = now + 601
nextRandom = { 100 }
xi.pankration.tourneyTick(now)
check((hurami.vars[VARS.BOOKED] or 0) == 0 and lineWith(hurami, 'wasn\'t started in time') and serverVars[TV.WIN .. '2_4'] == hurami.id, 'the offer runs out, your monster fights on its own (and wins here)')

-- Away for the rest: you win it, and the prizes wait for you.
online[hurami.id] = nil
charVars[hurami.id] = hurami.vars
local guard = 0
while (serverVars[TV.ROUND] or 0) <= 4 and guard < 20 do
    guard = guard + 1
    local a, b = xi.pankration.tourneyPair(serverVars[TV.ROUND], serverVars[TV.MATCH])
    nextRandom = { b == hurami.id and 100 or 1 }
    now = now + 60
    xi.pankration.tourneyTick(now)
end
check(serverVars[TV.ROUND] == 5 and serverVars[TV.WIN .. '4_1'] == hurami.id, 'the tournament ends, and you won it')
check(charVars[hurami.id][LV.OWED_GIL] == 100000 and charVars[hurami.id][LV.OWED_TROPHY] == 1 and charVars[hurami.id][LV.OWED_TITLES] == 16, 'the 100000 gil, the trophy and the title wait for you')

online[hurami.id] = hurami
hurami.lines = {}
local gilBefore3 = hurami.gil
call(KAHEEMA .. '.onTrigger', hurami, npc)
check(hurami.gil == gilBefore3 + 100000 and hurami:findItem(xi.pankration.MYTHRIL_TROPHY) and hurami.titles[400], 'a registrar gives you the gil, a Mythril Trophy and the title')
check(lineWith(hurami, 'Ultimate Champion of the World') and lineWith(hurami, 'Mythril Trophy'), 'and says so')
check(xi.pankration.giveTrophy(hurami.id):find('already have', 1, true), 'a second trophy stays with the Pit (it\'s rare)')
hurami.lines = {}
commands.pittourney.onTrigger(hurami, '')
check(lineWith(hurami, 'This week\'s tournament is over') and lineWith(hurami, 'Next week\'s tournament: 0 of 16'), '!pittourney shows the bracket')

-----------------------------------
-- Titles for the ladders
-----------------------------------
hurami.titles = {}
check(xi.pankration.giveTitle(hurami.id, 'novice'):find('Animal Trainer', 1, true) and hurami.titles[213], 'Novice rank 1: Animal Trainer')
check(xi.pankration.giveTitle(hurami.id, 'diablo') and hurami.titles[518], 'the Diablo title: Champion of Aht Urhgan')

-----------------------------------
-- Co-op: two trainers, one cage
-----------------------------------
xi.pankration.matches = {}
resetSlots(6)
local vexa = trained(32, 9)
vexa.getName = function() return 'Vexa' end
hurami.vars[VARS.RESULT] = nil
watchers = { hurami, vexa }
call(KAHEEMA .. '.onTrigger', hurami, npc)
pick(hurami, 'Challenge someone here')
check(hurami.menu and hasLabel(hurami, 'Vexa') and not hasLabel(hurami, 'Hurami'), 'you can ask the other trainers here')
pick(hurami, 'Vexa')
check(xi.pankration.invites[vexa.id] and lineWith(vexa, 'asks you to a friendly match'), 'Vexa is asked')
check(not xi.pankration.canTakeInvite(vexa), 'and can\'t be asked by anyone else meanwhile')
call(KAHEEMA .. '.onTrigger', vexa, npc)
check(vexa.menu and vexa.menu.title:find('asks you to a friendly match', 1, true), 'the registrar shows Vexa the invite first')
pick(vexa, 'Accept and fight now')
match = xi.pankration.matches[hurami.id]
check(match and xi.pankration.matches[vexa.id] == match and match.rivalId == vexa.id and match.allyLevel == 30 and match.foeLevel == 32, 'the match starts: your monster against Vexa\'s')
check(hurami.pos and vexa.pos and hurami.pos[3] ~= vexa.pos[3] and mobs[match.allyId].side == PLAYER_SIDE, 'both trainers stand on the command platform')
check(xi.pankration.sideOf(match, vexa.id) == 'foe' and xi.pankration.sideOf(match, hurami.id) == 'ally', 'each gives orders to their own monster')
nextRandom = { 1 }
xi.pankration.giveOrder(vexa, ORDERS[1])
check(match.rivalTraining.orders == 1 and match.training.orders == 0, 'Vexa\'s orders count for Vexa\'s monster')
mobs[match.foeId]:die()
check(hurami.vars[VARS.RESULT] == R.WIN and vexa.vars[VARS.RESULT] == R.LOSS and xi.pankration.matches[vexa.id] == nil, 'the gong: you win, Vexa loses, both confirm with the registrar')
check(lineWith(vexa, 'The gong sounds.') and lineWith(vexa, 'Hurami\'s'), 'Vexa is told too')
hurami.vars[VARS.RESULT] = nil
vexa.vars[VARS.RESULT] = nil

-- A ladder challenge against a trainer who's here becomes an invite; turned down, their monster defends on its own.
xi.pankration.saveSnapshot(vexa)
local novice = xi.pankration.ladderRanks(1)
novice[10] = vexa.id
novice[11] = hurami.id
xi.pankration.saveLadderRanks(1, novice)
vexa.vars[LV.LADDER] = 1
hurami.vars[LV.LADDER] = 1
hurami.vars[VARS.BOOKED] = 1
hurami.vars[VARS.CHALLENGE] = 110
hurami.vars[LV.TARGET] = vexa.id
hurami.lines = {}
call(KANAWAWA .. '.onTrigger', hurami, npc)
check(not xi.pankration.matches[hurami.id] and xi.pankration.invites[vexa.id] and xi.pankration.invites[vexa.id].challenge and hurami.vars[VARS.BOOKED] == 1, 'challenging Vexa asks Vexa to fight live, and the booking stays')
call(KANAWAWA .. '.onTrigger', hurami, npc)
check(not xi.pankration.matches[hurami.id] and hurami.said[#hurami.said]:find('hasn\'t answered yet', 1, true), 'asked again, the official is still waiting for Vexa')
call(KAHEEMA .. '.onTrigger', vexa, npc)
pick(vexa, 'Turn it down')
check(xi.pankration.invites[vexa.id] == nil and lineWith(hurami, 'turned down the live match'), 'Vexa turns it down')
call(KANAWAWA .. '.onTrigger', hurami, npc)
match = xi.pankration.matches[hurami.id]
check(match and not match.rivalId and match.foeLevel == 15, 'now Vexa\'s monster defends on its own, at most the Novice ladder\'s level 15')
mobs[match.foeId]:die()
check(xi.pankration.ladderRanks(1)[10] == hurami.id and xi.pankration.declined[hurami.id] == nil, 'and you take the rank')

hurami.vars[VARS.RESULT] = nil
vexa.vars[VARS.RESULT] = nil
xi.pankration.sendInvite(vexa, hurami, xi.pankration.cages.annihilation, nil)
now = now + xi.pankration.INVITE_SECONDS + 1
check(xi.pankration.canTakeInvite(hurami) and not xi.pankration.inviteMenu(hurami, xi.pankration.cages.annihilation), 'an invite that isn\'t answered in 2 minutes lapses')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
