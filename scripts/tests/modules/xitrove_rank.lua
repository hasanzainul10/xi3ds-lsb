-----------------------------------
-- XITrove: the trove and squad bag sizes by nation rank (2026-12-16, owner: "more room, unlocked by rank ups in the
-- city missions"; "starting over in another city must not take trove room away"). Against the real C++ module and the
-- real (disposable) database. The sizes follow the highest rank the ACCOUNT ever reached (warehouse_account
-- .rank_reached): the trove 1000 + 200 per rank, a bag 100 + 40 per rank, never below the configured 1000 / 150.
-----------------------------------
describe('Module: xitrove sizes by nation rank', function()
    local players = {}

    local function spawn()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        players[#players + 1] = p
        return p, XiTroveTest.accid(p)
    end

    before_each(function()
        XiTroveTest.reset()
        XiTroveTest.setEnabled(true)
        XiTroveTest.coopGuestTable(false)
        players = {}
    end)

    after_each(function()
        for _, p in ipairs(players) do
            XiTroveTest.cleanMates(p:getID())
            XiTroveTest.cleanAccount(XiTroveTest.accid(p))
        end

        XiTroveTest.reset()
    end)

    it('switched off (as after reset): the configured sizes, whatever the rank', function()
        local p = spawn()
        p:setRank(7)
        local info = XiTroveInfo(p)
        assert(info.ok and info.capacity == 1000, 'trove: ' .. tostring(info.code) .. ' ' .. tostring(info.capacity))
        local mate = XiTroveTest.makeMate(p:getID(), 1)
        assert(mate and mate > 0, 'fixture: a squad mate')
        local bag = XiTroveBagInfo(p, mate)
        assert(bag.ok and bag.capacity == 150, 'bag: ' .. tostring(bag.code) .. ' ' .. tostring(bag.capacity))
    end)

    it('on: rank 1 is 1200 / 150, each rank adds 200 / 40, rank 10 is 3000 / 500', function()
        XiTroveTest.setRankCapacity(true)
        local p, accid = spawn()
        p:setRank(1)
        assert(XiTroveInfo(p).capacity == 1200, 'rank 1: ' .. tostring(XiTroveInfo(p).capacity))
        local mate = XiTroveTest.makeMate(p:getID(), 1)
        assert(XiTroveBagInfo(p, mate).capacity == 150, 'bag at rank 1 (never below the configured 150): ' .. tostring(XiTroveBagInfo(p, mate).capacity))
        p:setRank(2)
        assert(XiTroveInfo(p).capacity == 1400 and XiTroveBagInfo(p, mate).capacity == 180, 'rank 2')
        p:setRank(6)
        assert(XiTroveInfo(p).capacity == 2200 and XiTroveBagInfo(p, mate).capacity == 340, 'rank 6')
        p:setRank(10)
        assert(XiTroveInfo(p).capacity == 3000 and XiTroveBagInfo(p, mate).capacity == 500, 'rank 10: ' .. tostring(XiTroveInfo(p).capacity) .. ' / ' .. tostring(XiTroveBagInfo(p, mate).capacity))
        assert(XiTroveTest.rankReached(accid) == 10, 'kept: ' .. tostring(XiTroveTest.rankReached(accid)))
    end)

    it('a nation change keeps the room: the old nation\'s rank still counts', function()
        XiTroveTest.setRankCapacity(true)
        local p = spawn()
        p:setNation(xi.nation.WINDURST)
        p:setRank(10)
        assert(XiTroveInfo(p).capacity == 3000, 'Windurst rank 10')
        p:setNation(xi.nation.BASTOK)
        assert(p:getRank(xi.nation.BASTOK) <= 1 and XiTroveInfo(p).capacity == 3000, 'now in Bastok: ' .. tostring(XiTroveInfo(p).capacity))
    end)

    it('a character started over (its ranks back to 1): the account keeps what it reached', function()
        XiTroveTest.setRankCapacity(true)
        local p, accid = spawn()
        p:setRank(5)
        assert(XiTroveInfo(p).capacity == 2000 and XiTroveTest.rankReached(accid) == 5, 'rank 5')
        for _, nation in ipairs({ xi.nation.SANDORIA, xi.nation.BASTOK, xi.nation.WINDURST }) do
            p:setNation(nation)
            p:setRank(1)
        end

        assert(XiTroveInfo(p).capacity == 2000, 'every rank 1 again: still 2000, was ' .. tostring(XiTroveInfo(p).capacity))
        assert(XiTroveTest.rankReached(accid) == 5, 'never lowered: ' .. tostring(XiTroveTest.rankReached(accid)))
    end)

    it('an account\'s own size still wins', function()
        XiTroveTest.setRankCapacity(true)
        local p, accid = spawn()
        p:setRank(10)
        XiTroveTest.setCapacity(accid, 1)
        assert(XiTroveInfo(p).capacity == 1, 'own size: ' .. tostring(XiTroveInfo(p).capacity))
    end)

    it('a hardcore character\'s own trove follows its own rank only', function()
        XiTroveTest.setRankCapacity(true)
        local p, accid = spawn()
        p:setRank(8)
        assert(XiTroveInfo(p).capacity == 2600, 'the account trove at rank 8')
        local h = spawn()
        XiTroveTest.cleanAccount(XiTroveTest.accid(h))
        h:setCharVar('[HC]Mode', 1)
        h:setRank(2)
        local info = XiTroveInfo(h)
        assert(info.ok and info.capacity == 1400, 'hardcore at rank 2: ' .. tostring(info.code) .. ' ' .. tostring(info.capacity))
    end)
end)
