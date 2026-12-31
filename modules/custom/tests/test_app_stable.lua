-- From the server root, run luajit modules/custom/tests/test_app_stable.lua.
-- Loads the real raising Lua. Files, inventory, clock and character are in memory.
local overrides, files = {}, {}
package.loaded['modules/module_utils'] = true
package.loaded['scripts/globals/rental_chocobo'] = true
Module =
{
    new = function()
        return
        {
            addOverride = function(_, path, fn)
                overrides[path] = fn
            end,
        }
    end,
}
super = function()
    return nil
end

local now = 1800000000
GetSystemTime = function()
    return now
end

GetZone = function(zone)
    assert(zone)
    return
    {
        getWeather = function()
            return xi.weather.SUNSHINE
        end,
    }
end

math.randomInt = function(low)
    return low
end

function set(values)
    local keys = {}
    for _, value in ipairs(values) do
        keys[value] = true
    end

    return keys
end

utils =
{
    clamp = function(value, low, high)
        return math.min(high, math.max(low, value))
    end,

    unused = super,
    getDebugPlayerPrinter = function()
        return super
    end,

    mask =
    {
        getBit = function(word, n)
            return bit.band(word, bit.lshift(1, n)) ~= 0
        end,

        setBit = function(word, n, on)
            local mask = bit.lshift(1, n)
            return on and bit.bor(word, mask) or bit.band(word, bit.bnot(mask))
        end,
    },
}
xi =
{
    commands = {},
    module =
    {
        registerCommand = function(name, command)
            xi.commands[name] = command
        end,
    },
    msg = { channel = { SYSTEM_3 = 29 } },
    settings = { main = { ENABLE_CHOCOBO_RAISING = true } },
    mod = { CHOCOBO_CARE_ENERGY = 1 },
    quest = { id = { jeuno = { SAVE_MY_SON = 1 } } },
    questLog = { JEUNO = 1 },
    objType = { PC = 1 },
    inv = { INVENTORY = 0 },
}
for _, filename in ipairs({ 'zone.codegen', 'status.codegen', 'weather.codegen', 'key_item.codegen', 'item', 'race', 'chocobo_raising', 'chocobo_racing' }) do
    dofile(string.format('scripts/enum/%s.lua', filename))
end

local function boot()
    dofile('modules/custom/lua/app_stable.lua')
    xi.appStable.SHEET_PATH = 'sheet'
    xi.appStable.WISHES_PATH = 'wishes'
end

boot()
local raising = xi.chocoboRaising
local helpers = require('scripts/tests/systems/chocobo_raising/helpers')
local player = { vars = {}, food = 3, saves = 0, gifts = 0, bird = helpers.newState() }
local greens = xi.item.BUNCH_OF_GYSAHL_GREENS
local born = now
player.bird.created = born
player.bird.location = 1
player.bird.held_item = 0
player.bird.walk_progress = 0
player.bird.sex = 0
player.bird.color = 0

function player:getID()
    return 17
end

function player:getName()
    return self.name or 'Rider'
end

function player:getObjType()
    return xi.objType.PC
end

function player:getStatus()
    return xi.status.NORMAL
end

function player:getMod()
    return self.silks or 0
end

function player:isInEvent()
    return self.busy
end

function player:isEngaged()
    return false
end

function player:hasPreventActionEffect()
    return false
end

function player:isJailed()
    return false
end

function player:isDead()
    return false
end

function player:getCharVar(key)
    return self.vars[key] or 0
end

function player:setCharVar(key, value)
    self.vars[key] = value
end

function player:getLocalVar()
    return 0
end

function player:hasKeyItem()
    return false
end

function player:hasItem()
    return false
end

function player:getGil()
    return self.gil or 5000
end

function player:getFieldChocobo()
    return self.mount
end

function player:getChocoboUserData()
    return { flags = 0 }
end

function player:hasCompletedQuest()
    return false
