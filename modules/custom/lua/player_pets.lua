-----------------------------------
-- (2026-12-14, Discord Quaiton) Pet command rules on your OWN character (!gambits on). A bot's pet comes without the ability
-- (bots_pets.lua), which would be free for a real player, so here every command is the real thing: the job ability (a
-- Summoner's avatar: the spell), with its level, recast, range and items. Before, these rules did nothing and said nothing.
--   CALL      Call Beast (the jug in your ammo slot) / Call Wyvern / Activate / the avatar the rule names
--   FIGHT     Fight / Deploy / Assault on your enemy        HEEL     Heel / Retrieve / Retreat
--   RELEASE   Leave / Dismiss / Deactivate / Release        REWARD   Reward (Pet Food in your ammo slot)
--   REPAIR    Repair (Automaton Oil in your ammo slot)      MANEUVER the named maneuver, or the next one of your frame
-- A wyvern takes no orders: FIGHT and HEEL do nothing for a Dragoon. What the game would refuse is not tried (no error
-- lines in your chat); what you can do something about is said once (until the server restarts).
-- This file defines no globals; gambits_member.lua loads it.
-----------------------------------
local P = {}

P.AGAIN_SECS = 5 -- no second try sooner, whatever came of the first
local BST, DRG, SMN, PUP = 9, 14, 15, 18

-- per command and job: the ability (xi.jobAbility), its level and, for an order at an enemy, its range (sql/abilities.sql)
P.USE =
{
    CALL    = { [BST] = { 'CALL_BEAST', 23 }, [DRG] = { 'CALL_WYVERN', 1 }, [PUP] = { 'ACTIVATE', 1 } },
    FIGHT   = { [BST] = { 'FIGHT', 1, 16 }, [PUP] = { 'DEPLOY', 1, 16 }, [SMN] = { 'ASSAULT', 1, 20 } },
    HEEL    = { [BST] = { 'HEEL', 10 }, [PUP] = { 'RETRIEVE', 10 }, [SMN] = { 'RETREAT', 1 } },
    RELEASE = { [BST] = { 'LEAVE', 35 }, [DRG] = { 'DISMISS', 1 }, [PUP] = { 'DEACTIVATE', 1 }, [SMN] = { 'RELEASE', 1 } },
    REWARD  = { [BST] = { 'REWARD', 12 } },
    REPAIR  = { [PUP] = { 'REPAIR', 15 } },
}

local told = {} -- [char id .. what] = true

function P.tell(player, what, text)
    local key = player:getID() .. ':' .. what
    if not told[key] then
        told[key] = true
        player:printToPlayer('[Gambits] ' .. text, xi.msg.channel.SYSTEM_3)
    end
end

local function onRecast(player, abilityId)
    return player:hasRecast(xi.recast.ABILITY, GetAbility(abilityId):getRecastID())
end

-- the game's own check of the ability (0 = fine)
local function refused(check, player, target, abilityId)
    return (check(player, target, GetAbility(abilityId))) ~= 0
end

local function use(player, abilityId, target)
    -- useJobAbility returns no result and checks its zero-delay queue immediately.
    -- An existing ability belongs to a previous rule. Only a newly entered ability
    -- state earns this rule's wait and the shared five-second pet command delay.
    local canCheck = type(player.getCurrentAction) == 'function'
    if canCheck and player:getCurrentAction() == xi.action.category.JOBABILITY_FINISH then
        return false
    end

    player:useJobAbility(abilityId, target)
    return not canCheck or player:getCurrentAction() == xi.action.category.JOBABILITY_FINISH
end

local function callAvatar(player, which)
    if which == nil then
        P.tell(player, 'avatar', 'Call pet on your own character needs an avatar: name one in the rule.')
        return false
    end

    local id = xi.magic.spell[which]
    if
        id == nil or
        not player:hasSpell(id) or
        player:hasRecast(xi.recast.MAGIC, id) or
        not player:canUseMisc(xi.zoneMisc.PET) or
        player:getMP() < GetSpell(id):getMPCost()
    then
        return false
    end

    player:castSpell(id, player)
    return true
end

local function maneuver(player, which)
    local puppet = rawget(_G, 'SQUAD_PUPPET')
    local e = type(puppet) == 'table' and require('modules/custom/lua/bots_pets').nextManeuver(player, puppet, which) or nil
    if e == nil then
        return false
    end

    local id = puppet.maneuverAbility(e)
    if
        onRecast(player, id) or
        player:getOverloadChance(e - 1) > puppet.OVERLOAD_CAP or
        refused(xi.automaton.onManeuverCheck, player, player, id)
    then
        return false
    end

    return use(player, id, player)
end

-- command: the engine's number (squad_pet_rule.lua P.split). Returns true when the ability was asked for.
function P.command(player, command)
    local rule = require('modules/custom/lua/squad_pet_rule')
    local number, which = rule.split(command)
    local name
    for key, value in pairs(rule.COMMANDS) do
        name = value == number and key or name
    end

    local job, pet = player:getMainJob(), player:getPet()
    if name == nil or player:isDead() or (name == 'CALL') ~= (pet == nil) then
        return false
    end

    -- A Puppetmaster can have another pet out through a support job. Deactivate
    -- would dismiss that pet and can even reset Activate when it is at full HP.
    if job == PUP and pet ~= nil and not pet:isAutomaton() then
        return false
    end

    if name == 'CALL' and job == SMN then
        return callAvatar(player, which)
    elseif name == 'MANEUVER' then
        return job == PUP and maneuver(player, which)
    end

    local how = P.USE[name] and P.USE[name][job]
    local id = how and xi.jobAbility[how[1]]
    if id == nil or player:getMainLvl() < how[2] or onRecast(player, id) then
        return false
    end

    if name == 'FIGHT' then
        local target = player:getTarget()
        local petTarget = pet:getTarget()
        if
            target == nil or
            not target:isAlive() or
            (petTarget ~= nil and petTarget:getID() == target:getID()) or
            player:checkDistance(target) > how[3]
        then
            return false
        end

        -- beastmaster.useFight silently skips petAttack past 25 yalms even when
        -- the player is close enough to the enemy. Keep the rule available.
        if job == BST and (player:checkDistance(pet) > 25 or refused(xi.job_utils.beastmaster.checkFight, player, target, id)) then
            return false
        end

        return use(player, id, target)
    elseif name == 'HEEL' then
        return pet:getTarget() ~= nil and use(player, id, player)
    elseif name == 'CALL' then
        local check = job == BST and xi.job_utils.beastmaster.checkCallBeast or job == DRG and xi.job_utils.dragoon.abilityCheckCallWyvern
            or xi.job_utils.puppetmaster.onAbilityCheckActivate
        if refused(check, player, player, id) then
            if job == BST and player:canUseMisc(xi.zoneMisc.PET) then
                P.tell(player, 'jug', 'Equip a jug in Ammo for Call Beast. Gear sets apply to squad mates only.')
            end

            return false
        end
    elseif name == 'REWARD' or name == 'REPAIR' then
        if pet:getHPP() == 0 or pet:getHPP() >= 100 then
            return false
        end

        local reward = name == 'REWARD'
        if refused(reward and xi.job_utils.beastmaster.checkReward or xi.job_utils.puppetmaster.onAbilityCheckRepair, player, player, id) then
            P.tell(player, name, reward and 'Equip Pet Food in Ammo for Reward. Gear sets apply to squad mates only.' or 'Repair needs Automaton Oil in your ammo slot, and your automaton near you.')
            return false
        end
    end

    return use(player, id, player)
end

-- the engine's listener on your own character (SQUAD_PET_REQUEST): always answers in SQUAD_PET_DONE
function P.onRequest(player, command)
    player:setLocalVar('SQUAD_PET_DONE', 0)
    if os.time() < player:getLocalVar('GAMBIT_PET_NEXT') then
        return
    end

    local ok, done = pcall(P.command, player, tonumber(command) or 0)
    if not ok then
        print('[gambits] own pet command failed: ' .. tostring(done))
    elseif done == true then
        player:setLocalVar('GAMBIT_PET_NEXT', os.time() + P.AGAIN_SECS)
        player:setLocalVar('SQUAD_PET_DONE', 1)
    end
end

return P
