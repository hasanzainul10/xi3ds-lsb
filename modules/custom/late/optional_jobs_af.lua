-----------------------------------
-- Optional jobs (2026-12-26): !af tells a Dancer, Scholar, Geomancer or Rune Fencer where its armour comes from.
--
-- The owner: "players will be frustrated if there is no info": for every other job there are wikis, and these four have
-- their artifact, relic and +1 armour from places only this server knows. Their Borghertz quest has no entry in the quest
-- log either. !af is that entry: where you are on the way to the hands, which coffers still hold a piece for you, and
-- where the relic and the +1 come from. Everything is read from the tables that hand the armour out
-- (optional_jobs_artifact.lua, optional_jobs_relic.lua, optional_jobs_limbus.lua), so it cannot say something else.
-- At level 50 on one of the jobs a line in the chat points to Guslam and to !af.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local optionalJobs = require('modules/custom/lua/squad_optional_jobs')
local A            = require('modules/custom/lua/optional_jobs_artifact')

local m = Module:new('optional_jobs_af')

xi = xi or {}
xi.optionalAf = xi.optionalAf or {}

local TITLES   = { [xi.job.DNC] = 'Dancer', [xi.job.SCH] = 'Scholar', [xi.job.GEO] = 'Geomancer', [xi.job.RUN] = 'Rune Fencer' }
local MATERIAL = { [xi.job.DNC] = 'a Square of Filet Lace and a Gold Stud', [xi.job.SCH] = 'a Square of Brilliantine and an Electrum Stud' }
MATERIAL[xi.job.RUN] = MATERIAL[xi.job.DNC]
MATERIAL[xi.job.GEO] = MATERIAL[xi.job.SCH]

