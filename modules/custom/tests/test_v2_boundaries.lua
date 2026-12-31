-- (Squadmates V2, step 2, 2026-12-11) V2 keeps to its side of the line (design sections 4.1-4.5):
--   1. V2 code (modules/custom/v2/*.lua and the bot code: bots.lua, bots_*.lua, bot_*.lua) never names xi.squad: it
--      reaches the shared party services only through xi.v2.party, and only the names on its list (xi.v2.SHARED);
--   2. every name on that list is a real xi.squad service, defined OUTSIDE V1's closed blocks;
--   3. V2 code uses nothing that is defined inside a closed V1 block of squad.lua (between "-- V1 BEGIN" / "-- V1 END");
--   4. V2 code does not ask whether a member is a squad mate (design 4.5.1), apart from the cases listed in ASKS_OK,
--      each with its reason (none of them changes how a bot behaves);
--   5. xi.v2.party itself: looks a name up when it is used, gives nil for a missing squad or a name not on the list
--      (one log line), and cannot be written to;
--   6. modules/custom/v1_closed.txt names files that exist, and squad.lua / squad.cpp have whole V1 marks.
-- Comments are left out before anything is looked for. Reads files only.
--   luajit test_v2_boundaries.lua <server root>
local SERVER = assert(arg[1], 'usage: test_v2_boundaries.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local function read(rel)
    local f = io.open(SERVER .. '/' .. rel, 'rb')
    if not f then return nil end
    local s = f:read('*a')
    f:close()
    return s
end

-- the code of a Lua file without its comments (long comments, then line comments; a "--" inside a string is rare in
-- these files and would only hide the rest of that one line)
local function code(src)
    src = src:gsub('%-%-%[(=*)%[.-%]%1%]', '')
    local out = {}
    for line in (src .. '\n'):gmatch('(.-)\r?\n') do
        out[#out + 1] = (line:gsub('%-%-.*$', ''))
    end
    return out
end

local function has(line, word) -- the whole identifier (or dotted name) "word" in line
    local from = 1
    while true do
        local a, b = line:find(word, from, true)
        if not a then return false end
        local before, after = line:sub(a - 1, a - 1), line:sub(b + 1, b + 1)
        if not before:match('[%w_%.]') and not after:match('[%w_]') then return true end
        from = b + 1
    end
end

-- the V2 files
local function list(dir, pattern)
    local out = {}
    local p = io.popen((package.config:sub(1, 1) == '\\' and 'dir /b "' .. (SERVER .. '/' .. dir):gsub('/', '\\') .. '" 2>nul')
        or ('ls -1 "' .. SERVER .. '/' .. dir .. '" 2>/dev/null'))
    for name in p:lines() do
        if name:match(pattern) then out[#out + 1] = dir .. '/' .. name end
    end
    p:close()
    table.sort(out)
    return out
end

local v2files = list('modules/custom/v2', '%.lua$')
for _, f in ipairs(list('modules/custom/lua', '^bots?_?.*%.lua$')) do
    if f:match('/bots%.lua$') or f:match('/bots_[%w_]+%.lua$') or f:match('/bot_[%w_]+%.lua$') then
        v2files[#v2files + 1] = f
    end
end
check(#v2files >= 10, 'the V2 files are found (' .. #v2files .. ')')
local hasParty = false
for _, f in ipairs(v2files) do hasParty = hasParty or f == 'modules/custom/v2/party.lua' end
check(hasParty, 'modules/custom/v2/party.lua is there')

-- ---------------------------------------------------------------- 5. xi.v2.party
local printed = {}
local realPrint = print
print = function(s) printed[#printed + 1] = tostring(s) end
xi = {}
local chunk = assert(loadstring and loadstring(read('modules/custom/v2/party.lua')) or load(read('modules/custom/v2/party.lua')))
chunk()
print = realPrint
local P, SHARED = xi.v2.party, xi.v2.SHARED
check(type(SHARED) == 'table' and SHARED.campInfo and SHARED.spawnRules and SHARED.lineTaken, 'xi.v2.SHARED lists the party services')
check(P.campInfo == nil, 'no squad module: a shared name is nil')
xi.squad = { campInfo = function() return 'camp' end, avatarHas = function() return true end }
check(P.campInfo ~= nil and P.campInfo() == 'camp', 'a shared name is looked up in xi.squad when it is used')
print = function(s) printed[#printed + 1] = tostring(s) end
local notListed = P.avatarHas
local again = P.avatarHas
print = realPrint
check(notListed == nil and again == nil, 'a name that is not on the list is nil, even when xi.squad has it')
check(#printed == 1 and printed[1]:find('avatarHas', 1, true) ~= nil, 'a name that is not on the list is told once in the log')
check(not pcall(function() P.campInfo = 1 end), 'xi.v2.party cannot be written to')
xi.squad = nil
check(P.campInfo == nil, 'the squad module gone again: nil, no error')

-- ---------------------------------------------------------------- 2. the list is real and outside V1
local squadSrc = assert(read('modules/custom/lua/squad.lua'), 'squad.lua')
local requestsSrc = assert(read('modules/custom/lua/squad_requests.lua'), 'squad_requests.lua')
local townSrc = assert(read('modules/custom/lua/squad_town.lua'), 'squad_town.lua') -- (2026-12-12: no V1 part in it)
local squadLines = {}
for line in (squadSrc .. '\n'):gmatch('(.-)\r?\n') do squadLines[#squadLines + 1] = line end

local inV1, closedNames, blocks = {}, {}, 0
do
    local open = nil
    for i, line in ipairs(squadLines) do
        if line:match('^%-%- V1 BEGIN') then
            check(open == nil, 'squad.lua line ' .. i .. ': a V1 BEGIN inside a block')
            open = i
            blocks = blocks + 1
        elseif line:match('^%-%- V1 END') then
            check(open ~= nil, 'squad.lua line ' .. i .. ': a V1 END without BEGIN')
            open = nil
        elseif open then
            inV1[i] = true
            -- what a closed block defines for others: globals (function name / name = ...), never its locals
            local name = line:match('^function ([%w_%.]+)%s*%(') or line:match('^([%a_][%w_%.]*)%s*=[^=]')
            if name and not line:match('^local ') then
                closedNames[name] = i
            end
        end
    end
    check(open == nil, 'squad.lua: every V1 BEGIN has its V1 END')
end
check(blocks >= 10, 'squad.lua has its V1 blocks (' .. blocks .. ')')

for name in pairs(SHARED) do
    local where = nil
    for i, line in ipairs(squadLines) do
        if line:match('^%s*xi%.squad%.' .. name .. '%s*=[^=]') then where = i end
    end
    local inRequests = requestsSrc:find('\nxi%.squad%.' .. name .. '%s*=') ~= nil or
        townSrc:find('\nxi%.squad%.' .. name .. '%s*=') ~= nil
    check(where ~= nil or inRequests, 'the shared service xi.squad.' .. name .. ' is defined in squad.lua, squad_requests.lua or squad_town.lua')
    check(where == nil or not inV1[where], 'the shared service xi.squad.' .. name .. ' is not inside a closed V1 block')
end
-- what a shared service is built from must be outside V1 too (xi.squad.spawnRules = squadSpawn, a local)
for i, line in ipairs(squadLines) do
    local name, value = line:match('^xi%.squad%.([%w_]+)%s*=%s*([%a_][%w_]*)%s*$')
    if name and SHARED[name] then
        local def = nil
        for j, l in ipairs(squadLines) do
            if l:match('^local function ' .. value .. '%s*%(') or l:match('^local ' .. value .. '%s*=') or l:match('^' .. value .. '%s*=') then def = j end
        end
        check(def ~= nil and not inV1[def], 'xi.squad.' .. name .. ' (= ' .. value .. ') is built outside the closed V1 blocks')
    end
end

-- ---------------------------------------------------------------- 1, 3, 4: the V2 code itself
-- (4) the cases where V2 code may tell a squad mate apart today, and why each is no squad-mate rule
local ASKS_OK = {
    ['modules/custom/lua/bots.lua|xi.objType.TRUST'] = 'a spell request names a party member: a Trust goes by its own name (getPacketName)',
    -- (step 3) found when the recruit record's questions were added: chat is two systems until step 6 (design 8, one
    -- chat); a squad mate's body answers party chat through the squad's chat, not the bots'
    ['modules/custom/lua/bots_chat.lua|mateOf'] = 'chat: two systems until step 6 (design 8); its body speaks as the squad mate',
}
local ASKS = { "'SQUAD_ID'", '"SQUAD_ID"', 'isSquadMate', 'IsSquadMate', 'xi.objType.TRUST', 'SquadMateUid', 'GetSquadBodies',
    -- (step 3) the recruit record's questions: asked in ONE place, modules/custom/v2/member.lua (THE_DOOR), which turns
    -- them into control and perks (design 3.2, 3.3)
    'mateOf', 'isRecruit', 'ownerOf' }
local THE_DOOR = 'modules/custom/v2/member.lua'

local usedParty = {}
for _, rel in ipairs(v2files) do
    local src = read(rel)
    check(src ~= nil, rel .. ' is read')
    if src then
        for n, line in ipairs(code(src)) do
            if has(line, 'xi.squad') or line:find('xi%.squad[%.%[%s%)~=]') or line:find('xi%.squad$') then
                check(false, rel .. ':' .. n .. ' names xi.squad (V2 uses xi.v2.party): ' .. line)
            end
            for name in line:gmatch('xi%.v2%.party%.([%w_]+)') do usedParty[name] = rel .. ':' .. n end
            for name, at in pairs(closedNames) do
                if has(line, name) then
                    check(false, rel .. ':' .. n .. ' uses ' .. name .. ', defined in a closed V1 block (squad.lua line ' .. at .. ')')
                end
            end
            for _, ask in ipairs(ASKS) do
                if line:find(ask, 1, true) and not ASKS_OK[rel .. '|' .. ask] and rel ~= THE_DOOR then
                    check(false, rel .. ':' .. n .. ' asks whether a member is a squad mate (' .. ask .. '): ' .. line)
                end
            end
        end
    end
end
for name, at in pairs(usedParty) do
    check(SHARED[name], at .. ' uses xi.v2.party.' .. name .. ', which is not a shared party service')
end
check(usedParty.campInfo and usedParty.lineTaken and usedParty.profileFor, 'the bot code does use xi.v2.party (campInfo, lineTaken, profileFor)')
local okCount = 0
for _ in pairs(ASKS_OK) do okCount = okCount + 1 end
check(okCount <= 2, 'the allowed squad-mate questions are still only the two known cases (a Trust\'s name; chat until step 6)')

-- ---------------------------------------------------------------- 6. the closed list
local listText = read('modules/custom/v1_closed.txt')
check(listText ~= nil, 'modules/custom/v1_closed.txt is there')
local wholeFiles, markedFiles = 0, 0
for line in (listText or ''):gmatch('[^\r\n]+') do
    local kind, path = line:gsub('#.*$', ''):match('^%s*(%a+)%s+(%S+)')
    if kind then
        check(kind == 'file' or kind == 'marked', 'v1_closed.txt: a known kind (' .. kind .. ')')
        check(read(path) ~= nil, 'v1_closed.txt: ' .. path .. ' exists')
        if kind == 'file' then wholeFiles = wholeFiles + 1 else markedFiles = markedFiles + 1 end
        if kind == 'marked' then
            local src = read(path) or ''
            local b = select(2, src:gsub('\n%s*[%-/][%-/] V1 BEGIN', ''))
            local e = select(2, src:gsub('\n%s*[%-/][%-/] V1 END', ''))
            check(b > 0 and b == e, path .. ': V1 BEGIN and END come in pairs (' .. b .. '/' .. e .. ')')
        end
    end
end
check(wholeFiles == 6 and markedFiles == 2, 'v1_closed.txt: the six Trust files and the two marked squad files')

print(string.format('test_v2_boundaries: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
