-----------------------------------
-- XITrove M1 backend (modules/custom/cpp/xitrove.cpp): database-first transfers, item preservation, eligibility,
-- exactly-once requests, the restore fence and fault injection.
--
-- Runs against the disposable test database only. The XiTroveTest table exists only in the xi_test binary
-- (XITROVE_TEST_HOOKS); xi_map has none of it.
-----------------------------------

local zoning = require('scripts.tests.helpers.zoning')

-- M3 (protocol 2): put, take, status and void take the scope the server hands out (XiTroveScope) as their first
-- argument and are refused without it. The tests of this file are about everything else, so they call the backend the
-- way the adapter does for a current client: with the caller's scope of that moment. (xitrove_epoch.lua tests the
-- scope itself.)
local function XiTrovePut(p, ...)
    return rawget(_G, 'XiTrovePut')(p, XiTroveScope(p), ...)
end

local function XiTroveTake(p, ...)
    return rawget(_G, 'XiTroveTake')(p, XiTroveScope(p), ...)
end

local function XiTroveStatus(p, ...)
    return rawget(_G, 'XiTroveStatus')(p, XiTroveScope(p), ...)
end

local function XiTroveVoid(p, ...)
    return rawget(_G, 'XiTroveVoid')(p, XiTroveScope(p), ...)
end

local item =
{
    FIRE_CRYSTAL   = 4096,  -- stack 12
    WIND_CRYSTAL   = 4098,  -- stack 12
    BRONZE_SWORD   = 16535, -- weapon (augments)
    BRONZE_DAGGER  = 16448,
    GAIARDAS_RING  = 10775, -- Rare, charged (5), reuse 300 s
    CHARIVARI      = 10296, -- Rare
    SILVER_SHEET   = 671,   -- inscribable, stack 12
    AUGURY_SHELL   = 494,   -- NoDelivery (and Rare)
    HOURGLASS      = 4237,  -- onItemDrop script, not Ex
    FIREFLIES      = 5343,  -- onItemDrop script, Ex
    LINKPEARL      = 515,
    BONBORI        = 180,   -- furnishing
    STORAGE_SLIP   = 29312, -- Rare Ex storage slip
    SMART_GRENADE  = 19202, -- Ex without CanSendAccount
    MOAT_CARP      = 4401,  -- fish exdata
    TINY_GOLDFISH  = 4310,  -- fish exdata (size, weight, contest entry)
    SILVER_RING    = 13456, -- inscribable equipment on the fishing list
    MAIN_GAUCHE    = 19102, -- weapon with weapon skill points (WeaponUnlock)
    OAK_TABLE      = 24,    -- furnishing
    FLOWERPOT      = 152,   -- furnishing (flowerpot)
    MANNEQUIN      = 256,   -- furnishing (mannequin)
}

local AUGMENTS = '0200' .. '0120' .. '0228' .. string.rep('00', 18) -- kind, augment 1 (id 1 +4), augment 2 (id 2 +5)
local EMPTY    = string.rep('00', 24)

local counter = 0
local function newReqId()
    counter = counter + 1
    return string.format('t%05d%04d', os.time() % 100000, counter)
end

local function slotOf(player, itemId)
    local found = player:findItem(itemId)
    return found and found:getSlotID() or nil
end

local function accidOf(player)
    return XiTroveTest.accid(player)
end

-- A deposit the way the client would make it: read the slot, then send its fingerprint back.
local function put(player, slot, qty, reqid)
    local view = XiTroveInvSlot(player, slot)
    assert(view.ok, 'slot view refused: ' .. tostring(view.code) .. ' (' .. tostring(view.detail) .. ')')
    return XiTrovePut(player, reqid or newReqId(), slot, view.itemId, qty or view.qty, view.fp), view
end

local function take(player, rowId, qty, reqid)
    local row = XiTroveItem(player, rowId)
    assert(row.ok, 'row view refused: ' .. tostring(row.code))
    return XiTroveTake(player, reqid or newReqId(), rowId, row.itemId, qty or row.qty)
end

local function count(t)
    local n = 0
    for _ in pairs(t) do
        n = n + 1
    end

    return n
end

local function invRow(charid, slot)
    for _, row in ipairs(XiTroveTest.inventoryRows(charid)) do
        if row.location == 0 and row.slot == slot then
            return row
        end
    end
end

