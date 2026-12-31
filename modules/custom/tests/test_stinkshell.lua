-- luajit modules/custom/tests/test_stinkshell.lua <server root>
-- Offline checks for grant, recovery, ownership and slot reporting.
local root   = arg[1] or '.'
local checks = 0
local function check(value, why)
    assert(value, why)
    checks = checks + 1
end

local command
local worldId, created, nextId = 0, 0, 221
local failSave = false
xi =
{
    inv    = { INVENTORY = 0, MOG_SATCHEL = 5, MOG_CASE = 7, RECYCLE_BIN = 17 },
    slot   = { LINK1 = 16, LINK2 = 17 },
    item   = { LINKPEARL = 515, PEARLSACK = 514 },
    msg    = { channel = { SYSTEM_1 = 6, SYSTEM_3 = 29 } },
    module = {},
}

package.loaded['modules/module_utils'] = true
Module = {}
function Module:new(name)
    return { name = name }
end

function xi.module.registerCommand(name, registered)
    assert(name == 'stinkshell' and not command)
    command = registered
end

function BotIsBot(id)
    return id == 9000
end

function BotMakeLinkshell(name, color)
    assert(name == 'Stinkshell' and color == 0xF0F0)
    created = created + 1
    return nextId
end

function GetServerVariable(key)
    assert(key == '[Stink]LS')
    return worldId
end

function SetServerVariable(key, id)
    assert(key == '[Stink]LS' and id > 0)
    if not failSave then
        worldId = id
    end
end

local function object(id, ex, slot, bag)
    local item = { id = id, ex = ex, slot = slot, bag = bag }
    function item:getID()
        return self.id
    end

    function item:getExData()
        return self.ex
    end

    function item:getLocationID()
        return self.bag
    end

    function item:getSlotID()
        return self.slot
    end

    return item
end

