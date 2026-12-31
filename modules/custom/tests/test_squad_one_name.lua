-- (2026-12-17, the owner) two squadmates of one player never have the same name, capitals aside: the real squad.lua refuses it at
-- !squad new and !squad rename (xi.squad.nameFree), on the stand-ins of test_squad_item_commands.lua (its first section). The card
-- of a recruited bot player is in test_squad_recruits_friends.lua. Cards that share a name from before stay usable.
--   luajit test_squad_one_name.lua <server root>
local ROOT = assert(arg[1], 'usage: test_squad_one_name.lua <server root>')
local function readAll(path)
    local f = assert(io.open(ROOT .. path, 'rb'))
    local text = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return text
end
arg[1], arg[2], arg[3], arg[4] = ROOT .. '/modules/custom/lua', ROOT .. '/scripts/globals/gambits.lua', ROOT .. '/scripts/enum/job_ability.codegen.lua', ROOT .. '/sql'
arg[0] = ROOT .. '/modules/custom/tests/test_squad_one_name.lua'
HARDCORE = readAll('/modules/custom/late/hardcore.lua')
local base = readAll('/modules/custom/tests/test_squad_item_commands.lua')
local cut = assert(base:find('\n%-%- =+ give\n'), 'test_squad_item_commands.lua: the first section was not found')
local prefix = base:sub(1, cut):gsub('__SQUAD_TEST = {}\n', "rawset(xi, 'squad', {})\n__SQUAD_TEST = {}\n", 1)
local body = [==[
local saves = {}
SetSquadJob = function() end
SaveSquadMate = function(_, slot, mate)
    saves[#saves + 1] = { slot = slot, id = mate.id, name = mate.name }
    return mate.id or 50 + slot
end
local function card(id, slot, name)
    return { id = id, slot = slot, name = name, mjob = WAR, sjob = 0, jobs = { [WAR] = { level = 75, exp = 0 } }, equip = {}, race = 1, face = 0 }
end
local function world(...)
    local p = reset({})
    W.squad, saves = { ... }, {}
    return p
end
local taken = 'You already have a squadmate named Koten. Pick another name.'

local p = world(card(7, 1, 'Mira'), card(8, 2, 'Koten'))
check(has(run(p, 'new', 'Koten', 'WAR', '1'), taken) and #saves == 0, 'new: a name another squadmate has is refused, nothing is made')
check(has(run(p, 'new', 'kOTEN', 'WAR', '1'), taken) and #saves == 0, 'new: whatever the capitals')
run(p, 'new', 'Zelda', 'WAR', '1')
check(#saves == 1 and saves[1].name == 'Zelda' and saves[1].slot == 3, 'new: a free name is made')

p = world(card(7, 1, 'Mira'), card(8, 2, 'Koten'))
check(has(run(p, 'rename', '1', 'koten'), taken) and #saves == 0 and W.squad[1].name == 'Mira', 'rename: to another squadmate\'s name is refused, whatever the capitals')
run(p, 'rename', '1', 'MIRA')
check(#saves == 1 and saves[1].name == 'MIRA', 'rename: its own name in other capitals is fine')
run(p, 'rename', '2', 'Koten')
check(#saves == 2 and saves[2].name == 'Koten', 'rename: its own name as it is')
run(p, 'rename', '2', 'Paku')
check(#saves == 3 and saves[3].id == 8 and saves[3].name == 'Paku', 'rename: a free name')

-- two cards of one name from before
p = world(card(7, 1, 'Koten'), card(8, 2, 'Koten'))
run(p, 'position', '2', 'behind')
check(W.squad[1].name == 'Koten' and W.squad[2].name == 'Koten' and #saves == 0, 'two of one name from before: both stay as they are')
check(has(run(p, 'rename', '2', 'KOTEN'), taken) and #saves == 0, '... in other capitals it is the other one\'s name still')
run(p, 'rename', '2', 'Paku')
check(#saves == 1 and saves[1].id == 8 and saves[1].name == 'Paku', '... and one of them can get a name of its own')

-- a random squad rolls names nobody in the squad has (late/hardcore.lua, its own check)
check(has(HARDCORE, "used[string.lower(tostring(mate.name or ''))] = true") and has(HARDCORE, 'if not used[name:lower()] then'), 'a random squad: names nobody in it has')

io.write(string.format('test_squad_one_name: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
]==]
assert((loadstring or load)(prefix .. body, '=test_squad_one_name'))()
