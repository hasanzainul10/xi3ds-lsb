-- lua/squad_ciphers.lua: Cipher looks for squad mates (2026-12-03, the user). A mate drawn as a story character of its
-- own race; the Ciphers from battlefields, NMs, quests, missions and Ventures; the story unlocks.
-- The file is loaded the way the map server loads a module file (the real modules/module_utils.lua) with the real
-- quest, mission, zone and battlefield numbers, the real squad_ventures.lua, the server's own Trusts and item rows
-- (data/trusts.yaml, sql/item_basic.sql), the zone data, and stand-in players. No server, no database; nothing is
-- written.
--   luajit test_squad_ciphers.lua <server folder>
local SERVER = arg[1]
assert(SERVER, 'usage: test_squad_ciphers.lua <server folder>')

local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function section(n) io.write('\n== ', n, '\n') end
local function read(path)
    local f = io.open(path, 'rb')
    if not f then return nil end
    local text = f:read('*a')
    f:close()
    return text
end

package.path = SERVER .. '/?.lua;' .. package.path
xi    = { settings = { main = {} }, msg = { channel = { SYSTEM_3 = 29 } }, inv = { INVENTORY = 0 }, squad = {} }
utils = { splitStr = function() return {} end }
zones = { [230] = { text = { ITEM_OBTAINED = 6390 } } }

assert(loadfile(SERVER .. '/scripts/enum/quest_log.codegen.lua'))()
assert(loadfile(SERVER .. '/scripts/enum/zone.codegen.lua'))()
assert(loadfile(SERVER .. '/scripts/globals/quests.lua'))()
assert(loadfile(SERVER .. '/scripts/globals/missions.lua'))()
assert(loadfile(SERVER .. '/modules/module_utils.lua'))()                       -- as the loader does first
package.loaded['modules/module_utils'] = true                                   -- the file's own require
package.preload['modules/custom/lua/kit_paths'] = function() return { kit = '/nowhere/' } end   -- no venture files are read here

-- the squad's unlock rows (squad.cpp): [char id] = { [item id] = true }
local rows = {}
GetSquadUnlocks = function(charId) local t = {} for k, v in pairs(rows[charId] or {}) do t[k] = v end return t end
UnlockSquadItem = function(charId, itemId) rows[charId] = rows[charId] or {} rows[charId][itemId] = true end

local chunk = assert(loadfile(SERVER .. '/modules/custom/lua/squad_ciphers.lua'))
local module = chunk()
local C = SQUAD_CIPHERS
-- (2026-12-04) the old one-race rule is checked below as it was (C.ANY_RACE = false); 'any race' at the end checks the new
C.ANY_RACE = false
local V = require('modules/custom/lua/squad_ventures')                          -- the same table squad.lua gets

