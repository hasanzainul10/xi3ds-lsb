-----------------------------------
-- Optional jobs (2026-12-26): artifact armour for Dancer, Scholar, Geomancer and Rune Fencer.
--
-- The owner: "Borghertz's Hands, then the rest from coffers". The game's quest log has no Borghertz quest for these jobs,
-- so each is a hidden quest (no log entry) that walks the same road as the fifteen real ones:
--   Guslam (Upper Jeuno), on the job at level 50 -> the Old Gauntlets from a coffer -> Guslam again -> Borghertz at the
--   ??? in Port Jeuno -> the Dark Spark at the Torch in Castle Zvahl Baileys -> the Shadow Flames -> Borghertz: the hands.
-- (The talks with Deadly Minnow and Yin Pocanakhu are left out, as the game does from the second Borghertz quest on.)
-- From the moment the quest is taken, four coffers hold the other four pieces for that job, one each.
-- Only while the job's switch is on (main.ENABLE_SCH_DNC, main.ENABLE_GEO_RUN): squad_optional_jobs.lua.
--
-- Used by scripts/quests/hiddenQuests/Optional_Hands_<job>.lua. An item given as a function gets the player (a Dancer's
-- pieces differ for men and women).
-----------------------------------
local optionalJobs = require('modules/custom/lua/squad_optional_jobs')

local A = {}

-- job -> the zone of the Old Gauntlets, the hands, and the four coffers { zone, item }
local function dancer(femaleId)
    return function(player)
        return femaleId - player:getGender()
    end
end

A.JOBS =
{
    [xi.job.DNC] =
    {
        name      = 'Dancer',
        weapon    = xi.item.WAR_HOOP,
        gauntlets = xi.zone.GARLAIGE_CITADEL,
        hands     = dancer(xi.item.DANCERS_BANGLES_F),
        coffers   =
        {
            { xi.zone.CRAWLERS_NEST,       dancer(xi.item.DANCERS_TOE_SHOES_F) },
            { xi.zone.CASTLE_OZTROJA,      dancer(xi.item.DANCERS_TIARA_F)     },
            { xi.zone.TEMPLE_OF_UGGALEPIH, dancer(xi.item.DANCERS_TIGHTS_F)    },
            { xi.zone.IFRITS_CAULDRON,     dancer(xi.item.DANCERS_CASAQUE_F)   },
        },
    },
    [xi.job.SCH] =
    {
        name      = 'Scholar',
        gauntlets = xi.zone.THE_ELDIEME_NECROPOLIS,
        hands     = xi.item.SCHOLARS_BRACERS,
        coffers   =
        {
            { xi.zone.GARLAIGE_CITADEL,     xi.item.SCHOLARS_LOAFERS     },
            { xi.zone.BEADEAUX,             xi.item.SCHOLARS_MORTARBOARD },
            { xi.zone.CASTLE_ZVAHL_BAILEYS, xi.item.SCHOLARS_PANTS       },
            { xi.zone.TORAIMARAI_CANAL,     xi.item.SCHOLARS_GOWN        },
        },
    },
    -- (the custom pieces of modules/custom/sql/optional_jobs_gear.sql: no names in the item list)
    [xi.job.GEO] =
    {
        name      = 'Geomancer',
        weapon    = 21124, -- Dowser's Wand (level 40 here: optional_jobs_gear.sql)
        bell      = 21461, -- Filiae Bell (level 70 here: MP +30, Handbell skill +15)
        gauntlets = xi.zone.CRAWLERS_NEST,
        hands     = 24348, -- Geomancer's Mitaines
        coffers   =
        {
            { xi.zone.THE_ELDIEME_NECROPOLIS, 24349 }, -- Sandals
            { xi.zone.MONASTIC_CAVERN,        24350 }, -- Galero
            { xi.zone.QUICKSAND_CAVES,        24351 }, -- Pants
            { xi.zone.KUFTAL_TUNNEL,          24352 }, -- Tunic
        },
    },
    [xi.job.RUN] =
    {
        name      = 'RuneFencer',
        weapon    = xi.item.BEORC_SWORD, -- (level 40 here: optional_jobs_gear.sql)
        gauntlets = xi.zone.CASTLE_OZTROJA,
        hands     = 24363, -- Runeist's Mitons
        coffers   =
        {
            { xi.zone.BEADEAUX,             24365 }, -- Bottes
            { xi.zone.CASTLE_ZVAHL_BAILEYS, 24364 }, -- Bandeau
            { xi.zone.SEA_SERPENT_GROTTO,   24366 }, -- Trousers
            { xi.zone.THE_BOYAHDA_TREE,     24367 }, -- Coat
        },
    },
}

