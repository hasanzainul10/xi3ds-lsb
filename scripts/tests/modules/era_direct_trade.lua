-----------------------------------
-- Both Era variants are mode 6. Test requests and confirmation from either side.
-----------------------------------
describe('Module: direct trades with Era characters', function()
    local function checkTrade(modeA, modeB, plusA, plusB, allowed)
        local a = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        local b = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        b:setPos(a:getXPos(), a:getYPos(), a:getZPos())
        a:setCharVar('[HC]Mode', modeA)
        b:setCharVar('[HC]Mode', modeB)
        a:setCharVar('[HC]Plus', plusA)
        b:setCharVar('[HC]Plus', plusB)

        local wind = xi.item.WIND_CRYSTAL
        local fire = xi.item.FIRE_CRYSTAL
        a:addItem(wind)
        b:addItem(fire)
        a.actions:tradeRequest(b)
        b.actions:tradeAccept()
        a.actions:tradeOffer(1, a:findItem(wind):getSlotID(), wind, 1)
        b.actions:tradeOffer(1, b:findItem(fire):getSlotID(), fire, 1)
        a.actions:tradeMake()
        b.actions:tradeMake()

        assert(a:getItemCount(fire) == (allowed and 1 or 0))
        assert(b:getItemCount(wind) == (allowed and 1 or 0))
        assert(a:getItemCount(wind) == (allowed and 0 or 1))
        assert(b:getItemCount(fire) == (allowed and 0 or 1))
    end

    for plus = 0, 1 do
        local variant = plus == 1 and 'Era+' or 'Era'

        it(string.format('%s trades with the other Era variant', variant), function()
            checkTrade(6, 6, plus, 1 - plus, true)
        end)

        it(string.format('%s can initiate a trade with Randomized', variant), function()
            checkTrade(6, 4, plus, 0, true)
        end)

        it(string.format('%s can accept a trade from Randomized', variant), function()
            checkTrade(4, 6, 0, plus, true)
        end)

        for other = 0, 3 do
            it(string.format('%s cannot trade with mode %d', variant, other), function()
                checkTrade(6, other, plus, 0, false)
            end)

            it(string.format('mode %d cannot trade with %s', other, variant), function()
                checkTrade(other, 6, 0, plus, false)
            end)
        end
    end
end)