-- a stand-in player. Every chat line is kept, and none may be longer than the game shows (150 bytes).
local longLine = nil
local nextId = 100
local function newPlayer(opts)
    opts = opts or {}
    nextId = nextId + 1
    local p = { id = nextId, vars = {}, lines = {}, items = {}, free = opts.free or 10, ranks = opts.ranks or { 0, 0, 0 },
                quests = {}, missions = {}, current = {}, gm = opts.gm or 0, special = {}, prefixReads = 0, timers = {} }
    function p:getID() return self.id end
    function p:getName() return 'Tester' end
    function p:isPC() return true end
    function p:getGMLevel() return self.gm end
    function p:getZoneID() return 230 end
    function p:getCharVar(name) return self.vars[name] or 0 end
    function p:setCharVar(name, value) self.vars[name] = value ~= 0 and value or nil end
    function p:getCharVarsWithPrefix(prefix) self.prefixReads = self.prefixReads + 1 return {} end
    function p:getRank(nation) return self.ranks[nation + 1] or 0 end
    function p:hasCompletedQuest(log, id) return self.quests[log .. ':' .. id] == true end
    function p:hasCompletedMission(log, id) return self.missions[log .. ':' .. id] == true end
    function p:getCurrentMission(log) return self.current[log] or 0 end
    function p:hasItem(id) return (self.items[id] or 0) > 0 end
    function p:getFreeSlotsCount() return self.free end
    function p:addItem(id)
        if self.free <= 0 then return nil end
        self.free = self.free - 1
        self.items[id] = (self.items[id] or 0) + 1
        return {}
    end
    function p:delItem(id, n)
        if (self.items[id] or 0) < 1 then return false end
        self.items[id] = self.items[id] - 1
        return true
    end
    function p:delItemAt(id, n, bag, slot)
        if opts.cannotTake or (self.items[id] or 0) < 1 then return false end
        self.items[id] = self.items[id] - 1
        return true
    end
    function p:messageSpecial(text, param) self.special[#self.special + 1] = { text, param } end
    function p:printToPlayer(text, channel)
        if #text > 150 and longLine == nil then longLine = text end
        self.lines[#self.lines + 1] = text
    end
    function p:timer(ms, fn) self.timers[#self.timers + 1] = { ms, fn } end
    return p
end
local function said(p, pattern)
    for _, line in ipairs(p.lines) do
        if line:find(pattern) then return line end
    end
    return nil
end
local function clear(p) p.lines = {} end
local function quest(p, log, area, name) p.quests[xi.questLog[log] .. ':' .. xi.quest.id[area][name]] = true end
local function mission(p, log, area, name) p.missions[xi.mission.log_id[log] .. ':' .. xi.mission.id[area][name]] = true end
local realRandom = math.random
local function always() math.random = function(n) if n then return 1 end return 0 end end        -- every roll wins, the first of a list
local function never() math.random = function(n) if n then return n end return 0.9999 end end     -- no roll wins
local function plain(text) return (string.lower(tostring(text)):gsub('[^%w]', '')) end

-----------------------------------
section('the list')
-----------------------------------
check(type(C) == 'table' and xi.squad.ciphers == C, 'the file sets SQUAD_CIPHERS and xi.squad.ciphers')
local keys, models, items, bits, perRace, withItem, story = {}, {}, {}, {}, {}, 0, 0
local clean = true
for _, look in ipairs(C.LOOKS) do
    if keys[look.key] or models[look.model] or (look.item > 0 and items[look.item]) or (look.item == 0 and bits[look.bit]) then
        clean = false
        io.write('  twice: ', look.key, '\n')
    end
    keys[look.key], models[look.model] = true, true
    if look.item > 0 then items[look.item] = true withItem = withItem + 1 else bits[look.bit] = true story = story + 1 end
    local wire = string.format('squadsheet:cipherlock|%s|%s', look.name, look.how)
    local how = look.how:gsub('; Randomized characters: a squad may bring it home from a venture$', '')
    if not (look.race >= 1 and look.race <= 8 and look.key == plain(look.key) and #how > 5 and #how <= 70 and #wire <= 150
        and ((look.item > 0 and look.bit == -1 and C.isCipher(look.item)) or (look.item == 0 and look.bit >= 0 and look.bit <= 30))) then
        clean = false
        io.write('  not well formed: ', look.key, '\n')
    end
    perRace[look.race] = (perRace[look.race] or 0) + 1
end
check(clean, 'no key, model, Cipher or story bit twice, and every line is well formed')
check(withItem == 28 and story == 19 and #C.LOOKS == 47, '28 looks with a Cipher and 19 story looks (got ' .. withItem .. ' and ' .. story .. ')')
local least = 99
for race = 1, 8 do least = math.min(least, perRace[race] or 0) end
check(least >= 4, 'every race and gender has at least four looks (least: ' .. least .. ')')
check(C.byKey.ovjang == nil and C.byKey.mnejing == nil and C.byKey.gessho == nil, 'the automatons and Gessho are left out (no mate is one)')
check(C.byItem[10159] == nil and C.byItem[10137] == nil and C.byItem[10133] == nil and C.byItem[10141] == nil and C.byItem[10119] == nil,
    'later Ciphers are not looks (Lion II, Lilisette, Ferreous Coffin, Kuyin; Rainemard waits for the user\'s word)')

-- one line per look, in the form the launcher reads (launcher_cipher.py LOOK_LINE)
local source = read(SERVER .. '/modules/custom/lua/squad_ciphers.lua')
local parsed = 0
for key, model, race, item, bit in source:gmatch("\n    { key = '(%w+)', name = '[^\n]-', model = (%d+), race = (%d), item = (%d+), bit = (%-?%d+), how = '[^\n]-' },") do
    local look = C.byKey[key]
    if look and look.model == tonumber(model) and look.race == tonumber(race) and look.item == tonumber(item) and look.bit == tonumber(bit) then
        parsed = parsed + 1
    end
end
check(parsed == #C.LOOKS, 'every look is one line in the launcher\'s form (' .. parsed .. ' of ' .. #C.LOOKS .. ')')

-----------------------------------
section('the server\'s own Trusts and Cipher items')
-----------------------------------
-- (2026-12-26) data/trusts.yaml (the Trusts left sql/mob_pools.sql): each trust's key, then its name (the name shown),
-- species and look ({type: standard, model: N}). The species are names now: humes, elvaan, tarutaru, mithra, galks.
local pools = {}
do
    local key, shown, species
    for line in (read(SERVER .. '/data/trusts.yaml') .. '\n'):gmatch('(.-)\r?\n') do
        local trust = line:match('^  ([%w_]+):%s*$')
        if trust then
            key, shown, species = trust, nil, nil
        elseif key then
            shown   = line:match('^    name:%s+(.-)%s*$') or shown
            species = line:match('^    species:%s+([%w_]+)') or species
            local model = tonumber(line:match('^%s+look:%s+{type: standard, model: (%d+)}'))
            if model and model >= 3000 and model < 3200 then
                pools[model] = { name = key, shown = (shown or ''):gsub("'", ''), species = species }
            end
        end
    end
end
local SPECIES = { humes = { [1] = true, [2] = true }, elvaan = { [3] = true, [4] = true }, tarutaru = { [5] = true, [6] = true },
                  mithra = { [7] = true }, galks = { [8] = true } }
local trustsOk = true
for _, look in ipairs(C.LOOKS) do
    local row = pools[look.model]
    local want = plain(look.name):gsub('angel', '')        -- (Ark Angel HM is shown as ArkHM)
    if row == nil or not (SPECIES[row.species] or {})[look.race] or plain(row.shown):sub(1, #want) ~= want then
        trustsOk = false
        io.write('  ', look.key, ': model ', look.model, ' is ', row and (row.shown .. ', species ' .. row.species) or 'no Trust', '\n')
    end
end
check(trustsOk, 'every look\'s model is that character\'s Trust, of the race the look is for')

local itemRows = {}
for id, long in read(SERVER .. '/sql/item_basic.sql'):gmatch("%((%d+),%d+,'(cipher_of_[^']*)'") do
    itemRows[tonumber(id)] = long
end
local itemsOk = true
for _, look in ipairs(C.LOOKS) do
    if look.item > 0 then
        local long = itemRows[look.item] or ''
        local who  = plain((long:match('^cipher_of_(.-)s_alter_ego$') or '?'))
        if not (C.ALIASES[who] == look.key or plain(look.name):sub(1, #who) == who) then
            itemsOk = false
            io.write('  ', look.key, ': item ', look.item, ' is ', long, '\n')
        end
    end
end
check(itemsOk, 'every look\'s Cipher is that character\'s Cipher item')
check(itemRows[C.ITEM_FIRST] ~= nil and itemRows[C.ITEM_LAST] ~= nil and itemRows[C.ITEM_FIRST - 1] == nil and itemRows[C.ITEM_LAST + 1] == nil,
    'the Cipher items are 10112 to 10193')

-----------------------------------
section('where they come from')
-----------------------------------
local from = {}
local function source1(key, kind)
    if C.byKey[key] == nil then
        check(false, kind .. ' names a look that does not exist: ' .. tostring(key))
        return
    end
    from[key] = (from[key] or 0) + 1
end
for _, entry in pairs(C.BATTLEFIELDS) do source1(entry[1], 'battlefield') end
for _, entry in pairs(C.NM_DROPS) do source1(entry[1], 'NM') end
for key in pairs(C.EARNED) do source1(key, 'story') end
for _, key in ipairs(C.VENTURE) do source1(key, 'venture') end
local oneEach = true
for _, look in ipairs(C.LOOKS) do
    if from[look.key] ~= 1 or (look.item == 0 and C.EARNED[look.key] == nil) then
        oneEach = false
        io.write('  ', look.key, ': ', tostring(from[look.key]), ' sources\n')
    end
end
check(oneEach, 'every look has exactly one source, and a story look a story source')
check(#C.VENTURE == 5 and C.byKey.arkhm.race == 1 and C.byKey.arkev.race == 4 and C.byKey.arkmr.race == 7 and C.byKey.arktt.race == 5
    and C.byKey.arkgk.race == 8, 'the five Ark Angels are the venture looks')
for _, key in ipairs(C.VENTURE) do
    check(C.EARNED[key] == nil, key .. ' comes from Ventures only')
end

-- battlefield numbers against scripts/globals/battlefield.lua
local fields = {}
for name, id in read(SERVER .. '/scripts/globals/battlefield.lua'):gmatch('\n%s+([%u_%d]+)%s+=%s+(%d+),') do
    fields[name] = fields[name] or tonumber(id)
end
local BF = { [1] = 'TAILS_OF_WOE', [9] = 'SHOOTING_FISH', [97] = 'STEAMED_SPROUTS', [98] = 'DIVINE_PUNISHERS', [105] = 'CHARMING_TRIO',
             [112] = 'ROYALE_RAMBLE', [224] = 'MOONLIT_PATH' }
local bfOk, bfCount = true, 0
for id, entry in pairs(C.BATTLEFIELDS) do
    bfCount = bfCount + 1
    local words = plain((BF[id] or '?'):gsub('_', ' '))
    if fields[BF[id] or '?'] ~= id or not plain(C.byKey[entry[1]].how):find(words, 1, true) or not C.byKey[entry[1]].how:find('%(' .. entry[2] .. '%%%)') then
        bfOk = false
        io.write('  battlefield ', id, ' ', tostring(BF[id]), ' for ', entry[1], '\n')
    end
end
check(bfOk and bfCount == 7, 'the seven battlefields are the ones the looks\' lines name, with their chance')

-- NMs against the zone data
local ZONE_DIR = { [110] = 'rolanberry_fields', [176] = 'sea_serpent_grotto', [79] = 'caedarva_mire', [51] = 'wajaom_woodlands', [61] = 'mount_zhayolm' }
local nmOk, nmCount = true, 0
for name, entry in pairs(C.NM_DROPS) do
    nmCount = nmCount + 1
    local dir  = ZONE_DIR[entry[3]]
    local data = dir and read(SERVER .. '/data/zones/' .. dir .. '/mobs.yaml') or ''
    local at   = data:find('\n  ' .. name .. ':', 1, true)
    local body = at and data:sub(at, at + 400) or ''
    local how  = C.byKey[entry[1]].how
    if not at or not body:find('notorious', 1, true) or xi.zone[string.upper(dir or '?')] ~= entry[3]
        or not plain(how):find(plain(name), 1, true) or not plain(how):find(plain(dir), 1, true) or not how:find('%(' .. entry[2] .. '%%%)') then
        nmOk = false
        io.write('  NM ', name, ' in zone ', tostring(entry[3]), '\n')
    end
end
check(nmOk and nmCount == 5, 'the five NMs are notorious monsters of the zones the looks\' lines name, with their chance')

-- quests and missions against the real numbers
local storyOk = true
for key, cond in pairs(C.EARNED) do
    local ok = false
    if cond[1] == 'rank' then
        ok = cond[2] >= 1 and cond[2] <= 10 and C.byKey[key].how:find('rank ' .. cond[2] .. ' ', 1, true) ~= nil
    elseif cond[1] == 'quest' then
        ok = xi.questLog[cond[2]] ~= nil and type(xi.quest.id[cond[3]]) == 'table' and type(xi.quest.id[cond[3]][cond[4]]) == 'number'
            and xi.quest.area[xi.questLog[cond[2]]] == cond[3]
    elseif cond[1] == 'mission' then
        ok = xi.mission.log_id[cond[2]] ~= nil and type(xi.mission.id[cond[3]]) == 'table' and type(xi.mission.id[cond[3]][cond[4]]) == 'number'
            and xi.mission.area[xi.mission.log_id[cond[2]]] == cond[3]
    end
    if ok and cond[1] ~= 'rank' and cond[4] ~= 'THE_EMPRESS_CROWNED' then
        -- the line names the quest or mission (THE_WARRIORS_PATH -> "The Warrior's Path")
        ok = plain(C.byKey[key].how):find(plain(cond[4]), 1, true) ~= nil
    end
    if not ok then
        storyOk = false
        io.write('  ', key, ': ', table.concat(cond, ' '), '\n')
    end
end
check(storyOk, 'every quest and mission exists under that name in its log, and the look\'s line names it')

-----------------------------------
section('story looks')
-----------------------------------
local p = newPlayer({ ranks = { 0, 3, 0 } })
check(C.rank(p) == 3, 'the rank that counts is the highest in any nation')
local fresh = C.sync(p)
check(#fresh == 3 and C.has(p, C.byKey.naji) and C.has(p, C.byKey.excenmille) and C.has(p, C.byKey.kupipi) and not C.has(p, C.byKey.ayame),
    'rank 3 unlocks Excenmille, Naji and Kupipi and nothing else')
check(said(p, 'New squad looks %(3%): ') ~= nil, 'several looks at once are told in one line')
clear(p)
check(#C.sync(p) == 0 and #p.lines == 0, 'nothing is told twice')
p.ranks = { 0, 1, 0 }
check(C.has(p, C.byKey.naji), 'a look that was earned stays after a change of nation')
p.ranks = { 10, 1, 0 }
fresh = C.sync(p)
check(#fresh == 8 and C.has(p, C.byKey.trion) and C.has(p, C.byKey.shantotto) and C.has(p, C.byKey.ironeater), 'rank 10 unlocks the rest of the nation looks')

p = newPlayer()
mission(p, 'COP', 'cop', 'THE_MOTHERCRYSTALS')
fresh = C.sync(p)
check(#fresh == 1 and fresh[1].key == 'prishe' and said(p, 'New squad look: Prishe %(') ~= nil, 'The Mothercrystals unlocks Prishe, and says so')
p = newPlayer()
p.current[xi.mission.log_id.TOAU] = xi.mission.id.toau.ETERNAL_MERCENARY
C.sync(p)
check(C.has(p, C.byKey.nashmeira) and C.has(p, C.byKey.zazarg) and C.has(p, C.byKey.gadalar), 'a character past the last Aht Urhgan mission has Nashmeira and the generals')
p = newPlayer()
p.current[xi.mission.log_id.TOAU] = 65535
C.sync(p)
check(not C.has(p, C.byKey.nashmeira), 'no mission (65535) is not "past it"')
p = newPlayer()
quest(p, 'JEUNO', 'jeuno', 'SHATTERING_STARS')
C.sync(p)
check(C.has(p, C.byKey.maat) and p.vars[C.VAR_STORY] == 2 ^ C.byKey.maat.bit, 'Shattering Stars unlocks Maat (one bit in [Cipher]Story)')

-----------------------------------
section('Ciphers for quests and missions')
-----------------------------------
p = newPlayer()
quest(p, 'BASTOK', 'bastok', 'BLADE_OF_DARKNESS')
mission(p, 'COP', 'cop', 'DAWN')
C.checkMilestones(p)
check(p.items[10112] == 1 and p.items[10173] == 1 and not C.has(p, C.byKey.zeid), 'a finished quest and mission hand over their Ciphers (Zeid, Selh\'teus): in the bags, not unlocked yet')
check(said(p, '^Cipher: Zeid! %(for the quest Blade of Darkness%) Trade it to a Classic squadmate or use !squad give 10112 to unlock the look%.$') ~= nil, 'the line says why and what to do with it')
check(#p.special == 2 and p.special[1][1] == 6390, 'the game\'s own "obtained" line is shown')
clear(p)
C.checkMilestones(p)
check(p.items[10112] == 1 and #p.lines == 0, 'not again while the Cipher is in the bags')
p.items[10112] = 0
clear(p)
C.checkMilestones(p)
check((p.items[10112] or 0) == 0 and #p.lines == 0, 'a Cipher thrown away does not come back when you change areas (Discord tealeah_)')
check(p.vars[C.VAR_GIVEN .. 'zeid'] == 1, 'and the hand-over is kept per look')
UnlockSquadItem(p.id, 10112)
C.checkMilestones(p)
check((p.items[10112] or 0) == 0, 'not again once the squad has the look')
p = newPlayer()
quest(p, 'BASTOK', 'bastok', 'BLADE_OF_DARKNESS')
p.items[10112] = 1
C.checkMilestones(p)
check(p.vars[C.VAR_GIVEN .. 'zeid'] == 1 and p.items[10112] == 1, 'a Cipher already in the bags counts as handed over')

p = newPlayer({ free = 0 })
quest(p, 'BASTOK', 'bastok', 'CIDS_SECRET')
C.checkMilestones(p)
check((p.items[10138] or 0) == 0 and C.has(p, C.byKey.cid) and said(p, 'Your bags are full. Saved to your collection') ~= nil,
    'with no room the look goes straight to the squad')

p = newPlayer()
p.vars['[Bot]Started'] = 1
quest(p, 'BASTOK', 'bastok', 'CIDS_SECRET')
p.ranks = { 10, 0, 0 }
C.checkMilestones(p)
check(next(p.items) == nil and p.vars[C.VAR_STORY] == nil, 'a bot player gets nothing')

-----------------------------------
section('NMs and battlefields')
-----------------------------------
local function mob(name, zone, master)
    return { getName = function() return name end, getZoneID = function() return zone end, getMaster = function() return master end }
end
p = newPlayer()
always()
check(C.onMobDeath(mob('Simurgh', 110), p) == 'item' and p.items[10113] == 1, 'Simurgh in Rolanberry Fields can drop Cipher: Lion')
check(said(p, 'it dropped from Simurgh') ~= nil, 'the line names the NM')
check(C.onMobDeath(mob('Simurgh', 110), p) == nil and p.items[10113] == 1, 'not a second one while you carry it')
p = newPlayer()
check(C.onMobDeath(mob('Simurgh', 77), p) == nil, 'a Nyzul Isle copy drops none')
check(C.onMobDeath(mob('Simurgh', 110, {}), p) == nil, 'a pet called Simurgh drops none')
check(C.onMobDeath(mob('Experimental_Lamia', 79), p) == 'item' and said(p, 'it dropped from Experimental Lamia') ~= nil, 'the Experimental Lamia: Najelith')
never()
p = newPlayer()
check(C.onMobDeath(mob('Hydra', 51), p) == nil and next(p.items) == nil, 'a lost roll gives nothing')
always()
UnlockSquadItem(p.id, 10145)
check(C.onMobDeath(mob('Hydra', 51), p) == nil, 'nothing when the squad has the look already')

local function field(id) return { getID = function() return id end } end
p = newPlayer()
check(C.onBattlefieldWin(p, field(1)) == 'item' and p.items[10139] == 1, 'Tails of Woe can give Cipher: Rahal')
check(C.onBattlefieldWin(p, field(224)) == 'item' and p.items[10134] == 1, 'The Moonlit Path can give Cipher: Star Sibyl')
check(C.onBattlefieldWin(p, field(2)) == nil, 'another battlefield gives none')
never()
check(C.onBattlefieldWin(newPlayer(), field(97)) == nil, 'a lost roll gives nothing')
math.random = realRandom

-- the overrides run the game's own function first, then ours
local names = {}
for _, o in ipairs(module.overrides) do names[o.name] = o.func end
check(names['xi.player.onGameIn'] and names['xi.mob.onMobDeathEx'] and names['Battlefield.onBattlefieldWin'] and names['BattlefieldQuest.onBattlefieldWin'],
    'the module overrides log in, monster deaths and both kinds of battlefield win')
local order = {}
local base = { onMobDeathEx = function() order[#order + 1] = 'game' end, onGameIn = function() order[#order + 1] = 'game' return 'kept' end }
applyOverride(base, 'onMobDeathEx', names['xi.mob.onMobDeathEx'], 'xi.mob.onMobDeathEx', 'test')
applyOverride(base, 'onGameIn', names['xi.player.onGameIn'], 'xi.player.onGameIn', 'test')
always()
p = newPlayer()
base.onMobDeathEx(mob('Charybdis', 176), p, true, false)
check(order[1] == 'game' and p.items[10148] == 1, 'a monster\'s death: the game\'s part, then the Cipher (Charybdis: Gilgamesh)')
math.random = realRandom
p = newPlayer({ ranks = { 5, 0, 0 } })
check(base.onGameIn(p, false, true) == 'kept' and #p.timers == 1 and p.timers[1][1] == 5000, 'log in and area changes: the game\'s answer is kept, the check comes 5 seconds later')
p.timers[1][2](p)
check(C.has(p, C.byKey.ayame), 'that check finds what the story has unlocked')

-----------------------------------
section('Ventures: the Ark Angels')
-----------------------------------
check(type(V.homeHooks.ciphers) == 'function', 'squad_ventures.lua has the hook')
check(C.ventureChance(12) == 24 and C.ventureChance(1) == 2 and C.ventureChance(0) == 0 and C.ventureChance(40) == 24, '2% an hour, 24% for the longest venture')
xi.settings.main.CIPHER_VENTURE_CHANCE = 5
check(C.ventureChance(12) == 60, 'main.CIPHER_VENTURE_CHANCE changes it')
xi.settings.main.CIPHER_VENTURE_CHANCE = nil
p = newPlayer()
local told = {}
local function tell(who, text) told[#told + 1] = text end
always()
check(V.homeHooks.ciphers(p, { id = 1, camp = 'Valkurm Dunes', hours = 12, mates = 2 }, tell) == 'item' and p.items[10188] == 1,
    'a squad home from a venture can bring an Ark Angel\'s Cipher')
check(#told == 1 and told[1]:find('Cipher: Ark Angel HM! %(found near Valkurm Dunes%)') ~= nil and #p.lines == 0, 'it is told with the venture\'s own lines')
check(C.onVentureHome(p, { camp = 'x', hours = 0 }, tell) == nil, 'a venture of no time brings nothing')
for _, id in ipairs({ 10189, 10190, 10191 }) do UnlockSquadItem(p.id, id) end
told = {}
check(C.onVentureHome(p, { camp = 'Qufim Island', hours = 12 }, tell) == 'item' and p.items[10192] == 1, 'only one you do not have yet (Ark Angel GK was the last)')
check(C.onVentureHome(p, { camp = 'Qufim Island', hours = 12 }, tell) == nil, 'nothing once you have all five')
p = newPlayer({ free = 0 })
told = {}
C.onVentureHome(p, { camp = 'the Eastern Altepa Desert', hours = 12 }, tell)
local short = #told >= 2
for _, line in ipairs(told) do short = short and #line <= 150 end
check(short and C.has(p, C.byKey.arkhm), 'with full bags it goes to the squad, in lines short enough for the game')
never()
check(C.onVentureHome(newPlayer(), { camp = 'x', hours = 12 }, tell) == nil, 'a lost roll brings nothing')
math.random = realRandom

-----------------------------------
section('giving a Cipher to the squad')
-----------------------------------
local owner, trader = newPlayer(), newPlayer()
trader.items[10113] = 1
local spoken = {}
local function speak(event, vars) spoken[#spoken + 1] = { event, vars } end
C.onTrade(trader, owner, {}, { itemId = 10113, slot = 3 }, speak)
check(C.has(owner, C.byKey.lion) and trader.items[10113] == 0 and spoken[1][1] == 'thanks' and spoken[1][2].item == 'Cipher of Lion',
    'a Cipher traded to a mate: used up, the look is its master\'s squad\'s, the mate says thanks')
check(said(trader, 'Your squad mates can look like Lion now') ~= nil, 'and the trader is told')
trader.items[10113] = 1
C.onTrade(trader, owner, {}, { itemId = 10113, slot = 3 }, speak)
check(spoken[2][1] == 'alreadyhave' and trader.items[10113] == 1, 'a second one is not taken')
trader.items[10159] = 1
C.onTrade(trader, owner, {}, { itemId = 10159, slot = 4 }, speak)
check(spoken[3][1] == 'cannotuse' and trader.items[10159] == 1 and said(trader, 'from after this world\'s era') ~= nil, 'a later Cipher (Lion II) is refused and kept')
local stuck = newPlayer({ cannotTake = true })
stuck.items[10112] = 1
C.onTrade(stuck, owner, {}, { itemId = 10112, slot = 1 }, speak)
check(spoken[4][1] == 'failed' and not C.has(owner, C.byKey.zeid), 'an item that cannot be taken unlocks nothing')
check(C.isCipher(10112) and C.isCipher(10193) and not C.isCipher(10111) and not C.isCipher(10194) and not C.isCipher(nil), 'isCipher: items 10112 to 10193')
check(C.tradeName(10113) == 'Cipher: Lion (look)' and C.tradeName(2238) == nil, '!squad unlocked can name a Cipher row')

p = newPlayer()
p.items[10114] = 1
C.give(p, 10114)
check(C.has(p, C.byKey.tenzen) and p.items[10114] == 0 and said(p, 'You give the Cipher: Tenzen to your squad') ~= nil, '!squad give works for a Cipher')
clear(p)
C.give(p, 10126)
check(not C.has(p, C.byKey.aldo) and said(p, 'You do not have the Cipher: Aldo with you') ~= nil, 'not one you do not carry')

-----------------------------------
section('the look a mate wears')
-----------------------------------
p = newPlayer({ ranks = { 10, 0, 0 } })
C.sync(p)
local galka = { id = 7, slot = 1, name = 'Gregor', race = 8 }
local humeF = { id = 8, slot = 2, name = 'Elsa', race = 2 }
local norace = { id = 9, slot = 3, name = 'Bob', race = 0 }
check(C.mateRace(p, galka) == 8 and C.mateRace(p, norace) == 1, 'a mate\'s race (none chosen: a Hume male)')
xi.hardcore = { randomSquadLook = function(player, mate) if mate.id == 9 then return 7, 2 end return nil end }
check(C.mateRace(p, norace) == 7 and C.mateRace(p, galka) == 8, 'a Randomized mate: the race fate rolled')
xi.hardcore = nil
C.setMate(p, 7, 3021)
check(C.current(p, galka).key == 'ironeater', 'a Galka mate set to Iron Eater')
check(C.spawnModel(p, galka) == 0, 'an xi_map without the engine draws no Cipher look (the choice is kept)')
SquadCipherEngine = function() return 1 end
local realTime = os.time
os.time = function() return 1000 end
check(C.spawnModel(p, galka) == 3021 and p.prefixReads == 1, 'with the engine the model goes to the spawn, after a fresh read of the variables')
C.spawnModel(p, galka)
check(p.prefixReads == 1, 'the variables are read from the database once a second at most')
os.time = function() return 1001 end
C.spawnModel(p, galka)
check(p.prefixReads == 2, 'and again a second later (the launcher may have saved a look meanwhile)')
os.time = realTime
C.setMate(p, 8, 3021)
check(C.spawnModel(p, humeF) == 0, 'a look of another race is not drawn')
C.setMate(p, 8, 3011)
check(C.spawnModel(p, humeF) == 0, 'a look that is not unlocked is not drawn')
UnlockSquadItem(p.id, 10113)
check(C.spawnModel(p, humeF) == 3011 and C.spawnModel(p, humeF, 4) == 0, 'unlocked: drawn, for the race the call uses')
C.setMate(p, 8, 0)
check(C.spawnModel(p, humeF) == 0 and p.vars[C.VAR_MATE .. 8] == nil, 'off: its own look')

-----------------------------------
section('the Squads menu\'s lines')
-----------------------------------
local sent = {}
local function send(who, text) sent[#sent + 1] = text end
C.setMate(p, 8, 3011)
C.sheet(p, humeF, send)
check(sent[1] == 'squadsheet:cipher|3011|Lion|1', 'the first line: what the mate wears, and that this server draws it')
local opts, locks, shortLines = {}, {}, true
for _, line in ipairs(sent) do
    shortLines = shortLines and #line <= 150
    local model, name = line:match('^squadsheet:cipheropt|(%d+)|(.+)$')
    if model then opts[#opts + 1] = name end
    local lockName, how = line:match('^squadsheet:cipherlock|([^|]+)|(.+)$')
    if lockName then locks[#locks + 1] = lockName .. '=' .. how end
end
check(table.concat(opts, ',') == 'Ayame,Lion' and #locks == 3 and shortLines, 'then what a Hume F mate can wear (Ayame, Lion) and the three still to find, in short lines')
check(table.concat(locks, ';'):find('Nashmeira=finish the Aht Urhgan missions', 1, true) ~= nil, 'a locked look says how to find it')
sent = {}
SquadCipherEngine = nil
C.sheet(p, galka, send)
check(sent[1] == 'squadsheet:cipher|3021|Iron Eater|0', 'without the engine the menu is told so')
SquadCipherEngine = function() return 1 end

-----------------------------------
section('!squad cipher')
-----------------------------------
local squad = { galka, humeF, norace }
clear(p)
C.command(p, squad)
check(said(p, '^Cipher looks: 12 of 47%.') ~= nil and said(p, '^Hume F: Ayame, Lion$') ~= nil and said(p, '^Galka: Iron Eater$') ~= nil, 'alone: how many, and which, by race')
clear(p)
C.command(p, squad, 'all')
check(said(p, '^To find: Zeid %(Galka%): finish the quest Blade of Darkness; Randomized characters: a squad may bring it home from a venture%.$') ~= nil and said(p, '^To find: Lion') == nil, 'all: everything still to find, with how')
clear(p)
C.command(p, squad, 'Gregor')
check(said(p, '^Gregor %(Galka%): looks like Iron Eater%.$') ~= nil and said(p, '^Can wear: Iron Eater%.$') ~= nil
    and said(p, '^To find: Ark Angel GK: a squad may bring it home from a venture%.$') ~= nil, 'a mate: what it wears, what fits, what is left for its race')
clear(p)
C.command(p, squad, '2', 'ayame')
check(p.vars[C.VAR_MATE .. 8] == 3004 and said(p, '^Elsa now looks like Ayame%. Dismiss and call them again to apply%.$') ~= nil, 'by slot and key')
C.command(p, squad, 'elsa', '3011')
check(p.vars[C.VAR_MATE .. 8] == 3011, 'by name and model number (the menu sends the number)')
C.command(p, squad, 'Elsa', 'aya')
check(p.vars[C.VAR_MATE .. 8] == 3004, 'by the start of a name')
clear(p)
C.command(p, squad, 'Elsa', 'iron', 'eater')
check(p.vars[C.VAR_MATE .. 8] == 3004 and said(p, '^Elsa cannot look like Iron Eater: that look is for Galka mates, and Elsa is a Hume F%.$') ~= nil, 'a look of another race is refused, with the reason')
clear(p)
C.command(p, squad, 'Gregor', 'zeid')
check(p.vars[C.VAR_MATE .. 7] == 3021 and table.concat(p.lines, ' '):find('Gregor cannot look like Zeid: not unlocked yet (finish the quest Blade of Darkness; Randomized characters: a squad may bring it home from a venture).', 1, true) ~= nil, 'a locked look is refused, with both ways to find it')
clear(p)
C.command(p, squad, 'Bob', 'ark')
check(said(p, 'More than one look fits "ark"') ~= nil, 'a word that fits several looks asks for more')
clear(p)
C.command(p, squad, 'Bob', 'nobody')
check(said(p, 'No look is called "nobody"') ~= nil, 'an unknown look')
clear(p)
C.command(p, squad, 'Nobody', 'lion')
check(said(p, 'You have no squad mate called Nobody') ~= nil, 'an unknown mate')
clear(p)
C.command(p, squad, 'Gregor', 'off')
check(p.vars[C.VAR_MATE .. 7] == nil and said(p, '^Gregor shows its own look again%. Dismiss and call them again to apply%.$') ~= nil, 'off')
clear(p)
C.command(p, squad, 'unlock', 'zeid')
check(not C.has(p, C.byKey.zeid) and said(p, 'no squad mate called unlock') ~= nil, 'unlock is nothing for a player')
p.gm = 1
C.command(p, squad, 'unlock', 'zeid')
C.command(p, squad, 'unlock', 'ulmia')
check(C.has(p, C.byKey.zeid) and C.has(p, C.byKey.ulmia), 'a GM can unlock a look to see it (a Cipher look and a story look)')
p.gm = 0
check(C.find('Ark Angel HM').key == 'arkhm' and C.find('aahm').key == 'arkhm' and C.find('sibyl').key == 'starsibyl' and C.find('selh\'teus').key == 'selhteus'
    and C.find('Karaha-Baruha').key == 'karaha' and C.find('naj') == nil, 'looks are found by name, key, short name or a part only one has')

-----------------------------------
section('the pieces around it')
-----------------------------------
local squadLua = read(SERVER .. '/modules/custom/lua/squad.lua') or ''
check(squadLua:find("if action == 'cipher' or action == 'ciphers' then", 1, true) ~= nil, 'squad.lua: !squad cipher')
check(squadLua:find('SQUAD_CIPHERS.onTrade(player, owner, trust, offer', 1, true) ~= nil, 'squad.lua: a Cipher traded to a mate')
check(squadLua:find('SQUAD_CIPHERS.give(player, itemId)', 1, true) ~= nil, 'squad.lua: !squad give')
check(squadLua:find('cipher    = cipherLook,', 1, true) ~= nil and squadLua:find("trust:setLocalVar('SQUAD_CIPHER', cipherLook)", 1, true) ~= nil,
    'squad.lua: the look goes to the spawn and is marked on the mate')
check(squadLua:find('pcall(SQUAD_CIPHERS.sheet, player, mate, say)', 1, true) ~= nil and squadLua:find("and ',cipher' or ''", 1, true) ~= nil,
    'squad.lua: the menu\'s lines and its cap word')
check(squadLua:find("player:setCharVar('SQUAD_CIPHER_' .. mate.id, 0)", 1, true) ~= nil, 'squad.lua: a deleted mate\'s look is cleared')
local squadCpp = read(SERVER .. '/modules/custom/cpp/squad.cpp') or ''
check(squadCpp:find('spec.get_or("cipher", 0)', 1, true) ~= nil and squadCpp:find('"SquadCipherEngine"', 1, true) ~= nil, 'squad.cpp reads the look and sets the marker')
local trustCpp = read(SERVER .. '/src/map/utils/trustutils.cpp') or ''
check(trustCpp:find('PTrust->look.modelid = spec->cipherModel;', 1, true) ~= nil
    and (read(SERVER .. '/src/map/utils/trustutils.h') or ''):find('uint16 cipherModel{ 0 };', 1, true) ~= nil, 'trustutils draws it')
check((read(SERVER .. '/modules/custom/lua/mounts.lua') or ''):find("mate:getLocalVar('SQUAD_CIPHER') == 0", 1, true) ~= nil, 'mounts.lua: a Cipher-look mate is not put on a chocobo')
local init = read(SERVER .. '/modules/init.txt') or ''
local atSquad, atCiphers = init:find('\ncustom/lua/squad.lua', 1, true), init:find('\ncustom/lua/squad_ciphers.lua', 1, true)
check(atSquad ~= nil and atCiphers ~= nil and atCiphers > atSquad, 'init.txt loads it, after squad.lua')
check(longLine == nil, 'no chat line is longer than the game shows (150 bytes)' .. (longLine and (': ' .. longLine) or ''))

-----------------------------------
section('any race (2026-12-04, Jaymz; Hurami: drop the race rule)')
-----------------------------------
C.ANY_RACE = true
check(C.spawnModel(p, humeF) ~= nil, 'with the rule dropped the checks still run')
C.setMate(p, 8, 3021)                      -- Iron Eater (a Galka look, unlocked by rank 7) on Elsa, a Hume F
check(C.spawnModel(p, humeF) == 3021, 'a look of another race is drawn')
sent = {}
C.sheet(p, humeF, send)
local anyOpts = {}
for _, line in ipairs(sent) do
    local name = line:match('^squadsheet:cipheropt|%d+|(.+)$')
    if name then anyOpts[#anyOpts + 1] = name end
end
local unlockedNow = 0
for _ in pairs(C.unlocked(p)) do unlockedNow = unlockedNow + 1 end
check(#anyOpts == unlockedNow and unlockedNow > 2, 'the menu offers every unlocked look to any mate (' .. #anyOpts .. ' of ' .. unlockedNow .. ')')
clear(p)
C.command(p, squad, 'Elsa', 'iron', 'eater')
check(p.vars[C.VAR_MATE .. 8] == 3021 and said(p, '^Elsa now looks like Iron Eater') ~= nil, 'a look of another race is accepted')
clear(p)
local lockedKey
for _, look in ipairs(C.sorted) do if not C.unlocked(p)[look.key] then lockedKey = look.key break end end
C.command(p, squad, 'Gregor', lockedKey)
check(lockedKey ~= nil and said(p, 'not unlocked yet') ~= nil, 'a locked look is still refused')

section('New and Classic trade hints')
local newSquad = true
xi.recruits = {
    newBodies = function()
        return newSquad
    end,
}
p = newPlayer()
for _, key in ipairs(C.VENTURE) do
    local look = C.byKey[key]
    clear(p)
    check(C.award(p, look, 'found near Valkurm Dunes') == 'item', 'award a Cipher')
    local text = table.concat(p.lines, ' ')
    check(text:find(string.format('!squad give %d', look.item), 1, true) and text:find('collection') and text:find('V2')
        and not text:find('Trade it'), 'collection only, no promise of a wearable V2 look')
    check(p.items[look.item] == 1 and not C.has(p, look), 'reading the hint consumes nothing')
    clear(p)
    C.give(p, look.item)
    check(C.has(p, look) and p.items[look.item] == 0 and said(p, 'collection'), 'one used and the unlock is saved')
    p.items[look.item] = 1
    C.give(p, look.item)
    check(p.items[look.item] == 1, 'a duplicate stays in the bag')
end
clear(p)
C.sheet(p, galka)
check(#p.lines == 0, 'no unusable Cipher choices in a New profile')
p.free = 0
check(C.award(p, C.byKey.lion) == 'squad' and C.has(p, C.byKey.lion) and said(p, 'collection'), 'full bags save the look')
newSquad = false
clear(p)
C.sheet(p, galka)
check(said(p, 'squadsheet:cipheropt|3113|Ark Angel HM'), 'the same profile offers the saved look in Classic')
check(longLine == nil, 'all trade hints fit the chat limit')

io.write(string.format('\n%d passed, %d failed\n', passed, failed))
if failed > 0 then os.exit(1) end
