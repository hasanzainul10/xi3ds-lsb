-- squad_gearset_ui.lua (gear swaps stage 4, 2026-12-14): "!squad gearset", the Gear sets tab's server side, with the
-- real squad_gearsets.lua and squad_gearsave.lua over a stand-in database.
--   luajit modules/custom/tests/test_squad_gearset_ui.lua   (from the server root)
local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then passed = passed + 1 else failed = failed + 1; print('FAIL  ' .. name .. (detail ~= nil and ('  -- ' .. tostring(detail)) or '')) end
end
local function hasBit(mask, n) return math.floor((mask or 0) / (2 ^ n)) % 2 == 1 end

xi = { squad = { bagGear = false }, v2 = {} }
local DB = {}
local function rows(c, j) DB[c] = DB[c] or {}; DB[c][j] = DB[c][j] or {}; return DB[c][j] end
function GetSquadGearSets(c, j) local out = {} for no, s in pairs(rows(c, j)) do local it = {} for k, v in pairs(s.items) do it[k] = v end out[no] = { name = s.name, items = it } end return out end
function SaveSquadGearSet(c, j, no, name, items) local it = {} for k, v in pairs(items) do it[k] = v end rows(c, j)[no] = { name = name, items = it } return true end
function DeleteSquadGearSet(c, j, no) rows(c, j)[no] = nil return true end

local ITEMS, UNLOCKS = {}, {}
local function item(id, name, slot, o) o = o or {}; ITEMS[id] = { valid = true, name = name, level = o.level or 1, jobs = o.jobs or 0xFFFFFF, slot = 2 ^ slot, mods = o.only and { [276] = o.only } or {} }; UNLOCKS[id] = not o.notGiven or nil end
item(17000, 'earth_staff', 0, { level = 51 }) item(12500, 'silver_hairpin', 4) item(12600, 'robe', 5) item(12700, 'war_plate', 5, { jobs = 1 })
item(13000, 'secret_cape', 15, { notGiven = true }) item(18100, 'arrow', 3) item(12800, 'mithran_top', 5, { only = 64 })
function GetSquadItemInfo(id) return ITEMS[id] or { valid = false } end
function GetSquadUnlocks() return UNLOCKS end
function squadAllGearAllows() return false end
function squadNotGivenWhy(i) return i.name .. ' has not been given to your squad yet.' end
function squadRaceFits(i, race) local only = i.mods and i.mods[276] or 0; return not (only > 0 and math.floor(only / 2 ^ ((race > 0 and race or 1) - 1)) % 2 == 0) end
function squadRaceWhy(i) return i.name .. ' is made for Mithra only' end

