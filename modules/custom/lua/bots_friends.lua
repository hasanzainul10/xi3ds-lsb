-----------------------------------
-- XI: Forever Offline: bot players on your friend list (loaded by bots.lua).
--
-- The friend list is the game's own (Social > Friend List). xi_profile keeps it; bots.cpp answers the requests you
-- send to bot players (xi.bots.onFriendRequest, every 10 seconds) and drops you from a bot's list when you remove it;
-- xi_profile shows a bot friend logging in and out like anyone else (PresenceManager::pollBots).
--
-- This file is how a bot feels about you:
--   - a friendship score per player, kept on the bot (char var '[BotF]<your name>'): a point a minute in your party
--     (two while you fight), three when it gets raised with you, one for a chat by tell (at most every 5 minutes);
--   - each bot has its own nature (always the same, from its name): about a third accept anyone, most want to have
--     met you first, a few are picky. A request it is not ready for waits: it tells you so (once a day at most) and
--     accepts by itself once you have partied enough. Being in the same linkshell counts as having met;
--   - a bot that had a good time in your party sends you a real friend request when the party ends (the game's
--     own request; you accept or turn it down as usual), and answers "can I add you?" by sending you one;
--   - the game's mail (bots.cpp writes it in PlayOnline's own format, xi_profile lights up your message icon): it
--     answers the accepted request ("accepted", so your list updates at once), friends leave you a message or two
--     you find when you come back after a few days away, and a message you send a bot gets an answer (by tell when
--     you are on, by mail when you are off);
--   - friends say hi now and then when they log in or you do, cheer your level ups (every 5th level, and from 70),
--     tell you about their own (every 10th), and sometimes offer to come and help while you fight with room in your
--     party ("sure" / "no thanks" by tell answers them);
--   - friends never stop playing (bots_life.lua turnover), and while you are on they log in more, mostly at their
--     own usual hours (each has a play time: evenings, late nights, daytime...).
--
-- !bots friends shows your bot friends, the requests waiting and the bots that know you best.
-----------------------------------
local F = {}
local okBorn, BORN = pcall(require, 'modules/custom/lua/bots_born') -- (2026-12-16) a renamed bot's birth name: what it is made of

local REFRESH_S        = 15                -- seconds between two looks at the friend list (BotFriendList)
local POINT_CAP        = 1000
local NEED             = { 0, 3, 15 }      -- points before it accepts: easygoing, most bots, picky
local NATURE_SHARE     = { 30, 85 }        -- (name hash % 100) below 30: easygoing, below 85: most, else picky
local OFFER_AT         = 25                -- points: it asks you to add it when your party with it ends
local OFFER_AGAIN      = 7 * 86400         -- it asks again at most this often (if you did not add it)
local OFFER_VALID      = 14 * 86400        -- after it asked (or said "send me a request"), a request is accepted
local NOT_YET_AGAIN    = 86400             -- "do I know you?" for a waiting request, at most once a day
local CHAT_POINT_GAP   = 5 * 60
local HELLO_GAP        = 4 * 3600          -- a friend's "just got on" tell, at most this often per bot
local HELLO_CHANCE     = 0.4
local LONG_TIME        = 3 * 86400         -- "long time no see" after this long without a hello
local GREET_GAP        = 2 * 3600          -- your log in: one friend online may say hi, at most this often
local GREET_CHANCE     = 0.5
local CHEER_CHANCE     = 0.5
local MILESTONE_CHANCE = 0.5
local HELP_CHECK_S     = 60
local HELP_CHANCE      = 0.25
local HELP_GAP         = 45 * 60           -- the same friend offers to help at most this often
local HELP_PLAYER_GAP  = 20 * 60           -- any friend offering you help, at most this often
local HELP_LEVELS      = 4                 -- a friend offers help within this many levels of you
local HELP_WAIT        = 180               -- seconds the offer stands
local UNASKED_GAP      = 90                -- seconds between two unasked friend tells to the same player
local SENT_TELL_CHANCE = 0.5               -- after sending you a request, it also says so by tell
local DECLINED_WAIT    = 30 * 86400        -- you turned its request down: it does not ask again for this long
local AWAY_MAIL_AFTER  = 2 * 86400         -- you were away this long: friends may have left you mail
local AWAY_MAIL_MAX    = 2
local AWAY_MAIL_CHANCE = 0.5
local SEEN_EVERY       = 600               -- seconds between two notes of "we were both on" (for "long time no see")
local LOGIN_REST       = 45 * 60           -- a friend logged in by preferLogin rests this long before the next time
local LOGIN_CHANCE     = { 0.5, 0.08 }     -- per login slot, a friend at / outside its usual hours
-- (2026-12-16, the Squads menu's Friends tab: !bots friends panel)
local PANEL_PAGE       = 20                -- friends a page
local KNOW_MAX         = 20                -- "know you well": bots online with points, not friends, at most this many
local WORD_AT          = { { 200, 'best' }, { 25, 'good' }, { 0, 'new' } } -- friendship words from points (OFFER_AT = good)
local NEAR_YALMS       = 50                -- "near you": in your area and this close
local DOING_MAX        = 40
local PANEL_LINE       = 140               -- a whole panel line, prefix included (as the plans lines)
-- usual play hours (local time, end may pass midnight: 27 = 3 am); on weekends they start 3 hours earlier
local HOURS            = { { 18, 24 }, { 20, 27 }, { 9, 17 }, { 6, 13 }, { 12, 22 }, { 15, 23 } }
local JOB_NAMES        = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }

