-- (2026-12-11) bots_hunt.lua: a bot alone takes easy prey to decent challenge at most (H.soloFit), and from Lv15 a bot
-- seeking a party does not hunt alone meanwhile (H.soloBlocked, bots.lua)
--   luajit test_bots_solo.lua <server root>
local root = assert(arg[1], 'usage: test_bots_solo.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, detail ~= nil and ('  -- ' .. tostring(detail)) or '', '\n')
    end
end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()
    return (text:gsub('\r\n', '\n'))
end

local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua') -- bots_hunt.lua and its parts
local hunt = HT.text(root)
local bots = readAll(root .. '/modules/custom/lua/bots.lua')
check(HT.compiles(root), 'bots_hunt.lua compiles')
check((loadstring or load)(bots, '=bots.lua') ~= nil, 'bots.lua compiles')

check(hunt:find('local PARTY_WANT    = { { 15, 1.0 }, { PARTY_MIN_LVL, 0.75 } }', 1, true) ~= nil,
    'from Lv15 every bot that wants exp seeks a party')
check(hunt:find('fit = H.soloFit(bot, mob)', 1, true) ~= nil, 'a bot alone picks its monster with H.soloFit')
check(hunt:find('if H.soloFit(probe, m) ~= nil then', 1, true) ~= nil, 'a bot alone camps only by monsters it would fight')
check(select(2, hunt:gsub('findCamp%(zoneId, lvl, nil, bot%)', '')) == 3, 'H.start passes the bot to findCamp (3 calls)')
check(bots:find('if hunt.soloBlocked and hunt.soloBlocked(bot, st) then', 1, true) ~= nil, 'bots.lua asks H.soloBlocked')
check(bots:find("if p ~= 'hunt' and p ~= 'quest' then", 1, true) ~= nil, 'meanwhile: no hunt, no quest')

local a = assert(hunt:find('\nH.SOLO_CHECK = ', 1, true))
local _, b = assert(hunt:find('\nfunction H%.soloBlocked%(.-\nend\n', a))
local H = {}
assert((loadstring or load)('local H = ...\n' .. hunt:sub(a, b), '=solo'))(H)

local function bot(job, lvl, check)
    return {
        getMainJob = function() return job end,
        getMainLvl = function() return lvl end,
        checkDifficulty = function() return check end,
    }
end

local WAR, WHM, BLM, BST = 1, 3, 4, 9
-- the /check cap (under Lv15)
check(H.soloFit(bot(WAR, 12, 3), {}) == 0, 'a Lv12 Warrior alone: decent challenge, the best fit')
check(H.soloFit(bot(WAR, 12, 2), {}) == 1, '... easy prey next')
check(H.soloFit(bot(WAR, 12, 4), {}) == nil, '... even match: no')
check(H.soloFit(bot(WAR, 12, 0), {}) == nil, '... too weak (no exp): no')
check(H.soloFit(bot(BLM, 12, 3), {}) == nil, 'a Black Mage alone: decent challenge is too much')
check(H.soloFit(bot(BLM, 12, 2), {}) == 0, '... easy prey')
check(H.soloFit(bot(WHM, 3, 3), {}) == 0, 'a Lv3 White Mage: decent challenge still (little else gives exp)')
check(H.soloFit(bot(BLM, 3, 5), {}) == nil, 'the Lv1-4 deaths: a monster one over ("tough") is never taken')
-- from Lv15 (a quest errand: the party rule does not stop it)
check(H.soloFit(bot(WAR, 20, 3), {}) == nil, 'a Lv20 Warrior alone: decent challenge no more')
check(H.soloFit(bot(WAR, 20, 2), {}) == 0, '... easy prey, the best fit')
check(H.soloFit(bot(WAR, 20, 1), {}) == 1, '... incredibly easy prey next')
check(H.soloFit(bot(BLM, 20, 2), {}) == nil, 'a Lv20 Black Mage alone: easy prey is too much')
check(H.soloFit(bot(BLM, 20, 1), {}) == 0, '... incredibly easy prey')
check(H.soloFit(bot(BST, 30, 3), {}) == 0, 'a Beastmaster (its pet): decent challenge still')
local broken = { getMainJob = function() return WAR end, getMainLvl = function() return 9 end,
    checkDifficulty = function() error('no') end }
check(H.soloFit(broken, {}) == 0, 'no /check: as before (its level window)')

-- no hunting alone from Lv15 while it seeks a party
check(H.soloBlocked(bot(WAR, 15, 3), { seek = { since = 0 } }) == true, 'Lv15 seeking: no solo hunt')
check(H.soloBlocked(bot(WAR, 14, 3), { seek = { since = 0 } }) == false, 'Lv14 seeking: it may hunt alone meanwhile')
check(H.soloBlocked(bot(WAR, 30, 3), {}) == false, 'not seeking (it gave up looking): it may hunt alone')
check(H.soloBlocked(bot(BST, 30, 3), { seek = { since = 0 } }) == false, 'a Beastmaster still hunts alone')

print(string.format('%d passed, %d failed', passed, failed))
if failed > 0 then
    os.exit(1)
end
