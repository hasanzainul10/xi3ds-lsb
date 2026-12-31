-----------------------------------
-- Squadmates V2 (2026-12-12, the owner: the "Supplies" perk makes everything free, world level 3 stays "nothing is free"):
-- a squad mate's body gets its juice, medicine and the items its Use item rules ask for as real items in its bag, and the
-- juice and medicine you traded to it are moved into its bag, never copied (squad_recruit_kit.lua K.supplies, K.supplyFor,
-- K.suppliesBack). Runs the real squad_meds.lua and squad_juice.lua lists. Stand-ins only: no server, no database.
--   luajit test_v2_body_supplies.lua <server root>
-----------------------------------
local ROOT = assert(arg and arg[1], 'usage: test_v2_body_supplies.lua <server root>')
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

-- ---------------------------------------------------------------- the stand-in world
local W = { level3 = false, supplies = true }
xi = { itemState = { EQUIPPED = 5 }, job = { WAR = 1, WHM = 3 }, settings = { main = {} }, msg = { channel = {} } }
Module = { new = function() return {} end }
package.preload['modules/module_utils'] = function() return true end
package.preload['modules/custom/lua/squad_bags'] = function()
    return { worldOn = function() return W.level3 end, mode = function() return W.level3 end }
end
-- (2026-12-12, the owner: trade one first) the unlock record of custom/v2/items.lua: SQUAD_ITEMU_<id> on the owner; a Rare
-- item: W.rare[id]; anything that is no item to unlock: W.notItem[id]
W.rare, W.notItem = {}, { [17016] = true, [17017] = true, [17018] = true }
package.preload['modules/custom/v2/member'] = function()
    xi.v2 = { member = {
        perk = function(_, name) return name == 'supplies' and W.supplies end,
        control = function() return 'owner' end,
    } }
    xi.v2.items = {
        why = function(id) return W.notItem[id] and 'gear' or nil end,
        unlocked = function(o, id) return o ~= nil and o:getCharVar('SQUAD_ITEMU_' .. id) == 1 end,
        isRare = function(id) return W.rare[id] == true end,
        bodyOwner = function(id) return GetPlayerByID(xi.recruits.ownerOf(id)) end,
    }
    return true
end
package.preload['modules/custom/lua/squad_food'] = function() return { enabled = false } end
local P = {}
package.preload['modules/custom/lua/bots_party'] = function() return P end
for _, name in ipairs({ 'bots_inventory', 'bots_craft', 'bots_live', 'bots_gear' }) do
    package.preload['modules/custom/lua/' .. name] = function() return {} end
end

