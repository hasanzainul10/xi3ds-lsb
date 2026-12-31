-- !squad give / equip / lockstyle end to end through squad.lua's own command (its test hooks), with the item functions
-- from the repository's SQL seed files (squad_item_names_fixture.lua). No server, no database; nothing is written.
--   luajit test_squad_item_commands.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                       <server>/scripts/enum/job_ability.lua <server>/sql
--   Lua 5.4: lua -e "unpack = unpack or table.unpack" test_squad_item_commands.lua ...   (the server runs LuaJIT)
local LUA, GAMBITS, JA_ENUM, SQL = arg[1], arg[2], arg[3], arg[4]
assert(LUA and GAMBITS and JA_ENUM and SQL, 'usage: test_squad_item_commands.lua <lua folder> gambits.lua job_ability.lua <sql>')
local here = (arg[0]:match('^(.*)[/\\][^/\\]*$') or '.')
local F = dofile(here .. '/squad_item_names_fixture.lua').load(SQL)

local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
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
       animation = { NONE = 0, ATTACK = 1, HEALING = 33 }, settings = { map = { EXP_RATE = 1, SUBJOB_RATIO = 1 } } }
setmetatable(xi, { __index = function(t, k) local v = setmetatable({}, { __index = function() return 0 end }) rawset(t, k, v) return v end })
xi.mobMod = { TRUST_DISTANCE = 77 }
xi.trust = { movementType = { NO_MOVE = -1, NON_COMBAT = -2, MELEE = 0, MID_RANGE = 6, LONG_RANGE = 12 } }
xi.magic = { spellFamily = registry(1), spell = registry(1) }
rawset(xi, 'jobAbility', nil)
dofile(JA_ENUM)
xi.effect = registry(1)
xi.effectFlag = { ERASABLE = 1 }
Module = { new = function() return { addOverride = function() end } end }
package.preload['modules/module_utils'] = function() return true end
for _, m in ipairs({ 'squad_starter_gear', 'squad_rulesets', 'squad_ability_rules', 'squad_ja_jobs_data', 'squad_item_names' }) do
    package.preload['modules/custom/lua/' .. m] = function() return dofile(LUA .. '/' .. m .. '.lua') end
end

