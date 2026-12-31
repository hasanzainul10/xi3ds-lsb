-- luajit modules/custom/tests/test_weapon_added_effects.lua <server root>
-- The added effects of 44 weapons (modules/custom/lua/weapon_added_effects.lua + .sql): the table against the item data,
-- and every effect run through the server's own code (scripts/combat/action_additional_effect_*.lua) on stand-ins.
local ROOT = assert(arg[1], 'server root')
local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1 print('FAIL: ' .. what) end
end
local function read(path)
    local f = assert(io.open(ROOT .. '/' .. path, 'rb'))
    local t = f:read('*a')
    f:close()
    return t
end
local function load(path) return assert(loadfile(ROOT .. '/' .. path))() end

-- the server's enums and effect code; the parts below them (resists, multipliers) are stand-ins
package.preload['scripts/globals/spells/damage_spell'] = function() return true end
xi = {}
for _, e in ipairs({ 'effect', 'element', 'damage_type', 'attack_type', 'ecosystem', 'mob_family', 'msg_basic', 'sub_effect', 'mod', 'skill_rank', 'immunity', 'day' }) do
    local done = false
    for _, name in ipairs({ e .. '.codegen.lua', e .. '.lua' }) do
        local f = io.open(ROOT .. '/scripts/enum/' .. name, 'rb')
        if f and not done then f:close() load('scripts/enum/' .. name) done = true elseif f then f:close() end
    end
    check(done, 'enum ' .. e)
end
if xi.msg == nil then xi.msg = {} end
if xi.msg.basic == nil then load('scripts/enum/msg.lua') end

local roll, resist = 1, 1
local day, hour, clock = -1, 0, 1000
VanadielDayOfTheWeek = function() return day end
VanadielHour = function() return hour end
GetSystemTime = function() return clock end
math.randomInt = function(a, b) if b == nil then a, b = 1, a end return (a == 1 and b == 10000) and roll * 100 or (a == 1 and b == 100) and roll or a end
utils = { clamp = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end, defaultIfNil = function(v, d) if v == nil then return d end return v end,
    handlePhalanx = function(_, d) return d end, handleOneForAll = function(_, d) return d end, handleStoneskin = function(_, d) return d end }
local one = function() return 1 end
xi.spells = { damage = { calculateNullification = one, calculateAbsorption = one, calculateElementalStaffBonus = one, calculateElementalAffinityBonus = one,
    calculateDayAndWeather = one, calculateMagicBonusDiff = one, calculateAdditionalResistTier = one } }
xi.combat = { damage = { calculateDamageAdjustment = one, physicalElementSDT = one, magicalElementSDT = one }, magicHitRate = { calculateResistRate = function() return resist end }, action = {} }
xi.additionalEffect = { linearProcRate = function(dStat, cap, from, to) return math.max((to - from) / cap * math.min(dStat, cap) + from, 1) end }
load('scripts/data/status_effect_tables.lua')
load('scripts/combat/action_additional_effect_damage.lua')
load('scripts/combat/action_additional_effect_status.lua')

