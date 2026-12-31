-----------------------------------
-- A visitor's New squadmates join through the party leader, but follow their own player.
-- luajit test_v2_visitor_controller.lua <server root>
-----------------------------------
local root = assert(arg[1])
package.path = string.format('%s/?.lua;%s', root, package.path)
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print(string.format('FAIL: %s', label))
    end
end

xi = { objType = { PC = 1, TRUST = 64 }, msg = { channel = { SYSTEM_3 = 3 } }, coop = {}, bots = {} }
local live, party, head = {}, {}, nil
local function unit(id, name, guest)
    local u = { id = id, name = name, guest = guest, vars = {}, cv = {} }
    function u:getID()
        return self.id
    end

    function u:getName()
        return self.name
    end

    function u:getObjType()
        return xi.objType.PC
    end

    function u:getPartyLeader()
        return head
    end

    function u:getParty()
        return party
    end

    function u:getAlliance()
        return party
    end

    function u:getMainJob()
        return 2
    end

    function u:getMainLvl()
        return 74
    end

    function u:getSubJob()
        return 0
    end

    function u:getSubLvl()
        return 0
    end

    function u:getCharVar(k)
        return self.cv[k] or 0
    end

    function u:setCharVar(k, v)
        self.cv[k] = v
    end

    function u:getLocalVar(k)
        return self.vars[k] or 0
    end

    function u:setLocalVar(k, v)
        self.vars[k] = v
    end

    function u:printToPlayer(text)
        self.last = text
    end

    live[id] = u
    return u
end

function GetPlayerByID(id)
    return live[id]
end

function BotIsBot(id)
    return id >= 16000000
end

xi.coop.isGuest = function(player)
    return player.guest
end

local host    = unit(1, 'Host', false)
local visitor = unit(2, 'Visitor', true)
local second  = unit(3, 'Second', true)
local mate    = unit(16000111, 'Mira', false)
local invited = unit(16000112, 'Free', false)
local card    = 71
local row     = { g = 1, on = visitor.name, owner = visitor.id, mate = card, off = 0 }
head, party = host, { host, visitor, second, mate, invited }
xi.recruits =
{
    loadState = function()
        return { [mate.id] = row }
    end,
    ownerOf = function(id)
        return id == mate.id and row.owner or nil
    end,
    mateOf = function(id)
        return id == mate.id and row.off ~= 1 and row.mate or nil
    end,
}

function GetSquad(id)
    return id == visitor.id and { { id = card, slot = 1 } } or {}
end

local GM = require('modules/custom/lua/gambits_member')
xi.squad.alliancesOn = function()
    return false
end

local P = require('modules/custom/lua/bots_party')
package.loaded['modules/custom/lua/squad_rulesets'] =
{
    hashVarName = function(id, job)
        return string.format('SQUAD_RSH_%d_%d', id, job)
    end,
    varName = function(id, job)
        return string.format('SQUAD_RS_%d_%d', id, job)
    end,
}
local f = assert(io.open(string.format('%s/modules/custom/lua/bots.lua', root), 'rb'))
local source = f:read('*a'):gsub('\r\n', '\n')
f:close()
local a = assert(source:find('local function realLeader(bot)', 1, true))
local b = assert(source:find('\n-----------------------------------', a, true))
local leader = assert(loadstring(string.format('local state = {}\n%s\nreturn realLeader', source:sub(a, b - 1))))()

check(leader(mate) == visitor, 'the visitor leads its own card')
check(leader(invited) == host, 'a free bot follows the party leader')
check(GM.memberId(mate, leader(mate)) == card, 'the engine uses the visitor card, not the bot ID')
visitor.cv.SQUAD_RS_71_2 = 11
local key = GM.settingsKey(leader(mate), mate)
host.cv.SQUAD_RS_16000111_2 = 15
check(key == GM.settingsKey(leader(mate), mate), 'a host setting cannot replace the card choice')
key = GM.settingsKey(leader(mate), mate)
visitor.cv.SQUAD_RS_71_2 = 19
check(key ~= GM.settingsKey(leader(mate), mate), 'a visitor edit changes the live engine key')
check(GM.reapplyBodies(visitor, '1') and mate.vars.GAMBIT_REBUILD == 1, 'Apply now reaches the visitor card')
check(not GM.reapplyBodies(host, '1') and mate.vars.GAMBIT_REBUILD == 1, 'the host cannot apply the visitor card')
check(xi.squad.botMember(host, mate.id) == nil, 'no duplicate host editor entry for a visiting body')
check(xi.squad.botMember(second, mate.id) == nil, 'no duplicate for another visitor')
check(xi.squad.botMember(visitor, mate.id) == nil, 'the owner sees the card only')
check(xi.squad.botMember(host, invited.id) ~= nil, 'the host still sees the invited bot')
check(not P.setTemp(host, mate, nil), 'a host bot command cannot assign the visiting member')
head = second
check(leader(mate) == visitor and leader(invited) == second, 'a leader change keeps the visitor card with its owner')
head = host
live[visitor.id] = nil
check(leader(mate) == nil, 'no fallback to the host while the visitor zones')
live[visitor.id] = visitor
party = { host, mate, second }
check(leader(mate) == nil, 'no fallback to the host after the visitor leaves the party')
party = { host, visitor, mate, second }
check(leader(mate) == visitor, 'the owner regains control on return')
visitor.guest = false
check(leader(mate) == nil, 'a non-visitor reusing the visitor ID has no control')
visitor.guest = true
visitor.name = 'Other'
check(leader(mate) == nil, 'a different guest reusing the ID has no control')
visitor.name = row.on
row.g, visitor.guest, second.guest = 0, false, false
check(leader(mate) == host, 'a local second window still follows the party leader')
check(xi.squad.botMember(host, mate.id) ~= nil, 'ordinary party editor unchanged')
row.g, visitor.guest = 1, true
row.off = 1
check(leader(mate) == host, 'a discharged body is no longer a visiting card')
row.off, row.mate = 0, 0
check(leader(mate) == host, 'no card, no visitor override')
row.mate = card
xi.alliance =
{
    controllerOf = function()
        return second
    end,
}
check(leader(mate) == second, 'the existing alliance controller takes precedence')
xi.alliance.controllerOf = function()
    return nil
end
check(leader(mate) == nil, 'an alliance wait does not fall back to party selection')

print(string.format('test_v2_visitor_controller: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
