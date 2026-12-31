-----------------------------------
-- The region menu requests 0x05A. Its 0x05E reply keeps each player's
-- Conquest data and Imperial Standing alongside the shared siege state.
-----------------------------------
local ffi          = require('ffi')
local packetReader = require('scripts.tests.helpers.packet_reader')

local function requestMap(player, callback)
    local original = xi.siege.map
    local request  = ffi.new('uint8_t[4]')
    player.packets:clear()
    xi.siege.map = callback
    local ok, err = pcall(function()
        player.packets:send(0x05A, request, assert(ffi.sizeof(request)))
    end)

    xi.siege.map = original
    assert(ok, err)
    for _, packet in ipairs(player.packets:getIncoming()) do
        if packet.type == 0x05E then
            assert(packet.size == 0xB4)
            return packet.data
        end
    end

    error('No Conquest reply')
end

describe('Besieged region map', function()
    it('updates each stronghold without changing Conquest or Imperial Standing', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        player:setCurrency('imperial_standing', 12345)
        local baseline = requestMap(player, nil)
        local data = requestMap(player, function()
            return { 3, 3, 0, 95, 0, 8, 0, 5, 150, 5, 7, 2, 4, 240, 13, 6, 15 }
        end)

        for offset = 4, 0x9F do
            assert(data[offset] == baseline[offset], string.format('Conquest byte %d changed', offset))
        end

        local read = packetReader.readU32
        -- The overview also contains the server's reserved bit 25.
        assert(read(data, 0xA0) == 3 + 3 * 4 + 5 * 256 + 13 * 4096 + 5 * 2^19 + 4 * 2^22 + 2^25)
        assert(read(data, 0xA4) == 95 * 8 + 8 * 2^15)
        assert(read(data, 0xA8) == 5 + 150 * 8 + 5 * 2^11 + 7 * 2^15 + 2 * 2^20)
        assert(read(data, 0xAC) == 4 + 240 * 8 + 13 * 2^11 + 6 * 2^15 + 15 * 2^20)
        assert(read(data, 0xB0) == 12345)
    end)

    it('keeps the entire default map if Lua is reloading or supplies invalid fields', function()
        local player   = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        local baseline = requestMap(player, nil)
        for _, invalid in ipairs({
            false,
            { 3, 3 },
            { 3, 3, 0, 95, 0, 8, 0, 5, 150, 5, 7, 2, 4, 240, 13, 6, 16 },
        }) do
            local data = requestMap(player, function()
                return invalid
            end)

            for offset = 0xA0, 0xB3 do
                assert(data[offset] == baseline[offset], string.format('Partial map at byte %d', offset))
            end
        end
    end)
end)
