-----------------------------------
-- (2026-12-15, Discord Syfin "Inventory Full", Jaymz "auto gear rusty bolt") a New mate's issued gear lives in its Mog
-- Wardrobes, so its inventory stays free (squad_recruit_kit.lua K.outfit, K.toWardrobe, K.tidyIssued); the bots' own ammunition
-- restock keeps off a mate whose outfit names its ammunition (bots_live_fixes.lua L.kitAmmo); a sell trip that sold nothing
-- says why (bots_craft.lua C.unsoldReason, bots_live_jobtalk.lua unsoldKey). Runs the real kit and bots_live_fixes.lua;
-- the two sell pieces are cut out of their files. Stand-ins only: no map server, no database.
--   luajit test_squad_kit_wardrobes.lua <server root>
-----------------------------------
local ROOT = assert(arg and arg[1], 'usage: test_squad_kit_wardrobes.lua <server root>')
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

local CROSSBOW, BOLT, ACID, SWORD, HAT, BODYP, JUNK = 17217, 17336, 18148, 16535, 12448, 12576, 880
local INV, W1, W2 = 0, 8, 10

xi = {
    itemState = { EQUIPPED = 5 }, job = { WAR = 1, RNG = 11, NIN = 13, COR = 17 }, settings = { main = {} },
    msg = { channel = { SYSTEM_3 = 6 } }, objType = { PC = 1, MOB = 2 }, slot = { RANGED = 2, AMMO = 3 },
    inv = { INVENTORY = INV, MOG_SAFE = 1, MOG_CASE = 7, WARDROBE = W1, WARDROBE_2 = W2 },
    item = {}, bots = {},
}
GetReadOnlyItem = function(id)
    return {
        getName = function() return 'item_' .. id end,
        getFlag = function() return 0 end,
        getSkillType = function() return (id == BOLT or id == ACID) and 26 or 0 end,
    }
end
Module = { new = function() return {} end }
package.preload['modules/module_utils'] = function() return true end
package.preload['modules/custom/lua/squad_bags'] = function() return { worldOn = function() return false end } end
package.preload['modules/custom/v2/member'] = function() return true end
package.preload['modules/custom/lua/squad_food'] = function() return { enabled = false } end
package.preload['modules/custom/lua/bots_ammo'] = function()
    return { ranged = { [CROSSBOW] = { 26, 0 } }, ammo = { [BOLT] = { 26, 0, 1 }, [ACID] = { 26, 0, 1 } } }
end
package.preload['modules/custom/lua/bots_npc_prices'] = function() return { [BOLT] = 5 } end
local L = { FEATURES = {}, mode = function() return 'on' end, log = function() end, extend = function() end, SUPPLY_DEFAULT = 'free' }
package.preload['modules/custom/lua/bots_live'] = function() return L end
for _, name in ipairs({ 'bots_inventory', 'bots_craft', 'bots_gear', 'bots_party', 'bots_bcnm' }) do
    package.preload['modules/custom/lua/' .. name] = function() return {} end
end