end

function player:getFreeSlotsCount()
    return self.room or 1
end

function player:getChocoboRaisingInfo()
    if not self.bird then
        return nil
    end

    local copy = {}
    for key, value in pairs(self.bird) do
        copy[key] = value
    end

    return copy
end

function player:setChocoboRaisingInfo(bird)
    if self.saveFails then
        return false
    end

    self.saves = self.saves + 1
    self.bird = bird
    return true
end

function player:getItems(container)
    assert(container == xi.inv.INVENTORY)
    local items = self.food > 0 and
    {
        {
            getID = function()
                return greens
            end,

            getSlotID = function()
                return 1
            end,

            getName = function()
                return 'gysahl_greens'
            end,

            getQuantity = function()
                return self.food
            end,
        },
        {
            getID = function()
                return xi.item.LETHE_POTAGE
            end,

            getSlotID = function()
                return 2
            end,

            getQuantity = function()
                return 1
            end,
        },
    } or {}

    if self.moreFood then
        table.insert(items,
        {
            getID = function()
                return xi.item.ZEGHAM_CARROT
            end,

            getSlotID = function()
                return 3
            end,

            getName = function()
                return 'zegham_carrot'
            end,

            getQuantity = function()
                return 4
            end,
        })
    end

    return items
end

function player:delItemAt(id, qty, where, slot)
    if slot == 3 and self.lockedCarrot then
        return false
    end

    assert(id == greens and qty <= self.food and where == xi.inv.INVENTORY and slot == 1)
    if self.locked then
        return false
    end

    self.food = self.food - qty
    return true
end

function player:addItem(item)
    if item.id == greens then
        self.food = self.food + (item.quantity or 1)
    else
        self.gifts = self.gifts + 1
    end

    return true
end

GetPlayerByID = function(id)
    return id == 17 and player or nil
end

local writes = 0
io.open = function(path, mode)
    assert(path == 'sheet' or path == 'wishes')
    if mode == 'rb' and not files[path] then
        return nil
    end

    return
    {
        read = function()
            return files[path]
        end,

        write = function(_, data)
            writes = writes + 1
            files[path] = data
            return true
        end,

        lines = function()
            return files[path]:gmatch('([^\n]+)\n')
        end,

        close = function()
            return true
        end,
    }
end

local checks = 0
local function check(value, why)
    assert(value, why)
    checks = checks + 1
end

local serial = 1799999999993
local function send(expected, action, arg, slot, days, created)
    serial = serial + 1
    local wish =
    {
        id = serial, char = 17, created = created or born, action = action,
        arg = arg or 0, slot = slot or 0, days = days or 0,
    }
    local ok, text = xi.appStable.deliver(player, wish)
    check(ok == expected, string.format('%s: %s', action, tostring(text)))
    check(not text or not text:find('Visit interrupted'), text)
    check(xi.appStable.deliver(player, wish) == nil, 'Repeated wish was applied')
    return text
end

