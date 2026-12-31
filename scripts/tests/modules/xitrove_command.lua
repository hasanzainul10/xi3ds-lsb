-----------------------------------
-- XITrove M2: the !trove chat command (modules/custom/lua/xitrove.lua), the server's half of the addon protocol.
-- The adapter is called the way the command handler calls it (one line of text for one character); its answer lines
-- are collected instead of being sent to the chat log. Includes the protocol fuzzing (M1 T18).
-- Disposable test database only; XiTroveTest exists only in the xi_test binary.
-----------------------------------
local X = require('modules/custom/lua/xitrove')

local item =
{
    FIRE_CRYSTAL = 4096,
    WIND_CRYSTAL = 4098,
    BRONZE_SWORD = 16535,
    HOURGLASS    = 4237,
}

local counter = 0
local function newReqId()
    counter = counter + 1
    return string.format('c%05d%04d', os.time() % 100000, counter)
end

local function split(text)
    local out, start = {}, 1
    while true do
        local at = string.find(text, '|', start, true)
        if not at then
            out[#out + 1] = string.sub(text, start)
            return out
        end

        out[#out + 1] = string.sub(text, start, at - 1)
        start = at + 1
    end
end

-- M3 (protocol 2). Most tests of this file were written as protocol-1 lines ("1 <tag> <op> ..."); `v2` turns such a
-- line into what a current addon sends: version 2 and, for put, take, stat and void, the character's scope of that
-- moment right after the op. `askRaw` sends a line exactly as given (the version and scope tests use it).
local SCOPED = { put = true, take = true, stat = true, void = true }
local function v2(player, line)
    local tag, op, rest = string.match(line, '^1 (%S+) (%S+)(.*)$')
    if tag == nil then
        return line
    end

    if SCOPED[op] then
        local scope = XiTroveTest.scope(player:getID())
        return '2 ' .. tag .. ' ' .. op .. ' ' .. (scope ~= '' and scope or '0000000000000000') .. rest
    end

    return '2 ' .. tag .. ' ' .. op .. rest
end

-- one request -> { lines = raw lines, rows = { { kind, fields... } }, plain = text or nil }
local function askRaw(player, line)
    local raw = {}
    X.handle(player, line, function(l) raw[#raw + 1] = l end)
    local r = { lines = raw, rows = {} }
    for i, l in ipairs(raw) do
        assert(#l <= X.REPLY_MAX, 'an answer line of ' .. #l .. ' bytes: ' .. l)
        assert(not string.find(l, '%c'), 'a control character in an answer line')
        local f = split(l)
        if f[1] ~= 'XT1' then
            assert(#raw == 1, 'a plain line mixed with protocol lines')
            r.plain = l
            return r
        end

        if i < #raw then
            assert(tonumber(f[3]) == i, 'line ' .. i .. ' is numbered ' .. tostring(f[3]))
            local row = { kind = f[4] }
            for k = 5, #f do
                row[#row + 1] = f[k]
            end

            r.rows[#r.rows + 1] = row
        else
            assert(f[3] == 'end' and tonumber(f[4]) == #raw - 1 and #f == 4, 'the end line: ' .. l)
        end

        r.tag = r.tag or f[2]
        assert(f[2] == r.tag, 'two tags in one answer')
    end

    return r
end

local function ask(player, line)
    return askRaw(player, v2(player, line))
end

local function err(r)
    return (#r.rows == 1 and r.rows[1].kind == 'err') and r.rows[1][1] or nil
end

local function slotOf(player, itemId)
    local found = player:findItem(itemId)
    return found and found:getSlotID() or nil
end

local function accidOf(player)
    return XiTroveTest.accid(player)
end

describe('Module: xitrove !trove command', function()
    local players = {}

    local function spawn(zone)
        local p = xi.test.world:spawnPlayer({ zone = zone or xi.zone.GM_HOME })
        players[#players + 1] = p
        return p
    end

    -- inv + put through the protocol, as the addon does it
    local function put(p, slot, qty, id)
        local v = ask(p, '1 tinv inv ' .. slot)
        assert(v.rows[1].kind == 'inv', 'inv: ' .. tostring(err(v)))
        local itemId, have, fp = v.rows[1][2], tonumber(v.rows[1][3]), v.rows[1][7]
        return ask(p, string.format('1 tput put %s %d %s %d %s', id or newReqId(), slot, itemId, qty or have, fp)), v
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
            XiTroveTest.cleanAccount(accidOf(p))
        end

        XiTroveTest.coopGuestTable(false)
        XiTroveTest.reset()
    end)

    it('is registered as the command "trove" for every player', function()
        local found
        for _, entry in ipairs(xi.module.commandRegistry or {}) do
            if entry.name == 'trove' then
                found = entry.command
            end
        end

        -- (the registry is emptied once the commands are published; then the command table is the published one)
        found = found or (xi.commands and xi.commands.trove) or nil
        if found then
            assert(found.cmdprops.permission == 0 and found.cmdprops.parameters == 's', 'cmdprops')
        end

        assert(type(X.handle) == 'function' and X.VERSION == 2, 'the adapter module') -- (M3: protocol 2)
    end)

    it('answers a hand-typed !trove with one plain line and no internals', function()
        local p = spawn()
        local r = ask(p, '')
        assert(r.plain and string.find(r.plain, '0 of 1000 slots', 1, true), 'plain info: ' .. tostring(r.plain))
        assert(not string.find(r.plain, tostring(accidOf(p)), 1, true), 'the account id is in the line')
        for _, typed in ipairs({ 'help', 'put 1 2 3', 'x y z', '1', '1 ab', '1 TAG1 info', '1 ta info', '1 tagtoolong12 info', 'abc defg info' }) do
            local h = ask(p, typed)
            assert(h.plain and not string.find(h.plain, 'XT1', 1, true), 'hand-typed "' .. typed .. '": ' .. tostring(h.lines[1]))
        end

        p:setCharVar('COOP_GUEST', 1)
        assert(ask(p, '').plain == 'Your trove stays in your home world while you are visiting.', 'visitor line')
        p:setCharVar('COOP_GUEST', 0)
        XiTroveTest.setEnabled(false)
        assert(ask(p, '').plain == 'Trove is not switched on in this world.', 'disabled line')
    end)

    it('info, page, item and inv answer in the documented shapes', function()
        local p = spawn()
        p:addItem(item.WIND_CRYSTAL, 7)
        local slot = slotOf(p, item.WIND_CRYSTAL)

        local info = ask(p, '1 tag1 info')
        -- (2026-12-03 evening) nine fields: the ninth says whether the world has squad bags (level 3)
        assert(#info.rows == 1 and info.rows[1].kind == 'info' and #info.rows[1] == 9, 'info shape: ' .. #info.rows[1])
        assert(info.rows[1][9] == '0' or info.rows[1][9] == '1', 'the bags field: ' .. tostring(info.rows[1][9]))
        assert(#info.rows[1][8] == 16 and string.match(info.rows[1][8], '^[0-9a-f]+$'), 'scope: ' .. tostring(info.rows[1][8]))
        assert(info.rows[1][1] == '0' and info.rows[1][2] == '1000' and info.rows[1][4] == '1' and info.rows[1][5] == '-' and info.rows[1][6] == '-', 'info values')
        assert(tonumber(info.rows[1][7]) == X.MAX_PAGE, 'max page')

        local v = ask(p, '1 tag2 inv ' .. slot)
        assert(#v.rows == 2 and v.rows[1].kind == 'inv' and v.rows[2].kind == 'invx', 'inv shape')
        assert(tonumber(v.rows[1][1]) == slot and tonumber(v.rows[1][2]) == item.WIND_CRYSTAL and v.rows[1][3] == '7' and v.rows[1][5] == '-', 'inv values')
        assert(#v.rows[1][7] == 16 and v.rows[2][2] == string.rep('0', 48), 'fingerprint / extra')

        local r = put(p, slot, 4)
        assert(r.rows[1].kind == 'ok' and r.rows[1][1] == 'put' and r.rows[1][5] == '4' and r.rows[1][6] == '3' and r.rows[1][8] == '0', 'put answer')
        local row = tonumber(r.rows[1][3])

        local page = ask(p, '1 tag3 page 0 20')
        assert(#page.rows == 2 and page.rows[1].kind == 'row' and page.rows[2].kind == 'pg', 'page shape')
        assert(tonumber(page.rows[1][1]) == row and tonumber(page.rows[1][2]) == item.WIND_CRYSTAL and page.rows[1][3] == '4' and page.rows[1][4] == '-', 'row')
        assert(page.rows[2][1] == '1' and page.rows[2][2] == '0' and page.rows[2][4] == '0', 'pg')

        local it = ask(p, '1 tag4 item ' .. row)
        assert(#it.rows == 2 and it.rows[1].kind == 'item' and it.rows[2].kind == 'itemx', 'item shape')
        assert(tonumber(it.rows[1][1]) == row and it.rows[1][3] == '4' and it.rows[1][4] == '12' and it.rows[1][5] == '-' and #it.rows[1][7] == 16, 'item values')

        local t = ask(p, string.format('1 tag5 take %s %d %d 4', newReqId(), row, item.WIND_CRYSTAL))
        assert(t.rows[1].kind == 'ok' and t.rows[1][1] == 'take' and t.rows[1][5] == '4' and t.rows[1][6] == '0', 'take answer')
        assert(p:getItemCount(item.WIND_CRYSTAL) == 7, 'crystals back')
    end)

    it('a signature and extra data cross the wire as hex and match the stored instance', function()
        local p = spawn()
        p:addItem({ id = 671, quantity = 3, signature = 'Tester' })
        local slot = slotOf(p, 671)
        local v = ask(p, '1 tsig inv ' .. slot)
        assert(v.rows[2][1] == '546573746572', 'signature hex: ' .. tostring(v.rows[2][1]))
        local mem = XiTroveTest.memoryItem(p, slot)
        assert(v.rows[2][2] == mem.extra, 'inv extra is not the in-memory instance')
        local r = put(p, slot)
        local it = ask(p, '1 tsg2 item ' .. r.rows[1][3])
        assert(it.rows[2][1] == '546573746572' and it.rows[2][2] == mem.extra, 'stored instance on the wire')
    end)

    it('pages are bounded and chunked: at most MAX_PAGE rows, every line within the limit', function()
        local p = spawn()
        ask(p, '1 tag1 info')
        for _ = 1, X.MAX_PAGE * 2 + 3 do
            XiTroveTest.insertTroveRow(accidOf(p), item.FIRE_CRYSTAL, 12, 'Somebodyelse', 0)
        end

        assert(err(ask(p, '1 tag2 page 0 ' .. (X.MAX_PAGE + 1))) == 'badreq', 'a page larger than MAX_PAGE')
        local seen, after, pages = 0, 0, 0
        repeat
            local page = ask(p, '1 tag3 page ' .. after .. ' ' .. X.MAX_PAGE)
            local pg = page.rows[#page.rows]
            assert(pg.kind == 'pg' and tonumber(pg[1]) == #page.rows - 1 and #page.rows - 1 <= X.MAX_PAGE, 'pg line')
            for i = 1, #page.rows - 1 do
                assert(tonumber(page.rows[i][1]) > after, 'rows not in rising order')
                after = tonumber(page.rows[i][1])
                seen = seen + 1
            end

            pages = pages + 1
        until pg[2] == '0'
        assert(seen == X.MAX_PAGE * 2 + 3 and pages == 3, 'rows/pages: ' .. seen .. '/' .. pages)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Performance 1.2: "rows", the whole trove many stacks to a request
    ---------------------------------------------------------------------------------------------------------------
    -- one "rows" answer -> { rows = { { id, itemId, qty, flags } }, count, more, rev, after, last, lines } or the err code
    local function rowsOf(p, after, count, scope)
        local r = askRaw(p, string.format('2 trws rows %s %d %d', scope or XiTroveTest.scope(p:getID()), after, count))
        if err(r) then
            return nil, err(r)
        end

        local out = { rows = {}, lines = #r.lines }
        local previous = after
        for i, line in ipairs(r.rows) do
            if i < #r.rows then
                assert(line.kind == 'rs' and #line >= 1, 'a line of rows: ' .. tostring(line.kind))
                for _, text in ipairs(line) do
                    local step, itemId, qty, flags = string.match(text, '^([0-9a-z]+),([0-9a-z]+),([0-9a-z]+),?([sxuc]*)$')
                    assert(step, 'a row: ' .. text)
                    previous = previous + tonumber(step, 36)
                    out.rows[#out.rows + 1] = { id = previous, itemId = tonumber(itemId, 36), qty = tonumber(qty, 36), flags = flags }
                end
            else
                assert(line.kind == 'rp' and #line == 5, 'the closing line')
                out.count, out.more, out.rev, out.after, out.last = tonumber(line[1]), line[2] == '1', tonumber(line[3]), tonumber(line[4]), tonumber(line[5])
            end
        end

        assert(out.count == #out.rows and out.after == after and out.last == previous, 'the closing line does not describe the rows')
        return out
    end

    it('(1.2) rows: the same stacks as page, several to a line, in the same order, within every limit', function()
        local p     = spawn()
        local accid = accidOf(p)
        ask(p, '1 tag1 info')
        XiTroveTest.setCapacity(accid, 2000)
        for i = 1, 450 do
            XiTroveTest.insertTroveRow(accid, (i % 3 == 0) and item.WIND_CRYSTAL or item.FIRE_CRYSTAL, 1 + i % 12, (i % 50 == 0) and 'Tester' or '', 0)
        end

        local db = XiTroveTest.troveRows(accid)
        assert(#db == 450, 'fixture')

        -- the whole trove in three requests, each continuing after the last row of the one before
        local got, after, requests, rev = {}, 0, 0, nil
        repeat
            local part = rowsOf(p, after, X.MAX_BULK)
            assert(part, 'a rows answer')
            assert(#part.rows <= X.MAX_BULK and part.lines <= 64, 'too much for one answer: ' .. #part.rows .. ' rows, ' .. part.lines .. ' lines')
            rev = rev or part.rev
            assert(part.rev == rev, 'the revision changed without a transfer')
            for _, row in ipairs(part.rows) do
                got[#got + 1] = row
            end

            after    = part.last
            requests = requests + 1
        until not part.more

        assert(requests == 3 and #got == 450, 'requests / rows: ' .. requests .. ' / ' .. #got)
        for i, row in ipairs(db) do
            local mine = got[i]
            assert(mine.id == row.id and mine.itemId == row.itemid and mine.qty == row.quantity, 'row ' .. i .. ' differs from the database')
            assert((mine.flags == 's') == (row.signature ~= ''), 'the signed mark of row ' .. i)
        end

        -- exactly what "page" says, row for row (ids, items, quantities, marks, revision)
        local viaPage, at = {}, 0
        repeat
            local page = ask(p, '1 tag3 page ' .. at .. ' ' .. X.MAX_PAGE)
            local pg   = page.rows[#page.rows]
            for i = 1, #page.rows - 1 do
                viaPage[#viaPage + 1] = page.rows[i]
                at = tonumber(page.rows[i][1])
            end

            assert(tonumber(pg[3]) == rev, 'page and rows name different revisions')
        until pg[2] == '0'
        assert(#viaPage == #got, 'page and rows give different numbers of rows')
        for i, row in ipairs(viaPage) do
            local flags = row[4] == '-' and '' or row[4]
            assert(tonumber(row[1]) == got[i].id and tonumber(row[2]) == got[i].itemId and tonumber(row[3]) == got[i].qty and flags == got[i].flags,
                'row ' .. i .. ' differs between page and rows')
        end

        -- a smaller count is honoured; more = there is something after it
        local few = rowsOf(p, 0, 7)
        assert(#few.rows == 7 and few.more == true and few.rows[7].id == db[7].id, 'seven rows')
        local tail = rowsOf(p, db[449].id, 50)
        assert(#tail.rows == 1 and tail.more == false and tail.rows[1].id == db[450].id, 'the last row')
        local none = rowsOf(p, db[450].id, 50)
        assert(#none.rows == 0 and none.more == false and none.last == db[450].id and none.rev == rev, 'nothing after the last row')

        -- reading changes nothing
        assert(#XiTroveTest.troveRows(accid) == 450 and #XiTroveTest.logRows(accid) == 0 and XiTroveTest.accountRow(accid)[1].rev == rev, 'a reading changed something')
    end)

    it('(1.2) rows: the largest numbers still fit a line', function()
        local p     = spawn()
        local accid = accidOf(p)
        ask(p, '1 tag1 info')
        for _ = 1, 60 do
            XiTroveTest.insertTroveRow(accid, 65534, 4294967295, 'Averylongsignature', 0) -- (an unknown item, signed, the largest quantity)
        end

        local part = rowsOf(p, 0, X.MAX_BULK)
        assert(part and #part.rows == 60 and part.lines <= 64, 'sixty of the longest rows: ' .. tostring(part and part.lines))
        assert(part.rows[60].qty == 4294967295 and part.rows[60].itemId == 65534 and string.find(part.rows[60].flags, 's', 1, true), 'the values')
    end)

    it('(1.2) rows: refused without the right scope, above the limit, for another account, when switched off', function()
        local p, q = spawn(), spawn()
        ask(p, '1 tag1 info')
        ask(q, '1 tag1 info')
        for _ = 1, 5 do
            XiTroveTest.insertTroveRow(accidOf(p), item.FIRE_CRYSTAL, 12, '', 0)
        end

        local scope = XiTroveTest.scope(p:getID())
        local _, code = rowsOf(p, 0, 200, '00000000000000aa')
        assert(code == 'epoch', 'another scope: ' .. tostring(code))
        _, code = rowsOf(p, 0, 200, XiTroveTest.scope(q:getID()))
        assert(code == 'epoch', 'another character\'s scope: ' .. tostring(code))
        assert(err(askRaw(p, '2 trws rows 0 200')) == 'badreq', 'no scope')
        assert(err(askRaw(p, string.format('2 trws rows %s 0 %d', scope, X.MAX_BULK + 1))) == 'badreq', 'more than MAX_BULK')
        assert(err(askRaw(p, string.format('2 trws rows %s 0 0', scope))) == 'badreq', 'a count of nothing')
        assert(err(askRaw(p, string.format('2 trws rows %s -1 5', scope))) == 'badreq', 'a negative start')
        assert(err(askRaw(p, string.format('2 trws rows %s 0 5 6', scope))) == 'badreq', 'a word too many')
        assert(err(askRaw(p, string.format('1 trws rows %s 0 5', scope))) == 'version', 'protocol 1')

        -- the other account sees nothing of it
        local other = rowsOf(q, 0, 200)
        assert(other and #other.rows == 0, 'another account\'s rows')

        p:setCharVar('COOP_GUEST', 1)
        _, code = rowsOf(p, 0, 200, scope)
        assert(code == 'visitor', 'a visitor: ' .. tostring(code))
        p:setCharVar('COOP_GUEST', 0)
        XiTroveTest.setEnabled(false)
        local r = askRaw(p, string.format('2 trws rows %s 0 200', scope))
        assert(err(r) == 'disabled', 'switched off: ' .. tostring(err(r)))
        XiTroveTest.setEnabled(true)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- Merge Stacks through the adapter
    ---------------------------------------------------------------------------------------------------------------
    it('(merge) merge: the answer line, a replay, nothing to join, status, and a server without the request', function()
        local p     = spawn()
        local accid = accidOf(p)
        ask(p, '1 tag1 info')
        local scope = XiTroveTest.scope(p:getID())
        XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 5, '', 0)
        XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 6, '', 0)
        XiTroveTest.insertTroveRow(accid, item.WIND_CRYSTAL, 12, '', 0)
        local rev = XiTroveTest.accountRow(accid)[1].rev

        local id = newReqId()
        local r  = askRaw(p, string.format('2 tmrg merge %s %s', scope, id))
        assert(#r.rows == 1 and r.rows[1].kind == 'merge' and #r.rows[1] == 7, 'the answer line: ' .. tostring(r.lines[1]))
        -- merge|reqid|slots freed|kinds of item|stacks before|stacks after|rev|replay
        assert(r.rows[1][1] == id and r.rows[1][2] == '1' and r.rows[1][3] == '1' and r.rows[1][4] == '3' and r.rows[1][5] == '2'
            and tonumber(r.rows[1][6]) == rev + 1 and r.rows[1][7] == '0', 'its fields: ' .. tostring(r.lines[1]))
        assert(#XiTroveTest.troveRows(accid) == 2 and #XiTroveTest.mergeRows(accid) == 2, 'the database')

        -- the same line again: the first answer, marked as a replay, nothing joined again
        XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 1, '', 0)
        local again = askRaw(p, string.format('2 tmrg merge %s %s', scope, id))
        assert(again.rows[1].kind == 'merge' and again.rows[1][2] == '1' and again.rows[1][7] == '1' and #XiTroveTest.troveRows(accid) == 3, 'the replay: ' .. tostring(again.lines[1]))

        -- status: a merge is reported as op merge, with the slots freed and the stacks left
        local st = askRaw(p, string.format('2 tstt stat %s %s', scope, id))
        assert(st.rows[1].kind == 'stat' and st.rows[1][2] == '1' and st.rows[1][3] == 'merge' and st.rows[1][4] == '0' and st.rows[1][5] == '0'
            and st.rows[1][6] == '1' and st.rows[1][7] == '2' and tonumber(st.rows[1][8]) == rev + 1, 'status of a merge: ' .. tostring(st.lines[1]))

        -- a new request joins the stack that came since; then there is nothing left to join
        local next = askRaw(p, string.format('2 tmrg merge %s %s', scope, newReqId()))
        assert(next.rows[1].kind == 'merge' and next.rows[1][2] == '1', 'the next merge: ' .. tostring(next.lines[1]))
        assert(err(askRaw(p, string.format('2 tmrg merge %s %s', scope, newReqId()))) == 'nothing', 'nothing to join')

        -- malformed, unscoped, wrong scope
        assert(err(askRaw(p, '2 tmrg merge ' .. newReqId())) == 'badreq', 'no scope')
        assert(err(askRaw(p, string.format('2 tmrg merge %s', scope))) == 'badreq', 'no request id')
        assert(err(askRaw(p, string.format('2 tmrg merge %s %s extra', scope, newReqId()))) == 'badreq', 'a word too many')
        assert(err(askRaw(p, string.format('2 tmrg merge %s %s', '00000000000000aa', newReqId()))) == 'epoch', 'another scope')
        assert(err(askRaw(p, string.format('1 tmrg merge %s %s', scope, newReqId()))) == 'version', 'protocol 1')

        -- a database without the merge table: refused with its own code
        XiTroveTest.setMergeAvailable(false)
        assert(err(askRaw(p, string.format('2 tmrg merge %s %s', scope, newReqId()))) == 'nomerge', 'no merge table')
        XiTroveTest.setMergeAvailable(nil)

        -- a map server built before Merge Stacks (no XiTroveMerge): the request is unknown to it, like to an older adapter
        local real = rawget(_G, 'XiTroveMerge')
        rawset(_G, 'XiTroveMerge', nil)
        local old = askRaw(p, string.format('2 tmrg merge %s %s', scope, newReqId()))
        rawset(_G, 'XiTroveMerge', real)
        assert(err(old) == 'badreq', 'a server without the request: ' .. tostring(err(old)))

        -- another account is not touched, and gets its own answer
        local q = spawn()
        ask(q, '1 tag1 info')
        assert(err(askRaw(q, string.format('2 tmrg merge %s %s', XiTroveTest.scope(q:getID()), newReqId()))) == 'nothing', 'another account')
    end)

    it('(1.2) rows: an answer is put together from one revision only', function()
        local p     = spawn()
        local accid = accidOf(p)
        ask(p, '1 tag1 info')
        for _ = 1, 120 do
            XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 12, '', 0)
        end

        local real  = rawget(_G, 'XiTrovePage')
        local calls = 0
        -- the trove changes once, between the first and the second part: the answer is built again and is whole
        rawset(_G, 'XiTrovePage', function(...)
            local r = real(...)
            calls = calls + 1
            if calls == 2 and type(r) == 'table' and r.rev then
                r.rev = r.rev + 1
            end

            return r
        end)
        local ok, part = pcall(rowsOf, p, 0, 200)
        rawset(_G, 'XiTrovePage', real)
        assert(ok and part and #part.rows == 120 and calls == 2 + 3, 'built again: ' .. tostring(calls) .. ' calls / ' .. tostring(part))

        -- it keeps changing: no answer is made up from parts of different revisions - err|busy, the addon asks again
        calls = 0
        rawset(_G, 'XiTrovePage', function(...)
            local r = real(...)
            calls = calls + 1
            if type(r) == 'table' and r.rev then
                r.rev = r.rev + calls
            end

            return r
        end)
        local okBusy, _, code = pcall(rowsOf, p, 0, 200)
        rawset(_G, 'XiTrovePage', real)
        assert(okBusy and code == 'busy' and calls == 2 * X.BULK_TRIES, 'kept changing: ' .. tostring(code) .. ' after ' .. calls .. ' calls')
    end)

    it('refuses malformed requests before anything happens', function()
        local p = spawn()
        p:addItem(item.WIND_CRYSTAL, 5)
        local slot = slotOf(p, item.WIND_CRYSTAL)
        local v = ask(p, '1 tinv inv ' .. slot)
        local fp = v.rows[1][7]
        local before = { inv = XiTroveTest.inventoryRows(p:getID()), log = #XiTroveTest.logRows(accidOf(p)) }
        local bad =
        {
            '1 tag1 nosuchop',
            '1 tag1 info extra',
            '1 tag1 page',
            '1 tag1 page 0',
            '1 tag1 page -1 5',
            '1 tag1 page 0 0',
            '1 tag1 page 0 1e1',
            '1 tag1 page 0x10 5',
            '1 tag1 page 99999999999 5',
            '1 tag1 item',
            '1 tag1 item 0',
            '1 tag1 item 1.5',
            '1 tag1 inv 0',
            '1 tag1 inv 81',
            '1 tag1 inv abc',
            '1 tag1 stat',
            '1 tag1 stat bad!id',
            '1 tag1 stat ' .. string.rep('a', 33),
            '1 tag1 put',
            string.format('1 tag1 put %s %d %d 5', newReqId(), slot, item.WIND_CRYSTAL),
            string.format('1 tag1 put %s %d %d 5 %s extra', newReqId(), slot, item.WIND_CRYSTAL, fp),
            string.format('1 tag1 put %s %d %d 0 %s', newReqId(), slot, item.WIND_CRYSTAL, fp),
            string.format('1 tag1 put %s %d %d -5 %s', newReqId(), slot, item.WIND_CRYSTAL, fp),
            string.format('1 tag1 put %s %d %d 5 %s', newReqId(), slot, item.WIND_CRYSTAL, string.upper(fp)),
            string.format('1 tag1 put %s %d %d 5 %s', newReqId(), slot, item.WIND_CRYSTAL, string.sub(fp, 1, 15)),
            string.format('1 tag1 put %s %d 65535 5 %s', newReqId(), slot, fp),
            string.format('1 tag1 put %s 0 %d 5 %s', newReqId(), item.WIND_CRYSTAL, fp),
            string.format("1 tag1 put a'b %d %d 5 %s", slot, item.WIND_CRYSTAL, fp),
            string.format('1 tag1 put a;b %d %d 5 %s', slot, item.WIND_CRYSTAL, fp),
            string.format('1 tag1 take %s 1 %d', newReqId(), item.WIND_CRYSTAL),
            string.format('1 tag1 take %s 0 %d 1', newReqId(), item.WIND_CRYSTAL),
            string.format('1 tag1 take %s 1 %d 1 1', newReqId(), item.WIND_CRYSTAL),
        }
        for _, line in ipairs(bad) do
            assert(err(ask(p, line)) == 'badreq', 'accepted: ' .. line)
        end

        assert(ask(p, string.rep('x', X.MAX_LINE + 1)).plain == 'Trove: that request is too long.', 'oversized request')
        assert(err(askRaw(p, '3 tag1 info')) == 'version', 'another protocol version')
        assert(err(askRaw(p, '0 tag1 info')) == 'version', 'version 0')
        -- M3: protocol 1 (an addon from before the scope existed) is refused whole, a well-formed transfer included
        local v1 = askRaw(p, '1 tag1 info')
        assert(err(v1) == 'version' and v1.rows[1][2] == '2', 'version 1 is still answered: ' .. tostring(v1.rows[1].kind))
        local view = ask(p, '1 tinv inv ' .. slotOf(p, item.WIND_CRYSTAL)).rows[1]
        local old = askRaw(p, string.format('1 tput put %s %d %s 2 %s', newReqId(), slotOf(p, item.WIND_CRYSTAL), view[2], view[7]))
        assert(err(old) == 'version', 'a version 1 deposit: ' .. tostring(old.rows[1].kind))
        assert(err(askRaw(p, '1 tag1 void ' .. newReqId())) == 'version' and err(askRaw(p, '1 tag1 stat ' .. newReqId())) == 'version', 'version 1 void / stat')
        local same = XiTroveTest.inventoryRows(p:getID())
        assert(#same == #before.inv and #XiTroveTest.logRows(accidOf(p)) == before.log and p:getItemCount(item.WIND_CRYSTAL) == 5, 'something changed')
    end)

    it('request ids: a repeat replays, other details are refused, status finds it', function()
        local p = spawn()
        p:addItem(item.WIND_CRYSTAL, 6)
        local slot = slotOf(p, item.WIND_CRYSTAL)
        local id = newReqId()
        local r1, v = put(p, slot, 2, id)
        assert(r1.rows[1].kind == 'ok' and r1.rows[1][8] == '0', 'first put')
        local line = string.format('1 tput put %s %d %s 2 %s', id, slot, v.rows[1][2], v.rows[1][7])
        local r2 = ask(p, line)
        assert(r2.rows[1].kind == 'ok' and r2.rows[1][8] == '1' and r2.rows[1][3] == r1.rows[1][3], 'replay')
        assert(#XiTroveTest.troveRows(accidOf(p)) == 1 and p:getItemCount(item.WIND_CRYSTAL) == 4, 'the replay moved items again')
        assert(err(ask(p, string.format('1 tput put %s %d %s 1 %s', id, slot, v.rows[1][2], v.rows[1][7]))) == 'reqid', 'same id, other quantity')

        local s = ask(p, '1 tsta stat ' .. id)
        assert(s.rows[1].kind == 'stat' and s.rows[1][1] == id and s.rows[1][2] == '1' and s.rows[1][3] == 'put' and s.rows[1][6] == '2', 'status found')
        local none = ask(p, '1 tsta stat ' .. newReqId())
        assert(none.rows[1][2] == '0' and none.rows[1][3] == '-', 'status of an unknown id')

        -- two withdrawals of the same row: the first empties it, the second finds nothing
        local row = r1.rows[1][3]
        local t1 = ask(p, string.format('1 tta1 take %s %s %d 2', newReqId(), row, item.WIND_CRYSTAL))
        local t2 = ask(p, string.format('1 tta2 take %s %s %d 2', newReqId(), row, item.WIND_CRYSTAL))
        assert(t1.rows[1].kind == 'ok' and err(t2) == 'gone', 'two takes of one row: ' .. tostring(err(t2)))
        assert(p:getItemCount(item.WIND_CRYSTAL) == 6, 'crystals after two takes')
    end)

    it('never serves another account: rows, items, withdrawals, request ids', function()
        local p = spawn()
        local q = spawn()
        p:addItem(item.WIND_CRYSTAL, 3)
        local id = newReqId()
        local r = put(p, slotOf(p, item.WIND_CRYSTAL), 3, id)
        local row = r.rows[1][3]
        local page = ask(q, '1 tag1 page 0 20')
        assert(#page.rows == 1 and page.rows[1].kind == 'pg' and page.rows[1][1] == '0', 'another account sees rows')
        assert(err(ask(q, '1 tag2 item ' .. row)) == 'gone', 'another account reads the row')
        assert(err(ask(q, string.format('1 tag3 take %s %s %d 3', newReqId(), row, item.WIND_CRYSTAL))) == 'gone', 'another account takes the row')
        assert(ask(q, '1 tag4 stat ' .. id).rows[1][2] == '0', 'another account sees the request id')
        -- an account or character number in the request changes nothing: there is no field for one
        assert(err(ask(q, string.format('1 tag5 item %s %d', row, accidOf(p)))) == 'badreq', 'an extra "account" argument')
        assert(#XiTroveTest.troveRows(accidOf(p)) == 1, 'the row moved')
    end)

    it('co-op visitors get nothing, read or write', function()
        local p = spawn()
        p:addItem(item.WIND_CRYSTAL, 2)
        local slot = slotOf(p, item.WIND_CRYSTAL)
        local done = put(p, slot, 1)
        local row = done.rows[1][3]
        p:setCharVar('COOP_GUEST', 1)
        for _, line in ipairs({ '1 tag1 info', '1 tag1 page 0 20', '1 tag1 item ' .. row, '1 tag1 inv ' .. slot, '1 tag1 stat ' .. newReqId(),
                                string.format('1 tag1 put %s %d %d 1 %s', newReqId(), slot, item.WIND_CRYSTAL, string.rep('0', 16)),
                                string.format('1 tag1 take %s %s %d 1', newReqId(), row, item.WIND_CRYSTAL) }) do
            assert(err(ask(p, line)) == 'visitor', 'a visitor got an answer to: ' .. line)
        end

        assert(p:getItemCount(item.WIND_CRYSTAL) == 1 and #XiTroveTest.troveRows(accidOf(p)) == 1, 'a visitor moved something')
    end)

    it('in combat: reading works, deposits and withdrawals are refused', function()
        local p = spawn(xi.zone.WEST_RONFAURE)
        p:changeJob(xi.job.WAR)
        p:setLevel(75)
        p:addItem(item.WIND_CRYSTAL, 2)
        local slot = slotOf(p, item.WIND_CRYSTAL)
        local done = put(p, slot, 1)
        local row = done.rows[1][3]
        local mob = p.entities:moveTo('Wild_Rabbit')
        mob:respawn()
        mob:setUnkillable(true)
        p.actions:engage(mob)
        xi.test.world:tickEntity(p)

        local info = ask(p, '1 tag1 info')
        assert(info.rows[1][4] == '0' and info.rows[1][5] == 'combat', 'info in combat')
        assert(ask(p, '1 tag2 page 0 20').rows[1].kind == 'row', 'page in combat')
        assert(ask(p, '1 tag3 item ' .. row).rows[1].kind == 'item', 'item in combat')
        local r = put(p, slot, 1)
        assert(err(r) == 'combat', 'deposit in combat: ' .. tostring(err(r)))
        assert(err(ask(p, string.format('1 tag4 take %s %s %d 1', newReqId(), row, item.WIND_CRYSTAL))) == 'combat', 'withdrawal in combat')
    end)

    it('a switched-off module answers disabled to everything and touches nothing', function()
        local p = spawn()
        XiTroveTest.setEnabled(false)
        for _, line in ipairs({ '1 tag1 info', '1 tag1 page 0 20', '1 tag1 item 1', '1 tag1 inv 1', '1 tag1 stat abc',
                                string.format('1 tag1 put %s 1 %d 1 %s', newReqId(), item.WIND_CRYSTAL, string.rep('0', 16)),
                                string.format('1 tag1 take %s 1 %d 1', newReqId(), item.WIND_CRYSTAL) }) do
            assert(err(ask(p, line)) == 'disabled', 'answer to: ' .. line)
        end

        assert(#XiTroveTest.accountRow(accidOf(p)) == 0, 'a row was made while switched off')
    end)

    it('refusal codes reach the wire unchanged, with no internal text', function()
        local p = spawn()
        p:addItem(item.HOURGLASS)
        local v = ask(p, '1 tag1 inv ' .. slotOf(p, item.HOURGLASS))
        assert(v.rows[1][5] == 'script', 'policy of an onItemDrop item: ' .. tostring(v.rows[1][5]))
        local r = put(p, slotOf(p, item.HOURGLASS))
        assert(err(r) == 'script' and r.rows[1][2] == '-', 'script refusal')

        -- a locked trove: the code, never the detail text (it names characters)
        p:addItem(item.WIND_CRYSTAL, 2)
        put(p, slotOf(p, item.WIND_CRYSTAL), 1)
        XiTroveTest.setCharVarDb(p:getID(), '[WH]gen', nil)
        local info = ask(p, '1 tag2 info')
        assert(info.rows[1][6] == 'restored' and info.rows[1][4] == '0', 'lock on the wire')
        for _, l in ipairs(info.lines) do
            assert(not string.find(l, 'character', 1, true) and not string.find(l, tostring(p:getID()), 1, true), 'lock detail on the wire: ' .. l)
        end

        -- a damaged stored row: flagged, and its bytes are not sent
        local q = spawn()
        q:addItem(item.FIRE_CRYSTAL, 2)
        local done = put(q, slotOf(q, item.FIRE_CRYSTAL))
        local row = tonumber(done.rows[1][3])
        XiTroveTest.setTroveRowExtraRaw(row, string.rep('ab', 60))
        local it = ask(q, '1 tag3 item ' .. row)
        assert(it.rows[1][5] == 'corrupt' and string.find(it.rows[1][6], 'c', 1, true) and it.rows[1][7] == '-' and it.rows[2][2] == '-', 'corrupt item on the wire')
        assert(string.find(ask(q, '1 tag4 page 0 20').rows[1][4], 'c', 1, true), 'corrupt flag in the page')
        assert(err(ask(q, string.format('1 tag5 take %s %d %d 2', newReqId(), row, item.FIRE_CRYSTAL))) == 'corrupt', 'take of a damaged row')
    end)

    it('review 2: info names the world and the character (scope); a refused character gets none', function()
        local p, q = spawn(), spawn()
        local sp = ask(p, '1 tag1 info').rows[1][8]
        local sq = ask(q, '1 tag1 info').rows[1][8]
        assert(sp == ask(p, '1 tag2 info').rows[1][8], 'the scope of one character changed between two answers')
        assert(sp ~= sq and #sq == 16, 'two characters share a scope')
        -- the world's own number is kept in the database (it is the same after a restart) and is not zero
        local epoch = XiTroveTest.epoch()
        assert(type(epoch.a) == 'number' and type(epoch.b) == 'number' and epoch.a > 0 and epoch.b > 0, 'the world epoch was not stored')
        assert(sp == XiTroveTest.scope(p:getID()) and sp == XiTroveScope(p), 'the adapter sends another scope than the backend computes')
        -- no answer that could be mistaken for an identity when the character may not use the trove
        q:setCharVar('COOP_GUEST', 1)
        local v = ask(q, '1 tag3 info')
        assert(err(v) == 'visitor' and #v.rows[1] == 2, 'a visitor got more than a refusal')
        XiTroveTest.setEnabled(false)
        local d = ask(p, '1 tag4 info')
        assert(err(d) == 'disabled' and #d.rows[1] == 2, 'a switched-off module named itself')
    end)

    it('review 3: void cancels through the C++ module; the cancelled request is refused from then on', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 9)
        local slot = slotOf(p, item.WIND_CRYSTAL)
        local id = newReqId()

        -- a request the server never saw: cancelled, as a row of the request log (durable, never purged)
        local v = ask(p, '1 tag1 void ' .. id)
        assert(#v.rows == 1 and v.rows[1].kind == 'void' and v.rows[1][1] == id and v.rows[1][2] == '1', 'void of an unseen request')
        local log = XiTroveTest.logRows(accid)
        assert(#log == 1 and log[1].op == 'void' and log[1].reqid == id, 'the cancellation is not in the request log')
        assert(ask(p, '1 tag2 void ' .. id).rows[1][2] == '1' and #XiTroveTest.logRows(accid) == 1, 'a repeated void (asked again after a lost answer)')
        -- the adapter keeps nothing of its own about it
        for i = 1, 8 do
            assert(p:getCharVar('[XITrove]void' .. i) == 0, 'a cancellation was written to a character variable')
        end

        -- the transfer arrives afterwards (a delayed line, or "send again" from an old note): refused, nothing moves
        local late = put(p, slot, 4, id)
        assert(err(late) == 'cancelled', 'a cancelled deposit: ' .. tostring(err(late)))
        assert(p:getItemCount(item.WIND_CRYSTAL) == 9 and #XiTroveTest.troveRows(accid) == 0 and #XiTroveTest.logRows(accid) == 1, 'a cancelled deposit moved something')
        local st = ask(p, '1 tag3 stat ' .. id)
        assert(st.rows[1].kind == 'stat' and st.rows[1][2] == '0', 'a cancelled request has a transfer status')

        -- a request that was carried out is not cancelled: void says so, and its replay still works
        local id2 = newReqId()
        local done = put(p, slot, 3, id2)
        assert(done.rows[1].kind == 'ok', 'fixture: a deposit')
        local row = done.rows[1][3]
        local v2 = ask(p, '1 tag4 void ' .. id2)
        assert(v2.rows[1].kind == 'void' and v2.rows[1][2] == '0', 'void of a request that was carried out: ' .. tostring(v2.rows[1][2]))
        local s = ask(p, '1 tag5 stat ' .. id2)
        assert(s.rows[1][2] == '1' and s.rows[1][3] == 'put' and s.rows[1][6] == '3', 'its status')
        assert(p:getItemCount(item.WIND_CRYSTAL) == 6 and #XiTroveTest.logRows(accid) == 2, 'void changed items')

        -- a cancelled withdrawal
        local id3 = newReqId()
        assert(ask(p, '1 tag6 void ' .. id3).rows[1][2] == '1', 'void 3')
        local t = ask(p, string.format('1 tag7 take %s %s %d 3', id3, row, item.WIND_CRYSTAL))
        assert(err(t) == 'cancelled' and #XiTroveTest.troveRows(accid) == 1 and p:getItemCount(item.WIND_CRYSTAL) == 6, 'a cancelled withdrawal')

        -- malformed
        for _, line in ipairs({ '1 tag1 void', '1 tag1 void a b', '1 tag1 void a|b', '1 tag1 void ' .. string.rep('a', 33), '1 tag1 void ;' }) do
            assert(err(ask(p, line)) == 'badreq', 'accepted: ' .. line)
        end

        -- another account is not affected by this account's cancellations
        local q = spawn()
        q:addItem(item.WIND_CRYSTAL, 5)
        assert(put(q, slotOf(q, item.WIND_CRYSTAL), 2, id).rows[1].kind == 'ok', 'another account was refused for this account\'s cancellation')

        -- who may not use the trove cannot cancel either
        local g = spawn()
        g:setCharVar('COOP_GUEST', 1)
        assert(err(ask(g, '1 tag1 void ' .. newReqId())) == 'visitor' and #XiTroveTest.logRows(accidOf(g)) == 0, 'a visitor wrote a cancellation')
        XiTroveTest.setEnabled(false)
        assert(err(ask(p, '1 tag1 void ' .. newReqId())) == 'disabled', 'void with the module switched off')
        XiTroveTest.setEnabled(true)

        -- more than eight further cancellations: the oldest is still refused (the earlier list of eight forgot it)
        local before = #XiTroveTest.logRows(accid)
        for _ = 1, 20 do
            assert(ask(p, '1 tag1 void ' .. newReqId()).rows[1][2] == '1', 'a further cancellation')
        end

        assert(#XiTroveTest.logRows(accid) == before + 20, 'cancellation rows')
        assert(err(put(p, slot, 1, id)) == 'cancelled' and err(put(p, slot, 1, id3)) == 'cancelled', 'an old cancellation was forgotten')
        assert(p:getItemCount(item.WIND_CRYSTAL) == 6, 'items after the late copies')
    end)

    it('review: a copy of the world that runs elsewhere answers with another scope; no place, no scope', function()
        local p = spawn()
        local place = XiTroveWorldPlace()
        assert(type(place) == 'string' and #place == 16 and string.match(place, '^[0-9a-f]+$'), 'the place of this database: ' .. tostring(place))
        assert(place == XiTroveWorldPlace(), 'the place changed between two calls')
        local here = ask(p, '1 tag1 info').rows[1][8]

        -- the same database content (the same world epoch, the same character) run from another place
        -- (M3: the scope is computed by the C++ module; the test build can make it answer as from another place)
        XiTroveTest.placeSalt('another computer')
        local okCopy, copy = pcall(ask, p, '1 tag2 info')
        XiTroveTest.placeSalt(nil)
        -- ...and a database that has no world epoch (it cannot say which timeline it is): no scope, no info answer
        local epoch = XiTroveTest.epoch()
        XiTroveTest.setEpoch(nil, nil)
        local okNone, none = pcall(ask, p, '1 tag3 info')
        XiTroveTest.setEpoch(epoch.a, epoch.b)
        assert(okCopy and okNone, 'the adapter raised')
        assert(copy.rows[1].kind == 'info' and #copy.rows[1][8] == 16 and copy.rows[1][8] ~= here, 'a copy elsewhere has the scope of the original')
        assert(err(none) == 'server', 'an info answer without a world epoch: ' .. tostring(none.rows[1].kind))
        assert(ask(p, '1 tag4 info').rows[1][8] == here, 'the scope of the original changed')
    end)
    it('an error inside the adapter becomes err|server, never a half answer', function()
        local p = spawn()
        -- (the test file has its own environment: the backend function is replaced in the real global table)
        local real = rawget(_G, 'XiTrovePage')
        assert(type(real) == 'function', 'fixture: XiTrovePage is not a global function')
        rawset(_G, 'XiTrovePage', function() error('boom: SELECT secret FROM accounts') end)
        local okAsk, r = pcall(ask, p, '1 tag1 page 0 20')
        rawset(_G, 'XiTrovePage', real)
        assert(okAsk, 'the adapter raised: ' .. tostring(r))
        assert(err(r) == 'server' and #r.rows == 1, 'adapter error')
        for _, l in ipairs(r.lines) do
            assert(not string.find(l, 'boom', 1, true) and not string.find(l, 'SELECT', 1, true), 'the error text reached the player')
        end
    end)

    it('fuzz (T18): random lines never raise, never exceed a line, never change anything', function()
        local p = spawn()
        -- (row ids 1 and 2 are among the fuzz words: make sure this account's row has a larger id, also in a new database)
        for _ = 1, 3 do
            XiTroveTest.insertTroveRow(19999997, item.FIRE_CRYSTAL, 1, '', 0)
        end

        XiTroveTest.cleanAccount(19999997)
        p:addItem(item.WIND_CRYSTAL, 5)
        p:addItem(item.BRONZE_SWORD)
        put(p, slotOf(p, item.WIND_CRYSTAL), 2)
        local accid, charid = accidOf(p), p:getID()
        local invBefore, troveBefore, logBefore = XiTroveTest.inventoryRows(charid), XiTroveTest.troveRows(accid), #XiTroveTest.logRows(accid)

        local words = { '1', '2', '0', 'tag1', 'tagx', 'info', 'page', 'item', 'inv', 'put', 'take', 'stat', '-1', '99999999999', '1e9',
                        '0x1F', 'nil', '%s', '%d%n', '|', 'XT1|tag1|1|ok', "'; DROP TABLE warehouse_item; --", '../../etc', '\\', '"',
                        string.rep('a', 40), string.rep('9', 12), 'abcdef0123456789', '4098', '16535', 'end', '\t', '{}', '$(id)' }
        local seed = 20261122
        local function rnd(n)
            seed = (seed * 1103515245 + 12345) % 2147483648
            return (seed % n) + 1
        end

        local n = 0
        for _ = 1, 3000 do
            local parts = {}
            for _ = 1, rnd(9) do
                local w = words[rnd(#words)]
                if rnd(5) == 1 then
                    local bytes = {}
                    for _ = 1, rnd(12) do
                        bytes[#bytes + 1] = string.char(31 + rnd(96)) -- printable ASCII, '|' included
                    end

                    w = table.concat(bytes)
                end

                parts[#parts + 1] = w
            end

            local line = table.concat(parts, rnd(7) == 1 and '  ' or ' ')
            local r = ask(p, line) -- ask() itself asserts the line length, numbering and the end line
            if not r.plain then
                local kind = r.rows[1] and r.rows[1].kind
                -- well-formed reads may answer; nothing may answer ok to a transfer (no valid fingerprint or row exists)
                assert(kind ~= 'ok', 'a fuzzed line moved an item: ' .. line)
            end

            n = n + 1
        end

        assert(n == 3000, 'runs')
        local invAfter, troveAfter = XiTroveTest.inventoryRows(charid), XiTroveTest.troveRows(accid)
        assert(#invAfter == #invBefore and #troveAfter == #troveBefore and #XiTroveTest.logRows(accid) == logBefore, 'row counts changed')
        for i, row in ipairs(invBefore) do
            assert(invAfter[i].itemId == row.itemId and invAfter[i].quantity == row.quantity and invAfter[i].extra == row.extra, 'an inventory row changed')
        end

        for i, row in ipairs(troveBefore) do
            assert(troveAfter[i].id == row.id and troveAfter[i].quantity == row.quantity and troveAfter[i].extra == row.extra, 'a trove row changed')
        end
    end)
end)
