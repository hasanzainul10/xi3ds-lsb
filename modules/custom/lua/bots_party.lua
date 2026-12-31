-----------------------------------
-- FFXI Offline: bot players - playing their job in a party (step 4.3). Used by bots.lua and bots_hunt.lua.
--
-- A bot uses the same job profiles as your squad mates (squad.lua: the gambit lists for each job and level,
-- main job + sub job, including your own Gambits sheet rules), read through xi.v2.party.profileFor. Each line is
-- "target / condition / action": cure a party member under 75% HP, Protect whoever lacks it, Provoke when the
-- monster is not on the tank, Berserk when it is not up, Dia on the target, and so on. The bot checks them in
-- order (about every 2 seconds) and does the first one that fits, through the same packets a player sends
-- (spells it really knows, its MP, its job abilities). Weapon skills and skillchains stay with the fight brain.
-- (2026-11-28) Job abilities follow their own recast, spells that only go on their caster are cast on the bot, and the
-- targets know Ranged, lowest HP first and a Rule Set's include / exclude roles, as the squad mates' engine does.
-- Mages that do not melee (WHM, BLM, SMN, BRD) stay behind you instead of running to the monster.
-----------------------------------
require('modules/custom/v2/party') -- (Squadmates V2) xi.v2.party: the squad's shared party services, the only way in
require('modules/custom/v2/member') -- (Squadmates V2 step 3) xi.v2.member: where its settings live, control, perks
local P = {}

-- (Squadmates V2 step 3) the id the leader's SQUAD_*_<id> settings for this bot are stored under: a squad mate's body
-- reads its card's (one set of settings, no copy), any other bot its character id as before
local function settingsId(bot, leader)
    return xi.v2.member.settingsId(bot, leader)
end

local CHECK_EVERY = 2      -- seconds between two decisions
local CAST_WAIT   = 5      -- seconds after a spell before the next action
local JA_WAIT     = 2
local JA_RECAST   = 60     -- seconds before a job ability the server refused is tried again (or any, without a recast id)
local JA_RETRY    = 5      -- (2026-11-28) seconds after a use before its recast is looked at (it starts when the ability goes)
local RANGE       = 20     -- yalms: party members it helps

local NO_MELEE = { [3] = true, [4] = true, [10] = true, [15] = true, [20] = true, [21] = true } -- WHM, BLM, BRD, SMN, SCH, GEO
local TANKS = { [1] = true, [7] = true, [13] = true, [22] = true }    -- WAR, PLD, NIN, RUN
local CASTERS = { [3] = true, [4] = true, [5] = true, [10] = true, [15] = true, [16] = true, [20] = true, [21] = true }

local profiles = {}        -- ['job:lvl:sub:sublvl'] = gambit list
local families             -- [family id] = { spell ids, best last }

local function now()
    return os.time()
end

local function dist2(a, b)
    local pa, pb = a:getPos(), b:getPos()
    return (pa.x - pb.x) ^ 2 + (pa.z - pb.z) ^ 2
end

function P.available()
    return xi.v2.party ~= nil and type(xi.v2.party.profileFor) == 'function' and ai ~= nil and ai.c ~= nil
end