-- For the player's status (!af): the areas by name, and the coffers' pieces in the order of the lists above
A.ZONE_NAMES =
{
    [xi.zone.GARLAIGE_CITADEL]       = 'Garlaige Citadel',     [xi.zone.THE_ELDIEME_NECROPOLIS] = 'The Eldieme Necropolis',
    [xi.zone.CRAWLERS_NEST]          = 'Crawlers\' Nest',      [xi.zone.CASTLE_OZTROJA]         = 'Castle Oztroja',
    [xi.zone.TEMPLE_OF_UGGALEPIH]    = 'Temple of Uggalepih',  [xi.zone.IFRITS_CAULDRON]        = 'Ifrit\'s Cauldron',
    [xi.zone.BEADEAUX]               = 'Beadeaux',             [xi.zone.CASTLE_ZVAHL_BAILEYS]   = 'Castle Zvahl Baileys',
    [xi.zone.TORAIMARAI_CANAL]       = 'Toraimarai Canal',     [xi.zone.MONASTIC_CAVERN]        = 'Monastic Cavern',
    [xi.zone.QUICKSAND_CAVES]        = 'Quicksand Caves',      [xi.zone.KUFTAL_TUNNEL]          = 'Kuftal Tunnel',
    [xi.zone.SEA_SERPENT_GROTTO]     = 'Sea Serpent Grotto',   [xi.zone.THE_BOYAHDA_TREE]       = 'The Boyahda Tree',
}
A.COFFER_SLOTS = { 'feet', 'head', 'legs', 'body' }
A.WEAPON_LEVEL = 40
A.BELL_LEVEL   = 70 -- (2026-12-26, the owner: "and the GEO bell") Guslam hands the Geomancer a second bell

local STAGE_NONE, STAGE_TAKEN, STAGE_DONE = 0, 1, 2
A.STAGE_NONE, A.STAGE_TAKEN, A.STAGE_DONE = STAGE_NONE, STAGE_TAKEN, STAGE_DONE

-- The quest's variables, as the hidden quest keeps them (HQuest[OptionalHands<job>]<name>)
A.var = function(player, job, name)
    return player:getCharVar('HQuest[OptionalHands' .. A.JOBS[job].name .. ']' .. name)
end

local function itemOf(item, player)
    if type(item) == 'function' then
        return item(player)
    end

    return item
end

A.itemOf = itemOf

-- Any real Borghertz quest under way (they share the Old Gauntlets and the Shadow Flames)
local function otherHandsQuest(player)
    for id = xi.quest.id.jeuno.BORGHERTZS_WARRING_HANDS, xi.quest.id.jeuno.BORGHERTZS_CALLING_HANDS do
        if player:getQuestStatus(xi.questLog.JEUNO, id) == xi.questStatus.QUEST_ACCEPTED then
            return true
        end
    end

    return false
end

