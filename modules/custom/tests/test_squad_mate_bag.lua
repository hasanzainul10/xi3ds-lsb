-----------------------------------
-- (2026-12-15, Discord Syfin: "No shop would take what I have, and my auction listings are full"; the owner: mate inventory
-- must be right) a New mate's bag at world levels 1 and 2 is the squad's: the bots' own tidying, selling and shopping keep off
-- (squad_recruit_kit.lua K.squadBag, K.kitBag), the kit keeps it (K.bagKeep: to the owner, else sold or into the Mog Case,
-- junk last), supplies leave room (K.SUPPLY_ROOM), the owner is told, a recruited bot player is cleaned out once, and an
-- older map server passes on a new area's pool within a second (squad_recruits.lua zoneWatch). Runs the real kit and
-- bots_live_fixes.lua; R.bagKeep and zoneWatch are cut out of squad_recruits.lua. Stand-ins only: no map server, no database.
--   luajit test_squad_mate_bag.lua <server root>
-----------------------------------
local ROOT = assert(arg and arg[1], 'usage: test_squad_mate_bag.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path

local passed, failed = 0, 0
local function check(cond, label)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        print(string.format('FAIL: %s', label))
    end
end

local clock = 100000
os.time = function() return clock end

local INV, W1, W2, CASE = 0, 8, 10, 7
local RARE, EX, NOSALE = 0x8000, 0x4000, 0x1000
-- item id = { name, flags, gear, shop price, base price }
local ITEMS = {
    [536]   = { 'Adventurer Coupon', RARE + NOSALE, false, 0, 0 },
    [880]   = { 'Bone Chip', 0, false, 20, 20 },
    [881]   = { 'Crab Shell', 0, false, 50, 50 },
    [882]   = { 'Goblin Mask', NOSALE, false, 0, 30 },
    [883]   = { 'Old Map', NOSALE + RARE, false, 0, 0 },
    [884]   = { 'Pet Food', NOSALE, false, 0, 10 },
    [885]   = { 'Big Statue', NOSALE, false, 0, 900 },
    [886]   = { 'Rusty Pick', 0, false, 0, 15 },
    -- (2026-12-16, the owner's test on DEV r176) an Ex item, a Ninja's tools, a scroll (usable), starting gear
    [887]   = { 'Bottle of Psychoanima', RARE + EX + NOSALE, false, 0, 0 },
    [1179]  = { 'Shihei', 0, false, 5, 5 },
    [1161]  = { 'Uchitake', 0, false, 5, 5 },
    [4237]  = { 'Perpetual Hourglass', NOSALE, false, 0, 0, true },
    [4609]  = { 'Scroll of Dia', 0, false, 20, 20, true },
    [12631] = { 'Hume Tunic', 0, true, 10, 10 },
    [16535] = { 'Bronze Sword', 0, true, 100, 100 },
    [12448] = { 'Bronze Cap', 0, true, 50, 50 },
    [13495] = { 'Spare Ring', 0, true, 300, 300 },
    [13496] = { 'Worn Ring', 0, true, 300, 300 },
    [17336] = { 'Crossbow Bolt', 0, false, 1, 1 },
    [17217] = { 'Crossbow', 0, true, 50, 50 },
    [4400]  = { 'Meat Jerky', 0, false, 5, 5 },
    [4148]  = { 'Antidote', 0, false, 5, 5 },
    [513]   = { 'Linkshell', 0, false, 0, 0 },
}
local JUNK, SHELL, MASK, MAP, PETF, STATUE, PICK = 880, 881, 882, 883, 884, 885, 886
local PSYCHO, SHIHEI, UCHITAKE, SCROLL, TUNIC = 887, 1179, 1161, 4609, 12631
local SWORD, HAT, SPARE, RING, BOLT, CROSSBOW, JERKY, ANTIDOTE, LS = 16535, 12448, 13495, 13496, 17336, 17217, 4400, 4148, 513

xi = {
    itemState = { FREE = 0, EQUIPPED = 5 }, job = { WAR = 1, RNG = 11, NIN = 13, COR = 17 }, settings = { main = {} },
    msg = { channel = { SYSTEM_3 = 6 } }, objType = { PC = 1, MOB = 2 }, slot = { RANGED = 2, AMMO = 3 },
    inv = { INVENTORY = INV, MOG_SAFE = 1, MOG_CASE = CASE, WARDROBE = W1, WARDROBE_2 = W2 },
    itemFlag = { RARE = RARE, EXCLUSIVE = EX, NO_SALE = NOSALE, LINKSHELL = 0x0100 },
    itemType = { USABLE = 0x02, ARMOR = 0x08, WEAPON = 0x10 },
    item = { ADVENTURER_COUPON = 536, SHIHEI = 1179, PERPETUAL_HOURGLASS = 4237 }, bots = {},
    shop = { onSellPriceCheck = function(_, id) return ITEMS[id] and ITEMS[id][4] or 0 end },
}
GetReadOnlyItem = function(id)
    local it = ITEMS[id] or { 'item_' .. id, 0, false, 0, 0 }
    return {
        getName = function() return it[1] end,
        getFlag = function() return it[2] end,
        isType = function(_, t) return (it[3] and (t == 0x08 or t == 0x10)) or (it[6] == true and t == 0x02) end,
        getBasePrice = function() return it[5] end,
        getSkillType = function() return id == BOLT and 26 or 0 end,
    }
end
Module = { new = function() return {} end }
-- the ninjutsu spells name their tool in the MP cost column (Utsusemi: Ichi -> Shihei, Katon: Ichi -> Uchitake)
GetSpell = function(id)
    local tool = ({ [338] = 1179, [320] = 1161 })[id] or 0
    return { getMPCost = function() return tool end }
end
local level3 = false
package.preload['modules/module_utils'] = function() return true end
package.preload['modules/custom/lua/squad_bags'] = function() return { worldOn = function() return level3 end } end
package.preload['modules/custom/v2/member'] = function() return true end
package.preload['modules/custom/lua/squad_food'] = function() return { enabled = false } end
package.preload['modules/custom/lua/bots_ammo'] = function()
    return { ranged = { [CROSSBOW] = { 26, 0 } }, ammo = { [BOLT] = { 26, 0, 1 } } }
end
package.preload['modules/custom/lua/bots_npc_prices'] = function() return { [BOLT] = 5 } end
local stacked = 0
package.preload['modules/custom/lua/bots_stack'] = function() return { stack = function() stacked = stacked + 1; return 0 end } end
package.preload['modules/custom/lua/squad_juice'] = function() return { items = {}, stock = function() return {} end } end
package.preload['modules/custom/lua/squad_meds'] = function()
    return { items = { [ANTIDOTE] = true }, stock = function() return { [ANTIDOTE] = 3 } end }
end
local L = { FEATURES = {}, mode = function() return 'on' end, log = function() end, extend = function() end, SUPPLY_DEFAULT = 'free' }
package.preload['modules/custom/lua/bots_live'] = function() return L end

-- the bots' own systems, as the kit wraps them: each base notes that it ran
local ran = {}
local function base(name, answer)
    return function() ran[name] = (ran[name] or 0) + 1; return answer end
end
local INVM = { NEVER = { [LS] = true }, tidy = base('tidy', 9), makeRoomFor = base('room', false), giveable = base('giveable', { 1 }),
    addNeeds = function() end }
local CRAFT = { sellables = base('sellables', { 1 }), sellPlan = base('sellPlan', { 1 }), hasSellables = base('hasSellables', true),
    sellNow = base('sellNow', 3) }
local GR = { check = base('check', true), catchUp = base('catchUp', 2), weaponFirst = base('weaponFirst', true),
    forRole = base('forRole', true), equipOwned = base('equipOwned', 1), fillEmpty = base('fillEmpty', 1),
    hasWeapon = function() return true end }
package.preload['modules/custom/lua/bots_inventory'] = function() return INVM end
package.preload['modules/custom/lua/bots_craft'] = function() return CRAFT end
package.preload['modules/custom/lua/bots_gear'] = function() return GR end
for _, name in ipairs({ 'bots_party', 'bots_bcnm' }) do
    package.preload['modules/custom/lua/' .. name] = function() return {} end
end

-- ---------------------------------------------------------------- a character with bags
local chars = {}
local function character(id, name, sizes)
    local c = { vars = {}, locals = {}, worn = {}, size = sizes, bags = {}, said = {}, gil = 0 }
    for k in pairs(sizes) do c.bags[k] = {} end
    chars[id] = c
    function c:getID() return id end
    function c:getName() return name end
    function c:getMainJob() return 11 end
    function c:getMainLvl() return 75 end
    function c:getSubJob() return 0 end
    function c:getNation() return 0 end
    function c:getGil() return self.gil end
    function c:addGil(n) self.gil = self.gil + n end
    function c:getCharVar(k) return self.vars[k] or 0 end
    function c:setCharVar(k, v) self.vars[k] = (v ~= 0) and v or nil end
    function c:getLocalVar(k) return self.locals[k] or 0 end
    function c:setLocalVar(k, v) self.locals[k] = v end
    function c:getCharVarsWithPrefix(prefix)
        local out = {}
        for k, v in pairs(self.vars) do
            if k:sub(1, #prefix) == prefix then out[k] = v end
        end
        return out
    end
    function c:isEngaged() return false end
    function c:used(loc)
        local n = 0
        for _ in pairs(self.bags[loc] or {}) do n = n + 1 end
        return n
    end
    function c:getFreeSlotsCount(loc) loc = loc or INV; return (self.size[loc] or 0) - self:used(loc) end
    function c:put(loc, item, qty)
        for s = 1, self.size[loc] or 0 do
            if self.bags[loc][s] == nil then
                self.bags[loc][s] = { id = item, qty = qty or 1 }
                return s
            end
        end
    end
    function c:fill(loc, n) for i = 1, n do self:put(loc, 20000 + i, 1) end end
    function c:addItem(item, n) return self:put(INV, item, n) ~= nil end
    function c:wornAt(loc, s)
        for _, w in pairs(self.worn) do
            if w.c == loc and w.s == s then return true end
        end
        return false
    end
    function c:getItemCount(item)
        local n = 0
        for _, bag in pairs(self.bags) do
            for _, r in pairs(bag) do if r.id == item then n = n + r.qty end end
        end
        return n
    end
    function c:hasItem(item) return self:getItemCount(item) > 0 end
    function c:countIn(loc, item)
        local n = 0
        for _, r in pairs(self.bags[loc] or {}) do if r.id == item then n = n + r.qty end end
        return n
    end
    function c:delItem(item, n, loc)
        for l, bag in pairs(self.bags) do
            if loc == nil or l == loc then
                for s, r in pairs(bag) do
                    if r.id == item and r.qty >= n and not self:wornAt(l, s) then
                        r.qty = r.qty - n
                        if r.qty == 0 then bag[s] = nil end
                        return true
                    end
                end
            end
        end
        return false
    end
    function c:delItemAt(item, n, loc, s)
        local r = self.bags[loc] and self.bags[loc][s]
        if not r or r.id ~= item or r.qty < n or self:wornAt(loc, s) then return false end
        r.qty = r.qty - n
        if r.qty == 0 then self.bags[loc][s] = nil end
        return true
    end
    local function handle(self, loc, s, r)
        return {
            getID = function() return r.id end, getQuantity = function() return r.qty end,
            getLocationID = function() return loc end, getSlotID = function() return s end,
            state = function() return self:wornAt(loc, s) and xi.itemState.EQUIPPED or 0 end,
        }
    end
    function c:findItems(item)
        local out = {}
        for _, loc in ipairs({ INV, W1, W2 }) do
            for s = 1, self.size[loc] or 0 do
                local r = self.bags[loc][s]
                if r and r.id == item then out[#out + 1] = handle(self, loc, s, r) end
            end
        end
        return out
    end
    function c:getItems(loc)
        local out = {}
        for s = 1, self.size[loc] or 0 do
            local r = self.bags[loc] and self.bags[loc][s]
            if r then out[#out + 1] = handle(self, loc, s, r) end
        end
        return out
    end
    function c:getEquipID(slot) return self.worn[slot] and self.worn[slot].id or 0 end
    function c:equipItem(item, loc, slot)
        for s = 1, self.size[loc] or 0 do
            local r = self.bags[loc][s]
            if r and r.id == item and not self:wornAt(loc, s) then
                self.worn[slot] = { id = item, c = loc, s = s }
                return
            end
        end
    end
    function c:unequipItem(slot) self.worn[slot] = nil end
    function c:canEquipItem() return true end
    function c:printToPlayer(t) self.said[#self.said + 1] = t end
    function c:getZoneID() return self.zone or 100 end
    return c
end

local function moveItem(charId, from, slot, to, qty)
    local c = chars[charId]
    local r = c and c.bags[from] and c.bags[from][slot]
    if not r or c:wornAt(from, slot) or c:getFreeSlotsCount(to) < 1 or qty ~= r.qty then
        return false, 'refused'
    end
    c.bags[from][slot] = nil
    c:put(to, r.id, r.qty)
    return true, ''
end
BotMoveItem = moveItem

local perks = { sharedGear = true, supplies = true, noShare = true }
xi.v2 = { member = { perk = function(_, name) return perks[name] == true end, control = function() return 'owner' end } }
assert(loadfile(ROOT .. '/modules/custom/lua/bots_live_fixes.lua'))()
assert(loadfile(ROOT .. '/modules/custom/lua/squad_recruit_kit.lua'))()
local R = xi.recruits
local K = R.kit
local told = {}
R.tell = function(player, text) told[#told + 1] = { to = player:getName(), text = text } end

-- who is whose: mate bodies 2100xxxx of owner 5 (mate ids 7xx); level 3: R.bagOf answers its character
local mates = {}
R.mateOf = function(id) return mates[id] end
R.ownerOf = function(id) return mates[id] and 5 or nil end
local bagChar = { [701] = 21000001 } -- (the character whose bags hold the card's things at level 3)
R.bagOf = function(_, mateId)
    if not level3 then return nil end
    return bagChar[mateId]
end
R.GIL_MAX = 999999999
GetPlayerByID = function(id) return chars[id] end
BotIsBot = function(id) return id >= 21000000 end

local function lastTold() return told[#told] and told[#told].text or '' end

-- ---------------------------------------------------------------- 1. whose rules its bag follows
print('== 1. a mate body\'s bag is the squad\'s at levels 1 and 2; free bots and level 3 as before')
local owner = character(5, 'Syfin', { [INV] = 30 })
local zell = character(21000001, 'Zell', { [INV] = 30, [W1] = 80, [W2] = 80, [CASE] = 10 })
local stray = character(21000002, 'Stray', { [INV] = 30, [W1] = 80, [W2] = 80, [CASE] = 10 })
local old = character(21000003, 'Kept', { [INV] = 30 })
mates[zell:getID()] = 701
check(K.mateBody(zell) and not K.mateBody(stray), 'mateBody: the mate yes, the free bot no')
check(K.kitBag(zell) and K.squadBag(zell) and not K.squadBag(stray), 'levels 1-2: the mate\'s bag is the squad\'s')
ran = {}
check(INVM.tidy(zell) == zell:getFreeSlotsCount() and ran.tidy == nil, 'INV.tidy keeps off the mate')
check(INVM.makeRoomFor(zell, 1) == true and INVM.giveable(zell)[1] == nil and ran.room == nil and ran.giveable == nil,
    'makeRoomFor / giveable keep off the mate')
check(CRAFT.hasSellables(zell) == false and CRAFT.sellNow(zell) == 30 and ran.hasSellables == nil and ran.sellNow == nil,
    'no sellables, no sell trip for the mate')
check(GR.check(zell) == false and GR.catchUp(zell) == 0 and GR.forRole(zell, 'tank') == true and ran.check == nil and
    ran.catchUp == nil and ran.forRole == nil, 'no gear buying for the mate')
check(GR.equipOwned(zell) == 1 and ran.equipOwned == 1, 'a mate with no outfit is still dressed from what it carries')
ran = {}
INVM.tidy(stray); INVM.makeRoomFor(stray, 1); INVM.giveable(stray); CRAFT.hasSellables(stray); CRAFT.sellNow(stray)
GR.check(stray); GR.catchUp(stray); GR.forRole(stray); GR.weaponFirst(stray)
check(ran.tidy == 1 and ran.room == 1 and ran.giveable == 1 and ran.hasSellables == 1 and ran.sellNow == 1 and ran.check == 1 and
    ran.catchUp == 1 and ran.forRole == 1 and ran.weaponFirst == 1, 'a free bot: every one of its own runs, as before')
level3 = true
check(not K.kitBag(zell) and K.squadBag(zell) and K.owned(zell), 'level 3: owned, as before')
ran = {}
INVM.tidy(zell); GR.check(zell)
check(ran.tidy == nil, 'level 3 owned: tidy keeps off, as before')
check(ran.check == nil, 'level 3 owned: gear check keeps off (outfitted), as before')
mates[old:getID()] = 701 -- (a second character of the same card: not its bag at level 3)
ran = {}
INVM.tidy(old); GR.check(old)
check(not K.squadBag(old) and ran.tidy == 1 and ran.check == 1, 'level 3, not the bag\'s character: the bots\' own, as before')
mates[old:getID()] = nil
check(next(K.bagKeep(zell, owner).handed) == nil and #told == 0, 'level 3: no bag keeping')
level3 = false

-- ---------------------------------------------------------------- 2. to the owner
print('== 2. what is not the kit\'s goes to its owner: inventory and wardrobes')
zell:put(W1, HAT, 1); zell:setCharVar('[RG]' .. HAT, 1); zell:setCharVar('[RN]' .. HAT, 1)
zell:put(INV, BOLT, 99); zell:setCharVar('[RG]' .. BOLT, 2); zell:equipItem(BOLT, INV, 3)
zell:put(INV, JERKY, 2); zell:setCharVar('[RF]' .. JERKY, 2)
zell:put(INV, ANTIDOTE, 1); zell:setCharVar('[RS]' .. ANTIDOTE, 1)
zell:put(INV, RING, 1); zell:equipItem(RING, INV, 13) -- (worn, no mark: the bots' own dressing)
zell:put(INV, LS, 1)
zell:put(INV, JUNK, 12)
zell:put(INV, SPARE, 1)
zell:put(W2, SWORD, 1) -- (its own, put away by the bots' tidy)
told = {}
local done = K.bagKeep(zell, owner)
-- (2026-12-16, the owner's test on DEV r176) only loot goes: gear stays with it, in its wardrobes
check(owner:countIn(INV, JUNK) == 12 and owner:countIn(INV, SPARE) == 0 and owner:countIn(INV, SWORD) == 0, 'the loot is yours; no gear')
check(zell:countIn(INV, SPARE) == 0 and zell:getItemCount(SPARE) == 1 and zell:countIn(W2, SWORD) == 1,
    'its spare piece goes to its wardrobes, its sword stays there')
check(zell:countIn(W1, HAT) == 1 and zell:countIn(INV, BOLT) == 99 and zell:countIn(INV, JERKY) == 2 and zell:countIn(INV, ANTIDOTE) == 1,
    'issued gear, ammunition, food and supplies stay')
check(zell:countIn(INV, RING) == 1 and zell:countIn(INV, LS) == 1, 'a worn piece and the linkshell stay')
check(#done.handed == 1 and #told == 1 and lastTold():find('^Zell hands you the Bone Chip x12%.') ~= nil,
    'one line for all: ' .. lastTold())
told = {}
K.bagKeep(zell, owner)
check(#told == 0, 'nothing more: nothing said')

print('== 2b. the "Gear" perk off: it wears what it carries, its gear stays')
perks.sharedGear = false
zell:put(INV, SPARE, 1); zell:put(INV, SHELL, 1)
K.bagKeep(zell, owner)
check(zell:getItemCount(SPARE) == 2 and owner:countIn(INV, SPARE) == 0 and owner:countIn(INV, SHELL) == 1, 'the spare pieces stay, the shell is yours')
zell:delItem(SPARE, 1); zell:delItem(SPARE, 1)
perks.sharedGear = true

print('== 2c. a Rare one you hold stays with it')
owner:put(INV, MAP, 1)
zell:put(INV, MAP, 1)
K.bagKeep(zell, owner)
check(zell:countIn(INV, MAP) == 1 and owner:countIn(INV, MAP) == 1, 'the Rare map stays')

-- ---------------------------------------------------------------- 3. the owner full
print('== 3. your bag full and its nearly full: sold for you, the rest into its Mog Case')
owner:fill(INV, owner:getFreeSlotsCount())
zell:put(INV, SHELL, 1); zell:put(INV, MASK, 1); zell:put(INV, SPARE, 1)
zell:fill(INV, zell:getFreeSlotsCount() - 2) -- (2 free: its "junk" 2000x items have no price and no flags)
for i = 1, 30 do -- (the filler is not worth a sale: it stays put in the inventory by making it the kit's)
    zell:setCharVar('[RS]' .. (20000 + i), 1)
end
told = {}
local gil = owner.gil
done = K.bagKeep(zell, owner)
check(owner.gil - gil == 50 and #done.sold == 1, string.format('the shell sold for you (%d gil); never gear', owner.gil - gil))
check(zell:countIn(INV, SHELL) == 0 and zell:countIn(INV, SPARE) == 0 and zell:getItemCount(SPARE) == 1, 'the shell gone, the ring in its wardrobes')
check(zell:countIn(CASE, MASK) == 1 and zell:getCharVar('[RC]' .. MASK) == 1, 'the Goblin Mask (no shop takes it) is in its Mog Case, marked')
check(zell:countIn(CASE, MAP) == 1 and zell:getCharVar('[RC]' .. MAP) == 1, 'and the Rare map you hold')
-- (2026-12-15, the owner) only what you can use: what it holds for you and that room in your bag brings it; not what it sold
check(#told == 1 and lastTold():find('Zell has 2 things for you: make room in your bag', 1, true) and
    not lastTold():find('sells', 1, true), 'you are told what you can do: ' .. lastTold())
told = {}
clock = clock + 5
done = K.bagKeep(zell, owner)
check(done.skipped == true and #told == 0, 'nothing changed: the next pass does nothing (no char var reads)')
clock = clock + K.DEEP_S
done = K.bagKeep(zell, owner)
check(done.skipped ~= true, 'a whole look again after K.DEEP_S')

print('== 3b. room again: what is in its Mog Case comes to you')
for s = 6, 10 do owner.bags[INV][s] = nil end
clock = clock + K.DEEP_S
K.bagKeep(zell, owner)
check(owner:countIn(INV, MASK) == 1 and zell:countIn(CASE, MASK) == 0 and zell:getCharVar('[RC]' .. MASK) == 0, 'the mask is yours, mark gone')
check(zell:countIn(CASE, MAP) == 1, 'the Rare map you hold stays in its case')

print('== 3c. release: its Mog Case to you')
owner:delItem(MAP, 1, INV)
told = {}
K.leave(zell:getID(), zell, owner, { mate = 701, name = 'Zell' })
check(owner:countIn(INV, MAP) == 1 and zell:countIn(CASE, MAP) == 0, 'the map is yours at release')
check(lastTold():find('from its Mog Case', 1, true) ~= nil, 'and you are told')

-- ---------------------------------------------------------------- 4. the last resort, and the 10-minute line
print('== 4. no Mog Case, your bag full: cheap junk only')
local ana = character(21000004, 'Ana', { [INV] = 30, [W1] = 80, [CASE] = 10 })
mates[ana:getID()] = 702
BotMoveItem = nil
owner:fill(INV, owner:getFreeSlotsCount())
ana:put(INV, PETF, 1); ana:put(INV, STATUE, 1); ana:put(INV, MAP, 1); ana:put(INV, PICK, 1)
local function fillTo(c, free)
    local i = 0
    while c:getFreeSlotsCount() > free do
        i = i + 1
        c:put(INV, 30000 + i, 1)
        c:setCharVar('[RS]' .. (30000 + i), 1)
    end
end
fillTo(ana, 0)
told = {}
done = K.bagKeep(ana, owner)
check(ana:countIn(INV, PICK) == 0 and #done.trashed == 1, 'the cheap Rusty Pick (no shop buys it) is thrown away')
check(ana:countIn(INV, STATUE) == 1 and ana:countIn(INV, MAP) == 1, 'never a dear one, never a Rare one')
-- (2026-12-15, code review of r175) a NO_SALE item is never thrown away, cheap or not
check(ana:countIn(INV, PETF) == 1, 'never a NO_SALE one (the Pet Food)')
check(#told == 1 and lastTold():find('Ana has 3 things for you: make room in your bag', 1, true) ~= nil and
    not lastTold():find('throws', 1, true), 'your bag full, it holds things for you: ' .. lastTold())
told = {}
clock = clock + 60
K.bagKeep(ana, owner)
check(#told == 0, 'not again within 10 minutes')
clock = clock + K.FULL_TELL_S
K.bagKeep(ana, owner)
check(#told == 1 and lastTold():find('Ana has 3 things for you', 1, true), 'again after 10 minutes: ' .. lastTold())
-- (a pass with nothing changed is quiet: one changed bag shows it looks again)
ana:put(INV, 30999, 1)
told = {}
clock = clock + 1
done = K.bagKeep(ana, owner)
check(done.skipped ~= true, 'its bag changed: it looks again at once')
BotMoveItem = moveItem

-- ---------------------------------------------------------------- 5. supplies leave room
print('== 5. your traded supplies and its food never take the last places')
local bo = character(21000005, 'Bo', { [INV] = 30, [W1] = 80 })
mates[bo:getID()] = 703
perks.supplies = false
fillTo(bo, K.RESERVE)
K.supplyMoveIn(bo, owner, { id = 703 })
check(bo:countIn(INV, ANTIDOTE) == 0, 'five free: nothing moved in')
bo.bags[INV][1] = nil
K.supplyMoveIn(bo, owner, { id = 703 })
check(bo:countIn(INV, ANTIDOTE) > 0 and bo:getFreeSlotsCount() == K.RESERVE, 'six free: one stack, five stay free')
perks.supplies = true
K.mealFor = function() return { id = JERKY } end
bo:delItem(ANTIDOTE, bo:countIn(INV, ANTIDOTE), INV)
bo:setCharVar('[RT]' .. ANTIDOTE, 0)
fillTo(bo, K.RESERVE)
K.food(bo, owner, { id = 703 })
check(bo:countIn(INV, JERKY) == 0, 'food: no new stack at five free')
bo.bags[INV][1] = nil
K.food(bo, owner, { id = 703 })
check(bo:countIn(INV, JERKY) == K.FOOD_KEEP, 'six free: its food comes')
bo:delItem(JERKY, 1, INV)
fillTo(bo, 1)
K.food(bo, owner, { id = 703 })
check(bo:countIn(INV, JERKY) == K.FOOD_KEEP, 'a stack it has is filled up with one free')

-- ---------------------------------------------------------------- 6. "has no room for N pieces" is said again
print('== 6. the outfit line is said again after the outfit was whole')
BotMoveItem = nil
local cy = character(21000006, 'Cy', { [INV] = 30, [W1] = 80 })
mates[cy:getID()] = 704
cy:fill(INV, 30)
local mate = { id = 704, mjob = 11, mlvl = 75, equip = { [11] = { [4] = HAT } } }
told = {}
K.dress(cy, owner, { name = 'Cy' }, mate, 'apply')
check(#told == 1 and lastTold():find('has no room for 1 piece', 1, true), 'said: ' .. lastTold())
K.dress(cy, owner, { name = 'Cy' }, mate, 'sync')
check(#told == 1, 'once while it lasts')
cy.bags[INV][1] = nil
K.dress(cy, owner, { name = 'Cy' }, mate, 'sync')
check(cy:countIn(INV, HAT) == 1, 'room: the hat came')
cy:unequipItem(4)
cy:delItem(HAT, 1, INV)
cy:setCharVar('[RN]' .. HAT, 0)
cy:put(INV, 20001, 1)
K.dress(cy, owner, { name = 'Cy' }, mate, 'sync')
check(#told == 2 and lastTold():find('has no room', 1, true), 'full again: said again')
BotMoveItem = moveItem

-- ---------------------------------------------------------------- 7. a recruited bot player's clean-out
print('== 7. a recruited bot player: its old bag cleaned out once')
local rec = character(21000007, 'Rec', { [INV] = 30, [W1] = 80, [CASE] = 10 })
mates[rec:getID()] = 705
owner:fill(INV, owner:getFreeSlotsCount())
rec:put(INV, SHELL, 12); rec:put(INV, MASK, 1); rec:put(INV, SWORD, 1)
told = {}
check(K.cleanOut(rec, owner) == true, 'it ran')
check(rec:countIn(INV, SHELL) == 0 and rec:countIn(INV, SWORD) == 0 and rec:countIn(CASE, MASK) == 1, 'sold and put away though its bag had room')
check(rec:getCharVar(K.CLEAN_VAR) == 1 and K.cleanOut(rec, owner) == false, 'once')
local recSrc = (function()
    local f = assert(io.open(ROOT .. '/modules/custom/lua/squad_recruits.lua', 'rb'))
    local s = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return s
end)()
local a = recSrc:find('R.bagKeep = function(bot, owner, e, r)', 1, true)
local b = a and recSrc:find('\nend\n', a, true)
check(a and b, 'R.bagKeep found')
local env = setmetatable({ R = { kit = {} } }, { __index = _G })
local chunk = assert((loadstring or load)(recSrc:sub(a, b + 4), '=bagKeep'))
setfenv(chunk, env)
chunk()
local calls = {}
env.R.kit.cleanOut = function() calls[#calls + 1] = 'clean'; return #calls == 1 end
env.R.kit.bagKeep = function() calls[#calls + 1] = 'keep'; return {} end
env.R.bagKeep({}, owner, { mate = 705, rec = 1 }, { applied = true })
env.R.bagKeep({}, owner, { mate = 705, rec = 1 }, { applied = true })
check(table.concat(calls, ',') == 'clean,clean,keep', 'rec = 1: the clean-out first, then the usual keeping: ' .. table.concat(calls, ','))
calls = {}
env.R.bagKeep({}, owner, { mate = 706, rec = 0 }, { applied = true })
env.R.bagKeep({}, owner, { mate = 706 }, { applied = false })
check(table.concat(calls, ',') == 'keep', 'an enlisted mate: no clean-out; nothing before its row is on it')
check(recSrc:find('R.handOver(id, bot, owner, r, gilSeen)\n        r.poolZone = tonumber(bot:getZoneID())', 1, true) and
    recSrc:find('R.bagKeep(bot, owner, e, r)', 1, true), 'step: kept after R.handOver')
check(not recSrc:find('watchLoot', 1, true) and not recSrc:find('giveWon(', 1, true), 'watchLoot / giveWon are gone')

-- ---------------------------------------------------------------- 8. an older map server: the next pass within a second
print('== 8. no V2BodyNoShare: a mate in a new area brings the next pass forward')
local z1 = recSrc:find('local function zoneWatch()', 1, true)
local z2 = z1 and recSrc:find('\nend\n', z1, true)
check(z1 and z2, 'zoneWatch found')
local zc = assert((loadstring or load)('local run, lastTick = ...\n' .. recSrc:sub(z1, z2 + 4) ..
    'return zoneWatch, function() return lastTick end, function(v) lastTick = v end', '=zoneWatch'))
local run = { [zell:getID()] = { poolZone = 100 }, [cy:getID()] = {} }
local zoneWatch, tickOf, setTick = zc(run, 500)
check(zoneWatch() == false and tickOf() == 500, 'the same area: nothing')
zell.zone = 101
check(zoneWatch() == true and tickOf() == 0 and run[zell:getID()].poolZone == nil, 'a new area: the next pass now')
setTick(600)
check(zoneWatch() == false and tickOf() == 600, 'once')
run[zell:getID()].poolZone = 101
zell.zone = 102
V2BodyNoShare = function() end
check(zoneWatch() == false and tickOf() == 600, 'with V2BodyNoShare: not needed')
V2BodyNoShare = nil

-- ---------------------------------------------------------------- 9. the bots' field top-up and town shopping
print('== 9. no free field top-up for a mate with the "Supplies" perk off')
local thf = character(21000010, 'Gin', { [INV] = 30, [W1] = 80 })
local free = character(21000011, 'Free', { [INV] = 30, [W1] = 80 })
mates[thf:getID()] = 707
for _, c in ipairs({ thf, free }) do
    c:put(INV, CROSSBOW, 1)
    c:equipItem(CROSSBOW, INV, 2)
    function c:getPartyLeader() return owner end
end
BotList = function() return { [thf:getID()] = { online = true }, [free:getID()] = { online = true } } end
L.supplyMode = function() return 'free' end -- (its owner chose "!bots supplies job free")
perks.supplies = false
check(K.buysSupplies(thf) and not K.buysSupplies(free), 'perk off: nothing free for the mate; the free bot is not the kit\'s')
L.fieldTopUp()
check(thf:countIn(INV, BOLT) == 0 and free:countIn(INV, BOLT) > 0, 'the mate gets nothing, the free bot its bolts')
perks.supplies = true
clock = clock + 3600
L.fieldTopUp()
check(not K.buysSupplies(thf) and thf:countIn(INV, BOLT) > 0, 'the perk on: topped up as before (L.neverSpends decides)')

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local s = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return s
end
local inv = readAll(ROOT .. '/modules/custom/lua/bots_live_inventory.lua')
check(inv:find("local mate = kitSays(bot, 'kitBag')", 1, true) and inv:find("elseif not mate and withPlayer(bot)", 1, true) and
    inv:find("pcall(L.restockSupplies, bot, { noRanged = true })", 1, true), 'town upkeep: a mate buys no gear, ranged weapon or scrolls')
local talk = readAll(ROOT .. '/modules/custom/lua/bots_live_jobtalk.lua')
check(talk:find('local sellable = not squadBag and', 1, true), 'no "may I go sell?" for a mate')
local job = readAll(ROOT .. '/modules/custom/lua/bot_job_request.lua')
check(job:find("pcall(kit.squadBag, bot)) == true then\n        return false, 'off'", 1, true) ~= nil, 'no sell trip for a mate')

-- ---------------------------------------------------------------- 10. never a duplicated piece (2026-12-15, the owner)
print('== 10. what the kit made never goes to you: a copy it could not take back, its own pieces, what its outfit needs')
local boss = character(6, 'Boss', { [INV] = 30 })
local dup = character(21000009, 'Dupe', { [INV] = 30, [W1] = 80, [W2] = 80, [CASE] = 10 })
mates[dup:getID()] = 709
-- a) an issued hat it cannot delete (a job change): the mark stays, so it is not handed out
dup:put(W1, HAT, 1); dup:setCharVar('[RG]' .. HAT, 1); dup:setCharVar('[RN]' .. HAT, 1)
local realDel = dup.delItem
dup.delItem = function() return false end
K.strip(dup)
check(dup:getCharVar('[RG]' .. HAT) == 1 and dup:getCharVar('[RN]' .. HAT) == 1, 'a copy not deleted keeps its mark')
-- b) its own sword (kind 3): marked [RO] for good when taken off
dup:put(W2, SWORD, 1); dup:setCharVar('[RG]' .. SWORD, 3)
dup.delItem = realDel
K.strip(dup)
check(dup:getCharVar('[RG]' .. HAT) == 0 and dup:countIn(W1, HAT) == 0, 'the hat goes at the next try')
check(dup:getCharVar('[RG]' .. SWORD) == 0 and dup:getCharVar('[RO]' .. SWORD) == 1 and dup:countIn(W2, SWORD) == 1,
    'its own sword: taken off, kept, marked its own')
-- c) a piece its outfit needs now, with no mark (stays), and loot (goes)
dup:put(INV, SPARE, 1)
dup:put(INV, JUNK, 3)
K.needNow[dup:getID()] = { [SPARE] = 1 }
told = {}
clock = clock + K.DEEP_S
K.bagKeep(dup, boss)
check(boss:countIn(INV, JUNK) == 3, 'its loot is yours')
check(boss:countIn(INV, SWORD) == 0 and dup:countIn(W2, SWORD) == 1, 'never its own sword')
check(boss:countIn(INV, SPARE) == 0 and dup:getItemCount(SPARE) == 1, 'never a piece its outfit needs, mark or not')
K.forgetBag(dup:getID())
check(K.needNow[dup:getID()] == nil, 'forgotten at release')

-- ---------------------------------------------------------------- 11. code review of r175 (2026-12-15)
print('== 11. the clean-out mark stays at log out / dismiss; room is made at exactly K.RESERVE free; the drop switch off at release')
local eve = character(21000011, 'Eve', { [INV] = 30, [W1] = 80, [CASE] = 10 })
mates[eve:getID()] = 711
eve:setCharVar(K.CLEAN_VAR, 1)
K.bagOut(eve, nil)
check(eve:getCharVar(K.CLEAN_VAR) == 1, 'log out or dismiss: the clean-out mark stays (no new clean-out of what waits for you)')
K.bagOut(eve, nil, true)
check(eve:getCharVar(K.CLEAN_VAR) == 0, 'a release: the mark goes (its next enlistment cleans out again)')
-- exactly K.RESERVE free and your bag full: it makes the one more place a new stack of food or supplies needs
local full = character(7, 'Full', { [INV] = 30 })
full:fill(INV, full:getFreeSlotsCount())
eve:put(INV, SHELL, 1)
fillTo(eve, K.RESERVE)
local gilBefore = full.gil
clock = clock + K.DEEP_S
done = K.bagKeep(eve, full)
check(#done.sold == 1 and full.gil - gilBefore == 50 and eve:getFreeSlotsCount() == K.RESERVE + 1,
    string.format('at exactly %d free the shell is sold: %d free now', K.RESERVE, eve:getFreeSlotsCount()))
-- every way a recruit is forgotten without a next pass clears its drop switch (squad_recruits.lua noShareOff)
do
    local src = readAll(ROOT .. '/modules/custom/lua/squad_recruits.lua')
    for _, name in ipairs({ 'local function freeBot(', 'local function step(', 'R.release = function(' }) do
        local start = assert(src:find(name, 1, true), name)
        local stop = assert(src:find('\nend\n', start, true))
        check(src:sub(start, stop):find('noShareOff(id)', 1, true), name .. ' clears the drop switch')
    end
    -- BotCreateSquad must not evict another character to make room for this one.
    local start = assert(src:find('R.enlist = function(', 1, true))
    local enlist = src:sub(start, assert(src:find('\nend\n', start, true)))
    check(enlist:find('BotCreateSquad', 1, true) and not enlist:find('st[gone]', 1, true), 'new enlistment preserves spare characters')
    check(src:find("pcall(R.kit.bagOut, bot, (e.owner or 0) ~= 0 and GetPlayerByID(e.owner) or nil, true)", 1, true) ~= nil,
        'freeBot passes "a release" to K.bagOut')
end

-- ---------------------------------------------------------------- 12. the owner's test on DEV r176 (2026-12-16)
print('== 12. starting gear, a Ninja\'s tools, an Ex item and a scroll stay with it; only loot is handed over')
local mira = character(21000012, 'Mira', { [INV] = 30, [W1] = 80, [W2] = 80, [CASE] = 10 })
mates[mira:getID()] = 712
local boss2 = character(8, 'Boss2', { [INV] = 30 })
mira:put(INV, TUNIC, 1)          -- (its starting gear, no mark)
mira:put(INV, SHIHEI, 99); mira:put(INV, UCHITAKE, 24) -- (bought by the bots' own upkeep, no mark)
mira:put(INV, PSYCHO, 1)          -- (Ex)
mira:put(INV, SCROLL, 1)          -- (usable)
mira:put(INV, JUNK, 3)            -- (loot)
told = {}
clock = clock + K.DEEP_S
done = K.bagKeep(mira, boss2)
check(boss2:countIn(INV, JUNK) == 3 and #done.handed == 1, 'only the loot is yours')
check(boss2:countIn(INV, TUNIC) == 0 and mira:countIn(INV, TUNIC) == 0 and mira:getItemCount(TUNIC) == 1, 'its starting tunic goes to its wardrobes')
check(mira:countIn(INV, SHIHEI) == 99 and mira:countIn(INV, UCHITAKE) == 24 and boss2:countIn(INV, SHIHEI) == 0, 'its Shihei and Uchitake stay')
check(mira:countIn(INV, PSYCHO) == 1 and boss2:countIn(INV, PSYCHO) == 0, 'an Ex item never changes hands')
check(mira:countIn(INV, SCROLL) == 1 and boss2:countIn(INV, SCROLL) == 0, 'a scroll (usable) is not handed over')
check(K.jobSupply(SHIHEI) and K.jobSupply(UCHITAKE) and K.jobSupply(BOLT) and not K.jobSupply(JUNK), 'jobSupply: Shihei, a ninja tool, bolts; not loot')
-- its bag short of room and your bag full: a usable item may be sold like loot; tools and Ex stay
boss2:fill(INV, boss2:getFreeSlotsCount())
fillTo(mira, 2)
gil = boss2.gil
clock = clock + K.DEEP_S
done = K.bagKeep(mira, boss2)
check(mira:countIn(INV, SCROLL) == 0 and boss2.gil - gil == 20, 'short of room: the scroll is sold for you')
check(mira:countIn(INV, SHIHEI) == 99 and mira:countIn(INV, UCHITAKE) == 24 and mira:countIn(INV, PSYCHO) == 1, 'never its tools or the Ex item')
-- an item r175 put in its Mog Case that may no longer go (Ex) stays there
mira:put(CASE, PSYCHO, 1); mira:setCharVar('[RC]' .. PSYCHO, 1)
for s2 = 1, 5 do boss2.bags[INV][s2] = nil end
K.caseBack(mira, boss2)
check(boss2:countIn(INV, PSYCHO) == 0 and mira:countIn(CASE, PSYCHO) == 1, 'an Ex item in its Mog Case is not handed over either')

-- The starting coupon is issued to the character. It is never loot.
do
    local coupon = xi.item.ADVENTURER_COUPON
    local markCoupon = string.format('%s%d', K.CASE_PREFIX, coupon)
    local player = character(15, 'Player', { [INV] = 30 })
    local mate = character(21000015, 'Member', { [INV] = 30, [W1] = 80, [W2] = 80, [CASE] = 10 })
    mates[mate:getID()] = 715
    mate:put(INV, coupon)
    mate:put(INV, JUNK, 2)
    K.cleanOut(mate, player)
    check(mate:countIn(INV, coupon) == 1 and player:getItemCount(coupon) == 0, 'new recruit keeps its starting coupon')
    check(player:getItemCount(JUNK) == 2, 'regular loot still reaches the owner')
    fillTo(mate, K.RESERVE)
    clock = clock + K.DEEP_S
    K.bagKeep(mate, player)
    check(mate:countIn(INV, coupon) == 1 and mate:getCharVar(markCoupon) == 0, 'bag pressure keeps the coupon in place')
    K.bagOut(mate, player)
    clock = clock + K.DEEP_S
    K.bagKeep(mate, player)
    check(player:getItemCount(coupon) == 0 and mate:getItemCount(coupon) == 1, 'a second call still leaves it alone')

    local returning = character(21000016, 'Other', { [INV] = 30, [CASE] = 10 })
    local owner2 = character(16, 'Owner', { [INV] = 30 })
    mates[returning:getID()] = 716
    returning:put(CASE, coupon)
    returning:setCharVar(markCoupon, 1)
    K.bagOut(returning, owner2)
    check(returning:countIn(CASE, coupon) == 1 and owner2:getItemCount(coupon) == 0, 'dismissal skips a legacy coupon')
    check(returning:getCharVar(markCoupon) == 1, 'old coupon marker is left intact')
end

-- A Dynamis member's run glass is never loot, even under bag pressure or on dismissal.
do
    local glass = xi.item.PERPETUAL_HOURGLASS
    local markGlass = string.format('%s%d', K.CASE_PREFIX, glass)
    local mate = character(21000013, 'Member', { [INV] = 30, [W1] = 80, [W2] = 80, [CASE] = 10 })
    mates[mate:getID()] = 713
    local player = character(9, 'Player', { [INV] = 30 })
    player:put(INV, glass)
    mate:put(INV, glass)
    fillTo(mate, K.RESERVE)
    clock = clock + K.DEEP_S
    local pass = K.bagKeep(mate, player)
    check(#pass.cased == 0 and mate:countIn(INV, glass) == 1, 'room for supplies must not displace the run glass')
    check(mate:getCharVar(markGlass) == 0, 'the run glass is not marked as loot')
    clock = clock + K.DEEP_S
    K.bagKeep(mate, player)
    check(player:getItemCount(glass) == 1 and mate:getItemCount(glass) == 1, 'next pass retains both original glasses')

    -- Emulate an old save with a glass already marked in the Mog Case, alongside actual loot.
    mate:put(CASE, glass)
    mate:setCharVar(markGlass, 1)
    mate:put(CASE, JUNK, 3)
    mate:setCharVar(string.format('%s%d', K.CASE_PREFIX, JUNK), 3)
    K.bagOut(mate, player)
    check(player:getItemCount(glass) == 1 and mate:countIn(CASE, glass) == 1, 'dismissal keeps a legacy glass on the member')
    check(player:getItemCount(JUNK) == 3 and mate:getItemCount(JUNK) == 0, 'dismissal still hands over ordinary loot')
end

-- A manually assigned outfit on a returning recruit, with all inventory slots occupied.
do
    local card = { id = 900, mjob = 11, equip = { [11] = { [0] = SWORD, [4] = HAT, [3] = BOLT } } }
    local function fullBody(id)
        local b = character(id, 'Recall', { [INV] = 4, [W1] = 12 })
        mates[id] = card.id
        b:put(INV, SPARE)
        b:put(INV, RING)
        b:equipItem(RING, INV, 13)
        b:put(INV, SHIHEI)
        b:put(INV, JUNK)
        return b
    end

    local b = fullBody(21000311)
    local e = { name = 'Recall', rec = 1 }
    check(b:getFreeSlotsCount() == 0, 'the recall starts with a full inventory')
    K.dress(b, owner, e, card, 'apply')
    check(b:getEquipID(0) == SWORD and b:getEquipID(4) == HAT, 'the manual outfit is equipped on the first pass')
    check(b:countIn(W1, SPARE) == 1 and b:countIn(INV, BOLT) == 99, 'the spare goes into a wardrobe before issuing ammo')
    check(b:getEquipID(13) == RING and b:countIn(INV, SHIHEI) == 1 and b:countIn(INV, JUNK) == 1, 'no displaced ring or lost tools')
    K.dress(b, owner, e, card, 'sync')
    check(b:getItemCount(SWORD) == 1 and b:getItemCount(HAT) == 1 and b:getItemCount(SPARE) == 1, 'no duplicates on another pass')
    K.strip(b)
    check(b:getItemCount(SPARE) == 1 and b:getItemCount(SWORD) == 0, 'only issued pieces are reclaimed')
    K.dress(b, owner, e, card, 'apply')
    check(b:getEquipID(0) == SWORD and b:getEquipID(4) == HAT and b:getEquipID(3) == BOLT, 'same manual outfit after reissue')

    local blocked = fullBody(21000312)
    level3 = true
    check(not K.makeOutfitRoom or not K.makeOutfitRoom(blocked), 'never move items in personal bag mode')
    level3, perks.sharedGear = false, false
    check(not K.makeOutfitRoom or not K.makeOutfitRoom(blocked), 'gear sharing off remains off')
    perks.sharedGear = true
    BotMoveItem = function() return false end
    K.dress(blocked, owner, e, card, 'apply')
    check(blocked:countIn(INV, SPARE) == 1 and blocked:getCharVar('[RG]' .. HAT) == 0, 'a denied transfer keeps items and marks intact')
    BotMoveItem = moveItem
end

print(string.format('%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
