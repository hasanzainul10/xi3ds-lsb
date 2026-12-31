-----------------------------------
-- Squadmates V2 (2026-12-12, the owner): the ammunition of a squad mate's body.
--
--   * Its usual ammunition is its outfit's. With the "Supplies" perk at world levels 1 and 2 nothing is used up: one worn stack
--     that never runs out, no ninja tools or cards in its bag (battleutils.cpp HasFreeSupplies, squad_recruit_kit.lua
--     K.freeSupplies).
--   * "Ranged attack with <ammunition>" (a Gambits rule { 'shot', NAME }) and "/p Mira sleep bolt": that ammunition is put on,
--     it shoots, and the usual one goes back on AM.HOLD seconds after the last such shot was asked for.
--   * Where it comes from: what it carries. With the perk at levels 1-2 a stack is issued when asked for, when your squad may
--     wear it as gear (given to your squad, or "Squad gets all gear"); squad_recruit_kit.lua K.outfit takes it back out of
--     combat. Level 3, the perk off, and bots that are no squad mate: only what it carries, and it is used up.
--   * Only ammunition that fits the ranged weapon it wears: the game takes the weapon off otherwise (and its TP with it).
-- A library: custom/v2/items.lua loads it. The engine asks through SQUAD_AMMO_REQUEST (gambits_container.cpp RequestRuleAmmo).
-----------------------------------
xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.ammo = xi.v2.ammo or {}
local AM = xi.v2.ammo

AM.HOLD      = 4  -- seconds the named ammunition stays on after it was last asked for
AM.NOT_AGAIN = 5  -- seconds until one it could not get is tried again
AM.LISTENER  = 'SQUAD_RULE_AMMO'
-- local vars of the character: what is on for a rule (0 = the usual ammunition), what was on before it, until when
AM.ON, AM.BASE, AM.UNTIL = 'SQUAD_AMMO_ON', 'SQUAD_AMMO_BASE', 'SQUAD_AMMO_UNTIL'

local ARCHERY, MARKSMANSHIP, THROWING = 25, 26, 27
local RANGED, AMMO = 2, 3
local RANGED_ATTACK = 12 -- (getCurrentAction: a shot is being aimed)

function AM.ready()
    return type(rawget(_G, 'SquadAmmoEngine')) == 'function'
end

local function items()
    return rawget(xi.v2, 'items')
end

local function kit()
    local k = rawget(xi, 'recruits') and xi.recruits.kit
    return type(k) == 'table' and k or nil
end

-- -------------------------------------------------------------------- what is ammunition, and what does it fit
local okT, TABLE = pcall(require, 'modules/custom/lua/bots_ammo')
TABLE = (okT and type(TABLE) == 'table' and TABLE.ammo and TABLE.ranged) and TABLE or { ammo = {}, ranged = {} }

-- { skill, sub-skill, level } of a weapon that goes in that slot, or nil. The generated table first; else the item's own data
-- (a database read, kept)
local kinds = { [RANGED] = {}, [AMMO] = {} }
local function kindIn(slot, id)
    id = tonumber(id) or 0
    local known = (slot == AMMO and TABLE.ammo or TABLE.ranged)[id]
    if known then
        return known
    end

    if kinds[slot][id] == nil then
        kinds[slot][id] = false
        local okS, skill = pcall(function()
            local item = GetReadOnlyItem(id)
            return item:isType(xi.itemType.WEAPON) and item:getSkillType() or 0
        end)
        if okS and (skill == ARCHERY or skill == MARKSMANSHIP or skill == THROWING) then
            local okI, info = pcall(GetSquadItemInfo, id)
            if okI and type(info) == 'table' and info.valid and math.floor((tonumber(info.slot) or 0) / 2 ^ slot) % 2 == 1 then
                kinds[slot][id] = { skill, tonumber(info.subskill) or 0, tonumber(info.level) or 0 }
            end
        end
    end

    return kinds[slot][id] or nil
end

