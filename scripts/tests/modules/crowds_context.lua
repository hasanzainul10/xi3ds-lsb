-----------------------------------
-- Shared crowd lines must suit the speaker's current town.
-----------------------------------
describe('Crowd dialogue context', function()
    local context = require('modules/custom/lua/crowds_context')

    it('checks every Windurst district when a pooled line is reused', function()
        local question = 'lv27 looking for people to travel to Windy'
        for _, area in ipairs({ xi.zone.WINDURST_WATERS, xi.zone.WINDURST_WALLS, xi.zone.PORT_WINDURST,
            xi.zone.WINDURST_WOODS, xi.zone.HEAVENS_TOWER }) do
            assert(not context.fits(question, area))
            assert(not context.fits('how do i get to Windurst from here?', area))
            assert(context.fits('anyone heading to Jeuno?', area))
        end

        assert(context.fits(question, xi.zone.BASTOK_MARKETS))
        assert(context.fits(question, xi.zone.EAST_SARUTABARUTA))
    end)

    it('preserves city greetings, named districts and travel between towns', function()
        assert(context.fits('welcome to Windy!', xi.zone.PORT_WINDURST))
        assert(context.fits('going to Windurst Walls?', xi.zone.WINDURST_WOODS))
        assert(context.fits('Sandy to Bastok?', xi.zone.SOUTHERN_SAN_DORIA))
        assert(not context.fits("Who is heading to San d'Oria?", xi.zone.PORT_SAN_DORIA))
        assert(not context.fits('how far is Jeuno from here lol', xi.zone.RULUDE_GARDENS))
        assert(not context.fits('ride to Whitegate?', xi.zone.AHT_URHGAN_WHITEGATE))
    end)

    it('rejects a mistaken recruitment abbreviation without losing summoners', function()
        assert(not context.fits('Looking for MNS? SMNs?', xi.zone.PORT_WINDURST))
        assert(not context.fits('LF mns27', xi.zone.NORG))
        assert(context.fits('Looking for SMNs?', xi.zone.PORT_WINDURST))
        assert(context.fits('SMN27/MNK13 LFP', xi.zone.PORT_WINDURST))
        assert(context.fits('check the columns by the auction house', xi.zone.PORT_WINDURST))
    end)
end)
