-- luajit modules/custom/tests/test_helm_skills.lua   (from the server folder)
-- HELM skills on top of the server's own gathering code and drop tables: the skills (custom/late/helm_skills.lua), the points in
-- areas that have none (helm_areas.lua) and the shop (helm_shop.lua). Off means nothing changes.
math.randomseed(20261223)
local pass, fail = 0, 0
local function check(ok, what)
    if ok then
        pass = pass + 1
    else
        fail = fail + 1
        print(string.format('FAIL: %s', what))
    end
end

local function near(got, want, by, what)
    check(math.abs(got - want) <= by, string.format('%s (want %.4f, got %.4f)', what, want, got))
end

-------------------------------------------------- a small world around the real files
local function enumOf(path)
    local out, inValues = {}, false
    for line in io.lines(path) do
        inValues = inValues or line:match('^values:') ~= nil
        local name, id = line:match('^  ([%w_]+):%s+(%d+)')
        if inValues and name then
            out[name:upper()] = tonumber(id)
        end
    end

    return out
end

local AREAS =
{
    'Cape_Teriggan', 'Crawlers_Nest', 'Dangruf_Wadi', 'Davoi', 'Eastern_Altepa_Desert', 'Gustav_Tunnel', 'Kuftal_Tunnel', 'Labyrinth_of_Onzozo',
    'Meriphataud_Mountains', 'Quicksand_Caves', 'Sea_Serpent_Grotto', 'The_Boyahda_Tree', 'The_Sanctuary_of_ZiTah', 'Western_Altepa_Desert', 'Lower_Jeuno',
}

local now = 100000
local announced = {}
xi =
{
    zone     = enumOf('data/enums/zone.yaml'),
    emote    = enumOf('data/enums/emote.yaml'),
    element  = enumOf('data/enums/element.yaml'),
    job      = enumOf('data/enums/job.yaml'),
    mod      = { HARVESTING_RESULT_NQ = 1, HARVESTING_RESULT_HQ = 2, LOGGING_RESULT_NQ = 3, LOGGING_RESULT_HQ = 4, MINING_RESULT_NQ = 5, MINING_RESULT_HQ = 6 },
    emoteMode = { MOTION = 1 }, effect = { INVISIBLE = 69 }, status = { NORMAL = 0, DISAPPEAR = 2, SHUTDOWN = 3 }, roeTrigger = { HELM_SUCCESS = 1 },
    questLog = { AHT_URHGAN = 6 }, quest = { id = { ahtUrhgan = { VANISHING_ACT = 1 } } }, questStatus = { QUEST_ACCEPTED = 1 }, keyItem = { RAINBOW_BERRY = 1 },
    msg      = { channel = { SYSTEM_3 = 29, NS_SAY = 13 }, area = { SYSTEM = 1 } },
    objType  = { NPC = 2 },
    settings = { main = { ENABLE_AMK = 0, ENABLE_HELM_WAIT = false, HELM_SKILLS = 1, HELM_SKILL_RATE = 1, HELM_CLUSTER_RATE = 1, RESTRICT_CONTENT = 1 } },
    server   = { onServerStart = function() end },
    player   = { onGameIn = function() return 'as before' end },
    wotg     = { helpers = { helmTrade = function() return false end } },
    zones    = {},
}
for _, name in ipairs(AREAS) do
    xi.zones[name] = { Zone = { onInitialize = function() end } }
end

