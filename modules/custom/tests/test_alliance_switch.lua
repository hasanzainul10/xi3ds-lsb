-- (2026-12-14) The master switch of alliances: the world rule SQUAD_ALLIANCES (launcher: RULES > Squad > "Alliances (test)"),
-- read in one place, squad.lua xi.squad.alliancesOn. Off (the default), a player plays as on the release before alliances:
--   * alliance.lua and the files after it load nothing: xi.alliance stays nil, so nothing is ticked, no party chat line is
--     read by them, no ALLY_ var is written and every hook in the shared files takes its old way;
--   * their commands (!squad alliance | plan | role | status | watchlist | getup | mark | route | layout | careful, !p,
--     !help raid) answer one line, xi.squad.ALLIANCES_OFF, and store nothing;
--   * the few shared changes that do not hang on xi.alliance ask the switch (bots.lua, nav_guard.lua, squad_recruits.lua,
--     bots_party.lua, gambits_member.lua). Read from the real files here.
-- On, everything is as before the switch: the other test_alliance_*.lua files run with it on.
-- (test_squad_stock_sets.lua covers the Gambits side: no capability word, no Stock Alliance set; test_v2_pace.lua the
-- places beside the player.)
--   luajit test_alliance_switch.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_switch.lua <server root>')
local passed, failed = 0, 0

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()

    return (text:gsub('\r\n', '\n'))
end

-- the text from the first match of `from` to the end of the first match of `to` after it
local function cut(text, from, to, name)
    local a = assert(text:find(from), string.format('%s: start not found', name))
    local _, b = assert(text:find(to, a))
    return text:sub(a, b)
end

