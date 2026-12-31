-- (2026-12-18, Josh; Hurami: "lets make aquaveil era") era_aquaveil.lua: Aquaveil is a flat cut in the chance of a
-- spell being interrupted for as long as it lasts. The file is loaded as the map server loads a module file, with a
-- stand-in character and effect; the interruption roll itself is in battleutils.cpp and is not run here.
--   luajit test_era_aquaveil.lua <server folder> [era_aquaveil.lua to test]
local SERVER = arg[1]
assert(SERVER, 'usage: test_era_aquaveil.lua <server folder>')
local FILE = arg[2] or (SERVER .. '/modules/custom/lua/era_aquaveil.lua')
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
package.path = SERVER .. '/?.lua;' .. package.path
xi = { settings = { main = {} }, mod = { SPELLINTERRUPT = 168 }, effects = { aquaveil = {} } }
assert(loadfile(SERVER .. '/modules/module_utils.lua'))()
package.loaded['modules/module_utils'] = true
local okLoad, errLoad = pcall(function() assert(loadfile(FILE))() end)
check(okLoad, 'era_aquaveil.lua loads: ' .. tostring(errLoad))
local gain, lose
for _, r in ipairs(xi.module.registry or {}) do
    if r.name == 'era_aquaveil' then
        for _, o in ipairs(r.overrides or {}) do
            if o.name == 'xi.effects.aquaveil.onEffectGain' then gain = o.func end
            if o.name == 'xi.effects.aquaveil.onEffectLose' then lose = o.func end
        end
    end
end
check(gain ~= nil and lose ~= nil, 'both of the effect\'s scripts are wrapped')
local supers = 0
super = function() supers = supers + 1 end
local function char()
    local c = { mods = {} }
    function c:addMod(id, n) self.mods[id] = (self.mods[id] or 0) + n end
    function c:delMod(id, n) self.mods[id] = (self.mods[id] or 0) - n end
    function c:sird() return self.mods[168] or 0 end
    return c
end
local function effect(power, sub)
    local e = { power = power, sub = sub or 0 }
    function e:getPower() return self.power end
    function e:setPower(n) self.power = n end
    function e:getSubPower() return self.sub end
    function e:setSubPower(n) self.sub = n end
    return e
end

if gain and lose then
    -- the default: on, 25
    local c, e = char(), effect(1)
    gain(c, e)
    check(c:sird() == 25 and e:getPower() == 0, 'cast: 25 Spell Interruption Rate Down, and power 0 (nothing to use up)')
    check(supers == 1, 'the game\'s own script still runs')
    lose(c, e)
    check(c:sird() == 0 and supers == 2, 'it ends: the 25 goes again')

    -- a character with 10 from gear keeps them
    c = char(); c:addMod(168, 10); e = effect(3)
    gain(c, e); check(c:sird() == 35, 'on top of gear: 35')
    lose(c, e); check(c:sird() == 10, 'ends: the gear\'s 10 stay')

    -- a change of area: the saved effect (power 0, marked) comes back on a new copy of the character
    c = char(); e = effect(1); gain(c, e)
    local saved = effect(e:getPower(), e:getSubPower())
    local again = char()
    gain(again, saved)
    check(again:sird() == 25 and saved:getPower() == 0, 'after a change of area: the same 25, once')
    lose(again, saved); check(again:sird() == 0, '... and it ends cleanly there')

    -- the amount is a setting, and what is taken off is what was put on
    xi.settings.main.AQUAVEIL_ERA_SIRD = 40
    c = char(); e = effect(1); gain(c, e)
    check(c:sird() == 40, 'AQUAVEIL_ERA_SIRD = 40')
    xi.settings.main.AQUAVEIL_ERA_SIRD = 10
    lose(c, e); check(c:sird() == 0, 'the setting changed meanwhile: still 40 taken off')
    xi.settings.main.AQUAVEIL_ERA_SIRD = 500
    c = char(); e = effect(1); gain(c, e); check(c:sird() == 100, 'never more than 100')
    xi.settings.main.AQUAVEIL_ERA_SIRD = nil

    -- switched off: today's Aquaveil, untouched
    xi.settings.main.AQUAVEIL_ERA = false
    c = char(); e = effect(2); gain(c, e)
    check(c:sird() == 0 and e:getPower() == 2 and e:getSubPower() == 0, 'AQUAVEIL_ERA = false: the count stays, no cut')
    lose(c, e); check(c:sird() == 0, '... and nothing is taken off at its end')
    -- one cast while it was on keeps the era rule until it ends
    xi.settings.main.AQUAVEIL_ERA = nil
    c = char(); e = effect(1); gain(c, e)
    xi.settings.main.AQUAVEIL_ERA = false
    local moved, there = effect(e:getPower(), e:getSubPower()), char()
    gain(there, moved)
    check(there:sird() == 25 and moved:getPower() == 0, 'cast with it on, switched off meanwhile: that one stays the era kind')
    xi.settings.main.AQUAVEIL_ERA = nil

    -- an effect object that fails does not stop the game's own script
    local before = supers
    gain(char(), {})
    check(supers == before + 1, 'a broken effect: the game\'s script still ran')
end

io.write(string.format('\n%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
