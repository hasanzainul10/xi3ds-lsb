-----------------------------------
-- Cipher looks for squad mates (XI: Forever Offline, 2026-12-03, the user)
--
-- A squad mate can be drawn as a story character: Lion, Zeid, Shantotto... The look is the Trust's own model (one whole
-- body: face, clothes and weapon), so on screen it replaces the mate's race, face, gear and lockstyle while it is on.
-- Only the look changes: the mate's name, jobs, stats, gear and weapon skills stay its own.
--
-- The user's rules:
--  - (2026-12-04, Jaymz; Hurami: drop the race rule) any mate can wear any unlocked look, whatever its own race and
--    gender (C.ANY_RACE; it was: only a character of its own race and gender);
--  - only characters of this world's era (the base game to Treasures of Aht Urhgan). The later Trusts, the two
--    automatons (Ovjang, Mnejing) and Gessho (a Yagudo: no mate is one) are left out. So is Rainemard for now: the
--    Red Mage quests of the era know him, but his Trust is the living man of the Crystal War (the user decides);
--  - a look with a Cipher item (retail's "Cipher: Lion", items 10112-10193, in the game files as they are) is unlocked
--    by trading the Cipher to any squad mate (or !squad give). The Cipher is used up and the look is the squad's for
--    good: squad_unlock, under the Cipher's item id, so a squad backup and a co-op passport carry it;
--  - the Ciphers come from battlefields, NMs, quests and missions (the lists below); the five Ark Angels only from
--    Ventures: a squad that comes home may bring one (C.VENTURE_CHANCE percent for each hour it was out);
--  - a character retail gave as a key item (no Cipher: Trion, Ayame, Shantotto, Prishe, ...) is unlocked by the story
--    itself: nation rank, a quest or a mission (char var [Cipher]Story, a bit per look).
-- A Cipher goes into your bags; with no room it goes straight to the squad (nothing is lost, nothing waits in a box).
-- Quests and missions done before this file count: they are checked at log in and when you change areas.
-- Bot players get nothing.
--
-- The look a mate wears: char var SQUAD_CIPHER_<mate id> = the model (0 = its own look). squad.lua's callMate hands it
-- to SpawnSquadMate ({ cipher = model }) and the map server draws it (trustutils.cpp: look.size 0, look.modelid).
-- An xi_map built before this has no SquadCipherEngine: the choice is kept and shows once the server is rebuilt.
-- The launcher's Squad tab reads the C.LOOKS lines below (launcher_cipher.py): keep one look per line, in this form.
--
-- Commands: !squad cipher | !squad cipher all | !squad cipher <mate> | !squad cipher <mate> <look> | <mate> off
-- The Squads menu (servermenu 1.54): Profile > Gear > Look, from the squadsheet:cipher lines (cap cipher).
-- LuaJIT 5.1: no goto, no //.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('squad_ciphers')

local C = {}

C.VAR_STORY      = '[Cipher]Story' -- the story looks this character has earned: a bit per look (C.LOOKS bit)
C.VAR_MATE       = 'SQUAD_CIPHER_' -- .. mate id: the model the mate is drawn as (0 = its own look)
C.VAR_GIVEN      = '[Cipher]Given_' -- .. look key: 1 = this quest or mission Cipher was put in the bags once (Discord tealeah_)
C.ITEM_FIRST     = 10112           -- retail's Cipher items
C.ITEM_LAST      = 10193
C.VENTURE_CHANCE = 2               -- percent for each hour a venture lasted (settings main.CIPHER_VENTURE_CHANCE overrides it)
C.VENTURE_HOURS  = 12              -- the longest venture
C.RACES          = { 'Hume M', 'Hume F', 'Elvaan M', 'Elvaan F', 'Tarutaru M', 'Tarutaru F', 'Mithra', 'Galka' }

-- key: the word for commands. model: the Trust's model (sql/mob_pools.sql). race: 1-8 as C.RACES.
-- item: the Cipher that unlocks it (0 = a story unlock). bit: a story unlock's place in [Cipher]Story (never reuse one).
-- how: said after "To find: <name>: ".
C.LOOKS =
{
    -- Ciphers from battlefields
    { key = 'rahal', name = 'Rahal', model = 3056, race = 3, item = 10139, bit = -1, how = 'win Tails of Woe at Horlais Peak (15%)' },
    { key = 'semih', name = 'Semih Lafihna', model = 3044, race = 7, item = 10157, bit = -1, how = 'win Shooting Fish at Horlais Peak (15%)' },
    { key = 'korumoru', name = 'Koru-Moru', model = 3057, race = 5, item = 10140, bit = -1, how = 'win Steamed Sprouts at Balga\'s Dais (15%)' },
    { key = 'karaha', name = 'Karaha-Baruha', model = 3040, race = 5, item = 10142, bit = -1, how = 'win Divine Punishers at Balga\'s Dais (15%)' },
    { key = 'kukki', name = 'Kukki-Chebukki', model = 3070, race = 5, item = 10146, bit = -1, how = 'win Charming Trio at Balga\'s Dais (15%)' },
    { key = 'makki', name = 'Makki-Chebukki', model = 3106, race = 5, item = 10180, bit = -1, how = 'win Royale Ramble at Balga\'s Dais (15%)' },
    { key = 'starsibyl', name = 'Star Sibyl', model = 3039, race = 6, item = 10134, bit = -1, how = 'win The Moonlit Path at Full Moon Fountain (15%)' },
    -- Ciphers from NMs
    { key = 'lion', name = 'Lion', model = 3011, race = 2, item = 10113, bit = -1, how = 'defeat Simurgh in Rolanberry Fields (15%)' },
    { key = 'gilgamesh', name = 'Gilgamesh', model = 3042, race = 1, item = 10148, bit = -1, how = 'defeat Charybdis in Sea Serpent Grotto (15%)' },
    { key = 'najelith', name = 'Najelith', model = 3033, race = 2, item = 10125, bit = -1, how = 'defeat the Experimental Lamia in Caedarva Mire (15%)' },
    { key = 'rughadjeen', name = 'Rughadjeen', model = 3069, race = 3, item = 10145, bit = -1, how = 'defeat Hydra in Wajaom Woodlands (25%)' },
    { key = 'mihli', name = 'Mihli Aliapoh', model = 3013, race = 7, item = 10115, bit = -1, how = 'defeat Cerberus in Mount Zhayolm (25%)' },
    -- Ciphers from quests
    { key = 'zeid', name = 'Zeid', model = 3010, race = 8, item = 10112, bit = -1, how = 'finish the quest Blade of Darkness; Randomized characters: a squad may bring it home from a venture' },
    { key = 'cid', name = 'Cid', model = 3041, race = 1, item = 10138, bit = -1, how = 'finish the quest Cid\'s Secret' },
    { key = 'aldo', name = 'Aldo', model = 3034, race = 1, item = 10126, bit = -1, how = 'finish the quest Tenshodo Membership' },
    { key = 'halver', name = 'Halver', model = 3087, race = 3, item = 10158, bit = -1, how = 'finish the quest A Knight\'s Test; Randomized characters: a squad may bring it home from a venture' },
    { key = 'luzaf', name = 'Luzaf', model = 3032, race = 3, item = 10124, bit = -1, how = 'finish the quest Luck of the Draw; Randomized characters: a squad may bring it home from a venture' },
    { key = 'qultada', name = 'Qultada', model = 3076, race = 3, item = 10152, bit = -1, how = 'finish the quest Against All Odds; Randomized characters: a squad may bring it home from a venture' },
    -- Ciphers from missions
    { key = 'tenzen', name = 'Tenzen', model = 3012, race = 1, item = 10114, bit = -1, how = 'finish the Promathia mission The Warrior\'s Path' },
    { key = 'selhteus', name = 'Selh\'teus', model = 3094, race = 1, item = 10173, bit = -1, how = 'finish the Promathia mission Dawn' },
    { key = 'mildaurion', name = 'Mildaurion', model = 3080, race = 2, item = 10156, bit = -1, how = 'finish the Promathia mission Flames in the Darkness' },
    { key = 'naja', name = 'Naja Salaheem', model = 3016, race = 7, item = 10118, bit = -1, how = 'finish the Aht Urhgan mission President Salaheem' },
    { key = 'abquhbah', name = 'Abquhbah', model = 3098, race = 1, item = 10169, bit = -1, how = 'finish the Aht Urhgan mission Sentinels\' Honor' },
    -- Ciphers from Ventures only
    { key = 'arkhm', name = 'Ark Angel HM', model = 3113, race = 1, item = 10188, bit = -1, how = 'a squad may bring it home from a venture' },
    { key = 'arkev', name = 'Ark Angel EV', model = 3114, race = 4, item = 10191, bit = -1, how = 'a squad may bring it home from a venture' },
    { key = 'arkmr', name = 'Ark Angel MR', model = 3115, race = 7, item = 10190, bit = -1, how = 'a squad may bring it home from a venture' },
    { key = 'arktt', name = 'Ark Angel TT', model = 3116, race = 5, item = 10189, bit = -1, how = 'a squad may bring it home from a venture' },
    { key = 'arkgk', name = 'Ark Angel GK', model = 3117, race = 8, item = 10192, bit = -1, how = 'a squad may bring it home from a venture' },
    -- story unlocks (no Cipher)
    { key = 'excenmille', name = 'Excenmille', model = 3003, race = 3, item = 0, bit = 0, how = 'reach rank 3 in a nation' },
    { key = 'naji', name = 'Naji', model = 3001, race = 1, item = 0, bit = 1, how = 'reach rank 3 in a nation' },
    { key = 'kupipi', name = 'Kupipi', model = 3002, race = 6, item = 0, bit = 2, how = 'reach rank 3 in a nation' },
    { key = 'curilla', name = 'Curilla', model = 3006, race = 4, item = 0, bit = 3, how = 'reach rank 5 in a nation' },
    { key = 'ayame', name = 'Ayame', model = 3004, race = 2, item = 0, bit = 4, how = 'reach rank 5 in a nation' },
    { key = 'nanaa', name = 'Nanaa Mihgo', model = 3005, race = 7, item = 0, bit = 5, how = 'reach rank 5 in a nation' },
    { key = 'ironeater', name = 'Iron Eater', model = 3021, race = 8, item = 0, bit = 6, how = 'reach rank 7 in a nation' },
    { key = 'ajido', name = 'Ajido-Marujido', model = 3008, race = 5, item = 0, bit = 7, how = 'reach rank 7 in a nation' },
    { key = 'trion', name = 'Trion', model = 3009, race = 3, item = 0, bit = 8, how = 'reach rank 10 in a nation' },
    { key = 'volker', name = 'Volker', model = 3007, race = 1, item = 0, bit = 9, how = 'reach rank 10 in a nation' },
    { key = 'shantotto', name = 'Shantotto', model = 3000, race = 6, item = 0, bit = 10, how = 'reach rank 10 in a nation' },
    { key = 'maat', name = 'Maat', model = 3037, race = 1, item = 0, bit = 11, how = 'finish the quest Shattering Stars' },
    { key = 'prishe', name = 'Prishe', model = 3017, race = 4, item = 0, bit = 12, how = 'finish the Promathia mission The Mothercrystals' },
    { key = 'ulmia', name = 'Ulmia', model = 3018, race = 4, item = 0, bit = 13, how = 'finish the Promathia mission An Eternal Melody' },
    { key = 'cherukiki', name = 'Cherukiki', model = 3020, race = 6, item = 0, bit = 14, how = 'finish the Promathia mission Chains and Bonds' },
    { key = 'shikareez', name = 'Shikaree Z', model = 3019, race = 7, item = 0, bit = 15, how = 'finish the Promathia mission Three Paths' },
    { key = 'nashmeira', name = 'Nashmeira', model = 3027, race = 2, item = 0, bit = 16, how = 'finish the Aht Urhgan missions' },
    { key = 'zazarg', name = 'Zazarg', model = 3028, race = 8, item = 0, bit = 17, how = 'finish the Aht Urhgan mission Imperial Coronation' },
    { key = 'gadalar', name = 'Gadalar', model = 3023, race = 1, item = 0, bit = 18, how = 'finish the Aht Urhgan mission Imperial Coronation' },
}

-- battlefield id (xi.battlefield.id) -> { look, percent for each win }
C.BATTLEFIELDS =
{
    [1]   = { 'rahal', 15 },     -- Tails of Woe (Horlais Peak)
    [9]   = { 'semih', 15 },     -- Shooting Fish (Horlais Peak)
    [97]  = { 'korumoru', 15 },  -- Steamed Sprouts (Balga's Dais)
    [98]  = { 'karaha', 15 },    -- Divine Punishers (Balga's Dais)
    [105] = { 'kukki', 15 },     -- Charming Trio (Balga's Dais)
    [112] = { 'makki', 15 },     -- Royale Ramble (Balga's Dais)
    [224] = { 'starsibyl', 15 }, -- The Moonlit Path (Full Moon Fountain)
}

-- NM (its name in the zone data) -> { look, percent, the zone it counts in }: the field NM, not a Nyzul Isle copy
C.NM_DROPS =
{
    Simurgh            = { 'lion', 15, 110 },      -- Rolanberry Fields
    Charybdis          = { 'gilgamesh', 15, 176 }, -- Sea Serpent Grotto
    Experimental_Lamia = { 'najelith', 15, 79 },   -- Caedarva Mire
    Hydra              = { 'rughadjeen', 25, 51 }, -- Wajaom Woodlands
    Cerberus           = { 'mihli', 25, 61 },      -- Mount Zhayolm
}

-- what the story asks for a look: { 'rank', n } (the highest rank in any nation), { 'quest', xi.questLog name,
-- xi.quest.id table, quest }, { 'mission', xi.mission.log_id name, xi.mission.id table, mission }.
-- A look with a Cipher gets the Cipher then; a story look is unlocked then.
C.EARNED =
{
    zeid       = { 'quest', 'BASTOK', 'bastok', 'BLADE_OF_DARKNESS' },
    cid        = { 'quest', 'BASTOK', 'bastok', 'CIDS_SECRET' },
    aldo       = { 'quest', 'JEUNO', 'jeuno', 'TENSHODO_MEMBERSHIP' },
    halver     = { 'quest', 'SANDORIA', 'sandoria', 'A_KNIGHTS_TEST' },
    luzaf      = { 'quest', 'AHT_URHGAN', 'ahtUrhgan', 'LUCK_OF_THE_DRAW' },
    qultada    = { 'quest', 'AHT_URHGAN', 'ahtUrhgan', 'AGAINST_ALL_ODDS' },
    tenzen     = { 'mission', 'COP', 'cop', 'THE_WARRIORS_PATH' },
    selhteus   = { 'mission', 'COP', 'cop', 'DAWN' },
    mildaurion = { 'mission', 'COP', 'cop', 'FLAMES_IN_THE_DARKNESS' },
    naja       = { 'mission', 'TOAU', 'toau', 'PRESIDENT_SALAHEEM' },
    abquhbah   = { 'mission', 'TOAU', 'toau', 'SENTINELS_HONOR' },
    excenmille = { 'rank', 3 },
    naji       = { 'rank', 3 },
    kupipi     = { 'rank', 3 },
    curilla    = { 'rank', 5 },
    ayame      = { 'rank', 5 },
    nanaa      = { 'rank', 5 },
    ironeater  = { 'rank', 7 },
    ajido      = { 'rank', 7 },
    trion      = { 'rank', 10 },
    volker     = { 'rank', 10 },
    shantotto  = { 'rank', 10 },
    maat       = { 'quest', 'JEUNO', 'jeuno', 'SHATTERING_STARS' },
    prishe     = { 'mission', 'COP', 'cop', 'THE_MOTHERCRYSTALS' },
    ulmia      = { 'mission', 'COP', 'cop', 'AN_ETERNAL_MELODY' },
    cherukiki  = { 'mission', 'COP', 'cop', 'CHAINS_AND_BONDS' },
    shikareez  = { 'mission', 'COP', 'cop', 'THREE_PATHS' },
    nashmeira  = { 'mission', 'TOAU', 'toau', 'THE_EMPRESS_CROWNED' },
    zazarg     = { 'mission', 'TOAU', 'toau', 'IMPERIAL_CORONATION' },
    gadalar    = { 'mission', 'TOAU', 'toau', 'IMPERIAL_CORONATION' },
}

-- Ventures only
C.VENTURE = { 'arkhm', 'arkev', 'arkmr', 'arktt', 'arkgk' }

-- (2026-12-05, Hasuko) a Randomized character's jobs are fated, so it can't do the job quests whose Ciphers these are
-- (Blade of Darkness, Luck of the Draw, Against All Odds, A Knight's Test): its ventures may bring them home too
C.VENTURE_RANDOMIZED = { 'zeid', 'luzaf', 'qultada', 'halver' }

local function isRandomized(player)
    local H = xi.hardcore
    if H == nil or type(H.mode) ~= 'function' or H.RANDOM == nil then
        return false
    end

    local ok, mode = pcall(H.mode, player)
    return ok and mode == H.RANDOM
end

-- other words a look answers to in !squad cipher (its key, its name and a part of its name always work)
C.ALIASES = { aahm = 'arkhm', aaev = 'arkev', aamr = 'arkmr', aatt = 'arktt', aagk = 'arkgk' }

-----------------------------------
-- lookups
-----------------------------------
C.byKey, C.byModel, C.byItem, C.sorted = {}, {}, {}, {}
for _, look in ipairs(C.LOOKS) do
    C.byKey[look.key]     = look
    C.byModel[look.model] = look
    if look.item > 0 then
        C.byItem[look.item] = look
    end

    C.sorted[#C.sorted + 1] = look
end

table.sort(C.sorted, function(a, b)
    return a.name < b.name
end)

local function plain(text)
    return (string.lower(tostring(text or '')):gsub('[^%w]', ''))
end

local function hasBit(value, n)
    return math.floor((tonumber(value) or 0) / 2 ^ n) % 2 == 1
end

-- a chat line is cut after 150 bytes: longer text goes out as several lines, broken at a space
local function lines(text, limit)
    limit = limit or 140
    local out = {}
    text = tostring(text or '')
    while #text > limit do
        local cut = limit
        while cut > 40 and text:sub(cut, cut) ~= ' ' do
            cut = cut - 1
        end

        if text:sub(cut, cut) ~= ' ' then
            cut = limit
        end

        out[#out + 1] = (text:sub(1, cut):gsub('%s+$', ''))
        text = (text:sub(cut + 1):gsub('^%s+', ''))
    end

    if text ~= '' then
        out[#out + 1] = text
    end

    return out
end
C.lines = lines

-- system line(s) to one player
local function note(player, text)
    local channel = type(xi.msg) == 'table' and type(xi.msg.channel) == 'table' and xi.msg.channel.SYSTEM_3 or 29
    for _, line in ipairs(lines(text)) do
        player:printToPlayer(line, channel)
    end
end

-- the answer to a command: plain lines, as squad.lua's own
local function say(player, text)
    for _, line in ipairs(lines(text)) do
        player:printToPlayer(line)
    end
end

local function isBot(player)
    local ok, started = pcall(function()
        return player:getCharVar('[Bot]Started')
    end)
    if ok and started ~= nil and started ~= 0 then
        return true
    end

    local botCheck = rawget(_G, 'BotIsBot')
    return type(botCheck) == 'function' and botCheck(player:getID()) and true or false
end

local function roll(chance)
    return chance >= 100 or math.random() * 100 < chance
end

local function holds(player, itemId)
    local ok, has = pcall(function()
        return player:hasItem(itemId)
    end)
    return ok and has == true
end

local function unlocksOf(player)
    local get = rawget(_G, 'GetSquadUnlocks')
    if type(get) ~= 'function' then
        return {}
    end

    local ok, rows = pcall(get, player:getID())
    return ok and type(rows) == 'table' and rows or {}
end

-- this xi_map draws a Cipher look (squad.cpp sets the marker)
C.engineReady = function()
    return type(rawget(_G, 'SquadCipherEngine')) == 'function'
end

-----------------------------------
-- what the character has
-----------------------------------
-- the highest rank in any nation (changing nation does not take a look away)
C.rank = function(player)
    local best = 0
    for nation = 0, 2 do
        local ok, rank = pcall(function()
            return player:getRank(nation)
        end)
        if ok and type(rank) == 'number' and rank > best then
            best = rank
        end
    end

    return best
end

C.done = function(player, cond)
    if type(cond) ~= 'table' then
        return false
    end

    if cond[1] == 'rank' then
        return C.rank(player) >= cond[2]
    end

    local ok, result = pcall(function()
        if cond[1] == 'quest' then
            local log, id = xi.questLog[cond[2]], xi.quest.id[cond[3]][cond[4]]
            return log ~= nil and id ~= nil and player:hasCompletedQuest(log, id) == true
        elseif cond[1] == 'mission' then
            local log, id = xi.mission.log_id[cond[2]], xi.mission.id[cond[3]][cond[4]]
            if log == nil or id == nil then
                return false
            end

            if player:hasCompletedMission(log, id) == true then
                return true
            end

            -- past it (a mission set by a GM leaves no completed mark on the ones before it)
            local current = player:getCurrentMission(log)
            return type(current) == 'number' and current ~= 65535 and current > id
        end

        return false
    end)

    return ok and result == true
end

-- { [key] = true } for every look this character's squad may wear
C.unlocked = function(player)
    local have    = {}
    local unlocks = unlocksOf(player)
    local story   = player:getCharVar(C.VAR_STORY)
    for _, look in ipairs(C.LOOKS) do
        if look.item > 0 then
            have[look.key] = unlocks[look.item] == true or nil
        else
            have[look.key] = hasBit(story, look.bit) or nil
        end
    end

    return have
end

-- unlocks: the squad's unlock rows, when the caller has read them already (one database read for several looks)
C.has = function(player, look, unlocks)
    if look.item > 0 then
        return (unlocks or unlocksOf(player))[look.item] == true
    end

    return hasBit(player:getCharVar(C.VAR_STORY), look.bit)
end

-- (2026-12-04) any mate can wear any look; false brings back the old rule (only a look of the mate's own race and gender)
C.ANY_RACE = true

local function raceWord(race)
    return C.RACES[race] or 'such'
end

-- the story looks earned since the last look at it: marked, and returned as a list
C.refreshStory = function(player)
    local story = player:getCharVar(C.VAR_STORY)
    local now   = story
    local fresh = {}
    for _, look in ipairs(C.LOOKS) do
        if look.item == 0 and not hasBit(now, look.bit) and C.done(player, C.EARNED[look.key]) then
            now = now + 2 ^ look.bit
            fresh[#fresh + 1] = look
        end
    end

    if now ~= story then
        player:setCharVar(C.VAR_STORY, now)
    end

    return fresh
end

-- Match the !squad cipher command. New squadmates are player characters,
-- so the client may grey out their trade slots and they cannot wear a Cipher look.
local function usesNewBodies(player)
    local recruits = xi.recruits
    if recruits and type(recruits.newBodies) == 'function' then
        return recruits.newBodies(player)
    end

    return recruits and type(recruits.convertedOn) == 'function' and recruits.convertedOn()
end

-- refreshStory, and the news in chat
C.sync = function(player)
    local fresh = C.refreshStory(player)
    if #fresh == 1 and not usesNewBodies(player) then
        note(player, string.format('New squad look: %s (%s). See !squad cipher.', fresh[1].name, fresh[1].how))
    elseif #fresh > 0 then
        local names = {}
        for _, look in ipairs(fresh) do
            names[#names + 1] = look.name
        end

        note(player, string.format('New squad looks (%d): %s.', #fresh, table.concat(names, ', ')))
        note(player, usesNewBodies(player) and 'Saved to your collection. V2 squadmates cannot wear Cipher looks.' or
            'Any squad mate can wear them. See !squad cipher.')
    end

    return fresh
end

-----------------------------------
-- a Cipher for the character
-----------------------------------
local function itemName(look)
    return 'Cipher: ' .. look.name
end

-- hands over a look's Cipher. Returns 'item' (in the bags), 'squad' (no room: unlocked at once) or nil (the squad has
-- the look, or the character already carries the Cipher).
C.award = function(player, look, why, tell, unlocks)
    if look == nil or look.item == 0 or C.has(player, look, unlocks) or holds(player, look.item) then
        return nil
    end

    -- (a venture's own say does not break a long line: every line goes out short enough)
    local send = type(tell) == 'function' and tell or note
    tell = function(who, text)
        for _, line in ipairs(lines(text)) do
            send(who, line)
        end
    end

    local reason = why and (' (' .. why .. ')') or ''
    local okFree, free = pcall(function()
        return player:getFreeSlotsCount()
    end)
    if okFree and type(free) == 'number' and free > 0 then
        local okAdd, added = pcall(function()
            return player:addItem(look.item)
        end)
        if okAdd and added then
            pcall(function()
                local ID = zones[player:getZoneID()]
                player:messageSpecial(ID.text.ITEM_OBTAINED, look.item)
            end)
            if usesNewBodies(player) then
                tell(player, string.format('%s!%s V2 squadmates cannot wear it. !squad give %d consumes it to save the look in your collection.',
                    itemName(look), reason, look.item))
            else
                tell(player, string.format('%s!%s Trade it to a Classic squadmate or use !squad give %d to unlock the look.',
                    itemName(look), reason, look.item))
            end
            return 'item'
        end
    end

    local unlock = rawget(_G, 'UnlockSquadItem')
    if type(unlock) ~= 'function' then
        return nil
    end

    unlock(player:getID(), look.item)
    tell(player, string.format('%s!%s Your bags are full. Saved to your collection. V2 squadmates cannot wear Cipher looks.',
        itemName(look), reason))
    return 'squad'
end

-- quests and missions that are done: their Ciphers, and the story looks. At log in and when you change areas.
C.checkMilestones = function(player)
    if player == nil or isBot(player) then
        return
    end

    C.sync(player)
    local unlocks = unlocksOf(player)
    for _, look in ipairs(C.LOOKS) do
        local cond = C.EARNED[look.key]
        -- (2026-12-14, Discord tealeah_: "I keep tossing them and then when I zone, I get them back") a quest or mission
        -- Cipher is handed over once. One that was thrown away stays away; trading it to a mate is still how the look is
        -- unlocked, and the NM, battlefield and venture Ciphers can still be found again.
        if look.item > 0 and cond ~= nil and not unlocks[look.item] and player:getCharVar(C.VAR_GIVEN .. look.key) == 0 and C.done(player, cond) then
            local reason = look.how:gsub('; Randomized characters:.*$', ''):gsub('^finish ', 'for ')
            if C.award(player, look, reason, nil, unlocks) == 'item' or holds(player, look.item) then
                player:setCharVar(C.VAR_GIVEN .. look.key, 1)
            end
        end
    end
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)

    player:timer(5000, function(p)
        local ok, err = pcall(C.checkMilestones, p)
        if not ok then
            print('[ciphers] milestones: ' .. tostring(err))
        end
    end)

    return result
end)

-----------------------------------
-- NMs
-----------------------------------
C.onMobDeath = function(mob, player)
    if player == nil or not player:isPC() or mob:getMaster() ~= nil then
        return nil
    end

    local drop = C.NM_DROPS[mob:getName()]
    if drop == nil or mob:getZoneID() ~= drop[3] or isBot(player) then
        return nil
    end

    local look = C.byKey[drop[1]]
    if look == nil or C.has(player, look) or holds(player, look.item) or not roll(drop[2]) then
        return nil
    end

    return C.award(player, look, 'it dropped from ' .. (mob:getName():gsub('_', ' ')))
end

m:addOverride('xi.mob.onMobDeathEx', function(mob, player, isKiller, isWeaponSkillKill)
    super(mob, player, isKiller, isWeaponSkillKill)

    local ok, err = pcall(C.onMobDeath, mob, player)
    if not ok then
        print('[ciphers] drop: ' .. tostring(err))
    end
end)

-----------------------------------
-- battlefields
-----------------------------------
C.onBattlefieldWin = function(player, battlefield)
    if player == nil or battlefield == nil or not player:isPC() or isBot(player) then
        return nil
    end

    local entry = C.BATTLEFIELDS[battlefield:getID()]
    local look  = entry and C.byKey[entry[1]]
    if look == nil or C.has(player, look) or holds(player, look.item) or not roll(entry[2]) then
        return nil
    end

    return C.award(player, look, 'a battlefield reward')
end

m:addOverride('Battlefield.onBattlefieldWin', function(self, player, battlefield)
    super(self, player, battlefield)

    local ok, err = pcall(C.onBattlefieldWin, player, battlefield)
    if not ok then
        print('[ciphers] battlefield: ' .. tostring(err))
    end
end)

m:addOverride('BattlefieldQuest.onBattlefieldWin', function(self, player, battlefield)
    super(self, player, battlefield)

    local ok, err = pcall(C.onBattlefieldWin, player, battlefield)
    if not ok then
        print('[ciphers] battlefield: ' .. tostring(err))
    end
end)

-----------------------------------
-- Ventures: the Ark Angels
-----------------------------------
-- percent for a venture that lasted this many hours
C.ventureChance = function(hours)
    local perHour = tonumber(xi.settings and xi.settings.main and xi.settings.main.CIPHER_VENTURE_CHANCE) or C.VENTURE_CHANCE
    hours = math.max(0, math.min(C.VENTURE_HOURS, tonumber(hours) or 0))
    return math.max(0, math.min(100, perHour * hours))
end

-- squad_ventures.lua calls this once for every venture that comes home (venture: id, camp, hours, mates)
C.onVentureHome = function(player, venture, tell)
    if player == nil or isBot(player) then
        return nil
    end

    local chance = C.ventureChance(venture and venture.hours)
    if chance <= 0 or not roll(chance) then
        return nil
    end

    local pool = {}
    local keys = {}
    for _, key in ipairs(C.VENTURE) do
        keys[#keys + 1] = key
    end

    if isRandomized(player) then
        for _, key in ipairs(C.VENTURE_RANDOMIZED) do
            keys[#keys + 1] = key
        end
    end

    for _, key in ipairs(keys) do
        local look = C.byKey[key]
        if look ~= nil and not C.has(player, look) and not holds(player, look.item) then
            pool[#pool + 1] = look
        end
    end

    if #pool == 0 then
        return nil
    end

    local look = pool[math.random(#pool)]
    return C.award(player, look, 'found near ' .. tostring(venture and venture.camp or 'camp'), tell)
end

do
    local ok, ventures = pcall(require, 'modules/custom/lua/squad_ventures')
    if ok and type(ventures) == 'table' then
        ventures.homeHooks = ventures.homeHooks or {}
        ventures.homeHooks.ciphers = function(player, venture, tell)
            return C.onVentureHome(player, venture, tell)
        end
    else
        print('[ciphers] Ventures not found: the Ark Angel Ciphers cannot be found (' .. tostring(ventures) .. ')')
    end
end

-----------------------------------
-- giving a Cipher to the squad
-----------------------------------
C.isCipher = function(itemId)
    return type(itemId) == 'number' and itemId >= C.ITEM_FIRST and itemId <= C.ITEM_LAST
end

-- for !squad unlocked: what a squad_unlock row of ours is called
C.tradeName = function(itemId)
    local look = C.byItem[itemId]
    return look and (itemName(look) .. ' (look)') or nil
end

-- 'given' | 'have' | 'later' (a Cipher from after this world's era) | 'failed', and the look
C.unlock = function(owner, itemId, take)
    local look = C.byItem[itemId]
    if look == nil then
        return 'later', nil
    end

    if C.has(owner, look) then
        return 'have', look
    end

    local unlock = rawget(_G, 'UnlockSquadItem')
    if type(unlock) ~= 'function' or not take() then
        return 'failed', look
    end

    unlock(owner:getID(), look.item)
    return 'given', look
end

local function unlockedLine(look)
    return string.format('Your squad mates can look like %s now: Squads menu, Profile, Gear, Look, or !squad cipher <mate> %s.',
        look.name, look.key)
end

-- squad.lua's xi.squad.onTrade: a Cipher traded to a squad mate. speak(event, vars): the mate's own line.
C.onTrade = function(player, owner, trust, offer, speak)
    local result, look = C.unlock(owner, offer.itemId, function()
        return player:delItemAt(offer.itemId, 1, xi.inv.INVENTORY, offer.slot)
    end)

    if result == 'later' then
        speak('cannotuse')
        note(player, 'That Cipher is from after this world\'s era: your squad cannot use it.')
    elseif result == 'have' then
        speak('alreadyhave', { item = 'Cipher of ' .. look.name })
    elseif result == 'given' then
        speak('thanks', { item = 'Cipher of ' .. look.name })
        note(player, unlockedLine(look))
    else
        speak('failed')
    end
end

-- !squad give <a Cipher>
C.give = function(player, itemId)
    local result, look = C.unlock(player, itemId, function()
        return holds(player, itemId) and player:delItem(itemId, 1) ~= false
    end)

    if result == 'later' then
        say(player, 'That Cipher is from after this world\'s era: your squad cannot use it.')
    elseif result == 'have' then
        say(player, string.format('Your squad already has %s\'s look.', look.name))
    elseif result == 'given' then
        say(player, string.format('You give the %s to your squad.', itemName(look)))
        if usesNewBodies(player) then
            say(player, string.format('The %s look is saved to your collection. V2 squadmates cannot wear Cipher looks.', look.name))
        else
            say(player, unlockedLine(look))
        end
    else
        say(player, string.format('You do not have the %s with you.', look and itemName(look) or 'Cipher'))
    end
end

-----------------------------------
-- the look a mate wears
-----------------------------------
-- a mate's race as the game draws it (a Randomized character's mate: the race fate rolled)
C.mateRace = function(player, mate)
    local race = (tonumber(mate.race) or 0) > 0 and mate.race or 1
    if xi.hardcore ~= nil and type(xi.hardcore.randomSquadLook) == 'function' then
        local ok, fateRace = pcall(xi.hardcore.randomSquadLook, player, mate)
        if ok and type(fateRace) == 'number' and fateRace >= 1 and fateRace <= 8 then
            race = fateRace
        end
    end

    return race
end

-- the look this mate wears now, or nil: one that is set, fits its race and is unlocked
C.current = function(player, mate, race, have)
    local look = C.byModel[player:getCharVar(C.VAR_MATE .. mate.id)]
    if look == nil or (not C.ANY_RACE and look.race ~= (race or C.mateRace(player, mate))) then
        return nil
    end

    if have ~= nil then
        return have[look.key] and look or nil
    end

    return C.has(player, look) and look or nil
end

-- squad.lua's callMate: the model to draw this mate as, 0 = its own look. race: the race the call uses, if known.
-- The launcher's Squad tab may have set the look while you play, so the variables are read from the database first
-- (getCharVarsWithPrefix renews the rows it finds: the launcher writes a 0 and never deletes a row).
C.kept = {}
C.spawnModel = function(player, mate, race)
    if not C.engineReady() then
        return 0
    end

    local id, now = player:getID(), os.time()
    if C.kept[id] ~= now then
        C.kept[id] = now
        pcall(function()
            player:getCharVarsWithPrefix(C.VAR_MATE)
        end)
    end

    local look = C.current(player, mate, race)
    return look and look.model or 0
end

C.setMate = function(player, mateId, model)
    player:setCharVar(C.VAR_MATE .. mateId, model or 0)
end

-- the lines for the Squads menu, with !squad sheet <slot> (send: squad.lua's own say):
--   squadsheet:cipher|<model, 0 = its own look>|<name or ->|<1 = this map server draws it>
--   squadsheet:cipheropt|<model>|<name>     a look this mate can wear now
--   squadsheet:cipherlock|<name>|<how>      a look of its race that is not unlocked yet
C.sheet = function(player, mate, send)
    send = send or say
    C.sync(player)
    if usesNewBodies(player) then
        return
    end

    local race    = C.mateRace(player, mate)
    local have    = C.unlocked(player)
    local current = C.current(player, mate, race, have)
    local clean   = function(text)
        return (tostring(text or '?'):gsub('|', '/'))
    end

    send(player, string.format('squadsheet:cipher|%d|%s|%d', current and current.model or 0, current and clean(current.name) or '-',
        C.engineReady() and 1 or 0))
    for _, look in ipairs(C.sorted) do
        if C.ANY_RACE or look.race == race then
            if have[look.key] then
                send(player, string.format('squadsheet:cipheropt|%d|%s', look.model, clean(look.name)))
            else
                send(player, string.format('squadsheet:cipherlock|%s|%s', clean(look.name), clean(look.how)))
            end
        end
    end
end

-----------------------------------
-- !squad cipher
-----------------------------------
local function findMate(squad, word)
    if word == nil or word == '' then
        return nil
    end

    local slot  = tonumber(word)
    local lower = string.lower(word)
    for _, mate in ipairs(squad or {}) do
        if (slot ~= nil and mate.slot == slot) or (slot == nil and string.lower(tostring(mate.name)) == lower) then
            return mate
        end
    end

    return nil
end

-- the look a player means: a model number, a key, a name, or a part of a name that only one look has.
-- Returns the look, or nil and how many looks the words fit.
C.find = function(words)
    local typed = plain(words)
    if typed == '' then
        return nil, 0
    end

    local byNumber = C.byModel[tonumber(typed) or 0]
    if byNumber ~= nil then
        return byNumber, 1
    end

    local direct = C.byKey[typed] or C.byKey[C.ALIASES[typed] or '']
    if direct ~= nil then
        return direct, 1
    end

    local starts, holdsIt = {}, {}
    for _, look in ipairs(C.sorted) do
        local name = plain(look.name)
        if name == typed then
            return look, 1
        end

        if name:sub(1, #typed) == typed or look.key:sub(1, #typed) == typed then
            starts[#starts + 1] = look
        elseif name:find(typed, 1, true) then
            holdsIt[#holdsIt + 1] = look
        end
    end

    if #starts == 1 then
        return starts[1], 1
    elseif #starts == 0 and #holdsIt == 1 then
        return holdsIt[1], 1
    end

    return nil, #starts + #holdsIt
end

local function namesOf(list)
    local names = {}
    for _, look in ipairs(list) do
        names[#names + 1] = look.name
    end

    return table.concat(names, ', ')
end

local function overview(player, all)
    local have  = C.unlocked(player)
    local count = 0
    local byRace, missing = {}, {}
    for _, look in ipairs(C.sorted) do
        if have[look.key] then
            count = count + 1
            byRace[look.race] = byRace[look.race] or {}
            table.insert(byRace[look.race], look)
        else
            missing[#missing + 1] = look
        end
    end

    say(player, string.format('Cipher looks: %d of %d. Any squad mate can wear any of them.', count, #C.LOOKS))
    for race = 1, 8 do
        if byRace[race] ~= nil then
            say(player, string.format('%s: %s', raceWord(race), namesOf(byRace[race])))
        end
    end

    if all then
        for _, look in ipairs(missing) do
            say(player, string.format('To find: %s (%s): %s.', look.name, raceWord(look.race), look.how))
        end
    else
        say(player, '!squad cipher <mate> shows what fits a mate and how to find the rest; !squad cipher all lists everything.')
    end

    say(player, 'Trade a Cipher to a Classic squadmate or use !squad give <item id> to unlock its look.')
    if not C.engineReady() then
        say(player, '(This world\'s map server is from before Cipher looks: a chosen look shows once the server is rebuilt.)')
    end
end

local function mateView(player, mate)
    local race    = C.mateRace(player, mate)
    local have    = C.unlocked(player)
    local current = C.current(player, mate, race, have)
    local can, missing = {}, {}
    for _, look in ipairs(C.sorted) do
        if C.ANY_RACE or look.race == race then
            if have[look.key] then
                can[#can + 1] = look
            else
                missing[#missing + 1] = look
            end
        end
    end

    say(player, string.format('%s (%s): %s.', mate.name, raceWord(race), current and ('looks like ' .. current.name) or 'its own look'))
    say(player, #can > 0 and ('Can wear: ' .. namesOf(can) .. '.') or 'No look is unlocked yet.')
    for _, look in ipairs(missing) do
        say(player, string.format('To find: %s: %s.', look.name, look.how))
    end

    say(player, string.format('Use: !squad cipher %s <name> | off', mate.name))
end

-- squad.lua's !squad cipher [...]: squad = GetSquad(charId)
C.command = function(player, squad, arg1, arg2, arg3, arg4, arg5)
    C.sync(player)
    local first = string.lower(tostring(arg1 or ''))
    if first == '' or first == 'list' then
        overview(player, false)
        return
    elseif first == 'all' or first == 'find' then
        overview(player, true)
        return
    end

    -- GM: !squad cipher unlock <look> gives the look to your squad (to see it in game)
    if first == 'unlock' and (player:getGMLevel() or 0) > 0 then
        local look = C.find(table.concat({ arg2 or '', arg3 or '', arg4 or '', arg5 or '' }, ' '))
        if look == nil then
            say(player, '!squad cipher unlock <look> (GM): no such look, or more than one fits.')
        elseif look.item > 0 then
            UnlockSquadItem(player:getID(), look.item)
            say(player, string.format('(GM) %s\'s look is unlocked for your squad.', look.name))
        else
            local story = player:getCharVar(C.VAR_STORY)
            if not hasBit(story, look.bit) then
                player:setCharVar(C.VAR_STORY, story + 2 ^ look.bit)
            end

            say(player, string.format('(GM) %s\'s look is unlocked for your squad.', look.name))
        end

        return
    end

    local mate = findMate(squad, arg1)
    if mate == nil then
        say(player, string.format('You have no squad mate called %s (name or slot).', tostring(arg1)))
        say(player, 'Use: !squad cipher | !squad cipher all | !squad cipher <mate> | !squad cipher <mate> <name> | !squad cipher <mate> off')
        return
    end

    local words = table.concat({ arg2 or '', arg3 or '', arg4 or '', arg5 or '' }, ' '):gsub('^%s+', ''):gsub('%s+$', '')
    if words == '' then
        mateView(player, mate)
        return
    end

    local lower = string.lower(words)
    if lower == 'off' or lower == 'none' or lower == 'clear' or lower == '0' then
        C.setMate(player, mate.id, 0)
        say(player, string.format('%s shows its own look again. Dismiss and call them again to apply.', mate.name))
        return
    end

    local look, fits = C.find(words)
    if look == nil then
        say(player, fits > 1 and string.format('More than one look fits "%s": use more of the name.', words)
            or string.format('No look is called "%s". !squad cipher %s lists what %s can wear.', words, mate.name, mate.name))
        return
    end

    local race = C.mateRace(player, mate)
    if not C.ANY_RACE and look.race ~= race then
        say(player, string.format('%s cannot look like %s: that look is for %s mates, and %s is a %s.',
            mate.name, look.name, raceWord(look.race), mate.name, raceWord(race)))
        return
    end

    if not C.has(player, look) then
        say(player, string.format('%s cannot look like %s: not unlocked yet (%s).', mate.name, look.name, look.how))
        return
    end

    C.setMate(player, mate.id, look.model)
    say(player, string.format('%s now looks like %s. Dismiss and call them again to apply.', mate.name, look.name))
    if not C.engineReady() then
        say(player, '(This world\'s map server is from before Cipher looks: it shows once the server is rebuilt.)')
    end
end

-----------------------------------
SQUAD_CIPHERS = C
if type(xi.squad) == 'table' then
    xi.squad.ciphers = C
end

return m
