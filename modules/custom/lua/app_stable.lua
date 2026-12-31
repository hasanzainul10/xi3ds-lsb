-----------------------------------
-- XIFO stable. The launcher owns the wishes file. Only the map server writes
-- the sheet or changes a bird, and only an explicit report advances its days.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/hobbies/chocobo_raising/chocobo_raising')
-----------------------------------
local m = Module:new('app_stable')
local raising = xi.chocoboRaising
local trainerDesk = require('modules/custom/lua/stable_trainer')
local supplies = require('modules/custom/lua/stable_supply')

xi.appStable =
{
    SHEET_PATH  = 'modules/custom/lua/app_stable_sheet.txt',
    WISHES_PATH = 'modules/custom/lua/app_stable_wishes.txt',
}
local stable = xi.appStable

local online, rows, results = {}, {}, {}
local loaded, dirty, nextTick = false, false, 0
local visits, nextToken = {}, 0
local walkActions =
{
    raising.cutscenes.GO_ON_A_WALK_SHORT,
    raising.cutscenes.GO_ON_A_WALK_REGULAR,
    raising.cutscenes.GO_ON_A_WALK_LONG,
}

local function clean(value)
    return (string.gsub(tostring(value or ''), '[|\r\n\t]', ' '))
end

local function atHome(player)
    return player and player:getObjType() == xi.objType.PC and
        not (BotIsBot and BotIsBot(player:getID())) and
        player:getCharVar('[Bot]Started') == 0 and
        player:getCharVar('COOP_GUEST') == 0
end

local function enabled(player)
    local era = xi.hardcore and xi.hardcore.ERA or 6
    return xi.settings.main.ENABLE_CHOCOBO_RAISING and raising.trainer and
        player:getCharVar('[HC]Dead') == 0 and
        (player:getCharVar('[HC]Mode') ~= era or player:getCharVar('[HC]Plus') == 1)
end

-- Only food that cannot erase an ability or reroll a gene.
local function foodFor(itemId)
    local food = raising.validFoods[itemId]
    if food and not food.forgetsAbility and not food.rerollGene then
        return food
    end

    return nil
end

local function inventory(player)
    local list = {}
    for _, item in ipairs(player:getItems(xi.inv.INVENTORY)) do
        local id = item:getID()
        if foodFor(id) then
            local entry = list[id]
            if not entry then
                local name = string.gsub(item:getName(), '_', ' ')
                name       = string.gsub(name, '%f[%a]%a', string.upper)
                entry      = { name = clean(name), count = 0 }
                list[id]   = entry
            end

            entry.count = entry.count + item:getQuantity()
        end
    end

    return list
end

-- One advancing receipt per character. Char vars are signed 32-bit, Hub ids
-- are milliseconds. Save the new block's tail before switching the pointer.
local blockSize = 1000000000
local blockVar = '[AppStable]Block'
local tailVar = '[AppStable]Tail%d'

local function lastClaim(player)
    local block = player:getCharVar(blockVar)
    local tail = player:getCharVar(string.format(tailVar, block))
    if tail == 0 then
        return 0
    end

    return block * blockSize + tail - 1
end

local function report(player, state)
    local before = state.last_update_age
    local stats = { state.strength, state.endurance, state.discernment, state.receptivity }
    local updated = raising.initChocoState(player, state)
    if not updated then
        return false, 'Could not save the report. Check in with your trainer.'
    end

    local good, poor, gil = 0, 0, 0
    for _, record in ipairs(updated.report.events) do
        local totals = record[4]
        good = good + totals.good
        poor = poor + totals.poor
        gil  = gil + totals.gil
    end

    local note = updated.stage == raising.stage.ADULT_4 and ' Ready for retirement.' or ''
    return true, string.format('Day %d to %d. %d good, %d poor, %d gil. STR %+d, END %+d, DSC %+d, RCP %+d.%s',
        before, updated.last_update_age, good, poor, gil, updated.strength - stats[1],
        updated.endurance - stats[2], updated.discernment - stats[3], updated.receptivity - stats[4], note)
end

