-----------------------------------
-- XI: Forever Offline: Pankration, phase 5 part 4 (2026-12-12). Co-op matches: two trainers who are both in The
-- Colosseum fight it out in one cage, each giving orders to their own monster.
-- The build plan's co-op fights (Dec 12):
--   A ladder challenge against a player who is here and free becomes an invite: they have INVITE_SECONDS to answer
--   at any registrar. If they accept, both trainers go to the cage's command platform and the match starts. If they
--   turn it down, or don't answer in time, the challenger's next try fights their monster as it defends on its own.
--   "Challenge someone here" at a registrar asks another trainer here to a friendly match: no ladder, no ranks, the
--   usual experience and jettons for both.
-- Not retail: retail Pankration had no player against player matches.
-- Kept in memory only: an invite is lost if the server restarts, and the challenge then fights the snapshot.
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.pankration = xi.pankration or {}

xi.pankration.INVITE_SECONDS = 120   -- how long the other trainer has to answer
xi.pankration.RIVALS_SHOWN   = 4     -- trainers listed under "Challenge someone here" (a menu holds 5 options)

-- Live invites, by the invited trainer's ID: { from, cage (key), challenge (nil for a friendly match), expires }.
xi.pankration.invites = xi.pankration.invites or {}

local function system(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function sendMenu(player, menu)
    player:timer(50, function(p)
        -- (2026-12-18) made to fit the one chat packet a menu travels in (pankration_shop.lua fitMenu)
        p:customMenu(xi.pankration.fitMenu and xi.pankration.fitMenu(p, menu) or menu)
    end)
end

local function isBot(id)
    return BotIsBot ~= nil and BotIsBot(id) == true
end

local function hasOfficial(player)
    local item = player:findItem(xi.item.OFFICIAL_SOUL_REFLECTOR)
    local data = item and item:getExData()
    return data ~= nil and (data.poolId or 0) ~= 0
end

local function whatFor(invite)
    if invite.challenge then
        return invite.challenge.title or 'a ladder challenge'
    end

    return 'a friendly match'
end

-- Free to fight a live match now: in The Colosseum, not in a match, nothing booked or waiting to be confirmed, with
-- an official reflector's monster.
local function isFree(player)
    if not player or player:getZoneID() ~= xi.zone.THE_COLOSSEUM then
        return false
    end

    local id = player:getID()
    if isBot(id) or xi.pankration.matches[id] then
        return false
    end

    if
        player:getCharVar(xi.pankration.vars.BOOKED) ~= 0 or
        player:getCharVar(xi.pankration.vars.RESULT) ~= xi.pankration.result.NONE
    then
        return false
    end

    return hasOfficial(player)
end

-- The live invite to this trainer, or nil. One that ran out is cleared, and for a challenge counts as turned down.
local function liveInvite(targetId)
    local invite = xi.pankration.invites[targetId]
    if not invite then
        return nil
    end

    if os.time() > invite.expires then
        xi.pankration.invites[targetId] = nil
        if invite.challenge then
            xi.pankration.declined[invite.from] = targetId
        end

        return nil
    end

    return invite
end

xi.pankration.liveInvite = liveInvite

-- Whether this trainer can be asked to a live match now.
xi.pankration.canTakeInvite = function(target)
    return isFree(target) and liveInvite(target:getID()) == nil
end

-- True while this challenger's invite to this trainer waits for an answer.
xi.pankration.inviteWaiting = function(fromId, targetId)
    local invite = liveInvite(targetId)
    return invite ~= nil and invite.from == fromId
end

xi.pankration.sendInvite = function(player, target, cage, challenge)
    xi.pankration.invites[target:getID()] =
    {
        from      = player:getID(),
        cage      = cage.key,
        challenge = challenge,
        expires   = os.time() + xi.pankration.INVITE_SECONDS,
    }

    local invite = xi.pankration.invites[target:getID()]
    system(target, string.format('%s asks you to %s in the %s cage, your monster against theirs with both of you giving orders. Talk to any registrar within %d minutes to answer.',
        player:getName(), whatFor(invite), cage.name, math.floor(xi.pankration.INVITE_SECONDS / 60)))
end

local function declineInvite(player)
    local invite = xi.pankration.invites[player:getID()]
    xi.pankration.invites[player:getID()] = nil
    if not invite then
        return
    end

    local from = GetPlayerByID(invite.from)
    if invite.challenge then
        xi.pankration.declined[invite.from] = player:getID()
        if from then
            system(from, string.format('%s turned down the live match. Ask the official again and their monster will defend on its own.', player:getName()))
        end
    elseif from then
        system(from, string.format('%s turned down your friendly match.', player:getName()))
    end

    system(player, 'You turned it down.')
end

local function acceptInvite(player)
    local invite = liveInvite(player:getID())
    xi.pankration.invites[player:getID()] = nil
    if not invite then
        system(player, 'That invite ran out.')
        return
    end

    local host = GetPlayerByID(invite.from)
    local hostFree = host ~= nil and
        host:getZoneID() == xi.zone.THE_COLOSSEUM and
        not xi.pankration.matches[invite.from] and
        hasOfficial(host)
    if not hostFree then
        system(player, 'The other trainer has gone or is busy now.')
        return
    end

    if not isFree(player) then
        system(player, 'You need to be free, with your official soul reflector, to fight now.')
        return
    end

    local cage   = xi.pankration.cages[invite.cage]
    local ok, why = xi.pankration.startCoopMatch(host, player, cage, invite.challenge)
    if not ok then
        system(player, why)
        system(host, why)
    end
end

-- The registrar shows a live invite first. Returns true when it did.
xi.pankration.inviteMenu = function(player, cage)
    local invite = liveInvite(player:getID())
    if not invite then
        return false
    end

    local from = GetPlayerByID(invite.from)
    if not from then
        xi.pankration.invites[player:getID()] = nil
        return false
    end

    local inviteCage = xi.pankration.cages[invite.cage]
    sendMenu(player,
    {
        title   = string.format('%s asks you to %s (%s cage)', from:getName(), whatFor(invite), inviteCage.name),
        options =
        {
            { 'Accept and fight now', acceptInvite },
            { 'Turn it down', declineInvite },
            { 'Other business', function(p)
                xi.pankration.mainMenu(p, cage)
            end },
        },
    })
    return true
end

-- "Challenge someone here": up to RIVALS_SHOWN other trainers who are free, for a friendly match in this cage.
xi.pankration.rivalMenu = function(player, cage)
    if not isFree(player) then
        system(player, 'You need to be free, with your official soul reflector, to ask someone to a match.')
        return
    end

    local options = {}
    for _, other in ipairs(player:getZone():getPlayers()) do
        if
            #options < xi.pankration.RIVALS_SHOWN and
            other:getID() ~= player:getID() and
            xi.pankration.canTakeInvite(other)
        then
            local otherId = other:getID()
            table.insert(options, { other:getName(), function(p)
                local target = GetPlayerByID(otherId)
                if not target or not xi.pankration.canTakeInvite(target) then
                    system(p, 'That trainer can\'t take a match right now.')
                    return
                end

                xi.pankration.sendInvite(p, target, cage, nil)
                system(p, string.format('I\'ve asked %s. They have %d minutes to answer at a registrar.',
                    target:getName(), math.floor(xi.pankration.INVITE_SECONDS / 60)))
            end })
        end
    end

    if #options == 0 then
        system(player, 'Nobody else here is free for a match right now.')
        return
    end

    table.insert(options, { 'Never mind', function(p)
    end })
    sendMenu(player, { title = 'Ask someone to a friendly match', options = options })
end