-- arrows, bolts, bullets, and what is thrown from the ammunition slot (shuriken, pebbles)
function AM.isAmmo(id)
    return kindIn(AMMO, id) ~= nil
end

-- can it shoot this with what it wears now?
function AM.fits(bot, id)
    local a = kindIn(AMMO, id)
    if not a then
        return false
    end

    local worn = bot:getEquipID(RANGED)
    if a[1] == THROWING then
        if worn ~= 0 then
            return false
        end
    else
        local r = worn ~= 0 and kindIn(RANGED, worn) or nil
        if not r or r[1] ~= a[1] or (a[1] ~= ARCHERY and r[2] ~= a[2]) then
            return false
        end
    end

    local ok, can = pcall(bot.canEquipItem, bot, id, true)
    return ok and can == true
end

-- where it carries one it can put on: the bag (its container), or nil
local WEARABLE = {}
for _, name in ipairs({ 'INVENTORY', 'WARDROBE', 'WARDROBE_2', 'WARDROBE_3', 'WARDROBE_4', 'WARDROBE_5', 'WARDROBE_6', 'WARDROBE_7', 'WARDROBE_8' }) do
    local c = (rawget(xi, 'inv') or {})[name]
    if c ~= nil then
        WEARABLE[c] = true
    end
end

function AM.carried(bot, id)
    local ok, list = pcall(bot.findItems, bot, id)
    for _, it in ipairs((ok and type(list) == 'table') and list or {}) do
        local okL, loc = pcall(it.getLocationID, it)
        if okL and WEARABLE[loc] then
            return loc
        end
    end

    return nil
end

-- may your squad wear it as gear? (given to your squad, or "Squad gets all gear"). The collection is read at most every 10 s.
local collection = {}
local function given(owner)
    local id = owner:getID()
    local c = collection[id]
    if not c or os.time() - c.at >= 10 then
        local ok, list = pcall(GetSquadUnlocks, id)
        c = { at = os.time(), list = (ok and type(list) == 'table') and list or {} }
        collection[id] = c
    end

    return c.list
end

function AM.allowed(owner, id)
    if owner == nil then
        return false
    end

    local needs = rawget(_G, 'squadGearNeedsUnlock') -- (squad.lua)
    if (type(needs) == 'function' and not needs()) or given(owner)[id] then
        return true
    end

    local all = rawget(_G, 'squadAllGearAllows')
    local ok, yes = pcall(function()
        return type(all) == 'function' and all(owner, id)
    end)
    return ok and yes == true
end

-- -------------------------------------------------------------------- putting it on and back
-- the usual ammunition back on. force: also before AM.HOLD is over. -> true when nothing special is on (any more)
function AM.restore(bot, force)
    local on = bot:getLocalVar(AM.ON)
    if on == 0 then
        return true
    end

    if bot:getCurrentAction() == RANGED_ATTACK or (not force and os.time() < bot:getLocalVar(AM.UNTIL)) then
        return false
    end

    -- (only what a rule put on is taken off: a job change or a new outfit may have dressed it since)
    if bot:getEquipID(AMMO) == on then
        local base = bot:getLocalVar(AM.BASE)
        local loc = base ~= 0 and AM.carried(bot, base) or nil
        if loc then
            bot:equipItem(base, loc, AMMO)
        elseif base == 0 then
            bot:unequipItem(AMMO)
        end
    end

    bot:setLocalVar(AM.ON, 0)
    bot:setLocalVar(AM.BASE, 0)
    return true
end

local function watch(bot)
    bot:timer(1000, function(b)
        if not AM.restore(b) then
            watch(b)
        end
    end)
end

local failed = {} -- [bot id] = { [item id] = not before }
local function notNow(bot, id)
    local f = failed[bot:getID()] or {}
    failed[bot:getID()] = f
    f[id] = os.time() + AM.NOT_AGAIN
end

