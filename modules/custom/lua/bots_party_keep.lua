-----------------------------------
-- Bot players stay in your party over a log out (XI: Forever Offline, 2026-12-19)
--
-- The owner's decision: "If someone logs out with their bots in the field, they should log back in and keep their bots
-- present in the party if possible. Same for squadmates and alliances, so players can quit/reload without having to
-- impose a long time penalty on themselves." Restored at the log in, no call/death timer charged.
--
--   * Saved: the bot players in each real player's own party, as char vars on the player, [Keep]Bot1 to [Keep]Bot5
--     (character ids, 0 = empty). The database keeps them over a log out, a closed game and a server restart, and a backup
--     takes them along. Not saved: squadmates (their bodies come back by themselves, squad_recruits.lua), another player's
--     members, the members of a party another real player leads, alliance parties 2 and 3 (alliance_form.lua F.restore).
--   * Refreshed by the bots' heartbeat once a second (K.tick, from bots.lua xi.bots.onTick) from the party as it is, and
--     written only when it changed: a kick, a leave by request, a disband, a new invite. Nothing is written in a second
--     where nothing changed. Not while the party is being put together: K.SETTLE_S after a change of area or a log in,
--     during the /logout countdown, and from the log in until the restore is over (K.AFTER_S after it).
--   * Restored at a log in (not a change of area), K.LOGIN_WAIT seconds later, outside a Mog House and a battlefield (it
--     waits until he is out), after the alliance's own restore (which takes its pt1 members). Each saved bot that is still
--     a bot player, not a squadmate, not with the alliance's run, not in his party already and not playing with someone
--     else: one in the world comes beside him from another area (in his area it walks), one resting logs in beside him
--     (alliance_form.lua summon when alliances are on: Dynamis entrances and battlefields as for the line-up), then it
--     joins his party (bots.lua xi.bots.joinBack). No call/death timer is charged or stamped (who.untimed). One line says
--     who came back and who could not; one that could not is dropped from the list.
--     A relog never cancels a wait that runs either (K.waitRunning): a bot whose [Bot]BackAt lies ahead (its travel time
--     after an invite in the field, its Home Point after a fall) logs in where it was or stays where it is, joins his
--     party, and comes when its wait is over (bots.lua zone follow, backReady). A call stamp alone is no wait. A bot inside a
--     battlefield is never taken out of it.
--
--   * (2026-12-20) The game's own Remove (party menu, /pcmd kick) of one of his bot players or New squadmates is him
--     dismissing it (K.onKick): out of the list, out of his plan's call, not put back by anything here or in the alliance.
--
-- Wiring: one init.txt line after custom/lua/bots.lua; bots.lua's heartbeat calls K.tick. The keep itself is Lua only;
-- K.onKick is told by bots.cpp (xi.bots.onPartyKick, 2026-12-20): a server without that build never calls it.
-----------------------------------
require('modules/module_utils')

local m = Module:new('bots_party_keep')

xi = xi or {}
xi.bots = xi.bots or {}
xi.bots.partyKeep = xi.bots.partyKeep or {}
local K = xi.bots.partyKeep

