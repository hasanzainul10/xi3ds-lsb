-----------------------------------
-- The call/death timer: towns (2026-12-19, the owner's call/death timer decisions: "make any timers cleared upon entering
-- a town, so that you never have to wait once you are back to town")
--
-- A player who enters a town (a zone of type city), by zoning or by logging in there, has every member on its way arrive:
-- the squad rows' call and fall times, and the trips of the bots with the player and of the player's recruits end
-- (modules/custom/lua/call_timer.lua T.clearAll). Not in realistic travel (T.atOnce).
-- Iron, Steel and Silver keep their floor after a fall.
-- At the zone-in the game has not put the party back yet, so the
-- bots of the party are not seen here: bots.lua backReady ends their trip when their player is in a town (final soak,
-- 2026-12-19).
-- A member (a bot) that logs in dead is marked (T.DEAD_IN): its fall is the one it logged out with, not a new one.
-----------------------------------
require('modules/module_utils')
local T = require('modules/custom/lua/call_timer')
-----------------------------------
local m = Module:new('call_timer_town')

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    local ok, err = pcall(function()
        -- a member that logs in dead lies with the fall it logged out with: it says no "knocked out" line (squad_recruits.lua noteFall)
        if type(BotIsBot) == 'function' and BotIsBot(player:getID()) then
            if not zoning and player:getHP() == 0 then
                player:setLocalVar(T.DEAD_IN, 1)
            end

            return
        end

        if not T.atOnce(player) then
            return
        end

        local n = T.clearAll(player)
        if n > 0 then
            print(string.format('[call_timer] %s entered a town: %d timer(s) ended', player:getName(), n))
        end
    end)

    if not ok then
        print(string.format('[call_timer] town: %s', tostring(err)))
    end

    return result
end)

return m
