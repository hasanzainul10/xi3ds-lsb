-----------------------------------
-- XI: Forever Offline (2026-12-28) optional jobs: tests that need a job's switch.
-- Scholar and Dancer (main.ENABLE_SCH_DNC), Geomancer and Rune Fencer (main.ENABLE_GEO_RUN) are off by default, also in the
-- pull request checks, and a character cannot be one of them then. A test that measures such a job can only fail there and
-- is run again and again, so it is left out while the switch is off. What the switch itself does is tested either way:
-- optional_jobs_load, _artifact, _player and _switch_off.
-----------------------------------
local SETTING = { DNC = 'ENABLE_SCH_DNC', SCH = 'ENABLE_SCH_DNC', GEO = 'ENABLE_GEO_RUN', RUN = 'ENABLE_GEO_RUN' }
local L = {}

local function on(key)
    local v = xi.settings.main[key]
    return v == true or (type(v) == 'number' and v ~= 0)
end

-- `it` for a test that needs these jobs (DNC, SCH, GEO, RUN; any other name needs no switch). With a switch off, a
-- function that only says which test was left out.
L.needs = function(it, ...)
    for _, job in ipairs({ ... }) do
        local key = SETTING[job]
        if key ~= nil and not on(key) then
            return function(name)
                print(string.format('[optional jobs] left out, main.%s is off: %s', key, name))
            end
        end
    end

    return it
end

return L
