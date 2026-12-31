-- (2026-12-12) Pankration phase 4 (modules/pankration/lua/pankration_skills.lua): feral skills. A screener teaches a
-- soul plate's skill to the official reflector within its feral points, skills take effect on your monster in a
-- match and come off after it, skills that level gain one a match, !pitskills lists and removes them, and !pitslot
-- buys the extra slot. Every mod, status effect and element the skills name is checked against the game's enums.
-- The real module files are loaded with the same stand-ins as test_pankration_orders.lua.
--   luajit test_pankration_skills.lua <server root>
local SERVER = assert(arg[1], 'usage: test_pankration_skills.lua <server root>')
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

local function plateOf(skillId, level)
    return newItem(PLATE, { poolId = 50, familyId = 10, level = level or 30, feralSkill = skillId, feralPoints = xi.data.pankration.feralSkills[skillId].fp })
end

local function emptySkills()
    local skills = {}
    for slot = 1, 7 do
        skills[slot] = { skillId = 0, level = 0 }
    end
    return skills
end

local SCREENER = 'xi.zones.The_Colosseum.npcs.Kadjayhal.onTrade'
local screenerNpc = { getPacketName = function() return 'Kadjayhal' end }

local function teach(p, skillId, plateLevel)
    local official = p:findItem(OFFICIAL)
    local trade = tradeOf({ { PLATE, plateOf(skillId, plateLevel) }, { OFFICIAL, official } })
    p.confirmed = false
    call(SCREENER, p, screenerNpc, trade)
    return trade
end

-----------------------------------
-- Every skill a plate can carry, and the names its effect uses
-----------------------------------
local function yamlKeys(path, indent)
    local keys = {}
    for line in io.lines(path) do
        local key = string.match(line, string.format('^%s([%%l%%d_]+):', string.rep(' ', indent)))
        if key then
            keys[string.upper(key)] = true
        end
    end
    return keys
end

local modNames    = yamlKeys(SERVER .. '/data/enums/mod.yaml', 2)
local effectNames = yamlKeys(SERVER .. '/data/status_effects.yaml', 2)
local mobModNames = yamlKeys(SERVER .. '/data/enums/mob_mod.yaml', 2)
local elementNames = yamlKeys(SERVER .. '/data/enums/element.yaml', 2)
local subEffectNames = {}
for line in io.lines(SERVER .. '/scripts/enum/sub_effect.lua') do
    local key = string.match(line, '^%s+([%u_]+)%s*=')
    if key then
        subEffectNames[key] = true
    end
end

local teachable, withEffect, noEffect, badNames = 0, 0, {}, {}
for name, id in pairs(SKILL) do
    local entry = xi.data.pankration.feralSkills[id]
    if entry and entry.fp > 0 and entry.fp < 99 then
        teachable = teachable + 1
        check(xi.pankration.skillCost(id) == entry.fp, 'a teachable skill costs its FP: ' .. name)
        local effect = xi.pankration.skillEffect(id, 0)
        if effect then
            withEffect = withEffect + 1
            for _, entry2 in ipairs(effect.mods or {}) do
                if not modNames[entry2[1]] then table.insert(badNames, name .. ' mod ' .. entry2[1]) end
            end
            if effect.effect and not effectNames[effect.effect] then table.insert(badNames, name .. ' effect ' .. effect.effect) end
            if effect.element and not elementNames[effect.element] then table.insert(badNames, name .. ' element ' .. effect.element) end
            if effect.drain and not subEffectNames[effect.drain .. '_DRAIN'] then table.insert(badNames, name .. ' drain ' .. effect.drain) end
        else
            table.insert(noEffect, name)
        end
    end
