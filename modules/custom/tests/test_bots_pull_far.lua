-- (2026-12-16) bots_hunt.lua: a party about to give its camp up looks farther out for a pull first (H.PULL_FAR).
-- The 20:35 session: monsters respawn anywhere in their area (130-240 yalms wide), out of the 45-60 yalms a party
-- looked, and 219 camps were given up for "nothing to pull here"
--   luajit test_bots_pull_far.lua <server root>
local root = assert(arg[1], 'usage: test_bots_pull_far.lua <server root>')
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
check(HT.compiles(root), 'bots_hunt.lua compiles (60 upvalues, 200 locals)')

-- the scan and the move use it
check(hunt:find('local others = H.farCamps(bot, h, party)\n    if others then\n        reach = H.PULL_FAR', 1, true) ~= nil,
    'the pull scan looks PULL_FAR out when the far look is on')
check(hunt:find('not (others and H.inOtherCamp(mp, dc, others))', 1, true) ~= nil,
    'and leaves the monsters of another party\'s hunting circle alone')
local farAt = hunt:find('elseif h.empty >= 6 and H.farLook(bot, h, party) then', 1, true)
local moveAt = hunt:find('\n    elseif h.empty >= 6 then\n        h.empty, h.waitSaid = 0, nil', 1, true)
local waitAt = hunt:find('if h.empty >= 6 and (waits or watches) then', 1, true)
check(farAt ~= nil and moveAt ~= nil and waitAt ~= nil and waitAt < farAt and farAt < moveAt,
    'the far look comes after the waits and before a new camp')
check(hunt:find('h.empty, h.waitSaid = 3, nil -- (3 more looks, PULL_FAR out)', 1, true) ~= nil, 'it gives 3 more looks that far')

-- the helpers
local a = assert(hunt:find('\n-- (2026-12-16) the far look before a party gives its camp up', 1, true))
local _, b = assert(hunt:find('\nfunction H%.inOtherCamp%(.-\nend\n', a))
local H, said = {}, {}
local camps = {}
local function d2(p, q)
    local dx, dz = p.x - q.x, p.z - q.z
    return dx * dx + dz * dz
end
local mobs, byId = {}, {}
local senses = { aggroesOn = function(m) return m.aggro end }
local chunk = assert((loadstring or load)('local H, d2, CAMP_RADIUS, campsIn, print, mobsOf, isEnemy, senses, GetMobByID, xi = ...\n' ..
    hunt:sub(a, b), '=far'))
