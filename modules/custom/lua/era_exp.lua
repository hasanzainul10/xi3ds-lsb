-----------------------------------
-- Era experience (Aht Urhgan era)
--
-- Puts the pre-2011 experience rules back:
--   * the base experience table (experience for each level difference), from the Classic FFXI wiki,
--   * what counts as "too weak" and the other /check words, to match that table,
--   * the experience cap per monster: 200 (levels 1-50), 250 (51-60), 300 (61-75) instead of 400 / 500 / 600.
-- Everything else (experience needed per level, chain bonuses, party shares) already matches the era.
--
-- It is switched on and off by modules/custom/lua/era_exp_config.lua, which the launcher writes (Rates tab).
-- With this on, keep "Experience from monsters" on the Rates tab at 1.0, or the experience is lowered twice.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = {} -- (the Module is made only when an override is needed: one with none logs an error at every start)

local ERA_BASE =
{
    [15] = { 800, 800, 800, 800, 800, 800, 800, 800, 800, 800, 800, 800, 800, 800, 800, 800, 800, 800, 800, 800 },
    [14] = { 720, 720, 720, 720, 720, 720, 720, 720, 720, 720, 720, 720, 720, 720, 720, 720, 720, 720, 720, 720 },
    [13] = { 630, 630, 630, 630, 630, 630, 630, 630, 630, 630, 630, 630, 630, 630, 630, 630, 630, 630, 630, 630 },
    [12] = { 580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 580 },
    [11] = { 580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 580, 530, 530, 530, 530, 530, 530, 530, 530 },
    [10] = { 530, 530, 530, 530, 530, 530, 530, 530, 530, 530, 530, 530, 480, 480, 480, 480, 480, 480, 480, 480 },
    [9] = { 600, 600, 600, 600, 600, 600, 600, 600, 600, 565, 530, 480, 440, 440, 440, 440, 440, 440, 440, 440 },
    [8] = { 600, 600, 600, 600, 600, 600, 550, 550, 550, 530, 480, 430, 400, 400, 400, 400, 400, 400, 400, 400 },
    [7] = { 550, 550, 550, 550, 550, 550, 500, 500, 500, 470, 430, 380, 360, 360, 360, 360, 360, 360, 360, 360 },
    [6] = { 450, 450, 450, 450, 450, 450, 450, 450, 450, 400, 370, 330, 320, 320, 320, 320, 320, 320, 320, 320 },
    [5] = { 350, 350, 350, 350, 350, 350, 400, 400, 400, 340, 310, 280, 280, 280, 280, 280, 280, 280, 280, 280 },
    [4] = { 200, 200, 200, 200, 200, 200, 300, 300, 300, 270, 250, 240, 240, 240, 240, 240, 240, 240, 240, 240 },
    [3] = { 160, 160, 160, 160, 160, 160, 200, 200, 200, 200, 200, 200, 200, 200, 200, 200, 200, 200, 200, 200 },
    [2] = { 140, 140, 140, 140, 140, 140, 150, 150, 150, 150, 150, 160, 160, 160, 160, 160, 160, 160, 160, 160 },
    [1] = { 120, 120, 120, 120, 120, 120, 125, 125, 125, 125, 125, 130, 130, 130, 130, 130, 130, 130, 130, 130 },
    [0] = { 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 100 },
    [-1] = { 72, 72, 72, 72, 72, 72, 72, 86, 86, 86, 86, 86, 86, 86, 93, 93, 93, 93, 93, 93 },
    [-2] = { 50, 50, 50, 50, 50, 50, 61, 72, 72, 72, 72, 72, 72, 72, 86, 86, 86, 86, 86, 86 },
    [-3] = { 40, 40, 45, 45, 46, 46, 50, 50, 61, 61, 61, 61, 61, 61, 72, 72, 72, 72, 72, 72 },
    [-4] = { 30, 35, 40, 40, 41, 41, 46, 46, 50, 50, 56, 56, 57, 57, 61, 61, 61, 61, 61, 61 },
    [-5] = { 25, 30, 35, 35, 37, 37, 41, 43, 46, 47, 50, 50, 53, 53, 57, 57, 57, 57, 57, 57 },
    [-6] = { 20, 25, 30, 30, 33, 33, 37, 39, 43, 43, 47, 47, 50, 50, 53, 53, 53, 53, 53, 53 },
    [-7] = { 0, 20, 25, 25, 29, 29, 33, 35, 39, 40, 43, 44, 47, 47, 50, 50, 50, 50, 50, 50 },
    [-8] = { 0, 15, 20, 20, 24, 24, 29, 31, 35, 37, 40, 41, 44, 45, 47, 47, 47, 47, 47, 47 },
    [-9] = { 0, 0, 15, 15, 20, 20, 24, 28, 31, 33, 37, 38, 41, 44, 45, 45, 45, 45, 45, 45 },
    [-10] = { 0, 0, 0, 0, 15, 15, 20, 24, 28, 30, 33, 35, 38, 39, 42, 42, 42, 42, 42, 42 },
    [-11] = { 0, 0, 0, 0, 0, 0, 15, 20, 24, 27, 30, 32, 35, 36, 39, 39, 39, 39, 39, 39 },
    [-12] = { 0, 0, 0, 0, 0, 0, 0, 15, 20, 23, 27, 29, 32, 34, 36, 36, 36, 36, 36, 36 },
    [-13] = { 0, 0, 0, 0, 0, 0, 0, 0, 15, 20, 23, 26, 29, 31, 34, 34, 34, 34, 34, 34 },
    [-14] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 15, 20, 23, 26, 28, 31, 31, 31, 31, 31, 31 },
    [-15] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 15, 20, 23, 25, 28, 28, 28, 28, 28, 28 },
    [-16] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 15, 20, 23, 25, 25, 25, 25, 25, 25 },
    [-17] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 15, 20, 23, 23, 23, 23, 23, 23 },
    [-18] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 15, 20, 20, 20, 20, 20, 20 },
    [-19] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 15, 15, 15, 15, 15, 15 },
    [-20] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-21] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-22] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-23] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-24] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-25] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-26] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-27] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-28] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-29] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-30] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-31] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-32] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-33] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-34] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-35] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-36] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-37] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-38] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-39] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-40] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-41] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-42] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-43] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
    [-44] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
}

