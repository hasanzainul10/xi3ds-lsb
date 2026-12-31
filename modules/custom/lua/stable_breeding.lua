-----------------------------------
-- Finbarr's inventory exchange for the XIFO stable.
-----------------------------------
require('scripts/globals/hobbies/chocobo_raising/breeding')

local stable   = {}
local breeding = xi.chocoboRaising.breeding
local plans    = { 'Gourmet', 'Sports', 'Hiking', 'Jeuno Tour' }
local roles    =
{
    [xi.item.VCS_HONEYMOON_TICKET] = 'ticket',
    [xi.item.CHOCOCARD_M         ] = 'sire',
    [xi.item.CHOCOCARD_F         ] = 'dam',
}

-- Select a particular card, including its genes, even when names coincide.
-- Keep slots in the low byte so distinct inventory slots never alias.
local function exchangeItems(player)
    local items = {}
    for _, item in ipairs(player:getItems(xi.inv.INVENTORY)) do
        local id   = item:getID()
        local role = roles[id]
        if role then
            local raw   = item:getExDataRaw()
            local stamp = id
            for i = 0, 23 do
                stamp = (stamp * 257 + (raw[i] or 0)) % 8388607
            end

            local slot = item:getSlotID()
            local key  = stamp * 256 + slot
            items[key] =
            {
                id   = id,
                role = role,
                slot = slot,
                data = item:getExData(),
            }
        end
    end

    return items
end

stable.lines = function(player)
    local ready = player:getCharVar(breeding.eggReadyVar)
    local lines = { string.format('romance|%d|%d|%d|Finbarr', breeding.ticketPrice, ready, math.min(player:getGil(), 2147483647)) }
    for key, item in pairs(exchangeItems(player)) do
        local d = item.data
        if item.role == 'ticket' then
            local plan = d.plan or xi.chocoboRaising.honeymoonPlan.GOURMET
            if plans[plan] then
                table.insert(lines, string.format('ticket|%d|%d|%d|%s', key, plan, item.slot, plans[plan]))
            end
        else
            local name = string.gsub(d.name or '', '[^%w -]', '')
            table.insert(lines, string.format('%s|%d|%d|%d|%s', item.role, key, d.color or 0, item.slot, name))
        end
    end

    table.sort(lines)
    return lines
end

stable.apply = function(player, action, arg, slot, days)
    local pending = breeding.pendingEgg(player)
    if action == 'claim' then
        if
            slot ~= 0 or
            not pending or
            arg ~= player:getCharVar(breeding.eggReadyVar) or
            not pending.ready
        then
            return false, 'No matching egg is ready at Finbarr.'
        end

        if not breeding.collectEgg(player, pending) then
            return false, 'Make room in Inventory. Finbarr still has your egg.'
        end

        return true, 'Collected the bred egg from Finbarr.'
    end

    if pending then
        return false, 'Collect the pending egg before another honeymoon.'
    end

    if action == 'ticket' then
        if
            slot ~= breeding.ticketPrice or
            not plans[arg] or
            not breeding.purchaseTicket(player, arg)
        then
            return false, 'Check gil, Inventory space and any existing honeymoon ticket.'
        end

        return true, string.format('Bought a %s honeymoon ticket for %d gil.', plans[arg], breeding.ticketPrice)
    end

    if action ~= 'date' then
        return false, 'Unknown honeymoon request.'
    end

    local items  = exchangeItems(player)
    local ticket = items[arg]
    local sire   = items[slot]
    local dam    = items[days]
    if
        not ticket or ticket.role ~= 'ticket' or
        not sire or sire.role ~= 'sire' or
        not dam or dam.role ~= 'dam'
    then
        return false, 'The ticket or one of the two Chococards changed. Choose again.'
    end

    local plan = ticket.data.plan or xi.chocoboRaising.honeymoonPlan.GOURMET
    if not plans[plan] then
        return false, 'Invalid honeymoon plan.'
    end

    local egg   = xi.chocoboRaising.breedEgg(sire.data, dam.data, plan)
    local taken = {}
    for _, item in ipairs({ ticket, sire, dam }) do
        if not player:delItemAt(item.id, 1, xi.inv.INVENTORY, item.slot) then
            local restored = true
            for _, prior in ipairs(taken) do
                if not player:addItem({ id = prior.id, exdata = prior.data }) then
                    restored = false
                end
            end

            if not restored then
                return false, 'Exchange failed. Contact a GM to restore missing trade items.'
            end

            return false, 'Exchange cancelled. The selected items could not be traded.'
        end

        table.insert(taken, item)
    end

    breeding.storeDate(player, plan, egg)
    return true, 'Honeymoon booked. Collect your egg after the next JST midnight.'
end

return stable