-- ---------------------------------------------------------------- a character with bags: slots in containers
local chars = {}
local function character(id, name, sizes)
    local c = { vars = {}, locals = {}, worn = {}, size = sizes, bags = {}, said = {} }
    for k in pairs(sizes) do c.bags[k] = {} end
    chars[id] = c
    function c:getID() return id end
    function c:getName() return name end
    function c:getMainJob() return 11 end
    function c:getMainLvl() return 75 end
    function c:getSubJob() return 0 end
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
    function c:countIn(loc, item)
        local n = 0
        for _, r in pairs(self.bags[loc] or {}) do if r.id == item then n = n + r.qty end end
        return n
    end
    function c:delItem(item, n, loc)
        for l, bag in pairs(self.bags) do
            if loc == nil or l == loc then
                for s, r in pairs(bag) do
                    if r.id == item and r.qty >= n then
                        r.qty = r.qty - n
                        if r.qty == 0 then
                            bag[s] = nil
                            for slot, w in pairs(self.worn) do
                                if w.c == l and w.s == s then self.worn[slot] = nil end
                            end
                        end
                        return true
                    end
                end
            end
        end
        return false
    end
    function c:delItemAt(item, n, loc, slot)
        local row = self.bags[loc][slot]
        if not row or row.id ~= item or row.qty ~= n or self:wornAt(loc, slot) then return false end
        self.bags[loc][slot] = nil
        return true
    end
    local function handle(self, loc, s, r)
        return {
            getID = function() return r.id end, getQuantity = function() return r.qty end,
            getLocationID = function() return loc end, getSlotID = function() return s end,
            getSignature = function() return r.signature or '' end,
            getExDataRaw = function()
                if r.unreadable then error('no instance data') end
                local raw = {}
                for i = 0, 23 do raw[i] = 0 end
                raw[23] = r.augment or 0
                return raw
            end,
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
    return c
end

local moves = 0
local function moveItem(charId, from, slot, to, qty)
    local c = chars[charId]
    local r = c and c.bags[from] and c.bags[from][slot]
    if not r or c:wornAt(from, slot) or c:getFreeSlotsCount(to) < 1 or qty ~= r.qty then
        return false, 'refused'
    end
    c.bags[from][slot] = nil
    c:put(to, r.id, r.qty)
    moves = moves + 1
    return true, ''
end

xi.v2 = { member = { perk = function() return true end, control = function() return 'owner' end } }
assert(loadfile(ROOT .. '/modules/custom/lua/bots_live_fixes.lua'))()
assert(loadfile(ROOT .. '/modules/custom/lua/squad_recruit_kit.lua'))()
local K = xi.recruits.kit
xi.recruits.tell = function() end

local OUTFIT = { [0] = SWORD, [2] = CROSSBOW, [3] = BOLT, [4] = HAT, [5] = BODYP }
local mate = { id = 7, mjob = 11, mlvl = 75, equip = { [11] = OUTFIT } }

-- ---------------------------------------------------------------- 1. issued gear goes into a wardrobe
print('== 1. issued pieces end in a wardrobe, the ammunition in the inventory')
BotMoveItem = moveItem
local body = character(21000001, 'Zell', { [INV] = 30, [W1] = 80, [W2] = 80 })
local changed, missing = K.outfit(body, mate, true, nil, OUTFIT)
check(changed and missing == 0, 'issued, nothing missing')
check(body:countIn(W1, SWORD) == 1 and body:countIn(W1, HAT) == 1 and body:countIn(W1, BODYP) == 1 and body:countIn(W1, CROSSBOW) == 1,
    'the four pieces sit in Mog Wardrobe 1')
check(body:countIn(INV, BOLT) == 99 and body:used(INV) == 1, 'only the stack of bolts in its inventory')
check(body:getEquipID(0) == SWORD and body:getEquipID(4) == HAT and body:getEquipID(2) == CROSSBOW and body:getEquipID(3) == BOLT,
    'all worn (from the wardrobe)')
check(body.worn[0].c == W1, 'the sword is worn from the wardrobe')
check(body:getCharVar('[RG]' .. SWORD) == 1 and body:getCharVar('[RN]' .. SWORD) == 1, 'marked as issued, once')
check(body:getLocalVar('SQUAD_AMMO_KIT') == 0, 'K.outfit alone sets no ammunition mark (K.dress does)')

print('== 1b. one free place in a full inventory is enough now')
local full = character(21000002, 'Ana', { [INV] = 30, [W1] = 80, [W2] = 80 })
for i = 1, 29 do full:put(INV, JUNK + i, 1) end
local outfit2 = { [0] = SWORD, [4] = HAT, [5] = BODYP }
changed, missing = K.outfit(full, mate, true, nil, outfit2)
check(missing == 0 and full:countIn(W1, SWORD) == 1 and full:countIn(W1, HAT) == 1 and full:countIn(W1, BODYP) == 1, 'three pieces through one free place')
check(full:getFreeSlotsCount() == 1, 'the free place is still free')
check(full:getEquipID(5) == BODYP, 'and worn')

print('== 1c. the first wardrobe full: the next one')
local w1full = character(21000003, 'Bo', { [INV] = 30, [W1] = 1, [W2] = 80 })
w1full:put(W1, JUNK, 1)
K.outfit(w1full, mate, true, nil, { [4] = HAT })
check(w1full:countIn(W2, HAT) == 1, 'in Mog Wardrobe 2')

-- ---------------------------------------------------------------- 2. the clean-up pass
print('== 2. what was issued into the inventory before goes to a wardrobe')
local old = character(21000004, 'Cy', { [INV] = 30, [W1] = 80, [W2] = 80 })
old:put(INV, HAT, 1)
old:setCharVar('[RG]' .. HAT, 1)
old:setCharVar('[RN]' .. HAT, 1)
old:put(INV, BODYP, 1)
old:setCharVar('[RG]' .. BODYP, 3) -- (its own starting piece the outfit uses)
old:put(INV, SWORD, 1)
old:setCharVar('[RG]' .. SWORD, 1)
old:setCharVar('[RN]' .. SWORD, 1)
old:equipItem(SWORD, INV, 0) -- (worn from the inventory: stays)
old:put(INV, BOLT, 60)
old:setCharVar('[RG]' .. BOLT, 2)
old:put(INV, JUNK, 1)
local before = moves
K.outfit(old, mate, false, nil, { [0] = SWORD, [3] = BOLT, [4] = HAT, [5] = BODYP })
check(old:countIn(W1, HAT) == 1 and old:countIn(INV, HAT) == 0, 'the issued hat moved')
check(old:countIn(W1, BODYP) == 1 and old:getCharVar('[RG]' .. BODYP) == 3, 'its own body piece moved, still its own (3)')
check(old:countIn(INV, SWORD) == 1 and old:getEquipID(0) == SWORD, 'the worn sword stays where it is')
check(old:countIn(INV, BOLT) == 60 and old:countIn(INV, JUNK) == 1, 'ammunition and its own things stay in the inventory')
check(moves - before == 2, 'two moves')
check(old:getEquipID(4) == HAT and old:getEquipID(5) == BODYP, 'and put on from the wardrobe')

-- ---------------------------------------------------------------- BotMoveItem missing: as before
print('== no BotMoveItem: the inventory, as before')
BotMoveItem = nil
local plain = character(21000005, 'Di', { [INV] = 30, [W1] = 80, [W2] = 80 })
changed, missing = K.outfit(plain, mate, true, nil, outfit2)
check(missing == 0 and plain:countIn(INV, SWORD) == 1 and plain:countIn(INV, HAT) == 1 and plain:used(W1) == 0, 'all in the inventory')
local tight = character(21000006, 'Ed', { [INV] = 30, [W1] = 80, [W2] = 80 })
for i = 1, 29 do tight:put(INV, JUNK + i, 1) end
changed, missing = K.outfit(tight, mate, true, nil, outfit2)
check(missing == 2, string.format('one free place: two pieces missing, as before (got %s)', tostring(missing)))
check(K.tidyIssued(tight) == 0, 'no clean-up without it')
BotMoveItem = function() return false, 'zoning' end
local refused = character(21000007, 'Fa', { [INV] = 30, [W1] = 80, [W2] = 80 })
changed, missing = K.outfit(refused, mate, true, nil, outfit2)
check(missing == 0 and refused:countIn(INV, SWORD) == 1 and refused:used(W1) == 0, 'a refused move: it stays in the inventory')
BotMoveItem = moveItem

-- ---------------------------------------------------------------- 3. the bots' ammunition restock
print('== 3. no Rusty Bolts over the outfit\'s Acid Bolts')
local owner = character(4, 'Jaymz', { [INV] = 30 })
local thf = character(21000010, 'Gin', { [INV] = 30, [W1] = 80, [W2] = 80 })
local free = character(21000011, 'Stray', { [INV] = 30, [W1] = 80, [W2] = 80 })
for _, b in ipairs({ thf, free }) do
    b:put(INV, CROSSBOW, 1)
    b:equipItem(CROSSBOW, INV, 2)
    function b:getPartyLeader() return owner end
end
GetPlayerByID = function(id) return chars[id] end
BotIsBot = function(id) return id >= 21000000 end
BotList = function() return { [thf:getID()] = { online = true }, [free:getID()] = { online = true } } end
thf:put(INV, ACID, 99)
thf:setLocalVar('SQUAD_AMMO_KIT', ACID)
check(L.kitAmmo(thf) == ACID and L.kitAmmo(free) == 0, 'the mark: the mate\'s outfit ammunition; none on a free bot')
L.fieldTopUp()
check(thf:countIn(INV, BOLT) == 0, 'the mate gets no bolts of the bots\' own')
check(thf:getEquipID(3) == ACID, 'its empty slot gets its outfit\'s Acid Bolts')
check(free:countIn(INV, BOLT) > 0 and free:getEquipID(3) == BOLT, 'a free bot still gets its bolts, worn')
check(L.supplyNeed(thf, 'ammo') == nil, 'no ammunition need is asked for (supplies)')
thf:setLocalVar('SQUAD_AMMO_KIT', 0)
thf:unequipItem(3)
thf:delItem(ACID, 99, INV)
clock = clock + 100
L.fieldTopUp()
check(thf:countIn(INV, BOLT) > 0, 'a mate whose outfit names no ammunition: restocked as before')

-- ---------------------------------------------------------------- 5. why a sell trip sold nothing
print('== 5. the line when nothing sold')
local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local s = f:read('*a')
    f:close()
    return s
end

local craftSrc = readAll(ROOT .. '/modules/custom/lua/bots_craft.lua')
local a = craftSrc:find('function C.unsoldReason(bot)', 1, true)
local b = a and craftSrc:find('\nend\n', a, true)
check(a and b, 'C.unsoldReason found')
local plan, room = { {}, {}, {} }, 0
local env = setmetatable({
    C = {}, BotAucCount = function() return 6 end,
    sellPlan = function() return plan[1], plan[2], false, {}, plan[3] end,
    wanted = function() return {} end, craftOfBot = function() return 1 end,
    listRoom = function() return room end,
}, { __index = _G })
local chunk = assert((loadstring or load)(craftSrc:sub(a, b + 4), '=unsoldReason'))
setfenv(chunk, env)
chunk()
local reason = env.C.unsoldReason
check(reason({}) == 'kept', 'nothing it may sell: kept')
plan = { { { id = 1 } }, {}, {} }
check(reason({}) == 'listings', 'worth a listing and no listing left: listings')
room = 2
check(reason({}) == nil, 'listings left: no special reason')
plan = { {}, { { id = 2 } }, {} }
check(reason({}) == nil, 'something for a shop: no special reason')

local talk = readAll(ROOT .. '/modules/custom/lua/bots_live_jobtalk.lua')
check(talk:find('sellkept  = {', 1, true) and talk:find('sellnone  = {', 1, true), 'the two new lines are there')
local _, uses = talk:gsub('or unsoldKey%(bot%)', '')
check(uses == 2, 'both sell answers use it')
local c1 = talk:find('local function unsoldKey(bot)', 1, true)
local c2 = c1 and talk:find('\nend\n', c1, true)
local keyOf = assert((loadstring or load)(talk:sub(c1, c2 + 4) .. 'return unsoldKey', '=unsoldKey'))()
local why
package.loaded['modules/custom/lua/bots_craft'] = { unsoldReason = function() return why end }
why = 'kept'
check(keyOf({}) == 'sellkept', 'kept: "all I carry is my own gear"')
why = 'listings'
check(keyOf({}) == 'sellbackn', 'listings: the old line')
why = nil
check(keyOf({}) == 'sellnone', 'else: no word about listings')
package.loaded['modules/custom/lua/bots_craft'] = {}
check(keyOf({}) == 'sellbackn', 'an older bots_craft.lua: as before')

-- ---------------------------------------------------------------- 4. a drop it won while your bag was full
-- (2026-12-15, the owner: mate inventory) watchLoot / giveWon are replaced by the kit's bag keeping (K.bagKeep), which hands
-- over every item that is not the kit's: test_squad_mate_bag.lua
print('== 4. a drop it won while your bag was full comes to you later (K.bagKeep)')
local recSrc = readAll(ROOT .. '/modules/custom/lua/squad_recruits.lua'):gsub('\r\n', '\n')
check(not recSrc:find('local function watchLoot', 1, true) and recSrc:find('R.bagKeep(bot, owner, e, r)', 1, true) ~= nil,
    'the hand-back is the kit\'s bag keeping now')
check(type(K.bagKeep) == 'function', 'K.bagKeep is there')

-- A persisted pair can be the exact reverse of the two copies still worn on login.
-- The native equip action rejects an attempt to use the copy on the opposite hand.
do
    local main, sub = 16450, 16480
    local saved = { [0] = main, [1] = sub }
    local function reversed(id)
        local bot = character(id, 'Pair', { [INV] = 10, [W1] = 10, [W2] = 10 })
        bot:put(W1, main)
        bot:put(W2, sub)
        bot:equipItem(sub, W2, 0)
        bot:equipItem(main, W1, 1)
        return bot
    end
    local b = reversed(22000001)
    local changedPair, absent = K.outfit(b, mate, true, nil, saved)
    check(changedPair and absent == 0 and b:getEquipID(0) == main and b:getEquipID(1) == sub,
        'shared outfit moves both original copies to their saved hands')
    check(b:getItemCount(main) == 1 and b:getItemCount(sub) == 1, 'no extra copies on recall')
    check(not K.outfit(b, mate, false, nil, saved), 'the next pass does not repeat the swap')
    local own = reversed(22000002)
    local moved, missingPair = K.wear(own, saved, true)
    check(moved and missingPair == 0 and own:getEquipID(0) == main and own:getEquipID(1) == sub,
        'the owned bag path restores a reversed pair as well')
    local busy = reversed(22000003)
    busy.isEngaged = function() return true end
    K.outfit(busy, mate, true, nil, saved)
    check(busy:getEquipID(0) == sub and busy:getEquipID(1) == main, 'no swapping during combat')
    local denied = reversed(22000004)
    local equip = denied.equipItem
    denied.equipItem = function(self, id, loc, slot)
        if id == sub and slot == 1 then return end
        equip(self, id, loc, slot)
    end
    K.wear(denied, saved, true)
    check(denied:getEquipID(0) == sub and denied:getEquipID(1) == main, 'a rejected offhand restores the previous pair')

    -- The desired main can be the current offhand even if an unrelated weapon occupies main.
    local function partial(id)
        local bot = reversed(id)
        bot:put(W1, SWORD)
        bot:equipItem(SWORD, W1, 0)
        return bot
    end
    local ownedPair = partial(22000401)
    local changedOwned, pending = K.wear(ownedPair, saved, true)
    check(changedOwned and pending == 0 and ownedPair:getEquipID(0) == main and ownedPair:getEquipID(1) == sub,
        'owned: the saved main moves from sub in one pass with an unrelated main')
    local sharedPair = partial(22000402)
    K.outfit(sharedPair, mate, true, nil, saved)
    check(sharedPair:getEquipID(0) == main and sharedPair:getEquipID(1) == sub,
        'shared: the saved main moves from sub in one pass with an unrelated main')
    local refused = partial(22000403)
    local normalEquip = refused.equipItem
    refused.equipItem = function(self, id, loc, slot)
        if slot == 0 and id == main then return end
        normalEquip(self, id, loc, slot)
    end
    local changedRefused, absentPair = K.wear(refused, saved, true)
    check(not changedRefused and absentPair == 0 and refused:getEquipID(0) == SWORD and refused:getEquipID(1) == main,
        'a denied main preserves both original hands without a second equip pass')
    local absent = partial(22000404)
    absent:delItem(sub, 1, W2)
    local _, absentCount = K.wear(absent, saved, true)
    check(absentCount == 1 and absent:getEquipID(0) == SWORD and absent:getEquipID(1) == main,
        'an absent replacement never disarms the original offhand')
end

-- In a full bag the previous stack has to leave before the replacement comes in.
-- A capped refill can be smaller than what left and still belongs to the kit.
do
    local b = character(22000005, 'Reload', { [INV] = 1 })
    b:put(INV, BOLT, 30)
    b:setCharVar('[RG]' .. BOLT, 2)
    local add = b.addItem
    b.addItem = function(self, id, n) return add(self, id, math.min(n, 12)) end
    local refilled, absent = K.outfit(b, mate, true, nil, { [3] = BOLT })
    check(refilled and absent == 0 and b:getItemCount(BOLT) == 12 and b:getCharVar('[RG]' .. BOLT) == 2,
        'a smaller full-bag refill is still marked as issued')
    K.outfit(b, mate, true, nil, {})
    check(b:getItemCount(BOLT) == 0, 'the replacement is taken back when the outfit changes')
end

-- A recruit can bring its own armor into the shared outfit. Replacing
-- that armor must not leave it undressed if the new issue or equip fails.
for _, refusedStep in ipairs({ 'issue', 'equip' }) do
    local b = character(22000310, 'Original', { [INV] = 1, [W1] = 4 })
    local replacement = BODYP + 1
    b:put(W1, BODYP)
    b:equipItem(BODYP, W1, 5)
    K.outfit(b, mate, true, nil, { [5] = BODYP })
    check(b:getCharVar('[RG]' .. BODYP) == 3, 'the recruit owns the original armor')
    local add, equip = b.addItem, b.equipItem
    if refusedStep == 'issue' then
        b.addItem = function() return false end
    else
        b.equipItem = function() end
    end

    K.outfit(b, mate, true, nil, { [5] = replacement })
    check(b:getEquipID(5) == BODYP and b:getCharVar('[RG]' .. BODYP) == 3,
          'refused ' .. refusedStep .. ' leaves the original armor in use')
    b.addItem, b.equipItem = add, equip
    K.outfit(b, mate, false, nil, { [5] = replacement })
    check(b:getEquipID(5) == replacement and b:getItemCount(replacement) == 1 and b:getCharVar('[RG]' .. BODYP) == 0,
          'retry equips a single replacement and retires the old outfit mark')
    K.strip(b)
    check(b:getItemCount(BODYP) == 1 and b:getItemCount(replacement) == 0 and b:getCharVar('[RO]' .. BODYP) == 1,
          'release reclaims exactly the issued replacement')
end

-- A refused issue must not tag a piece the bot gets for itself later.
for k, result in ipairs({ false, true }) do
    local b = character(22000100 + k, 'Owned', { [INV] = 10, [W1] = 10 })
    b.addItem = function() return result end -- neither call actually added anything
    local _, absent = K.outfit(b, mate, true, nil, { [4] = HAT })
    check(absent == 1 and b:getCharVar('[RG]' .. HAT) == 0 and b:getCharVar('[RN]' .. HAT) == 0,
        'a failed issue has no claim to a future piece')
    b:put(W1, HAT)
    b:equipItem(HAT, W1, 4)
    K.outfit(b, mate, true, nil, {})
    check(b:getEquipID(4) == HAT and b:getItemCount(HAT) == 1, 'its own new gear survives the next outfit pass')
end
-- A pair may use one original and one issued copy, even on the first call.
do
    local ring = 13440
    local pair = { [13] = ring, [14] = ring }
    local b = character(22000200, 'Mixed', { [INV] = 10, [W1] = 10 })
    b:put(W1, ring)
    K.outfit(b, mate, true, nil, pair)
    check(b:getItemCount(ring) == 2 and b:getCharVar('[RG]' .. ring) == 3 and
        b:getCharVar('[RN]' .. ring) == 1 and b:getCharVar('[RO]' .. ring) == 1,
        'first pair records both original and issued quantities')
    local delete = b.delItemAt
    b.delItemAt = function() return false end
    K.outfit(b, mate, true, nil, {})
    check(b:getItemCount(ring) == 2 and b:getCharVar('[RN]' .. ring) == 1 and b:getCharVar('[RG]' .. ring) == 3,
        'a failed return keeps the outstanding quantity on a mixed pair')
    b.delItemAt = delete
    K.outfit(b, mate, true, nil, {})
    check(b:getItemCount(ring) == 1 and b:getCharVar('[RN]' .. ring) == 0 and b:getCharVar('[RO]' .. ring) == 1,
        'retry removes one and keeps the original reserved')
    K.outfit(b, mate, true, nil, { [13] = ring })
    K.outfit(b, mate, true, nil, pair)
    b:unequipItem(14)
    b:delItem(ring, 1, W1)
    K.outfit(b, mate, true, nil, {})
    check(b:getItemCount(ring) == 1 and b:getCharVar('[RN]' .. ring) == 0,
        'a missing duplicate does not turn a mixed pair into a claim on the final original')
end

-- Ordinary delItem searches from the first matching slot, including augmented originals.
for i, mode in ipairs({ 'augment', 'signature', 'both special', 'unknown', 'older api', 'legacy mixed' }) do
    local ring = 13440
    local b = character(22000300 + i, 'SameBag', { [INV] = 10, [W1] = 10 })
    b:put(W1, ring)
    local original = b.bags[W1][1]
    if mode == 'signature' then original.signature = 'Crafted' else original.augment = 9 end
    b:put(W1, ring)
    b:setCharVar('[RG]' .. ring, mode == 'legacy mixed' and 1 or 3)
    b:setCharVar('[RN]' .. ring, 1)
    if mode == 'both special' then b.bags[W1][2].signature = 'Personal' end
    if mode == 'unknown' then b.bags[W1][2].unreadable = true end
    if mode == 'older api' then b.delItemAt = nil end
    K.outfit(b, mate, true, nil, {})
    check(b.bags[W1][1] == original, mode .. ' leaves the original untouched')
    local defer = mode == 'both special' or mode == 'unknown' or mode == 'older api'
    check(b:getItemCount(ring) == (defer and 2 or 1) and b:getCharVar('[RN]' .. ring) == (defer and 1 or 0),
        mode .. ' removes only a plain copy or keeps the issue pending')
end

print(string.format('%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