-- What /check says for each amount of base experience, and the least that still counts ("too weak" gives none).
-- The game's own list (60 and up) is made for its table, whose numbers are about twice these. The same list as
-- modules/era/lua/globals/toau_experience_points.lua, which only runs while Wings of the Goddess is off.
local function loadEraDifficulty()
    LoadExpDifficultyCurves(
        {
            [400] = xi.mobDifficulty.INCREDIBLY_TOUGH,
            [200] = xi.mobDifficulty.VERY_TOUGH,
            [120] = xi.mobDifficulty.TOUGH,
            [100] = xi.mobDifficulty.EVEN_MATCH,
            [50]  = xi.mobDifficulty.DECENT_CHALLENGE,
            [15]  = xi.mobDifficulty.EASY_PREY,
        }, 255, 65535)
end

local ERA_CAPS =
{
    { maxLevel = 50,  cap = 200 },
    { maxLevel = 60,  cap = 250 },
    { maxLevel = 255, cap = 300 },
}

local configOk, config = pcall(require, 'modules/custom/lua/era_exp_config')
local enabled = not configOk or type(config) ~= 'table' or config.enabled ~= false

local applied = false

local function applyEraExperience()
    if applied then
        return true
    end

    if
        xi == nil or xi.data == nil or xi.data.experiencePoints == nil or
        type(xi.data.experiencePoints.baseTable) ~= 'table' or
        xi.experiencePoints == nil
    then
        return false
    end

    for difference, row in pairs(ERA_BASE) do
        xi.data.experiencePoints.baseTable[difference] = row
    end

    xi.experiencePoints.perMonsterCaps = ERA_CAPS

    -- the core asks for this list each time it loads the table
    if
        type(xi.expDifficultyCurve) == 'table' and xi.mobDifficulty ~= nil and
        type(LoadExpDifficultyCurves) == 'function'
    then
        xi.expDifficultyCurve.loadExpDifficultyCurve = loadEraDifficulty
    end

    -- hand the new table to the core, which keeps its own copy
    if type(ReloadExperienceData) == 'function' then
        ReloadExperienceData()
    end

    applied = true
    print('[era_exp] era experience tables are in use (per-monster caps 200 / 250 / 300)')
    return true
end

if not enabled then
    print('[era_exp] switched off in the launcher - the game\'s normal experience tables are in use')
elseif not applyEraExperience() then
    -- the tables were not loaded yet when this file ran: try again when the first player logs in
    m = Module:new('era_exp')
    m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
        super(player, firstLogin, zoning)

        if not applied and not applyEraExperience() then
            print('[era_exp] could not find the experience tables - the game\'s normal tables are in use')
        end
    end)
end

return m
