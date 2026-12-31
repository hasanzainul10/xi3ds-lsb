-----------------------------------
-- A tell to a squadmate (2026-12-23; Discord Crimson: "/tell to a squad mate: they act like complete strangers").
-- Used by squad.lua (xi.squad.tell) and, through xi.v2.party.tellMate, by bots_chat.lua.
--
-- A New squadmate is a character, so your /tell reaches it as it reaches any bot player, and until now the bots' chat
-- answered it: a bot player's voice and memory, not the squadmate's. Now a tell from its own player goes to the squad's
-- chat helper (<kit>/squad-chat/squad_chat.py, the line "TALK <mate> <text>"): the squadmate answers as itself, with
-- its sheet and what it remembers of you, and the answer comes back as a tell from its character.
--
-- The bots' chat answers as before when the squad's chat cannot:
--   * it is another player's tell; squad chat is off for you (!squad chat off); "No squad or bot chatter" is on; you
--     are a visitor (co-op); another of your characters has the conversation; the squadmate is not out with you;
--   * the chat helper is not reading (World > AI chat > "Squad mates talk" is off: it does not run). T.reading;
--   * the helper did not read the tell, or read it and no answer came within T.ANSWER_S seconds: the bots' chat
--     answers then, late (T.sweep).
-- The answer is the helper's line "TOLD <mate> <text>". A helper from before 2026-12-23 answers "SAY <mate> <text>" as
-- for party chat: until a TOLD line has been seen, the next line that squadmate says counts as its answer.
-- Nothing is saved: the tells that wait for an answer are kept in memory only.
-----------------------------------
local T = {}

T.PROBE_S   = 30  -- the helper counts as reading when it has read a line this server sent at least this long ago
T.READ_S    = 8   -- that cannot be told yet (nothing was sent that long ago): it must have read the tell by then
T.ANSWER_S  = 45  -- an answer must have come by then, or the bots' chat answers
T.KEEP_S    = 120 -- a helper that answers with SAY: a line of the squadmate is its answer this long after the tell
T.HISTORY_S = 600 -- how long the ends of the lines sent are kept
T.LINE_MAX  = 120 -- characters of one tell (its packet holds 127)
T.ASKS      = 3   -- tells to one squadmate that wait for an answer at a time

local deps    = {}
local sent    = {}    -- { at, size }: where the helper's in.txt ended after a line this server sent, oldest first
local waiting = {}    -- [player id] = { [squad name] = { body = character id, asks = { { at, mark, sure, checked, again } }, answered = time } }
local exact   = false -- a TOLD line has been seen: this helper marks its answers, so a SAY line is never one

