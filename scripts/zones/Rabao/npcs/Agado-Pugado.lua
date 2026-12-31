-----------------------------------
-- Area: Rabao
--  NPC: Agado-Pugado
-- Starts and Finishes Quest: Trial by Wind
-- !pos -17 7 -10 247
-----------------------------------
local ID = zones[xi.zone.RABAO]
-----------------------------------
---@type TNpcEntity
local entity = {}

entity.onTrigger = function(player, npc)
    local trialByWind = player:getQuestStatus(xi.questLog.OUTLANDS, xi.quest.id.outlands.TRIAL_BY_WIND)
    local carbuncleDebacle = player:getQuestStatus(xi.questLog.WINDURST, xi.quest.id.windurst.CARBUNCLE_DEBACLE)
    local carbuncleDebacleProgress = player:getCharVar('CarbuncleDebacleProgress')
    local waitingForGales = carbuncleDebacle == xi.questStatus.QUEST_ACCEPTED and carbuncleDebacleProgress == 6
    local needsFork = not player:hasKeyItem(xi.keyItem.TUNING_FORK_OF_WIND) and not player:hasKeyItem(xi.keyItem.WHISPER_OF_GALES)

    -----------------------------------
    -- Carbuncle Debacle
    if
        carbuncleDebacle == xi.questStatus.QUEST_ACCEPTED and
        carbuncleDebacleProgress == 5 and
        player:hasKeyItem(xi.keyItem.DAZE_BREAKER_CHARM)
    then
        player:startEvent(86) -- get the wind pendulum, lets go to Cloister of Gales
    elseif waitingForGales and not player:hasItem(xi.item.WIND_PENDULUM) then
        player:startEvent(87, 0, xi.item.WIND_PENDULUM, 0, 0, 0, 0, 0, 0)
    elseif waitingForGales and not needsFork then
        player:startEvent(88) -- The player already has the fork or whisper.
    -----------------------------------
    -- Trial by Wind
    -- As at Ripapa and Gulmama, a held pendulum must not block an eligible trial fork.
    elseif
        (trialByWind == xi.questStatus.QUEST_AVAILABLE and player:getFameLevel(xi.fameArea.SELBINA_RABAO) >= 5) or
        (trialByWind == xi.questStatus.QUEST_COMPLETED and GetSystemTime() > player:getCharVar('TrialByWind_date'))
    then
        player:startEvent(66, 0, xi.keyItem.TUNING_FORK_OF_WIND)
    elseif trialByWind == xi.questStatus.QUEST_ACCEPTED and needsFork then
        player:startEvent(107, 0, xi.keyItem.TUNING_FORK_OF_WIND)
    elseif waitingForGales then
        player:startEvent(88) -- Not yet eligible for a trial fork.
    elseif
        trialByWind == xi.questStatus.QUEST_ACCEPTED and
        not player:hasKeyItem(xi.keyItem.WHISPER_OF_GALES)
    then
        player:startEvent(67, 0, 331, 3)
    elseif
        trialByWind == xi.questStatus.QUEST_ACCEPTED and
        player:hasKeyItem(xi.keyItem.WHISPER_OF_GALES)
    then
        local numitem = 0

        if player:hasItem(xi.item.GARUDAS_DAGGER) then
            numitem = numitem + 1
        end  -- Garuda's Dagger

        if player:hasItem(xi.item.WIND_BELT) then
            numitem = numitem + 2
        end  -- Wind Belt

        if player:hasItem(xi.item.WIND_RING) then
            numitem = numitem + 4
        end  -- Wind Ring

        if player:hasItem(xi.item.BOTTLE_OF_BUBBLY_WATER) then
            numitem = numitem + 8
        end   -- Bubbly Water

        if player:hasSpell(xi.magic.spell.GARUDA) then
            numitem = numitem + 32
        end  -- Ability to summon Garuda

        player:startEvent(69, 0, 331, 3, 0, numitem)
    else
        player:startEvent(70) -- Standard dialog
    end
end

entity.onEventFinish = function(player, csid, option, npc)
    if csid == 66 and option == 1 then
        if player:getQuestStatus(xi.questLog.OUTLANDS, xi.quest.id.outlands.TRIAL_BY_WIND) == xi.questStatus.QUEST_COMPLETED then
            player:delQuest(xi.questLog.OUTLANDS, xi.quest.id.outlands.TRIAL_BY_WIND)
        end

        player:addQuest(xi.questLog.OUTLANDS, xi.quest.id.outlands.TRIAL_BY_WIND)
        player:setCharVar('TrialByWind_date', 0)
        npcUtil.giveKeyItem(player, xi.keyItem.TUNING_FORK_OF_WIND)
    elseif csid == 107 then
        npcUtil.giveKeyItem(player, xi.keyItem.TUNING_FORK_OF_WIND)
    elseif csid == 69 then
        -- An escaped menu or a refused reward must leave the whisper available.
        if type(option) ~= 'number' or option < 1 or option > 6 or not player:hasKeyItem(xi.keyItem.WHISPER_OF_GALES) then
            return
        end

        if option == 5 then
            local gilBefore = player:getGil()
            if not npcUtil.giveCurrency(player, 'gil', 10000) or player:getGil() <= gilBefore then
                return
            end
        elseif option == 6 then
            if player:hasSpell(xi.magic.spell.GARUDA) then
                return
            end

            player:addSpell(xi.magic.spell.GARUDA) -- Garuda Spell
            if not player:hasSpell(xi.magic.spell.GARUDA) then
                return
            end

            player:messageSpecial(ID.text.GARUDA_UNLOCKED, 0, 0, 3)
        else
            local rewards =
            {
                xi.item.GARUDAS_DAGGER,
                xi.item.WIND_BELT,
                xi.item.WIND_RING,
                xi.item.BOTTLE_OF_BUBBLY_WATER,
            }

            if not rewards[option] or not npcUtil.giveItem(player, rewards[option]) then
                return
            end
        end

        player:addTitle(xi.title.HEIR_OF_THE_GREAT_WIND)
        player:delKeyItem(xi.keyItem.WHISPER_OF_GALES) --Whisper of Gales, as a trade for the above rewards
        player:setCharVar('TrialByWind_date', JstMidnight())
        player:addFame(xi.fameArea.SANDORIA, 30)
        player:addFame(xi.fameArea.BASTOK, 30)
        player:completeQuest(xi.questLog.OUTLANDS, xi.quest.id.outlands.TRIAL_BY_WIND)
    elseif csid == 86 or csid == 87 then
        if player:hasItem(xi.item.WIND_PENDULUM) or npcUtil.giveItem(player, xi.item.WIND_PENDULUM) then
            player:setCharVar('CarbuncleDebacleProgress', 6)
        end
    end
end

return entity
