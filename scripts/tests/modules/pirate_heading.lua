-----------------------------------
-- The test engine loads the zone but does not expose or advance its ship.
-- Check the two route positions against the original ship's facing.
-----------------------------------
describe('Pirate ship approach facing', function()
    local function checkRoute(name, area, id)
        local player = xi.test.world:spawnPlayer({ zone = area })
        assert(player:getZoneID() == area)
        local path = 'data/zones/ship_bound_for_' .. name .. '_pirates/'
        local function read(filename)
            local file = assert(io.open(path .. filename, 'rb'))
            local text = file:read('*a')
            file:close()
            return text
        end

        local npcs = read('npcs.yaml')
        local row = assert(npcs:match('%s' .. id .. ':%s*display_name:%s*pirate_ship%s*at:%s*%[([^%]]+)%]'))
        local expected = assert(tonumber(row:match(',%s*(%d+)%s*$')))
        assert(expected == 192, 'authored ship heading changed')
        local text = read('zone.yaml')
        assert(tonumber(text:match('ship:%s*(%d+)')) == id)
        for _, place in ipairs({ 'dock', 'offshore' }) do
            local row = assert(text:match(place .. ':%s*%[([^%]]+)%]'))
            local fields = {}
            for part in row:gmatch('[^,]+') do
                fields[#fields + 1] = assert(tonumber(part))
            end

            -- shared::toPosition uses zero when the fourth coordinate is absent.
            local heading = fields[4] or 0
            assert(heading == expected, string.format('%s %s facing %d, expected %d', name, place, heading, expected))
        end
    end

    it('keeps the Mhaura ship facing throughout its approach', function()
        checkRoute('mhaura', xi.zone.SHIP_BOUND_FOR_MHAURA_PIRATES, 17711140)
    end)

    it('keeps the Selbina ship facing throughout its approach', function()
        checkRoute('selbina', xi.zone.SHIP_BOUND_FOR_SELBINA_PIRATES, 17707045)
    end)
end)
