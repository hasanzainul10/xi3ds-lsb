-- (2026-12-12) Pankration (modules/pankration/lua/pankration_exp_rings.lua): Zandjarl's four experience rings in
-- !pitshop in place of the experience bands, two held at a time, the Pankrator's Ring after 30 Pit wins, recharges at
-- half price, their item scripts, and their SQL rows (sql/pankration_exp_rings.sql). Stand-ins for the module system
-- and the game; nothing is written.
--   luajit test_pankration_exp_rings.lua <server root>
local SERVER = assert(arg[1], 'usage: test_pankration_exp_rings.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local COLOSSEUM = 71
local RING1, RING2 = 13, 14

xi = {
    item = { MANDRAGORA_BELT = 15299, GOBLIN_BELT = 15929, WORM_BELT = 15298 },
    zone = { THE_COLOSSEUM = COLOSSEUM },
    msg = { channel = { SYSTEM_3 = 29 }, basic = { ITEM_UNABLE_TO_USE_2 = 92 } },
    effect = { DEDICATION = 249 },
    slot = { RING1 = RING1, RING2 = RING2 },
    module = {},
}

local effects = {}
xi.itemUtils = { addItemExpEffect = function(target, effect, power, duration, subpower) table.insert(effects, { effect, power, duration, subpower }) end }

local commands = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function() end } end
    xi.module.registerCommand = function(name, command) commands[name] = command end
    return true
end

local giveWorks = true
npcUtil = {
    giveItem = function(player, itemId)
        if not giveWorks then
            return false
        end
        table.insert(player.items, { id = itemId, charges = player.maxCharges[itemId] or 1 })
        return true
    end,
}

dofile(SERVER .. '/modules/pankration/lua/pankration_data.lua')
dofile(SERVER .. '/modules/pankration/lua/pankration_exp_rings.lua')
dofile(SERVER .. '/modules/pankration/lua/pankration_rings.lua')
dofile(SERVER .. '/modules/pankration/lua/pankration_shop.lua')
dofile(SERVER .. '/modules/pankration/lua/pankration_zandjarl.lua')

local WINS = xi.pankration.vars.WINS
local zandjarl = {}
local zone = { queryEntitiesByName = function(_, name) return name == 'Zandjarl' and { zandjarl } or {} end }
local rings = xi.pankration.expRings

local function newPlayer()
    local p = { lines = {}, items = {}, vars = {}, jettons = 0, distance = 2, zoneId = COLOSSEUM, equip = {}, maxCharges = {}, effects = {} }
    for _, ring in ipairs(rings) do p.maxCharges[ring.itemId] = ring.charges end
    p.printToPlayer = function(self, text) table.insert(self.lines, text) end
    p.getZoneID = function(self) return self.zoneId end
    p.getZone = function() return zone end
    p.checkDistance = function(self) return self.distance end
    p.getCurrency = function(self, kind) assert(kind == 'jetton'); return self.jettons end
    p.delCurrency = function(self, kind, n) assert(kind == 'jetton'); self.jettons = self.jettons - n end
    p.findItem = function(self, id, location)
        for _, i in ipairs(self.items) do
            if i.id == id and (location == nil or (i.bag or 0) == location) then
                return { getCurrentCharges = function() return i.charges end }
            end
        end
        return nil
    end
    p.hasItem = function(self, id) return self:findItem(id) ~= nil end
    p.delItem = function(self, id, n, location)
        for k, i in ipairs(self.items) do
            if i.id == id and (i.bag or 0) == location then table.remove(self.items, k); return true end
        end
        return false
    end
    p.getEquipID = function(self, slot) return self.equip[slot] or 0 end
    p.getCharVar = function(self, k) return self.vars[k] or 0 end
    p.setCharVar = function(self, k, v) self.vars[k] = v end
    p.timer = function(self, ms, fn) fn(self) end
    p.customMenu = function(self, menu) self.menu = menu end
    p.hasStatusEffect = function(self, effect) return self.effects[effect] == true end
    return p
end

