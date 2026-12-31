-- (2026-12-14, Hurami) squad.lua is close to Lua's limit of 200 local variables in one function: its main chunk declares
-- almost that many top-level locals, and one more past the limit stops the server from starting ("too many local
-- variables"). This test fails while squad.lua's main chunk uses 198 or more, so a change that adds top-level locals is seen
-- before it reaches a server.
-- The count is the compiler's own: the file is compiled again with k extra locals in front of it, and the largest k that
-- still compiles is the room left (LuaJIT and Lua 5.1-5.4 all stop at 200 active locals in a function). Nested blocks of
-- the main chunk count while they are open, exactly as when the server loads the file.
--   luajit test_squad_local_limit.lua <server root>
local SERVER = assert(arg[1], 'usage: test_squad_local_limit.lua <server root>')
local limit = 200    -- the compiler's limit
local squadMax = 197  -- the most squad.lua may use (198 or more fails)
local compile = rawget(_G, 'loadstring') or load
local passed, failed = 0, 0

local function check(cond, label)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.write(string.format('FAIL: %s\n', label))
    end
end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()
    return text
end

-- the most locals the main chunk of this source has open at one time, by the compiler (nil and why when it does not compile)
local function localsUsed(source, name)
    local ok, err = compile(source, name)
    if not ok then
        return nil, tostring(err)
    end

    local lo, hi = 0, limit -- lo extra locals compile; find the largest
    while lo < hi do
        local k = math.floor((lo + hi + 1) / 2)
        local pad = {}
        for i = 1, k do
            pad[i] = string.format('local pad_%d', i)
        end

        if compile(string.format('%s\n%s', table.concat(pad, '\n'), source), name) then
            lo = k
        else
            hi = k - 1
        end
    end

    return limit - lo
end

-- the plain count: column-0 "local" statements, each name of "local a, b" counted (a "local function" is one)
local function plainCount(source)
    local count = 0
    for line in string.gmatch(source, '[^\n]*') do
        if string.match(line, '^local function ') then
            count = count + 1
        elseif string.match(line, '^local ') then
            local names = string.match(line, '^local%s+([%w_%s,<>]-)%s*=') or string.match(line, '^local%s+([%w_%s,<>]+)')
            local _, commas = string.gsub(names or '', ',', '')
            count = count + commas + 1
        end
    end

    return count
end

local squadPath = string.format('%s/modules/custom/lua/squad.lua', SERVER)
local used, why = localsUsed(readAll(squadPath), '=squad.lua')
check(used ~= nil, string.format('squad.lua compiles (%s)', tostring(why)))
if used ~= nil then
    check(used <= squadMax, string.format('squad.lua main chunk: %d of %d locals (at most %d; it must keep room for upstream)', used, limit, squadMax))
end

-- the other big shared files the alliance work touches: reported, and each must still compile with room left
for _, file in ipairs({ 'squad.lua', 'bots.lua', 'squad_rulesets.lua', 'gambits_member.lua', 'gambits_squad.lua' }) do
    local source = readAll(string.format('%s/modules/custom/lua/%s', SERVER, file))
    local n = localsUsed(source, string.format('=%s', file))
    check(n ~= nil and n < limit, string.format('%s compiles below the limit', file))
    io.write(string.format('%-20s main chunk: %s locals by the compiler, %d column-0 local names\n', file, tostring(n), plainCount(source)))
end

io.write(string.format('test_squad_local_limit: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