local xiStub = { bots = {} }
chunk(H, d2, 45, function() return camps end, function(s) said[#said + 1] = s end, function() return mobs end,
    function() return true end, senses, function(id) return byId[id] end, xiStub)
H.partyLevels = function() return nil end
check(H.PULL_FAR == 90, 'PULL_FAR is 90 yalms', H.PULL_FAR)

local bot = { getName = function() return 'Belley' end, getZoneID = function() return 103 end }
local camp = { x = 0, z = 0 }
local h = { camp = camp, empty = 6 }
local six = { 1, 2, 3, 4, 5, 6 }
check(H.farLook(bot, h, six) == true, 'a party about to move looks farther first')
check(said[1] and said[1]:find('looks farther out for a pull (up to 90 yalms)', 1, true) ~= nil, 'and says so', said[1])
check(H.farLook(bot, h, six) == false, 'once per camp: then it moves')
check(H.farLook(bot, { camp = camp }, { 1 }) == false, 'a bot alone: no far look')
local h2 = { camp = { x = 5, z = 5 }, far = camp }
check(H.farLook(bot, h2, six) == true, 'a new camp: a new far look')

-- the scan's switch
check(H.farCamps(bot, { camp = camp, far = camp, empty = 3 }, six) ~= nil, 'far look on after 3 quiet looks at this camp')
check(H.farCamps(bot, { camp = camp, far = camp, empty = 2 }, six) == nil, 'not right after a pull (fewer than 3 quiet looks)')
check(H.farCamps(bot, { camp = camp, empty = 5 }, six) == nil, 'not before the far look was called')
check(H.farCamps(bot, { camp = camp, far = camp, empty = 4 }, { 1 }) == nil, 'not for a bot alone')
local other = { x = 100, z = 0 }
camps = { camp, other }
local list = H.farCamps(bot, { camp = camp, far = camp, empty = 3 }, six)
check(list and #list == 1 and list[1] == other, 'its own camp is not an "other" camp')

-- another party's circle
local function at(x) return { x = x, z = 0 } end
check(H.inOtherCamp(at(70), 70 * 70, { other }) == true, 'a monster 30 yalms from another camp, 70 from ours: theirs')
check(H.inOtherCamp(at(50), 50 * 50, { other }) == false, 'one 50 yalms from both (outside their 45): free')
check(H.inOtherCamp(at(-80), 80 * 80, { other }) == false, 'one on the far side: free')
check(H.inOtherCamp(at(20), 20 * 20, { at(60) }) == false, 'in both circles, nearer to ours: ours')

-- (2026-12-17) no far look with a strong aggressive monster around (the party's guard + 6, within 90 + 30 yalms)
local function member(lv) return { getMainLvl = function() return lv end } end
local party13 = { member(13), member(14), member(15), member(14), member(13), member(15) }
local function mob(id, lv, x, aggro)
    local m = { aggro = aggro, getID = function() return id end, getMainLvl = function() return lv end,
        getName = function() return 'Forest_Tiger' end, isAlive = function() return true end, getPos = function() return { x = x, z = 0 } end,
        getZoneID = function() return 104 end }
    byId[id] = m
    return m
end
local zbot = { getName = function() return 'Kako' end, getZoneID = function() return 104 end, getZone = function() return {} end,
    getMainLvl = function() return 13 end }
camps = {}
mobs = { mob(1, 24, 100, true) }
local hz = { camp = camp, empty = 6 }
check(H.farDanger(zbot, hz, party13, 1000) ~= nil, 'a Lv24 tiger 100 yalms from a Lv13-15 camp: danger')
said = {}
check(H.farLook(zbot, { camp = camp, empty = 6 }, party13) == false, 'so no far look: the party moves as before')
check(said[1] and said[1]:find('does not send its puller far out: Forest_Tiger Lv24 roams near its camp', 1, true) ~= nil, 'and says why', said[1])
check(H.farCamps(zbot, { camp = camp, far = camp, empty = 3 }, party13) == nil, 'nor a far scan at a camp that had one')
mobs = { mob(2, 24, 100, false) }
check(H.farDanger(zbot, { camp = camp }, party13, 1000) == nil, 'a monster that does not aggro it: no danger')
mobs = { mob(3, 18, 100, true) }
check(H.farDanger(zbot, { camp = camp }, party13, 1000) == nil, 'Lv18, under its guard + 6 (Lv13 + 6 = 19): no danger')
mobs = { mob(4, 24, 130, true) }
check(H.farDanger(zbot, { camp = camp }, party13, 1000) == nil, '130 yalms off, past 90 + 30: no danger')
mobs = { mob(5, 24, 100, true) }
local hc = { camp = camp }
check(H.farDanger(zbot, hc, party13, 1000) ~= nil, 'looked at once ...')
mobs = {}
check(H.farDanger(zbot, hc, party13, 1005) ~= nil, '... and kept for 10 s while that monster lives')
check(H.farDanger(zbot, hc, party13, 1011) == nil, 'looked at again after 10 s')

-- (2026-12-17) back from its Home Point, a bot waits while its killer is still at its party's camp
local st = {}
xiStub.bots.killerOf = function() return byId[5] end
H.noteKiller(zbot, st)
check(st.killer and st.killer.id == 5 and st.killer.lvl == 24, 'its killer is noted when it falls', st.killer and st.killer.id)
check(H.killerAtCamp(zbot, st, 104, { x = 60, z = 0 }) ~= nil, 'the tiger 40 yalms from the camp: it waits')
check(H.killerAtCamp(zbot, st, 104, { x = 200, z = 0 }) == nil, 'the tiger 100 yalms from the camp: it goes back')
check(H.killerAtCamp(zbot, st, 105, { x = 60, z = 0 }) == nil, 'its party camps in another zone now: it goes back')
check(H.killerAtCamp(zbot, { killer = { id = 5, lvl = 14 } }, 104, { x = 60, z = 0 }) == nil, 'a killer near its own level: it goes back')
byId[5].isAlive = function() return false end
check(H.killerAtCamp(zbot, st, 104, { x = 60, z = 0 }) == nil, 'the tiger is dead: it goes back')
check(H.BACK_WAIT_MAX == 300, 'it waits 5 minutes at most')
check(hunt:find("waits at its Home Point: %s Lv%d that killed it is still at its party\\'s camp", 1, true) ~= nil,
    'the wait says so in the log')
check(hunt:find('if not h.deadAt then\n            H.noteKiller(bot, st)', 1, true) ~= nil, 'the killer is noted when it falls')

print(string.format('%d passed, %d failed', passed, failed))
if failed > 0 then
    os.exit(1)
end
