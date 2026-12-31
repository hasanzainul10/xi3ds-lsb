-----------------------------------
-- Bot players: ask a bot player which jobs it has, and ask it to change job.
--
--   !botjob <Name>                    its jobs with levels, current main/sub, what it is doing about jobs
--   !botjob <Name> <JOB>[/<SUB>]      change to that job (and sub job); also: !botjob <Name> <JOB> <SUB>
--   !botjob <Name> release            end the hold now: it goes back to the jobs it had
--   !botjob <Name> fav                its favorite jobs (bots_live_favorites.lua)
--   !botjob <Name> fav add|drop|focus <JOB> [confirm]   change them (friend bots only): it says what that means for
--                                     its gear; repeat with "confirm" to do it
--
-- Only jobs the bot has unlocked and levelled itself (level 1+); a sub job only once it has unlocked sub jobs.
-- Not while it is fighting or dead. The bot must be online (its jobs are read from the live character).
--
-- The hold: a changed bot keeps that job while it is in your party. Its own job plans (sub job levelling, back to
-- its main, job quests: bots_jobs.lua J.next) are paused meanwhile. Once it is out of your party and at least
-- HOLD_SECONDS have passed since the request (or since it was last seen in your party), it changes back to the jobs
-- it had, including a sub job it was levelling, and carries on with its own plans.
--
-- How: wraps the shared bots_jobs table's J.next (bots.lua calls jobs.next(bot) through it). The change uses the
-- server's changeJob / changesJob, the calls the bots use themselves. Order matters: changesJob does not update the
-- sub job level, changeJob does (from the current sub), so the sub is cleared, the main set, then the sub set and the
-- main set once more. changeJob also unlocks the job it is given, so a job is checked first. Afterwards the bot wears
-- the best gear it already owns (bots_gear.lua GR.equipOwned; no shopping).
--
-- Char vars on the bot: [BotJob]Holder (your char id), [BotJob]Until (os.time), [BotJob]PrevMain, [BotJob]PrevSub,
-- [BotJob]PrevLevelling (its [Bot]Main before the request).
-----------------------------------
require('modules/module_utils')
-----------------------------------

local CH           = xi.msg.channel.SYSTEM_3
local HOLD_SECONDS = 30 * 60

local JOB =
{
    WAR = xi.job.WAR, MNK = xi.job.MNK, WHM = xi.job.WHM, BLM = xi.job.BLM, RDM = xi.job.RDM, THF = xi.job.THF,
    PLD = xi.job.PLD, DRK = xi.job.DRK, BST = xi.job.BST, BRD = xi.job.BRD, RNG = xi.job.RNG,
    SAM = xi.job.SAM, NIN = xi.job.NIN, DRG = xi.job.DRG, SMN = xi.job.SMN, BLU = xi.job.BLU, COR = xi.job.COR,
    PUP = xi.job.PUP,
    -- (2026-12-27) the optional jobs: asked for and listed only while their switch is on (jobOpen)
    DNC = 19, SCH = 20, GEO = 21, RUN = 22,
}
local ALIAS = { PAL = 'PLD' }
local NAMES = {}
for k, v in pairs(JOB) do
    NAMES[v] = k
end

local V = { holder = '[BotJob]Holder', untilAt = '[BotJob]Until', main = '[BotJob]PrevMain', sub = '[BotJob]PrevSub',
            levelling = '[BotJob]PrevLevelling' }

local okJobs, jobs = pcall(require, 'modules/custom/lua/bots_jobs')
if not okJobs or type(jobs) ~= 'table' then
    jobs = nil
end

-- the era's 18 jobs always; an optional job with its switch (bots_jobs.lua J.open)
local function jobOpen(job)
    if job == nil or job <= 18 then
        return job ~= nil
    end

    return jobs ~= nil and type(jobs.open) == 'function' and jobs.open(job) == true
end

local okGear, gear = pcall(require, 'modules/custom/lua/bots_gear')
if not okGear or type(gear) ~= 'table' then
    gear = nil
end

local function jobLevel(bot, job)
    local ok, lvl = pcall(function()
        return bot:getJobLevel(job)
    end)

    return ok and lvl or 0
end

-- unlocked (the six starting jobs always are) and levelled to 1 or more
local function hasJob(bot, job)
    if not NAMES[job] then
        return false
    end

    local unlocked = job <= 6
    if not unlocked then
        local ok, has = pcall(function()
            return bot:hasJob(job)
        end)

        unlocked = ok and has
    end

    return unlocked and jobLevel(bot, job) >= 1
end

local function subUnlocked(bot)
    if bot:getCharVar('[Bot]SubOK') == 1 or bot:getSubJob() ~= 0 then
        return true
    end

    local ok, has = pcall(function()
        return bot:hasJob(0)
    end)

    return ok and has
end

local function parseJob(text)
    if not text or text == '' then
        return nil
    end

    local key = string.upper(text)
    key = ALIAS[key] or key
    local job = JOB[key]
    return jobOpen(job) and job or nil
end

local function jobText(bot)
    local main, sub = bot:getMainJob(), bot:getSubJob()
    local out = string.format('%s%d', NAMES[main] or '?', bot:getMainLvl())
    if sub ~= 0 then
        out = string.format('%s/%s%d', out, NAMES[sub] or '?', bot:getSubLvl())
    end

    return out
end

