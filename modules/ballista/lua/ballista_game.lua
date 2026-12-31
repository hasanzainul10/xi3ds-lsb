-----------------------------------
-- XI: Forever Offline: Ballista on demand, the game itself (2026-12-21).
-- It runs on the engine's private match (scripts/globals/conflict/diorama.lua), in Diorama Abdhaljs-Ghelsba: dig up
-- petras, knock out the other side for Gate Breach, throw the petras at the rook.
--
-- A game in xi.ballista.games holds:
--   name, zone, camps            what it is called and where each side starts
--   purse                        the points it pays: name, get(player), add(player, amount)
--   whyClosed()                  nil, or why it cannot be played on this server now
--   open(match)                  creates the engine's match. False when it cannot
--   begin(match, conflict)       everyone is seated: the briefing starts. False when it cannot
--   tick(match, conflict, t)     once a second while it is played (optional)
--   isOver(match)                the result is known, and the rewards are due
--   winner(match, conflict)      team index, or nil for a draw
--   conclude(match, conflict)    ends it before its time
--   close(match)                 clears what the game itself put up
--   roleFor(match, team, bot)    what a new bot does (optional: half a side hunts and half digs)
--   turn(bot, st, member, ...)   what a bot does each second, once it has healed itself and others (ballista_bots.lua)
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('ballista_game')

xi = xi or {}
xi.ballista = xi.ballista or {}

local config    = xi.ballista.config
local fieldZone = xi.zone.DIORAMA_ABDHALJS_GHELSBA

local game =
{
    name  = 'Ballista',
    zone  = fieldZone,
    camps = xi.ballista.camps,
}

xi.ballista.games.ballista = game

game.purse =
{
    name = 'Ballista Points',

    get = function(player)
        return player:getCurrency('ballista_point')
    end,

    add = function(player, amount)
        player:addCurrency('ballista_point', amount, xi.settings.main.CAP_CURRENCY_BALLISTA)
    end,

    take = function(player, amount)
        player:delCurrency('ballista_point', amount)
    end,
}

game.whyClosed = function()
    local zone = GetZone(fieldZone)
    if not zone then
        return 'the field is closed (Diorama Abdhaljs-Ghelsba is not running on this server)'
    end

    if zone:getConflict() and xi.conflict.isMatchUnderway(zone) then
        return 'another match is using the field'
    end

    return nil
end

game.open = function(match)
    local session = xi.conflict.diorama.openSession(GetZone(fieldZone), { mcId = 0, levelCap = match.cap }) -- 0: nobody is its Master of Ceremonies
    local rules   = session.rules
    rules.briefingSeconds      = config.briefingSeconds
    rules.matchSeconds         = match.minutes * 60
    rules.midMatchEntry        = true
    rules.entryCancel          = true
    rules.tempItemDistribution = true
    rules.rooks                = config.rookMask

    if not xi.conflict.diorama.openEntries(session) then
        xi.conflict.diorama.sessions[fieldZone] = nil
        return false
    end

    match.session = session

    return true
end

game.begin = function(match)
    if not xi.conflict.diorama.startMatch(match.session) then
        return false
    end

    match.endsAt = match.session.matchEnd

    return true
end

game.isOver = function(match)
    return match.session.phase == xi.conflict.diorama.phase.ENDED
end

game.winner = function(match, conflict)
    return conflict:getWinningTeam()
end

game.conclude = function(match, conflict)
    xi.conflict.diorama.conclude(match.session, conflict)
end

game.close = function()
    xi.conflict.diorama.sessions[fieldZone] = nil
end

-----------------------------------
-- Hooks
-----------------------------------
-- One team, one party: teammates near the kill get Gate Breach too. The engine gives it to the killer's own party,
-- and calls this for each of them.
local spreading = false

m:addOverride('xi.conflict.onConflictGateBreach', function(entry, timeline, shortGateBreach, alreadyHadGateBreach)
    super(entry, timeline, shortGateBreach, alreadyHadGateBreach)

    local player = entry:getPlayer()
    if
        spreading or
        alreadyHadGateBreach or
        config.teamBreachRange <= 0 or
        not player or
        not xi.ballista.sideOf(player:getID())
    then
        return
    end

    spreading = true
    for _, other in ipairs(entry:getConflict():getEntries()) do
        local teammate = other:getPlayer()
        if
            teammate and
            other:getTeamIndex() == entry:getTeamIndex() and
            teammate:getID() ~= player:getID() and
            teammate:isAlive() and
            not other:hasGateBreach() and
            teammate:checkDistance(player) <= config.teamBreachRange
        then
            other:addGateBreach()
        end
    end

    spreading = false
end)

-- The rook comes up halfway between the camps, not on any of its own spots.
m:addOverride('xi.conflict.rook.emerge', function(rook, rookInfo)
    if xi.ballista.match and xi.ballista.match.game == game and config.rookSpot then
        super(rook, { pos = { config.rookSpot } })
        return
    end

    super(rook, rookInfo)
end)

return m