local function invRowsOf(charid, itemId)
    local rows = {}
    for _, row in ipairs(XiTroveTest.inventoryRows(charid)) do
        if row.itemId == itemId then
            rows[#rows + 1] = row
        end
    end

    return rows
end

-- Everything that must be identical before and after a refused or rolled-back transfer.
local function snapshot(player)
    XiTroveInfo(player) -- the account row is made on first use: a snapshot starts after it
    local charid = player:getID()
    local accid  = accidOf(player)
    return
    {
        inv   = XiTroveTest.inventoryRows(charid),
        trove = XiTroveTest.troveRows(accid),
        log   = XiTroveTest.logRows(accid),
        fence = XiTroveTest.fenceRows(accid),
        gen   = XiTroveTest.charVarDb(charid, '[WH]gen'),
        acct  = XiTroveTest.accountRow(accid),
    }
end

local function same(a, b, path)
    path = path or 'state'
    if type(a) ~= type(b) then
        return false, path .. ': ' .. tostring(a) .. ' vs ' .. tostring(b)
    end

    if type(a) ~= 'table' then
        if a == b then
            return true
        end

        return false, path .. ': ' .. tostring(a) .. ' vs ' .. tostring(b)
    end

    for k, v in pairs(a) do
        local ok, why = same(v, b[k], path .. '.' .. tostring(k))
        if not ok then
            return false, why
        end
    end

    for k in pairs(b) do
        if a[k] == nil then
            return false, path .. '.' .. tostring(k) .. ' appeared'
        end
    end

    return true
end

-- An in-memory item without its "seconds from now" field (reuseLeft moves with the clock; nextUse is absolute)
local function memItem(player, slot)
    local m = XiTroveTest.memoryItem(player, slot)
    if m then
        m.reuseLeft = nil
    end

    return m
end

local function assertSame(a, b, what)
    local ok, why = same(a, b)
    assert(ok, (what or 'state changed') .. ': ' .. tostring(why))
end

-- After a forced logout: the server took the character out of its zone (its logout/zone-out path ran) after the
-- FAIL CLOSED line. The test client never sees the logout (spawned players skip the network handshake), so the
-- server's own log is the evidence.
local function leftZoneAfterFailClosed(name)
    local failed = false
    for _, line in ipairs(xi.test.world:getLogs()) do
        if string.find(line, 'FAIL CLOSED', 1, true) then
            failed = true
        elseif failed and string.find(line, 'DecreaseZoneCounter', 1, true) and string.find(line, name, 1, true) then
            return true
        end
    end

    return false
end

local function modsMatch(a, b)
    local function asSet(mods)
        local set = {}
        for _, m in ipairs(mods or {}) do
            set[m.id] = (set[m.id] or 0) + m.value
        end

        return set
    end

    return same(asSet(a), asSet(b), 'mods')
end

describe('Module: xitrove', function()
    local players = {}

    local function spawn(zone)
        local p = xi.test.world:spawnPlayer({ zone = zone or xi.zone.GM_HOME })
        players[#players + 1] = p
        return p
    end

    before_each(function()
        assert(XiTroveTest, 'XiTroveTest missing: xi_test must be built with XITROVE_TEST_HOOKS')
        XiTroveTest.reset()
        XiTroveTest.setEnabled(true)
        XiTroveTest.coopGuestTable(false)
        players = {}
    end)

    after_each(function()
        XiTroveTest.joinHolder()
        XiTroveTest.clearFault()
        for _, p in ipairs(players) do
            XiTroveTest.cleanAccount(accidOf(p))
        end

        XiTroveTest.coopGuestTable(false)
        XiTroveTest.makeMyIsamProbe(false)
        XiTroveTest.reset()
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Basics and protocol
    ---------------------------------------------------------------------------------------------------------------
    describe('basics', function()
        it('info binds a new account and reports capacity 1000', function()
            local p    = spawn()
            local info = XiTroveInfo(p)
            assert(info.ok, 'info refused: ' .. tostring(info.code))
            assert(info.used == 0 and info.capacity == 1000, 'used/capacity: ' .. tostring(info.used) .. '/' .. tostring(info.capacity))
            assert(info.locked == '' and info.canTransfer == true, 'lock/canTransfer: ' .. tostring(info.locked) .. '/' .. tostring(info.canTransfer))
            local acct = XiTroveTest.accountRow(accidOf(p))
            assert(#acct == 1 and acct[1].owner_login ~= '', 'account row not bound')
        end)

        it('a disabled module answers disabled and creates nothing', function()
            local p = spawn()
            XiTroveTest.setEnabled(false)
            assert(XiTroveInfo(p).code == 'disabled', 'info while disabled')
            p:addItem(item.WIND_CRYSTAL, 3)
            local slot = slotOf(p, item.WIND_CRYSTAL)
            assert(XiTroveInvSlot(p, slot).code == 'disabled', 'invslot while disabled')
            assert(XiTrovePut(p, newReqId(), slot, item.WIND_CRYSTAL, 3, '0000000000000000').code == 'disabled', 'put while disabled')
            assert(#XiTroveTest.accountRow(accidOf(p)) == 0, 'a disabled module made an account row')
            assert(p:getItemCount(item.WIND_CRYSTAL) == 3, 'inventory changed while disabled')
        end)

        it('malformed arguments are refused before anything happens', function()
            local p = spawn()
            p:addItem(item.WIND_CRYSTAL, 3)
            local slot = slotOf(p, item.WIND_CRYSTAL)
            local view = XiTroveInvSlot(p, slot)
            local before = snapshot(p)
            local cases =
            {
                { 'bad!id', slot, item.WIND_CRYSTAL, 1, view.fp },
                { string.rep('a', 33), slot, item.WIND_CRYSTAL, 1, view.fp },
                { newReqId(), 0, item.WIND_CRYSTAL, 1, view.fp },
                { newReqId(), 200, item.WIND_CRYSTAL, 1, view.fp },
                { newReqId(), slot, item.WIND_CRYSTAL, 0, view.fp },
                { newReqId(), slot, item.WIND_CRYSTAL, 1.5, view.fp },
                { newReqId(), slot, item.WIND_CRYSTAL, -1, view.fp },
                { newReqId(), slot, item.WIND_CRYSTAL, 1, 'XYZ' },
                { newReqId(), '1', item.WIND_CRYSTAL, 1, view.fp },
            }
            for i, c in ipairs(cases) do
                local r = XiTrovePut(p, c[1], c[2], c[3], c[4], c[5])
                assert(not r.ok and r.code == 'badreq', 'case ' .. i .. ': ' .. tostring(r.code))
            end

            assert(XiTrovePage(p, 0, 0).code == 'badreq', 'page count 0')
            assert(XiTrovePage(p, 0, 51).code == 'badreq', 'page count 51')
            assert(XiTroveTake(p, newReqId(), 0, item.WIND_CRYSTAL, 1).code == 'badreq', 'take row 0')
            assertSame(before.inv, snapshot(p).inv, 'inventory after malformed requests')
            assert(#XiTroveTest.logRows(accidOf(p)) == 0, 'a malformed request was logged')
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Transfers and item preservation
    ---------------------------------------------------------------------------------------------------------------
    describe('transfers', function()
        it('full-stack deposit and withdrawal move the stack exactly once', function()
            local p      = spawn()
            local charid = p:getID()
            p:addItem(item.WIND_CRYSTAL, 7)
            local slot = slotOf(p, item.WIND_CRYSTAL)

            local r = put(p, slot)
            assert(r.ok and r.replay == false, 'put: ' .. tostring(r.code))
            assert(p:getItemCount(item.WIND_CRYSTAL) == 0, 'memory still holds the crystals')
            assert(#invRowsOf(charid, item.WIND_CRYSTAL) == 0, 'inventory row still there')
            local rows = XiTroveTest.troveRows(accidOf(p))
            assert(#rows == 1 and rows[1].quantity == 7 and rows[1].from_charid == charid, 'trove row')
            assert(XiTroveTest.counters().memoryApplies == 1, 'memory apply count')

            local t = take(p, r.row)
            assert(t.ok, 'take: ' .. tostring(t.code))
            assert(p:getItemCount(item.WIND_CRYSTAL) == 7, 'memory count after take')
            assert(#invRowsOf(charid, item.WIND_CRYSTAL) == 1 and invRowsOf(charid, item.WIND_CRYSTAL)[1].quantity == 7, 'inventory row after take')
            assert(#XiTroveTest.troveRows(accidOf(p)) == 0, 'trove row left after a full take')
            assert(#XiTroveTest.logRows(accidOf(p)) == 2, 'two witnesses')
            local info = XiTroveInfo(p)
            assert(info.rev == 2 and info.used == 0, 'rev/used: ' .. tostring(info.rev) .. '/' .. tostring(info.used))
        end)

        it('partial deposit and withdrawal split a plain stack', function()
            local p      = spawn()
            local charid = p:getID()
            p:addItem(item.WIND_CRYSTAL, 12)
            local slot = slotOf(p, item.WIND_CRYSTAL)

            local r = put(p, slot, 5)
            assert(r.ok and r.left == 7, 'partial put: ' .. tostring(r.code) .. ' left ' .. tostring(r.left))
            assert(p:getItemCount(item.WIND_CRYSTAL) == 7, 'memory after partial put')
            assert(invRow(charid, slot).quantity == 7, 'row after partial put')
            assert(XiTroveTest.troveRows(accidOf(p))[1].quantity == 5, 'stored quantity')

            local t = take(p, r.row, 2)
            assert(t.ok and t.left == 3, 'partial take: ' .. tostring(t.code))
            assert(p:getItemCount(item.WIND_CRYSTAL) == 9, 'memory after partial take')
            assert(XiTroveTest.troveRows(accidOf(p))[1].quantity == 3, 'stored quantity after partial take')
            assert(invRow(charid, t.slot).quantity == 2, 'new inventory row')
        end)

        it('an augmented weapon comes back equal to the same weapon after a relog (T12)', function()
            local p      = spawn()
            local charid = p:getID()
            p:addItem(item.BRONZE_SWORD)
            local slot = slotOf(p, item.BRONZE_SWORD)
            XiTroveTest.setInventoryExtraDb(charid, slot, AUGMENTS)
            p:gotoZone(xi.zone.GM_HOME) -- reload from the database: LoadInventory applies the augments
            slot = slotOf(p, item.BRONZE_SWORD)
            local original = XiTroveTest.memoryItem(p, slot)
            assert(original.subAugmented, 'fixture: the sword is not augmented after reload')
            assert(#original.mods > 0, 'fixture: no augment mods')

            local r = put(p, slot)
            assert(r.ok, 'put: ' .. tostring(r.code))
            assert(XiTroveTest.troveRows(accidOf(p))[1].extra == original.extra, 'stored extra bytes differ: ' .. XiTroveTest.troveRows(accidOf(p))[1].extra .. ' vs ' .. original.extra)
            local t = take(p, r.row)
            assert(t.ok, 'take: ' .. tostring(t.code))

            local back = XiTroveTest.memoryItem(p, t.slot)
            assert(back.extra == original.extra, 'extra bytes changed')
            assert(back.subAugmented, 'withdrawn sword not augmented')
            local ok, why = modsMatch(original.mods, back.mods)
            assert(ok, 'withdrawn mods differ from the original: ' .. tostring(why))

            p:gotoZone(xi.zone.GM_HOME) -- relog: the character is rebuilt from the database by LoadChar
            local relog = XiTroveTest.memoryItem(p, t.slot)
            assert(relog and relog.extra == back.extra, 'relog extra differs')
            ok, why = modsMatch(relog.mods, back.mods)
            assert(ok, 'withdrawn mods differ from a relog: ' .. tostring(why))
            assert(charid == p:getID(), 'relogged as another character')
        end)

        it('a charged Rare ring keeps charges and reuse time, equal to a relog (T12)', function()
            local p      = spawn()
            local charid = p:getID()
            p:addItem(item.GAIARDAS_RING)
            local slot = slotOf(p, item.GAIARDAS_RING)
            assert(XiTroveTest.setUsable(p, slot, 3, 100), 'fixture: not a usable item')
            local before = XiTroveTest.memoryItem(p, slot)
            assert(before.charges == 3 and before.dirty, 'fixture charges/dirty')

            local r = put(p, slot)
            assert(r.ok, 'put: ' .. tostring(r.code))
            local t = take(p, r.row)
            assert(t.ok, 'take: ' .. tostring(t.code))

            local back = XiTroveTest.memoryItem(p, t.slot)
            assert(back.extra == before.extra, 'extra bytes changed: ' .. back.extra .. ' vs ' .. before.extra)
            assert(back.charges == 3, 'charges: ' .. tostring(back.charges))
            assert(math.abs(back.reuseLeft - before.reuseLeft) <= 2, 'reuse left: ' .. tostring(back.reuseLeft) .. ' vs ' .. tostring(before.reuseLeft))

            p:gotoZone(xi.zone.GM_HOME)
            local relog = XiTroveTest.memoryItem(p, t.slot)
            assert(relog and charid == p:getID(), 'relog')
            assert(relog.charges == back.charges, 'relog charges differ')
            assert(math.abs(relog.nextUse - back.nextUse) <= 2, 'relog next use: ' .. tostring(relog.nextUse) .. ' vs ' .. tostring(back.nextUse))
        end)

        it('a signed stack keeps its signature on both halves of a partial deposit', function()
            local p      = spawn()
            local charid = p:getID()
            p:addItem({ id = item.SILVER_SHEET, quantity = 6, signature = 'Tester' })
            local slot = slotOf(p, item.SILVER_SHEET)
            assert(XiTroveTest.memoryItem(p, slot).signature == 'Tester', 'fixture signature')

            local r = put(p, slot, 2)
            assert(r.ok, 'partial put of a signed stack: ' .. tostring(r.code))
            local stored = XiTroveTest.troveRows(accidOf(p))[1]
            assert(stored.signature == 'Tester', 'stored signature: ' .. tostring(stored.signature))
            assert(XiTroveTest.memoryItem(p, slot).signature == 'Tester', 'remaining stack lost its signature')
            assert(invRow(charid, slot).signature == 'Tester' and invRow(charid, slot).quantity == 4, 'remaining row: signature/quantity')

            local t = take(p, r.row)
            assert(t.ok, 'take: ' .. tostring(t.code))
            assert(XiTroveTest.memoryItem(p, t.slot).signature == 'Tester', 'withdrawn signature')
            assert(invRow(charid, t.slot).signature == 'Tester', 'withdrawn row signature')
            local withdrawn = XiTroveTest.memoryItem(p, t.slot)
            p:gotoZone(xi.zone.GM_HOME)
            local relog = XiTroveTest.memoryItem(p, t.slot)
            assert(relog and relog.signature == 'Tester' and relog.extra == withdrawn.extra and charid == p:getID(), 'relog differs')
            local kept = XiTroveTest.memoryItem(p, slot)
            assert(kept and kept.signature == 'Tester' and kept.qty == 4, 'the remaining stack after the relog')
        end)

        it('a signature newer in memory than in its row is what both halves of a partial deposit keep', function()
            local p      = spawn()
            local charid = p:getID()
            p:addItem({ id = item.SILVER_SHEET, quantity = 6, signature = 'Tester' })
            local slot = slotOf(p, item.SILVER_SHEET)
            -- as item:setExData leaves it: the signature changed in memory and marked dirty, the column still the old one
            assert(XiTroveTest.setMemorySignature(p, slot, 'Newsig'), 'fixture')
            assert(XiTroveTest.memoryItem(p, slot).signature == 'Newsig', 'fixture: memory signature')
            assert(invRow(charid, slot).signature == 'Tester', 'fixture: the row should still hold the old signature')

            local r = put(p, slot, 2)
            assert(r.ok, 'partial put: ' .. tostring(r.code))
            local stored = XiTroveTest.troveRows(accidOf(p))[1]
            assert(stored.signature == 'Newsig', 'stored signature: ' .. tostring(stored.signature))
            local row = invRow(charid, slot)
            assert(row.signature == 'Newsig', 'remaining row signature: ' .. tostring(row.signature))
            assert(row.extra == XiTroveTest.memoryItem(p, slot).extra and row.quantity == 4, 'remaining row extra/quantity')

            -- after a reload the remaining stack is still the stack memory held (LoadInventory re-applies the column)
            p:gotoZone(xi.zone.GM_HOME)
            local kept = XiTroveTest.memoryItem(p, slot)
            assert(kept and kept.signature == 'Newsig' and kept.qty == 4, 'remaining stack after the relog: ' .. tostring(kept and kept.signature))
            local t = take(p, r.row)
            assert(t.ok and XiTroveTest.memoryItem(p, t.slot).signature == 'Newsig', 'withdrawn half')
            assert(kept.extra == XiTroveTest.memoryItem(p, t.slot).extra, 'the two halves differ')
        end)

        it('dirty in-memory exdata is what is stored, and a partial deposit corrects the stale row', function()
            local p      = spawn()
            local charid = p:getID()
            p:addItem(item.SILVER_SHEET, 6)
            local slot  = slotOf(p, item.SILVER_SHEET)
            local fresh = '0102030400000000000000000000000000000000000000ab'
            XiTroveTest.setMemoryExtra(p, slot, fresh, true)
            assert(invRow(charid, slot).extra == EMPTY, 'fixture: the row should still be stale')

            local r = put(p, slot, 2)
            assert(r.ok, 'put: ' .. tostring(r.code))
            assert(XiTroveTest.troveRows(accidOf(p))[1].extra == fresh, 'stored extra is not the in-memory one')
            assert(invRow(charid, slot).extra == fresh, 'remaining row still stale after a partial deposit')
            assert(invRow(charid, slot).quantity == 4, 'remaining quantity')
        end)

        it('a stale selection of the same item id is refused (fingerprint)', function()
            local p = spawn()
            p:addItem(item.BRONZE_SWORD)
            p:addItem(item.BRONZE_SWORD)
            local swords = {}
            for s = 1, 30 do
                local view = XiTroveInvSlot(p, s)
                if view.ok and view.itemId == item.BRONZE_SWORD then
                    swords[#swords + 1] = view
                end
            end

            assert(#swords == 2, 'fixture: two swords')
            XiTroveTest.setMemoryExtra(p, swords[1].slot, AUGMENTS, false)
            local a = XiTroveInvSlot(p, swords[1].slot)
            local b = XiTroveInvSlot(p, swords[2].slot)
            assert(a.fp ~= b.fp, 'two different instances share a fingerprint')

            -- the client chose sword A but the slot it names holds sword B
            local r = XiTrovePut(p, newReqId(), b.slot, item.BRONZE_SWORD, 1, a.fp)
            assert(not r.ok and r.code == 'stale', 'wrong instance accepted: ' .. tostring(r.code))
            -- sword A changed after it was shown
            XiTroveTest.setMemoryExtra(p, a.slot, EMPTY, false)
            r = XiTrovePut(p, newReqId(), a.slot, item.BRONZE_SWORD, 1, a.fp)
            assert(not r.ok and r.code == 'stale', 'changed instance accepted: ' .. tostring(r.code))
            assert(p:getItemCount(item.BRONZE_SWORD) == 2, 'a sword moved')
            -- a stack whose quantity changed since it was shown
            p:addItem(item.WIND_CRYSTAL, 5)
            local cs   = slotOf(p, item.WIND_CRYSTAL)
            local view = XiTroveInvSlot(p, cs)
            p:delItem(item.WIND_CRYSTAL, 1)
            r = XiTrovePut(p, newReqId(), cs, item.WIND_CRYSTAL, 2, view.fp)
            assert(not r.ok and r.code == 'stale', 'changed quantity accepted: ' .. tostring(r.code))
        end)

        it('quantity rules: more than the stack, and splits of items with metadata', function()
            local p = spawn()
            p:addItem(item.WIND_CRYSTAL, 4)
            local slot = slotOf(p, item.WIND_CRYSTAL)
            local view = XiTroveInvSlot(p, slot)
            local r    = XiTrovePut(p, newReqId(), slot, item.WIND_CRYSTAL, 5, view.fp)
            assert(r.code == 'qty', 'more than the stack: ' .. tostring(r.code))
            assert(XiTroveInvSlot(p, slot).canSplit == true, 'crystals cannot be split?')

            p:addItem(item.GAIARDAS_RING)
            assert(XiTroveInvSlot(p, slotOf(p, item.GAIARDAS_RING)).canSplit == false, 'a charged item can be split')
        end)

        it('withdrawals never exceed the current stack size, and the row survives', function()
            local p     = spawn()
            local accid = accidOf(p)
            XiTroveInfo(p)
            local rowId = XiTroveTest.insertTroveRow(accid, item.WIND_CRYSTAL, 20, '', 0) -- stored when stacks were larger
            local r     = XiTroveTake(p, newReqId(), rowId, item.WIND_CRYSTAL, 20)
            assert(r.code == 'stack', 'over-size withdrawal: ' .. tostring(r.code))
            r = XiTroveTake(p, newReqId(), rowId, item.WIND_CRYSTAL, 12)
            assert(r.ok and r.left == 8, 'stack-size withdrawal: ' .. tostring(r.code))
            assert(p:getItemCount(item.WIND_CRYSTAL) == 12, 'memory count')
        end)

        it('a stored item with no template is kept and refused (unknown)', function()
            local p     = spawn()
            local accid = accidOf(p)
            XiTroveInfo(p)
            local rowId = XiTroveTest.insertTroveRow(accid, 65000, 1, '', 0)
            local view  = XiTroveItem(p, rowId)
            assert(view.ok and view.unknown == true, 'item view of an unknown template')
            local r = XiTroveTake(p, newReqId(), rowId, 65000, 1)
            assert(r.code == 'unknown', 'take of an unknown template: ' .. tostring(r.code))
            assert(#XiTroveTest.troveRows(accid) == 1, 'the unknown row was removed')
        end)

        it('a stored row whose extra data is not exactly 24 bytes is refused and left alone (corrupt)', function()
            local p      = spawn()
            local accid  = accidOf(p)
            local charid = p:getID()
            p:addItem(item.BRONZE_SWORD)
            XiTroveTest.setInventoryExtraDb(charid, slotOf(p, item.BRONZE_SWORD), AUGMENTS)
            p:gotoZone(xi.zone.GM_HOME) -- an augmented sword as the login path builds it
            local slot = slotOf(p, item.BRONZE_SWORD)
            local r    = put(p, slot)
            assert(r.ok, 'put: ' .. tostring(r.code))
            local good = XiTroveTest.troveRows(accid)[1].extra
            assert(#good == 48, 'fixture: 24 stored bytes')

            local damaged =
            {
                { 'short (23 bytes)', string.sub(good, 1, 46) },
                { 'short (2 bytes)', '0203' },
                { 'empty', '' },
                { 'long (25 bytes)', good .. 'ff' },
                { 'long (48 bytes)', good .. good },
                { 'NULL', nil },
                { 'not hex at all (stored as NULL)', 'zz' },
            }
            for _, case in ipairs(damaged) do
                assert(XiTroveTest.setTroveRowExtraRaw(r.row, case[2]), case[1] .. ': fixture')
                local before = snapshot(p)
                local view   = XiTroveItem(p, r.row)
                assert(view.ok and view.corrupt == true and view.policy == 'corrupt' and view.fp == nil, case[1] .. ': item view')
                local page = XiTrovePage(p, 0, 10)
                assert(page.ok and page.rows[1].corrupt == true, case[1] .. ': page flag')
                local t = XiTroveTake(p, newReqId(), r.row, item.BRONZE_SWORD, 1)
                assert(not t.ok and t.code == 'corrupt', case[1] .. ': take answered ' .. tostring(t.code))
                assertSame(before, snapshot(p), case[1] .. ': state after the refused withdrawal')
                assert(p:getItemCount(item.BRONZE_SWORD) == 0 and #invRowsOf(charid, item.BRONZE_SWORD) == 0, case[1] .. ': inventory changed')
            end

            -- the same row with its 24 bytes back is the same sword again
            assert(XiTroveTest.setTroveRowExtraRaw(r.row, good), 'fixture: repair')
            local view = XiTroveItem(p, r.row)
            assert(view.ok and view.corrupt == false and view.policy == '', 'valid row flagged: ' .. tostring(view.policy))
            assert(XiTrovePage(p, 0, 10).rows[1].corrupt == false, 'valid row flagged in the page')
            local t = take(p, r.row)
            assert(t.ok, 'take of the valid row: ' .. tostring(t.code))
            assert(XiTroveTest.memoryItem(p, t.slot).extra == good, 'the withdrawn sword is not the stored one')
        end)

        it('a stored item the policy now refuses stays where it is', function()
            local p     = spawn()
            local accid = accidOf(p)
            p:addItem(item.WIND_CRYSTAL, 2)
            local r = put(p, slotOf(p, item.WIND_CRYSTAL))
            assert(r.ok, 'put')
            XiTroveTest.setTroveRowItem(r.row, item.HOURGLASS) -- "a server update gave it an onItemDrop script"
            local t = XiTroveTake(p, newReqId(), r.row, item.HOURGLASS, 2)
            assert(not t.ok and t.code == 'script', 'refused-after-update withdrawal: ' .. tostring(t.code))
            assert(#XiTroveTest.troveRows(accid) == 1, 'the row was removed')
        end)

        it('a Rare item cannot be withdrawn while the character holds one', function()
            local p = spawn()
            p:addItem(item.CHARIVARI)
            local r = put(p, slotOf(p, item.CHARIVARI))
            assert(r.ok, 'put a Rare item: ' .. tostring(r.code))
            p:addItem(item.CHARIVARI)
            local t = take(p, r.row)
            assert(t.code == 'rare', 'Rare duplicate allowed: ' .. tostring(t.code))
            assert(p:getItemCount(item.CHARIVARI) == 1, 'Rare count')
        end)

        it('full inventory and full trove are refused without changes', function()
            local p     = spawn()
            local accid = accidOf(p)
            p:addItem(item.WIND_CRYSTAL, 2)
            local r = put(p, slotOf(p, item.WIND_CRYSTAL))
            assert(r.ok, 'put')
            while p:getFreeSlotsCount() > 0 do
                p:addItem(item.FIRE_CRYSTAL, 12)
            end

            local before = snapshot(p)
            local t      = take(p, r.row)
            assert(t.code == 'invfull', 'full inventory: ' .. tostring(t.code))
            assertSame(before, snapshot(p), 'state after invfull')

            local q = spawn()
            q:addItem(item.WIND_CRYSTAL, 2)
            q:addItem(item.FIRE_CRYSTAL, 2)
            XiTroveInfo(q)
            XiTroveTest.setCapacity(accidOf(q), 1)
            assert(put(q, slotOf(q, item.WIND_CRYSTAL)).ok, 'first put')
            local before2 = snapshot(q)
            local full    = put(q, slotOf(q, item.FIRE_CRYSTAL))
            assert(full.code == 'full', 'full trove: ' .. tostring(full.code))
            assertSame(before2, snapshot(q), 'state after full')
            assert(XiTroveInfo(q).capacity == 1, 'per-account capacity')
            XiTroveTest.cleanAccount(accid)
        end)

        it('withdrawals come back after a relog of the same character', function()
            local p      = spawn()
            local charid = p:getID()
            p:addItem(item.WIND_CRYSTAL, 3)
            local r = put(p, slotOf(p, item.WIND_CRYSTAL))
            p:gotoZone(xi.zone.GM_HOME)
            assert(XiTroveInfo(p).used == 1, 'stored stack lost on relog')
            assert(p:getItemCount(item.WIND_CRYSTAL) == 0, 'deposited crystals back after relog')
            local t = take(p, r.row)
            assert(t.ok, 'take after relog')
            p:gotoZone(xi.zone.GM_HOME)
            assert(p:getItemCount(item.WIND_CRYSTAL) == 3, 'withdrawn crystals lost on relog')
            assert(#invRowsOf(charid, item.WIND_CRYSTAL) == 1, 'rows')
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Item policy
    ---------------------------------------------------------------------------------------------------------------
    describe('item policy', function()
        local cases =
        {
            { item.HOURGLASS, 'script' },   -- not Ex: refused for its onItemDrop script
            { item.FIREFLIES, 'script' },
            -- (2026-12-03) Exclusive and undeliverable items are stored now (SMART_GRENADE 'ex', AUGURY_SHELL
            -- 'nodelivery' were refused here until then): xitrove_bags.lua has their tests
            { item.LINKPEARL, 'linkshell' },
            -- (2026-12-10) furnishings and everything on the fishing list are stored now (BONBORI 'furnishing',
            -- MOAT_CARP 'exdata' were refused here until then): see 'stored since 2026-12-10' below
            { item.MANNEQUIN, 'furnishing' },
            { item.STORAGE_SLIP, 'slip' },
        }
        for _, c in ipairs(cases) do
            it('refuses item ' .. c[1] .. ' (' .. c[2] .. ') and leaves it alone', function()
                local p = spawn()
                p:addItem(c[1])
                local slot = slotOf(p, c[1])
                assert(slot, 'fixture: item not given')
                local view = XiTroveInvSlot(p, slot)
                assert(view.policy == c[2], 'policy: ' .. tostring(view.policy))
                local before = snapshot(p)
                local r      = XiTrovePut(p, newReqId(), slot, c[1], view.qty, view.fp)
                assert(not r.ok and r.code == c[2], 'put: ' .. tostring(r.code))
                assertSame(before, snapshot(p), 'state after a refused item')
                assert(p:getItemCount(c[1]) == 1, 'item gone')
            end)
        end

        -- (2026-12-10) stored since: everything on the fishing list (fish with their size and weight, a signed ring
        -- that can be fished up), weapons with weapon skill points, furnishings (not mannequins). Each comes back with
        -- the very same bytes and signature, also after a relog.
        local FISH = '0c00' .. '1e00' .. '00' .. string.rep('00', 19) -- size 12, weight 30, not entered in a contest
        local storedSince =
        {
            { item.TINY_GOLDFISH, FISH },
            { item.MOAT_CARP, nil },
            { item.SILVER_RING, nil, 'Fishsticks' },
            { item.MAIN_GAUCHE, nil },
            { item.OAK_TABLE, nil },
            { item.BONBORI, nil },
            { item.FLOWERPOT, nil },
        }
        for _, c in ipairs(storedSince) do
            it('stores item ' .. c[1] .. ' and gives it back unchanged (stored since 2026-12-10)', function()
                local p      = spawn()
                local charid = p:getID()
                p:addItem(c[1])
                local slot = slotOf(p, c[1])
                assert(slot, 'fixture: item not given')
                if c[2] then
                    XiTroveTest.setInventoryExtraDb(charid, slot, c[2])
                    p:gotoZone(xi.zone.GM_HOME)
                    slot = slotOf(p, c[1])
                end
                if c[3] then
                    assert(XiTroveTest.setMemorySignature(p, slot, c[3]), 'fixture: signature')
                end
                local original = XiTroveTest.memoryItem(p, slot)
                assert(c[3] == nil or original.signature == c[3], 'fixture: signature not set')

                local view = XiTroveInvSlot(p, slot)
                assert(view.ok and view.policy == '', 'policy: ' .. tostring(view.policy))
                local r = put(p, slot)
                assert(r.ok, 'put: ' .. tostring(r.code))
                assert(p:getItemCount(c[1]) == 0, 'still in the inventory')
                local stored = XiTroveTest.troveRows(accidOf(p))[1]
                assert(stored.extra == original.extra, 'stored extra differs: ' .. stored.extra .. ' vs ' .. original.extra)
                assert(stored.signature == original.signature, 'stored signature differs')

                local t = take(p, r.row)
                assert(t.ok, 'take: ' .. tostring(t.code))
                local back = XiTroveTest.memoryItem(p, t.slot)
                assert(back.itemId == c[1] and back.extra == original.extra and back.signature == original.signature, 'withdrawn item differs')

                p:gotoZone(xi.zone.GM_HOME)
                local relog = XiTroveTest.memoryItem(p, slotOf(p, c[1]))
                assert(relog and relog.extra == original.extra and relog.signature == original.signature, 'relog differs')
            end)
        end

        it('refuses a fish entered in a fishing contest', function()
            local p      = spawn()
            local charid = p:getID()
            p:addItem(item.TINY_GOLDFISH)
            local slot = slotOf(p, item.TINY_GOLDFISH)
            XiTroveTest.setInventoryExtraDb(charid, slot, '0c00' .. '1e00' .. '01' .. string.rep('00', 19))
            p:gotoZone(xi.zone.GM_HOME)
            slot = slotOf(p, item.TINY_GOLDFISH)
            local view = XiTroveInvSlot(p, slot)
            assert(view.policy == 'exdata', 'policy: ' .. tostring(view.policy))
            local before = snapshot(p)
            assert(XiTrovePut(p, newReqId(), slot, item.TINY_GOLDFISH, 1, view.fp).code == 'exdata', 'put')
            assertSame(before, snapshot(p), 'state after a refused contest fish')
        end)

        it('refuses an active Magian trial item', function()
            local p = spawn()
            p:addItem(item.BRONZE_DAGGER)
            local slot = slotOf(p, item.BRONZE_DAGGER)
            XiTroveTest.setTrial(p, slot, 2)
            local view = XiTroveInvSlot(p, slot)
            assert(view.policy == 'trial', 'trial policy: ' .. tostring(view.policy))
            assert(XiTrovePut(p, newReqId(), slot, item.BRONZE_DAGGER, 1, view.fp).code == 'trial', 'trial put')
        end)

        it('refuses busy items: equipped, bazaar, staged in a trade', function()
            local p = spawn()
            p:changeJob(xi.job.WAR)
            p:setLevel(10)
            p:addItem(item.BRONZE_SWORD)
            local slot = slotOf(p, item.BRONZE_SWORD)
            p:equipItem(item.BRONZE_SWORD, xi.inv.INVENTORY, xi.slot.MAIN)
            local view = XiTroveInvSlot(p, slot)
            assert(view.policy == 'busy', 'equipped policy: ' .. tostring(view.policy))
            assert(XiTrovePut(p, newReqId(), slot, item.BRONZE_SWORD, 1, view.fp).code == 'busy', 'equipped put')

            p:addItem(item.WIND_CRYSTAL, 3)
            local cs = slotOf(p, item.WIND_CRYSTAL)
            p.actions:bazaarPrice(cs, 100)
            local bview = XiTroveInvSlot(p, cs)
            assert(bview.policy == 'busy', 'bazaar policy: ' .. tostring(bview.policy))

            local q = spawn()
            q:setPos(p:getXPos(), p:getYPos(), p:getZPos())
            q:addItem(item.FIRE_CRYSTAL, 3)
            local qs = slotOf(q, item.FIRE_CRYSTAL)
            local qview = XiTroveInvSlot(q, qs)
            q.actions:tradeRequest(p)
            p.actions:tradeAccept()
            q.actions:tradeOffer(1, qs, item.FIRE_CRYSTAL, 3)
            local r = XiTrovePut(q, newReqId(), qs, item.FIRE_CRYSTAL, 3, qview.fp)
            assert(not r.ok and r.code == 'busy', 'staged trade item: ' .. tostring(r.code))
            q.actions:tradeCancel()
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Exactly once
    ---------------------------------------------------------------------------------------------------------------
    describe('requests', function()
        it('a repeated request id replays the first answer, before any slot check (T7)', function()
            local p = spawn()
            p:addItem(item.WIND_CRYSTAL, 4)
            local slot = slotOf(p, item.WIND_CRYSTAL)
            local view = XiTroveInvSlot(p, slot)
            local id   = newReqId()
            local r1   = XiTrovePut(p, id, slot, item.WIND_CRYSTAL, 4, view.fp)
            assert(r1.ok, 'first put')
            -- the slot is empty now: a stale check first would answer "stale"
            local r2 = XiTrovePut(p, id, slot, item.WIND_CRYSTAL, 4, view.fp)
            assert(r2.ok and r2.replay == true and r2.row == r1.row, 'replay: ' .. tostring(r2.code))
            assert(#XiTroveTest.troveRows(accidOf(p)) == 1, 'the replay stored a second stack')
            local r3 = XiTrovePut(p, id, slot, item.WIND_CRYSTAL, 3, view.fp)
            assert(not r3.ok and r3.code == 'reqid', 'same id, other parameters: ' .. tostring(r3.code))

            local tid = newReqId()
            local t1  = XiTroveTake(p, tid, r1.row, item.WIND_CRYSTAL, 4)
            assert(t1.ok, 'take')
            local t2 = XiTroveTake(p, tid, r1.row, item.WIND_CRYSTAL, 4)
            assert(t2.ok and t2.replay and t2.slot == t1.slot, 'take replay')
            assert(p:getItemCount(item.WIND_CRYSTAL) == 4, 'replayed take gave twice')
            assert(XiTroveTake(p, tid, r1.row, item.WIND_CRYSTAL, 3).code == 'reqid', 'take with other parameters')
            assert(XiTrovePut(p, tid, slot, item.WIND_CRYSTAL, 4, view.fp).code == 'reqid', 'a take id reused for a put')
        end)

        it('status tells a lost answer from a request that never ran', function()
            local p = spawn()
            p:addItem(item.WIND_CRYSTAL, 2)
            local id = newReqId()
            local r  = put(p, slotOf(p, item.WIND_CRYSTAL), nil, id)
            assert(r.ok, 'put')
            local s = XiTroveStatus(p, id)
            assert(s.ok and s.found == true and s.op == 'put' and s.row == r.row, 'status of a completed request')
            local none = XiTroveStatus(p, newReqId())
            assert(none.ok and none.found == false, 'status of an unknown request')
            assert(XiTroveStatus(p, 'bad id').code == 'badreq', 'malformed status id')
            -- another account cannot see this account's request ids
            local q = spawn()
            assert(XiTroveStatus(q, id).found == false, 'request visible to another account')
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Accounts and security
    ---------------------------------------------------------------------------------------------------------------
    describe('accounts', function()
        it('characters of one account share the trove; another account sees nothing (dualbox = separate account)', function()
            local p = spawn()
            local q = spawn() -- will join p's account
            local d = spawn() -- a separate account, as a dualbox character is
            XiTroveTest.joinAccount(q, accidOf(p))
            assert(accidOf(q) == accidOf(p), 'fixture: same account')

            p:addItem(item.WIND_CRYSTAL, 5)
            local r = put(p, slotOf(p, item.WIND_CRYSTAL))
            assert(r.ok, 'put')

            local page = XiTrovePage(q, 0, 10)
            assert(page.ok and page.count == 1 and page.rows[1].id == r.row, 'the other character does not see the stack')
            local t = take(q, r.row)
            assert(t.ok, 'the other character cannot take it: ' .. tostring(t.code))
            assert(q:getItemCount(item.WIND_CRYSTAL) == 5, 'not received')

            p:addItem(item.FIRE_CRYSTAL, 2)
            local r2 = put(p, slotOf(p, item.FIRE_CRYSTAL))
            assert(XiTrovePage(d, 0, 10).count == 0, 'another account sees stacks')
            assert(XiTroveItem(d, r2.row).code == 'gone', 'another account reads a row')
            assert(XiTroveTake(d, newReqId(), r2.row, item.FIRE_CRYSTAL, 2).code == 'gone', 'another account takes a row')
            assert(#XiTroveTest.troveRows(accidOf(p)) == 1, 'row moved')
        end)

        it('pages are keyset pages of this account only', function()
            local p = spawn()
            local q = spawn()
            XiTroveInfo(p)
            XiTroveInfo(q)
            for _ = 1, 7 do
                XiTroveTest.insertTroveRow(accidOf(p), item.WIND_CRYSTAL, 1, '', 0)
                XiTroveTest.insertTroveRow(accidOf(q), item.FIRE_CRYSTAL, 1, '', 0)
            end

            local seen, after, pages = 0, 0, 0
            repeat
                local page = XiTrovePage(p, after, 3)
                assert(page.ok, 'page')
                for _, row in ipairs(page.rows) do
                    assert(row.itemId == item.WIND_CRYSTAL, 'a row of another account in the page')
                    assert(row.id > after, 'keyset order')
                    after = row.id
                    seen  = seen + 1
                end

                pages = pages + 1
            until not page.more

            assert(seen == 7 and pages == 3, 'rows/pages: ' .. seen .. '/' .. pages)
        end)

        it('a reused account id or a changed login cannot open an older trove (owner)', function()
            local p     = spawn()
            local accid = accidOf(p)
            p:addItem(item.WIND_CRYSTAL, 2)
            assert(put(p, slotOf(p, item.WIND_CRYSTAL)).ok, 'put')
            -- the account is deleted and its id handed to a new account (different creation time)
            XiTroveTest.setAccountCreated(accid, '2030-01-01 00:00:00')
            local info = XiTroveInfo(p)
            assert(info.locked == 'owner' and info.canTransfer == false, 'owner mismatch not detected: ' .. tostring(info.locked))
            assert(XiTrovePage(p, 0, 10).code == 'owner', 'page of a foreign owner')
            p:addItem(item.FIRE_CRYSTAL, 2)
            local view = XiTroveInvSlot(p, slotOf(p, item.FIRE_CRYSTAL))
            assert(XiTrovePut(p, newReqId(), view.slot, item.FIRE_CRYSTAL, 2, view.fp).code == 'owner', 'put')
            assert(XiTroveTest.accountRow(accid)[1].lock_state == 'owner', 'lock not persisted')
        end)

        it('refuses test, away, inactive and bot accounts', function()
            local p     = spawn()
            local accid = accidOf(p)
            XiTroveTest.allowTestAccounts(false)
            assert(XiTroveInfo(p).code == 'account', 'test account allowed')
            XiTroveTest.allowTestAccounts(true)

            XiTroveTest.setAccountLogin(accid, 'coopaway')
            assert(XiTroveInfo(p).code == 'account', 'away account allowed')
            XiTroveTest.setAccountLogin(accid, 'TEST_' .. accid)

            XiTroveTest.setAccountStatus(accid, 0)
            assert(XiTroveInfo(p).code == 'account', 'inactive account allowed')
            XiTroveTest.setAccountStatus(accid, 1)

            local b = spawn()
            XiTroveTest.joinAccount(b, 21999999)
            local bot = XiTroveInfo(b)
            assert(bot.code == 'account' and bot.detail == 'bot', 'bot account allowed: ' .. tostring(bot.code) .. '/' .. tostring(bot.detail))
            assert(#XiTroveTest.accountRow(21999999) == 0, 'row made for a bot account')
        end)

        it('names the rule that refused an account (test, status, away)', function()
            local p     = spawn()
            -- (2026-12-03) an account of its own in the test range: the bot module may have made bot accounts (>= 21,000,000)
            -- by now, and the test engine numbers a new test account after the highest id, so a spawned one can land there
            local accid = 20999990
            assert(XiTroveTest.recreateAccount(accid, 'TEST_' .. accid, '2026-11-22 00:00:00') and XiTroveTest.joinAccount(p, accid),
                'fixture: a test-range account')
            XiTroveTest.allowTestAccounts(false)
            local r = XiTroveInfo(p)
            assert(r.code == 'account' and r.detail == 'test', 'test range: ' .. tostring(r.detail))
            XiTroveTest.allowTestAccounts(true)

            XiTroveTest.setAccountStatus(accid, 0)
            r = XiTroveInfo(p)
            assert(r.code == 'account' and r.detail == 'status', 'inactive: ' .. tostring(r.detail))
            XiTroveTest.setAccountStatus(accid, 1)

            -- the co-op away account: an ordinary (low) id whose login is 'coopaway', as launcher_passport.py makes it
            local away = spawn()
            XiTroveTest.recreateAccount(4242, 'coopaway', '2026-11-22 00:00:00')
            XiTroveTest.joinAccount(away, 4242)
            r = XiTroveInfo(away)
            assert(r.code == 'account' and r.detail == 'away', 'away account: ' .. tostring(r.code) .. '/' .. tostring(r.detail))
            assert(#XiTroveTest.accountRow(4242) == 0, 'row made for the away account')
            XiTroveTest.joinAccount(away, accidOf(p) + 1000000) -- leave 4242 before it goes
            XiTroveTest.deleteAccount(4242)
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Co-op visitors (G1-G8)
    ---------------------------------------------------------------------------------------------------------------
    describe('co-op visitors', function()
        local function allRefusedAsVisitor(p)
            p:addItem(item.WIND_CRYSTAL, 2)
            local slot = slotOf(p, item.WIND_CRYSTAL)
            local results =
            {
                XiTroveInfo(p),
                XiTrovePage(p, 0, 10),
                XiTroveItem(p, 1),
                XiTroveInvSlot(p, slot),
                XiTrovePut(p, newReqId(), slot, item.WIND_CRYSTAL, 2, '0000000000000000'),
                XiTroveTake(p, newReqId(), 1, item.WIND_CRYSTAL, 1),
                XiTroveStatus(p, newReqId()),
            }
            for i, r in ipairs(results) do
                assert(not r.ok and r.code == 'visitor', 'operation ' .. i .. ' answered ' .. tostring(r.code))
            end

            assert(#XiTroveTest.accountRow(accidOf(p)) == 0, 'a visitor got an account row')
            assert(p:getItemCount(item.WIND_CRYSTAL) == 2, 'a visitor lost items')
        end

        it('G1: COOP_GUEST = 1 refuses every operation and creates nothing', function()
            local p = spawn()
            p:setCharVar('COOP_GUEST', 1)
            allRefusedAsVisitor(p)
        end)

        it('G2: an active coop_guest row refuses even without the char var', function()
            local p = spawn()
            XiTroveTest.coopGuestTable(true)
            XiTroveTest.coopGuestRow('g1', p:getID(), accidOf(p), 'active')
            allRefusedAsVisitor(p)
            XiTroveTest.coopGuestRow('g1', p:getID(), accidOf(p), 'left')
            assert(XiTroveInfo(p).code == 'visitor', 'a visitor who has left but is not gone')
        end)

        it('G3: a coop_guest row of the same charid on another account, or gone, does not refuse', function()
            local p = spawn()
            XiTroveTest.coopGuestTable(true)
            XiTroveTest.coopGuestRow('g2', p:getID(), accidOf(p) + 777, 'active')
            assert(XiTroveInfo(p).ok, 'refused by a row of another account')
            XiTroveTest.coopGuestRow('g2', p:getID(), accidOf(p), 'gone')
            assert(XiTroveInfo(p).ok, 'refused by a gone visit')
        end)

        it('G4: no coop_guest table is fine; a table created later is honoured at once', function()
            local p = spawn()
            assert(XiTroveInfo(p).ok, 'refused without the table')
            XiTroveTest.coopGuestTable(true)
            XiTroveTest.coopGuestRow('g3', p:getID(), accidOf(p), 'active')
            assert(XiTroveInfo(p).code == 'visitor', 'a table made at run time was not read')
        end)

        it('G5: a coop_guest query that fails refuses (fail closed)', function()
            local p = spawn()
            XiTroveTest.makeBrokenCoopGuest()
            assert(XiTroveInfo(p).code == 'busy', 'a failing guest check allowed access: ' .. tostring(XiTroveInfo(p).code))
        end)

        it('G8: the visitor check runs before a replay of a known request id', function()
            local p = spawn()
            p:addItem(item.WIND_CRYSTAL, 2)
            local id = newReqId()
            local r  = put(p, slotOf(p, item.WIND_CRYSTAL), nil, id)
            assert(r.ok, 'put')
            p:setCharVar('COOP_GUEST', 1)
            local again = XiTrovePut(p, id, r.slot, item.WIND_CRYSTAL, 2, '0000000000000000')
            assert(again.code == 'visitor', 'replay answered to a visitor: ' .. tostring(again.code))
            assert(XiTroveStatus(p, id).code == 'visitor', 'status answered to a visitor')
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Combat and the player's state
    ---------------------------------------------------------------------------------------------------------------
    describe('player state', function()
        it('in combat the trove can be read but not changed', function()
            local p = spawn(xi.zone.WEST_RONFAURE)
            p:changeJob(xi.job.WAR)
            p:setLevel(75)
            p:addItem(item.WIND_CRYSTAL, 2)
            local slot = slotOf(p, item.WIND_CRYSTAL)
            local r    = put(p, slot, 1)
            assert(r.ok, 'put before combat')

            local mob = p.entities:moveTo('Wild_Rabbit')
            mob:respawn()
            mob:setUnkillable(true)
            p.actions:engage(mob)
            xi.test.world:tickEntity(p)

            local info = XiTroveInfo(p)
            assert(info.ok and info.canTransfer == false and info.block == 'combat', 'info in combat: ' .. tostring(info.block))
            assert(XiTrovePage(p, 0, 10).ok, 'reading refused in combat')
            local view = XiTroveInvSlot(p, slot)
            assert(XiTrovePut(p, newReqId(), slot, item.WIND_CRYSTAL, 1, view.fp).code == 'combat', 'deposit in combat')
            assert(XiTroveTake(p, newReqId(), r.row, item.WIND_CRYSTAL, 1).code == 'combat', 'withdrawal in combat')
        end)

        it('enmity alone (not engaged) counts as combat', function()
            local p = spawn(xi.zone.WEST_RONFAURE)
            p:addItem(item.WIND_CRYSTAL, 2)
            local mob = p.entities:moveTo('Wild_Rabbit')
            mob:respawn()
            mob:addEnmity(p, 100, 100)
            xi.test.world:tick()
            assert(not p:isEngaged(), 'fixture: the player is engaged')
            local view = XiTroveInvSlot(p, slotOf(p, item.WIND_CRYSTAL))
            assert(XiTrovePut(p, newReqId(), view.slot, item.WIND_CRYSTAL, 2, view.fp).code == 'combat', 'deposit with a mob on the hate list')
        end)

        it('unsafe states refuse transfers: event, healing, dead, pending trade', function()
            local p = spawn()
            p:addItem(item.WIND_CRYSTAL, 2)
            local slot = slotOf(p, item.WIND_CRYSTAL)
            local function tryPut()
                local view = XiTroveInvSlot(p, slot)
                return XiTrovePut(p, newReqId(), slot, item.WIND_CRYSTAL, 2, view.fp).code
            end

            p:setAnimation(xi.animation.HEALING)
            assert(tryPut() == 'state', 'healing')
            p:setAnimation(xi.animation.NONE)

            p:startEvent(1)
            assert(tryPut() == 'state', 'in an event')
            p.events:finish()

            local q = spawn()
            q:setPos(p:getXPos(), p:getYPos(), p:getZPos())
            q.actions:tradeRequest(p)
            assert(tryPut() == 'busy', 'trade request pending')
            p.actions:tradeAccept()
            assert(tryPut() == 'busy', 'trade window open')
            p.actions:tradeCancel()
            xi.test.world:tick()

            p:setHP(0)
            xi.test.world:tickEntity(p)
            assert(tryPut() ~= 'ok', 'dead')
            assert(p:getItemCount(item.WIND_CRYSTAL) == 2, 'items moved in an unsafe state')
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Restore fence (D)
    ---------------------------------------------------------------------------------------------------------------
    describe('restore fence', function()
        it('matching generations: every transfer moves the character var and the fence row together', function()
            local p      = spawn()
            local charid = p:getID()
            p:addItem(item.WIND_CRYSTAL, 3)
            local r = put(p, slotOf(p, item.WIND_CRYSTAL))
            -- M3: a generation is a random token, not a counter: each transfer gives another one
            local first = XiTroveTest.charVarDb(charid, '[WH]gen')
            local row1  = XiTroveTest.fenceRows(accidOf(p))
            assert(#row1 == 1 and row1[1].gen == first and row1[1].value == first and first >= 1 and first <= 2000000000, 'fence after one transfer')
            assert(p:getCharVar('[WH]gen') == first, 'char var cache after one transfer')
            take(p, r.row)
            local second = XiTroveTest.charVarDb(charid, '[WH]gen')
            local fence  = XiTroveTest.fenceRows(accidOf(p))
            assert(second ~= first and second >= 1 and second <= 2000000000, 'the second transfer kept the token of the first')
            assert(#fence == 1 and fence[1].gen == second and fence[1].value == second, 'fence after two transfers')
            assert(p:getCharVar('[WH]gen') == second, 'char var cache')
            local log = XiTroveTest.logRows(accidOf(p))
            assert(log[1].gen == first and log[2].gen == second, 'logged generation tokens')
        end)

        it('a character restored to an older snapshot locks the whole account, and stays locked', function()
            local p = spawn()
            local q = spawn()
            XiTroveTest.joinAccount(q, accidOf(p))

            q:addItem(item.WIND_CRYSTAL, 3)
            assert(put(q, slotOf(q, item.WIND_CRYSTAL)).ok, 'q put')
            local token = XiTroveTest.charVarDb(q:getID(), '[WH]gen')
            -- q is "restored" to a snapshot from before that deposit: its char vars go back with its inventory
            XiTroveTest.setCharVarDb(q:getID(), '[WH]gen', nil)
            XiTroveTest.insertInventoryRowDb(q:getID(), 20, item.WIND_CRYSTAL, 3)

            p:addItem(item.FIRE_CRYSTAL, 2)
            local slot = slotOf(p, item.FIRE_CRYSTAL)
            local view = XiTroveInvSlot(p, slot)
            local r    = XiTrovePut(p, newReqId(), slot, item.FIRE_CRYSTAL, 2, view.fp)
            assert(not r.ok and r.code == 'restored', 'another character of the account still transfers: ' .. tostring(r.code))
            local info = XiTroveInfo(p)
            assert(info.locked == 'restored' and info.canTransfer == false, 'info lock')
            assert(XiTrovePage(p, 0, 10).ok, 'reading a locked trove')

            -- putting the generation back does not unlock it
            XiTroveTest.setCharVarDb(q:getID(), '[WH]gen', token)
            assert(XiTroveInfo(p).locked == 'restored', 'the lock lifted itself')
            assert(XiTroveTest.accountRow(accidOf(p))[1].lock_detail ~= '', 'no lock detail')
        end)

        it('an older generation value (not just a missing one) locks too', function()
            local p = spawn()
            p:addItem(item.WIND_CRYSTAL, 4)
            local slot = slotOf(p, item.WIND_CRYSTAL)
            put(p, slot, 1)
            local older = XiTroveTest.charVarDb(p:getID(), '[WH]gen')
            put(p, slot, 1)
            assert(XiTroveTest.charVarDb(p:getID(), '[WH]gen') ~= older, 'fixture: two transfers, two tokens')
            XiTroveTest.setCharVarDb(p:getID(), '[WH]gen', older)
            assert(XiTroveInfo(p).locked == 'restored', 'the token of an earlier transfer was not detected')
        end)

        it('a character with a generation unknown to this trove (another world) locks (foreign)', function()
            local p = spawn()
            XiTroveInfo(p)
            XiTroveTest.setCharVarDb(p:getID(), '[WH]gen', 5)
            assert(XiTroveInfo(p).locked == 'foreign', 'foreign not detected')
        end)

        it('a trove restored on its own (older warehouse_char) locks', function()
            local p = spawn()
            p:addItem(item.WIND_CRYSTAL, 4)
            local slot = slotOf(p, item.WIND_CRYSTAL)
            put(p, slot, 1)
            local older = XiTroveTest.charVarDb(p:getID(), '[WH]gen')
            put(p, slot, 1)
            XiTroveTest.setFenceGen(accidOf(p), p:getID(), older)
            assert(XiTroveInfo(p).locked == 'restored', 'warehouse-only restore not detected')
        end)

        it('deleted characters drop out of the fence', function()
            local p = spawn()
            local q = spawn()
            XiTroveTest.joinAccount(q, accidOf(p))
            q:addItem(item.WIND_CRYSTAL, 2)
            assert(put(q, slotOf(q, item.WIND_CRYSTAL)).ok, 'q put')
            XiTroveTest.deleteChar(q:getID()) -- the delete trigger removes its char vars
            p:addItem(item.FIRE_CRYSTAL, 2)
            local r = put(p, slotOf(p, item.FIRE_CRYSTAL))
            assert(r.ok, 'a deleted character blocked the account: ' .. tostring(r.code))
        end)

        it('a deleted character whose id returns with a new character does not lock the account', function()
            local p      = spawn()
            local charid = p:getID()
            p:addItem(item.WIND_CRYSTAL, 4)
            local slot = slotOf(p, item.WIND_CRYSTAL)
            assert(put(p, slot, 1).ok, 'put')
            local earlier = XiTroveTest.charVarDb(charid, '[WH]gen')
            -- the row is an earlier character's: same id, other creation time; this character has no [WH]gen of its own
            XiTroveTest.setFenceCreated(accidOf(p), charid, '2001-01-01 00:00:00')
            XiTroveTest.setCharVarDb(charid, '[WH]gen', nil)
            local info = XiTroveInfo(p)
            assert(info.locked == '', 'a recycled character id locked the trove: ' .. tostring(info.locked))
            local r = put(p, slot, 1)
            assert(r.ok, 'transfer after a recycled id: ' .. tostring(r.code))
            local fence = XiTroveTest.fenceRows(accidOf(p))
            assert(#fence == 1 and fence[1].gen == fence[1].value and fence[1].gen ~= earlier and fence[1].gen >= 1, 'the row did not start over for the new character')
        end)

        it('a co-op trip (away account, frozen char vars, come_home or take_back) keeps the fence', function()
            local p = spawn()
            local q = spawn()
            local home = accidOf(p)
            XiTroveTest.joinAccount(q, home)
            q:addItem(item.WIND_CRYSTAL, 2)
            assert(put(q, slotOf(q, item.WIND_CRYSTAL)).ok, 'q put')
            local gen = XiTroveTest.charVarDb(q:getID(), '[WH]gen')

            -- depart(): q moves to the away account; its rows (char vars included) stay frozen at home
            XiTroveTest.moveCharToAccount(q:getID(), 950)
            p:addItem(item.FIRE_CRYSTAL, 2)
            assert(put(p, slotOf(p, item.FIRE_CRYSTAL)).ok, 'the account was blocked while a character is away')
            -- come_home() / take_back(): the rows come back from the passport or checkpoint, the generation unchanged
            XiTroveTest.setCharVarDb(q:getID(), '[WH]gen', gen)
            XiTroveTest.moveCharToAccount(q:getID(), home)
            p:addItem(item.WIND_CRYSTAL, 1)
            local r = put(p, slotOf(p, item.WIND_CRYSTAL))
            assert(r.ok and XiTroveInfo(p).locked == '', 'the fence broke after a trip: ' .. tostring(r.code))
        end)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Transactions, ambiguous COMMITs and fault injection (A, F)
    ---------------------------------------------------------------------------------------------------------------
    describe('transactions', function()
        it('T1: statements of one transaction share a connection; a second connection sees nothing; rollback removes it', function()
            local probe = XiTroveTest.connectionProbe(19999999)
            assert(probe.insideSeen, 'the transaction did not see its own row')
            assert(probe.otherSaw == false, 'a second connection saw an uncommitted row')
            assert(probe.sameSession, 'the connection changed')
            assert(probe.afterRollback == 0, 'the rolled-back row is there')
        end)

        -- one deposit or withdrawal per mode, each faulted at every step
        local modes =
        {
            { name = 'full deposit', setup = function(p)
                local slot = p:addItem(item.WIND_CRYSTAL, 5):getSlotID()
                return function() return put(p, slot) end
            end },
            { name = 'partial deposit', setup = function(p)
                local slot = p:addItem(item.WIND_CRYSTAL, 5):getSlotID()
                return function() return put(p, slot, 2) end
            end },
            { name = 'full withdrawal', setup = function(p)
                local r = put(p, p:addItem(item.WIND_CRYSTAL, 5):getSlotID())
                return function() return take(p, r.row) end
            end },
            { name = 'partial withdrawal', setup = function(p)
                local r = put(p, p:addItem(item.WIND_CRYSTAL, 5):getSlotID())
                return function() return take(p, r.row, 2) end
            end },
        }

        for _, mode in ipairs(modes) do
            it('T2: a ' .. mode.name .. ' that fails at any step changes nothing, in the database or in memory', function()
                local p = spawn()
                for step = 1, 8 do
                    local run = mode.setup(p)
                    local before    = snapshot(p)
                    local memBefore = {}
                    for s = 1, 30 do
                        memBefore[s] = memItem(p, s)
                    end

                    XiTroveTest.setFault('throw', step)
                    local r = run()
                    XiTroveTest.clearFault()
                    assert(not r.ok and r.code == 'db', mode.name .. ' step ' .. step .. ': ' .. tostring(r.code))
                    assertSame(before, snapshot(p), mode.name .. ' step ' .. step .. ' database')
                    for s = 1, 30 do
                        assertSame(memBefore[s], memItem(p, s), mode.name .. ' step ' .. step .. ' memory slot ' .. s)
                    end

                    for s = 1, 30 do
                        local m = XiTroveTest.memoryItem(p, s)
                        assert(m == nil or m.state == 0, 'claim not released (slot ' .. s .. ', state ' .. tostring(m and m.state) .. ')')
                    end

                    -- the same request then succeeds normally
                    local again = run()
                    assert(again.ok, mode.name .. ' after the fault: ' .. tostring(again.code))
                end
            end)
        end

        it('T2b: the connection dying in the middle of a transfer changes nothing, and the next one reconnects', function()
            local p = spawn()
            for _, step in ipairs({ 3, 5, 7 }) do
                p:addItem(item.WIND_CRYSTAL, 5)
                local slot   = slotOf(p, item.WIND_CRYSTAL)
                local before = snapshot(p)
                XiTroveTest.setFault('kill', step)
                local r = put(p, slot)
                XiTroveTest.clearFault()
                assert(not r.ok and r.code == 'db', 'kill at ' .. step .. ': ' .. tostring(r.code))
                assertSame(before, snapshot(p), 'kill at ' .. step)
                assert(p:getItemCount(item.WIND_CRYSTAL) == 5, 'memory changed')
                assert(put(p, slot).ok, 'no recovery after a dead connection')
            end
        end)

        local ambiguous =
        {
            { fault = 'commit-acklost', committed = true },      -- T3
            { fault = 'kill-after-commit', committed = true },   -- T6: committed, then the connection died
            { fault = 'commit-rollback', committed = false },    -- T4
            { fault = 'kill-before-commit', committed = false }, -- T6: the server dropped the session before COMMIT
        }
        for _, case in ipairs(ambiguous) do
            it('an unclear COMMIT (' .. case.fault .. ') is settled by the witness, deposit and withdrawal', function()
                local p      = spawn()
                local charid = p:getID()
                p:addItem(item.WIND_CRYSTAL, 6)
                local slot   = slotOf(p, item.WIND_CRYSTAL)
                local before = snapshot(p)

                XiTroveTest.setFault(case.fault)
                local r = put(p, slot, 4)
                XiTroveTest.clearFault()
                local c = XiTroveTest.counters()
                assert(c.resolves == 1, 'not resolved through the witness')
                assert(not XiTroveTest.halted(), 'halted: ' .. XiTroveTest.haltReason())
                if case.committed then
                    assert(r.ok and c.lastResolution == 'committed', 'deposit: ' .. tostring(r.code))
                    assert(p:getItemCount(item.WIND_CRYSTAL) == 2 and invRow(charid, slot).quantity == 2, 'memory/db after a committed deposit')
                    assert(#XiTroveTest.troveRows(accidOf(p)) == 1, 'stored rows')
                else
                    assert(not r.ok and r.code == 'db' and c.lastResolution == 'not-committed', 'deposit: ' .. tostring(r.code))
                    assertSame(before, snapshot(p), 'database after a not-committed deposit')
                    assert(p:getItemCount(item.WIND_CRYSTAL) == 6, 'memory after a not-committed deposit')
                    r = put(p, slot, 4)
                    assert(r.ok, 'deposit after recovery')
                end

                -- withdrawal with the same fault
                local mid = snapshot(p)
                XiTroveTest.reset()
                XiTroveTest.setFault(case.fault)
                local t = take(p, r.row)
                XiTroveTest.clearFault()
                c = XiTroveTest.counters()
                assert(c.resolves == 1, 'withdrawal not resolved through the witness')
                if case.committed then
                    assert(t.ok and p:getItemCount(item.WIND_CRYSTAL) == 6, 'committed withdrawal: ' .. tostring(t.code))
                    assert(#XiTroveTest.troveRows(accidOf(p)) == 0, 'row left after a committed withdrawal')
                    assert(invRow(charid, t.slot).quantity == 4, 'withdrawn row')
                else
                    assert(not t.ok and t.code == 'db', 'not-committed withdrawal: ' .. tostring(t.code))
                    assertSame(mid, snapshot(p), 'database after a not-committed withdrawal')
                    assert(p:getItemCount(item.WIND_CRYSTAL) == 2, 'memory after a not-committed withdrawal')
                end

                -- either way: one copy of every crystal, in exactly one place
                local stored = 0
                for _, row in ipairs(XiTroveTest.troveRows(accidOf(p))) do
                    stored = stored + row.quantity
                end

                local held = 0
                for _, row in ipairs(invRowsOf(charid, item.WIND_CRYSTAL)) do
                    held = held + row.quantity
                end

                assert(stored + held == 6, 'crystals in the database: ' .. stored .. ' stored + ' .. held .. ' held')
                assert(p:getItemCount(item.WIND_CRYSTAL) == held, 'memory and database disagree')
            end)
        end

        it('a START TRANSACTION that fails after the server opened it leaves no transaction behind', function()
            -- the probe itself: it sees a transaction opened by hand
            assert(XiTroveTest.sessionInTransaction() == false, 'fixture: a transaction is already open')
            assert(XiTroveTest.rawStart() and XiTroveTest.sessionInTransaction() == true, 'the probe does not see an open transaction')
            assert(XiTroveTest.rawRollback() and XiTroveTest.sessionInTransaction() == false, 'the probe after a rollback')

            local p      = spawn()
            local charid = p:getID()
            local slot   = p:addItem(item.WIND_CRYSTAL, 5):getSlotID()
            local before = snapshot(p)

            XiTroveTest.setFault('start-acklost')
            local r = put(p, slot, 2)
            XiTroveTest.clearFault()
            assert(not r.ok and r.code == 'db', 'deposit: ' .. tostring(r.code))
            assert(XiTroveTest.sessionInTransaction() == false, 'deposit: the session still has an open transaction')
            assert(not XiTroveTest.halted() and XiTroveTest.counters().resolves == 0, 'deposit: halted or resolved')
            assertSame(before, snapshot(p), 'deposit: database')
            assert(p:getItemCount(item.WIND_CRYSTAL) == 5 and XiTroveTest.memoryItem(p, slot).state == 0, 'deposit: memory or claim')

            -- and a new transaction on the same connection behaves normally
            local probe = XiTroveTest.connectionProbe(19999998)
            assert(probe.afterRollback == 0 and probe.otherSaw == false, 'the connection is not back to normal')

            r = put(p, slot, 2)
            assert(r.ok, 'deposit after the failed start: ' .. tostring(r.code))
            local mid = snapshot(p)

            XiTroveTest.setFault('start-acklost')
            local t = take(p, r.row)
            XiTroveTest.clearFault()
            assert(not t.ok and t.code == 'db', 'withdrawal: ' .. tostring(t.code))
            assert(XiTroveTest.sessionInTransaction() == false, 'withdrawal: the session still has an open transaction')
            assertSame(mid, snapshot(p), 'withdrawal: database')
            assert(p:getItemCount(item.WIND_CRYSTAL) == 3, 'withdrawal: memory')
            assert(take(p, r.row).ok and p:getItemCount(item.WIND_CRYSTAL) == 5, 'withdrawal after the failed start')
            assert(#invRowsOf(charid, item.WIND_CRYSTAL) == 2, 'rows')
        end)

        it('a failed START TRANSACTION whose session cannot be rolled back fails closed', function()
            for _, op in ipairs({ 'put', 'take' }) do
                XiTroveTest.reset()
                local p    = spawn()
                local slot = p:addItem(item.WIND_CRYSTAL, 5):getSlotID()
                local row
                if op == 'take' then
                    row = put(p, slot).row
                end

                local before = snapshot(p)
                XiTroveTest.setFault('start-acklost+start-rollback-fail')
                local r = op == 'put' and put(p, slot, 2) or take(p, row)
                XiTroveTest.clearFault()
                assert(not r.ok and r.code == 'halted', op .. ': ' .. tostring(r.code))
                assert(XiTroveTest.halted(), op .. ': the module did not halt')
                assert(XiTroveInfo(p).code == 'halted', op .. ': a halted module still answers')
                assert(XiTroveTest.charStatus(p) ~= 0, op .. ': the character was not logged out')
                local after = snapshot(p)
                assertSame(before.inv, after.inv, op .. ': inventory rows')
                assertSame(before.trove, after.trove, op .. ': trove rows')
                assertSame(before.log, after.log, op .. ': log rows')
                assert(p:getItemCount(item.WIND_CRYSTAL) == (op == 'put' and 5 or 0), op .. ': memory changed')
            end
        end)

        it('an outcome that cannot be read back fails closed: no memory change, character logged out', function()
            local p      = spawn()
            local charid = p:getID()
            p:addItem(item.FIRE_CRYSTAL, 3)
            local fslot = slotOf(p, item.FIRE_CRYSTAL)
            local view  = XiTroveInvSlot(p, fslot)
            -- the COMMIT succeeds without an answer, and the witness cannot be read back either
            XiTroveTest.setFault('commit-acklost+resolve-fail')
            local r = XiTrovePut(p, newReqId(), fslot, item.FIRE_CRYSTAL, 3, view.fp)
            XiTroveTest.clearFault()
            assert(not r.ok and r.code == 'halted', 'answer: ' .. tostring(r.code))
            assert(XiTroveTest.halted(), 'the module did not halt')
            assert(p:getItemCount(item.FIRE_CRYSTAL) == 3, 'memory changed on a guess')
            assert(XiTroveTest.charStatus(p) ~= 0, 'the character was not logged out')
            -- every further request is refused until the module is back
            assert(XiTroveInfo(p).code == 'halted', 'a halted module still answers')
            -- the database holds the truth (committed); the logout writes nothing stale; a new login shows the truth
            local dbRows = invRowsOf(charid, item.FIRE_CRYSTAL)
            assert(#dbRows == 0 and #XiTroveTest.troveRows(accidOf(p)) == 1, 'the deposit is not committed in the database')
            for _ = 1, 3 do
                xi.test.world:tick()
            end

            assertSame(dbRows, invRowsOf(charid, item.FIRE_CRYSTAL), 'the logout wrote the inventory')
            -- the logout completes; the test engine cannot log the same character in again afterwards (a real client goes
            -- back through the login server), so the next login is the LoadChar path the relog tests (T12) exercise
            assert(leftZoneAfterFailClosed(p:getName()), 'the server did not take the character out of the zone')
        end)

        it('a memory change that cannot follow a known commit fails closed; logout writes nothing stale (T11)', function()
            -- put = full deposit, part = partial deposit (2 of 4), take = withdrawal. Memory is left stale on purpose
            -- (and the item marked dirty, so the inventory flush runs on logout).
            for _, op in ipairs({ 'put', 'part', 'take' }) do
                XiTroveTest.reset()
                local p      = spawn()
                local charid = p:getID()
                p:addItem(item.WIND_CRYSTAL, 4)
                local slot = slotOf(p, item.WIND_CRYSTAL)
                local row
                if op == 'take' then
                    row = put(p, slot).row
                else
                    XiTroveTest.setMemoryExtra(p, slot, EMPTY, true)
                end

                XiTroveTest.setFault('memory-fail')
                local r
                if op == 'put' then
                    r = put(p, slot)
                elseif op == 'part' then
                    r = put(p, slot, 2)
                else
                    r = take(p, row)
                end

                XiTroveTest.clearFault()
                assert(not r.ok and r.code == 'halted', op .. ': ' .. tostring(r.code))
                assert(XiTroveTest.charStatus(p) ~= 0, op .. ': not logged out')
                local expected = ({ put = 0, part = 2, take = 4 })[op]
                local inDb     = 0
                for _, it in ipairs(invRowsOf(charid, item.WIND_CRYSTAL)) do
                    inDb = inDb + it.quantity
                end

                assert(inDb == expected, op .. ': the database holds ' .. inDb .. ', expected ' .. expected)
                local dbRows = XiTroveTest.inventoryRows(charid)
                for _ = 1, 3 do
                    xi.test.world:tick()
                end

                assertSame(dbRows, XiTroveTest.inventoryRows(charid), op .. ': the logout wrote the inventory')
                assert(leftZoneAfterFailClosed(p:getName()), op .. ': the server did not take the character out of the zone')
            end
        end)

        it('T5: locking reads with a second connection holding the account row', function()
            local p     = spawn()
            local accid = accidOf(p)
            XiTroveInfo(p)
            local plain = XiTroveTest.lockProbe(accid, 'plain', 1200, 777)
            assert(plain.ok and plain.holderOk, 'plain probe')
            assert(plain.waitedMs < 600 and plain.seen == 0, 'a plain read waited or saw uncommitted data: ' .. plain.waitedMs .. ' ms, ' .. plain.seen)

            local auto = XiTroveTest.lockProbe(accid, 'autocommit-for-update', 1200, 778)
            print(string.format('[xitrove] autocommit SELECT ... FOR UPDATE waited %d ms and saw rev %d', auto.waitedMs, auto.seen))

            local tx = XiTroveTest.lockProbe(accid, 'tx-for-update', 1200, 779)
            assert(tx.ok and tx.holderOk, 'tx probe')
            assert(tx.waitedMs >= 1000 and tx.seen == 779, 'the explicit locking read did not wait for the commit: ' .. tx.waitedMs .. ' ms, saw ' .. tx.seen)

            local rolled = XiTroveTest.lockProbe(accid, 'tx-for-update', 1200, -1)
            assert(rolled.waitedMs >= 1000 and rolled.seen == 779, 'after a rollback: ' .. rolled.waitedMs .. ' ms, saw ' .. rolled.seen)

            -- the measurements, for the record (XITROVE_TEST_DIR, else the system temp folder)
            local out = io.open(XiTroveTest.scratchDir() .. '/xitrove-T5-lockprobe.txt', 'w')
            if out then
                out:write('second connection holds warehouse_account FOR UPDATE in an explicit transaction for 1200 ms\n')
                out:write(string.format('plain read:                         waited %d ms, saw rev %d (holder wrote 777, not committed yet)\n', plain.waitedMs, plain.seen))
                out:write(string.format('autocommit SELECT ... FOR UPDATE:   waited %d ms, saw rev %d (holder commits 778)\n', auto.waitedMs, auto.seen))
                out:write(string.format('explicit tx SELECT ... FOR UPDATE:  waited %d ms, saw rev %d (holder commits 779)\n', tx.waitedMs, tx.seen))
                out:write(string.format('explicit tx, holder rolls back:     waited %d ms, saw rev %d (the committed 779 stays)\n', rolled.waitedMs, rolled.seen))
                out:close()
            end
        end)

        it('capacity holds when another connection fills the trove while a deposit waits', function()
            local p     = spawn()
            local accid = accidOf(p)
            XiTroveInfo(p)
            XiTroveTest.setCapacity(accid, 3)
            p:addItem(item.WIND_CRYSTAL, 2)
            XiTroveTest.holdAccount(accid, 3, 800) -- another session holds the lock and adds 3 stacks
            local r = put(p, slotOf(p, item.WIND_CRYSTAL))
            XiTroveTest.joinHolder()
            assert(not r.ok and r.code == 'full', 'capacity exceeded: ' .. tostring(r.code))
            assert(#XiTroveTest.troveRows(accid) == 3, 'rows: ' .. #XiTroveTest.troveRows(accid))
            assert(p:getItemCount(item.WIND_CRYSTAL) == 2, 'memory changed')
        end)

        it('T16: the engine check refuses a non-InnoDB table', function()
            assert(XiTroveTest.engineCheck({ 'char_inventory', 'warehouse_item', 'warehouse_log' }).ok, 'InnoDB tables refused')
            XiTroveTest.makeMyIsamProbe(true)
            local r = XiTroveTest.engineCheck({ 'warehouse_item', 'xitrove_myisam_probe' })
            assert(not r.ok and string.find(r.problem, 'MyISAM'), 'MyISAM accepted: ' .. tostring(r.problem))
        end)
    end)
end)
