-- (2026-12-15) With alliances switched off (SQUAD_ALLIANCES = 0) the server behaves as the release (the tag, v0.4.30): the
-- evidence. Squadmates Classic / New is left to each character here (SQUAD_BODIES = 0), as in that release.
-- The release's files are read from git (git show <tag>:<path>, nothing written) and run beside this checkout's, each
-- side in a Lua environment of its own (setfenv: its own xi, its own require, its own stand-ins), on the same scripted
-- inputs; the outputs are compared exactly:
--   1. every !squad word the release knows (read from its own command function) and the alliance-only words, each with
--      typical arguments: the lines the player gets, and what is saved
--   2. !gsq requests of the Gambits editor: hello, mates, list, get, cat, a save and a check of a release-format Rule Set,
--      and a save of a rule with each alliance-only field (refused)
--   3. !gambits, !help and every help topic
--   4. party-chat lines (orders, requests, small talk, job talk): what reaches the squad chat, and whether at once
--   5. the built-in Stock sets of every job, and rule lines both ways (G.encodeRule / G.decodeRule)
--   6. the keys of settings/default/main.lua
-- The one documented exception: a command or help word that exists only for alliances (!squad alliance | plan | mark |
-- route | layout | getup | record | watchlist, !help raid) may answer xi.squad.ALLIANCES_OFF instead of the release's
-- unknown-word answer. The launcher's Squadmates (SQUAD_BODIES in settings/default/main.lua) is the one new key.
-- A control run with alliances switched ON must differ (else the test could not see a difference at all).
-- Not meaningful on stand-ins (listed for a server run): see the end of the output.
--   luajit test_alliance_off_release.lua <server root> [release tag]
local root = assert(arg[1], 'usage: test_alliance_off_release.lua <server root> [tag]')
local TAG = arg[2] or 'v0.4.30'
local BEFORE = 'v0.4.29' -- (the last release without the alliance files: what it makes of a set they wrote, section 5b)
local passed, failed = 0, 0
local realPrint = print

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

-- ---------------------------------------------------------------- reading the two sides
local gitCache = {}
local function gitRead(path, tag)
    local key = string.format('%s:%s', tag or TAG, path)
    if gitCache[key] == nil then
        local h = io.popen(string.format('git -C "%s" show %s 2>nul', root, key))
        local text = h and h:read('*a') or ''
        if h then
            h:close()
        end

        gitCache[key] = text ~= '' and text or false
    end

    return gitCache[key] or nil
end

local function diskRead(path)
    local f = io.open(string.format('%s/%s', root, path), 'rb')
    if f == nil then
        return nil
    end

    local text = f:read('*a')
    f:close()
    return text
end

-- the files of a side: 'release' (the tag), 'before' (the release before the alliance files), else this checkout
local function readerOf(side)
    if side == 'before' then
        return function(path)
            return gitRead(path, BEFORE)
        end
    end

    return side == 'release' and gitRead or diskRead
end

-- an error's text without the chunk name and line number (they differ between the sides)
local function plainError(err)
    local text = tostring(err):gsub('%s*stack traceback:.*$', ''):gsub('[%w_]+:[%w_/%.%-]+:%d+: ', ''):gsub('%[string "[^"]*"%]:%d+: ', '')
    return text
end

-- a line the player is told, without where an error happened (the line numbers differ between the sides)
local function plainLine(line)
    local text = tostring(line):gsub(' | stack traceback:.*$', ''):gsub('[%w_]+:[%w_/%.%-]+:%d+: ', '')
    return text
end

