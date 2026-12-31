-----------------------------------
-- XITrove: the craft storage (warehouse_craft: one row per material with its total, no limit) and the drops that go
-- into storage by themselves, against the real C++ module, the real adapter and the real (disposable) database.
-- XiTroveTest exists only in the xi_test binary.
-----------------------------------
local X = require('modules/custom/lua/xitrove')

local CRAFT = X.CRAFT_ID

local item =
{
    FIRE_CRYSTAL  = 4096,  -- a crystal, stacks to 12
    GRASS_THREAD  = 817,   -- a material, stacks to 12
    SILK_THREAD   = 816,   -- a material, stacks to 12
    HI_POTION     = 4116,  -- used in no recipe
    BRONZE_DAGGER = 16448, -- a weapon, used in no recipe
    AUGURY_SHELL  = 494,   -- Rare
}

local counter = 0
local function newReqId()
    counter = counter + 1
    return string.format('c%05d%04d', os.time() % 100000, counter)
end

describe('Module: xitrove craft storage', function()
    local players = {}

    local function spawn(mode)
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        players[#players + 1] = p
        if mode then
            p:setCharVar('[HC]Mode', mode)
        end

        assert(XiTroveInfo(p).ok, 'fixture: the trove of a new character')
        return p, XiTroveTest.accid(p)
    end

    local function scopeOf(p)
        return XiTroveTest.scope(p:getID())
    end

    local function put(p, itemId, qty, id)
        local slot = p:findItem(itemId):getSlotID()
        local view = XiTroveInvSlot(p, slot)
        return XiTroveBagPut(p, CRAFT, scopeOf(p), id or newReqId(), slot, itemId, qty or view.qty, view.fp)
    end

    local function take(p, itemId, qty, id)
        return XiTroveBagTake(p, CRAFT, scopeOf(p), id or newReqId(), itemId, itemId, qty)
    end

    -- "item=quantity item=quantity" of the shared storage (owner '') or of one owner
    local function craft(accid, own)
        local out = {}
        for _, row in ipairs(XiTroveTest.craftRows(accid)) do
            if (row.owner ~= '') == (own == true) then
                out[#out + 1] = row.itemid .. '=' .. row.quantity
            end
        end

        return table.concat(out, ' ')
    end

    local function trove(accid)
        local out = {}
        for _, row in ipairs(XiTroveTest.troveRows(accid)) do
            out[#out + 1] = row.itemid .. '=' .. row.quantity
        end

        return table.concat(out, ' ')
    end

    local function state(p, accid)
        local inv = {}
        for _, row in ipairs(XiTroveTest.inventoryRows(p:getID())) do
            inv[#inv + 1] = row.slot .. ':' .. row.itemId .. ':' .. row.quantity
        end

        return craft(accid) .. ' | ' .. trove(accid) .. ' | ' .. table.concat(inv, ' ') .. ' | rev ' .. XiTroveTest.accountRow(accid)[1].rev ..
            ' | log ' .. #XiTroveTest.logRows(accid) .. ' | merge ' .. #XiTroveTest.mergeRows(accid)
    end

    local function fillInventory(p)
        while p:getFreeSlotsCount() > 0 do
            p:addItem(item.BRONZE_DAGGER)
        end
    end

    -- one request through the adapter -> its rows, '|'-joined without the head
    local function ask(p, op, rest)
        local raw = {}
        X.handle(p, '2 tcra ' .. op .. (rest and (' ' .. rest) or ''), function(l) raw[#raw + 1] = l end)
        local rows = {}
        for i = 1, #raw - 1 do
            rows[i] = string.match(raw[i], '^[^|]*|[^|]*|[^|]*|(.*)$')
        end

        return rows
    end

    before_each(function()
        XiTroveTest.reset()
        XiTroveTest.setEnabled(true)
        XiTroveTest.coopGuestTable(false)
        players = {}
    end)

    after_each(function()
        XiTroveTest.clearFault()
        for _, p in ipairs(players) do
            XiTroveTest.cleanAuction(p:getID())
            XiTroveTest.cleanAccount(XiTroveTest.accid(p))
        end

        XiTroveTest.setCraftAvailable(nil)
        XiTroveTest.reset()
    end)

    it('stacks become one total, and come out again as stacks; every step is logged with bag=craft', function()
        local p, accid = spawn()
        p:addItem(item.GRASS_THREAD, 12)
        assert(put(p, item.GRASS_THREAD).ok, 'the first stack')
        p:addItem(item.GRASS_THREAD, 12)
        local r = put(p, item.GRASS_THREAD, 5)
        assert(r.ok and r.op == 'bput' and r.row == item.GRASS_THREAD, 'a part of the second: ' .. tostring(r.code))
        assert(craft(accid) == '817=17' and p:getItemCount(item.GRASS_THREAD) == 7 and trove(accid) == '', 'one total: ' .. craft(accid))

        local log = XiTroveTest.logRows(accid)
        assert(#log == 2 and log[2].op == 'bput' and log[2].quantity == 5 and string.find(log[2].params, 'bag=craft', 1, true), 'the log: ' .. log[2].params)

        assert(take(p, item.GRASS_THREAD, 12).ok, 'a stack out')
        assert(craft(accid) == '817=5' and p:getItemCount(item.GRASS_THREAD) == 19, 'after a stack: ' .. craft(accid))
        assert(take(p, item.GRASS_THREAD, 5).ok, 'the rest out')
        assert(craft(accid) == '' and p:getItemCount(item.GRASS_THREAD) == 24, 'an empty total leaves no row: ' .. craft(accid))
        assert(not XiTroveTest.halted(), 'halted')
    end)

    it('the same request twice stores once, and takes out once', function()
        local p, accid = spawn()
        p:addItem(item.SILK_THREAD, 8)
        local slot = p:findItem(item.SILK_THREAD):getSlotID()
        local fp   = XiTroveInvSlot(p, slot).fp
        local id   = newReqId()
        assert(XiTroveBagPut(p, CRAFT, scopeOf(p), id, slot, item.SILK_THREAD, 8, fp).replay == false, 'stored')
        local again = XiTroveBagPut(p, CRAFT, scopeOf(p), id, slot, item.SILK_THREAD, 8, fp)
        assert(again.ok and again.replay == true and craft(accid) == '816=8', 'the deposit again: ' .. tostring(again.code) .. ' ' .. craft(accid))

        local out = newReqId()
        assert(take(p, item.SILK_THREAD, 3, out).ok, 'taken')
        assert(take(p, item.SILK_THREAD, 3, out).replay == true, 'the withdrawal again')
        assert(craft(accid) == '816=5' and p:getItemCount(item.SILK_THREAD) == 3, 'only once: ' .. craft(accid))
    end)

    it('more than there is, what is no material, and a missing table are refused, and nothing changes', function()
        local p, accid = spawn()
        p:addItem(item.GRASS_THREAD, 4)
        assert(put(p, item.GRASS_THREAD).ok, 'fixture')
        p:addItem(item.HI_POTION)
        p:addItem(item.BRONZE_DAGGER)
        p:addItem(item.SILK_THREAD, 2)
        XiTroveTest.setMemorySignature(p, p:findItem(item.SILK_THREAD):getSlotID(), 'Tester')
        local before = state(p, accid)

        assert(take(p, item.GRASS_THREAD, 5).ok == false, 'five of four')
        assert(put(p, item.HI_POTION).code == 'notcraft', 'a potion')
        assert(put(p, item.BRONZE_DAGGER).code == 'notcraft', 'a weapon')
        assert(put(p, item.SILK_THREAD).ok == false, 'a signed material')
        XiTroveTest.setCraftAvailable(false)
        assert(take(p, item.GRASS_THREAD, 1).code == 'nocraft' and XiTroveCraft(p).code == 'nocraft', 'without its table')
        assert(state(p, accid) == before, 'something changed: ' .. before .. ' -> ' .. state(p, accid))
    end)

    it('it has no limit: a full trove does not stop it', function()
        local p, accid = spawn()
        XiTroveTest.setCapacity(accid, 1)
        XiTroveTest.insertTroveRow(accid, item.BRONZE_DAGGER, 1, '', 0)
        for _, id in ipairs({ item.GRASS_THREAD, item.SILK_THREAD, item.FIRE_CRYSTAL }) do
            p:addItem(id, 12)
            local r = put(p, id)
            assert(r.ok, id .. ': ' .. tostring(r.code))
        end

        assert(craft(accid) == '816=12 817=12 4096=12', craft(accid))
    end)

    it('the one ceiling is the number itself, 4294967295 of one material: what does not fit is refused and stays where it is', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.GRASS_THREAD, 4294967290)
        p:addItem(item.GRASS_THREAD, 12)
        assert(put(p, item.GRASS_THREAD, 5).ok and craft(accid) == '817=4294967295', 'up to the ceiling: ' .. craft(accid))
        XiTroveTest.insertTroveRow(accid, item.GRASS_THREAD, 3, '', 0)
        local before = state(p, accid)
        assert(put(p, item.GRASS_THREAD, 1).ok == false, 'a deposit above it')
        assert(XiTroveCraftFill(p, scopeOf(p), newReqId()).ok == false, 'materials of the trove above it')
        XiTroveCraft(p, 7)
        assert(XiTroveTest.dropTake(p, item.GRASS_THREAD) == false, 'a drop above it (it goes to the inventory)')
        assert(state(p, accid) == before, before .. ' -> ' .. state(p, accid))
        assert(take(p, item.GRASS_THREAD, 12).ok and craft(accid) == '817=4294967283', 'and it can be taken out: ' .. craft(accid))
        assert(not XiTroveTest.halted(), 'halted')
    end)

    it('Sell on AH out of the craft storage: a part of the total, stacks and singles; the trove still gives whole rows only', function()
        local p, accid = spawn()
        local scope    = scopeOf(p)
        XiTroveTest.setCraftRow(accid, item.GRASS_THREAD, 100)
        local function sell(qty, single, stack, id, craftWord)
            return ask(p, 'list', string.format('%s %s %d %d %d %d %d%s', scope, id or newReqId(), item.GRASS_THREAD, item.GRASS_THREAD, qty, single, stack, craftWord or ' 200'))
        end

        local id   = newReqId()
        local rows = sell(26, 50, 500, id)
        assert(string.find(rows[1], '^ok|list|') and rows[2] == 'listed|2|2', 'the answer: ' .. table.concat(rows, ' / '))
        assert(craft(accid) == '817=74', 'what stays: ' .. craft(accid))
        local up = XiTroveTest.auctionRows(p:getID())
        assert(#up == 4 and up[1].stack == 1 and up[1].price == 500 and up[2].stack == 1 and up[3].stack == 0 and up[4].price == 50, 'two stacks and two singles')
        assert(up[1].itemid == item.GRASS_THREAD and up[1].seller_name == p:getName(), 'of the item, as this character')
        local log = XiTroveTest.logRows(accid)
        assert(log[#log].op == 'list' and log[#log].quantity == 26 and string.find(log[#log].params, '|bag=craft|', 1, true), log[#log].params)

        sell(26, 50, 500, id)
        assert(craft(accid) == '817=74' and #XiTroveTest.auctionRows(p:getID()) == 4, 'the same request again puts nothing up')

        local before = state(p, accid)
        for _, case in ipairs({
            { sell(75, 50, 500), 'qty' },          -- more than there is
            { sell(13, 0, 500), 'price' },         -- a single without a price
            { sell(24, 50, 500, nil, ''), 'gone' }, -- without the word: the trove, which has no such row
            { sell(24, 50, 500, nil, ' 7'), 'badreq' },
        }) do
            assert(string.find(case[1][1], '^err|' .. case[2]), case[2] .. ': ' .. tostring(case[1][1]))
        end

        XiTroveTest.setCraftRow(accid, item.GRASS_THREAD, 5000)
        assert(string.find(sell(1200, 0, 500)[1], '^err|toomany'), 'a hundred listings in one request')
        assert(sell(1188, 0, 500)[2] == 'listed|99|0' and craft(accid) == '817=3812', 'ninety-nine: ' .. craft(accid))
        XiTroveTest.setCraftRow(accid, item.GRASS_THREAD, 74)
        assert(#XiTroveTest.auctionRows(p:getID()) == 103 and string.sub(before, 1, 6) == '817=74', 'nothing was put up by a refusal')

        assert(sell(74, 50, 0)[2] == 'listed|0|74' and craft(accid) == '', 'all of it, one by one: no row stays')

        XiTroveTest.insertTroveRow(accid, item.GRASS_THREAD, 12, '', 0)
        local row = XiTroveTest.troveRows(accid)[1].id
        local function fromTrove(qty)
            return ask(p, 'list', string.format('%s %s %d %d %d 50 500', scope, newReqId(), row, item.GRASS_THREAD, qty))
        end

        assert(string.find(fromTrove(5)[1], '^err|qty') and trove(accid) == '817=12', 'a part of a trove row')
        assert(fromTrove(12)[2] == 'listed|1|0' and trove(accid) == '', 'the whole row')
        assert(not XiTroveTest.halted(), 'halted')
    end)

    it('a failure at any step leaves everything as it was', function()
        local p, accid = spawn()
        p:addItem(item.GRASS_THREAD, 12)
        assert(put(p, item.GRASS_THREAD, 6).ok, 'fixture')
        XiTroveTest.insertTroveRow(accid, item.SILK_THREAD, 9, '', 0)
        local before = state(p, accid)
        local hits   = 0
        for step = 1, 8 do
            for _, run in ipairs({
                function() return put(p, item.GRASS_THREAD, 2) end,
                function() return take(p, item.GRASS_THREAD, 2) end,
                step ~= 5 and function() return XiTroveCraftFill(p, scopeOf(p), newReqId()) end or nil, -- (it has no step 5: no inventory, no token)
            }) do
                XiTroveTest.setFault('throw', step)
                local r = run()
                XiTroveTest.clearFault()
                if not r.ok then
                    hits = hits + 1
                    assert(state(p, accid) == before, 'step ' .. step .. ': ' .. before .. ' -> ' .. state(p, accid))
                else
                    error('step ' .. step .. ' was not reached')
                end
            end
        end

        assert(hits == 23 and not XiTroveTest.halted(), 'every step of the three: ' .. hits)
    end)

    it('the materials in the trove move over in one go; everything else stays', function()
        local p, accid = spawn()
        XiTroveTest.insertTroveRow(accid, item.GRASS_THREAD, 12, '', 0)
        XiTroveTest.insertTroveRow(accid, item.GRASS_THREAD, 7, '', 0)
        XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 3, '', 0)
        XiTroveTest.insertTroveRow(accid, item.HI_POTION, 1, '', 0)
        XiTroveTest.insertTroveRow(accid, item.SILK_THREAD, 2, 'Tester', 0)
        p:addItem(item.GRASS_THREAD, 1)
        assert(put(p, item.GRASS_THREAD).ok, 'fixture')

        local id = newReqId()
        local r  = XiTroveCraftFill(p, scopeOf(p), id)
        assert(r.ok and r.freed == 3 and r.items == 2 and r.qty == 22 and r.left == 2, string.format('the answer: %s %s %s %s %s', tostring(r.code), tostring(r.freed), tostring(r.items), tostring(r.qty), tostring(r.left)))
        assert(craft(accid) == '817=20 4096=3' and trove(accid) == '4116=1 816=2', craft(accid) .. ' / ' .. trove(accid))
        assert(#XiTroveTest.mergeRows(accid) == 3, 'every stack that went is recorded')
        assert(XiTroveCraftFill(p, scopeOf(p), id).replay == true and craft(accid) == '817=20 4096=3', 'the same request again')
        assert(XiTroveCraftFill(p, scopeOf(p), newReqId()).code == 'nothing', 'nothing is left to move')
    end)

    it('Move materials accepts plain Gargouille Arrowheads and leaves signed ones alone', function()
        local p, accid = spawn()
        local arrowheads = 3505
        XiTroveTest.insertTroveRow(accid, arrowheads, 6, '', 0)
        XiTroveTest.insertTroveRow(accid, arrowheads, 3, 'Tester', 0)
        local r = XiTroveCraftFill(p, scopeOf(p), newReqId())
        assert(r.ok and r.freed == 1 and r.left == 1, tostring(r.code))
        assert(craft(accid) == '3505=6' and trove(accid) == '3505=3', state(p, accid))
        assert(take(p, arrowheads, 6).ok and p:getItemCount(arrowheads) == 6, 'withdraw arrowheads')
    end)

    it('a hardcore character keeps its own', function()
        local iron, accid = spawn(1)
        iron:addItem(item.GRASS_THREAD, 6)
        local r = put(iron, item.GRASS_THREAD)
        assert(r.ok, 'stored: ' .. tostring(r.code))
        assert(craft(accid, true) == '817=6' and craft(accid) == '', 'under its own name, not the account\'s')
    end)

    it('through the adapter: craft, drops, the page, one item, several stacks, cfill', function()
        local p, accid = spawn()
        local scope    = scopeOf(p)
        assert(ask(p, 'craft')[1] == 'craft|0|0', tostring(ask(p, 'craft')[1]))
        assert(ask(p, 'drops', '5')[1] == 'craft|0|5' and ask(p, 'craft')[1] == 'craft|0|5', 'the choice is kept')
        assert(string.find(ask(p, 'drops', '8')[1], '^err|badreq'), 'a choice that does not exist')

        p:addItem(item.GRASS_THREAD, 12)
        p:addItem(item.GRASS_THREAD, 12)
        local slots = {}
        for slot = 1, 80 do
            local it = p:getStorageItem(0, slot, 255)
            if it ~= nil and it:getID() == item.GRASS_THREAD then
                slots[#slots + 1] = string.format('%dx%dx12', slot, item.GRASS_THREAD)
            end
        end

        assert(#slots == 2, 'fixture: two stacks')
        local rows = ask(p, 'cputm', string.format('%s %s 0 %s', scope, newReqId(), table.concat(slots, ' ')))
        assert(craft(accid) == '817=24', 'two stacks in one request: ' .. craft(accid) .. ' ' .. table.concat(rows, ' / '))

        rows = ask(p, 'ctakem', string.format('%s %s %d %dx12 %dx4', scope, newReqId(), item.GRASS_THREAD, item.GRASS_THREAD, item.GRASS_THREAD))
        assert(craft(accid) == '817=8' and p:getItemCount(item.GRASS_THREAD) == 16, 'two withdrawals in one request: ' .. craft(accid) .. ' ' .. table.concat(rows, ' / '))

        XiTroveTest.insertTroveRow(accid, item.SILK_THREAD, 2, '', 0)
        rows = ask(p, 'cfill', scope .. ' ' .. newReqId())
        assert(string.find(rows[1], '^cfill|[^|]+|1|1|2|0|%d+|0$'), 'cfill: ' .. tostring(rows[1]))
        assert(ask(p, 'craft')[1] == 'craft|2|5', 'two materials now')
    end)

    -----------------------------------------------------------------------------------------------------------------
    -- Drops
    -----------------------------------------------------------------------------------------------------------------
    describe('drops', function()
        it('each choice takes its own kind, and nothing goes anywhere before a choice is made', function()
            local p, accid = spawn()
            local all      = { item.FIRE_CRYSTAL, item.GRASS_THREAD, item.HI_POTION }
            for mask = 0, 7 do
                assert(XiTroveCraft(p, mask).drops == mask, 'the choice ' .. mask)
                for i, id in ipairs(all) do
                    local want = math.floor(mask / 2 ^ (i - 1)) % 2 == 1
                    assert(XiTroveTest.dropWants(p, id) == want, string.format('mask %d, item %d', mask, id))
                end
            end

            XiTroveCraft(p, 0)
            assert(XiTroveTest.dropTake(p, item.GRASS_THREAD) == false and craft(accid) == '' and trove(accid) == '', 'stored without a choice')
            XiTroveCraft(p, 7)
            for _ = 1, 2 do
                for _, id in ipairs(all) do
                    assert(XiTroveTest.dropTake(p, id), 'drop ' .. id)
                end
            end

            assert(craft(accid) == '817=2 4096=2', craft(accid))
            assert(p:getItemCount(item.GRASS_THREAD) == 0 and #XiTroveTest.logRows(accid) == 6, 'nothing in the inventory, every drop logged')
            local log = XiTroveTest.logRows(accid)[1]
            assert(log.op == 'badd' and string.find(log.params, 'why=drop', 1, true), log.params)
        end)

        it('a full trove sends "everything else" to the inventory, materials still go in', function()
            local p, accid = spawn()
            XiTroveCraft(p, 7)
            XiTroveTest.setCapacity(accid, 1)
            XiTroveTest.insertTroveRow(accid, item.BRONZE_DAGGER, 1, '', 0)
            assert(XiTroveTest.dropTake(p, item.HI_POTION) == false, 'into a full trove')
            assert(XiTroveTest.dropTake(p, item.GRASS_THREAD) == true and craft(accid) == '817=1', 'a material')
        end)

        it('through the real treasure pool: into storage with a full inventory, a second Rare as well', function()
            local p, accid = spawn()
            XiTroveCraft(p, 7)
            fillInventory(p)
            local function drop(id)
                p:addTreasure(id)
                xi.test.world:skipTime(5)
                xi.test.world:tick()
            end

            drop(item.GRASS_THREAD)
            assert(craft(accid) == '817=1', 'the thread: ' .. craft(accid))
            drop(item.HI_POTION)
            assert(string.find(trove(accid), '4116=1', 1, true), 'the potion: ' .. trove(accid))
            drop(item.AUGURY_SHELL)
            drop(item.AUGURY_SHELL)
            local _, shells = string.gsub(trove(accid), '494=1', '')
            assert(shells == 2, 'two of one Rare item: ' .. trove(accid))
            assert(p:getFreeSlotsCount() == 0 and p:getItemCount(item.GRASS_THREAD) == 0, 'the inventory was touched')
        end)

        it('(2026-12-26) what a casket hands out: the same choices, by the 33, all of it or nothing', function()
            local p, accid = spawn()
            assert(XiTroveLoot(p, item.GRASS_THREAD, 33) == false and craft(accid) == '', 'stored without a choice')
            XiTroveCraft(p, 7)
            assert(XiTroveLoot(p, item.GRASS_THREAD, 33) == true and craft(accid) == '817=33', 'a material: ' .. craft(accid))
            assert(#XiTroveTest.logRows(accid) == 1 and XiTroveTest.logRows(accid)[1].quantity == 33, 'one log line for all of it')
            assert(XiTroveLoot(p, item.GRASS_THREAD, 0) == false and XiTroveLoot(p, item.GRASS_THREAD, 100) == false, 'odd amounts')

            -- "everything else": onto the stack that has room, the rest in stacks of its own (Echo Drops stack to 12)
            local ECHO = 4151
            XiTroveTest.insertTroveRow(accid, ECHO, 10, '', 0)
            assert(XiTroveLoot(p, ECHO, 15) == true and trove(accid) == '4151=12 4151=12 4151=1', 'split over stacks: ' .. trove(accid))
            XiTroveTest.setCapacity(accid, 4)
            assert(XiTroveLoot(p, ECHO, 33) == false and trove(accid) == '4151=12 4151=12 4151=1', 'no room for all of it, so none: ' .. trove(accid))
        end)

        it('(2026-12-26) a casket with a full inventory, and a Rare item already held', function()
            local p, accid = spawn()
            XiTroveCraft(p, 7)
            p:addItem(item.AUGURY_SHELL)
            assert(XiTroveLoot(p, item.AUGURY_SHELL) == false and trove(accid) == '', 'a Rare item the player holds')
            fillInventory(p)
            assert(p:getFreeSlotsCount() == 0, 'fixture: a full inventory')
            assert(xi.caskets.storeLoot(p, item.HI_POTION, 1) == true and trove(accid) == '4116=1', 'with a full inventory: ' .. trove(accid))
            assert(p:getItemCount(item.HI_POTION) == 0, 'the inventory was touched')
        end)

        it('through the real treasure pool with the choices off: the inventory, as always', function()
            local p, accid = spawn()
            p:addTreasure(item.GRASS_THREAD)
            xi.test.world:skipTime(5)
            xi.test.world:tick()
            assert(p:getItemCount(item.GRASS_THREAD) == 1 and craft(accid) == '', 'the thread: ' .. p:getItemCount(item.GRASS_THREAD) .. ' ' .. craft(accid))
        end)
    end)
end)
