-----------------------------------
-- The three-second item packet guard expires before Super Ether finishes.
-- Use the V2 item listener with a test client, so the engine owns the real item state.
-----------------------------------
local member = require('modules/custom/lua/gambits_member')

describe('Squad rest during Super Ether', function()
    it('keeps the low-MP White Mage standing until the item state exits', function()
        xi.test.world:setSetting('main.ITEM_POWER', 1.0)
        local leader = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
        local mage   = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WHM, level = 75 })
        local ether  = xi.item.SUPER_ETHER
        leader:setCharVar('SQUAD_IDLEREST_PCT', 20)
        mage:setGambitsEnabled(true)
        mage:removeAllGambits()
        mage:setMP(0)
        mage:addItem(ether)
        assert(mage:getMaxMP() >= 100 and mage:getMPP() < 20)
        local rulesFirst, threshold = xi.bots.restRules(mage, leader)
        assert(rulesFirst and threshold == 20, 'the rest rule must be enabled at 20 percent')

        local attempts, uses = 0, 0
        mage:addListener('ITEM_USE', 'TEST_SUPER_ETHER', function()
            uses = uses + 1
        end)

        -- A test client has no registered bot session. Send its own native item packet
        -- for the inventory slot the production SQUAD_ITEM_REQUEST listener chooses.
        local original = rawget(_G, 'BotUseItem')
        rawset(_G, 'BotUseItem', function(id, bag, slot)
            assert(id == mage:getID() and bag == xi.inv.INVENTORY)
            assert(slot == mage:findItem(ether):getSlotID())
            attempts = attempts + 1
            mage.actions:useItem(mage, slot)
            return true
        end)
        local ok, reason = pcall(member.BOT_LISTENERS.SQUAD_ITEM_REQUEST, mage, ether, 1, mage)
        rawset(_G, 'BotUseItem', original)
        assert(ok, tostring(reason))
        assert(attempts == 1 and mage:getLocalVar('SQUAD_ITEM_USED') == 1, 'Super Ether did not start')
        local stamp = mage:getLocalVar('GAMBIT_ITEM_AT')
        assert(stamp > 0 and xi.bots.usingItem(mage))

        local state = { mode = 'follow' }
        -- One ordinary world tick is 400 ms. Nineteen ticks sample the first 7.6 s
        -- without crossing the ten-second activation, including the packet guard expiry.
        for tick = 1, 19 do
            xi.test.world:tick()
            local second = math.floor(tick * 0.4)
            -- The engine clock advances in simulation. The Lua packet guard uses wall time.
            mage:setLocalVar('GAMBIT_ITEM_AT', stamp - second)
            assert(mage:getCurrentAction() == xi.action.category.ITEM_USING, 'lost CItemState at second ' .. second)
            assert(mage:getMP() == 0 and uses == 0 and mage:hasItem(ether))
            if second > xi.bots.ITEM_BUSY then
                assert(os.time() - mage:getLocalVar('GAMBIT_ITEM_AT') >= xi.bots.ITEM_BUSY)
                assert(xi.bots.usingItem(mage), 'item guard expired at second ' .. second)
                -- Both camp and follow gate their rest decision on this value.
                assert(xi.bots.idleRestBusy(mage, leader, state, rulesFirst), 'rest allowed at second ' .. second)
                assert(mage:getAnimation() ~= xi.animation.HEALING)
            end
        end

        -- The activation and animation finish separately. Neither should trigger a second use.
        for _ = 1, 10 do
            xi.test.world:skipTime(1)
            if mage:getCurrentAction() ~= xi.action.category.ITEM_USING then
                break
            end
        end

        assert(uses == 1 and not mage:hasItem(ether), 'expected one completed Super Ether')
        assert(mage:getMP() == 100, 'expected exactly one 100 MP recovery')
        assert(not xi.bots.usingItem(mage))
        assert(not xi.bots.idleRestBusy(mage, leader, state, rulesFirst), 'the finished item still blocks rest')
    end)
end)
