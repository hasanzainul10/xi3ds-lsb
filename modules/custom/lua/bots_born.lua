-----------------------------------
-- A bot player's name at birth (2026-12-16, Squadmates: New | Classic). A bot player of the world gives way when a
-- squad mate's new character wants its name (squad_recruits.lua R.giveWay): it is renamed. What it is made of comes from
-- its name (its personality, how readily it makes friends, its romantic nature and tastes, how many favourite jobs it
-- keeps, whether it agrees to change jobs), so the name it was born with is kept on the bot first, in three char vars,
-- and those readers hash that one. A bot that was never renamed has none of them and is read exactly as before.
--   readers: bots_dialogue.lua D.persona, bots_friends.lua nature, bots_live_jobtalk.lua (a job change asked for),
--   bots_live_favorites.lua fav.size, modules/wedding/lua/wedding_romance.lua (a bot's nature and tastes)
-----------------------------------
local B = {}

B.VARS    = { '[Bot]Born1', '[Bot]Born2', '[Bot]Born3' }
B.LETTERS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
B.BASE    = 53 -- 0 = no letter, 1-52 a letter; five letters a number (53^5 is below 2^31)

-- a name of 1-15 letters -> its three numbers, or nil
B.pack = function(name)
    name = tostring(name or '')
    if not name:match('^%a+$') or #name > 15 then
        return nil
    end

    local out = { 0, 0, 0 }
    for part = 1, 3 do
        local v = 0
        for i = 5, 1, -1 do
            local c = name:sub((part - 1) * 5 + i, (part - 1) * 5 + i)
            v = v * B.BASE + (c == '' and 0 or B.LETTERS:find(c, 1, true))
        end

        out[part] = v
    end

    return out
end

-- the three numbers -> the name ('' when there are none)
B.unpack = function(a, b, c)
    local letters = {}
    for _, v in ipairs({ tonumber(a) or 0, tonumber(b) or 0, tonumber(c) or 0 }) do
        for _ = 1, 5 do
            local n = v % B.BASE
            if n > 0 then
                letters[#letters + 1] = B.LETTERS:sub(n, n)
            end

            v = math.floor(v / B.BASE)
        end
    end

    return table.concat(letters)
end

-- the name its nature is read from: the one it was born with when it was renamed, else its name
B.of = function(bot)
    local ok, first = pcall(function()
        return bot:getCharVar(B.VARS[1])
    end)

    if not ok or (tonumber(first) or 0) == 0 then
        return bot:getName()
    end

    local born = B.unpack(first, bot:getCharVar(B.VARS[2]), bot:getCharVar(B.VARS[3]))
    return born ~= '' and born or bot:getName()
end

-- ... for a speaker known by its name only (a crowd's line): a bot player in the world is read, anyone else is its name
B.ofName = function(name)
    if type(GetPlayerByName) ~= 'function' then
        return name
    end

    -- (GetPlayerByName ignores case: only an entity whose name is exactly the text passed is read, else the text is
    -- hashed as passed, as before)
    local ok, entity = pcall(GetPlayerByName, name)
    if not ok or entity == nil or entity:getName() ~= name or type(BotIsBot) ~= 'function' or not BotIsBot(entity:getID()) then
        return name
    end

    return B.of(entity)
end

-- kept on the bot (by its id: it may be offline) before it is renamed. A bot renamed before keeps the first name it had.
-- -> true when its birth name is kept (now or from before), true when it was kept now; false when it cannot be
B.pin = function(id, name)
    if type(GetCharVar) ~= 'function' or type(SetCharVar) ~= 'function' then
        return false, false
    end

    if (tonumber(GetCharVar(id, B.VARS[1])) or 0) ~= 0 then
        return true, false
    end

    local packed = B.pack(name)
    if not packed then
        return false, false
    end

    for i, var in ipairs(B.VARS) do
        SetCharVar(id, var, packed[i])
    end

    return true, true
end

-- a rename that failed after its name was kept: the bot is as it was
B.unpin = function(id)
    for _, var in ipairs(B.VARS) do
        SetCharVar(id, var, 0)
    end
end

return B
