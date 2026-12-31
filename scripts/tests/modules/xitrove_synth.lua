-----------------------------------
-- XITrove: crafting straight out of storage (XiTroveRecipe, XiTroveStock, XiTroveSynth and the requests rec, have and
-- synth), against the real C++ module, the real adapter and the real (disposable) database.
-- XiTroveTest exists only in the xi_test binary.
-----------------------------------
local X = require('modules/custom/lua/xitrove')
local Y = require('modules/custom/lua/xitrove_synth')

local item =
{
    LIGHTNING_CRYSTAL = 4100,
    PLASMA_CRYSTAL    = 4242,  -- its HQ crystal
    EARTH_CRYSTAL     = 4099,
    WIND_CRYSTAL      = 4098,
    MOKO_GRASS        = 833,
    GRASS_THREAD      = 817,
    BRASS_INGOT       = 650,
    BRONZE_CAP        = 12448,
    BRASS_CAP         = 12449,
    BRASS_CAP_HQ      = 12528,
    YAGUDO_NECKLACE   = 498,
    BRONZE_DAGGER     = 16448,
}

local recipe =
{
    THREAD    = 30006, -- 2 moko grass -> 1 grass thread, Clothcraft 3, lightning
    BRASS_CAP = 20018, -- brass ingot + bronze cap -> brass cap (HQ: another item), Goldsmithing 10, earth
    UNTHREAD  = 30002, -- desynthesis: yagudo necklace -> 3 / 6 / 9 / 12 grass thread, Clothcraft 1, wind
    CAGE      = 518,   -- a Rare result
    WITH_KEY  = 3,     -- needs key item 1986
}

local CLOTH, GOLD = 52, 51 -- xi.skill

local counter = 0
local function newReqId()
    counter = counter + 1
    return string.format('y%05d%04d', os.time() % 100000, counter)
end

