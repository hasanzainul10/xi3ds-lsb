-----------------------------------
-- Squadmates V2 (2026-12-26, Discord blitz): two things asked for in one party chat line, done by one bot in that order:
--
--     "Mira elemental seal then sleepga <t>", "divine seal then cure 4 Bob", "Lina elemental seal then sleepga add"
--
--   * An ability on itself, then one spell on one target. Nothing else: a longer line gets a plain answer.
--   * One bot does both: the one you name, else one that can do both now (a free one first).
--   * Nothing is used before the spell can be cast (known, MP, recast, the target is there), so the ability is not wasted.
--   * It finishes what it is doing, uses the ability, waits until the ability's effect is on it, and only then casts. Its own rules
--     and other requests wait all the while (it holds the bot's place in the request line), so no other spell takes the Seal.
--   * The target is the one meant when you wrote the line, and is looked at again before the ability and before the cast.
--   * Whatever stops it: it says why, and the rest is not done.
--
-- The words are read by custom/v2/words.lua and squad_requests.lua, as for a line with one request. bots.lua hands over its request
-- runner (E):
--   begin(id, fn), finish(id, run), run(run), canCast(bot, spellId), keep(bot), stand(bot) -> it had to stand up first,
--   claim(bot, spellId, target), say(bot, line), busy(bot), oneHour(bot) -> ability key
-----------------------------------
xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.chain = xi.v2.chain or {}
local C = xi.v2.chain

C.STEP_MS     = 250 -- between two looks
C.BUSY_SECS   = 60  -- it may finish what it is in (a long song) for this long
C.TRY_SECS    = 8   -- the ability is tried for this long once it is free
C.EFFECT_SECS = 4   -- the ability's effect has to be on it by then
C.RECAST_SECS = 20  -- a spell on recast is waited for this long, before the ability is used
C.open        = C.open or {} -- [bot id] = { key, until }: the same line typed again is not a second one

-- "a then b" -> a, b, more than two; nil: no such line
function C.split(text)
    local line = tostring(text or ''):gsub('^%s+', ''):gsub('%s+$', '')
    local from, to = line:lower():find('[%s,;]+then%s+')
    if from == nil or from == 1 then
        return nil
    end

    local second = line:sub(to + 1)
    return line:sub(1, from - 1), second, second:lower():find('%f[%w]then%f[^%w]') ~= nil
end

local function nice(key)
    return (tostring(key):lower():gsub('_', ' '))
end

local function nameOf(player, bot, target)
    if target:getID() == player:getID() then
        return 'you'
    end

    return target:getID() == bot:getID() and 'myself' or (target:getName():gsub('_', ' '))
end

-- the effect an ability leaves on its user, by its name (Elemental Seal, Manafont ...); nil: none to wait for (Convert)
local function effectOf(key)
    return key ~= nil and xi.effect[key] or nil
end

-- what the second half asks for: { tiers = { { id, name } best first }, target or nil (itself), enemy, add, dead, effect, asked } or nil
-- (no spell), or false, what to say
local function readSpell(player, text, bots)
    local W, P = xi.v2.words, xi.v2.party
    local line = W.expand(text)

    -- the words for buffs and cures ("cure", "haste me"), as Q.spells reads them
    local read = P ~= nil and P.requestRead ~= nil and P.requestRead(player, line, bots) or nil
    if read ~= nil and read.food then
        return false, 'an ability, then a spell: food is no spell'
    elseif read ~= nil and read.spell == nil then
        if #read.units == 0 then
            local words = read.said ~= nil and xi.v2.requests.SAID[read.said.kind] or nil
            return false, words ~= nil and words(player, read.said) or 'nothing to cast'
        end

        local unit = read.units[1]
        if #read.units > 1 then
            -- ("blink" is one unit for each bot: whoever does it casts it on itself)
            for _, other in ipairs(read.units) do
                if other.only == nil or other.key ~= unit.key then
                    return false, 'one spell on one target after the ability, please'
                end
            end
        end

        return { tiers = unit.tiers, target = unit.only == nil and unit.target or nil, dead = unit.dead, effect = unit.effect, asked = read.asked }
    end

    read = W.read(player, line)
    if read ~= nil and read.again ~= nil then -- ("cure him")
        return readSpell(player, read.again, bots)
    elseif read == nil then
        return nil
    elseif read.problem ~= nil then
        return false, read.problem
    elseif read.kind ~= 'spell' then
        return false, 'i can do an ability, then a spell'
    end

    local kind = type(SquadSpellKind) == 'function' and SquadSpellKind(read.id) or ''
    local out = { tiers = { { id = read.id, name = read.name } }, asked = read.asked, add = read.add }
    if kind == 'enemy' then
        if read.everyone then
            return false, 'one of us at a time for that'
        elseif read.foe == nil then
            return false, 'no enemy targeted for ' .. read.name
        end

        out.enemy, out.target = true, read.foe
    elseif kind == 'self' or (type(SquadSpellOnCaster) == 'function' and SquadSpellOnCaster(read.id)) then
        out.target = nil
    elseif read.group or read.everyone then
        return false, 'one spell on one target after the ability, please'
    else
        out.target, out.dead = read.who or player, kind == 'dead'
    end

    return out
end

-- the bot can do it all now. -> tier; or nil, why (a word or a line)
local function able(bot, job, E)
    local key = job.key == '2HR' and E.oneHour(bot) or job.key
    local id = key ~= nil and xi.jobAbility[key] or nil
    if id == nil or not xi.v2.requests.canUseAbility(bot, id) then
        return nil, "can't use " .. nice(job.key == '2HR' and 'my 2hr' or job.key) .. ' on this job'
    end

    local effect, ability = effectOf(key), GetAbility(id)
    local on = effect ~= nil and bot:hasStatusEffect(effect)
    if not on and ability ~= nil and bot:hasRecast(xi.recast.ABILITY, ability:getRecastID()) then
        return nil, nice(key) .. " isn't ready yet"
    end

    if job.target ~= nil and bot:checkDistance(job.target) > xi.v2.requests.REACH then
        return nil, 'too far away for ' .. nice(job.tiers[1].name)
    end

    local later, why = nil, nil
    for _, tier in ipairs(job.tiers) do
        local ok, reason = E.canCast(bot, tier.id)
        if ok and not bot:hasRecast(xi.recast.MAGIC, tier.id) then
            return tier, nil, key, id
        elseif ok then
            later = later or tier
        elseif why == nil or reason == 'mp' or reason == 'silenced' then
            why = reason
        end
    end

    if later ~= nil then
        return later, nil, key, id
    end

    return nil, string.format(xi.v2.requests.CANNOT[why] or xi.v2.requests.CANNOT.unknown, nice(job.tiers[1].name))
end

-- the target, looked up again (a handle kept in a timer can outlive its entity). -> entity; or nil, why not
local function target(bot, run)
    if run.own then
        return bot
    end

    local t = run.enemy and xi.v2.requests.mob(bot, run.targetId) or xi.bots.partyMember(run.playerId, run.targetId)
    if t == nil or t:getZoneID() ~= bot:getZoneID() then
        return nil, run.targetName .. ' is gone'
    elseif run.dead then
        return t:isDead() and t or nil, run.targetName .. ' is up again'
    elseif not t:isAlive() then
        return nil, run.targetName .. ' is down'
    elseif bot:checkDistance(t) > xi.v2.requests.REACH then
        return nil, run.targetName .. ' is too far away'
    elseif run.add and not xi.v2.words.isAdd(bot, run.spell.id, t) then
        return nil, run.targetName .. ' is no add to go on now'
    end

    return t
end

-- one bot, from the moment it is its turn
local function start(run, E)
    local Q = xi.v2.requests
    local started, freeAt, sentAt, usedAt, recastAt = os.time(), nil, nil, nil, nil

    local function stop(b, why)
        if why ~= nil and b ~= nil then
            E.say(b, why)
        end

        E.finish(run.botId, run)
    end

    local function cast(b)
        local t, why = target(b, run)
        if t == nil then
            stop(b, why .. ', no ' .. run.spellName)
            return
        end

        if not run.enemy then
            E.claim(b, run.spell.id, t)
        end

        E.run({
            casterId = run.botId, playerId = run.playerId, spellId = run.spell.id, spellName = run.spellName, queue = { t:getID() }, index = 1,
            tries = 0, rescanned = true, enemy = run.enemy, dead = run.dead, effect = run.effect, done = run.done, says = true,
            still = run.add and xi.v2.words.isAdd or nil,
        })
    end

    local function step(b)
        if not b:isAlive() then
            stop(nil)
            return
        end

        E.keep(b)
        if run.dead then -- (it does not go to its Home Point under the Raise you asked for: bots.lua raiseDue)
            local fallen = xi.bots.partyMember(run.playerId, run.targetId)
            if fallen ~= nil and fallen:isDead() then
                xi.bots.raiseDue(fallen, 12)
            end
        end

        local now = os.time()
        local wait = C.STEP_MS
        local on = run.abilityEffect ~= nil and b:hasStatusEffect(run.abilityEffect)
        if on then -- (it had it already, or has it now)
            cast(b)
            return
        elseif usedAt ~= nil then
            if run.abilityEffect == nil then
                if Q.free(b) then
                    cast(b)
                    return
                end
            elseif now - usedAt > C.EFFECT_SECS then
                stop(b, run.abilityName .. " didn't take, no " .. run.spellName)
                return
            end
        elseif sentAt ~= nil then
            -- (the ability state begins before the server looks at Amnesia and the like: Q.ability)
            sentAt = nil
            if b:hasRecast(xi.recast.ABILITY, run.recastId) then
                usedAt = now
            end
        elseif not Q.free(b) then
            freeAt = nil
            if now - started > C.BUSY_SECS then
                stop(b, "can't do that right now")
                return
            end
        else
            local t, why = target(b, run)
            local ok, reason = E.canCast(b, run.spell.id)
            if t == nil then
                stop(b, why .. ', i keep ' .. run.abilityName)
                return
            elseif not ok then
                stop(b, string.format(Q.CANNOT[reason] or Q.CANNOT.unknown, run.spellName))
                return
            elseif E.stand(b) then
                wait = 1500 -- (standing up takes a moment)
            elseif b:hasRecast(xi.recast.MAGIC, run.spell.id) then
                recastAt = recastAt or now
                if now - recastAt > C.RECAST_SECS then
                    stop(b, run.spellName .. ' is not ready yet, i keep ' .. run.abilityName)
                    return
                end
            elseif freeAt ~= nil and now - freeAt > C.TRY_SECS then
                stop(b, "can't use " .. run.abilityName .. ' right now')
                return
            else
                freeAt = freeAt or now
                if BotAbility(run.botId, run.abilityId, b) then
                    sentAt, wait = now, Q.LOOK_MS
                end
            end
        end

        b:timer(wait, step)
    end

    local bot = GetPlayerByID(run.botId)
    if bot == nil then
        stop(nil)
        return
    end

    step(bot)
end

-- a party chat line. bots: the ones it reaches. -> true when it was one of these (done, or answered)
function C.order(player, text, bots, E)
    local first, second, more = C.split(text)
    if first == nil or #bots == 0 then
        return false
    end

    local W, Q = xi.v2.words, xi.v2.requests
    local read = W.read(player, W.expand(first))
    if read == nil or read.kind ~= 'ability' or (read.vague and read.asked == nil) then
        return false -- (talk: "we kill it, then sleep", "focus then fire"; or no ability first)
    end

    local speaker = read.asked or bots[1]
    local function say(line)
        speaker:timer(math.random(500, 1200), function(b)
            E.say(b, line)
        end)

        return true
    end

    local job, problem = nil, nil
    if not more then
        job, problem = readSpell(player, second, read.asked and { read.asked } or bots)
        if job == nil then
            -- (a name, or a word it does not know: with a bot named it was meant for one of them)
            return read.asked ~= nil and say("i don't know what to do after " .. read.name) or false
        end
    end

    if more then
        return say('two steps at most: an ability, then a spell')
    elseif read.problem ~= nil then
        return say(read.problem)
    elseif read.everyone or read.group then
        return say('one of us at a time for that')
    elseif read.id ~= nil and type(BotAbilityNeedsEnemy) == 'function' and BotAbilityNeedsEnemy(read.id) then
        return say(read.name .. ' goes on an enemy, only one on myself can come first')
    elseif read.who ~= nil or read.foe ~= nil then
        return say('name the target after the spell, not after ' .. read.name)
    elseif job == false then
        return say(problem)
    elseif read.asked ~= nil and job.asked ~= nil and read.asked:getID() ~= job.asked:getID() then
        return say('one of us has to do both')
    end

    job.key = read.key

    -- who: the one you named, else one that can do both; a free one first, then the most MP
    local asked = read.asked or job.asked
    local best, why = nil, nil
    local mark = string.format('%s %d %d', job.key, job.tiers[1].id, job.target ~= nil and job.target:getID() or 0)
    for _, bot in ipairs(asked and { asked } or bots) do
        local open = C.open[bot:getID()]
        if open ~= nil and open.mark == mark and open.till > os.time() then
            return true -- (the same line again: it is on its way)
        end
    end

    for _, bot in ipairs(asked and { asked } or bots) do
        local tier, reason, key, id = able(bot, job, E)
        if tier ~= nil then
            local busy = (E.busy(bot) or not Q.free(bot)) and 1 or 0
            if best == nil or busy < best.busy or (busy == best.busy and bot:getMP() > best.bot:getMP()) then
                best = { bot = bot, tier = tier, key = key, id = id, busy = busy }
            end
        else
            why = why or reason
        end
    end

    if best == nil then
        speaker = asked or speaker
        return say(asked and why or 'none of us can do ' .. read.name .. ' and then ' .. nice(job.tiers[1].name) .. ' right now')
    end

    local bot, onWhom = best.bot, job.target or best.bot
    local botId, playerId = bot:getID(), player:getID()
    local open = { mark = mark, till = os.time() + C.BUSY_SECS }
    C.open[botId] = open
    local run =
    {
        botId = botId, playerId = playerId, spell = best.tier, spellName = nice(best.tier.name), abilityId = best.id, abilityName = nice(best.key),
        abilityEffect = effectOf(best.key), recastId = GetAbility(best.id):getRecastID(), own = job.target == nil, targetId = onWhom:getID(),
        targetName = nameOf(player, bot, onWhom), enemy = job.enemy, dead = job.dead, add = job.add, effect = job.effect,
    }

    -- (its place among what waits: nothing lets the bot's own rules go on until this is over. Once only: Q.drop calls it too)
    Q.waiting[botId] = (Q.waiting[botId] or 0) + 1
    Q.open[botId] = Q.open[botId] or {}
    run.done = function()
        if run.over then
            return
        end

        run.over = true
        Q.waiting[botId] = math.max(0, (Q.waiting[botId] or 1) - 1)
        if Q.open[botId] ~= nil then
            Q.open[botId][run.done] = nil
        end

        if C.open[botId] == open then
            C.open[botId] = nil
        end
    end

    Q.open[botId][run.done] = true
    Q.hold(bot)
    bot:timer(math.random(300, 700), function(b)
        E.say(b, string.format('%s, then %s%s%s', run.abilityName, run.spellName, run.own and '' or ' on ' .. run.targetName,
            best.busy == 1 and ', right after this' or ''))
    end)

    E.begin(botId, function()
        start(run, E)
    end)

    return true
end

return C
