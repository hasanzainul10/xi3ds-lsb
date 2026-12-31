-----------------------------------
-- Bot-only parties: the community Gambit Library instead of the Stock sets (2026-12-15)
--
-- A bot in a party with no real player (bots_gambit_roles.lua decides
-- that) gets, instead of its job's Stock set, the library profile of its main job (bots_gambit_library_data.lua, made by
-- tools/gen_bots_gambit_library.py from the library page):
--   * the profile for its exact main/support pair when there is one, else the profile of its main job (its own rules
--     work with any support job; a row for another support job is left out by the rule build, as for any set);
--   * with a support job the profile was not written for: that support job's rows taken from other profiles that use it
--     (L.SUB_ACTIONS: /WAR Berserk and Warcry, /NIN Utsusemi, /SAM Hasso and Meditate, /WHM cures, /BLM Aspir);
--   * the Stock set's tank rows of its job (Provoke when it is the party's tank / when the party has none), which the
--     library's damage profiles leave out;
--   * skipped: profiles marked experimental, and the special ones (L.SKIP_KINDS: Colibri camps, a puller, a backup healer,
--     a melee Bard); no profile for its job or level: the Stock set, as before.
-- Parties with a real player, squad mates and your own !gambits: unchanged. L.ENABLED = false: every bot back on Stock.
-- Every rule still goes through squad_rulesets.lua R.ruleProblems (what this map server can run), as the Stock sets do.
-----------------------------------
local L = {}

L.ENABLED = true
L.DATA_MODULE = 'modules/custom/lua/bots_gambit_library_data'
L.SKIP_STATE = { experimental = true }
L.SKIP_KINDS = { 'COLIBRI', 'Puller', 'Backup', 'Melee' }
L.SUB_ACTIONS = {
    WAR = { BERSERK = true, WARCRY = true, AGGRESSOR = true },
    NIN = { UTSUSEMI_ICHI = true, UTSUSEMI_NI = true },
    SAM = { HASSO = true, MEDITATE = true, THIRD_EYE = true },
    WHM = { CURE = true },
    BLM = { ASPIR = true },
}
L.SUB_DONOR_SKIP = { WHM = { RDM = true, PLD = true } } -- (a Red Mage's or Paladin's cures are its own, not /WHM rows)
L.FIRST = { UTSUSEMI_ICHI = true, UTSUSEMI_NI = true } -- (sub rows put at the top; the others go before the weapon skills)
-- Conditions read differently for bots: { [name] = replacement }. (2026-12-16: "My hate below N%" was read as "the
-- monster is not on me" for one session, on a wrong reading of the 13:15 logs - the nukes missing were those of bots
-- alone on library sets, not of a hate check; the 14:42 session's bots alone cast none at all with it. Undone: the library's rows run as
-- written.)
L.SWAP_CONDS = {}

local data = nil
function L.data()
    if data == nil then
        local ok, d = pcall(require, L.DATA_MODULE)
        data = (ok and type(d) == 'table' and d.format == 'xifo-bot-library' and type(d.profiles) == 'table') and d or false
        if not data then
            print('[bots] Gambit Library: ' .. L.DATA_MODULE .. ' could not be read: bots keep the Stock sets')
        end
    end

    return data or nil
end

local function copy(v)
    if type(v) ~= 'table' then
        return v
    end

    local out = {}
    for k, x in pairs(v) do
        out[k] = copy(x)
    end

    return out
end

local function usable(p)
    if L.SKIP_STATE[p.state or ''] then
        return false
    end

    for _, word in ipairs(L.SKIP_KINDS) do
        if string.find(p.kind or '', word, 1, true) then
            return false
        end
    end

    return true
end

-- the profile for a main job, support job name (or nil) and level: exact pair first, then the narrowest level band
function L.pick(job, sub, lvl)
    local d = L.data()
    if not d then
        return nil
    end

    local best, bestScore
    for i, p in ipairs(d.profiles) do
        if p.job == job and usable(p) and lvl >= (p.lo or 1) and lvl <= (p.hi or 75) then
            local score = (p.sub == sub and 0 or 1000) + ((p.hi or 75) - (p.lo or 1)) + i / 1000
            if not bestScore or score < bestScore then
                best, bestScore = p, score
            end
        end
    end

    return best
end

-- a rule's conditions with L.SWAP_CONDS swapped (in place, on a copy): how many
function L.swapConds(rule)
    local n = 0
    local function swap(c)
        local to = type(c) == 'table' and L.SWAP_CONDS[c[1]]
        if not to then
            return c
        end

        n = n + 1
        local out = copy(to)
        out.orPrev = c.orPrev
        return out
    end

    rule.cond, rule.cond2 = swap(rule.cond), swap(rule.cond2)
    for i, c in ipairs(rule.conds or {}) do
        rule.conds[i] = swap(c)
    end

    return n