describe('Module: xitrove crafting out of storage', function()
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

    -- outcome: 0 broke, 1 normal, 2-4 high quality; lost: which ingredients a break takes
    local function synth(p, id, put, outcome, lost, reqid)
        return XiTroveSynth(p, scopeOf(p), reqid or newReqId(), id, put, outcome, lost or 0)
    end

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

    local function bag(p)
        local out = {}
        for _, row in ipairs(XiTroveTest.inventoryRows(p:getID())) do
            if row.itemId ~= 65535 and row.slot > 0 then
                out[#out + 1] = row.itemId .. '=' .. row.quantity
            end
        end

        return table.concat(out, ' ')
    end

    local function state(p, accid)
        return craft(accid) .. ' / ' .. craft(accid, true) .. ' | ' .. trove(accid) .. ' | ' .. bag(p) .. ' | rev ' .. XiTroveTest.accountRow(accid)[1].rev ..
            ' | log ' .. #XiTroveTest.logRows(accid) .. ' | merge ' .. #XiTroveTest.mergeRows(accid)
    end

    local function used(r)
        local out = {}
        for _, u in ipairs(r.used or {}) do
            out[#out + 1] = u.from .. u.itemId .. 'x' .. u.qty
        end

        table.sort(out)
        return table.concat(out, ' ')
    end

    local function fillInventory(p)
        while p:getFreeSlotsCount() > 0 do
            p:addItem(item.BRONZE_DAGGER)
        end
    end

    local function ask(p, op, rest)
        local raw = {}
        X.handle(p, '2 tsyn ' .. op .. (rest and (' ' .. rest) or ''), function(l) raw[#raw + 1] = l end)
        local rows = {}
        for i = 1, #raw - 1 do
            assert(#raw[i] <= 140, 'a line that is too long: ' .. #raw[i])
            rows[i] = string.match(raw[i], '^[^|]*|[^|]*|[^|]*|(.*)$')
        end

        return rows
    end

    -- the same with every roll of the dice giving `value`
    local function rigged(value, fn)
        local real = math.random
        math.random = function() return value end
        local ok, r = pcall(fn)
        math.random = real
        assert(ok, r)
        return r
    end

    local function ready(p)
        p:setLocalVar(Y.NEXT_VAR, 0)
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
            XiTroveTest.cleanAccount(XiTroveTest.accid(p))
        end

        XiTroveTest.setCraftAvailable(nil)
        XiTroveTest.reset()
    end)

    it('Craftzilla can pull a plain Trove stack alongside Craft storage', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 1)
        XiTroveTest.insertTroveRow(accid, item.MOKO_GRASS, 3, '', 0)
        local stock = xi.craftzilla.troveOf(p)
        assert(stock and stock[item.MOKO_GRASS], 'expected both material sources')
        local ok, why = xi.craftzilla.troveTake(p, { { item.MOKO_GRASS, 2 } }, stock)
        assert(ok, tostring(why))
        assert(craft(accid) == '' and trove(accid) == '833=2', state(p, accid))
        assert(p:getItemCount(item.MOKO_GRASS) == 2, 'both withdrawals reached inventory')
    end)

    it('materials out of Craft, the result into Craft: one log row, one revision, the inventory untouched', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 10)
        XiTroveTest.setCraftRow(accid, item.LIGHTNING_CRYSTAL, 3)
        local inv, rev = bag(p), XiTroveTest.accountRow(accid)[1].rev
        local r = synth(p, recipe.THREAD, 1, 1)
        assert(r.ok and r.replay == false, 'made: ' .. tostring(r.code))
        assert(r.out == 'nq' and r.item == item.GRASS_THREAD and r.qty == 1 and r.at == 'c', 'the answer')
        assert(used(r) == 'c4100x1 c833x2', used(r))
        assert(craft(accid) == '817=1 833=8 4100=2' and trove(accid) == '' and bag(p) == inv, state(p, accid))
        local log = XiTroveTest.logRows(accid)
        assert(#log == 1 and log[1].op == 'synth' and log[1].itemid == item.GRASS_THREAD and log[1].quantity == 1, 'the log')
        assert(string.find(log[1].params, 'recipe=30006|put=1', 1, true), log[1].params)
        assert(XiTroveTest.accountRow(accid)[1].rev == rev + 1, 'one revision')
        assert(not XiTroveTest.halted(), 'halted')
    end)

    it('Craft first, then the trove (smallest stack first), then the inventory; the record of the trove rows', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 1)
        XiTroveTest.insertTroveRow(accid, item.LIGHTNING_CRYSTAL, 5, '', 0)
        XiTroveTest.insertTroveRow(accid, item.LIGHTNING_CRYSTAL, 2, '', 0)
        p:addItem(item.MOKO_GRASS, 3)
        local r = synth(p, recipe.THREAD, 1, 1)
        assert(r.ok, tostring(r.code))
        assert(used(r) == 'c833x1 i833x1 t4100x1', used(r))
        assert(craft(accid) == '817=1' and trove(accid) == '4100=5 4100=1', state(p, accid))
        assert(p:getItemCount(item.MOKO_GRASS) == 2 and string.find(bag(p), '833=2', 1, true), 'memory and database: ' .. bag(p))
        local merge = XiTroveTest.mergeRows(accid)
        assert(#merge == 1 and merge[1].qty_before == 2 and merge[1].qty_after == 1, 'the record')
    end)

    it('the result to the inventory: a new slot, then onto the same stack; a full inventory is refused whatever the roll', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 20)
        XiTroveTest.setCraftRow(accid, item.LIGHTNING_CRYSTAL, 9)
        local free = p:getFreeSlotsCount()
        assert(synth(p, recipe.THREAD, 0, 1).at == 'i', 'into the inventory')
        assert(synth(p, recipe.THREAD, 0, 1).ok and p:getItemCount(item.GRASS_THREAD) == 2 and p:getFreeSlotsCount() == free - 1, 'onto the same stack')
        assert(string.find(bag(p), '817=2', 1, true), bag(p))

        fillInventory(p)
        local before = state(p, accid)
        for outcome = 0, 4 do
            assert(synth(p, recipe.THREAD, 0, outcome).code == 'invfull', 'outcome ' .. outcome)
        end

        assert(state(p, accid) == before, 'something changed')
        assert(synth(p, recipe.THREAD, 1, 1).ok, 'into storage it still goes')
    end)

    it('a break: the crystal and the lost ingredients go, the rest stays', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 4)
        XiTroveTest.setCraftRow(accid, item.LIGHTNING_CRYSTAL, 4)
        local r = synth(p, recipe.THREAD, 1, 0, 0)
        assert(r.ok and r.out == 'fail' and r.item == 0 and r.at == '-' and tostring(r.lost) == '-', 'nothing lost')
        assert(craft(accid) == '833=4 4100=3', craft(accid))
        r = synth(p, recipe.THREAD, 1, 0, 2)
        assert(r.ok and tostring(r.lost) == '833' and craft(accid) == '833=3 4100=2', 'one lost: ' .. craft(accid))
        r = synth(p, recipe.THREAD, 1, 0, 3)
        assert(r.ok and r.lost == '833.833' and craft(accid) == '833=1 4100=1', 'both lost: ' .. craft(accid))
        assert(synth(p, recipe.THREAD, 1, 0, 0).code == 'materials' and craft(accid) == '833=1 4100=1', 'everything must be there, also for a break')
    end)

    it('the HQ crystal only when no other is at hand', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 6)
        XiTroveTest.setCraftRow(accid, item.PLASMA_CRYSTAL, 2)
        p:addItem(item.LIGHTNING_CRYSTAL, 1)
        assert(used(synth(p, recipe.THREAD, 1, 1)) == 'c833x2 i4100x1', 'the normal one first')
        assert(used(synth(p, recipe.THREAD, 1, 1)) == 'c4242x1 c833x2', 'then the HQ one')
    end)

    it('equipment out of the trove: a plain one is used, a signed one never; the result goes to the trove', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.BRASS_INGOT, 5)
        XiTroveTest.setCraftRow(accid, item.EARTH_CRYSTAL, 5)
        XiTroveTest.insertTroveRow(accid, item.BRONZE_CAP, 1, 'Tester', 0)
        assert(synth(p, recipe.BRASS_CAP, 1, 1).code == 'materials', 'only a signed cap')
        XiTroveTest.insertTroveRow(accid, item.BRONZE_CAP, 1, '', 0)
        local r = synth(p, recipe.BRASS_CAP, 1, 2)
        assert(r.ok and r.at == 't' and r.item == item.BRASS_CAP_HQ, 'high quality: ' .. tostring(r.code))
        assert(trove(accid) == '12448=1 12528=1', trove(accid))
        local rows = XiTroveTest.troveRows(accid)
        assert(rows[1].signature == 'Tester', 'the signed one stayed')
        assert(XiTroveStock(p).ok, 'stock')
    end)

    it('a cap that is worn, or signed in the inventory, is never used', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.BRASS_INGOT, 5)
        XiTroveTest.setCraftRow(accid, item.EARTH_CRYSTAL, 5)
        p:addItem(item.BRONZE_CAP)
        p:equipItem(item.BRONZE_CAP)
        assert(p:getEquipID(xi.slot.HEAD) == item.BRONZE_CAP, 'fixture: worn')
        assert(synth(p, recipe.BRASS_CAP, 1, 1).code == 'materials', 'worn')
        p:unequipItem(xi.slot.HEAD)
        XiTroveTest.setMemorySignature(p, p:findItem(item.BRONZE_CAP):getSlotID(), 'Tester')
        assert(synth(p, recipe.BRASS_CAP, 1, 1).code == 'materials', 'signed')
    end)

    it('a full trove refuses what would need a slot, whatever the roll, and still takes materials into Craft', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.BRASS_INGOT, 5)
        XiTroveTest.setCraftRow(accid, item.EARTH_CRYSTAL, 5)
        XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 5)
        XiTroveTest.setCraftRow(accid, item.LIGHTNING_CRYSTAL, 5)
        p:addItem(item.BRONZE_CAP)
        XiTroveTest.setCapacity(accid, 1)
        XiTroveTest.insertTroveRow(accid, item.BRONZE_DAGGER, 1, '', 0)
        local before = state(p, accid)
        for outcome = 0, 4 do
            assert(synth(p, recipe.BRASS_CAP, 1, outcome).code == 'full', 'outcome ' .. outcome)
        end

        assert(state(p, accid) == before and p:getItemCount(item.BRONZE_CAP) == 1, 'something changed')
        assert(synth(p, recipe.THREAD, 1, 1).ok, 'a material')
        assert(not XiTroveTest.halted(), 'halted')
    end)

    it('the same request twice makes one, whatever the second roll says; other words under its id are refused', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 10)
        XiTroveTest.setCraftRow(accid, item.LIGHTNING_CRYSTAL, 10)
        local id = newReqId()
        assert(synth(p, recipe.THREAD, 1, 1, 0, id).ok, 'made')
        local before = state(p, accid)
        local again  = synth(p, recipe.THREAD, 1, 0, 3, id)
        assert(again.ok and again.replay == true and again.out == 'nq' and again.item == item.GRASS_THREAD, 'what it did the first time')
        assert(synth(p, recipe.THREAD, 0, 1, 0, id).code == 'reqid', 'other words')
        assert(XiTroveSynth(p, 'ffffffffffffffff', newReqId(), recipe.THREAD, 1, 1, 0).code == 'epoch', 'another world')
        assert(synth(p, 65000, 1, 1).code == 'norecipe', 'no such recipe')
        assert(state(p, accid) == before, 'something changed')
    end)

    it('a failure at any step leaves everything as it was', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.BRASS_INGOT, 1)
        XiTroveTest.insertTroveRow(accid, item.EARTH_CRYSTAL, 4, '', 0)
        p:addItem(item.BRONZE_CAP)
        p:addItem(item.MOKO_GRASS, 2)
        XiTroveTest.setCraftRow(accid, item.LIGHTNING_CRYSTAL, 1)
        local before, hits = state(p, accid), 0
        for step = 1, 8 do
            for _, run in ipairs({
                function() return synth(p, recipe.BRASS_CAP, 1, 1) end,
                function() return synth(p, recipe.BRASS_CAP, 0, 2) end,
                function() return synth(p, recipe.THREAD, 1, 0, 3) end,
            }) do
                XiTroveTest.setFault('throw', step)
                local r = run()
                XiTroveTest.clearFault()
                assert(not r.ok, 'step ' .. step .. ' was not reached')
                assert(state(p, accid) == before, 'step ' .. step .. ': ' .. before .. ' -> ' .. state(p, accid))
                assert(p:getItemCount(item.BRONZE_CAP) == 1 and p:getItemCount(item.MOKO_GRASS) == 2, 'memory, step ' .. step)
                hits = hits + 1
            end
        end

        assert(hits == 24 and not XiTroveTest.halted(), 'every step')
        assert(synth(p, recipe.BRASS_CAP, 0, 1).ok, 'and then it works')
        assert(p:getItemCount(item.BRASS_CAP) == 1 and p:getItemCount(item.BRONZE_CAP) == 0 and craft(accid) == '4100=1' and trove(accid) == '4099=3', state(p, accid))
        assert(string.find(bag(p), '12449=1', 1, true) and not string.find(bag(p), '12448', 1, true), 'the database: ' .. bag(p))
    end)

    it('a Rare result: refused to the inventory while one is carried', function()
        local p, accid = spawn()
        for _, id in ipairs({ 649, 721, 728, 2771, item.EARTH_CRYSTAL }) do
            XiTroveTest.insertTroveRow(accid, id, 2, '', 0)
        end

        p:addItem(372)
        assert(p:getItemCount(372) == 1, 'fixture: the cage')
        local before = state(p, accid)
        for outcome = 0, 2 do
            assert(synth(p, recipe.CAGE, 0, outcome).code == 'rare', 'outcome ' .. outcome)
        end

        assert(state(p, accid) == before, 'something changed')
    end)

    it('a hardcore character crafts out of its own storage only', function()
        local iron, accid = spawn(1)
        XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 10)
        XiTroveTest.setCraftRow(accid, item.LIGHTNING_CRYSTAL, 10)
        assert(synth(iron, recipe.THREAD, 1, 1).code == 'materials', 'the account\'s are not its own')
        iron:addItem(item.MOKO_GRASS, 2)
        iron:addItem(item.LIGHTNING_CRYSTAL, 1)
        assert(synth(iron, recipe.THREAD, 1, 1).ok, 'its own')
        assert(craft(accid, true) == '817=1' and craft(accid) == '833=10 4100=10', state(iron, accid))
    end)

    it('without the craft storage table nothing is offered', function()
        local p = spawn()
        XiTroveTest.setCraftAvailable(false)
        assert(XiTroveRecipe(p, recipe.THREAD).code == 'nocraft' and XiTroveStock(p).code == 'nocraft' and synth(p, recipe.THREAD, 1, 1).code == 'nocraft', 'nocraft')
        assert(string.find(ask(p, 'rec')[1], '^err|nocraft'), 'rec')
    end)

    it('rec and have: the world, the skills and the stock', function()
        local p, accid = spawn()
        p:setSkillLevel(CLOTH, 45)
        local rows = ask(p, 'rec')
        assert(#rows == 3 and string.find(rows[1], '^rec|[%d%.]+|[%d%.]+|[01]|%d+|0%d*|30|0$'), tostring(rows[1]))
        assert(string.find(rows[2], '^rsk|0,0,0,45,0,0,0,0|%d+,%d+,'), tostring(rows[2]))
        assert(string.find(rows[3], '^rgr|0,0,0,0,0,0,0,0|00000000|0,0,0,0,0,0,0,0|0$'), tostring(rows[3]))

        local none = ask(p, 'have', scopeOf(p) .. ' 0')[1]
        assert(none == 'hp|0|' .. XiTroveTest.accountRow(accid)[1].rev .. '|0', tostring(none))
        XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 100)
        XiTroveTest.insertTroveRow(accid, item.MOKO_GRASS, 7, '', 0)
        XiTroveTest.insertTroveRow(accid, item.BRONZE_CAP, 1, '', 0)
        XiTroveTest.insertTroveRow(accid, item.BRONZE_CAP, 1, 'Tester', 0)
        XiTroveTest.insertTroveRow(accid, item.YAGUDO_NECKLACE, 2, '', 0)
        rows = ask(p, 'have', scopeOf(p) .. ' 0')
        assert(#rows == 2 and rows[1] == 'hv|du,0,2|n5,2s,7|9ls,0,1', tostring(rows[1]))
        assert(string.find(rows[2], '^hp|3|%d+|0$'), tostring(rows[2]))
        assert(string.find(ask(p, 'have', 'ffffffffffffffff 0')[1], '^err|epoch'), 'another world')
        assert(string.find(ask(p, 'have')[1], '^err|badreq'), 'without its scope')
    end)

    it('have: hundreds of kinds come in several lines, each one whole', function()
        local p, accid = spawn()
        local n, seen = 0, 0
        for id = 500, 20000 do
            if GetItemByID(id) ~= nil and (id < 3000 or id > 4000) then
                XiTroveTest.setCraftRow(accid, id, 4000000000)
            end
        end

        for _, row in ipairs(XiTroveStock(p).rows) do
            n = n + 1
            assert(row.craft == 4000000000, 'the number')
        end

        assert(n > 1000, 'fixture: ' .. n)
        local after, pages, all = 0, 0, {}
        repeat
            local rows = ask(p, 'have', scopeOf(p) .. ' ' .. after)
            pages = pages + 1
            assert(#rows <= 41, 'lines in one answer: ' .. #rows)
            for _, line in ipairs(rows) do
                all[#all + 1] = line
            end

            after = tonumber(string.match(rows[#rows - 1], '|(%w+),%w+,%w+$'), 36)
        until string.sub(rows[#rows], -2) == '|0'

        assert(pages > 1, 'more than one answer')
        for _, line in ipairs(all) do
            if string.sub(line, 1, 3) == 'hv|' then
                for part in string.gmatch(string.sub(line, 4), '[^|]+') do
                    assert(string.find(part, '^%w+,1u5yt1c,0$') or string.find(part, '^%w+,%w+,0$'), part)
                    seen = seen + 1
                end
            end
        end

        assert(seen == n, seen .. ' of ' .. n)
    end)

    it('the recipe list of the addon says what the server knows', function()
        local dir = os.getenv('XITROVE_ADDON_DIR') or ''
        local ok, list = pcall(dofile, dir .. '/recipelist.lua')
        assert(ok, 'recipelist.lua: ' .. tostring(list))
        local Recipes = dofile(dir .. '/recipes.lua')
        Recipes.init(list)
        local p = spawn()
        local n, uses = 0, {}
        for _, mine in ipairs((Recipes.load())) do
            local r = XiTroveRecipe(p, mine.id)
            n = n + 1
            assert(r.ok and r.desynth == mine.desynth and r.keyItem == mine.key and r.crystal == mine.crystal, 'recipe ' .. mine.id .. ': ' .. table.concat({ tostring(r.ok), tostring(r.code), tostring(r.desynth), tostring(r.keyItem), tostring(r.crystal) }, ' '))
            assert(table.concat(r.ingredients, ',') == table.concat(mine.parts, ','), 'the ingredients of ' .. mine.id)
            assert(table.concat(r.results, ',') == table.concat(mine.results, ',') and table.concat(r.counts, ',') == table.concat(mine.amounts, ','), 'the results of ' .. mine.id)
            local levels = { 0, 0, 0, 0, 0, 0, 0, 0 }
            for _, e in ipairs(mine.skills) do
                levels[e[1] + 1] = e[2]
            end

            assert(table.concat(r.levels, ',') == table.concat(levels, ','), 'the levels of ' .. mine.id)
            uses[mine.tag] = r.enabled
        end

        local count = 0
        for id = 1, 100000 do
            count = count + (XiTroveRecipe(p, id).ok and 1 or 0)
        end

        assert(n == count and n > 4000, n .. ' recipes in the addon, ' .. count .. ' on the server')
        local tags = string.match(ask(p, 'rec')[1], '^rec|[^|]+|[^|]+|[^|]+|[^|]+|(%d+)|')
        for tag, enabled in pairs(uses) do
            assert((string.find(tags, tostring(tag), 1, true) ~= nil) == enabled, 'content tag ' .. tag .. ' in ' .. tags)
        end
    end)

    it('synth through the adapter: made, the skill rises, the wait starts, and the same request again makes nothing', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 10)
        XiTroveTest.setCraftRow(accid, item.LIGHTNING_CRYSTAL, 10)
        local id    = newReqId()
        local words = string.format('%s %s %d 1', scopeOf(p), id, recipe.THREAD)
        local rows  = rigged(0, function() return ask(p, 'synth', words) end)
        assert(string.find(rows[1], '^syn|' .. id .. '|30006|nq|817|1|c|%d+|0|%d+$'), tostring(rows[1]))
        assert(rows[2] == 'syu|c833x2,c4100x1', tostring(rows[2]))
        assert(string.find(rows[3], '^syk|3:%d+$'), tostring(rows[3]))
        assert(p:getCharSkillLevel(CLOTH) > 0 and string.find(rows[4], '^rsk|0,0,0,' .. p:getCharSkillLevel(CLOTH) .. ',0'), tostring(rows[4]))
        assert(p:getLocalVar('[CZ]next') > os.time() + 20, 'the wait is Craftzilla\'s too')

        local level, before = p:getCharSkillLevel(CLOTH), state(p, accid)
        rows = rigged(0, function() return ask(p, 'synth', words) end)
        assert(string.find(rows[1], '^syn|' .. id .. '|30006|nq|817|1|c|%d+|1|%d+$') and #rows == 2, 'the answer again: ' .. table.concat(rows, ' / '))
        assert(p:getCharSkillLevel(CLOTH) == level and state(p, accid) == before, 'nothing happened twice')

        rows = ask(p, 'synth', string.format('%s %s %d 1', scopeOf(p), newReqId(), recipe.THREAD))
        assert(string.find(rows[1], '^err|wait'), 'too soon: ' .. tostring(rows[1]))
        assert(state(p, accid) == before, 'nothing happened')
    end)

    it('synth through the adapter: a break, with what was lost', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 10)
        XiTroveTest.setCraftRow(accid, item.LIGHTNING_CRYSTAL, 10)
        local n    = 0
        local real = math.random
        math.random = function() n = n + 1; return n == 1 and 0.999 or 0 end -- (breaks, then loses both)
        local ok, rows = pcall(ask, p, 'synth', string.format('%s %s %d 1', scopeOf(p), newReqId(), recipe.THREAD))
        math.random = real
        assert(ok, rows)
        assert(string.find(rows[1], '|fail|0|0|-|', 1, true) and rows[2] == 'syl|833,833', table.concat(rows, ' / '))
        assert(craft(accid) == '833=8 4100=9', craft(accid))
    end)

    it('synth through the adapter: what it refuses, with nothing changed', function()
        local p, accid = spawn()
        local function go(id, put)
            local rows = ask(p, 'synth', string.format('%s %s %d %s', scopeOf(p), newReqId(), id, put or '1'))
            return string.match(rows[1], '^err|(%a+)') or rows[1]
        end

        local before = state(p, accid)
        assert(go(recipe.THREAD) == 'materials', go(recipe.THREAD))
        assert(go(65000) == 'norecipe', go(65000))
        assert(go(recipe.WITH_KEY) == 'key' or go(recipe.WITH_KEY) == 'content', go(recipe.WITH_KEY))
        assert(go(recipe.THREAD, '2') == 'badreq', 'put 2')
        local high = nil
        for id = 30000, 39999 do
            local r = XiTroveRecipe(p, id)
            if high == nil and r.ok and r.enabled and not r.desynth and r.keyItem == 0 and r.levels[4] > 20 then
                high = id
            end
        end

        assert(high ~= nil and go(high) == 'skill', 'far above the skill: ' .. tostring(high))
        assert(p:getLocalVar(Y.NEXT_VAR) == 0, 'a refusal starts no wait')
        assert(state(p, accid) == before, 'something changed')
    end)

    it('desynthesis: its own numbers, and a craft through the adapter', function()
        local p, accid = spawn()
        assert(Y.desynthRate(0) == 40 and Y.desynthRate(1) == 40 and Y.desynthRate(3) == 30 and Y.desynthRate(7) == 10, 'the success rate')
        assert(math.abs(Y.desynthRate(8) - 20 / 3) < 0.001 and Y.desynthHq({ hq = 1 }) == 60 and Y.desynthHq({ hq = 3 }) == 80, 'far above, and high quality')

        XiTroveTest.insertTroveRow(accid, item.YAGUDO_NECKLACE, 3, '', 0)
        XiTroveTest.setCraftRow(accid, item.WIND_CRYSTAL, 3)
        local function go()
            return ask(p, 'synth', string.format('%s %s %d 1', scopeOf(p), newReqId(), recipe.UNTHREAD))
        end

        local rows = rigged(0.3, go) -- (under 40: whole; under 60: high quality; under 50, then not under 33.3... -> HQ3 needs 0.333)
        assert(string.find(rows[1], '|hq3|817|12|c|', 1, true), tostring(rows[1]))
        ready(p)
        rows = rigged(0.39, go)
        assert(string.find(rows[1], '|hq2|817|9|c|', 1, true), tostring(rows[1]))
        ready(p)
        rows = rigged(0.41, go)
        assert(string.find(rows[1], '|fail|', 1, true), tostring(rows[1]))
        assert(craft(accid) == '817=21' and (trove(accid) == '498=1' or trove(accid) == ''), state(p, accid))
    end)

    it('in a fight: allowed while only storage is touched', function()
        local p, accid = spawn()
        XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 10)
        XiTroveTest.setCraftRow(accid, item.LIGHTNING_CRYSTAL, 10)
        p:setAnimation(xi.animation.SIT)
        local toBag = synth(p, recipe.THREAD, 0, 1)
        assert(toBag.ok == false and (toBag.code == 'state' or toBag.code == 'combat'), 'to the inventory: ' .. tostring(toBag.code))
        assert(synth(p, recipe.THREAD, 1, 1).ok, 'all in storage')
        p:setAnimation(xi.animation.NONE)
    end)
end)
