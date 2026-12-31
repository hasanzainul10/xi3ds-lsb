-----------------------------------
-- Shattering Stars
-----------------------------------
-- Log ID: 3, Quest ID: 132
-- Maat : !pos 8 3 118 243
-----------------------------------
local ruludeID = zones[xi.zone.RULUDE_GARDENS]
-----------------------------------

local quest = Quest:new(xi.questLog.JEUNO, xi.quest.id.jeuno.SHATTERING_STARS)

-- XI: Forever Offline (2026-12-28, optional jobs; the owner: "Maat") Dancer, Scholar, Geomancer and Rune Fencer had no
-- way past level 70 on their own job: this quest took jobs 1-15 only and their own limit break quests are not in this
-- world. While its switch is on, each of the four takes the trial of the era job nearest to it: the same testimony,
-- the same burning circle, the same Maat. xi.maatTrial is asked by the four battlefields too.
xi.maatTrial = xi.maatTrial or {}
xi.maatTrial.OPTIONAL =
{
    [xi.job.DNC] = xi.job.THF, -- Waughroon Shrine
    [xi.job.SCH] = xi.job.BLM, -- Horlais Peak
    [xi.job.GEO] = xi.job.RDM, -- Waughroon Shrine
    [xi.job.RUN] = xi.job.PLD, -- Qu'Bia Arena
}

-- the era job (1-15) whose trial this job takes; nil = none (Blue Mage, Corsair and Puppetmaster have quests of their own)
xi.maatTrial.jobFor = function(job)
    if job >= 1 and job <= 15 then
        return job
    end

    local as = xi.maatTrial.OPTIONAL[job]
    if as == nil then
        return nil
    end

    local ok, optionalJobs = pcall(require, 'modules/custom/lua/squad_optional_jobs')
    if ok and type(optionalJobs) == 'table' and optionalJobs.open(job) then
        return as
    end

    return nil
end