-- that ammunition on, issued first when it may be. -> true, or false and why: 'fit', 'none', 'locked', 'full', 'busy'
function AM.putOn(bot, id)
    if bot:getEquipID(AMMO) == id then
        if bot:getLocalVar(AM.ON) == id then
            bot:setLocalVar(AM.UNTIL, os.time() + AM.HOLD)
        end

        return true
    end

    if bot:getCurrentAction() == RANGED_ATTACK then
        return false, 'busy'
    end

    if not AM.fits(bot, id) then
        return false, 'fit'
    end

    local loc = AM.carried(bot, id)
    if not loc then
        local k, IT = kit(), items()
        local owner = IT and IT.bodyOwner(bot:getID()) or nil
        if owner == nil or not k or type(k.freeSupplies) ~= 'function' or not k.freeSupplies(bot) then
            return false, 'none'
        elseif not AM.allowed(owner, id) then
            return false, 'locked'
        elseif not k.ammoFor(bot, id) then
            return false, 'full'
        end

        loc = AM.carried(bot, id)
        if not loc then
            return false, 'none'
        end
    end

    local before = bot:getEquipID(AMMO)
    bot:equipItem(id, loc, AMMO)
    if bot:getEquipID(AMMO) ~= id then
        return false, 'busy'
    end

    local fresh = bot:getLocalVar(AM.ON) == 0
    if fresh then
        bot:setLocalVar(AM.BASE, before)
    end

    bot:setLocalVar(AM.ON, id)
    bot:setLocalVar(AM.UNTIL, os.time() + AM.HOLD)
    if fresh then
        watch(bot)
    end

    return true
end

-- the engine asks (id 0: the usual ammunition, for a plain ranged attack or a weapon skill); the answer in SQUAD_AMMO_READY
function AM.onRequest(bot, id)
    local ready = false
    local ok, err = pcall(function()
        if id == 0 then
            ready = AM.restore(bot, true)
            return
        end

        if os.time() < ((failed[bot:getID()] or {})[id] or 0) then
            return
        end

        ready = AM.putOn(bot, id)
        if not ready then
            notNow(bot, id)
        end
    end)
    if not ok then
        print('[v2] ammo: ' .. tostring(err))
    end

    bot:setLocalVar('SQUAD_AMMO_READY', (ok and ready) and 1 or 0)
end

-- (gambits_member.lua M.install) only a bot's character: your own ammunition is yours
function AM.listen(bot)
    if type(BotIsBot) ~= 'function' or not BotIsBot(bot:getID()) then
        return
    end

    bot:removeListener(AM.LISTENER)
    bot:addListener('SQUAD_AMMO_REQUEST', AM.LISTENER, AM.onRequest)
end

-- -------------------------------------------------------------------- the rule and its editor
-- what is wrong with a { 'shot', NAME } action, or nil
function AM.ruleProblem(name, target, enemyTargets)
    local IT = items()
    local id = IT and IT.idOf(name) or nil
    if id == nil or not AM.isAmmo(id) then
        return string.format('%s is not ammunition (its name as in xi.item, e.g. SLEEP_BOLT)', tostring(name))
    end

    if not enemyTargets[target] then
        return 'a ranged attack goes on an enemy: use the target Enemy'
    end

    if not AM.ready() then
        return 'a ranged attack with chosen ammunition needs the updated map server (xi_map, 2026-12-12)'
    end

    return nil
end