-- The hidden quest of one job
A.quest = function(job)
    local row   = A.JOBS[job]
    local quest = HiddenQuest:new('OptionalHands' .. row.name)
    local mark  = 9000 + job -- (Guslam's event 155 is shared by every Borghertz quest: only the one that ran it may finish it)

    local function onJob(player)
        return optionalJobs.open(job) and player:getMainJob() == job
    end

    local function stage(player)
        return quest:getVar(player, 'Stage')
    end

    local function canStart(player)
        return onJob(player) and player:getMainLvl() >= 50 and stage(player) == STAGE_NONE and not otherHandsQuest(player)
    end

    quest.sections =
    {
        -- (2026-12-26) The artifact weapon: Guslam hands it over at level 40 (the Scholar has none: its first artifact
        -- quest gave the Klimaform schema, which it learns by itself here). Before the hands: a level 50 player who never
        -- came by gets the weapon first and the task at the next word.
        {
            check = function(player, questVars, vars)
                return row.weapon ~= nil and onJob(player) and player:getMainLvl() >= A.WEAPON_LEVEL and quest:getVar(player, 'Weapon') == 0
            end,

            [xi.zone.UPPER_JEUNO] =
            {
                ['Guslam'] =
                {
                    onTrigger = function(player, npc)
                        if npcUtil.giveItem(player, row.weapon) then
                            quest:setVar(player, 'Weapon', 1)
                            player:printToPlayer('Guslam : So you have taken up that calling. Here, a weapon that suits it.', xi.msg.channel.SYSTEM_3)
                        end

                        return quest:noAction()
                    end,
                },
            },
        },

        -- (2026-12-26) The Geomancer's second bell at level 70, the same way
        {
            check = function(player, questVars, vars)
                return row.bell ~= nil and onJob(player) and player:getMainLvl() >= A.BELL_LEVEL and quest:getVar(player, 'Bell') == 0
            end,

            [xi.zone.UPPER_JEUNO] =
            {
                ['Guslam'] =
                {
                    onTrigger = function(player, npc)
                        if npcUtil.giveItem(player, row.bell) then
                            quest:setVar(player, 'Bell', 1)
                            player:printToPlayer('Guslam : You have come far. This bell rings truer than the one you carry.', xi.msg.channel.SYSTEM_3)
                        end

                        return quest:noAction()
                    end,
                },
            },
        },

        -- Guslam offers the quest
        {
            check = function(player, questVars, vars)
                return canStart(player)
            end,

            [xi.zone.UPPER_JEUNO] =
            {
                ['Guslam'] =
                {
                    onTrigger = function(player, npc)
                        local event = quest:progressEvent(155)
                        function event:perform(actor, target)
                            actor:setLocalVar('[Guslam]HandsQuest', mark)
                            return Event.perform(self, actor, target)
                        end

                        return event
                    end,
                },

                onEventFinish =
                {
                    [155] = function(player, csid, option, npc)
                        if player:getLocalVar('[Guslam]HandsQuest') ~= mark then
                            return
                        end

                        player:setLocalVar('[Guslam]HandsQuest', 0)
                        if canStart(player) then
                            quest:setVar(player, 'Stage', STAGE_TAKEN)
                        end
                    end,
                },
            },
        },

        -- The Old Gauntlets: a coffer
        {
            check = function(player, questVars, vars)
                return onJob(player) and stage(player) == STAGE_TAKEN and not player:hasKeyItem(xi.keyItem.OLD_GAUNTLETS)
            end,

            [xi.zone.UPPER_JEUNO] =
            {
                ['Guslam'] = quest:event(43),
            },

            [row.gauntlets] =
            {
                ['Treasure_Coffer'] =
                {
                    onTrade = function(player, npc, trade)
                        xi.treasure.onTrade(player, npc, trade, 2, xi.keyItem.OLD_GAUNTLETS)

                        return quest:noAction()
                    end,
                },
            },
        },

        -- With the Old Gauntlets: Guslam, Borghertz, the Dark Spark, Borghertz
        {
            check = function(player, questVars, vars)
                return onJob(player) and stage(player) == STAGE_TAKEN and player:hasKeyItem(xi.keyItem.OLD_GAUNTLETS)
            end,

            [xi.zone.UPPER_JEUNO] =
            {
                ['Guslam'] = quest:progressEvent(26),

                onEventFinish =
                {
                    [26] = function(player, csid, option, npc)
                        if quest:getVar(player, 'Prog') == 0 then
                            quest:setVar(player, 'Prog', 3)
                        end
                    end,
                },
            },

            [xi.zone.PORT_JEUNO] =
            {
                ['qm1'] =
                {
                    onTrigger = function(player, npc)
                        local prog = quest:getVar(player, 'Prog')

                        if prog == 3 then
                            return quest:progressEvent(20)
                        elseif prog >= 4 and not player:hasKeyItem(xi.keyItem.SHADOW_FLAMES) then
                            return quest:event(49)
                        elseif prog == 5 and player:hasKeyItem(xi.keyItem.SHADOW_FLAMES) then
                            return quest:progressEvent(48)
                        end
                    end,
                },

                onEventFinish =
                {
                    [20] = function(player, csid, option, npc)
                        if option == 1 then
                            quest:setVar(player, 'Prog', 4)
                        end
                    end,

                    [48] = function(player, csid, option, npc)
                        if npcUtil.giveItem(player, itemOf(row.hands, player)) then
                            player:delKeyItem(xi.keyItem.OLD_GAUNTLETS)
                            player:delKeyItem(xi.keyItem.SHADOW_FLAMES)
                            quest:setVar(player, 'Prog', 0)
                            quest:setVar(player, 'Stage', STAGE_DONE)
                        end
                    end,
                },
            },

            [xi.zone.CASTLE_ZVAHL_BAILEYS] =
            {
                ['Dark_Spark'] =
                {
                    onMobDeath = function(mob, player, optParams)
                        if quest:getVar(player, 'Prog') == 4 then
                            quest:setVar(player, 'Prog', 5)
                        end
                    end,
                },

                ['Torch'] =
                {
                    onTrigger = function(player, npc)
                        local prog = quest:getVar(player, 'Prog')

                        if
                            prog == 4 and
                            npcUtil.popFromQM(player, npc, zones[xi.zone.CASTLE_ZVAHL_BAILEYS].mob.DARK_SPARK, { claim = true, hide = 0 })
                        then
                            return quest:messageSpecial(zones[xi.zone.CASTLE_ZVAHL_BAILEYS].text.SENSE_OF_FOREBODING)
                        elseif prog == 5 and not player:hasKeyItem(xi.keyItem.SHADOW_FLAMES) then
                            npcUtil.giveKeyItem(player, xi.keyItem.SHADOW_FLAMES)
                            return quest:noAction()
                        end
                    end,
                },
            },
        },
    }

    -- The other four pieces: one coffer each, from the moment the quest is taken (bit n of Coffers = piece n is out)
    for n, coffer in ipairs(row.coffers) do
        quest.sections[#quest.sections + 1] =
        {
            check = function(player, questVars, vars)
                return onJob(player) and stage(player) ~= STAGE_NONE and not quest:isVarBitsSet(player, 'Coffers', n)
            end,

            [coffer[1]] =
            {
                ['Treasure_Coffer'] =
                {
                    onTrade = function(player, npc, trade)
                        local item = itemOf(coffer[2], player)
                        if xi.treasure.onTrade(player, npc, trade, 1, item) == item then
                            quest:setVarBit(player, 'Coffers', n)
                        end

                        return quest:noAction()
                    end,
                },
            },
        }
    end

    return quest
end

return A