local function levelledList(bot)
    local list = {}
    -- (2026-12-02 test) jobs it has played: past level 1 (every basic job starts there), and the one it is on now
    local main = bot:getMainJob()
    for job = 1, 22 do
        if jobOpen(job) and hasJob(bot, job) and (jobLevel(bot, job) > 1 or job == main) then
            list[#list + 1] = { job = job, lvl = jobLevel(bot, job) }
        end
    end

    table.sort(list, function(a, b)
        if a.lvl ~= b.lvl then
            return a.lvl > b.lvl
        end

        return a.job < b.job
    end)

    local parts = {}
    for _, e in ipairs(list) do
        parts[#parts + 1] = string.format('%s %d', NAMES[e.job], e.lvl)
    end

    return table.concat(parts, ', ')
end

local function findBot(name)
    if not name or not BotList then
        return nil
    end

    name = string.lower(name)
    for id, row in pairs(BotList()) do
        if row.name and string.lower(row.name) == name then
            local bot = row.online and GetPlayerByID and GetPlayerByID(id) or nil
            return id, row, bot
        end
    end

    return nil
end

local function inParty(bot, charId)
    if charId == 0 then
        return false
    end

    local ok, found = pcall(function()
        for _, member in pairs(bot:getParty() or {}) do
            if member:getID() == charId then
                return true
            end
        end

        return false
    end)

    return ok and found
end

-- main (and sub, 0 = none) as described in the header; true when the bot ended up on that main job
local redress = {} -- [bot id] = when to put on its best gear again after a job change
local shopAfter = {} -- [bot id] = true: run its town gear check on the next re-dress pass
local function applyJobs(bot, main, sub)
    local ok, err = pcall(function()
        if bot:getSubJob() ~= 0 then
            bot:changesJob(0) -- (no sub for a moment: never main = sub on the way)
        end

        bot:changeJob(main)
        if sub ~= 0 then
            bot:changesJob(sub)
            bot:changeJob(main) -- (sets the sub job level from the new sub)
        end
    end)

    if not ok then
        print(string.format('[BotJob] job change for %s failed: %s', bot:getName(), tostring(err)))
    end

    if gear and gear.equipOwned then
        pcall(gear.equipOwned, bot)
    end

    -- and again a few seconds later: right after zoning in (a trip to town) equipping can fail silently, and the bot
    -- kept its old job's weapon (2026-12-01: Grunug WAR 21 in his THF Bronze Knife, Light Axe and shield in the bag)
    redress[bot:getID()] = { os.time() + 6, os.time() + 30 } -- (twice: in case it is still settling in after zoning)
    shopAfter[bot:getID()] = true -- (and a gear check for the new job on the first pass: it is in town)
    return bot:getMainJob() == main
end

local function clearHold(bot)
    for _, key in pairs(V) do
        bot:setCharVar(key, 0)
    end
end

-- back to the jobs it had before the request
local function restore(bot, why)
    local main, sub, levelling = bot:getCharVar(V.main), bot:getCharVar(V.sub), bot:getCharVar(V.levelling)
    if main ~= 0 and hasJob(bot, main) then
        if sub == main or (sub ~= 0 and not hasJob(bot, sub)) then
            sub = 0
        end

        applyJobs(bot, main, sub)
    end

    bot:setCharVar('[Bot]Main', levelling)
    clearHold(bot)
    print(string.format('[BotJob] %s back to %s (%s)', bot:getName(), jobText(bot), why))
end

-- the hold: while set, J.next proposes nothing (no sub job levelling, no back to main, no job quests)
-- (2026-12-03 review: the 2026-12-01 style pass removed the isHeld helper this called, and `api` is declared below:
-- holds never paused the bot's plans nor ended. bots.lua calls jobs.next without pcall, so the hold logic runs in a
-- pcall here: an error must never stop a bot's brain)
local api = {}
if jobs and type(jobs.next) == 'function' then
    local original = jobs._botJobOriginalNext or jobs.next
    jobs._botJobOriginalNext = original
    jobs.next = function(bot)
        local okH, holding = pcall(function()
            if not (type(api.isHeld) == 'function' and api.isHeld(bot)) then
                return false
            end

            local now = os.time()
            if inParty(bot, bot:getCharVar(V.holder)) then
                bot:setCharVar(V.untilAt, now + HOLD_SECONDS)
                return true
            end

            if now < bot:getCharVar(V.untilAt) then
                return true
            end

            if not api.canChangeHere(bot) then
                return true -- (the hold is over, but it changes back only in a town, like every change; review 2026-12-01)
            end

            pcall(restore, bot, 'hold over')
            return true
        end)
        if okH and holding then
            return nil
        end

        return original(bot)
    end

    print('[BotJob] loaded: !botjob <Name> [JOB[/SUB] | release]')
else
    print('[BotJob] bots_jobs.lua not available: job changes are listed only, the hold is off')
end

local function listJobs(player, bot)
    local zone = ''
    pcall(function()
        zone = string.format(', %s', (bot:getZone():getName():gsub('_', ' ')))
    end)

    player:printToPlayer(string.format('[BotJob] %s is %s%s.', bot:getName(), jobText(bot), zone), CH)
    player:printToPlayer(string.format('[BotJob] Jobs: %s. Sub jobs: %s.', levelledList(bot),
        subUnlocked(bot) and 'unlocked' or 'not unlocked yet'), CH)
    local levelling = bot:getCharVar('[Bot]Main')
    if levelling ~= 0 then
        player:printToPlayer(string.format('[BotJob] It is levelling %s as a sub job for its %s.', NAMES[bot:getMainJob()] or '?',
            NAMES[levelling] or '?'), CH)
    end

    if bot:getCharVar(V.holder) ~= 0 then
        local prevMain, prevSub = bot:getCharVar(V.main), bot:getCharVar(V.sub)
        player:printToPlayer(string.format('[BotJob] Holding this job for you; afterwards back to %s%s.', NAMES[prevMain] or '?',
            prevSub ~= 0 and string.format('/%s', NAMES[prevSub] or '?') or ''), CH)
    end
end

-- (2026-12-01) shared with bots_live_jobtalk.lua (asking a bot by /tell or party chat): xi.botJob.
-- The rules (the same for !botjob and for asking in plain words), as for players:
--   * only where a player could change jobs: a zone with the Mog menu (towns and Nomad Moogles; the server's own rule,
--     packets/c2s/0x100_myroom_job.cpp: CanUseMisc(Mogmenu)). Asked anywhere else, the bot says yes and changes when it
--     next stands somewhere it can (queued, for QUEUE_FOR seconds; "!botjob <Name> cancel" drops it);
--   * a bot in the asker's party, asked in the field, goes to town for it (2026-12-01): it travels to its nation's
--     capital, changes there, waits out the squad call timer from the moment it left (as after a death: [Bot]BackAt)
--     and rejoins the party as usual. Job talk asks the player first; !botjob does it at once (a command, like
--     dismissing a squad mate in the field). A bot outside the party still waits until it is next in town;
--   * not while it, or anyone in its party, is fighting; not while it is dead; never inside a battlefield;
--   * a hold lasts while the bot is in the asker's party (refreshed every minute) and ends 30 min after it was last
--     there; it then changes back at its next job check in a town;
--   * at most one change every COOLDOWN seconds (15): one asked sooner is queued and done when the time is up, not
--     refused (2026-12-01 test: a 2-minute refusal was annoying; town-only already keeps changes sensible).
xi.botJob = api

local COOLDOWN  = 15
local QUEUE_FOR = 2 * 3600
local LAST      = '[BotJob]LastAt'
local pending   = {} -- [bot id] = { kind = 'change' | 'release', playerId, playerName, main, sub, at }
-- (2026-12-04 review) bots back from a town trip: upstream brings a bot to its leader only in follow mode, so one told to
-- stay stayed in town; [bot id] = { playerId, since }
local returning = {}
local RETURN_GRACE, RETURN_FOR = 45, 600

-- true where a job may be changed, as for players: a city (a player steps into their Mog House there - the big cities
-- don't carry the Mog menu flag, their residential areas do) or a zone with a Nomad Moogle (the Mog menu flag:
-- Selbina, Mhaura, Kazham, Norg, Rabao, Tavnazian Safehold, Nashmau...)
function api.canChangeHere(bot)
    local okC, city = pcall(function()
        return bit.band(bot:getZone():getTypeMask(), xi.zoneType.CITY) ~= 0
    end)

    if okC and city then
        return true
    end

    if not (xi.zoneMisc and xi.zoneMisc.MOGMENU) then
        return not okC -- (neither check available: no location rule rather than none at all working)
    end

    local ok, yes = pcall(function()
        return bot:canUseMisc(xi.zoneMisc.MOGMENU)
    end)

    return ok and yes or false
end

-- ---- going to town to change (a bot in the asker's party, in the field) ----------------------------------------
-- where it goes: the first Home Point crystal of its nation's capital (scripts/globals/homepoint.lua #0 / #11 / #25).
-- Not its own Home Point: Lua can't read that, and 25 of 350 bots have none set (zone 0).
local CAPITAL = {
    [0] = { -85.554, 1, -64.554, 45, 230 },  -- Southern San d'Oria #1
    [1] = { -293.791, -10, -102.539, 160, 235 }, -- Bastok Markets #1
    [2] = { 9, -2, 0, 0, 241 },              -- Windurst Woods #1
}

-- seconds until it is back: the call/death timer (launcher "Call/death timer"). (2026-12-19, the owner's call/death timer
-- decisions) without the town rule: the trip to its capital is travel even when its player stands in a town
function api.tripSeconds()
    local ok, sec = pcall(function()
        return xi.callTimer.baseSeconds()
    end)

    return (ok and tonumber(sec)) or 300
end

-- "about 5 min" / "a moment"
function api.tripText()
    local m = math.ceil(api.tripSeconds() / 60)
    return m <= 0 and 'a moment' or string.format('about %d min', m)
end

-- (2026-12-14) true for a member whose jobs its owner chooses (a squadmate on a body: xi.v2.member.control 'job', design
-- 3.2): its jobs are changed in its squad record (recordRequest below), and the record says when the body follows
-- (2026-12-15) only with alliances switched on: off, every body changes jobs as a bot does, as in the release
local function ownerChoosesJobs(bot)
    if
        not (xi.v2 and xi.v2.member and type(xi.v2.member.control) == 'function') or
        not (xi.v2.party and type(xi.v2.party.alliancesOn) == 'function' and xi.v2.party.alliancesOn())
    then
        return false
    end

    return xi.v2.member.control(bot, 'job') == 'owner'
end

-- true when this request would send the bot to town first: in the field, and in the asker's party (never a member whose
-- jobs its owner chooses: its record changes anywhere, and the body follows by the "Changing jobs anywhere" perk)
function api.needsTrip(player, bot)
    return player ~= nil and not api.canChangeHere(bot) and inParty(bot, player:getID()) and not ownerChoosesJobs(bot)
end

local function goToTown(bot)
    local nation = 0
    pcall(function()
        nation = bot:getNation() or 0
    end)

    local d = CAPITAL[nation] or CAPITAL[0]
    -- back to the party once the call timer has run from now (at least a few seconds, so it changes first)
    -- (2026-12-19, the owner) marked as a trip ([Bot]JobTrip = the same time): entering a town does not end it (call_timer.lua)
    local back = os.time() + math.max(10, api.tripSeconds())
    bot:setCharVar('[Bot]BackAt', back)
    bot:setCharVar('[Bot]JobTrip', back)
    if xi.navguard and type(xi.navguard.setPos) == 'function' then
        xi.navguard.setPos(bot, d[1], d[2], d[3], d[4], d[5], { x = d[1], y = d[2], z = d[3], rot = d[4] })
    else
        bot:setPos(d[1], d[2], d[3], d[4], d[5])
    end
end

-- ---- shopping (2026-12-01): its town gear check, on demand -------------------------------------------------------
-- Upstream's gear check is abstract (no walk to a shop): in town it can run at once. Under Live the market rules apply
-- (bots_live_market.lua). Returns the number of equipment slots that changed, the gil spent and how many spells or rolls
-- it bought.
function api.shop(bot, why)
    if not (gear and type(gear.check) == 'function') then
        return 0, 0
    end

    local before, gil = {}, bot:getGil()
    for slot = 0, 15 do
        local ok, e = pcall(function()
            return bot:getEquipID(slot)
        end)

        before[slot] = ok and e or 0
    end

    local learned = 0
    if xi.botsLive and type(xi.botsLive.buyEssentials) == 'function' then
        local okE, n = pcall(xi.botsLive.buyEssentials, bot)
        learned = okE and tonumber(n) or 0
    end

    pcall(gear.check, bot, true)
    local changed = 0
    for slot = 0, 15 do
        local ok, e = pcall(function()
            return bot:getEquipID(slot)
        end)

        if ok and e ~= before[slot] then
            changed = changed + 1
        end
    end

    local spent = math.max(0, gil - bot:getGil())
    print(string.format('[BotJob] %s: gear check for %s (%s): %d slot%s changed, %d gil spent', bot:getName(),
        NAMES[bot:getMainJob()] or '?', why or 'asked', changed, changed == 1 and '' or 's', spent))
    return changed, spent, learned
end

-- why it can't change at all right now ('busy' / 'battlefield' / 'cooldown'), or nil
local function busyNow(bot, own)
    local busy = false
    pcall(function()
        busy = bot:isEngaged() or bot:isDead()
    end)

    if not busy and not own then
        pcall(function()
            for _, m in pairs(bot:getParty() or {}) do
                if m:isEngaged() then
                    busy = true
                end
            end
        end)
    end

    if busy then
        return 'busy', string.format('%s is fighting (or its party is, or it is down); ask again after the fight.', bot:getName())
    end

    local inBf = false
    pcall(function()
        inBf = bot:getBattlefield() ~= nil
    end)

    if inBf then
        return 'battlefield', string.format('%s is in a battlefield; jobs can\'t be changed in there.', bot:getName())
    end

    local wait = (bot:getCharVar(LAST) or 0) + COOLDOWN - os.time()
    if wait > 0 then
        return 'cooldown', string.format('%s changed job just now; ask again in %d seconds.', bot:getName(), wait)
    end

    return nil
end

-- player asks bot to shop. Returns ok, code ('done' | 'trip' | 'busy' | 'battlefield' | 'field'), changed, spent, learned
function api.requestShop(player, bot)
    local code = busyNow(bot)
    if code == 'busy' or code == 'battlefield' then
        return false, code
    end

    if api.canChangeHere(bot) then
        local n, spent, learned = api.shop(bot, string.format('asked by %s', player:getName()))
        return true, 'done', n, spent, learned
    elseif api.needsTrip(player, bot) then
        pending[bot:getID()] = { kind = 'shop', playerId = player:getID(), playerName = player:getName(), at = os.time(), trip = true }
        print(string.format('[BotJob] %s: going to town to shop for gear for %s (back in %d s)', bot:getName(), player:getName(), api.tripSeconds()))
        goToTown(bot)
        return true, 'trip'
    end

    return false, 'field'
end

-- (2026-12-04, the user) a bot in a real player's party with a full bag asks before it goes to sell; on a yes it goes
-- to town (the trip, as for shopping) and sells as a market visit does (bots_craft.lua C.sellNow: shop sales, auction
-- listings, no buying). Returns ok, code ('done' | 'trip' | 'busy' | 'battlefield' | 'field' | 'off'), free, task
local okCraft, craft = pcall(require, 'modules/custom/lua/bots_craft')
function api.sell(bot)
    if not (okCraft and type(craft) == 'table' and type(craft.sellNow) == 'function') then
        return nil
    end

    local ok, free, task = pcall(craft.sellNow, bot)
    if not ok then
        print(string.format('[BotJob] %s: selling failed: %s', bot:getName(), tostring(free)))
        return nil
    end

    task = task or {}
    print(string.format('[BotJob] %s: sold in town: %d to a shop (%d gil), %d on the auction house, %d scrolls learned; %d free',
        bot:getName(), task.shopped or 0, task.shopGil or 0, task.sold or 0, task.learned or 0, free or 0))
    return free, task
end

function api.requestSell(player, bot)
    if not (okCraft and type(craft) == 'table' and type(craft.sellNow) == 'function') then
        return false, 'off'
    end

    -- (2026-12-15, Discord Syfin / the owner) a squad mate's body never goes on a sell trip: its bag is the squad's, kept by the
    -- recruit kit (squad_recruit_kit.lua K.squadBag, K.bagKeep)
    local recruits = rawget(xi, 'recruits')
    local kit = type(recruits) == 'table' and rawget(recruits, 'kit') or nil
    if type(kit) == 'table' and type(kit.squadBag) == 'function' and select(2, pcall(kit.squadBag, bot)) == true then
        return false, 'off'
    end

    local code = busyNow(bot)
    if code == 'busy' or code == 'battlefield' then
        return false, code
    end

    if api.canChangeHere(bot) then
        local free, task = api.sell(bot)
        return true, 'done', free, task
    elseif api.needsTrip(player, bot) then
        pending[bot:getID()] = { kind = 'sell', playerId = player:getID(), playerName = player:getName(), at = os.time(), trip = true }
        print(string.format('[BotJob] %s: going to town to sell for %s (back in %d s)', bot:getName(), player:getName(), api.tripSeconds()))
        goToTown(bot)
        return true, 'trip'
    end

    return false, 'field'
end

-- why this bot can't take main/sub (code, text), or nil plus the sub it would take (0 = none)
function api.check(bot, main, sub)
    if not jobs then
        return 'off', 'Bot job changes are off (bots_jobs.lua did not load; see the map server log).'
    elseif not hasJob(bot, main) then
        return 'nojob', string.format("%s doesn't have %s. Jobs: %s.", bot:getName(), NAMES[main], levelledList(bot))
    end

    if sub and sub ~= 0 then
        if not subUnlocked(bot) then
            return 'nosub', string.format("%s hasn't unlocked sub jobs yet.", bot:getName())
        elseif sub == main then
            return 'same', 'The main and sub job must differ.'
        elseif not hasJob(bot, sub) then
            return 'nojob', string.format("%s doesn't have %s. Jobs: %s.", bot:getName(), NAMES[sub], levelledList(bot))
        end

        if main == bot:getMainJob() and sub == bot:getSubJob() then
            return 'already', string.format('%s is %s already.', bot:getName(), jobText(bot))
        end

        return nil, nil, sub
    end

    -- no sub asked for: keep its sub, or (when that is the new main) take its current main as the sub
    local curMain, curSub = bot:getMainJob(), bot:getSubJob()
    if main == curMain then
        return 'already', string.format('%s is %s already.', bot:getName(), jobText(bot))
    end

    if curSub ~= 0 and curSub ~= main and hasJob(bot, curSub) then
        return nil, nil, curSub
    elseif curMain ~= main and subUnlocked(bot) and hasJob(bot, curMain) then
        return nil, nil, curMain
    end

    return nil, nil, 0
end

-- the change itself (checks done): held for player. Returns ok, { lines for the player }
local function apply(player, bot, main, sub)
    if bot:getCharVar(V.holder) == 0 then
        bot:setCharVar(V.main, bot:getMainJob())
        bot:setCharVar(V.sub, bot:getSubJob())
        bot:setCharVar(V.levelling, bot:getCharVar('[Bot]Main'))
    end

    bot:setCharVar(V.holder, player:getID())
    bot:setCharVar(V.untilAt, os.time() + HOLD_SECONDS)

    local before = jobText(bot)
    local ok = applyJobs(bot, main, sub)
    bot:setCharVar('[Bot]Main', 0) -- (not levelling a sub job while held)
    bot:setCharVar(LAST, os.time())
    print(string.format('[BotJob] %s: %s -> %s, asked by %s', bot:getName(), before, jobText(bot), player:getName()))

    if not ok then
        return false, { string.format('%s could not change job (see the map server log). Now: %s.', bot:getName(), jobText(bot)) }
    end

    local L = xi.botsLive
    if L and type(L.guestNotice) == 'function' then
        pcall(L.guestNotice, player, bot, string.format('%s is now %s (was %s)', bot:getName(), jobText(bot), before))
    end

    local prevMain, prevSub = bot:getCharVar(V.main), bot:getCharVar(V.sub)
    return true, {
        string.format('%s is now %s (was %s).', bot:getName(), jobText(bot), before),
        string.format('It keeps this job while in your party, then goes back to %s%s. Early: !botjob %s release',
            NAMES[prevMain] or '?', prevSub ~= 0 and string.format('/%s', NAMES[prevSub] or '?') or '', bot:getName()),
    }
end

-- (2026-12-14) A member whose jobs its owner chooses (a squadmate on a body: xi.v2.member.control 'job', design 3.2) has
-- its jobs in its squad record, and the record builds the body (squad_recruits.lua applyRecord). A change made on the
-- character alone was put back by the record within a minute. So the request changes the record, by the same code as
-- !squad job and !squad sub (their checks and their lines: an advanced job its owner has not unlocked is refused there),
-- and the body is built from it at once (in a town, or anywhere with the "Changing jobs anywhere" perk; else at its next
-- town). No hold: there is nothing to give back. Returns ok, code, { lines } as api.request.
local function recordRequest(player, bot, main, sub)
    local mateId, ownerId = nil, nil
    if xi.v2 and xi.v2.member and type(xi.v2.member.cardOf) == 'function' then
        mateId, ownerId = xi.v2.member.cardOf(bot)
    end

    if not mateId then
        return false, 'notowner', { string.format('%s\'s jobs are its owner\'s to choose.', bot:getName()) }
    elseif player:getID() ~= ownerId then
        return false, 'notowner', { string.format('%s is another player\'s squadmate: its jobs are theirs to choose.', bot:getName()) }
    end

    clearHold(bot) -- (one left from before: the record is its one home, nothing to go back to)
    local function row()
        local okS, squad = pcall(GetSquad, ownerId)
        for _, m in pairs(okS and type(squad) == 'table' and squad or {}) do
            if type(m) == 'table' and m.id == mateId then
                return m
            end
        end

        return nil
    end

    local mate = row()
    if not mate or type(xi.v2.party.command) ~= 'function' then
        return false, 'off', { string.format('%s\'s squad record could not be read now; try !squad job.', bot:getName()) }
    end

    -- no sub job asked: as for a bot (api.check), it keeps its sub, or takes its old main when the sub is the new main. A sub
    -- asked that is the new main is no sub (the record's own rule: !squad job drops a sub equal to the main)
    local mjob, sjob = tonumber(mate.mjob) or 0, tonumber(mate.sjob) or 0
    local wantSub = sub
    if wantSub == nil then
        wantSub = (sjob == main) and mjob or sjob
    elseif wantSub == main then
        wantSub = 0
    end

    if main == mjob and wantSub == sjob then
        return false, 'already', { string.format('%s is %s already.', bot:getName(), jobText(bot)) }, { main = mjob, sub = sjob }
    end

    -- (2026-12-14, soak S: "go war/pld" made her WAR with no sub, and she said "war/pld now") the request is checked whole
    -- before anything changes: a job the record cannot take refuses all of it, with why
    local allowed = type(xi.v2.party.jobAllowed) == 'function' and xi.v2.party.jobAllowed or nil
    for _, ask in ipairs({ { main, 'job' }, { wantSub, 'sub' } }) do
        local why = (allowed ~= nil and ask[1] ~= 0) and allowed(player, mate, ask[1], ask[2]) or nil
        if why ~= nil then
            print(string.format('[BotJob] %s: %s refused by its squad record (%s), asked by %s', bot:getName(), NAMES[ask[1]] or '?', why, player:getName()))
            return false, 'locked', { string.format('%s stays %s: %s.', bot:getName(), jobText(bot), why) },
                { main = mjob, sub = sjob, job = ask[1], why = why }
        end
    end

    if main ~= mjob then
        xi.v2.party.command(player, 'job', mate.slot, NAMES[main])
        mate = row() or mate
    end

    if
        (tonumber(mate.mjob) or 0) == main and
        wantSub ~= (tonumber(mate.sjob) or 0)
    then
        xi.v2.party.command(player, 'sub', mate.slot, wantSub ~= 0 and NAMES[wantSub] or 'none')
        mate = row() or mate
    end

    -- what the record says now: the answer names these jobs, never the words of the request
    local now = { main = tonumber(mate.mjob) or 0, sub = tonumber(mate.sjob) or 0 }
    local want = string.format('%s%s', NAMES[now.main] or '?', now.sub ~= 0 and string.format('/%s', NAMES[now.sub] or '?') or '')
    if now.main ~= main then
        return false, 'nojob', { string.format('%s stays %s: its squad record can\'t take %s.', bot:getName(), jobText(bot), NAMES[main] or '?') }, now
    end

    local before = jobText(bot)
    if xi.recruits and type(xi.recruits.rebuild) == 'function' then
        pcall(xi.recruits.rebuild, bot)
    end

    bot:setCharVar(LAST, os.time())
    print(string.format('[BotJob] %s: record %s -> %s, body %s -> %s, asked by %s', bot:getName(),
        string.format('%s%s', NAMES[mjob] or '?', sjob ~= 0 and string.format('/%s', NAMES[sjob] or '?') or ''), want, before, jobText(bot), player:getName()))
    if
        bot:getMainJob() == now.main and
        bot:getSubJob() == now.sub
    then
        return true, 'done', { string.format('%s is now %s (was %s), in its squad record too.', bot:getName(), jobText(bot), before) }, now
    end

    return true, 'queued', { string.format('%s will change to %s the next time it is in a town (its squad record says %s now).', bot:getName(), want, want) }, now
end

-- player asks bot for main/sub. Returns ok, code, { lines }, jobs. code: 'done' | 'queued' | a refusal code. jobs:
-- { main, sub } it has (or will have) after the request, for the member's answer; for 'locked' also { job, why }
function api.request(player, bot, main, sub)
    if ownerChoosesJobs(bot) then
        return recordRequest(player, bot, main, sub)
    end

    local code, why, useSub = api.check(bot, main, sub)
    if code then
        return false, code, { why }
    end

    local bcode, bwhy = busyNow(bot)
    if bcode and bcode ~= 'cooldown' then
        return false, bcode, { bwhy }
    end

    if bcode == 'cooldown' and api.canChangeHere(bot) then
        -- just changed: done in a few seconds (the sweep carries it out when the cooldown ends)
        pending[bot:getID()] = { kind = 'change', playerId = player:getID(), playerName = player:getName(), main = main, sub = useSub, at = os.time(), soon = true }
        print(string.format('[BotJob] %s: change to %s queued for %s (changed job just now)', bot:getName(),
            string.format('%s%s', NAMES[main], useSub ~= 0 and string.format('/%s', NAMES[useSub]) or ''), player:getName()))
        return true, 'soon', { string.format('%s will change to %s%s in a few seconds.', bot:getName(), NAMES[main], useSub ~= 0 and string.format('/%s', NAMES[useSub]) or '') },
            { main = main, sub = useSub }
    end

    if api.needsTrip(player, bot) then
        pending[bot:getID()] = { kind = 'change', playerId = player:getID(), playerName = player:getName(), main = main, sub = useSub, at = os.time(), trip = true }
        local want = string.format('%s%s', NAMES[main], useSub ~= 0 and string.format('/%s', NAMES[useSub]) or '')
        print(string.format('[BotJob] %s: going to town to change to %s for %s (back in %d s)', bot:getName(), want, player:getName(), api.tripSeconds()))
        goToTown(bot)
        return true, 'trip', { string.format('%s heads back to town to change to %s; back in %s.', bot:getName(), want, api.tripText()) },
            { main = main, sub = useSub }
    end

    if not api.canChangeHere(bot) then
        pending[bot:getID()] = { kind = 'change', playerId = player:getID(), playerName = player:getName(), main = main, sub = useSub, at = os.time() }
        print(string.format('[BotJob] %s: change to %s queued for %s (not in a town or at a Nomad Moogle)', bot:getName(),
            string.format('%s%s', NAMES[main], useSub ~= 0 and string.format('/%s', NAMES[useSub]) or ''), player:getName()))
        return true, 'queued', { string.format('%s will change to %s%s when it is next in a town or at a Nomad Moogle. (!botjob %s cancel)',
            bot:getName(), NAMES[main], useSub ~= 0 and string.format('/%s', NAMES[useSub]) or '', bot:getName()) }, { main = main, sub = useSub }
    end

    -- (2026-12-14) the jobs it has after the change, for the answer (never the words of the request)
    local ok, lines = apply(player, bot, main, useSub)
    return ok, ok and 'done' or 'failed', lines, { main = bot:getMainJob(), sub = bot:getSubJob() }
end

-- (kept for callers of the first version) change now, same rules
function api.change(player, bot, main, sub)
    local ok, _, lines = api.request(player, bot, main, sub)
    return ok, lines
end

local function releaseNow(bot)
    restore(bot, 'released')
    bot:setCharVar(LAST, os.time())
end

-- back to the jobs it had. Returns ok, code ('done' | 'queued' | 'notheld' | busy codes), text
function api.release(bot, player)
    if not api.isHeld(bot) then
        return false, 'notheld', string.format('%s is not holding a job for you.', bot:getName())
    end

    local bcode, bwhy = busyNow(bot)
    if bcode and bcode ~= 'cooldown' then
        return false, bcode, bwhy
    end

    if bcode == 'cooldown' and api.canChangeHere(bot) then
        pending[bot:getID()] = { kind = 'release', playerId = player and player:getID() or 0, playerName = player and player:getName() or '', at = os.time(), soon = true }
        return true, 'soon', string.format('%s will go back to its jobs in a few seconds.', bot:getName())
    end

    if api.needsTrip(player, bot) then
        pending[bot:getID()] = { kind = 'release', playerId = player:getID(), playerName = player:getName(), at = os.time(), trip = true }
        print(string.format('[BotJob] %s: going to town to go back to its jobs (back in %d s)', bot:getName(), api.tripSeconds()))
        goToTown(bot)
        return true, 'trip', string.format('%s heads back to town to change back; back in %s.', bot:getName(), api.tripText())
    end

    if not api.canChangeHere(bot) then
        pending[bot:getID()] = { kind = 'release', playerId = player and player:getID() or 0, playerName = player and player:getName() or '', at = os.time() }
        return true, 'queued', string.format('%s will go back to its jobs when it is next in a town or at a Nomad Moogle.', bot:getName())
    end

    releaseNow(bot)
    return true, 'done', string.format('%s is back to %s.', bot:getName(), jobText(bot))
end

-- drop a queued change; true if there was one
function api.cancel(bot)
    local had = pending[bot:getID()] ~= nil
    pending[bot:getID()] = nil
    return had
end

function api.pendingOf(bot)
    return pending[bot:getID()]
end

-- (set by bots_live_jobtalk.lua) how a bot tells the player a queued change is done: f(bot, playerName, kind, wantText)
api.onQueuedDone = nil

-- queued changes: carried out once the bot stands where it may change (checked every few seconds)
local nextSweep = 0
local nextHoldScan = 0 -- (every 60 s: holds of bots in their holder's party are refreshed; review 2026-12-01)
local function sweep()
    local t = os.time()
    if t < nextSweep then
        return
    end

    nextSweep = t + 2
    if t >= (nextHoldScan or 0) and type(BotList) == 'function' then
        nextHoldScan = t + 60
        local okL, list = pcall(BotList)
        for id, row in pairs(okL and list or {}) do
            if type(row) == 'table' and row.online then
                local bot = GetPlayerByID and GetPlayerByID(id) or nil
                if bot then
                    pcall(function()
                        if
                            bot:getCharVar(V.holder) ~= 0 and
                            inParty(bot, bot:getCharVar(V.holder))
                        then
                            bot:setCharVar(V.untilAt, t + HOLD_SECONDS)
                        end
                    end)
                end
            end
        end
    end

    for id, times in pairs(redress) do
        if t >= times[1] then
            table.remove(times, 1)
            if #times == 0 then
                redress[id] = nil
            end

            local bot = GetPlayerByID and GetPlayerByID(id) or nil
            if bot and shopAfter[id] then
                shopAfter[id] = nil
                pcall(api.shop, bot, 'new job')
            end

            if bot and gear and gear.equipOwned then
                local okE, err = pcall(gear.equipOwned, bot)
                local function worn(slot)
                    local okW, w = pcall(function()
                        return bot:getEquipID(slot)
                    end)

                    return okW and tostring(w) or '?'
                end

                -- (equipOwned returns the gil spent, always 0 here: log what it wears instead)
                print(string.format('[BotJob] %s: dressed for %s/%s%s; main hand %s, off hand %s, body %s', bot:getName(),
                    NAMES[bot:getMainJob()] or '?', NAMES[bot:getSubJob()] or '-', okE and '' or string.format(' (error: %s)', tostring(err)),
                    worn(0), worn(1), worn(5)))
            end
        end
    end

    -- a bot whose trip is over and that has not come back on its own (stay mode) is brought to its leader, as
    -- upstream's follow does (bots.lua zone follow)
    for id, r in pairs(returning) do
        local okR = pcall(function()
            local bot = GetPlayerByID and GetPlayerByID(id) or nil
            local player = GetPlayerByID and GetPlayerByID(r.playerId) or nil
            if not bot or not player or t - r.since > RETURN_FOR or not inParty(bot, r.playerId) or bot:getZoneID() == player:getZoneID() then
                returning[id] = nil
            elseif xi.callTimer and select(2, xi.callTimer.left(player, id)) == 'fight' then
                r.since = t -- (2026-12-22, review: travel time) never into a fight, as the zone follow: it waits (bounded there)
            elseif t >= (bot:getCharVar('[Bot]BackAt') or 0) + RETURN_GRACE then
                returning[id] = nil
                local pos = player:getPos()
                if xi.navguard and type(xi.navguard.setPos) == 'function' then
                    xi.navguard.setPos(bot, pos.x + 1, pos.y, pos.z + 1, pos.rot, player:getZoneID(), pos)
                else
                    bot:setPos(pos.x + 1, pos.y, pos.z + 1, pos.rot, player:getZoneID())
                end

                print(string.format('[BotJob] %s: back from its trip to %s', bot:getName(), player:getName()))
            end
        end)
        if not okR then
            returning[id] = nil
        end
    end

    for id, p in pairs(pending) do
        local bot = GetPlayerByID and GetPlayerByID(id) or nil
        local player = p.playerId ~= 0 and GetPlayerByID and GetPlayerByID(p.playerId) or nil
        -- (review 2026-12-01) the player is nil to GetPlayerByID while zoning: only a long absence drops the request
        if player then
            p.missingSince = nil
        elseif p.kind ~= 'release' then
            p.missingSince = p.missingSince or t
        end

        -- on a trip it stays in town until the change is done (also with the call timer at 0)
        if p.trip and bot then
            pcall(function()
                if (bot:getCharVar('[Bot]BackAt') or 0) < t + 15 then
                    bot:setCharVar('[Bot]BackAt', t + 15)
                    bot:setCharVar('[Bot]JobTrip', t + 15)
                end
            end)
        end

        if t - p.at > QUEUE_FOR or (p.missingSince and t - p.missingSince > 120) then
            pending[id] = nil
            print(string.format('[BotJob] queued %s for bot %d dropped (%s)', p.kind, id, t - p.at > QUEUE_FOR and 'too old' or 'player offline'))
        -- (review) a job change needs its player (the hold is theirs): while they zone it waits; the offline rule above
        -- drops it after 2 minutes
        elseif bot and api.canChangeHere(bot) and not busyNow(bot, p.trip) and (p.kind ~= 'change' or player) then
            pending[id] = nil
            if p.trip and p.playerId ~= 0 then
                returning[id] = { playerId = p.playerId, since = t }
            end

            local want
            if p.kind == 'shop' then
                local n, spent, learned = api.shop(bot, string.format('trip for %s', tostring(p.playerName)))
                want = { changed = n, spent = spent, learned = learned }
            elseif p.kind == 'sell' then
                local free, task = api.sell(bot)
                want = { free = free or 0, task = task or {} }
            elseif p.kind == 'change' then
                local code = api.check(bot, p.main, p.sub ~= 0 and p.sub or nil)
                if code then
                    print(string.format('[BotJob] queued change for %s dropped: %s', bot:getName(), code))
                else
                    apply(player, bot, p.main, p.sub)
                    want = string.format('%s%s', NAMES[p.main], p.sub ~= 0 and string.format('/%s', NAMES[p.sub]) or '')
                end
            else
                if bot:getCharVar(V.holder) ~= 0 then
                    releaseNow(bot)
                    want = 'release'
                end
            end

            if want and p.playerName ~= '' then
                if api.onQueuedDone then
                    pcall(api.onQueuedDone, bot, p.playerName, p.kind, want, p.soon, p.trip)
                elseif player then
                    player:printToPlayer(string.format('[BotJob] %s is now %s, as you asked.', bot:getName(), jobText(bot)), CH)
                end
            end
        end
    end
end

if xi.bots and type(xi.bots.onTick) == 'function' then
    local onTick = xi.bots.onTick
    xi.bots.onTick = function(...)
        pcall(sweep)
        return onTick(...)
    end
end

-- { { job = id, name = 'WHM', level = n }, ... } highest first, and the current main/sub text
function api.describe(bot)
    local out = {}
    for id = 1, 22 do
        if jobOpen(id) and hasJob(bot, id) then
            out[#out + 1] = { job = id, name = NAMES[id], level = jobLevel(bot, id) }
        end
    end

    table.sort(out, function(a, b)
        return a.level > b.level
    end)

    return out, jobText(bot), subUnlocked(bot)
end

api.parseJob = parseJob
api.isHeld = function(bot)
    if bot:getCharVar(V.holder) == 0 then
        return false
    end

    -- (2026-12-14) a member whose jobs its owner chooses holds nothing: its squad record is the home of its jobs, and a
    -- hold left from before would put its old jobs back on the character against the record (recordRequest)
    if ownerChoosesJobs(bot) then
        clearHold(bot)
        return false
    end

    return true
end

api.inParty = inParty
api.NAMES = NAMES
api.jobLevel = jobLevel

local command = {}
command.cmdprops = { permission = 0, parameters = 'sssss' }

-- (D1) !botjob <Name> fav [add|drop|focus <JOB> [confirm]]
local function favorites(player, bot, op, jobText, confirm)
    local L = xi.botsLive
    if not (L and L.fav) then
        player:printToPlayer('[BotJob] Favorite jobs are not installed (bots_live_favorites.lua).', CH)
        return
    end

    if not op or op == '' then
        player:printToPlayer(string.format('[BotJob] %s\'s favorite jobs: %s (%s).', bot:getName(), L.fav.text(L.fav.get(bot)),
            bot:getCharVar('[BotFav]Set') == 1 and 'chosen by a friend' or 'its own choice'), CH)
        return
    end

    op = string.lower(op)
    local job = parseJob(jobText or '')
    if not (op == 'add' or op == 'drop' or op == 'focus') or not job then
        player:printToPlayer('[BotJob] !botjob <Name> fav add|drop|focus <JOB> [confirm]', CH)
        return
    end

    local okF, F = pcall(require, 'modules/custom/lua/bots_friends')
    local friend = okF and type(F) == 'table' and type(F.isFriendBot) == 'function' and F.isFriendBot(bot:getID())
    if not friend then
        player:printToPlayer(string.format('[BotJob] %s plans its own jobs: only a friend can change its favorites.', bot:getName()), CH)
        return
    end

    local list, why = L.fav.propose(bot, op, job)
    if not list then
        local text = ({ same = 'Nothing to change', notlevelled = 'It has not played that job yet', last = 'That is its only favorite',
            full = 'It can\'t keep up with any more jobs: drop one first' })[why] or 'Nothing to change'
        player:printToPlayer(string.format('[BotJob] %s: %s (favorites: %s).', bot:getName(), text, L.fav.text(L.fav.get(bot))), CH)
        return
    end

    local jobName = string.upper(jobText)
    local means = ({
        add = string.format('it will start keeping and lotting on %s gear', jobName),
        drop = string.format('it will stop keeping %s gear and may sell it next time it is in town', jobName),
        focus = string.format('it will mostly play %s and collect gear for it', jobName),
    })[op]
    if string.lower(confirm or '') ~= 'confirm' then
        player:printToPlayer(string.format('[BotJob] %s %s: %s. New favorites: %s. Repeat with "confirm" to do it.', op, jobName, means, L.fav.text(list)), CH)
        return
    end

    local now = L.fav.set(bot, list, player:getName())
    player:printToPlayer(string.format('[BotJob] %s\'s favorite jobs are now %s.', bot:getName(), L.fav.text(now)), CH)
end

command.onTrigger = function(player, name, arg1, arg2, arg3, arg4)
    if not name or name == '' then
        player:printToPlayer('[BotJob] !botjob <Name>   |   !botjob <Name> <JOB>[/<SUB>]   |   !botjob <Name> release', CH)
        return
    end

    local id, row, bot = findBot(name)
    if not id then
        player:printToPlayer(string.format('[BotJob] No bot player named %s.', name), CH)
        return
    elseif not bot then
        player:printToPlayer(string.format('[BotJob] %s is offline; its jobs can only be read and changed while it is online.', row.name), CH)
        return
    end

    if not arg1 or arg1 == '' then
        listJobs(player, bot)
        return
    end

    local busy = false
    pcall(function()
        busy = bot:isEngaged() or bot:isDead()
    end)

    if
        string.lower(arg1) == 'fav' or
        string.lower(arg1) == 'favs' or
        string.lower(arg1) == 'favorites'
    then
        favorites(player, bot, arg2, arg3, arg4)
        return
    end

    if string.lower(arg1) == 'release' then
        local _, _, text = api.release(bot, player)
        player:printToPlayer(string.format('[BotJob] %s', text), CH)
        return
    elseif string.lower(arg1) == 'cancel' then
        local dropped = api.cancel(bot)
        player:printToPlayer(string.format(dropped and '[BotJob] %s\'s queued job change is dropped.' or '[BotJob] %s has no queued job change.', bot:getName()), CH)
        return
    end

    local mainText, subText = arg1:match('^(%a+)/(%a+)$')
    if not mainText then
        mainText, subText = arg1, arg2
    end

    local main = parseJob(mainText)
    local sub = subText and subText ~= '' and parseJob(subText) or nil
    if not main or (subText and subText ~= '' and not sub) then
        player:printToPlayer('[BotJob] Unknown job. Jobs: WAR MNK WHM BLM RDM THF PLD DRK BST BRD RNG SAM NIN DRG SMN BLU COR PUP.', CH)
        return
    end

    local _, _, lines = api.request(player, bot, main, sub)
    for _, line in ipairs(lines) do
        player:printToPlayer(string.format('[BotJob] %s', line), CH)
    end
end

xi.module.registerCommand('botjob', command)
