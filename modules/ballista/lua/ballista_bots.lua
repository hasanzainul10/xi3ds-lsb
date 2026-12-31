-----------------------------------
-- XI: Forever Offline: Ballista on demand, the bot players in a match (2026-12-21).
-- Your bots are real characters (modules/custom/cpp/bots.cpp), so they hold a place in the match like a player does:
-- they /quarry for petras, knock out the other side for Gate Breach, throw at the rook, /sprint, use what they dig up,
-- fall, and get up again. The engine's rules and waiting times are the same for them as for you.
--
-- Half a side hunts and half digs. A hunter guards the rook and goes for whoever is near, petra carriers first. A
-- digger digs away from the rook, where petras are common, then looks for a kill once it carries enough. Everybody
-- who holds petras and Gate Breach runs for the nearest rook. Healers cure their side, mages cast, the rest fight.
--
-- That is Ballista. How they play Brenner is in brenner_bots.lua, with the same hands (botPlay.kit).
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.ballista = xi.ballista or {}
xi.ballista.bots = xi.ballista.bots or {}

local botPlay = xi.ballista.bots
local play    = xi.ballista.play

local healers = set{ xi.job.WHM, xi.job.RDM, xi.job.SCH }
local casters = set{ xi.job.BLM, xi.job.RDM, xi.job.SCH, xi.job.WHM, xi.job.SMN, xi.job.GEO }
local tanks   = set{ xi.job.PLD, xi.job.NIN, xi.job.WAR, xi.job.RUN }

-- Spells by strength, the strongest first, with the level each job learns them at.
local cures =
{
    { id = 4, mp = 88, WHM = 41, RDM = 48, PLD = 55, SCH = 55 },
    { id = 3, mp = 46, WHM = 21, RDM = 26, PLD = 30, SCH = 30 },
    { id = 2, mp = 24, WHM = 11, RDM = 14, PLD = 17, SCH = 17 },
    { id = 1, mp =  8, WHM =  1, RDM =  3, PLD =  5, SCH =  5 },
}

local nukes =
{
    { id = 165, mp = 91, BLM = 46, RDM = 60, DRK = 72 }, -- Thunder II
    { id = 150, mp = 75, BLM = 42, RDM = 55, DRK = 66 }, -- Blizzard II
    { id = 145, mp = 68, BLM = 38, RDM = 50, DRK = 60 }, -- Fire II
    { id = 155, mp = 59, BLM = 34, RDM = 45, DRK = 54 }, -- Aero II
    { id = 160, mp = 43, BLM = 26, RDM = 35, DRK = 42 }, -- Stone II
    { id = 149, mp = 30, BLM = 17, RDM = 24, DRK = 29 }, -- Blizzard
    { id = 144, mp = 24, BLM = 13, RDM = 19, DRK = 23 }, -- Fire
    { id = 154, mp = 18, BLM =  9, RDM = 14, DRK = 17 }, -- Aero
    { id = 159, mp =  9, BLM =  1, RDM =  4, DRK =  5 }, -- Stone
    { id =  29, mp = 57, WHM = 30, PLD = 34 },           -- Banish II
    { id =  28, mp = 15, WHM =  5, PLD =  7 },           -- Banish
}

-- What a fighter uses when its target is close. self: on itself.
local abilities =
{
    [xi.job.WAR] = { { id = xi.jobAbility.BERSERK,     level = 15, self = true }, { id = xi.jobAbility.WARCRY, level = 35, self = true } },
    [xi.job.MNK] = { { id = xi.jobAbility.FOCUS,       level = 25, self = true }, { id = xi.jobAbility.DODGE,  level = 15, self = true } },
    [xi.job.DRK] = { { id = xi.jobAbility.LAST_RESORT, level = 15, self = true }, { id = xi.jobAbility.WEAPON_BASH, level = 20 } },
    [xi.job.PLD] = { { id = xi.jobAbility.SENTINEL,    level = 30, self = true }, { id = xi.jobAbility.SHIELD_BASH, level = 15 } },
    [xi.job.SAM] = { { id = xi.jobAbility.MEDITATE,    level = 30, self = true } },
    [xi.job.DRG] = { { id = xi.jobAbility.JUMP,        level = 10 }, { id = xi.jobAbility.HIGH_JUMP, level = 35 } },
    [xi.job.RNG] = { { id = xi.jobAbility.SHARPSHOT,   level =  1, self = true }, { id = xi.jobAbility.BARRAGE, level = 30, self = true } },
}

