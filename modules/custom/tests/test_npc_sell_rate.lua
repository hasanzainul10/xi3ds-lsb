-- (2026-11-30, Dugahst) the launcher's "NPC sell prices" rate also applies to guild shops: the price in the guild's sell
-- list (keeping the hidden-item bit) and the gil paid. Hardcore characters (Iron/Steel/Silver) stay at 1x.
-- The real npc_sell_rate.lua is loaded with stand-ins for the module system; nothing is written.
--   luajit test_npc_sell_rate.lua <server root>
local SERVER = assert(arg[1], 'usage: test_npc_sell_rate.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

bit = bit or require('bit')
xi = { settings = { main = { NPC_SELL_RATE = 2 } } }

local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function(self, target, fn) overrides[target] = fn end } end
    return true
end

dofile(SERVER .. '/modules/custom/late/npc_sell_rate.lua')

local originals = {
    ['xi.guildShops.onPlayerSell'] = function() return { itemNo = 4401, count = 5, sold = 3, price = 40 } end,
    ['xi.guildShops.onSellList'] = function()
        return { { id = 4401, count = 5, price = 40, max = 20 }, { id = 4402, count = 0, price = bit.bor(25, 0x80000000), max = 9 } }
    end,
    ['xi.shop.onSellPriceCheck'] = function() return 10 end,
}

local function call(target, ...)
    local fn = assert(overrides[target], 'no override for ' .. target)
    setfenv(fn, setmetatable({ super = originals[target] }, { __index = _G }))
    return fn(...)
end

local function player(mode) return { getCharVar = function() return mode or 0 end } end

-- regular character at 2x
local sold = call('xi.guildShops.onPlayerSell', player(), {}, 4401, 3)
check(sold.price == 80, 'guild payout doubled: ' .. tostring(sold.price))
check(sold.sold == 3 and sold.count == 5, 'the rest of the sale is untouched')

local list = call('xi.guildShops.onSellList', player(), {})
check(list[1].price == 80, 'guild list price doubled: ' .. tostring(list[1].price))
check(bit.band(list[2].price, 0x80000000) ~= 0, 'hidden bit kept')
check(bit.band(list[2].price, 0x7FFFFFFF) == 50, 'hidden item price doubled: ' .. bit.band(list[2].price, 0x7FFFFFFF))

check(call('xi.shop.onSellPriceCheck', player(), 1, 0) == 20, 'regular NPC shops still doubled')

-- Iron character stays at 1x
check(call('xi.guildShops.onPlayerSell', player(1), {}, 4401, 3).price == 40, 'hardcore guild payout stays 1x')
check(call('xi.guildShops.onSellList', player(2), {})[1].price == 40, 'hardcore guild list stays 1x')
xi.hardcore = { ERA = 6 }
check(call('xi.shop.onSellPriceCheck', player(6), 1, 0) == 10, 'an Era character sells at 1x')
check(call('xi.shop.onSellPriceCheck', player(5), 1, 0) == 20, 'mode 5 is no mode: doubled')
xi.hardcore = nil

-- a refused sale is passed through
originals['xi.guildShops.onPlayerSell'] = function() return { itemNo = 0, count = 0, sold = 0, tradeCode = -4 } end
local refused = call('xi.guildShops.onPlayerSell', player(), {}, 4401, 3)
check(refused.sold == 0 and refused.price == nil and refused.tradeCode == -4, 'refusal untouched')

-- rate 1 changes nothing
xi.settings.main.NPC_SELL_RATE = 1
originals['xi.guildShops.onPlayerSell'] = function() return { itemNo = 4401, count = 5, sold = 3, price = 40 } end
check(call('xi.guildShops.onPlayerSell', player(), {}, 4401, 3).price == 40, 'rate 1 = retail')

io.write(('npc_sell_rate: %d passed, %d failed\n'):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
