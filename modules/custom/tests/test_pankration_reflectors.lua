-- (2026-12-12) Pankration phase 1 (modules/pankration/lua/pankration_reflectors.lua): a soul plate and an ice crystal
-- become a Soul Reflector at a manager, a screener makes it official, a forger shows it and !pitname renames it,
-- !pitevent arms an event probe. The real module file is loaded with stand-ins for the module system and the game.
--   luajit test_pankration_reflectors.lua <server root>
local SERVER = assert(arg[1], 'usage: test_pankration_reflectors.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local COLOSSEUM, WHITEGATE = 71, 50
local PLATE, REFLECTOR, OFFICIAL, ICE, FIRE = 2477, 2478, 2500, 4097, 4096
local GOBLIN, BEE = 133, 48

xi = {
    item = { SOUL_PLATE = PLATE, SOUL_REFLECTOR = REFLECTOR, OFFICIAL_SOUL_REFLECTOR = OFFICIAL, ICE_CRYSTAL = ICE },
    zone = { THE_COLOSSEUM = COLOSSEUM },
    msg = { channel = { SAY = 0, SYSTEM_3 = 29 } },
    module = {},
}
dofile(SERVER .. '/scripts/enum/pankration.lua')
xi.pankration.prohibitedFamilies = { [GOBLIN] = true }
zones = { [COLOSSEUM] = { text = { ITEM_OBTAINED = 6395 } } }

local nextRandom = {}
math.randomInt = function(lo, hi) local v = table.remove(nextRandom, 1) or lo; assert(v >= lo and v <= hi); return v end

local overrides, commands = {}, {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function(self, target, fn) overrides[target] = fn end } end
    xi.module.registerCommand = function(name, command) commands[name] = command end
    return true
end

dofile(SERVER .. '/scripts/data/pankration.lua')
xi.pankration.PIT_MONSTER = 'Pit_Monster'
xi.pankration.matches = {}
dofile(SERVER .. '/modules/pankration/lua/pankration_reflectors.lua')
-- The forger's readout lists the skills with phase 4's !pitskills lines.
dofile(SERVER .. '/modules/pankration/lua/pankration_skills.lua')

local function call(target, ...)
    local fn = assert(overrides[target], 'no override for ' .. target)
    setfenv(fn, setmetatable({ super = function() end }, { __index = _G }))
    return fn(...)
end

local function newItem(id, data)
    local item = { id = id, data = data or {} }
    item.getExData = function(self) return self.data end
    item.setExData = function(self, t) for k, v in pairs(t) do self.data[k] = v end end
    return item
end

local function newPlayer(opts)
    opts = opts or {}
    local p = { id = 7, lines = {}, said = {}, items = {}, special = {}, zoneId = opts.zoneId or COLOSSEUM,
                distance = opts.distance or 3, free = opts.free or 10 }
    p.getID = function(self) return self.id end
    p.printToPlayer = function(self, text, channel, name)
        if name then table.insert(self.said, { name, text }) else table.insert(self.lines, text) end
    end
    p.getFreeSlotsCount = function(self) return self.free end
    p.getCharVar = function(self) return 0 end
    p.addItem = function(self, t)
        if self.free == 0 or (t.id == OFFICIAL and self:hasItem(OFFICIAL)) then return nil end
        local item = newItem(t.id)
        table.insert(self.items, item)
        return item
    end
    p.hasItem = function(self, id) for _, i in ipairs(self.items) do if i.id == id then return true end end return false end
    p.findItem = function(self, id) for _, i in ipairs(self.items) do if i.id == id then return i end end return nil end
    p.tradeComplete = function(self) self.traded = true end
    p.messageSpecial = function(self, textId, itemId) table.insert(self.special, { textId, itemId }) end
    p.startEvent = function(self, csid, params) self.event = { csid, params } end
    p.getZoneID = function(self) return self.zoneId end
    p.getZone = function() return { queryEntitiesByName = function(_, name) return name == 'Saco_Alyahka' and { {} } or {} end } end
    p.checkDistance = function(self) return self.distance end
    return p
end

-- slots: list of { itemId, item object or nil }
local function newTrade(slots)
    return {
        getItemId = function(_, s) local e = slots[s + 1]; return e and e[1] or 0 end,
        getItem = function(_, s) local e = slots[s + 1]; return e and e[2] end,
        getItemCount = function() return #slots end,
        hasItemQty = function(_, id, qty) local n = 0; for _, e in ipairs(slots) do if e[1] == id then n = n + 1 end end; return n == qty end,
    }
end

local npc = { getPacketName = function() return 'Abhrem' end }
local plate = function(t) return newItem(PLATE, t) end

check(xi.zones.The_Colosseum.npcs.Abhrem and xi.zones.The_Colosseum.npcs.Vyki_Parabuji, 'the scriptless NPCs get the tables the map server reads')
for _, name in ipairs({ 'Abhrem', 'Idjham', 'Biwhal', 'Whashai', 'Kadjayhal', 'Ghalizham', 'Wharoub', 'Zhashdi', 'Bebo_Jhatabia', 'Masya_Rhaliduva', 'Saco_Alyahka', 'Vyki_Parabuji' }) do
    for _, fn in ipairs({ 'onTrigger', 'onTrade', 'onEventUpdate', 'onEventFinish' }) do
        check(overrides[string.format('xi.zones.The_Colosseum.npcs.%s.%s', name, fn)], name .. ' has ' .. fn)
    end
end

-- Manager: plate + ice crystal into a reflector
nextRandom = { 5, 9, 12, 3 }
local p = newPlayer()
call('xi.zones.The_Colosseum.npcs.Abhrem.onTrade', p, npc, newTrade({ { ICE }, { PLATE, plate({ poolId = 321, familyId = BEE, level = 47, feralSkill = 140 }) } }))
local r = p.items[1]
check(p.traded and r and r.id == REFLECTOR, 'plate and ice crystal give a Soul Reflector')
check(p.special[1] and p.special[1][2] == REFLECTOR, 'Obtained line for the reflector')
check(r.data.poolId == 321 and r.data.level == 4 and r.data.discipline == 0 and r.data.exp == 0, 'pool from the plate, level 47 / 10 = 4, discipline 0')
check(r.data.nameFirst == 5 and r.data.nameLast == 9 and r.data.temperament == 12 and r.data.aggressiveness == 3, 'random name and temper')
check(#r.data.feralSkills == 7 and r.data.feralSkills[6].skillId == 140 and r.data.feralSkills[6].level == 4 and r.data.feralSkills[1].skillId == 0, 'plate skill is the innate one in slot 6')

p = newPlayer()
call('xi.zones.The_Colosseum.npcs.Idjham.onTrade', p, npc, newTrade({ { PLATE, plate({ poolId = 9, familyId = BEE, level = 3 }) }, { ICE } }))
check(p.items[1].data.level == 1 and p.items[1].data.feralSkills[6].skillId == 0, 'a low plate starts at level 1; no plate skill, no innate one')

p = newPlayer()
call('xi.zones.The_Colosseum.npcs.Abhrem.onTrade', p, npc, newTrade({ { PLATE, plate({ poolId = 9, familyId = GOBLIN, level = 30 }) }, { ICE } }))
check(not p.traded and #p.items == 0 and p.said[1][2]:find('cannot forge'), 'a prohibited family is refused')

p = newPlayer()
call('xi.zones.The_Colosseum.npcs.Abhrem.onTrade', p, npc, newTrade({ { PLATE, plate({ poolId = 9, familyId = BEE }) }, { FIRE } }))
check(not p.traded and #p.items == 0, 'a fire crystal is refused')

p = newPlayer()
call('xi.zones.The_Colosseum.npcs.Abhrem.onTrade', p, npc, newTrade({ { PLATE, plate({ poolId = 9, familyId = BEE }) }, { ICE }, { ICE } }))
check(not p.traded and #p.items == 0, 'extra items are refused')

p = newPlayer({ free = 0 })
call('xi.zones.The_Colosseum.npcs.Abhrem.onTrade', p, npc, newTrade({ { PLATE, plate({ poolId = 9, familyId = BEE }) }, { ICE } }))
check(not p.traded and p.said[1][2]:find('full'), 'full bags keep the plate')

-- Screener: reflector into an official one
p = newPlayer()
local data = { poolId = 321, nameFirst = 1, nameLast = 1, level = 4, discipline = 0, temperament = 12, aggressiveness = 3, feralSkills = {} }
call('xi.zones.The_Colosseum.npcs.Kadjayhal.onTrade', p, npc, newTrade({ { REFLECTOR, newItem(REFLECTOR, data) } }))
check(p.traded and p.items[1].id == OFFICIAL and p.items[1].data.poolId == 321 and p.items[1].data.temperament == 12, 'the screener makes it official and keeps its monster')

p.traded = false
call('xi.zones.The_Colosseum.npcs.Zhashdi.onTrade', p, npc, newTrade({ { REFLECTOR, newItem(REFLECTOR, data) } }))
check(not p.traded and #p.items == 1, 'only one official reflector at a time')

p = newPlayer()
call('xi.zones.The_Colosseum.npcs.Kadjayhal.onTrade', p, npc, newTrade({ { REFLECTOR, newItem(REFLECTOR, { poolId = 0 }) } }))
check(not p.traded and #p.items == 0, 'an empty reflector fails')

-- Forger: data, and !pitname
p = newPlayer()
local official = newItem(OFFICIAL, { poolId = 321, nameFirst = 1, nameLast = 1, level = 4, discipline = 40, temperament = 12, aggressiveness = 3,
    feralSkills = { { skillId = 0, level = 0 }, { skillId = 0, level = 0 }, { skillId = 0, level = 0 }, { skillId = 0, level = 0 }, { skillId = 0, level = 0 }, { skillId = 149, level = 4 }, { skillId = 0, level = 0 } } })
call('xi.zones.The_Colosseum.npcs.Bebo_Jhatabia.onTrade', p, npc, newTrade({ { OFFICIAL, official } }))
check(not p.traded, 'showing the reflector does not take it')
check(p.said[1][2]:find('^Bloody Beast, level 4'), 'name and level: ' .. tostring(p.said[1] and p.said[1][2]))
check(p.said[2][2]:find('Discipline: Low') and p.said[2][2]:find('Very Wild') and p.said[2][2]:find('Very Defensive'), 'discipline and temper: ' .. tostring(p.said[2] and p.said[2][2]))
check(p.said[3] and p.said[3][2] == 'Innate: Str Bonus, level 4.', 'innate skill line: ' .. tostring(p.said[3] and p.said[3][2]))
check(p.said[4] and p.said[4][2] == 'Feral points: 0 of 48 used, across 5 skill slots.', 'feral points line: ' .. tostring(p.said[4] and p.said[4][2]))

local pitname = assert(commands.pitname, '!pitname registered')
p = newPlayer()
table.insert(p.items, official)
pitname.onTrigger(p, 'Savage', 'TIGER')
check(official.data.nameFirst == xi.pankration.firstName.SAVAGE and official.data.nameLast == xi.pankration.secondName.TIGER, 'renamed to Savage Tiger')
check(p.lines[1]:find('Savage Tiger'), 'rename confirmed')

pitname.onTrigger(p, 'zauberNder', 'tiger')
check(official.data.nameFirst == xi.pankration.firstName.SAVAGE, 'a German name is not offered')
pitname.onTrigger(p, 'list')
check(p.lines[#p.lines - 1]:find('^First names: pit bloody') and p.lines[#p.lines]:find('prime$'), 'list shows the 32 English names each')

p = newPlayer({ distance = 20 })
table.insert(p.items, official)
pitname.onTrigger(p, 'pit', 'monster')
check(official.data.nameFirst == xi.pankration.firstName.SAVAGE and p.lines[1]:find('Stand by'), 'renaming needs a forger nearby')
p = newPlayer({ zoneId = WHITEGATE })
table.insert(p.items, official)
pitname.onTrigger(p, 'pit', 'monster')
check(official.data.nameFirst == xi.pankration.firstName.SAVAGE, 'renaming only in The Colosseum')
p = newPlayer()
pitname.onTrigger(p, 'pit', 'monster')
check(p.lines[1]:find('no official'), 'no official reflector, nothing to rename')

-- !pitevent probe
local pitevent = assert(commands.pitevent, '!pitevent registered')
p = newPlayer()
pitevent.onTrigger(p, '1234', '1,0,65537')
call('xi.zones.The_Colosseum.npcs.Kadjayhal.onTrigger', p, npc)
check(p.event and p.event[1] == 1234 and p.event[2][0] == 1 and p.event[2][2] == 65537, 'the next talk starts the probe event with its parameters')
call('xi.zones.The_Colosseum.npcs.Kadjayhal.onEventUpdate', p, 1234, 3, npc)
call('xi.zones.The_Colosseum.npcs.Kadjayhal.onEventFinish', p, 1234, 7, npc)
check(p.lines[#p.lines - 1]:find('update: option 3') and p.lines[#p.lines]:find('finish: option 7'), 'menu answers are printed')
p.event = nil
call('xi.zones.The_Colosseum.npcs.Kadjayhal.onTrigger', p, npc)
check(p.event == nil and p.said[1][2]:find('inspect'), 'after the probe the NPC talks as usual')
pitevent.onTrigger(p, 'x')
check(p.lines[#p.lines]:find('^Usage'), 'bad event id shows usage')
pitevent.onTrigger(p, '5', '1,2,3,4,5,6,7,8,9')
check(p.lines[#p.lines]:find('up to 8'), 'more than 8 parameters refused')
pitevent.onTrigger(p, '5')
pitevent.onTrigger(p, 'off')
call('xi.zones.The_Colosseum.npcs.Abhrem.onTrigger', p, npc)
check(p.event == nil, '!pitevent off disarms the probe')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
