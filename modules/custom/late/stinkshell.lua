-----------------------------------
-- The enabled Stinkshell add-on requests a world-local pearl on login.
-- No automatic equip, network requests or changes to player trades here.
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- A command and nothing else, so there is no Module:new here (see drop_subjob.lua).

local NAME       = 'Stinkshell'
local WORLD_ID   = '[Stink]LS'
local GREEN      = 0xF0F0 -- A, B, G, R
local GROUP_KEY  = 0x5354 -- distinguishes this pearl from ordinary green pearls in the add-on
local PEARL_RANK = 3      -- LSTYPE_LINKPEARL, including for GMs
local NOTICE     = xi.msg.channel.SYSTEM_3
local PUBLIC     = 'Stinkshell is public. The add-on and launcher share chat with other worlds, Discord, the app and the website.'

local function matches(item, id)
    if not item or item:getID() ~= xi.item.LINKPEARL or id <= 0 then
        return false
    end

    local ex = item:getExData()
    local c  = ex and ex.color
    return c and ex.groupId == id and ex.name == NAME and ex.groupKey == GROUP_KEY and ex.flag == PEARL_RANK and
        c.r == 0 and c.g == 15 and c.b == 0 and c.a == 15
end

local function request(player, action)
    local id = GetServerVariable(WORLD_ID)
    if id > 0 then
        for link, slot in ipairs({ xi.slot.LINK1, xi.slot.LINK2 }) do
            local item = player:getEquippedItem(slot)
            if matches(item, id) then
                if action == 'pearl' then
                    player:printToPlayer(string.format('Stinkshell is already equipped in Linkshell %d.', link), NOTICE)
                    player:printToPlayer(PUBLIC, NOTICE)
                end

                return id, link, item:getSlotID(), item:getLocationID()
            end
        end

        -- Visitors leave pearls behind when travelling. Check actual items in
        -- this world so that a genuinely lost pearl can be replaced.
        for bag = xi.inv.INVENTORY, xi.inv.RECYCLE_BIN do
            for _, item in ipairs(player:getItems(bag)) do
                if matches(item, id) then
                    if action == 'pearl' then
                        player:printToPlayer(PUBLIC, NOTICE)
                    end

                    if action ~= 'sync' then
                        if bag == xi.inv.RECYCLE_BIN then
                            player:printToPlayer('Recover your Stinkshell pearl from the Recycle Bin.', NOTICE)
                        elseif action == 'pearl' then
                            -- As with any linkpearl: no word at login about the bag it lies in, and it can be worn from other bags.
                            local where = bag == xi.inv.INVENTORY and '' or ' in another bag'
                            player:printToPlayer(string.format('You already have a Stinkshell pearl%s. Equip it in Linkshell 1 or 2.', where), NOTICE)
                        end
                    end

                    return id
                end
            end
        end
    end

    if action == 'sync' then
        return 0
    end

    if id < 0 then
        player:printToPlayer('Invalid Stinkshell ID. Ask the world host for help.', NOTICE)
        return 0
    end

    if player:getFreeSlotsCount() < 1 then
        player:printToPlayer('Free an inventory slot, then try !stinkshell again.', NOTICE)
        return 0
    end

    if id == 0 then
        -- Only a freshly registered shell may become this world's relay. Never
        -- join an existing private linkshell just because its name matches.
        id = BotMakeLinkshell and BotMakeLinkshell(NAME, GREEN) or 0
        if id <= 0 then
            player:printToPlayer('Could not create Stinkshell. The name may be taken. Ask the world host for help.', NOTICE)
            return 0
        end

        SetServerVariable(WORLD_ID, id)
        if GetServerVariable(WORLD_ID) ~= id then
            player:printToPlayer('Could not save the Stinkshell ID. Ask the world host for help.', NOTICE)
            return 0
        end
    end

    -- The standard addLinkpearl helper grants a pearlsack to GMs and looks up
    -- the shell by name. Give an ordinary marked pearl by world ID instead.
    local pearl = player:addItem({
        id     = xi.item.LINKPEARL,
        exdata =
        {
            groupId  = id,
            groupKey = GROUP_KEY,
            flag     = PEARL_RANK,
            name     = NAME,
            color    = { r = 0, g = 15, b = 0, a = 15 },
        },
    })

    if not matches(pearl, id) then
        player:printToPlayer('Could not add the pearl. Finish any open trade and try !stinkshell again.', NOTICE)
        return 0
    end

    player:printToPlayer(PUBLIC, NOTICE)
    player:printToPlayer('Equip the green Stinkshell pearl in Linkshell 1 (/l) or Linkshell 2 (/l2). Unequip it to stop using that slot for Stinkshell.', NOTICE)
    return id
end

local command = {}
command.cmdprops = { permission = 0, parameters = 's' }

command.onTrigger = function(player, action)
    if BotIsBot and BotIsBot(player:getID()) then
        return
    end

    action = string.lower(action or '')
    if action == '' then
        action = 'pearl'
    end

    if action ~= 'pearl' and action ~= 'sync' and action ~= 'login' then
        player:printToPlayer('Use !stinkshell to request a green Stinkshell linkpearl.', NOTICE)
        return
    end

    -- An unequipped pearl still pins the world ID for later equipment packets.
    -- Sync is read-only. Only the requesting character receives this reply.
    local id, link, index, bag = request(player, action)
    local reply = string.format('stinkslot:%d|%d|%d', link or 0, index or 0, id)
    if bag and bag ~= xi.inv.INVENTORY then
        -- A pearl can be worn from another bag (Mog Satchel): name the bag.
        reply = string.format('%s|%d', reply, bag)
    end

    player:printToPlayer(reply, xi.msg.channel.SYSTEM_1)
end

xi.module.registerCommand('stinkshell', command)
