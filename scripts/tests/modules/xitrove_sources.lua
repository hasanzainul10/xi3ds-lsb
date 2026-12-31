-----------------------------------
-- XITrove: a deposit straight from the Mog Satchel, Sack or Case (2026-12-10, Minx on Discord: "allow trove to see
-- other bags"; owner: Satchel, Sack and Case, no Wardrobes). Against the real C++ module (depositSource, apiPut,
-- apiInvSlot, apiSources) and the !trove adapter (inv / put / bput with the container word, srcs).
-- Disposable test database only; XiTroveTest exists only in the xi_test binary.
-----------------------------------
local X = require('modules/custom/lua/xitrove')

local SATCHEL, SACK, CASE = 5, 6, 7
local WIND_CRYSTAL = 4098 -- stacks to 12
local ECHO_DROPS   = 4151 -- stacks to 12

local counter = 0
local function newReqId()
    counter = counter + 1
    return string.format('s%05d%04d', os.time() % 100000, counter)
end

local function split(text)
    local out = {}
    for part in string.gmatch(text .. '|', '([^|]*)|') do
        out[#out + 1] = part
    end

    return out
end

-- one adapter request -> the answer rows { kind, fields... } (the end line checked)
local function ask(player, line)
    local raw = {}
    X.handle(player, line, function(l) raw[#raw + 1] = l end)
    local rows = {}
    for i, l in ipairs(raw) do
        local f = split(l)
        assert(f[1] == 'XT1', 'not a protocol line: ' .. l)
        if i < #raw then
            local row = { kind = f[4] }
            for k = 5, #f do
                row[#row + 1] = f[k]
            end

            rows[#rows + 1] = row
        else
            assert(f[3] == 'end' and tonumber(f[4]) == #raw - 1, 'the end line: ' .. l)
        end
    end

    return rows
end

describe('Module: xitrove deposit from the Satchel, Sack and Case', function()
    local players, recruits = {}, {}

    local function spawn()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        players[#players + 1] = p
        assert(XiTroveInfo(p).ok, 'fixture: the trove of a new character')
        return p, XiTroveTest.accid(p)
    end

    local function scopeOf(p)
        return XiTroveTest.scope(p:getID())
    end

    -- a bag of this size (0 = closed)
    local function bagSize(p, container, size)
        local now = p:getContainerSize(container)
        if now ~= size then
            p:changeContainerSize(container, size - now)
        end

        assert(p:getContainerSize(container) == size, 'fixture: bag ' .. container .. ' size')
    end

    local function stackIn(p, container, itemId, qty)
        bagSize(p, container, math.max(p:getContainerSize(container), 30))
        local slot = XiTroveTest.addToContainer(p, container, itemId, qty)
        assert(slot and slot > 0, 'fixture: a stack in bag ' .. container)
        return slot
    end

    local function rowsAt(p, location)
        local out = {}
        for _, row in ipairs(XiTroveTest.inventoryRows(p:getID())) do
            if row.location == location then
                out[#out + 1] = row
            end
        end

        return out
    end

    before_each(function()
        XiTroveTest.reset()
        XiTroveTest.setEnabled(true)
        XiTroveTest.coopGuestTable(false)
        players, recruits = {}, {}
    end)

    after_each(function()
        for _, id in ipairs(recruits) do
            XiTroveTest.cleanRecruit(id)
        end

        for _, p in ipairs(players) do
            XiTroveTest.cleanMates(p:getID())
            XiTroveTest.cleanAccount(XiTroveTest.accid(p))
        end

        XiTroveTest.setBagsAvailable(nil)
        XiTroveTest.reset()
    end)

    it('a whole stack goes from the Mog Satchel into the trove: memory, its row, the log', function()
        local p, accid = spawn()
        local slot = stackIn(p, SATCHEL, WIND_CRYSTAL, 12)
        assert(#rowsAt(p, SATCHEL) == 1, 'fixture: the satchel row')

        local view = XiTroveInvSlot(p, slot, SATCHEL)
        assert(view.ok and view.itemId == WIND_CRYSTAL and view.qty == 12, 'the slot view of the satchel: ' .. tostring(view.code))
        local r = XiTrovePut(p, scopeOf(p), newReqId(), slot, WIND_CRYSTAL, 12, view.fp, SATCHEL)
        assert(r.ok and r.op == 'put' and r.left == 0, 'put: ' .. tostring(r.code))
        assert(XiTroveTest.containerItem(p, SATCHEL, slot) == nil, 'the satchel still holds it in memory')
        assert(#rowsAt(p, SATCHEL) == 0, 'the satchel row is still there')
        local trove = XiTroveTest.troveRows(accid)
        assert(#trove == 1 and trove[1].itemid == WIND_CRYSTAL and trove[1].quantity == 12, 'the trove row')
        local logs = XiTroveTest.logRows(accid)
        local log  = logs[#logs]
        assert(log.op == 'put' and string.find(log.params, '|from=5', 1, true), 'log params: ' .. tostring(log.params))
    end)

    it('a part of a stack from the Mog Sack: the rest stays, in memory and in its row', function()
        local p, accid = spawn()
        local slot = stackIn(p, SACK, WIND_CRYSTAL, 12)
        local view = XiTroveInvSlot(p, slot, SACK)
        local r = XiTrovePut(p, scopeOf(p), newReqId(), slot, WIND_CRYSTAL, 5, view.fp, SACK)
        assert(r.ok and r.left == 7, 'put: ' .. tostring(r.code))
        local left = XiTroveTest.containerItem(p, SACK, slot)
        assert(left and left.qty == 7, 'memory: ' .. tostring(left and left.qty))
        local rows = rowsAt(p, SACK)
        assert(#rows == 1 and rows[1].quantity == 7, 'the sack row')
        assert(XiTroveTest.troveRows(accid)[1].quantity == 5, 'the trove row')
    end)

    it('the Mog Case into a squad mate\'s bag (bput)', function()
        local p, accid = spawn()
        local mate = XiTroveTest.makeMate(p:getID(), 1)
        assert(mate and mate > 0, 'fixture: a squad mate')
        local slot = stackIn(p, CASE, ECHO_DROPS, 4)
        local view = XiTroveInvSlot(p, slot, CASE)
        local r = XiTroveBagPut(p, mate, scopeOf(p), newReqId(), slot, ECHO_DROPS, 4, view.fp, CASE)
        assert(r.ok and r.op == 'bput', 'bput: ' .. tostring(r.code))
        assert(XiTroveTest.containerItem(p, CASE, slot) == nil and #rowsAt(p, CASE) == 0, 'the case still holds it')
        assert(#XiTroveTest.bagRows(accid) == 1, 'the bag row')
    end)

    -- an enlisted mate's bag is its recruit's own inventory (2026-12-11; owner 2026-12-11: a recruit takes the same
    -- sources as a squad mate)
    it('the Mog Satchel and Sack into a recruit\'s own bags: whole, in part, replayed, refused', function()
        local p, accid = spawn()
        local bot = XiTroveTest.makeRecruit('Sourcerec')
        assert(bot and bot > 0, 'fixture: a recruit')
        recruits[#recruits + 1] = bot

        local slot = stackIn(p, SATCHEL, WIND_CRYSTAL, 12)
        local view = XiTroveInvSlot(p, slot, SATCHEL)
        local id   = newReqId()
        local r    = XiTroveRecruitPut(p, bot, scopeOf(p), id, slot, WIND_CRYSTAL, 12, view.fp, SATCHEL)
        assert(r.ok and r.op == 'rput' and r.left == 0, 'rput: ' .. tostring(r.code))
        assert(XiTroveTest.containerItem(p, SATCHEL, slot) == nil and #rowsAt(p, SATCHEL) == 0, 'the satchel still holds it')
        local logs = XiTroveTest.logRows(accid)
        assert(logs[#logs].op == 'rput' and string.find(logs[#logs].params, '|from=5', 1, true), 'log params: ' .. tostring(logs[#logs].params))

        bagSize(p, SACK, 30)
        local again = XiTroveRecruitPut(p, bot, scopeOf(p), id, slot, WIND_CRYSTAL, 12, view.fp, SATCHEL)
        assert(again.ok and again.replay == true, 'replay: ' .. tostring(again.code))
        assert(XiTroveRecruitPut(p, bot, scopeOf(p), id, slot, WIND_CRYSTAL, 12, view.fp, SACK).code == 'reqid', 'another source with the same id')

        local sackSlot = stackIn(p, SACK, ECHO_DROPS, 9)
        local sv       = XiTroveInvSlot(p, sackSlot, SACK)
        local part     = XiTroveRecruitPut(p, bot, scopeOf(p), newReqId(), sackSlot, ECHO_DROPS, 4, sv.fp, SACK)
        assert(part.ok and part.left == 5, 'a part: ' .. tostring(part.code))
        local rest = rowsAt(p, SACK)
        assert(XiTroveTest.containerItem(p, SACK, sackSlot).qty == 5 and #rest == 1 and rest[1].quantity == 5, 'the rest in the sack')

        local held = {}
        for _, row in ipairs(XiTroveTest.inventoryRows(bot)) do
            if row.slot ~= 0 then
                held[row.itemId] = (held[row.itemId] or 0) + row.quantity
            end
        end

        assert(held[WIND_CRYSTAL] == 12 and held[ECHO_DROPS] == 4, 'the recruit holds ' .. tostring(held[WIND_CRYSTAL]) .. ' / ' .. tostring(held[ECHO_DROPS]))

        bagSize(p, CASE, 0)
        assert(XiTroveRecruitPut(p, bot, scopeOf(p), newReqId(), 1, ECHO_DROPS, 1, sv.fp, CASE).code == 'closed', 'a closed case')
        assert(XiTroveRecruitPut(p, bot, scopeOf(p), newReqId(), 1, ECHO_DROPS, 1, sv.fp, 8).code == 'badreq', 'a Wardrobe')
    end)

    it('the adapter: bput with the container word reaches the recruit of the mate in that slot', function()
        local p    = spawn()
        local mate = XiTroveTest.makeMate(p:getID(), 3)
        local bot  = XiTroveTest.makeRecruit('Sourceada')
        recruits[#recruits + 1] = bot
        local slot = stackIn(p, SATCHEL, ECHO_DROPS, 6)
        local view = XiTroveInvSlot(p, slot, SATCHEL)

        local main, R = xi.settings.main, xi.recruits
        local saved   = { main.XITROVE_ENABLED, main.XITROVE_SQUAD_BAGS }
        main.XITROVE_ENABLED, main.XITROVE_SQUAD_BAGS = true, true
        xi.recruits = { bagOf = function(_, mateId) return mateId == mate and bot or nil end }
        local ok, rows = pcall(ask, p, string.format('2 tbput bput %s %s 3 %d %d 6 %s 5', scopeOf(p), newReqId(), slot, ECHO_DROPS, view.fp))
        xi.recruits = R
        main.XITROVE_ENABLED, main.XITROVE_SQUAD_BAGS = saved[1], saved[2]

        assert(ok, tostring(rows))
        assert(rows[1].kind == 'ok', 'bput: ' .. tostring(rows[1].kind) .. ' ' .. tostring(rows[1][1]))
        assert(XiTroveTest.containerItem(p, SATCHEL, slot) == nil, 'the satchel still holds it')
        local found = 0
        for _, row in ipairs(XiTroveTest.inventoryRows(bot)) do
            found = found + (row.itemId == ECHO_DROPS and row.quantity or 0)
        end

        assert(found == 6, 'the recruit holds ' .. found)
    end)

    it('refused: a closed bag, the Mog Safe, a Wardrobe, a number out of range', function()
        local p = spawn()
        bagSize(p, CASE, 0)
        assert(XiTroveInvSlot(p, 1, CASE).code == 'closed', 'a closed case')
        assert(XiTrovePut(p, scopeOf(p), newReqId(), 1, WIND_CRYSTAL, 1, '0123456789abcdef', CASE).code == 'closed', 'put from a closed case')
        for _, bad in ipairs({ 1, 2, 3, 4, 8, 255 }) do
            assert(XiTroveInvSlot(p, 1, bad).code == 'badreq', 'container ' .. bad .. ' was not refused')
            assert(XiTrovePut(p, scopeOf(p), newReqId(), 1, WIND_CRYSTAL, 1, '0123456789abcdef', bad).code == 'badreq', 'put from container ' .. bad)
        end
    end)

    it('a satchel stack sent as if it were in the inventory is stale; the inventory without the word works as before', function()
        local p, accid = spawn()
        local slot = stackIn(p, SATCHEL, WIND_CRYSTAL, 12)
        local view = XiTroveInvSlot(p, slot, SATCHEL)
        local r = XiTrovePut(p, scopeOf(p), newReqId(), slot, WIND_CRYSTAL, 12, view.fp)
        assert(not r.ok and (r.code == 'stale' or r.code == 'badreq'), 'a put without the word reached the satchel: ' .. tostring(r.code))
        assert(XiTroveTest.containerItem(p, SATCHEL, slot).qty == 12, 'the satchel stack changed')

        p:addItem(ECHO_DROPS, 3)
        local inv = p:findItem(ECHO_DROPS):getSlotID()
        local iv  = XiTroveInvSlot(p, inv)
        local ok  = XiTrovePut(p, scopeOf(p), newReqId(), inv, ECHO_DROPS, 3, iv.fp)
        assert(ok.ok, 'an inventory put: ' .. tostring(ok.code))
        local logs = XiTroveTest.logRows(accid)
        assert(not string.find(logs[#logs].params, 'from=', 1, true), 'an inventory put names a source: ' .. logs[#logs].params)
    end)

    it('the same request id: replayed with the same source, refused with another', function()
        local p = spawn()
        bagSize(p, SACK, 30) -- (open: a closed bag is refused before the request id is looked at)
        local slot = stackIn(p, SATCHEL, WIND_CRYSTAL, 12)
        local view = XiTroveInvSlot(p, slot, SATCHEL)
        local id = newReqId()
        assert(XiTrovePut(p, scopeOf(p), id, slot, WIND_CRYSTAL, 12, view.fp, SATCHEL).ok, 'first')
        local again = XiTrovePut(p, scopeOf(p), id, slot, WIND_CRYSTAL, 12, view.fp, SATCHEL)
        assert(again.ok and again.replay == true, 'replay: ' .. tostring(again.code))
        local other = XiTrovePut(p, scopeOf(p), id, slot, WIND_CRYSTAL, 12, view.fp, SACK)
        assert(other.code == 'reqid', 'another source with the same id: ' .. tostring(other.code))
    end)

    it('the adapter: srcs lists the open bags; inv and put carry the container word', function()
        local p, accid = spawn()
        bagSize(p, SATCHEL, 30)
        bagSize(p, SACK, 0)
        bagSize(p, CASE, 0)
        local s = ask(p, '2 tsrc srcs')
        assert(#s == 1 and s[1].kind == 'srcs' and #s[1] == 1 and s[1][1] == '5', 'srcs: ' .. table.concat(s[1] or {}, ','))
        bagSize(p, SACK, 30)
        s = ask(p, '2 tsrc srcs')
        assert(#s[1] == 2 and s[1][1] == '5' and s[1][2] == '6', 'srcs with the sack open')

        local slot = stackIn(p, SATCHEL, WIND_CRYSTAL, 9)
        local v = ask(p, '2 tinv inv ' .. slot .. ' 5')
        assert(v[1].kind == 'inv' and tonumber(v[1][3]) == 9 and v[2].kind == 'invx', 'inv with the word: ' .. tostring(v[1].kind) .. ' ' .. tostring(v[1][1]))
        local put = ask(p, string.format('2 tput put %s %s %d %d 9 %s 5', scopeOf(p), newReqId(), slot, WIND_CRYSTAL, v[1][7]))
        assert(put[1].kind == 'ok', 'put with the word: ' .. tostring(put[1].kind) .. ' ' .. tostring(put[1][1]))
        assert(XiTroveTest.troveRows(accid)[1].quantity == 9, 'the trove row')

        local bad = ask(p, '2 tinv inv ' .. slot .. ' x')
        assert(bad[1].kind == 'err' and bad[1][1] == 'badreq', 'a malformed container word')
        local closed = ask(p, '2 tinv inv 1 7')
        assert(closed[1].kind == 'err' and closed[1][1] == 'closed', 'a closed bag: ' .. tostring(closed[1][1]))
    end)
end)
