-----------------------------------
-- Area: Mhaura
--  NPC: Ripapa
-- Starts and Finishes Quest: Trial by Lightning
-- !pos 29 -15 55 249
-----------------------------------
local ID = zones[xi.zone.MHAURA]
-----------------------------------
---@type TNpcEntity
local entity = {}

entity.onTrigger = function(player, npc)
    local trialByLightning = player:getQuestStatus(xi.questLog.OTHER_AREAS, xi.quest.id.otherAreas.TRIAL_BY_LIGHTNING)
    local hasWhisperOfStorms = player:hasKeyItem(xi.keyItem.WHISPER_OF_STORMS)
    local carbuncleDebacle = player:getQuestStatus(xi.questLog.WINDURST, xi.quest.id.windurst.CARBUNCLE_DEBACLE)
    local carbuncleDebacleProgress = player:getCharVar('CarbuncleDebacleProgress')

    -----------------------------------
    -- Carbunlce Debacle
    if
        carbuncleDebacle == xi.questStatus.QUEST_ACCEPTED and
        carbuncleDebacleProgress == 2
    then
        player:startEvent(10022) -- get the lighning pendulum lets go to Cloister of Storms
    elseif
        carbuncleDebacle == xi.questStatus.QUEST_ACCEPTED and
        carbuncleDebacleProgress == 3 and
        not player:hasItem(xi.item.LIGHTNING_PENDULUM)
    then
        player:startEvent(10023, 0, xi.item.LIGHTNING_PENDULUM, 0, 0, 0, 0, 0, 0) -- "lost the pendulum?"
    -----------------------------------
    -- Trial by Lightning
    elseif
        (trialByLightning == xi.questStatus.QUEST_AVAILABLE and player:getFameLevel(xi.fameArea.WINDURST) >= 6) or
        (trialByLightning == xi.questStatus.QUEST_COMPLETED and GetSystemTime() > player:getCharVar('TrialByLightning_date'))
    then
        player:startEvent(10016, 0, xi.keyItem.TUNING_FORK_OF_LIGHTNING) -- Start and restart quest "Trial by Lightning"
    elseif
        trialByLightning == xi.questStatus.QUEST_ACCEPTED and
        not player:hasKeyItem(xi.keyItem.TUNING_FORK_OF_LIGHTNING) and
        not hasWhisperOfStorms
    then
        player:startEvent(10024, 0, xi.keyItem.TUNING_FORK_OF_LIGHTNING) -- Defeat against Ramuh : Need new Fork
    elseif
        trialByLightning == xi.questStatus.QUEST_ACCEPTED and
        not hasWhisperOfStorms
    then
        player:startEvent(10017, 0, xi.keyItem.TUNING_FORK_OF_LIGHTNING, 5)
    elseif
        trialByLightning == xi.questStatus.QUEST_ACCEPTED and
        hasWhisperOfStorms
    then
        local numitem = 0

        if player:hasItem(xi.item.RAMUHS_STAFF) then
            numitem = numitem + 1
        end

        if player:hasItem(xi.item.LIGHTNING_BELT) then
            numitem = numitem + 2
        end

        if player:hasItem(xi.item.LIGHTNING_RING) then
            numitem = numitem + 4
        end

        if player:hasItem(xi.item.ELDER_BRANCH) then
            numitem = numitem + 8
        end

        if player:hasSpell(xi.magic.spell.RAMUH) then
            numitem = numitem + 32
        end  -- Ability to summon Ramuh

        player:startEvent(10019, 0, xi.keyItem.TUNING_FORK_OF_LIGHTNING, 5, 0, numitem)
    else
        player:startEvent(10020) -- Standard dialog
    end
end

entity.onEventFinish = function(player, csid, option, npc)
    if csid == 10016 and option == 1 then
        if player:getQuestStatus(xi.questLog.OTHER_AREAS, xi.quest.id.otherAreas.TRIAL_BY_LIGHTNING) == xi.questStatus.QUEST_COMPLETED then
            player:delQuest(xi.questLog.OTHER_AREAS, xi.quest.id.otherAreas.TRIAL_BY_LIGHTNING)
        end

        player:addQuest(xi.questLog.OTHER_AREAS, xi.quest.id.otherAreas.TRIAL_BY_LIGHTNING)
        player:setCharVar('TrialByLightning_date', 0)
        npcUtil.giveKeyItem(player, xi.keyItem.TUNING_FORK_OF_LIGHTNING)
    elseif csid == 10024 then
        npcUtil.giveKeyItem(player, xi.keyItem.TUNING_FORK_OF_LIGHTNING)
    elseif csid == 10019 then
        -- An escaped menu or a refused reward must leave the whisper available.
        if type(option) ~= 'number' or option < 1 or option > 6 or not player:hasKeyItem(xi.keyItem.WHISPER_OF_STORMS) then
            return
        end

        if option == 5 then
            local gilBefore = player:getGil()
            if not npcUtil.giveCurrency(player, 'gil', 10000) or player:getGil() <= gilBefore then
                return
            end
        elseif option == 6 then
            if player:hasSpell(xi.magic.spell.RAMUH) then
                return
            end

            player:addSpell(xi.magic.spell.RAMUH) -- Ramuh Spell
            if not player:hasSpell(xi.magic.spell.RAMUH) then
                return
            end

            player:messageSpecial(ID.text.RAMUH_UNLOCKED, 0, 0, 5)
        else
            local rewards =
            {
                xi.item.RAMUHS_STAFF,
                xi.item.LIGHTNING_BELT,
                xi.item.LIGHTNING_RING,
                xi.item.ELDER_BRANCH,
            }

            if not rewards[option] or not npcUtil.giveItem(player, rewards[option]) then
                return
            end
        end

        player:addTitle(xi.title.HEIR_OF_THE_GREAT_LIGHTNING)
        player:delKeyItem(xi.keyItem.WHISPER_OF_STORMS) --Whisper of Storms, as a trade for the above rewards
        player:setCharVar('TrialByLightning_date', JstMidnight())
        player:addFame(xi.fameArea.WINDURST, 60)
        player:completeQuest(xi.questLog.OTHER_AREAS, xi.quest.id.otherAreas.TRIAL_BY_LIGHTNING)
    elseif csid == 10022 or csid == 10023 then
        if player:hasItem(xi.item.LIGHTNING_PENDULUM) or npcUtil.giveItem(player, xi.item.LIGHTNING_PENDULUM) then
            player:setCharVar('CarbuncleDebacleProgress', 3)
        end
    end
end

return entity
