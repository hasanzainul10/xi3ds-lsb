-----------------------------------
-- FFXI Offline: bot players out hunting, part "think" of bots_hunt.lua.
-- A player asks a bot party to move, and H.think: one second of a bot's hunt.
--
-- bots_hunt.lua loads its parts in this order with its H table (what other files call) and P (what the
-- parts share): data, util, camps, fight, pull, think, parties. A part takes the names it uses from the
-- parts before it through P (the copies below) and hands its own on at its end. (2026-12-18: the one file
-- had reached Lua's limit of 200 locals; the code itself is as it was.)
-----------------------------------
local H, P = ...
if P == nil then
    return -- run on its own (the server's FileWatcher re-runs a file that changed): bots_hunt.lua loads it
end

local BACK_RUN = P.BACK_RUN
local CAMP_RADIUS = P.CAMP_RADIUS
local HOME_AFTER_DEATH = P.HOME_AFTER_DEATH
local MELEE_STOP = P.MELEE_STOP
local NO_WAY_MOVE = P.NO_WAY_MOVE
local PULL_IN = P.PULL_IN
local PULL_LOOKS = P.PULL_LOOKS
local PULL_STALL = P.PULL_STALL
local RAISE_WAIT = P.RAISE_WAIT
local RISKY_KEEP = P.RISKY_KEEP
local SCAN_EVERY = P.SCAN_EVERY
local SHOOT_RANGE = P.SHOOT_RANGE
local STUCK_PLACE = P.STUCK_PLACE
local campDanger = P.campDanger
local canCarryOn = P.canCarryOn
local canProvoke = P.canProvoke
local canShoot = P.canShoot
local claimed = P.claimed
local d2 = P.d2
local deathLoopTurn = P.deathLoopTurn
local fightTurn = P.fightTurn
local findCamp = P.findCamp
local foeOn = P.foeOn
local freeMob = P.freeMob
local groundPoint = P.groundPoint
local grounded = P.grounded
local handOff = P.handOff
local healTurn = P.healTurn
local heldAdd = P.heldAdd
local inCamp = P.inCamp
local isBot = P.isBot
local levelRange = P.levelRange
local maybePass = P.maybePass
local mobsOf = P.mobsOf
local needsRest = P.needsRest
local now = P.now
local onGround = P.onGround
local onWalkingMap = P.onWalkingMap
local partyBots = P.partyBots
local partyCanRaise = P.partyCanRaise
local partyFit = P.partyFit
local partyThreat = P.partyThreat
local passBy = P.passBy
local pets = P.pets
local pick = P.pick
local pullSpell = P.pullSpell
local rangedPullTurn = P.rangedPullTurn
local realPlayersIn = P.realPlayersIn
local rested = P.rested
local rnd = P.rnd
local senses = P.senses
local sleepTurn = P.sleepTurn
local standIn = P.standIn
local startErrand = P.startErrand
local stopHunt = P.stopHunt
local walkRoute = P.walkRoute
local wantsErrand = P.wantsErrand

local state -- the brains' state table from bots.lua (H.setup, bots_hunt_util.lua, hands it to every part)
P.onSetup[#P.onSetup + 1] = function(v)
    state = v
end

local walkSafe = P.walkSafe

-----------------------------------
-- (2026-12-18) a player asks a bot party to move: "go away", "this is my spot", "I'm camping here", "scram" ... in a tell
-- to any member (bots.lua xi.bots.onTell -> H.onMoveAsk). Words, not the chat AI: it works the same with AI chatter on
-- or off. Only near its camp (MOVE_NEAR yalms), once per MOVE_EVERY s. The party finishes its fight, then (H.moveAway)
-- takes another camp in the zone (the camp finder keeps 80 yalms from you), else another zone of its levels with room,
-- else it ends (its bots go on with their day). The camp it left stays closed to bot parties for MOVE_CLOSE s.
-- (2026-12-19) Safeguards: only a party of MOVE_MIN bots or more moves (one or two bots say there is room and stay), and
-- you must be within MOVE_NEAR yalms of its camp.
-----------------------------------
H.MOVE_NEAR, H.MOVE_EVERY, H.MOVE_CLOSE, H.MOVE_MIN = 50, 180, 3600, 3
H.MOVE_PHRASES = {
    'go away', 'move away', 'get lost', 'move now', 'move please', 'please move', 'pls move', 'plz move', 'can you move',
    'could you move', 'would you move', 'can u move', 'can you guys move', 'can you all move', 'move it', 'move along',
    'move camp', 'move your camp', 'move ur camp', 'change camp', 'find another camp', 'find another spot',
    'find a new camp', 'find a new spot', 'find your own camp', 'find your own spot', 'go somewhere else', 'go elsewhere',
    'camp somewhere else', 'camp elsewhere', 'somewhere else', 'another camp', 'another spot', 'this is my spot',
    'this is my camp', 'this is our spot', 'this is our camp', 'this spot is mine', 'this spot is ours',
    'this camp is mine', 'this camp is ours', "i'm camping here",
    'im camping here', 'i am camping here', "we're camping here", 'were camping here', 'we are camping here',
    'i was here first', 'we were here first', "you're in my spot", 'youre in my spot', "you're in my camp",
    'youre in my camp', "you're in our spot", "you're in our camp", 'stealing my camp', 'stealing my spot',
    'stealing our camp', 'camp stealer', 'beat it', 'buzz off', 'back off', 'get out', 'get outta here',
    'take a hike', 'bugger off', 'piss off', 'leave now', 'leave please', 'please leave', 'pls leave', 'go home',
    'leave camp', 'leave the camp', 'leave my camp', 'leave our camp', 'leave this camp', 'leave the spot', 'leave my spot',
    'leave this spot', 'leave this area', 'leave here',
}
H.MOVE_WORDS = { move = true, leave = true, scram = true, shoo = true, begone = true, away = true, out = true,
    vamoose = true, skedaddle = true, git = true, mine = true }
H.MOVE_NOT = { "don't move", 'dont move', 'do not move', "don't leave", 'dont leave', 'do not leave', "don't go", 'dont go' }
H.MOVE_SAY = {
    ok = { "Oh, sorry! We'll find another spot.", "No problem, we'll move once this fight is done.",
        'Sorry about that! Moving on after this one.', "Ah, didn't see you there. We'll go somewhere else.",
        "Okay okay, we're moving.", "Fair enough, it's all yours. We'll head out." },
    small = { "There's only two of us, we'll stay out of your way.", "We're just a duo, there's room for both of us!",
        "It's only the two of us, we won't take your mobs." },
    solo = { "It's just me, I'll stay out of your way.", "Only me here, there's room for both of us!",
        "I'm solo, I won't take your mobs." },
    far = { "We're not camping near you, though.", "Hm, we're not anywhere near you, I think?" },
    busy = { "We're already on our way, just finishing this fight.", 'Moving already, give us a sec!' },
    idle = { "We're not camping anywhere right now.", "I'm not camping anywhere right now." },
}

-- true when the line asks to move away
function H.isMoveAsk(text)
    local s = string.lower(tostring(text or '')):gsub('\226\128\153', "'"):gsub('`', "'"):gsub("[^%w' ]", ' ')
    s = ' ' .. s:gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '') .. ' '
    for _, n in ipairs(H.MOVE_NOT) do
        if s:find(' ' .. n .. ' ', 1, true) then
            return false
        end
    end

    for _, p in ipairs(H.MOVE_PHRASES) do
        if s:find(' ' .. p .. ' ', 1, true) then
            return true
        end
    end

    local bare = s:gsub(' please ', ' '):gsub(' pls ', ' '):gsub(' plz ', ' '):gsub(' now ', ' '):gsub(' you ', ' ')
    bare = bare:gsub(' u ', ' '):gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '')
    return H.MOVE_WORDS[bare] == true
end

-- the answer, by tell to `to`
function H.moveSay(bot, to, kind)
    local list = H.MOVE_SAY[kind] or H.MOVE_SAY.ok
    local text = list[math.random(#list)]
    if type(BotTell) == 'function' then
        pcall(BotTell, bot:getID(), to, text)
    end

    return text
end

-- a tell to `bot` from player `from` (a name): true when it was a move request (answered), false: not one
function H.onMoveAsk(bot, from, text)
    if not H.isMoveAsk(text) then
        return false
    end

    local player = type(from) == 'string' and type(GetPlayerByName) == 'function' and GetPlayerByName(from) or nil
    if player == nil or isBot(player) then
        return false
    end

    local leader = bot
    local st = state[bot:getID()]
    if not (st and st.hunt and st.hunt.leaderOf) and bot:getPartySize() > 1 then
        leader = bot:getPartyLeader() or bot
    end

    local party = partyBots(leader)
    for _, m in ipairs(party) do
        if not isBot(m) then
            return false -- (a party with a real player in it: not a bot party, the other answers take it)
        end
    end

    local lst = state[leader:getID()]
    local h = lst and lst.hunt
    if not h or not h.camp then
        print(string.format('[bots] %s asks %s to move: it is not camping anywhere', from, bot:getName()))
        H.moveSay(bot, from, 'idle')
        return true
    end

    local okP, pp = pcall(function()
        return player:getPos()
    end)
    if player:getZoneID() ~= h.zone or not okP or d2(pp, h.camp) > H.MOVE_NEAR * H.MOVE_NEAR then
        print(string.format("[bots] %s asks %s to move: its party's camp is not near them", from, bot:getName()))
        H.moveSay(bot, from, 'far')
        return true
    end

    return H.moveAskParty(leader, party, h, player, pp, bot)
end

-- once the party and its camp near you are known: too small, already moving, or it moves. `speaker` answers.
function H.moveAskParty(leader, party, h, player, pp, speaker)
    local from, t = player:getName(), now()
    if #party < H.MOVE_MIN then
        print(string.format('[bots] %s asks %s to move: only %d bot(s), under %d: it stays', from, leader:getName(), #party,
            H.MOVE_MIN))
        H.moveSay(speaker, from, #party > 1 and 'small' or 'solo')
        return true
    end

    if h.moveAsk or t < (h.moveAskAt or -1e9) + H.MOVE_EVERY then
        H.moveSay(speaker, from, 'busy')
        return true
    end

    h.moveAsk, h.moveAskAt = { by = player:getName(), at = t }, t
    local zoneId = h.zone
    local list = H.wayDanger[zoneId] or {}
    H.wayDanger[zoneId] = list
    list[#list + 1] = { x = h.camp.x, z = h.camp.z, lvl = 99, untilT = t + H.MOVE_CLOSE, name = "a player's camp" }
    if H.onWayBlockSpot then
        pcall(H.onWayBlockSpot, zoneId, h.camp, 99, t + H.MOVE_CLOSE)
    end

    print(string.format("[bots] %s asks %s to move (%d yalms from its camp): it moves after this fight, and its camp stays closed for %d minutes",
        from, leader:getName() .. "'s party", math.floor(math.sqrt(d2(pp, h.camp))),
        math.floor(H.MOVE_CLOSE / 60)))
    H.moveSay(speaker, from, 'ok')
    return true
end

-- the party leaves no bot behind: its members go home and look for something else to do (ROOM_WAIT)
function H.endPartyNow(bot, st, h, party, why)
    local t = now()
    if #party > 1 then
        pcall(H.partyEndSay, bot, h, party, t, why)
    end

    for _, m in ipairs(party) do
        local ms = m:getID() ~= bot:getID() and state[m:getID()]
        if ms then
            ms.hunt, ms.goHome, ms.noRoomUntil = nil, true, t + H.ROOM_WAIT
            BotLeaveParty(m:getID())
        end
    end

    st.noRoomUntil = t + H.ROOM_WAIT
    return stopHunt(bot, st, true)
end

-- (in H.think) asked to move: nothing while any member fights; then another camp here, another zone, or the end.
-- Returns 'zoning' / 'home' as H.think does, nil when it stays in the zone.
function H.moveAway(bot, st, h, party)
    for _, m in ipairs(party) do
        if m:isEngaged() then
            return nil
        end
    end

    local by = h.moveAsk and h.moveAsk.by or 'a player'
    h.moveAsk = nil
    local who = bot:getName() .. (#party > 1 and "'s party" or '')
    local lvl = math.min(bot:getMainLvl(), h.huntLvl or 99)
    local probe = senses and senses.probe(party)
    local levels = #party > 1 and H.partyLevels(party, h) or nil
    local camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe, nil, nil, levels)
    if camp then
        h.camp, h.skip, h.risky, h.riskyWhy, h.empty = camp, {}, nil, nil, 0
        print(string.format('[bots] %s moves away, as %s asked: a camp elsewhere in the zone', who, by))
        return nil
    end

    if #party <= 1 then
        print(string.format('[bots] %s moves away, as %s asked: no other camp for it here, it ends this hunt', who, by))
        return stopHunt(bot, st, true)
    end

    local zoneId, newCamp
    if not H.bandFull(lvl) then
        zoneId, newCamp = H.partyCamp(lvl, #party, probe, bot:getZoneID(), levels)
    end

    if not zoneId or zoneId == bot:getZoneID() then
        return H.endPartyNow(bot, st, h, party, string.format('asked to move by %s, no room for it anywhere', by))
    end

    local okZ, zName = pcall(function()
        return GetZone(zoneId):getName()
    end)
    print(string.format('[bots] %s moves away, as %s asked: no other camp here, it leaves for %s', who, by,
        okZ and zName or ('zone ' .. zoneId)))
    h.zone, h.camp, h.noWayMoves, h.skip, h.risky, h.riskyWhy = zoneId, newCamp, 0, {}, nil, nil
    for _, m in ipairs(party) do
        local mst = m:getID() ~= bot:getID() and state[m:getID()]
        if mst and mst.hunt then
            mst.hunt.zone, mst.hunt.camp = zoneId, newCamp
        end
    end

    BotStop(bot:getID())
    local g = grounded(GetZone(zoneId), newCamp)
    bot:setPos(g.x, g.y, g.z, 0, zoneId)
    return 'zoning'
end

-- (2026-12-11, the 11:22 session: with a real player in Valkurm, a party pulled a flying Night_Bats with a spell; at its camp the
-- melee could not walk to it (bots.cpp's strict walk near a real player) and never hit it, the leader stood, and the RDM
-- and WHM fell 23 times in 70 minutes: Home Point, back, fall again. The pull give-up never saw it: the pull had landed.)
-- A fight whose monster has lost no HP for H.FIGHT_STALL s is one this party cannot win. It lets the monster be and
-- leaves for a camp in another zone (H.noWayEscape's last step): the only sure way to shake off a monster that keeps
-- hitting it, since partyThreat takes such a monster up again at any camp in its reach. A bot alone ends its hunt.
-- (A function of H, not a local: the main chunk is at Lua's 200-local limit, H.think at the 60-upvalue limit.)
-- Returns true when it gave the fight up.
-- (2026-12-11, the 15:22 session: 45 of 57 pull give-ups came after 13-18 s, the puller "0 nearer", a way there:
-- the monster had walked off as the puller went for it, e.g. a Stink_Bats picked at 54 yalms was at 86. Each counted
-- as "no way to it" (h.noWay, a camp given up after NO_WAY_MOVE of them) and was skipped 10 minutes.) The puller
-- walked, and the monster is WANDER_FAR yalms or more from where it stood when it was picked: it wandered off. It is
-- let go for WANDER_SKIP s only, and it says nothing about the camp.
H.WANDER_FAR = 10
H.WANDER_SKIP = 60
function H.pullWandered(bot, h, target)
    if not (h.pullMobAt and h.pullStartAt) then
        return false
    end

    local m, b = target:getPos(), bot:getPos()
    local function far(p, q, r)
        local dx, dz = p.x - q.x, p.z - q.z
        return dx * dx + dz * dz >= r * r
    end

    return far(m, h.pullMobAt, H.WANDER_FAR) and far(b, h.pullStartAt, 3)
end

-- (2026-12-11, the 13:40 session: Lorin's party gave up 9 fights in an hour with no kill) the monster the leader
-- fights, once the pull landed (it is on someone). Members took the leader's target only when the leader was engaged,
-- and a leader that stays back to cast (WHM, BLM, BRD, SMN, a RDM set to range) never is: the melee stood at camp
-- while the monster chewed on the healer. (Still out pulling, far from camp: the member code holds the camp.)
function H.leaderFight(lh)
    if not (lh and lh.phase == 'fight' and lh.target) then
        return nil
    end

    local mob = GetMobByID(lh.target)
    if mob and mob:isAlive() and mob:getTarget() ~= nil then
        return mob
    end

    return nil
end

H.FIGHT_STALL = 120 -- s
function H.fightStall(bot, st, h, party, target, t)
    local tid = target:getID()
    local hpp = target:getHPP()
    if h.stallId ~= tid or hpp < (h.stallHPP or 101) then
        h.stallId, h.stallHPP, h.stallAt = tid, hpp, t -- (a new fight, or it lost HP: the wait starts over)
        return false
    end

    if t - (h.stallAt or t) < H.FIGHT_STALL then
        return false
    end

    -- (no percent sign in a print: the server's logger takes it for a format and the whole line is lost)
    print(string.format('[bots] %s%s gives up its fight with %s Lv%d: it lost no HP in %d s (still at %d of 100), nobody can get at it',
        bot:getName(), #party > 1 and "'s party" or '', target:getName(), target:getMainLvl(), t - h.stallAt, hpp))
    h.skip = h.skip or {}
    h.skip[tid] = t + 600
    claimed[tid] = nil
    for _, m in ipairs(party) do
        if m:isEngaged() then
            BotAttackOff(m:getID())
        end

        BotStop(m:getID())
    end

    h.target, h.attacking, h.fightAt, h.pullPhase, h.pullRanged = nil, nil, nil, nil, nil
    h.stallId, h.stallHPP, h.stallAt = nil, nil, nil
    h.bad, h.holdSince = nil, nil
    h.phase = 'find'
    h.noWayMoves = 2 -- (straight to the last step: another zone)
    H.noWayEscape(bot, st, h, string.format('a fight with %s it could not win', target:getName()))
    return true
end

function H.think(bot, st)
    local h = st.hunt
    local id = bot:getID()
    local t = now()
    if not bot:isDead() and bot:getZoneID() == h.zone then
        onGround(bot, h, t) -- (2026-12-05: the strict walk gives a bot off the ground no way at all)
    end

    if bot:isDead() then
        if not h.deadAt and bot:getPartySize() > 1 then
            deathLoopTurn(bot, h, nil, t) -- (2026-12-05: counted, a camp where the party keeps falling is given up)
        end

        if not h.deadAt then
            H.noteKiller(bot, st)
        end

        h.deadAt = h.deadAt or t
        if h.target then
            claimed[h.target] = nil
            h.target = nil
        end

        local others = {}
        for _, m in ipairs(partyBots(bot)) do
            if m:getID() ~= id and m:isAlive() and state[m:getID()] and state[m:getID()].hunt then
                others[#others + 1] = m
            end
        end

        -- (2026-12-04: "if leader dies, another bot takes the lead temporary and the leader comes back") a fallen
        -- leader hands the lead (camp, timer) to the best puller still standing; it gets it back once it is up again at
        -- camp. (The party used to stand at its body, then follow it to its Home Point.) Not in a Level Sync party:
        -- the sync is its leader's own, so the party holds the camp until it is back.
        if h.leaderOf and not h.sync and #others > 0 then
            local here = {}
            for _, m in ipairs(others) do
                if m:getZoneID() == bot:getZoneID() then
                    here[#here + 1] = m
                end
            end

            local heir = #here > 0 and standIn(here) or nil
            local deadAt = h.deadAt
            if heir and handOff(bot, st, h, heir, 'it fell: the lead is theirs until it is back') then
                -- (a stand-in leader that falls in turn: the lead stays owed to the first one)
                state[heir:getID()].hunt.tempFor = state[heir:getID()].hunt.tempFor or id
                st.hunt.deadAt = deadAt
                h = st.hunt
            end
        end

        -- (2026-12-04) a Raise offered: taken after a short pause, as a player does
        local okR, offered = pcall(function() return bot:hasRaiseTractorMenu() end)
        if okR and offered and BotAcceptRaise then
            h.raiseSeen = h.raiseSeen or (t + rnd(3, 8))
            if t >= h.raiseSeen then
                h.raiseSeen = nil
                if BotAcceptRaise(id) then
                    h.deadAt, h.deadWait = nil, nil
                    print(string.format('[bots] %s is raised', bot:getName()))
                end
            end

            return
        end

        h.raiseSeen = nil

        -- it waits for a Raise when someone in the party can cast one; else (or after RAISE_WAIT) to its Home Point
        -- (2026-12-05) fallen away from the camp (on the way to it): nobody comes to raise it there
        h.deadWait = h.deadWait or ((#others > 0 and partyCanRaise(bot) and inCamp(bot, h, bot:getPos())) and RAISE_WAIT or rnd(HOME_AFTER_DEATH[1], HOME_AFTER_DEATH[2]))
        if t - h.deadAt >= h.deadWait then
            h.deadAt, h.deadWait = nil, nil
            if #others > 0 and bot:getPartySize() > 1 then
                -- the party still hunts: it runs back to it from its Home Point (bots.lua keeps its hunt)
                h.backAt = t + rnd(BACK_RUN[1], BACK_RUN[2])
                print(string.format('[bots] %s goes to its Home Point and runs back to its party', bot:getName()))
            else
                st.hunt = nil
            end

            BotHomepoint(id)
            return 'zoning'
        end

        return
    end

    -- (2026-12-04) back from its Home Point: the run to its party's camp (it comes back as a member)
    if h.backAt then
        if t < h.backAt then
            return
        end

        local lead = bot:getPartyLeader()
        local lh = lead and lead:getID() ~= id and state[lead:getID()] and state[lead:getID()].hunt or nil
        local zoneId, camp = (lh and lh.zone) or h.zone, (lh and lh.camp) or h.camp
        local foe = H.killerAtCamp(bot, st, zoneId, camp)
        h.backSince = h.backSince or t
        if foe and t - h.backSince < H.BACK_WAIT_MAX then
            if not h.backSaid then
                h.backSaid = true
                print(string.format('[bots] %s waits at its Home Point: %s Lv%d that killed it is still at its party\'s camp',
                    bot:getName(), foe:getName(), foe:getMainLvl()))
            end

            h.backAt = t + H.BACK_LOOK
            return
        end

        h.backAt, h.backSince, h.backSaid, st.killer = nil, nil, nil, nil
        if bot:getPartySize() <= 1 or not camp or t >= (h.untilT or 0) then
            st.hunt = nil -- (its party has finished meanwhile: it stays in town)
            if bot:getPartySize() > 1 then
                BotLeaveParty(id)
            end

            return
        end

        print(string.format('[bots] %s is back with its party', bot:getName()))
        if bot:getZoneID() ~= zoneId then
            local g = grounded(GetZone(zoneId), { x = camp.x + 1, y = camp.y, z = camp.z + 1 }) -- (2026-12-05: on the ground, as the strict walk wants it)
            if xi.navguard then xi.navguard.setPos(bot, g.x, g.y, g.z, 0, zoneId, camp) else bot:setPos(g.x, g.y, g.z, 0, zoneId) end
            return 'zoning'
        end

        H.moveTo(id, camp.x + 1, camp.y, camp.z + 1)
        return
    end

    local zone = bot:getZone()
    if not zone then
        return
    end

    -- in a bot party, not the leader: go where the leader is, help it
    local leader = bot:getPartyLeader()
    if leader and leader:getID() ~= id and isBot(leader) then
        -- (2026-12-04: "if a leader dies, they won't follow them forever") the leader is down, or on its run back
        -- from its Home Point: the party does not follow it. It holds the camp, fights what comes at it, raises the
        -- fallen and rests, until the leader is back (or the party's time is up).
        local lst = state[leader:getID()]
        local lhunt = lst and lst.hunt or nil
        if leader:isDead() or (lhunt and lhunt.backAt) then
            h.awaySince = nil
            if t >= (h.untilT or 0) then
                BotLeaveParty(id)
                return stopHunt(bot, st, true)
            end

            -- (2026-12-05) a monster on itself, else one on anyone in the party (with its leader down, nobody looks for
            -- the party: each member does, once every THREAT_EVERY seconds)
            local campZone0, camp0 = (lhunt and lhunt.zone) or h.zone, (lhunt and lhunt.camp) or h.camp
            local mob = foeOn(bot, zone) or partyThreat(bot, h, t,
                (bot:getZoneID() == campZone0 and camp0 and d2(bot:getPos(), camp0) <= 30 * 30) and camp0 or nil)
            if mob and mob:isAlive() then
                BotHeal(id, false)
                fightTurn(bot, h, mob)
                return
            end

            h.attacking = nil
            if healTurn(bot, h) then
                return
            end

            local campZone, camp = (lhunt and lhunt.zone) or h.zone, (lhunt and lhunt.camp) or h.camp
            if camp and bot:getZoneID() == campZone and d2(bot:getPos(), camp) > 6 * 6 then
                BotHeal(id, false)
                local a = (id % 8) * math.pi / 4
                walkSafe(bot, h, { x = camp.x + 2.5 * math.cos(a), y = camp.y, z = camp.z + 2.5 * math.sin(a) })
            elseif not BotIsMoving(id) then
                BotHeal(id, true)
            end

            return
        end

        if leader:getZoneID() ~= bot:getZoneID() then
            h.awaySince = h.awaySince or t
            if t - h.awaySince >= 5 then
                h.awaySince = nil
                local lp = leader:getPos()
                local g = grounded(leader:getZone(), { x = lp.x + 1, y = lp.y, z = lp.z + 1 }) -- (2026-12-05: on the ground)
                if xi.navguard then xi.navguard.setPos(bot, g.x, g.y, g.z, 0, leader:getZoneID(), lp) else bot:setPos(g.x, g.y, g.z, 0, leader:getZoneID()) end
                return 'zoning'
            end

            return
        end

        h.awaySince = nil
        -- what it fights: a monster on itself first, else the leader's, else (2026-12-05) one the leader saw on the
        -- party (its partyThreat look: the members read it, they do not look themselves)
        local mob = foeOn(bot, zone)
        local lh = state[leader:getID()] and state[leader:getID()].hunt or nil
        -- (2026-12-05, stage 3) an add asleep (or being slept) on itself: left alone, the party's target first
        if mob and heldAdd(lh, mob, t) then
            mob = nil
        end

        local partyFoe = not mob and lh and lh.threatId and GetMobByID(lh.threatId) or nil
        if partyFoe and (not partyFoe:isAlive() or passBy(leader, lh, partyFoe)) then
            partyFoe = nil -- (2026-12-05: too strong on the way to camp: the party walks on)
        end

        -- The leader can still be facing its last kill when the next fight reaches camp.
        local target = mob or (leader:isEngaged() and leader:getTarget()) or nil
        if not target or not target:isAlive() then
            target = H.leaderFight(lh) or partyFoe
        end

        local camp = (lh and lh.camp) or h.camp
        if target then
            BotHeal(id, false)
            -- the leader is out pulling: the party holds the camp (each at its own place around it) and takes the
            -- monster when it is brought in. (Everyone used to run out with the leader and fight wherever it was.)
            if not mob and lh and lh.pullPhase and camp and d2(target:getPos(), camp) > PULL_IN * PULL_IN then
                h.attacking = nil
                local a = (id % 8) * math.pi / 4
                local px, pz = camp.x + 2.5 * math.cos(a), camp.z + 2.5 * math.sin(a)
                if d2(bot:getPos(), { x = px, z = pz }) > 2 * 2 and not BotIsMoving(id) then
                    H.moveTo(id, px, camp.y, pz)
                end

                return
            end

            h.camp = camp -- (2026-12-05: the leader's camp of now, for the leash; it was the one at joining)
            fightTurn(bot, h, target)
            return
        end

        h.attacking = nil
        if healTurn(bot, h) then
            return
        end

        -- (2026-12-05) no market trip from a party: a full bag stays with the party until its time is up (the
        -- auction house comes first back in town, bots_craft.lua C.choose)

        if H.memberCatchUp(bot, h, leader, lh, t) then
            return
        end

        h.catchSaid = nil
        -- resting when the leader rests
        if leader:getAnimation() == 33 then
            if pets then
                pcall(pets.rest, bot, h)
            end

            BotHeal(id, true)
        else
            BotHeal(id, false)
            BotFollow(id, leader, 4)
        end

        return
    end

    -- asked to join a bot party: wait (where it is: in town, or out where it hunted alone) for the invite, a minute at most
    if h.phase == 'member' then
        h.waitUntil = h.waitUntil or (t + 60)
        -- (2026-12-03) back from its market errand: its leader invites it again once it is in the party's area
        if h.rejoin and not h.invited and bot:getZoneID() == h.zone then
            local leader = GetPlayerByID(h.rejoin)
            if leader and leader:getZoneID() == h.zone then
                h.invited = true
                BotInvite(h.rejoin, bot)
            end
        end

        if t >= h.waitUntil then
            st.hunt = nil
        end

        return
    end

    -- alone, or leading a bot party
    local party = partyBots(bot)

    -- a new party leader at its camp: now it invites the others
    if h.invite and bot:getZoneID() == h.zone then
        for _, mid in ipairs(h.invite) do
            local m = GetPlayerByID(mid)
            if m and m:getPartySize() <= 1 then
                BotInvite(id, m)
            end
        end

        h.invite = nil
        h.scanAt = t + 25
        BotChat(id, 0, pick(h.syncTo and { 'sync party forming for exp, come along', 'lets go exp, ill sync us', 'inviting for xp, level sync' }
                                      or { 'party forming for exp, come along', 'lets go exp', 'inviting for xp' }))
        if h.syncTo then
            h.syncAt = t + 15
        end
    end

    -- Level Sync on its lowest member, once that member is here (tried again until it holds, a few minutes at most)
    if h.syncTo and t >= (h.syncAt or 0) and BotLevelSync then
        local target = GetPlayerByID(h.syncTo)
        local holds = BotSyncTarget and target and BotSyncTarget(id) == target:getName()
        if holds or not target or (h.syncTries or 0) >= 3 then -- (the server refused it 3 times: they hunt without it)
            h.syncTo, h.syncTries = nil, nil
        elseif target:getZoneID() == bot:getZoneID() and not bot:isEngaged() then
            h.syncTries = (h.syncTries or 0) + 1
            h.syncAt = t + 20
            if BotLevelSync(id, target:getName()) then
                print(string.format('[bots] %s puts Level Sync on %s (level %d)', bot:getName(), target:getName(), target:getMainLvl()))
            end
        else
            h.syncAt = t + 10
        end
    end
    local partyIds = {}
    for _, m in ipairs(party) do
        partyIds[m:getID()] = true
    end

    -- (2026-12-18) a player asked it to move (H.onMoveAsk): after the fight, another camp, another zone, or the end
    if h.moveAsk then
        local moved = H.moveAway(bot, st, h, party)
        if moved then
            return moved
        end
    end

    -- time is up: back to town (the party breaks up)
    if t >= h.untilT and not bot:isEngaged() then
        if #party > 1 then
            pcall(H.partyEndSay, bot, h, party, t, 'its time is up')
        end
        for _, m in ipairs(party) do
            if m:getID() ~= id and state[m:getID()] then
                state[m:getID()].hunt = nil
                state[m:getID()].goHome = true
                BotLeaveParty(m:getID())
            end
        end

        return stopHunt(bot, st, true)
    end

    -- (2026-12-03) its bag is full, no fight going on: a market errand, then back to its camp. Alone only (2026-12-05,
    -- a party does not stand and wait for it; a party bot sells once the party is over)
    if #party <= 1 and wantsErrand(bot, st, h, t) then
        return startErrand(bot, st, h, 'solo')
    end

    -- someone in the party is attacked: the party fights it first, before any rest or new pull (2026-12-05: it used to
    -- notice only a monster on the leader itself, and pulled the next one while a goblin chewed on its healer)
    local hp = bot:getHPP()
    -- (2026-12-05, 16:46: a party "aggro'd a Goblin Tinkerer ... now all bots are just standing there":
    -- stuck 187 yalms from its camp, it looked for monsters on the party within THREAT_REACH of the camp, so a goblin
    -- hitting the leader was nobody's fight; the party rested, the leader sat, stood to defend itself, sat ... each
    -- second) away from its camp, the party looks around itself
    local campHere = bot:getZoneID() == h.zone and h.camp and d2(bot:getPos(), h.camp) <= 30 * 30 and h.camp or nil
    if h.phase ~= 'fight' and (hp < (h.lastHP or 100) or t >= (h.threatAt or 0)) then
        if hp < (h.lastHP or 100) then
            h.threatAt = 0 -- (hurt: look now)
        end

        local mob = partyThreat(bot, h, t, campHere)
        if mob and #party > 1 and passBy(bot, h, mob) then
            h.passed = h.passed or {}
            if not h.passed[mob:getID()] then
                h.passed[mob:getID()] = true
                print(string.format("[bots] %s's party walks on to its camp: %s Lv%d is too strong to stop for", bot:getName(),
                    mob:getName(), mob:getMainLvl()))
            end

            mob = nil
        end

        if mob and h.target ~= mob:getID() then
            if h.target then
                claimed[h.target] = nil
            end

            h.target, h.phase = mob:getID(), 'fight'
            h.fightAt, h.pullPhase, h.pullRanged, h.shots, h.shotAt = t, nil, nil, nil, nil
            h.route, h.routeBack = nil, nil
            claimed[h.target] = id
            BotHeal(id, false)
            if #party > 1 then
                print(string.format('[bots] %s\'s party is attacked by %s: it fights it before anything else', bot:getName(), mob:getName()))
            end
        end
    end

    h.lastHP = hp

    -- (2026-12-05, the evening's log: 50 of 72 bots that fell were caught outside their own fight, most by goblins 10+
    -- levels up roaming through a level 10-14 camp; one Goblin Leecher Lv25 killed a whole party of six) between two
    -- fights the camp is watched: an aggressive monster far too strong for the party coming close, the camp moves away
    -- before it gets there (not a run from a fight: the party is not fighting it)
    if deathLoopTurn(bot, h, party, t) then
        return
    end

    if h.phase ~= 'fight' and campDanger(bot, h, party, t) then
        return
    end

    if h.phase == 'fight' then
        local target = h.target and GetMobByID(h.target)
        if target and target:isAlive() then
            h.fightAt = h.fightAt or t
            sleepTurn(bot, h, party, target, t) -- (2026-12-05, stage 3: an add is put to sleep)
            local untouched = target:getHPP() >= 100 and target:getTarget() == nil
            -- (2026-12-11) the pull landed, but nobody takes HP off it: a fight this party cannot win (H.fightStall)
            if not untouched and H.fightStall(bot, st, h, party, target, t) then
                return
            end

            -- (2026-12-05, the 13:10 session: 12 parties sent their puller out 10 to 19 times each and never touched a
            -- monster, 40 s a try) out to pull and no nearer after PULL_STALL s, not in range yet: no way there
            local stalled, dNow = false, nil
            if untouched and h.pullPhase == 'out' then
                dNow = math.sqrt(d2(target:getPos(), bot:getPos()))
                local reach = (h.pullRanged and SHOOT_RANGE or MELEE_STOP) + 3
                if dNow <= reach or not h.pullBest or dNow < h.pullBest - 2 then
                    h.pullBest, h.pullBestAt, h.pullNudged = math.min(dNow, h.pullBest or dNow), t, nil
                elseif not h.pullNudged and t - (h.pullBestAt or t) >= 5 then
                    h.pullNudged = true -- (2026-12-06: once, before the give-up at PULL_STALL)
                    H.nudge(bot, 'its pull')
                elseif t - (h.pullBestAt or t) >= PULL_STALL then
                    stalled = true
                end
            end

            -- 40 s and it has not even been touched: no way to it (a ledge, a wall, water). Another one.
            if untouched and (stalled or t - h.fightAt >= 40) then
                -- (2026-12-05) why, for the log: how far it got, and what the server says about the ground on each end
                local wandered = h.pullPhase == 'out' and H.pullWandered(bot, h, target)
                if wandered then
                    print(string.format('[bots] %s lets its pull of %s go after %d s: it wandered off (%.0f yalms away now, %.0f when picked)',
                        bot:getName(), target:getName(), t - h.fightAt, dNow or 0, h.pullFrom or 0))
                elseif h.pullPhase == 'out' then
                    local zone = bot:getZone()
                    local okR, reach = pcall(function()
                        return zone:canReach(bot:getPos(), target:getPos())
                    end)
                    print(string.format('[bots] %s gives up its pull of %s after %d s: %.0f yalms away (it came %.0f nearer), %s, the monster %s, a way %s',
                        bot:getName(), target:getName(), t - h.fightAt, dNow or 0, math.max(0, (h.pullFrom or dNow or 0) - (dNow or 0)),
                        onWalkingMap(zone, bot:getPos()) and 'it stands on the ground' or 'it stands OFF the ground',
                        onWalkingMap(zone, target:getPos(), 2.0) and 'on the ground' or 'OFF the ground (it flies?)',
                        okR and (reach and 'exists' or 'does NOT exist') or 'unknown'))
                    h.noWay = (h.noWay or 0) + 1
                end

                h.pullBest, h.pullBestAt = nil, nil
                h.skip = h.skip or {}
                h.skip[h.target] = t + (wandered and H.WANDER_SKIP or 600)
                claimed[h.target] = nil
                if bot:isEngaged() then
                    BotAttackOff(id)
                end

                BotStop(id)
                h.target, h.attacking, h.fightAt, h.pullPhase, h.pullRanged = nil, nil, nil, nil, nil
                h.pullMobAt, h.pullStartAt = nil, nil
                h.phase = 'find'
                -- (2026-12-05) NO_WAY_MOVE pulls in a row it could not get to: this camp is cut off, a camp elsewhere
                -- (2026-12-06: and then further, H.noWayEscape)
                if (h.noWay or 0) >= NO_WAY_MOVE then
                    h.noWay = 0
                    return H.noWayEscape(bot, st, h)
                end

                return
            end

            -- (2026-12-05) out to pull, and something attacks the party meanwhile: the pull is called off, that one first
            if h.pullPhase == 'out' and untouched then
                local foe = partyThreat(bot, h, t, h.camp)
                if foe and foe:getID() ~= h.target then
                    claimed[h.target] = nil
                    BotStop(id)
                    print(string.format('[bots] %s calls off its pull: %s is on the party', bot:getName(), foe:getName()))
                    h.target, target = foe:getID(), foe
                    claimed[h.target] = id
                    h.fightAt, h.pullPhase, h.pullRanged, h.shots, h.shotAt = t, nil, nil, nil, nil
                    untouched = false
                elseif #party > 1 and not canCarryOn(bot, party) then
                    -- (its healer or tank fell while it was on its way: it has not touched the monster yet, so no pull)
                    claimed[h.target] = nil
                    BotStop(id)
                    print(string.format('[bots] %s calls off its pull: its healer or tank is down', bot:getName()))
                    h.target, h.attacking, h.fightAt, h.pullPhase, h.pullRanged, h.shots, h.shotAt = nil, nil, nil, nil, nil, nil, nil
                    h.phase = 'find'
                    return
                end
            end

            -- (2026-12-05, stage 2) out to the monster around the aggressive ones on the way, until it is in pull range
            if h.pullPhase ~= 'back' and untouched and h.route then
                local reach = h.pullRanged and SHOOT_RANGE or 0
                if reach > 0 and d2(target:getPos(), bot:getPos()) <= reach * reach then
                    h.route = nil
                elseif walkRoute(bot, h.route) then
                    return
                else
                    h.route = nil
                end
            end

            -- (2026-12-04) a puller with a ranged weapon shoots it from a distance instead of walking up to it
            if h.pullPhase == 'out' and untouched and h.pullRanged and rangedPullTurn(bot, h, target, t) then
                return
            end

            -- a party leader pulls: out to the monster, and once it is on someone it runs back so the fight is at camp
            if h.pullPhase == 'out' and not untouched then
                h.noWay, h.pullBest, h.pullBestAt, h.stuckTries, h.noWayMoves = 0, nil, nil, nil, nil -- (it got there: a pull landed)
                if d2(target:getPos(), h.camp) > PULL_IN * PULL_IN then
                    h.pullPhase, h.pullUntil = 'back', t + 25 + 6 * #(h.routeBack or {})
                else
                    h.pullPhase = nil
                end
            end

            if h.pullPhase == 'back' then
                if d2(bot:getPos(), h.camp) <= 4 * 4 or t >= (h.pullUntil or 0) or bot:getHPP() < 45 then
                    h.pullPhase, h.routeBack = nil, nil
                elseif h.routeBack and walkRoute(bot, h.routeBack) then
                    return -- (back the way it came, around the aggressive ones)
                else
                    h.routeBack = nil
                    if not BotIsMoving(id) then
                        H.moveTo(id, h.camp.x, h.camp.y, h.camp.z)
                    end

                    return
                end
            end

            H.chainWatch(bot, h, party, target, t)
            fightTurn(bot, h, target)
            return
        end

        claimed[h.target or 0] = nil
        h.target, h.attacking = nil, nil
        h.fightAt, h.pullPhase, h.pullRanged = nil, nil, nil
        h.threatAt = 0 -- (a link or an add still on the party: the next turn takes it, before resting)
        h.bad, h.holdSince = nil, nil -- (stage 4: the next fight is looked at afresh)
        h.phase, h.restSince = needsRest(bot, party) and 'rest' or 'find', nil
        if h.phase == 'rest' then
            BotStop(id)
        end

        return
    end

    if healTurn(bot, h) then
        return
    end

    if h.phase == 'rest' then
        h.restSince = h.restSince or t
        local long = t - h.restSince >= 300 -- (REST_MAX: as a number here, this turn is at LuaJIT's 60-upvalue limit)
        if long and not rested(party) then
            print(string.format("[bots] %s's party has rested 5 minutes: it goes on", bot:getName()))
        end

        if long or rested(party) then
            BotHeal(id, false)
            h.phase, h.restSince = 'find', nil
        else
            if pets then
                pcall(pets.rest, bot, h) -- (a Summoner lets its avatar go: it costs MP)
            end

            BotHeal(id, true)
        end

        return
    end

    -- find: a monster near the camp (a party leader waits until everyone is there)
    if needsRest(bot, party) then
        h.phase, h.restSince = 'rest', nil
        return
    end

    -- (2026-12-04) the lead was only lent while its leader was down: it goes back once that one is up again,
    -- here at camp and not too hurt (between two fights)
    if h.tempFor then
        local back = GetPlayerByID(h.tempFor)
        local bs = back and state[h.tempFor]
        local bl = back and back:getPartyLeader()
        if not (back and bs and bs.hunt and bl and bl:getID() == id) then
            h.tempFor = nil -- (it left the party, or the party is no longer the same)
        elseif back:isAlive() and not bs.hunt.backAt and back:getZoneID() == bot:getZoneID()
                and d2(back:getPos(), h.camp) <= 15 * 15 and back:getHPP() >= 50 then
            local keep = h.pulls
            if handOff(bot, st, h, back, 'it is back: the lead goes back to it') then
                state[back:getID()].hunt.pulls = keep
                return
            end

            h.tempFor = nil
        end
    end

    -- (2026-12-04) someone is down: no new pull without a healer and a tank standing (it holds the camp)
    if #party > 1 and not canCarryOn(bot, party) then
        if not h.holding then
            h.holding = true
            print(string.format('[bots] %s\'s party holds its camp: its healer or tank is down', bot:getName()))
        end

        if d2(bot:getPos(), h.camp) > 3 * 3 then
            BotHeal(id, false)
            walkSafe(bot, h, h.camp)
        elseif not BotIsMoving(id) then
            BotHeal(id, true)
        end

        return
    end

    h.holding = nil
    if #party > 1 then
        local missing = false
        for _, m in ipairs(party) do
            if m:getZoneID() ~= bot:getZoneID() or d2(m:getPos(), bot:getPos()) > 15 * 15 then
                missing = true
            end
        end

        -- (a member that never arrives - dead, stuck, gone home - held the whole party up for good: 90 s at most)
        h.waitSince = missing and (h.waitSince or t) or nil
        if missing and t - h.waitSince < 90 then
            if d2(bot:getPos(), h.camp) > 3 * 3 then
                walkSafe(bot, h, h.camp)
            end

            return
        end
    end

    -- (2026-12-05, a party: a pull 608 yalms off, from a camp it had not reached) a party leader pulls from its camp:
    -- away from it, it walks there first
    if #party > 1 and d2(bot:getPos(), h.camp) > 15 * 15 then
        -- (no nearer for 30 s: no way there; a camp near where it stands)
        local dc = math.sqrt(d2(bot:getPos(), h.camp))
        if not h.toCampBest or dc < h.toCampBest - 2 then
            h.toCampBest, h.toCampAt = dc, t
        elseif t - (h.toCampAt or t) >= 40 then
            -- (2026-12-05, 16:40, a party: three camps "nearby" in a row and it never moved: with a real player in
            -- the zone the server walks bots without the one-way drops of the walking map, so a hollow of the dunes it
            -- got into (pulled, chased) can have no way out at all) a camp the server's own path finder walks it to (a
            -- BotMoveTo that plans a way: it is on its way at once); none after STUCK_PLACE tries: it is boxed in, and
            -- the party is put at a new camp as when it formed (better than standing there for good)
            h.toCampBest, h.toCampAt = nil, nil
            h.stuckTries = (h.stuckTries or 0) + 1
            local lvl = math.min(bot:getMainLvl(), h.huntLvl or 99)
            local probe = senses and senses.probe(party)
            local walkable
            for _ = 1, 6 do
                local camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe, nil, bot:getPos(), H.partyLevels(party, h))
                if camp and H.moveTo(bot:getID(), camp.x, camp.y, camp.z) then
                    walkable = camp
                    break
                end
            end

            if walkable and h.stuckTries < STUCK_PLACE then
                print(string.format("[bots] %s's party cannot get to its camp (%.0f yalms off): a camp it can walk to", bot:getName(), dc))
                h.camp, h.safeWalk, h.safeWalkAt, h.directTo = walkable, nil, t + 10, walkable
                return
            end

            -- (2026-12-05, on a screenshot of a party in a gully of east Valkurm: "This is a good camp but
            -- they're just not doing anything ... The first group should have start pulling and fight") no camp it can
            -- walk to: where it stands is its camp, and it pulls from there (the "no way" pulls still move it on)
            if h.stuckTries < STUCK_PLACE then
                local here = grounded(bot:getZone(), bot:getPos())
                print(string.format("[bots] %s's party cannot get to its camp (%.0f yalms off): it camps where it stands", bot:getName(), dc))
                h.camp, h.safeWalk, h.safeWalkAt = { x = here.x, y = here.y, z = here.z }, nil, 0
                BotStop(bot:getID())
                return
            end

            local camp = walkable or findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe, nil, bot:getPos(), H.partyLevels(party, h)) or h.camp
            camp = grounded(bot:getZone(), camp)
            print(string.format("[bots] %s's party is boxed in (no way out on the walking map, %d tries): it is put at a new camp",
                bot:getName(), h.stuckTries))
            h.camp, h.safeWalk, h.safeWalkAt, h.stuckTries = camp, nil, 0, nil
            for k, m in ipairs(party) do
                if m:isAlive() and m:getZoneID() == bot:getZoneID() then
                    local a = k * math.pi / 3
                    local g = grounded(bot:getZone(), { x = camp.x + 2 * math.cos(a), y = camp.y, z = camp.z + 2 * math.sin(a) })
                    BotStop(m:getID())
                    pcall(function()
                        m:setPos(g.x, g.y, g.z, 0)
                    end)
                end
            end

            return
        end

        walkSafe(bot, h, h.camp)
        return
    end

    h.toCampBest, h.toCampAt = nil, nil

    -- (2026-12-04) between two fights: someone else pulls better now (out of ammunition, taking turns ...)
    if maybePass(bot, st, h, party, t) then
        return
    end

    if t < (h.scanAt or 0) then
        return
    end

    h.scanAt = t + SCAN_EVERY
    local lvl = math.min(bot:getMainLvl(), h.huntLvl or 99) -- (a sync party hunts at its lowest member's level)
    -- (2026-12-05) a party takes the monsters its size can handle (partyFit: levels over its weakest member, /check by
    -- it): the lowest first, then the nearest
    local sizeProbe = #party >= 3 and senses and senses.probe(party) or (#party >= 3 and bot) or nil
    if sizeProbe then
        lvl = math.min(lvl, sizeProbe:getMainLvl())
    end

    local levels = sizeProbe and H.partyLevels(party, h) or nil
    local lo, hi = levelRange(lvl, #party >= 3 and #party, levels)

    local players = realPlayersIn(zone)
    local mobs = mobsOf(zone)
    local free = {}
    -- (2026-12-06: "fix camp hopping") a party that found nothing for 3 looks in a row looks 15 yalms farther
    -- out before it thinks of a new camp
    local reach = CAMP_RADIUS + (((h.empty or 0) >= 3 and #party > 1) and 15 or 0)
    -- (2026-12-16, the 20:35 session: 219 camps given up for "nothing to pull here", 170 of them right after the
    -- respawn wait: the monsters here respawn anywhere in their area - 130 to 240 yalms wide in Valkurm, Jugner,
    -- Konschtat, La Theine - out of the 45-60 yalms a party looked) a party about to give its
    -- camp up looks out to PULL_FAR first (H.farLook), as the era's pullers ran out for one; from then on at this camp
    -- every quiet spell ends with a look that far. A monster in another party's hunting circle stays theirs.
    local others = H.farCamps(bot, h, party)
    if others then
        reach = H.PULL_FAR
    end

    for _, mob in ipairs(mobs) do
        local ml = mob:getMainLvl()
        if ml >= lo and ml <= hi then
            local mp = mob:getPos()
            local dc = d2(mp, h.camp)
            if dc <= reach * reach and not (h.skip and (h.skip[mob:getID()] or 0) > t) and
                not (others and H.inOtherCamp(mp, dc, others)) and freeMob(mob, bot, players, partyIds) then
                local fit = 0
                if sizeProbe then
                    fit = partyFit(sizeProbe, mob, #party, lvl, levels)
                elseif #party <= 2 then
                    fit = H.soloFit(bot, mob) -- (2026-12-11: alone, easy prey to decent challenge at most)
                end

                if fit then
                    free[#free + 1] = { mob = mob, d = d2(mp, bot:getPos()), fit = fit }
                end
            end
        end
    end

    table.sort(free, function(a, b)
        if a.fit ~= b.fit then
            return a.fit < b.fit
        end

        return a.d < b.d
    end)

    -- (2026-12-05) the nearest monster that comes alone: none that would link on the way (its kin around it), none
    -- whose pull walks the puller past an aggressive monster that would add. A risky one is passed over for a while.
    -- (2026-12-05, stage 2) one with an aggressive monster near the straight way is still fine when there is a way
    -- around it: the puller walks that way out and back (h.route, h.routeBack)
    local best, bestWay
    local probe = senses and senses.probe(party)
    local nav = function(p)
        local ok, yes = pcall(function()
            return zone:isNavigablePoint(p)
        end)
        return ok and yes == true
    end
    for k, c in ipairs(free) do
        if not senses then
            best = c.mob
            break
        end

        if k > PULL_LOOKS then
            break
        end

        local from = (#party >= 2) and h.camp or bot:getPos()
        -- (2026-12-05) with a real player in the zone the server walks bots by its strict rule: a monster off the
        -- walking map (one that flies) or with no way to it on the map is never reached. Passed over for a while.
        -- (2026-12-05, 17:59, a bot in the Valkurm tunnel: every bat there "no way to it", a new camp every 24 s, no
        -- fight at all: a monster that flies is fought from the ground beside it - the server walks a bot to a spot on
        -- the ground there, not to the monster - so the way is checked to the ground under it, and a flier is fine)
        local cut = false
        if #players > 0 then
            local under = groundPoint(zone, c.mob:getPos())
            local okR, reach = pcall(function()
                return zone:canReach(bot:getPos(), under or c.mob:getPos())
            end)
            cut = (okR and reach == false)
        end

        local links, adds, way = {}, {}, nil
        if cut then
            links = { c.mob } -- (counted as risky below: skipped for RISKY_KEEP s)
        else
            links, adds, way = senses.pullRisk(c.mob, mobs, from, probe, nav)
        end

        if #links == 0 and #adds == 0 then
            best, bestWay = c.mob, way
            break
        end

        -- (2026-12-11) a full, healthy party takes a pull that brings one more of
        -- the same kind now and then (H.takesChance)
        if not cut and #adds == 0 and #links == 1 and sizeProbe and H.takesChance(bot, h, party, links[1], t, function(m)
            return partyFit(sizeProbe, m, #party, lvl, levels) ~= nil
        end) then
            print(string.format("[bots] %s's party takes a chance: %s Lv%d may bring %s Lv%d along (a full, healthy party)",
                bot:getName(), c.mob:getName(), c.mob:getMainLvl(), links[1]:getName(), links[1]:getMainLvl()))
            best, bestWay = c.mob, way
            break
        end

        h.skip = h.skip or {}
        h.skip[c.mob:getID()] = t + RISKY_KEEP
        h.risky = (h.risky or 0) + 1
        if h.riskyOf ~= h.camp then
            h.riskyOf, h.riskySince = h.camp, t -- (the first risky pull seen at this camp)
        end
        -- (2026-12-05) why, for the log: the monster, and the first one that would link or add
        h.riskyWhy = h.riskyWhy or {}
        if #h.riskyWhy < 3 then
            local other = links[1] or adds[1]
            h.riskyWhy[#h.riskyWhy + 1] = cut and string.format('%s Lv%d: no way to it', c.mob:getName(), c.mob:getMainLvl()) or
                string.format('%s Lv%d: %s%s', c.mob:getName(), c.mob:getMainLvl(),
                #links > 0 and (#links .. ' link') or (#adds .. ' add'),
                other and (' (' .. other:getName() .. ' Lv' .. other:getMainLvl() .. ')') or '')
        end
    end

    if best then
        h.risky, h.riskyWhy, h.emptyMoves, h.riskyOf, h.riskySince = nil, nil, nil, nil, nil
        -- (2026-12-06, the morning's log: 183 new camps in 39 min, one pull per camp, most deaths on the walks between
        -- them) the empty looks count in a row: they used to add up over the whole camp, so 6 looks between fights
        -- moved it right after a kill. The camp remembers its last pull: the monsters killed here come back
        h.empty, h.waitSaid = 0, nil
        h.campPullAt, h.campOf = t, h.camp
        -- (2026-12-05) one line per pull, for the combat log: what, how tough to the weakest member, the party's size
        if #party >= 2 then
            local okC, c = pcall(function()
                return (sizeProbe or bot):checkDifficulty(best)
            end)
            local CHECK = { [0] = 'too weak', 'incredibly easy prey', 'easy prey', 'decent challenge', 'even match', 'tough', 'very tough', 'incredibly tough' }
            local hiText = ''
            if levels and levels.highE ~= (sizeProbe or bot) then
                local okH, ch = pcall(function()
                    return levels.highE:checkDifficulty(best)
                end)
                hiText = okH and CHECK[ch] and string.format(', %s to its highest Lv%d', CHECK[ch], levels.high) or ''
            end

            print(string.format('[bots] %s pulls %s Lv%d (%s, party of %d%s%s)', bot:getName(), best:getName(), best:getMainLvl(),
                okC and CHECK[c] or '?', #party, hiText, bestWay and #bestWay > 1 and ', around an aggressive one' or ''))
        end
        -- the detours of its way (not the monster's own spot, the way's last point): out in order, back the other way
        h.route, h.routeBack = nil, nil
        if bestWay and #bestWay > 1 then
            h.route, h.routeBack = {}, {}
            for k = 1, #bestWay - 1 do
                h.route[#h.route + 1] = bestWay[k]
                table.insert(h.routeBack, 1, bestWay[k])
            end
        end

        h.target, h.phase = best:getID(), 'fight'
        h.fightAt = t
        h.pullBest, h.pullBestAt = nil, nil
        h.pullFrom = math.sqrt(d2(best:getPos(), bot:getPos()))
        h.pullMobAt, h.pullStartAt = best:getPos(), bot:getPos() -- (H.pullWandered)
        h.pullPhase = (#party >= 2) and 'out' or nil
        h.pulls = (h.pulls or 0) + (h.pullPhase and 1 or 0)
        h.pullRanged = (h.pullPhase and (canShoot(bot) or canProvoke(bot, h) or pullSpell(bot) ~= nil)) or nil
        h.shots, h.shotAt = nil, nil
        claimed[h.target] = id
        if not h.pullPhase then
            h.routeBack = nil -- (alone: it fights where the monster is, after walking around what is on the way)
        end

        if h.pullRanged or h.route then
            return -- (the next turn walks it into range and shoots, or out along its way)
        end

        fightTurn(bot, h, best)
        return
    end

    -- nothing here: a new camp sometimes, or walk back to the camp
    h.empty = (h.empty or 0) + 1
    -- (2026-12-06) a party that pulled here in the last 4 minutes waits for its monsters to come back (they respawn
    -- where they were) instead of walking off through other monsters to a camp it knows nothing about. Not when every
    -- monster here would link or bring adds: that camp is no good.
    -- (2026-12-16, the 18:09 session: 393 times a party left a camp it had just come to, "nothing to pull here",
    -- without a kill there) a camp the party has not pulled at yet: it waits too, from when it first found nothing
    -- there, for the monsters around it that are down to come back, NEW_CAMP_WAIT s at most (none down: it moves on)
    if h.arrivedOf ~= h.camp then
        h.arrivedOf, h.arrivedAt = h.camp, t
    end

    local waits = false
    if #party > 1 and (h.risky or 0) == 0 then
        if h.campOf == h.camp then
            waits = t - (h.campPullAt or -1e9) < H.campWait(h, party, probe, lvl, t)
        else
            waits = h.camp ~= nil and t - (h.arrivedAt or t) < math.min(H.NEW_CAMP_WAIT, H.campWait(h, party, probe, lvl, t))
        end
    end
    -- (2026-12-06: "a lot of monsters in this game chains and links. That is normal stuff") monsters that would
    -- link or bring adds right now roam: a party watches its camp up to RISKY_WATCH s for one to come clear (each is
    -- looked at again after RISKY_KEEP s) before it gives the camp up (2026-12-16: was 2 minutes, see LINK_EVERY_EASY)
    local watches = #party > 1 and (h.risky or 0) > 0 and h.riskyOf == h.camp and t - (h.riskySince or t) < H.RISKY_WATCH
    if h.empty >= 6 and (waits or watches) then
        h.empty = 3 -- (keeps looking at the wider reach)
        if not h.waitSaid then
            h.waitSaid = true
            if waits and h.campOf ~= h.camp then
                print(string.format("[bots] %s's party waits at its new camp for the monsters to come back (no pull here yet; %s)",
                    bot:getName(), h.respawnWhy or 'its monsters respawn here'))
            elseif waits then
                print(string.format("[bots] %s's party waits at its camp for the monsters to come back (last pull %d s ago; %s)",
                    bot:getName(), t - h.campPullAt, h.respawnWhy or 'its monsters respawn here'))
            else
                print(string.format("[bots] %s's party waits at its camp for a monster to come clear of its kin (%d would link or bring adds now)",
                    bot:getName(), h.risky))
            end
        end
    elseif h.empty >= 6 and H.farLook(bot, h, party) then
        h.empty, h.waitSaid = 3, nil -- (3 more looks, PULL_FAR out)
    elseif h.empty >= 6 then
        h.empty, h.waitSaid = 0, nil
        local wasRisky = (h.risky or 0) > 0
        -- (2026-12-05) monsters here, but every one would link or bring adds: a camp elsewhere
        if wasRisky then
            print(string.format('[bots] %s: %d pulls here would have linked, brought adds or had no way: a new camp (%s)', bot:getName(), h.risky,
                table.concat(h.riskyWhy or {}, '; ')))
            h.riskyWhy = nil
            h.risky = nil
        end

        local camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe, nil, bot:getPos(), H.partyLevels(party, h))
        -- (2026-12-05, 18:00: two bots, each hunting alone, "standing in tunnel without doing anything":
        -- a new camp nearby every 24 s, the same corner, the same monsters that link) 3 camps in a row whose monsters
        -- would all link or bring adds: a party takes a camp anywhere in the zone; a bot alone ends this hunt (its next one may be elsewhere)
        -- (only camps with monsters it would not take: one simply empty - all killed, waiting for them to come back - is not)
        h.emptyMoves = wasRisky and (h.emptyMoves or 0) + 1 or 0
        if h.emptyMoves >= 3 then
            h.emptyMoves = 0
            if #party <= 1 then
                print(string.format('[bots] %s finds nothing it can fight around here: it ends this hunt', bot:getName()))
                return stopHunt(bot, st, true)
            end

            camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe, nil, nil, H.partyLevels(party, h)) or camp
            print(string.format("[bots] %s's party finds nothing to fight around here: a camp elsewhere in the zone", bot:getName()))
            wasRisky = true -- (said: no second line below)
        end

        if camp then
            if #party > 1 and not wasRisky then
                print(string.format("[bots] %s's party finds nothing to pull here: a new camp", bot:getName())) -- (2026-12-05: it moved silently)
            end

            h.camp = camp
        end
    end

    if d2(bot:getPos(), h.camp) > 10 * 10 then
        walkSafe(bot, h, h.camp)
    end
end
