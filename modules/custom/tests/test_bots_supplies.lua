-- (2026-12-05) bot learning and job supplies: the scroll buy without the per-visit cap, Corsair roll learning with
-- "Spells from scrolls" off and on, the ninja tools derived from the ninjutsu a bot knows, and free supplies only for a
-- bot in a real player's party. The real bots_party.lua and bots_live_fixes.lua are loaded with stand-ins for the engine.
--   luajit test_bots_supplies.lua <server root>
local SERVER = assert(arg[1], 'usage: test_bots_supplies.lua <server root>')
local LUA = SERVER .. '/modules/custom/lua'
package.path = SERVER .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local clock = 100000
os.time = function() return clock end
local logs = {}
print = function(s) logs[#logs + 1] = tostring(s) end

dofile(SERVER .. '/scripts/globals/gambits.lua')
xi = rawget(_G, 'xi') or {}
xi.recast = { ABILITY = 1 }
xi.magic = { spell = {} }
xi.objType = { PC = 1, MOB = 2 }
xi.effectFlag = { ERASABLE = 2 }
xi.squad = { profileFor = function() return {} end }
xi.job = { WAR = 1, WHM = 3, NIN = 13, RNG = 11, BRD = 10, COR = 17 }
xi.inv = { INVENTORY = 0, MOG_SAFE = 1, STORAGE = 2, TEMPITEMS = 3, MOG_LOCKER = 4, MOG_SATCHEL = 5, MOG_SACK = 6, MOG_CASE = 7,
    WARDROBE = 8, MOG_SAFE_2 = 9, WARDROBE_2 = 10, WARDROBE_3 = 11, WARDROBE_4 = 12, WARDROBE_5 = 13, WARDROBE_6 = 14,
    WARDROBE_7 = 15 }
xi.slot = { RANGED = 2, AMMO = 3 }
xi.msg = { channel = { SYSTEM_3 = 29 } }
xi.item = { SHIHEI = 1179, FIRE_CARD = 2176, ICE_CARD = 2177, WIND_CARD = 2178, EARTH_CARD = 2179, THUNDER_CARD = 2180,
    WATER_CARD = 2181, LIGHT_CARD = 2182, DARK_CARD = 2183 }
xi.jobAbility = {}
for line in io.lines(SERVER .. '/scripts/enum/job_ability.codegen.lua') do
    local k, v = line:match('^%s*([%u_]+_ROLL)%s*=%s*(%d+)')
    if k then xi.jobAbility[k] = tonumber(v) end
end
for line in io.lines(SERVER .. '/scripts/enum/item.lua') do
    local k, v = line:match('^%s*([%u_]+_DIE)%s*=%s*(%d+)')
    if k then xi.item[k] = tonumber(v) end
end

-- spells: [id] = { levels by job, tool }
local SPELLS = {}
for id = 100, 107 do SPELLS[id] = { lv = { [3] = 20 + (id - 100) }, tool = 0 } end -- WHM 20-27 (from scrolls: 18+)
SPELLS[320] = { lv = { [13] = 15 }, tool = 1161 }   -- Katon: Ichi
SPELLS[321] = { lv = { [13] = 40 }, tool = 1161 }   -- Katon: Ni (same tool)
SPELLS[323] = { lv = { [13] = 15 }, tool = 1164 }   -- Hyoton: Ichi
SPELLS[338] = { lv = { [13] = 12 }, tool = 1179 }   -- Utsusemi: Ichi (Shihei: its own stack)
SPELLS[341] = { lv = { [13] = 48 }, tool = 1182 }   -- Jubaku: Ichi, above its level
GetSpell = function(id)
    local s = SPELLS[id]
    if not s then return nil end
    return { getLevel = function(_, job) return s.lv[job] or 255 end, getMPCost = function() return s.tool end }
end
GetAbility = function() return nil end
GetItemByID = function() return { getBasePrice = function() return 1000 end } end
GetReadOnlyItem = function() return { getBasePrice = function() return 2000 end } end
local scrollsOn = true
squadScrollsOn = function() return scrollsOn end
BotIsBot = function(id) return id >= 1000 end

local function entity(t)
    local e = { id = t.id, job = t.job or 1, lvl = t.lvl or 1, sjob = t.sjob or 0, slvl = t.slvl or 0, gil = t.gil or 0,
        spells = t.spells or {}, learned = {}, bag = {}, vars = {}, party = {}, adds = 0, freeSlots = 30 }
    function e:getID() return self.id end
    function e:getName() return string.format('Bot%d', self.id) end
    function e:getMainJob() return self.job end
    function e:getMainLvl() return self.lvl end
    function e:getSubJob() return self.sjob end
    function e:getSubLvl() return self.slvl end
    function e:getGil() return self.gil end
    function e:delGil(n) self.gil = self.gil - n end
    function e:hasSpell(id) return self.spells[id] == true end
    function e:addSpell(id) self.spells[id] = true end
    function e:hasLearnedAbility(id) return self.learned[id] == true end
    function e:addLearnedAbility(id) self.learned[id] = true end
    function e:addItem(id, n) self.bag[#self.bag + 1] = { id = id, qty = n }; self.adds = self.adds + 1 end
    function e:hasItem(id) for _, b in ipairs(self.bag) do if b.id == id then return true end end return false end
    function e:delItem(id) for i, b in ipairs(self.bag) do if b.id == id then table.remove(self.bag, i) return true end end return false end
    function e:getItems(c)
        if c ~= xi.inv.INVENTORY then return {} end
        local list = {}
        for i, b in ipairs(self.bag) do
            list[#list + 1] = { getID = function() return b.id end, getQuantity = function() return b.qty end, getSlotID = function() return i end }
        end
        return list
    end
    function e:getFreeSlotsCount() return self.freeSlots end
    function e:getEquipID() return 0 end
    function e:equipItem() end
    function e:canEquipItem() return true end
    function e:getParty() return self.party end
    function e:getPartyLeader() return self.party[1] end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:setCharVar(k, v) self.vars[k] = v end
    function e:printToPlayer(s) logs[#logs + 1] = s end
    return e
end

local function count(bot, id)
    local n = 0
    for _, b in ipairs(bot.bag) do if b.id == id then n = n + b.qty end end
    return n
end

local function nlearned(bot)
    local n = 0
    for _ in pairs(bot.learned) do n = n + 1 end
    return n
end

-- ---- bots_party.lua ------------------------------------------------------------------------------------------------
package.preload['modules/custom/lua/squad_jobs'] = function() return dofile(LUA .. '/squad_jobs.lua') end
package.preload['modules/custom/lua/squad_rulesets'] = function() error('not needed') end
local P = dofile(LUA .. '/bots_party.lua')

-- 1. scrolls: more than 2 per visit, lowest level first, the 500 gil reserve kept
local whm = entity({ id = 1001, job = 3, lvl = 30, gil = 9000 })
local n = P.buyScrolls(whm)
check(n == 5, string.format('WHM with 9000 gil buys 5 scrolls at 1500 (got %d)', n))
check(whm.gil == 1500 and whm.gil >= 500, string.format('keeps the reserve (left %d)', whm.gil))
check(whm.spells[100] and whm.spells[104] and not whm.spells[105], 'lowest level first')
whm.gil = 100000
check(P.buyScrolls(whm) == 3, 'with more gil it buys the rest (no per-visit cap)')

-- 2. rolls, switch off: learned by level, main or sub
scrollsOn = false
clock = clock + 61
local cor = entity({ id = 1002, job = 17, lvl = 20 })
P.learn(cor)
check(nlearned(cor) == 6 and cor.learned[xi.jobAbility.HEALERS_ROLL] and not cor.learned[xi.jobAbility.DRACHEN_ROLL],
    string.format('COR20, switch off: the 6 rolls up to Lv20 (got %d)', nlearned(cor)))
local subcor = entity({ id = 1003, job = 1, lvl = 40, sjob = 17, slvl = 10 })
P.learn(subcor)
check(nlearned(subcor) == 2, 'WAR/COR10: Corsair\'s and Ninja Roll')
local war = entity({ id = 1004, job = 1, lvl = 40 })
P.learn(war)
check(nlearned(war) == 0, 'no Corsair: no rolls')
check(P.buyScrolls(cor) == 0, 'switch off: nothing bought')

-- 3. rolls, switch on: P.learn grants none, the town buys the dice, a die in the bag is used
scrollsOn = true
clock = clock + 61
local cor2 = entity({ id = 1005, job = 17, lvl = 20, gil = 100000 })
P.learn(cor2)
check(nlearned(cor2) == 0, 'switch on: no roll by level')
cor2.bag[1] = { id = xi.item.NINJA_DIE, qty = 1 }
local bought = P.buyScrolls(cor2)
check(cor2.learned[xi.jobAbility.NINJA_ROLL] and not cor2:hasItem(xi.item.NINJA_DIE), 'the looted Ninja Die is used up and teaches Ninja Roll')
check(bought == 5 and nlearned(cor2) == 6, string.format('5 dice bought for the other rolls up to Lv20 (bought %d)', bought))
check(cor2.gil == 100000 - 5 * 3000, string.format('at 1.5x the base price (left %d)', cor2.gil))
check(P.buyScrolls(cor2) == 0, 'nothing bought twice')
local poor = entity({ id = 1006, job = 17, lvl = 20, gil = 3400 })
check(P.buyScrolls(poor) == 0 and poor.gil == 3400, 'a die it cannot buy and keep 500 gil: not bought')
check(P.dieUse(entity({ id = 1007, job = 17, lvl = 20 }), xi.item.PUPPETMASTER_DIE) == true, 'a die for a roll 3 levels up is kept')
-- (2026-12-27) the era levels: Puppet Roll at 23, Drachen Roll at 52
check(P.dieUse(entity({ id = 1007, job = 17, lvl = 20 }), xi.item.DRAGOON_DIE) == true, 'COR20: the Dragoon Die (Lv52) is kept for later, not sold')
check(P.dieUse(entity({ id = 1007, job = 17, lvl = 20 }), xi.item.BOLTERS_DIE) == false, 'COR20: a die of a roll above 75 is not kept')
check(P.dieUse(entity({ id = 1007, job = 17, lvl = 70 }), xi.item.BOLTERS_DIE) == true, 'COR70: within 10 levels, kept')
check(P.dieUse(entity({ id = 1007, job = 1, lvl = 70 }), xi.item.DRAGOON_DIE) == false, 'no Corsair: not kept')
local used = {}
BotUseItem = function(id, bag, slot) used[#used + 1] = slot; return true end
local cor3 = entity({ id = 1008, job = 17, lvl = 20 })
cor3.bag = { { id = 1, qty = 1 }, { id = xi.item.DARK_KNIGHT_DIE, qty = 1 } }
local r3 = P.learnDice(cor3)
check(r3 == xi.jobAbility.CHAOS_ROLL and used[1] == 2, 'with BotUseItem the die is used from its bag slot')

-- (2026-12-27, Rin) the game's own check decides: a Dragoon Die it cannot use yet does not hold up the next die
local function gameLevels(e, levels)
    function e:canLearnAbility(ab)
        if self.learned[ab] then return 444 end
        local need = levels[ab]
        local lv = (self:getMainJob() == 17 and self:getMainLvl()) or (self:getSubJob() == 17 and self:getSubLvl()) or 0
        return (need and lv >= need) and 0 or 443
    end
    return e
end
local era = { [xi.jobAbility.DRACHEN_ROLL] = 52, [xi.jobAbility.BEAST_ROLL] = 34, [xi.jobAbility.PUPPET_ROLL] = 23,
    [xi.jobAbility.CORSAIRS_ROLL] = 5 }
used = {}
local rin = gameLevels(entity({ id = 1009, job = 17, lvl = 35 }), era)
rin.bag = { { id = xi.item.DRAGOON_DIE, qty = 1 }, { id = xi.item.BEASTMASTER_DIE, qty = 1 } }
check(P.learnDice(rin) == xi.jobAbility.BEAST_ROLL and used[1] == 2, 'COR35: the Dragoon Die waits, the Beastmaster Die is used')
used = {}
rin.learned[xi.jobAbility.BEAST_ROLL] = true
check(P.learnDice(rin) == nil and #used == 0, 'COR35: only the Dragoon Die left, nothing is used')
rin.lvl = 52
check(P.learnDice(rin) == xi.jobAbility.DRACHEN_ROLL and used[1] == 1, 'COR52: now the Dragoon Die is used')
BotUseItem = nil

-- switch off: the game's levels too (Puppet Roll at 23 learned, Drachen Roll at 35 not)
scrollsOn = false
clock = clock + 61
local cor5 = gameLevels(entity({ id = 1014, job = 17, lvl = 35 }), era)
P.learn(cor5)
check(cor5.learned[xi.jobAbility.PUPPET_ROLL] and cor5.learned[xi.jobAbility.BEAST_ROLL] and not cor5.learned[xi.jobAbility.DRACHEN_ROLL],
    'COR35, switch off: Puppet Roll and Beast Roll, not Drachen Roll')
scrollsOn = true

-- ---- bots_live_fixes.lua -------------------------------------------------------------------------------------------
local L = { FEATURES = {}, extended = {} }
function L.mode(f) return L.FEATURES[f] or 'off' end
function L.log(f, s) logs[#logs + 1] = string.format('[bots-live] %s: %s', f, s) end
function L.extend(tbl, key, name, fn)
    local orig = tbl[key]
    tbl[key] = function(...) return fn(orig, ...) end
end
package.preload['modules/custom/lua/bots_live'] = function() return L end
package.preload['modules/custom/lua/bots_bcnm'] = function() return nil end
package.preload['modules/custom/lua/bots_ammo'] = function() return nil end
local GR = { check = function() end, useful = function() return false end, reserve = function() return 0 end }
package.preload['modules/custom/lua/bots_gear'] = function() return GR end
xi.bots.onTick = function() end
dofile(LUA .. '/bots_live_fixes.lua')
check(L.mode('jobtools') == 'on' and L.SUPPLY_DEFAULT == 'stocked', 'jobtools on, world default stocked')

-- 4. the tools from the ninjutsu it knows
local nin = entity({ id = 1010, job = 13, lvl = 40, gil = 100000, spells = { [320] = true, [321] = true, [323] = true, [338] = true, [341] = true } })
local tools = L.jobTools(nin)
local ids = {}
for _, t in ipairs(tools) do ids[#ids + 1] = t.id end
table.sort(ids)
check(#ids == 2 and ids[1] == 1161 and ids[2] == 1164, string.format('NIN40: Uchitake and Tsurara, once each (got %s)', table.concat(ids, ',')))
local wnin = entity({ id = 1011, job = 1, lvl = 40, sjob = 13, slvl = 10, spells = { [320] = true } })
check(#L.jobTools(wnin) == 0, 'WAR/NIN10: no tools')
local cor4 = entity({ id = 1012, job = 17, lvl = 40 })
check(#L.jobTools(cor4) == 8, 'COR40: the 8 Quick Draw cards')
check(#L.jobTools(entity({ id = 1013, job = 17, lvl = 39 })) == 0, 'COR39: no cards')
check(L.keepsSupply(nin, 1161) == true and L.keepsSupply(nin, 1182) == false, 'its tools are kept, others not')

-- 5. stocked: a bot with other bots buys its tools with its gil
local botLeader = entity({ id = 1020, job = 1, lvl = 40 })
nin.party = { botLeader, nin }
L.restockSupplies(nin)
check(count(nin, 1179) == 99 and count(nin, 1161) == 24 and count(nin, 1164) == 24, 'stocked: Shihei to 99, tools to 24')
check(nin.gil == 100000 - 99 * 124 - 24 * 30 * 2, string.format('stocked: paid at NPC prices (left %d)', nin.gil))

-- 6. free: only in a real player's party, by the player's choice
local player = entity({ id = 50 })
local nin2 = entity({ id = 1021, job = 13, lvl = 40, gil = 1000, spells = { [320] = true, [338] = true } })
nin2.party = { player, nin2 }
check(L.supplyMode(nin2) == 'stocked', 'a real player\'s party, var unset: the world default (stocked)')
L.suppliesCommand(player, 'job', 'free')
check(player.vars.BOTS_SUPPLIES == 1 and L.supplyMode(nin2) == 'free', '!bots supplies job free sets the var: free')
L.restockSupplies(nin2)
check(count(nin2, 1179) == 99 and count(nin2, 1161) == 24 and nin2.gil == 1000, 'free: topped up, no gil spent')
local loner = entity({ id = 1022, job = 13, lvl = 40, gil = 1000, spells = { [338] = true } })
loner.party = { botLeader, loner }
check(L.supplyMode(loner) == 'stocked', 'bots only: always stocked')
check(L.supplyNeed(nin2) == nil, 'free: no gil need reported')

-- 6b. (alliances, 2026-12-14) with alliance.lua there the player is found through it (across the alliance), but only a
-- player the bot shares a party or an alliance with, as bots.lua realLeader: a squadmate on its way to its owner, or at
-- home after a fall, is on its own and buys its supplies
xi.alliance = { controllerOf = function() return player end }
local onItsWay = entity({ id = 1023, job = 13, lvl = 40, gil = 1000, spells = { [338] = true } })
onItsWay.party = { onItsWay }
for _, e in ipairs({ nin2, onItsWay }) do
    e.getAlliance = function(self)
        return self.party
    end
end

check(L.realLeader(nin2) == player and L.supplyMode(nin2) == 'free', 'in its player\'s party or alliance: that player, and free supplies')
check(L.realLeader(onItsWay) == nil and L.supplyMode(onItsWay) == 'stocked', 'its owner is not in its party yet: no leader, it buys them')
xi.alliance.controllerOf = function()
    return nil
end

check(L.realLeader(nin2) == nil, 'no controller: none')
xi.alliance = nil
check(L.realLeader(nin2) == player, 'without alliance.lua: the real player of its party, as before')

-- 7. the field top-up: free bots only, at most every L.SUPPLY_FIELD_EVERY seconds
nin2.bag = { { id = 1179, qty = 10 } }
loner.bag = { { id = 1179, qty = 10 } }
local online = { [nin2.id] = nin2, [loner.id] = loner }
BotList = function() local r = {} for id in pairs(online) do r[id] = { online = true } end return r end
GetPlayerByID = function(id) return online[id] end
clock = clock + 100
xi.bots.onTick()
check(count(nin2, 1179) == 99 and nin2.gil == 1000, 'field: the free bot is topped up without gil')
check(count(loner, 1179) == 10 and loner.adds == 0, 'field: a bot on its own is not')
nin2.bag = { { id = 1179, qty = 10 } }
clock = clock + 20
xi.bots.onTick()
check(count(nin2, 1179) == 10, 'field: not again within 45 s')
clock = clock + 30
xi.bots.onTick()
check(count(nin2, 1179) == 99, 'field: again after 45 s')
nin2.bag = { { id = 1179, qty = 80 } }
clock = clock + 60
xi.bots.onTick()
check(count(nin2, 1179) == 80, 'free: 80 of 99 is above three quarters, no new small stack')
L.suppliesCommand(player, 'job', 'stocked')
check(L.supplyMode(nin2) == 'stocked', '!bots supplies job stocked: back to buying')
L.FEATURES.jobtools = 'off'
nin.bag = {}
nin.gil = 100000
L.restockSupplies(nin)
check(count(nin, 1179) == 99 and count(nin, 1161) == 0, 'jobtools off: Shihei only (as before)')

-- 8. sent shopping, or in town with its player: supplies first, then the scrolls it is missing
P = require('modules/custom/lua/bots_party')
scrollsOn = true
clock = clock + 61
local shopper = entity({ id = 1030, job = 3, lvl = 30, gil = 9000 })
check(L.buyEssentials(shopper) == 5 and shopper.spells[100] and shopper.gil == 1500, 'shopping: the missing scrolls it can pay for, 500 gil kept')
check(L.buyEssentials(shopper) == 0 and shopper.gil == 1500, 'shopping again without gil: nothing bought')
local ninShop = entity({ id = 1031, job = 13, lvl = 40, gil = 99 * 124 + 600 })
check(L.buyEssentials(ninShop) == 0 and count(ninShop, 1179) == 99 and ninShop.gil == 600, 'shopping: its Shihei come before anything else')
scrollsOn = false
clock = clock + 61
local free = entity({ id = 1032, job = 3, lvl = 30, gil = 100000 })
check(L.buyEssentials(free) == 0 and free.gil == 100000, '"Spells from scrolls" off: no scrolls bought')

-- 9. (2026-12-14, Discord Zerikferil) a squad mate's character follows its own player's rule: Hardcore from scrolls, the world not
do
    local HC, NORMAL = 1, 2
    local players = { [HC] = entity({ id = HC }), [NORMAL] = entity({ id = NORMAL }) }
    local ownerOf = { [1040] = HC, [1041] = NORMAL }
    local before, world = squadScrollsOn, GetPlayerByID
    GetPlayerByID = function(id) return players[id] end
    squadScrollsOn = function(player) return player ~= nil and player:getID() == HC end
    xi.v2 = { member = { heldBy = function(b) return ownerOf[b:getID()] end } }
    SPELLS[200] = { lv = { [3] = 10 }, tool = 0 }
    SPELLS[298] = { lv = { [15] = 1 }, tool = 0 }
    SPELLS[299] = { lv = { [15] = 1 }, tool = 0 }
    clock = clock + 61
    P = dofile(LUA .. '/bots_party.lua')

    local hard = entity({ id = 1040, job = 3, lvl = 30 })
    P.learn(hard)
    check(hard.spells[200] and not hard.spells[100], 'Hardcore player, world off: below 18 by itself, 18 and up not')
    local easy = entity({ id = 1041, job = 3, lvl = 30 })
    P.learn(easy)
    check(easy.spells[100] and easy.spells[107], 'a normal player\'s mate in the same world: every spell of its level')
    -- The owner enables scrolls and levels before the old 60-second cache expires.
    local oldRule = squadScrollsOn
    SPELLS[210] = { lv = { [3] = 31 }, tool = 0 }
    squadScrollsOn = function()
        return true
    end

    easy.lvl = 31
    P.learn(easy)
    check(easy.spells[100] and not easy.spells[210], 'a level-up checks the current rule without removing earlier spells')
    SPELLS[211] = { lv = { [13] = 31 }, tool = 0 }
    easy.job = 13
    squadScrollsOn = function()
        error('temporary rule lookup failure')
    end

    P.learn(easy)
    check(not easy.spells[211], 'a failed rule lookup cannot teach ninjutsu')
    squadScrollsOn = oldRule
    P.learn(easy)
    check(easy.spells[211], 'a retry at the same level can learn once the owner rule is known')
    SPELLS[210], SPELLS[211] = nil, nil
    local free2 = entity({ id = 1042, job = 3, lvl = 30 })
    P.learn(free2)
    check(free2.spells[100], 'a free bot: the world\'s switch')
    check(P.scrollUse(hard, 4608 + 100) == 'learn' and P.scrollUse(free2, 4608 + 101) == nil, 'a scroll in its own bag is of use to the Hardcore one only')

    players[HC] = nil
    local away = entity({ id = 1040, job = 3, lvl = 31 })
    P.learn(away)
    check(next(away.spells) == nil, 'its player is between two areas: nothing is taught now')
    players[HC] = entity({ id = HC })

    local smn = entity({ id = 1040, job = 15, lvl = 30 })
    players[HC].spells[298] = true
    P.learn(smn)
    check(smn.spells[298] and not smn.spells[299], 'a Summoner has the avatars its player has a pact with, no others')
    players[HC].spells[299] = true
    P.learn(smn)
    check(smn.spells[299], '... a new pact reaches it without a new level')

    local cor3 = entity({ id = 1040, job = 17, lvl = 20 })
    P.learn(cor3)
    check(nlearned(cor3) == 6, 'Corsair rolls come from dice: the world\'s switch, also for a Hardcore player\'s mate')
    squadScrollsOn, GetPlayerByID, xi.v2 = before, world, nil
end

-- 10. (2026-12-27) the spells only an optional job casts have no scroll in this world: a mate whose player learns from
-- scrolls gets them by level, as its player does; a spell it shares with the era's jobs still needs its scroll
do
    local HC = 1
    local players = { [HC] = entity({ id = HC }) }
    local before, world = squadScrollsOn, GetPlayerByID
    GetPlayerByID = function(id) return players[id] end
    squadScrollsOn = function(player) return player ~= nil end
    xi.v2 = { member = { heldBy = function() return HC end } }
    local own = dofile(LUA .. '/optional_jobs_spells_data.lua')
    local geoHigh, geoTop, helix
    for _, row in ipairs(own[21]) do
        if row[1] >= 18 and row[1] <= 40 and not geoHigh then geoHigh = row[2] end
        if row[1] > 60 and not geoTop then geoTop = row[2] end
    end
    for _, row in ipairs(own[20]) do
        if row[1] >= 18 and not helix then helix = row[2] end
    end
    SPELLS[geoHigh] = { lv = { [21] = 30 }, tool = 0 }
    SPELLS[geoTop] = { lv = { [21] = 70 }, tool = 0 }
    SPELLS[helix] = { lv = { [20] = 18 }, tool = 0 }
    SPELLS[150] = { lv = { [21] = 40, [20] = 40, [4] = 30 }, tool = 0 } -- a shared spell (as Stone III)
    clock = clock + 61
    P = dofile(LUA .. '/bots_party.lua')

    local geo = entity({ id = 1050, job = 21, lvl = 60 })
    P.learn(geo)
    check(geo.spells[geoHigh] == true, 'scrolls on: a squad Geomancer has its own spell of level 30')
    check(not geo.spells[geoTop], '... not one above its level')
    check(not geo.spells[150], '... and a spell it shares with a Black Mage still needs its scroll')
    local sch = entity({ id = 1051, job = 3, lvl = 75, sjob = 20, slvl = 37 })
    P.learn(sch)
    check(sch.spells[helix] == true and not sch.spells[150], 'a White Mage with a Scholar support job: the helix, not the shared spell')
    local blm = entity({ id = 1052, job = 4, lvl = 75 })
    P.learn(blm)
    check(not blm.spells[150] and not blm.spells[geoHigh], 'a Black Mage: nothing changes')
    check(P.ownSpell(21, geoHigh) and not P.ownSpell(4, geoHigh) and not P.ownSpell(21, 150), 'ownSpell: by job and spell')
    squadScrollsOn, GetPlayerByID, xi.v2 = before, world, nil
end
io.write(string.format('%d passed, %d failed\n', passed, failed))
if failed > 0 then
    error('failures')
end
