-----------------------------------
-- Public StinkShell for console players. Only explicit chat commands
-- reach the local worker. No party, tell or linkshell interception.
-----------------------------------
local chat = {}
local root = 'ps2chat'
local active = {}
local nextCheck = 0
local serial = 0
local marker = 'COOP_PS2_CHAT_ID'

local function say(player, text)
    player:printToPlayer(string.format('[StinkShell] %s', text), xi.msg.channel.SYSTEM_3)
end

local function read(path, limit)
    local file = io.open(path, 'rb')
    if not file then
        return nil
    end

    local data = file:read(limit + 1)
    file:close()
    if data and #data <= limit then
        return data
    end

    return ''
end

local function online(now)
    local stamp = tonumber(read(string.format('%s/ready.txt', root), 24))
    return stamp and now - stamp <= 15 and stamp <= now + 5
end

local function send(session, verb, text)
    session.sequence = session.sequence + 1
    local path = string.format('%s/req-%s-%d', root, session.address, session.sequence)
    local temp = string.format('%s.tmp', path)
    local file = io.open(temp, 'wb')
    if not file then
        return false
    end

    local wrote = file:write(string.format('%d|%s|%s|%d|%s\n', GetSystemTime(), verb, session.name, session.generation, text or ''))
    local closed = file:close()
    if wrote and closed and os.rename(temp, string.format('%s.txt', path)) then
        return true
    end

    os.remove(temp)
    return false
end

local function close(id, notify)
    local session = active[id]
    active[id] = nil
    if session then
        if notify then
            send(session, 'leave')
        end

        os.remove(session.reply)
    end
end

function chat.status(player)
    local session = active[player:getID()]
    if session then
        return session.screen and 'joined' or 'joining'
    end

    return online(GetSystemTime()) and 'available' or 'offline'
end

function chat.leave(player)
    close(player:getID(), true)
    say(player, 'Public chat is off. Your name may stay on the online list for about 70 seconds.')
end

function chat.join(player)
    local id = player:getID()
    local now = GetSystemTime()
    if active[id] then
        say(player, 'Already joined or connecting. Use !sl leave to disconnect.')
        return
    elseif not online(now) then
        say(player, 'The public chat bridge is offline. Squad controls still work.')
        return
    end

    -- A unique file address for each join. A delayed answer from a previous
    -- connection can never enter the current conversation.
    serial = (serial + 1) % 100000
    local address = string.format('%d-%010d%05d%05d', id, now, serial, math.random(0, 99999))
    local session =
    {
        address = address,
        reply = string.format('%s/resp-%s.txt', root, address),
        name = player:getName(),
        sequence = 0,
        joinedAt = now,
        keepAt = now + 15,
        nextSay = 0,
        nextWho = 0,
    }

    if
        not session.name:match('^[A-Za-z]+$') or
        #session.name < 2 or
        #session.name > 15
    then
        say(player, 'This character name is not supported by the public room.')
        return
    end

    -- Guest slots and deleted character IDs can be reused. Persist a
    -- non-secret marker for this character. Relay keys stay on the host.
    session.generation = player:getCharVar(marker)
    if session.generation < 1 or session.generation > 999999999 then
        session.generation = math.random(1, 999999999)
        player:setCharVar(marker, session.generation)
    end

    if not send(session, 'join') then
        say(player, 'Cannot contact the public chat bridge. Try again later.')
    else
        active[id] = session
        say(player, 'Joining public chat. Wait for your screen name before sending.')
    end
end

function chat.submit(player, text)
    local id = player:getID()
    local session = active[id]
    local now = GetSystemTime()
    if not session or not session.screen then
        say(player, 'You are not connected yet. Use !ps2 chat to check or join.')
        return
    elseif not online(now) then
        close(id, false)
        say(player, 'Bridge offline. Nothing sent. Rejoin when it is available.')
        return
    end

    local verb = 'who'
    if text then
        text = text:match('^ *(.-) *$')
        if
            #text < 1 or
            #text > 100 or
            text:find('[^ -~]') or
            text:find('|', 1, true) or
            text:find('^[!/#]')
        then
            say(player, 'Use 1-100 plain ASCII characters. No pipe, line breaks or leading ! / #.')
            return
        elseif now < session.nextSay then
            say(player, 'Please wait two seconds between messages. Nothing sent.')
            return
        end

        session.nextSay = now + 2
        verb = 'say'
    elseif now < session.nextWho then
        say(player, 'Wait a few seconds before asking for the member list again.')
        return
    else
        session.nextWho = now + 5
    end

    if not send(session, verb, text) then
        say(player, 'Could not send. Check the bridge and try again.')
    end
end

local function receive(player, session, now)
    local data = read(session.reply, 640)
    if data and os.remove(session.reply) then
        local count = 0
        for line in data:gmatch('[^\r\n]+') do
            count = count + 1
            if count > 4 then
                break
            end

            local kind, text = line:match('^(%a+)|([ -~]+)$')
            if text and #text <= 120 and not text:find('|', 1, true) then
                if kind == 'closed' then
                    close(player:getID(), false)
                    say(player, text)
                    return
                elseif kind == 'ready' and not session.screen then
                    session.screen = text:sub(1, 24)
                    say(player, string.format('Public as %s. Send with !sl message. Leave with !sl leave.', session.screen))
                elseif kind == 'note' or (kind == 'line' and session.screen) then
                    say(player, text)
                end
            end
        end
    end

    if not session.screen and now - session.joinedAt >= 45 then
        close(player:getID(), true)
        say(player, 'Connection timed out. Use !ps2 chat to retry.')
    elseif now >= session.keepAt then
        session.keepAt = now + 15
        if not send(session, 'keep') then
            close(player:getID(), false)
            say(player, 'Lost the bridge. Public chat is off.')
        end
    end
end

function chat.tick()
    if not next(active) then
        return
    end

    local now = GetSystemTime()
    if now < nextCheck then
        return
    end

    nextCheck = now + 1
    local connected = online(now)
    for id, session in pairs(active) do
        local player = GetPlayerByID(id)
        if not player then
            -- Allow a short zone transition without delivering any lines.
            session.missing = session.missing or now
            if now - session.missing >= 20 then
                close(id, true)
            end
        elseif player:getName() ~= session.name or player:isJailed() then
            close(id, true)
        elseif not connected then
            close(id, false)
            say(player, 'Bridge offline. Public chat is off.')
        else
            session.missing = nil
            receive(player, session, now)
        end
    end
end

function chat.login(player)
    -- Returning to a saved character always requires fresh consent.
    close(player:getID(), true)
end

return chat
