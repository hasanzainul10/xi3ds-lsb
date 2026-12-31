-----------------------------------
-- Area: Northern San d'Oria
--  NPC: Gulmama
-- Starts and Finishes Quest: Trial by Ice
-- Involved in Quest: Class Reunion
-- !pos -186 0 107 231
-----------------------------------
local ID = zones[xi.zone.NORTHERN_SAN_DORIA]
-----------------------------------
---@type TNpcEntity
local entity = {}

entity.onTrigger = function(player, npc)
    local trialByIce = player:getQuestStatus(xi.questLog.SANDORIA, xi.quest.id.sandoria.TRIAL_BY_ICE)
    local classReunion = player:getQuestStatus(xi.questLog.WINDURST, xi.quest.id.windurst.CLASS_REUNION)
    local classReunionProgress = player:getCharVar('ClassReunionProgress')

    -----------------------------------
    -- Class Reunion
    if classReunion == 1 and classReunionProgress == 4 then
        player:startEvent(713, 0, xi.item.ICE_PENDULUM, 0, 0, 0, 0, 0, 0) -- he gives you an ice pendulum and wants you to go to Cloister of Frost
    elseif
        classReunion == 1 and
        classReunionProgress == 5 and
        not player:hasItem(xi.item.ICE_PENDULUM)
    then
        player:startEvent(712, 0, xi.item.ICE_PENDULUM, 0, 0, 0, 0, 0, 0) -- lost the ice pendulum need another one
    -----------------------------------
    elseif
        (trialByIce == xi.questStatus.QUEST_AVAILABLE and player:getFameLevel(xi.fameArea.SANDORIA) >= 6) or
        (trialByIce == xi.questStatus.QUEST_COMPLETED and GetSystemTime() > player:getCharVar('TrialByIce_date'))
    then
        player:startEvent(706, 0, xi.keyItem.TUNING_FORK_OF_ICE) -- Start and restart quest 'Trial by ice'
    elseif
        trialByIce == xi.questStatus.QUEST_ACCEPTED and
        not player:hasKeyItem(xi.keyItem.TUNING_FORK_OF_ICE) and
        not player:hasKeyItem(xi.keyItem.WHISPER_OF_FROST)
    then
        player:startEvent(718, 0, xi.keyItem.TUNING_FORK_OF_ICE) -- Defeat against Shiva : Need new Fork
    elseif
        trialByIce == xi.questStatus.QUEST_ACCEPTED and
        not player:hasKeyItem(xi.keyItem.WHISPER_OF_FROST)
    then
        player:startEvent(707, 0, xi.keyItem.TUNING_FORK_OF_ICE, 4)
    elseif
        trialByIce == xi.questStatus.QUEST_ACCEPTED and
        player:hasKeyItem(xi.keyItem.WHISPER_OF_FROST)
    then
        local numitem = 0

        if player:hasItem(xi.item.SHIVAS_CLAWS) then
            numitem = numitem + 1
        end  -- Shiva's Claws

        if player:hasItem(xi.item.ICE_BELT) then
            numitem = numitem + 2
        end  -- Ice Belt

        if player:hasItem(xi.item.ICE_RING) then
            numitem = numitem + 4
        end  -- Ice Ring

        if player:hasItem(xi.item.BOTTLE_OF_RUST_B_GONE) then
            numitem = numitem + 8
        end   -- Rust 'B' Gone

        if player:hasSpell(xi.magic.spell.SHIVA) then
            numitem = numitem + 32
        end  -- Ability to summon Shiva

        player:startEvent(709, 0, xi.keyItem.TUNING_FORK_OF_ICE, 4, 0, numitem)
    else
        player:startEvent(710) -- Standard dialog
    end
end

entity.onEventFinish = function(player, csid, option, npc)
    if csid == 706 and option == 1 then
        if player:getQuestStatus(xi.questLog.SANDORIA, xi.quest.id.sandoria.TRIAL_BY_ICE) == xi.questStatus.QUEST_COMPLETED then
            player:delQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.TRIAL_BY_ICE)
        end

        player:addQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.TRIAL_BY_ICE)
        player:setCharVar('TrialByIce_date', 0)
        npcUtil.giveKeyItem(player, xi.keyItem.TUNING_FORK_OF_ICE)
    elseif csid == 718 then
        npcUtil.giveKeyItem(player, xi.keyItem.TUNING_FORK_OF_ICE)
    elseif csid == 709 then
        -- An escaped menu or a refused reward must leave the whisper available.
        if type(option) ~= 'number' or option < 1 or option > 6 or not player:hasKeyItem(xi.keyItem.WHISPER_OF_FROST) then
            return
        end

        if option == 5 then
            local gilBefore = player:getGil()
            if not npcUtil.giveCurrency(player, 'gil', 10000) or player:getGil() <= gilBefore then
                return
            end
        elseif option == 6 then
            if player:hasSpell(xi.magic.spell.SHIVA) then
                return
            end

            player:addSpell(xi.magic.spell.SHIVA) -- Avatar
            if not player:hasSpell(xi.magic.spell.SHIVA) then
                return
            end

            player:messageSpecial(ID.text.SHIVA_UNLOCKED, 0, 0, 4)
        else
            local rewards =
            {
                xi.item.SHIVAS_CLAWS,
                xi.item.ICE_BELT,
                xi.item.ICE_RING,
                xi.item.BOTTLE_OF_RUST_B_GONE,
            }

            if not rewards[option] or not npcUtil.giveItem(player, rewards[option]) then
                return
            end
        end

        player:addTitle(xi.title.HEIR_OF_THE_GREAT_ICE)
        player:delKeyItem(xi.keyItem.WHISPER_OF_FROST) --Whisper of Frost, as a trade for the above rewards
        player:setCharVar('TrialByIce_date', JstMidnight())
        player:addFame(xi.fameArea.SANDORIA, 60)
        player:completeQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.TRIAL_BY_ICE)
    elseif csid == 713 or csid == 712 then
        if player:hasItem(xi.item.ICE_PENDULUM) or npcUtil.giveItem(player, xi.item.ICE_PENDULUM) then
            player:setCharVar('ClassReunionProgress', 5)
        end
    end
end

return entity
