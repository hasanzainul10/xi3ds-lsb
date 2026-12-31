-----------------------------------
-- Paired XIFO stable against the real player, inventory and raising row.
-----------------------------------
local client = require('scripts.tests.systems.chocobo_raising.client')

describe('XIFO Chocobo Raising', function()
    local player, bird

    before_each(function()
        xi.test.world:setSetting('main.ENABLE_CHOCOBO_RAISING', true)
        player = xi.test.world:spawnPlayer({ zone = xi.zone.SOUTHERN_SAN_DORIA, level = 20 })
        player:deleteRaisedChocobo()
        player:clearVarsWithPrefix('[AppStable]')
        client.tradeEgg(player)
        bird = player:getChocoboRaisingInfo()
    end)

    after_each(function()
        player:deleteRaisedChocobo()
        player:clearVarsWithPrefix('[AppStable]')
    end)

    it('applies the due report once, then consumes exactly one real food', function()
        local raising = xi.chocoboRaising
        local born = bird.created - raising.daysToChick * raising.dayLength
        client.setChocobo(player, { created = born })
        local wish =
        {
            id = 1799999999999, char = player:getID(), created = born,
            action = 'watch', arg = 0, days = 0, slot = 0,
        }
        assert(xi.appStable.deliver(player, wish) == false)
        assert(player:getChocoboRaisingInfo().stage == raising.stage.EGG)

        wish.id = wish.id + 1
        wish.action = 'report'
        assert(xi.appStable.deliver(player, wish))
        assert(xi.appStable.deliver(player, wish) == nil)
        assert(player:getChocoboRaisingInfo().stage == raising.stage.CHICK)

        client.setChocobo(player, { hunger = 0 })
        player:addItem(xi.item.BUNCH_OF_GYSAHL_GREENS)
        wish.id = wish.id + 1
        wish.action = 'feed'
        wish.arg = xi.item.BUNCH_OF_GYSAHL_GREENS
        assert(xi.appStable.deliver(player, wish))
        assert(xi.appStable.deliver(player, wish) == nil)
        player.assert.no:hasItem(xi.item.BUNCH_OF_GYSAHL_GREENS)
        assert(player:getChocoboRaisingInfo().hunger == raising.validFoods[wish.arg].hunger)
    end)

    it('rejects stale requests and hidden plans without touching the egg', function()
        local wish =
        {
            id = 1800000000001, char = player:getID(), created = bird.created - 1,
            action = 'plan', arg = 0, days = 1, slot = 0,
        }
        assert(xi.appStable.deliver(player, wish) == false)
        wish.id = wish.id + 1
        wish.created = bird.created
        wish.arg = xi.chocoboRaising.carePlans.TAKING_A_WALK
        assert(xi.appStable.deliver(player, wish) == false)
        assert(player:getChocoboRaisingInfo().care_plan == bird.care_plan)
    end)

    it('serves the add-on directly, after a real trade, without using phone receipts', function()
        local command = xi.commands.xistable
        assert(command.cmdprops.permission == 0)
        local now = GetSystemTime()
        stub('GetSystemTime', function()
            return now
        end)

        client.setChocobo(player, { stage = xi.chocoboRaising.stage.CHICK, hunger = 0 })
        local food = xi.item.BUNCH_OF_GYSAHL_GREENS
        player:addItem(food, 2)
        player:addItem(xi.item.ZEGHAM_CARROT)

        player.packets:clear()
        command.onTrigger(player, 'show', '31')
        local text = client.chatText(player)
        local token = assert(text:match('xist|s|(%d+)|'), text)
        assert(text:find(string.format('xist|f|%s|%d|2|', token, food)), text)
        assert(text:find(string.format('xist|f|%s|%d|1|', token, xi.item.ZEGHAM_CARROT)), text)
        assert(text:find(string.format('xist|x|%s|guard|', token)), text)
        assert(text:match('xist|e|%d+|%d+|2|'), text)

        player.packets:clear()
        command.onTrigger(player, 'feed', token, tostring(food), '0', '0', '32')
        assert(client.chatText(player):match('xist|err|32|'))
        assert(player:getChocoboRaisingInfo().hunger == 0)

        now = now + 2
        player.packets:clear()
        command.onTrigger(player, 'feed', token, tostring(food), '0', '0', '32')
        text = client.chatText(player)
        assert(text:match('xist|e|%d+|%d+|1|'), text)
        assert(player:getChocoboRaisingInfo().hunger == xi.chocoboRaising.validFoods[food].hunger)

        now = now + 2
        player.packets:clear()
        command.onTrigger(player, 'feed', token, tostring(food), '0', '0', '33')
        assert(client.chatText(player):match('xist|e|%d+|%d+|0|'))
        player.assert:hasItem(food)
        assert(player:getCharVar('[AppStable]Block') == 0)
    end)

    local desk = require('modules/custom/lua/stable_trainer')
    local raising = xi.chocoboRaising
    local sequence = 1810000000001
    local function request(expected, action, arg, slot, days)
        local state = player:getChocoboRaisingInfo() or {}
        sequence = sequence + 1
        local wish =
        {
            id = sequence, char = player:getID(), created = state.created or 0,
            action = action, arg = arg or 0, slot = slot or 0, days = days or desk.view(player, state).view,
        }
        local ok, message = xi.appStable.deliver(player, wish)
        assert(ok == expected and not message:find('Visit interrupted'), string.format('%s: %s', action, tostring(message)))
        assert(xi.appStable.deliver(player, wish) == nil, 'A repeated wish was processed')
    end

    it('uses the selected real egg, preserves its genes and refuses duplicate use', function()
        request(false, 'retire')
        request(true, 'giveup')
        assert(not player:getChocoboRaisingInfo())
        local id = xi.item.CHOCOBO_EGG_SOMEWHAT_WARM
        local color = raising.color.GREEN
        local egg = player:addItem({ id = id, exdata = { isBred = true, dna = { color, color, color }, plan = 0 } })
        local slot = egg:getSlotID()
        request(false, 'egg', slot, 0)
        request(false, 'egg', slot, 3, 0)
        player.assert:hasItem(id)
        request(true, 'egg', slot, 3)
        player.assert.no:hasItem(id)
        local saved = player:getChocoboRaisingInfo()
        assert(saved.location == 3 and saved.allele1 == color)
        request(false, 'egg', slot, 2)
        assert(player:getChocoboRaisingInfo().location == 3)
    end)

    it('guards naming, scolding, training and special food with a current view', function()
        request(false, 'name', 12, 13)
        client.setChocobo(player, { stage = raising.stage.CHICK, hunger = 0, energy = 100 })
        request(false, 'name', 829, 830)
        request(true, 'name', 12, 13)
        request(false, 'name', 14, 15)
        assert(player:getChocoboRaisingInfo().first_name == 'Ace')
        local conditions = bit.bor(bit.lshift(1, raising.conditions.SLEEPING), bit.lshift(1, raising.conditions.SPOILED))
        client.setChocobo(player, { conditions = conditions })
        request(false, 'story', 0)
        request(true, 'scold')
        assert(player:getChocoboRaisingInfo().conditions == 0)
        request(false, 'compete')
        client.setChocobo(player, { stage = raising.stage.ADOLESCENT, conditions = 0, energy = 100 })
        request(false, 'compete')
        request(false, 'story', 4)
        player:addKeyItem(xi.keyItem.STORY_OF_AN_IMPATIENT_CHOCOBO)
        local old = desk.view(player, player:getChocoboRaisingInfo()).view
        request(true, 'story', 4)
        request(false, 'story', 0, 0, old)
        request(true, 'story', 0)
        client.setChocobo(player, { walk_progress = bit.lshift(1, (raising.walkTrainer.RIVALS - 1) * 2) })
        request(true, 'compete')
        local food = xi.item.LETHE_POTAGE
        player:addItem(food)
        request(false, 'feed', food, 0, 0)
        request(false, 'special', food, 0, 0)
        player.assert:hasItem(food)
        request(true, 'special', food)
        player.assert.no:hasItem(food)
        player:addItem(xi.item.CHOCOLIXIR)
        request(false, 'force', xi.item.CHOCOLIXIR)
        client.setChocobo(player, { energy = 15, hunger = 224 })
        request(false, 'feed', xi.item.CHOCOLIXIR, 0, 0)
        request(true, 'force', xi.item.CHOCOLIXIR)
        local saved = player:getChocoboRaisingInfo()
        assert(saved.energy == 15 and utils.mask.getBit(saved.conditions, raising.forcedFeedFlag))
        player.assert.no:hasItem(xi.item.CHOCOLIXIR)
    end)

    it('serves mixtures in trainer order and checks the starting fullness of every serving', function()
        client.setChocobo(player, { stage = raising.stage.CHICK, hunger = 150, energy = 10 })
        local greens = xi.item.BUNCH_OF_GYSAHL_GREENS
        local elixir = xi.item.CHOCOLIXIR
        player:addItem(greens, 3)
        player:addItem(elixir)
        player:addItem(xi.item.CHOCOTONIC)
        request(false, 'meal', greens + xi.item.CHOCOTONIC * 65536)
        request(false, 'meal', greens + elixir * 65536)
        request(false, 'forcemeal', greens + elixir * 65536, greens + elixir * 65536)
        player.assert:hasItem(elixir)
        request(true, 'forcemeal', greens + elixir * 65536, greens + greens * 65536)
        local state = player:getChocoboRaisingInfo()
        assert(state.energy == 100 and state.hunger == 255 and utils.mask.getBit(state.conditions, raising.forcedFeedFlag))
        player.assert.no:hasItem(greens)
        player.assert.no:hasItem(elixir)
        player.assert:hasItem(xi.item.CHOCOTONIC)
    end)

    it('returns both handkerchiefs, completes the search walk and registers a mount', function()
        client.setChocobo(player, { stage = raising.stage.CHICK })
        player:addKeyItem(xi.keyItem.WHITE_HANDKERCHIEF)
        raising.setHandkerchiefState(player, raising.handkerchief.DAY_PASSED)
        player:setLocalVar(raising.handkerchiefZoneVar, 1)
        request(false, 'white')
        player:setLocalVar(raising.handkerchiefZoneVar, 0)
        request(true, 'white')
        assert(not player:hasKeyItem(xi.keyItem.WHITE_HANDKERCHIEF))
        client.setChocobo(player, { stage = raising.stage.ADULT_1, energy = 100 })
        raising.setWhistleProgress(player, raising.whistle.prog.SEE_HANTILEON)
        request(false, 'register')
        request(true, 'quest', 1)
        player:setCharVar('[ChocoboRaising]WhistleSearchWalk', 2)
        request(true, 'walk', 1, 0, 0)
        request(false, 'quest', 3)
        request(true, 'walk', 2, 0, 0)
        request(true, 'quest', 3)
        player.assert:hasItem(xi.item.CHOCOBO_WHISTLE)
        request(false, 'quest', 3)
        client.setChocobo(player, { first_name = 'Ace', last_name = 'Air' })
        player:setGil(0)
        request(false, 'register')
        player:setGil(1000)
        request(true, 'register')
        player.assert:hasGil(750)
        assert(player:getCharVar('[Choco]Name1') == 13 and player:getCharVar('[Choco]Name2') == 14)
        assert(player:getFieldChocobo())
        local slot = player:findItem(xi.item.CHOCOBO_WHISTLE):getSlotID()
        request(false, 'refill', slot)
        request(false, 'replace')
    end)

    it('retires once, keeps the VCS card on file and issues copies at the trainer price', function()
        client.setChocobo(player, { stage = raising.stage.ADULT_1, first_name = 'Ace', last_name = 'Air' })
        player:setGil(1000)
        request(true, 'card')
        player.assert:hasGil(700)
        request(false, 'giveup')
        request(true, 'retire')
        assert(not player:getChocoboRaisingInfo())
        request(false, 'retire')
        local card = player:findItem(xi.item.VCS_REGISTRATION_CARD)
        local slot = card:getSlotID()
        request(true, 'card', slot)
        raising.setWhistleProgress(player, raising.whistle.prog.DONE)
        request(true, 'register', slot)
        assert(player:getCharVar('[Choco]Name1') == 13 and player:getCharVar('[Choco]Name2') == 14)
        player.assert:hasGil(150)
        player.assert:hasItem(xi.item.VCS_REGISTRATION_CARD)
    end)

    it('accepts a single owner guess and awards the story only to the right owner', function()
        client.setChocobo(player, { stage = raising.stage.CHICK })
        local walks = raising.walks
        local value = walks.packLostChick({ location = 1, owner = 3, clues = 1, trainerClues = {}, result = 0, solved = false })
        player:setCharVar(walks.lostChickVar, value)
        request(false, 'owner', 3, 2)
        request(true, 'owner', 3, 1)
        request(false, 'owner', 3, 1)
        assert(player:hasKeyItem(xi.keyItem.STORY_OF_A_DILIGENT_CHOCOBO))
        request(true, 'finish')
        request(false, 'finish')
    end)

    it('quotes a used whistle, refuses a stale price and refills for gil or coupon', function()
        local whistle = raising.whistle
        player:setGMLevel(0)
        player:addKeyItem(xi.keyItem.CHOCOBO_LICENSE)
        client.setChocobo(player, { stage = raising.stage.ADULT_1 })
        raising.setWhistleProgress(player, whistle.prog.DONE)
        player:setGil(30000)
        request(true, 'replace')
        request(true, 'register')
        player.assert:hasGil(9750)
        local function useWhistle()
            client.gotoZone(player, xi.zone.EAST_RONFAURE)
            client.callChocobo(player)
            player:delStatusEffectSilent(xi.effect.MOUNTED)
            player:unequipItem(xi.slot.NECK)
            client.gotoZone(player, xi.zone.SOUTHERN_SAN_DORIA)
            local item = player:findItem(xi.item.CHOCOBO_WHISTLE)
            assert(item:getCurrentCharges() == whistle.maxCharges - 1)
            return item:getSlotID()
        end

        local old = desk.view(player, player:getChocoboRaisingInfo()).view
        local slot = useWhistle()
        request(false, 'refill', slot, 0, old)
        request(true, 'refill', slot, 0)
        player.assert:hasGil(9750 - whistle.pricePerCharge)
        assert(player:findItem(xi.item.CHOCOBO_WHISTLE):getCurrentCharges() == whistle.maxCharges)
        slot = useWhistle()
        player:addItem(xi.item.WHISTLE_COUPON)
        request(true, 'refill', slot, 1)
        player.assert:hasGil(9750 - whistle.pricePerCharge)
        player.assert.no:hasItem(xi.item.WHISTLE_COUPON)
        assert(player:findItem(xi.item.CHOCOBO_WHISTLE):getCurrentCharges() == whistle.maxCharges)
    end)

    it('sells quoted food to the paired app, even at an empty stable', function()
        xi.test.world:setSetting('main.AH_PRICE_RATE', 1)
        local supplies = require('modules/custom/lua/stable_supply')
        local food = xi.item.BUNCH_OF_GYSAHL_GREENS
        local command = xi.commands.xistable
        local now = GetSystemTime()
        stub('GetSystemTime', function()
            return now
        end)

        player:setGMLevel(0)
        player:setGil(10000)
        player:deleteRaisedChocobo()
        local lines = table.concat(supplies.lines(player), '\n')
        local price = tonumber(lines:match(string.format('shop|%d|(%%d+)|', food)))
        assert(price == 67 and lines:find('shop|4545|67|99|Gysahl Greens', 1, true), lines)
        local order = price * 100 + 3

        -- A plain show has no supply quote. A buy needs a shop token.
        player.packets:clear()
        command.onTrigger(player, 'show', '901')
        local text = client.chatText(player)
        local token = assert(text:match('xist|s|(%d+)|'), text)
        local guard = assert(text:match('|guard|(%d+)|'), text)
        assert(not text:find('|shop|'))
        player.packets:clear()
        now = now + 2
        command.onTrigger(player, 'buy', token, tostring(food), tostring(order), guard, '902')
        assert(client.chatText(player):match('xist|e|%d+|%d+|0|'))

        player:setGil(price * 3 - 1)
        request(false, 'buy', food, order)
        player.assert:hasGil(price * 3 - 1)
        player:setGil(10000)
        request(false, 'buy', food, order, 0)
        request(false, 'buy', food, order + 100)
        request(false, 'buy', xi.item.CHOCOBO_WHISTLE, order)
        request(false, 'buy', food, price * 100)
        player.assert.no:hasItem(food)
        player.assert:hasGil(10000)
        request(true, 'buy', food, order)
        player.assert:hasGil(10000 - price * 3)
        request(true, 'buy', food, price * 100 + 1)
        player.assert:hasGil(10000 - price * 4)
        local quantity = 0
        for _, item in ipairs(player:getItems(xi.inv.INVENTORY)) do
            if item:getID() == food then
                quantity = quantity + item:getQuantity()
            end
        end

        assert(quantity == 4 and not player:getChocoboRaisingInfo())
    end)

    it('opens the add-on counter on demand and rejects stale quotes and duplicate orders', function()
        xi.test.world:setSetting('main.AH_PRICE_RATE', 1)
        local command = xi.commands.xistable
        local now = GetSystemTime()
        stub('GetSystemTime', function()
            return now
        end)

        player:setGMLevel(0)
        player:setGil(10000)
        player:deleteRaisedChocobo()
        local food = xi.item.BUNCH_OF_GYSAHL_GREENS
        local function visit(status, action, ...)
            player.packets:clear()
            now = now + 2
            command.onTrigger(player, action, ...)
            local text = client.chatText(player)
            local token = assert(text:match('xist|s|(%d+)|'), text)
            local view = assert(text:match('|guard|(%d+)|'), text)
            local _, foods = text:gsub('xist|f|', '')
            local _, extras = text:gsub('xist|x|', '')
            assert(text:find(string.format('xist|e|%s|%d|%d|', token, foods + extras, status), 1, true), text)
            assert(text:find('|shop|4545|67|99|Gysahl Greens', 1, true), text)
            return token, view, text
        end

        local token, view = visit(2, 'shop', '70')
        local id = tostring(food)
        token, view = visit(0, 'buy', token, id, '6603', view, '71')
        token, view = visit(0, 'buy', token, id, '6703', '0', '72')
        token, view = visit(0, 'buy', token, id, '6700', view, '73')
        player.assert.no:hasItem(food)
        player.assert:hasGil(10000)

        local used = token
        local nextToken, nextView, text = visit(1, 'buy', token, id, '6703', view, '74')
        assert(text:find('|4545|3|', 1, true), text)
        assert(nextToken ~= token and nextView ~= view)
        player.assert:hasGil(9799)
        token, view = visit(1, 'buy', nextToken, id, '6701', nextView, '75')
        player.assert:hasGil(9732)

        token, view = visit(0, 'buy', used, id, '6703', view, '76')
        player.assert:hasGil(9732)
        player:setGil(1000)
        token, view = visit(0, 'buy', token, id, '6703', view, '77')
        player.assert:hasGil(1000)
        now = now + 301
        visit(0, 'buy', token, id, '6703', view, '78')
        player.assert:hasGil(1000)
        assert(player:getCharVar('[AppStable]Block') == 0)
    end)

    local function counter()
        local now = GetSystemTime()
        stub('GetSystemTime', function()
            return now
        end)

        return function(status, action, ...)
            player.packets:clear()
            now = now + 2
            xi.commands.xistable.onTrigger(player, action, ...)
            local text = client.chatText(player)
            local token = assert(text:match('xist|s|(%d+)|'), text)
            local guard = assert(text:match('|guard|(%d+)|'), text)
            assert(text:match(string.format('xist|e|%s|%%d+|%d|', token, status)), text)
            return token, guard, text
        end
    end

    it('shares adult appearance, a saved schedule and the held gift across clients', function()
        local appearance = raising.appearance
        assert(appearance.LARGE_TALONS == 1 and appearance.FULL_TAIL == 2 and appearance.LARGE_BEAK == 4)
        local mask = bit.bor(appearance.LARGE_TALONS, appearance.FULL_TAIL, appearance.LARGE_BEAK)
        local gift = xi.item.ZEGHAM_CARROT
        client.setChocobo(player, { stage = raising.stage.ADULT_1, energy = 100, appearance = mask, held_item = gift })
        local visit = counter()
        local token, _, text = visit(2, 'show', '80')
        assert(text:find(string.format('|progress|7|%d|', gift), 1, true), text)
        local plan = raising.carePlans.TAKING_A_WALK
        request(true, 'plan', plan, 2, 4)
        local state = player:getChocoboRaisingInfo()
        assert(bit.band(bit.rshift(state.care_plan, 8), 255) == 64 + plan)
        assert(state.locked_plan == bird.locked_plan)
        visit(0, 'watch', token, '0', '0', '0', '81')
        player.assert.no:hasItem(gift)
        client.leaveFreeSlots(player, 0)
        request(false, 'watch', 0, 0, 0)
        state = player:getChocoboRaisingInfo()
        assert(state.energy == 100 and state.held_item == gift)
        client.leaveFreeSlots(player, 1)
        token = visit(2, 'show', '82')
        token, _, text = visit(1, 'watch', token, '0', '0', '0', '83')
        assert(text:find('|progress|7|0|', 1, true), text)
        player.assert:hasItem(gift)
        state = player:getChocoboRaisingInfo()
        assert(state.energy < 100 and state.held_item == 0 and state.appearance == mask)
    end)

    it('keeps the quest reward when full and only charges for a lost whistle', function()
        local whistle = raising.whistle
        client.setChocobo(player, { stage = raising.stage.ADULT_1 })
        raising.setWhistleProgress(player, whistle.prog.FOUND)
        player:addKeyItem(xi.keyItem.DIRTY_HANDKERCHIEF)
        client.leaveFreeSlots(player, 0)
        request(true, 'quest', whistle.prog.FOUND)
        assert(whistle.canReceiveWhistle(player))
        request(false, 'receive')
        request(false, 'replace')
        client.leaveFreeSlots(player, 1)
        request(true, 'receive')
        player.assert:hasItem(xi.item.CHOCOBO_WHISTLE)
        assert(not whistle.canReceiveWhistle(player))
        assert(player:delItem(xi.item.CHOCOBO_WHISTLE, 1))
        player:setGil(whistle.replacementPrice - 1)
        request(false, 'replace')
        player.assert:hasGil(whistle.replacementPrice - 1)
        player:setGil(whistle.replacementPrice + 10)
        request(true, 'replace')
        request(false, 'replace')
        player.assert:hasGil(10)
        player.assert:hasItem(xi.item.CHOCOBO_WHISTLE)
    end)

    it('holds retirement rewards for space and gives the card and plaque once', function()
        local retirement = raising.retirement
        client.setChocobo(player, { stage = raising.stage.ADULT_1, first_name = 'Ace', last_name = 'Air' })
        client.leaveFreeSlots(player, 0)
        request(true, 'retire')
        assert(retirement.hasHeldItems(player))
        request(false, 'collect')
        request(false, 'retire')
        client.leaveFreeSlots(player, 1)
        request(true, 'collect')
        player.assert:hasItem(xi.item.VCS_REGISTRATION_CARD)
        assert(player:getCharVar(retirement.heldItemsVar) == retirement.heldItem.PLAQUE)
        client.leaveFreeSlots(player, 1)
        request(true, 'collect')
        assert(not retirement.hasHeldItems(player))
        player.assert:hasItem(raising.plaques[bird.color])
        assert(not player:getChocoboRaisingInfo())
        request(false, 'collect')
    end)

    it('finishes an interrupted retirement without reissuing rewards', function()
        local retirement = raising.retirement
        client.setChocobo(player, { stage = raising.stage.ADULT_4, first_name = 'Ace', last_name = 'Air' })
        player:setCharVar(retirement.heldItemsVar, retirement.heldItem.FINISH)
        request(false, 'retire')
        request(true, 'collect')
        player.assert.no:hasItem(xi.item.VCS_REGISTRATION_CARD)
        player.assert.no:hasItem(raising.plaques[bird.color])
        assert(not player:getChocoboRaisingInfo() and not retirement.hasHeldItems(player))
        request(false, 'collect')
    end)

    it('uses one Finbarr exchange across the registered command and a paired request', function()
        local breeding = raising.breeding
        player:deleteRaisedChocobo()
        player:setGil(5000)
        assert(player:addItem({ id = xi.item.CHOCOCARD_M, exdata = { dna = { 0, 0, 0 }, name = 'Gold', color = 0 } }))
        assert(player:addItem({ id = xi.item.CHOCOCARD_F, exdata = { dna = { 1, 1, 1 }, name = 'Sky', color = 1 } }))
        local visit = counter()
        local token, guard, text = visit(2, 'show', '90')
        local plan = tostring(raising.honeymoonPlan.GOURMET)
        local price = assert(text:match('|romance|(%d+)|'), text)
        token, guard, text = visit(1, 'ticket', token, plan, price, guard, '91')
        player.assert:hasGil(5000 - breeding.ticketPrice)
        local ticket = assert(text:match('|ticket|(%d+)|'), text)
        local sire = assert(text:match('|sire|(%d+)|'), text)
        local dam = assert(text:match('|dam|(%d+)|'), text)
        request(true, 'date', tonumber(ticket), tonumber(sire), tonumber(dam))
        visit(0, 'date', token, ticket, sire, dam, '92')
        player.assert.no:hasItem(xi.item.VCS_HONEYMOON_TICKET)
        player.assert.no:hasItem(xi.item.CHOCOCARD_M)
        player.assert.no:hasItem(xi.item.CHOCOCARD_F)
        request(false, 'claim', player:getCharVar(breeding.eggReadyVar))
        local ready = GetSystemTime() - 1
        player:setCharVar(breeding.eggReadyVar, ready)
        token, guard, text = visit(2, 'show', '93')
        assert(text:find(string.format('|romance|%s|%d|', price, ready), 1, true), text)
        visit(1, 'claim', token, tostring(ready), '0', guard, '94')
        request(false, 'claim', ready)
        local egg = player:findItem(xi.item.CHOCOBO_EGG_SOMEWHAT_WARM)
        assert(egg and egg:getExData().isBred)
    end)
end)
