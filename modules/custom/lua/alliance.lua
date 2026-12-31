-----------------------------------
-- Alliances: the shared state (xi.alliance). One record per controller, the real player an AI member follows: who is in
-- which party, the roles and their turn order, the standing calls, the tactics on, the kill order and the working plan.
--
--   * Nothing here acts. The calls are read by alliance_calls.lua, movement by alliance_marks.lua, forming by
--     alliance_form.lua, plans by alliance_plans.lua, entry by alliance_entry.lua; this file keeps what they set, lists
--     it (A.status), ends it (A.follow, A.reset, A.end_) and tells the others when it changes (A.listen, A.fire).
--   * The gambits engine reads the state from local vars on the member (ALLY_PARTY, ALLY_GATES, ALLY_TANK, ALLY_TURN_*,
--     ALLY_SUPPORT, ALLY_MB, ALLY_KILL, ALLY_SLEEP). They are written here whenever the state changes and
--     when a member comes out (a new character object after it zoned or logged in: A.tick sees ALLIANCE_SEEN at 0). All
--     are 0 when unused. ALLY_TACTICS is written by the Rule Set loader, which knows the bit order of the member's set.
--   * The state is kept in memory by character id and name, never by entity: it outlives the controller zoning. It is
--     gone at a server restart; the plan is saved by alliance_plans.lua. (2026-12-19) A formed alliance is formed
--     again at the log in after a restart, from the saved line-up and the formed mark (alliance_form.lua F.restore).
--   * A player who never uses any of this has no record: every function answers "no alliance, party 1, nothing set" and
--     the tick does nothing.
--   * More than one player (design 4.5). A member belongs to one player: a recruit or squadmate to its owner, a bot to
--     the controller it is registered to (A.register: lined up or invited into an alliance). While that player is away
--     (a change of area, a log in) such a member has no controller and waits; another player's calls never reach it and
--     nothing that player set for it is dropped. Only a bot that belongs to nobody follows the leader of its party, or
--     the first real player there. A registration ends when its controller lets go (kick, breakup, the grace after it
--     left), when the bot stands in another real player's party, or when another player lines it up after its
--     controller has been away longer than a change of area takes (A.GONE_AFTER).
--   * Party numbers are the alliance's, the same for every player in it: party 1 is the party of the player who formed
--     it, 2 and 3 the parties that player lined up, and a second player's own party has the number those leave free.
--
-- Roles: a member has one of tanks, melee, mages, ranged, may be one of the healers, and holds any number of raid roles
-- (stunners, sleepers, kiters, pullers, raisers, 2hr). The party roles are the Gambits party roles: naming a member sets
-- its SQUAD_ROLE through squad_jobs.lua J.setRole, as the Gambits editor does, and a party role nobody was named for is
-- read from SQUAD_ROLE or the main job, so the White Mages are healers and the Paladins tanks with nothing set.
-- (2026-12-14) Single party, deliberate exception: "attack <t>" in party chat holds until the monster dies, "stop", a
-- new "attack", "follow", "stay", "reset all", or, without plans, the player engaging another monster with Defend the party on (bots.lua
-- xi.bots.memberOrder). Before, the members answered "on it" and dropped the target the next turn. It shows in
-- !squad status and as an "in force" chip on the panel.
-- (2026-12-14, the owner: an alliance works with no setup) The sleepers, stunners and raisers nobody was named for are
-- read from what each member can do now (A.AUTO: a sleep spell, Stun, a Raise), and the tanks of a formed alliance are
-- put in order by job. "!squad role" is the override: a list the player set is used as it is. A turn order read this way
-- reaches the engine only in a formed alliance; a single party with no list reads all zeros, as before. Kiters, pullers
-- and the 2hr order are the player's to name.
-- (2026-12-16, the owner with wildthing: "we remove the tactic, and just leave sleep adds gambits in the interface") There is
-- no sleep duty and no switch for it any more: a member sleeps adds by its Gambits rules (the Stock Alliance sets' sleep rows
-- run whenever their own conditions hold). ALLY_SLEEP is the engine's sleep safety: 1 for every member of a group that has a
-- sleeper (a member whose current rules hold a sleep row, A.ableTo), plans or not; the monster's id for "keep asleep <t>";
-- else 0 (refresh). With it the engine marks a slept add so the others leave it, keeps area actions off sleeping monsters,
-- skips an area sleep that would reach the fight and takes no add while nobody fights yet. A formed alliance has the same
-- safety through ALLY_PARTY. The built-in tactic "alliance" is on for every member of a formed alliance (the Stock rows
-- only an alliance needs: Stun in turn, the main tank's Cure across parties, Raise in turn): a reserved word, never set with
-- "tactic", and A.tacticsOf returns it with the player's tactics (A.playerTactics leaves it out).
--
-- Events (A.listen): 'formed', 'ended', 'roles' (detail: the role), 'calls' ({ key, value }), 'tactics' ({ name, on }),
-- 'kill' ({ order }), 'plan', 'watchlist', 'reset', 'member' ('registered' | 'out' | 'left'). What ends several things
-- at once says so call by call: A.follow and A.reset fire 'calls' once per key that was on, with the members that had it;
-- A.reset then 'tactics' and 'reset'; A.end_ 'calls', 'tactics', 'kill', then 'ended'.
-----------------------------------
xi = xi or {}
-- (2026-12-14) the master switch (squad.lua xi.squad.alliancesOn, world rule SQUAD_ALLIANCES): off, nothing here loads and
-- xi.alliance stays nil, so alliance_form, _marks, _calls, _plans and _entry load nothing either and every hook asks no more.
-- (2026-12-15) The engine reads the answer once, after this line (squad_alliance_on.h SwitchedOn)
-- (2026-12-16) decided once per server start: a file watcher re-run of this file keeps the first answer
if not rawget(xi.squad, 'allianceDecided') then
    xi.squad.allianceDecidedOn = xi.squad.alliancesOn()
    xi.squad.allianceDecided = true
end

if not xi.squad.allianceDecidedOn then
    print('[alliance] Alliances are switched off (SQUAD_ALLIANCES = 0, settings/main.lua)')
    return {}
end

xi.alliance = xi.alliance or {}
local A = xi.alliance

A.records     = A.records or {}     -- [controller char id] = record (A.ensure)
A.index       = A.index or {}       -- [member char id] = the controller char id whose record holds something for it
A.cache       = A.cache or {}       -- [member char id] = { at = second, id = controller char id or 0 } (A.controllerOf)
A.last        = A.last or {}        -- [bot char id] = { id = the player a bot nobody lined up followed last, at = second }
A.listeners   = A.listeners or {}   -- [event] = { { fn = fn, key = key }, ... }
A.notices     = A.notices or {}     -- [player char id] = { [key] = { text, names, last } }: lines that name many members (A.notice)
A.describe    = A.describe or {}    -- [call key] = function(value) -> text, for A.status
A.RESERVED    = A.RESERVED or {}    -- [word] = true: not free as a name the player chooses
A.RESERVED_AS = A.RESERVED_AS or {} -- [word] = 'a role', 'a job', ... for the reason A.nameProblem gives

-- (the records outlive this file being run again: one made by an older run gets what this one keeps in it)
for _, c in pairs(A.records) do
    c.wrote = c.wrote or {}
    c.guests = c.guests or {}
end

-- the built-in tactics (the Stock Rule Sets' gates): never set by "tactic", never listed as the player's
A.BUILTIN_TACTICS = { alliance = true }

A.LEAVE_GRACE = 30 -- seconds a member may be outside the controller's party and alliance before its state is dropped
A.GONE_AFTER  = 20 -- seconds a controller is away before another player may line up its members (longer than a change of area)
A.AWAY_FREE   = 1800 -- seconds a bot nobody lined up waits for its player that went offline (as alliance_form.lua F.AWAY_END)
A.MAX_NAME    = 16
A.NAMES_SHOWN = 8  -- names a line that names many members lists before "and n more" (A.nameList)
A.CHAT_PARTY  = 4  -- BotChat's kind for party chat
A.NO_SPELL    = 896 -- spell ids from here on are Trusts (custom/v2/words.lua): their names are people, not spells

-- party roles: the role number of squad_jobs.lua (J.ROLE_BIT) and squad_party_role.h
A.PARTY_ROLES = { tanks = 1, melee = 2, mages = 3, ranged = 4, healers = 5 }
A.ONE_OF      = { 'tanks', 'melee', 'mages', 'ranged' } -- a member is in one of these lists at most
A.HEALER      = 5
A.ROLE_ORDER  = { 'tanks', 'healers', 'melee', 'mages', 'ranged', 'stunners', 'sleepers', 'kiters', 'pullers', 'raisers', '2hr' }
-- (fix 6) what nothing acts on yet is kept (a saved plan or a share code still loads it) but not shown: the pullers role
A.STORED_ONLY = { pullers = true }
A.SHOWN_ROLES = { 'tanks', 'healers', 'melee', 'mages', 'ranged', 'stunners', 'sleepers', 'kiters', 'raisers', '2hr' }
-- (2026-12-15, the owner: kiting is left out of the first release) Kiting is switched off here: the call says so, a
-- tactic may not hold it, and the kiters role is kept but not shown (as the pullers role). The code stays (alliance_marks.lua
-- kiteTurn, leaveAlone): a play test and a code review found it does not hold up in a real fight yet (a kiter that leaves,
-- rules held while it runs, an off tank that kites, other tanks' rows on adds, pets). A.setKiting(true) turns it on for
-- the tests and for the day it is finished.
A.KITING = false
function A.setKiting(on)
    A.KITING = on == true
    A.STORED_ONLY.kiters = not A.KITING or nil
    A.SHOWN_ROLES = {}
    for _, role in ipairs({ 'tanks', 'healers', 'melee', 'mages', 'ranged', 'stunners', 'sleepers', 'kiters', 'raisers', '2hr' }) do
        if role ~= 'kiters' or A.KITING then
            A.SHOWN_ROLES[#A.SHOWN_ROLES + 1] = role
        end
    end
end

A.setKiting(false)
A.ROLE_ONE    =
{
    tanks = 'tank', healers = 'healer', melee = 'melee', mages = 'mage', ranged = 'ranged', stunners = 'stunner',
    sleepers = 'sleeper', kiters = 'kiter', pullers = 'puller', raisers = 'raiser', ['2hr'] = '2hr',
}

-- the local var a role's turn order is written to (the place in the list, 0 = not in it)
A.TURN_VARS =
{
    tanks = 'ALLY_TANK', stunners = 'ALLY_TURN_STUN', sleepers = 'ALLY_TURN_SLEEP', raisers = 'ALLY_TURN_RAISE',
    ['2hr'] = 'ALLY_TURN_2HR',
    -- (fix 6) no ALLY_TURN_KITE, ALLY_TURN_PULL: nothing read them (kiting asks A.role('kiters') itself)
}

A.VARS =
{
    'ALLY_PARTY', 'ALLY_GATES', 'ALLY_TANK', 'ALLY_TURN_STUN', 'ALLY_TURN_SLEEP', 'ALLY_TURN_RAISE', 'ALLY_TURN_2HR',
    'ALLY_SUPPORT', 'ALLY_MB', 'ALLY_KILL', 'ALLY_SLEEP', 'ALLY_LIFT',
    -- (fix 10) the marker "this member's state is written" (A.tickRecord): no engine var, and not named ALLY_* so that a
    -- member of an ended alliance reads every ALLY_* var at 0 (as ALLY_SEEN, the tick wrote it back to 1)
    'ALLIANCE_SEEN',
}

-- The raid roles that are read from what a member can do while no list names anyone for them. spells, abilities: names
-- in xi.magic.spell and xi.jobAbility; one of them learned and usable at the member's level puts it in the role.
-- first: the job words that go first in the turn order, in this order; healersFirst: the healers do. After that, party
-- 1 first and line-up order.
--   * stunners: what the engine orders by this role (gambits_container.cpp RuleTurn). Shield Bash is a hate row there,
--     ordered by the tanks, so it makes nobody a stunner.
-- (2026-12-14, the owner: roles follow the rows) families: the spell families a rule may name for it (a Rule Set row
-- "family SLEEP"); word: how a check names such a rule ("no sleep rule"). With the Rule Set loader there (A.roleChecker,
-- gambits_member.lua) a member is in the role only when its CURRENT rules have a row that can do it; what it can cast is
-- the answer only for a member whose rules are not known (A.rolesOf's stand-ins, an older loader).
A.AUTO =
{
    sleepers =
    {
        spells    = { 'SLEEP', 'SLEEP_II', 'SLEEPGA', 'SLEEPGA_II', 'FOE_LULLABY', 'FOE_LULLABY_II', 'HORDE_LULLABY', 'HORDE_LULLABY_II', 'REPOSE' },
        families  = { 'SLEEP', 'SLEEPGA', 'FOE_LULLABY', 'HORDE_LULLABY' },
        abilities = {},
        first     = { 'rdm', 'brd', 'blm' },
        word      = 'sleep',
    },
    stunners =
    {
        spells    = { 'STUN', 'HEAD_BUTT' },
        families  = {},
        abilities = { 'WEAPON_BASH', 'VIOLENT_FLOURISH' },
        first     = { 'blm', 'drk' },
        word      = 'Stun',
    },
    raisers =
    {
        spells       = { 'RAISE', 'RAISE_II', 'RAISE_III', 'ARISE' },
        families     = { 'RAISE' },
        abilities    = {},
        first        = {},
        healersFirst = true,
        word         = 'Raise',
    },
}

A.AUTO_EVERY = 30                     -- seconds after which a formed alliance reads them again (a level, a spell learned)
A.TANK_FIRST = { 'pld', 'run', 'nin' } -- the tanks of a formed alliance nobody put in order: these jobs first, in this order

-- ALLY_GATES. (2026-12-15, play test: a kiter held back from the first second never drew the monster) KITE is set only once the
-- kiter has the monster (the kite call's `taken`, alliance_marks.lua kiteTurn): while it takes it, its rules run as usual
A.GATE     = { MELEE = 1, MAGIC = 2, TWO_HOUR = 4, KITE = 8 }
A.POSITION = { to = true, layout = true, away = true, side = true, spread = true, stack = true, bring = true }

-- job words, by job number (xi.job: 1 WAR .. 22 RUN); A.JOB_ID is the other way round
A.JOBS =
{
    'war', 'mnk', 'whm', 'blm', 'rdm', 'thf', 'pld', 'drk', 'bst', 'brd', 'rng',
    'sam', 'nin', 'drg', 'smn', 'blu', 'cor', 'pup', 'dnc', 'sch', 'geo', 'run',
}

A.JOB_ID = {}
for jobId, word in ipairs(A.JOBS) do
    A.JOB_ID[word] = jobId
end

-----------------------------------
-- small things used all over
-----------------------------------
-- squad_jobs.lua (the party roles), or nil when it cannot be loaded
local function squadJobs()
    local ok, jobs = pcall(require, 'modules/custom/lua/squad_jobs')
    if ok and type(jobs) == 'table' and type(jobs.rolesMask) == 'function' then
        return jobs
    end

    return nil
end

-- (2026-12-15) the Defaults of a new plan: how the alliance stands when no tactic is on. Every plan's Defaults hold a row of
-- each of these kinds first (where everyone stands, auto-assist), changed by the player but never removed
-- (alliance_plans.lua plans.BASE); "reset all", form and a plan loaded make them so (alliance_calls.lua C.applyDefaults)
A.NEW_DEFAULTS = { 'follow', 'assist on' }

-- (2026-12-16, glue) a new plan's Defaults for this player: with plans (xi.squad.plansOn) the eight rows of alliance_plans.lua
-- plans.BASE, else the three above. controller nil (its player is away): the three
function A.newDefaults(controller)
    local plans = rawget(A, 'plans')
    local squad = rawget(xi, 'squad')
    if
        controller == nil or
        type(plans) ~= 'table' or
        type(plans.cleanDefaults) ~= 'function' or
        type(squad) ~= 'table' or
        type(rawget(squad, 'plansOn')) ~= 'function' or
        not squad.plansOn(controller)
    then
        return A.NEW_DEFAULTS
    end

    return plans.cleanDefaults({})
end

-- every list a plan has, so nobody has to ask whether one is there
local function fillPlan(plan)
    for _, key in ipairs({ 'lineup', 'partyNames', 'roles', 'zones', 'watchlists', 'tactics', 'defaults', 'macros', 'cautions' }) do
        plan[key] = plan[key] or {}
    end

    plan.defaultCalls = plan.defaultCalls or { unpack(A.NEW_DEFAULTS) }

    for n = 1, 3 do
        plan.lineup[n] = plan.lineup[n] or {}
    end

    return plan
end

local hostOf -- (below: the record of the formed alliance a character stands in)

-- (fix 4) does this record's player stand in a formed alliance: its own, or (co-op) another player's that it joined? A visitor's
-- members get roles read from jobs (tanks, sleepers ...) among her own members there, as the player who formed it has
local function inAlliance(c)
    if c == nil then
        return false
    elseif c.formed then
        return true
    end

    local player = GetPlayerByID(c.id)
    local host = player and hostOf(player) or nil
    return host ~= nil and host ~= c
end

-- the player a member belongs to, here or away: the owner of a recruit or squadmate; else the controller it is registered
-- to, unless it stands in another real player's party by now (it was invited there: that registration is of the past,
-- and its record lets go of it at the next chance). -> that player's char id, and true for an owner; or nil
local function keeperOf(id, member)
    local recruits = xi.recruits
    local ownerId = (recruits and recruits.ownerOf) and recruits.ownerOf(id) or nil
    if ownerId ~= nil then
        return ownerId, true
    end

    local c = A.records[A.index[id] or 0]
    if c == nil or c.members[id] == nil then
        return nil
    end

    local leader = member and member:getPartyLeader() or nil
    local leaderId = leader and leader:getID() or c.id
    if
        leaderId ~= c.id and
        leader:getObjType() == xi.objType.PC and
        not BotIsBot(leaderId)
    then
        return nil
    end

    return c.id, false
end

-- has this player been away for longer than a change of area takes? (its record says since when: A.tick)
local function gone(playerId)
    local c = A.records[playerId or 0]
    return c ~= nil and c.awayAt ~= nil and GetSystemTime() - c.awayAt >= A.GONE_AFTER
end

-- the record that holds this member's state: that of the player it belongs to (here or away), else that of the player
-- it follows now, else the one it is indexed under (a free bot whose player is changing areas: what was set stays)
local function recordOf(member)
    if next(A.records) == nil then
        return nil
    end

    local id = member:getID()
    local keptBy = keeperOf(id, member)
    if keptBy ~= nil then
        return A.records[keptBy]
    end

    local controller = A.controllerOf(member)
    if controller ~= nil then
        return A.records[controller:getID()]
    end

    return A.records[A.index[id] or 0]
end

-- (2026-12-16, review) the record that keeps this member's calls, as A.call finds it (alliance_calls.lua C.planValue)
A.recordOf = recordOf

-- every local var of a member back to 0 (it left, or the alliance ended)
local function zero(member)
    for _, var in ipairs(A.VARS) do
        member:setLocalVar(var, 0)
    end

    member:setLocalVar('ALLY_TACTICS', 0) -- (the Rule Set loader writes it; a member that is let go has no tactic on)
end

-- a record lets go of a member: its registration, calls and tactics. The entity (when it is online) reads all zeros again
local function forget(c, id)
    c.members[id] = nil
    c.calls[id] = nil
    c.tactics.member[id] = nil
    c.away[id] = nil
    c.wrote[id] = nil
    c.auto, c.autoAt = nil, nil
    -- (code review 2026-12-15) its calls are gone: it gets the plan's Defaults again when it comes out (alliance_calls.lua)
    if c.defaultsFor ~= nil then
        c.defaultsFor[id] = nil
    end

    A.cache[id] = nil
    if A.index[id] == c.id then
        A.index[id] = nil
    end

    local member = GetPlayerByID(id)
    if member then
        zero(member)
    end

    return member
end

-- a record takes a member's state: what another record still held for it is dropped first. Never from the player the
-- member belongs to or follows: a recruit is its owner's; a registered member is its controller's (registering: until
-- that player has been away for A.GONE_AFTER seconds); a free bot is the one's it follows now.
-- -> false when the member is another player's: nothing was taken, nothing is to be set for it
local function take(c, id, registering)
    local member = GetPlayerByID(id)
    local other = A.records[A.index[id] or 0]
    local keptBy, owned = keeperOf(id, member)
    if
        keptBy ~= nil and
        keptBy ~= c.id and
        (owned or not registering or not gone(keptBy))
    then
        return false
    end

    local controller = (keptBy == nil and member ~= nil) and A.controllerOf(member) or nil
    local theirs = controller ~= nil and controller:getID() ~= c.id
    local holds = theirs and other ~= nil and other.id == controller:getID()
    if theirs and (not registering or holds) then
        return false
    end

    if other ~= nil and other ~= c then
        forget(other, id)
    end

    A.index[id] = c.id
    return true
end

-- is this member in the party role by what the engine reads (its SQUAD_ROLE, else its main job)?
local function derived(member, role)
    local jobs = squadJobs()
    local bit = jobs and jobs.ROLE_BIT[A.PARTY_ROLES[role] or 0] or nil
    if bit == nil then
        return false
    end

    return jobs.hasBit(jobs.rolesMask(member:getLocalVar('SQUAD_ROLE'), member:getMainJob()), bit)
end

-- can this member do one of the things that make a role (A.AUTO)? A spell it has learned and its main or support job
-- casts at its level (what bots.lua asks before it takes a request, without the MP), or a job ability its main or
-- support job has at its level (squad_ja_jobs_data.lua, as bots.lua reads it)
local function can(member, what)
    local mainJob, mainLvl = member:getMainJob(), member:getMainLvl()
    local subJob, subLvl = member:getSubJob(), member:getSubLvl()
    for _, name in ipairs(what.spells) do
        local id = xi.magic.spell[name]
        local spell = (id ~= nil and member:hasSpell(id)) and GetSpell(id) or nil
        local main = spell and spell:getLevel(mainJob) or 0
        local sub = spell and spell:getLevel(subJob) or 0
        if (main > 0 and main <= mainLvl) or (sub > 0 and sub <= subLvl) then
            return true
        end
    end

    local okD, data = pcall(require, 'modules/custom/lua/squad_ja_jobs_data')
    for _, name in ipairs(okD and what.abilities or {}) do
        local needs = data.abilities[xi.jobAbility[name] or 0]
        if
            needs ~= nil and
            ((mainJob == needs[1] and mainLvl >= needs[2]) or
            (not needs.main and subJob == needs[1] and subLvl >= needs[2]))
        then
            return true
        end
    end

    return false
end

-- can this member take the role (A.AUTO)? Its current rules have a row that can do it (A.roleChecker, the Rule Set loader);
-- for a member whose rules are not known, what it can cast now. -> bool, and whether its rules answered
function A.ableTo(member, role)
    local auto = A.AUTO[role]
    if auto == nil or member == nil then
        return false, false
    end

    if type(A.roleChecker) == 'function' then
        local okC, byRules = pcall(A.roleChecker, member, role, auto)
        if okC and byRules ~= nil then
            return byRules == true, true
        end
    end

    local ok, able = pcall(can, member, auto)
    return ok and able == true, false
end

-- the roles read from rules are read again at the next tick: a member's rules were built anew (another Rule Set, Apply now,
-- a job change, a save in the Gambits window, a member called). (2026-12-16) So is whether it is a sleeper, and its group's
-- sleep safety is worked out again at the next second (A.sweepSleep); no record is made and nothing is written here
function A.readRolesAgain(member)
    if member == nil then
        return
    end

    A.sleeperKept[member:getID()] = nil
    local c = recordOf(member)
    if c ~= nil and c.auto ~= nil then
        c.autoAt = 0
    end

    local controller = A.controllerOf(member)
    local kept = controller ~= nil and A.sleepKept[controller:getID()] or nil
    if kept ~= nil then
        kept.at = 0
    end
end

-- (2026-12-14) what a formed alliance's sleepers, stunners and raisers lack in their rules, one short line per role: "nobody
-- has a Stun rule", "Mira (RDM) has no sleep rule" (a member named for the role whose rules have
-- no row for it). Nothing outside a formed alliance, and nothing while the members' rules are not known.
-- (2026-12-14, soak S) a member on its job's Stock set that can cast it but has no row for it (a Paladin can Raise, its Stock
-- set keeps it on the tank's work) is not listed unless the plan names it for the role: the Stock sets are the default, and a
-- first alliance with no setup was told "Lorley (PLD), Kelley (PLD) have no Raise rule" with nothing to fix.
-- (fix 11, regression 4) only a member that holds the role is named: one in the plan's list for it (a role read from the
-- jobs holds only members whose rows can do it, so none of them lacks one). A member on its own set that could cast it
-- but holds no such role was named by the ready check and plan check ("Torik (RDM) has no sleep rule"), a leftover of the
-- design in which every member's own set was checked for alliance rows.
function A.ruleGaps(controller)
    local c = A.record(controller)
    local lines = {}
    if not inAlliance(c) or type(A.roleChecker) ~= 'function' then
        return lines
    end

    local all = A.all(controller)
    for _, role in ipairs({ 'sleepers', 'stunners', 'raisers' }) do
        local auto = A.AUTO[role]
        local named = {}
        for _, name in ipairs(c.plan.roles[role] or {}) do
            named[name] = true
        end

        local have, lacking, known = 0, {}, 0
        for _, member in ipairs(all) do
            local able, byRules = A.ableTo(member, role)
            known = known + (byRules and 1 or 0)
            if able then
                have = have + 1
            elseif byRules and named[member:getName():lower()] then
                lacking[#lacking + 1] = string.format('%s (%s)', member:getName(), string.upper(A.JOBS[member:getMainJob()] or '?'))
            end
        end

        if known > 0 and have == 0 then
            lines[#lines + 1] = string.format('nobody has a %s rule', auto.word)
        elseif #lacking > 0 then
            lines[#lines + 1] = string.format('%s %s no %s rule', table.concat(lacking, ', '), #lacking == 1 and 'has' or 'have', auto.word)
        end
    end

    return lines
end

-- `found` ({ member = , at = its place in A.all }, ...) in turn order: the jobs of `first` (job words) in that order,
-- then everyone else; inside each, a member that is `ahead` (a set by id) first, then as A.all has them (party 1 first)
local function inTurn(found, first, ahead)
    local rank = {}
    for i, word in ipairs(first) do
        rank[A.JOB_ID[word]] = i
    end

    for _, entry in ipairs(found) do
        entry.rank = rank[entry.member:getMainJob()] or #first + 1
        entry.late = (ahead ~= nil and not ahead[entry.member:getID()]) and 1 or 0
    end

    table.sort(found, function(a, b)
        if a.late ~= b.late then
            return a.late < b.late
        elseif a.rank ~= b.rank then
            return a.rank < b.rank
        end

        return a.at < b.at
    end)

    local out = {}
    for i, entry in ipairs(found) do
        out[i] = entry.member
    end

    return out
end

-- is a turn order kept for this role? One the player named, always; one read from jobs and spells (the tanks, A.AUTO)
-- only in a formed alliance: a single party with two Paladins and no "!squad role tanks" keeps both of them on their
-- hate rules, as before. A tank swap with no list named (c.tankLead) keeps the tanks' order in a single party too, so
-- the engine does what the member said and the status shows
local function turns(c, role)
    return #(c.plan.roles[role] or {}) > 0 or (inAlliance(c) and (role == 'tanks' or A.AUTO[role] ~= nil)) or
        (role == 'tanks' and c.tankLead ~= nil)
end

-- the members of a role among `all` (A.all), in turn order: the named ones that are out. A role nobody was named for is
-- read from the members: a party role from SQUAD_ROLE or the main job (the tanks of a formed alliance by A.TANK_FIRST,
-- else in line-up order), sleepers, stunners and raisers from what each can do (A.AUTO). In a formed alliance those
-- three are kept in the record (c.auto, ids in turn order) until its members change (A.tickRecord) or A.AUTO_EVERY
-- seconds have passed; a single party reads them when a call asks
local function roleFrom(c, all, role)
    local names = c and c.plan.roles[role] or nil
    local out = {}
    if names ~= nil then
        local byName = {}
        for _, member in ipairs(all) do
            byName[member:getName():lower()] = member
        end

        -- (2026-12-17, the owner: one meaning) a party role is who has its tick (Plan > Roles; by job until the player ticks), for an
        -- order and a row as for a rule's target; the list of the plan only says who goes first. Before, a tank ticked after the
        -- list was made was a tank for the rules and none for "tanks hold". One the list names that has not the role now (other
        -- roles were given to it, or none and its job is no such job) does not count, as it does not for a rule's target
        local ticked = A.PARTY_ROLES[role] ~= nil
        local listed = {}
        for _, name in ipairs(names) do
            local member = byName[name]
            local has = member ~= nil and (not ticked or derived(member, role))
            if has then
                out[#out + 1] = member
                listed[name] = true
            end
        end

        for _, member in ipairs(ticked and all or {}) do
            if not listed[member:getName():lower()] and member:getLocalVar('SQUAD_ROLE') ~= 0 and derived(member, role) then
                out[#out + 1] = member
            end
        end

        return out
    end

    local auto = A.AUTO[role]
    local allied = inAlliance(c)
    local kept = (auto ~= nil and allied and c.auto ~= nil) and c.auto[role] or nil
    if kept ~= nil then
        local byId = {}
        for _, member in ipairs(all) do
            byId[member:getID()] = member
        end

        for _, id in ipairs(kept) do
            out[#out + 1] = byId[id]
        end

        return out
    elseif auto ~= nil then
        local found = {}
        local healers = {}
        for _, member in ipairs(auto.healersFirst and roleFrom(c, all, 'healers') or {}) do
            healers[member:getID()] = true
        end

        for at, member in ipairs(all) do
            -- (a member whose spells cannot be read is in no role)
            if A.ableTo(member, role) then
                found[#found + 1] = { member = member, at = at }
            end
        end

        out = inTurn(found, auto.first, auto.healersFirst and healers or nil)
        if allied then
            c.auto = c.auto or {}
            c.autoAt = c.autoAt or GetSystemTime()
            c.auto[role] = {}
            for i, member in ipairs(out) do
                c.auto[role][i] = member:getID()
            end
        end

        return out
    elseif A.PARTY_ROLES[role] == nil then
        return out
    end

    local found = {}
    for at, member in ipairs(all) do
        if derived(member, role) then
            out[#out + 1] = member
            found[#found + 1] = { member = member, at = at }
        end
    end

    if role == 'tanks' and allied then
        out = inTurn(found, A.TANK_FIRST, nil)
    end

    -- (2026-12-14) a tank swap with no list named turns the order read from the jobs: it starts at the tank swapped in
    -- (c.tankLead), and follows later job changes and arrivals; nothing is written into the plan
    if role == 'tanks' and c ~= nil and c.tankLead ~= nil then
        for i, member in ipairs(out) do
            if member:getID() == c.tankLead and i > 1 then
                local turned = {}
                for step = 0, #out - 1 do
                    turned[#turned + 1] = out[(i + step - 1) % #out + 1]
                end

                return turned
            end
        end
    end

    return out
end

-- (fix 10, the owner: a role makes nobody sleep) for a role that works through rows (A.AUTO: sleepers, stunners, raisers),
-- one line for each member named for it that is out and whose current rules have no row for it: "Mira has no sleep rule:
-- its Rule Set needs one (the Stock Alliance set has it), or it will not sleep." The Stock Alliance set is named only when
-- the one of its job has such a row. A member that is not out, or whose rules are not known, gets no line
-- (fix 11, regression 4) chosen = true (after "plan load"): the rows of the set each member is given now (A.chosenRules, from
-- gambits_member.lua) are judged, not the rules it still runs: a sleeper whose plan set has no sleep row was not named.
function A.noRuleLines(controller, role, chosen)
    local c = A.record(controller)
    local auto = A.AUTO[role]
    local lines = {}
    if auto == nil or c == nil or c.plan.roles[role] == nil then
        return lines
    end

    local okS, sets = pcall(require, 'modules/custom/lua/squad_default_sets')
    for _, member in ipairs(roleFrom(c, A.all(controller), role)) do
        local able, byRules = A.ableTo(member, role)
        local rows = nil
        if
            chosen and
            type(A.chosenRules) == 'function' and
            type(A.roleChecker) == 'function'
        then
            local okRows, found = pcall(A.chosenRules, member, controller)
            rows = okRows and type(found) == 'table' and found or nil
        end

        if rows ~= nil then
            local okJudge, judged = pcall(A.roleChecker, member, role, auto, rows)
            able, byRules = okJudge and judged == true, okJudge and judged ~= nil
        end

        if byRules and not able then
            local job = string.upper(A.JOBS[member:getMainJob()] or '')
            local template = okS and type(sets) == 'table' and type(sets.alliance) == 'table' and sets.alliance[job] or nil
            local okT, stock = false, false
            if template ~= nil and type(A.roleChecker) == 'function' then
                okT, stock = pcall(A.roleChecker, member, role, auto, template.rules or {})
            end

            lines[#lines + 1] = string.format('%s has no %s rule: its Rule Set needs one%s, or it will not %s.', member:getName(), auto.word,
                (okT and stock == true) and ' (the Stock Alliance set has it)' or '', auto.word)
        end
    end

    return lines
end

-- a monster of a kill order that is still there to be killed, or nil
local function living(controller, mobId)
    local mob = GetEntityByID(mobId, controller:getInstance(), true)
    if
        mob == nil or
        not mob:isSpawned() or
        not mob:isAlive() or
        mob:getZoneID() ~= controller:getZoneID()
    then
        return nil
    end

    return mob
end

-- the Gambits party role the lists name this member for (a SQUAD_ROLE value), 0 = it is named in none
local function namedRole(c, member)
    local roles = c.plan.roles
    local name = member:getName():lower()
    local one = 0
    local healer = false
    for _, role in ipairs(A.ONE_OF) do
        for _, listed in ipairs(roles[role] or {}) do
            if listed == name then
                one = A.PARTY_ROLES[role]
            end
        end
    end

    for _, listed in ipairs(roles.healers or {}) do
        healer = healer or listed == name
    end

    local jobs = squadJobs()
    if not healer or jobs == nil then
        return healer and A.HEALER or one
    end

    -- a healer keeps its other role: the one it was named for, else its job's (a Red Mage healer is still a mage)
    local mask = one ~= 0 and jobs.ROLE_BIT[one] or jobs.jobRoleBit(member:getMainJob())
    if not jobs.hasBit(mask, jobs.ROLE_BIT[A.HEALER]) then
        mask = mask + jobs.ROLE_BIT[A.HEALER]
    end

    return jobs.roleValue(mask)
end

-- puts the party role the lists name a member for where the Gambits editor puts it (squad_jobs.lua J.setRole: kept on the
-- controller under the member's settings id, and on the member for the engine). clear: a member no list names goes back
-- to "by job"; without it such a member keeps what the editor set
-- (fix 4) only what the plan set is taken back: c.roleSet[name] = { before = the role it had, value = the role the plan gave }.
-- A role the player ticked in the Gambits editor (before the plan named the member, or after) is left as it is
local function syncRole(controller, c, member, clear)
    local value = namedRole(c, member)
    if value == 0 and not clear then
        return
    end

    local jobs = squadJobs()
    local settingsId = nil
    local stored = member:getLocalVar('SQUAD_ROLE')
    if jobs ~= nil and type(jobs.setRole) == 'function' then
        local v2 = xi.v2 and xi.v2.member
        settingsId = (v2 and v2.settingsId) and v2.settingsId(member, controller) or member:getID()
        stored = controller:getCharVar(jobs.roleVar(settingsId))
    end

    local name = member:getName():lower()
    c.roleSet = c.roleSet or {}
    local set = c.roleSet[name]
    if value ~= 0 then
        c.roleSet[name] = { before = set and set.before or stored, value = value }
    elseif set == nil then
        return -- (the plan never gave it this role: the editor's tick stays)
    else
        c.roleSet[name] = nil
        if stored ~= set.value then
            return -- (changed in the editor since)
        end

        value = set.before
    end

    if settingsId ~= nil and stored ~= value then
        jobs.setRole(controller, { id = settingsId, bot = true, entity = member }, value)
    end

    member:setLocalVar('SQUAD_ROLE', value)
end

-- (A.usePlan) a member that is not out, by name: the party role the Gambits editor keeps for it goes back to "by job"
-- (0) unless the plan in use names it. Found as alliance_form.lua finds it (a recruit, a New squadmate or a bot)
local function clearStoredRole(controller, name)
    local c = A.records[controller:getID()]
    local form = A.form
    local jobs = squadJobs()
    if
        c == nil or
        jobs == nil or
        type(jobs.setRole) ~= 'function' or
        type(form) ~= 'table' or
        type(form.find) ~= 'function'
    then
        return
    end

    for role, names in pairs(c.plan.roles) do
        for _, listed in ipairs(A.PARTY_ROLES[role] and names or {}) do
            if listed == name then
                return
            end
        end
    end

    -- (fix 4) only a role the plan set, and only while it is still the one the plan set
    local set = c.roleSet and c.roleSet[name] or nil
    if set == nil then
        return
    end

    local ok, who = pcall(form.find, controller, name)
    if not ok or who == nil then
        return
    end

    local settingsId = who.mate and who.mate.id or nil
    local member = xi.v2 and xi.v2.member
    if who.id ~= nil and member ~= nil and type(member.settingsId) == 'function' then
        settingsId = member.settingsId(who.id, controller)
    elseif who.id ~= nil then
        settingsId = who.id
    end

    if settingsId == nil then
        return
    end

    c.roleSet[name] = nil
    local stored = controller:getCharVar(jobs.roleVar(settingsId))
    if stored == set.value and stored ~= set.before then
        pcall(jobs.setRole, controller, { id = settingsId, bot = who.kind == 'bot' }, set.before)
    end
end

-- the record of the formed alliance this character stands in: its own, that of a player of its party or alliance, or the
-- one a character there is registered in (the player who formed it is changing areas). nil: no formed alliance
function hostOf(entity)
    if next(A.records) == nil then
        return nil
    end

    local own = A.records[entity:getID()]
    if own ~= nil and own.formed then
        return own
    end

    local group = entity:getAlliance() or {}
    for _, other in pairs(group) do
        local c = A.records[other:getID()]
        if c ~= nil and c.formed then
            return c
        end
    end

    for _, other in pairs(group) do
        local id = other:getID()
        local c = A.records[A.index[id] or 0]
        if
            c ~= nil and
            c.formed and
            c.members[id] ~= nil and
            keeperOf(id, other) == c.id
        then
            return c
        end
    end

    return nil
end

-- the number of a character's party in the formed alliance it stands in, the same for every player and member there:
-- 1 the party of the player who formed it, 2 and 3 as that player lined them up, and for a party of its own (a second
-- player's) the number those leave free. nil: it stands in no formed alliance
local function numberOf(entity)
    local h = hostOf(entity)
    if h == nil then
        return nil
    end

    local id = entity:getID()
    local registered = h.members[id]
    if id == h.id then
        return 1
    elseif registered ~= nil and keeperOf(id, entity) == h.id then
        return registered.party
    end

    -- not lined up itself: the number of the party it stands in (the host's own, or one of a member that is lined up)
    for _, other in pairs(entity:getParty() or {}) do
        local otherId = other:getID()
        local listed = h.members[otherId]
        if otherId == h.id then
            return 1
        elseif listed ~= nil and keeperOf(otherId, other) == h.id then
            return listed.party
        end
    end

    local leader = entity:getPartyLeader()
    local used = {}
    for n = 2, 3 do
        used[n] = h.leaders[n] ~= nil
        if leader and h.leaders[n] == leader:getID() then
            return n
        end
    end

    -- a party of its own in that alliance: the number the host's parties leave free
    for _, other in pairs(entity:getAlliance() or {}) do
        local listed = h.members[other:getID()]
        if listed ~= nil then
            used[listed.party] = true
        end
    end

    return used[2] and 3 or 2
end

-----------------------------------
-- (2026-12-16) the sleep safety (ALLY_SLEEP), with plans or without and with no record: 1 for every AI member of a group that
-- has a sleeper, 0 for a group with none; the monster "keep asleep <t>" names wins for the members it reached. A light sweep
-- (A.sweepSleep, every A.SLEEP_EVERY seconds for each player online) writes it where it must change; refresh takes it from the
-- same functions (sleepValue). A sleeper: a member whose current rules hold a sleep row; one whose rules are not known here
-- (a Classic squadmate: its rules are not built through gambits_member.lua) counts by what it can cast now: when in doubt, the
-- safety (it only guards). Whether a member is a sleeper is kept until its rules (A.readRolesAgain), job or level change.
-----------------------------------
A.SLEEP_EVERY = 3
A.sleepKept   = A.sleepKept or {}   -- [player id] = { at = the time of its next sweep, ids = { [member id] = true }: written by it }
A.sleepBy     = A.sleepBy or {}     -- [member id] = the player whose sweep wrote it last
A.sleeperKept = A.sleeperKept or {} -- [member id] = { key = its jobs and levels, able = whether it is a sleeper }

-- is this member a sleeper (A.ableTo, kept)?
local function isSleeper(member)
    local id = member:getID()
    local key = string.format('%d:%d:%d:%d', member:getMainJob(), member:getMainLvl(), member:getSubJob(), member:getSubLvl())
    local kept = A.sleeperKept[id]
    if kept == nil or kept.key ~= key then
        kept = { key = key, able = A.ableTo(member, 'sleepers') == true }
        A.sleeperKept[id] = kept
    end

    return kept.able
end

-- the AI members of a player's group, as the engine's group has them: the bodies and bot players of its party and alliance,
-- and the squadmates of its party (Classic ones too). -> list
local function aiGroup(player)
    local pid = player:getID()
    local seen, out = {}, {}
    for _, list in ipairs({ player:getAlliance() or {}, player:getPartyWithTrusts() or {} }) do
        for _, member in pairs(list) do
            local id = member:getID()
            local kind = member:getObjType()
            if id ~= pid and not seen[id] and (kind == xi.objType.TRUST or (kind == xi.objType.PC and BotIsBot(id))) then
                seen[id] = true
                out[#out + 1] = member
            end
        end
    end

    return out
end

-- the group's sleep safety: 1 when one of its AI members is a sleeper, else 0
function A.sleepSafety(player)
    for _, member in ipairs(aiGroup(player)) do
        if isSleeper(member) then
            return 1
        end
    end

    return 0
end

-- the one place that decides a member's ALLY_SLEEP: the monster its "keep asleep <t>" names, else the group's safety
local function sleepValue(member, safety)
    local c = recordOf(member)
    local calls = c ~= nil and c.calls[member:getID()] or nil
    local keep = calls ~= nil and calls.keepasleep or nil
    return type(keep) == 'number' and keep or safety
end

-- members a player's sweep wrote that are not in `now` any more: 0 on each that still exists (unless another player's sweep
-- has written it since)
local function letGoSleep(pid, was, now)
    for id in pairs(was) do
        if not now[id] and A.sleepBy[id] == pid then
            A.sleepBy[id] = nil
            A.sleeperKept[id] = nil
            local member = GetPlayerByID(id)
            if member ~= nil then
                member:setLocalVar('ALLY_SLEEP', 0)
            end
        end
    end
end

-- one player's sweep, when it is due: the group's safety worked out once, ALLY_SLEEP written on a member of its own only when
-- the value must change, the members that left written 0. A player with no AI members keeps nothing
function A.sweepSleep(player, now)
    local pid = player:getID()
    local kept = A.sleepKept[pid]
    if kept ~= nil and now < kept.at then
        return
    end

    local group = aiGroup(player)
    if kept == nil and #group == 0 then
        return
    end

    local safety = 0
    for _, member in ipairs(group) do
        if safety == 0 and isSleeper(member) then
            safety = 1
        end
    end

    local ids = {}
    for _, member in ipairs(group) do
        local id = member:getID()
        local owner = member:getObjType() == xi.objType.TRUST and member:getMaster() or A.controllerOf(member)
        if owner ~= nil and owner:getID() == pid then
            ids[id] = true
            A.sleepBy[id] = pid
            local value = sleepValue(member, safety)
            if member:getLocalVar('ALLY_SLEEP') ~= value then
                member:setLocalVar('ALLY_SLEEP', value)
            end
        end
    end

    letGoSleep(pid, kept ~= nil and kept.ids or {}, ids)
    if next(ids) == nil then
        A.sleepKept[pid] = nil
        return
    end

    A.sleepKept[pid] = { at = now + A.SLEEP_EVERY, ids = ids }
end

-- (2026-12-17, the owner) an attack order lifts the holds of the members it reaches, whatever made them (an order, a tactic, the
-- Defaults; melee and magic, not the two-hours), for that monster and for as long as the order stands; then they hold again by
-- themselves. st.lift is the monster (bots.lua partyOrder, xi.bots.newSquadAttack), a "hold" said after the attack ends it
-- (alliance_calls.lua CALL.hold). -> the id of the monster a hold of this member is lifted for now, 0 for none
function A.liftOf(member)
    local st = type(xi.bots) == 'table' and type(xi.bots.state) == 'function' and xi.bots.state(member:getID()) or nil
    if type(st) ~= 'table' or st.lift == nil or A.call(member, 'hold') == nil then
        return 0
    end

    if st.order == st.lift then
        return st.lift
    end

    -- (a !squad attack without plans: the members of the other parties carry no order of their own)
    local owner = A.controllerOf(member)
    local targid = owner ~= nil and owner:getLocalVar('SQUAD_ATTACK_TARGET') or 0
    local ordered = targid ~= 0 and xi.bots.mobByTargid(owner, targid) or nil
    if ordered ~= nil and ordered:getID() == st.lift then
        return st.lift
    end

    st.lift = nil
    return 0
end

-- writes what the engine reads (interface section 4) on these members (nil: every member out)
local function refresh(controller, members)
    local c = A.records[controller:getID()]
    if c == nil then
        return
    end

    local all = A.all(controller)
    local place = {}
    for role, var in pairs(A.TURN_VARS) do
        place[var] = {}
        for i, member in ipairs(turns(c, role) and roleFrom(c, all, role) or {}) do
            place[var][member:getID()] = i
        end
    end

    local target = A.killTarget(controller)
    local kill = target and target:getID() or 0
    local safety = A.sleepSafety(controller)
    local swept = A.sleepKept[controller:getID()] or { at = 0, ids = {} }
    A.sleepKept[controller:getID()] = swept
    -- (a member that is another player's is left alone, whoever handed it in)
    local mine = {}
    for _, member in ipairs(members or all) do
        if recordOf(member) == c then
            mine[#mine + 1] = member
        end
    end

    for _, member in ipairs(mine) do
        local id = member:getID()
        local calls = c.calls[id] or {}
        local hold = type(calls.hold) == 'table' and calls.hold or { melee = calls.hold, magic = calls.hold }
        local gates = (hold.melee and A.GATE.MELEE or 0) + (hold.magic and A.GATE.MAGIC or 0) +
            (calls.hold2hr and A.GATE.TWO_HOUR or 0) + (type(calls.kite) == 'table' and calls.kite.taken and A.GATE.KITE or 0)
        -- (2026-12-16) the sleep safety of the group, or the monster "keep asleep <t>" names (it wins): sleepValue
        local asleep = sleepValue(member, safety)
        swept.ids[id], A.sleepBy[id] = true, controller:getID()
        local host = hostOf(member)
        c.wrote[id] = host and host.id or 0 -- (the formed alliance it was written in: A.tick lets go of it when it leaves that one)
        member:setLocalVar('ALLY_PARTY', numberOf(member) or 0)
        member:setLocalVar('ALLY_GATES', gates)
        member:setLocalVar('ALLY_LIFT', A.liftOf(member))
        member:setLocalVar('ALLY_SUPPORT', tonumber(calls.support) or 0)
        member:setLocalVar('ALLY_MB', tonumber(calls.mb) or 0)
        member:setLocalVar('ALLY_SLEEP', asleep)
        member:setLocalVar('ALLY_KILL', kill)
        member:setLocalVar('ALLIANCE_SEEN', 1)
        for var, at in pairs(place) do
            member:setLocalVar(var, at[id] or 0)
        end

        -- (the built-in tactics follow the state just written: the Rule Set loader turns the names into the member's bits)
        if type(A.tacticWriter) == 'function' then
            local ok, err = pcall(A.tacticWriter, member)
            if not ok then
                print(string.format('[alliance] tactics of %s: %s', member:getName(), tostring(err)))
            end
        end
    end
end

-- (2026-12-16) for the other files: what the engine reads written again on every member (A.readRolesAgain)
A.refresh = refresh

-- (co-op) another player's member this record numbered: its party number and its built-in tactics as they read now (the
-- tactic "alliance" follows the number: a visitor with no record of her own gets her stock cross-party rows through it).
-- force: write them even when the number did not change (a guest seen for the first time)
local function writeGuest(member, force)
    local n = numberOf(member) or 0
    if member:getLocalVar('ALLY_PARTY') == n and not force then
        return n
    end

    member:setLocalVar('ALLY_PARTY', n)
    if type(A.tacticWriter) == 'function' then
        local ok, err = pcall(A.tacticWriter, member)
        if not ok then
            print(string.format('[alliance] tactics of %s: %s', member:getName(), tostring(err)))
        end
    end

    return n
end

-- the guests of a record (c.guests) that are no longer in its alliance, or all of them (all): numbered again as they
-- stand now ("no alliance" when they stand in none) and let go. Also for a record whose player is away (A.tick)
local function releaseGuests(c, all)
    for id in pairs(c.guests) do
        local guest = GetPlayerByID(id)
        local n = guest ~= nil and numberOf(guest) or nil
        if all or guest == nil or n == nil or hostOf(guest) ~= c then
            c.guests[id] = nil
            if guest ~= nil then
                writeGuest(guest, false)
            end
        end
    end
end

-- (fix 4) a record whose player is away: a member it wrote on in a formed alliance that is in that alliance no more (it went
-- its own way while its player was away) reads zeros, unless another record has written on it since
local function releaseWritten(c)
    for id, at in pairs(c.wrote) do
        local member = GetPlayerByID(id)
        local host = member and hostOf(member) or nil
        if member == nil then
            c.wrote[id] = nil
        elseif at ~= 0 and (host and host.id or 0) ~= at then
            c.wrote[id] = nil
            local holder = recordOf(member)
            if holder == nil or holder == c or not holder.wrote[id] then
                zero(member)
            end
        end
    end
end

-- do these members cover everyone the controller has out? (a call for all is also the default for who comes out later)
local function covers(controller, members)
    local given = {}
    for _, member in ipairs(members) do
        given[member:getID()] = true
    end

    for _, member in ipairs(A.all(controller)) do
        if not given[member:getID()] then
            return false
        end
    end

    return true
end

-- a copy of a list or a set, so a caller cannot change the state by changing what it was given
local function copy(list)
    local out = {}
    for key, value in pairs(list or {}) do
        out[key] = value
    end

    return out
end

-----------------------------------
-- 3.1 controller and membership
-----------------------------------
function A.record(controller)
    return controller and A.records[controller:getID()] or nil
end

function A.ensure(controller)
    local id = controller:getID()
    local c = A.records[id]
    if c == nil then
        c =
        {
            id      = id,
            formed  = false,
            leaders = {},                          -- [2], [3] = member id: the hidden AI party leaders (alliance_form.lua)
            members = {},                          -- [member id] = { party = n, name = 'koten', seq = n, joined = bool }
            calls   = {},                          -- [member id] = { [key] = value }
            -- party: [n] = { [name] = true }: on for a whole party, also for who joins it later (2026-12-15)
            tactics = { default = {}, party = {}, member = {} }, -- member: [member id] = { [name] = true | false }
            kill    = {},                          -- monster ids, in order
            party   = {},                          -- [n] = { engage, defend, follow } (alliance_calls.lua)
            plan    = fillPlan({}),
            dirty   = false,
            seq     = 0,                           -- registrations so far (the order of members no line-up lists)
            away    = {},                          -- [member id] = the second it was first seen outside the alliance
            wrote   = {},                          -- [member id] = true: its local vars were written from this record
            guests  = {},                          -- [bot id] = true: another player's member this record numbered (ALLY_PARTY)
        }
        A.records[id] = c
        -- (2026-12-15) a first plan, as a new plan: with the example tactic (alliance_plans.lua plans.addExample)
        local plans = rawget(A, 'plans')
        if type(plans) == 'table' and type(plans.addExample) == 'function' then
            local ok, err = pcall(plans.addExample, controller, c.plan)
            if not ok then
                print(string.format('[alliance] the example tactic: %s', tostring(err)))
            end
        end
    end

    return c
end

-- the player whose calls, settings and Rule Sets an AI member follows (design 4.5), nil when there is none here.
-- A member that belongs to a player (keeperOf) follows that player or nobody: while its owner or the controller it is
-- registered to is away (a change of area, a log in) it waits, as a bot waits for a leader that is changing areas
-- (bots.lua WAIT_FOR_LEADER); no other player becomes its controller.
function A.controllerOf(member)
    if member == nil then
        return nil
    end

    local id = member:getID()
    local keptBy, owned = keeperOf(id, member)
    if owned then
        return GetPlayerByID(keptBy)
    end

    local now = GetSystemTime()
    local kept = A.cache[id]
    if kept and kept.at == now then
        return kept.id ~= 0 and GetPlayerByID(kept.id) or nil
    end

    local group = member:getAlliance() or {}
    local candidates = {}
    for _, other in pairs(group) do
        -- registered: that player, when it is here in the same party or alliance
        if other:getID() == keptBy then
            candidates[#candidates + 1] = other
        end
    end

    -- a bot that belongs to nobody, in order: the leader of its party, a player in its party, a player who leads a party
    -- of its alliance, any player there
    if keptBy == nil then
        candidates[#candidates + 1] = member:getPartyLeader()
        for _, other in pairs(member:getParty() or {}) do
            candidates[#candidates + 1] = other
        end

        for _, other in pairs(group) do
            local leader = other:getPartyLeader()
            if leader and leader:getID() == other:getID() then
                candidates[#candidates + 1] = other
            end
        end

        for _, other in pairs(group) do
            candidates[#candidates + 1] = other
        end
    end

    local found = nil
    for _, other in ipairs(candidates) do
        if
            found == nil and
            other:getID() ~= id and
            other:getObjType() == xi.objType.PC and
            not BotIsBot(other:getID())
        then
            found = other
        end
    end

    -- (co-op) a bot nobody lined up belongs to the player it followed last while that player is offline (a lost
    -- connection, a change of area): it waits for that player, as a lined-up member does, and what was set for it stays.
    -- It is another player's at once only in a party that player leads, and by the order above once its own player has
    -- been away for A.waitFor(member) seconds (or lets go of it: is online and no longer with it)
    local last = keptBy == nil and A.last[id] or nil
    local leader = found ~= nil and member:getPartyLeader() or nil
    if
        last ~= nil and
        found ~= nil and
        found:getID() ~= last.id and
        (leader == nil or leader:getID() ~= found:getID()) and
        GetPlayerByID(last.id) == nil and
        now - last.at < A.waitFor(member)
    then
        found = nil
    elseif keptBy == nil and found ~= nil then
        A.last[id] = { id = found:getID(), at = now }
    end

    A.cache[id] = { at = now, id = found and found:getID() or 0 }
    return found
end

function A.controls(controller, member)
    if controller == nil or member == nil then
        return false
    end

    local found = A.controllerOf(member)
    return found ~= nil and found:getID() == controller:getID()
end

-- (alliance_form.lua: add, form, the tell "join pt2") may this player take the bot into its alliance? nil when it may;
-- else whose it is: the name of the player it follows, or 'another player' for one that is away for a moment (its
-- members wait for it). member: the character or its id
function A.playsWith(controller, member)
    if controller == nil or member == nil then
        return nil
    end

    local id = type(member) == 'number' and member or member:getID()
    local body = GetPlayerByID(id)
    local other = body and A.controllerOf(body) or nil
    if other ~= nil then
        return other:getID() ~= controller:getID() and other:getName() or nil
    end

    local keptBy, owned = keeperOf(id, body)
    -- (a bot nobody lined up that waits for its player, offline for less than A.waitFor seconds: as A.controllerOf, so in a
    -- formed alliance up to A.AWAY_FREE, in a plain party A.GONE_AFTER)
    local last = keptBy == nil and A.last[id] or nil
    if
        last ~= nil and
        last.id ~= controller:getID() and
        GetPlayerByID(last.id) == nil and
        GetSystemTime() - last.at < A.waitFor(body)
    then
        return 'another player'
    end

    if
        keptBy == nil or
        keptBy == controller:getID() or
        (not owned and gone(keptBy))
    then
        return nil
    end

    return 'another player'
end

-- the controller put this member in the line-up or invited it; party 1 to 3.
-- -> false when the member is another player's (take): it stays that player's
function A.register(controller, member, party)
    if controller == nil or member == nil then
        return false
    end

    local c = A.ensure(controller)
    local id = member:getID()
    local n = math.max(1, math.min(3, math.floor(tonumber(party) or 1)))
    if not take(c, id, true) then
        return false
    end

    c.seq = c.seq + 1
    c.auto, c.autoAt = nil, nil
    c.members[id] = { party = n, name = member:getName():lower(), seq = c.members[id] and c.members[id].seq or c.seq, joined = false }
    A.cache[id] = nil
    syncRole(controller, c, member, false)
    refresh(controller, { member })
    A.fire('member', controller, { member }, 'registered')
    return true
end

-- (2026-12-17, alliance_plans.lua plans.characterRenamed) a character is called `new` now (lower case both): what this record keeps
-- by name. named: `old` in this record means this character
function A.renameMember(c, id, old, new, named)
    local registered = id ~= nil and c.members[id] or nil
    if registered ~= nil then
        registered.name = new
    end

    for _, map in ipairs({ named and c.roleSet or nil, named and c.roleClear or nil }) do
        if map[old] ~= nil then
            map[new], map[old] = map[old], nil
        end
    end
end

-- member: the character or its id
function A.unregister(member)
    if member == nil then
        return
    end

    local id = type(member) == 'number' and member or member:getID()
    local c = A.records[A.index[id] or 0]
    if c == nil then
        return
    end

    local gone = forget(c, id)
    local controller = GetPlayerByID(c.id)
    if controller then
        refresh(controller)
        A.fire('member', controller, { gone }, 'left')
    end
end

-- alliance_form.lua: the alliance (two or more parties) stands. A.end_ is its opposite
function A.setFormed(controller)
    if controller == nil then
        return
    end

    local c = A.ensure(controller)
    c.formed, c.auto, c.autoAt = true, nil, nil
    refresh(controller)
    A.fire('formed', controller, A.all(controller), nil)
end

-- how long a bot whose player went offline waits for that player (seconds): inside a formed alliance A.AWAY_FREE (the
-- game puts the player back into its party at the log in); in a plain party A.GONE_AFTER, after which another player of
-- its party may lead it, as before alliances (bots.lua waits as long before it goes its own way, xi.alliance.waitFor)
function A.waitFor(member)
    if member ~= nil and hostOf(member) ~= nil then
        return A.AWAY_FREE
    end

    return A.GONE_AFTER
end

-- (co-op) the name of the player who formed the alliance this player stands in, when that is another player; else nil
function A.hostName(player)
    local host = player and hostOf(player) or nil
    if host == nil or host.id == player:getID() then
        return nil
    end

    local formedBy = GetPlayerByID(host.id)
    return formedBy and formedBy:getName() or 'another player'
end

-- does this character stand in an alliance formed through this feature (its own, or one it joined)?
function A.inFormed(entity)
    return entity ~= nil and hostOf(entity) ~= nil
end

function A.formed(controller)
    local c = A.record(controller)
    return c ~= nil and c.formed
end

-- a member's party in the alliance, by the alliance's own numbers (numberOf: the same for the player who formed it and
-- for a second player, whose own party is 2 or 3). 1 when it is in no formed alliance
function A.partyOf(member)
    if member == nil then
        return 1
    end

    return numberOf(member) or 1
end

-- a player's own party, by the same numbers: 1 for the player who formed the alliance and for anyone in that party,
-- 2 or 3 for a second player who leads a party of its own there. 1 when the player is in no formed alliance
A.partyOfPlayer = A.partyOf

-- 'pt2', 'party2' or a party's name -> 2. The number is the alliance's (A.partyOf), for every player; a name is one
-- this player gave (its own plan)
function A.partyWord(controller, word)
    local key = tostring(word or ''):lower()
    local n = tonumber(key:match('^pt([123])$') or key:match('^party([123])$'))
    local c = A.record(controller)
    for party, name in pairs(c and c.plan.partyNames or {}) do
        if name == key then
            n = party
        end
    end

    return n
end

function A.partyName(controller, n)
    local c = A.record(controller)
    return c and c.plan.partyNames[n] or string.format('pt%d', n)
end

-- name nil or '': the party is pt<n> again. -> true, or false and why the name was refused
function A.setPartyName(controller, n, name)
    if controller == nil or n ~= math.floor(tonumber(n) or 0) or n < 1 or n > 3 then
        return false, 'a party is pt1, pt2 or pt3'
    end

    local plan = A.plan(controller)
    local key = tostring(name or ''):lower()
    if key ~= '' and plan.partyNames[n] ~= key then
        local taken = A.partyWord(controller, key)
        local problem = taken and string.format('%s is pt%d', key, taken) or A.nameProblem(controller, key, 'party')
        if problem then
            return false, problem
        end
    end

    plan.partyNames[n] = key ~= '' and key or nil
    A.touch(controller)
    return true
end

-- every member the controller has out (in its party or alliance, following it): party 1 first, then 2 and 3, each in
-- line-up order, then the order they were registered in
function A.all(controller)
    if controller == nil then
        return {}
    end

    local cid = controller:getID()
    local c = A.records[cid]
    local found = {}
    for _, member in pairs(controller:getAlliance() or {}) do
        local id = member:getID()
        if
            id ~= cid and
            member:getObjType() == xi.objType.PC and
            BotIsBot(id) and
            A.controls(controller, member)
        then
            local party = A.partyOf(member)
            local registered = c and c.members[id]
            local at = registered and 1000 + registered.seq or 100000
            for i, listed in ipairs(c and c.plan.lineup[party] or {}) do
                if listed == member:getName():lower() then
                    at = i
                end
            end

            found[#found + 1] = { member = member, party = party, at = at, id = id }
        end
    end

    table.sort(found, function(a, b)
        if a.party ~= b.party then
            return a.party < b.party
        elseif a.at ~= b.at then
            return a.at < b.at
        end

        return a.id < b.id
    end)

    local out = {}
    for i, entry in ipairs(found) do
        out[i] = entry.member
    end

    return out
end

-- who: nil (everyone), one selector, or a list of them; a selector's fields all have to fit. No duplicates, A.all's order
function A.members(controller, who)
    local all = A.all(controller)
    if who == nil then
        return all
    end

    if who[1] == nil and next(who) ~= nil then
        who = { who }
    end

    local keep = {}
    for _, selector in ipairs(who) do
        local inRole = nil
        if selector.role then
            inRole = {}
            for _, member in ipairs(A.role(controller, selector.role)) do
                inRole[member:getID()] = true
            end
        end

        for _, member in ipairs(all) do
            local id = member:getID()
            if
                selector.all or
                (next(selector) ~= nil and
                (selector.party == nil or A.partyOf(member) == selector.party) and
                (selector.job == nil or member:getMainJob() == selector.job) and
                (inRole == nil or inRole[id]) and
                (selector.name == nil or member:getName():lower() == tostring(selector.name):lower()))
            then
                keep[id] = true
            end
        end
    end

    local out = {}
    for _, member in ipairs(all) do
        if keep[member:getID()] then
            out[#out + 1] = member
        end
    end

    return out
end

-- the alliance ended: calls, tactics, kill order, leaders and registrations go; the plan (roles, names, marks) stays
function A.end_(controller)
    local c = A.record(controller)
    if c == nil then
        return
    end

    local members = A.all(controller)
    local held = {}
    for _, list in ipairs({ c.members, c.calls, c.tactics.member }) do
        for id in pairs(list) do
            held[id] = true
        end
    end

    for id in pairs(held) do
        forget(c, id)
    end

    for _, member in ipairs(members) do
        zero(member)
    end

    -- (2026-12-14, item 30) the plan's Rule Sets were in force for this alliance: at its end the members go back to their
    -- own choice (squad_rulesets.lua R.choice); the plan keeps the sets for its next load
    local setsEnded = c.formed and c.plan.rsOn
    if setsEnded then
        c.plan.rsOn = nil
    end

    c.formed, c.leaders, c.kill, c.party, c.sig = false, {}, {}, {}, nil
    c.auto, c.autoAt, c.tankLead = nil, nil, nil
    c.tactics = { default = {}, party = {}, member = {} }
    A.cache = {}
    refresh(controller)
    -- (a second player's members carried this alliance's party numbers and its built-in tactic: A.tickRecord)
    releaseGuests(c, true)
    c.guests = {}
    A.fire('calls', controller, members, { ended = true })
    A.fire('tactics', controller, members, { ended = true })
    if setsEnded then
        A.fire('plan', controller, nil, nil) -- (the plan in use is written without them)
    end

    A.fire('kill', controller, nil, { order = {} })
    A.fire('ended', controller, members, nil)
end

-----------------------------------
-- 3.2 roles
-----------------------------------
-- names in turn order (a member's name, or the member). 'tanks' and the other party roles also set each named member's
-- Gambits party role; a member taken out of a party role goes back to "by job". -> false for a word that is no role
function A.setRole(controller, role, names)
    if controller == nil or A.ROLE_ONE[role] == nil then
        return false
    end

    local plan = A.plan(controller)
    local c = A.records[controller:getID()]
    local list = {}
    local named = {}
    local touched = {}
    for _, name in ipairs(names or {}) do
        local key = (type(name) == 'string' and name or name:getName()):lower()
        if key ~= '' and not named[key] then
            named[key] = true
            touched[key] = true
            list[#list + 1] = key
        end
    end

    for _, name in ipairs(plan.roles[role] or {}) do
        touched[name] = true
    end

    plan.roles[role] = #list > 0 and list or nil
    c.auto, c.autoAt = nil, nil -- (the healers raise first: the raisers nobody named follow them)
    if role == 'tanks' then
        c.tankLead = nil -- (a named list, or back to by job: the turn a swap made is over)
    end

    for _, other in ipairs(A.ONE_OF) do
        if
            other ~= role and
            A.PARTY_ROLES[role] ~= nil and
            role ~= 'healers' and
            plan.roles[other]
        then
            local rest = {}
            for _, name in ipairs(plan.roles[other]) do
                if not named[name] then
                    rest[#rest + 1] = name
                end
            end

            plan.roles[other] = #rest > 0 and rest or nil
        end
    end

    for _, member in ipairs(A.all(controller)) do
        if A.PARTY_ROLES[role] ~= nil and touched[member:getName():lower()] then
            syncRole(controller, c, member, true)
        end
    end

    refresh(controller)
    A.touch(controller)
    A.fire('roles', controller, nil, role)
    return true
end

function A.clearRole(controller, role)
    return A.setRole(controller, role, {})
end

-- as stored: it may name members that are not out
function A.roleNames(controller, role)
    local c = A.record(controller)
    return copy(c and c.plan.roles[role])
end

-- the lists the player set, by role
function A.roles(controller)
    local c = A.record(controller)
    local out = {}
    for role, names in pairs(c and c.plan.roles or {}) do
        out[role] = copy(names)
    end

    return out
end

-- the members of a role that are out now, in turn order
function A.role(controller, role)
    if controller == nil then
        return {}
    end

    return roleFrom(A.records[controller:getID()], A.all(controller), role)
end

-- (alliance_form.lua, the line-up it builds by job) the roles a formed alliance of these members would have: the lists
-- the player set, else read from jobs and spells, in turn order. members: characters, or stand-ins for members that are
-- not out (getID, getName, getMainJob, getMainLvl, getSubJob, getSubLvl, hasSpell, getLocalVar), party 1 first.
-- -> { tanks = { member, ... }, healers = , sleepers = , stunners = , raisers = }
function A.rolesOf(controller, members)
    local c = A.record(controller)
    local as = { plan = c and c.plan or fillPlan({}), formed = true }
    local out = {}
    for _, role in ipairs({ 'tanks', 'healers', 'sleepers', 'stunners', 'raisers' }) do
        out[role] = roleFrom(as, members, role)
    end

    return out
end

-- -> true and its place in the turn order (1 = first); true alone for a role it has by its job, its spells or the
-- editor while no turn order is kept for that role (a party role; a raid role outside a formed alliance)
function A.hasRole(member, role)
    if member == nil then
        return false
    end

    local controller = A.controllerOf(member)
    local c = A.record(controller)
    local named = c ~= nil and c.plan.roles[role] ~= nil
    if not named and A.AUTO[role] == nil then
        return derived(member, role)
    end

    for i, other in ipairs(A.role(controller, role)) do
        if other:getID() == member:getID() then
            return true, (named or inAlliance(c)) and i or nil
        end
    end

    return false
end

-- the first tank that is out and alive
function A.mainTank(controller)
    -- as the engine's MainTankPlace: a tank that is dead, weakened after a Raise, or in another area is not the main tank
    for _, member in ipairs(A.role(controller, 'tanks')) do
        if
            member:isAlive() and
            member:getZoneID() == controller:getZoneID() and
            not member:hasStatusEffect(xi.effect.WEAKNESS)
        then
            return member
        end
    end

    return nil
end

-- the next tank alive (or the named member) becomes the first of the tanks; the main tank until now goes to the end of
-- the list. -> the new main tank, or nil and why
-- (2026-12-17) with plans the new tank walks to the old one first and takes the hate from there, so the monster hardly turns
-- (alliance_stand.lua S.startSwap; A.tickRecord ends it). Until then nothing changes: -> the new tank and 'coming'. now: it is there
function A.swap(controller, name, now)
    if controller == nil then
        return nil, 'no tanks'
    end

    local tanks = A.role(controller, 'tanks')
    local current = A.mainTank(controller)
    -- (2026-12-17) the player holds it himself: the swap takes it from him, so the first of the order may take it
    local stand = rawget(A, 'stand')
    stand = type(stand) == 'table' and type(stand.startSwap) == 'function' and stand or nil
    local byPlayer = not now and stand ~= nil and xi.squad.plansOn(controller) and stand.byPlayer(controller)
    if byPlayer then
        current = nil
    end

    local key = name and (type(name) == 'string' and name or name:getName()):lower() or nil
    local new = nil
    local at = 0
    for i, member in ipairs(tanks) do
        if current and member:getID() == current:getID() then
            at = i
        end
    end

    for _, member in ipairs(key and A.all(controller) or {}) do
        if member:getName():lower() == key then
            new = member
        end
    end

    for step = 1, key and 0 or #tanks - 1 do
        local member = tanks[(at + step - 1) % #tanks + 1]
        -- (a tank weakened after a Raise or in another area is passed over, as A.mainTank does: it would answer "tanking now"
        -- and leave the monster to the next tank)
        if
            new == nil and
            member:isAlive() and
            member:getZoneID() == controller:getZoneID() and
            not member:hasStatusEffect(xi.effect.WEAKNESS)
        then
            new = member
        end
    end

    if new == nil then
        return nil, key and string.format('%s is not here', A.shownName(controller, key)) or 'no other tank'
    elseif current and new:getID() == current:getID() then
        return new
    end

    -- (2026-12-16, item 8) a member named that cannot take the monster now is refused, and nothing changes
    if key ~= nil and not new:isAlive() then
        return nil, string.format('%s is knocked out: it cannot take the monster now', new:getName())
    elseif key ~= nil and new:hasStatusEffect(xi.effect.WEAKNESS) then
        return nil, string.format('%s is weak after a Raise: it cannot take the monster now', new:getName())
    elseif key ~= nil and new:getZoneID() ~= controller:getZoneID() then
        return nil, string.format('%s is not in this area', new:getName())
    end

    if not now and stand ~= nil and stand.startSwap(controller, byPlayer and controller or current, new) then
        return new, 'coming'
    elseif stand ~= nil then
        stand.handOver(controller, new)
    end

    if byPlayer then
        current = A.mainTank(controller)
        if current ~= nil and new:getID() == current:getID() then
            return new
        end
    end

    -- (2026-12-14) no list named and the new main tank is a tank by its job or its Gambits party role: the order read
    -- from the jobs turns (roleFrom, c.tankLead), and stays live. A list is written only by "!squad role tanks", or when
    -- the player names a member that is no tank by its job ("Koten tank" for an unticked Ninja)
    local c = A.ensure(controller)
    local inTanks = false
    for _, member in ipairs(tanks) do
        inTanks = inTanks or member:getID() == new:getID()
    end

    if c.plan.roles.tanks == nil and inTanks then
        c.tankLead = new:getID()
        refresh(controller)
        A.fire('roles', controller, nil, 'tanks')
        return new
    end

    -- the list as it is kept (members that are away keep their place); a list nobody set starts from the tanks out now
    local names = copy(c.plan.roles.tanks)
    local known = c.plan.roles.tanks ~= nil
    if not known then
        for i, member in ipairs(tanks) do
            names[i] = member:getName():lower()
        end
    end

    -- (2026-12-16, item 8) the turn order goes on from the new main tank, as a ring: a tank of the list named starts it (a
    -- plain swap later goes to the one after it); a member that was no tank goes in front, and the ring goes on after the
    -- tank it took over from
    local first = new:getName():lower()
    local last = current and current:getName():lower() or nil
    local from, after = nil, nil
    for i, listed in ipairs(names) do
        from = listed == first and i or from
        after = listed == last and i or after
    end

    local listedBefore = from ~= nil
    local order = { first }
    if from == nil then
        from = (after or 0) + 1
    end

    for step = 0, #names - 1 do
        local listed = names[(from + step - 1) % #names + 1]
        if listed ~= first then
            order[#order + 1] = listed
        end
    end

    -- turning the order is a call, not a change to the plan: only a list that was not set before, or a member newly made
    -- a tank, marks the plan changed
    local dirty = c.dirty
    A.setRole(controller, 'tanks', order)
    c.dirty = dirty or not known or not listedBefore
    return new
end

-----------------------------------
-- 3.3 standing calls
-----------------------------------
-- value nil ends the call. One 'calls' event: detail { key = key, value = value }
function A.setCall(controller, members, key, value)
    if controller == nil or key == nil then
        return
    end

    -- (a member that is another player's keeps what that player set: the call is not for it)
    local c = A.ensure(controller)
    local mine = {}
    for _, member in ipairs(members or {}) do
        local id = member:getID()
        if take(c, id) then
            mine[#mine + 1] = member
            c.calls[id] = c.calls[id] or {}
            c.calls[id][key] = value
            if next(c.calls[id]) == nil then
                c.calls[id] = nil
            end
        end
    end

    -- (2026-12-15) a kite moves the kill target (A.killTarget passes over a kited monster): everyone's ALLY_KILL is written
    refresh(controller, key ~= 'kite' and mine or nil)
    A.fire('calls', controller, mine, { key = key, value = value })
end

function A.clearCall(controller, members, key)
    A.setCall(controller, members, key, nil)
end

function A.call(member, key)
    if member == nil then
        return nil
    end

    local c = recordOf(member)
    local calls = c and c.calls[member:getID()]
    return calls and calls[key] or nil
end

function A.callsOf(member)
    if member == nil then
        return {}
    end

    local c = recordOf(member)
    return copy(c and c.calls[member:getID()])
end

-- ends the calls of these members whose key is in `keys` (nil: every call; a function: those for which keys(key, value)
-- is true, decided per member and value). One 'calls' event per key that some member had, with those members and detail
-- { key = key }
function A.endCalls(controller, members, keys)
    local c = A.record(controller)
    if c == nil then
        return
    end

    local had = {}
    for _, member in ipairs(members or {}) do
        local id = member:getID()
        for key, value in pairs(c.calls[id] or {}) do
            local ends = keys == nil
            if type(keys) == 'function' then
                ends = keys(key, value)
            elseif keys ~= nil then
                ends = keys[key] ~= nil and keys[key] ~= false
            end

            if ends then
                had[key] = had[key] or {}
                had[key][#had[key] + 1] = member
                c.calls[id][key] = nil
            end
        end

        if c.calls[id] and next(c.calls[id]) == nil then
            c.calls[id] = nil
        end
    end

    refresh(controller, had.kite == nil and (members or {}) or nil)
    for key, list in pairs(had) do
        A.fire('calls', controller, list, { key = key })
    end
end

-- (2026-12-15, play test: the tanks kept their Provoke on a kited monster) the id of this controller's member that kites this
-- monster, or nil. The other members leave it alone (alliance_marks.lua M.leaveAlone), the kill order passes over it
function A.kitedBy(controller, mobId)
    local c = A.record(controller)
    for id, calls in pairs(c and c.calls or {}) do
        if type(calls.kite) == 'table' and calls.kite.mob == mobId then
            return id
        end
    end

    return nil
end

-- (2026-12-14, the owner: "When farming trash like in dynamis, assisting seems to make sense. But for carefully
-- orchestrated alliance fights, it may be desirable to have more specific control.") Assist: whether a member joins fights by
-- itself (yours, or one in reach of its place) or waits for an order. A switch: the call "assist off" / "assist on" for the
-- members it reaches (the standing call 'assist', 'off' or 'on'; a bare "reset" keeps it, "reset all" ends it), else on.
-- The plan's Defaults say it in their second row, "assist on" or "assist off": (code review 2026-12-15) made as a call when
-- they are applied, as every row is (alliance_calls.lua C.restore), not read here live. Also in one party (its party is
-- pt1). It only decides whether the member starts a fight: what it does in one is its Gambits (bots.lua xi.bots.assists).
-- -> true or false
function A.assists(member)
    local own = A.call(member, 'assist')
    return own == nil or own == 'on'
end

-- the Assist of a party as the menu and "!squad plan save" read it: 1 when every member out in it assists, 0 when none
-- does, 'm' when they differ, nil with nobody out
function A.partyAssist(controller, party)
    local on, off = 0, 0
    for _, member in ipairs(A.members(controller, { { party = party } }) or {}) do
        if A.assists(member) then
            on = on + 1
        else
            off = off + 1
        end
    end

    if on + off == 0 then
        return nil
    elseif off == 0 then
        return 1
    elseif on == 0 then
        return 0
    end

    return 'm'
end

-- (2026-12-14, the owner) the player logged in: the position calls of the last session end ("to", "layout", "away" ...,
-- a kite), for every member it had, out or not. Quietly: no answer, and nothing is said in the menu but that they follow
function A.endPlaces(controller)
    local c = A.record(controller)
    if c == nil then
        return
    end

    for id, calls in pairs(c.calls) do
        for key in pairs(calls) do
            if A.POSITION[key] or key == 'kite' then
                calls[key] = nil
            end
        end

        if next(calls) == nil then
            c.calls[id] = nil
        end
    end

    refresh(controller)
end

-- "follow": ends what keeps them somewhere: a mark, a layout, bringing a monster, stacking on one of them. (2026-12-17, "plain
-- meaning") Not how they stand in a fight (away, side, front, spread): that is no place, and a "stand back" of the Defaults or
-- of a tactic was gone, unseen, until "reset all"
A.FOLLOW_ENDS = { to = true, layout = true, bring = true, stack = true }
function A.follow(controller, members)
    A.endCalls(controller, members, A.FOLLOW_ENDS)
end

-- "reset" in its three forms (fix 6; see the start of the function). Roles always stay. The 'reset' event
-- carries the detail 'actions' for every form but "reset all" (nobody was told to follow)
function A.reset(controller, members, actions)
    if controller == nil then
        return
    end

    -- (fix 6) actions: true or 'calls' = bare "reset": every call shown as a chip ends (holds, support, burst element, a
    -- "keep asleep <t>", attack orders, for everyone the kill order) and nobody moves; standing switches stay (tactics,
    -- roles). 'tactics' = "reset tactics": the tactics end, nothing else. nil = "reset
    -- all": every call, positions included, the switches back to their defaults, everyone follows
    local mode = (actions == true and 'calls') or actions or 'all'
    -- (its own members only: one that is another player's keeps its calls, its tactics and what it is doing)
    local c = A.ensure(controller)
    local mine = {}
    for _, member in ipairs(members or A.all(controller)) do
        if recordOf(member) == c then
            mine[#mine + 1] = member
        end
    end

    members = mine
    local everyone = covers(controller, members)
    if mode == 'all' then
        A.endCalls(controller, members, nil)
    elseif mode == 'calls' and #members > 0 then
        A.endCalls(controller, members, function(key)
            -- (a position stays, and the switch Assist, 2026-12-14)
            local stays = A.POSITION[key] or key == 'kite' or key == 'assist'
            return not stays
        end)
    end

    -- (2026-12-15) a whole party reset: its own tactics go, so a member that joins it later has none either
    c.tactics.party = c.tactics.party or {}
    if not everyone and mode ~= 'calls' then
        local reached = {}
        for _, member in ipairs(members) do
            reached[member:getID()] = true
        end

        for party in pairs(c.tactics.party) do
            local whole = true
            for _, member in ipairs(A.all(controller)) do
                whole = whole and (A.partyOf(member) ~= party or reached[member:getID()] == true)
            end

            if whole then
                c.tactics.party[party] = nil
            end
        end
    end

    for _, member in ipairs(members) do
        local id = member:getID()
        if mode ~= 'calls' then
            c.tactics.member[id] = nil
            local inherited = copy(c.tactics.default)
            for name, on in pairs(c.tactics.party[A.partyOf(member)] or {}) do
                inherited[name] = on or nil
            end

            if not everyone and next(inherited) ~= nil and take(c, id) then
                c.tactics.member[id] = {}
                for name in pairs(inherited) do
                    c.tactics.member[id][name] = false
                end
            end
        end

        -- (an "attack <t>" from party chat, bots.lua xi.bots.memberOrder: a chip, so bare "reset" ends it too; only "reset
        -- all" also calls them back)
        local state = (mode ~= 'tactics' and xi.bots and type(xi.bots.state) == 'function') and xi.bots.state(id) or nil
        if state then
            state.order, state.stopped = nil, nil
            member:setLocalVar('SQUAD_ORDER_TARGET', 0)
            if mode == 'all' then
                state.mode = 'follow'
            end
        end
    end

    if everyone and mode ~= 'calls' then
        c.tactics = { default = {}, party = {}, member = {} }
    end

    if everyone and mode ~= 'tactics' then
        A.clearKill(controller)
    end

    -- (fix 8, regression 2 finding 8) "reset all" is the starting state: the main tank a "tank swap" chose while no list is
    -- named (c.tankLead, a call kept nowhere else) goes back to the order read from jobs. A list the player named is a
    -- role, and roles stay, as "reset all" leaves "!squad role" alone
    if mode == 'all' and everyone and c.tankLead ~= nil then
        c.tankLead = nil
        refresh(controller)
        A.fire('roles', controller, nil, 'tanks')
    end

    A.fire('tactics', controller, members, { reset = true })
    A.fire('reset', controller, members, mode ~= 'all' and 'actions' or nil)
end

-----------------------------------
-- 3.4 tactics
-----------------------------------
-- The last call wins. For everyone the controller has out it is also the default for members that come out later.
-- parties (2026-12-15): the call named whole parties ("pt2 tactic x"): it is also for a member that joins them later
function A.setTactic(controller, members, name, on, parties)
    if controller == nil or name == nil then
        return
    end

    local key = tostring(name):lower()
    if A.BUILTIN_TACTICS[key] or key == 'sleepadds' then
        return -- (built in: the state sets it, A.builtinTactics; (2026-12-16) sleepadds: a retired word, no tactic)
    end

    local c = A.ensure(controller)
    c.tactics.party = c.tactics.party or {}
    local flag = on and true or false
    members = members or A.all(controller)
    local everyone = covers(controller, members)
    if everyone then
        c.tactics.default[key] = on and true or nil
    end

    -- (a whole party: its own layer, between everyone's and a member's)
    for party, set in pairs(c.tactics.party) do
        if everyone then
            set[key] = nil
        end

        if next(set) == nil then
            c.tactics.party[party] = nil
        end
    end

    for _, party in ipairs(not everyone and parties or {}) do
        c.tactics.party[party] = c.tactics.party[party] or {}
        c.tactics.party[party][key] = flag
    end

    if everyone or (parties ~= nil and #parties > 0) then
        local reached = {}
        for _, member in ipairs(members) do
            reached[member:getID()] = true
        end

        for id, set in pairs(c.tactics.member) do
            if everyone or reached[id] then
                set[key] = nil
            end

            if next(set) == nil then
                c.tactics.member[id] = nil
            end
        end
    else
        for _, member in ipairs(members) do
            local id = member:getID()
            if take(c, id) then
                c.tactics.member[id] = c.tactics.member[id] or {}
                c.tactics.member[id][key] = flag
            end
        end
    end

    A.fire('tactics', controller, members, { name = key, on = flag })
end

-- the tactics the player set for this member (by "tactic", or the plan), by name
function A.playerTactics(member)
    if member == nil then
        return {}
    end

    local c = recordOf(member)
    if c == nil then
        return {}
    end

    local out = copy(c.tactics.default)
    local party = c.tactics.party ~= nil and c.tactics.party[A.partyOf(member)] or nil
    for name, on in pairs(party or {}) do
        out[name] = on or nil
    end

    for name, on in pairs(c.tactics.member[member:getID()] or {}) do
        out[name] = on or nil
    end

    for name in pairs(A.BUILTIN_TACTICS) do
        out[name] = nil
    end

    return out
end

-- the built-in tactics on for this member: alliance while it stands in a formed alliance
function A.builtinTactics(member)
    local out = {}
    if member == nil then
        return out
    end

    if numberOf(member) ~= nil then
        out.alliance = true
    end

    return out
end

-- every tactic on for this member, the built-in ones too: what its rules' tactics gates read (gambits_member.lua)
function A.tacticsOf(member)
    local out = A.playerTactics(member)
    for name in pairs(A.builtinTactics(member)) do
        out[name] = true
    end

    return out
end

-- { [party number] = { name, ... } }: the tactics on for some member of that party, by name
function A.tacticsList(controller)
    local out = {}
    local seen = {}
    for _, member in ipairs(A.all(controller)) do
        local n = A.partyOf(member)
        out[n] = out[n] or {}
        seen[n] = seen[n] or {}
        for name in pairs(A.playerTactics(member)) do
            if not seen[n][name] then
                seen[n][name] = true
                out[n][#out[n] + 1] = name
            end
        end

        table.sort(out[n])
    end

    return out
end

-- does some member's Rule Set have this tactic in a gate? The Rule Set loader answers (A.tacticChecker = function(member,
-- name) -> bool); until it is there, every name counts as used, so no call is answered "no rule uses it" by mistake
function A.tacticUsed(controller, name)
    if type(A.tacticChecker) ~= 'function' then
        return true
    end

    for _, member in ipairs(A.all(controller)) do
        if A.tacticChecker(member, tostring(name):lower()) then
            return true
        end
    end

    return false
end

-----------------------------------
-- 3.5 kill order
-----------------------------------
-- the monster ids, first to last
function A.kill(controller)
    local c = A.record(controller)
    return copy(c and c.kill)
end

-- mob: the monster or its id. place: nil, 1 or 'first' = first, 'next' = second, 'last', or a number
function A.setKill(controller, mob, place)
    if controller == nil or mob == nil then
        return
    end

    local c = A.ensure(controller)
    local mobId = type(mob) == 'number' and mob or mob:getID()
    local order = {}
    for _, listed in ipairs(c.kill) do
        if listed ~= mobId then
            order[#order + 1] = listed
        end
    end

    local at = A.number(place) or 1
    if place == 'next' then
        at = 2
    elseif place == 'last' then
        at = #order + 1
    end

    table.insert(order, math.max(1, math.min(#order + 1, math.floor(at))), mobId)
    c.kill = order
    refresh(controller)
    A.fire('kill', controller, nil, { order = copy(order) })
end

-- (2026-12-15) takes these monsters out of the kill order (a tactic turned off takes back the ones its calls put in)
function A.dropKill(controller, ids)
    local c = A.record(controller)
    if c == nil or #c.kill == 0 then
        return
    end

    local order = {}
    for _, listed in ipairs(c.kill) do
        if not ids[listed] then
            order[#order + 1] = listed
        end
    end

    if #order == #c.kill then
        return
    end

    c.kill = order
    refresh(controller)
    A.fire('kill', controller, nil, { order = copy(order) })
end

function A.clearKill(controller)
    local c = A.record(controller)
    if c == nil or #c.kill == 0 then
        return
    end

    c.kill = {}
    refresh(controller)
    A.fire('kill', controller, nil, { order = {} })
end

-- the first monster of the order that is alive, here, and not kited (a kill order named after the kite ended it)
function A.killTarget(controller)
    local c = A.record(controller)
    for _, mobId in ipairs(c and c.kill or {}) do
        local mob = A.kitedBy(controller, mobId) == nil and living(controller, mobId) or nil
        if mob then
            return mob
        end
    end

    return nil
end

-----------------------------------
-- 3.6 the working plan
-----------------------------------
function A.plan(controller)
    return A.ensure(controller).plan
end

-- the plan changed (a role, a name, a mark ...)
function A.touch(controller)
    A.ensure(controller).dirty = true
    A.fire('plan', controller, nil, nil)
end

-- another plan becomes the working plan (load, new): its roles apply at once. The table itself is
-- kept and changed from then on: give a copy of what a store holds
function A.usePlan(controller, plan)
    if controller == nil then
        return
    end

    local c = A.ensure(controller)
    local touched = {}
    local new = fillPlan(plan or {})
    for _, roles in ipairs({ c.plan.roles, new.roles }) do
        for role, names in pairs(roles) do
            for _, name in ipairs(A.PARTY_ROLES[role] and names or {}) do
                touched[name] = true
            end
        end
    end

    c.plan = new
    c.dirty = false
    c.auto, c.autoAt, c.tankLead = nil, nil, nil
    for _, member in ipairs(A.all(controller)) do
        if touched[member:getName():lower()] then
            syncRole(controller, c, member, true)
            touched[member:getName():lower()] = nil
        end
    end

    -- (2026-12-14) a member the old plan named that is not out: its Gambits party role goes back to "by job" now where
    -- the editor keeps it, and again when it comes out (A.tickRecord), unless the new plan names it
    c.roleClear = c.roleClear or {}
    for name in pairs(touched) do
        c.roleClear[name] = true
        clearStoredRole(controller, name)
    end

    refresh(controller)
    A.fire('plan', controller, nil, { loaded = true })
    A.fire('roles', controller, nil, nil)
    A.fire('watchlist', controller, nil, nil)
end

-- lower-case names of monster skills and spells
function A.watchlist(controller, name)
    local c = A.record(controller)
    return copy(c and c.plan.watchlists[tostring(name):lower()])
end

-----------------------------------
-- 3.7 names and numbers
-----------------------------------
-- a number the player typed, for every call and command that reads one: finite ("nan" and "inf" are numbers to
-- tonumber, and a place, a distance or a table index made of one breaks what uses it), and from min to max when they
-- are given. -> the number, or nil
-- (2026-12-16, the menus' first open was slow) the player's squad rows (GetSquad: three database reads each time). While one
-- answer of "!squad plan ui" is made (alliance_plans.lua commands.ui) the list read at its start is given again: the answer only
-- reads it. Anywhere else a fresh read, as before
A.squadMemo = A.squadMemo or {}
function A.squadOf(player)
    local memo = A.squadMemo[player:getID()]
    if memo ~= nil then
        return memo
    end

    return type(GetSquad) == 'function' and GetSquad(player:getID()) or {}
end

function A.number(text, min, max)
    local n = tonumber(text)
    if n == nil or n ~= n or n == math.huge or n == -math.huge then
        return nil
    elseif (min ~= nil and n < min) or (max ~= nil and n > max) then
        return nil
    end

    return n
end

-- words: a list, or one string of words. what: how A.nameProblem names them ('a call'); the first one given stays
function A.reserve(words, what)
    local list = type(words) == 'table' and words or {}
    for word in (type(words) == 'string' and words or ''):gmatch('%S+') do
        list[#list + 1] = word
    end

    for _, word in ipairs(list) do
        local key = tostring(word):lower()
        A.RESERVED[key] = true
        A.RESERVED_AS[key] = A.RESERVED_AS[key] or what
    end
end

A.reserve(A.ROLE_ORDER, 'a role')
A.reserve('tank healer mage stunner sleeper kiter puller raiser', 'a role')
A.reserve(A.JOBS, 'a job')
A.reserve('front side behind back away withyou', 'a position')
A.reserve('camp recovery', 'a mark the squad keeps')
A.reserve('all everyone everybody pt1 pt2 pt3 party party1 party2 party3 us group team squad me myself and it', 'a word for who is called')
A.reserve('hold go to layout tactic follow kill reset swap bring keep asleep sleep adds support kite release mb', 'a call')
-- (2026-12-16) "sleepadds" was a built-in tactic: it stays a word no tactic, mark or plan may be called, so that nothing a
-- player names reads like it (a Rule Set's rows that named it are read without it: squad_rulesets.lua)
A.reserve('readycheck ready check attack stop stay burst on off around next last first status', 'a call')
A.reserve('add remove delete list new save load here fill form move kick breakup disband', 'a command word')
A.reserve('alliance', 'a built-in tactic')
A.reserve('sleepadds', 'a word of the sleep adds switch that is gone')
-- what custom/v2/words.lua reads in a party chat line: two-hour words, words for the enemy, and the small words it skips
-- (a mark called "now" could never be called: "to now" is read as "to"). Its own lists, so the two stay in step
do
    local okW, words = pcall(require, 'modules/custom/v2/words')
    if okW and type(words) == 'table' and words.SMALL ~= nil then
        A.reserve(words.TWO_HOURS, 'a call')
        A.reserve(words.GROUPS, 'a word for who is called')
        A.reserve(words.ENEMY, 'a word for who is meant')
        A.reserve(words.SMALL, 'a small word party chat skips')
    else
        print(string.format('[alliance] custom/v2/words.lua did not load, its words are not reserved: %s', tostring(words)))
    end
end

-- nil when the player may use this name; else the reason, ready to show ("burn is a spell")
-- kind: 'party' | 'mark' | 'route' | 'layout' | 'tactic' | 'watchlist' | 'plan'
-- zone: the marks and routes the name will stand beside ({ marks = , routes = }); nil: those of the plan in use where
-- the controller stands (a plan that is imported gives its own: the plan in use has no say in it)
function A.nameProblem(controller, name, kind, zone)
    local key = tostring(name or ''):lower()
    if not key:match('^%w+$') or not key:match('%a') or #key > A.MAX_NAME then
        return string.format('%s: a name is one word of letters and digits, %d at most', key, A.MAX_NAME)
    elseif (kind == 'watchlist' or kind == 'plan') and A.RESERVED_AS[key] ~= 'a command word' then
        -- never said in party chat (only after "!squad watchlist" / "!squad plan" and in a rule's condition), so a
        -- spell or call word is fine: the design's own lists are "stun", "swap" and "silence"
        return nil
    elseif A.RESERVED[key] then
        return string.format('%s is %s', key, A.RESERVED_AS[key] or 'a word the squad uses')
    end

    -- what party chat reads as a request (custom/v2/words.lua): spells, abilities, items
    local enum = key:upper()
    local spell = xi.magic and xi.magic.spell and xi.magic.spell[enum] or nil
    local byName = rawget(_G, 'GetItemIDByName')
    if spell ~= nil and spell < A.NO_SPELL then
        return string.format('%s is a spell', key)
    elseif xi.jobAbility and xi.jobAbility[enum] ~= nil then
        return string.format('%s is an ability', key)
    end

    local item = xi.item and xi.item[enum] or nil
    if item == nil and type(byName) == 'function' then
        item = tonumber(byName(key)) or 0
    end

    -- (only an item that can be used is read as a request: a mark may be called "desk")
    local useInfo = rawget(_G, 'BotItemUseInfo')
    if item ~= nil and item > 0 and (type(useInfo) ~= 'function' or useInfo(item) ~= nil) then
        return string.format('%s is an item', key)
    end

    local c = A.record(controller)
    local people = {}
    for _, member in pairs(controller and controller:getAlliance() or {}) do
        people[member:getName():lower()] = true
    end

    for _, registered in pairs(c and c.members or {}) do
        people[registered.name] = true
    end

    for n = 1, 3 do
        for _, listed in ipairs(c and c.plan.lineup[n] or {}) do
            people[listed] = true
        end
    end

    if people[key] or (controller and controller:getName():lower() == key) then
        return string.format('%s is a member', key)
    end

    -- marks and routes share one set of names in a zone
    zone = zone or ((c and controller) and c.plan.zones[controller:getZoneID()]) or {}
    if kind == 'mark' and zone.routes and zone.routes[key] then
        return string.format('%s is a route', key)
    elseif kind == 'route' and zone.marks and zone.marks[key] then
        return string.format('%s is a mark', key)
    end

    return nil
end

-----------------------------------
-- 3.8 events and the tick
-----------------------------------
-- fn(controller, members | nil, detail). key: a listener given again under the same key replaces the first (a file that is
-- loaded twice)
function A.listen(event, fn, key)
    local list = A.listeners[event] or {}
    A.listeners[event] = list
    for i, listener in ipairs(list) do
        if key ~= nil and listener.key == key then
            list[i] = { fn = fn, key = key }
            return
        end
    end

    list[#list + 1] = { fn = fn, key = key }
end

function A.fire(event, controller, members, detail)
    for _, listener in ipairs(A.listeners[event] or {}) do
        local ok, err = pcall(listener.fn, controller, members, detail)
        if not ok then
            print(string.format('[alliance] a listener of "%s" failed: %s', tostring(event), tostring(err)))
        end
    end
end

-- one controller's second: monsters that died leave the kill order, a member that came out gets its state, one that
-- left the alliance is let go
function A.tickRecord(controller, c, t)
    local stand = rawget(A, 'stand')
    if type(stand) == 'table' and type(stand.swapTick) == 'function' then
        stand.swapTick(controller) -- (2026-12-17: the new tank of a swap is there, or took too long)
        stand.publish(controller)
    end

    local kept = {}
    for _, mobId in ipairs(c.kill) do
        if living(controller, mobId) then
            kept[#kept + 1] = mobId
        end
    end

    -- (2026-12-17, review) the primary target an attack for everyone set (alliance_calls.lua C.attackPrimary, c.attackKill)
    -- ends with that attack, however it ends: stop, follow, a change of area, the
    -- order no longer carried out ... It ends once no member carries an attack order on it any more (bots.lua st.order).
    -- One the player set himself ("kill", "primary") is never marked so, and stays
    if c.attackKill ~= nil then
        local bots = rawget(xi, 'bots')
        local stands = false
        for _, member in ipairs(A.all(controller)) do
            local st = bots ~= nil and type(bots.state) == 'function' and bots.state(member:getID()) or nil
            stands = stands or (type(st) == 'table' and st.order == c.attackKill)
        end

        if not stands then
            local left = {}
            for _, mobId in ipairs(kept) do
                if mobId ~= c.attackKill then
                    left[#left + 1] = mobId
                end
            end

            kept, c.attackKill = left, nil
        end
    end

    local killed = #kept ~= #c.kill
    c.kill = kept

    -- its player was away (no second of its own for a moment: a change of area, a log in): everything is written again
    if t - (c.tickAt or t) > 1 then
        c.sig = nil
    end

    c.tickAt = t
    local all = A.all(controller)
    local ids = {}
    local here = {}
    local came = {}
    local woke = {}
    for i, member in ipairs(all) do
        local id = member:getID()
        ids[i] = string.format('%d:%d', id, A.partyOf(member))
        here[id] = true
        c.away[id] = nil
        if c.members[id] then
            c.members[id].joined = true
        end

        if member:getLocalVar('ALLIANCE_SEEN') == 0 then
            came[#came + 1] = member
        end

        -- (an attack order that lifted its hold is over: it holds again)
        local lift = A.liftOf(member)
        if member:getLocalVar('ALLY_LIFT') ~= lift then
            member:setLocalVar('ALLY_LIFT', lift)
        end

        -- "keep asleep <t>" is over when that monster is dead: it would be put to sleep again, and so pulled, when it
        -- comes back with the same id
        local asleep = c.calls[id] and c.calls[id].keepasleep or nil
        if type(asleep) == 'number' and not living(controller, asleep) then
            woke[#woke + 1] = member
        end
    end

    if #woke > 0 then
        A.clearCall(controller, woke, 'keepasleep')
        A.fire('woke', controller, woke, nil) -- (alliance_calls.lua: the order by hand ends with it)
    end

    -- a member this record holds something for, online and no longer with the controller. One that was registered and
    -- has not joined yet is still on its way in
    local held = {}
    local left = {}
    for _, list in ipairs({ c.members, c.calls, c.tactics.member }) do
        for id in pairs(list) do
            held[id] = true
        end
    end

    c.offline = c.offline or {}
    for id in pairs(held) do
        local member = not here[id] and GetPlayerByID(id) or nil
        local offline = not here[id] and member == nil
        if not offline then
            c.offline[id] = nil
        end

        if member and (c.members[id] == nil or c.members[id].joined) then
            c.away[id] = c.away[id] or t
            if t - c.away[id] >= A.LEAVE_GRACE then
                left[#left + 1] = forget(c, id)
            end
        elseif offline and (c.calls[id] ~= nil or c.tactics.member[id] ~= nil) then
            -- (soak 2026-12-15) not online (it went home, or was released and logged out): its place in the line-up stays,
            -- its standing calls and tactics do not. A fallen member given "hold magic" went home before "go" was called,
            -- which reaches those who are here, and came back at the next Form still holding.
            -- (code review) a clock of its own (c.offline): seconds spent offline in a change of area must not count
            -- towards the grace after which a member that is online but outside the party is let go (c.away). What the
            -- others read from its calls (a kite it held) is written again (refresh).
            c.offline[id] = c.offline[id] or t
            if t - c.offline[id] >= A.LEAVE_GRACE then
                c.calls[id], c.tactics.member[id], c.offline[id] = nil, nil, nil
                -- (code review 2026-12-15) and it gets the plan's Defaults again when it comes out (alliance_calls.lua)
                if c.defaultsFor ~= nil then
                    c.defaultsFor[id] = nil
                end

                refresh(controller, all)
            end
        end
    end

    -- a member nothing is kept for that left (kicked, gone to another party): what was written on it is zeroed at once.
    -- It read its tank order and its turns until it changed areas. Not what another player's record
    -- wrote on it since
    for id in pairs(c.wrote) do
        if not here[id] and not held[id] then
            c.wrote[id] = nil
            local member = GetPlayerByID(id)
            local now = member and recordOf(member) or nil
            if member and (now == nil or now == c or not now.wrote[id]) then
                zero(member)
            end

            left[#left + 1] = member
        end
    end

    -- the roles read from jobs and spells are read again when the members change, and now and then (a level, a scroll)
    local sig = table.concat(ids, ',')
    if sig ~= c.sig or (c.autoAt ~= nil and t - c.autoAt >= A.AUTO_EVERY) then
        c.auto, c.autoAt, c.sig = nil, nil, nil
    end

    if #came > 0 or killed or sig ~= c.sig then
        c.sig = sig
        for _, member in ipairs(came) do
            local name = member:getName():lower()
            syncRole(controller, c, member, c.roleClear ~= nil and c.roleClear[name] == true)
            if c.roleClear ~= nil then
                c.roleClear[name] = nil
            end
        end

        refresh(controller, all)
    end

    -- (co-op) a second player's members in this alliance carry its party numbers too (the engine reads a party's number
    -- from its members). That player's own record writes them only while something is set in it, and a player who has
    -- set nothing has none: the record of the player who formed the alliance writes ALLY_PARTY on them, and "no
    -- alliance" again when they have left it
    local guests = {}
    for _, member in pairs(c.formed and controller:getAlliance() or {}) do
        local id = member:getID()
        if
            not here[id] and
            member:getObjType() == xi.objType.PC and
            BotIsBot(id)
        then
            guests[id] = true
            writeGuest(member, c.guests[id] == nil)
            c.guests[id] = true
            -- (fix 4) the second player gets a record of her own while she stands here: her members' roles (tanks by job,
            -- sleepers ...) are read among her own members and written by her record's tick (A.tick: visiting)
            local keeper = A.controllerOf(member)
            if keeper ~= nil and A.records[keeper:getID()] == nil then
                A.ensure(keeper)
            end
        end
    end

    for id in pairs(c.guests) do
        if not guests[id] then
            c.guests[id] = nil
            local guest = not here[id] and GetPlayerByID(id) or nil
            if guest then
                writeGuest(guest, false)
            end
        end
    end

    if killed then
        A.fire('kill', controller, nil, { order = copy(kept) })
    end

    if #came > 0 then
        A.fire('member', controller, came, 'out')
    end

    if #left > 0 then
        A.fire('member', controller, left, 'left')
    end
end

-- once a second, from the bots' heartbeat (bots.lua xi.bots.onTick). A record nothing was set in costs nothing. players: the
-- real players online (their sleep safety, A.sweepSleep; nil: none swept this second)
function A.tick(t, players)
    local now = t or GetSystemTime()
    if next(A.notices) ~= nil then
        local ok, err = pcall(A.flushNotices, now, false)
        if not ok then
            print(string.format('[alliance] notices: %s', tostring(err)))
        end
    end

    -- (the records as they are now: a tick may add one, A.ensure for a second player, and pairs must not see a key added
    -- while it runs; a record added here is ticked from the next second)
    local records = {}
    for id, c in pairs(A.records) do
        records[#records + 1] = { id = id, c = c }
    end

    for _, entry in ipairs(records) do
        local id, c = entry.id, entry.c
        local controller = GetPlayerByID(id)
        -- (since when its player is away: after A.GONE_AFTER seconds another player may line up its members, take)
        c.awayAt = controller == nil and (c.awayAt or now) or nil
        -- (fix 4) a second player in a formed alliance ticks while she stands there, and once more after (her members read
        -- the end of it)
        local visiting = controller ~= nil and not c.formed and inAlliance(c)
        -- (code review 2026-12-15) also while the plan's Defaults say more than a new plan's: a member that comes out gets them
        -- (alliance_calls.lua, the event 'member' 'out'), in a plain party too
        -- (2026-12-16, review) whether the rows differ from a new plan's is compared once for each list of rows (the list is
        -- a new table after every edit, and a 'plan' event forgets the answer): not on every tick
        local rowsNew = c.rowsSeen ~= c.plan.defaultCalls
        if
            controller ~= nil and
            c.defaultsFor ~= nil and
            rowsNew
        then
            c.rowsSeen = c.plan.defaultCalls
            c.rowsDiffer = table.concat(c.plan.defaultCalls or {}, ';') ~= table.concat(A.newDefaults(controller), ';')
        end

        local used = c.formed or #c.kill > 0 or next(c.members) or next(c.calls) or next(c.tactics.default) or
            next(c.tactics.member) or next(c.tactics.party or {}) or next(c.plan.roles) or next(c.guests) or visiting or c.visited or
            (c.defaultsFor ~= nil and c.rowsDiffer == true)
        c.visited = visiting or nil
        if controller and used then
            local ok, err = pcall(A.tickRecord, controller, c, now)
            if not ok then
                print(string.format('[alliance] tick: %s', tostring(err)))
            end
        elseif next(c.guests) ~= nil or next(c.wrote) ~= nil then
            -- (fix 5) also with its player back: a second player who logged out of another player's formed alliance and came
            -- back into a party of her own had a record nothing ticked, and her members kept that alliance's turn orders
            -- and sleep safety
            -- (co-op, 2026-12-14) the player who formed it is away: its tick stands still, but a second player's members
            -- that leave the alliance read "no alliance" at once, and all of them when the alliance is forgotten. (fix 4) So do
            -- this player's own members that leave the alliance while it is away (ALLY_PARTY 3 stayed on a bot that left)
            local ok, err = pcall(releaseGuests, c, not c.formed)
            if ok then
                ok, err = pcall(releaseWritten, c)
            end

            if not ok then
                print(string.format('[alliance] guests: %s', tostring(err)))
            end
        end
    end

    -- (2026-12-16) the sleep safety: each player online with AI members, every A.SLEEP_EVERY seconds; a player gone keeps nothing
    local online = {}
    for _, player in ipairs(players or {}) do
        online[player:getID()] = true
        local ok, err = pcall(A.sweepSleep, player, now)
        if not ok then
            print(string.format('[alliance] sleep safety: %s', tostring(err)))
        end
    end

    for pid, kept in pairs(players ~= nil and A.sleepKept or {}) do
        if not online[pid] and GetPlayerByID(pid) == nil then
            letGoSleep(pid, kept.ids, {})
            A.sleepKept[pid] = nil
        end
    end
end

-----------------------------------
-- 3.9 answers and status
-----------------------------------
-- (fix 8, regression 2 finding 7) a member's name as the game shows it, for a name kept in lower case (the line-up, roles,
-- a typed word): a recruit by the squadmate name the player knows it by, else the character's own name
function A.shownName(controller, name)
    name = tostring(name or '')
    local ok, found = false, nil
    if type(A.form) == 'table' and type(A.form.find) == 'function' then
        ok, found = pcall(A.form.find, controller, name)
    end

    if ok and type(found) == 'table' and found.altShow ~= nil and found.altShow ~= '' then
        return found.altShow
    elseif ok and type(found) == 'table' and found.show ~= nil then
        return found.show
    elseif controller ~= nil and string.lower(controller:getName()) == name then
        return controller:getName()
    end

    -- (nobody by that name now: a character's name starts with a capital)
    return string.format('%s%s', string.upper(string.sub(name, 1, 1)), string.sub(name, 2))
end

-- names in one list, cut after A.NAMES_SHOWN: "Koten, Mira, Oriel and 9 more"
function A.nameList(names)
    if #names <= A.NAMES_SHOWN then
        return table.concat(names, ', ')
    end

    local shown = {}
    for i = 1, A.NAMES_SHOWN do
        shown[i] = names[i]
    end

    return string.format('%s and %d more', table.concat(shown, ', '), #names - A.NAMES_SHOWN)
end

-- (fix 4) one line for many members that are told the same thing at the same moment (twelve "waits outside" became one):
-- the line is kept until no name was added for a second (A.flushNotices, from the tick), then said once with all the
-- names. text: a format with one %s for the names. key: what makes two lines the same (the reason).
-- (fix 5) opts (optional): many = the format when it names more than one (text is then the line for one, as it read
-- before); quiet = seconds with no new name before it is said (default 1: a battlefield's parties come in turn, seconds
-- apart)
function A.notice(player, key, text, name, opts)
    local id = player:getID()
    A.notices[id] = A.notices[id] or {}
    local kept = A.notices[id][key]
    if kept == nil then
        kept = { text = text, names = {}, seen = {} }
        A.notices[id][key] = kept
    end

    if type(opts) == 'table' then
        kept.many = opts.many or kept.many
        kept.quiet = math.max(kept.quiet or 1, tonumber(opts.quiet) or 1)
    end

    if not kept.seen[name] then
        kept.seen[name] = true
        kept.names[#kept.names + 1] = name
    end

    kept.last = GetSystemTime()
end

-- the lines of A.notice that are complete (no name added in the last second), or all of them (all)
function A.flushNotices(now, all)
    for id, lines in pairs(A.notices) do
        local player = GetPlayerByID(id)
        for key, kept in pairs(lines) do
            if player == nil then
                lines[key] = nil
            elseif all or now - kept.last >= (kept.quiet or 1) then
                lines[key] = nil
                local text = (#kept.names > 1 and kept.many) or kept.text
                player:printToPlayer(string.format(text, A.nameList(kept.names)), xi.msg.channel.SYSTEM_3)
            end
        end

        if next(lines) == nil then
            A.notices[id] = nil
        end
    end
end

A.SAY_MAX = 127

-- one party chat line from this member; an answer, so "No squad or bot chatter" keeps it (xi.bots.answer)
function A.say(member, line)
    if member == nil then
        return
    end

    -- (regression 2) a member's chat line holds 127 bytes (the chat packet's text is 128 with its end): a longer answer
    -- lost its end with no mark, so the cut is made here and shown
    if #line > A.SAY_MAX then
        line = string.format('%s...', string.sub(line, 1, A.SAY_MAX - 3))
    end

    local say = (xi.bots and xi.bots.answer) or BotChat
    say(member:getID(), A.CHAT_PARTY, line)
end

-- one member of the group says the line, once: the first that is alive where the controller is, else the first. With
-- nobody to say it, the controller reads it as a system line
function A.answer(controller, members, line)
    -- (2026-12-15) while a tactic runs its calls (alliance_calls.lua) their answers are kept here: the tactic answers once
    if A.heard ~= nil then
        A.heard[#A.heard + 1] = line
        return
    end

    local speaker = members and members[1] or nil
    for _, member in ipairs(members or {}) do
        local zone = controller and controller:getZoneID() or nil
        if member:isAlive() and member:getZoneID() == zone then
            speaker = member
            break
        end
    end

    if speaker then
        A.say(speaker, line)
    elseif controller then
        controller:printToPlayer(line, xi.msg.channel.SYSTEM_3)
    end
end

-- per party and member: roles, standing calls, tactics on. who: as A.members
function A.status(controller, who)
    local c = A.record(controller)
    local lines = {}
    local order = {}
    for _, mobId in ipairs(c and c.kill or {}) do
        local mob = living(controller, mobId)
        order[#order + 1] = mob and mob:getName() or tostring(mobId)
    end

    if #order > 1 then
        lines[#lines + 1] = string.format('primary target: %s, then %s', order[1], table.concat(order, ', ', 2))
    elseif #order == 1 then
        lines[#lines + 1] = string.format('primary target: %s', order[1])
    end

    -- the turn orders that are kept (the ones the player set; in a formed alliance also the ones read from jobs and
    -- spells), once for every member listed
    local turn = {}
    local all = A.all(controller)
    for _, role in ipairs(A.ROLE_ORDER) do
        turn[role] = {}
        for i, member in ipairs((c and turns(c, role)) and roleFrom(c, all, role) or {}) do
            turn[role][member:getID()] = i
        end
    end

    -- (the main tank is the first tank that stands: with the first of the order down, the next one is it until that
    -- one is up again, as the engine reads ALLY_TANK)
    local main = A.mainTank(controller)
    local party = 0
    for _, member in ipairs(A.members(controller, who)) do
        local n = A.partyOf(member)
        if n ~= party then
            party = n
            local name = A.partyName(controller, n)
            local label = name == string.format('pt%d', n) and name or string.format('pt%d (%s)', n, name)
            lines[#lines + 1] = string.format('%s:', label)
        end

        local parts = {}
        local roles = {}
        for _, role in ipairs(A.SHOWN_ROLES) do
            local at = turn[role][member:getID()]
            local acting = main ~= nil and main:getID() == member:getID()
            if at and role == 'tanks' and at > 1 and acting then
                roles[#roles + 1] = string.format('off tank %d, main tank now', at)
            elseif at and role == 'tanks' and at == 1 and not acting then
                roles[#roles + 1] = member:isAlive() and 'main tank, weak' or 'main tank, down'
            elseif at and role == 'tanks' then
                roles[#roles + 1] = at == 1 and 'main tank' or string.format('off tank %d', at)
            elseif at then
                -- (fix 10, the owner) a sleeper, stunner or raiser whose rules have no row for it does not do it: said
                local able, byRules = A.ableTo(member, role)
                local lacks = (byRules and not able) and string.format(' (no %s rule)', A.AUTO[role].word) or ''
                roles[#roles + 1] = string.format('%s %d%s', A.ROLE_ONE[role], at, lacks)
            elseif role == 'tanks' and main and main:getID() == member:getID() then
                -- (soak 2026-12-15) no order is kept here (one party, no list named, no swap: turns()): every tank uses
                -- its hate rules, and this one is only whom "Main tank" in a rule means. Said, so the status does not
                -- promise an order the engine does not keep (two Paladins took the monster from each other)
                roles[#roles + 1] = 'main tank (no tank order: tank swap sets one)'
            end
        end

        if #roles > 0 then
            parts[#parts + 1] = table.concat(roles, ', ')
        end

        local calls = {}
        for key, value in pairs(A.callsOf(member)) do
            local text = A.describe[key] and A.describe[key](value) or nil
            if text == nil and type(value) == 'table' then
                -- a call nobody described: its key and what is set in it ("hold magic melee")
                local set = {}
                for field, on in pairs(value) do
                    set[#set + 1] = on and tostring(field) or nil
                end

                table.sort(set)
                text = string.format('%s %s', key, table.concat(set, ' '))
            elseif text == nil then
                text = value ~= true and string.format('%s %s', key, tostring(value)) or key
            end

            calls[#calls + 1] = text
        end

        -- (an "attack <t>" from party chat that stands for it: bots.lua xi.bots.memberOrder; ended by "stop")
        local state = (xi.bots and type(xi.bots.state) == 'function') and xi.bots.state(member:getID()) or nil
        local ordered = (type(state) == 'table' and state.order ~= nil and GetMobByID ~= nil) and GetMobByID(state.order) or nil
        if ordered ~= nil then
            calls[#calls + 1] = string.format('attack %s', (string.gsub(tostring(ordered:getName()), '_', ' ')))
        end

        if type(state) == 'table' and state.stopped ~= nil then
            calls[#calls + 1] = 'stopped'
        end

        table.sort(calls)
        if #calls > 0 then
            parts[#parts + 1] = table.concat(calls, ', ')
        end

        local tactics = {}
        for name in pairs(A.playerTactics(member)) do
            tactics[#tactics + 1] = name
        end

        table.sort(tactics)
        if #tactics > 0 then
            parts[#parts + 1] = string.format('tactic %s', table.concat(tactics, ', '))
        end

        -- (2026-12-15) its own Getting up, when it is an exception to the squad's (!squad getup <name> ...)
        local ownUp = type(xi.bots.ownGetUp) == 'function' and xi.bots.ownGetUp(member) or nil
        if ownUp ~= nil then
            parts[#parts + 1] = string.format('gets up %s', xi.bots.GETUP_WORDS[ownUp])
        end

        lines[#lines + 1] = string.format('  %s %s: %s', member:getName(), (A.JOBS[member:getMainJob()] or '?'):upper(),
            #parts > 0 and table.concat(parts, '; ') or 'following, nothing set')
    end

    return lines
end

return A
