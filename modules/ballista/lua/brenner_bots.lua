-----------------------------------
-- XI: Forever Offline: Brenner on demand, the bot players in a match (2026-12-21).
-- A third of a side keeps: it stays by its lit burners, digs for petras to repair them, answers a burner that is
-- being hit, closes one that is open, and hunts whoever carries a flame off. The rest raid: they beat down the
-- nearest lit burner of the other side together, take its flame and run it home. Once their own side has every burner
-- lit, most raiders come back to keep it that way. Healing, casting, items and fighting are those of Ballista
-- (ballista_bots.lua).
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.ballista = xi.ballista or {}

local game  = xi.ballista.games.brenner
local kit   = xi.ballista.bots.kit
local rule  = xi.ballista.brennerConfig
local play  = xi.ballista.brennerPlay
local state = game.state

local casters = set{ xi.job.BLM, xi.job.RDM, xi.job.SCH, xi.job.WHM, xi.job.SMN, xi.job.GEO }

game.roleFor = function(bot, match, teamIdx)
    local keepers, others = 0, 0
    for _, member in pairs(match.bots) do
        if member.team == teamIdx then
            if member.role == 'keeper' then
                keepers = keepers + 1
            else
                others = others + 1
            end
        end
    end

    local wanted = math.max(1, math.floor(match.fill * play.KEEPERS_SHARE))
    if keepers >= wanted then
        return 'raider'
    end

    -- Those who cast keep well. Whoever comes last keeps if nobody has yet.
    if casters[bot:getMainJob()] or keepers + others >= match.fill - 2 then
        return 'keeper'
    end

    return 'raider'
end

-- The nearest of these burners, and how far it is. weigh adds to the distance.
local function nearest(bot, sites, weigh)
    local best
    local bestScore    = math.huge
    local bestDistance = math.huge
    for _, site in ipairs(sites) do
        local distance = game.distanceTo(bot, site)
        local score    = distance + (weigh and weigh(site) or 0)
        if score < bestScore then
            best, bestScore, bestDistance = site, score, distance
        end
    end

    return best, bestDistance
end

-- Walks to a burner and uses it. True when that was its turn.
local function useSite(bot, member, site)
    kit.standDown(bot)

    local isWalking = kit.walkTo(bot, member, site.x, site.y, site.z, play.USE_REACH)
    local t         = GetSystemTime()
    if not isWalking and t >= (member.talkAt or 0) then
        member.talkAt = t + play.TALK_EVERY
        local npc     = GetNPCByID(site.npcId)
        if npc then
            BotTalk(bot:getID(), npc)
        end
    end

    return true
end

-- Whoever carries a flame of ours away, within reach.
local function thiefNear(bot, match, member, reach)
    for id, carry in pairs(match.carriers) do
        local thief = carry.team ~= member.team and GetPlayerByID(id) or nil
        if
            thief and
            thief:isAlive() and
            thief:getZoneID() == game.zone and
            bot:checkDistance(thief) <= reach
        then
            return thief
        end
    end

    return nil
end

-- Its target of now, let go of when it fell, got away, or is a burner that is no longer lit.
local function currentFoe(bot, leash)
    local foe = bot:isEngaged() and bot:getTarget() or nil
    if not foe then
        return nil
    end

    if
        foe:isDead() or
        bot:checkDistance(foe) > leash or
        foe:isMob() and not foe:isSpawned()
    then
        BotAttackOff(bot:getID())
        return nil
    end

    return foe
end

-- The Posten that is after it.
local function guardOnIt(bot, match, member)
    for _, site in ipairs(match.sites) do
        local isNear = site.team ~= member.team and game.distanceTo(bot, site) < rule.guardLeash
        if isNear then
            local guard  = GetMobByID(site.guardId)
            local target = guard and guard:isSpawned() and guard:isAlive() and guard:getTarget() or nil
            if target and target:getID() == bot:getID() then
                return guard
            end
        end
    end

    return nil
end

local function fight(bot, member, st, foe)
    member.busy = 'fighting'
    local on    = bot:isEngaged() and bot:getTarget() or nil
    if on and on:getID() ~= foe:getID() then
        BotAttackOff(bot:getID())
    end

    kit.fightTurn(bot, member, st, foe)
end

