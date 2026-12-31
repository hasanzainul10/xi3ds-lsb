-----------------------------------
-- Smart Cure uses the configured healing formula to decide which tiers fit.
-----------------------------------
describe('Squad Cure to fit', function()
    local smart = require('modules/custom/lua/squad_smart')
    local healer = {}

    function healer:getStat(mod)
        return mod == xi.mod.MND and 34 or 39
    end

    function healer:getSkillLevel()
        return 97
    end

    function healer:getMod()
        return 0
    end

    function healer:hasStatusEffect()
        return false
    end

    function healer:getMaxHP()
        return 1000
    end

    function healer:getHP()
        return 918
    end

    it('fits classic Cure II when 82 HP are missing', function()
        xi.test.world:setSetting('main.CURE_POWER', 1)
        xi.test.world:setSetting('main.USE_OLD_CURE_FORMULA', true)
        local list = smart.cureFit(healer, healer)
        assert(#list == 2 and list[1] == xi.magic.spell.CURE_II and list[2] == xi.magic.spell.CURE)
    end)

    it('skips the larger modern Cure II for the same target', function()
        xi.test.world:setSetting('main.CURE_POWER', 1)
        xi.test.world:setSetting('main.USE_OLD_CURE_FORMULA', false)
        local list = smart.cureFit(healer, healer)
        assert(#list == 1 and list[1] == xi.magic.spell.CURE)
    end)
end)
