-----------------------------------
-- Squadmates V2 (2026-12-11, Discord bug report: squad mates on the new system no longer ate): a squad mate's body gets
-- the meal a Classic squad mate eats free as real food in its bag (squad_recruit_kit.lua K.food, K.mealFor), and eats it
-- first (bots_party.lua P.foodRule). Stand-ins only: no server, no database.
--   luajit test_v2_body_food.lua <server root>
-----------------------------------
local ROOT = assert(arg and arg[1], 'usage: test_v2_body_food.lua <server root>')

local passed, failed = 0, 0
local function check(cond, label)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        print(string.format('FAIL: %s', label))
    end
end

-- ---------------------------------------------------------------- the stand-in world
local WAR = 1
local SUSHI, MEAT, PIE = 5150, 4381, 4413 -- ids only; the stand-in food tables name them
local W = { level3 = false, supplies = true, chosen = 0 }

xi = { itemState = { EQUIPPED = 5 }, job = { WAR = WAR } }
Module = { new = function() return {} end }
package.preload['modules/module_utils'] = function() return true end
package.preload['modules/custom/lua/squad_bags'] = function()
    return { worldOn = function() return W.level3 end }
end
package.preload['modules/custom/v2/member'] = function()
    xi.v2 = { member = {
        perk = function(_, name) return name == 'supplies' and W.supplies end,
        control = function() return 'owner' end,
    } }
    return true
end
package.preload['modules/custom/lua/squad_food'] = function()
    return { enabled = true, minLevel = 10, foods = { meat = { id = MEAT, name = 'Meat' }, sushi = { id = SUSHI, name = 'Sushi' } } }
end
package.preload['modules/custom/lua/squad_meals'] = function()
    return {
        pickVar = function(mateId) return string.format('SQUAD_FOOD_%d', mateId) end,
        byId = function(food, id)
            for _, meal in pairs(food.foods) do
                if meal.id == id then
                    return meal
                end
            end

            return nil -- (not listed and not unlocked)
        end,
    }
end
local P = {}
package.preload['modules/custom/lua/bots_party'] = function() return P end
for _, name in ipairs({ 'bots_inventory', 'bots_craft', 'bots_live', 'bots_gear' }) do
    package.preload['modules/custom/lua/' .. name] = function() return {} end
end
xi.squad = { chooseFood = function(job, level)
    return (job == WAR and level >= 10) and { id = MEAT, name = 'Meat' } or nil
end }

local function character(id, level)
    local c = { vars = {}, bag = {}, size = 30 }
    function c:getID() return id end
    function c:getMainJob() return WAR end
    function c:getMainLvl() return level end
    function c:getCharVar(k) return self.vars[k] or 0 end
    function c:setCharVar(k, v) self.vars[k] = (v ~= 0) and v or nil end
    function c:getLocalVar(k) return (self.locals or {})[k] or 0 end
    function c:setLocalVar(k, v) self.locals = self.locals or {} self.locals[k] = v end
    function c:getCharVarsWithPrefix(prefix)
        local out = {}
        for k, v in pairs(self.vars) do
            if k:sub(1, #prefix) == prefix then
                out[k] = v
            end
        end

        return out
    end

    function c:getItemCount(item) return self.bag[item] or 0 end
    function c:getFreeSlotsCount() return self.size end
    function c:addItem(item, n)
        self.bag[item] = (self.bag[item] or 0) + n
        return true
    end

    function c:delItem(item, n)
        if (self.bag[item] or 0) < n then
            return false
        end

        self.bag[item] = self.bag[item] - n
        return true
    end

    function c:findItems(item)
        if (self.bag[item] or 0) == 0 then
            return {}
        end

        return { { getLocationID = function() return 0 end, state = function() return 0 end } }
    end

    return c
end

local BODY, OWNER, MATE = 21000001, 4, 7
local owner = character(OWNER, 75)
GetPlayerByID = function(id) return id == OWNER and owner or nil end

assert(loadfile(string.format('%s/modules/custom/lua/squad_recruit_kit.lua', ROOT)))()
local K = xi.recruits.kit
xi.recruits.mateOf = function(id) return id == BODY and MATE or nil end
xi.recruits.ownerOf = function(id) return id == BODY and OWNER or nil end
local mate = { id = MATE, mjob = WAR }

-- ---------------------------------------------------------------- K.food
print('== levels 1-2 with the Supplies perk: the squad\'s meal is issued')
local body = character(BODY, 30)
K.food(body, owner, mate)
check(body:getItemCount(MEAT) == K.FOOD_KEEP, 'no food chosen: the squad\'s pick for its job and level, K.FOOD_KEEP of them')
body.bag[MEAT] = 1 -- (it ate one)
K.food(body, owner, mate)
check(body:getItemCount(MEAT) == K.FOOD_KEEP, 'one eaten: filled up again')
check(body:getCharVar(string.format('[RF]%d', MEAT)) == K.FOOD_KEEP, 'the issued count is what it carries, not growing')

print('== the food chosen for it in the Squads menu')
owner:setCharVar(string.format('SQUAD_FOOD_%d', MATE), SUSHI)
K.food(body, owner, mate)
check(body:getItemCount(SUSHI) == K.FOOD_KEEP and body:getItemCount(MEAT) == 0, 'the chosen food is issued and the old meal goes back')
owner:setCharVar(string.format('SQUAD_FOOD_%d', MATE), PIE)
K.food(body, owner, mate)
check(body:getItemCount(MEAT) == K.FOOD_KEEP and body:getItemCount(SUSHI) == 0, 'a chosen food the owner no longer has: the squad\'s pick')
owner:setCharVar(string.format('SQUAD_FOOD_%d', MATE), 0)

print('== its own food stays its own')
body.bag[PIE] = 3
K.food(body, owner, mate)
check(body:getItemCount(PIE) == 3, 'food it had already is never taken')

print('== below the food level, level 3, the perk off, release')
local young = character(BODY, 5)
check(K.food(young, owner, mate) == false and young:getItemCount(MEAT) == 0, 'below the squad\'s food level: nothing')
W.level3 = true
K.food(body, owner, mate)
check(body:getItemCount(MEAT) == 0 and body:getItemCount(PIE) == 3, 'level 3: issued food goes back, its own stays')
W.level3 = false
K.food(body, owner, mate)
W.supplies = false
K.food(body, owner, mate)
check(body:getItemCount(MEAT) == 0, 'the Supplies perk off: issued food goes back')
W.supplies = true
K.food(body, owner, mate)
K.leave(BODY, body, owner, { mate = MATE, name = 'Mira' })
check(body:getItemCount(MEAT) == 0 and body:getItemCount(PIE) == 3, 'release: issued food goes back, its own stays')

-- ---------------------------------------------------------------- P.foodRule
print('== what it eats first (bots_party.lua P.foodRule)')
check(type(P.foodRule) == 'function', 'the kit sets P.foodRule')
local rule = P.foodRule(body)
check(rule and rule.pick == MEAT and rule.mode == 0, 'levels 1-2: the issued meal first')
owner:setCharVar(string.format('SQUAD_FOOD_%d', MATE), SUSHI)
rule = P.foodRule(body)
check(rule and rule.pick == SUSHI, 'levels 1-2: the chosen food first')
W.level3 = true
owner:setCharVar(string.format('SQUAD_FOODM_%d', MATE), 1)
rule = P.foodRule(body)
check(rule and rule.pick == SUSHI and rule.mode == 1, 'level 3: its food settings, as before')
check(P.foodRule(character(21000009, 30)) == nil, 'a bot that is no squad mate: nil, as any bot')

print(string.format('test_v2_body_food: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
