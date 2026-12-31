-----------------------------------
-- Hardcore modes (XI: Forever Offline, 2026-11-23): Iron, Steel and Silver
--
-- A character becomes hardcore from the launcher's HARDCORE menu, before it gains its first level. The mode is the
-- character variable [HC]Mode (1 = Iron, 2 = Steel, 3 = Silver) and goes wherever the character goes (co-op, the hub).
--
--   Iron    its own rates (the Iron profile); no auction house, bazaars or player deliveries. Parties with anyone.
--           Trades only for gifts to your squad and free bot linkpearls.
--   Steel   the Steel profile; the same blocks, no Home Point / Survival Guide teleports; when it is knocked out, the
--           job it was on goes back to level 1 (everything completed stays; squad mates keep their levels);
--           only parties with hardcore characters and with bot players (bot players and recruits since 2026-12-10).
--   Silver  the Silver profile; the same as Steel, but when it is knocked out the character is locked for good: it can't
--           log in, it is on the memorial, and the launcher deletes it after 7 days (a GM can restore it in that time).
--
-- "Knocked out" means HP 0, even if it is raised afterwards. A crash or a disconnect is not a death, and neither is
-- the character's own Mijin Gakure (2026-11-26, see "deaths" below).
-- Every 10 levels on a job (10, 20, ... 70), once per job: random cosmetics in the delivery box, 1 for Iron, 2 for Steel, 3 for Silver and Randomized.
-- Milestones, Steel delevels and Silver deaths are announced to the whole world, written to
-- hardcore_out.txt for the launcher (the hub and Stinkshell), and the hub shows other worlds' lines from hardcore_in.txt.
--
-- Where the rules are kept:
--   * the C++ side (src/map/utils/hardcoreutils.h, modules/custom/cpp/hardcore.cpp): kill experience, drops, mob gil,
--     skill-ups, crafting, fishing, blue magic; the auction house, bazaars, trades, the delivery box; party invites
--   * here: the rates the game's scripts read from xi.settings.main (quest gil, tabs, page experience, casket chance,
--     Home Point and Survival Guide teleports), the deaths, the milestones, the announcements
-- The rates of each mode are in hardcore_profiles.lua (written by the launcher from its hardcore profiles). A key a
-- profile leaves out uses the world's own setting.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('hardcore_modes')

xi = xi or {}
xi.hardcore = xi.hardcore or {}
local H = xi.hardcore

H.IRON, H.STEEL, H.SILVER, H.RANDOM = 1, 2, 3, 4
-- (2026-12-14, Era mode step P1) Era = 6 (5 is the rates row of a Randomized permadeath character). Not hardcore: normal
-- deaths and no milestone rewards, but (2026-12-17, the team: "a mode like Iron/Steel/Silver") its own shield (the
-- hourglass) and title (Keeper of the Bygone Age), lost to the character editor or mods like the others. Its rules:
-- level cap 75, no Trust magic, open auction house, no bazaars or delivery box. Direct trades with Era,
-- Era+, Randomized and bot players (hardcore.cpp). Parties with Era, Era+ and bots (hardcoreutils::canGroup).
-- NOT TESTED IN THE GAME YET: only by modules/custom/tests/hardcore/hardcore_era_test.lua.
H.ERA = 6
H.ERA_LABEL = 'Era rules' -- (2026-12-17, the team) a mode like Iron, Steel and Silver: no more "(self-reported)"
H.ERA_LEVEL_CAP = 75
H.NAMES = { [1] = 'Iron', [2] = 'Steel', [3] = 'Silver', [4] = 'Randomized', [6] = 'Era' }
H.GIFTS = { [1] = 1, [2] = 2, [3] = 3, [4] = 3 } -- cosmetics per milestone (Randomized: 3, the user, 2026-11-24)
-- each mode's own title, always worn (the C++ side keeps it on: charutils::setTitle, hardcoreutils::modeTitle). The
-- client's title list has empty slots 1078 - 1115; the launcher writes these names into the game's title file.
H.TITLES = { [1] = 1078, [2] = 1079, [3] = 1080, [4] = 1081, [6] = 1082 }
H.TITLE_FIRST, H.TITLE_LAST = 1078, 1082 -- every mode title, worn or kept
H.TITLE_NAMES =
{
    [1] = 'Forged in Solitude',
    [2] = 'Tempered by Ruin',
    [3] = 'Bearer of a Single Flame',
    [4] = "Altana's Wild Card",
    [6] = 'Keeper of the Bygone Age', -- (2026-12-15) Era
}
H.MILESTONE_STEP = 10
H.MILESTONE_TOP = 70
H.LOCK_DAYS = 7

local VAR_MODE    = '[HC]Mode'
local VAR_START   = '[HC]Start'    -- when it became hardcore (os.time)
local VAR_DEAD    = '[HC]Dead'     -- Silver: when it died (os.time); 0 = alive
local VAR_DEATHS  = '[HC]Deaths'   -- times knocked out (every mode)
local VAR_RESET   = '[HC]Reset'    -- Steel: a job waiting to go back to level 1 (job id + 100)
local VAR_RESETS  = '[HC]Resets'   -- Steel: how many times a job went back to 1
local VAR_GIFTS   = '[HC]GiftsDue' -- cosmetics earned but not sent yet (the delivery box refused)
local VAR_MS      = '[HC]MS'       -- .. job: the highest milestone paid on that job
local VAR_PERMA   = '[HC]Perma'    -- (2026-11-25) Randomized with permadeath: falls like Silver (1); 0 = normal deaths
-- (2026-12-18, the user: Era+ = Era at "2x xp, page xp 2x, gil 2x, crafting and fishing 2x", "suggested is fine" for the
-- rest; "era and era plus can party and trade together") An Era+ character IS an Era character ([HC]Mode 6) with this
-- var at 1, as a Randomized permadeath character is a Randomized one with [HC]Perma: every Era rule holds for it
-- unchanged (level cap, no Trusts, the squad as characters, same party and trade partners), and it reads
-- the rates row [7] instead of [6]. NOT TESTED IN THE GAME YET.
local VAR_PLUS    = '[HC]Plus'
local VAR_SAFE    = '[HC]Safe'     -- .. job: (2026-12-14) 1 = that job reached 75, so a knock-out on it costs nothing
H.SAFE_LEVEL = 75