-- squad.lua hands over what only it has: live() (false in the stand-in tests), dir (the helper's folder), send(kind, ...)
-- (a line into in.txt: true when written), clean(text), enabled(player) (squad chat on for this player), names(player)
-- (the squad's names of the mates out with it, "A,B")
function T.setup(given)
    deps = type(given) == 'table' and given or {}
end

local function log(text)
    print('[squad] tell: ' .. text)
end

-- squad.lua chatSend: in.txt ends here after the line just written
function T.wrote(size)
    size = tonumber(size)
    if size == nil then
        return
    end

    local t = os.time()
    local last = sent[#sent]
    if last ~= nil and size < last.size then
        sent = {} -- (the file was emptied: what was known of it is over)
        last = nil
    end

    if last ~= nil and last.at == t then
        last.size = size
    else
        sent[#sent + 1] = { at = t, size = size }
    end

    while #sent > 1 and t - sent[1].at > T.HISTORY_S do
        table.remove(sent, 1)
    end
end

-- how far the chat helper has read in.txt (its state.json); -1 when it never ran
function T.offset()
    local handle = io.open(tostring(deps.dir or '') .. 'state.json', 'r')
    if handle == nil then
        return -1
    end

    local text = handle:read('*a') or ''
    handle:close()
    return tonumber(text:match('"in_offset"%s*:%s*(%d+)')) or -1
end

-- is the chat helper reading? -> true | false | nil (it cannot be told yet: this server sent nothing T.PROBE_S ago)
function T.reading()
    local t, probe = os.time(), nil
    for i = #sent, 1, -1 do
        if t - sent[i].at >= T.PROBE_S then
            probe = sent[i]
            break
        end
    end

    if probe == nil then
        return nil
    end

    return T.offset() >= probe.size
end

-- is this squadmate out with the player now, as the squad's chat names it?
function T.out(player, name)
    local ok, names = pcall(deps.names, player)
    if not ok or type(names) ~= 'string' then
        return false
    end

    for one in names:gmatch('[^,]+') do
        if one == name then
            return true
        end
    end

    return false
end

-- the character of this player's squadmate of that name, while it is called
function T.bodyOf(player, name)
    local recruits = rawget(xi, 'recruits')
    if type(recruits) ~= 'table' or type(recruits.of) ~= 'function' or type(recruits.mateNameOf) ~= 'function' then
        return nil
    end

    for _, id in ipairs(recruits.of(player:getID())) do
        if recruits.mateNameOf(id) == name then
            return id
        end
    end

    return nil
end

-- text in pieces a tell can hold, cut at a space when there is one
function T.pieces(text, max)
    local out, rest = {}, (tostring(text or ''):gsub('^%s+', ''):gsub('%s+$', ''))
    max = max or T.LINE_MAX
    while #rest > max do
        local cut = max
        for i = max + 1, math.floor(max / 2), -1 do
            if rest:sub(i, i) == ' ' then
                cut = i - 1
                break
            end
        end

        out[#out + 1] = rest:sub(1, cut)
        rest = rest:sub(cut + 1):gsub('^%s+', '')
    end

    if rest ~= '' then
        out[#out + 1] = rest
    end

    return out
end

-- the squadmate's character tells the player. -> true when the first piece went out
function T.tell(bodyId, to, text)
    if type(BotTell) ~= 'function' then
        return false
    end

    local went = false
    for _, piece in ipairs(T.pieces(text)) do
        local ok, done = pcall(BotTell, bodyId, to, piece)
        if not (ok and done) then
            return went
        end

        went = true
    end

    return went
end

-- bots_chat.lua (through xi.squad.tellMate): `from` sent this squadmate's character a tell.
-- again(): what the bots' chat does with the tell when no answer comes. -> true when the squad's chat took it
function T.take(from, body, text, again)
    if type(deps.live) ~= 'function' or not deps.live() or body == nil or type(from) ~= 'string' then
        return false
    end

    local player = GetPlayerByName(from)
    if player == nil then
        return false
    end

    local squad = xi.squad
    if squad.quiet() or squad.visitor(player) or not deps.enabled(player) then
        return false
    end

    -- its own player's tell, and only while it is out with that player
    local recruits = rawget(xi, 'recruits')
    if type(recruits) ~= 'table' or type(recruits.ownerOf) ~= 'function' or type(recruits.mateNameOf) ~= 'function' then
        return false
    end

    local bodyId = body:getID()
    if recruits.ownerOf(bodyId) ~= player:getID() then
        return false
    end

    local name = recruits.mateNameOf(bodyId)
    if type(name) ~= 'string' or name == '' or not T.out(player, name) then
        return false
    end

    local said = (deps.clean(text):gsub('^%s+', ''):gsub('%s+$', ''))
    if said == '' then
        return false
    end

    local reading = T.reading()
    if reading == false then
        return false -- (the helper does not run: the bots' chat, at once)
    end

    if not squad.chatOwnerOk(player) or not deps.send('TALK', name, said) then
        return false
    end

    local t = os.time()
    local last = sent[#sent]
    local mine = waiting[player:getID()] or {}
    waiting[player:getID()] = mine
    local w = mine[name]
    if w == nil or w.body ~= bodyId then
        w = { body = bodyId, asks = {} }
        mine[name] = w
    end

    w.asks[#w.asks + 1] = { at = t, mark = (last ~= nil and last.at == t) and last.size or nil, sure = reading == true, again = again }
    while #w.asks > T.ASKS do
        table.remove(w.asks, 1)
    end

    log(string.format('%s to %s: to the squad chat', from, name))
    return true
end

-- squad.lua chatRead: the helper wrote a line for this squadmate. told: it is marked as its answer to a tell (TOLD).
-- -> true when the line went to the player as a tell from the squadmate's character
function T.answer(player, name, text, told)
    if told then
        exact = true
    end

    local t = os.time()
    local mine = waiting[player:getID()]
    local w = mine ~= nil and mine[name] or nil
    local body = w ~= nil and w.body or nil
    local ours = false
    if told then
        ours = true
        if w ~= nil then
            if w.answered ~= t and #w.asks > 0 then
                table.remove(w.asks, 1) -- (the oldest tell is answered; the next pieces of one answer come in the same second)
            end

            w.answered = t
        end

        body = body or T.bodyOf(player, name)
    elseif w ~= nil and not exact then
        if w.answered == t then
            ours = true -- (the next piece of the answer)
        elseif #w.asks > 0 and t - w.asks[1].at <= T.KEEP_S then
            table.remove(w.asks, 1)
            w.answered = t
            ours = true
        end
    end

    if not ours or body == nil then
        return false
    end

    return T.tell(body, player:getName(), text)
end

-- squad.lua's chat poll, once a second: a tell that got no answer goes to the bots' chat after all
function T.sweep(player)
    local id = player:getID()
    local mine = waiting[id]
    if mine == nil then
        return
    end

    local t = os.time()
    for name, w in pairs(mine) do
        for i = #w.asks, 1, -1 do
            local ask = w.asks[i]
            local age, why = t - ask.at, nil
            if not ask.sure and not ask.checked and age >= T.READ_S then
                ask.checked = true
                if ask.mark ~= nil and T.offset() < ask.mark then
                    why = 'the chat helper has not read it'
                end
            end

            if why == nil and age >= T.ANSWER_S then
                why = 'no answer'
            end

            if why ~= nil then
                table.remove(w.asks, i)
                log(string.format('to %s, %s after %d s: the bots\' chat answers', name, why, age))
                if type(ask.again) == 'function' then
                    local ok, err = pcall(ask.again)
                    if not ok then
                        log(tostring(err))
                    end
                end
            end
        end

        if #w.asks == 0 and (w.answered == nil or t - w.answered > T.KEEP_S) then
            mine[name] = nil
        end
    end

    if next(mine) == nil then
        waiting[id] = nil
    end
end

-- for the tests
T._state = function()
    return sent, waiting, exact
end

T._reset = function()
    sent, waiting, exact = {}, {}, false
end

return T