-- Digs that heal, the strongest first.
local healingItems =
{
    xi.item.MEGALIXIR,
    xi.item.HI_ELIXIR,
    xi.item.ELIXIR,
    xi.item.MAX_POTION,
    xi.item.X_POTION,
    xi.item.HI_POTION,
    xi.item.POTION,
}

local manaItems =
{
    xi.item.PRO_ETHER,
    xi.item.SUPER_ETHER,
    xi.item.HI_ETHER,
    xi.item.ETHER,
}

-- Hostile things a player throws at the other side need a target; these a bot uses on itself in a fight.
local fightItems =
{
    xi.item.DAEDALUS_WING,
    xi.item.REVITALIZER,
    xi.item.BOTTLE_OF_BODY_BOOST,
}

local function jobKey(bot)
    return xi.jobName and xi.jobName[bot:getMainJob()] and xi.jobName[bot:getMainJob()][1] or ''
end

-----------------------------------
-- Choosing the bots
-----------------------------------
-- A bot that belongs to nobody and does nothing that others wait for. relaxed: one out hunting alone will do too.
local function isFree(id, relaxed)
    local bot = GetPlayerByID(id)
    if
        not bot or
        not BotIsOnline(id) or
        bot:isDead() or
        bot:isEngaged() or
        bot:getPartySize() > 1 or
        bot:getBattlefield() or
        bot:getInstance()
    then
        return nil
    end

    if xi.v2 and xi.v2.member and xi.v2.member.heldBy(bot) then
        return nil
    end

    local match = xi.ballista.match
    if match and match.bots[id] then
        return nil
    end

    local st = xi.bots.state(id)
    if not st or st.bf then
        return nil
    end

    if
        not relaxed and
        (st.hunt or st.quest or st.task or st.errand or st.trip)
    then
        return nil
    end

    return bot
end

botPlay.isAnyOnline = function()
    for id in pairs(BotList and BotList() or {}) do
        if BotIsOnline(id) then
            return true
        end
    end

    return false
end

