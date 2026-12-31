-- squad_puppet.lua through squad.lua's own command (2026-12-03): !squad puppet, !squad give <attachment>, !squad unlocked
-- and the menu's "puppet ui" lines, with the real squad.lua (its test hooks), the real squad_puppet.lua and the item
-- functions from the repository's SQL seed files (as test_squad_item_commands.lua). No server, no database.
--   luajit test_squad_puppet_command.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                        <server>/scripts/enum/job_ability.lua <server>/sql
local LUA, GAMBITS, JA_ENUM, SQL = arg[1], arg[2], arg[3], arg[4]
assert(LUA and GAMBITS and JA_ENUM and SQL, 'usage: test_squad_puppet_command.lua <lua folder> gambits.lua job_ability.lua <sql>')
local here = (arg[0]:match('^(.*)[/\\][^/\\]*$') or '.')
local F = dofile(here .. '/squad_item_names_fixture.lua').load(SQL)

local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', tostring(label), '\n') end end
local function section(n) io.write('\n== ', n, '\n') end
local function has(text, needle) return tostring(text):find(needle, 1, true) ~= nil end

local LOG = {}
print = function(...) local p = {} for i = 1, select('#', ...) do p[#p + 1] = tostring((select(i, ...))) end LOG[#LOG + 1] = table.concat(p, '\t') end

-- ---------------------------------------------------------------- the server bits squad.lua needs at load
dofile(GAMBITS)
local function registry(first)
    local nextId = first
    return setmetatable({}, { __index = function(self, name)
        if type(name) ~= 'string' then return nil end
        local id = nextId; nextId = nextId + 1; rawset(self, name, id); return id
    end })
end
xi = { module = { registerCommand = function() end }, objType = { PC = 1, TRUST = 2, MOB = 3 },
       animation = { NONE = 0, ATTACK = 1, HEALING = 33 }, settings = { map = { EXP_RATE = 1, SUBJOB_RATIO = 1 }, main = { RESTRICT_CONTENT = 1, ENABLE_SOA = 0 } } }
setmetatable(xi, { __index = function(t, k) local v = setmetatable({}, { __index = function() return 0 end }) rawset(t, k, v) return v end })
xi.recruits = {} -- the optional recruits module is absent in this fixture
xi.mobMod = { TRUST_DISTANCE = 77 }
xi.trust = { movementType = { NO_MOVE = -1, NON_COMBAT = -2, MELEE = 0, MID_RANGE = 6, LONG_RANGE = 12 } }
xi.magic = { spellFamily = registry(1), spell = registry(1) }
rawset(xi, 'jobAbility', nil)
dofile(JA_ENUM)
xi.effect = registry(1)
xi.effectFlag = { ERASABLE = 1 }
local overrides = {}
Module = { new = function() return { addOverride = function(_, target, fn) overrides[target] = fn end } end }
package.preload['modules/module_utils'] = function() return true end
for _, m in ipairs({ 'squad_starter_gear', 'squad_rulesets', 'squad_ability_rules', 'squad_ja_jobs_data', 'squad_item_names' }) do
    package.preload['modules/custom/lua/' .. m] = function() return dofile(LUA .. '/' .. m .. '.lua') end
end

local W = { squad = {}, unlocks = {}, unlockCalls = {} }
GetSquad = function() return W.squad end
GetSquadUnlocks = function() return W.unlocks end
UnlockSquadItem = function(charId, itemId) W.unlockCalls[#W.unlockCalls + 1] = itemId; W.unlocks[itemId] = true end
SetSquadEquip = function() end
BuildStarterGear = function() return {} end
SaveSquadMate = function() return 1 end
FindSquadItem, GetItemIDByName, GetSquadItemInfo, GetReadOnlyItem = F.FindSquadItem, F.GetItemIDByName, F.GetSquadItemInfo, F.GetReadOnlyItem

__SQUAD_TEST = {}
assert(loadfile(LUA .. '/squad.lua'))()
local H = __SQUAD_TEST.hooks
assert(H and H.commandObj, 'squad.lua without test hooks')
local cmd = H.commandObj

-- ---------------------------------------------------------------- a player with bags; a Puppetmaster and a Warrior mate
local WAR, PUP = 1, 18
local function newPlayer(bag)
    local p = { vars = {}, printed = {}, bag = {}, deleted = {} }
    for _, id in ipairs(bag or {}) do p.bag[id] = (p.bag[id] or 0) + 1 end
    function p:getID() return 4 end
    function p:getName() return 'Testcharone' end
    function p:getObjType() return xi.objType.PC end
    function p:getCharVar(k) return self.vars[k] or 0 end
    function p:setCharVar(k, v) self.vars[k] = v end
    function p:printToPlayer(text) self.printed[#self.printed + 1] = text end
    function p:getPartyWithTrusts() return {} end
    function p:getZoneID() return 116 end
    function p:getMainLvl() return 75 end
    function p:getGMLevel() return 0 end
    function p:hasItem(id) return (self.bag[id] or 0) > 0 end
    function p:hasAttachment() return false end
    function p:delItem(id, n) self.bag[id] = (self.bag[id] or 0) - (n or 1); self.deleted[#self.deleted + 1] = id; return true end
    function p:getItems(container)
        local out = {}
        if container == 0 then
            for id, n in pairs(self.bag) do if n > 0 then out[#out + 1] = { getID = function() return id end } end end
        end
        return out
    end
    return setmetatable(p, { __index = function() return function() return 0 end end })
end
W.squad = {
    { id = 7, slot = 1, name = 'Mira', mjob = WAR, sjob = 0, jobs = { [WAR] = { level = 75, exp = 0 } }, equip = {}, race = 1, face = 0 },
    { id = 8, slot = 2, name = 'Ayame', mjob = PUP, sjob = 0, jobs = { [PUP] = { level = 40, exp = 0 } }, equip = {}, race = 1, face = 0 },
}
local function run(p, ...)
    local first = #p.printed + 1
    local ok, err = pcall(cmd.onTrigger, p, ...)
    check(ok, 'command ran: ' .. tostring(err))
    return table.concat(p.printed, '\n', first)
end

section('without squad_puppet.lua')
local p = newPlayer({ 2238 })
local said = run(p, 'puppet')
check(said == 'Squad automatons are not available (squad_puppet.lua did not load).', said)
said = run(p, 'give', '2238')
check(#W.unlockCalls == 0 and has(said, 'Your squad can only be given equipment, spell scrolls and automaton attachments.'), 'give an attachment: refused as before: ' .. said)

section('with it')
SQUAD_MATE_AUTOMATON = 1
SquadSpawnPet = function() return true end
assert(loadfile(LUA .. '/squad_puppet.lua'))()
check(type(SQUAD_PUPPET) == 'table' and type(overrides['xi.automaton.onManeuverCheck']) == 'function', 'the module loads beside the real squad.lua')
check(SQUAD_PUPPET.rules(p).later == false, 'this world\'s settings (RESTRICT_CONTENT, no SOA): later attachments are out')

LOG = {}
said = run(p, 'puppet')
check(has(said, 'Ayame (slot 2, level 40): Valoredge frame, Valoredge head (the melee preset, from her role)'), 'her setup: ' .. said:sub(1, 120))
check(has(said, 'attachments (0/12): none') and has(said, '!squad puppet <mate> attach <name>'), 'nothing given yet, and the help')
check(not has(said, 'Mira'), 'the Warrior is not listed')
check(#LOG == 1 and has(LOG[1], '!squad puppet'), 'a typed command is in the server log')
said = run(p, 'automaton', 'ayame')
check(has(said, 'Ayame (slot 2, level 40)'), '!squad automaton is the same command')

section('!squad give <attachment>')
said = run(p, 'give', 'strobe')
check(W.unlockCalls[1] == 2238 and p.deleted[1] == 2238 and said == 'You give Strobe to your squad. Every Puppetmaster of the squad can attach it now.', said)
said = run(p, 'give', '2238')
check(#W.unlockCalls == 1 and has(said, 'Your squad already has Strobe'), 'again, by its id: ' .. said)
local r = newPlayer({ 2265 })
said = run(r, 'give', 'Auto-Repair', 'Kit', 'II')
check(W.unlockCalls[2] == 2265 and r.deleted[1] == 2265 and has(said, 'You give Auto-Repair Kit II to your squad'), 'a name of several words: ' .. said)
W.unlocks[2265] = nil; table.remove(W.unlockCalls)
r = newPlayer({})
said = run(r, 'give', 'scope')
check(#W.unlockCalls == 1 and said == 'You do not have Scope with you.', 'not carried: ' .. said)
local q = newPlayer({ 2413 })
said = run(q, 'give', '2413')
check(#W.unlockCalls == 1 and has(said, 'Coiler is from after this world\'s era'), 'a later attachment: ' .. said)
q = newPlayer({ 12440 })
said = run(q, 'give', 'Leather', 'Bandana')
check(W.unlockCalls[2] == 12440 and has(said, 'Every squad mate can wear it now'), 'gear is given as before: ' .. said)
said = run(p, 'unlocked')
check(has(said, 'Your squad has been given 2 item(s).') and has(said, 'Strobe') and has(said, 'leather_bandana'), '!squad unlocked names the attachment: ' .. said)

section('changes by chat')
said = run(p, 'puppet', '2', 'attach', 'strobe')
check(has(said, 'Ayame: Strobe attached (1/12).'), said:sub(1, 80))
said = run(p, 'puppet', 'ayame', 'attach', 'tension', 'spring')
check(has(said, 'Ayame can\'t take Tension Spring: your squad does not have one yet'), said:sub(1, 120))
said = run(p, 'puppet', 'Mira', 'frame', 'valoredge')
check(said == 'Mira is not a Puppetmaster (main job).', said)
said = run(p, 'puppet', '2', 'maneuvers', 'fire,light,light')
check(has(said, 'Ayame\'s maneuvers in a fight: Fire, Light, Light.'), said)

section('the menu')
LOG = {}
said = run(p, 'puppet', 'ui', '2')
local lines = {}
for l in said:gmatch('[^\n]+') do lines[#lines + 1] = l end
check(lines[1] == 'squadpup:slot|2' and lines[#lines] == 'squadpup:end', 'from slot to end')
check(lines[2] == 'squadpup:hdr|Ayame|40|valoredge|valoredge|1|-|0|melee|0|0|0|0|10|1', lines[2])
check(has(said, 'squadpup:att|1|8449') and has(said, 'squadpup:part|8449|strobe|1|1|2238|1') and has(said, 'squadpup:part|8450|tension_spring|1|1|2239|0'), 'what is on, what the squad has')
check(has(said, 'squadpup:man|own|1,7,7'), 'her maneuvers')
local longest = 0
for _, l in ipairs(lines) do if #l > longest then longest = #l end end
check(longest <= 150 and #lines == 69, 'every line fits a chat line (' .. longest .. '), ' .. #lines .. ' lines')
check(#LOG == 0, 'the menu\'s questions are not written to the server log')
said = run(p, 'puppet', 'ui', '2', 'reset')
check(has(said, 'squadpup:note|ok|Ayame\'s automaton follows her role again (the melee preset).') and not has(said, 'squadpup:part|'), 'a change answers with a note and without the parts')
said = run(p, 'puppet', 'ui', '1')
check(has(said, 'squadpup:note|bad|That squad mate is not a Puppetmaster.'), 'the Warrior\'s slot')

section('the squad list tells the menu')
said = run(p, 'panel')
local cap2 = said:match('squadpanel:cap2|[^\n]*')
check(cap2 ~= nil and has(cap2, ',puppet') and #cap2 <= 150, 'cap2 says puppet: ' .. tostring(cap2))
SQUAD_MATE_AUTOMATON = nil
said = run(p, 'panel')
cap2 = said:match('squadpanel:cap2|[^\n]*')
check(cap2 ~= nil and not has(cap2, 'puppet'), 'not with a map server that has no automaton engine: ' .. tostring(cap2))

io.write(string.format('\n%d passed, %d failed\n', passed, failed))
if failed > 0 then os.exit(1) end
