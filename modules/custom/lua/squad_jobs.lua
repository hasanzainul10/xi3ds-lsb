-----------------------------------
-- Squad: the Gambits job expansion (2026-11-21). Required by squad.lua (not listed in init.txt).
--
-- Gambits (the mate's chosen Rule Set) decides WHAT a mate does; the squad keeps doing HOW it moves, positions and
-- looks after its pet. This file connects the two for the jobs that need it:
--  - J.analyse(mob, rules): what a mate's chosen Rule Set asks for, set on the mate for the engine
--    (gambits_container.cpp, battle_entity.cpp) and for the squad's own loops:
--      SQUAD_SATA_MANAGED  the rules use Sneak Attack / Trick Attack: the engine only requests them until the squad
--                          has moved the thief into place (J.thiefManaged); without such rules squadThiefTick decides
--                          on its own, as before
--      SQUAD_SATA_WSHOLD   such a rule needs TP (TP_GTE): the weapon skill may wait a moment for it (HoldWeaponSkill)
--      SQUAD_SONG_ROLES    the rules sing songs for party roles (TANK, MELEE, CASTER, RANGED targets): each song
--                          reaches only those roles (xi.squad.songRecipient); songs for PARTY/SELF reach everyone
--      SQUAD_ROLL_ROLES    (2026-11-30) the same for a Corsair's Phantom Rolls and their Double-Up (xi.squad.rollRecipient);
--                          the Corsair always keeps its own roll
--  - J.applyRoles(mob): the party roles set with !squad partyrole <slot|name|me>, on the mates and on you, for the engine's TANK,
--    MELEE, CASTER and RANGED targets (local var SQUAD_ROLE; 0 = by main job, as before)
--  - J.setRole(player, mate, role): the one setter of a party role (!squad partyrole and the Gambits editor's !gsq prs):
--    stored in the char var, and set at once on you or on the mate when it is out (J.ownTrust: only your own trust)
--  - J.petCare(mob, pet, now): a Beastmaster's pet follows its master's target; a Dragoon uses Spirit Link when its
--    wyvern is badly hurt (only when the mate's Rule Set does not use Spirit Link itself)
-- Everything here needs the job expansion's xi_map (squad.cpp registers SquadJobExpansionEngine); without it, nothing is
-- set and every mate behaves as before.
-----------------------------------
local J = {}

-- (2026-12-03, Discord Zariyah / Kupo Nut) healer: the fifth role (one role: 5; bit 16 of the mask), White Mage by job
J.ROLE      = { auto = 0, tank = 1, melee = 2, mage = 3, caster = 3, ranged = 4, healer = 5, heal = 5 }
J.ROLE_NAME = { [0] = 'by job', 'tank', 'melee', 'mage', 'ranged', 'healer' }
J.TARGET_ROLE = { TANK = 1, MELEE = 2, CASTER = 3, RANGED = 4, HEALER = 5 }

J.SA, J.TA = 44, 76          -- xi.ja.SNEAK_ATTACK, xi.ja.TRICK_ATTACK (ability.h)
J.REQUEST_SECS = 8           -- a Sneak/Trick Attack request the squad could not place in time is cancelled ...
J.BACKOFF_SECS = 10          -- ... and new requests are refused for this long (no endless retries)
J.SPIRIT_LINK_SECS = 5       -- at most one Spirit Link try this often

J.songs = {}                 -- [bard entity id] = { fam = { [song family id] = entry }, spell = { [spell id] = entry } },
                             -- entry = { all = bool, roles = { [role] = true } (single-role rules), filters = { { inc =
                             -- { [role] = true }, exc = { [role] = true } } (0.3.3: rules with include / exclude roles) } }
                             -- (spell: rules naming that one song)
J.uses  = {}                 -- [mate entity id] = { [job ability name] = true } (the abilities its Rule Set uses)
J.rolls = {}                 -- (2026-11-30) [Corsair entity id] = { [roll ability id] = entry } (entry as for the songs)

function J.engine2()
    return type(rawget(_G, 'SquadJobExpansionEngine')) == 'function'
end

-- (2026-12-01, the owner) a member's roles, as the engine reads them (squad_party_role.h): ONE role per main job (PLD/RUN
-- tank; WHM BLM RDM BRD SMN BLU SCH GEO mage; RNG/COR ranged; every other job melee), or the roles set for it: SQUAD_ROLE
-- 1-4 one role (as before), 16 + mask several (mask bits 1 tank, 2 melee, 4 mage, 8 ranged; 16 alone = by job).
J.ROLE_BIT   = { 1, 2, 4, 8, 16 }    -- role 1-5 -> its bit (5 healer, 2026-12-03)
J.MULTI_BASE = 16
J.ALL_ROLES  = 31                    -- every role bit (16 + 31 = 47 the highest stored value)
local MAGE_JOB = { [3] = true, [4] = true, [5] = true, [10] = true, [15] = true, [16] = true, [20] = true, [21] = true }

function J.jobRoleBit(jobId)
    local job = tonumber(jobId) or 0
    if job == 7 or job == 22 then
        return 1
    elseif job == 3 then
        return 4 + 16 -- (2026-12-03) White Mage: mage, as before, and healer
    elseif MAGE_JOB[job] then
        return 4
    elseif job == 11 or job == 17 then
        return 8
    end

    return (job >= 1 and job <= 22) and 2 or 0
end

-- the role bits of a stored SQUAD_ROLE (0-5, 16-47) and a main job
function J.rolesMask(stored, jobId)
    stored = tonumber(stored) or 0
    if stored > J.MULTI_BASE and stored <= J.MULTI_BASE + J.ALL_ROLES then
        return stored - J.MULTI_BASE
    end

    return J.ROLE_BIT[stored] or J.jobRoleBit(jobId)
end

-- a value SQUAD_ROLE may hold: 0 by job, 1-5 one role, 17-47 several (16 + mask)
function J.validRole(value)
    value = tonumber(value)
    return value ~= nil and value == math.floor(value) and ((value >= 0 and value <= 5) or (value > J.MULTI_BASE and value <= J.MULTI_BASE + J.ALL_ROLES))
end

-- the stored value for a set of role bits: one role as 1-4 (what an older menu and server read), several as 16 + mask
function J.roleValue(mask)
    mask = tonumber(mask) or 0
    if mask <= 0 then
        return 0
    end

    for role, bit in ipairs(J.ROLE_BIT) do
        if mask == bit then
            return role
        end
    end

    return J.MULTI_BASE + mask
end

-- is this member of that role (1 tank, 2 melee, 3 caster, 4 ranged)? A role set for it decides; else the main job
function J.inRole(member, role)
    local bit = J.ROLE_BIT[role]
    return bit ~= nil and J.hasBit(J.rolesMask(member:getLocalVar('SQUAD_ROLE'), member:getMainJob()), bit)
end

-- (no bit library in every Lua the server and the tests run)
function J.hasBit(mask, bit)
    return (math.floor(mask / bit) % 2) == 1
end

-- the buff songs (xi.magic.spellFamily names); enfeebling songs (Elegy, Requiem, Lullaby) go to the enemy and are never filtered
J.SONG_FAMILIES = { 'VALOR_MINUET', 'MARCH', 'KNIGHTS_MINNE', 'ARMYS_PAEON', 'MAGES_BALLAD', 'MADRIGAL', 'PRELUDE', 'MAMBO',
                    'OPERETTA', 'STR_ETUDE', 'DEX_ETUDE', 'VIT_ETUDE', 'AGI_ETUDE', 'INT_ETUDE', 'MND_ETUDE', 'CHR_ETUDE',
                    'FIRE_CAROL', 'ICE_CAROL', 'WIND_CAROL', 'EARTH_CAROL', 'LIGHTNING_CAROL', 'WATER_CAROL', 'LIGHT_CAROL',
                    'DARK_CAROL' }

local function familyIds()
    local fam = xi and xi.magic and xi.magic.spellFamily
    local out = {}
    if type(fam) == 'table' then
        for _, name in ipairs(J.SONG_FAMILIES) do
            if fam[name] ~= nil then
                out[fam[name]] = true
            end
        end
    end

    return out
end

-- the spell family of a rule's action, or nil
local function actionFamily(action)
    if type(action) ~= 'table' then
        return nil
    end

    if action[1] == 'family' then
        local fam = xi and xi.magic and xi.magic.spellFamily
        return type(fam) == 'table' and fam[action[2]] or nil
    elseif action[1] == 'spell' then
        local ids = xi and xi.magic and xi.magic.spell
        local id = type(ids) == 'table' and ids[action[2]] or nil
        local get = rawget(_G, 'GetSpell')
        if id and type(get) == 'function' then
            local ok, s = pcall(get, id)
            if ok and s then
                local okF, f = pcall(function() return s:getSpellFamily() end)
                return okF and f or nil
            end
        end
    end

    return nil
end
J.actionFamily = actionFamily

local function hasTpCondition(rule)
    -- (F22) every condition of the rule, old shape (cond / cond2) or new (conds)
    local list = type(rule.conds) == 'table' and rule.conds or { rule.cond, rule.cond2 }
    for _, c in pairs(list) do
        if type(c) == 'table' and c[1] == 'TP_GTE' then
            return true
        end
    end

    return false
end

-- (2026-12-06, Discord: blitz, with his patch) true unless the rule can never fire at this level: below its Level, or a
-- Self level condition (LVL_LT / LVL_GTE of the mate itself) that is false at this level. Every other condition counts as
-- "may be true". An And group fails only when each of its Or alternatives is such a known-false level condition.
-- applyRules already leaves out a rule below its Level; the filters below (songs, rolls, SA/TA, Spirit Link) did not,
-- so a "Lv < 29 -> Minuet to melee" rule kept sending Minuet to the melee after level 29.
function J.levelEligible(rule, level)
    if level < (tonumber(rule.level) or 0) then
        return false
    end

    local list = rule.conds
    if type(list) ~= 'table' then
        list = rule.cond ~= nil and { rule.cond, rule.cond2 } or {}
    end

    local groupPossible = true
    for i, c in ipairs(list) do
        local possible = true
        if type(c) == 'table' and (c.of == 'SELF' or
            (rule.target == 'SELF' and (c.of == nil or c.of == 'TARGET'))) then
            local threshold = tonumber(c[2])
            if threshold ~= nil then
                if c[1] == 'LVL_LT' then
                    possible = level < threshold
                elseif c[1] == 'LVL_GTE' then
                    possible = level >= threshold
                end
            end
        end

        if i > 1 and type(c) == 'table' and c.orPrev == true then
            groupPossible = groupPossible or possible
        else
            if not groupPossible then
                return false
            end

            groupPossible = possible
        end
    end

    return groupPossible
end

-- What the chosen Rule Set (rules, or nil for none) asks for; sets the mate's local vars. Called when a mate is called.
function J.analyse(mob, rules)
    local id = mob:getID()
    J.songs[id], J.uses[id] = nil, nil
    mob:setLocalVar('SQUAD_SATA_MANAGED', 0)
    mob:setLocalVar('SQUAD_SATA_WSHOLD', 0)
    mob:setLocalVar('SQUAD_SONG_ROLES', 0)
    mob:setLocalVar('SQUAD_ROLL_ROLES', 0)
    J.rolls[id] = nil
    for _, k in ipairs({ 'SQUAD_SATA_REQ', 'SQUAD_SATA_REQ_AT', 'SQUAD_SATA_READY', 'SQUAD_SATA_TGT', 'SQUAD_SATA_BLOCK',
                         'SQUAD_WS_HOLD_UNTIL' }) do
        mob:setLocalVar(k, 0)
    end

    if type(rules) ~= 'table' or not J.engine2() then
        return
    end

    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    if okR and type(R) == 'table' and type(R.expandRules) == 'function' then
        rules = R.expandRules(rules) -- (2026-12-12: Sneak + Trick Attack with a weapon skill as one rule)
    end

    local uses, songs, songIds, limited = {}, { fam = {}, spell = {} }, familyIds(), false
    local rolls, rollsLimited = {}, false
    local managed, hold = false, false
    local okT, isThief = pcall(function() return mob:getMainJob() == 6 or mob:getSubJob() == 6 end)
    isThief = (not okT) or isThief == true -- (a caller that cannot say its jobs: as before, the rule decides)
    local okL, level = pcall(function() return mob:getMainLvl() end)
    level = okL and tonumber(level) or 99
    for _, rule in ipairs(rules) do
        if type(rule) == 'table' and rule.on ~= false and type(rule.action) == 'table' and J.levelEligible(rule, level) then
            if rule.action[1] == 'ja' and type(rule.action[2]) == 'string' then
                uses[rule.action[2]] = true
                -- (2026-11-30, squad Corsair Gambits) as the songs below: a roll rule for party roles gives that roll only to
                -- them (xi.squad.rollRecipient); a roll rule for Self / Party reaches everyone, as always
                local rollId = J.rollId(rule.action[2])
                if rollId then
                    local entry = rolls[rollId] or { all = false, roles = {}, filters = {} }
                    rolls[rollId] = entry
                    if J.addRoles(entry, rule) then
                        rollsLimited = true
                    end
                end
                -- (2026-12-08) only for a Thief by main or sub job: the Stock sets of the melee jobs hold the two rows for a
                -- /THF, and a mate without that sub job never gets them (they are left out when it is called)
                if (rule.action[2] == 'SNEAK_ATTACK' or rule.action[2] == 'TRICK_ATTACK') and isThief then
                    managed = true
                    hold = hold or hasTpCondition(rule)
                end
            end

            local fam = actionFamily(rule.action)
            if fam and songIds[fam] then
                -- (Bard song tiers) a rule naming one song (a specific spell) keeps its roles for that song alone, so
                -- "Victory March -> Tank" and "Advancing March -> Melee" stay apart; a family rule covers the family
                local spellId = rule.action[1] == 'spell' and xi.magic.spell[rule.action[2]] or nil
                local list, key = songs.fam, fam
                if spellId then
                    list, key = songs.spell, spellId
                end

                local entry = list[key] or { all = false, roles = {}, filters = {} }
                list[key] = entry
                local role = J.TARGET_ROLE[rule.target or '']
                if role and (rule.include ~= nil or rule.exclude ~= nil) then
                    -- (Gambits 0.3.3, Bard role targeting) this rule's members: any of its included roles (its target's and
                    -- include), none of its excluded ones - the same test the engine makes for the rule's target
                    local filter = { inc = { [role] = true }, exc = {} }
                    for _, name in ipairs(type(rule.include) == 'table' and rule.include or {}) do
                        if J.TARGET_ROLE[name] then filter.inc[J.TARGET_ROLE[name]] = true end
                    end

                    for _, name in ipairs(type(rule.exclude) == 'table' and rule.exclude or {}) do
                        if J.TARGET_ROLE[name] then filter.exc[J.TARGET_ROLE[name]] = true end
                    end

                    entry.filters[#entry.filters + 1] = filter
                    limited = true
                elseif role then
                    entry.roles[role] = true
                    limited = true
                else
                    entry.all = true -- (SELF, PARTY, MASTER ...: the whole party around the Bard, as always)
                end
            end
        end
    end

    J.uses[id] = uses
    if managed then
        mob:setLocalVar('SQUAD_SATA_MANAGED', 1)
        mob:setLocalVar('SQUAD_SATA_WSHOLD', hold and 1 or 0)
    end

    if limited then
        J.songs[id] = songs
        mob:setLocalVar('SQUAD_SONG_ROLES', 1)
    end

    if rollsLimited and J.corReady() then
        J.rolls[id] = rolls
        mob:setLocalVar('SQUAD_ROLL_ROLES', 1)
    end
end

-- (2026-11-30, squad Corsair Gambits) true when xi_map filters a squad Corsair's rolls by party role (squad.cpp SquadCorEngine)
function J.corReady()
    return type(rawget(_G, 'SquadCorEngine')) == 'function'
end

-- the job ability id of a Phantom Roll name ('CHAOS_ROLL'), or nil (Phantom Roll itself and anything else)
function J.rollId(name)
    if type(name) ~= 'string' or name == 'PHANTOM_ROLL' or name:sub(-5) ~= '_ROLL' then
        return nil
    end

    local ids = xi and (xi.jobAbility or xi.ja) -- (Phoenix 2026-12: xi.ja is gone)
    return ids and ids[name] or nil
end

-- a rule's target as roles on an entry { all, roles, filters } (the songs' shape); true when the rule names roles
function J.addRoles(entry, rule)
    local role = J.TARGET_ROLE[rule.target or '']
    if role and (rule.include ~= nil or rule.exclude ~= nil) then
        local filter = { inc = { [role] = true }, exc = {} }
        for _, name in ipairs(type(rule.include) == 'table' and rule.include or {}) do
            if J.TARGET_ROLE[name] then filter.inc[J.TARGET_ROLE[name]] = true end
        end

        for _, name in ipairs(type(rule.exclude) == 'table' and rule.exclude or {}) do
            if J.TARGET_ROLE[name] then filter.exc[J.TARGET_ROLE[name]] = true end
        end

        entry.filters[#entry.filters + 1] = filter
        return true
    elseif role then
        entry.roles[role] = true
        return true
    end

    entry.all = true
    return false
end

J.DOUBLE_UP = 123 -- xi.ja.DOUBLE_UP (sql/abilities.sql 'double-up')

-- battle_entity.cpp: does this party member get this roll (or this Double-Up) of a squad Corsair whose rules roll for party
-- roles? Anything not set up that way: yes. The Corsair itself is never asked (it always keeps its roll).
function J.rollRecipient(caster, target, abilityId)
    local map = caster and J.rolls[caster:getID()]
    if map == nil or target == nil then
        return true
    end

    if abilityId == J.DOUBLE_UP then
        -- the roll this Double-Up is for (corsair.lua corsairSetup: the chance's source type param)
        local chance = caster:getStatusEffect(xi.effect.DOUBLE_UP_CHANCE)
        abilityId = chance and chance:getSourceTypeParam() or 0
    end

    local entry = map[abilityId]
    if entry == nil or entry.all then
        return true
    end

    for role in pairs(entry.roles) do
        if J.inRole(target, role) then
            return true
        end
    end

    for _, filter in ipairs(entry.filters) do
        if J.filterMatches(target, filter) then
            return true
        end
    end

    return false
end

-- battle_entity.cpp: does this member of the party around a squad Bard get this song? (only asked for a Bard whose rules
-- sing for party roles; anything not set up that way: yes)
function J.songRecipient(caster, target, spellId)
    local map = caster and J.songs[caster:getID()]
    if map == nil or target == nil then
        return true
    end

    local fam
    local get = rawget(_G, 'GetSpell')
    if type(get) == 'function' then
        local ok, s = pcall(get, spellId)
        if ok and s then
            local okF, f = pcall(function() return s:getSpellFamily() end)
            fam = okF and f or nil
        end
    end

    -- (Bard song tiers) the rules for this very song and those for its family: a song neither names reaches everyone,
    -- as before; when both name it, a member of any of their roles gets it (a song is never taken away by a split)
    local entries = { map.spell[spellId], fam and map.fam[fam] or nil }
    if entries[1] == nil and entries[2] == nil then
        return true
    end

    for i = 1, 2 do
        local entry = entries[i]
        if entry and entry.all then
            return true
        end

        for role in pairs(entry and entry.roles or {}) do
            if J.inRole(target, role) then
                return true
            end
        end

        for _, filter in ipairs(entry and entry.filters or {}) do
            if J.filterMatches(target, filter) then
                return true
            end
        end
    end

    return false
end

-- (Gambits 0.3.3) a member matches a role filter when it is in ANY included role and in NO excluded one
function J.filterMatches(member, filter)
    for role in pairs(filter.exc) do
        if J.inRole(member, role) then
            return false
        end
    end

    for role in pairs(filter.inc) do
        if J.inRole(member, role) then
            return true
        end
    end

    return false
end

xi = xi or {}
xi.squad = xi.squad or {}
xi.squad.songRecipient = function(caster, target, spellId)
    local ok, yes = pcall(J.songRecipient, caster, target, spellId)
    return not ok or yes == true -- (an error never takes a song away)
end

xi.squad.rollRecipient = function(caster, target, abilityId)
    local ok, yes = pcall(J.rollRecipient, caster, target, abilityId)
    return not ok or yes == true -- (an error never takes a roll away)
end

-- ---------------------------------------------------------------- party roles (!squad partyrole)
local function roleVar(mateId)
    return mateId and ('SQUAD_PROLE_' .. mateId) or 'SQUAD_PROLE_ME'
end
J.roleVar = roleVar

-- (party roles UI) the Gambits targets a role stands for, as letters: T tank, M melee, C mage (caster), R ranged
J.TARGET_LETTER = { 'T', 'M', 'C', 'R', 'H' }
J.TARGET_WORD   = { T = 'tank', M = 'melee', C = 'mage', R = 'ranged', H = 'healer' }

-- role bits -> letters in T M C R order ("TC" for tank + mage)
function J.maskLetters(mask)
    local out = {}
    for i, bit in ipairs(J.ROLE_BIT) do
        if J.hasBit(mask, bit) then
            out[#out + 1] = J.TARGET_LETTER[i]
        end
    end

    return table.concat(out)
end

-- the target the main job alone gives (role auto): one letter per job since 2026-12-01 (J.jobRoleBit)
function J.autoTargets(jobId)
    return J.maskLetters(J.jobRoleBit(jobId))
end

-- what a character counts as for the Gambits targets: the roles set for it (one or several; they replace the job for every
-- target), else (auto) the one its main job gives
function J.effectiveTargets(role, jobId)
    return J.maskLetters(J.rolesMask(role, jobId))
end

-- "tank" / "tank + mage" for a stored role (0 = "by job")
function J.roleName(value)
    value = tonumber(value) or 0
    if value == 0 or value == J.MULTI_BASE then
        return J.ROLE_NAME[0]
    end

    local words = {}
    for c in string.gmatch(J.maskLetters(J.rolesMask(value, 0)), '[TMCRH]') do
        words[#words + 1] = J.TARGET_WORD[c]
    end

    return table.concat(words, ' + ')
end

-- "tank, melee" from "TM"
function J.targetWords(letters)
    local words = {}
    for c in string.gmatch(letters or '', '[TMCRH]') do
        words[#words + 1] = J.TARGET_WORD[c]
    end

    return table.concat(words, ', ')
end

local function idOf(entity)
    local ok, id = pcall(function()
        return entity:getID()
    end)

    return ok and id or nil
end

-- the summoned squad mate with this id that belongs to THIS player, or nil. (getPartyWithTrusts also returns the trusts
-- of the other party members, e.g. a dualbox character's squad: only a trust whose master is this player counts.)
function J.ownTrust(player, mateId)
    if player == nil or mateId == nil or mateId == 0 then
        return nil
    end

    local okP, party = pcall(function()
        return player:getPartyWithTrusts()
    end)

    local me = idOf(player)
    for _, member in pairs((okP and type(party) == 'table') and party or {}) do
        local okT, isTrust = pcall(function()
            return member:getObjType() == xi.objType.TRUST
        end)

        if okT and isTrust and member:getLocalVar('SQUAD_ID') == mateId then
            local okM, master = pcall(function()
                return member:getMaster()
            end)

            if
                okM and
                master ~= nil and
                type(master) ~= 'number' and
                type(master) ~= 'boolean' and
                me ~= nil and
                idOf(master) == me
            then
                return member
            end
        end
    end

    return nil
end

-- (unified gambits, 2026-12-09 test: a WHM bot in the party showed "not summoned" in Party roles) the entity that carries a
-- member's role now: your summoned squad mate (J.ownTrust), or a bot of your party in your zone (its record from
-- gambits_member.lua, xi.squad.extraMembers, carries the bot itself); nil when it is not here
function J.memberEntity(player, mate)
    if not mate.bot then
        return J.ownTrust(player, mate.id)
    end

    local ok, here = pcall(function()
        return mate.entity ~= nil and mate.entity:getZoneID() == player:getZoneID()
    end)

    if ok and here then
        return mate.entity
    end

    return nil
end

-- the stored and the live role of you (mate nil) or one of your mates, read from where they are kept:
-- { set = stored role 0-4, live = the role the engine reads now (nil when the mate is not out), out = bool }
function J.roleState(player, mate, trust)
    if mate == nil then
        return { set = player:getCharVar(roleVar(nil)), live = player:getLocalVar('SQUAD_ROLE'), out = true }
    end

    trust = trust or J.memberEntity(player, mate)
    local live = nil
    if trust ~= nil then
        local okL, v = pcall(function()
            return trust:getLocalVar('SQUAD_ROLE')
        end)

        live = okL and v or nil
    end

    return { set = player:getCharVar(roleVar(mate.id)), live = live, out = trust ~= nil }
end

-- The one setter of a party role, for !squad partyrole and !gsq prs: mate nil = you. It stores the role (the char var:
-- kept across calls and sessions; 0 = auto) and sets it at once where the engine reads it - on you, or on the mate when
-- it is out (so no new call is needed). Returns the state read back (J.roleState), or nil and why (nothing written).
function J.setRole(player, mate, value)
    value = tonumber(value)
    if not J.validRole(value) then
        return nil, 'the role must be auto, or one or more of tank, melee, mage, ranged'
    end

    if mate == nil then
        player:setCharVar(roleVar(nil), value)
        player:setLocalVar('SQUAD_ROLE', value)
        return J.roleState(player, nil)
    end

    player:setCharVar(roleVar(mate.id), value)
    local trust = J.memberEntity(player, mate)
    if trust ~= nil then
        pcall(function()
            trust:setLocalVar('SQUAD_ROLE', value)
        end)
    end

    return J.roleState(player, mate, trust)
end

-- "by job (tank, melee)" / "tank (set)": a party role for the chat list
function J.roleText(set, jobId)
    if (tonumber(set) or 0) == 0 or tonumber(set) == J.MULTI_BASE then
        local words = J.targetWords(J.autoTargets(jobId))
        return 'by job' .. (words ~= '' and (' (' .. words .. ')') or '')
    end

    return J.roleName(set) .. ' (set)'
end

-- the roles you set, on the mate being called and on you (both read by the engine while the squad is out)
-- (2026-12-06, Discord tealeah_: a WHM/WAR kept provoking off a Warrior set to Role tank) behaviourRole = the mate's Role
-- in the Squads menu ('tank', 'healer' ...). With no party role chosen (by job), Role tank adds the Tank party role and
-- Role healer the Healer one, on top of the job's own, so "Party has a tank" and the Tank/Healer targets see it. A party
-- role chosen with !squad partyrole always wins. Nothing is stored: the choice on the master stays "by job".
function J.behaviourRoleValue(stored, behaviourRole, jobId)
    stored = tonumber(stored) or 0
    local extra = behaviourRole == 'tank' and 1 or (behaviourRole == 'healer' and 16 or 0)
    if stored ~= 0 or extra == 0 then
        return stored
    end

    local mask = J.jobRoleBit(jobId)
    if not J.hasBit(mask, extra) then
        mask = mask + extra
    end

    return J.roleValue(mask)
end

function J.applyRoles(mob, behaviourRole)
    local master = mob:getMaster()
    if master == nil then
        return
    end

    local mateId = mob:getLocalVar('SQUAD_ID')
    local stored = mateId ~= 0 and master:getCharVar(roleVar(mateId)) or 0
    if mateId ~= 0 then
        stored = J.behaviourRoleValue(stored, behaviourRole, mob:getMainJob())
    end

    mob:setLocalVar('SQUAD_ROLE', stored)
    master:setLocalVar('SQUAD_ROLE', master:getCharVar(roleVar(nil)))
end

-- !squad partyrole                       list
-- !squad partyrole <slot|name|me> <tank|melee|mage|ranged|auto>
J.PARTYROLE_USAGE = '!squad partyrole <slot|name|me> tank|melee|mage|ranged|healer|auto  (one or more: tank mage; slot = the [number] in !squad list)'

-- (2026-12-01) "tank", "tank mage", "tank,mage" -> the stored value; "auto" -> 0; nil for a word that is no role
function J.parseRoles(words)
    local mask, any = 0, false
    for _, w in ipairs(words or {}) do
        for word in string.gmatch(string.lower(tostring(w)), '[%a]+') do
            local r = J.ROLE[word]
            if r == nil then
                return nil
            end

            any = true
            if r > 0 and not J.hasBit(mask, J.ROLE_BIT[r]) then
                mask = mask + J.ROLE_BIT[r]
            end
        end
    end

    return any and J.roleValue(mask) or nil
end

-- the squad mate a chat argument names: its slot number (chat arguments are strings; findMate compares numbers), else
-- its name in any case - the same lookup as the other !squad commands (camp)
function J.mateFor(squad, who, findMate)
    local mate = findMate(squad, tonumber(who) or -1)
    if mate == nil and who ~= nil then
        local name = string.lower(tostring(who))
        for _, m in ipairs(squad) do
            if mate == nil and type(m.name) == 'string' and string.lower(m.name) == name then
                mate = m
            end
        end
    end

    return mate
end

function J.partyRoleCommand(player, squad, who, role, h)
    local say = h.say
    if who == nil then
        local okJob, myJob = pcall(function()
            return player:getMainJob()
        end)

        local lines = { 'Party roles (who a Rule Set\'s Tank/Melee/Mage/Ranged targets mean): you ' ..
            J.roleText(player:getCharVar(roleVar(nil)), okJob and myJob or 0) }
        for _, m in ipairs(squad) do
            lines[#lines + 1] = string.format('[%d] %s %s', m.slot or 0, m.name, J.roleText(player:getCharVar(roleVar(m.id)), m.mjob))
        end

        say(player, table.concat(lines, ', '))
        say(player, J.PARTYROLE_USAGE)
        say(player, '(auto = by main job: PLD/RUN tank, RNG/COR ranged ...; a role you set replaces the job for every target)')
        say(player, 'The Squad menu\'s Role (tank/damage/healer/support) only changes how a mate acts itself; Rule Set targets '
            .. 'use the party role.')
        return
    end

    -- (2026-12-01) one or more roles: the words after the role (h.more) count too
    local words = { role }
    for _, extra in ipairs(h.more or {}) do
        words[#words + 1] = extra
    end

    local value = role ~= nil and J.parseRoles(words) or nil
    if value == nil then
        say(player, J.PARTYROLE_USAGE)
        return
    end

    if string.lower(who) == 'me' then
        J.setRole(player, nil, value)
        say(player, string.format('You count as %s for your squad\'s Rule Sets now.', J.roleName(value)))
        return
    end

    local mate = J.mateFor(squad, who, h.findMate)
    if mate == nil then
        say(player, 'No squad mate ' .. tostring(who) .. ' (see !squad list).')
        say(player, J.PARTYROLE_USAGE)
        return
    end

    local state = J.setRole(player, mate, value)
    if state and state.out then
        say(player, string.format('%s counts as %s for Rule Sets now.', mate.name, J.roleName(value)))
    else
        say(player, string.format('%s counts as %s for Rule Sets from the next call.', mate.name, J.roleName(value)))
    end
end

-- (party roles UI) the hint after !squad role <slot> tank: the Squad menu's Role does not make a Gambits Tank target.
-- nil when the mate already counts as a tank (by its party role, or PLD/RUN by job)
function J.squadRoleHint(player, mate, roleWord, slot)
    if roleWord ~= 'tank' or mate == nil then
        return nil
    end

    local targets = J.effectiveTargets(player:getCharVar(roleVar(mate.id)), mate.mjob)
    if string.find(targets, 'T', 1, true) then
        return nil
    end

    return string.format('For Gambits\' Tank target use !squad partyrole %s tank (the Role only changes how %s acts).',
        tostring(slot or mate.slot or '<slot>'), mate.name)
end

-- (role clarity) the one line after !squad job <slot> <job> when the main job really changed and the mate keeps a
-- Role chosen by hand (SQUAD_AI_<mate id> is per mate, not per job). Information only: the Role, the job rules and the
-- AI are not touched. nil for Auto, an unchanged job or a missing mate. Only the job command calls this, so a call,
-- a zone change or the menus never repeat it.
function J.roleKeptHint(mate, roleWord, oldJob, newJob, jobName)
    if mate == nil or type(roleWord) ~= 'string' or roleWord == 'auto' or oldJob == newJob then
        return nil
    end

    -- (polish) short enough for one chat line: at most 82 bytes (a 15-letter name, "Support")
    return string.format('Squad: %s changed to %s. Role %s retained (default rules only).',
        tostring(mate.name), tostring(jobName), roleWord:sub(1, 1):upper() .. roleWord:sub(2))
end

-- (2026-11-29, Discord Hasuko / Ruri: a NIN changed to WHM kept "tank, melee, TA partner") the settings a mate keeps per main
-- job: the Role and mode (SQUAD_AI_), the party role (SQUAD_PROLE_), the fight range (SQUAD_RANGE_) and the position
-- (SQUAD_POS_). Every reader keeps reading the per-mate var; !squad job swaps them: the old job's values are saved under
-- <var><mate id>_J<job> (stored + 1, so 0 = never saved), and the new job's are loaded when it has any. A job without saved
-- values keeps what the mate has (the per-mate value is the fallback). The action switches are not part of it.
-- (2026-12-10, Discord Jaymz "Save squad settings per job per toon") also Auto-attack (SQUAD_AUTOATK_) and Rest in fights
-- (SQUAD_RESTFIGHT_): the four rows of the Squads menu (Range, Attack, Position, Rest) are all kept per job now
J.PER_JOB_VARS = { 'SQUAD_AI_', 'SQUAD_PROLE_', 'SQUAD_RANGE_', 'SQUAD_POS_', 'SQUAD_AUTOATK_', 'SQUAD_RESTFIGHT_' }

function J.jobVarName(prefix, mateId, jobId)
    return string.format('%s%d_J%d', prefix, mateId, jobId)
end

-- true when the new job had saved values (they are now the mate's); false when nothing was loaded
function J.swapJobSettings(player, mateId, oldJob, newJob)
    mateId, oldJob, newJob = tonumber(mateId), tonumber(oldJob), tonumber(newJob)
    if player == nil or mateId == nil or oldJob == nil or newJob == nil or oldJob == newJob or oldJob <= 0 or newJob <= 0 then
        return false
    end

    local loaded = false
    for _, prefix in ipairs(J.PER_JOB_VARS) do
        local current = tonumber(player:getCharVar(prefix .. mateId)) or 0
        player:setCharVar(J.jobVarName(prefix, mateId, oldJob), current + 1)
        local saved = tonumber(player:getCharVar(J.jobVarName(prefix, mateId, newJob))) or 0
        if saved > 0 then
            player:setCharVar(prefix .. mateId, saved - 1)
            loaded = true
        end
    end

    return loaded
end

-- the mate is deleted: its per-job values go too (only the vars that hold something are written)
function J.clearJobSettings(player, mateId)
    mateId = tonumber(mateId)
    if player == nil or mateId == nil then
        return
    end

    for _, prefix in ipairs(J.PER_JOB_VARS) do
        player:setCharVar(prefix .. mateId, 0)
        for jobId = 1, 22 do
            if (tonumber(player:getCharVar(J.jobVarName(prefix, mateId, jobId))) or 0) ~= 0 then
                player:setCharVar(J.jobVarName(prefix, mateId, jobId), 0)
            end
        end
    end
end

-- ---------------------------------------------------------------- Sneak Attack / Trick Attack under the Rule Set
-- (2026-12-14, the owner's Thief on a Greater Manticore: the weapon skill only) near enough for Sneak / Trick Attack without
-- the positions: 4 yalms, or as far as its swing reaches when that is more. A character stands at the enemy's hitbox + 0.8
-- yalms (bots.cpp reserveCombatPosition): 4.0 from a monster that size, so "below 4" was never true there.
function J.inSwingReach(mob, target)
    local d = mob:checkDistance(target)
    if d < 4 then
        return true
    end

    local ok, reach = pcall(function() return mob:getMeleeRange(target) end)
    return ok and type(reach) == 'number' and d <= reach
end

-- squadThiefTick's branch for a thief whose Rule Set uses SA/TA. The engine asks (SQUAD_SATA_REQ = the ability) when a
-- rule decides to use one; this moves the thief (SQUAD_FLANK, the trust controller), says when the position is right
-- (SQUAD_SATA_READY), keeps the position until the hit or weapon skill used the effect, and cancels a request that cannot
-- be served (no target, target changed or dead, the thief took the enemy's attention, no tank for Trick Attack, too long).
-- Returns the flank (0 none, 1 behind the target, 2 behind the tank).
function J.thiefManaged(mob, lvl, target, now, receiver)
    local req, ready, flank = mob:getLocalVar('SQUAD_SATA_REQ'), 0, 0
    local tank      = receiver or (target and target:getTarget()) or nil
    local tanking   = tank ~= nil and tank:getID() == mob:getID()
    local otherTank = tank ~= nil and not tanking and tank:isAlive()
    -- (main.SQUAD_POSITION_FREE_ABILITIES) Sneak Attack works from any side and Trick Attack finds its receiver by role
    -- (battleutils.cpp): the thief does not move for them and is ready as soon as it is in melee reach
    local free      = (xi.settings and xi.settings.main and xi.settings.main.SQUAD_POSITION_FREE_ABILITIES) == 1

    -- Characters store cooldowns by recast ID. Trusts store them by ability ID.
    -- Trick Attack is ability 76, which is also Cover's character recast.
    local function onRecast()
        if mob.getObjType and mob:getObjType() == xi.objType.PC then
            local ability = GetAbility(req)
            return ability == nil or mob:hasRecast(xi.recast.ABILITY, ability:getRecastID())
        end

        return mob:hasRecast(xi.recast.ABILITY, req)
    end

    local function cancel(backoff)
        req = 0
        mob:setLocalVar('SQUAD_SATA_REQ', 0)
        mob:setLocalVar('SQUAD_SATA_TGT', 0)
        if backoff then
            mob:setLocalVar('SQUAD_SATA_BLOCK', now + J.BACKOFF_SECS)
        end
    end

    if target == nil or not target:isAlive() then
        cancel(false)
    elseif mob:hasStatusEffect(xi.effect.SNEAK_ATTACK) then
        flank = (tanking or free) and 0 or 1 -- (keep the place behind until the hit used it)
        cancel(false)
    elseif mob:hasStatusEffect(xi.effect.TRICK_ATTACK) then
        flank = (not free and otherTank and mob:checkDistance(target) <= 4) and 2 or 0
        cancel(false)
    elseif req ~= 0 and onRecast() then
        cancel(false) -- (used meanwhile, or on recast: nothing to prepare; trust recasts are kept by ability id)
    elseif req ~= 0 then
        local tgt = mob:getLocalVar('SQUAD_SATA_TGT')
        if tgt == 0 then
            mob:setLocalVar('SQUAD_SATA_TGT', target:getID())
            tgt = target:getID()
        end

        if now < mob:getLocalVar('SQUAD_SATA_BLOCK') or tgt ~= target:getID() then
            cancel(false)
        elseif now - mob:getLocalVar('SQUAD_SATA_REQ_AT') > J.REQUEST_SECS then
            cancel(true)
        elseif free and (req == J.SA or req == J.TA) then
            -- position-free: no flanking; Sneak Attack from melee reach, Trick Attack when the enemy fights someone (the
            -- engine picks the receiver by role: the tank, else the enemy's target, else the most enmity)
            if (req == J.SA and lvl < 15) or (req == J.TA and (lvl < 30 or tank == nil)) then
                cancel(true)
            elseif J.inSwingReach(mob, target) then
                ready = req
            end
        elseif req == J.SA then
            if lvl < 15 or tanking then
                cancel(true) -- (the enemy faces us: there is no getting behind it)
            else
                flank = 1
                if mob:isBehind(target) and mob:checkDistance(target) < 4 then
                    ready = J.SA
                end
            end
        elseif req == J.TA then
            if lvl < 30 or not otherTank then
                cancel(true)
            else
                flank = 2
                if mob:checkDistance(tank) < 2 and mob:checkDistance(target) <= 4 and target:checkDistance(tank) < target:checkDistance(mob) then
                    ready = J.TA
                end
            end
        else
            cancel(false)
        end
    end

    mob:setLocalVar('SQUAD_SATA_READY', ready)

    -- the weapon skill hold (HoldWeaponSkill): ended early when nothing is being prepared any more, or when the thief has
    -- the enemy's attention; started again after the next weapon skill (TP below 1000)
    if mob:getLocalVar('SQUAD_SATA_WSHOLD') ~= 0 then
        local holding = mob:getLocalVar('SQUAD_WS_HOLD_UNTIL')
        if mob:getTP() < 1000 then
            if holding ~= 0 then
                mob:setLocalVar('SQUAD_WS_HOLD_UNTIL', 0)
            end
        elseif holding > now then
            -- (the hold is 8 s from its start; the rules get one evaluation, 2-3 s, to ask for Sneak/Trick Attack)
            local startedAt = holding - 8
            local preparing = req ~= 0 or mob:hasStatusEffect(xi.effect.SNEAK_ATTACK) or mob:hasStatusEffect(xi.effect.TRICK_ATTACK)
            if tanking or (not preparing and now - startedAt >= 4) then
                mob:setLocalVar('SQUAD_WS_HOLD_UNTIL', 1) -- (over: the weapon skill may go)
            end
        end
    end

    return flank
end

-- ---------------------------------------------------------------- pets
-- After the squad's own pet actions (squad.lua petTick), every combat tick
function J.petCare(mob, pet, target, now)
    if pet == nil or not J.engine2() then
        return
    end

    local job = mob:getMainJob()
    if job == 9 and target ~= nil and target:isAlive() then
        -- Beastmaster: the pet fights what its master fights (SquadPetAttack only sends an idle pet)
        local petTarget = pet:getTarget()
        if petTarget ~= nil and petTarget:getID() ~= target:getID() then
            pcall(function() mob:petAttack(target) end)
        end
    elseif job == 14 and mob:getMainLvl() >= 25 then
        -- Dragoon: Spirit Link (gives the wyvern HP) when the wyvern is badly hurt and the dragoon can spare it; not when
        -- the mate's Rule Set uses Spirit Link (the rule decides then)
        local uses = J.uses[mob:getID()]
        if (uses == nil or not uses.SPIRIT_LINK) and pet:getHPP() > 0 and pet:getHPP() < 40 and mob:getHPP() >= 60
            and now >= mob:getLocalVar('SQUAD_SLINK_NEXT') then
            local ja = xi.jobAbility or xi.ja   -- (Phoenix 2026-12: xi.ja is gone, the table is xi.jobAbility)
            local id = ja and ja.SPIRIT_LINK
            mob:setLocalVar('SQUAD_SLINK_NEXT', now + J.SPIRIT_LINK_SECS)
            if id and not mob:hasRecast(xi.recast.ABILITY, id) and type(rawget(_G, 'SquadUseAbility')) == 'function' then
                pcall(SquadUseAbility, mob:getMaster(), mob, id)
            end
        end
    end
end

return J
