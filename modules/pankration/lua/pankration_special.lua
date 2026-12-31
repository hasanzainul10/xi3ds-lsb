-----------------------------------
-- XI: Forever Offline: Pankration, phase 5 part 4 (2026-12-12). This week's special ladder.
-- The build plan's rotating ladders (Dec 12): besides the four ladders, one more ladder whose rules change every week,
-- so a monster that can't climb the main ladders still has something to fight for. All numbers are starting values.
--   The rules take turns, one a week (the week starts Monday 00:00 UTC, as the Pit ladders' does):
--     Family week: only monsters of one family (an ecosystem: Beasts, Vermin, Plantoids and so on, a new one each time).
--     Bare hands: only the innate feral skill fights; the equipped ones stay home.
--     Silent trainers: nobody gives orders, yours or the bots'. The monsters fight their own way.
--     Upset week: every opponent is SPECIAL_UPSET_LEVELS levels above your monster; monsters up to level
--       SPECIAL_UPSET_MOST may join.
--     Fresh catch: only a monster made official this week (at a soul screener) may join.
--   Any monster level may join (but see upset week): your opponent's level follows yours, from 3 above you at rank 1 to
--   2 below at rank 10. Ten ranks, filled by bot trainers (any bot, also one on another ladder) whose monsters fit the
--   week's rules. You join and book challenges at any cage's registrar, and the match runs in that cage.
--   Challenges work as on the four ladders: up to 2 ranks above you, a win swaps your places, and while you're away
--   bots challenge you too (you drop at most once a day here). As the special ladder's monsters follow your level,
--   those away challenges compare discipline and feral skills, not levels.
--   Each week, before the ladder empties for the next week's rules, ranks 1, 2 and 3 are paid (SPECIAL_WEEKLY_GIL and
--   SPECIAL_WEEKLY_JETTONS). Joining doesn't move your monster off one of the four ladders.
-- Not retail: retail had no ladders. The week's rules are fixed in order below; the bots don't sign up at the Pit's NPCs.
-- Kept in server variables ([PitLadder]special:<rank>, [PitSpecial]Week) and character variables ([Pankration]Special,
-- [Pankration]SpecialPower, [Pankration]SpecialDrop, and a bot's monster as [PitLadder6]...).
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.pankration = xi.pankration or {}

xi.pankration.SPECIAL_RANKS        = 10
xi.pankration.SPECIAL_REF_LEVEL    = 30 -- the level away challenges are compared at
xi.pankration.SPECIAL_UPSET_LEVELS = 5  -- upset week: opponents this many levels above you
xi.pankration.SPECIAL_UPSET_MOST   = 45 -- upset week: the highest level that may join
xi.pankration.SPECIAL_WEEKLY_GIL     = { 1500, 750, 375 }
xi.pankration.SPECIAL_WEEKLY_JETTONS = { 300, 200, 100 }

xi.pankration.specialVars =
{
    MEMBER   = '[Pankration]Special',      -- the special ladder's number (6) while you're on it
    POWER    = '[Pankration]SpecialPower', -- your monster's strength there when you last booked
    DROP_DAY = '[Pankration]SpecialDrop',  -- the day a bot last beat you there while you were away
}

local weekVar = '[PitSpecial]Week' -- the week the ladder's ranks belong to, plus 1 (0: never set up)

-- The rules, in the order the weeks take them.
xi.pankration.specialRules =
{
    { key = 'family', name = 'Family week',     text = 'only %s may fight' },
    { key = 'bare',   name = 'Bare hands',      text = 'only the innate feral skill fights' },
    { key = 'silent', name = 'Silent trainers', text = 'no orders, the monsters fight their own way' },
    { key = 'upset',  name = 'Upset week',      text = 'every opponent is %d levels above your monster, which may be at most level %d' },
    { key = 'fresh',  name = 'Fresh catch',     text = 'only a monster made official this week' },
}

-- The families a family week picks, in turn (data/ecosystems.yaml; pankration_pool_groups.lua has their pools).
xi.pankration.specialFamilies =
{
    { key = 'beast',    name = 'Beasts' },
    { key = 'vermin',   name = 'Vermin' },
    { key = 'plantoid', name = 'Plantoids' },
    { key = 'bird',     name = 'Birds' },
    { key = 'lizard',   name = 'Lizards' },
    { key = 'amorph',   name = 'Amorphs' },
    { key = 'aquan',    name = 'Aquans' },
    { key = 'undead',   name = 'Undead' },
    { key = 'arcana',   name = 'Arcana' },
    { key = 'demon',    name = 'Demons' },
    { key = 'dragon',   name = 'Dragons' },
}

local function system(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function sendMenu(player, menu)
    player:timer(50, function(p)
        -- (2026-12-18) made to fit the one chat packet a menu travels in (pankration_shop.lua fitMenu)
        p:customMenu(xi.pankration.fitMenu and xi.pankration.fitMenu(p, menu) or menu)
    end)
end

local function isBot(id)
    return BotIsBot ~= nil and BotIsBot(id) == true
end

local function getVar(id, name)
    local player = GetPlayerByID(id)
    if player then
        return player:getCharVar(name)
    end

    return GetCharVar(id, name) or 0
end

local function setVar(id, name, value)
    local player = GetPlayerByID(id)
    if player then
        player:setCharVar(name, value)
        return
    end

    SetCharVar(id, name, value)
end

-----------------------------------
-- Families
-----------------------------------
-- Pool ID -> ecosystem key, made once from pankration_pool_groups.lua.
local poolFamily = nil

xi.pankration.poolFamily = function(poolId)
    if not poolFamily then
        poolFamily = {}
        for key, pools in pairs(xi.pankration.ecosystemPools or {}) do
            for _, id in ipairs(pools) do
                poolFamily[id] = key
            end
        end
    end

    return poolFamily[poolId]
end

-- Pools a bot's monster can come from in this family: the computer's own picks if there are any, otherwise any pool
-- of the family that can come onto the field.
local function familyPools(familyKey)
    local inFamily = {}
    for _, id in ipairs((xi.pankration.ecosystemPools or {})[familyKey] or {}) do
        inFamily[id] = true
    end

    local list = {}
    for _, id in ipairs(xi.pankration.opponentPools or {}) do
        if inFamily[id] then
            table.insert(list, id)
        end
    end

    if #list > 0 then
        return list
    end

    for _, id in ipairs((xi.pankration.ecosystemPools or {})[familyKey] or {}) do
        if xi.pankration.pools[id] then
            table.insert(list, id)
        end
    end

    return list
end

-----------------------------------
-- The week's ladder
-----------------------------------
-- How many levels above yours the opponent at this rank fights: 3 at rank 1 down to -2 at rank 10.
xi.pankration.specialOffset = function(rank)
    local ranks = xi.pankration.SPECIAL_RANKS
    local place = math.min(math.max(rank, 1), ranks)
    return 3 - math.floor((place - 1) * 5 / (ranks - 1) + 0.5)
end

-- The rule and the family (for a family week) of this week.
xi.pankration.specialRuleOf = function(week)
    local rules = xi.pankration.specialRules
    local rule  = rules[week % #rules + 1]
    local family
    if rule.key == 'family' then
        local families = xi.pankration.specialFamilies
        family = families[math.floor(week / #rules) % #families + 1]
    end

    return rule, family
end

local function ruleText(rule, family)
    if rule.key == 'family' then
        return string.format(rule.text, family.name)
    elseif rule.key == 'upset' then
        return string.format(rule.text, xi.pankration.SPECIAL_UPSET_LEVELS, xi.pankration.SPECIAL_UPSET_MOST)
    end

    return rule.text
end

-- The special ladder for this week, in the shape xi.pankration.ladders has, with the hooks pankration_ladder.lua
-- looks for: fits (a bot's monster keeps to the rules), pools, power (away challenges) and adjust (the opponent).
xi.pankration.buildSpecial = function(week)
    local rule, family = xi.pankration.specialRuleOf(week)
    local bare         = rule.key == 'bare'
    local upset        = rule.key == 'upset' and xi.pankration.SPECIAL_UPSET_LEVELS or 0
    local name         = rule.key == 'family' and string.format('%s week', family.name) or rule.name

    local ladder =
    {
        key           = 'special',
        name          = name,
        rule          = rule.key,
        family        = family and family.key or nil,
        text          = ruleText(rule, family),
        week          = week,
        low           = 1,
        high          = xi.pankration.LEVEL_CAP or 50,
        ranks         = xi.pankration.SPECIAL_RANKS,
        skills        = bare and { 1, 1 } or { 3, 4 },
        discipline    = { 30, 80 },
        orderChance   = rule.key == 'silent' and 0 or 45,
        ownPercent    = 10,
        counter       = false,
        weeklyGil     = xi.pankration.SPECIAL_WEEKLY_GIL,
        weeklyJettons = xi.pankration.SPECIAL_WEEKLY_JETTONS,
        relative      = true,
        sharesBots    = true,
        memberVar     = xi.pankration.specialVars.MEMBER,
        dropVar       = xi.pankration.specialVars.DROP_DAY,
        rules         = { bare = bare, silent = rule.key == 'silent' },
    }

    ladder.fits = function(mon)
        if family and xi.pankration.poolFamily(mon.poolId) ~= family.key then
            return false
        end

        if bare and #mon.feralSkills > 1 then
            return false
        end

        return true
    end

    if family then
        ladder.pools = function()
            return familyPools(family.key)
        end
    end

    ladder.power = function(id, rank)
        if not isBot(id) then
            return getVar(id, xi.pankration.specialVars.POWER)
        end

        local level = xi.pankration.SPECIAL_REF_LEVEL + xi.pankration.specialOffset(rank) + upset
        local mon   = xi.pankration.ladderMonster(xi.pankration.SPECIAL, id)
        if not mon then
            return xi.pankration.ladderPower(level, 0, 0)
        end

        return xi.pankration.ladderPower(level, mon.discipline, #mon.feralSkills)
    end

    -- The opponent for your monster: its level follows yours, and the week's rules hold for it too.
    ladder.adjust = function(opponent, data, rank)
        local level    = (data and data.level or xi.pankration.SPECIAL_REF_LEVEL) + xi.pankration.specialOffset(rank) + upset
        opponent.level = math.max(1, math.min(ladder.high, level))
        if bare then
            local skills = {}
            if opponent.feralSkills[1] then
                skills[1] = opponent.feralSkills[1]
            end

            opponent.feralSkills = skills
        end

        if rule.key == 'silent' then
            opponent.orderChance = 0
        end

        return opponent
    end

    return ladder
end

-----------------------------------
-- Your monster and the rules
-----------------------------------
local function innateOnly(data)
    local innate = (data.feralSkills or {})[xi.pankration.INNATE_SLOT]
    return (innate and (innate.skillId or 0) > 0) and 1 or 0
end

-- How strong your monster is on the special ladder, for away challenges: level left out, as the opponents follow it.
local function specialPower(data, ladder)
    local skills = ladder.rules.bare and innateOnly(data) or xi.pankration.skillCount(data)
    return xi.pankration.ladderPower(xi.pankration.SPECIAL_REF_LEVEL, data.discipline, skills)
end

-- Whether your monster may fight on this week's special ladder, and if not, why.
xi.pankration.specialAllows = function(player, data)
    local ladder = xi.pankration.specialLadder
    if not ladder then
        return false, 'The special ladder isn\'t set up yet. Ask again in a moment.'
    end

    if ladder.family and xi.pankration.poolFamily(data.poolId) ~= ladder.family then
        return false, string.format('This week is %s: %s.', ladder.name, ladder.text)
    end

    if ladder.rule == 'upset' and data.level > xi.pankration.SPECIAL_UPSET_MOST then
        return false, string.format('This week is %s: monsters up to level %d may fight, and yours is level %d.', ladder.name, xi.pankration.SPECIAL_UPSET_MOST, data.level)
    end

    if
        ladder.rule == 'fresh' and
        player:getCharVar(xi.pankration.vars.OFFICIAL_WEEK) ~= ladder.week + 1
    then
        return false, string.format('This week is %s: %s, and yours was made official before this week.', ladder.name, ladder.text)
    end

    return true, nil
end

xi.pankration.specialRank = function(id)
    if getVar(id, xi.pankration.specialVars.MEMBER) ~= xi.pankration.SPECIAL then
        return nil
    end

    return xi.pankration.ladderRankOf(xi.pankration.SPECIAL, id)
end

xi.pankration.joinSpecial = function(player)
    local ladder = xi.pankration.specialLadder
    local data   = xi.pankration.officialData(player)
    if not data then
        system(player, 'Bring your official soul reflector with a monster in it to join a ladder.')
        return false
    end

    local allowed, why = xi.pankration.specialAllows(player, data)
    if not allowed then
        system(player, why)
        return false
    end

    local id   = player:getID()
    local list = xi.pankration.fillLadder(xi.pankration.SPECIAL)
    if xi.pankration.ladderRankOf(xi.pankration.SPECIAL, id) then
        system(player, 'You\'re on the special ladder already.')
        return false
    end

    while #list > ladder.ranks do
        table.remove(list)
    end

    table.insert(list, id)
    xi.pankration.saveLadderRanks(xi.pankration.SPECIAL, list)
    player:setCharVar(xi.pankration.specialVars.MEMBER, xi.pankration.SPECIAL)
    player:setCharVar(xi.pankration.specialVars.POWER, specialPower(data, ladder))
    xi.pankration.saveSnapshot(player, data)
    system(player, string.format('You joined this week\'s special ladder, %s, below rank %d. This week: %s. It starts over on Monday.', ladder.name, ladder.ranks, ladder.text))
    return true
end

xi.pankration.leaveSpecial = function(player)
    local id   = player:getID()
    local list = xi.pankration.ladderRanks(xi.pankration.SPECIAL)
    for rank, who in ipairs(list) do
        if who == id then
            table.remove(list, rank)
            break
        end
    end

    xi.pankration.saveLadderRanks(xi.pankration.SPECIAL, list)
    player:setCharVar(xi.pankration.specialVars.MEMBER, 0)
    xi.pankration.fillLadder(xi.pankration.SPECIAL)
    system(player, 'You left this week\'s special ladder.')
end

-- Books a challenge on the special ladder, in the cage whose registrar you're talking to.
xi.pankration.bookSpecial = function(player, cage, rank)
    local data = xi.pankration.canBook(player)
    if not data then
        return false
    end

    local allowed, why = xi.pankration.specialAllows(player, data)
    if not allowed then
        system(player, why)
        return false
    end

    local id     = player:getID()
    local myRank = xi.pankration.specialRank(id)
    if not myRank then
        system(player, 'Join the special ladder first.')
        return false
    end

    local blocked = player:getCharVar(xi.pankration.ladderVars.BLOCK)
    local ok      = false
    for _, target in ipairs(xi.pankration.challengeTargets(xi.pankration.SPECIAL, myRank, 0, blocked)) do
        if target == rank then
            ok = true
        end
    end

    if not ok then
        system(player, 'You can\'t challenge that rank now. Look at the ladder again.')
        return false
    end

    local ladder   = xi.pankration.specialLadder
    local targetId = xi.pankration.ladderRanks(xi.pankration.SPECIAL)[rank]
    xi.pankration.book(player, cage, xi.pankration.SPECIAL, rank, targetId, data)
    player:setCharVar(xi.pankration.specialVars.POWER, specialPower(data, ladder))
    system(player, string.format('Your special ladder challenge against %s (rank %d) is booked. %s will take you to the %s cage\'s command platform.',
        xi.pankration.trainerName(targetId), rank, cage.official, cage.name))
    return true
end

-----------------------------------
-- The weekly change
-----------------------------------
-- Pays ranks 1-3 if they're players, and takes everyone off the ladder. Returns how many were paid.
xi.pankration.closeSpecialWeek = function()
    local list = xi.pankration.ladderRanks(xi.pankration.SPECIAL)
    local paid = 0
    for rank, id in ipairs(list) do
        if not isBot(id) then
            if rank <= 3 then
                local gil     = xi.pankration.SPECIAL_WEEKLY_GIL[rank]
                local jettons = xi.pankration.SPECIAL_WEEKLY_JETTONS[rank]
                xi.pankration.pay(id, gil, jettons)
                local player = GetPlayerByID(id)
                if player then
                    system(player, string.format('Weekly Pit standings: rank %d of the special ladder pays %d gil and %d jettons.', rank, gil, jettons))
                end

                paid = paid + 1
            end

            setVar(id, xi.pankration.specialVars.MEMBER, 0)
        end
    end

    xi.pankration.saveLadderRanks(xi.pankration.SPECIAL, {})
    return paid
end

-- pankration_ladder.lua's tick: a new week closes the old special ladder and sets up the new one.
xi.pankration.specialTick = function(t)
    local week    = xi.pankration.weekOf(t)
    local stored  = GetServerVariable(weekVar) or 0
    local newWeek = stored ~= week + 1
    if newWeek then
        if stored > 0 then
            -- The server was down when the week changed: the old week's ladder is built again, so it can be paid and
            -- emptied. Without it ladderDef has no special ladder, and this tick failed here every second for good.
            if not xi.pankration.specialLadder then
                xi.pankration.specialLadder = xi.pankration.buildSpecial(stored - 1)
            end

            xi.pankration.closeSpecialWeek()
        end

        SetServerVariable(weekVar, week + 1)
    end

    if not xi.pankration.specialLadder or xi.pankration.specialLadder.week ~= week then
        xi.pankration.specialLadder = xi.pankration.buildSpecial(week)
        local list = xi.pankration.fillLadder(xi.pankration.SPECIAL)
        -- A new week brings the bots new monsters for its rules.
        if newWeek then
            for _, id in ipairs(list) do
                local mon = isBot(id) and xi.pankration.newLadderMonster(xi.pankration.SPECIAL, id)
                if mon then
                    xi.pankration.saveLadderMonster(xi.pankration.SPECIAL, id, mon)
                end
            end
        end
    end
end

-----------------------------------
-- The registrars' special ladder menu
-----------------------------------
local function standings(player)
    local ladder = xi.pankration.specialLadder
    system(player, string.format('This week\'s special ladder, %s: %s. Any cage\'s registrar books it.', ladder.name, ladder.text))
    for _, line in ipairs(xi.pankration.standingLines(xi.pankration.SPECIAL, player:getID())) do
        system(player, line)
    end
end

xi.pankration.showSpecial = standings

xi.pankration.specialMenu = function(player, cage)
    local ladder = xi.pankration.specialLadder
    if not ladder then
        return
    end

    local id      = player:getID()
    local myRank  = xi.pankration.specialRank(id)
    local options = {}
    if myRank then
        local list    = xi.pankration.ladderRanks(xi.pankration.SPECIAL)
        local blocked = player:getCharVar(xi.pankration.ladderVars.BLOCK)
        for _, rank in ipairs(xi.pankration.challengeTargets(xi.pankration.SPECIAL, myRank, 0, blocked)) do
            table.insert(options, { string.format('Challenge rank %d: %s', rank, xi.pankration.trainerName(list[rank])), function(p)
                xi.pankration.bookSpecial(p, cage, rank)
            end })
        end
    else
        table.insert(options, { 'Join the special ladder', xi.pankration.joinSpecial })
    end

    table.insert(options, { 'Standings and this week\'s rules', standings })
    if myRank then
        table.insert(options, { 'Leave the special ladder', xi.pankration.leaveSpecial })
    end

    table.insert(options, { 'Never mind', function(p)
    end })

    local title = string.format('Special ladder: %s', ladder.name)
    if myRank then
        if myRank > ladder.ranks then
            title = string.format('%s: you\'re below rank %d', title, ladder.ranks)
        else
            title = string.format('%s: you\'re rank %d', title, myRank)
        end
    end

    sendMenu(player, { title = title, options = options })
end