local U = dofile('modules/custom/lua/squad_gearset_ui.lua')
local G = require('modules/custom/lua/squad_gearsets')
local Sv = require('modules/custom/lua/squad_gearsave')
local LINES, VARS, RENAMED, NOW, TRIED = {}, {}, nil, 0, nil
local player = { getID = function() return 7 end, getCharVar = function(_, k) return VARS[k] or 0 end, setCharVar = function(_, k, v) VARS[k] = v end }
local WHM = 3
local mate = { id = 31, slot = 2, name = 'Alla', mjob = WHM, race = 1, equip = { [WHM] = { [0] = 17000, [4] = 12500, [3] = 18100, [255] = 1 } } }
local BODY = { name = 'body' }
local deps = { say = function(_, t) LINES[#LINES + 1] = t end, hasBit = hasBit, jobNames = { [WHM] = 'WHM' }, levelsFor = function() return 40, 0, 0 end,
    slotNames = { [0] = 'main', 'sub', 'range', 'ammo', 'head', 'body', 'hands', 'legs', 'feet', 'neck', 'waist', 'ear1', 'ear2', 'ring1', 'ring2', 'back' },
    requireUnlock = true, mateBody = function() return BODY end }
xi.recruits = { kit = { now = function(b) if b == BODY then NOW = NOW + 1 end end } }
xi.v2.gearswap = { LOCK_VAR = 'SQUAD_GSLOCK_', try = function(b, name, seconds) TRIED = { b, name, seconds }; return true end }
package.loaded['modules/custom/lua/squad_rulesets'] = { renameGearSet = function(_, job, old, new) RENAMED = { job, old, new } return 1 end }

local function run(...) LINES = {}; U.command(player, mate, { ... }, deps) end
local function line(prefix) for _, l in ipairs(LINES) do if l:find(prefix, 1, true) == 1 then return l end end end
local function note() return (line('squadpanel:gste|') or ''):match('|([^|]*)$') end

check('ready with the map server\'s functions', U.ready() == true)
run()
check('no sets: the end line only, with the most, the lock and the job', #LINES == 1 and LINES[1] == 'squadpanel:gste|2|0|16|0|WHM|-', LINES[1])

run('new', 'Cure')
check('new: an empty set, listed', line('squadpanel:gst|2|1|Cure|') == 'squadpanel:gst|2|1|Cure|' and line('squadpanel:gsf|2|1|0|0|-') ~= nil and note() == '-')
check('the body is asked to carry its pieces again', NOW == 1)
run('new', 'cure')
check('new under a name that is taken: said, nothing made', note() == 'There is a gear set "cure" for this job already.' and #G.list(player, WHM) == 1, note())
run('new', 'MP', 'recovery')
check('a name of two words', G.find(player, WHM, 'MP recovery') ~= nil and line('squadpanel:gst|2|2|MP recovery|') ~= nil)
run('new', 'x|y')
check('a name with odd letters: said why', note():find('letters, digits', 1, true) ~= nil, note())

run('outfit', 'From', 'outfit')
local made = G.find(player, WHM, 'From outfit')
check('New from outfit: what it wears, without ammunition and the starter mark', made and made.items[0] == 17000 and made.items[4] == 12500 and made.items[3] == nil and made.items[255] == nil)
check('its pieces are listed in the Gear view\'s form', line('squadpanel:gst|2|3|From outfit|') == 'squadpanel:gst|2|3|From outfit|' .. Sv.encode('s', true, { { slot = 0, id = 17000 }, { slot = 4, id = 12500 } }):sub(3),
    line('squadpanel:gst|2|3|'))
check('how it fits THIS mate: the staff needs level 51', line('squadpanel:gsf|2|3|1|2|main: earth_staff needs level 51') ~= nil, line('squadpanel:gsf|2|3|'))

-- save: the pieces of the slots that were changed
local function pieces(list) local l = {} for _, p in ipairs(list) do l[#l + 1] = { slot = p[1], id = p[2] } end return Sv.encode('e', true, l):sub(2) end
run('save', '1', pieces({ { 4, 12500 }, { 5, 12600 } }))
local cure = G.find(player, WHM, 'Cure')
check('save: two pieces into the set', cure.items[4] == 12500 and cure.items[5] == 12600 and line('squadpanel:gsv|2|s|48|0|0|0') ~= nil, line('squadpanel:gsv|'))
run('save', '1', pieces({ { 5, 12700 }, { 15, 13000 }, { 4, 0 }, { 3, 18100 }, { 0, 17000 } }))
cure = G.find(player, WHM, 'Cure')
check('a piece the job cannot wear, one that was not given and ammunition are refused; the others are saved',
    cure.items[5] == 12600 and cure.items[15] == nil and cure.items[4] == nil and cure.items[0] == 17000 and cure.items[3] == nil)
check('each with its reason', line('squadpanel:gsr|2|s|5|12700|war_plate cannot be worn by WHM') and line('squadpanel:gsr|2|s|15|13000|secret_cape has not been given to your squad yet')
    and line('squadpanel:gsr|2|s|3|18100|a gear set has no such slot') and line('squadpanel:gsv|2|s|17|32808|0|0'), line('squadpanel:gsv|'))
check('a piece above THIS mate\'s level may be in the set (another mate may wear it)', cure.items[0] == 17000 and line('squadpanel:gsf|2|1|1|2|main: earth_staff needs level 51') ~= nil)
run('save', '1', pieces({ { 5, 12800 } }))
check('a piece of another race is kept in the set and reported for this mate', G.find(player, WHM, 'Cure').items[5] == 12800
    and line('squadpanel:gsf|2|1|0|2|main: earth_staff needs level 51') ~= nil, line('squadpanel:gsf|2|1|'))
run('save', '9', pieces({ { 5, 12600 } }))
check('save into a set that is not there', note() == 'There is no such gear set.')
run('save', '1', 'zz')
check('pieces that cannot be read: nothing changes', note():find('could not be read', 1, true) ~= nil and G.find(player, WHM, 'Cure').items[5] == 12800)

-- (2026-12-15, the owner: a Vermillion Cloak in a set did not take the set's head piece away) a set is put together by an outfit's rules
function squadGearIsRare(id) return id == 13300 end
function squadSubConflict(main, sub) if sub and sub.valid and main and main.two and (sub.shield or 0) ~= 0 then return 'a two-handed weapon takes both hands' end return nil end
item(15100, 'vermillion_cloak', 5); ITEMS[15100].rslot = 2 ^ 4
item(12900, 'zenith_crown', 4); item(12301, 'buckler', 1); ITEMS[12301].shield = 1; ITEMS[17000].two = true; ITEMS[17000].level = 1
item(13300, 'rajas_ring', 13); ITEMS[13300].slot = 2 ^ 13 + 2 ^ 14
run('new', 'Refresh')
local rno = tostring(G.find(player, WHM, 'Refresh').no)
run('save', rno, pieces({ { 4, 12900 }, { 1, 12301 } }))
run('save', rno, pieces({ { 5, 15100 } }))
local refresh = G.find(player, WHM, 'Refresh')
check('a cloak into a set with a hat: the hat leaves the set', refresh.items[5] == 15100 and refresh.items[4] == nil and refresh.items[1] == 12301)
check('and the tab is told why', note():find('Head came off the set (vermillion_cloak covers that slot)', 1, true) ~= nil, note())
run('save', rno, pieces({ { 4, 12900 } }))
refresh = G.find(player, WHM, 'Refresh')
check('a hat into a set with a cloak: the cloak leaves the set', refresh.items[4] == 12900 and refresh.items[5] == nil and note():find('Body came off the set', 1, true) ~= nil, note())
run('save', rno, pieces({ { 5, 15100 }, { 4, 12500 } }))
refresh = G.find(player, WHM, 'Refresh')
check('a cloak and a hat in one Save: the cloak stays, the new hat is refused, the old one leaves', refresh.items[5] == 15100 and refresh.items[4] == nil
    and line('squadpanel:gsr|2|s|4|12500|vermillion_cloak covers that slot') ~= nil, line('squadpanel:gsr|2|s|4|'))
run('save', rno, pieces({ { 0, 17000 } }))
refresh = G.find(player, WHM, 'Refresh')
check('a two-handed staff into a set with a shield: the shield leaves the set', refresh.items[0] == 17000 and refresh.items[1] == nil and note():find('Sub came off the set', 1, true) ~= nil, note())
run('save', rno, pieces({ { 13, 13300 } }))
run('save', rno, pieces({ { 14, 13300 } }))
refresh = G.find(player, WHM, 'Refresh')
check('a Rare ring is in a set once', refresh.items[13] == 13300 and refresh.items[14] == nil and line('squadpanel:gsr|2|s|14|13300|rajas_ring is Rare') ~= nil, line('squadpanel:gsr|2|s|14|'))
run('save', rno, pieces({ { 5, 0 } }))
check('"No change" on a slot takes the piece out of the set', G.find(player, WHM, 'Refresh').items[5] == nil and line('squadpanel:gsv|2|s|32|0|0|0') ~= nil, line('squadpanel:gsv|'))
run('delete', rno)
-- rename, copy, delete
run('rename', '1', 'Big', 'Cure')
check('rename: the set, and the Rule Sets of the job follow', G.find(player, WHM, 'Big Cure') ~= nil and G.find(player, WHM, 'Cure') == nil
    and RENAMED and RENAMED[1] == WHM and RENAMED[2] == 'Cure' and RENAMED[3] == 'Big Cure')
RENAMED = nil
run('rename', '1', 'MP', 'recovery')
check('rename to a name that is taken: said, nothing renamed', note():find('already', 1, true) ~= nil and RENAMED == nil and G.find(player, WHM, 'Big Cure') ~= nil, note())
run('copy', '1', 'Cure', 'B')
check('copy', G.find(player, WHM, 'Cure B') ~= nil and G.find(player, WHM, 'Cure B').items[0] == 17000)
run('delete', '2')
check('delete', G.find(player, WHM, 'MP recovery') == nil and note() == '-')
run('delete', '2')
check('delete what is not there: said', note() == 'There is no such gear set.')

-- lock, try
run('lock', 'on')
check('Lock weapons on: the mate\'s own setting, shown in the end line', VARS['SQUAD_GSLOCK_31'] == 1 and line('squadpanel:gste|2|3|16|1|WHM|-') ~= nil, line('squadpanel:gste|'))
run('lock', 'off')
check('and off', VARS['SQUAD_GSLOCK_31'] == 0 and line('squadpanel:gste|2|3|16|0|WHM|-') ~= nil)
run('try', '1')
check('Try on: the body wears it for a few seconds', TRIED and TRIED[1] == BODY and TRIED[2] == 'Big Cure' and TRIED[3] == U.TRY_SECONDS and note():find('wears "Big Cure"', 1, true) ~= nil, note())
deps.mateBody = function() return nil end
run('try', '1')
check('Try on needs a New mate that is out', note() == 'Try on needs a New mate that is out.')
run('bogus')
check('an unknown word: the usage', note():find('Use: !squad gearset', 1, true) ~= nil)

-- every line fits a chat line
local full = {}
for slot = 0, 15 do if slot ~= 3 then item(20000 + slot, 'piece_with_a_long_name_' .. slot, slot); full[#full + 1] = { slot, 20000 + slot } end end
deps.mateBody = function() return BODY end
run('new', 'Sixteen letters.')
run('save', '2', pieces(full))
local longest = 0
for _, l in ipairs(LINES) do longest = math.max(longest, #l) end
check('a full set under the longest name: no line over 150 bytes (' .. longest .. ')', longest <= 150 and G.find(player, WHM, 'Sixteen letters.') ~= nil)

-- the map server without the functions
GetSquadGearSets = nil
G.forget()
run('new', 'X')
check('an older map server: said, nothing listed', note():find('needs the updated map server', 1, true) ~= nil, note())

local function slurp(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end
local squad = slurp('modules/custom/lua/squad.lua')
check('!squad gearset and its capability word', squad:find("require('modules/custom/lua/squad_gearset_ui').command(player, mate, { arg2, arg3, arg4, arg5, arg6, arg7, arg8, arg9 }, xi.squad.gearSave)", 1, true)
    and squad:find("',gearsets1'", 1, true))

print(string.format('test_squad_gearset_ui: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
