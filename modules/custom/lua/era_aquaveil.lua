-----------------------------------
-- XI: Forever Offline: Aquaveil as it was in the era (2026-12-18, Discord Josh "Era Aquaveil Suggestion"; Hurami:
-- "yeah lets make aquaveil era")
--
-- The game we build on has today's Aquaveil: it stops the next interruption outright and is then used up (two of
-- them above 300 Enhancing skill, three above 500, more with Aquaveil+ gear). Neither Phoenix's era files nor ours
-- had changed that. In the era it was a flat cut in the chance to be interrupted that lasted as long as the spell
-- did. How much: 25%, from the tests on Blue Gartr that Josh pointed to ("Spell interruption down cap and Aquaveil
-- Tests", September 2009: about 25%, 256/1024 by the tester's estimate; another poster doubted it was exactly that).
--
-- How: the effect gives its wearer Spell Interruption Rate Down (xi.mod.SPELLINTERRUPT, the same number gear gives)
-- for as long as it is on, and its power is set to 0. Power was the count of interruptions it could still stop;
-- battleutils.cpp (the interruption roll) now reads power 0 as "the era kind": it stops nothing by itself and is
-- never used up. NEEDS THE REBUILT MAP SERVER: with an older xi_map an Aquaveil of power 0 would stop every
-- interruption.
--
-- Settings (settings/main.lua; both may be missing):
--   AQUAVEIL_ERA       true (default, the era value) / false: today's Aquaveil, as before this file
--   AQUAVEIL_ERA_SIRD  25: the cut in percent
--
-- The amount given is kept in the effect's sub power, so what is taken off when it ends is what was put on.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('era_aquaveil')

xi = xi or {}
xi.eraAquaveil = xi.eraAquaveil or {}
local A = xi.eraAquaveil

A.MARK = 1000 -- sub power = MARK + the cut: tells this file's effect from one that was cast with the switch off

A.on = function()
    local main = xi.settings and xi.settings.main or {}
    return main.AQUAVEIL_ERA ~= false and main.AQUAVEIL_ERA ~= 0
end

A.amount = function()
    local main = xi.settings and xi.settings.main or {}
    local n = tonumber(main.AQUAVEIL_ERA_SIRD) or 25
    return math.max(0, math.min(100, math.floor(n)))
end

m:addOverride('xi.effects.aquaveil.onEffectGain', function(target, effect)
    super(target, effect)

    local ok, err = pcall(function()
        -- one cast with the switch off keeps today's rule until it ends (its power is its count)
        local marked = effect:getPower() == 0 and effect:getSubPower() >= A.MARK
        if not marked and not A.on() then
            return
        end

        -- (a change of area gives the effect to the new copy of the character again: the same amount as before)
        local amount = marked and (effect:getSubPower() - A.MARK) or A.amount()
        effect:setPower(0)
        effect:setSubPower(A.MARK + amount)
        target:addMod(xi.mod.SPELLINTERRUPT, amount)
    end)

    if not ok then
        print('[era_aquaveil] gain: ' .. tostring(err))
    end
end)

m:addOverride('xi.effects.aquaveil.onEffectLose', function(target, effect)
    local ok, err = pcall(function()
        if effect:getPower() == 0 and effect:getSubPower() >= A.MARK then
            target:delMod(xi.mod.SPELLINTERRUPT, effect:getSubPower() - A.MARK)
        end
    end)

    if not ok then
        print('[era_aquaveil] lose: ' .. tostring(err))
    end

    super(target, effect)
end)

return m
