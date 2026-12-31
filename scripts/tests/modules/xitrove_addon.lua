-----------------------------------
-- XITrove M2, end to end: the XITrove addon's own client code (client.lua and protocol.lua from the kit repository)
-- talking to the real !trove command, the real C++ module and the real (disposable) database.
--
-- Set XITROVE_ADDON_DIR to <kit>/addons-src/XITrove. Without it these tests are skipped (the kit is another repository).
--
-- What stands in for the game client: a clock the test moves, a "chat" that hands each line the addon sends to the
-- !trove adapter and its answer lines back to the addon (and can lose, repeat or reorder them), an inventory that
-- reads the character's server-side inventory (as the game client mirrors it), and a table instead of the note file.
-- The ImGui window is not part of this: every action is the call the window's buttons make.
-----------------------------------
local ADDON = os.getenv('XITROVE_ADDON_DIR')

if ADDON == nil or ADDON == '' then
    describe('Module: xitrove addon end to end', function()
        it('SKIPPED: set XITROVE_ADDON_DIR to the kit\'s addons-src/XITrove folder', function()
        end)
    end)

    return
end

ADDON = string.gsub(ADDON, '\\', '/')
local X = require('modules/custom/lua/xitrove')
local P = dofile(ADDON .. '/protocol.lua')
local Client = dofile(ADDON .. '/client.lua')

local item =
{
    FIRE_CRYSTAL  = 4096,
    WIND_CRYSTAL  = 4098,
    BRONZE_SWORD  = 16535,
    GAIARDAS_RING = 10775,
    CHARIVARI     = 10296,
    SILVER_SHEET  = 671,
    HOURGLASS     = 4237,
}

local AUGMENTS = '0200' .. '0120' .. '0228' .. string.rep('00', 18)

local function accidOf(player)
    return XiTroveTest.accid(player)
end

local function copy(t)
    if type(t) ~= 'table' then
        return t
    end

    local out = {}
    for k, v in pairs(t) do
        out[k] = copy(v)
    end

    return out
end

