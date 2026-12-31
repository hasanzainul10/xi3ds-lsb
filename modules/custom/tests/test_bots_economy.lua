-- luajit modules/custom/tests/test_bots_economy.lua   (from the server folder)
-- (2026-12-23) bots buy gear and craft materials from real listings first, and the launcher's bot market settings.
-- The real bots_economy.lua, bots_live_market.lua and bots_craft.lua's marketplace parts on stand-ins.
local pass, fail = 0, 0
local function check(ok, what) if ok then pass = pass + 1 else fail = fail + 1 io.write('FAIL: ' .. what .. '\n') end end
print = function() end

xi = { settings = { main = {}, map = { AH_ANYWHERE = 1 } }, slot = { MAIN = 0, EAR1 = 11, EAR2 = 12, RING1 = 13, RING2 = 14 },
    itemType = { WEAPON = 4 }, itemState = { FREE = 0 }, zoneMisc = { AUCTION_HOUSE = 1 }, inv = setmetatable({}, { __index = function() return 0 end }) }
local main = xi.settings.main

local listings, tries = {}, 0
BotAucListings = function(id)
    local out = {}
    for _, l in ipairs(listings) do if l.seller ~= id then out[#out + 1] = l end end
    return out
end
local bots = {}
BotAucBuy = function(id, item, price, stack)
    tries = tries + 1
    local best, at
    for i, l in ipairs(listings) do
        if l.id == item and l.stack == stack and l.price <= price and not l.gone and (not best or l.price < best.price) then best, at = l, i end
    end
    if not best then return false end
    table.remove(listings, at)
    local b = bots[id]
    b.gil = b.gil - price
    b.bag[item] = (b.bag[item] or 0) + (stack and 12 or 1)
    return true
end
local function bot(gil, free)
    local b = { id = 1000 + #bots, gil = gil, bag = {}, free = free or 20 }
    function b:getID() return self.id end
    function b:getName() return 'Bot' end
    function b:getGil() return self.gil end
    function b:delGil(n) self.gil = self.gil - n end
    function b:addGil(n) self.gil = self.gil + n end
    function b:getFreeSlotsCount() return self.free end
    function b:canUseMisc() return true end
    function b:canEquipItem() return true end
    function b:getMainJob() return 1 end
    function b:getSubJob() return 0 end
    function b:getMainLvl() return 20 end
    function b:getCharVar() return 0 end
    bots[b.id] = b
    return b
end
local function list(id, price, stack, seller) listings[#listings + 1] = { id = id, price = price, stack = stack or false, seller = seller or 1 } end

local E = dofile('modules/custom/lua/bots_economy.lua')
package.loaded['modules/custom/lua/bots_economy'] = E
check(E.shopping() and not E.only() and E.buyRate() == 1 and E.listRate() == 1, 'the settings without a launcher')
main.BOT_LIST_RATE = 99; check(E.listRate() == 5, 'held to its range'); main.BOT_LIST_RATE = nil
check(E.scaled(6, 0) == 0 and E.scaled(1, 0.2) == 1 and E.scaled(6, 2) == 12, 'scaled counts')

-- ---- materials
local prices = { [100] = { 50, 550, 12 }, [101] = { 200, 2000, 12 }, [102] = { 40, nil, 1 } }
local function priceOf(id) local p = prices[id]; if p then return p[1], p[2], p[3] end end
local caps = { [102] = 40 }
local function npcCap(id) return caps[id] end

local b = bot(10000)
list(100, 52); list(100, 45); list(100, 90); list(101, 1900, true); list(102, 41)
local need = { [100] = 3, [101] = 8, [102] = 1 }
local spent, n = E.buyListed(b, need, priceOf, npcCap, 300)
check(n == 3 and spent == 52 + 45 + 1900, 'the fair singles and the stack')
check(need[100] == 1 and need[101] == 0 and need[102] == 1, 'the dear one, and one above the shop price, stay')

listings = {}; list(101, 1900, true)
need = { [101] = 3 }
E.buyListed(b, need, priceOf, npcCap, 300)
check(need[101] == 3, 'no stack for a quarter of it')

listings = {}; list(100, 80); need = { [100] = 1 }
main.BOT_PAY_RATE = 2; E.buyListed(b, need, priceOf, npcCap, 300); main.BOT_PAY_RATE = nil
check(need[100] == 0, 'they pay more when told to')

listings = {}; list(100, 50); need = { [100] = 1 }
check(select(2, E.buyListed(bot(320), need, priceOf, npcCap, 300)) == 0, 'the last gil is kept')
main.BOT_AH_SHOPPING = 0
check(select(2, E.buyListed(b, need, priceOf, npcCap, 300)) == 0 and #listings == 1, 'switched off: as before')
main.BOT_AH_SHOPPING = nil
xi.settings.map.AH_ANYWHERE = 0; b.canUseMisc = function() return false end
check(select(2, E.buyListed(b, need, priceOf, npcCap, 300)) == 0, 'not away from an auction house')
xi.settings.map.AH_ANYWHERE = 1

main.BOT_AH_ONLY = 1
listings = {}; list(100, 50); need = { [100] = 1, [101] = 2 }
check(select(2, E.buyListed(b, need, priceOf, npcCap, 300)) == 0 and #listings == 1, 'only what is for sale: nothing bought for a recipe that cannot be made')
main.BOT_AH_ONLY = nil

listings = {}; tries = 0
for _ = 1, 40 do list(100, 50) end
for _, l in ipairs(listings) do l.gone = true end
E.buyListed(b, { [100] = 40 }, priceOf, npcCap, 300)
check(tries == 8, 'at most 8 bids for listings that went meanwhile')

-- ---- gear
local live = false
local L = { FEATURES = {}, gearIndex = {}, log = function() end, mode = function() return 'on' end, live = function() return live end,
    enforce = function() return live end, jobName = function() return 'WAR' end }
function L.extend(t, k, _, fn) local before = t[k]; t[k] = function(...) return fn(before, ...) end return true end
local INDEX = { [500] = { score = 10 }, [501] = { score = 9 }, [502] = { score = 12 } }
for id in pairs(INDEX) do L.gearIndex[id] = {} end
L.entriesFor = function(_, id) return INDEX[id] and { { slot = 5, level = 10, score = INDEX[id].score } } or {} end
L.upgradeFor = function(_, id) return INDEX[id] and { rel = 1 } or nil end
package.loaded['modules/custom/lua/bots_live'] = L
local GR = { reserve = function() return 500 end, spendShare = function() return 0.45 end, check = function() end }
GR.plan = function() return { { slot = 5, id = 500, buy = true, price = 1000, score = 10 } } end
GR.catchUp = function(p) return GR.plan(p, 4000) end
package.loaded['modules/custom/lua/bots_gear'] = GR
package.loaded['modules/custom/lua/bots_gear_data'] = {}
package.loaded['modules/custom/lua/bots_npc_prices'] = {}
package.loaded['modules/custom/lua/bots_craft'] = { priceOf = function(id) return ({ [500] = 1000, [501] = 800, [502] = 900 })[id] end }
GetReadOnlyItem = function() return { getBasePrice = function() return 10 end, isType = function() return false end } end
dofile('modules/custom/lua/bots_live_market.lua')

listings = {}; list(500, 1100, false, 7)
b = bot(10000)
local out = GR.plan(b, 4000)
check(b.gil == 8900 and #listings == 0 and out[1].buy == false, 'the piece it wants, from a listing')

listings = {}; list(500, 1500, false, 7)
b = bot(10000); out = GR.plan(b, 4000)
check(b.gil == 10000 and out[1].id == 500 and out[1].buy == true and out[1].price == 1000, 'too dear: from elsewhere, as before')

listings = {}; list(501, 850, false, 7)
b = bot(10000); out = GR.plan(b, 4000)
check(b.gil == 9150 and out[1].id == 501 and out[1].buy == false, 'another upgrade someone lists comes before the pick from elsewhere')

listings = {}; list(501, 3000, false, 7)
b = bot(10000); out = GR.plan(b, 4000)
check(out[1].id == 500 and out[1].buy == true, 'but not at any price')

main.BOT_AH_ONLY = 1; listings = {}
b = bot(10000); out = GR.plan(b, 4000)
check(#out == 0 and b.gil == 10000, 'only what is for sale: it goes without')
b = bot(10000); out = GR.catchUp(b)
check(out[1] and out[1].buy == true, 'what it bought while you were away is left alone')
main.BOT_AH_ONLY = nil

main.BOT_AH_SHOPPING = 0; listings = {}; list(500, 900, false, 7)
b = bot(10000); out = GR.plan(b, 4000)
check(out[1].buy == true and #listings == 1, 'switched off: as before')
main.BOT_AH_SHOPPING = nil

listings = {}; list(500, 900, false, 7)
b = bot(10000); GR.plan(b, 0)
check(#listings == 1, 'putting on what it owns buys nothing')

live = true; listings = {}; list(500, 2500, false, 7)
b = bot(100000); out = GR.plan(b, 50000)
check(b.gil == 97500 and out[1].buy == false, 'growth off: up to 3 times the usual price, as it was')
listings = {}; b = bot(10000); out = GR.plan(b, 4000)
check(#out == 0, 'growth off: nothing from elsewhere, as it was')

io.write(string.format('%d passed, %d failed\n', pass, fail))
os.exit(fail == 0 and 0 or 1)
