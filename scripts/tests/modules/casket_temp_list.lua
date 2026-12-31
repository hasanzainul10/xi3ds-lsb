-----------------------------------
-- Exercise both chat callbacks and the temporary inventory packets without sorting.
-----------------------------------
local ffi = require('ffi')
local reader = require('scripts.tests.helpers.packet_reader')

describe('Blue casket temporary choices', function()
    local player
    local chest
    local account

    local function tick()
        xi.test.world:skipTime(1)
        xi.test.world:tick()
    end

    local function choose(label)
        local line
        for _, packet in ipairs(player.packets:getIncoming()) do
            if packet.type == 0x017 and packet.data[4] == 12 then
                line = reader.readString(packet.data, 23, math.min(150, packet.size - 23))
            end
        end

        assert(line and line:find('"' .. label .. '"', 1, true), 'missing ' .. label .. ' in ' .. tostring(line))
        local title = assert(line:match('^"([^"]+)"'))
        local text = string.format('GMTELL(_CUSTOM_MENU): Question(%s): Result (%s)', title, label)
        local size = math.ceil((21 + #text + 1) / 4) * 4
        local reply = ffi.new('uint8_t[?]', size)
        reply[4] = 3
        ffi.copy(reply + 6, '_CUSTOM_MENU', 12)
        ffi.copy(reply + 21, text, #text)
        player.packets:clear()
        player.packets:send(0x0B6, reply, size)
        tick()
        tick()
    end

    local function checkGrant(item)
        local slot, complete
        for _, packet in ipairs(player.packets:getIncoming()) do
            if packet.type == 0x020 and packet.data[14] == xi.inv.TEMP_ITEMS and reader.readU16(packet.data, 12) == item then
                slot = packet.data[15]
            elseif slot and packet.type == 0x01D and packet.data[4] == 1 then
                complete = true
            end
        end

        assert(player:hasItem(item, xi.inv.TEMP_ITEMS), 'not in temporary inventory')
        assert(slot and slot > 0 and complete, 'missing temporary slot or completion packet')
        return slot
    end

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
        chest = GetNPCByID(17187467)
        chest:resetLocalVars()
        chest:setPos(player:getPos())
        chest:setStatus(xi.status.NORMAL)
        chest:setLocalVar('[caskets]SPAWNSTATUS', 2)
        chest:setLocalVar('[caskets]LOOT_TYPE', 1)
        chest:setLocalVar('[caskets]PARTYID', player:getLeaderID())
        chest:setLocalVar('[caskets]ITEMS_SET', 1)
        chest:setLocalVar('[caskets]GIL_PAID', 1)
        chest:setLocalVar('[caskets]TEMP1', xi.item.POTION)
        chest:setLocalVar('[caskets]TEMP3', xi.item.ETHER)
    end)

    after_each(function()
        if account then
            XiTroveTest.cleanAccount(account)
            XiTroveTest.reset()
            account = nil
        end

        chest:clearTimerQueue()
        chest:resetLocalVars()
        chest:setStatus(xi.status.DISAPPEAR)
    end)

    for _, auto in ipairs({ 0, 7 }) do
        it('takes one Necropolis reward before sorting, XITrove drops = ' .. auto, function()
            chest:resetLocalVars()
            chest:setStatus(xi.status.DISAPPEAR)
            player:gotoZone(xi.zone.THE_ELDIEME_NECROPOLIS)
            XiTroveTest.reset()
            XiTroveTest.setEnabled(true)
            XiTroveTest.coopGuestTable(false)
            assert(XiTroveInfo(player).ok)
            account = XiTroveTest.accid(player)
            XiTroveCraft(player, auto)
            chest = assert(GetNPCByID(17576280))
            chest:resetLocalVars()
            chest:setPos(player:getPos())
            chest:setStatus(xi.status.NORMAL)
            chest:setLocalVar('[caskets]SPAWNSTATUS', 1)
            chest:setLocalVar('[caskets]LOOT_TYPE', 1)
            chest:setLocalVar('[caskets]PARTYID', player:getLeaderID())
            chest:setLocalVar('[caskets]ITEMS_SET', 1)
            chest:setLocalVar('[caskets]TEMP1', xi.item.DUSTY_ELIXIR)
            chest:setLocalVar('[caskets]TEMP2', xi.item.LUCID_POTION_I)
            chest:setLocalVar('[caskets]TEMP3', xi.item.DAEDALUS_WING)
            local before = player:getFreeSlotsCount(xi.inv.TEMP_ITEMS)
            player.packets:clear()
            xi.caskets.onTrigger(player, chest)
            tick()
            choose('Choose')
            assert(player:getFreeSlotsCount(xi.inv.TEMP_ITEMS) == before)
            choose('Lucid potion i')
            local slot = checkGrant(xi.item.LUCID_POTION_I)
            assert(player:getFreeSlotsCount(xi.inv.TEMP_ITEMS) == before - 1)
            assert(chest:getLocalVar('[caskets]TEMP1') == xi.item.DUSTY_ELIXIR)
            assert(chest:getLocalVar('[caskets]TEMP3') == xi.item.DAEDALUS_WING)
            assert(#XiTroveTest.troveRows(account) == 0)
            choose('Leave the rest')
            player:setHP(1)
            player.actions:useItem(player, slot, xi.inv.TEMP_ITEMS)
            for _ = 1, 7 do
                tick()
            end

            assert(player:getHP() > 1, 'selected potion did not heal')
            assert(not player:hasItem(xi.item.LUCID_POTION_I, xi.inv.TEMP_ITEMS))
        end)
    end

    it('sends each chosen temporary slot and a completion packet without sorting', function()
        player.packets:clear()
        xi.caskets.onTrigger(player, chest)
        tick()
        choose('Choose')
        choose('Ether')
        local first = checkGrant(xi.item.ETHER)
        assert(chest:getLocalVar('[caskets]TEMP1') == xi.item.POTION)
        assert(not player:hasItem(xi.item.POTION, xi.inv.TEMP_ITEMS))
        choose('Potion')
        assert(checkGrant(xi.item.POTION) ~= first)
    end)

    it('keeps a duplicate in the chest and offers the next choice', function()
        assert(player:addTempItem(xi.item.POTION))
        player.packets:clear()
        xi.caskets.onTrigger(player, chest)
        tick()
        choose('Choose')
        choose('Potion')
        assert(chest:getLocalVar('[caskets]TEMP1') == xi.item.POTION)
        choose('Ether')
        checkGrant(xi.item.ETHER)
        choose('Leave the rest')
    end)

    it('honors the numbered choice when the same temporary item was rolled twice', function()
        chest:setLocalVar('[caskets]TEMP2', xi.item.POTION)
        player.packets:clear()
        xi.caskets.onTrigger(player, chest)
        tick()
        choose('Choose')
        choose('Potion (2)')
        checkGrant(xi.item.POTION)
        assert(chest:getLocalVar('[caskets]TEMP1') == xi.item.POTION)
        assert(chest:getLocalVar('[caskets]TEMP2') == 0)
        choose('Ether')
        checkGrant(xi.item.ETHER)
        choose('Leave the rest')
    end)

    it('preserves a matching regular item when the last temporary slot is chosen', function()
        assert(player:addItem(xi.item.POTION))
        local free = player:getFreeSlotsCount(xi.inv.TEMP_ITEMS)
        assert(free >= 2 and free <= 80)
        for _ = 1, free - 1 do
            assert(player:addTempItem(xi.item.ANTIDOTE))
        end

        assert(player:getFreeSlotsCount(xi.inv.TEMP_ITEMS) == 1)
        player.packets:clear()
        xi.caskets.onTrigger(player, chest)
        tick()
        choose('Choose')
        choose('Potion')
        assert(checkGrant(xi.item.POTION) == free)
        assert(player:hasItem(xi.item.POTION, xi.inv.INVENTORY))
        assert(player:getFreeSlotsCount(xi.inv.TEMP_ITEMS) == 0)
        choose('Ether')
        assert(not player:hasItem(xi.item.ETHER, xi.inv.TEMP_ITEMS))
        assert(chest:getLocalVar('[caskets]TEMP3') == xi.item.ETHER)
        choose('Leave the rest')
    end)

    it('uses a selected Potion from its reported temporary slot before sorting', function()
        assert(player:addItem(xi.item.POTION))
        player.packets:clear()
        xi.caskets.onTrigger(player, chest)
        tick()
        choose('Choose')
        choose('Potion')
        local slot = checkGrant(xi.item.POTION)
        choose('Leave the rest')
        player:setHP(1)
        player.actions:useItem(player, slot, xi.inv.TEMP_ITEMS)
        for _ = 1, 6 do
            tick()
        end

        assert(player:getHP() > 1, 'temporary Potion had no effect')
        assert(not player:hasItem(xi.item.POTION, xi.inv.TEMP_ITEMS), 'temporary Potion was not consumed')
        assert(player:hasItem(xi.item.POTION, xi.inv.INVENTORY), 'used the regular Potion instead')
        assert(chest:getLocalVar('[caskets]TEMP3') == xi.item.ETHER, 'leftover Ether disappeared')
    end)

    it('refills a consumed temporary slot after reopening the same chest', function()
        chest:setLocalVar('[caskets]TEMP2', xi.item.POTION)
        player.packets:clear()
        xi.caskets.onTrigger(player, chest)
        tick()
        choose('Choose')
        choose('Potion (2)')
        local used = checkGrant(xi.item.POTION)
        choose('Ether')
        local ether = checkGrant(xi.item.ETHER)
        choose('Leave the rest')
        player:setHP(1)
        player.actions:useItem(player, used, xi.inv.TEMP_ITEMS)
        for _ = 1, 6 do
            tick()
        end

        assert(not player:hasItem(xi.item.POTION, xi.inv.TEMP_ITEMS))
        player.packets:clear()
        xi.caskets.onTrigger(player, chest)
        tick()
        choose('Choose')
        choose('Potion')
        local slot = checkGrant(xi.item.POTION)
        assert(slot ~= ether and player:getStorageItem(xi.inv.TEMP_ITEMS, slot, 255):getID() == xi.item.POTION)
        assert(player:getStorageItem(xi.inv.TEMP_ITEMS, ether, 255):getID() == xi.item.ETHER)
    end)
end)
