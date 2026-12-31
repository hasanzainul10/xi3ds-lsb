-----------------------------------
-- MAIN SETTINGS
-----------------------------------
-- All settings are attached to the `xi.settings` object. This is published globally, and be accessed from C++ and any script.
--
-- This file is concerned mainly with content, balance, and gameplay tweaking.
-----------------------------------

xi = xi or {}
xi.settings = xi.settings or {}

xi.settings.main =
{
    -- Server name (not longer than 15 characters)
    SERVER_NAME = 'Nameless',

    SERVER_MESSAGE =
        'Please visit https://github.com/LandSandBoat/server for the latest information on the project.\n' ..
        'Thank you, and we hope you enjoy sailing the sands!',

    -- Setting to lock content more accurately to the expansions defined below.
    -- This generally results in a more accurate presentation of your selected expansions,
    -- as well as a less confusing player experience for things that are disabled (things that are disabled are not loaded).
    -- This feature correlates to the content_tag column in the SQL files.
    RESTRICT_CONTENT = 0,

    -- Enable Expansion (1 = Enabled, 0 = Disabled)
    ENABLE_ROTZ      = 1,
    ENABLE_COP       = 1,
    ENABLE_TOAU      = 1,
    ENABLE_WOTG      = 1,
    ENABLE_ACP       = 1,
    ENABLE_AMK       = 1,
    ENABLE_ASA       = 1,
    ENABLE_ABYSSEA   = 1,
    ENABLE_SOA       = 1,
    ENABLE_ROV       = 1,
    ENABLE_TVR       = 1,
    ENABLE_VOIDWATCH = 1, -- Not an expansion, but has its own storyline. (Not Implemented)
    ENABLE_WOTG_NMS  = 0, -- (XI: Forever Offline) 1 = the recipes for the drops of the WotG-era NMs in older areas (content_tag WOTG_NMS). Keep it 1 whenever ENABLE_WOTG = 1 (the launcher does). The NMs: modules/init.txt custom/data/wotg_nms.
    -- (XI: Forever Offline, 2026-12-25) Optional jobs, each pair without its expansion (content tags sch_dnc and geo_run;
    -- modules/custom/data/optional_jobs). The launcher's switches write these. Keep them 0 for the 18 jobs of the era.
    ENABLE_SCH_DNC   = 0, -- 1 = Scholar and Dancer: their abilities, traits and spells up to level 75, for players and squad mates
    ENABLE_GEO_RUN   = 0, -- 1 = Geomancer and Rune Fencer: the same

    -- MOG HOUSE
    ENABLE_MOG_HOUSE_2F = 1, -- Enables Access to Mog House 2F / Mog Safe 2.
    ENABLE_MOG_GARDEN   = 0, -- Enables Access to Mog Garden, will send player to the area they entered from if disabled. (XI: Forever Offline, as Phoenix: out of era; was 1)

    -- FIELDS OF VALOR/Grounds of Valor settings
    ENABLE_FIELD_MANUALS  = 1, -- Enables Fields of Valor
    ENABLE_FIELD_SUPPORT  = 0, -- (XI: Forever Offline) 1 = the Field Manuals' Field Support (Regen, Refresh, Protect, Shell, Reraise, food...) can be bought with tabs. 0 = off, the era feel (modules/custom/lua/fov_no_buffs.lua).
    FOV_RETAIL_EXP        = 0, -- (XI: Forever Offline) 1 = a finished Fields/Grounds of Valor page gives its full experience reward, as on retail (x BOOK_EXP_RATE only when that is above 1), not capped to one era kill. 0 = the era cap (modules/custom/lua/fov_no_buffs.lua). Iron, Steel and Silver keep the cap.
    ENABLE_GROUNDS_TOMES  = 1, -- Enables Grounds of Valor
    ENABLE_SURVIVAL_GUIDE = 1, -- Enables Survival Guides (Not Implemented)
    REGIME_WAIT           = 1, -- Make people wait till 00:00 game time as in retail. If it's 0, there is no wait time.
    FOV_REWARD_ALLIANCE   = 0, -- Allow Fields of Valor rewards while being a member of an alliance. (default retail behavior: 0)
    GOV_REWARD_ALLIANCE   = 1, -- Allow Grounds of Valor rewards while being a member of an alliance. (default retail behavior: 1)

    -- Daily points / Gobbie mystery box.
    ENABLE_DAILY_TALLY = 1,  -- Allows acquisition of daily points for gobbie mystery box.
    DAILY_TALLY_AMOUNT = 10,
    DAILY_TALLY_LIMIT  = 50000,
    GOBBIE_BOX_MIN_AGE = 45, -- Minimum character age in days before a character can sign up for Gobbie Mystery Box

    -- A.M.A.N.
    ASSIST_CHANNEL_ENABLED            = true, -- Enable Assist Channel
    ASSIST_CHANNEL_MEMBERSHIP_LENGTH  = 240,  -- How long returnees and new players will have access to the assist channel, in playtime hours.
    ASSIST_CHANNEL_RETURNEE_LOGIN_GAP =  48,  -- How many days must have elapsed before returnees are added to the assist channel.

    -- A.M.A.N. Trove
    ENABLE_AMAN_TROVE = 1, -- Enables Greyson, the Mars and Venus Orb battlefields and their monthly records.

    -- Records of Eminence
    ENABLE_ROE            = 0, -- Enable Records of Eminence (XI: Forever Offline, as Phoenix: out of era; was 1)
    ENABLE_ROE_TIMED      = 1, -- Enable 4-hour timed records
    ENABLE_EXCHANGE_LIMIT = 1, -- Enable Maximum limit of sparks spent per Week (default retail behavior: 1)

    WEEKLY_EXCHANGE_LIMIT = 100000, -- Maximum amount of sparks/accolades that can be spent per week (default retail value: 100000)

    -- Currency Caps (Change at your own risk!)
    CAP_CURRENCY_ACCOLADES = 99999,
    CAP_CURRENCY_BALLISTA  = 2000,
    CAP_CURRENCY_SPARKS    = 99999,
    CAP_CURRENCY_VALOR     = 50000,

    -- Magian Trials
    ENABLE_MAGIAN_TRIALS = 0, -- (XI: Forever Offline, as Phoenix: out of era; was 1)

    -- VoidWalker
    ENABLE_VOIDWALKER = 1,

    -- Moblin Maze Mongers
    ENABLE_MMM = 0,

    -- Monstrosity
    ENABLE_MONSTROSITY = 0, -- (XI: Forever Offline, as Phoenix: out of era; was 1)

    -- TREASURE CASKETS
    -- Retail droprate = 0.1 (10%) with no other effects active
    -- Set to 0 to disable caskets.
    -- max is clamped to 1.0 (100%)
    CASKET_DROP_RATE = 0.1,

    -- Abyssea lights
    -- certain mobs that reduces the drop rate automatically depending on the light.
    -- pearl light is a dramaticly lower drop rate.
    -- min is 0 max is 100 (1 = 1%)
    ABYSSEA_LIGHTS_DROP_RATE = 80,

    -- This bonus will be added to players lights apon entering abyssea, it is mainly used during events
    -- recomended amount 0 - 100, some lights will cap at 255 while others are less, these are capped automatically
    ABYSSEA_BONUSLIGHT_AMOUNT = 0,

    -- CHARACTER CONFIG
    INITIAL_LEVEL_CAP              = 50,  -- The initial level cap for new players.  There seems to be a hardcap of 255.
    MAX_LEVEL                      = 99,  -- Level max of the server, lowers the attainable cap by disabling Limit Break quests.
    NORMAL_MOB_MAX_LEVEL_RANGE_MIN = 0,   -- Lower Bound of Max Level Range for Normal Mobs (0 = Uncapped)
    NORMAL_MOB_MAX_LEVEL_RANGE_MAX = 0,   -- Upper Bound of Max Level Range for Normal Mobs (0 = Uncapped)
    START_GIL                      = 10,  -- Amount of gil given to newly created characters.
    START_INVENTORY                = 30,  -- Starting inventory and satchel size.  Ignores values < 30.  Do not set above 80!
    NEW_CHARACTER_CUTSCENE         = 1,   -- Set to 1 to enable opening cutscenes, 0 to disable.
    NEW_ADVENTURER_PLAYTIME_LIMIT  = 240, -- Hours played before the New Adventurer icon is removed. 240 for retail, 10 for pre-TVR.
    SUBJOB_QUEST_LEVEL             = 18,  -- Minimum level to accept either subjob quest.  Set to 0 to start the game with subjobs unlocked.
    ADVANCED_JOB_LEVEL             = 30,  -- Minimum level to accept advanced job quests.  Set to 0 to start the game with advanced jobs.
    ALL_MAPS                       = 0,   -- Set to 1 to give starting characters all the maps.
    UNLOCK_OUTPOST_WARPS           = 0,   -- Set to 1 to give starting characters all outpost warps.  2 to add Tu'Lia and Tavnazia.

    SHOP_PRICE          = 1.000, -- Multiplies prices in NPC shops.
    NPC_SELL_RATE       = 1.000, -- (XI: Forever Offline) Multiplies the gil NPC shops pay for your items. 1 = retail. Iron/Steel/Silver characters always get 1 (modules/custom/late/npc_sell_rate.lua).
    GIL_RATE            = 1.000, -- Multiplies gil earned from quests.  Won't always display in game.
    AH_PRICE_RATE       = 1.000, -- XI: Forever Offline: auction house prices (the simulator's listings and bot players' sales). 1 = as they are.
    AH_OUT_OF_ERA       = 0,     -- XI: Forever Offline: 1 = the auction house simulator also stocks items newer than the era (ah_sim.py reads it from the launcher's rates.json).
    BOT_AH_SHOPPING     = 1,     -- XI: Forever Offline: 1 = bot players buy gear and craft materials from real auction house listings first (yours too), 0 = as before (modules/custom/lua/bots_economy.lua).
    BOT_AH_ONLY         = 0,     -- XI: Forever Offline: 1 = bot players buy only what is really for sale (listings and NPC shops).
    BOT_BUY_RATE        = 1.000, -- XI: Forever Offline: how often and how much bot players buy on the auction house (0-5).
    BOT_PAY_RATE        = 1.000, -- XI: Forever Offline: how much over the usual price bot players accept (0.5-3).
    BOT_LIST_RATE       = 1.000, -- XI: Forever Offline: how many listings each bot player puts up (0-5; 0 = none).
    BOT_ASK_RATE        = 1.000, -- XI: Forever Offline: what bot players ask for their own listings (0.5-3).
    FAME_RATE           = 1.000, -- XI: Forever Offline: multiplies fame earned from quests and other rewards.
    BAYLD_RATE          = 1.000, -- Multiples bayld earned from quests.
    -- Note: EXP rates are also influenced by conf setting
    EXP_RATE            = 1.000, -- Multiplies exp from script (except FoV/GoV).
    BOOK_EXP_RATE       = 1.000, -- Multiplies exp from FoV/GoV book pages.
    TABS_RATE           = 1.000, -- Multiplies tabs earned from fov.
    ROE_EXP_RATE        = 1.000, -- Multiplies exp earned from records of eminence.
    SPARKS_RATE         = 1.000, -- Multiplies sparks earned from records of eminence.
    CURE_POWER          = 1.000, -- Multiplies amount healed from Healing Magic, including the relevant Blue Magic.
    ELEMENTAL_POWER     = 1.000, -- Multiplies damage dealt by Elemental and non-drain Dark Magic.
    DIVINE_POWER        = 1.000, -- Multiplies damage dealt by Divine Magic.
    NINJUTSU_POWER      = 1.000, -- Multiplies damage dealt by Ninjutsu Magic.
    BLUE_POWER          = 1.000, -- Multiplies damage dealt by Blue Magic.
    DARK_POWER          = 1.000, -- Multiplies amount drained by Dark Magic.
    ITEM_POWER          = 1.000, -- Multiplies the effect of items such as Potions and Ethers.
    WEAPON_SKILL_POWER  = 1.000, -- Multiplies damage dealt by Weapon Skills.
    DELAY_REDUCTION_CAP = 0.80,  -- Set the cap for melee swing haste effect. (0.80 = 80% retail delay reduction max, 0.93 = 93% ToAU delay reduction max)

    -- When true, use 8 + Blue magic skill + STR*ONE_HAND_MAIN_HAND_STR_ATTACK_MULTIPLIER for base attack (before blue magic merits) instead of current retail's "fetch main hand weapon attack" style
    -- see xi.spells.blue.getBlueMagicBaseAttack
    BLUE_SKILL_IS_BLUE_ATTACK = false,

    -- STR:ATT/RATT ratios. For players only. Mobs are hardcoded to 0.5
    TWO_HANDED_STR_ATTACK_MULTIPLIER         = 0.5,  -- 1.0: 1 STR = 1 Attack. This has been 0.5 and 0.75 in previous eras (XI: Forever Offline, as Phoenix: 0.5 for 1H and 2H; was 1.0)
    HAND_TO_HAND_STR_ATTACK_MULTIPLIER       = 0.5,  -- 1.0: 1 STR = 1 Attack. This has been 0.5 and 0.625 in previous eras. (XI: Forever Offline, as Phoenix: 0.5 for 1H and 2H; was 1.0)
    ONE_HAND_MAIN_HAND_STR_ATTACK_MULTIPLIER = 0.5, -- 0.75: 1 STR = 0.75 Attack. This has been 0.5 in previous eras. (XI: Forever Offline, as Phoenix: 0.5 for 1H and 2H; was 0.75)
    ONE_HAND_OFF_HAND_STR_ATTACK_MULTIPLIER  = 0.5,  -- 0.5: 1 STR = 0.5 Attack. This has always been 0.5 but is provided anyway.
    RANGED_STR_ATTACK_MULTIPLIER             = 0.5,  -- 1.0: 1 STR = 1.0 Ranged Attack. This has been 0.5 and 0.75 in previous eras. (XI: Forever Offline, as Phoenix: 0.5 for 1H and 2H; was 1.0)

    -- DEX:ACC ratios. For players only. Mobs are hardcoded to 0.5
    TWO_HANDED_DEX_ACCURACY_MULTIPLIER         = 0.5, -- 0.75: 1 DEX = 0.75 Accuracy. This has been 0.5 and 0.75 in previous eras (XI: Forever Offline, as Phoenix: 0.5 for 1H and 2H; was 0.75)
    HAND_TO_HAND_DEX_ACCURACY_MULTIPLIER       = 0.5, -- 0.75: 1 DEX = 0.75 Accuracy. This has been 0.5 in previous eras. (XI: Forever Offline, as Phoenix: 0.5 for 1H and 2H; was 0.75)
    ONE_HAND_MAIN_HAND_DEX_ACCURACY_MULTIPLIER = 0.5, -- 0.75: 1 DEX = 0.75 Accuracy. This has been 0.5 in previous eras. (XI: Forever Offline, as Phoenix: 0.5 for 1H and 2H; was 0.75)
    ONE_HAND_OFF_HAND_DEX_ACCURACY_MULTIPLIER  = 0.5, -- 0.75: 1 DEX = 0.75 Accuracy. This has been 0.5 in previous eras. (XI: Forever Offline, as Phoenix: 0.5 for 1H and 2H; was 0.75)

    -- AGI:RACC ratio. Mobs are hardcoded to 0.5
    RANGED_AGI_ACCURACY_MULTIPLIER = 0.5, -- 0.75: 1 AGI = 0.75 Ranged Accuracy. This has been 0.5 in previous eras. (XI: Forever Offline: the era value; was 0.75)

    -- VIT:DEF ratio. Applies to everything but mobs and charmed mobs. Those are hardcoded to 0.5.
    PLAYER_ALLIES_VIT_DEF_MULTIPLIER = 0.5, -- 1.5: 1 VIT = 1.5 DEF. This has been 0.5 in previous eras. (XI: Forever Offline: the era value; was 1.5)

    -- Ranged Attack Free Phase Delay (in milliseconds) - The delay before a ranged attack can be executed after the player puts away their weapon. Default is 500 milliseconds. (Use 1200 for pre-2012 setting)
    RANGED_ATTACK_FREE_PHASE_DELAY = 1200, -- (XI: Forever Offline: the era value, pre-2012 ranged delay; was 500)

    USE_ADOULIN_WEAPON_SKILL_CHANGES = false,  -- true/false. Change to toggle new Adoulin weapon skill damage calculations (XI: Forever Offline: the era value, no 2013 weapon skill changes; was true)
    ENABLE_IMMUNOBREAK               = false,  -- true/false. Allow/Disallow immunobreaks to happen. (XI: Forever Offline: the era value, immunobreaks came in 2016; was true)
    ENABLE_SMN_MAGIC_CAST_TIME_MERIT = true,  -- true/false. If false, the Summoning Magic Casting Time merit has no effect on cast time (pre-2012 behavior).

    -- TRUSTS
    ENABLE_TRUST_CASTING           = 0, -- (XI: Forever Offline, 2026-12-21) off: regular Trusts are unavailable; squad mates are V2 characters, not Trusts
    ENABLE_TRUST_QUESTS            = 1,
    ENABLE_TRUST_CUSTOM_ENGAGEMENT = 0,

    ENABLE_LIMITED_TIME_TRUST = 0, -- 0 = disabled, 1 = Cornelia, 2 = Matsui-P, will get automatically added to players trust list if the player has a trust permit KI.

    ENABLE_TRUST_ALTER_EGO_EXTRAVAGANZA          = 0, -- 0 = disabled, 1 = summer/ny, 2 = spring/autumn, 3 = both
    ENABLE_TRUST_ALTER_EGO_EXTRAVAGANZA_ANNOUNCE = 0, -- 0 = disabled, 1 = add announcement to player login
    ENABLE_TRUST_ALTER_EGO_EXPO                  = 0, -- 0 = disabled, 1 = expo - HPP/MPP/Status Resistance, 2 = expo plus (not implemented)
    ENABLE_TRUST_ALTER_EGO_EXPO_ANNOUNCE         = 0, -- 0 = disabled, 1 = add announcement to player login

    TRUST_ALTER_EGO_EXTRAVAGANZA_MESSAGE =
        '\n \n' .. -- The space between these newlines is intentional
        '\129\153\129\154 The Alter Ego Extravaganza Campaign is active! \129\154\129\153\n' ..
        'This is an excellent time to fill out your roster of Trusts!',

    TRUST_ALTER_EGO_EXPO_MESSAGE =
        '\n \n' .. -- The space between these newlines is intentional
        '\129\153\129\154 The Alter Ego Expo Campaign is active! \129\154\129\153\n' ..
        'Trusts gain the benefits of Increased HP, MP, and Status Resistances!',

    ENABLE_HELM_WAIT        = false, -- Enforces a 3 second wait between HELM gathering attempts.

    HEALING_TP_CHANGE       = -100, -- Change in TP for each healing tick. Default is -100

    -- SE implemented coffer/chest illusion time in order to prevent coffer farming. No-one in the same area can open a chest or coffer for loot (gil, gems & items)
    -- till a random time between MIN_ILLSION_TIME and MAX_ILLUSION_TIME. During this time players can loot keyitem and item related to quests (AF, maps... etc.)
    COFFER_MAX_ILLUSION_TIME = 3600,  -- 1 hour
    COFFER_MIN_ILLUSION_TIME =  900,  -- 15 minutes
    CHEST_MAX_ILLUSION_TIME  = 3600,  -- 1 hour
    CHEST_MIN_ILLUSION_TIME  =  900,  -- 15 minutes

    -- Multiplier to NM lottery spawn chance. (Default 1.0) eg. 0 = disable lottery spawns. -1 for always 100% chance.
    NM_LOTTERY_CHANCE = 1.0,
    -- Multiplier to NM lottery cooldown time (Default 1.0) eg. 2.0 = twice as long. 0 = no cooldowns.
    NM_LOTTERY_COOLDOWN = 1.0,
    NM_TIMED_RESPAWN = 1.0, -- (XI: Forever Offline) a notorious monster's own respawn wait times this: 1 = retail (the era), 0.1 = a tenth (never under a minute). lua_base_entity.cpp setRespawnTime
    MOB_RESPAWN_RATE = 1.0, -- (XI: Forever Offline) a regular monster's respawn wait times this: 1 = the era, 0.5 = half (never under 30 seconds). Notorious monsters use NM_TIMED_RESPAWN. src/map/spawn_handler.cpp
    BOUNTY_HUNTERS = 1, -- (XI: Forever Offline) 1 = on (the era, 2007), 0 = no Goblin Bounty Hunters in the world. !bountyhunters changes it in game; the last change wins. modules/custom/lua/bounty_hunters.lua

    -- XI: Forever Offline, Tetra Master (modules/custom/lua/tetramaster.lua): multipliers on the chances and prices in
    -- modules/custom/lua/tetramaster_data.lua. 1.0 = as that file says, 0 = none. Set from the launcher (Rules > Tetra Master).
    TM_CARD_DROP_RATE   = 1.0, -- cards from monsters and notorious monsters
    TM_CASKET_CARD_RATE = 1.0, -- cards from treasure caskets
    TM_GIL_RATE         = 1.0, -- gil for winning a match
    TM_PRICE_RATE       = 1.0, -- what card traders charge

    -- GARRISON SETTINGS
    ENABLE_GARRISON        = true,  -- If true, enables garrison functionality
    GARRISON_LOCKOUT       = 1800,  -- Time in seconds before a new garrison can be started (default: 1800)
    GARRISON_TIME_LIMIT    = 1800,  -- Time in seconds before lose ongoing garrison (default: 1800)
    GARRISON_ONCE_PER_WEEK = true,  -- Set to false to bypass the limit of one garrison per Conquest Tally Week.
    GARRISON_PARTY_LIMIT   = 18,    -- Set to max party members you want to do garrison (default: 18).
    GARRISON_NATION_BYPASS = false, -- Set to true to bypass the nation requirement.
    GARRISON_RANK          = 2,     -- Set to minumum Nation Rank to start Garrison (default: 2).

    -- BALLISTA SETTINGS
    ENABLE_BALLISTA = true, -- If true, enables Conflict (Ballista) matches

    -- DYNAMIS SETTINGS
    BETWEEN_2DYNA_WAIT_TIME     = 24,       -- Hours before player can re-enter Dynamis. Default is 1 Earthday (24 hours).
    DYNAMIS_LOCKOUT             = 1,        -- (XI: Forever Offline) 1 = the 72-hour wait between Dynamis runs (as Phoenix). 0 = no wait (modules/custom/late/dynamis_lockout_toggle.lua).
    DYNA_MIDNIGHT_RESET         = true,     -- If true, makes the wait time count by number of server midnights instead of full 24 hour intervals
    DYNA_LEVEL_MIN              = 65,       -- Level min for entering in Dynamis
    TIMELESS_HOURGLASS_COST     = 500000,   -- Refund for the timeless hourglass for Dynamis.
    PRISMATIC_HOURGLASS_COST    = 50000,    -- Cost of the prismatic hourglass for Dynamis.
    CURRENCY_EXCHANGE_RATE      = 100,      -- X Tier 1 ancient currency -> 1 Tier 2, and so on. Certain values may conflict with shop items. Not designed to exceed 198.
    ENABLE_EXCHANGE_100S_TO_1S  = false,    -- true/false. Allow exchange of 100s to 1s, like you can with 10Ks to 100s.
    RELIC_2ND_UPGRADE_WAIT_TIME = 7200,     -- Wait time for 2nd relic upgrade (stage 2 -> stage 3) in seconds. 7200s = 2 hours.
    RELIC_3RD_UPGRADE_WAIT_TIME = 3600,     -- Wait time for 3rd relic upgrade (stage 3 -> stage 4) in seconds. 3600s = 1 hour.
    FREE_COP_DYNAMIS            = 0,        -- Authorize player to entering inside COP Dynamis without completing COP mission (1 = enable 0 = disable)

    -- LIMBUS SETTINGS
    COSMO_CLEANSE_BASE_COST     = 30000,    -- Base gil cost for a Cosmo Cleanse from Sagheera (XI: Forever Offline, as Phoenix: Limbus entry 30,000 gil; was 15000)
    COSMO_CLEANSE_WAIT_HOURS    = 71,       -- (XI: Forever Offline, as Phoenix) hours between two Cosmo Cleanses, so one Limbus entry every 71 hours. Upstream: 20. Rhapsody in Mauve still makes it 1 hour.

    -- (XI: Forever Offline, as Phoenix) Level Sync: less experience when your own level is more than 10 above the sync target.
    -- Tenths of a percent per level of the difference, once past 10 levels (15 = 1.5%: 11 levels = 16%, 20 levels = 30%), at most 50%. 0 = none.
    -- Applied by modules/custom/late/level_sync_penalty_offline.lua regardless of the population.
    LEVEL_SYNC_EXP_PENALTY      = 15,

    -- QUEST/MISSION SPECIFIC SETTINGS
    AF1_QUEST_LEVEL = 40,    -- Minimum level to start AF1 quest
    AF2_QUEST_LEVEL = 50,    -- Minimum level to start AF2 quest
    AF3_QUEST_LEVEL = 50,    -- Minimum level to start AF3 quest
    OLDSCHOOL_G1    = false, -- Set to true to require farming Exoray Mold, Bombd Coal, and Ancient Papyrus drops instead of allowing key item method.
    OLDSCHOOL_G2    = false, -- Set true to require the NMs for 'Atop the Highest Mountains' be dead to get KI like before SE changed it.
    FRIGICITE_TIME  = 30,    -- When OLDSCHOOL_G2 is enabled, this is the time (in seconds) you have from killing Boreal NMs to click the '???' target.
    ASSAULT_MINIMUM = 1,     -- Minimum amount of people needed to start an assault mission. TOAU era is 3, Default is 1.
    ASSAULT_POINT_RATE = 1.0, -- XI: Forever Offline: multiplies the Assault points and promotion (rank) points an Assault gives (1 = retail).

    -- SPELL SPECIFIC SETTINGS
    STONESKIN_CAP                   = 350,   -- Soft cap for hp absorbed by stoneskin
    SNEAK_INVIS_DURATION_MULTIPLIER = 1,     -- multiplies duration of sneak, invis, deodorize to reduce player torture. 1 = retail behavior.
    USE_OLD_CURE_FORMULA            = true, -- true/false. if true, uses older cure formula (3*MND + VIT + 3*(healing skill/5)) // cure 6 will use the newer formula
    USE_OLD_MAGIC_DAMAGE            = false, -- true/false. if true, uses older magic damage formulas
    USE_OLD_COUNTERSTANCE           = false, -- true/false. if true, Counterstance DEF = 1 + VIT/2 (+ Minne); gear/Protect ignored

    -- CELEBRATIONS
    EXPLORER_MOOGLE_LV              = 10, -- Enables Explorer Moogle teleports and sets required level. Zero to disable.
    HALLOWEEN_2005                  = 0,  -- Set to 1 to Enable the 2005 version of Harvest Festival, will start on Oct. 20 and end Nov. 1.
    HALLOWEEN_YEAR_ROUND            = 0,  -- Set to 1 to have Harvest Festival initialize outside of normal times.
    NEW_YEAR_YEAR                   = 0,  -- Set to 2007 to run the 2007 New Year event from Jan. 1 00:00 JST to Jan. 15 17:00 JST. Requires the new_year_2007 module.
    NEW_YEAR_YEAR_ROUND             = 0,  -- Set to 1 with NEW_YEAR_YEAR = 2007 to run the New Year event outside its dates.
    EGG_HUNT                        =
    {
        START                       = { DAY = 6,  MONTH = 4 },
        FINISH                      = { DAY = 17, MONTH = 4 },

        -- Phoenix's default era is 2005 (every year below false).
        -- XI: Forever Offline (2026-12-17, the owner): every year's additions are on, out of era ones included
        -- ("more items, I am OK with them being out of era").
        ERA_2006 = true,  -- Orphic Egg
        ERA_2007 = true,  -- Jeweled Egg and Egg Helm
        ERA_2008 = true,  -- Tier 2 nation eggs, allows trading Hard-Boiled Eggs
        ERA_2009 = true,  -- Egg Buffet set
        -- 2009, 2010, 2011 and 2012 are identical
        ERA_2013 = true,  -- Prinseggstarta
        ERA_2014 = true,  -- Hatchling Shield, Copse Candy, Cracker
        ERA_2015 = true,  -- Rabbit Cap, show Rabbit Cap wearing NPCs
        ERA_2018 = true,  -- Allows trading Sairui-Ran x99 and Imperial Egg
        ERA_2019 = true,  -- Allows trading Apkallu Egg

        -- Consolation prizes for repeating combinations where
        -- the player has already received the relevant reward
        MINOR_REWARDS = true,

        -- Set custom combinations, eg. WORD = 12345
        -- Where WORD  is an arrangement of lettered eggs
        -- Where 12345 is the itemID for the reward
        BONUS_WORDS =
        {
            -- WORD = 12345,
        },
    },

    -- Login Campaign (Set to 0 if you don't want to run a Login Campaign)
    -- Please visit scripts/globals/events/login_campaign.lua for assigning the correct campaign dates.
    ENABLE_LOGIN_CAMPAIGN = 0,

    -- Strange Happenings in Vana'Diel
    ENABLE_STRANGE_HAPPENINGS = 0,

    -- FISH RANKING CONTEST
    -- Set to false to require manual progression of contest
    AUTO_FISHING_CONTEST = true,
    MAX_FAKE_ENTRIES     = 15,

    -- NYZUL
    NYZUL_ENABLED        = false, -- true/false. Enable Nyzul Isle content and functionality.
    RUNIC_DISK_SAVE      = true,  -- Allow anyone participating in Nyzul to save progress. Set to false so only initiator can save progress.
    ENABLE_NYZUL_CASKETS = true,  -- Enable Treasure casket pops from NMs.
    ENABLE_VIGIL_DROPS   = true,  -- Enable Vigil Weapon drops from NMs.
    ACTIVATE_LAMP_TIME   = 6000,  -- Time in miliseconds for lamps to stay lit. TODO: Get retail confirmation.

    -- CHOCOBO RAISING
    -- GMs open the developer debug menu on the chocobo next to each VCS trainer.
    ENABLE_CHOCOBO_RAISING = true,  -- true/false. Enable Chocobo Raising features.
    DEBUG_CHOCOBO_RAISING  = false, -- true/false. Enable verbose debug logging for Chocobo Raising (visible by players).

    -- CHOCOBO RACING
    ENABLE_CHOCOBO_RACING = true, -- true/false. Enable Chocobo Racing features.

    -- SYNERGY (HEAVILY-IN-DEVELOPMENT, USE AT YOUR OWN RISK)
    ENABLE_SYNERGY = false, -- true/false. Enable Synergy features.

    -- MISC
    RIVERNE_PORTERS              = 120,   -- Time in seconds that Unstable Displacements in Cape Riverne stay open after trading a scale.
    LANTERNS_STAY_LIT            = 1200,  -- time in seconds that lanterns in the Den of Rancor stay lit.
    ENABLE_COP_ZONE_CAP          = 0,     -- Enable or disable lvl cap
    ALLOW_MULTIPLE_EXP_RINGS     = 0,     -- Set to 1 to remove ownership restrictions on the Chariot/Empress/Emperor Band trio.
    BYPASS_EXP_RING_ONE_PER_WEEK = 0,     -- Set to 1 to bypass the limit of one ring per Conquest Tally Week.
    NUMBER_OF_DM_EARRINGS        = 1,     -- Number of earrings players can simultaneously own from Divine Might before scripts start blocking them (Default: 1)
    HOMEPOINT_TELEPORT           = 1,     -- Enables the homepoint teleport system
    AF_UPGRADE_MIDNIGHT          = 0,     -- (XI: Forever Offline, 2026-12-08, Phenomffxi) 1 = Sagheera's AF and relic armor +1 is ready at the next Vana'diel midnight. 0 = after the next weekly conquest tally, as on Phoenix (the default).
    JEUNO_OP_WARP                = 0,     -- (XI: Forever Offline) 1 = an Outpost Warper by Home Point #1 in Lower Jeuno sends you to outposts you have opened, for the usual fee. 0 = none (the era, the default). custom/late/op_warp_jeuno.lua
    DIG_FATIGUE                  = 100,   -- Allowed succesful digs per day. Set to 0 to disable Dig Fatigue
    ENM_COOLDOWN                 = 120,   -- Number of hours before a player can obtain same KI for ENMs (default: 5 days)
    FORCE_SPAWN_QM_RESET_TIME    = 300,   -- Number of seconds the ??? remains hidden for after the despawning of the mob it force spawns.
    QM_RESPAWN_CAP               = 300,   -- (XI: Forever Offline, as Phoenix) the longest a ??? that pops a monster stays hidden, in seconds (5 minutes). 0 = each ??? keeps its own wait.
    EQUIP_FROM_OTHER_CONTAINERS  = false, -- true/false. Allows equipping items from Mog Satchel, Sack, and Case. Only possible with the use of client addons.
    REGIME_REWARD_THRESHOLD      = 15,    -- If the player is more than N levels below the minimum suggested range, do not award experience.
    PERSIST_SEAL_TIMERS          = false, -- Persist seal (Beastmen/Kindred) recast timers across zone changes and logout.
    GUILD_SHOP_HOLIDAYS          = false, -- true/false. Close each guild shop on its weekly holiday.
    ENABLE_COSMETIC_WARDROBE     = false, -- true/false. Mog Wardrobe 8 opens at 80 slots and only accepts the cosmetic item list. Requires the cosmetic_wardrobe modules.
    GUILD_SHOP_PERSISTENCE       = false, -- true/false. Guild shop stock and prices survive server restarts. Requires the guild_shop_persistence module.

    -- XI: FOREVER OFFLINE COMFORTS (2026-11-22; off = the era; modules/custom/late/comforts.lua)
    CASKET_SHOW_CODE             = 0,     -- 1 = on, 0 = off (the era). A locked treasure casket tells you its combination when you examine it.
    BLUE_CASKET_ITEMS            = 0,     -- (2026-12-21) 1 = on, 0 = off (the era). On: blue caskets hold everyday items (casket_tweaks.lua). Off: the area's temporary items, as retail.
    LEVEL_CAPS_OFF               = 0,     -- 1 = on, 0 = off (the era). Level caps on fights and areas do not lower your level (not for Hardcore, Randomized or Era characters).
    SIGNET_NEVER_EXPIRES         = 0,     -- 1 = on, 0 = off (the era). Signet, Sanction and Sigil stay until another one replaces them (not for Hardcore, Randomized or Era characters).
    LINK_CONCIERGE_AGE_REQ       = 0,     -- days a character must be old before it can list its linkshell with a Linkshell Concierge (Phoenix: 45). 0 = at once (2026-12-17, the owner). The concierge's own text still says 45.
    TRADEABLE_DROPS              = 0,     -- 1 = on, 0 = off (as before). A drop that was later made Rare/Ex comes as its tradeable original (Bounding Boots -> Leaping Boots).
    HELM_REMEDY                  = 0,     -- 1 = on, 0 = off (the era). Fitting monsters can drop one extra mining, logging, harvesting, excavation, digging, gardening or fishing item (no real fish; not for Hardcore, Randomized or Era characters). modules/custom/late/helm_remedy.lua
    HELM_SKILLS                  = 1,     -- 1 = on, 0 = off (the era). Mining, logging, harvesting and excavation become skills from 0 to 100: areas ask for a skill, more items unlock as it grows, 14 more areas get gathering points, and finds earn points for a shop in Lower Jeuno (not for bot players or for Hardcore, Randomized or Era characters). !helm shows them. modules/custom/late/helm_skills.lua
    HELM_SKILL_RATE              = 1.000, -- Multiplies the HELM skill gained from each skill-up (2 = twice as fast). Only with HELM_SKILLS on.
    HELM_CLUSTER_RATE            = 1.000, -- Multiplies the chance that a HELM find brings a cluster (1 = 2.5% for each of the skill's two kinds, 0 = none). Only with HELM_SKILLS on.
    GUILD_SHOPS_ALWAYS_STOCKED   = 0,     -- 1 = on, 0 = off (the era). Guild shops never run out of the items they sell.
    GUILD_SHOPS_ALWAYS_OPEN      = 1,     -- 1 = on, 0 = off (the era). Guild shops have no closing hours and no weekly holiday.
    CONQUEST_OWN_FIRST           = 0,     -- 1 = your nation counts as 1st in Conquest for shops, overseers and Signet (the tally itself is unchanged); 0 = off (the era). modules/custom/late/conquest_own_first.lua
    EPHEMERAL_MOOGLES            = 1,     -- 1 = on (default), 0 = off. The crafting guilds' Ephemeral Moogles (Seekers of Adoulin) keep your crystals. src/map/utils/zoneutils.cpp
    PORTER_MOOGLES               = 1,     -- 1 = on (default), 0 = off. The towns' Porter Moogles (Abyssea era) keep gear on Moogle Storage Slips. src/map/utils/zoneutils.cpp
    DIG_SKILL_RATE               = 1.000, -- Multiplies the chocobo digging experience from each find (1 = the era, 2 = digging skill rises twice as fast). modules/custom/late/comforts.lua
    ANCESTRY_MOOGLES             = 0,     -- 1 = on, 0 = off (default). The Ancestry Moogles in Port San d'Oria, Port Bastok and Windurst Walls (Seekers of Adoulin) change your race, face, hair and size, free and as often as you like. src/map/utils/zoneutils.cpp, modules/custom/late/comforts.lua
    TREASURE_WAIT_MULTIPLIER     = 1.000, -- Multiplies the wait after a treasure chest or coffer is opened before one in that area gives loot again (the 15-60 minute "illusion"; 1 = the era, 0 = none). modules/custom/late/comforts.lua
    SQUAD_UNLIMITED_JUICE        = 0,     -- 1 = on, 0 = off (default). A squad mate with none of the juices you gave it drinks one for its level, free. modules/custom/lua/squad_juice.lua
    SQUAD_FALLEN_RECALL          = 0,     -- Legacy Trust setting. V2 uses the Call/death timer.
    QUIET_CHATTER                = 0,     -- 1 = on, 0 = off (default). Comfort: squad mates and bot players stay silent (no greetings, fight, idle or camp lines, no AI chat, no bot chat or emotes); they play as before, and a bot still answers what you ask or order it in party chat. (Launcher: RULES > Comforts > No squad or bot chatter)
    SQUAD_FALLEN_WAIT_MIN        = 2,     -- Legacy Trust setting. V2 uses the Call/death timer.
    SQUAD_MATES_RAISABLE         = 1,     -- Legacy Trust setting. V2 uses character Raise rules.
    SQUAD_BODIES                 = 2,     -- Compatibility key. Every squadmate uses V2. Its character is created on the first successful call.
    SQUAD_ALLIANCES              = 0,     -- 1 = on, 0 = off (default). Test feature: alliances, up to three parties of squadmates and bot players led by one player (!squad alliance, raid calls in party chat, plans). Off = nothing of it loads and the squad plays as before it. Needs a map server restart. modules/custom/lua/squad.lua xi.squad.alliancesOn (Launcher: RULES > Squad > Alliances (test))
    SQUAD_TRAVEL                 = 1,     -- How squadmates and bot players come when called, and after a fall. 0 = no wait, 1 = timed (default): after the launcher's call/death timer, at once in towns, 2 = realistic: they make the trip from where they are, on foot, by chocobo, boat, airship and the warps the player has. modules/custom/lua/call_timer.lua (Launcher: RULES > Squad > When you call)
    SQUAD_POSITION_FREE_ABILITIES = 1,    -- 1 = on (default), 0 = off (the era's positions). A squad mate's Sneak Attack works from any side, its Trick Attack gives the enmity to the party's tank (else the enemy's target, else the most enmity), and a squad mate Paladin's Cover protects its target while it is within 20 yalms of the enemy, wherever it stands. Players and ordinary trusts keep the positions. src/map/utils/squad_position_free.h, src/map/utils/battleutils.cpp
    BESIEGED                     = 0,     -- 1 = on, 0 = off (default). Besieged (Ranyxia): the beastman armies march on Al Zahbi, take prisoners and the Astral Candescence. Needs ENABLE_TOAU. Below a level cap of 99 the armies stay at the 75 era's strength. scripts/globals/siege.lua (Launcher: RULES > Content & quests > Besieged)
    MOUNTS                       = 1,     -- 1 = on (default), 0 = off. Mounts earned in classic content (drops, NMs, battlefields, milestones) and ridden with /mount; off = none earned and only chocobos can be ridden. modules/custom/lua/mounts.lua
    CHOCOBO_RAISING_PACE         = 0,     -- 0 = the era (default): one Chocobo Raising day is one Earth day; 1 = a Vana'diel week (7 h 41 min); 2 = a Vana'diel day (58 min). A chocobo being raised keeps its age when this changes. modules/custom/lua/chocobo_raising_pace.lua
    SKATEBOARD_ZONES             = 2,     -- Where the skateboard mount (key item 3122) can be ridden besides the normal mount areas: 0 = nowhere else, 1 = towns, 2 = towns and dungeons (default). Never instanced areas or Dynamis. Monsters do not attack riders, so 2 lets a rider cross a dungeon untouched. src/map/utils/mountutils.cpp canRide
    SKATEBOARD_VENTURE_CHANCE    = 5.0,   -- Percent, for each hour a venture lasted, that the squad brings the skateboard home (5 = 60% for 12 hours, the user's rate; 0 = never). Until the character has it. modules/custom/lua/skateboard.lua
    SKATEBOARD_SPEED             = 70,    -- How fast the skateboard travels, in the same units as map.lua MOUNT_SPEED (80, every other mount). src/map/entities/battle_entity.cpp UpdateSpeed
    ZONE_AUTO_DISMOUNT           = 0,     -- 1 = riding a rental chocobo into a town (or anywhere riding isn't allowed) drops you off and lets you through, like retail today; 0 = era: the zone line refuses (2026-11-29, Josh)
    EXP_CHAIN_TIME_MULTIPLIER    = 1.000, -- Multiplies the time you have to keep an experience chain going (1 = the era). scripts/globals/experience_points.lua
    PLAYER_DAMAGE_TAKEN_MULTIPLIER = 1.000, -- Multiplies the damage players and squad mates take (0.5 = half, 2 = double; 1 = the era). modules/custom/late/comforts.lua
    SEAL_DROP_MINUTES            = 5,     -- Minutes a party waits after a Beastmen's or Kindred's Seal (or another special drop) before the next can drop. 5 = the base's rule, 0 = no wait. src/map/entities/mob_entity.cpp
    LAND_KINGS_TIMED             = 0,     -- 0 = off: Fafnir, Adamantoise and Behemoth are called at their ??? with the item. 1 = the era: they appear by themselves every 21 to 24 hours and the ??? is gone. modules/custom/late/land_kings.lua
    GUILD_ALL_CONTRACTS          = 0,     -- 1 = every guild's Union Representative takes its daily items, each guild with its own daily most (launcher RULES). 0 = the game's own rule: one guild contract. modules/custom/late/guild_all_contracts.lua
    NM_TIMER_MODE                = 1,     -- Timed NMs between play sessions: 0 = fresh timers at every server start (the game's own), 1 = paused while your server is off (default), 2 = real time (they keep running while it's off). modules/custom/late/nm_timers.lua

    -- XITROVE (account-wide item storage; modules/custom/cpp/xitrove.cpp). Off by default: the launcher turns it on.
    XITROVE_ENABLED              = false, -- true/false. Turning it off keeps every stored item (the tables are never dropped).
    XITROVE_CAPACITY             = 1000,  -- Stored stacks per account (1-65535). An account's own warehouse_account.capacity (not 0) wins.
    XITROVE_SQUAD_BAGS           = false, -- true/false. Level 3 of the launcher's choice: every squad mate uses only what is in its own bag (nothing free). Counts only with XITROVE_ENABLED; written by the launcher. modules/custom/lua/squad_bags.lua
    XITROVE_SQUAD_BAG_CAPACITY   = 150,   -- Stacks in ONE squad mate's bag (1-65535).
    XITROVE_RANK_CAPACITY        = true,  -- true/false. The two sizes above grow with the highest nation rank the account ever reached (any nation; kept through a nation change or a character started over): the trove 1200 at rank 1 to 3000 at rank 10, a bag 100 + 40 per rank (500 at 10). Never below the sizes above.

    -- SYSTEM
    DISABLE_INACTIVITY_WATCHDOG = false, -- true/false. If this is enabled, the watchdog which detects if the main loop isn't being ticked will no longer be able to kill the process.
    INACTIVITY_WATCHDOG_PERIOD  = 2000,  -- Time in milliseconds which the inactivity watchdog will wait between ticks of the main loop before potentially killing the target process.

    -- DEBUG
    GENERATE_CORE_DUMP = false, -- true/false. Generate core dumps/minidumps on crash.
}
