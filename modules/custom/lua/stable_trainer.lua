-----------------------------------
-- Non-cutscene access to the VCS trainer. The caller authorizes a player,
-- compares the current view and rejects a replay before dispatching.
-----------------------------------
require('scripts/globals/hobbies/chocobo_raising/chocobo_raising')
local breeding = require('modules/custom/lua/stable_breeding')
local raising = xi.chocoboRaising
local whistle = raising.whistle
local walks = raising.walks
local trainer = {}

local eggNames =
{
    [xi.item.CHOCOBO_EGG_FAINTLY_WARM ] = 'Faintly warm egg',
    [xi.item.CHOCOBO_EGG_SLIGHTLY_WARM] = 'Slightly warm egg',
    [xi.item.CHOCOBO_EGG_A_BIT_WARM   ] = 'A bit warm egg',
    [xi.item.CHOCOBO_EGG_A_LITTLE_WARM] = 'A little warm egg',
    [xi.item.CHOCOBO_EGG_SOMEWHAT_WARM] = 'Somewhat warm egg',
}
local storyActions =
{
    story   = raising.cutscenes.INTERESTED_IN_YOUR_STORY,
    scold   = raising.cutscenes.HANGS_HEAD_IN_SHAME,
    compete = raising.cutscenes.COMPETE_WITH_OTHERS,
}

local function row(lines, key, a, b, c, label)
    table.insert(lines, string.format('%s|%d|%d|%d|%s', key, a, b, c, (string.gsub(label or '', '[|%c]', ' ')):sub(1, 48)))
end

-- The view number detects a stale confirmation and is never a permission.
-- Include slot contents so a moved egg or registration card cannot be used
-- in place of the one the player selected. Never publish those raw bytes.
trainer.view = function(player, state)
    local data = player:getChocoboUserData()
    local field = player:getFieldChocobo()
    local lines = breeding.lines(player)
    local flags = 0
    if whistle.canReceiveWhistle(player) then
        flags = flags + 1
    end

    if whistle.canBuyWhistle(player) then
        flags = flags + 2
    end

    if player:hasItem(xi.item.CHOCOBO_WHISTLE) then
        flags = flags + 4
    end

    if field then
        flags = flags + 16
        row(lines, 'mount', field.speed, field.minutes, field.color)
    end

    if raising.model.canReturnHandkerchief(raising.characterView(player)) then
        flags = flags + 32
    end

    local hidden = { player:getID(), state.created or 0, state.walk_progress or 0, state.allele1 or 0, state.allele2 or 0, state.allele3 or 0 }
    local items = {}
    local risky, quantities = {}, {}
    local coupon
    for _, item in ipairs(player:getItems(xi.inv.INVENTORY)) do
        local id = item:getID()
        if eggNames[id] or id == xi.item.VCS_REGISTRATION_CARD or id == xi.item.CHOCOBO_WHISTLE then
            local slot = item:getSlotID()
            items[slot] = item
            table.insert(hidden, slot)
            table.insert(hidden, table.concat(item:getExDataRaw(), ',', 0))
            if eggNames[id] then
                row(lines, 'egg', id, slot, 0, eggNames[id])
            elseif id == xi.item.VCS_REGISTRATION_CARD then
                local card = item:getExData()
                row(lines, 'vcs', slot, card.gender or 0, card.color or 0, card.name or '')
            else
                local charges = item:getCurrentCharges()
                row(lines, 'whistle', slot, charges, math.max(0, whistle.maxCharges - charges) * whistle.pricePerCharge)
            end
        elseif id == xi.item.WHISTLE_COUPON and not coupon then
            coupon = item:getSlotID()
            flags = flags + 8
        else
            local food = raising.validFoods[id]
            if food then
                quantities[id] = (quantities[id] or 0) + item:getQuantity()
                table.insert(hidden, id)
                table.insert(hidden, item:getQuantity())
                if food.forgetsAbility or food.rerollGene then
                    risky[id] = quantities[id]
                end
            end
        end
    end

    for id in pairs(quantities) do
        local food = raising.validFoods[id]
        row(lines, 'portion', id, raising.trainer.foodValue(food, state, 'hunger'), food.category)
    end

    for id, count in pairs(risky) do
        local label = 'Parasite Worm'
        if id == xi.item.LETHE_CONSOMME then
            label = 'Lethe Consomme'
        elseif id == xi.item.LETHE_POTAGE then
            label = 'Lethe Potage'
        end

        row(lines, 'risk', id, count, 0, label)
    end

    local mask = 1
    for story, keyItem in pairs(walks.storyKeyItems) do
        if player:hasKeyItem(keyItem) then
            mask = bit.bor(mask, bit.lshift(1, story))
        end
    end

    local lost = player:getCharVar(walks.lostChickVar)
    local chick = walks.lostChick(lost)
    if chick.owner ~= 0 or chick.result ~= walks.lostChickResult.NONE then
        local owners = walks.chickOwners[chick.location] or {}
        local review = walks.clerkReview(lost, chick.location)
        local owner = owners[review[6]]
        row(lines, 'chick', chick.location, chick.clues, chick.result, owner and owner.npc:sub(1, 1) or '')
        if chick.owner ~= 0 then
            for index, candidate in pairs(owners) do
                row(lines, 'owner', index, chick.location, 0, (candidate.npc:gsub('_', ' ')))
            end
        end
    end

    row(lines, 'care', mask, walks.canCompete(state) and 1 or 0, walks.wins(state))
    row(lines, 'quest', raising.whistleProgress(player), raising.handkerchiefState(player), flags)
    row(lines, 'account', math.min(2147483647, player:getGil()), player:getFreeSlotsCount(), data.chocobosRaised or 0)
    row(lines, 'progress', state.appearance or 0, state.held_item or 0, utils.clamp(player:getMod(xi.mod.CHOCOBO_CARE_ENERGY), 0, 100))
    table.sort(lines)

    local held = player:getCharVar(raising.retirement.heldItemsVar)
    local named = state.created and raising.isNamed(state) and 1 or 0
    for _, key in ipairs({
        'stage', 'last_update_age', 'location', 'color', 'sex', 'strength', 'endurance', 'discernment', 'receptivity',
        'affection', 'energy', 'hunger', 'conditions', 'ability1', 'ability2', 'care_plan', 'locked_plan', 'personality',
        'first_name', 'last_name', 'weather_preference',
    }) do
        table.insert(hidden, state[key] or 0)
    end

    local source = string.format('%s|%s|%d|%d|%d', table.concat(hidden, '|'), table.concat(lines, '|'), lost, held, named)
    local view = 1
    for i = 1, #source do
        view = (view * 131 + string.byte(source, i)) % 2147483646
    end

    view = view + 1
    row(lines, 'guard', view, held, named)
    return { lines = lines, view = view, items = items, coupon = coupon, risky = risky, quantities = quantities }