-- a character whose bag has `size` slots, one per item kind
local function character(id, level, maxMp, size)
    local c = { vars = {}, bag = {}, size = size or 30, level = level, maxMp = maxMp or 0 }
    function c:getID() return id end
    function c:getMainJob() return 3 end
    function c:getMainLvl() return self.level end
    function c:getMaxMP() return self.maxMp end
    function c:getCharVar(k) return self.vars[k] or 0 end
    function c:setCharVar(k, v) self.vars[k] = (v ~= 0) and v or nil end
    c.locals = {}
    function c:getLocalVar(k) return self.locals[k] or 0 end
    function c:setLocalVar(k, v) self.locals[k] = v end
    function c:getCharVarsWithPrefix(prefix)
        local out = {}
        for k, v in pairs(self.vars) do
            if k:sub(1, #prefix) == prefix then
                out[k] = v
            end
        end

        return out
    end

    function c:isEngaged() return self.engaged == true end
    function c:getItemCount(item) return self.bag[item] or 0 end
    function c:getFreeSlotsCount()
        local used = 0
        for _, n in pairs(self.bag) do
            if n > 0 then
                used = used + 1
            end
        end

        return self.size - used
    end

    function c:addItem(item, n)
        if (self.bag[item] or 0) == 0 and self:getFreeSlotsCount() < 1 then
            return false
        end

        self.bag[item] = (self.bag[item] or 0) + n
        return true
    end

    function c:delItem(item, n)
        if (self.bag[item] or 0) < n then
            return false
        end

        self.bag[item] = self.bag[item] - n
        return true
    end

    function c:findItems(item)
        if (self.bag[item] or 0) == 0 then
            return {}
        end

        return { { getLocationID = function() return 0 end, state = function() return 0 end } }
    end

    return c
end

local BODY, OWNER, MATE = 21000001, 4, 7
local owner = character(OWNER, 75)
GetPlayerByID = function(id) return id == OWNER and owner or nil end

assert(loadfile(string.format('%s/modules/custom/lua/squad_recruit_kit.lua', ROOT)))()
local K = xi.recruits.kit
xi.recruits.mateOf = function(id) return id == BODY and MATE or nil end
xi.recruits.ownerOf = function(id) return id == BODY and OWNER or nil end
local mate = { id = MATE, mjob = 3 }

local ANTIDOTE, EYE, HOLY, ECHO, HIPOT, APPLE, GRAPE = 4148, 4150, 4154, 4151, 4116, 4423, 4441
local function count(prefix, id) return function(c) return c:getCharVar(prefix .. id) end end
local function sqm(id) return string.format('[SqM]%d:%d', MATE, id) end
local function sqj(id) return string.format('[SqJ]%d:%d', MATE, id) end

-- ---------------------------------------------------------------- the free stock
print('== nothing unlocked: nothing free (trade one first)')
local fresh = character(21000003, 30, 300)
K.supplies(fresh, owner, mate)
check(fresh:getItemCount(ANTIDOTE) == 0 and fresh:getItemCount(ECHO) == 0 and fresh:getItemCount(APPLE) == 0, 'no unlock: no free stock')
check(K.supplyFor(fresh, HIPOT) == false and fresh:getItemCount(HIPOT) == 0, 'no unlock: a Use item rule gets nothing free')
for _, id in ipairs({ ANTIDOTE, EYE, HOLY, ECHO, HIPOT, APPLE, GRAPE }) do
    owner:setCharVar('SQUAD_ITEMU_' .. id, 1)
end

print('== levels 1-2 with the Supplies perk: nothing kept in its bag, one when asked (the owner, 12-12)')
local body = character(BODY, 30, 300)
K.supplies(body, owner, mate)
check(body:getItemCount(ANTIDOTE) == 0 and body:getItemCount(ECHO) == 0 and body:getItemCount(APPLE) == 0, 'no stock kept: its bag stays free')
check(K.supplyFor(body, ANTIDOTE) == true and body:getItemCount(ANTIDOTE) == 1 and count('[RS]', ANTIDOTE)(body) == 1, 'asked for: one, counted ([RS])')
K.supplies(body, owner, mate)
check(body:getItemCount(ANTIDOTE) == 1, 'just issued: it stays for its use (K.SUPPLY_HOLD)')
body.locals[K.ISSUED_AT .. ANTIDOTE] = os.time() - K.SUPPLY_HOLD - 1
K.supplies(body, owner, mate)
check(body:getItemCount(ANTIDOTE) == 0 and count('[RS]', ANTIDOTE)(body) == 0, 'not used: back at the next look')
check(K.supplyFor(body, APPLE) == true and body:getItemCount(APPLE) == 1, 'a juice when asked')
body.bag[APPLE] = 0 -- (used)
check(K.supplyFor(body, APPLE) == true and body:getItemCount(APPLE) == 1, 'used: one again when asked (no limit, no town)')
body.bag[APPLE] = 0
K.supplyCheck(body)
print('== its own items stay its own')
body.bag[EYE] = (body.bag[EYE] or 0) + 3 -- (it bought three)
K.supplyFor(body, ANTIDOTE)
W.supplies = false
K.supplies(body, owner, mate)
check(body:getItemCount(EYE) == 3 and body:getItemCount(ANTIDOTE) == 0, 'the perk off: free items go back, what it had itself stays')
W.supplies = true

-- ---------------------------------------------------------------- your traded counts
-- (2026-12-12, the owner: "with unlimited supply it needs no counter") the perk on: your Classic counts stay yours; the
-- perk off: they move into its bag, never copied
print('== the perk on: your counts stay yours, the free stock is enough')
owner:setCharVar(sqm(ECHO), 5)
owner:setCharVar(sqj(GRAPE), 3)
K.supplies(body, owner, mate)
check(owner:getCharVar(sqm(ECHO)) == 5 and owner:getCharVar(sqj(GRAPE)) == 3, 'the counts on you stay')
check(count('[RT]', ECHO)(body) == 0 and body:getItemCount(ECHO) == 0, 'nothing moved in, nothing kept: its Echo Drops come when asked')

print('== the perk off: your traded juice and medicine move into its bag, never copied')
W.supplies = false
K.supplies(body, owner, mate)
check(owner:getCharVar(sqm(ECHO)) == 0 and owner:getCharVar(sqj(GRAPE)) == 0, 'the counts on you are emptied')
check(body:getItemCount(ECHO) == 5 and count('[RT]', ECHO)(body) == 5 and count('[RS]', ECHO)(body) == 0,
    'Echo Drops: your 5 in its bag, counted ([RT]); the free ones went back')
check(body:getItemCount(GRAPE) == 3, 'Grape Juice: your 3')
body.bag[ECHO] = 1 -- (it used four)
K.supplyCheck(body)
check(count('[RT]', ECHO)(body) == 1, 'used: what is left of yours is counted')

print('== the perk on again: what is left of yours goes back to your count, the free stock instead')
W.supplies = true
K.supplies(body, owner, mate)
check(owner:getCharVar(sqm(ECHO)) == 1 and owner:getCharVar(sqj(GRAPE)) == 3 and count('[RT]', ECHO)(body) == 0,
    'back on your count (1 Echo Drops, 3 Grape Juice), no marks')
check(body:getItemCount(ECHO) == 0 and K.supplyFor(body, ECHO) == true and body:getItemCount(ECHO) == 1, 'Echo Drops: none kept, one when asked')
body.locals[K.ISSUED_AT .. ECHO] = 0

print('== release (the perk off): yours back to your count')
W.supplies = false
K.supplies(body, owner, mate)
check(count('[RT]', ECHO)(body) == 1 and owner:getCharVar(sqm(ECHO)) == 0, 'moved in again')
K.leave(BODY, body, owner, { mate = MATE, name = 'Mira' })
check(owner:getCharVar(sqm(ECHO)) == 1 and owner:getCharVar(sqj(GRAPE)) == 3, 'what is left of yours is back on your count (1 Echo Drops, 3 Grape Juice)')
check(body:getItemCount(ECHO) == 0 and body:getItemCount(GRAPE) == 0 and body:getItemCount(HOLY) == 0, 'its bag holds none of them')
check(body:getItemCount(EYE) == 3, 'what it had itself stays')
check(count('[RT]', ECHO)(body) == 0 and count('[RS]', HOLY)(body) == 0, 'no marks left')

print('== called again (the perk off): moved in again, nothing copied across call - release - call')
local again = character(BODY, 45, 300)
K.supplies(again, owner, mate)
check(again:getItemCount(ECHO) == 1 and count('[RT]', ECHO)(again) == 1 and owner:getCharVar(sqm(ECHO)) == 0,
    'Echo Drops: your 1 moved in again')
K.leave(BODY, again, owner, { mate = MATE, name = 'Mira' })
check(owner:getCharVar(sqm(ECHO)) == 1 and owner:getCharVar(sqj(GRAPE)) == 3, 'and back to 1 (and 3 Grape Juice) at release: never copied')
owner:setCharVar(sqj(GRAPE), 0) -- (the next case has one slot for one kind: your other counts wait aside)
local echoAside = owner:getCharVar(sqm(ECHO))
owner:setCharVar(sqm(ECHO), 0)

print('== a full bag (the perk off): yours wait on your count')
local full = character(BODY, 30, 0, 3)
full.bag[17016], full.bag[17017], full.bag[17018] = 1, 1, 1
owner:setCharVar(sqm(ANTIDOTE), 6)
K.supplies(full, owner, mate)
check(full:getItemCount(ANTIDOTE) == 0 and owner:getCharVar(sqm(ANTIDOTE)) == 6, 'no free slot: nothing moved, nothing lost')
full.bag[17018] = 0
K.supplies(full, owner, mate)
-- (2026-12-15, the owner: mate inventory) a new stack leaves K.SUPPLY_ROOM places free for loot
check(full:getItemCount(ANTIDOTE) == 0, 'one slot free: still nothing (it is kept for loot)')
full.size = 3 + K.SUPPLY_ROOM
K.supplies(full, owner, mate)
check(full:getItemCount(ANTIDOTE) == 6 and owner:getCharVar(sqm(ANTIDOTE)) == 0, 'room past the reserve: moved on the next pass')
W.supplies = true
K.supplies(full, owner, mate)
check(owner:getCharVar(sqm(ANTIDOTE)) == 6 and full:getItemCount(ANTIDOTE) == 0, 'the perk on: back on your count')
check(full:getItemCount(EYE) == 0, 'a new free kind waits for K.SUPPLY_ROOM free slots (room for loot)')
K.leave(BODY, full, owner, { mate = MATE, name = 'Mira' })
check(owner:getCharVar(sqm(ANTIDOTE)) == 6, 'release: all 6 yours')
owner:setCharVar(sqm(ECHO), echoAside)
-- ---------------------------------------------------------------- level 3
print('== world level 3: nothing free, nothing moved')
W.level3 = true
local l3 = character(BODY, 30, 300)
K.supplies(l3, owner, mate)
check(l3:getItemCount(ANTIDOTE) == 0 and l3:getItemCount(ECHO) == 0 and owner:getCharVar(sqm(ECHO)) == 1, 'level 3: no free stock, your counts stay')
check(K.supplyFor(l3, HIPOT) == false and l3:getItemCount(HIPOT) == 0, 'level 3: a Use item rule gets nothing free')
W.level3 = false

-- ---------------------------------------------------------------- Use item rules
print('== a Use item rule asks for an item it does not carry')
local user = character(BODY, 50, 300)
check(K.supplyFor(user, HIPOT) == true and user:getItemCount(HIPOT) == 1, 'Hi-Potion: one issued now')
check(count('[RW]', HIPOT)(user) == 1, 'and kept from then on ([RW])')
user.bag[HIPOT] = 0
K.supplies(user, owner, mate)
check(user:getItemCount(HIPOT) == 0 and K.supplyFor(user, HIPOT) == true and user:getItemCount(HIPOT) == 1, 'used: none kept, one again when asked')
check(K.supplyFor(user, 17016) == false, 'an item that is no juice or medicine: not issued')
W.supplies = false
check(K.supplyFor(user, HIPOT) == false, 'the perk off: nothing issued')
K.supplies(user, owner, mate)
check(user:getItemCount(HIPOT) == 0 and count('[RW]', HIPOT)(user) == 0, 'the perk off: taken back, and no longer kept')
W.supplies = true

print('== a Rare item (an Anima, a Daedalus Wing): never kept, issued when asked, then none until a town')
xi.zoneType = { CITY = 1 }
local ANIMA, WING = 5261, 4202
W.rare[ANIMA], W.rare[WING] = true, true
owner:setCharVar('SQUAD_ITEMU_' .. ANIMA, 1)
owner:setCharVar('SQUAD_ITEMU_' .. WING, 1)
local promy = character(BODY, 50, 0)
function promy:getZone() local mask = self.town and 1 or 0; return { getTypeMask = function() return mask end } end
K.wantItems(promy, { WING })
K.supplies(promy, owner, mate)
check(promy:getItemCount(WING) == 0, 'not kept in its bag, even when a rule names it')
check(K.supplyFor(promy, WING) == true and promy:getItemCount(WING) == 1, 'asked for in the field: one, at once')
check(K.supplyFor(promy, ANIMA) == true and promy:getItemCount(ANIMA) == 1, 'each Rare item on its own (an Anima beside it)')
K.supplies(promy, owner, mate)
check(promy:getItemCount(WING) == 1, 'issued and not used yet: it stays until used')
promy.bag[WING] = 0 -- (used)
check(K.supplyFor(promy, WING) == false and promy:getItemCount(WING) == 0 and K.rareSpent(promy, WING), 'used: none when asked again')
K.supplies(promy, owner, mate)
check(K.supplyFor(promy, WING) == false, 'still none in the field after the next look')
check(promy:getItemCount(ANIMA) == 1 and not K.rareSpent(promy, ANIMA), 'the unused Anima stays, not spent')
local other = character(21000004, 50, 0)
local ownerOfBefore = xi.recruits.ownerOf
xi.recruits.ownerOf = function(id) return (id == BODY or id == 21000004) and OWNER or nil end
check(K.supplyFor(other, WING) == true and other:getItemCount(WING) == 1, 'another squad mate: its own one (one per mate)')
xi.recruits.ownerOf = ownerOfBefore
promy.town = true
K.supplies(promy, owner, mate)
check(promy:getItemCount(WING) == 0 and not K.rareSpent(promy, WING), 'a town: free again, still not put in its bag')
promy.town = false
check(K.supplyFor(promy, WING) == true and promy:getItemCount(WING) == 1, 'back in the field: one when asked')
owner:setCharVar('SQUAD_ITEMU_' .. ANIMA, 0)
K.supplies(promy, owner, mate)
check(promy:getItemCount(ANIMA) == 0, 'no longer unlocked: taken back')
print('== Use item rules: nothing kept in advance either (everything on demand)')
local ruler = character(BODY, 50, 0)
K.wantItems(ruler, { HIPOT })
K.supplies(ruler, owner, mate)
check(ruler:getItemCount(HIPOT) == 0, 'a rule names a Hi-Potion: still none in its bag until it is used')
print('== no owner at release (the perk off): the marks stay for the next time')
W.supplies = false
local alone = character(BODY, 30, 0)
owner:setCharVar(sqm(HOLY), 2)
K.supplies(alone, owner, mate)
K.leave(BODY, alone, nil, { mate = MATE, name = 'Mira' })
W.supplies = true
check(alone:getItemCount(HOLY) == 2 and count('[RT]', HOLY)(alone) == 2, 'yours stay in its bag, counted, until its owner is there')
check(alone:getItemCount(ANTIDOTE) == 0, 'free items go back all the same')

print('== owner unlocks, moved supplies and failed removals')
do
    local guest, b = character(91, 50), character(BODY, 50)
    guest:setCharVar('SQUAD_ITEMU_' .. ECHO, 1)
    guest:setCharVar('SQUAD_AI_' .. ECHO, 9)
    K.syncVars(guest, BODY, ECHO)
    check(K.mateVar('SQUAD_ITEMU_' .. ECHO) == nil and guest:getCharVar('SQUAD_ITEMU_' .. BODY) == 0,
        'the same number on an item and a card does not make an unlock a card setting')
    check(guest:getCharVar('SQUAD_AI_' .. BODY) == 9, 'an actual setting still follows its mate')
    K.settingsOut(guest, BODY, ECHO)
    check(guest:getCharVar('SQUAD_ITEMU_' .. ECHO) == 1, 'the owner keeps the unlock')

    guest:setCharVar(sqm(ECHO), 48)
    K.supplyMoveIn(b, guest, mate)
    check(b:getItemCount(ECHO) == 48 and guest:getCharVar(sqm(ECHO)) == 0, 'four stacks moved into the body')
    b.bag[ECHO] = 47 -- one used
    K.supplyMoveBack(b, guest, MATE)
    check(b:getItemCount(ECHO) == 0 and guest:getCharVar(sqm(ECHO)) == 47, 'all 47 left after use go back')
    K.supplyMoveBack(b, guest, MATE)
    check(guest:getCharVar(sqm(ECHO)) == 47, 'a second pass cannot pay twice')

    b.bag[GRAPE] = 2 -- its own
    guest:setCharVar(sqj(GRAPE), 3)
    K.supplyMoveIn(b, guest, mate)
    local del = b.delItem
    b.delItem = function(self, id, qty)
        if id == GRAPE and self.bag[id] < 5 then return false end
        return del(self, id, qty)
    end
    K.supplyMoveBack(b, guest, MATE)
    check(guest:getCharVar(sqj(GRAPE)) == 1 and count('[RT]', GRAPE)(b) == 2 and b:getItemCount(GRAPE) == 4,
        'only a successful removal is credited, the balance stays marked')
    b.delItem = del
    K.supplyMoveBack(b, guest, MATE)
    check(guest:getCharVar(sqj(GRAPE)) == 3 and count('[RT]', GRAPE)(b) == 0 and b:getItemCount(GRAPE) == 2,
        'a retry recovers the balance and leaves the body its own items')

    b.bag[HOLY] = 1
    b:setCharVar('[RS]' .. HOLY, 1)
    b.delItem = function() return false end
    K.supplyFreeBack(b)
    check(count('[RS]', HOLY)(b) == 1, 'an issued item that did not leave stays marked')
    b.delItem = del
    K.supplyFreeBack(b)
    check(b:getItemCount(HOLY) == 0 and guest:getCharVar(sqm(HOLY)) == 0, 'an issued item never becomes a refund')
end

print(string.format('test_v2_body_supplies: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
