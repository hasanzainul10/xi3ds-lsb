-----------------------------------
-- Treasure caskets: Take all (2026-12-23, Rambo Commando and Nyssara Veylith; Hurami: yes).
-- Touching an open (or unlocked) casket asks first: Take all, or Choose (a list of what is inside, one pick at a time).
-- A locked casket still has to be opened by its combination. In the areas whose caskets the server makes itself
-- (custom/lua/extra_caskets.lua) everything already comes out at once.
-- What you can't take (a full bag, a temporary item you already hold) stays in the casket.
-- (2026-12-26) What your XITrove's Auto-store drops takes goes there, also with a full bag.
--
-- (2026-12-26, Jaymz, Xombie, krazy: Choose showed the items, but none could be picked) Choose used to open the game's
-- own window once the menu was answered. The server only knows which casket a window belongs to while the touch
-- itself is being handled: when a touch ends without a window (ours ends with the menu), 0x01a_action.cpp clears it.
-- So that window belonged to no casket, and its answer went to the area's script, which does nothing with it.
-- Choose is now a list of its own: the items by name, a pick hands that one over, and the list comes back with what
-- is left until you leave it. Nothing here opens the game's window any more.
-- The same touch never reached Tetra Master's card either (lua/tetramaster.lua sits inside this override), so no
-- casket has held a card since v0.5.8: both ways now roll it when the casket opens.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/caskets')
-----------------------------------
local m = Module:new('casket_take_all')

local CLOSED, OPEN  = 1, 2                          -- [caskets]SPAWNSTATUS
local TEMPORARY     = 1                             -- [caskets]LOOT_TYPE
local MAX_DISTANCE  = 10                            -- you still have to stand by it when you answer
local MENU_BYTES    = 148                           -- a menu is one chat packet (GP_SERV_COMMAND_CHAT_STD Mes[150])
local PICK_TITLE    = 'Take which?'
local LEAVE         = 'Leave the rest'

-- the game gives these by the 33 (scripts/globals/caskets.lua multipleItems)
local BULK = set{
    xi.item.HANDFUL_OF_STONE_ARROWHEADS,
    xi.item.HANDFUL_OF_BONE_ARROWHEADS,
    xi.item.HANDFUL_OF_BRONZE_BOLT_HEADS,
    xi.item.HANDFUL_OF_MYTHRIL_BOLT_HEADS,
    xi.item.HANDFUL_OF_DARKSTEEL_BOLT_HEADS,
    xi.item.HANDFUL_OF_SILVER_ARROWHEADS,
    xi.item.BAG_OF_YAGUDO_FLETCHINGS,
    xi.item.HANDFUL_OF_PLATINUM_ARROWHEADS,
}

local function slots(npc)
    local temporary = npc:getLocalVar('[caskets]LOOT_TYPE') == TEMPORARY
    return temporary, temporary and '[caskets]TEMP' or '[caskets]ITEM', temporary and 3 or 4
end

local function countLeft(npc)
    local _, key, last = slots(npc)
    local left = 0
    for slot = 1, last do
        if npc:getLocalVar(key .. slot) > 0 then
            left = left + 1
        end
    end

    return left
end

-- An unlocked casket that is standing there and belongs to this player's party
local function takeable(player, npc)
    local status = npc:getLocalVar('[caskets]SPAWNSTATUS')
    return (status == CLOSED or status == OPEN) and
        npc:getLocalVar('[caskets]LOCKED') == 0 and
        npc:getLocalVar('[caskets]PARTYID') == player:getLeaderID()
end

-- The same casket, still there and within reach: another one can stand in its place by the time the player answers
local function stillThere(player, chestId, spawned)
    local chest = GetNPCByID(chestId)
    if
        chest and
        chest:getLocalVar('[caskets]SPAWNTIME') == spawned and
        takeable(player, chest) and
        player:checkDistance(chest) <= MAX_DISTANCE
    then
        return chest
    end
end

