-- (2026-12-14, the owner's client test) A job asked in chat of a squadmate on a body changes its squad record, so the
-- change stays: bot_job_request.lua changed only the character, and the record put the old jobs back 21 seconds later.
-- A plain bot (no record) changes on its character and gets its own jobs back afterwards, as before. In party chat a
-- job line for a squadmate on a body is answered by job talk, the code that changes the job, and not also by the squad
-- chat (squad.lua xi.squad.onPartyChat, which declined in character while the job was changed).
-- The real bot_job_request.lua and bots_live_jobtalk.lua are loaded; the squad record, !squad job / !squad sub, the
-- body's build from the record (squad_recruits.lua R.rebuild) and xi.v2.member are stand-ins.
--   luajit test_bots_job_request_record.lua <server root>
local SERVER = assert(arg[1], 'usage: test_bots_job_request_record.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local logs = {}
print = function(s) logs[#logs + 1] = tostring(s) end

local WAR, MNK, THF, PLD = 1, 2, 6, 7

xi = {
    objType = { PC = 1 },
    job = { WAR = 1, MNK = 2, WHM = 3, BLM = 4, RDM = 5, THF = 6, PLD = 7, DRK = 8, BST = 9, BRD = 10, RNG = 11, SAM = 12,
        NIN = 13, DRG = 14, SMN = 15, BLU = 16, COR = 17, PUP = 18 },
    msg = { channel = { SYSTEM_3 = 29 } },
    zoneType = { CITY = 1 },
    zoneMisc = nil,
    bots = {},
    v2 = {},
    module = { registerCommand = function() end },
}

-- the world: an owner (Zelko), its squadmate Grunug on a body, a plain bot Ayame, and a stranger player
local players, byName = {}, {}
local function newPlayer(id, name)
    local p = { id = id, name = name, unlocked = {}, told = {} }
    p.getID = function() return id end
    p.getName = function() return name end
    p.getMainLvl = function() return 30 end
    p.printToPlayer = function(_, text) p.told[#p.told + 1] = text end
    p.getParty = function() return p.party or {} end
    p.getAlliance = function() return p.party or {} end
    p.getObjType = function() return 1 end
    p.getZoneID = function() return 230 end
    players[id], byName[name] = p, p
    return p
end

local function newBot(id, name, main, sub, levels)
    local b = { id = id, name = name, main = main, sub = sub, levels = levels, vars = {}, said = {} }
    b.getID = function() return id end
    b.getName = function() return name end
    b.getMainJob = function() return b.main end
    b.getSubJob = function() return b.sub end
    b.getMainLvl = function() return b.levels[b.main] or 1 end
    b.getSubLvl = function() return b.sub ~= 0 and math.min(b.levels[b.sub] or 1, math.floor((b.levels[b.main] or 1) / 2)) or 0 end
    b.getJobLevel = function(_, job) return b.levels[job] or 0 end
    b.hasJob = function(_, job) return job == 0 or (b.levels[job] or 0) > 0 end
    b.changeJob = function(_, job) b.main = job end
    b.changesJob = function(_, job) b.sub = job end
    b.getCharVar = function(_, k) return b.vars[k] or 0 end
    b.setCharVar = function(_, k, v) b.vars[k] = (v ~= 0) and v or nil end
    b.isEngaged = function() return false end
    b.isDead = function() return false end
    b.getBattlefield = function() return nil end
    b.getParty = function() return b.party or {} end
    b.getObjType = function() return 1 end
    b.getZone = function() return { getTypeMask = function() return 1 end, getName = function() return 'Bastok_Markets' end } end
    b.getZoneID = function() return 230 end
    b.getGil = function() return 0 end
    b.getEquipID = function() return 0 end
    players[id], byName[name] = b, b
    return b
end

local owner = newPlayer(1, 'Zelko')
local stranger = newPlayer(2, 'Secunda')
local grunug = newBot(16000100, 'Grunug', THF, WAR, { [WAR] = 22, [MNK] = 1, [THF] = 12, [3] = 1, [4] = 1, [5] = 1 })
local ayame = newBot(16000200, 'Ayame', WAR, MNK, { [WAR] = 40, [MNK] = 20, [THF] = 15, [3] = 1, [4] = 1, [5] = 1 })
owner.party = { owner, grunug }
grunug.party = owner.party
ayame.party = { ayame }
GetPlayerByID = function(id) return players[id] end
GetPlayerByName = function(name) return byName[name] end
BotIsBot = function(id) return id >= 16000000 end
BotList = function()
    return { [grunug.id] = { name = 'Grunug', online = true }, [ayame.id] = { name = 'Ayame', online = true } }
end

-- the squad record of Grunug (mate 5 in slot 3), and !squad job / !squad sub as squad.lua decides them: a starting job
-- always, an advanced job only once its owner unlocked it; a sub that is the main is refused
local mate = { id = 5, slot = 3, name = 'Grunug', mjob = THF, sjob = WAR, jobs = { [THF] = { level = 12, exp = 0 }, [WAR] = { level = 22, exp = 0 } } }
local commands = {}
function GetSquad(charid)
    if charid ~= 1 then
        return {}
    end

    return { { id = mate.id, slot = mate.slot, name = mate.name, mjob = mate.mjob, sjob = mate.sjob, jobs = mate.jobs } }
end

local rebuilds = 0
local function squadCommand(player, action, slot, job)
    commands[#commands + 1] = string.format('%s %s %s', action, tostring(slot), tostring(job))
    local id = xi.job[string.upper(tostring(job))] or 0
    if slot ~= mate.slot then
        return
    end

    if action == 'job' then
        if id > 6 and not player.unlocked[id] then
            player:printToPlayer('PLD is an advanced job that Zelko has not unlocked yet.')
            return
        end

        mate.mjob = id
        if mate.sjob == id then
            mate.sjob = 0
        end
    elseif action == 'sub' then
        if id == mate.mjob or (id > 6 and not player.unlocked[id]) then
            return
        end

        mate.sjob = id
    end
end
xi.squad = { command = squadCommand, alliancesOn = function() return true end } -- (2026-12-15: alliances switched on)
xi.recruits = {
    rebuild = function(bot)
        rebuilds = rebuilds + 1
        if bot == grunug then
            bot.main, bot.sub = mate.mjob, mate.sjob
        end

        return true
    end,
}
-- xi.v2.member: Grunug's jobs are its owner's to choose; Ayame chooses its own
xi.v2.member = {
    cardOf = function(e)
        if e == grunug then
            return mate.id, owner.id
        end

        return nil
    end,
    control = function(e, what)
        return (what == 'job' and e == grunug) and 'owner' or 'self'
    end,
}

-- what bot_job_request.lua and bots_live_jobtalk.lua require
local jobsNext = 0
package.preload['modules/module_utils'] = function() return true end
package.preload['modules/custom/lua/bots_jobs'] = function()
    return { next = function() jobsNext = jobsNext + 1 return nil end }
end
package.preload['modules/custom/lua/bots_gear'] = function() return { equipOwned = function() end } end
package.preload['modules/custom/lua/bots_craft'] = function() return {} end
package.preload['modules/custom/lua/bots_chat'] = function() return {} end
package.preload['modules/custom/lua/bots_friends'] = function() return {} end
package.preload['modules/custom/v2/party'] = function() return true end
-- (the shared party services: !squad, and whether it would take a job, as squad.lua xi.squad.jobAllowed)
xi.v2.party = { command = squadCommand, alliancesOn = function() return true end, jobAllowed = function(player, m, job, which)
    if job > 6 and not player.unlocked[job] and job ~= m.mjob and not (which == 'sub' and job == m.sjob) then
        return string.format('%s has not unlocked %s yet', player:getName(), job == PLD and 'PLD' or tostring(job))
    end

    return nil
end }
local L = { FEATURES = {}, logged = {} }
L.mode = function() return 'on' end
L.log = function(_, text) L.logged[#L.logged + 1] = text end
L.extend = function(tbl, name, _, fn)
    local old = tbl[name] or function() end
    tbl[name] = function(...)
        return fn(old, ...)
    end
end
package.preload['modules/custom/lua/bots_live'] = function() return L end
xi.botsLive = L

-- the bot hooks as bots.lua leaves them: a line that reaches its party line handler unanswered is party talk
-- (xi.bots.untaken, cut out of bots.lua with xi.bots.lineTaken)
local partyOrders, squadChats = 0, {}
xi.bots.onTell = function() end
xi.bots.onTick = function() end
xi.bots.partyOrder = function(player, text)
    partyOrders = partyOrders + 1
    xi.bots.untaken(player, text)
end
do
    local f = assert(io.open(string.format('%s/modules/custom/lua/bots.lua', SERVER), 'rb'))
    local src = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local a = assert(src:find('xi%.bots%.TALK_SECONDS ='))
    local _, b = src:find('xi%.bots%.lineTaken = function.-\nend\n', a)
    assert((loadstring or load)(src:sub(a, b)))()
end

-- a party line as the server hands it on: to the squad chat (squad.lua xi.squad.onPartyChat), then to the bots; the squad
-- chat waits a moment and answers only a line the bots' code did not take (xi.bots.lineTaken)
local function partyLine(player, text)
    xi.bots.partyOrder(player, text)
    if not xi.bots.lineTaken(player, text) then
        squadChats[#squadChats + 1] = text
    end
end

local function load(rel)
    local chunk = assert(loadfile(string.format('%s/%s', SERVER, rel)))
    return chunk()
end
load('modules/custom/lua/bot_job_request.lua')
local jobTick = xi.bots.onTick
local api = xi.botJob
check(type(api) == 'table' and type(api.request) == 'function', 'bot_job_request.lua gives xi.botJob')

-- ------------------------------------------------------------ 1. a plain bot: on its character, held, then given back
local ok, code = api.request(owner, ayame, THF, WAR)
check(ok and code == 'done' and ayame.main == THF and ayame.sub == WAR, 'a plain bot changes on its character (THF/WAR)')
check(api.isHeld(ayame) and ayame.vars['[BotJob]PrevMain'] == WAR and ayame.vars['[BotJob]PrevSub'] == MNK, 'it holds the job, its own jobs noted')
check(#commands == 0 and rebuilds == 0, 'no squad record is touched for a plain bot')
ayame.vars['[BotJob]LastAt'] = 0
local okR, codeR = api.release(ayame, owner)
check(okR and codeR == 'done' and ayame.main == WAR and ayame.sub == MNK and not api.isHeld(ayame), 'released: back on its own WAR/MNK')

-- ------------------------------------------------------------ 2. a squadmate on a body: the record changes, and stays
ok, code = api.request(owner, grunug, WAR, MNK)
check(ok and code == 'done', string.format('the squadmate agrees (%s)', tostring(code)))
check(mate.mjob == WAR and mate.sjob == MNK, string.format('its squad record says WAR/MNK (%d/%d)', mate.mjob, mate.sjob))
check(grunug.main == WAR and grunug.sub == MNK and rebuilds == 1, 'its body is built from the record at once')
check(commands[1] == 'job 3 WAR' and commands[2] == 'sub 3 MNK', 'by !squad job and !squad sub on its slot')
check(not api.isHeld(grunug) and grunug.vars['[BotJob]PrevMain'] == nil, 'no hold: nothing to give back')
-- (the record's own pass would build the body from the record again: it agrees, so nothing changes back)
xi.recruits.rebuild(grunug)
check(grunug.main == WAR and grunug.sub == MNK, 'the record\'s next pass leaves it on WAR/MNK')

-- no sub job asked, and its sub is the new main: its old main becomes the sub (as for a bot)
grunug.vars['[BotJob]LastAt'] = 0
ok, code = api.request(owner, grunug, MNK, nil)
check(ok and mate.mjob == MNK and mate.sjob == WAR and grunug.main == MNK and grunug.sub == WAR, 'MNK asked: MNK/WAR in the record and on the body')

-- a job its record can't take: refused with a line, nothing changes
local before = #owner.told
local lines
ok, code, lines = api.request(owner, grunug, PLD, nil)
-- (2026-12-14) checked before anything changes: no command runs, the reason is in the member's answer
check(not ok and code == 'locked' and mate.mjob == MNK and grunug.main == MNK, 'PLD (not unlocked): refused, record and body stay MNK')
check(lines and lines[1] and lines[1]:find('Zelko has not unlocked PLD yet', 1, true) ~= nil, 'the refusal says why: ' .. tostring(lines and lines[1]))
check(#owner.told == before, 'and no !squad line was run for it')

-- another player can't change it
ok, code = api.request(stranger, grunug, WAR, nil)
check(not ok and code == 'notowner' and mate.mjob == MNK, 'another player is refused: its jobs are its owner\'s')

-- a hold left on the body from before is dropped, never given back over the record
grunug.vars['[BotJob]Holder'] = owner.id
grunug.vars['[BotJob]PrevMain'] = THF
check(api.isHeld(grunug) == false and grunug.vars['[BotJob]Holder'] == nil and grunug.vars['[BotJob]PrevMain'] == nil,
    'an old hold on a squadmate is cleared, not restored')
local _, relCode = api.release(grunug, owner)
check(relCode == 'notheld' and grunug.main == MNK, 'release: nothing held, it stays MNK')

-- ------------------------------------------------------------ 3. party chat: one answer, from job talk
load('modules/custom/lua/bots_live_jobtalk.lua')
check(L.jobtalkInstalled == true, 'job talk is installed')
grunug.vars['[BotJob]LastAt'] = 0
partyLine(owner, 'grunug go war/mnk')
check(#squadChats == 0, 'the squad chat leaves "grunug go war/mnk" alone')
check(mate.mjob == WAR and mate.sjob == MNK and grunug.main == WAR and grunug.sub == MNK, 'job talk changed the record and the body to WAR/MNK')
partyLine(owner, 'grunug how are you today')
check(#squadChats == 1, 'a line that is no job request still goes to the squad chat')
-- a plain bot in the party: job talk answers its job line too, so the squad chat does not (one answer, 2026-12-14)
owner.party = { owner, ayame }
ayame.party = owner.party
ayame.vars['[BotJob]LastAt'] = 0
partyLine(owner, 'ayame go thf/war')
check(#squadChats == 1, 'a job line job talk answered for a plain bot: no second answer from the squad chat')

-- the support job alone, by chat ("grunug sub thf"): only the record's sub changes
owner.party = { owner, grunug }
grunug.party = owner.party
grunug.vars['[BotJob]LastAt'] = 0
partyLine(owner, 'grunug sub thf')
check(mate.mjob == WAR and mate.sjob == THF and grunug.main == WAR and grunug.sub == THF, string.format('"grunug sub thf": WAR/THF in the record and on the body (%d/%d)', mate.sjob, grunug.sub))
check(#squadChats == 1, 'the squad chat leaves the sub job line alone too')
-- the main job alone ("grunug go mnk"): its sub stays
grunug.vars['[BotJob]LastAt'] = 0
xi.bots.partyOrder(owner, 'grunug go mnk')
check(mate.mjob == MNK and mate.sjob == THF and grunug.main == MNK and grunug.sub == THF, '"grunug go mnk": MNK/THF, its sub kept')

-- both directions with the Squads menu (!squad job / sub on its slot, then the record's pass builds the body)
squadCommand(owner, 'job', 3, 'WAR')
squadCommand(owner, 'sub', 3, 'MNK')
xi.recruits.rebuild(grunug)
grunug.vars['[BotJob]LastAt'] = 0
local nCommands = #commands
ok, code = api.request(owner, grunug, WAR, MNK)
check(not ok and code == 'already' and #commands == nCommands, 'after the menu made it WAR/MNK, the chat path sees WAR/MNK: "already"')
ok, code = api.request(owner, grunug, THF, WAR)
check(ok and GetSquad(1)[1].mjob == THF and GetSquad(1)[1].sjob == WAR, 'after a chat change the record the menu reads says THF/WAR')

-- in the field: a squadmate is not sent to town (its record changes there and its body follows), a plain bot still is
local field = function() return { getTypeMask = function() return 0 end, getName = function() return 'North_Gustaberg' end } end
grunug.getZone, ayame.getZone = field, field
check(api.needsTrip(owner, grunug) == false, 'in the field a squadmate needs no trip to town')
owner.party = { owner, ayame }
ayame.party = owner.party
check(api.needsTrip(owner, ayame) == true, 'in the field a plain bot in your party still goes to town to change')
owner.party = { owner, grunug }
grunug.party = owner.party
grunug.vars['[BotJob]LastAt'] = 0
xi.bots.partyOrder(owner, 'grunug go mnk/war')
check(mate.mjob == MNK and mate.sjob == WAR and grunug.main == MNK and grunug.sub == WAR, 'in the field "grunug go mnk/war" changes it at once (MNK/WAR)')

-- (2026-12-14, soak S: "/p lorley go war/pld" answered "There, I am war/pld now." and made her WAR with no sub) a request
-- is checked whole; the answer names the jobs it has after it, never the words of the request
grunug.getZone = function() return { getTypeMask = function() return 1 end, getName = function() return 'Bastok_Markets' end } end
mate.mjob, mate.sjob = THF, WAR
xi.recruits.rebuild(grunug)
grunug.vars['[BotJob]LastAt'] = 0
local nCmd = #commands
local jobs
ok, code, lines, jobs = api.request(owner, grunug, WAR, PLD)
check(not ok and code == 'locked' and #commands == nCmd and mate.mjob == THF and mate.sjob == WAR and grunug.main == THF and grunug.sub == WAR,
    'war/pld with PLD not unlocked: refused whole, record and body unchanged (THF/WAR)')
check(jobs ~= nil and jobs.job == PLD and jobs.why == 'Zelko has not unlocked PLD yet' and lines[1]:find('stays THF', 1, true) ~= nil,
    'it says which job and why: ' .. tostring(lines and lines[1]))
local function lastSaid()
    for i = #L.logged, 1, -1 do
        local said = L.logged[i]:match('%-> says: (.*)$')
        if said then return said end
    end
end
grunug.vars['[BotJob]LastAt'] = 0
partyLine(owner, 'grunug go war/pld')
check(mate.mjob == THF and mate.sjob == WAR and lastSaid() ~= nil and lastSaid():find('pld', 1, true) ~= nil and lastSaid():find('not unlocked', 1, true) ~= nil
    and lastSaid():find('war/pld now', 1, true) == nil, 'in chat: one answer, the refusal in its own voice: ' .. tostring(lastSaid()))
-- a sub asked that is the new main: no sub (the record's rule), and the answer says so
grunug.vars['[BotJob]LastAt'] = 0
ok, code, lines, jobs = api.request(owner, grunug, WAR, WAR)
check(ok and mate.mjob == WAR and mate.sjob == 0 and jobs.main == WAR and jobs.sub == 0, 'war/war: WAR with no sub, and the answer is built from that')
-- a good request: the answer names the jobs it really has
grunug.vars['[BotJob]LastAt'] = 0
partyLine(owner, 'grunug go mnk/war')
check(mate.mjob == MNK and mate.sjob == WAR and lastSaid() ~= nil and lastSaid():find('mnk/war', 1, true) ~= nil, 'mnk/war: done, and said: ' .. tostring(lastSaid()))
grunug.vars['[BotJob]LastAt'] = 0
partyLine(owner, 'grunug go war')
check(mate.mjob == WAR and mate.sjob == MNK and lastSaid():find('war/mnk', 1, true) ~= nil, '"go war": its sub becomes its old main, and the answer names it: ' .. tostring(lastSaid()))
-- a plain bot: the answer names the jobs it has afterwards
owner.party = { owner, ayame }
ayame.party = owner.party
ayame.main, ayame.sub = WAR, MNK
ayame.getZone = grunug.getZone
ayame.vars['[BotJob]LastAt'] = 0
ok, code, lines, jobs = api.request(owner, ayame, THF, nil)
check(ok and code == 'done' and jobs.main == THF and jobs.sub == MNK and ayame.main == THF and ayame.sub == MNK, 'a plain bot "go thf": THF/MNK, and the answer is built from that')

-- (2026-12-22, review: travel time) a trip that is over brings a bot to its player, but never into that player's fight
do
    local onTick, sweep, trips = jobTick, nil, nil
    for i = 1, 20 do
        local name, value = debug.getupvalue(onTick, i)
        sweep = name == 'sweep' and value or sweep
    end

    for i = 1, 40 do
        local name, value = debug.getupvalue(sweep, i)
        trips = name == 'returning' and value or trips
    end

    local time, clock, fight, came = os.time, os.time() + 1000, true, 0
    os.time = function() return clock end
    xi.callTimer = { left = function(player, id)
        return fight and 1 or 0, fight and player == owner and id == ayame.id and 'fight' or nil
    end }
    owner.getZoneID = function() return 100 end
    owner.getPos = function() return { x = 1, y = 2, z = 3, rot = 0 } end
    ayame.setPos = function(_, _, _, _, _, zone) came = zone end
    owner.party = { owner, ayame }
    ayame.party = owner.party
    ayame.vars['[Bot]BackAt'] = clock
    trips[ayame.id] = { playerId = owner.id, since = clock }
    for _ = 1, 30 do -- (15 minutes: longer than a trip is remembered)
        clock = clock + 30
        sweep()
    end

    check(came == 0 and trips[ayame.id] ~= nil, 'its job trip is over while you fight: it is not put into the fight, and not forgotten')
    fight, clock = false, clock + 5
    sweep()
    check(came == 100 and trips[ayame.id] == nil, '... it is brought once the fight is over')
    os.time, xi.callTimer = time, nil
end

for _, l in ipairs(logs) do
    if l:find('error', 1, true) then
        io.write('log: ', l, '\n')
    end
end

io.write(string.format('test_bots_job_request_record: %d passed, %d failed\n', passed, failed))
if failed > 0 then
    os.exit(1)
end
