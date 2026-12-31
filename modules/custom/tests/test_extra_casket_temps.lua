-- luajit modules/custom/tests/test_extra_casket_temps.lua   (from the server folder)
-- (2026-12-24, Xombie in Palborough Mines; Hurami: yes) The launcher's "Blue caskets hold everyday items" covers the extra
-- caskets too. Off (the era): a blue extra casket holds temporary items from the game's own list for the monster's level,
-- and they go to whoever opens it. On: everyday items into the treasure pool, as before. Brown and golden caskets do not
-- change. Runs the real extra_caskets.lua on stand-ins.
local pass, fail = 0, 0
local function check(ok, what) if ok then pass = pass + 1 else fail = fail + 1 print('FAIL: ' .. what) end end

local ZONE = { WEST_RONFAURE = 100, VALKURM_DUNES = 103, JUGNER_FOREST = 104, QUFIM_ISLAND = 126, EASTERN_ALTEPA_DESERT = 114, CAPE_TERIGGAN = 113 }
-- one distinct item per list, so the list a casket drew from can be read off its items
local LISTS = {
    [100] = { temps = { { itemId = 1001, weight = 1 }, { itemId = 1002, weight = 1 }, { itemId = 1003, weight = 1 } } },
    [103] = { temps = { { itemId = 1031, weight = 1 }, { itemId = 1032, weight = 1 }, { itemId = 1033, weight = 1 } } },
    [104] = { temps = { { itemId = 1041, weight = 1 }, { itemId = 1042, weight = 1 }, { itemId = 1043, weight = 1 } } },
    [126] = { temps = { { itemId = 1261, weight = 1 }, { itemId = 1262, weight = 1 }, { itemId = 1263, weight = 1 } } },
    [114] = { temps = { { itemId = 1141, weight = 1 }, { itemId = 1142, weight = 1 }, { itemId = 1143, weight = 1 } } },
    [113] = { temps = { { itemId = 1131, weight = 1 }, { itemId = 1132, weight = 1 }, { itemId = 1133, weight = 1 } } },
}

