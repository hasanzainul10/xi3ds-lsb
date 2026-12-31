-- Linkpearls a player gives a bot or a squad mate's body (modules/custom/lua/bots_given_ls.lua): who takes one and how
-- (friends, bots you have met, new players, strangers, squad mates), thinking it over, giving it back, the Linkshell
-- Concierges, and the linkshell lines of bots_dialogue.lua going to the right linkshell. Stand-ins for the map server:
--   python dev/coop-tests/run_lua.py modules/custom/tests/test_bots_given_ls.lua <server folder>
local root = (arg and arg[1]) or '.'
package.path = root .. '/?.lua;' .. package.path
local checks, failed = 0, 0
local function check(ok, what)
    checks = checks + 1
    if ok then
        print('ok   ' .. what)
    else
        failed = failed + 1
        print('FAIL ' .. what)
    end
end

-- the clock ----------------------------------------------------------------------
local clock = 1800000000
os.time = function() return clock end
math.randomseed(7)

-- the server: characters, pearls, linkshells ----------------------------------------
local chars = {}        -- [id] = entity
local online = {}       -- [id] = true for bots online
local bots = {}         -- [id] = true for bots
local pearls = {}       -- [id] = { { slot, ls, item, name } }
local wornLs = {}       -- [id] = { ls1, ls2 }
local NAMES = { [501] = 'Hurashell', [502] = 'OtherShell', [900] = 'AzureWolves' }
local IDS = { Hurashell = 501, OtherShell = 502, AzureWolves = 900 }
local chat = {}         -- { id, kind, text }
local tells = {}        -- { id, to, text }
local removed = {}      -- { id, ls }
local serverVars = {}
local bagFull = {}      -- [id] = true: addLinkpearl fails

function GetServerVariable(k) return serverVars[k] or 0 end
function SetServerVariable(k, v) serverVars[k] = v end

