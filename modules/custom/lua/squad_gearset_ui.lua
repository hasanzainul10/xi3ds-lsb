-----------------------------------
-- squad_gearset_ui.lua (2026-12-14, gear swaps stage 4): the Squads menu's "Gear sets" tab, server side.
--
--   !squad gearset <mate> [list]                 the gear sets of the mate's main job, as panel lines
--   !squad gearset <mate> new <name>             an empty set
--   !squad gearset <mate> outfit <name>          "New from outfit": a set of what the mate wears now
--   !squad gearset <mate> rename <no> <name>     another name (your Rule Sets of that job follow: squad_rulesets.lua)
--   !squad gearset <mate> copy <no> <name>
--   !squad gearset <mate> delete <no>
--   !squad gearset <mate> save <no> <pieces>     the pieces of the slots you changed, in the Gear view's own form
--                                                (squad_gearsave.lua: <part 0|1> then five characters a piece; 0000 = "no change")
--   !squad gearset <mate> lock on|off            "Lock weapons": no set changes this mate's Main, Sub or ranged slot
--   !squad gearset <mate> try <no>               "Try on": the mate wears the set for a few seconds, out of a fight
--
-- A set is the player's and the job's (squad_gearsets.lua), so the mate only says which job, whose "Lock weapons" and
-- whose fit is meant. A name may have spaces: every word after it belongs to it.
--
-- The answer to every form is the list again:
--   squadpanel:gst|<mate slot>|<no>|<name>|<pieces>        one set (pieces: five characters each, as above)
--   squadpanel:gsf|<mate slot>|<no>|<fits>|<of>|<why>      how it fits THIS mate: pieces it can wear now, of how many,
--                                                          and the first reason one is left out ("-" for none)
--   squadpanel:gste|<mate slot>|<sets>|<the most>|<lock 0/1>|<JOB>|<note>     the end; note: what went wrong ("-" for nothing)
-- and for "save" first the Gear view's own lines, with the kind "s":
--   squadpanel:gsr|<mate slot>|s|<equip slot>|<item id>|<why>     a piece that was refused
--   squadpanel:gsv|<mate slot>|s|<saved mask>|<refused mask>|0|0
--
-- What may be IN a set is checked for the job, not for one mate: an item, in a slot it fits, that the job can wear and
-- that was given to the squad. Its level, its race and (level 3) whether it lies in a mate's bag differ from mate to
-- mate: a mate wears the pieces it can and the others are left out, and the gsf line says so for the mate asked about.
-- Offered with the capability word gearsets1. deps = xi.squad.gearSave (squad.lua's helpers).
-----------------------------------
local U = {}

U.CAP = 'gearsets1'
U.TRY_SECONDS = 12

local function sets()
    local ok, G = pcall(require, 'modules/custom/lua/squad_gearsets')
    return (ok and type(G) == 'table') and G or nil
end

local function saver()
    local ok, S = pcall(require, 'modules/custom/lua/squad_gearsave')
    return (ok and type(S) == 'table') and S or nil
end

local function swap()
    local v2 = rawget(xi, 'v2')
    local s = type(v2) == 'table' and rawget(v2, 'gearswap') or nil
    return type(s) == 'table' and s or nil
end

-- (2026-12-15, the owner) a set saved, renamed or deleted while mates are out: they look at their gear again at their
-- next think (modules/custom/v2/gearswap.lua S.changed), not at their next call
local function tellBodies(player, names)
    local S = swap()
    if S ~= nil and type(S.changed) == 'function' then
        pcall(S.changed, player, nil, nil, names)
    end
end

function U.ready()
    local G = sets()
    return G ~= nil and G.engine()
end

local function short(text)
    text = tostring(text or ''):gsub('[|%c]', ' ')
    return #text > 90 and (text:sub(1, 87) .. '...') or text
end

local function info(id)
    local ok, i = pcall(GetSquadItemInfo, id)
    return (ok and type(i) == 'table' and i.valid) and i or nil
end

local function bagGear(player)
    local squad = rawget(xi, 'squad')
    local g = type(squad) == 'table' and squad.bagGear or nil
    return (type(g) == 'table' and type(g.on) == 'function' and g.on(player)) and g or nil
end

-- may this piece be in a set of this job? -> nil, or why not
function U.pieceProblem(player, job, slot, id, deps)
    local G = sets()
    local allowed = false
    for _, s in ipairs(G.SLOTS) do
        allowed = allowed or s == slot
    end

    if not allowed then
        return 'a gear set has no such slot (ammunition is chosen by the rule "Ranged attack with ...")'
    end

    local i = info(id)
    if i == nil then
        return 'that is not an equippable item'
    elseif not deps.hasBit(i.slot, slot) then
        return string.format('%s does not fit that slot', i.name)
    elseif not deps.hasBit(i.jobs, job - 1) then
        return string.format('%s cannot be worn by %s', i.name, deps.jobNames[job] or '?')
    elseif bagGear(player) == nil and deps.requireUnlock and not (GetSquadUnlocks(player:getID()) or {})[id] and not squadAllGearAllows(player, id) then
        return (tostring(squadNotGivenWhy(i, i.name)):gsub('%.$', ''))
    end

    return nil
end

-- how a set fits one mate now: pieces it can wear, of how many, the first reason one is left out
function U.fit(player, mate, set, deps)
    local fits, of, why = 0, 0, nil
    local level = (deps.levelsFor(mate))
    local bags = bagGear(player)
    for slot = 0, 15 do
        local id = set.items[slot]
        if id then
            of = of + 1
            local i = info(id)
            local problem = nil
            if i == nil then
                problem = 'an item that is no longer there'
            elseif (i.level or 0) > level then
                problem = string.format('%s needs level %d', i.name, i.level)
            elseif not squadRaceFits(i, mate.race) then
                problem = squadRaceWhy(i)
            elseif bags then
                local okS, stock = pcall(bags.stock, player, mate.id)
                if okS and type(stock) == 'table' and (stock[id] or 0) < 1 then
                    problem = string.format('%s is not in its bag', i.name)
                end
            end

            if problem then
                why = why or string.format('%s: %s', deps.slotNames[slot] or slot, problem)
            else
                fits = fits + 1
            end
        end
    end

    return fits, of, why
end

local function pieces(set)
    local S = saver()
    local list = {}
    for slot = 0, 15 do
        if set.items[slot] then
            list[#list + 1] = { slot = slot, id = set.items[slot] }
        end
    end

    return S.encode('s', true, list):sub(3) -- (without the kind and the part)
end

-- the list, as panel lines
function U.list(player, mate, deps, note)
    local G = sets()
    local say = deps.say
    local all = G.list(player, mate.mjob)
    if all == nil then
        say(player, string.format('squadpanel:gste|%d|0|%d|0|%s|%s', mate.slot, G.MAX, deps.jobNames[mate.mjob] or '?', 'Your gear sets could not be read.'))
        return
    end

    for _, set in ipairs(all) do
        say(player, string.format('squadpanel:gst|%d|%d|%s|%s', mate.slot, set.no, set.name, pieces(set)))
        local fits, of, why = U.fit(player, mate, set, deps)
        say(player, string.format('squadpanel:gsf|%d|%d|%d|%d|%s', mate.slot, set.no, fits, of, short(why or '-')))
    end

    local S = swap()
    local lock = player:getCharVar((S and S.LOCK_VAR or 'SQUAD_GSLOCK_') .. mate.id) == 1
    say(player, string.format('squadpanel:gste|%d|%d|%d|%d|%s|%s', mate.slot, #all, G.MAX, lock and 1 or 0, deps.jobNames[mate.mjob] or '?', short(note or '-')))
end

local function byNo(player, job, word)
    local no = tonumber(word)
    for _, set in ipairs(sets().list(player, job) or {}) do
        if set.no == no then
            return set
        end
    end

    return nil
end

local function words(args, from)
    local out = {}
    for i = from, #args do
        if args[i] ~= nil and args[i] ~= '' then
            out[#out + 1] = tostring(args[i])
        end
    end

    return table.concat(out, ' ')
end

-- the body's pieces are handed out again (a set changed), out of a fight
local function redress(player, mate, deps)
    local body = deps.mateBody and deps.mateBody(player, mate.id) or nil
    local kit = body and type(rawget(xi, 'recruits')) == 'table' and xi.recruits.kit or nil
    if type(kit) == 'table' and type(kit.now) == 'function' then
        pcall(kit.now, body)
    end

    return body
end

-- !squad gearset <mate> <args[1]> <args[2]> ...
function U.command(player, mate, args, deps)
    local G = sets()
    if G == nil or not G.engine() then
        deps.say(player, string.format('squadpanel:gste|%d|0|0|0|%s|%s', mate.slot, deps.jobNames[mate.mjob] or '?', 'This server does not keep gear sets yet (it needs the updated map server).'))
        return
    end

    local job = mate.mjob
    local what = string.lower(tostring(args[1] or 'list'))
    local note = nil
    if what == 'new' or what == 'outfit' then
        local name = words(args, 2)
        if G.find(player, job, (G.cleanName(name)) or '') ~= nil then
            note = string.format('There is a gear set "%s" for this job already.', (G.cleanName(name)))
        else
            local items = {}
            if what == 'outfit' then
                for slot, id in pairs(type(mate.equip) == 'table' and mate.equip[job] or {}) do
                    items[slot] = id
                end
            end

            local _, why = G.save(player, job, name, items)
            note = why and (why:gsub('^%l', string.upper) .. '.') or nil
        end
    elseif what == 'rename' or what == 'copy' then
        local set = byNo(player, job, args[2])
        if set == nil then
            note = 'There is no such gear set.'
        else
            local done, why
            if what == 'rename' then
                done, why = G.rename(player, job, set.name, words(args, 3))
                -- the Rule Sets that name it follow (the owner's decision: rules point at the name)
                if done and done.name ~= set.name then
                    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
                    if okR and type(R) == 'table' and type(R.renameGearSet) == 'function' then
                        pcall(R.renameGearSet, player, job, set.name, done.name)
                    end

                    tellBodies(player, { old = set.name, new = done.name })
                end
            else
                done, why = G.copy(player, job, set.name, words(args, 3))
            end

            note = why and (why:gsub('^%l', string.upper) .. '.') or nil
        end
    elseif what == 'delete' then
        local set = byNo(player, job, args[2])
        local ok, why = false, 'there is no such gear set'
        if set ~= nil then
            ok, why = G.delete(player, job, set.name)
            if ok then
                tellBodies(player)
            end
        end

        note = (not ok) and (tostring(why):gsub('^%l', string.upper) .. '.') or nil
    elseif what == 'save' then
        local set = byNo(player, job, args[2])
        local S = saver()
        local kind, last, list = nil, nil, nil
        if S ~= nil then
            kind, last, list = S.parse('e' .. tostring(args[3] or ''))
        end

        if set == nil or kind == nil then
            note = set == nil and 'There is no such gear set.' or 'The pieces could not be read: nothing was changed.'
        else
            local items, saved, refused = {}, 0, 0
            for slot, id in pairs(set.items) do
                items[slot] = id
            end

            -- each piece by itself, for the job
            local fine = {}
            for _, p in ipairs(list) do
                local why = p.id ~= 0 and U.pieceProblem(player, job, p.slot, p.id, deps) or nil
                if why then
                    refused = refused + 2 ^ p.slot
                    deps.say(player, string.format('squadpanel:gsr|%d|s|%d|%d|%s', mate.slot, p.slot, p.id, short(why)))
                else
                    fine[#fine + 1] = p
                end
            end

            -- (2026-12-15, the owner: a Vermillion Cloak in a set did not take the set's head piece away) the set as it
            -- will be, by the rules of an outfit (squad_gearsave.lua M.resolve): a piece that covers another slot takes
            -- the set's piece there away, a piece in a covered slot takes the covering one away, a two-handed Main takes
            -- the Sub away, a Rare piece is in the set once. What is refused is said per slot; what came off, in the note.
            local target, accepted, refusedNow, off = S.resolve(items, fine, {
                player = player, mate = mate, job = job, deps = deps, race = nil, charId = player:getID(), level = 99,
                dual = nil, bagGear = nil,
            })
            for slot, r in pairs(refusedNow) do
                refused = refused + 2 ^ slot
                deps.say(player, string.format('squadpanel:gsr|%d|s|%d|%d|%s', mate.slot, slot, r.id or 0, short(r.why)))
            end

            for slot in pairs(accepted) do
                saved = saved + 2 ^ slot
            end

            local gone = {}
            for slot = 0, 15 do
                if off[slot] then
                    gone[#gone + 1] = string.format('%s came off the set (%s)', deps.slotNames[slot] or slot, off[slot])
                end
            end

            if #gone > 0 then
                note = table.concat(gone, '; ') .. '.'
                note = note:gsub('^%l', string.upper)
            end

            items = {}
            for slot = 0, 15 do
                items[slot] = target[slot]
            end

            if saved > 0 then
                local done, why = G.save(player, job, set.name, items)
                if not done then
                    refused, saved = refused + saved, 0
                    note = tostring(why):gsub('^%l', string.upper) .. '.'
                else
                    tellBodies(player)
                end
            end

            deps.say(player, string.format('squadpanel:gsv|%d|s|%d|%d|0|0', mate.slot, saved, refused))
            local _ = last
        end
    elseif what == 'lock' then
        local S = swap()
        local on = string.lower(tostring(args[2] or '')) ~= 'off'
        player:setCharVar((S and S.LOCK_VAR or 'SQUAD_GSLOCK_') .. mate.id, on and 1 or 0)
        tellBodies(player)
    elseif what == 'try' then
        local set = byNo(player, job, args[2])
        local S = swap()
        local body = deps.mateBody and deps.mateBody(player, mate.id) or nil
        if set == nil then
            note = 'There is no such gear set.'
        elseif S == nil or type(S.try) ~= 'function' or body == nil then
            note = 'Try on needs a New mate that is out.'
        else
            redress(player, mate, deps)
            local ok, why = S.try(body, set.name, U.TRY_SECONDS)
            note = ok and string.format('%s wears "%s" for %d seconds.', mate.name, set.name, U.TRY_SECONDS)
                or (tostring(why or 'it cannot try it on now'):gsub('^%l', string.upper) .. '.')
        end
    elseif what ~= 'list' then
        note = 'Use: !squad gearset <mate> [list | new <name> | outfit <name> | rename <no> <name> | copy <no> <name> | delete <no> | lock on|off | try <no>]'
    end

    if what ~= 'list' and what ~= 'try' then
        redress(player, mate, deps)
    end

    U.list(player, mate, deps, note)
end

return U
