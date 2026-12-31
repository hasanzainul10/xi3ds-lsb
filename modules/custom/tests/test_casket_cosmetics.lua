-- luajit modules/custom/tests/test_casket_cosmetics.lua   (from the server folder)
-- (2026-12-14, Jaymz) a golden casket's costume piece is one nobody real in the party owns, even when a squadmate
-- landed the killing blow, and whoever opens it never gets one they already own. Runs both casket modules.
local pass, fail = 0, 0
local function check(ok, what) if ok then pass = pass + 1 else fail = fail + 1 print('FAIL: ' .. what) end end

local function freshWorld()
    local overrides, commands = {}, {}
    Module = { new = function() return { addOverride = function(_, name, fn) overrides[name] = fn end } end }
    package.loaded['modules/module_utils'] = true
    package.loaded['scripts/globals/caskets'] = true
    package.loaded['modules/custom/lua/casket_loot_custom'] = {
        cosmetics = { 101, 102, 103 },
        blue = { [5] = { { 1, 1 } } }, brown = { [5] = { { 2, 1 } } },
    }
    xi = {
        objType = { PC = 1, NPC = 2 }, status = { NORMAL = 0 }, effect = { INVISIBLE = 69 },
        item = { POTION = 4112, HI_POTION = 4116, X_POTION = 4120 },
        caskets = {}, animationString = {}, settings = { main = { CASKET_DROP_RATE = 1 } },
        module = { registerCommand = function(name, cmd) commands[name] = cmd end },
    }
    utils = { randomEntry = function(t) return t[1] end, clamp = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end }
    math.randomFloat = function() return 0 end   -- every casket is a golden one
    math.randomInt = function(a) return a end
    GetSystemTime = function() return 100 end
    super = function() end
    npcUtil = { giveItem = function() return true end }
    return overrides, commands
end

local bots = {}
BotIsBot = function(id) return bots[id] == true end

