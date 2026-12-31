-----------------------------------
-- Stand-in tests for modules/custom/lua/alliance_record.lua (xi.record, the session record): the size cap of a file, a
-- file that cannot be written, the engine trace it switches on and off, a relog, and the listeners on monsters. The real
-- file is loaded on a small model of the player, his members and the monsters they fight. No game needed.
--   luajit test_alliance_record.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_record.lua <server root>')
local passed = 0
local failed = 0

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local PC, MOB = 1, 2
local world = {} -- [id] = player or member in the world
local mobs = {}  -- [id] = monster
local members = {}

local function entity(id, name, kind)
    local e = { id = id, name = name, kind = kind, vars = {}, listeners = {}, alive = true, pos = { x = 0, y = 0, z = 0 } }

    function e:getID()
        return self.id
    end

    function e:getName()
        return self.name
    end

    function e:getObjType()
        return self.kind
    end

    function e:getLocalVar(key)
        return self.vars[key] or 0
    end

    function e:setLocalVar(key, value)
        self.vars[key] = value
    end

    function e:addListener(event, key, f)
        self.listeners[key] = f
    end

    function e:removeListener(key)
        self.listeners[key] = nil
    end

    function e:getPos()
        return self.pos
    end

    function e:getZoneID()
        return 100
    end

    function e:isAlive()
        return self.alive
    end

    function e:isEngaged()
        return self.target ~= nil
    end

    function e:getTarget()
        return self.target
    end

    function e:getTargID()
        return self.id % 1000
    end

    function e:checkDistance()
        return 5
    end

    return e
end

local function listening(e)
    local n = 0
    for key in pairs(e.listeners) do
        n = n + (key:find('^ALLYREC_') and 1 or 0)
    end

    return n
end

xi =
{
    objType = { PC = PC, MOB = MOB },
    alliance =
    {
        all = function()
            return members
        end,

        partyOf = function()
            return 1
        end,

        call = function()
            return nil
        end,
    },
    bots = { onTick = function() end },
}

function GetPlayerByID(id)
    return world[id]
end

function GetMobByID(id)
    return mobs[id]
end

local executed = 0
os.execute = function()
    executed = executed + 1
    return 0
end

local R = dofile(string.format('%s/modules/custom/lua/alliance_record.lua', root))
check(type(R) == 'table' and type(R.command) == 'function', 'alliance_record.lua loads')

