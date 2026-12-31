-----------------------------------
-- XI: Forever Offline (2026-12-07, krazy, Phenomffxi, Art-Machine): !merits
-- With Expanded merit caps on (RULES > Comforts), the server lets a merit go past the era's limits, but the game's own
-- merit menu still greys the + out at the era's numbers (HP shows 8/8), so the raise is never sent. !merits sends it
-- from the chat line instead: player:raiseMerit (lua_base_entity.cpp) runs the same server checks as the menu (merit
-- points, the merit's own maximum, its group's limit). In your Mog House, as the menu is.
--   !merits                    your merit points, and how to use it
--   !merits <name>             one merit: upgrades, its maximum, the next upgrade's cost
--   !merits up <name> [n]      raise it (n times, at most 15 in one go)
--   !merits down <name> [n]    lower it (the points are not given back, as with the menu)
-- Names: hp, mp, str, dex, vit, agi, int, mnd, chr, dagger, sword, enhancing_magic ... or any xi.merit name.
-- Needs the map server built with raiseMerit (rebuild); without it the command says so.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = {} -- (a plain table: this file overrides nothing, and a Module:new with no overrides logs "No overrides declared" as an error at every server start)

local ALIAS = { HP = 'MAX_HP', MP = 'MAX_MP' }

local function say(player, text)
    player:printToPlayer('[Merits] ' .. text, xi.msg.channel.SYSTEM_3)
end

local function pretty(name)
    return (string.gsub(string.lower(name), '_', ' '))
end

-- the merit a word names: exact, then with _SKILL / _MAGIC_SKILL, then the only name that contains it
local function find(word)
    word = string.upper((string.gsub(word or '', '[%s%-]+', '_')))
    if word == '' or type(xi.merit) ~= 'table' then
        return nil
    end

    word = ALIAS[word] or word
    for _, name in ipairs({ word, word .. '_SKILL', word .. '_MAGIC_SKILL' }) do
        if type(xi.merit[name]) == 'number' then
            return name, xi.merit[name]
        end
    end

    local hits = {}
    for name, id in pairs(xi.merit) do
        if type(id) == 'number' and string.find(name, word, 1, true) then
            hits[#hits + 1] = name
        end
    end

    if #hits == 1 then
        return hits[1], xi.merit[hits[1]]
    end

    table.sort(hits)
    return nil, nil, hits
end

local function line(player, name, id)
    local u = player:getMeritUpgrade(id)
    if u == nil then
        return string.format('%s: not a merit this world has.', pretty(name))
    end

    local nextCost = u.count < u.max and string.format(', next costs %d', u.next) or ''
    return string.format('%s: %d/%d%s (%d in its group). You have %d merit point(s).', pretty(name), u.count, u.max,
        nextCost, u.group, player:getMeritCount())
end

local command = {}
command.cmdprops = { permission = 0, parameters = 's' } -- every player, on their own character

command.onTrigger = function(player, text)
    if type(player.raiseMerit) ~= 'function' then
        say(player, 'This needs the updated map server (rebuild it).')
        return
    end

    local words = {}
    for w in string.gmatch(text or '', '%S+') do
        words[#words + 1] = w
    end

    local verb = string.lower(words[1] or '')
    if verb == '' then
        say(player, string.format('You have %d merit point(s). !merits <name> shows one merit; !merits up <name> [times] raises it, !merits down <name> lowers it (in your Mog House). Names: hp, mp, str, dex, dagger, enhancing_magic ...', player:getMeritCount()))
        say(player, 'With Expanded merit caps on, this raises merits past the era limits that the game\'s merit menu greys out.')
        return
    end

    local up, down = verb == 'up' or verb == 'raise', verb == 'down' or verb == 'lower'
    local first = (up or down) and 2 or 1
    local times = 1
    if (up or down) and tonumber(words[#words]) and #words > 2 then
        times = math.max(1, math.min(15, math.floor(tonumber(words[#words]))))
        table.remove(words)
    end

    local name, id, hits = find(table.concat(words, '_', first))
    if name == nil then
        if hits and #hits > 1 then
            local shown = {}
            for i = 1, math.min(8, #hits) do
                shown[i] = pretty(hits[i])
            end

            say(player, 'Which one? ' .. table.concat(shown, ', ') .. (#hits > 8 and ' ...' or ''))
        else
            say(player, 'No merit called "' .. table.concat(words, ' ', first) .. '". Try hp, mp, str, dagger, enhancing_magic ...')
        end

        return
    end

    if not (up or down) then
        say(player, line(player, name, id))
        return
    end

    if not player:inMogHouse() then
        say(player, 'Merits are changed in your Mog House, as with the merit menu.')
        return
    end

    local before = player:getMeritUpgrade(id)
    if before == nil then
        say(player, line(player, name, id))
        return
    end

    local done   = 0
    for _ = 1, times do
        local was = player:getMeritUpgrade(id)
        local now = player:raiseMerit(id, down)
        if was == nil or now < 0 or now == was.count then
            break
        end

        done = done + 1
    end

    if done == 0 and before then
        local why
        if down then
            why = 'it has no upgrades to take off'
        elseif before.count >= before.max then
            why = string.format('it is at its maximum (%d)', before.max)
        elseif player:getMeritCount() < before.next then
            why = string.format('the next upgrade costs %d merit point(s) and you have %d', before.next, player:getMeritCount())
        else
            why = 'its group is at its limit (switch Expanded merit caps on in RULES > Comforts for the later limits; Iron, Steel and Silver characters keep the era\'s)'
        end

        say(player, string.format('%s was not %s: %s.', pretty(name), down and 'lowered' or 'raised', why))
        return
    end

    say(player, string.format('%s %s %d time(s). %s', pretty(name), down and 'lowered' or 'raised', done, line(player, name, id)))
end

xi.module.registerCommand('merits', command)

return m
