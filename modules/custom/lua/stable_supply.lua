-----------------------------------
-- Chocobo feed counter. Quotes use Craftzilla's simulated offers, never a
-- player listing. The paired app and the add-on share the same counter.
-----------------------------------
local data  = require('modules/custom/lua/craftzilla_data')
local rules = require('modules/custom/lua/craftzilla_rules')
local store = {}

-- These foods are absent from Craftzilla's recipe-derived table. The same
-- simulator's rate-1 offers, in the same format, are generated separately.
local extra = require('modules/custom/lua/stable_prices')

local function simulatorOn()
    local ok, paths = pcall(require, 'modules/custom/lua/kit_paths')
    if not ok or type(paths) ~= 'table' or not paths.kit or paths.kit == '' then
        return false
    end

    local file = io.open(string.format('%srates.json', paths.kit), 'r')
    if not file then
        return false
    end

    local config = file:read('*a')
    file:close()
    return config and string.find(config, '"ah_sim"%s*:%s*true') ~= nil
end

local function pricesFor(player)
    local mode = player:getCharVar('[HC]Mode')
    local world = { ah = false, ahRate = 1 }
    if xi.craftzilla and xi.craftzilla.worldOf then
        world = xi.craftzilla.worldOf(player)
        world.ah = world.ah and (mode < 1 or mode > 3) and simulatorOn()
    end

    return world
end

local function quote(id, world)
    local item = data.items[id] or extra[id]
    if not item or not xi.chocoboRaising.validFoods[id] then
        return nil
    end

    local source, price = rules.offerOf(item, world)
    if not price or price <= 0 or (source ~= 'shop' and source ~= 'ah') then
        return nil
    end

    return {
        source = source == 'ah' and 'auction' or 'shop',
        price  = price,
        stack  = math.min(99, item[2]),
        label  = item[1],
    }
end

store.lines = function(player, quoted)
    local world = pricesFor(player)
    local lines = {}
    for id in pairs(xi.chocoboRaising.validFoods) do
        local offer = quote(id, world)
        if offer then
            if quoted then
                quoted[id] = offer.price
            end

            table.insert(lines, string.format('%s|%d|%d|%d|%s', offer.source, id, offer.price, offer.stack, offer.label))
        end
    end

    table.sort(lines)
    return lines
end

-- The quote is a limit and must match exactly. Never trust a client's total,
-- stock, price source or permissions. One purchase fits a single new stack.
store.buy = function(player, id, selection)
    local offer = quote(id, pricesFor(player))
    local count = selection % 100
    if not offer or count < 1 or count > offer.stack or math.floor(selection / 100) ~= offer.price then
        return false, 'The price or availability changed. Review the latest supplies.'
    end

    local total = offer.price * count
    if player:getGil() < total or player:getFreeSlotsCount() < 1 then
        return false, 'Check your gil and keep a free inventory slot for the order.'
    end

    if count == 1 then
        if not player:purchaseItems({ id }, total) then
            return false, 'The purchase failed. No gil was spent.'
        end
    else
        -- purchaseItems gives singles into separate slots. For one stack
        -- use the same debit and refund path as Craftzilla's bulk buyer.
        if not player:delGil(total) then
            return false, 'Could not pay for these supplies.'
        end

        if not player:addItem({ id = id, quantity = count, silent = true }) then
            player:addGil(total)
            return false, 'The order did not fit. The gil was returned.'
        end
    end

    return true, string.format('Bought %d x %s for %d gil. Added to inventory.', count, offer.label, total)
end

return store
