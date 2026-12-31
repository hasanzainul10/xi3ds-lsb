-----------------------------------
-- Squadmates V2 (2026-12-12, Discord blitz + the owner: "I'd like for manual requests to always take prio over gambits"):
-- what you ask for in party chat, for the bots in your party (a squad mate's body or an invited bot).
--
--   * The words are Classic's, one copy (squad_requests.lua R.read): "invis", "sneak and invis", "stealth", "can you cure me",
--     "haste all", "Mira sneak us", "blink" (each on itself). Off with !sqreq more off, as for Classic squad mates.
--   * Who casts: the ones that can; a free one before one that is casting or working on another request, then the job that fits
--     best, the most MP, the nearest. Several spells for one person: one caster, one after the other.
--   * From the moment it is asked the caster's own rules wait (GAMBIT_REQUEST_UNTIL, gambit_char_controller.cpp): it finishes the
--     cast it is in, then does what you asked.
--   * Job abilities, the two-hour, items and shots (custom/v2/items.lua, ammo.lua) wait for the cast it is in, however long, and are
--     then tried until they start (Q.whenFree), not once.
--
-- A library: bots.lua loads it and hands over its request runner (E, see Q.spells and Q.ability).
-----------------------------------
xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.requests = xi.v2.requests or {}
local Q = xi.v2.requests

Q.HOLD         = 12  -- seconds its own rules wait, renewed while it works on the request
Q.REACH        = 50  -- yalms: one further away than this is not asked
Q.TRY_SECS     = 8   -- seconds an ability, an item or a shot is tried once the bot is free
Q.MOST_SECS    = 60  -- and at most this long in all
Q.WALK_SECS    = 20  -- seconds it may walk to the enemy of an ability you asked for
Q.waiting      = Q.waiting or {} -- [bot id] = how many of those wait
Q.pending      = Q.pending or {} -- [player id] = { ['family:target id'] = until }: the same line typed again is not a second cast

local CASTING, ABILITY, ATTACK, ROAM = 30, 6, 1, 16 -- (getCurrentAction)

-- the old character object is gone (another area, a new log in) and its timers with it: nothing it had taken is under way any more
Q.open = Q.open or {} -- [bot id] = { [done] = true }: the spells it has taken
function Q.drop(id)
    local open = Q.open[id]
    Q.waiting[id], Q.open[id] = nil, nil
    if Q.WS_ASKED ~= nil then
        Q.WS_ASKED[id] = nil -- (a weapon skill it was asked for)
    end
    for done in pairs(open or {}) do
        done()
    end
end

-- a monster by its id, also in an instance (GetMobByID finds none there without it)
function Q.mob(bot, id)
    -- A Sleep order can name a charmed PC. Let the request runner look that ID up in the party again.
    -- GetMobByID in an instance only uses the low 12 bits and could otherwise find an unrelated monster.
    local member = GetPlayerByID(id)
    if member ~= nil and member:getObjType() == xi.objType.PC then
        return nil
    end

    local ok, instance = pcall(function()
        return bot:getInstance()
    end)

    local mob = GetMobByID(id, ok and instance or nil)
    return mob ~= nil and mob:getID() == id and mob or nil
end

-- its own rules wait from now on
function Q.hold(bot, seconds)
    bot:setLocalVar('GAMBIT_REQUEST_UNTIL', os.time() + (seconds or Q.HOLD))
end

-- (not while something else you asked for still waits)
function Q.release(bot)
    if (Q.waiting[bot:getID()] or 0) > 0 then
        return
    end

    bot:setLocalVar('GAMBIT_REQUEST_UNTIL', 0)
end

local function occupied(bot, E)
    return E.busy(bot) or bot:getCurrentAction() == CASTING
end

-- the best tier it can cast now: one that is ready before one on recast. -> tier, on recast; or nil, why
local function tierFor(bot, unit, E)
    if unit.only ~= nil and unit.only:getID() ~= bot:getID() then
        return nil, 'unknown'
    elseif bot:checkDistance(unit.target) > Q.REACH then
        return nil, 'far'
    elseif E.serves ~= nil and not E.serves(bot, unit) then
        return nil, 'far' -- (alliances, 2026-12-13: that party has a caster of its own for it, alliance_calls.lua)
    end

    -- (alliances: a party-only spell stays in its caster's party, custom/lua/alliance_entry.lua)
    local entry = xi.alliance and xi.alliance.entry
    if
        entry and
        unit.tiers[1] and
        not entry.reaches(bot, unit.target, unit.tiers[1].id)
    then
        return nil, 'party'
    end

    local later, why = nil, nil
    for _, tier in ipairs(unit.tiers) do
        local ok, reason = E.canCast(bot, tier.id)
        if ok and not bot:hasRecast(xi.recast.MAGIC, tier.id) then
            return tier, false
        elseif ok then
            later = later or tier
        elseif why == nil or reason == 'mp' or reason == 'silenced' then -- (2026-12-18: silenced says so too)
            why = reason
        end
    end

    return later, later ~= nil and true or why
end

local function roleOf(bot, unit)
    for n, job in ipairs(unit.roles) do
        if job == bot:getMainJob() then
            return n
        end
    end

    return 9
end

-- the bot for these units: the one that can do the most of them, then as in the header
local function pick(bots, units, load, E)
    local best = nil
    for i, bot in ipairs(bots) do
        local can, recast = 0, 0
        for _, unit in ipairs(units) do
            local tier, late = tierFor(bot, unit, E)
            can = can + (tier and 1 or 0)
            recast = recast + (tier and late == true and 1 or 0)
        end

        if can > 0 then
            local row = { -can, occupied(bot, E) and 1 or 0, load[bot:getID()] or 0, recast, roleOf(bot, units[1]), -bot:getMP(),
                bot:checkDistance(units[1].target), i, bot = bot }
            local better = best == nil
            for n = 1, best and 8 or 0 do
                if row[n] ~= best[n] then
                    better = row[n] < best[n]
                    break
                end
            end

            best = better and row or best
        end
    end

    return best and best.bot or nil
end

-- who does what: { { bot, jobs = { { unit, tier } } } }, and the units nobody can do
local function share(read, bots, E)
    local person, several, hides = nil, false, false
    for _, unit in ipairs(read.units) do
        several = several or (person ~= nil and person ~= unit.target:getID())
        person = unit.target:getID()
        hides = hides or unit.key == 'invisible'
    end

    local load, plan, of, left = {}, {}, {}, {}
    local function give(bot, unit)
        local id = bot:getID()
        if of[id] == nil then
            of[id] = { bot = bot, jobs = {} }
            plan[#plan + 1] = of[id]
        end

        load[id] = (load[id] or 0) + 1
        of[id].jobs[#of[id].jobs + 1] = { unit = unit, tier = (tierFor(bot, unit, E)) }
    end

    -- one caster: several spells for one person, and Invisible for a group (a caster that is invisible itself loses it when it casts)
    if not several or hides then
        local rest = read.units
        while #rest > 0 do
            local bot, after = pick(bots, rest, load, E), {}
            for _, unit in ipairs(rest) do
                if bot ~= nil and tierFor(bot, unit, E) then
                    give(bot, unit)
                else
                    after[#after + 1] = unit
                end
            end

            if bot == nil then
                left = rest
                break
            end

            rest = after
        end
    else
        for _, unit in ipairs(read.units) do
            local bot = pick(bots, { unit }, load, E)
            if bot ~= nil then
                give(bot, unit)
            else
                left[#left + 1] = unit
            end
        end
    end

    -- Invisible on itself last: its next cast would take it off
    for _, part in ipairs(plan) do
        local order, own = {}, {}
        for _, job in ipairs(part.jobs) do
            local last = job.unit.key == 'invisible' and job.unit.target:getID() == part.bot:getID()
            local list = last and own or order
            list[#list + 1] = job
        end

        for _, job in ipairs(own) do
            order[#order + 1] = job
        end

        part.jobs = order
    end

    return plan, left
end

local function nameFor(player, target)
    return target == nil and '' or target:getID() == player:getID() and 'you' or target:getName()
end

Q.SAID =
{
    noraise  = function() return 'nobody is down' end,
    selfonly = function(_, s) return string.lower(s.spell) .. ' only works on myself' end,
    standing = function(player, s) return nameFor(player, s.target) .. (nameFor(player, s.target) == 'you' and ' are' or ' is') .. ' standing, no raise needed' end,
    already  = function(player, s) return nameFor(player, s.target) .. ' already ' .. (nameFor(player, s.target) == 'you' and 'have ' or 'has ') .. string.lower(s.spell) end,
    noneed   = function(player, s) return nameFor(player, s.target) .. (nameFor(player, s.target) == 'you' and " don't" or " doesn't") .. ' need ' .. string.lower(s.spell) end,
}

Q.CANNOT = { mp = 'not enough mp for %s', job = "can't cast %s on this job", far = 'too far away for %s', unknown = "don't have %s",
    party = '%s only reaches my own party',
    silenced = "i'm silenced, can't cast %s" } -- (2026-12-18, Discord Jaymz "squad can't command buff a silenced player")

local function answer(bot, E, text)
    bot:timer(math.random(300, 700), function(b)
        E.say(b, text)
    end)
end

local function spellNames(jobs)
    local out, seen = {}, {}
    for _, job in ipairs(jobs) do
        if not seen[job.unit.key] then
            seen[job.unit.key], out[#out + 1] = true, string.lower(job.unit.name)
        end
    end

    return table.concat(out, ' and ')
end

-- (2026-12-15, Discord tealeah) "food", "eat", "feed us": as a Classic squad mate, each body asked eats now, in or out of a
-- fight, once it is free (bots_party.lua P.eat: its own food rules). One answers when nobody could. -> true
function Q.food(player, read, bots, E)
    local okP, BP = pcall(require, 'modules/custom/lua/bots_party')
    if not okP or type(BP) ~= 'table' or type(BP.eat) ~= 'function' then
        return false
    end

    local who = read.asked and { read.asked } or bots
    local hungry, fed = {}, 0
    for _, bot in ipairs(who) do
        if bot:hasStatusEffect(xi.effect.FOOD) then
            fed = fed + 1
        elseif BP.mealFor(bot) ~= nil then
            hungry[#hungry + 1] = bot
        end
    end

    for _, bot in ipairs(hungry) do
        Q.whenFree(bot, function(b)
            if b:hasStatusEffect(xi.effect.FOOD) or BP.mealFor(b) == nil then
                return 'stop'
            end

            return BP.eat(b)
        end, function() end, E.busy)
    end

    if #hungry == 0 and not read.answered then
        answer(who[1], E, fed == #who and (#who == 1 and 'i ate already' or 'we ate already') or 'no food to eat on me')
    end

    return true
end

-- (2026-12-16, Discord mark devlin: "I really wish I could see the cool down timers") "recast", "Fox recast", "cooldowns?",
-- "Fox cd", "timers": each body asked says which of its job abilities are on cooldown and for how long (V2BodyRecasts), or
-- that all are ready. Several abilities on one recast (rolls, Quick Draw, steps, stratagems, the 2-hour) go by one name.
Q.RECAST_WORDS = { recast = true, recasts = true, cooldown = true, cooldowns = true, cd = true, cds = true, timers = true,
    timer = true }
Q.RECAST_GROUPS = { [0] = '2-hour', [193] = 'Phantom Roll', [195] = 'Quick Draw', [210] = 'Maneuvers', [216] = 'Sambas',
    [217] = 'Waltzes', [218] = 'Jigs', [220] = 'Steps', [221] = 'Flourishes I', [222] = 'Flourishes II', [226] = 'Flourishes III',
    [231] = 'Stratagems', [254] = 'SP ability (Brazen Rush ...)', [10] = 'Runes' }
Q.MAX_RECAST_LINE = 110 -- (one party chat line; the rest is "and N more")
Q.MAX_RECAST_BOTS = 5 -- (one party's worth of answers: more than that and a name is needed)

local recastNames = nil
-- recast id -> a name to say: the group's name, else the ability with the lowest id on that recast ("Sneak Attack")
function Q.recastName(recastId)
    if recastNames == nil then
        recastNames = {}
        for id = 1, 511 do
            local okA, ability = pcall(GetAbility, id)
            if okA and ability ~= nil then
                local okR, rid = pcall(function() return ability:getRecastID() end)
                local okN, name = pcall(function() return ability:getName() end)
                if okR and okN and rid ~= nil and recastNames[rid] == nil and type(name) == 'string' and name ~= '' then
                    recastNames[rid] = name:gsub('_', ' '):gsub('(%a)([%w\']*)', function(a, b) return a:upper() .. b end)
                end
            end
        end
    end

    return Q.RECAST_GROUPS[recastId] or recastNames[recastId] or ('recast ' .. tostring(recastId))
end

-- what one body says: "Sneak Attack 34s, Trick Attack 12s" (soonest first) or "all my abilities are ready"
function Q.recastLine(bot)
    local okR, list = pcall(V2BodyRecasts, bot:getID())
    local rows = {}
    for rid, seconds in pairs((okR and type(list) == 'table') and list or {}) do
        rows[#rows + 1] = { name = Q.recastName(tonumber(rid)), s = tonumber(seconds) or 0 }
    end

    if #rows == 0 then
        return 'all my abilities are ready'
    end

    table.sort(rows, function(a, b)
        return a.s < b.s or (a.s == b.s and a.name < b.name)
    end)

    local parts, used = {}, 0
    for i, row in ipairs(rows) do
        local part = row.s >= 60 and string.format('%s %d:%02d', row.name, math.floor(row.s / 60), row.s % 60) or
            string.format('%s %ds', row.name, row.s)
        if used + #part > Q.MAX_RECAST_LINE and #parts > 0 then
            parts[#parts + 1] = string.format('and %d more', #rows - i + 1)
            break
        end

        parts[#parts + 1] = part
        used = used + #part + 2
    end

    return 'on cooldown: ' .. table.concat(parts, ', ')
end

-- the line, if it asks for recasts: { bots asked } (one named, or "all"/none = each one), else nil
function Q.recastAsked(text, bots)
    local toks = {}
    for word in tostring(text or ''):lower():gsub('[%?%.!,]', ' '):gmatch('%S+') do
        toks[#toks + 1] = word
    end

    if #toks == 0 or #toks > 3 or not Q.RECAST_WORDS[toks[#toks]] then
        return nil
    end

    local who = {}
    for i = 1, #toks - 1 do
        local word = toks[i]
        if word ~= 'all' and word ~= 'your' and word ~= 'ur' then
            local found = nil
            for _, bot in ipairs(bots) do
                if bot:getName():lower() == word then
                    found = bot
                end
            end

            if found == nil then
                return nil -- ("check recast", "long recast": talk)
            end

            who[#who + 1] = found
        end
    end

    return #who > 0 and who or bots
end

-- -> true when the line asked for recasts (answered)
function Q.recasts(player, text, bots, E)
    if type(V2BodyRecasts) ~= 'function' then
        return false
    end

    local who = Q.recastAsked(text, bots)
    if who == nil then
        return false
    end

    if #who > Q.MAX_RECAST_BOTS then
        who[1]:timer(300, function(b)
            E.say(b, string.format('that is %d of us: say whose, "%s recast"', #who, b:getName()))
        end)

        return true
    end

    for i, bot in ipairs(who) do
        bot:timer(300 + 500 * i, function(b)
            E.say(b, Q.recastLine(b))
        end)
    end

    return true
end

-- a line in party chat. -> true: a request (done or answered); false: not one; a spell name: ask for that one by its name
-- E = { canCast(bot, id) -> ok, why; busy(bot); say(bot, text); start(run, player): the runner of bots.lua;
--       serves(bot, unit) -> bool, or nil: in an alliance, whether this caster may take this part of the request }
function Q.spells(player, text, bots, E)
    local P = xi.v2.party
    if #bots == 0 or P == nil or P.requestRead == nil then
        return false
    end

    if Q.recasts(player, text, bots, E) then
        return true
    end

    local read = P.requestRead(player, text, bots)
    if read == nil then
        return false
    elseif read.food then
        return Q.food(player, read, bots, E)
    elseif read.spell ~= nil then
        return (read.asked and read.asked:getName() .. ' ' or '') .. read.spell:gsub('_', ' ')
    end

    -- a Classic squad mate in the party has read the line too and said why not
    local quiet = read.answered

    local speaker = read.asked or bots[1]
    if #read.units == 0 then
        if not quiet then
            answer(speaker, E, Q.SAID[read.said.kind](player, read.said))
        end

        return true
    end

    local mine, fresh = Q.pending[player:getID()] or {}, {}
    Q.pending[player:getID()] = mine
    for _, unit in ipairs(read.units) do
        unit.claim = unit.key .. ':' .. unit.target:getID()
        local taken = (mine[unit.claim] or 0) > os.time()
        for _, tier in ipairs(unit.tiers) do
            taken = taken or (P.requestTaken ~= nil and P.requestTaken(player, tier.id, unit.target) == true)
        end

        if not taken then
            fresh[#fresh + 1] = unit
        end
    end

    if #fresh == 0 then
        return true -- (it is on its way)
    end

    read.units = fresh
    local plan, left = share(read, read.asked and { read.asked } or bots, E)
    -- (alliances: a member with no caster in its party uses its own Silent Oil or Prism Powder, custom/lua/alliance_entry.lua)
    if #left > 0 and xi.alliance ~= nil and xi.alliance.entry ~= nil then
        left = xi.alliance.entry.leftover(player, left)
    end

    for _, part in ipairs(plan) do
        local waits = occupied(part.bot, E)
        Q.hold(part.bot)
        for _, job in ipairs(part.jobs) do
            local unit, id, spellId = job.unit, part.bot:getID(), job.tier.id
            mine[unit.claim] = os.time() + 60
            -- (a Classic squad mate that waits to cast the same finds it taken)
            if P.requestClaim ~= nil then
                P.requestClaim(player, spellId, unit.target)
            end

            local function done()
                mine[unit.claim] = nil
                if Q.open[id] ~= nil then
                    Q.open[id][done] = nil
                end

                if P.requestRelease ~= nil then
                    P.requestRelease(player:getID(), spellId, unit.target:getID())
                end
            end

            Q.open[id] = Q.open[id] or {}
            Q.open[id][done] = true
            E.start({
                casterId = part.bot:getID(), playerId = player:getID(), spellId = job.tier.id, spellName = string.lower(unit.name),
                queue = { unit.target:getID() }, index = 1, tries = 0, rescanned = true, effect = unit.effect, dead = unit.dead,
                done = done,
            }, unit.target)
        end

        local who = read.group and ' for everyone' or ''
        local voice = part == plan[1] or not (read.group or part.jobs[1].unit.only ~= nil) -- (one voice for a group)
        local first = part.jobs[1].unit
        if not read.group and first.only == nil and first.target:getID() ~= player:getID() then
            who = ' for ' .. first.target:getName()
        end

        if voice then
            answer(part.bot, E, spellNames(part.jobs) .. who .. (waits and ', right after this' or ' coming'))
        end
    end

    -- what nobody can do: said by the one you named, else once for all of it
    if #left > 0 and not quiet and (read.asked ~= nil or #plan == 0) then
        local _, why = tierFor(speaker, left[1], E)
        answer(speaker, E, string.format(Q.CANNOT[why] or Q.CANNOT.unknown, spellNames({ { unit = left[1] } })))
    end

    return true
end

-- its own rules wait; once it is free, act(bot) is tried until it says true (it started) or 'stop' (it has answered itself).
-- failed(bot, why) when it never started. busy(bot): it works on a spell request. -> true when it was not free yet
-- act may answer 'look': it was sent, and confirm(bot) tells Q.LOOK_MS later whether it really started (else it is tried again)
Q.LOOK_MS = 700 -- (longer than one server tick, shorter than an ability's animation)
function Q.whenFree(bot, act, failed, busy, confirm)
    local id, started, untilT, walkFrom = bot:getID(), os.time(), nil, nil
    Q.waiting[id] = (Q.waiting[id] or 0) + 1

    local function finish(b)
        Q.waiting[id] = math.max(0, (Q.waiting[id] or 1) - 1)
        busy = busy or Q.busy
        if b ~= nil and not (busy ~= nil and busy(b)) then
            Q.release(b)
        end
    end

    local try = nil
    try = function(b)
        if not b:isAlive() then
            finish(b)
            return
        end

        Q.hold(b, Q.TRY_SECS)
        local why = nil
        if Q.free(b) then
            untilT = untilT or os.time() + Q.TRY_SECS
            local ok, result, reason = pcall(act, b)
            if not ok then
                print('[v2] request: ' .. tostring(result))
                finish(b)
                return
            elseif result == true or result == 'stop' then
                finish(b)
                return
            elseif result == 'look' then
                b:timer(Q.LOOK_MS, function(later)
                    if confirm(later) or not later:isAlive() then
                        finish(later)
                    elseif os.time() >= untilT then
                        finish(later)
                        failed(later)
                    else
                        try(later)
                    end
                end)

                return
            end

            why = reason
            if why == 'far' then -- (on its way there: the time to try starts when it has arrived)
                walkFrom = walkFrom or os.time()
                untilT = walkFrom + Q.WALK_SECS
            elseif walkFrom ~= nil then
                walkFrom, untilT = nil, os.time() + Q.TRY_SECS
            end
        else
            untilT = nil -- (a cast, an item, a shot: waited out, then it has its full time)
        end

        if (untilT ~= nil and os.time() >= untilT) or os.time() - started >= Q.MOST_SECS then
            finish(b)
            failed(b, why)
            return
        end

        b:timer(300, try)
    end

    local waits = not Q.free(bot)
    try(bot)
    return waits
end

-- nothing under way: standing, or only swinging its weapon
function Q.free(bot)
    local doing = bot:getCurrentAction()
    return doing == ATTACK or doing == ROAM or doing == 0
end

-- (2026-12-06 review) which job and level each ability needs (squad_ja_jobs_data.lua, from abilities.sql): only a bot whose
-- main job (or support job, where allowed) has it is asked; BotAbility only says the request was sent
function Q.canUseAbility(bot, id)
    local okD, jaData = pcall(require, 'modules/custom/lua/squad_ja_jobs_data')
    local e = okD and type(jaData) == 'table' and jaData.abilities and jaData.abilities[id] or nil
    if e == nil then
        return false
    end

    if bot:getMainJob() == e[1] and bot:getMainLvl() >= math.max(1, e[2]) then
        return true
    end

    return not e.sp and not e.main and bot:getSubJob() == e[1] and e[2] > 0 and bot:getSubLvl() >= e[2]
end

-- a job ability. failed(bot) when it never started. -> true when it waits for something first
function Q.ability(bot, id, recastId, E, failed)
    local function started(b)
        return b:getCurrentAction() == ABILITY or b:hasRecast(xi.recast.ABILITY, recastId)
    end

    -- (the ability state begins before the server looks at reach, sight, Amnesia and the ability's own rules: one it refuses has
    -- left that state a tick later, without a recast)
    return Q.whenFree(bot, function(b)
        local sent, reason = E.use(b:getID(), id, b)
        if sent == 'stop' then
            return 'stop'
        end

        return sent and started(b) and 'look', reason
    end, failed, E.busy, started)
end

-- PetSkillDistanceCheck in ability_state.cpp checks the Summoner at 20 yalms.
-- The shorter range on a Blood Pact belongs to the avatar.
function Q.abilityRange(ability)
    if ability == nil then
        return 0
    end

    if xi.recastID then
        local recast = ability:getRecastID()
        if recast == xi.recastID.BLOOD_PACT_RAGE or recast == xi.recastID.BLOOD_PACT_WARD then
            return 20
        end
    end

    return ability.getRange and ability:getRange() or 0
end

-- (2026-12-15, Discord "WS commands in party chat"; the owner: "Ja, bygg det") a weapon skill you asked for. It waits for 1000
-- TP, at most Q.WS_WAIT seconds, and its own weapon skills wait with it (SQUAD_WS_ASKED_UNTIL: gambit_char_controller.cpp
-- ScriptHolds); its other rules go on. With 1000 TP and free it is tried until the TP is spent, at most Q.TRY_SECS.
--   fire(bot) -> sent, why: BotWeaponSkill on the enemy; nil when the enemy is gone (then it stops without a word)
--   failed(bot, why): it never used it ('tp': no 1000 TP in time). -> true when it waits for TP first
Q.WS_WAIT   = 90
Q.WS_HOLD   = 3   -- seconds each renewal of SQUAD_WS_ASKED_UNTIL lasts
Q.WS_ASKED  = Q.WS_ASKED or {} -- [bot id] = the request under way (a new one takes its place)
function Q.weaponSkill(bot, fire, failed, busy)
    local id, started = bot:getID(), os.time()
    local mine = {}
    Q.WS_ASKED[id] = mine
    local readyAt = nil

    local function finish(b)
        if Q.WS_ASKED[id] == mine then
            Q.WS_ASKED[id] = nil
            if b ~= nil then
                b:setLocalVar('SQUAD_WS_ASKED_UNTIL', 0)
            end
        end
    end

    local try = nil
    try = function(b)
        if Q.WS_ASKED[id] ~= mine then
            return -- (asked again: the newer request goes on)
        elseif not b:isAlive() then
            finish(b)
            return
        end

        b:setLocalVar('SQUAD_WS_ASKED_UNTIL', os.time() + Q.WS_HOLD)
        if b:getTP() < 1000 then
            readyAt = nil
            if os.time() - started >= Q.WS_WAIT then
                finish(b)
                failed(b, 'tp')
                return
            end
        elseif Q.free(b) and not (busy ~= nil and busy(b)) then
            readyAt = readyAt or os.time()
            local before = b:getTP()
            local ok, sent, why = pcall(fire, b)
            if not ok then
                print('[v2] weapon skill request: ' .. tostring(sent))
                finish(b)
                return
            elseif sent == nil then
                finish(b) -- (the enemy is gone)
                return
            elseif sent then
                b:timer(Q.LOOK_MS, function(later)
                    if Q.WS_ASKED[id] ~= mine then
                        return
                    elseif later:getTP() < before then
                        finish(later) -- (spent: it was used)
                    elseif os.time() - readyAt >= Q.TRY_SECS then
                        finish(later)
                        failed(later, why)
                    else
                        try(later)
                    end
                end)

                return
            elseif os.time() - readyAt >= Q.TRY_SECS then
                finish(b)
                failed(b, why)
                return
            end
        end

        b:timer(500, try)
    end

    local waits = bot:getTP() < 1000
    try(bot)
    return waits
end

return Q
