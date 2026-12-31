-----------------------------------
-- XI Forever opens a chat menu on the overseer's experience ring lines.
-----------------------------------
local ffi = require('ffi')
local reader = require('scripts.tests.helpers.packet_reader')

describe('Experience band menu', function()
    local player

    local function tick()
        xi.test.world:skipTime(1)
        xi.test.world:tick()
    end

    local function answer(title, label)
        local text = string.format('GMTELL(_CUSTOM_MENU): Question(%s): Result (%s)', title, label)
        local size = math.ceil((21 + #text + 1) / 4) * 4
        local reply = ffi.new('uint8_t[?]', size)
        reply[4] = 3
        ffi.copy(reply + 6, '_CUSTOM_MENU', 12)
        ffi.copy(reply + 21, text, #text)
        player.packets:send(0x0B6, reply, size)
        tick()
    end

    local function selectBand(label)
        player.packets:clear()
        xi.conquest.overseerOnEventUpdate(player, 32762, 32933, xi.nation.SANDORIA)
        xi.conquest.overseerOnEventFinish(player, 32762, 32933, xi.nation.SANDORIA, xi.conquest.guard.CITY)
        tick()
        for _, packet in pairs(player.packets:getIncoming()) do
            if packet.type == 0x017 and packet.data[4] == 12 then
                local line = reader.readString(packet.data, 23, math.min(150, packet.size - 23))
                local title = line:match('^"([^"]+)"')
                local whole = #line < 150 and line:sub(-1) == '"' and line:find('"Never mind"', 1, true)
                local found = line:find('"' .. label .. '"', 1, true)
                -- Close the menu even on the old runtime, which truncates the final label.
                answer(title or 'Bands', whole and found and label or 'Canceled.')
                assert(whole, string.format('incomplete band prompt at %d bytes: %s', #line, line))
                assert(found, label)
                return
            end
        end

        error('no band prompt')
    end

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.SOUTHERN_SAN_DORIA })
        player:setNation(xi.nation.SANDORIA)
    end)

    it('accepts a promotion voucher at zero CP', function()
        player:addKeyItem(xi.keyItem.CONQUEST_PROMOTION_VOUCHER)
        selectBand('Chariot Band: +100%, voucher')
        assert(player:hasItem(xi.item.CHARIOT_BAND))
        assert(not player:hasKeyItem(xi.keyItem.CONQUEST_PROMOTION_VOUCHER))
        assert(player:getCP() == 0)
    end)

    it('retains the cancel button at five digits and charges only for a purchase', function()
        player:addCP(80180)
        selectBand('Never mind')
        assert(player:getCP() == 80180 and not player:hasItem(xi.item.CHARIOT_BAND))
        selectBand('Chariot Band: +100%, 1200 CP')
        assert(player:getCP() == 78980 and player:hasItem(xi.item.CHARIOT_BAND))
    end)
end)