send(false, 'feed', greens)
send(false, 'walk', 1)
send(false, 'plan', 3, 1, 7)
send(false, 'report')
send(true, 'watch')
check(player.bird.energy == 100 and player.saves == 0, 'Egg watch spent energy')
now = now + 4 * raising.dayLength
send(false, 'watch')
check(player.bird.stage == raising.stage.EGG, 'Care consumed the report')
local note = send(true, 'report')
check(note:find('Day 1 to 5') and player.bird.stage == raising.stage.CHICK, note)
send(false, 'report')
send(false, 'feed', greens)
send(false, 'plan', 2, 4, 3)
send(false, 'plan', 2, 0, 8)
send(false, 'plan', 4, 0, 3)
send(true, 'plan', 2, 1, 3)
check(player.bird.care_plan == 0x30327070 and player.bird.locked_plan == 0, 'Wrong schedule')
player.bird.hunger = 0
send(false, 'feed', greens, nil, nil, born - 1)
send(false, 'feed', xi.item.LETHE_POTAGE)
player.locked = true
send(false, 'feed', greens)
player.locked = false
player.saveFails = true
send(false, 'feed', greens)
player.saveFails = false
check(player.food == 3 and player.bird.hunger == 0, 'Food was lost')
send(true, 'feed', greens)
check(player.food == 2 and player.bird.hunger == 104, 'Expected one real serving')
player.bird.conditions = bit.lshift(1, raising.conditions.SLEEPING)
send(false, 'walk', 1)
send(false, 'feed', greens)
player.bird.conditions = bit.lshift(1, raising.conditions.RUN_AWAY)
send(false, 'watch')
player.bird.conditions = 0
player.bird.energy = 29
send(false, 'walk', 1)
player.silks = 10
send(true, 'walk', 1)
check(player.bird.energy == 7 and player.bird.walk_progress ~= 0, 'Walk rules or energy discount changed')
player.bird.held_item = xi.item.CHUNK_OF_ADAMAN_ORE
player.room = 0
send(false, 'watch')
check(player.gifts == 0 and player.bird.energy == 7, 'No room should not charge')
player.room = 1
send(true, 'watch')
check(player.gifts == 1 and player.bird.held_item == 0, 'Lost or duplicated gift')
player.busy = true
send(false, 'watch')
player.busy = false
player:setCharVar('COOP_GUEST', 1)
send(nil, 'watch')
player:setCharVar('COOP_GUEST', 0)
player:setCharVar('[HC]Dead', 1)
send(false, 'watch')
player:setCharVar('[HC]Dead', 0)
player:setCharVar('[HC]Mode', 6)
send(false, 'watch')
player:setCharVar('[HC]Plus', 1)
send(true, 'plan', 0, 3, 1)
xi.settings.main.ENABLE_CHOCOBO_RAISING = false
send(false, 'report')
xi.settings.main.ENABLE_CHOCOBO_RAISING = true
player:setCharVar('[Bot]Started', 1)
send(nil, 'watch')
player:setCharVar('[Bot]Started', 0)
player.bird.stage = raising.stage.ADULT_1
player:setCharVar(raising.whistleQuestVar, raising.whistle.prog.SEARCH)
send(false, 'walk', 3)
player:setCharVar(raising.whistleQuestVar, 0)
player.bird.stage = raising.stage.ADULT_4
send(false, 'plan', 0, 0, 1)
player.bird.stage = raising.stage.CHICK
send(false, 'watch', 0, 2, 3)
send(false, 'walk', 4)
send(false, 'retire')
local desk = require('modules/custom/lua/stable_trainer')
local pair = greens + greens * 65536
local beforeMeal = player.food
local beforeHunger = player.bird.hunger
player.bird.hunger = 0
player.moreFood = true
local mixture = greens + xi.item.ZEGHAM_CARROT * 65536
local guard = desk.view(player, player.bird).view
send(false, 'meal', mixture, 0, guard)
check(player.food == beforeMeal, 'A meal without refund room used greens')
player.room = 2
player.lockedCarrot = true
guard = desk.view(player, player.bird).view
send(false, 'meal', mixture, 0, guard)
check(player.food == beforeMeal and player.bird.hunger == 0, 'Later debit failure lost the first stack')
player.room = 1
player.moreFood = false
player.lockedCarrot = false
player.bird.hunger = 160
local view = desk.view(player, player.bird).view
send(false, 'meal', pair, 0, view)
send(false, 'forcemeal', pair, greens, view)
check(player.food == beforeMeal and player.bird.hunger == 160, 'Unconfirmed overfeeding spent food')
player.saveFails = true
send(false, 'forcemeal', pair, 0, view)
player.saveFails = false
check(player.food == beforeMeal and player.bird.hunger == 160, 'Failed save consumed a meal')
send(true, 'forcemeal', pair, 0, view)
check(player.food == 0 and utils.mask.getBit(player.bird.conditions, raising.forcedFeedFlag), 'Forcing a full serving failed')
player.food = beforeMeal
player.bird.hunger = 0
player.bird.conditions = 0
view = desk.view(player, player.bird).view
send(true, 'meal', pair, 0, view)
check(player.food == 0 and player.bird.hunger == 208, 'Repeat meal lost food or hunger')
player.food = beforeMeal
player.bird.hunger = beforeHunger

