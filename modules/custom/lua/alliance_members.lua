-----------------------------------
-- Member settings in the plan (XI: Forever Offline; the plan menu, 2026-12-16: DESIGN-plan-menu.md "Plan > Members",
-- PROTOCOL-plans1.md 4.2, 5.2, 5.5). xi.alliance.memberSettings
--
-- A member's main / sub job, the gambit it runs, Range, Attack, Position, Rest in fights, Wait, its party roles and its own
-- "After a Raise" exception are kept in the plan in use, per member and per main job (alliance_plans.lua, plan format 2:
-- slot.job / sub, gambits[JOB], s[JOB], proles[JOB], getup). The char vars on the player stay the live store the readers
-- use (SQUAD_RANGE_<id> ...); the plan is written from them at every change and written into them when a plan is put in
-- use (load, new, log in). Only for a player with plans (xi.squad.plansOn: the switch on and New squadmates).
--
--   !squad plan member <Name> <field> <value> [<field> <value> ...]    one member's row of Plan > Members (also field=value)
--     fields: range auto|melee|close|near|mid|long|far   attack auto|melee|ranged|off   pos normal|any|behind|side|front|ta|withyou|tank (a row of the Defaults)
--             rest off|10-100   wait job|0-10   getup default|safe|now|call   job <JOB>   sub <JOB>|none
--             gambit auto|alliance|<number>
--   !squad plan role <Name|me> <tank|melee|mage|ranged|healer|auto>[,...]   its party roles for its main job
--   !squad plan ui members     almbs|<n>, then almb lines (one per member), algs (the Rule Sets of their jobs), alav, alok|members|<n>
--
-- Menu and chat are equal: every field goes through the release's own word (!squad range | autoattack | position |
-- restfight | delay | getup | job | sub | ruleset), whose branch in squad.lua then tells this file (S.changed) what changed.
-- A bot player's job is asked through !botjob's own request (bot_job_request.lua xi.botJob.request): only jobs it has, and
-- it keeps it while it is with the player.
--
-- What takes effect by itself: a New squadmate's body and a bot player put their rules in again when a setting they read
-- changes (gambits_member.lua M.settingsKey: the vars and R.choice); a job change of a squadmate that is out runs the look
-- at its jobs now (squad_recruits.lua R.lookNow), or when its fight ends.
-- Lua only. Without alliance.lua and alliance_plans.lua this file does nothing.
-----------------------------------
xi = xi or {}
if rawget(xi, 'alliance') == nil then
    return {}
end

local plans = type(xi.alliance) == 'table' and rawget(xi.alliance, 'plans') or nil
if type(plans) ~= 'table' then
    print('[alliance] alliance_members.lua: alliance_plans.lua is not loaded, so member settings are not kept in plans')
    return {}
end

local S = type(rawget(xi.alliance, 'memberSettings')) == 'table' and xi.alliance.memberSettings or {}

S.GETUP       = '[Ally]GetUp_%d'  -- on the player, by the member's settings id: 0 follows the Defaults, 1 call, 2 now, 3 safe
S.GETUP_WORD  = { [1] = 'call', [2] = 'now', [3] = 'safe' }
S.GETUP_VALUE = { default = 0, squad = 0, call = 1, now = 2, safe = 3 }
S.WATCH_SECS  = 60                -- pushes of almb lines after the menu asked "ui members" (PROTOCOL-plans1.md D14)
S.FIGHT_POLL  = 2000              -- ms between looks at a body that changes jobs when its fight ends
S.FIGHT_MAX   = 900               -- looks at most (half an hour)
-- the release's number for each word the setter takes (the char vars' numbers; squad.lua SQUAD_RANGE_SPEC, the position
-- choices, SQUAD_AUTOATK_), and the release word each field goes through
S.VALUES =
{
    range  = { auto = 0, melee = 1, close = 4, near = 5, mid = 2, long = 6, far = 3 },
    attack = { auto = 0, job = 0, melee = 3, ranged = 4, off = 5, on = 1 }, -- (2026-12-17; on: the word of before)
    pos    = { normal = 0, behind = 1, ta = 2, withyou = 3, tank = 4, front = 5, side = 6, any = 7 },
    getup  = { default = 0, safe = 3, now = 2, call = 1 },
}
S.WORD =
{
    range = 'range', attack = 'autoattack', pos = 'position', rest = 'restfight', wait = 'delay', getup = 'getup', job = 'job',
    sub = 'sub', gambit = 'ruleset',
}
-- the order the fields of one command are done in: the jobs first (the settings are kept per main job)
S.ORDER = { job = 1, sub = 2, gambit = 3, range = 4, attack = 5, pos = 6, rest = 7, wait = 8, getup = 9 }
S.VARS = { range = 'SQUAD_RANGE_%d', attack = 'SQUAD_AUTOATK_%d', rest = 'SQUAD_RESTFIGHT_%d' }

S.watch    = S.watch or {}    -- [player id] = the second until which almb lines are pushed
S.hits     = S.hits or {}     -- [player id] = changes told by the setters (a command sees whether its word changed anything)
S.applying = S.applying or {} -- [player id] = true while a plan's settings are written (the setters' answers are not captured)
S.waiting  = S.waiting or {}  -- [player id] = { [mate id] = { seen, till } }: a job change that waits for the end of a fight
S.WAIT_STALE = 10              -- (2026-12-16, review) seconds without a look before a wait counts as lost (a zone change drops
                               -- the player's timers; the body's own pass looks at its jobs in the new area anyway)

local function jobsModule()
    local ok, J = pcall(require, 'modules/custom/lua/squad_jobs')
    return ok and type(J) == 'table' and J or nil
end

local function rulesetsModule()
    local ok, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    return ok and type(R) == 'table' and R or nil
end

local function recruits()
    local R = rawget(xi, 'recruits')
    return type(R) == 'table' and R or nil
end

local function cardOf(entity)
    local v2 = rawget(xi, 'v2')
    if
        type(v2) ~= 'table' or
        type(v2.member) ~= 'table' or
        type(v2.member.cardOf) ~= 'function'
    then
        return nil
    end

    local ok, mateId, ownerId = pcall(v2.member.cardOf, entity)
    if not ok then
        return nil
    end

    return mateId, ownerId
end

local function lowerName(entity)
    local ok, name = pcall(entity.getName, entity)
    return ok and string.lower(tostring(name)) or ''
end

