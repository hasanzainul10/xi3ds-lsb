-----------------------------------
-- func: besieged
-- desc: Shows how the three armies stand. With a name an army sets out (march) or attacks at once (now).
-- Includes the original Al Zahbi scene and seal preview commands.
-----------------------------------
require('scripts/globals/siege')
-----------------------------------
---@type TCommand
local commandObj = {}

commandObj.cmdprops =
{
    permission = 1,
    parameters = 'sssi'
}

local names =
{
    mamook   = xi.besieged.stronghold.MAMOOK,
    halvung  = xi.besieged.stronghold.HALVUNG,
    arrapago = xi.besieged.stronghold.ARRAPAGO,
}

local armies =
{
    mamool = xi.besieged.stronghold.MAMOOK,
    troll  = xi.besieged.stronghold.HALVUNG,
    undead = xi.besieged.stronghold.ARRAPAGO,
}

local outcomes =
{
    start = xi.besieged.outcome.START,
    win   = xi.besieged.outcome.WIN,
    loss  = xi.besieged.outcome.LOSS,
}

commandObj.onTrigger = function(player, name, how, arg2, arg3)
    if xi.coop and xi.coop.isGuest and xi.coop.isGuest(player) then
        xi.siege.report(player)
        return
    end

    if name == 'cs' or name == 'generals' then
        if player:getZoneID() ~= xi.zone.AL_ZAHBI then
            player:printToPlayer('Besieged previews only work in Al Zahbi.')
        elseif xi.siege.battle then
            player:printToPlayer('Finish the battle before previewing a scene.')
        elseif name == 'generals' then
            local standing = tonumber(how)
            if not standing or standing < 0 or standing > 31 or standing % 1 ~= 0 then
                player:printToPlayer('!besieged generals <standing mask 0-31: 1 Rughadjeen, 2 Gadalar, 4 Mihli, 8 Zazarg, 16 Najelith>')
                return
            end

            SetVolatileServerVariable('[Besieged]GeneralsCaptured', bit.bxor(standing, 31))
            player:printToPlayer(string.format('Serpent Generals standing: %d', standing))
        elseif armies[how] and outcomes[arg2] then
            xi.besieged.startSiegeEvent(player,
            {
                stronghold = armies[how],
                outcome    = outcomes[arg2],
                leader     = arg3 == 1,
            })
        else
            player:printToPlayer('!besieged cs <mamool|troll|undead> <start|win|loss> (leader 0/1)')
        end

        return
    end

    if not xi.besieged.isOn() then
        player:printToPlayer('Besieged is switched off in this world. The host turns it on in the launcher: RULES > Content & quests > Besieged, then STOP and PLAY.')
        return
    end

    if name == 'end' then
        if xi.siege.battle then
            xi.siege.finish(true)
        else
            player:printToPlayer('There is no battle in Al Zahbi.')
        end

        return
    end

    -- More attackers until it is turned off
    if name == 'swarm' then
        local times = how == nil and (xi.siege.get('Swarm') > 1 and 1 or 2) or how == 'on' and 2 or how == 'off' and 1 or tonumber(how)
        if times ~= 1 and times ~= 2 and times ~= 3 then
            player:printToPlayer('!besieged swarm, !besieged swarm (2 or 3), or !besieged swarm off')
            return
        end

        xi.siege.setSwarm(times)
        player:printToPlayer(times > 1 and string.format('Swarm mode on: from the next battle, %d times the attackers.', times) or 'Swarm mode off.')
        return
    end

    -- Stronger armies until it is turned off
    if name == 'hard' then
        local level = how == nil and (xi.siege.get('Hard') > 0 and 0 or 5) or how == 'on' and 5 or how == 'off' and 0 or tonumber(how)
        if not level or level < 0 or level > xi.siege.highest() or level % 1 ~= 0 then
            player:printToPlayer(string.format('!besieged hard, !besieged hard (1 to %d), or !besieged hard off', xi.siege.highest()))
            return
        end

        xi.siege.setHard(level)
        player:printToPlayer(level > 0 and string.format('Hard mode on: from the next battle, every army is at least of level %d%s.', level, xi.siege.march().level >= 5 and ' and comes with its leader' or '') or 'Hard mode off.')
        return
    end

    -- To look at the bars without a battle
    if name == 'gates' then
        local done, shown = xi.siege.showGates(player, tonumber(how))
        player:printToPlayer(not done and 'Not during a battle.' or shown and 'All eight gates are closed. !besieged gates (1 to 8) takes you to one, !besieged gates opens them again.' or 'The gates are open again.')
        return
    end

    -- Who (1 to 15, in the order of siege_prisoners.lua) and where (1 to 3)
    local wins = tonumber(arg2)
    if name == 'capture' then
        local index = tonumber(how) or 0
        if xi.siege.battle then
            player:printToPlayer('Not during a battle.')
        elseif not xi.siege.prisoners.list[index] or not xi.siege.armies[wins] then
            player:printToPlayer('!besieged capture (1 to 15) (1 Mamook, 2 Halvung, 3 Arrapago Reef)')
        elseif xi.siege.prisoners.capture(index, wins) then
            xi.siege.report(player)
        end

        return
    end

    local armyId = name and names[string.lower(name)]
    if not armyId then
        xi.siege.report(player)
        player:printToPlayer('!besieged (mamook / halvung / arrapago) (march / now) (defences in a row), !besieged capture (1 to 15) (1 to 3), !besieged swarm, !besieged hard, !besieged gates, or !besieged end')
        return
    end

    if how and how ~= 'now' and how ~= 'march' then
        player:printToPlayer('!besieged (mamook / halvung / arrapago) (march / now) (defences in a row)')
        return
    elseif arg2 and (not wins or wins < 0 or wins > 2147483646 or wins % 1 ~= 0) then
        player:printToPlayer('Give a whole number of defences in a row.')
        return
    elseif xi.siege.battle or xi.candescence.getHolder() ~= xi.besieged.stronghold.AL_ZAHBI then
        player:printToPlayer('A battle is going on or the beastmen have the Astral Candescence.')
        return
    elseif how ~= 'now' and xi.siege.get('Marching') ~= 0 then
        player:printToPlayer('An army is already marching.')
        return
    elseif how == 'now' and (player:getZoneID() ~= xi.zone.AL_ZAHBI or player:inMogHouse()) then
        player:printToPlayer('Go to Al Zahbi to start an immediate battle.')
        return
    end

    if wins then
        xi.siege.set('Wins', wins)
    end

    if how == 'now' then
        if not xi.siege.start(armyId) then
            player:printToPlayer('Not possible: a battle is going on, or the beastmen have the Astral Candescence.')
        end
    else
        xi.siege.setOut(armyId)
    end
end

return commandObj