local function person(id, owned, leader)
    local p = { owned = owned or {}, printed = {}, treasure = {} }
    p.getID = function() return id end
    p.getObjType = function() return xi.objType.PC end
    p.hasItem = function(_, item) return p.owned[item] == true end
    p.getLeaderID = function() return leader or id end
    p.printToPlayer = function(_, text) p.printed[#p.printed + 1] = text end
    p.addTreasure = function(_, item) p.treasure[#p.treasure + 1] = item end
    p.delStatusEffect = function() end
    p.isPC = function() return true end
    p.getMainJob = function() return 1 end
    p.getMainLvl = function() return 5 end
    p.getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end
    p.getZoneID = function() return 90 end
    p.addGil = function() end
    p.getFreeSlotsCount = function() return 10 end
    return p
end

local function party(members)
    for _, m in ipairs(members) do m.getAlliance = function() return members end end
end

local function casketNpc()
    local npc = { vars = {} }
    npc.getLocalVar = function(_, k) return npc.vars[k] or 0 end
    npc.setLocalVar = function(_, k, v) npc.vars[k] = v end
    for _, f in ipairs({ 'setModelId', 'setAnimationSub', 'setStatus', 'entityAnimationPacket', 'timer', 'setUntargetable' }) do
        npc[f] = function() end
    end
    return npc
end

-- Jaymz owns 101 (the Aldo Unity shirt of the report); his squadmate (a bot) owns nothing and lands the blow
local function jaymzAndBot()
    bots = { [2] = true }
    local jaymz = person(1, { [101] = true }, 1)
    local bot = person(2, {}, 1)
    party({ jaymz, bot })
    return jaymz, bot
end

-------------------------------------------------- the game's own caskets (casket_tweaks.lua)
do
    local overrides = freshWorld()
    dofile('modules/custom/lua/casket_tweaks.lua')
    local jaymz, bot = jaymzAndBot()
    local npc = casketNpc()
    npc.vars['[caskets]SPAWNSTATUS'] = 1
    npc.vars['[caskets]SPAWNTIME'] = 100
    npc.vars['[caskets]MOBLVL'] = 5
    local zone = { queryEntitiesByName = function() return { npc } end }
    overrides['xi.caskets.spawnCasket'](bot, { getZone = function() return zone end }, 0, 0, 0, 0)
    check(npc.vars['[caskets]SUPER'] == 1, 'game casket: it turned golden')
    check(npc.vars['[caskets]ITEM1'] == 102, 'game casket: a squadmate killed it, yet the piece is one Jaymz does not own (got ' .. tostring(npc.vars['[caskets]ITEM1']) .. ')')

    -- an older casket already holding a piece he owns: opening it swaps the piece
    npc.vars['[caskets]ITEM1'] = 101
    npc.vars['[caskets]PARTYID'] = 1
    overrides['xi.caskets.onTrigger'](jaymz, npc)
    check(npc.vars['[caskets]ITEM1'] == 102, 'game casket: opening swaps an owned piece for a new one')

    -- he owns them all: the slot is emptied and he is told why
    jaymz.owned = { [101] = true, [102] = true, [103] = true }
    jaymz.printed = {}
    npc.vars['[caskets]ITEM1'] = 101
    overrides['xi.caskets.onTrigger'](jaymz, npc)
    check(npc.vars['[caskets]ITEM1'] == 0 and #jaymz.printed == 1, 'game casket: owns every piece, so gil only, with a line saying so')

    -- an ordinary casket's items are never touched
    local plain = casketNpc()
    plain.vars['[caskets]ITEM1'] = 101
    plain.vars['[caskets]PARTYID'] = 1
    overrides['xi.caskets.onTrigger'](jaymz, plain)
    check(plain.vars['[caskets]ITEM1'] == 101, 'game casket: a non-golden casket is left alone')

    -- another party cannot change it
    local stranger = person(9, {}, 9)
    npc.vars['[caskets]ITEM1'] = 101
    overrides['xi.caskets.onTrigger'](stranger, npc)
    check(npc.vars['[caskets]ITEM1'] == 101, 'game casket: another party does not touch it')
end

-------------------------------------------------- the extra caskets (extra_caskets.lua)
do
    local overrides, commands = freshWorld()
    local spawned
    local zone = { getName = function() return 'Davoi' end, insertDynamicEntity = function(_, def)
        spawned = casketNpc()
        spawned.def = def
        return spawned
    end }
    dofile('modules/custom/lua/extra_caskets.lua')
    local jaymz, bot = jaymzAndBot()
    for _, p in ipairs({ jaymz, bot }) do
        p.getZone = function() return zone end
        p.getZoneID = function() return 90 end
    end

    commands['extracasket'].onTrigger(bot)
    check(spawned ~= nil and spawned.def.look == 969, 'extra casket: a golden one appeared')
    check(spawned.vars.ITEM1 == 102, 'extra casket: a squadmate killed it, yet the piece is one Jaymz does not own (got ' .. tostring(spawned.vars.ITEM1) .. ')')

    -- opening one that holds a piece he owns hands out a new piece instead
    spawned.vars.ITEM1 = 101
    spawned.def.onTrigger(jaymz, spawned)
    check(#jaymz.treasure == 1 and jaymz.treasure[1] == 102, 'extra casket: opening gives a piece he does not own')

    -- he owns them all: nothing goes in the pool, the gil still comes, and he is told why
    commands['extracasket'].onTrigger(bot)
    jaymz.owned = { [101] = true, [102] = true, [103] = true }
    jaymz.treasure, jaymz.printed = {}, {}
    local gil = 0
    jaymz.addGil = function(_, g) gil = gil + g end
    spawned.vars.ITEM1 = 101
    spawned.def.onTrigger(jaymz, spawned)
    check(#jaymz.treasure == 0 and gil > 0, 'extra casket: owns every piece, so only gil')
    check(jaymz.printed[1] and jaymz.printed[1]:find('every costume piece') ~= nil, 'extra casket: a line says why')

    -- ordinary items are untouched
    local plain = casketNpc()
    plain.vars.PARTYID = 1
    plain.vars.ITEM1 = 55
    jaymz.treasure = {}
    spawned.def.onTrigger(jaymz, plain)
    check(jaymz.treasure[1] == 55, 'extra casket: ordinary items are handed out as they are')
end

-------------------------------------------------- a group of bots alone: the killer is the only opener
do
    local overrides = freshWorld()
    dofile('modules/custom/lua/casket_tweaks.lua')
    bots = { [5] = true, [6] = true }
    local a, b = person(5, { [101] = true }, 5), person(6, { [102] = true }, 5)
    party({ a, b })
    local npc = casketNpc()
    npc.vars['[caskets]SPAWNSTATUS'] = 1
    npc.vars['[caskets]SPAWNTIME'] = 100
    local zone = { queryEntitiesByName = function() return { npc } end }
    overrides['xi.caskets.spawnCasket'](a, { getZone = function() return zone end }, 0, 0, 0, 0)
    check(npc.vars['[caskets]ITEM1'] == 102, 'bot group: the piece is picked against the killer, as before')
end

print(string.format('%d passed, %d failed', pass, fail))
os.exit(fail == 0 and 0 or 1)
