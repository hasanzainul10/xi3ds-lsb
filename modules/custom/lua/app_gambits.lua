-----------------------------------
-- Gambits in the XIFO app (2026-12-18): the game's part (XI: Forever Offline).
--
-- The app shows the Gambits add-on's own window as a page: the add-on's files run there unchanged. What the add-on
-- would type into the game's chat ("!gsq ..." and "!squad ruleset / reapply ...") comes here instead, and this file
-- hands each line to the SAME code a typed line reaches: gambits_squad.lua's G.handle and squad.lua's xi.squad.command,
-- for the character that is logged in. So every check, every refusal and every save is the server's own, exactly as in
-- game, and a Rule Set saved from the app is in squad_rulesets_data.lua the moment the game's own window would have it.
-- The answers ("GSQ|...") go into a file for the launcher instead of into the chat.
--
-- Two files, shared with the launcher (launcher_app_gambits.py), beside this file:
--   app_gambits_asks.txt      written by the LAUNCHER only, one line per ask, only ever appended:
--       <ask id> TAB <character name> TAB <line without the leading "!">
--     A private Hub relay appends a fourth field, the expected character ID.
--     Live roster reads and edits use "squadmates ..." (app_squad.lua).
--   app_gambits_answers.txt   written by this file only, appended:
--       <ask id> TAB <character name> TAB <one answer line>      (as many as the ask has)
--       <ask id> TAB <character name> TAB .                      (the ask is done)
--       <ask id> TAB <character name> TAB !offline               (the character is not in game: nothing was done)
--       <ask id> TAB <character name> TAB !refused <why>         (a line this file does not pass on)
--     and "0 TAB * TAB !who <time> <name> <name> ..." every few seconds: who is in game now.
--     When it grows past MAX_ANSWERS it is started again; the launcher sees it shrink and reads from its start.
-- Asks already in the file when the server starts are never carried out (a Save or an Apply from before a restart must
-- not run a second time); the page asks again what it still needs.
--
-- Wiring: one init.txt line after custom/lua/gambits_squad.lua, and gambits_squad.lua's two marked lines
-- (xi.gambitsEditor and the tap in G.reply). Lua only (no rebuild).
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('app_gambits')

xi = xi or {}
xi.appGambits = xi.appGambits or {}
local M = xi.appGambits

M.ASKS_PATH    = M.ASKS_PATH or 'modules/custom/lua/app_gambits_asks.txt'
M.ANSWERS_PATH = M.ANSWERS_PATH or 'modules/custom/lua/app_gambits_answers.txt'
M.MAX_PER_TICK = 80          -- asks carried out in one tick (a page that opens sends about ten)
M.MAX_LINE     = 160         -- an ask's line (G.handle refuses longer ones itself)
M.MAX_ANSWERS  = 768 * 1024  -- bytes of the answers file before it is started again
M.WHO_EVERY    = 5           -- seconds between two "who is in game" lines

-- the !squad words the Gambits window itself sends; everything else under !squad stays in game
M.SQUAD_WORDS  = { ruleset = true, reapply = true }

local online = {}        -- [char id] = name
local askAt = nil        -- bytes of the asks file already read (nil: not looked at yet)
local carry = ''         -- the part of a line that was not whole yet
local lastWho = 0
local current = nil      -- the ask being carried out: { id = char id, out = {} }

