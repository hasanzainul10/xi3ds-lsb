-----------------------------------
-- Bot players: ask a bot about its jobs, and ask it to change job, in plain words (handoff L8).
-- Loads after bot_job_request.lua (provides xi.botJob: the job rules), both listed in modules/init.txt.
-- Mode: bots_live.lua L.FEATURES.jobtalk ('off' / 'watch' / 'on'; watch logs what it would do and lets the line through).
--
-- By /tell, or in party chat with the bot's name in the line ("Nanaya, can you switch to whm?"):
--   "what jobs do you have?" / "what jobs do you like?" / "do you play whm?"   -> answered from its real jobs
--   "can you change to whm/rdm?" / "switch to blm" / "could you be our red mage please"
--                                                -> it decides; changes, or says when (see the rules below)
--   "yes" / "no"                                 -> answers its question ("want me on whm?", "still want it?")
-- Who agrees: friends (friend list, or 25+ friendship points) to any job they have; strangers must be in your party, and
-- agree to a job they like, or one levelled close to their main (half the time, the same answer for a while).
-- The job rules are xi.botJob's (the same for !botjob): only in a town or at a Nomad Moogle (asked elsewhere, it says
-- yes and changes when it gets there; a bot in the asker's party asks first and goes to town for it), not while it or
-- its party fights, never in a battlefield, one change per 15 s (a later one is queued). "go shopping" / "get better
-- gear": its town gear check (in town at once; in the field it asks, then goes).
-- Against misreading chat: it acts only on a clear request ("can/could/would you...", "please", "switch to ..." at the
-- start, "be our/a ..."); anything less clear gets a question ("want me on whm?") and needs a yes. A job far below your
-- level ("my rdm is only 9, still want it?") also needs a yes.
--
-- How it talks, as bots already do (bots_chat.lua / bots_dialogue.lua):
--   * The DECISION is made here, in code: the AI can't change jobs and must never promise it.
--   * AI chatter on (crowds_config chat_ai = true): when something happened or was agreed (switched, will switch in
--     town, declined, went back), it goes in the bot's diary like its other events, then the line goes on to the normal
--     chat, so the model answers in the bot's voice and remembers it. Questions, its own questions and confirmations
--     get the written line (a question is not a life event; the diary also feeds bots_story's life story).
--   * AI chatter off: a written line in the bot's persona register (polite / casual / terse, D.persona).
--   * Both: a typing delay like bots_chat (2 s minimum, 7 characters a second).
--   * A party line a squad mate already took as a request (xi.v2.party.lineTaken) is left alone, as bots.lua does.
-- Logs: grep "[bots-live] jobtalk".
-----------------------------------
local L = require('modules/custom/lua/bots_live')
require('modules/custom/v2/party') -- (Squadmates V2) xi.v2.party: the squad's shared party services, the only way in
if L.jobtalkInstalled then
    return
end

L.FEATURES.jobtalk = L.FEATURES.jobtalk or 'on'
if
    type(xi.bots) ~= 'table' or
    type(xi.bots.onTell) ~= 'function' or
    type(xi.botJob) ~= 'table' or
    type(xi.botJob.request) ~= 'function'
then
    L.log('jobtalk', 'xi.bots.onTell or xi.botJob.request (bot_job_request.lua) missing: jobtalk not installed')
    return
end

L.jobtalkInstalled = true
local api = xi.botJob
local TYPE_CPS = 14       -- (2026-12-02, the user: about half bots_chat.lua's typing time; a request, not small talk)
local CONFIRM_FOR = 90    -- seconds a "want me on whm?" stays open
local LOW_GAP = 10        -- a job this many levels below yours needs a yes

-- ---- understanding the line --------------------------------------------------------------------------------------
-- (2026-12-02 review: whole words only, so "monkey" stays a monkey; plurals; "blk mage"; a bare colour after a change
-- verb: "go red", "as white")
local FULL = {
    { '%f[%a]puppet ?masters?%f[%A]', 'pup' }, { '%f[%a]beast ?masters?%f[%A]', 'bst' }, { '%f[%a]dark ?knights?%f[%A]', 'drk' },
    { '%f[%a]white ?mages?%f[%A]', 'whm' }, { '%f[%a]bla?c?k ?mages?%f[%A]', 'blm' }, { '%f[%a]red ?mages?%f[%A]', 'rdm' },
    { '%f[%a]blue ?mages?%f[%A]', 'blu' }, { '%f[%a]summoners?%f[%A]', 'smn' }, { '%f[%a]samurais?%f[%A]', 'sam' },
    { '%f[%a]paladins?%f[%A]', 'pld' }, { '%f[%a]warriors?%f[%A]', 'war' }, { '%f[%a]warr%f[%A]', 'war' },
    { '%f[%a]dragoons?%f[%A]', 'drg' }, { '%f[%a]corsairs?%f[%A]', 'cor' }, { '%f[%a]rangers?%f[%A]', 'rng' },
    { '%f[%a]ninjas?%f[%A]', 'nin' }, { '%f[%a]thie[fv]e?s?%f[%A]', 'thf' }, { '%f[%a]monks?%f[%A]', 'mnk' },
    { '%f[%a]bards?%f[%A]', 'brd' },
    { '%f[%a](go%s+)red%f[%A]', '%1rdm' }, { '%f[%a](go%s+)white%f[%A]', '%1whm' }, { '%f[%a](go%s+)black%f[%A]', '%1blm' },
    { '%f[%a](go%s+)blue%f[%A]', '%1blu' }, { '%f[%a](go%s+)beast%f[%A]', '%1bst' }, { '%f[%a](as%s+)beast%f[%A]', '%1bst' },
}
local ABBR =
{
    war = xi.job.WAR, mnk = xi.job.MNK, whm = xi.job.WHM, blm = xi.job.BLM, rdm = xi.job.RDM, thf = xi.job.THF,
    pld = xi.job.PLD, drk = xi.job.DRK, bst = xi.job.BST, brd = xi.job.BRD, rng = xi.job.RNG, sam = xi.job.SAM,
    nin = xi.job.NIN, drg = xi.job.DRG, smn = xi.job.SMN, blu = xi.job.BLU, cor = xi.job.COR, pup = xi.job.PUP,
}

local function normalize(text)
    local t = string.format(' %s ', (string.lower(text or ''):match('^%s*(.-)%s*$')))
    for _, f in ipairs(FULL) do
        t = t:gsub(f[1], f[2])
    end

    return t
end

local function jobsIn(t)
    local found = {}
    for word in t:gmatch('%a+') do
        -- ("whms", "rdms": a plural job)
        local j = ABBR[word] or (#word == 4 and word:sub(4) == 's' and ABBR[word:sub(1, 3)]) or nil
        if j then
            found[#found + 1] = j
        end
    end

    return found
end

-- ---- the player's words, cleaned (2026-12-02 review) ------------------------------------------------------------
-- lower case; apostrophes dropped ("don't" -> "dont"), then contractions and chat spellings spelled out ("dont" -> "do
-- not", "ill" -> "i will", "u" -> "you", "ya" / "yup" / "kk" / "ofc" / "np" / "nvm" / "plz" / "teh" ...); , . ; ! kept
-- as clause marks and ? as a question mark, other punctuation dropped (/ and + stay: "rdm/whm", "ring +1")
local SPELL = {
    dont = 'do not', doesnt = 'does not', didnt = 'did not', cant = 'can not', wont = 'will not', isnt = 'is not',
    im = 'i am', ill = 'i will', ive = 'i have', lets = 'let us', lemme = 'let me', imma = 'going to', gonna = 'going to',
    wanna = 'want to', u = 'you', ur = 'your', youre = 'you are', thats = 'thats', whats = 'what is', shouldnt = 'should not',
    wouldnt = 'would not', couldnt = 'could not', id = 'i would', oke = 'ok', nono = 'no', yy = 'yes', yesh = 'yes', ya = 'yes', yeh = 'yes', yah = 'yes', ye = 'yes', yea = 'yes', yeah = 'yes',
    yess = 'yes', yas = 'yes', yep = 'yes', yup = 'yes', ys = 'yes', yse = 'yes', y = 'yes', k = 'ok', kk = 'ok', okay = 'ok',
    okey = 'ok', oki = 'ok', okie = 'ok', okk = 'ok', ofc = 'of course', nw = 'no worries', np = 'no problem', nah = 'no',
    na = 'no', nop = 'no', nope = 'no', nty = 'no thanks', nm = 'never mind', nvm = 'never mind', goahead = 'go ahead',
    ahed = 'ahead', gogo = 'go ahead', aight = 'alright', ight = 'alright', aite = 'alright', shure = 'sure', sur = 'sure',
    pls = 'please', plz = 'please', pleas = 'please', plox = 'please', teh = 'the', thx = 'thanks', ty = 'thanks',
    tnx = 'thanks', rool = 'roll', lott = 'lot', chnage = 'change', cahnge = 'change', chagne = 'change', chnge = 'change',
    swich = 'switch', swtich = 'switch', swithc = 'switch',
    -- (2026-12-02 chat replay) negation typos must stay negations ("dnt lot" read as a bare "lot" = yes)
    dnt = 'do not', dotn = 'do not', donot = 'do not', dnot = 'do not', doont = 'do not', didint = 'did not',
    rol = 'roll', rolll = 'roll', lto = 'lot', yh = 'yes', ahaed = 'ahead', ahea = 'ahead', fot = 'for',
    every1 = 'everyone', evry = 'every', everone = 'everyone', ['4'] = 'for',
}

local function clean(text)
    local t = string.lower(tostring(text or '')):gsub('\226\128\153', "'"):gsub("'", '')
    t = t:gsub('[,%.;!]+', ' , '):gsub('%?+', ' ? '):gsub('[^%w%s,%?/%+]', ' ')
    local words = {}
    for w in t:gmatch('%S+') do
        words[#words + 1] = w
    end

    local out = {}
    for i, w in ipairs(words) do
        -- a stretched answer word: "nooo", "yesss", "okayy", "yeahh"
        local short, prev = {}, nil
        for ch in w:gmatch('.') do
            if ch ~= prev then
                short[#short + 1] = ch
            end

            prev = ch
        end

        short = table.concat(short)
        if short ~= w and (short == 'no' or short == 'yes' or short == 'okay' or short == 'ok' or short == 'yeah' or short == 'ya' or
            short == 'yep' or short == 'yup' or short == 'nah' or short == 'nope' or short == 'sure') then
            w = short
        end

        if w == 'n' then
            out[#out + 1] = #words == 1 and 'no' or 'and' -- ("n" alone: no; "yotri n grunug": and)
        else
            out[#out + 1] = SPELL[w] or w
        end
    end

    t = ' ' .. table.concat(out, ' ') .. ' '
    return (t:gsub(' loot it ', ' lot it '):gsub(' loot on ', ' lot on '))
end

-- ---- answers: yes, no, "all of you roll" (2026-12-02 review) ------------------------------------------------------
-- The line is read as a set of signals: one clear kind is the answer; yes and no together is "unclear" (the bot asks).
-- Phrases are matched longest first and use up their words, so "i will take it" is a no and never also a "take it".
-- x = not an answer at all ("thanks a lot", "no idea", "take it easy"). Single words have their own rules below.
local ANSWERS = {
    -- (2026-12-02 chat replay) either way: sarcasm, "let's roll" (let's go?), "whoever needs it more" (bots can't judge),
    -- "the next one" (a future drop): the bot asks "yes or no?"
    u = { 'yeah right', 'yes right', 'sure buddy', 'sure pal', 'lets roll', 'let us roll', 'whoever needs it more',
        'who needs it more', 'who needs it most', 'after me', 'after i', 'next one', 'next time', 'the next one', 'idk',
        'i do not know', 'not sure', 'dunno' },
    x = { 'a lot', 'lots', 'parking lot', 'big lot', 'no idea', 'no more', 'mine is', 'mine was', 'mine broke',
        'for me it', 'want it to', 'take it easy', 'take it slow', 'take it back', 'take it off', 'take it out', 'grab it later',
        'let us go', 'go ahead and pull', 'go ahead and go', 'wait for', 'wait up', 'wait here', 'wait a sec' },
    n = { 'i want it', 'i need it', 'i want that', 'i need that', 'i want this', 'i need this', 'i will take it', 'i will take that',
        'i will take the', 'i will grab it', 'i will grab that', 'i will lot', 'i will roll', 'i will need', 'i am lotting',
        'i am rolling', 'i am taking', 'i lot', 'i roll', 'i take it', 'i take that', 'i got it', 'i have it', 'let me lot',
        'let me roll', 'let me take', 'let me have', 'let me grab', 'my lot', 'i want to lot', 'i want to roll', 'going to lot',
        'going to roll', 'do not lot', 'do not roll', 'do not take', 'do not grab', 'do not', 'no lot', 'no roll', 'no need',
        'never', 'stop', 'wait', 'hold on', 'hold up', 'not yet', 'not now', 'maybe later', 'later', 'leave it', 'cancel',
        'never mind', 'no thanks', 'no thank you', 'dibs', 'its mine', 'it is mine', 'thats mine', 'that is mine',
        'mine please', 'not you', 'no way', 'absolutely not', 'definitely not', 'certainly not', 'of course not',
        'sure not', 'neither', 'none', 'nobody', 'neither of you', 'none of you',
        'not really', 'i am taking it', 'not this time', 'no lotting', 'you already have one', 'you have one', 'nobody lot',
        'nobody roll', 'no one lot', 'no one roll', 'nobody take', 'should not lot', 'should not roll', 'should not take',
        'not lot', 'not roll', 'i would like to', 'i would like', 'like to lot', 'like to roll', 'going to take', 'going to grab',
        'i will have it', 'can not have it', 'can not have that', 'can not have', 'can not lot', 'can not roll', 'can not take',
        'may not have it', 'not have it', 'i would like to roll', 'i would like to lot', 'i would like to take', 'i would like to have',
        'i would like it' },
    -- (2026-12-02 review) "I don't need it": a yes to a loot ask ("can I lot?"), a no to anything else ("want me on
    -- whm?" - "nah, i'm good")
    l = { 'i pass', 'i will pass', 'not for me', 'nothing for me', 'i do not need it', 'i do not want it', 'i do not need that',
        'i do not want that', 'do not need it', 'do not want it', 'not me', 'i am good', 'i am fine', 'i am ok', 'i have one',
        'i have one already', 'i already have one', 'useless for me', 'no use for me',
        -- (2026-12-02 chat replay) more ways to say "I don't need it"
        'not interested', 'i will not use it', 'will not use it', 'does not matter to me', 'does not matter', 'got one already',
        'i got one', 'trash for me', 'its trash', 'i not need', 'i no need', 'for me not', 'i do not use' },
    -- (2026-12-02 review 2) "stay": a no to "should I go to town?", not an answer to a loot ask (it is also an order)
    q = { 'stay', 'stay here', 'you can stay' },
    -- softeners: "it's fine", "that's ok" - a yes to a loot ask, a no to anything else ("no, that's ok")
    s = { 'your fine', 'your good', 'your ok', 'its fine', 'it is fine', 'thats ok', 'that is ok', 'its ok', 'it is ok', 'you are fine', 'you are good', 'all good',
        'thats fine', 'that is fine', 'its alright', 'it is alright' },
    y = { 'go for it', 'you can have it', 'i do not mind', 'do not mind', 'i do not care', 'do not care', 'have it',
        'gets it', 'give it to', 'can have it', 'its all yours',
        'you can have that', 'you can have', 'you can take it', 'you take it', 'you take that', 'you lot', 'you roll',
        'you can lot', 'you can roll', 'you may', 'you can', 'take it', 'take that', 'grab it', 'lot it', 'roll it',
        'lot on it', 'roll on it', 'lot for it', 'roll for it', 'its yours', 'it is yours', 'all yours', 'be my guest',
        'of course', 'why not', 'no problem', 'no prob', 'no worries', 'not at all', 'sounds good', 'please do', 'do it',
        'sure thing', 'yes please', 'go ahead',
        -- (2026-12-02 chat replay) idioms, ESL, a "no" that means yes
        'go nuts', 'knock yourself out', 'up to you', 'no objection', 'no complaints', 'no problema', 'is for you', 'is yours',
        'is your', 'please you take', 'take you', 'is ok for me', 'ok for me', 'fine by me', 'fine with me' },
    a = { 'yes both', 'both ok', 'you guys roll', 'you two roll', 'roll off', 'sort it out', 'all need', 'everyone need', 'everybody need', 'need lot', 'if you need', 'if you want', 'everyone lot',
        'everyone roll', 'everybody lot', 'everybody roll', 'all lot', 'all roll', 'whoever needs', 'whoever wants',
        'roll if', 'lot if', 'need roll', 'both lot', 'both roll', 'you both', 'all of you', 'both of you', 'free lot',
        'everyone can lot', 'everyone can roll' },
}
local PHRASES = {}
for kind, list in pairs(ANSWERS) do
    for _, ph in ipairs(list) do
        local n = 0
        for _ in ph:gmatch('%S+') do
            n = n + 1
        end

        PHRASES[#PHRASES + 1] = { text = ph, kind = kind, n = n }
    end
end

table.sort(PHRASES, function(a, b)
    if a.n ~= b.n then
        return a.n > b.n
    end

    -- (equal length: "not an answer" first, then a no: "pls dont" is "please do not", never "please do")
    local order = { u = 0, x = 1, n = 2, q = 3, a = 4, l = 5, s = 6, y = 7 }
    return order[a.kind] < order[b.kind]
end)

-- loot words: a go-ahead to "can I lot?", but no answer at all to a job or trip question ("grunek take it" must not send
-- grunek to town)
local LOOT_GO = { ['take it'] = true, ['take that'] = true, ['grab it'] = true, ['lot it'] = true, ['roll it'] = true,
    ['lot on it'] = true, ['roll on it'] = true, ['lot for it'] = true, ['roll for it'] = true, ['its yours'] = true,
    ['it is yours'] = true, ['all yours'] = true, ['its all yours'] = true, ['you can have it'] = true, ['you can have that'] = true,
    ['you can have'] = true, ['you can take it'] = true, ['you take it'] = true, ['you take that'] = true, ['you lot'] = true,
    ['you roll'] = true, ['you can lot'] = true, ['you can roll'] = true, ['have it'] = true, ['gets it'] = true,
    ['give it to'] = true, ['can have it'] = true, ['up to you'] = true }

local YES_WORDS = { yes = true, ok = true, sure = true, alright = true, fine = true, absolutely = true, definitely = true,
    please = true, certainly = true, gladly = true }
local AFTER_YES = { please = true, sure = true, you = true, lot = true, roll = true, take = true, its = true,
    ['do'] = true, ['then'] = true, thanks = true, ok = true, yes = true, grab = true, fine = true, alright = true, ['and'] = true }
local AFTER_NO = { thanks = true, thank = true, i = true, its = true, it = true, that = true, sorry = true, please = true,
    lol = true, haha = true, lmao = true, xd = true, p = true, sir = true, man = true, dude = true, way = true,
    ['not'] = true, ['do'] = true, you = true, mine = true, wait = true, need = true, lot = true, roll = true, take = true,
    ['and'] = true, no = true }
local NOT_BEFORE_LOT = { a = true, big = true, parking = true, my = true, the = true, i = true, will = true, to = true, me = true,
    ['not'] = true, no = true, ['do'] = true, am = true, can = true, could = true, should = true, need = true, both = true,
    all = true, everyone = true, everybody = true, you = true, nobody = true, one = true, anyone = true, like = true }
local GO_AHEAD_TAIL = { please = true, ['then'] = true, yes = true, ok = true, sure = true, ['and'] = true, lot = true, roll = true,
    it = true, on = true, ['for'] = true, take = true, its = true, yours = true, you = true, can = true, have = true,
    thanks = true, [','] = true, lol = true, haha = true, man = true, dude = true, bro = true, buddy = true }

-- ctx: 'loot' (an ask to lot; the default) or 'other' (a job, trip, shop or favorite question)
local function answerOf(c, ctx)
    ctx = ctx or 'loot'
    local words = {}
    for w in c:gmatch('%S+') do
        words[#words + 1] = w
    end

    local used, signals = {}, {}
    local lootWords = false
    local function at(i, n)
        for k = i, i + n - 1 do
            if used[k] then
                return false
            end
        end

        return true
    end

    for _, ph in ipairs(PHRASES) do
        local pw = {}
        for w in ph.text:gmatch('%S+') do
            pw[#pw + 1] = w
        end

        for i = 1, #words - ph.n + 1 do
            local hit = at(i, ph.n)
            for k = 1, ph.n do
                hit = hit and words[i + k - 1] == pw[k]
            end

            if hit and ph.text == 'go ahead' then
                -- "go ahead" alone, or followed by "and lot", "please"...: not "go ahead and pull"
                for k = i + 2, #words do
                    hit = hit and GO_AHEAD_TAIL[words[k]] == true
                end
            end

            if hit then
                for k = i, i + ph.n - 1 do
                    used[k] = true
                end

                local kind = ph.kind
                if (kind == 'y' or kind == 'l' or kind == 's' or kind == 'a') and words[i + ph.n] == 'not' then
                    kind = 'n'
                    used[i + ph.n] = true
                elseif kind == 'l' and words[i - 1] == 'you' then
                    kind = 'n' -- ("you don't need it")
                end

                if kind == 'y' and LOOT_GO[ph.text] and ctx ~= 'loot' then
                    kind = 'x'
                    lootWords = true -- ("sure take it" to a job question: the player may mean another question)
                end

                if kind ~= 'x' then
                    signals[#signals + 1] = { at = i, kind = kind }
                end
            end
        end
    end

    local wordCount = 0
    for _, w in ipairs(words) do
        if w:find('%a') then
            wordCount = wordCount + 1
        end
    end

    for i, w in ipairs(words) do
        if not used[i] then
            local nextW, prevW = words[i + 1], words[i - 1]
            local endish = nextW == nil or nextW == ','
            -- ("please" alone is a yes; at the end of a request it is only manners: "get some new gear please")
            -- ("please" alone is a yes; "cure pls", "get some new gear please": a request, not an answer)
            if YES_WORDS[w] and (w ~= 'please' or wordCount == 1) and (wordCount <= 3 or endish or AFTER_YES[nextW]) then
                -- ("no thanks, ok", "nah fine": after a no, a lone ok / fine is not a yes to a job question)
                signals[#signals + 1] = { at = i, kind = 'y' }
            elseif w == 'no' and (endish or AFTER_NO[nextW]) then
                signals[#signals + 1] = { at = i, kind = 'n' }
            elseif ctx == 'loot' and (w == 'lot' or w == 'roll') and (endish or nextW == 'please' or nextW == 'thanks') and not NOT_BEFORE_LOT[prevW or ''] then
                signals[#signals + 1] = { at = i, kind = 'y' } -- ("yotri lot", "roll pls")
            elseif w == 'pass' and prevW ~= 'i' then
                -- "pass" alone to "can I lot?": the player passes, take it; "grunek pass": that bot stays out
                signals[#signals + 1] = { at = i, kind = (ctx == 'loot' and wordCount == 1) and 'y' or 'n' }
            elseif (w == 'mine' and wordCount <= 2) or (w == 'me' and prevW == 'for' and wordCount <= 3) or (w == 'me' and wordCount == 1) then
                signals[#signals + 1] = { at = i, kind = 'n' }
            end
        end
    end

    -- (2026-12-02, the user: players don't always write well, English may be a second language - no subtle readings) one
    -- clear kind of answer is acted on; yes and no in the same line ("no, go ahead", "ok but don't") is unclear: the bot
    -- asks "was that a yes or a no?"
    local has = {}
    for _, sg in ipairs(signals) do
        local k = sg.kind
        if k == 'l' or k == 's' then
            k = ctx == 'loot' and 'y' or 'n'
        elseif k == 'q' then
            k = ctx == 'loot' and 'x' or 'n'
        end

        has[k] = true
    end

    -- (2026-12-02 chat replay) "sure, but pull first": a yes with a condition is no plain yes; "yes lot it" to a job
    -- question: the player may be answering another question
    if has.y and c:find('%f[%a]but%f[%A]') then
        has.u = true
    end

    if ctx ~= 'loot' and (has.y or has.a) and (lootWords or c:find('%f[%a]lots?%f[%A]') or c:find('%f[%a]roll%f[%A]') or c:find('%f[%a]loot%f[%A]')) then
        has.u = true
    end

    if has.u or (has.n and (has.y or has.a)) then
        return 'unclear'
    elseif has.a then
        return 'alllot' -- ("yes, all need lot")
    elseif has.y then
        return 'yes'
    elseif has.n then
        return 'no'
    end

    return nil
end

-- a line about the player's own plans, or a negated one ("i will change to whm", "let me buy gear", "please don't
-- switch"): never a request to the bot
local function notARequest(c)
    if c:find(' not ') or c:find(' never ') or c:find(' no need ') then
        return true
    end

    local first = c:match('^ (%a+)')
    if first == 'i' or first == 'we' then
        return not (c:find('^ i need you') or c:find('^ i want you') or c:find('^ i would like you') or c:find('^ we need you') or
            c:find('^ we need a') or c:find('^ we need an'))
    end

    -- the player's own plans anywhere in the line: "yes, i am going to change to whm", "ok i will go whm"
    for _, v in ipairs({ 'will', 'am', 'might', 'may', 'plan', 'think', 'guess', 'switched', 'changed', 'play', 'played' }) do
        if c:find(' i ' .. v .. ' ') then
            return true
        end
    end

    return c:find('^ let me ') ~= nil or c:find('^ let us ') ~= nil
end

-- how many job requests a piece of text holds: 0, 1 (one job, or main/sub written as "thf/mnk"), or 99 (several)
local function requests(text)
    local t = normalize(text)
    local js = jobsIn(t)
    if #js <= 1 then
        return #js
    elseif #js == 2 then
        for a, b in t:gmatch('(%a+)%s*/%s*(%a+)') do
            if ABBR[a] and ABBR[b] then
                return 1
            end
        end
    end

    return 99
end

local function has(t, ...)
    for _, p in ipairs({ ... }) do
        if t:find(p) then
            return true
        end
    end

    return false
end

-- (2026-12-02) "celesdeaulois lot on the empress hairpin": the words after the verb name a drop. Lot/roll are plain;
-- take/grab only count when an item in the pool matches. Returns the item words and whether the verb was plain.
local function lotRequest(text)
    local raw = string.format(' %s ', string.lower(text or ''))

    for _, p in ipairs({ '%f[%a]lot%s+on%s+(.+)', '%f[%a]lot%s+for%s+(.+)', '%f[%a]lot%s+the%s+(.+)', '%f[%a]roll%s+on%s+(.+)' }) do
        local item = raw:match(p)
        -- ("thanks a lot for the help": "a lot" is no request)
        if item and not raw:find('%f[%a]a%s+lot%s+[of]') then
            return item, true
        end
    end

    -- ("celes lot hairpin", "roll empress hairpin": only when the words name a drop - lotFor checks the pool)
    for _, p in ipairs({ '%f[%a]take%s+the%s+(.+)', '%f[%a]grab%s+the%s+(.+)' }) do
        local item = raw:match(p)
        if item then
            return item, false
        end
    end

    -- ("celes lot hairpin", "roll empress hairpin": only with item words after it, never "a lot", "parking lot", "roll call"
    -- read as an answer; lotFor checks the words name a drop in the pool)
    if not raw:find('%f[%a]a%s+lot%f[%A]') and not raw:find('%f[%a]parking%s+lot%f[%A]') and not raw:find('%f[%a]big%s+lot%f[%A]') then
        for _, p in ipairs({ '%f[%a]lot%s+(%a.*)', '%f[%a]roll%s+(%a.*)' }) do
            local item = raw:match(p)
            if item and item:find('%a%a') then
                return item, false, true
            end
        end
    end
end

-- (2026-12-02 play test, the user) a line about the treasure pool, to the whole party:
--   "who wants the cassie earring?", "anyone need X?", "who wants the loot?"   -> 'poolask', item words ('' = everything)
--   "everyone roll on X", "lot on X if you need it", "need roll on X", "anyone need X lot"
--                                                                                -> 'poolroll', item words, 'need' / 'want'
-- Plain keywords: a group word (who, anyone, everyone, all, need) and want / need / lot / roll. The other words name
-- the item. A roll with no item named ("all need lot") is no pool line: it answers the bots' own questions.
local GROUP_WORDS = { who = true, whoever = true, anyone = true, anybody = true, everyone = true, everybody = true, all = true,
    someone = true, somebody = true, ['any'] = true, need = true, needs = true, everything = true }
-- (2026-12-02, the user: "need roll all", "roll everything" to move on quickly) after the verb: the whole pool. ("all
-- need lot", with "all" before the verb, stays the answer to the bots' questions.)
local POOL_EVERY = { everything = true, all = true, loot = true, drops = true, items = true, stuff = true }
local ASK_WORDS = { who = true, whoever = true, anyone = true, anybody = true, someone = true, somebody = true, ['any'] = true }
local POOL_WORDS = { who = true, whoever = true, anyone = true, anybody = true, everyone = true, everybody = true, all = true,
    someone = true, somebody = true, ['any'] = true, one = true, need = true, needs = true, want = true, wants = true, lot = true,
    lots = true, roll = true, rolls = true, on = true, ['for'] = true, ['if'] = true, you = true, it = true, does = true, ['do'] = true,
    can = true, should = true, ['and'] = true, ['or'] = true, go = true, ahead = true, please = true, pls = true, plz = true, of = true,
    guys = true, ['then'] = true, still = true, here = true, to = true, this = true, these = true, those = true, them = true,
    the = true, a = true, an = true, that = true, us = true, your = true, ok = true, okay = true, k = true, now = true,
    thanks = true, thx = true, ty = true, so = true }
local POOL_ALL = { loot = true, drops = true, drop = true, items = true, item = true, anything = true, stuff = true,
    something = true, pool = true, treasure = true, everything = true }

local function poolLine(c)
    local ws, group, verb, ask, wantW, needW, every = {}, false, false, false, false, false, false
    for w in c:gmatch('%a+') do
        local prev = ws[#ws]
        ws[#ws + 1] = w
        group = group or GROUP_WORDS[w] == true
        ask = ask or ASK_WORDS[w] == true
        every = every or (verb and POOL_EVERY[w] == true) or w == 'everything'
        -- ("thanks a lot everyone": no roll)
        verb = verb or ((w == 'lot' or w == 'roll' or w == 'lots' or w == 'rolls') and prev ~= 'a' and prev ~= 'big' and prev ~= 'parking')
        wantW = wantW or w == 'want' or w == 'wants'
        needW = needW or w == 'need' or w == 'needs'
    end

    if not group or not (verb or wantW or needW) then
        return nil
    end

    local rest = {}
    for _, w in ipairs(ws) do
        if not POOL_WORDS[w] and not POOL_ALL[w] then
            rest[#rest + 1] = w
        end
    end

    local item = table.concat(rest, ' ')
    -- (2026-12-02 session A2) "need all", "need everything": shorthand for need roll on everything
    if not verb and not ask and needW and item == '' and (c:find('%f[%a]need%s+all%f[%A]') or c:find('%f[%a]need%s+everything%f[%A]')) then
        return 'poolroll', '*', 'need', true
    end

    if verb then
        if item == '' and every then
            return 'poolroll', '*', (needW and not wantW) and 'need' or 'want', true
        elseif item == '' then
            return nil
        end

        -- explicit: "lot on / roll for / lot the X" ("everyone ready to roll?" names no drop: if nothing in the pool
        -- matches, it is ordinary chat)
        local explicit = c:find('%f[%a]lots?%s+on%f[%A]') or c:find('%f[%a]rolls?%s+on%f[%A]') or c:find('%f[%a]lots?%s+for%f[%A]') or
            c:find('%f[%a]rolls?%s+for%f[%A]') or c:find('%f[%a]lots?%s+the%f[%A]') or c:find('%f[%a]rolls?%s+the%f[%A]')
        return 'poolroll', item, (needW and not wantW) and 'need' or 'want', explicit ~= nil
    elseif ask then
        return 'poolask', item
    end
end

-- kind, main, sub, clear (true when it is plainly a request)
local LOOT_FILLER = { the = true, it = true, that = true, this = true, one = true, please = true, pls = true, plz = true,
    sure = true, go = true, ahead = true }

-- words that name no item in a lot request ("lot on it please", "roll on it if you want")
local LOOT_FILLER_EARLY = { the = true, it = true, that = true, this = true, one = true, please = true, pls = true, plz = true,
    sure = true, go = true, ahead = true, ['if'] = true, you = true, want = true, need = true, can = true, use = true, ok = true,
    now = true, ['then'] = true, too = true, also = true, guys = true, thanks = true, ['for'] = true, me = true, ya = true,
    yes = true, all = true, both = true, everyone = true, everybody = true, off = true, call = true }

-- upstream's party orders and spell requests (bots.lua partyOrder): never an answer, and never taken over (2026-12-04 review)
local ORDER_WORDS = { follow = true, stay = true, attack = true, stop = true, release = true, assist = true, come = true,
    heal = true, rest = true, cure = true, protect = true, shell = true, haste = true, raise = true, refresh = true,
    regen = true, sneak = true, invis = true, invisible = true, warp = true, buff = true, buffs = true }

local function intentCore(text, ctx)
    local c = clean(text)
    local question = c:find('?', 1, true) ~= nil
    local wordCount = 0
    for _ in c:gmatch('%a+') do
        wordCount = wordCount + 1
    end

    -- (2026-12-02, the user; 2026-12-02 review) an answer to a bot's question: yes / no / "all of you roll". Not a
    -- question ("do you have it?"), not a long line, no job named ("ok whm is fine" is about jobs)
    -- (2026-12-02 review 2) a party order or a spell request is never an answer ("stop", "stay", "follow", "cure pls")
    local first = c:match('^ (%a+)')
    if ORDER_WORDS[first] and wordCount <= 2 and not (first == 'stay' and ctx == 'other') then
        return nil
    end

    -- (2026-12-02 session A) a lot request naming an item is read before the answers: "roll on the hairpin if you want
    -- it" is a request, not "if you want" (all roll)
    if not question and not (notARequest(c) or c:find(' nobody ') or c:find(' no one ')) then
        local early, earlyPlain = lotRequest(c)
        if early then
            local named = false
            for w in string.lower(early):gmatch('%a+') do
                named = named or not (LOOT_FILLER_EARLY[w] or false)
            end

            if named then
                return 'lotfor', early, nil, earlyPlain
            end
        end
    end

    if not question and wordCount <= 10 and #jobsIn(normalize(c)) == 0 then
        local answer = answerOf(c, ctx)
        if answer then
            return answer
        end
    end

    text = c
    -- (2026-12-02 review 2) "nobody lot on the X", "did you lot on the X?", "i will lot on the X": no request to a bot
    local lotItem, plain, bareVerb
    if not (notARequest(c) or c:find(' nobody ') or c:find(' no one ') or c:find(' did you ') or c:find(' have you ')) then
        lotItem, plain, bareVerb = lotRequest(text)
    end

    if lotItem and question and not c:find(' can you ') and not c:find(' could you ') and not c:find(' will you ') then
        lotItem = nil -- ("can i lot on it?": a question, not an order)
    end

    if lotItem then
        -- ("lot on it": no item named, the answer to its question)
        local named = false
        for w in string.lower(lotItem):gmatch('%a+') do
            named = named or not LOOT_FILLER[w]
        end

        if not named then
            if bareVerb then
                return nil -- ("lot ok": no item, and no "lot on it" either)
            end

            return not question and 'yes' or nil
        end

        return 'lotfor', lotItem, nil, plain
    end

    -- (2026-12-02) "what spells do you need?", "are you missing spells?", "need spells?", "any spells you need?",
    -- "which spells don't you have?", "do you have all your spells?", "what spells can you learn?"; songs, ninjutsu
    -- ("ninjitsu", "ninja spells"), magic and scrolls the same way
    local low = string.format(' %s ', string.lower(text or ''))
    local magicWord = low:find('%f[%a]spells?%f[%A]') or low:find('%f[%a]songs?%f[%A]') or low:find('%f[%a]ninj[ui]tsu') or
        low:find('%f[%a]magic%f[%A]') or low:find('%f[%a]scrolls?%f[%A]')
    if
        magicWord and
        has(low, 'need', 'missing', 'miss ', 'lack', 'don.?t have', 'do not have', 'have all', 'got all', 'learn', 'want',
            'without', 'short on', 'which ', 'what ', 'any ')
    then
        return 'spells'
    end

    local t = normalize(text)
    local js = jobsIn(t)
    -- (2026-12-04, the user) no reading of vague instructions such as "go back to your usual job": a player names the
    -- job ("switch to mnk"), or uses !botjob <Name> release; a bot also goes back by itself when it leaves the party

    -- (2026-12-02 review) the player's own plans and negated lines are no requests to a bot
    if notARequest(c) then
        if #js > 0 and has(t, 'do you have', 'do you play', 'got any', 'is your') then
            return 'has', js[1]
        end

        if t:find('%f[%a]jobs?%f[%A]') and has(t, 'what', 'which', '%?', 'tell me', 'list') then
            return 'jobs'
        end

        return nil
    end

    -- (D1) favorite jobs: "make whm your focus", "focus on whm", "add rdm to your favorites", "favorite rdm",
    -- "drop pld from your favorites", "stop playing pld". (2026-12-02 test: "yotri drop monk" and "quit monk" were not
    -- understood though the bot itself says "drop") A verb right before the job is enough; the bot always asks first.
    if #js == 1 then
        local function verbJob(patterns)
            for _, pat in ipairs(patterns) do
                local w = t:match(pat)
                if w and ABBR[w] then
                    return true
                end
            end

            return false
        end

        if verbJob({ '%f[%a]drop%s+(%a+)', '%f[%a]remove%s+(%a+)', '%f[%a]quit%s+(%a+)', '%f[%a]give%s+up%s+(%a+)',
            '%f[%a]stop%s+playing%s+(%a+)', '%f[%a]no%s+more%s+(%a+)', '%f[%a]forget%s+(%a+)' }) then
            return 'favdrop', js[1]
        end

        if verbJob({ '%f[%a]focus%s+on%s+(%a+)', '%f[%a]make%s+(%a+)%s+your%s+focus', '%f[%a]focus%s+(%a+)' }) then
            return 'favfocus', js[1]
        end

        if verbJob({ '%f[%a]add%s+(%a+)', '%f[%a]favou?rite%s+(%a+)', '%f[%a]collect%s+(%a+)' }) then
            return 'favadd', js[1]
        end

        if has(t, 'focus on', 'your focus', 'main focus', 'focus job') then
            return 'favfocus', js[1]
        end

        if has(t, 'favou?rite', '%f[%a]favs?%f[%A]') then
            if has(t, 'drop', 'remove', 'take', 'no longer', 'not a ', 'off your', 'out of') then
                return 'favdrop', js[1]
            end

            if has(t, 'add', 'make', 'put', 'new', 'one of') then
                return 'favadd', js[1]
            end
        end

        if has(t, 'stop playing', 'quit playing', 'give up') then
            return 'favdrop', js[1]
        end
    end

    -- (2026-12-04 talk test: no bot answered) "does anyone have blm?", "who has whm?", "anybody play nin?": players ask
    -- the party for someone to take the job, so it is a request to nobody in particular (one volunteer answers)
    if
        #js > 0 and
        has(t, 'anyone have', 'anybody have', 'anyone has', 'anybody has', 'anyone play', 'anybody play', 'who has', 'who plays',
            'any of you have', 'any of you play') and
        not has(t, 'chang', 'switch', 'swap')
    then
        return 'change', js[1], nil, false
    end

    if
        #js > 0 and
        has(t, 'do you have', 'do you play', 'got any', 'is your') and
        not has(t, 'chang', 'switch', 'swap')
    then
        return 'has', js[1]
    end

    -- (review) a request, not a remark: "nice new gear" or "better gear than mine" are ordinary chat
    local shopWords =
    {
        'go shopping', 'go shop%f[%A]', 'shop for', 'get better gear', 'get some better gear', 'get new gear',
        'get some new gear', 'get some gear', 'buy new gear', 'buy some gear', 'buy gear', 'upgrade your gear', 'gear up%f[%A]',
        -- (2026-12-02, the user: "go buy tools", "go buy ammo")
        'buy tools', 'buy some tools', 'buy ammo', 'buy some ammo', 'buy more ammo', 'buy arrows', 'buy bullets', 'buy bolts',
        'buy shihei', 'buy more shihei', 'buy some shihei', 'get tools', 'get more tools', 'get ammo', 'get more ammo', 'get arrows',
        'get bullets', 'get bolts', 'get shihei', 'get more shihei', 'restock', 'stock up', 'resupply',
        'buy spells', 'buy some spells', 'buy your spells', 'buy scrolls', 'buy some scrolls', 'get new spells',
    }
    if #js == 0 and has(t, unpack(shopWords)) and not notARequest(c) then
        return 'shop'
    end

    -- (2026-12-02 review) a sub job alone: "sub whm", "change your sub to whm", "whm as your sub" (the main stays)
    if #js == 1 then
        local subJob = t:match('%f[%a]sub%s+to%s+(%a+)') or t:match('%f[%a]sub%s+job%s+to%s+(%a+)') or t:match('%f[%a]sub%s+(%a+)') or
            t:match('(%a+)%s+as%s+your%s+sub') or t:match('(%a+)%s+as%s+sub') or t:match('(%a+)%s+sub%f[%A]')
        if subJob and ABBR[subJob] then
            return 'change', nil, js[1], true
        end
    end

    -- alternatives are no single request: "thf/nin or war/nin", "blm or whm"
    if #js >= 2 and t:find('%f[%a]or%f[%A]') then
        return nil
    end

    local goJob = t:match('%f[%a]go%s+as%s+a?%s*(%a+)') or t:match('%f[%a]go%s+to%s+(%a+)') or t:match('%f[%a]back%s+to%s+(%a+)') or
        t:match('%f[%a]go%s+(%a+)')
    local goChange = goJob ~= nil and ABBR[goJob] ~= nil
    -- (2026-12-05 play test) a main/sub pair is how players plan a party: "war main rdm sub", "how about war/rdm", "war/rdm
    -- instead" are requests
    local mainSub = #js >= 2 and t:find('%f[%a]main%f[%A]') ~= nil and t:find('%f[%a]sub%f[%A]') ~= nil
    local verbless = has(t, 'need you on', 'need you as', 'want you on', 'want you as', 'like you on', 'like you as') or
        ((#js == 1 or (#js == 2 and t:find('%a+%s*/%s*%a+'))) and wordCount <= 4 and has(t, '%f[%a]please%f[%A]'))
    if
        #js > 0 and
        (goChange or verbless or mainSub or has(t, 'chang', 'switch', 'swap', '%f[%a]be%f[%A]', 'play', 'become', 'turn into', 'come as',
            'how about', 'what about', '%f[%a]instead%f[%A]'))
    then
        local first = t:match('^ go (%a+)')
        -- a change verb right before a job is a clear request wherever it stands ("grunug go mnk/war", "nanaya switch
        -- to whm"; 2026-12-01 test: a name in front made these "unclear")
        local verbJob = t:match('%f[%a]switch%s+to%s+(%a+)') or t:match('%f[%a]change%s+to%s+(%a+)') or t:match('%f[%a]swap%s+to%s+(%a+)') or
            t:match('%f[%a]switch%s+(%a+)') or t:match('%f[%a]become%s+an?%s+(%a+)') or t:match('%f[%a]become%s+(%a+)')
        local clear = goChange or (verbJob ~= nil and ABBR[verbJob] ~= nil) or (first ~= nil and ABBR[first] ~= nil) or has(t, '^ switch', '^ change', '^ swap', 'can you', 'could you', 'would you', 'will you',
            'can u ', 'could u ', 'please', '%f[%a]pls%f[%A]', '%f[%a]plz%f[%A]', 'mind ', 'be our', 'be a ', 'be my', 'need you on',
            'need you as', 'want you on', 'want you as', 'how about', 'what about', '%f[%a]instead%f[%A]') or mainSub
        -- the second job is the sub when the first two jobs named are written as one ("rdm/whm", "rdm whm", "rdm-whm",
        -- "rdm75/whm37") or when the word sub marks it ("rdm sub whm", "whm as sub", "war main rdm sub": the marked job is
        -- the sub, the other the main); "go blm instead of whm" is BLM alone. (2026-12-05 play test: "can you go war/rdm
        -- instead?" lost its sub: any "instead" dropped it, and the pair check read the words two by two)
        local main, sub = js[1], nil
        if #js >= 2 then
            -- the word right after the first job named decides
            local adj, prevJob = false, false
            for w in t:gmatch('%a+') do
                if prevJob then
                    adj = ABBR[w] ~= nil
                    break
                end

                prevJob = ABBR[w] ~= nil
            end

            local marked = t:match('%f[%a]sub%s+(%a+)')
            if not (marked and ABBR[marked]) then
                marked = t:match('(%a+)%s+sub%f[%A]') or t:match('(%a+)%s+as%s+a?%s*sub%f[%A]')
            end

            if marked and ABBR[marked] then
                sub = ABBR[marked]
                for _, j in ipairs(js) do
                    if j ~= sub then
                        main = j
                        break
                    end
                end
            elseif adj then
                sub = js[2]
            end
        end

        return 'change', main, sub, clear or verbless
    end

    -- (2026-12-02, the user) every question about its jobs - what it has, its levels, its favorites, its focus - gets
    -- the same report (favorites with the focus marked, then the other jobs it has). Only with the word "job" in it:
    -- "what's your favorite food?" or "what level are you?" is ordinary chat, for the AI (job talk mustn't crowd it out)
    -- (2026-12-04) "go back to your job" is a vague instruction, not a question: not read (it goes on to the normal chat)
    if t:find('%f[%a]jobs?%f[%A]') and has(t, 'what', 'which', 'your', '%?', 'tell me', 'list') and not has(t, 'go back', 'change back', 'switch back') then
        return 'jobs'
    end

    return nil
end

-- ---- how the bot feels about it --------------------------------------------------------------------------------
-- (2026-12-02 play test) "everyone roll on the X" before the answers ("all roll on X" is no bare "all roll"); "who
-- wants the X?" only when nothing else reads the line ("any spells you need?" stays a spells question)
local function intent(text, ctx)
    local c = clean(text)
    local pk, pitem, pmode, explicit
    if not notARequest(c) then
        pk, pitem, pmode, explicit = poolLine(c)
    end

    if pk == 'poolroll' then
        return pk, pitem, pmode, explicit
    end

    local kind, main, sub, clear = intentCore(text, ctx)
    if kind == nil and pk == 'poolask' then
        return pk, pitem
    end

    return kind, main, sub, clear
end

local FRIEND_AT = 25 -- [BotF] points that make a player a friend (bots_friends.lua: a point a minute in its party)
local refusedAsks = {}  -- ['<botId>:<player>'] = a job change it declined: offered by itself once you are friends
local REFUSED_FOR = 2 * 3600

local function friendly(bot, name)
    local okF, F = pcall(require, 'modules/custom/lua/bots_friends')
    if okF and type(F) == 'table' and type(F.isFriendBot) == 'function' then
        local ok, yes = pcall(F.isFriendBot, bot:getID())
        if ok and yes then
            return true
        end
    end

    return bot:getCharVar(string.format('[BotF]%s', tostring(name))) >= FRIEND_AT
end

local function likes(bot)
    local list = api.describe(bot)
    local out = {}
    -- (D1) its favorite jobs, when bots_live_favorites.lua is installed
    if L.fav then
        local okF, favs = pcall(L.fav.get, bot)
        if okF and #favs > 0 then
            for _, j in ipairs(favs) do
                for _, e in ipairs(list) do
                    if e.job == j then
                        out[#out + 1] = e
                    end
                end
            end

            return out, list
        end
    end

    for i, e in ipairs(list) do
        if
            i <= 3 and
            (i == 1 or e.level >= math.max(10, math.floor(list[1].level * 0.6)))
        then
            out[#out + 1] = e
        end
    end

    return out, list
end

local function names(list)
    local parts = {}
    for _, e in ipairs(list) do
        parts[#parts + 1] = string.format('%s %d', string.lower(e.name), e.level)
    end

    return table.concat(parts, ', ')
end

local function hash(s)
    local h = 0
    for i = 1, #s do
        h = (h * 31 + s:byte(i)) % 1000003
    end

    return h
end

-- ---- its voice ------------------------------------------------------------------------------------------------
local function register(bot)
    local okD, D = pcall(require, 'modules/custom/lua/bots_dialogue')
    if okD and type(D) == 'table' and type(D.persona) == 'function' then
        local ok, p = pcall(D.persona, bot)
        if ok and type(p) == 'table' and p.reg then
            return p.reg
        end
    end

    return 'casual'
end

local function aiOn()
    local ok, c = pcall(require, 'modules/custom/lua/crowds_config')
    return ok and type(c) == 'table' and c.chat_ai == true
end

local LINES = {
    list      = { polite = { 'I have {jobs}.', 'So far I have levelled {jobs}.' }, casual = { 'i have {jobs}', 'leveled so far: {jobs}' }, terse = { '{jobs}' } },
    none      = { polite = { 'I have only just started, nothing levelled yet.' }, casual = { 'just started, nothing leveled yet lol' }, terse = { 'nothing yet' } },
    likes     = { polite = { 'I mostly play {likes}{sofar}.', 'My favourites are {likes}{sofar}.' }, casual = { 'i mostly play {likes}{sofar}', 'i like {likes}{sofar}' }, terse = { '{likes}' } },
    has       = { polite = { 'Yes, my {job} is level {lvl}.' }, casual = { 'yeah, my {job} is {lvl}', 'yep, {job} {lvl}' }, terse = { '{job} {lvl}' } },
    hasnot    = { polite = { 'Not yet, I have no {job}.' }, casual = { 'no {job} yet' }, terse = { 'no {job}' } },
    yes       = { polite = { 'There, I am {want} now.', 'Done, I have changed to {want}.' }, casual = { 'ok, on {want} now', 'switched to {want}!', 'done, i\'m {want} now' }, terse = { '{want} now' } },
    tripask   = { polite = { 'I would need to go to town to change to {want}{low}, back in {time}. Shall I?' }, casual = { 'i\'d have to run back to town for {want}{low}, back in {time}. ok?', 'gotta go to town to switch to {want}{low}, back in {time}. want me to?' }, terse = { 'town for {want}{low} (gone {time}). ok?' } },
    tripvol   = { polite = { 'I could change to {want} (level {lvl}), but I would have to go to town (gone {time}). Shall I?' }, casual = { 'i can go {want} ({lvl}) but i\'d have to run to town (gone {time}). want me to?' }, terse = { '{want} {lvl}, town (gone {time})?' } },
    tripgo    = { polite = { 'Alright, heading to town. Back in {time}.' }, casual = { 'ok, heading to town, back in {time}', 'brb, running to town ({time})' }, terse = { 'brb {time}' } },
    -- (2026-12-03, the user: never ask to go shopping without the gil; ask for the gil it needs first)
    supplygil = { polite = { 'I am almost out of {what} ({n} left) and cannot afford more. Could you spare {gil} gil?' }, casual = { 'almost out of {what} ({n} left) and i cant afford more. could you spare {gil} gil?', 'running low on {what} ({n} left), but im broke. {gil} gil would get me a stack' }, terse = { 'low on {what} ({n}), no gil. {gil}?' } },
    supplyshort = { polite = { 'Low on {what} ({n} left). I can afford {can}; {gil} gil more buys a stack. Go now? Back in {time}.' }, casual = { 'low on {what} ({n} left). can afford {can}, {gil} more gil gets a stack. go anyway? back in {time}' }, terse = { 'low on {what} ({n}). can buy {can}, {gil} gil for a stack. go anyway? back in {time}' } },
    supplymore = { polite = { 'Thank you! I still need {gil} gil more for a stack of {what}.' }, casual = { 'thanks! still {gil} gil short for a stack of {what}', 'ty! need {gil} more for a full stack' }, terse = { 'ty. {gil} more' } },
    shopgil   = { polite = { 'I cannot afford any {what} right now. Could you spare {gil} gil?' }, casual = { 'i cant afford any {what} right now. could you spare {gil} gil?' }, terse = { 'no gil for {what}. {gil}?' } },
    shopsupply = { polite = { 'I restocked my supplies ({spent} gil). On my way back.' }, casual = { 'restocked my supplies ({spent} gil), heading back' }, terse = { 'restocked, coming' } },
    supplylow = { polite = { 'I am running low on {what} ({n} left). Should I go shopping? I can be back in {time}.' }, casual = { 'running low on {what} ({n} left), should i go shopping? back in {time}', 'almost out of {what} ({n} left). want me to go restock? back in {time}' }, terse = { 'low on {what} ({n}). go shop? back in {time}' } },
    -- (2026-12-04, the user) a full bag in a real player's party: it asks before it goes to sell, never leaves on its own
    bagfull   = { polite = { 'My bags are full. May I run to town to sell? I can be back in {time}.' }, casual = { 'my bags are full, ok if i run to town to sell? back in {time}', 'bags full :( can i go sell some stuff? back in {time}' }, terse = { 'bags full. go sell? back in {time}' } },
    selldone  = { polite = { 'Done, I sold {n} things ({gil} gil from the shop).' }, casual = { 'sold {n} things ({gil} gil from the shop)' }, terse = { 'sold {n}' } },
    sellbackn = { polite = { 'No shop would take what I have, and my auction listings are full. On my way back.' }, casual = { 'could not sell anything, my auction listings are full. heading back' }, terse = { 'sold nothing, coming' } },
    -- (2026-12-15, Discord Syfin) nothing sold for another reason (bots_craft.lua C.unsoldReason): the real one
    sellkept  = { polite = { 'I could not sell anything: all I carry is my own gear or things no one buys. On my way back.' }, casual = { 'couldnt sell anything, its all my own gear or stuff nobody buys. heading back' }, terse = { 'nothing to sell, coming' } },
    sellnone  = { polite = { 'No shop would take what I have. On my way back.' }, casual = { 'could not sell anything, no shop wanted it. heading back' }, terse = { 'sold nothing, coming' } },
    sellback  = { polite = { 'I sold {n} things ({gil} gil from the shop). On my way back.' }, casual = { 'sold {n} things ({gil} gil from the shop), heading back', 'bags emptied, coming back' }, terse = { 'sold {n}, coming' } },
    tripshop  = { polite = { 'I would have to go back to town to shop for gear, I would be gone {time}. Shall I?' }, casual = { 'want me to run to town for gear? i\'d be gone {time}', 'i\'d have to go to town to shop, back in {time}. ok?' }, terse = { 'town for gear (gone {time}). ok?' } },
    shopdone  = { polite = { 'I found some upgrades: {n} new {pieces}.' }, casual = { 'got {n} {upgrades} :)', 'nice, {n} new {pieces}!' }, terse = { '{n} {upgrades}' } },
    shopnone  = { polite = { 'I could not find anything better that I can afford.' }, casual = { 'couldn\'t find anything better i can afford', 'nothing better in my price range :(' }, terse = { 'nothing better' } },
    shopback  = { polite = { 'Done shopping ({n} new {pieces}). On my way back.' }, casual = { 'done shopping, {n} {upgrades}. heading back', 'got {n} new {pieces}, coming back' }, terse = { '{n} {upgrades}, coming' } },
    shoplearn = { polite = { 'I bought {s} new {spells}.' }, casual = { 'got {s} new {spells} :)' }, terse = { '{s} {spells}' } },
    shopbackl = { polite = { 'Done shopping: {s} new {spells}. On my way back.' }, casual = { 'got {s} new {spells}, heading back' }, terse = { '{s} {spells}, coming' } },
    shopbackn = { polite = { 'Nothing better I could afford. On my way back.' }, casual = { 'nothing better i could afford, heading back' }, terse = { 'nothing, coming' } },
    tripbackdone = { polite = { 'I am back on my usual job. On my way back.' }, casual = { 'back on my usual job, heading back' }, terse = { 'usual job, coming' } },
    tripdone  = { polite = { 'I am {want} now. On my way back.' }, casual = { 'on {want} now, heading back', 'ok {want} now, coming back' }, terse = { '{want}, coming' } },
    oneatatime = { polite = { 'Sorry, could you ask us one at a time, by name?' }, casual = { 'one at a time pls, by name', 'wait, one at a time lol, by name pls' }, terse = { 'one at a time pls' } },
    queued    = { polite = { 'Certainly, I will change to {want} next time I am in town.' }, casual = { 'sure, i\'ll switch to {want} next time i\'m in town', 'ok, {want} next time i\'m in town' }, terse = { 'k, {want} in town' } },
    done      = { polite = { 'I have changed to {want}, as you asked.' }, casual = { 'switched to {want} like you asked :)', 'ok, on {want} now' }, terse = { '{want} now' } },
    ask       = { polite = { 'Would you like me to change to {want}?' }, casual = { 'want me on {want}?', 'you want me to go {want}?' }, terse = { '{want}?' } },
    low       = { polite = { 'My {job} is only level {lvl}. Do you still want it?' }, casual = { 'my {job} is only {lvl}, still want it?' }, terse = { '{job} {lvl}. sure?' } },
    locked    = { polite = { 'I can\'t take {job}: {why}. Nothing changed.' }, casual = { 'can\'t do {job}, {why}. nothing changed' }, terse = { 'no {job}: {why}' } },
    lacks     = { polite = { 'I am sorry, I don\'t have {job} levelled. I have {jobs}.' }, casual = { 'i don\'t have {job} leveled, sorry. i have {jobs}' }, terse = { 'no {job}. {jobs}' } },
    invite    = { polite = { 'Please invite me first, then ask again.' }, casual = { 'invite me first and ask again :)' }, terse = { 'invite first' } },
    no        = { polite = { 'I would rather not, my {job} is only {lvl}. I mostly play {top}.' }, casual = { 'rather not, my {job} is only {lvl}. i mostly play {top}' }, terse = { 'nah, mostly {top}' } },
    -- (2026-12-03, the user: players could not tell how to get a bot to cooperate) the decline says what would help
    nonew     = { polite = { 'I would rather not, my {job} is only {lvl}. I mostly play {top}. Maybe once we have adventured together for a while.' }, casual = { 'rather not, my {job} is only {lvl}. i mostly play {top}. maybe once we have partied a while', 'rather not, my {job} is only {lvl}. ask me again once we know each other better' }, terse = { 'nah, mostly {top}. maybe once we know each other' } },
    nosoon    = { polite = { 'I would rather not yet, my {job} is only {lvl}. A few more fights together and I might give it a try.' }, casual = { 'rather not yet, my {job} is only {lvl}. a few more fights together and i might try it' }, terse = { 'not yet. few more fights and maybe' } },
    nowok     = { polite = { 'You know what, if you still want a {job}, I would be happy to give it a try now. Should I?' }, casual = { 'hey, if you still want a {job} i can give it a shot now. want me to?', 'ok i warmed up to the {job} idea. still want it?' }, terse = { '{job} now? i can' } },
    backdone  = { polite = { 'I am back on my usual job now.' }, casual = { 'back on my usual job now' }, terse = { 'back' } },
    fight     = { polite = { 'Ask me again after this fight, please.' }, casual = { 'ask me again after this fight!' }, terse = { 'after fight, ask again' } },
    bf        = { polite = { 'Not in here. Ask me again after the battle, please.' }, casual = { 'not in here lol, ask me after' }, terse = { 'not here, ask after' } },
    soon      = { polite = { 'Certainly, I will change to {want} in a moment.' }, casual = { 'sure, {want} in a sec', 'ok, gimme a sec and i\'ll go {want}' }, terse = { 'k, {want} in a sec' } },
    already   = { polite = { 'I am on {cur} already.' }, casual = { 'i\'m on {cur} already', 'already on {cur} :)' }, terse = { 'already {cur}' } },
    cooldown  = { polite = { 'I just changed. Give me a minute, please.' }, casual = { 'just changed, give me a sec' }, terse = { 'wait a bit' } },
    -- (2026-12-02, the user: plainer and shorter; a line over about 120 characters is cut off in the game)
    -- focus: the job it mainly levels and plays, its gear first; favorites: jobs it collects gear for and plays sometimes
    favask_add      = { polite = { 'If I add {job}, I will start collecting {job} gear. Okay?' }, casual = { 'if i add {job} i\'ll start collecting {job} gear. ok?' }, terse = { 'collect {job} gear?' } },
    favask_addmore  = { polite = { 'If I add {job}, I will start collecting {job} gear. Are you sure? I only have so much room.' }, casual = { 'if i add {job} i\'ll start collecting {job} gear, sure? i only have so much room' }, terse = { '{job} too? bags are limited' } },
    jobsfav         = { polite = { 'My favourite jobs are ' }, casual = { 'my favorite jobs are ' }, terse = { 'favs: ' } },
    jobsalso        = { polite = { 'I also have ' }, casual = { 'i also have ' }, terse = { 'also: ' } },
    jobsall         = { polite = { 'My jobs are ' }, casual = { 'my jobs are ' }, terse = { 'jobs: ' } },
    spellsnone      = { polite = { 'I have every spell I can learn right now.' }, casual = { 'i have every spell i can learn right now!' }, terse = { 'none missing' } },
    spellsnojob     = { polite = { 'I do not use any magic as {job}.' }, casual = { 'i don\'t use any magic on {job}' }, terse = { 'no magic on {job}' } },
    spellshead      = { polite = { 'I am missing {n} {what}: ' }, casual = { 'i\'m missing {n} {what}: ' }, terse = { 'missing {n}: ' } },
    favfull         = { polite = { 'I cannot keep up with any more jobs! I would have to give one up first.' }, casual = { 'i can\'t keep up with any more jobs! i\'d have to give one up first' }, terse = { 'too many jobs, drop one first' } },
    favask_drop     = { polite = { 'If I drop {job}, I will stop keeping {job} gear and may sell it in town. Are you sure?' }, casual = { 'if i drop {job} i\'ll stop keeping {job} gear, might sell it in town. sure?' }, terse = { 'drop {job}? its gear may get sold' } },
    favask_focus    = { polite = { 'Make {job} my focus? I will mostly play {job} and collect gear for it. Okay?' }, casual = { '{job} as my focus? i\'ll mostly play {job} and collect gear for it, okay?' }, terse = { 'focus {job}?' } },
    favdone      = { polite = { 'Done. My favourite jobs are now {favs}.' }, casual = { 'done, my favorites are {favs} now', 'ok! favorites: {favs}' }, terse = { '{favs}' } },
    favsame      = { polite = { 'That is already how it is: {favs}.' }, casual = { 'already like that: {favs}' }, terse = { 'already: {favs}' } },
    favnolevel   = { polite = { 'I have not played {job} at all yet, so I would rather not.' }, casual = { 'i haven\'t even started {job} yet', 'never played {job}, so not yet' }, terse = { 'no {job} yet' } },
    favlast      = { polite = { 'My only favourite is {job}; I would rather keep one.' }, casual = { '{job}\'s my only favorite, gotta keep one' }, terse = { 'only one left' } },
    favfriend    = { polite = { 'I would rather plan my own jobs until we know each other better.' }, casual = { 'i\'d rather plan my own jobs till we know each other better', 'maybe once we\'re friends' }, terse = { 'not yet' } },
    volunteer = { polite = { 'I could change to {want}, my {job} is level {lvl}. Shall I?' }, casual = { 'i can go {want} ({lvl}), want me to?', 'i could do {want}, it\'s {lvl}. want me on it?' }, terse = { '{want} {lvl}?' } },
    nobody    = { polite = { 'I do not think any of us has {job} levelled.' }, casual = { 'none of us has {job} leveled i think' }, terse = { 'no {job} here' } },
    nevermind = { polite = { 'Alright, never mind then.' }, casual = { 'ok nvm then' }, terse = { 'k' } },
    nosub     = { polite = { 'I can\'t use a sub job yet.' }, casual = { 'i can\'t use a sub job yet' }, terse = { 'no sub yet' } },
    same      = { polite = { 'My main and sub can\'t be the same job.' }, casual = { 'main and sub can\'t be the same job' }, terse = { 'can\'t be the same job' } },
    cant      = { polite = { 'I can\'t right now, sorry.' }, casual = { 'can\'t right now, sorry' }, terse = { 'can\'t' } },
    lotask    = { polite = { 'The {item}? Shall I lot on it?' }, casual = { 'the {item}? want me to lot on it?', 'lot on the {item}? ok?' }, terse = { 'lot {item}?' } },
    lotyes    = { polite = { 'Thank you, I am lotting on the {item}.' }, casual = { 'thanks! lotting on the {item}', 'ok, lotting on the {item} :)' }, terse = { 'lotting {item}' } },
    lotempty  = { polite = { 'There is nothing in the treasure pool right now.' }, casual = { 'nothing in the pool right now' }, terse = { 'pool is empty' } },
    lotnone   = { polite = { 'I can\'t find "{item}" in the treasure pool.' }, casual = { 'i don\'t see "{item}" in the pool' }, terse = { 'no "{item}" in pool' } },
    lotwhich  = { polite = { 'Which one do you mean: {items}?' }, casual = { 'which one? {items}' }, terse = { 'which? {items}' } },
    lotrare   = { polite = { 'I already have a {item}, and it is Rare: I cannot hold a second one.' }, casual = { 'i already have a {item}, it is rare so i cannot get another' }, terse = { 'have one (rare)' } },
    lotpassed = { polite = { 'I already passed on the {item}, sorry.' }, casual = { 'already passed on the {item}, sorry' }, terse = { 'passed already' } },
    lotalso   = { polite = { 'You already lotted on the {item}. Shall I lot on it too? We would roll for it.' }, casual = { 'you already lotted on the {item}, want me to lot too? we would roll for it' }, terse = { 'you lotted. roll too?' } },
    lotoff    = { polite = { 'We bots pass on everything right now (!botloot lot to change it).' }, casual = { 'we pass everything right now (!botloot lot)' }, terse = { 'passing all (!botloot lot)' } },
    -- (2026-12-02, the user) a drop it wants, said once while the player can still lot; varied so it never sounds canned
    -- (2026-12-02, the user: every ask must plainly ask to lot, never sound like chatter)
    wantnow   = { polite = { 'Oh, that {item} would be an upgrade for my {job}. May I lot on it?', 'That {item} would suit my {job} nicely. Is it all right if I lot?', 'I could really use that {item} on my {job}. May I roll on it?' },
                  casual = { 'ooh, {item}! upgrade for my {job}, can i lot?', 'wow, i want that {item} for my {job}! can i roll?', 'that {item} would be great on my {job}, ok if i lot?', 'oh nice, {item}! my {job} could use that. can i roll on it?', '{item}!! upgrade for my {job} :o can i lot?' },
                  terse = { '{item}: upgrade for my {job}. lot?', 'can i lot the {item}? ({job})', 'need {item} for {job}, ok to roll?' } },
    wantlater = { polite = { 'That {item}: my {job} could wear it at level {lvl}. May I lot on it?', 'I would save that {item} for my {job} at level {lvl}. May I roll on it?' },
                  casual = { 'ooh, {item}. i\'d keep that for my {job} at {lvl}, can i lot?', 'that {item} would be great for my {job} later ({lvl}). ok if i roll?', 'i\'d save that {item} for when my {job} hits {lvl}, ok if i lot?' },
                  terse = { '{item}: for my {job} at {lvl}. lot?', 'can i roll the {item}? ({job} {lvl})' } },
    wantspell = { polite = { 'Oh, that {item}! I could learn it. May I lot on it?', 'I do not know the spell on that {item} yet. May I roll on it?' },
                  casual = { 'ooh, {item}! i can learn that, can i lot?', 'oh, {item}, i don\'t have that one yet! can i roll?' }, terse = { 'need {item}, lot?', '{item}: can learn. roll?' } },
    wantspelllater = { polite = { 'That {item}: I could learn it later on. May I lot on it?', 'I would keep that {item} for later. May I roll on it?' },
                  casual = { '{item}, i could learn that later. can i lot?', 'i\'d keep that {item} for later, ok if i roll?' }, terse = { '{item} for later. lot?' } },
    -- an unanswered ask: the countdown before it lots on its own
    countdown = { polite = { 'Nobody has claimed the {item}, so I will lot on it in {secs} seconds. All right?' },
                  casual = { 'gonna lot on the {item} in {secs}s if nobody wants it, ok?', 'no one claimed the {item}, i\'ll lot in {secs}s. ok?' },
                  terse = { 'lotting {item} in {secs}s, ok?' } },
    countpool = { polite = { 'The treasure pool is filling up, so I will lot on the {item} in {secs} seconds. All right?' },
                  casual = { 'pool\'s filling up, i\'ll lot on the {item} in {secs}s. ok?', 'the {item} is about to drop off, lotting in {secs}s. ok?' },
                  terse = { 'pool full: lotting {item} in {secs}s, ok?' } },
    wantwho   = { polite = { 'More than one of us would like the {item}. Should we {who} roll on it?' }, casual = { 'we {who} want the {item} lol, should we {who} roll?', 'a few of us want the {item}. should we {who} roll on it?' }, terse = { '{who} roll on {item}?' } },
    unclear   = { polite = { 'Sorry, was that a yes or a no?' }, casual = { 'sorry, is that a yes or a no?', 'wait, yes or no?' }, terse = { 'yes or no?' } },
    wantpick  = { polite = { 'Then which of us should take the {item}?' }, casual = { 'ok, who should take the {item} then?' }, terse = { 'who gets the {item}?' } },
    wantyes   = { polite = { 'Thank you! I am lotting on the {item}.', 'That is kind of you, lotting on it now.' }, casual = { 'thanks!! lotting on the {item}', 'yay, thank you! lotting', 'aw thanks :) lotting on it' }, terse = { 'thx, lotting', 'ty! lotting' } },
    -- (2026-12-02 play test, the user) "who wants the X?", "who wants the loot?", "everyone roll on the X"
    poolnobody = { polite = { 'None of us need the {item}.' }, casual = { 'none of us need the {item}', 'nobody here needs the {item}' }, terse = { 'nobody needs {item}' } },
    poolnoneed = { polite = { 'Nobody needs the {item} now. {who} would keep it for later. Should {they} roll on it?' }, casual = { 'nobody needs the {item} right now. {who} would keep it for later, should {they} roll?' }, terse = { '{item}: later only ({who}). roll?' } },
    poolnone   = { polite = { 'None of us need anything in the pool.' }, casual = { 'nothing in the pool for us', 'none of us need anything there' }, terse = { 'nothing for us' } },
    poollist   = { polite = { 'I would like the {items}.' }, casual = { 'i\'d like the {items}', 'i could use the {items}' }, terse = { '{items} pls' } },
    poollotted = { polite = { 'I have lotted on the {item} already.' }, casual = { 'already lotted on the {item}' }, terse = { 'lotted {item} already' } },
    wantno    = { polite = { 'Of course, it is yours.', 'No problem at all.' }, casual = { 'no worries, it\'s yours', 'ok, all yours :)', 'np!' }, terse = { 'np', 'k' } },
    -- how it ended (only for drops it said it wanted, or one the player gave it)
    gotgiven  = { polite = { 'Got the {item}. Thank you again!' }, casual = { 'got the {item}, thanks again!', 'got it! ty :)' }, terse = { 'got it, ty' } },
    learned   = { polite = { 'I just learned {spell}. Thank you for the scroll!' }, casual = { 'just learned {spell}, thanks!!', 'learned {spell} :) ty' }, terse = { 'learned {spell}, ty' } },
    gotgivenspell = { polite = { 'Thank you so much for the {item}, I have wanted that spell for a while!' }, casual = { 'omg thank you for the {item}!! been wanting that spell', 'thank you!! i really wanted that spell' }, terse = { 'ty, wanted that spell!' } },
    gotgivenbig = { polite = { 'Thank you so much for the {item}, that is a real upgrade for me!' }, casual = { 'omg thank you so much for the {item}!!', 'thank you!! this {item} is a huge upgrade for me' }, terse = { 'huge, thank you!' } },
    thankspass = { polite = { 'Thank you for passing the {item}!', 'You passed the {item} to me. Thank you!' }, casual = { 'thanks for passing the {item}!', 'aw you passed on the {item}, thank you!' }, terse = { 'ty for the {item}' } },
    rollwon   = { polite = { 'Oh, I won the roll for the {item}. Sorry about that!' }, casual = { 'oh! i won the {item}... sorry :x', 'won the roll for the {item}, sorry!', 'lucky roll on the {item}, sorry lol' }, terse = { 'won it, sorry' } },
    rolllost  = { polite = { 'You won the {item}. Congratulations!' }, casual = { 'darn, gz on the {item}', 'you won the {item}, grats!', 'ah, gz :)' }, terse = { 'gz' } },
    taken     = { polite = { 'Congratulations on the {item}!', 'Enjoy the {item}!' }, casual = { 'gz on the {item}!', 'grats on the {item} :)', 'aw, enjoy the {item}' }, terse = { 'gz', 'grats' } },
    gotit     = { polite = { 'I got the {item}!' }, casual = { 'got the {item}! :)', 'yay, {item}!' }, terse = { 'got {item}' } },
}

local function line(bot, what, vars)
    local set = LINES[what] or LINES.cant
    local options = set[register(bot)] or set.casual
    local text = options[math.random(1, #options)]
    return (text:gsub('{(%a+)}', function(k)
        return tostring(vars and vars[k] or '')
    end))
end

-- ---- delivery (as bots_chat: a typing delay, then the tell or party line) -------------------------------------
local outbox = {}
local lastChannel = {} -- ['botId:player'] = 'party' | 'tell': where the follow-up of a later change goes
-- chatter: a line the bot says by itself (a full bag, a drop it wants, a thank-you), not an answer to something the player
-- said. "No squad or bot chatter" (QUIET_CHATTER) drops it; an answer still goes out (xi.bots.answer, bots.lua).
local function queue(bot, to, channel, text, after, chatter)
    outbox[#outbox + 1] = { at = os.time() + (after or 0) + math.max(1, math.floor(#text / TYPE_CPS)), botId = bot:getID(), to = to,
        channel = channel, text = text, chatter = chatter }
end

L.extend(xi.bots, 'onTick', 'jobtalk', function(onTick, ...)
    if #outbox > 0 then
        local t, keep = os.time(), {}
        for _, o in ipairs(outbox) do
            if o.at <= t then
                if o.channel == 'party' then
                    pcall(o.chatter and BotChat or xi.bots.answer, o.botId, 4, o.text)
                else
                    pcall(BotTell, o.botId, o.to, o.text)
                end
            else
                keep[#keep + 1] = o
            end
        end

        outbox = keep
    end

    if onTick then
        return onTick(...)
    end
end)

-- (2026-12-15, Discord Syfin: a mate whose bag held only its own gear blamed its auction listings) the line for a sell trip
-- that sold nothing: 'sellbackn' (listings full), 'sellkept' (nothing it carries may be sold) or 'sellnone'
local function unsoldKey(bot)
    local okC, C = pcall(require, 'modules/custom/lua/bots_craft')
    if not okC or type(C) ~= 'table' or type(C.unsoldReason) ~= 'function' then
        return 'sellbackn' -- (as before)
    end

    local ok, why = pcall(C.unsoldReason, bot)
    why = ok and why or nil
    return (why == 'listings' and 'sellbackn') or (why == 'kept' and 'sellkept') or 'sellnone'
end

-- a queued change done (bot_job_request.lua): tell the player who asked, in the bot's voice
api.onQueuedDone = function(bot, playerName, kind, want, soon, trip)
    if L.mode('jobtalk') ~= 'on' then
        return
    end


    local channel = lastChannel[string.format('%d:%s', bot:getID(), tostring(playerName))] or 'tell'
    if kind == 'sell' then
        local t = type(want) == 'table' and want.task or {}
        local n = (t.shopped or 0) + (t.sold or 0)
        L.log('jobtalk', string.format('%s -> %s (%s): selling trip done, %d sold, %d gil, %d free', bot:getName(), playerName, channel, n,
            t.shopGil or 0, type(want) == 'table' and want.free or 0))
        pcall(xi.bots.diary, bot, string.format('went to town to sell, its bags full, because %s said yes', playerName), false)
        queue(bot, playerName, channel, line(bot, n > 0 and 'sellback' or unsoldKey(bot), { n = n, gil = t.shopGil or 0 }))
        return
    end

    if kind == 'shop' then
        local n = type(want) == 'table' and want.changed or 0
        L.log('jobtalk', string.format('%s -> %s (%s): shopping trip done, %d slots changed, %d gil spent', bot:getName(), playerName, channel, n,
            type(want) == 'table' and tonumber(want.spent) or 0))
        pcall(xi.bots.diary, bot, string.format('went to town to shop for gear because %s asked', playerName), false)
        -- (2026-12-03 play test: "nothing better i could afford" after it bought 53 bolts) supplies count too
        local spent = type(want) == 'table' and tonumber(want.spent) or 0
        local s = type(want) == 'table' and tonumber(want.learned) or 0
        local key = n > 0 and 'shopback' or (s > 0 and 'shopbackl') or (spent > 0 and 'shopsupply' or 'shopbackn')
        queue(bot, playerName, channel, line(bot, key, { n = n, spent = spent, s = s, spells = s == 1 and 'spell' or 'spells', pieces = n == 1 and 'piece' or 'pieces', upgrades = n == 1 and 'upgrade' or 'upgrades' }))
        return
    end

    L.log('jobtalk', string.format('%s -> %s (%s): %s done%s', bot:getName(), playerName, channel, tostring(want),
        trip and ' (after the trip to town)' or (soon and ' (after the cooldown)' or ' (queued)')))
    if kind == 'change' then
        if not soon then
            pcall(xi.bots.diary, bot, string.format('switched to %s because %s asked', string.lower(want), playerName), false)
        end

        queue(bot, playerName, channel, line(bot, trip and 'tripdone' or (soon and 'yes' or 'done'), { want = string.lower(want) }))
    else
        queue(bot, playerName, channel, line(bot, trip and 'tripbackdone' or 'backdone', {}))
    end
end

-- ---- deciding -------------------------------------------------------------------------------------------------
local confirms = {} -- ['botId:player'] = { main, sub, at }

-- Each bot holds one open question per player (a new one replaces its old one). Open questions stay open (90 s; a loot
-- ask until its drop leaves the pool). A bare yes answers only the newest kind of question (2026-12-02 review: a job
-- question and a loot ask both open must not both be answered by one "yes"). A bare yes answers the ones about the latest job-talk line (all of them: "Yotri can you go thf/mnk and Grunug can you go
-- thf/war?" -> both ask, one yes answers both).
local lineSeq = 0 -- bumped for every line a player sends (tell or party)
local lastLine = {} -- [player] = lineSeq of the player's latest job-talk line (not a yes / no)
local function ask(bot, from, c)
    c.line = lineSeq
    confirms[string.format('%d:%s', bot:getID(), tostring(from))] = c
end

-- (2026-12-02, the user: a ninja or ranger low on tools or ammo says so, at most every 5 min, and offers to go shopping)
-- A bot in a real player's party, outside town, not fighting, with fewer than L.SHIHEI_LOW Shihei (NIN, main or sub at
-- 12+) or L.AMMO_WARN rounds for its ranged weapon (bots_live_fixes.lua): "running low on arrows (8 left). Should I go
-- shopping? I can be back in about 5 min." Its question is open: yes sends it to town (the shop trip), no stands down.
local SUPPLY_EVERY, SUPPLY_GAP = 15, 300
local SELL_GAP = 900 -- (seconds between two "my bags are full" questions to one player; a no stands that long)
local SUPPLY_NO_GAP = 1800 -- (2026-12-04 review) after a no to "should I go shopping?" it asks again only after this
local SUPPLY_ONE_AT = 60 -- (2026-12-04 review) one bot asks a player about supplies in this time: one bare yes, one trip
local supplyAskAt = {} -- [player name] = os.time() a bot last asked it about supplies
local bagAsked = {} -- ['botId:player'] = os.time() it asked
local okCraft, CRAFT = pcall(require, 'modules/custom/lua/bots_craft')
local okBorn, BORN = pcall(require, 'modules/custom/lua/bots_born') -- (2026-12-16) a renamed bot's birth name: what it is made of
local lastSupplyCheck, supplyWarned = 0, {}
local supplyGilAt = {} -- ['botId:player'] = its gil when it asked for gil (more gil since: it asks again at once)
local AMMO_WORD = { [25] = { [0] = 'arrows' }, [26] = { [0] = 'bolts', [1] = 'bullets' } }
local function supplyWord(n)
    if n.what == 'shihei' then
        return 'Shihei'
    end

    return (AMMO_WORD[n.skill] and AMMO_WORD[n.skill][n.skill == 25 and 0 or n.sub]) or 'ammo'
end
local function supplyCheck()
    if L.mode('jobtalk') ~= 'on' or type(BotList) ~= 'function' or os.time() - lastSupplyCheck < SUPPLY_EVERY then
        return
    end

    lastSupplyCheck = os.time()
    local INV = xi.botsInventory
    for id, row in pairs(BotList() or {}) do
        if row.online then
            pcall(function()
                local bot = GetPlayerByID(id)
                if not bot or bot:isEngaged() or (INV and type(INV.inTown) == 'function' and INV.inTown(bot)) then
                    return
                end

                local player
                for _, m in ipairs(bot:getParty() or {}) do
                    local mid = m:getID()
                    if not ((type(BotIsBot) == 'function' and BotIsBot(mid)) or (mid >= 16000000 and mid < 16777216)) then
                        player = m
                    end
                end

                if not player then
                    return
                end

                -- (2026-12-04, the user) a full bag: in a real player's party it never leaves to sell on its own; it
                -- asks (once per SELL_GAP), and a yes is a trip to town like shopping (bot_job_request.lua requestSell)
                local name = player:getName()
                local bagKey = string.format('%d:%s', id, name)
                -- (2026-12-15, Discord Syfin / the owner) never a squad mate's body: its bag is the squad's, kept by the recruit
                -- kit (squad_recruit_kit.lua K.squadBag, K.bagKeep), so no "may I go sell?" and no sell trip
                local recruits = rawget(xi, 'recruits')
                local kit = type(recruits) == 'table' and rawget(recruits, 'kit') or nil
                local squadBag = type(kit) == 'table' and type(kit.squadBag) == 'function' and select(2, pcall(kit.squadBag, bot)) == true
                local sellable = not squadBag and okCraft and type(CRAFT) == 'table' and type(CRAFT.sellNow) == 'function' and
                    type(CRAFT.hasSellables) == 'function' and type(api.requestSell) == 'function'
                local okF, free = pcall(function()
                    return bot:getFreeSlotsCount()
                end)
                if sellable and okF and free == 0 and os.time() - (bagAsked[bagKey] or 0) >= SELL_GAP then
                    local okH, has = pcall(CRAFT.hasSellables, bot)
                    local open = confirms[bagKey]
                    if okH and has and not (open and os.time() - open.at <= (open.ttl or CONFIRM_FOR)) then
                        bagAsked[bagKey] = os.time()
                        confirms[bagKey] = { sell = true, at = os.time(), line = lastLine[name] }
                        local text = line(bot, 'bagfull', { time = api.tripText() })
                        L.log('jobtalk', string.format('%s (party) -> %s: bags full -> says: %s', bot:getName(), name, text))
                        queue(bot, name, 'party', text, math.random(1, 3), true)
                        return
                    end
                end

                if type(L.neverSpends) == 'function' and L.neverSpends(bot) then
                    return -- (Squadmates V2, 2026-12-12) its supplies never run low
                end

                local what, n
                if type(L.ninLevel) == 'function' and L.ninLevel(bot) >= 12 and L.mode('ninjatools') == 'on' then
                    local have = type(L.carriedCount) == 'function' and L.carriedCount(bot, xi.item.SHIHEI) or bot:getItemCount(xi.item.SHIHEI)
                    if have < (L.SHIHEI_LOW or 15) then
                        what, n = 'Shihei', have
                    end
                end

                if not what and type(L.ammoCount) == 'function' and L.mode('ammo') == 'on' then
                    local have, skill, sub = L.ammoCount(bot)
                    if have and have < (L.AMMO_WARN or 15) then
                        what, n = (AMMO_WORD[skill] and AMMO_WORD[skill][skill == 25 and 0 or sub]) or 'ammo', have
                    end
                end

                local from = player:getName()
                local key = string.format('%d:%s', id, from)
                -- (2026-12-03) gil it got since it asked for gil (a trade): it looks again now, not in 5 min
                -- (2026-12-03 review: a party's split gil drop counted as a gift: "thank you!" after every kill) a gift is
                -- a gain of at least 100 gil or a quarter of what it asked for
                local asked = supplyGilAt[key]
                local gotGil = asked ~= nil and bot:getGil() - asked.gil >= math.min(asked.ask, math.max(100, math.floor(asked.ask / 4)))
                if gotGil then
                    supplyWarned[key], supplyGilAt[key] = nil, nil
                end

                if not what or os.time() - (supplyWarned[key] or 0) < SUPPLY_GAP or os.time() - (supplyAskAt[from] or 0) < SUPPLY_ONE_AT then
                    return
                end

                -- (2026-12-02 review) never over a question it has open with this player (a want, a lot, a job
                -- question): the player's "yes" belongs to that one. It warns once that is answered or expired.
                local open = confirms[key]
                if open and os.time() - open.at <= (open.ttl or CONFIRM_FOR) then
                    return
                end

                supplyWarned[key] = os.time()
                supplyAskAt[from] = os.time()
                -- (2026-12-03, the user) what it can afford decides what it asks: the gil it needs, or a trip
                local okN, need = pcall(function()
                    return type(L.supplyNeed) == 'function' and L.supplyNeed(bot, what == 'Shihei' and 'shihei' or 'ammo') or nil
                end)
                need = okN and need or nil
                local text
                if need and need.can == 0 then
                    supplyGilAt[key] = { gil = bot:getGil(), ask = need.gil }
                    -- (2026-12-03 play test: after a gift that was not enough it asked again, word for word) thanks, and
                    -- how much more
                    text = line(bot, gotGil and 'supplymore' or 'supplygil', { what = what, n = n, gil = need.gil })
                elseif need and need.can < need.want and need.gil > 0 then
                    supplyGilAt[key] = { gil = bot:getGil(), ask = need.gil }
                    confirms[key] = { shop = true, at = os.time(), line = lastLine[from] }
                    text = line(bot, 'supplyshort', { what = what, n = n, can = need.can, gil = need.gil, time = api.tripText() })
                else
                    confirms[key] = { shop = true, at = os.time(), line = lastLine[from] }
                    text = line(bot, 'supplylow', { what = what, n = n, time = api.tripText() })
                end
                L.log('jobtalk', string.format('%s (party) -> %s: low on %s (%d) -> says: %s', bot:getName(), from, what, n, text))
                queue(bot, from, 'party', text, math.random(1, 3), true)
            end)
        end
    end
end

-- (2026-12-03, the user) a job change it declined: once it counts you a friend (within REFUSED_FOR, still in your party,
-- not fighting, no other question open), it offers it by itself; your yes is the usual change (a trip if needed)
local lastOfferCheck = 0
local function offerCheck()
    if L.mode('jobtalk') ~= 'on' or next(refusedAsks) == nil or os.time() - lastOfferCheck < 15 then
        return
    end

    lastOfferCheck = os.time()
    for key, r in pairs(refusedAsks) do
        if os.time() - r.at > REFUSED_FOR then
            refusedAsks[key] = nil
        else
            pcall(function()
                local bot = GetPlayerByID(r.botId)
                local player = GetPlayerByName and GetPlayerByName(r.from) or nil
                -- (2026-12-03 review) already on that job (it agreed later, or changed by itself): nothing to offer
                if bot and bot:getMainJob() == r.main and (r.sub == nil or r.sub == 0 or bot:getSubJob() == r.sub) then
                    refusedAsks[key] = nil
                    return
                end

                if not bot or not player or bot:isEngaged() or not api.inParty(bot, player:getID()) or not friendly(bot, r.from) then
                    return
                end

                local open = confirms[key]
                if open and os.time() - open.at <= (open.ttl or CONFIRM_FOR) then
                    return
                end

                refusedAsks[key] = nil
                ask(bot, r.from, { main = r.main, sub = r.sub, at = os.time(), friend = true })
                local text = line(bot, 'nowok', { job = string.lower(api.NAMES[r.main] or '?') })
                L.log('jobtalk', string.format('%s (party) -> %s: now a friend, offers the job it declined -> says: %s', bot:getName(), r.from, text))
                queue(bot, r.from, 'party', text, math.random(1, 3), true)
            end)
        end
    end
end

L.extend(xi.bots, 'onTick', 'jobtalk.supply', function(supplyTick, ...)
    pcall(supplyCheck)
    pcall(offerCheck)
    if supplyTick then
        return supplyTick(...)
    end
end)


-- ---- drops it wants (2026-12-02, the user; bots_live_loot.lua calls L.lootSay) ------------------------------------------
-- 'want': it says so in party chat, once, and holds an open question until the item leaves the pool, so a bare "go
-- ahead" / "yes" (or "<name> take it") makes it lot and "no" keeps it out. The outcomes ('given', 'passed', 'rollwon',
-- 'rolllost', 'taken', 'won') get a short reaction; small ones only sometimes, so a busy fight doesn't fill the chat.
local JOB_WORDS = { 'warrior', 'monk', 'white mage', 'black mage', 'red mage', 'thief', 'paladin', 'dark knight',
    'beastmaster', 'bard', 'ranger', 'samurai', 'ninja', 'dragoon', 'summoner', 'blue mage', 'corsair', 'puppetmaster',
    'dancer', 'scholar', 'geomancer', 'rune fencer' }
local JOB_SHORT = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN',
    'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
local OUTCOME_LINE = { given = 'gotgiven', passed = 'thankspass', rollwon = 'rollwon', rolllost = 'rolllost', taken = 'taken', won = 'gotit' }
local OUTCOME_CHANCE = { given = 0.5, passed = 1, rollwon = 1, rolllost = 1, taken = 0.7, won = 0.4 }

function L.lootSay(kind, d)
    if L.mode('jobtalk') ~= 'on' or not d or not d.bot or not d.player then
        return
    end

    local bot, info = d.bot, d.info or {}
    local name = string.lower(d.item or '?')
    if kind == 'want' then
        local what, vars
        if info.spell then
            what, vars = info.now and 'wantspell' or 'wantspelllater', { item = name }
        else
            local job = JOB_WORDS[info.job or 0] or 'job'
            if register(bot) == 'terse' then
                job = JOB_SHORT[info.job or 0] or job
            end

            what, vars = info.now ~= false and 'wantnow' or 'wantlater', { item = name, job = job, lvl = info.level or '?' }
        end

        -- its open question: answered by "go ahead" / "no" until the item leaves the pool
        local c = { lot = { slot = d.slot, id = d.id, ts = d.ts, name = name }, at = os.time(), ttl = math.max(30, (d.left or 60) + 5),
            want = true }
        c.line = lastLine[tostring(d.player)]
        confirms[string.format('%d:%s', bot:getID(), tostring(d.player))] = c
        local text = line(bot, what, vars)
        L.log('jobtalk', string.format('%s (party) -> %s: wants %s -> says: %s', bot:getName(), d.player, name, text))
        queue(bot, d.player, 'party', text, math.random(1, 3) + (d.others or 0), true)
        return
    end

    if kind == 'countdown' then
        -- (2026-12-02 review) "ok?" is a question about THIS drop: yes lots now, no keeps it out
        if d.slot and d.id then
            confirms[string.format('%d:%s', bot:getID(), tostring(d.player))] = { lot = { slot = d.slot, id = d.id, ts = d.ts or 0, name = name },
                at = os.time(), ttl = math.max(20, (d.secs or 15) + 10), want = true, line = lastLine[tostring(d.player)] }
        end

        local text = line(bot, d.why == 'pool' and 'countpool' or 'countdown', { item = name, secs = d.secs or 15 })
        L.log('jobtalk', string.format('%s (party) -> %s: countdown %s (%s) -> says: %s', bot:getName(), d.player, name, tostring(d.why), text))
        queue(bot, d.player, 'party', text, 0, true)
        return
    end

    local what = OUTCOME_LINE[kind]
    if kind == 'given' and d.big then
        what = (d.info and d.info.spell) and 'gotgivenspell' or 'gotgivenbig'
    end

    if what and (d.big or math.random() < (OUTCOME_CHANCE[kind] or 1)) then
        local text = line(bot, what, { item = name })
        L.log('jobtalk', string.format('%s (party) -> %s: %s %s -> says: %s', bot:getName(), d.player, kind, name, text))
        queue(bot, d.player, 'party', text, math.random(1, 4), true)
    end
end

-- (2026-12-02 session A, the user: show it when a bot learns a spell) a scroll from a player's pool, learned: a thanks
-- in party chat. With BotUseItem the game itself showed the use and the learning; without it, the player also gets a
-- system line (chat alone could be made up by the AI).
local INVL = xi.botsInventory
if type(INVL) == 'table' then
    INVL.onLearned = function(bot, spell, itemId, shown)
        local key = string.format('%d:%d', bot:getID(), itemId)
        local from = L.spellFrom and L.spellFrom[key]
        if not from or os.time() - from.at > 3600 then
            return
        end

        L.spellFrom[key] = nil
        local okN, spellName = pcall(function()
            return GetReadOnlyItem(itemId):getName():gsub('^scroll_of_', ''):gsub('_', ' ')
        end)
        spellName = okN and spellName or 'the spell'
        if L.mode('jobtalk') == 'on' then
            local text = line(bot, 'learned', { spell = spellName })
            L.log('jobtalk', string.format('%s (party) -> %s: learned %s -> says: %s', bot:getName(), from.player, spellName, text))
            queue(bot, from.player, 'party', text, math.random(1, 3), true)
        end

        if not shown then
            local okP, player = pcall(GetPlayerByName, from.player)
            if okP and player then
                pcall(function()
                    player:printToPlayer(string.format('%s learns %s.', bot:getName(), spellName), xi.msg.channel.SYSTEM_3)
                end)
            end
        end
    end
end

local function wantText(main, sub)
    local subText = ''
    if sub and sub ~= 0 then
        subText = string.format('/%s', string.lower(api.NAMES[sub] or '?'))
    end

    return string.format('%s%s', string.lower(api.NAMES[main] or '?'), subText)
end

-- carry out a change it agreed to: what (LINES key), vars, event
local function doChange(bot, from, player, main, sub, friend)
    local want = wantText(main, sub)
    if L.mode('jobtalk') ~= 'on' then
        return 'yes', { want = want }, nil
    end

    local ok, code, lines, jobs = api.request(player, bot, main, sub)
    if ok then
        refusedAsks[string.format('%d:%s', bot:getID(), tostring(from))] = nil -- (a change it agreed to replaces a declined one)
    end

    -- (2026-12-14, soak S: "go war/pld" made her WAR with no sub and she said "war/pld now") the answer names the jobs it has
    -- (or will have) after the request, never the words of the request; a job its squad record cannot take refuses it all
    -- (2026-12-15: only with alliances switched on; off, the words of the request, as in the release)
    if
        type(jobs) == 'table' and
        jobs.main ~= nil and
        xi.v2.party.alliancesOn()
    then
        want = wantText(jobs.main, jobs.sub)
    end

    if code == 'locked' and type(jobs) == 'table' then
        return 'locked', { job = string.lower(api.NAMES[jobs.job] or '?'), why = tostring(jobs.why) }, nil
    end

    if ok and code == 'done' then
        pcall(function()
            player:printToPlayer(string.format('[Bots] %s', lines[#lines]), xi.msg.channel.SYSTEM_3)
        end)

        return 'yes', { want = want }, string.format('switched to %s because %s asked%s', want, from, friend and ' (a friend)' or '')
    elseif ok and code == 'trip' then
        return 'tripgo', { want = want, time = api.tripText() }, string.format('went back to town to switch to %s because %s asked', want, from)
    elseif ok and code == 'soon' then
        return 'soon', { want = want }, string.format('switched to %s because %s asked%s', want, from, friend and ' (a friend)' or '')
    elseif ok and code == 'queued' then
        pcall(function()
            player:printToPlayer(string.format('[Bots] %s', lines[1]), xi.msg.channel.SYSTEM_3)
        end)

        return 'queued', { want = want }, string.format('agreed to switch to %s for %s once back in town', want, from)
    end

    local map = { busy = 'fight', battlefield = 'bf', cooldown = 'cooldown', nosub = 'nosub', same = 'same', already = 'already' }
    if code == 'already' then
        return 'already', { cur = string.lower(lines and lines[1] and lines[1]:match('is (%S+) already') or want) }, nil
    end

    return map[code] or 'cant', {}, nil
end

-- (2026-12-04) sell (its bags are full and the player said yes): in town at once, in the field a trip
local function doSell(bot, from, player)
    local ok, code, _, task = api.requestSell(player, bot)
    if ok and code == 'done' then
        local t = task or {}
        local n = (t.shopped or 0) + (t.sold or 0)
        return n > 0 and 'selldone' or unsoldKey(bot), { n = n, gil = t.shopGil or 0 }, nil
    elseif ok and code == 'trip' then
        return 'tripgo', { time = api.tripText() }, string.format('went to town to sell, its bags full, because %s said yes', from)
    end

    -- (2026-12-04 review) a yes in a fight: the question stays open a few minutes, so a yes after the fight works (the
    -- bag-full question is not asked again for SELL_GAP)
    if code == 'busy' or code == 'battlefield' then
        confirms[string.format('%d:%s', bot:getID(), from)] = { sell = true, at = os.time(), ttl = 180, line = lastLine[from] }
    end

    local map = { busy = 'fight', battlefield = 'bf' }
    return map[code] or 'cant', {}, nil
end

-- go shopping for gear (in town at once; in the field after the player's yes: a trip)
local function doShop(bot, from, player)
    if L.mode('jobtalk') ~= 'on' then
        return 'shopnone', {}, nil
    end

    local ok, code, n, _, learned = api.requestShop(player, bot)
    if ok and code == 'done' then
        if (n or 0) > 0 then
            return 'shopdone', { n = n, pieces = n == 1 and 'piece' or 'pieces', upgrades = n == 1 and 'upgrade' or 'upgrades' }, string.format('shopped for gear because %s asked: %d new pieces', from, n)
        end

        if (learned or 0) > 0 then
            return 'shoplearn', { s = learned, spells = learned == 1 and 'spell' or 'spells' }, string.format('shopped for spells because %s asked: %d learned', from, learned)
        end

        return 'shopnone', {}, nil
    elseif ok and code == 'trip' then
        return 'tripgo', { time = api.tripText() }, string.format('went to town to shop for gear because %s asked', from)
    end

    -- (2026-12-04 review) a yes in a fight: the question stays open a few minutes, so a yes after the fight works
    if code == 'busy' or code == 'battlefield' then
        confirms[string.format('%d:%s', bot:getID(), from)] = { shop = true, at = os.time(), ttl = 180, line = lastLine[from] }
    end

    local map = { busy = 'fight', battlefield = 'bf' }
    return map[code] or 'cant', {}, nil
end

-- returns: what (LINES key), vars, event (a diary line for the AI, or nil); nil = not ours (passes on)
-- ---- "what jobs do you have / like / focus on?" (2026-12-02, the user) ------------------------------------------------
-- One report whatever the wording: "my favorite jobs are thf 22 (focus), war 13, whm 5", then "i also have drg 3,
-- mnk 9, blm 1": every other job it has, best first. Split into chat lines (each at most 110 characters).
local LINE_MAX = 110
local jobsReport
local function chunked(head, pieces, max)
    local lines, cur = {}, head
    local first = true
    for _, piece in ipairs(pieces) do
        local sep = first and '' or ', '
        if #cur + #sep + #piece > max and not first then
            lines[#lines + 1] = cur
            cur, sep = piece, ''
        end

        cur = cur .. sep .. piece
        first = false
    end

    if not first then
        lines[#lines + 1] = cur
    end

    return lines
end

jobsReport = function(bot)
    local okL, lvls = pcall(function()
        local out = {}
        for job = 1, 18 do
            if job <= 6 or bot:hasJob(job) then
                local l = tonumber(bot:getJobLevel(job)) or 0
                if l > 0 then
                    out[job] = l
                end
            end
        end

        return out
    end)
    lvls = okL and lvls or {}

    local favs = {}
    if L.fav and L.mode('favorites') ~= 'off' then
        local okF, list = pcall(L.fav.get, bot)
        favs = (okF and list) or {}
    end

    local isFav, favPieces = {}, {}
    for k, j in ipairs(favs) do
        isFav[j] = true
        favPieces[#favPieces + 1] = string.format('%s %d%s', string.lower(api.NAMES[j] or '?'), lvls[j] or 0, k == 1 and ' (focus)' or '')
    end

    local others = {}
    for j, l in pairs(lvls) do
        if not isFav[j] then
            others[#others + 1] = { j = j, l = l }
        end
    end

    table.sort(others, function(x, y)
        return x.l > y.l or (x.l == y.l and x.j < y.j)
    end)

    local otherPieces = {}
    for _, e in ipairs(others) do
        otherPieces[#otherPieces + 1] = string.format('%s %d', string.lower(api.NAMES[e.j] or '?'), e.l)
    end

    if #favPieces == 0 and #otherPieces == 0 then
        return 'none', {}, nil
    end

    local lines = {}
    if #favPieces > 0 then
        for _, s in ipairs(chunked(line(bot, 'jobsfav', {}), favPieces, LINE_MAX)) do
            lines[#lines + 1] = s
        end

        for _, s in ipairs(chunked(line(bot, 'jobsalso', {}), otherPieces, LINE_MAX)) do
            lines[#lines + 1] = s
        end
    else
        lines = chunked(line(bot, 'jobsall', {}), otherPieces, LINE_MAX)
    end

    return 'jobsreport', { lines = lines }, nil
end

-- ---- "what spells do you need?" (2026-12-02) --------------------------------------------------------------------------
-- Every spell its main or sub job can learn at its level that it hasn't learned, lowest first, with the level (and
-- "sub" for a sub job's): spells that come as scrolls (4608 + spell id), so a player can give or help farm them. Blue
-- magic is learned from monsters, so it isn't listed. Several chat lines (each at most LINE_MAX), at most SPELL_LINES.
local SPELL_LINES = 5
local spellsAnswer
local function scrollName(id)
    local ok, n = pcall(function()
        return GetReadOnlyItem(4608 + id):getName()
    end)
    if ok and type(n) == 'string' and n:sub(1, 10) == 'scroll_of_' then
        return (n:sub(11):gsub('_', ' '))
    end
end

spellsAnswer = function(bot)
    if type(GetSpell) ~= 'function' then
        return nil
    end

    local main, mlvl = bot:getMainJob(), bot:getMainLvl()
    local okS, sub, slvl = pcall(function()
        return bot:getSubJob(), bot:getSubLvl()
    end)
    if not okS then
        sub, slvl = 0, 0
    end

    local missing, casts = {}, false
    for id = 1, 511 do
        pcall(function()
            local sp = GetSpell(id)
            if not sp then
                return
            end

            local a = sp:getLevel(main)
            local b = sub ~= 0 and sp:getLevel(sub) or nil
            a = (a and a > 0 and a < 255) and a or nil
            b = (b and b > 0 and b < 255) and b or nil
            casts = casts or a ~= nil or b ~= nil
            local nowMain, nowSub = a and a <= mlvl, b and b <= slvl
            if (nowMain or nowSub) and not bot:hasSpell(id) then
                local name = scrollName(id)
                if name then
                    missing[#missing + 1] = { name = name, lvl = nowMain and a or b, sub = not nowMain }
                end
            end
        end)
    end

    if not casts then
        return 'spellsnojob', { job = string.lower(api.NAMES[main] or '?') }, nil
    end

    if #missing == 0 then
        return 'spellsnone', {}, nil
    end

    table.sort(missing, function(x, y)
        return x.lvl < y.lvl or (x.lvl == y.lvl and x.name < y.name)
    end)

    -- (a bard's are songs, a ninja's ninjutsu)
    local what = ({ [10] = 'songs', [13] = 'ninjutsu' })[main] or (#missing == 1 and 'spell' or 'spells')
    if what == 'songs' and #missing == 1 then
        what = 'song'
    end

    local lines, cur = {}, line(bot, 'spellshead', { n = #missing, what = what })
    local first = true
    for k, m in ipairs(missing) do
        local piece = string.format('%s (%s%d)', m.name, m.sub and 'sub ' or '', m.lvl)
        local sep = first and '' or ', '
        if #cur + #sep + #piece > LINE_MAX then
            lines[#lines + 1] = cur
            if #lines >= SPELL_LINES then
                lines[#lines] = string.format('%s ...and %d more', cur:sub(1, LINE_MAX - 16), #missing - k + 1)
                cur = nil
                break
            end

            cur, sep = piece, ''
        else
            cur = cur .. sep .. piece
        end

        first = false
    end

    if cur then
        lines[#lines + 1] = cur
    end

    return 'spellslist', { lines = lines }, nil
end

-- ---- "lot on the X" (2026-12-02) ------------------------------------------------------------------------------------
local lotFor
local function itemName(id)
    local ok, n = pcall(function()
        return GetReadOnlyItem(id):getName()
    end)

    return ok and type(n) == 'string' and n or tostring(id)
end

local function words(s)
    local out = {}
    s = string.lower(s):gsub("'", '')
    for w in s:gmatch('[%w%+]+') do
        out[#out + 1] = w
    end

    return out
end

local FILLER = { the = true, teh = true, a = true, an = true, that = true, this = true, those = true, these = true, one = true,
    please = true, pls = true, plz = true, ['for'] = true, me = true, us = true, it = true, item = true, drop = true,
    -- (2026-12-02 session A: "roll on pneuma if you want it", "ok all need lot on it") conditions and chatter
    ['if'] = true, you = true, want = true, wanna = true, need = true, can = true, use = true, ok = true, okay = true, k = true,
    now = true, ['then'] = true, too = true, also = true, guys = true, thanks = true, thx = true, ty = true, first = true }

-- the item words of a request without the filler ("the", "please"): for "I can't find ..."
local function itemWords(query)
    local out = {}
    for _, w in ipairs(words(query)) do
        if not FILLER[w] then
            out[#out + 1] = w
        end
    end

    return table.concat(out, ' ')
end

-- the pool items the player's words name: every word (a prefix is enough) appears in the item's name
local function matchPool(items, query)
    local q = {}
    for _, w in ipairs(words(query)) do
        if not FILLER[w] then
            q[#q + 1] = w
        end
    end

    if #q == 0 then
        return {}
    end

    local found, seen = {}, {}
    for _, it in ipairs(items) do
        if it.id and it.id ~= 0 then
            local nameWords = words(itemName(it.id):gsub('[_%.]', ' '))
            local all = true
            local i = 1
            while i <= #q do
                local w = q[i]
                local hit, joined = false, false
                for _, n in ipairs(nameWords) do
                    -- ("empress hair pin": two of the player's words written as one word of the name; before the prefix
                    -- test, which "hair" alone would pass and leave "pin" unmatched)
                    if q[i + 1] and n:sub(1, #w + #q[i + 1]) == w .. q[i + 1] then
                        hit, joined = true, true
                    end

                    hit = hit or n:sub(1, #w) == w
                end

                all = all and hit
                i = i + (joined and 2 or 1)
            end

            if all then
                found[#found + 1] = it
                seen[it.id] = true
            end
        end
    end

    -- (the same item twice: the oldest one)
    table.sort(found, function(x, y)
        return (x.timestamp or 0) < (y.timestamp or 0)
    end)

    return found, seen
end

lotFor = function(bot, from, player, query, plain)
    if not player then
        return nil
    end

    local okP, pool = pcall(function()
        return bot:getTreasurePool()
    end)
    local items, members = {}, {}
    if okP and pool then
        pcall(function()
            items, members = pool:getItems() or {}, pool:getMembers() or {}
        end)
    end

    local shared = false
    for _, m in ipairs(members) do
        pcall(function()
            shared = shared or m:getID() == player:getID()
        end)
    end

    -- (2026-12-04 talk test: "lot on the item" was answered with: i don't see "" in the pool) no item named: the
    -- pool's own items are meant; one is asked about by name, several get "which one?"
    local named = itemWords(query) ~= ''
    if not shared or #items == 0 then
        return plain and (named and 'lotnone' or 'lotempty') or nil, { item = itemWords(query) }, nil
    end

    local found, ids = {}, {}
    if named then
        found, ids = matchPool(items, query)
    elseif plain then
        for _, it in ipairs(items) do
            if it.id and it.id ~= 0 and not ids[it.id] then
                found[#found + 1] = it
                ids[it.id] = true
            end
        end
    end
    if #found == 0 then
        if not plain then
            return nil -- ("take the lead": not about loot)
        end

        return 'lotnone', { item = itemWords(query) }, nil
    end

    local distinct = {}
    for id in pairs(ids) do
        distinct[#distinct + 1] = itemName(id):gsub('_', ' ')
    end

    if #distinct > 1 then
        table.sort(distinct)
        -- (2026-12-02 review) the natural answer is the item's name ("the empress one"): it is kept as an open question
        ask(bot, from, { which = found, at = os.time() })
        return 'lotwhich', { items = table.concat(distinct, ', ') }, nil
    end

    if type(L.launcherPassesLoot) == 'function' and L.launcherPassesLoot() then
        return 'lotoff', {}, nil
    end

    local it = found[1]
    local name = itemName(it.id):gsub('_', ' ')
    -- (2026-12-02 loot fuzz) a Rare item it holds already: it can't have a second one
    local okR, rareHeld = pcall(function()
        return bit.band(tonumber(GetReadOnlyItem(it.id):getFlag()) or 0, xi.itemFlag.RARE) ~= 0 and bot:hasItem(it.id)
    end)
    if okR and rareHeld then
        return 'lotrare', { item = name }, nil
    end

    -- (2026-12-02) it asked for this drop already: "yotri and grunug lot the faceguard" is the answer, no second question
    local own = confirms[string.format('%d:%s', bot:getID(), tostring(from))]
    if own and own.want and own.lot.id == it.id and os.time() - own.at <= (own.ttl or CONFIRM_FOR) then
        confirms[string.format('%d:%s', bot:getID(), tostring(from))] = nil
        if L.mode('loot') == 'on' and type(L.directLoot) == 'function' then
            L.directLoot(own.lot.slot, own.lot.id, own.lot.ts, bot:getID(), from)
        end

        return 'wantyes', { item = name }, nil
    end

    for _, lt in ipairs(it.lotters or {}) do
        local okM, mid = pcall(function()
            return lt.member:getID()
        end)
        if okM and mid == bot:getID() and (tonumber(lt.lot) or 0) == 0 then
            return 'lotpassed', { item = name }, nil
        end
    end

    -- (the player lotted already: it asks to roll too, rather than asking the player to pass)
    local playerLotted = false
    for _, lt in ipairs(it.lotters or {}) do
        local okM, mid = pcall(function()
            return lt.member:getID()
        end)
        playerLotted = playerLotted or (okM and mid == player:getID() and (tonumber(lt.lot) or 0) > 0)
    end

    ask(bot, from, { lot = { slot = it.slotId, id = it.id, ts = it.timestamp or 0, name = name }, at = os.time() })
    return playerLotted and 'lotalso' or 'lotask', { item = name }, nil
end

-- ---- the pool, to the whole party (2026-12-02 play test, the user) -----------------------------------------------------
-- "who wants the X?": each bot that wants it asks again in its own words (and its question is open again: "yes", a
-- name, "all need lot"); "who wants the loot?": each bot lists what it wants; "everyone roll on the X": every bot that
-- wants it lots ("if you need it" / "need roll": only those that can use it now). Nobody: one bot says so.
local function plainItem(id)
    return (itemName(id):gsub('_', ' '))
end

-- "a", "a and b", "a, b and c"
local function joinAnd(list)
    if #list <= 1 then
        return list[1] or ''
    end

    return table.concat(list, ', ', 1, #list - 1) .. ' and ' .. list[#list]
end

local function poolTalk(player, from, bots, kind, query, mode, explicit)
    if L.mode('jobtalk') ~= 'on' or #bots == 0 or type(L.poolWants) ~= 'function' then
        return false
    end

    local okW, entries = pcall(L.poolWants, bots[1])
    entries = okW and entries or {}
    local function say(bot, what, vars, wait)
        local text = line(bot, what, vars)
        L.log('jobtalk', string.format('%s (party) <- %s: %s -> says: %s', bot:getName(), from, kind, text))
        queue(bot, from, 'party', text, wait or 0)
    end

    local function blocked()
        if type(L.launcherPassesLoot) == 'function' and L.launcherPassesLoot() then
            say(bots[1], 'lotoff', {})
            return true
        end

        return false
    end

    -- (2026-12-02, the user) "roll all", "need roll everything": each bot lots on every drop it wants (needs: can use
    -- now), and says so once, listing them
    if kind == 'poolroll' and query == '*' then
        if blocked() then
            return true
        end

        local wait, any = 0, false
        for _, m in ipairs(bots) do
            local mine = {}
            for _, e in ipairs(entries) do
                for _, w in ipairs(e.wants) do
                    if w.bot:getID() == m:getID() and w.lot == nil and (mode ~= 'need' or w.info.now) then
                        local k = string.format('%d:%s', m:getID(), tostring(from))
                        if confirms[k] and confirms[k].lot and confirms[k].lot.id == e.row.id then
                            confirms[k] = nil
                        end

                        if L.mode('loot') == 'on' and type(L.directLoot) == 'function' then
                            L.directLoot(e.row.slot, e.row.id, e.row.ts, m:getID(), from)
                        end

                        mine[#mine + 1] = plainItem(e.row.id)
                    end
                end
            end

            if #mine > 0 then
                -- (no "lotting on ...": the game shows the lots)
                L.log('jobtalk', string.format('%s (party) <- %s: poolroll all -> lots on %s', m:getName(), from, joinAnd(mine)))
                any = true
            end
        end

        if not any then
            say(bots[1], 'poolnone', {})
        end

        return true
    end

    -- the drops the words name (one of each); none named: all of them
    local targets = entries
    if query and itemWords(query) ~= '' then
        local rows = {}
        for _, e in ipairs(entries) do
            rows[#rows + 1] = { id = e.row.id, slotId = e.row.slot, timestamp = e.row.ts, e = e }
        end

        local found = matchPool(rows, query)
        if #found == 0 then
            if kind == 'poolask' or not explicit then
                return false -- ("who wants to go to jeuno?", "everyone ready to roll?": not about the pool)
            end

            say(bots[1], 'lotnone', { item = itemWords(query) })
            return true
        end

        targets = {}
        local seen = {}
        for _, f in ipairs(found) do
            if not seen[f.id] then
                seen[f.id] = true
                targets[#targets + 1] = f.e
            end
        end
    elseif #entries == 0 then
        return false
    end

    if kind == 'poolask' and (not query or query == '') then
        -- "who wants the loot?": each bot names what it wants
        local wait, any = 0, false
        for _, m in ipairs(bots) do
            local mine = {}
            for _, e in ipairs(entries) do
                for _, w in ipairs(e.wants) do
                    if w.bot:getID() == m:getID() and w.lot ~= 0 then
                        mine[#mine + 1] = plainItem(e.row.id)
                    end
                end
            end

            if #mine > 0 then
                say(m, 'poollist', { items = joinAnd(mine) }, wait)
                wait, any = wait + math.random(2, 4), true
            end
        end

        if not any then
            say(bots[1], 'poolnone', {})
        end

        return true
    end

    if kind == 'poolask' then
        -- "who wants the X?": each bot that wants it asks again
        local wait = 0
        for i, e in ipairs(targets) do
            local any = false
            for _, w in ipairs(e.wants) do
                if w.lot == nil then
                    pcall(L.lootSay, 'want', { bot = w.bot, player = from, id = e.row.id, item = plainItem(e.row.id), info = w.info,
                        slot = e.row.slot, ts = e.row.ts, left = e.row.leftSec, others = wait })
                    any, wait = true, wait + math.random(2, 4)
                elseif w.lot > 0 then
                    say(w.bot, 'poollotted', { item = plainItem(e.row.id) }, wait)
                    any, wait = true, wait + math.random(2, 4)
                end
            end

            if not any then
                say(bots[1], 'poolnobody', { item = plainItem(e.row.id) }, wait)
                wait = wait + 2
            end

            if i >= 3 then
                break
            end
        end

        return true
    end

    -- "everyone roll on the X"
    if #targets > 1 then
        local list = {}
        for _, e in ipairs(targets) do
            list[#list + 1] = plainItem(e.row.id)
        end

        say(bots[1], 'lotwhich', { items = table.concat(list, ', ') })
        return true
    end

    if blocked() then
        return true
    end

    local e = targets[1]
    local name = plainItem(e.row.id)
    local rolling, later = {}, {}
    for _, w in ipairs(e.wants) do
        if w.lot == nil and (mode ~= 'need' or w.info.now) then
            rolling[#rolling + 1] = w.bot
        elseif w.lot == nil then
            later[#later + 1] = w.bot:getName()
        end
    end

    if #rolling == 0 then
        if #later > 0 then
            -- (2026-12-02 session A: "nobody needs it" was a dead end) ask: should they roll? Their questions are open
            -- (want, group): yes - they all lot; no - they all stay out
            for _, w in ipairs(e.wants) do
                if w.lot == nil then
                    confirms[string.format('%d:%s', w.bot:getID(), tostring(from))] = { lot = { slot = e.row.slot, id = e.row.id, ts = e.row.ts, name = name },
                        at = os.time(), ttl = math.max(30, (e.row.leftSec or 60) + 5), want = true, group = true, line = lastLine[tostring(from)] }
                end
            end

            say(bots[1], 'poolnoneed', { item = name, who = joinAnd(later), they = #later == 1 and later[1] or 'they' })
        else
            say(bots[1], 'poolnobody', { item = name })
        end

        return true
    end

    for _, m in ipairs(rolling) do
        local k = string.format('%d:%s', m:getID(), tostring(from))
        if confirms[k] and confirms[k].lot and confirms[k].lot.id == e.row.id then
            confirms[k] = nil
        end

        if L.mode('loot') == 'on' and type(L.directLoot) == 'function' then
            L.directLoot(e.row.slot, e.row.id, e.row.ts, m:getID(), from)
        end

        L.log('jobtalk', string.format('%s (party) <- %s: poolroll %s -> lots', m:getName(), from, name)) -- (no line: the game shows it)
    end

    return true
end

-- (2026-12-02 play test: "all need lot" for fire iii also answered asks about a wisdom ring already handed out) a loot
-- question whose drop has left the pool is closed
local function inPool(bot, lot)
    local ok, items = pcall(function()
        return bot:getTreasurePool():getItems()
    end)

    if not ok or type(items) ~= 'table' then
        return true -- (unknown: kept)
    end

    for _, it in ipairs(items) do
        if it.slotId == lot.slot and it.id == lot.id and ((lot.ts or 0) == 0 or it.timestamp == lot.ts) then
            return true
        end
    end

    return false
end

local function dropStale(bot, from)
    local k = string.format('%d:%s', bot:getID(), tostring(from))
    local c = confirms[k]
    if c and c.lot and not inPool(bot, c.lot) then
        confirms[k] = nil
    end
end

local function wantKey(c)
    return string.format('%s:%s:%s', tostring(c.lot.slot), tostring(c.lot.id), tostring(c.lot.ts))
end

-- (2026-12-02 play test: one "yes" made bots lot on two different drops) loot asks about several drops: a bare answer
-- is for the drop asked about last
local function newestWantKey(bots, from)
    local best
    for _, m in ipairs(bots) do
        local c = confirms[string.format('%d:%s', m:getID(), tostring(from))]
        if c and c.want and not c.pick and os.time() - c.at <= (c.ttl or CONFIRM_FOR) then
            if not best or c.at > best.at or (c.at == best.at and (c.lot.ts or 0) > (best.lot.ts or 0)) then
                best = c
            end
        end
    end

    return best and wantKey(best) or nil
end

-- (2026-12-04, the user: name the job) back to its usual job for the player it holds a job for: the answer to each
-- outcome of api.release
local function backTo(bot, player, want)
    local _, code = api.release(bot, player)
    local map = { done = 'yes', soon = 'soon', trip = 'tripgo', queued = 'queued', busy = 'fight', battlefield = 'bf' }
    return map[code] or 'cant', { want = want, time = api.tripText() }, nil
end

local function decide(bot, from, kind, main, sub, clear)
    local player = GetPlayerByName and GetPlayerByName(from) or nil
    local key = string.format('%d:%s', bot:getID(), tostring(from))
    if kind == 'alllot' then
        kind = 'yes' -- (to one bot: its own go-ahead)
    end

    if kind == 'unclear' then
        -- (2026-12-02, the user) a mixed answer: ask, and keep the question open
        local c = confirms[key]
        if c and os.time() - c.at <= (c.ttl or CONFIRM_FOR) then
            return 'unclear', {}, nil
        end

        return nil
    end

    if kind == 'yes' or kind == 'no' then
        local c = confirms[key]
        confirms[key] = nil
        if not c or os.time() - c.at > (c.ttl or CONFIRM_FOR) or not player then
            return nil -- (not an answer to its question: ordinary chat)
        end

        if kind == 'no' then
            -- (2026-12-02) "no" to "I want that": it stays out of that drop (no lot at the last call)
            if c.want and type(L.declineLoot) == 'function' then
                L.declineLoot(c.lot.slot, c.lot.id, c.lot.ts, bot:getID())
                return 'wantno', {}, nil
            end

            -- (2026-12-04 review) a no to a supply question stands half an hour (it asked every 5 minutes)
            if c.shop then
                supplyWarned[key] = os.time() + SUPPLY_NO_GAP - SUPPLY_GAP
            end

            return 'nevermind', {}, nil
        end

        if c.want then
            -- the player answered its own "I want that": it lots at once, as on a drop the player gave it (the memory, if
            -- the piece is notable, comes when it wins: bots_live_loot.lua)
            if L.mode('loot') == 'on' and type(L.directLoot) == 'function' then
                L.directLoot(c.lot.slot, c.lot.id, c.lot.ts, bot:getID(), from)
            end

            return 'wantyes', { item = c.lot.name }, nil
        end

        if c.shop then
            return doShop(bot, from, player)
        end

        if c.sell then
            return doSell(bot, from, player)
        end

        if c.lot then
            if L.mode('loot') == 'on' and type(L.directLoot) == 'function' then
                L.directLoot(c.lot.slot, c.lot.id, c.lot.ts, bot:getID(), from)
            end

            return 'lotyes', { item = c.lot.name }, string.format('was given the %s by %s and lotted on it', c.lot.name, from)
        end

        if c.fav then
            if L.mode('jobtalk') ~= 'on' or not L.fav then
                return 'favdone', { favs = L.fav and L.fav.text(c.fav) or '?' }, nil
            end

            local now = L.fav.set(bot, c.fav, from)
            return 'favdone', { favs = L.fav.text(now) }, string.format('changed its favorite jobs to %s because %s asked', L.fav.text(now), from)
        end

        if c.release then
            return backTo(bot, player, c.releaseTo)
        end

        return doChange(bot, from, player, c.main, c.sub, c.friend)
    end

    local liked, all = likes(bot)
    if kind == 'jobs' or kind == 'list' or kind == 'likes' then
        return jobsReport(bot)
    elseif kind == 'has' then
        for _, e in ipairs(all) do
            if e.job == main then
                return 'has', { job = string.lower(api.NAMES[main] or '?'), lvl = e.level }, nil
            end
        end

        return 'hasnot', { job = string.lower(api.NAMES[main] or '?') }, nil
    elseif kind == 'spells' then
        return spellsAnswer(bot)
    elseif kind == 'lotfor' then
        return lotFor(bot, from, player, main, clear)
    elseif kind == 'favfocus' or kind == 'favadd' or kind == 'favdrop' then
        -- (D1) only a friend may change them; always asked first, saying what it means for its gear
        if not player or not L.fav then
            return nil
        end

        if not friendly(bot, from) then
            return 'favfriend', {}, nil
        end

        local op = ({ favfocus = 'focus', favadd = 'add', favdrop = 'drop' })[kind]
        local list, why = L.fav.propose(bot, op, main)
        if not list then
            local map = { same = 'favsame', notlevelled = 'favnolevel', last = 'favlast', full = 'favfull' }
            return map[why] or 'favsame', { job = string.lower(api.NAMES[main] or '?'), favs = L.fav.text(L.fav.get(bot)) }, nil
        end

        ask(bot, from, { fav = list, at = os.time() })
        local key = string.format('favask_%s', op)
        if op == 'add' and #list > L.fav.size(bot) then
            key = 'favask_addmore'
        end

        return key, { job = string.lower(api.NAMES[main] or '?'), old = string.lower(api.NAMES[why] or '?') }, nil
    elseif kind == 'shop' then
        -- (named or by tell only: an unnamed "go get better gear" never sends the whole party away)
        if
            not player or
            not (friendly(bot, from) or api.inParty(bot, player:getID()))
        then
            return nil
        end

        -- (2026-12-03, the user) low on its supplies with no gil for any: it says what it needs instead of going
        if type(L.supplyNeed) == 'function' then
            -- (2026-12-03 review) each supply on its own: refused only when none that is low can be bought
            local okA, needA = pcall(L.supplyNeed, bot, 'ammo')
            local okS, needS = pcall(L.supplyNeed, bot, 'shihei')
            needA, needS = okA and needA or nil, okS and needS or nil
            local short = (needA and needA.can == 0) and needA or ((needS and needS.can == 0) and needS or nil)
            if short and not ((needA and needA.can > 0) or (needS and needS.can > 0)) then
                return 'shopgil', { what = supplyWord(short), gil = short.gil }, nil
            end
        end

        if api.needsTrip(player, bot) then
            ask(bot, from, { shop = true, at = os.time() })
            return 'tripshop', { time = api.tripText() }, nil
        end

        return doShop(bot, from, player)
    elseif kind == 'change' then
        if not player then
            return nil
        end

        main = main or bot:getMainJob() -- ("change your sub to whm": the main stays)

        local want = wantText(main, sub)
        local level = 0
        for _, e in ipairs(all) do
            if e.job == main then
                level = e.level
            end
        end

        -- (2026-12-14) a member whose jobs its owner chooses (design 3.2): its squad record decides what it can take
        -- (xi.botJob.request), not the levels on its character, and it does not turn its owner down
        local ownerChooses = false
        -- (2026-12-15: only with alliances switched on; off, as in the release)
        if
            xi.v2.party.alliancesOn() and
            xi.v2.member and
            type(xi.v2.member.control) == 'function' and
            xi.v2.member.control(bot, 'job') == 'owner'
        then
            ownerChooses = select(2, xi.v2.member.cardOf(bot)) == player:getID()
        end

        if level == 0 and not ownerChooses then
            return 'lacks', { job = string.lower(api.NAMES[main] or '?'), jobs = names(all) }, nil
        end

        -- on that job already: say so (no question, no sub-only change)
        local okA, aCode = pcall(api.check, bot, main, sub)
        if okA and aCode == 'already' then
            return 'already', { cur = wantText(bot:getMainJob(), bot:getSubJob()) }, nil
        end

        -- (2026-12-04, the user: name the job) its usual job, named by the player it holds a job for: it goes back, no
        -- friendship rules (it is its own job); in the field it asks first (a town trip)
        local okH, held = pcall(api.isHeld, bot)
        if okH and held and bot:getCharVar('[BotJob]Holder') == player:getID() and main == bot:getCharVar('[BotJob]PrevMain') then
            if api.needsTrip(player, bot) then
                ask(bot, from, { release = true, releaseTo = want, at = os.time() })
                return 'tripask', { want = want, low = '', time = api.tripText() }, nil
            end

            -- (not plainly a request, "rdm might be nice": it asks first, as any change)
            if not clear then
                ask(bot, from, { release = true, releaseTo = want, at = os.time() })
                return 'ask', { want = want }, nil
            end

            return backTo(bot, player, want)
        end

        local friend = friendly(bot, from) or ownerChooses
        if not friend then
            if not api.inParty(bot, player:getID()) then
                return 'invite', {}, nil
            end

            local isLiked = false
            for _, e in ipairs(liked) do
                if e.job == main then
                    isLiked = true
                end
            end

            local window = math.floor(os.time() / 1800)
            local agrees = isLiked or (level >= bot:getMainLvl() * 0.75 and hash(string.format('%s%d%d', okBorn and BORN.of(bot) or bot:getName(), main, window)) % 2 == 0)
            if not agrees then
                local top = liked[1] and string.lower(liked[1].name) or string.lower(api.NAMES[bot:getMainJob()] or '?')
                -- (2026-12-03, the user) say what would help (how well it knows you: bots_friends.lua's [BotF] points,
                -- a friend at FRIEND_AT), and remember the request: it offers by itself once it counts you a friend
                local known = tonumber(bot:getCharVar(string.format('[BotF]%s', tostring(from)))) or 0
                refusedAsks[string.format('%d:%s', bot:getID(), tostring(from))] = { botId = bot:getID(), from = from, main = main, sub = sub, at = os.time() }
                return known >= FRIEND_AT / 2 and 'nosoon' or 'nonew', { job = string.lower(api.NAMES[main] or '?'), lvl = level, top = top },
                    string.format('turned down %s: asked to play %s, only level %d there, mostly plays %s', from, string.lower(api.NAMES[main] or '?'), level, top)
            end
        end

        -- not plainly a request, or a job far below the asker's level: ask first
        local mine = 0
        pcall(function()
            mine = player:getMainLvl()
        end)

        if api.needsTrip(player, bot) then
            -- in the field it would have to go to town (gone for the call timer): always ask first, so nobody loses a
            -- party member to a stray line
            ask(bot, from, { main = main, sub = sub, at = os.time(), friend = friend })
            return 'tripask', { want = want, time = api.tripText(), low = level < mine - LOW_GAP and string.format(' (my %s is only %d)', string.lower(api.NAMES[main] or '?'), level) or '' }, nil
        elseif not clear then
            ask(bot, from, { main = main, sub = sub, at = os.time(), friend = friend })
            return 'ask', { want = want }, nil
        end

        -- (2026-12-01) in town a clear request is done at once, whatever the level: switching back is easy, and the
        -- bot says what it changed to. (A trip to town still asks first, with the low level in the question.)

        return doChange(bot, from, player, main, sub, friend)
    end

    return nil
end

-- handle a line for this bot; true when it is answered here (not passed on). forward(): the normal chat path.
-- a line that only names the bot it picks: "grunek", "no, grunek", "just grunek" (its name already taken out)
local PICK_WORDS = { no = true, just = true, only = true, the = true, one = true, please = true, ok = true, yes = true,
    ['then'] = true, ['and'] = true }
local function plainPick(bare)
    for w in bare:gmatch('%a+') do
        if not PICK_WORDS[w] then
            return false
        end
    end

    return true
end

local SILENT = { wantyes = true, lotyes = true }

local function handle(bot, from, text, channel, forward, after, named)
    dropStale(bot, from)
    -- (2026-12-02 review) the open question decides how an answer reads: "nah, i'm good" lets it lot, but cancels a job
    -- change ("want me on whm?")
    local key0 = string.format('%d:%s', bot:getID(), tostring(from))
    local open0 = confirms[key0]
    local ctx = (open0 and os.time() - open0.at <= (open0.ttl or CONFIRM_FOR) and not (open0.want or open0.lot or open0.which)) and 'other' or 'loot'
    -- (2026-12-02 review 2) its own name is no part of the answer ("no grunek", "go ahead grunek")
    local bare0 = clean(text)
    local myName = string.lower(bot:getName())
    for w in bare0:gmatch('%a+') do
        if w == myName or (#w >= 3 and myName:sub(1, #w) == w) then
            bare0 = bare0:gsub('%f[%a]' .. w .. '%f[%A]', ' ')
        end
    end

    local kind, main, sub, clear = intent(bare0, ctx)
    if kind == 'poolroll' then
        kind, clear = 'lotfor', true -- (to one bot: "roll on the X")
    elseif kind == 'poolask' then
        return false -- (the party answers those: the router)
    end
    -- a job question answered with its job: "yes, whm", "ok whm is fine", "yeah whm"
    if ctx == 'other' and (kind == nil or kind == 'change' or kind == 'has') then
        local bare = normalize(bare0)
        for w in bare:gmatch('%a+') do
            if ABBR[w] then
                bare = bare:gsub('%f[%a]' .. w .. '%f[%A]', ' ')
            end
        end

        local a = answerOf(bare:gsub('/', ' '), 'other')
        if a == 'yes' or a == 'no' then
            kind = a
        end
    end

    -- (2026-12-02 review) the answer to "which one do you mean: X, Y?": a name that picks one of them. It lots on it
    -- at once: the player already asked for it, a second "shall I?" would only be in the way
    local chosen = false
    local open = confirms[string.format('%d:%s', bot:getID(), tostring(from))]
    if (not kind or kind == 'lotfor' or kind == 'yes') and open and open.which and os.time() - open.at <= CONFIRM_FOR then
        local found, ids = matchPool(open.which, kind == 'lotfor' and main or text)
        local n = 0
        for _ in pairs(ids or {}) do
            n = n + 1
        end

        if n == 1 then
            kind, main, chosen = 'lotfor', (itemName(found[1].id):gsub('_', ' ')), true
        elseif kind == 'yes' then
            kind = nil -- ("yes" to "which one do you mean?" names none)
        end
    end

    -- (2026-12-02 review) the answer to "which of us should take it?": a line naming this bot picks it ("yotri", "no,
    -- yotri", "yotri take it"); the other bots that asked stay out
    if
        named and
        open and
        (open.pick or open.both) and
        open.want and
        os.time() - open.at <= (open.ttl or CONFIRM_FOR) and
        (kind == 'yes' or plainPick(bare0))
    then
        kind = 'yes'
        for key, other in pairs(confirms) do
            if other ~= open and (other.pick or other.both) and other.want and other.lot.id == open.lot.id and other.lot.slot == open.lot.slot and
                key:sub(-#tostring(from) - 1) == ':' .. tostring(from) then
                local otherId = tonumber(key:match('^(%d+):'))
                if otherId and type(L.declineLoot) == 'function' then
                    L.declineLoot(other.lot.slot, other.lot.id, other.lot.ts, otherId)
                end

                confirms[key] = nil
            end
        end
    end

    if not kind then
        return false
    end

    -- a new request or question moves on: a bare "yes" then answers only the questions about this line. A named one
    -- ("yes yotri") or a tell still answers that bot's own question (2026-12-01 test: "yes yotri" after a line to
    -- Grunug found Yotri's question gone).
    if kind ~= 'yes' and kind ~= 'no' and kind ~= 'unclear' then
        lastLine[tostring(from)] = lineSeq
    end

    local mode = L.mode('jobtalk')
    local ok, what, vars, event = pcall(decide, bot, from, kind, main, sub, clear)
    if ok and chosen and what == 'lotask' then
        ok, what, vars, event = pcall(decide, bot, from, 'yes')
    end

    if not ok then
        L.log('jobtalk', string.format('error: %s', tostring(what)))
        return false
    elseif not what then
        return false
    end

    local said = (type(vars) == 'table' and vars.lines) and table.concat(vars.lines, ' / ') or line(bot, what, vars)
    L.log('jobtalk', string.format('%s (%s) <- %s: %s -> says: %s%s%s', bot:getName(), channel, from, kind, said,
        event and string.format(' | diary: %s', event) or '', mode == 'on' and '' or ' [watch]'))
    if mode ~= 'on' then
        return false
    end

    lastChannel[string.format('%d:%s', bot:getID(), tostring(from))] = channel
    if event and type(xi.bots.diary) == 'function' then
        pcall(xi.bots.diary, bot, event, false) -- (the AI helper reads its recent events and remembers them)
    end

    -- (2026-12-02, the user: the game shows every lot and roll) "lotting on it" is not said in party chat; a tell still
    -- gets its answer
    if SILENT[what] and channel == 'party' then
        return true
    end

    -- (review 4) every answer, a decline too, is its own written line, with AI chat on or off: upstream's party chat
    -- answers only some lines (a full name, a '?', or by chance) and the AI may be down; the diary entry above still
    -- gives the AI the memory
    if type(vars) == 'table' and vars.lines then
        local wait = after or 0
        for _, text in ipairs(vars.lines) do
            queue(bot, from, channel, text, wait)
            wait = wait + 2 -- (in order, a moment apart)
        end

        return true
    end

    queue(bot, from, channel, said, after)
    return true
end

-- /tell. (review 4) Job talk comes after upstream's own tell handlers (teleport answers, sale offers, pearls, friend
-- requests and help offers, party join requests: bots.lua xi.bots.onTell), just before the bot's conversation
-- (bots_chat.lua B.onTell), so it never takes a line one of those would answer. Without bots_chat it wraps the whole
-- tell handler instead.
local okChat, CHAT = pcall(require, 'modules/custom/lua/bots_chat')
if okChat and type(CHAT) == 'table' and type(CHAT.onTell) == 'function' then
    local chatTell = CHAT.onTell
    CHAT.onTell = function(bot, from, text, ...)
        lineSeq = lineSeq + 1
        local rest = { ... }
        if L.mode('jobtalk') ~= 'off' and type(text) == 'string' and from then
            local handled = handle(bot, from, text, 'tell', function()
                chatTell(bot, from, text, unpack(rest))
            end, nil, true)

            if handled then
                return
            end
        end

        return chatTell(bot, from, text, ...)
    end
else
    local onTell = xi.bots.onTell
    xi.bots.onTell = function(bot, t)
        lineSeq = lineSeq + 1
        if
            L.mode('jobtalk') ~= 'off' and
            type(t) == 'table' and
            type(t.text) == 'string' and
            t.from
        then
            local handled = handle(bot, t.from, t.text, 'tell', function()
                onTell(bot, t)
            end, nil, true)

            if handled then
                return
            end
        end

        return onTell(bot, t)
    end
end

-- party chat, as in a real party:
--   * a line naming bots ("Nanaya, can you switch to whm?") goes to those bots;
--   * a bare "yes" / "no" goes to the bot that asked;
--   * a question to nobody in particular ("what jobs do you have?") is answered by every bot in the party, a few seconds
--     apart, in a random order;
--   * a request to nobody in particular ("can someone switch to whm?", or an unnamed "can you...") gets ONE volunteer:
--     a bot that has the job and would agree - the highest level, friends getting a 10-level head start - asks "i can go whm (20), want me
--     to?", and the player's yes makes it switch. If none has the job, one says so;
--   * vague instructions ("go back to your job") are not read: they go on to the normal chat; the player names the job,
--     or uses !botjob <Name> release.
local partyOrder = xi.bots.partyOrder
if type(partyOrder) == 'function' then
    -- the party's bots in the player's zone, and (second) the ones elsewhere: on a trip to town, or left behind
    local function partyBots(player)
        local out, away = {}, {}
        local okP, members = pcall(function()
            return player:getParty() or {}
        end)

        local myZone = nil
        pcall(function()
            myZone = player:getZoneID()
        end)

        for _, m in pairs(okP and members or {}) do
            local okB, isBot = pcall(function()
                return BotIsBot(m:getID())
            end)

            local okZ, zone = pcall(function()
                return m:getZoneID()
            end)

            if okB and isBot then
                if not myZone or not okZ or zone == myZone then
                    out[#out + 1] = m
                else
                    away[#away + 1] = m
                end
            end
        end

        return out, away
    end

    -- where the line names this bot: its full name, or a short form of 3+ letters that starts only its name in the
    -- party ("celes" for Celesdeaulois, "nan" for Nanaya; 2026-12-01 test). Common words and job names never count.
    local NOT_NAMES = { can = true, you = true, yes = true, the = true, ['and'] = true, ['for'] = true, are = true, any = true,
        all = true, who = true, how = true, get = true, ['not'] = true, now = true, out = true, our = true, one = true,
        two = true, back = true, okay = true, cool = true, sure = true, want = true, will = true, what = true, job = true,
        jobs = true, please = true, thanks = true, nice = true, good = true, has = true, have = true, play = true,
        everyone = true, anyone = true, someone = true, ok = true, yeah = true, nope = true, she = true, her = true, him = true,
        -- (2026-12-02 review) answer and loot words
        lot = true, lots = true, roll = true, take = true, mine = true, need = true, nah = true, yup = true, yep = true,
        wait = true, lol = true, pass = true, ahead = true, both = true, grab = true, dibs = true, free = true,
        hold = true, stop = true, later = true, never = true, fine = true, alright = true, absolutely = true, course = true,
        problem = true, worries = true, guest = true, yours = true, mind = true, cancel = true, thx = true, plz = true, pls = true,
        its = true, got = true, let = true, ill = true, don = true, gg = true, nobody = true, give = true, gets = true, next = true,
        time = true, sorry = true, stay = true, keep = true, tanking = true, just = true, only = true }
    local function nameAt(lower, bot, bots)
        local full = string.lower(bot:getName())
        local p = lower:find(string.format('%%f[%%a]%s%%f[%%A]', full)) -- (review: whole words, so "Ted" is not in "wanted")
        if p then
            return p
        end

        for st, word in lower:gmatch('()(%a+)') do
            if
                #word >= 3 and
                #word < #full and
                not NOT_NAMES[word] and
                not ABBR[word] and
                full:sub(1, #word) == word
            then
                local others = 0
                for _, o in ipairs(bots) do
                    if o ~= bot and string.lower(o:getName()):sub(1, #word) == word then
                        others = others + 1
                    end
                end

                if others == 0 then
                    return st
                end
            end
        end

        return nil
    end

    local function shuffled(list)
        local out = {}
        for i, v in ipairs(list) do
            out[i] = v
        end

        for i = #out, 2, -1 do
            local j = math.random(1, i)
            out[i], out[j] = out[j], out[i]
        end

        return out
    end

    local function levelOf(bot, job)
        local _, all = likes(bot)
        for _, e in ipairs(all) do
            if e.job == job then
                return e.level
            end
        end

        return 0
    end

    -- one bot offers to take the job; true when the line was answered here
    local function volunteer(player, bots, main, sub)
        local from = player:getName()
        local best, bestScore, holder, holderLvl = nil, -1, nil, 0
        for _, b in ipairs(bots) do
            local level = b:getMainJob() ~= main and levelOf(b, main) or 0 -- (review: one already on it isn't a volunteer)
            if level > 0 then
                if level > holderLvl then
                    holder, holderLvl = b, level
                end

                local friend = friendly(b, from)
                local isLiked = false
                for _, e in ipairs((likes(b))) do
                    if e.job == main then
                        isLiked = true
                    end
                end

                local agrees = friend or isLiked or level >= b:getMainLvl() * 0.75
                local score = level + (friend and 10 or 0) -- (a friend gets a head start, not a win over a much better-levelled bot)
                if agrees and score > bestScore then
                    best, bestScore = b, score
                end
            end
        end

        local want = wantText(main, sub)
        -- (2026-12-02 review) a bot already on that job says so, rather than "none of us has it"
        local onIt
        for _, b in ipairs(bots) do
            if b:getMainJob() == main then
                onIt = onIt or b
            end
        end

        local speaker, said
        if not best and onIt then
            speaker, said = onIt, line(onIt, 'already', { cur = wantText(onIt:getMainJob(), onIt:getSubJob()) })
        elseif best then
            ask(best, from, { main = main, sub = sub, at = os.time(), friend = friendly(best, from) })
            local trip = api.needsTrip(player, best)
            speaker, said = best, line(best, trip and 'tripvol' or 'volunteer', { want = want, job = string.lower(api.NAMES[main] or '?'), lvl = levelOf(best, main), time = api.tripText() })
        elseif holder then
            -- someone has it but nobody would: the best holder says why, as when asked directly
            local top = likes(holder)[1]
            speaker, said = holder, line(holder, 'no', { job = string.lower(api.NAMES[main] or '?'), lvl = holderLvl, top = top and string.lower(top.name) or string.lower(api.NAMES[holder:getMainJob()] or '?') })
        else
            speaker, said = bots[1], line(bots[1], 'nobody', { job = string.lower(api.NAMES[main] or '?') })
        end

        L.log('jobtalk', string.format('%s (party) <- %s: anyone %s -> %s%s', speaker:getName(), from, want, said,
            L.mode('jobtalk') == 'on' and '' or ' [watch]'))
        if L.mode('jobtalk') == 'on' then
            queue(speaker, from, 'party', said)
            return true
        end

        return false
    end

    xi.bots.partyOrder = function(player, text, ...)
        lineSeq = lineSeq + 1
        local rest = { ... }
        local taken = false
        if xi.v2.party and type(xi.v2.party.lineTaken) == 'function' then
            local okT, tk = pcall(xi.v2.party.lineTaken, player, text)
            taken = okT and tk
        end

        -- (a line a squad mate already took as a request is left alone, as bots.lua does)
        if
            L.mode('jobtalk') ~= 'off' and
            type(text) == 'string' and
            player and
            not taken
        then
            local from = player:getName()
            local lower = string.lower(text)
            local forwarded = false
            local function forward()
                if not forwarded then -- (once per line, however many named bots hand it to the normal chat)
                    forwarded = true
                    partyOrder(player, text, unpack(rest))
                end
            end

            local bots, away = partyBots(player)
            for _, m in ipairs(bots) do
                dropStale(m, from)
            end

            -- (2026-12-05 play test: a bot on its trip to town was asked by name, and a bot in the zone answered) a bot
            -- named in party chat answers wherever it is; in town it changes at once and comes back on the same timer.
            -- A line naming no bot stays with the bots in the player's zone.
            local everyBot = {}
            for _, list in ipairs({ bots, away }) do
                for _, m in ipairs(list) do
                    everyBot[#everyBot + 1] = m
                end
            end

            local kind, main, sub, explicit = intent(text)
            if kind and kind ~= 'yes' and kind ~= 'no' and kind ~= 'unclear' then
                lastLine[from] = lineSeq -- (also for lines no single bot handles: a volunteer, a question to all)
            end

            local named, namePos = {}, {}
            for _, m in ipairs(everyBot) do
                local pos = nameAt(lower, m, everyBot)
                if pos then
                    named[#named + 1] = m
                    namePos[m:getID()] = pos
                end
            end

            -- (2026-12-02 play test) "who wants the X?", "everyone roll on the X": the whole party. (session A) Names are
            -- no item words, and a line naming bots is for those bots ("keliusia lot on everything")
            local pk, pm, ps, pe = kind, main, sub, explicit
            if #named > 0 then
                local bare = ' ' .. lower .. ' '
                for _, m in ipairs(named) do
                    local full = string.lower(m:getName())
                    for w in lower:gmatch('%a+') do
                        if w == full or (#w >= 3 and full:sub(1, #w) == w) then
                            bare = bare:gsub('%f[%a]' .. w .. '%f[%A]', ' ')
                        end
                    end
                end

                pk, pm, ps, pe = intent(bare)
            end

            if (pk == 'poolask' or pk == 'poolroll') and poolTalk(player, from, #named > 0 and named or bots, pk, pm, ps, pe) then
                return
            end

            -- (2026-12-01 test) with only one bot in the party, an unnamed request or question is for that bot
            -- ("can you go shopping for a weapon?" got no answer). Not a bare yes/no: those answer open questions.
            if
                #named == 0 and
                #bots == 1 and
                kind and
                kind ~= 'yes' and
                kind ~= 'no'
            then
                named[1] = bots[1]
                namePos[bots[1]:getID()] = 1
            end

            if #named > 0 then
                -- 1. lines naming bots: each bot reads its own part, from its name to the next named bot ("Yotri can
                --    you go thf/mnk and Grunug can you go thf/war?"); the whole line when its part names no job
                --    ("Yotri and Grunug, can you go whm?")
                local at = {}
                for _, m in ipairs(named) do
                    at[#at + 1] = { bot = m, pos = namePos[m:getID()] }
                end

                table.sort(at, function(x, y)
                    return x.pos < y.pos
                end)

                -- Only clear lines are acted on (2026-12-01 decision): one request for all of them, or each bot's own
                -- part holding exactly one request with none before the first name. Anything else: "one at a time".
                local parts, own = {}, #at > 1
                for i, e in ipairs(at) do
                    parts[i] = text:sub(i == 1 and 1 or e.pos, at[i + 1] and (at[i + 1].pos - 1) or #text)
                    if requests(parts[i]) ~= 1 then
                        own = false
                    end
                end

                local whole = requests(text)
                if #at > 1 and requests(text:sub(1, at[1].pos - 1)) > 0 then
                    own = false
                end

                -- (2026-12-02 reviews) every named bot reads the whole line only when the parts before the last hold nothing
                -- but names and joining words ("yotri and grunug lot", "yotri, grunug and yupipi lot"); otherwise each
                -- reads its own part ("grunek no, celes go ahead", "celes take it, grunek next time", "thanks grunek.
                -- celes can you switch to whm?"), and a part with nothing in it does nothing
                local JOIN = { ['and'] = true, n = true, also = true, too = true, both = true, plus = true, ['or'] = true }
                local joinOnly = true
                for i = 1, #at - 1 do
                    local rest = string.lower(parts[i])
                    for _, m in ipairs(everyBot) do
                        local full = string.lower(m:getName())
                        for w in rest:gmatch('%a+') do
                            if w == full or (#w >= 3 and full:sub(1, #w) == w) then
                                rest = rest:gsub('%f[%a]' .. w .. '%f[%A]', ' ')
                            end
                        end
                    end

                    for w in rest:gmatch('%a+') do
                        joinOnly = joinOnly and JOIN[w] == true
                    end
                end

                -- (2026-12-02, the user: ask rather than guess) different instructions for different bots in one line:
                -- one at a time, by name - unless each named bot's part holds exactly one job request (the played form).
                -- (2026-12-04 review) only a line where some part means something here (a job request, an answer, a lot
                -- request): "yotri cure grunug" (upstream's spell request) and "thanks yotri and grunug" go on to upstream
                local meant = whole > 0
                for i = 1, #at do
                    meant = meant or (parts[i] and intent(parts[i]) ~= nil) or false
                end

                if #at > 1 and not joinOnly and not own and meant then
                    local said = line(at[1].bot, 'oneatatime', {})
                    L.log('jobtalk', string.format('%s (party) <- %s: %d bots named, mixed line -> says: %s', at[1].bot:getName(), from, #at, said))
                    if L.mode('jobtalk') == 'on' then
                        queue(at[1].bot, from, 'party', said)
                        return
                    end
                end

                local any = false
                if #at > 1 and whole > 1 and not own then
                    local said = line(at[1].bot, 'oneatatime', {})
                    L.log('jobtalk', string.format('%s (party) <- %s: %d bots, %d requests, unclear -> says: %s', at[1].bot:getName(), from, #at, whole, said))
                    if L.mode('jobtalk') == 'on' then
                        queue(at[1].bot, from, 'party', said)
                        return
                    end
                end

                for i, e in ipairs(at) do
                    local part = (#at > 1 and not joinOnly) and parts[i] or text
                    any = handle(e.bot, from, part, 'party', forward, (i - 1) * math.random(2, 4), true) or any
                end

                if any then
                    return
                end
            elseif kind == 'lotfor' and main and #bots > 1 and poolTalk(player, from, bots, 'poolroll', main,
                    (lower:find('%f[%a]needs?%f[%A]') and not lower:find('%f[%a]wants?%f[%A]')) and 'need' or 'want', true) then
                -- (2026-12-02 play test) "roll on the X" naming no bot: every bot that wants it lots
                return
            elseif kind == 'alllot' then
                -- (2026-12-02, the user) "all need lot", "lot if you need": every bot with an open ask lots (they roll)
                local any, wait = false, 0
                local nk = newestWantKey(bots, from)
                for _, m in ipairs(bots) do
                    local c = confirms[string.format('%d:%s', m:getID(), tostring(from))]
                    if
                        c and
                        c.want and
                        wantKey(c) == nk and
                        os.time() - c.at <= (c.ttl or CONFIRM_FOR) and
                        handle(m, from, 'yes', 'party', forward, wait)
                    then
                        any = true
                        wait = wait + math.random(1, 3)
                    end
                end

                if any then
                    return
                end
            elseif kind == 'unclear' then
                -- (2026-12-02, the user) a mixed bare answer: one bot with an open question asks "yes or no?"
                for _, m in ipairs(bots) do
                    local c = confirms[string.format('%d:%s', m:getID(), tostring(from))]
                    if c and os.time() - c.at <= (c.ttl or CONFIRM_FOR) and (c.want or c.line == lastLine[from]) and handle(m, from, text, 'party', forward) then
                        return
                    end
                end
            elseif kind == 'yes' or kind == 'no' then
                -- 2. a bare yes / no: the bots that asked about the player's latest job-talk line
                -- (2026-12-02) a bare yes to two bots that both want the same drop: neither lots, one asks who should
                local wanters, unclear = {}, {}
                -- (2026-12-02 review) the open questions a bare yes/no can answer: loot asks by their own time limit,
                -- the others about the player's latest job-talk line. A job question and a loot ask both open: only the
                -- newer kind (one "yes" must not both change a job and give a drop)
                local open, newestWant, newestOther = {}, -1, -1
                for _, m in ipairs(bots) do
                    local c = confirms[string.format('%d:%s', m:getID(), tostring(from))]
                    -- (a "which of us?" is answered only by a name)
                    if c and not c.pick and os.time() - c.at <= (c.ttl or CONFIRM_FOR) and (c.want or c.line == lastLine[from]) then
                        open[m:getID()] = c
                        if c.want then
                            newestWant = math.max(newestWant, c.at)
                        else
                            newestOther = math.max(newestOther, c.at)
                        end
                    end
                end

                local nk = newestWantKey(bots, from)
                for id, c in pairs(open) do
                    if (c.want and newestOther > newestWant) or (not c.want and newestWant > newestOther) or (c.want and wantKey(c) ~= nk) then
                        open[id] = nil
                    end
                end

                for _, m in ipairs(bots) do
                    local c = open[m:getID()]
                    if c and c.want then
                        local k = string.format('%s:%s:%s', tostring(c.lot.slot), tostring(c.lot.id), tostring(c.lot.ts))
                        wanters[k] = wanters[k] or {}
                        table.insert(wanters[k], m)
                    end
                end

                for _, list in pairs(wanters) do
                    local asked, group = true, true
                    for _, m in ipairs(list) do
                        local cm = confirms[string.format('%d:%s', m:getID(), tostring(from))]
                        asked = asked and (cm.both == true or cm.group == true)
                        group = group and cm.group == true
                    end

                    -- (2026-12-02 session A) "should they roll?" answered no: they all stay out
                    if #list > 1 and kind == 'no' and group then
                        for _, m in ipairs(list) do
                            local k = string.format('%d:%s', m:getID(), tostring(from))
                            local cm = confirms[k]
                            if type(L.declineLoot) == 'function' then
                                L.declineLoot(cm.lot.slot, cm.lot.id, cm.lot.ts, m:getID())
                            end

                            confirms[k] = nil
                            unclear[m:getID()] = true
                        end

                        if L.mode('jobtalk') == 'on' then
                            queue(list[1], from, 'party', line(list[1], 'wantno', {}))
                        end

                        asked = false
                    end

                    -- "no" to "should we both roll?": then which one? (a name answers it)
                    if #list > 1 and kind == 'no' and asked and not group then
                        for _, m in ipairs(list) do
                            unclear[m:getID()] = true
                            local cm = confirms[string.format('%d:%s', m:getID(), tostring(from))]
                            cm.both, cm.pick, cm.at = nil, true, os.time()
                        end

                        local c = confirms[string.format('%d:%s', list[1]:getID(), tostring(from))]
                        local said = line(list[1], 'wantpick', { item = c.lot.name })
                        L.log('jobtalk', string.format('%s (party) <- %s: no to both rolling on %s -> says: %s', list[1]:getName(), from, c.lot.name, said))
                        if L.mode('jobtalk') == 'on' then
                            queue(list[1], from, 'party', said)
                        end
                    end

                    -- the first bare yes: "should we both roll?"; a yes after that question: they all lot and roll
                    if #list > 1 and kind == 'yes' and not asked then
                        for _, m in ipairs(list) do
                            unclear[m:getID()] = true
                            local cb = confirms[string.format('%d:%s', m:getID(), tostring(from))]
                            cb.both, cb.at = true, os.time() -- (its question is the newest now)
                        end

                        local c = confirms[string.format('%d:%s', list[1]:getID(), tostring(from))]
                        local said = line(list[1], 'wantwho', { item = c.lot.name, who = #list == 2 and 'both' or 'all' })
                        L.log('jobtalk', string.format('%s (party) <- %s: yes, but %d bots want %s -> says: %s', list[1]:getName(), from, #list, c.lot.name, said))
                        if L.mode('jobtalk') == 'on' then
                            queue(list[1], from, 'party', said)
                        end
                    end
                end

                if kind == 'no' then
                    local first
                    for _, m in ipairs(bots) do
                        local k = string.format('%d:%s', m:getID(), tostring(from))
                        local c = confirms[k]
                        -- (not the bots that asked "which of us?" on this very line)
                        if c and c.pick and c.want and not unclear[m:getID()] and os.time() - c.at <= (c.ttl or CONFIRM_FOR) then
                            if type(L.declineLoot) == 'function' then
                                L.declineLoot(c.lot.slot, c.lot.id, c.lot.ts, m:getID())
                            end

                            confirms[k] = nil
                            unclear[m:getID()] = true
                            first = first or m
                        end
                    end

                    if first and L.mode('jobtalk') == 'on' then
                        queue(first, from, 'party', line(first, 'wantno', {}))
                    end
                end

                local any, wait = next(unclear) ~= nil, 0
                for _, m in ipairs(bots) do
                    local c = confirms[string.format('%d:%s', m:getID(), tostring(from))]
                    if
                        not unclear[m:getID()] and
                        open[m:getID()] ~= nil and
                        handle(m, from, text, 'party', forward, wait)
                    then
                        any = true
                        wait = wait + math.random(1, 3)
                    end
                end

                if any then
                    return
                end
            elseif kind == 'jobs' or kind == 'list' or kind == 'likes' or kind == 'has' or kind == 'spells' then
                -- 3. a question to everyone: each bot answers, a few seconds apart, in a random order
                local any, wait = false, 0
                for _, m in ipairs(shuffled(bots)) do
                    any = handle(m, from, text, 'party', forward, wait) or any
                    wait = wait + math.random(4, 7) -- (a report may be two or more lines: they don't interleave)
                end

                if any then
                    return
                end
            elseif kind == 'change' and #bots > 0 then
                -- 4. a request to nobody in particular: one volunteer
                if volunteer(player, bots, main, sub) then
                    return
                end
            end

            -- (2026-12-02 review) a line naming nobody that answers a bot's "which one do you mean?"
            if not kind and #named == 0 then
                for _, m in ipairs(bots) do
                    local c = confirms[string.format('%d:%s', m:getID(), tostring(from))]
                    if c and c.which and handle(m, from, text, 'party', forward, nil, true) then
                        return
                    end
                end
            end

            -- (2026-12-02 chat replay, the user: ask rather than guess, and never go silent on an answer) a short line it
            -- can't read while a bot waits for an answer: the bot that asked last asks "yes or no?" - once per question
            local words = 0
            for _ in lower:gmatch('%a+') do
                words = words + 1
            end

            -- (2026-12-04 review) a line that starts with an order or a spell ("cure pls", "follow") goes to upstream's
            -- partyOrder below, whatever a bot waits for
            if not kind and #named == 0 and words <= 5 and not lower:find('?', 1, true) and not ORDER_WORDS[lower:match('^%s*(%a+)')]
                and L.mode('jobtalk') == 'on' then
                local last, lastC
                for _, m in ipairs(bots) do
                    local c = confirms[string.format('%d:%s', m:getID(), tostring(from))]
                    if c and not c.which and not c.askedAgain and os.time() - c.at <= (c.ttl or CONFIRM_FOR) and (c.want or c.line == lastLine[from])
                        and (not lastC or c.at > lastC.at) then
                        last, lastC = m, c
                    end
                end

                if last then
                    lastC.askedAgain = true
                    local said = line(last, 'unclear', {})
                    L.log('jobtalk', string.format('%s (party) <- %s: not understood while it waits -> says: %s', last:getName(), from, said))
                    queue(last, from, 'party', said)
                    return
                end
            end
        end

        return partyOrder(player, text, ...)
    end
end

L._jobtalkIntent = intent
L._jobtalkLines = LINES -- (tests: every line must fit a chat line) -- (for the tests)
L.log('jobtalk', string.format('installed (mode %s)', L.mode('jobtalk')))
