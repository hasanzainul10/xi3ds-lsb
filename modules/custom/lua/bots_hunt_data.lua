-----------------------------------
-- FFXI Offline: bot players out hunting, part "data" of bots_hunt.lua.
-- Settings and tables: distances, timers, rest and cure thresholds, where to hunt by level and
-- nation, the bot party camps by level (PARTY_AREAS), jobs and starting weapons.
--
-- bots_hunt.lua loads its parts in this order with its H table (what other files call) and P (what the
-- parts share): data, util, camps, fight, pull, think, parties. A part takes the names it uses from the
-- parts before it through P (the copies below) and hands its own on at its end. (2026-12-18: the one file
-- had reached Lua's limit of 200 locals; the code itself is as it was.)
-----------------------------------
local H, P = ...
if P == nil then
    return -- run on its own (the server's FileWatcher re-runs a file that changed): bots_hunt.lua loads it
end

local DATA_PATH = 'modules/custom/lua/crowds_data'

local PLAYER_SPACE  = 40    -- yalms: monsters this close to a real player are left alone ...
local WATCH_RANGE   = 30    -- ... unless that player stands this close to the bot (watching it)
local CAMP_SPACE    = 60    -- yalms: no camp this close to a real player
local CAMP_RADIUS   = 45    -- yalms: a bot hunts this far around its camp
local SCAN_EVERY    = 4     -- seconds between two looks for a monster
local HUNT_MINUTES  = { 30, 90 }
local REST_BELOW_HP = 55    -- %: rest after a fight below this
local REST_BELOW_MP = 40
local REST_UNTIL_HP = 95
local REST_UNTIL_MP = 90
local CURE_BELOW    = 50    -- %: a healer cures a party member (or itself) below this
local MELEE_STOP    = 1.5   -- yalms: a melee bot stops this far from the mob's centre
                            -- (2.5 left it outside real hit range on anything bigger
                            --  than a small mob, which showed up as missed swings)
local HOME_AFTER_DEATH = { 15, 40 } -- seconds dead before "return to Home Point"
local PULL_IN       = 12    -- yalms: a monster this close to the camp is "at camp" (the party takes it)
local SHOOT_RANGE   = 18    -- yalms: a ranged puller shoots from this far (closer than the game's limit, to be sure)
local SHOOT_TRIES   = 4     -- shots that do not land before it walks in and pulls by hand
local PULL_STALL    = 12    -- s: out to pull and no nearer for this long: no way there (2026-12-05)
local NO_WAY_MOVE   = 3     -- pulls in a row it could not get to: the party takes a camp elsewhere (2026-12-05)
local STUCK_PLACE   = 3     -- camps in a row it could not walk to: boxed in, put at a new camp (2026-12-05)
local PARTY_MIN_LVL = 10
local GR_AMMO_LOW   = 8     -- rounds: under this a puller hands the pull on (bots_gear.lua AMMO_LOW)
local PARTY_SPAN    = 3     -- levels: a bot party (no Level Sync) takes bots this close to the first one picked
-- (2026-12-09) PARTY_SPAN let
-- the members be 3 under and 3 over the first one: 6 apart (the 12:01 session: half the party kills by parties 4-7 levels
-- apart). Now its highest and lowest members are PARTY_SPREAD apart at most; after SPREAD_WAIT s of looking,
-- PARTY_SPREAD_WIDE (still better than Level Sync, which comes after SYNC_AFTER). (Fields of H: this file's main chunk
-- is at Lua's 200 locals.)
H.PARTY_SPREAD      = 3
H.PARTY_SPREAD_WIDE = 5
H.SPREAD_WAIT       = 90
local PARTY_CHECK   = 20    -- seconds between two "does anyone form a party?" checks
-- Level Sync (Phoenix rules: the levels in the party within 10 of each other, the target 10+, gear is not synced):
-- about this share of bot parties are formed that way, synced to their lowest member, as players did
local SYNC_AFTER    = 150   -- s of looking before a party uses Level Sync: after FILL_WAIT, when not even 3 within PARTY_SPAN came (2026-12-05: was a 30% draw)
local SYNC_SPAN     = 10
-- (2026-12-04) parties as in the era (2004-2007): past level 10 soloing grew slow, past 20 it was hardly worth it,
-- and from the 30s a full party was the way to level. A bot that wants exp looks for a party ("seeking"), this share of
-- the time from these levels; a Beastmaster (it soloed with its pets) much less. (2026-12-04: "I don't want them
-- to be idle for no reason") it never waits in town for one: it hunts alone or does its own things, and the party that
-- forms invites it from there, as players soloed with their seek flag up.
-- (2026-12-05: "keeping the encouraging parties of 6 most of the time after level 10 or 11": was 0.35 at 10-14, 0.65 at 15-19)
-- (2026-12-11) from 15 every bot that
-- wants exp seeks a party (a Beastmaster still seldom), and it does not hunt alone meanwhile (H.soloBlocked)
local PARTY_WANT    = { { 15, 1.0 }, { PARTY_MIN_LVL, 0.75 } }
local SOLO_JOBS     = { BST = 0.25 }
-- the fewest bots a party sets out with, by the first one's level (always a tank, a healer and a damage dealer)
-- (2026-12-05: "bots are encouraged to be a party of 6 members in priority, and only 5 and lower if no other bots
-- are available and that they don't wait forever") a party sets out with 6 when 6 of its level are free; after
-- FILL_WAIT of looking it starts with whoever is there (3 at least: a tank, a healer, a damage dealer), and takes in
-- free bots of its level between fights until it is 6 (H.tick, topUp)
local PARTY_FULL    = 6
local FILL_WAIT     = 2 * 60   -- seconds a bot seeks a party before a smaller one will do
local SEEK_GIVE_UP  = 30 * 60  -- ... after this it stops looking, until the next time it wants exp
-- (2026-12-04) a fallen bot in a party: how long it waits for a Raise when someone alive there can cast one, and
-- how long its run back from its Home Point to the party takes when nobody raised it (2026-12-04: 1-2 minutes at
-- first, but that kept the fallen standing in town, idle, far too long: half a minute to a minute now)
local RAISE_WAIT    = 180
local BACK_RUN      = { 30, 60 }
local RAISE_AGAIN   = 30     -- seconds before a healer tries again a Raise that was not taken
-- (2026-12-27, the owner) the optional jobs: a Rune Fencer tanks in the first rank, a Scholar heals in the rank of a Red Mage
local TANK_JOBS     = { PLD = 1, NIN = 1, RUN = 1, WAR = 2 } -- who tanks (lower first)
local HEAL_JOBS     = { WHM = 1, RDM = 2, SCH = 2 } -- who heals

-- where to hunt, by level and nation (0 San d'Oria, 1 Bastok, 2 Windurst)
local AREAS = {
    { 1, 7,   { [0] = { 100, 101 }, [1] = { 106, 107 }, [2] = { 115, 116 } } },        -- Ronfaure, Gustaberg, Sarutabaruta
    { 8, 15,  { [0] = { 102, 101 }, [1] = { 108, 107 }, [2] = { 117, 116 } } },        -- La Theine, Konschtat, Tahrongi
    { 13, 20, { [0] = { 103, 104 }, [1] = { 103, 108 }, [2] = { 103, 118 } } },        -- Valkurm, Jugner, Buburimu
    { 19, 28, { [0] = { 126, 104, 196 }, [1] = { 126, 173, 196 }, [2] = { 126, 118, 120 } } }, -- Qufim, Gusgen, Korroloka, Sauromugue
    { 27, 40, { [0] = { 197, 120, 200 }, [1] = { 197, 200, 173 }, [2] = { 197, 120, 200 } } }, -- Crawlers' Nest, Garlaige
    { 38, 55, { [0] = { 174, 151, 149 }, [1] = { 174, 213, 205 }, [2] = { 174, 151, 213 } } }, -- Kuftal, Oztroja, Onzozo
    { 50, 75, { [0] = { 153, 205, 195 }, [1] = { 153, 212, 205 }, [2] = { 153, 160, 128 } } }, -- Boyahda, Gustav, Den of Rancor
}
-- where bot parties go (any nation): the classic exp camps of the era, by the party's lowest member (its hunting level)
-- (2026-12-05: "level 10-20 is usually Valkurm dunes, and 20-28 is usually Qufim, and 28-37 Khazam zones in jungles,
-- and 37-42 garlaige citadel, and 42-50 crawler's nest") those stay the usual ones. (2026-12-05, later: "there are
-- other big zones with the same level monsters around ... 60% of the time Valkurm and 30% Buburimu, and 10% other areas
-- ... level 10-14 La Theine, Konschtat, Tahrongi for like 20% of the time ... 12-15 sometimes Maze of Shakhrami, 12-14
-- Meriphataud ... The goal is to make the world feel alive") so each band is a weighted draw: the classic camp most of
-- the time, the other camps of the era now and then. Camps from the era leveling guides and forums, each checked against data/zones/*/mobs.yaml for monsters of those levels.
-- { lowest level, highest level, zone id, weight }: every row whose levels hold the party's level takes part.
local PARTY_AREAS = {
    -- 10-14: Valkurm, Buburimu; the fields of the three nations; the first dungeons
    -- (2026-12-05: "Yes, lower Valkurm's share for level 10-12 parties": its roaming goblins Lv17-25 were the main
    -- killer of the Lv10-15 parties there) half the share at 12. (2026-12-05, 21:20: 64 bot deaths there for 86 kills, its
    -- hares and lizards Lv15-19: nothing a Lv10-11 party can pull, all that walks by kills it: Valkurm from Lv12)
    -- Valkurm from Lv12
    { 12, 12, 103, 25 }, { 13, 14, 103, 50 }, { 10, 14, 118, 25 }, -- Valkurm Dunes, Buburimu Peninsula
    { 10, 14, 102, 7 }, { 10, 14, 108, 7 }, { 10, 14, 117, 6 }, -- La Theine Plateau, Konschtat Highlands, Tahrongi Canyon
    { 12, 15, 198, 5 }, { 12, 14, 119, 5 },                -- Maze of Shakhrami, Meriphataud Mountains
    -- (2026-12-06, 16:05: Lv20 bats killed three bots of a Lv10 party in Ordelle's) Ordelle's from Lv12
    { 12, 14, 193, 4 }, { 11, 14, 192, 3 },                -- Ordelle's Caves, Inner Horutoto Ruins
    -- 15-19: Valkurm, Buburimu; Jugner, Pashhow, Meriphataud and the rest
    { 15, 19, 103, 45 }, { 15, 19, 118, 25 },
    { 15, 19, 104, 6 }, { 15, 19, 109, 6 }, { 15, 19, 119, 6 }, -- Jugner Forest, Pashhow Marshlands, Meriphataud
    -- (2026-12-06, 16:05: a Lv15 party wiped twice by Korroloka's aggressive Lv24-25 jellies; its Lv20 worms link with
    -- Lv24 ones) Korroloka from Lv18
    { 18, 19, 173, 4 }, { 17, 19, 120, 3 }, { 16, 19, 110, 3 }, -- Korroloka Tunnel, Sauromugue Champaign, Rolanberry
    { 15, 19, 198, 3 }, { 15, 19, 191, 2 }, { 15, 19, 147, 2 }, { 15, 19, 151, 2 }, -- Shakhrami, Dangruf, Beadeaux, Oztroja
    { 15, 19, 193, 4 }, { 15, 19, 192, 3 },                -- Ordelle's Caves, Inner Horutoto Ruins
    -- 20-27: Qufim
    { 20, 27, 126, 50 },                                   -- Qufim Island
    { 20, 27, 119, 8 }, { 20, 27, 120, 8 }, { 20, 27, 110, 6 }, { 20, 27, 166, 6 }, -- Meriphataud, Sauromugue, Rolanberry, Ranguemont
    { 20, 27, 184, 5 }, { 20, 27, 173, 5 }, { 20, 27, 198, 5 }, { 20, 27, 193, 4 }, -- Lower Delkfutt's, Korroloka, Shakhrami, Ordelle's
    { 20, 27, 121, 4 }, { 20, 27, 149, 3 }, { 20, 26, 142, 3 },   -- Zi'Tah, Davoi, Yughott Grotto
    -- 28-36: the jungles of Kazham
    { 28, 36, 123, 25 }, { 29, 36, 124, 25 },              -- Yuhtunga Jungle, Yhoator Jungle
    { 29, 36, 176, 8 }, { 28, 36, 111, 5 }, { 28, 36, 151, 4 }, { 28, 36, 105, 4 }, -- Sea Serpent Grotto, Beaucedine, Oztroja, Batallia
    { 28, 36, 4, 5 }, { 28, 36, 24, 4 }, { 28, 36, 25, 3 }, { 28, 36, 7, 4 },       -- Bibiki Bay, Lufaise, Misareaux, Attohwa
    { 28, 36, 114, 5 }, { 28, 36, 120, 4 }, { 28, 36, 11, 3 },    -- Eastern Altepa, Sauromugue, Oldton Movalpolos
    -- 37-41: Garlaige Citadel
    { 37, 41, 200, 45 },
    { 37, 41, 197, 15 }, { 37, 41, 124, 10 }, { 37, 41, 176, 8 }, { 37, 41, 125, 8 }, -- Crawlers' Nest, Yhoator, SSG, W. Altepa
    { 37, 41, 121, 6 }, { 37, 41, 204, 4 }, { 37, 41, 25, 4 },    -- Zi'Tah, Fei'Yin, Misareaux
    -- 42-49: Crawlers' Nest
    { 42, 49, 197, 45 },
    { 45, 49, 208, 10 }, { 42, 49, 125, 6 }, { 42, 49, 212, 6 }, { 42, 49, 200, 5 }, -- Quicksand, W. Altepa, Gustav, Garlaige
    { 42, 49, 112, 5 }, { 42, 48, 111, 5 }, { 42, 49, 124, 5 }, { 42, 49, 169, 4 }, -- Xarcabard, Beaucedine, Yhoator, Toraimarai
    { 42, 49, 24, 4 }, { 42, 49, 25, 3 },                  -- Lufaise, Misareaux
    -- 50-59: Kuftal, Sea Serpent Grotto
    { 54, 59, 174, 20 }, { 50, 59, 176, 15 },
    { 50, 59, 200, 5 }, { 50, 59, 197, 6 }, { 50, 59, 169, 4 }, -- Garlaige, Crawlers', Toraimarai
    { 52, 59, 5, 4 }, { 54, 59, 153, 6 }, { 54, 59, 205, 6 }, { 56, 59, 113, 4 },   -- Uleguerand, Boyahda, Ifrit's, Teriggan
    { 54, 59, 122, 3 }, { 56, 59, 51, 3 }, { 55, 59, 79, 3 },     -- Ro'Maeve, Wajaom, Caedarva
    -- 60-67: Boyahda Tree, Ifrit's Cauldron, Aydeewa
    { 60, 67, 153, 20 }, { 60, 67, 205, 15 }, { 60, 67, 68, 15 },
    { 60, 67, 113, 8 }, { 60, 67, 174, 8 }, { 60, 67, 79, 6 }, { 60, 67, 5, 6 }, -- Teriggan, Kuftal, Caedarva, Uleguerand
    { 60, 67, 7, 5 }, { 60, 67, 51, 5 }, { 60, 67, 52, 5 }, { 60, 67, 128, 5 },    -- Attohwa, Wajaom, Bhaflau, Valley of Sorrows
    { 60, 67, 169, 4 }, { 60, 67, 12, 4 },                 -- Toraimarai, Newton Movalpolos
    -- 68-75: Valley of Sorrows, Uleguerand, Den of Rancor, the Aht Urhgan wilds
    { 68, 72, 128, 12 }, { 68, 75, 5, 10 }, { 68, 75, 160, 10 },
    { 68, 75, 61, 8 }, { 68, 75, 52, 8 }, { 68, 75, 68, 8 }, { 68, 75, 79, 8 }, { 68, 75, 153, 8 }, -- Zhayolm, Bhaflau, Aydeewa, Caedarva, Boyahda
    { 68, 75, 54, 6 }, { 68, 75, 51, 6 }, { 68, 75, 113, 6 }, { 68, 75, 213, 5 }, { 68, 75, 174, 5 }, -- Arrapago, Wajaom, Teriggan, Onzozo, Kuftal
    { 68, 75, 65, 5 }, { 68, 75, 62, 4 }, { 68, 75, 4, 4 }, { 68, 75, 7, 4 }, { 68, 75, 122, 4 }, { 68, 75, 12, 4 }, -- Mamook, Halvung, Bibiki, Attohwa, Ro'Maeve, Newton
    -- (2026-12-05: "Those are fun places too. I want the bots to use them but at their leveling range monsters
    -- there") the dungeons: at the levels of this server's own monsters there, now and then
    { 10, 21, 190, 3 },   -- King Ranperre's Tomb
    { 24, 27, 123, 5 },   -- Yuhtunga Jungle (beside its 28-36 row)
    { 37, 51, 123, 4 },
    { 34, 36, 200, 5 },   -- Garlaige Citadel (beside its 37-59 rows)
    { 35, 67, 195, 4 },   -- The Eldieme Necropolis
    { 44, 67, 213, 4 },   -- Labyrinth of Onzozo (beside its 68-75 row)
    { 46, 68, 167, 4 },   -- Bostaunieux Oubliette
    { 39, 41, 212, 4 },   -- Gustav Tunnel (beside its 42-49 row)
    { 50, 52, 212, 4 }, { 59, 59, 212, 4 },
    { 62, 68, 212, 4 },
    { 70, 75, 212, 4 },
    { 60, 63, 200, 4 },
}
-- (2026-12-05: "If a zone becomes too full") a zone with parties camping in it already is drawn less: a main camp
-- (weight 25+) holds ZONE_FULL_BIG parties, any other ZONE_FULL_SMALL; full: left out while the band has room (see partyArea)
-- (2026-12-11) 10 and 4 as before; the parties spread inside the zone instead (findCamp: H.roomyPick)
local ZONE_FULL_BIG, ZONE_FULL_SMALL = 10, 4

local HOME_NATION = { [230] = 0, [231] = 0, [232] = 0, [100] = 0, [101] = 0, [102] = 0, [234] = 1, [235] = 1, [236] = 1, [106] = 1, [107] = 1, [108] = 1,
                      [238] = 2, [239] = 2, [240] = 2, [241] = 2, [115] = 2, [116] = 2, [117] = 2 }

local JOB_NAMES = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
local HEALERS = { WHM = true, RDM = true, SCH = true }
local NUKERS = { BLM = true, RDM = true }
-- the job's starting weapon (xi.player.charCreate gives it but does not equip it)
local START_WEAPON = { WAR = 'ONION_SWORD', WHM = 'ONION_ROD', BLM = 'ONION_STAFF', RDM = 'ONION_DAGGER', THF = 'ONION_KNIFE' }

-- for the parts after this one
P.AREAS = AREAS
P.BACK_RUN = BACK_RUN
P.CAMP_RADIUS = CAMP_RADIUS
P.CAMP_SPACE = CAMP_SPACE
P.CURE_BELOW = CURE_BELOW
P.DATA_PATH = DATA_PATH
P.FILL_WAIT = FILL_WAIT
P.GR_AMMO_LOW = GR_AMMO_LOW
P.HEALERS = HEALERS
P.HEAL_JOBS = HEAL_JOBS
P.HOME_AFTER_DEATH = HOME_AFTER_DEATH
P.HOME_NATION = HOME_NATION
P.HUNT_MINUTES = HUNT_MINUTES
P.JOB_NAMES = JOB_NAMES
P.MELEE_STOP = MELEE_STOP
P.NO_WAY_MOVE = NO_WAY_MOVE
P.NUKERS = NUKERS
P.PARTY_AREAS = PARTY_AREAS
P.PARTY_CHECK = PARTY_CHECK
P.PARTY_FULL = PARTY_FULL
P.PARTY_MIN_LVL = PARTY_MIN_LVL
P.PARTY_SPAN = PARTY_SPAN
P.PARTY_WANT = PARTY_WANT
P.PLAYER_SPACE = PLAYER_SPACE
P.PULL_IN = PULL_IN
P.PULL_STALL = PULL_STALL
P.RAISE_AGAIN = RAISE_AGAIN
P.RAISE_WAIT = RAISE_WAIT
P.REST_BELOW_HP = REST_BELOW_HP
P.REST_BELOW_MP = REST_BELOW_MP
P.REST_UNTIL_HP = REST_UNTIL_HP
P.REST_UNTIL_MP = REST_UNTIL_MP
P.SCAN_EVERY = SCAN_EVERY
P.SEEK_GIVE_UP = SEEK_GIVE_UP
P.SHOOT_RANGE = SHOOT_RANGE
P.SHOOT_TRIES = SHOOT_TRIES
P.SOLO_JOBS = SOLO_JOBS
P.START_WEAPON = START_WEAPON
P.STUCK_PLACE = STUCK_PLACE
P.SYNC_AFTER = SYNC_AFTER
P.SYNC_SPAN = SYNC_SPAN
P.TANK_JOBS = TANK_JOBS
P.WATCH_RANGE = WATCH_RANGE
P.ZONE_FULL_BIG = ZONE_FULL_BIG
P.ZONE_FULL_SMALL = ZONE_FULL_SMALL
