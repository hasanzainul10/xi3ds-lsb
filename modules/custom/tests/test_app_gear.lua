-- Stand-in test for modules/custom/lua/app_gear.lua (2026-12-15): gear changes from the XIFO app.
-- Run from the server folder:  luajit modules/custom/tests/test_app_gear.lua
local pass, fail = 0, 0
local function check(name, ok)
    if ok then
        pass = pass + 1
    else
        fail = fail + 1
        print('FAILED: ' .. name)
    end
end

local tmp = os.tmpname()
local SHEET, WISHES = tmp .. '_sheet.txt', tmp .. '_wishes.txt'

-- the module system, as far as app_gear.lua uses it
local overrides = {}
package.loaded['modules/module_utils'] = true
Module = { new = function(_, name)
    return { addOverride = function(_, path, fn) overrides[path] = fn end }
end }
super = function() end

-- items: id -> { name, level, jobs (bits), slot (bits) }; job 1 = WAR (bit 0), 3 = WHM (bit 2)
local ITEMS = {
    [16535] = { name = 'bronze_sword', level = 1, jobs = 0x7FFFFF, slot = 3 },       -- main or sub
    [12448] = { name = 'bronze_cap', level = 1, jobs = 0x7FFFFF, slot = 2 ^ 4 },
    [12576] = { name = 'bronze_harness', level = 1, jobs = 0x7FFFFF, slot = 2 ^ 5 },
    [12577] = { name = 'brass_harness', level = 11, jobs = 0x7FFFFF, slot = 2 ^ 5 },
    [13000] = { name = 'big_armor', level = 50, jobs = 0x7FFFFF, slot = 2 ^ 5 },     -- too high a level
    [13001] = { name = 'robe_of_whm', level = 1, jobs = 4, slot = 2 ^ 5 },            -- WHM only
    [13500] = { name = 'copper_ring', level = 1, jobs = 0x7FFFFF, slot = 2 ^ 13 + 2 ^ 14 },
    [4096] = { name = 'fire_crystal' },                                               -- not to wear
}
local queries = 0
GetSquadItemInfo = function(id)
    queries = queries + 1
    local i = ITEMS[id]
    if not i or not i.slot then
        return { valid = false }
    end

    return { valid = true, name = i.name, level = i.level, jobs = i.jobs, slot = i.slot }
end
BotIsBot = function(id) return id == 900 end

