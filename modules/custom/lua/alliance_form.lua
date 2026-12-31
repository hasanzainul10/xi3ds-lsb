-----------------------------------
-- Alliances: forming and keeping the alliance (xi.alliance.form; design 4.1 to 4.6, build step A1).
--
--   !squad alliance                       the line-up, or the alliance once it is formed
--   !squad alliance add <member> pt2      into the line-up (formed: into that party); a squadmate also by its slot number
--   !squad alliance fill pt3 <preset>     the squadmates of a party preset (!squad preset) into that party's line-up
--   !squad alliance form                  calls exactly who is lined up (and the bots in the player's party: pt1) and
--                                         builds the alliance. With nobody lined up for pt2 or pt3 it calls nobody
--   !squad alliance fill                  Fill by job: proposes the whole line-up by job from the player's own members and
--                                         puts it into the line-up, calling nobody (F.fillByJob; "suggest" is its older word)
--   !squad alliance clear                 empties the line-up
--   !squad alliance move <member> pt3     another party
--   !squad alliance kick <member>         out of the line-up (formed: out of the alliance)
--   !squad alliance breakup | disband     end it
--   !squad alliance name pt2 <name>       a name for a party, usable wherever pt2 is (name pt2 off takes it away)
--   /tell Mira join pt2                   a bot player answers yes, no or busy
--
--   * The line-up is kept in the working plan (xi.alliance.plan(controller).lineup): the names per party, lower case.
--   * Forming is the game's own: each AI party is a real party around a leader the alliance picks (hidden: it decides
--     nothing), and that party joins the player's alliance through BotAllianceJoin (bots.cpp), which does what accepting
--     the player's alliance invitation does. The client sees an alliance.
--   * One pass a second per player with an alliance (F.tick, from the bots' heartbeat) puts every member where it is
--     lined up: it calls or logs it in, takes it out of a wrong party, joins it to its party's leader and joins that
--     party to the alliance. The same pass repairs the alliance after a change of area or a log in.
--   * Nothing is taken out of a party, and no party joins or leaves the alliance, while items wait in a treasure pool:
--     the game would lose them (design 4.3). A command that needs it says so; a repair waits.
--   * A player who never types "!squad alliance" has no run here: every function below answers false or nil at once.
--
-- alliance.lua (W0a) keeps the state the other files read: who is registered in which party (A.register), the hidden
-- leaders (record.leaders) and "formed" (A.setFormed, A.end_). This file sets them.
-----------------------------------
xi = xi or {}
-- (2026-12-14) alliances switched off: alliance.lua set nothing up, and this file loads nothing
if rawget(xi, 'alliance') == nil then
    return {}
end

xi.alliance = xi.alliance or {}
local A = xi.alliance
require('modules/custom/lua/call_timer') -- (2026-12-19) xi.callTimer: the call/death timer

-- (published as xi.alliance.form at the end of this file: a load that stops half way leaves no table, and the hooks skip it)
local F = type(A.form) == 'table' and A.form or {}

F.PARTY_MAX    = 6
F.ALLIANCE_MAX = 18
F.FORM_WAIT    = 60  -- seconds the members get to arrive before "form" says what is missing (three times that at most)
F.ZONE_GRACE   = 10  -- seconds after the player changed areas or came back: the game is putting the parties together
F.LEAVE_WAIT   = 3   -- seconds a leave (a packet) gets before the next step for that member
F.LOGIN_EVERY  = 10  -- seconds between two tries to log a bot in
F.JOIN_TRIES   = 12  -- passes a member keeps trying to join its party before it is let go
F.GONE_AFTER   = 20  -- seconds away that are a log out, not a change of area
F.AWAY_END     = 1800 -- seconds away after which the alliance is forgotten (the line-up stays in the plan)
F.BROKEN_AFTER = 2   -- passes with no alliance while the player never left: ended with the game's own command
F.RECOVER_NEAR = 3   -- yalms from the recovery mark at which a raised member sits down
F.RAISE_NEAR   = 40  -- yalms: a raised member that can Raise goes on while a member lies dead this near (the engine's walk reach)
F.REPAIR_FOR   = 30  -- seconds after a change of area in which a lost alliance is built again, not taken as ended
F.BREAK_WAIT   = 5   -- seconds a breakup gets to come through before the player is told the game still shows the alliance
F.ISSUE_HOLD   = 20  -- seconds a party's join must keep failing for the same reason before it is said (the repair pass after a
                      -- change of area or a relog passes through such states)

F.runs     = F.runs or {}     -- [controller char id] = run (below)
F.wantedBy = F.wantedBy or {} -- [member char id] = controller char id
F.breaking = F.breaking or {} -- [controller char id] = { at = second, said = bool }: its breakup is on its way (F.breakup)
F.ended    = F.ended or {}    -- [controller char id] = { at, home, gone }: the alliance that ended while he was away (F.endAway)
-- (2026-12-19) [controller char id] = second: the formed alliance is formed again then, at a log in after a server restart (F.restore)
F.restoreDue = F.restoreDue or {}
-- (2026-12-19) [controller char id] = true: his alliance ended while he was away (F.AWAY_END, co-op); his log in says so (F.endAway)
F.awayEnded  = F.awayEnded or {}
-- (fix 8) char var on the player: 1 while his line-up stands formed. The run is memory only, so after a map server restart this is
-- what tells a formed line-up (formed again at the log in, F.restore) from one never formed (nobody is held back)
F.FORMED_VAR = '[Ally]Formed'

-- run = {
--     id      = controller char id,
--     state   = 'forming' | 'formed',
--     want    = { [member id] = { party = n, name = 'koten', show = 'Koten', kind = 'recruit' | 'bot', at = order } },
--     names   = { [name] = n },      -- lined up, no character yet (a squadmate the call turns into one)
--     issues  = { [key] = line },    -- what could not be done, said once
--     seq, deadline, hardDeadline, zone, settleAt, awayAt, sawAllied, noAlliance, leaderWait = { [n] = second }
-- }

-----------------------------------
-- small helpers
-----------------------------------
local function ready()
    return type(A.plan) == 'function' and type(A.ensure) == 'function' and type(BotIsBot) == 'function' and
        type(BotList) == 'function' and type(BotJoinParty) == 'function' and type(BotAllianceJoin) == 'function'
end

-- lines for a player, one by one (v0.4.27: printToPlayer itself goes on in a further line past 148 bytes, broken at a space)
local function tell(player, lines)
    local channel = xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3 or nil
    local record = rawget(xi, 'record')
    for _, line in ipairs(lines) do
        local text = string.format('[Alliance] %s', line)
        if record ~= nil and next(record.sessions) ~= nil then
            record.answer(player, text)
        end

        if channel ~= nil then
            player:printToPlayer(text, channel)
        else
            player:printToPlayer(text)
        end
    end
end

-- the line-up of the working plan, its three lists there
local function lineupOf(controller)
    local plan = A.plan(controller)
    if type(plan.lineup) ~= 'table' then
        plan.lineup = {}
    end

    for n = 1, 3 do
        if type(plan.lineup[n]) ~= 'table' then
            plan.lineup[n] = {}
        end
    end

    return plan.lineup
end

-- where a name stands in a line-up (alt: its other name, a squadmate lined up before it was a character) -> party, place
local function lineupFind(lineup, name, alt)
    for n = 1, 3 do
        for i, listed in ipairs(lineup[n]) do
            if listed == name or (alt ~= nil and alt ~= '' and listed == alt) then
                return n, i
            end
        end
    end

    return nil
end

-- the members of a run in line-up order: party, then the order they were put in
local function ordered(r)
    local ids = {}
    for id in pairs(r.want) do
        ids[#ids + 1] = id
    end

    table.sort(ids, function(a, b)
        local x, y = r.want[a], r.want[b]
        if x.party ~= y.party then
            return x.party < y.party
        elseif x.at ~= y.at then
            return x.at < y.at
        end

        return a < b
    end)

    return ids
end

-- how many of a run's members are lined up for a party
local function countIn(r, n)
    local count = 0
    for _, w in pairs(r.want) do
        if w.party == n then
            count = count + 1
        end
    end

    for _, party in pairs(r.names) do
        if party == n then
            count = count + 1
        end
    end

    return count
end

-- the real players of the player's own party, the player included
local function realInParty(controller)
    local real = 0
    for _, member in pairs(controller:getParty() or {}) do
        if member:getObjType() == xi.objType.PC and not BotIsBot(member:getID()) then
            real = real + 1
        end
    end

    return math.max(1, real)
end

-- is the character with this id in the entity's alliance (its party, outside one)?
local function allied(entity, id)
    for _, member in pairs(entity:getAlliance() or {}) do
        if member:getID() == id then
            return true
        end
    end

    return false
end

-- a run lets go of a member (the line-up keeps its name). Only what its own player's record holds for it: a bot that
-- plays with another player by now (this run's player logged out, the bot was lined up again) stays registered there
local function drop(r, id)
    r.want[id] = nil
    if F.wantedBy[id] == r.id then
        F.wantedBy[id] = nil
    end

    if type(A.unregister) == 'function' and A.index[id] == r.id then
        A.unregister(id)
    end
end

-- a member's plans of its own end, as when it joins a player by tell (bots.lua joinAskedParty): a bot that leads a hunt
-- or a battlefield run of bots would keep to that plan (bots.lua realLeader)
local function freeForPlayer(id)
    local st = type(xi.bots) == 'table' and type(xi.bots.state) == 'function' and xi.bots.state(id) or nil
    if st == nil then
        return
    end

    st.mode, st.awaySince, st.attacking = 'follow', nil, nil
    st.hunt, st.bf, st.task, st.errand, st.trip, st.seek = nil, nil, nil, nil, nil, nil
end

-----------------------------------
-- words
-----------------------------------
-- 'pt2', 'party2', '2', a party's name; 'party 2' is two words. -> the party number and how many words it took, or nil
F.partyWord = function(controller, words, at)
    local word = string.lower(tostring(words[at] or ''))
    local used = 1
    if (word == 'pt' or word == 'party') and words[at + 1] ~= nil then
        word, used = string.format('pt%s', string.lower(tostring(words[at + 1]))), 2
    end

    local n = tonumber(word:match('^pt([123])$') or word:match('^party([123])$') or word:match('^([123])$'))
    if n == nil and word ~= '' and type(A.partyWord) == 'function' then
        n = A.partyWord(controller, word)
    end

    if n == nil then
        return nil, 0
    end

    return n, used
end

F.partyName = function(controller, n)
    if type(A.partyName) == 'function' then
        return A.partyName(controller, n)
    end

    return string.format('pt%d', n)
end

-- (2026-12-17, server run: "fill" and "form" brought the 17 New characters of a Classic squad) does this character of the player stay home,
-- as in a Classic squad every New one does (squad_recruits.lua R.stayHome)? One that is in the world with the player is here
F.staysHome = function(controller, id)
    local recruits = type(xi.recruits) == 'table' and xi.recruits or {}
    if type(recruits.newBodies) ~= 'function' or recruits.newBodies(controller) == true then
        return false
    end

    for _, member in pairs(controller:getParty() or {}) do
        if member:getID() == id then
            return false
        end
    end

    return true
end

-- who a word names for this player: one of its New squadmates or recruits (by the name of the character or of the
-- squadmate), a squadmate that is not a character yet, or a bot player.
-- -> { id, name, show, kind = 'recruit' | 'mate' | 'bot', mate, alt }, or nil and why (alt: a recruit's name as a squadmate)
F.find = function(controller, word)
    local key = string.lower(tostring(word or ''))
    if key == '' then
        return nil, 'Nobody was named.'
    end

    local pid, home = controller:getID(), nil
    local recruits = type(xi.recruits) == 'table' and xi.recruits or {}
    if type(recruits.of) == 'function' and type(recruits.loadState) == 'function' then
        local st = recruits.loadState()
        for _, id in ipairs((recruits.callableIds or recruits.of)(pid)) do
            local e = st[id]
            local named = e ~= nil and (string.lower(tostring(e.name)) == key or string.lower(tostring(e.mn or '')) == key)
            if named and F.staysHome(controller, id) then
                home = tostring(e.name)
            elseif named then
                return { id = id, name = string.lower(tostring(e.name)), show = tostring(e.name), kind = 'recruit',
                    alt = string.lower(tostring(e.mn or '')), altShow = tostring(e.mn or '') }
            end
        end
    end

    if type(GetSquad) == 'function' then
        local squad = type(rawget(A, 'squadOf')) == 'function' and A.squadOf(controller) or (GetSquad(pid) or {})
        for _, mate in ipairs(squad) do
            if string.lower(tostring(mate.name)) == key then
                return { name = key, show = tostring(mate.name), kind = 'mate', mate = mate }
            end
        end
    end

    if home ~= nil then
        return nil, string.format('%s stays home because V2 is unavailable. Please %s.', home, xi.squad.howNew())
    end

    for id, row in pairs(BotList()) do
        if row.name and string.lower(row.name) == key then
            local owner = type(recruits.ownerOf) == 'function' and recruits.ownerOf(id) or nil
            if owner == pid and type(recruits.callableIds) == 'function' then
                return nil, string.format('%s is not available. Check your recruit list.', row.name)
            elseif owner ~= nil and owner ~= pid then
                return nil, string.format('%s is another player\'s squadmate.', row.name)
            end

            return { id = id, name = key, show = row.name, kind = 'bot' }
        end
    end

    return nil, string.format('Nobody here is called %s.', tostring(word))
end

-- (add, move, and the tell "join pt2") who the player means now. A squadmate and a bot player can have one name, since
-- a squadmate is also found by its squad name: the bot a tell reached is that bot (id); typed, it is the one of the two
-- that is out with the player, and when that does not tell them apart the player is asked for the squadmate's slot. A
-- number is a squadmate's slot. -> as F.find
F.pick = function(controller, word, id)
    local key = string.lower(tostring(word or ''))
    local squad = type(GetSquad) == 'function' and GetSquad(controller:getID()) or {}
    local slot = tonumber(key:match('^%d+$'))
    local named = nil
    for _, mate in ipairs(squad) do
        if slot ~= nil and mate.slot == slot then
            return F.find(controller, mate.name)
        elseif string.lower(tostring(mate.name)) == key then
            named = mate
        end
    end

    if slot ~= nil then
        return nil, string.format('No squadmate is in slot %d.', slot)
    end

    local who, why = F.find(controller, word)
    local ownerOf = type(xi.recruits) == 'table' and xi.recruits.ownerOf or nil
    local twin = nil
    for botId, row in pairs((who ~= nil and who.kind ~= 'bot') and BotList() or {}) do
        if
            row.name and
            string.lower(row.name) == key and
            botId ~= who.id and
            (type(ownerOf) ~= 'function' or ownerOf(botId) == nil)
        then
            twin = { id = botId, name = key, show = row.name, kind = 'bot' }
        end
    end

    if twin == nil then
        return who, why
    elseif id ~= nil then
        return id == twin.id and twin or who
    end

    local mateOut = who.id ~= nil and allied(controller, who.id)
    if mateOut ~= allied(controller, twin.id) then
        return mateOut and who or twin
    end

    local bySlot = named ~= nil and string.format('by its slot, %s', tostring(named.slot)) or 'by its slot number'
    return nil, string.format('Two are called %s: your squadmate and a bot player. Name your squadmate %s; the bot player joins by tell (/tell %s join pt2).',
        twin.show, bySlot, twin.show)
end

-----------------------------------
-- the treasure pool
-----------------------------------
-- items wait in a pool of the player, of a member or of anyone in their alliance (not an area's own pool)
F.poolBusy = function(controller)
    local r = F.runs[controller:getID()]
    local who = {}
    for _, member in pairs(controller:getAlliance() or {}) do
        who[#who + 1] = member
    end

    for id in pairs(r and r.want or {}) do
        who[#who + 1] = GetPlayerByID(id)
    end

    for _, member in ipairs(who) do
        local ok, busy = pcall(function()
            local pool = member:getTreasurePool()
            if pool == nil or pool:getType() == xi.treasurePool.ZONE then -- (an area's own pool keeps its items)
                return false
            end

            for _, item in ipairs(pool:getItems() or {}) do
                if item.id and item.id ~= 0 then
                    return true
                end
            end

            return false
        end)

        if ok and busy then
            return true
        end
    end

    return false
end

F.POOL_LINE = 'Items wait in the treasure pool: lot or pass them first (the game loses them when a party joins or leaves).'

-- (the pass) asked at most once a second per run
local function poolFree(r, controller, t)
    if r.poolAt ~= t then
        r.poolAt, r.poolHeld = t, F.poolBusy(controller)
    end

    if r.poolHeld then
        r.issues.pool = 'Members wait for their party until the treasure pool is empty.'
    end

    return not r.poolHeld
end

-----------------------------------
-- what bots.lua, squad.lua and squad_recruits.lua ask
-----------------------------------
-- (bots.lua think) this bot has a place in an alliance that is formed or forming, and it finds itself without its player
-- (a change of area, a log in, on its way in): it waits to be put back, it does not start a life of its own
F.wanted = function(bot)
    local id = bot:getID()
    local r = F.runs[F.wantedBy[id] or 0]
    if r == nil or r.state == nil or r.want[id] == nil then
        return false
    end

    return r.awayAt == nil or GetSystemTime() - r.awayAt < F.GONE_AFTER
end

-- (2026-12-19, the owner's decision: "If someone logs out with their bots in the field, they should log back in and keep
-- their bots present in the party if possible. Same for squadmates and alliances, so players can quit/reload without
-- having to impose a long time penalty on themselves.") A formed alliance outlives a log out, on purpose or not, and a
-- server restart. This replaces the 2026-12-14 rule that a deliberate /logout (or a restart) ended it.
--   * A relog while the map server runs keeps the run (memory, r.awayAt): the pass brings every member back as after a
--     lost connection. A bot the game logged out meanwhile (bots.cpp, 60 s after the last real player) logs in beside the
--     player again (place, summon), squadmates that were out are logged in by their own tick (squad_recruits.lua).
--   * After a restart the run is gone. What is kept: the line-up (the plan in use, written to alliance_plans.lua's data
--     file a few seconds after each change) and the formed mark (F.FORMED_VAR, a char var). The log in plans a restore
--     (F.loginNote): F.RESTORE_WAIT seconds later, outside a Mog House and a battlefield (F.tick), the saved line-up is
--     formed again as "form" does (F.start), except that a squadmate at home when he left stays home. Until then a
--     squadmate lined up for pt2 or pt3 waits beside him (F.places).
--   * Nothing that brings a member back charges the call/death timer (who.untimed in summon).
-- Only the end of a long absence while another player kept the world going (F.AWAY_END, co-op) still ends it: his next
-- log in with the formed mark (F.awayEnded) clears the mark; for F.ENDED_FOR seconds his recruits and squadmates that come
-- out (squad_recruits.lua asks F.places) are sorted: one lined up for pt1 joins his party while it has room; one lined up
-- for pt2 or pt3, and a pt1 member beyond the room, goes home quietly. One line F.LOGIN_NOTE seconds after the log in
-- says how many went home and that the line-up is saved.
F.LOGIN_NOTE   = 20
F.ENDED_FOR    = 60
F.RESTORE_WAIT = 3 -- seconds after the log in before a formed alliance is formed again (the game puts his party together)
-- home: members already sent home by the caller, counted in the line
F.endAway = function(owner, home)
    local cid = owner:getID()
    if
        home == nil and
        (
            (F.runs[cid] ~= nil and F.runs[cid].state ~= nil) or
            owner:getCharVar(F.FORMED_VAR) ~= 1 or
            not F.awayEnded[cid]
        )
    then
        return F.ended[cid]
    end

    F.awayEnded[cid] = nil
    owner:setCharVar(F.FORMED_VAR, 0)
    F.ended[cid] = { at = GetSystemTime(), home = home or 0, gone = {} }
    owner:timer(F.LOGIN_NOTE * 1000, function(player)
        local ended = F.ended[cid]
        if ended == nil then
            return
        end

        if ended.home > 0 then
            tell(player, { string.format('Your alliance ended when you left: %d %s home. Your line-up is saved: !squad alliance form calls it together again.',
                ended.home, ended.home == 1 and 'member went' or 'members went') })
        else
            tell(player, { 'Your alliance ended when you left. Your line-up is saved: !squad alliance form calls it together again.' })
        end
    end)

    return F.ended[cid]
end

-- (2026-12-19) is a restore of the formed alliance on its way for this player (F.restore)? Planned here when it is not yet:
-- formed mark, no run, and it did not end while he was away. A recruit may ask (F.places) before the log in hook has run.
local function restoreComing(owner)
    local cid = owner:getID()
    if F.restoreDue[cid] ~= nil then
        return true
    end

    local r = F.runs[cid]
    if
        (r ~= nil and r.state ~= nil) or
        F.awayEnded[cid] or
        owner:getCharVar(F.FORMED_VAR) ~= 1
    then
        return false
    end

    F.restoreDue[cid] = GetSystemTime() + F.RESTORE_WAIT
    return true
end

-- (bots_party_keep.lua) the invited bots of the party come back after the alliance, which takes its own pt1 members
F.restorePending = function(player)
    return F.restoreDue[player:getID()] ~= nil
end

-- (alliance_plans.lua, at a log in that is no change of area)
F.loginNote = function(player)
    F.restoreDue[player:getID()] = nil -- (planned again from this log in: one left from a log in that ended before it came)
    if restoreComing(player) then
        return
    end

    F.endAway(player)
end

-- (squad_recruits.lua, the join tick) this recruit's place in its owner's alliance is kept here: the tick neither takes
-- it out of "a party of its own" nor pulls it into the owner's own party. A recruit called while an alliance stands
-- gets the first party with room.
-- With no run: as in a plain party, except while a restore is on its way (2026-12-19: a member lined up for pt2 or pt3
-- waits beside the player for it, F.restore) and in the minute after the log in that ended a formed alliance (F.endAway):
-- then a member lined up for pt2 or pt3, or for pt1 beyond the party's room, goes home quietly and is counted for the one line.
F.places = function(bot, owner)
    -- (fix 5, review 3-B finding 1) a line-up that is not formed never holds a member back from the player's own party:
    -- with no run (/acmd breakup, the end of a long absence, a line-up never formed) the recruit joins as in a plain party.
    -- A relog keeps its run (r.awayAt), so a formed alliance is still waited for then; a restart forms it again (F.restore)
    local cid = owner:getID()
    local r = F.runs[cid]
    if (r == nil or r.state == nil) and restoreComing(owner) then
        local e = type(xi.recruits) == 'table' and type(xi.recruits.loadState) == 'function' and xi.recruits.loadState()[bot:getID()] or nil
        local party = lineupFind(lineupOf(owner), string.lower(bot:getName()), e ~= nil and string.lower(tostring(e.mn or '')) or nil)
        return party ~= nil and party ~= 1
    end

    if r == nil or r.state == nil then
        local ended = F.endAway(owner)
        if ended == nil or GetSystemTime() - ended.at > F.ENDED_FOR then
            return false
        end

        local id = bot:getID()
        if ended.gone[id] then
            return true
        end

        local e = type(xi.recruits) == 'table' and type(xi.recruits.loadState) == 'function' and xi.recruits.loadState()[id] or nil
        local party = lineupFind(lineupOf(owner), string.lower(bot:getName()), e ~= nil and string.lower(tostring(e.mn or '')) or nil)
        local inParty = false
        for _, member in pairs(owner:getParty() or {}) do
            inParty = inParty or member:getID() == id
        end

        if
            party == nil or
            inParty or
            (party == 1 and #(owner:getParty() or {}) < F.PARTY_MAX)
        then
            return false
        end

        -- (home in a moment, not inside the recruit's own tick that asked; quiet: the one line counts it)
        ended.gone[id] = true
        ended.home = ended.home + 1
        owner:timer(100, function(player)
            xi.recruits.dismiss(player, tostring(id), true)
        end)

        return true
    end

    local id = bot:getID()
    if r.want[id] ~= nil then
        return true
    end

    if r.state ~= 'formed' then
        return false
    end

    -- its own party in the line-up while that has room (a party with no leader yet gets this one as its leader); else
    -- (review F5) the first party with room, as for a recruit that is not lined up: a full party would refuse its 12
    -- joins and send it home
    local name = string.lower(bot:getName())
    local lined = lineupFind(lineupOf(owner), name)
    local party = nil
    for n = 1, 3 do
        local room = F.PARTY_MAX - countIn(r, n)
        if n == 1 then
            room = room - realInParty(owner)
        end

        if room > 0 and n == lined then
            party = n
            break
        elseif
            party == nil and
            room > 0 and
            (n == 1 or A.ensure(owner).leaders[n] ~= nil)
        then
            party = n
        end
    end

    if party == nil then
        -- (review F5) said once; it then tries the player's own party, as a recruit called into a full party does
        r.issues[name] = string.format('No place for %s: every party of your alliance is full.', bot:getName())
        return false
    end

    r.seq = r.seq + 1
    r.want[id] = { party = party, name = name, show = bot:getName(), kind = 'recruit', at = r.seq }
    F.wantedBy[id] = r.id
    return true
end

-- (bots.lua, the leader hand-back) a bot that leads a party gives the lead to its player only when that player is in
-- that party: the leader of party 2 or 3 keeps it (design 4.1)
F.keepsLead = function(bot, leader)
    for _, member in pairs(bot:getParty() or {}) do
        if member:getID() == leader:getID() then
            return false
        end
    end

    return true
end

-- (bots.lua xi.bots.onInvite) an invitation for a member that leads a party of an alliance is an alliance invitation: it
-- accepts its own player's, nobody else's. -> true when it was answered here
F.onInvite = function(bot, inviterName)
    -- (a bot no alliance has lined up is not answered here: for a player who never used alliances an invitation to a
    -- bot that leads a party is bots.lua's, as before)
    local id = bot:getID()
    local leader = bot:getPartyLeader()
    if
        leader == nil or
        leader:getID() ~= id or
        F.wantedBy[id] == nil
    then
        return false
    end

    local controller = GetPlayerByID(F.wantedBy[id] or 0)
    local accept = controller ~= nil and string.lower(controller:getName()) == string.lower(tostring(inviterName or ''))
    BotAnswerInvite(id, accept)
    return true
end

-- (squad.lua, the call room) places left for bodies while an alliance stands: the game's 18 less the players and the
-- members. ownBack: the player's own squadmates count as free again (a preset sends them home or calls them anew).
-- -> nil with no alliance: the party's own room counts, as before
F.room = function(player, ownBack)
    local r = F.runs[player:getID()]
    if r == nil or r.state == nil then
        return nil
    end

    local taken = 0
    for _, member in pairs(player:getAlliance() or {}) do
        if member:getObjType() == xi.objType.PC and not BotIsBot(member:getID()) then
            taken = taken + 1
        end
    end

    local mateOf = type(xi.recruits) == 'table' and xi.recruits.mateOf or nil
    for id in pairs(r.want) do
        if not (ownBack and type(mateOf) == 'function' and mateOf(id) ~= nil) then
            taken = taken + 1
        end
    end

    for _ in pairs(r.names) do
        taken = taken + 1
    end

    return F.ALLIANCE_MAX - math.max(1, taken)
end

-- (2026-12-17) is this player's squad New already? Then how to get New squadmates is no answer
local function comesAsNew(player)
    local recruits = rawget(xi, 'recruits')
    return type(recruits) == 'table' and type(recruits.newBodies) == 'function' and recruits.newBodies(player) == true
end

-- (squad.lua callMate) a Classic (Trust) squadmate cannot be in an alliance: the game refuses the alliance while one is
-- out. -> true when the call was refused here
F.refuseClassic = function(player, mate)
    local r = F.runs[player:getID()]
    if r == nil or r.state == nil then
        return false
    end

    local name = tostring(mate and mate.name or 'It')
    if comesAsNew(player) then
        -- (its character could not be made or called: squad_recruits.lua said why, and it would come as a Trust)
        tell(player, { string.format('%s stays home: it has no character now, and a Trust cannot join an alliance.', name) })
        return true
    end

    tell(player, { string.format('%s cannot join an alliance until V2 is available. Please %s.', name, xi.squad.howNew()) })
    return true
end

-----------------------------------
-- death and recovery (design 4.6)
-----------------------------------
-- (bots.lua, the dead branch) it does not go to its Home Point by itself: in an alliance that stands, and in a
-- battlefield or an instance (it could not come back in). Only "release yes" sends it (st.releaseNow), or (2026-12-20, the
-- owner) the player's call, outside a battlefield or an instance (call_timer.lua T.releaseOnCall).
-- (2026-12-17, soak: seven lay for ten minutes in the area their player had left) Only where its player still is: once he is in another
-- area it goes to its Home Point after its wait and comes to him from there. And with plans the row "Wait for Raise" is the wait
-- in an alliance too: it stays only in a battlefield or an instance its player is in, where it could not come back to him
F.staysDown = function(bot, leader)
    if leader == nil or leader:getZoneID() ~= bot:getZoneID() then
        return false
    end

    local function shutIn(e)
        local ok, inside = pcall(function()
            return e:getBattlefield() ~= nil or e:getInstance() ~= nil
        end)

        return ok and inside
    end

    local inside = shutIn(bot) and shutIn(leader)
    if inside or (type(xi.bots) == 'table' and type(xi.bots.planned) == 'function' and xi.bots.planned(bot, leader)) then
        return inside
    end

    local r = F.runs[leader:getID()]
    if r ~= nil and r.state ~= nil and r.want[bot:getID()] ~= nil then
        return true
    end

    if
        type(A.formed) == 'function' and
        A.formed(leader) and
        allied(bot, leader:getID())
    then
        return true
    end

    return false
end

-- (bots.lua, the dead branch; 2026-12-17, review) from when its wait for a Raise counts. Without plans one that staysDown held has no wait
-- of its own: it counts from when its player left, not from its fall (he crossed a zone line for a few seconds, and all who lay
-- there for longer went home), and again from the beginning each time he comes back. With plans from its fall: "Wait for Raise"
F.waitSince = function(bot, st, leader, stays, now)
    local planned = leader ~= nil and type(xi.bots) == 'table' and type(xi.bots.planned) == 'function' and xi.bots.planned(bot, leader)
    if stays and not planned then
        st.heldAt = now
    end

    return (planned or st.heldAt == nil) and st.deadAt or math.max(st.deadAt, st.heldAt)
end

-- (bots.lua, the dead branch) it was raised in an alliance: weak, it does not go back into the fight by itself
-- (2026-12-17, the owner) 'rest' or 'act': what a raised member does while it is weakened, by the row "Weakness" of the Defaults, a
-- tactic or an order, the same in a plain party and in an alliance. Without plans as before: it rests in a formed alliance
F.weakness = function(bot, leader)
    local calls = rawget(A, 'calls')
    local said = type(calls) == 'table' and type(calls.planValue) == 'function' and calls.planValue(bot, leader, 'weakness') or nil
    if said == nil and type(calls) == 'table' and type(calls.plansFor) == 'function' and calls.plansFor(bot, leader) then
        said = 'rest' -- (one the rows have not reached yet: a new plan's row)
    end

    return said or (type(A.formed) == 'function' and A.formed(leader) and 'rest' or 'act')
end

F.raised = function(bot, st, leader)
    if leader ~= nil and F.weakness(bot, leader) == 'rest' then
        st.allyRecover = GetSystemTime()
    end
end

-- (round 7, the owner: a full wipe is likely on alliance content) every fallen member of the player's own line-up goes to its
-- Home Point now and comes back to the player from there, as a plain party's member does (bots.lua dead branch, then its area
-- follow). (2026-12-19, the owner's call/death timer decisions, Q2) no longer without the wait: its trip back from its Home
-- Point starts as it heads there and takes the call/death timer (a town ends it). Another player's members are not in the line-up
-- (r.want) and are left alone. -> how many, and how many of them could not come back (in a battlefield or an instance)
F.releaseFallen = function(controller)
    local r = F.runs[controller:getID()]
    local count, stuck = 0, 0
    for id in pairs(r ~= nil and r.state == 'formed' and r.want or {}) do
        local bot = BotIsOnline(id) and GetPlayerByID(id) or nil
        local st = bot ~= nil and type(xi.bots) == 'table' and type(xi.bots.state) == 'function' and xi.bots.state(id) or nil
        if st ~= nil and bot:isDead() and bot:getHP() == 0 then
            count = count + 1
            st.releaseNow, st.releaseBack = true, true
            local ok, inside = pcall(function()
                return bot:getBattlefield() ~= nil or bot:getInstance() ~= nil
            end)

            if ok and inside then
                stuck = stuck + 1
            end
        end
    end

    return count, stuck
end

-- (round 7, pass) the player went from 0 HP to standing without weakness: back at the Home Point (a Raise or Reraise always
-- weakens). In a formed alliance the fallen members release with the player, in one line
local function leaderReleased(r, controller, t)
    if controller:getHP() == 0 then
        r.leaderDownAt = r.leaderDownAt or t
        return
    end

    if r.leaderDownAt == nil then
        return
    end

    r.leaderDownAt = nil
    if r.state ~= 'formed' or controller:hasStatusEffect(xi.effect.WEAKNESS) then
        return
    end

    local count = F.releaseFallen(controller)
    if count > 0 then
        local how = xi.callTimer.realistic() ~= nil and 'they make their way to you from their Home Points' or
            'they come to you from their Home Points after the call/death timer'
        tell(controller, { string.format('%d fallen %s released with you: %s.', count, count == 1 and 'member' or 'members', how) })
    end
end

-- a call reached this member: its recovery is over
F.callIn = function(member)
    local id = type(member) == 'number' and member or member:getID()
    local st = type(xi.bots) == 'table' and type(xi.bots.state) == 'function' and xi.bots.state(id) or nil
    if st ~= nil and st.allyRecover ~= nil then
        st.allyCalled = true
    end
end

-- a member could cast a Raise now: it knows one (Raise, Raise II, Raise III; the engine's family pick takes the best of
-- them that is off recast) that is not on recast, and has the MP for it
F.raiseReady = function(member)
    for _, id in ipairs({ xi.magic.spell.RAISE, xi.magic.spell.RAISE_II, xi.magic.spell.RAISE_III }) do
        local spell = GetSpell(id)
        if
            spell ~= nil and
            member:hasSpell(id) and
            not member:hasRecast(xi.recast.MAGIC, id) and
            member:getMP() >= spell:getMPCost()
        then
            return true
        end
    end

    return false
end

-- does a weakened member that rests come along now? From WEAK_FAR yalms behind you until it is WEAK_NEAR from you again
F.WEAK_FAR  = 12
F.WEAK_NEAR = 4
F.comesAlong = function(bot, st, leader)
    local far = bot:checkDistance(leader)
    if
        leader:isEngaged() or
        leader:isDead() or
        st.mode == 'stay' or
        st.markHold or
        far <= F.WEAK_NEAR + 1
    then
        st.allyComes = nil
        return false
    end

    local party = type(xi.v2) == 'table' and xi.v2.party or {}
    local okC, camp = pcall(party.campInfo or function() end, leader)
    st.allyComes = (st.allyComes or far > F.WEAK_FAR) and not (okC and camp ~= nil) or nil
    return st.allyComes == true
end

-- (bots.lua think, a living bot with its player) -> true: it does nothing else this turn.
-- Raised and weak: to the "recovery" mark of this area when there is one, then it rests, until its weakness ends or
-- its player calls it in.
F.turn = function(bot, st, leader)
    if st.allyRecover == nil then
        return false
    end

    local id = bot:getID()
    local weak = bot:hasStatusEffect(xi.effect.WEAKNESS)
    if
        st.allyCalled or
        not weak or
        leader == nil or
        F.weakness(bot, leader) ~= 'rest' or
        leader:getZoneID() ~= bot:getZoneID()
    then
        st.allyRecover, st.allyCalled = nil, nil
        if st.resting and bot:getAnimation() == xi.animation.HEALING then
            BotHeal(id, false)
        end

        st.resting = nil
        return false
    end

    if bot:isEngaged() then
        BotAttackOff(id)
    end

    -- (2026-12-17) resting is no reason to let somebody die: its cures, status cures and Raises run while it sits, with plans (the
    -- engine's support rules, bots.lua xi.bots.restRules). It does not walk or sit down in the middle of one
    local rulesFirst = type(xi.bots.restRules) == 'function' and xi.bots.restRules(bot, leader) or false
    if rulesFirst and xi.bots.isCasting(bot) then
        st.restAgain = GetSystemTime() + xi.bots.REST_AGAIN
        st.resting = nil
        return true
    end

    -- (soak 2026-12-14) one that knows Raise and has the MP for it does not walk off to the recovery mark nor sit down
    -- while a member of the alliance lies dead within the engine's walk reach: it stands, or walks to the fallen member the
    -- engine picked (bots.lua raiseWalk), and does nothing else. Held at the mark, the first one raised after a wipe raised
    -- nobody until its weakness wore off; left to its usual turn it sat down again and broke each Raise. Its rules still
    -- decide whether and whom it raises.
    -- (round 7) only with a Raise it could cast now: a weakened raiser whose Raises are all on recast (weakness doubles
    -- the recast) rests and regains MP until one is ready, instead of standing idle for a minute or more
    local raiser = F.raiseReady(bot)

    -- (fix 5, review 3-B finding 2) whoever lies dead in the alliance counts: the player and a second player's members
    -- too (A.all leaves them out). And only a member whose rules raise (the raisers role: a Raise row), and only as many
    -- of the raisers able to now as there are fallen members, in turn order: the others rest
    local dead = 0
    local raisers = raiser and A.role(leader, 'raisers') or {}
    local mine = false
    for _, member in ipairs(raisers) do
        mine = mine or member:getID() == id
    end

    for _, member in pairs(mine and leader:getAlliance() or {}) do
        if
            member:isDead() and
            member:getZoneID() == bot:getZoneID() and
            bot:checkDistance(member) <= F.RAISE_NEAR
        then
            dead = dead + 1
        end
    end

    local deadNear = false
    if dead > 0 then
        local place = 0
        for _, member in ipairs(raisers) do
            if
                member:isAlive() and
                member:getZoneID() == bot:getZoneID() and
                F.raiseReady(member)
            then
                place = place + 1
                if member:getID() == id then
                    deadNear = place <= dead
                end
            end
        end
    end

    if deadNear then
        if bot:getAnimation() == xi.animation.HEALING then
            BotHeal(id, false)
        end

        st.resting = nil
        if type(xi.bots.raiseWalk) == 'function' then
            xi.bots.raiseWalk(bot, st)
        end

        return true
    end

    local zones = A.plan(leader).zones or {}
    local marks = zones[bot:getZoneID()] and zones[bot:getZoneID()].marks or {}
    local mark = marks.recovery
    local marked = type(mark) == 'table' and mark.x ~= nil and mark.z ~= nil
    if marked then
        -- (2026-12-17, soak: it paced between the mark and its player for minutes and never sat) the mark decides: it comes along with
        -- nobody, also one that was on its way to its player when the mark was set (that follow ends)
        if st.allyComes then
            st.allyComes = nil
            BotStop(id)
        end

        local pos = bot:getPos()
        local far = math.sqrt((pos.x - mark.x) ^ 2 + (pos.z - mark.z) ^ 2)
        if far > F.RECOVER_NEAR then
            if bot:getAnimation() == xi.animation.HEALING then
                BotHeal(id, false)
            end

            st.resting = nil
            BotMoveTo(id, mark.x, mark.y or pos.y, mark.z)
            return true
        end
    end

    -- (2026-12-17, with plans, no recovery mark and no camp) you walk on: it gets up, comes along, and rests again where you stop. Not
    -- while you fight: it stays out of that
    if rulesFirst and not marked and F.comesAlong(bot, st, leader) then
        if bot:getAnimation() == xi.animation.HEALING then
            BotHeal(id, false)
        end

        st.resting = nil
        BotFollow(id, leader, F.WEAK_NEAR)
        return true
    end

    if BotIsMoving(id) then
        BotStop(id)
    end

    if
        bot:getAnimation() ~= xi.animation.HEALING and
        not xi.bots.isCasting(bot) and
        GetSystemTime() >= (rulesFirst and st.restAgain or 0)
    then
        BotHeal(id, true)
        st.resting = true
    end

    return true
end

-----------------------------------
-- calling a member over
-----------------------------------
-- as !squad call and !bots come do. -> false and why when it cannot come
-- (2026-12-19, the owner's decision: quitting or reloading costs no wait) who.untimed: a member brought back after a log
-- out or a restart (the pass of a formed alliance, F.restore, bots_party_keep.lua). No call/death timer may be charged or
-- stamped for it. Nothing here reads a timer yet; the call/death timer must leave such a member out.
local function summon(controller, who)
    local id = who.id
    if who.kind == 'mate' then
        local recruits = type(xi.recruits) == 'table' and xi.recruits or {}
        local comesNew = type(recruits.comesNew) == 'function' and recruits.comesNew(controller, who.mate)
        if not comesNew and comesAsNew(controller) then
            return false, string.format('%s cannot get its character now (no bot players run in this world).', who.show)
        elseif not comesNew then
            return false, string.format('%s needs V2. Please %s.', who.show, xi.squad.howNew())
        end

        xi.squad.command(controller, 'call', tostring(who.mate.slot))
        if type(recruits.mateOut) ~= 'function' or recruits.mateOut(controller, who.mate) then
            return true
        end

        -- (it said why in chat: a Mog House, a fall a Raise must end. 2026-12-19, the owner's travel-time decisions: the
        -- call/death timer never refuses a call, it is the time the squadmate travels)
        return false, string.format('%s cannot come now.', who.show)
    end

    if who.kind == 'recruit' then
        local e = xi.recruits.loadState()[id]
        if e == nil then
            return false, string.format('%s is not your squadmate any more.', who.show)
        end

        local why = nil
        if e.out ~= 1 then
            -- (it says itself why not in chat; its few words are the plan's: a Mog House, a fall it waits out)
            local _, whyNot = xi.recruits.call(controller, tostring(id), true)
            why = whyNot
        end

        if e.out ~= 1 then
            return false, why or string.format('%s cannot come now.', who.show)
        end

        return true
    end

    local row = BotList()[id]
    if row == nil then
        return false, string.format('%s is not in this world any more.', who.show)
    end

    local bot = row.online and GetPlayerByID(id) or nil
    -- (2026-12-16, plans; review) battlefields: a bot inside one is not taken out of it, unless it is the player's own; and
    -- nobody is brought into the player's battlefield from outside (logged in or moved beside him): a character enters a
    -- battlefield only through its entrance, as a player does (alliance_entry.lua: Dynamis, which is no battlefield, has
    -- its login spot at the entrance). That member is refused, the others come
    local okC, own = pcall(controller.getBattlefield, controller)
    own = okC and own or nil
    local field = nil
    if bot ~= nil then
        local okB, its = pcall(bot.getBattlefield, bot)
        field = okB and its or nil
    end

    local same = false
    if field ~= nil and own ~= nil then
        local okS, isSame = pcall(function()
            return field:getID() == own:getID() and field:getArea() == own:getArea()
        end)
        same = okS and isSame or rawequal(field, own)
    end

    if field ~= nil and not same then
        return false, string.format('%s is inside a battlefield and cannot leave it now.', who.show)
    elseif own ~= nil and not same then
        return false, string.format('You are inside a battlefield: %s can come in only through its entrance.', who.show)
    end

    if bot ~= nil then
        local with = A.playsWith(controller, id)
        if with ~= nil then
            return false, string.format('%s is playing with %s.', who.show, with)
        end
    end

    freeForPlayer(id)
    -- (2026-12-19, the owner's rule: a relog never charges a call/death timer, and never cancels one that runs) brought
    -- back (who.untimed) while its wait still runs ([Bot]BackAt ahead: its travel time, its Home Point after a fall): not
    -- beside the player. It logs in where it was, or stays where it is; its party join is the caller's, and the zone
    -- follow brings it when the wait is over (bots.lua backReady). bots_party_keep.lua K.waitRunning
    local keep = type(rawget(xi, 'bots')) == 'table' and rawget(xi.bots, 'partyKeep') or nil
    if who.untimed and type(keep) == 'table' and type(keep.waitRunning) == 'function' and keep.waitRunning(controller, id) then
        if not row.online then
            local ok, why = BotLogin(id)
            if not ok then
                return false, string.format('%s could not log in: %s.', who.show, tostring(why))
            end
        end

        return true
    end

    local pos, zone = controller:getPos(), controller:getZoneID()
    -- (2026-12-19, the owner's call/death timer decisions, decision 5 and Q4) in the field a bot player is not put beside
    -- you: one in your area walks over, one elsewhere (or offline: it logs in where it was) travels and arrives after the
    -- call/death timer ([Bot]BackAt, bots.lua zone follow). In a town it comes at once, as before. who.untimed: a member put
    -- back at a log in (the party kept over a log out): neither delayed nor charged, it comes as before. (review) In a town
    -- while your Hardcore floor after its fall runs it travels too, and arrives at the end of the floor
    if not who.untimed and (not xi.callTimer.atOnce(controller) or xi.callTimer.floor(controller, id) > 0) then
        local how, why = xi.callTimer.arrive(controller, id, bot ~= nil and bot:getZoneID() or row.zone)
        if how == 'refused' then
            return false, string.format('%s %s', who.show, why)
        end

        if not row.online then
            local ok, why = BotLogin(id)
            if not ok then
                return false, string.format('%s could not log in: %s.', who.show, tostring(why))
            end
        end

        -- (2026-12-20, the owner's live test: no word for two minutes) how long it travels, and it says so in its party
        -- (call_timer.lua T.tellOnWay; a form or a fill makes one line of them, F.command)
        xi.callTimer.tellOnWay(controller, id, who.show, { prefix = '[Alliance] ' })
        return true
    end

    if not who.untimed then
        xi.callTimer.arrive(controller, id, zone) -- (a town: its call noted, no way back to wait for)
    end

    -- (you are in Dynamis: one that is offline logs in at the entrance and walks in; one that would be removed stays
    -- where it is and you are told why, alliance_entry.lua)
    local entry = xi.alliance.entry
    -- (each on a free place of its own beside you, custom/v2/pace.lua: 12 called at once stood on one spot)
    if not row.online then
        local toZone, rot = zone, pos.rot or 0
        local x, y, z = xi.v2.pace.beside(id, controller)
        if entry and entry.loginSpot then
            toZone, x, y, z, rot = entry.loginSpot(toZone, x, y, z, rot)
        end

        BotPlace(id, toZone, x, y, z, rot)
        local ok, why = BotLogin(id)
        if not ok then
            return false, string.format('%s could not log in: %s.', who.show, tostring(why))
        end
    elseif
        bot ~= nil and
        bot:getZoneID() ~= zone and
        not bot:isDead() and
        not (entry and entry.mayFollow and not entry.mayFollow(bot, controller))
    then
        local x, y, z = xi.v2.pace.beside(bot, controller)
        bot:setPos(x, y, z, pos.rot, zone)
    end

    return true
end

-- (2026-12-16) for the Friends tab's Invite (bots.lua: a resting friend logs in beside the player)
F.summon = summon

-----------------------------------
-- (2026-12-16, plans: DESIGN-plan-menu.md "Members") the plan's pt1 follows who is out, by what the player does
-----------------------------------
-- The rule (the owner, after review): who is in party 1 of the plan changes only by something the player did (called,
-- invited or accepted a member, added one in the menu: in; dismissed, kicked, sent home or released one: out) or by a bot
-- player that is not his own leaving for good (it went to another party or back to its own life). Never by a clock: a
-- squadmate the game sends home for a while (mount wait, town wait, a venture), one lagging through a zone line, a relog,
-- a fall, a cutscene or a battlefield, a member that was called and could not come, all stay in the plan with a state.
F.mirrors = F.mirrors or {} -- [controller char id] = { ids = { [name] = id }, leaving = { [id] = name }, coming = { [name] = true }, cannot = { [name] = why } }

-- the player has plans (squad.lua xi.squad.plansOn: the switch on and New squadmates); the tests' stand-in may lack it
local function plansOn(player)
    local squad = rawget(xi, 'squad')
    if type(squad) ~= 'table' or type(rawget(squad, 'plansOn')) ~= 'function' then
        return false
    end

    return squad.plansOn(player) == true
end

-- pt1 follows who is out: plans on, no alliance forming or formed, not standing in another player's alliance
local function mirroring(controller)
    local r = F.runs[controller:getID()]
    if r ~= nil and r.state ~= nil then
        return false
    end

    return plansOn(controller) and not A.formed(controller) and A.hostName(controller) == nil
end

-- this player's book of who comes, who leaves and who could not come
-- (2026-12-16, review) kept by the player's id, also while the player is away: wantId[name] = the character asked for (a
-- coming member), outside[name] = a newcomer that found no free place in the plan (with the player, not in the plan)
local function bookOf(controller)
    local id = type(controller) == 'number' and controller or controller:getID()
    local m = F.mirrors[id] or { ids = {}, leaving = {}, coming = {}, cannot = {}, wantId = {}, outside = {} }
    m.wantId, m.outside = m.wantId or {}, m.outside or {}
    F.mirrors[id] = m
    return m
end

-- one member into the player's own party now: a squadmate is called (summon); a bot player is invited through the
-- Friends tab's path (xi.bots.invite, which says a refusal itself; without it the answer says so).
-- -> true (and true when the Invite said its own words), or false, why and true when the reason was said already
local function comeOver(controller, who)
    local m = bookOf(controller)
    local ok, why, said = false, nil, false
    if who.id ~= nil then
        m.leaving[who.id] = nil -- (the player wants it back)
    end

    if who.kind ~= 'bot' then
        ok, why = summon(controller, who)
    elseif BotIsOnline(who.id) and allied(controller, who.id) then
        ok = true
    else
        local bots = rawget(xi, 'bots')
        local invite = type(bots) == 'table' and rawget(bots, 'invite') or nil
        if type(invite) == 'function' then
            ok, why = invite(controller, who.show)
            ok, said = ok ~= false, true
        else
            -- (2026-12-16, review) the Friends tab's Invite is the one way a bot player is brought (bots.lua with
            -- bots_friends.lua): without it, said plainly
            ok, why = false, string.format('%s cannot be invited on this server: invite it by tell (/tell %s join).', who.show, who.show)
        end
    end

    if ok then
        m.coming[who.name], m.cannot[who.name], m.wantId[who.name], m.outside[who.name] = true, nil, who.id, nil
        return true, nil, said
    end

    m.coming[who.name], m.cannot[who.name] = nil, why or 'it cannot come now'
    return false, why, said
end

-- one member home: a squadmate (recruit) is dismissed, a bot player that is not the player's own leaves the party and goes
-- back to its own plans. A squadmate in a fight goes when the fight ends (the recruits' pass), a bot's leave is a packet:
-- until it is gone it is "leaving" and the mirror does not put it back. -> the line that says it, or nil when the squad's own
-- command said it
local function sendHome(controller, who)
    local m = bookOf(controller)
    local bots = rawget(xi, 'bots')
    if who.id ~= nil and type(bots) == 'table' and type(rawget(bots, 'cancelJoin')) == 'function' then
        bots.cancelJoin(who.id) -- (an Invite still on its way does not land)
    end

    m.coming[who.name], m.cannot[who.name] = nil, nil
    if who.kind == 'recruit' then
        local shown = (who.altShow or '') ~= '' and who.altShow or who.show
        xi.recruits.dismiss(controller, tostring(who.id), true)
        if BotIsOnline(who.id) and allied(controller, who.id) then
            m.leaving[who.id] = who.name
            return string.format('%s goes home when the fight ends.', shown)
        end

        return string.format('%s goes home.', shown)
    elseif who.kind == 'mate' then
        xi.squad.command(controller, 'dismiss', tostring(who.mate.slot))
        return nil
    end

    if who.id ~= nil and BotIsOnline(who.id) and allied(controller, who.id) then
        BotLeaveParty(who.id)
        m.leaving[who.id] = allied(controller, who.id) and who.name or nil
    end

    if who.id ~= nil and type(A.unregister) == 'function' and A.index[who.id] == controller:getID() then
        A.unregister(who.id)
    end

    return string.format('%s leaves your party and goes back to its own plans.', who.show)
end

-- does this bot player (not the player's own) still belong with the player? No when it is online and has gone: in a party
-- led by someone else, or in no party with plans of its own again (its brain does not follow anyone). Offline (a change of
-- area, it rests) or in no party but still following (the party is being put together again): it does
local function botGone(controller, id)
    local bot = BotIsOnline(id) and GetPlayerByID(id) or nil
    if bot == nil or allied(controller, id) then
        return false
    end

    local leader = bot:getPartyLeader()
    if leader ~= nil then
        return leader:getID() ~= controller:getID()
    end

    local st = type(xi.bots) == 'table' and type(xi.bots.state) == 'function' and xi.bots.state(id) or nil
    return st ~= nil and st.mode ~= 'follow'
end

-- A member who comes into the player's party is put into pt1 (unless it is lined up for pt2 or pt3, or it is leaving); a bot
-- player that is not his own and went for good is taken out. Run every second (F.tick) and at the 'member' event. When pt1
-- is full, who is out wins over a member of the plan that is not. -> true when pt1 changed
F.mirror = function(controller)
    if not mirroring(controller) then
        return false
    end

    local cid = controller:getID()
    local m = bookOf(controller)
    local lineup = lineupOf(controller)
    local here, changed, joined = {}, false, {}
    -- (the player's squadmates by their state, no search of every bot: this runs every second)
    local st = type(xi.recruits) == 'table' and type(xi.recruits.loadState) == 'function' and xi.recruits.loadState() or {}
    -- (a member on its way out is not put back; gone, it is forgotten)
    for id in pairs(m.leaving) do
        if not (BotIsOnline(id) and allied(controller, id)) then
            m.leaving[id] = nil
        end
    end

    for _, member in pairs(controller:getParty() or {}) do
        local id = member:getID()
        if
            member:getObjType() == xi.objType.PC and
            BotIsBot(id) and
            m.leaving[id] == nil and
            A.playsWith(controller, member) == nil
        then
            local e = st[id] ~= nil and st[id].owner == cid and st[id] or nil
            local who = { id = id, name = string.lower(member:getName()), alt = e ~= nil and string.lower(tostring(e.mn or '')) or nil }
            local n, i = lineupFind(lineup, who.name, who.alt)
            if n == nil and m.outside[who.name] then
                n = 0 -- (it found no free place: with the player, not in the plan, until the player adds it)
            elseif n == nil then
                lineup[1][#lineup[1] + 1] = who.name
                n, i, changed = 1, #lineup[1], true
                joined[#joined + 1] = member:getName()
            end

            if n == 1 then
                local name = lineup[1][i]
                here[name] = true
                m.ids[name], m.coming[name], m.cannot[name] = e == nil and id or nil, nil, nil
            end
        end
    end

    -- a bot player of another's that went for good; a squadmate goes out only by the player (F.tookOut)
    for i = #lineup[1], 1, -1 do
        local name = lineup[1][i]
        local id = m.ids[name]
        if not here[name] and id ~= nil and not m.coming[name] and botGone(controller, id) then
            table.remove(lineup[1], i)
            m.ids[name] = nil
            changed = true
        end
    end

    -- (2026-12-16, review) another player joined the party (co-op): a place of party 1 is his
    m.humans = m.humans or {}
    local humans = {}
    for _, member in pairs(controller:getParty() or {}) do
        local id = member:getID()
        if member:getObjType() == xi.objType.PC and not BotIsBot(id) and id ~= cid then
            humans[id] = true
            if not m.humans[id] then
                joined[#joined + 1] = member:getName()
            end
        end
    end

    m.humans = humans
    -- (more names than the party holds: the player filled a place himself, with a member not in the plan or another player,
    -- so members of the plan that are not out give theirs up, the last first; never one that is out. Said once, by name; a
    -- place freed later brings nobody back by itself)
    -- (2026-12-16, review) only a member at home or one that could not come gives up its place; one the game holds (wait-*),
    -- one coming and one leaving keep theirs. With none of those left, the newcomer finds no place in the plan: said once
    local room = F.PARTY_MAX - realInParty(controller)
    local dropped = {}
    for i = #lineup[1], 1, -1 do
        local name = lineup[1][i]
        if #lineup[1] > room and not here[name] then
            local who = m.ids[name] == nil and m.wantId[name] == nil and F.find(controller, name) or nil
            local state = F.rowState(controller, name, m.ids[name] or m.wantId[name] or (who ~= nil and who.id or nil))
            if state == 'home' or string.sub(state, 1, 7) == 'cannot:' then
                table.insert(dropped, 1, A.shownName(controller, name))
                m.coming[name], m.cannot[name], m.wantId[name] = nil, nil, nil
                table.remove(lineup[1], i)
                changed = true
            end
        end
    end

    local refused = {}
    for i = #lineup[1], 1, -1 do
        local name = lineup[1][i]
        local new = false
        for _, shown in ipairs(joined) do
            new = new or string.lower(shown) == name
        end

        if #lineup[1] > room and new then
            table.insert(refused, 1, A.shownName(controller, name))
            m.outside[name] = true
            table.remove(lineup[1], i)
        end
    end

    if #dropped > 0 then
        tell(controller, { string.format('%s: %s %s no longer in this plan\'s party 1 (no room). Add %s again when there is a place.',
            #joined > 0 and string.format('%s joined', A.nameList(joined)) or 'Party 1 is full', A.nameList(dropped), #dropped == 1 and 'is' or 'are',
            #dropped == 1 and 'it' or 'them') })
    end

    if #refused > 0 then
        tell(controller, { string.format('%s joined, but this plan\'s party 1 has no free place: %s with you, not in the plan. Take a member out to add %s.',
            A.nameList(refused), #refused == 1 and 'it is' or 'they are', #refused == 1 and 'it' or 'them') })
    end

    -- (one outside the plan that left the party is forgotten)
    for name in pairs(m.outside) do
        local still = false
        for _, member in pairs(controller:getParty() or {}) do
            still = still or string.lower(member:getName()) == name
        end

        m.outside[name] = still or nil
    end

    if changed then
        A.touch(controller)
    end

    return changed
end

-- (squad_recruits.lua) the player dismissed or released a squadmate: out of pt1 now; one still in the party (a fight, a
-- released one that walks off later) is leaving and is not put back. name / alt: its character's and its squad name
F.tookOut = function(controller, id, name, alt)
    if not mirroring(controller) then
        return
    end

    local m = bookOf(controller)
    local lineup = lineupOf(controller)
    local _, at = lineupFind({ lineup[1], {}, {} }, string.lower(tostring(name)), alt ~= nil and string.lower(tostring(alt)) or nil)
    if at ~= nil then
        m.coming[lineup[1][at]], m.cannot[lineup[1][at]] = nil, nil
        table.remove(lineup[1], at)
        A.touch(controller)
    end

    if BotIsOnline(id) and allied(controller, id) then
        m.leaving[id] = string.lower(tostring(name))
    end
end

-- (2026-12-20, the owner's decision) the game's own Remove (the party menu, /pcmd kick) took this member out of the player's
-- party (bots_party_keep.lua K.onKick, told by bots.cpp): as Send home does for it alone (F.home), without the leave the
-- game has made already. A run no longer wants it (the line-up keeps its name: not called); in one party (plans) it leaves
-- the plan's party 1, which is who is out. An Invite still on its way does not land; calling or adding it again brings it
-- back. Not live, as F.home: off the line-up's party 1 (with plans: who is out; without: who "form" would call). Only a
-- party-menu Remove of the player's own party comes here, so a run's member is one of party 1. name: its character's name.
-- -> true when the run or the line-up's party 1 held it
F.kicked = function(controller, id, name)
    local cid = controller:getID()
    local r = F.runs[cid]
    local live = r ~= nil and r.state ~= nil
    local held = false
    if live and r.want[id] ~= nil then
        drop(r, id)
        held = true
    elseif not live and A.records[cid] ~= nil then
        local who = F.find(controller, name)
        local key = string.lower(tostring(name))
        local alt = (who ~= nil and who.id == id) and who.alt or nil
        local lineup = lineupOf(controller)
        local mirror = mirroring(controller)
        local m = mirror and bookOf(controller) or nil
        local _, at = lineupFind({ lineup[1], {}, {} }, key, alt)
        if at ~= nil then
            if m ~= nil then
                m.coming[lineup[1][at]], m.cannot[lineup[1][at]] = nil, nil
            end

            table.remove(lineup[1], at)
            A.touch(controller)
            held = true
        end

        if m ~= nil then
            m.leaving[id] = nil
            m.ids[key], m.wantId[key], m.outside[key] = nil, nil, nil
        end
    end

    local bots = rawget(xi, 'bots')
    if type(bots) == 'table' and type(rawget(bots, 'cancelJoin')) == 'function' then
        bots.cancelJoin(id)
    end

    if type(A.unregister) == 'function' and A.index[id] == cid then
        A.unregister(id)
    end

    return held
end

-- (2026-12-16, review) the player called back a member that was leaving (squad_recruits.lua R.call: it is still in the
-- party, in a fight): it stays. It is in the plan's party 1 again (in one party), with what it has now. -> true when it was
-- leaving
F.calledBack = function(controller, id, name, alt)
    if not mirroring(controller) then
        return false
    end

    local m = bookOf(controller)
    if m.leaving[id] == nil then
        return false
    end

    m.leaving[id] = nil
    local lineup = lineupOf(controller)
    local key = string.lower(tostring(name))
    m.outside[key] = nil
    local altKey = (alt ~= nil and alt ~= '') and string.lower(tostring(alt)) or nil
    if lineupFind(lineup, key, altKey) == nil then
        lineup[1][#lineup[1] + 1] = key
    end

    A.touch(controller)
    return true
end

-- (2026-12-16, review) how an Invite's join ended (bots.lua joinAskedParty, bots_friends.lua: every way out of it, never a
-- clock): joined, or not (why): a member of the plan that was coming then could not come, and its row says why
-- (2026-12-16, review) kept by the player's id (who: the id, or the name an older caller gives), so it is there when the
-- player is away or between areas; the row's state is decided when it is asked (F.rowState, F.pendingNow)
F.joinEnded = function(botId, who, ok, why)
    local pid = tonumber(who)
    if pid == nil and type(GetPlayerByName) == 'function' then
        local controller = GetPlayerByName(tostring(who))
        pid = controller ~= nil and controller:getID() or nil
    end

    local m = pid ~= nil and F.mirrors[pid] or nil
    local row = BotList()[botId]
    local name = row ~= nil and string.lower(tostring(row.name)) or nil
    if m == nil or name == nil or not m.coming[name] then
        return
    end

    m.coming[name] = nil
    if not ok then
        m.cannot[name] = tostring(why or 'it could not join')
    end

    local controller = GetPlayerByID(pid)
    if controller ~= nil and not ok then
        A.touch(controller)
    end
end

-- (2026-12-16, review) is a join of this member really on its way now? A squadmate the player called: its recruit is out
-- (squad_recruits.lua R.call, its pass brings it). A bot player: a join for it runs (bots.lua xi.bots.joinPending: its
-- join's number is live and the bot is in the world). Asked when the state is asked: no clock
F.pendingNow = function(controller, id, e)
    if e ~= nil and e.owner == controller:getID() then
        return e.out == 1
    end

    local bots = rawget(xi, 'bots')
    if
        id == nil or
        type(bots) ~= 'table' or
        type(rawget(bots, 'joinPending')) ~= 'function'
    then
        return false
    end

    local ok, pending = pcall(bots.joinPending, id, controller:getID())
    return ok and pending == true
end

-- (2026-12-16, review) is a squadmate the game sent away still held now? From why it was sent away (e.away) and what holds
-- now: a venture holds it while the venture runs, whatever the player rides; one sent away by a mount or a town is held by
-- the mount (the player rides with mount wait on) or by the town rule. -> 'mount', 'town', 'venture', or nil. The squad is
-- read once a second for the venture (a members answer: once)
F.squadRead = F.squadRead or {}
F.heldNow = function(controller, e)
    local squad = rawget(xi, 'squad')
    if e.away == 'venture' then
        local ventures = type(squad) == 'table' and squad.ventures or nil
        if
            type(ventures) ~= 'table' or
            type(ventures.away) ~= 'function' or
            type(GetSquad) ~= 'function'
        then
            return nil
        end

        local cid, now = controller:getID(), GetSystemTime()
        local read = F.squadRead[cid]
        if read == nil or read.at ~= now then
            read = { at = now, rows = GetSquad(cid) or {} }
            F.squadRead[cid] = read
        end

        for _, mate in ipairs(read.rows) do
            local okV, away = false, false
            if mate.id == e.mate then
                okV, away = pcall(ventures.away, controller, mate)
            end

            if okV and away then
                return 'venture'
            end
        end

        return nil
    end

    local mounted = false
    if xi.effect ~= nil and xi.effect.MOUNTED ~= nil then
        local okM, on = pcall(controller.hasStatusEffect, controller, xi.effect.MOUNTED)
        mounted = okM and on == true
    end

    local along = type(squad) == 'table' and type(squad.alwaysAlong) == 'function' and squad.alwaysAlong()
    if mounted and not along and controller:getCharVar('SQUAD_MOUNT_WAIT') == 1 then
        return 'mount'
    end

    local okT, town = false, false
    if type(squad) == 'table' and type(squad.townKeepsOut) == 'function' then
        okT, town = pcall(squad.townKeepsOut, controller)
    end

    return (okT and town) and 'town' or nil
end

-- (alliance_members.lua, the almb row's last field) where a member of the plan is: out, leaving (taken out, it goes when it
-- can), coming (called, on its way), wait-mount / wait-town / wait-venture (the game holds it for a while and calls it
-- again), home (in the plan, not called: the menu offers Call), cannot:<why> (called, and it could not come)
F.rowState = function(controller, name, id)
    local m = bookOf(controller)
    id = id or m.wantId[name]
    if id ~= nil and m.leaving[id] ~= nil then
        return 'leaving'
    elseif id ~= nil and BotIsOnline(id) and allied(controller, id) then
        return 'out'
    end

    local st = type(xi.recruits) == 'table' and type(xi.recruits.loadState) == 'function' and xi.recruits.loadState() or {}
    local e = id ~= nil and st[id] or nil
    e = e ~= nil and e.owner == controller:getID() and e or nil
    local held = e ~= nil and e.out ~= 1 and e.away ~= nil and F.heldNow(controller, e) or nil
    if held ~= nil then
        -- (2026-12-16, review) e.away is why it was sent away; the state is what holds it now
        return string.format('wait-%s', held)
    elseif m.coming[name] or (e ~= nil and e.out == 1) then
        -- (2026-12-16, review) coming only while a join for it really runs; else it did not come, and why
        if F.pendingNow(controller, id, e) then
            return 'coming'
        end

        return string.format('cannot:%s', string.sub(string.gsub(m.cannot[name] or 'it did not come', '|', '/'), 1, 40))
    elseif m.cannot[name] ~= nil then
        return string.format('cannot:%s', string.sub(string.gsub(m.cannot[name], '|', '/'), 1, 40))
    end

    return 'home'
end

-- (2026-12-17, alliance_plans.lua plans.characterRenamed) the character this player's live line-up holds under a name (lower case), by
-- id: the member of the run, the registered member, the bot player that pt1 follows. nil: not known here
F.heldAs = function(pid, name)
    local r, c, m = F.runs[pid], A.records[pid], F.mirrors[pid]
    for id, w in pairs(r ~= nil and r.want or {}) do
        if w.name == name then
            return id
        end
    end

    for id, registered in pairs(c ~= nil and c.members or {}) do
        if registered.name == name then
            return id
        end
    end

    return m ~= nil and (m.ids[name] or (m.wantId or {})[name]) or nil
end

-- (2026-12-17) a character is called `new` now: what the run and the mirror keep by name. named: `old` there means this character
F.renameMember = function(pid, id, old, new, named)
    local r, m = F.runs[pid], F.mirrors[pid]
    local w = r ~= nil and id ~= nil and (r.want or {})[id] or nil
    if w ~= nil then
        w.name, w.show = new, (string.gsub(new, '^%l', string.upper))
    end

    if m ~= nil and id ~= nil and m.leaving[id] ~= nil then
        m.leaving[id] = new
    end

    if not named then
        return
    end

    local maps = {}
    for _, map in ipairs({ r ~= nil and { r.names, r.issues, r.said } or {}, m ~= nil and { m.ids, m.coming, m.cannot, m.wantId, m.outside } or {} }) do
        for _, key in pairs(map) do
            maps[#maps + 1] = key
        end
    end

    for _, map in ipairs(maps) do
        if map[old] ~= nil then
            map[new], map[old] = map[old], nil
        end
    end

    -- (the line-up as the last Fill by job left it: the same one, under the new name)
    local filled = F.filled[pid]
    if filled ~= nil then
        F.filled[pid] = string.gsub(filled, '%a+', function(word)
            return word == old and new or nil
        end)
    end
end

-- (2026-12-16, review) a member out with the player that found no free place in the plan (alliance_members.lua: no row)
F.outsidePlan = function(controller, name)
    local m = F.mirrors[controller:getID()]
    return m ~= nil and m.outside[string.lower(tostring(name))] == true
end

-----------------------------------
-- the line-up nobody made by hand (2026-12-14, the owner: an alliance works with no setup)
-----------------------------------
-- How an alliance of the era was built (design 2.2): a tank party around the player (main tank, off tank, a healer,
-- support), a melee party and a mage party, each with a healer of its own when there are enough. What a job is taken
-- for, as job words in the order they are picked; a job that is no mage fights in the melee party.
F.LINE =
{
    tank    = { 'pld', 'run' },
    healer  = { 'whm' },
    backup  = { 'sch', 'rdm' }, -- heals a party that got no White Mage
    mage    = { blm = true, smn = true, sch = true, whm = true, rdm = true, geo = true },
    support = { rdm = true, brd = true, cor = true, geo = true },
    -- the support a party takes first: the tank and the mage party a Red Mage (Refresh, Haste), the melee party a Bard
    wants   = { tank = { 'rdm', 'brd', 'cor', 'geo' }, melee = { 'brd', 'cor', 'geo', 'rdm' }, mage = { 'rdm', 'brd', 'cor', 'geo' } },
    -- three parties, or two (too few for three: more than two parties' worth of members makes a third)
    three   = { kinds = { 'tank', 'melee', 'mage' }, melee = { 2, 1, 3 }, mage = { 3, 1, 2 }, label = { 'tank party', 'melee party', 'mage party' } },
    two     = { kinds = { 'tank', 'mage' }, melee = { 1, 2 }, mage = { 2, 1 }, label = { 'tanks and melee', 'mages' } },
    -- (fix 10) a party is labelled by what it holds: more mages than other jobs, or the other way round; as many of each,
    -- no label (a party of three Monks and a Thief was called "mage party")
    held    = { three = { melee = 'melee party', mage = 'mage party' }, two = { melee = 'melee', mage = 'mages' } },
}

local TANK_BIT = 1 -- (squad_jobs.lua J.ROLE_BIT[1]: the Gambits party role Tank)

-- is this entry a tank by its Gambits party role (e.role: the stored SQUAD_ROLE, 0 = by job; Paladin and Rune Fencer by
-- job, or any job ticked Tank), as the engine and xi.alliance read it?
local function isTank(e)
    local ok, jobs = pcall(require, 'modules/custom/lua/squad_jobs')
    if ok and type(jobs) == 'table' and type(jobs.rolesMask) == 'function' then
        return jobs.hasBit(jobs.rolesMask(e.role or 0, e.job), TANK_BIT)
    end

    local word = A.JOBS[e.job] or ''
    return word == 'pld' or word == 'run'
end

-- Puts the members that have no party yet into parties by job. entries: { { name, job, level, party = n | nil }, ... };
-- one with a party stays there (it is in the player's party, or the player lined it up). real: the players in the
-- player's own party. Each party gets an even share of everyone, the player's party first; a party that holds more
-- already keeps what it has. (2026-12-14) The tanks are who has the Gambits party role Tank (e.role, see isTank), the
-- Paladins, Rune Fencers and Ninjas first (A.TANK_FIRST); every party gets a healer before the tank party takes its
-- second tank. When everyone fits in the player's own party and nobody is lined up for a second one, no alliance is
-- built: the answer says so.
-- -> how many parties, the entries it placed (in the order they go into the line-up), the ones no party had room for,
--    and why no alliance can be made of them (then nothing was placed)
-- (fix 5, review 3-B finding 6) cap: the parties this player may have (2 when another player's party holds the third place)
F.arrange = function(entries, real, cap)
    local count, free = { real, 0, 0 }, {}
    local has = { { tank = 0, healer = 0, support = 0 }, { tank = 0, healer = 0, support = 0 }, { tank = 0, healer = 0, support = 0 } }
    for at, e in ipairs(entries) do
        local word = A.JOBS[e.job] or ''
        e.at = at
        if e.party == nil then
            free[#free + 1] = e
        else
            count[e.party] = count[e.party] + 1
            has[e.party].tank = has[e.party].tank + (isTank(e) and 1 or 0)
            has[e.party].healer = has[e.party].healer + (word == 'whm' and 1 or 0)
            has[e.party].support = has[e.party].support + (F.LINE.support[word] and 1 or 0)
        end
    end

    cap = math.max(2, math.min(3, tonumber(cap) or 3))
    local total = math.min(F.ALLIANCE_MAX, cap * F.PARTY_MAX, count[1] + count[2] + count[3] + #free)
    local parties = ((total > 2 * F.PARTY_MAX or count[3] > 0) and cap == 3) and 3 or 2
    local line = parties == 3 and F.LINE.three or F.LINE.two
    local size, open, rest = { 0, 0, 0 }, {}, total
    for n = 1, parties do
        open[n] = n
    end

    local settled = false
    while not settled and #open > 0 do
        settled = true
        local share, extra = math.floor(rest / #open), rest % #open
        for i, n in ipairs(open) do
            size[n] = share + (i <= extra and 1 or 0)
            if settled and count[n] > size[n] then
                size[n], rest, settled = count[n], rest - count[n], false
                table.remove(open, i)
            end
        end
    end

    -- a party of one cannot join an alliance: its one place goes to another party that has room
    for n = 2, parties do
        for _, to in ipairs((size[n] == 1 and count[n] == 0) and { 1, 2, 3 } or {}) do
            if
                to ~= n and
                to <= parties and
                size[n] == 1 and
                size[to] > 0 and
                size[to] < F.PARTY_MAX
            then
                size[to], size[n] = size[to] + 1, 0
            end
        end
    end

    local members = total - real
    if count[2] == 0 and count[3] == 0 and total <= F.PARTY_MAX then
        return parties, {}, {}, string.format('Everyone fits in your party (%d of %d): no alliance is needed, nothing was changed. Call your squadmates with !squad call.',
            total, F.PARTY_MAX)
    elseif members < 3 then
        return parties, {}, {}, string.format('Too few members for an alliance: it takes your party and a second one of two, and %d can come. Call or recruit more.', members)
    elseif size[1] - real < 1 or math.max(size[2], size[3]) < 2 then
        return parties, {}, {}, 'Too few members are free for a second party of two: your own party holds the rest (move one: !squad alliance add <name> pt2).'
    end

    -- the best first: by level, then as they were given (who is out before who is called)
    table.sort(free, function(a, b)
        if a.level ~= b.level then
            return a.level > b.level
        end

        return a.at < b.at
    end)

    -- the first member not placed yet whose job is one of these words, in the order of the words
    local function first(words)
        for _, word in ipairs(words) do
            for _, e in ipairs(free) do
                if e.party == nil and A.JOBS[e.job] == word then
                    return e
                end
            end
        end

        return nil
    end

    -- into the first of these parties that has room, as a tank, a healer or support when it was picked for that
    local placed = {}
    local function put(e, order, as)
        for _, n in ipairs(e ~= nil and order or {}) do
            if n <= parties and count[n] < size[n] then
                e.party, e.placed, count[n], placed[#placed + 1] = n, true, count[n] + 1, e
                has[n][as or 'none'] = (has[n][as or 'none'] or 0) + 1
                return true
            end
        end

        return false
    end

    -- the next tank not placed yet: the Paladins, Rune Fencers and Ninjas first (A.TANK_FIRST), then by level
    local rank = {}
    for i, word in ipairs(A.TANK_FIRST or F.LINE.tank) do
        rank[word] = i
    end

    local function nextTank()
        local best = nil
        for _, e in ipairs(free) do
            local r = rank[A.JOBS[e.job] or ''] or math.huge
            if e.party == nil and isTank(e) and (best == nil or r < best.r) then
                best = { e = e, r = r }
            end
        end

        return best and best.e or nil
    end

    -- the tank party: your own party, or when that is full (five squadmates out, more often than not) the first party
    -- with room, so that the main tank and the off tank stand together (soak 2026-12-14: they were spread over the melee
    -- and the mage party)
    local tanks = 1
    while has[1].tank == 0 and tanks < parties and count[tanks] >= size[tanks] do
        tanks = tanks + 1
    end

    -- a main tank
    if has[tanks].tank == 0 then
        put(nextTank(), { tanks }, 'tank')
    end

    -- a healer for each party, the tank party first: the White Mages, then who else can heal
    for _, healers in ipairs({ F.LINE.healer, F.LINE.backup }) do
        for n = 1, parties do
            if has[n].healer == 0 then
                put(first(healers), { n }, 'healer')
            end
        end
    end

    -- then the off tank, if the tank party still has room
    while has[tanks].tank < 2 and put(nextTank(), { tanks }, 'tank') do
    end

    for n = 1, parties do
        if has[n].support == 0 then
            put(first(F.LINE.wants[line.kinds[n]]), { n }, 'support')
        end
    end

    -- everyone else, as far as there is room (the best first; at one level a second Bard or healer after those who
    -- fight): the mages to the mage party and the others to the melee party, then wherever a place is left
    local rest, left = {}, {}
    for _, e in ipairs(free) do
        local word = A.JOBS[e.job] or ''
        e.spare = (word == 'whm' or F.LINE.support[word] == true) and 1 or 0
        if e.party == nil then
            rest[#rest + 1] = e
        end
    end

    table.sort(rest, function(a, b)
        if a.level ~= b.level then
            return a.level > b.level
        elseif a.spare ~= b.spare then
            return a.spare < b.spare
        end

        return a.at < b.at
    end)

    for _ = 1, #rest - (total - count[1] - count[2] - count[3]) do
        left[#left + 1] = table.remove(rest)
    end

    for _, own in ipairs({ true, false }) do
        for _, e in ipairs(rest) do
            local order = F.LINE.mage[A.JOBS[e.job] or ''] and line.mage or line.melee
            if e.party == nil then
                put(e, own and { order[1] } or order)
            end
        end
    end

    return parties, placed, left, nil, tanks
end

-- the Gambits party role of a member (its SQUAD_ROLE, 0 = by job): on the member when it is out, else as the Gambits
-- editor keeps it for this player (squad_jobs.lua J.roleVar, under the member's settings id or the squadmate's id)
local function storedRole(controller, body, id, mate)
    if body ~= nil then
        return body:getLocalVar('SQUAD_ROLE')
    end

    local ok, jobs = pcall(require, 'modules/custom/lua/squad_jobs')
    if not ok or type(jobs) ~= 'table' or type(jobs.roleVar) ~= 'function' then
        return 0
    end

    local settingsId = mate and mate.id or nil
    local member = xi.v2 and xi.v2.member
    if id ~= nil and member ~= nil and type(member.settingsId) == 'function' then
        settingsId = member.settingsId(id, controller)
    elseif id ~= nil then
        settingsId = id
    end

    if settingsId == nil then
        return 0
    end

    return controller:getCharVar(jobs.roleVar(settingsId))
end

-- everyone this player could take into an alliance now: the bots of the player's own party, who is lined up, and the
-- player's recruits and New squadmates, out or at home (what "form" can call: summon).
-- -> { { name, show, kind, id, alt, job, level, party = where it stands or is lined up | nil, body = its character when
--    it is out, theirs = true for another player's member in the party }, ... }, and how many Classic squadmates were
--    left out
local function pool(controller, lineup)
    local pid = controller:getID()
    local squad = type(rawget(A, 'squadOf')) == 'function' and A.squadOf(controller) or
        (type(GetSquad) == 'function' and GetSquad(pid) or {})
    local recruits = type(xi.recruits) == 'table' and xi.recruits or {}
    local st = type(recruits.loadState) == 'function' and recruits.loadState() or {}
    local entries, seen, classic = {}, {}, 0

    -- one of them (as F.find names it), once; its job from its character when it is out, else from its squad row (the job
    -- it comes out on), else as it was last seen
    local function add(who, party)
        if seen[who.name] or (who.id ~= nil and seen[who.id]) then
            return
        end

        seen[who.name], seen[who.id or who.name] = true, true
        local body = who.id ~= nil and BotIsOnline(who.id) and GetPlayerByID(who.id) or nil
        local e = who.id ~= nil and st[who.id] or nil
        local mate = who.mate
        for _, row in ipairs(squad) do
            if e ~= nil and (e.mate or 0) ~= 0 and row.id == e.mate then
                mate = row
            end
        end

        local job, level = e and e.mj or 0, e and e.ml or 0
        if body ~= nil then
            job, level = body:getMainJob(), body:getMainLvl()
        elseif mate ~= nil then
            job, level = mate.mjob or 0, type(mate.jobs) == 'table' and mate.jobs[mate.mjob] and mate.jobs[mate.mjob].level or 0
        end

        entries[#entries + 1] = { name = who.name, show = who.show or who.name, kind = who.kind, id = who.id, alt = who.alt, job = job, level = level,
            party = party, body = body, theirs = who.theirs, role = storedRole(controller, body, who.id, mate) }
    end

    for _, member in pairs(controller:getParty() or {}) do
        local id = member:getID()
        if member:getObjType() == xi.objType.PC and BotIsBot(id) then
            local who = F.find(controller, member:getName())
            if who == nil or who.id ~= id then
                who = { id = id, name = string.lower(member:getName()), show = member:getName(), kind = 'bot' }
            end

            who.theirs = A.playsWith(controller, id) ~= nil or nil
            add(who, lineupFind(lineup, who.name, who.alt) or 1)
        end
    end

    for n = 1, 3 do
        for _, name in ipairs(lineup[n]) do
            add(F.find(controller, name) or { name = name }, n)
        end
    end

    for _, id in ipairs(type(recruits.of) == 'function' and (recruits.callableIds or recruits.of)(pid) or {}) do
        local e = st[id]
        if not F.staysHome(controller, id) then
            add({ id = id, name = string.lower(tostring(e.name)), show = tostring(e.name), kind = 'recruit', alt = string.lower(tostring(e.mn or '')) }, nil)
        end
    end

    for _, mate in ipairs(squad) do
        local who = F.find(controller, mate.name)
        local comesNew = type(recruits.comesNew) == 'function' and recruits.comesNew(controller, mate)
        if who ~= nil and who.kind == 'mate' and comesNew then
            add(who, nil)
        elseif who ~= nil and who.kind == 'mate' then
            classic = classic + 1
        end
    end

    return entries, classic
end

-- a member that is not out, for the roles its line-up is shown with (xi.alliance.rolesOf): what its job and level say.
-- Its spells cannot be asked: it counts as knowing what its job casts at its level
local function standIn(e, id)
    local body = {}
    function body:getID()
        return e.id or id
    end

    function body:getName()
        return e.show
    end

    function body:getMainJob()
        return e.job
    end

    function body:getMainLvl()
        return e.level
    end

    function body:getSubJob()
        return 0
    end

    function body:getSubLvl()
        return 0
    end

    function body:hasSpell()
        return true
    end

    function body:getLocalVar(name)
        if name == 'SQUAD_ROLE' then
            return e.role or 0
        end

        return 0
    end

    return body
end

-- (fix 9) pt1 is the player's own party: the bots in it now come first (those lined up for pt2 or pt3 stay there, another
-- player's members are not named), then the names lined up for pt1 before, as many as fit beside the real players. A name
-- that no longer fits goes to pt2 or pt3 when the player lined those up and they have room; else it leaves the line-up (form
-- says so). It adds nobody but the bots standing in his party. -> pt1 as it was (a copy, to undo), true when pt1 changed
F.ownPartyFirst = function(controller, lineup)
    local before = {}
    for i, name in ipairs(lineup[1]) do
        before[i] = name
    end

    local room = F.PARTY_MAX - realInParty(controller)
    local first, seen = {}, {}
    for _, member in pairs(controller:getParty() or {}) do
        local name = string.lower(member:getName())
        local n = lineupFind(lineup, name)
        if
            member:getObjType() == xi.objType.PC and
            BotIsBot(member:getID()) and
            A.playsWith(controller, member) == nil and
            (n == nil or n == 1)
        then
            first[#first + 1] = name
            seen[name] = true
        end
    end

    -- (in the order pt1 had them, then the party's others)
    table.sort(first, function(x, y)
        local _, i = lineupFind({ before, {}, {} }, x)
        local _, j = lineupFind({ before, {}, {} }, y)
        return (i or 99) < (j or 99) or ((i or 99) == (j or 99) and x < y)
    end)

    local rest = {}
    for _, name in ipairs(before) do
        if not seen[name] then
            rest[#rest + 1] = name
        end
    end

    local made = {}
    for _, group in ipairs({ first, rest }) do
        for _, name in ipairs(group) do
            if #made < room then
                made[#made + 1] = name
            elseif #lineup[2] + #lineup[3] > 0 and #lineup[2] < F.PARTY_MAX then
                lineup[2][#lineup[2] + 1] = name
            elseif #lineup[2] + #lineup[3] > 0 and #lineup[3] < F.PARTY_MAX then
                lineup[3][#lineup[3] + 1] = name
            end
        end
    end

    local changed = #made ~= #before
    for i, name in ipairs(made) do
        changed = changed or before[i] ~= name
    end

    lineup[1] = made
    return before, changed
end

-- (2026-12-14, the owner: "I would have expected to manually select my alliance members") Fill by job: the Setup view's
-- button and "!squad alliance fill" ("suggest", its older word). A proposal for the whole line-up, by job (F.arrange), from
-- the player's own members (pool: the bots in his party, his recruits and his New squadmates, out or at home), put into the
-- line-up where he sees and changes it. It calls nobody: form calls exactly the line-up. A line-up he changed by hand since
-- the last fill is replaced only when he says so (sure: "fill yes", the button clicked twice), as "plan new" asks about
-- unsaved changes. -> lines, ok
F.filled = F.filled or {} -- [controller id] = the line-up as the last fill left it, as one text: what is not that is his own

-- (the Setup view's Fill by job, the panel's alfill line) 'e' nothing of the player's own is lined up (a fill takes
-- nothing away), 'f' the line-up is as the last fill left it, 'h' it holds changes of his own. Reading makes no record.
F.fillState = function(controller)
    if A.record(controller) == nil then
        return 'e'
    end

    local lineup = lineupOf(controller)
    local inParty = {}
    for _, member in pairs(controller:getParty() or {}) do
        inParty[string.lower(member:getName())] = true
    end

    -- (the bots in his party are pt1 whatever is done: a pt1 of them alone is nothing of his own)
    local own = #lineup[2] + #lineup[3] > 0
    for _, name in ipairs(lineup[1]) do
        own = own or not inParty[name]
    end

    if not own then
        return 'e'
    end

    local text = string.format('%s|%s|%s', table.concat(lineup[1], ','), table.concat(lineup[2], ','), table.concat(lineup[3], ','))
    return F.filled[controller:getID()] == text and 'f' or 'h'
end

F.fillByJob = function(controller, sure)
    local cid = controller:getID()
    local r = F.runs[cid]
    if r ~= nil and r.state ~= nil then
        return { string.format('The alliance is %s already: add, move and kick change it.', r.state) }, false
    end

    -- (as "plan new" does with unsaved changes: the player's own choices are not thrown away unasked)
    if F.fillState(controller) == 'h' and not sure then
        return { 'Your line-up has changes of your own: Fill by job would replace all of it.',
            'Replace it: !squad alliance fill yes (the menu: click Fill by job twice). Or change it yourself: add, move, kick.' }, false
    end

    -- (fix 4, co-op) inside an alliance made by the game's invite the player has room for fewer parties of his own
    local invited = controller:checkSoloPartyAlliance() == 2 and F.invited(controller) or nil
    local cap = invited ~= nil and invited.parties ~= nil and (4 - invited.parties) or nil

    -- a new proposal: the bots in the player's party are pt1 as they stand, everyone else of his is placed by job
    local lineup = { {}, {}, {} }
    F.ownPartyFirst(controller, lineup)
    local entries, classic = pool(controller, lineup)
    local parties, placed, left, problem, tanks = F.arrange(entries, realInParty(controller), cap)
    if problem ~= nil then
        -- (2026-12-17) in a Classic squad the New ones that stay home are the reason: how to get them
        local hint = classic > 0 and not comesAsNew(controller)
        return { problem, hint and string.format('V2 is unavailable. Please %s.', xi.squad.howNew()) or nil }, false
    end

    -- who stands in the player's party goes first in its line-up, then who was placed
    local byName = {}
    for _, group in ipairs({ entries, placed }) do
        for _, e in ipairs(group) do
            byName[e.name] = e
            if
                e.party ~= nil and
                (group == placed or not e.placed) and
                not e.theirs and
                lineupFind(lineup, e.name, e.alt) == nil and
                #lineup[e.party] < F.PARTY_MAX - (e.party == 1 and realInParty(controller) or 0)
            then
                lineup[e.party][#lineup[e.party] + 1] = e.name
            end
        end
    end

    local kept = lineupOf(controller)
    for n = 1, 3 do
        kept[n] = lineup[n]
    end

    A.touch(controller)
    F.filled[cid] = string.format('%s|%s|%s', table.concat(kept[1], ','), table.concat(kept[2], ','), table.concat(kept[3], ','))

    local line = parties == 3 and F.LINE.three or F.LINE.two
    local label = { line.label[1], line.label[2], line.label[3] }
    if tanks ~= 1 then
        -- (the tanks went to another party: yours is full)
        label[1] = 'your party'
    end

    local lines, bodies = { string.format('Fill by job: %d lined up, nobody is called yet.', #lineup[1] + #lineup[2] + #lineup[3]) }, {}
    for n = 1, 3 do
        local names = {}
        if n == 1 then
            names[1] = controller:getName()
        end

        for _, name in ipairs(lineup[n]) do
            local e = byName[name] or { name = name, show = name, job = 0, level = 0 }
            local job = A.JOBS[e.job]
            names[#names + 1] = job ~= nil and string.format('%s %s', e.show, string.upper(job)) or e.show
            bodies[#bodies + 1] = e.body or standIn(e, -#bodies - 1)
        end

        -- (the tanks of the tanks' party are not counted, nor a Bard or a Corsair: support in any party)
        local mages, others = 0, 0
        for _, name in ipairs(n ~= 1 and lineup[n] or {}) do
            local e = byName[name] or { job = 0 }
            local word = A.JOBS[e.job] or ''
            local support = F.LINE.support[word] and not F.LINE.mage[word]
            if word ~= '' and not support and not (n == tanks and isTank(e)) then
                mages = mages + (F.LINE.mage[word] and 1 or 0)
                others = others + (F.LINE.mage[word] and 0 or 1)
            end
        end

        local held = F.LINE.held[parties == 3 and 'three' or 'two']
        local kind = (mages > others and held.mage) or (others > mages and held.melee) or nil
        if n ~= 1 and n == tanks then
            label[n] = kind ~= nil and string.format('tanks and %s', kind) or 'tank party'
        elseif n ~= 1 then
            label[n] = kind
        end

        if #names > 0 and n <= parties and label[n] ~= nil then
            lines[#lines + 1] = string.format('%s, %s (%d): %s', F.partyName(controller, n), label[n], #names, table.concat(names, ', '))
        elseif #names > 0 then
            lines[#lines + 1] = string.format('%s (%d): %s', F.partyName(controller, n), #names, table.concat(names, ', '))
        end
    end

    -- the roles, as the alliance has them with nothing set (!squad role names them otherwise)
    local roles = A.rolesOf(controller, bodies)
    local parts = {}
    for _, role in ipairs({ 'tanks', 'sleepers', 'stunners' }) do
        local names = {}
        for i, member in ipairs(roles[role]) do
            names[i] = string.format('%s%s', member:getName(), (role == 'tanks' and i == 1) and ' (main)' or '')
        end

        if #names > 0 then
            parts[#parts + 1] = string.format('%s: %s.', role, table.concat(names, ', '))
        elseif role == 'tanks' then
            parts[#parts + 1] = 'no tank (in party chat, "<name> tank" names one).'
        end
    end

    lines[#lines + 1] = table.concat(parts, ' ')
    if #left > 0 then
        local names = {}
        for i, e in ipairs(left) do
            names[i] = e.show
        end

        lines[#lines + 1] = string.format('No room for %s: an alliance holds %d.', table.concat(names, ', '), F.ALLIANCE_MAX)
    end

    if classic > 0 and comesAsNew(controller) then
        lines[#lines + 1] = string.format('Left at home: %d %s that cannot get a character now (no bot players run in this world).', classic,
            classic == 1 and 'squadmate' or 'squadmates')
    elseif classic > 0 then
        lines[#lines + 1] = string.format('Left at home: %d %s. V2 is unavailable. Please %s.', classic,
            classic == 1 and 'squadmate' or 'squadmates', xi.squad.howNew())
    end

    lines[#lines + 1] = 'Change it: !squad alliance move <name> pt2 | kick <name> | add <name> pt3. Then !squad alliance form calls exactly this line-up.'
    return lines, true
end

-- a member gets its place in a run (and is called over)
local function want(r, controller, who, n)
    if who.id == nil then
        r.names[who.name] = n
        return
    end

    r.seq = r.seq + 1
    r.names[who.name] = nil
    r.want[who.id] = { party = n, name = who.name, show = who.show, kind = who.kind, at = r.seq }
    F.wantedBy[who.id] = r.id
end

-----------------------------------
-- the pass: every member where it is lined up
-----------------------------------
-- the hidden leader of party 2 or 3: kept while it is a member of that party and online (a fallen leader stays
-- leader). A new one: a member that leads a party already (the game passed the lead on), else the first in the line-up.
local function pickLeader(r, c, n, t)
    local lead = c.leaders[n]
    local w = lead and r.want[lead] or nil
    -- (BotList counts one between two areas as online, BotIsOnline does not: the game gives it the lead back when it arrives)
    if w ~= nil and w.party == n and (BotIsOnline(lead) or (BotList()[lead] or {}).online) then
        return lead
    end

    c.leaders[n] = nil
    if t < (r.leaderWait[n] or 0) then
        return nil -- (the old leader is leaving: the game names the next one)
    end

    local first = nil
    for _, id in ipairs(ordered(r)) do
        local bot = r.want[id].party == n and BotIsOnline(id) and GetPlayerByID(id) or nil
        if bot ~= nil then
            first = first or id
            local leader = bot:getPartyLeader()
            if leader ~= nil and leader:getID() == id and bot:getPartySize() > 1 then
                c.leaders[n] = id
                return id
            end
        end
    end

    c.leaders[n] = first
    return first
end

-- does this member lead a party of its own from before, with a bot in it that nobody lined up? It leaves that one, as a member
-- that only follows in such a party does: BotAllianceJoin would take all of it into the alliance
local function leadsOthers(r, controller, c, bot)
    if allied(controller, bot:getID()) then
        return false
    end

    for _, member in pairs(bot:getParty() or {}) do
        local id = member:getID()
        if id ~= bot:getID() and BotIsBot(id) and r.want[id] == nil and c.members[id] == nil then
            return true
        end
    end

    return false
end

-- one member. -> true when it is in its party (or nothing is left to do for it)
local function place(r, controller, c, id, t)
    local w = r.want[id]
    if w.kind == 'recruit' then
        local e = xi.recruits.loadState()[id]
        if e == nil or e.owner ~= r.id or e.off == 1 or e.out ~= 1 then
            if c.leaders[w.party] == id then
                r.leaderWait[w.party] = t + F.LEAVE_WAIT -- (the game names the next leader when it has left)
            end

            drop(r, id) -- (dismissed or released since: the line-up keeps its name)
            return true
        end
    end

    local online = BotIsOnline(id)
    local bot = online and GetPlayerByID(id) or nil
    if bot == nil then
        if not online and w.kind == 'bot' and t >= (w.loginAt or 0) then
            w.loginAt = t + F.LOGIN_EVERY
            -- (2026-12-19) a member of a formed alliance, or of one formed again after a restart, comes back untimed
            local ok, why = summon(controller, { id = id, kind = 'bot', show = w.show, untimed = r.state == 'formed' or r.restoring == true })
            if not ok then
                r.issues[w.name] = why
                drop(r, id)
                return true
            end
        end

        return false -- (logging in, or between two areas)
    end

    local n = w.party
    -- (co-op: your party is yours too while the other player in it leads)
    local headId = c.leaders[n]
    if n == 1 then
        headId = (controller:getPartyLeader() or controller):getID()
    end

    if headId == nil then
        return false
    end

    local registered = c.members[id]
    if registered == nil or registered.party ~= n then
        A.register(controller, bot, n)
    end

    local leader = bot:getPartyLeader()
    if leader ~= nil and leader:getID() == headId and not (headId == id and leadsOthers(r, controller, c, bot)) then
        w.tries = 0
        return true
    end

    if leader == nil and bot:getPartySize() > 1 then
        return false -- (its party is being put together again after a change of area)
    end

    if t < (w.leftAt or 0) + F.LEAVE_WAIT then
        return false
    end

    -- (soak Q2) another player took it into her party while this player was away (A.GONE_AFTER): it plays with her
    -- now, as "form" and "add" would say; the line-up keeps its name. Before, the repair pulled it out of her party
    local with = (leader ~= nil and w.kind == 'bot') and A.playsWith(controller, bot) or nil
    if with ~= nil then
        r.issues[w.name] = string.format('%s is playing with %s.', w.show, with)
        drop(r, id)
        return true
    end

    if leader ~= nil then
        -- in another party: out of it first, unless it would lose its share of a treasure pool
        if poolFree(r, controller, t) then
            w.leftAt = t
            BotLeaveParty(id)
        end

        return false
    end

    if headId == id then
        return true -- (the leader of its party, alone until the next member joins it)
    end

    if GetPlayerByID(headId) == nil then
        return false
    end

    if BotJoinParty(id, headId) then
        w.tries = 0
        if w.kind == 'bot' then
            freeForPlayer(id)
        end

        return true
    end

    -- (a party of one left over from before counts as "no party" above: it goes, the join is tried again)
    BotLeaveParty(id)

    -- (soak Q2) its party still holds members lined up for another party that have not left it yet (members out
    -- after a log in, then "form" with a saved line-up): it waits for them. Before, 12 failed tries sent it home while
    -- they were still on their way out
    -- (fix 5, review 3-B finding 8) for F.ISSUE_HOLD seconds at most: one that never leaves (its own place held by a
    -- treasure pool, a member logging out and in) no longer keeps this one waiting with nothing said; its tries count then
    local blocked = false
    for _, member in pairs(GetPlayerByID(headId):getParty() or {}) do
        local other = r.want[member:getID()]
        blocked = blocked or (other ~= nil and other.party ~= n)
    end

    if not blocked then
        w.blockedAt = nil
    else
        w.blockedAt = w.blockedAt or t
        if t - w.blockedAt < F.ISSUE_HOLD then
            return false
        end
    end

    w.tries = (w.tries or 0) + 1
    if w.tries >= F.JOIN_TRIES then
        r.issues[w.name] = string.format('%s could not join %s (is it full?).', w.show, F.partyName(controller, n))
        if w.kind == 'recruit' then
            xi.recruits.dismiss(controller, tostring(id))
        end

        drop(r, id)
        return true
    end

    return false
end

F.WHY =
{
    ['no party']            = 'your own party needs a second member',
    ['not alliance leader'] = 'you do not lead your alliance',
    ['full']                = 'your alliance has three parties already',
    ['dead']                = 'its leader is down (it joins once it is up)',
    ['synced']              = 'its leader is Level Synced',
    ['trusts']              = 'a Trust is out',
}

-- party 2 or 3 into the player's alliance. -> true when it is in
local function ally(r, controller, c, n, t)
    local lead = c.leaders[n]
    -- (review F3) the leader was let go earlier in this pass (taken by another player, dismissed): the party gets its new
    -- leader now, not a leader this run no longer holds
    if lead ~= nil and r.want[lead] == nil then
        lead = pickLeader(r, c, n, t)
    end

    local bot = lead and BotIsOnline(lead) and GetPlayerByID(lead) or nil
    if bot == nil then
        return countIn(r, n) == 0
    end

    if allied(bot, r.id) then
        r.issues[n] = nil
        return true
    end

    local leader = bot:getPartyLeader()
    if leader == nil or leader:getID() ~= lead or bot:getPartySize() < 2 then
        if countIn(r, n) < 2 then
            r.issues[n] = string.format('%s has only %s: a party of one cannot join an alliance.',
                F.partyName(controller, n), r.want[lead].show)
        end

        return false
    end

    -- (its friends from before are still with it: place() has it leave them first)
    if leadsOthers(r, controller, c, bot) or not poolFree(r, controller, t) then
        return false
    end

    -- in an alliance the player is not in (the player was away and came back): out of that one first
    if bot:checkSoloPartyAlliance() == 2 then
        BotAllianceLeave(lead)
        return false
    end

    local ok, why = BotAllianceJoin(lead, r.id)
    r.failing = r.failing or {}
    if ok then
        r.issues[n], r.failing[n] = nil, nil
        return true
    end

    -- (fix 4) said only when it lasts: "your alliance has three parties already" once after a change of area, "your own party
    -- needs a second member" during the rebuild after a relog were moments of the repair, not news
    -- (fix 4) forming beside monsters right after a breakup: the leader of a released party fell in its fight alone, and
    -- the form waited for it 3 minutes. While forming, the lead goes to a member of that party that stands
    -- (round 7) and in a formed alliance too: a party that fell out of the alliance after a wipe was rebuilt under its fallen
    -- leader and waited for it to stand up, but no Raise row reaches a member outside the alliance (six stayed down 18
    -- minutes). The lead goes to a member that stands; with none standing the party is taken back in as it is
    if why == 'dead' and type(BotMakeLeader) == 'function' then
        for _, member in pairs(bot:getParty() or {}) do
            local id = member:getID()
            local w = r.want[id]
            if
                c.leaders[n] == lead and
                id ~= lead and
                w ~= nil and
                w.party == n and
                member:isAlive() and
                BotMakeLeader(lead, member:getName())
            then
                c.leaders[n] = id
            end
        end

        if c.leaders[n] ~= lead then
            return false
        end

        if r.state == 'formed' then
            local standing = false
            for _, member in pairs(bot:getParty() or {}) do
                standing = standing or member:isAlive()
            end

            if not standing then
                ok, why = BotAllianceJoin(lead, r.id, true)
                if ok then
                    r.issues[n], r.failing[n] = nil, nil
                    return true
                end
            end
        end
    end

    local failing = r.failing[n]
    if failing == nil or failing.why ~= why or t - failing.seen > 2 then
        failing = { why = why, at = t }
        r.failing[n] = failing
    end

    failing.seen = t

    if t - failing.at >= F.ISSUE_HOLD then
        r.issues[n] = string.format('%s cannot join the alliance: %s.', F.partyName(controller, n), F.WHY[why] or tostring(why))
    end

    return false
end

-- what stands now, for "form" and the list
local function summary(r, controller)
    local parts = {}
    for n = 1, 3 do
        local count = countIn(r, n)
        if n == 1 then
            count = count + realInParty(controller)
        end

        if count > 0 then
            parts[#parts + 1] = string.format('%s %d', F.partyName(controller, n), count)
        end
    end

    return table.concat(parts, ', ')
end

-- the issues of a run that were not said yet
local function news(r)
    local lines = {}
    for key, line in pairs(r.issues) do
        if r.said[key] ~= line then
            r.said[key] = line
            lines[#lines + 1] = line
        end
    end

    table.sort(lines)
    return lines
end

-- (fix 5, co-op) the other real players whose own parties stand in this player's game alliance (allied by the game's
-- invite). -> { player entity, ... } (none: an alliance of this player's parties only)
F.otherPlayers = function(controller)
    local out, seen = {}, {}
    local own = {}
    for _, member in pairs(controller:getParty() or {}) do
        own[member:getID()] = true
    end

    for _, member in pairs(controller:getAlliance() or {}) do
        local id = member:getID()
        if
            not own[id] and
            not seen[id] and
            member:getObjType() == xi.objType.PC and
            not BotIsBot(id)
        then
            seen[id] = true
            out[#out + 1] = member
        end
    end

    return out
end

-- the alliance is over: the members of parties 2 and 3 leave their parties. Squadmates go into the player's own party
-- while it has room and home beyond that, as dismiss sends them; bots return to their own plans.
local function dissolve(r, controller)
    local c = A.ensure(controller)
    controller:setCharVar(F.FORMED_VAR, 0)
    local stood = r.state == 'formed'
    -- (fix 5, co-op) with another player's party in the game alliance only this player's own extra parties go (their
    -- members leave them, and a party whose leader leaves is out of the alliance): the alliance of the two players'
    -- parties stands, the other player did not ask to leave. (review F4) Still forming, once a party of bots has joined the
    -- game's alliance: that alliance goes too, or the next form finds the player "in an alliance already"
    if
        (stood or controller:checkSoloPartyAlliance() == 2) and
        type(BotAllianceBreakup) == 'function' and
        #F.otherPlayers(controller) == 0
    then
        BotAllianceBreakup(r.id)
    end

    local room = F.PARTY_MAX - realInParty(controller) - countIn(r, 1)
    local home = {}
    for _, id in ipairs(ordered(r)) do
        local w = r.want[id]
        if w.party ~= 1 then
            if BotIsOnline(id) then
                BotLeaveParty(id)
            end

            if w.kind == 'recruit' and room > 0 then
                room = room - 1 -- (its own tick joins it to its owner again: squad_recruits.lua)
            elseif w.kind == 'recruit' then
                xi.recruits.dismiss(controller, tostring(id), true) -- (quiet: the breakup names them in one line)
                home[#home + 1] = w.show
            end

            if not stood and A.index[id] == r.id then
                A.unregister(id)
            end
        end

        if F.wantedBy[id] == r.id then
            F.wantedBy[id] = nil
        end
    end

    r.state, r.want, r.names = nil, {}, {}
    c.leaders = {}
    F.runs[r.id] = nil
    -- (a form that failed ends nothing: the calls and tactics a single party had set stay)
    if stood then
        A.end_(controller)
    end

    return home
end

-- (review F2) the player has been away for F.AWAY_END while another player keeps the heartbeat going (co-op): his alliance
-- ends quietly, so no party of bots is left standing without its player. The members of pt2 and pt3 leave their parties
-- (a bot goes back to its own plans; a squadmate is sent home at his next log in, F.endAway); pt1 is left as a plain
-- party's members are at a log out; the other player's party is not touched. The formed mark, which cannot be written
-- while he is offline, ends it at his next log in (F.awayEnded, F.endAway).
-- (2026-12-19, the owner's decision) A log out on purpose no longer ends the alliance (it ended it from 2026-12-14): a
-- relog keeps the run and the pass brings everyone back, a restart forms it again (F.restore). Only this long absence ends it.
F.endWhileAway = function(r)
    for _, id in ipairs(ordered(r)) do
        local w = r.want[id]
        if w.party ~= 1 then
            -- (not one another player's run holds by now: it stays in the party it plays in there)
            if BotIsOnline(id) and F.wantedBy[id] == r.id then
                BotLeaveParty(id)
            end

            drop(r, id)
        end
    end

    for id in pairs(r.want) do
        drop(r, id)
    end

    local kept = A.records and A.records[r.id] or nil
    if kept ~= nil then
        kept.formed, kept.leaders = false, {}
    end

    F.awayEnded[r.id] = true
    r.state = nil
    F.runs[r.id] = nil
end

local function pass(r, t)
    local controller = GetPlayerByID(r.id)
    if controller == nil then
        r.awayAt = r.awayAt or t
        if t - r.awayAt >= F.GONE_AFTER then
            r.sawAllied, r.noAlliance = false, 0 -- (a log out: the alliance is built again when the player is back)
        end

        if t - r.awayAt >= F.AWAY_END then
            F.endWhileAway(r)
        end

        return
    end

    -- The bots' heartbeat stands still while no player is online, so a log out was not seen above: the player was
    -- simply there again, in the same area, without the alliance (the game drops it), and that was taken for the
    -- player's own breakup ("The alliance has ended" a few seconds after the log in). The sign of a log in: the
    -- character is a new object (its local var is gone) in the area this run saw it in last.
    -- (2026-12-19, the owner's decision) a log in, after a log out on purpose or a lost connection, rebuilds the alliance
    -- as it stood: the members of pt1 join his party again (a party seat the core kept, charutils keepPartySeat, or a
    -- join), pt2 and pt3 their parties, and a bot the game logged out meanwhile logs in beside him (place, untimed)
    leaderReleased(r, controller, t)

    local zone = controller:getZoneID()
    if controller:getLocalVar('ALLY_RUN_SEEN') == 0 then
        controller:setLocalVar('ALLY_RUN_SEEN', 1)
        if r.body == true and r.zone == zone then
            r.awayAt = r.awayAt or t
            r.sawAllied, r.noAlliance = false, 0 -- (built again below, as after a log out seen above)
        end

        r.body = true
    end

    if r.awayAt ~= nil or r.zone ~= zone then
        r.awayAt, r.zone, r.settleAt, r.noAlliance = nil, zone, t + F.ZONE_GRACE, 0
    end

    if t < (r.settleAt or 0) then
        return
    end

    local c = A.ensure(controller)

    -- the player ended it with the game's own command (/acmd breakup), or its own party is gone. Not right after a
    -- change of area or a log in: then a lost alliance is built again below.
    if r.state == 'formed' and controller:checkSoloPartyAlliance() == 2 then
        r.sawAllied, r.noAlliance = true, 0
    elseif
        r.state == 'formed' and
        r.sawAllied and
        t >= (r.settleAt or 0) + F.REPAIR_FOR
    then
        r.noAlliance = (r.noAlliance or 0) + 1
        if r.noAlliance >= F.BROKEN_AFTER then
            dissolve(r, controller)
            tell(controller, { 'The alliance has ended.' })
        end

        return
    elseif r.state == 'formed' then
        r.sawAllied = false
    end

    -- a squadmate that had no character when it was lined up
    for name, n in pairs(r.names) do
        local who = F.find(controller, name)
        if who ~= nil and who.id ~= nil then
            local lineup = lineupOf(controller)
            local party, at = lineupFind(lineup, name)
            if party ~= nil then
                lineup[party][at] = who.name -- (the character's name from here on: alliance.lua orders members by it)
            end

            r.names[name] = nil
            want(r, controller, who, n)
        end
    end

    for n = 2, 3 do
        pickLeader(r, c, n, t)
    end

    local pending = 0
    for _, id in ipairs(ordered(r)) do
        if r.want[id] ~= nil and not place(r, controller, c, id, t) then
            pending = pending + 1
        end
    end

    local parties = 0
    for n = 2, 3 do
        if not ally(r, controller, c, n, t) then
            pending = pending + 1
        elseif c.leaders[n] ~= nil then
            parties = parties + 1
        end
    end

    for _ in pairs(r.names) do
        pending = pending + 1
    end

    if r.state == 'forming' then
        if pending > 0 and t < r.deadline then
            return
        end

        if parties == 0 and pending > 0 and t < r.hardDeadline then
            return
        end

        local lines = news(r)
        if parties == 0 then
            lines[#lines + 1] = r.restoring and 'Your alliance from your last session could not be formed again. The line-up is kept: !squad alliance shows it.' or
                'The alliance could not be formed. The line-up is kept: !squad alliance shows it.'
            dissolve(r, controller)
            tell(controller, lines)
            return
        end

        r.state, r.sawAllied = 'formed', true
        c.formed = true
        controller:setCharVar(F.FORMED_VAR, 1)
        if type(A.setFormed) == 'function' then
            A.setFormed(controller) -- (ALLY_PARTY on every member, the 'formed' event)
        end

        table.insert(lines, 1, string.format(r.restoring and 'Your alliance is back together: %s.' or 'The alliance is formed: %s.', summary(r, controller)))
        r.restoring = nil
        if pending > 0 then
            lines[#lines + 1] = 'Whoever is still on the way joins when it arrives.'
        end

        tell(controller, lines)
        return
    end

    -- formed: what could not be repaired is said once
    local lines = news(r)
    if #lines > 0 then
        tell(controller, lines)
    end
end

-- (2026-12-19, the owner's decision) the formed alliance after a server restart: the saved line-up is formed again, untimed
-- (F.start with restoring). -> true when it is on its way
F.restore = function(controller)
    local cid = controller:getID()
    F.restoreDue[cid] = nil
    local r = F.runs[cid]
    if (r ~= nil and r.state ~= nil) or controller:getCharVar(F.FORMED_VAR) ~= 1 then
        return false
    end

    local lines, ok = F.start(controller, true)
    if not ok then
        controller:setCharVar(F.FORMED_VAR, 0)
        table.insert(lines, 1, 'Your alliance from your last session could not be formed again. The line-up is kept: !squad alliance shows it.')
    end

    tell(controller, lines)
    return ok
end

-- once a second, from the bots' heartbeat (bots.lua xi.bots.onTick). Nothing for a player without an alliance
F.tick = function(t)
    local now = t or GetSystemTime()
    -- (2026-12-19) a restore that is due: not inside a Mog House or a battlefield (nobody can come in there); it waits
    -- until he is out. Offline again before it came: his next log in plans it again (F.loginNote)
    for cid, due in pairs(F.restoreDue) do
        local controller = GetPlayerByID(cid)
        if controller ~= nil and now >= due then
            local okM, inMog = pcall(function()
                return controller:isInMogHouse()
            end)

            local okB, field = pcall(function()
                return controller:getBattlefield()
            end)

            if not (okM and inMog == true) and not (okB and field ~= nil) then
                local ok, err = pcall(F.restore, controller)
                if not ok then
                    F.restoreDue[cid] = nil
                    print(string.format('[alliance] form, restore: %s', tostring(err)))
                end
            end
        end
    end

    for _, r in pairs(F.runs) do
        if r.state ~= nil then
            local ok, err = pcall(pass, r, now)
            if not ok then
                print(string.format('[alliance] form: %s', tostring(err)))
            end
        end
    end

    -- (2026-12-16, plans) in one party pt1 of the plan in use is who is out (F.mirror); the records as they are now (a
    -- 'plan' listener must not add one while pairs runs)
    local players = {}
    for cid in pairs(A.records) do
        players[#players + 1] = GetPlayerByID(cid)
    end

    for _, controller in ipairs(players) do
        local ok, err = pcall(F.mirror, controller, now)
        if not ok then
            print(string.format('[alliance] form, pt1: %s', tostring(err)))
        end
    end

    -- a breakup on its way (F.breakup): over when the game shows no alliance; said once when it takes long
    for cid, sent in pairs(F.breaking) do
        local controller = GetPlayerByID(cid)
        if controller == nil or controller:checkSoloPartyAlliance() ~= 2 then
            F.breaking[cid] = nil
        elseif not sent.said and now - sent.at >= F.BREAK_WAIT then
            sent.said = true
            tell(controller, { string.format('The game still shows the old alliance, %d seconds after the breakup. !squad alliance breakup sends it again.',
                F.BREAK_WAIT) })
        end
    end
end

-----------------------------------
-- !squad alliance
-----------------------------------
-- (fix 4, co-op) the parties of the game alliance the player stands in, by the alliance's numbers (A.partyOf, the same for
-- every player): [n] = { count, player = the name of a real player in that party (nil: a party of bots) }
F.gameParties = function(controller)
    local parties = {}
    for _, member in pairs(controller:getAlliance() or {}) do
        local n = A.partyOf(member)
        local p = parties[n] or { count = 0 }
        parties[n] = p
        p.count = p.count + 1
        if member:getObjType() == xi.objType.PC and not BotIsBot(member:getID()) then
            p.player = p.player or member:getName()
        end
    end

    return parties
end

-- (fix 4, co-op) "!squad alliance" for a player who stands in another player's formed alliance: its parties as the game
-- numbers them, whose each is, her own members, and what she may change
F.showVisiting = function(controller, host)
    local parties = F.gameParties(controller)
    local mine = A.partyOf(controller)
    local lines = { string.format('%s\'s alliance:', host) }
    for n = 1, 3 do
        local p = parties[n]
        if n == mine then
            local names = { controller:getName() }
            for _, member in ipairs(A.all(controller)) do
                names[#names + 1] = member:getName()
            end

            lines[#lines + 1] = string.format('pt%d: your party (%d): %s', n, p and p.count or #names, A.nameList(names))
        elseif p ~= nil then
            lines[#lines + 1] = string.format('pt%d: %s\'s party (%d)', n, p.player or host, p.count)
        end
    end

    lines[#lines + 1] = string.format('%s formed it: you change only your own members (!squad status, your /p calls reach them).', host)
    return lines
end

-- -> lines
-- (the Setup view's list, !squad alliance) everyone the player could line up, as pool() finds them, on the line-up in use;
-- e.party is the party it is lined up for (the bots in his party: 1), nil when it is not lined up. Reading makes no record.
-- -> entries (see pool), and how many Classic squadmates were left out
F.roster = function(controller)
    return pool(controller, A.record(controller) ~= nil and lineupOf(controller) or { {}, {}, {} })
end

F.show = function(controller)
    local host = A.hostName(controller)
    if host ~= nil then
        return F.showVisiting(controller, host)
    end

    local r = F.runs[controller:getID()]
    -- (fix 4) reading makes no record: a player who has none has an empty line-up
    local c = A.record(controller)
    local lineup = c ~= nil and lineupOf(controller) or { {}, {}, {} }
    local lines = {}
    if r ~= nil and r.state ~= nil then
        lines[1] = string.format('Alliance (%s): %s.', r.state, summary(r, controller))
    else
        lines[1] = 'Alliance line-up (not formed: !squad alliance form calls exactly this line-up).'
    end

    -- (fix 9) not formed yet: pt1 as form will take it (the party's bots first, five beside the player), on a copy
    if r == nil or r.state == nil then
        local view = { {}, {}, {} }
        for n = 1, 3 do
            for i, name in ipairs(lineup[n]) do
                view[n][i] = name
            end
        end

        F.ownPartyFirst(controller, view)
        lineup = view
    end

    -- (fix 4, co-op) another player's party in this alliance, by the game's numbers: "pt3: Secunda's party (4)"
    local parties = F.gameParties(controller)
    for n = 1, 3 do
        local names = {}
        local elsewhere = 0 -- (lined up, but with another player: not counted in this party)
        if n == 1 then
            names[1] = controller:getName()
        end

        for _, name in ipairs(lineup[n]) do
            local who = F.find(controller, name)
            local text = who and who.show or name
            local bot = who and who.id and BotIsOnline(who.id) and GetPlayerByID(who.id) or nil
            local with = who and who.kind == 'bot' and A.playsWith(controller, who.id) or nil
            if who == nil then
                text = string.format('%s (unknown)', name)
            elseif with ~= nil then
                text = string.format('%s (with %s)', text, with)
                elsewhere = elsewhere + 1
            elseif r ~= nil and r.state ~= nil and who.id ~= nil and r.want[who.id] == nil then
                text = string.format('%s (not out)', text)
            elseif r ~= nil and r.state ~= nil and bot == nil then
                text = string.format('%s (on the way)', text)
            elseif r ~= nil and r.state ~= nil and not allied(bot, r.id) then
                text = string.format('%s (joining)', text)
            end

            names[#names + 1] = text
        end

        -- (2026-12-14) not formed yet: who stands in the player's party now is party 1 too (form takes them as they are)
        for _, member in pairs((n == 1 and (r == nil or r.state == nil)) and controller:getParty() or {}) do
            local name = string.lower(member:getName())
            if member:getID() ~= controller:getID() and lineupFind(lineup, name) == nil then
                names[#names + 1] = member:getName()
            end
        end

        -- members that are out and not in the line-up (called while the alliance stands)
        for _, id in ipairs(r and ordered(r) or {}) do
            local w = r.want[id]
            if w.party == n and lineupFind(lineup, w.name) == nil then
                names[#names + 1] = w.show
            end
        end

        local label = F.partyName(controller, n)
        if label ~= string.format('pt%d', n) then
            label = string.format('pt%d %s', n, label)
        end

        local other = parties[n]
        if
            n ~= 1 and
            other ~= nil and
            other.player ~= nil and
            other.player ~= controller:getName()
        then
            local line = string.format('pt%d: %s\'s party (%d)', n, other.player, other.count)
            if #names > 0 then
                line = string.format('%s; your pt%d line-up waits: %s', line, n, A.nameList(names))
            end

            lines[#lines + 1] = line
        else
            if #names == 0 then
                names[1] = '-'
            end

            lines[#lines + 1] = string.format('%s (%d): %s', label, #names - elsewhere - (names[1] == '-' and 1 or 0), table.concat(names, ', '))
        end
    end

    -- (2026-12-14) who could come and is not lined up (nor in the alliance): what "add" takes; form calls none of them
    local free = {}
    for _, e in ipairs((pool(controller, lineup))) do
        local job = A.JOBS[e.job]
        local text = job ~= nil and string.format('%s %s%d', e.show, string.upper(job), e.level) or e.show
        local inRun = r ~= nil and e.id ~= nil and r.want[e.id] ~= nil
        free[#free + 1] = (e.party == nil and not e.theirs and not inRun) and string.format('%s%s', text, e.body == nil and ' (home)' or '') or nil
    end

    if #free > 0 then
        lines[#lines + 1] = string.format('Not lined up (%d): %s', #free, A.nameList(free))
    end

    if (r == nil or r.state == nil) and #lineup[2] + #lineup[3] == 0 then
        lines[#lines + 1] = 'Nobody is lined up for pt2 or pt3 yet: form calls nobody until you line members up.'
        lines[#lines + 1] = 'Line up: add <member> pt2 | fill (all by job) | fill pt3 <preset> | name pt2 <name>. Then: form'
    elseif r == nil or r.state == nil then
        lines[#lines + 1] = 'Change it: move <name> pt3 | kick <name> | add <member> pt2 | clear | fill (all by job). Form calls exactly this line-up.'
    elseif c == nil or (c.leaders[2] == nil and c.leaders[3] == nil) then
        lines[#lines + 1] = 'Parties 2 and 3 are still being built.'
    else
        lines[#lines + 1] = 'Change it: move <name> pt3 | kick <name> | add <member> pt2 | breakup'
    end

    return lines
end

-- (fix 4, co-op) "add" and the tell "join pt3" from a player who stands in another player's formed alliance: by the game
-- alliance's numbers, only into her own party. -> lines, ok
F.addVisiting = function(controller, who, n, host)
    local mine = A.partyOf(controller)
    if n ~= mine then
        return { string.format('pt%d is not your party: in %s\'s alliance yours is pt%d, and you change only your own members.', n, host, mine) }, false
    end

    local bot = who.id ~= nil and BotIsOnline(who.id) and GetPlayerByID(who.id) or nil
    if bot ~= nil and allied(controller, who.id) and A.partyOf(bot) == mine then
        return { string.format('%s is in pt%d already.', who.show, mine) }, false
    end

    local with = who.kind == 'bot' and A.playsWith(controller, who.id) or nil
    if with ~= nil then
        return { string.format('%s is playing with %s.', who.show, with) }, false
    end

    -- (a squadmate comes into its owner's party by itself once called)
    if who.kind ~= 'bot' or bot == nil then
        local ok, whyNot = summon(controller, who)
        if not ok then
            return { whyNot }, false
        elseif who.kind == 'bot' then
            return { string.format('%s is logging in: /tell %s join pt%d once it is here.', who.show, who.show, mine) }, true
        end

        return { string.format('%s is called to your party (pt%d).', who.show, mine) }, true
    end

    freeForPlayer(who.id)
    if bot:getPartyLeader() ~= nil then
        BotLeaveParty(who.id)
        return { string.format('%s leaves its party first: /tell %s join pt%d again in a moment.', who.show, who.show, mine) }, false
    elseif not BotJoinParty(who.id, controller:getID()) then
        return { 'Your party is full, or you do not lead it.' }, false
    end

    return { string.format('%s joins your party (pt%d).', who.show, mine) }, true
end

-- into the line-up, and into that party when the alliance stands. moving: the member must be lined up already.
-- id: the bot a tell reached (F.pick). -> lines, ok
F.add = function(controller, word, n, moving, id)
    if n == nil then
        return { 'Which party? pt1, pt2 or pt3 (or a party\'s name).' }, false
    end

    local who, why = F.pick(controller, word, id)
    if who == nil then
        return { why }, false
    end

    local host = A.hostName(controller)
    if host ~= nil then
        return F.addVisiting(controller, who, n, host)
    end

    local r = F.runs[controller:getID()]
    local live = r ~= nil and r.state ~= nil
    local lineup = lineupOf(controller)
    local old, at = lineupFind(lineup, who.name, who.alt)
    if old == nil and live and who.id ~= nil and r.want[who.id] ~= nil then
        old = r.want[who.id].party
    end

    if moving and old == nil then
        return { string.format('%s is not in the alliance: !squad alliance add %s pt%d', who.show, who.show, n) }, false
    end

    -- (fix 4) lined up for this party but not out (at home, or it went home): in a formed alliance "add" calls it, as
    -- "form" calls the line-up; before forming it waits for "form"
    local out = live and ((who.id ~= nil and r.want[who.id] ~= nil) or r.names[who.name] ~= nil)
    local again = old == n and live and not out
    -- (2026-12-16, plans) in one party pt1 is who is out: adding a member to it calls it now (F.mirror keeps pt1)
    local callNow = n == 1 and not live and mirroring(controller)
    local here = who.id ~= nil and BotIsOnline(who.id) and allied(controller, who.id)
    local book = bookOf(controller)
    -- (a newcomer that found no free place: the player gives it one now, if there is one. (2026-12-16, review) It stays
    -- outside the plan until the place is given below: a refused Add ("pt1 is full") changed nothing)
    local outsider = callNow and here and book.outside[who.name] == true
    if callNow and here and book.leaving[who.id] ~= nil then
        -- (2026-12-16, review) taken out in a fight and still here: the player wants it, it stays (a squadmate's call is
        -- the recruits' own, which tells the line-up: F.calledBack)
        -- ((2026-12-16, review) which says the line itself: not said twice)
        if who.kind == 'recruit' then
            -- (2026-12-20) the player's own add is a call: a fallen one is released (call_timer.lua T.releaseOnCall)
            xi.recruits.call(controller, tostring(who.id), true)
            F.calledBack(controller, who.id, who.name, who.alt)
            return {}, true
        end

        F.calledBack(controller, who.id, who.name, who.alt)
        return { string.format('%s stays with you: it is in your plan again.', who.show) }, true
    elseif callNow and here and not outsider then
        return { string.format('%s is in your party already.', who.show) }, false
    elseif callNow and old == n then
        again = true
    elseif old == n and not live then
        return { string.format('%s is lined up for %s: it comes when you form (!squad alliance form).', who.show, F.partyName(controller, n)) }, false
    elseif old == n and not again then
        return { string.format('%s is in %s already.', who.show, F.partyName(controller, n)) }, false
    end

    if live and F.poolBusy(controller) then
        return { F.POOL_LINE }, false
    end

    -- (a bot that follows another player, or waits for one that is changing areas: alliance.lua)
    local with = who.kind == 'bot' and A.playsWith(controller, who.id) or nil
    if with ~= nil then
        return { string.format('%s is playing with %s.', who.show, with) }, false
    end

    local room = F.PARTY_MAX - math.max(#lineup[n], live and countIn(r, n) or 0)
    local total = realInParty(controller) + #lineup[1] + #lineup[2] + #lineup[3]
    if n == 1 then
        room = room - realInParty(controller)
    end

    if room < 1 and not again then
        return { string.format('%s is full.', F.partyName(controller, n)) }, false
    elseif old == nil and total >= F.ALLIANCE_MAX then
        return { 'An alliance holds 18: the line-up is full.' }, false
    end

    if not again then
        if at ~= nil then
            table.remove(lineup[old], at)
        end

        lineup[n][#lineup[n] + 1] = who.name
        if outsider then
            book.outside[who.name] = nil
        end

        A.touch(controller)
    end

    if callNow then
        local mark = xi.callTimer.toldMark()
        local ok, whyNot, said = comeOver(controller, who)
        if not ok then
            local _, place = lineupFind(lineup, who.name, who.alt)
            if not again and place ~= nil then
                table.remove(lineup[1], place)
                if old ~= nil then
                    table.insert(lineup[old], at, who.name)
                end

                A.touch(controller)
            end

            -- (a reason the Invite said itself is not said twice: the menu still gets it, F.command)
            return said and {} or { whyNot }, false, whyNot
        end

        -- (2026-12-20, the #170 soak: three lines for one add) the Invite said its own words, or the call told how long it
        -- travels (call_timer.lua T.tellOnWay, a batch line of F.command): that is the one line
        if said or xi.callTimer.toldMark() ~= mark then
            return {}, true
        end

        return { string.format('%s is called to your party.', who.show) }, true
    end

    if not live then
        -- (2026-12-16, plans) a member lined up for pt2 or pt3 makes the plan an alliance line-up (F.parties)
        if n ~= 1 and plansOn(controller) then
            A.plan(controller).parties = 3
        end

        return { string.format('%s is lined up for %s.', who.show, F.partyName(controller, n)) }, true
    end

    local wasLeader = who.id ~= nil and old ~= nil and old ~= 1 and A.ensure(controller).leaders[old] == who.id
    if wasLeader then
        r.leaderWait[old] = GetSystemTime() + F.LEAVE_WAIT
    end

    local ok, whyNot = summon(controller, who)
    if not ok then
        return { whyNot }, false
    end

    want(r, controller, who, n)
    if again then
        return { string.format('%s is called to %s.', who.show, F.partyName(controller, n)) }, true
    end

    return { string.format('%s: %s.', who.show, F.partyName(controller, n)) }, true
end

-- the squadmates of a party preset into a party's line-up. -> lines, ok
F.fill = function(controller, n, word)
    if n == nil or word == nil or word == '' then
        return { '!squad alliance fill pt2 <preset number or name>   (!squad preset lists them)' }, false
    end

    local okP, P = pcall(require, 'modules/custom/lua/squad_presets')
    local num = okP and type(P) == 'table' and P.find(controller, word) or nil
    if num == nil then
        return { string.format('There is no preset "%s": !squad preset lists them.', tostring(word)) }, false
    end

    -- (fix 4) the preset's jobs, as "!squad preset call" sets them: the squad's own job and sub commands (their checks: a job
    -- not unlocked, the random squad), quiet, before the member is called; one that is out as a character takes them at its
    -- next look in a town (squad_recruits.lua), as with the preset
    local lines = {}
    local done, changed, later = 0, 0, {}
    -- (fix 5, review 3-B finding 7) a member that add then refuses (party full, in another party already, another
    -- player's, the 18) gets its own jobs back: fill changes nobody it did not add
    local function setJobs(slot, mjob, sjob, oldJob)
        xi.squad.quietSave = true
        local okJ, whyJ = pcall(function()
            if oldJob ~= mjob then
                xi.squad.command(controller, 'job', slot, string.upper(A.JOBS[mjob] or ''))
            end

            xi.squad.command(controller, 'sub', slot, (sjob or 0) ~= 0 and string.upper(A.JOBS[sjob] or '') or 'none')
        end)

        xi.squad.quietSave = nil
        if not okJ then
            print(string.format('[alliance] fill, jobs: %s', tostring(whyJ)))
        end
    end

    for _, m in ipairs(P.members(controller, GetSquad(controller:getID()) or {}, num)) do
        local mate, slot = m.mate, tostring(m.mate.slot or m.mate.name)
        local took, oldJob, oldSub = false, mate.mjob, mate.sjob or 0
        if mate.mjob ~= m.mjob or (mate.sjob or 0) ~= m.sjob then
            setJobs(slot, m.mjob, m.sjob, mate.mjob)

            local now = mate
            for _, again in ipairs(GetSquad(controller:getID()) or {}) do
                now = again.id == mate.id and again or now
            end

            if now.mjob ~= m.mjob then
                lines[#lines + 1] = string.format('%s keeps its job: it cannot be %s now.', mate.name, string.upper(A.JOBS[m.mjob] or '?'))
            else
                took = true
            end
        end

        local out, ok = F.add(controller, slot, n) -- (its slot: a bot player may have its name)
        if ok then
            done = done + 1
            if took then
                changed = changed + 1
                local recruits = xi.recruits
                local now = mate
                for _, again in ipairs(GetSquad(controller:getID()) or {}) do
                    now = again.id == mate.id and again or now
                end

                if
                    recruits and
                    type(recruits.mateOut) == 'function' and
                    recruits.mateOut(controller, now)
                then
                    later[#later + 1] = mate.name
                    if type(recruits.lookNow) == 'function' then
                        recruits.lookNow(controller, now)
                    end
                end
            end
        else
            lines[#lines + 1] = out[1]
            if took then
                setJobs(slot, oldJob, oldSub, m.mjob)
            end
        end
    end

    local jobs = changed > 0 and string.format(' %d took the jobs of the preset.', changed) or ' Their jobs are those of the preset.'
    table.insert(lines, 1, string.format('%s: %d from %s.%s', F.partyName(controller, n), done, P.name(controller, num), jobs))
    if #later > 0 then
        lines[#lines + 1] = string.format('%s %s out: the new job comes at its next town (or dismiss and call it).',
            table.concat(later, ', '), #later == 1 and 'is' or 'are')
    end

    return lines, done > 0
end

-- out of the line-up, and out of the alliance when it stands. -> lines, ok
F.kick = function(controller, word)
    local r = F.runs[controller:getID()]
    local live = r ~= nil and r.state ~= nil
    local lineup = lineupOf(controller)
    local who = F.find(controller, word) or { name = string.lower(tostring(word or '')), show = tostring(word or '') }
    local old, at = lineupFind(lineup, who.name, who.alt)
    local w = live and who.id ~= nil and r.want[who.id] or nil
    -- (2026-12-16, plans) in one party pt1 is who is out: taking a member out of it sends it home
    local here = who.id ~= nil and BotIsOnline(who.id) and allied(controller, who.id)
    if not live and (old == 1 or (old == nil and here)) and mirroring(controller) then
        -- (co-op: another player's bot player in the party is not this player's to send away)
        local with = who.kind == 'bot' and who.id ~= nil and A.playsWith(controller, who.id) or nil
        if with ~= nil then
            return { string.format('%s is playing with %s.', who.show, with) }, false
        end

        if at ~= nil then
            table.remove(lineup[1], at)
            A.touch(controller)
        end

        -- (a squadmate on its way is sent home too)
        local line = (here or who.kind == 'recruit') and sendHome(controller, who) or nil
        return { line or string.format('%s is off your party.', who.show) }, true
    end

    if old == nil and w == nil then
        return { string.format('%s is not in the alliance.', who.show) }, false
    end

    if live and F.poolBusy(controller) then
        return { F.POOL_LINE }, false
    end

    if at ~= nil then
        table.remove(lineup[old], at)
        A.touch(controller)
    end

    if live then
        r.names[who.name] = nil
    end

    if w == nil then
        return { string.format('%s is off the line-up.', who.show) }, true
    end

    if w.party ~= 1 and A.ensure(controller).leaders[w.party] == who.id then
        r.leaderWait[w.party] = GetSystemTime() + F.LEAVE_WAIT
    end

    if w.kind == 'recruit' then
        xi.recruits.dismiss(controller, tostring(who.id))
    elseif BotIsOnline(who.id) then
        BotLeaveParty(who.id)
    end

    drop(r, who.id)
    return { string.format('%s left the alliance.', who.show) }, true
end

-- The game ends its own alliance only when the world server has answered the breakup (BotAllianceBreakup sends it): the
-- members have left and the alliance is over here at once, but until that answer the player's party is still in the
-- old alliance. F.breaking keeps that: "form" waits for it (F.start), F.tick says so when it takes long, and breakup
-- typed again sends it again. -> lines, ok
F.breakup = function(controller)
    local cid = controller:getID()
    local r = F.runs[cid]
    local inGame = controller:checkSoloPartyAlliance() == 2 and type(BotAllianceBreakup) == 'function'
    if (r == nil or r.state == nil) and F.breaking[cid] ~= nil and inGame then
        BotAllianceBreakup(cid)
        F.breaking[cid] = { at = GetSystemTime() }
        return { 'The old alliance is still breaking up: the breakup was sent again.' }, true
    elseif
        (r == nil or r.state == nil) and
        inGame and
        #F.otherPlayers(controller) > 0
    then
        -- (fix 5, co-op) a player in an alliance made by the game's invite who formed nothing of his own: no extra party of
        -- his goes; the game alliance stands. Both players are told
        local others = F.otherPlayers(controller)
        local names = {}
        for i, other in ipairs(others) do
            names[i] = string.format('%s\'s', other:getName())
            tell(other, { string.format('%s has no extra parties to send home: the alliance stands as it is.', controller:getName()) })
        end

        return { string.format('You have no extra parties to send home: your party stays allied with %s (/acmd leave takes it out).',
            table.concat(names, ' and ')) }, true
    elseif r == nil or r.state == nil then
        return { 'No alliance is formed. (The line-up is kept: !squad alliance.)' }, false
    end

    if F.poolBusy(controller) then
        return { F.POOL_LINE }, false
    end

    local stood = r.state == 'formed'
    local others = stood and F.otherPlayers(controller) or {}
    local extra = {}
    for n = 2, 3 do
        if A.ensure(controller).leaders[n] ~= nil then
            extra[#extra + 1] = string.format('pt%d', n)
        end
    end

    -- (review F4) a breakup sent while still forming is waited for as one sent for a formed alliance
    local alone = #F.otherPlayers(controller) == 0
    local home = dissolve(r, controller)
    if alone and controller:checkSoloPartyAlliance() == 2 then
        F.breaking[cid] = { at = GetSystemTime() }
    end

    local lines = { 'The alliance has ended. The line-up is kept.' }
    if #others > 0 then
        -- (fix 5, co-op) only his own extra parties went; the game alliance with the other player's party stands
        local names = {}
        for i, other in ipairs(others) do
            names[i] = string.format('%s\'s', other:getName())
            tell(other, { string.format('%s sent %s home: your party stays allied with %s\'s.', controller:getName(),
                #extra > 0 and table.concat(extra, ' and ') or 'no party', controller:getName()) })
        end

        lines[1] = string.format('Your %s left the alliance; your party stays allied with %s. The line-up is kept.',
            #extra > 0 and table.concat(extra, ' and ') or 'extra parties', table.concat(names, ' and '))
    end

    if #home > 0 then
        lines[2] = string.format('Your party has no room for %s: they went home.', A.nameList(home))
    end

    return lines, true
end

-- (fix 4, co-op) the game's own alliance of this player's party with other real players' parties (allied by invite), into which
-- "form" can build his remaining party. -> { player = the other player's name, parties = n }, or { refusal = line }, or nil (some
-- other alliance: nothing is built into it)
F.invited = function(controller)
    if A.inFormed(controller) then
        return nil
    end

    local cid = controller:getID()
    local parties = {}
    local count = 0
    local probe, spare = nil, nil
    for _, member in pairs(controller:getAlliance() or {}) do
        local leader = member:getPartyLeader()
        local key = leader and leader:getID() or member:getID()
        if parties[key] == nil then
            parties[key] = { real = nil }
            count = count + 1
        end

        local id = member:getID()
        if member:getObjType() == xi.objType.PC and not BotIsBot(id) then
            parties[key].real = parties[key].real or member:getName()
        elseif key == cid then
            probe = probe or id
        elseif key ~= id then
            -- (fix 5, review 3-B finding 5) with no bot in his own party: any bot of the alliance that leads no party. The
            -- game answers "not alliance leader" before it looks at the one asked, and a bot that leads nothing cannot join
            spare = spare or id
        end
    end

    probe = probe or spare

    local other = nil
    for key, p in pairs(parties) do
        if key ~= cid and p.real == nil then
            return nil -- (a party of bots: an alliance of another kind)
        elseif key ~= cid then
            other = other or p.real
        end
    end

    if other == nil then
        return nil
    elseif count >= 3 then
        return { refusal = 'Your alliance has three parties already: there is no place for one more.' }
    end

    -- (only the alliance's leader adds a party: asked of the game with a member of his own party, which changes nothing)
    local _, why = BotAllianceJoin(probe or cid, cid)
    if why == 'not alliance leader' then
        return { refusal = string.format('%s leads this alliance: %s can give you the lead (/acmd leader %s), then form again.', other, other, controller:getName()) }
    end

    return { player = other, parties = count }
end

-- call everyone lined up and build the alliance (only them: the rule below). -> lines, ok
-- restoring (2026-12-19, F.restore): the formed alliance of his last session, formed again after a server restart. Its members
-- come back untimed, and a squadmate at home when he left stays home (only who was out comes back)
F.start = function(controller, restoring)
    local cid = controller:getID()
    local old = F.runs[cid]
    if old ~= nil and old.state ~= nil then
        return { string.format('The alliance is %s already: add, move and kick change it, breakup ends it.', old.state) }, false
    end

    -- (a breakup that has not come through: a party that joined now would join the old alliance, and go with it)
    local leader = controller:getPartyLeader()
    local inGame = controller:checkSoloPartyAlliance() == 2
    if not inGame then
        F.breaking[cid] = nil
    end

    -- (fix 4, co-op) allied by the game's invite with another player's party: his remaining party is built into it
    local invited = (inGame and F.breaking[cid] == nil and (leader == nil or leader:getID() == cid)) and F.invited(controller) or nil
    if leader ~= nil and leader:getID() ~= cid then
        return { 'Only the leader of your party can form the alliance.' }, false
    elseif inGame and F.breaking[cid] ~= nil then
        return { 'The old alliance is still breaking up: try again in a moment.' }, false
    elseif invited ~= nil and invited.refusal ~= nil then
        return { invited.refusal }, false
    elseif inGame and A.hostName(controller) ~= nil then
        return { string.format('You stand in %s\'s alliance: %s forms and changes it, you change only your own members.', A.hostName(controller),
            A.hostName(controller)) }, false
    elseif inGame and invited == nil then
        return { 'You are in an alliance already.' }, false
    elseif #controller:getPartyWithTrusts() > #controller:getParty() then
        return { 'A Trust is out. Dismiss it before forming an alliance.' }, false
    elseif controller:hasStatusEffect(xi.effect.LEVEL_SYNC) then
        return { 'Alliance fights run without Level Sync: end it first.' }, false
    elseif F.poolBusy(controller) then
        return { F.POOL_LINE }, false
    end

    -- THE RULE (2026-12-14, the owner: "Form should never call anyone you have not seen and accepted"): form calls exactly
    -- the line-up, and the bots standing in the player's party now, who are pt1 whether lined up or not. It adds nobody by
    -- itself: a member comes into the alliance because the player lined it up (add, fill by job, fill ptN <preset>, a plan
    -- he loaded), named it (add in a formed alliance, /tell <bot> join pt2) or called it himself (F.places). Not a second
    -- player's members that stand in this party: they are not this player's to line up.
    -- (fix 9) the party's bots come before names lined up for pt1 that are not in the party, and pt1 never holds more than fits
    local lineup = lineupOf(controller)
    local before, added = F.ownPartyFirst(controller, lineup)

    -- nobody lined up for a second party: nothing is formed and nobody is called. A refused form writes nothing into the
    -- saved line-up: the party members just added to pt1 come out again (soak Q2)
    if #lineup[2] + #lineup[3] == 0 then
        lineup[1] = before
        return { 'Nobody is lined up for pt2 or pt3: nobody was called. Line members up yourself (!squad alliance add <name> pt2)',
            'or by job (!squad alliance fill), then form again. !squad alliance shows the line-up and who can come.' }, false
    end

    if added then
        A.touch(controller)
    end

    -- a name lined up for pt1 that no longer fits beside the party's bots (and found no room in pt2 or pt3) is not called
    local lines, gone = {}, {}
    for _, name in ipairs(before) do
        if lineupFind(lineup, name) == nil then
            gone[#gone + 1] = A.shownName(controller, name)
        end
    end

    if #gone > 0 then
        lines[1] = string.format('Your party has no room for %s: off the line-up, not called.', A.nameList(gone))
    end

    if #lineup[1] == 0 then
        lines[#lines + 1] = 'Your own party needs a second member: !squad alliance add <member> pt1'
        return lines, false
    end

    local shown = #lines
    local r =
    {
        id = cid, state = 'forming', want = {}, names = {}, issues = {}, said = {}, leaderWait = {}, seq = 0,
        zone = controller:getZoneID(), deadline = GetSystemTime() + F.FORM_WAIT, hardDeadline = GetSystemTime() + 3 * F.FORM_WAIT,
        restoring = restoring == true or nil,
    }

    -- F.runs holds it from here on: a recruit that is called asks F.places at once
    F.runs[cid] = r
    F.ended[cid] = nil -- (a new alliance: the members that come out are its own, F.places)
    local called, fromHome, stayed = 0, {}, {}
    for n = 1, 3 do
        local party = {}
        -- (fix 4, co-op) with another player's party in the alliance there is room for one more party of his: pt2 (pt3 when
        -- only pt3 is lined up); the other player's party takes the number left free
        local skip = invited ~= nil and n == 3 and #lineup[2] > 0
        if skip and #lineup[3] > 0 then
            local shown = {}
            for i, name in ipairs(lineup[3]) do
                shown[i] = A.shownName(controller, name)
            end

            lines[#lines + 1] = string.format('pt3 stays out: %s\'s party takes the third place (%s).', invited.player, A.nameList(shown))
        end

        for _, name in ipairs(skip and {} or lineup[n]) do
            -- (a bot that plays with another player by now is not taken from that player: as "add" refuses it)
            local who, why = F.find(controller, name)
            local with = who ~= nil and who.kind == 'bot' and A.playsWith(controller, who.id) or nil
            if who == nil then
                lines[#lines + 1] = why
            elseif with ~= nil then
                lines[#lines + 1] = string.format('%s is playing with %s.', who.show, with)
            elseif
                restoring and
                (who.kind == 'mate' or (who.kind == 'recruit' and (xi.recruits.loadState()[who.id] or {}).out ~= 1))
            then
                stayed[#stayed + 1] = who.show -- (2026-12-19: at home when he left, it stays home)
            else
                party[#party + 1] = who
            end
        end

        if n ~= 1 and #party == 1 then
            lines[#lines + 1] = string.format('%s has only %s: a party of one cannot join an alliance.',
                F.partyName(controller, n), party[1].show)
            party = {}
        end

        for _, who in ipairs(party) do
            local home = who.id == nil or not BotIsOnline(who.id)
            who.untimed = restoring == true or nil -- (2026-12-19: brought back, no call/death timer)
            want(r, controller, who, n) -- (before the call: a recruit's own tick asks F.places)
            local ok, why = summon(controller, who)
            if ok then
                called = called + 1
                fromHome[#fromHome + 1] = home and who.show or nil
            else
                lines[#lines + 1] = why
                r.names[who.name] = nil
                if who.id ~= nil then
                    drop(r, who.id)
                end
            end
        end
    end

    if countIn(r, 2) + countIn(r, 3) == 0 or countIn(r, 1) == 0 then
        lines[#lines + 1] = 'The alliance was not formed: it needs your party and one more, of two members or more each.'
        dissolve(r, controller)
        return lines, false
    end

    A.ensure(controller).leaders = {}
    -- (the player sees that it is his line-up: how many per party, and who comes from home or logs in)
    local from = #fromHome > 0 and string.format(' From home: %s.', A.nameList(fromHome)) or ' All are out already.'
    if restoring then
        local home = #stayed > 0 and string.format(' At home when you left, not called: %s.', A.nameList(stayed)) or ''
        table.insert(lines, shown + 1, string.format('Your alliance from your last session comes back together (%s).%s', summary(r, controller), home))
        return lines, true
    end

    table.insert(lines, shown + 1, string.format('Forming the alliance: %d are called (%s).%s', called, summary(r, controller), from))
    return lines, true
end

-- name pt2 <name> | name pt2 off: a party's name in the plan in use (design 4.1), usable wherever pt2 is. -> lines, ok
F.name = function(controller, words)
    local n, used = F.partyWord(controller, words, 2)
    local name = string.lower(tostring(words[2 + used] or ''))
    if n == nil or name == '' then
        return { '!squad alliance name <pt1|pt2|pt3> <name>   |   name <pt1|pt2|pt3> off' }, false
    end

    local ok, why = A.setPartyName(controller, n, name ~= 'off' and name or nil)
    if not ok then
        return { string.format('pt%d is not named: %s.', n, tostring(why)) }, false
    elseif name == 'off' then
        return { string.format('pt%d has no name of its own now.', n) }, true
    end

    return { string.format('pt%d is %s now: /p %s hold, !squad alliance add <member> %s.', n, name, name, name) }, true
end

-- !squad alliance <words>
-- (2026-12-14) "!squad alliance clear": the line-up kept in the plan is emptied (the bots standing in the player's party are
-- still pt1 at the next form, as they stand). Nobody is called or sent home. Not while the alliance is forming or formed:
-- kick and move change it then. -> lines
F.clear = function(controller, n)
    local r = F.runs[controller:getID()]
    if r ~= nil and r.state ~= nil then
        return { string.format('The alliance is %s: kick and move change its line-up, breakup ends it.', r.state) }, false
    end

    local lineup = lineupOf(controller)
    -- (2026-12-16, plans) clear pt<n>: that party's line-up only (the party heading's "remove this party")
    if n ~= nil and plansOn(controller) then
        if n == 1 then
            return { 'Your own party is who is out: send members home instead (!squad alliance home pt1).' }, false
        elseif #lineup[n] == 0 then
            return { string.format('Nobody is lined up for %s.', F.partyName(controller, n)) }, false
        end

        local count = #lineup[n]
        lineup[n] = {}
        A.touch(controller)
        return { string.format('%s is cleared: %d off the line-up, nobody was sent home.', F.partyName(controller, n), count) }, true
    end

    if #lineup[1] + #lineup[2] + #lineup[3] == 0 then
        return { 'Nobody is lined up.' }, false
    end

    lineup[1], lineup[2], lineup[3] = {}, {}, {}
    A.touch(controller)
    return { 'The line-up is cleared. Line members up (!squad alliance add <name> pt2) or fill by job (!squad alliance fill), then form.' }, true
end

-- (2026-12-16, plans) parties 3 | 1: "+ Add a second party" and "Remove parties 2 and 3". pt2 and pt3 come and go together;
-- the plan keeps it (plan.parties = 3). Not while an alliance is forming or formed. -> lines, ok
F.parties = function(controller, word)
    local count = tonumber(word)
    local r = F.runs[controller:getID()]
    if count ~= 1 and count ~= 3 then
        return { '!squad alliance parties 3 (a second and a third party to line up) | parties 1 (your own party only)' }, false
    elseif r ~= nil and r.state ~= nil then
        return { string.format('The alliance is %s: break it up first (!squad alliance breakup), then change its parties.', r.state) }, false
    elseif A.hostName(controller) ~= nil then
        return { string.format('You stand in %s\'s alliance: %s changes its parties.', A.hostName(controller), A.hostName(controller)) }, false
    end

    local plan = A.plan(controller)
    local lineup = lineupOf(controller)
    if count == 3 then
        plan.parties = 3
        A.touch(controller)
        return { 'Parties 2 and 3 are in your plan: line members up there (!squad alliance add <name> pt2), then form.' }, true
    end

    local gone = #lineup[2] + #lineup[3]
    lineup[2], lineup[3] = {}, {}
    plan.parties = nil
    A.touch(controller)
    return { string.format('Your plan is one party again: %d off the line-up of pt2 and pt3, nobody was sent home.', gone) }, true
end

-- (2026-12-16, plans) home [pt<n>]: everyone the player has out, or the members of one party, go home, whatever kind: a
-- squadmate is dismissed, a bot player that is not the player's own leaves the party for its own plans. Not formed, a member
-- counts for the party it is lined up for (pt1 if none); pt2 and pt3 keep their line-up (form calls them again), pt1 in one
-- party is who is out, so it empties. -> lines, ok
F.home = function(controller, n)
    local r = F.runs[controller:getID()]
    local live = r ~= nil and r.state ~= nil
    if live and F.poolBusy(controller) then
        return { F.POOL_LINE }, false
    end

    local lineup = lineupOf(controller)
    local m = bookOf(controller)
    local lines, names, later = {}, {}, {}
    for _, member in ipairs(A.all(controller)) do
        local id = member:getID()
        local who = F.find(controller, member:getName())
        if who == nil or who.id ~= id then
            who = { id = id, name = string.lower(member:getName()), show = member:getName(), kind = 'bot' }
        end

        local lined, at = lineupFind(lineup, who.name, who.alt)
        local party = live and r.want[id] ~= nil and r.want[id].party or (A.formed(controller) and A.partyOf(member)) or lined or 1
        -- (one already on its way out is not sent, nor named, again)
        if (n == nil or party == n) and m.leaving[id] == nil then
            local w = live and r.want[id] or nil
            if w ~= nil and w.party ~= 1 and A.ensure(controller).leaders[w.party] == id then
                r.leaderWait[w.party] = GetSystemTime() + F.LEAVE_WAIT
            end

            if w ~= nil then
                drop(r, id)
            end

            if not live and lined == 1 then
                table.remove(lineup[1], at)
            end

            local line = sendHome(controller, who)
            if line ~= nil and who.kind == 'bot' then
                lines[#lines + 1] = line
            elseif m.leaving[id] ~= nil then
                later[#later + 1] = (who.altShow or '') ~= '' and who.altShow or who.show
            else
                names[#names + 1] = (who.altShow or '') ~= '' and who.altShow or who.show
            end
        end
    end

    local where = n ~= nil and string.format(' of %s', F.partyName(controller, n)) or ''
    if #names + #lines + #later == 0 then
        return { string.format('Nobody%s is out.', where) }, false
    end

    A.touch(controller)
    if #later > 0 then
        table.insert(lines, 1, string.format('Going home when the fight ends%s: %s.', where, A.nameList(later)))
    end

    if #names > 0 then
        table.insert(lines, 1, string.format('Sent home%s: %s.', where, A.nameList(names)))
    end

    return lines, true
end

-- (2026-12-16, plans) a plan put in use "with its members" (alliance_plans.lua commands.load) brings them: who it has and is
-- not out is called (in one party pt1; pt2 and pt3 only when the alliance stands, before that they are its line-up and Form
-- calls them), and who is out but not in it goes home. -> how many were called and sent home
A.lineup = type(rawget(A, 'lineup')) == 'table' and A.lineup or {}
A.lineup.bring = function(player)
    local r = F.runs[player:getID()]
    local live = r ~= nil and r.state ~= nil
    if live and F.poolBusy(player) then
        tell(player, { F.POOL_LINE })
        return 0
    end

    local lineup = lineupOf(player)
    local lines, called, home, cannot = {}, {}, {}, {}
    xi.callTimer.batchBegin(player) -- (2026-12-20: who travels, in one line after the others, T.batchEnd)
    for _, member in ipairs(A.all(player)) do
        local id = member:getID()
        local who = F.find(player, member:getName())
        if who == nil or who.id ~= id then
            who = { id = id, name = string.lower(member:getName()), show = member:getName(), kind = 'bot' }
        end

        if lineupFind(lineup, who.name, who.alt) == nil then
            if live and r.want[id] ~= nil then
                drop(r, id)
            end

            sendHome(player, who)
            home[#home + 1] = (who.altShow or '') ~= '' and who.altShow or who.show
        end
    end

    for n = 1, live and 3 or 1 do
        for _, name in ipairs(lineup[n]) do
            local who, why = F.find(player, name)
            local w = who ~= nil and live and who.id ~= nil and r.want[who.id] or nil
            local out = who ~= nil and who.id ~= nil and BotIsOnline(who.id) and allied(player, who.id)
            if who == nil then
                lines[#lines + 1] = why
            elseif w ~= nil and w.party ~= n then
                if w.party ~= 1 and A.ensure(player).leaders[w.party] == who.id then
                    r.leaderWait[w.party] = GetSystemTime() + F.LEAVE_WAIT
                end

                w.party = n -- (the pass moves it)
            elseif live and w == nil and r.names[who.name] == nil then
                local ok, whyNot = summon(player, who)
                if ok then
                    want(r, player, who, n)
                    called[#called + 1] = who.show
                else
                    lines[#lines + 1] = whyNot
                end
            elseif not live and not out then
                -- (one that cannot come stays in the plan, its row says why: F.rowState)
                local ok, whyNot = comeOver(player, who)
                if ok then
                    called[#called + 1] = who.show
                else
                    cannot[#cannot + 1] = string.format('%s (%s)', who.show, string.gsub(tostring(whyNot or 'it cannot come now'), '%.$', ''))
                end
            end
        end
    end

    table.insert(lines, 1, string.format('With its members: %s called, %s sent home.', #called > 0 and A.nameList(called) or 'nobody',
        #home > 0 and A.nameList(home) or 'nobody'))
    if #cannot > 0 then
        table.insert(lines, 2, string.format('Could not come, still in the plan: %s.', table.concat(cannot, ', ')))
    end

    for _, line in ipairs(xi.callTimer.batchEnd(player, true)) do
        lines[#lines + 1] = line
    end

    tell(player, lines)
    return #called + #home
end

-- (2026-12-16, plans) a plan put in use keeping who is out (alliance_plans.lua commands.load "keep"): nobody is called or
-- sent home. Who is out joins party 1 of the plan (one lined up for pt2 or pt3 there stays there), the plan's own party 1
-- members that are not out stay as at home; when the places run out who is out wins. Parties 2 and 3 are untouched.
-- plan: the plan about to be used. -> the line that says it
A.lineup.keep = function(player, plan)
    local cid = player:getID()
    local lineup = plan.lineup
    local st = type(xi.recruits) == 'table' and type(xi.recruits.loadState) == 'function' and xi.recruits.loadState() or {}
    local made, kept, seen = {}, {}, {}
    for _, member in pairs(player:getParty() or {}) do
        local id = member:getID()
        if member:getObjType() == xi.objType.PC and BotIsBot(id) and A.playsWith(player, member) == nil then
            local e = st[id] ~= nil and st[id].owner == cid and st[id] or nil
            local name = string.lower(member:getName())
            local n, i = lineupFind(lineup, name, e ~= nil and string.lower(tostring(e.mn or '')) or nil)
            if n == nil or n == 1 then
                local entry = n == 1 and lineup[1][i] or name
                made[#made + 1], seen[entry] = entry, true
                kept[#kept + 1] = member:getName()
            end
        end
    end

    local room = F.PARTY_MAX - realInParty(player)
    local dropped = {}
    for _, name in ipairs(lineup[1]) do
        if not seen[name] and #made < room then
            made[#made + 1] = name
        elseif not seen[name] then
            dropped[#dropped + 1] = A.shownName(player, name)
        end
    end

    lineup[1] = made
    local line = string.format('Kept who is out: %s.', #kept > 0 and A.nameList(kept) or 'nobody')
    if #dropped > 0 then
        -- (2026-12-16, review) their places in this plan are gone by the player's choice, and their settings in it with them
        line = string.format('%s Not kept in party 1: %s (no room). %s', line, A.nameList(dropped),
            #dropped == 1 and 'Its settings in this plan go with it.' or 'Their settings in this plan go with them.')
    end

    return line
end

F.command = function(player, words)
    if not ready() then
        tell(player, { 'Alliances need the newer server: press UPDATE in the launcher.' })
        return
    end

    local action = string.lower(tostring(words[1] or ''))
    local lines, ok, reason = nil, nil, nil
    local plans = plansOn(player)
    -- (2026-12-20) whoever is called here and travels: one line after the others (call_timer.lua T.batchEnd)
    xi.callTimer.batchBegin(player)
    if action == '' or action == 'list' or action == 'show' then
        lines = F.show(player)
    elseif action == 'add' or action == 'move' then
        lines, ok, reason = F.add(player, words[2], (F.partyWord(player, words, 3)), action == 'move')
    elseif action == 'fill' or action == 'suggest' then
        -- fill pt3 <preset>: a party preset's squadmates; fill (yes) alone: the whole line-up by job ("suggest" is its older word)
        local n, used = F.partyWord(player, words, 2)
        local sure = string.lower(tostring(words[2] or '')) == 'yes'
        if action == 'fill' and n ~= nil then
            lines = F.fill(player, n, words[2 + used])
        elseif words[2] == nil or sure then
            lines = F.fillByJob(player, sure)
        else
            lines = { '!squad alliance fill  the whole line-up by job  |  fill pt2 <preset>  a party preset into pt2' }
        end
    elseif action == 'form' then
        lines = F.start(player)
    elseif action == 'clear' then
        lines, ok = F.clear(player, (F.partyWord(player, words, 2)))
    elseif action == 'kick' or action == 'remove' then
        lines, ok = F.kick(player, words[2])
    elseif action == 'breakup' or action == 'disband' then
        lines = F.breakup(player)
    elseif action == 'name' then
        lines = F.name(player, words)
    elseif (action == 'parties' or action == 'home') and not plans then
        lines = { xi.squad.plansClassic() }
    elseif action == 'parties' then
        lines, ok = F.parties(player, words[2])
    elseif action == 'home' then
        local n = words[2] ~= nil and F.partyWord(player, words, 2) or nil
        if words[2] ~= nil and n == nil then
            lines, ok = { '!squad alliance home (everyone) | home pt2 (one party)' }, false
        else
            lines, ok = F.home(player, n)
        end
    elseif plans then
        lines = { '!squad alliance [form | fill | clear [pt2] | add <member> pt2 | fill pt3 <preset> | move <member> pt3 | kick <member> | parties 3|1 | home [pt2] | name pt2 <name> | breakup]' }
    else
        lines = { '!squad alliance [form | fill | clear | add <member> pt2 | fill pt3 <preset> | move <member> pt3 | kick <member> | name pt2 <name> | breakup]' }
    end

    for _, line in ipairs(xi.callTimer.batchEnd(player, true)) do
        lines[#lines + 1] = line
    end

    tell(player, lines)
    -- (2026-12-16, plans1: PROTOCOL-plans1.md 4.7) the menu's answer to a line-up edit: the al line, then alok, or alno with why
    local planFile = rawget(A, 'plans')
    if not plans or ok == nil or type(planFile) ~= 'table' then
        return
    end

    if ok then
        -- (2026-12-16, glue) the changed members' rows too, while the menu watches them (alliance_members.lua S.pushAll)
        local members = rawget(A, 'memberSettings')
        if type(members) == 'table' and type(members.pushAll) == 'function' then
            pcall(members.pushAll, player)
        end

        planFile.tell(player, planFile.summaryLine(player, 'al'))
        planFile.ok(player, 'lineup', 1)
    else
        local named = (action == 'add' or action == 'move' or action == 'kick' or action == 'remove') and words[2] or '-'
        local why = string.gsub(tostring(lines[1] or reason or 'not done'), '|', '/')
        planFile.tell(player, string.sub(string.format('squadpanel:alno|lineup|%s|-|%s', tostring(named), why), 1, 140))
    end
end

-----------------------------------
-- /tell Mira join pt2 (bots.lua xi.bots.onTell). "join my party" stays with bots.lua: party 1, at once.
-- -> true when the bot answered here
-----------------------------------
F.TELL_SMALL = { can = true, could = true, would = true, will = true, you = true, u = true, please = true, pls = true, plz = true, now = true }

F.onTell = function(bot, from, text)
    if not ready() then
        return false
    end

    local words = {}
    for word in string.lower(tostring(text or '')):gmatch('[%w_]+') do
        words[#words + 1] = word
    end

    local at = nil
    for i, word in ipairs(words) do
        if word == 'join' and at == nil then
            at = i
        end
    end

    local player = at and GetPlayerByName(from) or nil
    if player == nil then
        return false
    end

    -- the request is the whole tell: "join pt2", "join party 2", a party's name, with small words around it at most
    -- ("can you join pt2 please"). Talk with "join" in it lines nobody up: "can you join 2 of us later"
    local n, used = F.partyWord(player, words, at + 1)
    if n == nil then
        return false
    end

    for i, word in ipairs(words) do
        if (i < at or i > at + used) and not F.TELL_SMALL[word] then
            return false
        end
    end

    -- a number alone ("join 2") is a party only for a player who has a line-up, an alliance or one being formed
    if
        A.number(words[at + 1]) ~= nil and
        A.record(player) == nil and
        F.runs[player:getID()] == nil
    then
        return false
    end

    local id = bot:getID()
    local owner = type(xi.recruits) == 'table' and type(xi.recruits.ownerOf) == 'function' and xi.recruits.ownerOf(id) or nil
    if owner ~= nil and owner ~= player:getID() then
        BotTell(id, from, 'sorry, I am with someone else')
        return true
    end

    -- busy: a battlefield, or another player's party or alliance
    if bot:getBattlefield() ~= nil or A.playsWith(player, bot) ~= nil then
        BotTell(id, from, 'busy right now, sorry. maybe later?')
        return true
    end

    xi.callTimer.batchBegin(player)
    local lines, ok = F.add(player, bot:getName(), n, false, id)
    for _, line in ipairs(xi.callTimer.batchEnd(player, true)) do
        lines[#lines + 1] = line
    end

    if ok then
        BotTell(id, from, string.format('sure, %s it is', F.partyName(player, n)))
    else
        BotTell(id, from, 'can\'t do that right now, sorry')
    end

    tell(player, lines)
    return true
end

-- a call that moves or engages a recovering member ends its recovery: a position call set or ended (to, layout, away
-- ... and "follow"), "reset all", and (called directly) "follow", "attack" and a call that names the member
-- (alliance_calls.lua, alliance_marks.lua, bots.lua). (2026-12-14) Not the calls that change only what members do:
-- "reset" (actions), holds, tactics, the kill order, the end of a keep asleep
if type(A.listen) == 'function' then
    local callIn = function(_, members)
        for _, member in ipairs(members or {}) do
            F.callIn(member)
        end
    end

    A.listen('calls', function(controller, members, detail)
        if type(detail) == 'table' and detail.key ~= nil and A.POSITION[detail.key] then
            callIn(controller, members)
        end
    end, 'form')

    -- ("reset" alone ends what the members do and moves nobody: only "reset all" calls a resting member in)
    A.listen('reset', function(controller, members, detail)
        if detail ~= 'actions' then
            callIn(controller, members)
        end
    end, 'form')

    -- another player lined a member up (its player had logged out: alliance.lua take): the run it was in lets go of it,
    -- or that run would pull it back out of its new party when its player returns. (review F1) All of it: with F.wantedBy
    -- still naming the old run, the bot declined every later invitation (F.onInvite)
    A.listen('member', function(controller, members, detail)
        for _, member in ipairs(detail == 'registered' and members or {}) do
            for _, r in pairs(F.runs) do
                if r.id ~= controller:getID() and r.want[member:getID()] ~= nil then
                    drop(r, member:getID())
                end
            end
        end
    end, 'form')

    -- (2026-12-16, plans) a member came out or left: pt1 follows at once, not at the next second (F.mirror)
    A.listen('member', function(controller)
        F.mirror(controller)
    end, 'form_mirror')
end

A.form = F

return F