local function tick(login)
    if login then
        overrides['xi.player.onGameIn'](player, false, false)
    end

    now = now + 2
    xi.appStable.tick()
end

tick(true)
check(files.sheet:find('V|1\nC|17|Rider|') and files.sheet:find('F|17|4545|2|Gysahl Greens\nX|17|'), files.sheet)
now = now + 16
tick()
check(writes == 1, 'Rewrote unchanged data')
check(files.sheet:find('X|17|shop|4545|67|99|Gysahl Greens', 1, true), 'Missing paired supply quote')
local oldStage = player.bird.stage
player.bird.stage = raising.stage.ADULT_1
player.bird.appearance = 7
now = now + 16
tick()
check(files.sheet:find('X|17|progress|7|', 1, true), 'Missing appearance in paired stable')
player.bird.stage = oldStage
player.bird.appearance = 0
now = now + 16
tick()
check(files.sheet:find('X|17|progress|0|', 1, true), 'Stale appearance in paired stable')
files.wishes = '1800000000123|17|1800000000|feed|4545|0|0'
tick()
check(player.food == 2, 'Unfinished wish')
local oldWish = files.wishes
files.wishes = '1800000000121|17|1800000000|feed|4545|0|0|1\n'
tick()
check(player.food == 2 and files.sheet:find('raising day has changed'), 'A stale day used food')
files.wishes = '1800000000122|17|1800000000|feed|4545|0|0|5|123\n'
tick()
check(player.food == 2 and not files.sheet:find('1800000000122'), 'A malformed wish was applied')
files.wishes = string.format('%s|5', oldWish)
files.wishes = string.format('%s\n', files.wishes)
tick()
check(files.sheet:find('D|1800000000123|17|1|') and files.sheet:find('X|17|guard|'), files.sheet)
check(player.food == 1, 'Wish did not reach inventory')
local saved = files.sheet
boot()
tick(true)
check(player.food == 1 and files.sheet == saved, 'Restart lost the sheet or replayed a wish')
files.sheet = 'V|1\n'
boot()
tick(true)
check(player.food == 1 and files.sheet:find('D|1800000000123|17|0|'), 'Truncated sheet replayed a wish')
player.bird = nil
now = now + 16
tick()
check(files.sheet:find('|1|0|0|0|86400|0|||') and files.sheet:find('F|17|4545|1|'), files.sheet)
player.name = 'Newrider'
tick(true)
check(not files.sheet:find('D|') and files.sheet:find('C|17|Newrider|'), 'Results followed a renamed character')
local old = files.sheet:match('(C|17|[^\n]*)')
files.wishes = ''
files.sheet = string.format('V|1\n%s\nD|1|99|1|old visit|1\nE|3\n', (old:gsub('C|17|', 'C|99|')))
boot()
tick(true)
check(not files.sheet:find('C|99|') and not files.sheet:find('D|'), 'A reused name retained an old character')