local function say(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

-- The lines of the status, for the player's main job (a table of strings)
xi.optionalAf.lines = function(player)
    local job = player:getMainJob()
    local row = A.JOBS[job]
    if row == nil or not optionalJobs.open(job) then
        -- (not on one of the jobs: how to become one, where that is still open to this character)
        local unlock = rawget(xi, 'optionalUnlock')
        local lines  = type(unlock) == 'table' and unlock.lines(player) or {}
        if #lines == 0 then
            lines[1] = '!af is for a Dancer, Scholar, Geomancer or Rune Fencer, on a world that has the job switched on. Change to the job first.'
        else
            lines[#lines + 1] = 'On one of these jobs, !af shows where its armour comes from.'
        end

        return xi.optionalAf.wrap(lines)
    end

    local lines = { string.format('%s armour:', TITLES[job]) }
    local stage = A.var(player, job, 'Stage')
    local prog  = A.var(player, job, 'Prog')
    local zone  = A.ZONE_NAMES[row.gauntlets]

    -- the weapon
    if row.weapon ~= nil and A.var(player, job, 'Weapon') == 0 then
        lines[#lines + 1] = player:getMainLvl() < A.WEAPON_LEVEL and string.format('Weapon: reach level %d, then talk to Guslam in Upper Jeuno.', A.WEAPON_LEVEL)
            or 'Weapon: talk to Guslam in Upper Jeuno.'
    end

    -- the hands
    if stage == A.STAGE_DONE then
        lines[#lines + 1] = 'Hands: you have them from Borghertz.'
    elseif stage == A.STAGE_NONE then
        lines[#lines + 1] = player:getMainLvl() < 50 and 'Hands: reach level 50, then talk to Guslam in Upper Jeuno.'
            or 'Hands: talk to Guslam in Upper Jeuno.'
    elseif not player:hasKeyItem(xi.keyItem.OLD_GAUNTLETS) then
        lines[#lines + 1] = string.format('Hands: find the Old Gauntlets in a treasure coffer in %s (trade it the coffer key).', zone)
    elseif prog == 0 then
        lines[#lines + 1] = 'Hands: show Guslam in Upper Jeuno the Old Gauntlets.'
    elseif prog == 3 then
        lines[#lines + 1] = 'Hands: Borghertz waits at the ??? in Port Jeuno.'
    elseif not player:hasKeyItem(xi.keyItem.SHADOW_FLAMES) then
        lines[#lines + 1] = prog == 4 and 'Hands: examine the Torch in Castle Zvahl Baileys and defeat the Dark Spark.'
            or 'Hands: examine the Torch in Castle Zvahl Baileys again for the Shadow Flames.'
    else
        lines[#lines + 1] = 'Hands: bring the Shadow Flames to Borghertz at the ??? in Port Jeuno.'
    end

    -- the coffers
    if stage == A.STAGE_NONE then
        lines[#lines + 1] = 'The other four pieces lie in treasure coffers once Guslam has given you the task.'
    end

    local left, done = {}, {}
    for n, coffer in ipairs(row.coffers) do
        local have = stage ~= A.STAGE_NONE and bit.band(A.var(player, job, 'Coffers'), bit.lshift(1, n)) ~= 0
        local text = string.format('%s %s', A.COFFER_SLOTS[n], A.ZONE_NAMES[coffer[1]])
        if have then
            done[#done + 1] = A.COFFER_SLOTS[n]
        else
            left[#left + 1] = text
        end
    end

    if #left > 0 then
        lines[#lines + 1] = 'Coffers: ' .. table.concat(left, ', ') .. '.'
    end

    if #done > 0 then
        lines[#lines + 1] = 'Found already: ' .. table.concat(done, ', ') .. '.'
    end

    if job == xi.job.DNC then
        lines[#lines + 1] = 'The pieces are cut for men or for women. For a squad mate of the other kind, trade Guslam the piece: he gives its twin.'
    end

    -- relic and +1
    local relic = rawget(xi, 'optionalRelic')
    if type(relic) == 'table' and type(relic.areasOf) == 'function' then
        local parts, areas = {}, relic.areasOf(job)
        for _, slot in ipairs({ 'head', 'body', 'hands', 'legs', 'feet' }) do
            if areas[slot] then
                parts[#parts + 1] = string.format('%s %s', slot, table.concat(areas[slot], ' / '):gsub('Dynamis %- ', ''))
            end
        end

        lines[#lines + 1] = 'Relic armour (Dynamis, a rare drop from any monster): ' .. table.concat(parts, ', ') .. '.'
    end

    lines[#lines + 1] = 'Relic +1: Sagheera, for the relic piece, its -1 piece (Dynamis: head Valkurm, hands Buburimu, feet Qufim, legs and body Tavnazia), ' ..
        'the material she names and Dynamis currency.' .. ((job == xi.job.GEO or job == xi.job.RUN) and string.format(' Your pieces take the %s -1 pieces.', job == xi.job.GEO and 'Argute' or 'Etoile') or '')
    -- (2026-12-26) the Geomancer's relic weapon
    local chains = rawget(xi, 'optionalRelicWeapon')
    for _, first in ipairs(type(relic) == 'table' and type(relic.WEAPONS) == 'table' and relic.WEAPONS or {}) do
        local chain = type(chains) == 'table' and type(chains.CHAINS) == 'table' and chains.CHAINS[job] or nil
        if first.job == job and chain ~= nil then
            lines[#lines + 1] = string.format('Relic weapon (%s): a %s is a very rare drop in %s. Switchstix in Castle Zvahl Baileys works it up in three steps ' ..
                '(he says what he wants for each); the last step is at %s.', chain.last, chain.first, first.area, chain.place)
        end
    end

    -- (2026-12-26) the Geomancer's second bell
    if row.bell ~= nil and A.var(player, job, 'Bell') == 0 then
        lines[#lines + 1] = player:getMainLvl() < A.BELL_LEVEL and string.format('Bell: reach level %d, then talk to Guslam in Upper Jeuno.', A.BELL_LEVEL)
            or 'Bell: talk to Guslam in Upper Jeuno.'
    end

    lines[#lines + 1] = string.format('Artifact +1: trade Sagheera in Port Jeuno the piece, %s (Temenos and Apollyon) and the material she names, with Ancient Beastcoins stored.',
        MATERIAL[job])

    return xi.optionalAf.wrap(lines)
end

-- A chat line holds about 150 bytes: a longer one goes on in the next line, broken at a space
xi.optionalAf.WIDTH = 120
xi.optionalAf.wrap = function(lines)
    local out = {}
    for _, line in ipairs(lines) do
        while #line > xi.optionalAf.WIDTH do
            local cut = xi.optionalAf.WIDTH
            while cut > 40 and line:sub(cut, cut) ~= ' ' do
                cut = cut - 1
            end

            out[#out + 1] = line:sub(1, cut - 1)
            line = '  ' .. line:sub(cut + 1)
        end

        out[#out + 1] = line
    end

    return out
end

local command = {}
command.cmdprops = { permission = 0, parameters = '' } -- every player, about their own character

command.onTrigger = function(player)
    for _, line in ipairs(xi.optionalAf.lines(player)) do
        say(player, line)
    end
end

xi.module.registerCommand('af', command)

-- Level 50 on one of the jobs: where to go
m:addOverride('xi.player.onPlayerLevelUp', function(player)
    local ok, err = pcall(function()
        local job = player:getMainJob()
        if A.JOBS[job] ~= nil and optionalJobs.open(job) and player:getMainLvl() == 50 and A.var(player, job, 'Stage') == A.STAGE_NONE then
            say(player, string.format('Your %s armour: Guslam in Upper Jeuno has a task for you now. !af shows the way at any time.', TITLES[job]))
        end
    end)

    if not ok then
        print('[optional_jobs_af] ' .. tostring(err))
    end

    return super(player)
end)

return m