-- may this player enter the Maat fight of `trialJob` (a battlefield's own job)?
xi.maatTrial.fits = function(player, trialJob)
    return xi.maatTrial.jobFor(player:getMainJob()) == trialJob
end

local trialNames = { [xi.job.THF] = 'Thief', [xi.job.BLM] = 'Black Mage', [xi.job.RDM] = 'Red Mage', [xi.job.PLD] = 'Paladin' }

local function trialJob(player)
    return xi.maatTrial.jobFor(player:getMainJob())
end

-- one line for a player on an optional job: which testimony Maat takes
local function tellTrial(player)
    local job = player:getMainJob()
    local as  = xi.maatTrial.OPTIONAL[job]
    if as ~= nil and trialJob(player) == as then
        player:printToPlayer(string.format('Maat tests you as he tests a %s: bring him a %s\'s Testimony.', trialNames[as], trialNames[as]), xi.msg.channel.SYSTEM_3)
    end
end

quest.reward =
{
    title    = xi.title.STAR_BREAKER,
}

local maatBattlefieldIds =
{
    [xi.zone.BALGAS_DAIS]        = { 101, 102, 103 },
    [xi.zone.CHAMBER_OF_ORACLES] = { 194, 195, 196 },
    [xi.zone.HORLAIS_PEAK]       = {   5,   6,   7 },
    [xi.zone.QUBIA_ARENA]        = { 517, 518, 519 },
    [xi.zone.WAUGHROON_SHRINE]   = {  70,  71,  72 },
}

local maatBattlefieldZone =
{
    onEventFinish =
    {
        [32001] = function(player, csid, option, npc)
            local battlefieldWin = player:getLocalVar('battlefieldWin')

            for _, battlefieldId in ipairs(maatBattlefieldIds[player:getZoneID()]) do
                if battlefieldWin == battlefieldId then
                    local jobId        = player:getMainJob()
                    local maatsCapMask = player:getCharVar('maatsCap')

                    if player:getQuestStatus(xi.questLog.JEUNO, xi.quest.id.jeuno.SHATTERING_STARS) == xi.questStatus.QUEST_ACCEPTED then
                        npcUtil.giveItem(player, xi.item.SCROLL_OF_INSTANT_WARP)
                        quest:setVar(player, 'Prog', jobId)
                    end

                    if not utils.mask.getBit(maatsCapMask, jobId - 1) then
                        player:setCharVar('maatsCap', utils.mask.setBit(maatsCapMask, jobId - 1, true))
                    end

                    player:addTitle(xi.title.MAAT_MASHER)
                end
            end
        end,
    },
}

quest.sections =
{
    -- Section: Quest available.
    {
        check = function(player, status, vars)
            return status == xi.questStatus.QUEST_AVAILABLE and
                trialJob(player) ~= nil and -- Only the "old" jobs may start this quest (and the optional jobs, see xi.maatTrial).
                player:getMainLvl() >= 66 and
                player:getLevelCap() == 70 and
                xi.settings.main.MAX_LEVEL >= 75
        end,

        [xi.zone.RULUDE_GARDENS] =
        {
            ['Maat'] =
            {
                onTrigger = function(player, npc)
                    tellTrial(player)
                    return quest:progressEvent(92, trialJob(player))
                end,
            },

            onEventFinish =
            {
                [92] = function(player, csid, option, npc)
                    quest:begin(player)
                end,
            },
        },
    },

    -- Section: Quest accepted.
    {
        check = function(player, status, vars)
            return status == xi.questStatus.QUEST_ACCEPTED and
                trialJob(player) ~= nil and
                player:getMainLvl() >= 66
        end,

        [xi.zone.RULUDE_GARDENS] =
        {
            ['Maat'] =
            {
                onTrade = function(player, npc, trade)
                    local playerJob       = trialJob(player)
                    local properTestimony = xi.item.WARRIORS_TESTIMONY + playerJob - 1

                    if
                        trade:getItemQty(properTestimony) > 0 and
                        quest:getVar(player, 'Prog') == 0
                    then
                        return quest:progressEvent(64, playerJob)
                    end
                end,

                onTrigger = function(player, npc)
                    local playerJob = trialJob(player)

                    if quest:getVar(player, 'Prog') >= 1 then
                        return quest:progressEvent(93) -- Complete quest.
                    elseif quest:getVar(player, 'tradedTestimony') == 0 then
                        tellTrial(player)
                        return quest:event(91, playerJob) -- Testimony never traded.
                    else
                        return quest:event(63, playerJob) -- Testimony traded at least once.
                    end
                end,
            },

            onEventFinish =
            {
                [64] = function(player, csid, option, npc)
                    quest:setVar(player, 'tradedTestimony', 1)

                    -- Accept teleport.
                    if option == 1 then
                        local mJob = trialJob(player)
                        if mJob == xi.job.MNK or mJob == xi.job.WHM or mJob == xi.job.SMN then
                            player:setPos(299.316, -123.591, 353.760, 66, 146)
                        elseif mJob == xi.job.WAR or mJob == xi.job.BLM or mJob == xi.job.RNG then
                            player:setPos(-511.459, 159.004, -210.543, 10, 139)
                        elseif mJob == xi.job.PLD or mJob == xi.job.DRK or mJob == xi.job.BRD then
                            player:setPos(-225.146, -24.250, 20.057, 255, 206)
                        elseif mJob == xi.job.RDM or mJob == xi.job.THF or mJob == xi.job.BST then
                            player:setPos(-349.899, 104.213, -260.150, 0, 144)
                        elseif mJob == xi.job.SAM or mJob == xi.job.NIN or mJob == xi.job.DRG then
                            player:setPos(-220.084, -0.645, 4.442, 191, 168)
                        end
                    end
                end,

                [93] = function(player, csid, option, npc)
                    if quest:complete(player) then
                        player:setLevelCap(75)
                        player:messageSpecial(ruludeID.text.YOUR_LEVEL_LIMIT_IS_NOW_75)
                    end
                end,
            },
        },
    },

    {
        check = function(player, status, vars)
            return status >= xi.questStatus.QUEST_ACCEPTED and
                trialJob(player) ~= nil and
                player:getMainLvl() >= 66
        end,

        [xi.zone.BALGAS_DAIS]        = maatBattlefieldZone,
        [xi.zone.CHAMBER_OF_ORACLES] = maatBattlefieldZone,
        [xi.zone.HORLAIS_PEAK]       = maatBattlefieldZone,
        [xi.zone.QUBIA_ARENA]        = maatBattlefieldZone,
        [xi.zone.WAUGHROON_SHRINE]   = maatBattlefieldZone,
    },
}

return quest
