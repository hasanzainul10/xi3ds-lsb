-----------------------------------
-- XI: Forever Offline: linkpearls you give (2026-12-19, Hurami: "squad mates V2 and bots don't take linkpearls ... we want
-- them to take them, then react and talk to each other in the linkshell"). Used by bots.lua.
--
-- Trade a linkpearl to a bot player or to a squad mate's body. A squad mate always takes it. A bot player decides as a
-- player would, by how well it knows you (bots_friends.lua: its friendship points with you, your friend list, and its
-- nature, easygoing, most or picky):
--   * friends and bots that know you well put it on at once;
--   * bots you have met (partied with, chatted to) and new players (level 10 and under, eager for a first linkshell)
--     mostly do;
--   * strangers hesitate: an easygoing one may take it, most keep it in their bag and think it over, a picky one gives
--     it back. A bot that already has a bot linkshell of its own is a little less keen, and one wearing another player's
--     pearl stays there unless you are friends.
--   * one thinking it over puts it on later once it knows you well enough (party with it, chat with it, add it as a
--     friend), and tells you so; after a few days without that it gives the pearl back. A pearl is given back as a new
--     pearl of your linkshell in your bag (a full bag: it holds on to it a while longer).
-- The Linkshell Concierges (Northern San d'Oria, Bastok Mines, Windurst Walls): list your linkshell there and now and
-- then a bot looking for a linkshell picks up a pearl of it and joins by itself ("found your ls at the concierge"), until
-- as many have come that way as the listing's "members wanted". Mostly bots with no linkshell of their own.
-- Taking it, it puts it on as linkshell 1 (its own bot linkshell, when it has one, stays on linkshell 2), says hello on it,
-- and the members already there welcome it. From then on, while a real player wears that linkshell:
--   * now and then its members talk: a line, a little scene between two or three of them, or one says something and
--     another answers it (the chat AI when it is on, else a written line);
--   * what you say on it gets an answer: from the one you name, a question always, "hi all" from two, else now and then;
--   * something that happens to a member (a level, a win, a death) may be mentioned, and the others react;
--   * members say hi when you log in, and hello / bye when they log in or out.
-- A squad mate's body that takes your pearl also joins "your squad on your linkshell" (squad_shell.lua, !squad ls): the
-- squad side answers for it in its own voice, and keeps it on the linkshell while it is not out.
-- To take a pearl back: /tell <name> leave the ls   (also "take off the pearl", "give it back").
-- Ask one to join yours: /tell <name> want to join my ls?   (its answer depends on how well it knows you)
-- Needs the rebuilt map server (BotPearls, WornLinkshells, BotRemovePearl, BotEquipPearl's linkshell 1). A bot that holds
-- a pearl from before the rebuild decides about it when it next logs in while you wear that linkshell.
-- On the bot: [Bot]GivenLS (the linkshell's id), [Bot]GivenBy (who gave it); while it thinks: [Bot]PearlWait (the
-- linkshell), [Bot]PearlFrom (who), [Bot]PearlAt (since when); [BotLSNo]<name> = the day it said no to that player;
-- [Bot]GivenVia = 1 when it came through a concierge. Server: [Bots]ConcJoin<linkshell id> = how many came that way.
-----------------------------------
local G = {}

G.TALK_EVERY    = { 120, 360 } -- seconds between two moments in a linkshell a real player wears
G.ANSWER_CHANCE = 0.5          -- a plain line of yours (no question, nobody named) gets an answer
G.PAIR_CHANCE   = 0.45         -- a moment is one member's line that another may answer (else a scene or a line, bots_dialogue.lua)
G.REPLY_CHANCE  = 0.55         -- after a member's line in a moment, another member answers it
G.OVERHEAR      = 0.3          -- a squad mate said something on it: a bot answers that now and then
G.MEMBERS_FOR   = 10           -- seconds a members list is kept

-- taking a pearl (how well it knows you: bots_friends.lua's points, a point a minute in your party, one a chatty tell)
G.CLOSE_POINTS  = 25           -- this many points with you (or on your friend list): a friend, it takes it at once
G.MET_POINTS    = 3            -- at least this many (and its nature's own bar), or in your party now: you have met
G.NEWBIE_LEVEL  = 10           -- at this level and under it is a new player, keen on a first linkshell
G.ACCEPT        = { friend = 1, met = 0.85, newbie = 0.85, stranger = { 0.6, 0.25, 0 } } -- stranger: easygoing, most, picky
G.REFUSE        = { 0, 0.25, 0.6 } -- a stranger gives it back at once (easygoing, most, picky); the rest think it over
G.HAS_SHELL     = 0.6          -- in a bot linkshell of its own (not a friend of yours): its chance of yes times this
G.WIN_POINTS    = 8            -- one thinking it over puts it on once it has this many points with you (or its own bar)
G.THINK_DAYS    = 3            -- ... else it gives the pearl back after this many days
G.THINK_CHECK   = 30           -- seconds between two looks at the bots thinking it over

-- the Linkshell Concierges
G.CONCIERGE_ZONES   = { 231, 234, 239 } -- Northern San d'Oria, Bastok Mines, Windurst Walls
G.CONCIERGE_EVERY   = { 600, 1500 }     -- seconds between two looks at the listings
G.CONCIERGE_CHANCE  = 0.5               -- a listing of yours gets a new member at a look (until its "members wanted")
G.CONCIERGE_SHELLED = 0.3               -- a bot already in a bot linkshell of its own looks there too, this often

-- written lines ({giver}, {name}): { casual, polite } (the polite one for bots whose dialogue personality is polite).
-- Edit freely.
G.lines =
{
    -- on the linkshell
    joined       = { { 'thanks for the pearl {giver}! o/ hi all', 'Thank you for the pearl, {giver}. Hello, everyone.' },
                     { 'o/ hi everyone, {giver} gave me a pearl', 'Hello, everyone. {giver} was kind enough to give me a pearl.' },
                     { 'hello hello :) thanks for the invite {giver}', 'Good to be here. Thank you for the invitation, {giver}.' },
                     { 'hi all! glad to be here', 'Hello, all. I am glad to be here.' } },
    joinedNewbie = { { 'omg my first linkshell!! hi everyone :D', 'Hello everyone! This is my very first linkshell.' },
                     { 'hi all! im new, be gentle lol', 'Hello all. I am new, so please bear with me.' },
                     { 'wait is this on? o/ hi!!', 'Hello? Ah, it works. Hello, everyone!' } },
    joinedConcierge = { { 'hi all! found your ls at the concierge o/', 'Hello, everyone. I found this linkshell through the Linkshell Concierge.' },
                        { 'saw the listing at the concierge, hope its ok i joined :)', 'I saw the listing at the concierge. I hope you do not mind that I joined.' },
                        { 'hey! picked up a pearl at the concierge, whats up everyone', 'Good day. I picked up a pearl from the concierge. How is everyone?' } },
    joinedLater  = { { 'hey all o/ {giver} talked me into it lol', 'Hello, all. {giver} has persuaded me to join.' },
                     { 'finally put the pearl on, hi everyone', 'I have put the pearl on at last. Hello, everyone.' } },
    welcome      = { { 'welcome {name}!', 'Welcome, {name}.' }, { 'o/ {name}', 'Hello, {name}.' }, { 'hey {name}, welcome :)', 'Welcome aboard, {name}.' },
                     { 'welcome welcome', 'Welcome!' }, { 'oh hi {name}! glad you joined', 'Glad you joined us, {name}.' } },
    bye          = { { 'gotta take the pearl off, thanks for having me all o/', 'I must take the pearl off. Thank you for having me, all.' },
                     { 'taking off the pearl, see you around!', 'I am taking the pearl off. Until we meet again.' } },
    byeBack      = { { 'aw bye {name}', 'Farewell, {name}.' }, { 'cya {name} o/', 'Take care, {name}.' }, { 'take care {name}!', 'Safe travels, {name}.' } },
    -- tells to whoever gave it
    tellYes_friend   = { { 'aw thanks {giver}! of course :)', 'Thank you, {giver}. Of course I will join.' },
                         { 'finally an ls with you lol, putting it on', 'Gladly. I am putting it on now.' } },
    tellYes_met      = { { 'oh nice, thanks! putting it on', 'Thank you. I will put it on.' }, { 'sure, sounds fun', 'That sounds fun. Thank you.' } },
    tellYes_newbie   = { { 'woah a linkshell?? thank you!!', 'A linkshell? Thank you so much!' },
                         { 'omg ty! how do i talk in it? nvm figured it out lol', 'Thank you! I believe I have worked out how to use it.' } },
    tellYes_stranger = { { 'free ls? sure why not lol', 'Well, why not. Thank you.' }, { 'oh hey, thanks! ill give it a try', 'Thank you, I will give it a try.' } },
    tellThink    = { { 'hmm i dont really know you yet... ill hang onto it and think about it', 'I do not know you very well yet. I will keep it and think it over.' },
                     { 'maybe after we party sometime? ill hold onto it', 'Perhaps once we have adventured together. I will hold on to it for now.' },
                     { 'whats the ls like? ill think about it', 'What kind of linkshell is it? Let me think about it.' } },
    tellThinkNewbie = { { 'ooh a linkshell? let me think about it, im still figuring stuff out lol', 'A linkshell? Let me think about it. I am still finding my feet.' } },
    tellNo       = { { 'thanks but im not really looking for an ls rn, sent it back', 'Thank you, but I am not looking for a linkshell right now. I have returned it.' },
                     { 'sorry, i dont join ls with people i dont know. here it is back', 'Forgive me, but I only join linkshells with people I know. Here it is back.' } },
    tellNoBusy   = { { 'im happy in the ls im in, sorry! sent it back', 'I am happy in the linkshell I am in, sorry. I have returned it.' } },
    tellNoAgain  = { { 'i said no thanks lol, here', 'As I said, thank you, but no. Here it is.' } },
    tellBagFull  = { { 'your bag is full lol, ill hold it for now', 'Your bag seems to be full. I will hold on to it for now.' } },
    tellLaterYes = { { 'hey {giver}, thought about your ls. im in! putting the pearl on', 'Hello, {giver}. I have thought about your linkshell, and I would like to join.' },
                     { 'ok you convinced me lol, pearl on', 'Very well, you have convinced me. I am wearing your pearl now.' } },
    tellLaterNo  = { { 'hey, i decided to pass on the ls. sent your pearl back, no hard feelings', 'I have decided not to join after all. I have returned your pearl.' } },
    tellGiveBack = { { 'sure, here you go', 'Of course. Here it is.' } },
    tellLeave    = { { 'ok, taking it off. thanks for having me!', 'As you wish. I will take it off. Thank you for having me.' },
                     { 'sure, pearl off. see ya around o/', 'Understood. The pearl comes off.' } },
    tellAsk_friend   = { { 'sure! trade me a pearl', 'Gladly. Trade me a pearl.' }, { 'oh yes, send one over', 'Yes, please. Send one over.' } },
    tellAsk_met      = { { 'sure, why not! trade me a pearl', 'Why not. Trade me a pearl.' } },
    tellAsk_newbie   = { { 'a linkshell?? yes please! trade me a pearl', 'A linkshell? Yes, please. Trade me a pearl.' } },
    tellAsk_stranger = { { 'hmm maybe, whats it for? send a pearl and ill think about it', 'Perhaps. What kind of linkshell is it? Send me a pearl and I will consider it.' } },
    tellAsk_picky    = { { 'not really looking for one atm, sorry', 'I am not looking for a linkshell at the moment, sorry.' } },
    tellNone     = { { 'im not wearing a pearl of yours though', 'I am not wearing a pearl of yours.' } },
    already      = { { 'lol im already in that one', 'I already wear that one.' } },
}

local GROUP_WORDS = { "y'all", 'yall', 'you all', 'all of you', 'you guys', 'u guys', 'guys', 'everyone', 'everybody', 'all', 'folks', 'peeps', 'ls' }
local GREETINGS = { hey = true, hi = true, hello = true, heya = true, hiya = true, yo = true, sup = true, howdy = true, ['o/'] = true,
    morning = true, evening = true, gm = true, ge = true, greetings = true }

local env = {}           -- G.setup: linkshells (bots_ls.lua), dialogue (bots_dialogue.lua), talk (bots_chat.lua), friends (bots_friends.lua)
local queue = {}         -- written lines: { at, botId, ls, text } on a linkshell, or { at, botId, to, text } a tell
local followUps = {}     -- a member's line another member may answer: { at, ls, speakerId, speakerName, text }
local nextTalk = {}      -- [ls id] = time of its next moment
local hello = {}         -- [player id] = time the members say hi
local names = {}         -- [ls id] = its name, as last seen
local membersAt = {}     -- [ls id] = { at, list }
local lastPlayers = {}   -- the real players of the last tick
local waiting = {}       -- [bot id] = true: it holds a pearl it is thinking about
local nextThink = 0
local nextConcierge = 0
local warned = false

local function now()
    return os.time()
end

local function today()
    return math.floor(os.time() / 86400)
end

local function rnd(a, b)
    return math.random(a, b)
end

local function pick(list)
    if type(list) ~= 'table' or #list == 0 then
        return nil
    end

    return list[math.random(1, #list)]
end

local function fill(text, vars)
    if not text then
        return nil
    end

    return (text:gsub('{(%w+)}', function(k)
        return tostring((vars or {})[k] or '')
    end))
end

local function note(text)
    print('[bots] ' .. text)
end

-- the rebuilt map server is there
function G.ready()
    return type(BotPearls) == 'function' and type(WornLinkshells) == 'function' and type(BotRemovePearl) == 'function' and
        type(BotChat) == 'function' and type(BotEquipPearl) == 'function'
end

local function worn(charId)
    if type(WornLinkshells) ~= 'function' then
        return nil
    end

    local ok, w = pcall(WornLinkshells, charId)
    return ok and type(w) == 'table' and w or nil
end

local function wears(charId, ls)
    local w = worn(charId)
    return w ~= nil and ls ~= 0 and (w.ls1 == ls or w.ls2 == ls)
end

local function online(id)
    return BotIsOnline and BotIsOnline(id)
end

local function botShellId(botId)
    local L = env.linkshells
    local e = GetPlayerByID and GetPlayerByID(botId)
    if L and type(L.idOf) == 'function' and e then
        local ok, id = pcall(L.idOf, e)
        return ok and id or nil
    end

    return nil
end

-- the squad side (squad_shell.lua through the shared party services): it says which bots are squad mates' bodies
-- (they always take your pearl), and speaks for them in the squad's own voice. Nil for any other bot.
local function shell()
    local party = rawget(xi, 'v2') and xi.v2.party
    local s = party and party.shell
    return type(s) == 'table' and s or nil
end

local function alwaysTakes(bot)
    local s = shell()
    if s and type(s.takesPearl) == 'function' then
        local ok, yes = pcall(s.takesPearl, bot:getID())
        return ok and yes == true
    end

    return false
end

local function polite(bot)
    local D = env.dialogue
    if not (D and type(D.persona) == 'function') then
        return false
    end

    local ok, p = pcall(D.persona, bot)
    return ok and type(p) == 'table' and p.reg == 'polite'
end

local function voiced(bot, kind, vars)
    local s = shell()
    if s and type(s.pearlLine) == 'function' then
        local ok, line = pcall(s.pearlLine, bot:getID(), kind, vars)
        if ok and type(line) == 'string' and line ~= '' then
            return line
        end
    end

    local entry = pick(G.lines[kind])
    if type(entry) == 'table' then
        entry = polite(bot) and entry[2] or entry[1]
    end

    return fill(entry, vars)
end


-----------------------------------
-- saying something on a linkshell
-----------------------------------
-- xi.bots.lsSay: the line on the slot that holds that linkshell. ls = nil: its own bot linkshell (bots_ls.lua).
function G.say(botId, ls, text)
    if not text or text == '' or type(BotChat) ~= 'function' or not online(botId) then
        return false
    end

    local w = worn(botId)
    if not w then
        -- the map server is not rebuilt yet: as before (both slots; the one without a shell is dropped)
        if ls == nil then
            BotChat(botId, 5, text)
            BotChat(botId, 27, text)
            return true
        end

        return false
    end

    local target = ls or botShellId(botId)
    if target == nil or target == 0 then
        -- its bot linkshell is not known: the slot that does not hold a pearl a player gave it
        local e = GetPlayerByID(botId)
        local given = e and e:getCharVar('[Bot]GivenLS') or 0
        if w.ls2 ~= 0 and w.ls2 ~= given then
            BotChat(botId, 27, text)
            return true
        elseif w.ls1 ~= 0 and w.ls1 ~= given then
            BotChat(botId, 5, text)
            return true
        end

        return false
    end

    if w.ls1 == target then
        BotChat(botId, 5, text)
        return true
    elseif w.ls2 == target then
        BotChat(botId, 27, text)
        return true
    end

    return false
end

-- a written line, after a short "typing" time; -> when it goes out
local function queueLine(bot, ls, text, delay)
    if not text or text == '' then
        return now()
    end

    local at = now() + (delay or 0) + math.max(2, math.floor(#text / 7))
    queue[#queue + 1] = { at = at, botId = bot:getID(), ls = ls, text = text }
    return at
end

-----------------------------------
-- who is on a linkshell
-----------------------------------
-- the bots online that wear the pearl a player gave them of this linkshell
function G.members(ls)
    local cached = membersAt[ls]
    if cached and now() - cached.at < G.MEMBERS_FOR then
        local out = {}
        for _, id in ipairs(cached.ids) do
            local e = online(id) and GetPlayerByID(id) or nil
            if e then
                out[#out + 1] = e
            end
        end

        return out
    end

    local out, ids = {}, {}
    for id, row in pairs(BotList and BotList() or {}) do
        if row.online then
            local e = GetPlayerByID(id)
            if e and e:getCharVar('[Bot]GivenLS') == ls and wears(id, ls) then
                out[#out + 1] = e
                ids[#ids + 1] = id
            end
        end
    end

    membersAt[ls] = { at = now(), ids = ids }
    return out
end

local function forget(ls)
    membersAt[ls] = nil
end

local function without(list, bot)
    local out = {}
    for _, m in ipairs(list) do
        if m:getID() ~= bot:getID() then
            out[#out + 1] = m
        end
    end

    return out
end

-- the real players wearing this linkshell now (of the last tick's list)
local function playersOn(ls)
    local out = {}
    for _, p in ipairs(lastPlayers) do
        if wears(p:getID(), ls) then
            out[#out + 1] = p
        end
    end

    return out
end

-- its name (for the chat AI's facts and the log)
function G.nameOf(bot)
    local ls = bot:getCharVar('[Bot]GivenLS')
    if ls == 0 then
        return nil
    end

    if names[ls] then
        return names[ls]
    end

    local w = worn(bot:getID())
    if w then
        names[ls] = (w.ls1 == ls and w.name1) or (w.ls2 == ls and w.name2) or nil
    end

    return names[ls]
end

-----------------------------------
-- taking a pearl, giving it back
-----------------------------------
-- a tell, after a moment of "typing"
local function tell(bot, to, kind, vars, delay)
    if not to or to == '' then
        return
    end

    local text = voiced(bot, kind, vars)
    if text and text ~= '' then
        queue[#queue + 1] = { at = now() + (delay or rnd(3, 7)) + math.max(1, math.floor(#text / 9)), botId = bot:getID(), to = to, text = text }
    end
end

local function announce(bot, ls, giverName, tone)
    local kind = (tone == 'newbie' and 'joinedNewbie') or (tone == 'later' and 'joinedLater') or
        (tone == 'concierge' and 'joinedConcierge') or 'joined'
    local members = without(G.members(ls), bot)
    local at = queueLine(bot, ls, voiced(bot, kind, { giver = giverName or 'everyone' }), rnd(3, 6))
    local count = math.min(#members, math.random() < 0.5 and 2 or 1)
    for _ = 1, count do
        local b = table.remove(members, rnd(1, #members))
        at = queueLine(b, ls, voiced(b, 'welcome', { name = bot:getName() }), at - now() + rnd(2, 5))
    end
end

local function pearlsOf(bot)
    local ok, pearls = pcall(BotPearls, bot:getID())
    return ok and type(pearls) == 'table' and pearls or {}
end

local function pearlOf(bot, ls)
    for _, p in ipairs(pearlsOf(bot)) do
        if p.ls == ls then
            return p
        end
    end

    return nil
end

-- the pearl in its bag you mean: prefer (a linkshell id), else one of a linkshell you wear, else one that is not of its
-- own bot linkshell. -> the pearl, or nil and why ('own': only pearls of its own bot linkshell, 'none')
local function choosePearl(bot, giver, prefer)
    local pearls = pearlsOf(bot)
    local own = botShellId(bot:getID())
    local gw = giver and worn(giver:getID()) or nil
    local current = bot:getCharVar('[Bot]GivenLS')
    local anyOwn = false
    for _, p in ipairs(pearls) do
        anyOwn = anyOwn or p.ls == own
        if p.ls ~= own and ((prefer and p.ls == prefer) or (not prefer and gw and (p.ls == gw.ls1 or p.ls == gw.ls2))) then
            return p
        end
    end

    for _, p in ipairs(pearls) do
        if p.ls ~= own and p.ls ~= current then
            return p
        end
    end

    for _, p in ipairs(pearls) do
        if p.ls ~= own then
            return p
        end
    end

    return nil, anyOwn and 'own' or 'none'
end

-- it puts on a pearl from its bag (choosePearl). loud = it says hello and the members welcome it; tone = how it says it
-- (G.standing, or 'later'). -> true when it wears one now
function G.adopt(bot, giverName, loud, prefer, tone, exact)
    if not G.ready() then
        if not warned then
            warned = true
            note('a linkpearl was given to a bot, but the map server is not rebuilt yet: it stays in the bag until then')
        end

        return false
    end

    local id = bot:getID()
    local giver = giverName and GetPlayerByName and GetPlayerByName(giverName) or nil
    local choice = choosePearl(bot, giver, prefer)
    if not choice or (exact and choice.ls ~= prefer) then
        return false
    end

    local current = bot:getCharVar('[Bot]GivenLS')
    if choice.ls == current and wears(id, current) then
        return true
    end

    local okE, on = pcall(BotEquipPearl, id, choice.ls, 1)
    if not (okE and on) then
        note(string.format('%s could not put on the pearl of %s', bot:getName(), tostring(choice.name)))
        return false
    end

    -- a pearl of another linkshell a player gave it before: that one goes (one linkshell of yours at a time)
    if current ~= 0 and current ~= choice.ls then
        pcall(BotRemovePearl, id, current)
        forget(current)
        local s = shell()
        if s and type(s.bodyLeftPearl) == 'function' then
            pcall(s.bodyLeftPearl, id, current)
        end
    end

    bot:setCharVar('[Bot]GivenLS', choice.ls)
    bot:setCharVar('[Bot]GivenBy', giver and giver:getID() or 0)
    names[choice.ls] = choice.name ~= '' and choice.name or names[choice.ls]
    forget(choice.ls)
    note(string.format('%s wears a pearl of %s now%s', bot:getName(), tostring(choice.name), giverName and (' (from ' .. giverName .. ')') or ''))

    local s = shell()
    if s and type(s.bodyTookPearl) == 'function' then
        pcall(s.bodyTookPearl, id, choice.ls)
    end

    if xi.bots and xi.bots.diary and loud then
        pcall(xi.bots.diary, bot, 'joined the linkshell ' .. tostring(choice.name))
    end

    if loud then
        announce(bot, choice.ls, giverName, tone)
    end

    return true
end

-- it takes the pearl off and throws it away, after a goodbye on the linkshell. -> true when it had one
function G.leave(bot)
    local id = bot:getID()
    local ls = bot:getCharVar('[Bot]GivenLS')
    if ls == 0 then
        return false
    end

    local members = without(G.members(ls), bot)
    G.say(id, ls, voiced(bot, 'bye', {}))
    if #members > 0 and math.random() < 0.7 then
        local b = pick(members)
        queueLine(b, ls, voiced(b, 'byeBack', { name = bot:getName() }), rnd(1, 3))
    end

    if type(BotRemovePearl) == 'function' then
        pcall(BotRemovePearl, id, ls)
    end

    G.cameVia(bot, ls)
    bot:setCharVar('[Bot]GivenLS', 0)
    bot:setCharVar('[Bot]GivenBy', 0)
    forget(ls)
    local s = shell()
    if s and type(s.bodyLeftPearl) == 'function' then
        pcall(s.bodyLeftPearl, id, ls)
    end

    note(string.format('%s took off the pearl of %s', bot:getName(), tostring(names[ls] or ls)))
    return true
end

-- how well it knows you: 'friend', 'met', 'newbie' or 'stranger'; its nature (1 easygoing, 2 most, 3 picky); the numbers
function G.standing(bot, giver)
    local name = giver and giver:getName() or ''
    local st = nil
    local F = env.friends
    if F and type(F.standing) == 'function' and name ~= '' then
        local ok, got = pcall(F.standing, bot, name)
        st = ok and type(got) == 'table' and got or nil
    end

    st = st or { points = name ~= '' and bot:getCharVar('[BotF]' .. name) or 0, friend = false, nature = 2, need = 3 }
    local partying = false
    if giver then
        local okP, members = pcall(function()
            return giver:getParty()
        end)
        for _, m in pairs(okP and type(members) == 'table' and members or {}) do
            partying = partying or m:getID() == bot:getID()
        end
    end

    local points = tonumber(st.points) or 0
    local tone = 'stranger'
    if st.friend or points >= G.CLOSE_POINTS then
        tone = 'friend'
    elseif points >= math.max(tonumber(st.need) or 3, G.MET_POINTS) or partying then
        tone = 'met'
    elseif bot:getMainLvl() <= G.NEWBIE_LEVEL then
        tone = 'newbie'
    end

    return tone, tonumber(st.nature) or 2, st
end

-- what it does with a pearl of this linkshell from you: 'yes', 'think' or 'no' (and why: 'again', 'busy', 'stranger')
function G.decide(bot, giver, ls)
    local tone, nature = G.standing(bot, giver)
    local name = giver and giver:getName() or ''
    if name ~= '' and tone ~= 'friend' and bot:getCharVar('[BotLSNo]' .. name) == today() then
        return 'no', tone, 'again'
    end

    local current = bot:getCharVar('[Bot]GivenLS')
    if current ~= 0 and current ~= ls and tone ~= 'friend' then
        return 'no', tone, 'busy'
    end

    local yes = tone == 'stranger' and (G.ACCEPT.stranger[nature] or 0) or (G.ACCEPT[tone] or 0)
    local own = botShellId(bot:getID())
    if tone ~= 'friend' and own and own ~= 0 then
        yes = yes * G.HAS_SHELL
    end

    local r = math.random()
    if r < yes then
        return 'yes', tone
    elseif tone == 'stranger' and r < yes + (G.REFUSE[nature] or 0) then
        return 'no', tone, 'stranger'
    end

    return 'think', tone
end

-- it gives the pearl back: a new pearl of that linkshell in your bag, its own thrown away. -> true when you have it
local function handBack(bot, giver, ls)
    local p = pearlOf(bot, ls)
    if not p then
        return true -- (nothing left to give back)
    end

    local name = (p.name and p.name ~= '' and p.name) or names[ls]
    if not (giver and name and type(giver.addLinkpearl) == 'function') then
        return false
    end

    local ok, got = pcall(giver.addLinkpearl, giver, name, false)
    if not (ok and got) then
        return false
    end

    pcall(BotRemovePearl, bot:getID(), ls)
    note(string.format('%s gave %s their pearl of %s back', bot:getName(), giver:getName(), tostring(name)))
    return true
end

local function startThinking(bot, giver, ls)
    bot:setCharVar('[Bot]PearlWait', ls)
    bot:setCharVar('[Bot]PearlFrom', giver and giver:getID() or 0)
    bot:setCharVar('[Bot]PearlAt', now())
    waiting[bot:getID()] = true
end

local function stopThinking(bot)
    bot:setCharVar('[Bot]PearlWait', 0)
    bot:setCharVar('[Bot]PearlFrom', 0)
    bot:setCharVar('[Bot]PearlAt', 0)
    waiting[bot:getID()] = nil
end

-- you traded it a pearl (or it holds one from before the rebuild: quiet, no tell when it takes it). -> true when it wears it
function G.offered(bot, giverName, quiet)
    if not G.ready() then
        if not warned then
            warned = true
            note('a linkpearl was given to a bot, but the map server is not rebuilt yet: it stays in the bag until then')
        end

        return false
    end

    local giver = giverName and GetPlayerByName and GetPlayerByName(giverName) or nil
    local p, why = choosePearl(bot, giver, nil)
    if not p then
        if why == 'own' and not quiet then
            tell(bot, giverName, 'already')
        end

        return false
    end

    -- a squad mate always takes it
    if alwaysTakes(bot) then
        return G.adopt(bot, giverName, true, p.ls, 'friend')
    end

    if p.ls == bot:getCharVar('[Bot]GivenLS') and wears(bot:getID(), p.ls) then
        if not quiet then
            tell(bot, giverName, 'already')
        end

        return true
    end

    local answer, tone, reason = G.decide(bot, giver, p.ls)
    note(string.format('%s was given a pearl of %s by %s: %s (%s%s)', bot:getName(), tostring(p.name), tostring(giverName), answer, tone,
        reason and (', ' .. reason) or ''))
    if answer == 'yes' then
        local on = G.adopt(bot, giverName, true, p.ls, tone)
        if on and not quiet then
            tell(bot, giverName, 'tellYes_' .. tone, { giver = giverName })
        end

        if on and bot:getCharVar('[Bot]PearlWait') == p.ls then
            stopThinking(bot)
        end

        return on
    elseif answer == 'think' then
        startThinking(bot, giver, p.ls)
        if not quiet then
            tell(bot, giverName, tone == 'newbie' and 'tellThinkNewbie' or 'tellThink')
        end

        return false
    end

    if handBack(bot, giver, p.ls) then
        stopThinking(bot)
        if giverName and giverName ~= '' then
            bot:setCharVar('[BotLSNo]' .. giverName, today())
        end

        tell(bot, giverName, (reason == 'again' and 'tellNoAgain') or (reason == 'busy' and 'tellNoBusy') or 'tellNo')
    else
        startThinking(bot, giver, p.ls) -- (it cannot give it back now: it holds on to it)
        tell(bot, giverName, 'tellBagFull')
    end

    return false
end

-- one holding your pearl unworn looks again: it knows you well enough now, it puts it on; too long, it gives it back.
-- Only while you are on.
function G.reconsider(bot)
    local ls = bot:getCharVar('[Bot]PearlWait')
    if ls == 0 then
        waiting[bot:getID()] = nil
        return
    end

    if not pearlOf(bot, ls) then
        stopThinking(bot) -- (gone: broken, or it already gave it back)
        return
    end

    local giver = GetPlayerByID(bot:getCharVar('[Bot]PearlFrom'))
    if not giver then
        return
    end

    local tone, _, st = G.standing(bot, giver)
    if tone == 'friend' or (tonumber(st.points) or 0) >= math.max(tonumber(st.need) or 3, G.WIN_POINTS) then
        stopThinking(bot)
        if G.adopt(bot, giver:getName(), true, ls, 'later') then
            tell(bot, giver:getName(), 'tellLaterYes', { giver = giver:getName() })
        end

        return
    end

    if now() - bot:getCharVar('[Bot]PearlAt') >= G.THINK_DAYS * 86400 and handBack(bot, giver, ls) then
        stopThinking(bot)
        tell(bot, giver:getName(), 'tellLaterNo')
    end
end

-- A trade reports the item id, but every linkpearl has the same id.
-- Snapshot at trade OK, before the transfer, for a squad member only.
local offers = {}
local function offeredItem(info)
    local id
    for _, row in ipairs(info.items) do
        local item = tonumber(row.id)
        if item == 514 or item == 515 then
            if id or tonumber(row.qty) ~= 1 then
                return false
            end

            id = item
        end
    end

    return id
end

local function beforeTrade(bot, info)
    local id = bot:getID()
    offers[id] = nil
    local item = offeredItem(info)
    if item and alwaysTakes(bot) then
        local pearls = BotPearls(id)
        if type(pearls) == 'table' then
            local slots = {}
            for _, p in ipairs(pearls) do
                slots[p.slot] = { ls = p.ls, item = p.item }
            end

            offers[id] = { from = info.from, item = item, before = slots, at = now() }
        end
    end
end

local function received(bot, info, offer)
    if offer.from ~= info.from or offer.item ~= offeredItem(info) or now() - offer.at > 10 then
        return nil
    end

    local slots = offer.before
    local added
    for _, p in ipairs(pearlsOf(bot)) do
        local old = slots[p.slot]
        if old and old.ls == p.ls and old.item == p.item then
            slots[p.slot] = nil
        elseif not old and not added and p.item == offer.item then
            added = p
        else
            return nil
        end
    end

    if next(slots) == nil then
        return added
    end
end

-- a player traded it something (bots.lua xi.bots.onGift): a linkpearl (or a pearlsack) is weighed up. -> true when there was one
function G.onGift(bot, info)
    if type(info) ~= 'table' or type(info.items) ~= 'table' then
        return false
    end

    local pearl = false
    for _, row in ipairs(info.items) do
        local itemId = tonumber(row.id)
        pearl = pearl or itemId == 514 or itemId == 515
    end

    if not pearl then
        return false
    end

    local from = info.from
    local id = bot:getID()
    local offer = offers[id]
    offers[id] = nil
    if alwaysTakes(bot) then
        local added = offer and received(bot, info, offer)
        if not offer then
            local bag = pearlsOf(bot)
            added = #bag == 1 and bag[1].item == offeredItem(info) and bag[1]
        end

        if not added then
            return true -- ambiguous changes cannot replace a worn pearl
        end

        local previous = bot:getCharVar('[Bot]GivenLS')
        bot:timer(1200, function(b)
            if b:getCharVar('[Bot]GivenLS') ~= previous or not alwaysTakes(b) then
                return
            end

            for _, p in ipairs(pearlsOf(b)) do
                if p.slot == added.slot and p.item == added.item and p.ls == added.ls then
                    local ok, err = pcall(G.adopt, b, from, true, p.ls, 'friend', true)
                    if not ok then
                        note('a linkpearl given to ' .. b:getName() .. ': ' .. tostring(err))
                    end

                    return
                end
            end
        end)
        return true
    end

    bot:timer(1200, function(b)
        local ok, err = pcall(G.offered, b, from, false)
        if not ok then
            note('a linkpearl given to ' .. b:getName() .. ': ' .. tostring(err))
        end
    end)

    return true
end

-----------------------------------
-- tells: "leave the ls", "want to join my ls?"
-----------------------------------
local function lsWords(lower)
    return lower:find('%f[%a]ls%f[%A]') or lower:find('linkshell', 1, true) or lower:find('pearl', 1, true) or lower:find('%f[%a]shell%f[%A]')
end

-- -> true when the tell was about this and it answered
function G.onTell(bot, from, text)
    local lower = string.lower(text or '')
    if not lsWords(lower) or not BotTell then
        return false
    end

    local id = bot:getID()
    local sender = GetPlayerByName and GetPlayerByName(from)
    local leaveWords = lower:find('leave', 1, true) or lower:find('quit', 1, true) or lower:find('take off', 1, true) or
        lower:find('take it off', 1, true) or lower:find('remove', 1, true) or lower:find('drop', 1, true) or
        lower:find('give back', 1, true) or lower:find('give it back', 1, true) or lower:find('back please', 1, true)
    if leaveWords then
        local ls = bot:getCharVar('[Bot]GivenLS')
        -- it still holds the pearl unworn: you may have it back
        local waitLs = bot:getCharVar('[Bot]PearlWait')
        if ls == 0 and waitLs ~= 0 and sender and sender:getID() == bot:getCharVar('[Bot]PearlFrom') then
            if handBack(bot, sender, waitLs) then
                stopThinking(bot)
                tell(bot, from, 'tellGiveBack', nil, rnd(2, 4))
            else
                tell(bot, from, 'tellBagFull', nil, rnd(2, 4))
            end

            return true
        end

        if ls == 0 then
            -- not about a pearl you gave (maybe its own bot linkshell): only an answer when it wears none of yours
            if sender and not BotIsBot(sender:getID()) then
                tell(bot, from, 'tellNone', nil, rnd(2, 4))
                return true
            end

            return false
        end

        -- whoever gave it, or anyone who wears that linkshell, may ask
        local allowed = sender ~= nil and (sender:getID() == bot:getCharVar('[Bot]GivenBy') or wears(sender:getID(), ls))
        if not allowed then
            return false
        end

        BotTell(id, from, voiced(bot, 'tellLeave', {}))
        G.leave(bot)
        return true
    end

    -- (whole words: "your ls" is its own linkshell, bots_ls.lua)
    local invited = lower:find('%f[%a]my%s+ls%f[%A]') or lower:find('%f[%a]my%s+linkshell') or lower:find('%f[%a]my%s+shell') or
        lower:find('%f[%a]our%s+ls%f[%A]') or lower:find('%f[%a]our%s+linkshell') or lower:find('%f[%a]my%s+pearl') or
        lower:find('a%s+pearl%s+from%s+me')
    if invited then
        local kind = 'tellAsk_friend'
        if not alwaysTakes(bot) then
            local tone, nature = G.standing(bot, sender)
            kind = (tone == 'stranger' and nature == 3) and 'tellAsk_picky' or ('tellAsk_' .. tone)
        end

        tell(bot, from, kind, nil, rnd(2, 5))
        return true
    end

    return false
end

-----------------------------------
-- you said something on a linkshell (bots.lua xi.bots.lsChatOn)
-----------------------------------
local function isGroupLine(text)
    local lower = ' ' .. string.lower(text or '') .. ' '
    local padded = lower:gsub('[%p]', function(c) return c == "'" and c or ' ' end)
    for _, word in ipairs(GROUP_WORDS) do
        if padded:find(' ' .. word .. ' ', 1, true) then
            local first = padded:match('^%s*(%S+)')
            if first and GREETINGS[first] then
                return true
            end
        end
    end

    local only = lower:match('^%s*(%S+)%s*$')
    return only ~= nil and GREETINGS[only:gsub('[!%.]+$', '')] == true
end

function G.onPlayerChat(player, text, ls)
    ls = tonumber(ls) or 0
    if ls == 0 or not env.talk or type(env.talk.ask) ~= 'function' then
        return
    end

    -- members of your squad answer through the squad side (squad_shell.lua, in their own voice): not from here
    local s = shell()
    local members = {}
    for _, m in ipairs(G.members(ls)) do
        local theirs = false
        if s and type(s.speaksFor) == 'function' then
            local ok, yes = pcall(s.speaksFor, player, m:getID())
            theirs = ok and yes == true
        end

        if not theirs then
            members[#members + 1] = m
        end
    end

    if #members == 0 then
        return
    end

    nextTalk[ls] = math.max(nextTalk[ls] or 0, now() + 60) -- (no chatter of its own right on top of the answers)
    local lower = string.lower(text or '')
    local named = nil
    for _, b in ipairs(members) do
        if lower:find(string.lower(b:getName()), 1, true) then
            named = b
        end
    end

    local who = {}
    if named then
        who[1] = named
    elseif isGroupLine(text) then
        local pool = {}
        for _, m in ipairs(members) do
            pool[#pool + 1] = m
        end

        for _ = 1, math.min(#pool, math.random() < 0.6 and 2 or 1) do
            who[#who + 1] = table.remove(pool, rnd(1, #pool))
        end
    elseif (text or ''):find('?', 1, true) or math.random() < G.ANSWER_CHANCE then
        who[1] = pick(members)
    end

    for _, b in ipairs(who) do
        pcall(env.talk.ask, b, player:getName(), 'ls', text, ls)
    end
end

-- a squad mate's body said something on it (squad_shell.lua, an AI line of its own): a bot may answer that
function G.overheard(speakerId, ls, text)
    ls = tonumber(ls) or 0
    if ls == 0 or math.random() > G.OVERHEAR then
        return
    end

    local speaker = GetPlayerByID and GetPlayerByID(speakerId)
    if speaker then
        followUps[#followUps + 1] = { at = now() + rnd(3, 7), ls = ls, speakerId = speakerId, speakerName = speaker:getName(), text = text }
    end
end

-----------------------------------
-- the members talk among themselves
-----------------------------------
local function reply(f)
    if not env.talk or type(env.talk.ask) ~= 'function' then
        return
    end

    local speaker = GetPlayerByID(f.speakerId)
    local members = speaker and without(G.members(f.ls), speaker) or G.members(f.ls)
    if #members == 0 then
        return
    end

    pcall(env.talk.ask, pick(members), f.speakerName, 'ls', f.text, f.ls)
end

-- a moment on a linkshell a real player wears: a scene, a line from the dialogue (bots_dialogue.lua), or one member says
-- something and another answers it
local function moment(ls, player)
    local members = G.members(ls)
    if #members == 0 then
        return
    end

    local D = env.dialogue
    if #members >= 2 and D and type(D.pick) == 'function' and math.random() < G.PAIR_CHANCE then
        local a = pick(members)
        local other = without(members, a)
        local ctx = { player = player and player:getName(), member = pick(other):getName() }
        local text = nil
        if type(D.activityTag) == 'function' and math.random() < 0.5 then
            local okT, tag = pcall(D.activityTag, a)
            if okT and tag then
                local okL, line = pcall(D.pick, a, tag, ctx)
                text = okL and line or nil
            end
        end

        if not text then
            local okL, line = pcall(D.pick, a, 'ls', ctx)
            text = okL and line or nil
        end

        if text then
            local at = queueLine(a, ls, text, rnd(0, 5))
            if math.random() < G.REPLY_CHANCE then
                followUps[#followUps + 1] = { at = at + rnd(2, 6), ls = ls, speakerId = a:getID(), speakerName = a:getName(), text = text }
            end

            return
        end
    end

    if D and type(D.inShell) == 'function' and type(D.lsAmbient) == 'function' then
        D.inShell('ls:' .. ls, D.lsAmbient, members, player)
    elseif D and type(D.pick) == 'function' then
        local a = pick(members)
        local okL, line = pcall(D.pick, a, 'ls', { player = player and player:getName() })
        if okL and line then
            queueLine(a, ls, line, rnd(0, 5))
        end
    end
end

-----------------------------------
-- log in, log out, what happened
-----------------------------------
-- a bot logged in (bots.lua): it wears its pearl again (or finds it gone), weighs up a pearl it holds, and may say hello
function G.onLogin(bot)
    if not G.ready() then
        return
    end

    local id = bot:getID()
    if bot:getCharVar('[Bot]PearlWait') ~= 0 then
        waiting[id] = true -- (it is still thinking about one: G.reconsider, while its giver is on)
    end

    local ls = bot:getCharVar('[Bot]GivenLS')
    if ls ~= 0 then
        local okH, has = pcall(BotHasPearl, id, ls)
        if okH and has then
            pcall(BotEquipPearl, id, ls, 1)
        else
            -- the pearl is gone or broken (the linkshell broke up, or its holder broke the pearl)
            G.cameVia(bot, ls)
            bot:setCharVar('[Bot]GivenLS', 0)
            bot:setCharVar('[Bot]GivenBy', 0)
            local s = shell()
            if s and type(s.bodyLeftPearl) == 'function' then
                pcall(s.bodyLeftPearl, id, ls)
            end

            return
        end
    elseif bot:getCharVar('[Bot]PearlWait') == 0 then
        -- a pearl given before the rebuilt server, still in its bag: it weighs it up now, with the real player who wears
        -- that linkshell as the giver. Only one of a linkshell a real player wears now.
        local own = botShellId(id)
        for _, p in ipairs(pearlsOf(bot)) do
            local players = p.ls ~= own and playersOn(p.ls) or {}
            if #players > 0 then
                G.offered(bot, players[1]:getName(), true)
                break
            end
        end

        ls = bot:getCharVar('[Bot]GivenLS')
        if ls == 0 then
            return
        end
    else
        return
    end

    forget(ls)
    local players = playersOn(ls)
    local D = env.dialogue
    if #players > 0 and D and type(D.inShell) == 'function' and type(D.onBotLogin) == 'function' then
        D.inShell('ls:' .. ls, D.onBotLogin, bot, G.members(ls), players[1])
    end
end

-- a bot is about to log out (bots.lua xi.bots.beforeLogout)
function G.onBotLogout(bot)
    offers[bot:getID()] = nil
    local ls = bot:getCharVar('[Bot]GivenLS')
    forget(ls)
    local players = ls ~= 0 and playersOn(ls) or {}
    local D = env.dialogue
    if #players > 0 and D and type(D.inShell) == 'function' and type(D.onBotLogout) == 'function' then
        D.inShell('ls:' .. ls, D.onBotLogout, bot, G.members(ls), players[1])
    end
end

-- something happened to it (bots.lua diary): on a linkshell a real player wears, it may say so and the others react
function G.onBotEvent(bot, text)
    local ls = bot:getCharVar('[Bot]GivenLS')
    if ls == 0 or #playersOn(ls) == 0 then
        return false
    end

    local D = env.dialogue
    if D and type(D.inShell) == 'function' and type(D.onBotEvent) == 'function' then
        return D.inShell('ls:' .. ls, D.onBotEvent, bot, text, G.members(ls), 'gls' .. ls)
    end

    return false
end

-- you logged in: the members of the linkshells you wear say hi once they are on
function G.onPlayerLogin(player)
    hello[player:getID()] = now() + rnd(12, 25)
end
-----------------------------------
-- the Linkshell Concierges: now and then a bot looking for a linkshell takes a pearl of one a player listed
-----------------------------------
-- it leaves a linkshell it came to through a concierge: one place more there for the next one
function G.cameVia(bot, ls)
    if bot:getCharVar('[Bot]GivenVia') == 1 then
        bot:setCharVar('[Bot]GivenVia', 0)
        local n = GetServerVariable('[Bots]ConcJoin' .. ls) or 0
        SetServerVariable('[Bots]ConcJoin' .. ls, math.max(0, n - 1))
    end
end

-- the linkshells real players listed with a concierge: { [linkshell id] = listing }
local function playerListings()
    local out = {}
    if type(LoadLinkshellConciergeSlots) ~= 'function' then
        return out
    end

    for _, zone in ipairs(G.CONCIERGE_ZONES) do
        local ok, rows = pcall(LoadLinkshellConciergeSlots, zone)
        for _, row in ipairs(ok and type(rows) == 'table' and rows or {}) do
            local owner = tonumber(row.ownerCharId) or 0
            local ls = tonumber(row.linkshellid) or 0
            if owner ~= 0 and ls ~= 0 and not BotIsBot(owner) and row.name and row.name ~= '' and not out[ls] then
                out[ls] = row
            end
        end
    end

    return out
end

-- bots online looking for a linkshell: no pearl of a player's, not thinking one over, not a squad mate; mostly ones with
-- no bot linkshell of their own
local function lookingForOne()
    local out = {}
    for id, r in pairs(BotList and BotList() or {}) do
        local e = r.online and GetPlayerByID(id) or nil
        if e and e:getCharVar('[Bot]GivenLS') == 0 and e:getCharVar('[Bot]PearlWait') == 0 and not alwaysTakes(e) then
            local own = botShellId(id)
            if not (own and own ~= 0) or math.random() < G.CONCIERGE_SHELLED then
                out[#out + 1] = e
            end
        end
    end

    return out
end

-- a look at the listings: at most one bot takes a pearl. -> that bot, or nil
function G.conciergeLook()
    if not G.ready() then
        return nil
    end

    for ls, row in pairs(playerListings()) do
        local joined = GetServerVariable('[Bots]ConcJoin' .. ls) or 0
        local goal = math.max(1, tonumber(row.membersGoal) or 1)
        if joined < goal and math.random() < G.CONCIERGE_CHANCE then
            local bot = pick(lookingForOne())
            if bot then
                local okA, got = pcall(bot.addLinkpearl, bot, row.name, false)
                if okA and got and G.adopt(bot, nil, true, ls, 'concierge') then
                    bot:setCharVar('[Bot]GivenBy', tonumber(row.ownerCharId) or 0)
                    bot:setCharVar('[Bot]GivenVia', 1)
                    SetServerVariable('[Bots]ConcJoin' .. ls, joined + 1)
                    note(string.format('%s took a pearl of %s at a Linkshell Concierge (%d of %d wanted)', bot:getName(), row.name, joined + 1, goal))
                    return bot
                end
            end
        end
    end

    return nil
end

-----------------------------------
-- once a second (bots.lua xi.bots.onTick)
-----------------------------------
function G.tick(players)
    lastPlayers = players or {}
    local t = now()
    for i = #queue, 1, -1 do
        local q = queue[i]
        if t >= q.at then
            table.remove(queue, i)
            if q.to then
                if BotTell and online(q.botId) then
                    pcall(BotTell, q.botId, q.to, q.text)
                end
            else
                pcall(G.say, q.botId, q.ls, q.text)
            end
        end
    end

    for i = #followUps, 1, -1 do
        local f = followUps[i]
        if t >= f.at then
            table.remove(followUps, i)
            pcall(reply, f)
        end
    end

    -- (bots_ls.lua runs the dialogue's own queue; without it, this does)
    if not env.linkshells and env.dialogue and type(env.dialogue.tick) == 'function' then
        pcall(env.dialogue.tick)
    end

    if not G.ready() then
        return
    end

    -- the bots holding a pearl they are thinking about
    if t >= nextThink then
        nextThink = t + G.THINK_CHECK
        for id in pairs(waiting) do
            local bot = online(id) and GetPlayerByID(id) or nil
            if bot then
                local ok, err = pcall(G.reconsider, bot)
                if not ok then
                    note('a bot thinking about a pearl: ' .. tostring(err))
                end
            end
        end
    end

    -- the Linkshell Concierges
    if t >= nextConcierge then
        local first = nextConcierge == 0
        nextConcierge = t + rnd(G.CONCIERGE_EVERY[1], G.CONCIERGE_EVERY[2])
        if not first then -- (not right at server start: the bots log in first)
            local ok, err = pcall(G.conciergeLook)
            if not ok then
                note('the Linkshell Concierges: ' .. tostring(err))
            end
        end
    end

    local done = {}
    for _, player in ipairs(lastPlayers) do
        local w = worn(player:getID())
        local botShell = env.linkshells and type(env.linkshells.playerShellId) == 'function' and env.linkshells.playerShellId(player) or 0
        for _, ls in ipairs(w and { w.ls1, w.ls2 } or {}) do
            if ls ~= 0 and ls ~= botShell and not done[ls] then
                done[ls] = true
                local h = hello[player:getID()]
                if h and t >= h then
                    local members = G.members(ls)
                    local D = env.dialogue
                    if #members > 0 and D and type(D.inShell) == 'function' and type(D.onPlayerLogin) == 'function' then
                        D.inShell('ls:' .. ls, D.onPlayerLogin, player, members, 0)
                        nextTalk[ls] = math.max(nextTalk[ls] or 0, t + 90)
                    end
                end

                nextTalk[ls] = nextTalk[ls] or (t + rnd(30, 90))
                if t >= nextTalk[ls] then
                    nextTalk[ls] = t + rnd(G.TALK_EVERY[1], G.TALK_EVERY[2])
                    local ok, err = pcall(moment, ls, player)
                    if not ok then
                        note('a moment on a linkshell: ' .. tostring(err))
                    end
                end
            end
        end

        if hello[player:getID()] and t >= hello[player:getID()] then
            hello[player:getID()] = nil
        end
    end
end

function G.setup(t)
    env = t or {}
    xi.bots.onPearlOffer = beforeTrade
end

-- for the tests
G._reset = function()
    queue, followUps, nextTalk, hello, names, membersAt, lastPlayers, waiting, nextThink, warned = {}, {}, {}, {}, {}, {}, {}, {}, 0, false
    nextConcierge = 0
end
G._queue = function()
    return queue
end
G._followUps = function()
    return followUps
end
G._waiting = function()
    return waiting
end
G._conciergeAt = function(t)
    nextConcierge = t
end

return G