-- (2026-12-14, Hurami: "for hardcore permadeath characters and for Steel, once they get a job to 75 that job is safe
-- from the permadeath penalty even if they do other content or die; if they switch jobs, that job isn't safe till it
-- hits 75 as well") a job is safe once it has reached 75: knocked out on it, Steel keeps its levels and Silver and
-- Randomized permadeath characters live on. It is marked when it gets there, and a job that is 75 already counts too,
-- so level sync or a capped area (lower level for the moment) never takes the safety away.
H.jobSafe = function(player, job)
    return player:getCharVar(VAR_SAFE .. job) == 1 or (player:getJobLevel(job) or 0) >= H.SAFE_LEVEL
end

local OUT_FILE    = 'modules/custom/lua/hardcore_out.txt'
local IN_FILE     = 'modules/custom/lua/hardcore_in.txt'
local PENDING     = 'modules/custom/lua/hardcore_pending.lua'
local PROFILES    = 'modules/custom/lua/hardcore_profiles.lua'
local WORLD_CFG   = 'modules/custom/lua/hardcore_world.lua'

-----------------------------------
-- the profiles (character rates of each mode)
-----------------------------------
-- The user's profiles (2026-11-23; updated builds 2026-12-04; [5] = Randomized with permadeath). The launcher
-- writes hardcore_profiles.lua from its own copy at every PLAY;
-- these are only used when that file is missing.
local DEFAULT_RATES =
{
    [1] =
    {
        ['map.EXP_RATE'] = 1, ['map.DROP_RATE_MULTIPLIER'] = 1.2, ['map.MOB_GIL_MULTIPLIER'] = 1.2,
        ['map.ALL_MOBS_GIL_BONUS'] = 0, ['map.SKILLUP_CHANCE_MULTIPLIER'] = 1.5, ['map.BLUE_LEARN_MULTIPLIER'] = 1.5,
        ['map.CRAFT_CHANCE_MULTIPLIER'] = 1.5, ['map.CRAFT_HQ_CHANCE_MULTIPLIER'] = 1.5,
        ['map.FISHING_SKILL_MULTIPLIER'] = 1.5, ['main.GIL_RATE'] = 1.2, ['main.TABS_RATE'] = 1,
        ['main.BOOK_EXP_RATE'] = 0.375, ['main.CASKET_DROP_RATE'] = 0.2, ['main.HOMEPOINT_TELEPORT'] = 1,
        ['main.ENABLE_SURVIVAL_GUIDE'] = 1,
    },
    [2] =
    {
        ['map.EXP_RATE'] = 2, ['map.DROP_RATE_MULTIPLIER'] = 2, ['map.MOB_GIL_MULTIPLIER'] = 2,
        ['map.ALL_MOBS_GIL_BONUS'] = 2, ['map.SKILLUP_CHANCE_MULTIPLIER'] = 2, ['map.BLUE_LEARN_MULTIPLIER'] = 2,
        ['map.CRAFT_CHANCE_MULTIPLIER'] = 2, ['map.CRAFT_HQ_CHANCE_MULTIPLIER'] = 2, ['map.FISHING_SKILL_MULTIPLIER'] = 2,
        ['main.GIL_RATE'] = 2, ['main.TABS_RATE'] = 2, ['main.BOOK_EXP_RATE'] = 2, ['main.CASKET_DROP_RATE'] = 0.2,
        ['main.HOMEPOINT_TELEPORT'] = 0, ['main.ENABLE_SURVIVAL_GUIDE'] = 0,
    },
    [3] =
    {
        ['map.EXP_RATE'] = 3, ['map.DROP_RATE_MULTIPLIER'] = 3, ['map.MOB_GIL_MULTIPLIER'] = 3,
        ['map.ALL_MOBS_GIL_BONUS'] = 3, ['map.SKILLUP_CHANCE_MULTIPLIER'] = 3, ['map.BLUE_LEARN_MULTIPLIER'] = 3,
        ['map.CRAFT_CHANCE_MULTIPLIER'] = 3, ['map.CRAFT_HQ_CHANCE_MULTIPLIER'] = 3, ['map.FISHING_SKILL_MULTIPLIER'] = 3,
        ['main.GIL_RATE'] = 3, ['main.TABS_RATE'] = 3, ['main.BOOK_EXP_RATE'] = 3, ['main.CASKET_DROP_RATE'] = 0.35,
        ['main.HOMEPOINT_TELEPORT'] = 0, ['main.ENABLE_SURVIVAL_GUIDE'] = 0,
    },
    [4] = -- Randomized (not hardcore): the user's "random mode" profile
    {
        ['map.EXP_RATE'] = 2.5, ['map.DROP_RATE_MULTIPLIER'] = 3, ['map.MOB_GIL_MULTIPLIER'] = 3,
        ['map.ALL_MOBS_GIL_BONUS'] = 2, ['map.SKILLUP_CHANCE_MULTIPLIER'] = 2.2, ['map.BLUE_LEARN_MULTIPLIER'] = 3,
        ['map.CRAFT_CHANCE_MULTIPLIER'] = 2.2, ['map.CRAFT_HQ_CHANCE_MULTIPLIER'] = 5,
        ['map.FISHING_SKILL_MULTIPLIER'] = 2, ['main.GIL_RATE'] = 3, ['main.TABS_RATE'] = 3, ['main.BOOK_EXP_RATE'] = 2,
        ['main.CASKET_DROP_RATE'] = 0.28, ['main.HOMEPOINT_TELEPORT'] = 1, ['main.ENABLE_SURVIVAL_GUIDE'] = 1,
    },
    [5] = -- a Randomized character made with permadeath ("random mode permadeath")
    {
        ['map.EXP_RATE'] = 3, ['map.DROP_RATE_MULTIPLIER'] = 3.5, ['map.MOB_GIL_MULTIPLIER'] = 4,
        ['map.ALL_MOBS_GIL_BONUS'] = 2, ['map.SKILLUP_CHANCE_MULTIPLIER'] = 3, ['map.BLUE_LEARN_MULTIPLIER'] = 3,
        ['map.CRAFT_CHANCE_MULTIPLIER'] = 3, ['map.CRAFT_HQ_CHANCE_MULTIPLIER'] = 5, ['map.FISHING_SKILL_MULTIPLIER'] = 3,
        ['main.GIL_RATE'] = 4, ['main.TABS_RATE'] = 3, ['main.BOOK_EXP_RATE'] = 2, ['main.CASKET_DROP_RATE'] = 0.35,
        ['main.HOMEPOINT_TELEPORT'] = 1, ['main.ENABLE_SURVIVAL_GUIDE'] = 1,
    },
    [6] = -- Era: every rate 1x; (2026-12-19, the user) no Home Point or Survival Guide teleports, also in an Era+ session
    {
        ['map.EXP_RATE'] = 1, ['map.DROP_RATE_MULTIPLIER'] = 1, ['map.MOB_GIL_MULTIPLIER'] = 1,
        ['map.ALL_MOBS_GIL_BONUS'] = 0, ['map.SKILLUP_CHANCE_MULTIPLIER'] = 1, ['map.BLUE_LEARN_MULTIPLIER'] = 1,
        ['map.CRAFT_CHANCE_MULTIPLIER'] = 1, ['map.CRAFT_HQ_CHANCE_MULTIPLIER'] = 1,
        ['map.FISHING_SKILL_MULTIPLIER'] = 1, ['main.GIL_RATE'] = 1, ['main.TABS_RATE'] = 1,
        ['main.EXP_RATE'] = 1, -- (2026-12-18) quest and mission experience too, so an Era character keeps 1x in an Era+ session
        ['main.HOMEPOINT_TELEPORT'] = 0, ['main.ENABLE_SURVIVAL_GUIDE'] = 0,
    },
    [7] = -- (2026-12-18) Era+ (an Era character with [HC]Plus): 2x for what you earn by doing; drops, HQ chance 1x
    {
        ['map.EXP_RATE'] = 2, ['map.DROP_RATE_MULTIPLIER'] = 1, ['map.MOB_GIL_MULTIPLIER'] = 2,
        ['map.ALL_MOBS_GIL_BONUS'] = 0, ['map.SKILLUP_CHANCE_MULTIPLIER'] = 2, ['map.BLUE_LEARN_MULTIPLIER'] = 2,
        ['map.CRAFT_CHANCE_MULTIPLIER'] = 2, ['map.CRAFT_HQ_CHANCE_MULTIPLIER'] = 1,
        ['map.FISHING_SKILL_MULTIPLIER'] = 2, ['main.GIL_RATE'] = 2, ['main.TABS_RATE'] = 2,
        ['main.BOOK_EXP_RATE'] = 2, ['main.DIG_SKILL_RATE'] = 2, ['main.EXP_RATE'] = 2,
        -- (2026-12-19, the user: "lets add fast travel to our new era + mode") Home Point and Survival Guide teleports on
        ['main.HOMEPOINT_TELEPORT'] = 1, ['main.ENABLE_SURVIVAL_GUIDE'] = 1,
    },
}
H.ERA_PLUS_ROW = 7

-- these always hold, whatever a profile file says (the user's rules, not rates)
local FIXED =
{
    [2] = { ['main.HOMEPOINT_TELEPORT'] = 0, ['main.ENABLE_SURVIVAL_GUIDE'] = 0 },
    [3] = { ['main.HOMEPOINT_TELEPORT'] = 0, ['main.ENABLE_SURVIVAL_GUIDE'] = 0 },
    [6] = DEFAULT_RATES[6], -- Era is 1x, whatever the profile file says
    [7] = DEFAULT_RATES[7], -- and Era+ its own numbers
}

local function readLuaFile(path)
    local chunk = loadfile(path)
    if not chunk then
        return nil
    end

    local ok, value = pcall(chunk)
    if ok and type(value) == 'table' then
        return value
    end

    return nil
end

local function loadRates()
    local rates = {}
    local file = readLuaFile(PROFILES) or {}
    for mode = 1, 7 do
        local row = {}
        for key, value in pairs(DEFAULT_RATES[mode]) do
            row[key] = value
        end

        if type(file[mode]) == 'table' then
            for key, value in pairs(file[mode]) do
                if type(key) == 'string' and tonumber(value) ~= nil then
                    row[key] = tonumber(value)
                end
            end
        end

        for key, value in pairs(FIXED[mode] or {}) do
            row[key] = value
        end

        -- (2026-12-14, Hurami: "the crystal rates should reflect those rates", Discord Mike: few crystals on Iron) a mode's
        -- elemental crystal rate is its item drop rate (Iron 1.2, Steel 2, Silver 3, Randomized 3, permadeath 3.5), so a
        -- hardcore or Randomized character no longer gets the session's 1x crystals (hardcoreutils::rate reads this row)
        if tonumber(row['map.DROP_RATE_MULTIPLIER']) ~= nil then
            row['map.CRYSTAL_DROP_RATE'] = tonumber(row['map.DROP_RATE_MULTIPLIER'])
        end

        rates[mode] = row
    end

    return rates
end

H.rates = loadRates() -- read by the C++ side too (hardcoreutils::rate)

-- (2026-11-30, Discord Altair: a normal character's mates "did not know Sneak" after the world was started with a Hardcore
-- character) "Spells from scrolls" is a rule of the mode, kept per character: the profile's spell_scrolls (true / false)
-- for modes 1-4, read from hardcore_profiles.lua (the launcher writes it from hardcore_profiles.json). nil = the file has
-- none (an older launcher): squad.lua's squadScrollsOn then uses the world's switch as before.
H.scrollRules = {}
do
    local file = readLuaFile(PROFILES) or {}
    for mode = 1, 4 do
        local row = type(file[mode]) == 'table' and file[mode] or {}
        if type(row.spell_scrolls) == 'boolean' then
            H.scrollRules[mode] = row.spell_scrolls
        end
    end
end

H.squadScrolls = function(mode)
    return H.scrollRules[mode]
end
-- (2026-11-25, the user) Only Steel and Silver carry their own rates everywhere. Iron and Randomized characters play at
-- the rates of whatever world they're in (their own world's rules at home, the host's rules when visiting): with no
-- row here, hardcoreutils::rate, H.withRates, H.noFastTravel and the squad's exp all fall back to the world's settings.
-- (2026-12-04, Hurami: hardcore and randomized characters "should be unable to change rates, they're locked in") every
-- mode now carries its own profile everywhere, at home and visiting; [5] is the row of a Randomized permadeath character.
H.OWN_RATES = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [6] = true, [7] = true }
for mode in pairs(H.rates) do
    if not H.OWN_RATES[mode] then
        H.rates[mode] = nil
    end
end

local world = readLuaFile(WORLD_CFG) or {}
H.hardcoreOnly = world.hardcore_only == true -- this world only lets hardcore visitors in
-- (2026-12-17, the user: a switch for each kind of character) which kinds of characters may visit this world:
-- [0] regular, [1] Iron, [2] Steel, [3] Silver, [4] Randomized, [6] Era. With no table (an older launcher), only
-- hardcore_only counts: it turns away regular characters.
H.visitors = type(world.visitors) == 'table' and world.visitors or nil

H.visitorAllowed = function(mode)
    if H.visitors then
        return H.visitors[mode] == true
    end

    return not (mode == 0 and H.hardcoreOnly)
end

H.visitorKinds = function()
    local names = {}
    for _, mode in ipairs({ 0, 1, 2, 3, 4, H.ERA }) do
        if H.visitorAllowed(mode) then
            table.insert(names, mode == 0 and 'regular' or H.NAMES[mode])
        end
    end

    return table.concat(names, ', ')
end

H.isHub = world.hub == true                   -- the hub shows other worlds' lines (hardcore_in.txt)
H.visitorRates = world.visitor_rates == true -- (2026-11-25) The Hub: visitors play at the rates they bring from home
H.shareOnline = world.share ~= false          -- write lines for the launcher to send online (hub, Stinkshell)
H.worldName = type(world.world) == 'string' and world.world or ''
-- (2026-12-11, Hurami: "you should only be able to play hardcore characters when you press that card") the mode this
-- session was started for from a character's card in the launcher: 0 = plain PLAY, 1-4 = that mode's session, nil = an
-- older launcher that does not say (nothing is checked then). See the log-in check in onGameIn.
H.session = type(world.session) == 'number' and world.session or nil

-----------------------------------
-- small helpers
-----------------------------------
local function tell(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function isBot(player)
    if player:getCharVar('[Bot]Started') ~= 0 then
        return true
    end

    return BotIsBot ~= nil and BotIsBot(player:getID()) and true or false
end

local function clean(text)
    return (tostring(text or ''):gsub('[|\r\n]', ' '))
end

H.mode = function(player)
    if player == nil or player:getObjType() ~= xi.objType.PC then
        return 0
    end

    local mode = player:getCharVar(VAR_MODE)
    if (mode >= 1 and mode <= 4) or mode == H.ERA then
        return mode
    end

    return 0
end

H.modeName = function(mode)
    return H.NAMES[mode] or 'normal'
end


local JOB_NAMES = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG',
                    'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }

local function jobName(job)
    return JOB_NAMES[job] or ('job ' .. tostring(job))
end

H.survivalText = function(seconds)
    seconds = math.max(0, math.floor(tonumber(seconds) or 0))
    local days = math.floor(seconds / 86400)
    local hours = math.floor(seconds % 86400 / 3600)
    local minutes = math.floor(seconds % 3600 / 60)
    if days > 0 then
        return string.format('%dd %dh', days, hours)
    elseif hours > 0 then
        return string.format('%dh %02dm', hours, minutes)
    end

    return string.format('%dm', minutes)
end

-- seconds this character has been hardcore, counted in play time when the server knows it
local function survived(player)
    local start = player:getCharVar(VAR_START)
    if start > 0 then
        return os.time() - start
    end

    return 0
end

-----------------------------------
-- the rates the scripts read from xi.settings.main: swapped in while a hardcore player's own call runs
-----------------------------------
-- (2026-11-25, the user) On The Hub (hardcore_world.lua visitor_rates, only The Hub turns it on) a visitor plays at the rates of its home world. The visiting launcher sends them as
-- char vars "[HR]<key>" = rate x 1000 + 1 (0 = not sent). Only these keys travel: nothing about combat or the world.
-- The C++ side reads the same vars (src/map/utils/hardcoreutils.h rate); keep the two lists in step with the launcher's
-- launcher_passport.HUB_RATE_KEYS.
H.HUB_PREFIX = '[HR]'
H.HUB_KEYS =
{
    'map.EXP_RATE', 'map.DROP_RATE_MULTIPLIER', 'map.MOB_GIL_MULTIPLIER', 'map.ALL_MOBS_GIL_BONUS',
    'map.SKILLUP_CHANCE_MULTIPLIER', 'map.BLUE_LEARN_MULTIPLIER', 'map.CRAFT_CHANCE_MULTIPLIER',
    'map.CRAFT_HQ_CHANCE_MULTIPLIER', 'map.FISHING_SKILL_MULTIPLIER',
    'main.GIL_RATE', 'main.TABS_RATE', 'main.BOOK_EXP_RATE', 'main.CASKET_DROP_RATE', 'main.DIG_SKILL_RATE',
    'main.TM_CARD_DROP_RATE', 'main.TM_CASKET_CARD_RATE', 'main.TM_GIL_RATE', 'main.TM_PRICE_RATE',
    'main.HELM_SKILL_RATE', 'main.HELM_CLUSTER_RATE', -- (2026-12-23) gathering skills: custom/late/helm_skills.lua asks rateFor
}

-- the profile row of this character (a Randomized permadeath character has its own: [5]), or nil
H.rowOf = function(player)
    local mode = H.mode(player)
    if mode <= 0 then
        return nil
    end

    if mode == 4 and H.rates[5] ~= nil and player ~= nil and player:getCharVar(VAR_PERMA) == 1 then
        return H.rates[5]
    end

    if mode == H.ERA and H.rates[H.ERA_PLUS_ROW] ~= nil and player ~= nil and player:getCharVar(VAR_PLUS) == 1 then
        return H.rates[H.ERA_PLUS_ROW]
    end

    return H.rates[mode]
end

-- This character's own value for a rate key, or nil when the world's own setting applies. First match wins:
-- Steel / Silver's profile, then (on the hub) the rates the visitor brought from home.
H.rateFor = function(player, key)
    local row = H.rowOf(player)
    if row ~= nil and row[key] ~= nil then
        return row[key]
    end

    if H.visitorRates and player ~= nil and player:getObjType() == xi.objType.PC then
        local stored = player:getCharVar(H.HUB_PREFIX .. key)
        if stored > 0 then
            return (stored - 1) / 1000
        end
    end

    return nil
end

H.withRates = function(player, fn, ...)
    if xi.settings == nil or xi.settings.main == nil then
        return fn(...)
    end

    local keys = {}
    for key in pairs(H.rowOf(player) or {}) do
        keys[key] = true
    end

    if H.visitorRates then
        for _, key in ipairs(H.HUB_KEYS) do
            keys[key] = true
        end
    end

    local saved = {}
    for key in pairs(keys) do
        local name = key:match('^main%.([%w_]+)$')
        local value = name and H.rateFor(player, key) or nil
        if value ~= nil then
            saved[name] = xi.settings.main[name]
            xi.settings.main[name] = value
        end
    end

    if next(saved) == nil then
        return fn(...)
    end

    local results = { pcall(fn, ...) }
    for name, value in pairs(saved) do
        xi.settings.main[name] = value
    end

    if not results[1] then
        error(results[2], 0)
    end

    return unpack(results, 2, table.maxn(results))
end

-- no Home Point / Survival Guide teleports for this character? (used by fpxport.lua too)
H.noFastTravel = function(player)
    local row = H.rowOf(player)
    return row ~= nil and row['main.HOMEPOINT_TELEPORT'] == 0
end

local function wrap(path)
    m:addOverride(path, function(player, ...)
        if H.mode(player) == 0 then
            return super(player, ...)
        end

        return H.withRates(player, super, player, ...)
    end)
end

wrap('npcUtil.giveReward')
wrap('npcUtil.completeQuest')
wrap('npcUtil.completeMission')
wrap('xi.regime.checkRegime')
wrap('xi.caskets.spawnCasket')
wrap('xi.homepoint.onTrigger')
wrap('xi.homepoint.onEventUpdate')
wrap('xi.homepoint.onEventFinish')
wrap('xi.survivalGuide.onTrigger')
wrap('xi.survivalGuide.onEventUpdate')
wrap('xi.survivalGuide.onEventFinish')

-----------------------------------
-- Era: no Trust magic. Squad mates are not called through this check (squad.lua), so it stops only the Trust spells.
-----------------------------------
m:addOverride('xi.trust.canCast', function(caster, spell, notAllowedTrustIds)
    if H.mode(caster) == H.ERA then
        return xi.msg.basic.TRUST_NO_CAST_TRUST
    end

    return super(caster, spell, notAllowedTrustIds)
end)

-----------------------------------
-- announcements: the whole world now; the launcher sends hardcore_out.txt lines on to the hub and Stinkshell
-----------------------------------
local function writeOut(kind, player, mode, job, level, extra)
    if not H.shareOnline then
        return
    end

    local handle = io.open(OUT_FILE, 'a')
    if handle then
        handle:write(string.format('%d|%s|%s|%s|%s|%d|%s|%s\n', os.time(), kind, clean(player:getName()), H.modeName(mode),
                                   jobName(job), tonumber(level) or 0, clean(extra), clean(H.worldName)))
        handle:close()
    end
end

local function announce(player, text)
    local decorated = string.format('\129\154 %s \129\154', text)
    local ok = pcall(function()
        player:printToArea(decorated, xi.msg.channel.SYSTEM_3, xi.msg.area.SYSTEM, '', false)
    end)
    if not ok then
        tell(player, decorated)
    end
end

-----------------------------------
-- becoming hardcore (the launcher's pending list) and the login checks
-----------------------------------
local function eligible(player)
    for job = 1, #JOB_NAMES do
        local ok, level = pcall(function()
            return player:getJobLevel(job)
        end)
        if ok and (tonumber(level) or 0) > 1 then
            return false
        end
    end

    return true
end

local function pendingFor(player)
    local list = readLuaFile(PENDING)
    if type(list) ~= 'table' then
        return 0
    end

    local name = string.lower(player:getName())
    for _, entry in ipairs(list) do
        if type(entry) == 'table' and type(entry.name) == 'string' and string.lower(entry.name) == name then
            local mode = tonumber(entry.mode) or 0
            if (mode >= 1 and mode <= 4) or mode == H.ERA then
                return mode, entry
            end
        end
    end

    return 0
end

-- (2026-12-18) an Era+ character: an Era character with [HC]Plus
H.eraPlus = function(player)
    return player ~= nil and H.mode(player) == H.ERA and player:getCharVar(VAR_PLUS) == 1
end

-- (2026-11-25, the user) a character that falls for good: Silver, and a Randomized character made with permadeath
H.permadeath = function(player)
    local mode = H.mode(player)
    return mode == H.SILVER or (mode == H.RANDOM and player:getCharVar(VAR_PERMA) == 1)
end

local function becomeHardcore(player, mode, entry)
    entry = type(entry) == 'table' and entry or {}
    local perma = mode == H.RANDOM and (entry.perma == true or entry.perma == 1)
    local plus  = mode == H.ERA and (entry.plus == true or entry.plus == 1)   -- (2026-12-18) Era+
    player:setCharVar(VAR_MODE, mode)
    player:setCharVar(VAR_PERMA, perma and 1 or 0)
    player:setCharVar(VAR_PLUS, plus and 1 or 0)
    -- the launcher asks "randomize the squad too?" when it makes a Randomized character ([HC]RSquad, !squad random)
    if mode == H.RANDOM and (entry.rsquad == true or entry.rsquad == 1) then
        player:setCharVar('[HC]RSquad', 1)
    end
    player:setCharVar(VAR_START, os.time())
    player:setCharVar(VAR_DEAD, 0)
    player:setCharVar(VAR_DEATHS, 0)
    player:setCharVar(VAR_RESET, 0)
    player:setCharVar(VAR_RESETS, 0)
    for job = 1, #JOB_NAMES do
        player:setCharVar(VAR_MS .. job, 0)
    end

    local rules =
    {
        [1] = 'No auction house, bazaars or player deliveries.',
        [2] = 'No auction house, bazaars, player deliveries or teleports. When you are knocked out, the job you are on goes back to level 1.',
        [3] = 'No auction house, bazaars, player deliveries or teleports. When you are knocked out, this character is gone. For good.',
        [4] = 'Fate picks your looks and your jobs; every drop, chest and casket is a surprise. Your squad can still learn any job. Your auction house is your own: its stock changes every 6 hours and its prices swing up to 20% more.',
    }
    if mode == H.ERA then
        -- (2026-12-18, the user: the auction house "should be open on both era and era plus")
        tell(player, string.format('You are now an %s character. %s: level cap %d, %s, no Trusts, no bazaars or delivery box. The auction house is open.',
            plus and 'Era+' or 'Era', H.ERA_LABEL, H.ERA_LEVEL_CAP, plus and '2x experience, gil and skills, 1x drops' or '1x rates'))
        tell(player, 'Party with Era, Era+ and bot players only. Trade with Era, Era+, Randomized and bot players.')
        announce(player, string.format('%s has begun an %s journey (%s).', player:getName(), plus and 'Era+' or 'Era', H.ERA_LABEL))
    elseif mode == H.RANDOM then
        tell(player, 'You are now a Randomized character. ' .. rules[mode])
        if perma then
            tell(player, 'Permadeath: when you are knocked out, this character is gone. For good.')
        end
        if player:getCharVar('[HC]RSquad') == 1 then
            tell(player, 'Your squad is randomized too: each mate rolls its own looks and jobs (!squad random off to stop).')
        end
        announce(player, string.format('%s has begun a Randomized journey%s.', player:getName(), perma and ' with permadeath' or ''))
    else
        tell(player, string.format('You are now a %s hardcore character. %s', H.modeName(mode), rules[mode]))
        tell(player, 'Trades are limited to receiving a free linkpearl from a bot and giving items to your own squad mates.')
        announce(player, string.format('%s has begun a %s hardcore journey.', player:getName(), H.modeName(mode)))
    end
    if mode ~= H.RANDOM then                     -- (a Randomized start is told once its job is rolled)
        writeOut('start', player, mode, player:getMainJob(), 1, '')
    end
    pcall(H.wearTitle, player, mode)
    -- (2026-11-24, the user: a new Randomized character showed the new-player "?" instead of its shield) the "?" would
    -- cover the mode's mark, and the status sent at log in still had no mode: take the "?" off for good and send the
    -- character's status again now, so the shield shows at once (not only after the next zone)
    pcall(function()
        player:setNewPlayer(false)
    end)
    pcall(function()
        -- (2026-12-01) recalculateStats sends the status packet every time; setCostume(getCostume()) sent nothing (it
        -- only sends when the costume really changes), so the shield used to show only after the next zone
        player:recalculateStats()
    end)
    if H.TITLES[mode] ~= nil and H.TITLE_NAMES[mode] ~= nil then
        tell(player, string.format('Your title is now "%s". It stays on as long as you play this mode.', H.TITLE_NAMES[mode]))
    end

    print(string.format('[hardcore] %s is now %s', player:getName(), H.modeName(mode)))
end

local online = {} -- [char id] = mode, the hardcore players seen this session
local seen = {}   -- [char id] = true, every real player seen this session (to show the hub's lines)

local function lockedOut(player)
    local dead = player:getCharVar(VAR_DEAD)
    if not H.permadeath(player) or dead == 0 then
        return false
    end

    local left = math.max(0, H.LOCK_DAYS * 86400 - (os.time() - dead))
    tell(player, string.format('%s fell as a %s character and rests on the memorial. %s', player:getName(),
         H.mode(player) == H.RANDOM and 'Randomized (permadeath)' or 'Silver hardcore',
         left > 0 and string.format('The character is deleted in %s.', H.survivalText(left)) or 'The character is being deleted.'))
    player:timer(6000, function(entity)
        entity:leaveGame()
    end)
    return true
end

local function sendGifts(player, count, sender)
    local pool = H.cosmeticPool()
    if #pool == 0 or count <= 0 then
        return 0
    end

    local fresh = {}
    for _, itemId in ipairs(pool) do
        if not player:hasItem(itemId) then
            fresh[#fresh + 1] = itemId
        end
    end

    local sent, names = 0, {}
    for _ = 1, count do
        local from = #fresh > 0 and fresh or pool
        local index = math.random(#from)
        local itemId = from[index]
        local code = tonumber(SendItemToDeliveryBox(player:getName(), itemId, 1, sender or (H.mode(player) == H.RANDOM and 'Fate' or 'Hardcore')))
        if code ~= nil and code >= 2 then
            break
        end

        sent = sent + 1
        if from == fresh then
            table.remove(fresh, index)
        end
    end

    return sent
end

local function payDueGifts(player)
    local due = player:getCharVar(VAR_GIFTS)
    if due > 0 then
        local sent = sendGifts(player, due)
        player:setCharVar(VAR_GIFTS, due - sent)
        if sent > 0 then
            tell(player, string.format('%d mode reward%s waiting in your delivery box.', sent, sent == 1 and ' is' or 's are'))
        end
    end
end

local function applyReset(player)
    local waiting = player:getCharVar(VAR_RESET)
    if waiting < 100 or player:isDead() then
        return false
    end

    local job = waiting - 100
    if player:getMainJob() ~= job then
        -- (changed job at a Moogle before getting up: that job goes back to 1 the next time it is the main job)
        return false
    end

    if type(HardcoreResetJob) == 'function' and HardcoreResetJob(player:getID()) then
        player:setCharVar(VAR_RESET, 0)
        player:setCharVar(VAR_RESETS, player:getCharVar(VAR_RESETS) + 1)
        tell(player, string.format('Steel: your %s is back to level 1. Everything you completed stays with you.', jobName(job)))
        return true
    end

    print('[hardcore] HardcoreResetJob is missing: rebuild the map server (modules/custom/cpp/hardcore.cpp)')
    return false
end

local function watchReset(player, tries)
    player:timer(2000, function(entity)
        if entity:getCharVar(VAR_RESET) < 100 then
            return
        end

        if not applyReset(entity) and tries < 900 then
            watchReset(entity, tries + 1)
        end
    end)
end

-- the mode's title goes on (and comes off a character that stepped down to a regular one)
H.wearTitle = function(player, mode)
    local want = H.TITLES[mode]
    local now  = player:getTitle()
    if want ~= nil then
        if now ~= want then
            player:setTitle(want)
        end
    elseif now >= H.TITLE_FIRST and now <= H.TITLE_LAST then
        player:setTitle(0)
    end
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    -- (2026-11-30, Billy: new Randomized characters stayed WAR1 "Waiting for first login") a log-in step of another module
    -- that fails would stop this one too, and the character would never become hardcore or Randomized. Theirs is logged;
    -- the mode is still taken on.
    local ok, result = pcall(super, player, firstLogin, zoning)
    if not ok then
        print(string.format('[hardcore] a log-in step before the hardcore one failed for %s: %s', tostring(player:getName()), tostring(result)))
        result = nil
    end

    if isBot(player) then
        return result
    end

    seen[player:getID()] = true
    local mode = H.mode(player)
    -- (2026-12-05, Hurami: "if the editor is used on a hardcore character they just lose their icon") NaturalGhast's
    -- character editor marks a hardcore character it changed with [HC]Edited (the launcher also finds the editor's
    -- backups at PLAY). Iron, Steel and Silver then become a regular character: shield and title off, regular rules.
    -- The launcher's next PLAY moves its own XITrove items into the account's trove. A fallen Silver stays fallen;
    -- Randomized is not a hardcore mode and is left alone. (2026-12-15) An edited Era character becomes a regular one too:
    -- an edited character can't claim the era's rules. Not tested in the game.
    if ((mode >= 1 and mode <= 3) or mode == H.ERA) and player:getCharVar('[HC]Edited') > 0
        and not (mode == 3 and player:getCharVar(VAR_DEAD) > 0) then
        player:setCharVar(VAR_MODE, 0)
        player:setCharVar(VAR_RESET, 0)
        print(string.format('[hardcore] %s was changed with the character editor: no longer %s', player:getName(), H.modeName(mode)))
        if mode == H.ERA then
            tell(player, string.format('This character was changed with the character editor, so it no longer plays by %s.', H.ERA_LABEL))
        else
            tell(player, 'This character was changed with the character editor, so it is a regular character now (no hardcore shield).')
        end
        mode = 0
    end
    -- a world that takes only some kinds of visitors (2026-12-17: one switch for each kind). Checked before the mods
    -- stamp below, so a refused visitor never loses its shield in a world it was sent home from.
    if not H.visitorAllowed(mode) and xi.coop and xi.coop.isGuest and xi.coop.isGuest(player) then
        local kinds = H.visitorKinds()
        tell(player, kinds ~= '' and string.format('This world only takes these visitors: %s characters. Taking you home...', kinds)
            or 'This world takes no visitors right now. Taking you home...')
        print(string.format('[hardcore] %s (mode %d) is not a kind of visitor this world takes', player:getName(), mode))
        player:timer(8000, function(entity)
            entity:leaveGame()
        end)
        return result
    end

    -- (2026-12-14, Hurami: "hardcore and randomized can participate in mods but they lose their special icon") a mode
    -- character that logs in while a launcher mod is on (the launcher writes modules/custom/lua/mods_state.lua at PLAY,
    -- launcher_mods.py) keeps its mode, rates and rules, but loses its shield for good ([HC]Modded, hardcoreutils::modeMarks)
    if mode > 0 and player:getCharVar('[HC]Modded') == 0 then
        local okM, mods = pcall(require, 'modules/custom/lua/mods_state')
        if okM and type(mods) == 'table' and mods.active then
            player:setCharVar('[HC]Modded', os.time())
            print(string.format('[hardcore] %s played with mods on (%s): shield off for good', player:getName(), tostring(mods.names or '')))
            tell(player, string.format('Mods are on (%s), so this character keeps its %s rules but no longer shows its shield.',
                tostring(mods.names or 'a mod'), H.modeName(mode)))
            pcall(function()
                player:recalculateStats()
            end)
        end
    end
    if mode == 0 and not zoning then
        local wanted, entry = pendingFor(player)
        if wanted > 0 then
            if eligible(player) then
                becomeHardcore(player, wanted, entry)
                mode = wanted
            else
                print(string.format('[hardcore] %s is on the pending list but has a job above level 1: not made %s', player:getName(), tostring(wanted)))
                tell(player, 'This character has already gained a level, so it cannot become hardcore. Start a new character from the HARDCORE menu.')
            end
        end
    end

    -- (2026-12-11, Hurami) a hardcore or Randomized character plays only in a session started from its own card (so
    -- its mode's world rules are always the ones in force), and such a session takes only characters of that mode.
    -- Not on the hub, and not for a visitor in a friend's world: there the character's own rates travel with it.
    if not zoning and H.session ~= nil and not H.isHub and mode ~= H.session and
        not (xi.coop and xi.coop.isGuest and xi.coop.isGuest(player)) then
        if mode ~= 0 then
            tell(player, string.format('%s is %s %s character: start it from its card in the launcher (press STOP, then its card and PLAY). Taking you out...',
                player:getName(), mode == 1 and 'an' or 'a', H.modeName(mode)))
        else
            tell(player, string.format('This session was started for %s characters only. For this character press STOP, then PLAY. Taking you out...',
                H.modeName(H.session)))
        end

        print(string.format('[hardcore] %s (mode %d) is not let into a session of mode %d', player:getName(), mode, H.session))
        player:timer(8000, function(entity)
            entity:leaveGame()
        end)
        return result
    end

    pcall(H.wearTitle, player, mode)

    -- (2026-11-24) a mode character never keeps the new-player "?": the game shows your own "?" from your saved
    -- settings, not from the status, so it covered the shield on characters that became hardcore or Randomized
    -- before this fix (Nyurami, Kandra). Turned off for good at log in; it shows from the next zone or log in.
    if mode ~= 0 then
        pcall(function()
            if player:getNewPlayer() then
                player:setNewPlayer(false)
            end
        end)
    end

    if mode == 0 then
        return result
    end

    online[player:getID()] = mode

    if lockedOut(player) then
        return result
    end

    if mode == H.RANDOM then
        -- (2026-11-29, the user: a new Randomized character with "random squad" chosen had no new mates; "when you load
        -- in first to the game it will generate those") the first log in with the random squad on fills every free
        -- slot with a new mate, once, each on a different job, and lists them
        if not zoning and H.randomSquadOn(player) and player:getCharVar('[HC]RSFilled') == 0 then
            player:timer(3000, function(entity)
                if H.randomSquadSwitch then
                    pcall(H.randomSquadSwitch, entity, true)
                end
            end)
        elseif not zoning and H.randomSquadOn(player) and player:getCharVar('[HC]RSFilled') < 3 then
            -- (2026-12-14, Hurami: "when you log into a randomized character, if it doesn't have all squad mates it will
            -- spawn them in, one time") a character filled before (or made before the random squad filled itself) gets
            -- its empty random-squad slots filled once more, at its next log in. Filled marks 3 afterwards: a mate let go
            -- later is not made again. (Same day, Hurami: "fill all 18 slots": every slot, not only the first 9.)
            player:timer(3000, function(entity)
                local ok, made = pcall(H.fillRandomSquad, entity)
                if ok and made > 0 and H.randomSquadSwitch then
                    tell(entity, string.format('Fate gathered %d new squad mate%s to fill your squad (once). Call them to meet them.', made, made == 1 and '' or 's'))
                    pcall(H.randomSquadSwitch, entity, true) -- (lists every mate's jobs and readies the new ones)
                end
            end)
        end

        pcall(H.watchFate, player)              -- Fated monsters (round 4)
        player:timer(1500, function(entity)
            pcall(H.randomLogin, entity)
        end)
        if not zoning then
            -- (2026-12-17) the fifth job of a permadeath character whose four jobs were all 75 already: it has no
            -- level up left to bring it, so it is looked at when it logs in
            player:timer(4000, function(entity)
                pcall(H.randomFifth, entity)
            end)
        end
        if not zoning then
            -- (2026-12-03) the mates' rolled looks into their rows (once per mate: afterwards nothing is written)
            player:timer(2000, function(entity)
                pcall(H.randomSquadKeepLooks, entity)
            end)
        end
        -- (2026-12-18, Discord Decimus) the new job a mate's level has earned (18, 33, 65) and has not been given: a New
        -- squadmate never passed the call that looked for it (H.randomSquadCatchUp, H.fateOnRecruitCalls). At log in
        -- and at every change of area.
        pcall(H.fateOnRecruitCalls)
        player:timer(6000, function(entity)
            pcall(H.randomSquadCatchUp, entity)
        end)

        if not zoning then
            player:timer(5000, function(entity)
                payDueGifts(entity)             -- milestone cosmetics that did not fit in the delivery box
            end)
        end

        player:timer(4000, function(entity)
            pcall(H.tellIcons, entity)
        end)
        return result
    end

    if mode == H.ERA then
        -- the era's level cap, in every world: a limit break above it (a world with a higher MAX_LEVEL) is taken back
        -- at the next log in or area change. Not closed: a whole level gained before that (see the pull request).
        if player:getLevelCap() > H.ERA_LEVEL_CAP then
            player:setLevelCap(H.ERA_LEVEL_CAP)
        end

        if not zoning then
            tell(player, string.format('%s for %s. Deaths: %d.', H.eraPlus(player) and 'Era+' or 'Era', H.survivalText(survived(player)), player:getCharVar(VAR_DEATHS)))
        end

        player:timer(4000, function(entity)
            pcall(H.tellIcons, entity)
        end)

        return result
    end

    if not zoning then
        tell(player, string.format('%s hardcore. Deaths: %d. Hardcore for %s.', H.modeName(mode), player:getCharVar(VAR_DEATHS), H.survivalText(survived(player))))
        player:timer(5000, function(entity)
            payDueGifts(entity)
        end)
    end

    if player:getCharVar(VAR_RESET) >= 100 then
        watchReset(player, 0)
    end

    player:timer(4000, function(entity)
        pcall(H.tellIcons, entity)
    end)

    return result
end)

-----------------------------------
-- Randomized (mode 4, not hardcore): random looks, random jobs, random drops
--   * the first login: a random race (one of the 8 models), face and size (the Ancestry Moogle's own change, which
--     moves you to the area again so the model loads) and one random job of the 18 era jobs
--   * another random job when the highest of its jobs reaches 18, 33 and 65 ([HC]Grants counts them)
--   * (2026-12-17) with permadeath: a fifth job once all four have reached 75 ([HC]Grants goes to 4)
--   * only the rolled jobs can be played ([HC]Jobs, a bit per job). A job unlock quest done by a Randomized character
--     does not unlock it for the character: it goes to [HC]SquadJobs, for the squad mates (squad.lua asks
--     xi.hardcore.squadJob). The six starting jobs are always open to the squad, as for everyone.
--   * every drop of its claim is a random item that fits: the same area's drop pool, or the NM pool for an NM
--     (HardcoreLootPool / HardcoreNMPool); quest items, crystals, seals and Rare/Ex items stay what they are
-----------------------------------
local VAR_JOBS    = '[HC]Jobs'
local VAR_SQUAD   = '[HC]SquadJobs'
local VAR_GRANTS  = '[HC]Grants'
local VAR_LOOKS   = '[HC]Looks'
local GRANT_AT    = { 18, 33, 65 }
local ERA_JOBS    = 22                 -- the last job a roll can hold: WAR .. PUP, and DNC, SCH, GEO, RUN (see rollable)

-- (2026-12-27, Hurami: "include randomized and hardcore modes (if switched on in the launcher)") The optional jobs
-- (Dancer, Scholar; Geomancer, Rune Fencer) are rolled like any job while their switch is on
-- (modules/custom/lua/squad_optional_jobs.lua). With a switch off they are never rolled, and one that was rolled before
-- cannot be played in this world: it stays among the rolled jobs (nothing is lost, the character may be visiting a
-- world that has the switch off) and comes back with the switch. A character or mate left with no job to play here
-- is given one more roll of the era's jobs, which it keeps.
local okOptional, optionalJobs = pcall(require, 'modules/custom/lua/squad_optional_jobs')
local function rollable(job)
    if job <= 18 then
        return true
    end

    return okOptional and type(optionalJobs) == 'table' and optionalJobs.open(job) == true
end

-- the rolled jobs that can be played in this world
local function playable(mask)
    for job = 19, ERA_JOBS do
        if not rollable(job) then
            mask = bit.band(mask, bit.bnot(bit.lshift(1, job)))
        end
    end

    return mask
end

H.rollable = rollable -- (for the tests)
H.playable = playable
local SUPPORT_BIT = 1                  -- bit 0 of the unlocked jobs: the support (sub) job quest

local function hasBit(mask, job)
    return bit.band(mask, bit.lshift(1, job)) ~= 0
end

-- what a job needs to work from level 1 that its unlock quest would have given
local function jobKit(player, job)
    if job == xi.job.SMN then
        pcall(function()
            player:addSpell(xi.magic.spell.CARBUNCLE)
        end)
    elseif job == xi.job.PUP then
        pcall(function()
            player:setPetName(xi.petType.AUTOMATON, 118 + math.random(0, 7))
            player:unlockAttachment(xi.item.HARLEQUIN_FRAME)
            player:unlockAttachment(xi.item.HARLEQUIN_HEAD)
        end)

        -- (2026-12-11, Discord: a Randomized Puppetmaster started without an Animator) the Animator No Strings Attached
        -- gives: without one in the ranged slot the job cannot call its automaton. A Rare item: never a second one.
        if not player:hasItem(xi.item.ANIMATOR) then
            player:addItem(xi.item.ANIMATOR)
        end
    elseif job == xi.job.GEO then
        -- (2026-12-27) the Matre Bell Guslam hands over with the job (optional_jobs_unlock.lua): half the aura skill
        -- without a handbell. The jobs' own spells are taught at their level by that file, at every login and level.
        if not player:hasItem(xi.item.MATRE_BELL) then
            player:addItem(xi.item.MATRE_BELL)
        end
    end
end

local function jobCount(mask)
    local count = 0
    for job = 1, ERA_JOBS do
        if hasBit(mask, job) then
            count = count + 1
        end
    end

    return count
end

local function rollJob(mask)
    local choices = {}
    for job = 1, ERA_JOBS do
        if not hasBit(mask, job) and rollable(job) then
            choices[#choices + 1] = job
        end
    end

    return #choices > 0 and choices[math.random(#choices)] or nil
end

local function applyJobs(player)
    local rolled = player:getCharVar(VAR_JOBS)
    if rolled == 0 or type(HardcoreSetJobs) ~= 'function' then
        return
    end

    -- the unlocked jobs as the game has them now (a bit per job)
    local unlocked = 0
    for job = 0, 22 do
        local ok, has = pcall(function()
            return player:hasJob(job)
        end)
        if ok and has then
            unlocked = bit.bor(unlocked, bit.lshift(1, job))
        end
    end

    local allowed = bit.bor(bit.band(unlocked, SUPPORT_BIT), rolled)
    local extra = bit.band(unlocked, bit.bnot(allowed))
    local fromQuests = bit.band(extra, bit.bnot(0x7E)) -- (the six starting jobs every new character has don't count)
    if fromQuests ~= 0 then
        local before = player:getCharVar(VAR_SQUAD)
        player:setCharVar(VAR_SQUAD, bit.bor(before, fromQuests))
        local names = {}
        for job = 1, 22 do
            if hasBit(fromQuests, job) and not hasBit(before, job) then
                names[#names + 1] = jobName(job)
            end
        end

        if #names > 0 then
            tell(player, string.format('Your squad mates can now be %s. (A Randomized character only plays the jobs fate gave it.)', table.concat(names, ', ')))
        end
    end

    if extra ~= 0 then
        HardcoreSetJobs(player:getID(), allowed)
    end

    -- (2026-12-27) on a job that cannot be played here (not rolled, or an optional job whose switch is off): onto the
    -- first rolled job that can
    local open = playable(rolled)
    if not hasBit(open, player:getMainJob()) then
        for job = 1, ERA_JOBS do
            if hasBit(open, job) then
                player:changeJob(job)
                break
            end
        end
    end
end

local function giveJob(player, job, first)
    local rolled = bit.bor(player:getCharVar(VAR_JOBS), bit.lshift(1, job))
    player:setCharVar(VAR_JOBS, rolled)
    player:unlockJob(job)
    jobKit(player, job)
    if first then
        player:changeJob(job)
    end

    applyJobs(player)
end

-- The starting set (2026-11-23, the user): a new Randomized character arrives dressed in random level 1 gear its job
-- can wear (HardcoreStarterPool: auction house items only), one piece in each slot that has any, equipped, plus
-- 10,000 gil. Once ([HC]Kit), and only while the character is still level 1. Ranged and ammo stay empty, except
-- for a Ranger or a Corsair (H.RANGED_KIT, round 4). When the game's creation screen made it, the kit waits until Fate has changed its looks.
local VAR_KIT     = '[HC]Kit'
local KIT_GIL     = 10000
local KIT_SLOTS   = { 0, 1, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 } -- main, sub, head .. back (the game's slot numbers)

H.RANGED_KIT =
{
    [11] = { weapon = 17152, level = 1, ammo = 17318, count = 99 }, -- RNG: Shortbow, Wooden Arrow x99
    [17] = { weapon = 19221, level = 5, ammo = 17343, count = 99 }, -- COR: Firefly (level 5), Bronze Bullet x99
    [18] = { weapon = 17859, level = 1 },                            -- PUP: Animator (given with the job: worn here)
}

-- (2026-12-11, Jun.exe, Velderen: Randomized characters started with 0 MP) never in the starting set: the Cassie
-- Earring is the only level 1 earring on the auction house, so every new character got it, and it turns 50 MP into
-- HP: no MP at all until the job has more than 50 (and HP that looked damaged at the first log in).
H.KIT_NEVER = { [13402] = true } -- Cassie Earring

-- (2026-12-17, Josh: a new Randomized character started with a Debahocho +1, a knife from 2019) nothing from an
-- expansion this world has switched off. squad_gear_era.lua names each piece's earliest expansion with a source here,
-- and squadContentOn (squad.lua) is the server's own content check (ENABLE_<TAG>, or RESTRICT_CONTENT off). A piece
-- that table does not know stays in the set, as before.
H.kitInEra = function(id)
    local eraTable = rawget(_G, 'squadGearEraTable')
    local contentOn = rawget(_G, 'squadContentOn')
    if type(eraTable) ~= 'function' or type(contentOn) ~= 'function' then
        return true
    end

    local okT, era = pcall(eraTable)
    local tag = okT and type(era) == 'table' and era[id] or nil
    if tag == nil then
        return true
    end

    local okC, on = pcall(contentOn, tag)
    return not okC or on == true
end

H.starterGear = function(player, job)
    if type(HardcoreStarterPool) ~= 'function' then
        return {}
    end

    local pool = HardcoreStarterPool(job, player:getRace())
    local used, given = {}, {}
    local main
    for _, slot in ipairs(KIT_SLOTS) do
        local skip = slot == 1 and main ~= nil and pool.twoHanded and pool.twoHanded[main]
        local list = pool[slot]
        if not skip and type(list) == 'table' then
            local choices = {}
            for _, id in ipairs(list) do
                if not used[id] and not H.KIT_NEVER[id] and H.kitInEra(id) then
                    choices[#choices + 1] = id
                end
            end

            if #choices > 0 then
                local id = choices[math.random(#choices)]
                used[id] = true
                if player:addItem(id) then
                    player:equipItem(id, nil, slot)
                    given[#given + 1] = id
                    if slot == 0 then
                        main = id
                    end
                end
            end
        end
    end

    -- (round 4, 2026-11-24) the two jobs that live by their ranged weapon get one and a stack of what it shoots:
    -- a Shortbow and Wooden Arrows for a Ranger; Bronze Bullets and a Firefly (a level 5 gun, the first a Corsair
    -- can wear; it waits in the bag until then) for a Corsair
    local ranged = H.RANGED_KIT[job]
    if ranged then
        if
            ranged.weapon and
            (player:hasItem(ranged.weapon) or player:addItem(ranged.weapon))
        then
            if ranged.level <= player:getMainLvl() then
                player:equipItem(ranged.weapon, nil, 2)
            end

            given[#given + 1] = ranged.weapon
        end

        if ranged.ammo and player:addItem(ranged.ammo, ranged.count) then
            player:equipItem(ranged.ammo, nil, 3)
            given[#given + 1] = ranged.ammo
        end
    end

    return given
end

local function starterKit(player)
    if player:getCharVar(VAR_KIT) ~= 0 then
        return
    end

    local rolled = player:getCharVar(VAR_JOBS)
    for job = 1, ERA_JOBS do
        if hasBit(rolled, job) and player:getJobLevel(job) > 1 then
            player:setCharVar(VAR_KIT, 1)             -- an older Randomized character: no kit
            return
        end
    end

    player:setCharVar(VAR_KIT, 1)
    local ok, given = pcall(H.starterGear, player, player:getMainJob())
    player:addGil(KIT_GIL)
    local pieces = ok and #given or 0
    tell(player, string.format('Fate dressed you for the road: %d piece%s of gear, and %d gil in your pocket.',
        pieces, pieces == 1 and '' or 's', KIT_GIL))
end

H.randomLogin = function(player)
    if player:getCharVar(VAR_JOBS) == 0 then
        local job = rollJob(0)
        giveJob(player, job, true)
        tell(player, string.format('Fate has spoken: you are a %s.', jobName(job)))
        writeOut('start', player, H.RANDOM, job, 1, '')
    elseif playable(player:getCharVar(VAR_JOBS)) == 0 then
        -- (2026-12-27) every job it rolled is an optional job whose switch is off in this world: one more roll, kept
        local job = rollJob(player:getCharVar(VAR_JOBS))
        if job ~= nil then
            giveJob(player, job, true)
            tell(player, string.format('None of the jobs fate gave you exists in this world. Fate lends a hand: you are a %s here, and keep it.', jobName(job)))
            writeOut('grant', player, H.RANDOM, job, 1, '')
        end
    else
        applyJobs(player)
    end

    if player:getCharVar(VAR_LOOKS) == 0 then
        player:setCharVar(VAR_LOOKS, 1)
        local race = math.random(1, 8)
        local face = math.random(0, 15)
        local size = math.random(0, 2)
        tell(player, 'Fate is choosing how you look... (you move to the area again in a moment)')
        player:timer(2500, function(entity)
            if not entity:raceChange(race, face, size) then
                entity:setCharVar(VAR_LOOKS, 0)       -- try again next time
            end
        end)
        return                                        -- the starting set comes when it arrives with its new looks
    end

    starterKit(player)

    -- (2026-12-11) a Puppetmaster rolled before the Animator came with the job, or one that lost it: one in its bag again
    -- (a Rare item that cannot be sold or traded, as No Strings Attached hands out a lost one again)
    if
        hasBit(player:getCharVar(VAR_JOBS), xi.job.PUP) and
        not player:hasItem(xi.item.ANIMATOR) and
        player:addItem(xi.item.ANIMATOR)
    then
        tell(player, 'Fate left an Animator in your bag: a Puppetmaster calls its automaton with it in the ranged slot.')
    end
end

H.randomGrants = function(player)
    local rolled = player:getCharVar(VAR_JOBS)
    local highest = 0
    for job = 1, ERA_JOBS do
        if hasBit(rolled, job) then
            highest = math.max(highest, player:getJobLevel(job))
        end
    end

    local grants = player:getCharVar(VAR_GRANTS)
    while grants < #GRANT_AT and highest >= GRANT_AT[grants + 1] do
        grants = grants + 1
        player:setCharVar(VAR_GRANTS, grants)
        local job = rollJob(player:getCharVar(VAR_JOBS))
        if job == nil then
            break
        end

        giveJob(player, job, false)
        tell(player, string.format('Fate has a new path for you: %s! Change jobs at a Moogle to try it.', jobName(job)))
        if jobCount(player:getCharVar(VAR_JOBS)) == 2 then
            -- (2026-11-27, the user) with two jobs there is no third one to park the support job on: !dropsub
            -- (late/drop_subjob.lua) takes it off, and then the two can trade places
            tell(player, 'Two jobs cannot trade places at the Moogle while one is your support job: type !dropsub there first to take it off.')
        end
        announce(player, string.format('%s (Randomized) was given %s at level %d.', player:getName(), jobName(job), GRANT_AT[grants]))
        writeOut('grant', player, H.RANDOM, job, GRANT_AT[grants], '')
    end

    pcall(H.randomFifth, player)
end

-- (2026-12-17, Hurami: "for permadeath Randomized, when they get all 4 jobs to level 75 it unlocks a 5th") a Randomized
-- character made with permadeath whose four jobs have all reached 75 is given one more random job, once: [HC]Grants
-- goes from 3 to 4. A job counts once it has reached 75 (H.jobSafe: its level, or the mark it got when it got there),
-- so a level sync or a capped area never holds it back. Like the other jobs, the new one is not safe from the
-- permadeath penalty until it reaches 75 itself. Only a fifth: there is no sixth.
H.FIFTH_AT = H.SAFE_LEVEL

H.randomFifthDue = function(player)
    if H.mode(player) ~= H.RANDOM or player:getCharVar(VAR_PERMA) ~= 1 then
        return false
    end

    if player:getCharVar(VAR_GRANTS) ~= #GRANT_AT then
        return false                               -- (still on the way to four jobs, or the fifth was given)
    end

    local rolled = player:getCharVar(VAR_JOBS)
    if jobCount(rolled) < #GRANT_AT + 1 then
        return false
    end

    for job = 1, ERA_JOBS do
        if hasBit(rolled, job) and not H.jobSafe(player, job) then
            return false
        end
    end

    return true
end

H.randomFifth = function(player)
    if not H.randomFifthDue(player) then
        return false
    end

    local job = rollJob(player:getCharVar(VAR_JOBS))
    if job == nil then
        return false
    end

    player:setCharVar(VAR_GRANTS, #GRANT_AT + 1)
    giveJob(player, job, false)
    tell(player, string.format('All four of your jobs have reached %d. Fate has one more path for you: %s! Change jobs at a Moogle to try it. Like the others, it is not safe until it reaches %d.',
        H.FIFTH_AT, jobName(job), H.FIFTH_AT))
    announce(player, string.format('%s (Randomized, permadeath) brought all four jobs to %d and was given a fifth: %s.', player:getName(), H.FIFTH_AT, jobName(job)))
    writeOut('grant', player, H.RANDOM, job, H.FIFTH_AT, '')
    return true
end

-- squad.lua asks: may a squad mate of this player be this job? (the starting six and the player's own jobs are asked
-- there first)
H.squadJob = function(player, job)
    return H.mode(player) == H.RANDOM and hasBit(player:getCharVar(VAR_SQUAD), job)
end

-----------------------------------
-- Random squad (round 4, 2026-11-24; the user): a switch for a Randomized character, off by default. On: every squad
-- mate rolls its own looks (race, face, size) and its own random starting job of the 18 era jobs, and gets another
-- random job when the highest of its rolled jobs reaches 18, 33 and 65, like the character. Each mate rolls for
-- itself (not the character's jobs). A mate can only be (and only take as support job) its rolled jobs. The rolls
-- are kept: off brings the mates' own looks and jobs back, on again brings the same rolls back.
--   !squad random on | off   (or the Hardcore menu in the launcher, which sets the same character variable)
-- Per mate (character variables, <id> = the mate's id): [HC]RSJobs<id> the rolled jobs (a bit per job),
-- [HC]RSGrants<id> how many new jobs it got, [HC]RSLook<id> = race * 1000 + face * 10 + size (1-3),
-- [HC]RSPrev<id> = its own main job * 100 + support job, for switching off.
-----------------------------------
local VAR_RSQUAD = '[HC]RSquad'

-- (2026-12-02, the user: "always on for randomized characters, shouldn't give the randomized character an option") a
-- Randomized character always has the random squad. The old switch ([HC]RSquad) is no longer read: turning it off and
-- on swapped every mate between its own jobs and its rolls, which muddled squads (Hasuko, Ricc).
H.randomSquadOn = function(player)
    return H.mode(player) == H.RANDOM
end

local function rsVar(kind, mateId)
    return '[HC]RS' .. kind .. tostring(mateId)
end

-- (2026-11-24, the user) the first roll gives every mate a different race: a race no other mate has yet (Hume,
-- Elvaan, Tarutaru, Mithra, Galka), then, once all five are taken, a race and gender no other mate has
local RACE_OF = { 1, 1, 2, 2, 3, 3, 4, 5 } -- model 1-8 -> race (Hume M/F, Elvaan M/F, Tarutaru M/F, Mithra, Galka)

H.rollMateRace = function(player, mate)
    local takenRace, takenModel = {}, {}
    local squad = type(GetSquad) == 'function' and GetSquad(player:getID()) or {}
    for _, other in ipairs(squad) do
        if other.id ~= mate.id then
            local look = player:getCharVar(rsVar('Look', other.id))
            local model = math.floor(look / 1000)
            if model >= 1 and model <= 8 then
                takenModel[model] = true
                takenRace[RACE_OF[model]] = true
            end
        end
    end

    local fresh, unused = {}, {}
    for model = 1, 8 do
        if not takenRace[RACE_OF[model]] then
            fresh[#fresh + 1] = model
        end
        if not takenModel[model] then
            unused[#unused + 1] = model
        end
    end

    local from = #fresh > 0 and fresh or (#unused > 0 and unused or nil)
    return from and from[math.random(#from)] or math.random(1, 8)
end

-- (2026-11-29 evening, the user: "squaddies can get PUP but squads are not ready for PUP yet") jobs a Randomized squad
-- mate never rolls (the player's own rolls are not changed)
-- (2026-12-04, Hurami: "yes unblock it") squad Puppetmasters now call a real automaton (squad_puppet.lua), so PUP is
-- rolled like any job again. Put a job back in this list to block it.
local MATE_NO_JOB = {}

local function rollMateJob(mask)
    local choices = {}
    for job = 1, ERA_JOBS do
        if not hasBit(mask, job) and not MATE_NO_JOB[job] and rollable(job) then
            choices[#choices + 1] = job
        end
    end

    return #choices > 0 and choices[math.random(#choices)] or nil
end

-- a mate that already rolled one of those jobs gets another roll in its place (once; the player is told)
local function mateReroll(player, mate, mask)
    for job in pairs(MATE_NO_JOB) do
        if hasBit(mask, job) then
            mask = bit.band(mask, bit.bnot(bit.lshift(1, job)))
            local new = rollMateJob(mask)
            if new then
                mask = bit.bor(mask, bit.lshift(1, new))
            end

            player:setCharVar(rsVar('Jobs', mate.id), mask)
            if player:getCharVar(rsVar('First', mate.id)) == job then
                player:setCharVar(rsVar('First', mate.id), new or 0)
            end

            if new then
                tell(player, string.format('Fate changed its mind for %s: %s instead of %s (squad mates cannot be %s yet).',
                    mate.name or 'your squad mate', jobName(new), jobName(job), jobName(job)))
            end
        end
    end

    return mask
end

-- (2026-12-02, Hasuko, Ricc: squads rolled new level 1 jobs and "lost all their levels") the jobs a mate has really
-- leveled (squad_job: above level 1, or any exp), as a mask. A mate whose rolls went missing (it got a new id: a squad
-- backup restore, a hub trip on an older launcher) keeps these instead of rolling a new level 1 job, and
-- !squad random repair rebuilds the rolls from them. A job in MATE_NO_JOB is left out as for any roll.
local function mateWithJobs(player, mate)
    if type(mate.jobs) == 'table' or type(GetSquad) ~= 'function' then
        return mate
    end

    for _, other in ipairs(GetSquad(player:getID()) or {}) do
        if other.id == mate.id then
            return other
        end
    end

    return mate
end

local function leveledMask(player, mate)
    local full = mateWithJobs(player, mate)
    local mask, best, bestLevel = 0, nil, 0
    if type(full.jobs) ~= 'table' then
        return 0, nil, 0
    end

    for job = 1, ERA_JOBS do
        local row = full.jobs[job]
        if type(row) == 'table' and not MATE_NO_JOB[job] and rollable(job) and ((row.level or 1) > 1 or (row.exp or 0) > 0) then
            mask = bit.bor(mask, bit.lshift(1, job))
            if (row.level or 1) > bestLevel or (best ~= nil and (row.level or 1) == bestLevel and job == full.mjob) then
                best, bestLevel = job, row.level or 1
            end
        end
    end

    return mask, best, bestLevel
end

H.leveledMask = leveledMask -- (for the tests)

local function countBits(mask)
    local n = 0
    for job = 1, ERA_JOBS do
        if hasBit(mask, job) then
            n = n + 1
        end
    end

    return n
end

-- makes a mate's rolls its leveled jobs: first job = the one it is on (if leveled) or its best; grants = the extra jobs
-- (2026-12-03, Hasuko: "now they list two fated jobs, is that going to eat one of their rolls?") grants = the extra jobs,
-- but never more than the milestones (18 / 33 / 65) its best job has reached: a job the lost-id bug rolled stays as a
-- bonus and does not use up one of its three new jobs.
local function adoptLeveled(player, mate, mask, best, bestLevel)
    local full = mateWithJobs(player, mate)
    local first = (full.mjob ~= nil and hasBit(mask, full.mjob)) and full.mjob or best
    local reached = 0
    for _, at in ipairs(GRANT_AT) do
        if (bestLevel or 0) >= at then
            reached = reached + 1
        end
    end
    player:setCharVar(rsVar('Jobs', mate.id), mask)
    player:setCharVar(rsVar('First', mate.id), first or 0)
    player:setCharVar(rsVar('Grants', mate.id), math.min(reached, math.max(0, countBits(mask) - 1)))
    return mask
end

local function mateRolled(player, mate)
    local mask = player:getCharVar(rsVar('Jobs', mate.id))
    if mask ~= 0 then
        mask = mateReroll(player, mate, mask)
    end

    if mask == 0 then
        -- (2026-12-02) a mate with real levels keeps them as its fated jobs (never a fresh level 1 roll)
        local leveled, best, bestLevel = leveledMask(player, mate)
        if leveled ~= 0 then
            adoptLeveled(player, mate, leveled, best, bestLevel)
            mask = leveled
        end
    end

    if mask == 0 then
        -- (2026-11-29, the user: "they all have to be a different job for their first spawn so I don't get like 8
        -- mnks") the first job is one no other mate started with, while there are jobs left (18 jobs, 9 mates)
        local taken = 0
        local squad = type(GetSquad) == 'function' and GetSquad(player:getID()) or {}
        for _, other in ipairs(squad) do
            if other.id ~= mate.id then
                local first = player:getCharVar(rsVar('First', other.id))
                if first == 0 then
                    local otherMask = player:getCharVar(rsVar('Jobs', other.id))
                    for j = 1, ERA_JOBS do
                        if hasBit(otherMask, j) then
                            first = j
                            break
                        end
                    end
                end
                if first > 0 then
                    taken = bit.bor(taken, bit.lshift(1, first))
                end
            end
        end

        local job = rollMateJob(taken) or rollMateJob(0)
        player:setCharVar(rsVar('First', mate.id), job)
        mask = bit.lshift(1, job)
        player:setCharVar(rsVar('Jobs', mate.id), mask)
    end

    if player:getCharVar(rsVar('Look', mate.id)) == 0 then
        player:setCharVar(rsVar('Look', mate.id), H.rollMateRace(player, mate) * 1000 + math.random(0, 15) * 10 + math.random(1, 3))
    end

    -- (2026-12-27) every job it rolled is an optional job whose switch is off here: one more roll, kept
    if playable(mask) == 0 then
        local job = rollMateJob(mask)
        if job ~= nil then
            mask = bit.bor(mask, bit.lshift(1, job))
            player:setCharVar(rsVar('Jobs', mate.id), mask)
            tell(player, string.format('None of the jobs fate gave %s exists in this world: %s as well.', mate.name or 'your squad mate', jobName(job)))
        end
    end

    return mask
end

local function firstJob(mask)
    for job = 1, ERA_JOBS do
        if hasBit(mask, job) then
            return job
        end
    end

    return nil
end

-- may this mate be (or take as support job) this job? true when the random squad is off
H.randomSquadJobAllowed = function(player, mate, job)
    if not H.randomSquadOn(player) or job == nil or job == 0 then
        return true
    end

    return hasBit(playable(mateRolled(player, mate)), job)
end

-- (2026-11-27, Billy, Hasuko) the jobs fate gave this mate, as job numbers in order; nil when the random squad is off.
-- For the Squads menu (squad.lua's panel answer, line fj).
H.randomSquadJobs = function(player, mate)
    if not H.randomSquadOn(player) or mate == nil then
        return nil
    end

    local mask, out = playable(mateRolled(player, mate)), {}
    for job = 1, ERA_JOBS do
        if hasBit(mask, job) then
            out[#out + 1] = job
        end
    end

    return out
end

-- new jobs for a mate whose rolled job reached 18, 33 or 65 (squad.lua calls it after a mate levels up, and at a call)
H.randomSquadLevel = function(player, mateId, level, name)
    if not H.randomSquadOn(player) or mateId == nil or mateId == 0 then
        return
    end

    local mask = player:getCharVar(rsVar('Jobs', mateId))
    if mask == 0 then
        return
    end

    local grants = player:getCharVar(rsVar('Grants', mateId))
    while grants < #GRANT_AT and (level or 0) >= GRANT_AT[grants + 1] do
        grants = grants + 1
        player:setCharVar(rsVar('Grants', mateId), grants)
        local job = rollMateJob(mask)
        if job == nil then
            break
        end

        mask = bit.bor(mask, bit.lshift(1, job))
        player:setCharVar(rsVar('Jobs', mateId), mask)
        tell(player, string.format('Fate has a new path for %s: %s! (!squad job to switch)', name or 'your squad mate', jobName(job)))
    end
end

-- before a mate is called: its rolled jobs (its main / support job moved onto them, saved) and its rolled looks.
-- Returns { race =, face =, size = } for the call, or nil when the random squad is off.
H.randomSquadPrepare = function(player, mate)
    if not H.randomSquadOn(player) then
        -- switched off (perhaps in the launcher, while it was away): the mate's own jobs back
        local prev = H.mode(player) == H.RANDOM and player:getCharVar(rsVar('Prev', mate.id)) or 0
        if prev > 0 then
            mate.mjob = math.floor(prev / 100)
            mate.sjob = prev % 100
            player:setCharVar(rsVar('Prev', mate.id), 0)
            if type(SaveSquadMate) == 'function' then
                SaveSquadMate(player:getID(), mate.slot, mate)
            end
        end

        return nil
    end

    local mask = mateRolled(player, mate)
    pcall(H.randomSquadKeepLook, player, mate) -- (2026-12-03) its rolled race and face into its row, and into this copy
    local highest = 0
    for job = 1, ERA_JOBS do
        if hasBit(mask, job) and type(mate.jobs) == 'table' and type(mate.jobs[job]) == 'table' then
            highest = math.max(highest, mate.jobs[job].level or 1)
        end
    end

    H.randomSquadLevel(player, mate.id, highest, mate.name)
    mask = playable(player:getCharVar(rsVar('Jobs', mate.id)))

    local changed = false
    if not hasBit(mask, mate.mjob) then
        if player:getCharVar(rsVar('Prev', mate.id)) == 0 then
            player:setCharVar(rsVar('Prev', mate.id), mate.mjob * 100 + (mate.sjob or 0))
        end

        mate.mjob = firstJob(mask) or mate.mjob
        changed = true
    end

    if (mate.sjob or 0) ~= 0 and (not hasBit(mask, mate.sjob) or mate.sjob == mate.mjob) then
        mate.sjob = 0
        changed = true
    end

    if changed and type(SaveSquadMate) == 'function' then
        SaveSquadMate(player:getID(), mate.slot, mate)
    end

    local look = player:getCharVar(rsVar('Look', mate.id))
    return
    {
        race = math.floor(look / 1000),
        face = math.floor(look / 10) % 100,
        size = look % 10,
    }
end

-- (2026-12-18, Discord Decimus: "squads are not getting their new jobs ... the New tab was selected instead of Classic.
-- Classic allowed a new job upon summon, will not get a new job on New") The new job a mate's level has earned (18, 33,
-- 65) was looked for in two places: when a mate gained a level, and in randomSquadPrepare, which squad.lua's callMate
-- reaches only for a Classic mate. A New squadmate is called by squad_recruits.lua (xi.recruits.callMate, asked first),
-- so one whose level was already past 18, 33 or 65 never got the job it was owed, and Decimus's New squadmates that
-- "turned 36" in play had not been given theirs either. More places now:
--   at log in and at every change of area, every mate once (randomSquadCatchUp);
--   at a New squadmate's call, the same randomSquadPrepare a Classic mate passes (fateOnRecruitCalls);
--   when squad_recruits.lua looks at a squadmate's character against its record (xi.recruits.rebuild, which it does
--   after exp was paid and at its passes): its owner's mates, at most twice a minute.
H.randomSquadCatchUp = function(player)
    if not H.randomSquadOn(player) or type(GetSquad) ~= 'function' then
        return 0
    end

    local given = 0
    for _, mate in ipairs(GetSquad(player:getID()) or {}) do
        local mask = player:getCharVar(rsVar('Jobs', mate.id))
        if mask ~= 0 then
            local highest = 0
            for job = 1, ERA_JOBS do
                if hasBit(mask, job) and type(mate.jobs) == 'table' and type(mate.jobs[job]) == 'table' then
                    highest = math.max(highest, mate.jobs[job].level or 1)
                end
            end

            local before = player:getCharVar(rsVar('Grants', mate.id))
            H.randomSquadLevel(player, mate.id, highest, mate.name)
            given = given + math.max(0, player:getCharVar(rsVar('Grants', mate.id)) - before)
        end
    end

    return given
end

-- squad_recruits.lua's call of a squad mate passes randomSquadPrepare first. Put in place when this file loads and
-- looked at again at a Randomized character's log in (squad_recruits.lua may have been loaded again since).
H.fateOnRecruitCalls = function()
    local R = rawget(xi, 'recruits')
    if type(R) ~= 'table' or type(R.callMate) ~= 'function' or R.callMate == H.fatedCallMate then
        return false
    end

    local inner = R.callMate
    H.fatedCallMate = function(player, mate, timed)
        if type(mate) == 'table' and H.randomSquadOn(player) then
            pcall(H.randomSquadPrepare, player, mate)
        end

        return inner(player, mate, timed)
    end

    R.callMate = H.fatedCallMate

    if type(R.rebuild) == 'function' and R.rebuild ~= H.fatedRebuild and type(R.ownerOf) == 'function' then
        local innerRebuild = R.rebuild
        H.fatedRebuild = function(bot, ...)
            local built = innerRebuild(bot, ...)
            pcall(function()
                local owner = GetPlayerByID(R.ownerOf(bot:getID()) or 0)
                if owner and H.randomSquadOn(owner) and os.time() - owner:getLocalVar('HC_RS_LOOKED') >= 30 then
                    owner:setLocalVar('HC_RS_LOOKED', os.time())
                    H.randomSquadCatchUp(owner)
                end
            end)

            return built
        end

        R.rebuild = H.fatedRebuild
    end

    return true
end

H.fateOnRecruitCalls()

-- (2026-11-29, the user: "when you choose random ... make all the available squaddies and random roll them") turning
-- the random squad on fills every free squad slot (squad.lua MAX_SLOTS, 18 since 2026-12-14) with a new level 1 mate under a made-up
-- name; each rolls its own looks and jobs below like the others. Mates you already have are kept as they are.
local MATE_SYL1 = { 'Al', 'Bra', 'Cel', 'Dar', 'El', 'Fa', 'Gi', 'Ha', 'Is', 'Jo', 'Ka', 'Le', 'Ma', 'Ne', 'Or', 'Pa', 'Ri', 'Sa', 'Te', 'Va', 'Yo', 'Zu' }
local MATE_SYL2 = { 'ran', 'lia', 'dor', 'mir', 'ten', 'sha', 'rik', 'nel', 'vos', 'ria', 'ton', 'na', 'bel', 'kas', 'dri', 'mo' }

-- (2026-11-29, the user: "can you make their names random as well?") the race is rolled when the mate is made, and
-- the name is rolled to fit it: Hume and Elvaan names by gender, Tarutaru made from doubled sounds, Mithra and Galka
-- their own. The old two-sound names are the fallback when a list runs out.
local MATE_NAMES =
{
    [1] = { 'Aldric', 'Bran', 'Corwin', 'Darren', 'Edric', 'Gareth', 'Halden', 'Joran', 'Kellan', 'Lucan', 'Marek', 'Rowan', 'Soren', 'Tobin', 'Varek', 'Wendel', 'Cedric', 'Hollis' },
    [2] = { 'Adela', 'Brielle', 'Cara', 'Daria', 'Elsa', 'Fiona', 'Giselle', 'Helena', 'Ines', 'Juna', 'Liora', 'Mira', 'Nessa', 'Rhea', 'Selia', 'Tamsin', 'Wren', 'Odette' },
    [3] = { 'Ardeval', 'Beauvais', 'Cerrand', 'Dorvaux', 'Eliard', 'Faurel', 'Guilmont', 'Haurain', 'Lanfort', 'Mervaud', 'Raimbaut', 'Severin', 'Thibaud', 'Valcourt', 'Aubert', 'Gaspard' },
    [4] = { 'Ameline', 'Clotilde', 'Delphine', 'Elisende', 'Faustine', 'Heloise', 'Isaure', 'Liesse', 'Margaux', 'Noemie', 'Oriane', 'Romane', 'Solene', 'Viviane', 'Celestine', 'Maelis' },
    [7] = { 'Ahsai', 'Biyaha', 'Chaeha', 'Dhima', 'Fhumi', 'Hahnla', 'Jhunta', 'Kahli', 'Lhenia', 'Mhina', 'Nhazi', 'Pyrhi', 'Rhyati', 'Shaira', 'Vhanti', 'Yhuna' },
    [8] = { 'Brugh', 'Dovrak', 'Gorm', 'Hruk', 'Korrag', 'Murdo', 'Ozgun', 'Rokk', 'Thudd', 'Varg', 'Zorn', 'Brumm', 'Garrot', 'Kolgar', 'Taggar', 'Ulmok' },
}
local TARU_SOUND = { 'ka', 'ki', 'ku', 'pa', 'pi', 'po', 'ta', 'to', 'mo', 'mi', 'na', 'no', 'ri', 'ru', 'za', 'ji', 'bo', 'ya', 'chi', 'la', 'ko', 'pu' }
local TARU_TAIL = { 'ko', 'ri', 'pi', 'to', 'n', 'ru', 'ppi', 'tta', 'ji', 'mo', 'ka', 'ta' }

local function rollRaceName(model)
    if model == 5 or model == 6 then
        local sound = TARU_SOUND[math.random(#TARU_SOUND)]
        local name = sound .. sound .. TARU_TAIL[math.random(#TARU_TAIL)]
        return name:sub(1, 1):upper() .. name:sub(2)
    end
    local list = MATE_NAMES[model]
    if list then
        return list[math.random(#list)]
    end
    return MATE_SYL1[math.random(#MATE_SYL1)] .. MATE_SYL2[math.random(#MATE_SYL2)]
end

local function newMateName(used, model)
    for try = 1, 200 do
        local name = try <= 100 and rollRaceName(model) or (MATE_SYL1[math.random(#MATE_SYL1)] .. MATE_SYL2[math.random(#MATE_SYL2)])
        if not used[name:lower()] then
            used[name:lower()] = true
            return name
        end
    end
    return nil
end

H.mateNameFor = rollRaceName -- (for the tests)

H.fillRandomSquad = function(player)
    if type(GetSquad) ~= 'function' or type(SaveSquadMate) ~= 'function' or type(SetSquadJob) ~= 'function' then
        return 0
    end

    local charId = player:getID()
    local squad = GetSquad(charId) or {}
    local taken, used = {}, {}
    for _, mate in ipairs(squad) do
        taken[mate.slot] = true
        used[string.lower(tostring(mate.name or ''))] = true
    end
    used[string.lower(player:getName())] = true

    local made = 0
    -- (2026-12-11) squads hold 18 now; (2026-12-14, Hurami: "fill all 18 slots") the random squad fills every one of
    -- them. A recruit needs a free slot for its card: release a mate to make room.
    for slot = 1, (xi.squad and xi.squad.MAX_SLOTS) or 18 do
        if not taken[slot] then
            local model = H.rollMateRace(player, { id = -1 })
            local name = newMateName(used, model)
            if not name then
                break
            end
            -- its looks are rolled now (the name fits them); the first call keeps them. (2026-12-03) The race and
            -- face go into its row as well (H.randomSquadKeepLook, below), not the placeholder Hume male
            local face = math.random(0, 15)
            local size = math.random(1, 3)
            local id = SaveSquadMate(charId, slot, { name = name, race = model, face = face, nation = 0, mjob = 1, sjob = 0, template = 0 })
            if id then
                SetSquadJob(id, 1, 1, 0)
                if rawget(_G, 'SquadMateUid') ~= nil then pcall(SquadMateUid, id) end -- (2026-12-11, V2) its permanent id, now
                player:setCharVar(rsVar('Look', id), model * 1000 + face * 10 + size)
                -- (2026-11-29) and its first job, one at a time, so each new mate starts on a job the others don't have
                mateRolled(player, { id = id })
                made = made + 1
            end
        end
    end

    player:setCharVar('[HC]RSFilled', 3) -- (filled: mates you let go later are not made again at log in. 3 = all 18 slots,
                                         -- 2026-12-14; 1 or 2 = filled before that, so the next log in tops up once)
    return made
end

local function randomSquadSwitch(player, on)
    player:setCharVar(VAR_RSQUAD, on and 1 or 0)
    if on then
        local ok, made = pcall(H.fillRandomSquad, player)
        if ok and made > 0 then
            tell(player, string.format('Fate gathered %d new squad mate%s to fill your squad.', made, made == 1 and '' or 's'))
        end
    end
    local squad = type(GetSquad) == 'function' and GetSquad(player:getID()) or {}
    local lines = {}
    for _, mate in ipairs(squad) do
        if on then
            local mask = playable(mateRolled(player, mate))
            local names = {}
            for job = 1, ERA_JOBS do
                if hasBit(mask, job) then
                    names[#names + 1] = jobName(job)
                end
            end

            pcall(H.randomSquadPrepare, player, mate)
            lines[#lines + 1] = string.format('%s: %s', mate.name, table.concat(names, ', '))
        else
            local prev = player:getCharVar(rsVar('Prev', mate.id))
            if prev > 0 then
                mate.mjob = math.floor(prev / 100)
                mate.sjob = prev % 100
                player:setCharVar(rsVar('Prev', mate.id), 0)
                if type(SaveSquadMate) == 'function' then
                    SaveSquadMate(player:getID(), mate.slot, mate)
                end
            end
        end
    end

    if on then
        tell(player, 'Random squad on: your squad mates roll their own looks and jobs, like you. Call them again to see them.')
        for _, line in ipairs(lines) do
            tell(player, '  ' .. line)
        end
    else
        tell(player, 'Random squad off: your squad mates are themselves again. Call them again to see them. (Their rolls are kept for next time.)')
    end
end

H.randomSquadSwitch = randomSquadSwitch -- (the first log in fills the squad with it, below)

-- (2026-12-02, Hasuko, Ricc) !squad random repair: each mate's fated jobs become the jobs it has really leveled, the
-- fresh level 1 rolls from a lost id are dropped, and it goes back onto its best job. A mate with no levels anywhere
-- keeps its rolls. New jobs it has earned by its level (18 / 33 / 65) come again the next time it is called.
H.randomSquadRepair = function(player)
    local squad = type(GetSquad) == 'function' and GetSquad(player:getID()) or {}
    local fixed = 0
    for _, mate in ipairs(squad) do
        local leveled, best, bestLevel = leveledMask(player, mate)
        if leveled ~= 0 then
            local before = player:getCharVar(rsVar('Jobs', mate.id))
            adoptLeveled(player, mate, leveled, best, bestLevel)
            local changed = before ~= leveled
            if not hasBit(leveled, mate.mjob) and best then
                mate.mjob = best
                changed = true
            end

            if (mate.sjob or 0) ~= 0 and (not hasBit(leveled, mate.sjob) or mate.sjob == mate.mjob) then
                mate.sjob = 0
                changed = true
            end

            if type(SaveSquadMate) == 'function' then
                SaveSquadMate(player:getID(), mate.slot, mate)
            end

            local names = {}
            for job = 1, ERA_JOBS do
                if hasBit(leveled, job) then
                    local row = mate.jobs and mate.jobs[job]
                    names[#names + 1] = string.format('%s %d', jobName(job), type(row) == 'table' and (row.level or 1) or 1)
                end
            end

            tell(player, string.format('%s: %s%s', tostring(mate.name or mate.id), table.concat(names, ', '),
                changed and '' or ' (already right)'))
            if changed then
                fixed = fixed + 1
            end
        end
    end

    tell(player, fixed > 0 and string.format('Repaired %d squad mate%s. Call them again to see them.', fixed, fixed == 1 and '' or 's')
        or 'Nothing to repair: every mate already has the jobs it leveled.')
    return fixed
end

-- (2026-12-03, Hasuko: "is it possible to get a one time race/sex change on my squad after the reroll? I gave them all
-- names/personalities based on their races and genders but they all got scrambled") !squad random race <mate> <race>:
-- once per mate, the player picks its race and gender; its rolled face and size stay. (A Randomized squad's own looks
-- in squad_mate are the placeholder Hume male, so there is nothing of its own to go back to: the player picks.)
-- The flag is [HC]RRace<id>, deliberately not [HC]RS...: squad backups carry those per mate id.
local RACE_WORDS =
{
    { 1, { 'humem', 'hume m', 'hume male', 'hume' } },
    { 2, { 'humef', 'hume f', 'hume female' } },
    { 3, { 'elvaanm', 'elvaan m', 'elvaan male', 'elvaan' } },
    { 4, { 'elvaanf', 'elvaan f', 'elvaan female' } },
    { 5, { 'tarum', 'taru m', 'tarutaru m', 'tarutaru male', 'taru male', 'taru', 'tarutaru' } },
    { 6, { 'taruf', 'taru f', 'tarutaru f', 'tarutaru female', 'taru female' } },
    { 7, { 'mithra', 'mithra f', 'mithraf' } },
    { 8, { 'galka', 'galka m', 'galkam' } },
}
local RACE_LABEL = { 'Hume male', 'Hume female', 'Elvaan male', 'Elvaan female', 'Tarutaru male', 'Tarutaru female', 'Mithra', 'Galka' }

H.raceFromWords = function(text)
    text = string.lower(tostring(text or '')):gsub('^%s+', ''):gsub('%s+$', ''):gsub('%s+', ' ')
    for _, entry in ipairs(RACE_WORDS) do
        for _, word in ipairs(entry[2]) do
            if text == word then
                return entry[1]
            end
        end
    end
    return nil
end

-- the race (1-8) and face a Randomized mate shows (its fated looks), or nil when the random squad is off or not rolled
H.randomSquadLook = function(player, mate)
    if mate == nil or not H.randomSquadOn(player) then
        return nil
    end
    local look = player:getCharVar(rsVar('Look', mate.id))
    local race = math.floor(look / 1000)
    if race < 1 or race > 8 then
        return nil
    end
    return race, math.floor(look / 10) % 100
end

-- (2026-12-03, Hasuko: "the game still thinks they're base Hume Ms"; the user: the launcher shows it too) a Randomized
-- mate's rolled race and face are also kept in its own squad_mate row. The row used to stay the placeholder Hume male,
-- and whatever reads the row took the mate for one: the squad chat's sheets (every mate "a Hume man"), the dialogue
-- pack's race lines, the race check on gear (a Mithra mate was refused Mithra gear and allowed a Hume man's), the
-- launcher's Personality page and the character pages. The roll itself stays in [HC]RSLook<id>; this only copies it.
-- fresh: the mate was just read with GetSquad. Otherwise the row is read again before it is saved, because
-- SaveSquadMate writes the whole row and an older copy would put old jobs back. Returns true when the row was written.
H.randomSquadKeepLook = function(player, mate, fresh)
    if mate == nil or type(SaveSquadMate) ~= 'function' then
        return false
    end

    local race, face = H.randomSquadLook(player, mate)
    if race == nil or face > 15 then
        return false
    end

    if mate.race == race and mate.face == face then
        return false
    end

    local row = mate
    if not fresh then
        row = nil
        for _, other in ipairs(type(GetSquad) == 'function' and GetSquad(player:getID()) or {}) do
            if other.id == mate.id then
                row = other
                break
            end
        end
    end

    mate.race, mate.face = race, face -- (this copy too: the call that follows reads the race for gear and greetings)
    if row == nil or row.slot == nil or (row ~= mate and row.race == race and row.face == face) then
        return false
    end

    row.race, row.face = race, face
    SaveSquadMate(player:getID(), row.slot, row)
    return true
end

-- every mate of a Randomized character, at log in. Returns how many rows were written.
H.randomSquadKeepLooks = function(player)
    if not H.randomSquadOn(player) or type(GetSquad) ~= 'function' then
        return 0
    end

    local written = 0
    for _, mate in ipairs(GetSquad(player:getID()) or {}) do
        if H.randomSquadKeepLook(player, mate, true) then
            written = written + 1
        end
    end

    return written
end

H.randomSquadPickRace = function(player, who, raceText)
    local usage = 'Usage: !squad random race <mate> <race>   races: hume m, hume f, elvaan m, elvaan f, taru m, taru f, mithra, galka (once per mate)'
    local race = H.raceFromWords(raceText)
    if who == nil or who == '' or race == nil then
        tell(player, usage)
        return false
    end

    local mate = nil
    for _, m in ipairs(type(GetSquad) == 'function' and GetSquad(player:getID()) or {}) do
        if string.lower(tostring(m.name or '')) == string.lower(who) or tostring(m.slot) == tostring(who) then
            mate = m
            break
        end
    end
    if mate == nil then
        tell(player, string.format('No squad mate called %s.', who))
        return false
    end

    local flag = '[HC]RRace' .. tostring(mate.id)
    if player:getCharVar(flag) ~= 0 then
        tell(player, string.format('%s already picked their race once. Fate decides the rest!', mate.name))
        return false
    end

    mateRolled(player, mate) -- (makes sure it has rolled looks to keep the face and size of)
    local look = player:getCharVar(rsVar('Look', mate.id))
    local rest = look % 1000 -- face * 10 + size
    player:setCharVar(rsVar('Look', mate.id), race * 1000 + rest)
    player:setCharVar(flag, 1)
    pcall(H.randomSquadKeepLook, player, mate, true) -- (2026-12-03) and into its row
    tell(player, string.format('%s is a %s now (their face and size stay). Call them again to see them. (Their one time is used.)',
        mate.name, RACE_LABEL[race]))
    return true
end

-- !squad random [repair | race <mate> <race>]
H.randomSquadCommand = function(player, arg, arg2, arg3, arg4)
    if H.mode(player) ~= H.RANDOM then
        tell(player, 'The random squad is for Randomized characters only.')
        return
    end

    arg = string.lower(tostring(arg or ''))
    if arg == 'repair' then
        H.randomSquadRepair(player)
    elseif arg == 'race' then
        H.randomSquadPickRace(player, arg2, table.concat({ arg3 or '', arg4 or '' }, ' '))
    elseif arg == 'on' or arg == 'off' then
        tell(player, 'A Randomized character always has the random squad: it cannot be switched off. (!squad random repair puts back jobs a mate leveled.)')
    else
        tell(player, 'Random squad: on (always, for a Randomized character). !squad random repair puts back jobs a mate leveled; !squad random race <mate> <race> picks the race and gender of a mate (once per mate).')
        -- (2026-11-28, Hasuko, Billy: hard to tell which jobs a randomized mate got) each mate's rolled jobs
        if H.randomSquadOn(player) and type(GetSquad) == 'function' then
            for _, mate in ipairs(GetSquad(player:getID()) or {}) do
                local mask, names = player:getCharVar(rsVar('Jobs', mate.id)), {}
                for job = 1, 22 do
                    if hasBit(mask, job) then
                        -- (2026-12-28) a rolled optional job whose switch is off in this world is kept, and said so
                        names[#names + 1] = jobName(job) .. (rollable(job) and '' or ' (switched off here)')
                    end
                end

                tell(player, string.format('%s: %s', tostring(mate.name or mate.id),
                    #names > 0 and table.concat(names, ', ') or 'no job yet (rolled when first called)'))
            end
        end
    end
end

-- a job unlock quest done by a Randomized character goes to its squad, not to the character
m:addOverride('npcUtil.completeQuest', function(player, ...)
    local result = super(player, ...)
    if H.mode(player) == H.RANDOM then
        pcall(applyJobs, player)
    end

    return result
end)

local lootPools, nmPool = {}, nil

local function zonePool(zone)
    lootPools[zone] = lootPools[zone] or HardcoreLootPool(zone)
    return lootPools[zone]
end

-- Round 4 (2026-11-24, the user: "go with whatever you suggest"): a random drop keeps how rare the item it stands
-- for is (weighted by the real drop rates of the area) and fits the monster's level (items needing a level from
-- 10 below to 5 above it; items with no level always fit). An NM gives what NMs within 10 levels of it give.
-- Needs the xi_map built with HardcoreLootTable / HardcoreNMTable; an older one keeps the flat pools above.
H.LOOT_BELOW, H.LOOT_ABOVE, H.NM_WINDOW = 10, 5, 10
local lootTables, nmTable = {}, nil

local function zoneTable(zone)
    if type(HardcoreLootTable) ~= 'function' then
        return nil
    end

    lootTables[zone] = lootTables[zone] or HardcoreLootTable(zone)
    return lootTables[zone]
end

local function nmEntries()
    if type(HardcoreNMTable) ~= 'function' then
        return nil
    end

    nmTable = nmTable or HardcoreNMTable()
    return nmTable
end

-- a weighted pick among entries ({id, w}), not the item it replaces when there is a choice; weightOf may change the
-- weights (the jackpot favours the rare ones)
H.weightedPick = function(entries, itemId, weightOf)
    if entries == nil or #entries == 0 then
        return nil
    end

    local total = 0
    for _, e in ipairs(entries) do
        if e.id ~= itemId or #entries == 1 then
            total = total + (weightOf and weightOf(e) or e.w or 1)
        end
    end

    if total <= 0 then
        return nil
    end

    local roll = math.random() * total
    for _, e in ipairs(entries) do
        if e.id ~= itemId or #entries == 1 then
            roll = roll - (weightOf and weightOf(e) or e.w or 1)
            if roll <= 0 then
                return e.id
            end
        end
    end

    return entries[#entries].id
end

-- the entries that fit a level (items with no level always do); nil when fewer than two fit
H.levelWindow = function(entries, level, below, above)
    if entries == nil or level == nil or level <= 0 then
        return nil
    end

    local out = {}
    for _, e in ipairs(entries) do
        local need = e.lvl or 0
        if need == 0 or (need >= level - below and need <= level + above) then
            out[#out + 1] = e
        end
    end

    return #out >= 2 and out or nil
end

-- what a normal monster of this level in this area drops instead of itemId
H.zoneDrop = function(zone, level, itemId)
    local entries = zoneTable(zone)
    if entries == nil or #entries < 2 then
        return H.pickFrom(zonePool(zone), itemId)
    end

    local fit = H.levelWindow(entries, level, H.LOOT_BELOW, H.LOOT_ABOVE) or entries
    return H.weightedPick(fit, itemId) or itemId
end

-- what an NM of this level drops instead of itemId: NMs within 10 levels, then 20, 40, then any NM
H.nmDrop = function(level, itemId)
    local entries = nmEntries()
    if entries == nil or #entries < 2 then
        nmPool = nmPool or HardcoreNMPool()
        return H.pickFrom(nmPool, itemId)
    end

    for _, window in ipairs({ H.NM_WINDOW, 20, 40 }) do
        local fit = {}
        for _, e in ipairs(entries) do
            if math.abs((e.nm or 0) - level) <= window then
                fit[#fit + 1] = e
            end
        end

        if #fit >= 2 then
            return H.weightedPick(fit, itemId) or itemId
        end
    end

    return H.weightedPick(entries, itemId) or itemId
end

H.randomLoot = function(player, mob, itemId)
    if type(HardcoreCanSwap) ~= 'function' or not HardcoreCanSwap(itemId) then
        return itemId
    end

    if mob:isNM() then
        return H.nmDrop(mob:getMainLvl(), itemId)
    end

    return H.zoneDrop(mob:getZoneID(), mob:getMainLvl(), itemId)
end

-- something else from the pool than what it was, most of the time
H.pickFrom = function(pool, itemId)
    if pool == nil or #pool < 2 then
        return itemId
    end

    for _ = 1, 4 do
        local pick = pool[math.random(#pool)]
        if pick ~= itemId then
            return pick
        end
    end

    return itemId
end

-- A battlefield's pool: what every battlefield with the same level cap can give (their own loot tables), so a
-- level 20 fight gives level 20 fight things and an uncapped one gives uncapped ones.
local bcPools = {}

H.battlefieldPool = function(battlefieldId)
    local contents = xi.battlefield and xi.battlefield.contents or {}
    local content  = contents[battlefieldId]
    if content == nil then
        return nil
    end

    local cap = content.levelCap or 0
    if bcPools[cap] then
        return bcPools[cap]
    end

    local ids, have = {}, {}
    for _, other in pairs(contents) do
        if (other.levelCap or 0) == cap and type(other.loot) == 'table' then
            for _, group in ipairs(other.loot) do
                if type(group) == 'table' then
                    for _, entry in ipairs(group) do
                        local id = type(entry) == 'table' and entry.itemId or nil
                        if id and id ~= xi.item.GIL and not have[id] and HardcoreCanSwap(id) then
                            have[id] = true
                            ids[#ids + 1] = id
                        end
                    end
                end
            end
        end
    end

    bcPools[cap] = ids
    return ids
end

-- Randomized: what comes out of a treasure chest or coffer, or a battlefield's crate (the C++ addTreasure asks).
-- In a battlefield: the pool of battlefields with its level cap; elsewhere: the area's own drop pool.
H.randomTreasure = function(player, dropper, itemId)
    if H.jackpotItem ~= nil and H.jackpotItem == itemId then
        return itemId                           -- a Fated monster's jackpot (below) is already Fate's pick
    end

    if type(HardcoreCanSwap) ~= 'function' or not HardcoreCanSwap(itemId) then
        return itemId
    end

    local pool
    local battlefield = player:getBattlefield()
    if battlefield then
        pool = H.battlefieldPool(battlefield:getID())
    end

    if pool ~= nil and #pool >= 2 then
        return H.pickFrom(pool, itemId)
    end

    -- a chest or coffer: the area's drops, as rare as they really are, around the opener's level
    local entries = zoneTable(player:getZoneID())
    if entries ~= nil and #entries >= 2 then
        return H.zoneDrop(player:getZoneID(), player:getMainLvl(), itemId)
    end

    pool = zonePool(player:getZoneID())
    if pool == nil or #pool < 2 then
        nmPool = nmPool or HardcoreNMPool()
        pool = nmPool
    end

    return H.pickFrom(pool, itemId)
end

-- Randomized: the casket a Randomized character's kill leaves (casket_tweaks.lua fills it when it appears) holds
-- random items of the area's pool, each a different one
H.randomCasket = function(player, items)
    if H.mode(player) ~= H.RANDOM or type(HardcoreCanSwap) ~= 'function' then
        return items
    end

    local pool, out, used = zonePool(player:getZoneID()), {}, {}
    for slot = 1, 4 do
        local id = items[slot] or 0
        if id > 0 and HardcoreCanSwap(id) then
            for _ = 1, 6 do
                local pick = zoneTable(player:getZoneID()) and H.zoneDrop(player:getZoneID(), player:getMainLvl(), id) or H.pickFrom(pool, id)
                if not used[pick] then
                    id = pick
                    break
                end
            end
        end

        used[id] = true
        out[slot] = id
    end

    return out
end

-- The same for the game's own caskets, when casket_tweaks.lua is not loaded. The casket rolls its items the
-- first time it is opened, with xi.itemUtils.pickItemRandom; for a Randomized opener each roll is swapped for an
-- item of the area's pool before the casket shows them, so what you see is what you get.
-- (2026-12-23, datadecay, Altair: "Blue Chests are now Temporary Items") a blue casket of temporary items (loot type
-- 1, what "Blue caskets hold everyday items" off leaves in place since v0.5.6) is left alone: its rolls were swapped
-- too, so the area's Copper Ore came out as a temporary item you could hold one of.
local CASKET_TEMPORARY = 1
m:addOverride('xi.caskets.onTrigger', function(player, npc)
    if H.mode(player) ~= H.RANDOM or npc:getLocalVar('[caskets]ITEMS_SET') == 1 or
        npc:getLocalVar('[caskets]LOOT_TYPE') == CASKET_TEMPORARY or
        type(xi.itemUtils) ~= 'table' or type(xi.itemUtils.pickItemRandom) ~= 'function'
    then
        return super(player, npc)
    end

    local original = xi.itemUtils.pickItemRandom
    local pool     = zonePool(player:getZoneID())
    xi.itemUtils.pickItemRandom = function(...)
        local id = original(...)
        if type(id) == 'number' and id > 0 and HardcoreCanSwap(id) then
            return zoneTable(player:getZoneID()) and H.zoneDrop(player:getZoneID(), player:getMainLvl(), id) or H.pickFrom(pool, id)
        end

        return id
    end

    local ok, result = pcall(super, player, npc)
    xi.itemUtils.pickItemRandom = original
    if not ok then
        error(result)
    end

    return result
end)

-----------------------------------
-- Fated monsters (Randomized round 4, 2026-11-24; the user: "add fates mobs for random mode only")
-- When a Randomized character engages a normal monster (not an NM, not in a battlefield), 1 time in 50 Fate takes
-- it: it is renamed "Fated <name>", grows to the largest size, has half again its HP and hits 15% harder. Killed,
-- it always leaves a jackpot in the treasure pool (a rare item of the area at about its level, or an NM's item of
-- about its level), announced to the area, the hub and Stinkshell. It is a normal monster again when it respawns.
-- Other characters' fights never turn a monster Fated.
-----------------------------------
H.FATED_CHANCE = 2     -- in 100
H.FATED_HPP    = 50
H.FATED_ATTP   = 15
local FATED    = '[HC]Fated'

local function jackpotFor(mob)
    local level = mob:getMainLvl()
    -- half the time an NM's treasure of about its level, else one of the rarest things the area drops near its level
    if math.random(2) == 1 then
        local entries = nmEntries()
        if entries ~= nil then
            local fit = {}
            for _, e in ipairs(entries) do
                if math.abs((e.nm or 0) - level) <= H.NM_WINDOW and ((e.lvl or 0) == 0 or e.lvl <= level + H.LOOT_ABOVE) then
                    fit[#fit + 1] = e
                end
            end

            local pick = H.weightedPick(fit, 0)
            if pick then
                return pick
            end
        end
    end

    local entries = zoneTable(mob:getZoneID())
    if entries ~= nil and #entries > 0 then
        local fit = H.levelWindow(entries, level, H.LOOT_BELOW, H.LOOT_ABOVE) or entries
        -- the rarer, the likelier: weight 1 / rate
        local pick = H.weightedPick(fit, 0, function(e)
            return 1 / math.max(e.w or 1, 1)
        end)
        if pick then
            return pick
        end
    end

    local pool = zonePool(mob:getZoneID())
    return pool and #pool > 0 and pool[math.random(#pool)] or nil
end

local function unfate(mob)
    if mob:getLocalVar(FATED) == 0 then
        return
    end

    mob:setLocalVar(FATED, 0)
    pcall(function()
        mob:delMod(xi.mod.HPP, H.FATED_HPP)
        mob:delMod(xi.mod.ATTP, H.FATED_ATTP)
    end)
end

H.makeFated = function(player, mob)
    -- (2026-12-07, Furion) the packet name can carry underscores ("Savanna_Rarab"): the game shows them as spaces
    local name = string.gsub(mob:getPacketName() or mob:getName() or '', '_', ' ')
    mob:setLocalVar(FATED, player:getID())
    mob:addMod(xi.mod.HPP, H.FATED_HPP)
    mob:addMod(xi.mod.ATTP, H.FATED_ATTP)
    pcall(function()
        mob:updateHealth()
        mob:setHP(mob:getMaxHP())
    end)
    pcall(function()
        mob:setModelSize(3)
    end)
    mob:renameEntity(string.sub('Fated ' .. name, 1, 24), true)

    mob:addListener('DEATH', 'HC_FATED_DEATH', function(dead, killer)
        local ownerId = dead:getLocalVar(FATED)
        dead:renameEntity(name, true)
        pcall(function()
            dead:setModelSize(0)
        end)
        unfate(dead)
        dead:removeListener('HC_FATED_DEATH')
        dead:removeListener('HC_FATED_DESPAWN')

        local owner = GetPlayerByID(ownerId)
        if owner == nil or owner:getZoneID() ~= dead:getZoneID() then
            return
        end

        local itemId = jackpotFor(dead)
        if itemId == nil then
            return
        end

        H.jackpotItem = itemId
        pcall(function()
            owner:addTreasure(itemId, dead)
        end)
        H.jackpotItem = nil

        local okName, itemName = pcall(function()
            return GetItemByID(itemId):getName()
        end)
        itemName = okName and type(itemName) == 'string' and string.gsub(itemName, '_', ' ') or 'a treasure'
        tell(owner, string.format('Fate smiles on you: the Fated %s left %s!', name, itemName))
        announce(owner, string.format('Fate smiles on %s: a Fated %s left %s.', owner:getName(), name, itemName))
        writeOut('fated', owner, H.RANDOM, owner:getMainJob(), owner:getMainLvl(), itemName)
    end)

    -- left alive (it despawned, the fight was dropped and it walked home): a normal monster again
    mob:addListener('DESPAWN', 'HC_FATED_DESPAWN', function(gone)
        gone:renameEntity(name, true)
        pcall(function()
            gone:setModelSize(0)
        end)
        unfate(gone)
        gone:removeListener('HC_FATED_DEATH')
        gone:removeListener('HC_FATED_DESPAWN')
    end)

    tell(player, string.format('Fate has marked this %s! Defeat it for a jackpot.', name))
end

H.maybeFated = function(player, target)
    if target == nil or not target:isMob() or target:isNM() or not target:isAlive() or
        target:getLocalVar(FATED) ~= 0 or player:getBattlefield() ~= nil
    then
        return
    end

    if math.random(100) <= H.FATED_CHANCE then
        H.makeFated(player, target)
    end
end

H.watchFate = function(player)
    player:removeListener('HC_FATE_ENGAGE')
    player:addListener('ENGAGE', 'HC_FATE_ENGAGE', function(entity, target)
        if H.mode(entity) == H.RANDOM then
            pcall(H.maybeFated, entity, target)
        end
    end)
end

-----------------------------------
-- deaths
-----------------------------------
-- (2026-11-26, the user; Hasuko and Capt. Destro asked in #general) Mijin Gakure knocks its own user out by design, so
-- it does not count: no death counted, no Steel delevel, no Silver or permadeath end. The ability marks the character
-- just before it knocks them out; the death right after reads the mark once. A mark older than MIJIN_WINDOW seconds
-- is worth nothing, so it cannot be saved up for a later death.
local MIJIN_VAR    = '[HC]Mijin'
local MIJIN_WINDOW = 10

m:addOverride('xi.job_utils.ninja.useMijinGakure', function(player, target, ability, action)
    if player and player:isPC() then
        player:setLocalVar(MIJIN_VAR, os.time())
    end

    return super(player, target, ability, action)
end)

m:addOverride('xi.player.onPlayerDeath', function(player)
    super(player)

    local mode = H.mode(player)
    if mode == 0 or isBot(player) then
        return
    end

    -- (2026-12-21) a knock-out in a Ballista or Brenner match is part of the game: the match gets everyone up again and takes no
    -- experience, so it is no death for Steel, Silver or permadeath either. (isInConflict already says no here: falling
    -- takes the player off their side)
    local entry = player:getConflictEntry()
    if entry and entry:getConflict():isCombatEnabled() then
        tell(player, H.modeName(mode) .. ': a knock-out in a match does not count.')
        return
    end

    -- (2026-12-27, the user: the same as Ballista) defending Al Zahbi in Besieged
    if xi.siege and xi.siege.isDefending and xi.siege.isDefending(player) then
        tell(player, H.modeName(mode) .. ': a knock-out in Besieged does not count.')
        return
    end

    local mijin = player:getLocalVar(MIJIN_VAR)
    if mijin ~= 0 then
        player:setLocalVar(MIJIN_VAR, 0)
        if os.time() - mijin <= MIJIN_WINDOW then
            tell(player, H.modeName(mode) .. ': Mijin Gakure does not count as a knock-out.')
            return
        end
    end

    player:setCharVar(VAR_DEATHS, player:getCharVar(VAR_DEATHS) + 1)
    if mode == H.RANDOM and not H.permadeath(player) then
        return                                  -- not hardcore: a normal death
    end

    local job = player:getMainJob()
    local level = player:getJobLevel(job)
    local label = mode == H.RANDOM and 'Randomized, permadeath' or 'Silver'

    if (mode == H.STEEL or H.permadeath(player)) and H.jobSafe(player, job) then
        tell(player, string.format('%s: your %s reached %d, so it is safe. This knock-out costs you nothing.',
            mode == H.STEEL and 'Steel' or label, jobName(job), H.SAFE_LEVEL))
        return
    end

    if mode == H.STEEL then
        if level > 1 then
            player:setCharVar(VAR_RESET, 100 + job)
            tell(player, string.format('Steel: you were knocked out. Your %s goes back to level 1 when you get up.', jobName(job)))
            announce(player, string.format('%s (Steel) fell on %s at level %d. Back to level 1.', player:getName(), jobName(job), level))
            writeOut('delevel', player, mode, job, level, '')
            watchReset(player, 0)
        end
    elseif H.permadeath(player) then
        if player:getCharVar(VAR_DEAD) == 0 then
            local lasted = H.survivalText(survived(player))
            player:setCharVar(VAR_DEAD, os.time())
            announce(player, string.format('%s (' .. label .. ') has fallen. %s %d, hardcore for %s. Rest well.', player:getName(), jobName(job), level, lasted))
            writeOut('death', player, mode, job, level, lasted)
            tell(player, label .. ': your journey ends here. This character is locked and will be deleted in 7 days.')
            print(string.format('[hardcore] %s (' .. label .. ') died: %s %d, %s', player:getName(), jobName(job), level, lasted))
            player:timer(12000, function(entity)
                entity:leaveGame()
            end)
        end
    end
end)

-----------------------------------
-- milestones: every 10 levels on a job, once per job
-----------------------------------
m:addOverride('xi.player.onPlayerLevelUp', function(player)
    super(player)

    local mode = H.mode(player)
    if mode == 0 or isBot(player) then
        return
    end

    if mode == H.ERA then
        return                                  -- no milestone rewards: an Era character is sent nothing
    end

    if mode == H.RANDOM then
        pcall(H.randomGrants, player)          -- (and its milestones below, like the hardcore modes: round 4)
    end

    local job = player:getMainJob()
    local level = player:getJobLevel(job)
    if level >= H.SAFE_LEVEL and player:getCharVar(VAR_SAFE .. job) == 0 then
        player:setCharVar(VAR_SAFE .. job, 1)
        if mode == H.STEEL or H.permadeath(player) then
            tell(player, string.format('Your %s reached %d: it is safe now. A knock-out on it no longer costs you anything. Your other jobs are safe once they reach %d too.',
                jobName(job), H.SAFE_LEVEL, H.SAFE_LEVEL))
        end
    end
    local reached = math.min(H.MILESTONE_TOP, math.floor(level / H.MILESTONE_STEP) * H.MILESTONE_STEP)
    local paid = player:getCharVar(VAR_MS .. job)
    if reached < H.MILESTONE_STEP or reached <= paid then
        return
    end

    -- every milestone passed (a big jump pays each one it passed)
    local count = 0
    for at = paid + H.MILESTONE_STEP, reached, H.MILESTONE_STEP do
        if at >= H.MILESTONE_STEP then
            count = count + H.GIFTS[mode]
        end
    end

    player:setCharVar(VAR_MS .. job, reached)
    local sent = sendGifts(player, count)
    if sent < count then
        player:setCharVar(VAR_GIFTS, player:getCharVar(VAR_GIFTS) + count - sent)
    end

    tell(player, string.format('%s milestone: %s level %d! %d cosmetic reward%s sent to your delivery box.', H.modeName(mode), jobName(job), reached, count, count == 1 and '' or 's'))
    announce(player, string.format('%s (%s) reached level %d on %s.', player:getName(), H.modeName(mode), reached, jobName(job)))
    writeOut('milestone', player, mode, job, reached, '')
end)

-----------------------------------
-- the cosmetic pool: only the good ones (Claude's pick, 2026-11-23; every one is in the golden casket list, so its
-- model shows in game; see NOTE-casket-costume-models). Out of era is fine. Duplicates are avoided when possible.
-----------------------------------
local POOL =
{
    -- creature masques and suits
    10250, 10429,                 -- Moogle Suit, Moogle Masque
    23790, 23791,                 -- Adenium Masque, Adenium Suit
    23862, 23863,                 -- Boudox's Masque, Boudox's Suit
    23864, 23865,                 -- Magh Bihu's Masque, Magh Bihu's Suit
    25639, 25715,                 -- Korrigan Masque, Korrigan Suit
    25657, 25756,                 -- Wyrmking Masque, Wyrmking Suit
    26798, 26954,                 -- Behemoth Masque, Behemoth Suit
    26705, 27854,                 -- Mandragora Masque, Mandragora Suit
    27715, 27866,                 -- Goblin Masque, Goblin Suit
    27716, 27867,                 -- Green Moogle Masque, Green Moogle Suit
    27765, 27911,                 -- Chocobo Masque, Chocobo Suit
    25711,                        -- Botulus Suit
    -- famous heads
    23737, 24273, 26789,          -- Byakko Masque, Sobu Houou Kabuto, Shobuhouou Kabuto
    10384, 25645, 25672, 26707,   -- Cumulus Masque, Kupo Masque, Snoll Masque, Flan Masque
    26703, 25638, 26717, 26719,   -- Lycopodium Masque, Pachypodium Masque, Cait Sith Cap, Sheep Cap
    26738, 26788, 27717, 27726,   -- Leafkin Cap, Rabbit Cap, Worm Masque, She-Slime Hat
    27757, 25648, 25649, 25650,   -- Bomb Masque, Curmudgeon's Helmet, Gazer's Helmet, Retching Helmet
    25652, 25670, 25675, 25677,   -- Crab Cap, Rarab Cap, White Rarab Cap, Arthros Cap
    10447, 25586, 25604, 25632,   -- Pyracmon Cap, Kakai Cap, Buffalo Cap, Carbie Cap
    26693, 11500, 23731, 25585,   -- Morbol Cap, Chocobo Beret, Royal Chocobo Beret, Black Chocobo Cap
    23802, 23806, 15213, 13917,   -- Aucuba Crown, Vaquero Hat, Laurel Crown, Horror Head
    16075, 16076, 15178,          -- Witch Hat, Coven Hat, Dream Hat
    -- whole armour looks
    23812, 23813, 23814, 23815, 23816, -- Sapphire
    23817, 23818, 23819, 23820, 23821, -- Jadeite
    23822, 23823, 23824, 23825, 23826, -- Diamond
    23827, 23828, 23829, 23830, 23831, -- Emerald
    23832, 23833, 23834, 23835, 23836, -- Ruby
    23837, 23838, 23839, 23840, 23841, -- Apathy
    23842, 23843, 23844, 23845,        -- Rage
    23846, 23847, 23848, 23849, 23850, -- Cowardice
    23851, 23852, 23853, 23854, 23855, -- Envy
    23856, 23857, 23858, 23859, 23860, -- Arrogance
    23807, 23808, 23809,               -- Esthete's set
    25674, 26521, 25814, 25857, 25939, -- Ilm set
    27714, 27923, 28063,               -- Councilor's set (Mirth Masquette)
    26523, 25817,                      -- Delegate's set
    -- clothes worth showing off
    14519, 15752, 11355, 16378,        -- Dream Robe, Dream Boots, Dinner Jacket, Dinner Hose
    26517, 25755, 27872, 27873, 27902, -- Shadow Lord Shirt, Crustacean Shirt, the three Spriggan coats
}

local poolChecked = nil

H.cosmeticPool = function()
    if poolChecked then
        return poolChecked
    end

    -- keep only items this server knows (GetItemByID gives nil for an unknown id)
    poolChecked = {}
    for _, itemId in ipairs(POOL) do
        local known = true
        if type(GetItemByID) == 'function' then
            local ok, item = pcall(GetItemByID, itemId)
            known = ok and item ~= nil
        end

        if known then
            poolChecked[#poolChecked + 1] = itemId
        end
    end

    return poolChecked
end

-----------------------------------
-- squad gear: "Squad gets all gear" and "keep the item" never apply while a hardcore player is in this world
-- (a host's own switches; at home the hardcore profiles keep them off anyway)
-----------------------------------
local function hardcoreOnline()
    for id, mode in pairs(online) do
        if GetPlayerByID(id) ~= nil and mode <= 3 then
            return true
        end

        online[id] = nil
    end

    return false
end

m:addOverride('xi.server.onServerStart', function(...)
    -- (2026-11-30, Kroked: gm_command_tiers.lua:253 failed on an install with old files) a failing start step of another
    -- module no longer skips this one; theirs is logged
    local ok, result = pcall(super, ...)
    if not ok then
        print('[hardcore] a server-start step before the hardcore one failed: ' .. tostring(result))
        result = nil
    end
    -- (assigned through _G: inside an override, a plain global assignment lands in the override's own environment)
    if type(_G.squadAllGear) == 'function' then
        local allGear = _G.squadAllGear
        _G.squadAllGear = function(...)
            if hardcoreOnline() then
                return false
            end

            return allGear(...)
        end
    end

    if type(_G.squadKeepGear) == 'function' then
        local keepGear = _G.squadKeepGear
        _G.squadKeepGear = function(...)
            if hardcoreOnline() then
                return false
            end

            return keepGear(...)
        end
    end

    -- bot players never join a Steel or Silver party (the core refuses it too; this saves the bots the try)
    local function guard(fnName, playerArg)
        local original = _G[fnName]
        if type(original) ~= 'function' then
            return
        end

        _G[fnName] = function(...)
            local args = { ... }
            local target = args[playerArg]
            if type(target) == 'number' then
                target = GetPlayerByID(target)
            end

            if target ~= nil and type(target) ~= 'number' and H.mode(target) >= H.STEEL then
                return false
            end

            return original(...)
        end
    end

    -- (2026-12-10, Hurami: every mode may party with bot players now, recruits included) the guards are not set any
    -- more: the core lets a bot player into a Steel or Silver party (hardcoreutils.h isBotPlayer). They were:
    --   guard('BotJoinParty', 2)
    --   guard('BotInvite', 2)

    return result
end)

-----------------------------------
-- the hub: other worlds' lines (the launcher writes hardcore_in.txt: "<seq>|<text>")
-----------------------------------
local lastSeq = 0
local nextLook = 0

local function showIncoming()
    local handle = io.open(IN_FILE, 'r')
    if not handle then
        return
    end

    local lines = {}
    for line in handle:lines() do
        lines[#lines + 1] = line
    end

    handle:close()

    local newest = lastSeq
    for _, line in ipairs(lines) do
        local seq, text = line:match('^(%d+)|(.+)$')
        seq = tonumber(seq)
        if seq and seq > lastSeq and text then
            newest = math.max(newest, seq)
            if lastSeq > 0 then -- (the first look only notes where the file is: no replay of old lines)
                for id, _ in pairs(seen) do
                    local p = GetPlayerByID(id)
                    if p == nil then
                        seen[id] = nil
                    else
                        pcall(function()
                            p:printToArea(string.format('\129\154 %s \129\154', text), xi.msg.channel.SYSTEM_3, xi.msg.area.SYSTEM, '', false)
                        end)
                        break
                    end
                end
            end
        end
    end

    lastSeq = math.max(newest, lastSeq == 0 and 1 or lastSeq)
end

m:addOverride('xi.server.onTimeServerTick', function(...)
    local result = super(...)
    if H.isHub and os.time() >= nextLook then
        nextLook = os.time() + 10
        pcall(showIncoming)
    end

    return result
end)

-----------------------------------
-- the hcicons add-on (badges over hardcore characters' heads): it sends !hcicons when it arrives in an area, and gets
-- one hidden line back, "[HC-ICONS] !~own~Name=1,Other=3" (the add-on hides every line with [HC-ICONS] in it). A hardcore
-- character arriving later is told to the players there whose add-on asked: "[HC-ICONS] Name=2".
-- (2026-12-18) The shields beside names are letters of the game's name font of their own now, and this list is what
-- shows them: the server no longer lends the game's own marks to the modes (hardcoreutils::modeMarks). "~own~" at the
-- start of the list tells the add-on (1.9 and later) so; an older add-on reads past it. A Randomized character with
-- permadeath is listed as 5 (its own shield; it was the away mark before), everyone else by mode.
-----------------------------------
local ICON_MARK = '[HC-ICONS]'
local ICON_OWN  = '~own~'

-- what the add-on shows for this character: its mode, or 5 for a Randomized character with permadeath
local function iconMode(player)
    local mode = H.mode(player)
    if mode == H.RANDOM and H.permadeath(player) then
        return 5
    end

    if H.eraPlus(player) then
        return H.ERA_PLUS_ROW   -- (2026-12-18) 7: the Era+ shield (letter B8 in the name-marks plan)
    end

    return mode
end

local function zonePlayers(player)
    local ok, list = pcall(function()
        return player:getZone():getPlayers()
    end)
    return ok and type(list) == 'table' and list or {}
end

local iconsCommand = {}
iconsCommand.cmdprops = { permission = 0, parameters = '' }
iconsCommand.onTrigger = function(player)
    player:setLocalVar('HC_ICONS', 1)
    local parts = {}
    for _, other in pairs(zonePlayers(player)) do
        local mode = iconMode(other)
        if mode > 0 and other:getCharVar(VAR_DEAD) == 0 and other:getCharVar('[HC]Modded') == 0 then
            parts[#parts + 1] = other:getName() .. '=' .. mode
        end
    end

    player:printToPlayer(ICON_MARK .. ' !' .. ICON_OWN .. table.concat(parts, ','), xi.msg.channel.SYSTEM_3)
end

xi.module.registerCommand('hcicons', iconsCommand)

H.tellIcons = function(player)
    local mode = iconMode(player)
    -- (2026-12-14) played with mods on: no badge either. (2026-12-15) Era has its shield in the add-on (6)
    if mode == 0 or player:getCharVar('[HC]Modded') > 0 then
        return
    end

    for _, other in pairs(zonePlayers(player)) do
        if other:getID() ~= player:getID() and other:getLocalVar('HC_ICONS') == 1 then
            other:printToPlayer(string.format('%s %s=%d', ICON_MARK, player:getName(), mode), xi.msg.channel.SYSTEM_3)
        end
    end
end

-----------------------------------
-- !hardcore: your mode, deaths, milestones. GM: !hardcore restore <name> (a Silver character that died to a bug)
-----------------------------------
local command = {}
command.cmdprops = { permission = 0, parameters = 'ss' }
command.onTrigger = function(player, action, name)
    action = string.lower(action or '')

    if action == 'restore' then
        if player:getGMLevel() < 1 then
            tell(player, 'Only a GM can restore a fallen Silver character (the launcher\'s HARDCORE menu on the dev PC can too).')
            return
        end

        local target = name and GetPlayerByName(name) or nil
        if target == nil then
            tell(player, 'The character must be logged in to restore it here. Use the HARDCORE menu (dev PC) for one that is offline.')
            return
        end

        target:setCharVar(VAR_DEAD, 0)
        tell(player, target:getName() .. ' is restored.')
        return
    end

    local mode = H.mode(player)
    if mode == 0 then
        tell(player, 'This is not a hardcore character. New hardcore characters start from the launcher\'s HARDCORE menu.')
        return
    end

    local parts = {}
    for job = 1, #JOB_NAMES do
        local ms = player:getCharVar(VAR_MS .. job)
        if ms > 0 then
            parts[#parts + 1] = jobName(job) .. ' ' .. ms
        end
    end

    if mode == H.ERA then
        tell(player, string.format('%s for %s. Deaths: %d.', H.ERA_LABEL, H.survivalText(survived(player)), player:getCharVar(VAR_DEATHS)))
        return
    end

    tell(player, string.format('%s hardcore for %s. Deaths: %d.%s Milestones: %s.', H.modeName(mode), H.survivalText(survived(player)),
        player:getCharVar(VAR_DEATHS), mode == H.STEEL and string.format(' Jobs back to 1: %d.', player:getCharVar(VAR_RESETS)) or '',
        #parts > 0 and table.concat(parts, ', ') or 'none yet'))
end

xi.module.registerCommand('hardcore', command)

return m
