-----------------------------------
-- A character that has Puppetmaster always has the Harlequin head and frame (XI: Forever Offline, 2026-12-18).
--
-- Manatee (Discord, "Unable to trade automaton attachments to Tateeya suddenly"): after unlocking Puppetmaster and
-- attachments with the community character editor, "my harlequin head and body are not there anymore. I can only
-- choose the valoredge and the sharpshooter", and there was no way to get them back: the quest that gives them (No
-- Strings Attached) is done once, and the two are not items that can be handed over.
--
-- The game never has a Puppetmaster without them: the quest gives both, and so does the GM job change (changejob.lua),
-- which is the check copied here. On log in (not on every area change) a character whose Puppetmaster is unlocked and
-- who lacks one of the two gets it back, and is told. Anything else in the automaton's list is left as it is.
-- Loaded from custom/late. Lua only: a server restart is enough.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/player')
-----------------------------------
local m = Module:new('xifo_pup_harlequin')

xi = xi or {}

-- gives back what is missing; returns how many of the two were given back
xi.pupHarlequinRepair = function(player)
    if player == nil or player:getObjType() ~= xi.objType.PC or not player:hasJob(xi.job.PUP) then
        return 0
    end

    local given = 0
    for _, part in ipairs({ xi.item.HARLEQUIN_FRAME, xi.item.HARLEQUIN_HEAD }) do
        if not player:hasAttachment(part) and player:unlockAttachment(part) then
            given = given + 1
        end
    end

    return given
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    super(player, firstLogin, zoning)

    if zoning then
        return
    end

    local ok, given = pcall(xi.pupHarlequinRepair, player)
    if ok and (given or 0) > 0 then
        pcall(function()
            player:printToPlayer('Your automaton was missing its Harlequin head or frame: it has them again.', xi.msg.channel.SYSTEM_3)
        end)
        print(string.format('[pup] %s had Puppetmaster without the Harlequin head or frame: given back (%d)', player:getName(), given))
    end
end)

return m