end

local function social(player, state, action, arg)
    local scene = storyActions[action]
    local story = walks.storyKeyItems[arg]
    if not raising.trainer.careActionOffered(state, scene) then
        return false, 'That care is not available right now.'
    end

    if arg ~= 0 and (action ~= 'story' or not story or not player:hasKeyItem(story)) then
        return false, 'Choose a story you already know.'
    end

    local weather
    for zone, location in pairs(raising.raisingLocation) do
        if state.location == location then
            weather = raising.getWeatherInZone(zone)
            break
        end
    end

    if not weather then
        return false, 'The trainer could not locate your stable.'
    end

    local _, enough = raising.trainer.spendEnergy(player, state, scene, weather)
    if not enough then
        return false, 'Your chocobo needs more energy.'
    end

    local result, effects, message
    if action == 'story' then
        result, effects = walks.tellStory(state, arg)
        if result == 1 then
            message = 'Your chocobo learned a new ability!'
        elseif result == 2 then
            message = 'The story inspired your chocobo!'
        else
            message = arg == 0 and 'Your chocobo enjoyed the chat.' or 'Your chocobo listened. You kept the story.'
        end
    elseif action == 'compete' then
        result, effects = walks.compete(state)
        if result == 3 then
            message = 'Your chocobo won and earned the Happy story!'
        else
            message = result == 0 and 'Your chocobo won!' or 'Your chocobo lost this race.'
        end
    else
        local woke = raising.getCondition(state, raising.conditions.SLEEPING)
        raising.setCondition(state, raising.conditions.SLEEPING, false)
        message = woke and 'The scolding woke your chocobo.' or 'You scolded your chocobo.'
    end

    raising.playCareEffect(player, scene, state)
    if not player:setChocoboRaisingInfo(state) then
        return false, 'The trainer could not save this visit.'
    end

    if effects then
        raising.applyEffects(player, effects)
    end

    return true, string.format('%s Energy %d/100.', message, state.energy)
end

local function submitEgg(player, state, item, slot, location)
    if
        state.created or raising.retirement.hasHeldItems(player) or
        not item or not eggNames[item:getID()] or not walks.chickOwners[location]
    then
        return false, 'Choose an inventory egg and an empty stable.'
    end

    local bird = raising.newChocobo(player, item, location)
    if not player:setChocoboRaisingInfo(bird) then
        return false, 'The trainer could not accept the egg.'
    end

    if not player:delItemAt(item:getID(), 1, xi.inv.INVENTORY, slot) then
        player:deleteRaisedChocobo()
        raising.chocoState[player:getID()] = nil
        return false, 'That egg is unavailable. Check your inventory.'
    end

    raising.addChocoboRaised(player)
    return true, 'Your trainer accepted the egg. Day 1 has begun.'
