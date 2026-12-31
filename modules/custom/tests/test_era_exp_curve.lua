-- era_exp.lua brings the /check list that fits its table. Run from the server folder:
--   luajit modules/custom/tests/test_era_exp_curve.lua
local fails = 0
local function check(name, ok)
    print((ok and 'ok   ' or 'FAIL ') .. name)
    fails = fails + (ok and 0 or 1)
end

local function load(enabled)
    package.loaded['modules/module_utils']                 = true
    package.loaded['modules/custom/lua/era_exp_config']    = { enabled = enabled }
    local curve, reloads = nil, 0
    local stock = function()
        curve = 'stock'
    end

    xi =
    {
        data               = { experiencePoints = { baseTable = {} } },
        experiencePoints   = {},
        expDifficultyCurve = { loadExpDifficultyCurve = stock },
        mobDifficulty      = { EASY_PREY = 2, DECENT_CHALLENGE = 3, EVEN_MATCH = 4, TOUGH = 5, VERY_TOUGH = 6, INCREDIBLY_TOUGH = 7 },
    }

    LoadExpDifficultyCurves = function(list)
        curve = list
    end

    ReloadExperienceData = function()
        reloads = reloads + 1
        xi.expDifficultyCurve.loadExpDifficultyCurve()
    end

    dofile('modules/custom/lua/era_exp.lua')
    xi.expDifficultyCurve.loadExpDifficultyCurve() -- the core's own load, after the modules
    return curve, xi.data.experiencePoints.baseTable
end

local function word(list, exp)
    local best
    for least, difficulty in pairs(list) do
        if exp >= least and (not best or least > best) then
            best = least
        end
    end

    return best and list[best] or 0
end

local list, base = load(true)
check('the era list is in use', type(list) == 'table')
check('same level: even match', word(list, base[0][1]) == 4)
check('two levels lower at level 1 (the starter rabbits) still counts', word(list, base[-2][1]) >= 2)

local every = true
for _, row in pairs(base) do
    for _, exp in ipairs(row) do
        every = every and (exp == 0 or word(list, exp) > 0)
    end
end

check('every amount in the era table counts', every)
check('nothing for zero', word(list, 0) == 0)
check('switched off: the game\'s own list', load(false) == 'stock')
os.exit(fails == 0 and 0 or 1)
