-----------------------------------
-- Check the owner and the nearby observer independently.
-----------------------------------
local ffi = require('ffi')
local reader = require('scripts.tests.helpers.packet_reader')

-- A client position update registers the observer with the zone's spawn list.
-- setPos leaves a pending server teleport until a client acknowledgment.

local function sync(player, x)
    local packet = ffi.new('float[8]')
    packet[1] = x
    packet[2] = 10
    packet[3] = 0
    player.packets:send(0x015, packet, ffi.sizeof(packet))
end

describe('Invisible status packets', function()
    local function step()
        xi.test.world:skipTime(1)
        for _ = 1, 6 do
            xi.test.world:tick()
        end
    end

    for _, method in ipairs({ 'expire', 'cancel', 'hide' }) do
        local function exercise(requested)
            local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
            local q = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
            step()
            sync(p, 5)
            sync(q, 7)
            assert(p:getXPos() == 5 and q:getXPos() == 7, 'position not accepted')
            step()
            step()
            p.packets:clear()
            q.packets:clear()
            local function check(hidden)
                if requested then
                    q:sendEntityUpdateToPlayer(p, xi.entityUpdate.ENTITY_UPDATE, xi.updateType.UPDATE_HP)
                end

                local own, other
                for _, packet in ipairs(p.packets:getIncoming()) do
                    if packet.type == 0x037 then
                        own = bit.band(packet.data[45], 0x80) ~= 0
                    end
                end

                for _, packet in ipairs(q.packets:getIncoming()) do
                    if packet.type == 0x00D and reader.readU32(packet.data, 4) == p:getID() and bit.band(packet.data[10], 4) ~= 0 then
                        other = bit.band(packet.data[35], 0x20) ~= 0
                    end
                end

                assert(own == hidden and other == hidden, string.format('hidden %s self %s other %s', tostring(hidden), tostring(own), tostring(other)))
                p.packets:clear()
                q.packets:clear()
            end

            assert(p:addStatusEffect(xi.effect.INVISIBLE, { power = 1, duration = 6, origin = p }))
            if method == 'hide' then
                assert(p:addStatusEffect(xi.effect.HIDE, { power = 1, duration = 60, origin = p }))
            end
            step()
            check(true)
            if method == 'expire' then
                xi.test.world:skipTime(8)
            else
                p:delStatusEffect(xi.effect.INVISIBLE)
            end

            step()
            assert(not p:hasStatusEffect(xi.effect.INVISIBLE))
            check(method == 'hide')
            if method == 'hide' then
                p:delStatusEffect(xi.effect.HIDE)
                step()
                check(false)
            end
        end

        it('sets the owner and requested observer visibility flags after ' .. method, function()
            exercise(true)
        end)

        it('updates a nearby observer automatically after ' .. method, function()
            exercise(false)
        end)
    end
end)
