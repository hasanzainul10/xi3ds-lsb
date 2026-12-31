-- (2026-12-08) bots use items like squad mates (bots_party.lua P.upkeep): HP potions and ethers only through a "Use item"
-- rule (no automatic use); juices when MP is low and no Refresh is on, in a fight or out of it; food and medicines in a
-- fight. The real bots_party.lua, squad_juice.lua and bots_consumables.lua are loaded with stand-ins for the engine.
--   luajit test_bots_items_like_mates.lua <server root>
local server = assert(arg[1], 'usage: test_bots_items_like_mates.lua <server root>')
local lua = string.format('%s/modules/custom/lua', server)
package.path = string.format('%s/?.lua;%s', server, package.path)
local passed, failed = 0, 0
local function check(c, l)
    if c then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', l, '\n')
    end
end

local clock = 100000
os.time = function()
    return clock
end

print = function()
end

dofile(string.format('%s/scripts/globals/gambits.lua', server))
xi = rawget(_G, 'xi') or {}
xi.objType = { PC = 1, MOB = 2 }
xi.squad = { profileFor = function()
    return {}
end }

xi.job = { WAR = 1, WHM = 3, BLM = 4, RDM = 5, SCH = 20, PUP = 18 }
xi.inv = { INVENTORY = 0 }
xi.effect = { FOOD = 251, REFRESH = 43, SILENCE = 6 }
xi.msg = { channel = { SYSTEM_3 = 29 } }

local potion, ether, orange, melon, echo, food = 4112, 4128, 4422, 4424, 4151, 4266

