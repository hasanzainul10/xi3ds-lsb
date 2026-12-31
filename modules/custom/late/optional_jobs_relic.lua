-----------------------------------
-- Optional jobs (2026-12-26): relic armour for Dancer, Scholar, Geomancer and Rune Fencer from Dynamis.
--
-- The owner: relic "from Dynamis, as for the others". The Dynamis of this server (modules/phoenix/data/zones/dynamis_*)
-- is the era's: its drop lists have no Etoile or Argute piece, and the Lodestone and Sigil pieces are new items. The
-- lists are fixed data, and these jobs are a switch, so the pieces come as ONE extra roll per monster, added when it
-- dies: 1 % (the lists' own "very_rare" for relic armour), one of the pieces of the area for the jobs that are switched on.
-- The monster's own loot is untouched. Nothing is added while both switches are off.
--
-- Which piece where: Etoile and Argute as the base game has them (data/zones/dynamis_*/mobs.yaml); Sigil (Rune Fencer)
-- follows Etoile slot by slot, Lodestone (Geomancer) follows Argute. The -1 pieces, capes and belts are left out.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local optionalJobs = require('modules/custom/lua/squad_optional_jobs')

local m = Module:new('optional_jobs_relic')

xi = xi or {}
xi.optionalRelic = xi.optionalRelic or {}

local RATE = 10 -- tenths of a percent

-- slot -> item, per job
local RELIC =
{
    [xi.job.DNC] = { head = xi.item.ETOILE_TIARA, body = xi.item.ETOILE_CASAQUE, hands = xi.item.ETOILE_BANGLES, legs = xi.item.ETOILE_TIGHTS, feet = xi.item.ETOILE_TOE_SHOES },
    [xi.job.SCH] = { head = xi.item.ARGUTE_MORTARBOARD, body = xi.item.ARGUTE_GOWN, hands = xi.item.ARGUTE_BRACERS, legs = xi.item.ARGUTE_PANTS, feet = xi.item.ARGUTE_LOAFERS },
    [xi.job.GEO] = { head = 24357, body = 24356, hands = 24353, legs = 24355, feet = 24354 }, -- Lodestone
    [xi.job.RUN] = { head = 24369, body = 24372, hands = 24368, legs = 24371, feet = 24370 }, -- Sigil
}

-- area -> { { the job whose list it follows, slot } }: Dancer's rows also give the Rune Fencer's, Scholar's the Geomancer's
local D, S = xi.job.DNC, xi.job.SCH
local AREAS =
{
    [xi.zone.DYNAMIS_BASTOK]     = { { D, 'head' },  { S, 'legs' } },
    [xi.zone.DYNAMIS_SAN_DORIA]  = { { S, 'hands' } },
    [xi.zone.DYNAMIS_WINDURST]   = { { S, 'feet' },  { D, 'hands' } },
    [xi.zone.DYNAMIS_JEUNO]      = { { D, 'feet' } },
    [xi.zone.DYNAMIS_BEAUCEDINE] = { { S, 'body' },  { D, 'legs' } },
    [xi.zone.DYNAMIS_XARCABARD]  = { { D, 'body' },  { S, 'head' } },
    [xi.zone.DYNAMIS_VALKURM]    = { { D, 'hands' }, { S, 'hands' } },
    [xi.zone.DYNAMIS_BUBURIMU]   = { { S, 'feet' },  { D, 'head' } },
    [xi.zone.DYNAMIS_QUFIM]      = { { D, 'feet' },  { S, 'legs' } },
    [xi.zone.DYNAMIS_TAVNAZIA]   = { { S, 'body' },  { D, 'legs' }, { D, 'body' }, { S, 'head' } },
}

local TWIN = { [D] = xi.job.RUN, [S] = xi.job.GEO }

-- The pieces an area holds for the jobs that are switched on now
xi.optionalRelic.piecesFor = function(zoneId)
    local list = {}
    for _, row in ipairs(AREAS[zoneId] or {}) do
        for _, job in ipairs({ row[1], TWIN[row[1]] }) do
            if optionalJobs.open(job) then
                list[#list + 1] = { item = RELIC[job][row[2]], weight = 1 }
            end
        end
    end

    return list
end

-- For the player's status (!af): slot -> the areas that hold the job's piece, in the order of the list above
xi.optionalRelic.AREA_NAMES =
{
    [xi.zone.DYNAMIS_BASTOK]     = 'Dynamis - Bastok',     [xi.zone.DYNAMIS_SAN_DORIA] = 'Dynamis - San d\'Oria',
    [xi.zone.DYNAMIS_WINDURST]   = 'Dynamis - Windurst',   [xi.zone.DYNAMIS_JEUNO]     = 'Dynamis - Jeuno',
    [xi.zone.DYNAMIS_BEAUCEDINE] = 'Dynamis - Beaucedine', [xi.zone.DYNAMIS_XARCABARD] = 'Dynamis - Xarcabard',
    [xi.zone.DYNAMIS_VALKURM]    = 'Dynamis - Valkurm',    [xi.zone.DYNAMIS_BUBURIMU]  = 'Dynamis - Buburimu',
    [xi.zone.DYNAMIS_QUFIM]      = 'Dynamis - Qufim',      [xi.zone.DYNAMIS_TAVNAZIA]  = 'Dynamis - Tavnazia',
}

local AREA_ORDER =
{
    xi.zone.DYNAMIS_SAN_DORIA, xi.zone.DYNAMIS_BASTOK, xi.zone.DYNAMIS_WINDURST, xi.zone.DYNAMIS_JEUNO, xi.zone.DYNAMIS_BEAUCEDINE,
    xi.zone.DYNAMIS_XARCABARD, xi.zone.DYNAMIS_VALKURM, xi.zone.DYNAMIS_BUBURIMU, xi.zone.DYNAMIS_QUFIM, xi.zone.DYNAMIS_TAVNAZIA,
}

xi.optionalRelic.areasOf = function(job)
    local lead = job
    for from, twin in pairs(TWIN) do
        if twin == job then
            lead = from
        end
    end

    local bySlot = {}
    for _, zoneId in ipairs(AREA_ORDER) do
        for _, row in ipairs(AREAS[zoneId]) do
            if row[1] == lead then
                bySlot[row[2]] = bySlot[row[2]] or {}
                table.insert(bySlot[row[2]], xi.optionalRelic.AREA_NAMES[zoneId])
            end
        end
    end

    return bySlot
end

-----------------------------------
-- (2026-12-26, the owner: relic +1 "for all four", as the other jobs have it) The -1 pieces, for relic +1 at Sagheera.
-- The other jobs' -1 pieces drop from some monsters of the four dreamland areas (head in Valkurm, hands in Buburimu,
-- feet in Qufim, legs and body in Tavnazia). The same monsters get one more roll at the same chance
-- (optional_jobs_relic_minus_data.lua, read from those very lists) for the Etoile and Argute -1 pieces of the area.
-- Geomancer and Rune Fencer have no -1 pieces of their own: their relic +1 takes the Scholar's and the Dancer's
-- (optional_jobs_limbus.lua), so either switch opens these.
-----------------------------------
local MINUS_ROWS = require('modules/custom/lua/optional_jobs_relic_minus_data')
local MINUS      = {}
for name, mobs in pairs(MINUS_ROWS) do
    MINUS[xi.zone[name]] = mobs
end

local MINUS_PIECES =
{
    [xi.zone.DYNAMIS_VALKURM]  = { xi.item.ETOILE_TIARA_M1,     xi.item.ARGUTE_MORTARBOARD_M1 },
    [xi.zone.DYNAMIS_BUBURIMU] = { xi.item.ETOILE_BANGLES_M1,   xi.item.ARGUTE_BRACERS_M1 },
    [xi.zone.DYNAMIS_QUFIM]    = { xi.item.ETOILE_TOE_SHOES_M1, xi.item.ARGUTE_LOAFERS_M1 },
    [xi.zone.DYNAMIS_TAVNAZIA] = { xi.item.ETOILE_TIGHTS_M1, xi.item.ARGUTE_PANTS_M1, xi.item.ETOILE_CASAQUE_M1, xi.item.ARGUTE_GOWN_M1 },
}

xi.optionalRelic.MINUS_AREAS = { head = 'Valkurm', hands = 'Buburimu', feet = 'Qufim', legs = 'Tavnazia', body = 'Tavnazia' }

-- The chance (tenths of a percent) and the -1 pieces a monster holds, or nil
xi.optionalRelic.minusFor = function(zoneId, mobName)
    local rate = MINUS[zoneId] and MINUS[zoneId][mobName] or nil
    if rate == nil or not (optionalJobs.open(D) or optionalJobs.open(xi.job.GEO)) then
        return nil
    end

    local list = {}
    for _, item in ipairs(MINUS_PIECES[zoneId]) do
        list[#list + 1] = { item = item, weight = 1 }
    end

    return rate, list
end

-- (2026-12-26, the owner: Idris "the same way as the relics") The Trial Wand, the first of the Geomancer's five clubs
-- (optional_jobs_relic_weapon.lua). The Relic Maul is one of four base weapons in a 1 % row of every monster of
-- Dynamis - Windurst, 0.25 % each; the wand gets a roll of its own at 0.3 % (a chance is counted in tenths of a percent).
-- The Rune Fencer's Trial Blade the same way in Dynamis - Bastok, where the Relic Blade drops.
xi.optionalRelic.WEAPONS =
{
    { job = xi.job.GEO, zone = xi.zone.DYNAMIS_WINDURST, item = 21066, rate = 3, area = 'Dynamis - Windurst' },
    { job = xi.job.RUN, zone = xi.zone.DYNAMIS_BASTOK,   item = 20749, rate = 3, area = 'Dynamis - Bastok' },
}

xi.optionalRelic.onItemDrops = function(mob, loot)
    local ok, err = pcall(function()
        local list = xi.optionalRelic.piecesFor(mob:getZoneID())
        if #list > 0 then
            loot:addGroupFixed(RATE, list)
        end

        -- (2026-12-26) a relic weapon starts as a Trial Wand or Trial Blade, where its model's first weapon drops
        for _, first in ipairs(xi.optionalRelic.WEAPONS) do
            if mob:getZoneID() == first.zone and optionalJobs.open(first.job) then
                loot:addGroupFixed(first.rate, { { item = first.item, weight = 1 } })
            end
        end

        local rate, minus = xi.optionalRelic.minusFor(mob:getZoneID(), mob:getName())
        if rate ~= nil then
            loot:addGroupFixed(rate, minus)
        end
    end)

    if not ok then
        print('[optional_jobs_relic] ' .. tostring(err))
    end
end

-- The core calls this for everyone of the party or alliance in the area, before the loot.
m:addOverride('xi.mob.onMobDeathEx', function(mob, player, isKiller, isWeaponSkillKill)
    local ok, err = pcall(function()
        if AREAS[mob:getZoneID()] ~= nil and (optionalJobs.open(D) or optionalJobs.open(xi.job.GEO)) then
            mob:removeListener('OPTIONAL_RELIC')
            mob:addListener('ITEM_DROPS', 'OPTIONAL_RELIC', xi.optionalRelic.onItemDrops)
        end
    end)

    if not ok then
        print('[optional_jobs_relic] ' .. tostring(err))
    end

    return super(mob, player, isKiller, isWeaponSkillKill)
end)

return m