-- Command exchanges use real player state. No phone receipt may be issued.
local sent = {}
function player:printToPlayer(line, channel)
    assert(channel == 29 and #line <= 148 and line:match('^xist|'))
    table.insert(sent, line)
end

local command = xi.commands.xistable
check(command.cmdprops.permission == 0, 'Not accessible to ordinary players')
local function ask(status, verb, ...)
    now = now + 2
    sent = {}
    command.onTrigger(player, verb, ...)
    local token = assert(sent[1]:match('^xist|s|(%d+)|'), sent[1])
    local finish = string.format('xist|e|%s|%d|%d|', token, #sent - 2, status)
    check(sent[#sent]:find(finish, 1, true), sent[#sent])
    return token
end

local token = ask(2, 'show', '7')
check(not table.concat(sent):find('|shop|'), 'Paired supply prices appeared in an add-on exchange')
check(#sent > 2 and sent[1]:match('|0|0|0|86400|0|||') and sent[1]:match('|7$'), sent[1])
player.bird = helpers.newState()
player.bird.location = 1
player.bird.created = now
player.bird.held_item = 0
player.bird.walk_progress = 0
player.moreFood = true
player.food = 3
token = ask(0, 'watch', token, '0', '0', '0', '8')
check(#sent > 4 and sent[2]:match('^xist|f|') and sent[3]:match('^xist|f|'), 'Missing foods')
command.onTrigger(player, 'show', '10')
check(sent[#sent]:match('^xist|err|10|'), 'Rapid requests should be throttled')
token = ask(1, 'watch', token, '0', '0', '0', '11')
token = ask(0, 'feed', token, '4545', '0', '0', '12')
now = now + 4 * raising.dayLength
token = ask(0, 'report', token, '0', '0', '0', '13')
token = ask(1, 'report', token, '0', '0', '0', '14')
check(player.bird.stage == raising.stage.CHICK, 'Missing report')
token = ask(1, 'walk', token, '1', '0', '0', '15')
token = ask(1, 'plan', token, '2', '3', '3', '16')
check(bit.band(player.bird.care_plan, 255) == 50, 'Schedule not applied')
player.bird.hunger = 0
token = ask(0, 'feed', token, '4545', '0', '0', '17')
player.food = 2
token = ask(0, 'feed', token, '4545', '0', '0', '18')
local used = token
ask(1, 'feed', used, '4545', '0', '0', '19')
token = ask(0, 'feed', used, '4545', '0', '0', '20')
check(player.food == 1 and player.bird.hunger == 104, 'Replayed add-on request')
tick()
check(files.sheet:find('|1800000000123|1|') and files.sheet:find('|104|') and not files.sheet:find('D|'), 'Changed app receipts')
token = ask(0, 'feed', token, '4545.0', '0', '0', '21')
token = ask(0, 'feed', token, '4545', '0', '0', '22', 'extra')
overrides['xi.player.onGameIn'](player, false, true)
ask(0, 'feed', token, '4545', '0', '0', '23')
check(player.food == 1, 'Invalid request used food')
player:setCharVar('COOP_GUEST', 1)
now = now + 2
sent = {}
command.onTrigger(player, 'show', '24')
check(#sent == 1 and sent[1]:match('^xist|err|24|'), 'A guest received data')
player:setCharVar('COOP_GUEST', 0)
xi.settings.main.ENABLE_CHOCOBO_RAISING = false
ask(2, 'show', '25')
check(#sent == 2 and sent[1]:find('|0|0|0|0|86400|0|||'), 'Disabled stable leaked a bird')
xi.settings.main.ENABLE_CHOCOBO_RAISING = true
player.bird.first_name = 'Abcdefghijklmno'
player.bird.last_name = 'Abcdefghijklmno'
player.bird.care_plan = 0x70707070
player.bird.conditions = 0x7FFF0000
token = ask(2, 'show', '999999999')
check(sent[1]:match('|999999999$') and not sent[1]:find('Abcdefghijklmno|Abcdefghijklmno'), 'Header cut off the request number')
now = now + 301
ask(0, 'watch', token, '0', '0', '0', '26')

-- The counter reads a private in-memory simulator flag here. Never open a
-- player's kit or edit the real rates to test availability or wrong prices.
local shop = require('modules/custom/lua/stable_supply')
local originalPaths = package.loaded['modules/custom/lua/kit_paths']
local originalWorld = xi.craftzilla
local originalOpen = io.open
local rate = 1
local simulator = true
package.loaded['modules/custom/lua/kit_paths'] = { kit = 'stable_fixture/' }
xi.craftzilla =
{
    worldOf = function()
        return { ah = true, ahRate = rate }
    end,
}

io.open = function(path, mode)
    assert(path == 'stable_fixture/rates.json' and mode == 'r')
    return
    {
        read = function(_, format)
            assert(format == '*a')
            return string.format('{"ah_sim": %s}', tostring(simulator))
        end,

        close = super,
    }
end

local carrot = xi.item.ZEGHAM_CARROT
local counter = { gil = 20000, amount = 0, mode = 0 }
function counter:getCharVar(var)
    assert(var == '[HC]Mode')
    return self.mode
end

function counter:getFreeSlotsCount()
    return 1
end

function counter:getGil()
    return self.gil
end

function counter:delGil(amount)
    assert(amount <= self.gil)
    self.gil = self.gil - amount
    return true
end

function counter:addGil(amount)
    self.gil = self.gil + amount
end

function counter:addItem(entry)
    assert(entry.id == carrot and entry.quantity == 2)
    if self.fail then
        return false
    end

    self.amount = self.amount + entry.quantity
    return true
end

local quote = table.concat(shop.lines(counter), '\n')
local price = tonumber(quote:match(string.format('auction|%d|(%%d+)|', carrot)))
check(price == 3237, quote)
local order = price * 100 + 2
check(not shop.buy(counter, carrot, price * 100 + 13), 'Bought more than a stack')
counter.fail = true
check(not shop.buy(counter, carrot, order) and counter.gil == 20000, 'Failed delivery kept gil')
counter.fail = false
check(shop.buy(counter, carrot, order) and counter.amount == 2, 'Failed to buy carrots')
check(counter.gil == 20000 - price * 2, 'Wrong auction charge')
counter.mode = 1
check(not shop.buy(counter, carrot, order), 'Iron bought from the auction simulator')
counter.mode = 0
rate = 2
check(not shop.buy(counter, carrot, order), 'Stale auction rate was accepted')
rate = 1
simulator = false
check(not shop.buy(counter, carrot, order), 'Bought while auction simulator was off')
check(counter.gil == 20000 - price * 2 and counter.amount == 2, 'Rejected orders changed the balance')

-- Shop rows travel only on shop and buy. A token binds both the selected
-- price and the bird, inventory and gil that the player actually saw.
function player:delGil(amount)
    if self:getGil() < amount then
        return false
    end

    self.gil = self:getGil() - amount
    return true
end

function player:purchaseItems(items, amount)
    assert(#items == 1 and items[1] == greens)
    if not self:delGil(amount) then
        return false
    end

    return self:addItem({ id = greens })
end

local function shopView()
    local text = table.concat(sent, '\n')
    local guard = assert(text:match('|guard|(%d+)|'), text)
    check(text:find('|shop|4545|67|99|Gysahl Greens', 1, true), 'Missing shop price')
    return guard, text
end

simulator = true
token = ask(2, 'show', '80')
local ordinary = table.concat(sent, '\n')
check(not ordinary:find('|shop|') and not ordinary:find('|auction|'), 'Ordinary request included prices')
local guard = assert(ordinary:match('|guard|(%d+)|'))
token = ask(0, 'buy', token, '4545', '6701', guard, '81')
check(player:getGil() == 5000, 'Unquoted buy spent gil')
token = ask(2, 'shop', '82')
local listing
guard, listing = shopView()
check(listing:find('|auction|5608|3237|12|Zegham Carrot', 1, true), 'Missing simulator quote')
rate = 2
token = ask(0, 'buy', token, '5608', '323701', guard, '83')
guard, listing = shopView()
check(listing:find('|auction|5608|6474|12|Zegham Carrot', 1, true), 'Changed price not shown')
rate = 1
token = ask(0, 'buy', token, '5608', '323701', guard, '84')
check(player:getGil() == 5000, 'New price accepted before issuing it')
guard = shopView()
local beforeShop = player.food
local purchaseToken = token
token = ask(1, 'buy', token, '4545', '6703', guard, '85')
check(player.food == beforeShop + 3 and player:getGil() == 4799, 'Wrong purchase quantity or price')
guard = shopView()
token = ask(0, 'buy', purchaseToken, '4545', '6703', guard, '86')
check(player.food == beforeShop + 3 and player:getGil() == 4799, 'Replayed purchase spent gil twice')
guard = shopView()
token = ask(1, 'buy', token, '4545', '6701', guard, '87')
check(player.food == beforeShop + 4 and player:getGil() == 4732, 'Single purchase did not charge exactly once')
token = ask(1, 'watch', token, '0', '0', '0', '88')
check(not table.concat(sent):find('|shop|'), 'Shop rows leaked into routine care')
xi.settings.main.ENABLE_CHOCOBO_RAISING = false
ask(2, 'shop', '89')
check(#sent == 2, 'Disabled shop exposed prices')
xi.settings.main.ENABLE_CHOCOBO_RAISING = true

io.open = originalOpen
package.loaded['modules/custom/lua/kit_paths'] = originalPaths
xi.craftzilla = originalWorld

-- Supplies remain visible to both clients even if no egg was submitted.
player.bird = nil
local held = player.food
token = ask(2, 'shop', '90')
guard = shopView()
ask(1, 'buy', token, '4545', '6701', guard, '91')
tick()
local stock = string.format('F|17|4545|%d|', held + 1)
check(files.sheet:find(stock, 1, true), 'The paired empty stable lost the purchased food')
check(files.sheet:find('|1|0|0|0|86400|0|||'), 'A purchase created a bird')
xi.settings.main.ENABLE_CHOCOBO_RAISING = false
now = now + 16
tick()
check(not files.sheet:find('F|17|') and not files.sheet:find('X|17|'), 'Disabled stable exposed Inventory')
xi.settings.main.ENABLE_CHOCOBO_RAISING = true

-- A failed final delete must not reopen retirement and issue another plaque.
local retirement = raising.retirement
local pending = retirement.heldItemsVar
local fixture = setmetatable({ bird = helpers.newState(), vars = {}, room = 1, gifts = 0 }, { __index = player })
fixture.bird.stage = raising.stage.ADULT_4
fixture:setCharVar(pending, retirement.heldItem.PLAQUE)
zones = { [xi.zone.SOUTHERN_SAN_DORIA] = { text = { ITEM_OBTAINED = 1 } } }
function fixture:getZoneID()
    return xi.zone.SOUTHERN_SAN_DORIA
end

function fixture:messageSpecial()
    return nil
end

function fixture:addItem(item)
    if self.refuse then
        return false
    end

    assert(item.id == raising.plaques[self.bird.color])
    self.gifts = self.gifts + 1
    return true
end

function fixture:deleteRaisedChocobo()
    if self.canDelete then
        self.bird = nil
        return true
    end

    return false
end

fixture.refuse = true
retirement.handOver(fixture)
check(fixture:getCharVar(pending) == retirement.heldItem.PLAQUE and fixture.gifts == 0, 'Lost a failed grant')
fixture.refuse = false
retirement.handOver(fixture)
check(fixture:getCharVar(pending) == retirement.heldItem.FINISH and fixture.gifts == 1, 'Lost the failed delete')
retirement.handOver(fixture)
check(fixture.gifts == 1 and fixture.bird, 'A second failed delete repeated the reward')
fixture.canDelete = true
retirement.handOver(fixture)
check(not retirement.hasHeldItems(fixture) and fixture.gifts == 1 and not fixture.bird, 'Could not finish retirement')

print(string.format('App stable: %d checks passed', checks))
