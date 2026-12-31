-----------------------------------
-- Bot parties' party roles and their few rule changes (2026-12-09)
--
-- A bot in a party with no real player runs the Stock set of its job (squad_default_sets.lua), as a squad mate does, and
-- nobody chooses party roles for it. In play (2026-12-09 sessions) that cost the bot parties:
--  * every Warrior used Berserk whenever it was off, the party's tank too (81 of 214 Warrior deaths had it on); there is no
--    Defender rule; and a Warrior is "melee" by job, so the Stock Warrior's "Provoke when I am the tank" never fired;
--  * a Red Mage that was the party's only healer cured only below 50% HP (a White Mage cures below 75%);
--  * a Thief's "Steal, always" was asked for every 2.5 s for a minute and more.
-- So, for a bot in a party with no real player only (a party with you in it, your squad mates and your own !gambits keep
-- exactly what you chose; the Stock sets themselves are not changed):
--  1. party roles: the party's tank (a Paladin or Ninja first, then a Warrior, the highest level of them) gets the role
--     Tank; with no White Mage in the party, its highest Red Mage gets the role Healer. Everyone else: by job, as before.
--     (The same roles squad mates get with !squad partyrole: local var SQUAD_ROLE, read by the engine and squad_jobs.lua.)
--  2. while its rules are put in (gambits_member.lua M.install), the Stock set it gets is changed a little:
--     - Berserk only when it is not the tank (NOT_IN_ROLE_TANK);
--     - the tank uses Defender when it is off (a rule the build leaves out when the bot cannot use Defender);
--     - a member with the role Healer cures the party below 75% HP (before the set's own cure rules);
--     - Steal and Mug wait 60 s after each use (the rule's retry);
--     - its HP cures also run while it stands back (ooc = true, "Also out of combat"): the engine runs only the support rules
--       of a member that is not engaged, and "party HP below N -> Cure" is not one, so a White or Red Mage hanging back never
--       cured (2026-12-10 session: 64 of 118 White Mages in bot parties cast no cure in an hour; a tank died at 18% HP next
--       to its White Mage with full MP).
-- One engine, the same rule language; nothing here runs per tick: only when a bot's rules are put in.
-----------------------------------
local B = {}

B.TANK_JOBS = { [7] = 1, [13] = 1, [1] = 2 } -- PLD, NIN, then WAR (xi.job ids)
B.WHM, B.RDM = 3, 5
B.HEAL_BELOW = 75
B.THIEF_WAIT = 60

local function isBot(e)
    return type(BotIsBot) == 'function' and BotIsBot(e:getID()) == true
end

-- the party of a bot, and whether a real player is in it
function B.botOnlyParty(bot)
    local party = {}
    local ok = pcall(function()
        for _, m in pairs(bot:getParty() or {}) do
            party[#party + 1] = m
        end
    end)
    if not ok then
        return nil
    end

    if #party == 0 then
        party[1] = bot
    end

    for _, m in ipairs(party) do
        if not isBot(m) then
            return nil
        end
    end

    -- (2026-12-18, the owner's alliance test) a party of a player's alliance is not a bot party, though no player stands in it:
    -- parties 2 and 3 hold his squadmates and bots, and they keep what he chose (the Stock set, the Stock Alliance set or a
    -- Rule Set of his) and the roles he gave. They got the Gambit Library and new party roles here before. Outside an
    -- alliance getAlliance is the party again.
    local okA, alliance = pcall(function()
        return bot:getAlliance()
    end)
    if okA and type(alliance) == 'table' then
        for _, m in pairs(alliance) do
            if not isBot(m) then
                return nil
            end
        end
    end

    return party
end

-- the role the bot gets in this party: 'tank', 'healer' or nil (by job)
function B.roleIn(bot, party)
    if #party < 2 then
        return nil -- (alone: by job)
    end

    local tank, tankRank, tankLvl
    local hasWhm, healer, healLvl = false, nil, nil
    for _, m in ipairs(party) do
        local ok, job, lvl, alive = pcall(function()
            return m:getMainJob(), m:getMainLvl(), m:isAlive()
        end)
        if ok and alive then
            local r = B.TANK_JOBS[job]
            if r and (not tank or r < tankRank or (r == tankRank and lvl > tankLvl)) then
                tank, tankRank, tankLvl = m, r, lvl
            end

            if job == B.WHM then
                hasWhm = true
            elseif job == B.RDM and (not healer or lvl > healLvl) then
                healer, healLvl = m, lvl
            end
        end
    end

    if tank and tank:getID() == bot:getID() then
        return 'tank'
    elseif not hasWhm and healer and healer:getID() == bot:getID() then
        return 'healer'
    end

    return nil
end

-- the SQUAD_ROLE value for a role on top of the bot's roles by job (squad_jobs.lua: 16 + mask; 0 = by job)
function B.roleValue(J, jobId, role)
    if role == nil then
        return 0
    end

    local mask = J.jobRoleBit(jobId)
    local bit = J.ROLE_BIT[role == 'tank' and 1 or 5]
    if not J.hasBit(mask, bit) then
        mask = mask + bit
    end

    return J.roleValue(mask)
end

local function isJa(rule, name)
    return type(rule.action) == 'table' and rule.action[1] == 'ja' and rule.action[2] == name
end

local function hasCond(rule, name)
    if type(rule.cond) == 'table' and rule.cond[1] == name then
        return true
    end

    if type(rule.cond2) == 'table' and rule.cond2[1] == name then
        return true
    end

    for _, c in ipairs(rule.conds or {}) do
        if c[1] == name then
            return true
        end
    end

    return false
end

-- a rule's conditions as one list (the build reads cond / cond2 or conds)
local function condsOf(rule)
    if type(rule.conds) == 'table' then
        return rule.conds
    end

    local out = {}
    if type(rule.cond) == 'table' then
        out[#out + 1] = rule.cond
    end

    if type(rule.cond2) == 'table' then
        out[#out + 1] = rule.cond2
    end

    return out
end

local function addCond(rule, c)
    local list = condsOf(rule)
    list[#list + 1] = c
    rule.conds, rule.cond, rule.cond2 = list, nil, nil
end

-- an HP cure rule: "HP below N -> Cure" (the Stock sets' party and self cures; not the cure that wakes a sleeper)
local function isHpCure(rule)
    if type(rule.action) ~= 'table' or rule.action[2] ~= 'CURE' then
        return false
    end

    for _, c in ipairs(condsOf(rule)) do
        if c[1] == 'HPP_LT' then
            return true
        end
    end

    return false
end

-- the changes to a set's rules (a fresh copy from R.stockSet: changed in place). Returns what was changed (words), or {}.
-- jobId (optional): the set's job; the tank's Defender rule only for a job that can be the tank (B.TANK_JOBS)
function B.adjust(rules, jobId)
    local done = {}
    local seen = {}
    local function note(word)
        if not seen[word] then
            seen[word] = true
            done[#done + 1] = word
        end
    end

    local lastProvoke, firstHeal, hasDefender, healsHigh
    for i, rule in ipairs(rules) do
        if isJa(rule, 'BERSERK') and not hasCond(rule, 'NOT_IN_ROLE_TANK') then
            addCond(rule, { 'NOT_IN_ROLE_TANK' })
            note('Berserk not as the tank')
        elseif isJa(rule, 'STEAL') or isJa(rule, 'MUG') then
            if (tonumber(rule.retry) or 0) < B.THIEF_WAIT then
                rule.retry = B.THIEF_WAIT
                note(rule.action[2] == 'STEAL' and 'Steal every 60 s at most' or 'Mug every 60 s at most')
            end
        elseif isJa(rule, 'PROVOKE') then
            lastProvoke = i
        elseif isJa(rule, 'DEFENDER') then
            hasDefender = true
        end

        if rule.target == 'PARTY' and type(rule.action) == 'table' and rule.action[2] == 'CURE' then
            firstHeal = firstHeal or i
            local c = type(rule.cond) == 'table' and rule.cond or nil
            if c and c[1] == 'HPP_LT' and (tonumber(c[2]) or 0) >= B.HEAL_BELOW then
                healsHigh = true -- (a White Mage's set: it cures below 75% already)
            end
        end
    end

    if healsHigh then
        firstHeal = nil
    end

    -- the healer's cure, before the set's own (its rules after it keep their order)
    if firstHeal then
        table.insert(rules, firstHeal, { id = 'bot1', on = true, target = 'PARTY',
            conds = { { 'HPP_LT', B.HEAL_BELOW }, { 'IN_ROLE_HEALER', of = 'SELF' } }, action = { 'family', 'CURE' } })
        -- (no percent sign: the server's log reads a printed line as a format, and drops it - 2026-12-10, 51 lines lost)
        note('cures below 75 pct as the healer')
        if lastProvoke and lastProvoke >= firstHeal then
            lastProvoke = lastProvoke + 1
        end
    end

    -- (2026-12-10) the HP cures run while it stands back too: the engine's support pass, as the mark "Also out of combat"
    for _, rule in ipairs(rules) do
        if isHpCure(rule) and rule.ooc ~= true then
            rule.ooc = true
            note('HP cures also while it stands back')
        end
    end

    -- the tank's Defender, right after its Provoke rules (or at the end)
    local canTank = jobId == nil or B.TANK_JOBS[jobId] ~= nil
    if not hasDefender and canTank then
        local at = lastProvoke and (lastProvoke + 1) or (#rules + 1)
        table.insert(rules, at, { id = 'bot2', on = true, target = 'SELF',
            conds = { { 'IN_ROLE_TANK' }, { 'NOT_STATUS', 'DEFENDER' } }, action = { 'ja', 'DEFENDER' } })
        note(jobId == 1 and 'Defender as the tank (Warrior Lv25+)' or 'Defender as the tank (with Defender)')
    end

    return done
end

-- while a bot of a bot-only party has its rules put in: R.stockSet changes the set it returns
local active = nil
local told = {} -- [bot id] = the last line printed for it

function B.wrapStock(R)
    if type(R) ~= 'table' or type(R.stockSet) ~= 'function' or R.botRolesWrapped then
        return
    end

    local stockSet = R.stockSet
    R.stockSet = function(...)
        -- (2026-12-15) a bot of a bot-only party: its Gambit Library profile instead of the Stock set (bots_gambit_library.lua;
        -- nil there = the Stock set, as before)
        local set
        if active and active.member then
            local okL, Lib = pcall(require, 'modules/custom/lua/bots_gambit_library')
            if okL and type(Lib) == 'table' then
                local okS, libSet, words = pcall(Lib.setFor, active.member, (...), R, stockSet)
                if okS and libSet then
                    set = libSet
                    active.library = words
                end
            end
        end

        set = set or stockSet(...)
        if active and type(set) == 'table' and type(set.rules) == 'table' then
            local jobId = ...
            if type(jobId) == 'string' and type(R.JOB_IDS) == 'table' then
                jobId = R.JOB_IDS[jobId]
            end

            local ok, done = pcall(B.adjust, set.rules, type(jobId) == 'number' and jobId or nil)
            if ok then
                for _, w in ipairs(done) do
                    active.done[w] = true
                end
            end
        end

        return set
    end
    R.botRolesWrapped = true
end

function B.wrapInstall(GM)
    if type(GM) ~= 'table' or type(GM.install) ~= 'function' or GM.botRolesWrapped then
        return
    end

    local install = GM.install
    GM.install = function(member, leader)
        local party = isBot(member) and B.botOnlyParty(member) or nil
        if not party then
            return install(member, leader) -- (a party with a real player in it: as it is)
        end

        local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
        if okR then
            B.wrapStock(R)
        end

        -- (2026-12-16) the Gambit Library is for parties of 2+: its
        -- profiles are party roles (a White Mage that waits to cure, a Black Mage that nukes once the tank has the monster
        -- below 85%); alone, the 14:42 session's Black Mages took 46 s a fight (18 s on Stock) and died twice as often.
        -- A bot alone keeps its job's Stock set (with the changes below), as before the library.
        active = { done = {}, member = (#party >= 2) and member or nil }
        local ok, result = pcall(install, member, leader)
        local done = active.done
        local library = active.library
        active = nil

        -- the party roles, after the rule build. (2026-12-10, the 08:33 session: 8 tanks used Berserk 3 s after they got
        -- the role) the build sets the role of the member AND of its leader from the leader's squad settings (squad_jobs.lua
        -- applyRoles: none for a bot, so 0), so each member's build put the leader back to "by job": every member's role
        -- is set again here (6 at most)
        local role = B.roleIn(member, party)
        B.setRoles(party)

        local words = {}
        for w in pairs(done) do
            words[#words + 1] = w
        end

        table.sort(words)
        local text = string.format('[gambits] %s: a bot party%s; %s; bot rule changes: %s', member:getName(),
            role and (', its ' .. role) or '', library or 'Stock set', #words > 0 and table.concat(words, ', ') or 'none')
        if told[member:getID()] ~= text then
            told[member:getID()] = text
            print(text)
        end

        if not ok then
            error(result, 0)
        end

        return result
    end
    GM.botRolesWrapped = true
end

-- every member's role in a bot party (after a rule build, which resets the leader's)
function B.setRoles(party)
    pcall(function()
        local J = require('modules/custom/lua/squad_jobs')
        for _, m in ipairs(party) do
            local want = B.roleValue(J, m:getMainJob(), B.roleIn(m, party))
            if m:getLocalVar('SQUAD_ROLE') ~= want then
                m:setLocalVar('SQUAD_ROLE', want)
            end
        end
    end)
end

-- the party role again every ROLE_EVERY s while the engine runs the bot (P.engineDrives, bots_party.lua): the tank or the
-- healer can change between two rule builds (a member joins, leaves, falls). Cost: a look at its party (6 at most) then.
B.ROLE_EVERY = 10
local roleAt = {}
function B.refreshRole(bot)
    local id = bot:getID()
    local t = os.time()
    if t < (roleAt[id] or 0) then
        return
    end

    roleAt[id] = t + B.ROLE_EVERY
    local party = B.botOnlyParty(bot)
    if not party then
        return -- (a real player's party: its own roles, from the player's squad settings)
    end

    local J = require('modules/custom/lua/squad_jobs')
    local want = B.roleValue(J, bot:getMainJob(), B.roleIn(bot, party))
    if bot:getLocalVar('SQUAD_ROLE') ~= want then
        bot:setLocalVar('SQUAD_ROLE', want)
    end
end

-- bots_party.lua calls this at its end with its own table
function B.hook(P)
    B.wrapInstall(require('modules/custom/lua/gambits_member'))
    if type(P) == 'table' and type(P.engineDrives) == 'function' and not P.botRolesWrapped then
        local engineDrives = P.engineDrives
        P.engineDrives = function(bot, leader)
            local on = engineDrives(bot, leader)
            if on then
                pcall(B.refreshRole, bot)
            end

            return on
        end
        P.botRolesWrapped = true
    end
end

return B
