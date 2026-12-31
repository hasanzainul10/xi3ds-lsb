-----------------------------------
-- !squad spells locked (2026-11-30, Cove: "!squad spells could list current spells that are locked that your squad
-- could learn"). With the launcher option "learn spells from scrolls" on, a spell a job learns at level 18 or above
-- needs its scroll given to the squad once (squad.lua squadLearnScroll). This lists, for the jobs your mates are on
-- now (main and support job), the spells they are high enough to cast but still need the scroll for, and how many
-- more come at higher levels. Blue magic is left out: it is learned from monsters, not scrolls.
--
-- Called from squad.lua (near Lua's local limit, so the work is here):
--   require('modules/custom/lua/squad_spells_locked')(player, squad, unlocks, ctx)
--   squad   = GetSquad(charId); unlocks = GetSquadUnlocks(charId)
--   ctx     = { say, pretty (spell name), jobNames, levelsFor (xi.squad.levelsFor), spellKey (SQUAD_SPELL_KEY) }
-----------------------------------
local BLU          = 16
local SCROLL_BASE  = 4608 -- a spell's scroll is item 4608 + spell id (squad.cpp squadScrollSpell)
local AUTO_BELOW   = 18
local LINE_CHARS   = 118 -- (2026-12-02, Hasuko: names cut off) a chat line is cut after about 150 characters
local MAX_LEVEL    = 75  -- the era's level cap: spells above it are never counted

local hasScroll = {} -- [spell id] = true / false (cached: SquadScrollSpell looks at the item)

local function scrollTeaches(spellId)
    if hasScroll[spellId] == nil then
        local ok, sc = pcall(SquadScrollSpell, SCROLL_BASE + spellId)
        hasScroll[spellId] = ok and type(sc) == 'table' and sc.spell == spellId
    end

    return hasScroll[spellId]
end

-- (2026-12-02, Hasuko: "also some OOE spells") the expansion each spell belongs to, from the server's own spell list
-- (sql/spell_list.sql content_tag); a spell of an expansion this world has off is never listed. nil: could not be read.
local contentOf = nil
local function spellContent()
    if contentOf ~= nil then
        return contentOf or nil
    end

    contentOf = false
    local f = io.open('sql/spell_list.sql', 'r')
    if not f then
        -- (2026-12-10) LandSandBoat moved the spell list to data/spells.yaml: each spell's "id:" and "content:" lines
        local y = io.open('data/spells.yaml', 'r')
        if not y then
            return nil
        end

        local map, id = {}, nil
        for line in y:lines() do
            if line:match('^  %S') then
                id = nil
            end

            local n = line:match('^    id:%s+(%d+)')
            if n then
                id = tonumber(n)
            end

            local tag = line:match('^    content:%s+(%w+)')
            if tag and id then
                map[id] = string.lower(tag)
            end
        end

        y:close()
        contentOf = map
        return map
    end

    local map = {}
    for line in f:lines() do
        local id = line:match('^INSERT INTO `spell_list` VALUES %((%d+),')
        if id then
            local tag = line:match(',([^,]+),[^,]+,[^,]+%);%s*$')
            tag = tag and tag:match("^'(%w+)'$")
            if tag then
                map[tonumber(id)] = string.lower(tag)
            end
        end
    end

    f:close()
    contentOf = map
    return map
end

local function inEra(spellId)
    local map = spellContent()
    local tag = map and map[spellId]
    if not tag then
        return true
    end

    if type(squadContentOn) == 'function' then
        local ok, on = pcall(squadContentOn, tag)
        return not ok or on == true
    end

    return true
end

-- the names in lines that fit the chat: the first with the job, the rest indented
local function wrap(head, names)
    local lines, cur = {}, head
    for i, name in ipairs(names) do
        local piece = (i == #names) and name or (name .. ',')
        if #cur + 1 + #piece > LINE_CHARS and cur ~= head and cur ~= '   ' then
            lines[#lines + 1] = cur
            cur = '   ' .. piece
        else
            cur = (cur == head or cur == '   ') and (cur .. piece) or (cur .. ' ' .. piece)
        end
    end

    lines[#lines + 1] = cur
    return lines
end

-- (2026-12-18, Discord Kupo Nut: spells "missing" that a New mate knows) a mate out as a New body (a character in your
-- party or alliance, its card's id = mate.id), or nil: a Classic mate, or not out
local function bodyOf(player, mateId)
    local v2 = type(xi) == 'table' and rawget(xi, 'v2') or nil
    local member = type(v2) == 'table' and v2.member or nil
    if mateId == nil or type(member) ~= 'table' or type(member.cardOf) ~= 'function' then
        return nil
    end

    local walk = type(xi.squad) == 'table' and rawget(xi.squad, 'partyWalk') or nil
    local okP, party = pcall(function()
        if type(walk) == 'function' then
            return walk(player)
        end

        return player:getParty()
    end)
    for _, one in pairs(okP and type(party) == 'table' and party or {}) do
        local okC, id, owner = pcall(function()
            if one:getID() == player:getID() or one:getObjType() == xi.objType.TRUST then
                return nil
            end

            if player.getZoneID and one:getZoneID() ~= player:getZoneID() then
                return nil
            end

            return member.cardOf(one)
        end)
        if okC and id == mateId and owner == player:getID() then
            return one
        end
    end

    return nil
end

-- A card can name the next job while the character waits for town. Level Sync
-- can also lower either job. Use the same character as the learned spell rows.
local function currentJobs(body, job, level, sub, subLevel)
    if body then
        local ok, liveJob, liveLevel, liveSub, liveSubLevel = pcall(function()
            return body:getMainJob(), body:getMainLvl(), body:getSubJob() or 0, body:getSubLvl() or 0
        end)
        if ok and liveJob and liveJob > 0 and liveLevel and liveLevel > 0 then
            return liveJob, liveLevel, liveSub, liveSubLevel
        end
    end

    return job, level, sub, subLevel
end

-- (2026-12-18) a body knows its spells itself (body:hasSpell, as the profile's "learned"): such a spell is not locked
local function bodyKnows(body, spellId)
    if body == nil then
        return false
    end

    local ok, has = pcall(function() return body:hasSpell(spellId) end)
    return ok and has == true
end

-- [job id] = the highest level a mate has it at right now (main or support job)
-- (2026-12-18) and holders[job] = { { level, body or false } }: each mate on that job (for bodies that know a spell)
local function jobsInSquad(player, squad, levelsFor)
    local jobs, holders = {}, {}
    for _, mate in ipairs(squad or {}) do
        local ok, main, sub, subLevel = pcall(levelsFor, mate, nil, player)
        if ok then
            local body = bodyOf(player, mate.id) or false
            local job
            job, main, sub, subLevel = currentJobs(body, mate.mjob, main, sub, subLevel)
            if job and job > 0 then
                if (jobs[job] or 0) < main then
                    jobs[job] = main
                end

                holders[job] = holders[job] or {}
                table.insert(holders[job], { main or 0, body })
            end

            if sub and sub > 0 then
                if (jobs[sub] or 0) < subLevel then
                    jobs[sub] = subLevel
                end

                holders[sub] = holders[sub] or {}
                table.insert(holders[sub], { subLevel or 0, body })
            end
        end
    end

    return jobs, holders
end

-- (2026-12-18) true when every mate on `job` high enough for the spell (level >= at) is a body that knows it
local function knownByAll(holders, job, at, spellId)
    local list = holders and holders[job]
    if list == nil then
        return false
    end

    local any = false
    for _, h in ipairs(list) do
        if h[1] >= at then
            if not bodyKnows(h[2] or nil, spellId) then
                return false
            end

            any = true
        end
    end

    return any
end

-- (2026-12-28, optional jobs) the spells only the optional jobs learn (optional_jobs_spells_data.lua): taught at their
-- level, never from a scroll (trustutils.cpp optionalOwn, bots_party.lua ownSpell)
local optionalOwnSpells = nil
local function optionalOwnSpell(id)
    if optionalOwnSpells == nil then
        optionalOwnSpells = {}
        local okO, own = pcall(require, 'modules/custom/lua/optional_jobs_spells_data')
        for _, list in pairs(okO and type(own) == 'table' and own or {}) do
            for _, row in ipairs(list) do
                optionalOwnSpells[row[2]] = true
            end
        end
    end

    return optionalOwnSpells[id] == true
end
-- the spells `jobs` ([job id] = level) could cast now but still need the scroll for: now[job] = { { at, name, key } },
-- and how many more of those jobs' spells come at higher levels (up to the cap)
-- (2026-12-18) holders (jobsInSquad): a spell every mate on the job already knows as a body is left out
local function scan(D, jobs, unlocks, spellKey, pretty, holders, personal)
    local now, later = {}, 0
    for name, s in pairs(D.SPELL) do
        local id = s.id
        if id and id > 0 and id < 1024 and type(s.lv) == 'table' and not unlocks[spellKey + id] then
            local anyNow, anyLater = false, false
            for job, level in pairs(jobs) do
                local at = s.lv[job]
                if job ~= BLU and at and at >= AUTO_BELOW and at <= MAX_LEVEL and inEra(id) and scrollTeaches(id) and not optionalOwnSpell(id) then
                    if at <= level and holders ~= nil and knownByAll(holders, job, at, id) then
                        anyNow = true -- (known already: neither locked now nor counted for later)
                        if personal then
                            -- The other job can grant this spell below the scroll threshold.
                            local automatic = false
                            for other, reached in pairs(jobs) do
                                local need = s.lv[other]
                                if need and need > 0 and need < AUTO_BELOW and need <= reached then
                                    automatic = true
                                    break
                                end
                            end

                            if not automatic then
                                personal[string.lower(name)] = true
                            end
                        end
                    elseif at <= level then
                        now[job] = now[job] or {}
                        table.insert(now[job], { at = at, name = pretty(string.lower(name)), key = string.lower(name) })
                        anyNow = true
                    else
                        anyLater = true
                    end
                end
            end

            if anyLater and not anyNow then
                later = later + 1
            end
        end
    end

    return now, later
end

local function locked(player, squad, unlocks, ctx)
    local okData, D = pcall(require, 'modules/custom/lua/core_spell_data')
    if not okData or type(D) ~= 'table' or type(D.SPELL) ~= 'table' then
        ctx.say(player, 'The spell list could not be read, so the locked spells cannot be shown.')
        return
    end

    if type(SquadScrollSpell) ~= 'function' then
        ctx.say(player, 'This server is too old to list locked spells.')
        return
    end

    local jobs, holders = jobsInSquad(player, squad, ctx.levelsFor)
    if next(jobs) == nil then
        ctx.say(player, 'You have no squad mates yet.')
        return
    end

    local now, later = scan(D, jobs, unlocks, ctx.spellKey, ctx.pretty, holders)

    local order = {}
    for job in pairs(now) do
        order[#order + 1] = job
    end

    table.sort(order)
    if #order == 0 then
        ctx.say(player, 'Nothing is locked at your mates\' current jobs and levels: every spell they can cast now is learned.')
    else
        ctx.say(player, 'Spells your mates could cast now but still need the scroll for (trade it to a mate, or !squad give scroll_of_<spell>):')
        for _, job in ipairs(order) do
            local list = now[job]
            table.sort(list, function(a, b)
                if a.at ~= b.at then
                    return a.at < b.at
                end

                return a.name < b.name
            end)

            local names = {}
            for _, entry in ipairs(list) do
                names[#names + 1] = entry.name
            end

            for _, line in ipairs(wrap((ctx.jobNames[job] or ('job ' .. job)) .. ' (lv ' .. jobs[job] .. '): ', names)) do
                ctx.say(player, line)
            end
        end
    end

    if later > 0 then
        ctx.say(player, string.format('%d more of their jobs\' spells come at higher levels, up to %d (they need scrolls too).', later, MAX_LEVEL))
    end
end

-- (2026-12-01, Hasuko: "it says she learnt them and she doesn't know them") the level-up line ("<mate> learns: ...")
-- named every spell of the new level. With spells from scrolls on, the ones the job gets at 18 or above come only from
-- a scroll: they are named only when the squad already learned that scroll. Anything that goes wrong: the list as it was.
local function levelUpShown(mate, names, scrollsOn, unlocks, spellKey)
    if not scrollsOn or type(names) ~= 'table' or #names == 0 then
        return names
    end

    local ok, result = pcall(function()
        local D = require('modules/custom/lua/core_spell_data')
        local job = mate:getMainJob()
        local out = {}
        for _, name in ipairs(names) do
            local s = D.SPELL[string.upper(tostring(name))]
            local at = s and type(s.lv) == 'table' and s.lv[job]
            if not (at and at >= AUTO_BELOW and at < 255) or (s.id and (optionalOwnSpell(s.id) or unlocks[(spellKey or 60000) + s.id])) then
                out[#out + 1] = name
            end
        end

        return out
    end)

    return ok and type(result) == 'table' and result or names
end

-- (2026-12-02, Hasuko: "Can we get a GUI version") the Squads menu's Spells and abilities window shows one mate's
-- locked spells: !squad sheet adds, after the mate's spells,
--   squadsheet:lockedspell|<spell, lower case with _>|<level>|<job>   squadsheet:lockedlater|<how many at higher levels>
-- for its main and support job at their levels now. ctx = { say, jobNames, spellKey }. Nothing when scrolls are off.
local function sheet(player, mate, main, sub, subLevel, unlocks, ctx)
    local okData, D = pcall(require, 'modules/custom/lua/core_spell_data')
    if not okData or type(D) ~= 'table' or type(D.SPELL) ~= 'table' or type(SquadScrollSpell) ~= 'function' then
        return
    end

    local body = bodyOf(player, mate.id)
    local jobs, job = {}, nil
    job, main, sub, subLevel = currentJobs(body, mate.mjob, main, sub, subLevel)
    if job and job > 0 then
        jobs[job] = main or 0
    end

    if sub and sub > 0 and (jobs[sub] or 0) < (subLevel or 0) then
        jobs[sub] = subLevel
    end

    -- (2026-12-18, Discord Kupo Nut) out as a New body: what the character knows is learned, not locked
    local holders = nil
    if body ~= nil then
        holders = {}
        for job, level in pairs(jobs) do
            holders[job] = { { level, body } }
        end
    end

    local personal = body and {} or nil
    local now, later = scan(D, jobs, unlocks or {}, ctx.spellKey or 60000, function(n) return n end, holders, personal)
    local rows = {}
    for job, list in pairs(now) do
        for _, entry in ipairs(list) do
            rows[#rows + 1] = { at = entry.at, key = entry.key, job = (ctx.jobNames or {})[job] or tostring(job) }
        end
    end

    table.sort(rows, function(a, b)
        if a.at ~= b.at then
            return a.at < b.at
        end

        return a.key < b.key
    end)
    for _, row in ipairs(rows) do
        ctx.say(player, string.format('squadsheet:lockedspell|%s|%d|%s', row.key, row.at, row.job))
    end

    -- Older menus read only the first number. A V2 profile also reports the number
    -- of locked rows and spells known personally without a shared scroll unlock.
    local summary = string.format('squadsheet:lockedlater|%d', later)
    if personal then
        local names = {}
        for name in pairs(personal) do
            table.insert(names, name)
        end

        table.sort(names)
        summary = string.format('%s|%d|%d|', summary, #rows, #names)
        local examples = table.concat(names, ',', 1, math.min(3, #names))
        if #summary + #examples <= LINE_CHARS then
            summary = string.format('%s%s', summary, examples)
        end
    end

    ctx.say(player, summary)
end

-- require('modules/custom/lua/squad_spells_locked')(player, squad, unlocks, ctx) lists the locked spells;
-- .levelUpShown(mate, names, scrollsOn, unlocks, spellKey) filters the level-up line
return setmetatable({ levelUpShown = levelUpShown, sheet = sheet }, {
    __call = function(_, ...)
        return locked(...)
    end,
})
