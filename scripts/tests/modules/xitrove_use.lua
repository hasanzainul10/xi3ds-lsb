-----------------------------------
-- XITrove: using an item straight from the trove, throwing stored things away, and crafting out of storage with the
-- bonuses of food, guild support and gear - against the real C++ module, the real adapter, the real item states and the
-- real (disposable) database. XiTroveTest exists only in the xi_test binary.
-----------------------------------
local X = require('modules/custom/lua/xitrove')
local Y = require('modules/custom/lua/xitrove_synth')

local item =
{
    HI_POTION     = 4116,  -- refuses at full HP
    REMEDY        = 4155,  -- stacks to 12, always usable, not Rare
    HI_RERAISER   = 4173,  -- Rare, always usable
    DAEDALUS_WING = 4202,  -- Rare and Exclusive
    WIND_CRYSTAL  = 4098,
    BRONZE_DAGGER = 16448,
    MOKO_GRASS    = 833,
    LIGHTNING_CRYSTAL = 4100,
}

local THREAD, CLOTH = 30006, 52 -- 2 moko grass -> grass thread, Clothcraft 3, lightning; xi.skill

local counter = 0
local function newReqId()
    counter = counter + 1
    return string.format('u%05d%04d', os.time() % 100000, counter)
end

describe('Module: xitrove use and discard', function()
    local players = {}

    local function spawn(zone)
        local p = xi.test.world:spawnPlayer({ zone = zone or xi.zone.WEST_RONFAURE })
        players[#players + 1] = p
        p:changeJob(xi.job.WAR)
        p:setLevel(75)
        p:setHP(p:getMaxHP())
        assert(XiTroveInfo(p).ok, 'fixture: the trove of a new character')
        return p, XiTroveTest.accid(p)
    end

    local function ask(p, op, rest)
        local raw = {}
        X.handle(p, '2 tuse ' .. op .. (rest and (' ' .. rest) or ''), function(l) raw[#raw + 1] = l end)
        local rows = {}
        for i = 1, #raw - 1 do
            assert(#raw[i] <= 140, 'a line that is too long: ' .. #raw[i])
            rows[i] = string.match(raw[i], '^[^|]*|[^|]*|[^|]*|(.*)$')
        end

        return rows
    end

    local function scopeOf(p)
        return XiTroveTest.scope(p:getID())
    end

    -- the stored row of an item, straight from the database
    local function rowOf(accid, itemId)
        for _, row in ipairs(XiTroveTest.troveRows(accid)) do
            if row.itemid == itemId then
                return row
            end
        end
    end

    local function qtyOf(accid, itemId)
        local n = 0
        for _, row in ipairs(XiTroveTest.troveRows(accid)) do
            n = n + (row.itemid == itemId and row.quantity or 0)
        end

        return n
    end

    -- -> the code ('ok' or the refusal), and whether the use began
    local function use(p, accid, itemId, id)
        local row = rowOf(accid, itemId)
        local rows = ask(p, 'use', string.format('%s %s %d %d', scopeOf(p), id or newReqId(), row and row.id or 1, itemId))
        local code = string.match(rows[1], '^err|([^|]*)')
        return code or 'ok', rows[2] == 'used|1', rows
    end

    local function toss(p, rowId, itemId, qty, id, craft)
        local rows = ask(p, 'toss', string.format('%s %s %d %d %d%s', scopeOf(p), id or newReqId(), rowId, itemId, qty, craft and ' 200' or ''))
        return string.match(rows[1], '^err|([^|]*)') or 'ok', rows
    end

    -- the item's cast time and animation pass
    local function finishUse(p)
        for _ = 1, 15 do
            xi.test.world:skipTime(1)
            if p:getCurrentAction() ~= xi.action.category.ITEM_USING then
                break
            end
        end

        xi.test.world:skipTime(3)
    end

    -- a rabbit that goes for the player and cannot die
    local function fight(p)
        local mob = p.entities:moveTo('Wild_Rabbit')
        mob:respawn()
        mob:setUnkillable(true)
        p.actions:engage(mob)
        xi.test.world:tickEntity(p)
        assert(XiTroveInfo(p).block == 'combat', 'fixture: not in combat: ' .. tostring(XiTroveInfo(p).block))
        return mob
    end

    local function peace(p, mob)
        p:disengage()
        DespawnMob(mob:getID())
        xi.test.world:tick()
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

        XiTroveTest.reset()
    end)

    describe('use', function()
        it('one of a stack leaves the trove and is used by the game itself', function()
            local p, accid = spawn()
            XiTroveTest.insertTroveRow(accid, item.HI_POTION, 1, '', 0)
            XiTroveTest.insertTroveRow(accid, item.REMEDY, 5, '', 0)
            p:setHP(100)
            local code, began = use(p, accid, item.HI_POTION)
            assert(code == 'ok' and began, 'use: ' .. code)
            assert(p:getCurrentAction() == xi.action.category.ITEM_USING, 'the item state')
            assert(use(p, accid, item.REMEDY) == 'busy', 'one at a time')
            finishUse(p)
            assert(p:getHP() >= 200 and not p:hasItem(item.HI_POTION) and qtyOf(accid, item.HI_POTION) == 0, 'healed and gone: ' .. p:getHP())

            code, began = use(p, accid, item.REMEDY)
            assert(code == 'ok' and began and qtyOf(accid, item.REMEDY) == 4, 'one of the stack: ' .. code)
            local log = XiTroveTest.logRows(accid)
            assert(#log == 2 and log[2].op == 'take' and string.find(log[2].params, '^use|'), 'logged as a use')
            assert(not XiTroveTest.halted(), 'halted')
        end)

        it('what the game would refuse never leaves the trove', function()
            local p, accid = spawn()
            XiTroveTest.insertTroveRow(accid, item.HI_POTION, 1, '', 0)
            XiTroveTest.insertTroveRow(accid, item.BRONZE_DAGGER, 1, '', 0)
            XiTroveTest.insertTroveRow(accid, item.HI_RERAISER, 1, '', 0)
            assert(use(p, accid, item.HI_POTION) == 'noeffect', 'full HP')
            assert(use(p, accid, item.BRONZE_DAGGER) == 'nouse', 'a weapon')
            p:addItem(item.HI_RERAISER)
            assert(use(p, accid, item.HI_RERAISER) == 'rare', 'a Rare item already carried')
            while p:getFreeSlotsCount() > 0 do
                p:addItem(item.BRONZE_DAGGER)
            end

            p:setHP(100)
            assert(use(p, accid, item.HI_POTION) == 'invfull', 'no room')
            assert(#XiTroveTest.troveRows(accid) == 3 and #XiTroveTest.logRows(accid) == 0, 'nothing moved')
        end)

        it('the same request again uses nothing more', function()
            local p, accid = spawn()
            XiTroveTest.insertTroveRow(accid, item.REMEDY, 5, '', 0)
            local row, id = rowOf(accid, item.REMEDY).id, newReqId()
            local words = string.format('%s %s %d %d', scopeOf(p), id, row, item.REMEDY)
            assert(ask(p, 'use', words)[2] == 'used|1', 'first')
            finishUse(p)
            local again = ask(p, 'use', words)
            assert(string.find(again[1], '^ok|use|') and string.find(again[1], '|1$') and again[2] == 'used|0', tostring(again[1]))
            assert(qtyOf(accid, item.REMEDY) == 4 and not p:hasItem(item.REMEDY), 'one went')
            assert(string.find(ask(p, 'stat', scopeOf(p) .. ' ' .. id)[1], '^stat|' .. id .. '|1|take|'), 'the status names the withdrawal')
        end)

        it('in a fight: use yes, everything else no', function()
            local p, accid = spawn()
            XiTroveTest.insertTroveRow(accid, item.REMEDY, 5, '', 0)
            fight(p)
            local row = rowOf(accid, item.REMEDY).id
            assert(string.find(ask(p, 'take', string.format('%s %s %d %d 1', scopeOf(p), newReqId(), row, item.REMEDY))[1], '^err|combat'), 'withdrawal')
            assert(toss(p, row, item.REMEDY, 1) == 'combat', 'discard')
            for n = 4, 3, -1 do
                local code, began = use(p, accid, item.REMEDY)
                assert(code == 'ok' and began and qtyOf(accid, item.REMEDY) == n, 'use in the fight: ' .. code)
                finishUse(p)
            end

            assert(not p:hasItem(item.REMEDY), 'both were used')
        end)

        it('a Rare item once per fight, whether it came from the trove or from the bags', function()
            for _, fromBag in ipairs({ false, true }) do
                local p, accid = spawn()
                XiTroveTest.insertTroveRow(accid, item.HI_RERAISER, 1, '', 0)
                XiTroveTest.insertTroveRow(accid, item.HI_RERAISER, 1, '', 0)
                if fromBag then
                    p:addItem(item.HI_RERAISER)
                end

                local mob = fight(p)
                if fromBag then
                    p.actions:useItem(p, p:findItem(item.HI_RERAISER):getSlotID())
                else
                    assert(use(p, accid, item.HI_RERAISER) == 'ok', 'the first')
                end

                finishUse(p)
                assert(not p:hasItem(item.HI_RERAISER) and p:hasStatusEffect(xi.effect.RERAISE), 'fixture: the first was not used')
                local left = qtyOf(accid, item.HI_RERAISER)
                assert(use(p, accid, item.HI_RERAISER) == 'rareused' and qtyOf(accid, item.HI_RERAISER) == left, 'the second')

                -- leaving the fight for a moment is not its end
                peace(p, mob)
                assert(XiTroveInfo(p).block ~= 'combat', 'fixture: still in combat')
                xi.test.world:skipTime(4)
                assert(use(p, accid, item.HI_RERAISER) == 'rareused', 'four seconds later')
                xi.test.world:skipTime(12)
                assert(use(p, accid, item.HI_RERAISER) == 'ok', 'after the fight')
                finishUse(p)
            end
        end)
    end)

    it('a Rare and Exclusive item: used from the trove, once per fight, and it can be discarded', function()
        local p, accid = spawn()
        for _ = 1, 3 do
            XiTroveTest.insertTroveRow(accid, item.DAEDALUS_WING, 1, '', 0)
        end

        fight(p)
        local code, began = use(p, accid, item.DAEDALUS_WING)
        assert(code == 'ok' and began, 'the first: ' .. code)
        finishUse(p)
        assert(use(p, accid, item.DAEDALUS_WING) == 'rareused' and qtyOf(accid, item.DAEDALUS_WING) == 2, 'the second')

        local other, otherAccid = spawn()
        XiTroveTest.insertTroveRow(otherAccid, item.DAEDALUS_WING, 1, '', 0)
        assert(toss(other, rowOf(otherAccid, item.DAEDALUS_WING).id, item.DAEDALUS_WING, 1) == 'ok', 'discarded')
    end)

    describe('discard', function()
        it('a part, then the rest; the inventory is untouched; the same request again throws nothing away', function()
            local p, accid = spawn()
            XiTroveTest.insertTroveRow(accid, item.WIND_CRYSTAL, 7, '', 0)
            local row, id, free = rowOf(accid, item.WIND_CRYSTAL).id, newReqId(), p:getFreeSlotsCount()
            local code, rows = toss(p, row, item.WIND_CRYSTAL, 3, id)
            assert(code == 'ok' and string.find(rows[1], string.format('^ok|toss|%s|%d|0|3|4|%%d+|0$', id, row)), tostring(rows[1]))
            code, rows = toss(p, row, item.WIND_CRYSTAL, 3, id)
            assert(code == 'ok' and string.find(rows[1], '|1$') and qtyOf(accid, item.WIND_CRYSTAL) == 4, 'replayed')
            assert(string.find(ask(p, 'stat', scopeOf(p) .. ' ' .. id)[1], '^stat|' .. id .. '|1|toss|' .. row .. '|0|3|4|'), 'the status')
            assert(toss(p, row, item.WIND_CRYSTAL, 5) == 'qty', 'more than there is')
            assert(toss(p, row, item.WIND_CRYSTAL, 4) == 'ok' and rowOf(accid, item.WIND_CRYSTAL) == nil, 'the rest')
            assert(toss(p, row, item.WIND_CRYSTAL, 1) == 'gone', 'gone')
            local log = XiTroveTest.logRows(accid)
            assert(#log == 2 and log[1].op == 'toss' and log[1].quantity == 3 and log[2].quantity == 4, 'the log')
            assert(p:getFreeSlotsCount() == free and not p:hasItem(item.WIND_CRYSTAL) and not XiTroveTest.halted(), 'the inventory')
        end)

        it('with a full inventory, and a Rare item one carries as well', function()
            local p, accid = spawn()
            XiTroveTest.insertTroveRow(accid, item.HI_RERAISER, 1, '', 0)
            p:addItem(item.HI_RERAISER)
            while p:getFreeSlotsCount() > 0 do
                p:addItem(item.BRONZE_DAGGER)
            end

            assert(toss(p, rowOf(accid, item.HI_RERAISER).id, item.HI_RERAISER, 1) == 'ok', 'thrown away')
            assert(#XiTroveTest.troveRows(accid) == 0 and p:hasItem(item.HI_RERAISER), 'the carried one stays')
        end)

        it('out of the craft storage: more than a stack at once', function()
            local p, accid = spawn()
            XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 100)
            assert(toss(p, item.MOKO_GRASS, item.MOKO_GRASS, 60, nil, true) == 'ok', 'sixty')
            local rows = XiTroveTest.craftRows(accid)
            assert(#rows == 1 and rows[1].quantity == 40, 'forty left')
        end)

        it('a failure inside the transaction throws nothing away', function()
            local p, accid = spawn()
            XiTroveTest.insertTroveRow(accid, item.WIND_CRYSTAL, 7, '', 0)
            XiTroveTest.setFault('throw', 6)
            local code = toss(p, rowOf(accid, item.WIND_CRYSTAL).id, item.WIND_CRYSTAL, 7)
            XiTroveTest.clearFault()
            assert(code ~= 'ok' and qtyOf(accid, item.WIND_CRYSTAL) == 7 and #XiTroveTest.logRows(accid) == 0, 'code ' .. code)
        end)
    end)

    describe('crafting bonuses', function()
        it('rec 2 names them; the old question keeps its old answer', function()
            local p = spawn()
            p:addMod(xi.mod.SYNTH_SUCCESS_RATE, 2)
            p:addMod(xi.mod.SYNTH_HQ_RATE, 15)
            p:addMod(xi.mod.SYNTH_SKILL_GAIN, 3)
            p:addMod(xi.mod.SYNTH_MATERIAL_LOSS, 5)
            p:addMod(xi.mod.SYNTH_MATERIAL_LOSS_THUNDER, 6)
            assert(#ask(p, 'rec') == 3, 'three lines as before')
            p:addStatusEffect(xi.effect.CLOTHCRAFT_IMAGERY, { power = 3, subPower = 10, duration = 60, origin = p })
            local rows = ask(p, 'rec', '2')
            assert(#rows == 4 and rows[4] == 'rbo|2|15|3|5|0,0,0,0,6,0,0,0|0,0,0,10,0,0,0,0', tostring(rows[4]))
            assert(string.find(rows[3], '^rgr|0,0,0,3,0,0,0,0|'), 'guild support raises the skill: ' .. rows[3])
        end)

        it('a break loses fewer materials: 50% less all, element and craft', function()
            local p, accid = spawn()
            p:setSkillLevel(CLOTH, 0)
            local real = math.random
            -- every roll of the dice: broken, then `roll` for each material
            local function lost(roll)
                XiTroveTest.setCraftRow(accid, item.MOKO_GRASS, 10)
                XiTroveTest.setCraftRow(accid, item.LIGHTNING_CRYSTAL, 10)
                p:setLocalVar(Y.NEXT_VAR, 0)
                local first = true
                math.random = function()
                    if first then
                        first = false
                        return 0.9999
                    end

                    return roll
                end

                local ok, rows = pcall(ask, p, 'synth', string.format('%s %s %d 1', scopeOf(p), newReqId(), THREAD))
                math.random = real
                assert(ok and string.find(rows[1], '|fail|'), tostring(rows[1]))
                for _, row in ipairs(XiTroveTest.craftRows(accid)) do
                    if row.itemid == item.MOKO_GRASS then
                        return 10 - row.quantity
                    end
                end
            end

            assert(lost(0.40) == 2, 'at 50%: lost')
            p:addMod(xi.mod.SYNTH_MATERIAL_LOSS_CLOTHCRAFT, 10)
            assert(lost(0.395) == 2 and lost(0.41) == 0, 'advanced support: 40%')
            p:addMod(xi.mod.SYNTH_MATERIAL_LOSS, 5)
            p:addMod(xi.mod.SYNTH_MATERIAL_LOSS_THUNDER, 5)
            assert(lost(0.295) == 2 and lost(0.31) == 0, 'all, element and craft together: 30%')
            p:addMod(xi.mod.SYNTH_MATERIAL_LOSS, 50)
            assert(lost(0.195) == 2 and lost(0.21) == 0, 'never below 20%')
            p:addMod(xi.mod.SYNTH_MATERIAL_LOSS_FIRE, 50)
            assert(lost(0.195) == 2, 'another element counts for nothing')
        end)
    end)
end)
