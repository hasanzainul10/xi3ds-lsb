-----------------------------------
-- The bot parties' camp table (bots_camps_data.lua, written by modules/custom/tools/gen_bots_camps_data.py): its shape,
-- that every spot's monsters belong to the camp's zone, and a few camps the guides describe.
-- Run with the server root as the current folder (it reads the data file by its path).
-----------------------------------
local passed, failed = 0, 0
local function check(ok, what, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print('FAIL: ' .. what .. (detail ~= nil and (' (' .. tostring(detail) .. ')') or ''))
    end
end

local camps = dofile('modules/custom/lua/bots_camps_data.lua')
local function zoneOf(id)
    return math.floor((id - 16777216) / 4096)
end

-- 1. the table's shape
check(type(camps) == 'table' and #camps >= 40, '1. the table has its camps', #camps)
local names, bad = {}, {}
for _, c in ipairs(camps) do
    local why
    if type(c.zone) ~= 'number' or type(c.name) ~= 'string' or names[c.name] then
        why = 'zone, name or a name used twice'
    elseif not ((c.kind == 'standard' and c.weight == 3) or (c.kind == 'alternate' and c.weight == 1)) then
        why = 'kind / weight'
    elseif not (c.lv[1] <= c.lv[2] and c.guide[1] <= c.guide[2]) then
        why = 'levels'
    elseif #c.mobs == 0 or #c.spots == 0 then
        why = 'no monsters or no spot'
    end

    names[c.name] = true
    for _, s in ipairs(c.spots) do
        if why then
            break
        end

        if type(s.x) ~= 'number' or type(s.y) ~= 'number' or type(s.z) ~= 'number' then
            why = 'a spot without a position'
        elseif s.n ~= #s.ids or s.n < 3 then
            why = 'a spot with fewer than 3 monsters, or n is not its ids'
        elseif s.lo > s.hi or s.lo < c.lv[1] or s.hi > c.lv[2] then
            why = 'a spot\'s levels outside the camp\'s'
        end

        for _, id in ipairs(s.ids) do
            why = why or (zoneOf(id) ~= c.zone and ('mob ' .. id .. ' is not in zone ' .. c.zone) or nil)
        end

        for _, id in ipairs(s.fill) do
            why = why or (zoneOf(id) ~= c.zone and ('filler ' .. id .. ' is not in zone ' .. c.zone) or nil)
        end

        for _, d in ipairs(s.danger) do
            why = why or ((type(d[1]) ~= 'string' or d[2] > d[3] or d[4] < 1) and 'a danger entry' or nil)
        end
    end

    if why then
        bad[#bad + 1] = c.name .. ': ' .. why
    end
end

check(#bad == 0, '1. every camp and spot is well formed, its monsters in its own zone', table.concat(bad, '; '))

-- 2. camps the guides describe
local function camp(name)
    for _, c in ipairs(camps) do
        if c.name == name then
            return c
        end
    end
end

local beach = camp('Valkurm Dunes: Beach Pugils')
local hunters = 0
for _, s in ipairs(beach and beach.spots or {}) do
    for _, d in ipairs(s.danger) do
        hunters = hunters + (d[1] == 'Goblin_Bounty_Hunter' and 1 or 0)
    end
end

check(beach and #beach.spots == 3 and hunters == 3, '2. Valkurm: three beaches, Goblin Bounty Hunters on each (the 2007 note)',
    beach and #beach.spots)
local krt = camp("King Ranperre's Tomb: Rock Eaters")
check(krt and #krt.spots == 1 and krt.kind == 'alternate', '2. King Ranperre\'s Tomb: one small camp for one party')
local lizards = camp('Valkurm Dunes: Hill Lizards')
check(lizards and lizards.spots[1].x > 800, '2. Valkurm Hill Lizards: the first spot by the Konschtat zone (east)',
    lizards and lizards.spots[1].x)

-- 2b. live names (mob:getName()): a template's display_name, else its own name
local tl, ord = camp("Ordelle's Caves: entrance (Stink Bats, Thread Leeches)"), false
for _, n in ipairs(tl and tl.live or {}) do
    ord = ord or n == 'Thread_Leech_OC'
end

local krtLive = krt and krt.live and krt.live[1]
check(ord and krtLive == 'Rock_Eater', '2b. live names: Thread_Leech_OC as the server names it, Rock_Eater_KRT shows as Rock_Eater', krtLive)

-- 2c. unsafe spots are left out: Outer Horutoto's Ghouls beside Lv84 Fuligos (shown as Rotten_Jam), Beadeaux
-- beside Lv32+ Quadav; no spot keeps 3+ always-aggressive monsters 5+ levels over its own
check(camp('Outer Horutoto Ruins: Ghouls') == nil and camp('Beadeaux: Land Pugils and Quadav') == nil,
    '2c. the camps beside far stronger aggressive monsters are left out')
local unsafe = {}
for _, c in ipairs(camps) do
    for _, sp in ipairs(c.spots) do
        local n = 0
        for _, d in ipairs(sp.danger) do
            n = n + ((d[5] == nil and d[3] >= sp.hi + 5) and d[4] or 0)
        end

        if n >= 3 then
            unsafe[#unsafe + 1] = c.name
        end
    end
end

check(#unsafe == 0, '2c. no spot beside 3+ always-aggressive monsters 5+ levels over its own', table.concat(unsafe, '; '))

-- 3. left out on purpose: zones that need missions or key items (Chains of Promathia: Lufaise 24, Misareaux 25,
-- Attohwa 7, Oldton 11, Newton 12, Uleguerand 5, Pso'Xja 9; Toraimarai 169, Den of Rancor 160, Ro'Maeve 122, Dragon's
-- Aery 154)
local cop = 0
local MISSION = { [24] = true, [25] = true, [7] = true, [11] = true, [12] = true, [5] = true, [9] = true, [169] = true,
                  [160] = true, [122] = true, [154] = true }
for _, c in ipairs(camps) do
    if MISSION[c.zone] then
        cop = cop + 1
    end
end

check(cop == 0, '3. no camp in a zone that needs a mission or a key item', cop)

-- 4. every party level from 10 to 75 has camps: monsters from its own level to 5 over it (Lv31-75: camp step 6)
local gaps = {}
for lvl = 10, 75 do
    local n = 0
    for _, c in ipairs(camps) do
        if c.lv[1] <= lvl + 5 and c.lv[2] >= lvl then
            n = n + 1
        end
    end

    if n < 3 then
        gaps[#gaps + 1] = lvl .. ' (' .. n .. ')'
    end
end

check(#gaps == 0, '4. 3+ camps for every party level 10-30', table.concat(gaps, ', '))

print(string.format('%d passed, %d failed', passed, failed))