end

local function actionName(rule)
    return type(rule.action) == 'table' and rule.action[2] or nil
end

local function hasCondName(rule, name)
    for _, c in ipairs(rule.conds or { rule.cond, rule.cond2 }) do
        if type(c) == 'table' and c[1] == name then
            return true
        end
    end

    return false
end

-- the rows of support job `sub` from the other profiles that use it (not the main job's own profile)
function L.subRows(job, sub)
    local d, wanted = L.data(), L.SUB_ACTIONS[sub or '']
    if not d or not wanted then
        return {}
    end

    local out, seen = {}, {}
    for _, p in ipairs(d.profiles) do
        if p.sub == sub and p.job ~= job and usable(p) and not (L.SUB_DONOR_SKIP[sub] or {})[p.job] then
            for _, rule in ipairs(p.rules or {}) do
                local name = actionName(rule)
                local key = tostring(name) .. '|' .. tostring(rule.target)
                if name and wanted[name] and not seen[key] then
                    seen[key] = true
                    out[#out + 1] = rule
                end
            end
        end
    end

    return out
end

-- the set the rule build gets for this bot (the shape of squad_rulesets.lua R.stockSet), or nil (Stock): set, words
-- R: squad_rulesets; stockSet: the original R.stockSet (for the tank rows)
function L.setFor(member, jobId, R, stockSet)
    if not L.ENABLED or type(R) ~= 'table' then
        return nil
    end

    local ok, job, lvl, sub, subLvl = pcall(function()
        return member:getMainJob(), member:getMainLvl(), member:getSubJob(), member:getSubLvl()
    end)
    if not ok or type(job) ~= 'number' then
        return nil
    end

    local jobName = R.jobName and R.jobName(job) or nil
    local want = type(jobId) == 'number' and (R.jobName and R.jobName(jobId)) or jobId
    if jobName == nil or want ~= jobName then
        return nil -- (another job's set asked for: not this bot's)
    end

    local subName = (sub and sub ~= 0 and (subLvl or 0) > 0 and R.jobName) and R.jobName(sub) or nil
    local p = L.pick(jobName, subName, lvl)
    if not p then
        return nil
    end

    local rules = copy(p.rules)
    local have = {}
    for _, rule in ipairs(rules) do
        have[tostring(actionName(rule))] = true
    end

    -- its support job's rows, when the profile was written for another one
    local added = 0
    if subName and subName ~= p.sub then
        local firstWs = #rules + 1
        for i, rule in ipairs(rules) do
            if type(rule.action) == 'table' and (rule.action[1] == 'ws' or rule.action[1] == 'sata') then
                firstWs = i
                break
            end
        end

        local top = 0
        for _, rule in ipairs(L.subRows(jobName, subName)) do
            local name = tostring(actionName(rule))
            if not have[name] then
                have[name] = true
                local r = copy(rule)
                added = added + 1
                r.id = 'lib_s' .. added
                if L.FIRST[name] then
                    top = top + 1
                    table.insert(rules, top, r)
                    firstWs = firstWs + 1
                else
                    table.insert(rules, firstWs, r)
                    firstWs = firstWs + 1
                end
            end
        end
    end

    -- the Stock set's tank rows of its job (Provoke as the party's tank, or when the party has none)
    local tankRows = 0
    local okS, stock = pcall(stockSet, jobId)
    if okS and type(stock) == 'table' then
        for _, rule in ipairs(stock.rules or {}) do
            if hasCondName(rule, 'IN_ROLE_TANK') or hasCondName(rule, 'NOT_PT_HAS_TANK') then
                local r = copy(rule)
                tankRows = tankRows + 1
                r.id = 'lib_t' .. tankRows
                table.insert(rules, tankRows, r)
            end
        end
    end

    local swapped = 0
    for _, rule in ipairs(rules) do
        swapped = swapped + L.swapConds(rule)
    end

    -- what this map server can run (as R.stockSet does)
    local set = { format = R.SET_FORMAT, version = R.VERSION, num = 0, id = 'library.' .. p.key, name = 'Library ' .. p.title,
                  job = jobName, stock = true, readonly = true, rules = {} }
    local left = 0
    for _, rule in ipairs(rules) do
        local okP, why = pcall(R.ruleProblems, rule)
        if okP and type(why) == 'table' and #why == 0 then
            set.rules[#set.rules + 1] = rule
        else
            left = left + 1
        end
    end

    local words = string.format('library %s (%s)%s%s%s%s', p.key, tostring(L.data().source),
        added > 0 and string.format(', +%d %s rows', added, subName) or '',
        tankRows > 0 and string.format(', +%d tank rows', tankRows) or '',
        swapped > 0 and string.format(', %d hate checks read as not on me', swapped) or '',
        left > 0 and string.format(', %d rows this server cannot run', left) or '')
    return set, words
end

return L
