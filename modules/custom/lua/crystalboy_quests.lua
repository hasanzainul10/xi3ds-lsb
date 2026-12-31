-----------------------------------
-- FFXI Offline: the Gobbiebag quests give Crystal Boy items instead of bag space.
--
-- Every character starts with 80-slot bags here, so the original quests (which need the bag to be exactly
-- 30, 35, ... 75) could never start. This module rebuilds them around the same NPC (Bluffnix, Lower Jeuno),
-- the 75-era fame (Jeuno 3, 4, 5, 5, 6, 6, 7, 7, 8, 9, as Phoenix's era module sets) and the same trade (four materials, or a Bowl of Goblin Stew):
--   * a part can start once the previous part is complete (Part I: no requirement) and Jeuno fame is high enough,
--   * Bluffnix tells his own story in the chat log instead of the bag cutscenes: crystals remember old adventures,
--     the Crystal Boy is a goblin-found mechanism that plays them, and each cartridge is a Recollection of one adventure,
--   * the reward is a Crystal Boy item instead of 5 more slots.
-- Parts without a reward yet stay closed, as they were.
--   Part I   -> Crystal Boy (8100)
--   Part II  -> Duel Recollection   (8110, plays Forever XI Duel)
--   Part III -> Moogle Recollection (8111, plays Flappy Moogle)
--   Part IV  -> Seasons Recollection (8112, plays Seasons of Vana'diel: Echoes of the Crystal; 2026-12-17, Hurami:
--               "replace foreverfolk with this one". The same tablet as the Folk Recollection, renamed; Forever Folk
--               no longer ships. See SEASONS below.)
--   Part V   -> Spire Recollection  (8113, plays Hex Pop! / Shantotto's Spire; 2026-12-15, see HEXPOP below)
-- (2026-12-14, Hurami: "keep Forever XI Duel, take out the rest; part 1 is Forever Duel, part 2 is Flappy Moogle, part 3
-- is Forever Folk"; his parts count the games, so they are Gobbiebag Parts II-IV.) Legend of Jueno and Dragonland no
-- longer ship: Parts V and VI went back to the game's own bag quests, and the Jueno and Dragonland bonuses a character
-- already earned stay. (2026-12-14, Hurami: "the player will get their reward automatically on play, they don't have to
-- turn it in") a finished game pays at the next log in (deliverFinished, below): gil at once, the page and ring in the
-- delivery box. Every character that exists also gets the new tablets once (duel_recollection_gift.lua).
-- (2026-12-12, the user: "replace bluffnix's first recollection with this one and bump every other one up one";
-- before, Parts II-V gave Jueno I-IV and Part VI was closed.) Every character that existed then also got a Duel
-- Recollection in its delivery box (duel_recollection_gift.lua), and older characters hold the Jueno tablets their old
-- parts gave. So a part whose item the character already has costs nothing: Bluffnix sees it and moves on to the next
-- part (see owns and 'skip' below). Nobody trades materials for a tablet they have, and nobody is left a part behind.
-- After each: finish the game in the Crystal Boy (play time, see the addon's rewards.lua), then bring the Recollection
-- back to Bluffnix: a Memory key item (+1% monster exp under Signet, they add up), Page from the Dragon Chronicles,
-- Anniversary Ring, and 10,000 / 15,000 / 20,000 / 25,000 gil. Once per character. The Duel pays 10,000 gil and its +1%
-- is kept on the character (the key item file has no free ids, as for the Dragonland parts).
--
-- GM test helper: !cbfame <1-9> sets San d'Oria, Bastok and Windurst fame (Jeuno fame follows them).
-- It needs GM level 1 or more, so normal characters cannot use it.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/npc_util')
-----------------------------------
local m = Module:new('crystalboy_quests')

-- Bags (the launcher's "Full bags from the start", storage_config.lua; missing = on). On: every bag opens at 80 at log
-- in. Off: the classic way, 30 slots and +5 for each Gobbiebag part (the Crystal Boy parts still give their items).
-- (one table, not more file-level locals: kept small on purpose)
local bags =
{
    -- (2026-11-28, the user: "silver and steel need to earn them") Steel and Silver characters never get full bags:
    -- they have the classic bags whatever the world's setting (Iron and Randomized follow the setting)
    earn = function(player)
        local mode = player and player:getCharVar('[HC]Mode') or 0
        return mode == 2 or mode == 3
    end,

    full = function(player)
        local ok, cfg = pcall(require, 'modules/custom/lua/storage_config')
        if player and (player:getCharVar('[HC]Mode') == 2 or player:getCharVar('[HC]Mode') == 3) then
            return false
        end

        return not (ok and type(cfg) == 'table' and cfg.full_bags == false)
    end,

    -- a bag down to `target` slots, only when every item in it already sits within them (an item past the new size
    -- would be out of reach). True when it shrank.
    shrink = function(player, loc, target)
        local size = loc and player:getContainerSize(loc) or 0
        if size <= target then
            return false
        end

        local fits = true
        pcall(function()
            for _, item in ipairs(player:getItems(loc) or {}) do
                if item:getSlotID() > target then
                    fits = false
                end
            end
        end)
        if not fits then
            return false
        end

        player:changeContainerSize(loc, target - size)
        return player:getContainerSize(loc) == target
    end,

    all = { 'INVENTORY', 'MOGSAFE', 'MOGSATCHEL', 'MOGSACK', 'MOGCASE', 'WARDROBE', 'WARDROBE2', 'WARDROBE3', 'WARDROBE4',
            'WARDROBE5', 'WARDROBE6', 'WARDROBE7', 'WARDROBE8' },
}

-- (2026-12-06, Minx: "full bags checked on ... my mog sack is 0/0") The Phoenix merge of 30 Nov renamed the bags
-- (MOGSACK -> MOG_SACK, WARDROBE2 -> WARDROBE_2, ...). The names below are the old ones, so xi.inv[name] was nil and
-- every renamed bag was skipped: full bags opened only the inventory and Wardrobe 1, Steel and Silver stopped earning
-- their bags, and a classic character's Case and Wardrobes 2-8 stayed open. A bag is looked up by either name.
local INV_NAMES = { MOGSAFE = 'MOG_SAFE', MOGSATCHEL = 'MOG_SATCHEL', MOGSACK = 'MOG_SACK', MOGCASE = 'MOG_CASE',
    WARDROBE2 = 'WARDROBE_2', WARDROBE3 = 'WARDROBE_3', WARDROBE4 = 'WARDROBE_4', WARDROBE5 = 'WARDROBE_5',
    WARDROBE6 = 'WARDROBE_6', WARDROBE7 = 'WARDROBE_7', WARDROBE8 = 'WARDROBE_8' }
local function invOf(name)
    return xi.inv[name] or xi.inv[INV_NAMES[name] or '']
end

-- (2026-12-15, Discord datadecay: "the subjob quest said Mog Wardrobe +5, but no wardrobe opened") a Steel or Silver
-- character's bags go back to what it has earned at every log in, and Phoenix's wardrobe rewards for missions, quests and
-- key items (modules/phoenix/lua/custom/wardrobe_unlocks.lua) weren't counted as earned, so they were taken away again.
-- -> { [bag] = slots earned that way }, read from the rewards this character got ([Wardrobe]... character variables)
bags.phoenixRewards = nil
bags.wardrobeEarned = function(player)
    if bags.phoenixRewards == nil then
        bags.phoenixRewards = {}
        local f = io.open('modules/phoenix/lua/custom/wardrobe_unlocks.lua', 'r')
        if f then
            local seen = {}
            for var, bag, amount in f:read('*a'):gmatch("var%s*=%s*'(%[Wardrobe%][^']+)'%s*,%s*bag%s*=%s*xi%.inv%.([%u_%d]+)%s*,%s*amount%s*=%s*(%d+)") do
                if not seen[var] then
                    seen[var] = true
                    bags.phoenixRewards[#bags.phoenixRewards + 1] = { var = var, bag = bag, amount = tonumber(amount) }
                end
            end

            f:close()
        end
    end

    local out = {}
    for _, r in ipairs(bags.phoenixRewards) do
        local loc = xi.inv[r.bag]
        if loc and player:getCharVar(r.var) ~= 0 then
            out[loc] = (out[loc] or 0) + r.amount
        end
    end

    return out
end

local CRYSTAL_BOY = 8100

-- Rewards for finishing a Recollection (a Game Boy game) in the Crystal Boy, handed over by Bluffnix once per character.
-- titles = the ROM's internal title(s), as the addon records them in its claims file (DX and original versions)
-- memory = key item: +1% exp from monsters while Signet is active (one per finished Recollection, they add up)
local RECOLLECTIONS = {}

-- The Legend of Jueno memories (key items 1634, 2605, 2841, 2716) that characters earned before 2026-12-14 keep their +1%.
local MEMORY_KEY_ITEMS = { 1634, 2605, 2841, 2716 }

-- Forever XI Duel (2026-12-12): our own fighting game. No Memory key item (none are free): [CB]Done8110 carries its +1%.
local DUEL = 8110
RECOLLECTIONS[DUEL] =
{
    titles  = { 'FOREVER XI DUEL' },
    game    = 'Forever XI Duel',
    memory  = nil,
    items   = { 4198, 15793 },
    gil     = 10000,
    var     = '[CB]Done8110',
    story   = 'You fought all the way up the tower? Tell Bluffnix everything! ...The storm, the rivals, the last duel... hmm, hmm... Bluffnix has goosebumps.',
}

-- (2026-12-14) Flappy Moogle and Part IV's game: like the Duel, no key item; [CB]Done8111 / 8112 carry their +1%.
-- (2026-12-17, Hurami: "replace foreverfolk with this one, remove foreverfolk") Part IV's tablet (8112) plays Seasons
-- of Vana'diel: Echoes of the Crystal now. Forever Folk's title still counts as finished, so a character that had
-- earned Part IV's reward by playing it and not logged in since is still paid; nobody is paid twice ([CB]Done8112).
local FLAPPY, SEASONS = 8111, 8112
RECOLLECTIONS[FLAPPY] =
{
    titles  = { 'FLAPPY MOOGLE' },
    game    = 'Flappy Moogle',
    memory  = nil,
    items   = { 4198, 15793 },
    gil     = 15000,
    var     = '[CB]Done8111',
    story   = 'Across Ronfaure, Gustaberg and Sarutabaruta without touching one crystal? Bluffnix\'s pom is standing straight up!',
}
RECOLLECTIONS[SEASONS] =
{
    titles  = { 'VANA SEASONS', 'FOREVERFOLKN GB' },
    game    = 'Seasons of Vana\'diel',
    memory  = nil,
    items   = { 4198, 15793 },
    gil     = 20000,
    var     = '[CB]Done8112',
    story   = 'Season after season in that garden, and every road to the three nations walked? Bluffnix can almost smell the harvest.',
}

-- (2026-12-15, Hurami: "add this as the 4th crystalboy game from the gobbiebag, dont send it to everyone but if theyve
-- done it make sure they get it retroactively") Hex Pop! / Shantotto's Spire is Part V's reward. Characters that had
-- finished Part V already (when it was still a plain bag quest) get one by delivery box (duel_recollection_gift.lua);
-- nobody else is sent one.
local HEXPOP = 8113
RECOLLECTIONS[HEXPOP] =
{
    titles  = { 'SHANTOTTO POP' },
    game    = 'Hex Pop',
    memory  = nil,
    items   = { 4198, 15793 },
    gil     = 25000,
    var     = '[CB]Done8113',
    story   = 'All twelve rooms, right up to the Behemoth on the roof? Shantotto will be furious... Bluffnix loves it!',
}

-- the tablets every character got once by delivery box (duel_recollection_gift.lua), by marker
-- (2026-12-17) 8112 was sent as the Folk Recollection first ([CB]FolkGift) and, to whoever had none, as the Seasons
-- Recollection ([CB]SeasonsGift): either one sent means the character has the tablet.
local GIFT_MARKER = { [DUEL] = { '[CB]DuelGift' }, [FLAPPY] = { '[CB]FlappyGift' }, [SEASONS] = { '[CB]FolkGift', '[CB]SeasonsGift' },
                      [HEXPOP] = { '[CB]HexPopGift' } }

-- (2026-12-15, Hurami: "make it so the crystalboy and its games can go in and out of the trove") XITrove stores them
-- (they have no script and no item data, so nothing in xitrove.cpp refuses them), but the game's own hasItem cannot see
-- the trove. One there counts as had where Bluffnix would otherwise hand out a new copy: a second Rare copy on the
-- character would stop the stored one from ever coming out ("rare", apiTake). The trove is shared by the account's
-- characters (a hardcore character has its own), so any of them may take it out. Best effort: no trove, no answer.
local TROVE_PAGES = 40 -- 50 rows a page: 2,000 stacks looked at, at most

local function inTrove(player, id)
    if XiTrovePage == nil or id == nil then return false end
    local after = 0
    for _ = 1, TROVE_PAGES do
        local ok, page = pcall(XiTrovePage, player, after, 50)
        if not ok or type(page) ~= 'table' or not page.ok or type(page.rows) ~= 'table' then return false end
        for _, row in ipairs(page.rows) do
            if row.itemId == id then return true end
            after = row.id or after
        end
        if not page.more then return false end
    end
    return false
end

-- had anywhere at all, the trove included: only for "lost it, here is a new one"
local function hasAnywhere(player, id)
    return player:hasItem(id) or inTrove(player, id)
end

-- Does the character have this part's item already? Anywhere counts (bags, Mog House, wardrobes). The Duel also counts
-- once the thank-you copy was sent ([CB]DuelGift, duel_recollection_gift.lua): one waiting in the delivery box is not
-- seen by hasItem, and a second one could never be taken out (they are Rare).
local function owns(player, id)
    if id == nil then return false end
    if player:hasItem(id) then return true end
    for _, marker in ipairs(GIFT_MARKER[id] or {}) do
        if player:getCharVar(marker) == 1 then return true end
    end

    return false
end

-- (2026-12-15) the same, the trove included: a tablet stored there is not "lost"
local function ownsAnywhere(player, id)
    return owns(player, id) or inTrove(player, id)
end

-- reward = item id, or nil while that part has no reward yet (the part then stays closed)
local parts =
{
    { file = 'The_Gobbiebag_Part_I',    quest = 'THE_GOBBIEBAG_PART_I',    prev = nil,                       size = 30, fame = 3, reward = CRYSTAL_BOY,
      items = { 'SQUARE_OF_DHALMEL_LEATHER', 'STEEL_INGOT', 'SQUARE_OF_LINEN_CLOTH', 'PERIDOT' } },
    { file = 'The_Gobbiebag_Part_II',   quest = 'THE_GOBBIEBAG_PART_II',   prev = 'THE_GOBBIEBAG_PART_I',    size = 35, fame = 4, reward = DUEL,
      items = { 'SQUARE_OF_RAM_LEATHER', 'MYTHRIL_INGOT', 'SQUARE_OF_WOOL_CLOTH', 'TURQUOISE' }, recollection = DUEL },
    { file = 'The_Gobbiebag_Part_III',  quest = 'THE_GOBBIEBAG_PART_III',  prev = 'THE_GOBBIEBAG_PART_II',   size = 40, fame = 5, reward = FLAPPY,
      items = { 'SQUARE_OF_BLACK_TIGER_LEATHER', 'GOLD_INGOT', 'SQUARE_OF_VELVET_CLOTH', 'PAINITE' }, recollection = FLAPPY },
    { file = 'The_Gobbiebag_Part_IV',   quest = 'THE_GOBBIEBAG_PART_IV',   prev = 'THE_GOBBIEBAG_PART_III',  size = 45, fame = 5,
      reward = SEASONS,
      items = { 'CERMET_CHUNK', 'DARKSTEEL_INGOT', 'SQUARE_OF_SILK_CLOTH', 'GOSHENITE' }, recollection = SEASONS },
    { file = 'The_Gobbiebag_Part_V',    quest = 'THE_GOBBIEBAG_PART_V',    prev = 'THE_GOBBIEBAG_PART_IV',   size = 50, fame = 6, reward = HEXPOP,
      items = { 'RHODONITE', 'PAKTONG_INGOT', 'SQUARE_OF_MOBLINWEAVE', 'SQUARE_OF_BUGARD_LEATHER' }, recollection = HEXPOP },
    { file = 'The_Gobbiebag_Part_VI',   quest = 'THE_GOBBIEBAG_PART_VI',   prev = 'THE_GOBBIEBAG_PART_V',    size = 55, fame = 6, reward = nil,
      items = { 'SHAKUDO_INGOT', 'SQUARE_OF_BALLON_CLOTH', 'IOLITE', 'HIGH_QUALITY_EFT_SKIN' } },
    { file = 'The_Gobbiebag_Part_VII',  quest = 'THE_GOBBIEBAG_PART_VII',  prev = 'THE_GOBBIEBAG_PART_VI',   size = 60, fame = 7, reward = nil,
      items = { 'SQUARE_OF_LYNX_LEATHER', 'ADAMAN_INGOT', 'SQUARE_OF_RAINBOW_CLOTH', 'DEATHSTONE' } },
    { file = 'The_Gobbiebag_Part_VIII', quest = 'THE_GOBBIEBAG_PART_VIII', prev = 'THE_GOBBIEBAG_PART_VII',  size = 65, fame = 7, reward = nil,
      items = { 'SQUARE_OF_SMILODON_LEATHER', 'ELECTRUM_INGOT', 'SQUARE_OF_CILICE', 'ANGELSTONE' } },
    { file = 'The_Gobbiebag_Part_IX',   quest = 'THE_GOBBIEBAG_PART_IX',   prev = 'THE_GOBBIEBAG_PART_VIII', size = 70, fame = 8, reward = nil,
      items = { 'ORICHALCUM_INGOT', 'SQUARE_OF_PEISTE_LEATHER', 'SQUARE_OF_OIL_SOAKED_CLOTH', 'OXBLOOD_ORB' } },
    { file = 'The_Gobbiebag_Part_X',    quest = 'THE_GOBBIEBAG_PART_X',    prev = 'THE_GOBBIEBAG_PART_IX',   size = 75, fame = 9, reward = nil,
      items = { 'MOLYBDENUM_INGOT', 'SQUARE_OF_GRIFFON_LEATHER', 'SQUARE_OF_FOULARD', 'ANGEL_SKIN_ORB' } },
}

-- Bluffnix's own words for the Crystal Boy parts (the game's cutscenes only talk about bags).
-- Lines are spoken in the chat log, about two seconds apart.
local talk =
{
    lowFame =
    {
        'Hmph. Bluffnix does not know you.',
        'Bluffnix only shows his treasures to adventurers the people of Jeuno talk about. Come back when they say your name.',
    },
    recollection =
    {
        noTablet =
        {
            'Where is the Recollection? Bluffnix wants to hold it while you tell the story. Bring it in your bag!',
        },
        notYet =
        {
            'How far did you get? ...Not to the end yet? The tablet still hums with the unfinished part.',
            'Keep playing! When you have seen how the story ends, come and tell Bluffnix.',
        },
        finish =
        {
            'The crystal heard it too. Look, it left a little memory behind in you. Monsters will teach you a bit more, as long as Signet watches over you.',
            'And this is for you: a page of an old chronicle, a ring for quick learning, and some gil. A good story is worth paying for, hehe.',
        },
        noRoom =
        {
            'Your bag is too full! Make room for two things, then come back.',
        },
        thanks =
        {
            'Bluffnix still thinks about that story. The crystals remember so many more... Bluffnix keeps digging!',
        },
    },
    [1] =
    {
        start =
        {
            'Psst! You! You look like somebody who likes old things.',
            'Bluffnix digs in the old tunnels under Jeuno and finds... this! A little mechanism. Gears, glass, and a crystal heart that hums when you hold it.',
            'Crystals remember, you know. Old crystals remember the adventures of people long gone. Bluffnix thinks this box was made to show those memories!',
            'But the gears are rusty and the glass is cloudy. Bring Bluffnix a square of dhalmel leather, a steel ingot, a square of linen cloth and a peridot, and Bluffnix fixes it for you.',
            '...Or a bowl of Goblin Stew. Bluffnix works much better on a full belly.',
        },
        remind =
        {
            'The memory box waits! Dhalmel leather, a steel ingot, linen cloth and a peridot. Or a bowl of Goblin Stew, hehe.',
        },
        finish =
        {
            'Leather for the strap, steel for the gears, linen to polish the glass... and the peridot wakes up the crystal heart. Listen! It hums!',
            'Bluffnix calls it the Crystal Boy. Put a Recollection inside and it plays the memory, like you are there yourself.',
            'Recollections? Little crystal tablets that remember one great adventure each. Bluffnix has none yet... but Bluffnix keeps digging. Come back later!',
        },
    },
}

-- A chat line holds at most 150 characters: longer lines are split between words.
local function chunks(line, max)
    local out, cur = {}, ''
    for word in line:gmatch('%S+') do
        if cur ~= '' and #cur + 1 + #word > max then
            table.insert(out, cur)
            cur = word
        else
            cur = (cur == '' and word) or (cur .. ' ' .. word)
        end
    end
    if cur ~= '' then table.insert(out, cur) end
    return out
end

-- (2026-12-12) Parts II-VI: what Bluffnix says is put together from two things, because the tablet a part gives changed
-- (the Duel came first and the Jueno tablets moved up a part): the tablet's own story, and the part's materials.
talk.story =
{
    [DUEL] =
    {
        found =
        {
            'Crystal Boy friend! Bluffnix found something wedged in the wall of an old tower cellar.',
            'A Recollection! Not a journey, this one: a storm over a sealed tower, and eighteen fighters who each mean to be the last one standing.',
        },
        mended =
        {
            'Look! Clear as morning water. Bluffnix can hear steel ringing inside it.',
            'This is the Recollection of the Duel. Use it with your Crystal Boy, pick your fighter, and come and tell Bluffnix who wins!',
        },
        have =
        {
            'Crystal Boy friend! Bluffnix was going to mend a Recollection of the Duel for you... but you carry one already! All of Jeuno got one, Bluffnix hears.',
            'Then Bluffnix keeps his for the next adventurer. Come and talk again: there are more tablets in these tunnels.',
        },
    },
    [FLAPPY] =
    {
        found =
        {
            'Crystal Boy friend! Bluffnix found a tablet stuck in a moogle\'s nest on the Ru\'Lude rooftops. The moogle was not happy.',
            'A Recollection! Inside: a moogle flapping between floating crystals, from Ronfaure to Gustaberg to Sarutabaruta, kupo all the way.',
        },
        mended =
        {
            'There! Not a scratch. Bluffnix can hear little wings in it.',
            'This is the Recollection of the Moogle. Use it with your Crystal Boy and fly as far as you can!',
        },
        have =
        {
            'Crystal Boy friend! Bluffnix was going to mend a Recollection of the Moogle for you... but you carry one already!',
            'Then Bluffnix keeps his for the next adventurer. Come and talk again: there are more tablets in these tunnels.',
        },
    },
    [HEXPOP] =
    {
        found =
        {
            'Psst! Bluffnix found a tablet in the rubble under Heavens Tower. It crackles, and it giggles. Ohohoho...',
            'A Recollection of a certain Tarutaru\'s spire: twelve rooms of bubbles, and a Behemoth on the roof.',
        },
        mended =
        {
            'There! Mended and shining. Bluffnix only got singed a little.',
            'This is the Recollection of the Spire. Use it with your Crystal Boy and pop your way to the top!',
        },
        have =
        {
            'Crystal Boy friend! Bluffnix was going to mend a Recollection of the Spire for you... but you carry one already!',
            'Then Bluffnix keeps his for the next adventurer. Come and talk again: there are more tablets in these tunnels.',
        },
    },
    [SEASONS] =
    {
        found =
        {
            'Psst! Bluffnix found a tablet in a fishing net at Selbina. It smells of hay, rain and first snow.',
            'A Recollection of a farm that sees every season of Vana\'diel: fields, animals, festivals, and roads to all three nations.',
        },
        mended =
        {
            'There! Mended and shining. Bluffnix can almost hear the rooster.',
            'This is the Recollection of the Seasons. Use it with your Crystal Boy and grow something good!',
        },
        have =
        {
            'Crystal Boy friend! Bluffnix was going to mend a Recollection of the Seasons for you... but you carry one already!',
            'Then Bluffnix keeps his for the next adventurer. Come and talk again: there are more tablets in these tunnels.',
        },
    },
}

-- the usual line when a part's tablet is already on the character (an older character's Jueno tablet)
talk.have =
{
    'Hmm? Bluffnix was going to mend a Recollection for you... but you carry that very one already! Bluffnix remembers mending it.',
    'Then there is nothing to pay. Come and talk again: Bluffnix has dug up more.',
}

talk.needs =
{
    [2] =
    {
        ask    = 'But the crystal is cloudy and the frame is broken. Bluffnix needs a square of ram leather, a mythril ingot, a square of wool cloth and a turquoise to make it clear again.',
        stew   = '...A bowl of Goblin Stew also helps. Thinking is hungry work.',
        remind = 'The Recollection is still cloudy! Ram leather, a mythril ingot, wool cloth and a turquoise. Or Goblin Stew, hehe.',
    },
    [3] =
    {
        ask    = 'The tablet is chipped. Bluffnix needs a square of black tiger leather, a gold ingot, a square of velvet cloth and a painite to mend it.',
        stew   = '...Goblin Stew also works. Bluffnix always says so.',
        remind = 'The tablet is still chipped! Black tiger leather, a gold ingot, velvet cloth and a painite. Or Goblin Stew, hehe.',
    },
    [4] =
    {
        ask    = 'The tablet is cracked in three places. Bring a cermet chunk, a darksteel ingot, a square of silk cloth and a goshenite.',
        stew   = '...Or Goblin Stew. Bluffnix is very consistent about stew.',
        remind = 'The tablet is still cracked! A cermet chunk, a darksteel ingot, silk cloth and a goshenite. Or Goblin Stew.',
    },
    [5] =
    {
        ask    = 'It flickers too much to play. Bluffnix needs a rhodonite, a paktong ingot, a square of moblinweave and a square of bugard leather.',
        stew   = '...Goblin Stew helps Bluffnix think. Everything is easier with stew.',
        remind = 'The tablet still flickers! Rhodonite, a paktong ingot, moblinweave and bugard leather. Or Goblin Stew, hehe.',
    },
    [6] =
    {
        ask    = 'Its edges are worn smooth and the memory slips. Bluffnix needs a shakudo ingot, a square of ballon cloth, an iolite and a high-quality eft skin to dress it again.',
        stew   = '...Or Goblin Stew. Bluffnix never changes his mind about stew.',
        remind = 'The tablet is still worn! A shakudo ingot, ballon cloth, an iolite and a high-quality eft skin. Or Goblin Stew, hehe.',
    },
}

for partNo, need in pairs(talk.needs) do
    local story = talk.story[parts[partNo].recollection or 0]
    if story ~= nil then -- (2026-12-14) a part without a tablet now is the game's own bag quest
        local start = {}
        for _, line in ipairs(story.found) do table.insert(start, line) end
        table.insert(start, need.ask)
        table.insert(start, need.stew)
        talk[partNo] = { start = start, remind = { need.remind }, finish = story.mended, have = story.have or talk.have }
    end
end

-- (2026-11-27, Hasuko) a part that is finished, and its Crystal Boy or Recollection is nowhere on the character: one
-- that came from another server (character transfer: the quest log comes, the item does not), or one thrown away
talk.lost =
{
    crystalboy =
    {
        'Hmm? Where is your Crystal Boy? Bluffnix fixed one for you, Bluffnix remembers the stew!',
        'Lucky for you, Bluffnix found another one in the old tunnels. Same gears, same crystal heart. Take it, and do not lose this one!',
    },
    recollection =
    {
        'Your Recollection is gone? Crystals do not like to be forgotten... but Bluffnix keeps a copy of every memory he mends.',
        'Here. The same tablet, polished again. Play it to the end and come and tell Bluffnix!',
    },
}

local function speak(player, lines)
    local channel = xi.msg.channel.NS_SAY or xi.msg.channel.SAY or 0
    for i, line in ipairs(lines or {}) do
        local delay = (i - 1) * 2200
        local say = function(p)
            for _, part in ipairs(chunks(line, 140)) do
                p:printToPlayer(part, channel, 'Bluffnix')
            end
        end
        if delay == 0 or type(player.timer) ~= 'function' then
            say(player)
        else
            player:timer(delay, say)
        end
    end
end

-- The Crystal Boy addon writes what each character finished to
--   <Ashita>\config\addons\crystalboy\claims\<Character>\claims.lua
-- (the server and the game run on the same PC). The Ashita folder comes from kit_paths.lua (written by the launcher
-- every launch), else from the kit's config.json, else C:\Ashita-v4beta-main.
local function ashitaDir()
    local okp, paths = pcall(require, 'modules/custom/lua/kit_paths')
    if okp and type(paths) == 'table' and type(paths.ashita) == 'string' and paths.ashita ~= '' then
        return (paths.ashita:gsub('[/\\]+$', ''))
    end
    local kit = (okp and type(paths) == 'table' and type(paths.kit) == 'string' and paths.kit ~= '') and paths.kit or 'C:\\FFXISOLO\\'
    local dir = 'C:\\Ashita-v4beta-main'
    local f = io.open(kit .. 'config.json', 'r')
    if f then
        local text = f:read('*a')
        f:close()
        local found = text and text:match('"ashita_dir"%s*:%s*"(.-)"')
        if found and found ~= '' then dir = found:gsub('\\\\', '\\') end
    end
    return dir
end

local function cleanName(s)
    s = tostring(s or ''):gsub('[^%w%-_ %.%(%)%[%]]', '_')
    if s == '' then s = 'default' end
    return s
end

local function readClaims(player)
    local path = ashitaDir() .. '\\config\\addons\\crystalboy\\claims\\' .. cleanName(player:getName()) .. '\\claims.lua'
    local f = io.open(path, 'r')
    if not f then return {} end
    local src = f:read('*a')
    f:close()
    local fn
    if setfenv then
        fn = loadstring(src)
        if fn then setfenv(fn, {}) end
    else
        fn = load(src, 'claims', 't', {})
    end
    if not fn then return {} end
    local ok, t = pcall(fn)
    return (ok and type(t) == 'table') and t or {}
end

local function finished(player, r)
    if player:getCharVar(r.var .. 'GM') == 1 then return true end -- set by the GM test command !cbfinish
    local claims = readClaims(player)
    for _, title in ipairs(r.titles) do
        if type(claims[title]) == 'table' then return true end
    end

    return false
end

local function rewardRecollection(player, r)
    if not npcUtil.giveItem(player, r.items) then -- nothing is given unless every item fits
        speak(player, talk.recollection.noRoom)
        return
    end

    player:setCharVar(r.var, 1)
    player:addGil(r.gil)
    local ID = zones[player:getZoneID()]
    if ID and ID.text and ID.text.GIL_OBTAINED then player:messageSpecial(ID.text.GIL_OBTAINED, r.gil) end
    if r.memory then npcUtil.giveKeyItem(player, r.memory) end
    local lines = { r.story }
    for _, l in ipairs(talk.recollection.finish) do table.insert(lines, l) end
    speak(player, lines)
end

-- (2026-12-14, Hurami: "the player will get their reward automatically on play, they don't have to turn it in to the
-- goblin") a finished game pays by itself: gil at once, the page and the ring in the delivery box (nothing can be lost to
-- a full bag), and its +1% from then on. Checked at log in, and when zoning at most every five minutes, so a game
-- finished during a session pays soon after too. Marked first, so it never pays twice.
local AUTO_CHECK = {} -- [player id] = os.time() of the last check while zoning

local function deliverFinished(player)
    for id, r in pairs(RECOLLECTIONS) do
        if player:getCharVar(r.var) == 0 and finished(player, r) then
            local sent = SendItemToDeliveryBox ~= nil
            if not sent and not npcUtil.giveItem(player, r.items) then
                player:printToPlayer(string.format('%s finished! Make room for two items and log in again for your reward.', r.game),
                    xi.msg.channel.SYSTEM_3)
                return
            end

            player:setCharVar(r.var, 1)
            if sent then
                for _, item in ipairs(r.items) do
                    SendItemToDeliveryBox(player:getName(), item, 1, 'Bluffnix')
                end
            end

            player:addGil(r.gil)
            if r.memory then npcUtil.giveKeyItem(player, r.memory) end
            player:printToPlayer(string.format('%s finished! Bluffnix sent your reward: %d gil%s, and +1%% experience while Signet is active from now on.',
                r.game, r.gil, sent and ', and a Page from the Dragon Chronicles and an Anniversary Ring in your delivery box' or
                ', a Page from the Dragon Chronicles and an Anniversary Ring'), xi.msg.channel.SYSTEM_3)
            speak(player, { r.story })
        end
    end
end

-- Bluffnix talks about one thing at a time. Every Gobbiebag part asks this plan what he should do now, and only the
-- matching part answers (the game runs every matching handler, so the parts must never overlap).
-- Order: a part in progress > a Recollection ready to hand in > the next part to start > a Recollection still being
-- played > a thank-you.
local function questId(name) return name and xi.quest.id.jeuno[name] or nil end

local function statusOf(player, p)
    return player:getQuestStatus(xi.questLog.JEUNO, questId(p.quest))
end

local function bluffnixPlan(player)
    for k, p in ipairs(parts) do
        if p.reward and statusOf(player, p) == xi.questStatus.QUEST_ACCEPTED then
            -- (2026-12-12) in progress, and its item is already on the character (the Duel came by delivery box, or an
            -- older character's Jueno tablet now belongs to this part): no trade, the part is simply done
            return k, (k > 1 and owns(player, p.reward)) and 'skip' or 'accepted'
        end
    end

    -- (2026-12-12) a finished game is handed in whatever its part's state: the tablet may have come from the part it
    -- used to belong to, or from the delivery box, before Bluffnix has caught up
    for k, p in ipairs(parts) do
        local r = p.recollection and RECOLLECTIONS[p.recollection]
        if r and statusOf(player, parts[1]) == xi.questStatus.QUEST_COMPLETED and player:getCharVar(r.var) == 0 and
            player:hasItem(p.recollection, xi.inv.INVENTORY) and finished(player, r)
        then
            return k, 'claim'
        end
    end

    -- (2026-11-27, Hasuko) Part I is finished and its Crystal Boy is nowhere on the character (transferred from another
    -- server, or thrown away): a new one, before anything else. (A lost Recollection: below, where he would ask for it.)
    -- (2026-12-15) one in the trove is not lost
    if statusOf(player, parts[1]) == xi.questStatus.QUEST_COMPLETED and not hasAnywhere(player, CRYSTAL_BOY) then
        return 1, 'lost'
    end

    for k, p in ipairs(parts) do
        local prevDone = p.prev == nil or player:hasCompletedQuest(xi.questLog.JEUNO, questId(p.prev))
        if p.reward and statusOf(player, p) == xi.questStatus.QUEST_AVAILABLE and prevDone then
            if k > 1 and owns(player, p.reward) then
                return k, 'skip' -- (whatever the fame: the tablet was earned or given already)
            end

            return k, (player:getFameLevel(xi.fameArea.JEUNO) >= p.fame) and 'start' or 'lowFame'
        end
    end

    if not bags.full(player) then
        for _, p in ipairs(parts) do
            if not p.reward then
                local st = statusOf(player, p)
                if st == xi.questStatus.QUEST_ACCEPTED or (st == xi.questStatus.QUEST_AVAILABLE and
                    player:hasCompletedQuest(xi.questLog.JEUNO, questId(p.prev)) and
                    player:getContainerSize(xi.inv.INVENTORY) >= p.size)   -- (2026-11-29) as helpers.lua: at least
                then
                    return nil -- (the game's own part answers)
                end
            end
        end
    end

    local pending, done
    for k, p in ipairs(parts) do
        local r = p.recollection and RECOLLECTIONS[p.recollection]
        if r and statusOf(player, p) == xi.questStatus.QUEST_COMPLETED then
            if player:getCharVar(r.var) == 0 then pending = pending or k else done = k end
        end
    end

    if pending then
        local tablet = parts[pending].recollection
        if player:hasItem(tablet, xi.inv.INVENTORY) then
            return pending, 'notYet'
        end

        -- (2026-11-27) not in the bag, and not anywhere else either: a new one instead of "bring it"
        -- (2026-12-14) one waiting in the delivery box (the thank-you copy) counts as had: never a second Rare tablet
        -- (2026-12-15) one in the trove counts too: "bring it in your bag"
        return pending, ownsAnywhere(player, tablet) and 'noTablet' or 'lost'
    end

    if done then return done, 'thanks' end
    return nil
end

local function planIs(player, partNo, kinds)
    local ok, k, kind = pcall(bluffnixPlan, player)
    if not ok or k ~= partNo then return false end
    for _, want in ipairs(kinds) do
        if kind == want then return true end
    end

    return false
end

local function buildSections(quest, p, partNo)
    local trade = {}
    for _, name in ipairs(p.items) do
        table.insert(trade, xi.item[name])
    end

    local stew  = xi.item.BOWL_OF_GOBLIN_STEW_880
    local words = talk[partNo] or {}
    local rTalk = talk.recollection

    local function onSection(kinds, handlers)
        return
        {
            check = function(player, status, vars)
                return planIs(player, partNo, kinds)
            end,

            [xi.zone.LOWER_JEUNO] = { ['Bluffnix'] = handlers },
        }
    end

    return
    {
        onSection({ 'start' }, {
            onTrigger = function(player, npc)
                quest:begin(player)
                speak(player, words.start)
                return quest:noAction()
            end,
        }),

        onSection({ 'lowFame' }, {
            onTrigger = function(player, npc)
                speak(player, talk.lowFame)
                return quest:noAction()
            end,
        }),

        onSection({ 'skip' }, {
            onTrigger = function(player, npc)
                quest:complete(player)
                speak(player, words.have or talk.have)
                bags.grow(player) -- (classic bags: the part's +5, as when it is traded for)
                return quest:noAction()
            end,
        }),

        onSection({ 'accepted' }, {
            onTrade = function(player, npc, trade_)
                if npcUtil.tradeHasExactly(trade_, trade) or npcUtil.tradeHasExactly(trade_, stew) then
                    -- the item first: with a full bag nothing is taken and the quest stays open
                    if npcUtil.giveItem(player, p.reward) then
                        player:confirmTrade()
                        quest:complete(player)
                        speak(player, words.finish)
                        bags.grow(player) -- (classic bags: the part's +5 as well)
                    end
                else
                    speak(player, words.remind)
                end

                return quest:noAction()
            end,

            onTrigger = function(player, npc)
                speak(player, words.remind)
                return quest:noAction()
            end,
        }),

        onSection({ 'lost' }, {
            onTrigger = function(player, npc)
                if npcUtil.giveItem(player, p.reward) then
                    speak(player, p.recollection and talk.lost.recollection or talk.lost.crystalboy)
                end

                return quest:noAction()
            end,
        }),

        onSection({ 'claim' }, {
            onTrigger = function(player, npc)
                rewardRecollection(player, RECOLLECTIONS[p.recollection])
                return quest:noAction()
            end,
        }),

        onSection({ 'notYet', 'noTablet' }, {
            onTrigger = function(player, npc)
                local _, kind = bluffnixPlan(player)
                speak(player, kind == 'noTablet' and rTalk.noTablet or rTalk.notYet)
                return quest:noAction()
            end,
        }),

        onSection({ 'thanks' }, {
            onTrigger = function(player, npc)
                speak(player, rTalk.thanks)
                return quest:noAction()
            end,
        }),
    }
end

-- Bags at log in. Full bags (the default): every bag is opened at 80 (inventory, Mog Safe, Satchel, Sack, Case and the
-- eight Mog Wardrobes; the Mog Locker keeps its rental). Classic: the inventory (and Satchel) get the +5 for every
-- Gobbiebag part already done, so a character that finished parts while bags were full, or before this, isn't short.
-- Bags never shrink. (2026-11-17, the user's rule; 2026-11-16: a new world had 30-slot bags and no way to grow them.)
bags.grow = function(player)
    local size = player:getContainerSize(xi.inv.INVENTORY)
    if size <= 0 or size >= 80 then
        return
    end

    player:changeContainerSize(xi.inv.INVENTORY, 5)
    if player:getContainerSize(xi.inv.MOG_SATCHEL) > 0 then
        player:changeContainerSize(xi.inv.MOG_SATCHEL, 5)
    end

    player:printToPlayer(string.format('Your inventory now holds %d items.', player:getContainerSize(xi.inv.INVENTORY)), xi.msg.channel.SYSTEM_3)
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if BotIsBot and BotIsBot(player:getID()) then
        return result
    end

    -- (2026-12-14) finished games pay by themselves: at every log in, and when zoning at most every five minutes
    if not zoning or os.time() - (AUTO_CHECK[player:getID()] or 0) >= 300 then
        AUTO_CHECK[player:getID()] = os.time()
        local okD, errD = pcall(deliverFinished, player)
        if not okD then print('[crystalboy_quests] reward check failed: ' .. tostring(errD)) end
    end

    if zoning then
        return result
    end

    -- (2026-11-25, delukard) The hub never touches bags: a visitor keeps the bags they brought from home. Before this
    -- the hub's full bags opened a Hardcore or classic character's every bag, and that went home with them.
    if xi.hardcore and xi.hardcore.isHub then
        return result
    end

    if bags.full(player) then
        local opened = false
        for _, name in ipairs(bags.all) do
            local loc  = invOf(name)
            local size = loc and player:getContainerSize(loc) or 80
            if size < 80 then
                player:changeContainerSize(loc, 80 - size)
                opened = true
            end
        end

        if opened then
            player:printToPlayer('Your bags are all open at 80 slots: inventory, Mog Safe, Satchel, Sack, Case and Wardrobes.', xi.msg.channel.SYSTEM_3)
        end
    else
        local done = 0
        for _, p in ipairs(parts) do
            if player:hasCompletedQuest(xi.questLog.JEUNO, questId(p.quest)) then
                done = done + 1
            end
        end

        local want = math.min(80, 30 + 5 * done)
        -- (2026-11-28) a Steel or Silver character that had full bags (v0.3.14) goes back to what it has earned; a bag
        -- with items in its last slots waits until they are moved up (nothing is ever lost)
        if bags.earn(player) then
            local shrunk, waiting = {}, false
            -- (2026-11-30, krazy and Gendou) what a character earned in other ways counts too, and space taken by the
            -- first version of this (v0.4.0) grows back: the Mog Safe's +10 from each of the three moogle quests, the
            -- Mog Wardrobe 3 slots from Ark Angels (mission_wardrobe_unlocks.lua) and a Mog Sack bought from the
            -- Artisan Moogle (kept, at most the inventory's earned size, which is as far as he expands it).
            local safe = 50
            for _, q in ipairs({ 'GIVE_A_MOOGLE_A_BREAK', 'MOOGLES_IN_THE_WILD', 'THE_MOOGLE_PICNIC' }) do
                local id = xi.quest.id.otherAreas and xi.quest.id.otherAreas[q]
                if id and player:hasCompletedQuest(xi.questLog.OTHER_AREAS, id) then
                    safe = safe + 10
                end
            end

            local wardrobe3 = 0
            pcall(function()
                if player:hasCompletedMission(xi.mission.log_id.ZILART, xi.mission.id.zilart.ARK_ANGELS) then
                    wardrobe3 = 5
                end
            end)

            local sack = player:getContainerSize(xi.inv.MOG_SACK) > 0 and want or 0
            local fromPhoenix = {}
            pcall(function()
                fromPhoenix = bags.wardrobeEarned(player)
            end)
            local function wr(name, base)
                return math.min(80, base + (fromPhoenix[invOf(name)] or 0))
            end
            local earned = { { 'INVENTORY', want, 'inventory' }, { 'MOGSATCHEL', want, 'Mog Satchel' },
                             { 'MOGSAFE', math.min(80, safe), 'Mog Safe' }, { 'MOGSACK', sack, 'Mog Sack' },
                             { 'MOGCASE', 0, 'Mog Case' },
                             { 'WARDROBE', wr('WARDROBE', 0), 'Mog Wardrobe' }, { 'WARDROBE2', wr('WARDROBE2', 0), 'Mog Wardrobe 2' },
                             { 'WARDROBE3', wr('WARDROBE3', wardrobe3), 'Mog Wardrobe 3' }, { 'WARDROBE4', wr('WARDROBE4', 0), 'Mog Wardrobe 4' },
                             { 'WARDROBE5', 0, 'Mog Wardrobe 5' }, { 'WARDROBE6', 0, 'Mog Wardrobe 6' },
                             { 'WARDROBE7', 0, 'Mog Wardrobe 7' } }
            for _, b in ipairs(earned) do
                local loc = invOf(b[1])
                if loc and player:getContainerSize(loc) > b[2] then
                    if bags.shrink(player, loc, b[2]) then
                        shrunk[#shrunk + 1] = b[3]
                    else
                        waiting = true
                    end
                end
            end

            local regrown = {}
            for _, b in ipairs(earned) do
                local loc = invOf(b[1])
                if loc and b[1] ~= 'INVENTORY' and b[1] ~= 'MOGSATCHEL' and b[1] ~= 'MOGSACK'
                    and player:getContainerSize(loc) < b[2] then
                    player:changeContainerSize(loc, b[2] - player:getContainerSize(loc))
                    regrown[#regrown + 1] = string.format('%s (%d)', b[3], player:getContainerSize(loc))
                end
            end

            if #regrown > 0 then
                player:printToPlayer('Your earned bag space is back: ' .. table.concat(regrown, ', ') .. '.', xi.msg.channel.SYSTEM_3)
            end

            if #shrunk > 0 then
                player:printToPlayer('Steel and Silver earn their bags: ' .. table.concat(shrunk, ', ') ..
                    ' back to what you have earned (the Gobbiebag quests grow them).', xi.msg.channel.SYSTEM_3)
            end

            if waiting then
                player:printToPlayer('Steel and Silver earn their bags: some bags still hold items past their earned size. ' ..
                    'Move or sort those items, and they shrink at your next log in. Nothing is lost.', xi.msg.channel.SYSTEM_3)
            end
        end

        local size = player:getContainerSize(xi.inv.INVENTORY)
        if size > 0 and size < want then
            player:changeContainerSize(xi.inv.INVENTORY, want - size)
            local satchel = player:getContainerSize(xi.inv.MOG_SATCHEL)
            if satchel > 0 and satchel < want then
                player:changeContainerSize(xi.inv.MOG_SATCHEL, want - satchel)
            end

            player:printToPlayer(string.format('Your inventory now holds %d items (your Gobbiebag quests).', want), xi.msg.channel.SYSTEM_3)
        end

        -- (2026-11-20, Trinity: "Mog Satchel at the start, like new players get on Phoenix") Classic bags: the Mog
        -- Satchel is open from the start at the inventory's size (Phoenix gives it to an account with a security
        -- token; nobody has one here, so it stayed closed). The Gobbiebag quests grow an open Satchel with the inventory.
        do
            local inventory = player:getContainerSize(xi.inv.INVENTORY)
            local satchel   = player:getContainerSize(xi.inv.MOG_SATCHEL)
            if inventory > 0 and satchel < inventory then
                player:changeContainerSize(xi.inv.MOG_SATCHEL, inventory - satchel)
                if satchel == 0 then
                    player:printToPlayer(string.format('Your Mog Satchel is open: %d slots.', inventory), xi.msg.channel.SYSTEM_3)
                end
            end
        end

        -- Classic: a brand-new character's Mog Wardrobes 1-8 and Mog Case start closed, as on Phoenix
        -- (disable_optional_storage.sql); Phoenix's mission and quest rewards open them 5 at a time. The database
        -- default is 80, so without this they were all open. Only empty bags on a first log in: bags never shrink.
        if firstLogin then
            for _, name in ipairs({ 'MOGCASE', 'WARDROBE', 'WARDROBE2', 'WARDROBE3', 'WARDROBE4', 'WARDROBE5', 'WARDROBE6', 'WARDROBE7', 'WARDROBE8' }) do
                local loc  = invOf(name)
                local size = loc and player:getContainerSize(loc) or 0
                if size > 0 and player:getFreeSlotsCount(loc) >= size then
                    player:changeContainerSize(loc, -size)
                end
            end
        end
    end

    return result
end)

m:addOverride('xi.server.onServerStart', function()
    super()

    local full = bags.full()
    for partNo, p in ipairs(parts) do
        if p.reward then
            xi.module.modifyInteractionEntry('scripts/quests/jeuno/' .. p.file, function(quest)
                quest.sections = buildSections(quest, p, partNo)
            end)
        else
            -- (2026-11-29, Trinity: Part IX, bag at 70, one of each item, Bluffnix only repeats himself) parts VI-X stay
            -- the game's own bag quests and answer whoever earns their bags: classic bags, and Steel and Silver, which
            -- never get full bags even when the server has them on. Before, full bags on the server replaced these parts
            -- with sections that never answer, so an earning character could not finish them. A character with full bags
            -- (80 slots already) is left out here, as before.
            xi.module.modifyInteractionEntry('scripts/quests/jeuno/' .. p.file, function(quest)
                for _, section in ipairs(quest.sections or {}) do
                    local check = section.check
                    if type(check) == 'function' then
                        section.check = function(player, status, vars)
                            return not bags.full(player) and check(player, status, vars)
                        end
                    end
                end
            end)
        end
    end
end)

-- The event's games (Horro's Visit, cartridges 8105-8109 in crystalboy-games). The client key-item file has no free
-- ids left, so a finished game is recorded on the character from the addon's claims file instead of with a Memory key
-- item: parts I-II add 1% experience each, parts III-V add 1% to the combat and magic skill-up rates each, all while
-- Signet is active. The claims file is only read while something is still missing, at most once every five minutes.
local DRAGONLAND =
{
    { title = 'DRAGONLAND 1', var = '[CB]DL1', kind = 'exp',   name = 'Dragonland I'   },
    { title = 'DRAGONLAND 2', var = '[CB]DL2', kind = 'exp',   name = 'Dragonland II'  },
    { title = 'DRAGONLAND 3', var = '[CB]DL3', kind = 'skill', name = 'Dragonland III' },
    { title = 'DRAGONLAND 4', var = '[CB]DL4', kind = 'skill', name = 'Dragonland IV'  },
    { title = 'DRAGONLAND 5', var = '[CB]DL5', kind = 'skill', name = 'Dragonland V'   },
}

local DL_CHECK = {}   -- [player id] = os.time() of the last claims read
local DL_MODS  = {}   -- [player id] = { combat, magic }: the percentage we have added

local function dragonlandCount(player, kind)
    local n = 0
    for _, g in ipairs(DRAGONLAND) do
        if g.kind == kind and player:getCharVar(g.var) == 1 then n = n + 1 end
    end

    return n
end

-- +1% skill-up chance per finished part III-V, while Signet is active. Only our own share is ever taken back out, so
-- a Moghancement or a piece of gear that also raises the rate keeps its bonus.
local function applySkillGain(player)
    local have = player:hasStatusEffect(xi.effect.SIGNET) and dragonlandCount(player, 'skill') or 0
    local was  = DL_MODS[player:getID()] or { combat = 0, magic = 0 }
    if was.combat ~= have then
        player:setMod(xi.mod.COMBAT_SKILLUP_RATE, player:getMod(xi.mod.COMBAT_SKILLUP_RATE) - was.combat + have)
        was.combat = have
    end

    if was.magic ~= have then
        player:setMod(xi.mod.MAGIC_SKILLUP_RATE, player:getMod(xi.mod.MAGIC_SKILLUP_RATE) - was.magic + have)
        was.magic = have
    end

    DL_MODS[player:getID()] = was
end

local function refreshDragonland(player, force)
    if not player then return end
    local open = false
    for _, g in ipairs(DRAGONLAND) do
        if player:getCharVar(g.var) == 0 then open = true; break end
    end

    local now  = os.time()
    local last = DL_CHECK[player:getID()] or 0
    if not force and (not open or now - last < 300) then
        applySkillGain(player)
        return
    end

    -- (2026-12-14) Dragonland no longer ships: the parts a character finished keep their bonus, nothing new is read
    DL_CHECK[player:getID()] = now
    applySkillGain(player)
end

-- Memories of finished Recollections: +1% exp from monsters each while Signet is active.
-- Added once to the final number (after Dedication, chains and the era tables), only for the player, not squad mates.
m:addOverride('xi.experiencePoints.calculate', function(member, mob, data)
    local result = super(member, mob, data)
    if
        result == nil or
        type(result.exp) ~= 'number' or
        member:getObjType() ~= xi.objType.PC or
        not member:hasStatusEffect(xi.effect.SIGNET)
    then
        return result
    end

    refreshDragonland(member)

    local percent = 0
    for _, ki in ipairs(MEMORY_KEY_ITEMS) do
        if member:hasKeyItem(ki) then percent = percent + 1 end
    end

    for _, g in ipairs(DRAGONLAND) do
        if g.kind == 'exp' and member:getCharVar(g.var) == 1 then percent = percent + 1 end
    end

    for _, id in ipairs({ DUEL, FLAPPY, SEASONS, HEXPOP }) do -- (no key items: see DUEL)
        if member:getCharVar(RECOLLECTIONS[id].var) == 1 then percent = percent + 1 end
    end

    if percent > 0 then
        result.exp = result.exp + math.floor(result.exp * percent / 100)
    end

    return result
end)

-- GM helper for testing the quests: Jeuno fame comes from the three nations' fame.
local fameCommand = {}

fameCommand.cmdprops =
{
    permission = 1,
    parameters = 'i',
}

fameCommand.onTrigger = function(player, level)
    level = tonumber(level)
    if level == nil or level < 1 or level > 9 then
        player:printToPlayer(string.format('!cbfame <1-9>   (now: Jeuno fame %d)', player:getFameLevel(xi.fameArea.JEUNO)))
        return
    end

    local points = xi.data.fame.rankPoints[level]
    for _, area in ipairs({ xi.fameArea.SANDORIA, xi.fameArea.BASTOK, xi.fameArea.WINDURST }) do
        player:setFame(area, points)
    end

    player:printToPlayer(string.format('San d\'Oria, Bastok and Windurst fame set to level %d. Jeuno fame is now %d.',
        level, player:getFameLevel(xi.fameArea.JEUNO)))
end

xi.module.registerCommand('cbfame', fameCommand)

-- GM helper: count a Recollection as finished without playing it (to test Bluffnix's rewards).
-- !cbfinish [8110-8113] counts that Recollection as finished (paid at the next log in);  !cbfinish [id] reset undoes it
local finishCommand = {}

finishCommand.cmdprops =
{
    permission = 1,
    parameters = 's',
}

finishCommand.onTrigger = function(player, arg)
    local id, mode = DUEL, nil
    for word in tostring(arg or ''):gmatch('%S+') do
        if word == 'reset' then mode = 'reset' elseif tonumber(word) then id = tonumber(word) end
    end

    local r = RECOLLECTIONS[id]
    if not r then
        player:printToPlayer('!cbfinish [8110 Duel, 8111 Flappy Moogle, 8112 Seasons of Vana\'diel, 8113 Hex Pop] [reset]')
        return
    end

    if mode == 'reset' then
        player:setCharVar(r.var .. 'GM', 0)
        player:setCharVar(r.var, 0)
        if r.memory then player:delKeyItem(r.memory) end
        player:printToPlayer(r.game .. ': test finish and reward record cleared (key item removed).')
    else
        player:setCharVar(r.var .. 'GM', 1)
        player:printToPlayer(r.game .. ' counts as finished for this character. Its reward comes at the next log in (or zone).')
    end
end

xi.module.registerCommand('cbfinish', finishCommand)

-- GM helper: re-read the Crystal Boy claims now and show the Dragonland parts this character has finished.
-- !cbdl
local dlCommand = {}

dlCommand.cmdprops =
{
    permission = 1,
    parameters = 's',
}

dlCommand.onTrigger = function(player, arg)
    refreshDragonland(player, true)
    local out = {}
    for _, g in ipairs(DRAGONLAND) do
        table.insert(out, g.name .. (player:getCharVar(g.var) == 1 and ' done' or ' -'))
    end

    player:printToPlayer(table.concat(out, ' | '), xi.msg.channel.SYSTEM_3)
end

xi.module.registerCommand('cbdl', dlCommand)

return m