local W = { squad = {}, unlocks = {}, equip = {}, unlockCalls = {} }
GetSquad = function() return W.squad end
GetSquadUnlocks = function() return W.unlocks end
UnlockSquadItem = function(charId, itemId) W.unlockCalls[#W.unlockCalls + 1] = itemId; W.unlocks[itemId] = true end
SetSquadEquip = function(mateId, job, slot, itemId) W.equip[#W.equip + 1] = { mate = mateId, job = job, slot = slot, item = itemId } end
BuildStarterGear = function() return {} end
SaveSquadMate = function() return 1 end
FindSquadItem, GetItemIDByName, GetSquadItemInfo, GetReadOnlyItem = F.FindSquadItem, F.GetItemIDByName, F.GetSquadItemInfo, F.GetReadOnlyItem

__SQUAD_TEST = {}
assert(loadfile(LUA .. '/squad.lua'))()
local H = __SQUAD_TEST.hooks
assert(H and H.commandObj, 'squad.lua without test hooks')
local cmd = H.commandObj

-- ---------------------------------------------------------------- a player with bags, and one level 75 Warrior mate
local WAR = 1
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
local function reset(bag, unlocks)
    W.squad = { { id = 7, slot = 1, name = 'Mira', mjob = WAR, sjob = 0, jobs = { [WAR] = { level = 75, exp = 0 } }, equip = {}, race = 1, face = 0 } }
    W.unlocks, W.equip, W.unlockCalls = {}, {}, {}
    for _, id in ipairs(unlocks or {}) do W.unlocks[id] = true end
    return newPlayer(bag)
end
local function run(p, ...)
    local first = #p.printed + 1
    local ok, err = pcall(cmd.onTrigger, p, ...)
    check(ok, 'command ran: ' .. tostring(err))
    return table.concat(p.printed, '\n', first)
end

-- ================================================================= give
section('!squad give')
local p = reset({ 17228 })
local said = run(p, 'give', 'Light', 'Crossbow', '+1')
check(W.unlockCalls[1] == 17228 and p.deleted[1] == 17228 and has(said, 'You give light_crossbow_+1 to your squad'), 'give Light Crossbow +1: ' .. said)
p = reset({ 17228 })
said = run(p, 'give', 'light_crossbow_+1')
check(W.unlockCalls[1] == 17228 and has(said, 'You give light_crossbow_+1'), 'give light_crossbow_+1 (one word, as before): ' .. said)
p = reset({ 17228 })
said = run(p, 'give', '17228')
check(W.unlockCalls[1] == 17228, 'give 17228 (an id, as before): ' .. said)
p = reset({ 12440 })
said = run(p, 'give', 'LEATHER_BANDANA')
check(W.unlockCalls[1] == 12440, 'give LEATHER_BANDANA: ' .. said)
p = reset({ 12440 })
said = run(p, 'give', 'Leather', 'Bandana')
check(W.unlockCalls[1] == 12440, 'give Leather Bandana: ' .. said)
p = reset({ 12542 })
said = run(p, 'give', 'Leather', 'Bandana', '+1')
check(W.unlockCalls[1] == 12542 and has(said, 'lth._bandana_+1'), 'give Leather Bandana +1 (full name, stored short): ' .. said)
p = reset({ 17175 })
said = run(p, 'give', 'Shortbow', '+1')
check(W.unlockCalls[1] == 17175, 'give Shortbow +1: ' .. said)
p = reset({ 17175 })
said = run(p, 'give', 'Short', 'Bow', '+1')
check(#W.unlockCalls == 0 and has(said, 'Item not found') and has(said, 'Shortbow, not Short Bow'), 'give Short Bow +1: not found, with the spelling hint: ' .. said)
p = reset({})
said = run(p, 'give', 'Light', 'Crossbow', '+1')
check(#W.unlockCalls == 0 and has(said, 'You do not have light_crossbow_+1 with you'), 'not carried: the old check still answers: ' .. said)
p = reset({ 17228 }, { 17228 })
said = run(p, 'give', 'Light', 'Crossbow', '+1')
check(#W.unlockCalls == 0 and has(said, 'already has'), 'already given: the old check still answers: ' .. said)
p = reset({ 19001 })
said = run(p, 'give', 'Gastraphetes')
check(W.unlockCalls[1] == 19001, 'an ambiguous name, one of them in your bags: that one: ' .. said)
p = reset({})
said = run(p, 'give', 'Gastraphetes')
check(#W.unlockCalls == 0 and has(said, 'More than one item is called "Gastraphetes"') and has(said, 'Use its id'), 'ambiguous, none yours: asks for the id: ' .. said)
p = reset({ 18981, 19001 })
said = run(p, 'give', 'Gastraphetes')
check(#W.unlockCalls == 0 and has(said, 'Yours: 18981, 19001'), 'ambiguous, two yours: asks for the id and lists them: ' .. said)
for _, typed in ipairs({ { "marauder's", 'knife' }, { "marauder's_knife" }, { '\253\7\2\65\124\253' } }) do -- (Altair, 2026-12-13)
    p = reset({ 16764 })
    said = run(p, 'give', unpack(typed))
    check(W.unlockCalls[1] == 16764, 'give Marauder\'s Knife: ' .. said)
end
p = reset({}, { 16764 })
said = run(p, 'equip', '1', "Marauder's", 'Knife', 'main')
check(not has(said, 'Item not found'), 'equip 1 Marauder\'s Knife main is understood: ' .. said)
p = reset({ 12576 })
said = run(p, 'give', 'bronze_harness')
check(W.unlockCalls[1] == 12576, 'give bronze_harness (the help text example): ' .. said)

-- ================================================================= equip
section('!squad equip')
p = reset({}, { 12440, 12542, 17228 })
said = run(p, 'equip', '1', 'Leather', 'Bandana', 'head')
check(#W.equip == 1 and W.equip[1].item == 12440 and W.equip[1].slot == 4 and W.equip[1].job == WAR, 'equip 1 Leather Bandana head: ' .. said)
p = reset({}, { 12440 })
said = run(p, 'equip', '1', 'leather_bandana')
check(#W.equip == 1 and W.equip[1].item == 12440 and W.equip[1].slot == 4, 'equip 1 leather_bandana (no slot: the item\'s own): ' .. said)
p = reset({}, { 12542 })
said = run(p, 'equip', '1', 'Leather', 'Bandana', '+1', 'head')
check(#W.equip == 1 and W.equip[1].item == 12542, 'equip 1 Leather Bandana +1 head: ' .. said)
p = reset({}, { 17228 })
said = run(p, 'equip', '1', '17228', 'range')
check(#W.equip == 1 and W.equip[1].item == 17228 and W.equip[1].slot == 2, 'equip 1 17228 range (the Squad window\'s form): ' .. said)
p = reset({}, { 17228 })
said = run(p, 'equip', '1', 'Light', 'Crossbow', '+1')
check(#W.equip == 1 and W.equip[1].item == 17228 and W.equip[1].slot == 2, 'equip 1 Light Crossbow +1: ' .. said)
p = reset({}, { 12440 })
said = run(p, 'equip', '1', 'leather_bandana', 'hed')
check(#W.equip == 0 and has(said, 'does not fit that slot'), 'a mistyped equip slot: the old answer: ' .. said)
p = reset({}, { 12440 })
said = run(p, 'equip', '1', 'leather_bandana', 'body')
check(#W.equip == 0 and has(said, 'does not fit that slot'), 'a slot the item does not fit: the old answer: ' .. said)
p = reset({}, {})
said = run(p, 'equip', '1', 'Leather', 'Bandana')
check(#W.equip == 0 and has(said, 'has not been given to your squad yet. Use !squad give Leather Bandana first.'), 'not given yet: the hint repeats the name typed: ' .. said)
p = reset({}, { 19001 })
said = run(p, 'equip', '1', 'Gastraphetes')
check(#W.equip <= 1 and (#W.equip == 0 or W.equip[1].item == 19001), 'ambiguous: only the given one can be chosen: ' .. said)
check(not has(said, 'More than one item'), 'ambiguous, exactly one given to the squad: no question: ' .. said)
p = reset({}, {})
said = run(p, 'equip', '1', 'Short', 'Bow', '+1')
check(#W.equip == 0 and has(said, 'Item not found'), 'equip Short Bow +1: not found: ' .. said)

-- ================================================================= lockstyle
section('!squad lockstyle')
p = reset({}, { 12440 })
said = run(p, 'lockstyle', '1', 'Leather', 'Bandana', 'head')
check(p.vars['SQUAD_LS_7_4'] == 12440, 'lockstyle 1 Leather Bandana head: ' .. said)
p = reset({}, { 12542 })
said = run(p, 'lockstyle', '1', 'Leather', 'Bandana', '+1')
check(p.vars['SQUAD_LS_7_4'] == 12542, 'lockstyle 1 Leather Bandana +1 (no slot: the first look slot it fits): ' .. said)
p = reset({}, { 17228 })
said = run(p, 'lockstyle', '1', '17228', 'range')
check(p.vars['SQUAD_LS_7_2'] == 17228, 'lockstyle 1 17228 range (the Squad window\'s form): ' .. said)
p = reset({}, { 12440 })
said = run(p, 'lockstyle', '1', 'leather_bandana', 'hed')
check(p.vars['SQUAD_LS_7_4'] == 12440, 'a mistyped slot: the item\'s own look slot, as before: ' .. said)
p = reset({}, {})
said = run(p, 'lockstyle', '1', 'Short', 'Bow', '+1')
check(has(said, 'Item not found, or not something you can wear'), 'lockstyle Short Bow +1: ' .. said)
p = reset({}, { 12440 })
p.vars['SQUAD_LS_7_4'] = 12440
said = run(p, 'lockstyle', '1', 'off', 'head')
check(p.vars['SQUAD_LS_7_4'] == 0, 'lockstyle 1 off head (unchanged): ' .. said)

section('artifact gear from the Gear window')
do
    local scripts = string.format('%s/../../../scripts/', LUA)
    dofile(string.format('%senum/item.lua', scripts))
    dofile(string.format('%senum/slot.lua', scripts))
    dofile(string.format('%senum/job.codegen.lua', scripts))
    local slips = dofile(string.format('%sglobals/porter_slip_items.lua', scripts))
    package.loaded['scripts/globals/porter_slip_items'] = slips
    package.loaded['modules/custom/lua/squad_copy_items'] = dofile(string.format('%s/squad_copy_items.lua', LUA))
    squadCopyItems = nil
    local oldBags, oldGear, oldKeep = xi.squad.bags, xi.squad.bagGear, squadKeepGear
    local bags, keep = false, true
    xi.squad.bags = { worldOn = function() return bags end }
    xi.squad.bagGear = { on = function() return bags end }
    squadKeepGear = function() return keep end
    local boots = xi.item.HEALERS_DUCKBILLS
    local function whm()
        W.squad[1].mjob = xi.job.WHM
        W.squad[1].jobs = { [xi.job.WHM] = { level = 75, exp = 0 } }
    end

    p = reset({ boots, xi.item.HEALERS_CAP, xi.item.FIGHTERS_CALLIGAE, xi.item.HEALERS_DUCKBILLS_P1 })
    whm()
    said = run(p, 'giveaf', '1', '8')
    check(has(said, 'squadpanel:af|1|8|14091|') and has(said, 'squadpanel:afend|1|8|0'), string.format('offers Duckbills: %s', said))
    check(not has(said, tostring(xi.item.HEALERS_CAP)) and not has(said, tostring(xi.item.FIGHTERS_CALLIGAE))
        and not has(said, tostring(xi.item.HEALERS_DUCKBILLS_P1)), 'correct slot, job and base AF only')
    check(#W.unlockCalls == 0 and #p.deleted == 0, 'reading a list grants and consumes nothing')
    run(p, 'giveaf', '1', '4', '14091')
    run(p, 'giveaf', '1', '8', tostring(xi.item.FIGHTERS_CALLIGAE))
    run(p, 'giveaf', '1', '8', tostring(xi.item.HEALERS_DUCKBILLS_P1))
    run(p, 'giveaf', '2', '8', '14091')
    run(p, 'giveaf', '1', '8', 'unknown')
    check(#W.unlockCalls == 0 and #p.deleted == 0, 'wrong slot, job, tier, card or id rejected')
    p.bag[boots] = 0
    said = run(p, 'giveaf', '1', '8', '14091')
    check(has(said, 'afend|1|8|-1') and #W.unlockCalls == 0, 'no longer owned')
    p.bag[boots] = 1
    bags = true
    said = run(p, 'giveaf', '1', '8', '14091')
    check(has(said, 'Bag window') and #W.unlockCalls == 0 and #p.deleted == 0, 'individual bags still control level three')
    bags = false
    said = run(p, 'giveaf', '1', '8', '14091')
    check(has(said, 'afend|1|8|14091') and W.unlocks[boots] and p.bag[boots] == 1 and #p.deleted == 0, 'confirmed only, no loss')
    said = run(p, 'giveaf', '1', '8')
    check(not has(said, 'squadpanel:af|'), 'already unlocked not offered')
    run(p, 'giveaf', '1', '8', '14091')
    check(#W.unlockCalls == 1 and p.bag[boots] == 1 and #W.equip == 0, 'idempotent, no auto-equip')
    keep = false
    p = reset({ boots })
    said = run(p, 'give', "Healer's", 'Duckbills')
    check(W.unlocks[boots] and #p.deleted == 0, string.format('typed name with apostrophe: %s', said))
    local total = 0
    for _, id in ipairs(slips[xi.item.MOOGLE_STORAGE_SLIP_04]) do
        local info = GetSquadItemInfo(id)
        if info.valid and info.jobs > 0 and info.jobs < 2 ^ xi.job.PUP then
            total = total + 1
            p = reset({ id })
            said = run(p, 'give', tostring(id))
            check(W.unlocks[id] and #p.deleted == 0 and p.bag[id] == 1, string.format('keep original with switch off: %s', tostring(id)))
        end
    end

    check(total == 109, string.format('90 armor and 19 AF1 items through ToAU: %s', tostring(total)))
    xi.squad.bags, xi.squad.bagGear, squadKeepGear = oldBags, oldGear, oldKeep
end

section('server equipment rules and read-only scores')
do
    local original = GetSquadItemInfo
    local stats = { [14228] = {}, [15618] = {} }
    for line in io.lines(SQL .. '/item_mods.sql') do
        local item, mod, value = line:match('VALUES %((%d+),(%d+),([%-0-9]+)%)')
        if stats[tonumber(item)] then stats[tonumber(item)][tonumber(mod)] = tonumber(value) end
    end
    local admiral
    for line in io.lines(LUA .. '/../../phoenix/sql/pxi_item_equipment.sql') do
        admiral = admiral or tonumber(line:match('jobs. = (%d+) WHERE .itemId. = 12384;'))
    end
    check(admiral == 192 and original(12384).jobs == 193, 'Phoenix removes WAR from Admiral Shield')
    GetSquadItemInfo = function(id)
        local info = original(id)
        if id == 12384 then info.jobs = admiral end
        info.mods = stats[id]
        return info
    end
    p = reset({})
    said = run(p, 'gearcheck', '12384')
    check(has(said, 'Server jobs: PLD DRK') and not has(said, 'WAR') and has(said, 'client'), 'current era mask: ' .. said)
    check(has(run(p, 'gearcheck', '12305'), 'Server jobs: WAR'), 'an allowed shield still lists WAR')
    local current = W.squad[1]
    current.mjob, current.jobs = 15, { [15] = { level = 75, exp = 0 } }
    dofile(LUA .. '/../../../scripts/enum/mod.codegen.lua')
    dofile(LUA .. '/../late/squad_gear_score.lua')
    local G = SQUAD_GEAR_SCORE
    local before = G.rate(GetSquadItemInfo(14228), 15, 75)
    said = run(p, 'score', '1', '14228')
    check(has(said, '7.010') and has(said, 'MP +3.750') and has(said, 'level +0.260') and has(said, 'Pet'),
        'wearer-only score for the artifact legs: ' .. said)
    said = run(p, 'score', '1', '15618')
    check(has(said, '12.885') and has(said, 'MP +6.250') and has(said, 'MND +0.600'), 'vendor legs: ' .. said)
    check(G.rate(GetSquadItemInfo(14228), 15, 75) == before, 'explaining does not change the rating')
    check(has(run(p, 'score', '1', '12384'), 'SMN cannot wear'), 'job restrictions precede a rating')
    current.mjob, current.jobs = 3, { [3] = { level = 75, exp = 0 } }
    stats[15618][xi.mod.ENMITY] = -2
    check(has(run(p, 'score', '1', '15618'), 'ENMITY +1.600'), 'negative enmity is positive for WHM')
    check(#W.unlockCalls == 0 and #W.equip == 0 and #p.deleted == 0, 'checks never grant, take or equip items')
    GetSquadItemInfo = original
end

-- ================================================================= other commands are unaffected
section('other commands')
p = reset({}, {})
said = run(p, 'list')
check(has(said, 'Mira'), '!squad list: ' .. said)
said = run(p, 'unlocked')
check(has(said, 'Your squad has been given 0 item(s)'), '!squad unlocked: ' .. said)

io.write(string.format('\npassed %d, failed %d\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