-- BotUseItem: the item the bot uses, taken out of its bag
local used = {}
BotUseItem = function(id, container, slot)
    local bot = assert(_G.bots[id])
    local item = table.remove(bot.bag, slot)
    used[#used + 1] = item
    return true
end

_G.bots = {}
local function entity(t)
    local e = { id = t.id, job = t.job or xi.job.BLM, bag = t.bag or {}, hpp = t.hpp or 100, mpp = t.mpp or 100,
        maxMp = t.maxMp or 300, engaged = t.engaged ~= false, effects = t.effects or {}, vars = {} }
    function e:getID()
        return self.id
    end

    function e:getMainJob()
        return self.job
    end

    function e:isAlive()
        return true
    end

    function e:isEngaged()
        return self.engaged
    end

    function e:getHPP()
        return self.hpp
    end

    function e:getMPP()
        return self.mpp
    end

    function e:getMaxMP()
        return self.maxMp
    end

    function e:hasStatusEffect(effect)
        return self.effects[effect] == true
    end

    function e:getLocalVar(k)
        return self.vars[k] or 0
    end

    function e:setLocalVar(k, v)
        self.vars[k] = v
    end

    function e:getFreeSlotsCount()
        return 80 - #self.bag
    end

    function e:getPet()
        return nil
    end

    function e:getItems()
        local list = {}
        for i, id in ipairs(self.bag) do
            list[#list + 1] = { getID = function()
                return id
            end, getSlotID = function()
                return i
            end }
        end

        return list
    end

    _G.bots[e.id] = e
    return e
end

-- squad_meds.lua: Echo Drops cure Silence; no healer near
package.preload['modules/custom/lua/squad_meds'] = function()
    return { GRACE_SECS = 8, items = { [echo] = { name = 'Echo Drops', cures = { 'SILENCE' } } }, healerNear = function()
        return false
    end }
end

package.preload['modules/custom/lua/squad_bags'] = function()
    return {}
end

package.preload['modules/custom/lua/squad_jobs'] = function()
    return dofile(string.format('%s/squad_jobs.lua', lua))
end

package.preload['modules/custom/lua/squad_rulesets'] = function()
    error('not needed')
end

local P = dofile(string.format('%s/bots_party.lua', lua))
local leader = { getPartyWithTrusts = function()
    return {}
end }

-- one upkeep turn on a fresh state, a little later each time
local function turn(bot, st)
    clock = clock + 10
    used = {}
    P.upkeep(bot, st or {}, leader)
    return used[1]
end

-- 1. HP potions and ethers: never on their own, however low, with no healer in the party
local b = entity({ id = 1001, job = xi.job.WAR, maxMp = 0, hpp = 10, bag = { potion } })
check(turn(b) == nil, 'HP 10%, no healer, carries a Potion: not used without a rule')
b = entity({ id = 1002, mpp = 5, bag = { ether } })
check(turn(b) == nil, 'MP 5%, carries an Ether and no juice: not used without a rule')

-- (Squadmates V2, 2026-12-12, the owner) a squad mate's body: medicine and juice only through a Use item rule
-- (P.AUTO_MEDS_JUICE false, the default); food still. A bot with no card keeps using them by itself.
check(P.AUTO_MEDS_JUICE == false, 'the default: a squad mate\'s body uses medicine and juice only through a Use item rule')
local BODIES = { [1021] = true, [1022] = true, [1023] = true, [1024] = true }
xi.v2 = { member = { cardOf = function(e) return BODIES[e.id] and 7 or nil end } }
b = entity({ id = 1021, mpp = 50, bag = { orange, melon } })
check(turn(b) == nil, 'a body: MP 50%, carries juice: not used without a rule')
b = entity({ id = 1022, mpp = 50, engaged = false, bag = { orange } })
used = {}
check(P.juice(b, {}) == false and used[1] == nil, 'a body: nothing drunk before it sits down to rest')
b = entity({ id = 1023, job = xi.job.WAR, maxMp = 0, bag = { echo }, effects = { [xi.effect.SILENCE] = true } })
check(turn(b) == nil, 'a body: silenced, carries Echo Drops: not used without a rule')
b = entity({ id = 1024, job = xi.job.WAR, maxMp = 0, bag = { food } })
check(turn(b) == food, 'a body: food is still eaten by itself')

-- a bot with no card (the cases below): by itself, as before 12-12

-- 2. juices: MP under the mate's mark (squad_juice.MP_BELOW), no Refresh: the one with the most MP
b = entity({ id = 1003, mpp = 50, bag = { orange, potion, melon } })
check(turn(b) == melon, 'MP 50% in a fight: drinks the Melon Juice (more MP than Orange)')
b = entity({ id = 1004, mpp = 50, engaged = false, bag = { orange } })
check(turn(b) == orange, 'out of a fight too, as a mate')
b = entity({ id = 1005, mpp = 50, bag = { orange }, effects = { [xi.effect.REFRESH] = true } })
check(turn(b) == nil, 'Refresh on: no juice')
b = entity({ id = 1006, mpp = 80, bag = { orange } })
check(turn(b) == nil, 'MP 80%: no juice')
b = entity({ id = 1007, mpp = 50, bag = { orange } })
check(turn(b, { resting = true }) == nil, 'resting: no juice (an item would stand it up)')
b = entity({ id = 1008, job = xi.job.WAR, maxMp = 0, mpp = 0, bag = { orange } })
check(turn(b) == nil, 'no MP at all: no juice')
b = entity({ id = 1013, mpp = 50, engaged = false, bag = { orange } })
used = {}
check(P.juice(b, {}) and used[1] == orange, 'before it sits down to rest (bots.lua asks P.juice): drinks')

-- 3. food in a fight, not out of it
b = entity({ id = 1009, job = xi.job.WAR, maxMp = 0, bag = { food } })
check(turn(b) == food, 'in a fight with no food on: eats')
b = entity({ id = 1010, job = xi.job.WAR, maxMp = 0, engaged = false, bag = { food } })
check(turn(b) == nil, 'out of a fight: does not eat')

-- 4. a medicine for a status it has, in a fight (no healer near: at once)
b = entity({ id = 1011, job = xi.job.WAR, maxMp = 0, bag = { potion, echo }, effects = { [xi.effect.SILENCE] = true } })
check(turn(b) == echo, 'silenced: uses its Echo Drops')

-- 5. one item at a time: a use 5 s ago holds the next one
b = entity({ id = 1012, mpp = 50, bag = { orange } })
b.vars.GAMBIT_ITEM_AT = clock + 10 - 2
check(turn(b) == nil, 'an item used 2 s ago: waits')

-- the switch on: a body as a bot
P.AUTO_MEDS_JUICE = true
b = entity({ id = 1021, mpp = 50, bag = { orange } })
check(turn(b) == orange, 'the switch on: a body drinks by itself too')

io.write(string.format('test_bots_items_like_mates: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
