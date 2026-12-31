-----------------------------------
-- Forever Offline uses a fixed rate. The former Phoenix population module no longer
-- supplies the effect hooks. Keep other EXP bonuses intact when the level gap changes.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('xifo_level_sync_penalty')

local function setPenalty(player, amount)
    local previous = player:getLocalVar('[SyncPenalty]Amount')
    if previous == amount then
        return
    end

    if previous > 0 then
        player:addMod(xi.mod.EXP_BONUS, previous)
    end

    if amount > 0 then
        player:delMod(xi.mod.EXP_BONUS, amount)
    end

    player:setLocalVar('[SyncPenalty]Amount', amount)
end

local function refresh(player)
    if not player:hasStatusEffect(xi.effect.LEVEL_SYNC) then
        return
    end

    local gap = player:getJobLevel(player:getMainJob()) - player:getMainLvl()
    if gap <= 10 then
        setPenalty(player, 0)
        return
    end

    -- Once outside the grace period, count the full gap. The rate is in tenths of a percent.
    local rate = math.max(0, math.floor(tonumber(xi.settings.main.LEVEL_SYNC_EXP_PENALTY) or 15))
    setPenalty(player, math.min(50, math.floor(gap * rate / 10)))
end

m:addOverride('xi.effects.level_sync.onEffectGain', function(target, effect)
    super(target, effect)
    if target:getObjType() == xi.objType.PC then
        refresh(target)
        target:addListener('EXPERIENCE_POINTS', '[SyncPenalty]Refresh', refresh)
    end
end)

m:addOverride('xi.player.onPlayerLevelUp', function(player)
    super(player)
    refresh(player)
end)

m:addOverride('xi.effects.level_sync.onEffectLose', function(target, effect)
    super(target, effect)
    if target:getObjType() == xi.objType.PC then
        target:removeListener('[SyncPenalty]Refresh')
        setPenalty(target, 0)
    end
end)

return m
