-----------------------------------
-- Covers: modules/custom/late/level_sync_penalty_offline.lua
-----------------------------------
describe('Forever Offline level sync experience', function()
    it('keeps the first ten levels free and restores unrelated modifiers after each sync', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 75 })
        local rate   = math.max(0, math.floor(tonumber(xi.settings.main.LEVEL_SYNC_EXP_PENALTY) or 15))
        player:addMod(xi.mod.EXP_BONUS, 7)
        local base = player:getMod(xi.mod.EXP_BONUS)

        for _, gap in ipairs({ 10, 11, 20, 45, 10 }) do
            local loss = 0
            if gap > 10 then
                loss = math.min(50, math.floor(gap * rate / 10))
            end

            player:addStatusEffect(xi.effect.LEVEL_SYNC, { power = 75 - gap, origin = player })
            player.assert:hasEffect(xi.effect.LEVEL_SYNC)
            assert(player:getMainLvl() == 75 - gap, 'sync level did not take effect')
            assert(player:getMod(xi.mod.EXP_BONUS) == base - loss, string.format('wrong modifier for %d levels', gap))
            player:delStatusEffect(xi.effect.LEVEL_SYNC)
            assert(player:getMod(xi.mod.EXP_BONUS) == base, 'unsync changed the original EXP bonus')
            assert(player:getLocalVar('[SyncPenalty]Amount') == 0, 'stale penalty after sync')
        end
    end)
end)
