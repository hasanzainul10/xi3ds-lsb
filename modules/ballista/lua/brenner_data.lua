-----------------------------------
-- XI: Forever Offline: Brenner on demand (2026-12-21). Every number you may want to change is in this file.
-- What it does is in modules/ballista/README.md.
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.ballista = xi.ballista or {}

xi.ballista.brennerConfig =
{
    briefingSeconds = 60,
    holdSeconds     = 180, -- a side that keeps all its burners lit this long wins at once

    -- Points, by the February 2006 update of the game. The side with more of them wins when time runs out.
    scoreLight = 1,
    scoreSeize = 2,
    scoreHold  = 1,

    -- What a player earns in Brenner Marks for the same, on top of 2 for each knock-out.
    markLight  = 4,
    markSeize  = 4,
    markDefend = 2, -- an open flame of your side, closed before anyone took it

    -- Burners. A side has half of its own lit at the start.
    smallMatch   = 4, -- up to this many players a side there are 2 burners a side, above it 4
    levelsUnder  = 2, -- a burner is this many levels under the match, so nobody misses it all the time
    healthBase   = 120,
    healthLevel  = 0.45, -- HP: base + level x level x this ...
    healthEach   = 0.12, -- ... and this share more for each player a side over 3
    defence      = -25, -- percent: it is there to be beaten down, not to outlast a side
    relitHealth  = 40, -- percent, when a flame nobody took goes back in
    exposedFor   = 30, -- seconds an open flame waits to be taken
    closeAfter   = 12, -- seconds before its own side can close it again
    healAfter    = 25, -- seconds without a hit before a burner recovers by itself
    healPercent  = 1, -- percent a second
    petraHealth  = 20, -- percent a petra repairs
    petraReach   = 8, -- yalms from the burner to whoever holds the petra
    petraEvery   = 5, -- seconds between two repairs of one burner
    petraLimit   = 10, -- repairs a burner takes in a match
    petraChance  = 33, -- percent of the digs that turn up a petra
    missChance   = 10, -- percent that turn up nothing
    carrySlow    = 10, -- percent slower with a flame, and no /sprint
    useReach     = 6, -- yalms

    -- Posten, the guards beside the burners.
    guardLevelsUnder = 6,
    guardReach       = 11, -- they go for a foe this near to the burner
    guardLeash       = 22,
    guardBackAfter   = 90, -- seconds after they fall

    -- Marks a player can hold, like Ballista Points.
    purseCap = 2000,
}

xi.ballista.brennerCamps =
{
    [0] = { x = -492.0, y = -3.0, z = -519.3 },
    [1] = { x = -228.0, y = -3.0, z = -519.3 },
}

-- Where the burners of the Wyverns stand. The field mirrors around x = -360, and so do those of the Griffons.
-- The first and the third are lit at the start: they are the near ones, in the open. The others are behind the camp.
xi.ballista.brennerMirror = -360
xi.ballista.brennerSpots =
{
    { x = -405, z = -465, isLit = true },
    { x = -525, z = -575, isLit = false },
    { x = -425, z = -402, isLit = true },
    { x = -525, z = -625, isLit = false },
}

-- How the bots play it. Distances are yalms, times are seconds.
xi.ballista.brennerPlay =
{
    CHASE_REACH   = 60, -- a keeper goes for a carrier this near, a raider for half of it
    KEEPER_REACH  = 20, -- a keeper goes for a foe this near
    RAIDER_REACH  = 9,  -- a raider only for one this near
    TAKE_REACH    = 70, -- an open flame this near is taken before anything else
    USE_REACH     = 4,
    ALARM         = 12, -- a burner hit this recently calls the keepers
    DIG_WAIT      = 14,
    DIG_STILL     = 5,
    TALK_EVERY    = 3,
    KEEPERS_SHARE = 0.34,
}
