-----------------------------------
-- XI: Forever Offline: Pankration, phase 2 (2026-12-12). The numbers a Pit match runs on.
-- Retail (BG Wiki and Allakhazam, Pankration; Sept 2007 version update notes): a round lasts 3 minutes; you win by
-- bringing the other monster to 0 HP or by having more HP at the gong; the result is confirmed with a registration
-- officer within 3 days; the monster gains the experience below, up to level 50, and you get the same number of
-- jettons; a confirmation pays at most 2,000 experience (the 200 a match cap applies outside Diablo).
-- Not published by retail, so set here: how much experience each level takes, the computer monster's level, and
-- where the cage's monsters and the command platform are (a guess from the NPC positions, easy to change below).
-----------------------------------
xi = xi or {}
xi.pankration = xi.pankration or {}

-- A round, in seconds, and a warning this long before the gong.
xi.pankration.ROUND_SECONDS   = 180
xi.pankration.WARNING_SECONDS = 60

-- A result waits this long for its confirmation.
xi.pankration.CONFIRM_SECONDS = 3 * 24 * 60 * 60

-- The most experience one match pays outside Diablo, and in Diablo.
xi.pankration.MATCH_EXP_CAP  = 200
xi.pankration.DIABLO_EXP_CAP = 2000

-- The highest level a Pit monster reaches.
xi.pankration.LEVEL_CAP = 50

-- What a draw pays: the win's share divided by this.
xi.pankration.DRAW_DIVISOR = 2

-- Experience a match pays (BG Wiki, Pankration), by how far the opponent's level is above yours.
-- The first row whose difference the gap reaches is used.
xi.pankration.expTable =
{
    { difference =  8, win = 200, loss = 100 },
    { difference =  6, win = 175, loss =  75 },
    { difference =  4, win = 150, loss =  50 },
    { difference =  2, win = 125, loss =  25 },
    { difference = -1, win = 100, loss =   5 },
    { difference = -3, win =  75, loss =   5 },
    { difference = -5, win =  50, loss =   5 },
    { difference = -7, win =  25, loss =   5 },
    { difference = -99, win =   5, loss =   5 },
}

-- Experience to the next level: BASE + PER_LEVEL * level, at most MOST (the reflector keeps 0-255).
-- Not retail (unpublished): about 86 even matches won take a monster from 1 to 50.
xi.pankration.EXP_BASE      = 100
xi.pankration.EXP_PER_LEVEL = 3
xi.pankration.EXP_MOST      = 250

-- The computer monster's level: yours, give or take this much.
xi.pankration.OPPONENT_SPREAD = 3

-- Pit monsters swing like ordinary monsters (the Pit_Monster template sets no delay).
xi.pankration.MONSTER_DELAY = 240

-- Match results, as kept in the character variable below.
xi.pankration.result =
{
    NONE = 0,
    WIN  = 1,
    LOSS = 2,
    DRAW = 3,
}

xi.pankration.resultName =
{
    [xi.pankration.result.WIN]  = 'won',
    [xi.pankration.result.LOSS] = 'lost',
    [xi.pankration.result.DRAW] = 'drew',
}