local OFF = 'Alliances are switched off on this server.'
local realPrint = print
local printed = {}
print = function(line)
    printed[#printed + 1] = tostring(line)
end

-- ---------------------------------------------------------------- 1. the switch itself (squad.lua)
local squadSrc = readAll(string.format('%s/modules/custom/lua/squad.lua', root))
xi = { squad = {}, settings = { main = {} }, msg = { channel = { SYSTEM_3 = 6 } } }
assert(loadstring(cut(squadSrc, 'xi%.squad%.alliancesOn = function', 'xi%.squad%.ALLIANCES_OFF = [^\n]*\n', 'the switch'), '=squad.lua (switch)'))()
check(xi.squad.alliancesOn() == false, 'no value: off')
xi.settings.main.SQUAD_ALLIANCES = 0
check(xi.squad.alliancesOn() == false, 'SQUAD_ALLIANCES 0: off')
xi.settings.main.SQUAD_ALLIANCES = 1
check(xi.squad.alliancesOn() == true, 'SQUAD_ALLIANCES 1: on')
check(xi.squad.ALLIANCES_OFF:find(OFF, 1, true) == 1 and #xi.squad.ALLIANCES_OFF <= 140, 'the off line fits one chat line: ' .. xi.squad.ALLIANCES_OFF)
local defaults = readAll(string.format('%s/settings/default/main.lua', root))
check(defaults:find('\n    SQUAD_ALLIANCES              = 0,', 1, true) ~= nil, 'settings/default/main.lua ships SQUAD_ALLIANCES = 0')
xi.settings.main.SQUAD_ALLIANCES = 0

-- (2026-12-15) the way back: a position of alliances (5 front, 6 side, 100+ away) saved while they were on reads as normal
-- (0) with them off, as the release knows no other; the saved value stays for when they are on again
assert(loadstring(cut(squadSrc, 'xi%.squad%.positionOf = function', '\nend\n', 'positionOf'), '=squad.lua (positionOf)'))()
local holder = { vars = { SQUAD_POS_48 = 6, SQUAD_POS_49 = 105, SQUAD_POS_50 = 2 } }
function holder:getCharVar(k) return self.vars[k] or 0 end
check(xi.squad.positionOf(holder, 48) == 0 and xi.squad.positionOf(holder, 49) == 0 and xi.squad.positionOf(holder, 50) == 2,
    'way back: side and away read as normal with alliances off, behind stays behind')
xi.settings.main.SQUAD_ALLIANCES = 1
check(xi.squad.positionOf(holder, 48) == 6 and xi.squad.positionOf(holder, 49) == 105, 'and as saved when they are on again')
xi.settings.main.SQUAD_ALLIANCES = 0

-- ---------------------------------------------------------------- 2. the alliance files load nothing
local commands = {}
xi.module = { registerCommand = function(name, cmd) commands[name] = cmd end }
local registry = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name)
        local obj = { name = name, overrides = {} }
        function obj:addOverride(target)
            self.overrides[#self.overrides + 1] = target
        end

        registry[#registry + 1] = obj
        return obj
    end

    return true
end

xi.bots = { partyOrder = function() end }
local partyOrder = xi.bots.partyOrder
for _, file in ipairs({ 'alliance', 'alliance_form', 'alliance_marks', 'alliance_calls', 'alliance_plans', 'alliance_entry' }) do
    local ok, err = pcall(dofile, string.format('%s/modules/custom/lua/%s.lua', root, file))
    check(ok, string.format('%s.lua loads with alliances off: %s', file, tostring(err)))
    check(rawget(xi, 'alliance') == nil, string.format('%s.lua: xi.alliance stays nil', file))
end

check(printed[1] ~= nil and printed[1]:find('switched off', 1, true) ~= nil and #printed == 1, 'one line in the log says so: ' .. tostring(printed[1]))
check(xi.bots.partyOrder == partyOrder, 'party chat is not wrapped: every line reaches the old word handling (bots.lua partyOrder)')
check(#registry == 0, 'no module is made, so nothing is overridden (Dynamis, travel as before) and no empty module is logged')

-- (2026-12-16, review 2 finding 3) decided: a settings reload while the server runs changes nothing (the engine keeps its
-- answer too); a test that flips the setting clears xi.squad.allianceDecided first, as below
check(xi.squad.allianceDecided == true and xi.squad.allianceDecidedOn == false, 'alliance.lua decided: off')
xi.settings.main.SQUAD_ALLIANCES = 1
check(xi.squad.alliancesOn() == false, 'the setting changed while running: still off (decided)')
dofile(string.format('%s/modules/custom/lua/alliance.lua', root))
check(rawget(xi, 'alliance') == nil and xi.squad.alliancesOn() == false, 'alliance.lua run again (the file watcher): still off')
xi.settings.main.SQUAD_ALLIANCES = 0
xi.squad.allianceDecided = nil -- (the tests below flip the setting)

-- (2026-12-15) !p is not registered with alliances off: the release has no such command
check(commands.p == nil, '!p is not registered, as in the release')
local heard = {}
local player = { printToPlayer = function(_, text) heard[#heard + 1] = text end, getID = function() return 4 end }

-- ---------------------------------------------------------------- 3. !squad: only the alliance-only words answer the off line
-- (2026-12-15) the documented exception; every word the release has (role, status, careful ...) goes to the release's command
-- (test_alliance_off_release.lua compares the answers with the release's)
local ran = {}
local said = {}
local commandObj = { onTrigger = function(_, action, ...) ran[#ran + 1] = { action = action, args = { ... } } end }
local wrapper = cut(squadSrc, '\nxi%.squad%.ALLIANCE_COMMANDS =', '\nxi%.module%.registerCommand%(\'squad\', commandObj%)', 'the !squad wrapper')
wrapper = wrapper:gsub('xi%.module%.registerCommand%(\'squad\', commandObj%)$', '')
assert(loadstring(string.format('local commandObj, say = ...\n%s', wrapper), '=squad.lua (wrapper)'))(commandObj,
    function(_, text) said[#said + 1] = text end)
local function squad(...)
    ran, said = {}, {}
    commandObj.onTrigger(player, ...)
    return said[1], ran[1]
end

for _, line in ipairs({ { 'alliance' }, { 'alliance', 'form' }, { 'plan', 'save', 'fight' }, { 'plans' }, { 'watchlist', 'stun' },
    { 'getup', 'Mira', 'call' }, { 'record', 'on' }, { 'mark', 'ledge' }, { 'route', 'a' }, { 'layout', 'b' }, { 'ALLIANCE', 'form' } }) do
    local text, run = squad(unpack(line))
    check(text == xi.squad.ALLIANCES_OFF and run == nil, string.format('!squad %s: the off line, nothing run', table.concat(line, ' ')))
end

for _, line in ipairs({ { 'role', 'tanks', 'Oriel' }, { 'role' }, { 'status' }, { 'careful' } }) do
    local text, run = squad(unpack(line))
    check(text == nil and run ~= nil and run.action == line[1], string.format('!squad %s: the release\'s own answer', table.concat(line, ' ')))
end

local text, run = squad('role', '3', 'tank')
check(text == nil and run ~= nil and run.action == 'role' and run.args[1] == '3', '!squad role 3 tank: the release\'s own answer (the Squad Role is gone)')
text, run = squad('engage', 'first', 'pt2')
check(text == nil and run ~= nil and run.action == 'engage', '!squad engage first pt2: the release\'s engage')
text, run = squad('call', 'all')
check(text == nil and run ~= nil and run.action == 'call', 'any other command: as before')
xi.settings.main.SQUAD_ALLIANCES = 1
text, run = squad('status')
check(text == nil and run ~= nil and run.action == 'status', 'switched on, with nothing loaded: on to the command as before')
xi.settings.main.SQUAD_ALLIANCES = 0

-- ---------------------------------------------------------------- 4. !help raid
local helpCmd = nil
xi.module.registerCommand = function(name, cmd)
    if name == 'help' then
        helpCmd = cmd
    end
end

dofile(string.format('%s/modules/custom/late/help_command.lua', root))
local function help(...)
    heard = {}
    helpCmd.onTrigger(player, ...)
    return table.concat(heard, '\n')
end

player.getGMLevel = function() return 0 end
check(help('raid'):find(OFF, 1, true) ~= nil, '!help raid: the off line')
check(help():find('raid', 1, true) == nil, '!help: the topic raid is not listed')
xi.settings.main.SQUAD_ALLIANCES = 1
check(help():find(', raid,', 1, true) ~= nil, 'switched on: listed again')
xi.settings.main.SQUAD_ALLIANCES = 0

-- ---------------------------------------------------------------- 5. bots.lua: the changes that do not hang on xi.alliance
local botsSrc = readAll(string.format('%s/modules/custom/lua/bots.lua', root))
xi.bots = {}
xi.v2 = { party = { alliancesOn = function() return xi.squad.alliancesOn() end } } -- (v2/party.lua: the door to squad.lua)
assert(loadstring(cut(botsSrc, 'xi%.bots%.RERAISE_HOLD_VAR = ', '%-%- %(end of the Reraise hold%)', 'Reraise hold'), '=bots.lua (Reraise hold)'))()
local bot = { getCharVar = function() return 1 end }
check(xi.bots.getUpMode(bot, bot) == 'now', 'Getting up "on my call" marked, alliances off: at once, as the release does')
xi.settings.main.SQUAD_ALLIANCES = 1
check(xi.bots.getUpMode(bot, bot) == 'call', 'switched on: on my call')
xi.settings.main.SQUAD_ALLIANCES = 0

assert(loadstring(cut(botsSrc, 'xi%.bots%.lineParty = function', '\nend\n', 'lineParty'), '=bots.lua (lineParty)'))()
check(xi.bots.lineParty(player, 'act') == nil and xi.bots.lineParty(player, 'on') == nil, 'a party chat line reaches the party, as before (lineParty nil)')

local attack = cut(botsSrc, '            elseif word == \'attack\' then', '\n                end\n            end\n', 'the attack word')
check(attack:find('if xi%.v2%.party%.alliancesOn%(%) then\n%s*st%.order = t:getID%(%)\n%s*member:setLocalVar%(\'SQUAD_ORDER_TARGET\', t:getTargID%(%)%)\n%s*st%.lift = [^\n]*\n%s*end') ~= nil,
    '"/p attack <t>": the order that holds (st.order, SQUAD_ORDER_TARGET) only with alliances on')
check(botsSrc:find('local around = xi%.v2%.party%.alliancesOn%(%) and bot:getAlliance%(%) or bot:getParty%(%)') ~= nil,
    'a fallen bot counts the raisers of its party, as before')
check(botsSrc:find('for _, m in pairs%(xi%.v2%.party%.alliancesOn%(%) and player:getAlliance%(%) or {}%) do') ~= nil,
    'a request names the members of the party only, as before')
check(botsSrc:find('xi%.v2%.party%.alliancesOn%(%) and %-%- %(2026%-12%-14: the whitelist line') ~= nil,
    'a Teleport asked in party chat costs nothing, as before (the price check came with the whitelist line)')

-- ---------------------------------------------------------------- 6. the other shared files
local function has(file, pattern, label)
    check(readAll(string.format('%s/modules/custom/%s', root, file)):find(pattern) ~= nil, label)
end

has('v2/party.lua', '\n    alliancesOn      = true,', 'v2/party.lua opens the switch to the bot and V2 files (xi.v2.party.alliancesOn)')
has('lua/gambits_member.lua', 'if xi%.squad%.alliancesOn%(%) then\n%s*local okAlly, errAlly = pcall%(M%.allyApply, member, leader%)',
    'gambits_member.lua: no ALLY_ var written and no MAGIC_USE listener put on a member with alliances off')
has('lua/squad_recruits.lua', 'return xi%.squad%.alliancesOn%(%) and owner:getAlliance%(%) or owner:getParty%(%)',
    'squad_recruits.lua: a recruit is with its owner in the owner\'s party, as before')
-- (v0.4.29) a change of area is not a fall: the release's own rule now (upstream #117), with no switch of ours on it
has('lua/squad_recruits.lua', 'local dead = bot:isDead%(%) and bot:getHP%(%) == 0\n',
    'squad_recruits.lua: the fall rule of the release')
has('lua/bots_party.lua', 'return xi%.v2%.party%.alliancesOn%(%) and bot:getAlliance%(%) or bot:getParty%(%)',
    'bots_party.lua: a bot keeps its settings in the owner\'s party, as before')
has('lua/nav_guard.lua', 'if opts%.kind == \'bot\' and xi%.squad%.alliancesOn%(%) and zone%.findClosestNavPoint',
    'nav_guard.lua: the walking-map check on a bot only with alliances on')
has('lua/nav_guard.lua', 'local pace = isBot and to%.owner and xi%.squad%.alliancesOn%(%)',
    'nav_guard.lua: a bot put back is put on its owner, as before')
has('lua/squad_rulesets.lua', 'if num == R%.ALLIANCE_NUM and not xi%.squad%.alliancesOn%(%) then\n%s*return 0',
    'squad_rulesets.lua: the Stock Alliance set chosen by hand counts only with alliances on')

print = realPrint
io.write(string.format('test_alliance_switch: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
