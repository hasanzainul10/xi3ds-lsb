-----------------------------------
-- Optional jobs (2026-12-25): Scholar and Dancer, Geomancer and Rune Fencer.
--
-- Each pair is a switch of its own in the launcher (main.ENABLE_SCH_DNC, main.ENABLE_GEO_RUN): the jobs open without
-- Wings of the Goddess or Seekers of Adoulin. Their abilities, traits and spells carry content tags of their own
-- (sch_dnc, geo_run: modules/custom/data/optional_jobs), so with a switch off nothing of the pair is loaded.
--
-- This file is the one place the squad code asks "is this job open in this world?". Read with require, not listed in
-- modules/init.txt. The 18 jobs of the era are always open.
-----------------------------------
local O = {}

O.ERA_LAST = 18 -- WAR .. PUP
O.LAST     = 22 -- .. DNC, SCH, GEO, RUN

-- job id -> name, title and the setting that opens it
O.JOBS =
{
    [19] = { name = 'DNC', title = 'Dancer',      setting = 'ENABLE_SCH_DNC', tag = 'SCH_DNC' },
    [20] = { name = 'SCH', title = 'Scholar',     setting = 'ENABLE_SCH_DNC', tag = 'SCH_DNC' },
    [21] = { name = 'GEO', title = 'Geomancer',   setting = 'ENABLE_GEO_RUN', tag = 'GEO_RUN' },
    [22] = { name = 'RUN', title = 'Rune Fencer', setting = 'ENABLE_GEO_RUN', tag = 'GEO_RUN' },
}

local function on(v)
    return v == true or (type(v) == 'number' and v ~= 0)
end

-- the setting, read each time: a test (and a GM) can change it while the server runs
O.settingOn = function(key)
    local main = xi and xi.settings and xi.settings.main
    return type(main) == 'table' and on(main[key])
end

-- whether a job can be chosen in this world
O.open = function(job)
    job = tonumber(job)
    if job == nil or job < 1 or job > O.LAST then
        return false
    end

    local row = O.JOBS[job]
    return row == nil or O.settingOn(row.setting)
end

-- the highest job id open in this world (18, 20 or 22; with only Geomancer and Rune Fencer on, 22 with 19-20 closed)
O.last = function()
    for job = O.LAST, O.ERA_LAST + 1, -1 do
        if O.open(job) then
            return job
        end
    end

    return O.ERA_LAST
end

-- " DNC SCH" and the like, for the job lists in help texts
O.openNames = function()
    local out = ''
    for job = O.ERA_LAST + 1, O.LAST do
        if O.open(job) then
            out = out .. ' ' .. O.JOBS[job].name
        end
    end

    return out
end

-- The content tag an optional job's own spell or ability carries here. The squad's data files keep the expansion's tag
-- (WOTG, SOA); for one of these four jobs the pair's tag decides instead. jobs: the job ids the thing belongs to.
O.tagFor = function(tag, jobs)
    if tag ~= 'WOTG' and tag ~= 'SOA' then
        return tag
    end

    local only = nil
    for _, job in ipairs(jobs or {}) do
        local row = O.JOBS[tonumber(job) or 0]
        if row == nil then
            return tag -- another job shares it: the expansion decides, as before
        end

        local expansion = (row.tag == 'SCH_DNC') and 'WOTG' or 'SOA'
        if expansion ~= tag then
            return tag
        end

        only = row.tag
    end

    return only or tag
end

-----------------------------------
-- The squad's generated data files (squad_spell_jobs_data.lua, squad_ja_jobs_data.lua) were made from the core data
-- and know nothing of this world's changes for the four jobs. These two functions lay them over the tables, once per
-- loaded table (a reload gives a new table, which is patched again). Keep them equal to
-- modules/custom/tools/gen_optional_jobs_data.py.
-----------------------------------

-- spell id -> the level a Geomancer learns it at here (the core data has them above the level cap)
O.SPELL_LEVELS  = { [788] = 70, [818] = 74, [790] = 72, [820] = 75 } -- Indi-Frailty, Geo-Frailty, Indi-Malaise, Geo-Malaise
-- spell id -> the tag the server really has (the generated file has none): they stay off with their expansion
O.SPELL_TAGS    = { [478] = 'ABYSSEA', [502] = 'ABYSSEA' }            -- Embrava, Kaustra
-- ability id -> level here
O.ABILITY_LEVELS = { [192] = 50 }                                       -- Curing Waltz III (45 from December 2010)

