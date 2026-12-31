-----------------------------------
-- Job abilities on squad mates (XI: Forever Offline, 2026-11-22)
--
-- The party-only job abilities could not be used on a squad mate. Two things stood in the way:
--   * the game itself only offers a mate as the target when the ability's own target list includes NPCs. The launcher
--     adds that to the game's ability table (client-patches\spell_targets.json, "abilities");
--   * for three of them the server's own check said "the target has to be a player": Cover (Paladin), Accomplice and
--     Collaborator (Thief). A squad mate in your party is let through here; everyone else is judged as before.
-- Martyr, Devotion, Shikikoyo, Healing Waltz and Carbuncle's Healing Ruby need nothing on the server.
-- Cover also has to find the covering Paladin through the mate's master, since a mate has no party of its own
-- (src/map/utils/battleutils.cpp, GetCoverAbilityUser).
-----------------------------------
require('modules/module_utils')
require('scripts/globals/job_utils/beastmaster')
require('scripts/globals/job_utils/paladin')
require('scripts/globals/job_utils/thief')
-----------------------------------
local m = Module:new('squad_abilities')

-- a squad mate, not yourself (the game's own target check has already made sure it is in your party)
local function onMate(player, target)
    return target ~= nil and target:getID() ~= player:getID() and target:isSquadMate()
end

m:addOverride('xi.job_utils.paladin.checkCover', function(player, target, ability)
    if onMate(player, target) then
        return 0, 0
    end

    return super(player, target, ability)
end)

m:addOverride('xi.job_utils.thief.checkAccomplice', function(player, target, ability)
    if onMate(player, target) then
        return 0, 0
    end

    return super(player, target, ability)
end)

m:addOverride('xi.job_utils.thief.checkCollaborator', function(player, target, ability)
    if onMate(player, target) then
        return 0, 0
    end

    return super(player, target, ability)
end)

-- Party orders use the real ability state, including its recast and status checks.
-- A bot with free supplies has the same jug choice as its pet CALL rule. An equipped
-- item always follows the normal Call Beast checks and consumption.
local function usesPartyJug(player)
    if player:getObjType() ~= xi.objType.PC or type(BotIsBot) ~= 'function' or not BotIsBot(player:getID()) then
        return false
    end

    local order = player:getLocalVar('BOT_BEAST_ORDER')
    return order ~= 0 and player:getLocalVar('GAMBIT_LEADER') == order and
        (xi.v2.requests.waiting[player:getID()] or 0) > 0 and
        player:getLocalVar('SQUAD_FREE_SUPPLIES') == 1 and
        player:getMainJob() == xi.job.BST and player:getEquippedItem(xi.slot.AMMO) == nil
end

m:addOverride('xi.job_utils.beastmaster.checkCallBeast', function(player, target, ability)
    local err, arg = super(player, target, ability)
    if err == xi.msg.basic.NO_JUG_PET_ITEM and usesPartyJug(player) then
        if not player:canUseMisc(xi.zoneMisc.PET) then
            return xi.msg.basic.CANT_BE_USED_IN_AREA, 0
        end

        return 0, 0
    end

    return err, arg
end)

m:addOverride('xi.job_utils.beastmaster.useCallBeast', function(player, target, ability)
    if not usesPartyJug(player) then
        return super(player, target, ability)
    end

    player:setLocalVar('BOT_BEAST_ORDER', 0)
    if player:getPet() == nil and player:canUseMisc(xi.zoneMisc.PET) then
        local id = require('modules/custom/lua/pets_data').jugFor(player:getMainLvl())
        if id then
            xi.pet.spawnPet(player, id)
            if player:getPet() then
                player:addRecast(xi.recast.ABILITY, xi.recastID.SIC, 1)
            end
        end
    end
end)

return m