-- the module
xi.items, xi.module = {}, {}
xi.module.ensureTable = function(path) local t = _G for part in path:gmatch('[^.]+') do t[part] = t[part] or {} t = t[part] end end
Module = {}
function Module:new(name) return setmetatable({ name = name, overrides = {} }, { __index = Module }) end
function Module:addOverride(path, func)
    local t, last = _G, nil
    for part in path:gmatch('[^.]+') do if last then t = t[last] end last = part end
    t[last] = func
    self.overrides[#self.overrides + 1] = path
end
package.preload['modules/module_utils'] = function() return true end
local m = load('modules/custom/lua/weapon_added_effects.lua')

print('== the table and the item data')
local names, levels, mods = {}, {}, {}
for id, name in read('sql/item_basic.sql'):gmatch("VALUES %((%d+),%d+,'([%w_%+]+)'") do names[tonumber(id)] = name end
for id, level in read('sql/item_equipment.sql'):gmatch("VALUES %((%d+),'[^']*',(%d+),") do levels[tonumber(id)] = tonumber(level) end
for id, mod, value in read('sql/item_mods.sql'):gmatch('INSERT INTO `item_mods` VALUES %((%d+),%s*(%d+),%s*(%-?%d+)%)') do
    id = tonumber(id)
    mods[id] = mods[id] or {}
    mods[id][tonumber(mod)] = tonumber(value)
end
local sql = read('modules/custom/sql/weapon_added_effects.sql')
local deleted, marked, nMarked = {}, {}, 0
for id in sql:match('`itemId` IN %((.-)%);'):gmatch('%d+') do deleted[tonumber(id)] = true end
for id, mod, value in sql:gmatch('%((%d+),(%d+),(%d+)%)') do
    check(mod == '1181' and value == '1' and not marked[tonumber(id)], 'SQL row ' .. id)
    marked[tonumber(id)] = true
    nMarked = nMarked + 1
end
check(nMarked == 44, '44 weapons marked: ' .. nMarked)
for id in pairs(marked) do check(deleted[id], id .. ': its old marks are taken off first') end
local count = 0
for name, w in pairs(m.weapons) do
    count = count + 1
    check(names[w.id] == name, name .. ' is item ' .. w.id .. ' (' .. tonumber(w.id) .. ' = ' .. tostring(names[w.id]) .. ')')
    check((levels[w.id] or 99) < 75, name .. ' is below level 75')
    check(marked[w.id], name .. ' is marked by the SQL')
    check(type(w.as) == 'string' or type(w.seen) == 'string', name .. ' names where its numbers come from')
    check((mods[w.id] or {})[501] == nil, name .. ': no other chance in the item data')
    check(type(xi.items[name].onItemAdditionalEffect) == 'function', name .. ' has its function')
    local f = io.open(ROOT .. '/scripts/items/' .. name .. '.lua', 'rb')
    check(f == nil, name .. ' has no script of its own that this would hide')
    if f then f:close() end
end
check(count == 43, '43 weapons in the table: ' .. count)
check(marked[18210] and read('scripts/items/raifu.lua'):find('onItemAdditionalEffect', 1, true) ~= nil, 'Raifu: marked, and its own script has the effect')

print('== every effect')
local function body(t)
    t.effects, t.taken, t.hp, t.mp, t.maxhp = {}, 0, t.hp or 1000, t.mp or 500, t.maxhp or 1000
    t.lvl, t.vars = t.lvl or 75, {}
    t.getMainLvl = function() return t.lvl end
    t.getLocalVar = function(_, k) return t.vars[k] or 0 end
    t.setLocalVar = function(_, k, v) t.vars[k] = v end
    t.isMob = function() return t.mob == true end
    t.getEcosystem = function() return t.eco or 0 end
    t.getFamily = function() return t.fam or 0 end
    t.isUndead = function() return t.undead == true end
    t.isNM = function() return false end
    t.getStat = function() return 50 end
    t.getMod = function() return 0 end
    t.hasImmunity = function() return false end
    t.hasStatusEffect = function(_, e) return t.effects[e] ~= nil end
    t.getStatusEffect = function(_, e) return t.effects[e] end
    t.addStatusEffect = function(_, e, p) t.effects[e] = p return true end
    t.getHP = function() return t.hp end
    t.getMaxHP = function() return t.maxhp end
    t.getMP = function() return t.mp end
    t.addHP = function(_, n) t.hp = math.min(t.maxhp, t.hp + n) end
    t.addMP = function(_, n) t.mp = t.mp + n end
    t.takeDamage = function(_, n) t.taken = t.taken + n t.hp = t.hp - n end
    return t
end
local function foeFor(w)
    local foe = body({ mob = true })
    for eco = 0, 22 do for _, fam in ipairs({ 0, xi.mobFamily.DOLL, xi.mobFamily.YAGUDO }) do
        foe.eco, foe.fam = eco, fam
        if w.only == nil or w.only(foe) then return foe end
    end end
end
for name, w in pairs(m.weapons) do
    local hit = xi.items[name].onItemAdditionalEffect
    local me, foe = body({ hp = 500, mp = 100 }), foeFor(w)
    check(foe ~= nil, name .. ' works on something')
    roll, resist = 1, 1
    local anim, msg, param = hit(me, foe, 10, nil)
    check(w.silent and msg == 0 or anim and anim > 0 and anim <= 23 and msg and msg > 0 and param and param > 0, string.format('%s: %s %s %s', name, tostring(anim), tostring(msg), tostring(param)))
    if w.kind == 'damage' then
        check(foe.taken == param and param >= w.min and param <= w.max and msg == xi.msg.basic.ADD_EFFECT_DAMAGE, name .. ' does its damage once')
    elseif w.kind == 'hpDrain' then
        check(foe.taken == param and me.hp == 500 + param and msg == xi.msg.basic.ADD_EFFECT_HP_DRAIN, name .. ' takes HP and gives it')
    elseif w.kind == 'mpDrain' then
        check(foe.mp == 500 - param and me.mp == 100 + param and foe.taken == 0 and msg == xi.msg.basic.ADD_EFFECT_MP_DRAIN, name .. ' takes MP, not HP')
        foe.mp = 3
        local _, _, few = hit(me, foe, 10, nil)
        check(few == 3 and foe.mp == 0, name .. ' takes no more MP than there is')
        check(select(2, hit(me, foe, 10, nil)) == 0, name .. ': no MP left, nothing happens')
        check(select(2, hit(me, body({ mob = true, undead = true }), 10, nil)) == 0, name .. ': not from the undead')
    elseif w.kind == 'heal' then
        check(me.hp == 500 + w.power and foe.taken == 0, name .. ' gives HP')
        me.hp = me.maxhp
        check(select(2, hit(me, foe, 10, nil)) == 0, name .. ': full HP, nothing happens')
    elseif w.kind == 'status' then
        local got = foe.effects[w.effect]
        check(got and got.power == w.power and got.duration == w.duration and param == w.effect, name .. ' puts its status on the enemy')
        check(w.effect ~= xi.effect.POISON or got.tick == 3, name .. ': poison ticks')
        check(next(me.effects) == nil, name .. ' leaves its wielder alone')
    elseif w.kind == 'buff' then
        check(me.effects[w.effect] and me.effects[w.effect].power >= w.power and me.effects[w.effect].power <= (w.max or w.power) and next(foe.effects) == nil, name .. ' is on its wielder')
        check(select(2, hit(me, foe, 10, nil)) == 0, name .. ': not again while it is on')
    end
    if w.only then
        local other = body({ mob = true, eco = xi.ecosystem.HUMANOID, fam = 0 })
        check(select(2, hit(body({}), other, 10, nil)) == 0 and next(other.effects) == nil and other.taken == 0, name .. ': nothing on another kind of enemy')
        check(select(2, hit(body({}), body({}), 10, nil)) == 0, name .. ': nothing on a player')
    end
    roll = 100
    check(select(2, hit(body({ hp = 500 }), foeFor(w), 10, nil)) == 0, name .. ': not on every hit')
    roll, resist = 1, 0
    if w.kind ~= 'heal' and w.kind ~= 'buff' then
        check(select(2, hit(body({ hp = 500 }), foeFor(w), 10, nil)) == 0, name .. ': a full resist stops it')
    end
    resist = 1
end

print('== when the chance changes')
-- the highest roll of 1-100 that still works = the chance
local function chanceOf(name, lvl, me)
    local w, best = m.weapons[name], 0
    for r = 1, 100 do
        roll = r
        local foe = foeFor(w)
        foe.lvl = lvl or 75
        local who = me or body({ hp = 500 })
        local vars = {}
        for k, v in pairs(who.vars) do vars[k] = v end
        if select(2, xi.items[name].onItemAdditionalEffect(who, foe, 10, nil)) ~= 0 then best = r end
        who.vars = vars
    end
    roll = 1
    return best
end
check(chanceOf('shiranui') == 30, 'Shiranui at night: 30 %')
hour = 5 check(chanceOf('shiranui') == 30, 'Shiranui at 05:00')
hour = 6 check(chanceOf('shiranui') == 0, 'Shiranui at 06:00: day')
hour = 17 check(chanceOf('shiranui') == 0, 'Shiranui at 17:00: day')
hour = 18 check(chanceOf('shiranui') == 30, 'Shiranui at 18:00: night')
check(chanceOf('yagudo_freezer') == 25 and chanceOf('liliths_rod') == 25 and chanceOf('kerykeion') == 30, 'the reported chances')
for name, on in pairs({ custodes = xi.day.ICEDAY, dragvandil = xi.day.ICEDAY, kabrakans_axe = xi.day.EARTHSDAY, dominion_mace = xi.day.LIGHTSDAY }) do
    day = on check(chanceOf(name) == 50, name .. ': 50 % on its day')
    day = (on + 1) % 8 check(chanceOf(name) == m.weapons[name].chance, name .. ': its own chance on another day')
end
day = -1
check(chanceOf('magnet_knife', 60) == 10 and chanceOf('magnet_knife', 75) == 10, 'Magnet Knife: 10 % up to its own level')
check(chanceOf('magnet_knife', 77) == 6 and chanceOf('magnet_knife', 79) == 2 and chanceOf('magnet_knife', 90) == 2, 'Magnet Knife: less on higher levels, never below 2 %')
local axe = body({})
check(chanceOf('kabrakans_axe', 75, axe) == 4, 'Kabrakan\'s Axe: 4 %')
xi.items.kabrakans_axe.onItemAdditionalEffect(axe, foeFor(m.weapons.kabrakans_axe), 10, nil)
check(chanceOf('kabrakans_axe', 75, axe) == 12, 'Kabrakan\'s Axe: 12 % after it has worked')
clock = clock + 151
check(chanceOf('kabrakans_axe', 75, axe) == 4, 'Kabrakan\'s Axe: 4 % again later')

print(string.format('test_weapon_added_effects: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)