K.VAR        = '[Keep]Bot%d' -- char vars on the player: the saved bots, by place
K.MAX        = 5             -- bots one party holds beside its player
K.PARTY_MAX  = 6
K.LOGIN_WAIT = 3             -- seconds after the log in before the bots are brought back (the game puts his party together)
K.SETTLE_S   = 10            -- seconds after a change of area or a log in before the party is read again
K.AFTER_S    = 30            -- seconds after the restore before the party is read again (the bots on their way join)
K.JOIN_FOR   = 30            -- seconds a bot brought back keeps trying to join
K.LEAVE_WAIT = 2             -- seconds a leave (a packet) gets before the join
K.BACK_VAR   = '[Bot]BackAt' -- (a bot's own char var: the moment it may come to its player, os.time; bots.lua backReady)

K.players = K.players or {} -- [player id] = { saved = { ids }, due = second | nil, holdUntil = second, joins = { [id] = join } }

local function now()
    return GetSystemTime and GetSystemTime() or os.time()
end

local function say(player, text)
    local channel = xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3 or nil
    player:printToPlayer(string.format('[Party] %s', text), channel)
end

-- the player who holds this character as a squadmate (xi.v2.member, the one door), or nil
local function heldBy(id)
    local v2 = rawget(xi, 'v2')
    local member = type(v2) == 'table' and v2.member or nil
    if type(member) ~= 'table' or type(member.heldBy) ~= 'function' then
        return nil
    end

    return member.heldBy(id)
end

-- the real player this bot plays with when that is another one (alliance.lua, else the real player leading its party)
local function playsWith(player, bot)
    local alliance = rawget(xi, 'alliance')
    if type(alliance) == 'table' and type(alliance.playsWith) == 'function' then
        local with = alliance.playsWith(player, bot)
        if with ~= nil then
            return with
        end
    end

    local lead = bot:getPartyLeader()
    if
        lead ~= nil and
        lead:getID() ~= player:getID() and
        not BotIsBot(lead:getID()) and
        lead:getObjType() == xi.objType.PC
    then
        return lead:getName()
    end

    return nil
end

-- inside a battlefield (a bot is never taken out of one)
local function inField(bot)
    local ok, field = pcall(bot.getBattlefield, bot)
    return ok and field ~= nil
end

local function inParty(player, id)
    for _, member in pairs(player:getParty() or {}) do
        if member:getID() == id then
            return true
        end
    end

    return false
end

-- (alliances on) alliance_form.lua's table, or nil
local function form()
    local alliance = rawget(xi, 'alliance')
    local f = type(alliance) == 'table' and rawget(alliance, 'form') or nil
    return type(f) == 'table' and f or nil
end

-- the saved list, from the char vars
K.read = function(player)
    local ids = {}
    for n = 1, K.MAX do
        local id = player:getCharVar(string.format(K.VAR, n))
        if id ~= 0 then
            ids[#ids + 1] = id
        end
    end

    return ids
end

-- the list into the char vars: only the places that changed are written
K.write = function(player, ids)
    for n = 1, K.MAX do
        local var = string.format(K.VAR, n)
        local id = ids[n] or 0
        if player:getCharVar(var) ~= id then
            player:setCharVar(var, id)
        end
    end
end

-- the bot players of the player's own party now, in party order
K.current = function(player)
    local pid, ids = player:getID(), {}
    local lead = player:getPartyLeader()
    if lead ~= nil and lead:getID() ~= pid and not BotIsBot(lead:getID()) then
        return ids -- (another real player's party: its bots are that player's)
    end

    for _, member in pairs(player:getParty() or {}) do
        local id = member:getID()
        if
            #ids < K.MAX and
            id ~= pid and
            member:getObjType() == xi.objType.PC and
            BotIsBot(id) and
            heldBy(id) == nil and
            playsWith(player, member) == nil
        then
            ids[#ids + 1] = id
        end
    end

    return ids
end

-- (alliances off, or a server without alliance_form.lua) the steps of alliance_form.lua summon for a bot: from another
-- area beside the player, resting: logs in beside him. -> ok, why
local function bringPlain(player, id, row)
    local bot = row.online and GetPlayerByID(id) or nil
    local okO, own = pcall(player.getBattlefield, player)
    local okB, field = false, nil
    if bot ~= nil then
        okB, field = pcall(bot.getBattlefield, bot)
    end

    if okB and field ~= nil then
        return false, string.format('%s is inside a battlefield and cannot leave it now.', row.name)
    elseif okO and own ~= nil then
        return false, string.format('You are inside a battlefield: %s can come in only through its entrance.', row.name)
    end

    local pos, zone = player:getPos(), player:getZoneID()
    if bot == nil then
        local x, y, z = xi.v2.pace.beside(id, player)
        BotPlace(id, zone, x, y, z, pos.rot or 0)
        local ok, why = BotLogin(id)
        if not ok then
            return false, string.format('%s could not log in: %s.', row.name, tostring(why))
        end
    elseif bot:getZoneID() ~= zone and not bot:isDead() then
        local x, y, z = xi.v2.pace.beside(bot, player)
        bot:setPos(x, y, z, pos.rot, zone)
    end

    return true
end

-- (2026-12-19, the owner's rule: a relog never charges a call/death timer, and never cancels one that runs) is this bot on
-- its way: its trip ([Bot]BackAt: an invite in the field from another area, its Home Point after a fall, the Hardcore floor
-- included) lies ahead, or is due and waits out a fight (call_timer.lua T.left, when that file is there: the travel-time
-- decisions of 2026-12-19). Such a bot is not put beside the player at a log in: it logs in where it was, or stays where it
-- is, joins his party, and the zone follow brings it when its trip is over (bots.lua backReady). A call stamp alone is no
-- trip. Also asked by alliance_form.lua summon for a member brought back (who.untimed)
K.waitRunning = function(player, id)
    local bot = GetPlayerByID(id)
    local at = 0
    if bot ~= nil then
        at = tonumber(bot:getCharVar(K.BACK_VAR)) or 0
    elseif type(GetCharVar) == 'function' then
        local ok, v = pcall(GetCharVar, id, K.BACK_VAR)
        at = ok and tonumber(v) or 0
    end

    if at > os.time() then
        return true
    end

    local T = rawget(xi, 'callTimer')
    if at <= 0 or type(T) ~= 'table' or type(T.left) ~= 'function' then
        return false
    end

    local ok, _, why = pcall(T.left, player, id)
    return ok and why == 'fight'
end

-- the saved bots back beside the player, untimed. -> how many come
K.restore = function(player, p, t)
    local pid, f = player:getID(), form()
    local room = K.PARTY_MAX - #player:getPartyWithTrusts()
    local kept, back, could, onWay = {}, {}, {}, {}
    for _, id in ipairs(p.saved) do
        local row = BotIsBot(id) and BotList()[id] or nil
        local bot = row ~= nil and row.online and GetPlayerByID(id) or nil
        local with = bot ~= nil and playsWith(player, bot) or nil
        if row == nil or heldBy(id) ~= nil then
            -- (no bot player any more: retired or deleted; or a squadmate now, which comes back by itself)
        elseif (f ~= nil and f.wantedBy[id] == pid) or (bot ~= nil and inParty(player, id)) then
            kept[#kept + 1] = id -- (with him already, or the alliance's run brings it to its place)
        elseif with ~= nil then
            could[#could + 1] = string.format('%s is playing with %s.', row.name, with)
        elseif room <= 0 then
            could[#could + 1] = string.format('No room in your party for %s.', row.name)
        else
            local ok, why = false, nil
            local waits = K.waitRunning(player, id)
            if waits and bot ~= nil and inField(bot) then
                why = string.format('%s is inside a battlefield and cannot leave it now.', row.name)
            elseif waits and row.online then
                ok = true -- (it stays where it is: its wait goes on)
            elseif waits then
                ok, why = BotLogin(id) -- (where it was, not beside him)
                why = not ok and string.format('%s could not log in: %s.', row.name, tostring(why)) or nil
            elseif f ~= nil and type(f.summon) == 'function' then
                ok, why = f.summon(player, { id = id, kind = 'bot', show = row.name, untimed = true })
            else
                ok, why = bringPlain(player, id, row)
            end

            if ok then
                room = room - 1
                kept[#kept + 1] = id
                if waits then
                    onWay[#onWay + 1] = row.name
                else
                    back[#back + 1] = row.name
                end
                p.joins[id] = { untilAt = t + K.JOIN_FOR }
            else
                could[#could + 1] = tostring(why or string.format('%s cannot come now.', row.name))
            end
        end
    end

    p.saved = kept
    K.write(player, kept)
    if #back > 0 then
        say(player, string.format('Back with you from your last session: %s.', table.concat(back, ', ')))
    end

    if #onWay > 0 then
        say(player, string.format('Back in your party from your last session, still on the way to you: %s.', table.concat(onWay, ', ')))
    end

    for _, line in ipairs(could) do
        say(player, string.format('Not back from your last session: %s', line))
    end

    return #back
end

-- the bots brought back join the party: out of another party first, then the join
local function joins(player, p, t)
    local pid = player:getID()
    for id, j in pairs(p.joins) do
        local bot = GetPlayerByID(id)
        if t > j.untilAt then
            p.joins[id] = nil -- (it never made it: the next read of the party drops it)
        elseif bot ~= nil and inParty(player, id) then
            p.joins[id] = nil
        elseif bot ~= nil and inField(bot) then
            -- (inside a battlefield by now: not taken out of it; the next read of the party drops it)
        elseif bot ~= nil then
            local lead = bot:getPartyLeader()
            if lead ~= nil and lead:getID() ~= pid then
                if t >= (j.leftAt or 0) + K.LEAVE_WAIT + 1 then
                    j.leftAt = t
                    BotLeaveParty(id)
                end
            elseif t >= (j.leftAt or 0) + K.LEAVE_WAIT and xi.bots.joinBack(id, player) then
                p.joins[id] = nil
            elseif lead == nil and t >= (j.leftAt or 0) + K.LEAVE_WAIT + 1 then
                -- (final soak) the join failed and nobody leads its party: his own old party, which a short relog leaves
                -- behind with its bots in it. Out of it first (no party at all: nothing happens). (review) Only when no
                -- real player is in that party: while he zones, his own party has no leader for a moment too
                local withPlayer = false
                for _, member in pairs(bot:getParty() or {}) do
                    if member:getObjType() == xi.objType.PC and not BotIsBot(member:getID()) then
                        withPlayer = true
                    end
                end

                if not withPlayer then
                    j.leftAt = t
                    BotLeaveParty(id)
                end
            end
        end
    end
end

-- one player, once a second
K.pass = function(player, t)
    local pid = player:getID()
    local p = K.players[pid]
    if p == nil then
        -- (online before this file ran: a file watcher re-run, a map server that loads it late) no restore, just the list
        p = { saved = K.read(player), holdUntil = t + K.SETTLE_S, joins = {} }
        K.players[pid] = p
    end

    if p.due ~= nil then
        local okM, inMog = pcall(player.isInMogHouse, player)
        local okB, field = pcall(player.getBattlefield, player)
        local f = form()
        if
            t < p.due or
            (okM and inMog == true) or
            (okB and field ~= nil) or
            (f ~= nil and type(f.restorePending) == 'function' and f.restorePending(player))
        then
            return
        end

        p.due = nil
        K.restore(player, p, t)
        p.holdUntil = t + K.AFTER_S
        return
    end

    joins(player, p, t)
    if t < p.holdUntil or player:hasStatusEffect(xi.effect.LEAVEGAME) then
        return
    end

    local ids = K.current(player)
    local same = #ids == #p.saved
    for n = 1, #ids do
        same = same and ids[n] == p.saved[n]
    end

    if not same then
        p.saved = ids
        K.write(player, ids)
    end
end

-- (bots.lua xi.bots.onTick) the real players in the world
K.tick = function(players, t)
    local second = t or now()
    for _, player in ipairs(players or {}) do
        local ok, err = pcall(K.pass, player, second)
        if not ok then
            print(string.format('[bots] party keep: %s', tostring(err)))
        end
    end
end

-- (2026-12-20, the owner's decision) the game's own Remove: taking a bot player or a New squadmate out of his party with the
-- party menu (or /pcmd kick) is the player dismissing it. bots.cpp tells xi.bots.onPartyKick once the game has taken it
-- out (packet 0x071). It stays out: in his plan it is not called any more, as after Send home (alliance_form.lua F.kicked);
-- a New squadmate is dismissed by the player (squad_recruits.lua, why 'player'); a trip it is on ends (call_timer.lua
-- T.dismissed); its brain forgets him (no join again after his next change of area); it leaves the list kept over a log
-- out, and a restore's join still trying ends. Calling or adding it again brings it back, by its travel time. Classic
-- squadmates (Trusts) are no characters and never come here. Co-op: only his own members; another player's squadmate, or
-- a bot that plays with another player, is left as it is (one line says whose it is). -> true when it was taken as dismissed
K.onKick = function(player, id)
    local pid = player:getID()
    if BotIsBot(pid) or not BotIsBot(id) then
        return false
    end

    local owner = heldBy(id)
    local bot = GetPlayerByID(id)
    local row = BotList()[id]
    local name = (row ~= nil and row.name) or (bot ~= nil and bot:getName()) or tostring(id)
    local with = nil
    if owner ~= nil and owner ~= pid then
        local other = GetPlayerByID(owner)
        with = other ~= nil and other:getName() or 'another player'
    elseif owner == nil and bot ~= nil then
        with = playsWith(player, bot)
    end

    if with ~= nil then
        say(player, string.format('%s plays with %s: only they can send it away.', name, with))
        return false
    end
    local f = form()
    if f ~= nil and type(f.kicked) == 'function' then
        local ok, err = pcall(f.kicked, player, id, name)
        if not ok then
            print(string.format('[bots] party keep, removed: %s', tostring(err)))
        end
    end

    -- (a New squadmate kept or discharged, e.off 1, is no recruit to dismiss any more: as a bot player)
    local recruits = rawget(xi, 'recruits')
    local entry = nil
    if owner ~= nil and type(recruits) == 'table' and type(recruits.loadState) == 'function' then
        local okS, st = pcall(recruits.loadState)
        entry = okS and type(st) == 'table' and st[id] or nil
    end

    if entry ~= nil and entry.off ~= 1 and type(recruits.dismiss) == 'function' then
        pcall(recruits.dismiss, player, tostring(id), true, 'player') -- (quiet: the one line below says it)
    else
        local T = rawget(xi, 'callTimer')
        if type(T) == 'table' and type(T.dismissed) == 'function' then
            pcall(T.dismissed, id)
        end

        local cancel = rawget(xi.bots, 'cancelJoin')
        if type(cancel) == 'function' then
            pcall(cancel, id)
        end
    end

    local state = rawget(xi.bots, 'state')
    local st = type(state) == 'function' and state(id) or nil
    if type(st) == 'table' then
        st.withName, st.withLostAt = nil, nil
    end

    -- (the list as kept in memory, or in the char vars when this file ran after his log in)
    local p = K.players[pid]
    local kept = {}
    for _, saved in ipairs(p ~= nil and p.saved or K.read(player)) do
        if saved ~= id then
            kept[#kept + 1] = saved
        end
    end

    K.write(player, kept)
    if p ~= nil then
        p.joins[id] = nil
        p.saved = kept
    end

    say(player, string.format('%s leaves your party; call it again to bring it back.', name))
    return true
end

xi.bots.onPartyKick = function(player, id)
    local ok, err = pcall(K.onKick, player, tonumber(id))
    if not ok then
        print(string.format('[bots] party keep, removed: %s', tostring(err)))
    end
end

-- a real player came into an area. A log in plans the restore; a change of area only waits for the party
K.onGameIn = function(player, zoning)
    if BotIsBot(player:getID()) then
        return
    end

    local pid, t = player:getID(), now()
    local p = K.players[pid] or { joins = {} }
    K.players[pid] = p
    p.saved = p.saved or K.read(player)
    p.holdUntil = t + K.SETTLE_S
    if zoning then
        return
    end

    p.saved, p.joins = K.read(player), {}
    p.due = #p.saved > 0 and t + K.LOGIN_WAIT or nil
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    local ok, err = pcall(K.onGameIn, player, zoning)
    if not ok then
        print(string.format('[bots] party keep at the log in: %s', tostring(err)))
    end

    return result
end)

return m
