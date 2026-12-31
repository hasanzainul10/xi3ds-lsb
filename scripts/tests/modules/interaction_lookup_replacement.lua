-----------------------------------
-- Artifact job checks are installed at startup and refreshed after late modules.
-----------------------------------
describe('Interaction lookup replacement', function()
    it('removes all shorthand callbacks and preserves other quest handlers', function()
        local lookup = InteractionLookup:new()
        local zone = xi.zone.BEADEAUX
        local keys = { 'onZoneIn', 'onZoneOut', 'afterZoneIn', 'onFishingCheck' }
        local function callback()
            return nil
        end

        local handlers = { Miene = callback }
        for _, key in ipairs(keys) do
            handlers[key] = callback
        end

        local first = { id = 'first', sections = { { [zone] = handlers }, { [zone] = handlers } } }
        local other = { id = 'other', sections = { { [zone] = handlers } } }
        lookup:addContainer(first)
        lookup:addContainer(other)
        lookup:removeContainer(first)
        for _, key in ipairs(keys) do
            local entries = lookup.data[zone][key][1]
            assert(#entries == 1 and entries[1].container == other, key)
        end

        local trigger = lookup.data[zone].Miene.onTrigger
        assert(#trigger == 1 and trigger[1].container == other)
        for _ = 1, 3 do
            lookup:addContainer(other)
        end

        for _, key in ipairs(keys) do
            assert(#lookup.data[zone][key][1] == 1, key)
        end

        assert(#trigger == 1)
        lookup:removeContainer(other)
        for _, key in ipairs(keys) do
            assert(#lookup.data[zone][key][1] == 0, key)
        end

        assert(#trigger == 0)
    end)
end)