end

local function registration(player, state, action, slot, card)
    if slot == 0 then
        if not state.created or state.stage < raising.stage.ADULT_1 then
            return false, 'Choose an adult chocobo.'
        end
    elseif not card or card:getID() ~= xi.item.VCS_REGISTRATION_CARD then
        return false, 'That VCS registration card is unavailable.'
    end

    if action == 'register' then
        if raising.whistleProgress(player) ~= whistle.prog.DONE then
            return false, 'Finish the Chocobo Whistle quest first.'
        end

        if player:getGil() < whistle.registrationPrice then
            return false, string.format('Registration requires %d gil.', whistle.registrationPrice)
        end

        local bird, first, last = state, nil, nil
        if slot ~= 0 then
            local data = card:getExData()
            bird = whistle.chocoboFromCard(data)
            first = data.name
        elseif raising.isNamed(state) then
            first = state.first_name
            last = state.last_name
        end

        if whistle.register(player, bird) then
            if xi.chocoCompanion and xi.chocoCompanion.rememberName then
                xi.chocoCompanion.rememberName(player, first, last)
            end

            return true, string.format('Chocobo registered for %d gil.', whistle.registrationPrice)
        end

        return false, 'Could not complete registration.'
    end

    local price = raising.chococardPrice
    if player:getGil() < price or player:getFreeSlotsCount() == 0 then
        return false, 'A Chococard requires 300 gil and an empty inventory slot.'
    end

    if slot == 0 then
        if not raising.issueChococard(player, state) then
            return false, 'Your adult chocobo must have a name.'
        end
    else
        local data = card:getExData()
        local id = data.gender == raising.gender.FEMALE and xi.item.CHOCOCARD_F or xi.item.CHOCOCARD_M
        if not raising.purchaseChococard(player, id, data) then
            return false, 'The trainer could not issue the Chococard.'
        end
    end

    return true, string.format('Issued a Chococard for %d gil.', price)
end

local function refill(player, item, slot, payment, coupon)
    if not item or item:getID() ~= xi.item.CHOCOBO_WHISTLE or payment > 1 then
        return false, 'Select an unequipped whistle in your inventory.'
    end

    local price = (whistle.maxCharges - item:getCurrentCharges()) * whistle.pricePerCharge
    if price <= 0 then
        return false, 'The whistle is already full.'
    end

    local old = item:getExDataRaw()
    if payment == 0 and not player:delGil(price) then
        return false, 'You do not have enough gil to refill this whistle.'
    end

    if payment == 1 and (not coupon or not player:delItemAt(xi.item.WHISTLE_COUPON, 1, xi.inv.INVENTORY, coupon)) then
        return false, 'A Whistle Coupon is required.'
    end

    local taken = player:delItemAt(xi.item.CHOCOBO_WHISTLE, 1, xi.inv.INVENTORY, slot)
    if not taken or not player:addItem({ id = xi.item.CHOCOBO_WHISTLE, silent = true }) then
        local restored = not taken or player:addItem({ id = xi.item.CHOCOBO_WHISTLE, exdata = old, silent = true })
        if payment == 1 then
            restored = player:addItem({ id = xi.item.WHISTLE_COUPON, silent = true }) and restored
        else
            player:addGil(price)
        end

        if not restored then
            return false, 'Recharge failed. Contact a GM to restore missing items.'
        end

        return false, 'Recharge failed. Check your inventory and unequip the whistle.'
    end

    if payment == 1 then
        return true, 'Whistle refilled with a coupon.'
    end

    return true, string.format('Whistle refilled for %d gil.', price)
end

