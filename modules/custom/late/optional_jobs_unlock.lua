-----------------------------------
-- Optional jobs (2026-12-26): how a player becomes a Dancer, Scholar, Geomancer or Rune Fencer, and learns their spells.
--
-- The real unlock quests run in areas this server keeps closed (the Crystal War, Adoulin). The owner: "the quests need
-- not be advanced". So: at level 30 (the level of the other extra jobs) trade Guslam in Upper Jeuno - the one who also
-- sends these jobs to Borghertz for their armour - what he asks for the job:
--   Dancer        4 Giant Bird Feathers
--   Scholar      12 Sheets of Parchment
--   Geomancer     1 Petrified Log          (the real quest asks for one too) - and he hands over a Matre Bell
--   Rune Fencer   1 Mythril Ingot
-- Only while the job's switch is on. Nothing is said in a cutscene: Guslam's words come as chat lines.
--
-- Spells. The spells only these jobs cast (helices, storms and Klimaform; every Indi and Geo spell and the Geomancer's
-- -ra spells; Foil) are sold in the same closed areas. They are learned at their level instead: when the level is
-- reached, and at every login or area change on the job (optional_jobs_spells_data.lua, made from data/spells.yaml).
-- Spells these jobs share with the era's jobs come from the usual scrolls.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local optionalJobs = require('modules/custom/lua/squad_optional_jobs')

local m = Module:new('optional_jobs_unlock')

xi = xi or {}
xi.optionalUnlock = xi.optionalUnlock or {}

xi.optionalUnlock.LEVEL = 30

-- job -> what Guslam asks, and what he gives with the job
xi.optionalUnlock.JOBS =
{
    { job = xi.job.DNC, title = 'Dancer',      trade = { { xi.item.GIANT_BIRD_FEATHER, 4 } },  words = '4 Giant Bird Feathers' },
    { job = xi.job.SCH, title = 'Scholar',     trade = { { xi.item.SHEET_OF_PARCHMENT, 12 } }, words = '12 Sheets of Parchment' },
    { job = xi.job.GEO, title = 'Geomancer',   trade = { { xi.item.PETRIFIED_LOG, 1 } },       words = 'a Petrified Log', gift = xi.item.MATRE_BELL },
    { job = xi.job.RUN, title = 'Rune Fencer', trade = { { xi.item.MYTHRIL_INGOT, 1 } },       words = 'a Mythril Ingot' },
}