utils = {}
function utils.contains(value, list) for _, v in pairs(list) do if v == value then return true end end return false end
function utils.clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
function utils.randomEntry(t) return t[math.randomInt(1, #t)] end
math.randomInt   = function(a, b) return math.random(a, b) end
math.randomFloat = function(a, b) return a + math.random() * (b - a) end
VanadielDayElement = function() return xi.element.WATER end
JstMidnight = function() return now + 86400 end
GetSystemTime = function() return now end
GetReadOnlyItem = function(id) return { getName = function() return string.format('item_%d', id) end } end
npcUtil = { giveKeyItem = function() end }
for _, name in ipairs({ 'scripts/globals/missions', 'scripts/globals/npc_util', 'scripts/globals/quests', 'scripts/globals/roe', 'scripts/missions/amk/helpers', 'scripts/missions/wotg/helpers' }) do
    package.loaded[name] = true
end

package.path = './?.lua;' .. package.path
dofile('scripts/enum/item.lua')
dofile('scripts/enum/helm_type.lua')
dofile('scripts/globals/hobbies/helm/data.lua')
package.loaded['scripts/globals/hobbies/helm/data'] = true
dofile('scripts/globals/hobbies/helm/logic.lua')
local plainTrade = xi.helm.onTrade
local MINING, LOGGING, HARVESTING, EXCAVATION = xi.helmType.MINING, xi.helmType.LOGGING, xi.helmType.HARVESTING, xi.helmType.EXCAVATION

-- points and other npcs, with six of each kind where the game has them
local npcs, nextId = {}, 0
local function npcAt(zoneId, x, y, z)
    nextId = nextId + 1
    local n = { id = nextId, zoneId = zoneId, x = x or 0, y = y or 0, z = z or 0, locals = {}, status = 0, hidden = nil, moves = 0 }
    function n:getID() return self.id end
    function n:getZoneID() return self.zoneId end
    function n:getStatus() return self.status end
    function n:getLocalVar(k) return self.locals[k] or 0 end
    function n:setLocalVar(k, v) self.locals[k] = v end
    function n:hideNPC(seconds) self.status, self.hidden = xi.status.DISAPPEAR, seconds end
    function n:queue(_, action) action(self) end
    function n:setPos(px, py, pz) self.x, self.y, self.z, self.moves = px, py, pz, self.moves + 1 end
    function n:checkDistance(p) return math.sqrt((p.x - self.x) ^ 2 + (p.y - self.y) ^ 2 + (p.z - self.z) ^ 2) end
    function n:getWorldAngle(px, _, pz) return math.floor(math.atan2(pz - self.z, px - self.x) * -128 / math.pi) % 256 end
    npcs[n.id] = n
    return n
end

GetNPCByID = function(id) return npcs[id] end

zones = setmetatable({}, { __index = function(t, zoneId)
    t[zoneId] = { text = { ITEM_OBTAINED = 6000 }, npc = {} }
    return t[zoneId]
end })
for _, info in pairs(xi.helm.dataTable) do
    for zoneId, area in pairs(info.zone) do
        local ids = {}
        for index = 1, 6 do
            local n = npcAt(zoneId, unpack(area.points[math.min(index, #area.points)]))
            n.locals['[HELM]PositionIndex'] = math.min(index, #area.points)
            ids[index] = n.id
        end

        zones[zoneId].npc[info.id] = ids
    end
end

local zoneObjects = {}
GetZone = function(zoneId)
    if not zoneObjects[zoneId] then
        local z = { id = zoneId, players = {}, made = {} }
        function z:getID() return self.id end
        function z:getPlayers() return self.players end
        function z:insertDynamicEntity(t)
            local n = npcAt(self.id, t.x, t.y, t.z)
            n.made = t
            table.insert(self.made, n)
            return n
        end

        zoneObjects[zoneId] = z
    end

    return zoneObjects[zoneId]
end

GetFurthestValidPosition = function(n, distance, theta) return { x = n.x + distance * math.cos(theta) * (theta == 0 and 1 or 0.5), y = n.y, z = n.z + distance * math.sin(theta) * 0.5 } end

-- the server's own module loader, applied as it does: file by file, each override wrapping the one before
require('modules/module_utils')
local function loadModule(path)
    xi.module.registry = {}
    dofile(path)
    for _, module in ipairs(xi.module.registry) do
        for _, override in ipairs(module.overrides) do
            if override.enabled then
                local base, name = _G, nil
                for part in override.name:gmatch('[^.]+') do
                    base, name = name and base[name] or base, part
                end

                applyOverride(base, name, override.func, override.name, path)
            end
        end
    end
end

local function commandNamed(name)
    for _, entry in ipairs(xi.module.commandRegistry) do
        if entry.name == name then
            return entry.command
        end
    end
end

-- the marks file is read from and written to memory, not the real one
local marksFile = { text = nil }
local realOpen  = io.open
io.open = function(path, mode)
    if path ~= 'modules/custom/lua/helm_spots_marks.lua' then
        return realOpen(path, mode)
    elseif mode ~= 'w' or marksFile.isLocked then
        return nil
    end

    return { write = function(_, text) marksFile.text = text end, close = function() end }
end
package.loaded['modules/custom/lua/helm_spots_marks'] = {}

loadModule('modules/era/lua/globals/helm/helm_adjustments.lua')
xi.server.onServerStart()
-- in the order the server reads custom/late
loadModule('modules/custom/late/helm_areas.lua')
loadModule('modules/custom/late/helm_shop.lua')
loadModule('modules/custom/late/helm_skills.lua')
local data    = require('modules/custom/lua/helm_skills_data')
local spots   = require('modules/custom/lua/helm_spots_data')
local command = commandNamed('helm')
local walk    = commandNamed('helmspots')
local SKILL   = { [MINING] = 'HelmSkill[Mining]', [LOGGING] = 'HelmSkill[Logging]', [HARVESTING] = 'HelmSkill[Harvesting]', [EXCAVATION] = 'HelmSkill[Excavation]' }

local function person(zone, skills)
    local p = { zone = zone, vars = {}, locals = {}, said = {}, bag = {}, mods = {}, jobs = {}, events = 0, broke = 0, free = 30, gm = 0, id = 1, x = 0, y = 0, z = 0, gender = 1, got = {}, bought = {} }
    for helmType, value in pairs(skills or {}) do
        p.vars[SKILL[helmType]] = value
    end

    function p:getID() return self.id end
    function p:getName() return 'Tester' end
    function p:getZoneID() return self.zone end
    function p:getZone() return GetZone(self.zone) end
    function p:getPreviousZone() return self.previous end
    function p:getMainLvl() return 75 end
    function p:getJobLevel(job) return self.jobs[job] or 0 end
    function p:getMod(mod) return self.mods[mod] or 0 end
    function p:getGender() return self.gender end
    function p:getCharVar(k) return self.vars[k] or 0 end
    function p:setCharVar(k, v) self.vars[k] = v end
    function p:incrementCharVar(k, v) self.vars[k] = (self.vars[k] or 0) + v end
    function p:getLocalVar(k) return self.locals[k] or 0 end
    function p:setLocalVar(k, v) self.locals[k] = v end
    function p:clearVarsWithPrefix(prefix) for k in pairs(self.vars) do if k:sub(1, #prefix) == prefix then self.vars[k] = nil end end end
    function p:getStatus() return 0 end
    function p:getFreeSlotsCount() return self.free end
    function p:getQuestStatus() return 0 end
    function p:hasItem(id) return (self.bag[id] or 0) > 0 end
    function p:addItem(what)
        local id, n = what, 1
        if type(what) == 'table' then
            id, n = what.id, what.quantity
            self.extra = (self.extra or 0) + 1
        end

        self.bag[id] = (self.bag[id] or 0) + n
        return true
    end

    function p:tradeComplete() self.broke = self.broke + 1 end
    function p:startEvent(_, item, broke, full) self.events, self.event = self.events + 1, { item, broke, full } end
    function p:printToPlayer(text, _, name) table.insert(self.said, name and (name .. ' : ' .. text) or text) end
    function p:printToArea(text) table.insert(announced, text) end
    function p:messageSpecial(text, item) if text == 6000 then table.insert(self.got, item) end end
    function p:getGMLevel() return self.gm end
    function p:timer(_, action) action(self) end
    function p:customMenu(menu) self.menu = menu end
    function p:getXPos() return self.x end
    function p:getYPos() return self.y end
    function p:getZPos() return self.z end
    function p:setPos(x, y, z, rotation, zoneId) self.x, self.y, self.z, self.rotation, self.zone = x, y, z, rotation, zoneId or self.zone end
    function p:checkDistance(n) return math.sqrt((n.x - self.x) ^ 2 + (n.y - self.y) ^ 2 + (n.z - self.z) ^ 2) end
    function p:delStatusEffect() end
    function p:sendEmote() end
    function p:triggerRoeEvent() end
    return p
end

local function trade(item) return { hasItemQty = function(_, id) return id == item end, getItemCount = function() return 1 end } end

-- swings at a point that never runs out: a fresh one each time
local function swing(p, helmType, times, csid)
    for _ = 1, times or 1 do
        local ids   = xi.helmSkills.placed[helmType] and xi.helmSkills.placed[helmType][p.zone] or zones[p.zone].npc[xi.helm.dataTable[helmType].id]
        local point = npcs[ids[1]]
        for _, id in ipairs(ids) do npcs[id].status = 0 end
        now = now + 61
        xi.helm.onTrade(p, point, trade(xi.helm.dataTable[helmType].tool), helmType, csid ~= false and 1 or nil)
    end
end

local function count(bag)
    local sum = 0
    for _, n in pairs(bag) do sum = sum + n end
    return sum
end

local function said(p, text) return table.concat(p.said, '\n'):find(text, 1, true) ~= nil end
local function keep(p, helmType, value) p.vars[SKILL[helmType]] = value end

-- what the database says about items
local items = {}
for line in io.lines('sql/item_basic.sql') do
    local id, rest = line:match("^INSERT INTO `item_basic` VALUES %((%d+),%d+,'(.*)")
    if id then items[tonumber(id)] = rest end
end

-------------------------------------------------- the new areas open with the server
for _, name in ipairs(AREAS) do
    xi.zones[name].Zone.onInitialize(GetZone(xi.zone[name:upper()]))
end

-------------------------------------------------- the tables
local COUNT = { [MINING] = 13, [HARVESTING] = 10, [LOGGING] = 14, [EXCAVATION] = 9 }
local newAreas = 0
for helmType, areas in pairs(data.zones) do
    local name, areaCount, reach = data.skills[helmType].name, 0, 0
    for zoneId, rule in pairs(areas) do
        areaCount = areaCount + 1
        local info = xi.helm.dataTable[helmType].zone[zoneId]
        check(info ~= nil and #info.points > 0 and #info.drops > 0 and info.breakRate > 0, string.format('%s: %s has points, drops and a breaking chance', name, rule.name))
        check(rule.need % 20 == 0 and rule.need <= 80, string.format('%s: %s has one of the five needs', name, rule.name))
        if rule.drops then
            local sum = 0
            for _, drop in ipairs(rule.drops) do sum = sum + drop[1] end
            newAreas = newAreas + 1
            check(sum == 10000, string.format('%s: the drops of %s weigh 10000 (got %d)', name, rule.name, sum))
            check(#spots[helmType][zoneId] == 15, string.format('%s: %s has 15 places', name, rule.name))
        else
            check(spots[helmType][zoneId] == nil, string.format('%s: %s keeps the game\'s own points', name, rule.name))
        end

        local own = {}
        for _, drop in ipairs(info.drops) do
            check(type(drop[2]) == 'number' and drop[1] > 0 and not own[drop[2]], string.format('%s: a drop of %s is a real item, listed once', name, rule.name))
            own[drop[2]] = true
        end

        local last = rule.need
        for _, unlock in ipairs(rule.unlocks) do
            check(type(unlock[3]) == 'number' and unlock[2] > 0, string.format('%s: an unlock of %s is a real item', name, rule.name))
            check(not own[unlock[3]], string.format('%s: %s does not already give item %s', name, rule.name, tostring(unlock[3])))
            check(unlock[1] > last and unlock[1] <= 100, string.format('%s: the unlocks of %s go up from its need', name, rule.name))
            own[unlock[3]], last = true, unlock[1]
        end

        for itemId in pairs(own) do
            check(items[itemId] ~= nil and not items[itemId]:find('FLAG_EX', 1, true) and not items[itemId]:find('FLAG_RARE', 1, true), string.format('%s: item %d of %s is in the database, and not Rare or Ex', name, itemId, rule.name))
        end
    end

    for _ = 1, 10 do
        for _, rule in pairs(areas) do
            if rule.need <= reach then reach = math.max(reach, math.min(100, rule.need + 30)) end
        end
    end

    check(areaCount == COUNT[helmType], string.format('%s has %d areas (got %d)', name, COUNT[helmType], areaCount))
    check(reach == 100, string.format('%s can be climbed to 100 (got %d)', name, reach))
end
check(newAreas == 16, string.format('16 new kinds of points in 14 areas (got %d)', newAreas))

-------------------------------------------------- off: the original, untouched
do
    xi.settings.main.HELM_SKILLS = 0
    local p = person(xi.zone.IFRITS_CAULDRON)
    swing(p, MINING, 50)
    check(p.events == 50 and #p.said == 0 and p.vars[SKILL[MINING]] == nil, 'off: Ifrit\'s Cauldron is open to all and no skill is kept')
    command.onTrigger(p)
    check(#p.said == 1 and p.said[1]:find('off') ~= nil, 'off: !helm says so')
    p.jobs[1] = 75
    check(xi.player.onGameIn(p, false, false) == 'as before' and p.vars['HelmSkill[Start]'] == nil, 'off: no head start')
    local made = #GetZone(xi.zone.DAVOI).made + #GetZone(xi.zone.LOWER_JEUNO).made
    xi.zones.Davoi.Zone.onInitialize(GetZone(xi.zone.DAVOI))
    xi.zones.Lower_Jeuno.Zone.onInitialize(GetZone(xi.zone.LOWER_JEUNO))
    check(#GetZone(xi.zone.DAVOI).made + #GetZone(xi.zone.LOWER_JEUNO).made == made, 'off: no new points and no shop')
    xi.settings.main.HELM_SKILLS = 1
end

-------------------------------------------------- the gate
do
    local p = person(xi.zone.GUSGEN_MINES, { [MINING] = 199 })
    swing(p, MINING, 20)
    check(p.events == 0 and p.broke == 0 and next(p.bag) == nil, '19.9 in a 20 area: nothing happens and the pickaxe is kept')
    check(p.said[1] == 'You need Mining 20 to gather in Gusgen Mines. Yours is 19.9.', 'and it says why')
    keep(p, MINING, 200)
    swing(p, MINING)
    check(p.events == 1, '20.0 gets in')
    p.zone = xi.zone.YUHTUNGA_JUNGLE
    p.said = {}
    swing(p, LOGGING)
    check(p.events == 1 and said(p, 'Logging 40'), 'the four skills are apart: Mining does not open Logging')
end

-------------------------------------------------- the area's table is put back, also after an error
do
    local info  = xi.helm.dataTable[MINING]
    local area  = info.zone[xi.zone.MOUNT_ZHAYOLM]
    local drops = #area.drops
    local caps  = 0
    local p     = person(xi.zone.MOUNT_ZHAYOLM, { [MINING] = 1000 })
    swing(p, MINING, 200)
    for _ in pairs(area.dailyCap) do caps = caps + 1 end
    check(info.zone[xi.zone.MOUNT_ZHAYOLM] == area and #area.drops == drops and caps == 2 and info.relocateRate == 50, 'the table is the same after 200 swings')
    p.startEvent = function() error('boom') end
    local ok = pcall(swing, p, MINING)
    check(not ok and info.zone[xi.zone.MOUNT_ZHAYOLM] == area and info.relocateRate == 50, 'and after an error in the original')
end

-------------------------------------------------- how often a swing finds something
do
    local function finds(zoneId, helmType, value)
        local p, n = person(zoneId), 0
        for _ = 1, 20000 do
            keep(p, helmType, value)
            swing(p, helmType)
            n = n + (p.event[1] > 0 and 1 or 0)
        end

        return n / 20000
    end

    near(finds(xi.zone.ZERUHN_MINES, MINING, 0), 0.50, 0.015, 'half the swings find something at the need')
    near(finds(xi.zone.GUSGEN_MINES, MINING, 350), 0.65, 0.015, '65% half way')
    near(finds(xi.zone.GUSGEN_MINES, MINING, 500), 0.80, 0.015, '80% where the area stops teaching')
    near(finds(xi.zone.ZERUHN_MINES, MINING, 1000), 0.80, 0.015, 'and no more above that')
    near(finds(xi.zone.IFRITS_CAULDRON, MINING, 1000), 0.80, 0.015, 'the last areas reach 80% at 100')
end

-------------------------------------------------- unlocks: never early, at their weight after
do
    local early, late = person(xi.zone.ZERUHN_MINES), person(xi.zone.ZERUHN_MINES)
    for _ = 1, 40000 do
        keep(early, MINING, 99)
        keep(late, MINING, 300)
        swing(early, MINING)
        swing(late, MINING)
    end

    local total = count(late.bag) - (late.extra or 0)
    local flint, mythril = xi.item.FLINT_STONE, xi.item.CHUNK_OF_MYTHRIL_ORE
    check(early.bag[flint] == nil and early.bag[mythril] == nil, 'no unlock at 9.9')
    near((late.bag[flint] or 0) / total, 800 / 11250, 0.01, 'flint stone at its weight at 30')
    near((late.bag[mythril] or 0) / total, 150 / 11250, 0.005, 'mythril ore at its weight at 30')
    check(late.bag[xi.item.RED_ROCK] == nil and (late.bag[xi.item.BLUE_ROCK] or 0) > 0, 'the rock is the day\'s rock')
end

-------------------------------------------------- rare items keep a limit where they join (HANDOFF of 23 Dec)
do
    -- finds in one visit on one day, at 100 so that every unlock is in
    local function oneVisit(zoneId, helmType, swings)
        local p = person(zoneId)
        for _ = 1, swings do
            keep(p, helmType, 1000)
            local point = npcs[(xi.helmSkills.placed[helmType] and xi.helmSkills.placed[helmType][zoneId] or zones[zoneId].npc[xi.helm.dataTable[helmType].id])[1]]
            point.status = 0
            point.locals['[HELM]PositionIndex'] = (point.locals['[HELM]PositionIndex'] % 1000) + 1 -- always a fresh point, on the same day
            xi.helm.onTrade(p, point, trade(xi.helm.dataTable[helmType].tool), helmType, 1)
        end

        return p
    end

    local ore =
    {
        { xi.zone.NEWTON_MOVALPOLOS,   'Newton Movalpolos',   xi.item.CHUNK_OF_ADAMAN_ORE,     10 },
        { xi.zone.HALVUNG,             'Halvung',             xi.item.CHUNK_OF_ADAMAN_ORE,     10 },
        { xi.zone.HALVUNG,             'Halvung',             xi.item.CHUNK_OF_KHROMA_ORE,      2 },
        { xi.zone.HALVUNG,             'Halvung',             xi.item.CHUNK_OF_LUMINIUM_ORE,    5 },
        { xi.zone.IFRITS_CAULDRON,     'Ifrit\'s Cauldron',   xi.item.CHUNK_OF_KHROMA_ORE,      2 },
        { xi.zone.IFRITS_CAULDRON,     'Ifrit\'s Cauldron',   xi.item.CHUNK_OF_ADAMAN_ORE,     20 },
        { xi.zone.MOUNT_ZHAYOLM,       'Mount Zhayolm',       xi.item.CHUNK_OF_ORICHALCUM_ORE,  5 },
        { xi.zone.MOUNT_ZHAYOLM,       'Mount Zhayolm',       xi.item.CHUNK_OF_LUMINIUM_ORE,    2 },
        { xi.zone.MOUNT_ZHAYOLM,       'Mount Zhayolm',       xi.item.CHUNK_OF_ADAMAN_ORE,     10 },
        { xi.zone.MOUNT_ZHAYOLM,       'Mount Zhayolm',       xi.item.CHUNK_OF_KHROMA_ORE,      2 },
        { xi.zone.KUFTAL_TUNNEL,       'Kuftal Tunnel',       xi.item.CHUNK_OF_ADAMAN_ORE,     10 },
        { xi.zone.KUFTAL_TUNNEL,       'Kuftal Tunnel',       xi.item.CHUNK_OF_ORICHALCUM_ORE,  5 },
        { xi.zone.LABYRINTH_OF_ONZOZO, 'Labyrinth of Onzozo', xi.item.CHUNK_OF_ORICHALCUM_ORE,  5 },
        { xi.zone.LABYRINTH_OF_ONZOZO, 'Labyrinth of Onzozo', xi.item.CHUNK_OF_LUMINIUM_ORE,    2 },
    }
    local seen = {}
    for _, row in ipairs(ore) do
        seen[row[1]] = seen[row[1]] or oneVisit(row[1], MINING, 60000)
        local got = seen[row[1]].bag[row[3]] or 0
        check(got > 0 and got <= row[4], string.format('%s: item %d stops at %d (got %d)', row[2], row[3], row[4], got))
    end

    check((seen[xi.zone.HALVUNG].bag[xi.item.CHUNK_OF_DARKSTEEL_ORE] or 0) > 100, 'Halvung: darksteel does not eat into its own pool of 5')

    local pal = oneVisit(xi.zone.PALBOROUGH_MINES, MINING, 40000).bag
    check((pal[xi.item.CHUNK_OF_DARKSTEEL_ORE] or 0) + (pal[xi.item.CHUNK_OF_GOLD_ORE] or 0) == 20, 'Palborough Mines: darksteel and gold run out after 20 a visit')
    local ron = oneVisit(xi.zone.EAST_RONFAURE, LOGGING, 40000).bag
    check((ron[xi.item.ELM_LOG] or 0) + (ron[xi.item.OAK_LOG] or 0) == 20, 'East Ronfaure: elm and oak run out after 20 a visit')
    local ghe = oneVisit(xi.zone.GHELSBA_OUTPOST, LOGGING, 40000).bag
    check((ghe[xi.item.ELM_LOG] or 0) + (ghe[xi.item.OAK_LOG] or 0) == 20, 'Ghelsba Outpost: oak joins its pool')
    check((oneVisit(xi.zone.JUGNER_FOREST, LOGGING, 40000).bag[xi.item.ELM_LOG] or 0) == 20, 'Jugner Forest: so does elm there')

    -- a new day and a new visit
    local p = seen[xi.zone.IFRITS_CAULDRON]
    local khroma, darksteel = p.bag[xi.item.CHUNK_OF_KHROMA_ORE], p.bag[xi.item.CHUNK_OF_DARKSTEEL_ORE]
    now = now + 86401
    for _ = 1, 40000 do keep(p, MINING, 1000) swing(p, MINING) end
    check(p.bag[xi.item.CHUNK_OF_KHROMA_ORE] > khroma, 'the next days bring khroma again, without leaving the area')
    check(p.bag[xi.item.CHUNK_OF_DARKSTEEL_ORE] == darksteel, 'what runs out over a visit stays out')
    xi.helm.onZoneOut(p)
    for _ = 1, 4000 do keep(p, MINING, 1000) swing(p, MINING) end
    check(p.bag[xi.item.CHUNK_OF_DARKSTEEL_ORE] > darksteel, 'until the next visit')

    -- the new areas forget a visit too
    local q = oneVisit(xi.zone.GUSTAV_TUNNEL, MINING, 40000)
    check(q.bag[xi.item.CHUNK_OF_GOLD_ORE] == 20, 'Gustav Tunnel: gold runs out after 20 a visit')
    check(q.bag[xi.item.CHUNK_OF_DARKSTEEL_ORE] > 500, 'and its own darksteel does not')
    q.zone, q.previous = xi.zone.CAPE_TERIGGAN, xi.zone.GUSTAV_TUNNEL
    check(xi.player.onGameIn(q, false, true) == 'as before' and q.vars[string.format('[HELM][Depletion][%d]', xi.zone.GUSTAV_TUNNEL)] == nil, 'and it is back on the next visit')
end

-------------------------------------------------- tools break on empty swings only, and gear helps
do
    local function try(helmType, zoneId, field, worker, times)
        local p = person(zoneId)
        local nq, hq = p.mods, p.mods
        local names = { [MINING] = { 5, 6 }, [EXCAVATION] = { 5, 6 }, [LOGGING] = { 3, 4 }, [HARVESTING] = { 1, 2 } }
        nq[names[helmType][1]], hq[names[helmType][2]] = field, worker
        local empty, brokeOnFind, finds = 0, 0, 0
        xi.settings.main.HELM_CLUSTER_RATE = 0
        for _ = 1, times do
            keep(p, helmType, data.zones[helmType][zoneId].need * 10)
            local broke = p.broke
            swing(p, helmType)
            if p.event[1] == 0 then
                empty = empty + 1
            else
                finds = finds + 1
                brokeOnFind = brokeOnFind + p.broke - broke
            end
        end

        xi.settings.main.HELM_CLUSTER_RATE = 1
        return p.broke / empty, brokeOnFind, (p.extra or 0) / finds, p
    end

    local rate, onFind, second = try(MINING, xi.zone.ZERUHN_MINES, 0, 0, 20000)
    near(rate, 0.3832, 0.02, 'Zeruhn: an empty swing breaks the pickaxe as often as a swing did')
    check(onFind == 0, 'a find never breaks it')
    check(second == 0, 'no gear, no second item')
    rate, _, second = try(MINING, xi.zone.ZERUHN_MINES, 3, 0, 20000)
    near(rate, 0.2332, 0.02, 'three Field pieces take 15 off')
    near(second, 0.30, 0.02, 'and bring a second item 30% of the time')
    rate, _, second = try(EXCAVATION, xi.zone.TAHRONGI_CANYON, 1, 2, 20000)
    near(rate, 0.3669 - 0.25, 0.02, 'one Field and two Worker pieces take 25 off, for excavation too')
    near(second, 0.50, 0.02, 'and bring a second item half the time')
    local p
    rate, _, second, p = try(MINING, xi.zone.IFRITS_CAULDRON, 0, 3, 5000)
    check(rate == 0 and second == 1, 'three Worker pieces: never a broken tool, always a second item')
    check((p.bag[xi.item.CHUNK_OF_ADAMAN_ORE] or 0) <= 20, 'the second item is never one with a limit')
    rate = try(HARVESTING, xi.zone.GIDDEUS, 3, 0, 5000)
    check(rate == 0, 'the chance does not go below none')
end

-------------------------------------------------- skill-ups
do
    local function average(start, times)
        local sum, finds = 0, 0
        local p = person(xi.zone.ZERUHN_MINES)
        for _ = 1, times do
            keep(p, MINING, start)
            swing(p, MINING)
            if p.event[1] > 0 then
                finds = finds + 1
                sum = sum + p.vars[SKILL[MINING]] - start
            end
        end

        return sum / finds
    end

    near(average(50, 40000), 1.25, 0.05, 'half the finds teach 0.1 to 0.4')
    near(average(250, 40000), 0.625, 0.05, 'a quarter of them from 20 over the need')
    check(average(300, 2000) == 0, 'nothing at the ceiling')
    xi.settings.main.HELM_SKILL_RATE = 0.5
    near(average(50, 40000), 0.625, 0.05, 'HELM_SKILL_RATE 0.5 halves it')
    xi.settings.main.HELM_SKILL_RATE = 0
    check(average(50, 2000) == 0, 'HELM_SKILL_RATE 0 stops it')
    xi.settings.main.HELM_SKILL_RATE = 1

    local p = person(xi.zone.ZERUHN_MINES, { [MINING] = 0 })
    swing(p, MINING, 6000)
    check(p.vars[SKILL[MINING]] == 300, 'Zeruhn stops at 30.0')
    check(said(p, 'You can now find this in Zeruhn Mines: item 768.'), 'it tells of an unlock')
    check(said(p, 'Mining is now open to you in: Gusgen Mines, Newton Movalpolos, Oldton Movalpolos, Palborough Mines.'), 'and of the areas that open')
    check(said(p, 'Zeruhn Mines has nothing more to teach you about mining.'), 'and of the ceiling')
    xi.helm.onZoneOut(p)
    check(p.vars[SKILL[MINING]] == 300, 'the skill survives leaving the area')
end

-------------------------------------------------- nothing found, or a full bag
do
    local p = person(xi.zone.ZERUHN_MINES)
    p.free = 0
    swing(p, MINING, 3000)
    check(p.vars[SKILL[MINING]] == nil and p.vars['HelmSkill[Points]'] == nil and next(p.bag) == nil and #p.said == 0, 'a full bag: no item, skill, points or cluster')
end

-------------------------------------------------- clusters
do
    local function clusters(rate)
        local p, finds = person(xi.zone.TAHRONGI_CANYON), 0
        xi.settings.main.HELM_CLUSTER_RATE = rate
        for _ = 1, 40000 do
            keep(p, EXCAVATION, 300)
            swing(p, EXCAVATION)
            finds = finds + (p.event[1] > 0 and 1 or 0)
        end

        xi.settings.main.HELM_CLUSTER_RATE = 1
        return (p.bag[xi.item.LIGHT_CLUSTER] or 0) / finds, (p.bag[xi.item.DARK_CLUSTER] or 0) / finds, p.bag[xi.item.FIRE_CLUSTER]
    end

    local light, dark, fire = clusters(1)
    near(light, 0.025, 0.004, 'Excavation: light clusters, 2.5%')
    near(dark, 0.025, 0.004, 'and dark ones')
    check(fire == nil, 'and no others')
    light, dark = clusters(2)
    near(light + dark, 0.10, 0.008, 'HELM_CLUSTER_RATE 2 doubles them')
    light, dark = clusters(0)
    check(light == 0 and dark == 0, 'HELM_CLUSTER_RATE 0 stops them')
end

-------------------------------------------------- a point holds four finds for each player
do
    local realFloat = math.randomFloat
    math.randomFloat = function(a) return a end -- every swing finds, and brings a skill-up
    local zoneId = xi.zone.YUGHOTT_GROTTO
    local ids    = zones[zoneId].npc.MINING
    local p, q   = person(zoneId, { [MINING] = 300 }), person(zoneId, { [MINING] = 300 })
    q.id = 2
    for index, id in ipairs(ids) do npcs[id].status, npcs[id].hidden, npcs[id].locals['[HELM]PositionIndex'] = 0, nil, index end
    local function hit(who, id) xi.helm.onTrade(who, npcs[id], trade(xi.item.PICKAXE), MINING, 1) end

    GetZone(zoneId).players = { p }
    for _ = 1, 3 do hit(p, ids[1]) end
    check(npcs[ids[1]].status == 0, 'three finds: the point stays')
    hit(p, ids[1])
    check(npcs[ids[1]].hidden == 60 and npcs[ids[1]].status ~= 0, 'the fourth: it is gone for a minute')
    local isAlone = npcs[ids[1]].locals['[HELM]PositionIndex'] > 6
    check(isAlone and npcs[ids[1]].x == xi.helm.dataTable[MINING].zone[zoneId].points[npcs[ids[1]].locals['[HELM]PositionIndex']][1], 'and comes back where no other point stands')
    for index = 2, 5 do for _ = 1, 4 do hit(p, ids[index]) end end
    check(npcs[ids[5]].hidden == 60, 'the fifth of six as well')
    for _ = 1, 4 do hit(p, ids[6]) end
    check(npcs[ids[6]].hidden == 5, 'the last one open comes back at once')

    -- in company
    for index, id in ipairs(ids) do npcs[id].status, npcs[id].hidden, npcs[id].locals['[HELM]PositionIndex'], npcs[id].x, npcs[id].y, npcs[id].z = 0, nil, index, 0, 0, 0 end
    GetZone(zoneId).players = { p, q }
    p.said = {}
    now = now + 100
    for _ = 1, 4 do hit(p, ids[1]) end
    check(npcs[ids[1]].status == 0 and said(p, 'nothing more for you for a minute'), 'with another player near, the point stays')
    local events = p.events
    hit(p, ids[1])
    check(p.events == events and said(p, 'nothing more for you right now'), 'but not for the one who used it up')
    hit(q, ids[1])
    check(q.events == 1, 'the other one still has all four')
    now = now + 60
    hit(p, ids[1])
    check(p.events == events + 1, 'a minute later it is fresh again')
    q.x = 60
    for _ = 1, 3 do hit(p, ids[1]) end
    check(npcs[ids[1]].status ~= 0, 'a player 60 yalms away is no company')
    BotIsBot = function(id) return id == 2 end
    q.x = 0
    for _ = 1, 4 do hit(p, ids[2]) end
    check(npcs[ids[2]].status ~= 0, 'nor is a bot player')
    BotIsBot = nil
    GetZone(zoneId).players = {}
    math.randomFloat = realFloat
end

-------------------------------------------------- HELM points
do
    local function earned(zoneId, helmType)
        local p, least, most = person(zoneId), 1000, 0
        for _ = 1, 4000 do
            keep(p, helmType, 1000)
            local before = p.vars['HelmSkill[Points]'] or 0
            swing(p, helmType)
            if p.event[1] > 0 then
                local got = p.vars['HelmSkill[Points]'] - before
                least, most = math.min(least, got), math.max(most, got)
            end
        end

        return least, most, p
    end

    local least, most, p = earned(xi.zone.ZERUHN_MINES, MINING)
    check(least == 5 and most == 10, 'Zeruhn: 5 points a find, 10 for an unlocked item')

    -- rocks unlock in Zeruhn Mines, and the original hands out the day's color: a blue rock today
    local rocks, doubled = 0, 0
    for _ = 1, 4000 do
        keep(p, MINING, 1000)
        local before = p.vars['HelmSkill[Points]']
        swing(p, MINING)
        if p.event[1] == xi.item.BLUE_ROCK then
            rocks   = rocks + 1
            doubled = doubled + (p.vars['HelmSkill[Points]'] - before == 10 and 1 or 0)
        end
    end

    check(rocks > 50 and doubled == rocks and p.bag[xi.item.RED_ROCK] == nil, string.format('the day\'s rock earns the unlock\'s double (%d of %d)', doubled, rocks))
    local hints = 0
    for _, line in ipairs(p.said) do hints = hints + (line:find('Finds earn HELM points') and 1 or 0) end
    check(hints == 1, 'the first find tells about them, once')
    least, most = earned(xi.zone.CAPE_TERIGGAN, EXCAVATION)
    check(least == 25 and most == 50, 'Cape Teriggan: 25 and 50')
end

-------------------------------------------------- all four at 100
do
    local p = person(xi.zone.IFRITS_CAULDRON, { [MINING] = 999, [LOGGING] = 1000, [HARVESTING] = 1000, [EXCAVATION] = 1000 })
    announced = {}
    swing(p, MINING, 400)
    check(p.vars[SKILL[MINING]] == 1000 and #announced == 1 and announced[1] == 'Tester has reached 100 in Mining, Logging, Harvesting and Excavation!', 'the world hears it, once')
    check(said(p, 'Pickett in Lower Jeuno has something for you'), 'and the player where to go')
    local keeper = GetZone(xi.zone.LOWER_JEUNO).made[1]
    p.zone, p.free, p.said, p.got = xi.zone.LOWER_JEUNO, 0, {}, {}
    keeper.made.onTrigger(p, keeper)
    check(p.bag[11485] == nil and said(p, 'Make some room'), 'no room for the helm yet')
    p.free = 5
    keeper.made.onTrigger(p, keeper)
    check(p.bag[11485] == 1 and p.got[1] == 11485, 'the master\'s helm')
    keeper.made.onTrigger(p, keeper)
    check(p.bag[11485] == 1 and p.menu ~= nil, 'once, and then the shop')
    local three = person(xi.zone.IFRITS_CAULDRON, { [MINING] = 999, [LOGGING] = 1000, [HARVESTING] = 1000, [EXCAVATION] = 990 })
    announced = {}
    swing(three, MINING, 400)
    check(#announced == 0 and three.vars['HelmSkill[Master]'] == nil, 'three are not enough')
end

-------------------------------------------------- The Hub: a visitor's own rates
-- custom/late/hardcore.lua rateFor gives a character's own value for a rate: on The Hub, the one its launcher sent along as
-- [HR]<key>. Asked for the two gathering rates, it decides; with nothing sent, or anywhere else, the world's setting does.
do
    local asked = {}
    xi.hardcore =
    {
        rateFor = function(player, key)
            asked[key] = true
            return player.hubRates and player.hubRates[key]
        end,
    }

    local function gains(rates)
        local p, sum, finds = person(xi.zone.TAHRONGI_CANYON), 0, 0
        p.hubRates = rates
        for _ = 1, 30000 do
            keep(p, EXCAVATION, 50)
            swing(p, EXCAVATION)
            if p.event[1] > 0 then
                finds = finds + 1
                sum   = sum + p.vars[SKILL[EXCAVATION]] - 50
            end
        end

        return sum / finds, ((p.bag[xi.item.LIGHT_CLUSTER] or 0) + (p.bag[xi.item.DARK_CLUSTER] or 0)) / finds
    end

    local skill, cluster = gains({ ['main.HELM_SKILL_RATE'] = 4, ['main.HELM_CLUSTER_RATE'] = 2 })
    near(skill, 5, 0.25, 'a visitor from a 4x world learns four times as fast on The Hub')
    near(cluster, 0.10, 0.012, 'and one from a 2x world finds twice the clusters')
    check(asked['main.HELM_SKILL_RATE'] and asked['main.HELM_CLUSTER_RATE'], 'both rates are asked for by their setting\'s name')
    skill, cluster = gains({ ['main.HELM_SKILL_RATE'] = 0, ['main.HELM_CLUSTER_RATE'] = 0 })
    check(skill == 0 and cluster == 0, 'a rate of 0 from home counts too')
    skill, cluster = gains(nil)
    near(skill, 1.25, 0.08, 'a visitor that brought none plays at the world\'s rate')
    near(cluster, 0.05, 0.008, 'for clusters too')
    xi.settings.main.HELM_SKILL_RATE = 2
    skill = gains({ ['main.HELM_CLUSTER_RATE'] = 1 })
    near(skill, 2.5, 0.15, 'each rate by itself: the world\'s where only the other came along')
    xi.settings.main.HELM_SKILL_RATE = 1
    xi.hardcore = nil

    -- the keys travel: hardcore.lua lists them for The Hub, as the launcher's HUB_RATE_KEYS does (dev/coop-tests/test_hubrates.py)
    local file = io.open('modules/custom/late/hardcore.lua')
    local text = file:read('*a')
    file:close()
    local list = text:match('H%.HUB_KEYS =%s*(%b{})')
    check(list ~= nil and list:find("'main.HELM_SKILL_RATE'", 1, true) ~= nil and list:find("'main.HELM_CLUSTER_RATE'", 1, true) ~= nil, 'hardcore.lua lists both for The Hub')
end

-------------------------------------------------- who keeps the era's rules
do
    BotIsBot = function(id) return id == 7 end
    local bot = person(xi.zone.IFRITS_CAULDRON)
    bot.id = 7
    swing(bot, MINING, 300)
    check(bot.events == 300 and bot.vars[SKILL[MINING]] == nil and #bot.said == 0 and bot.extra == nil, 'a bot player gathers as before, without clusters')
    bot.jobs[1] = 75
    xi.player.onGameIn(bot, false, false)
    check(bot.vars['HelmSkill[Start]'] == nil, 'and gets no head start')
    BotIsBot = nil

    xi.comfortsLocked = function() return true end
    local era = person(xi.zone.IFRITS_CAULDRON)
    swing(era, MINING, 300)
    check(era.events == 300 and era.vars[SKILL[MINING]] == nil and #era.said == 0, 'so does a Hardcore, Randomized or Era character')
    command.onTrigger(era)
    check(said(era, 'era\'s rules'), '!helm tells them')
    era.zone, era.said = xi.zone.GUSTAV_TUNNEL, {}
    local point = GetZone(xi.zone.GUSTAV_TUNNEL).made[1]
    point.made.onTrade(era, point, trade(xi.item.PICKAXE))
    check(era.events == 300 and next(era.vars, nil) ~= SKILL[MINING] and said(era, 'nothing here for you'), 'and the new areas have nothing for them')
    era.zone, era.said = xi.zone.LOWER_JEUNO, {}
    GetZone(xi.zone.LOWER_JEUNO).made[1].made.onTrigger(era)
    check(era.menu == nil and said(era, 'the old way'), 'nor the shop')
    xi.comfortsLocked = nil

    local past = person(xi.zone.NORTH_GUSTABERG_S)
    swing(past, MINING, 300)
    check(past.events == 300 and past.vars[SKILL[MINING]] == nil, 'and so do the [S] areas')
    local pepper = person(xi.zone.PASHHOW_MARSHLANDS)
    swing(pepper, HARVESTING, 300)
    check(pepper.events == 300 and (pepper.bag[xi.item.BLAZING_PEPPERS] or 0) > 0, 'and the quest peppers in Pashhow')
end

-------------------------------------------------- the head start
do
    local function login(level, skills, zoning)
        local p = person(xi.zone.LOWER_JEUNO, skills)
        p.jobs[xi.job.WAR], p.jobs[xi.job.WHM] = 1, level
        check(xi.player.onGameIn(p, false, zoning or false) == 'as before', 'the login goes on as before')
        return p
    end

    local p = login(75)
    check(p.vars[SKILL[MINING]] == 600 and p.vars[SKILL[EXCAVATION]] == 600 and said(p, 'at 60'), 'level 75 starts at 60')
    keep(p, MINING, 100)
    p.said = {}
    xi.player.onGameIn(p, false, false)
    check(p.vars[SKILL[MINING]] == 100 and #p.said == 0, 'once')
    check(login(50).vars[SKILL[LOGGING]] == 400 and login(25).vars[SKILL[LOGGING]] == 200, 'level 50 starts at 40, and 25 at 20')
    check(login(75, { [MINING] = 850 }).vars[SKILL[MINING]] == 850, 'a higher skill stays')
    local new = login(1)
    check((new.vars[SKILL[MINING]] or 0) == 0 and new.vars['HelmSkill[Start]'] == 1 and #new.said == 0, 'a new character starts at 0, without a word')
    check(login(75, nil, true).vars['HelmSkill[Start]'] == nil, 'changing areas is not a login')
end

-------------------------------------------------- the new areas
do
    for helmType, areas in pairs(spots) do
        for zoneId in pairs(areas) do
            local ids, used = xi.helmSkills.placed[helmType][zoneId], {}
            check(#ids == 5, string.format('%s: five points stand in %s', data.skills[helmType].name, data.zones[helmType][zoneId].name))
            for _, id in ipairs(ids) do
                local n = npcs[id]
                check(#n.made.packetName <= 15, 'a name the client can show')
                check(not used[n.locals['[HELM]PositionIndex']], 'no two at one place')
                used[n.locals['[HELM]PositionIndex']] = true
            end
        end
    end

    local zoneId = xi.zone.GUSTAV_TUNNEL
    local p      = person(zoneId, { [MINING] = 400 })
    local point  = GetZone(zoneId).made[1]
    GetZone(zoneId).players = { p }
    point.made.onTrigger(p, point)
    check(p.said[1] == 'Mining is possible here if you have a pickaxe.' and p.said[2] == 'Gustav Tunnel asks for Mining 40. Yours is 40.0.', 'examining a point says what it needs')
    p.said = {}
    point.made.onTrade(p, point, trade(xi.item.SICKLE))
    check(p.events == 0 and next(p.bag) == nil and p.said[1] == 'Mining is possible here if you have a pickaxe.', 'so does the wrong tool')

    local nothing, broken, found = 0, 0, 0
    for _ = 1, 3000 do
        keep(p, MINING, 400)
        p.said, p.got = {}, {}
        now = now + 61
        point.status = 0
        point.made.onTrade(p, point, trade(xi.item.PICKAXE))
        if #p.got > 0 then
            found = found + 1
        elseif said(p, 'You find nothing, and your item 605 breaks.') then
            broken = broken + 1
        elseif said(p, 'You find nothing.') then
            nothing = nothing + 1
        end
    end

    check(p.events == 0, 'no scene there')
    check(found + broken + nothing == 3000 and broken == p.broke and found > 1400 and broken > 600, string.format('the chat tells every result (%d finds, %d empty, %d broken)', found, nothing, broken))
    check(count(p.bag) == found + (p.extra or 0), 'and each find is in the bag')

    p.said, p.got = {}, {}
    now = now + 61
    point.status = 0
    point.made.onTrade(p, point, trade(xi.item.PICKAXE))
    now = now + 3
    p.said = {}
    point.made.onTrade(p, point, trade(xi.item.PICKAXE))
    check(p.said[1] == 'Finish this swing first.', 'a swing takes four seconds')

    -- turned away for the skill: no swing was made, so the next one need not wait
    now = now + 61
    keep(p, MINING, 399)
    p.said = {}
    point.status = 0
    point.made.onTrade(p, point, trade(xi.item.PICKAXE))
    check(p.said[1] == 'You need Mining 40 to gather in Gustav Tunnel. Yours is 39.9.', 'too low a skill is told')
    keep(p, MINING, 400)
    p.said, p.got = {}, {}
    point.made.onTrade(p, point, trade(xi.item.PICKAXE))
    check(p.said[1] ~= 'Finish this swing first.' and (#p.got > 0 or said(p, 'You find nothing')), 'and leaves no wait behind')
    GetZone(zoneId).players = {}
end

-------------------------------------------------- !helmspots
do
    local gm = person(xi.zone.LOWER_JEUNO)
    check(walk.cmdprops.permission == 1, 'for GMs')
    walk.onTrigger(gm)
    check(said(gm, '0 of 240 places checked'), 'it knows all 240')
    walk.onTrigger(gm, 'ok')
    check(marksFile.text == nil, 'nothing to mark yet')
    gm.said = {}
    walk.onTrigger(gm, 'next')
    local place = spots[LOGGING][xi.zone.CRAWLERS_NEST][1]
    check(gm.zone == xi.zone.CRAWLERS_NEST and said(gm, 'Crawlers\' Nest, logging 1.') and said(gm, 'To look at: '), 'the least sure area comes first')
    near(math.sqrt((gm.x - place[1]) ^ 2 + (gm.z - place[3]) ^ 2), 3, 0.01, 'it lands three steps away, on the side with room')
    local marker = GetZone(xi.zone.CRAWLERS_NEST).made[#GetZone(xi.zone.CRAWLERS_NEST).made]
    check(marker.made.packetName == 'Spot to check' and marker.x == place[1] and gm.rotation == 128, 'and a point stands there, in front of the GM')
    walk.onTrigger(gm, 'ok')
    check(marksFile.text:find("{ type = 3, zone = 197, spot = 1, found = 'ok' },", 1, true) ~= nil and said(gm, 'logging 2'), 'ok is saved, and on to the next')
    check(marker.x == spots[LOGGING][xi.zone.CRAWLERS_NEST][2][1] and #GetZone(xi.zone.CRAWLERS_NEST).made == 11, 'with the same marker')
    gm.x, gm.y, gm.z = 1.5, 2.5, -3.5
    walk.onTrigger(gm, 'here')
    check(marksFile.text:find("spot = 2, found = 'here', x = 1.500, y = 2.500, z = -3.500 },", 1, true) ~= nil, 'here saves where the GM stands')
    walk.onTrigger(gm, 'drop')
    check(marksFile.text:find("spot = 3, found = 'drop' },", 1, true) ~= nil, 'drop too')
    walk.onTrigger(gm, 'back')
    check(said(gm, 'logging 3 (marked drop)'), 'back shows the mark')
    walk.onTrigger(gm, 'logging', 15)
    check(said(gm, 'logging 15'), 'a number goes to that place')
    gm.zone = xi.zone.LOWER_JEUNO
    gm.said = {}
    walk.onTrigger(gm, 'ok')
    check(said(gm, 'not at the place') and not marksFile.text:find('spot = 15', 1, true), 'no mark from another area')

    -- what the file says counts at the next start
    local kept = loadstring(marksFile.text)()
    check(#kept == 3 and kept[2].x == 1.5, 'the file reads back')
    local before = #GetZone(xi.zone.CRAWLERS_NEST).made
    xi.zones.Crawlers_Nest.Zone.onInitialize(GetZone(xi.zone.CRAWLERS_NEST))
    local points = xi.helm.dataTable[LOGGING].zone[xi.zone.CRAWLERS_NEST].points
    check(#points == 14 and points[2][1] == 1.5 and points[3][1] == spots[LOGGING][xi.zone.CRAWLERS_NEST][4][1], 'a dropped place is left out and a moved one moved')
    check(#GetZone(xi.zone.CRAWLERS_NEST).made == before + 10, 'and five of each kind stand again')

    -- every place once
    local visits = 0
    while visits < 300 do
        gm.said = {}
        walk.onTrigger(gm, visits == 0 and 'next' or 'ok')
        if said(gm, 'Every place is checked') then break end
        visits = visits + 1
    end

    check(visits == 237, string.format('next walks through all the others (got %d)', visits))
    marksFile.isLocked = true
    walk.onTrigger(gm, 'mining', 1)
    gm.zone = xi.zone.GUSTAV_TUNNEL
    walk.onTrigger(gm, 'mining', 1)
    gm.said = {}
    walk.onTrigger(gm, 'drop')
    check(said(gm, 'Could not write'), 'a file that cannot be written is told')
end

-------------------------------------------------- the shop
do
    local keeper = GetZone(xi.zone.LOWER_JEUNO).made[1]
    check(keeper.made.packetName == 'Pickett' and #keeper.made.look == 42, 'Pickett stands in Lower Jeuno')
    local p = person(xi.zone.LOWER_JEUNO)
    local function menuSize(menu)
        local size = #menu.title + 2
        for _, option in ipairs(menu.options) do size = size + #option[1] + 2 end
        return size
    end

    local function pickHere(label)
        for _, option in ipairs(p.menu.options) do
            if option[1] == label then
                option[2](p)
                return true
            end
        end

        return false
    end

    -- a choice on this page, or on a later one behind More
    local function pick(label)
        while not pickHere(label) do
            if not pickHere('More') then
                return false
            end
        end

        return true
    end

    local function buy(shelf, name, price)
        p.said = {}
        keeper.made.onTrigger(p, keeper)
        return pick(shelf) and pick(string.format('%s: %d', name, price)) and pick('Buy')
    end

    p.vars['HelmSkill[Points]'] = 2999
    check(buy('Guild smocks', 'Weaver\'s Smock', 3000) and p.bag[11332] == nil and said(p, 'That is 3000 points, and you have 2999.'), 'too few points')
    p.vars['HelmSkill[Points]'] = 10000
    buy('Guild smocks', 'Weaver\'s Smock', 3000)
    check(p.bag[11332] == 1 and p.vars['HelmSkill[Points]'] == 7000 and said(p, 'You have 7000 points left'), 'a smock')
    buy('Guild smocks', 'Weaver\'s Smock', 3000)
    check(p.bag[11332] == 1 and p.vars['HelmSkill[Points]'] == 7000 and said(p, 'already have one'), 'a look is bought once')
    buy('Farmer\'s outfit', 'Overalls', 1500)
    p.gender = 0
    buy('Farmer\'s outfit', 'Straw Hat', 1500)
    check(p.bag[27879] == 1 and p.bag[27880] == nil and p.bag[27734] == 1 and p.bag[27733] == nil, 'men and women get their own')
    buy('Tools by the dozen', 'Pickaxe x12', 60)
    buy('Tools by the dozen', 'Pickaxe x12', 60)
    check(p.bag[xi.item.PICKAXE] == 24, 'tools come by the dozen, again and again')
    p.free = 0
    local points = p.vars['HelmSkill[Points]']
    buy('Field gear', 'Field Boots', 500)
    check(p.bag[14176] == nil and p.vars['HelmSkill[Points]'] == points and said(p, 'bag is full'), 'a full bag costs nothing')

    -- A menu is one packet of 150 bytes, and the client cuts a longer one off. Every menu of the shop fits, every row is on
    -- a page, and every page of a shelf ends with Back. Nothing here needs the Pankration module, which can be switched off.
    -- The client answers with a tell of 128 bytes at most: GMTELL(_CUSTOM_MENU): Question(the title): Result (the choice)
    local function answerSize(menu)
        local longest = 0
        for _, option in ipairs(menu.options) do longest = math.max(longest, #option[1]) end
        return #'GMTELL(_CUSTOM_MENU): Question(): Result ()' + #menu.title + longest
    end

    check(xi.pankration == nil, 'no module with menu helpers is loaded')
    p.free, p.vars['HelmSkill[Points]'] = 5, 1234567
    keeper.made.onTrigger(p, keeper)
    check(menuSize(p.menu) <= 150 and p.menu.options[#p.menu.options][1] == 'Nothing today', string.format('the first menu fits (%d)', menuSize(p.menu)))
    local pages = 0
    for _, shelf in ipairs(xi.helmSkills.stock) do
        keeper.made.onTrigger(p, keeper)
        pickHere(shelf.name)
        local seen = {}
        repeat
            pages = pages + 1
            local options = p.menu.options
            check(menuSize(p.menu) <= 150, string.format('%s: a page fits (%d bytes)', shelf.name, menuSize(p.menu)))
            check(answerSize(p.menu) <= 128, string.format('%s: so does its longest answer (%d bytes)', shelf.name, answerSize(p.menu)))
            check(options[#options][1] == 'Back', string.format('%s: every page ends with Back', shelf.name))
            for _, option in ipairs(options) do
                if option[1] ~= 'More' and option[1] ~= 'Back' then
                    table.insert(seen, option[1])
                end
            end
        until not pickHere('More')

        check(#seen == #shelf.goods, string.format('%s: %d of %d rows are on a page', shelf.name, #seen, #shelf.goods))
        for index, row in ipairs(shelf.goods) do
            check(seen[index] == string.format('%s: %d', row.name, row.price), string.format('%s is in its place', row.name))
            keeper.made.onTrigger(p, keeper)
            pickHere(shelf.name)
            pick(seen[index])
            check(menuSize(p.menu) <= 150 and answerSize(p.menu) <= 128 and p.menu.title == string.format('%s for %d points?', row.name, row.price), string.format('%s: the question fits', row.name))
        end
    end

    check(pages == 9, string.format('six shelves on nine pages (%d)', pages))
    keeper.made.onTrigger(p, keeper)
    check(#p.menu.options == #xi.helmSkills.stock + 1, 'every shelf is on the first menu')
    pickHere('Guild smocks')
    check(#p.menu.options == 6 and p.menu.options[5][1] == 'More', 'four smocks fit a page')
    keeper.made.onTrigger(p, keeper)
    pickHere('Farmer\'s outfit')
    check(#p.menu.options == 7 and p.menu.options[6][1] == 'More', 'and no page has more than five rows')

    -- after a purchase or Back, the shelf opens at the page the row was on
    p.bag, p.vars['HelmSkill[Points]'] = {}, 9000
    keeper.made.onTrigger(p, keeper)
    pickHere('Guild smocks')
    local firstPage = p.menu.options[1][1]
    pick('Fisherman\'s Smock: 3000')
    pickHere('Buy')
    check(p.bag[11337] == 1 and p.menu.options[1][1] ~= firstPage and pickHere('Fisherman\'s Smock: 3000'), 'the shelf opens again where the row was')
    pickHere('Back')
    check(p.menu.title == 'Guild smocks (you have 6000)' and pickHere('Fisherman\'s Smock: 3000'), 'and so after Back')
    pickHere('Back')
    pickHere('Back')
    check(p.menu.title == 'HELM points: 6000', 'Back on a page goes to the shelves')

    -- the looks are Rare or Ex and level 1, and nothing else gives them
    local looks, seen = xi.helmSkills.cosmetics(), {}
    for _, itemId in ipairs(looks) do
        check(items[itemId] ~= nil and items[itemId]:find('FLAG_EX', 1, true) ~= nil and not seen[itemId], string.format('look %d is a real Ex item, listed once', itemId))
        seen[itemId] = true
    end

    check(#looks == 25, string.format('25 looks for Mog Wardrobe 8 (got %d)', #looks))
    for _, shelf in ipairs(xi.helmSkills.stock) do
        for _, row in ipairs(shelf.goods) do
            check(items[row.item] ~= nil, string.format('%s is in the database', row.name))
            check(#row.name <= 24, string.format('%s fits a menu', row.name))
        end
    end
end

-------------------------------------------------- !helm
do
    local p = person(xi.zone.CRAWLERS_NEST, { [MINING] = 452, [LOGGING] = 1000, [HARVESTING] = 1000, [EXCAVATION] = 0 })
    p.vars['HelmSkill[Points]'] = 1240
    command.onTrigger(p)
    check(said(p, 'Mining 45.2. It can rise in: Gusgen Mines, Gustav Tunnel, Halvung, ') and not said(p, 'Zeruhn'), 'it names the areas that can still teach')
    check(said(p, 'More areas open at 60.') and said(p, 'Logging 100.0. No area can teach you more.'), 'and when more open')
    check(said(p, 'HELM points: 1240.'), 'and the points')
    check(said(p, 'Logging here asks for 60 and unlocks: 70 item 702') and said(p, 'Harvesting here asks for 60'), 'and both kinds of this area')
    check(#p.said == 7, string.format('seven lines (got %d)', #p.said))
    p.said = {}
    command.onTrigger(p, 'Mining')
    check(#p.said == 5 and p.said[1] == 'Mining 0: Yughott Grotto, Zeruhn Mines.' and p.said[4]:find('Mining 60 (closed to you): Kuftal Tunnel', 1, true) == 1, 'one skill lists all its areas')
    command.onTrigger(p, 'set', 'mining', 40)
    check(p.vars[SKILL[MINING]] == 452, 'a player cannot set a skill')
    p.gm = 1
    command.onTrigger(p, 'set', 'mining', 40)
    command.onTrigger(p, 'set', 'points', 5000)
    check(p.vars[SKILL[MINING]] == 400 and p.vars['HelmSkill[Points]'] == 5000, 'a GM can, and points too')
    p.zone, p.said = xi.zone.GUSGEN_MINES, {}
    xi.helm.onTrigger(p, MINING)
    check(p.said[1] == 'Gusgen Mines asks for Mining 20. Yours is 40.0.', 'examining a point says what it asks for')
end

check(plainTrade ~= xi.helm.onTrade, 'the override is in place')
print(string.format('%d passed, %d failed', pass, fail))
os.exit(fail == 0 and 0 or 1)
