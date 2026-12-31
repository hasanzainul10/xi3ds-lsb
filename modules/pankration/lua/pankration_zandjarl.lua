-----------------------------------
-- XI: Forever Offline: Pankration, phase 0 (2026-12-12). Zandjarl's jetton exchange in The Colosseum.
-- Coins to jettons at retail's rates: 1 a bronze piece, 10 a silver, 30 a mythril, 200 a gold (BG Wiki, Jettons and
-- Zandjarl; the core script gives 2 a bronze). Not retail: jettons back into coins at half that rate, so a coin costs
-- 2, 20, 60 or 400 jettons. Jettons are a currency, not an item, so they cannot be traded: the way back is !coins,
-- said while standing by Zandjarl (Hurami's choice, Dec 12, in the Pankration build plan).
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('pankration_zandjarl')

xi = xi or {}
xi.pankration = xi.pankration or {}

-- The most jettons a character can hold (the core script's limit).
xi.pankration.JETTON_LIMIT = 100000000

-- A coin bought back costs this many times what Zandjarl pays for it.
xi.pankration.BUY_BACK_FACTOR = 2

-- How close to Zandjarl !coins works, in yalms.
xi.pankration.BUY_BACK_DISTANCE = 6

xi.pankration.coins =
{
    { name = 'bronze',  itemId = xi.item.IMPERIAL_BRONZE_PIECE,  jettons = 1   },
    { name = 'silver',  itemId = xi.item.IMPERIAL_SILVER_PIECE,  jettons = 10  },
    { name = 'mythril', itemId = xi.item.IMPERIAL_MYTHRIL_PIECE, jettons = 30  },
    { name = 'gold',    itemId = xi.item.IMPERIAL_GOLD_PIECE,    jettons = 200 },
}

m:addOverride('xi.zones.The_Colosseum.npcs.Zandjarl.onTrade', function(player, npc, trade)
    local ID    = zones[xi.zone.THE_COLOSSEUM]
    local count = trade:getItemCount()

    for _, coin in ipairs(xi.pankration.coins) do
        if trade:hasItemQty(coin.itemId, count) then
            local jettons = coin.jettons * count

            if player:getCurrency('jetton') + jettons > xi.pankration.JETTON_LIMIT then
                npc:showText(npc, ID.text.EXCEED_THE_LIMIT_OF_JETTONS)
                return
            end

            npc:showText(npc, ID.text.I_CAN_GIVE_YOU, jettons)
            npc:showText(npc, ID.text.THANKS_FOR_STOPPING_BY)
            player:addCurrency('jetton', jettons)
            player:tradeComplete()
            return
        end
    end
end)

-- Once per visit to The Colosseum, talking to Zandjarl also says how to get coins back.
m:addOverride('xi.zones.The_Colosseum.npcs.Zandjarl.onTrigger', function(player, npc)
    super(player, npc)

    if player:getLocalVar('[Pankration]CoinsHint') == 1 then
        return
    end

    player:setLocalVar('[Pankration]CoinsHint', 1)
    player:printToPlayer('Zandjarl also buys jettons back: !coins bronze|silver|mythril|gold [count] (2, 20, 60 or 400 jettons a coin).', xi.msg.channel.SYSTEM_3)
end)

-----------------------------------
-- !coins <bronze|silver|mythril|gold> [count]
-----------------------------------
local coinsCommand = {}
coinsCommand.cmdprops = { permission = 0, parameters = 'ss' }

coinsCommand.onTrigger = function(player, kindArg, countArg)
    local kind = string.lower(kindArg or '')
    local coin = nil

    for _, entry in ipairs(xi.pankration.coins) do
        if entry.name == kind then
            coin = entry
        end
    end

    if not coin then
        player:printToPlayer(string.format('Usage: !coins bronze|silver|mythril|gold [count, 1-99]. A coin costs 2, 20, 60 or 400 jettons. You have %d jettons.', player:getCurrency('jetton')), xi.msg.channel.SYSTEM_3)
        return
    end

    local count = tonumber(countArg or '1')
    if not count or count ~= math.floor(count) or count < 1 or count > 99 then
        player:printToPlayer('Count must be a whole number from 1 to 99.', xi.msg.channel.SYSTEM_3)
        return
    end

    local zandjarl = nil
    if player:getZoneID() == xi.zone.THE_COLOSSEUM then
        zandjarl = player:getZone():queryEntitiesByName('Zandjarl')[1]
    end

    if not zandjarl or player:checkDistance(zandjarl) > xi.pankration.BUY_BACK_DISTANCE then
        player:printToPlayer('Stand by Zandjarl in The Colosseum to trade jettons back into coins.', xi.msg.channel.SYSTEM_3)
        return
    end

    local cost  = coin.jettons * xi.pankration.BUY_BACK_FACTOR * count
    local owned = player:getCurrency('jetton')
    if owned < cost then
        player:printToPlayer(string.format('That costs %d jettons, and you have %d.', cost, owned), xi.msg.channel.SYSTEM_3)
        return
    end

    if npcUtil.giveItem(player, { { coin.itemId, count } }) then
        player:delCurrency('jetton', cost)
        player:printToPlayer(string.format('Zandjarl took %d jettons. You have %d left.', cost, owned - cost), xi.msg.channel.SYSTEM_3)
    end
end

xi.module.registerCommand('coins', coinsCommand)

return m
