-----------------------------------
-- Gambits v2, milestone 1: Rule Sets for individual squad mates (XI: Forever Offline).
--
-- A Rule Set is an ordered list of rules for one main job, in the same rule shape the launcher's job-rule editor
-- already uses (squad.lua "Editable job rules"):
--   { id = 'r1', on = true, target = 'PARTY', cond = { 'HPP_LT', 40 }, cond2 = nil, action = { 'family', 'CURE' },
--     retry = nil, level = nil }
-- A player chooses one set per squad mate and main job with   !squad ruleset <slot> <number|off>
-- (stored on the player as the char vars SQUAD_RS_<mate id>_<job id> = the set's number, 0 = none, the default, and
-- SQUAD_RSH_<mate id>_<job id> = a check number made from the set's id, so a number later reused by another set is noticed).
-- When a mate is called with a set chosen for its main job, squad.lua applies that set's rules INSTEAD of the job's
-- built-in or launcher-edited rules (main and sub job), without the role/mode filter. The on/off switches still apply.
-- Without a chosen set nothing changes. Built-in job rules are never modified. Bots (xi.squad.profileFor) do not use sets.
--
-- The sets live in modules/custom/lua/squad_rulesets_data.lua (no file = no sets), re-read every time a mate is called,
-- so a changed file applies with "Apply now" (!squad reapply), without restarting the server:
--   return { format = 'xifo-ruleset-store', version = 1, sets = { { format = 'xifo-ruleset', version = 1, num = 1,
--            id = 'custom.whm.cure-basics', name = 'WHM - Cure basics', job = 'WHM', rules = { ... } } } }
-- A set with anything wrong in it is left out (and logged). When the mate is called, a rule it cannot use (a spell or
-- ability the server does not know, above its level, or a job ability of neither its main nor its sub job) is left out
-- for that call; if that leaves no rule at all, the mate uses its normal job rules and the player is told.
-- This file defines no globals; squad.lua loads it with require (squad.lua is at Lua's 200-local limit).
--
-- M1.1 (2026-11-19): condition arguments are checked per condition (types and ranges from gambits_container.cpp
-- CheckTrigger), conditions the engine handles unsafely are refused, the choice is protected by the id check number,
-- unusable sets fall back to the job rules with a message, and job abilities are checked against the main AND sub job
-- and their levels (squad_ja_jobs_data.lua, made from sql/abilities.sql). That check fails closed: without the table a
-- Rule Set's job abilities are left out (its other rules still apply).
-- U13 (2026-11-19): the job ability rules moved to squad_ability_rules.lua, shared with the built-in and launcher-edited
-- job rules (squad.lua addGambit), and now include merit abilities (the owner's merit must be unlocked).
-----------------------------------
local R = {}

R.STORE_FORMAT  = 'xifo-ruleset-store'
R.SET_FORMAT    = 'xifo-ruleset'
R.VERSION       = 1
-- (2026-12-16, review R1) a set that holds a row of alliances (R.allianceRow) is written as version 2, so release v0.4.28
-- refuses that set alone (it keeps it in the file and the member runs its Stock set) instead of running those rows as plain
-- ones. A set without one stays version 1. This build reads both (R.setProblems)
R.ALLY_VERSION  = 2
R.DATA_MODULE   = 'modules/custom/lua/squad_rulesets_data'
R.MAX_RULES     = 32
R.MAX_NUM       = 9999
R.VAR_PREFIX    = 'SQUAD_RS_'
R.HASH_PREFIX   = 'SQUAD_RSH_'

-- FFXI job ids (the same numbers squad.lua's jobIds use)
R.JOB_IDS =
{
    WAR = 1, MNK = 2, WHM = 3, BLM = 4, RDM = 5, THF = 6, PLD = 7, DRK = 8, BST = 9, BRD = 10, RNG = 11, SAM = 12,
    NIN = 13, DRG = 14, SMN = 15, BLU = 16, COR = 17, PUP = 18,
    -- (2026-12-25) optional jobs: a Rule Set may name them always; a mate can only be one while its launcher switch is
    -- on (squad_optional_jobs.lua), and with the switch off none of the job's abilities or spells is loaded
    DNC = 19, SCH = 20, GEO = 21, RUN = 22,
}

-- What squad.lua's ruleAction understands, and whether the action needs a name
-- (F10, 2026-11-27) burstcap = { 'burstcap', n }: a magic burst of at most tier n (1-6); its own kind, so an older server
-- refuses it instead of bursting with no cap
-- (2026-11-29) gaweak = { 'gaweak' }: the best -ga nuke of the element the enemy is weakest to (needs R.ecosystemReady's map server)
-- (2026-11-30) pact = a Blood Pact of a squad Summoner's avatar (squad_summoner.lua S.PACTS; engine G_REACTION::PACT)
-- (2026-12-03, Discord Tetsu; S8) enweak = { 'enweak' }: the Enspell of the element the enemy is weakest to, on the mate itself
-- (needs R.healerReady's map server)
-- (2026-12-03, squad bags step 5, D14) item = { 'item', NAME }: "Use item" on the mate itself (squad_item_rule.lua; target SELF;
-- needs R.itemReady's map server)
-- (Gambits-only plan, phase 2c) pet = { 'pet', COMMAND }: a pet command of the mate itself (R.PET_COMMANDS: CALL, FIGHT, HEEL,
-- REWARD, REPAIR, RELEASE, MANEUVER; target SELF; a Beastmaster, Dragoon or Puppetmaster set; squad_pet_rule.lua carries it
-- out by the game's rules; needs R.petReady's map server)
-- (Gambits-only plan, phase 2b) ws = { 'ws', NAME }: a weapon skill - 'BEST' (the closer that forms the best skillchain when
-- one is open, else its opening pick) or one by name (xi.weaponskill: SAVAGE_BLADE ...), used on its enemy; the conditions
-- say when (TP, a skillchain to close, a partner ready to close). Needs R.wsReady's map server. A set with a weapon skill
-- rule decides every weapon skill of the mate: the automatic ones (skillchain roles, the weapon skill settings) stop.
-- (2026-12-09, Discord blitz) curefit = { 'curefit' }: the Cure tier that fits what the target is missing; cleanse =
-- { 'cleanse', mask }: the spell that removes one of the ticked ailments the target has (squad_smart.lua S.AILMENTS:
-- 1 Petrification, 2 Sleep, 4 Silence, 8 Paralysis, 16 Doom / Curse, 32 Blindness, 64 Poison, 128 Disease, 256 the rest
-- by Erase). Both need R.smartReady's map server.
local ACTION_KINDS = { sata = true, -- (2026-12-12) { 'sata', NAME }: Sneak + Trick Attack, then that weapon skill (R.expandRules)
                       shot = true, -- (2026-12-12) { 'shot', NAME }: a ranged attack with that ammunition (custom/v2/ammo.lua)
                       spell = true, family = true, ja = true, ranged = false, nuke = false, burst = false, burstcap = 'tier', gaweak = false,
                       pact = true, enweak = false, item = true, pet = true, ws = true, curefit = false, cleanse = 'mask',
                       keepbuffs = 'smart', weaken = 'smart', -- (2026-12-26) { 'keepbuffs', ticks }, { 'weaken', ticks + 128 x resist choice } (squad_smart.lua)
                       regenfit = false, curagafit = 'hurt', -- (2026-12-26) { 'regenfit' }, { 'curagafit', how many members are hurt, 2-6 } (squad_smart.lua)
                       rune = false, -- (2026-12-27, the optional jobs) { 'rune' }: Rune to fit - the rune against the element the enemy last cast, else against the day's (engine RUNE_DAY); target SELF
                       erase = 'emask' } -- (2026-12-10) erase = { 'erase', mask }: Erase for the ticked erasable effects (squad_smart.lua S.ERASABLES, 1-32767)
R.ACTION_KINDS = ACTION_KINDS
R.MAX_BURST_TIER = 6

-----------------------------------
-- (F22, 2026-11-27) more conditions, each about a subject. A rule may have
--   conds = { { NAME, arg }, { NAME, arg, of = 'SELF' }, ... }   up to R.MAX_CONDS, all of them must hold (AND)
-- instead of cond / cond2. of: 'TARGET' (the rule's target, the default), 'SELF' (the mate acting), 'ENEMY' (the mate's
-- combat target). The action's target is not changed by a subject. A rule with cond / cond2 keeps exactly its old meaning
-- (both read the rule's target). Writers keep the old shape whenever it fits (squad_rulesets_store, the editor), so only a
-- rule that needs F22 is written as conds: an older server finds no cond there and refuses that set, out loud.
-- (F18) wake = true: "Wake to act": the rule may run while the mate rests in a fight.
-----------------------------------
-- (alliances, 2026-12-13) 8, was 4: a stun rule for a hard fight already reads "starts something on the watchlist, in range,
-- I have the MP". The engine keeps a rule's conditions in a list of any length; the store and the editor carry 8.
R.MAX_CONDS = 8
R.MAX_CONDS_OFF = 4
-- (2026-12-01) ENEMY_TARGET: the one the mate's enemy is attacking (needs R.roleCondReady)
-- (Gambits-only plan, phase 2c) PET: the mate's own pet ("Its pet: HP below 50%"); false with no pet out (needs R.petReady)
R.SUBJECTS = { TARGET = 0, SELF = 1, ENEMY = 2, ENEMY_TARGET = 3, PET = 4 }
R.SUBJECT_STEP = 0x1000
-- conditions that do not read a subject (a subject on them would mean nothing)
R.SUBJECTLESS = { ALWAYS = true, RANDOM = true, TIMER = true, PARTY_COUNT = true, ENEMY_COUNT = true, ENEMY_FAMILY = true,
                  PT_HAS_TANK = true, NOT_PT_HAS_TANK = true, JA_ON_COOLDOWN = true, JA_READY = true, ENEMY_ECOSYSTEM = true,
                  OUT_OF_COMBAT = true, NOT_ENEMY_ECOSYSTEM = true, SC_PARTNER_READY = true,
                  NOT_IN_MELEE_REACH = true, IN_MELEE_REACH = true,
                  HATE_LT = true, HATE_GTE = true, ENEMY_NAMED = true, NOT_ENEMY_NAMED = true, ENEMY_MOVE = true,
                  ENEMY_WATCH = true, ENEMY_EFFECTS = true, ENEMY_KILL_NEXT = true, HATE_LT_TANK = true, MAIN_TANK_NOT_ON = true }

-- (Gambits-only plan, phase 2c / 2b) true when xi_map has the pet rows (squad.cpp registers SquadPetRuleEngine) / the weapon
-- skill rows (SquadWsRuleEngine)
R.PET_COND_NAMES = { HAS_PET = true, NOT_HAS_PET = true, PET_FIGHTS_ENEMY = true, NOT_PET_FIGHTS_ENEMY = true }
function R.petReady()
    return type(rawget(_G, 'SquadPetRuleEngine')) == 'function'
end

function R.wsReady()
    return type(rawget(_G, 'SquadWsRuleEngine')) == 'function'
end

-- (owner, 2026-12-07: weapon skills only by rules) true when xi_map uses no automatic weapon skill for a member whose Rule
-- Set holds no weapon skill row (local var SQUAD_WS_BYRULES) and has the conditions NOT_IN_MELEE_REACH / IN_MELEE_REACH
-- (squad.cpp registers SquadWsOnlyRulesEngine)
R.REACH_NAMES = { NOT_IN_MELEE_REACH = true, IN_MELEE_REACH = true }
function R.wsOnlyReady()
    return type(rawget(_G, 'SquadWsOnlyRulesEngine')) == 'function'
end

-- (owner, 2026-12-07, second round) normal attacks are NOT a setting of a Rule Set (r79 had set.attack): they are the
-- mate's own setting in the Squads menu (!squad autoattack). A set saved on r79 may still carry attack = ...; it is not read.

-- the pet commands (gambits.lua ai.pet) and the jobs that have each: a Beastmaster's jug pet, a Dragoon's wyvern (it only
-- comes and goes), a Puppetmaster's automaton. A Summoner's avatar is not one of them: its Blood Pact rules and Summoner
-- settings call and release it.
R.PET_COMMANDS = { CALL = 1, FIGHT = 2, HEEL = 3, REWARD = 4, REPAIR = 5, RELEASE = 6, MANEUVER = 7 }
R.PET_COMMAND_ORDER = { 'CALL', 'FIGHT', 'HEEL', 'REWARD', 'REPAIR', 'RELEASE', 'MANEUVER' }
R.PET_JOBS = {
    [9]  = { CALL = true, FIGHT = true, HEEL = true, REWARD = true, RELEASE = true },
    [14] = { CALL = true, RELEASE = true },
    -- (pets wholly in Gambits) a Summoner's avatar: call the one of its Summoner settings, send it at the enemy, call it
    -- back, release it. With a pet command in its set, the settings no longer call, send or release it by themselves.
    [15] = { CALL = true, FIGHT = true, HEEL = true, RELEASE = true },
    [18] = { CALL = true, FIGHT = true, HEEL = true, REPAIR = true, RELEASE = true, MANEUVER = true },
}

-- (owner, 2026-12-07: which pet, which maneuver) a pet command may name what it is for: "CALL__TIGER_FAMILIAR" (a
-- Beastmaster's jug pet), "CALL__GARUDA" (a Summoner's avatar), "MANEUVER__LIGHT" (a Puppetmaster's maneuver). Without a
-- name: the jug of its level / the avatar of its Summoner settings / the next missing maneuver of its puppet setup.
-- The engine gets command + 16 * index (R.petArg): jug pets 1.., avatars 101.., maneuvers 1-8.
R.PET_JUG_NAMES = { 'COURIER_CARRIE', 'HARE_FAMILIAR', 'SHEEP_FAMILIAR', 'CRAB_FAMILIAR', 'TIGER_FAMILIAR', 'FLOWERPOT_BILL', 'FLYTRAP_FAMILIAR',
                    'LIZARD_FAMILIAR', 'MAYFLY_FAMILIAR', 'EFT_FAMILIAR', 'BEETLE_FAMILIAR', 'ANTLION_FAMILIAR', 'MITE_FAMILIAR', 'KEENEARED_STEFFI',
                    'LULLABY_MELODIA', 'FLOWERPOT_BEN', 'SABER_SIRAVARDE', 'SHELLBUSTER_OROB', 'COLDBLOOD_COMO', 'VORACIOUS_AUDREY', 'AMBUSHER_ALLIE',
                    'PANZER_GALAHAD', 'LIFEDRINKER_LARS', 'CHOPSUEY_CHUCKY', 'AMIGO_SABOTENDER' } -- (pets_data.lua D.jugList, the same order)
R.PET_AVATAR_NAMES = { 'CARBUNCLE', 'IFRIT', 'TITAN', 'LEVIATHAN', 'GARUDA', 'SHIVA', 'RAMUH', 'FENRIR', 'DIABOLOS' } -- (squad_summoner.lua S.ORDER)
R.PET_MANEUVER_NAMES = { 'FIRE', 'ICE', 'WIND', 'EARTH', 'THUNDER', 'WATER', 'LIGHT', 'DARK' }           -- (squad_puppet.lua PU.ELEMENTS)
R.PET_AVATAR_BASE = 100
R.PET_WHICH_STEP = 16

-- "CALL__GARUDA" -> 'CALL', 'GARUDA'; "CALL" -> 'CALL', nil
function R.petSplit(name)
    if type(name) ~= 'string' then
        return name, nil
    end

    local cmd, which = string.match(name, '^(%u+)__([%u%d_]+)$')
    if cmd ~= nil then
        return cmd, which
    end

    return name, nil
end

local function indexOf(list, value)
    for i, v in ipairs(list) do
        if v == value then
            return i
        end
    end

    return nil
end

-- the index a named choice has for the engine, and the job (number) it belongs to; nil when the command takes no such name
function R.petWhich(cmd, which)
    if cmd == 'CALL' then
        local jug = indexOf(R.PET_JUG_NAMES, which)
        if jug then
            return jug, 9
        end

        local avatar = indexOf(R.PET_AVATAR_NAMES, which)
        if avatar then
            return R.PET_AVATAR_BASE + avatar, 15
        end
    elseif cmd == 'MANEUVER' then
        local e = indexOf(R.PET_MANEUVER_NAMES, which)
        if e then
            return e, 18
        end
    end

    return nil
end

-- the number the engine carries for a pet command: command, or command + 16 * index for a named one; nil = unknown
function R.petArg(name)
    local cmd, which = R.petSplit(name)
    local id = R.PET_COMMANDS[cmd]
    if id == nil then
        return nil
    elseif which == nil then
        return id
    end

    local index = R.petWhich(cmd, which)
    return index and (id + R.PET_WHICH_STEP * index) or nil
end

function R.petProblem(name, target)
    local cmd, which = R.petSplit(name)
    if R.PET_COMMANDS[cmd] == nil then
        return 'unknown pet command ' .. tostring(name) .. ' (CALL, FIGHT, HEEL, REWARD, REPAIR, RELEASE or MANEUVER)'
    elseif which ~= nil and R.petWhich(cmd, which) == nil then
        return string.format('%s takes no "%s": a jug pet or an avatar for CALL, an element for MANEUVER', cmd, which)
    elseif not R.petReady() then
        return 'pet commands need the updated map server (xi_map, Gambits-only plan)'
    elseif target ~= 'SELF' then
        return 'a pet command is the mate\'s own: its target must be SELF'
    end

    return nil
end

-- a weapon skill by name: its id, or nil. 'BEST' is 0 (the engine picks).
function R.wsId(name)
    if name == 'BEST' then
        return 0
    end

    local ids = type(xi) == 'table' and rawget(xi, 'weaponskill') or nil
    return type(ids) == 'table' and ids[name] or nil
end

function R.wsProblem(name, target)
    if not R.wsReady() then
        return 'weapon skill rules need the updated map server (xi_map, Gambits-only plan)'
    elseif target ~= 'SELF' and target ~= 'TARGET' then
        return 'a weapon skill rule goes on the mate\'s enemy: its target must be SELF or TARGET'
    elseif name ~= 'BEST' and type(xi) == 'table' and type(rawget(xi, 'weaponskill')) == 'table' and R.wsId(name) == nil then
        return 'unknown weapon skill ' .. tostring(name)
    end

    return nil
end

-- (2026-12-12, the owner: "an exception just for SATA") sata = { 'sata', NAME }: Sneak Attack and Trick Attack, then the
-- weapon skill NAME (BEST or one by name), as one rule. R.expandRules writes it out as the three rows the engine pairs
-- (gambits_sata.h). true when xi_map can use both before one weapon skill (squad.cpp registers SquadSataStackEngine).
local SATA = { SNEAK_ATTACK = true, TRICK_ATTACK = true }
function R.sataReady()
    return R.wsReady() and R.subjectReady() and type(rawget(_G, 'SquadSataStackEngine')) == 'function'
end

-- what is wrong with a sata rule, or nil. The action itself looks whether the two are on: a condition that asks for them would
-- stop it halfway (the weapon skill waits for Sneak Attack, which waits for the weapon skill)
function R.sataProblem(rule)
    if not R.sataReady() then
        return 'Sneak + Trick Attack with a weapon skill needs the updated map server (xi_map, 2026-12-08)'
    elseif rule.target ~= 'SELF' then
        return 'Sneak + Trick Attack with a weapon skill is the mate\'s own: its target must be SELF'
    end

    for _, c in ipairs(R.condList(rule)) do
        if type(c) == 'table' and (c[1] == 'STATUS' or c[1] == 'NOT_STATUS') and SATA[c[2]] then
            return 'leave out the condition about ' .. (c[2] == 'SNEAK_ATTACK' and 'Sneak' or 'Trick') .. ' Attack: the action looks for it itself'
        end
    end

    return R.wsProblem(rule.action[2], rule.target)
end

-- (2026-12-13, Discord krazy "possible to make a raise gambit?") the target PARTY_FALLEN: a knocked out party member. Only for a
-- Raise (the engine picks someone who has none waiting and nobody else is raising: squad_fallen_target.h). true when xi_map
-- knows it (squad.cpp registers SquadFallenEngine).
R.RAISE_SPELLS = { RAISE = true, RAISE_II = true, RAISE_III = true, ARISE = true }
function R.fallenReady()
    return type(rawget(_G, 'SquadFallenEngine')) == 'function'
end

function R.isRaise(action)
    return type(action) == 'table' and (action[1] == 'family' and action[2] == 'RAISE' or action[1] == 'spell' and R.RAISE_SPELLS[action[2]] == true)
end

-- what is wrong with a rule for that target, or nil
function R.fallenProblem(rule)
    if not R.fallenReady() then
        return 'the target PARTY_FALLEN needs the updated map server (xi_map, 2026-12-13)'
    elseif not R.isRaise(rule.action) then
        return 'the target PARTY_FALLEN is for a Raise: the action must be the spell family RAISE, or RAISE, RAISE_II, RAISE_III or ARISE'
    end

    return nil
end

-- The rules as the engine runs them: a sata rule becomes, in its place, Trick Attack, Sneak Attack and the weapon skill, each
-- with the rule's own conditions. Every other rule is the same table; without a sata rule so is the list. An ability the mate
-- does not have (no Thief, its level) is left out later, like any rule; the weapon skill goes without it. Trick Attack stands
-- first because the LAST one asked for is prepared first (one request at a time): so Sneak Attack goes first and Trick Attack
-- follows. Trick Attack is left out while a skillchain is on the enemy: there is time for one of the two before the close.
function R.expandRules(rules)
    local any = false
    for _, rule in ipairs(type(rules) == 'table' and rules or {}) do
        any = any or (type(rule) == 'table' and type(rule.action) == 'table' and rule.action[1] == 'sata')
    end

    if not any then
        return rules
    end

    local out = {}
    for _, rule in ipairs(rules) do
        if type(rule) ~= 'table' or type(rule.action) ~= 'table' or rule.action[1] ~= 'sata' then
            out[#out + 1] = rule
        elseif rule.on ~= false then
            local function row(action, more)
                local copy = {}
                for k, v in pairs(rule) do
                    copy[k] = v
                end

                copy._row = rule -- (which row it is a part of, for the editor's status: squad_rule_notes.lua)
                local conds = {}
                for _, c in ipairs(R.condList(rule)) do
                    conds[#conds + 1] = c
                    -- (2026-12-16, Discord mark devlin) "Sneak Attack is ready" (JA_READY) holds the whole rule until the recast is
                    -- over; once the ability is used its recast runs, so on every row it also holds while its effect is on (an "or"),
                    -- or the weapon skill and the other ability would wait for the next recast
                    if type(c) == 'table' and c[1] == 'JA_READY' and SATA[c[2]] and R.logicReady() then
                        conds[#conds + 1] = { 'STATUS', c[2], orPrev = true }
                    end
                end

                for _, c in ipairs(more) do
                    conds[#conds + 1] = c
                end

                copy.cond, copy.cond2, copy.conds, copy.action = nil, nil, conds, action
                if action[1] == 'ja' then
                    copy.retry = nil -- (the rule's wait is the weapon skill's; the abilities have their recast)
                    copy.gs = nil    -- (2026-12-14, gear swaps) the rule's gear set is the weapon skill's
                    copy.gss = nil
                end

                out[#out + 1] = copy
            end

            row({ 'ja', 'TRICK_ATTACK' }, { { 'TP_GTE', 1000 }, { 'NOT_STATUS', 'TRICK_ATTACK' }, { 'NOT_SC_AVAILABLE', of = 'ENEMY' } })
            row({ 'ja', 'SNEAK_ATTACK' }, { { 'TP_GTE', 1000 }, { 'NOT_STATUS', 'SNEAK_ATTACK' } })
            row({ 'ws', rule.action[2] }, {})
        end
    end

    return out
end

-- (F22 / F20 / F21 / F10 / F18) true when xi_map has the feedback batch's engine (squad.cpp registers SquadCondSubjectEngine)
function R.subjectReady()
    return type(rawget(_G, 'SquadCondSubjectEngine')) == 'function'
end

-- a rule's conditions as one list, old shape or new: { { NAME, arg[, of] }, ... } (empty for a broken rule)
function R.condList(rule)
    if type(rule) ~= 'table' then
        return {}
    end

    if type(rule.conds) == 'table' then
        return rule.conds
    end

    local out = {}
    if rule.cond ~= nil then
        out[1] = rule.cond
        if rule.cond2 ~= nil then
            out[2] = rule.cond2
        end
    end

    return out
end

-- true when the rule needs the new shape (more than two conditions, or a subject other than the target)
function R.needsConds(list)
    if #list > 2 then
        return true
    end

    for _, c in ipairs(list) do
        if type(c) == 'table' and ((c.of ~= nil and c.of ~= 'TARGET') or c.orPrev == true) then
            return true
        end
    end

    return false
end

-- write a list back in the shape that fits: cond / cond2 when it can, else conds (the rule is changed in place)
function R.setConds(rule, list)
    rule.cond, rule.cond2, rule.conds = nil, nil, nil
    if R.needsConds(list) then
        rule.conds = list
    else
        for _, c in ipairs(list) do
            c.of = nil
        end

        rule.cond, rule.cond2 = list[1], list[2]
    end

    return rule
end

-- (2026-12-01, the owner: and / or) a condition with orPrev = true is joined to the one before it by "or"; the others are
-- joined by "and". The groups are the engine's own (gambits_container.cpp: every group must hold; within an "or" group one
-- is enough): A, B or C, D = A and (B or C) and D. Returns { { cond, cond }, { cond }, ... } in order.
function R.condGroups(list)
    local groups = {}
    for i, c in ipairs(list or {}) do
        if i > 1 and type(c) == 'table' and c.orPrev == true and #groups > 0 then
            table.insert(groups[#groups], c)
        else
            groups[#groups + 1] = { c }
        end
    end

    return groups
end

-- true when xi_map has DISPELLABLE and adds an "or" group once (squad.cpp registers SquadLogicEngine)
R.LOGIC_NAMES = { DISPELLABLE = true }
function R.logicReady()
    return type(rawget(_G, 'SquadLogicEngine')) == 'function'
end

-- the engine's condition id for a subject: id + subject * SUBJECT_STEP
function R.subjectId(id, of)
    return id + (R.SUBJECTS[of or 'TARGET'] or 0) * R.SUBJECT_STEP
end

-- (2026-12-14, Discord Jaymz: his "Self: TP >= 1000 + Skillchain open" never ran) a skillchain lies on the enemy, never on the mate:
-- in a rule on the mate itself such a condition that names nobody is read on the mate's enemy. "No skillchain" was always true
-- there; in a rule that also runs out of combat it stays so, as there is no enemy to ask. Returns the subject to use (nil = the
-- rule's target). The saved rule is not changed.
R.CHAIN_CONDS = { SC_AVAILABLE = true, NOT_SC_AVAILABLE = true, MB_AVAILABLE = true, LUNGE_MB_AVAILABLE = true }
function R.subjectFor(rule, cond)
    local of = type(cond) == 'table' and cond.of or nil
    if (of ~= nil and of ~= 'TARGET') or type(cond) ~= 'table' or not R.CHAIN_CONDS[cond[1]] or not R.subjectReady()
        or (rule.target ~= 'SELF' and rule.target ~= 'TRIGGER_SELF_ACTION_TARGET') then
        return of
    end

    if cond[1] == 'NOT_SC_AVAILABLE' then
        if rule.ooc == true then
            return of
        end

        for _, c in ipairs(R.condList(rule)) do
            if type(c) == 'table' and c[1] == 'OUT_OF_COMBAT' then
                return of
            end
        end
    end

    return 'ENEMY'
end

-- The argument each condition takes, as gambits_container.cpp CheckTrigger reads it (condition_arg is a uint32, so a
-- negative number would wrap around; the TP and HP checks cast it to int16):
--   'none'                 the engine ignores the argument (it must be left out)
--   { low, high }          a whole number in that range ({ main = n, sub = n } also allowed, as squad.lua's ruleArg reads it)
--   'effect'               a status effect name (xi.effect)           STATUS / NOT_STATUS
--                          (Bard song tiers) or { effect = NAME, tier = n } for one song of a song type, e.g.
--                          { effect = 'MARCH', tier = 2 } = Victory March: only song effects, tier 1-R.MAX_SONG_TIER,
--                          only with the map server that reads tiers (R.tierReady)
--   'flag'                 { flag = NAME } (xi.effectFlag)            STATUS_FLAG
--   'ecosystem'            { ecosystem = NAME } (xi.ecosystem)        IS_ECOSYSTEM
--   'ja'                   a job ability name (xi.jobAbility)         JA_ON_COOLDOWN (the mate cannot use it yet: its recast is running),
--                                                                     JA_READY (2026-12-16: its recast is not running)
-- A condition not listed here is not offered for Rule Sets (yet), so it fails clearly instead of being guessed at.
-- (2026-11-20, Gambits WAR/PLD/RDM batch) HAS_MP, HAS_MP_MPP_LT/GTE (false for a target without MP), JA_ON_COOLDOWN (fixed
-- in gambits_container.cpp) and the target PARTY_LOWEST_HPP need the map server built with that batch: R.ENGINE_NAMES are
-- refused on an older xi_map (R.engineReady()), where JA_ON_COOLDOWN would test the wrong thing or crash.
R.CONDITIONS =
{
    ALWAYS = 'none',
    HPP_LT = { 0, 100 }, HPP_GTE = { 0, 100 }, MPP_LT = { 0, 100 }, MPP_GTE = { 0, 100 },  -- percent of max HP/MP
    TP_LT = { 0, 3000 }, TP_GTE = { 0, 3000 },                                              -- TP
    LVL_LT = { 1, 99 }, LVL_GTE = { 1, 99 },                                                -- the target's main level
    HP_MISSING = { 1, 9999 },                                                               -- max HP minus HP, in HP
    RANDOM = { 1, 100 },                                                                    -- percent chance (100 = always)
    TIMER = { 0, 3600 },                                                                    -- seconds between hits (0 = always)
    STATUS = 'effect', NOT_STATUS = 'effect',
    STATUS_FLAG = 'flag',
    IS_ECOSYSTEM = 'ecosystem',
    HAS_TOP_ENMITY = 'none', NOT_HAS_TOP_ENMITY = 'none', PT_HAS_TANK = 'none', NOT_PT_HAS_TANK = 'none',
    SC_AVAILABLE = 'none', NOT_SC_AVAILABLE = 'none', MB_AVAILABLE = 'none', LUNGE_MB_AVAILABLE = 'none',
    READYING_WS = 'none', READYING_MS = 'none', READYING_JA = 'none',
    CASTING_MA = 'none', CASTING_DEBUFF = 'none', CASTING_ELEMENT_MA = 'none', CAST_ELE_MA_SELF = 'none',
    CASTING_ELE_MA_AOE = 'none', NEED_ELE_BAREFFECT = 'none',
    NO_SAMBA = 'none', NO_STORM = 'none', NO_MAX_RUNE = 'none', HAS_RUNES = 'none',
    HAS_MP = 'none', HAS_MP_MPP_LT = { 0, 100 }, HAS_MP_MPP_GTE = { 0, 100 },               -- false without an MP pool
    -- (F20, 2026-11-27) the target has an effect Erase can remove now: the Erasable flag AND a duration (Erase's own check),
    -- so a permanent effect never makes an Erase rule repeat. Needs the feedback batch's map server (R.subjectReady).
    ERASABLE = 'none',
    JA_ON_COOLDOWN = 'ja',
    -- (job expansion) a modifier of the target below a number: { mod = NAME, below = n }, NAME one of R.MODS
    MOD_LT = 'mod',
    -- (F1, 2026-11-25) the enemy is of a monster family: { family = NAME } (xi.mobFamily: GOBLIN, ORC, QUADAV ...). The enemy is
    -- the rule's target when that is a monster, else the mate's own enemy, so SELF / PARTY rules can ask: "Goblin -> Barfira".
    ENEMY_FAMILY = 'family',
    -- (2026-11-29) the enemy is of an ecosystem: { ecosystem = NAME } (xi.ecosystem: UNDEAD, AQUAN, ARCANA ...), the enemy as for
    -- ENEMY_FAMILY ("Undead -> Holy Circle", "Aquan -> Barwatera"). Needs that map server (R.ecosystemReady).
    ENEMY_ECOSYSTEM = 'ecosys',
    -- (2026-12-06, the owner) ... NOT of that ecosystem: "not undead -> Drain". False with no enemy. R.notEcoReady
    NOT_ENEMY_ECOSYSTEM = 'ecosys',
    -- (2026-11-29) the mate is not fighting: the rule also runs out of combat, when the squad gathers (Protectra / Shellra);
    -- never in a fight. Needs that map server (R.ecosystemReady).
    OUT_OF_COMBAT = 'none',
    -- (2026-11-30, squad Corsair Gambits) the roll the target's Double-Up chance is for (the Corsair itself: target Self): below a
    -- number (2-11), below its lucky number, or on its unlucky number. "Self: Roll below 9 -> Double-Up" Double-Ups until 9
    -- or more; false with no Double-Up chance. Needs that map server (R.corReady).
    ROLL_BELOW = { 2, 11 }, ROLL_BELOW_LUCKY = 'none', ROLL_UNLUCKY = 'none',
    -- (2026-12-01, Discord Syfin) ... on / not on its lucky number: "Self: Roll below 6 + Roll not lucky -> Double-Up" stops on
    -- Chaos Roll's 4. (Discord Neet / Jaymz) the subject has a party role (a !squad partyrole setting, else the main job):
    -- "Enemy | Its enemy's target: In role Mage -> Provoke". Need that map server (R.roleCondReady).
    ROLL_LUCKY = 'none', ROLL_NOT_LUCKY = 'none',
    IN_ROLE_TANK = 'none', IN_ROLE_MELEE = 'none', IN_ROLE_MAGE = 'none', IN_ROLE_RANGED = 'none',
    -- (2026-12-01, the owner) ... a member WITHOUT that role ("Its enemy's target: not a Tank -> Provoke"). R.roleNotReady
    NOT_IN_ROLE_TANK = 'none', NOT_IN_ROLE_MELEE = 'none', NOT_IN_ROLE_MAGE = 'none', NOT_IN_ROLE_RANGED = 'none',
    -- (2026-12-01, the owner) the target has an effect Dispel / Finale can remove now (the Dispelable flag and a duration):
    -- "Its enemy: has a dispellable buff -> Dispel". R.logicReady
    DISPELLABLE = 'none',
    -- (2026-12-03, Discord Zariyah / Kupo Nut) the party role Healer (!squad partyrole healer, else White Mage); R.healerReady
    IN_ROLE_HEALER = 'none', NOT_IN_ROLE_HEALER = 'none',
    -- (2026-12-03, Discord Jaymz / Tetsu; S4) the subject (a monster) is / is not immune to { immunity = NAME } (xi.immunity:
    -- SLOW, BLIND, SILENCE, SLEEP...), or takes no physical / magic damage: "Its enemy: is not immune to Slow -> Slow".
    -- R.healerReady
    IMMUNE_TO = 'immunity', NOT_IMMUNE_TO = 'immunity', PHYSICAL_IMMUNE = 'none', MAGIC_IMMUNE = 'none',
    -- (2026-12-05, Discord Jaymz) the opposites: it takes physical / magic damage (not fully immune). R.dmgTakeReady
    PHYSICAL_TAKES = 'none', MAGIC_TAKES = 'none',
    -- (F2, 2026-11-25) counts, { cmp = AT_LEAST | EXACTLY | AT_MOST | MORE_THAN | FEWER_THAN, count = n, ... }:
    --   PARTY_COUNT { status = NAME or 'ASLEEP' (Sleep, Sleep II, Lullaby) or nil (everyone) }: living party members within
    --               20 yalms of the mate, the mate included, e.g. { status = 'ASLEEP', cmp = 'AT_LEAST', count = 2 } -> Curaga
    --   ENEMY_COUNT { hp_above = 0-99 (default 0), radius = 1-30 yalms around the mate's enemy (default 10) }: the monsters
    --               fighting the party there (not the ones only standing near), e.g. { hp_above = 30, cmp = 'AT_LEAST', count = 3 }
    PARTY_COUNT = 'pcount',
    ENEMY_COUNT = 'ecount',
    -- (Gambits-only plan, phase 2c) the subject (the mate itself) has / has no living pet out; its pet is / is not fighting
    -- the mate's enemy (NOT_ only with a pet out and an enemy to send it at). R.petReady
    HAS_PET = 'none', NOT_HAS_PET = 'none', PET_FIGHTS_ENEMY = 'none', NOT_PET_FIGHTS_ENEMY = 'none',
    -- (Gambits-only plan, phase 2b) another party member is ready to close a skillchain the mate opens now (1000 TP, near the
    -- enemy, a weapon skill; a player counts with the TP). R.wsReady
    SC_PARTNER_READY = 'none',
    -- (ranged attacks as a Stock row) the member stands farther from its enemy than its melee reach / within it; false with
    -- no enemy. "Enemy: I am out of melee reach -> Ranged attack". R.wsOnlyReady
    NOT_IN_MELEE_REACH = 'none', IN_MELEE_REACH = 'none',
    -- (2026-12-10, Discord Phenomffxi) the subject has the effect of a 2-hour ability on: "Enemy: is under a 2-hour -> Stun".
    -- (Discord arioch) the subject (a monster) takes more / less of a damage type: { 'WEAK_TO', 'SLASHING' } (R.WEAKNESS_TYPES),
    -- from its family's data; many families have none, then both are false. R.suggestReady
    -- (2026-12-10, the owner) which 2-hour: { 'UNDER_TWO_HOUR', 'CHAINSPELL' } or 'ANY' (R.TWO_HOUR_TYPES; none given = ANY)
    UNDER_TWO_HOUR = 'twohour', WEAK_TO = 'dmgtype', RESISTS_TO = 'dmgtype',
    -- (2026-12-13) the mate's own hate on its enemy in percent of the highest there (100 = it has the most): "my hate is below
    -- 80% -> Thunder III". The enemy's name / the move it is readying or using, written plainly (R.plainName): { 'ENEMY_NAMED',
    -- 'MAAT' }, { 'ENEMY_MOVE', 'HUNDRED_FISTS' }. The enemy as for ENEMY_FAMILY, so a rule for yourself can ask. R.hateNameReady
    HATE_LT = { 1, 100 }, HATE_GTE = { 1, 100 },
    ENEMY_NAMED = 'name', NOT_ENEMY_NAMED = 'name', ENEMY_MOVE = 'name',
    -- (2026-12-16, Discord mark devlin: "a condition to delay the weapon skill until SATA is ready") JA_ON_COOLDOWN turned round:
    -- "Sneak Attack is ready -> SA + TA, then Viper Bite", "Berserk is ready -> Berserk". R.jaReadyReady
    JA_READY = 'ja',
    -- (alliances, 2026-12-13, design 6.3; the enemy as for ENEMY_FAMILY; R.allianceReady)
    --   ENEMY_WATCH      it starts something on a watchlist of the plan (a TP move readied, a spell started, an ability used,
    --                    by name): { 'ENEMY_WATCH', 'STUN' } = the watchlist "stun"
    --   ENEMY_EFFECTS    it has one of up to three effects: { 'ENEMY_EFFECTS', { 'CHAINSPELL', 'MANAFONT' } }
    --   ENEMY_KILL_NEXT  it is the first of the kill order
    ENEMY_WATCH = 'name', ENEMY_EFFECTS = 'effects', ENEMY_KILL_NEXT = 'none',
    -- (alliances, 2026-12-14, the owner: what the Stock sets need to sleep, stun and raise by rules; R.allyStockReady)
    --   NOT_FOUGHT       the subject (a monster) is not fought by anyone of the alliance (nobody engaged on it, no damage
    --                    spell or weapon skill on its way to it) and is not the kill target: "Enemy add: not fought -> Sleep"
    --   READYING_MS_AOE  the subject readies a TP move that hits an area (around itself, its target, or a cone)
    --   CASTING_MA_AOE   the subject casts a spell that hits an area
    NOT_FOUGHT = 'none', READYING_MS_AOE = 'none', CASTING_MA_AOE = 'none',
    -- (alliances, 2026-12-14, the owner: the player gets the tool; R.allyHateReady) the member's hate on its enemy below N % of
    -- the tank's: { 'HATE_LT_TANK', 80 }. The tank as the target MAIN_TANK means it (the tanks role, else the party role Tank),
    -- found in the whole alliance. No tank standing: as HATE_LT; the member is the tank: true; the tank has no enmity on it:
    -- false (squad_alliance.h HateBelowTank)
    HATE_LT_TANK = { 1, 100 },
    -- (2026-12-17, the owner: no hidden block; R.mainTankReady) the main tank is not on this monster: nobody the target MAIN_TANK means
    -- fights the enemy, or the member is the main tank itself. The Stock Alliance sets' Provoke, Flash and Shield Bash rows
    MAIN_TANK_NOT_ON = 'none',
    -- (2026-12-27, the optional jobs; R.optJobsReady) the subject's pet - a Geomancer's luopan - stands farther than N yalms
    -- from the enemy the subject fights: { 'PET_FAR_FROM_ENEMY', 15 } ("Self: luopan farther than 15 -> Full Circle"); false
    -- without a pet or an enemy. The subject has no rune against the element its enemy last cast; false until it cast one.
    PET_FAR_FROM_ENEMY = { 5, 30 }, NO_RUNE_FOR_CAST = 'none',
}

-----------------------------------
-- (alliances, 2026-12-13; custom/proposals alliances-design.md section 6) what a rule may carry beside its conditions:
--   scope      = 'ALLIANCE' | 'PARTY1' | 'PARTY2' | 'PARTY3'   whom a party target may mean (left out: the member's own party).
--                The game data decides: the engine keeps a rule in its own party when its spell or ability cannot reach
--                further (Curaga, Regen, Refresh, Erase, songs, rolls), whatever the rule says.
--   tactics    = { 'air', 'cleave' }   the rule is in play only while one of these tactics is on
--   notTactics = { 'cleave' }          the rule is out of play while one of these is on
--   turn       = true                  one member takes each event, by the role's turn order
--   free2hr    = true                  a two-hour rule that fires on its own: "hold 2hr" does not stop it
-- A rule with none of them is a rule as before. A set names at most R.MAX_TACTICS tactics; the engine reads them as bits in
-- the order the set first names them (R.tacticBits), and the Rule Set loader writes which of them are on (ALLY_TACTICS).
-----------------------------------
R.ALLY_COND_NAMES = { ENEMY_WATCH = true, ENEMY_EFFECTS = true, ENEMY_KILL_NEXT = true }
-- (2026-12-14) the conditions the alliance rows of the Stock sets read (R.CONDITIONS), with the map server that has them
R.ALLY_STOCK_NAMES = { NOT_FOUGHT = true, READYING_MS_AOE = true, CASTING_MA_AOE = true }
R.ALLY_TARGETS = { MAIN_TANK = true, OFF_TANK = true }
R.SCOPES = { PARTY1 = 1, PARTY2 = 2, PARTY3 = 3, ALLIANCE = 4 }
R.SCOPE_TARGETS = { PARTY = true, PARTY_LOWEST_HPP = true, TANK = true, MELEE = true, RANGED = true, CASTER = true, HEALER = true,
                    TOP_ENMITY = true, PARTY_FALLEN = true, MAIN_TANK = true, OFF_TANK = true }
R.MAX_TACTICS = 32
R.MAX_TACTIC_NAME = 16
R.MAX_EFFECTS = 3

-- (2026-12-15) alliances switched on (squad.lua xi.squad.alliancesOn, the world rule SQUAD_ALLIANCES)
function R.alliancesOn()
    -- (a held row's own check: R.ruleProblems reads it as with alliances on, so a wrong one is still found)
    if R.checkingHeld then
        return true
    end

    return type(xi.squad) == 'table' and type(xi.squad.alliancesOn) == 'function' and xi.squad.alliancesOn()
end

-- (2026-12-16, review 2 finding 1) a row that needs alliances: an alliance key (scope, tactics, notTactics, turn, free2hr),
-- more than 4 conditions, the target MAIN_TANK / OFF_TANK, or an alliance condition. With alliances switched off a saved
-- set keeps such rows ("held"): the set loads, they wait for the switch and are left out of play (R.unusableReason), and
-- the Gambits editor shows them as that (gambits_squad.lua get "h") and keeps them on a save (G.save)
function R.allianceRow(rule)
    if type(rule) ~= 'table' then
        return false
    end

    if
        rule.scope ~= nil or
        rule.tactics ~= nil or
        rule.notTactics ~= nil or
        rule.turn ~= nil or
        rule.free2hr ~= nil or
        R.ALLY_TARGETS[rule.target or ''] or
        #R.condList(rule) > R.MAX_CONDS_OFF
    then
        return true
    end

    for _, c in ipairs(R.condList(rule)) do
        local name = type(c) == 'table' and c[1] or ''
        if
            R.ALLY_COND_NAMES[name] or
            R.ALLY_STOCK_NAMES[name] or
            R.ALLY_HATE_NAMES[name] or
            R.MAIN_TANK_NAMES[name]
        then
            return true
        end
    end

    return false
end

-- (review R1) the version a set is written with: R.ALLY_VERSION when one of its rows needs alliances, else R.VERSION
function R.setVersion(set)
    for _, rule in ipairs(type(set) == 'table' and type(set.rules) == 'table' and set.rules or {}) do
        if R.allianceRow(rule) then
            return R.ALLY_VERSION
        end
    end

    return R.VERSION
end

-- a row held while alliances are switched off
function R.heldRow(rule)
    return R.allianceRow(rule) and not R.alliancesOn()
end

-- what a rule that needs alliances is told while they are switched off (the map server has them: only the switch is off)
R.ALLIANCES_OFF_WHY = 'this rule needs alliances, which are switched off'

-- why a rule's alliance part cannot be used: the switch, or the map server (what: the words of the older message)
function R.allianceMissing(what)
    if type(rawget(_G, 'SquadAllianceEngine')) == 'function' and not R.alliancesOn() then
        return R.ALLIANCES_OFF_WHY
    end

    return what
end

-- true when xi_map reads them (squad.cpp registers SquadAllianceEngine) and alliances are switched on. (2026-12-15) Off, a
-- rule with them is refused as the release refuses what it does not know
function R.allianceReady()
    return type(rawget(_G, 'SquadAllianceEngine')) == 'function' and R.alliancesOn()
end

-- (2026-12-15) the most conditions a rule may have: 8 with alliances switched on, 4 (the release's) when off
function R.maxConds()
    if R.alliancesOn() then
        return R.MAX_CONDS
    end

    return R.MAX_CONDS_OFF
end

-- (2026-12-14) the tank-relative hate condition, with the map server that has it
R.ALLY_HATE_NAMES = { HATE_LT_TANK = true }

-- true when xi_map reads R.ALLY_HATE_NAMES (squad.cpp registers SquadAllianceHateTankEngine)
function R.allyHateReady()
    return type(rawget(_G, 'SquadAllianceHateTankEngine')) == 'function' and R.alliancesOn()
end

-- (2026-12-17) "the main tank is not on this monster", with the map server that has it (squad.cpp registers SquadMainTankNotOnEngine)
R.MAIN_TANK_NAMES = { MAIN_TANK_NOT_ON = true }
function R.mainTankReady()
    return type(rawget(_G, 'SquadMainTankNotOnEngine')) == 'function' and R.alliancesOn()
end

-- true when xi_map reads R.ALLY_STOCK_NAMES (squad.cpp registers SquadAllianceStockEngine)
function R.allyStockReady()
    return type(rawget(_G, 'SquadAllianceStockEngine')) == 'function' and R.alliancesOn()
end

-- a tactic's name as a rule keeps it: a lower-case word
function R.isTacticName(text)
    return type(text) == 'string' and #text <= R.MAX_TACTIC_NAME and string.match(text, '^[a-z][a-z0-9]*$') ~= nil
end

-- the tactics a set names, as bit numbers 0-31 in the order the rules first name them: { air = 0, cleave = 1 }, and how many
function R.tacticBits(set)
    local bits, count = {}, 0
    for _, rule in ipairs(type(set) == 'table' and type(set.rules) == 'table' and set.rules or {}) do
        for _, key in ipairs({ 'tactics', 'notTactics' }) do
            for _, name in ipairs(type(rule) == 'table' and type(rule[key]) == 'table' and rule[key] or {}) do
                if bits[name] == nil and R.isTacticName(name) then
                    bits[name] = count
                    count = count + 1
                end
            end
        end
    end

    return bits, count
end

-- a list of tactic names as the engine's mask
function R.tacticMask(bits, names)
    local mask = 0
    for _, name in ipairs(type(names) == 'table' and names or {}) do
        local bit = bits ~= nil and bits[name] or nil
        if bit ~= nil and bit < R.MAX_TACTICS then
            mask = mask + 2 ^ bit
        end
    end

    return mask
end

-- { 'CHAINSPELL', 'MANAFONT' } -> the engine's argument (effect ids, 10 bits each: squad_alliance.h EffectAt), or nil
function R.effectsArg(arg)
    if type(arg) ~= 'table' or #arg < 1 or #arg > R.MAX_EFFECTS then
        return nil
    end

    local packed = 0
    for i, name in ipairs(arg) do
        local id = type(name) == 'string' and xi.effect[name] or nil
        if type(id) ~= 'number' or id < 1 or id > 1023 then
            return nil
        end

        packed = packed + id * 1024 ^ (i - 1)
    end

    return packed
end

-- squad.lua ruleCondition asks this first: the conditions this file packs itself. -> { id, argument } or nil, and whether
-- the condition was one of them
function R.packCondition(spec, id)
    local name = type(spec) == 'table' and spec[1] or nil
    -- (2026-12-15) the Stock sets' alliance conditions and the tank-relative hate: left out while alliances are switched off
    if
        (R.ALLY_STOCK_NAMES[name or ''] and not R.allyStockReady()) or
        (R.ALLY_HATE_NAMES[name or ''] and not R.allyHateReady()) or
        (R.MAIN_TANK_NAMES[name or ''] and not R.mainTankReady())
    then
        print(string.format('[squad] %s: %s - rule skipped', name, R.allianceMissing('needs the updated map server')))
        return nil, true
    end

    if not R.ALLY_COND_NAMES[name or ''] then
        return nil, false
    end

    local arg = 0
    if name == 'ENEMY_WATCH' then
        arg = R.nameHash(spec[2])
    elseif name == 'ENEMY_EFFECTS' then
        arg = R.effectsArg(spec[2])
    end

    if arg == nil or not R.allianceReady() then
        print(string.format('[squad] %s has a wrong value or needs the updated map server - rule skipped', name))
        return nil, true
    end

    return { id, arg }, true
end

-- the rules of a set and the bits of its tactics (weak: a set that is read again is another table)
R.bitsOf = setmetatable({}, { __mode = 'k' })
-- [member id] = the bits of the set its rules were last built from (gambits_member.lua writes ALLY_TACTICS with them)
R.memberBits = R.memberBits or {}
-- [member id] = the rows its rules were last built from, for a member whose build asked for it (gambits_member.lua M.install
-- sets an empty list first): what alliance.lua's role checker reads ("does its Rule Set have a sleep row?")
R.memberRules = R.memberRules or {}

-- squad.lua applyRules calls this for every rule it puts in: the rule's own settings go in as the engine's marks (always
-- true conditions AddGambit takes out again). Returns false when the rule has one and cannot be built (it is then left
-- out: a rule meant for one tactic must not run in every other).
function R.gateMarks(mob, rule, parts)
    if type(rule) ~= 'table' then
        return true
    end

    local source = rule._row or rule
    local bits = R.bitsOf[source]
    if bits ~= nil and next(bits) ~= nil and mob ~= nil then
        R.memberBits[mob:getID()] = bits
    end

    -- (only for a member whose build asked for it: a stand-in without getID never does)
    local rows = (next(R.memberRules) ~= nil and mob ~= nil and type(mob.getID) == 'function') and R.memberRules[mob:getID()] or nil
    if rows ~= nil then
        rows[#rows + 1] = source
    end

    -- (2026-12-15) a saved rule with 5 to 8 conditions while alliances are switched off: left out, as the release could not
    -- have saved it
    -- (2026-12-26) the row as it was saved: "Sneak + Trick Attack, then WS" adds conditions of its own to the rows it becomes
    -- (R.expandRules), and with two conditions of yours they were counted as too many and left out
    if #R.condList(source) > R.maxConds() then
        print(string.format('[squad] %s (more than %d conditions) - rule skipped', R.ALLIANCES_OFF_WHY, R.maxConds()))
        return false
    end

    -- (2026-12-15) MAIN_TANK / OFF_TANK while alliances are switched off: left out (the engine refuses them too)
    if R.ALLY_TARGETS[rule.target or ''] and not R.allianceReady() then
        print(string.format('[squad] the target %s: %s - rule skipped', rule.target, R.allianceMissing('needs the updated map server')))
        return false
    end

    if
        rule.scope == nil and
        rule.tactics == nil and
        rule.notTactics == nil and
        not rule.turn and
        not rule.free2hr
    then
        return true
    end

    if not R.allianceReady() or ai.c.RULE_SCOPE == nil then
        print(string.format('[squad] %s - rule skipped',
            R.allianceMissing('a rule with a scope, tactics, "in turn" or "fires on its own" needs the updated map server')))
        return false
    end

    if rule.scope ~= nil then
        if R.SCOPES[rule.scope] == nil then
            return false
        end

        parts[#parts + 1] = { ai.c.RULE_SCOPE, R.SCOPES[rule.scope] }
    end

    local inMask, notMask = R.tacticMask(bits, rule.tactics), R.tacticMask(bits, rule.notTactics)
    if
        (rule.tactics ~= nil and inMask == 0) or
        (rule.notTactics ~= nil and notMask == 0)
    then
        return false -- (names the set does not carry: a rule built outside its set)
    end

    if inMask ~= 0 then
        parts[#parts + 1] = { ai.c.TACTIC_IN, inMask }
    end

    if notMask ~= 0 then
        parts[#parts + 1] = { ai.c.TACTIC_NOT, notMask }
    end

    if rule.turn then
        parts[#parts + 1] = { ai.c.IN_TURN, 1 }
    end

    if rule.free2hr then
        parts[#parts + 1] = { ai.c.FREE_TWO_HOUR, 1 }
    end

    return true
end

-- what the game data lets an action reach: true when its targets include the alliance (or the dead, for Raise), false when
-- it stays in the caster's own party, nil when this server cannot say (an older map server). action = { kind, NAME }.
-- squad.cpp SquadActionTargets(kind, id): 0 a spell, 1 an ability, 2 a spell family; the bits of xi::TargetType.
R.TARGET_ALLIANCE = 8
R.TARGET_DEAD = 32
function R.scopeWide(action)
    local ask = rawget(_G, 'SquadActionTargets')
    if type(ask) ~= 'function' or type(action) ~= 'table' then
        return nil
    end

    local kind, name = action[1], action[2]
    local targets = nil
    if kind == 'curefit' or kind == 'cleanse' then
        return true -- (the Cure family and the -na spells; the spell is checked again when it is picked)
    elseif kind == 'keepbuffs' then
        local okS, smart = pcall(require, 'modules/custom/lua/squad_smart') -- (Haste, Protect and Shell; the others stay in the party)
        return okS and type(smart) == 'table' and bit.band(tonumber(name) or 0, smart.BUFFS_WIDE or 0) ~= 0
    elseif type(name) ~= 'string' then
        return false
    elseif kind == 'spell' and xi.magic.spell[name] ~= nil then
        targets = ask(0, xi.magic.spell[name])
    elseif kind == 'family' and xi.magic.spellFamily[name] ~= nil then
        targets = ask(2, xi.magic.spellFamily[name])
    elseif kind == 'ja' and (xi.jobAbility or xi.ja)[name] ~= nil then
        targets = ask(1, (xi.jobAbility or xi.ja)[name])
    end

    if type(targets) ~= 'number' then
        return false
    end

    return bit.band(targets, R.TARGET_ALLIANCE + R.TARGET_DEAD) ~= 0
end

-- why a rule's alliance settings are wrong, or nil (a rule without them: nil)
function R.allianceProblem(rule)
    if
        rule.scope == nil and
        rule.tactics == nil and
        rule.notTactics == nil and
        rule.turn == nil and
        rule.free2hr == nil
    then
        return nil
    end

    if not R.allianceReady() then
        return R.allianceMissing('a scope, tactics, "in turn" and "fires on its own" need the updated map server (xi_map, alliances)')
    end

    if rule.scope ~= nil then
        if R.SCOPES[rule.scope] == nil then
            return 'scope must be ALLIANCE, PARTY1, PARTY2 or PARTY3 (or left out: its own party)'
        end

        if not R.SCOPE_TARGETS[rule.target or ''] then
            return 'a scope only works with a party target (PARTY, TANK, MAIN_TANK, PARTY_FALLEN ...)'
        end
    end

    local seen = {}
    for _, key in ipairs({ 'tactics', 'notTactics' }) do
        local list = rule[key]
        if list ~= nil then
            if type(list) ~= 'table' or #list == 0 or #list > R.MAX_TACTICS then
                return string.format('%s must be a list of 1-%d tactic names', key, R.MAX_TACTICS)
            end

            for k in pairs(list) do
                if type(k) ~= 'number' or k < 1 or k > #list or k ~= math.floor(k) then
                    return string.format('%s must be a plain list of tactic names', key)
                end
            end

            for _, name in ipairs(list) do
                if not R.isTacticName(name) then
                    return string.format('%s: a tactic name is a lower-case word of at most %d letters and digits, not %s', key,
                        R.MAX_TACTIC_NAME, tostring(name))
                end

                if seen[name] then
                    return string.format('the tactic %s is named twice: a rule is either in it or not in it', name)
                end

                seen[name] = true
            end
        end
    end

    if
        (rule.turn ~= nil and type(rule.turn) ~= 'boolean') or
        (rule.free2hr ~= nil and type(rule.free2hr) ~= 'boolean')
    then
        return 'turn and free2hr must be true or false'
    end

    return nil
end

-- (2026-12-27) true when xi_map has PET_FAR_FROM_ENEMY and NO_RUNE_FOR_CAST (squad.cpp registers SquadOptionalJobsEngine)
R.OPT_JOB_NAMES = { PET_FAR_FROM_ENEMY = true, NO_RUNE_FOR_CAST = true }
function R.optJobsReady()
    return type(rawget(_G, 'SquadOptionalJobsEngine')) == 'function'
end

-- (2026-12-16) true when xi_map has JA_READY (squad.cpp registers SquadJaReadyEngine)
function R.jaReadyReady()
    return type(rawget(_G, 'SquadJaReadyEngine')) == 'function'
end

R.HATENAME_NAMES = { HATE_LT = true, HATE_GTE = true, ENEMY_NAMED = true, NOT_ENEMY_NAMED = true, ENEMY_MOVE = true }
R.MAX_NAME = 40
-- true when xi_map has them (squad.cpp registers SquadHateNameEngine)
function R.hateNameReady()
    return type(rawget(_G, 'SquadHateNameEngine')) == 'function'
end

-- "Selh'teus" -> "SELHTEUS", "Goblin Thug" -> "GOBLIN_THUG": capitals and digits, every run of other characters one "_",
-- apostrophes left out
function R.plainName(text)
    local plain = string.upper(tostring(text or '')):gsub("'", ''):gsub('[^A-Z0-9]+', '_'):gsub('^_', ''):gsub('_$', '')
    return plain
end

-- a name as Rule Sets keep it (already plain, with a letter in it: the wire reads digits alone as a number)
function R.isPlainName(text)
    return type(text) == 'string' and text ~= '' and #text <= R.MAX_NAME and string.match(text, '[A-Z]') ~= nil and R.plainName(text) == text
end

-- the engine's number for a name (squad_enemy_name.h HashName: change both or neither), or nil
function R.nameHash(text)
    if not R.isPlainName(text) then
        return nil
    end

    local hash = 7
    for i = 1, #text do
        hash = (hash * 31 + string.byte(text, i)) % 2147483647
    end

    return hash
end

-- (2026-12-10) the 2-hours of UNDER_TWO_HOUR, as their effect ids (squad_weakness.h TwoHourEffects); ANY = 0 = any of them
R.TWO_HOUR_TYPES = { ANY = 0, MIGHTY_STRIKES = 44, HUNDRED_FISTS = 46, MANAFONT = 47, CHAINSPELL = 48, PERFECT_DODGE = 49,
                     INVINCIBLE = 50, BLOOD_WEAPON = 51, SOUL_VOICE = 52, EAGLE_EYE_SHOT = 53, MEIKYO_SHISUI = 54,
                     ASTRAL_FLOW = 55, SPIRIT_SURGE = 126, AZURE_LORE = 163, OVERDRIVE = 166, TRANCE = 376 }

-- (2026-12-10) the damage types of WEAK_TO / RESISTS_TO, as the engine numbers them (squad_weakness.h Type)
R.WEAKNESS_TYPES = { SLASHING = 1, PIERCING = 2, BLUNT = 3, HAND_TO_HAND = 4, MAGIC = 5, FIRE = 6, ICE = 7, WIND = 8,
                     EARTH = 9, THUNDER = 10, WATER = 11, LIGHT = 12, DARK = 13 }
R.SUGGEST_NAMES = { UNDER_TWO_HOUR = true, WEAK_TO = true, RESISTS_TO = true }
-- true when xi_map has them (squad.cpp registers SquadSuggest1210Engine; also the town rule and "Behind the tank")
function R.suggestReady()
    return type(rawget(_G, 'SquadSuggest1210Engine')) == 'function'
end

-- (F2) the comparisons of a count, as the engine numbers them (squad_threat.h CountMatches)
R.COUNT_CMP = { AT_LEAST = 0, EXACTLY = 1, AT_MOST = 2, MORE_THAN = 3, FEWER_THAN = 4 }
R.PARTY_COUNT_MAX = 18
R.ENEMY_COUNT_MAX = 30
R.ASLEEP_FILTER = 0xFFFE
-- (2026-11-29, Discord: "Curaga when 3 members are below 40%") PARTY_COUNT { hp_below = 1-99 }: members below that HP %;
-- the engine reads the filter range HP_BELOW_FILTER + hp (gambits_container.cpp). Needs that map server (R.partyHpReady).
R.HP_BELOW_FILTER = 0xF000

function R.partyHpReady()
    return type(rawget(_G, 'SquadPartyCountHp')) == 'function'
end

local function isWholeNumber(value, low, high)
    return type(value) == 'number' and value == math.floor(value) and value >= low and value <= high
end

-- (F1/F2) true when xi_map has the community feedback milestone's engine (squad.cpp registers SquadFeedbackEngine)
function R.engine3Ready()
    return type(rawget(_G, 'SquadFeedbackEngine')) == 'function'
end

-- (F1) { family = 'GOBLIN' } -> the family id, or nil
function R.familyArg(arg)
    local families = type(xi) == 'table' and rawget(xi, 'mobFamily') or nil
    if type(arg) ~= 'table' or type(families) ~= 'table' or type(arg.family) ~= 'string' then
        return nil
    end

    local id = families[arg.family]
    return type(id) == 'number' and id or nil
end

-- (2026-11-29) { ecosystem = 'UNDEAD' } -> the ecosystem id, or nil; and whether xi_map has the condition (and the -ga weakness pick)
function R.ecosystemArg(arg)
    local ecos = type(xi) == 'table' and rawget(xi, 'ecosystem') or nil
    if type(arg) ~= 'table' or type(ecos) ~= 'table' or type(arg.ecosystem) ~= 'string' then
        return nil
    end

    local id = ecos[arg.ecosystem]
    return type(id) == 'number' and id or nil
end

function R.ecosystemReady()
    return type(rawget(_G, 'SquadEcosystemEngine')) == 'function'
end

-- (2026-12-06) NOT_ENEMY_ECOSYSTEM and the role HEALER in include / exclude need the xi_map that registers SquadNotEcoEngine
function R.notEcoReady()
    return type(rawget(_G, 'SquadNotEcoEngine')) == 'function'
end

-- (2026-11-30, squad Corsair Gambits) true when xi_map has the roll conditions (squad.cpp registers SquadCorEngine)
R.COR_NAMES = { ROLL_BELOW = true, ROLL_BELOW_LUCKY = true, ROLL_UNLUCKY = true }
function R.corReady()
    return type(rawget(_G, 'SquadCorEngine')) == 'function'
end

-- (2026-12-01) true when xi_map has ROLL_LUCKY / ROLL_NOT_LUCKY, the role conditions and the subject ENEMY_TARGET
-- (squad.cpp registers SquadRoleCondEngine)
R.ROLE_COND_NAMES = { ROLL_LUCKY = true, ROLL_NOT_LUCKY = true, IN_ROLE_TANK = true, IN_ROLE_MELEE = true,
                      IN_ROLE_MAGE = true, IN_ROLE_RANGED = true }
function R.roleCondReady()
    return type(rawget(_G, 'SquadRoleCondEngine')) == 'function'
end

-- (2026-12-01) true when xi_map has NOT_IN_ROLE_* and reads several party roles per member (squad.cpp SquadRoleNotEngine)
R.ROLE_NOT_NAMES = { NOT_IN_ROLE_TANK = true, NOT_IN_ROLE_MELEE = true, NOT_IN_ROLE_MAGE = true, NOT_IN_ROLE_RANGED = true }
function R.roleNotReady()
    return type(rawget(_G, 'SquadRoleNotEngine')) == 'function'
end

-- (2026-12-03) true when xi_map has the role Healer (target HEALER, IN_ROLE_HEALER), the immunity conditions and the Enspell
-- for the enemy's weakness action (squad.cpp registers SquadHealerEngine)
R.HEALER_NAMES = { IN_ROLE_HEALER = true, NOT_IN_ROLE_HEALER = true, IMMUNE_TO = true, NOT_IMMUNE_TO = true,
                   PHYSICAL_IMMUNE = true, MAGIC_IMMUNE = true }
function R.healerReady()
    return type(rawget(_G, 'SquadHealerEngine')) == 'function'
end

-- (2026-12-03, squad bags step 5, D14) "Use item": the map server runs G_REACTION::ITEM
function R.itemReady()
    return type(rawget(_G, 'SquadItemEngine')) == 'function'
end

-- what is wrong with a "Use item" action, or nil
function R.itemProblem(name, target)
    local okU, itemRule = pcall(require, 'modules/custom/lua/squad_item_rule')
    if not okU or type(itemRule) ~= 'table' then
        return 'Use item is not available on this server (squad_item_rule.lua)'
    end

    local id = type(name) == 'string' and itemRule.itemId(name) or nil
    local v2 = rawget(xi, 'v2')
    local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
    if id == nil then
        -- (Squadmates V2, 2026-12-12) why another item cannot be used, when it is an item
        local other = type(IT) == 'table' and type(name) == 'string' and IT.idOf(name) or nil
        local why = other and IT.why(other) or nil
        if why then
            return string.format('%s %s', name, IT.WHY_TEXT[why] or 'cannot be used')
        end

        return 'item must be one of ' .. table.concat(itemRule.names(), ', ') ..
            ', or another usable item unlocked for your squad (its name as in xi.item, e.g. BOTTLE_OF_PSYCHOANIMA)'
    end

    -- (Squadmates V2, 2026-12-12) the target the item itself allows (the game's data: bots.cpp BotItemUseInfo): itself, an
    -- enemy (an Anima) or a party member. A squad mate's body uses it there; a Classic squad mate only on itself.
    if target ~= 'SELF' then
        local kind = R.PACT_ENEMY_TARGETS[target] and 'enemy' or 'party'
        if type(IT) ~= 'table' or not IT.targets(id, kind) then
            if type(IT) == 'table' and IT.targets(id, 'enemy') and not IT.targets(id, 'self') then
                return string.format('%s is used on an enemy: use the target Enemy', name)
            end

            return string.format('%s is used on %s: use the target SELF', name,
                (type(IT) == 'table' and IT.targets(id, 'enemy')) and 'an enemy (target Enemy) or the mate itself' or 'the mate itself')
        end
    elseif type(IT) == 'table' and IT.info(id) ~= nil and not IT.targets(id, 'self') then
        return string.format('%s is not used on oneself: use the target Enemy%s', name, IT.targets(id, 'party') and ' or a party member' or '')
    end

    if not R.itemReady() then
        return 'Use item needs the updated map server (xi_map, squad bags step 5)'
    end

    return nil
end

-- (2026-12-05) the conditions "takes physical / magic damage" need the xi_map that registers SquadDmgTakeEngine
R.DMGTAKE_NAMES = { PHYSICAL_TAKES = true, MAGIC_TAKES = true }
function R.dmgTakeReady()
    return type(rawget(_G, 'SquadDmgTakeEngine')) == 'function'
end

-- (2026-12-03) { immunity = 'SLOW' } -> xi.immunity's bits, or nil
function R.immunityArg(arg)
    local imm = type(xi) == 'table' and rawget(xi, 'immunity') or nil
    if type(arg) ~= 'table' or type(imm) ~= 'table' or type(arg.immunity) ~= 'string' then
        return nil
    end

    local bits = imm[arg.immunity]
    return type(bits) == 'number' and bits > 0 and bits or nil
end

-- (2026-11-30) true when xi_map runs Blood Pact rule actions (squad.cpp registers SquadPactEngine)
function R.pactReady()
    return type(rawget(_G, 'SquadPactEngine')) == 'function'
end

-- (2026-11-30) the pact table of squad_summoner.lua: { avatar, kind, level, aim }, or nil
function R.pactInfo(name)
    local ok, S = pcall(require, 'modules/custom/lua/squad_summoner')
    local entry = ok and type(S) == 'table' and type(S.PACTS) == 'table' and S.PACTS[name] or nil
    -- (2026-11-30) "Burst pact" (BURST): the magic pact of the window's element, on the enemy; from level 10 (the II pacts)
    if entry == nil and ok and type(S) == 'table' and S.BURST ~= nil and name == S.BURST then
        entry = { 'ANY', 'rage', 10, 'enemy' }
    end

    -- (2026-12-11) "Weakness pact (element)": a magic pact, from level 10; "(physical)": a Rage, from level 5 (Poison Nails:
    -- Carbuncle is the only avatar below 10)
    if entry == nil and ok and type(S) == 'table' and type(S.WEAK_IDS) == 'table' and S.WEAK_IDS[name or ''] then
        entry = { 'ANY', 'rage', name == S.WEAK_ELEMENT and 10 or 5, 'enemy' }
    end

    return entry, ok and type(S) == 'table' and S or nil
end

-- the targets that mean "the enemy" for a pact (a Rage, Slowga, Lunar Cry, Astral Flow)
R.PACT_ENEMY_TARGETS = { TARGET = true, TRIGGER_SELF_ACTION_TARGET = true, ENEMY_ADD = true }

-- why a pact rule cannot be saved, or nil
function R.pactProblem(name, target)
    local entry = R.pactInfo(name)
    if entry == nil then
        return 'unknown Blood Pact ' .. tostring(name)
    elseif not R.pactReady() then
        return 'Blood Pact rules need the updated map server (xi_map, 2026-11-30)'
    elseif entry[4] == 'enemy' and not R.PACT_ENEMY_TARGETS[target] then
        return name .. ' goes on the enemy: use the target Enemy, Self->Enemy or Add'
    elseif entry[4] ~= 'enemy' and R.PACT_ENEMY_TARGETS[target] then
        return name .. ' is for your party: it cannot target the enemy'
    end

    return nil
end

-- (F2) { status = 'ASLEEP', cmp = 'AT_LEAST', count = 2 } -> filter | count << 16 | cmp << 24, or nil
function R.partyCountArg(arg)
    if type(arg) ~= 'table' or R.COUNT_CMP[arg.cmp or 'AT_LEAST'] == nil or not isWholeNumber(arg.count, 0, R.PARTY_COUNT_MAX) then
        return nil
    end

    local filter = 0
    if arg.hp_below ~= nil then
        if arg.status ~= nil or not isWholeNumber(arg.hp_below, 1, 99) then
            return nil
        end

        filter = R.HP_BELOW_FILTER + arg.hp_below
    elseif arg.status == 'ASLEEP' then
        filter = R.ASLEEP_FILTER
    elseif arg.status ~= nil then
        local effects = type(xi) == 'table' and rawget(xi, 'effect') or nil
        filter = type(effects) == 'table' and effects[arg.status] or nil
        if type(filter) ~= 'number' or filter <= 0 or filter >= R.HP_BELOW_FILTER then
            return nil
        end
    end

    return filter + arg.count * 65536 + R.COUNT_CMP[arg.cmp or 'AT_LEAST'] * 16777216
end

-- (F2) { hp_above = 30, radius = 10, cmp = 'AT_LEAST', count = 3 } -> hp | radius << 8 | count << 16 | cmp << 24, or nil
function R.enemyCountArg(arg)
    if type(arg) ~= 'table' or R.COUNT_CMP[arg.cmp or 'AT_LEAST'] == nil or not isWholeNumber(arg.count, 0, R.ENEMY_COUNT_MAX) then
        return nil
    end

    local hp, radius = arg.hp_above or 0, arg.radius or 10
    if not isWholeNumber(hp, 0, 99) or not isWholeNumber(radius, 1, 30) then
        return nil
    end

    return hp + radius * 256 + arg.count * 65536 + R.COUNT_CMP[arg.cmp or 'AT_LEAST'] * 16777216
end

-- (job expansion) the modifiers MOD_LT may name, with the numbers that make sense for "below": Utsusemi shadows and
-- Blink images (battleutils.cpp IsAbsorbByShadow counts them down in these mods; the Copy Image effect's power does not
-- change). Stoneskin is not a mod: its HP left is the effect's power, so it is not offered.
R.MODS = {
    UTSUSEMI  = { 1, 7 },
    BLINK     = { 1, 3 },
}

-- The names that need the map server of the Gambits WAR/PLD/RDM batch (see above)
R.ENGINE_NAMES = { HAS_MP = true, HAS_MP_MPP_LT = true, HAS_MP_MPP_GTE = true, JA_ON_COOLDOWN = true, PARTY_LOWEST_HPP = true }
-- ... and the ones that need the job expansion's map server
R.ENGINE2_NAMES = { MOD_LT = true }
-- ... and the ones that need the community feedback milestone's map server (F1, F2)
R.ENGINE3_NAMES = { ENEMY_FAMILY = true, PARTY_COUNT = true, ENEMY_COUNT = true }
-- ... and the feedback batch B7-F24's map server (F20 ERASABLE, F21 ENEMY_ADD; subjects, burstcap and wake are checked apart)
R.ENGINE4_NAMES = { ERASABLE = true, ENEMY_ADD = true }

-- true when xi_map has that batch: its squad.cpp registers SquadApplyWeaponSkills (built from the same source)
function R.engineReady()
    return type(rawget(_G, 'SquadApplyWeaponSkills')) == 'function'
end

-- (job expansion) true when xi_map has the job expansion's engine (squad.cpp registers SquadJobExpansionEngine)
function R.engine2Ready()
    return type(rawget(_G, 'SquadJobExpansionEngine')) == 'function'
end

-- (job expansion) { mod = 'UTSUSEMI', below = 2 } -> the engine's argument (mod id + below * 65536), or nil
function R.modArg(arg)
    local mods = type(xi) == 'table' and rawget(xi, 'mod') or nil
    if type(arg) ~= 'table' or type(mods) ~= 'table' or R.MODS[arg.mod or ''] == nil or type(arg.below) ~= 'number' then
        return nil
    end

    local id = mods[arg.mod]
    if type(id) ~= 'number' then
        return nil
    end

    return id + math.floor(arg.below) * 65536
end

-- (Bard song tiers) the song effects (status_effect_container.cpp ApplyBardEffect: REQUIEM..NOCTURNE) and their tiers
-- (enhancing_song.lua songPTable: Advancing March 1, Victory March 2, Valor Minuet V 5, Army's Paeon VI 6 ...)
R.SONG_EFFECT_FIRST, R.SONG_EFFECT_LAST = 192, 223 -- (xi.effect.REQUIEM, xi.effect.NOCTURNE when the enum is there)
R.MAX_SONG_TIER = 7

-- true when xi_map's STATUS / NOT_STATUS read a tier (squad.cpp registers SquadStatusTierEngine)
function R.tierReady()
    return type(rawget(_G, 'SquadStatusTierEngine')) == 'function'
end

function R.isSongEffect(name)
    local effects = type(xi) == 'table' and rawget(xi, 'effect') or nil
    local id = type(effects) == 'table' and effects[name] or nil
    if type(id) ~= 'number' then
        return false
    end

    local first = type(effects) == 'table' and effects.REQUIEM or R.SONG_EFFECT_FIRST
    local last = type(effects) == 'table' and effects.NOCTURNE or R.SONG_EFFECT_LAST
    return id >= first and id <= last
end

-- (Bard song tiers) { effect = 'MARCH', tier = 2 } -> the engine's argument (effect id + tier * 65536), or nil
function R.effectArg(arg)
    local effects = type(xi) == 'table' and rawget(xi, 'effect') or nil
    local tier = type(arg) == 'table' and arg.tier or nil
    if type(arg) ~= 'table' or type(effects) ~= 'table' or type(arg.effect) ~= 'string' or type(tier) ~= 'number'
        or tier ~= math.floor(tier) or tier < 1 or tier > R.MAX_SONG_TIER or not R.isSongEffect(arg.effect) then
        return nil
    end

    return effects[arg.effect] + arg.tier * 65536
end

-- Conditions the engine has but that a Rule Set must not use, and why (gambits_container.cpp CheckTrigger)
R.REFUSED_CONDITIONS =
{
    SUB_ANIMATION   = 'it compares an internal animation number, which has no meaning in a rule',
    VAL_URIEL_CHECK = 'it is a special check for one trust and assumes its master is in battle',
    WAKE            = 'it is the engine\'s mark for a rule that may wake a resting mate: set wake = true on the rule instead', -- (F18)
    ALSO_OUT_OF_COMBAT = 'it is the engine\'s mark for a rule that also runs between fights: set ooc = true on the rule instead', -- (2026-12-05)
    REFRESH_EARLY   = 'it is the engine\'s mark for a rule that recasts before its effect runs out: set early = true on the rule instead', -- (2026-12-08)
}

-- (2026-12-08, owner S5) early = true: "Refresh early": a rule that casts a spell when a status is missing also casts it when
-- that status is about to run out (within the spell's cast time + 2 s), so the effect never drops. Only for a spell or family
-- action. Needs the xi_map that registers SquadRefreshEarlyEngine.
-- (2026-12-09, Discord blitz) the actions curefit and cleanse: the engine's SQUAD_PICK asks squad_smart.lua for the spell
function R.smartReady()
    return type(rawget(_G, 'SquadSmartPickEngine')) == 'function'
end

-- (2026-12-26) the actions keepbuffs and weaken: the map server that knows their kinds (reach, holds, two casters at once)
function R.smartKeepReady()
    return type(rawget(_G, 'SquadSmartKeepEngine')) == 'function'
end

-- why a keepbuffs / weaken action cannot be saved, or nil
function R.smartProblem(kind, value, target)
    local okS, smart = pcall(require, 'modules/custom/lua/squad_smart')
    if not R.smartKeepReady() or not okS or type(smart) ~= 'table' or type(smart.validWeaken) ~= 'function' then
        return (kind == 'weaken' and 'Weaken enemy' or 'Keep buffs up') .. ' needs the updated map server (xi_map, 2026-12-26)'
    end

    if kind == 'weaken' then
        if not smart.validWeaken(value) then
            return 'Weaken enemy needs at least one spell, and not both Dia and Bio'
        elseif not R.PACT_ENEMY_TARGETS[target or ''] then
            return 'Weaken enemy is for the enemy or an add'
        end

        return nil
    end

    if not smart.validBuffMask(value) then
        return 'Keep buffs up needs at least one buff'
    elseif R.PACT_ENEMY_TARGETS[target or ''] or target == 'PARTY_DEAD' or target == 'PARTY_FALLEN' then
        return 'Keep buffs up is for the mate itself or the party'
    elseif target ~= 'SELF' and target ~= 'TRIGGER_TARGET_ACTION_SELF' and not smart.buffsForOthers(value) then
        return 'the ticked buffs work on the mate itself only: choose Self as the target, or tick one that works on others'
    end

    return nil
end

-- (2026-12-26, Discord blitz) the actions regenfit and curagafit: the map server that keeps two healers from casting the same Curaga
function R.smartFitReady()
    return type(rawget(_G, 'SquadSmartFitEngine')) == 'function'
end

-- why a regenfit / curagafit action cannot be saved, or nil
function R.fitProblem(kind, hurt, target)
    local label = kind == 'regenfit' and 'Regen to fit' or 'Curaga to fit'
    if not R.smartFitReady() then
        return label .. ' needs the updated map server (xi_map, 2026-12-26)'
    elseif R.PACT_ENEMY_TARGETS[target or ''] or target == 'PARTY_DEAD' or target == 'PARTY_FALLEN' then
        return label .. ' is for the mate itself or the party'
    elseif kind == 'curagafit' and (type(hurt) ~= 'number' or hurt ~= math.floor(hurt) or hurt < 2 or hurt > 6) then
        return 'Curaga to fit needs how many members must be hurt, 2-6'
    end

    return nil
end

function R.earlyReady()
    return type(rawget(_G, 'SquadRefreshEarlyEngine')) == 'function'
end

-- (2026-12-05, Discord Tetsu / Akiraheaven) ooc = true: "Also out of combat": the rule runs in fights as before AND between
-- fights (as an "Out of combat" rule does there). Needs the xi_map that registers SquadAlsoOocEngine.
function R.alsoOocReady()
    return type(rawget(_G, 'SquadAlsoOocEngine')) == 'function'
end

local lastProblems = nil -- the problem text printed last, so an unchanged broken file is not logged on every call

local function isName(text)
    return type(text) == 'string' and string.match(text, '^[A-Z][A-Z0-9_]*$') ~= nil
end

local function isWhole(value, low, high)
    return type(value) == 'number' and value == math.floor(value) and value >= low and value <= high
end

-- Looks a name up in one of the server's enum tables (xi.effect, ...). nil = the table is not there (no check possible).
local function known(tableName, name)
    local t = type(xi) == 'table' and rawget(xi, tableName) or nil
    if type(t) ~= 'table' then
        return nil
    end

    return t[name] ~= nil
end

local function rangeProblem(name, value, spec)
    if not isWhole(value, spec[1], spec[2]) then
        return string.format('%s needs a whole number %d-%d', name, spec[1], spec[2])
    end
end

-- A condition: { NAME, argument }. Returns a problem text or nil.
local function conditionProblem(cond)
    if type(cond) ~= 'table' or not isName(cond[1]) then
        return 'the condition must be { NAME, argument }'
    end

    local name, arg = cond[1], cond[2]
    if R.REFUSED_CONDITIONS[name] then
        return name .. ' cannot be used in a Rule Set: ' .. R.REFUSED_CONDITIONS[name]
    end

    if R.ENGINE_NAMES[name] and not R.engineReady() then
        return name .. ' needs the updated map server (xi_map)'
    end

    if R.ENGINE2_NAMES[name] and not R.engine2Ready() then
        return name .. ' needs the updated map server (xi_map, job expansion)'
    end

    if R.ENGINE3_NAMES[name] and not R.engine3Ready() then
        return name .. ' needs the updated map server (xi_map, enemy family and count conditions)'
    end

    if R.ENGINE4_NAMES[name] and not R.subjectReady() then
        return name .. ' needs the updated map server (xi_map, feedback batch)'
    end

    if (name == 'ENEMY_ECOSYSTEM' or name == 'OUT_OF_COMBAT') and not R.ecosystemReady() then
        return name .. ' needs the updated map server (xi_map, 2026-11-29)'
    end

    if name == 'NOT_ENEMY_ECOSYSTEM' and not (R.ecosystemReady() and R.notEcoReady()) then
        return name .. ' needs the updated map server (xi_map, 2026-12-06)'
    end

    if R.COR_NAMES[name] and not R.corReady() then
        return name .. ' needs the updated map server (xi_map, 2026-11-30 Corsair)'
    end

    if R.ROLE_COND_NAMES[name] and not R.roleCondReady() then
        return name .. ' needs the updated map server (xi_map, 2026-12-01)'
    end

    if R.ROLE_NOT_NAMES[name] and not R.roleNotReady() then
        return name .. ' needs the updated map server (xi_map, 2026-12-01 roles)'
    end

    if R.HEALER_NAMES[name] and not R.healerReady() then
        return name .. ' needs the updated map server (xi_map, 2026-12-03)'
    end

    if R.DMGTAKE_NAMES[name] and not R.dmgTakeReady() then
        return name .. ' needs the updated map server (xi_map, 2026-12-05)'
    end

    if R.PET_COND_NAMES[name] and not R.petReady() then
        return name .. ' needs the updated map server (xi_map, Gambits-only plan: pets)'
    end

    if R.SUGGEST_NAMES[name] and not R.suggestReady() then
        return name .. ' needs the updated map server (xi_map, 2026-12-10)'
    end

    if R.HATENAME_NAMES[name] and not R.hateNameReady() then
        return name .. ' needs the updated map server (xi_map, 2026-12-13)'
    end

    if R.ALLY_COND_NAMES[name] and not R.allianceReady() then
        return R.allianceMissing(string.format('%s needs the updated map server (xi_map, alliances)', name))
    end

    if R.ALLY_STOCK_NAMES[name] and not R.allyStockReady() then
        return R.allianceMissing(string.format('%s needs the updated map server (xi_map, alliances, 2026-12-14)', name))
    end

    if R.ALLY_HATE_NAMES[name] and not R.allyHateReady() then
        return R.allianceMissing(string.format('%s needs the updated map server (xi_map, alliances, the tank-relative hate condition)', name))
    end

    if R.MAIN_TANK_NAMES[name] and not R.mainTankReady() then
        return R.allianceMissing(string.format('%s needs the updated map server (xi_map, alliances, 2026-12-17)', name))
    end

    if name == 'JA_READY' and not R.jaReadyReady() then
        return name .. ' needs the updated map server (xi_map, 2026-12-16)'
    end

    if R.OPT_JOB_NAMES[name] and not R.optJobsReady() then
        return name .. ' needs the updated map server (xi_map, 2026-12-27)'
    end

    if name == 'SC_PARTNER_READY' and not R.wsReady() then
        return name .. ' needs the updated map server (xi_map, Gambits-only plan: weapon skills)'
    end

    if R.REACH_NAMES[name] and not R.wsOnlyReady() then
        return name .. ' needs the updated map server (xi_map, Gambits-only plan: melee reach)'
    end

    -- (F22) the subject: only the keys 1, 2, of and (2026-12-01) orPrev
    for k in pairs(cond) do
        if k ~= 1 and k ~= 2 and k ~= 'of' and k ~= 'orPrev' then
            return 'a condition takes { NAME, argument, of = SELF|ENEMY|ENEMY_TARGET|TARGET, orPrev = true } only'
        end
    end

    if cond.orPrev ~= nil then
        if cond.orPrev ~= true then
            return 'orPrev is true or left out'
        elseif not R.logicReady() then
            return 'conditions joined by "or" need the updated map server (xi_map, 2026-12-01 logic)'
        elseif name == 'OUT_OF_COMBAT' then
            return 'Out of combat cannot be joined by "or" (it decides when the whole rule runs)'
        end
    end

    if R.LOGIC_NAMES[name] and not R.logicReady() then
        return name .. ' needs the updated map server (xi_map, 2026-12-01 logic)'
    end

    if cond.of ~= nil then
        if R.SUBJECTS[cond.of] == nil then
            return 'of must be TARGET, SELF or ENEMY (or ENEMY_TARGET)'
        end

        if cond.of == 'ENEMY_TARGET' and not R.roleCondReady() then
            return 'a condition about ENEMY_TARGET needs the updated map server (xi_map, 2026-12-01)'
        end

        if cond.of == 'PET' and not R.petReady() then
            return 'a condition about PET needs the updated map server (xi_map, Gambits-only plan: pets)'
        end

        if cond.of ~= 'TARGET' then
            if R.SUBJECTLESS[name] then
                return name .. ' does not read a subject (leave out of)'
            end

            if not R.subjectReady() then
                return 'a condition about SELF or ENEMY needs the updated map server (xi_map, feedback batch)'
            end
        end
    end

    if ai ~= nil and ai.c ~= nil and ai.c[name] == nil then
        return 'unknown condition ' .. name
    end

    local spec = R.CONDITIONS[name]
    if spec == nil then
        return name .. ' is not supported in Rule Sets yet'
    end

    if spec == 'none' then
        if arg ~= nil and arg ~= 0 then
            return name .. ' takes no value'
        end

        return nil
    end

    if type(spec) == 'table' then
        if type(arg) == 'table' and (arg.main ~= nil or arg.sub ~= nil) and arg.flag == nil and arg.ecosystem == nil then
            return (arg.main ~= nil and rangeProblem(name .. ' main', arg.main, spec))
                or (arg.sub ~= nil and rangeProblem(name .. ' sub', arg.sub, spec)) or nil
        end

        return rangeProblem(name, arg, spec)
    end

    if spec == 'effect' and type(arg) == 'table' then
        -- (Bard song tiers) { effect = NAME, tier = n }: nothing else in the table
        for key in pairs(arg) do
            if key ~= 'effect' and key ~= 'tier' then
                return name .. ' takes { effect = NAME, tier = n } (unknown field ' .. tostring(key) .. ')'
            end
        end

        if not isName(arg.effect) then
            return name .. ' needs { effect = NAME, tier = n } with a song effect name like MARCH'
        end

        if known('effect', arg.effect) == false then
            return 'unknown status effect ' .. arg.effect
        end

        if known('effect', arg.effect) and not R.isSongEffect(arg.effect) then
            return name .. ': only song effects (MARCH, MINUET ...) take a tier, not ' .. arg.effect
        end

        if not R.tierReady() then
            return name .. ' with a song tier needs the updated map server (xi_map, Bard song tiers)'
        end

        return rangeProblem(name .. ' tier', arg.tier, { 1, R.MAX_SONG_TIER })
    elseif spec == 'effect' then
        if not isName(arg) then
            return name .. ' needs a status effect name like HASTE'
        end

        if known('effect', arg) == false then
            return 'unknown status effect ' .. arg
        end
    elseif spec == 'flag' then
        if type(arg) ~= 'table' or not isName(arg.flag) then
            return name .. ' needs { flag = NAME }'
        end

        if known('effectFlag', arg.flag) == false then
            return 'unknown effect flag ' .. arg.flag
        end
    elseif spec == 'ecosystem' then
        if type(arg) ~= 'table' or not isName(arg.ecosystem) then
            return name .. ' needs { ecosystem = NAME }'
        end

        if known('ecosystem', arg.ecosystem) == false then
            return 'unknown ecosystem ' .. arg.ecosystem
        end
    elseif spec == 'name' then
        if not R.isPlainName(arg) then
            return name .. ' needs a name like ' .. (name == 'ENEMY_MOVE' and 'HUNDRED_FISTS' or 'GOBLIN_THUG')
        end
    elseif spec == 'effects' then -- (alliances) a plain list of 1-3 status effects
        if type(arg) ~= 'table' or #arg < 1 or #arg > R.MAX_EFFECTS then
            return string.format('%s needs a list of 1-%d status effects like { CHAINSPELL, MANAFONT }', name, R.MAX_EFFECTS)
        end

        for k, effect in pairs(arg) do
            if type(k) ~= 'number' or k < 1 or k > #arg or not isName(effect) then
                return string.format('%s needs a plain list of status effect names', name)
            end

            if known('effect', effect) == false then
                return string.format('unknown status effect %s', effect)
            end
        end
    elseif spec == 'ja' then
        if not isName(arg) then
            return name .. ' needs a job ability name like PROVOKE'
        end

        -- Match the catalog and action validator on generated and legacy worlds.
        local present = known('jobAbility', arg)
        if present == false or (present == nil and known('ja', arg) == false) then
            return 'unknown job ability ' .. arg
        end
    elseif spec == 'mod' then
        local range = type(arg) == 'table' and R.MODS[arg.mod or ''] or nil
        if type(arg) ~= 'table' or not isName(arg.mod) then
            return name .. ' needs { mod = NAME, below = n }'
        end

        if range == nil then
            return name .. ' cannot use the modifier ' .. arg.mod .. ' (only UTSUSEMI, BLINK)'
        end

        if known('mod', arg.mod) == false then
            return 'unknown modifier ' .. arg.mod
        end

        return rangeProblem(name .. ' below', arg.below, range)
    elseif spec == 'ecosys' then
        if type(arg) ~= 'table' or not isName(arg.ecosystem) then
            return name .. ' needs { ecosystem = NAME } like UNDEAD'
        end

        if known('ecosystem', arg.ecosystem) == false then
            return 'unknown ecosystem ' .. arg.ecosystem
        end
    elseif spec == 'immunity' then
        if type(arg) ~= 'table' or not isName(arg.immunity) then
            return name .. ' needs { immunity = NAME } like SLOW'
        end

        if known('immunity', arg.immunity) == false or (type(xi) == 'table' and type(rawget(xi, 'immunity')) == 'table' and arg.immunity == 'NONE') then
            return 'unknown immunity ' .. arg.immunity
        end
    elseif spec == 'twohour' then -- (2026-12-10) none given = ANY
        if arg ~= nil and arg ~= '' and (type(arg) ~= 'string' or R.TWO_HOUR_TYPES[arg] == nil) then
            return name .. ' needs a 2-hour: ANY, CHAINSPELL, MIGHTY_STRIKES, MANAFONT ... (or nothing for any)'
        end
    elseif spec == 'dmgtype' then -- (2026-12-10)
        if type(arg) ~= 'string' or R.WEAKNESS_TYPES[arg] == nil then
            return name .. ' needs a damage type: SLASHING, PIERCING, BLUNT, HAND_TO_HAND, MAGIC or an element (FIRE ... DARK)'
        end
    elseif spec == 'family' then
        if type(arg) ~= 'table' or not isName(arg.family) then
            return name .. ' needs { family = NAME } like GOBLIN'
        end

        if known('mobFamily', arg.family) == false then
            return 'unknown monster family ' .. arg.family
        end
    elseif spec == 'pcount' or spec == 'ecount' then
        local fields = spec == 'pcount' and { status = true, hp_below = true, cmp = true, count = true } or { hp_above = true, radius = true, cmp = true, count = true }
        if type(arg) ~= 'table' then
            return name .. ' needs { cmp = AT_LEAST|EXACTLY|AT_MOST|MORE_THAN|FEWER_THAN, count = n, ... }'
        end

        for key in pairs(arg) do
            if not fields[key] then
                return name .. ': unknown field ' .. tostring(key)
            end
        end

        if arg.cmp ~= nil and R.COUNT_CMP[arg.cmp] == nil then
            return name .. ': cmp must be AT_LEAST, EXACTLY, AT_MOST, MORE_THAN or FEWER_THAN'
        end

        if spec == 'pcount' then
            if arg.hp_below ~= nil then
                if arg.status ~= nil then
                    return name .. ': hp_below and status cannot both be set'
                end

                if not R.partyHpReady() then
                    return name .. ': hp_below needs the updated map server (xi_map)'
                end

                local problem = rangeProblem(name .. ' hp_below', arg.hp_below, { 1, 99 })
                if problem then
                    return problem
                end
            end

            if arg.status ~= nil and arg.status ~= 'ASLEEP' then
                if not isName(arg.status) then
                    return name .. ': status must be a status effect name like PETRIFICATION, or ASLEEP'
                end

                if known('effect', arg.status) == false then
                    return 'unknown status effect ' .. arg.status
                end
            end

            return rangeProblem(name .. ' count', arg.count, { 0, R.PARTY_COUNT_MAX })
        end

        return rangeProblem(name .. ' count', arg.count, { 0, R.ENEMY_COUNT_MAX })
            or (arg.hp_above ~= nil and rangeProblem(name .. ' hp_above', arg.hp_above, { 0, 99 }))
            or (arg.radius ~= nil and rangeProblem(name .. ' radius', arg.radius, { 1, 30 })) or nil
    end

    return nil
end

-- ---------------------------------------------------------------- job abilities: shared rules (Gambits v2 U13)
-- Which job abilities a squad mate may use is decided in ONE place, squad_ability_rules.lua, for the built-in, the
-- launcher-edited and the Rule Set rules alike: main/sub job and level, two-hours and main-job-only abilities never
-- from the sub job, no pet abilities, and merit abilities only with the merit unlocked by the owner. It fails closed.
-- Here it is used to leave unusable rules out when the mate is called (so the fallback to the job rules still works),
-- and to refuse, at load, abilities no squad mate could ever use (no job, pet abilities).
local function abilityRules()
    local ok, rules = pcall(require, 'modules/custom/lua/squad_ability_rules')
    if ok and type(rules) == 'table' then
        return rules
    end

    return nil
end

-- Forgets the job ability table so the next check reads it again (after it was regenerated; also used by the tests)
function R.reloadJaTable()
    local rules = abilityRules()
    if rules then
        rules.reload()
    end
end

-- Returns info, id:  info = { job, level, sp, mainOnly, merit, pet } | false (no valid row for it) | nil (no table, or
-- the shared rules are missing)   id = the ability id from xi.jobAbility, or nil for a name the server does not know
function R.jaInfo(name)
    local rules = abilityRules()
    local jaIds = type(xi) == 'table' and (rawget(xi, 'jobAbility') or rawget(xi, 'ja')) or nil
    local id = type(jaIds) == 'table' and jaIds[name] or nil
    if rules == nil or id == nil then
        return nil, id
    end

    return rules.info(id), id
end

-- Problems with a job ability action that do not depend on the mate (an empty list = fine)
local function jaProblem(name)
    local info, id = R.jaInfo(name)
    if id == nil then
        return nil -- unknown name: left out when the mate is called, as squad.lua always did (and logged then)
    end

    -- no table, or no valid row (an incomplete table): the set stays usable, and this rule is left out when the mate is
    -- called (R.unusableReason), so the set's other rules still apply
    if info and info.job == 0 then
        return 'job ability ' .. name .. ' belongs to no job'
    elseif info and info.pet then
        return name .. ' is a pet ability or the pet command menu, which a squad mate does not use itself'
    end

    return nil
end

-- (Gambits 0.3.3, Bard role targeting) a role target (TANK, MELEE, CASTER, RANGED) may name more roles that also qualify
-- (include, OR) and roles that never do (exclude, any of them; exclusion wins):
--   { target = 'MELEE', exclude = { 'TANK' } }          melee members that are not tanks (a PLD on Auto is both)
--   { target = 'TANK', include = { 'CASTER' } }         tanks or mages
-- The engine reads them from the target argument (gambits_container.cpp AddGambit; R.roleMasks). Bits as the engine's.
-- (2026-12-06, the owner) HEALER too, as a role filter and as a target with filters: the engine's Healer bit is 16, carried in the
-- target argument's bit 6 (include) / bit 7 (exclude); it needs the map server that reads it (R.notEcoReady)
R.ROLE_BITS = { TANK = 1, MELEE = 2, CASTER = 4, RANGED = 8, HEALER = 16 }
R.ROLE_ORDER = { 'TANK', 'MELEE', 'CASTER', 'RANGED', 'HEALER' }

-- true when xi_map reads role filters (squad.cpp registers SquadRoleFilterEngine)
function R.roleFilterReady()
    return type(rawget(_G, 'SquadRoleFilterEngine')) == 'function'
end

-- why a rule's include / exclude is wrong, or nil (a rule without them: nil)
function R.roleFilterProblem(rule)
    if rule.include == nil and rule.exclude == nil then
        return nil
    end

    if R.ROLE_BITS[rule.target or ''] == nil then
        return 'include / exclude roles only work with the targets TANK, MELEE, CASTER, RANGED or HEALER'
    end

    local healerUsed = rule.target == 'HEALER'

    local seen = { [rule.target] = 'target' }
    for _, key in ipairs({ 'include', 'exclude' }) do
        local list = rule[key]
        if list ~= nil then
            if type(list) ~= 'table' or #list == 0 or #list > 4 then
                return key .. ' must be a list of 1-4 roles (TANK, MELEE, CASTER, RANGED, HEALER)'
            end

            for k in pairs(list) do
                if type(k) ~= 'number' or k < 1 or k > #list or k ~= math.floor(k) then
                    return key .. ' must be a plain list of roles'
                end
            end

            for _, role in ipairs(list) do
                if R.ROLE_BITS[role] == nil then
                    return key .. ': unknown role ' .. tostring(role) .. ' (TANK, MELEE, CASTER, RANGED or HEALER)'
                end

                healerUsed = healerUsed or role == 'HEALER'

                if seen[role] then
                    return string.format('the role %s is named twice (%s and %s): a role is either included or excluded',
                        role, seen[role], key)
                end

                seen[role] = key
            end
        end
    end

    if not R.roleFilterReady() then
        return 'include / exclude roles need the updated map server (xi_map, role filters)'
    end

    if healerUsed and not R.notEcoReady() then
        return 'the role Healer in include / exclude (or a HEALER target with them) needs the updated map server (xi_map, 2026-12-06)'
    end

    return nil
end

-- { target, include, exclude } -> the engine's target argument (target id | include bits << 8 | exclude bits << 12, and
-- (2026-12-06) Healer: include 64, exclude 128), or the plain target id when the rule has no role filter. inc / exc are the
-- engine's role bits (Healer = 16).
function R.roleMasks(rule, targetId)
    local inc, exc = 0, 0
    for _, role in ipairs(type(rule.include) == 'table' and rule.include or {}) do
        inc = inc + (R.ROLE_BITS[role] or 0)
    end

    for _, role in ipairs(type(rule.exclude) == 'table' and rule.exclude or {}) do
        exc = exc + (R.ROLE_BITS[role] or 0)
    end

    local hiInc, hiExc = inc % 16, exc % 16
    local packed = targetId + hiInc * 256 + hiExc * 4096 + (inc >= 16 and 64 or 0) + (exc >= 16 and 128 or 0)
    return packed, inc, exc
end

-- Problems with one rule (an empty list = fine)
local ruleProblemsOf
function R.ruleProblems(rule)
    -- (2026-12-16) a held row is checked as with alliances on: the set loads, and a wrong row is still found
    if not R.heldRow(rule) then
        return ruleProblemsOf(rule)
    end

    R.checkingHeld = true
    local ok, out = pcall(ruleProblemsOf, rule)
    R.checkingHeld = nil
    if not ok then
        error(out, 0)
    end

    return out
end

ruleProblemsOf = function(rule)
    local out = {}
    if type(rule) ~= 'table' then
        return { 'not a rule' }
    end

    if rule.id ~= nil and (type(rule.id) ~= 'string' or not string.match(rule.id, '^[%w%._%-]+$')) then
        out[#out + 1] = 'id must be letters, digits, dots, dashes or underscores'
    end

    if rule.on ~= nil and type(rule.on) ~= 'boolean' then
        out[#out + 1] = 'on must be true or false'
    end

    if not isName(rule.target) then
        out[#out + 1] = 'target must be a name like PARTY'
    elseif ai ~= nil and ai.t ~= nil and ai.t[rule.target] == nil then
        out[#out + 1] = 'unknown target ' .. rule.target
    elseif R.ENGINE_NAMES[rule.target] and not R.engineReady() then
        out[#out + 1] = 'the target ' .. rule.target .. ' needs the updated map server (xi_map)'
    elseif R.ENGINE4_NAMES[rule.target] and not R.subjectReady() then
        out[#out + 1] = 'the target ' .. rule.target .. ' needs the updated map server (xi_map, feedback batch)'
    elseif rule.target == 'HEALER' and not R.healerReady() then
        out[#out + 1] = 'the target HEALER needs the updated map server (xi_map, 2026-12-03)'
    elseif rule.target == 'PARTY_FALLEN' then
        out[#out + 1] = R.fallenProblem(rule)
    elseif R.ALLY_TARGETS[rule.target] and not R.allianceReady() then
        out[#out + 1] = R.allianceMissing(string.format('the target %s needs the updated map server (xi_map, alliances)', rule.target))
    end

    local allyWhy = R.allianceProblem(rule)
    if allyWhy then
        out[#out + 1] = allyWhy
    end

    local roleWhy = R.roleFilterProblem(rule)
    if roleWhy then
        out[#out + 1] = roleWhy
    end

    local problem
    if rule.conds ~= nil then
        -- (F22) the new shape: 1-4 conditions, and no cond / cond2 beside it
        if rule.cond ~= nil or rule.cond2 ~= nil then
            out[#out + 1] = 'conds replaces cond and cond2: use one or the other'
        end

        local okList, n = type(rule.conds) == 'table', 0
        for k in pairs(okList and rule.conds or {}) do
            n = n + 1
            okList = okList and type(k) == 'number'
        end

        if not okList or n < 1 or n > R.maxConds() or #rule.conds ~= n then
            out[#out + 1] = string.format('conds must be a list of 1-%d conditions', R.maxConds())
            -- (2026-12-15) 5 to 8 are an alliance feature: say so while they are switched off
            if
                okList and
                n > R.maxConds() and
                n <= R.MAX_CONDS and
                R.allianceMissing(nil) ~= nil
            then
                out[#out] = string.format('%s (%s)', out[#out], R.ALLIANCES_OFF_WHY)
            end
        else
            for i, c in ipairs(rule.conds) do
                problem = conditionProblem(c)
                if problem then
                    out[#out + 1] = string.format('conds[%d]: %s', i, problem)
                elseif i == 1 and type(c) == 'table' and c.orPrev ~= nil then
                    out[#out + 1] = 'conds[1]: the first condition cannot be joined by "or" (there is none before it)'
                elseif i > 1 and type(c) == 'table' and c.orPrev == true and type(rule.conds[i - 1]) == 'table'
                    and rule.conds[i - 1][1] == 'OUT_OF_COMBAT' then
                    out[#out + 1] = string.format('conds[%d]: Out of combat cannot be joined by "or" (it decides when the whole rule runs)', i)
                end
            end
        end
    else
        problem = conditionProblem(rule.cond)
        if problem then
            out[#out + 1] = 'cond: ' .. problem
        end

        if rule.cond2 ~= nil then
            problem = conditionProblem(rule.cond2)
            if problem then
                out[#out + 1] = 'cond2: ' .. problem
            end
        end

        -- (F22) a subject needs the conds shape (cond / cond2 always meant the rule's target); (2026-12-01) so does "or"
        for _, c in ipairs({ rule.cond, rule.cond2 }) do
            if type(c) == 'table' and c.of ~= nil and c.of ~= 'TARGET' then
                out[#out + 1] = 'a condition with of = ' .. tostring(c.of) .. ' goes in conds'
            end

            if type(c) == 'table' and c.orPrev ~= nil then
                out[#out + 1] = 'conditions joined by "or" go in conds'
            end
        end
    end

    if rule.wake ~= nil then
        if type(rule.wake) ~= 'boolean' then
            out[#out + 1] = 'wake must be true or false'
        elseif rule.wake and not R.subjectReady() then
            out[#out + 1] = 'Wake to act needs the updated map server (xi_map, feedback batch)'
        end
    end

    if rule.ooc ~= nil then
        if type(rule.ooc) ~= 'boolean' then
            out[#out + 1] = 'ooc must be true or false'
        elseif rule.ooc and not R.alsoOocReady() then
            out[#out + 1] = 'Also out of combat needs the updated map server (xi_map, 2026-12-05)'
        end
    end

    if rule.early ~= nil then
        if type(rule.early) ~= 'boolean' then
            out[#out + 1] = 'early must be true or false'
        elseif rule.early and not R.earlyReady() then
            out[#out + 1] = 'Refresh early needs the updated map server (xi_map, 2026-12-08)'
        elseif rule.early and not (type(rule.action) == 'table' and (rule.action[1] == 'spell' or rule.action[1] == 'family' or rule.action[1] == 'keepbuffs')) then
            out[#out + 1] = 'Refresh early is for a rule that casts a spell'
        end
    end

    local action = rule.action
    local named = type(action) == 'table' and ACTION_KINDS[action[1]]
    if named == nil then
        out[#out + 1] = 'action must be { spell|family|ja|pact|item|pet|ws|shot|sata, NAME }, { burstcap, tier }, { cleanse, ailments }, { erase, effects }, { keepbuffs, buffs }, { weaken, spells }, { curagafit, members } or { ranged|nuke|burst|gaweak|enweak|curefit|regenfit|rune }'
    elseif action[1] == 'pet' then
        problem = 'action pet needs a NAME'
        if isName(action[2]) then
            problem = R.petProblem(action[2], rule.target)
        end

        if problem then
            out[#out + 1] = problem
        end
    elseif action[1] == 'ws' then
        problem = 'action ws needs a NAME (BEST or a weapon skill)'
        if isName(action[2]) then
            problem = R.wsProblem(action[2], rule.target)
        end

        if problem then
            out[#out + 1] = problem
        end
    elseif action[1] == 'sata' then
        problem = 'action sata needs a NAME (BEST or a weapon skill)'
        if isName(action[2]) then
            problem = R.sataProblem(rule)
        end

        if problem then
            out[#out + 1] = problem
        end
    elseif action[1] == 'item' then
        problem = R.itemProblem(action[2], rule.target)
        if problem then
            out[#out + 1] = problem
        end
    elseif action[1] == 'shot' then
        local AM = type(rawget(xi, 'v2')) == 'table' and rawget(xi.v2, 'ammo') or nil
        problem = type(AM) ~= 'table' and 'a ranged attack with chosen ammunition is not available on this server (custom/v2/ammo.lua)'
            or AM.ruleProblem(action[2], rule.target, R.PACT_ENEMY_TARGETS)
        if problem then
            out[#out + 1] = problem
        end
    elseif named == 'smart' then
        problem = R.smartProblem(action[1], action[2], rule.target)
        if problem then
            out[#out + 1] = problem
        end
    elseif action[1] == 'regenfit' or action[1] == 'curagafit' then
        problem = R.fitProblem(action[1], action[2], rule.target)
        if problem then
            out[#out + 1] = problem
        end
    elseif action[1] == 'erase' then
        if not R.smartReady() then
            out[#out + 1] = 'Erase (with ticks) needs the updated map server (xi_map, 2026-12-09)'
        elseif not isWhole(action[2], 1, 32767) then
            out[#out + 1] = 'erase needs its effects as a number 1-32767 (squad_smart.lua S.ERASABLES)'
        end
    elseif (action[1] == 'curefit' or action[1] == 'cleanse') and not R.smartReady() then
        out[#out + 1] = (action[1] == 'curefit' and 'Cure to fit' or 'Remove ailment') .. ' needs the updated map server (xi_map, 2026-12-09)'
    elseif named == 'mask' then
        if not isWhole(action[2], 1, 511) then
            out[#out + 1] = 'cleanse needs its ailments as a number 1-511 (1 Petrification, 2 Sleep, 4 Silence, 8 Paralysis, 16 Doom / Curse, 32 Blindness, 64 Poison, 128 Disease, 256 the rest)'
        end
    elseif action[1] == 'gaweak' and not R.ecosystemReady() then
        out[#out + 1] = 'the -ga nuke against the weakness needs the updated map server (xi_map, 2026-11-29)'
    elseif action[1] == 'rune' and rule.target ~= 'SELF' then
        out[#out + 1] = 'Rune to fit is for the mate itself (target SELF)'
    elseif action[1] == 'enweak' and not R.healerReady() then
        out[#out + 1] = 'the Enspell against the weakness needs the updated map server (xi_map, 2026-12-03)'
    elseif named == 'tier' then
        if not isWhole(action[2], 1, R.MAX_BURST_TIER) then
            out[#out + 1] = string.format('burstcap needs the highest tier, 1-%d', R.MAX_BURST_TIER)
        elseif not R.subjectReady() then
            out[#out + 1] = 'a burst tier cap needs the updated map server (xi_map, feedback batch)'
        end
    elseif named and not isName(action[2]) then
        out[#out + 1] = 'action ' .. action[1] .. ' needs a NAME'
    elseif action[1] == 'ja' then
        problem = jaProblem(action[2])
        if problem then
            out[#out + 1] = problem
        end
    elseif action[1] == 'pact' then
        problem = R.pactProblem(action[2], rule.target)
        if problem then
            out[#out + 1] = problem
        end
    end

    if rule.retry ~= nil and not isWhole(rule.retry, 0, 3600) then
        out[#out + 1] = 'retry must be a whole number of seconds, 0-3600'
    end

    if rule.level ~= nil and not isWhole(rule.level, 0, 75) then
        out[#out + 1] = 'level must be a whole number, 0-75'
    end

    -- (2026-12-14, gear swaps) gs: the name of the gear set a squad mate's body wears for this rule's action
    if rule.gs ~= nil then
        local kind = type(rule.action) == 'table' and rule.action[1] or nil
        if not R.gearSetName(rule.gs) then
            out[#out + 1] = 'gs must be the name of a gear set (letters, digits, spaces, at most 16)'
        elseif not R.GEAR_SET_ACTIONS[kind or ''] then
            out[#out + 1] = 'a gear set goes with a spell, a song, a weapon skill, a job ability or a ranged attack'
        end
    end

    -- (2026-12-15, the owner: "Fast Cast > switch > Cure Potency") gss: the gear set worn for the START of the cast or the
    -- shot only. The map server works out the cast time (Fast Cast) and the aim time (Snapshot) as the action begins, and
    -- reads everything else (Cure Potency, skill, Magic Attack; Fast Cast once more, for the recast) when it lands: by then
    -- the start set is off again and gs, when the rule has one, is what it wears.
    if rule.gss ~= nil then
        local kind = type(rule.action) == 'table' and rule.action[1] or nil
        if not R.gearSetName(rule.gss) then
            out[#out + 1] = 'gss must be the name of a gear set (letters, digits, spaces, at most 16)'
        elseif not R.GEAR_START_ACTIONS[kind or ''] then
            out[#out + 1] = 'a gear set for the start goes with a spell, a song or a ranged attack'
        end
    end

    return out
end

-- (2026-12-15) the actions with a start of their own: something is worked out as they begin
R.GEAR_START_ACTIONS = { regenfit = true, curagafit = true, spell = true, family = true, nuke = true, burst = true, burstcap = true, gaweak = true, enweak = true,
    curefit = true, cleanse = true, erase = true, keepbuffs = true, weaken = true, ranged = true, shot = true }

-- (2026-12-14, gear swaps) the actions a rule's gear set is worn for (not Blood Pacts, pet commands or items: later)
R.GEAR_SET_ACTIONS = { regenfit = true, curagafit = true, spell = true, family = true, nuke = true, burst = true, burstcap = true, gaweak = true, enweak = true,
    curefit = true, cleanse = true, erase = true, keepbuffs = true, weaken = true, ws = true, sata = true, ja = true, ranged = true, shot = true }

-- is this a gear set's name as squad_gearsets.lua keeps it?
function R.gearSetName(name)
    if type(name) ~= 'string' then
        return false
    end

    local ok, G = pcall(require, 'modules/custom/lua/squad_gearsets')
    if ok and type(G) == 'table' and type(G.cleanName) == 'function' then
        return G.cleanName(name) == name
    end

    return name ~= '' and #name <= 16 and not name:find('[^%w %-%.]')
end

-- (2026-12-14, gear swaps) a gear set of this job (its id) got another name: the Rule Sets that name it follow
-- (squad_rulesets_store.lua St.renameGearSet). -> how many places changed | nil, why
function R.renameGearSet(player, jobId, old, new)
    local job = nil
    for name, id in pairs(R.JOB_IDS) do
        if id == jobId then
            job = name
        end
    end

    local ok, St = pcall(require, 'modules/custom/lua/squad_rulesets_store')
    if job == nil or not ok or type(St) ~= 'table' or type(St.renameGearSet) ~= 'function' then
        return nil, 'the Rule Sets could not be reached'
    end

    return St.renameGearSet(job, old, new, player:getID())
end

-- (2026-12-14, gear swaps) set.gear: the gear sets for the body's modes, { fight = NAME, idle = NAME, rest = NAME }, each optional
R.GEAR_MODES = { fight = true, idle = true, rest = true }
function R.gearProblems(gear)
    local out = {}
    if gear == nil then
        return out
    elseif type(gear) ~= 'table' then
        return { 'gear must be { fight = NAME, idle = NAME, rest = NAME }' }
    end

    for mode, name in pairs(gear) do
        if not R.GEAR_MODES[mode] then
            out[#out + 1] = 'gear: unknown mode ' .. tostring(mode) .. ' (fight, idle or rest)'
        elseif not R.gearSetName(name) then
            out[#out + 1] = 'gear.' .. mode .. ' must be the name of a gear set'
        end
    end

    return out
end

-- Problems with one set (an empty list = fine)
function R.setProblems(set)
    if type(set) ~= 'table' then
        return { 'not a table' }
    end

    local out = {}
    if set.format ~= R.SET_FORMAT or (set.version ~= R.VERSION and set.version ~= R.ALLY_VERSION) then
        out[#out + 1] = string.format("format must be '%s' version %d", R.SET_FORMAT, R.VERSION)
    end

    if not isWhole(set.num, 1, R.MAX_NUM) then
        out[#out + 1] = 'num must be a whole number, 1-' .. R.MAX_NUM
    end

    if type(set.id) ~= 'string' or not string.match(set.id, '^[%w%._%-]+$') then
        out[#out + 1] = 'id must be letters, digits, dots, dashes or underscores'
    end

    if type(set.name) ~= 'string' or set.name == '' then
        out[#out + 1] = 'name is missing'
    end

    if R.JOB_IDS[set.job] == nil then
        out[#out + 1] = 'job must be a main job like WHM'
    end

    if set.readonly ~= nil and type(set.readonly) ~= 'boolean' then
        out[#out + 1] = 'readonly must be true or false'
    end

    for _, problem in ipairs(R.gearProblems(set.gear)) do -- (2026-12-14, gear swaps)
        out[#out + 1] = problem
    end


    if type(set.rules) ~= 'table' or #set.rules == 0 then
        out[#out + 1] = 'rules must list at least one rule'
    elseif #set.rules > R.MAX_RULES then
        out[#out + 1] = 'at most ' .. R.MAX_RULES .. ' rules'
    else
        local seen, enabled = {}, 0
        for i, rule in ipairs(set.rules) do
            for _, problem in ipairs(R.ruleProblems(rule)) do
                out[#out + 1] = string.format('rule %d: %s', i, problem)
            end

            -- (2026-11-30) a Blood Pact belongs to a Summoner's set
            if type(rule) == 'table' and type(rule.action) == 'table' and rule.action[1] == 'pact' and set.job ~= 'SMN' then
                out[#out + 1] = string.format('rule %d: a Blood Pact rule needs a Summoner (SMN) set', i)
            end

            -- (Gambits-only plan, phase 2c) a pet command belongs to a job with that pet
            if type(rule) == 'table' and type(rule.action) == 'table' and rule.action[1] == 'pet' then
                local jobPets = R.PET_JOBS[R.JOB_IDS[set.job] or 0]
                local petCmd, petWhich = R.petSplit(rule.action[2])
                local _, whichJob = R.petWhich(petCmd, petWhich)
                if jobPets == nil then
                    out[#out + 1] = string.format('rule %d: a pet command needs a Beastmaster, Dragoon, Summoner or Puppetmaster set', i)
                elseif R.PET_COMMANDS[petCmd] ~= nil and not jobPets[petCmd] then
                    out[#out + 1] = string.format('rule %d: %s has no pet command %s', i, set.job, tostring(petCmd))
                elseif whichJob ~= nil and whichJob ~= R.JOB_IDS[set.job] then
                    out[#out + 1] = string.format('rule %d: %s is not a choice for a %s', i, tostring(petWhich), set.job)
                end
            end

            if type(rule) == 'table' then
                if rule.id ~= nil then
                    if seen[rule.id] then
                        out[#out + 1] = string.format('rule %d: id %s is used twice', i, tostring(rule.id))
                    end

                    seen[rule.id] = true
                end

                if rule.on ~= false then
                    enabled = enabled + 1
                end
            end
        end

        if enabled == 0 then
            out[#out + 1] = 'no rule is switched on'
        end

        local _, tactics = R.tacticBits(set)
        if tactics > R.MAX_TACTICS then
            out[#out + 1] = string.format('a Rule Set can name at most %d tactics (this one names %d)', R.MAX_TACTICS, tactics)
        end
    end

    return out
end

-- (2026-12-16, the menus' first open was slow) R.load read, compiled and checked the whole file on every call (each panel
-- answer, each "ui members", each Gambits answer). Now the file's text is read (as require would find it) and, with the same
-- text and the same state the checks read (R.loadKey), the last result is given again, as a copy: every call returns what a
-- fresh read would. A file edited by hand, a save of the editor, a module reloaded or the alliances switch changes the key
R.loaded = nil -- { key = the key, store = the result as read }

-- the text of the file require would load for R.DATA_MODULE (package.path, in order), or nil (none, or a preloaded module);
-- and that file's path
function R.dataText()
    if package.preload[R.DATA_MODULE] ~= nil then
        return nil
    end

    for template in string.gmatch(package.path, '[^;]+') do
        local path = string.gsub(template, '%?', R.DATA_MODULE)
        local file = io.open(path, 'rb')
        if file ~= nil then
            local text = file:read('*a')
            file:close()
            return text, path
        end
    end

    return nil
end

-- what the checks of a set read beyond the file (R.setProblems): the alliances switch, the map server's engine functions
-- (Squad*, GetAbility: by name and by which function), the modules the checks require (a reload makes new ones), the V2 item
-- and ammunition modules (they keep their table across a reload: keyed by the functions and values they hold; "none" while
-- they are not there yet) and the enum tables the checks look names up in (which table, and how many names it holds).
-- (review 2026-12-16) -> a text
R.KEY_ENUMS = { 'effect', 'effectFlag', 'ecosystem', 'immunity', 'ja', 'jobAbility', 'mobFamily', 'mod', 'weaponskill' }

-- a module table as the key reads it: each field that is a function, a text or a number, by name and value; "none" without it
local function moduleKey(t)
    if type(t) ~= 'table' then
        return 'none'
    end

    local fields = {}
    for name, value in pairs(t) do
        local kind = type(value)
        if type(name) == 'string' and (kind == 'function' or kind == 'string' or kind == 'number' or kind == 'table') then
            fields[#fields + 1] = string.format('%s=%s', name, tostring(value))
        end
    end

    table.sort(fields)
    return table.concat(fields, ',')
end

-- an enum table as the key reads it: which table, and how many names it holds; "none" without it
local function enumKey(t)
    if type(t) ~= 'table' then
        return 'none'
    end

    local n = 0
    for _ in pairs(t) do
        n = n + 1
    end

    return string.format('%s#%d', tostring(t), n)
end

function R.loadKey(text)
    local engines = {}
    for name, value in pairs(_G) do
        if type(name) == 'string' and type(value) == 'function' and (string.sub(name, 1, 5) == 'Squad' or name == 'GetAbility') then
            engines[#engines + 1] = string.format('%s=%s', name, tostring(value))
        end
    end

    table.sort(engines)
    local parts = { tostring(R.alliancesOn()), tostring(R.checkingHeld), table.concat(engines, ',') }
    local v2 = rawget(xi, 'v2')
    parts[#parts + 1] = moduleKey(type(v2) == 'table' and rawget(v2, 'ammo') or nil)
    parts[#parts + 1] = moduleKey(type(v2) == 'table' and rawget(v2, 'items') or nil)
    for _, name in ipairs(R.KEY_ENUMS) do
        parts[#parts + 1] = enumKey(rawget(xi, name))
    end

    local magic = rawget(xi, 'magic')
    parts[#parts + 1] = enumKey(type(magic) == 'table' and rawget(magic, 'spell') or nil)
    parts[#parts + 1] = enumKey(type(magic) == 'table' and rawget(magic, 'spellFamily') or nil)
    for _, name in ipairs({ 'squad_ability_rules', 'squad_item_rule', 'squad_summoner', 'squad_gearsets', 'squad_rulesets_store',
        'squad_ja_jobs_data' }) do
        parts[#parts + 1] = tostring(package.loaded['modules/custom/lua/' .. name])
    end

    parts[#parts + 1] = text
    return table.concat(parts, '|')
end

-- a copy of a read store, nothing shared with the kept one (a caller may change what it gets)
local function storeCopy(v, seen)
    if type(v) ~= 'table' then
        return v
    elseif seen[v] ~= nil then
        return seen[v]
    end

    local out = {}
    seen[v] = out
    for key, value in pairs(v) do
        out[storeCopy(key, seen)] = storeCopy(value, seen)
    end

    return setmetatable(out, getmetatable(v))
end

-- Reads the store again (the file may have changed). Returns { byNum = {}, byId = {}, list = {}, problems = {} }.
function R.load()
    local text = R.dataText()
    local key = text ~= nil and R.loadKey(text) or nil
    if key ~= nil and R.loaded ~= nil and R.loaded.key == key then
        return storeCopy(R.loaded.store, {})
    end

    local store = R.loadFresh()
    -- (review 2026-12-16) the file changed while it was read (a save between the two reads): this result is not kept
    if key ~= nil and R.dataText() ~= text then
        key = nil
    end

    R.loaded = key ~= nil and { key = key, store = storeCopy(store, {}) } or nil
    return store
end

-- (2026-12-16, the owner with wildthing) "sleepadds" was a built-in tactic (the sleep adds switch): it is gone, and stays a word
-- nobody may name a tactic. A rule of a set that still names it (a copy of a Stock Alliance set, the Gambits window's "Sleep
-- adds" game state, a share code) is read without it, while alliances are switched on (R.loadFresh; switched off such a rule is
-- a row of alliances and held, as before): in its "only while on" list the name goes and the rule runs by its own conditions
-- and any other tactic it names, as the Stock rows now do; in its "only while off" list the name goes and the rule is switched
-- off (on = false), because without the switch it would run where it never did (with another tactic there, whenever that one
-- is off). Each such rule is told to its set's owner once (R.sleepNotes, R.takeSleepNote). -> how many rules changed
R.sleepNotes = R.sleepNotes or {} -- [owner char id] = { 'Set name: rule 3 (...)', ... }, until told
R.sleepNoted = R.sleepNoted or {} -- [set id .. rule id] = true: told already in this server run
function R.dropSleepAdds(set)
    local changed = 0
    for at, rule in ipairs(type(set) == 'table' and type(set.rules) == 'table' and set.rules or {}) do
        for _, field in ipairs(type(rule) == 'table' and { 'tactics', 'notTactics' } or {}) do
            local list = type(rule[field]) == 'table' and rule[field] or nil
            local kept, hit = {}, false
            for _, name in ipairs(list or {}) do
                if string.lower(tostring(name)) == 'sleepadds' then
                    hit = true
                else
                    kept[#kept + 1] = name
                end
            end

            if hit then
                changed = changed + 1
                rule[field] = #kept > 0 and kept or nil
                if field == 'notTactics' then
                    rule.on = false
                end

                local key = string.format('%s|%s|%s', tostring(set.id), tostring(rule.id or at), field)
                local owner = tonumber(set.owner)
                if owner ~= nil and not R.sleepNoted[key] then
                    R.sleepNoted[key] = true
                    R.sleepNotes[owner] = R.sleepNotes[owner] or {}
                    local how = 'no longer waits for Sleep adds: it runs by its own conditions'
                    if field == 'notTactics' then
                        how = 'switched off: it ran only while Sleep adds was off; turn it on again if you want it'
                    elseif #kept > 0 then
                        how = string.format('no longer waits for Sleep adds; it still waits for %s', table.concat(kept, ', '))
                    end

                    table.insert(R.sleepNotes[owner], string.format('%s: rule %d %s', tostring(set.name or set.id), at, how))
                end
            end
        end
    end

    return changed
end

-- the owner's line about the rules R.dropSleepAdds changed, once: nil when there is nothing (more) to tell. Said at the next plan
-- put in use (alliance_plans.lua plans.use) or the owner's next !squad word (squad.lua), whichever comes first
function R.takeSleepNote(id)
    local changed = R.sleepNotes[id]
    if changed == nil then
        return nil
    end

    R.sleepNotes[id] = nil
    return string.format('Sleep adds is no switch now. Your Rule Sets changed: %s.', table.concat(changed, '; '))
end

-- (2026-12-16) the sets R.dropSleepAdds changed are written back once through the store's own writer (squad_rulesets_store.lua
-- St.write, as a save of the Gambits window): the file no longer names the switch, so the change is made and told once, and
-- the revision the Gambits window reads (St.rev of the set as read) is the file's again. -> nothing; a failure goes to the log
local function writeSleepBack(path, ids)
    local okSt, St = pcall(require, 'modules/custom/lua/squad_rulesets_store')
    if not okSt or type(St) ~= 'table' or type(St.readRaw) ~= 'function' then
        return
    end

    St.recover(path)
    local raw, why = St.readRaw(path)
    if raw == nil then
        print(string.format('[squad] Rule Sets: the sets that named Sleep adds were not written back: %s', tostring(why)))
        return
    end

    local changed = 0
    for _, set in ipairs(raw.sets) do
        if type(set) == 'table' and ids[set.id] then
            changed = changed + R.dropSleepAdds(set)
        end
    end

    if changed == 0 then
        return
    end

    local wrote, how = St.write(raw, path)
    if not wrote then
        print(string.format('[squad] Rule Sets: the sets that named Sleep adds were not written back: %s', tostring(how)))
    end
end

-- the store as the file says it now (read, compiled and checked)
function R.loadFresh()
    local store = { byNum = {}, byId = {}, list = {}, problems = {} }
    package.loaded[R.DATA_MODULE] = nil
    local ok, data = pcall(require, R.DATA_MODULE)
    package.loaded[R.DATA_MODULE] = nil
    local converting = R.alliancesOn()
    local converted = {}

    if not ok then
        if not string.find(tostring(data), 'not found', 1, true) then
            store.problems[#store.problems + 1] = 'squad_rulesets_data.lua could not be read: ' .. tostring(data)
        end
    elseif type(data) ~= 'table' or data.format ~= R.STORE_FORMAT or data.version ~= R.VERSION or type(data.sets) ~= 'table' then
        store.problems[#store.problems + 1] = string.format("squad_rulesets_data.lua must return { format = '%s', version = %d, sets = { ... } }",
            R.STORE_FORMAT, R.VERSION)
    else
        for index, set in ipairs(data.sets) do
            if converting and R.dropSleepAdds(set) > 0 and type(set) == 'table' and set.id ~= nil then
                converted[set.id] = true
            end

            local problems = R.setProblems(set)
            if #problems == 0 and store.byNum[set.num] ~= nil then
                problems[#problems + 1] = 'num ' .. set.num .. ' is used by another set'
            end

            if #problems == 0 and store.byId[set.id] ~= nil then
                problems[#problems + 1] = 'id ' .. set.id .. ' is used by another set'
            end

            if #problems == 0 then
                store.byNum[set.num], store.byId[set.id] = set, set
                store.list[#store.list + 1] = set
            else
                store.problems[#store.problems + 1] = string.format('set %d (%s): %s', index,
                    type(set) == 'table' and tostring(set.id) or '?', table.concat(problems, '; '))
            end
        end
    end

    local text = table.concat(store.problems, '\n')
    if text ~= '' and text ~= lastProblems then
        print('[squad] Rule Sets: ' .. string.gsub(text, '\n', '\n[squad] Rule Sets: '))
    end

    lastProblems = text
    local _, path = R.dataText()
    if next(converted) ~= nil and path ~= nil then
        writeSleepBack(path, converted)
    end

    return store
end

-- ---------------------------------------------------------------- selection (per squad mate and main job)
function R.varName(mateId, jobId)
    return string.format('%s%d_%d', R.VAR_PREFIX, mateId, jobId)
end

function R.hashVarName(mateId, jobId)
    return string.format('%s%d_%d', R.HASH_PREFIX, mateId, jobId)
end

-- The check number of a set id: 1 .. 2^31-2, the same in LuaJIT and Lua 5.4 (fits a char var, which is int(11))
function R.idHash(id)
    local h = 7
    for i = 1, #id do
        h = (h * 31 + string.byte(id, i)) % 2147483647
    end

    return h == 0 and 1 or h
end

function R.selectedNum(player, mateId, jobId)
    local num = tonumber(player:getCharVar(R.varName(mateId, jobId))) or 0
    -- (2026-12-14) the Stock Alliance set chosen by hand counts only while alliances are on (xi.squad.alliancesOn): off, the
    -- member runs the Stock set and nothing reports the choice. The choice is kept for when they are on again.
    if num == R.ALLIANCE_NUM and not xi.squad.alliancesOn() then
        return 0
    end

    return num
end

-- Stores the choice; a set (table) also stores its id check number, nil/0 clears both
function R.select(player, mateId, jobId, set)
    local num = type(set) == 'table' and set.num or set or 0
    player:setCharVar(R.varName(mateId, jobId), num)
    player:setCharVar(R.hashVarName(mateId, jobId), type(set) == 'table' and R.idHash(set.id) or 0)
end

-- The set chosen for this mate and job: returns set, nil  or  nil, reason  (reason nil = nothing chosen).
-- The number finds the set; the id check number (when stored) must match, so a reused number is never followed. A set
-- that only got a new number is still found by its id. A choice without a check number (made before M1.1) uses the number.
-- quiet: say nothing in the server log (the Squads menu asks this every 15 s; see R.liveStatus)
function R.resolve(player, mateId, jobId, store, quiet)
    if player == nil or mateId == nil or mateId == 0 or jobId == nil then
        return nil, nil
    end

    return R.findChosen(R.selectedNum(player, mateId, jobId), tonumber(player:getCharVar(R.hashVarName(mateId, jobId))) or 0,
        jobId, store, quiet, mateId)
end

-- (alliances, 2026-12-14) the lookup behind R.resolve, also for a set a plan names (R.choice): the set with this number and
-- id check number for this job. set, nil  or  nil, reason (nil = nothing chosen: num 0, or a built-in set)
function R.findChosen(num, hash, jobId, store, quiet, mateId)
    if (num or 0) <= 0 then
        return nil, nil
    end

    store = store or R.load()
    local set = store.byNum[num]
    if set ~= nil and R.JOB_IDS[set.job] == jobId and (hash == 0 or R.idHash(set.id) == hash) then
        return set, nil
    end

    if hash ~= 0 then
        local found = {}
        for _, other in ipairs(store.list) do
            if R.JOB_IDS[other.job] == jobId and R.idHash(other.id) == hash then
                found[#found + 1] = other
            end
        end

        if #found == 1 then
            if not quiet then
                print(string.format('[squad] Rule Sets: mate %s: set %s now has number %d (was %d); following it by its id',
                    tostring(mateId), found[1].id, found[1].num, num))
            end
            return found[1], nil
        end
    end

    local reason = (set ~= nil and R.JOB_IDS[set.job] == jobId) and 'replaced' or 'gone'
    if not quiet then
        print(string.format('[squad] Rule Sets: mate %s has set %d chosen for job %d, but that set is %s; its job rules are used',
            tostring(mateId), num, jobId, reason == 'replaced' and 'now a different set' or 'not there or not valid'))
    end
    return nil, reason
end

-- Kept for M1 callers: the chosen set or nil
function R.selectedSet(player, mateId, jobId, store)
    local set = R.resolve(player, mateId, jobId, store)
    return set
end

-- ---------------------------------------------------------------- what a mate can use when it is called
-- Why one rule cannot be used by this mate now, or nil. Mirrors what squad.lua's applyRules/ruleAction would drop
-- (off, above the level, unknown names), plus the job ability check. On/off SWITCHES are deliberately not looked at:
-- turning magic off is the player's choice and must not bring the job rules back.
R.HELD_REASON = 'needs alliances, which are switched off'

function R.unusableReason(rule, m)
    if rule.on == false then
        return 'off'
    end

    -- (2026-12-16) held while alliances are switched off: left out of play, kept in the set
    if R.heldRow(rule) then
        return R.HELD_REASON
    end

    if (rule.level or 0) > m.level then
        return string.format('needs level %d', rule.level)
    end

    if rule.target == 'PARTY_FALLEN' and not R.fallenReady() then
        return 'a rule for a fallen party member needs the updated map server (xi_map)'
    end

    local action = rule.action
    local kind, name = action[1], action[2]
    -- Spells: only the NAME is checked here. A known spell is not guaranteed to be castable by this mate at its level
    -- (or from its sub job); that is left to the engine (spell::CanUseSpell in gambits_container.cpp), as for job rules.
    local magic = type(xi) == 'table' and rawget(xi, 'magic') or nil
    if kind == 'spell' and magic and type(magic.spell) == 'table' and magic.spell[name] == nil then
        return 'unknown spell ' .. name
    elseif kind == 'family' and magic and type(magic.spellFamily) == 'table' and magic.spellFamily[name] == nil then
        return 'unknown spell family ' .. name
    elseif kind == 'ja' then
        -- the shared rules (squad_ability_rules.lua), the same squad.lua addGambit applies; fail closed without them
        local rules = abilityRules()
        local id = rules and rules.idOf(name) or nil
        if rules == nil then
            return name .. ': the job ability rules (squad_ability_rules.lua) are not available'
        elseif id == nil then
            return 'unknown job ability ' .. name
        end

        return rules.reason(m, id, name)
    elseif kind == 'pact' then
        -- (2026-11-30) the pact's level and its avatar's (squad_summoner.lua); a Summoner main job only
        local entry, S = R.pactInfo(name)
        if entry == nil then
            return 'unknown Blood Pact ' .. tostring(name)
        elseif m.job ~= 15 then
            return 'a Blood Pact needs a Summoner main job'
        elseif not R.pactReady() then
            return 'Blood Pact rules need the updated map server (xi_map)'
        end

        local need = math.max(entry[3] or 1, (S and S.LEVEL and S.LEVEL[entry[1]]) or 1)
        if m.level < need then
            return string.format('%s needs level %d', name, need)
        elseif S and S.merited and entry.merit and not S.merited(name, nil, m.owner, m.owner) then
            return string.format('%s needs its merit', name)
        end
    elseif kind == 'pet' then
        -- (Gambits-only plan, phase 2c) its main job has that pet command, and the map server runs pet rows
        local jobPets = R.PET_JOBS[m.job or 0]
        local petCmd, petWhich = R.petSplit(name)
        local _, whichJob = R.petWhich(petCmd, petWhich)
        if whichJob ~= nil and whichJob ~= m.job then
            return string.format('%s is not a choice for its main job', tostring(petWhich))
        elseif jobPets == nil or not jobPets[petCmd] then
            return string.format('%s is not a pet command of its main job', tostring(name))
        elseif not R.petReady() then
            return 'pet commands need the updated map server (xi_map)'
        end
    elseif kind == 'sata' and not R.sataReady() then
        return 'Sneak + Trick Attack with a weapon skill needs the updated map server (xi_map)'
    elseif kind == 'ws' or kind == 'sata' then
        if not R.wsReady() then
            return 'weapon skill rules need the updated map server (xi_map)'
        elseif R.wsId(name) == nil then
            return 'unknown weapon skill ' .. tostring(name)
        end
    end

    return nil
end

-- The rules of a set this mate can use now: usable, dropped ({ index, reason })
-- (2026-12-13) R.rowOf[rule] = its row in the set (squad_rule_notes.lua: the rules left out are gone from the list after this)
R.rowOf = setmetatable({}, { __mode = 'k' })
function R.usableRules(set, m)
    local usable, dropped = {}, {}
    local bits = R.tacticBits(set) -- (alliances: the tactics the set names, for R.gateMarks)
    for i, rule in ipairs(set.rules) do
        if type(rule) == 'table' then
            R.rowOf[rule] = i
            R.bitsOf[rule] = bits
        end

        local reason = R.unusableReason(rule, m)
        if reason == nil then
            usable[#usable + 1] = rule
        elseif reason ~= 'off' then
            dropped[#dropped + 1] = { i, reason }
        end
    end

    return usable, dropped
end

local function tell(master, text)
    if master ~= nil and master.printToPlayer ~= nil then
        master:printToPlayer(text)
    end
end

-- ---------------------------------------------------------------- what a called mate actually runs (live status)
-- (2026-11-24) The Squads menu shows, per mate, what was really installed when the mate was called, next to what is
-- chosen now. It is written at the call (R.forMob, and squad.lua for a job Squads has no rules for) as LOCAL vars on the
-- mate itself: no char var, nothing saved, and it goes away with the mate (dismiss, zoning, Apply now). Nothing in
-- combat reads it.
--   SQUAD_RS_MARK  1 once written at this call (0: an older call path, an add-on's mate: "unknown", never "active")
--   SQUAD_RS_LIVE  the number of the set installed, 0 = job rules
--   SQUAD_RS_LIVEH / SQUAD_RS_LIVEF  that set's id check number / its rules' check number (an edit after the call)
--   SQUAD_RS_FB    why job rules: R.LIVE_FB
--   SQUAD_RS_DROP  rules of the set left out at this call (level, unknown names, abilities of neither job)
--   SQUAD_RS_SELN / SQUAD_RS_SELH  the choice (SQUAD_RS_ / SQUAD_RSH_ char vars) in force at the call
--   SQUAD_RS_JOB   the main job at the call;  SQUAD_RS_BEH  the Role and Mode (SQUAD_AI_) at the call
R.LIVE_FB = { NONE = 0, GONE = 1, REPLACED = 2, UNUSABLE = 3, NOJOB = 4 }

-- A check number of a set's rules (the same in LuaJIT and Lua 5.4): an edited set is noticed as not applied yet
local function serial(v)
    if type(v) ~= 'table' then
        return type(v) == 'string' and string.format('%q', v) or tostring(v)
    end

    local parts, keys = {}, {}
    for i = 1, #v do
        parts[#parts + 1] = serial(v[i])
    end

    for k in pairs(v) do
        if not (type(k) == 'number' and k >= 1 and k <= #v and k % 1 == 0) then
            keys[#keys + 1] = tostring(k)
        end
    end

    table.sort(keys)
    for _, k in ipairs(keys) do
        local value = v[k]
        if value == nil then
            value = v[tonumber(k)]
        end

        parts[#parts + 1] = k .. '=' .. serial(value)
    end

    return '{' .. table.concat(parts, ',') .. '}'
end

function R.fingerprint(set)
    return R.idHash(serial(type(set) == 'table' and set.rules or {}))
end

-- Written when a mate is called: set = the set installed (nil = job rules), fb = R.LIVE_FB, dropped = rules left out,
-- fromPlan = the plan in use chose it (SQUAD_RS_PLAN 1; alliances, 2026-12-14)
function R.markLive(mob, master, mateId, jobId, set, fb, dropped, fromPlan)
    if mob == nil or master == nil then
        return
    end

    -- (2026-12-15) the session record: the Rule Set this member's rules were built from
    local record = rawget(xi, 'record')
    if record ~= nil and next(record.sessions) ~= nil then
        local entity = type(mob) == 'table' and rawget(mob, 'entity') or mob
        pcall(record.rules, entity, master, set, fromPlan)
    end

    mob:setLocalVar('SQUAD_RS_MARK', 1)
    mob:setLocalVar('SQUAD_RS_STOCK', 0) -- (R.forMob sets it to 1 when the Stock set of the job is put in)
    mob:setLocalVar('SQUAD_RS_LIVE', set and set.num or 0)
    mob:setLocalVar('SQUAD_RS_LIVEH', set and R.idHash(set.id) or 0)
    mob:setLocalVar('SQUAD_RS_LIVEF', set and R.fingerprint(set) or 0)
    mob:setLocalVar('SQUAD_RS_FB', fb or R.LIVE_FB.NONE)
    mob:setLocalVar('SQUAD_RS_DROP', dropped or 0)
    mob:setLocalVar('SQUAD_RS_SELN', R.selectedNum(master, mateId, jobId)) -- (2026-12-14: as the live status reads it, alliances off too)
    mob:setLocalVar('SQUAD_RS_SELH', tonumber(master:getCharVar(R.hashVarName(mateId, jobId))) or 0)
    mob:setLocalVar('SQUAD_RS_JOB', jobId or 0)
    mob:setLocalVar('SQUAD_RS_BEH', tonumber(master:getCharVar('SQUAD_AI_' .. mateId)) or 0)
    mob:setLocalVar('SQUAD_RS_PLAN', fromPlan and 1 or 0)
end

local function findByHash(store, hash)
    if hash == 0 then
        return nil
    end

    for _, set in ipairs(store.list) do
        if R.idHash(set.id) == hash then
            return set
        end
    end

    return nil
end

-- What one squad mate runs now and what is chosen for its next call. mate = squad.lua's mate ({ id, mjob, ... }),
-- trust = the called mate or nil. Returns a table:
--   state  'off' (not called) | 'unknown' (called, nothing recorded) | 'addon' (an add-on owns it) |
--          'set' (the chosen set is running) | 'job' (job rules, none chosen) | 'fallback' (job rules: the chosen set
--          could not be used) | 'pending' (what runs differs from what is chosen: Apply now)
--   why    for 'pending': 'job' (main job changed), 'choice' (another set or none chosen), 'edited' (the set was
--          changed since), 'gone' (the running set is no longer saved), 'role' (Role/Mode changed; job rules only)
--   live / liveName, sel / selName, fb, dropped, liveJob
function R.liveStatus(player, mate, trust, store)
    store = store or R.load()
    local s = { state = 'off', why = '-', live = 0, liveName = '-', sel = 0, selName = '-', fb = 0, dropped = 0, liveJob = 0 }
    local selSet, selReason = R.resolve(player, mate.id, mate.mjob, store, true)
    s.sel = R.selectedNum(player, mate.id, mate.mjob)
    if selSet then
        s.sel, s.selName = selSet.num, selSet.name
    elseif s.sel == R.ALLIANCE_NUM then
        local allySet = R.stockSet(mate.mjob, 'alliance')
        s.selName = allySet and allySet.name or 'Stock Alliance'
    elseif selReason ~= nil then
        s.selName = '?' -- chosen, but no longer usable: the next call uses the job rules
    end

    if trust == nil then
        return s
    end

    if trust:getLocalVar('ADDON_OWNED') == 1 then
        s.state = 'addon'
        return s
    end

    if trust:getLocalVar('SQUAD_RS_MARK') ~= 1 then
        s.state = 'unknown'
        return s
    end

    s.live, s.fb, s.dropped, s.liveJob = trust:getLocalVar('SQUAD_RS_LIVE'), trust:getLocalVar('SQUAD_RS_FB'),
        trust:getLocalVar('SQUAD_RS_DROP'), trust:getLocalVar('SQUAD_RS_JOB')
    local liveSet = nil
    if s.live > 0 then
        liveSet = findByHash(store, trust:getLocalVar('SQUAD_RS_LIVEH'))
        s.liveName = liveSet and liveSet.name or '?'
    elseif trust:getLocalVar('SQUAD_RS_STOCK') ~= 0 then
        -- (Gambits-only plan, phase 2) no set of its own: the Stock set of its job runs (the state stays 'job' / 'fallback'
        -- for older menus; the name tells a newer one what "job rules" are now). (alliances) 2: the Stock Alliance set
        s.stock = true
        s.builtin = trust:getLocalVar('SQUAD_RS_STOCK') == 2 and 'alliance' or 'stock'
        local stock = R.stockSet(s.liveJob, s.builtin)
        s.liveName = stock and stock.name or string.format('Stock %s', R.jobName(s.liveJob))
    end

    s.fromPlan = trust:getLocalVar('SQUAD_RS_PLAN') == 1

    local pending = nil
    if s.liveJob ~= mate.mjob then
        pending = 'job'
    -- (2026-12-15, seen on a server) a local var is unsigned there: the Stock Alliance choice, -1, reads back 4294967295, so
    -- a member on it showed "Apply needed" for ever. Both sides are compared as unsigned numbers.
    elseif R.selectedNum(player, mate.id, mate.mjob) % 4294967296 ~= trust:getLocalVar('SQUAD_RS_SELN') % 4294967296
        or (tonumber(player:getCharVar(R.hashVarName(mate.id, mate.mjob))) or 0) ~= trust:getLocalVar('SQUAD_RS_SELH') then
        pending = 'choice'
    elseif s.live > 0 and liveSet == nil then
        pending = 'gone'
    elseif s.live > 0 and R.fingerprint(liveSet) ~= trust:getLocalVar('SQUAD_RS_LIVEF') then
        pending = 'edited'
    elseif s.live > 0 and selSet ~= nil and R.idHash(selSet.id) ~= trust:getLocalVar('SQUAD_RS_LIVEH') then
        pending = 'choice' -- (the same number now names another set: followed by its id at the next call)
    elseif s.live == 0 and (s.fb == R.LIVE_FB.GONE or s.fb == R.LIVE_FB.REPLACED) and selSet ~= nil then
        pending = 'choice' -- (the chosen set could not be found at the call, and now it can)
    elseif s.live == 0 and s.fb == R.LIVE_FB.NONE and selSet == nil
        and (tonumber(player:getCharVar('SQUAD_AI_' .. mate.id)) or 0) ~= trust:getLocalVar('SQUAD_RS_BEH') then
        pending = 'role'
    end

    if pending then
        s.state, s.why = 'pending', pending
    elseif s.live > 0 then
        s.state = 'set'
    elseif s.fb ~= R.LIVE_FB.NONE then
        s.state = 'fallback'
    else
        s.state = 'job'
    end

    return s
end

-- The Squads menu line (servermenu 1.26n): rs|<slot>|<state>|<why>|<live num>|<live name>|<chosen num>|<chosen name>|
-- <fallback reason>|<rules left out>|<job at the call>. Names lose | { } % and are cut to 40 characters. An older menu
-- ignores the line.
function R.panelLine(player, mate, trust, store, jobName)
    local s = R.liveStatus(player, mate, trust, store)
    local function clean(text)
        local out = string.gsub(tostring(text or '-'), '[|{}%%\r\n]', '/')
        out = string.sub(out, 1, 40)
        return out ~= '' and out or '-'
    end

    return string.format('rs|%d|%s|%s|%d|%s|%d|%s|%d|%d|%s', mate.slot, s.state, s.why, s.live, clean(s.liveName), s.sel,
        clean(s.selName), s.fb, s.dropped, s.liveJob ~= 0 and clean(jobName and jobName(s.liveJob) or R.jobName(s.liveJob)) or '-'), s
end

-- ---------------------------------------------------------------- the default (Stock) Rule Set of a job
-- (Gambits-only plan, phase 2) squad_default_sets.lua holds one Rule Set per main job, made from the Gambits editor's Stock
-- starters (kit dev/gambits-v2-squad/make_squad_default_sets.lua): what a member runs when no Rule Set is chosen for it.
-- Returns { num = 0, id = 'stock.WAR', name = 'Stock Warrior', job = 'WAR', stock = true, rules = { ... } } or nil (no file,
-- no set for that job). A rule this server cannot read (an older map server) is left out and logged once; a set is never
-- refused as a whole, so one unknown row cannot take the job's whole behaviour away. Read again at every call, like the
-- saved sets, so a changed file applies with Apply now.
-- (alliances, 2026-12-14) kind 'alliance': the job's Stock Alliance set (the file's `alliance` table: the Stock rows plus the
-- alliance rows), num R.ALLIANCE_NUM, id 'alliance.WAR', alliance = true. nil when the file has none (an older file).
R.DEFAULTS_MODULE = 'modules/custom/lua/squad_default_sets'
R.DEFAULTS_FORMAT = 'xifo-default-sets'
local lastStockProblems = ''
function R.stockSet(jobId, kind)
    local job = type(jobId) == 'number' and R.jobName(jobId) or jobId
    if R.JOB_IDS[job] == nil then
        return nil
    end

    package.loaded[R.DEFAULTS_MODULE] = nil
    local ok, data = pcall(require, R.DEFAULTS_MODULE)
    package.loaded[R.DEFAULTS_MODULE] = nil
    if not ok or type(data) ~= 'table' or data.format ~= R.DEFAULTS_FORMAT or type(data.sets) ~= 'table' then
        local text = 'squad_default_sets.lua could not be read: ' .. tostring(ok and 'not a default-sets file' or data)
        if text ~= lastStockProblems then
            print('[squad] Rule Sets: ' .. text)
            lastStockProblems = text
        end

        return nil
    end

    local ally = kind == 'alliance'
    local entry = ally and type(data.alliance) == 'table' and data.alliance[job] or (not ally and data.sets[job]) or nil
    if type(entry) ~= 'table' or type(entry.rules) ~= 'table' then
        return nil
    end

    local set =
    {
        format = R.SET_FORMAT, version = R.VERSION, num = ally and R.ALLIANCE_NUM or 0, id = string.format('%s.%s', ally and 'alliance' or 'stock', job),
        name = entry.name or string.format('Stock %s', job), job = job, stock = true, alliance = ally or nil, readonly = true,
        smnSettings = entry.smnSettings, rules = {},
    }

    local problems = {}
    for i, rule in ipairs(entry.rules) do
        local why = R.ruleProblems(rule)
        if #why == 0 and type(rule.action) == 'table' and rule.action[1] == 'pact' and job ~= 'SMN' then
            why = { 'a Blood Pact rule needs a Summoner (SMN) set' }
        end

        if #why == 0 and type(rule.action) == 'table' and rule.action[1] == 'pet'
            and not (R.PET_JOBS[R.JOB_IDS[job]] or {})[(R.petSplit(rule.action[2]))] then
            why = { job .. ' has no pet command ' .. tostring(rule.action[2]) }
        end

        -- (alliances, 2026-12-14) the Stock Raise rows reach the whole alliance by their own scope (the template says so,
        -- and the editor's Stock view shows it): nothing is changed here any more
        if #why == 0 then
            set.rules[#set.rules + 1] = rule
        else
            problems[#problems + 1] = string.format('%s rule %d left out: %s', set.name, i, table.concat(why, '; '))
        end
    end

    local text = table.concat(problems, '\n')
    if text ~= '' and text ~= lastStockProblems then
        print('[squad] Rule Sets: ' .. string.gsub(text, '\n', '\n[squad] Rule Sets: '))
        lastStockProblems = text
    end

    return set
end

-- The Stock set of a member's main job with only the rules it can use now (level, sub job, abilities): set, dropped count;
-- nil when the job has no Stock set. The set may hold no rule at all (a Beastmaster without a sub job): the member then
-- only fights, and the built-in lists are still not used.
-- (alliances) kind 'alliance': the Stock Alliance set, else the Stock set when the file has none
function R.stockFor(m, kind)
    local stock = kind == 'alliance' and R.stockSet(m.job, 'alliance') or R.stockSet(m.job)
    if stock == nil then
        return nil, 0
    end

    local usable, dropped = R.usableRules(stock, m)
    stock.total = #stock.rules
    stock.rules = usable
    return stock, #dropped
end

-- squad.lua calls this while a mate spawns. Returns the set to apply (with only the usable rules): the Rule Set chosen for
-- the mate, else the Stock set of its main job (set.stock = true). nil only when there is no Stock set either (the file
-- is missing): the built-in job rules then run, as before.
-- (2026-12-12, the owner) a warning said once: true the first time this player meets this key since the server started
R._told = R._told or {}
function R.firstTime(player, key)
    local okI, pid = pcall(function() return player:getID() end)
    local k = tostring(okI and pid or '?') .. '|' .. tostring(key)
    if R._told[k] then
        return false
    end

    R._told[k] = true
    return true
end

-- ---------------------------------------------------------------- which Rule Set a member runs: decided here only
-- (alliances, 2026-12-14; the owner: "a second built in gambit specifically for alliance gameplay", and "If the player has set
-- rules the characters should keep the rules they built ... I don't think we should swap out player defined rules in an
-- alliance automatically") In this order:
--   1. the plan in use, while its Rule Sets are in force (alliance_plans.lua plans.ruleSetOf): a set of the player's own, the
--      Stock Alliance set, or 'auto' (the built-in rules, whatever the member's own choice is);
--   2. the member's own choice (SQUAD_RS_ / SQUAD_RSH_): a set of the player's own, or the Stock Alliance set (R.ALLIANCE_NUM);
--   3. nothing chosen: the Stock Alliance set while the member stands in a formed alliance (the built-in tactic alliance is on
--      for it, the same test its rows' gates read), else the Stock set.
-- noPlan: leave the plan out (the set it names could not be found: the member keeps its usual choice).
-- -> { num = a set of the player's own (0 none, R.ALLIANCE_NUM the Stock Alliance set), hash = its id check number,
--      kind = 'alliance' | 'stock' (the built-in set that runs without a set of its own), plan = true when the plan chose }.
-- Reads no file: gambits_member.lua M.settingsKey asks it on every pass, so a member's rules are put in again when the
-- answer changes (an alliance formed or ended, a plan loaded, another choice).
R.ALLIANCE_NUM = -1
function R.choice(master, member, mateId, jobId, noPlan)
    local pick = { num = 0, hash = 0, kind = 'stock' }
    local ally = rawget(xi, 'alliance')
    local plans = type(ally) == 'table' and rawget(ally, 'plans') or nil
    local ref = nil
    if
        not noPlan and
        member ~= nil and
        type(plans) == 'table' and
        type(plans.ruleSetOf) == 'function'
    then
        local okP, found = pcall(plans.ruleSetOf, master, member, jobId)
        ref = okP and found or nil
    end

    if ref ~= nil then
        pick.plan = true
        if ref == 'alliance' then
            pick.num = R.ALLIANCE_NUM
        elseif type(ref) == 'table' then
            pick.num, pick.hash = tonumber(ref.num) or 0, tonumber(ref.hash) or 0
        end
    else
        pick.num = R.selectedNum(master, mateId, jobId)
        pick.hash = tonumber(master:getCharVar(R.hashVarName(mateId, jobId))) or 0
    end

    local inAlliance = false
    if
        member ~= nil and
        type(ally) == 'table' and
        type(ally.builtinTactics) == 'function'
    then
        local okA, on = pcall(ally.builtinTactics, member)
        inAlliance = okA and type(on) == 'table' and on.alliance == true
    end

    if pick.num == R.ALLIANCE_NUM or inAlliance then
        pick.kind = 'alliance'
    end

    return pick
end

-- squad.lua calls this while a mate spawns (and gambits_member.lua for a bot, a mate's body or you, through the same rule
-- build). R.choice decides; this only installs what it chose.
function R.forMob(mob)
    local master = mob:getMaster()
    local mateId = mob:getLocalVar('SQUAD_ID')
    if master == nil or mateId == 0 then
        return nil
    end

    local jobId = mob:getMainJob()
    -- owner = the player whose merits count for merit abilities (U13)
    -- (2026-12-18, Discord blitz "New squadmate merit abilities...") a body with the Owner Merits perk off: its own
    -- (squad_ability_rules.lua A.meritHolder)
    local rulesA = abilityRules()
    local holder = master
    if rulesA ~= nil and type(rulesA.meritHolder) == 'function' then
        local okH, who = pcall(rulesA.meritHolder, master, mob)
        holder = (okH and who ~= nil) and who or master
    end

    local m = { job = jobId, level = mob:getMainLvl(), subJob = mob:getSubJob() or 0, subLevel = mob:getSubLvl() or 0,
                owner = holder }
    -- (a bot's or a mate body's stand-in carries the character itself: the alliance it stands in is the character's)
    local entity = type(mob) == 'table' and rawget(mob, 'entity') or mob
    local pick = R.choice(master, entity, mateId, jobId)
    local set, reason = R.findChosen(pick.num, pick.hash, jobId, nil, false, mateId)
    if set == nil and pick.plan and reason ~= nil then
        -- (a set the plan names that is gone: the member keeps its usual choice; plan check names it)
        pick = R.choice(master, entity, mateId, jobId, true)
        set, reason = R.findChosen(pick.num, pick.hash, jobId, nil, false, mateId)
    end

    local function stock(fb, droppedOfChosen)
        local builtin, dropped = R.stockFor(m, pick.kind)
        -- (2026-12-08) the Stock set's own left-out rows are not counted as "skipped": it holds rows for several sub jobs and
        -- levels by design (/NIN, /WAR, /THF ...), so every mate would carry a "(2 rules skipped)" warning in the Squads
        -- menu for rows that were never meant for it. Rows of a set the player chose still count (droppedOfChosen).
        R.markLive(mob, master, mateId, jobId, nil, fb, droppedOfChosen or 0, pick.plan)
        -- (alliances) 1 the Stock set, 2 the Stock Alliance set (R.liveStatus names it)
        mob:setLocalVar('SQUAD_RS_STOCK', builtin and (builtin.alliance and 2 or 1) or 0)
        return builtin
    end

    if set == nil then
        -- (2026-12-12, the owner) said once per mate and reason until the server restarts, not at every call or zoning
        if reason ~= nil and R.firstTime(master, 'rs:' .. tostring(mateId) .. ':' .. tostring(jobId) .. ':' .. tostring(reason)) then
            tell(master, string.format('Squad: the Rule Set chosen for your %s squad mate is %s, so it uses the Stock set. See !squad ruleset.',
                R.jobName(jobId), reason == 'replaced' and 'now a different set' or 'no longer usable'))
        end

        return stock(reason == 'replaced' and R.LIVE_FB.REPLACED or (reason ~= nil and R.LIVE_FB.GONE or R.LIVE_FB.NONE))
    end

    local usable, dropped = R.usableRules(set, m)
    local held = 0
    for _, d in ipairs(dropped) do
        print(string.format('[squad] Rule Sets: mate %d, set %s rule %d left out this call: %s', mateId, set.id, d[1], d[2]))
        if d[2] == R.HELD_REASON then
            held = held + 1
        end
    end

    -- (2026-12-16) said once per set until the server restarts
    if
        held > 0 and
        R.firstTime(master, string.format('rsheld:%s', tostring(set.id)))
    then
        tell(master, string.format('Rule Set %d (%s): %d %s alliances, which are switched off; %s left out.', set.num, set.name, held,
            held == 1 and 'rule needs' or 'rules need', held == 1 and 'it is' or 'they are'))
    end

    if #usable == 0 then
        print(string.format('[squad] Rule Sets: mate %d, set %s has no rule it can use; the Stock set is used', mateId, set.id))
        tell(master, string.format('Squad: Rule Set %d (%s) has no rule your %s squad mate can use at level %d, so it uses the Stock set.',
            set.num, set.name, R.jobName(jobId), m.level))
        return stock(R.LIVE_FB.UNUSABLE, #dropped)
    end

    mob:setLocalVar('SQUAD_RS_STOCK', 0)

    R.markLive(mob, master, mateId, jobId, set, R.LIVE_FB.NONE, #dropped, pick.plan)
    if #dropped == 0 then
        return set
    end

    local copy = {}
    for k, v in pairs(set) do
        copy[k] = v
    end

    copy.total = #set.rules
    copy.rules = usable
    return copy
end

function R.jobName(jobId)
    for name, id in pairs(R.JOB_IDS) do
        if id == jobId then
            return name
        end
    end

    return tostring(jobId)
end

-- ---------------------------------------------------------------- !squad ruleset [slot] [number|off]
-- deps: { say = fn(player, text), findMate = fn(squad, slot), jobNames = { [id] = 'WHM' } } from squad.lua
function R.command(player, squad, slotArg, choiceArg, deps)
    local say = deps.say
    local store = R.load()

    if slotArg == nil or slotArg == '' then
        if #store.list == 0 then
            say(player, 'No Rule Sets yet (modules/custom/lua/squad_rulesets_data.lua).')
        end

        for _, set in ipairs(store.list) do
            say(player, string.format('Rule Set %d: %s (%s, %d rules) [%s]', set.num, set.name, set.job, #set.rules, set.id))
        end

        for _, problem in ipairs(store.problems) do
            say(player, 'Not usable: ' .. problem)
        end

        if not xi.squad.alliancesOn() then -- (2026-12-14: the lines before alliances)
            say(player, 'Use: !squad ruleset <slot> <number|off>   (applies when the mate is called again: Apply now)')
            return
        end

        say(player, 'Use: !squad ruleset <slot> <number|alliance|off>   (applies when the mate is called again: Apply now)')
        say(player, 'off: its built-in rules, the Stock set (the Stock Alliance set in a formed alliance). alliance: the Stock Alliance set always.')
        return
    end

    local mate = deps.findMate(squad, tonumber(slotArg) or 0)
    if mate == nil then
        say(player, 'No squad mate in that slot. Use !squad to list them.')
        return
    end

    local jobName = deps.jobNames[mate.mjob] or tostring(mate.mjob)
    local choice = string.lower(tostring(choiceArg or ''))

    if choice == '' then
        local set, reason = R.resolve(player, mate.id, mate.mjob, store)
        local text = 'its built-in rules: the Stock set, the Stock Alliance set in a formed alliance (no Rule Set)'
        if not xi.squad.alliancesOn() then
            text = 'its job rules (no Rule Set)' -- (2026-12-14: alliances switched off, as before them)
        end

        if R.selectedNum(player, mate.id, mate.mjob) == R.ALLIANCE_NUM then
            text = 'the Stock Alliance set, also outside an alliance'
        elseif set then
            text = string.format('Rule Set %d, %s [%s]', set.num, set.name, set.id)
        elseif reason == 'replaced' then
            text = 'its job rules: the Rule Set chosen earlier was replaced by a different set with the same number. Choose again'
        elseif reason == 'gone' then
            text = 'its job rules: the Rule Set chosen earlier is no longer usable. Choose again'
        end

        say(player, string.format('%s (%s): %s', mate.name, jobName, text))
        return
    end

    -- (fix 10, the owner) while a plan's Rule Sets are in force, the member's place in the plan in use takes the hand choice
    -- too (alliance_plans.lua plans.handChoice): else the plan's set would go on running after the answer below
    local ally = rawget(xi, 'alliance')
    local plans = type(ally) == 'table' and rawget(ally, 'plans') or nil
    local toPlan = type(plans) == 'table' and plans.handChoice or function()
        return false
    end

    -- (2026-12-16, the plan menu) with plans (xi.squad.plansOn) the choice is kept in the plan in use for the member's main job
    -- and runs at once: a New squadmate's body and a bot put their rules in again by themselves (gambits_member.lua
    -- M.settingsKey reads R.choice), so no call again and no Apply. The menu is told (alliance_members.lua S.changed)
    local plansOn = xi.squad.plansOn ~= nil and xi.squad.plansOn(player)
    local members = rawget(xi, 'alliance') ~= nil and rawget(xi.alliance, 'memberSettings') or nil
    local function kept(text)
        if not plansOn then
            say(player, text)
            return
        end

        say(player, (string.gsub(text, ' Call it again to apply %(Apply now%)%.', ' It takes it now.')))
        if type(members) == 'table' and type(members.changed) == 'function' then
            members.changed(player, mate, 'gambit')
        end
    end

    if choice == 'off' or choice == 'none' or choice == '0' then
        R.select(player, mate.id, mate.mjob, nil)
        toPlan(player, mate.name, 'auto', mate.mjob)
        kept(string.format('%s uses its %s job rules again. Call it again to apply (Apply now).', mate.name, jobName))
        return
    end

    -- (alliances, 2026-12-14) the built-in Stock Alliance set, chosen by hand: in a party too (it is just a set)
    -- (2026-12-15) with alliances switched off "alliance" is no number: the release's answer below
    if choice == 'alliance' and xi.squad.alliancesOn() then
        local allySet = R.stockSet(mate.mjob, 'alliance')
        if allySet == nil then
            say(player, 'This server has no Stock Alliance sets.')
            return
        end

        R.select(player, mate.id, mate.mjob, R.ALLIANCE_NUM)
        toPlan(player, mate.name, 'alliance', mate.mjob)
        kept(string.format('%s (%s) now follows %s, also outside an alliance. Call it again to apply (Apply now).', mate.name,
            jobName, allySet.name))
        return
    end

    local set = store.byNum[tonumber(choice) or -1]
    if set == nil then
        say(player, 'There is no usable Rule Set with that number. Use !squad ruleset to list them.')
        return
    end

    if R.JOB_IDS[set.job] ~= mate.mjob then
        say(player, string.format('Rule Set %d is for %s, but %s is a %s. Change its job first, or pick a %s set.',
            set.num, set.job, mate.name, jobName, jobName))
        return
    end

    R.select(player, mate.id, mate.mjob, set)
    toPlan(player, mate.name, { num = set.num, hash = R.idHash(set.id), job = set.job, name = set.name }, mate.mjob)
    kept(string.format('%s (%s) now follows Rule Set %d, %s [%s]. Call it again to apply (Apply now).',
        mate.name, jobName, set.num, set.name, set.id))
end

return R
