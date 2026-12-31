-----------------------------------
-- A personal rank, national standing and CP balance are separate purchase requirements.
-----------------------------------
local packetReader = require('scripts.tests.helpers.packet_reader')

describe('Conquest purchase denials', function()
    local player
    local place
    local messages = zones[xi.zone.SOUTHERN_SAN_DORIA].text.CONQUEST

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.SOUTHERN_SAN_DORIA })
        player:setNation(xi.nation.SANDORIA)
        player:setRank(10)
        place = 1
        stub('GetNationRank', function()
            return place
        end)
    end)

    local function selectItem(option)
        xi.conquest.overseerOnEventUpdate(player, 32762, option, xi.nation.SANDORIA)
    end

    local function confirm(option)
        player.packets:clear()
        xi.conquest.overseerOnEventFinish(player, 32762, option, xi.nation.SANDORIA, xi.conquest.guard.CITY)
    end

    it('reports unmet requirements at rank 10 when the nation is not first', function()
        place = 2
        player:addCP(1000)
        selectItem(32774)
        confirm(32774)
        assert(packetReader.saidMessage(player, messages + 60))
        assert(not packetReader.saidMessage(player, messages + 61))
        assert(not player:hasItem(xi.item.ROYAL_FOOTMANS_TUNIC))
        assert(player:getCP() == 1000)
    end)

    it('withdraws an old approval when the same selection is now refused', function()
        player:addCP(1000)
        selectItem(32774)
        assert(player:getLocalVar('boughtItemCP') == xi.item.ROYAL_FOOTMANS_TUNIC)
        place = 2
        selectItem(32774)
        assert(player:getLocalVar('boughtItemCP') == 0)
        confirm(32774)
        assert(not player:hasItem(xi.item.ROYAL_FOOTMANS_TUNIC))
        assert(player:getCP() == 1000)
    end)

    it('reports insufficient CP when a rank 10 player is one point short', function()
        player:addCP(999)
        selectItem(32768)
        confirm(32768)
        assert(packetReader.saidMessage(player, messages + 62))
        assert(not packetReader.saidMessage(player, messages + 61))
        assert(not player:hasItem(xi.item.ROYAL_ARCHERS_LONGBOW))
        assert(player:getCP() == 999)
    end)

    it('still reports a genuine personal rank failure', function()
        player:setRank(1)
        player:addCP(2000)
        selectItem(32784)
        confirm(32784)
        assert(packetReader.saidMessage(player, messages + 61))
        assert(not player:hasItem(xi.item.ROYAL_SPEARMANS_SPEAR))
        assert(player:getCP() == 2000)
    end)

    it('allows a qualifying purchase exactly once', function()
        player:addCP(2000)
        selectItem(32774)
        confirm(32774)
        assert(player:hasItem(xi.item.ROYAL_FOOTMANS_TUNIC))
        assert(player:getCP() == 1000)
        confirm(32774)
        assert(packetReader.saidMessage(player, messages + 60))
        assert(player:getCP() == 1000)
    end)

    it('checks the Royal Knights Breeches at a Jeuno guard with 80180 CP', function()
        player:gotoZone(xi.zone.PORT_JEUNO)
        player:addCP(80180)
        local text = zones[xi.zone.PORT_JEUNO].text.CONQUEST
        local function choose()
            player.packets:clear()
            xi.conquest.overseerOnEventUpdate(player, 32763, 32853, xi.nation.OTHER)
            xi.conquest.overseerOnEventFinish(player, 32763, 32853, xi.nation.OTHER, xi.conquest.guard.CITY)
        end

        place = 2
        choose()
        assert(packetReader.saidMessage(player, text + 60))
        assert(not packetReader.saidMessage(player, text + 61))
        assert(not player:hasItem(xi.item.ROYAL_KNIGHTS_BREECHES) and player:getCP() == 80180)
        place = 1
        choose()
        assert(player:hasItem(xi.item.ROYAL_KNIGHTS_BREECHES) and player:getCP() == 56180)
    end)
end)
