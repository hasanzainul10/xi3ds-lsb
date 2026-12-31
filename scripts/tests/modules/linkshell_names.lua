-----------------------------------
-- XI: Forever Offline (2026-12-24, Hasuko: the linkshell "LimbusCompany" showed as "LimbusComp" and a row of apostrophes)
-- A linkshell's name is packed six bits to a letter. With p, F or V followed by a, b or c as letters 2-3, 6-7, 10-11
-- or 14-15, one packed byte is zero, and EncodeStringLinkshell copied the packed name as a C string: everything after
-- that byte, the end mark too, was left as zeros.
-- Covers: src/common/utils.cpp (EncodeStringLinkshell), src/map/linkshell.cpp (LoadLinkshell)
-----------------------------------
describe('Linkshell names', function()
    ---@type CClientEntityPair
    local player

    before_each(function()
        player = xi.test.world:spawnPlayer()
    end)

    -- makes the linkshell, checks the name on the shell, then throws it away so the name is free for the next run
    local function keepsItsName(name)
        player:addItem(xi.item.NEW_LINKSHELL)
        local slot = assert(player:getItemInvSlot(xi.item.NEW_LINKSHELL, 1))
        player.actions:linkshellActive(slot, 1, true, name)

        local shell = player:getStorageItem(xi.inv.INVENTORY, slot, 255)
        assert(shell and shell:getID() == xi.item.LINKSHELL, name .. ': the linkshell was not created')

        local onShell = shell:getSignature()
        player.actions:dropItem(xi.inv.INVENTORY, slot, 1)

        assert(onShell == name, string.format('the shell of %s is named "%s"', name, tostring(onShell)))
    end

    it('keeps a name with p and a as letters 10 and 11', function()
        keepsItsName('LimbusCompany')
    end)

    it('keeps a name with p and a as letters 2 and 3', function()
        keepsItsName('Spartans')
    end)

    it('keeps a name with V and c as letters 6 and 7', function()
        keepsItsName('HelloVcShell')
    end)

    it('keeps a name with F and b as letters 14 and 15', function()
        keepsItsName('ThirteenLetteFb')
    end)

    it('keeps a name that never packed to a zero byte', function()
        keepsItsName('PlainShellName')
    end)
end)
