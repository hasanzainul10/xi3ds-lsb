-----------------------------------
-- A requested bot pearl uses the ordinary request, listing and confirmation handlers.
-- Two test clients exercise the same transaction with a real linkshell and item metadata.
-----------------------------------
describe('Module: bot linkpearl trade', function()
    local member
    local guest
    local ownerSlot
    local shellId
    local spareSlot
    local shellName = 'BotPearlTrade'

    before_each(function()
        member = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        guest = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        guest:setPos(member:getXPos(), member:getYPos(), member:getZPos())

        member:addItem(xi.item.NEW_LINKSHELL)
        ownerSlot = assert(member:getItemInvSlot(xi.item.NEW_LINKSHELL, 1))
        member.actions:linkshellActive(ownerSlot, 2, true, shellName)
        assert(member:addLinkpearl(shellName, false))
        local worn = assert(member:getItemInvSlot(xi.item.LINKPEARL, 1))
        member.actions:linkshellActive(worn, 2, true)
        shellId = member:getLinkshellId(2)
        assert(shellId ~= 0)

        assert(member:addLinkpearl(shellName, false))
        spareSlot = nil
        for slot = 1, member:getContainerSize(xi.inv.INVENTORY) do
            local item = member:getStorageItem(xi.inv.INVENTORY, slot, 255)
            if slot ~= worn and item and item:getID() == xi.item.LINKPEARL then
                spareSlot = slot
                break
            end
        end

        assert(spareSlot)
    end)

    after_each(function()
        member.actions:dropItem(xi.inv.INVENTORY, ownerSlot, 1)
    end)

    it('keeps the worn pearl and delivers the same linkshell only after confirmation', function()
        assert(BotTradePearl(member:getID(), guest:getID(), shellId, 'invite') == 'away', 'a human cannot be the bot')
        member.actions:tradeRequest(guest)
        guest.actions:tradeAccept()
        member.actions:tradeOffer(1, spareSlot, xi.item.LINKPEARL, 1)
        member.actions:tradeMake()
        guest.assert.no:hasItem(xi.item.LINKPEARL)
        guest.actions:tradeMake()

        assert(member:getLinkshellId(2) == shellId and member:getItemCount(xi.item.LINKPEARL) == 1)
        assert(guest:getItemCount(xi.item.LINKPEARL) == 1)
        guest.actions:linkshellActive(assert(guest:getItemInvSlot(xi.item.LINKPEARL, 1)), 1, true)
        assert(guest:getLinkshellId(1) == shellId)
    end)

    it('keeps the recipient empty on cancel', function()
        member.actions:tradeRequest(guest)
        guest.actions:tradeAccept()
        member.actions:tradeOffer(1, spareSlot, xi.item.LINKPEARL, 1)
        guest.actions:tradeCancel()
        guest.assert.no:hasItem(xi.item.LINKPEARL)
        assert(member:getLinkshellId(2) == shellId)
        assert(member:getItemCount(xi.item.LINKPEARL) == 2)
    end)
end)