local function say(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

-- (2026-12-27, Hurami: "make sure era + characters can play the new sch dnc run and geo additions") An Era+ character
-- can take these jobs like any other; a plain Era character keeps the era's 18, also in a world with the switch on.
xi.optionalUnlock.closedTo = function(player)
    local hc = rawget(xi, 'hardcore')
    return type(hc) == 'table' and hc.mode ~= nil and hc.ERA ~= nil and
        hc.mode(player) == hc.ERA and not (hc.eraPlus ~= nil and hc.eraPlus(player))
end

-- What a player can still become here: lines for !af
xi.optionalUnlock.lines = function(player)
    local lines = {}
    if xi.optionalUnlock.closedTo(player) then
        return lines
    end

    for _, row in ipairs(xi.optionalUnlock.JOBS) do
        if optionalJobs.open(row.job) and not player:hasJob(row.job) then
            lines[#lines + 1] = string.format('To become a %s: from level %d, trade Guslam in Upper Jeuno %s.', row.title, xi.optionalUnlock.LEVEL, row.words)
        end
    end

    return lines
end

-- (2026-12-26, the owner: "this must be fixed, but how?") A Dancer's artifact armour comes in two cuts, one for men and
-- one for women, as two different items; the coffers and Borghertz give the cut of the PLAYER. A Dancer squad mate of
-- the other kind could not wear it. Guslam changes a piece for the other cut: trade him the one piece, artifact or
-- artifact +1, and he hands back its twin. (Relic armour has one cut.)
-- the women's piece; the men's is the item before it
xi.optionalUnlock.DANCER_TWINS =
{
    xi.item.DANCERS_TIARA_F, xi.item.DANCERS_CASAQUE_F, xi.item.DANCERS_BANGLES_F, xi.item.DANCERS_TIGHTS_F, xi.item.DANCERS_TOE_SHOES_F,
    xi.item.DANCERS_TIARA_F_P1, xi.item.DANCERS_CASAQUE_F_P1, xi.item.DANCERS_BANGLES_F_P1, xi.item.DANCERS_TIGHTS_F_P1, xi.item.DANCERS_TOE_SHOES_F_P1,
}

local function dancerTwin(trade)
    if trade:getItemCount() ~= 1 then
        return nil
    end

    for _, women in ipairs(xi.optionalUnlock.DANCER_TWINS) do
        -- (npcUtil's check also marks the piece as taken: confirmTrade removes only what was marked)
        if npcUtil.tradeHasExactly(trade, { women }) then
            return women, women - 1
        elseif npcUtil.tradeHasExactly(trade, { women - 1 }) then
            return women - 1, women
        end
    end

    return nil
end

-- Whether Guslam has anything to do with this player's trades at all
xi.optionalUnlock.busy = function(player)
    return optionalJobs.open(xi.job.DNC) or #xi.optionalUnlock.lines(player) > 0
end

-- Guslam is handed something: true when it was one of the jobs' trades (taken or not)
xi.optionalUnlock.onTrade = function(player, npc, trade)
    if optionalJobs.open(xi.job.DNC) then
        local given, twin = dancerTwin(trade)
        if given ~= nil then
            -- (the piece handed over makes the room for its twin)
            player:confirmTrade()
            if npcUtil.giveItem(player, twin) then
                say(player, 'Guslam : The other cut? There. They are the same piece in all but the fit.')
            else
                npcUtil.giveItem(player, given)
            end

            return true
        end
    end

    if xi.optionalUnlock.closedTo(player) then
        return false
    end

    for _, row in ipairs(xi.optionalUnlock.JOBS) do
        if optionalJobs.open(row.job) and npcUtil.tradeHasExactly(trade, row.trade) then
            if player:hasJob(row.job) then
                say(player, string.format('Guslam : You are a %s already.', row.title))
            elseif player:getMainLvl() < xi.optionalUnlock.LEVEL then
                say(player, string.format('Guslam : Come back when you have reached level %d.', xi.optionalUnlock.LEVEL))
            elseif row.gift ~= nil and player:getFreeSlotsCount() == 0 then
                say(player, 'Guslam : Make room in your bags first.')
            else
                player:confirmTrade()
                player:unlockJob(row.job)
                if row.gift ~= nil then
                    npcUtil.giveItem(player, row.gift)
                end

                say(player, string.format('Guslam : That will do. You may now become a %s.', row.title))
                say(player, string.format('You can now become a %s! (!af shows where its armour comes from.)', row.title))
            end

            return true
        end
    end

    return false
end

-- (Guslam has no script file of his own: the trade reaches this through the hidden quest
-- scripts/quests/hiddenQuests/Optional_Jobs_Unlock.lua)

-----------------------------------
-- Spells
-----------------------------------
local SPELLS = require('modules/custom/lua/optional_jobs_spells_data')

-- Teaches the main job's own spells up to its level, and the support job's up to the support job's level (a White Mage
-- with a Scholar support job casts its helices too). Returns how many were new.
xi.optionalUnlock.teach = function(player, quiet)
    local new = 0
    for _, pair in ipairs({ { player:getMainJob(), player:getMainLvl() }, { player:getSubJob(), player:getSubLvl() } }) do
        local list = SPELLS[pair[1]]
        if list ~= nil and optionalJobs.open(pair[1]) then
            for _, row in ipairs(list) do
                if row[1] <= pair[2] and not player:hasSpell(row[2]) then
                    player:addSpell(row[2], { silentLog = quiet == true })
                    new = new + 1
                end
            end
        end
    end

    return new
end
local function teachSafely(player, quiet)
    local ok, err = pcall(xi.optionalUnlock.teach, player, quiet)
    if not ok then
        print('[optional_jobs_unlock] ' .. tostring(err))
    end
end

m:addOverride('xi.player.onPlayerLevelUp', function(player)
    teachSafely(player, false)

    return super(player)
end)

-- (2026-12-28) A Geomancer whose handbell is gone (dropped, sold): Guslam gave one with the job and never again, and
-- without a bell the auras work at half skill. On the job, with no Matre Bell and no Filiae Bell anywhere: one more.
xi.optionalUnlock.bellAgain = function(player)
    if
        player:getMainJob() ~= xi.job.GEO or
        not optionalJobs.open(xi.job.GEO) or
        player:hasItem(xi.item.MATRE_BELL) or
        player:hasItem(21461) or -- Filiae Bell
        player:getFreeSlotsCount() == 0
    then
        return false
    end

    if player:addItem(xi.item.MATRE_BELL) then
        say(player, 'A Matre Bell lies in your bag: a Geomancer needs a handbell in the ranged slot.')
        return true
    end

    return false
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    teachSafely(player, true)
    pcall(xi.optionalUnlock.bellAgain, player)

    return super(player, firstLogin, zoning)
end)

return m