O.patchSpells = function(data)
    if type(data) ~= 'table' or type(data.spells) ~= 'table' or rawget(data, 'optionalJobsPatched') then
        return data
    end

    for id, row in pairs(data.spells) do
        local levels = type(row) == 'table' and row[2] or nil
        if type(levels) == 'table' then
            local pair, shared = nil, false
            for job in pairs(levels) do
                local opt = O.JOBS[job]
                if opt == nil then
                    shared = true
                elseif pair == nil then
                    pair = opt.tag
                elseif pair ~= opt.tag then
                    shared = true
                end
            end

            if O.SPELL_TAGS[id] then
                row.ct = O.SPELL_TAGS[id]
            elseif pair ~= nil and not shared and (row.ct == nil or row.ct == 'WOTG' or row.ct == 'SOA') then
                -- a spell only these jobs learn: it is there exactly when the pair's switch is on
                row.ct = pair
            end

            if O.SPELL_LEVELS[id] and levels[21] ~= nil then
                levels[21] = O.SPELL_LEVELS[id]
            end
        end
    end

    data.optionalJobsPatched = true
    return data
end

-- ability id -> merit id: Mending Halation and Radial Arcana (data/merits.yaml 0x0D40, 0x0D42)
O.ABILITY_MERITS = { [354] = 3392, [355] = 3394 }

O.patchAbilities = function(data)
    if type(data) ~= 'table' or type(data.abilities) ~= 'table' or rawget(data, 'optionalJobsPatched') then
        return data
    end

    for id, level in pairs(O.ABILITY_LEVELS) do
        local row = data.abilities[id]
        if type(row) == 'table' then
            row[2] = level
        end
    end

    -- (2026-12-26) a mate needs the merit too (the table is made from the core's data, which leaves the kind out)
    for id, merit in pairs(O.ABILITY_MERITS) do
        local row = data.abilities[id]
        if type(row) == 'table' and row.merit == nil then
            row.merit = merit
        end
    end

    data.optionalJobsPatched = true
    return data
end

-----------------------------------
-- (2026-12-26, the owner on DEV: "I cannot see the new gear in Equipment, and all gear is unlocked") The four jobs' own
-- gear and the switch it belongs to. "Squad gets all gear" (squad.lua squadGearEraFits) offers a piece only when this
-- server has a source for it in an expansion that is on (squad_gear_era.lua, made from drops, recipes, shops and quests).
-- These pieces come from this work's hidden quests, coffers and extra rolls, which that list does not read: the new
-- Geomancer and Rune Fencer pieces were in no list at all, and the Dancer's and Scholar's stood under their old
-- expansions. Here they follow their job's switch: on = offered, off = not.
-----------------------------------
O.GEAR = {}
local function gear(tag, ids)
    for _, id in ipairs(ids) do
        O.GEAR[id] = tag
    end
end

-- Dancer: artifact (men's and women's), artifact +1, Etoile, Etoile +1, War Hoop
gear('SCH_DNC', { 16138, 16139, 14578, 14579, 15002, 15003, 15659, 15660, 15746, 15747,
                  11475, 11476, 11302, 11303, 15035, 15036, 16357, 16358, 11393, 11394,
                  11478, 11305, 15038, 16360, 11396, 11479, 11306, 15039, 16361, 11397, 19203 })
-- Scholar: artifact, artifact +1, Argute, Argute +1
gear('SCH_DNC', { 16140, 14580, 15004, 16311, 15748, 11477, 11304, 15037, 16359, 11395,
                  11480, 11307, 15040, 16362, 11398, 11481, 11308, 15041, 16363, 11399 })
-- Geomancer and Rune Fencer: the 40 pieces of optional_jobs_gear.sql, Beorc Sword, Dowser's Wand
for id = 24348, 24387 do
    O.GEAR[id] = 'GEO_RUN'
end

gear('GEO_RUN', { 20776, 21124, 21460, 21461, 21066, 21067, 21068, 21069, 21070, 20749, 20750, 20751, 20752, 20753 }) -- (21460 Matre Bell: the level 1 handbell Guslam hands over; half the aura skill without it)

-- nil: not a piece of these jobs. true / false: it is, and its job's switch is on / off
O.gearOpen = function(itemId)
    local tag = O.GEAR[itemId]
    if tag == nil then
        return nil
    end

    return O.settingOn('ENABLE_' .. tag)
end
return O
