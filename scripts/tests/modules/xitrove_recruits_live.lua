-----------------------------------
-- XITrove: a CALLED recruit's own bags (2026-12-21), against the real C++ module and the real (disposable) database.
-- A called recruit is a bot player's character in the world. Its things live in memory, as the player's own do: a
-- transfer changes its rows and then its containers in memory. Here the "recruit" is a second test character in the
-- world whose account is made a bot player's (XiTroveTest.asRecruit), so zoneutils::GetChar finds it as for a bot.
-- (The offline recruit is xitrove_recruits.lua.)
-----------------------------------
local item =
{
    FIRE_CRYSTAL = 4096,  -- stacks to 12
    ECHO_DROPS   = 4151,  -- stacks to 12
    RARE_HAIRPIN = 12486, -- Emperor Hairpin: Rare, not Exclusive
    BRONZE_SWORD = 16535, -- does not stack: equipment goes to a Mog Wardrobe
}

local counter = 0
local function newReqId()
    counter = counter + 1
    return string.format('l%05d%04d', os.time() % 100000, counter)
end

describe('Module: xitrove a called recruit\'s own bags', function()
    local players, restore = {}, {}

    local function spawn()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        players[#players + 1] = p
        return p
    end

    local function owner()
        local p = spawn()
        assert(XiTroveInfo(p).ok, 'fixture: the trove of a new character')
        return p, XiTroveTest.accid(p)
    end

    -- a second character in the world, made a bot player's: a called recruit
    local function called()
        local b   = spawn()
        local had = XiTroveTest.asRecruit(b:getID())
        assert(had and had > 0, 'fixture: a called recruit')
        restore[#restore + 1] = { b:getID(), had }
        return b, b:getID()
    end

    local function scopeOf(p)
        return XiTroveTest.scope(p:getID())
    end

    local function put(p, bot, itemId, qty)
        local found = p:findItem(itemId)
        assert(found, 'fixture: item ' .. itemId .. ' is not in the inventory')
        local view = XiTroveInvSlot(p, found:getSlotID())
        assert(view.ok, 'fixture: the slot view')
        return XiTroveRecruitPut(p, bot, scopeOf(p), newReqId(), found:getSlotID(), itemId, qty or view.qty, view.fp)
    end

    -- its rows in the database, as 'loc:slot:item:qty' (gil and its own starting rows of other items left out)
    local function rowOf(bot, itemId)
        for _, row in ipairs(XiTroveTest.inventoryRows(bot)) do
            if row.itemId == itemId and row.slot ~= 0 then
                return row
            end
        end

        return nil
    end

    before_each(function()
        XiTroveTest.reset()
        XiTroveTest.setEnabled(true)
        XiTroveTest.coopGuestTable(false)
        players, restore = {}, {}
    end)

    after_each(function()
        XiTroveTest.clearFault()
        for _, r in ipairs(restore) do
            XiTroveTest.asRecruit(r[1], r[2])
        end

        for _, p in ipairs(players) do
            XiTroveTest.cleanMates(p:getID())
            XiTroveTest.cleanAccount(XiTroveTest.accid(p))
        end

        XiTroveTest.setBagsAvailable(nil)
        XiTroveTest.reset()
    end)

    it('is open while it is called: info says out, and transfers are allowed', function()
        local p = owner()
        local _, bot = called()
        local info = XiTroveRecruitInfo(p, bot)
        assert(info.ok and info.out == true and info.canTransfer == true and info.block == '',
            'info: ' .. tostring(info.code) .. ' block ' .. tostring(info.block))
    end)

    it('put: into its memory and its rows; a piece of equipment into a Mog Wardrobe', function()
        local p, accid = owner()
        local b, bot   = called()
        p:addItem(item.FIRE_CRYSTAL, 6)
        p:addItem(item.BRONZE_SWORD, 1)
        local a = put(p, bot, item.FIRE_CRYSTAL, 4)
        assert(a.ok and a.op == 'rput', 'crystals: ' .. tostring(a.code))
        assert(b:getItemCount(item.FIRE_CRYSTAL) == 4 and p:getItemCount(item.FIRE_CRYSTAL) == 2, 'crystals in memory: ' .. b:getItemCount(item.FIRE_CRYSTAL))
        local row = rowOf(bot, item.FIRE_CRYSTAL)
        assert(row and row.location == 0 and row.quantity == 4, 'crystals row')
        local inMemory = b:getStorageItem(0, row.slot, 255)
        assert(inMemory ~= nil and inMemory:getID() == item.FIRE_CRYSTAL and inMemory:getQuantity() == 4, 'memory and the row name the same slot')
        local s = put(p, bot, item.BRONZE_SWORD)
        assert(s.ok, 'sword: ' .. tostring(s.code))
        local srow = rowOf(bot, item.BRONZE_SWORD)
        assert(srow and srow.location == 8 and b:hasItem(item.BRONZE_SWORD, 8), 'the sword in Mog Wardrobe 1, row and memory')
        assert(XiTroveTest.logRows(accid)[#XiTroveTest.logRows(accid)].op == 'rput', 'the witness')
    end)

    it('take: part of a stack, then a piece it wears comes off and out', function()
        local p      = owner()
        local b, bot = called()
        p:addItem(item.ECHO_DROPS, 5)
        p:addItem(item.BRONZE_SWORD, 1)
        assert(put(p, bot, item.ECHO_DROPS, 5).ok and put(p, bot, item.BRONZE_SWORD).ok, 'fixture: its things')
        local drops = rowOf(bot, item.ECHO_DROPS)
        local t1    = XiTroveRecruitTake(p, bot, scopeOf(p), newReqId(), drops.location * 256 + drops.slot, item.ECHO_DROPS, 2)
        assert(t1.ok and t1.op == 'rtake', 'part: ' .. tostring(t1.code))
        assert(b:getItemCount(item.ECHO_DROPS) == 3 and p:getItemCount(item.ECHO_DROPS) == 2 and rowOf(bot, item.ECHO_DROPS).quantity == 3, 'part: counts')

        b:equipItem(item.BRONZE_SWORD, 8, xi.slot.MAIN)
        assert(b:getEquipID(xi.slot.MAIN) == item.BRONZE_SWORD, 'fixture: it wears the sword')
        local sword = rowOf(bot, item.BRONZE_SWORD)
        local t2    = XiTroveRecruitTake(p, bot, scopeOf(p), newReqId(), sword.location * 256 + sword.slot, item.BRONZE_SWORD, 1)
        assert(t2.ok, 'the worn sword: ' .. tostring(t2.code))
        assert(b:getEquipID(xi.slot.MAIN) == 0 and not b:hasItem(item.BRONZE_SWORD) and p:hasItem(item.BRONZE_SWORD), 'it still has the sword')
        assert(rowOf(bot, item.BRONZE_SWORD) == nil and #XiTroveTest.recruitEquipRows(bot) == 0, 'its rows still name the sword')
    end)

    it('move: from it to the trove and back', function()
        local p, accid = owner()
        local b, bot   = called()
        p:addItem(item.FIRE_CRYSTAL, 7)
        assert(put(p, bot, item.FIRE_CRYSTAL, 7).ok, 'fixture')
        local row = rowOf(bot, item.FIRE_CRYSTAL)
        local m1  = XiTroveRecruitMove(p, bot, scopeOf(p), newReqId(), 'out', 0, row.location * 256 + row.slot, item.FIRE_CRYSTAL, 7)
        assert(m1.ok and b:getItemCount(item.FIRE_CRYSTAL) == 0 and #XiTroveTest.troveRows(accid) == 1, 'recruit -> trove: ' .. tostring(m1.code))
        local trove = XiTroveTest.troveRows(accid)[1]
        local m2    = XiTroveRecruitMove(p, bot, scopeOf(p), newReqId(), 'in', 0, trove.id, item.FIRE_CRYSTAL, 7)
        assert(m2.ok and b:getItemCount(item.FIRE_CRYSTAL) == 7 and #XiTroveTest.troveRows(accid) == 0 and rowOf(bot, item.FIRE_CRYSTAL).quantity == 7,
            'trove -> recruit: ' .. tostring(m2.code))
    end)

    it('pass: straight to another called recruit; a piece it wears comes off first', function()
        local p, accid = owner()
        local a, from  = called()
        local b, to    = called()
        p:addItem(item.ECHO_DROPS, 5)
        p:addItem(item.BRONZE_SWORD, 1)
        assert(put(p, from, item.ECHO_DROPS, 5).ok and put(p, from, item.BRONZE_SWORD).ok, 'fixture: its things')
        a:equipItem(item.BRONZE_SWORD, 8, xi.slot.MAIN)
        assert(a:getEquipID(xi.slot.MAIN) == item.BRONZE_SWORD, 'fixture: it wears the sword')

        local drops = rowOf(from, item.ECHO_DROPS)
        local m1    = XiTroveRecruitMove(p, from, scopeOf(p), newReqId(), 'pass', to, drops.location * 256 + drops.slot, item.ECHO_DROPS, 2)
        assert(m1.ok, 'part of a stack: ' .. tostring(m1.code))
        assert(a:getItemCount(item.ECHO_DROPS) == 3 and b:getItemCount(item.ECHO_DROPS) == 2, 'part: memory')
        assert(rowOf(from, item.ECHO_DROPS).quantity == 3 and rowOf(to, item.ECHO_DROPS).quantity == 2, 'part: rows')

        local sword = rowOf(from, item.BRONZE_SWORD)
        local id    = newReqId()
        local row   = sword.location * 256 + sword.slot
        local m2    = XiTroveRecruitMove(p, from, scopeOf(p), id, 'pass', to, row, item.BRONZE_SWORD, 1)
        assert(m2.ok, 'the worn sword: ' .. tostring(m2.code))
        assert(a:getEquipID(xi.slot.MAIN) == 0 and not a:hasItem(item.BRONZE_SWORD) and rowOf(from, item.BRONZE_SWORD) == nil, 'the first still has the sword')
        assert(#XiTroveTest.recruitEquipRows(from) == 0, 'its equipment rows still name the sword')
        local there = rowOf(to, item.BRONZE_SWORD)
        assert(there and there.location == 8 and b:hasItem(item.BRONZE_SWORD, 8), 'the sword in the other one\'s Mog Wardrobe 1, row and memory')
        b:equipItem(item.BRONZE_SWORD, 8, xi.slot.MAIN)
        assert(b:getEquipID(xi.slot.MAIN) == item.BRONZE_SWORD, 'the other one can wear it')

        local again = XiTroveRecruitMove(p, from, scopeOf(p), id, 'pass', to, row, item.BRONZE_SWORD, 1)
        assert(again.ok and again.replay == true and b:getItemCount(item.BRONZE_SWORD) == 1, 'the same request again moves nothing: ' .. tostring(again.code))
        assert(#XiTroveTest.troveRows(accid) == 0 and p:getItemCount(item.BRONZE_SWORD) == 0, 'nothing went by the trove or the inventory')
    end)

    it('pass: refused with nothing moved: to itself, a Rare item the other holds, a failure half way', function()
        local p       = owner()
        local a, from = called()
        local b, to   = called()
        p:addItem(item.ECHO_DROPS, 4)
        assert(put(p, from, item.ECHO_DROPS, 4).ok, 'fixture')
        local drops = rowOf(from, item.ECHO_DROPS)
        local row   = drops.location * 256 + drops.slot
        assert(XiTroveRecruitMove(p, from, scopeOf(p), newReqId(), 'pass', from, row, item.ECHO_DROPS, 4).code == 'badreq', 'to itself')
        assert(XiTroveRecruitMove(p, from, scopeOf(p), newReqId(), 'pass', p:getID(), row, item.ECHO_DROPS, 4).code == 'norecruit', 'to the player')

        for step = 1, 8 do
            XiTroveTest.setFault('throw', step)
            local f = XiTroveRecruitMove(p, from, scopeOf(p), newReqId(), 'pass', to, row, item.ECHO_DROPS, 4)
            XiTroveTest.clearFault()
            assert(f.ok ~= true, 'fault ' .. step .. ' went through')
            assert(a:getItemCount(item.ECHO_DROPS) == 4 and b:getItemCount(item.ECHO_DROPS) == 0 and rowOf(to, item.ECHO_DROPS) == nil and
                rowOf(from, item.ECHO_DROPS).quantity == 4, 'fault ' .. step .. ': something moved')
        end

        -- a Rare piece the other one holds already: refused before the first takes it off
        a:setLevel(30) -- (the hairpin is a level 24 piece)
        a:addItem(item.RARE_HAIRPIN, 1)
        b:addItem(item.RARE_HAIRPIN, 1)
        local pin = rowOf(from, item.RARE_HAIRPIN)
        assert(pin and rowOf(to, item.RARE_HAIRPIN), 'fixture: both hold the hairpin')
        a:equipItem(item.RARE_HAIRPIN, pin.location, xi.slot.HEAD)
        assert(a:getEquipID(xi.slot.HEAD) == item.RARE_HAIRPIN, 'fixture: it wears the hairpin')
        local r = XiTroveRecruitMove(p, from, scopeOf(p), newReqId(), 'pass', to, pin.location * 256 + pin.slot, item.RARE_HAIRPIN, 1)
        assert(r.code == 'rare' and a:getEquipID(xi.slot.HEAD) == item.RARE_HAIRPIN and b:getItemCount(item.RARE_HAIRPIN) == 1, 'rare: ' .. tostring(r.code))
    end)

    it('pass: "Move to" another squad mate, asked as the add-on asks it (!trove bmove)', function()
        local X = require('modules/custom/lua/xitrove')
        local p      = owner()
        local a, from = called()
        local b, to   = called()
        p:addItem(item.ECHO_DROPS, 4)
        assert(put(p, from, item.ECHO_DROPS, 4).ok, 'fixture')
        local row = rowOf(from, item.ECHO_DROPS)
        local m4, m3 = XiTroveTest.makeMate(p:getID(), 4), XiTroveTest.makeMate(p:getID(), 3)
        assert(m4 and m3, 'fixture: two mates')

        local main    = xi.settings.main
        local saved   = { main.XITROVE_ENABLED, main.XITROVE_SQUAD_BAGS, xi.recruits }
        main.XITROVE_ENABLED, main.XITROVE_SQUAD_BAGS = true, true
        xi.recruits   = { bagOf = function(_, mateId) return (mateId == m4 and from) or (mateId == m3 and to) or nil end }
        local first, same = {}, {}
        local ok, why = pcall(function()
            local words = string.format('%d %d 4', row.location * 256 + row.slot, item.ECHO_DROPS)
            X.handle(p, string.format('2 tagaa bmove %s %s 4 4 %s', scopeOf(p), newReqId(), words), function(l) same[#same + 1] = l end)
            X.handle(p, string.format('2 tagab bmove %s %s 4 3 %s', scopeOf(p), newReqId(), words), function(l) first[#first + 1] = l end)
        end)
        main.XITROVE_ENABLED, main.XITROVE_SQUAD_BAGS, xi.recruits = saved[1], saved[2], saved[3]
        assert(ok, tostring(why))
        assert(string.find(same[1], 'err|badreq', 1, true), 'to the same mate: ' .. tostring(same[1]))
        assert(string.find(first[1], 'ok|bmove', 1, true), 'slot 4 -> slot 3: ' .. tostring(first[1]))
        assert(a:getItemCount(item.ECHO_DROPS) == 0 and b:getItemCount(item.ECHO_DROPS) == 4, 'it did not reach the mate in slot 3')
    end)

    it('pass: from a called recruit to one that is at home, and back', function()
        local p       = owner()
        local a, from = called()
        local home    = XiTroveTest.makeRecruit('Recruith')
        assert(home and home > 0, 'fixture: a recruit at home')
        local ok, why = pcall(function()
            p:addItem(item.BRONZE_SWORD, 1)
            assert(put(p, from, item.BRONZE_SWORD).ok, 'fixture')
            local row = rowOf(from, item.BRONZE_SWORD)
            local m1  = XiTroveRecruitMove(p, from, scopeOf(p), newReqId(), 'pass', home, row.location * 256 + row.slot, item.BRONZE_SWORD, 1)
            assert(m1.ok and not a:hasItem(item.BRONZE_SWORD) and rowOf(from, item.BRONZE_SWORD) == nil, 'called -> home: ' .. tostring(m1.code))
            local there = rowOf(home, item.BRONZE_SWORD)
            assert(there and there.quantity == 1, 'the row of the one at home')
            local m2 = XiTroveRecruitMove(p, home, scopeOf(p), newReqId(), 'pass', from, there.location * 256 + there.slot, item.BRONZE_SWORD, 1)
            assert(m2.ok and a:hasItem(item.BRONZE_SWORD, 8) and rowOf(home, item.BRONZE_SWORD) == nil, 'home -> called: ' .. tostring(m2.code))
        end)
        XiTroveTest.cleanRecruit(home)
        assert(ok, tostring(why))
    end)

    it('a stack it no longer holds as shown is refused, nothing moves', function()
        local p      = owner()
        local b, bot = called()
        p:addItem(item.ECHO_DROPS, 4)
        assert(put(p, bot, item.ECHO_DROPS, 4).ok, 'fixture')
        local row = rowOf(bot, item.ECHO_DROPS)
        b:delItem(item.ECHO_DROPS, 1) -- (it drank one: memory and its row change together, as the game does)
        local t = XiTroveRecruitTake(p, bot, scopeOf(p), newReqId(), row.location * 256 + row.slot, item.ECHO_DROPS, 4)
        assert(t.ok ~= true and (t.code == 'qty' or t.code == 'stale'), 'a stale take: ' .. tostring(t.code))
        assert(b:getItemCount(item.ECHO_DROPS) == 3 and p:getItemCount(item.ECHO_DROPS) == 0, 'something moved')
    end)
end)