-- what they say: { casual, polite } (the polite one for bots whose dialogue pack personality is polite)
local LINES = {
    accept = {
        { 'accepted your friend request :)', 'I accepted your friend request. Good to have you on my list.' },
        { 'added you back!', 'I have added you back. Feel free to send me a tell.' },
        { 'hey, accepted! hit me up anytime', 'Accepted. Send me a tell whenever you like.' },
        { 'friend request accepted o/', 'Friend request accepted. Nice to meet you properly.' },
        { 'sure, added :)', 'Of course. You are on my list now.' },
    },
    acceptLater = {
        { 'ok you grew on me, accepted your request :)', 'I accepted your friend request. It was good adventuring with you.' },
        { 'accepted! good partying with you', 'Your request is accepted. I enjoyed our party.' },
        { 'finally accepted your request lol, we should do that again', 'I have accepted your request at last. We should party again sometime.' },
    },
    notYet = {
        { 'do I know you? :P party with me sometime and I\'ll accept', 'Hello. I do not think we have met yet. Let us adventure together first.' },
        { 'got your friend request, but we haven\'t even partied yet lol', 'I received your friend request. I would like to party with you first, if you do not mind.' },
        { 'hmm I don\'t really know you yet. maybe after a party? :)', 'I prefer to get to know someone before adding them. Perhaps after a party?' },
    },
    offer = {
        { 'that was fun! add me to your friend list if you want, I\'m on a lot', 'That was a good party. Feel free to add me to your friend list.' },
        { 'good party! send me a friend request, let\'s do that again sometime', 'Thank you for the party. Send me a friend request if you would like to team up again.' },
        { 'ty for the pt :) add me if you want, I\'ll accept', 'Thanks for the party. If you add me, I will accept.' },
    },
    askYes = {
        { 'sure! send me a request, I\'ll accept', 'Of course. Send me a request and I will accept it.' },
        { 'yeah of course, add me :)', 'I would like that. Please add me.' },
    },
    askNotYet = {
        { 'maybe after we party sometime :)', 'Perhaps after we have adventured together.' },
        { 'let\'s party first, then sure!', 'I would like to party with you first.' },
    },
    askAlready = {
        { 'we\'re already friends silly :)', 'We are already friends.' },
        { 'you\'re already on my list :D', 'You are already on my friend list.' },
    },
    hello = {
        { 'hey {name}! just got on', 'Hello, {name}. I just logged in.' },
        { 'o/ on for a bit', 'Good to see you on, {name}. I will be around for a while.' },
        { 'hiya {name}, what are you up to?', 'Hello, {name}. What are you working on today?' },
        { 'back on! need anything?', 'I am back on. Let me know if you need anything.' },
    },
    helloBack = {
        { 'long time no see {name}!', 'It has been a while, {name}. Good to see you.' },
        { 'hey stranger :) been a while', 'Hello, {name}. We have not spoken in some time.' },
    },
    greet = {
        { 'hey {name} o/', 'Hello, {name}.' },
        { 'oh hey {name}!', 'Welcome back, {name}.' },
        { 'yo {name}, good to see you on', 'Good to see you online, {name}.' },
    },
    cheer = {
        { 'grats on {lvl}!!', 'Congratulations on level {lvl}!' },
        { 'gz {name}! {lvl} already', 'Congratulations, {name}. Level {lvl} already.' },
        { 'nice, {lvl}! :D', 'Well done on reaching level {lvl}.' },
    },
    milestone = {
        { 'finally {lvl} on {job}!!', 'I reached level {lvl} on {job} today.' },
        { 'just hit {lvl} {job} :D', 'I just reached level {lvl} as a {job}.' },
    },
    help = {
        { 'hey, want a hand? I\'m free, can come to you', 'Would you like some help? I am free and can come to you.' },
        { 'need help? I\'m not doing anything rn', 'If you need help, I am free at the moment.' },
        { 'want me to join you? just say sure', 'I can join you if you like. Just say so.' },
    },
    sentRequest = {
        { 'sent you a friend request :)', 'I have sent you a friend request.' },
        { 'just sent you a friend request!', 'I sent you a friend request. I hope you do not mind.' },
    },
    askSent = {
        { 'sure! sent you one :)', 'Of course. I have sent you a friend request.' },
        { 'yeah! just sent you a request', 'Gladly. Please check your friend requests.' },
    },
    gift = {
        { 'whoa thank you!! :D', 'Thank you very much, that is very kind of you.' },
        { 'omg ty! you didnt have to', 'Thank you. I will put it to good use.' },
        { 'aww thanks {name}, ill use it well', 'Thank you, {name}. I appreciate it.' },
    },
    thanks = {
        { 'yay thanks for adding me :)', 'Thank you for accepting my request.' },
        { 'ty for accepting! :D', 'Thank you. I am glad to be on your list.' },
    },
    mailMilestone = {
        { 'finally hit {lvl} on {job}!! we should party sometime', 'I reached level {lvl} on {job} today. We should adventure together soon.' },
        { 'guess who\'s {lvl} {job} now :D', 'Some news: I am a level {lvl} {job} now.' },
    },
    mailMissed = {
        { 'haven\'t seen you around lately! hope you\'re ok. let\'s party when you\'re back', 'I have not seen you in a while. I hope all is well. Let us party when you return.' },
        { 'hey, been a while! send me a tell when you\'re on', 'It has been some time. Send me a tell when you are back online.' },
        { 'where\'d you go? :P the camps feel empty without you', 'I noticed you have been away. I hope to see you back soon.' },
    },
    mailReply = {
        { 'got your message :) see you around!', 'Thank you for your message. I hope to see you soon.' },
        { 'thanks for the msg! I\'ll be on later', 'Thank you for writing. I will be online again later.' },
    },
    helpNo = {
        { 'ok np! have fun', 'Understood. Good luck.' },
        { 'np, ping me if you need me', 'No problem. Send me a tell if you change your mind.' },
    },
}