-----------------------------------
-- Who a word names: { kind = 'y' you | 'm' squadmate | 'b' bot player not yours, id = settings id, name = the plan's name
-- for it (lower case), alt = another name it goes by, shown, entity = its character when out, mate = its squad row (m),
-- slotArg = what the release words take for it, gid = what /gambits show takes }
-----------------------------------
-- the squad row of this mate id (a fresh read: the release's commands save their own copy)
S.mateRow = function(player, mateId)
    local alliance = xi.alliance
    local rows = type(rawget(alliance, 'squadOf')) == 'function' and alliance.squadOf(player) or
        (type(GetSquad) == 'function' and GetSquad(player:getID()) or {})
    for _, row in ipairs(rows) do
        if row.id == mateId then
            return row
        end
    end

    return nil
end

-- (2026-12-16, review) the settings id of a character the player leads, as S.forEntity keys it (and every writer of
-- S.GETUP): a squadmate's body by its squad row's id (not the body's own id), the player by xi.squad.MEMBER_ID_ME, any other
-- character by its own id. Cheap: no squad list is read (bots.lua xi.bots.getUpMode asks it every turn a member waits)
S.settingsId = function(player, entity)
    if entity:getID() == player:getID() then
        return xi.squad.MEMBER_ID_ME or entity:getID()
    end

    local card, owner = cardOf(entity)
    if card ~= nil and owner == player:getID() then
        return card
    end

    return entity:getID()
end

-- the character a squadmate is out as (its body), or nil
S.bodyOf = function(player, mateId)
    local ok, all = pcall(xi.alliance.all, player)
    for _, member in ipairs(ok and type(all) == 'table' and all or {}) do
        local card, owner = cardOf(member)
        if card == mateId and owner == player:getID() then
            return member
        end
    end

    return nil
end

S.forMate = function(player, mate, entity)
    local rec = { kind = 'm', id = mate.id, mate = mate, slotArg = tostring(mate.slot), gid = mate.slot }
    rec.entity = entity or S.bodyOf(player, mate.id)
    rec.shown = rec.entity ~= nil and rec.entity:getName() or tostring(mate.name)
    -- (lined up by its character's name: alliance_form.lua F.find, the recruit's name before its squad name)
    local form = rawget(xi.alliance, 'form')
    local okF, who = false, nil
    if type(form) == 'table' and type(form.find) == 'function' then
        okF, who = pcall(form.find, player, rec.entity ~= nil and rec.entity:getName() or mate.name)
    end

    rec.name = okF and type(who) == 'table' and who.name or string.lower(tostring(mate.name))
    rec.alt = string.lower(tostring(mate.name))
    if okF and type(who) == 'table' and who.show ~= nil and rec.entity == nil then
        rec.shown = who.show
    end

    return rec
end

S.forEntity = function(player, entity)
    local name = lowerName(entity)
    if entity:getID() == player:getID() then
        return { kind = 'y', id = xi.squad.MEMBER_ID_ME or entity:getID(), name = name, shown = entity:getName(), entity = entity,
            slotArg = 'me', gid = xi.squad.MEMBER_SLOT_ME or 99 }
    end

    local card, owner = cardOf(entity)
    if card ~= nil and owner == player:getID() then
        local mate = S.mateRow(player, card)
        if mate ~= nil then
            return S.forMate(player, mate, entity)
        end
    end

    if type(BotIsBot) == 'function' and BotIsBot(entity:getID()) then
        return { kind = 'b', id = entity:getID(), name = name, shown = entity:getName(), entity = entity,
            slotArg = tostring(entity:getID()), gid = entity:getID() }
    end

    return nil
end

-- -> rec, or nil and why
S.find = function(player, word)
    local key = string.lower(tostring(word or ''))
    if key == '' then
        return nil, 'Nobody was named.'
    elseif key == 'me' or key == lowerName(player) then
        return S.forEntity(player, player)
    end

    local ok, all = pcall(xi.alliance.all, player)
    for _, member in ipairs(ok and type(all) == 'table' and all or {}) do
        if lowerName(member) == key then
            local rec = S.forEntity(player, member)
            if rec ~= nil then
                return rec
            end
        end
    end

    local form = rawget(xi.alliance, 'form')
    local okF, who, why = false, nil, nil
    if type(form) == 'table' and type(form.find) == 'function' then
        okF, who, why = pcall(form.find, player, key)
    end

    if not okF or type(who) ~= 'table' then
        return nil, okF and why or string.format('Nobody here is called %s.', tostring(word))
    end

    if who.kind == 'mate' and type(who.mate) == 'table' then
        return S.forMate(player, who.mate)
    end

    local R = recruits()
    local mateId = who.id ~= nil and R ~= nil and type(R.mateOf) == 'function' and R.mateOf(who.id) or nil
    local owner = who.id ~= nil and R ~= nil and type(R.ownerOf) == 'function' and R.ownerOf(who.id) or nil
    local mate = mateId ~= nil and owner == player:getID() and S.mateRow(player, mateId) or nil
    if mate ~= nil then
        return S.forMate(player, mate)
    end

    local entity = nil
    if
        who.id ~= nil and
        type(BotIsOnline) == 'function' and
        BotIsOnline(who.id) and
        type(GetPlayerByID) == 'function'
    then
        entity = GetPlayerByID(who.id)
    end

    return { kind = 'b', id = who.id, name = who.name, shown = who.show or who.name, entity = entity,
        slotArg = tostring(who.id), gid = who.id }
end

-- the record of what a setter of the release names: a squad row, the bot or player record of gambits_member.lua, an entity,
-- or a record of this file
S.recordOf = function(player, who)
    if type(who) ~= 'table' then
        return nil
    elseif who.kind ~= nil then
        return who
    elseif who.me then
        return S.forEntity(player, player)
    elseif who.bot and who.entity ~= nil then
        return S.forEntity(player, who.entity)
    elseif who.slot ~= nil and who.id ~= nil then
        return S.forMate(player, S.mateRow(player, who.id) or who)
    end

    return S.forEntity(player, who)
end

-- its main job id now: a squadmate's is its card's (the job its settings are kept for), the others' their character's
S.jobOf = function(rec)
    if rec.kind == 'm' then
        return tonumber(rec.mate.mjob) or 0
    end

    return rec.entity ~= nil and rec.entity:getMainJob() or 0
end

S.subOf = function(rec)
    if rec.kind == 'm' then
        return tonumber(rec.mate.sjob) or 0
    end

    return rec.entity ~= nil and rec.entity:getSubJob() or 0
end

-- the slot of the plan this member sits in (by its name in the line-up, or the other name it goes by), or nil
S.slotFor = function(plan, rec)
    if type(plan) ~= 'table' or type(plan.slots) ~= 'table' then
        return nil
    end

    for _, key in ipairs({ rec.name, rec.alt, rec.entity ~= nil and lowerName(rec.entity) or nil }) do
        local party, place = plans.slotOf(plan, key)
        if party ~= nil then
            return plan.slots[party][place], party, place
        end
    end

    return nil
end

-----------------------------------
-- The live store (char vars on the player, by the member's settings id) and the plan's copy of it
-----------------------------------
S.read = function(player, id)
    local wait = -1
    if player:getCharVar(string.format('SQUAD_DELAYSET_%d', id)) == 1 then
        wait = player:getCharVar(string.format('SQUAD_DELAY_%d', id))
    end

    local s = { wait = wait }
    for key, var in pairs(S.VARS) do
        s[key] = player:getCharVar(string.format(var, id))
    end

    return s
end

S.write = function(player, id, s)
    for key, var in pairs(S.VARS) do
        local name = string.format(var, id)
        if s[key] ~= nil and player:getCharVar(name) ~= s[key] then
            player:setCharVar(name, s[key])
        end
    end

    if s.wait ~= nil and s.wait >= 0 then
        player:setCharVar(string.format('SQUAD_DELAY_%d', id), s.wait)
        player:setCharVar(string.format('SQUAD_DELAYSET_%d', id), 1)
    elseif s.wait ~= nil then
        player:setCharVar(string.format('SQUAD_DELAY_%d', id), 0)
        player:setCharVar(string.format('SQUAD_DELAYSET_%d', id), 0)
    end
end

-- its party roles as letters: 'A' by job, else the roles chosen (T M C R H). id nil: the player's own
S.roleLetters = function(player, id, jobId)
    local J = jobsModule()
    if J == nil then
        return 'A'
    end

    local value = tonumber(player:getCharVar(J.roleVar(id))) or 0
    if value == 0 or value == J.MULTI_BASE then
        return 'A'
    end

    return J.maskLetters(J.rolesMask(value, jobId))
end

-- letters -> the stored value (squad_jobs.lua J.roleValue); nil for letters that are no roles
S.roleValue = function(letters)
    local J = jobsModule()
    if J == nil or type(letters) ~= 'string' then
        return nil
    elseif letters == 'A' then
        return 0
    end

    local mask = 0
    for i, letter in ipairs(J.TARGET_LETTER) do
        if string.find(letters, letter, 1, true) then
            mask = mask + J.ROLE_BIT[i]
        end
    end

    return mask > 0 and J.roleValue(mask) or nil
end

-- this member's values for its main job now, into its slot (the settings, the party roles, the After a Raise exception;
-- the jobs it has chosen). Its gambit is written by alliance_plans.lua plans.handChoice.
-- (2026-12-16, review) keepJobs: the jobs the slot names are the plan's (a preset made a plan, a copy of a plan): they stay,
-- and the member's values are taken only when it is on that main job now
S.captureInto = function(player, rec, slot, keepJobs)
    local jobId = S.jobOf(rec)
    local job = plans.JOBS[jobId]
    if rec.kind == 'y' or job == nil then
        return
    end

    if keepJobs and slot.job ~= nil then
        slot.getup = S.GETUP_WORD[player:getCharVar(string.format(S.GETUP, rec.id))]
        if slot.job ~= job then
            return
        end
    end

    slot.s = type(slot.s) == 'table' and slot.s or {}
    slot.s[job] = S.read(player, rec.id)
    slot.s[job].rest = nil -- (review 2026-12-16: with plans Rest in fights is by the rows of the Defaults, not kept per member)
    slot.proles = type(slot.proles) == 'table' and slot.proles or {}
    slot.proles[job] = S.roleLetters(player, rec.id, jobId)
    slot.getup = S.GETUP_WORD[player:getCharVar(string.format(S.GETUP, rec.id))]
    if not (keepJobs and slot.job ~= nil) then
        slot.job, slot.sub = job, plans.JOBS[S.subOf(rec)]
    end
end

-- the slot's values for this member's main job now, onto the live store (what the slot does not hold stays as it is)
S.applyValues = function(player, rec, slot)
    local job = plans.JOBS[S.jobOf(rec)]
    if rec.kind == 'y' or job == nil then
        return
    end

    if type(slot.s) == 'table' and type(slot.s[job]) == 'table' then
        -- (review 2026-12-16) never Rest in fights: with plans the rows of the Defaults decide it, a plan load does not write it
        local values = {}
        for key, value in pairs(slot.s[job]) do
            values[key] = key ~= 'rest' and value or nil
        end

        S.write(player, rec.id, values)
    end

    local J = jobsModule()
    local value = type(slot.proles) == 'table' and S.roleValue(slot.proles[job]) or nil
    if
        J ~= nil and
        value ~= nil and
        player:getCharVar(J.roleVar(rec.id)) ~= value
    then
        player:setCharVar(J.roleVar(rec.id), value)
    end

    local getup = S.GETUP_VALUE[slot.getup or 'default'] or 0
    if player:getCharVar(string.format(S.GETUP, rec.id)) ~= getup then
        player:setCharVar(string.format(S.GETUP, rec.id), getup)
    end
end

-- the plan's values for the job a member now has, or (none kept for it yet) its values as they are, into the plan
-- (2026-12-16, soak) the support job is one of a main job's values, as its range and its gambit are: the job it leaves keeps
-- the support job it had (s[JOB].sub, 'none' for none), and a squadmate back on a job takes that job's again. Before, WHM/BLM
-- to BLM and back was WHM with no support job (!squad job drops a support job that is the new main job). A job the plan has no
-- support job for yet keeps what the release leaves it
S.followJob = function(player, rec, slot)
    local job = plans.JOBS[S.jobOf(rec)]
    local from = slot.job
    if job ~= nil and from ~= nil and from ~= job then
        slot.s = type(slot.s) == 'table' and slot.s or {}
        slot.s[from] = type(slot.s[from]) == 'table' and slot.s[from] or {}
        slot.s[from].sub = slot.sub or 'none'
    end

    if job ~= nil and type(slot.s) == 'table' and slot.s[job] ~= nil then
        S.applyValues(player, rec, slot)
        local kept = slot.s[job].sub
        local has = plans.JOBS[S.subOf(rec)] or 'none'
        -- (review) only when the main job changed: a support job the player sets on this job is never put back
        if rec.kind == 'm' and from ~= nil and from ~= job and kept ~= nil and kept ~= job and kept ~= has then
            S.quiet(player, 'sub', rec.slotArg, kept)
            rec.mate = S.mateRow(player, rec.mate.id) or rec.mate
        end
    end

    S.captureInto(player, rec, slot)
end

-- (2026-12-16, glue) the player's own party roles for its main job now, into the plan (plan.own.proles[JOB]); with
-- `apply` first the plan's for that job onto the player when it keeps one (the job changed since)
S.ownRoles = function(player, plan, apply)
    local J = jobsModule()
    local job = plans.JOBS[player:getMainJob()]
    if J == nil or job == nil then
        return
    end

    plan.own = type(plan.own) == 'table' and plan.own or {}
    plan.own.proles = type(plan.own.proles) == 'table' and plan.own.proles or {}
    local value = apply and S.roleValue(plan.own.proles[job]) or nil
    if value ~= nil and player:getCharVar(J.roleVar(nil)) ~= value then
        J.setRole(player, nil, value)
    end

    plan.own.proles[job] = S.roleLetters(player, nil, player:getMainJob())
    plan.own.job = job -- (not kept in the store: the job it was taken for this session)
end

-----------------------------------
-- The seams of alliance_plans.lua (plans.takeNow, plans.use)
-----------------------------------
-- a plan made now (General, new, a copy, a preset): each member's values into its slot; the Rule Set plans.recordSets or
-- the preset wrote into rs goes into gambits for its job. (2026-12-16, review) the jobs a slot names are the caller's: a
-- preset's job stays the plan's, its set is filed under that job, and the member's values are taken only for it
S.capture = function(player, plan)
    for party = 1, 3 do
        for _, slot in pairs(type(plan.slots) == 'table' and plan.slots[party] or {}) do
            -- (a preset's or a version 1 plan's Rule Set: for its own job, else the place's; what members run now
            -- plans.recordSets files by itself, under the job each is on)
            if slot.rs ~= nil then
                local key = type(slot.rs) == 'table' and slot.rs.job or slot.job or '-'
                slot.gambits = type(slot.gambits) == 'table' and slot.gambits or {}
                -- (2026-12-16, review) only into a job with no entry: an entry of the job is newer than an rs of before
                if slot.gambits[key] == nil then
                    slot.gambits[key] = slot.rs
                end

                slot.rs = nil
            end

            local rec = slot.name ~= nil and S.find(player, slot.name) or nil

            if rec ~= nil and rec.kind ~= 'y' then
                S.captureInto(player, rec, slot, true)
            end
        end
    end

    S.ownRoles(player, plan, false)
end

-- (2026-12-16, glue) a member new to the plan in use (party 1 mirrors who comes out, a line-up edit, a member called again
-- after it went home) starts with what it has: its values into its slot. Run on the event 'plan' (every change of the plan)
S.fillNew = function(player)
    if
        S.applying[player:getID()] or
        not plans.on(player) or
        xi.alliance.record(player) == nil
    then
        return
    end

    local plan = plans.working(player)
    local _, _, infoOf = plans.members(player)
    plans.syncSlots(plan, infoOf)
    -- (2026-12-16, review) only what the slot lacks for the member's main job now, field by field: a plan's own values (its set
    -- for that job, the gambits of its other jobs, an older plan's Rule Set) are never replaced
    for party = 1, 3 do
        for _, slot in pairs(plan.slots[party]) do
            local rec = slot.name ~= nil and S.find(player, slot.name) or nil
            local job = rec ~= nil and rec.kind ~= 'y' and plans.JOBS[S.jobOf(rec)] or nil
            if job ~= nil then
                S.fillJob(player, rec, slot, job)
            end
        end
    end
end

-- what a slot lacks for this member and main job, from what the member has now: its settings field by field, its party
-- roles, its jobs (a slot that names none) and the gambit it runs by its own choice (the player's set or Stock Alliance)
S.fillJob = function(player, rec, slot, job)
    local jobId = S.jobOf(rec)
    local now = S.read(player, rec.id)
    slot.s = type(slot.s) == 'table' and slot.s or {}
    slot.s[job] = type(slot.s[job]) == 'table' and slot.s[job] or {}
    for key, value in pairs(now) do
        if slot.s[job][key] == nil then
            slot.s[job][key] = value
        end
    end

    slot.proles = type(slot.proles) == 'table' and slot.proles or {}
    slot.proles[job] = slot.proles[job] or S.roleLetters(player, rec.id, jobId)
    if slot.job == nil then
        slot.job, slot.sub = job, plans.JOBS[S.subOf(rec)]
    end

    slot.gambits = type(slot.gambits) == 'table' and slot.gambits or {}
    if slot.gambits[job] ~= nil then
        return
    end

    local R = rulesetsModule()
    local num = R ~= nil and type(R.selectedNum) == 'function' and R.selectedNum(player, rec.id, jobId) or 0
    local set = num > 0 and type(R.resolve) == 'function' and R.resolve(player, rec.id, jobId, nil, true) or nil
    if R ~= nil and num == R.ALLIANCE_NUM then
        slot.gambits[job] = 'alliance'
    elseif set ~= nil and set.job == job then
        slot.gambits[job] = { num = set.num, hash = R.idHash(set.id), job = set.job, name = set.name }
    end
end

-- (2026-12-16, review) a plan too big to keep: what its squadmates keep for main jobs they do not have (no level in that
-- job: the settings, party roles and gambit of it) is dropped. The slot's own job and the job a member is on stay.
-- -> { 'Mira: RDM', ... } (what was dropped)
S.prune = function(player, plan)
    local dropped = {}
    for party = 1, 3 do
        for _, slot in pairs(type(plan.slots) == 'table' and plan.slots[party] or {}) do
            local rec = slot.name ~= nil and S.find(player, slot.name) or nil
            local jobs = rec ~= nil and rec.kind == 'm' and type(rec.mate.jobs) == 'table' and rec.mate.jobs or nil
            local gone = {}
            for _, list in ipairs(jobs ~= nil and { slot.s, slot.proles, slot.gambits } or {}) do
                for job in pairs(type(list) == 'table' and list or {}) do
                    local id = xi.job[job]
                    local held = id ~= nil and jobs[id] ~= nil and (tonumber(jobs[id].level) or 0) > 0
                    if
                        not held and
                        job ~= slot.job and
                        id ~= S.jobOf(rec)
                    then
                        gone[job] = true
                    end
                end
            end

            for job in pairs(gone) do
                for _, list in ipairs({ slot.s, slot.proles, slot.gambits }) do
                    if type(list) == 'table' then
                        list[job] = nil
                    end
                end

                dropped[#dropped + 1] = string.format('%s: %s', rec.shown, job)
            end
        end
    end

    table.sort(dropped)
    return dropped
end

-- A Venture edit sets both jobs on the card. The marker only identifies that pair.
-- It can never put an older choice back onto the card after an in-game job change.
local function takeVentureJobs(slot, mate, marker)
    local main, sub = tonumber(mate.mjob), tonumber(mate.sjob) or 0
    local job, support = plans.JOBS[main], plans.JOBS[sub]
    if job == nil or (sub ~= 0 and support == nil) or marker ~= main * 32 + sub then
        return false
    end

    if slot.job == job and slot.sub == support then
        return false
    end

    -- Remember the old support job as followJob does. Both new jobs were explicit.
    if slot.job ~= nil and slot.job ~= job then
        slot.s = slot.s or {}
        slot.s[slot.job] = slot.s[slot.job] or {}
        slot.s[slot.job].sub = slot.sub or 'none'
    end

    slot.job, slot.sub = job, support
    return true
end

-- The relay can change a card while its owner stays online. Read the markers
-- from the database together, since getCharVar can still hold the old value.
S.ventureJobs = function(player, squad)
    local record = xi.alliance.record(player)
    local plan = record and record.plan
    if not plan or not plan.slots or not plans.on(player) or S.applying[player:getID()] then
        return
    end

    local markers = player:getCharVarsWithPrefix('SQUAD_VJOB_')
    local changed = {}
    for _, mate in ipairs(squad) do
        local marker = markers[string.format('SQUAD_VJOB_%d', mate.id)]
        if marker ~= nil then
            local slot, previous
            local ok, err = pcall(function()
                -- A V2 recruit can be lined up under its body's name instead of its card's.
                local party, place = plans.slotOf(plan, string.lower(mate.name))
                local rec = nil
                slot = party and plan.slots[party][place]
                if not slot then
                    rec = S.forMate(player, mate)
                    slot = S.slotFor(plan, rec)
                end

                if slot then
                    previous = { job = slot.job, sub = slot.sub }
                    if takeVentureJobs(slot, mate, marker) then
                        rec = rec or S.forMate(player, mate)
                        S.applyValues(player, rec, slot)
                        S.lookSoon(player, rec)
                        S.push(player, rec)
                        changed[slot] = previous
                    end
                end
            end)
            if not ok then
                -- The next poll retries this pair. Other cards can still be saved now.
                if previous then
                    slot.job, slot.sub = previous.job, previous.sub
                end

                print(string.format('[ventures] Could not refresh card %d: %s', mate.id, tostring(err)))
            end
        end
    end

    if next(changed) then
        local ok, err = pcall(xi.alliance.touch, player)
        if not ok then
            for slot, previous in pairs(changed) do
                slot.job, slot.sub = previous.job, previous.sub
            end

            error(err, 0)
        end
    end
end

-- a plan put in use (load, new, log in): each member it names takes the plan's jobs (squadmates: their card, as
-- !squad job does) and the plan's values for that job; a bot player keeps its own jobs (flag x when they differ)
S.apply = function(player, plan, why)
    local id = player:getID()
    S.applying[id] = true
    local ok, err = pcall(function()
        for party = 1, 3 do
            for _, slot in pairs(type(plan.slots) == 'table' and plan.slots[party] or {}) do
                local rec = slot.name ~= nil and S.find(player, slot.name) or nil
                if rec ~= nil and rec.kind == 'm' then
                    local mateId = rec.mate.id
                    local changed = false
                    if why == 'log in' then
                        takeVentureJobs(slot, rec.mate, player:getCharVar(string.format('SQUAD_VJOB_%d', mateId)))
                    end

                    if slot.job ~= nil and slot.job ~= plans.JOBS[rec.mate.mjob] then
                        changed = S.quiet(player, 'job', rec.slotArg, slot.job)
                    end

                    rec.mate = S.mateRow(player, mateId) or rec.mate
                    local sub = plans.JOBS[rec.mate.sjob]
                    if slot.job == plans.JOBS[rec.mate.mjob] and slot.sub ~= sub then
                        changed = S.quiet(player, 'sub', rec.slotArg, slot.sub or 'none') or changed
                    end

                    rec.mate = S.mateRow(player, mateId) or rec.mate
                    -- (out now: it changes in seconds, or when its fight ends)
                    if changed then
                        S.lookSoon(player, rec)
                    end
                end

                if rec ~= nil and rec.kind ~= 'y' then
                    S.applyValues(player, rec, slot)
                end
            end
        end

        S.ownRoles(player, plan, true)
    end)

    S.applying[id] = nil
    if not ok then
        error(err, 0)
    end
end

-----------------------------------
-- A setter of the release changed something of a member (squad.lua's branches, R.command, COMMAND.getup, the Gambits
-- editor's party role): the plan in use keeps it, and the menu is told while it asked for the members
-----------------------------------
S.changed = function(player, who, field)
    local id = player:getID()
    S.hits[id] = (S.hits[id] or 0) + 1
    if S.applying[id] or not plans.on(player) then
        return
    end

    local rec = S.recordOf(player, who)
    if rec == nil then
        return
    end

    local plan = xi.alliance.record(player) ~= nil and plans.working(player) or nil
    local slot = plan ~= nil and S.slotFor(plan, rec) or nil
    -- (glue) the player's own party roles are kept in the plan too
    if plan ~= nil and rec.kind == 'y' and field == 'proles' then
        S.ownRoles(player, plan, false)
        xi.alliance.touch(player)
    end

    -- (2026-12-16, F5) with plans Rest in fights is a row of the Defaults: the member's own row says the value just set
    if field == 'rest' then
        S.restRow(player, rec)
    end

    if slot ~= nil and (field == 'job' or field == 'sub') then
        S.applying[id] = true
        plans.guard('a member\'s values for its new job', S.followJob, player, rec, slot)
        S.applying[id] = nil
    elseif slot ~= nil and field ~= 'gambit' then
        S.captureInto(player, rec, slot)
    end

    if slot ~= nil then
        xi.alliance.touch(player)
    end

    if field == 'job' and rec.kind == 'm' then
        S.lookSoon(player, rec)
    end

    S.push(player, rec)
end

-- (2026-12-17) "!squad autoattack <name> auto | melee | ranged | off" with plans (squad.lua). -> the answer
S.ATTACK_SAID = { [0] = 'attacks as its job does (RNG and COR shoot; WHM, BLM, BRD and SMN do neither; the others hit)',
    [3] = 'hits when it is in reach and does not shoot', [4] = 'shoots and does not hit', [5] = 'neither hits nor shoots (its other rules go on)' }
S.attack = function(player, who, word)
    local rec = S.recordOf(player, who)
    local value = S.VALUES.attack[word == 'default' and 'auto' or word]
    if rec == nil or rec.kind == 'y' or value == nil then
        local now = rec ~= nil and rec.kind ~= 'y' and S.attackShown(rec, S.read(player, rec.id).attack) or 0
        return string.format('%s %s. !squad autoattack <name> auto | melee | ranged | off', rec ~= nil and rec.shown or 'It', S.ATTACK_SAID[now])
    end

    if value == 1 then
        value = S.attackShown(rec, 1) -- ("on": Melee, for a Ranger and a Corsair Ranged)
    end

    player:setCharVar(string.format(S.VARS.attack, rec.id), value)
    S.changed(player, who, 'attack')
    return string.format('%s %s.', rec.shown, S.ATTACK_SAID[value])
end

-- (2026-12-17, the owner) "!squad position <name> any | behind | side | front" with plans: the row of the Defaults for that person, the
-- kind by its Range now; "normal" takes its rows out again. -> the answer
S.position = function(player, who, word)
    local rec = S.recordOf(player, who)
    local direction = S.VALUES.pos[word] ~= nil and word or nil
    if rec == nil or rec.kind == 'y' then
        return 'Where you stand yourself is yours to play.'
    elseif direction == nil then
        return '!squad position <name> any | behind | side | front: its own row in Plan > Defaults. normal: no row of its own. Stand back is an order: /p <name> away 15'
    end

    local kind = S.standsBack(player, rec) and 'rangedpos' or 'meleepos'
    local rows = plans.working(player).defaultCalls or {}
    for _, one in ipairs(direction == 'normal' and { 'meleepos', 'rangedpos' } or { kind }) do
        local call = direction == 'normal' and rows[plans.baseAt(one)] or string.format('%s %s', one, direction)
        local okR, why = pcall(plans.memberRow, player, rec.name, one, call)
        if not okR or why ~= nil then
            return string.sub(string.format('The plan\'s Defaults did not take it: %s.', tostring(why)), 1, plans.LINE)
        end
    end

    S.changed(player, who, 'pos')
    return direction == 'normal' and string.format('%s goes by the rows for everyone again.', rec.shown) or
        string.format('A row of the plan\'s Defaults: %s %s %s.', rec.name, kind, direction)
end

-- does this member stand back (its Range is not Melee)? out: as it plays; else by its Range, and by its job with Range auto
S.standsBack = function(player, rec)
    local okP, party = pcall(require, 'modules/custom/lua/bots_party')
    if rec.entity ~= nil and okP and type(party) == 'table' and type(party.stayBack) == 'function' then
        return party.stayBack(rec.entity) == true
    end

    return plans.backByRange(player:getCharVar(string.format(S.VARS.range, rec.id)), plans.JOBS[S.jobOf(rec)])
end

-- a member's Position as the release keeps it (SQUAD_POS_<id>), its Range and its job, by the name a plan keeps it under: what General
-- made now seeds its rows from
S.oldPosition = function(player, name)
    local rec = S.find(player, name)
    if rec == nil or rec.kind == 'y' then
        return 0, 0, nil
    end

    return player:getCharVar(string.format('SQUAD_POS_%d', rec.id)), player:getCharVar(string.format(S.VARS.range, rec.id)), plans.JOBS[S.jobOf(rec)]
end

-- (2026-12-16, F5) the member's Rest in fights (the release's char var, just set by !squad restfight) as its own row of the
-- plan's Defaults (alliance_plans.lua plans.memberRow); a refusal is said in chat (the release's answer stands)
S.restRow = function(player, rec)
    local calls = rawget(xi.alliance, 'calls')
    if type(calls) ~= 'table' or type(calls.check) ~= 'function' then
        return -- (the calls not loaded here: the char var is all there is, as in the release)
    end

    local value = player:getCharVar(string.format(S.VARS.rest, rec.id))
    local call = value > 0 and string.format('restfight %d', value) or 'restfight off'
    local okR, why = pcall(plans.memberRow, player, rec.name, 'restfight', call)
    if not okR or why ~= nil then
        plans.tell(player, string.sub(string.format('The plan\'s Defaults did not take it: %s.', tostring(why)), 1, plans.LINE))
    end
end

-- (review 2026-12-16) a squadmate deleted (new nil) or renamed with !squad rename, asked by squad.lua before it is done.
-- Deleted: the rows that name it, by every name it went by, go from every plan of the player's (plans.memberGone).
-- (2026-12-17) Renamed: a plan knows a member by its character's name. A squadmate with no character yet stands in the plans under
-- its card's name: they take the new one now. One that has its character keeps the character's name until its next log in
-- (squad_recruits.lua R.followRename, which tells the plans then); a plan that still has it under its card's name takes the
-- character's, so nothing names it by a name it has no more
S.mateRenamed = function(player, mate, new)
    if new == nil then
        local rec = S.forMate(player, mate)
        plans.memberGone(player, { rec.name, rec.alt or '' })
        return
    end

    local pid, R = player:getID(), recruits()
    local st = R ~= nil and type(R.loadState) == 'function' and type(R.of) == 'function' and R.loadState() or {}
    local bodyId, body = nil, nil
    for _, id in ipairs(next(st) ~= nil and R.of(pid) or {}) do
        if st[id] ~= nil and st[id].mate == mate.id then
            bodyId, body = id, tostring(st[id].name)
        end
    end

    local _, clashes = plans.characterRenamed(bodyId, mate.name, body or new, pid, true)
    if #clashes > 0 then
        plans.tell(player, string.sub(string.format('Another %s is in your plan %s already: %s keeps its place there under its old name. Take one of them out.',
            new, table.concat(clashes, ', '), mate.name), 1, plans.LINE))
    end
end

-- (review 2026-12-16) a member's own Rest in fights as the release keeps it (SQUAD_RESTFIGHT_<id>), by the name a plan keeps it
-- under: what General made now seeds its rows from. 0 for a name that is nobody's
S.restSetting = function(player, name)
    local rec = S.find(player, name)
    if rec == nil or rec.kind == 'y' then
        return 0
    end

    return player:getCharVar(string.format(S.VARS.rest, rec.id))
end

-- (2026-12-16, F5) the Rest in fights in force for a member, for its almb row: a member out by its calls (what the Defaults, a
-- tactic or an order gave it), any other by the Defaults' rows for it (alliance_calls.lua C.rowFor: its name, job, party and
-- roles); the char var without the calls. -> the MP %, 0 for off; and (review 2026-12-16) where it comes from: 'order' (an
-- order by hand or a tactic), or the row and its number
S.restInForce = function(player, rec, party)
    local calls = rawget(xi.alliance, 'calls')
    if type(calls) ~= 'table' or type(calls.rowFor) ~= 'function' then
        return player:getCharVar(string.format(S.VARS.rest, rec.id))
    end

    local now = rec.entity ~= nil and xi.alliance.call(rec.entity, 'restfight') or nil
    if now ~= nil and type(calls.ordered) == 'function' and calls.ordered(player, rec.entity, 'restfight') then
        return now, 'order'
    end

    local said, row, n = calls.rowFor(player, 'restfight', { entity = rec.entity, name = rec.name, jobId = S.jobOf(rec), party = party,
        id = rec.id })
    local value = tonumber(string.match(said or '', '^restfight (%d+)$')) or 0
    return now or value, row, n
end

-- (review 2026-12-16) !squad restfight <slot> with no value, with plans: the Rest in fights in force for that member and where
-- it comes from (its own row, a row for its job, role or party, the row for everyone, or an order or a tactic). -> the line, or
-- nil (no record of it)
S.restReport = function(player, who)
    local rec = S.recordOf(player, who)
    if rec == nil or rec.kind == 'y' then
        return nil
    end

    local plan = xi.alliance.record(player) ~= nil and plans.working(player) or nil
    local _, party = nil, nil
    if plan ~= nil then
        _, party = S.slotFor(plan, rec)
    end

    local value, row, n = S.restInForce(player, rec, party)
    local whose = 'no row says it'
    if row == 'order' then
        whose = 'an order or a tactic says so now'
    elseif row ~= nil then
        local okR, _, _, _, typed = pcall(xi.alliance.calls.rowKey, row)
        local named = okR and typed ~= nil and string.lower(typed) or ''
        if named == '' then
            whose = string.format('the row for everyone, row %d of the plan\'s Defaults', n)
        elseif named == rec.name or named == rec.alt then
            whose = string.format('a row of its own, row %d of the plan\'s Defaults', n)
        else
            whose = string.format('the row for %s, row %d of the plan\'s Defaults', named, n)
        end
    end

    return string.format('%s: rest in fights %s (%s). !squad restfight <slot> off | <10-100> gives it a row of its own.', rec.shown,
        value > 0 and string.format('below %d%% MP', value) or 'off', whose)
end

-- (2026-12-16, review) does a job change of this mate wait for the end of a fight now? A wait whose looks stopped (the timers
-- of the player went with a zone change) or that ran out of time is dropped here: no row keeps the mark, no later change waits
-- for it. -> true while it waits
S.waits = function(pid, mateId)
    local wait = S.waiting[pid] ~= nil and S.waiting[pid][mateId] or nil
    if wait == nil then
        return false
    end

    local now = GetSystemTime()
    if now - wait.seen > S.WAIT_STALE or now > wait.till then
        S.waiting[pid][mateId] = nil
        return false
    end

    return true
end

-- a squadmate whose card changed jobs while it is out: the look at its jobs now, or (in a fight) when the fight ends
S.lookSoon = function(player, rec)
    local R = recruits()
    if R == nil or type(R.lookNow) ~= 'function' then
        return
    end

    local body = S.bodyOf(player, rec.mate.id)
    local okE, engaged = false, false
    if body ~= nil then
        okE, engaged = pcall(body.isEngaged, body)
    end

    if not (okE and engaged) then
        plans.guard('the look at a squadmate\'s jobs', R.lookNow, player, rec.mate)
        return
    end

    local pid, mateId = player:getID(), rec.mate.id
    if S.waits(pid, mateId) then
        return
    end

    -- (a wait of its own: a later one, after a lost one, stops the looks of the one before)
    local wait = { seen = GetSystemTime(), till = GetSystemTime() + math.floor(S.FIGHT_POLL * S.FIGHT_MAX / 1000) }
    S.waiting[pid] = S.waiting[pid] or {}
    S.waiting[pid][mateId] = wait
    plans.tell(player, string.format('%s changes jobs when this fight ends.', rec.shown))
    local function look(p)
        if S.waiting[pid][mateId] ~= wait then
            return
        end

        wait.seen = GetSystemTime()
        local now = S.bodyOf(p, mateId)
        local okN, still = false, false
        if now ~= nil then
            okN, still = pcall(now.isEngaged, now)
        end

        if okN and still and wait.seen < wait.till then
            p:timer(S.FIGHT_POLL, look)
            return
        end

        S.waiting[pid][mateId] = nil
        local mate = S.mateRow(p, mateId)
        if mate ~= nil then
            plans.guard('the look at a squadmate\'s jobs after a fight', R.lookNow, p, mate)
        end

        S.push(p, S.forMate(p, mate or rec.mate))
    end

    player:timer(S.FIGHT_POLL, look)
end

-----------------------------------
-- The menu's lines (PROTOCOL-plans1.md 4.2)
-----------------------------------
-- 's' automatic, 'a' Stock Alliance, '<num>' a set of the player's: the plan's choice for the job, else its own
S.gambitWord = function(player, rec, slot, jobId)
    local ref = type(slot) == 'table' and type(slot.gambits) == 'table' and slot.gambits[plans.JOBS[jobId] or '-'] or nil
    if ref == 'alliance' then
        return 'a'
    elseif type(ref) == 'table' and ref.num ~= nil then
        return tostring(ref.num)
    elseif ref ~= nil then
        return 's'
    end

    local R = rulesetsModule()
    local num = R ~= nil and type(R.selectedNum) == 'function' and R.selectedNum(player, rec.id, jobId) or 0
    if num == (R and R.ALLIANCE_NUM or -1) then
        return 'a'
    end

    return num > 0 and tostring(num) or 's'
end

-- h at home, o out here, z out in another area, d down, l lined up for pt2 / pt3 before forming
S.stateOf = function(player, rec, party)
    local e = rec.entity
    if e == nil then
        local okF, formed = pcall(xi.alliance.formed, player)
        return (party > 1 and not (okF and formed)) and 'l' or 'h'
    end

    local okD, dead = pcall(e.isDead, e)
    if okD and dead then
        return 'd'
    end

    return e:getZoneID() == player:getZoneID() and 'o' or 'z'
end

-- the named roles it holds in the plan: m main tank, o off tank, h healer, s sleeper, t stunner
S.rolesOf = function(plan, rec)
    local out = {}
    local roles = type(plan) == 'table' and type(plan.roles) == 'table' and plan.roles or {}
    local names = { [rec.name or ''] = true, [rec.alt or ''] = true }
    for i, name in ipairs(roles.tanks or {}) do
        out[#out + 1] = names[name] and (i == 1 and 'm' or 'o') or nil
    end

    for key, letter in pairs({ healers = 'h', sleepers = 's', stunners = 't' }) do
        for _, name in ipairs(roles[key] or {}) do
            out[#out + 1] = names[name] and letter or nil
        end
    end

    table.sort(out, function(a, b)
        return string.find('mohst', a, 1, true) < string.find('mohst', b, 1, true)
    end)

    return #out > 0 and table.concat(out) or '-'
end

-- j its job change waits for a town, f for the end of a fight, x its job is not the plan's, o its jobs are its own (a bot)
S.flagsOf = function(player, rec, slot)
    local flags = {}
    local body = rec.entity
    if
        rec.kind == 'm' and
        body ~= nil and
        body:getMainJob() ~= rec.mate.mjob
    then
        flags[#flags + 1] = S.waits(player:getID(), rec.mate.id) and 'f' or 'j'
    end

    local job = plans.JOBS[S.jobOf(rec)]
    if
        type(slot) == 'table' and
        slot.job ~= nil and
        job ~= nil and
        slot.job ~= job
    then
        flags[#flags + 1] = 'x'
    end

    flags[#flags + 1] = rec.kind == 'b' and 'o' or nil
    return #flags > 0 and table.concat(flags) or '-'
end

-- (2026-12-17) Attack as the menu shows it: 0 by job, 3 melee, 4 ranged, 5 off; "on" and "off" of before (1, 2) as they are read now
-- (gambits_member.lua M.attackMode)
S.attackShown = function(rec, value)
    local okG, G = pcall(require, 'modules/custom/lua/gambits_member')
    if value ~= 1 and value ~= 2 then
        return value
    elseif not okG or type(G) ~= 'table' or type(G.attackMode) ~= 'function' then
        return value == 1 and 3 or 5
    end

    local shoots = rec.entity ~= nil and G.shootsByRule(rec.entity) or false
    return ({ melee = 3, ranged = 4, off = 5 })[G.attackMode(value, S.jobOf(rec), shoots).mode]
end

-- almb|<party>|<place>|<Name>|<kind>|<gid>|<state>|<JOB>|<lvl>|<SUB>|<slvl>|<gambit>|<range>|<attack>|<pos>|<rest>|<wait>|
-- <getup>|<proles>|<roles>|<flags>
S.line = function(player, plan, rec, slot, party, place)
    local jobId, subId = S.jobOf(rec), S.subOf(rec)
    local lvl, slvl = 0, 0
    if rec.entity ~= nil and (rec.kind ~= 'm' or rec.entity:getMainJob() == jobId) then
        lvl, slvl = rec.entity:getMainLvl(), rec.entity:getSubLvl()
    elseif rec.kind == 'm' and type(rec.mate.jobs) == 'table' then
        lvl = rec.mate.jobs[jobId] and rec.mate.jobs[jobId].level or 0
        slvl = rec.mate.jobs[subId] and math.min(rec.mate.jobs[subId].level, math.floor(lvl / 2)) or 0
    end

    local J = jobsModule()
    local byJob = J ~= nil and J.autoTargets(jobId) or ''
    -- (your own: squad_jobs.lua J.roleVar(nil), SQUAD_PROLE_ME)
    local ownId = rec.kind ~= 'y' and rec.id or nil
    local proles = string.format('%s/%s', S.roleLetters(player, ownId, jobId), byJob ~= '' and byJob or '-')

    local fields = { '-', '-', '-', '-', '-', '-' }
    if rec.kind ~= 'y' then
        local s = S.read(player, rec.id)
        local getup = S.GETUP_WORD[player:getCharVar(string.format(S.GETUP, rec.id))] or '-'
        -- (2026-12-16, F5) rest: the Rest in fights in force (a row of the Defaults with plans)
        local rest = plans.on(player) and S.restInForce(player, rec, party) or s.rest
        -- (2026-12-17) its Position is a row of the Defaults now: no value here
        fields = { s.range, S.attackShown(rec, s.attack), '-', rest, s.wait >= 0 and s.wait or 'j', getup }
    end

    local name = string.gsub(string.sub(tostring(rec.shown), 1, 15), '|', '/')
    local line = string.format('squadpanel:almb|%d|%d|%s|%s|%s|%s|%s|%d|%s|%d|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s', party, place, name, rec.kind,
        tostring(rec.gid), S.stateOf(player, rec, party), plans.JOBS[jobId] or '-', lvl or 0, plans.JOBS[subId] or '-', slvl or 0,
        S.gambitWord(player, rec, slot, jobId), tostring(fields[1]), tostring(fields[2]), tostring(fields[3]), tostring(fields[4]),
        tostring(fields[5]), fields[6], proles, S.rolesOf(plan, rec), S.flagsOf(player, rec, slot))
    -- (2026-12-16, glue) the last field: where it is (alliance_form.lua F.rowState: out, leaving, coming, wait-mount | town |
    -- venture, home, cannot:<why>); a long why is cut to fit the line, never the row
    local state = S.rowState(player, rec)
    if #line + 1 + #state > plans.LINE then
        state = string.sub(state, 1, math.max(plans.LINE - #line - 1, 7))
    end

    return string.format('%s|%s', line, state)
end

-- the member's row state (alliance_form.lua F.rowState) by the name the plan keeps it under and its character's id (a
-- squadmate at home: its recruit character); 'out' for the player and without the line-up file
S.rowState = function(player, rec)
    local form = rawget(xi.alliance, 'form')
    if
        rec.kind == 'y' or
        type(form) ~= 'table' or
        type(form.rowState) ~= 'function'
    then
        return 'out'
    end

    local id = rec.entity ~= nil and rec.entity:getID() or nil
    if id == nil and rec.kind == 'b' then
        id = rec.id
    elseif id == nil and type(form.find) == 'function' then
        local okF, who = pcall(form.find, player, rec.name)
        id = okF and type(who) == 'table' and who.id or nil
    end

    local ok, state = pcall(form.rowState, player, rec.name, id)
    return ok and type(state) == 'string' and string.gsub(state, '|', '/') or 'out'
end

-- every member of the plan in use and every member out, in party order: { { rec, slot, party, place }, ... } (you first)
S.rows = function(player)
    local c = xi.alliance.record(player)
    local plan = c ~= nil and plans.working(player) or plans.blank(player)
    local _, _, infoOf = plans.members(player)
    plans.syncSlots(plan, infoOf)
    local rows, seen = { { rec = S.forEntity(player, player), party = 1, place = 1 } }, {}
    seen[lowerName(player)] = true
    -- (glue) the player changed jobs since the plan last kept its own party roles: the plan's for the new job (or the roles
    -- as they are, into the plan)
    local ownJob = type(plan.own) == 'table' and plan.own.job or nil
    if
        c ~= nil and
        plans.on(player) and
        not S.applying[player:getID()] and
        ownJob ~= plans.JOBS[player:getMainJob()]
    then
        S.ownRoles(player, plan, true)
        xi.alliance.touch(player)
    end

    for party = 1, 3 do
        for place = 1, plans.PARTY_ROOM[party] do
            local slot = plan.slots[party][place]
            local rec = slot ~= nil and slot.name ~= nil and not seen[slot.name] and S.find(player, slot.name) or nil
            if rec ~= nil and not seen[rec.name] then
                seen[rec.name], seen[slot.name] = true, true
                if rec.kind == 'b' and rec.entity ~= nil and slot ~= nil then
                    S.botJobFollow(player, rec, slot)
                end

                rows[#rows + 1] = { rec = rec, slot = slot, party = party, place = party == 1 and place + 1 or place }
            end
        end
    end

    -- (out, and not in the plan's line-up: in its party, after the others; (2026-12-16, review) not one that found no free
    -- place in the plan: alliance_form.lua F.outsidePlan)
    local ok, all = pcall(xi.alliance.all, player)
    local form = rawget(xi.alliance, 'form')
    local asks = type(form) == 'table' and type(form.outsidePlan) == 'function'
    for _, member in ipairs(ok and type(all) == 'table' and all or {}) do
        local outside = asks and form.outsidePlan(player, member:getName())
        local rec = not seen[lowerName(member)] and not outside and S.forEntity(player, member) or nil
        if rec ~= nil and not seen[rec.name] then
            seen[rec.name] = true
            local party = xi.alliance.partyOf(member) or 1
            local place = 0
            for _, row in ipairs(rows) do
                place = row.party == party and math.max(place, row.place) or place
            end

            rows[#rows + 1] = { rec = rec, party = party, place = math.min(place + 1, 6) }
        end
    end

    table.sort(rows, function(a, b)
        if a.party ~= b.party then
            return a.party < b.party
        end

        return a.place < b.place
    end)

    return rows, plan
end

-- a bot player in the plan that changed jobs (its own choice, or a !botjob request done): the plan's values for its new job
S.botJobFollow = function(player, rec, slot)
    local job = plans.JOBS[S.jobOf(rec)]
    if job == nil or slot.job == job or not plans.on(player) or S.applying[player:getID()] then
        return
    end

    S.applying[player:getID()] = true
    plans.guard('a bot player\'s values for its new job', S.followJob, player, rec, slot)
    S.applying[player:getID()] = nil
    xi.alliance.touch(player)
end

-- (2026-12-16, glue) a bot player's own jobs for the menu's job pop-up (only jobs it levelled itself can be asked through
-- !botjob): almj|<Name>|<sub jobs unlocked 1/0>|<part>/<parts>|<JOB><level>,... highest first, S.BOT_JOBS_LINE jobs a line.
-- Only for a bot player that is out (its jobs are read from the live character, bot_job_request.lua xi.botJob.describe)
S.BOT_JOBS_LINE = 9
S.sayBotJobs = function(player, rec)
    local api = rawget(xi, 'botJob')
    if
        rec.kind ~= 'b' or
        rec.entity == nil or
        type(api) ~= 'table' or
        type(api.describe) ~= 'function'
    then
        return
    end

    local ok, jobs, _, subOk = pcall(api.describe, rec.entity)
    if not ok or type(jobs) ~= 'table' or #jobs == 0 then
        return
    end

    local name = string.gsub(string.sub(tostring(rec.shown), 1, 15), '|', '/')
    local parts = math.ceil(#jobs / S.BOT_JOBS_LINE)
    for part = 1, parts do
        local list = {}
        for i = (part - 1) * S.BOT_JOBS_LINE + 1, math.min(part * S.BOT_JOBS_LINE, #jobs) do
            list[#list + 1] = string.format('%s%d', tostring(jobs[i].name), tonumber(jobs[i].level) or 0)
        end

        plans.tell(player, string.format('squadpanel:almj|%s|%d|%d/%d|%s', name, subOk and 1 or 0, part, parts, table.concat(list, ',')))
    end
end

-- this member's almb line, to a menu that asked for the members in the last minute
S.push = function(player, rec)
    local due = S.watch[player:getID()]
    if due == nil or GetSystemTime() > due then
        return
    end

    S.sayRow(player, rec)
end

-- (2026-12-16, glue) after a line-up edit (alliance_form.lua: add, move, kick, clear, parties, home): every row, as the
-- members answer has them (rows a removed member no longer has go with alok|members), to a menu that asked in the last minute
S.pushAll = function(player)
    local due = S.watch[player:getID()]
    if due == nil or GetSystemTime() > due then
        return
    end

    S.ui(player)
    S.watch[player:getID()] = due -- (a push does not make the menu's ask longer)
end

-- this member's almb line now (its row in the plan's order: party and place)
S.sayRow = function(player, rec)
    local rows, plan = S.rows(player)
    for _, row in ipairs(rows) do
        if
            row.rec.name == rec.name or
            (row.rec.kind == 'y' and rec.kind == 'y')
        then
            plans.tell(player, S.line(player, plan, row.rec, row.slot, row.party, row.place))
            S.sayBotJobs(player, row.rec)
            return true
        end
    end

    return false
end

-- !squad plan ui members: an almb line per member, the player's Rule Sets of their jobs (algs), who can be added (alav)
S.ui = function(player)
    S.watch[player:getID()] = GetSystemTime() + S.WATCH_SECS
    local rows, plan = S.rows(player)
    local jobs, listed = {}, {}
    -- (2026-12-16, review) a whole answer starts with almbs|<rows> and ends with alok|members|<rows>; a single row pushed after
    -- a change (S.sayRow) has neither, so the menu tells the two apart
    plans.tell(player, string.format('squadpanel:almbs|%d', #rows))
    for _, row in ipairs(rows) do
        plans.tell(player, S.line(player, plan, row.rec, row.slot, row.party, row.place))
        S.sayBotJobs(player, row.rec)
        local job = plans.JOBS[S.jobOf(row.rec)]
        if job ~= nil and not listed[job] then
            jobs[#jobs + 1] = job
            listed[job] = true
        end
    end

    local R = rulesetsModule()
    local list = R ~= nil and type(R.load) == 'function' and R.load().list or {}
    for _, job in ipairs(jobs) do
        local sets = {}
        for _, set in ipairs(list) do
            sets[#sets + 1] = set.job == job and set or nil
        end

        table.sort(sets, function(a, b)
            return a.num < b.num
        end)

        for _, set in ipairs(sets) do
            plans.tell(player, string.format('squadpanel:algs|%s|%d|%s', job, set.num, (string.gsub(string.sub(tostring(set.name), 1, 40), '|', '/'))))
        end
    end

    S.sayAddable(player, plan)
    plans.ok(player, 'members', #rows)
end

-- alav lines: who could be added and is not in the plan (alliance_form.lua F.roster, as the plan's ui answer says them)
S.sayAddable = function(player, plan)
    local form = rawget(xi.alliance, 'form')
    if type(form) ~= 'table' or type(form.roster) ~= 'function' then
        return
    end

    local okR, roster = pcall(form.roster, player)
    for _, e in ipairs(okR and type(roster) == 'table' and roster or {}) do
        if e.party == nil and not e.theirs and plans.slotOf(plan, e.name) == nil then
            local state = e.body == nil and 0 or (e.body:getZoneID() == player:getZoneID() and 1 or 2)
            plans.tell(player, string.format('squadpanel:alav|%s|%s|%d|%d|%s', e.show, plans.JOBS[e.job] or '-', e.level or 0, state,
                tostring(e.kind or 'bot')))
        end
    end
end

-----------------------------------
-- The commands
-----------------------------------
-- runs a release word for the player without its answer in chat. -> true when the word changed something (its branch
-- told S.changed), the lines it would have said
S.quiet = function(player, action, ...)
    local id = player:getID()
    local before = S.hits[id] or 0
    local said = {}
    local prev = xi.squad.panelTake
    xi.squad.panelTake = function(p, msg)
        if p == player and not string.find(tostring(msg), '^squadpanel:') then
            said[#said + 1] = msg
            return true
        end

        return prev ~= nil and prev(p, msg) or false
    end

    local ok, err = pcall(xi.squad.command, player, action, ...)
    xi.squad.panelTake = prev
    if not ok then
        print(string.format('[alliance] members: !squad %s for %s: %s', tostring(action), player:getName(), tostring(err)))
        said[#said + 1] = 'That did not work.'
    end

    return (S.hits[id] or 0) > before, said
end

-- (2026-12-16, glue) the words a !squad command carries after "plan member <Name>" (the game passes ten words): more than
-- these are refused, the whole command, so a field cut off is never taken for done (squad.lua passes one word more to see it)
S.FIELD_WORDS = 7

-- the words after the member's name: { { field, value }, ... } in the order they are done, or nil and why
S.pairsOf = function(words, from)
    local list, i = {}, from
    if words[from + S.FIELD_WORDS] ~= nil then
        return nil, 'too many fields in one command'
    end

    while words[i] ~= nil do
        local field, value = string.match(tostring(words[i]), '^(%a+)=(.+)$')
        if field == nil then
            field, value = tostring(words[i]), words[i + 1]
            i = i + 1
        end

        field = string.lower(field)
        if S.ORDER[field] ~= nil and value == nil then
            return nil, string.format('the value of %s is missing', field)
        elseif S.ORDER[field] == nil then
            return nil, string.format('%s is no field of a member (range, attack, pos, rest, wait, getup, job, sub, gambit)', field)
        end

        list[#list + 1] = { field, string.lower(tostring(value)) }
        i = i + 1
    end

    table.sort(list, function(a, b)
        return S.ORDER[a[1]] < S.ORDER[b[1]]
    end)

    return list
end

-- a value the setter takes for a field, or why not
S.valueProblem = function(field, value)
    local n = tonumber(value)
    if S.VALUES[field] ~= nil and S.VALUES[field][value] == nil then
        local words = {}
        for word in pairs(S.VALUES[field]) do
            words[#words + 1] = word
        end

        table.sort(words)
        return string.format('%s takes %s', field, table.concat(words, ', '))
    elseif field == 'rest' and value ~= 'off' and (n == nil or n < 10 or n > 100) then
        return 'rest takes off or 10-100 (MP %)'
    elseif field == 'wait' and value ~= 'job' and (n == nil or n < 0 or n > 10) then
        return 'wait takes job or 0-10 (seconds)'
    elseif field == 'gambit' and value ~= 'auto' and value ~= 'alliance' and n == nil then
        return 'gambit takes auto, alliance or the number of a Rule Set'
    end

    return nil
end

-- a bot player's jobs: asked through !botjob's request (bot_job_request.lua), as the player could ask it
S.askBotJob = function(player, rec, main, sub)
    local api = rawget(xi, 'botJob')
    if
        type(api) ~= 'table' or
        type(api.request) ~= 'function' or
        type(api.parseJob) ~= 'function'
    then
        return false, 'Bot players cannot be asked to change jobs on this server.'
    elseif rec.entity == nil then
        return false, string.format('%s is not out: its jobs can be asked while it is with you.', rec.shown)
    end

    local mainId = api.parseJob(main or plans.JOBS[rec.entity:getMainJob()])
    local subId = sub ~= nil and sub ~= 'none' and api.parseJob(sub) or nil
    if mainId == nil or (sub ~= nil and sub ~= 'none' and subId == nil) then
        return false, string.format('%s cannot be asked for that job.', rec.shown)
    end

    local ok, _, lines = api.request(player, rec.entity, mainId, subId)
    for _, line in ipairs(ok and type(lines) == 'table' and lines or {}) do
        plans.tell(player, string.format('[BotJob] %s', tostring(line)))
    end

    return ok, not ok and type(lines) == 'table' and tostring(lines[1]) or nil
end

-- one field of one member, through the release's word. -> true, or false and why
S.setField = function(player, rec, field, value, pairsDone)
    if rec.kind == 'y' and field ~= 'gambit' then
        return false, 'Your own settings are yours to play: only your gambit is set here.'
    end

    local problem = S.valueProblem(field, value)
    if problem ~= nil then
        return false, problem
    end

    if rec.kind == 'b' and (field == 'job' or field == 'sub') then
        if field == 'sub' and pairsDone.job then
            return true
        end

        return S.askBotJob(player, rec, field == 'job' and string.upper(value) or nil, pairsDone.sub or (field == 'sub' and value or nil))
    end

    local args = { rec.slotArg, value }
    if field == 'gambit' then
        args[2] = value == 'auto' and 'off' or value
    elseif field == 'getup' then
        args = { rec.name, value == 'default' and 'squad' or value }
    elseif field == 'job' or field == 'sub' then
        args[2] = string.upper(value)
    end

    local done, said = S.quiet(player, S.WORD[field], unpack(args))
    if done then
        return true
    end

    return false, said[#said] or 'Nothing was changed.'
end

-- !squad plan member <Name> <field> <value> [...]
S.member = function(player, words)
    local rec, why = S.find(player, words[2])
    if rec == nil then
        plans.no(player, 'member', words[2], '-', why or 'Nobody was named.')
        return
    end

    local list, problem = S.pairsOf(words, 3)
    if list == nil or #list == 0 then
        plans.no(player, 'member', rec.shown, '-', problem or '!squad plan member <Name> <field> <value> [<field> <value> ...]')
        return
    end

    local seen, done = {}, {}
    for _, pair in ipairs(list) do
        seen[pair[1]] = pair[2]
    end

    for _, pair in ipairs(list) do
        local ok, whyNot = S.setField(player, rec, pair[1], pair[2], seen)
        if ok then
            local job = pair[1] == 'job' or (pair[1] == 'sub' and pair[2] ~= 'none')
            done[#done + 1] = string.format('%s %s', pair[1], job and string.upper(pair[2]) or pair[2])
        else
            plans.no(player, 'member', rec.shown, pair[1], whyNot)
        end

        rec = S.find(player, rec.name) or rec
    end

    S.sayRow(player, rec)
    if #done > 0 then
        -- (2026-12-16, soak) one line to read: the command typed in chat answered only the menu's lines. (review) Not while
        -- a menu shows the members (it asked in the last minute, S.watch): its row shows the change, as before
        local due = S.watch[player:getID()]
        if due == nil or GetSystemTime() > due then
            plans.tell(player, string.format('%s: %s.', rec.shown, table.concat(done, ', ')))
        end

        plans.ok(player, 'member', 1)
    end
end

-- !squad plan role <Name|me> <tank|melee|mage|ranged|healer|auto>[,...]: its party roles for its main job (the Gambits
-- editor's prs writes the same store)
S.role = function(player, words)
    local J = jobsModule()
    local rec, why = S.find(player, words[2])
    if J == nil then
        plans.no(player, 'role', words[2], 'proles', 'Party roles are not available on this server.')
        return
    elseif rec == nil then
        plans.no(player, 'role', words[2], 'proles', why or 'Nobody was named.')
        return
    end

    local given = {}
    for i = 3, #words do
        given[#given + 1] = words[i]
    end

    local value = #given > 0 and J.parseRoles(given) or nil
    if value == nil then
        plans.no(player, 'role', rec.shown, 'proles', '!squad plan role <Name|me> tank | melee | mage | ranged | healer | auto  (one or more: tank,mage)')
        return
    end

    local target = nil
    if rec.kind == 'm' then
        target = rec.mate
    elseif rec.kind == 'b' then
        target = { id = rec.id, bot = true, entity = rec.entity, name = rec.shown }
    end

    J.setRole(player, target, value)
    S.changed(player, rec, 'proles')
    if not S.sayRow(player, rec) then
        plans.tell(player, string.format('%s counts as %s for Rule Sets now.', rec.shown, J.roleName(value)))
    end

    plans.ok(player, 'role', 1)
end

-- (the commands of this file in '!squad plan', after alliance_plans.lua's checks: plans.COMMANDS)
plans.COMMANDS = type(plans.COMMANDS) == 'table' and plans.COMMANDS or {}
plans.COMMANDS.member = S.member
plans.COMMANDS.role = S.role
plans.UI = type(plans.UI) == 'table' and plans.UI or {}
plans.UI.members = S.ui

if type(xi.alliance.listen) == 'function' then
    xi.alliance.listen('plan', function(controller)
        if controller ~= nil then
            plans.guard('the values of members new to the plan', S.fillNew, controller)
        end
    end, 'memberSettings')
end

xi.alliance.memberSettings = S

return S