end
check(teachable == 267, 'plates carry 267 skills with a known cost, got ' .. teachable)
check(#badNames == 0, 'every name a skill uses is in the game: ' .. table.concat(badNames, ', '))
check(mobModNames.ADD_EFFECT, 'the added effect mob mod is in the game')

local waiting = {}
for _, name in ipairs(noEffect) do
    local kind = string.match(name, '^MAIN_JOB_') or string.match(name, '^SUPPORT_JOB_') or string.match(name, '^JOB_TRAIT_') or
        string.match(name, '_SCROLLS$') or (name == 'CORSAIR_DICE' and name) or (name == 'NINJA_TOOL_SUPPLY' and name)
    if not kind then
        table.insert(waiting, name)
    end
end
check(#waiting == 0, 'only job, scroll, dice and tool skills wait for an effect: ' .. table.concat(waiting, ', '))
check(withEffect == 205 and #noEffect == 62, string.format('205 skills work in the Pit and 62 wait, got %d and %d', withEffect, #noEffect))

for name, id in pairs(SKILL) do
    if string.match(name, '^RESIST_') and xi.pankration.skillCost(id) then
        check(xi.pankration.skillEffect(id, 0) ~= nil, 'native resist skills work too: ' .. name)
    end
end

-----------------------------------
-- The numbers
-----------------------------------
check(xi.pankration.fpCapacity(1) == 42 and xi.pankration.fpCapacity(10) == 60 and xi.pankration.fpCapacity(50) == 140, 'FP capacity: 42 at level 1, 60 at 10, 140 at 50')
check(xi.pankration.skillLevels(SKILL.STR_BONUS) and xi.pankration.skillLevels(SKILL.POISONING_ATTACK) and xi.pankration.skillLevels(SKILL.INSTANT_PROTECT), 'bonus, added effect and instant skills level')
check(not xi.pankration.skillLevels(SKILL.STR_25) and not xi.pankration.skillLevels(SKILL.MAIN_JOB_WARRIOR) and not xi.pankration.skillLevels(SKILL.WHITE_MAGIC_SCROLLS), 'numbered, job and scroll skills do not')
check(not xi.pankration.skillLevels(SKILL.NINJA_TOOL_SUPPLY) and not xi.pankration.skillLevels(SKILL.ATTACK_15PCT), 'nor Ninja Tool Supply or a percent skill')

local strength = function(id, level) return xi.pankration.skillEffect(id, level).mods[1][2] end
check(strength(SKILL.STR_BONUS, 0) == 15 and strength(SKILL.STR_BONUS, 25) == 23 and strength(SKILL.STR_BONUS, 50) == 30 and strength(SKILL.STR_BONUS, 80) == 30, 'STR Bonus: +15 at level 0, +30 at 50')
check(strength(SKILL.STR_25, 0) == 25, 'STR +25 is always +25')
check(strength(SKILL.DAMAGE_RESISTANCE_BONUS, 0) == -1000 and strength(SKILL.DAMAGE_RESISTANCE_BONUS, 50) == -2000, 'damage resistance scales on the way down too')
local fireBonus = xi.pankration.skillEffect(SKILL.FIRE_BONUS_WATER_PENALTY, 50)
check(fireBonus.mods[1][1] == 'FIRE_MEVA' and fireBonus.mods[1][2] == 30 and fireBonus.mods[2][1] == 'WATER_MEVA' and fireBonus.mods[2][2] == -30, 'an element bonus comes with its penalty')
check(xi.pankration.skillEffect(SKILL.LIGHTNING_ATTACK_BONUS, 50).mods[1][1] == 'THUNDER_MAB', 'lightning skills use the thunder mods')
local poison = xi.pankration.skillEffect(SKILL.POISONING_ATTACK, 0)
check(poison.kind == 'status' and poison.effect == 'POISON' and poison.chance == 8 and poison.power == 5, 'Poisoning Attack: 8% at level 0, power 5')
check(xi.pankration.skillEffect(SKILL.POISONING_ATTACK, 50).chance == 15, 'and 15% at level 50')
local fire25 = xi.pankration.skillEffect(SKILL.ADDITIONAL_FIRE_DAMAGE_25, 0)
check(fire25.kind == 'damage' and fire25.element == 'FIRE' and fire25.power == 25 and fire25.chance == 15, 'Additional Fire Damage +25: 25 damage, 15% of hits')
local protect = xi.pankration.skillEffect(SKILL.INSTANT_PROTECT, 50)
check(protect.kind == 'buff' and protect.effect == 'PROTECT' and protect.power == 50, 'Instant Protect is a Protect buff')
check(xi.pankration.skillEffect(SKILL.MAIN_JOB_WARRIOR, 0) == nil, 'job skills have no effect yet')

-----------------------------------
-- Teaching at a screener
-----------------------------------
local data = monster(20, 0)
data.feralSkills = emptySkills()
data.feralSkills[6] = { skillId = SKILL.DOUBLE_ATTACK, level = 3 }
local p = newPlayer(data, 31)
p.jettons = 10

local trade = teach(p, SKILL.STR_BONUS, 40)
local skills = p:findItem(OFFICIAL).data.feralSkills
check(p.confirmed and trade.confirmedItems[PLATE] == 1 and trade.confirmedItems[OFFICIAL] == nil, 'only the plate is used up')
check(skills[1].skillId == SKILL.STR_BONUS and skills[1].level == 4 and p.jettons == 9, 'the skill goes in slot 1 at the plate\'s level (40 / 10), for 1 jetton')
check(skills[6].skillId == SKILL.DOUBLE_ATTACK, 'the innate skill stays')
check(p.said[#p.said] == 'Your monster learned Str Bonus in slot 1. It uses 23 of 80 feral points now.', 'the screener says where it went: ' .. p.said[#p.said])

teach(p, SKILL.STR_25, 40)
check(p:findItem(OFFICIAL).data.feralSkills[2].level == 0, 'a numbered skill has no level')

teach(p, SKILL.STR_BONUS, 40)
check(not p.confirmed and p.said[#p.said] == 'Your monster already knows Str Bonus.', 'a skill it knows is not taught twice')

teach(p, SKILL.DOUBLE_ATTACK, 40)
check(not p.confirmed and p.said[#p.said]:find('already knows Double Attack'), 'nor one it has innate')

teach(p, SKILL.TERRORIZING_ATTACK, 40)
check(not p.confirmed and p.said[#p.said] == 'Terrorizing Attack needs 70 feral points, and your monster has 40 of 80 free. It gains more as it levels.', 'over the FP budget: ' .. p.said[#p.said])

teach(p, SKILL.MAIN_JOB_WARRIOR, 10)
check(p.confirmed and p.lines[#p.lines] == 'Main Job Warrior does nothing in the Pit yet.', 'a skill with no effect yet can be taught, with a warning')

teach(p, SKILL.HP_MAX_50, 10)
teach(p, SKILL.MP_MAX_50, 10)
skills = p:findItem(OFFICIAL).data.feralSkills
check(skills[5].skillId == SKILL.MP_MAX_50 and xi.pankration.fpUsed(skills) == 23 + 17 + 8 + 8 + 5, 'five slots filled, 61 FP')
teach(p, SKILL.MP_MAX_BONUS, 10)
check(not p.confirmed and p.said[#p.said]:find('Every slot'), 'a sixth skill needs a free slot')

local poor = newPlayer(monster(10, 0), 32)
poor.items[1].data.feralSkills = emptySkills()
teach(poor, SKILL.HP_MAX_50, 10)
check(not poor.confirmed and poor.said[#poor.said]:find('My fee is 1 jetton'), 'the fee is 1 jetton')

local blank = newPlayer(monster(10, 0), 33)
blank.jettons = 5
local nothing = newItem(PLATE, { poolId = 50, level = 30, feralSkill = 0 })
call(SCREENER, blank, screenerNpc, tradeOf({ { PLATE, nothing }, { OFFICIAL, blank:findItem(OFFICIAL) } }))
check(not blank.confirmed and blank.said[#blank.said]:find('no skill I can teach'), 'a plate with no skill teaches nothing')

-----------------------------------
-- !pitskills and !pitslot
-----------------------------------
local pitskills = assert(commands.pitskills, '!pitskills registered')
p.lines = {}
pitskills.onTrigger(p)
check(p.lines[1] == 'Slot 1: Str Bonus, 23 FP, level 4.', 'list line: ' .. tostring(p.lines[1]))
check(p.lines[3] == 'Slot 3: Main Job Warrior, 8 FP, no effect in the Pit yet.', 'a waiting skill says so: ' .. tostring(p.lines[3]))
check(p.lines[6] == 'Innate: Double Attack, level 3.', 'innate costs nothing: ' .. tostring(p.lines[7]))
check(p.lines[7] == 'Feral points: 61 of 80 used, across 5 skill slots.', 'FP line: ' .. tostring(p.lines[7]))

p.distance = 20
pitskills.onTrigger(p, 'remove', '1')
check(p.lines[#p.lines] == 'Stand by an official screener in The Colosseum to remove a skill.', 'removing needs a screener nearby')
p.distance = 2
pitskills.onTrigger(p, 'remove', '6')
check(p.lines[#p.lines]:find('^Usage') and p:findItem(OFFICIAL).data.feralSkills[6].skillId == SKILL.DOUBLE_ATTACK, 'the innate skill cannot be removed')
pitskills.onTrigger(p, 'remove', '3')
check(p.menu and p.menu.title == 'Remove Main Job Warrior? Only another plate can teach it again.', 'removing asks first')
pick(p, 'Keep it')
check(p:findItem(OFFICIAL).data.feralSkills[3].skillId == SKILL.MAIN_JOB_WARRIOR, 'Keep it keeps it')
pitskills.onTrigger(p, 'remove', '3')
pick(p, 'Remove it')
check(p:findItem(OFFICIAL).data.feralSkills[3].skillId == 0 and p.lines[#p.lines] == 'Main Job Warrior is gone from slot 3.', 'Remove it empties the slot')
pitskills.onTrigger(p, 'remove', '3')
check(p.lines[#p.lines] == 'Slot 3 is empty.', 'an empty slot says so')

teach(p, SKILL.MP_MAX_BONUS, 10)
check(p:findItem(OFFICIAL).data.feralSkills[3].skillId == SKILL.MP_MAX_BONUS, 'the freed slot takes the next skill')

local pitslot = assert(commands.pitslot, '!pitslot registered')
p.jettons = 4999
pitslot.onTrigger(p)
check(p.lines[#p.lines] == 'That costs 5000 jettons, and you have 4999.' and p.vars[xi.pankration.vars.EXTRA_SLOT] == nil, 'the extra slot costs 5000 jettons')
p.distance = 20
p.jettons = 6000
pitslot.onTrigger(p)
check(p.lines[#p.lines]:find('Stand by Zandjarl') and p.jettons == 6000, 'it is bought from Zandjarl')
p.distance = 2
pitslot.onTrigger(p)
check(p.jettons == 1000 and xi.pankration.hasExtraSlot(p) and p.lines[#p.lines]:find('slot 7'), 'Zandjarl sells the extra slot')
pitslot.onTrigger(p)
check(p.jettons == 1000 and p.lines[#p.lines]:find('already have'), 'it is bought once')

teach(p, SKILL.WIND_BONUS_ICE_PENALTY, 10)
skills = p:findItem(OFFICIAL).data.feralSkills
check(p.confirmed and skills[7].skillId == SKILL.WIND_BONUS_ICE_PENALTY, 'a sixth skill goes in the extra slot')
p.lines = {}
pitskills.onTrigger(p)
check(p.lines[7]:find('^Extra slot: Wind Bonus Ice Penalty') and p.lines[8]:find('across 6 skill slots'), 'the list shows the extra slot: ' .. tostring(p.lines[6]))

-----------------------------------
-- Skills in a match
-----------------------------------
-- Slots now: 1 Str Bonus 4, 2 Str +25, 3 MP Max Bonus, 4 HP Max +50, 5 MP Max +50, 6 Double Attack 3 (innate), 7 Wind Bonus Ice Penalty.
-- Add Poisoning Attack and Instant Protect in place of the two MP skills, so every kind is in the cage.
skills[3] = { skillId = SKILL.POISONING_ATTACK, level = 50 }
skills[5] = { skillId = SKILL.INSTANT_PROTECT, level = 10 }
p.jettons = 100

local match, ally, foe = startMatch(p, { 0, 1, 1, 1, 7, 7 })
check(ally.stats.STR == 16 + 25 and ally.stats.HP == 50, 'Str Bonus at level 4 (+16) and Str +25 add up, and HP +50 is on: STR ' .. tostring(ally.stats.STR))
check(ally.stats.DOUBLE_ATTACK and ally.stats.DOUBLE_ATTACK > 0 and ally.stats.WIND_MEVA and ally.stats.WIND_MEVA > 0 and ally.stats.ICE_MEVA < 0, 'innate and extra-slot skills count in a match')
check(ally.healthUpdates == 1 and ally.hp == 500 and ally.mp == 100, 'HP and MP mods refill the monster')
check(ally.effects.PROTECT and ally.effects.PROTECT.power == 30 and ally.effects.PROTECT.duration == xi.pankration.ROUND_SECONDS + 10, 'Instant Protect at level 10 (Protect 30) is up for the whole round')
check(ally.mods[xi.mobMod.ADD_EFFECT] == 1 and foe.mods[xi.mobMod.ADD_EFFECT] == 0, 'only your monster gets added effects')
local foeSkills = 0
for k, v in pairs(foe.stats or {}) do if k ~= 'ATTP' and k ~= 'DEFP' and v ~= 0 then foeSkills = foeSkills + 1 end end
check(foeSkills == 0, 'the opponent has no skills (its attack and defense come from its temper)')

local before = #added
nextRandom = { 1 }
local onAdded = xi.zones.The_Colosseum.mobs[xi.pankration.PIT_MONSTER].onAdditionalEffect
local a, b, c = onAdded(ally, foe, 100)
check(#added == before + 1 and added[#added][1] == 'status' and added[#added][2].effectId == 'POISON' and added[#added][2].chance == 15 and c == 'POISON', 'a hit can poison at 15% (level 50)')
check(select('#', onAdded(foe, ally, 100)) == 3 and #added == before + 1, 'the opponent\'s hits add nothing')

foe:die()
local leftover = 0
for k, v in pairs(ally.stats) do if v ~= 0 then leftover = leftover + 1 end end
check(leftover == 0, 'no mod is left on the reused cage slot')
check(ally.effects.PROTECT == nil and ally.mods[xi.mobMod.ADD_EFFECT] == 0 and xi.pankration.addedEffects[ally.id] == nil, 'buffs and added effects come off')
skills = p:findItem(OFFICIAL).data.feralSkills
check(skills[1].level == 5 and skills[2].level == 0 and skills[3].level == 50 and skills[6].level == 4 and skills[5].level == 11, 'leveling skills gain one a match, up to 50')
local found = false
for _, line in ipairs(p.lines) do
    if line:find('feral skills gained a level') then found = true end
end
check(found, 'the trainer hears that the skills leveled')
call(KAHEEMA .. '.onTrigger', p, npc)

-- Teaching is refused while a match runs
startMatch(p, { 0, 1, 1, 1, 7, 7 })
teach(p, SKILL.MP_MAX_50, 10)
check(not p.confirmed and p.said[#p.said]:find('in the cage'), 'no teaching during a match')

-- Every added effect kind reaches its helper
xi.pankration.runAddedEffect(ally, foe, xi.pankration.skillEffect(SKILL.DISPELLING_ATTACK, 0))
check(added[#added][1] == 'dispel', 'Dispelling Attack dispels')
xi.pankration.runAddedEffect(ally, foe, xi.pankration.skillEffect(SKILL.ADDITIONAL_FIRE_DAMAGE, 50))
check(added[#added][1] == 'damage' and added[#added][2].magicalElement == 'FIRE' and added[#added][2].basePower == 40, 'Additional Fire Damage hits for 40 fire')
xi.pankration.runAddedEffect(ally, foe, xi.pankration.skillEffect(SKILL.DRAINING_ATTACK, 50))
check(added[#added][2].drainHP and added[#added][2].animation == 'HP_DRAIN', 'Draining Attack drains HP')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
