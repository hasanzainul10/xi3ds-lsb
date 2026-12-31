describe('Kupo Masque', function()
    local player
    local masque

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
        masque = xi.items.kupo_masque
    end)

    local function eatMeal()
        player:addStatusEffect(xi.effect.FOOD,
        {
            duration        = 1800,
            origin          = player,
            sourceType      = xi.effectSourceType.FOOD,
            sourceTypeParam = xi.item.MEAT_MITHKABOB,
        })

        return player:getStatusEffect(xi.effect.FOOD)
    end

    it('doubles only the remaining time and keeps the original meal', function()
        local food = eatMeal()
        xi.test.world:skipTime(600)
        assert(masque.onItemCheck(player, nil, player) == 0)
        masque.onItemUse(player)

        local duration = food:getDuration()
        assert(duration > 2999000 and duration <= 3000000, string.format('Unexpected duration %d ms', duration))
        assert(food:getSourceTypeParam() == xi.item.MEAT_MITHKABOB)
        masque.onItemUse(player)
        assert(food:getDuration() == duration, 'The same meal was extended twice')
    end)

    it('does not prime a future meal and lets each new meal be extended', function()
        masque.onItemUse(player)
        assert(not player:hasStatusEffect(xi.effect.FOOD))
        local food = eatMeal()
        assert(food:getDuration() == 1800000)
        masque.onItemUse(player)
        assert(food:getDuration() > 3599000)
        player:delStatusEffect(xi.effect.FOOD)
        xi.test.world:tick()
        local nextFood = eatMeal()
        masque.onItemUse(player)
        assert(nextFood:getDuration() > 3599000)
    end)
end)