local answers = {}
local function say(_, text)
    answers[#answers + 1] = text
end

local function lastAnswer()
    return answers[#answers] or ''
end

local function readFile(path)
    local f = io.open(path, 'rb')
    if f == nil then
        return nil
    end

    local text = f:read('*a')
    f:close()
    return text
end

local me = entity(1, 'Recorder', PC)
me.charVars = {}
function me:getCharVar(key)
    return self.charVars[key] or 0
end

function me:setCharVar(key, value)
    self.charVars[key] = value
end

world[1] = me
local bot = entity(21000001, 'Helper', PC)
world[bot.id] = bot
members = { bot }

-----------------------------------
-- D2: the file cannot be opened: the record says so, and the folder is tried once per server run
-----------------------------------
R.DIR = 'no-such-folder-for-the-record/deeper/'
R.command(me, { 'on' }, say)
check(lastAnswer():find('nothing is being written', 1, true) ~= nil and lastAnswer():find('cannot be opened', 1, true) ~= nil,
    '(D2) "on" with a file that cannot be opened says nothing is written: ' .. lastAnswer())
check(executed == 1, '(D2) the folder was tried once')
R.tick()
R.command(me, { 'status' }, say)
check(lastAnswer():find('nothing is being written', 1, true) ~= nil and lastAnswer():find('lines lost', 1, true) ~= nil,
    '(D2) and so does the status: ' .. lastAnswer())
R.command(me, { 'off' }, say)
R.command(me, { 'on' }, say)
check(executed == 1, '(D2) not again for the next file in the same server run')
R.command(me, { 'off' }, say)
check(bot:getLocalVar('GAMBIT_TRACE') == 0 and listening(bot) == 0, 'off: no trace and no listener left on the member')

-----------------------------------
-- a folder that can be written
-----------------------------------
local tmp = (os.getenv('TEMP') or os.getenv('TMP') or '.'):gsub('\\', '/')
R.DIR = string.format('%s/', tmp)

-- D1: the engine trace is on only while the record runs and the player is there; a member that leaves gets it off
R.command(me, { 'on', 'full' }, say)
check(lastAnswer():find('Session record on: calls', 1, true) ~= nil, 'on: the usual answer when the file is written')
local sess = R.sessions[me.id]
local files = { sess.path }
R.tick()
check(bot:getLocalVar('GAMBIT_TRACE') == 2 and listening(bot) > 0, '(D1) full: the member is traced and listened to')
world[1] = nil
R.tick()
check(bot:getLocalVar('GAMBIT_TRACE') == 0, '(D1) the player is gone: the trace goes off')
world[1] = me
R.tick()
check(bot:getLocalVar('GAMBIT_TRACE') == 2, '(D1) he is back: on again')
members = {}
R.tick()
check(bot:getLocalVar('GAMBIT_TRACE') == 0, '(D1) a member that left the alliance: its trace goes off')
members = { bot }
R.tick()
bot:setLocalVar('GAMBIT_TRACE', 1) -- (the player's own !gambits trace on)
members = {}
R.tick()
check(bot:getLocalVar('GAMBIT_TRACE') == 1, '(D1) a trace the player set himself is left as he set it')
members = { bot }

-- a relog while the server runs: the same file, with a note
R.login(me)
check(R.sessions[me.id] == sess, '(D1) a relog keeps the session and its file')
R.tick()
local text = readFile(sess.path) or ''
check(text:find('text=log in again', 1, true) ~= nil, '(D1) the file notes the log in')

-- D3: a monster a member fights is listened to; once it falls or spawns again its listeners go
local mob = entity(17000401, 'Omxzomit', MOB)
mobs[mob.id] = mob
bot.target = mob
R.tick()
check(listening(mob) > 0 and sess.mobs[mob.id] == true, '(D3) the monster fought is listened to')
bot.target = nil
mob.alive = false
R.tick()
check(listening(mob) == 0 and sess.mobs[mob.id] == nil and sess.ids[mob.id] == nil, '(D3) it fell: its listeners are removed')
mob.alive = true
bot.target = mob
R.tick()
check(listening(mob) > 0, '(D3) fought again: listened to again')
bot.target = nil
mob.vars = {} -- (it despawned and spawned again: a new life has no local vars)
R.tick()
check(listening(mob) == 0, '(D3) a new life it is not fought in: no listeners of the old fight')
bot.target = mob
R.tick()
bot.target = nil
mob.vars = {}
R.command(me, { 'off' }, say)
check(listening(mob) == 0 and listening(bot) == 0 and bot:getLocalVar('GAMBIT_TRACE') == 0,
    '(D3) off: no listener is left, also on a monster whose mark is gone')

-- D1: the size cap: one last line, the status says so, the listeners and the trace go, "on" starts a new file
R.MAX_BYTES = 3000
R.command(me, { 'on', 'full' }, say)
sess = R.sessions[me.id]
files[#files + 1] = sess.path
for _ = 1, 40 do
    sess.snapAt = 0
    R.tick()
end

check(sess.capped == true, '(D1) the file reached its cap')
text = readFile(sess.path) or ''
local last = text:match('([^\n]*)\n$') or ''
check(last:find('\tnote\ttext=record cut: ', 1, true) ~= nil, '(D1) its last line says so: ' .. last)
check(#text < R.MAX_BYTES + 400, string.format('(D1) and nothing more is written (%d bytes)', #text))
R.command(me, { 'status' }, say)
check(lastAnswer():find('stopped at its size cap', 1, true) ~= nil, '(D1) the status says so: ' .. lastAnswer())
check(listening(bot) == 0 and bot:getLocalVar('GAMBIT_TRACE') == 0, '(D1) at the cap the listeners and the trace go')
R.command(me, { 'on' }, say)
check(R.sessions[me.id] ~= sess and not R.sessions[me.id].capped, '(D1) "on" after the cap starts a new session')
local second = R.sessions[me.id]
files[#files + 1] = second.path
second.capped, second.stopped = true, true
R.login(me)
check(R.sessions[me.id] ~= second and not R.sessions[me.id].capped, '(D1) so does a log in')
files[#files + 1] = R.sessions[me.id].path
R.MAX_BYTES = 64 * 1024 * 1024
R.command(me, { 'off' }, say)
for _, path in ipairs(files) do
    os.remove(path)
end

io.write(string.format('test_alliance_record: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