local function character(id, gm)
    local player = { slots = {}, bags = { [0] = {} }, free = 4, messages = {}, attempts = 0 }
    function player:getID()
        return id
    end

    function player:getGMLevel()
        return gm or 0
    end

    function player:getFreeSlotsCount()
        return self.free
    end

    function player:getEquippedItem(slot)
        return self.slots[slot]
    end

    function player:getItems(bag)
        return self.bags[bag] or {}
    end

    function player:addItem(spec)
        assert(spec.id == xi.item.LINKPEARL and (spec.quantity or 1) == 1 and self.free > 0)
        self.attempts = self.attempts + 1
        if self.busy then
            return nil
        end

        local item = object(spec.id, spec.exdata, 14, 0)
        table.insert(self.bags[0], item)
        self.free = self.free - 1
        return item
    end

    function player:printToPlayer(text, channel)
        assert(#text <= 148, 'chat packet truncated')
        if channel == xi.msg.channel.SYSTEM_1 then
            assert(not self.reply, 'duplicate sync reply')
            self.reply = text
        else
            assert(channel == xi.msg.channel.SYSTEM_3)
            table.insert(self.messages, text)
        end
    end

    function player:run(action, expected)
        self.messages, self.reply = {}, nil
        command.onTrigger(self, action)
        check(self.reply == expected, string.format('expected %s, got %s', tostring(expected), tostring(self.reply)))
        return table.concat(self.messages, ' ')
    end

    return player
end

local a   = character(1)
local bot = character(9000)
local off = 'stinkslot:0|0|0'
local bag = 'stinkslot:0|0|221'
local one = 'stinkslot:1|14|221'
local two = 'stinkslot:2|14|221'
dofile(string.format('%s/modules/custom/late/stinkshell.lua', root))
check(command and command.cmdprops.permission == 0 and command.cmdprops.parameters == 's', 'command access')
check(created == 0 and a.attempts == 0, 'loading the module alone must not grant a pearl')
bot:run('login')
bot:run('sync')
bot:run('pearl')
check(created == 0 and bot.attempts == 0 and #bot.messages == 0, 'bot guard')
check(a:run('sync', off) == '' and created == 0, 'read-only sync in a new world')
check(a:run('typo'):find('Use !stinkshell') and created == 0, 'invalid command')
a.free = 0
check(a:run('login', off):find('Free an inventory slot') and created == 0, 'full bag')
a.free = 1
nextId = 0
check(a:run('login', off):find('name may be taken') and worldId == 0 and a.attempts == 0, 'private name collision')
nextId   = 220
failSave = true
check(a:run('pearl', off):find('Could not save') and a.attempts == 0, 'unsaved shell id')
nextId, failSave = 221, false
a.busy = true
check(a:run('login', off):find('Could not add') and worldId == 221 and #a.bags[0] == 0, 'failed transaction')
a.busy = false
local notice = a:run('login', bag)
check(notice:find('public') and notice:find('Discord') and notice:find('app') and notice:find('website'), 'public chat notice')
check(notice:find('launcher') and notice:find('add%-on') and notice:find('/l2'), 'instructions')
local pearl = assert(a.bags[0][1])
local ex    = pearl.ex
check(ex.name == 'Stinkshell' and ex.groupId == 221 and ex.groupKey == 0x5354 and ex.flag == 3, 'identity')
check(ex.color.a == 15 and ex.color.g == 15 and ex.color.r == 0 and ex.color.b == 0, 'green')
check(next(a.slots) == nil and created == 3, 'no auto-equip or duplicate shell creation')
check(a:run('login', bag) == '' and a.free == 0 and #a.bags[0] == 1, 'quiet repeat login with full inventory')
check(a:run(nil, bag):find('already have') and a.attempts == 2, 'manual repeat')
local ordinary = object(515, { groupId = 99, name = 'Forever' }, 3, 0)
a.slots[16], a.slots[17] = ordinary, pearl
check(a:run('LOGIN', two) == '' and a.slots[16] == ordinary, 'LS2 with other LS1')
check(a:run('sync', two) == '', 'quiet LS2 reload')
a.slots[16], a.slots[17] = pearl, ordinary
check(a:run('sync', one) == '' and a.slots[17] == ordinary, 'LS1 with other LS2')
check(a:run('pearl', one):find('already equipped'), 'manual worn')
-- worn from the Mog Satchel: the reply names the bag, and no second pearl is given
pearl.bag = xi.inv.MOG_SATCHEL
check(a:run('sync', one .. '|5') == '', 'LS1 from the Mog Satchel')
check(a:run('login', one .. '|5') == '', 'quiet login with the pearl worn from the Mog Satchel')
a.slots[16], a.slots[17] = ordinary, pearl
check(a:run('pearl', two .. '|5'):find('already equipped') and a.attempts == 2, 'LS2 from the Mog Satchel')
a.slots[17], pearl.bag = nil, 0
a.slots[16] = nil
check(a:run('sync', bag) == '', 'unequipped ID remains available')
-- in any other bag: no second pearl; quiet at login like any linkpearl, except in the Recycle Bin; worn from there it counts
for container = xi.inv.INVENTORY + 1, xi.inv.RECYCLE_BIN do
    local inBin = container == xi.inv.RECYCLE_BIN
    a.bags[0], a.bags[container], pearl.bag = {}, { pearl }, container
    check((a:run('login', bag):find('Recycle Bin') ~= nil) == inBin and (inBin or #a.messages == 0), 'login, pearl in bag ' .. container)
    check(a:run('pearl', bag):find(inBin and 'Recover' or 'in another bag') and a.attempts == 2, 'asked, pearl in bag ' .. container)
    check(a:run('sync', bag) == '', 'quiet sync, pearl in bag ' .. container)
    if not inBin then
        a.slots[16] = pearl
        check(a:run('login', one .. '|' .. container) == '', 'worn from bag ' .. container)
        a.slots[16] = nil
    end

    a.bags[container] = nil
end
a.free = 1
check(a:run('sync', off) == '' and a.attempts == 2, 'no grant during empty sync')
a:run('pearl', bag)
check(a.attempts == 3 and #a.bags[0] == 1 and created == 3, 'lost pearl replacement')

local gm = character(2, 4)
gm.slots[16], gm.slots[17] = ordinary, object(514, {}, 2, 0)
gm:run('pearl', bag)
check(gm.bags[0][1].id == 515 and gm.bags[0][1].ex.flag == 3, 'GM gets no pearlsack')
check(gm.slots[16] == ordinary and gm.slots[17].id == 514, 'pre-existing slots untouched')
check(gm.bags[0][1].ex.groupId == 221 and created == 3, 'co-op shares host ID')
local other = character(3)
other.slots[16], other.bags[0][1], pearl.bag = pearl, pearl, 0
for field, wrong in pairs({ name = 'StinkShell', groupKey = 0, groupId = 99, flag = 4, color = { r = 0, g = 14, b = 0, a = 15 } }) do
    local valid = ex[field]
    ex[field] = wrong
    other:run('sync', off)
    ex[field] = valid
end
pearl.id = 514
other:run('sync', off)
pearl.id = 515
other:run('sync', one)
worldId = 222
other:run('sync', off)
check(other.attempts == 0, 'invalid or foreign pearl never activates sync')
print(string.format('Stinkshell server: %d checks passed', checks))
