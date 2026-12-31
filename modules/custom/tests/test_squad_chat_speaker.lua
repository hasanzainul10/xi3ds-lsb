-- (2026-12-19, Discord Xen Light: "Unsummoned squadmate chats upon summoning a different one") squad.lua's chatRead plays
-- the squad chat helper's lines (out.txt) only for mates that are out now. The helper keeps the last party it was told of
-- for up to 90 s and nobody reads the file while no mate is out, so a line it wrote for a mate that had gone waited there
-- and was said under that mate's name at the next call. chatRead and chatClean are cut out of squad.lua and run on a
-- scratch out.txt, with the party (chatActiveNames) as a stand-in.
--   luajit test_squad_chat_speaker.lua <server root>
local root = assert(arg[1], 'usage: test_squad_chat_speaker.lua <server root>')
local passed = 0
local failed = 0

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()

    return (text:gsub('\r\n', '\n'))
end

-- the text from the first match of `from` to the end of the first match of `to` after it
local function cut(text, from, to, name)
    local a = assert(text:find(from), name .. ': start not found')
    local _, b = text:find(to, a)
    assert(b, name .. ': end not found')

    return text:sub(a, b)
end

local squadSrc = readAll(root .. '/modules/custom/lua/squad.lua')
local code = cut(squadSrc, 'local function chatClean%(text%)', '\nend\n', 'chatClean') ..
    cut(squadSrc, 'local function chatRead%(player%)', '\n    chatOutCount = #lines\nend\n', 'chatRead') ..
    '\nreturn chatRead\n'

local outFile = string.format('%s/test_squad_chat_speaker_out.txt', os.getenv('TEMP') or os.getenv('TMPDIR') or '/tmp')
local said, logged = {}, {}
local party = ''
local env = setmetatable({
    CHAT_ACTIVE = true,
    CHAT_OUT = outFile,
    chatOutCount = 0,
    chatFightState = {},
    squadPartyEcho = function() end,
    chatActiveNames = function()
        if party == nil then
            error('no party')
        end

        return party
    end,
    print = function(text)
        logged[#logged + 1] = text
    end,
    xi = { squad = { quiet = function() return false end } },
}, { __index = _G })

local chunk = assert((loadstring or load)(code, '=chatRead'))
setfenv(chunk, env)
local chatRead = chunk()

local player = {
    printToPlayer = function(_, text, channel, name)
        said[#said + 1] = { text = text, channel = channel, name = name }
    end,
}

local function write(lines, append)
    local f = assert(io.open(outFile, append and 'ab' or 'wb'))
    for _, line in ipairs(lines) do
        f:write(line, '\n')
    end

    f:close()
end

local function run(names)
    said, logged = {}, {}
    party = names
    chatRead(player)
end

local function names()
    local out = {}
    for _, s in ipairs(said) do
        out[#out + 1] = tostring(s.name)
    end

    return table.concat(out, ',')
end

-- 1. the report: Euphemia's line waited while nobody was out; Heiroze is called and the file is read again
write({ 'SAY\tEuphemia\tReady when you are.', 'SAY\tHeiroze\tHere I am.', 'NOTE\t\tNoted for the squad: x' })
run('Heiroze')
check(names() == 'Heiroze,nil', 'only the mate that is out speaks; a note still shows (' .. names() .. ')')
check(said[1] and said[1].channel == 4 and said[1].text == 'Here I am.', 'the line of the mate that is out goes to party chat')
check(#logged == 2 and logged[1]:find('Euphemia', 1, true) and logged[1]:find('dropped', 1, true),
    'the dropped line is noted in the log')
check(env.chatOutCount == 3, 'every line was read')

-- 2. nothing new: nothing is said again
run('Heiroze')
check(#said == 0, 'lines already read are not said again')

-- 3. the newest-few limit counts only lines that may be said: four stale lines do not push out the mate's own line
write({ 'SAY\tHeiroze\tFirst.', 'SAY\tEuphemia\ta', 'SAY\tEuphemia\tb', 'SAY\tEuphemia\tc', 'SAY\tEuphemia\td' }, true)
run('Heiroze')
check(names() == 'Heiroze' and said[1].text == 'First.', 'stale lines of another mate do not crowd out a line of one that is out')

-- 4. still the newest three only, for mates that are out (2026-11-28, Jaymz)
write({ 'SAY\tHeiroze\t1', 'SAY\tKasumi\t2', 'SAY\tHeiroze\t3', 'SAY\tKasumi\t4' }, true)
run('Heiroze,Kasumi')
check(#said == 3 and said[1].text == '2' and said[3].text == '4', 'a pile of lines: only the newest three are said')

-- 5. a V2 squadmate out as a character is named in the party list as the squad knows it (R.matesOut), as in CTX
write({ 'SAY\tEuphemia\tBack again.' }, true)
run('Heiroze,Euphemia')
check(names() == 'Euphemia', 'a mate in the party list speaks')

-- 6. nobody out: every SAY line is dropped
write({ 'SAY\tHeiroze\tAnyone?' }, true)
run('')
check(#said == 0 and #logged == 1, 'no mate out: no line is said')

-- 7. the party cannot be read: as before the fix (every line is said)
write({ 'SAY\tEuphemia\tStill here.' }, true)
run(nil)
check(names() == 'Euphemia', 'the party list failing leaves the lines as they were')

-- 8. the helper restarted (the file was cleared): read from the start
write({ 'SAY\tHeiroze\tFresh start.' })
run('Heiroze')
check(names() == 'Heiroze' and said[1].text == 'Fresh start.', 'a cleared file is read from its first line')

os.remove(outFile)
io.write(string.format('test_squad_chat_speaker: %d passed, %d failed\n', passed, failed))
if failed > 0 then
    os.exit(1)
end
