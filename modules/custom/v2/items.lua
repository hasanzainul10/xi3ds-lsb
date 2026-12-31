-----------------------------------
-- Squadmates V2 (2026-12-12, the owner): every kind of usable item can be used by a squad mate.
--
--   * Unlock: trade one of an item to a squad mate (a Classic one or a squad mate's body). The one you trade is used up
--     (the price) and the item is unlocked for your whole squad: SQUAD_ITEMU_<item id> = 1 on your character, as food
--     (squad_meals.lua). Ex items too: a squad mate's body cannot make them itself (the bots module lets an Ex item through
--     a trade to a squad mate's body for this: SquadItemMayTradeEx, PlayerTradeTransaction::AllowExclusive).
--   * Using it: a squad mate's body uses an unlocked item through its Gambits "Use item" rules, for real (the game's item
--     use: its own check, target, distance, zone and recast). With the "Supplies" perk at world levels 1 and 2 it is free
--     (squad_recruit_kit.lua K.supplyFor / K.supplies); a Rare one is filled up only out of combat (one per fight, as the
--     Promyvion Animas). Perk off: what it carries, so an item given to it stays in its bag and unlocks nothing
--     (2026-12-13: it was used up for an unlock nobody could use). Level 3: its own bags, nothing free.
--   * Gear (2026-12-12, Discord MisterProfane): given to a squad mate's body it is unlocked for the squad by Classic's rules
--     (squad.lua gearOffer): you keep one-of-a-kind pieces, and every piece with the launcher's "you keep the item" switch
--     on; otherwise one is used up. What you keep never leaves your bag: xi.bots.onTradeOffer takes it out of the trade
--     when you press OK (bots.cpp). World level 3: gear goes into that mate's own bag, as any trade.
--   * Food and spell scrolls (2026-12-14, Discord Zerikferil): given to a squad mate's body they do what they do given to a
--     Classic mate: the food goes on the squad's food menu (squad_meals.lua), the squad learns the spell (squad.lua). One is
--     used up; what cannot be unlocked stays in its bag. IT.why still names them, they are no "Use item" items.
--   * Not unlockable here: gear (above), spell scrolls and food (above, by their own rules),
--     and anything that moves the user away (warp, teleport, escape: the body would leave your party's area).
--   * Classic squad mates keep their own item lists (V1 closed); an unlock does not change them.
-- A library: modules/init.txt loads it; it registers SquadItemMayTradeEx and xi.bots.onTradeOffer, and wraps xi.bots.onGift.
-----------------------------------
xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.items = xi.v2.items or {}
local IT = xi.v2.items

IT.PREFIX = 'SQUAD_ITEMU_'

-- code lines that move the user away (comments are left out: "narrowly escape" is a message, not an escape)
IT.MOVES_AWAY = { 'xi%.effect%.TELEPORT', ':warp%(', ':setPos%(', 'xi%.teleport%.', 'xi%.magic%.spell%.ESCAPE',
    'xi%.effect%.RETRACE' }

local function has(flags, bit)
    return math.floor((tonumber(flags) or 0) / bit) % 2 == 1
end

local function readOnly(id)
    local ok, item = pcall(function()
        return GetReadOnlyItem and GetReadOnlyItem(id)
    end)

    return ok and item or nil
end

local scripts = {}
-- the item's own script, without comments, or false
function IT.script(id)
    if scripts[id] ~= nil then
        return scripts[id]
    end

    local item = readOnly(id)
    local name = item and item:getName() or nil
    local f = name and name ~= '' and io.open('scripts/items/' .. string.lower(name) .. '.lua', 'r') or nil
    if not f then
        scripts[id] = false
        return false
    end

    local lines = {}
    for line in f:lines() do
        local code = line:gsub('%-%-.*$', '')
        if code:find('%S') then
            lines[#lines + 1] = code
        end
    end

    f:close()
    scripts[id] = table.concat(lines, '\n')
    return scripts[id]
end

-- nil when the item can be unlocked; else why not: 'unknown', 'notusable', 'gear', 'scroll', 'food', 'movesaway', 'noscript'
function IT.why(id)
    id = tonumber(id) or 0
    local item = id > 0 and readOnly(id) or nil
    if not item then
        return 'unknown'
    end

    local flags = item:getFlag()
    local okT, types = pcall(function()
        return { usable = item:isType(xi.itemType.USABLE), armor = item:isType(xi.itemType.ARMOR), weapon = item:isType(xi.itemType.WEAPON) }
    end)
    if okT and (types.armor or types.weapon) then
        return 'gear'
    end

    if not (okT and types.usable) or not has(flags, xi.itemFlag and xi.itemFlag.CAN_USE or 0x200) then
        return 'notusable'
    end

    if has(flags, xi.itemFlag and xi.itemFlag.SCROLL or 0x80) then
        return 'scroll'
    end

    local text = IT.script(id)
    if not text then
        return 'noscript'
    end

    -- (2026-12-15, Discord Jaymz) a food puts the food effect on whoever uses it: Bottle of Yellow Liquid also does, but
    -- is used on an enemy (a Mammet), and Antacid only takes food off. Neither is a food.
    if text:find('addStatusEffect(xi.effect.FOOD', 1, true) and IT.targets(id, 'self') then
        return 'food'
    end

    for _, pattern in ipairs(IT.MOVES_AWAY) do
        if text:find(pattern) then
            return 'movesaway'
        end
    end

    return nil
end

IT.WHY_TEXT =
{
    unknown   = 'is not an item the squad knows',
    notusable = 'is not something to use',
    gear      = 'is gear: give it as gear (the squad collection or a gear bag)',
    scroll    = 'is a spell scroll: it is learned, not used',
    -- (2026-12-15, Discord idontwannaknow) and how it gets there
    food      = 'is a food: it goes on the squad\'s food menu. Trade one to a squad mate, or carry one and use !squad unlock <name>',
    movesaway = 'would take a squad mate away from you (warp, teleport, escape)',
    noscript  = 'has no use on this server',
}

function IT.isRare(id)
    local item = readOnly(id)
    return item ~= nil and has(item:getFlag(), xi.itemFlag and xi.itemFlag.RARE or 0x8000)
end

function IT.isEx(id)
    local item = readOnly(id)
    return item ~= nil and has(item:getFlag(), xi.itemFlag and xi.itemFlag.EXCLUSIVE or 0x4000)
end

-- { targets, charges, useDelay, reuseDelay } from the game's data (bots.cpp BotItemUseInfo), or nil
function IT.info(id)
    if type(rawget(_G, 'BotItemUseInfo')) ~= 'function' then
        return nil
    end

    local ok, info = pcall(BotItemUseInfo, tonumber(id) or 0)
    return ok and type(info) == 'table' and info or nil
end

-- may the item be used on this kind of rule target? kind: 'self', 'enemy' or 'party'. Without the game's data: self only.
function IT.targets(id, kind)
    local info = IT.info(id)
    local t = xi.targetType or { SELF = 1, PLAYER_PARTY = 2, ENEMY = 4 }
    local bits = info and info.targets or t.SELF
    if kind == 'enemy' then
        return has(bits, t.ENEMY)
    elseif kind == 'party' then
        return has(bits, t.PLAYER_PARTY)
    end

    return has(bits, t.SELF)
end

function IT.name(id)
    local item = readOnly(id)
    local name = item and item:getName() or tostring(id)
    local pretty = tostring(name):gsub('_', ' '):gsub('(%a)([%w\']*)', function(a, b)
        return a:upper() .. b
    end)
    return (pretty:gsub(' Of ', ' of '):gsub(' The ', ' the '))
end

-- the name a Gambits rule uses for an item (its xi.item key: BOTTLE_OF_PSYCHOANIMA), and back
local byName, nameOf = nil, nil
local function names()
    if byName then
        return
    end

    byName, nameOf = {}, {}
    for key, id in pairs(rawget(xi, 'item') or {}) do
        if type(id) == 'number' and nameOf[id] == nil then
            byName[key], nameOf[id] = id, key
        end
    end
end

-- (2026-12-15, Discord Jaymz) an item the xi.item list leaves out (Bottle of Yellow Liquid, 5264: the list jumps from 5263
-- to 5265) gets a name made from its own, shaped as the list's keys are (BOTTLE_OF_YELLOW_LIQUID): without one it was never
-- in the Gambits "Use item" list. Only for ids the list has no key for; made names are kept (false = none).
local madeName, madeId = {}, {}
local function keyOf(name)
    local key = string.upper(tostring(name or '')):gsub("'", ''):gsub('[^%w]+', '_'):gsub('^_+', ''):gsub('_+$', '')
    return key
end

function IT.idOf(name)
    names()
    local key = tostring(name or '')
    if byName[key] or madeId[key] ~= nil then
        return byName[key] or madeId[key] or nil
    end

    -- a made name asked before its item was (a rule saved before a server start): the item's name in the database
    madeId[key] = false
    if key:match('^[A-Z0-9_]+$') and type(rawget(_G, 'GetItemIDByName')) == 'function' then
        local ok, id = pcall(GetItemIDByName, string.lower(key))
        id = ok and tonumber(id) or 0
        if id > 0 and id < 0xFF00 and IT.ruleName(id) == key then
            madeId[key] = id
        end
    end

    return madeId[key] or nil
end

function IT.ruleName(id)
    names()
    id = tonumber(id) or 0
    if nameOf[id] or madeName[id] ~= nil then
        return nameOf[id] or madeName[id] or nil
    end

    madeName[id] = false
    local item = id > 0 and readOnly(id) or nil
    local okN, name = pcall(function()
        return item and item:getName()
    end)
    local key = okN and name and keyOf(name) or ''
    if key ~= '' and byName[key] == nil then
        madeName[id], madeId[key] = key, id
    end

    return madeName[id] or nil
end

-- -------------------------------------------------------------------- the unlock record (whole squad, on its owner)
-- (2026-12-12, the owner) the move: medicine and juice you traded to the squad before unlocks existed (a Classic count
-- above 0, [SqM]<mate>:<id> / [SqJ]<mate>:<id>) count as traded: unlocked once, the first time your unlocks are asked for
-- after a server start. Nothing is taken from the counts.
IT.COUNT_PREFIXES = { '[SqM]', '[SqJ]' }
local moved = {}
function IT.migrate(owner)
    local okI, ownerId = pcall(owner.getID, owner)
    if not okI or moved[ownerId] then
        return
    end

    moved[ownerId] = true
    for _, prefix in ipairs(IT.COUNT_PREFIXES) do
        local ok, vars = pcall(function()
            return owner:getCharVarsWithPrefix(prefix)
        end)
        for name, value in pairs((ok and type(vars) == 'table') and vars or {}) do
            local id = tonumber(string.match(name, ':(%d+)$'))
            if id and (tonumber(value) or 0) > 0 and owner:getCharVar(IT.PREFIX .. tostring(id)) ~= 1 and IT.why(id) == nil then
                owner:setCharVar(IT.PREFIX .. tostring(id), 1)
            end
        end
    end
end

function IT.unlocked(owner, id)
    if owner == nil then
        return false
    end

    IT.migrate(owner)
    return owner:getCharVar(IT.PREFIX .. tostring(id)) == 1
end

function IT.list(owner)
    IT.migrate(owner)
    local out = {}
    local ok, vars = pcall(function()
        return owner:getCharVarsWithPrefix(IT.PREFIX)
    end)
    for name, value in pairs((ok and type(vars) == 'table') and vars or {}) do
        local id = tonumber(string.match(name, '^SQUAD_ITEMU_(%d+)$'))
        if id and value == 1 then
            out[#out + 1] = id
        end
    end

    table.sort(out)
    return out
end

-- the Gambits editor's Use item list (gambits_squad.lua itl): what is unlocked; at world level 3 the usable items your
-- own inventory and your mate-bodies in the party carry instead (their bags decide)
-- (2026-12-19, Discord jamiehavok: animas given with Free supplies off were in no list) levels 1-2: also what a mate-body whose
-- Supplies perk is off carries. A gift to it stays in its bag and unlocks nothing (IT.onBodyGift), so its bag decides.
function IT.editorList(player)
    local level3 = IT.levelThree()
    local out, seen = {}, {}
    for _, id in ipairs(level3 and {} or IT.list(player)) do
        seen[id], out[#out + 1] = true, id
    end

    local function scan(who)
        local ok, items = pcall(function()
            return who:getItems(xi.inv.INVENTORY)
        end)
        for _, item in ipairs((ok and items) or {}) do
            local okI, id = pcall(item.getID, item)
            if okI and id and not seen[id] and IT.why(id) == nil then
                seen[id], out[#out + 1] = true, id
            end
        end
    end

    if level3 then
        scan(player)
    end

    local okM, GM = pcall(require, 'modules/custom/lua/gambits_member')
    if okM and type(GM) == 'table' and type(GM.mateBodies) == 'function' then
        local okB, bodies = pcall(GM.mateBodies, player)
        for _, b in ipairs((okB and bodies) or {}) do
            if level3 or IT.ownBag(b.entity:getID()) then
                scan(b.entity)
            end
        end
    end

    table.sort(out)
    return out
end

function IT.forget(owner, id)
    owner:setCharVar(IT.PREFIX .. tostring(id), 0)
end

local function told(player, owner, id)
    player:printToPlayer(string.format('%s is unlocked for your squad (the one you gave is used up). A squad mate on the new system can use it with a Gambits "Use item" rule; with the Supplies perk it is free.',
        IT.name(id)), xi.msg.channel.SYSTEM_3)
    if owner:getID() ~= player:getID() then
        owner:printToPlayer(string.format('%s unlocked %s for your squad.', player:getName(), IT.name(id)), xi.msg.channel.SYSTEM_3)
    end
end

-- a trade to a Classic squad mate (squad.lua xi.squad.onTrade). take() removes one from the player: true when it did.
-- -> 'unlocked' (one used up), 'already' (unlocked before, nothing taken), or nil (not an item for this: the trade goes on)
-- (2026-12-12, the owner) world level 3 (squad bags: nothing is free): no unlocks. What a mate's bag holds is what it can
-- use: a trade puts the item in its bag, Trove / the Bag window move Rare and Ex items as before.
function IT.levelThree()
    local ok, on = pcall(function()
        local B = require('modules/custom/lua/squad_bags')
        return type(B) == 'table' and type(B.worldOn) == 'function' and B.worldOn() == true
    end)

    return ok and on == true
end

function IT.offer(player, owner, id, take)
    if IT.why(id) ~= nil or IT.levelThree() then
        return nil
    end

    if IT.unlocked(owner, id) then
        return 'already'
    end

    if not take() then
        return nil
    end

    owner:setCharVar(IT.PREFIX .. tostring(id), 1)
    told(player, owner, id)
    return 'unlocked'
end

-- -------------------------------------------------------------------- a squad mate's body
-- (the one door: xi.v2.member.cardOf says whether a character is a squad mate's body)
local function bodyOwner(botId)
    local member = rawget(xi.v2, 'member')
    if type(member) ~= 'table' or type(member.cardOf) ~= 'function' then
        return nil
    end

    local _, ownerId = member.cardOf(botId)
    return ownerId and GetPlayerByID and GetPlayerByID(ownerId) or nil
end

IT.bodyOwner = bodyOwner

-- (C++, hardcore.cpp, 2026-12-14) the player this character is a squad mate of, 0 = nobody's (a free bot, a player)
function SquadBodyOwnerId(charId)
    local member = rawget(xi.v2, 'member')
    local ok, _, ownerId = pcall(function()
        return member.cardOf(charId)
    end)

    return ok and tonumber(ownerId) or 0
end

-- are unlocked items free for this body (the "Supplies" perk)? Off: it uses what it carries, an unlock would do nothing
local function suppliesOn(botId)
    local member = rawget(xi.v2, 'member')
    return type(member) ~= 'table' or type(member.perk) ~= 'function' or member.perk(botId, 'supplies') == true
end

-- a squad mate's body that uses what it carries and nothing else: its Supplies perk is off (an invited bot: false, as before)
function IT.ownBag(botId)
    local member = rawget(xi.v2, 'member')
    return type(member) == 'table' and type(member.cardOf) == 'function' and member.cardOf(botId) ~= nil and not suppliesOn(botId)
end

-- (C++, bots.cpp) may this Ex item be given to this bot? Only to a squad mate's body, only an item that can be unlocked
-- and is not yet; gear the same (2026-12-12: Classic takes Ex gear too)
function SquadItemMayTradeEx(fromId, toId, itemId)
    local ok, yes = pcall(function()
        local owner = bodyOwner(toId)
        if owner == nil or IT.levelThree() then
            return false
        end

        if IT.why(itemId) == 'gear' then
            return GetSquadItemInfo(itemId).valid == true and not GetSquadUnlocks(owner:getID())[itemId]
        end

        return IT.why(itemId) == nil and suppliesOn(toId) and not IT.unlocked(owner, itemId)
    end)

    return ok and yes == true
end

-- who gave it: bots.cpp sends the player's name (an id is fine too), else the owner
local function giverOf(from, owner)
    local ok, player = pcall(function()
        if type(from) == 'number' then
            return GetPlayerByID(from)
        end

        return type(from) == 'string' and from ~= '' and GetPlayerByName(from) or nil
    end)

    return ok and player or owner
end

-- one of it out of the body's bag -> true when it went
local function takeOne(bot, id)
    local okF, items = pcall(bot.findItems, bot, id)
    local it = okF and type(items) == 'table' and items[1] or nil
    local okL, loc = pcall(function()
        return it and it:getLocationID()
    end)
    local okD, done = pcall(bot.delItem, bot, id, 1, okL and loc or xi.inv.INVENTORY)
    return okD and done == true
end

local function isGear(id)
    local ok, valid = pcall(function()
        return IT.why(id) == 'gear' and GetSquadItemInfo(id).valid == true
    end)

    return ok and valid
end

-- (2026-12-27, Discord Jaymz, squad-bugs) a spell scroll the squad would not take: it knows the spell already, the spell
-- comes by itself on this world or below level 18, or it is a spirit pact. Before, the scroll went into the mate's bag
-- and stayed there (onBodyGift used up nothing). Now it stays in your bag and you are told why. squadLearnScroll
-- (squad.lua) decides, as it does after the trade; its take() answers false here, so nothing is learned or taken yet.
-- -> 'keep' (none needed), 'one' (a new shared spell), or false (ordinary trade)
local function scrollKept(bot, giver, owner, id)
    local member, learn = rawget(xi.v2, 'member'), rawget(_G, 'squadLearnScroll')
    local knows = type(member) ~= 'table' or type(member.perk) ~= 'function' or member.perk(bot, 'spells') == true
    if not knows or type(learn) ~= 'function' then
        return false
    end

    local said, wouldTake = nil, false
    local okL, dealt = pcall(learn, owner, function(text)
        said = said or text
    end, id, function()
        wouldTake = true
        return false
    end)
    if not okL then
        return false
    elseif wouldTake then
        return 'one'
    elseif not dealt then
        return false
    end

    if said then
        if not said:find('nothing was taken', 1, true) then
            said = said .. ' The scroll stays with you.'
        end

        giver:printToPlayer(said, xi.msg.channel.SYSTEM_3)
    end

    return 'keep'
end

-- (C++, bots.cpp) the player pressed OK on a trade to a bot: info = { from = name, items = { { slot = trade slot, id, qty } } }.
-- -> the trade slots to take out of the trade again: gear the player keeps (unlocked for the squad now, or before), and
-- (2026-12-27) a spell scroll the squad would not take (scrollKept)
function IT.onTradeOffer(bot, info)
    local out = {}
    local owner = bodyOwner(bot:getID())
    if owner == nil or IT.levelThree() or type(info) ~= 'table' or type(info.items) ~= 'table' then
        return out
    end

    local party = rawget(xi.v2, 'party')
    local offer = party and party.gearOffer

    local giver, answers = giverOf(info.from, owner), {}
    for _, row in ipairs(info.items) do
        local id = tonumber(row.id)
        if id and type(offer) == 'function' and isGear(id) then
            if answers[id] == nil then
                answers[id] = offer(giver, owner, bot:getName(), id) or false
            end

            if answers[id] == 'keep' then
                out[#out + 1] = row.slot
            end
        elseif id and IT.why(id) == 'scroll' then
            if answers[id] == nil then
                answers[id] = scrollKept(bot, giver, owner, id)
            end

            if answers[id] == 'one' then
                -- The unlock happens after OK. Reserve just the first scroll for it,
                -- or later copies in this same offer end up in the mate's bag.
                answers[id] = 'keep'
            elseif answers[id] == 'keep' then
                out[#out + 1] = row.slot
            end
        end
    end

    return out
end

-- (2026-12-12, the owner) gear given to a squad mate's body before a trade unlocked it (above) went into its bag and nowhere
-- else. Once per body (IT.OLD_GEAR on it), at its look: what players gave it (the record bots_live_inventory.lua keeps,
-- [BotGift]) and it still has is unlocked for its owner's squad. Nothing is taken: the piece stays in its bag. World level 3:
-- not now (there gear is its own), and not marked. -> how many were unlocked
IT.OLD_GEAR = '[V2]OldGear'
function IT.oldGear(bot, owner)
    if owner == nil or bot:getCharVar(IT.OLD_GEAR) ~= 0 or IT.levelThree() then
        return 0
    end

    local unlocks, names = GetSquadUnlocks(owner:getID()), {}
    for k = 1, tonumber(bot:getCharVar('[BotGift]n')) or 0 do
        local id = tonumber(bot:getCharVar(string.format('[BotGift]i%d', k))) or 0
        if id > 0 and not unlocks[id] and isGear(id) and (tonumber(bot:getItemCount(id)) or 0) > 0 then
            UnlockSquadItem(owner:getID(), id)
            unlocks[id] = true
            names[#names + 1] = IT.name(id)
        end
    end

    bot:setCharVar(IT.OLD_GEAR, 1)
    if #names > 0 then
        owner:printToPlayer(string.format('Gear you gave %s earlier is now unlocked for your squad: %s.', bot:getName(),
            table.concat(names, ', ')), xi.msg.channel.SYSTEM_3)
    end

    return #names
end

-- (2026-12-14) a food or a spell scroll given to a squad mate's body, by Classic's own rules. take() takes one out of its bag.
-- -> true when one was used up
local function foodOrScroll(bot, giver, owner, id, why)
    local taken = false
    local function take()
        taken = takeOne(bot, id)
        return taken
    end

    if why == 'scroll' then
        local member, learn = rawget(xi.v2, 'member'), rawget(_G, 'squadLearnScroll')
        local knows = type(member) ~= 'table' or type(member.perk) ~= 'function' or member.perk(bot, 'spells') == true
        if knows and type(learn) == 'function' then
            learn(owner, function(text)
                giver:printToPlayer(text, xi.msg.channel.SYSTEM_3)
            end, id, take)
        end
    elseif why == 'food' and not IT.levelThree() and suppliesOn(bot:getID()) then
        local food = require('modules/custom/lua/squad_food')
        local meals = food.meals or require('modules/custom/lua/squad_meals')
        -- (squad_meals.lua takes the food from the player who trades: here it lies in the body's bag already)
        meals.giveFood({
            delItemAt = function()
                return take()
            end,
            printToPlayer = function(_, text, channel)
                giver:printToPlayer(text, channel)
            end,
        }, owner, { itemId = id, slot = 0 }, food, function() end)
    elseif why == 'food' then
        -- (2026-12-15, Discord idontwannaknow) it was silent: say why the food stays in the mate's bag
        giver:printToPlayer(string.format(IT.levelThree() and
            '%s keeps the %s in its bag to eat: at this world level foods do not go on the squad\'s food menu.' or
            '%s keeps the %s in its bag to eat: its Supplies perk is off. To put it on the squad\'s food menu, carry one and use !squad unlock <name>.',
            bot:getName(), IT.name(id)), xi.msg.channel.SYSTEM_3)
    end

    return taken
end

-- items given to a squad mate's body (bots.cpp gift trade, after it closed): the first of an item that can be unlocked
-- unlocks it for the squad and is used up; the rest stay in its bag. The Supplies perk off: all of them stay in its bag
function IT.onBodyGift(bot, info)
    local owner = bodyOwner(bot:getID())
    if owner == nil or type(info) ~= 'table' or type(info.items) ~= 'table' then
        return
    end

    local giver = giverOf(info.from, owner)
    local party = rawget(xi.v2, 'party')
    for _, row in ipairs(info.items) do
        local id = tonumber(row.id)
        if id and IT.why(id) == nil and suppliesOn(bot:getID()) and not IT.unlocked(owner, id) then
            local result = IT.offer(giver, owner, id, function()
                return takeOne(bot, id)
            end)
            if result == 'unlocked' then
                row.qty = (tonumber(row.qty) or 1) - 1
            end
        elseif id and not IT.levelThree() and isGear(id) and party and type(party.gearTaken) == 'function' and
            not GetSquadUnlocks(owner:getID())[id]
        then
            -- gear that changed hands: one is used up and it is the squad's (arrows and the like: the rest stay its own)
            if takeOne(bot, id) then
                row.qty = (tonumber(row.qty) or 1) - 1
                party.gearTaken(giver, owner, bot:getName(), id)
            end
        elseif id and (IT.why(id) == 'food' or IT.why(id) == 'scroll') then
            local okF, used = pcall(foodOrScroll, bot, giver, owner, id, IT.why(id))
            if not okF then
                print('[v2] food or scroll given to a squad mate: ' .. tostring(used))
            elseif used then
                row.qty = (tonumber(row.qty) or 1) - 1
            end
        end
    end

    -- (what was used up is no gift to keep: the next listener, bots_live_inventory.lua, records the rest)
    for i = #info.items, 1, -1 do
        if (tonumber(info.items[i].qty) or 1) <= 0 then
            table.remove(info.items, i)
        end
    end
end

-- -------------------------------------------------------------------- "/p X <item> [Y]" (the owner, 2026-12-12)
-- In party chat, name a bot of your party (a squad mate's body or another bot), then the item:
--   /p Mira echo drops          Mira uses Echo Drops on herself
--   /p Mira catholicon Belan    Mira uses it on Belan ("me" = you)
--   /p Mira psychoanima         an item that only goes on an enemy: on the enemy you have targeted (else Mira's own)
--   /p Mira psychoanima <t>     ... or on the monster you name (the game writes its name for <t>)
--   /p Mira anima               the end of such an item's name is enough; more than one fits: she asks which one
--   /p everyone holy water      each bot of your party with one (or "all", "everybody", "party", "us") uses its own on itself
-- The item: one it carries, or (a squad mate's body with the Supplies perk, levels 1-2) one unlocked for your squad,
-- issued now (squad_recruit_kit.lua K.supplyFor). Its name as the game writes it, or its end ("echo drops" for Flask of
-- Echo Drops, "psychoanima"); an exact name wins over a shorter end ("potion" is Potion, not Hi-Potion). The game's own item
-- use decides the rest: who it may go on (its data: Echo Drops only on oneself), zone, recast.
-- (2026-12-19, Discord blitz and Dation) out of its reach it walks there first, as for an ability you asked for; it says so when it
-- cannot get there, and when the use did not go off (a hit, Paralysis).
IT.USING_ITEM = 28 -- (getCurrentAction)
IT.REQUEST_GAP = 5 -- seconds between two item uses of one bot (as gambits_member.lua M.ITEM_GAP)
IT.REACH       = 10 -- yalms: the item scripts' own limit (an Anima, Mistmelt ...), from middle to middle
IT.STAND       = 8  -- it walks this near
IT.WATCH_SECS  = 15 -- how long a use is watched for its end
-- a "Use item" rule of its own (IT.ruleReach)
IT.RULE_FAR    = 25 -- yalms: it goes to an enemy this near, not to one further off (a pull on its way to camp)
IT.RULE_WALK   = 20 -- seconds it tries to get there ...
IT.RULE_REST   = 30 -- ... and leaves that enemy alone this long when it did not

local function words(text)
    local out = {}
    for w in string.gmatch(string.lower(tostring(text or '')):gsub("'", ''), '%w+') do
        out[#out + 1] = w
    end

    return out
end

local function itemWords(id)
    local item = readOnly(id)
    return item and words((tostring(item:getName() or '')):gsub('_', ' ')) or {}
end

-- 2 = the words are the whole name, 1 = its end, nil = no
local function nameFits(asked, id)
    local name = itemWords(id)
    if #asked == 0 or #asked > #name then
        return nil
    end

    for i = 1, #asked do
        if asked[#asked - i + 1] ~= name[#name - i + 1] then
            return nil
        end
    end

    return #asked == #name and 2 or 1
end

local function carriedSlot(bot, id)
    local ok, items = pcall(function()
        return bot:getItems(xi.inv.INVENTORY)
    end)
    for _, item in ipairs((ok and items) or {}) do
        local okI, have, slot = pcall(function()
            return item:getID(), item:getSlotID()
        end)
        if okI and have == id and slot then
            return slot
        end
    end

    return nil
end

local function say(bot, text)
    if type(BotChat) == 'function' then
        bot:timer(math.random(600, 1200), function(b)
            -- (2026-12-13) an answer to your item request: said with "No squad or bot chatter" on too (bots.lua xi.bots.answer)
            local answer = type(xi.bots) == 'table' and xi.bots.answer or BotChat
            answer(b:getID(), 4, text)
        end)
    end
end

-- the enemy a request is about: the one you have targeted, else the bot's own; nil = none
function IT.requestEnemy(player, bot)
    local mob = player:getCursorTarget() or player:getTarget()
    if not (mob and mob:getObjType() == xi.objType.MOB and mob:isAlive()) then
        local okT, own = pcall(bot.getTarget, bot)
        mob = okT and own or nil
    end

    return mob and mob:getObjType() == xi.objType.MOB and mob:isAlive() and mob or nil
end

IT.nameFits, IT.say = nameFits, say -- (custom/v2/ammo.lua)

-- the items a bot could be asked for: what it carries, what is unlocked for the squad, the Classic medicines and juices
local function candidates(bot, owner)
    local ids, seen = {}, {}
    local function addId(id)
        id = tonumber(id)
        if id and not seen[id] and IT.why(id) == nil then
            seen[id], ids[#ids + 1] = true, id
        end
    end

    local ok, items = pcall(function()
        return bot:getItems(xi.inv.INVENTORY)
    end)
    for _, item in ipairs((ok and items) or {}) do
        local okI, id = pcall(item.getID, item)
        if okI then
            addId(id)
        end
    end

    for _, id in ipairs(owner and IT.list(owner) or {}) do
        addId(id)
    end

    local okU, U = pcall(require, 'modules/custom/lua/squad_item_rule')
    for id in pairs((okU and type(U) == 'table' and U.NAME_OF) or {}) do
        addId(id)
    end

    return ids
end

-- (2026-12-12, the owner) asked while it casts, or right after another item: it waits its turn, and goes before its Gambits
local function queued()
    local Q = rawget(xi.v2, 'requests')
    return type(Q) == 'table' and type(Q.whenFree) == 'function' and Q or nil
end

-- (asked again when it is used: a free one goes back after a while, squad_recruit_kit.lua K.SUPPLY_HOLD)
local function slotFor(b, itemId)
    local at = carriedSlot(b, itemId)
    local kit = rawget(xi, 'recruits') and xi.recruits.kit
    if not at and type(kit) == 'table' and type(kit.supplyFor) == 'function' and kit.supplyFor(b, itemId) then
        at = carriedSlot(b, itemId)
    end

    return at
end

-- is who out of the item's reach? It walks there, by the same marks in its state as for an ability (bots.lua abilityRequest walkTo):
-- its brain leaves it alone meanwhile, and takes it back to its own place afterwards. -> nil in reach, 'far', or 'stay' (told to)
local function walkIn(b, who, queue)
    local st = type(xi.bots.state) == 'function' and xi.bots.state(b:getID()) or nil
    if b:checkDistance(who) <= IT.REACH then
        if st ~= nil and st.requestWalk ~= nil then
            st.requestWalk, st.requestUntil = nil, math.max(st.requestUntil or 0, os.time() + 2) -- (it stands for it)
        end

        return nil
    elseif st ~= nil and st.mode == 'stay' then
        return 'stay'
    end

    if queue and st ~= nil and type(BotFollow) == 'function' then
        if st.resting then
            st.resting = nil
            BotHeal(b:getID(), false)
        end

        st.requestWalk  = os.time() + 3
        st.requestUntil = math.max(st.requestUntil or 0, st.requestWalk)
        BotFollow(b:getID(), who, IT.STAND)
    end

    return 'far'
end

-- (2026-12-19, the owner) the same for a "Use item" rule on an enemy (gambits_member.lua SQUAD_ITEM_REQUEST), asked on every rules
-- pass (2-3 s) while the rule holds: each pass keeps the walk going, and a rule that no longer holds ends it within seconds. Its
-- rules after this one wait while it walks (a cast makes it stand still: it would never get there), those before it go on.
-- It does not go when it was told to stay or a position call placed it, nor after it failed, for a while.
-- -> true: use it now; false: not in reach (now)
function IT.ruleReach(bot, target)
    if target:getObjType() ~= xi.objType.MOB then
        return true -- (itself, a party member: as before)
    end

    local st = type(xi.bots.state) == 'function' and xi.bots.state(bot:getID()) or nil
    local far = bot:checkDistance(target)
    local now, id = os.time(), target:getID()
    if far <= IT.REACH then
        if st ~= nil and st.itemWalk ~= nil then
            st.itemWalk = nil
            walkIn(bot, target, true) -- (ends the walk: it stands for the use)
            BotStop(bot:getID())
        end

        return true
    elseif st == nil or far > IT.RULE_FAR then
        return false
    end

    local call = type(xi.alliance) == 'table' and xi.alliance.call or nil
    for _, key in ipairs(type(call) == 'function' and { 'away', 'spread', 'stack' } or {}) do
        if call(bot, key) ~= nil then
            return false
        end
    end

    local walk = st.itemWalk
    if walk ~= nil and walk.id == id and now < (walk.rest or 0) then
        return false
    elseif walk == nil or walk.id ~= id or walk.rest ~= nil or now - walk.at > 10 then
        walk = { id = id, since = now }
        st.itemWalk = walk
    elseif now - walk.since >= IT.RULE_WALK then
        walk.rest = now + IT.RULE_REST
        return false
    end

    walk.at = now
    if walkIn(bot, target, true) == 'far' then
        st.requestWalk  = now + 5 -- (past the next rules pass)
        st.requestUntil = math.max(st.requestUntil or 0, st.requestWalk)
        -- (the spells of the rules after this one, on this pass only: gambit_char_controller.cpp Cast)
        bot:setLocalVar('GAMBIT_REQUEST_UNTIL', math.max(bot:getLocalVar('GAMBIT_REQUEST_UNTIL') or 0, now + 1))
    else
        st.itemWalk = nil
    end

    return false
end

-- how many of an item it carries; nil = not known
local function countOf(b, itemId)
    local ok, n = pcall(function()
        return b:getItemCount(itemId)
    end)

    return ok and tonumber(n) or nil
end

-- the use has started: one that was stopped leaves the item in the bag, and only the bot's own (absent) client was told
local function watchUse(b, itemId, label, had)
    local till = os.time() + IT.WATCH_SECS
    local function look(c)
        if not c:isAlive() or os.time() >= till then
            return
        elseif c:getCurrentAction() == IT.USING_ITEM then
            c:timer(500, look)
        elseif (countOf(c, itemId) or 0) >= had then
            say(c, label .. ' did not go off, ask me again')
        end
    end

    b:timer(500, look)
end

IT.CANNOT =
{
    far  = "can't get close enough to use %s",
    stay = "you told me to stay, i can't reach it with %s",
}

-- the bot uses the item on target now, or once it is free. -> true when it waits its turn
local function useWhenFree(player, bot, itemId, target, label)
    local Q = queued()
    local queue = Q ~= nil
    -- (who and where are looked up again at every try: both may have changed while it waited)
    local playerId, targetId, onEnemy = player:getID(), target:getID(), target:getObjType() == xi.objType.MOB
    local function use(b)
        local at = slotFor(b, itemId)
        if type(BotUseItem) ~= 'function' or at == nil then
            return false
        end

        local who = nil
        if targetId ~= b:getID() then
            who = not queue and target or onEnemy and Q.mob(b, targetId) or nil
            if who == nil and not onEnemy then
                who = xi.bots.partyMember(playerId, targetId)
            end

            if who == nil then
                return false, 'the target is gone'
            end

            local away = walkIn(b, who, queue)
            if away ~= nil then
                return false, away
            end
        end

        if type(BotStop) == 'function' then
            BotStop(b:getID()) -- (an item is dropped by a step)
        end

        local had = countOf(b, itemId)
        local used, why
        if who == nil then
            used, why = BotUseItem(b:getID(), xi.inv.INVENTORY, at)
        else
            used, why = BotUseItem(b:getID(), xi.inv.INVENTORY, at, who:getID(), who:getTargID())
        end

        -- (true says only that the request was valid: the item state says that it is being used)
        if used == true and (not queue or b:getCurrentAction() == IT.USING_ITEM) then
            b:setLocalVar('GAMBIT_ITEM_AT', os.time())
            if queue and (had or 0) > 0 then
                watchUse(b, itemId, label, had)
            end

            return true
        end

        return false, why
    end

    local function cannot(b, why)
        if IT.CANNOT[why] ~= nil then
            say(b, string.format(IT.CANNOT[why], label))
            return
        end

        say(b, "can't use " .. label .. ' now' .. (why and why ~= '' and (' (' .. tostring(why) .. ')') or ''))
    end

    if not queue then
        local ok, why = use(bot)
        if not ok then
            cannot(bot, why)
        end

        return false
    end

    return Q.whenFree(bot, function(b)
        if os.time() - b:getLocalVar('GAMBIT_ITEM_AT') < IT.REQUEST_GAP then
            return false
        end

        return use(b)
    end, cannot) == true
end

-- (2026-12-16, Discord blitz) "/p everyone <item>", "/p all echo drops": every bot of your party that carries one (or, a squad
-- mate's body, may be issued one by the same rules as "/p Mira <item>") uses its own on itself, in its turn. One line answers
-- for the group: who uses it, and who has none. Only an item that goes on oneself; no target after it
IT.ALL_WORDS = { all = true, everyone = true, everybody = true, every1 = true, party = true, us = true } -- (custom/v2/words.lua W.GROUP when loaded)
IT.LINE_MAX = 150

local function groupWord(word)
    local W = rawget(xi.v2, 'words')
    local list = (type(W) == 'table' and type(W.GROUP) == 'table') and W.GROUP or IT.ALL_WORDS
    return list[word] == true
end

-- "<label>: Mira, Sten (Lina has none)", at most IT.LINE_MAX bytes
local function groupLine(label, users, none)
    local function names(list, room)
        local out = ''
        for i, name in ipairs(list) do
            local more = (i == 1 and '' or ', ') .. name
            if #out + #more > room then
                return out .. ' +' .. (#list - i + 1)
            end

            out = out .. more
        end

        return out
    end

    local line
    if #users == 0 then
        line = 'none of us has ' .. label
    else
        line = label .. ': ' .. names(users, 70)
        if #none > 0 then
            line = line .. ' (' .. names(none, 50) .. (#none == 1 and ' has none)' or ' have none)')
        end
    end

    return line:sub(1, IT.LINE_MAX)
end

local function groupRequest(player, w, least)
    local bots = {}
    -- (alliances) the members the line reaches (alliance_calls.lua C.party); nil outside such a line
    local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or nil
    for _, member in pairs(calls ~= nil and calls.party(player, 'act') or player:getPartyWithTrusts() or {}) do
        if member:getZoneID() == player:getZoneID() and member:getObjType() == xi.objType.PC and type(BotIsBot) == 'function' and
            BotIsBot(member:getID()) and member:isAlive()
        then
            bots[#bots + 1] = member
        end
    end

    if #bots == 0 then
        return false
    end

    -- the item: the longest fitting words to the end of the line (an exact name first), from what any of them could be asked for
    local list, seen = {}, {}
    for _, bot in ipairs(bots) do
        for _, id in ipairs(candidates(bot, bodyOwner(bot:getID()) or player)) do
            if not seen[id] then
                seen[id], list[#list + 1] = true, id
            end
        end
    end

    local asked = { (table.unpack or unpack)(w, 2) }
    if #asked < least then
        return false
    end

    local exact, ends = {}, {}
    for _, id in ipairs(list) do
        local f = nameFits(asked, id)
        if f == 2 then
            exact[#exact + 1] = id
        elseif f == 1 then
            ends[#ends + 1] = id
        end
    end

    local fits = #exact > 0 and exact or ends
    if #fits == 0 then
        return false
    end

    local speaker = bots[1]
    if #fits > 1 then
        local names = {}
        for i = 1, math.min(3, #fits) do
            names[#names + 1] = IT.name(fits[i])
        end

        say(speaker, 'which one? ' .. table.concat(names, ', '))
        return true
    end

    local itemId = fits[1]
    local label = IT.name(itemId)
    if not IT.targets(itemId, 'self') then
        say(speaker, label .. ' is not for each of us: ask one of us by name')
        return true
    end

    local users, none = {}, {}
    for _, bot in ipairs(bots) do
        if slotFor(bot, itemId) then
            useWhenFree(player, bot, itemId, bot, label)
            users[#users + 1] = bot:getName()
            speaker = #users == 1 and bot or speaker
        else
            none[#none + 1] = bot:getName()
        end
    end

    say(speaker, groupLine(label, users, none))
    return true
end

-- the monster the words after an item name: what you target for a <t> the game left as it was, else one that fights your party
-- (custom/v2/words.lua W.foe: its name, or a word of it); nil = none
local TARGET_WORDS = { t = true, bt = true, it = true, target = true }
local function foeNamed(player, bot, rest)
    if #rest == 1 and TARGET_WORDS[rest[1]] then
        return IT.requestEnemy(player, bot)
    end

    local W = rawget(xi.v2, 'words')
    if type(W) ~= 'table' or type(W.foe) ~= 'function' then
        return nil
    end

    local ok, mob = pcall(W.foe, player, { bot }, table.concat(rest, ' '))
    return ok and mob or nil
end

local function enemyOnly(id)
    return IT.targets(id, 'enemy') and not IT.targets(id, 'self')
end

-- "anima" for Psychoanima: the end of the last word of an item that only goes on an enemy (no word for a spell or an ability)
local function tailFits(asked, id)
    local name = itemWords(id)
    local last = name[#name] or ''
    return #asked == 1 and #asked[1] >= 4 and #last > #asked[1] and last:sub(-#asked[1]) == asked[1] and enemyOnly(id) and 1 or nil
end

-- -> true when the line was an item request (handled or answered); false: not one, the line goes on
-- least: only an item named with at least that many words (bots.lua asks with 2 before it looks for a spell: "sleep bolt" is
-- no Sleep, "holy water" no Holy); nil = any
function IT.partyRequest(player, text, least)
    least = least or 1
    local w = words(text)
    if #w < 2 or #w > 8 then
        return false
    end

    if groupWord(w[1]) then
        return groupRequest(player, w, least)
    end

    -- (alliances, 2026-12-13) with an alliance formed: its members (alliance_calls.lua says whom the line can name)
    local calls = xi.alliance ~= nil and type(xi.alliance.calls) == 'table' and xi.alliance.calls or nil
    local people, bot = {}, nil
    for _, member in pairs(calls ~= nil and calls.party(player, 'on') or player:getPartyWithTrusts() or {}) do
        if member:getZoneID() == player:getZoneID() then
            people[string.lower(member:getName())] = member
        end
    end

    bot = people[w[1]]
    if not (bot and bot:getObjType() == xi.objType.PC and type(BotIsBot) == 'function' and BotIsBot(bot:getID())) then
        return false
    end

    -- the item (the longest fitting words, an exact name first), then an optional target: a party member, "me" or a monster
    local owner = bodyOwner(bot:getID()) or player
    local list = candidates(bot, owner)
    local itemId, target, fits = nil, nil, {}
    local all = { (table.unpack or unpack)(w, 2) }
    local unknown = nil -- an item for an enemy, named with words after it that are nobody here
    local function search(n, fitting)
        local asked = { (table.unpack or unpack)(w, 2, 1 + n) }
        local rest = { (table.unpack or unpack)(w, 2 + n) }
        local exact, ends = {}, {}
        for _, id in ipairs(list) do
            local f = fitting(asked, id)
            if f == 2 then
                exact[#exact + 1] = id
            elseif f == 1 then
                ends[#ends + 1] = id
            end
        end

        local found = #exact > 0 and exact or ends
        if #found == 0 then
            return false
        end

        local who = nil
        if #rest == 1 then
            who = (rest[1] == 'me' or rest[1] == 'myself') and player or people[rest[1]]
        end

        if #rest > 0 and who == nil then
            who = foeNamed(player, bot, rest)
            if who == nil and not (#rest == 1 and TARGET_WORDS[rest[1]] and enemyOnly(found[1])) then
                if enemyOnly(found[1]) then
                    unknown = unknown or { id = found[1], said = table.concat(rest, ' ') }
                end

                return false
            end
        end

        itemId, target, fits = found[1], who, found
        return true
    end

    for n = #w - 1, least, -1 do
        if search(n, nameFits) then
            break
        end
    end

    if itemId == nil then
        -- (2026-12-12, the owner) ammunition: one shot with it ("/p Mira sleep bolt", custom/v2/ammo.lua)
        local AM = rawget(xi.v2, 'ammo')
        if type(AM) == 'table' and #all >= least and AM.partyRequest(player, bot, all) == true then
            return true
        elseif least > 1 then
            return false -- (asked again after the spells)
        elseif not search(1, tailFits) then
            if unknown ~= nil and bot:isAlive() then
                say(bot, string.format('no "%s" here to use %s on: target it and ask again', unknown.said, IT.name(unknown.id)))
            end

            return unknown ~= nil
        end
    end

    if not bot:isAlive() then
        return true
    end

    if #fits > 1 then
        local names = {}
        for i = 1, math.min(3, #fits) do
            names[#names + 1] = IT.name(fits[i])
        end

        say(bot, 'which one? ' .. table.concat(names, ', '))
        return true
    end

    local label = IT.name(itemId)
    -- who it goes on: the named one; else itself, or the enemy for an item that only goes on one
    if target == nil or target:getID() == bot:getID() then
        if not IT.targets(itemId, 'self') and IT.targets(itemId, 'enemy') then
            local mob = IT.requestEnemy(player, bot)
            if not mob then
                say(bot, 'no enemy to use ' .. label .. ' on')
                return true
            end

            target = mob
        elseif not IT.targets(itemId, 'self') then
            say(bot, label .. ' does not go on myself')
            return true
        else
            target = bot
        end
    elseif target:getObjType() == xi.objType.MOB then
        if not IT.targets(itemId, 'enemy') then
            say(bot, label .. ' does not go on an enemy')
            return true
        end
    elseif not IT.targets(itemId, 'party') then
        say(bot, label .. ' only works on ' .. (IT.targets(itemId, 'enemy') and 'an enemy' or 'myself'))
        return true
    end

    if not queued() and os.time() - bot:getLocalVar('GAMBIT_ITEM_AT') < IT.REQUEST_GAP then
        say(bot, 'one moment')
        return true
    end

    local slot = slotFor(bot, itemId)

    if not slot then
        local hint = ''
        if bodyOwner(bot:getID()) then
            local kit = rawget(xi, 'recruits') and xi.recruits.kit
            if IT.levelThree() then
                hint = ' (give me one: a trade or the Bag window)'
            elseif not IT.unlocked(owner, itemId) then
                hint = ' (trade me one or use !squad unlock to unlock it)'
            elseif IT.isRare(itemId) and type(kit) == 'table' and type(kit.rareSpent) == 'function' and kit.rareSpent(bot, itemId) then
                -- (2026-12-12, the owner) a Rare one: one use, then none until a town; say so
                hint = ' (one of a kind: used already, I get a new one in a town)'
            elseif type(kit) == 'table' and (tonumber(bot:getFreeSlotsCount()) or 0) < 1 then
                hint = ' (my bag is full)'
            end
        end
        say(bot, 'I have no ' .. label .. hint)
        return true
    end

    if useWhenFree(player, bot, itemId, target, label) then
        say(bot, label .. ', right after this')
    elseif (bot:getLocalVar('GAMBIT_REQUEST_UNTIL') or 0) > os.time() and target:getID() ~= bot:getID() and bot:checkDistance(target) > IT.REACH then
        local st = type(xi.bots.state) == 'function' and xi.bots.state(bot:getID()) or nil
        if st ~= nil and st.mode ~= 'stay' then
            say(bot, label .. ', on my way')
        end
    end

    return true
end

-- -------------------------------------------------------------------- "!squad unlock <item>" (the owner, 2026-12-12)
-- A squad mate's body is a character: the game's trade window never offers it an Ex item (Daedalus Wing, Catholicon).
-- The unlock uses the item up anyway, so it is taken from YOUR bag instead:
--   !squad unlock                  what is unlocked for your squad
--   !squad unlock <name | id>      one of it from your bag is used up, the item is unlocked for the whole squad
-- The name as in a /p request: the game's name or its end ("daedalus wing", "echo drops"), an exact name first.
local function tell(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

-- (2026-12-15, Discord idontwannaknow) "!squad unlock <food>": one from your bag goes on the squad's food menu, as a food
-- traded to a squad mate (squad_meals.lua giveFood: taken only when it is added). Levels 1-2 only (IT.command stops at
-- level 3 first). No Supplies perk asked: the menu is the squad's, a Classic trade asks none either; the perk only says
-- whether a New mate is fed from it. -> true when told something
function IT.foodCommand(player, id)
    local okF, food = pcall(require, 'modules/custom/lua/squad_food')
    local meals = okF and type(food) == 'table' and food.meals or nil
    if meals == nil then
        local okM, M = pcall(require, 'modules/custom/lua/squad_meals')
        meals = okM and type(M) == 'table' and M or nil
    end

    if type(food) ~= 'table' or meals == nil or type(meals.giveFood) ~= 'function' then
        return false
    end

    local slot = carriedSlot(player, id)
    if slot == nil then
        tell(player, string.format('%s is a food: it goes on the squad\'s food menu. Trade one to a squad mate, or carry one and use !squad unlock <name>.',
            IT.name(id)))
        return true
    end

    local ok, done = pcall(meals.giveFood, player, player, { itemId = id, slot = slot }, food, function(event, vars)
        local name = (type(vars) == 'table' and vars.item) or IT.name(id)
        if event == 'alreadyhave' then
            tell(player, string.format('%s is already on your squad\'s food menu.', name))
        elseif event == 'failed' then
            tell(player, string.format('%s could not be taken from your inventory: nothing added.', name))
        end
    end)
    if not ok then
        print('[v2] !squad unlock of a food: ' .. tostring(done))
    end

    return ok and done == true
end

function IT.command(player, args)
    local asked = {}
    for _, a in ipairs(args or {}) do
        if a ~= nil and tostring(a) ~= '' then
            for _, w in ipairs(words(a)) do
                asked[#asked + 1] = w
            end
        end
    end

    if IT.levelThree() then
        tell(player, 'At this level nothing is unlocked: a squad mate uses what its own bag holds. Trade it the item, or move it with the Bag window or Trove (Rare and Ex items too).')
        return
    end

    if #asked == 0 then
        local names = {}
        for _, id in ipairs(IT.list(player)) do
            names[#names + 1] = IT.name(id)
        end

        tell(player, string.format('Unlocked for your squad (%d): %s', #names, #names > 0 and table.concat(names, ', ') or 'nothing yet'))
        tell(player, 'Unlock one: !squad unlock <item> (one from your bag is used up; Ex items too). Or trade one to a squad mate.')
        return
    end

    -- the item: an id, or a name among what you carry (an exact name first)
    local id = (#asked == 1 and tonumber(asked[1])) or nil
    if id == nil then
        local ok, items = pcall(function()
            return player:getItems(xi.inv.INVENTORY)
        end)
        local exact, ends, seen = {}, {}, {}
        for _, item in ipairs((ok and items) or {}) do
            local okI, have = pcall(item.getID, item)
            if okI and have and not seen[have] then
                seen[have] = true
                local f = nameFits(asked, have)
                if f == 2 then
                    exact[#exact + 1] = have
                elseif f == 1 then
                    ends[#ends + 1] = have
                end
            end
        end

        local fits = #exact > 0 and exact or ends
        if #fits > 1 then
            local names = {}
            for i = 1, math.min(4, #fits) do
                names[#names + 1] = IT.name(fits[i])
            end

            tell(player, 'Which one? ' .. table.concat(names, ', '))
            return
        end

        id = fits[1]
        if id == nil then
            -- (2026-12-15) a food is added the same way: one must be in your bag
            tell(player, string.format('You carry nothing called "%s": carry one to unlock it (a food too), or trade one to a squad mate.',
                table.concat(asked, ' ')))
            return
        end
    end

    local why = IT.why(id)
    if why == 'food' and IT.foodCommand(player, id) then
        return
    elseif why then
        tell(player, string.format('%s %s.', IT.name(id), IT.WHY_TEXT[why] or 'cannot be unlocked'))
        return
    end

    if IT.unlocked(player, id) then
        tell(player, string.format('%s is already unlocked for your squad.', IT.name(id)))
        return
    end

    local okH, has = pcall(player.hasItem, player, id, xi.inv.INVENTORY)
    if not (okH and has) then
        tell(player, string.format('You do not have %s in your inventory.', IT.name(id)))
        return
    end

    local result = IT.offer(player, player, id, function()
        local okD, done = pcall(player.delItem, player, id, 1, xi.inv.INVENTORY)
        return okD and done == true
    end)
    if result == nil then
        tell(player, string.format('%s could not be taken from your inventory: nothing unlocked.', IT.name(id)))
    end
end

if type(rawget(xi, 'bots')) == 'table' and not IT._giftWrapped then
    IT._giftWrapped = true
    -- Exclusive pieces are greyed out before the trade reaches onTradeOffer.
    -- Show the owner the alternate path once per zone. Opening a trade gives nothing.
    local request = xi.bots.onTradeRequest
    xi.bots.onTradeRequest = function(bot, info, ...)
        pcall(function()
            local owner = bodyOwner(bot:getID())
            if owner and info and info.id == owner:getID() and owner:getLocalVar('SquadAFHint') == 0 then
                if IT.levelThree() then
                    tell(owner, 'For greyed-out artifact gear use the Bag window, or Rewards for eligible quest copies.')
                else
                    tell(owner, 'Greyed-out artifact gear? Cancel trade. In Squads, open Gear, pick a slot and press Give AF. Or use !squad give <item name>.')
                end

                owner:setLocalVar('SquadAFHint', 1)
            end
        end)

        if type(request) == 'function' then
            return request(bot, info, ...)
        end
    end

    xi.bots.onTradeOffer = function(bot, info)
        -- The recipient still has its pre-trade inventory at this point.
        if type(xi.bots.onPearlOffer) == 'function' then
            pcall(xi.bots.onPearlOffer, bot, info)
        end

        local ok, slots = pcall(IT.onTradeOffer, bot, info)
        if not ok then
            print('[v2] gear offered to a squad mate: ' .. tostring(slots))
        end

        return ok and slots or {}
    end

    local base = xi.bots.onGift
    xi.bots.onGift = function(bot, info, ...)
        pcall(IT.onBodyGift, bot, info)
        if type(base) == 'function' then
            return base(bot, info, ...)
        end
    end
end

-- (2026-12-12) the ammunition of a squad mate's body
local okAmmo, whyAmmo = pcall(require, 'modules/custom/v2/ammo')
if not okAmmo then
    print('[v2] error: custom/v2/ammo.lua could not be loaded: ' .. tostring(whyAmmo))
end

return IT
