-----------------------------------
-- A V2 mate may have a coupon marked by an earlier bag clean-out.
-----------------------------------
describe('Module: squad Adventurer Coupon', function()
    it('leaves a previously marked coupon in its own Mog Case', function()
        local kit = xi.recruits.kit
        local mark = string.format('%s%d', kit.CASE_PREFIX, xi.item.ADVENTURER_COUPON)
        local bot, owner, coupon = {}, {}, {}
        local attempts = 0

        function bot:getCharVarsWithPrefix()
            return { [mark] = 1 }
        end

        function bot:getCharVar()
            return 1
        end

        function bot:getItems(container)
            assert(container == xi.inv.MOG_CASE)
            return { coupon }
        end

        function coupon:getID()
            return xi.item.ADVENTURER_COUPON
        end

        function coupon:getSlotID()
            return 1
        end

        function coupon:getQuantity()
            return 1
        end

        function coupon:state()
            return xi.itemState.FREE
        end

        function owner:getFreeSlotsCount()
            return 30
        end

        function owner:hasItem()
            return false
        end

        function owner:addItem()
            attempts = attempts + 1
            return false
        end

        local handed = kit.caseBack(bot, owner)
        assert(#handed == 0 and attempts == 0, 'a starting coupon was offered to the owner')
    end)
end)