-----------------------------------
-- (2026-11-27, the user: "when they're in your party they're just like a squad mate ... when you recruit one you can
-- customize it") Settings for a bot player while it is in your party, as a squad mate's card has them: its party role
-- (tank / melee / mage / ranged, the same SQUAD_ROLE the squad mates' engine reads: J.inRole) and its fighting range
-- (melee / mid 15 / far 20 yalms). Set from the Squads menu's Bots tab or !bots set. In memory only, like the Rule Set
-- (below): gone when the bot leaves the party of the player who set it, or at a server restart; it then plays as before.
-----------------------------------
local opts = {}  -- [bot id] = { owner = char id, role = 0-4, range = 0-3 }
P.ROLE_NAMES  = { [0] = 'auto', 'tank', 'melee', 'mage', 'ranged' }
P.RANGE_NAMES = { [0] = 'job', 'melee', 'mid', 'far' }
local STAND_OFF = { [2] = 15, [3] = 20 }

local inPartyOf -- (defined below, with the Rule Sets)

local function optsOf(bot)
    local o = opts[bot:getID()]
    if o and not inPartyOf(bot, o.owner) then
        opts[bot:getID()] = nil
        pcall(function()
            bot:setLocalVar('SQUAD_ROLE', 0)
        end)
        return nil
    end

    return o
end

-- (unified gambits) the range the player chose for this bot with !squad range (SQUAD_RANGE_<bot id>, as for a squad mate):
-- 1 = melee, else its yalms from the monster; nil when none was chosen (or the engine does not run it)
local function squadRange(bot)
    local leaderId = bot:getLocalVar('GAMBIT_LEADER')
    local leader = leaderId ~= 0 and bot:getGambitsEnabled() and GetPlayerByID(leaderId) or nil
    -- (2026-12-16, plans) a Range a tactic or an order holds for it now goes first (alliance_calls.lua C.planValue)
    local alliance = rawget(xi, 'alliance')
    local calls = type(alliance) == 'table' and rawget(alliance, 'calls') or nil
    local planned = leader ~= nil and type(calls) == 'table' and type(calls.planValue) == 'function' and calls.planValue(bot, leader, 'range') or nil
    local choice = planned or (leader and leader:getCharVar('SQUAD_RANGE_' .. settingsId(bot, leader))) or 0
    if choice == 0 or SQUAD_RANGE_SPEC == nil then
        return nil
    end

    return SQUAD_RANGE_SPEC.yalms[choice]
end

-- (unified gambits, roadmap M4) where the squad's rule build puts a squad mate of the bot's job, set and role: the
-- TRUST_DISTANCE it chose (job stance, the Melee switch off, !squad range), kept by gambits_member.lua as GAMBIT_DIST
-- (+100; 0 = none), and whether its job has a spacing row (squad_space.lua). nil when the engine does not run the bot.
local function squadPlace(bot)
    local stored = bot:getGambitsEnabled() and bot:getLocalVar('GAMBIT_DIST') or 0
    if stored == 0 then
        return nil
    end

    local space = rawget(_G, 'SQUAD_SPACE')
    local row = space ~= nil and space.on ~= false and type(space.rowFor) == 'function' and space.rowFor(bot:getMainJob()) or nil
    return { dist = stored - 100, row = row }
end

function P.stayBack(bot)
    local chosen = squadRange(bot)
    if chosen ~= nil then
        return chosen > 0
    end

    local o = optsOf(bot)
    if o and o.range == 1 then
        return false
    elseif o and STAND_OFF[o.range] then
        return true
    end

    -- (unified gambits) as a squad mate: back at its job's spacing row, or at the distance its stance keeps (a bard's 6)
    local place = squadPlace(bot)
    if place ~= nil then
        return place.row ~= nil or place.dist ~= 0
    end

    return NO_MELEE[bot:getMainJob()] == true
end

-- yalms from the monster a bot set to mid or far range keeps (nil: its job's way)
function P.standOff(bot)
    local chosen = squadRange(bot)
    if chosen ~= nil then
        return chosen > 0 and chosen or nil
    end

    local o = optsOf(bot)
    if o and STAND_OFF[o.range] then
        return STAND_OFF[o.range]
    end

    -- (unified gambits) a job with a spacing row uses it (casterTurn reads it); otherwise the stance's distance in yalms
    local place = squadPlace(bot)
    if place ~= nil and place.row == nil and place.dist > 0 then
        return place.dist
    end

    return nil
end

-----------------------------------
-- (2026-11-30, Discord SprinklesAK B15: "bots I play with regularly should come back with the same Rule Set") what you
-- gave a bot is also saved on your character, per bot: [BotRS]<bot id> = set number * 100 + the bot's main job,
-- [BotOpt]<bot id> = role * 10 + range + 1 (0: nothing saved). When the bot plays in your party again (rejoins, after a
-- restart) it comes back, once per time it joins. "!bots gambit <Name> off" and auto/job settings forget them.
-----------------------------------
local restored = {} -- [bot id] = owner char id it was restored for (until it leaves that party)

local function remember(player, bot, key, value)
    pcall(function()
        player:setCharVar(key .. bot:getID(), value)
    end)
end

local function savedOpts(player, bot)
    local o = opts[bot:getID()]
    if o and o.owner == player:getID() and (o.role ~= 0 or o.range ~= 0) then
        remember(player, bot, '[BotOpt]', o.role * 10 + o.range + 1)
    else
        remember(player, bot, '[BotOpt]', 0)
    end
end

-- key 'role' (0-4) or 'range' (0-3); returns ok, text
function P.setOpt(player, bot, key, value)
    if not inPartyOf(bot, player:getID()) then
        return false, bot:getName() .. ' is not in your party.'
    end

    -- (Gambits-only plan, owner 2026-12-07: roles only in Gambits) a bot's role is its party role in the Gambits editor
    -- (SQUAD tab, Party roles), the same as a squad mate's; "!bots set <Name> role" no longer sets one
    if key == 'role' then
        return false, 'A bot\'s role is set in Gambits now: SQUAD tab, Party roles.'
    end

    local names = key == 'role' and P.ROLE_NAMES or (key == 'range' and P.RANGE_NAMES) or nil
    if not names or names[value] == nil then
        return false, 'Usage: !bots set <Name> role auto|tank|melee|mage|ranged   or   !bots set <Name> range job|melee|mid|far'
    end

    local o = opts[bot:getID()]
    if not o or o.owner ~= player:getID() then
        o = { owner = player:getID(), role = 0, range = 0 }
        opts[bot:getID()] = o
    end

    o[key] = value
    if key == 'role' then
        pcall(function()
            bot:setLocalVar('SQUAD_ROLE', value)
        end)
    end
    savedOpts(player, bot)

    local what = key == 'role' and (value == 0 and 'its role by its job' or ('the ' .. names[value] .. ' role'))
        or (value == 0 and 'the range its job likes' or (names[value] .. ' range'))
    return true, string.format('%s takes %s while it is in your party.', bot:getName(), what)
end

-- role, range (0 = not set)
function P.optOf(bot)
    local o = optsOf(bot)
    return o and o.role or 0, o and o.range or 0
end

-- what a party member counts as: an explicit role (bots and squad mates, SQUAD_ROLE), else its main job
local function roleOf(m)
    local ok, r = pcall(function()
        return m:getLocalVar('SQUAD_ROLE')
    end)
    return (ok and tonumber(r)) or 0
end

-----------------------------------
-- (2026-11-27, the user) A Rule Set for a bot player while it is in your party: the Squads menu's Bots tab, or
-- !bots gambit <Name> <set number|off>. Any Rule Set of the bot's main job (the ones the Gambits editor makes for squad
-- mates). It lasts while the bot is in the party of the player who chose it and keeps the same main job; then the bot
-- is back on its job rules. Never saved: it is gone after a server restart too. The rules a bot cannot use at its level
-- are left out (as for squad mates); conditions a bot cannot judge make that rule never fire (see one() above).
-----------------------------------
local temp = {} -- [bot id] = { owner = char id, num, job, key, list, name }
local synced = {} -- [bot id] = the Rule Set number this file last wrote as the squad's choice (syncRuleSet)

local function rulesetsMod()
    local ok, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    return (ok and type(R) == 'table') and R or nil
end

-- (alliances, 2026-12-13) or in the owner's alliance: the settings and Rule Set a player gave a bot hold in party 2 and 3
-- too (outside an alliance getAlliance is the party)
inPartyOf = function(bot, ownerId)
    -- Do not let an old temporary bot setting override a visiting squadmate's Gambits.
    local visitor = xi.v2.member.visitorOwner and xi.v2.member.visitorOwner(bot:getID())
    if visitor and visitor ~= ownerId then
        return false
    end

    local ok, party = pcall(function()
        return xi.v2.party.alliancesOn() and bot:getAlliance() or bot:getParty() -- (the party alone with alliances switched off)
    end)
    if ok and type(party) == 'table' then
        for _, m in pairs(party) do
            if m:getID() == ownerId then
                return true
            end
        end
    end

    -- (alliances, step A6) a member the owner controls in another party of its alliance keeps the Rule Set and the
    -- settings chosen for it (alliance.lua; nothing changes without an alliance)
    local alliance = rawget(xi, 'alliance')
    local owner = type(alliance) == 'table' and type(alliance.controls) == 'function' and GetPlayerByID(ownerId) or nil
    if owner ~= nil then
        local okC, controls = pcall(alliance.controls, owner, bot)
        return okC and controls == true and alliance.partyOf(bot) ~= 1
    end

    return false
end

-- the rules of a Rule Set this bot can use at its jobs and levels (as for a squad mate: R.usableRules), or nil
local function usableRules(bot, set)
    local R = rulesetsMod()
    if not R or type(xi.v2.party) ~= 'table' or type(xi.v2.party.profileFromRules) ~= 'function' then
        return nil
    end

    local m = { job = bot:getMainJob(), level = bot:getMainLvl(), subJob = bot:getSubJob() or 0, subLevel = bot:getSubLvl() or 0,
                owner = bot }
    local ok, usable = pcall(R.usableRules, set, m)
    if not ok or type(usable) ~= 'table' or #usable == 0 then
        return nil
    end

    return usable
end

local function buildFromSet(bot, set)
    local usable = usableRules(bot, set)
    if not usable then
        return nil
    end

    local list = xi.v2.party.profileFromRules(bot:getMainLvl(), usable)
    return #list > 0 and list or nil
end

-- the gambit list of the Rule Set chosen for this bot, or nil (none, or no longer valid: then it is dropped)
local function tempProfile(bot)
    local t = temp[bot:getID()]
    if not t then
        return nil
    end

    if bot:getMainJob() ~= t.job or not inPartyOf(bot, t.owner) then
        temp[bot:getID()] = nil
        return nil
    end

    local key = string.format('%d:%d:%d', bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl())
    if t.key ~= key then
        t.key, t.list = key, buildFromSet(bot, t.set)
    end

    return t.list
end

local engineKeys = {} -- [bot id] = which rules are in its gambit engine now (P.engineDrives)

-- (bots.lua, every think while it has no real player to follow) the Rule Set and the settings end with the party
function P.dropIfLeft(bot)
    -- (2026-12-06 review) only an engine you led ends with your party: a bot that is its own leader (alone) or follows a bot
    -- leader keeps its engine and its rules (stopping it here rebuilt every solo bot's rules each second)
    local lead = bot:getLocalVar('GAMBIT_LEADER')
    if lead ~= 0 and lead ~= bot:getID() and not BotIsBot(lead) then
        P.engineStop(bot)
    end

    local mark = restored[bot:getID()]
    if mark and not inPartyOf(bot, mark) then
        restored[bot:getID()] = nil      -- (2026-11-30) it left that party: restored again when it next joins
    end
    optsOf(bot)
    local t = temp[bot:getID()]
    if t and not inPartyOf(bot, t.owner) then
        temp[bot:getID()] = nil
    end
end

-- player chooses set number num (nil = off) for bot; returns ok, text
function P.setTemp(player, bot, num)
    if not inPartyOf(bot, player:getID()) then
        return false, bot:getName() .. ' is not in your party.'
    end

    if num == nil then
        temp[bot:getID()] = nil
        remember(player, bot, '[BotRS]', 0)
        -- (unified gambits) and the squad's own choice for it in this job, which the gambit engine's rules follow
        local Rs = rulesetsMod()
        if Rs then
            player:setCharVar(Rs.varName(bot:getID(), bot:getMainJob()), 0)
            player:setCharVar(Rs.hashVarName(bot:getID(), bot:getMainJob()), 0)
        end

        -- (fix 10, the owner) and its place in the plan in use, while the plan's sets are in force (plans.handChoice)
        local plansOff = rawget(xi, 'alliance') and rawget(xi.alliance, 'plans') or nil
        if type(plansOff) == 'table' and type(plansOff.handChoice) == 'function' then
            plansOff.handChoice(player, bot:getName(), 'auto')
        end

        return true, bot:getName() .. ' is back on its own job rules.'
    end

    local R = rulesetsMod()
    if not R then
        return false, 'Rule Sets are not available on this server.'
    end

    local set = R.load().byNum[num]
    local jobName = R.jobName(bot:getMainJob())
    if not set then
        return false, 'There is no Rule Set ' .. num .. '.'
    elseif set.job ~= jobName then
        return false, string.format('Rule Set %d is for %s; %s is a %s.', num, tostring(set.job), bot:getName(), jobName)
    end

    temp[bot:getID()] = { owner = player:getID(), num = num, job = bot:getMainJob(), set = set, name = set.name }
    if tempProfile(bot) == nil then
        temp[bot:getID()] = nil
        return false, string.format('%s can use none of the rules of Rule Set %d at level %d.', bot:getName(), num, bot:getMainLvl())
    end
    remember(player, bot, '[BotRS]', num * 100 + bot:getMainJob())
    -- (fix 10, the owner) and its place in the plan in use, while the plan's sets are in force (plans.handChoice)
    local plansOn = rawget(xi, 'alliance') and rawget(xi.alliance, 'plans') or nil
    if type(plansOn) == 'table' and type(plansOn.handChoice) == 'function' then
        plansOn.handChoice(player, bot:getName(), { num = set.num, hash = R.idHash(set.id), job = set.job, name = set.name })
    end

    local text = string.format('%s uses Rule Set %d (%s) while it is in your party.', bot:getName(), num, tostring(set.name))
    -- (2026-11-30, Discord SprinklesAK) say which rules a bot cannot use, instead of leaving them silently unused
    -- (2026-12-11, Gambits on bot bodies H) only when the Lua rules run it (P.ENGINE = false): the gambit engine judges every
    -- condition, so with it on (the default) the warning was wrong. (A charmed bot does nothing at all: bots.lua stops it.)
    local ok, missed = false, {}
    if P.ENGINE == false then
        ok, missed = pcall(P.unjudged, set, R.condList)
    end

    if ok and #missed > 0 then
        local parts = {}
        for i, m in ipairs(missed) do
            if i > 5 then
                parts[#parts + 1] = '...'
                break
            end

            parts[#parts + 1] = string.format('%d (%s)', m.rule, m.cond)
        end

        text = text .. ' Bots cannot judge some conditions, so these rules never fire: ' .. table.concat(parts, ', ') .. '.'
    end

    return true, text
end

-- (bots.lua, while the bot plays with its real player) bring back what that player saved for it, once per joining.
-- Returns the text told to the player, or nil.
function P.restore(bot, player)
    local id = bot:getID()
    if restored[id] == player:getID() then
        return nil
    end
    restored[id] = player:getID()
    local said = {}
    local okOpt, packed = pcall(function()
        return player:getCharVar('[BotOpt]' .. id)
    end)
    packed = okOpt and tonumber(packed) or 0
    local o = opts[id]
    if packed > 0 and not (o and o.owner == player:getID()) then
        local v = packed - 1
        local role, range = math.floor(v / 10), v % 10
        if P.ROLE_NAMES[role] ~= nil and P.RANGE_NAMES[range] ~= nil then
            -- (roles only in Gambits) a role saved with the old "!bots set role" is not put back: the party role chosen
            -- in Gambits (or the bot's job) counts
            role = 0
            opts[id] = { owner = player:getID(), role = role, range = range }
            if range ~= 0 then
                said[#said + 1] = P.RANGE_NAMES[range] .. ' range'
            end
        end
    end
    local okRs, rs = pcall(function()
        return player:getCharVar('[BotRS]' .. id)
    end)
    rs = okRs and tonumber(rs) or 0
    local t = temp[id]
    if rs > 0 and not (t and t.owner == player:getID()) then
        local num, job = math.floor(rs / 100), rs % 100
        local R = rulesetsMod()
        local set = R and R.load().byNum[num]
        -- only for the job it was chosen for, and only while that Rule Set still exists for that job
        if set and job == bot:getMainJob() and set.job == R.jobName(job) then
            temp[id] = { owner = player:getID(), num = num, job = job, set = set, name = set.name }
            if tempProfile(bot) ~= nil then
                said[#said + 1] = string.format('Rule Set %d (%s)', num, tostring(set.name))
            else
                temp[id] = nil
            end
        end
    end
    if #said > 0 then
        local text = string.format('%s is back on %s, as you set it last time. (!bots gambit %s off / !bots set to change it)',
            bot:getName(), table.concat(said, ', '), bot:getName())
        pcall(function()
            player:printToPlayer('[Bots] ' .. text, (xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 29)
        end)
        return text
    end
    return nil
end

-- the set chosen for bot now: number, name (or nil)
function P.tempOf(bot)
    local t = temp[bot:getID()]
    if t and tempProfile(bot) ~= nil then
        return t.num, t.name
    end

    return nil
end

-- every Rule Set for a job name ('WHM'): { { num, name }, ... }
function P.setsFor(jobName)
    local R = rulesetsMod()
    local out = {}
    if R then
        for _, set in ipairs(R.load().list) do
            if set.job == jobName then
                out[#out + 1] = { num = set.num, name = set.name }
            end
        end
    end

    table.sort(out, function(a, b)
        return a.num < b.num
    end)
    return out
end

local function profileOf(bot)
    local chosen = tempProfile(bot)
    if chosen then
        return chosen
    end

    local key = string.format('%d:%d:%d:%d', bot:getMainJob(), bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl())
    if not profiles[key] then
        local ok, list = pcall(xi.v2.party.profileFor, bot:getMainJob(), bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl())
        profiles[key] = (ok and type(list) == 'table') and list or {}
    end

    return profiles[key]
end

-----------------------------------
-- (unified gambits, 2026-12-05) While a bot plays with a real player, the squad mates' own gambit engine runs its job: the
-- same C++ engine and the same rules (its job profile, or the Rule Set chosen for it), put in by the same squad.lua code a
-- squad mate's go through, so a rule does on a bot what it does on a squad mate: every condition, target and weapon skill
-- setting the engine knows. It acts on the bot's AI tick through the player's own action rules (learned spells, recasts and
-- charges, the lock after a spell). The bot's brain (bots.lua) still moves it, engages and rests. P.ENGINE = false: the Lua
-- rules below (P.act's own loop), as before.
-----------------------------------
P.ENGINE = true
P.ENGINE_SOLO = true -- (2026-12-06) a bot hunting alone runs the engine as its own leader; false = the old Lua path for it

local GM = require('modules/custom/lua/gambits_member')

-- the Rule Set chosen for the bot in this party (P.setTemp), as the squad's own choice for this member and job, so the rule
-- build finds it the way it finds a mate's (squad_rulesets.lua R.forMob)
local function syncRuleSet(leader, bot)
    local R = rulesetsMod()
    if not R then
        return
    end

    local id, job = bot:getID(), bot:getMainJob()
    local chosen = tempProfile(bot) and temp[id] or nil
    if chosen == nil then
        return -- (none chosen here: a set chosen the squad way, !squad ruleset or the editor, stays)
    end

    local squadNum = tonumber(leader:getCharVar(R.varName(id, job))) or 0
    if squadNum == chosen.num then
        synced[id] = chosen.num
        return
    end

    -- (2026-12-07, manual test: a set chosen for Nanaya in the editor went back to the old one within seconds) once this
    -- choice was written, a different squad choice is newer (the editor or !squad ruleset changed it): the bot takes that
    -- one, instead of this sync writing the old one back
    if synced[id] == chosen.num then
        synced[id] = nil
        P.setTemp(leader, bot, squadNum > 0 and squadNum or nil)
        return
    end

    leader:setCharVar(R.varName(id, job), chosen.num)
    leader:setCharVar(R.hashVarName(id, job), R.idHash(chosen.set.id))
    synced[id] = chosen.num
end

-- true while the gambit engine runs this bot's job (switched on, the leader named and the rules put in here)
function P.engineDrives(bot, leader)
    if
        not P.ENGINE or leader == nil or type(bot.setGambitsEnabled) ~= 'function' or not P.available()
    then
        return false
    end

    local id = bot:getID()
    if not bot:getGambitsEnabled() then
        engineKeys[id] = nil -- (a new entity after a zone change, or after a charm: the rules go in again)
    end

    bot:setGambitsEnabled(true, leader)
    if not bot:getGambitsEnabled() then
        return false -- (charmed: bots.lua already stops a charmed bot before it acts, so nothing runs until it is itself again)
    end

    bot:setLocalVar('GAMBIT_LEADER', leader:getID())
    syncRuleSet(leader, bot)
    -- (Gambits-only plan: weapon skills only by rules) no skillchain role from squad.lua: its Rule Set (its own or the Stock
    -- set) opens and closes skillchains, as for a squad mate

    local key = string.format('%d:%d:%d:%d:%d:%s', leader:getID(), bot:getMainJob(), bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl(),
        GM.settingsKey(leader, bot))
    if engineKeys[id] == key then
        return true
    end

    engineKeys[id] = key
    local chosen = tempProfile(bot) and temp[id] or nil
    if type(xi.v2.party.spawnRules) ~= 'function' and chosen then
        -- (an older squad.lua: the chosen set the old way)
        bot:removeAllGambits()
        local usable = usableRules(bot, chosen.set)
        if usable then
            xi.v2.party.profileFromRules(bot:getMainLvl(), usable, GM.target(bot))
        end

        return true
    end

    GM.install(bot, leader)
    -- (2026-12-06, parity audit: skillchain call-out) its weapon skill opened a skillchain: it tells the party, as a squad mate
    -- does ("Opening with Fast Blade, close it!"), at most every 8 s
    bot:addListener('WEAPONSKILL_USE', 'BOT_SC_CALL', function(b, target, skill)
        pcall(P.skillchainCall, b, target, skill)
    end)

    return true
end

local wsNames
function P.skillchainCall(bot, target, skill)
    if
        target == nil or os.time() < bot:getLocalVar('BOT_SC_SAID') or type(BotChat) ~= 'function'
    then
        return
    end

    local effect = target:getStatusEffect(xi.effect.SKILLCHAIN)
    if effect == nil or effect:getTier() ~= 0 or #(bot:getParty() or {}) <= 1 then
        return -- (it closed one: the game says "Skillchain: ..."; alone: nobody to close it)
    end

    if wsNames == nil then
        wsNames = {}
        for key, value in pairs(xi.weaponskill or {}) do
            wsNames[value] = string.gsub(string.gsub(string.lower(key), '_', ' '), '(%a)(%w*)', function(a, b)
                return string.upper(a) .. b
            end)
        end
    end

    bot:setLocalVar('BOT_SC_SAID', os.time() + 8)
    local name = wsNames[skill and skill:getID() or 0] or 'a weapon skill'
    local lines = { 'Opening with %s, close it!', '%s, go!', 'Opener: %s' }
    BotChat(bot:getID(), 4, string.format(lines[math.random(1, #lines)], name))
end

-- the engine lets go of this bot (it left the party, or P.ENGINE was switched off)
function P.engineStop(bot)
    engineKeys[bot:getID()] = nil
    bot:setLocalVar('GAMBIT_LEADER', 0)
    if type(rawget(_G, 'BotAutoAttack')) == 'function' then
        BotAutoAttack(bot:getID(), true) -- (2026-12-12) its normal attacks are its own again (gambits_member.lua M.autoAttack)
    end

    -- (2026-12-06 review) what the squad's rule build set on it goes with the engine (the old Lua path reads its own)
    bot:setLocalVar('SQUAD_PACT_RULES', 0)
    bot:setLocalVar('SQUAD_SATA_MANAGED', 0)
    -- (Gambits-only plan) its pet and weapon skills go back to bots_pets.lua and bots_hunt.lua
    bot:setLocalVar('SQUAD_HAS_SET', 0)
    bot:setLocalVar('SQUAD_PET_BYRULES', 0)
    bot:setLocalVar('SQUAD_PET_RULES', 0)
    bot:setLocalVar('SQUAD_WS_BYRULES', 0)
    bot:setLocalVar('SQUAD_WS_RULES', 0)
    if type(bot.getGambitsEnabled) == 'function' and bot:getGambitsEnabled() then
        bot:setGambitsEnabled(false)
    end
end

-- every spell of a family, lowest first (once)
local function familySpells(fam)
    if not families then
        families = {}
        for id = 1, 1023 do
            local ok, f = pcall(function()
                local s = GetSpell(id)
                return s and s:getSpellFamily() or nil
            end)
            if ok and f and f ~= 0 then
                families[f] = families[f] or {}
                table.insert(families[f], id)
            end
        end
    end

    return families[fam] or {}
end

local function mpCost(id)
    local ok, c = pcall(function()
        return GetSpell(id):getMPCost()
    end)
    return (ok and c) or 0
end

-- (2026-11-24, Mikoto: a healer bot stopped healing once level sync brought it down) knowing the spell is not enough:
-- its main or support job has to be high enough for it NOW. Synced down, it still knows Cure III and picked it every
-- time, the server refused it, and it never fell back to Cure II.
local function levelOk(bot, id)
    local ok, fit = pcall(function()
        local sp = GetSpell(id)
        if not sp then
            return true
        end

        local main = sp:getLevel(bot:getMainJob())
        if main ~= nil and main > 0 and main < 255 and main <= bot:getMainLvl() then
            return true
        end

        local subJob = bot:getSubJob()
        if subJob == nil or subJob == 0 then
            return false
        end

        local sub = sp:getLevel(subJob)
        return sub ~= nil and sub > 0 and sub < 255 and sub <= bot:getSubLvl()
    end)
    return not ok or fit
end

local function canCast(bot, id)
    return bot:hasSpell(id) and bot:getMP() >= mpCost(id) and levelOk(bot, id)
end

-----------------------------------
-- conditions
-----------------------------------
local function hasTop(entity, mob)
    if not mob then
        return false
    end

    local t = mob:getTarget()
    return t ~= nil and t:getID() == entity:getID()
end

local check -- forward

-- (2026-11-30, Discord SprinklesAK "Self: MP >= 50%" on a bot never fired) a condition with its own subject comes as
-- id + subject * ai.SUBJECT_STEP (squad.lua applyRules; 1 = the one acting, 2 = its enemy), as the squad engine reads it
-- (squad_cond_subject.h). Returns the plain id and who it is about (nil: an enemy subject with no enemy).
local function subjectOf(kind, who, ctx)
    local step = ai.SUBJECT_STEP or 0x1000
    if type(kind) ~= 'number' or kind < step then
        return kind, who, false
    end

    local subject = math.floor(kind / step)
    kind = kind % step
    if subject == 1 then
        return kind, ctx.self, true
    elseif subject == 2 then
        return kind, ctx.mob, true
    end

    return kind, who, true
end

local function one(c, who, ctx)
    local value = c[2] or 0
    local C = ai.c
    local kind, explicit
    kind, who, explicit = subjectOf(c[1], who, ctx)
    if who == nil then
        return false -- (about the enemy, and there is none)
    end

    -- MP checks on a line aimed at the monster ("nuke while I have MP") are about the caster, not the monster: a
    -- black mage's "MP 0% or more" was asked of the monster (no MP at all), so it never cast (2026-11-17).
    -- Not when the condition names its subject: "Self: MP" is the bot anyway, "Enemy: MP" means the monster.
    if not explicit and (kind == C.MPP_LT or kind == C.MPP_GTE) and ctx.self and ctx.mob and who == ctx.mob then
        who = ctx.self
    end
    if kind == C.ALWAYS then
        return true
    elseif kind == C.HPP_LT then
        return who:getHPP() < value
    elseif kind == C.HPP_GTE then
        return who:getHPP() >= value
    elseif kind == C.MPP_LT then
        return who:getMaxMP() > 0 and who:getMPP() < value
    elseif kind == C.MPP_GTE then
        return who:getMaxMP() > 0 and who:getMPP() >= value
    elseif kind == C.TP_LT then
        return who:getTP() < value
    elseif kind == C.TP_GTE then
        return who:getTP() >= value
    elseif kind == C.LVL_LT then
        return who:getMainLvl() < value
    elseif kind == C.LVL_GTE then
        return who:getMainLvl() >= value
    elseif kind == C.STATUS then
        return who:hasStatusEffect(value)
    elseif kind == C.NOT_STATUS then
        return not who:hasStatusEffect(value)
    elseif kind == C.HAS_TOP_ENMITY then
        return hasTop(who, ctx.mob)
    elseif kind == C.NOT_HAS_TOP_ENMITY then
        return ctx.mob ~= nil and not hasTop(who, ctx.mob)
    elseif kind == C.RANDOM then
        return math.random(100) <= value
    elseif kind == C.PT_HAS_TANK then
        return ctx.tank ~= nil
    elseif kind == C.NOT_PT_HAS_TANK then
        return ctx.tank == nil
    elseif kind == C.HP_MISSING then
        return (who:getMaxHP() - who:getHP()) >= value
    elseif C.STATUS_FLAG ~= nil and kind == C.STATUS_FLAG then
        return who:hasStatusEffectByFlag(value) -- (e.g. something Erase can remove)
    elseif C.IS_ECOSYSTEM ~= nil and kind == C.IS_ECOSYSTEM then
        return who.getEcosystem ~= nil and who:getEcosystem() == value
    elseif C.NOT_SC_AVAILABLE ~= nil and kind == C.NOT_SC_AVAILABLE then
        return true  -- (a bot can't see an open skillchain: treated as none, so a BLM's "nuke when no skillchain" works)
    -- (2026-11-30) conditions of the Gambits editor a bot can judge as the squad engine does (gambits_container.cpp CheckTrigger)
    elseif C.HAS_MP ~= nil and kind == C.HAS_MP then
        return who:getMaxMP() > 0
    elseif C.HAS_MP_MPP_LT ~= nil and kind == C.HAS_MP_MPP_LT then
        return who:getMaxMP() > 0 and who:getMPP() < value
    elseif C.HAS_MP_MPP_GTE ~= nil and kind == C.HAS_MP_MPP_GTE then
        return who:getMaxMP() > 0 and who:getMPP() >= value
    elseif C.MOD_LT ~= nil and kind == C.MOD_LT then
        return who:getMod(value % 65536) < math.floor(value / 65536) -- (mod id + number * 65536: Utsusemi shadows ...)
    elseif C.ERASABLE ~= nil and kind == C.ERASABLE then
        return xi.effectFlag ~= nil and xi.effectFlag.ERASABLE ~= nil and who:hasStatusEffectByFlag(xi.effectFlag.ERASABLE)
    elseif C.ENEMY_ECOSYSTEM ~= nil and kind == C.ENEMY_ECOSYSTEM then
        -- (as ENEMY_FAMILY in the engine: the rule's target when it is a monster, else the enemy the bot fights)
        local foe = (xi.objType ~= nil and who:getObjType() == xi.objType.MOB) and who or ctx.mob
        return foe ~= nil and foe.getEcosystem ~= nil and foe:getEcosystem() == value
    elseif C.NOT_ENEMY_ECOSYSTEM ~= nil and kind == C.NOT_ENEMY_ECOSYSTEM then
        -- (2026-12-06) the same enemy, of another ecosystem; no enemy = false, as in the engine
        local foe = (xi.objType ~= nil and who:getObjType() == xi.objType.MOB) and who or ctx.mob
        return foe ~= nil and foe.getEcosystem ~= nil and foe:getEcosystem() ~= value
    elseif C.WAKE ~= nil and kind == C.WAKE then
        return true -- (only a marker)
    elseif C.OUT_OF_COMBAT ~= nil and kind == C.OUT_OF_COMBAT then
        return not ctx.self:isEngaged() and (ctx.leader == nil or not ctx.leader:isEngaged())
    end

    return false -- (conditions a bot cannot judge: skipped; P.unjudged names them when a Rule Set is chosen)
end

-- (2026-11-30) the Rule Set conditions one() above cannot judge: a rule with one never fires for a bot
local JUDGED = { ALWAYS = true, HPP_LT = true, HPP_GTE = true, MPP_LT = true, MPP_GTE = true, TP_LT = true, TP_GTE = true,
                 LVL_LT = true, LVL_GTE = true, STATUS = true, NOT_STATUS = true, HAS_TOP_ENMITY = true, NOT_HAS_TOP_ENMITY = true,
                 RANDOM = true, PT_HAS_TANK = true, NOT_PT_HAS_TANK = true, HP_MISSING = true, STATUS_FLAG = true,
                 IS_ECOSYSTEM = true, NOT_SC_AVAILABLE = true, HAS_MP = true, HAS_MP_MPP_LT = true, HAS_MP_MPP_GTE = true,
                 MOD_LT = true, ERASABLE = true, ENEMY_ECOSYSTEM = true, WAKE = true, OUT_OF_COMBAT = true,
                 NOT_ENEMY_ECOSYSTEM = true }

-- set: a Rule Set (squad_rulesets.lua). Returns { { rule = n, cond = 'TIMER' }, ... } in rule order (empty: all judged)
function P.unjudged(set, condList)
    local out = {}
    for i, rule in ipairs(type(set) == 'table' and type(set.rules) == 'table' and set.rules or {}) do
        local conds = condList and condList(rule) or {}
        for _, cnd in ipairs(conds) do
            local name = type(cnd) == 'table' and cnd[1] or nil
            if type(name) == 'string' and not JUDGED[name] then
                out[#out + 1] = { rule = i, cond = name }
                break
            end
        end
    end

    return out
end

check = function(c, who, ctx)
    if type(c) ~= 'table' then
        return false
    end

    if c.logic ~= nil and c.conditions then -- ai.logic.OR(...)
        for _, sub in ipairs(c.conditions) do
            if check(sub, who, ctx) then
                return true
            end
        end

        return false
    end

    if type(c[1]) == 'table' then -- both(a, b)
        for _, sub in ipairs(c) do
            if not check(sub, who, ctx) then
                return false
            end
        end

        return true
    end

    return one(c, who, ctx)
end

-----------------------------------
-- targets and actions
-----------------------------------
-- (2026-11-28, Discord, SprinklesAK: "bots don't follow the gambits like squad mates") the roles as the squad engine counts
-- them (squad_jobs.lua J.inRole: an explicit party role decides, else the main job: Tank PLD/RUN, Ranged RNG/COR ...)
local okJobs, Jobs = pcall(require, 'modules/custom/lua/squad_jobs')
local ROLE_BIT = { 1, 2, 4, 8, 16 } -- tank, melee, caster, ranged, healer (squad_rulesets.lua R.ROLE_BITS; 16 since 2026-12-06)

local function inRole(m, role)
    if okJobs and type(Jobs) == 'table' and type(Jobs.inRole) == 'function' then
        local ok, yes = pcall(Jobs.inRole, m, role)
        if ok then
            return yes == true
        end
    end

    local own, job = roleOf(m), m:getMainJob() -- (without squad_jobs: the bots' own groups, as before)
    if own ~= 0 then
        return own == role
    end

    return (role == 1 and TANKS[job] == true) or (role == 2 and not CASTERS[job]) or (role == 3 and CASTERS[job] == true)
        or (role == 4 and (job == 11 or job == 17))
end

local function roleBits(m)
    local bits = 0
    for role = 1, #ROLE_BIT do
        if inRole(m, role) then
            bits = bits + ROLE_BIT[role]
        end
    end

    return bits
end

-- a Rule Set's include / exclude roles ride in the target's high bits (target | include << 8 | exclude << 12); (2026-12-06)
-- Healer included = bit 6, excluded = bit 7 (target ids stay below 64), as gambits_container.cpp AddGambit reads them
local function splitTarget(target)
    target = tonumber(target) or 0
    local low = target % 256
    local inc = math.floor(target / 256) % 16 + (math.floor(low / 64) % 2 == 1 and 16 or 0)
    local exc = math.floor(target / 4096) % 16 + (math.floor(low / 128) % 2 == 1 and 16 or 0)
    return low % 64, inc, exc
end

local function hasAnyBit(bits, mask)
    for _, b in ipairs(ROLE_BIT) do
        if mask % (b * 2) >= b and bits % (b * 2) >= b then
            return true
        end
    end

    return false
end

local candidates0 -- the members a plain target names (below)

local function candidates(bot, rawTarget, ctx)
    local target, include, exclude = splitTarget(rawTarget)
    local list = candidates0(bot, target, ctx)
    if include == 0 and exclude == 0 then
        return list
    end

    local out = {}
    for _, m in ipairs(list) do
        local bits = roleBits(m)
        if (include == 0 or hasAnyBit(bits, include)) and not hasAnyBit(bits, exclude) then
            out[#out + 1] = m
        end
    end

    return out
end

candidates0 = function(bot, target, ctx)
    local T = ai.t
    if target == T.SELF or target == T.TRIGGER_TARGET_ACTION_SELF then
        return { bot }
    elseif target == T.TARGET or target == T.TRIGGER_SELF_ACTION_TARGET then
        return ctx.mob and { ctx.mob } or {}
    elseif target == T.MASTER then
        return ctx.leader and { ctx.leader } or {}
    elseif target == T.TANK then
        return ctx.tank and { ctx.tank } or {}
    elseif target == T.TOP_ENMITY then
        local t = ctx.mob and ctx.mob:getTarget()
        return t and { t } or {}
    end

    -- (2026-11-28) PARTY_LOWEST_HPP is PARTY here (P.act tries the most hurt first anyway); RANGED as the squad engine has it
    local everyone = target == T.PARTY or target == T.PARTY_MULTI or (T.PARTY_LOWEST_HPP ~= nil and target == T.PARTY_LOWEST_HPP)
    local out = {}
    for _, m in ipairs(ctx.members) do
        if everyone or (target == T.MELEE and inRole(m, 2)) or (target == T.CASTER and inRole(m, 3))
            or (T.RANGED ~= nil and target == T.RANGED and inRole(m, 4)) then
            out[#out + 1] = m
        end
    end

    return out
end

-- elemental nukes, best tier first: for profile lines that say "the highest" or "the best against the target"
-- with no spell family (a black mage's nukes). A random element of the best tier the bot knows and has MP for.
local NUKE_ELEMENTS = { 'STONE', 'WATER', 'AERO', 'FIRE', 'BLIZZARD', 'THUNDER' }
local NUKE_TIERS = { '_IV', '_III', '_II', '' }
local function bestNuke(bot)
    for _, tier in ipairs(NUKE_TIERS) do
        local ok = {}
        for _, el in ipairs(NUKE_ELEMENTS) do
            local id = xi.magic.spell[el .. tier]
            if id and canCast(bot, id) then
                ok[#ok + 1] = id
            end
        end

        if #ok > 0 then
            return ok[math.random(1, #ok)]
        end
    end

    return nil
end

-- the recast id of a job ability (nil when unknown)
local recastIds = {}
local function abilityRecast(abilityId)
    if recastIds[abilityId] == nil then
        local ok, rid = pcall(function()
            local a = GetAbility(abilityId)
            return a and a:getRecastID() or nil
        end)
        recastIds[abilityId] = (ok and tonumber(rid)) or false
    end

    return recastIds[abilityId] or nil
end

-- does this spell go only on its caster? (squad.cpp SquadSpellOnCaster; an older xi_map: SquadSpellKind 'self', else no)
local casterOnly = {}
local function onCaster(spellId)
    if casterOnly[spellId] == nil then
        local yes = false
        if type(rawget(_G, 'SquadSpellOnCaster')) == 'function' then
            local ok, r = pcall(SquadSpellOnCaster, spellId)
            yes = ok and r == true
        elseif type(rawget(_G, 'SquadSpellKind')) == 'function' then
            local ok, r = pcall(SquadSpellKind, spellId)
            yes = ok and r == 'self'
        end

        casterOnly[spellId] = yes
    end

    return casterOnly[spellId]
end

local function doAction(bot, st, action, who)
    local R, S = ai.r, ai.s
    local id = bot:getID()
    if action[1] == R.MA then
        local spell
        if S.MB_ELEMENT ~= nil and action[2] == S.MB_ELEMENT then
            return false -- (magic bursts need the skillchain a bot can't see)
        elseif (action[2] == S.HIGHEST or (S.BEST_AGAINST_TARGET ~= nil and action[2] == S.BEST_AGAINST_TARGET))
            and (action[3] == nil or action[3] == 0 or (xi.magic.spellFamily and action[3] == xi.magic.spellFamily.NONE)
                or (S.BEST_AGAINST_TARGET ~= nil and action[2] == S.BEST_AGAINST_TARGET)) then
            spell = bestNuke(bot)
        elseif action[2] == S.SPECIFIC then
            spell = canCast(bot, action[3]) and action[3] or nil
        else
            local list = familySpells(action[3])
            for i = #list, 1, -1 do
                if canCast(bot, list[i]) then
                    spell = list[i]
                    break
                end
            end
        end

        if spell then
            -- (2026-11-28, SprinklesAK) a spell that only goes on its caster (Protectra, Shellra, Blink, Stoneskin, a song) is cast
            -- on the bot itself; aimed at the member the rule names, the server refused it and the lower rules waited for nothing
            if onCaster(spell) then
                who = bot
            end

            BotCast(id, spell, who)
            st.partyWait = now() + CAST_WAIT
            return true
        end
    elseif R.RATTACK ~= nil and action[1] == R.RATTACK then
        -- a ranged attack (RNG, COR, a thrower): only with a ranged weapon or throwing item on, and needs bots.cpp's
        -- BotShoot (server rebuild of 2026-11-17)
        if not BotShoot or not who or who == bot then
            return false
        end

        local okR, ranged = pcall(function()
            return bot:getEquipID(xi.slot.RANGED) ~= 0 or bot:getEquipID(xi.slot.AMMO) ~= 0
        end)
        if okR and ranged and BotShoot(id, who) then
            st.partyWait = now() + 4
            return true
        end
    elseif action[1] == R.JA and action[2] == S.SPECIFIC then
        -- (2026-11-28, SprinklesAK: "a bot uses an ability once a minute at most") the ability's own recast decides, as for a
        -- player: tried again as soon as its recast is over. One the server refused (no recast started: not learned, wrong
        -- target, too low) waits JA_RECAST, as every ability did before. Without a recast id: the old 60 s lock.
        local ja = action[3]
        st.jaUsed, st.jaTried = st.jaUsed or {}, st.jaTried or {}
        local recastId = abilityRecast(ja)
        if recastId ~= nil and xi.recast ~= nil and bot:hasRecast(xi.recast.ABILITY, recastId) then
            st.jaTried[ja] = nil -- (it went: its recast runs)
            return false
        end

        if now() < (st.jaUsed[ja] or 0) then
            return false
        end

        if st.jaTried[ja] then
            st.jaTried[ja] = nil
            st.jaUsed[ja] = now() + JA_RECAST -- (tried and no recast came: refused)
            return false
        end

        st.jaUsed[ja] = now() + (recastId ~= nil and JA_RETRY or JA_RECAST)
        st.jaTried[ja] = recastId ~= nil or nil
        BotAbility(id, ja, who)
        st.partyWait = now() + JA_WAIT
        return true
    end

    return false
end

-- "Spells from scrolls" (the launcher's option, squad_config.lua spell_scrolls; the same switch as for squad mates,
-- 2026-11-17): on = a bot gets the spells it learns below level 18 by itself, but the ones from 18 up it has to buy as
-- scrolls with its own gil (P.buyScrolls, in town), and a Blue Mage learns blue magic from 18 up from monsters it
-- defeats (P.hookBlue). Spells it already knows stay. Off = everything up to its level, as before.
local SCROLL_LEVEL = 18
local SCROLL_ITEM  = 4608   -- scroll item id = 4608 + spell id
local BLU          = 16
-- (2026-12-27, the owner: "what about the launcher's choice that needs a scroll?") The spells only the optional jobs
-- cast (helices, storms, Klimaform; every Indi and Geo spell; Foil) have no scroll in this world: a player learns them
-- at their level (optional_jobs_unlock.lua). A squad mate's character never logs in, so with "spells from scrolls" on
-- a squad Geomancer knew 8 of its 60 spells and a Scholar no helix at all. They come by level for a mate too.
local OWN -- [job] = { [spell id] = true }
local function ownSpell(job, id)
    if OWN == nil then
        OWN = {}
        local ok, data = pcall(require, 'modules/custom/lua/optional_jobs_spells_data')
        for j, list in pairs(ok and type(data) == 'table' and data or {}) do
            OWN[j] = {}
            for _, row in ipairs(list) do
                OWN[j][row[2]] = true
            end
        end
    end

    return OWN[job] ~= nil and OWN[job][id] == true
end

P.ownSpell = ownSpell
-- is there a scroll for this spell? (2026-11-19, Paturu: a level 9 white mage bot never cast Protectra) this used to ask
-- GetItemByID, which does not work from Lua on this server, so since 0.1.45 a bot learned no white/black magic, songs
-- or ninjutsu at all beyond what it already knew. SquadScrollSpell (squad.cpp) answers from the item table.
local function hasScroll(id)
    if SquadScrollSpell == nil then
        return true
    end

    local ok, found = pcall(SquadScrollSpell, SCROLL_ITEM + id)
    return ok and found ~= nil
end

-- (2026-12-14, Discord Zerikferil: V2 mates knew every spell of their level on Hardcore) the player a squad mate's character
-- belongs to -> is it one, that player (nil while it is not in the world: between two areas)
local function mateOwner(bot)
    local member = type(rawget(xi, 'v2')) == 'table' and rawget(xi.v2, 'member') or nil
    if bot == nil or type(member) ~= 'table' or type(member.heldBy) ~= 'function' then
        return false, nil
    end

    local ok, ownerId = pcall(member.heldBy, bot)
    ownerId = ok and tonumber(ownerId) or 0
    if ownerId == 0 then
        return false, nil
    end

    return true, GetPlayerByID(ownerId)
end

-- bot (optional): a squad mate's character follows its player's own rule, as a Classic mate does (a Hardcore or Randomized
-- character's mode). Any other bot, and no bot: the world's switch.
local scrollsSeen = {} -- [player id, 0 = the world] = { on, asked again at }
function P.scrollsOn(bot, refresh)
    local _, owner = mateOwner(bot)
    local key = owner and owner:getID() or 0
    local seen = scrollsSeen[key]
    if refresh or not seen or os.time() >= seen[2] then
        local ok, on = pcall(function()
            if squadScrollsOn ~= nil then
                return squadScrollsOn(owner)
            end

            return nil
        end)
        if refresh and (not ok or type(on) ~= 'boolean') then
            return nil
        end

        seen = { ok and on == true, os.time() + 60 }
        scrollsSeen[key] = seen
    end

    return seen[1]
end

xi.bots = xi.bots or {}
xi.bots.scrollsOn = P.scrollsOn

-- the level a job learns this spell at, or nil
local function learnLevel(sp, job)
    if not job or job == 0 then
        return nil
    end

    local l = sp:getLevel(job)
    if l and l > 0 and l < 255 then
        return l
    end

    return nil
end

-- the spells of its main and sub job up to their levels, as if it had bought the scrolls (once per job/level):
-- a bot that joined you straight from town only knew the few spells its field hunts had taught it, so a white mage
-- had no Protectra and a black mage could have no nuke at all (2026-11-17). White, black, songs, ninjutsu and
-- summoning (ids below 512), and blue magic (512-767) for a Blue Mage.
local learnedKey = {}
function P.learn(bot)
    local isMate, owner = mateOwner(bot)
    if isMate and owner == nil then
        return -- (its player is between two areas: whose rule it is, is not known now, and a spell taught stays)
    end

    -- A level or job change can teach permanent spells. Do not reuse a different level's
    -- cached owner rule. A failed lookup leaves the level eligible for a retry.
    local levels = string.format('%d:%d:%d:%d:%d:', owner and owner:getID() or 0, bot:getMainJob(), bot:getMainLvl(),
        bot:getSubJob(), bot:getSubLvl())
    local previous = learnedKey[bot:getID()] or ''
    local on = P.scrollsOn(bot, isMate and previous:sub(1, #levels) ~= levels)
    if on == nil then
        return
    end

    -- (switch on) a squad mate has the avatars its player has a pact with, as a Classic one (squad.lua xi.squad.avatarHas)
    local pacts = {}
    for id = 297, 307 do
        if on and isMate then
            local okP, has = pcall(owner.hasSpell, owner, id)
            pacts[id] = okP and has == true or nil
        end
    end

    local key = string.format('%s%s', levels, tostring(on))
    for id = 297, 307 do
        key = key .. (pacts[id] and '1' or '0')
    end

    if learnedKey[bot:getID()] == key then
        return
    end

    learnedKey[bot:getID()] = key
    local main, mlvl, sub, slvl = bot:getMainJob(), bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl()
    local last = (main == BLU or sub == BLU) and 767 or 511
    -- (2026-12-25, optional jobs) a Geomancer's spells (Indi and Geo 768-827, the -ra spells 828-839) and a Rune
    -- Fencer's Foil (840) lie above blue magic: without this range a squad Geomancer knew no Geomancy at all
    local ranges = { { 1, last } }
    if main == 21 or main == 22 or sub == 21 or sub == 22 then
        ranges[2] = { 768, 900 }
    end

    for _, range in ipairs(ranges) do
    for id = range[1], range[2] do
        local ok, need = pcall(function()
            local sp = GetSpell(id)
            if not sp then
                return false
            end

            -- (switch on) avatars other than Carbuncle come from their fights (bots_pets.lua), not by level
            if on and id >= 297 and id <= 307 and not pacts[id] then
                return false
            end

            -- a spell players learn comes on a scroll (item 4608 + id): one without is a monster's (Diaga II).
            -- Summons (288-310) and blue magic (512+) don't come on scrolls.
            -- (2026-12-27) a spell an optional job learns at its level (optional_jobs_spells_data.lua) needs no scroll:
            -- Anemohelix has none in the item table, so a Scholar never learned it
            if id < 288 or (id > 310 and id < 512) then
                if not hasScroll(id) and not ownSpell(main, id) and not ownSpell(sub, id) then
                    return false
                end
            end

            local a, b = learnLevel(sp, main), learnLevel(sp, sub)
            return (a ~= nil and a <= mlvl and (not on or a < SCROLL_LEVEL or ownSpell(main, id))) or
                (b ~= nil and b <= slvl and (not on or b < SCROLL_LEVEL or ownSpell(sub, id)))
        end)

        if ok and need and not bot:hasSpell(id) then
            pcall(function()
                bot:addSpell(id, { silentLog = true })
            end)
        end
    end
    end

    -- (2026-12-05) Corsair rolls are learned abilities: the server lets a player roll only after using the die. A bot
    -- never used one, so a COR bot (or /COR) had Phantom Roll and no roll to use with it. With the switch off it knows
    -- every roll of its level, as it knows its spells; with it on, it buys or loots the dice (P.buyScrolls, P.learnDice).
    -- (a stand-in server without job ids, as in the squad tests, learns no rolls)
    -- (2026-12-14) the rolls keep to the world's switch, also for a squad mate: they come from dice, not from scrolls
    local okLvl, corLvl = pcall(P.corLevel, bot)
    if not P.scrollsOn() and okLvl and corLvl > 0 then
        for _, r in ipairs(P.rolls()) do
            if P.rollReady(bot, r, corLvl) then
                pcall(function()
                    if not bot:hasLearnedAbility(r.ability) then
                        bot:addLearnedAbility(r.ability)
                    end
                end)
            end
        end
    end
end

-- (2026-12-05) the Corsair rolls: { ability, die item, level } (levels from sql/abilities.sql, dice from
-- scripts/items/*_die.lua). Built on first use, when the enums are loaded.
-- (2026-12-27, Rin and shamwow_guy, squad-bugs) the era data the server always loads
-- (modules/era/data/abyssea/abilities.yaml) moves Drachen Roll to 52 and Puppet Roll to 23, as in 2007; the list had
-- retail's 23 and 52. P.rollReady asks the game itself where it can.
local ROLLS
function P.rolls()
    if ROLLS then
        return ROLLS
    end

    local ja, it = xi.jobAbility or {}, xi.item or {}
    local list = {
        { 'CORSAIRS_ROLL', 'CORSAIR_DIE', 5 }, { 'NINJA_ROLL', 'NINJA_DIE', 8 }, { 'HUNTERS_ROLL', 'RANGER_DIE', 11 },
        { 'CHAOS_ROLL', 'DARK_KNIGHT_DIE', 14 }, { 'MAGUSS_ROLL', 'BLUE_MAGE_DIE', 17 }, { 'HEALERS_ROLL', 'WHITE_MAGE_DIE', 20 },
        { 'PUPPET_ROLL', 'PUPPETMASTER_DIE', 23 }, { 'CHORAL_ROLL', 'BARD_DIE', 26 }, { 'MONKS_ROLL', 'MONK_DIE', 31 },
        { 'BEAST_ROLL', 'BEASTMASTER_DIE', 34 }, { 'SAMURAI_ROLL', 'SAMURAI_DIE', 37 }, { 'EVOKERS_ROLL', 'SUMMONER_DIE', 40 },
        { 'ROGUES_ROLL', 'THIEF_DIE', 43 }, { 'WARLOCKS_ROLL', 'RED_MAGE_DIE', 46 }, { 'FIGHTERS_ROLL', 'WARRIOR_DIE', 49 },
        { 'DRACHEN_ROLL', 'DRAGOON_DIE', 52 }, { 'GALLANTS_ROLL', 'PALADIN_DIE', 55 }, { 'WIZARDS_ROLL', 'BLACK_MAGE_DIE', 58 },
        { 'DANCERS_ROLL', 'DANCER_DIE', 61 }, { 'SCHOLARS_ROLL', 'SCHOLAR_DIE', 64 }, { 'NATURALISTS_ROLL', 'GEOMANCER_DIE', 67 },
        { 'RUNEISTS_ROLL', 'RUNE_FENCER_DIE', 70 }, { 'BOLTERS_ROLL', 'BOLTERS_DIE', 76 }, { 'CASTERS_ROLL', 'CASTERS_DIE', 79 },
        { 'COURSERS_ROLL', 'COURSERS_DIE', 81 }, { 'BLITZERS_ROLL', 'BLITZERS_DIE', 83 }, { 'TACTICIANS_ROLL', 'TACTICIANS_DIE', 86 },
        { 'ALLIES_ROLL', 'ALLIES_DIE', 89 }, { 'MISERS_ROLL', 'MISERS_DIE', 92 }, { 'COMPANIONS_ROLL', 'COMPANIONS_DIE', 95 },
        { 'AVENGERS_ROLL', 'AVENGERS_DIE', 97 },
    }
    ROLLS = {}
    for _, r in ipairs(list) do
        if ja[r[1]] and it[r[2]] then
            ROLLS[#ROLLS + 1] = { ability = ja[r[1]], die = it[r[2]], lvl = r[3] }
        end
    end

    return ROLLS
end

-- its Corsair level: main, else sub (0 without Corsair)
function P.corLevel(bot)
    local lvl = 0
    if bot:getMainJob() == xi.job.COR then
        lvl = bot:getMainLvl()
    end

    if bot:getSubJob() == xi.job.COR then
        lvl = math.max(lvl, bot:getSubLvl())
    end

    return lvl
end

-- (2026-12-27) can it learn this roll now: the game's own check where the bot has one (canLearnAbility: 0 = it can,
-- 443 = not at its job and level, 444 = it knows it), else the list's level (a stand-in server in the tests).
-- BotUseItem only sends the use and the die's own check refuses it later, so without this a Corsair from 23 to 51
-- tried its Dragoon Die on every pass and never reached a die after it.
function P.rollReady(bot, r, corLvl)
    local ok, msg = pcall(function()
        return bot:canLearnAbility(r.ability)
    end)
    if ok and type(msg) == 'number' then
        return msg == 0
    end

    return r.lvl <= corLvl
end

-- (2026-12-05, switch on) a die in its bag teaches the roll, as a player uses it: with BotUseItem (bots.cpp) the game
-- uses the die and its item script teaches the roll; without it the die is used up and the roll added here. One per
-- call (a use takes a moment). Returns the ability id it learned or started to learn, else nil.
function P.learnDice(bot)
    if not P.scrollsOn() then
        return nil
    end

    local corLvl = P.corLevel(bot)
    if corLvl == 0 then
        return nil
    end

    for _, r in ipairs(P.rolls()) do
        if
            P.rollReady(bot, r, corLvl) and
            not bot:hasLearnedAbility(r.ability) and
            bot:hasItem(r.die, xi.inv.INVENTORY)
        then
            local used = false
            if type(BotUseItem) == 'function' then
                for _, item in ipairs(bot:getItems(xi.inv.INVENTORY) or {}) do
                    if not used and item:getID() == r.die then
                        local okU, ok = pcall(BotUseItem, bot:getID(), xi.inv.INVENTORY, item:getSlotID())
                        used = okU and ok
                    end
                end
            elseif bot:delItem(r.die, 1) then
                bot:addLearnedAbility(r.ability)
                used = true
            end

            if used then
                print(string.format('[bots] %s uses its die %d to learn roll %d', bot:getName(), r.die, r.ability))
                return r.ability
            end
        end
    end

    return nil
end

xi.bots.learnDice = P.learnDice

-- (2026-12-05) is this die worth keeping (switch on, a roll it does not know, at its Corsair level or within 10 levels)?
-- The sell guard asks it (bots_live_fixes.lua), so a looted die is not sold before it is used.
-- (2026-12-27) and any die of a roll up to level 75, the era's cap: the Dragoon Die (Drachen Roll at 52) given to a
-- Corsair at 35 waits in its bag for 52 instead of going to the shop
function P.dieUse(bot, itemId)
    if not P.scrollsOn() then
        return false
    end

    local corLvl = P.corLevel(bot)
    for _, r in ipairs(P.rolls()) do
        if r.die == itemId then
            return corLvl > 0 and r.lvl <= math.max(corLvl + 10, 75) and not bot:hasLearnedAbility(r.ability)
        end
    end

    return false
end

xi.bots.dieUse = P.dieUse

-- (2026-12-03, DelicateCode) a spell scroll in its bag (looted or bought): 'learn' = a spell of its main or sub job at
-- its level that it does not know yet, 'later' = one its job learns within SCROLL_LATER levels (kept), nil = of no
-- use to it: bots_craft.lua sells those like any loot. A bot learns its spells by itself (P.learn): all of them
-- with "Spells from scrolls" off, those below SCROLL_LEVEL with it on, so only a SCROLL_LEVEL+ spell with the switch
-- on is worth a scroll; any other scroll is of no use (it would know the spell anyway when it gets there)
local SCROLL_LATER = 10
function P.scrollUse(bot, itemId)
    local id = itemId - SCROLL_ITEM
    if id < 1 or id >= 512 or not P.scrollsOn(bot) then
        return nil
    end

    local ok, use = pcall(function()
        local sp = GetSpell(id)
        if not sp or bot:hasSpell(id) then
            return nil
        end

        local a, b = learnLevel(sp, bot:getMainJob()), learnLevel(sp, bot:getSubJob())
        a = (a and a >= SCROLL_LEVEL) and a or nil -- (below that it learns the spell by itself)
        b = (b and b >= SCROLL_LEVEL) and b or nil
        local mlvl, slvl = bot:getMainLvl(), bot:getSubLvl()
        if (a and a <= mlvl) or (b and b <= slvl) then
            return 'learn'
        elseif (a and a <= mlvl + SCROLL_LATER) or (b and b <= slvl + SCROLL_LATER) then
            return 'later'
        end

        return nil
    end)
    return ok and use or nil
end

-- learns the spell of a scroll in its bag (the scroll is used up, as when a player uses it); true when it did
function P.learnScroll(bot, itemId)
    if P.scrollUse(bot, itemId) ~= 'learn' then
        return false
    end

    local ok, used = pcall(function()
        if bot:delItem(itemId, 1) == false then
            return false -- (the scroll was not there after all)
        end

        bot:addSpell(itemId - SCROLL_ITEM, { silentLog = true })
        return true
    end)

    return ok and used
end

xi.bots.scrollUse = P.scrollUse
xi.bots.learnScroll = P.learnScroll

-- (spells from scrolls) in town now and then: buys every scroll it is missing (18+ for its jobs and levels) and every
-- Corsair die for a roll of its level it does not know, lowest level first, while it can pay and keep a small reserve.
-- (2026-12-05, the user: learning is what a job can do, and a player may give a bot a large sum to go load up) it used
-- to buy at most two per visit and keep half its gil. Returns how many it learned.
function P.buyScrolls(bot)
    if not P.scrollsOn() then
        return 0
    end

    local main, mlvl, sub, slvl = bot:getMainJob(), bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl()
    local want = {}
    for id = 1, 511 do
        pcall(function()
            local sp = GetSpell(id)
            if sp and not bot:hasSpell(id) then
                local a, b = learnLevel(sp, main), learnLevel(sp, sub)
                local lvl = (a and a >= SCROLL_LEVEL and a <= mlvl and a) or (b and b >= SCROLL_LEVEL and b <= slvl and b) or nil
                if lvl and hasScroll(id) then
                    want[#want + 1] = { id = id, lvl = lvl }
                end
            end
        end)
    end

    -- (2026-12-05) the dice for the rolls of its Corsair level it does not know; a die in its bag is used first
    pcall(P.learnDice, bot)
    local corLvl = P.corLevel(bot)
    for _, r in ipairs(corLvl > 0 and P.rolls() or {}) do
        if
            P.rollReady(bot, r, corLvl) and
            not bot:hasLearnedAbility(r.ability) and
            not bot:hasItem(r.die)
        then
            want[#want + 1] = { ability = r.ability, die = r.die, lvl = r.lvl }
        end
    end

    table.sort(want, function(x, y)
        return x.lvl < y.lvl
    end)

    -- the same reserve the supplies restock keeps (bots_live_fixes.lua L.KEEP_GIL)
    local reserve = (xi.botsLive and tonumber(xi.botsLive.KEEP_GIL)) or 500
    local bought = 0
    for _, w in ipairs(want) do
        local okP, price = pcall(function()
            if w.die then
                return GetReadOnlyItem(w.die):getBasePrice()
            end

            return GetItemByID(SCROLL_ITEM + w.id):getBasePrice()
        end)

        price = (okP and tonumber(price) and price > 0) and price or (w.lvl * w.lvl * 15)
        price = math.floor(price * 1.5) -- (the auction house asks a bit more than the shop price)
        if bot:getGil() - price >= reserve then
            bot:delGil(price)
            if w.die then
                bot:addLearnedAbility(w.ability)
                print(string.format('[bots] %s bought die %d for %d gil and learned roll %d', bot:getName(), w.die, price, w.ability))
            else
                bot:addSpell(w.id, { silentLog = true })
            end

            bought = bought + 1
        end
    end

    return bought
end

-- A Blue Mage bot sets its blue magic the way a player does in the Set Spells menu (BotSetBlueSpells, bots.cpp):
-- the spells its job rules use first (heals, Cocoon, the physical damage spells), then the rest of what it knows,
-- strongest first, while it has the slots and points. Done again when its level, job or known spells change.
local BLUE_PREFER = { 'MAGIC_FRUIT', 'WILD_CARROT', 'HEALING_BREEZE', 'POLLEN', 'COCOON', 'METALLIC_BODY', 'DISSEVERMENT',
    'HYSTERIC_BARRAGE', 'FRENETIC_RIP', 'JET_STREAM', 'UPPERCUT', 'SCREWDRIVER', 'BLUDGEON', 'HEAD_BUTT',
    'BATTLE_DANCE', 'POWER_ATTACK', 'SPROUT_SMACK', 'WILD_OATS' }
function P.setBlue(bot, st)
    if not BotSetBlueSpells or (bot:getMainJob() ~= BLU and bot:getSubJob() ~= BLU) then
        return
    end

    -- (2026-12-12, Discord blitz) a squad mate's character uses the set its owner chose (!squad blu); changed: at once
    if os.time() < (st.bluSetAt or 0) and bot:getLocalVar('SQUAD_BLU_AGAIN') ~= 1 then
        return
    end

    bot:setLocalVar('SQUAD_BLU_AGAIN', 0)
    st.bluSetAt = os.time() + 60
    local chosen = nil
    local mateId, ownerId = xi.v2.member.cardOf(bot)
    if mateId then
        local owner = GetPlayerByID(ownerId)
        if owner == nil then
            return -- (its owner is not in the world: what is set stays)
        end

        chosen = xi.v2.party.blueSet and xi.v2.party.blueSet(owner, mateId) or nil
    end

    local known = {}
    for id = 512, 767 do
        if bot:hasSpell(id) then
            known[#known + 1] = id
        end
    end

    local key = string.format('%d:%d:%d:%d:%d', bot:getMainJob(), bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl(), #known) ..
        (chosen and (':' .. table.concat(chosen, ',')) or '')
    if st.bluSetKey == key then
        return
    end

    st.bluSetKey = key
    if chosen then
        pcall(BotSetBlueSpells, bot:getID(), chosen) -- (what it knows and has room for, and nothing else)
        return
    end

    local order, seen = {}, {}
    for _, name in ipairs(BLUE_PREFER) do
        local id = xi.magic and xi.magic.spell and xi.magic.spell[name]
        if id and bot:hasSpell(id) and not seen[id] then
            order[#order + 1], seen[id] = id, true
        end
    end

    local rest = {}
    for _, id in ipairs(known) do
        if not seen[id] then
            local okL, l = pcall(function()
                return GetSpell(id):getLevel(BLU)
            end)
            l = (okL and tonumber(l)) or 255
            if l < 255 then
                rest[#rest + 1] = { id = id, l = l }
            end
        end
    end

    table.sort(rest, function(a, b)
        return a.l > b.l
    end)
    for _, r in ipairs(rest) do
        order[#order + 1] = r.id
    end

    pcall(BotSetBlueSpells, bot:getID(), order)
end

-- (2026-12-12, Discord thecursedcometh: "V2 squad not using lockstyle") a squad mate's character shows the look its owner chose
-- (!squad lockstyle), looked at every 5 seconds: a new choice, other gear or a new area needs no new call. An invited bot, or a
-- character that is no mate's any more, shows what it wears. Needs the rebuilt server (SquadBodyLook).
function P.setLook(bot, st)
    if not rawget(_G, 'SquadBodyLook') or os.time() < (st.lookAt or 0) then
        return
    end

    st.lookAt = os.time() + 5
    local looks = nil
    local mateId, ownerId = xi.v2.member.cardOf(bot)
    if mateId then
        local owner = GetPlayerByID(ownerId)
        if owner == nil then
            return -- (its owner is not in the world: it stays as it is)
        end

        looks = xi.v2.party.lookOf and xi.v2.party.lookOf(owner, bot, mateId) or nil
    end

    SquadBodyLook(bot, looks)
end

-- (spells from scrolls) a Blue Mage bot learns blue magic (18+) from what it defeats, 15% per spell, like a squad
-- Blue Mage. The listener is added again after each zone change (they do not follow the entity across areas).
function P.hookBlue(bot, st)
    if st.bluHookZone == bot:getZoneID() or not SquadBlueSpellsOf then
        return
    end

    st.bluHookZone = bot:getZoneID()
    bot:addListener('DEFEATED_MOB', 'BOT_BLU_LEARN', function(mob)
        if mob == nil or bot:getMainJob() ~= BLU then
            return
        end

        -- (2026-12-12, Discord blitz) a squad mate's character with the perk "spells" learns for its owner's whole squad
        if xi.v2.member.perk(bot, 'spells') and xi.v2.party.blueLearn and xi.v2.party.blueLearn(bot, mob) then
            return
        end

        if not P.scrollsOn(bot) then
            return
        end

        for _, sp in ipairs(SquadBlueSpellsOf(mob) or {}) do
            if
                sp.level >= SCROLL_LEVEL and
                bot:getMainLvl() >= sp.level and
                not bot:hasSpell(sp.spell) and
                math.random(1, 100) <= (SQUAD_BLUE_LEARN_CHANCE or 15)
            then
                bot:addSpell(sp.spell, { silentLog = true })
            end
        end
    end)
end

-- one decision for a bot in a party (with you or with other bots); mob = the monster being fought (or nil).
-- Returns true when it did something.
-- (2026-12-06, parity audit: food, medicines, juices) what a squad mate does by itself, from the bot's own bags
-- (bots_consumables.lua knows what each item is): in a fight, eat when it has no food on and use a medicine it carries for a
-- status that medicine cures (squad_meds.lua); in a fight or out of it, drink a juice when its MP runs low and no Refresh is
-- on (squad_juice.lua). Every UPKEEP_EVERY seconds, one item at a time (an item use takes a moment: GAMBIT_ITEM_AT, as the
-- Use item rules).
-- (2026-12-08, items like mates) HP potions and ethers only through a "Use item" rule, as for a mate: no automatic use.
P.UPKEEP_EVERY = 4
-- (Squadmates V2, 2026-12-12, the owner: "medicine and juice need a Gambits rule, for now") false: a squad mate's body uses no
-- medicine and no juice by itself; only its "Use item" rules do (gambits_member.lua). Food stays automatic. A bot that is no
-- squad mate (no card: in your party or on its own) keeps using them by itself (the owner: a bot with a juice in its bag drinks
-- it). true: the automatic medicine and juice for squad mates' bodies too, as before.
P.AUTO_MEDS_JUICE = false

-- may this bot use medicine and juice by itself?
function P.autoMedsJuice(bot)
    if P.AUTO_MEDS_JUICE then
        return true
    end

    local v2 = rawget(xi, 'v2')
    local member = type(v2) == 'table' and rawget(v2, 'member') or nil
    local ok, mateId = pcall(function()
        return type(member) == 'table' and type(member.cardOf) == 'function' and member.cardOf(bot) or nil
    end)

    return not (ok and mateId ~= nil)
end
local function carried(bot, want)
    local ok, items = pcall(function()
        return bot:getItems(xi.inv.INVENTORY)
    end)

    local best
    for _, item in ipairs((ok and items) or {}) do
        local okI, id, slot = pcall(function()
            return item:getID(), item:getSlotID()
        end)

        local score = okI and want(id) or nil
        if score and (best == nil or score > best.score) then
            best = { id = id, slot = slot, score = score }
        end
    end

    return best
end

-- (2026-12-06 review) "carries none of these" is remembered a while per bot and kind, so a bot with no food or potion does not
-- go through its whole bag every few seconds; a bag that changed (an item handed over or bought takes a free place) is looked
-- through again at once
local noneUntil = {}
local function carriedKind(bot, kind, want)
    local key  = string.format('%d:%s', bot:getID(), kind)
    local free = bot:getFreeSlotsCount()
    local miss = noneUntil[key]
    if miss and os.time() < miss.untilAt and miss.free == free then
        return nil
    end

    local best = carried(bot, want)
    if best == nil then
        noneUntil[key] = { untilAt = os.time() + 120, free = free }
    else
        noneUntil[key] = nil
    end

    return best
end

local function useCarried(bot, best)
    if best == nil or type(BotUseItem) ~= 'function' then
        return false
    end

    local used = BotUseItem(bot:getID(), xi.inv.INVENTORY, best.slot) == true
    if used then
        bot:setLocalVar('GAMBIT_ITEM_AT', os.time())
    end

    return used
end

-- a juice: MP below the mate's mark (squad_juice.lua MP_BELOW), no Refresh on, not resting (an item use would stand it up);
-- the one with the most MP it carries. True when it drank. Also asked by bots.lua before the bot sits down to rest, as a mate
-- drinks when its MP runs low.
function P.juice(bot, st)
    if not P.autoMedsJuice(bot) then
        return false
    end

    local okJ, juice = pcall(require, 'modules/custom/lua/squad_juice')
    local drink = okJ and type(juice) == 'table' and not st.resting and bot:getMaxMP() > 0 and
        bot:getMPP() < juice.MP_BELOW and not bot:hasStatusEffect(xi.effect.REFRESH) and
        os.time() - bot:getLocalVar('GAMBIT_ITEM_AT') >= 5 and
        carriedKind(bot, 'juice', function(have)
            local info = juice.items[have]
            return info and info.power * info.duration or nil
        end)

    return drink and useCarried(bot, drink) or false
end

function P.upkeep(bot, st, leader)
    if
        now() < (st.upkeepAt or 0) or not bot:isAlive() or os.time() - bot:getLocalVar('GAMBIT_ITEM_AT') < 5
    then
        return
    end

    st.upkeepAt = now() + P.UPKEEP_EVERY

    -- (!squad puppet off) the automaton that is out goes away, as a Classic squadmate's does
    local pets = require('modules/custom/lua/bots_pets')
    if pets.automatonOff(bot) and bot:getPet() ~= nil then
        bot:despawnPet()
    end

    if P.juice(bot, st) then
        return
    end

    if not bot:isEngaged() then
        return
    end

    local okC, consume = pcall(require, 'modules/custom/lua/bots_consumables')
    local okM, meds = pcall(require, 'modules/custom/lua/squad_meds')
    consume = okC and type(consume) == 'table' and consume or {}
    local medsMod = okM and type(meds) == 'table' and meds or nil
    meds = medsMod and medsMod.items or {}

    -- a status one of its medicines cures (Echo Drops for Silence ...): the cheapest one that cures it. As a squad mate
    -- (squad_meds.lua): with a healer near who can cure it, it waits GRACE_SECS first; Doom never waits.
    st.medSince = st.medSince or {}
    for id, med in pairs(P.autoMedsJuice(bot) and meds or {}) do
        for _, name in ipairs(med.cures or {}) do
            local effect = xi.effect[name]
            if effect and bot:hasStatusEffect(effect) then
                st.medSince[name] = st.medSince[name] or os.time()
                local wait = medsMod and name ~= 'DOOM' and os.time() - st.medSince[name] < medsMod.GRACE_SECS and
                    medsMod.healerNear(leader or bot, bot, name)
                local med = not wait and carried(bot, function(have)
                    return have == id and 1 or nil
                end)

                if med and useCarried(bot, med) then
                    st.medSince[name] = nil
                    return
                end
            elseif effect then
                st.medSince[name] = nil
            end
        end
    end

    P.eat(bot)
end

-- food: none on, the best meal it carries for its role (bots_inventory.lua keeps a couple)
-- (2026-12-11, recruits' bags) P.foodRule(bot) (squad_recruit_kit.lua): an enlisted mate at world level 3 keeps to
-- its squad food settings, { pick = the food it was told to eat (0: none), mode = 0 that food, else any it carries
-- / 1 only that food / 2 nothing } (squad_meals.lua M.MODE_*); nil: as any bot. -> the bag row, or nil
function P.mealFor(bot)
    if bot:hasStatusEffect(xi.effect.FOOD) then
        return nil
    end

    local okC, consume = pcall(require, 'modules/custom/lua/bots_consumables')
    consume = okC and type(consume) == 'table' and consume or {}
    local okR, rule = pcall(function()
        return type(P.foodRule) == 'function' and P.foodRule(bot) or nil
    end)
    rule = okR and type(rule) == 'table' and rule or nil
    local pick = rule and (tonumber(rule.pick) or 0) or 0
    if rule and rule.mode == 2 then
        return nil
    end

    local meal = nil
    if pick ~= 0 then
        meal = carried(bot, function(have)
            return have == pick and 1 or nil
        end)
    end

    if meal == nil and not (rule and rule.mode == 1 and pick ~= 0) then
        meal = carriedKind(bot, 'food', function(have)
            local e = consume[have]
            return e and e[1] == 'food' and e[3] or nil
        end)
    end

    return meal
end

-- (2026-12-15, Discord tealeah) eat now: in a fight by itself (P.upkeep), and when the player asks ("food" in party chat,
-- v2/requests.lua), in or out of a fight, as a Classic squad mate does. -> true when it started to eat
function P.eat(bot)
    local meal = P.mealFor(bot)
    return meal ~= nil and useCarried(bot, meal) == true
end

-- (2026-12-18, Discord Kupo Nut "Drink with (wake)") a squad mate's body eats before it sits down to rest, when it has no food
-- on (P.mealFor: its food settings decide what, or nothing). Not a bot that is no squad mate, not while an item use is under
-- way. -> true when it started to eat (it sits once the meal is down)
function P.eatBeforeRest(bot, st)
    if st.resting or os.time() - bot:getLocalVar('GAMBIT_ITEM_AT') < 5 then
        return false
    end

    local v2 = rawget(xi, 'v2')
    local member = type(v2) == 'table' and rawget(v2, 'member') or nil
    local ok, mateId = pcall(function()
        return type(member) == 'table' and type(member.cardOf) == 'function' and member.cardOf(bot) or nil
    end)

    if not (ok and mateId ~= nil) then
        return false
    end

    local okE, ate = pcall(P.eat, bot)
    return okE and ate == true
end

function P.act(bot, st, leader, mob)
    -- (unified gambits) the engine decides its actions now; true also keeps the Lua weapon skill (bots_hunt.lua) out of it
    if P.engineDrives(bot, leader) then
        if now() >= (st.learnCheck or 0) then
            st.learnCheck = now() + CHECK_EVERY
            P.learn(bot)
        end

        pcall(P.upkeep, bot, st, leader)
        return true
    end

    if P.ENGINE == false then
        P.engineStop(bot)
    end

    if
        not P.available() or bot:isDead() or now() < (st.partyWait or 0) or now() < (st.partyCheck or 0)
    then
        return false
    end

    st.partyCheck = now() + CHECK_EVERY
    P.learn(bot)
    local ctx = { self = bot, leader = leader, mob = (mob and mob:isAlive()) and mob or nil, members = {} }
    -- (2026-11-20, Sunie: a bot healer cured the player and ignored the squad mate at low HP next to it) the party as the
    -- bot sees it includes the squad mates of its members: they are trusts, which getParty() leaves out
    local okParty, party = pcall(function()
        return bot:getPartyWithTrusts()
    end)
    if not okParty or type(party) ~= 'table' or #party == 0 then
        party = bot:getParty() or {}
    end

    for _, m in pairs(party) do
        if m:getZoneID() == bot:getZoneID() and m:isAlive() and dist2(m, bot) <= RANGE * RANGE then
            ctx.members[#ctx.members + 1] = m
            -- (2026-12-01) a set role of 16 + mask holds several roles: bit 1 = tank; 16 alone = by job
            local r = roleOf(m)
            if r == 1 or (r > 16 and r <= 47 and (r - 16) % 2 == 1) then
                ctx.tank = m -- (a tank you named comes first)
            elseif not ctx.tank and (r == 0 or r == 16) and TANKS[m:getMainJob()] then
                ctx.tank = m
            end
        end
    end

    for _, g in ipairs(profileOf(bot)) do
        if
            type(g.action) == 'table' and
            (g.action[1] == ai.r.MA or g.action[1] == ai.r.JA or (ai.r.RATTACK ~= nil and g.action[1] == ai.r.RATTACK))
        then
            local list = candidates(bot, g.target, ctx)
            -- for HP conditions: the most hurt first
            table.sort(list, function(a, b)
                return a:getHPP() < b:getHPP()
            end)

            for _, who in ipairs(list) do
                local subject = who
                if g.target == ai.t.TRIGGER_SELF_ACTION_TARGET then
                    subject = bot
                elseif g.target == ai.t.TRIGGER_TARGET_ACTION_SELF then
                    subject, who = ctx.mob, bot
                end

                if
                    subject and check(g.condition, subject, ctx) and doAction(bot, st, g.action, who)
                then
                    return true
                end
            end
        end
    end

    return false
end

-----------------------------------
-- (unified AI, roadmap M4; B10: a bot puller with a fishing rod stared at its monster, and none pulled with Provoke or a
-- spell) a bot camp puller opens on its monster as a squad mate puller does (trust_controller.cpp campPullSpell /
-- hasRangedWeapon / the opener): the opener you chose for it (SQUAD_PULLOPEN_<bot id>: 0 Auto, 1 Ranged, 2 Spell,
-- 3 Provoke; SQUAD_PULLSPELL_<bot id> = a spell), else a pull spell it can cast, else a shot from a real ranged weapon (a bow
-- or gun with its ammo, or a throwing weapon), at most 3 shots at one monster. What it cannot do falls back to Auto.
-- p is the pull's own state (bots.lua campPullTurn). True while it opened (or waits for its try) from where it stands;
-- false: it walks in and swings, as before.
-----------------------------------
local PULL_SONGS  = { 422, 421, 373, 372, 371, 370, 369, 368 } -- (a bard: Carnage / Battlefield Elegy, Foe Requiem VI..I)
local PULL_SPELLS = { 23, 24, 230, 220, 159, 169, 154, 144, 149, 164, 28 } -- Dia, Dia II, Bio, Poison, Stone ... Banish
local PULL_CAST_RANGE, PULL_SHOOT_RANGE, PULL_TRY_S = 18, 20, 4

-- (as the mates' campPullSpell: known, castable and ready now)
local function pullReady(bot, id)
    local okR, onRecast = pcall(function()
        return bot:hasRecast(xi.recast.MAGIC, id)
    end)

    return canCast(bot, id) and not (okR and onRecast)
end

local function pullSpell(bot, leader)
    -- (a chosen spell that cannot go on a monster is refused by the server: the 3 tries in P.pullOpen end that)
    local chosen = leader:getCharVar('SQUAD_PULLSPELL_' .. settingsId(bot, leader))
    if chosen > 0 and pullReady(bot, chosen) then
        return chosen
    end

    if bot:getMainJob() == xi.job.BRD then
        for _, id in ipairs(PULL_SONGS) do
            if pullReady(bot, id) then
                return id
            end
        end
    end

    for _, id in ipairs(PULL_SPELLS) do
        if pullReady(bot, id) then
            return id
        end
    end

    return nil
end

-- a player's rule (CRangeState::CanUseRangedAttack): a throwing weapon, or a bow / gun with ammo of its kind
local function canShoot(bot)
    local ok, ranged, ammo = pcall(function()
        return bot:getWeaponSkillType(xi.slot.RANGED), bot:getWeaponSkillType(xi.slot.AMMO)
    end)

    if not ok then
        return false
    end

    if
        ranged == xi.skill.THROWING or (ranged == 0 and ammo == xi.skill.THROWING)
    then
        return true
    end

    return (ranged == xi.skill.ARCHERY or ranged == xi.skill.MARKSMANSHIP) and ammo == ranged
end

local function provokeReady(bot)
    local level = (bot:getMainJob() == xi.job.WAR and bot:getMainLvl()) or (bot:getSubJob() == xi.job.WAR and bot:getSubLvl()) or 0
    local recastId = abilityRecast(xi.jobAbility.PROVOKE)
    return level >= 5 and not (recastId ~= nil and bot:hasRecast(xi.recast.ABILITY, recastId))
end

-- what it is doing now (xi.action.category), or 0
local function doing(bot)
    local ok, action = pcall(bot.getCurrentAction, bot)
    return ok and tonumber(action) or 0
end

-- the server's own line of sight test, which refuses a shot or a spell (no answer: seen, the server decides)
local function inSight(bot, mob)
    local ok, seen = pcall(bot.canSee, bot, mob)
    return not ok or seen ~= false
end

local CASTING, SHOOTING = 30, 12 -- (xi.action.category MAGIC_CASTING, RANGED_START)
local PULL_CLOSER_S = 2          -- seconds it walks closer after an opener the server refused

function P.pullOpen(bot, leader, mob, p)
    local id, t = bot:getID(), os.time()
    local away = bot:checkDistance(mob)
    if xi.bots.isCasting(bot) or doing(bot) == SHOOTING then
        return true -- (its opener is under way: it stands)
    end

    -- (2026-12-13, Discord Jaymz: it stood still behind a tree, then went in and swung) the monster out of sight: the server
    -- refuses every opener, so it walks on until it sees it, and no try is used up. The same for a moment after a refusal.
    if away > PULL_SHOOT_RANGE or t < (p.closerTill or 0) or not inSight(bot, mob) then
        return false
    end

    local choice = leader:getCharVar('SQUAD_PULLOPEN_' .. settingsId(bot, leader))
    local spell, shoot = pullSpell(bot, leader), canShoot(bot) and BotShoot ~= nil
    local useProvoke = choice == 3 and provokeReady(bot) and (p.provokes or 0) < 3 -- (refused each time: as Auto)
    local useSpell = not useProvoke and spell ~= nil and not (choice == 1 and shoot) and (p.casts or 0) < 3
    local useShot = not useProvoke and shoot and not (choice == 2 and spell ~= nil) and (p.shots or 0) < 3

    if
        (useProvoke and away > 16) or (not useProvoke and not (useSpell and away <= PULL_CAST_RANGE) and not useShot)
    then
        return false -- (nothing it can open with from here: closer first; Provoke reaches about 16 yalms)
    end

    if t < (p.tryAt or 0) then
        return true -- (it waits for its next try where it stands)
    end

    if BotIsMoving(id) then
        BotStop(id)
    end

    pcall(function()
        bot:lookAt(mob:getPos())
    end)

    -- (2026-12-13) only an opener that really began counts as one of the 3 tries; refused: closer, then again
    local began = true
    if useProvoke then
        -- BotAbility returns false when the action packet was rejected.
        -- Only submitted attempts get a wait and count toward the fallback.
        began = BotAbility(id, xi.jobAbility.PROVOKE, mob)
        if began then
            p.provokes = (p.provokes or 0) + 1
        end
    elseif useSpell and away <= PULL_CAST_RANGE then
        -- (at most 3 at one monster, as shots: when none of them brought it, it walks in and swings, as before)
        BotCast(id, spell, mob)
        began = doing(bot) == CASTING
        p.casts = (p.casts or 0) + (began and 1 or 0)
    else
        BotShoot(id, mob)
        began = doing(bot) == SHOOTING
        p.shots = (p.shots or 0) + (began and 1 or 0)
    end

    if not began then
        p.closerTill = t + PULL_CLOSER_S
        return false
    end

    p.tryAt = t + PULL_TRY_S
    return true
end

-- for the tests
P._check = check

-- (2026-12-09) a bot party's party roles and its few rule changes (bots_gambit_roles.lua; a party with a real player: as it is)
pcall(function()
    require('modules/custom/lua/bots_gambit_roles').hook(P)
end)

return P
