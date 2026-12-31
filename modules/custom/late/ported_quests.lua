-----------------------------------
-- XI: Forever Offline (2026-12-14): quests a character brought in from another server can stand still in
--
-- A character imported mid-quest has the quest accepted but none of the quest's own variables (another server keeps
-- them under its own names, or not at all), so a step that waits for "Prog" stops there.
--
-- Transformations (BLU AF3, Kiltnodi: "ported character from Phoenix ... Waoud just keeps taking gil"): accepted means
-- Waoud's divination and the Imperial Whitegate are done (Prog 1). With no Prog at all, Alzadaal's first trigger area
-- answers as if it were 1, so the quest goes on from there.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('xifo_ported_quests')

m:addOverride('xi.server.onServerStart', function()
    super()

    local ok, err = pcall(function()
        xi.module.modifyInteractionEntry('scripts/quests/ahtUrhgan/BLU_AF3_Transformations', function(quest)
            local area = quest.sections[2][xi.zone.ALZADAAL_UNDERSEA_RUINS].onTriggerAreaEnter
            area[24] = function(player, triggerArea)
                if quest:getVar(player, 'Prog') <= 1 then
                    return quest:progressEvent(2)
                end
            end
        end)
    end)
    if not ok then
        print('[ported_quests] Transformations was not changed: ' .. tostring(err))
    end
end)

-- (2026-12-15, Kiltnodi again on v0.4.28: "nothing happened at either cutscene location") the change above was not
-- enough for his character. Now the character itself is put right when it logs in: Transformations accepted, and no
-- step of it (or a step this server doesn't have) counts as the Imperial Whitegate done (Prog 1), the step the first
-- Alzadaal cutscene waits for. The quest's own handlers then go on as usual. What is found is written to the log.
local function fixTransformations(player)
    local log, id = xi.questLog.AHT_URHGAN, xi.quest.id.ahtUrhgan.TRANSFORMATIONS
    if player:getQuestStatus(log, id) ~= xi.questStatus.QUEST_ACCEPTED then
        return
    end

    local prog = xi.quest.getVar(player, log, id, 'Prog')
    if prog >= 1 and prog <= 4 then
        return
    end

    xi.quest.setVar(player, log, id, 'Prog', 1)
    print(string.format('[ported_quests] %s: Transformations step %d -> 1 (go to Alzadaal Undersea Ruins)', player:getName(), prog))
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    super(player, firstLogin, zoning)

    if not zoning then
        local ok, err = pcall(fixTransformations, player)
        if not ok then
            print('[ported_quests] ' .. tostring(err))
        end
    end
end)

return m
