-- (2026-12-28, the review before the pull request) what the optional jobs (Dancer 19, Scholar 20, Geomancer 21,
-- Rune Fencer 22) were still missing in the squad's own systems:
--   a mate of these jobs eats (squad_food.lua), their artifact gear is copied, not used up (squad_copy_items.lua),
--   the Rewards tab offers it while the job's switch is on (squad_rewards.lua), a called mate's job counts for their
--   artifact road (af_quest_list.lua), their own spells need no scroll (squad_spells_locked.lua, gambits_squad.lua),
--   the linkshell and pack lines know them, and the merit groups of Geomancer and Rune Fencer are open.
--   luajit test_optional_jobs_gaps.lua <server root>
local ROOT = assert(arg[1], 'usage: test_optional_jobs_gaps.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l, d)
    if c then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', l, d ~= nil and ('  -- ' .. tostring(d)) or '', '\n')
    end
end

local function read(path)
    local f = assert(io.open(ROOT .. '/' .. path, 'rb'))
    local text = f:read('*a')
    f:close()
    return text
end

bit = bit or require('bit')
xi = { settings = { main = { ENABLE_SCH_DNC = 0, ENABLE_GEO_RUN = 0 } } }
local function switches(schDnc, geoRun)
    xi.settings.main.ENABLE_SCH_DNC, xi.settings.main.ENABLE_GEO_RUN = schDnc, geoRun
end

-- ---------------------------------------------------------------- food
do
    local src = read('modules/custom/lua/squad_food.lua')
    local roles = {}
    for job, role in src:gmatch("%[(%d+)%] = '(%a+)'") do
        roles[tonumber(job)] = role
    end

    for job = 1, 22 do
        check(roles[job] ~= nil, 'a mate of job ' .. job .. ' has a kind of food')
    end

    check(roles[19] == 'attack' and roles[20] == 'mage' and roles[21] == 'mage' and roles[22] == 'tank', 'Dancer attack, Scholar and Geomancer mage, Rune Fencer tank')
end

-- ---------------------------------------------------------------- copies
local AF =
{
    14578, 15002, 15659, 15746, 16138, -- Dancer, men's cut
    14579, 15003, 15660, 15747, 16139, -- Dancer, women's cut
    14580, 15004, 15748, 16140, 16311, -- Scholar
    24348, 24349, 24350, 24351, 24352, -- Geomancer
    24363, 24364, 24365, 24366, 24367, -- Rune Fencer
    19203, 20776, 21124, 21460, 21461, -- War Hoop, Beorc Sword, Dowser's Wand, Matre Bell, Filiae Bell
}
do
    local copies = dofile(ROOT .. '/modules/custom/lua/squad_copy_items.lua')
    for _, id in ipairs(AF) do
        check(copies[id] ~= nil, 'a copy goes to the squad and the player keeps item ' .. id)
    end

    check(copies[24353] == nil and copies[24358] == nil, 'relic and +1 pieces (got again) are still handed over')
end

-- ---------------------------------------------------------------- Rewards tab
do
    package.loaded['modules/custom/lua/squad_bags'] = { worldOn = function() return true end, stock = function() return {} end }
    local R = dofile(ROOT .. '/modules/custom/lua/squad_rewards.lua')
    local eraRows = 0
    for _ in pairs(R.data) do
        eraRows = eraRows + 1
    end

    local isAF = {}
    for _, id in ipairs(AF) do
        isAF[id] = true
    end

    local player = { hasCompletedQuest = function() return true end }
    local function offered(job, level)
        local list = R.offer(player, { id = 1, mjob = job, jobs = { [job] = { level = level } } })
        local n = 0
        for _, row in ipairs(list or {}) do
            if row.fits and isAF[row.entry.id] then
                n = n + 1
            end
        end

        return n
    end

    switches(0, 0)
    check(offered(19, 75) == 0 and offered(20, 75) == 0 and offered(21, 75) == 0 and offered(22, 75) == 0, 'switches off: nothing of the four jobs is offered')
    local war = offered(1, 75)
    switches(1, 1)
    check(offered(1, 75) == 0 and war == 0, 'a Warrior mate is offered none of these pieces', offered(1, 75))
    check(offered(19, 75) == 11, 'a Dancer mate: both cuts of five pieces and the War Hoop', offered(19, 75))
    check(offered(20, 75) == 5, 'a Scholar mate: five pieces', offered(20, 75))
    check(offered(21, 75) == 8, 'a Geomancer mate: five pieces, the wand and two bells', offered(21, 75))
    check(offered(22, 75) == 6, 'a Rune Fencer mate: five pieces and the sword', offered(22, 75))
    check(offered(22, 39) == 0 and offered(22, 40) == 1, 'by level: the Beorc Sword from 40')
    local e = R.entry(24352)
    check(e ~= nil and e.tier == 'bh' and e.level == 60 and R.price(e) == 30000, 'the Geomancer\'s Tunic: with any Borghertz quest, 30,000 gil')
    switches(1, 0)
    check(offered(19, 75) == 11 and offered(21, 75) == 0, 'only Scholar and Dancer on: only theirs')
    switches(0, 0)
    R.optionalRows()
    local now = 0
    for _ in pairs(R.data) do
        now = now + 1
    end

    check(now <= eraRows, 'switches off again: the rows are gone', now - eraRows)
end

-- ---------------------------------------------------------------- AF quests with a mate, spells without a scroll
do
    local list = dofile(ROOT .. '/modules/custom/lua/af_quest_list.lua')
    local have = {}
    for _, path in ipairs(list) do
        have[path] = true
        local f = io.open(ROOT .. '/' .. path .. '.lua')
        check(f ~= nil, 'the listed quest file is there: ' .. path)
        if f then
            f:close()
        end
    end

    for _, name in ipairs({ 'Dancer', 'Scholar', 'Geomancer', 'Rune_Fencer' }) do
        check(have['scripts/quests/hiddenQuests/Optional_Hands_' .. name], 'a called mate\'s job counts for the ' .. name .. ' artifact road')
    end

    local locked = read('modules/custom/lua/squad_spells_locked.lua')
    check(locked:find('scrollTeaches(id) and not optionalOwnSpell(id)', 1, true) ~= nil, 'no "needs the scroll" line for an optional job\'s own spell')
    check(locked:find('optionalOwnSpell(s.id) or unlocks', 1, true) ~= nil, 'the level-up line names an optional job\'s own spell')
    local gs = read('modules/custom/lua/gambits_squad.lua')
    check(gs:find("character == nil and G.optionalOwnSpell(id)", 1, true) ~= nil, 'the rule editor shows a Classic mate its own spells as known')
    local cpp = read('src/map/utils/trustutils.cpp')
    local _, uses = cpp:gsub('optionalOwn%(', '')
    check(uses >= 3, 'the Classic mate\'s spell list has the same rule in its three places', uses)
    local own = dofile(ROOT .. '/modules/custom/lua/optional_jobs_spells_data.lua')
    local n = 0
    for _, rows in pairs(own) do
        n = n + #rows
    end

    check(n >= 78, 'the own spells are listed', n)
end

-- ---------------------------------------------------------------- lines, merits, Maat
do
    check(read('modules/custom/lua/squad_shell.lua'):find("[19] = 'rogue', [20] = 'mage', [21] = 'mage', [22] = 'fighter'", 1, true) ~= nil, 'linkshell lines for the four jobs')
    check(read('modules/custom/lua/squad_pack.lua'):find("[22] = 'tank', [20] = 'healer', [21] = 'support'", 1, true) ~= nil, 'pack roles for the four jobs')
    local merits = read('modules/custom/data/optional_jobs/merits.yaml')
    for _, group in ipairs({ 'geo_group_1', 'geo_group_2', 'run_group_1', 'run_group_2' }) do
        local max = merits:match(group .. ':%s*\n%s*max_upgrades: (%d+)')
        check(tonumber(max) ~= nil and tonumber(max) > 0, group .. ' can be upgraded', max)
    end

    local era = read('modules/era/data/merits.yaml')
    check(era:find('geo_group_1:%s*\n%s*max_upgrades: 0') ~= nil, 'the era patch still closes them (ours is laid over it)')
    local init = read('modules/init.txt')
    local eraAt, ourAt = init:find('\nera/data\r?\n'), init:find('\ncustom/data/optional_jobs', 1, true)
    check(eraAt ~= nil and ourAt ~= nil and ourAt > eraAt, 'our data patch loads after the era\'s')

    local quest = read('scripts/quests/jeuno/LB05_1_Shattering_Stars.lua')
    check(quest:find('player:getMainJob() <= 15', 1, true) == nil, 'Maat no longer asks for jobs 1-15 only')
    check(quest:find('[xi.job.DNC] = xi.job.THF', 1, true) ~= nil and quest:find('[xi.job.RUN] = xi.job.PLD', 1, true) ~= nil, 'each optional job takes an era job\'s trial')
    for _, pair in ipairs({ { 'Waughroon_Shrine/shattering_stars_thf', 'THF' }, { 'Horlais_Peak/shattering_stars_blm', 'BLM' },
        { 'Waughroon_Shrine/shattering_stars_rdm', 'RDM' }, { 'QuBia_Arena/shattering_stars_pld', 'PLD' } }) do
        check(read('scripts/battlefields/' .. pair[1] .. '.lua'):find('xi.maatTrial.fits(player, xi.job.' .. pair[2] .. ')', 1, true) ~= nil,
            'the ' .. pair[2] .. ' trial lets its optional job in')
    end
end

-- ---------------------------------------------------------------- with the switches off nothing of the jobs shows (review, 2026-12-28)
do
    local keep = read('modules/custom/lua/bots_live_keep.lua')
    check(keep:find('for job in pairs(JOB_ID) do', 1, true) == nil, 'the bots\' levelling-gear rule does not walk every named job (the optional ones only while open)')
    local gs = read('modules/custom/lua/gambits_squad.lua')
    check(gs:find("G.OPTIONAL_JOB_CONDS = { NO_SAMBA = 19, NO_MAX_RUNE = 22, HAS_RUNES = 22, NO_RUNE_FOR_CAST = 22, PET_FAR_FROM_ENEMY = 21 }", 1, true) ~= nil
        and gs:find('not G.optionalJobOpen(G.OPTIONAL_JOB_CONDS[name])', 1, true) ~= nil, 'the editor is told an optional job\'s conditions only while the job is open')
    check(gs:find('G.optionalJobOpen(22) and', 1, true) ~= nil and gs:find('if G.optionalJobOpen(21) and R ~= nil', 1, true) ~= nil,
        'the capability words rune1 and optjobs1 follow the Geomancer and Rune Fencer switch')
    local squad = read('modules/custom/lua/squad.lua')
    check(squad:find('open           = function() return false end', 1, true) == nil, 'without squad_optional_jobs.lua the era\'s jobs stay open')
    local bytes = read('modules/custom/lua/af_quest_list.lua')
    check(bytes:sub(1, 3) == '\239\187\191', 'af_quest_list.lua keeps its byte order mark')
end

print(string.format('optional jobs gaps: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
