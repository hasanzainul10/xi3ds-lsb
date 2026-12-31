-- (2026-12-23, Discord Hasuko: "V2 ... disregards your hand-written personalities") A New squadmate (a character) says its
-- own lines as a Classic one did: the launcher's Squad tab > Greetings ("when called", "knocked out", "weapon skill"), else
-- the lines of its voice. Until now it spoke only at a level up.
-- Run on the real code: squad_recruits.lua whole (R.call, R.tick, R.greets, R.speaks, R.wsVoice, its fall), and squad.lua's
-- xi.squad.mateSpeaks with the functions it is built from, cut out of the file, on the real squad_dialogue.lua.
--   luajit test_squad_mate_speaks.lua <server root>
local SERVER = assert(arg[1], 'usage: test_squad_mate_speaks.lua <server root>')
package.path = string.format('%s/?.lua;%s', SERVER, package.path)
local passed, failed = 0, 0
local realPrint = print
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        realPrint('FAIL: ' .. label)
    end
end

local logs = {}
print = function(...)
    local parts = {}
    for i = 1, select('#', ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    logs[#logs + 1] = table.concat(parts, '\t')
end
local function logged(needle)
    for _, line in ipairs(logs) do
        if line:find(needle, 1, true) then return true end
    end

    return false
end

local clock = 1000000
os.time = function() return clock end

local STATE = string.format('%s/test_squad_mate_speaks_state.lua', os.getenv('TEMP') or os.getenv('TMP') or '.')
local function clean()
    for _, ending in ipairs({ '', '.bak', '.tmp' }) do os.remove(STATE .. ending) end
end
clean()

-- ---------------------------------------------------------------- the world: you, two New squadmates, a recruited bot player
-- Zelda's character got a letter (Zeldaa): her lines are said under the name on her card
local MATE, BODY, MATE2, BODY2, FREE = 7, 16000020, 8, 16000021, 16000030
local rows = {
    { id = MATE, slot = 1, name = 'Zelda', race = 6, face = 3, mjob = 5, sjob = 3, jobs = { [5] = { level = 30, exp = 0 } } },
    { id = MATE2, slot = 2, name = 'Ayame', race = 1, face = 1, mjob = 12, sjob = 1, jobs = { [12] = { level = 41, exp = 0 } } },
}
local online, people, party = {}, {}, {}
function GetSquad() return rows end
function BotIsBot(id) return id >= 16000000 end
function BotList()
    return { [BODY] = { online = online[BODY] == true }, [BODY2] = { online = online[BODY2] == true }, [FREE] = { online = online[FREE] == true } }
end
function BotLogout(id) online[id] = nil people[id] = nil return true end
function BotLeaveParty() end
function BotPlace() return true end
function GetPlayerByID(id) return people[id] end

Module = { new = function() return { addOverride = function() end } end }
for _, name in ipairs({ 'modules/module_utils', 'modules/custom/v2/member', 'modules/custom/v2/pace', 'modules/custom/v2/party' }) do
    package.preload[name] = function() return true end
end
package.preload['modules/custom/lua/squad_config'] = function() return { call_cooldown_min = 5 } end

local vars, locals = {}, {}
local you = { said = {} }
function you:getID() return 21 end
function you:getName() return 'You' end
function you:getCharVar(k) return vars[k] or 0 end
function you:setCharVar(k, v) vars[k] = v end
function you:getLocalVar(k) return locals[k] or 0 end
function you:setLocalVar(k, v) locals[k] = v end
function you:getZoneID() return 100 end
function you:getZoneName() return 'West Ronfaure' end
function you:getGMLevel() return 0 end
function you:isInMogHouse() return false end
function you:inMogHouse() return false end
function you:isAlive() return true end
function you:isEngaged() return false end
function you:hasEnmity() return false end
function you:getPos() return { x = 0, y = 0, z = 0, rot = 0 } end
function you:getParty() return party end
function you:getAlliance() return party end
function you:getPartyWithTrusts() return party end
function you:getObjType() return 1 end
function you:printToPlayer(text, channel, from) self.said[#self.said + 1] = { text = text, channel = channel, from = from } end
people[21] = you
party[1] = you

-- a squadmate's character: a new object at every log in (its local vars at 0, no listeners)
local function body(id, name)
    local b = { lv = {}, listeners = {}, dead = false, hp = 100, zone = 100 }
    function b:getID() return id end
    function b:getName() return name end
    function b:getObjType() return 1 end
    function b:isDead() return self.dead end
    function b:isAlive() return not self.dead end
    function b:getHP() return self.dead and 0 or self.hp end
    function b:isEngaged() return false end
    function b:getZoneID() return self.zone end
    function b:getPos() return { x = 1, y = 0, z = 1, rot = 0 } end
    function b:getPartyLeader() return nil end
    function b:getLocalVar(k) return self.lv[k] or 0 end
    function b:setLocalVar(k, v) self.lv[k] = v end
    function b:getCharVar() return 0 end
    function b:setCharVar() end
    function b:addListener(event, name, fn) self.listeners[name] = { event = event, fn = fn } end
    function b:removeListener(name) self.listeners[name] = nil end
    return b
end
function BotLogin(id)
    online[id] = true
    people[id] = body(id, id == BODY and 'Zeldaa' or (id == BODY2 and 'Ayame' or 'Humef'))
    return true
end
function BotJoinParty(id)
    party[#party + 1] = people[id]
    return true
end
local function leaveParty(id)
    for i = #party, 1, -1 do
        if party[i] ~= you and party[i]:getID() == id then table.remove(party, i) end
    end
end

-- what the squad is asked to say (squad.lua xi.squad.mateSpeaks; its own test is the second half of this file)
local spoken, speaksOk = {}, true
local function mateSpeaks(player, name, event, row)
    if not speaksOk then error('boom') end
    spoken[#spoken + 1] = { player = player, name = name, event = event, row = row }
    return true
end
local function last() return spoken[#spoken] or {} end

xi = {
    msg = { channel = { SYSTEM_3 = 29 } },
    recruits = { STATE_PATH = STATE },
    squad = { MAX_SLOTS = 18, alliancesOn = function() return false end, plansOn = function() return false end, fallenWait = function() return nil end,
              mateSpeaks = mateSpeaks },
    settings = { main = {}, map = {} }, objType = { PC = 1, TRUST = 4 }, zoneMisc = {}, zone = {},
    v2 = { member = { perk = function() return false end }, pace = { beside = function() return 1, 0, 1 end } },
}
function GetServerVariable(key) return key == xi.recruits.IMPORTED_VAR and 1 or 0 end

dofile(SERVER .. '/modules/custom/tests/squad_body_fixture.lua')
assert(loadfile(string.format('%s/modules/custom/lua/squad_recruits.lua', SERVER)))()
local R = xi.recruits
R.newBodies = function() return true end
R.sync = function() return false end -- (its level cap, weapon skills and record: not this test's subject)
local state = R.loadState()
local function entry(mate, charName)
    return { owner = 21, at = 1, out = 0, name = charName or mate.name, mj = mate.mjob, ml = 30, sj = 1, sl = 15, ws = {}, mate = mate.id, built = 1, off = 0,
             snap = '', rec = 1, mn = mate.name, lk = mate.race * 256 + mate.face, seen = clock, on = 'You' }
end
state[BODY], state[BODY2] = entry(rows[1], 'Zeldaa'), entry(rows[2])
state[FREE] = { owner = 21, at = 2, out = 0, name = 'Humef', mj = 1, ml = 30, sj = 0, sl = 0, ws = {}, mate = 0, built = 1, off = 0, snap = '', rec = 0, mn = '', lk = 257,
                seen = clock, on = 'You', g = 1 }
local function pass(n)
    for _ = 1, n or 1 do
        clock = clock + 10
        R.tick(clock)
    end
end

-- ================================================================= 1. squad_recruits.lua
-- ---------------------------------------------------------------- R.speaks: who, under which name, with what
check(R.speaks(you, state[BODY], 'spawn', {}) == true, 'a squadmate\'s line is asked of the squad')
check(last().player == you and last().name == 'Zelda' and last().event == 'spawn', '... under the name on her card (her character is Zeldaa)')
check(type(last().row) == 'table' and last().row.id == MATE and last().row.race == 6, '... with her card when she was called (race, job, level: the dialogue pack)')
R.speaks(you, state[BODY2], 'death')
check(last().name == 'Ayame' and last().event == 'death' and last().row == nil, 'a fall and a weapon skill need no card')
local n = #spoken
check(R.speaks(you, state[FREE], 'spawn', {}) == false and #spoken == n, 'a recruited bot player has no such lines')
xi.squad.mateSpeaks = nil
check(R.speaks(you, state[BODY], 'spawn', {}) == false, 'an older squad.lua (no such service): nothing, no error')
xi.squad.mateSpeaks = mateSpeaks
speaksOk = false
check(R.speaks(you, state[BODY], 'spawn', {}) == false and logged('[recruits] Zeldaa: its line (spawn)'), 'an error in the squad\'s part is logged, never thrown')
speaksOk = true

-- ---------------------------------------------------------------- R.greets: once it is there
local zelda = body(BODY, 'Zeldaa')
spoken = {}
check(R.greets(zelda, you, state[BODY], {}, clock, {}) == false and #spoken == 0, 'not called by its player: no line')
local r = { hello = clock }
zelda.dead = true
check(R.greets(zelda, you, state[BODY], r, clock + 5, {}) == false and r.hello == clock and #spoken == 0, 'called while it lies fallen: not yet')
zelda.dead, zelda.zone = false, 105
check(R.greets(zelda, you, state[BODY], r, clock + 20, {}) == false and r.hello == clock and #spoken == 0, 'on its way from its Home Point: not yet')
zelda.zone = 100
check(R.greets(zelda, you, state[BODY], r, clock + 30, {}) == true and #spoken == 1 and last().event == 'spawn' and last().name == 'Zelda', 'it stands beside its player: its "when called" line')
check(r.hello == nil and R.greets(zelda, you, state[BODY], r, clock + 31, {}) == false and #spoken == 1, '... once')
r = { hello = clock }
check(R.greets(zelda, you, state[BODY], r, clock + R.HELLO_S + 1, {}) == false and r.hello == nil and #spoken == 1, 'it took too long to come: no line for a call long past')

-- ---------------------------------------------------------------- the call, the join, a weapon skill, a fall (R.call, R.tick)
spoken, logs = {}, {}
check(R.call(you, 'Zeldaa', true) == true, 'you call Zelda')
pass(4)
check(online[BODY] == true and #party == 2, 'she logs in and joins your party')
check(#spoken == 1 and last().event == 'spawn' and last().name == 'Zelda' and last().row ~= nil and last().row.id == MATE, 'as she joins she says her "when called" line')
pass(3)
check(#spoken == 1, '... once, not at every look')
local zeldaBody = people[BODY]
local hook = zeldaBody.listeners[R.WS_VOICE]
check(hook ~= nil and hook.event == 'WEAPONSKILL_USE' and zeldaBody:getLocalVar(R.WS_VOICE) == 1, 'with you, her character listens for her own weapon skills')
zeldaBody.listeners[R.WS_VOICE] = nil
pass(2)
check(zeldaBody.listeners[R.WS_VOICE] == nil, '... set once per character, not at every look')
zeldaBody.listeners[R.WS_VOICE] = hook
hook.fn(zeldaBody)
check(#spoken == 2 and last().event == 'weaponskill' and last().name == 'Zelda', 'her weapon skill: the squad is asked for her weapon skill line')
zeldaBody.zone = 105
hook.fn(zeldaBody)
check(#spoken == 2, '... not while she is in another area')
zeldaBody.zone = 100
leaveParty(BODY)
hook.fn(zeldaBody)
check(#spoken == 2, '... not while she is out of your party')
party[#party + 1] = zeldaBody
state[BODY].out = 0
hook.fn(zeldaBody)
check(#spoken == 2, '... not once she is dismissed')
state[BODY].out = 1
check(not logged('its line ('), 'no error on the way')

-- she falls beside you
zeldaBody.dead = true
pass(1)
check(#spoken == 3 and last().event == 'death' and last().name == 'Zelda', 'she falls beside you: her "knocked out" line')
pass(3)
check(#spoken == 3, '... once per fall')
zeldaBody.dead = false
pass(1)
zeldaBody.dead = true
pass(1)
check(#spoken == 4 and last().event == 'death', 'up again and down again: a new fall, a new line')

-- called from another area, she travels longer than the line waits (R.HELLO_S): she still says it when she is there
local T = require('modules/custom/lua/call_timer')
local realBotVar, back = T.botVar, clock + 3 * R.HELLO_S
T.botVar = function(id, name)
    if id == BODY and name == T.BOT_BACK then
        return back
    end

    return realBotVar(id, name)
end
zeldaBody.dead = false
pass(1)
R.call(you, 'Zeldaa', false) -- (dismissed and called: a new call)
state[BODY].out = 0
leaveParty(BODY)
pass(3)
spoken = {}
check(R.call(you, 'Zeldaa', true) == true, 'called again, from another area')
back = clock + 3 * R.HELLO_S
while clock < back do
    if people[BODY] then
        people[BODY].zone = 105
    end

    pass(1)
end

check(#spoken == 0, '... on her way: not yet')
people[BODY].zone = 100
pass(4)
check(#spoken == 1 and last().event == 'spawn', '... there after a long trip: her "when called" line')
T.botVar = realBotVar
zeldaBody = people[BODY]

-- the pieces of a fall on their own (R.noteFall)
local ayame = body(BODY2, 'Ayame')
ayame.dead = true
ayame.zone = 105
spoken = {}
R.noteFall(ayame, you, state[BODY2], {})
check(#spoken == 0, 'a fall in another area: no line')
ayame.zone = 100
ayame.lv[T.DEAD_IN] = 1
R.noteFall(ayame, you, state[BODY2], {})
check(#spoken == 0, 'it logged in dead (the fall it logged out with): no line')
ayame.lv[T.DEAD_IN] = 0
R.noteFall(ayame, you, state[BODY2], {})
check(#spoken == 1 and last().name == 'Ayame' and last().event == 'death', 'a fall beside you: its line')
local hume = body(FREE, 'Humef')
hume.dead = true
R.noteFall(hume, you, state[FREE], {})
check(#spoken == 1, 'a recruited bot player: none')

-- the game brings one back (a town's edge, off a mount): no greeting
spoken = {}
state[BODY2].out = 0
vars['SQUAD_FELL_' .. MATE2] = nil -- (the fall above was this file's own: no wait)
check(R.call(you, 'Ayame', false) == true, 'the game brings Ayame back (not your call)')
pass(4)
check(online[BODY2] == true and #spoken == 0, '... she comes without a line')
local ayameBody = people[BODY2]
check(ayameBody ~= nil and ayameBody.listeners[R.WS_VOICE] ~= nil, '... and listens for her weapon skills like any squadmate with you')
-- a new character object (a change of area): the listener is set again
ayameBody.lv, ayameBody.listeners = {}, {}
pass(1)
check(ayameBody.listeners[R.WS_VOICE] ~= nil, 'after a change of area (a new character object) it is set again')

-- ================================================================= 2. squad.lua: what is said
local f = assert(io.open(string.format('%s/modules/custom/lua/squad.lua', SERVER), 'rb'))
local squad = f:read('*a'):gsub('\r\n', '\n')
f:close()
local function cut(from, to)
    local a = assert(squad:find(from, 1, true), 'squad.lua: not found: ' .. from)
    local _, b = squad:find(to or '\nend\n', a, true)
    assert(b, 'squad.lua: no end after: ' .. from)
    return (squad:sub(a, b))
end

local dialogue = require('modules/custom/lua/squad_dialogue')
check(type(dialogue.pickLine) == 'function' and type(dialogue.voices) == 'table', 'the real squad_dialogue.lua is loaded')
local quiet = false
xi.squad.quiet = function() return quiet end
local code = string.format([[
local dialogue = require('modules/custom/lua/squad_dialogue')
local fallbackLines = {}
%s
%s
%s
%s
%s
%s
return true]], cut('local jobTitles =', '\n}\n'), cut('local function jobLevel(mate, job)'), cut('local function voiceFor(name)'),
    cut('function squadPartyEcho(player, text, channel, name)'), cut('local function speak(player, name, event, vars)'),
    cut('xi.squad.WS_SHOUT_GAP = 8', '\n    return false\nend\n'))
assert(loadstring(code, 'squad.lua pieces'))()
local speaks = xi.squad.mateSpeaks
check(type(speaks) == 'function' and speaks ~= mateSpeaks, 'squad.lua offers xi.squad.mateSpeaks')

-- a co-op guest in your party hears the squad too; a bot player does not
local guest = { said = {} }
function guest:getID() return 22 end
function guest:getObjType() return 1 end
function guest:getCharVar() return 0 end
function guest:printToPlayer(text, channel, from) self.said[#self.said + 1] = { text = text, channel = channel, from = from } end
party = { you, guest, zeldaBody }
local roll, wsRoll = 0.9, 1
local realRandom = math.random
math.random = function(a, b)
    if a == nil then return roll end
    if a == 100 and b == nil then return wsRoll end
    return 1
end
local function heard() return you.said[#you.said] or {} end
local function reset() you.said, guest.said, locals = {}, {}, {} end
local own = { spawn = { 'So this is {zone}. Stay close, {master}.' }, death = { 'Hold the line... without me.' }, weaponskill = { 'Down.' } }
local packCalls, packSays, packLine = {}, false, nil
local saved = { byName = dialogue.linesByName, spawn = dialogue.speakOnSpawn, death = dialogue.speakOnDeath, ws = dialogue.wsShoutChance }
xi.squad.pack = {
    onCall = function(player, trust, name, race, job, level)
        packCalls[#packCalls + 1] = { player = player, trust = trust, name = name, race = race, job = job, level = level }
        if packSays then player:printToPlayer('Well met.', 4, name) end
        return packSays
    end,
    line = function(tag, name) return packLine and (tag .. ' for ' .. name) or nil end,
}

-- "when called"
dialogue.linesByName = { Zelda = own }
reset()
check(speaks(you, 'Zelda', 'spawn', rows[1]) == true and #you.said == 1, 'when called: she speaks')
check(heard().text == 'So this is West Ronfaure. Stay close, You.' and heard().channel == 4 and heard().from == 'Zelda', '... her own line from the launcher, in party chat, under her name: ' .. tostring(heard().text))
check(#guest.said == 1 and guest.said[1].text == heard().text and guest.said[1].from == 'Zelda', '... and a co-op guest in the party hears it too')
check(#packCalls == 0, '... a mate with lines of her own never says a pack line instead')
dialogue.linesByName = {}
reset()
check(speaks(you, 'Ayame', 'spawn', rows[2]) == true and #packCalls == 1, 'no lines of her own: the dialogue pack is asked first')
check(packCalls[1].name == 'Ayame' and packCalls[1].race == 1 and packCalls[1].job == 12 and packCalls[1].level == 41 and packCalls[1].trust == nil, '... with her race, job and level')
local voice = false
for _, lines in pairs(dialogue.voices) do
    for _, line in ipairs(lines.spawn or {}) do
        if (line:gsub('{master}', 'You')) == heard().text then voice = true end
    end
end
check(#you.said == 1 and voice and heard().from == 'Ayame', '... it has nothing: a "when called" line of her voice: ' .. tostring(heard().text))
packSays = true
reset()
speaks(you, 'Ayame', 'spawn', rows[2])
check(#you.said == 1 and heard().text == 'Well met.', '... it says a line: that one, and no second')
packSays, packCalls = false, {}
reset()
check(speaks(you, 'Ayame', 'spawn', nil) == true and #packCalls == 0 and #you.said == 1, 'no card at hand: a line of her voice, the pack is not asked')
dialogue.speakOnSpawn = false
reset()
check(speaks(you, 'Ayame', 'spawn', rows[2]) == false and #you.said == 0, 'squad_dialogue.lua speakOnSpawn off: nothing')
dialogue.speakOnSpawn = true

-- "knocked out"
dialogue.linesByName = { Zelda = own }
reset()
check(speaks(you, 'Zelda', 'death') == true and heard().text == 'Hold the line... without me.' and heard().from == 'Zelda', 'knocked out: her own line')
packLine, roll = true, 0.2
reset()
speaks(you, 'Zelda', 'death')
check(#you.said == 1 and heard().text == 's.down for Zelda' and #guest.said == 1, '... three times in ten a line of the dialogue pack')
roll = 0.5
reset()
speaks(you, 'Zelda', 'death')
check(heard().text == 'Hold the line... without me.', '... else her own')
packLine, roll = nil, 0.2
reset()
speaks(you, 'Zelda', 'death')
check(heard().text == 'Hold the line... without me.', '... and her own when the pack has none')
dialogue.speakOnDeath = false
reset()
check(speaks(you, 'Zelda', 'death') == false and #you.said == 0, 'speakOnDeath off: nothing')
dialogue.speakOnDeath = true

-- "weapon skill"
dialogue.wsShoutChance = 20
wsRoll = 21
reset()
check(speaks(you, 'Zelda', 'weaponskill') == false and #you.said == 0, 'weapon skill: most of the time nothing (the chance in squad_dialogue.lua)')
wsRoll = 20
check(speaks(you, 'Zelda', 'weaponskill') == true and heard().text == 'Down.' and heard().from == 'Zelda', '... one time in five her weapon skill line')
check(speaks(you, 'Ayame', 'weaponskill') == false and #you.said == 1, '... and no second one from the squad for a few seconds (an alliance has 17 of them)')
clock = clock + xi.squad.WS_SHOUT_GAP
check(speaks(you, 'Ayame', 'weaponskill') == true and #you.said == 2 and heard().from == 'Ayame', '... then the next')
dialogue.wsShoutChance = 0
clock = clock + 60
check(speaks(you, 'Zelda', 'weaponskill') == false, 'wsShoutChance 0: never')
dialogue.wsShoutChance = 20

-- the world rule "No squad or bot chatter", and what is not a line
quiet = true
reset()
check(speaks(you, 'Zelda', 'spawn', rows[1]) == false and speaks(you, 'Zelda', 'death') == false and speaks(you, 'Zelda', 'weaponskill') == false and #you.said == 0,
    '"No squad or bot chatter": no line of any kind')
quiet = false
check(speaks(you, 'Zelda', 'dance') == false and speaks(you, '', 'spawn') == false and speaks(nil, 'Zelda', 'spawn') == false, 'an unknown event, no name, no player: nothing')

-- the whole way: squad_recruits.lua asks, squad.lua says
reset()
clock = clock + 60
check(R.speaks(you, state[BODY], 'spawn', {}) == true and heard().from == 'Zelda' and heard().text == 'So this is West Ronfaure. Stay close, You.',
    'the whole way: called, she greets you with her own words under her own name')

-- where squad_recruits.lua asks (read as text: R.tick ran these above)
local rf = assert(io.open(string.format('%s/modules/custom/lua/squad_recruits.lua', SERVER), 'rb'))
local recruits = rf:read('*a'):gsub('\r\n', '\n')
rf:close()
check(recruits:find('hello = timed and os.time() or nil', 1, true) ~= nil, 'R.call notes a call by the player (timed), not one the game makes')
local v1 = false
do
    local open = false
    for line in (squad .. '\n'):gmatch('(.-)\n') do
        if line:match('^%-%- V1 BEGIN') then open = true elseif line:match('^%-%- V1 END') then open = false end
        if line:match('^xi%.squad%.mateSpeaks%s*=') then v1 = open end
    end
end
check(v1 == false, 'xi.squad.mateSpeaks is outside the closed V1 blocks')

math.random = realRandom
dialogue.linesByName, dialogue.speakOnSpawn, dialogue.speakOnDeath, dialogue.wsShoutChance = saved.byName, saved.spawn, saved.death, saved.ws
clean()
realPrint(string.format('test_squad_mate_speaks: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
