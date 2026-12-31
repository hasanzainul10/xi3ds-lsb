-----------------------------------
-- squad_gearsave.lua (2026-12-14): a mate's whole outfit (or its whole look) saved by ONE command.
--
-- Until now the Squads menu's Gear view sent one "!squad equip" per click, and the game needs 2.2 seconds between two
-- chat lines: sixteen slots took over half a minute, and the order of the clicks decided what was refused (a Rare ring
-- moved from one finger to the other had to come off first). The menu (servermenu 1.80) now keeps the clicks as a draft
-- and sends them together when you press Save:
--
--   !squad gearsave <mate> <kind><part><pieces>
--     kind    e = what it wears (for its main job), l = its look (lockstyle)
--     part    1 = the last (or only) line, 0 = more follows (a typed chat line is kept short; two lines at most)
--     pieces  five characters each: the equip slot as one hex digit (0 main ... f back), the item id as four base 36
--             digits (0000 = take off / show its own gear)
--
-- The outfit is checked AS IT WILL BE, not piece by piece in the order sent: the level, the job, the race, the slot and
-- that the piece was given (level 3: that it lies in the mate's bag, as often as it is worn) for each piece by itself,
-- then a Rare piece worn twice, a Sub that does not go with Main and a piece another one covers, on the whole outfit.
-- A piece that is refused does not stop the others: they are saved, and the refused one is named with its reason.
--
-- The answer, as hidden panel lines:
--   squadpanel:gsr|<mate slot>|<kind>|<equip slot>|<item id>|<why>     a piece that was refused (the slot stays as it was)
--   squadpanel:gso|<mate slot>|<kind>|<equip slot>|<why>               a piece that came off because of another one
--   squadpanel:gsv|<mate slot>|<kind>|<saved mask>|<refused mask>|<off mask>|<shown>
--     shown   1 = it wears it now, 2 = once its fight is over, 0 = at its next call (a Classic mate, or one that is away)
--   squadpanel:gsx|<mate slot>|<why>                                   the line could not be read: nothing was changed
--
-- Offered with the capability word gearsave1 (cap3). What may be worn is decided by squad.lua's own helpers
-- (squadGearConflict's rules: squadGearIsRare, squadSubConflict, the rslot cover rule, squadRaceFits); nothing is
-- decided twice. squad.lua hands its locals over as xi.squad.gearSave (it is at Lua's limit for locals).
-----------------------------------
local M = {}

M.CAP = 'gearsave1'
M.PART_WAIT = 20 -- seconds a first line waits for its second one

local DIGITS = '0123456789abcdefghijklmnopqrstuvwxyz'

local function bit(mask, n)
    return math.floor((tonumber(mask) or 0) / 2 ^ n) % 2 == 1
end

-- 'e1' .. pieces -> kind, last, { { slot, id } ... } | nil, why
function M.parse(word)
    word = string.lower(tostring(word or ''))
    local kind, part, body = word:match('^([el])([01])([0-9a-z]*)$')
    if kind == nil then
        return nil, 'not a gear line'
    end

    if #body % 5 ~= 0 or #body > 16 * 5 then
        return nil, 'a piece is cut off'
    end

    local pieces, seen = {}, {}
    for at = 1, #body, 5 do
        local slot = tonumber(body:sub(at, at), 16)
        local id = tonumber(body:sub(at + 1, at + 4), 36)
        if slot == nil or id == nil then
            return nil, 'a piece cannot be read'
        end

        if seen[slot] then
            return nil, 'a slot is named twice'
        end

        seen[slot] = true
        pieces[#pieces + 1] = { slot = slot, id = id }
    end

    return kind, part == '1', pieces
end

-- (for tests and tools) the same line the menu makes
function M.encode(kind, last, pieces)
    local out = { kind, last and '1' or '0' }
    for _, p in ipairs(pieces) do
        local id, text = p.id, ''
        for _ = 1, 4 do
            local d = id % 36
            text = DIGITS:sub(d + 1, d + 1) .. text
            id = math.floor(id / 36)
        end

        out[#out + 1] = string.format('%x', p.slot) .. text
    end

    return table.concat(out)
end

local function infoOf(id)
    if id == nil or id == 0 then
        return nil
    end

    local ok, info = pcall(GetSquadItemInfo, id)
    return (ok and type(info) == 'table' and info.valid) and info or nil
end

local function isRare(id)
    local ok, rare = pcall(squadGearIsRare, id)
    return ok and rare == true
end

local function bagGearOf(player)
    local squad = rawget(xi, 'squad')
    local g = type(squad) == 'table' and squad.bagGear or nil
    if type(g) == 'table' and type(g.on) == 'function' and g.on(player) then
        return g
    end

    return nil
end

-- The outfit as it will be. old: { [slot] = id } worn now; pieces: what was asked for; ctx: { player, mate, job, level,
-- dual, race, charId, deps, bagGear }.
-- -> target { [slot] = id }, accepted { [slot] = true }, refused { [slot] = { id, why } }, off { [slot] = why }
function M.resolve(old, pieces, ctx)
    local deps = ctx.deps
    local target, accepted, refused, off = {}, {}, {}, {}
    for s = 0, 15 do
        local id = tonumber(old[s]) or 0
        target[s] = id ~= 0 and id or nil
    end

    local before = {}
    for s = 0, 15 do
        before[s] = target[s]
    end

    local unlocks = nil
    local function given(id)
        if ctx.bagGear ~= nil or not deps.requireUnlock then
            return true
        end

        unlocks = unlocks or GetSquadUnlocks(ctx.charId) or {}
        return unlocks[id] or squadAllGearAllows(ctx.player, id)
    end

    -- each piece by itself
    for _, p in ipairs(pieces) do
        local s, id = p.slot, p.id
        if s < 0 or s > 15 then
            refused[s] = { id = id, why = 'there is no such slot' }
        elseif id == 0 then
            target[s], accepted[s] = nil, true
        else
            local info = infoOf(id)
            local why = nil
            if info == nil then
                why = 'that is not an equippable item'
            elseif not deps.hasBit(info.slot, s) then
                why = string.format('%s does not fit that slot', info.name)
            elseif not given(id) then
                why = tostring(squadNotGivenWhy(info, info.name)):gsub('%.$', '')
            elseif (info.level or 0) > ctx.level then
                why = string.format('%s needs level %d, but %s is level %d as %s', info.name, info.level, ctx.mate.name, ctx.level,
                    deps.jobNames[ctx.job] or '?')
            elseif not deps.hasBit(info.jobs, ctx.job - 1) then
                why = string.format('%s cannot be worn by %s', info.name, deps.jobNames[ctx.job] or '?')
            elseif ctx.race ~= nil and not squadRaceFits(info, ctx.race) then
                why = squadRaceWhy(info)
            end

            if why then
                refused[s] = { id = id, why = why }
            else
                target[s], accepted[s] = id, true
            end
        end
    end

    local function revert(s, why)
        refused[s] = { id = target[s] or 0, why = why }
        accepted[s] = nil
        target[s] = before[s]
    end

    local function takeOff(s, why)
        off[s] = why
        target[s] = nil
    end

    -- the whole outfit: one thing is put right, then it is looked at again (every round refuses a new piece or takes an
    -- old one off, so it ends)
    local function round()
        -- a Rare piece worn twice: the new one of the two is refused (both new: the later slot)
        for a = 0, 15 do
            local id = target[a]
            if id and isRare(id) then
                for b = a + 1, 15 do
                    if target[b] == id and (accepted[a] or accepted[b]) then
                        local loser = accepted[b] and b or a
                        local info = infoOf(id)
                        revert(loser, string.format('%s is Rare: it is already worn in another slot', info and info.name or 'that item'))
                        return true
                    end
                end
            end
        end

        -- level 3: as many in its bag as it wears
        if ctx.bagGear then
            local fake = { id = ctx.mate.id, name = ctx.mate.name, equip = { [ctx.job] = target } }
            for s = 0, 15 do
                if accepted[s] and target[s] then
                    local info = infoOf(target[s])
                    local ok, fine, why = pcall(ctx.bagGear.canWear, ctx.player, fake, ctx.job, target[s], s, info and info.name or nil)
                    if ok and not fine then
                        revert(s, (tostring(why or 'it is not in its bag'):gsub('%.$', '')))
                        return true
                    end
                end
            end
        end

        -- Sub beside Main: a new Sub that does not go with Main is refused; a new Main takes an old Sub off (as the game does)
        if target[1] and (accepted[0] or accepted[1]) then
            local ok, why = pcall(squadSubConflict, infoOf(target[0]), infoOf(target[1]), ctx.dual)
            if ok and why then
                if accepted[1] then
                    revert(1, why)
                else
                    takeOff(1, why)
                end

                return true
            end
        end

        -- a piece that takes other slots away (a cloak the head): a new one takes the old piece there off, a new piece in
        -- such a slot takes the old covering piece off, and of two new ones the covering piece stays
        for s = 0, 15 do
            local info = infoOf(target[s])
            local takes = info and tonumber(info.rslot) or 0
            if takes > 0 then
                for t = 0, 15 do
                    if t ~= s and target[t] and deps.hasBit(takes, t) and (accepted[s] or accepted[t]) then
                        if accepted[s] and accepted[t] then
                            revert(t, string.format('%s covers that slot', info.name))
                        elseif accepted[s] then
                            takeOff(t, string.format('%s covers that slot', info.name))
                        else
                            takeOff(s, string.format('it covers %s', deps.slotNames[t] or 'that slot'))
                        end

                        return true
                    end
                end
            end
        end

        return false
    end

    for _ = 1, 64 do
        if not round() then
            break
        end
    end

    return target, accepted, refused, off
end

local function mask(set)
    local m = 0
    for s in pairs(set) do
        if s >= 0 and s <= 15 then
            m = m + 2 ^ s
        end
    end

    return m
end

local function short(text)
    text = tostring(text or ''):gsub('[|%c]', ' ')
    return #text > 96 and (text:sub(1, 93) .. '...') or text
end

local function answer(say, player, mate, kind, accepted, refused, off, shown)
    for s = 0, 15 do
        if refused[s] then
            say(player, string.format('squadpanel:gsr|%d|%s|%d|%d|%s', mate.slot, kind, s, refused[s].id or 0, short(refused[s].why)))
        end
    end

    for s = 0, 15 do
        if off[s] then
            say(player, string.format('squadpanel:gso|%d|%s|%d|%s', mate.slot, kind, s, short(off[s])))
        end
    end

    say(player, string.format('squadpanel:gsv|%d|%s|%d|%d|%d|%d', mate.slot, kind, mask(accepted), mask(refused), mask(off), shown))
end

-- what it wears, for its main job
function M.saveGear(player, mate, pieces, deps)
    local job = mate.mjob
    local old = (type(mate.equip) == 'table' and mate.equip[job]) or {}
    local ctx = {
        player = player, mate = mate, job = job, deps = deps, race = mate.race, charId = player:getID(),
        level = (deps.levelsFor(mate)),
        dual = squadCanDualWield(job, deps.levelsFor(mate, nil, player)),
        bagGear = bagGearOf(player),
    }
    local target, accepted, refused, off = M.resolve(old, pieces, ctx)

    local autoOn = player:getCharVar('SQUAD_AUTOEQUIP') == 1
    for s = 0, 15 do
        local was, now = tonumber(old[s]) or 0, target[s] or 0
        if was ~= now then
            SetSquadEquip(mate.id, job, s, now)
        end

        -- (as !squad equip / unequip) Auto-equip stays on: a slot chosen by hand is locked, so it keeps what you chose
        if accepted[s] and autoOn and not squadGearLocked(player, mate.id, job, s) then
            squadGearLockSet(player, mate.id, job, s, true)
        end
    end

    -- a mate out as a character puts it on now (squad_recruit_kit.lua K.now), or once its fight is over
    local shown = 0
    local body = deps.mateBody and deps.mateBody(player, mate.id) or nil
    local kit = body and type(rawget(xi, 'recruits')) == 'table' and xi.recruits.kit or nil
    if body and type(kit) == 'table' and type(kit.now) == 'function' then
        local ok, done = pcall(kit.now, body)
        if not ok then
            print('[squad] gearsave: ' .. tostring(done))
        end

        shown = (ok and done) and 1 or 2
    end

    answer(deps.say, player, mate, 'e', accepted, refused, off, shown)
    return target, accepted, refused, off
end

-- its look (lockstyle): each slot by itself
function M.saveLook(player, mate, pieces, deps)
    local accepted, refused = {}, {}
    local bagGear = bagGearOf(player)
    local unlocks = nil
    for _, p in ipairs(pieces) do
        local s, id = p.slot, p.id
        local why = nil
        if not SQUAD_LS_SLOTS[s] then
            why = 'that slot does not show on a character'
        elseif id ~= 0 then
            local info = infoOf(id)
            if info == nil then
                why = 'that is not something you can wear'
            elseif not deps.hasBit(info.slot, s) then
                why = string.format('%s does not show in that slot', info.name)
            elseif bagGear then
                local ok, fine, whyS = pcall(bagGear.canShow, player, mate, id, info.name)
                if ok and not fine then
                    why = (tostring(whyS or 'it is not in its bag'):gsub('%.$', ''))
                end
            elseif deps.requireUnlock then
                unlocks = unlocks or GetSquadUnlocks(player:getID()) or {}
                if not unlocks[id] and not squadAllGearAllows(player, id) then
                    why = (tostring(squadNotGivenWhy(info, info.name)):gsub('%.$', ''))
                end
            end

            if why == nil and not squadRaceFits(info, mate.race) then
                why = squadRaceWhy(info)
            end
        end

        if why then
            refused[s] = { id = id, why = why }
        else
            squadLockstyleSet(player, mate.id, s, id)
            accepted[s] = true
        end
    end

    local shown = 0
    if next(accepted) ~= nil then
        local ok, text = pcall(SQUAD_CAMPX.lookApply, player, mate)
        shown = (ok and tostring(text):find('in a moment', 1, true)) and 1 or 0
    end

    answer(deps.say, player, mate, 'l', accepted, refused, {}, shown)
    return accepted, refused
end

local waiting = {} -- [char id .. ':' .. mate id .. kind] = { at, pieces }: a first line that waits for its second

-- !squad gearsave <mate> <word>
function M.command(player, mate, word, deps)
    local kind, last, pieces = M.parse(word)
    if kind == nil then
        deps.say(player, string.format('squadpanel:gsx|%d|%s', mate.slot, short(last)))
        deps.say(player, 'Use the Squads menu (a mate\'s Gear view, Save) for this, or !squad equip <slot> <item>.')
        return
    end

    local key = player:getID() .. ':' .. mate.id .. kind
    local held = waiting[key]
    waiting[key] = nil
    if held and os.time() - held.at <= M.PART_WAIT then
        local named = {}
        for _, p in ipairs(pieces) do
            named[p.slot] = true
        end

        for _, p in ipairs(held.pieces) do
            if not named[p.slot] then -- (the later line wins)
                pieces[#pieces + 1] = p
            end
        end
    end

    if not last then
        waiting[key] = { at = os.time(), pieces = pieces }
        return
    end

    if #pieces == 0 then
        deps.say(player, string.format('squadpanel:gsv|%d|%s|0|0|0|0', mate.slot, kind))
        return
    end

    if kind == 'e' then
        M.saveGear(player, mate, pieces, deps)
    else
        M.saveLook(player, mate, pieces, deps)
    end
end

M.bit = bit
return M