-- The stand-in game client around one addon instance. `files` is the note store (shared when the addon is "reloaded").
local function harness(player, files, name, config)
    -- name: the character name the game client shows (default: the player's own; another one stands for "a character
    -- of the same name on another account or in another world")
    local h = { clock = 1000, wire = {}, inbox = {}, files = files or {}, name = name or player:getName(), seed = 7 }

    -- the note of this harness's character name, whatever scope it lies under (nil when there is none)
    function h.note()
        for key, record in pairs(h.files) do
            if string.sub(key, 1, #h.name + 1) == h.name .. ':' then
                return record, key
            end
        end
    end

    h.inventory =
    {
        max = function()
            return 30
        end,
        get = function(slot)
            if h.frozen and h.frozen[slot] ~= nil then
                return h.frozen[slot] or nil -- what the game client still shows (it has not caught up)
            end

            local m = XiTroveTest.memoryItem(player, slot)
            if m == nil then
                return nil
            end

            return { id = m.itemId, count = m.qty, extra = (not h.noExtra) and m.extra or nil, flags = 0 }
        end,
    }

    h.store =
    {
        has = function(char)
            for key in pairs(h.files) do
                if string.sub(key, 1, #char + 1) == char .. ':' then
                    return true
                end
            end

            return false
        end,
        load = function(char, scope)
            return copy(h.files[char .. ':' .. tostring(scope)])
        end,
        save = function(char, record)
            if h.saveFails then
                return false
            end

            h.files[char .. ':' .. tostring(record.scope)] = copy(record)
            return true
        end,
        clear = function(char, scope)
            h.files[char .. ':' .. tostring(scope)] = nil
        end,
    }

    local function start()
        h.client = Client.new({
            protocol = P,
            now = function()
                return h.clock
            end,
            time = function()
                return 1795000000 + math.floor(h.clock)
            end,
            random = function(n)
                h.seed = (h.seed * 1103515245 + 12345) % 2147483648
                return (h.seed % n) + 1
            end,
            send = function(line)
                local said = string.match(line, '^/say (.*)$')
                assert(said and string.sub(said, 1, 7) == '!trove ', 'the addon sent something that is not a !trove line: ' .. line)
                local body = string.sub(said, 8)
                h.wire[#h.wire + 1] = body
                h.client.text_in(h.name .. ' : ' .. said) -- the game's echo of the /say
                if h.loseRequest and h.loseRequest(body) then
                    return -- never reached the server
                end

                local lines = {}
                X.handle(player, body, function(l)
                    lines[#lines + 1] = l
                end)

                if h.mangle then
                    lines = h.mangle(body, lines) or {}
                end

                for _, l in ipairs(lines) do
                    h.inbox[#h.inbox + 1] = l
                end
            end,
            input_open = function()
                return false
            end,
            character = function()
                return h.name
            end,
            engaged = function()
                -- what the game client shows as "engaged" (the Lua isEngaged() of the test world stays false after
                -- actions:engage, the server's own combat state does not)
                return XiTroveInfo(player).block == 'combat'
            end,
            inventory = h.inventory,
            store = h.store,
            -- (the tests written before "direct" transfers ask the server about every selection first, as the addon still
            -- does for every stack that is not plain; the responsiveness tests switch the direct path on)
            config = config or { direct = false },
            item_name = function(id)
                return 'item' .. id
            end,
            -- (Merge Stacks) the stack size as the game's item data has it: here, the server's own template
            stack_size = function(id)
                local ok, size = pcall(function()
                    return GetItemByID(id):getStackSize()
                end)

                return ok and size or (h.stacks and h.stacks[id]) or 12
            end,
        })
        h.client.set_open(true)
    end

    h.restart = start
    start()

    -- moves the clock; the addon ticks every quarter second and gets the answers that arrived
    function h.run(seconds)
        local steps = math.ceil((seconds or 1) / 0.25)
        for _ = 1, steps do
            h.clock = h.clock + 0.25
            local arrived = h.inbox
            h.inbox = {}
            for _, l in ipairs(arrived) do
                h.client.text_in(l)
            end

            h.client.tick()
        end
    end

    -- runs until the addon has nothing in flight and nothing pending (or the time is up)
    function h.settle(limit)
        h.run(0.5)
        local spent = 0
        local function checking()
            local p = h.client.S.pending -- an unresolved transfer whose status question is due
            return p ~= nil and p.state == 'unresolved' and (p.nextCheck or 0) <= h.clock + 1
        end

        while spent < (limit or 90) and (h.client.busy() or #h.inbox > 0 or checking()) do
            h.run(0.5)
            spent = spent + 0.5
        end
    end

    function h.sent(op)
        local n, last = 0, nil
        for _, body in ipairs(h.wire) do
            if string.match(body, '^%d+ %w+ ' .. op .. ' ') or string.match(body, '^%d+ %w+ ' .. op .. '$') then
                n = n + 1
                last = body
            end
        end

        return n, last
    end

    function h.state()
        return h.client.S
    end

    return h
end

local function slotOf(player, itemId)
    local found = player:findItem(itemId)
    return found and found:getSlotID() or nil
end

local function troveQty(accid)
    local n = 0
    for _, row in ipairs(XiTroveTest.troveRows(accid)) do
        n = n + row.quantity
    end

    return n
end

describe('Module: xitrove addon end to end', function()
    local players = {}

    local function spawn(zone)
        local p = xi.test.world:spawnPlayer({ zone = zone or xi.zone.GM_HOME })
        players[#players + 1] = p
        return p
    end

    -- select a slot, wait for the server's view, set the quantity, press Deposit
    local function deposit(h, slot, qty)
        h.client.select_inventory(slot)
        h.settle()
        if qty then
            h.client.set_quantity(qty)
        end

        local started = h.client.deposit()
        return started
    end

    local function rowOf(h, itemId)
        for _, row in ipairs(h.state().rows) do
            if row.itemId == itemId then
                return row
            end
        end
    end

    local function withdraw(h, row, qty)
        h.client.select_row(row)
        h.settle()
        if qty then
            h.client.set_quantity(qty)
        end

        return h.client.withdraw()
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

        XiTroveTest.reset()
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- B. transfers through the addon
    ---------------------------------------------------------------------------------------------------------------
    it('opens: capacity, an empty page, nothing pending; one line at a time, a second apart', function()
        local p = spawn()
        local h = harness(p)
        h.settle()
        local S = h.state()
        assert(S.avail == nil and S.info and S.info.used == 0 and S.info.capacity == 1000 and S.info.canTransfer, 'info')
        assert(S.pageLoaded and #S.rows == 0 and S.pending == nil, 'page')
        assert(h.sent('info') == 1 and h.sent('page') == 1, 'requests: ' .. table.concat(h.wire, ' / '))
        for _, body in ipairs(h.wire) do
            assert(#body <= P.MAX_LINE, 'a request longer than the limit')
        end
    end)

    it('(0.6.2) Store all and Withdraw all go several stacks to a request, each its own transfer', function()
        local p = spawn()
        local accid = accidOf(p)
        for _ = 1, 6 do
            p:addItem(item.WIND_CRYSTAL, 12)
        end

        local h = harness(p, nil, nil, { direct = true })
        h.client.set_catalog(true)
        h.settle()
        h.client.select_inventory(slotOf(p, item.WIND_CRYSTAL))
        h.settle()
        assert(h.client.store_all() and h.client.confirm_store_all(), 'Store all: ' .. h.state().status.text)
        h.settle(120)
        local S = h.state()
        assert(p:getItemCount(item.WIND_CRYSTAL) == 0 and troveQty(accid) == 72 and #XiTroveTest.troveRows(accid) == 6, 'all six stored: ' .. S.status.text)
        assert(h.sent('putm') >= 1 and h.sent('put') == 0 and S.batch == nil and S.pending == nil, 'several to a request: putm ' .. h.sent('putm') .. ', put ' .. h.sent('put'))
        assert(#XiTroveTest.logRows(accid) == 6, 'six entries in the request log')
        assert(string.find(S.status.text, 'Stored 6 of 6', 1, true) ~= nil, 'status: ' .. S.status.text)

        h.settle(30)
        local row = rowOf(h, item.WIND_CRYSTAL)
        assert(row ~= nil, 'the list shows them')
        h.client.select_row(row)
        h.settle()
        assert(h.client.withdraw_all() and h.client.confirm_withdraw_all(), 'Withdraw all: ' .. h.state().status.text)
        h.settle(120)
        assert(p:getItemCount(item.WIND_CRYSTAL) == 72 and troveQty(accid) == 0 and h.sent('takem') >= 1 and h.sent('take') == 0, 'all six back: ' .. h.state().status.text)
    end)

    it('full and partial deposit, full and partial withdrawal, with the database and the window state', function()
        local p = spawn()
        local charid, accid = p:getID(), accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 12)
        local h = harness(p)
        h.settle()
        local slot = slotOf(p, item.WIND_CRYSTAL)

        assert(deposit(h, slot, 5), 'partial deposit did not start: ' .. h.state().status.text)
        assert(h.state().pending ~= nil and h.note() ~= nil, 'no note was written before sending')
        h.settle()
        local S = h.state()
        assert(S.pending == nil and h.note() == nil, 'the note stayed after the answer')
        assert(S.status.level == 'ok' and string.find(S.status.text, 'Stored 5 x', 1, true), 'status: ' .. S.status.text)
        assert(p:getItemCount(item.WIND_CRYSTAL) == 7 and troveQty(accid) == 5, 'database after a partial deposit')
        assert(S.info.used == 1 and #S.rows == 1 and S.rows[1].qty == 5, 'the window did not refresh')

        assert(deposit(h, slot), 'full deposit: ' .. h.state().status.text)
        h.settle()
        assert(p:getItemCount(item.WIND_CRYSTAL) == 0 and troveQty(accid) == 12 and h.state().info.used == 2, 'after the full deposit')

        local row = h.state().rows[1]
        assert(withdraw(h, row, 2), 'partial withdrawal: ' .. h.state().status.text)
        h.settle()
        assert(p:getItemCount(item.WIND_CRYSTAL) == 2 and troveQty(accid) == 10, 'after the partial withdrawal')
        assert(string.find(h.state().status.text, 'Withdrew 2 x', 1, true), 'status: ' .. h.state().status.text)

        row = h.state().rows[2]
        assert(withdraw(h, row), 'full withdrawal: ' .. h.state().status.text)
        h.settle()
        assert(p:getItemCount(item.WIND_CRYSTAL) == 9 and troveQty(accid) == 3 and h.state().info.used == 1, 'after the full withdrawal')
        assert(#XiTroveTest.logRows(accid) == 4 and h.sent('put') == 2 and h.sent('take') == 2, 'one request per transfer')
        assert(#XiTroveTest.inventoryRows(charid) >= 1, 'inventory rows')
    end)

    it('augmented, charged and signed items go in and come out as the same instance', function()
        local p = spawn()
        local charid, accid = p:getID(), accidOf(p)
        p:addItem(item.BRONZE_SWORD)
        XiTroveTest.setInventoryExtraDb(charid, slotOf(p, item.BRONZE_SWORD), AUGMENTS)
        p:gotoZone(xi.zone.GM_HOME)
        p:addItem(item.GAIARDAS_RING)
        XiTroveTest.setUsable(p, slotOf(p, item.GAIARDAS_RING), 3, 100)
        p:addItem({ id = item.SILVER_SHEET, quantity = 4, signature = 'Tester' })
        local h = harness(p)
        h.settle()

        local before = {}
        for _, id in ipairs({ item.BRONZE_SWORD, item.GAIARDAS_RING, item.SILVER_SHEET }) do
            local slot = slotOf(p, id)
            before[id] = XiTroveTest.memoryItem(p, slot)
            h.client.select_inventory(slot)
            h.settle()
            local v = h.state().sel.view
            assert(v and v.extra == before[id].extra and v.signature == before[id].signature, 'the server view of ' .. id .. ' is not the instance')
            assert(h.client.check_deposit() == 'ok', 'check for ' .. id)
            assert(h.client.deposit(), 'deposit of ' .. id .. ': ' .. h.state().status.text)
            h.settle()
            assert(p:getItemCount(id) == 0, id .. ' still in the inventory')
        end

        assert(h.state().info.used == 3, 'three stored stacks')
        for _, id in ipairs({ item.BRONZE_SWORD, item.GAIARDAS_RING, item.SILVER_SHEET }) do
            local row = rowOf(h, id)
            assert(row and (row.extra or row.signed), 'row flags of ' .. id)
            h.client.select_row(row)
            h.settle()
            local v = h.state().sel.view
            assert(v.extra == before[id].extra and v.signature == before[id].signature, 'stored instance of ' .. id)
            assert(h.client.withdraw(), 'withdraw of ' .. id .. ': ' .. h.state().status.text)
            h.settle()
            local back = XiTroveTest.memoryItem(p, slotOf(p, id))
            assert(back.extra == before[id].extra and back.signature == before[id].signature and back.qty == before[id].qty, id .. ' came back different')
        end

        assert(#XiTroveTest.troveRows(accid) == 0, 'rows left')
    end)

    it('unsupported items stay visible with a reason, and nothing is sent for them', function()
        local p = spawn()
        p:addItem(item.HOURGLASS)
        local h = harness(p)
        h.settle()
        h.client.select_inventory(slotOf(p, item.HOURGLASS))
        h.settle()
        local verdict, text = h.client.check_deposit()
        assert(verdict == 'refused' and text == P.message('script'), 'verdict: ' .. tostring(verdict) .. ' / ' .. tostring(text))
        assert(h.client.deposit() == false and h.sent('put') == 0 and h.state().pending == nil, 'a refused item was sent')
        assert(h.state().sel ~= nil, 'the selection (and its details) was dropped')
        -- a charged item can only go whole
        p:addItem(item.WIND_CRYSTAL, 6)
        h.client.select_inventory(slotOf(p, item.WIND_CRYSTAL))
        h.settle()
        h.client.set_quantity(99)
        assert(h.state().sel.qty == 6, 'quantity above the stack')
        h.client.set_quantity(0)
        assert(h.state().sel.qty == 1, 'quantity below 1')
    end)

    it('full trove, full inventory, a Rare item already carried, and a damaged stored row', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 4)
        p:addItem(item.CHARIVARI)
        local h = harness(p)
        h.settle()
        XiTroveTest.setCapacity(accid, 1)
        assert(deposit(h, slotOf(p, item.CHARIVARI)), 'deposit')
        h.settle()
        assert(deposit(h, slotOf(p, item.WIND_CRYSTAL)), 'second deposit starts (the server decides)')
        h.settle()
        assert(h.state().status.text == P.message('full') and h.state().pending == nil, 'full: ' .. h.state().status.text)
        assert(p:getItemCount(item.WIND_CRYSTAL) == 4, 'crystals moved into a full trove')

        p:addItem(item.CHARIVARI)
        assert(withdraw(h, rowOf(h, item.CHARIVARI)), 'rare withdrawal starts')
        h.settle()
        assert(h.state().status.text == P.message('rare') and #XiTroveTest.troveRows(accid) == 1, 'rare: ' .. h.state().status.text)
        p:delItem(item.CHARIVARI, 1)

        while p:getFreeSlotsCount() > 0 do
            p:addItem(item.FIRE_CRYSTAL, 12)
        end

        assert(withdraw(h, rowOf(h, item.CHARIVARI)), 'withdrawal with a full inventory starts')
        h.settle()
        assert(h.state().status.text == P.message('invfull') and #XiTroveTest.troveRows(accid) == 1, 'invfull: ' .. h.state().status.text)

        XiTroveTest.setTroveRowExtraRaw(XiTroveTest.troveRows(accid)[1].id, '0102')
        h.client.refresh()
        h.settle()
        assert(h.state().rows[1].corrupt == true, 'the damaged row is not flagged')
        h.client.select_row(h.state().rows[1])
        h.settle()
        local verdict, text = h.client.check_withdraw()
        assert(verdict == 'refused' and text == P.message('corrupt'), 'corrupt verdict')
        local takes = h.sent('take')
        assert(h.client.withdraw() == false and h.sent('take') == takes, 'a take was sent for a damaged row')
        assert(#XiTroveTest.troveRows(accid) == 1, 'the damaged row is gone')
    end)

    it('a selection that changed is refused: in the game client, and by the server fingerprint', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.BRONZE_SWORD)
        local slot = slotOf(p, item.BRONZE_SWORD)
        local h = harness(p)
        h.settle()

        -- 1. the stack in that slot changed after it was selected: the addon itself refuses
        h.client.select_inventory(slot)
        h.settle()
        XiTroveTest.setMemoryExtra(p, slot, AUGMENTS, false)
        local verdict = h.client.check_deposit()
        assert(verdict == 'stale', 'client-side stale: ' .. tostring(verdict))
        assert(h.client.deposit() == false and h.sent('put') == 0, 'a changed selection was sent')

        -- 2. the game client still shows the old stack (it has not caught up): the server's fingerprint refuses
        h.client.select_inventory(slot)
        h.settle()
        h.frozen = { [slot] = h.inventory.get(slot) }
        XiTroveTest.setMemoryExtra(p, slot, string.rep('00', 24), false)
        assert(h.client.check_deposit() == 'ok', 'fixture: the addon cannot see the change')
        assert(h.client.deposit(), 'deposit starts')
        h.settle()
        assert(h.state().status.text == P.message('stale') and h.state().sel == nil, 'server-side stale: ' .. h.state().status.text)
        assert(#XiTroveTest.troveRows(accid) == 0 and p:getItemCount(item.BRONZE_SWORD) == 1 and h.state().pending == nil, 'the sword moved')
        h.frozen = nil

        -- 3. the game and the server disagree about the details: nothing is sent
        h.client.select_inventory(slot)
        h.settle()
        h.frozen = { [slot] = { id = item.BRONZE_SWORD, count = 1, extra = AUGMENTS, flags = 0 } }
        h.state().sel.extra = AUGMENTS
        local puts = h.sent('put')
        assert(h.client.check_deposit() == 'mismatch' and h.client.deposit() == false and h.sent('put') == puts, 'a mismatch was sent')
    end)

    it('without instance data from the game, a deposit needs the player to confirm the server\'s description', function()
        local p = spawn()
        p:addItem(item.BRONZE_SWORD)
        local slot = slotOf(p, item.BRONZE_SWORD)
        local h = harness(p)
        h.noExtra = true
        h.settle()
        h.client.select_inventory(slot)
        h.settle()
        assert(h.client.check_deposit() == 'confirm', 'verdict')
        assert(h.client.deposit() == false and h.state().confirm ~= nil and h.sent('put') == 0, 'sent without confirmation')
        h.client.cancel_confirm()
        assert(h.state().confirm == nil and h.client.confirm_deposit() == false and h.sent('put') == 0, 'confirm after cancel')
        h.client.deposit()
        assert(h.client.confirm_deposit() == true, 'confirm')
        h.settle()
        assert(p:getItemCount(item.BRONZE_SWORD) == 0 and h.state().status.level == 'ok', 'the confirmed deposit')
    end)

    it('a change of the trove elsewhere reloads the page; a withdrawal still takes the selected row, not its position', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 3)
        p:addItem(item.FIRE_CRYSTAL, 4)
        local h = harness(p)
        h.settle()
        deposit(h, slotOf(p, item.WIND_CRYSTAL))
        h.settle()
        deposit(h, slotOf(p, item.FIRE_CRYSTAL))
        h.settle()
        local fire = rowOf(h, item.FIRE_CRYSTAL)
        assert(#h.state().rows == 2 and h.state().rows[2].id == fire.id, 'fixture: fire is the second row')
        h.client.select_row(fire)
        h.settle()

        -- another character of the account takes the first row: positions shift, the revision moves
        local wind = rowOf(h, item.WIND_CRYSTAL)
        local r = XiTroveTake(p, XiTroveScope(p), 'elsewhere1', wind.id, item.WIND_CRYSTAL, 3)
        assert(r.ok, 'fixture take')
        assert(h.client.withdraw(), 'withdraw')
        h.settle()
        assert(p:getItemCount(item.FIRE_CRYSTAL) == 4 and #XiTroveTest.troveRows(accid) == 0, 'the wrong row was withdrawn')
        assert(#h.state().rows == 0 and h.state().info.used == 0, 'the page was not reloaded after the revision changed')
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- C. request recovery
    ---------------------------------------------------------------------------------------------------------------
    it('a lost success answer: the addon asks for the status and never sends the transfer twice', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 6)
        local h = harness(p)
        h.settle()
        h.mangle = function(body, lines)
            if string.find(body, ' put ', 1, true) then
                return {} -- the server did it; the answer never arrives
            end

            return lines
        end

        assert(deposit(h, slotOf(p, item.WIND_CRYSTAL), 4), 'deposit')
        h.run(3)
        assert(h.state().pending ~= nil and h.state().pending.state == 'sent' and h.state().status.level ~= 'ok', 'success shown before an answer')
        assert(h.client.blocked() == 'A transfer is still being checked.', 'another transfer could start')
        h.settle()
        local S = h.state()
        assert(S.pending == nil and S.status.level == 'ok' and string.find(S.status.text, 'confirmed by the server', 1, true), 'not resolved: ' .. S.status.text)
        assert(h.sent('put') == 1 and h.sent('stat') >= 1, 'puts on the wire: ' .. h.sent('put'))
        assert(troveQty(accid) == 4 and p:getItemCount(item.WIND_CRYSTAL) == 2 and #XiTroveTest.logRows(accid) == 1, 'exactly one transfer')
        assert(h.note() == nil, 'the note stayed')
    end)

    it('a request that never arrived: nothing is sent again until the player says so, then the same request id', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 6)
        local h = harness(p)
        h.settle()
        local lost = 0
        h.loseRequest = function(body)
            if string.find(body, ' put ', 1, true) and lost == 0 then
                lost = lost + 1
                return true
            end

            return false
        end

        assert(deposit(h, slotOf(p, item.WIND_CRYSTAL), 4), 'deposit')
        h.settle()
        local S = h.state()
        assert(S.pending ~= nil and S.pending.state == 'absent' and S.status.level == 'warn', 'state: ' .. tostring(S.pending and S.pending.state))
        assert(h.sent('put') == 1 and troveQty(accid) == 0 and p:getItemCount(item.WIND_CRYSTAL) == 6, 'something moved or was resent')
        h.run(40)
        assert(h.sent('put') == 1, 'the addon resent the transfer by itself')
        assert(h.client.deposit() == false, 'a new transfer started while one is pending')

        local _, first = h.sent('put')
        assert(h.client.retry_pending() == true, 'retry')
        h.settle()
        local n, second = h.sent('put')
        local function words(body)
            return (string.gsub(body, '^%d+ %w+ ', ''))
        end

        assert(n == 2 and words(first) == words(second), 'the retry is not the same request: ' .. tostring(second))
        assert(h.state().pending == nil and h.state().status.level == 'ok' and troveQty(accid) == 4 and #XiTroveTest.logRows(accid) == 1, 'after the retry')
    end)

    -- M3 (protocol 2), the real addon code against the real backend. XiTroveTest.setEpoch stands for the last step of
    -- the launcher's whole-world restore and XiTroveTest.forgetRequest for "the restore went back to before this
    -- request"; no database is actually restored here.
    it('M3: after a whole-world restore the addon\'s note is refused as stale, never sent again, and the addon follows the server', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 6)
        local epoch = XiTroveTest.epoch()
        local h = harness(p)
        h.settle()
        local oldScope = h.state().scope
        assert(oldScope == XiTroveScope(p), 'fixture: the addon holds the server\'s scope')
        local lost = 0
        h.loseRequest = function(body)
            if string.find(body, ' put ', 1, true) and lost == 0 then
                lost = lost + 1
                return true
            end

            return false
        end

        assert(deposit(h, slotOf(p, item.WIND_CRYSTAL), 4), 'deposit')
        h.settle()
        local note = h.note()
        assert(h.state().pending ~= nil and h.state().pending.state == 'absent' and note ~= nil, 'fixture: an unfinished transfer with a note')
        local _, putLine = h.sent('put')
        assert(string.find(putLine, ' put ' .. oldScope .. ' ', 1, true), 'the put did not carry the scope: ' .. tostring(putLine))

        -- the world is restored: another epoch (and the log has nothing about that request, as before)
        XiTroveTest.setEpoch(epoch.a % 2147483646 + 1, epoch.b)
        local ok, why = pcall(function()
            assert(h.client.retry_pending() == true, 'send again (the addon cannot know yet)')
            h.settle()
            local S = h.state()
            assert(h.sent('put') == 2, 'puts on the wire: ' .. h.sent('put'))
            assert(troveQty(accid) == 0 and p:getItemCount(item.WIND_CRYSTAL) == 6 and #XiTroveTest.logRows(accid) == 0, 'the stale transfer moved something')
            assert(S.pending == nil and S.scope == XiTroveScope(p) and S.scope ~= oldScope, 'the addon did not follow the server')
            h.run(120)
            assert(h.sent('put') == 2 and h.sent('void') == 0, 'the addon sent the old transfer again by itself')
            assert(h.client.retry_pending() == false and h.client.cancel_pending() == false, 'retry or cancel still offered')
            -- the old line itself, sent by hand: refused by the backend
            local out = {}
            X.handle(p, string.sub(putLine, 1), function(l) out[#out + 1] = l end)
            assert(#out == 2 and string.find(out[1], '|err|epoch|', 1, true), 'the old line: ' .. tostring(out[1]))
            assert(troveQty(accid) == 0 and p:getItemCount(item.WIND_CRYSTAL) == 6, 'the old line moved something')
            -- a transfer started now is a new one and works
            assert(deposit(h, slotOf(p, item.WIND_CRYSTAL), 2), 'a new deposit')
            h.settle()
            assert(h.state().pending == nil and troveQty(accid) == 2 and p:getItemCount(item.WIND_CRYSTAL) == 4, 'the new deposit')
        end)

        XiTroveTest.setEpoch(epoch.a, epoch.b)
        assert(ok, why)
    end)

    it('M3: a status question from before a restore is refused; the lost transfer is not reported from the old history', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 6)
        local epoch = XiTroveTest.epoch()
        local h = harness(p)
        h.settle()
        h.mangle = function(body, lines)
            if string.find(body, ' put ', 1, true) or string.find(body, ' stat ', 1, true) then
                return {} -- the server did it; neither the answer nor the first status answers arrive
            end

            return lines
        end

        assert(deposit(h, slotOf(p, item.WIND_CRYSTAL), 4), 'deposit')
        h.run(12)
        assert(h.state().pending ~= nil and troveQty(accid) == 4, 'fixture: carried out, outcome unknown to the addon')
        local reqid = h.state().pending.reqid
        -- the restore goes back to before that transfer: its row is gone, the epoch is another
        XiTroveTest.forgetRequest(accid, reqid)
        XiTroveTest.setEpoch(epoch.a % 2147483646 + 1, epoch.b)
        h.mangle = nil
        local ok, why = pcall(function()
            h.settle()
            local S = h.state()
            assert(S.pending == nil and S.scope == XiTroveScope(p), 'the addon still holds the old transfer: ' .. tostring(S.pending and S.pending.state))
            assert(S.status.level ~= 'ok', 'the addon reported success from the old timeline: ' .. tostring(S.status.text))
            assert(h.sent('put') == 1, 'the transfer was sent again: ' .. h.sent('put'))
        end)

        XiTroveTest.setEpoch(epoch.a, epoch.b)
        assert(ok, why)
    end)

    it('a transfer the server never saw can be cancelled, and only then', function()
        local p = spawn()
        p:addItem(item.WIND_CRYSTAL, 6)
        local h = harness(p)
        h.settle()
        h.loseRequest = function(body)
            return string.find(body, ' put ', 1, true) ~= nil
        end

        deposit(h, slotOf(p, item.WIND_CRYSTAL), 4)
        h.run(2)
        assert(h.client.cancel_pending() == false and h.state().pending ~= nil, 'cancelled before the outcome was known')
        h.settle()
        assert(h.state().pending.state == 'absent' and h.client.cancel_pending() == true, 'cancel')
        -- (review 3) the transfer is dropped only when the server has written the cancellation down
        assert(h.state().pending ~= nil and h.note() ~= nil, 'dropped before the server confirmed')
        h.settle()
        assert(h.state().pending == nil and h.note() == nil and p:getItemCount(item.WIND_CRYSTAL) == 6, 'after cancel')
        assert(h.state().status.text == 'Transfer cancelled. Nothing was moved.' and h.sent('void') == 1, 'status: ' .. h.state().status.text)

        -- the lost line reaches the server after all (late, or sent again by anything): refused, nothing moves
        local _, lostPut = h.sent('put')
        local lines = {}
        X.handle(p, lostPut, function(l)
            lines[#lines + 1] = l
        end)

        assert(string.find(lines[1] or '', '|err|cancelled|', 1, true), 'the late transfer was not refused: ' .. tostring(lines[1]))
        local log = XiTroveTest.logRows(accidOf(p))
        assert(p:getItemCount(item.WIND_CRYSTAL) == 6 and troveQty(accidOf(p)) == 0 and #log == 1 and log[1].op == 'void', 'a cancelled transfer was carried out')
    end)

    it('final review: ten transfers cancelled through the addon, then a late copy of each: none is carried out', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 6)
        local h = harness(p)
        h.settle()
        h.loseRequest = function(body)
            return string.find(body, ' put ', 1, true) ~= nil
        end

        local lost = {}
        for i = 1, 10 do
            assert(deposit(h, slotOf(p, item.WIND_CRYSTAL), 1), 'deposit ' .. i .. ': ' .. h.state().status.text)
            h.settle()
            assert(h.state().pending ~= nil and h.state().pending.state == 'absent', 'fixture ' .. i)
            local _, body = h.sent('put')
            lost[i] = body
            assert(h.client.cancel_pending() == true, 'cancel ' .. i)
            h.settle()
            assert(h.state().pending == nil and h.state().status.text == 'Transfer cancelled. Nothing was moved.', 'cancel ' .. i .. ': ' .. h.state().status.text)
        end

        for i = 1, 10 do
            local lines = {}
            X.handle(p, lost[i], function(l)
                lines[#lines + 1] = l
            end)

            assert(string.find(lines[1] or '', '|err|cancelled|', 1, true), 'the late copy of cancelled transfer ' .. i .. ' was not refused: ' .. tostring(lines[1]))
        end

        assert(p:getItemCount(item.WIND_CRYSTAL) == 6 and troveQty(accid) == 0 and #XiTroveTest.logRows(accid) == 10, 'a cancelled transfer was carried out')
        -- and the stack is still the player's to deposit
        h.loseRequest = nil
        assert(deposit(h, slotOf(p, item.WIND_CRYSTAL), 2), 'a deposit afterwards')
        h.settle()
        assert(troveQty(accid) == 2 and h.state().status.level == 'ok', 'the deposit afterwards')
    end)

    it('final review: a copy of the world that runs elsewhere is not the world a note was made in', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 6)
        local files = {}
        local h = harness(p, files)
        h.settle()
        h.loseRequest = function(body)
            return string.find(body, ' put ', 1, true) ~= nil
        end

        deposit(h, slotOf(p, item.WIND_CRYSTAL), 4)
        h.settle()
        local note, noteKey = h.note()
        assert(note ~= nil and h.state().pending.state == 'absent', 'fixture: an unfinished transfer')

        -- the same database content - the same world number, account, character, items - served from another place
        -- (M3: the C++ module computes the scope; the test build makes it answer as from another place)
        XiTroveTest.placeSalt('the copy')
        local ok, why = pcall(function()
            local hc = harness(p, files)
            hc.settle()
            assert(hc.state().scope ~= nil and hc.state().scope ~= note.scope, 'the copy answers with the scope of the original')
            assert(hc.state().pending == nil, 'the transfer is pending in the copy')
            assert(hc.sent('stat') == 0 and hc.sent('put') == 0 and hc.sent('void') == 0, 'the copy was asked about the transfer')
            assert(hc.client.retry_pending() == false and hc.client.cancel_pending() == false, 'retry or cancel offered in the copy')
            assert(files[noteKey] ~= nil and troveQty(accid) == 0 and p:getItemCount(item.WIND_CRYSTAL) == 6, 'the note or the items changed')
        end)

        XiTroveTest.placeSalt(nil)
        assert(ok, why)

        -- the original again: the note is found there
        local h2 = harness(p, files)
        h2.settle()
        assert(h2.state().pending ~= nil and h2.state().pending.reqid == note.reqid and h2.state().pending.state == 'absent', 'the original no longer finds its note')
    end)

    it('review 3: a cancellation that comes after the transfer was carried out reports the transfer, not a cancellation', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 6)
        local h = harness(p)
        h.settle()
        h.loseRequest = function(body)
            return string.find(body, ' put ', 1, true) ~= nil
        end

        deposit(h, slotOf(p, item.WIND_CRYSTAL), 4)
        h.settle()
        assert(h.state().pending.state == 'absent', 'fixture: the server has not seen it')
        -- the delayed line arrives between the status answer and the player's Cancel
        local _, lostPut = h.sent('put')
        X.handle(p, lostPut, function() end)
        assert(troveQty(accid) == 4, 'fixture: the delayed transfer was carried out')
        assert(h.client.cancel_pending() == true, 'cancel')
        h.settle()
        local S = h.state()
        assert(S.pending == nil and S.status.level == 'ok' and string.find(S.status.text, 'Stored 4 x', 1, true), 'reported as: ' .. S.status.text)
        assert(troveQty(accid) == 4 and p:getItemCount(item.WIND_CRYSTAL) == 2 and #XiTroveTest.logRows(accid) == 1 and h.sent('put') == 1, 'exactly one transfer')
    end)

    it('while the status cannot be read, the transfer stays unresolved and blocks everything else', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 6)
        p:addItem(item.FIRE_CRYSTAL, 2)
        local h = harness(p)
        h.settle()
        local deaf = true
        h.mangle = function(body, lines)
            if deaf and (string.find(body, ' put ', 1, true) or string.find(body, ' stat ', 1, true)) then
                return {}
            end

            return lines
        end

        deposit(h, slotOf(p, item.WIND_CRYSTAL), 4)
        h.run(60)
        local S = h.state()
        assert(S.pending ~= nil and S.pending.state == 'unresolved' and S.status.level == 'warn', 'state: ' .. tostring(S.pending and S.pending.state))
        assert(h.note() ~= nil and h.sent('put') == 1 and h.sent('stat') >= 2, 'note / puts / stats')
        h.client.select_inventory(slotOf(p, item.FIRE_CRYSTAL))
        assert(h.client.deposit() == false and h.sent('put') == 1, 'a second transfer started')
        assert(h.client.retry_pending() == false and h.client.cancel_pending() == false, 'retry or cancel offered while unresolved')

        deaf = false
        h.client.check_pending()
        h.settle()
        assert(h.state().pending == nil and h.state().status.level == 'ok' and troveQty(accid) == 4 and #XiTroveTest.logRows(accid) == 1, 'not resolved once the server answers')
    end)

    it('reloading the addon with a transfer pending: the note is found, the status asked, nothing sent twice', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 6)
        local files = {}
        local h = harness(p, files)
        h.settle()
        h.mangle = function(body, lines)
            return string.find(body, ' put ', 1, true) and {} or lines
        end

        deposit(h, slotOf(p, item.WIND_CRYSTAL), 4)
        h.run(1.5)
        assert(h.note() ~= nil and h.note().op == 'put' and h.note().scope == h.state().scope and #h.note().scope == 16, 'the note')

        -- the addon is reloaded (or the game restarted): a new instance, the same note file
        local h2 = harness(p, files)
        h2.run(0.5)
        -- (the note can only be read once the server has said which world and character this is)
        assert(h2.state().pending == nil and h2.client.blocked() ~= nil and #h2.wire == 0, 'before the server named itself')
        for _ = 1, 40 do
            if h2.state().pending ~= nil then
                break
            end

            h2.run(0.25)
        end

        assert(h2.state().pending ~= nil and h2.state().pending.state == 'unresolved', 'the new instance did not pick the note up')
        assert(h2.client.blocked() ~= nil and h2.sent('info') == 1 and #h2.wire == 1, 'transfers allowed before the old one is resolved')
        h2.settle()
        assert(h2.state().pending == nil and h2.state().status.level == 'ok', 'not resolved: ' .. h2.state().status.text)
        assert(h2.sent('put') == 0 and h2.sent('stat') >= 1 and h.note() == nil, 'the reloaded addon sent a transfer')
        assert(troveQty(accid) == 4 and #XiTroveTest.logRows(accid) == 1, 'exactly one transfer')

        -- a damaged or foreign note is not believed
        local scope = h2.state().scope
        local key = h.name .. ':' .. scope
        for what, record in pairs({
            ['another character'] = { v = 2, char = 'Someoneelse', scope = scope, reqid = 'x1', op = 'put', args = { 'x1', 1, 2, 3, 'ab' }, qty = 3, itemId = 2 },
            ['a bad request id']  = { v = 2, char = h.name, scope = scope, reqid = 'x1; DROP', op = 'put', args = { 'x1; DROP', 1, 2, 3, 'ab' }, qty = 3, itemId = 2 },
            ['another scope']     = { v = 2, char = h.name, scope = string.rep('0', 16), reqid = 'x1', op = 'put', args = { 'x1', 1, 2, 3, 'ab' }, qty = 3, itemId = 2 },
            ['no scope (old)']    = { v = 1, char = h.name, reqid = 'x1', op = 'put', args = { 'x1', 1, 2, 3, 'ab' }, qty = 3, itemId = 2 },
        }) do
            files[key] = record
            local hx = harness(p, files)
            hx.settle()
            assert(hx.state().pending == nil and hx.sent('stat') == 0 and hx.sent('put') == 0, 'a note of ' .. what .. ' was used')
        end

        files[key] = nil
    end)

    it('review 2: a note is never used for a character of the same name on another account', function()
        local p, q = spawn(), spawn()
        local accP, accQ = accidOf(p), accidOf(q)
        assert(accP ~= accQ, 'fixture: two accounts')
        p:addItem(item.WIND_CRYSTAL, 6)
        q:addItem(item.WIND_CRYSTAL, 6)
        local files = {}
        local h = harness(p, files, 'Samename')
        h.settle()
        h.loseRequest = function(body)
            return string.find(body, ' put ', 1, true) ~= nil
        end

        deposit(h, slotOf(p, item.WIND_CRYSTAL), 4)
        h.settle()
        local note, noteKey = h.note()
        assert(note ~= nil and h.state().pending.state == 'absent', 'fixture: an unfinished transfer of the first account')
        local _, lostPut = h.sent('put')

        -- the same Ashita, the same character name, another account (the same holds for another world)
        local hq = harness(q, files, 'Samename')
        hq.settle()
        assert(hq.state().scope ~= h.state().scope, 'two characters got one scope')
        assert(hq.state().pending == nil, 'the first account\'s transfer is pending for the second account')
        assert(hq.sent('stat') == 0 and hq.sent('put') == 0 and hq.sent('void') == 0, 'the second account was asked about it')
        assert(hq.client.retry_pending() == false and hq.client.cancel_pending() == false, 'retry or cancel offered to the second account')
        assert(files[noteKey] ~= nil and troveQty(accQ) == 0 and q:getItemCount(item.WIND_CRYSTAL) == 6, 'the note or the second account changed')
        -- the second account's own transfer works and leaves the first one's note alone
        assert(deposit(hq, slotOf(q, item.WIND_CRYSTAL), 2), 'second account deposit: ' .. hq.state().status.text)
        hq.settle()
        assert(troveQty(accQ) == 2 and troveQty(accP) == 0 and files[noteKey] ~= nil, 'after the second account\'s deposit')

        -- the first character again: its note is found and can be finished there
        local h2 = harness(p, files, 'Samename')
        h2.settle()
        assert(h2.state().pending ~= nil and h2.state().pending.state == 'absent' and h2.state().pending.reqid == note.reqid, 'the first account again')
        assert(h2.client.retry_pending() == true, 'send again')
        h2.settle()
        local _, again = h2.sent('put')
        assert((string.gsub(again, '^%d+ %w+ ', '')) == (string.gsub(lostPut, '^%d+ %w+ ', '')), 'not the same request')
        assert(troveQty(accP) == 4 and #XiTroveTest.logRows(accP) == 1 and troveQty(accQ) == 2 and files[noteKey] == nil, 'after finishing it')
    end)

    it('nothing is sent when the note cannot be written', function()
        local p = spawn()
        p:addItem(item.WIND_CRYSTAL, 6)
        local h = harness(p)
        h.settle()
        h.saveFails = true
        assert(deposit(h, slotOf(p, item.WIND_CRYSTAL), 4) == false, 'started without a note')
        h.settle()
        assert(h.sent('put') == 0 and h.state().pending == nil and h.state().status.level == 'bad' and p:getItemCount(item.WIND_CRYSTAL) == 6, 'sent anyway')
    end)

    it('double clicks and repeated answers do not make a second transfer', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 6)
        local h = harness(p)
        h.settle()
        h.mangle = function(_, lines)
            local twice = {}
            for _, l in ipairs(lines) do
                twice[#twice + 1] = l
                twice[#twice + 1] = l
            end

            return twice
        end

        h.client.select_inventory(slotOf(p, item.WIND_CRYSTAL))
        h.settle()
        h.client.set_quantity(2)
        assert(h.client.deposit() == true, 'first click')
        assert(h.client.deposit() == false and h.client.deposit() == false, 'second and third click started transfers')
        h.settle()
        assert(h.sent('put') == 1 and troveQty(accid) == 2 and #XiTroveTest.logRows(accid) == 1, 'transfers: ' .. h.sent('put'))
        assert(h.state().status.level == 'ok' and h.state().stats.spoiled == 0, 'repeated lines spoiled the answer')
    end)

    it('a page with a lost or reordered line is not used: it is asked for again', function()
        local p = spawn()
        local accid = accidOf(p)
        local h = harness(p)
        h.settle()
        for _ = 1, 5 do
            XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 3, '', 0)
        end

        local spoil = 1
        h.mangle = function(body, lines)
            if string.find(body, ' page ', 1, true) and spoil > 0 then
                spoil = spoil - 1
                table.remove(lines, 2) -- one row line is lost
            end

            return lines
        end

        local pagesBefore = h.sent('page')
        h.client.refresh()
        h.settle()
        assert(#h.state().rows == 5 and h.sent('page') == pagesBefore + 2 and h.state().stats.spoiled == 1, 'rows: ' .. #h.state().rows)

        -- the end line before the last row: the answer is incomplete at its end, so it is not used either
        spoil = 1
        h.mangle = function(body, lines)
            if string.find(body, ' page ', 1, true) and spoil > 0 then
                spoil = spoil - 1
                lines[#lines], lines[#lines - 1] = lines[#lines - 1], lines[#lines]
            end

            return lines
        end

        h.client.refresh()
        h.settle()
        assert(#h.state().rows == 5 and h.state().stats.spoiled == 2, 'a reordered page was used')
    end)

    it('lines that are not the server\'s answers are never used', function()
        local p = spawn()
        p:addItem(item.WIND_CRYSTAL, 6)
        local h = harness(p)
        h.settle()
        local c = h.client
        -- other players' chat always starts with their name: never a protocol line, never hidden
        assert(c.text_in('Bob : XT1|abcd1|1|ok|put|x|1|1|1|0|1|0') == false, 'say')
        assert(c.text_in('Bob>> XT1|abcd1|end|1') == false and c.text_in('(Bob) XT1|abcd1|end|1') == false, 'tell / party')
        assert(c.text_in('Bob XT1|abcd1|end|1') == false, 'emote')
        -- a well-formed line with a tag nobody asked for: hidden, counted, ignored
        local ignored = h.state().stats.ignored
        assert(c.text_in('XT1|zzzz9|1|info|999|999|1|1|-|-|20') == true and c.text_in('XT1|zzzz9|end|1') == true, 'hidden')
        assert(h.state().stats.ignored == ignored + 2 and h.state().info.used == 0, 'a stray answer was used')

        -- a "success" for a transfer in flight under another request id is not believed
        h.mangle = function(body, lines)
            if string.find(body, ' put ', 1, true) then
                local tag = string.match(body, '^%d+ (%w+) ')
                return { 'XT1|' .. tag .. '|1|ok|take|someotherid|1|1|1|0|1|0', 'XT1|' .. tag .. '|end|1' }
            elseif string.find(body, ' stat ', 1, true) then
                return {} -- (so that the state after the forged line can be looked at)
            end

            return lines
        end

        deposit(h, slotOf(p, item.WIND_CRYSTAL), 2)
        h.run(3)
        assert(h.state().status.level ~= 'ok' and h.state().pending ~= nil and h.state().pending.state == 'unresolved', 'a forged success was shown')
        h.mangle = nil
        h.client.check_pending()
        h.settle()
        assert(h.state().pending == nil and h.state().status.level == 'ok', 'resolved by the status question')
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- combat, visitors, switched off, locks
    ---------------------------------------------------------------------------------------------------------------
    it('combat: browsing works, transfers are disabled and refused; leaving combat enables them again', function()
        local p = spawn(xi.zone.WEST_RONFAURE)
        p:changeJob(xi.job.WAR)
        p:setLevel(75)
        p:addItem(item.WIND_CRYSTAL, 6)
        local h = harness(p)
        h.settle()
        deposit(h, slotOf(p, item.WIND_CRYSTAL), 2)
        h.settle()
        local mob = p.entities:moveTo('Wild_Rabbit')
        mob:respawn()
        mob:setUnkillable(true)
        p.actions:engage(mob)
        xi.test.world:tickEntity(p)

        h.run(1) -- the addon notices the engaged state and asks the server
        h.settle()
        local S = h.state()
        assert(S.info.canTransfer == false and S.info.block == 'combat', string.format('info in combat: can %s block %s',
            tostring(S.info.canTransfer), tostring(S.info.block)))
        assert(h.client.blocked() == P.message('combat'), 'blocked text: ' .. tostring(h.client.blocked()))
        assert(#S.rows == 1 and S.avail == nil, string.format('browsing in combat: rows %d avail %s status %s pending %s', #S.rows, tostring(S.avail), tostring(S.status and S.status.level), tostring(S.pending)))
        h.client.select_row(S.rows[1])
        h.settle()
        assert(h.state().sel.view ~= nil, 'item details in combat')
        local takes = h.sent('take')
        assert(h.client.withdraw() == false and h.sent('take') == takes, 'a withdrawal was sent in combat')

        p:disengage()
        xi.test.world:tickEntity(p)
        assert(XiTroveInfo(p).canTransfer == true, 'fixture: the character is still in combat: ' .. tostring(XiTroveInfo(p).block))
        h.run(1) -- the addon notices again
        h.settle()
        assert(h.state().info.canTransfer == true and h.client.blocked() == nil, 'still blocked out of combat')
        assert(h.client.withdraw() == true, 'withdrawal after combat: ' .. h.state().status.text)
        h.settle()
        assert(h.state().status.level == 'ok' and p:getItemCount(item.WIND_CRYSTAL) == 6, 'the withdrawal after combat')
    end)

    it('a visitor sees only the message: no lists, no requests for items', function()
        local p = spawn()
        p:addItem(item.WIND_CRYSTAL, 6)
        p:setCharVar('COOP_GUEST', 1)
        local h = harness(p)
        h.settle()
        local S = h.state()
        assert(S.avail == 'visitor' and P.message(S.avail) == 'Your trove stays in your home world while you are visiting.', 'visitor state')
        assert(#S.rows == 0 and S.info == nil and h.sent('page') == 0, 'a visitor got trove data')
        h.client.select_inventory(slotOf(p, item.WIND_CRYSTAL))
        h.settle()
        assert(h.client.deposit() == false and h.sent('put') == 0 and h.sent('inv') == 0, 'a visitor sent item requests')
        assert(h.client.blocked() == 'Your trove stays in your home world while you are visiting.', 'blocked text')
    end)

    it('a switched-off server: one message, no transfer attempts', function()
        local p = spawn()
        p:addItem(item.WIND_CRYSTAL, 6)
        XiTroveTest.setEnabled(false)
        local h = harness(p)
        h.settle()
        assert(h.state().avail == 'disabled' and h.client.blocked() == P.message('disabled'), 'disabled state')
        h.run(35)
        assert(h.sent('put') == 0 and h.sent('take') == 0 and h.sent('page') == 0, 'requests to a switched-off server')
        XiTroveTest.setEnabled(true)
        h.client.refresh()
        h.settle()
        assert(h.state().avail == nil and h.state().pageLoaded, 'not usable again after it was switched on')
    end)

    it('a locked trove can be read but not changed, and offers no way around it', function()
        local p = spawn()
        local accid = accidOf(p)
        p:addItem(item.WIND_CRYSTAL, 6)
        local h = harness(p)
        h.settle()
        deposit(h, slotOf(p, item.WIND_CRYSTAL), 2)
        h.settle()
        XiTroveTest.setCharVarDb(p:getID(), '[WH]gen', nil) -- the character was "restored"
        h.client.refresh()
        h.settle()
        local S = h.state()
        assert(S.info.locked == 'restored' and S.status.level == 'warn' and S.status.text == P.message('restored'), 'lock shown')
        assert(#S.rows == 1, 'a locked trove cannot be read')
        assert(h.client.blocked() == P.message('restored'), 'blocked text')
        local puts = h.sent('put')
        h.client.select_inventory(slotOf(p, item.WIND_CRYSTAL))
        h.settle()
        assert(h.client.deposit() == false and h.sent('put') == puts, 'a deposit into a locked trove was sent')
        assert(h.client.retry_pending() == false and h.client.cancel_pending() == false, 'a way around the lock')
        assert(XiTroveTest.accountRow(accid)[1].lock_state == 'restored' and #XiTroveTest.troveRows(accid) == 1, 'the lock or the rows changed')
    end)
    ---------------------------------------------------------------------------------------------------------------
    -- (UI 1.1) the whole trove, read page after page with the existing page request
    ---------------------------------------------------------------------------------------------------------------
    it('(UI 1.1) the addon reads the whole trove through the adapter and keeps it right across a transfer', function()
        local p     = spawn()
        local accid = XiTroveTest.accid(p)
        assert(XiTroveInfo(p).ok, 'fixture: the trove')
        for i = 1, 44 do
            XiTroveTest.insertTroveRow(accid, (i % 2 == 0) and item.WIND_CRYSTAL or item.FIRE_CRYSTAL, 1 + i % 12, '', 0)
        end

        XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 3, 'Tester', 0) -- a signed stack, the 45th

        local function same(S)
            local rows = XiTroveTest.troveRows(accid)
            if #S.cat.rows ~= #rows then
                return false, string.format('%d rows in the addon, %d in the database', #S.cat.rows, #rows)
            end

            for i, row in ipairs(rows) do
                local mine = S.cat.rows[i]
                if mine.id ~= row.id or mine.itemId ~= row.itemid or mine.qty ~= row.quantity or mine.signed ~= (row.signature ~= '') then
                    return false, 'row ' .. i .. ' differs'
                end
            end

            return true, #rows
        end

        local h = harness(p)
        h.client.set_catalog(true)
        h.settle()
        local S = h.state()
        local ok, why = same(S)
        assert(S.cat.loaded and not S.cat.loading and ok, 'the whole trove: ' .. tostring(why))
        assert(#S.cat.rows == 45 and h.sent('rows') == 1 and h.sent('page') == 0, 'one question for 45 stacks (1.2): ' .. h.sent('rows'))
        assert(S.cat.rows[45].signed == true and S.cat.rows[44].signed == false, 'the signed stack is marked, its neighbour is not')
        assert(S.info.maxPage == 20, 'fixture: the adapter\'s page size')
        for _, body in ipairs(h.wire) do
            assert(string.match(body, '^%d+ %w+ info$') or string.match(body, '^%d+ %w+ rows %x+ %d+ %d+$'), 'something else than a reading request: ' .. body)
        end

        -- a stack beyond the first page: selected, described by the server, part of it taken out
        local far = S.cat.rows[43]
        local had = far.qty
        h.client.select_row(far)
        h.settle()
        S = h.state()
        assert(S.sel and S.sel.row == far.id and S.sel.view and S.sel.view.qty == had, 'the row of the third page')
        h.client.set_quantity(1)
        local before = p:getItemCount(far.itemId)
        assert(h.client.withdraw() == true, 'withdraw: ' .. tostring(h.client.blocked()))
        h.settle()
        S = h.state()
        assert(S.pending == nil and S.status.level == 'ok' and p:getItemCount(far.itemId) == before + 1, 'the withdrawal: ' .. S.status.text)
        ok, why = same(S)
        assert(S.cat.loaded and ok, 'after the transfer: ' .. tostring(why))
        assert(#XiTroveTest.troveRows(accid) == (had > 1 and 45 or 44), 'the database')

        -- another character of the account stores something meanwhile: the next look sees it
        XiTroveTest.insertTroveRow(accid, item.WIND_CRYSTAL, 2, '', 0)
        h.client.refresh()
        h.settle()
        S = h.state()
        ok, why = same(S)
        assert(ok and S.cat.loaded, 'after Refresh: ' .. tostring(why))
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- (Performance 1.2) the "rows" request, the list kept after own transfers, an older adapter
    ---------------------------------------------------------------------------------------------------------------
    -- the addon's complete list against the database: ids, items, quantities, the signed mark
    local function sameAsDb(S, accid)
        local rows = XiTroveTest.troveRows(accid)
        if #S.cat.rows ~= #rows then
            return false, string.format('%d rows in the addon, %d in the database', #S.cat.rows, #rows)
        end

        for i, row in ipairs(rows) do
            local mine = S.cat.rows[i]
            if mine.id ~= row.id or mine.itemId ~= row.itemid or mine.qty ~= row.quantity or mine.signed ~= (row.signature ~= '') then
                return false, 'row ' .. i .. ' differs'
            end
        end

        return true, #rows
    end

    -- the requests the addon sent after wire position `from`
    local function opsSince(h, from)
        local out = {}
        for i = from + 1, #h.wire do
            out[#out + 1] = string.match(h.wire[i], '^%d+ %w+ (%a+)')
        end

        return table.concat(out, ' ')
    end

    -- ...without the regular look at the server ("info" every ten seconds while the window is open), which may fall
    -- anywhere in a longer wait: what a transfer itself made the addon send
    local function ownOps(h, from)
        return (string.gsub(opsSince(h, from), ' info', ''))
    end

    it('(1.2) the addon reads 450 stacks in three requests and keeps the list right across its own transfers', function()
        local V     = dofile(ADDON .. '/view.lua')
        local p     = spawn()
        local accid = XiTroveTest.accid(p)
        assert(XiTroveInfo(p).ok, 'fixture: the trove')
        XiTroveTest.setCapacity(accid, 2000)
        for i = 1, 449 do
            XiTroveTest.insertTroveRow(accid, (i % 2 == 0) and item.WIND_CRYSTAL or item.FIRE_CRYSTAL, 1 + i % 11, '', 0)
        end

        XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 3, 'Tester', 0) -- a signed stack, the 450th

        local h = harness(p)
        h.client.set_catalog(true)
        h.settle()
        local S = h.state()
        local ok, why = sameAsDb(S, accid)
        assert(S.cat.loaded and not S.cat.loading and ok, 'the whole trove: ' .. tostring(why))
        assert(opsSince(h, 0) == 'info rows rows rows', 'three requests for 450 stacks: ' .. opsSince(h, 0))
        assert(S.cat.rows[450].signed == true and S.cat.rows[449].signed == false, 'the signed stack is marked, its neighbour is not')
        for _, body in ipairs(h.wire) do
            assert(#body <= P.MAX_LINE, 'a request longer than the limit')
        end

        -- the totals a player sees (stacks of one item shown as one line) are the database's
        local function totals()
            local stacks = {}
            for _, row in ipairs(h.state().cat.rows) do
                stacks[#stacks + 1] = { key = 't' .. row.id, id = row.itemId, name = 'item' .. row.itemId, qty = row.qty, cat = 'crystal',
                                        plain = not (row.signed or row.extra or row.unknown or row.corrupt or row.fresh), order = row.id }
            end

            local sum = {}
            for _, e in ipairs((V.build(stacks, { group = true, sort = 'name' }))) do
                if e.kind == 'group' then
                    sum[e.id] = (sum[e.id] or 0) + e.qty
                end
            end

            local db = {}
            for _, row in ipairs(XiTroveTest.troveRows(accid)) do
                if row.signature == '' then
                    db[row.itemid] = (db[row.itemid] or 0) + row.quantity
                end
            end

            return sum[item.FIRE_CRYSTAL] == db[item.FIRE_CRYSTAL] and sum[item.WIND_CRYSTAL] == db[item.WIND_CRYSTAL]
        end

        assert(totals(), 'the grouped totals after reading')

        -- a part of a stack far down the list, then the rest of it: two requests each, nothing read again
        local far  = S.cat.rows[430]
        local had  = far.qty
        local mark = #h.wire
        local rev  = S.cat.rev
        assert(had >= 2, 'fixture: a stack of at least two')
        assert(withdraw(h, far, 1) == true, 'withdraw 1: ' .. tostring(h.client.blocked()))
        h.settle()
        S = h.state()
        ok, why = sameAsDb(S, accid)
        assert(S.pending == nil and S.status.level == 'ok' and ownOps(h, mark) == 'item take', 'a partial withdrawal: ' .. opsSince(h, mark))
        assert(S.cat.loaded and ok and S.cat.rev == rev + 1 and S.info.used == 450 and totals(), 'the list after it: ' .. tostring(why))

        mark = #h.wire
        assert(withdraw(h, S.cat.rows[430]) == true, 'withdraw the rest')
        h.settle()
        S = h.state()
        ok, why = sameAsDb(S, accid)
        assert(ownOps(h, mark) == 'item take' and S.cat.loaded and ok and #S.cat.rows == 449 and S.info.used == 449 and totals(),
            'a whole stack: ' .. opsSince(h, mark) .. ' ' .. tostring(why))

        -- a plain stack stored: the new row is the one the database has
        mark = #h.wire
        assert(deposit(h, slotOf(p, far.itemId)) == true, 'deposit: ' .. tostring(h.client.blocked()))
        h.settle()
        S = h.state()
        ok, why = sameAsDb(S, accid)
        assert(ownOps(h, mark) == 'inv put' and S.cat.loaded and ok and #S.cat.rows == 450 and S.info.used == 450 and totals(),
            'a deposit: ' .. opsSince(h, mark) .. ' ' .. tostring(why))
        assert(XiTroveInfo(p).used == 450 and XiTroveInfo(p).rev == S.cat.rev, 'the server agrees on slots and revision')

        -- a signed stack stored: it has data of its own, so the trove is read again - and is right
        p:addItem({ id = item.SILVER_SHEET, quantity = 4, signature = 'Tester' })
        mark = #h.wire
        assert(deposit(h, slotOf(p, item.SILVER_SHEET)) == true, 'deposit a signed stack: ' .. tostring(h.state().status.text))
        h.settle()
        S = h.state()
        ok, why = sameAsDb(S, accid)
        assert(string.find(opsSince(h, mark), 'put info rows rows rows', 1, true) and S.cat.loaded and ok, 'a signed deposit: ' .. opsSince(h, mark))
        assert(S.cat.rows[#S.cat.rows].signed == true, 'the signed mark of the new row')

        -- the trove is changed from elsewhere (here: a request that did not come from this addon instance, as another
        -- character of the account would make it): the addon's next own transfer does not fit the revision it knows,
        -- so it reads everything again
        local other = S.cat.rows[5]
        local lines = {}
        X.handle(p, string.format('2 elsew take %s elsewhere-1 %d %d %d', XiTroveTest.scope(p:getID()), other.id, other.itemId, other.qty), function(l)
            lines[#lines + 1] = l
        end)
        assert(string.find(lines[1] or '', '|ok|take|', 1, true), 'fixture: the transfer from elsewhere: ' .. tostring(lines[1]))
        mark = #h.wire
        assert(withdraw(h, S.cat.rows[20], 1) == true, 'withdraw after a change from elsewhere')
        h.settle()
        S = h.state()
        ok, why = sameAsDb(S, accid)
        assert(string.find(opsSince(h, mark), 'take info rows rows rows', 1, true) and S.cat.loaded and ok, 'changed elsewhere: ' .. opsSince(h, mark))

        -- ...and a change from elsewhere with no transfer of its own: the regular look at the server notices it
        other = S.cat.rows[6]
        X.handle(p, string.format('2 elsew take %s elsewhere-2 %d %d %d', XiTroveTest.scope(p:getID()), other.id, other.itemId, other.qty), function() end)
        mark = #h.wire
        h.run(12)
        h.settle()
        S = h.state()
        ok, why = sameAsDb(S, accid)
        assert(string.find(opsSince(h, mark), 'info rows rows rows', 1, true) and S.cat.loaded and ok, 'noticed by the regular look: ' .. opsSince(h, mark))
    end)

    it('(1.2) an adapter without "rows" (an older server): the addon reads page by page, transfers work as before', function()
        local p     = spawn()
        local accid = XiTroveTest.accid(p)
        assert(XiTroveInfo(p).ok, 'fixture: the trove')
        for i = 1, 45 do
            XiTroveTest.insertTroveRow(accid, (i % 2 == 0) and item.WIND_CRYSTAL or item.FIRE_CRYSTAL, 1 + i % 11, '', 0)
        end

        local rows = X.ops.rows
        X.ops.rows = nil
        local ok, failure = pcall(function()
            local h = harness(p)
            h.client.set_catalog(true)
            h.settle()
            local S = h.state()
            local same, why = sameAsDb(S, accid)
            assert(S.cat.loaded and same and S.noBulk == true, 'page by page: ' .. tostring(why))
            assert(opsSince(h, 0) == 'info rows page page page', 'tried once: ' .. opsSince(h, 0))
            local mark = #h.wire
            assert(withdraw(h, S.cat.rows[44], 1) == true, 'withdraw')
            h.settle()
            S = h.state()
            same, why = sameAsDb(S, accid)
            assert(ownOps(h, mark) == 'item take' and S.cat.loaded and same, 'kept after a transfer, also with an older server: ' .. opsSince(h, mark))
        end)
        X.ops.rows = rows
        assert(ok, failure)
    end)

    it('(1.2) a restored world (another epoch) while the addon holds a list: nothing of the old world is kept or sent', function()
        local p     = spawn()
        local accid = XiTroveTest.accid(p)
        assert(XiTroveInfo(p).ok, 'fixture: the trove')
        for _ = 1, 30 do
            XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 12, '', 0)
        end

        local h = harness(p)
        h.client.set_catalog(true)
        h.settle()
        local before = h.state().scope
        assert(#h.state().cat.rows == 30, 'fixture: the list')
        local epoch = XiTroveTest.epoch()
        XiTroveTest.setEpoch(epoch.a % 2147483646 + 1, epoch.b)
        local okTest, failure = pcall(function()
            -- Refresh in the "new" world: the reading carries the old scope and is refused; the addon asks who the
            -- server is and reads the trove under the new scope
            local mark = #h.wire
            h.client.refresh()
            h.settle()
            local S = h.state()
            local same, why = sameAsDb(S, accid)
            assert(S.scope ~= before and S.cat.loaded and same, 'the list of the new timeline: ' .. tostring(why) .. ' / ' .. opsSince(h, mark))
        end)
        XiTroveTest.setEpoch(epoch.a, epoch.b)
        assert(okTest, failure)
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- (Responsiveness) plain stacks moved without asking first, against the real backend: the fingerprint the addon
    -- works out must be the one the C++ module computes for the item it holds, or nothing moves
    ---------------------------------------------------------------------------------------------------------------
    it('(responsiveness) plain stacks: a direct deposit and a direct withdrawal, whole and in part, with the real server', function()
        local p     = spawn()
        local accid = XiTroveTest.accid(p)
        assert(XiTroveInfo(p).ok, 'fixture: the trove')
        for i = 1, 30 do
            XiTroveTest.insertTroveRow(accid, (i % 2 == 0) and item.WIND_CRYSTAL or item.FIRE_CRYSTAL, 1 + i % 11, '', 0)
        end

        p:addItem(item.WIND_CRYSTAL, 12)
        local h = harness(p, nil, nil, { direct = true })
        h.client.set_catalog(true)
        h.settle()
        local S = h.state()
        assert(S.cat.loaded and #S.cat.rows == 30, 'fixture: the list')

        -- a whole plain stack: selected, pressed at once - one request, and the server took the addon's fingerprint
        local slot = slotOf(p, item.WIND_CRYSTAL)
        local mem  = XiTroveTest.memoryItem(p, slot)
        assert(mem.extra == string.rep('0', 48), 'fixture: the server holds a plain stack')
        local mark = #h.wire
        h.client.select_inventory(slot)
        S = h.state()
        assert(S.sel.direct == true and #h.wire == mark, 'selecting a plain stack sent something')
        assert(P.fingerprint(item.WIND_CRYSTAL, 12, '', mem.extra) == XiTroveInvSlot(p, slot).fp, 'the addon\'s fingerprint is not the server\'s for this stack')
        assert(h.client.deposit() == true, 'the direct deposit: ' .. tostring(h.client.blocked()))
        h.settle()
        S = h.state()
        local ok, why = sameAsDb(S, accid)
        assert(S.pending == nil and S.status.level == 'ok' and ownOps(h, mark) == 'put', 'a direct deposit: ' .. opsSince(h, mark) .. ' / ' .. S.status.text)
        assert(p:getItemCount(item.WIND_CRYSTAL) == 0 and #XiTroveTest.troveRows(accid) == 31 and ok and S.cat.loaded, 'the stack is in the trove: ' .. tostring(why))
        local log = XiTroveTest.logRows(accid)
        assert(#log == 1 and log[1].op == 'put' and log[1].quantity == 12, 'one transfer in the server\'s log')

        -- a part of a plain stack
        p:addItem(item.FIRE_CRYSTAL, 12)
        slot = slotOf(p, item.FIRE_CRYSTAL)
        mark = #h.wire
        h.client.select_inventory(slot)
        h.client.set_quantity(5)
        assert(h.client.can_split() == true and h.client.deposit() == true, 'a part of a plain stack')
        h.settle()
        S = h.state()
        ok, why = sameAsDb(S, accid)
        assert(ownOps(h, mark) == 'put' and p:getItemCount(item.FIRE_CRYSTAL) == 7 and ok, 'five of twelve: ' .. opsSince(h, mark) .. ' ' .. tostring(why))

        -- a plain row: withdrawn in part and whole, each with one request
        local row = S.cat.rows[#S.cat.rows]
        mark = #h.wire
        h.client.select_row(row)
        assert(h.state().sel.direct == true and #h.wire == mark, 'selecting a plain row sent something')
        h.client.set_quantity(2)
        assert(h.client.withdraw() == true, 'a direct withdrawal: ' .. tostring(h.client.blocked()))
        h.settle()
        S = h.state()
        ok, why = sameAsDb(S, accid)
        assert(ownOps(h, mark) == 'take' and S.status.level == 'ok' and p:getItemCount(item.FIRE_CRYSTAL) == 9 and ok, 'two of five: ' .. opsSince(h, mark))
        mark = #h.wire
        h.client.select_row(S.cat.rows[#S.cat.rows])
        assert(h.client.withdraw() == true, 'the rest')
        h.settle()
        S = h.state()
        ok, why = sameAsDb(S, accid)
        assert(ownOps(h, mark) == 'take' and p:getItemCount(item.FIRE_CRYSTAL) == 12 and #XiTroveTest.troveRows(accid) == 31 and ok, 'the rest: ' .. tostring(why))

        -- pressed twice: one transfer
        slot = slotOf(p, item.FIRE_CRYSTAL)
        local before, had = #XiTroveTest.logRows(accid), p:getItemCount(item.FIRE_CRYSTAL)
        local inSlot      = XiTroveTest.memoryItem(p, slot).qty
        h.client.select_inventory(slot)
        assert(h.client.deposit() == true and h.client.deposit() == false, 'the second press')
        h.settle()
        assert(#XiTroveTest.logRows(accid) == before + 1 and p:getItemCount(item.FIRE_CRYSTAL) == had - inSlot, 'one transfer for two presses')
    end)

    it('(responsiveness) what the game shows differs from what the server holds: the direct deposit is refused, nothing moves', function()
        local p     = spawn()
        local accid = XiTroveTest.accid(p)
        assert(XiTroveInfo(p).ok, 'fixture: the trove')
        p:addItem(item.WIND_CRYSTAL, 12)
        local h = harness(p, nil, nil, { direct = true })
        h.client.set_catalog(true)
        h.settle()
        local slot = slotOf(p, item.WIND_CRYSTAL)

        -- the game client still shows twelve, the server has seven: the fingerprint of twelve is not the server's
        h.frozen = { [slot] = { id = item.WIND_CRYSTAL, count = 12, extra = string.rep('0', 48), flags = 0 } }
        p:delItem(item.WIND_CRYSTAL, 5)
        assert(XiTroveTest.memoryItem(p, slot).qty == 7, 'fixture: seven on the server')
        h.client.select_inventory(slot)
        assert(h.state().sel.direct == true and h.client.deposit() == true, 'the press is taken')
        h.settle()
        local S = h.state()
        assert(S.pending == nil and S.status.level == 'bad' and S.status.text == P.message('stale'), 'refused: ' .. S.status.text)
        assert(p:getItemCount(item.WIND_CRYSTAL) == 7 and #XiTroveTest.troveRows(accid) == 0 and #XiTroveTest.logRows(accid) == 0, 'something moved')

        -- the game has caught up: the stack is asked about first now (it was refused once), and stored
        h.frozen = nil
        local mark = #h.wire
        h.client.select_inventory(slot)
        assert(h.state().sel.direct == nil, 'tried directly again after a refusal')
        h.settle()
        assert(h.client.deposit() == true, 'the validated deposit: ' .. tostring(h.state().status.text))
        h.settle()
        assert(string.find(opsSince(h, mark), 'inv put', 1, true) == 1 and p:getItemCount(item.WIND_CRYSTAL) == 0 and #XiTroveTest.troveRows(accid) == 1,
            'stored through the validated path: ' .. opsSince(h, mark))
    end)

    it('(responsiveness) stacks that are not plain keep the validated path; an item the server does not store is refused after the press', function()
        local p     = spawn()
        local accid = XiTroveTest.accid(p)
        assert(XiTroveInfo(p).ok, 'fixture: the trove')
        local h = harness(p, nil, nil, { direct = true })
        h.client.set_catalog(true)
        h.settle()

        -- a signed stack: how the server holds it decides how the game shows it
        p:addItem({ id = item.SILVER_SHEET, quantity = 4, signature = 'Tester' })
        local slot = slotOf(p, item.SILVER_SHEET)
        local mem  = XiTroveTest.memoryItem(p, slot)
        local mark = #h.wire
        h.client.select_inventory(slot)
        if mem.extra ~= string.rep('0', 48) then
            -- the signature is part of the item's own data: the game client sees it, the stack is not taken for plain
            assert(h.state().sel.direct == nil, 'a signed stack was taken for plain')
            -- pressed at once: remembered, carried out after the server's answer, once
            assert(h.client.deposit() == false and h.state().armed ~= nil, 'the press is remembered')
            h.settle()
            assert(string.find(opsSince(h, mark), 'inv put', 1, true) == 1, 'asked first: ' .. opsSince(h, mark))
        else
            -- the game client cannot see the signature: the direct deposit is refused by the fingerprint, then validated
            assert(h.client.deposit() == true, 'the direct attempt')
            h.settle()
            assert(h.state().status.text == P.message('stale') and #XiTroveTest.troveRows(accid) == 0, 'the signed stack went through unseen')
            h.client.select_inventory(slot)
            h.settle()
            assert(h.client.deposit() == true, 'the validated deposit')
            h.settle()
        end

        local rows = XiTroveTest.troveRows(accid)
        assert(#rows == 1 and rows[1].signature == 'Tester' and rows[1].quantity == 4 and p:getItemCount(item.SILVER_SHEET) == 0, 'the signed stack is stored as it was')

        -- ...and it is a marked row: asked about before it is taken out; a press at once is remembered
        local S = h.state()
        assert(S.cat.loaded and S.cat.rows[1].signed == true, 'fixture: the signed row in the list')
        mark = #h.wire
        h.client.select_row(S.cat.rows[1])
        assert(h.state().sel.direct == nil and h.client.withdraw() == false and h.state().armed ~= nil, 'a marked row: the press is remembered')
        h.settle()
        assert(string.find(opsSince(h, mark), 'item take', 1, true) == 1 and p:getItemCount(item.SILVER_SHEET) == 4, 'asked, then withdrawn: ' .. opsSince(h, mark))

        -- an item the server does not store (letting go of it runs a script), plain to look at: the server refuses the
        -- deposit; that is said after the press, and nothing moves
        p:addItem(item.HOURGLASS)
        slot = slotOf(p, item.HOURGLASS)
        if XiTroveTest.memoryItem(p, slot).extra == string.rep('0', 48) then
            mark = #h.wire
            h.client.select_inventory(slot)
            assert(h.state().sel.direct == true and h.client.deposit() == true, 'the press is taken')
            h.settle()
            S = h.state()
            assert(S.pending == nil and S.status.level == 'bad' and S.status.text == P.message('script') and ownOps(h, mark) == 'put', 'refused: ' .. S.status.text)
            assert(p:getItemCount(item.HOURGLASS) == 1 and #XiTroveTest.troveRows(accid) == 0, 'the refused item moved')
            local verdict, text = h.client.check_deposit()
            assert(verdict == 'refused' and text == P.message('script'), 'the button rests with the reason')
            -- selected again: refused at once, nothing is sent
            mark = #h.wire
            h.client.select_inventory(slot)
            h.run(3)
            assert(#h.wire == mark and h.client.check_deposit() == 'refused' and h.client.deposit() == false, 'asked or sent again for a refused item')
        else
            error('fixture: the refused item is not plain to look at - this part of the test did not run')
        end
    end)

    ---------------------------------------------------------------------------------------------------------------
    -- (Merge Stacks) the addon's button, question and request against the real adapter, C++ module and database
    ---------------------------------------------------------------------------------------------------------------
    it('(merge) the addon merges through the real server: the estimate, the yes, the server\'s result, the list read again', function()
        local p     = spawn()
        local accid = XiTroveTest.accid(p)
        assert(XiTroveInfo(p).ok, 'fixture: the trove')
        -- two stacks to join (2 and 8), three more of another item (5, 5, 5), a signed one and a full one
        XiTroveTest.insertTroveRow(accid, item.WIND_CRYSTAL, 2, '', 0)
        XiTroveTest.insertTroveRow(accid, item.WIND_CRYSTAL, 8, '', 0)
        XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 5, '', 0)
        XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 5, '', 0)
        XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 5, '', 0)
        XiTroveTest.insertTroveRow(accid, item.WIND_CRYSTAL, 3, 'Tester', 0)
        XiTroveTest.insertTroveRow(accid, item.FIRE_CRYSTAL, 12, '', 0)

        local h = harness(p, nil, nil, { direct = true })
        h.stacks = { [item.WIND_CRYSTAL] = 12, [item.FIRE_CRYSTAL] = 12 }
        h.client.set_catalog(true)
        h.settle()
        local S = h.state()
        assert(S.cat.loaded and #S.cat.rows == 7, 'fixture: the list')

        local verdict, _, est = h.client.check_merge()
        assert(verdict == 'ok' and est.stacks == 5 and est.into == 3 and est.freed == 2, 'the estimate: ' .. tostring(verdict) .. ' ' .. tostring(est and est.freed))
        local mark = #h.wire
        assert(h.client.merge() == true and #h.wire == mark, 'the button alone sent something')
        assert(h.client.confirm_merge() == true, 'the yes: ' .. tostring(h.client.blocked()))
        assert(h.note() ~= nil and h.note().op == 'merge', 'the request is recorded before it is sent')
        h.settle()
        S = h.state()
        local ok, why = sameAsDb(S, accid)
        assert(S.pending == nil and h.note() == nil and S.status.level == 'ok' and S.status.text == 'Merged: 2 slots freed, 5 stacks now.', 'the result: ' .. S.status.text)
        assert(string.find(opsSince(h, mark), 'merge info rows', 1, true) == 1 and h.sent('merge') == 1, 'one request, then the trove read again: ' .. opsSince(h, mark))
        assert(ok and S.cat.loaded and #S.cat.rows == 5 and S.info.used == 5, 'the list is the database\'s: ' .. tostring(why))

        -- the database: sums kept, the merge recorded once with its four changed stacks
        local sum = {}
        for _, row in ipairs(XiTroveTest.troveRows(accid)) do
            sum[row.itemid] = (sum[row.itemid] or 0) + row.quantity
        end

        assert(sum[item.WIND_CRYSTAL] == 13 and sum[item.FIRE_CRYSTAL] == 27, 'the quantities')
        local log = XiTroveTest.logRows(accid)
        -- (five stacks changed: 2 -> 10 and 8 -> gone; 5 -> 12, 5 -> 3 and 5 -> gone)
        assert(#log == 1 and log[1].op == 'merge' and log[1].gen == 0 and #XiTroveTest.mergeRows(accid) == 5, 'the server\'s record of the merge: ' .. #XiTroveTest.mergeRows(accid))

        -- nothing more to join: the button rests; a withdrawal of the joined stack works directly
        assert(h.client.check_merge() == 'none' and h.client.merge() == false, 'nothing more to join')
        local joined
        for _, row in ipairs(S.cat.rows) do
            if row.itemId == item.WIND_CRYSTAL and not row.signed then
                joined = row
            end
        end

        assert(joined and joined.qty == 10, 'two and eight are ten')
        mark = #h.wire
        h.client.select_row(joined)
        assert(h.client.withdraw() == true, 'withdraw the joined stack')
        h.settle()
        assert(ownOps(h, mark) == 'take' and p:getItemCount(item.WIND_CRYSTAL) == 10, 'the joined stack, taken out: ' .. opsSince(h, mark))
    end)

    it('(merge) an answer that is lost: the addon asks about the request and learns the merge was carried out, once', function()
        local p     = spawn()
        local accid = XiTroveTest.accid(p)
        assert(XiTroveInfo(p).ok, 'fixture: the trove')
        XiTroveTest.insertTroveRow(accid, item.WIND_CRYSTAL, 2, '', 0)
        XiTroveTest.insertTroveRow(accid, item.WIND_CRYSTAL, 8, '', 0)
        local h = harness(p, nil, nil, { direct = true })
        h.client.set_catalog(true)
        h.settle()
        local lost = false
        h.mangle = function(body, lines)
            if not lost and string.match(body, ' merge ') then
                lost = true
                return {}
            end

            return lines
        end
        assert(h.client.merge() == true and h.client.confirm_merge() == true, 'the merge')
        h.settle()
        local S = h.state()
        local ok, why = sameAsDb(S, accid)
        assert(lost and S.pending == nil and h.note() == nil, 'settled')
        assert(S.status.text == 'Merged: 1 slot freed, 1 stacks now. (confirmed by the server)', 'the result, learned from the status answer: ' .. S.status.text)
        assert(h.sent('merge') == 1 and h.sent('stat') >= 1 and #XiTroveTest.logRows(accid) == 1 and #XiTroveTest.troveRows(accid) == 1 and ok, 'one merge: ' .. tostring(why))
    end)

    it('(merge) a server that cannot merge: an older adapter, an older C++ module, a database without the table', function()
        for _, case in ipairs({ 'adapter', 'module', 'table' }) do
            local p     = spawn()
            local accid = XiTroveTest.accid(p)
            assert(XiTroveInfo(p).ok, 'fixture: the trove')
            XiTroveTest.insertTroveRow(accid, item.WIND_CRYSTAL, 2, '', 0)
            XiTroveTest.insertTroveRow(accid, item.WIND_CRYSTAL, 8, '', 0)
            local opMerge, fnMerge = X.ops.merge, rawget(_G, 'XiTroveMerge')
            if case == 'adapter' then
                X.ops.merge = nil
            elseif case == 'module' then
                rawset(_G, 'XiTroveMerge', nil)
            else
                XiTroveTest.setMergeAvailable(false)
            end

            local okCase, failure = pcall(function()
                local h = harness(p, nil, nil, { direct = true })
                h.client.set_catalog(true)
                h.settle()
                assert(h.client.check_merge() == 'ok', case .. ': offered until the server says it cannot')
                assert(h.client.merge() == true and h.client.confirm_merge() == true, case .. ': the request')
                h.settle()
                local S = h.state()
                assert(S.pending == nil and h.note() == nil and S.status.level == 'bad' and S.mergeOff ~= nil, case .. ': ' .. S.status.text)
                assert(h.client.check_merge() == 'off' and h.client.merge() == false and h.sent('merge') == 1, case .. ': offered again')
                assert(#XiTroveTest.troveRows(accid) == 2 and #XiTroveTest.logRows(accid) == 0, case .. ': something changed')
                -- everything else works as before
                local mark = #h.wire
                h.client.select_row(S.cat.rows[1])
                assert(h.client.withdraw() == true, case .. ': a withdrawal')
                h.settle()
                assert(ownOps(h, mark) == 'take' and p:getItemCount(item.WIND_CRYSTAL) == 2, case .. ': the withdrawal: ' .. opsSince(h, mark))
            end)
            X.ops.merge = opMerge
            rawset(_G, 'XiTroveMerge', fnMerge)
            XiTroveTest.setMergeAvailable(nil)
            assert(okCase, failure)
        end
    end)
end)
