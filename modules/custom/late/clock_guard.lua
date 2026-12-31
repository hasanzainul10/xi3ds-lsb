-----------------------------------
-- Clock guard (2026-12-05, Phenomffxi's "Squad recast" report)
-----------------------------------
-- When the PC's clock jumps backwards (waking from sleep with a wrong clock, a Windows/Linux dual boot that reads the
-- hardware clock differently, or the time changed by hand), every timer saved as a real-world time lands in the future:
-- the player's own job ability and spell recasts (the engine keeps them as clock times in char_recast) and the squad's
-- call timers (SQUAD_CALLED_<mate id>, os.time() when called; 2026-12-19: the call/death timer's fall times SQUAD_FELL_<mate id>
-- and the bots' [Bot]CalledAt, [Bot]FellAt and [Bot]BackAt too) then show 14+ hours instead of minutes.
--
-- At log in and every zone change this module:
--   * stamps [CLK]Seen with the current time;
--   * if the stamp from last time is more than 10 minutes ahead of now, or a squad mate's call time is in the future,
--     the clock went back: the player's ability and spell recasts are reset, and every future call time is cleared.
-- A real call time or stamp is never in the future, so nothing changes for a player whose clock is right.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('clock_guard')

local SEEN_VAR = '[CLK]Seen'
local SLACK    = 600 -- seconds: small clock corrections (internet time sync) are left alone

local function guard(player)
    if not player or player:getObjType() ~= xi.objType.PC then
        return
    end

    if BotIsBot and BotIsBot(player:getID()) then
        return
    end

    local now       = os.time()
    local seen      = player:getCharVar(SEEN_VAR)
    local wentBack  = seen > now + SLACK
    local cleared   = 0

    if GetSquad then
        local ok, squad = pcall(GetSquad, player:getID())
        if ok and type(squad) == 'table' then
            -- (2026-12-19, the owner's call/death timer decisions) their fall times too (SQUAD_FELL_<mate id>)
            for _, mate in ipairs(squad) do
                if mate and mate.id then
                    for _, var in ipairs({ string.format('SQUAD_CALLED_%d', mate.id), string.format('SQUAD_FELL_%d', mate.id) }) do
                        if player:getCharVar(var) > now + 60 then
                            player:setCharVar(var, 0)
                            cleared  = cleared + 1
                            wentBack = true
                        end
                    end
                end
            end
        end
    end

    -- (2026-12-19) and the call/death timer's times of the bots with this player (call_timer.lua: [Bot]CalledAt, [Bot]FellAt,
    -- [Bot]BackAt; a way back is at most 30 minutes ahead)
    local timer = rawget(xi, 'callTimer')
    for _, member in pairs(type(timer) == 'table' and player:getAlliance() or {}) do
        local okB, isBot = pcall(function()
            return BotIsBot and BotIsBot(member:getID())
        end)

        if okB and isBot then
            for _, var in ipairs({ timer.BOT_CALLED, timer.BOT_FELL, timer.BOT_BACK }) do
                local ahead = var == timer.BOT_BACK and timer.maxTrip() + 60 or 60
                if member:getCharVar(var) > now + ahead then
                    member:setCharVar(var, 0)
                    cleared  = cleared + 1
                    wentBack = true
                end
            end
        end
    end

    if wentBack then
        player:resetRecasts()
        player:printToPlayer('Your PC\'s clock went back since your last visit, so timers saved earlier were hours too long. '
            .. 'Your ability and spell recasts' .. (cleared > 0 and ' and your squad\'s call timers' or '') .. ' have been reset.', xi.msg.channel.SYSTEM_3)
    end

    player:setCharVar(SEEN_VAR, now)
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    super(player, firstLogin, zoning)
    local ok, err = pcall(guard, player)
    if not ok then
        print('[clock_guard] ' .. tostring(err))
    end
end)

return m