local function pick(p, prefix)
    for _, option in ipairs(p.menu.options) do
        if option[1]:sub(1, #prefix) == prefix then
            p.menu = nil
            option[2](p)
            return
        end
    end
    error('no menu option ' .. prefix)
end

local function last(p) return p.lines[#p.lines] end
local function item(p, id) for _, i in ipairs(p.items) do if i.id == id then return i end end end

-----------------------------------
-- The rings, as agreed
-----------------------------------
check(#rings == 4 and rings[1].itemId == 23887 and rings[4].itemId == 23890, 'four rings, 23887 to 23890')
local agreed = {
    { 'Brawler\'s Ring', 25, 120, 750, 10, 15 * 60, 1750, 875 },
    { 'Gladiator\'s Ring', 50, 180, 1500, 5, 3600, 2250, 1125 },
    { 'Champion\'s Ring', 75, 180, 3000, 3, 8 * 3600, 3000, 1500 },
    { 'Pankrator\'s Ring', 100, 240, 5000, 2, 16 * 3600, 4000, 2000 },
}
for i, want in ipairs(agreed) do
    local r = rings[i]
    check(r.name == want[1] and r.power == want[2] and r.minutes == want[3] and r.cap == want[4] and r.charges == want[5] and
        r.wait == want[6] and r.price == want[7] and xi.pankration.rechargePrice(r) == want[8], want[1] .. ' has the agreed numbers')
end
check(rings[4].wins == 30 and not rings[1].wins and not rings[2].wins and not rings[3].wins, 'only the Pankrator\'s Ring needs 30 wins')
check(xi.pankration.EXP_RINGS_HELD == 2, 'two held at a time')

local file = assert(io.open(SERVER .. '/modules/pankration/sql/pankration_exp_rings.sql', 'r'))
local sql = file:read('*a')
file:close()
for _, r in ipairs(rings) do
    check(sql:find(string.format("VALUES (%d,0,'%s','%s','%s',6,1,63552,0,0);", r.itemId, r.key, r.key, r.name:gsub("'", "''")), 1, true), r.name .. ': its item row')
    check(sql:find(string.format("VALUES (%d,'%s',1,0,4194303,0,0,0,24576,0,0,0);", r.itemId, r.key), 1, true), r.name .. ': a ring for every job at level 1')
    check(sql:find(string.format("VALUES (%d,'%s',1,1,76,0,%d,5,%d,0);", r.itemId, r.key, r.charges, r.wait), 1, true), r.name .. ': its charges and wait in the game\'s own usable row')
end

-----------------------------------
-- Using one
-----------------------------------
local u = newPlayer()
local brawler = xi.items.brawlers_ring
check(brawler and brawler.onItemCheck(u) == 0, 'a Brawler\'s Ring can be used')
brawler.onItemUse(u)
check(#effects == 1 and effects[1][1] == xi.effect.DEDICATION and effects[1][2] == 25 and effects[1][3] == 7200 and effects[1][4] == 750, '+25% for 2 hours, up to 750')
u.effects[xi.effect.DEDICATION] = true
check(xi.items.pankrators_ring.onItemCheck(u) == xi.msg.basic.ITEM_UNABLE_TO_USE_2, 'not while an experience bonus is on: they don\'t add up')
xi.items.pankrators_ring.onItemUse(newPlayer())
check(effects[2][2] == 100 and effects[2][3] == 14400 and effects[2][4] == 5000, 'the Pankrator\'s Ring: +100% for 4 hours, up to 5,000')

-----------------------------------
-- Buying
-----------------------------------
local p = newPlayer()
p.jettons = 20000
commands.pitshop.onTrigger(p)
check(p.menu.options[1][1] == 'Experience rings' and p.menu.options[2][1] == 'Recharge a ring' and #p.menu.options == 5, 'the shop lists experience rings and recharges first')
pick(p, 'Experience rings')
-- (2026-12-18, ticket kupo-105) the four rings and Back are 213 bytes and a menu travels in 150: two pages behind "More"
check(xi.pankration.menuBytes(p.menu) <= 150 and #p.menu.options == 3 and p.menu.options[1][1] == 'Brawler\'s Ring: +25%, 1750 jettons' and p.menu.options[3][1] == 'More', 'two rings and More on the first page')
pick(p, 'More')
check(xi.pankration.menuBytes(p.menu) <= 150 and #p.menu.options == 3 and p.menu.options[1][1] == 'Champion\'s Ring: +75%, 3000 jettons' and p.menu.options[2][1] == 'Pankrator\'s Ring: +100%, 4000 jettons' and p.menu.options[3][1] == 'Back', 'the other two and Back on the second')
pick(p, 'Back')
pick(p, 'Experience rings')
pick(p, 'Gladiator\'s Ring')
check(p.menu.title == 'Buy the Gladiator\'s Ring for 2250 jettons?' and xi.pankration.menuBytes(p.menu) <= 150 and p.lines[#p.lines]:find('+50% experience for up to 180 min (at most 1500 bonus experience), 5 charges, 1 hour between uses', 1, true), 'the chat log says what it does; the question leaves room for its answers')
pick(p, 'Buy it')
check(p.jettons == 17750 and item(p, 23888) and item(p, 23888).charges == 5, 'the Gladiator\'s Ring for 2,250 jettons, fully charged')
check(xi.pankration.buyExpRing(p, rings[2]) == false and last(p):find('already have the Gladiator', 1, true) and p.jettons == 17750, 'one of each')
check(xi.pankration.buyExpRing(p, rings[4]) == false and last(p):find('30 Pit wins', 1, true), 'the Pankrator\'s Ring waits for 30 wins')
p.vars[WINS] = 30
check(xi.pankration.buyExpRing(p, rings[4]) and p.jettons == 13750, 'then it\'s 4,000 jettons')
check(xi.pankration.buyExpRing(p, rings[1]) == false and last(p):find('hold 2 experience rings at a time, and you have the Gladiator\'s Ring and the Pankrator\'s Ring', 1, true) and p.jettons == 13750, 'two at a time')
p.jettons = 1000
table.remove(p.items, 1)
check(xi.pankration.buyExpRing(p, rings[1]) == false and #p.items == 1 and p.jettons == 1000, 'not without the jettons')
p.jettons = 2000
giveWorks = false
check(xi.pankration.buyExpRing(p, rings[1]) == false and p.jettons == 2000, 'a full inventory takes nothing')
giveWorks = true
p.distance = 20
check(xi.pankration.buyExpRing(p, rings[1]) == false and p.jettons == 2000, 'nothing sold away from Zandjarl')
p.distance = 2

-----------------------------------
-- Recharging, for half the price
-----------------------------------
local pank = item(p, 23890)
check(xi.pankration.rechargeExpRing(p, rings[4]) == false and last(p):find('still has all 2 charges', 1, true), 'a full ring needs no recharge')
pank.charges = 0
p.equip[RING2] = 23890
check(xi.pankration.rechargeExpRing(p, rings[4]) == false and last(p):find('Take off the Pankrator', 1, true) and p.jettons == 2000, 'not while it\'s worn')
p.equip[RING2] = nil
pank.bag = 8
check(xi.pankration.rechargeExpRing(p, rings[4]) == false and last(p):find('in your inventory first', 1, true), 'only from your inventory')
pank.bag = nil
commands.pitshop.onTrigger(p)
pick(p, 'Recharge a ring')
check(#p.menu.options == 2 and p.menu.options[1][1] == 'Pankrator\'s Ring: 0 of 2 charges, 2000 jettons', 'the recharge list shows charges and the half price')
pick(p, 'Pankrator')
check(p.menu.title == 'Recharge the Pankrator\'s Ring for 2000 jettons?', 'you confirm first')
pick(p, 'Recharge it')
check(p.jettons == 0 and item(p, 23890).charges == 2 and #p.items == 1 and last(p):find('2 charges again', 1, true), 'recharged for 2,000 jettons')
item(p, 23890).charges = 1
check(xi.pankration.rechargeExpRing(p, rings[4]) == false and item(p, 23890).charges == 1, 'not without the jettons')
check(xi.pankration.rechargeExpRing(p, rings[1]) == false and last(p):find('don\'t have the Brawler', 1, true), 'only a ring you have')

local none = newPlayer()
commands.pitshop.onTrigger(none)
pick(none, 'Recharge a ring')
check(none.menu == nil and last(none):find('no experience ring to recharge', 1, true), 'nothing to recharge says so')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
