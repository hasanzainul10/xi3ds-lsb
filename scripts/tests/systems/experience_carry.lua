-----------------------------------
-- Large awards should leave one point to the next level, even at the uint16 boundary.
-----------------------------------
local ffi = require('ffi')

describe('Experience carry', function()
    it('caps the remainder after one level without wrapping it to zero', function()
        local player = xi.test.world:spawnPlayer({ level = 69, zone = xi.zone.GM_HOME })
        player:setLevelCap(99)

        -- Use the current table, as in systems/items/experience_scrolls.lua.
        player.packets:clear()
        local request = ffi.new('uint8_t[8]')
        player.packets:send(0x061, request, ffi.sizeof(request) or 0)
        local needed = 0
        for _, packet in ipairs(player.packets:getIncoming()) do
            if packet.type == 0x061 then
                local current = packet.data[16] + packet.data[17] * 256
                local goal    = packet.data[18] + packet.data[19] * 256
                needed        = goal - current
            end
        end

        assert(needed > 0, 'Expected an uncapped character and a status reply')
        player:addExp(needed + 65536)
        assert(player:getMainLvl() == 70, 'One award may grant only one level')
        player:addExp(1)
        assert(player:getMainLvl() == 71, 'The first award should have filled the next bar minus one')
    end)
end)
