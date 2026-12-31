-- (2026-12-17) bots_hunt.lua / bots.lua: no new party when every zone for its levels is full (H.bandFull), its bots do
-- other things (H.noRoom), and a line when a bot party ends (H.partyEndSay).
--   luajit test_bots_room.lua <server root>
local root = assert(arg[1], 'usage: test_bots_room.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, detail ~= nil and ('  -- ' .. tostring(detail)) or '', '\n')
    end
end

local function read(name)
    local f = assert(io.open(root .. '/modules/custom/lua/' .. name, 'rb'))
    local s = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return s
end

local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua') -- bots_hunt.lua and its parts
local hunt, bots = HT.text(root), read('bots.lua')
check(HT.compiles(root), 'bots_hunt.lua compiles (60 upvalues, 200 locals)')
check((loadstring or load)(bots, '=bots.lua') ~= nil, 'bots.lua compiles')

-- where it is used
check(hunt:find("local full, nIn, zonesIn = H.bandFull(huntLvl, t)\n    if full then\n        lst0.seek, lst0.noRoomUntil = nil, t + H.ROOM_WAIT", 1, true) ~= nil,
    'formParty: no room, no party; its leader stops looking')
local gate = hunt:find('local full, nIn, zonesIn = H.bandFull(huntLvl, t)', 1, true)
local campAt = hunt:find('local zoneId, camp, chance, there = H.partyCamp(huntLvl, #members + 1, lowest', 1, true)
check(gate and campAt and gate < campAt, 'the check comes before the zone draw')
check(hunt:find('local full, n, zones = H.bandFull(lvl, t)\n    if full then\n        st.noRoomUntil = t + H.ROOM_WAIT', 1, true) ~= nil,
    'lookForParty: no room, no seeking')
check(hunt:find("pcall(H.partyEndSay, bot, h, party, t, 'its time is up')", 1, true) ~= nil, 'the time-up end says so')
local _, nStart = hunt:gsub('startedAt = t,', '')
check(nStart == 3, 'the three party kinds note their start', nStart)
local lp = bots:find('hunt.lookForParty(bot, st)', 1, true)
local nr = bots:find('if hunt.noRoom and hunt.noRoom(bot, st) then', 1, true)
local sb = bots:find('if hunt.soloBlocked and hunt.soloBlocked(bot, st) then', 1, true)
check(lp and nr and sb and lp < nr and nr < sb, 'bots.lua: no room is asked right after lookForParty')
check(bots:find("if p ~= 'hunt' then", 1, true) ~= nil, 'and quests stay a choice then (not hunting)')

-- the helpers
local a = assert(hunt:find('\n-- (2026-12-17) the 16:11 session had 25 parties', 1, true))
local _, b = assert(hunt:find('\nfunction H%.partyEndSay%(.-\nend\n', a))
local H, said, T = {}, {}, 1000
local AREAS = {
    { 13, 14, 103, 50 }, { 10, 14, 118, 25 }, { 10, 14, 102, 7 },
    { 15, 19, 104, 6 },
    { 28, 36, 123, 25 },
}
local count = {}
local zoneNames = { [104] = 'Jugner_Forest' }
local chunk = assert((loadstring or load)('local H, now, PARTY_AREAS, ZONE_FULL_BIG, ZONE_FULL_SMALL, partiesIn, PARTY_MIN_LVL, print, GetZone = ...\n' ..
    hunt:sub(a, b), '=room'))
chunk(H, function() return T end, AREAS, 10, 4, function(z) return count[z] or 0 end, 10,
    function(s) said[#said + 1] = s end, function(z) return { getName = function() return zoneNames[z] end } end)
H.SPREAD_NEAR = 2

local full, n, zones = H.bandFull(13, T)
check(full == false and zones == 4, 'empty zones: room (Lv13 sees 103, 118, 102 and Jugner 15-19 next to it)', zones)
count = { [103] = 10, [118] = 10, [102] = 4 }
check(H.bandFull(13, T) == false, 'cached for ROOM_EVERY')
T = T + H.ROOM_EVERY
full, n, zones = H.bandFull(13, T)
check(full == false, 'Jugner next to it still has room', n)
count[104] = 4
T = T + H.ROOM_EVERY
full, n, zones = H.bandFull(13, T)
check(full == true and n == 28 and zones == 4, 'all four full: no room', n)
count[104] = 25
T = T + H.ROOM_EVERY
check(H.bandFull(13, T) == true, 'over full: no room')
check(H.bandFull(30, T) == false, 'another band: room')
check(H.bandFull(5, T) == false, 'no zone listed for its level: not blocked')

local function bot(lvl) return { getMainLvl = function() return lvl end, getName = function() return 'Volgath' end } end
check(H.noRoom(bot(14), { noRoomUntil = T + 5 }) == true, 'told no room lately: does other things')
check(H.noRoom(bot(14), { noRoomUntil = T - 1 }) == false, 'after ROOM_WAIT: free again')
check(H.noRoom(bot(8), { noRoomUntil = T + 5 }) == false, 'under Lv10: not concerned')
check(H.noRoom(bot(14), {}) == false, 'never told: free')
check(H.ROOM_WAIT == 1200, 'ROOM_WAIT 20 min', H.ROOM_WAIT)

H.partyEndSay(bot(15), { zone = 104, startedAt = T - 47 * 60 }, { 1, 2, 3, 4, 5, 6 }, T, 'its time is up')
check(said[#said] == "[bots] Volgath's party ends after 47 min in Jugner_Forest (6 members, its time is up): everyone goes back to town",
    'the party end line', said[#said])
check(not said[#said]:find('%%'), 'no percent sign in it')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
