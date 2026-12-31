-----------------------------------
-- The bot's item state lasts longer than the short packet delay.
-----------------------------------
describe('Rest during a long squad item', function()
    it('waits for item completion and still respects the initial delay', function()
        local bot = { started = os.time() - 6, action = xi.action.category.ITEM_USING }
        local leader = {}

        function bot:getID()
            return 0
        end

        function bot:getLocalVar(key)
            return key == 'GAMBIT_ITEM_AT' and self.started or 0
        end

        function bot:getCurrentAction()
            return self.action
        end

        function leader:hasStatusEffect()
            return false
        end

        assert(xi.bots.idleRestBusy(bot, leader, {}, true), 'item still active after six seconds')
        bot.action = xi.action.category.NONE
        assert(not xi.bots.idleRestBusy(bot, leader, {}, true), 'item finished')
        bot.started = os.time()
        assert(xi.bots.idleRestBusy(bot, leader, {}, true), 'item request just sent')
    end)
end)
