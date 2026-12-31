-- (2026-12-17) A character gets another name, and the alliance plans follow: the real squad_recruits.lua (the renames: a squadmate
-- renamed with !squad rename, its character at the next log in, a character that takes its own name back, a bot player that gives
-- its name away, the undo of that, a new character that gets another name than its card) with the real alliance.lua,
-- alliance_form.lua, alliance_calls.lua, alliance_plans.lua and alliance_members.lua on stand-ins for the map server. Checked: the
-- seat and its settings, roles and turn orders, rows of the Defaults, lists of the tactics, macro lines, saved plans of players who
-- are away, the live record, the run, the mirror, the In force commands; and nothing at all with alliances switched off.
--   luajit test_alliance_rename.lua <server root>
local ROOT = assert(arg[1], 'usage: test_alliance_rename.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local realPrint, logs = print, {}
print = function(s) logs[#logs + 1] = tostring(s) end
package.path = ROOT .. '/?.lua;' .. package.path
local TMP = os.getenv('TEMP') or os.getenv('TMP') or '.'
local STATE, RENAMES = TMP .. '/test_alliance_rename_state.lua', TMP .. '/test_alliance_rename_renames.txt'
local function cleanUp() for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp', RENAMES }) do os.remove(p) end end
cleanUp()

-- ---------------------------------------------------------------- the map server
local now, bots, online, vars, players, mates, renameFails = 1000, {}, {}, {}, {}, {}, {}
local JOB = { WAR = 1, MNK = 2, WHM = 3, BLM = 4, RDM = 5, THF = 6, PLD = 7, DRK = 8, BST = 9, BRD = 10, RNG = 11, SAM = 12, NIN = 13 }
GetSystemTime = function() return now end
BotIsBot = function(id) return id >= 16000000 end
BotList = function()
    local out = {}
    for id, b in pairs(bots) do out[id] = { name = b.name, online = online[id] == true } end
    return out
end
BotIsOnline = function(id) return online[id] == true end
BotNameTaken = function(name)
    for _, b in pairs(bots) do if b.name:lower() == name:lower() then return true end end
    return false
end
BotRename = function(id, name)
    if renameFails[name] then return false, 'the database said no' end
    if online[id] then return false, 'it is online' end
    if BotNameTaken(name) then return false, 'that name is taken' end
    bots[id].name = name
    return true, 'renamed'
end
local nextId = 16000900
BotCreateSquad = function(name)
    if BotNameTaken(name) then return 0, 'that name is taken' end
    nextId = nextId + 1
    bots[nextId] = { name = name }
    return nextId, 'made'
end
BotLogout = function(id) online[id] = nil end
BotLogin, BotJoinParty, BotPlace, BotAllianceJoin, BotLeaveParty = function() return true end, function() return true end, function() return true end,
    function() return true end, function() end
BotChat = function() end
SetSquadJob = function() end
GetCharVar = function(id, k) return (vars[id] or {})[k] or 0 end
SetCharVar = function(id, k, v) vars[id] = vars[id] or {}; vars[id][k] = v ~= 0 and v or nil end
local serverVars = {}
GetServerVariable = function(k) return serverVars[k] or 0 end
SetServerVariable = function(k, v) serverVars[k] = v end
GetSpell = function() return { getLevel = function() return 0 end } end
GetMobByID = function() return nil end
GetSquad = function(pid)
    local out = {}
    for id, m in pairs(mates) do
        if m.owner == pid then out[#out + 1] = { id = id, slot = m.slot, name = m.name, race = 1, face = 1, mjob = 3, sjob = 0, nation = 0, jobs = {} } end
    end
    table.sort(out, function(a, b) return a.slot < b.slot end)
    return out
end

local function entity(id, name, job)
    local e = { id = id, vars = {}, charVars = {}, told = {}, timers = {}, job = job or 1 }
    function e:getID() return self.id end
    function e:getName() return bots[id] ~= nil and bots[id].name or name end
    function e:getPacketName() return self:getName() end
    function e:getObjType() return 1 end
    function e:getMainJob() return self.job end
    function e:getSubJob() return 0 end
    function e:getMainLvl() return 75 end
    function e:getSubLvl() return 0 end
    function e:getGMLevel() return 0 end
    function e:getZoneID() return 100 end
    function e:getPos() return { x = 0, y = 0, z = 0, rot = 0 } end
    function e:isAlive() return true end
    function e:isDead() return false end
    function e:isEngaged() return false end
    function e:isInMogHouse() return false end
    function e:hasStatusEffect() return false end
    function e:hasSpell() return false end
    function e:hasRecast() return false end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    function e:setLocalVar(k, v) self.vars[k] = v end
    function e:getCharVar(k) return self.charVars[k] or 0 end
    function e:setCharVar(k, v) self.charVars[k] = v ~= 0 and v or nil end
    function e:getCharVarsWithPrefix() return {} end
    function e:getParty() return self.party or { self } end
    function e:getPartyWithTrusts() return self:getParty() end
    function e:getAlliance() return self.alliance or self:getParty() end
    function e:getPartyLeader() return self.party ~= nil and self.party[1] or nil end
    function e:checkSoloPartyAlliance() return (self.alliance and 2) or (self.party and 1) or 0 end
    function e:getCursorTarget() return nil end
    function e:getTarget() return nil end
    function e:getInstance() return nil end
    function e:addListener() end
    function e:printToPlayer(text) self.told[#self.told + 1] = text end
    function e:timer(ms, fn) self.timers[#self.timers + 1] = { ms = ms, fn = fn } end
    return e
end
GetPlayerByID = function(id) return players[id] end
GetEntityByID = GetPlayerByID
GetPlayerByName = function() return nil end

local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = { new = function() return { addOverride = function(_, what, fn) overrides[what] = overrides[what] or {}; table.insert(overrides[what], fn) end } end }
    return true
end
super = function() end
package.preload['modules/custom/lua/bots_friends'] = function() return { friendsOf = function() return {} end, botsOf = function() return {} end, isFriendBot = function() return false end } end
package.preload['modules/custom/lua/bots_life'] = function() return { logOut = function(id) BotLogout(id) end } end
package.preload['modules/custom/lua/bots_born'] = function() return { pin = function() return true, true end, unpin = function() end, of = function(b) return b:getName() end } end
package.preload['modules/custom/lua/bots_story'] = function() return { rename = function() return true end, of = function() return {} end } end
local disk = {}
local fs = { exists = function(p) return disk[p] ~= nil end, read = function(p) return disk[p] end, write = function(p, t) disk[p] = t return true end,
    rename = function(a, b) disk[b], disk[a] = disk[a], nil return true end, remove = function(p) disk[p] = nil return true end,
    replace = function(a, b) disk[b], disk[a] = disk[a], nil return true end }

xi = { recruits = { STATE_PATH = STATE, RENAMES_PATH = RENAMES }, settings = { main = { SQUAD_BODIES = 2, SQUAD_ALLIANCES = 1 } }, job = JOB, objType = { PC = 1, TRUST = 2, MOB = 3 },
    effect = { WEAKNESS = 1, MOUNTED = 2, LEVEL_SYNC = 3 }, recast = { MAGIC = 1, ABILITY = 2 }, msg = { channel = { SYSTEM_3 = 6 } }, immunity = {}, treasurePool = {},
    element = { FIRE = 1, ICE = 2, WIND = 3, EARTH = 4, THUNDER = 5, WATER = 6, LIGHT = 7, DARK = 8 }, magic = { spell = {}, spellFamily = {} }, mobSkill = {},
    jobAbility = {}, bots = {}, v2 = { party = {}, pace = { beside = function() return 1, 0, 1 end }, requests = { mob = function() return nil end } },
    module = { registerCommand = function() end } }
local ON, PLANS = true, true
xi.squad = { MAX_SLOTS = 18, alliancesOn = function() return ON end, plansOn = function() return PLANS end, howNew = function() return 'how' end,
    plansClassic = function() return 'Squadmates V2 is unavailable.' end }
local function load(rel) return assert(loadfile(ROOT .. '/modules/custom/' .. rel))() end
load('tests/squad_body_fixture.lua')
load('lua/squad_recruits.lua')
load('v2/words.lua')
for _, file in ipairs({ 'alliance', 'alliance_form', 'alliance_calls', 'alliance_plans', 'alliance_members' }) do load(string.format('lua/%s.lua', file)) end
local R, A = xi.recruits, xi.alliance
local F, C, plans, S = A.form, A.calls, A.plans, A.memberSettings
plans.files = function() return fs end
check(type(plans.characterRenamed) == 'function' and type(S.mateRenamed) == 'function' and type(R.tellPlans) == 'function', 'the files load together')

-- ---------------------------------------------------------------- the world of a check
local st = R.loadState()
local you
local function world()
    bots, online, vars, players, mates, renameFails, disk, logs = {}, {}, {}, {}, {}, {}, {}, {}
    for id in pairs(st) do st[id] = nil end
    for _, map in ipairs({ A.records, A.index, A.cache, F.runs, F.mirrors, F.filled, plans.unwritten, plans.written, plans.pointed, plans.looked, plans.tanks, plans.unread, plans.failed }) do
        for k in pairs(map) do map[k] = nil end
    end
    ON, PLANS = true, true
    xi.settings.main.SQUAD_BODIES = 2
    you = entity(22, 'Player')
    players[22] = you
end
local function mate(id, name, slot, charId, charName, owner)
    owner = owner or 22
    mates[id] = { owner = owner, slot = slot, name = name }
    if charId ~= nil then
        bots[charId] = { name = charName }
        st[charId] = { owner = owner, at = 1, out = 1, name = charName, mj = 3, ml = 75, sj = 0, sl = 0, ws = {}, mate = id, built = 1, off = 0, snap = '', g = 0,
            seen = os.time(), on = 'x', mn = name, lk = 257 }
    end
end
local BASE = { 'follow', 'join defend', 'engagedist 20', 'tankpos front', 'meleepos behind', 'rangedpos any', 'spacing 3', 'raisewait 3', 'getup now', 'weakness rest', 'rest on', 'restfight off' }
-- a plan that names `who` in every place a plan has, beside Koten and Paku
local function planOf(who, name)
    local rows = {}
    for _, row in ipairs(BASE) do rows[#rows + 1] = row end
    for _, row in ipairs({ '%s restfight 40', 'koten and %s hold magic', 'pt2 follow far' }) do rows[#rows + 1] = row:format(who) end
    return plans.clean({ name = name, rowOrder = 1, lineup = { { 'koten', who }, { 'paku' }, {} },
        slots = { { { name = 'koten', auto = true, job = 'PLD' }, { name = who, job = 'WHM', sub = 'BLM', s = { WHM = { range = 3, wait = 2 } }, proles = { WHM = 'H' }, getup = 'call' } },
            { { name = 'paku', auto = true, job = 'BLM' } }, {} },
        roles = { healers = { who, 'paku' }, raisers = { 'paku', who }, tanks = { 'koten' } }, defaultCalls = rows,
        tactics = { air = { about = 'x', on = { who .. ' away 15', 'kill ' .. who, 'tank swap ' .. who, 'tactic ' .. who } } },
        macros = { string.format('/p %s hold', who), string.format('/ma "Haste" %s', (who:gsub('^%l', string.upper))), string.format('/ma "%s II" <t>', who) } }, true)
end
local function text(plan)
    local out = {}
    for party = 1, 3 do
        out[#out + 1] = table.concat(plan.lineup[party], ',')
        for place = 1, 6 do
            local s = plan.slots[party][place]
            if s ~= nil then out[#out + 1] = string.format('%d.%d=%s', party, place, tostring(s.name)) end
        end
    end
    for _, role in ipairs({ 'healers', 'raisers', 'tanks' }) do out[#out + 1] = string.format('%s:%s', role, table.concat(plan.roles[role] or {}, ',')) end
    for n = 13, #plan.defaultCalls do out[#out + 1] = plan.defaultCalls[n] end
    out[#out + 1] = table.concat((plan.tactics.air or { on = {} }).on, ';')
    out[#out + 1] = table.concat(plan.macros, ';')
    return table.concat(out, ' | ')
end
local function expected(who)
    local cap = who:gsub('^%l', string.upper)
    return function(old)
        return string.format('koten,%s | 1.1=koten | 1.2=%s | paku | 2.1=paku |  | healers:%s,paku | raisers:paku,%s | tanks:koten | %s restfight 40 | koten and %s hold magic | '
            .. 'pt2 follow far | %s away 15;kill %s;tank swap %s;tactic %s | /p %s hold;/ma "Haste" %s;/ma "%s II" <t>', who, who, who, who, who, who, who, old, who, old, who, cap, old)
    end
end
local function keep(owner, plan) check(plans.keep(owner, plan.name, plan), 'the plan is kept') end
local function kept(owner, name) return plans.saved(plans.readStore(), owner, name).plan end

-- ---------------------------------------------------------------- 1. !squad rename: the card now, the character at its next log in
world()
mate(1, 'Mira', 1, 16000101, 'Mira')
A.usePlan(you, planOf('mira', 'general'))
keep(22, planOf('mira', 'sky'))
keep(22, planOf('mira', 'general'))
S.mateRenamed(you, { id = 1, slot = 1, name = 'Mira' }, 'Zelda')
mates[1].name, st[16000101].mn = 'Zelda', 'Zelda'
check(text(A.plan(you)) == expected('mira')('mira'), 'renamed, its character not yet: the plans keep the name it has in the world: ' .. text(A.plan(you)))
check(R.followRename(16000101, st[16000101], BotList()) == true and bots[16000101].name == 'Zelda', '(its next log in: the character is Zelda)')
check(text(A.plan(you)) == expected('zelda')('mira'), 'the plan in use: every place follows; a monster, a tactic and a spell of that name do not: ' .. text(A.plan(you)))
check(text(kept(22, 'sky')) == expected('zelda')('mira') and text(kept(22, 'general')) == expected('zelda')('mira'), 'the saved plans too, the one in use as well')
local slot = A.plan(you).slots[1][2]
check(slot.s.WHM.range == 3 and slot.s.WHM.wait == 2 and slot.proles.WHM == 'H' and slot.getup == 'call' and slot.sub == 'BLM', 'its seat keeps its settings per job')

-- its character gets a letter (the name is held by a recruited bot), the owner away (no player, the record stays)
world()
mate(1, 'Mira', 1, 16000101, 'Mira')
bots[16000300] = { name = 'Zelda' }
A.usePlan(you, planOf('mira', 'general'))
plans.tanks[22] = { 'koten', 'mira' }
players[22] = nil
mates[1].name, st[16000101].mn = 'Zelda', 'Zelda'
check(R.followRename(16000101, st[16000101], BotList()) == true and bots[16000101].name == 'Zeldaa', '(the name is taken: Zeldaa)')
check(text(A.records[22].plan) == expected('zeldaa')('mira') and plans.tanks[22][2] == 'zeldaa' and plans.unwritten[22] ~= nil,
    'the owner is between areas: the record follows, and is written when the player is back: ' .. text(A.records[22].plan))

-- a squadmate with no character yet: the plans know it by its card, which is renamed now
world()
mate(1, 'Mira', 1)
keep(22, planOf('mira', 'sky'))
S.mateRenamed(you, { id = 1, slot = 1, name = 'Mira' }, 'Zelda')
check(text(kept(22, 'sky')) == expected('zelda')('mira') and A.records[22] == nil, 'no character yet: the card\'s new name at once, and no record is made')
-- ... to the name of a bot player the plan has already
world()
mate(1, 'Mira', 1)
bots[16000300] = { name = 'Paku' }
keep(22, planOf('mira', 'sky'))
S.mateRenamed(you, { id = 1, slot = 1, name = 'Mira' }, 'Paku')
check(text(kept(22, 'sky')) == expected('mira')('mira') and (you.told[1] or ''):find('Another Paku is in your plan sky already', 1, true) ~= nil,
    'a bot player of the new name stands in the plan: both keep their places, and the player is told: ' .. tostring(you.told[1]))
-- ... to the name of another squadmate's card, neither with a character: both keep their places and settings
world()
mate(1, 'Mira', 1)
mate(2, 'Koten', 2)
local two = planOf('mira', 'sky')
two.slots[1][1].s = { PLD = { range = 1 } }
keep(22, two)
S.mateRenamed(you, { id = 1, slot = 1, name = 'Mira' }, 'Koten')
check(text(kept(22, 'sky')) == expected('mira')('mira') and kept(22, 'sky').slots[1][1].s.PLD.range == 1 and
    (you.told[1] or ''):find('Another Koten is in your plan sky already: Mira keeps its place there under its old name', 1, true) ~= nil,
    'another squadmate\'s card has the new name: nobody loses its seat, and the player is told: ' .. tostring(you.told[1]))
-- ... called then: its new character (Kotena: the name is taken by the other one's) does not take the other one's seat
mates[1].name = 'Koten'
bots[16000102] = { name = 'Koten' }
st[16000102] = { owner = 22, at = 1, out = 0, name = 'Koten', mj = 7, ml = 75, sj = 0, sl = 0, ws = {}, mate = 2, built = 1, off = 0, snap = '', g = 0, seen = os.time(), on = 'x', mn = 'Koten', lk = 257 }
check(R.enlist(you, '1') == true and kept(22, 'sky').lineup[1][1] == 'koten' and kept(22, 'sky').slots[1][1].s.PLD.range == 1, 'two cards of one name: the seat stays the other one\'s: ' .. text(kept(22, 'sky')))
-- ... and one that has its character under another name, in a plan that still says the card's
world()
mate(1, 'Mira', 1, 16000101, 'Mirao')
keep(22, planOf('mira', 'sky'))
S.mateRenamed(you, { id = 1, slot = 1, name = 'Mira' }, 'Zelda')
check(text(kept(22, 'sky')) == expected('mirao')('mira'), 'a plan that has it under its card\'s name takes its character\'s: ' .. text(kept(22, 'sky')))

-- ---------------------------------------------------------------- 2. its own name back, held by a bot player in several plans
world()
mate(1, 'Mira', 1, 16000101, 'Miraa')
bots[16000300] = { name = 'Mira' } -- (a bot player of the world, in the plans of three players)
local both = planOf('miraa', 'general')
both.lineup[3] = { 'mira' }
both.slots[3][1] = { name = 'mira', auto = true, job = 'BRD' }
both.roles.sleepers = { 'mira' }
table.insert(both.defaultCalls, 'mira hold')
A.usePlan(you, both)
keep(30, planOf('mira', 'sea'))               -- (a player who is away: the bot)
mate(9, 'Mira', 1, 16000401, 'Mirau', 31)     -- (a player whose own squadmate has that card name ...)
local third = planOf('mira', 'dyna')          -- (... and the plan says "mira": the squadmate, as alliance_form.lua F.find reads it)
keep(31, third)
check(R.nameBack(16000101, st[16000101], you, {}, nil) == true and bots[16000101].name == 'Mira' and bots[16000300].name == 'Mirao', '(Mira has its own name, the bot is Mirao): ' .. bots[16000300].name)
local mine = A.plan(you)
check(mine.lineup[1][2] == 'mira' and mine.lineup[3][1] == 'mirao' and mine.slots[3][1].name == 'mirao' and mine.slots[1][2].name == 'mira' and mine.slots[1][2].getup == 'call' and
    mine.roles.sleepers[1] == 'mirao' and mine.roles.healers[1] == 'mira' and mine.defaultCalls[#mine.defaultCalls] == 'mirao hold' and mine.defaultCalls[13] == 'mira restfight 40',
    'the player\'s plan has both: each keeps its own places under its new name: ' .. text(mine))
check(text(kept(30, 'sea')) == expected('mirao')('mira'), 'another player, away: the plan follows the bot')
check(text(kept(31, 'dyna')) == expected('mira')('mira'), 'a player whose squadmate is meant: nothing changes')

-- the character cannot take the name after all: the bot has its name back, and so do the plans
world()
mate(1, 'Mira', 1, 16000101, 'Miraa')
bots[16000300] = { name = 'Mira' }
keep(30, planOf('mira', 'sea'))
A.usePlan(you, planOf('miraa', 'general'))
local rename = BotRename
BotRename = function(id, name)
    if id == 16000101 then return false, 'the database said no' end
    return rename(id, name)
end
check(R.nameBack(16000101, st[16000101], you, {}, nil) == false and bots[16000300].name == 'Mira', '(undone)')
BotRename = rename
check(text(kept(30, 'sea')) == expected('mira')('mira') and text(A.plan(you)) == expected('miraa')('miraa'), 'the undo: the plans are as they were: ' .. text(kept(30, 'sea')))

-- the plan in use holds the bot itself (the mirror knows its id), and the player has a squadmate of that card name at home
world()
mate(1, 'Mira', 1)
bots[16000300] = { name = 'Mira' }
A.usePlan(you, planOf('mira', 'general'))
F.mirrors[22] = { ids = { mira = 16000300 }, leaving = {}, coming = { mira = true }, cannot = {}, wantId = {}, outside = {} }
check(R.enlist(you, '1') == true and bots[16000300].name == 'Miraa', '(the squadmate\'s new character is Mira, the bot Miraa)')
check(text(A.plan(you)) == expected('miraa')('mira') and F.mirrors[22].ids.miraa == 16000300 and F.mirrors[22].ids.mira == nil and F.mirrors[22].coming.miraa,
    'the live record knows who is meant: the bot\'s seat follows the bot: ' .. text(A.plan(you)))
-- ... and with nobody out it is the squadmate, which keeps its seat
world()
mate(1, 'Mira', 1)
bots[16000300] = { name = 'Mira' }
A.usePlan(you, planOf('mira', 'general'))
check(R.enlist(you, '1') == true and text(A.plan(you)) == expected('mira')('mira'), 'lined up by the squadmate\'s name: its seat stays its own')

-- a new character that gets another name than its card (the holder keeps the name)
world()
mate(1, 'Mira', 1)
mate(9, 'Mira', 1, 16000401, 'Mira', 31)
A.usePlan(you, planOf('mira', 'general'))
check(R.enlist(you, '1') == true and text(A.plan(you)) == expected('miraa')('mira'), 'its character is Miraa: the seat made for its card is its own under that name: ' .. text(A.plan(you)))

-- a bot that gives way takes no name that is on a squad card, of this player or of one who has plans, also with no character yet
world()
mate(1, 'Mira', 1)
mate(2, 'Miraa', 2)
mate(9, 'Mirao', 1, nil, nil, 31)
bots[16000300] = { name = 'Mira' }
keep(31, planOf('mirao', 'dyna'))
local reads, getSquad = 0, GetSquad
GetSquad = function(pid) reads = reads + 1 return getSquad(pid) end
check(next(R.cardNames(st, 22)) ~= nil and reads == 2, '(one read a player: ' .. reads .. ')')
GetSquad = getSquad
check(R.enlist(you, '1') == true and bots[16000300].name ~= 'Miraa' and bots[16000300].name ~= 'Mirao' and bots[16000300].name ~= 'Mira',
    'the bot\'s new name is on nobody\'s card: ' .. bots[16000300].name)
check(text(kept(31, 'dyna')) == expected('mirao')('mirao'), 'and the seat of the other player\'s card is its own')

-- ---------------------------------------------------------------- 3. the live side, and a name the plan has already
world()
mate(1, 'Mira', 1, 16000101, 'Miraa')
local live = planOf('miraa', 'general')
live.lineup[3] = { 'mira' } -- (a member that is gone: nobody has the name)
live.slots[3][1] = { name = 'mira', job = 'BRD', s = { BRD = { range = 1 } } }
live.roles.stunners = { 'mira', 'miraa' }
table.insert(live.defaultCalls, 'mira restfight 20')
A.usePlan(you, live)
local c = A.record(you)
c.members[16000101] = { party = 1, name = 'miraa', seq = 1, joined = true }
c.roleSet = { miraa = { before = 0, value = 4 } }
c.roleClear = { miraa = true }
c.orders = { ['koten_miraa|hold'] = { who = 'koten_miraa', kind = 'hold', line = 'Miraa and Koten hold', said = 'hold', ids = { [16000101] = true }, back = {} } }
F.runs[22] = { id = 22, state = 'formed', want = { [16000101] = { party = 1, name = 'miraa', show = 'Miraa', kind = 'recruit', at = 1 } }, names = {}, issues = {}, said = {} }
F.filled[22] = 'koten,miraa|paku|'
check(R.nameBack(16000101, st[16000101], you, {}, nil) == true, '(Miraa is Mira)')
check(table.concat(c.plan.lineup[3], ',') == '' and c.plan.slots[3][1].name == nil and c.plan.slots[3][1].job == 'BRD' and c.plan.slots[3][1].s == nil and c.plan.lineup[1][2] == 'mira' and
    table.concat(c.plan.roles.stunners, ',') == 'mira' and not table.concat(c.plan.defaultCalls, ';'):find('restfight 20', 1, true),
    'the new name was in the plan already, nobody\'s: the member keeps its own place, the other is open: ' .. text(c.plan))
check(c.members[16000101].name == 'mira' and c.roleSet.mira ~= nil and c.roleSet.miraa == nil and c.roleClear.mira and F.runs[22].want[16000101].name == 'mira' and
    F.runs[22].want[16000101].show == 'Mira' and F.filled[22] == 'koten,mira|paku|', 'the record, the run and the filled line-up follow')
local order = c.orders['koten_mira|hold']
check(order ~= nil and order.who == 'koten_mira' and order.line == 'Mira and Koten hold' and c.orders['koten_miraa|hold'] == nil, 'a command in force keeps its members, under the new name')

-- names that are words: a job word of a member that is lined up is the member; a call's word would make another call
check(plans.renameInLine('sam hold', 'sam', 'zelda', true) == 'zelda hold' and plans.renameInLine('sam hold', 'sam', 'zelda', false) == 'sam hold', 'a member called Sam, and the job')
check(plans.renameInLine('mira hold magic', 'mira', 'hold', true) == 'mira hold magic', 'a new name that is a call\'s word: the row is left as it was')
check(plans.renameInLine('MIRA and Koten hold', 'mira', 'zelda', true) == 'Zelda and Koten hold', 'capitals')

-- ---------------------------------------------------------------- 4. a bot in party 2 of a player's alliance does not give way
world()
bots[16000300], online[16000300] = { name = 'Mira' }, true
local body = entity(16000300)
players[16000300] = body
body.party = { body }
check(R.canGiveWay(16000300, BotList()) == true, '(a bot by itself gives way)')
body.alliance = { you, body }
local ok, why = R.canGiveWay(16000300, BotList())
check(ok == false and why == 'it is in Player\'s alliance', 'its own party holds bots only, but it fights in a player\'s alliance: ' .. tostring(why))

-- ---------------------------------------------------------------- 5. alliances switched off: nothing is loaded, nothing is written
world()
mate(1, 'Mira', 1, 16000101, 'Miraa')
keep(22, planOf('miraa', 'general'))
local before, alliance = disk[plans.PATH], xi.alliance
xi.alliance = nil
check(R.nameBack(16000101, st[16000101], you, {}, nil) == true and disk[plans.PATH] == before, 'switched off: the character has its name, the plans\' file is not touched')
xi.alliance = alliance

-- ---------------------------------------------------------------- 6. a Classic squad is told once a log in why it has no plans
world()
mate(1, 'Mira', 1)
PLANS = false
local onGameIn = overrides['xi.player.onGameIn'][#overrides['xi.player.onGameIn']]
local function logIn(zoning)
    you.timers, you.told = {}, {}
    onGameIn(you, false, zoning)
    for _, t in ipairs(you.timers) do t.fn(you) end
    local n = 0
    for _, line in ipairs(you.told) do
        n = n + (line == 'Squadmates V2 is unavailable.' and 1 or 0)
    end
    return n
end
check(logIn(false) == 1 and logIn(true) == 0 and logIn(false) == 1, 'one line at each log in, none on the way between areas: ' .. table.concat(you.told, ' | '))
PLANS = true
check(logIn(false) == 0, 'New squadmates: nothing')
PLANS, mates = false, {}
check(logIn(false) == 0, 'no squadmates: nothing')

-- ---------------------------------------------------------------- 7. !squad rename: plans that could not follow are in the log
do
    local file = assert(io.open(ROOT .. '/modules/custom/lua/squad.lua', 'rb'))
    local source = file:read('*a'):gsub('\r\n', '\n')
    file:close()
    local from = assert(source:find("        local oldName = mate.name\n", 1, true))
    local chunk = assert(loadstring('local player, mate, arg2, chatSend = ...\n' .. source:sub(from, select(2, source:find("chatSend('RENAME', oldName, arg2)\n", from, true)))))
    local real, card = S.mateRenamed, { id = 1, slot = 1, name = 'Mira' }
    S.mateRenamed = function() error('broken') end
    chunk(you, card, 'Zelda', function() end)
    S.mateRenamed = real
    check(card.name == 'Zelda' and (logs[#logs] or ''):find('[squad] the alliance plans could not follow Mira, now Zelda: ', 1, true) == 1, 'renamed all the same, and the log says why: ' .. tostring(logs[#logs]))
    logs[#logs] = nil
end

local bad = {}
for _, l in ipairs(logs) do bad[#bad + 1] = (l:find('attempt to', 1, true) or l:find('could not follow', 1, true)) and l or nil end
check(#bad == 0 and plans.errors == 0, 'no error: ' .. table.concat(bad, ' | '))
cleanUp()
print = realPrint
print(string.format('test_alliance_rename: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
