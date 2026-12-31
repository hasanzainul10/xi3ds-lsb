-----------------------------------
-- Exercise the native pearl, equip packets and private sync reply in xi_test.
-----------------------------------
local reader = require('scripts.tests.helpers.packet_reader')

describe('Module: Stinkshell linkpearl', function()
    local owner
    local shellSlot
    local shellId

    before_each(function()
        -- Use a disposable shell. Do not touch the world's Stinkshell row or variable.
        owner = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        owner:addItem(xi.item.NEW_LINKSHELL)
        shellSlot = assert(owner:getItemInvSlot(xi.item.NEW_LINKSHELL, 1))
        owner.actions:linkshellActive(shellSlot, 1, true, 'StinkLocalTest')
        local shell = owner:getStorageItem(xi.inv.INVENTORY, shellSlot, 255)
        assert(shell:getID() == xi.item.LINKSHELL)
        shellId = shell:getExData().groupId
        assert(shellId > 0)

        local get = GetServerVariable
        stub('GetServerVariable', function(key)
            if key == '[Stink]LS' then
                return shellId
            end

            return get(key)
        end)
    end)

    after_each(function()
        owner.actions:dropItem(xi.inv.INVENTORY, shellSlot, 1)
    end)

    local function request(player, action, link, index, id)
        player.packets:clear()
        xi.commands.stinkshell.onTrigger(player, action)
        local expected = string.format('stinkslot:%d|%d|%d', link, index, id)
        local found    = 0
        for _, packet in ipairs(player.packets:getIncoming()) do
            if packet.type == 0x017 and packet.data[4] == xi.msg.channel.SYSTEM_1 then
                local message = reader.readString(packet.data, 23, packet.size - 23)
                if message == expected then
                    found = found + 1
                end
            end
        end

        assert(found == 1, string.format('expected one private reply %s', expected))
    end

    it('lets a visitor wear the marked green pearl in either slot', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        player:setCharVar('COOP_GUEST', 1)
        local count = player:getItemCount(xi.item.LINKPEARL)
        request(player, 'sync', 0, 0, 0)
        assert(player:getItemCount(xi.item.LINKPEARL) == count)
        request(player, 'login', 0, 0, shellId)
        request(player, 'login', 0, 0, shellId)
        assert(player:getItemCount(xi.item.LINKPEARL) == count + 1)
        assert(player:getLinkshellId(1) == 0 and player:getLinkshellId(2) == 0)

        local index
        for _, item in ipairs(player:getItems(xi.inv.INVENTORY)) do
            if item:getID() == xi.item.LINKPEARL and item:getExData().groupId == shellId then
                index = item:getSlotID()
                assert(item:getExData().name == 'Stinkshell')
                local raw = item:getExDataRaw()
                assert(reader.readU16(raw, 4) == 0x5354 and reader.readU16(raw, 6) == 0xF0F0)
                assert(raw[8] == 3)
                local signature = { 0xB5, 0x42, 0x4E, 0x2D, 0x32, 0x05, 0x30, 0xCF }
                for i, byte in ipairs(signature) do
                    assert(raw[8 + i] == byte, 'linkshell name encoding differs from add-on')
                end
            end
        end

        assert(index)
        for link = 1, 2 do
            player.actions:linkshellActive(index, link, true)
            assert(player:getLinkshellId(link) == shellId)
            request(player, 'sync', link, index, shellId)
            request(player, 'login', link, index, shellId)
            player.actions:linkshellActive(index, link, false)
            request(player, 'sync', 0, 0, shellId)
        end

        assert(player:getItemCount(xi.item.LINKPEARL) == count + 1)
    end)

    it('keeps one Satchel pearl inactive until it returns to Inventory', function()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        p:changeContainerSize(xi.inv.MOG_SATCHEL, 30)
        request(p, 'login', 0, 0, shellId)
        local index = assert(p:findItem(xi.item.LINKPEARL, xi.inv.INVENTORY)):getSlotID()
        p.actions:moveItem(xi.inv.INVENTORY, index, xi.inv.MOG_SATCHEL, 1)
        local stored = assert(p:findItem(xi.item.LINKPEARL, xi.inv.MOG_SATCHEL))
        request(p, 'login', 0, 0, shellId)
        request(p, 'sync', 0, 0, shellId)
        assert(p:getItemCount(xi.item.LINKPEARL) == 1)
        p.actions:moveItem(xi.inv.MOG_SATCHEL, stored:getSlotID(), xi.inv.INVENTORY, 1)
        index = assert(p:findItem(xi.item.LINKPEARL, xi.inv.INVENTORY)):getSlotID()
        p.actions:linkshellActive(index, 2, true)
        request(p, 'sync', 2, index, shellId)
        p.actions:linkshellActive(index, 2, false)
    end)

    it('gives a GM a linkpearl without minting a pearlsack', function()
        local gm     = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        local pearls = gm:getItemCount(xi.item.LINKPEARL)
        local sacks  = gm:getItemCount(xi.item.PEARLSACK)
        gm:setGMLevel(3)
        request(gm, 'pearl', 0, 0, shellId)
        gm:setGMLevel(0)
        assert(gm:getItemCount(xi.item.LINKPEARL) == pearls + 1)
        assert(gm:getItemCount(xi.item.PEARLSACK) == sacks)
    end)
end)
