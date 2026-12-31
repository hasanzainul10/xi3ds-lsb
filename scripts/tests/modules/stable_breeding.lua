-----------------------------------
-- The stable and Finbarr share one egg and the same inventory.
-----------------------------------
local stable   = require('modules/custom/lua/stable_breeding')
local breeding = xi.chocoboRaising.breeding

local function selections(player)
    local keys = {}
    for _, line in ipairs(stable.lines(player)) do
        local role, key = string.match(line, '^(%w+)|(%d+)|')
        keys[role] = tonumber(key)
    end

    return keys
end

describe('XIFO stable honeymoon', function()
    it('checks cards and gil, stores a real date and releases just one egg', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO })
        local plan   = xi.chocoboRaising.honeymoonPlan.GOURMET
        player:setGil(3499)
        assert(not stable.apply(player, 'ticket', plan, breeding.ticketPrice, 1))
        player:setGil(5000)
        assert(stable.apply(player, 'ticket', plan, breeding.ticketPrice, 1))
        assert(not stable.apply(player, 'ticket', plan, breeding.ticketPrice, 1))
        player.assert:hasGil(1500)
        assert(player:addItem({ id = xi.item.CHOCOCARD_M, exdata = { dna = { 0, 0, 0 }, name = 'Gold', color = 0 } }))
        assert(player:addItem({ id = xi.item.CHOCOCARD_F, exdata = { dna = { 1, 1, 1 }, name = 'Sky', color = 1 } }))
        local keys = selections(player)
        assert(keys.ticket and keys.sire and keys.dam)
        assert(not stable.apply(player, 'date', keys.ticket, keys.dam, keys.sire))
        assert(not stable.apply(player, 'date', keys.ticket, keys.sire + 256, keys.dam))
        player.assert:hasItem(xi.item.VCS_HONEYMOON_TICKET)
        assert(stable.apply(player, 'date', keys.ticket, keys.sire, keys.dam))
        player.assert.no:hasItem(xi.item.CHOCOCARD_M)
        player.assert.no:hasItem(xi.item.CHOCOCARD_F)
        player.assert.no:hasItem(xi.item.VCS_HONEYMOON_TICKET)
        assert(breeding.pendingEgg(player))
        assert(not stable.apply(player, 'date', keys.ticket, keys.sire, keys.dam))
        assert(not stable.apply(player, 'claim', player:getCharVar(breeding.eggReadyVar), 0, 1))
        local ready = GetSystemTime() - 1
        player:setCharVar(breeding.eggReadyVar, ready)
        assert(not stable.apply(player, 'claim', ready - 1, 0, 1))
        assert(stable.apply(player, 'claim', ready, 0, 1))
        assert(not stable.apply(player, 'claim', ready, 0, 1))
        assert(not breeding.pendingEgg(player))
        local egg = player:findItem(xi.item.CHOCOBO_EGG_SOMEWHAT_WARM)
        assert(egg and egg:getExData().isBred)
    end)
end)