-- a player: job WAR 10, carries some items
local function newPlayer(id, name)
    local p = { id = id, name = name, job = 1, lvl = 10, equip = {}, bags = { [0] = { 16535, 12448, 12576, 12577, 13000, 13001, 13500, 4096 }, [8] = {} }, said = {} }
    function p:getID() return self.id end
    function p:getName() return self.name end
    function p:getMainJob() return self.job end
    function p:getMainLvl() return self.lvl end
    function p:getEquipID(s) return self.equip[s] or 0 end
    function p:getItems(c)
        local out = {}
        for _, id in ipairs(self.bags[c] or {}) do
            out[#out + 1] = { getID = function() return id end }
        end
        return out
    end
    function p:canEquipItem(id, lvl)
        local i = ITEMS[id]
        if not i or not i.slot then return false end
        if math.floor(i.jobs / 2 ^ (self.job - 1)) % 2 ~= 1 then return false end
        return not lvl or i.level <= self.lvl
    end
    function p:equipItem(id, container, slot)
        self.lastContainer = container
        if self.refuse then return end
        self.equip[slot] = id
    end
    function p:unequipItem(slot) self.equip[slot] = nil end
    function p:printToPlayer(text) self.said[#self.said + 1] = text end
    return p
end

local hero = newPlayer(100, 'Hurami')
local players = { [100] = hero }
GetPlayerByID = function(id) return players[id] end

-- the squad: one mate in slot 2 (WAR 20), gear given: bronze_cap, brass_harness
local squad = { { id = 7, slot = 2, name = 'Ayame', mjob = 1, jobs = { [1] = { level = 20 } }, equip = { [1] = { [5] = 12576 } } } }
GetSquad = function(charId) return charId == 100 and squad or {} end
local commands = {}
xi = { squad = {} }
local function say(player, msg)
    if xi.squad.panelTake and xi.squad.panelTake(player, msg) then return end
    player:printToPlayer(msg)
end
xi.squad.levelsFor = function(mate) return mate.jobs[mate.mjob].level, 0, 0 end
xi.squad.mine = function() return true end
xi.squad.command = function(player, action, a1, a2, a3, a4)
    commands[#commands + 1] = table.concat({ action, a1 or '', a2 or '', a3 or '', a4 or '' }, ' ')
    local mate = nil
    for _, x in ipairs(squad) do if x.slot == tonumber(a1) then mate = x end end
    if not mate then say(player, 'No mate there.') return end
    local SW = { main = 0, sub = 1, head = 4, body = 5, ring1 = 13, ring2 = 14 }
    if action == 'gearlist' then
        local eq = tonumber(a2)
        local n = 0
        for _, id in ipairs({ 12448, 12577 }) do
            if math.floor(ITEMS[id].slot / 2 ^ eq) % 2 == 1 then
                say(player, string.format('squadpanel:gl|%d|%d|%d|%d|%s', mate.slot, eq, id, ITEMS[id].level, ITEMS[id].name))
                n = n + 1
            end
        end
        say(player, string.format('squadpanel:gle|%d|%d|%d', mate.slot, eq, n))
    elseif action == 'equip' then
        local id, slot = tonumber(a2), SW[a3]
        if id ~= 12448 and id ~= 12577 then say(player, 'You have not given that to the squad.') return end
        mate.equip[1][slot] = id
        say(player, string.format('%s now wears %s (%s) as WAR. Dismiss and call them again to apply.', mate.name, ITEMS[id].name, a3))
    elseif action == 'unequip' then
        mate.equip[1][SW[a2]] = 0
        say(player, string.format('%s took off the %s item. Dismiss and call them again to apply.', mate.name, a2))
    end
end

-- load the module
xi.appGear = { SHEET_PATH = SHEET, WISHES_PATH = WISHES }
os.remove(SHEET); os.remove(WISHES)
dofile(arg and arg[1] or 'modules/custom/lua/app_gear.lua')
local M = xi.appGear
local clock = 1000
os.time = function() return clock end   -- luacheck: ignore

local function file(path)
    local f = io.open(path, 'r')
    if not f then return nil end
    local t = f:read('*a'); f:close(); return t
end
local function lines(text, kind)
    local out = {}
    for line in string.gmatch(text or '', '[^\n]+') do
        if string.sub(line, 1, #kind + 1) == kind .. '|' then out[#out + 1] = line end
    end
    return out
end
local function has(text, line)
    for l in string.gmatch(text or '', '[^\n]+') do if l == line then return true end end
    return false
end

-- 1. a bot never counts, a player does
overrides['xi.player.onGameIn'](newPlayer(900, 'Botty'), false, false)
check('a bot is not watched', not M.online[900])
overrides['xi.player.onGameIn'](hero, false, false)
check('the player is watched', M.online[100] == true)

-- 2. what the player could wear
local worn, opts = M.playerGear(hero)
check('worn: nothing', worn[5] == 0)
check('body: brass (11) is not listed for a level 10', opts[5] and not (function() for _, x in ipairs(opts[5]) do if x == 12577 then return true end end end)())
check('body: bronze harness listed', opts[5] and opts[5][1] == 12576)
check('body: a WHM robe is not listed for a WAR', #opts[5] == 1)
check('main and sub: the sword in both', opts[0] and opts[0][1] == 16535 and opts[1] and opts[1][1] == 16535)
check('rings: both ring slots', opts[13] and opts[14] and opts[13][1] == 13500)
check('the crystal is nowhere', not opts[2] and not opts[3])
local q = queries
M.playerGear(hero)
check('item facts are asked once', queries == q)

-- 3. a mate's options from the Squads menu's own list
local mworn, mopts = M.mateGear(hero, squad[1])
check('mate worn: bronze harness', mworn[5] == 12576)
check('mate body options: brass harness', mopts[5] and mopts[5][1] == 12577)
check('mate head options: bronze cap', mopts[4] and mopts[4][1] == 12448)
check('nothing the command said reached the player', #hero.said == 0)
check('panelTake is put back', xi.squad.panelTake == nil)

-- 4. the tick writes the sheet (player first, then the mate)
M.tick()
clock = clock + 3
M.tick()
clock = clock + 6
M.tick()
local sheet = file(SHEET)
check('sheet written', sheet ~= nil)
check('sheet: the character', string.find(sheet, '\nC|100|Hurami|100%d|0\n') ~= nil)
check('sheet: the player row', has(sheet, 'P|100|0|Hurami|1|10'))
check('sheet: the mate row', has(sheet, 'P|100|2|Ayame|1|20'))
check('sheet: the mate wears', has(sheet, 'W|100|2|5|12576'))
check('sheet: the player body choices', has(sheet, 'O|100|0|5|12576'))
check('sheet: the item names', has(sheet, 'I|12577|11|brass_harness'))
local e = lines(sheet, 'E')[1]
local count = 0
for _ in string.gmatch(sheet, '[^\n]+') do count = count + 1 end
check('sheet: the end line counts', e == 'E|' .. (count - 1))

-- 5. wishes: the player puts on the harness, a mate the brass harness, a refused one, then a take-off
local f = io.open(WISHES, 'w')
f:write('1797200000001|100|0|5|12576\n')
f:write('1797200000002|100|2|5|12577\n')
f:write('1797200000003|100|0|5|13001\n')           -- a WHM robe for a WAR: refused
f:write('1797200000004|100|2|4|13000\n')           -- not given to the squad: refused by the command
f:write('1797200000005|555|0|4|12448\n')           -- another character (not online): waits
f:write('garbage line\n')
f:close()
clock = clock + 10
M.tick()
check('player wears the bronze harness', hero.equip[5] == 12576 and hero.lastContainer == 0)
check('mate wears the brass harness', squad[1].equip[1][5] == 12577)
check('the mate command was used', (function() for _, c in ipairs(commands) do if c == 'equip 2 12577 body ' then return true end end end)())
local res = M.results()
check('four results', #res == 4)
check('result 1 done', res[1].ok and res[1].text == 'You now wear Bronze harness (Body).')
check('result 2 done, in the command\'s words', res[2].ok and string.find(res[2].text, 'Ayame now wears brass_harness', 1, true) ~= nil)
check('result 3 refused: job', not res[3].ok and res[3].text == 'You cannot wear Robe of whm as WAR10.')
check('result 4 refused: not given', not res[4].ok and res[4].text == 'You have not given that to the squad.')
check('the player was told', #hero.said == 4 and string.sub(hero.said[1], 1, 11) == '(XIFO app) ')
check('the last wish id is kept exactly', M.chars()[100].last == 1797200000004)
clock = clock + 10
M.tick()
check('no wish is done twice', #M.results() == 4)
sheet = file(SHEET)
check('sheet: last wish id written whole', string.find(sheet, 'C|100|Hurami|%d+|1797200000004') ~= nil)
check('sheet: results written', has(sheet, 'D|1797200000001|100|0|5|12576|1|You now wear Bronze harness (Body).|1019'))
check('sheet: the player now wears it', has(sheet, 'W|100|0|5|12576'))

-- 5b. a line still being written (no line end) is not read yet
f = io.open(WISHES, 'a')
f:write('1797200000009|100|0|4|124')
f:close()
clock = clock + 10
M.tick()
check('a half-written line waits', #M.results() == 4 and hero.equip[4] == nil)
f = io.open(WISHES, 'w')
f:write('1797200000001|100|0|5|12576\n1797200000002|100|2|5|12577\n1797200000003|100|0|5|13001\n1797200000004|100|2|4|13000\n1797200000005|555|0|4|12448\n')
f:close()

-- 6. take it off; not carried any more; the game refuses
f = io.open(WISHES, 'a')
f:write('1797200000010|100|0|5|0\n')
f:write('1797200000011|100|0|4|12448\n')
f:write('1797200000012|100|2|5|0\n')
f:close()
hero.bags[0] = { 16535, 12576 }
clock = clock + 10
M.tick()
res = M.results()
check('took off', res[5].ok and hero.equip[5] == nil and res[5].text == 'You took off Bronze harness (Body).')
check('not carried', not res[6].ok and res[6].text == 'Bronze cap is not in your inventory or wardrobes any more.')
check('mate took off', res[7].ok and squad[1].equip[1][5] == 0)
hero.refuse = true
f = io.open(WISHES, 'a')
f:write('1797200000020|100|0|0|16535\n')
f:close()
clock = clock + 10
M.tick()
res = M.results()
check('the game refused: said so', not res[8].ok and string.find(res[8].text, 'did not put on Bronze sword', 1, true) ~= nil)

-- 7. a restart keeps the sheet: the last wish and the results come back
local keepChars = M.chars()[100].last
M.reset()
xi.appGear.SHEET_PATH, xi.appGear.WISHES_PATH = SHEET, WISHES
M.tick()
check('after a restart, the last wish is known', M.chars()[100] and M.chars()[100].last == keepChars)
check('after a restart, the results are known', #M.results() == 8)
check('after a restart, the mate row is known', M.chars()[100].who[2] and M.chars()[100].who[2].name == 'Ayame')
overrides['xi.player.onGameIn'](hero, false, true)
clock = clock + 10
M.tick()
check('after a restart, no wish is done again', #M.results() == 8)

-- 8. the other character logs in: its wish is done then
local alt = newPlayer(555, 'Alt')
players[555] = alt
overrides['xi.player.onGameIn'](alt, false, false)
clock = clock + 10
M.tick()
check('a waiting wish is done at login', alt.equip[4] == 12448)

-- 9. a mate that is gone leaves the sheet
squad = {}
for _ = 1, 4 do
    clock = clock + 10
    M.tick()
end
check('a gone mate is dropped', M.chars()[100].who[2] == nil)
players[100] = nil
clock = clock + 10
M.tick()
check('a player who left is not watched', not M.online[100])

os.remove(SHEET); os.remove(WISHES); os.remove(tmp)
print(string.format('app_gear: %d passed, %d failed', pass, fail))
os.exit(fail == 0 and 0 or 1)