local function givePearl(id, ls, item)
    table.insert(pearls[id], { slot = #pearls[id] + 1, ls = ls, item = item or 515, name = NAMES[ls] or '' })
end

local function entity(id, name, isBot, level)
    local e = { id = id, name = name, vars = {}, timers = {}, level = level or 30, party = {}, gotPearls = {} }
    function e:getID() return self.id end
    function e:getName() return self.name end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:setCharVar(k, v) self.vars[k] = v end
    function e:getMainJob() return 1 end
    function e:getMainLvl() return self.level end
    function e:getSubJob() return 0 end
    function e:getZoneID() return 230 end
    function e:getNation() return 0 end
    function e:getRace() return 1 end
    function e:getGender() return 1 end
    function e:getParty() return self.party end
    function e:timer(ms, fn) self.timers[#self.timers + 1] = fn end
    function e:addLinkpearl(lsName, equip)
        if bagFull[self.id] or not IDS[lsName] then return false end
        self.gotPearls[#self.gotPearls + 1] = lsName
        givePearl(self.id, IDS[lsName])
        return true
    end
    chars[id] = e
    if isBot then
        bots[id] = true
        online[id] = true
    end

    wornLs[id] = { 0, 0 }
    pearls[id] = {}
    return e
end

function GetPlayerByID(id) return (not bots[id] or online[id]) and chars[id] or nil end
function GetPlayerByName(name)
    for _, e in pairs(chars) do
        if e.name == name then return e end
    end
end
function BotIsBot(id) return bots[id] == true end
function BotIsOnline(id) return online[id] == true end
function BotList()
    local t = {}
    for id in pairs(bots) do t[id] = { online = online[id] == true, name = chars[id].name } end
    return t
end
function BotChat(id, kind, text) chat[#chat + 1] = { id = id, kind = kind, text = text } return true end
function BotTell(id, to, text) tells[#tells + 1] = { id = id, to = to, text = text } return true end
function BotPearls(id) return pearls[id] or {} end
function BotHasPearl(id, ls)
    for _, p in ipairs(pearls[id] or {}) do if p.ls == ls then return true end end
    return false
end
function BotEquipPearl(id, ls, link)
    if not BotHasPearl(id, ls) then return false end
    wornLs[id][(link == 1) and 1 or 2] = ls
    return true
end
function BotRemovePearl(id, ls)
    removed[#removed + 1] = { id = id, ls = ls }
    for k = 1, 2 do if wornLs[id][k] == ls then wornLs[id][k] = 0 end end
    local keep = {}
    for _, p in ipairs(pearls[id]) do if p.ls ~= ls then keep[#keep + 1] = p end end
    pearls[id] = keep
    return 1
end
function WornLinkshells(id)
    if not chars[id] or (bots[id] and not online[id]) then return nil end
    local w = wornLs[id]
    return { ls1 = w[1], ls2 = w[2], name1 = NAMES[w[1]] or '', name2 = NAMES[w[2]] or '' }
end

-- the Linkshell Concierges
local listings = {} -- [zone] = rows
function LoadLinkshellConciergeSlots(zone)
    local out = {}
    for _, r in ipairs(listings[zone] or {}) do out[#out + 1] = r end
    return out
end

-- the bot linkshell module, the chat, the friendships and the squad side ----------------------------------
local botShell = {}     -- [bot id] = its bot linkshell id
local linkshells = {
    idOf = function(bot) return botShell[bot:getID()] end,
    playerShellId = function() return 0 end,
}
local asked = {}        -- { bot, to, kind, text, shell }
local talk = { ask = function(bot, to, kind, text, shell) asked[#asked + 1] = { bot = bot:getName(), to = to, kind = kind, text = text, shell = shell } end }
local standings = {}    -- [bot id] = { points, friend, nature, need }
local friends = { standing = function(bot, name) return standings[bot:getID()] or { points = 0, friend = false, nature = 2, need = 3 } end }
local bodies = {}       -- [bot id] = owner id
local tookPearl, leftPearl = {}, {}
local shellSide = {
    takesPearl = function(botId) return bodies[botId] ~= nil end,
    bodyTookPearl = function(botId, ls) tookPearl[#tookPearl + 1] = { botId, ls } return bodies[botId] ~= nil end,
    bodyLeftPearl = function(botId, ls) leftPearl[#leftPearl + 1] = { botId, ls } end,
    speaksFor = function(player, botId) return bodies[botId] == player:getID() end,
    pearlLine = function(botId, kind) return bodies[botId] and ('[mate] ' .. kind) or nil end,
}
xi = { v2 = { party = { shell = shellSide } }, bots = {} }
xi.bots.diary = function() end

local G = dofile(root .. '/modules/custom/lua/bots_given_ls.lua')
local dialogueCalls = {}
local fakeDialogue = {
    pick = function(bot, tag) return 'a line of ' .. bot:getName() .. ' (' .. tag .. ')' end,
    activityTag = function() return nil end,
    inShell = function(kind, fn, ...) dialogueCalls[#dialogueCalls + 1] = kind return fn(...) end,
    lsAmbient = function() return true end,
    onBotLogin = function() return true end,
    onBotLogout = function() return true end,
    onBotEvent = function() return true end,
    onPlayerLogin = function() return true end,
}
G.setup({ linkshells = linkshells, dialogue = fakeDialogue, talk = talk, friends = friends })
xi.bots.lsSay = function(id, ls, text) return G.say(id, ls, text) end

local function runTimers(e)
    local list = e.timers
    e.timers = {}
    for _, fn in ipairs(list) do fn(e) end
end
local function advance(seconds, players)
    for _ = 1, seconds do
        clock = clock + 1
        G.tick(players)
    end
end
local function said(id, kind)
    local out = {}
    for _, c in ipairs(chat) do
        if c.id == id and (kind == nil or c.kind == kind) then out[#out + 1] = c.text end
    end
    return out
end
local function toldBy(id)
    local out = {}
    for _, t in ipairs(tells) do if t.id == id then out[#out + 1] = t.text end end
    return out
end
local function isLine(text, kind)
    for _, pair in ipairs(G.lines[kind]) do
        local pattern = pair[1]:gsub('([%(%)%.%%%+%-%*%?%[%]%^%$])', '%%%1'):gsub('{%w+}', '.-')
        if text and text:find('^' .. pattern .. '$') then return true end
    end
    return false
end
local function trade(bot, from)
    G.onGift(bot, { from = from or 'Hurami', items = { { id = 515, qty = 1 } } })
    runTimers(bot)
end

-- the cast ------------------------------------------------------------------------
local hurami = entity(1, 'Hurami', false)
wornLs[1] = { 501, 0 }                 -- Hurami wears her own linkshell (501) as linkshell 1
local aldric = entity(101, 'Aldric', true)
botShell[101] = 900                    -- Aldric is in a bot linkshell, worn as linkshell 2
givePearl(101, 900)
wornLs[101][2] = 900
standings[101] = { points = 40, friend = true, nature = 2, need = 3 }
local brina = entity(102, 'Brina', true)
standings[102] = { points = 30, friend = false, nature = 3, need = 15 }
local cael = entity(103, 'Cael', true)
standings[103] = { points = 26, friend = false, nature = 1, need = 0 }
local mira = entity(104, 'Mira', true) -- a squad mate's body of Hurami: a picky stranger as a bot, but a squad mate
bodies[104] = 1
standings[104] = { points = 0, friend = false, nature = 3, need = 15 }
entity(2, 'Stranger', false)
wornLs[2] = { 502, 0 }

-- 1. a friend takes it at once ---------------------------------------------------------------
givePearl(101, 501)
check(G.onGift(aldric, { from = 'Hurami', items = { { id = 515, qty = 1 } } }) == true, 'a linkpearl in a trade is noticed')
check(G.onGift(brina, { from = 'Hurami', items = { { id = 4096, qty = 3 } } }) == false, 'a trade without a pearl is not')
runTimers(aldric)
check(wornLs[101][1] == 501 and wornLs[101][2] == 900, 'a friend wears your pearl as linkshell 1, its bot linkshell stays on linkshell 2')
check(aldric:getCharVar('[Bot]GivenLS') == 501 and aldric:getCharVar('[Bot]GivenBy') == 1, 'it keeps whose linkshell and who gave it')
advance(20, { hurami })
check(#said(101, 5) >= 1 and isLine(said(101, 5)[1], 'joined'), 'it says hello on your linkshell (linkshell 1): ' .. tostring(said(101, 5)[1]))
check(#said(101, 27) == 0, 'nothing of that goes to its bot linkshell')
check(#toldBy(101) == 1 and isLine(toldBy(101)[1], 'tellYes_friend'), 'and thanks you by tell as a friend: ' .. tostring(toldBy(101)[1]))
check(G.nameOf(aldric) == 'Hurashell', 'the linkshell name for the chat AI')

-- 2. bots that know you well take it; the members welcome them -----------------------------------------
chat, tells = {}, {}
givePearl(102, 501)
trade(brina)
givePearl(103, 501)
trade(cael)
advance(40, { hurami })
check(wornLs[102][1] == 501 and wornLs[103][1] == 501, 'bots with 25+ points with you take it at once, picky or not')
local welcomed = false
for _, c in ipairs(chat) do welcomed = welcomed or (c.id ~= 102 and c.id ~= 103 and isLine(c.text, 'welcome')) end
check(welcomed, 'a member already there welcomes a new one')

-- 3. a squad mate always takes it ---------------------------------------------------------------
chat, tells = {}, {}
G.ACCEPT.stranger = { 0, 0, 0 }
givePearl(104, 501)
trade(mira)
advance(30, { hurami })
check(wornLs[104][1] == 501, 'a squad mate always takes your pearl (a picky stranger as a bot)')
local mateHello = false
for _, l in ipairs(said(104, 5)) do mateHello = mateHello or l == '[mate] joined' end
check(mateHello, 'and speaks in the squad\'s voice (squad_shell.lua)')
check(#toldBy(104) == 0, 'no tell from a squad mate')
check(#tookPearl >= 1 and tookPearl[#tookPearl][1] == 104, 'the squad side is told')

-- 4. only a pearl of its own bot linkshell ----------------------------------------------------------
tells = {}
local olaf = entity(105, 'Olaf', true)
botShell[105] = 900
givePearl(105, 900)
wornLs[105][2] = 900
standings[105] = { points = 40, friend = true, nature = 1, need = 0 }
trade(olaf)
advance(15, { hurami })
check(olaf:getCharVar('[Bot]GivenLS') == 0 and wornLs[105][1] == 0, 'a pearl of the bot linkshell it is already in is not worn twice')
check(#toldBy(105) == 1 and isLine(toldBy(105)[1], 'already'), 'it says so in a tell')

-- 5. strangers: a picky one gives it back ------------------------------------------------------------
G.ACCEPT.stranger, G.REFUSE = { 0, 0, 0 }, { 0, 0, 1 }
tells, removed = {}, {}
local pia = entity(106, 'Pia', true, 40)
standings[106] = { points = 0, friend = false, nature = 3, need = 15 }
givePearl(106, 501)
trade(pia)
advance(15, { hurami })
check(wornLs[106][1] == 0 and not BotHasPearl(106, 501), 'a picky stranger does not keep it')
check(hurami.gotPearls[#hurami.gotPearls] == 'Hurashell', 'you get a pearl of your linkshell back in your bag')
check(#toldBy(106) == 1 and isLine(toldBy(106)[1], 'tellNo'), 'it says why: ' .. tostring(toldBy(106)[1]))
check(pia:getCharVar('[BotLSNo]Hurami') == math.floor(clock / 86400), 'it remembers saying no today')
tells = {}
givePearl(106, 501)
G.REFUSE = { 0, 0, 0 } -- (a new roll would think it over: the same day it is no again, without a roll)
trade(pia)
advance(15, { hurami })
check(#toldBy(106) == 1 and isLine(toldBy(106)[1], 'tellNoAgain'), 'the same day it says no again: ' .. tostring(toldBy(106)[1]))

-- 6. strangers: most think it over, and take it once they know you ------------------------------------------------
tells, chat = {}, {}
local quin = entity(107, 'Quin', true, 35)
standings[107] = { points = 0, friend = false, nature = 2, need = 3 }
givePearl(107, 501)
trade(quin)
advance(15, { hurami })
check(wornLs[107][1] == 0 and BotHasPearl(107, 501), 'a stranger thinking it over keeps it in its bag, not on')
check(quin:getCharVar('[Bot]PearlWait') == 501 and quin:getCharVar('[Bot]PearlFrom') == 1, 'it remembers whose pearl it holds')
check(#toldBy(107) == 1 and isLine(toldBy(107)[1], 'tellThink'), 'it tells you it will think about it: ' .. tostring(toldBy(107)[1]))
check(G._waiting()[107] == true, 'it is on the thinking list')
tells = {}
advance(65, { hurami })
check(wornLs[107][1] == 0 and #toldBy(107) == 0, 'without knowing you better it keeps thinking')
standings[107].points = 9 -- (you partied a while)
advance(60, { hurami })
check(wornLs[107][1] == 501 and quin:getCharVar('[Bot]PearlWait') == 0, 'once it knows you well enough it puts it on')
check(#toldBy(107) == 1 and isLine(toldBy(107)[1], 'tellLaterYes'), 'and tells you so: ' .. tostring(toldBy(107)[1]))
local later = said(107, 5)
check(#later >= 1 and isLine(later[1], 'joinedLater'), 'its hello says you talked it into it: ' .. tostring(later[1]))

-- 7. thinking too long: it gives it back --------------------------------------------------------------
tells = {}
local rhea = entity(108, 'Rhea', true, 35)
standings[108] = { points = 0, friend = false, nature = 2, need = 3 }
givePearl(108, 501)
trade(rhea)
advance(15, { hurami })
check(rhea:getCharVar('[Bot]PearlWait') == 501, 'another one thinks it over')
tells = {}
clock = clock + G.THINK_DAYS * 86400
advance(35, { hurami })
check(not BotHasPearl(108, 501) and rhea:getCharVar('[Bot]PearlWait') == 0, 'after a few days without getting to know you it gives it back')
check(#toldBy(108) == 1 and isLine(toldBy(108)[1], 'tellLaterNo'), 'and says so: ' .. tostring(toldBy(108)[1]))

-- 8. your bag is full: it holds on to it ----------------------------------------------------------
G.REFUSE = { 0, 0, 1 }
tells = {}
bagFull[1] = true
local sol = entity(109, 'Sol', true, 40)
standings[109] = { points = 0, friend = false, nature = 3, need = 15 }
givePearl(109, 501)
trade(sol)
advance(15, { hurami })
check(BotHasPearl(109, 501) and sol:getCharVar('[Bot]PearlWait') == 501, 'it cannot give it back to a full bag: it holds on to it')
check(#toldBy(109) == 1 and isLine(toldBy(109)[1], 'tellBagFull'), 'and says so')
bagFull[1] = nil
tells = {}
check(G.onTell(sol, 'Hurami', 'can i have my pearl back please') == true, '"give it back" while it holds it')
advance(10, { hurami })
check(not BotHasPearl(109, 501) and sol:getCharVar('[Bot]PearlWait') == 0 and isLine(toldBy(109)[1], 'tellGiveBack'), 'it gives it back')

-- 9. new players are keen -----------------------------------------------------------------------
G.ACCEPT.newbie = 1
tells, chat = {}, {}
local tiny = entity(110, 'Tiny', true, 5)
givePearl(110, 501)
trade(tiny)
advance(20, { hurami })
check(wornLs[110][1] == 501, 'a new player (level 5) takes it')
check(isLine(toldBy(110)[1], 'tellYes_newbie'), 'excited: ' .. tostring(toldBy(110)[1]))
check(#said(110, 5) >= 1 and isLine(said(110, 5)[1], 'joinedNewbie'), 'and says hello as a new player: ' .. tostring(said(110, 5)[1]))

-- 10. one that wears another player's pearl stays there (unless you are friends) --------------------------------
tells = {}
local uma = entity(111, 'Uma', true, 40)
standings[111] = { points = 5, friend = false, nature = 2, need = 3 }
givePearl(111, 502)
wornLs[111][1] = 502
uma:setCharVar('[Bot]GivenLS', 502)
givePearl(111, 501)
trade(uma)
advance(15, { hurami })
check(wornLs[111][1] == 502 and not BotHasPearl(111, 501), 'it stays in the other linkshell and gives yours back')
check(isLine(toldBy(111)[1], 'tellNoBusy'), 'saying it is happy where it is')

-- 11. its own bot linkshell makes it less keen -------------------------------------------------------
G.ACCEPT.met, G.HAS_SHELL = 1, 0
tells = {}
local vic = entity(112, 'Vic', true, 40)
botShell[112] = 900
givePearl(112, 900)
wornLs[112][2] = 900
standings[112] = { points = 5, friend = false, nature = 2, need = 3 }
givePearl(112, 501)
trade(vic)
advance(15, { hurami })
check(wornLs[112][1] == 0 and vic:getCharVar('[Bot]PearlWait') == 501, 'a bot you have met, busy with its own bot linkshell, thinks it over')
G.ACCEPT.met, G.HAS_SHELL = 0.85, 0.6

-- 12. where lines go -----------------------------------------------------------------------------
chat = {}
G.say(101, nil, 'bot linkshell line')
G.say(101, 501, 'your linkshell line')
G.say(101, 777, 'a linkshell it does not wear')
check(#said(101, 27) == 1 and said(101, 27)[1] == 'bot linkshell line', 'its bot linkshell line goes on linkshell 2 only')
check(#said(101, 5) == 1 and said(101, 5)[1] == 'your linkshell line', 'your linkshell\'s line goes on linkshell 1 only')
chat = {}
G.say(102, nil, 'no bot linkshell')
check(#said(102) == 0, 'a bot with no bot linkshell never says a bot-linkshell line on your linkshell')

-- 13. you talk on your linkshell -------------------------------------------------------------------
asked = {}
G.onPlayerChat(hurami, 'Brina did you get that sword?', 501)
check(#asked == 1 and asked[1].bot == 'Brina' and asked[1].shell == 501 and asked[1].kind == 'ls', 'the member you name answers, on that linkshell')
asked = {}
G.onPlayerChat(hurami, 'anyone know where the crab camp is?', 501)
check(#asked == 1 and asked[1].bot ~= 'Mira', 'a question gets one answer, never from your own squad mate (the squad side answers for it)')
asked = {}
G.onPlayerChat(hurami, 'hi all', 501)
check(#asked >= 1 and #asked <= 2, '"hi all" gets one or two answers (' .. #asked .. ')')
asked = {}
G.onPlayerChat(hurami, 'Mira you there?', 501)
check(#asked == 1 and asked[1].bot ~= 'Mira', 'naming your squad mate is left to the squad side')
asked = {}
G.onPlayerChat(hurami, 'hello?', 777)
check(#asked == 0, 'a linkshell none of them wears: no answer')

-- 14. the members talk among themselves ---------------------------------------------------------------
chat, asked, dialogueCalls = {}, {}, {}
G.PAIR_CHANCE = 0
advance(800, { hurami })
check(#dialogueCalls >= 2, 'in 13 minutes there were several moments on your linkshell (' .. #dialogueCalls .. ')')
local allThere = #dialogueCalls > 0
for _, k in ipairs(dialogueCalls) do allThere = allThere and k == 'ls:501' end
check(allThere, 'the dialogue is told which linkshell each time')
chat, asked = {}, {}
G.PAIR_CHANCE, G.REPLY_CHANCE = 1, 1
advance(800, { hurami })
local lines, elsewhere = 0, 0
for _, c in ipairs(chat) do
    if c.kind == 5 then lines = lines + 1 else elsewhere = elsewhere + 1 end
end
local replies = 0
for _, a in ipairs(asked) do
    if a.shell == 501 and a.kind == 'ls' and a.to ~= 'Hurami' then replies = replies + 1 end
end
check(lines >= 2 and elsewhere == 0, 'members said lines on your linkshell and nowhere else (' .. lines .. ', ' .. elsewhere .. ')')
check(replies >= 2, 'and another member answered them (' .. replies .. ')')
G.PAIR_CHANCE, G.REPLY_CHANCE = 0.45, 0.55
advance(30, { hurami }) -- (lines already on their way go out)
chat, dialogueCalls = {}, {}
wornLs[1] = { 0, 0 }
advance(800, { hurami })
local onShell = 0
for _, c in ipairs(chat) do if c.kind == 5 then onShell = onShell + 1 end end
check(onShell == 0 and #dialogueCalls == 0, 'nobody talks on it while no real player wears it')
wornLs[1] = { 501, 0 }

-- 15. a squad mate's line overheard ---------------------------------------------------------------
advance(30, { hurami })
asked = {}
G.OVERHEAR = 1
G.overheard(104, 501, 'Shall we go to Valkurm?')
advance(10, { hurami })
local heardMira = nil
for _, a in ipairs(asked) do
    if a.to == 'Mira' then heardMira = a end
end
check(heardMira ~= nil and heardMira.shell == 501 and heardMira.bot ~= 'Mira' and heardMira.text == 'Shall we go to Valkurm?',
    'a bot answers what a squad mate said there')

-- 16. tells -----------------------------------------------------------------------------------
tells = {}
G.onTell(aldric, 'Hurami', 'hey want to join my ls?')
local picky = entity(113, 'Wren', true, 40)
standings[113] = { points = 0, friend = false, nature = 3, need = 15 }
G.onTell(picky, 'Hurami', 'want to join my linkshell?')
local fresh = entity(114, 'Xan', true, 3)
G.onTell(fresh, 'Hurami', 'want to join my ls?')
local most = entity(115, 'Yoli', true, 40)
G.onTell(most, 'Hurami', 'want to join my ls?')
G.onTell(mira, 'Hurami', 'want to join my ls?')
advance(20, { hurami })
check(isLine(toldBy(101)[1], 'tellAsk_friend'), 'asked to join: a friend says send one')
check(isLine(toldBy(113)[1], 'tellAsk_picky'), 'a picky stranger is not looking')
check(isLine(toldBy(114)[1], 'tellAsk_newbie'), 'a new player is keen')
check(isLine(toldBy(115)[1], 'tellAsk_stranger'), 'another stranger asks what it is for')
check(toldBy(104)[1] == '[mate] tellAsk_friend', 'a squad mate says yes in the squad\'s voice')
tells = {}
check(G.onTell(brina, 'Stranger', 'leave the ls') == false and brina:getCharVar('[Bot]GivenLS') == 501, 'someone not on that linkshell cannot make it leave')
chat = {}
check(G.onTell(brina, 'Hurami', 'please leave the linkshell') == true, 'the one who gave it can')
check(brina:getCharVar('[Bot]GivenLS') == 0 and wornLs[102][1] == 0, 'the pearl is off and the record cleared')
check(removed[#removed].id == 102 and removed[#removed].ls == 501, 'that pearl alone is thrown away')
check(#said(102, 5) == 1, 'it said goodbye on the linkshell first')
check(G.onTell(cael, 'Hurami', 'can i join your ls?') == false, '"can I join your ls" is left to its bot linkshell (bots_ls.lua)')

-- 17. log in ---------------------------------------------------------------------------------
-- a pearl given before the rebuilt server, still in the bag: weighed up at log in when a real player wears that linkshell
local zed = entity(116, 'Zed', true, 40)
standings[116] = { points = 30, friend = false, nature = 2, need = 3 }
givePearl(116, 501)
tells = {}
G.onLogin(zed)
check(zed:getCharVar('[Bot]GivenLS') == 501 and wornLs[116][1] == 501, 'a pearl from before the rebuild is put on at log in (it knows you)')
check(#toldBy(116) == 0, 'without a tell (it was given long ago)')
local dag = entity(117, 'Dag', true)
givePearl(117, 502)
G.onLogin(dag)
check(dag:getCharVar('[Bot]GivenLS') == 0, 'a pearl of a linkshell no real player wears now is left in the bag')
pearls[116] = {}
wornLs[116][1] = 0
G.onLogin(zed)
check(zed:getCharVar('[Bot]GivenLS') == 0, 'a broken or lost pearl clears the record')
G._waiting()[112] = nil
G.onLogin(vic)
check(G._waiting()[112] == true, 'a bot still thinking it over is back on the thinking list at log in')

-- 18. the Linkshell Concierges ------------------------------------------------------------------
G.CONCIERGE_CHANCE, G.CONCIERGE_SHELLED = 1, 0
G._conciergeAt(clock + 1e7) -- (the looks here are made by hand, not by the tick)
listings[234] = {
    { slotIndex = 0, linkshellid = 900, ownerCharId = 0, membersGoal = 10, name = 'AzureWolves' },   -- a bot linkshell's listing
    { slotIndex = 1, linkshellid = 501, ownerCharId = 1, membersGoal = 2, name = 'Hurashell' },      -- yours: 2 wanted
}
listings[231] = { { slotIndex = 3, linkshellid = 501, ownerCharId = 1, membersGoal = 2, name = 'Hurashell' } } -- (in two towns)
for id = 101, 117 do online[id] = false end -- (only a few new bots are about)
local c1 = entity(120, 'Ada', true, 20)
local c2 = entity(121, 'Bex', true, 20)
local c3 = entity(122, 'Cyd', true, 20)
botShell[122] = 900 -- (Cyd has a bot linkshell of its own)
local body = entity(123, 'Mate', true, 20)
bodies[123] = 1
chat = {}
local first = G.conciergeLook()
check(first ~= nil and (first == c1 or first == c2), 'a bot looking for a linkshell takes a pearl of your listing (' .. tostring(first and first:getName()) .. ')')
check(first and wornLs[first:getID()][1] == 501 and first:getCharVar('[Bot]GivenBy') == 1 and first:getCharVar('[Bot]GivenVia') == 1,
    'it wears it, as given by you, through the concierge')
check(serverVars['[Bots]ConcJoin501'] == 1, 'one of the two wanted has come')
advance(15, { hurami })
check(first and #said(first:getID(), 5) >= 1 and isLine(said(first:getID(), 5)[1], 'joinedConcierge'),
    'it says it found you at the concierge: ' .. tostring(first and said(first:getID(), 5)[1]))
local second = G.conciergeLook()
check(second ~= nil and second ~= first and second ~= c3 and second ~= body, 'a second one comes (not the one with its own bot linkshell, not a squad mate)')
check(G.conciergeLook() == nil and serverVars['[Bots]ConcJoin501'] == 2, 'then no more: the listing wanted two')
check(not BotHasPearl(122, 501) and not BotHasPearl(123, 501), 'the bot with its own bot linkshell and the squad mate never took one')
G.leave(first)
check(serverVars['[Bots]ConcJoin501'] == 1, 'one that came this way leaves: a place is free again')
online[first:getID()] = false -- (and logs off)
G.CONCIERGE_SHELLED = 1
local third = G.conciergeLook()
check(third == c3, 'a bot with a bot linkshell of its own may look there too, now and then')
listings = {}
check(G.conciergeLook() == nil, 'no listing of yours: nobody takes one')

-- 19. a map server that is not rebuilt ------------------------------------------------------------
online[101] = true
local saved = WornLinkshells
WornLinkshells = nil
chat = {}
G.say(101, nil, 'old way')
check(#said(101, 5) == 1 and #said(101, 27) == 1, 'without the rebuild a bot linkshell line goes out as before (both slots)')
G.say(101, 501, 'nothing')
check(#said(101, 5) == 1, 'and a line for your linkshell is not sent at all')
local eve = entity(130, 'Eve', true)
givePearl(130, 501)
check(G.offered(eve, 'Hurami', false) == false and wornLs[130][1] == 0, 'without the rebuild the pearl stays in the bag')
WornLinkshells = saved

-- 20. bots_dialogue.lua: 'ls:<id>' lines go to xi.bots.lsSay with that id -------------------------------------
local sent = {}
xi.bots.lsSay = function(id, ls, text) sent[#sent + 1] = { id = id, ls = ls, text = text } return true end
local okD, D = pcall(dofile, root .. '/modules/custom/lua/bots_dialogue.lua')
check(okD and type(D) == 'table' and type(D.inShell) == 'function', 'bots_dialogue.lua loads and has inShell')
if okD and type(D) == 'table' then
    D.sendNow(aldric, 'ls:501', 'hello there')
    D.sendNow(aldric, 'ls', 'bot shell')
    check(sent[1] and sent[1].ls == 501 and sent[1].text == 'hello there', 'a line for linkshell 501 is said there')
    check(sent[2] and sent[2].ls == nil, 'an \'ls\' line is for its bot linkshell')
    -- (a moment can find nothing fresh to say: a few tries)
    local function moments(inShell)
        sent = {}
        for _ = 1, 6 do
            if inShell then
                D.inShell('ls:501', D.lsAmbient, { aldric, cael }, hurami)
            else
                D.lsAmbient({ aldric, cael }, hurami)
            end

            clock = clock + 300
            D.tick()
            if #sent > 0 then break end
        end

        return sent
    end

    D.setup({})
    local got = moments(true)
    local good = #got > 0
    for _, s in ipairs(got) do good = good and s.ls == 501 end
    check(good, 'a whole dialogue moment run in that linkshell goes there (' .. #got .. ' lines)')
    got = moments(false)
    local plain = #got > 0
    for _, s in ipairs(got) do plain = plain and s.ls == nil end
    check(plain, 'outside inShell it is the bot linkshell, as before (' .. #got .. ' lines)')
end

-- A giver wearing two linkshells replaces an earlier squad pearl.
do
    wornLs[1] = { 501, 502 }
    local function offer(id, kind)
        local mate = entity(id, 'Probe' .. id, true)
        bodies[id] = 1
        givePearl(id, 501)
        wornLs[id][1] = 501
        mate:setCharVar('[Bot]GivenLS', 501)
        local info = { from = 'Hurami', items = { { id = kind or 515, qty = 1 } } }
        if xi.bots.onPearlOffer then xi.bots.onPearlOffer(mate, info) end
        return mate, info
    end
    local mate, info = offer(301)
    givePearl(301, 502)
    G.onGift(mate, info)
    runTimers(mate)
    check(wornLs[301][1] == 502 and mate:getCharVar('[Bot]GivenLS') == 502, 'equip the new shell despite an older matching pearl')
    check(not BotHasPearl(301, 501), 'the previous player pearl leaves after successful replacement')

    mate, info = offer(305)
    wornLs[1] = { 502, 0 }
    givePearl(305, 502)
    G.onGift(mate, info)
    runTimers(mate)
    check(wornLs[305][1] == 502 and not BotHasPearl(305, 501), 'replacement with a single worn giver shell still retires the old pearl')
    wornLs[1] = { 501, 502 }

    mate, info = offer(302)
    givePearl(302, 502)
    givePearl(302, 900)
    G.onGift(mate, info)
    runTimers(mate)
    check(wornLs[302][1] == 501, 'more than one new pearl is ambiguous')

    mate, info = offer(303)
    givePearl(303, 502)
    G.onGift(mate, info)
    BotRemovePearl(303, 502)
    runTimers(mate)
    check(wornLs[303][1] == 501 and BotHasPearl(303, 501), 'a vanished pearl cancels the delayed equip')

    mate, info = offer(304, 514)
    givePearl(304, 502, 514)
    G.onGift(mate, info)
    runTimers(mate)
    check(wornLs[304][1] == 502, 'a traded pearlsack also has a shell identity')

    mate, info = offer(306)
    givePearl(306, 502)
    local equip = BotEquipPearl
    BotEquipPearl = function() return false end
    G.onGift(mate, info)
    runTimers(mate)
    BotEquipPearl = equip
    check(wornLs[306][1] == 501 and BotHasPearl(306, 501) and BotHasPearl(306, 502), 'a refused equip leaves both pearls alone')

    mate, info = offer(307)
    givePearl(307, 502)
    info.from = 'Stranger'
    G.onGift(mate, info)
    runTimers(mate)
    check(wornLs[307][1] == 501 and BotHasPearl(307, 501), 'a mismatched giver cannot replace the worn pearl')
end

print(string.format('%d checks, %d failed', checks, failed))
if failed > 0 then
    error('test_bots_given_ls failed')
end
