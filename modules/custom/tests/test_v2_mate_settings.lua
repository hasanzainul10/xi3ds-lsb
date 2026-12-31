-- Squadmates V2 (2026-12-12, Discord blitz's audits): a squad mate out as a character (New) follows the settings a Trust mate
-- does: the menu's Rules and Wake to act lines, !idle, !squad mount wait, page exp, Blue Mage sets and learning, Auto-attack, the
-- camp opener by slot and the exp of a puller far away. The real squad.lua, v2/*.lua, squad_mount.lua, gambits_member.lua,
-- fov_no_buffs.lua and the Blue Mage part of bots_party.lua, with stand-ins for the engine; no server, no database.
--   luajit test_v2_mate_settings.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                    <server>/scripts/enum/job_ability.lua <server>/sql
-- The stand-ins are those of test_squad_item_commands.lua: this file runs that file's set-up part and continues.
arg[0] = arg[0] or string.format('%s/../tests/test_v2_mate_settings.lua', arg[1])
local here = arg[0]:match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_item_commands.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ give\n'), 'test_squad_item_commands.lua: the first section was not found')
local prefix = base:sub(1, cut):gsub('__SQUAD_TEST = {}\n', "rawset(xi, 'squad', {})\n__SQUAD_TEST = {}\n", 1)
local hooked
prefix, hooked = prefix:gsub('Module = %b{}\n', [[OVERRIDES = {}
Module = { new = function() return { addOverride = function(_, target, fn) OVERRIDES[target] = fn end } end }
]], 1)
assert(hooked == 1, 'the Module stand-in was not found')

local body = [==[
do
local LUA_DIR = arg[1]
local OWNER, WARP, BLUB, INVITED = 4, 21000001, 21000002, 21000009
local BLU = 16
BotIsBot = function(id) return id >= 21000000 end
local CARD = { [WARP] = 7, [BLUB] = 8 }
local HOME, CALLED, REBUILT = {}, {}, {}
rawset(xi, 'recruits', {
    mateOf = function(id) return CARD[id] end,
    ownerOf = function(id) return CARD[id] and OWNER or nil end,
    dismissMate = function(_, mate) HOME[#HOME + 1] = mate.id; return true end,
    rebuild = function(bot, before) REBUILT[#REBUILT + 1] = { bot:getID(), before } end,
})
rawset(xi, 'v2', {})
package.path = LUA_DIR .. '/../../../?.lua;' .. package.path
require('modules/custom/v2/member')
require('modules/custom/v2/party')
OVERRIDES['squad.lua exp'] = OVERRIDES['xi.experiencePoints.calculate'] -- (body.lua has one of its own)
assert(loadfile(LUA_DIR .. '/../v2/body.lua'))()
xi.v2.member.CONFIG_PATH = 'no such file'
GetServerVariable = function() return 0 end

local function call(target, super, ...)
    local fn = assert(OVERRIDES[target], target)
    setfenv(fn, setmetatable({ super = super }, { __index = _G }))
    return fn(...)
end

local function character(id, name, job, level)
    local c = { vars = {}, alive = true, learned = {}, level = level or 60, zone = 116, away = 0, got = 0 }
    function c:getID() return id end
    function c:getName() return name end
    function c:getPacketName() return '' end
    function c:getObjType() return xi.objType.PC end
    function c:getZoneID() return self.zone end
    function c:getMainJob() return job end
    function c:getMainLvl() return self.level end
    function c:getSubJob() return 0 end
    function c:getSubLvl() return 0 end
    function c:isAlive() return self.alive end
    function c:getLocalVar(k) return self.vars[k] or 0 end
    function c:setLocalVar(k, v) self.vars[k] = v end
    function c:checkDistance() return self.away end
    function c:hasSpell(s) return self.learned[s] == true end
    function c:addSpell(s) self.learned[s] = true end
    function c:addExp(n) self.got = self.got + n end
    function c:addListener(_, name2, fn) self.heard = { name2, fn } end
    return setmetatable(c, { __index = function() return function() return 0 end end })
end

local PLAYER
GetPlayerByID = function(id) return id == OWNER and PLAYER or nil end
local function world(members)
    local p = reset({})
    W.squad = {
        { id = 7, slot = 1, name = 'War', mjob = WAR, sjob = 0, jobs = { [WAR] = { level = 60, exp = 0 } }, equip = {}, race = 1, face = 0 },
        { id = 8, slot = 2, name = 'Blu', mjob = BLU, sjob = 0, jobs = { [BLU] = { level = 60, exp = 0 } }, equip = {}, race = 1, face = 0 },
    }
    p.lv = {}
    function p:getParty() local all = { self } for _, m in ipairs(members) do all[#all + 1] = m end return all end
    function p:getPartyWithTrusts() return self:getParty() end
    function p:getLocalVar(k) return self.lv[k] or 0 end
    function p:setLocalVar(k, v) self.lv[k] = v end
    function p:getLevelCap() return 75 end
    function p:isPC() return true end
    function p:inMogHouse() return self.mh == true end
    function p:hasStatusEffect() return false end
    function p:getStatusEffect() return nil end
    function p:timer(_, fn) fn(self) end
    HOME, CALLED, REBUILT = {}, {}, {}
    PLAYER = p
    return p
end

section('the player\'s own mates that are out as characters')
do
    local war, blu, guest = character(WARP, 'Wara', WAR), character(BLUB, 'Blua', BLU), character(INVITED, 'Guest', WAR)
    local p = world({ war, blu, guest })
    local b = xi.squad.bodies(p)
    check(#b == 2 and b[1].mateId == 7 and b[2].mateId == 8, 'both mates, not the invited bot')
    war.alive, blu.zone = false, 117
    check(#xi.squad.bodies(p) == 0, 'not a fallen one, not one in another area')
end

section('A level-synced V2 body reports its current level separately from earned EXP')
do
    local war = character(WARP, 'Wara', WAR, 25)
    local p = world({ war })
    check(has(run(p, 'panel'), 'squadpanel:1|War|WAR|25|'), 'card shows the synced level')
    check(has(run(p, 'sheet', '1', 'exp'), 'squadexp:1|WAR|25|-|0|60|'), 'exp retains the earned level in its own field')
    check(has(run(p, 'panel'), 'squadpanel:2|Blu|BLU|60|'), 'a different absent card keeps its earned level')
    war.level = 60
    check(has(run(p, 'panel'), 'squadpanel:1|War|WAR|60|'), 'sync released, display restored')
    war.level, war.zone = 25, 117
    check(has(run(p, 'panel'), 'squadpanel:1|War|WAR|60|'), 'an out-of-zone body cannot overwrite the card')
end

section('U7, U8: the menu shows the rules and the Wake to act count')
do
    local war = character(WARP, 'Wara', WAR)
    local p = world({ war })
    war.vars = { SQUAD_RS_MARK = 1, SQUAD_RS_STOCK = 0, SQUAD_RS_JOB = WAR, SQUAD_WAKE_RULES = 2 }
    local said = run(p, 'panel')
    check(has(said, 'squadpanel:rs|1|job|'), 'rs: the mate runs its job rules (before: off)')
    check(has(said, 'squadpanel:rs|2|off|'), 'rs: the mate that is not out is off')
    check(has(said, 'squadpanel:rf|1|0|2') and has(said, 'squadpanel:rf|2|0|-1'), 'rf: 2 Wake to act rules; -1 for the mate not out')
end

section('U9: !idle on')
do
    local h = assert(io.open(LUA_DIR .. '/bots.lua', 'rb'))
    local src = h:read('*a'):gsub('\r\n', '\n')
    h:close()
    rawset(xi, 'bots', {})
    local a = assert(src:find('xi.bots.idleAll = function', 1, true))
    local b = assert(src:find('xi.bots.rideAlong = function', a, true))
    assert(loadstring(src:sub(a, b - 1)))()
    local war, guest = character(WARP, 'Wara', WAR), character(INVITED, 'Guest', WAR)
    local p = world({ war, guest })
    check(not xi.bots.idleAll(war, p), 'off: it acts')
    p.vars.SQUAD_IDLE_ALL = 1
    check(xi.bots.idleAll(war, p) and not xi.bots.idleAll(guest, p), 'on: the squad mate stops, an invited bot does not')
    local stop = assert(src:find('and xi.bots.idleAll(bot, leader) then', 1, true))
    check(stop < assert(src:find('local pulling = camp and campPullTurn(', 1, true)), 'asked before the pull, so a puller stays too')
end

section('U10: !squad mount wait')
do
    assert(loadfile(LUA_DIR .. '/squad_mount.lua'))()
    local war, blu = character(WARP, 'Wara', WAR), character(BLUB, 'Blua', BLU)
    local p = world({ war, blu })
    SquadDismissMate = function() return true end
    xi.squad.callMate = function(_, mate) CALLED[#CALLED + 1] = mate.id end
    local zoneOut = xi.squad.zoneOut
    local gain = 'xi.effects.mounted.onEffectGain'
    local lose = 'xi.effects.mounted.onEffectLose'
    call(gain, function() end, p, {})
    check(#HOME == 0, 'default: they ride along, nobody goes home')
    p.vars.SQUAD_MOUNT_WAIT = 1
    call(gain, function() end, p, {})
    check(#HOME == 2 and has(p.printed[#p.printed], 'waits while you ride'), 'wait: both go home')
    call(lose, function() end, p, {})
    check(#CALLED == 2, 'off again: both are called')
    CALLED = {}
    call(lose, function() end, p, {})
    check(#CALLED == 0, 'nobody is called twice')
    squadInTown = function() return true end
    call(gain, function() end, p, {})
    call(lose, function() end, p, {})
    check(#CALLED == 2, 'off in a town: the characters come back (they follow you into towns)')
    CALLED, p.mh = {}, true
    call(gain, function() end, p, {})
    call(lose, function() end, p, {})
    check(#CALLED == 0 and zoneOut[OWNER] and zoneOut[OWNER][7] ~= nil and zoneOut[OWNER].mh, 'in your Mog House: they wait for the next area')
    zoneOut[OWNER] = nil
end

section('U11: !squad town on')
do
    xi.zoneType = xi.zoneType or { CITY = 1 }
    assert(loadfile(LUA_DIR .. '/squad_town.lua'))()
    OVERRIDES['town in'] = OVERRIDES['xi.player.onGameIn']
    local town = false
    squadInTown = function() return town end
    local war, blu = character(WARP, 'Wara', WAR), character(BLUB, 'Blua', BLU)
    local guest = character(INVITED, 'Guest', WAR)
    local members = { war, blu, guest }
    local p = world(members)
    local function zoneIn(isTown, first)
        town = isTown
        call('town in', function() end, p, first or false, not first)
    end

    local said = run(p, 'town')
    check(has(said, 'New squad mates come into towns'), 'nothing chosen: ' .. said)
    zoneIn(true)
    check(not xi.squad.townWait(p, war) and #HOME == 0, 'nothing chosen: it comes in with you')
    check((p.vars.SQUAD_TOWN_AT or 0) > 0, 'your visit is noted')
    run(p, 'town', 'on')
    check(xi.squad.townWait(p, war) and xi.squad.townWait(p, blu) and #HOME == 2, 'chosen: both go home')
    check(not xi.squad.townWait(p, guest), 'an invited bot comes in')
    table.remove(members, 1)
    table.remove(members, 1)
    zoneIn(true)
    check(#CALLED == 0, 'from one town to the next: still waiting')
    zoneIn(false)
    check(#CALLED == 2, 'out of town: both are called')
    CALLED = {}
    zoneIn(false)
    check(#CALLED == 0, 'once')
    check(not xi.squad.townWait(p, war), 'outside a town it follows')

    zoneIn(true)
    xi.squad.townWait(p, war)
    xi.squad.townWait(p, blu)
    members[#members + 1] = war
    zoneIn(false)
    check(#CALLED == 1 and CALLED[1] == 8, 'one you called by hand in town is not called twice')
    CALLED = {}
    zoneIn(true)
    xi.squad.townWait(p, blu)
    xi.squad.townForget(p)
    zoneIn(false)
    check(#CALLED == 0, 'dismissed while it waited: it stays home')
    zoneIn(true)
    xi.squad.townWait(p, blu)
    zoneIn(false, true)
    check(#CALLED == 0, 'a new login: nobody comes by itself')

    -- realistic travel: neither choice is there; what was chosen stays saved
    local timer = rawget(xi, 'callTimer')
    xi.callTimer = { realistic = function() return {} end }
    HOME = {}
    zoneIn(true)
    check(not xi.squad.townWait(p, war) and #HOME == 0, 'realistic travel: they come into the town')
    said = run(p, 'town', 'off')
    check(has(said, 'always comes into towns') and p.vars.SQUAD_TOWN_WAIT == 1, '... the command says so and saves nothing: ' .. said)
    said = run(p, 'mount', 'wait')
    check(has(said, 'always rides along') and p.vars.SQUAD_MOUNT_WAIT ~= 1, '... mounts too: ' .. said)
    xi.callTimer = timer
    check(xi.squad.townWait(p, war), 'another way of travel: the choice counts again')
    xi.squad.townForget(p)

    -- off a mount in a town
    HOME = {}
    members = { war, blu }
    p = world(members)
    p.vars.SQUAD_MOUNT_WAIT, p.vars.SQUAD_TOWN_WAIT = 1, 1
    town = false
    call('xi.effects.mounted.onEffectGain', function() end, p, {})
    table.remove(members, 1)
    table.remove(members, 1)
    town = true
    call('xi.effects.mounted.onEffectLose', function() end, p, {})
    check(#CALLED == 0, 'off a mount in a town: they wait outside')
    zoneIn(false)
    check(#CALLED == 2, 'and come back when you leave')
    xi.squad.zoneOut[OWNER] = nil
    run(p, 'town', 'off')
    town = true
    check(not xi.squad.townKeepsOut(p) and p.vars.SQUAD_TOWN_FOLLOW == 1, '!squad town off: they come in')
    town = false

    -- a visit of yours is enough for its free Rare items
    local K = { }
    local h = assert(io.open(LUA_DIR .. '/squad_recruit_kit.lua', 'rb'))
    local src = h:read('*a'):gsub('\r\n', '\n')
    h:close()
    local a = assert(src:find("K.TOWN_VAR = ", 1, true))
    local b = assert(src:find('K.pass = function', a, true))
    assert(loadstring('local K = ...\n' .. src:sub(a, b - 1)))(K)
    local cv = { ['[RX]4155'] = 1 }
    local bot = { getCharVar = function(_, k) return cv[k] or 0 end, setCharVar = function(_, k, v) cv[k] = v ~= 0 and v or nil end,
        getCharVarsWithPrefix = function(_, pre) local o = {} for k, v in pairs(cv) do if k:sub(1, #pre) == pre then o[k] = v end end return o end }
    p.vars.SQUAD_TOWN_AT = 0
    check(not K.townVisit(bot, p) and cv['[RX]4155'] == 1, 'you were in no town: used up')
    p.vars.SQUAD_TOWN_AT = 1000
    check(K.townVisit(bot, p) and cv['[RX]4155'] == nil, 'you were: it can come again')
    cv['[RX]4155'] = 1
    check(not K.townVisit(bot, p) and cv['[RX]4155'] == 1, 'used again: not before your next visit')
    p.vars.SQUAD_TOWN_AT = 2000
    check(K.townVisit(bot, p) and cv['[RX]4155'] == nil and not K.townVisit(bot, nil), 'the next visit')
end

section('U14: a page\'s exp goes into the record')
local GIVEN = {}
do
    AddSquadExp = function(id, job, gain, cap) GIVEN[#GIVEN + 1] = { id, job, gain, cap }; return { level = 60, gained = 0 } end
    GetSquadExpNeeded = function() return 1000 end
    local war = character(WARP, 'Wara', WAR)
    local p = world({ war })
    check(xi.v2.body.page(p, war, 7, 250) and #GIVEN == 1, 'paid')
    check(GIVEN[1][1] == 7 and GIVEN[1][2] == WAR and GIVEN[1][3] == 250 and war.got == 0, 'to its card, not to the character')
    check(#REBUILT == 1 and REBUILT[1][2] == 60, 'and the body is built again when its level changed')
    war.level, GIVEN = 75, {}
    check(xi.v2.body.page(p, war, 7, 250) and #GIVEN == 0 and war.got == 250, 'at the top: its own limit points')
    check(not xi.v2.body.page(p, war, 7, 0), 'nothing to pay: no')

    -- fov_no_buffs.lua itself
    GIVEN, war.level = {}, 60
    xi.regime = { type = { FIELDS = 1, GROUNDS = 2 } }
    rawset(xi.settings, 'main', { BOOK_EXP_RATE = 1 })
    rawset(xi, 'msg', { channel = { SYSTEM_3 = 29 }, basic = {} })
    package.preload['scripts/globals/regimes'] = function() return true end
    local okF, errF = pcall(function() return assert(loadfile(LUA_DIR .. '/fov_no_buffs.lua'))() end)
    check(okF, 'fov_no_buffs.lua loads: ' .. tostring(errF))
    call('xi.regime.checkRegime', function(stand) stand:addExp(120) end, p, {}, 1, 1, 1)
    check(#GIVEN == 1 and GIVEN[1][1] == 7 and GIVEN[1][3] > 0, 'a finished page pays the mate')
    check(has(p.printed[#p.printed], 'Page exp for your squad: Wara '), 'and names it: ' .. tostring(p.printed[#p.printed]))
end

section('a puller far from the kill (also found, E4)')
do
    local war, blu = character(WARP, 'Wara', WAR), character(BLUB, 'Blua', BLU)
    local p = world({ war, blu })
    local mob = { getZoneID = function() return 116 end, getLocalVar = function() return 0 end }
    local sizes = {}
    local function calc(_, _, data) sizes[#sizes + 1] = data.partySize; return { exp = 100 } end
    local function kill() GIVEN, sizes = {}, {}; return call('squad.lua exp', calc, p, mob, { partySize = 2, memberLevel = 60, highestMemberLevel = 60 }) end
    function p:getMainLvl() return 60 end
    rawset(_G, 'SquadNewSpells', function() return {} end)
    kill()
    check(#GIVEN == 0, 'no camp: only the game\'s own share')
    H.camps[OWNER] = { zone = 116, x = 0, y = 0, z = 0, puller = 0, pullerBot = WARP }
    war.away = 80
    kill()
    check(#GIVEN == 0, 'the puller within 100 yalms: the game pays it, not twice')
    war.away, blu.away = 140, 140
    kill()
    check(#GIVEN == 1 and GIVEN[1][1] == 7 and GIVEN[1][3] == 100, 'the puller 140 yalms away: paid into its card; another mate that far is not')
    check(sizes[1] == 3, 'and it counts in the party\'s size, as a Classic puller')
    H.camps[OWNER] = nil
end

section('U12: Blue Mage sets')
local S = xi.magic.spell
local SONG, COCOON, POLLEN, JET = S.SHEEP_SONG, S.COCOON, S.POLLEN, S.JET_STREAM
local LIST = { { SONG, 'Sheep Song', 16, 2 }, { COCOON, 'Cocoon', 8, 1 }, { POLLEN, 'Pollen', 1, 1 }, { JET, 'Jet Stream', 38, 4 } }
local NOW = { [POLLEN] = true }
SquadKnownBlue = function(member)
    local out = { slots = 3, points = 6 }
    for _, k in ipairs(LIST) do
        if member:hasSpell(k[1]) then
            out[#out + 1] = { spell = k[1], name = k[2], level = k[3], points = k[4], set = NOW[k[1]] == true }
        end
    end
    return out
end
do
    local blu = character(BLUB, 'Blua', BLU)
    blu.learned = { [SONG] = true, [COCOON] = true, [POLLEN] = true }
    local p = world({ blu })
    local st = squadBlueState(p, W.squad[2])
    check(st and st.slots == 3 and st.points == 6 and st.used == 1 and st.auto and #st.known == 3 and st.set[1] == POLLEN, 'the mate is read')
    check(xi.squad.blueSet(p, 8) == nil, 'automatic: no set of yours')
    local said = run(p, 'blu', '2', 'set', 'sheep', 'song')
    check(has(said, 'sets Sheep Song') and has(said, 'It changes in a moment') and not has(said, 'Dismiss'), 'set: ' .. said)
    local own = xi.squad.blueSet(p, 8)
    check(own and #own == 2 and own[1] == POLLEN and own[2] == SONG and blu.vars.SQUAD_BLU_AGAIN == 1, 'kept, and the mate sets it at its next turn')
    said = run(p, 'blu', '2')
    check(has(said, 'squadpanel:blu|2|3|6|1|0') and has(said, 'squadpanel:blue|2'), 'the window gets its lines')
    run(p, 'blu', '2', 'save', 'mix')
    run(p, 'blu', '2', 'clear')
    check(#xi.squad.blueSet(p, 8) == 0, 'clear: your own empty set, not automatic')
    said = run(p, 'blu', '2', 'load', 'mix')
    check(has(said, 'loads "mix": 2 spells, 2/3 slots, 3/6 points') and #xi.squad.blueSet(p, 8) == 2, 'a saved build: ' .. said)
    run(p, 'blu', '2', 'auto')
    check(xi.squad.blueSet(p, 8) == nil, 'auto: it picks by itself again')
end

-- the Blue Mage part of bots_party.lua
local PB = { on = true }
do
    local h = assert(io.open(LUA_DIR .. '/bots_party.lua', 'rb'))
    local src = h:read('*a'):gsub('\r\n', '\n')
    h:close()
    local a = assert(src:find("local BLUE_PREFER = {", 1, true))
    local b = assert(src:find('-- one decision for a bot in a party', a, true))
    local level = 'GetSpell = GetSpell or function() return { getLevel = function() return 1 end } end\n'
    assert(loadstring('local P = ...\nlocal BLU, SCROLL_LEVEL = 16, 18\n' .. level .. src:sub(a, b - 1)))(PB)
    function PB.scrollsOn() return PB.on end
end
local SETS = {}
BotSetBlueSpells = function(_, list) SETS[#SETS + 1] = table.concat(list, ','); return #list end
do
    local blu = character(BLUB, 'Blua', BLU)
    for id = 512, 520 do blu.learned[id] = true end
    local p = world({ blu })
    local st = {}
    PB.setBlue(blu, st)
    check(#SETS == 1 and select(2, SETS[1]:gsub(',', '')) >= 8, 'automatic: it picks from all it knows')
    squadBlueSetPut(p, 8, { 515, 513 })
    PB.setBlue(blu, st)
    check(#SETS == 2 and SETS[2] == '515,513', 'your set, in your order, at once and nothing added: ' .. tostring(SETS[2]))
    PB.setBlue(blu, st)
    st.bluSetAt = 0
    PB.setBlue(blu, st)
    check(#SETS == 2, 'set once, not every turn')
    squadBlueSetPut(p, 8, {})
    PB.setBlue(blu, st)
    check(#SETS == 3 and SETS[3] == '', 'your own empty set: nothing set')
    PLAYER, st.bluSetAt = nil, 0
    PB.setBlue(blu, st)
    check(#SETS == 3, 'its owner not in the world: what is set stays')
    PLAYER = p
    squadBlueSetPut(p, 8, nil)
    PB.setBlue(blu, st)
    check(#SETS == 4 and SETS[4] == SETS[1], 'automatic again')
    local guest = character(INVITED, 'Guest', BLU)
    guest.learned = blu.learned
    PB.setBlue(guest, {})
    check(#SETS == 5 and SETS[5] == SETS[1], 'an invited bot picks by itself, as before')
end

section('lockstyle')
do
    local war, guest = character(WARP, 'Wara', WAR), character(INVITED, 'Guest', WAR)
    local shown, worn = {}, 0
    function war:getEquipID() return worn end
    SquadBodyLook = function(bot, looks) shown[#shown + 1] = { bot:getID(), looks } end
    local p = world({ war, guest })
    local st = {}
    PB.setLook(war, st)
    check(#shown == 1 and next(shown[1][2]) == nil, 'no look chosen: it shows what it wears')
    PB.setLook(war, st)
    check(#shown == 1, 'not looked at every turn')
    squadLockstyleSet(p, 7, 5, 12345)
    squadLockstyleSet(p, 7, 1, 222)
    st.lookAt = 0
    PB.setLook(war, st)
    check(shown[2][2][5] == 12345 and shown[2][2][1] == 222, 'the look you chose is drawn')
    local info = GetSquadItemInfo
    GetSquadItemInfo = function(id) return { valid = true, skill = id == 222 and 0 or 2, shield = id == 222 and 3 or 0 } end
    worn, st.lookAt = 333, 0
    PB.setLook(war, st)
    check(shown[3][2][5] == 12345 and shown[3][2][1] == nil, 'a shield look is not drawn over a second weapon')
    GetSquadItemInfo, worn = info, 0
    xi.squad.bagGear = { on = function() return true end, stock = function() return { [222] = 1 } end }
    st.lookAt = 0
    PB.setLook(war, st)
    check(shown[4][2][1] == 222 and shown[4][2][5] == nil, 'bag gear: only what lies in its bag')
    xi.squad.bagGear = nil
    local said = run(p, 'lockstyle', '1', 'off')
    check(has(said, 'It changes in a moment') and not has(said, 'Dismiss'), 'off: ' .. said)
    said = run(p, 'lockstyle', '2', 'off')
    check(has(said, 'Dismiss and call them again'), 'a mate that is not out: as before')
    st.lookAt = 0
    PB.setLook(war, st)
    check(next(shown[5][2]) == nil, 'and it shows its gear again')
    PLAYER, st.lookAt = nil, 0
    PB.setLook(war, st)
    check(#shown == 5, 'its owner not in the world: it stays as it is')
    PLAYER = p
    PB.setLook(guest, {})
    check(#shown == 6 and shown[6][2] == nil, 'an invited bot shows what it wears')

    -- (2026-12-17, Discord Syfin) bots.lua asks for the look for every bot, not only inside the Blue Mage block: a WAR/NIN
    -- mate was never locked
    local h = assert(io.open(LUA_DIR .. '/bots.lua', 'rb'))
    local src = h:read('*a'):gsub('\r\n', '\n')
    h:close()
    local call = src:find('pcall(partyPlay.setLook, bot, st)', 1, true)
    local blu = src:find('\n    if partyPlay and (bot:getMainJob() == 16 or bot:getSubJob() == 16) then\n', 1, true)
    local bluEnd = blu and src:find('\n    end\n', blu + 1, true)
    check(call ~= nil and blu ~= nil and bluEnd ~= nil and (call < blu or call > bluEnd),
        'bots.lua: the look is asked for outside the Blue Mage block')
    check(select(2, src:gsub('partyPlay%.setLook, bot, st', '')) == 1, 'bots.lua: asked for in one place')
end

section('U13: blue magic learned for the squad')
do
    local blu, guest = character(BLUB, 'Blua', BLU), character(INVITED, 'Guest', BLU)
    local p = world({ blu, guest })
    local scrolls = true
    squadScrollsOn = function() return scrolls end
    SquadBlueSpellsOf = function() return { { spell = JET, name = 'jet_stream', level = 38 }, { spell = POLLEN, name = 'pollen', level = 1 }, { spell = SONG, name = 'sheep_song', level = 70 } } end
    SQUAD_BLUE_LEARN_CHANCE = 100
    PB.hookBlue(blu, {})
    blu.heard[2]({})
    check(W.unlocks[SQUAD_SPELL_KEY + JET] and #W.unlockCalls == 1 and blu.learned[JET], 'it learns for the whole squad (18+, its level), and knows it at once')
    check(has(p.printed[#p.printed], 'Blua learned the blue magic'), 'you are told: ' .. tostring(p.printed[#p.printed]))
    blu.heard[2]({})
    check(#W.unlockCalls == 1, 'not twice')
    W.unlocks, W.unlockCalls, blu.alive = {}, {}, false
    blu.heard[2]({})
    check(#W.unlockCalls == 0, 'not while it lies fallen')
    blu.alive, scrolls = true, false
    blu.heard[2]({})
    check(#W.unlockCalls == 0, 'spells from scrolls off: nothing to learn')
    scrolls = true
    PB.hookBlue(guest, {})
    guest.heard[2]({})
    check(#W.unlockCalls == 0 and guest.learned[JET], 'an invited bot learns for itself, as before')
    xi.v2.member.allOff, blu.learned = true, {}
    blu.heard[2]({})
    check(#W.unlockCalls == 0 and blu.learned[JET], 'the perk Spells off: for itself only')
    xi.v2.member.allOff = false
end

section('U6: Auto-attack')
do
    local GM = assert(loadfile(LUA_DIR .. '/gambits_member.lua'))()
    GM = type(GM) == 'table' and GM or require('modules/custom/lua/gambits_member')
    local war, guest = character(WARP, 'Wara', WAR), character(INVITED, 'Guest', 4)
    local p = world({ war, guest })
    local sw = {}
    BotAutoAttack = nil
    GM.autoAttack(war, p, false)
    BotAutoAttack = function(id, on) sw[id] = on end
    GM.autoAttack(war, p, false)
    check(sw[WARP] == false, 'a squad mate: off when the rule build says so (Off, or by its job)')
    GM.autoAttack(war, p, nil)
    check(sw[WARP] == true, 'and on again')
    GM.autoAttack(guest, p, false)
    check(sw[INVITED] == true, 'an invited Black Mage with no choice of yours fights as before')
    p.vars['SQUAD_AUTOATK_' .. GM.memberId(guest, p)] = 2
    GM.autoAttack(guest, p, false)
    check(sw[INVITED] == false, 'chosen Off: it stops')
    GM.autoAttack(p, p, false)
    check(sw[OWNER] == nil, 'never a player')
end

section('!squad camp opener <kind> <slot> (also found, E3)')
do
    local p = world({ character(WARP, 'Wara', WAR) })
    H.camps[OWNER] = { zone = 116, x = 0, y = 0, z = 0, puller = 0, pullerBot = WARP, state = 'idle' }
    run(p, 'camp', 'opener', 'ranged', '2')
    check(p.vars.SQUAD_PULLOPEN_8 == 1 and p.vars.SQUAD_PULLOPEN_2 == nil, 'slot 2 is the mate in slot 2 (its id 8)')
    run(p, 'camp', 'opener', 'spell', 'dia', '1')
    check(p.vars.SQUAD_PULLOPEN_7 == 2 and p.vars.SQUAD_PULLOPEN_1 == nil, 'a spell and a slot')
    run(p, 'camp', 'opener', 'provoke')
    check(p.vars.SQUAD_PULLOPEN_7 == 3, 'no slot: the current puller')
    check(has(run(p, 'camp', 'opener', 'ranged', '9'), 'no mate in that slot') and p.vars.SQUAD_PULLOPEN_9 == nil, 'an empty slot: said, nothing kept')
    H.camps[OWNER] = nil
end
end

io.write(string.format('\npassed %d, failed %d\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
]==]

local chunk, err = (loadstring or load)(prefix .. body, '=test_v2_mate_settings')
assert(chunk, err)
chunk()