-- ---------------------------------------------------------------- one side: an environment with its own world
local function newWorld(side, switchOn)
    local read = readerOf(side)
    local W0 = { stubbed = {} }
    local E = setmetatable({}, { __index = function(_, k)
        local v = rawget(_G, k)
        if v ~= nil then
            return v
        end

        -- an engine function (C++ binding: BotList, GetMobByID ...): a stand-in that answers nil
        if type(k) == 'string' and k:match('^%u%l') then
            W0.stubbed[k] = true
            return function() return nil end
        end

        return nil
    end })
    E._G = E
    local loaded = {}
    E.package = { loaded = loaded, preload = {}, path = '' }
    local function load(path)
        local text = read(path)
        if text == nil then
            return nil, string.format('%s: %s not found', side, path)
        end

        local chunk, err = loadstring(text, string.format('=%s:%s', side, path))
        if chunk == nil then
            return nil, err
        end

        setfenv(chunk, E)
        return chunk
    end

    E.require = function(name)
        if loaded[name] ~= nil then
            return loaded[name]
        end

        local pre = E.package.preload[name]
        local result
        if pre ~= nil then
            result = pre(name)
        else
            local chunk, err = load(string.format('%s.lua', name))
            if chunk == nil then
                error(string.format("module '%s' not found (%s)", name, tostring(err)))
            end

            result = chunk(name)
        end

        if result == nil then
            result = true
        end

        loaded[name] = result
        return result
    end

    E.dofile = function(path)
        local rel = tostring(path):gsub('^%./', '')
        local chunk = assert(load(rel))
        return chunk()
    end

    -- the transcript: everything the player is told, and what the side saves
    local W = { side = side, out = {}, saved = {}, chat = {}, timers = {}, commands = {}, stubbed = W0.stubbed, files = {} }
    E.print = function(...)
        local parts = {}
        for i = 1, select('#', ...) do
            parts[#parts + 1] = tostring((select(i, ...)))
        end

        W.out[#W.out + 1] = string.format('print: %s', table.concat(parts, ' '))
    end

    -- the server bits squad.lua and the files beside it need at load (as test_squad_role_clarity.lua)
    local function registry(first)
        local nextId, t = first, {}
        return setmetatable(t, { __index = function(self, name)
            if type(name) ~= 'string' then
                return nil
            end

            local id = nextId
            nextId = nextId + 1
            rawset(self, name, id)
            return id
        end })
    end

    E.xi = { module = { registerCommand = function(name, cmd) W.commands[name] = cmd end }, objType = { PC = 1, TRUST = 2, MOB = 3 },
             animation = { NONE = 0, ATTACK = 1, HEALING = 33 },
             settings = { map = { EXP_RATE = 1, SUBJOB_RATIO = 1 }, main = { SQUAD_ALLIANCES = switchOn and 1 or 0, SQUAD_BODIES = 0 } },
             msg = { channel = { SYSTEM_3 = 29 } } }
    setmetatable(E.xi, { __index = function(t, k)
        -- (the alliance tables are nil on a server where they did not load: never made up here)
        if k == 'alliance' or k == 'record' or k == 'v2' or k == 'bots' or k == 'recruits' then
            return nil
        end

        local v = setmetatable({}, { __index = function() return 0 end })
        rawset(t, k, v)
        return v
    end })
    E.xi.mobMod = { TRUST_DISTANCE = 77 }
    E.xi.trust = { movementType = { NO_MOVE = -1, NON_COMBAT = -2, MELEE = 0, MID_RANGE = 6, LONG_RANGE = 12 } }
    E.xi.magic = { spellFamily = registry(1), spell = registry(1) }
    E.xi.magic.spellFamily.NONE = 0
    E.xi.effect = registry(1)
    E.xi.effectFlag = { ERASABLE = 1 }
    E.xi.ecosystem = { UNDEAD = 19, VERMIN = 20, DRAGON = 10 }
    E.xi.job = { WAR = 1, MNK = 2, WHM = 3, BLM = 4, RDM = 5, THF = 6, PLD = 7, DRK = 8, BST = 9, BRD = 10, RNG = 11, SAM = 12,
                 NIN = 13, DRG = 14, SMN = 15, BLU = 16, COR = 17, PUP = 18, DNC = 19, SCH = 20 }
    rawset(E.xi, 'jobAbility', nil)
    -- (late/hardcore.lua, not loaded here: a player of neither Hardcore nor Era mode)
    rawset(E.xi, 'hardcore', { ERA = 6, mode = function() return 0 end })
    -- (xi.bots is made by bots.lua when it loads: see boot)
    E.SquadOwnerMerit = function() return 0 end
    -- (this map server's markers: the switch alone decides)
    E.SquadAllianceEngine = function() return 1 end
    E.SquadAllianceStockEngine = function() return 1 end
    E.SquadAllianceHateTankEngine = function() return 1 end
    E.Module = { new = function() return { addOverride = function() end } end }
    E.package.preload['modules/module_utils'] = function() return true end
    E.package.preload['modules/custom/lua/squad_rulesets_data'] = function()
        error("module 'modules/custom/lua/squad_rulesets_data' not found")
    end

    W.squad = {
        { id = 48, slot = 1, name = 'Mira', mjob = 3, sjob = 4, mlvl = 75, slvl = 37, race = 2, face = 1, nation = 0,
          jobs = { [3] = { level = 75, exp = 0 }, [4] = { level = 37, exp = 0 } }, equip = { [3] = {} } },
        { id = 49, slot = 2, name = 'Wabu', mjob = 4, sjob = 5, mlvl = 75, slvl = 37, race = 3, face = 2, nation = 1,
          jobs = { [4] = { level = 75, exp = 0 }, [5] = { level = 37, exp = 0 } }, equip = { [4] = {} } },
    }
    E.GetSquad = function() return W.squad end
    E.GetSquadUnlocks = function() return {} end
    E.UnlockSquadItem = function() end
    E.SetSquadEquip = function() end
    E.GetSquadItemInfo = function() return { valid = false } end
    E.BuildStarterGear = function() return {} end
    E.DeleteSquadMate = function(_, slot) W.saved[#W.saved + 1] = string.format('delete %s', tostring(slot)) end
    E.SaveSquadMate = function(_, slot, mate)
        W.saved[#W.saved + 1] = string.format('save %s %s/%s %s', tostring(slot), tostring(mate.mjob), tostring(mate.sjob), tostring(mate.name))
        return 1
    end

    E.__SQUAD_TEST = { chatSink = function(line) W.chat[#W.chat + 1] = line end }
    local gambits = load('scripts/globals/gambits.lua')
    if gambits ~= nil then
        pcall(gambits)
    end

    -- (xi.jobAbility: a file of its own up to v0.4.29, generated by the build since then and the same for both sides)
    local abilities = load('scripts/enum/job_ability.lua')
    if abilities == nil then
        local path = 'scripts/enum/job_ability.codegen.lua'
        abilities = assert(loadstring(assert(diskRead(path), string.format('%s: build the server first (it is generated)', path)), path))
        setfenv(abilities, E)
    end

    abilities()
    -- (v0.4.30 still asked for the old name, xi.ja, in four files and so knew no job ability; fixed since. Both sides get the
    -- names here, so everything else is compared with the rules of abilities in it, as v0.4.29 had them)
    rawset(E.xi, 'ja', E.xi.jobAbility)

    W.E, W.load = E, load
    return W
end

-- an entity: every method a stand-in that answers 0, its vars kept
local function newEntity(W, fields)
    local e = { vars = {}, local_ = {} }
    for k, v in pairs(fields) do
        e[k] = v
    end

    function e:getID() return self.id end
    function e:getName() return self.name end
    function e:getPacketName() return self.name end
    function e:getObjType() return self.kind end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:setCharVar(k, v) self.vars[k] = v end
    function e:getLocalVar(k) return self.local_[k] or 0 end
    function e:setLocalVar(k, v) self.local_[k] = v end
    function e:getZoneID() return 116 end
    function e:getPos() return { x = 0, y = 0, z = 0, rot = 0 } end
    function e:isAlive() return true end
    function e:isDead() return false end
    function e:getMainLvl() return 75 end
    function e:getMainJob() return self.job or 1 end
    function e:getCursorTarget() return nil end
    function e:getTarget() return nil end
    function e:timer(ms, fn) W.timers[#W.timers + 1] = { ms = ms, fn = fn } end
    return setmetatable(e, { __index = function() return function() return 0 end end })
end

-- the player, with one squadmate called (a Classic mate: the squad chat hears the party)
local function newPlayer(W)
    local p = newEntity(W, { id = 4, name = 'Tester', kind = W.E.xi.objType.PC })
    local mira = newEntity(W, { id = 17000048, name = 'Mira', kind = W.E.xi.objType.TRUST, job = 3 })
    mira.local_.SQUAD_ID = 48
    function mira:getMaster() return p end
    function p:printToPlayer(text) W.out[#W.out + 1] = tostring(text) end
    function p:getPartyWithTrusts() return { self, mira } end
    function p:getParty() return { self } end
    function p:getAlliance() return nil end
    function p:getGMLevel() return 0 end
    function p:hasJob() return true end
    function p:getTrusts() return { mira } end
    W.mira = mira
    return p
end

-- the Rule Sets file both sides start from (squad_rulesets_data.lua, in memory): set 1 plain; set 5 "My WHM" with a row of
-- alliances (tactics) between two plain rows, written as version 2 as this build writes such a set (review R1)
local function setsFile(W, withFive)
    local R = W.E.require('modules/custom/lua/squad_rulesets')
    local function set(num, id, name, rules, version)
        return { format = R.SET_FORMAT, version = version or R.VERSION, id = id, name = name, job = 'WHM', num = num, owner = 4, rules = rules }
    end

    local cure = { target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' } }
    local regen = { target = 'PARTY', cond = { 'HPP_LT', 80 }, action = { 'family', 'REGEN' } }
    local zerg = { target = 'PARTY', cond = { 'HPP_LT', 30 }, action = { 'family', 'CURE' }, tactics = { 'zerg' } }
    local sets = { set(1, 'plain1', 'Plain', { cure }) }
    -- (review R1) only from section 5b on: the release refuses it (version 2), so the inputs compared before see release data
    if withFive then
        sets[2] = set(5, 'held5', 'My WHM', { cure, zerg, regen }, 2)
    end

    return { format = R.STORE_FORMAT, version = R.VERSION, sets = sets }
end

-- load the files of a side, in the order of its own modules/init.txt (the custom Lua and V2 files; era / phoenix and the
-- C++ are not loaded), then the help command (late/); -> the world, with W.notReached = the files that did not load
local function boot(side, switchOn)
    local W = newWorld(side, switchOn)
    W.notReached = {}
    local init = readerOf(side)('modules/init.txt') or ''
    local paths = {}
    for line in init:gmatch('[^\r\n]+') do
        local entry = line:gsub('#.*$', ''):match('^%s*(.-)%s*$')
        if entry:match('^custom/[%w_/]+%.lua$') then
            paths[#paths + 1] = string.format('modules/%s', entry)
        end
    end

    paths[#paths + 1] = 'modules/custom/late/help_command.lua'
    -- the Rule Sets file in memory (squad_rulesets_store.lua St.fs): nothing is written to the checkout
    local files = {}
    W.files = files
    W.fs = {
        exists = function(path) return files[path] ~= nil end,
        read = function(path)
            if files[path] == nil then
                return nil, 'missing'
            end

            return files[path]
        end,
        write = function(path, text)
            files[path] = text
            return true
        end,
        rename = function(from, to)
            files[to], files[from] = files[from], nil
            return true
        end,
        remove = function(path)
            files[path] = nil
            return true
        end,
        replace = function(from, to)
            files[to], files[from] = files[from], nil
            return true
        end,
        windows = function() return false end,
    }
    W.E.package.preload['modules/custom/lua/squad_rulesets_data'] = function()
        local St = W.E.require('modules/custom/lua/squad_rulesets_store')
        local text = files[St.PATH]
        if text == nil then
            error("module 'modules/custom/lua/squad_rulesets_data' not found")
        end

        local chunk = assert(loadstring(text, '=sets'))
        setfenv(chunk, {})
        return chunk()
    end

    for _, path in ipairs(paths) do
        local chunk, err = W.load(path)
        if chunk == nil then
            W.notReached[#W.notReached + 1] = string.format('%s (%s)', path, tostring(err))
        else
            local ok, e = pcall(chunk)
            if not ok then
                W.notReached[#W.notReached + 1] = string.format('%s (%s)', path, plainError(e))
            end
        end
    end

    local okSt, St = pcall(W.E.require, 'modules/custom/lua/squad_rulesets_store')
    if okSt and type(St) == 'table' then
        St.fs = W.fs
        files[St.PATH] = St.serialize(setsFile(W))
    end

    W.player = newPlayer(W)
    return W
end

-- run one input on a side: -> its transcript (lines told, saves, chat, timers), errors in plain words
local function run(W, fn)
    W.out, W.saved, W.chat, W.timers = {}, {}, {}, {}
    math.randomseed(4242)
    local ok, err = pcall(fn, W)
    local lines = {}
    for _, line in ipairs(W.out) do
        lines[#lines + 1] = plainLine(line)
    end

    if not ok then
        lines[#lines + 1] = string.format('error: %s', plainError(err))
    end

    for _, line in ipairs(W.saved) do
        lines[#lines + 1] = line
    end

    for _, line in ipairs(W.chat) do
        lines[#lines + 1] = string.format('chat at once: %s', line)
    end

    for _, t in ipairs(W.timers) do
        lines[#lines + 1] = string.format('waits %d ms', t.ms)
    end

    return table.concat(lines, '\n')
end

local rel, off, on = boot('release', false), boot('ours', false), boot('ours', true)
for _, W in ipairs({ rel, off, on }) do
    for _, why in ipairs(W.notReached) do
        realPrint(string.format('(not reached, %s %s) %s', W.side, W == on and 'on' or 'off', why))
    end
end

-- the same input on the release and on ours (off): equal, or the documented exception
local OFF_LINE = off.E.xi.squad.ALLIANCES_OFF
local differs = 0
local onDiffers = 0
local real = 0
local differing = {} -- the inputs that differ (each listed)
local erred = {} -- the inputs both sides answered with an error of the stand-ins: equal up to there, proving nothing beyond
local function compare(label, fn, exception)
    local a, b = run(rel, fn), run(off, fn)
    local c = run(on, fn)
    if c ~= b then
        onDiffers = onDiffers + 1
    end

    if a == b and (a:find('error: ', 1, true) ~= nil or a:find('COMMAND ERROR', 1, true) ~= nil) then
        erred[#erred + 1] = string.format('%s [%s]', label, a:match('error: ([^\n]*)') or a:match('COMMAND ERROR: ([^|\n]*)') or '?')
    elseif a == b then
        real = real + 1
        check(true, label)
    elseif exception == true and (b:find(OFF_LINE, 1, true) ~= nil) then
        check(true, label)
    elseif type(exception) == 'string' and b:find(exception, 1, true) ~= nil then
        check(true, string.format('%s (refused: %s)', label, exception))
    else
        differs = differs + 1
        differing[#differing + 1] = label
        check(false, string.format('%s\n    release: %s\n    ours:    %s', label, a:gsub('\n', '\n             '), b:gsub('\n', '\n             ')))
    end
end

-- ---------------------------------------------------------------- 1. !squad
local words, seen = {}, {}
for word in gitRead('modules/custom/lua/squad.lua'):gmatch("action == '([%w_]+)'") do
    if not seen[word] then
        seen[word] = true
        words[#words + 1] = word
    end
end

table.sort(words)
local ALLIANCE_ONLY = { alliance = true, plan = true, plans = true, mark = true, route = true, layout = true, getup = true,
                        record = true, watchlist = true }
for word in pairs(ALLIANCE_ONLY) do
    if not seen[word] then
        words[#words + 1] = word
    end
end

local ARGS = { {}, { '1' }, { '1', 'on' }, { '2', 'off' }, { 'all' }, { 'Mira' }, { '1', 'alliance' } }
local SKIP = { reload = true, panel = true, sheet = true } -- (reload loads files by path; panel / sheet: compared in 2 with the editor)
for _, word in ipairs(words) do
    if not SKIP[word] then
        for _, args in ipairs(ARGS) do
            compare(string.format('!squad %s %s', word, table.concat(args, ' ')), function(W)
                W.commands.squad.onTrigger(W.player, word, unpack(args))
            end, ALLIANCE_ONLY[word])
        end
    end
end

compare('!squad (no word)', function(W)
    W.commands.squad.onTrigger(W.player)
end)

-- (2026-12-17, review) Attack values only plans write (3 Melee, 4 Ranged, 5 Off), left behind when alliances are switched off: 3 reads as
-- the release's on, 4 and 5 as its off, in what it shows and in what a member does
local attackSaid = {}
for value, was in pairs({ [0] = 0, 1, 2, 1, 2, 2 }) do
    local function set(W)
        W.player.vars.SQUAD_AUTOATK_48 = W == rel and was or value
        W.player.vars.SQUAD_AUTOATK_21000009 = W == rel and was or value
    end

    compare(string.format('Attack %d: !squad autoattack 1', value), function(W)
        set(W)
        W.commands.squad.onTrigger(W.player, 'autoattack', '1')
        attackSaid[string.format('said%d', value)] = W == off and table.concat(W.out, ' ') or attackSaid[string.format('said%d', value)]
    end)
    compare(string.format('Attack %d: the Squads menu', value), function(W)
        set(W)
        pcall(W.commands.squad.onTrigger, W.player, 'panel')
        local out = {}
        for _, line in ipairs(W.out) do
            out[#out + 1] = string.find(line, 'squadpanel:atk', 1, true) and line or nil
        end

        W.out = out
        attackSaid[string.format('panel%d', value)] = W == off and out[1] or attackSaid[string.format('panel%d', value)]
    end)
    compare(string.format('Attack %d: does a bot that joined hit', value), function(W)
        set(W)
        local hits, G = {}, W.E
        G.BotIsBot = function() return true end
        G.BotAutoAttack = function(_, on) hits[#hits + 1] = tostring(on) end
        local bot = newEntity(W, { id = 21000009, name = 'Sten', kind = G.xi.objType.PC, job = 1 })
        local GM = G.require('modules/custom/lua/gambits_member')
        GM.autoAttack(bot, W.player, false)
        W.out[#W.out + 1] = table.concat(hits, ' ')
        attackSaid[string.format('bot%d', value)] = W == off and hits[1] or attackSaid[string.format('bot%d', value)]
    end)
end

for _, W in ipairs({ rel, off, on }) do
    W.player.vars.SQUAD_AUTOATK_48, W.player.vars.SQUAD_AUTOATK_21000009, W.E.BotIsBot, W.E.BotAutoAttack = nil, nil, nil, nil
end

check(attackSaid.panel3 == 'squadpanel:atk|1|1' and attackSaid.panel4 == 'squadpanel:atk|1|2' and attackSaid.panel5 == 'squadpanel:atk|1|2' and
    string.find(attackSaid.said3, 'auto-attack on', 1, true) ~= nil and string.find(attackSaid.said5, 'auto-attack off', 1, true) ~= nil and
    attackSaid.bot3 == 'true' and attackSaid.bot4 == 'false' and attackSaid.bot5 == 'false', 'Melee left by a plan reads on, Ranged and Off read off')

-- ---------------------------------------------------------------- 2. !gsq, the Gambits editor
local SET = 'WHM,1,My_set;1,PARTY,HPP_LT,50,,,f,CURE,0'
local GSQ = { 'hello 1', 'ping 2 x', 'mates 3', 'mates 4 m1', 'list 5 WHM', 'get 6 1', 'cat 7 WHM', 'catm 8 1', 'catm 9 1 jmfsohg', 'chk 10 1 1',
              'rst 11 1', 'prl 12', 'wsg 13 1', 'awd 14', 'caps 15', 'stock 16 WHM',
              string.format('w 900 1 1 0,-,%s', SET), 'list 17 WHM',
              -- a rule with each alliance-only field: 28 fields (scope, tactics, conditions 5-8), refused; and the 27 of before v0.4.29
              'w 901 1 1 0,-,WHM,1,Ally;1,PARTY,HPP_LT,50,,,f,CURE,0,,,,,,,,,,,,,,,,,,A,',
              'w 904 1 1 0,-,WHM,1,Ally;1,PARTY,HPP_LT,50,,,f,CURE,0,,,,,,,,,,,,,,,,,A,',
              'w 902 1 1 0,-,WHM,1,Ally;1,MAIN_TANK,HPP_LT,50,,,f,CURE,0',
              'w 903 1 1 0,-,WHM,1,Ally;1,PARTY,NOT_FOUGHT,0,,,f,CURE,0', 'list 18 WHM', 'get 19 1',
              -- (2026-12-16, plans) the request pln: unknown off, as on the release
              'pln 20 0', 'pln 21 1' }
for _, line in ipairs(GSQ) do
    -- (a new row of alliances from an editor, alliances off: refused on both sides; ours says why, by the ruling)
    local refused = (line:find('MAIN_TANK', 1, true) or line:find('NOT_FOUGHT', 1, true)) and 'this rule needs alliances, which are switched off' or nil
    compare(string.format('!gsq %s', line), function(W)
        W.commands.gsq.onTrigger(W.player, line)
    end, refused)
end

compare('!gambits', function(W)
    W.commands.gambits.onTrigger(W.player, '')
end)

-- ---------------------------------------------------------------- 3. !help
local topics = { '', 'squad', 'gear', 'fight', 'camp', 'chat', 'bots', 'me', 'addons', 'gm', 'new', 'raid', 'nonsense' }
for _, topic in ipairs(topics) do
    compare(string.format('!help %s', topic), function(W)
        W.commands.help.onTrigger(W.player, topic)
    end, topic == 'raid')
end

-- !p is not a command of the release, and with alliances off it is not one here either
check(rel.commands.p == nil and off.commands.p == nil, '!p: not registered, as in the release')

-- ---------------------------------------------------------------- 4. party chat
local LINES = { 'follow', 'stay', 'pt2 stay', 'attack', 'cure me', 'haste Mira', 'Mira go war/mnk', 'hello there', 'how was your day?',
                'tank swap', 'reraise', 'twnk swap Mira', '{ Hello! } how are you',
                -- (v0.4.29) weapon skills, recasts and the new group words
                'Mira fast blade', 'all fast blade', 'everyone stay', 'everyone ready?', 'haste us', 'party echo drops', 'Mira recast',
                'recast', 'everybody 2hr' }
for _, line in ipairs(LINES) do
    compare(string.format('party chat "%s"', line), function(W)
        W.E.xi.squad.chatOwnerOk = function() return true end
        W.E.xi.squad.visitor = function() return false end
        W.E.xi.squad.onPartyChat(W.player, line)
        if type(W.E.xi.bots) == 'table' and type(W.E.xi.bots.partyOrder) == 'function' then
            W.E.xi.bots.partyOrder(W.player, line)
        end
    end)
end

-- the party-chat inputs really reach the squad chat: small talk goes to it at once on the release and with alliances off,
-- and waits 300 ms with them on (the one-answer rule)
local function talk(W)
    return run(W, function(V)
        V.E.xi.squad.chatOwnerOk = function() return true end
        V.E.xi.squad.visitor = function() return false end
        V.E.xi.squad.onPartyChat(V.player, 'hello there')
    end)
end

local talkRel, talkOff, talkOn = talk(rel), talk(off), talk(on)
check(talkRel:find('chat at once: CHAT\tTester\thello there', 1, true) ~= nil and talkOff == talkRel,
    string.format('party chat reaches the squad chat at once, release and ours off: %s', talkOff:gsub('\n', ' / ')))
check(talkOn:find('waits 300 ms', 1, true) ~= nil and talkOn:find('chat at once', 1, true) == nil,
    string.format('with alliances on it waits 300 ms (the control sees it): %s', talkOn:gsub('\n', ' / ')))

-- ---------------------------------------------------------------- 5. the Stock sets, rule lines both ways
local function dump(v, depth)
    depth = depth or 0
    if type(v) ~= 'table' or depth > 6 then
        return tostring(v)
    end

    local keys = {}
    for k in pairs(v) do
        keys[#keys + 1] = k
    end

    table.sort(keys, function(x, y) return tostring(x) < tostring(y) end)
    local parts = {}
    for _, k in ipairs(keys) do
        parts[#parts + 1] = string.format('%s=%s', tostring(k), dump(v[k], depth + 1))
    end

    return string.format('{%s}', table.concat(parts, ','))
end

-- (2026-12-17) The party Stock sets were corrected after the release, whatever the switch says. These rows are the whole
-- difference, per job, each step { what, the release's row, our row or rows }: 'change' puts ours in its place, 'before' adds ours
-- right above it. The release's sets with these steps must equal ours row by row and in order; any other difference fails.
-- All jobs are compared as they are in the file: R.stockSet leaves out the rows this test's server has no engine for (weapon
-- skills, pets, pacts, rolls, "or", conditions about itself ...), so it shows a change in some of these jobs only.
-- (A release that has these rows itself: the steps no longer fit and say so. Take them out then.)
local SELF_MP, ENEMY = { 'MPP_GTE', 30, of = 'SELF' }, 'ENEMY'
local function blue(spell, level, wait, below)
    return { on = true, target = 'TARGET', conds = { SELF_MP, below and { 'LVL_LT', below, of = 'SELF' } or nil },
             action = { 'spell', spell }, retry = wait, level = level }
end

local CALL = { on = true, target = 'SELF', cond = { 'NOT_HAS_PET' }, action = { 'pet', 'CALL' }, retry = 120 }
local CALL_IDLE = { on = true, target = 'SELF', cond = { 'NOT_HAS_PET' }, ooc = true, action = { 'pet', 'CALL' }, retry = 120 }
local STOCK_CHANGES =
{
    WHM = { { 'before', { on = true, target = 'TARGET', conds = { { 'MPP_GTE', 40, of = 'SELF' }, { 'NOT_STATUS', 'DIA' } }, action = { 'family', 'DIA' }, retry = 60 },
        { on = true, target = 'MELEE', include = { 'TANK' }, conds = { { 'NOT_STATUS', 'HASTE' }, { 'MPP_GTE', 50, of = 'SELF' } }, action = { 'family', 'HASTE' } } } },
    BLM = { { 'change', { on = true, target = 'TARGET', cond = { 'NOT_SC_AVAILABLE' }, action = { 'nuke' }, retry = 12 },
        { on = true, target = 'TARGET', cond = { 'ALWAYS' }, action = { 'nuke' }, retry = 12 } } },
    RDM = { { 'before', { on = true, target = 'TARGET', cond = { 'NOT_STATUS', 'DIA' }, action = { 'family', 'DIA' }, retry = 15 },
        { on = true, target = 'TARGET', conds = { { 'CASTING_MA' }, { 'NOT_STATUS', 'SILENCE' }, { 'NOT_IMMUNE_TO', { immunity = 'SILENCE' }, of = ENEMY } },
          action = { 'spell', 'SILENCE' }, retry = 10 },
        { on = true, target = 'TARGET', conds = { { 'DISPELLABLE' }, { 'NOT_IMMUNE_TO', { immunity = 'DISPEL' }, of = ENEMY } },
          action = { 'spell', 'DISPEL' }, retry = 10 } } },
    DRK = { { 'before', { on = true, target = 'SELF', cond = { 'NOT_STATUS', 'ARCANE_CIRCLE' }, action = { 'ja', 'ARCANE_CIRCLE' } },
        { on = true, target = 'TARGET', conds = { { 'CASTING_MA' }, { 'NOT_IMMUNE_TO', { immunity = 'STUN' }, of = ENEMY } }, action = { 'spell', 'STUN' } } } },
    BST = { { 'change', CALL, CALL_IDLE } },
    RNG = { { 'before', { on = true, target = 'TARGET', cond = { 'ALWAYS' }, action = { 'ranged' }, retry = 3 },
        { on = true, target = 'SELF', cond = { 'NOT_STATUS', 'BARRAGE' }, action = { 'ja', 'BARRAGE' } } } },
    DRG = { { 'change', CALL, CALL_IDLE } },
    SMN = { { 'change', { on = true, target = 'MASTER', cond = { 'NOT_STATUS', 'HASTE' }, action = { 'pact', 'HASTEGA' } },
        { on = true, target = 'PARTY', cond = { 'NOT_STATUS', 'HASTE' }, action = { 'pact', 'HASTEGA' } } } },
    BLU = {
        { 'before', blue('JET_STREAM', 38, 20), blue('DISSEVERMENT', 72, 35), blue('HYSTERIC_BARRAGE', 69, 30), blue('FRENETIC_RIP', 63, 30, 72) },
        { 'change', blue('JET_STREAM', 38, 20), blue('JET_STREAM', 38, 20, 69) },
        { 'change', blue('UPPERCUT', 38, 35), blue('UPPERCUT', 38, 35, 63) },
    },
    COR = { { 'change', { on = true, target = 'SELF', cond = { 'ROLL_BELOW', 7 }, action = { 'ja', 'DOUBLE_UP' } },
        { on = true, target = 'SELF', cond = { 'ROLL_BELOW', 7 }, cond2 = { 'ROLL_NOT_LUCKY' }, action = { 'ja', 'DOUBLE_UP' } } } },
}

local DEFAULTS = 'modules/custom/lua/squad_default_sets'
local function stockData(read)
    return assert(loadstring(read(string.format('%s.lua', DEFAULTS))))()
end

-- the ids are the places in the set (r1, r2 ...)
local function numbered(rules)
    for i, rule in ipairs(rules) do
        rule.id = string.format('r%d', i)
    end
end

-- a row of STOCK_CHANGES as a row of its own in a set (its number is written into it)
local function rowCopy(row)
    local copy = {}
    for k, v in pairs(row) do
        copy[k] = v
    end

    return copy
end

local expected, ours = stockData(gitRead), stockData(diskRead)
for job, steps in pairs(STOCK_CHANGES) do
    for n, step in ipairs(steps) do
        local rules, at, found = expected.sets[job].rules, nil, 0
        for i, rule in ipairs(rules) do
            local id = rule.id
            rule.id = nil
            if dump(rule) == dump(step[2]) then
                at, found = i, found + 1
            end

            rule.id = id
        end

        check(found == 1, string.format('the Stock set of %s, step %d: the release has the row it names (%d): %s', job, n, found, dump(step[2])))
        if found == 1 then
            if step[1] == 'change' then
                table.remove(rules, at)
            end

            for i = 3, #step do
                table.insert(rules, at + i - 3, rowCopy(step[i]))
            end
        end
    end

    numbered(expected.sets[job].rules)
end

local jobs = {}
for _, sets in ipairs({ expected.sets, ours.sets }) do
    for job in pairs(sets) do
        jobs[job] = true
    end
end

for job in pairs(jobs) do
    local a, b = expected.sets[job] or { rules = {} }, ours.sets[job] or { rules = {} }
    local wrong = {}
    for i = 1, math.max(#a.rules, #b.rules) do
        if dump(a.rules[i]) ~= dump(b.rules[i]) then
            wrong[#wrong + 1] = string.format('\n    row %d expected: %s\n    row %d ours:     %s', i, dump(a.rules[i]), i, dump(b.rules[i]))
        end
    end

    check(#wrong == 0, string.format('the Stock set of %s: the release\'s rows and the stated changes, nothing else%s', job, table.concat(wrong)))
    check(a.name == b.name and dump(a.smnSettings) == dump(b.smnSettings), string.format('the Stock set of %s: the release\'s name and settings', job))
end

-- and what the server makes of them: the release's code on the release's sets with the stated changes
rel.E.package.preload[DEFAULTS] = function()
    return expected
end

for job = 1, 20 do
    compare(string.format('the Stock set of job %d', job), function(W)
        local R = W.E.require('modules/custom/lua/squad_rulesets')
        W.out[#W.out + 1] = dump(R.stockSet(job))
    end)
end

local RULE_LINES = { '1,PARTY,HPP_LT,50,,family,CURE,0', '1,SELF,MPP_LT,30,,ja,CONVERT,0', '1,TARGET,ALWAYS,0,,spell,STONE,3,75,',
                     '1,PARTY,HPP_LT,50,,family,CURE,0,,,,,,,,wo', '1,PARTY,HPP_LT,50,,family,CURE,0,,,,,,,,,Healing_gear',
                     '1,PARTY,HPP_LT,50,,family,CURE,0,,,,,,,,,,,,,,,,,,A,', '1,MAIN_TANK,HPP_LT,50,,family,CURE,0',
                     -- (v0.4.29) the start set (field 18), and the 28 fields of alliances
                     '1,PARTY,HPP_LT,50,,family,CURE,0,,,,,,,,,,Fast_cast', '1,PARTY,HPP_LT,50,,family,CURE,0,,,,,,,,,Healing_gear,Fast_cast',
                     '1,PARTY,HPP_LT,50,,family,CURE,0,,,,,,,,,,,,,,,,,,,A,' }
for i, line in ipairs(RULE_LINES) do
    compare(string.format('rule line decode/encode: %s', line), function(W)
        local G = W.E.require('modules/custom/lua/gambits_squad')
        local rule, why = G.decodeRule(line, i)
        W.out[#W.out + 1] = string.format('%s | %s', dump(rule), tostring(why))
        if rule ~= nil then
            W.out[#W.out + 1] = tostring(G.encodeRule(rule, i))
        end
    end)
end

local RULES = { { target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' } },
                { target = 'PARTY', conds = { { 'HPP_LT', 50 }, { 'HPP_LT', 60 }, { 'HPP_LT', 70 }, { 'HPP_LT', 80 }, { 'HPP_LT', 90 } }, action = { 'family', 'CURE' } },
                { target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' }, scope = 'ALLIANCE' },
                { target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' }, tactics = { 'zerg' } } }
-- a plain rule: compared as everything else
compare('rule 1 encode, and its problems', function(W)
    local G = W.E.require('modules/custom/lua/gambits_squad')
    local R = W.E.require('modules/custom/lua/squad_rulesets')
    W.out[#W.out + 1] = tostring(G.encodeRule(RULES[1], 1))
    local set = { format = R.SET_FORMAT, version = R.VERSION, id = 'x', name = 'X', job = 'WHM', num = 1, rules = { RULES[1] } }
    W.out[#W.out + 1] = table.concat(R.setProblems(set) or {}, ' / ')
end)

-- ---------------------------------------------------------------- 5b. the one stated difference: a saved row of alliances
-- (review 2, finding 1; review R1) A saved Rule Set with a row of alliances (more than 4 conditions, a scope, tactics),
-- alliances switched off. This build writes such a set as version 2 (R.setVersion), so the release refuses that set alone
-- (it ran a scope or tactics row as a plain one before). Ours: the set loads, the row is held: left out of play, kept, and
-- the player is told once per set. A set without such a row stays version 1, as the release writes it. "The release" of this
-- section is the last one before the alliance files (BEFORE): what a player has who goes back to it.
local before = boot('before', false)
local Roff = off.E.require('modules/custom/lua/squad_rulesets')
local function problemsOf(W, rule)
    local R = W.E.require('modules/custom/lua/squad_rulesets')
    local set = { format = R.SET_FORMAT, version = Roff.setVersion({ rules = { rule } }), id = 'x', name = 'X', job = 'WHM', num = 1, rules = { rule } }
    return table.concat(R.setProblems(set) or {}, ' / ')
end

check(Roff.setVersion({ rules = { RULES[1] } }) == 1 and problemsOf(before, RULES[1]) == '' and problemsOf(off, RULES[1]) == '',
    'a plain set: written as version 1, the release reads it')
for i = 2, 4 do
    check(Roff.setVersion({ rules = { RULES[1], RULES[i] } }) == 2 and problemsOf(before, RULES[i]):find('version 1', 1, true) ~= nil and problemsOf(off, RULES[i]) == '',
        string.format('rule %d (5 conditions / scope / tactics): written as version 2, the release refuses the set (%s), ours keeps it, the row held',
            i, problemsOf(before, RULES[i])))
end

check(Roff.heldRow(RULES[2]) and Roff.heldRow(RULES[3]) and Roff.heldRow(RULES[4]) and not Roff.heldRow(RULES[1]),
    'ours, off: the rows of alliances are held, a plain row is not')

for _, W in ipairs({ before, off }) do
    local St = W.E.require('modules/custom/lua/squad_rulesets_store')
    W.files[St.PATH] = St.serialize(setsFile(W, true))
end

-- the sets file through R.load, and a member that chose set 5 ("My WHM": cure, a tactics row, regen)
local function setFive(W)
    W.out, W.timers = {}, {}
    local R = W.E.require('modules/custom/lua/squad_rulesets')
    local store = R.load()
    local five = store.byNum[5]
    local m = { job = 3, level = 75, subJob = 4, subLevel = 37, owner = W.player }
    local usable, dropped = {}, {}
    if five ~= nil then
        usable, dropped = R.usableRules(five, m)
    end

    -- (as our build chose it before a downgrade: the number and the id's check number)
    R.select(W.player, 48, 3, five or { num = 5, id = 'held5' })

    local okF, built = pcall(R.forMob, W.mira)
    local okG, again = pcall(R.forMob, W.mira) -- (a second call: said once per set)
    return { loaded = five ~= nil, rows = five and #five.rules or 0, usable = #usable, dropped = dropped,
             built = okF and built and #built.rules or -1, again = okG and again and #again.rules or -1, told = table.concat(W.out, ' | ') }
end

local r5, o5 = setFive(before), setFive(off)
check(not r5.loaded and r5.built ~= 3 and r5.told:find('no longer usable', 1, true) ~= nil,
    string.format('the release: set 5 (version 2) is refused alone, the member runs its Stock set and is told: %d / %s', r5.built, r5.told))
check(o5.loaded and o5.rows == 3 and o5.usable == 2 and o5.built == 2 and o5.again == 2 and #o5.dropped == 1 and o5.dropped[1][1] == 2,
    string.format('ours, off: set 5 loads, the tactics row is left out and the other two run: %d / %d / %d', o5.rows, o5.usable, o5.built))
local _, toldTimes = o5.told:gsub('Rule Set 5 %(My WHM%): 1 rule needs alliances, which are switched off; it is left out%.', '')
check(toldTimes == 1, string.format('ours, off: the player is told once, in plain words: %s', o5.told))
check(r5.told:find('needs alliances', 1, true) == nil, 'the release says nothing of it')

-- the editor: "get 5" as the release asks it, and as this kit asks it ("h"); a save over set 5 keeps the held row
local function editor(W, line)
    W.out = {}
    W.commands.gsq.onTrigger(W.player, line)
    return table.concat(W.out, '\n')
end

local relGet, offGet = editor(before, 'get 40 5'), editor(off, 'get 41 5')
check(relGet:find('GSQ|40|err|missing', 1, true) ~= nil, 'the release: set 5 (version 2) is not offered to its editor: ' .. relGet:gsub('\n', ' / '))
check(offGet:find('GSQ|41|rule|2|1/1|?', 1, true) ~= nil and offGet:find('GSQ|41|rule|1|1/1|1,PARTY,HPP_LT,50', 1, true) ~= nil,
    'ours, off, the editor of the release (no "h"): the tactics row comes as "?", the others as they are: ' .. offGet:gsub('\n', ' / '))
local heldGet = editor(off, 'get 42 5 h')
check(heldGet:find('GSQ|42|held|2|PARTY -> family CURE', 1, true) ~= nil and heldGet:find('GSQ|42|end|3', 1, true) ~= nil,
    'this editor ("h"): the tactics row comes as held, at row 2: ' .. heldGet:gsub('\n', ' / '))
local function saveOverFive(W, token)
    local R = W.E.require('modules/custom/lua/squad_rulesets')
    local St = W.E.require('modules/custom/lua/squad_rulesets_store')
    local rev = St.rev(R.load().byNum[5])
    editor(W, string.format('w %d 1 1 5,%s,WHM,2,My_WHM;1,PARTY,HPP_LT,45,,,f,CURE,0;1,PARTY,HPP_LT,85,,,f,REGEN,0', token, tostring(rev)))
    local five = R.load().byNum[5]
    local rows = {}
    for _, rule in ipairs(five and five.rules or {}) do
        rows[#rows + 1] = string.format('%s%s', tostring(rule.cond and rule.cond[2] or '?'), rule.tactics and ' (tactics)' or '')
    end

    return table.concat(rows, ', ')
end

-- the release: its editor cannot reach set 5; a save of set 1 writes the file again with set 5 in it, unchanged
local function rawFive(W)
    local St = W.E.require('modules/custom/lua/squad_rulesets_store')
    local raw = St.readRaw()
    local five = raw and St.findByNum(raw, 5)
    return five and St.valueText(five) or 'none'
end

local fiveBefore = rawFive(before)
local relSt, relR = before.E.require('modules/custom/lua/squad_rulesets_store'), before.E.require('modules/custom/lua/squad_rulesets')
local relSave = editor(before, string.format('w 950 1 1 1,%s,WHM,1,Plain;1,PARTY,HPP_LT,40,,,f,CURE,0', tostring(relSt.rev(relR.load().byNum[1]))))
check(relSave:find('|err|', 1, true) == nil and relR.load().byNum[1].rules[1].cond[2] == 40 and fiveBefore ~= 'none' and rawFive(before) == fiveBefore,
    'the release: a save of set 1 goes through and set 5 stays in the file as it was: ' .. relSave:gsub('\n', ' / '))
local offSaved = saveOverFive(off, 951)
check(offSaved == '45, 30 (tactics), 85', 'ours, off: the held row is kept at its place: ' .. offSaved)

-- (review R2, R3, R4) set 6: plain 45, a tactics row, a Main tank row (no alliance key: the target alone needs alliances),
-- plain 85. An older Gambits (no "h") with alliances on or off, and this kit's ("h") with them on
local function putSix(W, extra)
    local R = W.E.require('modules/custom/lua/squad_rulesets')
    local St = W.E.require('modules/custom/lua/squad_rulesets_store')
    local rules = { { target = 'PARTY', cond = { 'HPP_LT', 45 }, action = { 'family', 'CURE' } },
                    { target = 'PARTY', cond = { 'HPP_LT', 30 }, action = { 'family', 'CURE' }, tactics = { 'zerg' } },
                    { target = 'MAIN_TANK', cond = { 'HPP_LT', 60 }, action = { 'family', 'CURE' } },
                    { target = 'PARTY', cond = { 'HPP_LT', 85 }, action = { 'family', 'REGEN' } } }
    for i = 1, extra or 0 do
        rules[#rules + 1] = { target = 'PARTY', cond = { 'HPP_LT', 10 + i }, action = { 'family', 'CURE' } }
    end

    local data = setsFile(W, true)
    data.sets[#data.sets + 1] = { format = R.SET_FORMAT, version = R.VERSION, id = 'six', name = 'Six', job = 'WHM', num = 6, owner = 4, rules = rules }
    W.files[St.PATH] = St.serialize(data)
end

-- a save over set 6 with these plain rows (the editor's rule texts) -> the read back, or the refusal
local function saveSix(W, token, texts)
    local R = W.E.require('modules/custom/lua/squad_rulesets')
    local St = W.E.require('modules/custom/lua/squad_rulesets_store')
    -- (the header, then three rules a part, as the editor splits a long save)
    local parts = { string.format('6,%s,WHM,%d,Six', tostring(St.rev(R.load().byNum[6])), #texts) }
    for i = 1, #texts, 3 do
        parts[#parts + 1] = table.concat(texts, ';', i, math.min(i + 2, #texts))
    end

    local reply = ''
    for seq, data in ipairs(parts) do
        reply = editor(W, string.format('w %d %d %d %s', token, seq, #parts, data))
    end

    if reply:find('|err|', 1, true) then
        return reply
    end

    local rows = {}
    for _, rule in ipairs(R.load().byNum[6].rules) do
        rows[#rows + 1] = string.format('%s%s', rule.target == 'MAIN_TANK' and 'MT ' or '', tostring(rule.cond and rule.cond[2] or '?'))
    end

    return table.concat(rows, ', ')
end

local PLAIN = { '1,PARTY,HPP_LT,40,,,f,CURE,0', '1,PARTY,HPP_LT,85,,,f,REGEN,0' }
for _, side in ipairs({ { W = on, name = 'on' }, { W = off, name = 'off' } }) do
    putSix(side.W)
    local got = editor(side.W, 'get 60 6')
    check(got:find('GSQ|60|rule|2|1/1|?', 1, true) ~= nil and got:find('GSQ|60|rule|3|1/1|?', 1, true) ~= nil and
        got:find('GSQ|60|rule|1|1/1|1,PARTY,HPP_LT,45', 1, true) ~= nil,
        string.format('alliances %s, an older editor (no "h"): both rows of alliances come as "?", the plain ones as they are: %s', side.name, got:gsub('\n', ' / ')))
    local saved = saveSix(side.W, 960, PLAIN)
    local version = side.W.E.require('modules/custom/lua/squad_rulesets').load().byNum[6].version
    check(saved == '40, 30, MT 60, 85' and version == 2,
        string.format('alliances %s, an older editor edits a plain row and saves: the rows of alliances stay, in place, the set is version 2 (R1): %s / %s',
            side.name, saved, tostring(version)))
end

-- this kit's editor ("h") with alliances on: it shows them, so a row it leaves out was deleted by the player
putSix(on)
local shown = editor(on, 'get 61 6 h')
check(shown:find('GSQ|61|rule|3|1/1|1,MAIN_TANK,HPP_LT,60', 1, true) ~= nil, 'alliances on, this editor ("h"): the Main tank row is shown: ' .. shown:gsub('\n', ' / '))
local deleted = saveSix(on, 961, PLAIN)
local plainAgain = on.E.require('modules/custom/lua/squad_rulesets').load().byNum[6].version
check(deleted == '40, 85' and plainAgain == 1,
    string.format('alliances on, this editor: rows it showed and the player deleted stay deleted, the set is version 1 again (R1): %s / %s', deleted, tostring(plainAgain)))

-- (review R4) the kept rows count toward the limit, and the refusal says so
putSix(on, 28)
editor(on, 'get 62 6')
local many = {}
for i = 1, 31 do
    many[i] = string.format('1,PARTY,HPP_LT,%d,,,f,CURE,0', i)
end

local refused = saveSix(on, 962, many)
check(refused:find('at most 32 rules: 31 of yours and 2 kept that need alliances', 1, true) ~= nil,
    'alliances on, an older editor, 31 rows + 2 kept: refused, saying the kept rows count: ' .. refused:gsub('\n', ' / '))

-- (2026-12-16, final review C) a store written by an alliances-on build whose rule names the sleep adds switch (tactics =
-- { 'sleepadds' }, its only key of alliances), read with alliances off: nothing is converted, the rule stays a row of alliances,
-- held (left out of play, kept), exactly as before the switch was removed; with alliances on the name goes and the rule runs
local function putSleepy(W)
    local R = W.E.require('modules/custom/lua/squad_rulesets')
    local St = W.E.require('modules/custom/lua/squad_rulesets_store')
    local data = setsFile(W, true)
    data.sets[#data.sets + 1] = { format = R.SET_FORMAT, version = 2, id = 'sleepy', name = 'Sleepy', job = 'WHM', num = 7, owner = 4,
        rules = { { target = 'PARTY', cond = { 'HPP_LT', 45 }, action = { 'family', 'CURE' } },
                  { target = 'PARTY', cond = { 'HPP_LT', 30 }, action = { 'family', 'CURE' }, tactics = { 'sleepadds' } } } }
    W.files[St.PATH] = St.serialize(data)
    return R
end

local offR = putSleepy(off)
local offSeven = offR.load().byNum[7]
local offUsable = offSeven ~= nil and offR.usableRules(offSeven, { job = 3, level = 75, subJob = 4, subLevel = 37, owner = off.player }) or {}
check(offSeven ~= nil and offSeven.rules[2].tactics ~= nil and offSeven.rules[2].tactics[1] == 'sleepadds' and offR.heldRow(offSeven.rules[2]) and #offUsable == 1,
    'ours, off: a stored "only while sleepadds" rule is not converted: a row of alliances, held, the plain row runs (as before this change)')
local onR = putSleepy(on)
local onSeven = onR.load().byNum[7]
check(onSeven ~= nil and onSeven.rules[2].tactics == nil and not onR.heldRow(onSeven.rules[2]), 'ours, on: the name goes and the rule runs by its conditions')

-- ---------------------------------------------------------------- 6. the settings file's keys
local function keys(text)
    local out = {}
    for key in tostring(text):gmatch('\n%s+([A-Z][A-Z0-9_]+)%s*=') do
        out[key] = true
    end

    return out
end

local relKeys, ourKeys = keys(gitRead('settings/default/main.lua')), keys(diskRead('settings/default/main.lua'))
local extra, missing = {}, {}
for key in pairs(ourKeys) do
    if not relKeys[key] then
        extra[#extra + 1] = key
    end
end

for key in pairs(relKeys) do
    if not ourKeys[key] then
        missing[#missing + 1] = key
    end
end

table.sort(extra)
check(#missing == 0 and #extra == 1 and extra[1] == 'SQUAD_BODIES',
    string.format('settings/default/main.lua: the release\'s keys and the launcher\'s Squadmates (extra %s, missing %s)', table.concat(extra, ' '), table.concat(missing, ' ')))

-- ---------------------------------------------------------------- the control: with alliances on, ours must differ
check(onDiffers > 0, string.format('control: with alliances ON %d inputs answer differently (the test sees differences)', onDiffers))

realPrint(string.format('Inputs compared for real: %d', real))
realPrint(string.format('Inputs equal only up to a stand-in error (not counted as passed): %d', #erred))
realPrint(string.format('  %s', table.concat(erred, '; ')))
realPrint(string.format('Inputs different: %d%s', #differing, #differing > 0 and string.format(' (%s)', table.concat(differing, '; ')) or ''))
realPrint(string.format('Files not reached (they did not load on the stand-ins; the same on both sides): %d', #off.notReached))
for _, why in ipairs(off.notReached) do
    realPrint(string.format('  %s', why))
end
realPrint('Not compared here (stand-ins cannot show it; for a server run): the bots\' own reading of party chat (bots.lua,')
realPrint('  C++ BotChat), the engine (rules running, positions, follow, invites), recruits at log in, the Squads menu panel lines.')
print = realPrint
print(string.format('test_alliance_off_release: %d passed, %d failed (%d inputs differ from %s; %d differ with alliances on)',
    passed, failed, differs, TAG, onDiffers))
if failed > 0 then
    os.exit(1)
end
