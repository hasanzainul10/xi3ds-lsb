-----------------------------------
-- XITrove 0.6.2 (2026-12-16, owner: "maxa snabbheten"): several stacks in one request - putm, takem, statm, voidm
-- (modules/custom/lua/xitrove.lua, "several stacks"). Each stack is its own transfer through the real C++ module.
-- Disposable test database only; XiTroveTest exists only in the xi_test binary.
-----------------------------------
local X = require('modules/custom/lua/xitrove')

local FIRE = 4096
local BRONZE_SWORD = 16535

local counter = 0
local function newBase()
    counter = counter + 1
    return string.format('m%05d%04d', os.time() % 100000, counter)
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

-- one request -> { rows = { { kind, fields... } } }
local function ask(player, op, rest)
    local scope = XiTroveTest.scope(player:getID())
    local raw = {}
    X.handle(player, string.format('2 tmul %s %s %s', op, scope, rest), function(l) raw[#raw + 1] = l end)
    local r = { rows = {}, lines = raw }
    for i, l in ipairs(raw) do
        assert(#l <= X.REPLY_MAX, 'an answer line of ' .. #l .. ' bytes: ' .. l)
        local f = split(l)
        if i < #raw then
            local row = { kind = f[4] }
            for k = 5, #f do
                row[#row + 1] = f[k]
            end

            r.rows[#r.rows + 1] = row
        end
    end

    return r
end

local function kinds(r)
    local out = {}
    for _, row in ipairs(r.rows) do
        out[#out + 1] = row.kind
    end

    return table.concat(out, ',')
end

local function slotsOf(p, itemId)
    local out = {}
    for slot = 1, 80 do
        local it = p:getStorageItem(0, slot, 255)
        if it ~= nil and it:getID() == itemId then
            out[#out + 1] = { slot = slot, qty = it:getQuantity() }
        end
    end

    return out
end

describe('Module: xitrove several stacks in one request', function()
    local players = {}

    local function spawn()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        players[#players + 1] = p
        return p
    end

    before_each(function()
        XiTroveTest.reset()
        XiTroveTest.setEnabled(true)
        players = {}
    end)

    after_each(function()
        XiTroveTest.clearFault()
        for _, p in ipairs(players) do
            XiTroveTest.cleanAccount(XiTroveTest.accid(p))
        end

        XiTroveTest.reset()
    end)

    it('the plain fingerprint is the C++ module\'s', function()
        for _, case in ipairs({ { FIRE, 12 }, { FIRE, 1 }, { 1, 99 }, { 65534, 4294967295 }, { 17318, 81 } }) do
            local want = XiTroveTest.fingerprint(case[1], case[2], '', string.rep('0', 48))
            assert(X.plainFingerprint(case[1], case[2]) == want, string.format('%d x %d: %s / %s', case[1], case[2], X.plainFingerprint(case[1], case[2]), tostring(want)))
        end
    end)

    it('putm: every stack its own transfer; the same request again is answered from the log', function()
        local p = spawn()
        for _ = 1, 5 do
            p:addItem(FIRE, 12)
        end

        local stacks = slotsOf(p, FIRE)
        assert(#stacks == 5, 'fixture: five stacks, got ' .. #stacks)
        local words = {}
        for _, s in ipairs(stacks) do
            words[#words + 1] = string.format('%dx%dx%d', s.slot, FIRE, s.qty)
        end

        local base = newBase()
        local r = ask(p, 'putm', base .. ' 0 ' .. table.concat(words, ' '))
        assert(kinds(r) == 'ok,ok,ok,ok,ok,mdone', 'answer: ' .. kinds(r) .. ' / ' .. table.concat(r.lines, ' ; '))
        for i = 1, 5 do
            assert(r.rows[i][1] == 'put' and r.rows[i][2] == base .. '-' .. i and r.rows[i][8] == '0', 'line ' .. i .. ': ' .. r.lines[i])
        end

        assert(r.rows[6][1] == '5' and r.rows[6][2] == '5', 'mdone: ' .. r.lines[6])
        local accid = XiTroveTest.accid(p)
        assert(#XiTroveTest.troveRows(accid) == 5 and p:getItemCount(FIRE) == 0, 'stored: ' .. #XiTroveTest.troveRows(accid))
        assert(#XiTroveTest.logRows(accid) == 5, 'five entries in the request log')
        -- the answer was lost: the same request again changes nothing and says the same
        local again = ask(p, 'putm', base .. ' 0 ' .. table.concat(words, ' '))
        assert(kinds(again) == 'ok,ok,ok,ok,ok,mdone' and again.rows[1][8] == '1' and #XiTroveTest.troveRows(accid) == 5, 'replay: ' .. table.concat(again.lines, ' ; '))
        local st = ask(p, 'statm', base .. ' 5')
        assert(kinds(st) == 'stat,stat,stat,stat,stat' and st.rows[3][1] == base .. '-3' and st.rows[3][2] == '1' and st.rows[3][3] == 'put', 'statm: ' .. table.concat(st.lines, ' ; '))
    end)

    it('putm stops at the first refusal; what went is kept, what did not can be cancelled', function()
        local p = spawn()
        for _ = 1, 3 do
            p:addItem(FIRE, 12)
        end

        local stacks = slotsOf(p, FIRE)
        -- the second word names the wrong quantity: the fingerprint does not fit the stack ("stale")
        local words = { string.format('%dx%dx12', stacks[1].slot, FIRE), string.format('%dx%dx11', stacks[2].slot, FIRE),
                        string.format('%dx%dx12', stacks[3].slot, FIRE) }
        local base = newBase()
        local r = ask(p, 'putm', base .. ' 0 ' .. table.concat(words, ' '))
        assert(kinds(r) == 'ok,mstop,mdone' and r.rows[2][1] == '2' and r.rows[3][1] == '1', 'answer: ' .. table.concat(r.lines, ' ; '))
        local accid = XiTroveTest.accid(p)
        assert(#XiTroveTest.troveRows(accid) == 1 and p:getItemCount(FIRE) == 24, 'one stored, two kept')
        local st = ask(p, 'statm', base .. ' 3')
        assert(st.rows[1][2] == '1' and st.rows[2][2] == '0' and st.rows[3][2] == '0', 'statm: ' .. table.concat(st.lines, ' ; '))
        local v = ask(p, 'voidm', base .. ' 3')
        assert(kinds(v) == 'void,void,void' and v.rows[1][2] == '0' and v.rows[2][2] == '1' and v.rows[3][2] == '1', 'voidm: ' .. table.concat(v.lines, ' ; '))
        -- cancelled ids are refused for good: the same request again carries out nothing new
        local after = ask(p, 'putm', base .. ' 0 ' .. table.concat(words, ' '))
        assert(#XiTroveTest.troveRows(accid) == 1 and p:getItemCount(FIRE) == 24 and kinds(after) == 'ok,mstop,mdone', 'after the cancellation: ' .. table.concat(after.lines, ' ; '))
    end)

    it('takem: rows out in one request, in order, each its own transfer', function()
        local p = spawn()
        for _ = 1, 4 do
            p:addItem(FIRE, 12)
        end

        local stacks = slotsOf(p, FIRE)
        local words = {}
        for _, s in ipairs(stacks) do
            words[#words + 1] = string.format('%dx%dx%d', s.slot, FIRE, s.qty)
        end

        assert(kinds(ask(p, 'putm', newBase() .. ' 0 ' .. table.concat(words, ' '))) == 'ok,ok,ok,ok,mdone', 'fixture: stored')
        local accid = XiTroveTest.accid(p)
        local rows = XiTroveTest.troveRows(accid)
        local takes = {}
        for _, row in ipairs(rows) do
            takes[#takes + 1] = string.format('%dx%d', row.id, row.quantity)
        end

        local base = newBase()
        local r = ask(p, 'takem', base .. ' ' .. FIRE .. ' ' .. table.concat(takes, ' '))
        assert(kinds(r) == 'ok,ok,ok,ok,mdone' and r.rows[4][1] == 'take' and r.rows[4][2] == base .. '-4', 'answer: ' .. table.concat(r.lines, ' ; '))
        assert(#XiTroveTest.troveRows(accid) == 0 and p:getItemCount(FIRE) == 48, 'all four back')
    end)

    it('malformed requests are refused whole and change nothing', function()
        local p = spawn()
        p:addItem(FIRE, 12)
        local slot = slotsOf(p, FIRE)[1].slot
        local good = string.format('%dx%dx12', slot, FIRE)
        local accid = XiTroveTest.accid(p)
        for _, rest in ipairs({
            newBase() .. ' 0',                                               -- no stack
            newBase() .. ' 0 ' .. string.rep('1x1x1 ', 13),                  -- more than MAX_MULTI (short words: within the line)
            newBase() .. ' 0 ' .. good .. ' 3x4096',                         -- a word without its quantity
            newBase() .. ' 0 ' .. good .. ' 0x4096x12',                      -- slot 0
            newBase() .. ' x ' .. good,                                      -- no container
            string.rep('a', 30) .. ' 0 ' .. good,                            -- a base id with no room for "-12"
        }) do
            local r = ask(p, 'putm', rest)
            assert(kinds(r) == 'err' and r.rows[1][1] == 'badreq', 'not refused: ' .. rest .. ' -> ' .. table.concat(r.lines, ' ; '))
        end

        assert(#XiTroveTest.troveRows(accid) == 0 and #XiTroveTest.logRows(accid) == 0 and p:getItemCount(FIRE) == 12, 'something changed')
        local r = ask(p, 'statm', newBase() .. ' 13')
        assert(kinds(r) == 'err', 'statm of 13')
    end)

    it('an item with data of its own is refused by the fingerprint (only plain stacks go this way)', function()
        local p = spawn()
        p:addItem({ id = BRONZE_SWORD, quantity = 1, signature = 'Tester' })
        local slot = slotsOf(p, BRONZE_SWORD)[1].slot
        local r = ask(p, 'putm', newBase() .. ' 0 ' .. string.format('%dx%dx1', slot, BRONZE_SWORD))
        assert(kinds(r) == 'mstop,mdone' and r.rows[1][2] == 'stale', 'answer: ' .. table.concat(r.lines, ' ; '))
        assert(#XiTroveTest.troveRows(XiTroveTest.accid(p)) == 0 and p:getItemCount(BRONZE_SWORD) == 1, 'it stayed')
    end)
end)