local function say(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function announce(player, message, itemId)
    for _, member in pairs(player:getAlliance()) do
        if member:getZoneID() == player:getZoneID() then
            member:messageName(message, player, itemId, 0, 0, 0, nil)
        end
    end
end

-- "flask_of_eye_drops" -> "Flask of eye drops"
local function nameOf(itemId)
    local name
    pcall(function()
        name = GetReadOnlyItem(itemId):getName()
    end)

    if type(name) ~= 'string' or name == '' then
        return string.format('Item %d', itemId)
    end

    name = string.gsub(name, '_', ' ')

    return string.upper(string.sub(name, 1, 1)) .. string.sub(name, 2)
end

-- The same fade out as the game's own removeChest (local to scripts/globals/caskets.lua)
local function remove(npc)
    npc:clearTimerQueue()
    npc:setUntargetable(true)
    npc:entityAnimationPacket(xi.animationString.STATUS_DISAPPEAR)
    npc:timer(2000, function(chest)
        chest:setAnimationSub(0, false)
        chest:setStatus(xi.status.DISAPPEAR)
        chest:resetLocalVars()
    end)
end

-- The lid goes up, as when the game's own window opens (with its Records of Eminence count)
local function open(player, npc)
    if npc:getLocalVar('[caskets]SPAWNSTATUS') == CLOSED then
        npc:setAnimationSub(1)
        npc:setLocalVar('[caskets]SPAWNSTATUS', OPEN)
        pcall(function()
            if player:getEminenceProgress(4019) then
                xi.roe.onRecordTrigger(player, 4019)
            end
        end)
    end
end

-- What an open casket gives once on top of its items: the gil and the potion (lua/casket_tweaks.lua) and Tetra
-- Master's card (lua/tetramaster.lua). Each of them keeps its own "already given" mark on the casket.
local function extras(player, npc)
    if xi.caskets.payExtras then
        xi.caskets.payExtras(player, npc)
    end

    if xi.caskets.rollCard then
        xi.caskets.rollCard(player, npc)
    end
end

-- One item out of the casket. 'taken', or why not: 'empty', 'held' (a temporary item you already carry), 'full'
-- (your bag) or 'refused' (the game said no and has told the player why, a Rare item you own for one).
local function takeSlot(player, npc, slot)
    local ID = zones[player:getZoneID()]
    local temporary, key = slots(npc)
    local itemId = npc:getLocalVar(key .. slot)

    if itemId == 0 then
        return 'empty', 0
    end

    if temporary then
        if player:hasItem(itemId, xi.inv.TEMP_ITEMS) then
            return 'held', itemId
        elseif not player:addTempItem(itemId) then
            -- The native temporary grant returns false without a player-facing error.
            player:messageSpecial(ID.text.ITEM_CANNOT_BE_OBTAINED, itemId)
            return 'refused', itemId
        end

        npc:setLocalVar(key .. slot, 0)
        announce(player, ID.text.PLAYER_OBTAINS_TEMP_ITEM, itemId)

        return 'taken', itemId
    end

    -- (2026-12-26) to the opener's XITrove, when their Auto-store drops takes it: no room in the bag is needed
    if xi.caskets.storeLoot(player, itemId, BULK[itemId] and 33 or 1) then
        npc:setLocalVar(key .. slot, 0)
        announce(player, ID.text.PLAYER_OBTAINS_ITEM, itemId)

        return 'taken', itemId
    end

    if player:getFreeSlotsCount() == 0 then
        return 'full', itemId
    elseif not player:addItem(itemId, BULK[itemId] and 33 or 1) then
        return 'refused', itemId
    end

    npc:setLocalVar(key .. slot, 0)
    announce(player, ID.text.PLAYER_OBTAINS_ITEM, itemId)

    return 'taken', itemId
end

local function takeAll(player, npc)
    local ID = zones[player:getZoneID()]
    local _, _, last = slots(npc)

    open(player, npc)

    local full = false
    local held = {}
    for slot = 1, last do
        local result, itemId = takeSlot(player, npc, slot)
        if result == 'held' then
            held[#held + 1] = nameOf(itemId)
        elseif result == 'full' then
            if not full then
                player:messageSpecial(ID.text.ITEM_CANNOT_BE_OBTAINED, itemId)
            end

            full = true
        end
    end

    -- (2026-12-26, Jaymz: an item "stuck" in the casket, and nothing said which or why)
    if #held > 0 then
        player:messageSpecial(ID.text.ALREADY_POSSESS_TEMP)
        say(player, 'Still in the casket, because you already carry one: ' .. table.concat(held, ', ') .. '.')
    end

    extras(player, npc)

    if countLeft(npc) == 0 then
        remove(npc)
    end
end

-- The list's labels: every one fits the one packet, and no two are the same (the answer comes back as the label)
local function labelsFor(names)
    local fixed = #PICK_TITLE + 2 + #LEAVE + 2

    local function build(limit)
        local seen, labels, used = {}, {}, fixed
        for index, name in ipairs(names) do
            local label = name
            if limit and #label > limit then
                label = string.sub(label, 1, limit - 2) .. '..'
            end

            seen[label] = (seen[label] or 0) + 1
            if seen[label] > 1 then
                label = string.format('%s (%d)', label, seen[label])
            end

            labels[index] = label
            used = used + #label + 2
        end

        return labels, used
    end

    local labels, used = build(nil)
    if used > MENU_BYTES then
        -- an even share each, less the quotes and the room a " (2)" needs
        labels = build(math.floor((MENU_BYTES - fixed) / #names) - 2 - 4)
    end

    return labels
end

local showList

-- Leaving the list: what is left stays in the casket, and the casket asks again at the next touch
local function leave(player)
    return
end

local function pick(player, chestId, spawned, slot, itemId)
    local chest = stillThere(player, chestId, spawned)
    if chest == nil then
        say(player, 'The casket is no longer within reach.')
        return
    end

    -- someone else of the party may have taken it since the list was shown: then just show what is left
    local _, key = slots(chest)
    if chest:getLocalVar(key .. slot) == itemId then
        local ID = zones[player:getZoneID()]
        local result = takeSlot(player, chest, slot)
        if result == 'held' then
            player:messageSpecial(ID.text.ALREADY_POSSESS_TEMP)
        elseif result == 'full' then
            player:messageSpecial(ID.text.ITEM_CANNOT_BE_OBTAINED, itemId)
        end
    end

    if countLeft(chest) == 0 then
        remove(chest)
    else
        showList(player, chestId, spawned)
    end
end

-- What is left in the casket, by name. One menu closes before the next opens, hence the short wait.
showList = function(player, chestId, spawned)
    player:timer(100, function(chooser)
        local chest = stillThere(chooser, chestId, spawned)
        if chest == nil then
            return
        end

        local _, key, last = slots(chest)
        local rows, names = {}, {}
        for slot = 1, last do
            local itemId = chest:getLocalVar(key .. slot)
            if itemId > 0 then
                rows[#rows + 1]   = { slot = slot, itemId = itemId }
                names[#names + 1] = nameOf(itemId)
            end
        end

        if #rows == 0 then
            return
        end

        local options = {}
        for index, label in ipairs(labelsFor(names)) do
            local row = rows[index]
            options[index] =
            {
                label,
                function(picker)
                    pick(picker, chestId, spawned, row.slot, row.itemId)
                end,
            }
        end

        options[#options + 1] = { LEAVE, leave }

        chooser:customMenu({ title = PICK_TITLE, options = options })
    end)
end

m:addOverride('xi.caskets.onTrigger', function(player, npc)
    if not takeable(player, npc) then
        return super(player, npc)
    end

    xi.caskets.prepareTemporaryDrops(npc, player:getZoneID())
    if xi.caskets.checkContents then
        xi.caskets.checkContents(player, npc)
    end

    -- Nothing rolled yet (casket_tweaks.lua not loaded), or a golden casket that holds only gil: the game's own way
    local count = countLeft(npc)
    if count == 0 then
        return super(player, npc)
    end

    local chestId = npc:getID()
    local spawned = npc:getLocalVar('[caskets]SPAWNTIME')

    player:customMenu({
        title   = string.format('Treasure casket: %d item%s', count, count == 1 and '' or 's'),
        options =
        {
            {
                'Take all',
                function(playerArg)
                    local chest = stillThere(playerArg, chestId, spawned)
                    if chest then
                        takeAll(playerArg, chest)
                    else
                        say(playerArg, 'The casket is no longer within reach.')
                    end
                end,
            },
            {
                'Choose',
                function(playerArg)
                    local chest = stillThere(playerArg, chestId, spawned)
                    if chest then
                        open(playerArg, chest)
                        extras(playerArg, chest)
                        showList(playerArg, chestId, spawned)
                    else
                        say(playerArg, 'The casket is no longer within reach.')
                    end
                end,
            },
        },
    })
end)

return m