-- A single item and a mixed trade use the same trainer order and effects.
-- Keep every change private until the matching inventory items are claimed.
local function feed(player, state, wish, details)
    local action = wish.action
    local force = action == 'force' or action == 'forcemeal'
    local mixed = action == 'meal' or action == 'forcemeal'
    local id = wish.arg
    if state.stage == raising.stage.EGG or (not mixed and wish.slot ~= 0) then
        return false, 'The trainer cannot give that food.'
    end

    local offered = {}
    local name
    if mixed then
        local ids = { id % 65536, math.floor(id / 65536), wish.slot % 65536, math.floor(wish.slot / 65536) }
        local used = {}
        for index, itemId in ipairs(ids) do
            if itemId ~= 0 then
                local food = raising.validFoods[itemId]
                if not food or food.alone or #offered ~= index - 1 then
                    return false, 'Choose two to four foods. Chocotonic must be served alone.'
                end

                used[itemId] = (used[itemId] or 0) + 1
                if used[itemId] > (details.quantities[itemId] or 0) then
                    return false, 'You no longer have enough of each food.'
                end

                table.insert(offered, { id = itemId, order = index })
            end
        end

        if #offered < 2 then
            return false, 'Choose at least two servings.'
        end

        name = string.format('%d servings', #offered)
    else
        local special = action ~= 'feed' and details and details.risky[id]
        local item = inventory(player)[id]
        if action == 'special' and not special then
            return false, 'That special food is unavailable.'
        end

        if special then
            name = raising.validFoods[id].rerollGene and 'Parasite Worm' or 'Lethe'
        elseif item then
            name = item.name
        else
            return false, 'That food is no longer in your inventory.'
        end

        table.insert(offered, { id = id, order = 1 })
    end

    if
        raising.getCondition(state, raising.conditions.SLEEPING) and
        not raising.validFoods[offered[1].id].wakes
    then
        return false, 'Your chocobo is sleeping. Only Chocotonic can wake it at feeding time.'
    end

    local meal = raising.mealOrder(offered)
    local hunger, forced = state.hunger, false
    for _, itemId in ipairs(meal) do
        if raising.numberToRank(hunger) >= raising.hunger.COMPLETELY_FULL then
            forced = true
            break
        end

        hunger = hunger + raising.trainer.foodValue(raising.validFoods[itemId], state, 'hunger')
    end

    if forced ~= force then
        return false, 'Review this meal. Feeding while completely full requires separate confirmation.'
    end

    -- The engine can claim only one exact slot at a time outside an NPC
    -- trade. addItem always inserts a stack in an empty slot, even for a
    -- refund. Empty the smallest stacks first and reserve room for each
    -- partially used stack before touching the first item.
    local needed, stacks, claims = {}, {}, {}
    for _, itemId in ipairs(meal) do
        needed[itemId] = (needed[itemId] or 0) + 1
    end

    for _, item in ipairs(player:getItems(xi.inv.INVENTORY)) do
        local itemId = item:getID()
        if needed[itemId] then
            table.insert(stacks, { id = itemId, slot = item:getSlotID(), count = item:getQuantity() })
        end
    end

    table.sort(stacks, function(a, b)
        return a.count < b.count or (a.count == b.count and a.slot < b.slot)
    end)

    local partial, remaining = 0, #meal
    for _, stack in ipairs(stacks) do
        local count = math.min(stack.count, needed[stack.id])
        if count > 0 then
            if count < stack.count then
                partial = partial + 1
            end

            table.insert(claims, { id = stack.id, slot = stack.slot, count = count })
            needed[stack.id] = needed[stack.id] - count
            remaining = remaining - count
        end
    end

    if remaining ~= 0 then
        return false, 'Check the quantities in your inventory.'
    end

    if player:getFreeSlotsCount() < partial then
        return false, string.format('Make room for %d empty inventory slot(s) in case the trainer must return food.', partial)
    end

    for _, itemId in ipairs(meal) do
        raising.trainer.eatFood(state, raising.validFoods[itemId])
    end

    if forced then
        state.conditions = bit.bor(state.conditions, bit.lshift(1, raising.forcedFeedFlag))
    end

    local taken = 0
    for _, stack in ipairs(claims) do
        if not player:delItemAt(stack.id, stack.count, xi.inv.INVENTORY, stack.slot) then
            break
        end

        taken = taken + 1
    end

    if taken ~= #claims or not player:setChocoboRaisingInfo(state) then
        local restored = true
        for index = 1, taken do
            local stack = claims[index]
            if not player:addItem({ id = stack.id, quantity = stack.count, silent = true }) then
                restored = false
            end
        end

        if not restored then
            return false, 'Feeding failed. Contact a GM to restore missing food.'
        end

        return false, 'Could not complete the feeding. Check your inventory.'
    end

    if forced then
        return true, 'Fed while full. Full servings gave no energy. Watch for a stomachache at the next report.'
    end

    return true, string.format('Biscuit served %s. Fullness is now %d/255.', name, state.hunger)
end

local function care(player, state, distance)
    local trainer = raising.trainer
    local action = distance == 0 and raising.cutscenes.HAPPY_TO_SEE_YOU or walkActions[distance]
    if not trainer.careActionOffered(state, action) then
        return false, 'That care is unavailable at this stage or while your chocobo sleeps.'
    end

    if state.stage == raising.stage.EGG then
        return true, 'Biscuit watched over the egg. No energy spent.'
    end

    local zone
    if distance > 0 then
        zone = raising[trainer.walkLocations[action]][state.location]
    else
        for zoneId, location in pairs(raising.raisingLocation) do
            if location == state.location then
                zone = zoneId
                break
            end
        end
    end

    if not zone then
        return false, 'Unknown stable. Speak to your trainer.'
    end

    local before = state.energy
    local _, enough = trainer.spendEnergy(player, state, action, raising.getWeatherInZone(zone))
    if not enough then
        return false, 'Your chocobo needs more energy.'
    end

    local text, effects, gift
    if distance > 0 then
        if
            state.stage >= raising.stage.ADULT_1 and
            raising.whistleProgress(player) == raising.whistle.prog.SEARCH
        then
            -- A search replaces the ordinary encounter and spends energy
            -- even on a miss, just like a search in the trainer event.
            if not player:setChocoboRaisingInfo(state) then
                return false, 'Could not save the walk.'
            end

            if trainer.searchWalk(player, distance) then
                return true, 'You found the handkerchief! Return it to Hantileon.'
            end

            return true, 'No handkerchief here. Try a different walk.'
        end

        local result
        result, effects = trainer.takeWalk(player, state, action, state.location, zone)
        local events = raising.walks.walkEvent
        if result.event == events.ITEM then
            text = 'Found an item! Watch over your chocobo to collect it.'
        elseif result.event == events.LOST_CHICK then
            text = 'Found a lost chick! Ask your stable clerk about it.'
        elseif result.event ~= 0 then
            text = 'Your walk revealed a clue about the lost chick.'
        elseif result.trainer ~= 0 then
            text = 'Your chocobo met someone on the walk.'
        else
            text = 'Biscuit and your chocobo finished their walk.'
        end
    else
        text = 'Biscuit watched over your chocobo.'
        if state.held_item > 0 then
            if player:getFreeSlotsCount() == 0 then
                return false, 'Make room in your inventory to collect the item. No energy spent.'
            end

            gift = state.held_item
            state.held_item = 0
        end
    end

    if not player:setChocoboRaisingInfo(state) then
        return false, 'Could not save this visit. Check with your trainer.'
    end

    if effects then
        raising.applyEffects(player, effects)
    elseif gift then
        if not player:addItem({ id = gift, silent = true }) then
            state.held_item = gift
            state.energy = before
            if not player:setChocoboRaisingInfo(state) then
                return false, 'The item could not be delivered or restored. Check with your trainer.'
            end

            return false, 'Could not deliver the item. Your chocobo still has it.'
        end

        text = 'Your chocobo gave you an item! Check your inventory.'
    end

    return true, string.format('%s Energy %d to %d.', text, before, state.energy)
end

local function apply(player, wish, current, details)
    if not enabled(player) then
        return false, 'Chocobo raising is unavailable for this character.'
    end

    if
        player:isInEvent() or player:isDead() or player:isEngaged() or
        player:hasPreventActionEffect() or player:isJailed() or player:getStatus() ~= xi.status.NORMAL
    then
        return false, 'Your character is busy. Try again when free.'
    end

    local state = current or player:getChocoboRaisingInfo() or {}
    if wish.created ~= (state.created or 0) then
        return false, 'The bird or raising pace has changed. Refresh your stable.'
    end

    if wish.day and wish.day ~= state.last_update_age then
        return false, 'The raising day has changed. Check the latest report before giving care.'
    end

    local action, arg = wish.action, wish.arg
    for _, value in ipairs({ arg, wish.slot, wish.days }) do
        if value < 0 or value > 2147483647 or value ~= math.floor(value) then
            return false, 'Invalid stable request.'
        end
    end

    if
        action == 'watch' or action == 'walk' or
        action == 'feed' or action == 'report'
    then
        if wish.days ~= 0 or wish.slot ~= 0 then
            return false, 'Unexpected care plan fields.'
        end
    elseif action ~= 'plan' then
        details = details or trainerDesk.view(player, state)
        -- Finbarr checks three individual slot keys for a date. All other
        -- confirmations bind to a single view of this character and bird.
        if action ~= 'date' and wish.days ~= details.view then
            return false, 'Stable details changed. Review the refreshed stable and confirm again.'
        end

        if action == 'buy' then
            return supplies.buy(player, arg, wish.slot)
        end

        local ok, message = trainerDesk.services(player, state, details, action, arg, wish.slot, wish.days)
        if ok ~= nil then
            return ok, message
        end
    end

    if not state.created then
        return false, 'There is no chocobo at this stable.'
    end

    if raising.retirement.hasHeldItems(player) then
        return false, 'Collect your remaining retirement items.'
    end

    if state.stage == raising.stage.ADULT_4 and action ~= 'retire' then
        return false, 'Your chocobo is ready to retire.'
    end

    local elapsed = math.floor((GetSystemTime() - state.created) / raising.dayLength)
    local due = math.min(elapsed, raising.lastDay()) >= state.last_update_age
    if action == 'report' and arg == 0 then
        if not due then
            return false, 'No new raising days to report.'
        end

        return report(player, state)
    end

    if due and state.stage ~= raising.stage.ADULT_4 then
        return false, 'Read the new report here or at the stable before giving care.'
    end

    if raising.getCondition(state, raising.conditions.RUN_AWAY) then
        return false, 'Your chocobo is away from the stable.'
    end

    if action == 'plan' then
        local trainer = raising.trainer
        if
            wish.slot < 0 or wish.slot > trainer.maxCarePlanSlot or
            wish.days < 1 or wish.days > trainer.maxCarePlanLength or
            not trainer.carePlanOffered(state, arg)
        then
            return false, 'That schedule is not available for your chocobo.'
        end

        trainer.setCarePlan(state, wish.slot, wish.days, arg)
        if not player:setChocoboRaisingInfo(state) then
            return false, 'Could not save your schedule.'
        end

        return true, string.format('Plan %d updated. The current locked plan stays in place.', wish.slot + 1)
    elseif
        action == 'feed' or action == 'force' or action == 'special' or
        action == 'meal' or action == 'forcemeal'
    then
        return feed(player, state, wish, details)
    elseif action == 'watch' and arg == 0 then
        return care(player, state, 0)
    elseif action == 'walk' and walkActions[arg] then
        return care(player, state, arg)
    end

    return trainerDesk.care(player, state, action, arg, wish.slot)
end

-- Claim before any item, energy or report changes. If the server stops in the
-- middle, a retry can acknowledge an interrupted visit but never spend twice.
stable.deliver = function(player, wish)
    if
        not atHome(player) or
        player:getID() ~= wish.char or
        wish.id <= lastClaim(player)
    then
        return nil
    end

    local old = player:getCharVar(blockVar)
    local block = math.floor(wish.id / blockSize)
    player:setCharVar(string.format(tailVar, block), wish.id % blockSize + 1)
    if block ~= old then
        player:setCharVar(blockVar, block)
        player:setCharVar(string.format(tailVar, old), 0)
    end

    local ok, accepted, text = pcall(apply, player, wish)
    if not ok then
        print(string.format('[app_stable] %s', accepted))
        return false, 'Visit interrupted. Check your stable and inventory before trying again.'
    end

    return accepted, text
end

-----------------------------------
-- The sheet retains offline characters without advancing their clocks.
-----------------------------------
local function readSheet()
    local file = io.open(stable.SHEET_PATH, 'rb')
    if not file then
        return
    end

    local lines = {}
    for line in file:lines() do
        table.insert(lines, (line:gsub('\r$', '')))
    end

    file:close()
    if lines[1] ~= 'V|1' or lines[#lines] ~= string.format('E|%d', #lines - 1) then
        return
    end

    for i = 2, #lines - 1 do
        local line = lines[i]
        local id, name, at, last, body = line:match('^C|(%d+)|([^|]+)|(%d+)|(%d+)|(.+)$')
        if id then
            rows[tonumber(id)] = { name = name, at = tonumber(at), last = tonumber(last), body = body }
        else
            local owner = tonumber(line:match('^[FX]|(%d+)|'))
            if owner and rows[owner] then
                rows[owner].body = string.format('%s\n%s', rows[owner].body, line)
            elseif line:match('^D|%d+|') then
                table.insert(results, line)
            end
        end
    end
end

local function sortedIds(entries)
    local ids = {}
    for id in pairs(entries) do
        table.insert(ids, id)
    end

    table.sort(ids)
    return ids
end

local function writeSheet()
    local lines = { 'V|1' }
    local count = 1
    local ids = sortedIds(rows)
    if #ids > 40 then
        table.sort(ids, function(a, b)
            return rows[a].at > rows[b].at or (rows[a].at == rows[b].at and a < b)
        end)

        for i = #ids, 41, -1 do
            rows[ids[i]] = nil
            ids[i] = nil
        end

        table.sort(ids)
    end

    for _, id in ipairs(ids) do
        local row = rows[id]
        table.insert(lines, string.format('C|%d|%s|%d|%.0f|%s', id, row.name, row.at, row.last, row.body))
        local _, foods = row.body:gsub('\n', '')
        count = count + foods + 1
    end

    local kept = {}
    for _, line in ipairs(results) do
        if rows[tonumber(line:match('^D|%d+|(%d+)|'))] then
            table.insert(lines, line)
            table.insert(kept, line)
        end
    end

    results = kept

    table.insert(lines, string.format('E|%d\n', count + #results))
    local file = io.open(stable.SHEET_PATH, 'wb')
    if file then
        local written = file:write(table.concat(lines, '\n'))
        local closed = file:close()
        dirty = not (written and closed)
    end
end

local function readStable(player)
    local active = enabled(player)
    local s = active and player:getChocoboRaisingInfo() or {}
    local fields =
    {
        active and 1 or 0, s.created or 0, s.stage or 0, s.last_update_age or 0, raising.dayLength, s.location or 0,
        clean(s.first_name), clean(s.last_name), s.color or 0, s.sex or 0, s.strength or 0, s.endurance or 0,
        s.discernment or 0, s.receptivity or 0, s.affection or 0, s.energy or 0, s.hunger or 0, s.conditions or 0,
        s.ability1 or 0, s.ability2 or 0, s.care_plan or 0, s.locked_plan or 0, s.personality or 0,
    }
    local details = active and trainerDesk.view(player, s) or { lines = {}, view = 0 }
    -- Both clients can buy supplies before delivering an egg.
    return s, fields, active and inventory(player) or {}, details
end

local function snapshot(player, last, now)
    local id, name = player:getID(), clean(player:getName())
    for other, row in pairs(rows) do
        if other ~= id and row.name:lower() == name:lower() then
            rows[other] = nil
            dirty = true
        end
    end

    local _, fields, foods, details = readStable(player)
    local body = { table.concat(fields, '|') }
    for _, item in ipairs(sortedIds(foods)) do
        table.insert(body, string.format('F|%d|%d|%d|%s', id, item, foods[item].count, foods[item].name))
    end

    for _, line in ipairs(details.lines) do
        table.insert(body, string.format('X|%d|%s', id, line))
    end

    -- A paired sheet always includes the counter, even before egg delivery.
    if fields[1] == 1 then
        for _, line in ipairs(supplies.lines(player)) do
            table.insert(body, string.format('X|%d|%s', id, line))
        end
    end

    local text = table.concat(body, '\n')
    local old = rows[id]
    if
        not old or old.name ~= name or old.last ~= last or
        old.body ~= text or now - old.at >= 300
    then
        rows[id] = { name = name, last = last, at = now, body = text }
        dirty = true
    end
end

-----------------------------------
-- Private Ashita exchange. Tokens are scoped to the sender and this actual
-- snapshot. The app's persistent Hub receipts are never used as command ids.
-----------------------------------
local command = { cmdprops = { permission = 0, parameters = 'sssssss' } }

local function visitState(state, fields)
    return string.format('%s|%d|%d', table.concat(fields, '|'), state.held_item or 0, state.walk_progress or 0)
end

local function reply(player, prefix, message)
    -- printToPlayer splits longer lines, leaving an untagged fragment in chat.
    local line = string.format('%s%s', prefix, clean(message))
    player:printToPlayer(line:sub(1, 148), xi.msg.channel.SYSTEM_3)
end

local function visit(player, action, token, arg, slot, days, client, extra)
    local id, now = player:getID(), GetSystemTime()
    local previous = visits[id]
    local query = action == 'show' or action == 'shop'
    local tag = (query and token or client) or '0'
    if #tag > 9 or not tag:match('^%d+$') then
        reply(player, 'xist|err|0|', 'Invalid request number.')
        return
    end

    if previous and now == previous.at then
        if not previous.warned then
            previous.warned = true
            reply(player, string.format('xist|err|%s|', tag), 'Wait a second and refresh your stable.')
        end

        return
    end

    if not atHome(player) then
        reply(player, string.format('xist|err|%s|', tag), 'Open the stable on your home world.')
        return
    end

    -- Consume the old view before attempting care, even when a save fails.
    local current = { at = now }
    visits[id] = current
    local state, fields, foods, details = readStable(player)
    local status, message = 0, ''
    if query and not arg then
        status = 2
    elseif
        extra or not (arg and slot and days) or
        #arg > 10 or #slot > 10 or #days > 10 or
        not arg:match('^%d+$') or not slot:match('^%d+$') or not days:match('^%d+$')
    then
        message = 'Invalid care request.'
    elseif
        not previous or not previous.token or token ~= previous.token or
        now < previous.at or now - previous.at >= 300 or
        previous.view ~= visitState(state, fields) or previous.guard ~= details.view or
        (action == 'feed' and (not foods[tonumber(arg)] or not previous.foods[tonumber(arg)] or
            foods[tonumber(arg)].count ~= previous.foods[tonumber(arg)].count))
    then
        message = 'This view has changed or expired. Check the refreshed stable.'
    elseif
        action == 'buy' and
        (not previous.prices or previous.prices[tonumber(arg)] ~= math.floor(tonumber(slot) / 100))
    then
        message = 'Open the counter and confirm the current price.'
    else
        local wish =
        {
            created = state.created or 0, action = action,
            arg = tonumber(arg), slot = tonumber(slot), days = tonumber(days),
        }
        local accepted
        accepted, message = apply(player, wish, state, details)
        if accepted then
            status = 1
            -- Refresh the paired sheet on the next tick without appending a
            -- phone result or touching an outstanding request's receipt.
            if online[id] then
                online[id] = 0
            end
        end

        state, fields, foods, details = readStable(player)
    end

    if nextToken == 0 then
        nextToken = math.randomInt(1, 999999999)
    end

    nextToken = nextToken % 999999999 + 1
    current.token = tostring(nextToken)
    current.view = visitState(state, fields)
    current.guard = details.view

    -- Ordinary care exchanges omit the catalog. An order must match the
    -- quote sent with its token, then pass the counter's live price check.
    if fields[1] == 1 and (action == 'shop' or action == 'buy') then
        current.prices = {}
        for _, line in ipairs(supplies.lines(player, current.prices)) do
            table.insert(details.lines, line)
        end
    end

    current.foods = foods

    -- The trainer limits both name parts together to 15 bytes. Also bound
    -- older imported names so the clock, stats and final tag always fit.
    fields[7] = fields[7]:sub(1, 15)
    fields[8] = fields[8]:sub(1, 15 - #fields[7])
    local header = string.format('xist|s|%s|%d|%s|%s', current.token, now, table.concat(fields, '|'), tag)
    if #header > 148 then
        reply(player, string.format('xist|err|%s|', tag), 'This stable record cannot fit in chat.')
        return
    end

    player:printToPlayer(header, xi.msg.channel.SYSTEM_3)
    local ids = sortedIds(foods)
    for _, item in ipairs(ids) do
        local prefix = string.format('xist|f|%s|%d|%d|', current.token, item, foods[item].count)
        reply(player, prefix, foods[item].name)
    end

    for _, line in ipairs(details.lines) do
        player:printToPlayer(string.format('xist|x|%s|%s', current.token, line), xi.msg.channel.SYSTEM_3)
    end

    reply(player, string.format('xist|e|%s|%d|%d|', current.token, #ids + #details.lines, status), message)
end

command.onTrigger = function(player, ...)
    local ok, err = pcall(visit, player, ...)
    if not ok then
        print(string.format('[app_stable] %s', err))
        reply(player, 'xist|err|0|', 'Visit interrupted. Refresh before giving care again.')
    end
end

xi.module.registerCommand('xistable', command)

-- The launcher replaces the pending list. Read only complete lines, and
-- take at most one request per character per tick, in Hub order.
local function readWishes()
    local pending = {}
    local file = io.open(stable.WISHES_PATH, 'rb')
    if not file then
        return pending
    end

    local data = file:read(256 * 1024) or ''
    file:close()
    for line in data:gmatch('([^\r\n]+)\r?\n') do
        local id, char, born, action, arg, slot, days, tail = line:match('^(%d+)|(%d+)|(%d+)|(%l+)|(%d+)|(%d+)|(%d+)(.*)$')
        local day = tail and tonumber(tail:match('^|(%d+)$'))
        id, char = tonumber(id), tonumber(char)
        if
            id and id > 0 and id < 9007199254740992 and online[char] and
            (tail == '' or day) and
            (not rows[char] or id > rows[char].last) and
            (not pending[char] or id < pending[char].id)
        then
            pending[char] =
            {
                id = id, char = char, created = tonumber(born), action = action, day = day,
                arg = tonumber(arg), slot = tonumber(slot), days = tonumber(days),
            }
        end
    end

    return pending
end

stable.tick = function()
    local now = GetSystemTime()
    if now < nextTick or (not next(online) and not dirty) then
        return
    end

    nextTick = now + 2
    if not loaded then
        readSheet()
        loaded = true
    end

    local wishes = readWishes()
    for id, nextCheck in pairs(online) do
        local player = GetPlayerByID(id)
        if not atHome(player) then
            visits[id] = nil
            online[id] = nil
        elseif wishes[id] or now >= nextCheck then
            if rows[id] and rows[id].name:lower() ~= player:getName():lower() then
                for i = #results, 1, -1 do
                    if tonumber(results[i]:match('^D|%d+|(%d+)|')) == id then
                        table.remove(results, i)
                    end
                end
            end

            local wish = wishes[id]
            local last = math.max(rows[id] and rows[id].last or 0, lastClaim(player))
            if wish then
                local accepted, text = stable.deliver(player, wish)
                if accepted == nil then
                    text = 'Already handled or interrupted. Check the stable before trying again.'
                end

                table.insert(results, string.format('D|%.0f|%d|%d|%s|%d', wish.id, id, accepted and 1 or 0, clean(text), now))
                while #results > 64 do
                    table.remove(results, 1)
                end

                last = math.max(last, wish.id)
                dirty = true
            end

            snapshot(player, last, now)
            online[id] = now + 15
        end
    end

    if dirty then
        writeSheet()
    end
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    visits[player:getID()] = nil
    if not (xi.test and xi.test.world) and atHome(player) then
        local name = player:getName()
        if #name >= 3 and #name <= 15 and name:match('^%a+$') then
            online[player:getID()] = 0
        end
    end

    return result
end)

m:addOverride('xi.server.onTimeServerTick', function()
    super()
    local ok, err = pcall(stable.tick)
    if not ok then
        print(string.format('[app_stable] %s', err))
    end
end)

return m