-- Some services operate on an inventory item or a quest even after a bird
-- retires. The caller runs these before checking the current raising day.
trainer.services = function(player, state, details, action, arg, slot, days)
    if action == 'claim' or action == 'ticket' or action == 'date' then
        return breeding.apply(player, action, arg, slot, days)
    elseif action == 'egg' then
        return submitEgg(player, state, details.items[arg], arg, slot)
    elseif action == 'refill' then
        return refill(player, details.items[arg], arg, slot, details.coupon)
    elseif (action == 'register' or action == 'card') and arg ~= 0 and slot == 0 then
        return registration(player, state, action, arg, details.items[arg])
    elseif action == 'quest' and slot == 0 and arg == raising.whistleProgress(player) then
        if arg == whistle.prog.SEE_HANTILEON then
            raising.setWhistleProgress(player, whistle.prog.SEARCH)
            return true, 'Hantileon suggests searching on short, regular and long walks.'
        elseif
            arg == whistle.prog.FOUND and
            (player:hasKeyItem(xi.keyItem.HANDKERCHIEF) or player:hasKeyItem(xi.keyItem.DIRTY_HANDKERCHIEF))
        then
            if whistle.finishSearch(player) then
                return true, 'Hantileon gave you a Chocobo Whistle!'
            end

            return true, 'Quest complete! Make room, then collect the whistle.'
        end
    elseif action == 'receive' and arg == 0 and slot == 0 then
        if whistle.receiveWhistle(player) then
            return true, 'You received your Chocobo Whistle.'
        end

        return false, 'No pending whistle or no room in inventory.'
    elseif action == 'replace' and arg == 0 and slot == 0 then
        if
            player:getGil() >= whistle.replacementPrice and
            player:getFreeSlotsCount() > 0 and
            whistle.buyWhistle(player)
        then
            return true, string.format('Whistle replaced for %d gil.', whistle.replacementPrice)
        end

        return false, 'Check your quest, inventory space and gil before replacing a lost whistle.'
    elseif action == 'collect' and arg == 0 and slot == 0 and state.created and raising.retirement.hasHeldItems(player) then
        local held = player:getCharVar(raising.retirement.heldItemsVar)
        raising.retirement.handOver(player)
        if player:getCharVar(raising.retirement.heldItemsVar) == raising.retirement.heldItem.FINISH then
            return false, 'Rewards delivered. Collect again to finish saving the retirement.'
        end

        if raising.retirement.hasHeldItems(player) then
            return player:getCharVar(raising.retirement.heldItemsVar) ~= held, 'Make more room to collect remaining retirement items.'
        end

        return true, 'Retirement complete. Check your inventory.'
    elseif action == 'finish' and arg == 0 and slot == 0 then
        local value = player:getCharVar(walks.lostChickVar)
        local result = walks.lostChick(value).result
        if result ~= walks.lostChickResult.NONE then
            raising.applyEffects(player, walks.clearLostChickResult(value))
            return true, result == walks.lostChickResult.RETURNED and 'The chick went home with its owner.' or 'The trainer took in the lost chick.'
        end
    end

    return nil
end

trainer.care = function(player, state, action, arg, slot)
    if action == 'name' and state.stage > raising.stage.EGG and not raising.isNamed(state) then
        if
            not xi.chocoboNames[arg] or not xi.chocoboNames[slot] or
            not raising.trainer.nameChocobo(player, state, arg, slot) or not raising.isNamed(state)
        then
            return false, 'Choose a permitted pair of names up to 15 letters combined.'
        end

        if not player:setChocoboRaisingInfo(state) then
            return false, 'The trainer could not save the name.'
        end

        return true, string.format('Your chocobo is now named %s%s.', state.first_name, state.last_name)
    elseif action == 'owner' and walks.chickOwners[slot] and walks.chickOwners[slot][arg] then
        local value = player:getCharVar(walks.lostChickVar)
        local chick = walks.lostChick(value)
        if chick.owner == 0 or chick.location ~= slot or chick.result ~= walks.lostChickResult.NONE then
            return false, 'There is no lost chick at that stable.'
        end

        local right, effects = walks.askOwner(value, slot, arg)
        raising.applyEffects(player, effects)
        return true, right and 'You found the owner and earned the Diligent story!' or 'Wrong owner. The trainer took the chick back.'
    elseif slot ~= 0 then
        return false, 'Invalid trainer request.'
    elseif storyActions[action] then
        return social(player, state, action, arg)
    elseif arg == 0 then
        if action == 'register' or action == 'card' then
            return registration(player, state, action, arg)
        elseif action == 'white' and raising.model.canReturnHandkerchief(raising.characterView(player)) then
            raising.applyEffects(player, raising.model.returnHandkerchief())
            return true, 'White Handkerchief returned. Check your next report.'
        elseif action == 'retire' or action == 'giveup' then
            local adult = state.stage >= raising.stage.ADULT_1
            if adult ~= (action == 'retire') then
                return false, 'That option is unavailable for this stage.'
            end

            raising.retirement.retire(player, state, adult)
            if player:getCharVar(raising.retirement.heldItemsVar) == raising.retirement.heldItem.FINISH then
                return false, 'Rewards delivered. Collect again to finish saving the retirement.'
            end

            if raising.retirement.hasHeldItems(player) then
                return true, 'Retired. Make room and collect remaining retirement items.'
            end

            if player:getChocoboRaisingInfo() then
                return false, 'Retirement could not finish. Check with the trainer.'
            end

            return true, adult and 'Retired. Check your inventory for the card and plaque.' or 'The trainer took your chocobo. The stable is empty.'
        end
    end

    return false, 'That trainer option is not available right now.'
end

return trainer