-- Character variables: the booking, and the result that waits for its confirmation.
xi.pankration.vars =
{
    BOOKED    = '[Pankration]Booked',    -- the booked cage's number (phase 5 part 3; 1 was Annihilation before)
    CHALLENGE = '[Pankration]Challenge', -- a booked ladder challenge (pankration_ladder.lua), 0 for a free match
    RESULT    = '[Pankration]Result',
    EXP       = '[Pankration]ResultExp',
    WINS      = '[Pankration]Wins', -- confirmed wins, counted from phase 4 (Zandjarl's skill rings)
    -- The week (plus 1) your official reflector was made, for the special ladder's fresh catch weeks (phase 5 part 4).
    OFFICIAL_WEEK = '[Pankration]OfficialWeek',
}

-- The four cages, numbered in the order the [Pankration]Booked variable keeps them. Positions are { x, y, z, rotation }
-- in The Colosseum. A guess: the command platform is where the speaking tubes stand (-556.5, -5.6, 43), and the cage
-- the doors at x -568 close (z 11 to 69). Annihilation is the north-west cage; phase 5 part 2 put Bloodlust south-west
-- and Carnage north-east, and part 3 (Dec 12) Diablo south-east. Which registrar and official serve which of the other
-- three cages is a guess too (EVENTS.md lists them in no order). After a match you stand by the cage's own registrar
-- (xi.pankration.cageExit in pankration_match.lua); exit is only used if that registrar isn't in the zone.
-- Move any of these if a monster, you or an NPC is in the wrong place.
xi.pankration.cages =
{
    annihilation =
    {
        key       = 'annihilation',
        number    = 1,
        name      = 'Annihilation',
        registrar = 'Kaheema',
        official  = 'Kanawawa',
        platform  = { -554.0, -5.6, 43.0, 128 },
        centre    = { -568.0, -2.0, 40.0 },
        ally      = { -568.0, -2.0, 46.0, 192 },
        foe       = { -568.0, -2.0, 34.0,  64 },
        exit      = { -597.0,  0.0, 35.9,   0 },
    },
    bloodlust =
    {
        key       = 'bloodlust',
        number    = 2,
        name      = 'Bloodlust',
        registrar = 'Rayeewa',
        official  = 'Kumumu',
        platform  = { -554.0, -5.6, -43.0, 128 },
        centre    = { -568.0, -2.0, -40.0 },
        ally      = { -568.0, -2.0, -34.0, 192 },
        foe       = { -568.0, -2.0, -46.0,  64 },
        exit      = { -597.0,  0.0,  35.9,   0 },
    },
    carnage =
    {
        key       = 'carnage',
        number    = 3,
        name      = 'Carnage',
        registrar = 'Tadeewa',
        official  = 'Nalpupu',
        platform  = { -502.0, -5.6, 43.0, 0 },
        centre    = { -488.0, -2.0, 40.0 },
        ally      = { -488.0, -2.0, 46.0, 192 },
        foe       = { -488.0, -2.0, 34.0,  64 },
        exit      = { -597.0,  0.0, 35.9,   0 },
    },
    diablo =
    {
        key       = 'diablo',
        number    = 4,
        name      = 'Diablo',
        registrar = 'Salyadh',
        official  = 'Niwawa',
        platform  = { -502.0, -5.6, -43.0, 0 },
        centre    = { -488.0, -2.0, -40.0 },
        ally      = { -488.0, -2.0, -34.0, 192 },
        foe       = { -488.0, -2.0, -46.0,  64 },
        exit      = { -597.0,  0.0,  35.9,   0 },
    },
}

-- The cage with this [Pankration]Booked number, or nil.
xi.pankration.cageByNumber = function(number)
    for _, cage in pairs(xi.pankration.cages) do
        if cage.number == number then
            return cage
        end
    end

    return nil
end

-- Phase 5 part 2: the cages where two bot trainers' monsters fight each other while you're in the Colosseum
-- (pankration_exhibition.lua). Retail ran exhibitions in Annihilation, Bloodlust and Carnage, and Diablo held the
-- tournaments. Here Bloodlust and Carnage run them, whenever nobody's own match is on there (part 3).
xi.pankration.exhibitionCages =
{
    bloodlust = xi.pankration.cages.bloodlust,
    carnage   = xi.pankration.cages.carnage,
}

-- Experience a result pays: the table row for the level gap, capped, halved for a draw.
xi.pankration.matchExp = function(myLevel, theirLevel, result)
    local gap = theirLevel - myLevel

    for _, row in ipairs(xi.pankration.expTable) do
        if gap >= row.difference then
            if result == xi.pankration.result.WIN then
                return math.min(row.win, xi.pankration.MATCH_EXP_CAP)
            end

            if result == xi.pankration.result.DRAW then
                return math.floor(math.min(row.win, xi.pankration.MATCH_EXP_CAP) / xi.pankration.DRAW_DIVISOR)
            end

            return math.min(row.loss, xi.pankration.MATCH_EXP_CAP)
        end
    end

    return 0
end

xi.pankration.expToNextLevel = function(level)
    return math.min(xi.pankration.EXP_BASE + xi.pankration.EXP_PER_LEVEL * level, xi.pankration.EXP_MOST)
end

-- The level and experience a monster has after gaining exp, and how many levels that was.
xi.pankration.gainExp = function(level, exp, gained)
    local newLevel = level
    local newExp   = exp + gained

    while newLevel < xi.pankration.LEVEL_CAP and newExp >= xi.pankration.expToNextLevel(newLevel) do
        newExp   = newExp - xi.pankration.expToNextLevel(newLevel)
        newLevel = newLevel + 1
    end

    if newLevel >= xi.pankration.LEVEL_CAP then
        newExp = 0
    end

    return newLevel, newExp, newLevel - level
end

-- The computer's stand-in when no trainer waits: an ordinary monster near your level, with a random name,
-- temperament and aggressiveness. Returns nil if no monster pools are known.
xi.pankration.makeOpponent = function(myLevel)
    local pools = xi.pankration.opponentPools or {}
    if #pools == 0 then
        return nil
    end

    local level = myLevel + math.randomInt(-xi.pankration.OPPONENT_SPREAD, xi.pankration.OPPONENT_SPREAD)

    return
    {
        poolId         = pools[math.randomInt(1, #pools)],
        level          = math.max(1, math.min(xi.pankration.LEVEL_CAP, level)),
        nameFirst      = math.randomInt(0, xi.pankration.ENGLISH_NAMES),
        nameLast       = math.randomInt(0, xi.pankration.ENGLISH_NAMES),
        temperament    = math.randomInt(0, xi.pankration.MAX_TEMPER),
        aggressiveness = math.randomInt(0, xi.pankration.MAX_TEMPER),
    }
end
