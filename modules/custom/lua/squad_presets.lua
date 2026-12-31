-----------------------------------
-- Party presets for your squad (XI: Forever Offline, 2026-12-13; Discord #suggestions, Dragus "Squad Party Presets")
--
--   !squad preset                        your presets
--   !squad preset save <1-5> [name]      the mates that are out now, their order, jobs and food
--   !squad preset call <1-5 or name>     those mates come with those jobs; the others go home
--   !squad preset name <1-5> <name>      another name
--   !squad preset delete <1-5>
--
-- squad.lua loads this file with require when it is asked for (it is not in init.txt: it overrides nothing).
-- A call uses the squad's own commands (dismiss, job, sub, reapply, call), so every rule they have counts here too: a job
-- you have not unlocked, the random squad, the call timer, a fallen mate, ventures, and a character that changes jobs in a
-- town only. A preset never changes your call order (!squad order).
--
-- Kept on your character (char vars):
--   SQUAD_PRESETMASK              which presets there are (bit 0 = preset 1)
--   SQUAD_PRENAME<n>_<1-3>        its name, five letters in each. No "_" before <n>: the launcher reads SQUAD_<word>_<number>
--                                 as a mate's own setting and gives it the mate's new number when a character moves worlds
--   SQUAD_PRE_<mate id>_<n>       this mate in preset n: place * 10000 + main job * 100 + support job
--   SQUAD_PREFOOD_<mate id>_<n>   its food: item id * 4 + mode (squad_meals.lua); 0 = its own pick
--   SQUAD_PRERS_<mate id>_<n>     (2026-12-16, Discord blitz) its Rule Set for the preset's main job: the set's number, -1 =
--                                 its job rules (no set), 0 = not kept (a preset saved before this: the choice is left alone)
--   SQUAD_PRERSH_<mate id>_<n>    that set's id check number (squad_rulesets.lua R.idHash; 0 = none), as SQUAD_RSH_
--   (These two have the mate id first, like SQUAD_PRE_: the launcher gives them the mate's new number like the others.)
-----------------------------------
local P = {}

P.MAX = 5
P.NAME_MAX = 15
P.MASK = 'SQUAD_PRESETMASK'
P.AWAY_MS = 3000 -- the mates that were sent home are gone by then
local LETTERS = ' abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789' -- (63: 0 is "no letter")

local function say(player, text)
    xi.squad.say(player, text)
end

P.mateVar = function(mateId, n)
    return string.format('SQUAD_PRE_%d_%d', mateId, n)
end

P.foodVar = function(mateId, n)
    return string.format('SQUAD_PREFOOD_%d_%d', mateId, n)
end

P.nameVar = function(n, part)
    return string.format('SQUAD_PRENAME%d_%d', n, part)
end

P.rsVar = function(mateId, n)
    return string.format('SQUAD_PRERS_%d_%d', mateId, n)
end

P.rsHashVar = function(mateId, n)
    return string.format('SQUAD_PRERSH_%d_%d', mateId, n)
end

local function rulesets()
    local ok, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    return ok and type(R) == 'table' and type(R.select) == 'function' and R or nil
end

local function put(player, var, value)
    if player:getCharVar(var) ~= value then
        player:setCharVar(var, value)
    end
end

-----------------------------------
-- names and which presets there are
-----------------------------------
P.clean = function(text)
    local out = tostring(text or ''):gsub('[_%s]+', ' '):gsub('[^%w ]', ''):gsub('^ +', '')
    return (out:sub(1, P.NAME_MAX):gsub(' +$', ''))
end

P.name = function(player, n)
    local out = {}
    for part = 1, 3 do
        local value, letters = player:getCharVar(P.nameVar(n, part)), {}
        for i = 5, 1, -1 do
            local at = value % 64
            letters[i] = at > 0 and LETTERS:sub(at, at) or ''
            value = math.floor(value / 64)
        end

        out[part] = table.concat(letters)
    end

    local name = table.concat(out)
    return name ~= '' and name or ('Preset ' .. n)
end

P.setName = function(player, n, text)
    text = P.clean(text)
    for part = 1, 3 do
        local value = 0
        for i = 1, 5 do
            local letter = text:sub((part - 1) * 5 + i, (part - 1) * 5 + i)
            value = value * 64 + (letter ~= '' and (LETTERS:find(letter, 1, true) or 0) or 0)
        end

        put(player, P.nameVar(n, part), value)
    end
end

P.exists = function(player, n)
    return math.floor(player:getCharVar(P.MASK) / 2 ^ (n - 1)) % 2 == 1
end

local function setExists(player, n, on)
    if P.exists(player, n) ~= on then
        player:setCharVar(P.MASK, player:getCharVar(P.MASK) + (on and 1 or -1) * 2 ^ (n - 1))
    end
end

-- a preset by its number or its name; nil when there is none
P.find = function(player, word)
    local n = tonumber(word)
    if n ~= nil and n >= 1 and n <= P.MAX and n == math.floor(n) and P.exists(player, n) then
        return n
    end

    local want = string.lower(P.clean(word))
    for i = 1, P.MAX do
        if want ~= '' and P.exists(player, i) and string.lower(P.name(player, i)) == want then
            return i
        end
    end

    return nil
end

-- the mates of preset n in their order: { { mate, place, mjob, sjob, food, mode }, ... }
P.members = function(player, squad, n)
    local out = {}
    for _, mate in ipairs(squad) do
        local code = player:getCharVar(P.mateVar(mate.id, n))
        if code > 0 then
            local food = player:getCharVar(P.foodVar(mate.id, n))
            out[#out + 1] =
            {
                mate = mate, place = math.floor(code / 10000), mjob = math.floor(code / 100) % 100, sjob = code % 100,
                food = math.floor(food / 4), mode = food % 4,
                rs = player:getCharVar(P.rsVar(mate.id, n)), rsh = player:getCharVar(P.rsHashVar(mate.id, n)),
            }
        end
    end

    table.sort(out, function(a, b)
        if a.place ~= b.place then
            return a.place < b.place
        end

        return a.mate.slot < b.mate.slot
    end)

    return out
end

-----------------------------------
-- who is out
-----------------------------------
-- this mate as a character in your party (New bodies), or nil
local function bodyOf(player, mateId)
    local member = type(rawget(xi, 'v2')) == 'table' and xi.v2.member or nil
    if type(member) ~= 'table' or type(member.cardOf) ~= 'function' then
        return nil
    end

    for _, one in pairs(player:getParty() or {}) do
        if one:getID() ~= player:getID() and one:getObjType() ~= xi.objType.TRUST then
            local id, owner = member.cardOf(one)
            if id == mateId and owner == player:getID() then
                return one
            end
        end
    end

    return nil
end

-- 'trust' | 'body' | nil. A character on its way counts as out.
local function outAs(player, mate)
    if xi.squad.isSummoned(player, mate.id) then
        return 'trust'
    end

    local recruits = rawget(xi, 'recruits')
    if type(recruits) == 'table' and type(recruits.mateOut) == 'function' and recruits.mateOut(player, mate) then
        return 'body'
    end

    return bodyOf(player, mate.id) ~= nil and 'body' or nil
end

-- inside an instance nobody new can enter: a preset there is for those that are with you
local function shutOut(player, wanted)
    local arena = rawget(xi, 'v2') ~= nil and rawget(xi.v2, 'arena') or nil
    if arena == nil or arena.closed(player) ~= 'instance' then
        return nil
    end

    for _, m in pairs(wanted) do
        if outAs(player, m.mate) == nil then
            return string.format('%s cannot come to you here now, so nobody was sent home.', m.mate.name)
        end
    end

    return nil
end

local function mateAgain(player, id)
    for _, mate in ipairs(GetSquad(player:getID()) or {}) do
        if mate.id == id then
            return mate
        end
    end

    return nil
end

-----------------------------------
-- the commands
-----------------------------------
local function jobsText(deps, mjob, sjob)
    return (deps.jobNames[mjob] or '???') .. (sjob ~= 0 and ('/' .. (deps.jobNames[sjob] or '???')) or '')
end

P.describe = function(player, squad, n, deps)
    local who = {}
    for _, m in ipairs(P.members(player, squad, n)) do
        who[#who + 1] = m.mate.name .. ' ' .. jobsText(deps, m.mjob, m.sjob)
    end

    return string.format('%d. %s: %s', n, P.name(player, n), #who > 0 and table.concat(who, ', ') or 'nobody (its mates were deleted)')
end

P.clear = function(player, squad, n)
    for _, mate in ipairs(squad) do
        put(player, P.mateVar(mate.id, n), 0)
        put(player, P.foodVar(mate.id, n), 0)
        put(player, P.rsVar(mate.id, n), 0)
        put(player, P.rsHashVar(mate.id, n), 0)
    end
end

-- (2026-12-16, Discord blitz) the set that preset member m wants (its kept number and id check, as R.resolve finds a chosen
-- set: the number, or the id when the set only got a new number) -> set, or nil when it is gone
local function presetSet(R, store, m)
    local set = store.byNum[m.rs]
    if set ~= nil and R.JOB_IDS[set.job] == m.mjob and (m.rsh == 0 or R.idHash(set.id) == m.rsh) then
        return set
    end

    if m.rsh ~= 0 then
        local found = {}
        for _, other in ipairs(store.list) do
            if R.JOB_IDS[other.job] == m.mjob and R.idHash(other.id) == m.rsh then
                found[#found + 1] = other
            end
        end

        if #found == 1 then
            return found[1]
        end
    end

    return nil
end

-- Makes the preset's Rule Set this mate's choice for the preset's main job, as choosing it in Gambits does. -> true when the
-- choice changed. Nothing kept (an older preset), or the same choice already: nothing. A deleted set: the choice stays, said.
P.restoreSet = function(player, mate, m, ctx)
    local R = m.rs ~= 0 and rulesets() or nil
    if R == nil then
        return false
    end

    local num = R.selectedNum(player, mate.id, m.mjob)
    local hash = tonumber(player:getCharVar(R.hashVarName(mate.id, m.mjob))) or 0
    if m.rs < 0 then
        if num <= 0 then
            return false
        end

        R.select(player, mate.id, m.mjob, nil)
        return true
    end

    if num == m.rs and hash == m.rsh then
        return false
    end

    ctx.store = ctx.store or R.load()
    local set = presetSet(R, ctx.store, m)
    if set == nil then
        say(player, string.format('%s keeps its Rule Set: set %d of this preset is gone.', mate.name, m.rs))
        return false
    end

    if num == set.num and (hash == 0 or hash == R.idHash(set.id)) then
        return false
    end

    R.select(player, mate.id, m.mjob, set)
    return true
end

P.save = function(player, squad, n, name, deps)
    local place, who = 0, {}
    for _, mate in ipairs(xi.squad.orderedSquad(player, squad)) do
        if outAs(player, mate) ~= nil then
            who[#who + 1] = mate
        end
    end

    if #who == 0 then
        say(player, 'A preset is made of the mates that are out: call the ones you want first.')
        return false
    end

    P.clear(player, squad, n)
    for _, mate in ipairs(who) do
        place = place + 1
        player:setCharVar(P.mateVar(mate.id, n), place * 10000 + mate.mjob * 100 + (mate.sjob or 0))
        local meals = deps.food and deps.food.meals
        if meals then
            local pick, mode = player:getCharVar(meals.pickVar(mate.id)), player:getCharVar(meals.modeVar(mate.id))
            put(player, P.foodVar(mate.id, n), pick * 4 + mode % 4)
        end

        -- (2026-12-16, Discord blitz) its Rule Set choice for this job, as it is stored (-1: its job rules)
        local R = rulesets()
        if R then
            local num = R.selectedNum(player, mate.id, mate.mjob)
            local kept = num > 0 and num or -1
            -- (alliances) the Stock Alliance set is the choice -1 (R.ALLIANCE_NUM), which a preset reads as "its job rules":
            -- such a choice is not kept (0), so calling the preset leaves it alone
            if num == R.ALLIANCE_NUM then
                kept = 0
            end

            put(player, P.rsVar(mate.id, n), kept)
            put(player, P.rsHashVar(mate.id, n), num > 0 and (tonumber(player:getCharVar(R.hashVarName(mate.id, mate.mjob))) or 0) or 0)
        end
    end

    if name ~= '' or not P.exists(player, n) then
        P.setName(player, n, name)
    end

    setExists(player, n, true)
    say(player, 'Saved preset ' .. P.describe(player, squad, n, deps))
    return true
end

-- why a preset cannot be called now, or nil
P.refusal = function(player)
    local function is(entity, method, ...)
        local ok, yes = pcall(entity[method], entity, ...)
        return ok and yes == true
    end

    if is(player, 'isInMogHouse') or is(player, 'inMogHouse') then
        return 'Leave the Mog House first: nobody can come to you there.'
    elseif is(player, 'isDead') then
        return 'Not while you are down.'
    elseif is(player, 'hasStatusEffect', xi.effect.CHARM_I) or is(player, 'hasStatusEffect', xi.effect.CHARM_II) then
        return 'You cannot call your squad while you are charmed.'
    end

    local arena = type(rawget(xi, 'v2')) == 'table' and rawget(xi.v2, 'arena') or nil
    if type(arena) == 'table' and type(arena.closed) == 'function' then
        -- (in an instance P.call looks at who is wanted)
        local ok, why = pcall(arena.closed, player)
        if ok and why and why ~= 'instance' then
            return 'Nobody can come to you here now, so nobody was sent home.'
        end
    end

    for _, member in pairs(player:getPartyWithTrusts()) do
        if member:getZoneID() == player:getZoneID() and is(member, 'isEngaged') then
            return 'Not in a fight: call a preset when it is over.'
        end
    end

    return nil
end

P.call = function(player, squad, n, deps)
    local members = P.members(player, squad, n)
    if #members == 0 then
        say(player, string.format('%s has no mates any more (they were deleted).', P.name(player, n)))
        return false
    end

    local why = P.refusal(player)
    if why == nil and player:getLocalVar('SQUAD_PRESET_BUSY') > os.time() then
        why = 'The last preset is still being called.'
    end

    if why ~= nil then
        say(player, why)
        return false
    end

    -- places in the party that are not your squad's: you, other players, bots
    local taken, wanted = #player:getPartyWithTrusts(), {}
    for _, mate in ipairs(squad) do
        if xi.squad.isSummoned(player, mate.id) or bodyOf(player, mate.id) ~= nil then
            taken = taken - 1
        end
    end

    -- (alliances, 2026-12-13) while an alliance is formed: its room, not the party's (squad.lua xi.squad.callRoom)
    local room, home = (xi.squad.MAX_ACTIVE or 5) + 1 - taken, {}
    if type(xi.squad.callRoom) == 'function' then
        room = xi.squad.callRoom(player, taken)
    end

    for i, m in ipairs(members) do
        if i <= room then
            wanted[m.mate.id] = m
        else
            home[#home + 1] = m.mate.name
        end
    end

    why = shutOut(player, wanted)
    if why ~= nil then
        say(player, why)
        return false
    end

    say(player, string.format('%s:', P.name(player, n)))
    if #home > 0 then
        say(player, string.format('Your party has no room for %s.', table.concat(home, ', ')))
    end

    local left = false
    for _, mate in ipairs(squad) do
        if wanted[mate.id] == nil and outAs(player, mate) ~= nil then
            xi.squad.command(player, 'dismiss', tostring(mate.slot))
            left = true
        end
    end

    local count, calls, ctx = 0, left and P.AWAY_MS or 0, {}
    for _, m in ipairs(members) do
        local mate, slot = m.mate, tostring(m.mate.slot)
        local out = wanted[mate.id] ~= nil and outAs(player, mate) or nil
        local away = type(xi.squad.ventures) == 'table' and wanted[mate.id] ~= nil and xi.squad.ventures.away(player, mate) or nil
        if wanted[mate.id] == nil then
            away = nil
        elseif away then
            say(player, away)
        else
            local changed = mate.mjob ~= m.mjob or (mate.sjob or 0) ~= m.sjob
            local newMain = mate.mjob ~= m.mjob -- (before the job command, which may change this table in place)
            local now = mate
            if changed then
                -- the squad's own commands: their checks, and the settings kept per job come with the job. (Quiet: they end
                -- with "dismiss and call them again", which is done here.)
                xi.squad.quietSave = true
                local ok, whyJobs = pcall(function()
                    if mate.mjob ~= m.mjob then
                        xi.squad.command(player, 'job', slot, deps.jobNames[m.mjob])
                    end

                    xi.squad.command(player, 'sub', slot, m.sjob ~= 0 and deps.jobNames[m.sjob] or 'none')
                end)
                xi.squad.quietSave = nil
                if not ok then
                    print('[squad] preset, jobs: ' .. tostring(whyJobs))
                end

                now = mateAgain(player, mate.id) or mate
            end

            local meals = deps.food and deps.food.meals
            if meals then
                local meal = { trusts = xi.squad.squadTrusts(player) }
                if player:getCharVar(meals.pickVar(mate.id)) ~= m.food then
                    meals.set(player, mate, m.food, meal)
                end

                if player:getCharVar(meals.modeVar(mate.id)) ~= m.mode then
                    meals.setMode(player, mate, m.mode, meal)
                end
            end

            -- (2026-12-16, Discord blitz) its Rule Set for this job becomes the preset's (only when it got the job)
            local setChanged = false
            if now.mjob == m.mjob then
                local okSet, result = pcall(P.restoreSet, player, mate, m, ctx)
                if okSet then
                    setChanged = result == true
                else
                    print('[squad] preset, Rule Set: ' .. tostring(result))
                end
            end

            if now.mjob ~= m.mjob then
                say(player, string.format('%s %s: it cannot be %s now.', mate.name, out and 'keeps its job' or 'stays home',
                    deps.jobNames[m.mjob] or 'that job'))
            elseif out == 'trust' and (changed or setChanged) then
                xi.squad.command(player, 'reapply', slot)
            elseif out == 'body' and (changed or setChanged) then
                -- a character takes its card's jobs by itself (squad_recruits.lua: in a town only, when the world says so)
                if changed and xi.recruits.lookNow then
                    xi.recruits.lookNow(player, mate)
                end

                -- the same main job, another set: it builds its rules again where it stands (gambits_member.lua M.reapplyBodies).
                -- A new main job brings that job's set with it (its rule build reads the choice for the job it has).
                if setChanged and not newMain then
                    xi.squad.command(player, 'reapply', slot)
                end
            elseif out == nil then
                player:timer(calls, function(entity)
                    xi.squad.command(entity, 'call', slot)
                end)
                calls = calls + (xi.squad.CALL_GAP_MS or 1500)
                count = count + 1
            end
        end
    end

    player:setLocalVar('SQUAD_PRESET_BUSY', os.time() + math.ceil(calls / 1000))
    if count == 0 and not left then
        say(player, 'Everyone in it that can come is with you.')
    end

    return true
end

-- a mate was deleted (squad.lua)
P.forget = function(player, mateId)
    for n = 1, P.MAX do
        put(player, P.mateVar(mateId, n), 0)
        put(player, P.foodVar(mateId, n), 0)
        put(player, P.rsVar(mateId, n), 0)
        put(player, P.rsHashVar(mateId, n), 0)
    end
end

-- the Squads menu's lines (servermenu 1.75, cap3 presets1): squadpanel:preset|<n>|<name>|<slot>:<JOB/SUB>[#<set>],...
-- (2026-12-16) #<set>: its Rule Set number, #0 its job rules, nothing when the preset keeps none. servermenu 1.75 reads
-- <slot>:<JOB/SUB> with gmatch and skips the rest.
P.panel = function(player, squad, deps)
    if player:getCharVar(P.MASK) == 0 then
        return
    end

    for n = 1, P.MAX do
        if P.exists(player, n) then
            local who = {}
            for _, m in ipairs(P.members(player, squad, n)) do
                who[#who + 1] = string.format('%d:%s%s', m.mate.slot, jobsText(deps, m.mjob, m.sjob),
                    m.rs ~= 0 and ('#' .. math.max(m.rs, 0)) or '')
            end

            say(player, string.format('squadpanel:preset|%d|%s|%s', n, P.name(player, n), #who > 0 and table.concat(who, ',') or '-'))
        end
    end
end

-- deps = { jobNames, food }
P.command = function(player, squad, words, deps)
    local what = string.lower(tostring(words[1] or 'list'))
    local function rest(from)
        local out = {}
        for i = from, 9 do
            if words[i] ~= nil then
                out[#out + 1] = tostring(words[i])
            end
        end

        return table.concat(out, ' ')
    end

    if what == 'list' or what == '' then
        local any = false
        for n = 1, P.MAX do
            if P.exists(player, n) then
                any = true
                say(player, P.describe(player, squad, n, deps))
            end
        end

        say(player, any and 'Call one: !squad preset call <number or name>'
            or 'No presets yet. Call the mates you want, then: !squad preset save 1 <name>')
        return
    end

    if what == 'save' then
        local n, from = tonumber(words[2]), 3
        if n == nil then
            from = 2
            for i = P.MAX, 1, -1 do
                n = (not P.exists(player, i)) and i or n
            end

            if n == nil then
                say(player, string.format('You have %d presets, the most there can be: !squad preset save <1-%d> <name> saves over one.', P.MAX, P.MAX))
                return
            end
        end

        if n < 1 or n > P.MAX or n ~= math.floor(n) then
            say(player, string.format('A preset has a number from 1 to %d.', P.MAX))
            return
        end

        P.save(player, squad, n, P.clean(rest(from)), deps)
        return
    end

    if what ~= 'call' and what ~= 'delete' and what ~= 'name' then
        say(player, '!squad preset   |   save <1-5> [name]   |   call <number or name>   |   name <1-5> <name>   |   delete <1-5>')
        return
    end

    local n = P.find(player, what == 'name' and tostring(words[2] or '') or rest(2))
    if n == nil then
        say(player, 'There is no such preset. Yours: !squad preset')
    elseif what == 'call' then
        P.call(player, squad, n, deps)
    elseif what == 'name' then
        P.setName(player, n, rest(3))
        say(player, string.format('Preset %d is called %s.', n, P.name(player, n)))
    else
        local name = P.name(player, n)
        P.clear(player, squad, n)
        P.setName(player, n, '')
        setExists(player, n, false)
        say(player, string.format('Deleted the preset %s. Your mates are as they were.', name))
    end
end

return P