-- every ammunition your squad may wear, and what `who` carries
local function candidates(owner, who)
    local out, seen = {}, {}
    local function add(id)
        if not seen[id] and AM.isAmmo(id) then
            seen[id], out[#out + 1] = true, id
        end
    end

    local ok, list = pcall(function()
        return who:getItems(xi.inv.INVENTORY)
    end)
    for _, it in ipairs((ok and list) or {}) do
        local okI, id = pcall(it.getID, it)
        if okI then
            add(id)
        end
    end

    if owner and not items().levelThree() then
        for id in pairs(given(owner)) do
            add(id)
        end

        for id in pairs(TABLE.ammo) do
            if not seen[id] and AM.allowed(owner, id) then
                add(id)
            end
        end
    end

    table.sort(out)
    return out
end

-- the picker's list (gambits_squad.lua aml): for a member that is out, only what fits the ranged weapon it wears
function AM.editorList(player, entity)
    local out = {}
    for _, id in ipairs(candidates(player, entity or player)) do
        if not entity or AM.fits(entity, id) then
            out[#out + 1] = id
        end
    end

    return out
end

-- -------------------------------------------------------------------- "/p Mira sleep bolt": one shot with it
AM.WHY_TEXT =
{
    fit    = ' does not fit what I shoot with',
    none   = ': I carry none',
    locked = ' is not in your squad collection (give it to your squad first)',
    full   = ': my bag is full',
    busy   = ': one moment',
}

-- asked: the words after the bot's name (custom/v2/items.lua IT.partyRequest). -> true when it was ammunition (answered)
function AM.partyRequest(player, bot, asked)
    local IT = items()
    local owner = IT.bodyOwner(bot:getID())
    local exact, ends, seen = {}, {}, {}
    local function look(id)
        local f = not seen[id] and IT.nameFits(asked, id) or nil
        seen[id] = true
        if f and AM.isAmmo(id) then
            local into = f == 2 and exact or ends
            into[#into + 1] = id
        end
    end

    for _, id in ipairs(candidates(owner, bot)) do
        look(id)
    end

    for id in pairs(TABLE.ammo) do
        look(id) -- (one it may not have is answered too)
    end

    local found = #exact > 0 and exact or ends
    if #found == 0 then
        return false
    end

    if not bot:isAlive() then
        return true
    end

    -- ("bolt" ends many names: those that fit and that it can have)
    if #found > 1 then
        local can = {}
        for _, id in ipairs(found) do
            if AM.fits(bot, id) and (AM.carried(bot, id) or (owner and AM.allowed(owner, id))) then
                can[#can + 1] = id
            end
        end

        table.sort(can)
        if #can > 1 then
            local names = {}
            for i = 1, math.min(3, #can) do
                names[#names + 1] = IT.name(can[i])
            end

            IT.say(bot, 'which one? ' .. table.concat(names, ', '))
            return true
        end

        found = #can == 1 and can or found
    end

    local id = found[1]
    if not AM.ready() then
        IT.say(bot, 'I cannot change ammunition on this server yet')
        return true
    end

    local mob = IT.requestEnemy(player, bot)
    if not mob then
        IT.say(bot, 'no enemy to shoot with ' .. IT.name(id))
        return true
    end

    -- -> true (shooting), 'stop' (it has said why not), or false: again
    local mobId, Q = mob:getID(), rawget(xi.v2, 'requests')
    local function shoot(b, once)
        local on, why = AM.putOn(b, id)
        if not on and (why ~= 'busy' or once) then
            IT.say(b, IT.name(id) .. (AM.WHY_TEXT[why] or ' cannot be used now'))
            return 'stop'
        elseif not on then
            return false
        end

        local at = once and mob or Q.mob(b, mobId)
        if at == nil or not at:isAlive() then
            return 'stop' -- (dead while it waited)
        end

        -- (a shot needs its face to the enemy, and it stands still for it)
        pcall(function()
            BotStop(b:getID())
            b:lookAt(at:getPos())
        end)

        -- (true says only that the request was valid: aiming says that it shoots)
        return type(BotShoot) == 'function' and BotShoot(b:getID(), at) == true and (once or b:getCurrentAction() == RANGED_ATTACK)
    end

    local function cannot(b)
        IT.say(b, "can't shoot now")
    end

    -- (2026-12-12, the owner) asked while it casts or shoots: it waits its turn, and goes before its Gambits
    if type(Q) ~= 'table' or type(Q.whenFree) ~= 'function' then
        if not shoot(bot, true) then
            cannot(bot)
        end
    elseif Q.whenFree(bot, shoot, cannot) then
        IT.say(bot, IT.name(id) .. ', right after this')
    end

    return true
end

return AM