local function now()
    return (M.clock or os.time)() -- (M.clock: the tests' own clock)
end

local function isReal(player)
    if player == nil or type(player.getObjType) ~= 'function' then
        return false
    end

    local okT, kind = pcall(player.getObjType, player)
    if not okT or (xi.objType and kind ~= xi.objType.PC) then
        return false
    end

    -- a bot player is a character too, but nobody's phone is paired with it
    if type(BotIsBot) == 'function' and BotIsBot(player:getID()) then
        return false
    end

    if type(player.isBot) == 'function' then
        local okB, bot = pcall(player.isBot, player)
        if okB and bot then
            return false
        end
    end

    return true
end

local function fileSize(path)
    local f = io.open(path, 'rb')
    if not f then
        return nil
    end

    local size = f:seek('end')
    f:close()
    return size
end

local pending = {}  -- answer lines waiting to be written this tick
local function answer(id, char, text)
    pending[#pending + 1] = string.format('%s\t%s\t%s\n', tostring(id), tostring(char), (string.gsub(tostring(text), '[\r\n\t]', ' ')))
end

local function flush()
    if #pending == 0 then
        return
    end

    local size = fileSize(M.ANSWERS_PATH) or 0
    local f = io.open(M.ANSWERS_PATH, size > M.MAX_ANSWERS and 'wb' or 'ab')
    if f then
        f:write(table.concat(pending))
        f:close()
    end

    pending = {}
end

-- gambits_squad.lua's G.reply asks this before it writes a line into the chat: true = taken (the app asked for it)
M.tap = function(player, line)
    if current ~= nil and player ~= nil and player:getID() == current.id then
        current.out[#current.out + 1] = line
        return true
    end

    return false
end

rawset(xi, 'appGambitsTap', M.tap)

local function playerNamed(name)
    for charId, known in pairs(online) do
        if known == name then
            local p = type(GetPlayerByID) == 'function' and GetPlayerByID(charId) or nil
            if p ~= nil and p:getName() == name and isReal(p) then
                return p
            end

            online[charId] = nil
        end
    end

    return nil
end

-- one ask -> its answer lines (written by answer())
M.run = function(id, char, line, expected)
    line = (string.gsub(tostring(line or ''), '^!', ''))
    if #line > M.MAX_LINE or string.find(line, '[%c]') then
        return answer(id, char, '!refused the line is too long')
    end

    local words = {}
    for word in string.gmatch(line, '%S+') do
        words[#words + 1] = word
    end

    local verb = string.lower(words[1] or '')
    local okLine = verb == 'gsq' or verb == 'squadmates' or (verb == 'squad' and M.SQUAD_WORDS[words[2]] == true)
    if not okLine then
        return answer(id, char, '!refused unsupported app command')
    end

    local player = playerNamed(char)
    if player == nil or (expected and tostring(player:getID()) ~= expected) then
        return answer(id, char, '!offline')
    elseif type(player.isJailed) == 'function' and player:isJailed() then
        return answer(id, char, '!refused unavailable in jail')
    end

    if verb == 'squadmates' then
        local okRoster, rows = pcall(function()
            return require('modules/custom/lua/app_squad').run(player, words)
        end)

        if not okRoster then
            return answer(id, char, '!refused refresh your squad before trying again')
        end

        for _, row in ipairs(rows) do
            answer(id, char, row)
        end

        return answer(id, char, '.')
    elseif verb == 'squad' and not require('modules/custom/lua/app_squad').ruleCommandAllowed(player, words) then
        return answer(id, char, '!refused invalid or unavailable Rule Set')
    end

    current = { id = player:getID(), out = {} }
    local ok, err = pcall(function()
        if verb == 'gsq' then
            local editor = rawget(xi, 'gambitsEditor')
            if type(editor) ~= 'table' or type(editor.handle) ~= 'function' then
                error('the Rule Set editor is not loaded on this server')
            end

            editor.handle(player, (string.gsub(line, '^%S+%s*', '')))
        else
            if type(xi.squad) ~= 'table' or type(xi.squad.command) ~= 'function' then
                error('the squad is not loaded on this server')
            end

            table.remove(words, 1)
            xi.squad.command(player, unpack(words))
        end
    end)

    local outLines = current.out
    current = nil
    for _, text in ipairs(outLines) do
        answer(id, char, text)
    end

    if not ok then
        print('[app_gambits] ' .. tostring(err))
        -- the add-on reads this as the request's own error (the request id is the line's third word)
        answer(id, char, string.format('GSQ|%s|err|server|the server could not do that (see its log)', tostring(words[3] or words[2] or '-')))
    end

    answer(id, char, '.')
end

-- the asks that came since the last look (whole lines only)
local function newAsks()
    local size = fileSize(M.ASKS_PATH)
    if size == nil then
        askAt, carry = 0, ''
        return {}
    end

    if askAt == nil then
        askAt, carry = size, '' -- (what waited from before this start is never carried out)
        return {}
    end

    if size < askAt then
        askAt, carry = 0, '' -- (the launcher started the file again)
    end

    if size == askAt then
        return {}
    end

    local f = io.open(M.ASKS_PATH, 'rb')
    if not f then
        return {}
    end

    f:seek('set', askAt)
    local text = f:read('*a') or ''
    f:close()
    askAt = askAt + #text
    text = carry .. text
    local asks = {}
    local stop = 0
    for line, at in string.gmatch(text, '([^\n]*)\n()') do
        stop = at - 1
        local id, char, what, expected = string.match(line, '^(%d+)\t([^\t]+)\t([^\t]+)\t(%d+)\r?$')
        if not id then
            id, char, what = string.match(line, '^(%d+)\t([^\t]+)\t([^\t]+)\r?$')
        end

        if id then
            asks[#asks + 1] = { id = id, char = char, line = what, expected = expected }
        end
    end

    carry = string.sub(text, stop + 1)
    return asks
end

local waiting = {}
M.tick = function()
    for _, ask in ipairs(newAsks()) do
        waiting[#waiting + 1] = ask
    end

    local done = 0
    while #waiting > 0 and done < M.MAX_PER_TICK do
        local ask = table.remove(waiting, 1)
        local ok, err = pcall(M.run, ask.id, ask.char, ask.line, ask.expected)
        if not ok then
            print('[app_gambits] ' .. tostring(err))
            answer(ask.id, ask.char, '.')
        end

        done = done + 1
    end

    local t = now()
    if t - lastWho >= M.WHO_EVERY then
        lastWho = t
        local names = {}
        for charId, name in pairs(online) do
            local p = type(GetPlayerByID) == 'function' and GetPlayerByID(charId) or nil
            if p ~= nil and p:getName() == name and isReal(p) then
                names[#names + 1] = name
            else
                online[charId] = nil
            end
        end

        table.sort(names)
        answer(0, '*', '!who ' .. t .. (#names > 0 and (' ' .. table.concat(names, ' ')) or ''))
    end

    flush()
end

M.online = online
M.reset = function() -- (tests)
    askAt, carry, lastWho, current, pending, waiting = nil, '', 0, nil, {}, {}
    for k in pairs(online) do
        online[k] = nil
    end
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if isReal(player) then
        local okN, name = pcall(player.getName, player)
        if okN and type(name) == 'string' and name ~= '' then
            online[player:getID()] = name
        end
    end

    return result
end)

m:addOverride('xi.server.onTimeServerTick', function()
    super()
    local ok, err = pcall(M.tick)
    if not ok then
        print('[app_gambits] ' .. tostring(err))
    end
end)

return m