local env = {}       -- from bots.lua: state, join (joinAskedParty), dialogue, linkshells, life
local cache = { at = nil, byBot = {}, byName = {}, entry = {} }
local flagged = {}   -- [bot id] = true: its [Bot]Friend was set by us
local lastLogin = {} -- [bot id] = time it last logged in
local lastUnasked = {} -- [player name lower] = time of the last unasked friend tell
local players = {}   -- [player name lower] = { lvl, job, best = {[job] = lvl}, helpCheck, helpAt, greetAt }
local helpOffers = {} -- [bot id] = { to = name, untill = time }
local helpAt = {}    -- [bot id] = time it last offered help
local chatAt = {}    -- [bot id .. '|' .. name lower] = time of the last chat point
local lastPoints = {} -- [bot id .. '|' .. name lower] = its points for you when it was last on (a resting friend's row)
local askOnLogin = {} -- [bot id] = a player name: released while it was away, it sends its friend request at its next log in
-- (2026-12-16, review) kept where a restart does not lose it: the char var ASK_VAR on the bot holds the player's char id;
-- a bot back in the world while that player is not waits here for him (F.tick)
local ASK_VAR = '[BotFAsk]'
local askWaiting = {} -- [bot id] = the player's char id
local pendingJoin = {} -- [bot id] = { player = char id, zone = id }: an Invite's join still to come (F.cancelJoin)

local function now()
    return os.time()
end

local function rnd(a, b)
    return math.random(a, b)
end

local function lower(s)
    return string.lower(s or '')
end

local function hash(s)
    local h = 7
    for i = 1, #s do
        h = (h * 31 + s:byte(i)) % 2147483647
    end

    return h
end

local function isBot(id)
    return BotIsBot ~= nil and BotIsBot(id)
end

local function botOnline(id)
    if BotIsOnline then
        return BotIsOnline(id)
    end

    return GetPlayerByID(id) ~= nil
end

local function playerNamed(name)
    if not GetPlayerByName or not name or name == '' then
        return nil
    end

    local p = GetPlayerByName(name)
    if p and not isBot(p:getID()) then
        return p
    end

    return nil
end

-----------------------------------
-- the friend list as it is (BotFriendList, bots.cpp)
-----------------------------------
local function refresh(force)
    local t = now()
    if not BotFriendList or (not force and cache.at and t - cache.at < REFRESH_S) then
        return cache
    end

    local ok, rows = pcall(BotFriendList)
    if not ok or type(rows) ~= 'table' then
        cache.at = t
        return cache
    end

    local c = { at = t, byBot = {}, byName = {}, entry = {} }
    for _, r in ipairs(rows) do
        if r.name and r.name ~= '' and r.bot then
            c.entry[r.bot .. '|' .. lower(r.name)] = r
            if r.mutual then
                c.byBot[r.bot] = c.byBot[r.bot] or {}
                table.insert(c.byBot[r.bot], r.name)
                c.byName[lower(r.name)] = c.byName[lower(r.name)] or {}
                table.insert(c.byName[lower(r.name)], r.bot)
            end
        end
    end

    cache = c

    -- [Bot]Friend (its AI chat facts, squad chat's "your bot friends online") follows the list
    for id in pairs(c.byBot) do
        local bot = GetPlayerByID(id)
        if bot and bot:getCharVar('[Bot]Friend') ~= 1 then
            bot:setCharVar('[Bot]Friend', 1)
        end

        flagged[id] = true
    end

    for id in pairs(flagged) do
        if not c.byBot[id] then
            local bot = GetPlayerByID(id)
            if bot then
                bot:setCharVar('[Bot]Friend', 0)
                flagged[id] = nil
            end
        end
    end

    return c
end

local function entry(botId, name)
    return refresh().entry[botId .. '|' .. lower(name)]
end

local function mutual(botId, name)
    local e = entry(botId, name)
    return e ~= nil and e.mutual == true
end

-----------------------------------
-- how it feels about you
-----------------------------------
local function points(bot, name)
    return bot:getCharVar('[BotF]' .. name)
end

local function addPoints(bot, name, n)
    local v = math.min(POINT_CAP, points(bot, name) + n)
    bot:setCharVar('[BotF]' .. name, v)
    return v
end

local function nature(bot)
    local h = hash(okBorn and BORN.of(bot) or bot:getName()) % 100
    if h < NATURE_SHARE[1] then
        return 1
    elseif h < NATURE_SHARE[2] then
        return 2
    end

    return 3
end

local function need(bot)
    return NEED[nature(bot)]
end

-- in the same bot linkshell as you (counts as having met)
local function shareLs(bot, name)
    local ls = env.linkshells
    local p = playerNamed(name)
    if not (ls and ls.slotOf and p) then
        return false
    end

    local ok, slot = pcall(ls.slotOf, bot)
    return ok and slot ~= nil and slot > 0 and p:getCharVar('[Bots]LS') == slot
end

-- it asked you to add it, or said "send me a request", lately
local function invited(bot, name)
    local at = bot:getCharVar('[BotFO]' .. name)
    return at > 0 and now() - at <= OFFER_VALID
end

local function ready(bot, name)
    return points(bot, name) >= need(bot) or invited(bot, name) or shareLs(bot, name)
end

-----------------------------------
-- saying it (a tell, after a moment of "typing")
-----------------------------------
local function polite(bot)
    local d = env.dialogue
    if not (d and d.persona) then
        return false
    end

    local ok, p = pcall(d.persona, bot)
    return ok and type(p) == 'table' and p.reg == 'polite'
end

local function line(bot, which, vars)
    local list = LINES[which]
    local l = list[rnd(1, #list)]
    local text = polite(bot) and l[2] or l[1]
    return (text:gsub('{(%a+)}', function(k)
        return vars and vars[k] ~= nil and tostring(vars[k]) or ''
    end))
end

-- unasked: a tell you did not ask for (at most one every UNASKED_GAP to the same player)
local function say(bot, to, which, vars, delay, unasked)
    if unasked then
        local k = lower(to)
        if now() - (lastUnasked[k] or -1e9) < UNASKED_GAP then
            return false
        end

        lastUnasked[k] = now()
    end

    local text = line(bot, which, vars)
    bot:timer((delay or rnd(4, 12)) * 1000, function(b)
        if BotTell and botOnline(b:getID()) then
            BotTell(b:getID(), to, text)
        end
    end)

    return true
end

-----------------------------------
-- your friend request (bots.cpp, every 10 seconds while it waits): true = accept, nil = not yet
-----------------------------------
function F.onRequest(bot, from)
    if not from or from == '' then
        return true -- (nobody to answer: accepted, as before)
    end

    if ready(bot, from) then
        local waited = bot:getCharVar('[BotFR]' .. from) > 0
        bot:setCharVar('[Bot]Friend', 1)
        bot:setCharVar('[BotFR]' .. from, 0)
        flagged[bot:getID()] = true
        cache.at = nil -- (look at the list again on the next tick)
        print(string.format('[bots] %s accepts a friend request from %s (%d points, needs %d)', bot:getName(), from, points(bot, from), need(bot)))
        say(bot, from, waited and 'acceptLater' or 'accept', { name = from }, rnd(4, 15))
        return true
    end

    -- not yet: it says so (once a day at most) and the request waits
    local told = bot:getCharVar('[BotFR]' .. from)
    if now() - told >= NOT_YET_AGAIN then
        bot:setCharVar('[BotFR]' .. from, now())
        print(string.format('[bots] %s is not ready to be friends with %s yet (%d of %d points)', bot:getName(), from, points(bot, from), need(bot)))
        say(bot, from, 'notYet', { name = from }, rnd(6, 20))
    end

    return nil
end

-----------------------------------
-- once a second per bot (bots.lua think): time with you, being raised, its own level ups
-----------------------------------
local function maybeOffer(bot, name)
    if points(bot, name) < OFFER_AT or entry(bot:getID(), name) ~= nil or not playerNamed(name) then
        return -- (not enough yet, already on your list either way, or you are gone)
    end

    local at = bot:getCharVar('[BotFO]' .. name)
    if at > 0 and now() - at < OFFER_AGAIN then
        return
    end

    bot:setCharVar('[BotFO]' .. name, now())
    if not BotFriendRequest then
        if say(bot, name, 'offer', { name = name }, rnd(8, 25), true) then
            print(string.format('[bots] %s asks %s to add it as a friend (%d points)', bot:getName(), name, points(bot, name)))
        end

        return
    end

    -- a real friend request a little after the party (the game shows it like any other), sometimes with a tell
    bot:timer(rnd(8, 25) * 1000, function(b)
        if not botOnline(b:getID()) or not playerNamed(name) then
            return
        end

        local ok, why = BotFriendRequest(b:getID(), name)
        if ok then
            print(string.format('[bots] %s sends %s a friend request (%d points)', b:getName(), name, points(b, name)))
            if math.random() < SENT_TELL_CHANCE then
                say(b, name, 'sentRequest', { name = name }, rnd(4, 10), true)
            end
        elseif why ~= 'listed' and why ~= 'blocked' and why ~= 'asked' then
            say(b, name, 'offer', { name = name }, rnd(4, 10), true) -- (could not send one: it asks by tell)
        end
    end)
end

local function milestone(bot, lvl)
    local names = refresh().byBot[bot:getID()]
    for _, name in ipairs(names or {}) do
        local p = playerNamed(name)
        local together = false
        for _, m in pairs(p and bot:getParty() or {}) do
            if m:getID() == p:getID() then
                together = true
            end
        end

        local vars = { name = name, lvl = lvl, job = JOB_NAMES[bot:getMainJob()] or '' }
        if p and not together and math.random() < MILESTONE_CHANCE then
            say(bot, name, 'milestone', vars, rnd(5, 20), true)
        elseif not p and BotSendMessage and math.random() < MILESTONE_CHANCE then
            BotSendMessage(bot:getID(), name, line(bot, 'mailMilestone', vars)) -- (you are off: a message you find later)
        end
    end
end

function F.notice(bot, st)
    if type(st) ~= 'table' then
        return
    end

    local t = now()
    local f = st.friendship or {}
    st.friendship = f

    -- the real players in its party (here: in its area, where the points are earned)
    local members, here = {}, {}
    if bot:getPartySize() > 1 then
        for _, m in pairs(bot:getParty() or {}) do
            if m:getObjType() == xi.objType.PC and not isBot(m:getID()) then
                members[m:getName()] = true
                if m:getZoneID() == bot:getZoneID() then
                    here[#here + 1] = m:getName()
                end
            end
        end
    end

    -- raised with you
    if bot:isDead() then
        f.dead = true
    elseif f.dead then
        f.dead = nil
        for _, name in ipairs(here) do
            addPoints(bot, name, 3)
        end
    end

    if next(members) then
        f.since = f.since or t
        f.fought = f.fought or bot:isEngaged()
        if t - f.since >= 60 then
            for _, name in ipairs(here) do
                addPoints(bot, name, f.fought and 2 or 1)
            end

            f.since, f.fought = t, false
        end

        -- someone left the party: it may ask them to add it
        for name in pairs(f.members or {}) do
            if not members[name] then
                maybeOffer(bot, name)
            end
        end

        f.members = members
    else
        -- the party with you is over: a bot that had a good time may ask you to add it
        for name in pairs(f.members or {}) do
            maybeOffer(bot, name)
        end

        f.members, f.since, f.fought = nil, nil, false
    end

    -- its own milestones: its friends hear about them
    local lvl, job = bot:getMainLvl(), bot:getMainJob()
    if f.lvl and f.job == job and lvl == f.lvl + 1 and (lvl % 10 == 0 or lvl == 75) then
        milestone(bot, lvl)
    end

    f.lvl, f.job = lvl, job
end

-----------------------------------
-- tells to it: chatting counts a little, "can I add you?", and its offer to come and help
-----------------------------------
local function has(text, word)
    return text:find('%f[%w]' .. word .. '%f[%W]') ~= nil
end

local function yes(text)
    for _, w in ipairs({ 'y', 'yes', 'yea', 'yeah', 'yep', 'sure', 'ok', 'okay', 'k', 'please', 'pls', 'plz', 'come', 'ty', 'thanks' }) do
        if has(text, w) then
            return true
        end
    end

    return false
end

local function no(text)
    for _, w in ipairs({ 'no', 'nah', 'nope', 'later', 'busy', 'im good', "i'm good", 'all good', 'im fine', "i'm fine" }) do
        if has(text, w) then
            return true
        end
    end

    return false
end

local function asksFriend(text)
    if has(text, 'add me') or has(text, 'add you') or has(text, 'add u') or has(text, 'fl') then
        return true
    end

    if text:find('friend', 1, true) then
        return text:find('?', 1, true) ~= nil or has(text, 'be') or has(text, 'wanna') or has(text, 'want') or has(text, 'can')
            or text:find('request', 1, true) ~= nil
    end

    return false
end

-- "can I add you?" by tell, and !bots befriend (the Friends tab's Add friend / Send request): the same answer. Ready, it
-- sends you a real game friend request (you accept it in the game's Friend List); else it says why by tell
local function askFriend(bot, from)
    local id = bot:getID()
    if mutual(id, from) then
        say(bot, from, 'askAlready', { name = from }, rnd(3, 8))
    elseif ready(bot, from) or nature(bot) == 1 then
        bot:setCharVar('[BotFO]' .. from, now()) -- (your request is accepted at once)
        local ok, why = false, nil
        if BotFriendRequest and playerNamed(from) then
            ok, why = BotFriendRequest(id, from)
        end

        if why == 'asked' then
            return -- (you already sent one: bots.cpp accepts it on its next look, with a word)
        end

        say(bot, from, (ok or why == 'listed') and 'askSent' or 'askYes', { name = from }, rnd(3, 8))
    else
        say(bot, from, 'askNotYet', { name = from }, rnd(3, 8))
    end
end

function F.onTell(bot, from, text)
    if not from or from == '' then
        return false
    end

    local t = now()
    local id = bot:getID()
    local lowered = lower(text)

    local k = id .. '|' .. lower(from)
    if t - (chatAt[k] or -1e9) >= CHAT_POINT_GAP then
        chatAt[k] = t
        addPoints(bot, from, 1)
    end

    -- its offer to come and help
    local offer = helpOffers[id]
    if offer and lower(offer.to) == lower(from) then
        if t > offer.untill then
            helpOffers[id] = nil
        elseif no(lowered) then
            helpOffers[id] = nil
            say(bot, from, 'helpNo', { name = from }, rnd(3, 8))
            return true
        elseif yes(lowered) then
            helpOffers[id] = nil
            if env.join then
                local ok, handled = pcall(env.join, bot, from)
                if ok and handled then
                    return true
                end
            end

            return false
        end
    end

    -- "can I add you?" / "wanna be friends?"
    if asksFriend(lowered) then
        askFriend(bot, from)
        return true
    end

    return false
end

-----------------------------------
-- logging in: a friend says hi (now and then); you log in: a friend online may say hi
-----------------------------------
function F.onLogin(bot)
    local id = bot:getID()
    lastLogin[id] = now()
    local askFor = bot:getCharVar(ASK_VAR)
    if askOnLogin[id] ~= nil or askFor ~= 0 then
        local player = askFor ~= 0 and GetPlayerByID(askFor) or nil
        local name = askOnLogin[id] or (player ~= nil and player:getName() or nil)
        askOnLogin[id] = nil
        if name ~= nil then
            bot:setCharVar(ASK_VAR, 0)
            F.askToBeFriends(id, name)
        else
            askWaiting[id] = askFor -- (its player is away: when both are in the world, F.tick)
        end
    end

    local c = refresh()

    -- [Bot]Friend follows the list (it may have been removed while it was away)
    if c.byBot[id] then
        bot:setCharVar('[Bot]Friend', 1)
        flagged[id] = true
    elseif bot:getCharVar('[Bot]Friend') == 1 and BotFriendList then
        bot:setCharVar('[Bot]Friend', 0)
    end

    local names = c.byBot[id]
    if not names or math.random() >= HELLO_CHANCE or now() - bot:getCharVar('[BotFH]') < HELLO_GAP then
        return
    end

    local online = {}
    for _, name in ipairs(names) do
        if playerNamed(name) then
            online[#online + 1] = name
        end
    end

    if #online == 0 then
        return
    end

    local name = online[rnd(1, #online)]
    local seen = bot:getCharVar('[BotFS]' .. name)
    local which = seen > 0 and now() - seen > LONG_TIME and 'helloBack' or 'hello'
    if say(bot, name, which, { name = name }, rnd(20, 60), true) then
        bot:setCharVar('[BotFH]', now())
        bot:setCharVar('[BotFS]' .. name, now())
    end
end

-- back after days away: a friend or two left you a message (the game's mail: you see it come in, as in the era)
local function awayMail(player, ids)
    local name = player:getName()
    local seen = player:getCharVar('[BotF]Seen')
    player:setCharVar('[BotF]Seen', now())
    if not BotSendMessage or seen <= 0 or now() - seen < AWAY_MAIL_AFTER then
        return
    end

    local list = {}
    for _, id in ipairs(ids) do
        list[#list + 1] = id
    end

    for i = #list, 2, -1 do
        local j = rnd(1, i)
        list[i], list[j] = list[j], list[i]
    end

    local sent = 0
    for _, id in ipairs(list) do
        if sent >= AWAY_MAIL_MAX then
            break
        end

        if math.random() < AWAY_MAIL_CHANCE then
            local bot = GetPlayerByID(id) -- (nil when it is off: the casual voice then)
            local which = LINES.mailMissed[rnd(1, #LINES.mailMissed)]
            local text = (bot and polite(bot)) and which[2] or which[1]
            if BotSendMessage(id, name, text) then
                sent = sent + 1
            end
        end
    end

    if sent > 0 then
        print(string.format('[bots] %d bot friend(s) left %s a message (away %d days)', sent, name, math.floor((now() - seen) / 86400)))
    end
end

function F.onPlayerLogin(player)
    local name = player:getName()
    local mem = players[lower(name)] or {}
    players[lower(name)] = mem
    local ids = refresh(true).byName[lower(name)] or {}
    awayMail(player, ids)
    if now() - (mem.greetAt or -1e9) < GREET_GAP or math.random() >= GREET_CHANCE then
        return
    end

    local on = {}
    for _, id in ipairs(ids) do
        local bot = botOnline(id) and GetPlayerByID(id) or nil
        if bot then
            on[#on + 1] = bot
        end
    end

    if #on == 0 then
        return
    end

    local bot = on[rnd(1, #on)]
    if say(bot, name, 'greet', { name = name }, rnd(20, 90), true) then
        mem.greetAt = now()
        bot:setCharVar('[BotFS]' .. name, now())
    end
end

-----------------------------------
-- the friend list's answers and mail (bots.cpp reads a bot's mailbox while it is on)
-----------------------------------
-- your answer to its friend request
function F.onReply(bot, from, accepted)
    if not from or from == '' then
        return
    end

    cache.at = nil
    if accepted then
        bot:setCharVar('[Bot]Friend', 1)
        flagged[bot:getID()] = true
        if playerNamed(from) and math.random() < 0.7 then
            say(bot, from, 'thanks', { name = from }, rnd(4, 15))
        end
    else
        bot:setCharVar('[BotFO]' .. from, now() + DECLINED_WAIT - OFFER_AGAIN) -- (no new request for a month)
    end
end

-- a message you sent it while you are off now (bots.lua answers one from a player who is on by tell)
function F.onMessage(bot, from, text)
    if not from or from == '' then
        return
    end

    local k = bot:getID() .. '|' .. lower(from)
    if now() - (chatAt[k] or -1e9) >= CHAT_POINT_GAP then
        chatAt[k] = now()
        addPoints(bot, from, 1)
    end

    if not BotSendMessage or not mutual(bot:getID(), from) then
        return
    end

    bot:timer(rnd(30, 120) * 1000, function(b)
        BotSendMessage(b:getID(), from, line(b, 'mailReply', { name = from }))
    end)
end

-----------------------------------
-- once a second (bots.lua onTick) with the real players on: cheers, offers to help
-----------------------------------
local function friendBotsOf(player)
    local out = {}
    for _, id in ipairs(refresh().byName[lower(player:getName())] or {}) do
        local bot = botOnline(id) and GetPlayerByID(id) or nil
        if bot then
            out[#out + 1] = bot
        end
    end

    return out
end

local function inParty(bot, player)
    for _, m in pairs(player:getParty() or {}) do
        if m:getID() == bot:getID() then
            return true
        end
    end

    return false
end

local function cheer(player, lvl)
    local name = player:getName()
    local max = lvl % 10 == 0 and 2 or 1
    local list = friendBotsOf(player)
    local done = 0
    for i = #list, 2, -1 do
        local j = rnd(1, i)
        list[i], list[j] = list[j], list[i]
    end

    for _, bot in ipairs(list) do
        if done >= max then
            break
        end

        if not inParty(bot, player) and math.random() < CHEER_CHANCE then
            local delay = rnd(5, 30) + done * rnd(5, 15)
            local text = line(bot, 'cheer', { name = name, lvl = lvl })
            bot:timer(delay * 1000, function(b)
                if BotTell and botOnline(b:getID()) then
                    BotTell(b:getID(), name, text)
                end
            end)
            done = done + 1
        end
    end

    if done > 0 then
        lastUnasked[lower(name)] = now()
    end
end

local function busy(bot)
    local st = env.state and env.state[bot:getID()] or {}
    return st.bf ~= nil or st.quest ~= nil or st.task ~= nil
end

local function roomIn(player)
    local ok, n = pcall(function()
        return #player:getPartyWithTrusts()
    end)
    return not ok or type(n) ~= 'number' or n < 6
end

local function offerHelp(player, mem)
    local t = now()
    if t - (mem.helpAt or -1e9) < HELP_PLAYER_GAP or not player:isAlive() or not player:isEngaged() or not roomIn(player) then
        return
    end

    if math.random() >= HELP_CHANCE then
        return
    end

    local plvl = player:getMainLvl()
    local options = {}
    for _, bot in ipairs(friendBotsOf(player)) do
        if bot:isAlive() and bot:getPartySize() <= 1 and not busy(bot) and math.abs(bot:getMainLvl() - plvl) <= HELP_LEVELS
            and t - (helpAt[bot:getID()] or -1e9) >= HELP_GAP then
            options[#options + 1] = bot
        end
    end

    if #options == 0 then
        return
    end

    local bot = options[rnd(1, #options)]
    local name = player:getName()
    if say(bot, name, 'help', { name = name }, rnd(4, 12), true) then
        mem.helpAt = t
        helpAt[bot:getID()] = t
        helpOffers[bot:getID()] = { to = name, untill = t + HELP_WAIT }
        print(string.format('[bots] %s offers to come and help %s', bot:getName(), name))
    end
end

function F.tick(list)
    refresh()
    -- (2026-12-16, review) a friend request kept over a restart, once the bot and its player are both in the world
    for botId, pid in pairs(askWaiting) do
        local bot = botOnline(botId) and GetPlayerByID(botId) or nil
        local player = GetPlayerByID(pid)
        if bot == nil then
            askWaiting[botId] = nil
        elseif player ~= nil then
            askWaiting[botId] = nil
            bot:setCharVar(ASK_VAR, 0)
            F.askToBeFriends(botId, player:getName())
        end
    end

    local t = now()
    for _, p in ipairs(list or {}) do
        local k = lower(p:getName())
        local mem = players[k] or { best = {} }
        mem.best = mem.best or {}
        players[k] = mem

        -- a real level up (not a job change, not the end of a level sync): friends may cheer
        local lvl, job = p:getMainLvl(), p:getMainJob()
        if mem.job == job and mem.lvl and lvl == mem.lvl + 1 and lvl > (mem.best[job] or 0)
            and (lvl % 5 == 0 or lvl >= 70) then
            cheer(p, lvl)
        end

        mem.lvl, mem.job = lvl, job
        mem.best[job] = math.max(mem.best[job] or 0, lvl)

        if t >= (mem.helpCheck or 0) then
            mem.helpCheck = t + HELP_CHECK_S
            offerHelp(p, mem)
        end

        -- every 10 minutes: you were on (for the mail after days away), and with which friends (for "long time no see")
        if t >= (mem.seenAt or 0) then
            mem.seenAt = t + SEEN_EVERY
            p:setCharVar('[BotF]Seen', t)
            for _, bot in ipairs(friendBotsOf(p)) do
                bot:setCharVar('[BotFS]' .. p:getName(), t)
            end
        end
    end
end

-----------------------------------
-- bots_life.lua: friends never stop playing, and log in more while you are on, at their usual hours
-----------------------------------
-- (2026-12-16, squad_recruits.lua: a friend that gives its name to a squad mate's character) the real players this bot is
-- friends with (their names, read fresh), and the bots a player is friends with (ids)
function F.friendsOf(id)
    return refresh(true).byBot[id] or {}
end

function F.botsOf(name)
    return refresh().byName[lower(tostring(name))] or {}
end

function F.isFriendBot(id)
    return refresh().byBot[id] ~= nil
end

local function usualHours(id, hour, weekend)
    local w = HOURS[id % #HOURS + 1]
    local from, to = w[1] - (weekend and 3 or 0), w[2]
    return (hour >= from and hour < to) or (hour + 24 >= from and hour + 24 < to)
end

function F.pickLogin(offline)
    local c = refresh()
    if not next(c.byBot) then
        return nil
    end

    local t = now()
    local hour = tonumber(os.date('%H')) or 12
    local wday = tonumber(os.date('%w')) or 1
    local weekend = wday == 0 or wday == 6
    local eligible = {}
    for _, id in ipairs(offline or {}) do
        local names = c.byBot[id]
        if names and t - (lastLogin[id] or -1e9) >= LOGIN_REST then
            local someoneOn = false
            for _, name in ipairs(names) do
                someoneOn = someoneOn or playerNamed(name) ~= nil
            end

            local chance = usualHours(id, hour, weekend) and LOGIN_CHANCE[1] or LOGIN_CHANCE[2]
            if someoneOn and math.random() < chance then
                eligible[#eligible + 1] = id
            end
        end
    end

    if #eligible == 0 then
        return nil
    end

    local id = eligible[rnd(1, #eligible)]
    lastLogin[id] = t
    return id
end

-----------------------------------
-- !bots friends
-----------------------------------
function F.report(player)
    local c = refresh(true)
    local name = player:getName()
    local key = lower(name)
    local out = {}

    local list = BotList and BotList() or {}
    local friends, waiting = {}, {}
    for _, e in pairs(c.entry) do
        if lower(e.name) == key then
            local bot = GetPlayerByID(e.bot)
            local row = list[e.bot]
            local label = (row and row.name) or (bot and bot:getName()) or tostring(e.bot)
            if e.mutual then
                if bot and botOnline(e.bot) then
                    label = string.format('%s (on, %s%d)', label, JOB_NAMES[bot:getMainJob()] or '', bot:getMainLvl())
                else
                    label = label .. ' (off)'
                end

                friends[#friends + 1] = label
            elseif e.asked then
                if bot then
                    label = string.format('%s %d/%d', label, points(bot, name), need(bot))
                end

                waiting[#waiting + 1] = label
            end
        end
    end

    table.sort(friends)
    table.sort(waiting)
    out[#out + 1] = 'Bot friends: ' .. (#friends > 0 and table.concat(friends, ', ') or 'none yet (Social > Friend List > Add, while the bot is on)')
    if #waiting > 0 then
        out[#out + 1] = 'Requests waiting (points / needed, a point a minute partying): ' .. table.concat(waiting, ', ')
    end

    local known = {}
    for id, r in pairs(list) do
        if r.online then
            local bot = GetPlayerByID(id)
            local p = bot and points(bot, name) or 0
            if p > 0 and not mutual(id, name) then
                known[#known + 1] = { n = r.name or bot:getName(), p = p }
            end
        end
    end

    table.sort(known, function(a, b) return a.p > b.p end)
    if #known > 0 then
        local parts = {}
        for i = 1, math.min(6, #known) do
            parts[#parts + 1] = string.format('%s %d', known[i].n, known[i].p)
        end

        out[#out + 1] = 'Bots online who know you (points): ' .. table.concat(parts, ', ')
    end

    return out
end

-----------------------------------
-- (2026-12-16) the Squads menu's Friends tab, with the switch "Alliances and plans" on (bots.lua asks: plansOn)
-----------------------------------
-- the friendship word for its points: new, good, close
function F.word(p)
    for _, w in ipairs(WORD_AT) do
        if p >= w[1] then
            return w[2]
        end
    end

    return WORD_AT[#WORD_AT][2]
end

function F.isFriend(botId, name)
    return mutual(botId, name)
end

-- (2026-12-19, bots_given_ls.lua: whether it takes your linkpearl) how well it knows you: its points with you, whether you
-- are on each other's friend lists (or in the same bot linkshell), its nature (1 easygoing, 2 most, 3 picky) and the
-- points that nature wants before it calls you someone it has met
function F.standing(bot, name)
    return {
        points = points(bot, name),
        friend = mutual(bot:getID(), name) or shareLs(bot, name),
        nature = nature(bot),
        need   = need(bot),
    }
end

-- the player it plays with when that is another real player (co-op: alliance.lua, or a party led by that player)
local function playsWith(player, bot)
    local alliance = rawget(xi, 'alliance')
    if type(alliance) == 'table' and type(alliance.playsWith) == 'function' then
        return alliance.playsWith(player, bot)
    end

    local lead = bot:getPartyLeader()
    if
        lead ~= nil and
        lead:getID() ~= player:getID() and
        not isBot(lead:getID()) and
        lead:getObjType() == xi.objType.PC
    then
        return lead:getName()
    end

    return nil
end

-- in the player's party, or another party of the player's alliance
local function withPlayer(bot, player)
    local ok, members = pcall(function()
        return player:getAlliance() or player:getParty()
    end)

    for _, m in pairs((ok and type(members) == 'table') and members or {}) do
        if m:getID() == bot:getID() then
            return true
        end
    end

    return false
end

local function cut(text, n)
    text = string.gsub(tostring(text or ''), '|', '/')
    return string.sub(text, 1, n)
end

-- what a friend is doing now, in a few plain words, from what it really does (its brain's state, bots.lua, as
-- !bots where reads it; its party; where it is). -> code, text, state
--   code: alone party shop quest craft hunt town you coop bf rest; state: on, rest (not in the world), bf (in a
--   battlefield: it cannot leave), coop (with another player)
local function doingOf(player, id, bot)
    if bot == nil then
        return 'rest', 'resting', 'rest'
    end

    local okB, field = pcall(bot.getBattlefield, bot)
    if okB and field ~= nil then
        return 'bf', 'in a battlefield', 'bf'
    end

    local with = playsWith(player, bot)
    if with ~= nil then
        return 'coop', cut(string.format('with %s', with), DOING_MAX), 'coop'
    end

    if withPlayer(bot, player) then
        return 'you', 'with you', 'on'
    end

    local st = env.state and env.state[id] or {}
    local task = type(st.task) == 'table' and st.task.kind or nil
    local life = type(st.life) == 'table' and st.life.kind or nil
    local okS, size = pcall(bot.getPartySize, bot)
    size = okS and tonumber(size) or 1
    local code, text = 'alone', 'alone'
    if task == 'market' or (life == 'ah' and st.life.phase == 'there') then
        code, text = 'shop', 'at the auction house'
    elseif task == 'craft' or task == 'gather' or task == 'fish' then
        code, text = 'craft', ({ craft = 'crafting', gather = 'gathering', fish = 'fishing' })[task]
    elseif task == 'turnin' then
        code, text = 'quest', 'turning in quest items'
    elseif st.bf ~= nil then
        code, text = 'bf', 'getting ready for a battlefield'
    elseif type(st.quest) == 'table' then
        code, text = 'quest', st.quest.kind == 'mission' and 'on a mission' or 'on a quest'
    elseif size > 1 then
        code, text = 'party', string.format('in a party of %d', size)
    elseif st.hunt ~= nil then
        code, text = 'hunt', 'hunting alone'
    elseif st.seek ~= nil then
        code, text = 'alone', 'looking for a party'
    elseif st.life ~= nil then
        code, text = 'town', life == 'rest' and 'taking a break in town' or 'in town'
    end

    local okZ, near = pcall(function()
        return bot:getZoneID() == player:getZoneID() and bot:checkDistance(player) <= NEAR_YALMS
    end)

    if okZ and near then
        text = string.format('%s, near you', text)
    end

    return code, cut(text, DOING_MAX), 'on'
end

-- main / sub with levels: { main, lvl, sub, slvl } of a friend on (its character) or resting (the database)
local function jobsOf(id, bot)
    if bot ~= nil then
        local sub = bot:getSubJob()
        return JOB_NAMES[bot:getMainJob()] or '-', bot:getMainLvl(), JOB_NAMES[sub] or '-', (sub ~= 0) and bot:getSubLvl() or 0
    end

    local ok, c = false, nil
    if type(SquadBodyCharacter) == 'function' then
        ok, c = pcall(SquadBodyCharacter, id)
    end

    if not ok or type(c) ~= 'table' or type(c.jobs) ~= 'table' then
        return '-', 0, '-', 0
    end

    local mj, sj = tonumber(c.mjob) or 0, tonumber(c.sjob) or 0
    local lvl = tonumber(c.jobs[mj] and c.jobs[mj].level) or 0
    local slvl = math.min(tonumber(c.jobs[sj] and c.jobs[sj].level) or 0, math.floor(lvl / 2))
    return JOB_NAMES[mj] or '-', lvl, JOB_NAMES[sj] or '-', (sj ~= 0) and slvl or 0
end

-- a squadmate's character (recruited, or one being settled): the player who holds it, or nil (xi.v2.member, the one door)
local function heldBy(id)
    local v2 = rawget(xi, 'v2')
    local member = type(v2) == 'table' and v2.member or nil
    if type(member) ~= 'table' or type(member.heldBy) ~= 'function' then
        return nil
    end

    return member.heldBy(id)
end

local function panelLine(player, fields)
    player:printToPlayer(string.sub(string.format('squadpanel:%s', table.concat(fields, '|')), 1, PANEL_LINE))
end

-- (2026-12-16, glue) the Friends tab's switches, for the menu to show them: frset|<invites 1/0>|<supplies free | stocked |
-- default>|<loot lot | pass | timer>|<supplies in force free | stocked>. Invites: !bots invites on|off (per player).
-- Supplies: !bots supplies job free | stocked | default (per player; default = the world's, the last field). Loot:
-- !botloot lot | pass, one setting for the whole server until it restarts (timer: lot chosen, but bot lotting is off on
-- this server, so bots neither lot nor pass). Sent with page 1 of the friends panel, and after each of the three commands
-- once the panel was asked in this session (F.sayFriendSettings(player, false))
F.panelAsked = F.panelAsked or {}
function F.sayFriendSettings(player, always)
    if not always and not F.panelAsked[player:getID()] then
        return
    end

    local okI, inv = pcall(require, 'modules/custom/lua/bots_invite')
    local invitesOn = not (okI and type(inv) == 'table' and type(inv.enabled) == 'function') or inv.enabled(player)
    local live = rawget(xi, 'botsLive')
    local supplies, inForce, loot = 'default', 'stocked', 'pass'
    if type(live) == 'table' then
        local v = player:getCharVar(live.SUPPLY_VAR or 'BOTS_SUPPLIES')
        supplies = ({ [1] = 'free', [2] = 'stocked' })[v] or 'default'
        inForce = supplies ~= 'default' and supplies or (live.SUPPLY_DEFAULT == 'free' and 'free' or 'stocked')
        if type(live.lootSettings) == 'function' then
            local okL, mode = pcall(live.lootSettings)
            loot = okL and tostring(mode) or loot
            if
                loot == 'lot' and
                type(live.mode) == 'function' and
                live.mode('loot') ~= 'on'
            then
                loot = 'timer'
            end
        end
    end

    panelLine(player, { 'frset', invitesOn and 1 or 0, supplies, loot, inForce })
end

-- !bots friends panel [page]: fr rows (20 a page; the last field: the party of yours the friend stands in, 0 none), on page 1 also frp (bot players with you, not friends, not
-- yours) and frk (know you well), then frend (PROTOCOL-plans1 4.6)
function F.panel(player, page)
    local c = refresh(true)
    local name = player:getName()
    local list = BotList and BotList() or {}
    local friends = {}
    for _, id in ipairs(c.byName[lower(name)] or {}) do
        if list[id] ~= nil and heldBy(id) == nil then
            friends[#friends + 1] = id
        end
    end

    table.sort(friends, function(a, b)
        return lower(list[a].name) < lower(list[b].name)
    end)

    local pages = math.max(1, math.ceil(#friends / PANEL_PAGE))
    page = math.max(1, math.min(pages, math.floor(tonumber(page) or 1)))
    -- (2026-12-16, F3) who is in your party or alliance now, and in which party: a friend there shows Kick, not Invite
    local okW, members, parties = pcall(function()
        local plans = rawget(xi, 'alliance') and xi.alliance.plans
        if type(plans) == 'table' and type(plans.walk) == 'function' then
            return plans.walk(player)
        end

        return player:getParty()
    end)

    local withYou = {}
    for _, m in pairs((okW and type(members) == 'table') and members or {}) do
        withYou[m:getID()] = (type(parties) == 'table' and parties[m:getID()]) or 1
    end

    for i = (page - 1) * PANEL_PAGE + 1, math.min(#friends, page * PANEL_PAGE) do
        local id = friends[i]
        local row = list[id]
        local bot = (row.online and botOnline(id)) and GetPlayerByID(id) or nil
        local key = string.format('%d|%s', id, lower(name))
        local p = nil
        if bot ~= nil then
            p = points(bot, name)
            lastPoints[key] = p
        else
            p = lastPoints[key]
        end

        local main, lvl, sub, slvl = jobsOf(id, bot)
        local code, text, state = doingOf(player, id, bot)
        -- (2026-12-16, F3) and at the end: the party of yours it stands in (1-3), 0 when it is not with you
        panelLine(player, { 'fr', id, cut(row.name, 15), main, lvl, sub, slvl, bot and bot:getZoneID() or (row.zone or 0),
            code, text, p or '-', p and F.word(p) or '-', state, bot ~= nil and withYou[id] or 0 })
    end

    -- bot players in your party or alliance that are not your friends and not your squadmates
    local inParty, partyOf = {}, {}
    for _, m in pairs((okW and type(members) == 'table') and members or {}) do
        local id = m:getID()
        if isBot(id) and not mutual(id, name) and heldBy(id) == nil then
            inParty[#inParty + 1] = m
            partyOf[id] = (type(parties) == 'table' and parties[id]) or 1
        end
    end

    -- online bots that know you (points), not friends, not with you, not squadmates: most points first
    local known = {}
    for id, r in pairs(list) do
        local bot = r.online and GetPlayerByID(id) or nil
        local p = bot and points(bot, name) or 0
        if
            p > 0 and
            not mutual(id, name) and
            heldBy(id) == nil and
            partyOf[id] == nil
        then
            known[#known + 1] = { id = id, bot = bot, p = p }
        end
    end

    table.sort(known, function(a, b)
        return a.p > b.p or (a.p == b.p and a.id < b.id)
    end)

    local knownCount = math.min(KNOW_MAX, #known)
    if page == 1 then
        for _, m in ipairs(inParty) do
            local main, lvl, sub, slvl = jobsOf(m:getID(), m)
            panelLine(player, { 'frp', m:getID(), cut(m:getName(), 15), main, lvl, sub, slvl, partyOf[m:getID()] })
        end

        for i = 1, knownCount do
            local k = known[i]
            local main, lvl = jobsOf(k.id, k.bot)
            panelLine(player, { 'frk', k.id, cut(k.bot:getName(), 15), main, lvl, k.p })
        end
    end

    -- the friend requests bots sent the player that wait in the game's Friend List (bots.cpp; '-' on a map server without it)
    local waiting = '-'
    if type(BotFriendRequestsWaiting) == 'function' then
        local okR, n = pcall(BotFriendRequestsWaiting, name)
        waiting = okR and tonumber(n) or '-'
    end

    if page == 1 then
        F.panelAsked[player:getID()] = true
        F.sayFriendSettings(player, true)
    end

    panelLine(player, { 'frend', #friends, #inParty, knownCount, waiting, page, pages })
    return true
end

-- a bot by its name: id, character (nil when it is not in the world), BotList row
local function botNamed(word)
    local key = lower(word)
    for id, row in pairs(BotList and BotList() or {}) do
        if row.name and lower(row.name) == key then
            return id, (row.online and GetPlayerByID(id) or nil), row
        end
    end

    return nil
end

-- the plans menu's refusal (PROTOCOL-plans1 4.7), beside the chat line
local function refuse(player, tell, who, why)
    tell(player, why)
    panelLine(player, { 'alno', 'fr', cut(who, 15), '-', cut(why, 100) })
    return false, why -- (2026-12-16: the plan's line-up passes the reason on, alliance_form.lua comeOver)
end

-- !bots invite <Name> with the switch on: a friend (any bot player) comes to you from wherever it is. One in another
-- party leaves it; one that is resting logs in beside you (the way an alliance's line-up brings one: wake); one in a
-- battlefield or playing with another player cannot come, and the answer says why. tell(player, text) is bots.lua's.
-- wake(player, id) -> ok, why logs a bot in beside the player (alliance_form.lua's summon when it is exported).
function F.invite(player, word, tell, wake)
    local id, bot = botNamed(word)
    if id == nil then
        tell(player, 'Usage: !bots invite <Name>  (a bot player: a friend from the Friends tab, or any other)')
        return false
    end

    local show = BotList()[id].name
    local owner = heldBy(id)
    if owner ~= nil and owner ~= player:getID() then
        return refuse(player, tell, show, string.format('%s is another adventurer\'s squadmate.', show))
    elseif owner ~= nil then
        return refuse(player, tell, show, string.format('%s is your squadmate: call it from the Squad tab (!recruit call %s).', show, show))
    end

    if bot ~= nil then
        local okB, field = pcall(bot.getBattlefield, bot)
        if okB and field ~= nil then
            return refuse(player, tell, show, string.format('%s is inside a battlefield and cannot leave it now.', show))
        end

        local with = playsWith(player, bot)
        if with ~= nil then
            return refuse(player, tell, show, string.format('%s is playing with %s.', show, with))
        end

        -- (2026-12-20, the owner) one that lies fallen with you is released now and comes back from its Home Point
        -- (bots.lua xi.bots.callFallen; review: one the player had taken out is in the plan again, F.calledBack); one that
        -- gets up where it lies says so; one that stays down, or holds a Raise for "get up", is a refusal that says why
        local alliance = rawget(xi, 'alliance')
        local form = type(alliance) == 'table' and rawget(alliance, 'form') or nil
        local fallen, words = nil, nil
        if type(xi.bots) == 'table' and type(xi.bots.callFallen) == 'function' then
            fallen, words = xi.bots.callFallen(player, bot)
        end

        if fallen == 'sent' or fallen == 'rising' then
            if type(form) == 'table' and type(form.calledBack) == 'function' then
                pcall(form.calledBack, player, id, show)
            end

            tell(player, words)
            return true
        elseif fallen ~= nil then
            return refuse(player, tell, show, words)
        end

        -- (2026-12-16, review) one the player took out that has not left yet: inviting it is wanting it back, it stays
        local okB, back = false, false
        if
            withPlayer(bot, player) and
            type(form) == 'table' and
            type(form.calledBack) == 'function'
        then
            okB, back = pcall(form.calledBack, player, id, show)
        end

        if okB and back then
            tell(player, string.format('%s stays with you: it is in your plan again.', show))
            return true
        elseif withPlayer(bot, player) then
            -- (realistic travel: one that fell too often on its way waits for this call: it sets off again)
            local T = rawget(xi, 'callTimer')
            local real = T ~= nil and T.realistic() or nil
            if real ~= nil and real.waitsForCall(id) then
                local how, no = T.arrive(player, id, bot:getZoneID())
                if how == 'refused' then
                    return refuse(player, tell, show, string.format('%s %s', show, no))
                end

                T.tellOnWay(player, id, show, { again = true })
                return true
            end

            return refuse(player, tell, show, string.format('%s is with you already.', show))
        end
    end

    -- room for one more in your own party (squadmates and Trusts count)
    local okP, size = pcall(function()
        return #player:getPartyWithTrusts()
    end)

    if okP and type(size) == 'number' and size >= 6 then
        return refuse(player, tell, show, string.format('Your party is full: add %s to party 2 or 3 of your plan instead.', show))
    end

    -- (2026-12-20, the #170 soak: an add from the plans menu printed three lines) one line per Invite: when it travels,
    -- the line that says how long (call_timer.lua T.tellOnWay: its log in, alliance_form.lua summon, or its join, bots.lua
    -- joinAskedParty) is the one; these words only when no such line was told
    local timer = rawget(xi, 'callTimer')
    local woke = bot == nil
    local line = nil
    local mark = timer ~= nil and timer.toldMark(id) or 0
    if woke then
        local ok, why = wake(player, id)
        if not ok then
            return refuse(player, tell, show, tostring(why))
        end

        bot = GetPlayerByID(id)
        if bot == nil then
            return refuse(player, tell, show, string.format('%s could not log in just now. Try again in a moment.', show))
        end

        -- (2026-12-19, the owner's call/death timer decisions) beside you in a town; in the field where it was, and it travels
        -- ((review) told by this log in, not a line of an earlier call a moment ago)
        if timer == nil or timer.toldMark(id) == mark then
            tell(player, string.format('%s was resting: it logs in and joins your party.', show))
        end
    elseif bot:getPartySize() > 1 then
        line = string.format('%s leaves its party and comes to you.', show)
    else
        line = string.format('%s is on its way to you.', show)
    end

    -- its own plans end (a hunt, a quest, a battlefield it was gathering for), as when it joins you by tell
    local st = env.state and env.state[id] or nil
    if st ~= nil then
        st.mode, st.awaySince, st.attacking = 'follow', nil, nil
        st.hunt, st.bf, st.task, st.errand, st.trip, st.seek = nil, nil, nil, nil, nil, nil
    end

    -- (bots.lua joinAskedParty: it leaves its party, joins yours, follows you; one that has just logged in a moment later,
    -- 2026-12-16, review: unless the player took it out, changed areas or logged out meanwhile, F.cancelJoin)
    if env.join and woke then
        local name = player:getName()
        local wanted = { player = player:getID(), zone = player:getZoneID() }
        pendingJoin[id] = wanted
        bot:timer(1500, function(b)
            local who = GetPlayerByID(wanted.player)
            if pendingJoin[id] ~= wanted then
                return -- (cancelled: the player took it out)
            elseif who == nil or who:getZoneID() ~= wanted.zone then
                if type(xi.bots.joinEnded) == 'function' then
                    xi.bots.joinEnded(id, wanted.player, false, 'you left the area')
                end

                return
            end

            pendingJoin[id] = nil
            pcall(env.join, b, name)
        end)
    elseif env.join and timer ~= nil then
        -- (said once it joined, unless its join told how long it travels: joinAskedParty's after. A join that fails says
        -- why itself: its tell, the plan's row)
        local playerId = player:getID()
        pcall(env.join, bot, player:getName(), function(toldWay)
            local who = GetPlayerByID(playerId)
            if not toldWay and who ~= nil then
                tell(who, line)
            end
        end)
    elseif line ~= nil then
        tell(player, line)
        if env.join then
            pcall(env.join, bot, player:getName())
        end
    end

    return true
end

-- !bots befriend <Name> (Add friend / Send request): asks the bot as "can I add you?" by tell does
function F.befriend(player, word, tell)
    local id, bot = botNamed(word)
    if id == nil then
        tell(player, 'Usage: !bots befriend <Name>  (a bot player: it sends you a friend request when it is ready)')
        return false
    end

    if bot == nil or not botOnline(id) then
        return refuse(player, tell, BotList()[id].name, string.format('%s is not in the world now: invite it first.', BotList()[id].name))
    end

    askFriend(bot, player:getName())
    tell(player, string.format('You asked %s to be friends: it answers by tell, and a request it sends waits in the game\'s Friend List.', bot:getName()))
    return true
end

-- a bot that is not your friend asks to be one (a released squadmate as it leaves): a real game friend request, now
-- when it is on, else at its next log in (kept in memory until the map server restarts).
-- -> 'friend' (it is one already), 'sent', 'later', or why it could not
function F.askToBeFriends(botId, name)
    if mutual(botId, name) then
        return 'friend'
    end

    local bot = botOnline(botId) and GetPlayerByID(botId) or nil
    if bot == nil then
        askOnLogin[botId] = name
        local player = GetPlayerByName ~= nil and GetPlayerByName(name) or nil
        if player ~= nil and SetCharVar ~= nil then
            SetCharVar(botId, ASK_VAR, player:getID()) -- (2026-12-16, review: kept over a restart)
        end

        return 'later'
    end

    if BotFriendRequest == nil then
        return 'no friend requests on this server'
    end

    bot:setCharVar(string.format('[BotFO]%s', name), now()) -- (a request of yours to it is accepted at once)
    local ok, why = BotFriendRequest(botId, name)
    if ok or why == 'listed' then
        print(string.format('[bots] %s sends %s a friend request as it leaves the squad', bot:getName(), name))
        return 'sent'
    end

    return why
end

-- (2026-12-16, review) an Invite's join that has not landed yet does not land (the player took the bot out of the plan)
function F.cancelJoin(botId)
    pendingJoin[botId] = nil
end

-- (2026-12-16, review) does an Invite still wait to make this bot join (a resting one that has just logged in)?
function F.joinWaiting(botId)
    return pendingJoin[botId] ~= nil
end

function F.setup(e)
    env = e or {}
    if type(rawget(xi, 'bots')) == 'table' then
        xi.bots.cancelJoin = F.cancelJoin
    end

    if env.life then
        env.life.keep = F.isFriendBot
        env.life.preferLogin = F.pickLogin
    end
end

-- (tests)
F._lines = LINES
F._reset = function()
    cache = { at = nil, byBot = {}, byName = {}, entry = {} }
    flagged, lastLogin, lastUnasked, players, helpOffers, helpAt, chatAt = {}, {}, {}, {}, {}, {}, {}
    lastPoints, askOnLogin, askWaiting, pendingJoin = {}, {}, {}, {}
end
F._nature = nature
F._need = need

-- (2026-11-21) a player traded the bot something (bots.cpp gift trades): a thank-you tell and friendship points
function F.onGift(bot, from)
    if type(from) ~= 'string' or from == '' then
        return
    end

    -- (2026-12-18, Discord Tetsu "Squad Chat OFF Sends Tells After Trade") a squadmate's body thanks no one by tell (its
    -- squad answers in party chat, v2/items.lua) and needs no friendship points
    local okH, owner = pcall(function() return heldBy(bot:getID()) end)
    if okH and owner ~= nil then
        return
    end

    addPoints(bot, from, 2)
    say(bot, from, 'gift', { name = from }, rnd(3, 8))
end

return F
