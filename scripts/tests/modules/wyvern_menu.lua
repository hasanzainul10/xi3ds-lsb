-----------------------------------
-- Fouvia in Norg. Read what fits in a real CHAT_STD, then echo a visible label over CHAT_NAME.
-----------------------------------
local ffi = require('ffi')

describe('Fouvia wyvern menu', function()
    local player
    local active
    local ids = {}

    local function readMenu()
        for _, packet in pairs(player.packets:getIncoming()) do
            if packet.type == 0x017 and packet.data[4] == 12 then
                active = true
                local bytes = {}
                for i = 23, packet.size - 1 do
                    if not packet.data[i] or packet.data[i] == 0 then
                        break
                    end

                    table.insert(bytes, string.char(packet.data[i]))
                end

                local text = table.concat(bytes)
                assert(#text < 150 and text:sub(-1) == '"', string.format('truncated prompt (%d bytes) %s', #text, text))
                local labels = {}
                for label in text:gmatch('"([^"]*)"') do
                    table.insert(labels, label)
                end

                return labels
            end
        end

        error('no menu packet')
    end

    local function selectLabel(menu, label)
        assert(label == 'Canceled.' or utils.contains(label, menu), string.format('missing button %s', label))
        local text = string.format('GMTELL(_CUSTOM_MENU): Question(%s): Result (%s)', menu[1], label)
        local size = math.ceil((21 + #text + 1) / 4) * 4
        local packet = ffi.new('uint8_t[?]', size)
        packet[4] = 3
        ffi.copy(packet + 6, '_CUSTOM_MENU', 12)
        ffi.copy(packet + 21, text, #text)
        player.packets:clear()
        player.packets:send(0x0B6, packet, size)
        active = false
        xi.test.world:skipTime(1)
        xi.test.world:tick()
    end

    -- Avoid retaining a Lua menu in the server's context if a packet assertion fails.
    after_each(function()
        if active then
            selectLabel({ 'Which wyvern?' }, 'Canceled.')
        end

        for slot, id in ipairs(ids) do
            player:setCharVar(string.format('[Wyv]C%d', id), 0)
            DeleteSquadMate(player:getID(), slot)
        end
    end)

    it('moves past the sixth choice, goes back, and recolours only the last card', function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.NORG, job = xi.job.WAR, level = 75 })
        player:setGil(20000)
        player:setCharVar('[Wyv]U', 254)
        local names = {}
        for i = 1, 9 do
            names[i] = string.format('Longwyvernname%s', string.char(96 + i))
            ids[i] = SaveSquadMate(player:getID(), i,
            {
                name = names[i], race = xi.race.HUME_M, face = 0, nation = xi.nation.SANDORIA,
                mjob = xi.job.DRG, sjob = 0, template = 0,
            })
            assert(ids[i] and ids[i] > 0)
        end

        player.packets:clear()
        player.entities:gotoAndTrigger('Fouvia')
        local first = readMenu()
        assert(utils.contains('My wyvern', first) and utils.contains('Colours', first))
        selectLabel(first, 'Next')
        selectLabel(readMenu(), 'Back')
        selectLabel(readMenu(), 'Next')
        selectLabel(readMenu(), 'Next')
        local last = readMenu()
        assert(not utils.contains('Next', last))
        selectLabel(last, string.format('9. %s', names[9]))
        selectLabel(readMenu(), 'A new colour (9800 gil)')
        assert(player:getGil() == 20000)
        selectLabel(readMenu(), 'black')
        assert(player:getGil() == 10200)
        assert(player:getCharVar('[Wyv]C0') == 0)
        for i, id in ipairs(ids) do
            assert(player:getCharVar(string.format('[Wyv]C%d', id)) == (i == 9 and 7 or 0))
        end
    end)
end)