local floats, picks, countPick            -- what the next random numbers are
local function freshWorld(setting, lists)
    local overrides, commands = {}, {}
    Module = { new = function() return { addOverride = function(_, name, fn) overrides[name] = fn end } end }
    package.loaded['modules/module_utils'] = true
    package.loaded['scripts/globals/caskets'] = true
    package.loaded['modules/custom/lua/casket_loot_custom'] = {
        cosmetics = { 901 },
        blue = { [5] = { { 11, 1 } }, [20] = { { 12, 1 } }, [75] = { { 13, 1 } } },
        brown = { [5] = { { 21, 1 } }, [20] = { { 22, 1 } }, [75] = { { 23, 1 } } },
    }
    for level = 10, 75, 5 do
        local c = package.loaded['modules/custom/lua/casket_loot_custom']
        c.blue[level] = c.blue[level] or { { 12, 1 } }
        c.brown[level] = c.brown[level] or { { 22, 1 } }
    end
    xi = {
        objType = { PC = 1, NPC = 2 }, status = { NORMAL = 0 }, effect = { INVISIBLE = 69 }, job = { MON = 23 },
        item = { POTION = 4112, HI_POTION = 4116, X_POTION = 4120 }, inv = { TEMP_ITEMS = 3 },
        caskets = {}, animationString = {}, zone = ZONE,
        settings = { main = { CASKET_DROP_RATE = 1, BLUE_CASKET_ITEMS = setting } },
        module = { registerCommand = function(name, cmd) commands[name] = cmd end },
        casket_loot = lists ~= false and { casketItems = lists or LISTS } or nil,
        itemUtils = { pickItemRandom = function(pool)
            picks = picks + 1
            return pool[((picks - 1) % #pool) + 1].itemId
        end },
    }
    utils = { randomEntry = function(t) return t[countPick or 1] end, clamp = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end }
    floats, picks, countPick = { 1, 1 }, 0, nil       -- not golden, not brown: a blue casket
    math.randomFloat = function() return table.remove(floats, 1) or 1 end
    math.randomInt = function(a) return a end
    GetSystemTime = function() return 100 end
    super = function() end
    BotIsBot = function() return false end
    return overrides, commands
end

local function person(id, level)
    local p = { printed = {}, treasure = {}, temps = {}, has = {}, gil = 0, refuse = {} }
    p.getID = function() return id end
    p.getObjType = function() return xi.objType.PC end
    p.hasItem = function(_, item, where) return where == 3 and p.has[item] == true end
    p.getLeaderID = function() return id end
    p.printToPlayer = function(_, text) p.printed[#p.printed + 1] = text end
    p.addTreasure = function(_, item) p.treasure[#p.treasure + 1] = item end
    p.delStatusEffect = function() end
    p.isPC = function() return true end
    p.getMainJob = function() return 1 end
    p.getMainLvl = function() return level end
    p.getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end
    p.getZoneID = function() return 143 end
    p.addGil = function(_, g) p.gil = p.gil + g end
    p.getAlliance = function() return { p } end
    return p
end

local function world(setting, level, lists)
    local overrides, commands = freshWorld(setting, lists)
    local spawned
    local zone = { getName = function() return 'Palborough_Mines' end, insertDynamicEntity = function(_, def)
        local npc = { vars = {}, def = def }
        npc.getLocalVar = function(_, k) return npc.vars[k] or 0 end
        npc.setLocalVar = function(_, k, v) npc.vars[k] = v end
        npc.getZoneID = function() return 143 end
        npc.getID = function() return 100 end
        npc.getPos = function() return { x = def.x, y = def.y, z = def.z } end
        npc.clearTimerQueue = function() npc.timers = {} end
        for _, f in ipairs({ 'setModelId', 'setAnimationSub', 'setStatus', 'entityAnimationPacket', 'timer', 'setUntargetable' }) do
            npc[f] = function() end
        end
        npc.timers = {}
        function npc:timer(delay, action)
            self.timers[delay] = action
        end
        spawned = npc
        return npc
    end }
    dofile('modules/custom/lua/extra_caskets.lua')
    local p = person(1, level)
    p.getZone = function() return zone end
    npcUtil = { giveTempItem = function(who, item)
        if who.refuse[item] then return false end
        who.temps[#who.temps + 1] = item
        who.has[item] = true
        return true
    end }
    return p, commands, function() return spawned end, overrides
end

local function temps(npc) return { npc.vars.TEMP1 or 0, npc.vars.TEMP2 or 0, npc.vars.TEMP3 or 0 } end
local function said(p, words)
    for _, line in ipairs(p.printed) do
        if line:find(words, 1, true) then return true end
    end
    return false
end
local function items(npc) return { npc.vars.ITEM1 or 0, npc.vars.ITEM2 or 0, npc.vars.ITEM3 or 0, npc.vars.ITEM4 or 0 } end
local function sum(t) local n = 0 for _, v in ipairs(t) do if v > 0 then n = n + 1 end end return n end

-------------------------------------------------- off (the era): a blue extra casket holds temporary items
do
    local p, commands, casket = world(0, 12)
    commands['extracasket'].onTrigger(p)
    local npc = casket()
    check(npc ~= nil and npc.def.look == 965, 'off: a blue casket appeared')
    check(sum(temps(npc)) == 1 and npc.vars.TEMP1 == 1001, 'off: it holds one temporary item of the level 12 list (got ' .. table.concat(temps(npc), ',') .. ')')
    check(sum(items(npc)) == 0, 'off: and no everyday item')
    check((npc.vars.GIL or 0) > 0, 'off: the gil is still there')

    npc.def.onTrigger(p, npc)
    check(#p.temps == 1 and p.temps[1] == 1001, 'off: opening gives the temporary item to the opener')
    check(#p.treasure == 0, 'off: nothing goes to the treasure pool')
    check(p.gil > 0, 'off: the gil is paid')
    check(npc.vars.OPENED == 1, 'off: the casket is open')
    check(not said(p, 'stays behind') and not said(p, 'stay behind'), 'off: nothing is said about an item staying behind when all were taken')

    -- a second touch gives nothing twice
    npc.def.onTrigger(p, npc)
    check(#p.temps == 1 and #p.treasure == 0, 'off: a second touch gives nothing again')
end

-------------------------------------------------- three different items when the casket holds three
do
    local p, commands, casket = world(0, 12)
    countPick = 2            -- TEMP_COUNTS[2] = 3
    commands['extracasket'].onTrigger(p)
    local npc = casket()
    local t = temps(npc)
    check(sum(t) == 3 and t[1] ~= t[2] and t[2] ~= t[3] and t[1] ~= t[3], 'off: three different temporary items (got ' .. table.concat(t, ',') .. ')')
    npc.def.onTrigger(p, npc)
    check(#p.temps == 3, 'off: all three reach the opener')
end

-------------------------------------------------- a list with one item cannot give the same one twice
do
    local one = {}
    for id in pairs(LISTS) do one[id] = { temps = { { itemId = 7000 + id, weight = 1 } } } end
    local p, commands, casket = world(0, 12, one)
    countPick = 2
    commands['extracasket'].onTrigger(p)
    local t = temps(casket())
    check(sum(t) == 1 and t[1] == 7100, 'off: a one-item list gives that item once, not three times (got ' .. table.concat(t, ',') .. ')')
end

-------------------------------------------------- the list follows the monster's level
for _, case in ipairs({ { 1, 1001 }, { 14, 1001 }, { 15, 1031 }, { 24, 1031 }, { 25, 1041 }, { 39, 1041 }, { 40, 1261 }, { 49, 1261 },
                        { 50, 1141 }, { 59, 1141 }, { 60, 1131 }, { 75, 1131 }, { 99, 1131 } }) do
    local p, commands, casket = world(0, case[1])
    commands['extracasket'].onTrigger(p)
    check(casket().vars.TEMP1 == case[2], 'off: level ' .. case[1] .. ' draws from list ' .. case[2] .. ' (got ' .. tostring(casket().vars.TEMP1) .. ')')
end

-------------------------------------------------- a split list (tempsLow / tempsHi) is read by level too
do
    local split = {}
    for id, entry in pairs(LISTS) do split[id] = entry end
    split[114] = { tempsLow = { { itemId = 501, weight = 1 } }, tempsHi = { { itemId = 502, weight = 1 } } }
    local p, commands, casket = world(0, 50, split)
    commands['extracasket'].onTrigger(p)
    check(casket().vars.TEMP1 == 501, 'off: a split list, level 50: the low half')
    p, commands, casket = world(0, 55, split)
    commands['extracasket'].onTrigger(p)
    check(casket().vars.TEMP1 == 502, 'off: a split list, level 55: the high half')
end

-------------------------------------------------- one the opener already carries stays behind, and a line says so
do
    local p, commands, casket = world(0, 12)
    countPick = 2
    commands['extracasket'].onTrigger(p)
    local npc = casket()
    p.has[npc.vars.TEMP2 or -1] = true
    npc.def.onTrigger(p, npc)
    check(#p.temps == 2, 'off: the two the opener does not carry are given')
    check(said(p, 'One temporary item stays behind'), 'off: a line says one stayed behind (' .. table.concat(p.printed, ' | ') .. ')')
    check(p.gil > 0, 'off: the gil still comes')
end
do
    local p, commands, casket = world(0, 12)
    countPick = 2
    commands['extracasket'].onTrigger(p)
    local npc = casket()
    p.refuse[npc.vars.TEMP1 or -1], p.refuse[npc.vars.TEMP3 or -2] = true, true        -- the game refuses them
    npc.def.onTrigger(p, npc)
    check(#p.temps == 1 and said(p, '2 temporary items stay behind'), 'off: two refused: one given, a line for the two (' .. table.concat(p.printed, ' | ') .. ')')
end

-- Retry only unclaimed temporary slots, within the casket's original lifetime.
do
    local p, commands, casket = world(0, 12)
    local bonuses = 0
    xi.caskets.givePotion = function()
        bonuses = bonuses + 1
    end

    countPick = 2
    commands['extracasket'].onTrigger(p)
    local npc = casket()
    local held, refused = npc.vars.TEMP1, npc.vars.TEMP2
    p.has[held], p.refuse[refused] = true, true
    npc.def.onTrigger(p, npc)
    local gil = p.gil
    check(sum(temps(npc)) == 2 and #p.temps == 1, 'only the successful temporary slot is cleared')
    check(not npc.timers[4000], 'no early removal while rewards are still available')
    local visitor = person(2, 12)
    npc.def.onTrigger(visitor, npc)
    check(#visitor.temps == 0 and sum(temps(npc)) == 2, 'another party cannot take the leftovers')
    p.refuse[refused] = nil
    npc.def.onTrigger(p, npc)
    check(#p.temps == 2 and p.temps[2] == refused and sum(temps(npc)) == 1, 'the opener can retry after a refusal')
    visitor.getLeaderID = p.getLeaderID
    npc.def.onTrigger(visitor, npc)
    check(#visitor.temps == 1 and visitor.temps[1] == held and sum(temps(npc)) == 0, 'an eligible party member takes the last item')
    npc.def.onTrigger(p, npc)
    check(p.gil == gil and visitor.gil == 0 and bonuses == 1 and #p.temps == 2, 'no repeated gil, potion or cleared item')
    check(npc.timers[4000] ~= nil, 'the empty casket fades as before')
end

do
    local p, commands, casket = world(0, 12)
    commands['extracasket'].onTrigger(p)
    local npc = casket()
    p.has[npc.vars.TEMP1] = true
    npc.def.onTrigger(p, npc)
    npc.timers[180000](npc)
    p.has = {}
    npc.def.onTrigger(p, npc)
    check(npc.vars.GONE == 1 and #p.temps == 0, 'a skipped item still expires with the original casket')
end

-------------------------------------------------- on: everyday items into the pool, as before
do
    local p, commands, casket = world(1, 12)
    commands['extracasket'].onTrigger(p)
    local npc = casket()
    check(npc.def.look == 965 and sum(items(npc)) == 1 and sum(temps(npc)) == 0, 'on: a blue casket holds an everyday item and no temporary one')
    p.printed = {}
    npc.def.onTrigger(p, npc)
    check(#p.treasure == 1 and #p.temps == 0 and p.gil > 0, 'on: the item goes to the treasure pool, the gil to the opener')
    check(#p.printed == 1 and said(p, 'gil inside'), 'on: only the gil line (' .. table.concat(p.printed, ' | ') .. ')')
end

-------------------------------------------------- the setting missing or odd counts as off, as in casket_tweaks.lua
for _, setting in ipairs({ 'nil', 0, '0', 2, 'yes' }) do
    local p, commands, casket = world(setting ~= 'nil' and setting or nil, 12)
    commands['extracasket'].onTrigger(p)
    check(sum(temps(casket())) == 1, 'setting ' .. tostring(setting) .. ' is off: temporary items')
end
for _, setting in ipairs({ 1, '1' }) do
    local p, commands, casket = world(setting, 12)
    commands['extracasket'].onTrigger(p)
    check(sum(temps(casket())) == 0 and sum(items(casket())) == 1, 'setting ' .. tostring(setting) .. ' (' .. type(setting) .. ') is on: everyday items')
end

-------------------------------------------------- no list to take from: everyday items, never an empty casket
do
    local p, commands, casket = world(0, 12, false)          -- the game's lists are not loaded
    commands['extracasket'].onTrigger(p)
    check(sum(temps(casket())) == 0 and sum(items(casket())) == 1, 'off, no lists: everyday items instead of an empty casket')
    p, commands, casket = world(0, 12, {})                   -- loaded, but without the area
    commands['extracasket'].onTrigger(p)
    check(sum(temps(casket())) == 0 and sum(items(casket())) == 1, 'off, the area is missing: everyday items')
    p, commands, casket = world(0, 12, { [100] = { temps = {} } })
    commands['extracasket'].onTrigger(p)
    check(sum(temps(casket())) == 0 and sum(items(casket())) == 1, 'off, an empty list: everyday items')
end

-------------------------------------------------- brown and golden caskets do not follow the switch
do
    local p, commands, casket = world(0, 12)
    floats = { 1, 0 }                    -- not golden, brown
    commands['extracasket'].onTrigger(p)
    local npc = casket()
    check(npc.def.look == 966 and sum(items(npc)) == 1 and npc.vars.ITEM1 == 22 and sum(temps(npc)) == 0, 'off: a brown casket keeps its weapons and armour')
    p, commands, casket = world(0, 12)
    floats = { 0 }                       -- golden
    commands['extracasket'].onTrigger(p)
    npc = casket()
    check(npc.def.look == 969 and npc.vars.ITEM1 == 901 and sum(temps(npc)) == 0, 'off: a golden casket keeps its costume piece')
end

-------------------------------------------------- a monster's casket (not the GM command) follows the switch too
do
    local p, _, casket, overrides = world(0, 12)
    local mob = { getMaster = function() return nil end, getZone = function() return p.getZone() end,
                  getPos = function() return { x = 1, y = 2, z = 3, rot = 0 } end, getMainLvl = function() return 30 end }
    p.hasStatusEffect = function() return false end
    xi.effect.PROWESS_CASKET_RATE = nil
    floats = { 0, 1, 1 }                 -- the drop roll passes, then not golden, not brown
    overrides['xi.mob.onMobDeathEx'](mob, p, true, false)
    local npc = casket()
    check(npc ~= nil and npc.vars.TEMP1 == 1041, 'off: a level 30 monster in Palborough leaves temporary items of the level 30 list (got ' .. tostring(npc and npc.vars.TEMP1) .. ')')
end

-------------------------------------------------- another party still cannot open it
do
    local p, commands, casket = world(0, 12)
    commands['extracasket'].onTrigger(p)
    local npc = casket()
    local stranger = person(9, 12)
    npc.def.onTrigger(stranger, npc)
    check(#stranger.temps == 0 and npc.vars.OPENED ~= 1, 'off: another party gets nothing and the casket stays shut')
end

-- Let the real bot controller open the dynamic casket and pay the rewards.
for _, setting in ipairs({ 0, 1 }) do
    local p, commands, casket = world(setting, 12)
    local clock = 100
    GetSystemTime = function() return clock end
    BotIsBot = function(id) return id == p:getID() end
    BotStop = function() end
    BotHeal = function() return true end
    GetItemFlagsByID = function() return 0 end
    xi.itemFlag = { RARE = 1, EXCLUSIVE = 2 }
    p.getName = function() return 'Testbot' end
    p.getNotorietyList = function() return {} end
    p.getHP = function() return 100 end
    p.getFreeSlotsCount = function() return 5 end
    p.checkDistance = function() return 1 end
    p.lookAt = function() end
    p.isEngaged = function() return false end
    p.isDead = p.isEngaged
    p.hasPreventActionEffect = p.isEngaged
    p.addTempItem = npcUtil.giveTempItem
    p.addItem = function(_, item)
        p.treasure[#p.treasure + 1] = item
        return true
    end

    dofile('modules/custom/lua/bots_caskets.lua')
    countPick = setting == 0 and 2 or 1
    commands['extracasket'].onTrigger(p)
    local npc = casket()
    local expected = setting == 0 and temps(npc) or items(npc)
    for _, seconds in ipairs({ 100, 104, 106, 120 }) do
        clock = seconds
        xi.bots.caskets.tick(p, {})
    end

    check(npc.vars.GONE == 1 and p.gil > 0 and p.gil == npc.vars.GIL, 'bot removes the chest and receives gil exactly once')
    if setting == 0 then
        check(#p.temps == 3 and #p.treasure == 0 and sum(temps(npc)) == 0, 'bot collects all three temporary slots once')
        check(p.has[expected[1]] and p.has[expected[2]] and p.has[expected[3]], 'bot receives the rolled temporary items')
    else
        check(#p.temps == 0 and #p.treasure == 1 and p.treasure[1] == expected[1], 'bot keeps the everyday reward')
    end

    p.getAlliance = function() return { p, person(2, 12) } end
    commands['extracasket'].onTrigger(p)
    check(not casket().vars['[bots-caskets]SERIAL'], 'a party with a player keeps control of its casket')
end

-- A monster drops a blue chest for two bots. The nearest bot works on it
-- while both brains tick. A player can also join between opening and payout.
for _, mode in ipairs({ 'bots', 'mixed', 'joined' }) do
    local leader, _, casket, hooks = world(0, 12)
    local worker, player = person(2, 12), person(3, 12)
    local party = { leader, worker }
    if mode == 'mixed' then party[3] = player end
    local clock = 100
    GetSystemTime = function() return clock end
    BotIsBot = function(id) return id == 1 or id == 2 end
    BotStop = function() end
    BotHeal = function() return true end
    GetItemFlagsByID = function() return 0 end
    xi.itemFlag = { RARE = 1, EXCLUSIVE = 2 }
    player.getLeaderID = leader.getLeaderID
    for _, bot in ipairs({ leader, worker }) do
        bot.getName = function(self) return 'Bot' .. self:getID() end
        bot.getLeaderID = leader.getLeaderID
        bot.getAlliance = function() return party end
        bot.getNotorietyList = function() return {} end
        bot.getHP = function() return 100 end
        bot.checkDistance = function(self) return self == worker and 1 or 2 end
        bot.lookAt = function() end
        bot.isEngaged = function() return false end
        bot.isDead, bot.hasPreventActionEffect, bot.hasStatusEffect = bot.isEngaged, bot.isEngaged, bot.isEngaged
        bot.addTempItem = npcUtil.giveTempItem
    end

    dofile('modules/custom/lua/bots_caskets.lua')
    local mob = { getMaster = function() end, getZone = leader.getZone,
        getPos = leader.getPos, getMainLvl = function() return 30 end }
    floats, countPick = { 0, 1, 1 }, 2
    hooks['xi.mob.onMobDeathEx'](mob, leader, true, false)
    local npc = assert(casket())
    local loot, gil = temps(npc), npc.vars.GIL
    check(sum(loot) == 3 and gil > 0 and npc.def.look == 965, mode .. ': monster rolled a blue chest with three temporary items')
    local function tick(seconds)
        clock = seconds
        xi.bots.caskets.tick(leader, {})
        xi.bots.caskets.tick(worker, {})
    end

    leader.has[loot[1]], leader.refuse[loot[2]] = true, true
    tick(100)
    tick(104)
    if mode == 'joined' then
        check(npc.vars.OPENED == 1 and worker.gil == 0, 'the bots opened the chest but have not been paid')
        party[3] = player
    end

    tick(106)
    tick(120)
    if mode == 'bots' then
        check(#leader.temps == 1 and leader.temps[1] == loot[3], 'leader takes the one item it can accept')
        check(#worker.temps == 2 and worker.has[loot[1]] and worker.has[loot[2]], 'second bot gets duplicate and refused items')
        check(leader.gil == 0 and worker.gil == gil, 'nearest worker gets the rolled gil only once')
        check(sum(temps(npc)) == 0 and npc.vars.GONE == 1, 'all slots cleared and chest removed')
    else
        check(#leader.temps + #worker.temps == 0 and leader.gil + worker.gil == 0, mode .. ': bots take nothing')
        check(sum(temps(npc)) == 3 and npc.vars.OPENED ~= 1 and npc.vars.GONE ~= 1, mode .. ': chest is available for the player')
        npc.def.onTrigger(player, npc)
        npc.def.onTrigger(player, npc)
        tick(130)
        check(#player.temps == 3 and player.has[loot[1]] and player.has[loot[2]] and player.has[loot[3]] and player.gil == gil,
            mode .. ': player collects all three rolled items and gil exactly once')
    end
end

print(('%d passed, %d failed'):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