-- Up to count free bots around this level. With a cap anyone at or over it will do, since the cap evens them out.
botPlay.pick = function(count, level, isCapped)
    local found = {}
    local taken = {}

    for _, relaxed in ipairs({ false, true }) do
        for id in pairs(BotList()) do
            local bot = not taken[id] and isFree(id, relaxed) or nil
            if bot then
                local gap = bot:getMainLvl() - level
                if isCapped and gap > 0 then
                    gap = 0
                end

                -- Far too weak, or far too strong without a cap, is no match at all.
                if math.abs(gap) <= 10 then
                    taken[id] = true
                    table.insert(found, { bot = bot, gap = math.abs(gap) + (relaxed and 20 or 0) + math.randomFloat(0, 1) })
                end
            end
        end

        if #found >= count then
            break
        end
    end

    table.sort(found, function(a, b)
        return a.gap < b.gap
    end)

    -- Healers first, then tanks: dealt out in turn, each side gets its share of both.
    local chosen = {}
    for index = 1, math.min(count, #found) do
        table.insert(chosen, found[index].bot)
    end

    local function rank(bot)
        local job = bot:getMainJob()
        return healers[job] and 1 or tanks[job] and 2 or 3
    end

    table.sort(chosen, function(a, b)
        if rank(a) ~= rank(b) then
            return rank(a) < rank(b)
        end

        return a:getID() < b:getID()
    end)

    return chosen
end

-- Every second bot of a side digs. Healers and mages dig first: they make poor hunters.
botPlay.roleFor = function(bot, match, teamIdx)
    if match.game.roleFor then
        return match.game.roleFor(bot, match, teamIdx)
    end

    local hunters, diggers = 0, 0
    for _, member in pairs(match.bots) do
        if member.team == teamIdx then
            if member.role == 'hunter' then
                hunters = hunters + 1
            else
                diggers = diggers + 1
            end
        end
    end

    if hunters == diggers then
        return casters[bot:getMainJob()] and 'digger' or 'hunter'
    end

    return hunters < diggers and 'hunter' or 'digger'
end

-- Leaves its own life for the match.
botPlay.enlist = function(bot, member)
    local id = bot:getID()
    local st = xi.bots.state(id)
    if st then
        st.hunt, st.quest, st.task, st.errand, st.trip, st.seek = nil, nil, nil, nil, nil, nil
        st.life, st.goHome = nil, nil
    end

    BotHeal(id, false)
    BotStop(id)
    member.sentAt = GetSystemTime()
    xi.ballista.sendToCamp(bot, member.team, member.place)
end

-- Back to its own life, by way of home.
botPlay.discharge = function(bot)
    local id = bot:getID()
    if bot:isEngaged() then
        BotAttackOff(id)
    end

    BotStop(id)

    local st = xi.bots.state(id)
    if st then
        st.goHome = true
        st.deadWait = nil
    end
end

-- The bot of this side whose place a player takes: the one that scored least.
botPlay.leastUseful = function(match, teamIdx)
    local best
    local bestPoints = math.huge
    for id, member in pairs(match.bots) do
        if member.team == teamIdx then
            local bot    = GetPlayerByID(id)
            local entry  = bot and bot:getConflictEntry() or nil
            local points = entry and entry:getPoints() + entry:getHeldPetras() or 0
            if points < bestPoints then
                best, bestPoints = id, points
            end
        end
    end

    return best
end

-----------------------------------
-- Seeing the field. Read once a second for everybody.
-----------------------------------
local field = { at = 0 }

local function look(conflict)
    local t = GetSystemTime()
    if field.at == t then
        return field
    end

    field = { at = t, side = { [0] = {}, [1] = {} }, on = {}, target = {}, rooks = {} }
    field.side[0], field.side[1] = conflict:getTeamPlayers()

    for teamIdx = 0, 1 do
        for _, player in pairs(field.side[teamIdx]) do
            local target = player:isEngaged() and player:getTarget() or nil
            if target then
                field.on[target:getID()]     = (field.on[target:getID()] or 0) + 1
                field.target[player:getID()] = target:getID()
            end
        end
    end

    xi.conflict.forEachRook(conflict, function(rook)
        table.insert(field.rooks, rook)
    end)

    return field
end

local function nearestRook(bot, seen)
    local best
    local bestDistance = math.huge
    for _, rook in ipairs(seen.rooks) do
        local distance = bot:checkDistance(rook)
        if distance < bestDistance then
            best, bestDistance = rook, distance
        end
    end

    return best, bestDistance
end

-- Helping a teammate brings a foe down, and only a foe that falls opens the rook. More than three on one is a waste.
local function crowdScore(attackers)
    if attackers == 0 then
        return 0
    end

    return attackers < 3 and -6 or 10
end

-- The foe worth going for within reach: near, weak, already fought by a teammate, and above all carrying petras.
-- hunterId: only a foe that is after this one (a digger defends itself, and digs on otherwise).
local function chooseFoe(bot, seen, teamIdx, reach, hunterId)
    local best
    local bestScore = math.huge
    for _, foe in pairs(seen.side[1 - teamIdx]) do
        local distance = foe:isAlive() and bot:checkDistance(foe) or math.huge
        local isHidden = foe:hasStatusEffect(xi.effect.INVISIBLE) and distance > 8
        local isAfterIt = hunterId == nil or seen.target[foe:getID()] == hunterId
        if distance <= reach and isAfterIt and not isHidden then
            local entry = foe:getConflictEntry()
            local held  = entry and entry:getHeldPetras() or 0
            local score = distance + crowdScore(seen.on[foe:getID()] or 0) - math.min(held, 4) * 5 + foe:getHPP() * 0.1
            if score < bestScore then
                best, bestScore = foe, score
            end
        end
    end

    return best
end

-----------------------------------
-- Moving
-----------------------------------
-- Walks to a point. True while it is on its way there; the second answer is true when there is no way.
local function walkTo(bot, member, x, y, z, close)
    local id    = bot:getID()
    local here  = bot:getPos()
    local apart = math.sqrt((x - here.x) ^ 2 + (z - here.z) ^ 2)
    if apart <= (close or 3) then
        BotStop(id)
        return false
    end

    local entry = bot:getConflictEntry()
    local t     = GetSystemTime()
    if
        apart > play.SPRINT_FROM and
        entry:getHeldPetras() == 0 and
        t >= (member.sprintAt or 0) and
        not bot:isEngaged()
    then
        member.sprintAt = t + play.SPRINT_WAIT
        BotSprint(id)
    end

    local goal   = member.goal
    local isSame = goal and (goal.x - x) ^ 2 + (goal.z - z) ^ 2 < 4
    if isSame and BotIsMoving(id) then
        return true
    end

    member.goal = { x = x, y = y, z = z }

    local ground = bot:getZone():findClosestNavPoint({ x = x, y = y, z = z })
    if ground then
        x, y, z = ground.x, ground.y, ground.z
    end

    if BotMoveTo(id, x, y, z) then
        member.refused = 0
        return true
    end

    -- No way from here: beside the walking map a walk is refused, so it steps onto it. That failing too, back to camp.
    member.refused = (member.refused or 0) + 1
    local under = bot:getZone():findClosestNavPoint(here)
    if member.refused >= 12 or not under then
        member.refused = 0
        xi.ballista.sendToCamp(bot, member.team, member.place)
    elseif member.refused % 4 == 0 then
        bot:setPos(under.x, under.y, under.z, here.rot)
    end

    return true, true
end

local function standDown(bot)
    if bot:isEngaged() then
        BotAttackOff(bot:getID())
    end
end

-- Standing on one spot while it wants to walk: it tries another way, and in the end the camp.
local function isStuck(bot, member)
    local here = bot:getPos()
    local last = member.last
    local t    = GetSystemTime()
    if not last or (last.x - here.x) ^ 2 + (last.z - here.z) ^ 2 > 1 then
        member.last = { x = here.x, z = here.z, at = t }
        return false
    end

    return t - last.at > 20
end

-----------------------------------
-- What it does in a turn, the first that applies
-----------------------------------
local function hasTemp(bot, itemId)
    return bot:hasItem(itemId, xi.inv.TEMP_ITEMS)
end

local function itemTurn(bot, member, isFighting)
    local t = GetSystemTime()
    if t < (member.itemAt or 0) then
        return false
    end

    local lists = {}
    if bot:getHPP() < play.ITEM_AT then
        table.insert(lists, healingItems)
    end

    if bot:getMaxMP() > 0 and bot:getMPP() < 25 then
        table.insert(lists, manaItems)
    end

    if isFighting and bot:getTP() < 1000 then
        table.insert(lists, fightItems)
    end

    for _, list in ipairs(lists) do
        for _, itemId in ipairs(list) do
            if hasTemp(bot, itemId) then
                member.itemAt = t + 8
                BotStop(bot:getID())
                return bot:useTempItem(itemId)
            end
        end
    end

    return false
end

local function bestSpell(bot, list)
    local job   = jobKey(bot)
    local level = bot:getMainLvl()
    local mp    = bot:getMP()
    for _, spell in ipairs(list) do
        if
            spell[job] and
            level >= spell[job] and
            mp >= spell.mp and
            bot:hasSpell(spell.id) and
            not bot:hasRecast(xi.recast.MAGIC, spell.id)
        then
            return spell.id
        end
    end

    return nil
end

local function cureTurn(bot, member, seen)
    local t = GetSystemTime()
    if t < (member.castAt or 0) or bot:hasStatusEffect(xi.effect.SILENCE) then
        return false
    end

    local worst
    local worstHPP = play.CURE_AT
    for _, ally in pairs(seen.side[member.team]) do
        if
            ally:isAlive() and
            ally:getHPP() < worstHPP and
            bot:checkDistance(ally) <= play.CURE_REACH
        then
            worst, worstHPP = ally, ally:getHPP()
        end
    end

    local spell = worst and bestSpell(bot, cures) or nil
    if not spell then
        return false
    end

    member.castAt = t + 3
    BotStop(bot:getID())

    return BotCast(bot:getID(), spell, worst)
end

local function scoreTurn(bot, member, seen, entry)
    if entry:getHeldPetras() < 1 or not entry:canScore() then
        return false
    end

    local rook, distance = nearestRook(bot, seen)
    if not rook then
        return false
    end

    standDown(bot)
    member.busy = 'scoring'

    if distance > play.THROW_REACH then
        local pos = rook:getPos()
        walkTo(bot, member, pos.x, pos.y, pos.z, play.THROW_REACH - 1)
        return true
    end

    BotStop(bot:getID())

    local t = GetSystemTime()
    if t >= (member.throwAt or 0) then
        member.throwAt = t + play.THROW_EVERY
        bot:delStatusEffect(xi.effect.INVISIBLE)
        BotTalk(bot:getID(), rook)
    end

    return true
end

-- The strongest weapon skill its weapon allows: ids come in sixteens by weapon type, hand-to-hand first
-- (the same table the field parties use, crowds_data.lua).
local function weaponSkill(bot)
    local okData, data = pcall(require, 'modules/custom/lua/crowds_data')
    local list         = okData and data.ws and data.ws[jobKey(bot)] or {}
    local weaponType   = math.max(1, bot:getWeaponSkillType(xi.slot.MAIN))
    local firstId      = (weaponType - 1) * 16
    local level        = bot:getMainLvl()
    local best
    for _, row in ipairs(list) do
        if row[1] <= level and row[2] >= firstId and row[2] < firstId + 16 then
            best = row[2]
        end
    end

    return best
end

local function fightTurn(bot, member, st, foe)
    local id       = bot:getID()
    local job      = bot:getMainJob()
    local t        = GetSystemTime()
    local distance = bot:checkDistance(foe)

    member.busy  = 'fighting'
    member.foeAt = t

    -- A mage keeps its distance while it has the MP for it.
    if
        casters[job] and
        distance <= play.CURE_REACH and
        t >= (member.castAt or 0) and
        not bot:hasStatusEffect(xi.effect.SILENCE)
    then
        local spell = bestSpell(bot, nukes)
        if spell then
            member.castAt = t + 6
            BotStop(id)
            if BotCast(id, spell, foe) then
                return
            end
        end
    end

    if
        job == xi.job.RNG and
        distance > 5 and
        distance <= 20 and
        t >= (member.shotAt or 0)
    then
        member.shotAt = t + 8
        BotStop(id)
        if BotShoot(id, foe) then
            return
        end
    end

    xi.bots.attackTurn(bot, st, foe)

    if distance > 2.6 then
        BotFollow(id, foe, 2)
        return
    end

    if bot:getTP() >= 1000 and t >= (member.skillAt or 0) then
        local skill = weaponSkill(bot)
        if skill then
            member.skillAt = t + 4
            BotWeaponSkill(id, skill, foe)
            return
        end
    end

    if t < (member.abilityAt or 0) then
        return
    end

    member.abilityAt = t + 4
    member.tried     = member.tried or {}
    for _, ability in ipairs(abilities[job] or {}) do
        if
            bot:getMainLvl() >= ability.level and
            t >= (member.tried[ability.id] or 0) and
            not bot:hasRecast(xi.recast.ABILITY, GetAbility(ability.id):getRecastID())
        then
            -- A refused one (Shield Bash with no shield on) starts no recast, so it is not tried again at once.
            member.tried[ability.id] = t + 30
            BotAbility(id, ability.id, ability.self and bot or foe)
            return
        end
    end
end

-- A spot this far from the rook that it can walk to.
local function digSpot(bot, seen)
    local rook = nearestRook(bot, seen)
    local pos  = rook and rook:getPos() or bot:getPos()
    local here = bot:getPos()
    local zone = bot:getZone()
    for _ = 1, 6 do
        local angle  = math.randomFloat(0, 2 * math.pi)
        local away   = math.randomFloat(play.DIG_NEAR, play.DIG_FAR)
        local x      = pos.x + math.cos(angle) * away
        local z      = pos.z + math.sin(angle) * away
        -- The field has several heights: the ground between its own and the rook's is tried first.
        local ground = zone:findClosestNavPoint({ x = x, y = (pos.y + here.y) / 2, z = z })
        if
            ground and
            (ground.x - x) ^ 2 + (ground.z - z) ^ 2 < 64 and
            (ground.x - pos.x) ^ 2 + (ground.z - pos.z) ^ 2 > play.DIG_NEAR * play.DIG_NEAR * 0.8
        then
            return ground
        end
    end

    return nil
end

local function digTurn(bot, member, seen)
    local id = bot:getID()
    local t  = GetSystemTime()
    standDown(bot)
    member.busy = 'digging'

    if t < (member.stillUntil or 0) then
        return
    end

    if
        not member.dig or
        member.digs >= play.DIGS_A_SPOT or
        isStuck(bot, member)
    then
        member.dig, member.digs, member.last = digSpot(bot, seen), 0, nil
        if not member.dig then
            -- No good ground found this turn: dig where it stands.
            member.dig = bot:getPos()
        end
    end

    local isWalking, isRefused = walkTo(bot, member, member.dig.x, member.dig.y, member.dig.z, 4)
    if isWalking then
        if isRefused then
            member.dig = nil
        end

        return
    end

    if t >= (member.digAt or 0) then
        member.digAt      = t + play.DIG_WAIT
        member.stillUntil = t + play.DIG_STILL
        member.digs       = member.digs + 1
        member.last       = nil
        BotStop(id)
        BotQuarry(id)
    end
end

-- Walks a ring around the rook, where the carriers have to come.
local function guardTurn(bot, member, seen)
    local rook = nearestRook(bot, seen)
    if not rook then
        return
    end

    standDown(bot)
    member.busy = 'guarding'

    local t = GetSystemTime()
    if not member.post or t >= member.postUntil or isStuck(bot, member) then
        local pos   = rook:getPos()
        local angle = math.randomFloat(0, 2 * math.pi)
        member.post      = { x = pos.x + math.cos(angle) * 12, y = pos.y, z = pos.z + math.sin(angle) * 12 }
        member.postUntil = t + math.randomInt(8, 16)
        member.last      = nil
    end

    local _, isRefused = walkTo(bot, member, member.post.x, member.post.y, member.post.z, 3)
    if isRefused then
        member.post = nil
    end
end

-- What a game's own file plays with.
botPlay.kit =
{
    walkTo    = walkTo,
    standDown = standDown,
    isStuck   = isStuck,
    fightTurn = fightTurn,
    chooseFoe = chooseFoe,
}

-- What it does in Ballista.
xi.ballista.games.ballista.turn = function(bot, st, member, entry, seen)
    local id = bot:getID()
    local t  = GetSystemTime()

    if scoreTurn(bot, member, seen, entry) then
        return
    end

    -- Petras are worth nothing without a kill, so whoever carries enough goes looking for one. With Gate Breach and
    -- empty hands it is the other way round: the breach runs out in minutes, so it digs.
    local held       = entry:getHeldPetras()
    local mustDig    = held == 0 and entry:canScore()
    local isHunting  = not mustDig and (member.role == 'hunter' or held >= play.CARRY_ENOUGH)
    local reach      = isHunting and (held > 0 and play.CARRIER_REACH or play.HUNTER_REACH) or play.DIGGER_REACH
    local defendedId = not isHunting and id or nil

    -- It stays on the foe it has until that one falls or gets away.
    local current = bot:isEngaged() and bot:getTarget() or nil
    local isLost  = current and (current:isDead() or bot:checkDistance(current) > play.LEASH)
    if isLost or current and defendedId and seen.target[current:getID()] ~= id then
        BotAttackOff(id)
        current = nil
    end

    local foe = current or chooseFoe(bot, seen, member.team, reach, defendedId)
    if foe then
        fightTurn(bot, member, st, foe)
        return
    end

    if isHunting and t - (member.foeAt or t) < play.BORED_AFTER then
        member.foeAt = member.foeAt or t
        guardTurn(bot, member, seen)
        return
    end

    -- A bored hunter digs at its spot, then guards again.
    if isHunting and member.digs == play.DIGS_A_SPOT then
        member.foeAt, member.digs = nil, 0
        return
    end

    digTurn(bot, member, seen)
end

-- One turn of a bot in a match.
botPlay.turn = function(bot, st)
    local match  = xi.ballista.match
    local member = match.bots[bot:getID()]
    local id     = bot:getID()
    local t      = GetSystemTime()

    -- The match gets it up again, not its own Home Point.
    st.deadWait = math.huge

    if bot:getZoneID() ~= match.game.zone then
        if t - member.sentAt > 20 then
            member.sentAt = t
            xi.ballista.sendToCamp(bot, member.team, member.place)
        end

        return
    end

    local entry    = bot:getConflictEntry()
    local conflict = entry and entry:getConflict() or nil
    if not conflict or not conflict:isCombatEnabled() then
        standDown(bot)
        BotStop(id)
        -- The cap takes gear off: it dresses for the new level before the gates open.
        if conflict and member.dressedFor ~= bot:getMainLvl() then
            member.dressedFor = bot:getMainLvl()
            local okGear, gear = pcall(require, 'modules/custom/lua/bots_gear')
            if okGear then
                pcall(gear.equipOwned, bot)
            end
        end

        return
    end

    if
        xi.bots.isCasting(bot) or
        bot:hasPreventActionEffect() or
        bot:isInEvent()
    then
        return
    end

    local seen = look(conflict)
    if itemTurn(bot, member, member.busy == 'fighting') then
        return
    end

    if cureTurn(bot, member, seen) then
        return
    end

    match.game.turn(bot, st, member, entry, seen)
end

-----------------------------------
-- Into the bots' own turn (modules/custom/lua/bots.lua calls xi.v2.arena.tick for every living bot; true ends its turn)
-----------------------------------
local arena = xi.v2 and xi.v2.arena or nil
if
    arena and
    type(arena.tick) == 'function' and
    arena.tick ~= xi.ballista.wrappedArenaTick
then
    local arenaTick = arena.tick
    xi.ballista.wrappedArenaTick = function(bot, st, leader)
        local match = xi.ballista.match
        if match and match.bots[bot:getID()] then
            local ok, why = pcall(botPlay.turn, bot, st)
            if not ok and GetSystemTime() >= (st.ballistaErrorAt or 0) then
                st.ballistaErrorAt = GetSystemTime() + 30
                print(string.format('[ballista] %s: %s', bot:getName(), tostring(why)))
            end

            return true
        end

        -- Your own squad waits where it is while you play: the field takes nobody without a place.
        if
            leader and
            xi.ballista.isField(leader:getZoneID()) and
            bot:getZoneID() ~= leader:getZoneID()
        then
            BotStop(bot:getID())
            return true
        end

        return arenaTick(bot, st, leader)
    end

    arena.tick = xi.ballista.wrappedArenaTick
end

-- The roster logs bots out when their session is over (modules/custom/lua/bots_life.lua). Not in the middle of a match.
local function keepOnline()
    local okLife, life = pcall(require, 'modules/custom/lua/bots_life')
    if not okLife or life.keep == xi.ballista.keepBot then
        return
    end

    local keep = life.keep
    xi.ballista.keepBot = function(id)
        local match = xi.ballista.match
        if match and match.bots[id] then
            return true
        end

        return keep and keep(id) or false
    end

    life.keep = xi.ballista.keepBot
end

if
    xi.bots and
    type(xi.bots.onTick) == 'function' and
    xi.bots.onTick ~= xi.ballista.wrappedBotTick
then
    local onTick = xi.bots.onTick
    xi.ballista.wrappedBotTick = function(...)
        keepOnline()

        local result = onTick(...)
        xi.ballista.beat()

        return result
    end

    xi.bots.onTick = xi.ballista.wrappedBotTick
end
