-- (2026-12-11) the log lines that say what
-- a bot does and why: its next activity, a solo hunt's start (or why none), HELM gathering's start, stop and reasons.
-- And none of them may hold a percent sign: the server's logger drops such a line ("Encountered logging exception").
--   luajit test_bots_logs.lua <server root>
local root = assert(arg[1], 'usage: test_bots_logs.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, detail ~= nil and ('  -- ' .. tostring(detail)) or '', '\n')
    end
end

local function readAll(name)
    local f = assert(io.open(root .. '/modules/custom/lua/' .. name, 'rb'))
    local text = f:read('*a')
    f:close()
    return (text:gsub('\r\n', '\n'))
end

local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua') -- bots_hunt.lua and its parts
local bots, hunt, craft = readAll('bots.lua'), HT.text(root), readAll('bots_craft.lua')
for name, text in pairs({ ['bots.lua'] = bots, ['bots_craft.lua'] = craft }) do
    check((loadstring or load)(text, '=' .. name) ~= nil, name .. ' compiles')
end

check(HT.compiles(root), 'bots_hunt.lua compiles')

check(bots:find('chooses what to do next: %s', 1, true) ~= nil, 'bots.lua: every next activity, with its personality')
check(bots:find('seeks a party and does not hunt alone meanwhile', 1, true) ~= nil, 'bots.lua: no solo hunt from Lv15, said')
check(hunt:find('goes hunting alone in %s for %d min', 1, true) ~= nil, 'bots_hunt.lua: a solo hunt starts')
check(hunt:find('would hunt alone in %s, but finds no camp', 1, true) ~= nil, 'bots_hunt.lua: ... or why not')
check(craft:find("note(string.format('%s goes %s in %s (%d points free there, %d safe for its Lv%d%s, %d tools)'", 1, true) ~= nil, 'HELM: a trip starts')
check(craft:find("finds no place it would live through", 1, true) ~= nil, 'HELM: no safe point anywhere, said why')
check(craft:find("'%s stops %s after %d min: %s | %d tries, %d items more in its bag'", 1, true) ~= nil, 'HELM: a trip ends, why, what it got')
check(craft:find("endGather(bot, st, 'it was killed' .. (killer", 1, true) ~= nil, 'HELM stop reason: it was killed, by what')
check(craft:find('gathering closed for an hour to gatherers up to Lv%d', 1, true) ~= nil, 'HELM: a death closes the zone, said')
check(craft:find("'%s rests at its %s point (HP %d%%, MP %d%%)'", 1, true) ~= nil, 'HELM: a gatherer rests, said')
for _, why in ipairs({ 'its time is up', 'out of tools', 'its bag is full' }) do
    check(craft:find("endGather(bot, st, '" .. why .. "')", 1, true) ~= nil, 'HELM stop reason: ' .. why)
end
check(craft:find("why and ('no safe point left (' .. why .. ')') or 'no free point left'", 1, true) ~= nil, 'HELM stop reason: no safe or no free point left')
check(select(2, craft:gsub('would go %%s', '')) >= 3, 'HELM: why a trip does not start (no area, gil or bag, no free point)')

-- no percent sign in the new printed lines (a "%%" in the format prints one)
for name, text in pairs({ ['bots.lua'] = bots, ['bots_hunt.lua'] = hunt, ['bots_craft.lua'] = craft }) do
    for fmt in text:gmatch("print%(string%.format%('([^']*)'") do
        if fmt:find('%%%%') then
            check(false, name .. ': a printed line with a percent sign', fmt)
        end
    end
end
check(true, 'percent signs looked at')

print(string.format('%d passed, %d failed', passed, failed))
if failed > 0 then
    os.exit(1)
end
