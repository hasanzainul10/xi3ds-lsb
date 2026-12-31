-----------------------------------
-- XI: Forever Offline: Ballista on demand (2026-12-21). Every number you may want to change is in this file.
-- What the module does is in modules/ballista/README.md. The match itself (petras, quarry, rooks, Gate Breach) is
-- zach2good's Conflict engine: scripts/globals/conflict and src/map/conflict_*.
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.ballista = xi.ballista or {}

xi.ballista.config =
{
    -- What !pvp offers.
    teamSizes  = { 3, 4, 6, 9 },                -- players a side, you included
    levelCaps  = { 0, 30, 40, 50, 60, 70, 75 }, -- 0: no cap
    minutes    = { 10, 15, 20, 30 },

    -- Starting a match.
    briefingSeconds = 60, -- everybody stands at camp, reads the rules and changes gear
    arriveSeconds   = 60, -- how long the start waits for everyone to reach the field
    cancelSeconds   = 120, -- a match whose own players never arrive is called off
    returnSeconds   = 20, -- after the result, before everyone goes home
    awaySeconds     = 90, -- a player gone from the field this long gives up their place

    -- One rook, on the spot of Rook B that lies about halfway: a bot runs there in 93 seconds from the Wyverns' camp and
    -- 76 from the Griffons'. Two rooks kept the sides apart: each stayed at its own. Rooks A to D are bits 1, 2, 4, 8.
    rookMask = 2,
    rookSpot = { -137.329, -0.092, 212.577, 0 },

    -- One team counts as one party: a kill gives Gate Breach to every teammate this close (yalms). 0 keeps the
    -- original rule, your own party only.
    teamBreachRange = 30,

    -- Rewards. The engine gives 2 Ballista Points a petra scored and 2 a kill (one kill of the same player each five
    -- minutes). These come on top, as a scheduled match pays them.
    points =
    {
        win  = 60,
        lose = 30,
        draw = 30,
    },

    -- Experience for a full 30 minute match, by the level you fought at. Shorter matches pay their share.
    -- The retail table starts at 30; the first row is ours.
    experience =
    {
        { level =  1, exp = 200 },
        { level = 30, exp = 300 },
        { level = 40, exp = 350 },
        { level = 50, exp = 400 },
        { level = 60, exp = 450 },
        { level = 75, exp = 500 },
    },

    -- Matches at set times, for real players.
    schedule =
    {
        worlds        = 'hub', -- 'hub': only on the hub. 'all': on every server. 'none': nowhere
        everyMinutes  = 60, -- on the hour, counted in UTC
        openMinutes   = 10, -- the list opens this long before
        remindMinutes = { 5, 1 },
        games         = { 'ballista', 'brenner' }, -- in turn
        levelCaps     = { 0, 30, 50, 75, 40, 60 }, -- in turn, each for both games
        minutes       = 20,
        size          = 18, -- places a side
        fill          = 4, -- bots fill each side up to this many, where there are bots
        callSeconds   = 180, -- a match a player calls where no bots are waits this long for others
        waitSeconds   = 900, -- how long a due match waits for the one before it
    },

    -- A reward needs this many Ballista Points earned in the match, or this share of it played.
    rewardMinimumPoints = 2,
    rewardMinimumShare  = 0.5,
}

-- Where each side starts, by team index: by the engine's own camps, on ground a bot can walk from.
xi.ballista.camps =
{
    [0] = { x = -126.500, y = -20.700, z = 341.500 },
    [1] = { x = -155.861, y = -10.000, z =  70.000 },
}

xi.ballista.teamName =
{
    [0] = 'Wyverns',
    [1] = 'Griffons',
}

-- How the bots play. Distances are yalms, times are seconds.
xi.ballista.play =
{
    HUNTER_REACH  = 32,  -- a hunter goes for a foe this near
    DIGGER_REACH  = 13,  -- a digger only for one this near
    CARRIER_REACH = 36,  -- with petras and no Gate Breach it needs a kill
    LEASH         = 45,  -- it lets go of a foe that got this far away
    CURE_REACH    = 19,
    CURE_AT       = 65,  -- percent of HP
    ITEM_AT       = 45,
    THROW_REACH   = 4.4, -- the engine takes a throw up to 5
    THROW_EVERY   = 6,
    DIG_NEAR      = 32,  -- from the rook: petras are most common past 31
    DIG_FAR       = 55,
    DIG_WAIT      = 14,  -- the engine wants 13 between two digs
    DIG_STILL     = 5,
    DIGS_A_SPOT   = 3,
    SPRINT_FROM   = 25,
    SPRINT_WAIT   = 46,
    CARRY_ENOUGH  = 3,   -- a digger with this many petras goes looking for a Gate Breach
    BORED_AFTER   = 35,  -- a hunter that saw nobody this long digs once
}