-- Digs around a burner, and stands by it with a petra when it needs one.
local function digBy(bot, member, site, entry)
    local t = GetSystemTime()
    kit.standDown(bot)
    member.busy = 'keeping'

    if t < (member.stillUntil or 0) then
        return
    end

    local mob     = game.burnerMob(site)
    local isWorn  = mob and mob:getHPP() < 100 - rule.petraHealth
    local hasSome = entry:getHeldPetras() > 0
    if isWorn and hasSome then
        kit.walkTo(bot, member, site.x, site.y, site.z, rule.petraReach - 3)
        return
    end

    if
        not member.post or
        member.postSite ~= site or
        t >= (member.postUntil or 0) or
        kit.isStuck(bot, member)
    then
        local angle = math.randomFloat(0, 2 * math.pi)
        local away  = math.randomFloat(5, 12)
        member.post      = { x = site.x + math.cos(angle) * away, y = site.y, z = site.z + math.sin(angle) * away }
        member.postSite  = site
        member.postUntil = t + 40
        member.last      = nil
    end

    local isWalking, isRefused = kit.walkTo(bot, member, member.post.x, member.post.y, member.post.z, 3)
    if isWalking then
        if isRefused then
            member.post = nil
        end

        return
    end

    member.last = nil
    if t >= (member.digAt or 0) and entry:getHeldPetras() < 3 then
        member.digAt      = t + play.DIG_WAIT
        member.stillUntil = t + play.DIG_STILL
        BotQuarry(bot:getID())
    end
end

local function keep(bot, st, member, entry, seen, match)
    local t    = GetSystemTime()
    local open = nearest(bot, game.sitesOf(match, member.team, state.OPEN))
    if open and game.canClose(open) then
        member.busy = 'closing'
        useSite(bot, member, open)
        return
    end

    local lit    = game.sitesOf(match, member.team, state.LIT)
    local called = nearest(bot, lit, function(site)
        return t - site.hitAt <= play.ALARM and 0 or 1000
    end)

    local foe = currentFoe(bot, play.KEEPER_REACH + 15) or kit.chooseFoe(bot, seen, member.team, play.KEEPER_REACH)
    if foe then
        fight(bot, member, st, foe)
        return
    end

    -- Too hot to close yet: it waits beside it.
    if open then
        member.busy = 'closing'
        kit.standDown(bot)
        kit.walkTo(bot, member, open.x, open.y, open.z, play.USE_REACH)
        return
    end

    if called and t - called.hitAt <= play.ALARM then
        member.busy = 'answering'
        kit.walkTo(bot, member, called.x, called.y, called.z, 6)
        return
    end

    -- Each keeper has a burner of its own, while there are enough.
    local post = lit[(member.place % math.max(1, #lit)) + 1] or game.sitesOf(match, member.team)[1]
    digBy(bot, member, post, entry)
end

local function raid(bot, st, member, entry, seen, match)
    local others         = 1 - member.team
    local open, distance = nearest(bot, game.sitesOf(match, others, state.OPEN))
    if open and distance <= play.TAKE_REACH then
        member.busy = 'taking'
        useSite(bot, member, open)
        return
    end

    -- The burner already hit is worth more than the nearest one: together they bring it down.
    local target, away = nearest(bot, game.sitesOf(match, others, state.LIT), function(site)
        local mob = game.burnerMob(site)

        return mob and mob:getHPP() * 0.4 or 0
    end)

    -- At the burner it hits the burner, whoever else is there: only an open one can be robbed.
    local mob = target and away <= 16 and game.burnerMob(target) or nil
    if mob then
        fight(bot, member, st, mob)
        return
    end

    -- On the way it answers whoever is after it.
    local foe = currentFoe(bot, 25) or kit.chooseFoe(bot, seen, member.team, play.RAIDER_REACH, bot:getID()) or guardOnIt(bot, match, member)
    if foe then
        fight(bot, member, st, foe)
        return
    end

    if not target then
        keep(bot, st, member, entry, seen, match)
        return
    end

    member.busy = 'raiding'
    kit.standDown(bot)
    kit.walkTo(bot, member, target.x, target.y, target.z, 5)
end

-- What it does in Brenner.
game.turn = function(bot, st, member, entry, seen)
    local match = xi.ballista.match
    if not match.isFighting or match.isOver then
        kit.standDown(bot)
        return
    end

    if match.carriers[bot:getID()] then
        local cold = nearest(bot, game.sitesOf(match, member.team, state.COLD))
        if cold then
            member.busy = 'carrying'
            useSite(bot, member, cold)
            return
        end
    end

    local isKeeper = member.role == 'keeper'
    local thief    = thiefNear(bot, match, member, isKeeper and play.CHASE_REACH or play.CHASE_REACH / 2)
    if thief then
        fight(bot, member, st, thief)
        return
    end

    -- With every burner lit there is nothing left to bring home: two raiders in three stay to hold them.
    if isKeeper or match.completeSince[member.team] and member.place % 3 ~= 0 then
        keep(bot, st, member, entry, seen, match)
        return
    end

    raid(bot, st, member, entry, seen, match)
end
