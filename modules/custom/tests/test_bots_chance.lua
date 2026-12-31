-- (2026-12-11) bots_hunt.lua H.takesChance: a full, healthy party sometimes takes a pull that brings one more monster.
--   luajit test_bots_chance.lua <server root>
local root = assert(arg[1], 'usage: test_bots_chance.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, detail ~= nil and ('  -- ' .. tostring(detail)) or '', '\n')
    end
end

local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua') -- bots_hunt.lua and its parts
local hunt = HT.text(root)
check(HT.compiles(root), 'bots_hunt.lua compiles')
check(hunt:find('#links == 1 and sizeProbe and H.takesChance(bot, h, party, links[1], t, function(m)', 1, true) ~= nil,
    'the pull loop asks H.takesChance for a pull with exactly one link')
check(hunt:find("party takes a chance: %s Lv%d may bring %s Lv%d along", 1, true) ~= nil, 'and says so in the log')

local a = assert(hunt:find('\nH.LINK_CHANCE, H.LINK_EVERY', 1, true))
local _, b = assert(hunt:find('\nfunction H%.takesChance%(.-\nend\n', a))
local H = {}
local HEAL_JOBS = { WHM = 1, RDM = 2 }
local chunk = assert((loadstring or load)('local H, HEAL_JOBS, jobOf = ...\n' .. hunt:sub(a, b), '=chance'))
chunk(H, HEAL_JOBS, function(m) return m.job end)
local function m(job, hp, mp)
    return { job = job, isAlive = function() return true end, getHPP = function() return hp end, getMPP = function() return mp or 0 end,
        getMainLvl = function() return 20 end }
end
local function party(n, hp, healerMp)
    local p = { m('WHM', hp, healerMp) }
    for _ = 2, n do
        p[#p + 1] = m('WAR', hp)
    end
    return p
end
local yes = function() return true end
local function rate(p, fits, every)
    local n = 0
    for i = 1, 4000 do
        local h = {}
        if H.takesChance({}, h, p, {}, i * 1000, fits) then
            n = n + 1
        end
    end
    return n / 4000
end
local r = rate(party(6, 100, 90), yes)
check(r > 0.1 and r < 0.2, 'a full healthy party: about 15 in 100 looks', r)
check(rate(party(4, 100, 90), yes) == 0, 'a party of 4: never')
check(rate(party(6, 80, 90), yes) == 0, 'someone under 85 percent HP: never')
check(rate(party(6, 100, 40), yes) == 0, 'the healer under 60 percent MP: never')
check(rate(party(6, 100, 90), function() return false end) == 0, 'the monster that would come along is too strong for it: never')
local h, n = {}, 0
for t = 0, 599 do
    if H.takesChance({}, h, party(6, 100, 90), {}, t, yes) then
        n = n + 1
    end
end
check(n == 1, 'once in 10 minutes at most', n)

-- (2026-12-16) a link at or under the party's highest level (Lv20 here): taken every time, once per 2 minutes at most
local function mob(lv) return { getMainLvl = function() return lv end } end
check(H.takesChance({}, {}, party(6, 100, 90), mob(20), 1000, yes) == true, 'a link at its highest level: taken')
check(H.takesChance({}, {}, party(6, 100, 90), mob(17), 1000, yes) == true, 'a link under its highest level: taken')
check(H.takesChance({}, {}, party(4, 100, 90), mob(17), 1000, yes) == false, 'a party of 4: still never')
check(H.takesChance({}, {}, party(6, 80, 90), mob(17), 1000, yes) == false, 'someone hurt: still never')
check(H.takesChance({}, {}, party(6, 100, 40), mob(17), 1000, yes) == false, 'the healer low on MP: still never')
check(H.takesChance({}, {}, party(6, 100, 90), mob(17), 1000, function() return false end) == false, 'a link it would not pull: never')
h, n = {}, 0
for t = 0, 599 do
    if H.takesChance({}, h, party(6, 100, 90), mob(18), t, yes) then
        n = n + 1
    end
end
check(n == 5, 'an easy link: once every 2 minutes', n)
local function rateL(lv)
    local k = 0
    for i = 1, 4000 do
        if H.takesChance({}, {}, party(6, 100, 90), mob(lv), i * 1000, yes) then
            k = k + 1
        end
    end
    return k / 4000
end
r = rateL(21)
check(r > 0.1 and r < 0.2, 'a link over its highest level: the old 15 in 100', r)

-- (2026-12-16) waiting at a camp: a new camp waits for its monsters too, and a linking camp is watched 5 minutes
check(hunt:find('waits = h.camp ~= nil and t - (h.arrivedAt or t) < math.min(H.NEW_CAMP_WAIT, H.campWait(h, party, probe, lvl, t))', 1, true) ~= nil,
    'a camp with no pull yet waits for the respawns, NEW_CAMP_WAIT at most')
check(hunt:find("t - (h.riskySince or t) < H.RISKY_WATCH", 1, true) ~= nil, 'a linking camp is watched RISKY_WATCH s')
check(H.NEW_CAMP_WAIT == 300 and H.RISKY_WATCH == 300, 'both 5 minutes')
check(hunt:find("party waits at its new camp for the monsters to come back (no pull here yet; %s)", 1, true) ~= nil,
    'the new-camp wait says so in the log, with no last-pull time')

print(string.format('%d passed, %d failed', passed, failed))
if failed > 0 then
    os.exit(1)
end
