-- Helpers for Ranyxia's server-side Besieged scenarios.
local common = {}
local ffi = require('ffi')

common.closeEvents = function(player)
    for _ = 1, 8 do
        if not player:isInEvent() then
            return
        end

        player.events:finish()
    end

    assert(not player:isInEvent(), 'Unexpected chain of cutscenes')
end

common.answer = function(player, label)
    local text   = string.format('GMTELL(_CUSTOM_MENU): Question(Besieged): Result (%s)', label)
    local size   = math.ceil((21 + #text + 1) / 4) * 4
    local packet = ffi.new('uint8_t[?]', size)
    packet[4] = 3
    ffi.copy(packet + 6, '_CUSTOM_MENU', 12)
    ffi.copy(packet + 21, text, #text)
    player.packets:send(0x0B6, packet, size)
    xi.test.world:skipTime(1)
    xi.test.world:tick()
end

return common
