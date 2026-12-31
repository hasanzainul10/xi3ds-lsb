-----------------------------------
-- Stand-in tests for modules/custom/lua/alliance_form.lua (xi.alliance.form): the line-up, forming an alliance of three
-- parties, members kept in their party, hidden leaders, the treasure pool rule, kick, breakup, "join pt2" by tell, and
-- what bots.lua, squad.lua and squad_recruits.lua ask. The real alliance.lua and alliance_form.lua are loaded on a small
-- model of the game's parties (BotJoinParty, BotLeaveParty, BotAllianceJoin as bots.cpp has them). No game needed.
--   luajit test_alliance_form_flow.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_form_flow.lua <server root>')
local passed = 0
local failed = 0

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

package.path = root .. '/?.lua;' .. package.path

-----------------------------------
-- the game, as far as the two files ask it
-----------------------------------
local PC = 1
local clock = 1000
local world = {}    -- [char id] = character that is online and in an area
local roster = {}   -- [bot id] = { name, online, zone }: BotList
local chars = {}    -- [char id] = character, online or not
local states = {}   -- [bot id] = its brain's state (bots.lua)
local recruits = {} -- [bot id] = { owner, name, mn, out, off, mate }
local tells = {}
local squadCalls = {}
local squads = {}   -- [owner id] = { mate, ... }

xi =
{
    objType = { PC = PC, MOB = 4 },
    msg = { channel = { SYSTEM_3 = 121 } },
    effect = { LEVEL_SYNC = 1, WEAKNESS = 2, LEAVEGAME = 3 },
    animation = { NONE = 0, HEALING = 33 },
    recast = { MAGIC = 1 },
    treasurePool = { SOLO = 1, PARTY = 6, ALLIANCE = 18, ZONE = 128 },
    magic = { spell = { RAISE = 12, RAISE_II = 13, RAISE_III = 140, REPOSE = 98, STUN = 252, SLEEP = 253, FOE_LULLABY = 463 } },
    jobAbility = {},
    item = {},
    bots =
    {
        state = function(id)
            return states[id]
        end,

        isCasting = function()
            return false
        end,
    },
    squad =
    {
        command = function(player, action, slot)
            squadCalls[#squadCalls + 1] = string.format('%s %s', action, tostring(slot))
        end,
    },
}

xi.recruits =
{
    ownerOf = function(id)
        local e = recruits[id]
        return e and e.owner ~= 0 and e.owner or nil
    end,

    mateOf = function(id)
        local e = recruits[id]
        return e and (e.mate or 0) ~= 0 and e.mate or nil
    end,

    of = function(ownerId)
        local ids = {}
        for id, e in pairs(recruits) do
            if e.owner == ownerId and e.off ~= 1 then
                ids[#ids + 1] = id
            end
        end

        table.sort(ids)
        return ids
    end,

    loadState = function()
        return recruits
    end,

    comesNew = function(player, mate)
        return mate.new == true
    end,
}

function GetSystemTime()
    return clock
end

-- the level a job casts a spell at ([spell] = { [job] = level }), as GetSpell(id):getLevel(job) answers: Raise, Repose,
-- Stun, Sleep, Foe Lullaby
local spellLevels = { [12] = { [3] = 25, [5] = 38 }, [98] = { [3] = 48 }, [252] = { [4] = 45, [8] = 37 }, [253] = { [4] = 20, [5] = 25 }, [463] = { [10] = 16 } }
function GetSpell(id)
    return {
        getLevel = function(_, job)
            return spellLevels[id] and spellLevels[id][job] or 0
        end,

        getMPCost = function()
            return 150
        end,
    }
end

function BotIsBot(id)
    return roster[id] ~= nil
end

function BotList()
    return roster
end

function BotIsOnline(id)
    return roster[id] ~= nil and roster[id].online == true
end

function GetPlayerByID(id)
    return world[id]
end

function GetPlayerByName(name)
    for _, e in pairs(world) do
        if e.name == name then
            return e
        end
    end

    return nil
end

function GetSquad(ownerId)
    return squads[ownerId] or {}
end

function GetItemIDByName()
    return 0
end

function BotChat()
end

function BotTell(id, to, text)
    tells[#tells + 1] = { id = id, to = to, text = text }
end

function BotStop()
end

function BotIsMoving()
    return false
end

local healing = {}
function BotHeal(id, on)
    healing[id] = on
    chars[id].animation = on and xi.animation.HEALING or xi.animation.NONE
end

local walked = {}
function BotMoveTo(id, x, y, z)
    walked[id] = { x = x, y = y, z = z }
end

function BotAttackOff()
end

function BotPlace(id, zone)
    chars[id].zone = zone
    roster[id].zone = zone
end

function BotLogin(id)
    roster[id].online = true
    world[id] = chars[id]
    return true
end

-- parties, as party.cpp and alliance.cpp keep them
local function leaveParty(e)
    local p = e.party
    if p == nil then
        return false
    end

    for i, member in ipairs(p.members) do
        if member == e then
            table.remove(p.members, i)
        end
    end

    e.party = nil
    if p.leader == e then
        p.leader = p.members[1] -- (the game names the next member)
    end

    if #p.members == 0 and p.alliance then
        for i, other in ipairs(p.alliance) do
            if other == p then
                table.remove(p.alliance, i)
            end
        end
    end

    return true
end

function BotLeaveParty(id)
    return leaveParty(chars[id])
end

function BotJoinParty(id, headId)
    local e, head = chars[id], world[headId]
    if e == nil or head == nil or world[id] == nil then
        return false
    end

    if e.party then
        return e.party == head.party
    end

    if head.party == nil then
        head.party = { leader = head, members = { head } }
    end

    local full = #head.party.members + (head.trusts or 0) >= 6
    if head.party.leader ~= head or full then
        return false
    end

    head.party.members[#head.party.members + 1] = e
    e.party = head.party
    return true
end

function BotAllianceJoin(id, headId, leaderDown)
    local e, head = world[id], world[headId]
    if e == nil or head == nil then
        return false, 'offline'
    elseif head.party == nil or head.party.leader ~= head then
        return false, 'no party'
    elseif e.party == nil or e.party.leader ~= e then
        return false, 'not leader'
    elseif e.party.alliance then
        return e.party.alliance == head.party.alliance, 'allied'
    elseif head.party.alliance and #head.party.alliance >= 3 then
        return false, 'full'
    elseif not e.alive and not leaderDown then
        return false, 'dead'
    elseif (head.trusts or 0) > 0 then
        return false, 'trusts'
    end

    head.party.alliance = head.party.alliance or { head.party }
    head.party.alliance[#head.party.alliance + 1] = e.party
    e.party.alliance = head.party.alliance
    return true, ''
end

function BotAllianceLeave(id)
    local p = chars[id].party
    if p == nil or p.alliance == nil or p.leader ~= chars[id] then
        return false
    end

    for i, other in ipairs(p.alliance) do
        if other == p then
            table.remove(p.alliance, i)
        end
    end

    p.alliance = nil
    return true
end

function BotAllianceBreakup(playerId)
    local p = world[playerId] and world[playerId].party or nil
    if p == nil or p.alliance == nil or p.alliance[1] ~= p then
        return false
    end

    for _, other in ipairs(p.alliance) do
        other.alliance = nil
    end

    return true
end

function BotAnswerInvite(id, accept)
    chars[id].answered = accept
    return true
end

local function character(id, name, isBot, online)
    local e = { id = id, name = name, vars = {}, zone = 100, alive = true, told = {}, effects = {}, pool = {},
        animation = 0, pos = { x = 0, y = 0, z = 0, rot = 0 } }
    chars[id] = e
    if isBot then
        roster[id] = { name = name, online = online ~= false, zone = 100 }
        states[id] = { mode = 'follow' }
    end

    if online ~= false then
        world[id] = e
    end

    function e:getID()
        return self.id
    end

    function e:getName()
        return self.name
    end

    function e:getObjType()
        return PC
    end

    function e:getMainJob()
        return self.job or 1
    end

    function e:getMainLvl()
        return self.level or 75
    end

    function e:getSubJob()
        return 0
    end

    function e:getSubLvl()
        return 0
    end

    function e:hasSpell()
        return true
    end

    function e:getMP()
        return self.mp or 0
    end

    function e:hasRecast(kind, id)
        return kind == xi.recast.MAGIC and self.recasts ~= nil and self.recasts[id] == true
    end

    function e:checkDistance(other)
        local a, b = self.pos or { x = 0, z = 0 }, other.pos or { x = 0, z = 0 }
        return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
    end

    function e:getZoneID()
        return self.zone
    end

    -- (2026-12-19, the call/death timer) the areas here are towns: members called come beside the player at once, as they
    -- did before the timer. In the field a bot player travels (test_call_death_timer.lua)
    function e:getZone()
        return { getTypeMask = function() return 1 end }
    end

    function e:getPos()
        return self.pos
    end

    function e:setPos(x, y, z, rot, zone)
        self.zone = zone or self.zone
    end

    function e:getInstance()
        return nil
    end

    function e:getBattlefield()
        return self.battlefield
    end

    function e:isAlive()
        return self.alive
    end

    function e:isDead()
        return not self.alive
    end

    function e:getHP()
        return self.alive and 1000 or 0
    end

    function e:isEngaged()
        return false
    end

    function e:getAnimation()
        return self.animation
    end

    function e:hasStatusEffect(effect)
        return self.effects[effect] == true
    end

    function e:getLocalVar(key)
        return self.vars[key] or 0
    end

    function e:setLocalVar(key, value)
        self.vars[key] = value
    end

    function e:getCharVar(key)
        return (self.charVars or {})[key] or 0
    end

    function e:setCharVar(key, value)
        self.charVars = self.charVars or {}
        self.charVars[key] = value
    end

    function e:printToPlayer(text)
        self.told[#self.told + 1] = text
    end

    function e:getParty()
        return self.party and self.party.members or { self }
    end

    function e:getPartyWithTrusts()
        local out = {}
        for _, member in ipairs(self:getParty()) do
            out[#out + 1] = member
        end

        for _ = 1, self.trusts or 0 do
            out[#out + 1] = {}
        end

        return out
    end

    function e:getPartySize()
        return self.party and #self.party.members or 1
    end

    function e:getPartyLeader()
        return self.party and self.party.leader or nil
    end

    function e:getAlliance()
        if self.party == nil then
            return { self }
        end

        local out = {}
        for _, p in ipairs(self.party.alliance or { self.party }) do
            for _, member in ipairs(p.members) do
                out[#out + 1] = member
            end
        end

        return out
    end

    function e:checkSoloPartyAlliance()
        if self.party == nil then
            return 0
        end

        return self.party.alliance and 2 or 1
    end

    function e:getTreasurePool()
        local owner = self
        return
        {
            getType = function()
                return owner.poolType or xi.treasurePool.PARTY
            end,

            getItems = function()
                return owner.pool
            end,
        }
    end

    return e
end

-- told lines since the last look, in one string
local function told(e)
    local text = table.concat(e.told, ' | ')
    e.told = {}
    return text
end

local function partyNames(e)
    local out = {}
    for _, member in ipairs(e:getParty()) do
        out[#out + 1] = member.name
    end

    return table.concat(out, ' ')
end

-- (custom/v2/pace.lua: a free place beside the leader; here the spot next to it)
xi.v2 = xi.v2 or {}
xi.v2.pace = { beside = function(bot, leader) local pos = leader:getPos() return pos.x + 1, pos.y, pos.z + 1 end }
xi.squad = rawget(xi, 'squad') or {}
xi.squad.alliancesOn = function() return true end -- (2026-12-14: alliances switched on, squad.lua's switch)
xi.squad.howNew = function() return 'update your launcher and server together, then PLAY' end
xi.squad.plansClassic = function() return 'Plans need New squadmates.' end
dofile(root .. '/modules/custom/lua/alliance.lua')
local A = xi.alliance
dofile(root .. '/modules/custom/lua/alliance_form.lua')
local F = xi.alliance.form
check(type(F) == 'table' and type(F.command) == 'function', 'alliance_form.lua loads and xi.alliance.form is its table')
check(type(A.setFormed) == 'function', 'alliance.lua marks the alliance formed through A.setFormed')

local function ticks(n)
    for _ = 1, n do
        clock = clock + 1
        F.tick(clock)
        A.tick(clock)
    end
end

-----------------------------------
-- the cast: the player, two New squadmates out, six more at home, and bot players
-----------------------------------
local me = character(1, 'Sprinkles', false)
local botIds = 21000000
local function bot(name, online)
    botIds = botIds + 1
    return character(botIds, name, true, online)
end

local function recruit(name, out, mate)
    local e = bot(name, out)
    recruits[e.id] = { owner = 1, name = name, mn = '', out = out and 1 or 0, off = 0, mate = mate or 0 }
    return e
end

xi.recruits.call = function(player, word)
    local id = tonumber(word)
    recruits[id].out = 1
    roster[id].online = true
    world[id] = chars[id] -- (its own tick logs it in beside its owner)
    chars[id].zone = player.zone
    return true
end

xi.recruits.dismiss = function(player, word, quiet)
    local id = tonumber(word)
    recruits[id].quietDismiss = quiet == true
    recruits[id].out = 0
    leaveParty(chars[id])
    roster[id].online = false
    world[id] = nil
    return true
end

local oriel = recruit('Oriel', true, 1)
local koten = recruit('Koten', true, 2)
local pakuka = recruit('Pakuka', false, 3)
local ulli = recruit('Ulli', false, 4)
local tevik = recruit('Tevik', false, 5)
local mira = bot('Mira', true)
local dax = bot('Dax', true)
local yotri = bot('Yotri', false)
local lone = bot('Lone', true)
recruits[pakuka.id].mn = 'Paku' -- (its squadmate's name differs from the character's)

BotJoinParty(oriel.id, me.id)
BotJoinParty(koten.id, me.id)

-----------------------------------
-- nothing used: nothing asked of the files answers for a single party (principle 9)
-----------------------------------
check(F.wanted(oriel) == false, 'no alliance: no bot is "wanted"')
check(F.places(oriel, me) == false, 'no alliance: the recruits\' own join tick goes on as before')
check(F.room(me) == nil and F.room(me, true) == nil, 'no alliance: the call room is the party\'s')
check(F.refuseClassic(me, { name = 'Old' }) == false, 'no alliance: a Classic squadmate is called as before')
check(F.keepsLead(oriel, me) == false, 'a bot that leads its player\'s own party still hands the lead back')
check(F.staysDown(oriel, me) == false, 'no alliance, no battlefield: today\'s death timers')
-- (review A, 6) talk in a tell with "join" and a number in it lines nobody up and makes no record
tells = {}
for _, line in ipairs({ 'can you join 2 of us later', 'want to join 3 of us?', 'join 2', 'can you join 1', 'we could join party 2 tomorrow',
    'join party 3 of the raid', 'join pt2 or pt3', 'did you join pt2 before', 'join my party', 'join us', 'join' }) do
    check(F.onTell(lone, 'Sprinkles', line) == false and #tells == 0 and A.record(me) == nil and F.runs[me.id] == nil,
        string.format('a tell "%s" with nothing set up: not a place in an alliance, nothing answered, no record', line))
end

check(F.onInvite(mira, 'Sprinkles') == false, 'a party invitation is answered by bots.lua as before')
check(F.turn(oriel, states[oriel.id], me) == false, 'a bot that was not raised in an alliance: nothing in its turn')
F.tick(clock)
check(next(F.runs) == nil and A.record(me) == nil, 'no alliance: the tick keeps nothing')

-----------------------------------
-- the line-up
-----------------------------------
local words = { 'pt2' }
check(F.partyWord(me, words, 1) == 2, 'pt2')
check(F.partyWord(me, { 'party', '3' }, 1) == 3 and select(2, F.partyWord(me, { 'party', '3' }, 1)) == 2, 'party 3 is two words')
check(F.partyWord(me, { 'party2' }, 1) == 2 and F.partyWord(me, { '1' }, 1) == 1, 'party2, 1')
check(F.partyWord(me, { 'my' }, 1) == nil and F.partyWord(me, { 'pt4' }, 1) == nil, 'my, pt4: no party')

-- (2026-12-14, the owner: "I would have expected to manually select my alliance members") with nothing lined up "form"
-- forms nothing and calls nobody: it says in two lines what to do
F.command(me, { 'form' })
local nothing = told(me)
local _, nothingLines = nothing:gsub('%[Alliance%]', '')
check(nothing:find('Nobody is lined up for pt2 or pt3: nobody was called.', 1, true) ~= nil and nothing:find('!squad alliance fill', 1, true) ~= nil and
    nothing:find('!squad alliance add <name> pt2', 1, true) ~= nil and nothingLines == 2, 'form with nothing lined up: nobody is called, two lines say what to do: ' .. nothing)
check(F.runs[me.id] == nil and recruits[pakuka.id].out == 0 and recruits[ulli.id].out == 0 and roster[yotri.id].online == false,
    'and nothing is started: nobody at home is called, no bot logs in')

-- Fill by job with only the two that are out able to come: too few, said in one line
for _, e in ipairs({ pakuka, ulli, tevik }) do
    recruits[e.id].off = 1
end

F.command(me, { 'fill' })
check(told(me):find('Everyone fits in your party (3 of 6): no alliance is needed, nothing was changed.', 1, true) ~= nil,
    'fill by job with everyone fitting in the own party: said in one line, no alliance')
check(F.runs[me.id] == nil, 'and nothing is started')
for _, e in ipairs({ pakuka, ulli, tevik }) do
    recruits[e.id].off = 0
end

-- (soak Q2) "nothing was changed" holds: the members out are not written into the line-up by a refused form
check(#A.plan(me).lineup[1] == 0 and A.record(me).dirty ~= true, 'a refused form leaves the line-up and the plan as they were')
F.command(me, { 'add', 'Oriel', 'pt1' })
F.command(me, { 'add', 'Koten', 'pt1' })
told(me)
check(A.plan(me).lineup[1][1] == 'oriel' and A.plan(me).lineup[1][2] == 'koten', 'the members out now are party 1 of the line-up')

F.command(me, { 'add', 'Mira', 'pt2' })
check(told(me):find('Mira is lined up for pt2', 1, true) ~= nil, 'add before forming goes into the line-up')
F.command(me, { 'add', 'paku', 'party', '2' })
check(A.plan(me).lineup[2][2] == 'pakuka', 'a squadmate is found by its squad name and lined up under its character\'s name')
F.command(me, { 'add', 'Nobody', 'pt2' })
check(told(me):find('Nobody here is called Nobody', 1, true) ~= nil, 'an unknown name is refused')
F.command(me, { 'add', 'Dax', 'pt3' })
F.command(me, { 'move', 'Dax', 'pt2' })
check(#A.plan(me).lineup[3] == 0 and A.plan(me).lineup[2][3] == 'dax', 'move changes the party in the line-up')
F.command(me, { 'move', 'Lone', 'pt3' })
check(told(me):find('Lone is not in the alliance', 1, true) ~= nil, 'move needs a member that is lined up')
F.command(me, { 'kick', 'Dax' })
check(#A.plan(me).lineup[2] == 2, 'kick before forming takes it off the line-up')
check(world[dax.id] ~= nil and dax.party == nil, 'and does nothing to the bot')
F.command(me, { 'add', 'Dax', 'pt2' })
F.command(me, { 'add', 'Ulli', 'pt3' })
F.command(me, { 'add', 'Tevik', 'pt3' })
F.command(me, { 'add', 'Yotri', 'pt3' })
told(me)
F.command(me, {})
local shown = told(me)
check(shown:find('not formed', 1, true) ~= nil and shown:find('pt2 (3): Mira, Pakuka, Dax', 1, true) ~= nil,
    'the line-up is shown per party')
check(shown:find('pt1 (3): Sprinkles, Oriel, Koten', 1, true) ~= nil, 'party 1 shows the player first')
F.command(me, { 'add', 'Dax', 'pt2' })
check(told(me):find('Dax is lined up for pt2: it comes when you form', 1, true) ~= nil, '(fix 4) add again before forming: lined up, it comes at form')

-- a party is full at six (party 1 at five and the player)
for i = 1, 4 do
    bot(string.format('Filler%d', i), true)
    F.command(me, { 'add', string.format('Filler%d', i), 'pt1' })
end

check(#A.plan(me).lineup[1] == 5 and told(me):find('pt1 is full', 1, true) ~= nil, 'party 1 holds five beside the player')
for i = 1, 2 do
    F.command(me, { 'kick', string.format('Filler%d', i) })
end

told(me)

-----------------------------------
-- form: refused while the game would refuse it or lose items
-----------------------------------
me.pool = { { id = 4112 } }
F.command(me, { 'form' })
check(told(me):find('Items wait in the treasure pool', 1, true) ~= nil and F.runs[me.id] == nil, 'form is refused while items wait in the pool')
me.pool = {}
me.trusts = 1
F.command(me, { 'form' })
check(told(me):find('A Trust is out', 1, true) ~= nil and F.runs[me.id] == nil, 'form is refused while a Trust is out')
me.trusts = 0
me.effects[xi.effect.LEVEL_SYNC] = true
F.command(me, { 'form' })
check(told(me):find('without Level Sync', 1, true) ~= nil and F.runs[me.id] == nil, 'form is refused under Level Sync')
me.effects[xi.effect.LEVEL_SYNC] = nil

-----------------------------------
-- form: everyone is called, parties 2 and 3 are built around a leader and join the alliance
-----------------------------------
states[mira.id].hunt = { leaderOf = true }
F.command(me, { 'form' })
local said = told(me)
check(said:find('Forming the alliance: 9 are called', 1, true) ~= nil, 'form calls everyone lined up: ' .. said)
check(recruits[pakuka.id].out == 1 and recruits[ulli.id].out == 1, 'squadmates at home are called')
check(roster[yotri.id].online == true, 'a bot that was offline is logged in')
check(states[mira.id].hunt == nil and states[mira.id].mode == 'follow', 'a bot\'s own hunt ends when it is called into the alliance')
check(F.wanted(mira) == true and F.places(pakuka, me) == true, 'the members are wanted: bots wait, the recruits\' tick leaves them to this file')
check(F.room(me) == 18 - 10, 'forming lifts the five-member limit: the room is the alliance\'s')

ticks(3)
local c = A.record(me)
check(c ~= nil and c.formed == true and A.formed(me) == true, 'the alliance is formed')
check(told(me):find('The alliance is formed: pt1 4, pt2 3, pt3 3', 1, true) ~= nil, 'and the player is told the parties')
check(me:getCharVar(F.FORMED_VAR) == 1, '(fix 8) a formed alliance is marked on the player (it outlives a restart)')
F.command(me, { 'clear' })
check(told(me):find('The alliance is formed: kick and move change its line-up', 1, true) ~= nil and #A.plan(me).lineup[2] > 0,
    '(2026-12-14) !squad alliance clear is refused while formed')
check(partyNames(me) == 'Sprinkles Oriel Koten Filler3', 'party 1: ' .. partyNames(me))
check(partyNames(mira) == 'Mira Pakuka Dax', 'party 2 around its first member: ' .. partyNames(mira))
check(partyNames(ulli) == 'Ulli Tevik Yotri', 'party 3: ' .. partyNames(ulli))
check(c.leaders[2] == mira.id and c.leaders[3] == ulli.id, 'the hidden leaders are the first of each line-up')
check(mira.party.leader == mira and ulli.party.leader == ulli, 'and lead their parties in the game')
check(#me:getAlliance() == 10 and me:checkSoloPartyAlliance() == 2, 'the game has one alliance of ten')
check(A.partyOf(dax) == 2 and A.partyOf(yotri) == 3 and A.partyOf(oriel) == 1, 'alliance.lua knows each member\'s party')
check(#A.all(me) == 9, 'and lists all nine members')
local controller = A.controllerOf(yotri)
check(controller ~= nil and controller:getID() == me.id, 'a bot in party 3 follows the player in party 1')
check(F.keepsLead(mira, me) == true and F.keepsLead(dax, me) == true, 'the leader of party 2 does not hand the lead to the player')
check(F.staysDown(dax, me) == true, 'in the alliance a fallen member does not go home by itself')
check(F.refuseClassic(me, { name = 'Old' }) == true and told(me):find('cannot join an alliance until V2 is available. Please update your launcher and server together', 1, true) ~= nil,
    'a Classic squadmate is refused while the alliance stands, and how to get New ones is said')
-- (2026-12-17, server run) a Classic squad's New characters stay home: not found by name, not offered to the line-up
do
    local was, pid = xi.recruits.newBodies, me.id
    local id = 21000777
    recruits[id] = { owner = pid, name = 'Homebody', mn = 'Homebody', mate = 0 }
    xi.recruits.newBodies = function() return false end
    local who, why = F.find(me, 'homebody')
    check(who == nil and why == 'Homebody stays home because V2 is unavailable. Please ' .. xi.squad.howNew() .. '.', 'Classic: the New character is not found, and how to get New ones is said: ' .. tostring(why))
    check(F.staysHome(me, id) and not F.staysHome(me, oriel.id), 'one that is here with the player is here')
    xi.recruits.newBodies = function() return true end
    who = F.find(me, 'homebody')
    check(who ~= nil and who.kind == 'recruit' and not F.staysHome(me, id), 'New: found, as before')
    xi.recruits.newBodies, recruits[id] = was, nil
end

-- Deleted profiles can keep a character in BotList while its old alias is reused.
do
    local old, new = 21000780, 21000781
    recruits[old] = { owner = me.id, name = 'Retired', mn = 'Shared', mate = 4001 }
    recruits[new] = { owner = me.id, name = 'Current', mn = 'Shared', mate = 4002 }
    roster[old] = { name = 'Retired', online = false }
    local api = xi.recruits
    local before = api.callableIds
    api.callableIds = function() return { new } end
    local chosen = F.find(me, 'Shared')
    check(chosen and chosen.id == new, 'a saved alias resolves to the current body')
    check(F.find(me, 'Retired') == nil, 'an excluded owned body cannot reappear as a free bot')
    api.callableIds = function() return {} end
    check(F.find(me, 'Shared') == nil, 'an empty verified set is respected')
    api.callableIds = before
    recruits[old], recruits[new], roster[old] = nil, nil, nil
end

-- (2026-12-17) a New squad whose squadmate's character could not be made: the launcher's setting is no answer
do
    local was = xi.recruits.newBodies
    xi.recruits.newBodies = function() return true end
    local refused, line = F.refuseClassic(me, { name = 'Old' }), told(me)
    check(refused == true and line:find('Old stays home: it has no character now, and a Trust cannot join an alliance.', 1, true) ~= nil and not line:find('launcher', 1, true), 'a New squad: the true reason: ' .. line)
    local wasComes = xi.recruits.comesNew
    xi.recruits.comesNew = function() return false end
    local ok, why = F.summon(me, { kind = 'mate', show = 'Old', mate = { slot = 1 } })
    check(ok == false and why == 'Old cannot get its character now (no bot players run in this world).', 'called from the line-up: the same: ' .. tostring(why))
    xi.recruits.newBodies, xi.recruits.comesNew = was, wasComes
end

-- an alliance invitation: its own player's is accepted, another's is not; a member that leads nothing is not asked here
check(F.onInvite(mira, 'Sprinkles') == true and mira.answered == true, 'a hidden leader accepts its player\'s alliance invitation')
check(F.onInvite(mira, 'Stranger') == true and mira.answered == false, 'and declines anyone else\'s')
check(F.onInvite(dax, 'Sprinkles') == false, 'a member that leads no party: a party invitation, as before')

-----------------------------------
-- repairs: a member in the wrong party is moved back, but not while items wait in a pool
-----------------------------------
leaveParty(dax)
BotJoinParty(dax.id, me.id) -- (as the zone-change rejoin of bots.lua would)
check(dax.party == me.party, 'Dax stands in party 1')
koten.pool = { { id = 4112 } }
ticks(3)
check(dax.party == me.party, 'the repair waits while a pool has items')
check(told(me):find('until the treasure pool is empty', 1, true) ~= nil, 'and the player is told once')
koten.pool = {}
ticks(F.LEAVE_WAIT + 3)
check(dax.party == mira.party, 'then Dax is back in party 2')

-- a recruit that logs in again returns to its party, not to the owner's own
leaveParty(tevik)
check(F.places(tevik, me) == true, 'squad_recruits.lua leaves a recruit of the alliance to this file')
ticks(2)
check(tevik.party == ulli.party, 'and it is joined to party 3 again')

-- commands are refused while items wait
me.pool = { { id = 4112 } }
F.command(me, { 'move', 'Dax', 'pt3' })
check(told(me):find('Items wait', 1, true) ~= nil and A.plan(me).lineup[2][3] == 'dax', 'move is refused while items wait')
F.command(me, { 'kick', 'Dax' })
check(told(me):find('Items wait', 1, true) ~= nil, 'kick is refused while items wait')
F.command(me, { 'breakup' })
check(told(me):find('Items wait', 1, true) ~= nil and A.formed(me), 'breakup is refused while items wait')
me.pool = {}

-----------------------------------
-- move and kick in a formed alliance; a leader that leaves is replaced
-----------------------------------
F.command(me, { 'move', 'Dax', 'pt3' })
ticks(F.LEAVE_WAIT + 3)
check(dax.party == ulli.party and A.partyOf(dax) == 3, 'move puts a member into the other party')

F.command(me, { 'kick', 'Mira' })
check(told(me):find('Mira left the alliance', 1, true) ~= nil and mira.party == nil, 'kick takes a bot out')
check(F.wanted(mira) == false, 'and it is free again')
ticks(F.LEAVE_WAIT + 3)
check(c.leaders[2] == pakuka.id and pakuka.party.leader == pakuka, 'the party\'s next member is its hidden leader now')
check(#pakuka.party.members == 1 and me:checkSoloPartyAlliance() == 2, 'a party of one stays in the alliance, as in the game')

-- a recruit called while the alliance stands gets the first party with room
local zed = recruit('Zed', true, 6)
check(F.places(zed, me) == true, 'a recruit called into a formed alliance is placed by this file')
ticks(2)
check(zed.party == me.party, 'in party 1 while it has room: ' .. partyNames(me))

-- (2026-12-20, the owner's decision) the game's own Remove (party menu, /pcmd kick) of a bot of party 1 in a formed alliance
-- (bots_party_keep.lua K.onKick calls F.kicked once the game took it out): as Send home for it, the repair does not put it
-- back, the line-up keeps its name (not called); "add" calls it again
do
    local filler = chars[F.find(me, 'Filler3').id]
    check(filler.party == me.party and F.wanted(filler) == true, '(game Remove) Filler3 is in party 1, wanted')
    leaveParty(filler) -- (control: out of the party with nothing told, the repair puts it back, as before the fix)
    ticks(F.LEAVE_WAIT + 3)
    check(filler.party == me.party, '(game Remove, control) a leave nobody was told of: the repair puts it back')
    leaveParty(filler) -- (the game's Remove)
    check(F.kicked(me, filler.id, 'Filler3') == true and F.wanted(filler) == false, '(game Remove) F.kicked: the run lets go of it')
    ticks(F.LEAVE_WAIT + 3)
    check(filler.party == nil, '(game Remove) the repair does not put it back: ' .. partyNames(me))
    local lined = false
    for _, name in ipairs(A.plan(me).lineup[1]) do
        lined = lined or name == 'filler3'
    end

    check(lined, '(game Remove) the line-up keeps its name: not called')
    F.command(me, { 'add', 'Filler3', 'pt1' })
    local said = told(me)
    check(said:find('Filler3 is called to pt1', 1, true) ~= nil and F.wanted(filler) == true, '(game Remove) add calls it again: ' .. said)
    ticks(F.LEAVE_WAIT + 3)
    check(filler.party == me.party, '(game Remove) and it is back in party 1: ' .. partyNames(me))
end

-- the leader of the alliance's party 2 is dismissed with the squad's own command
recruits[pakuka.id].out = 0
ticks(1)
check(F.wanted(pakuka) == false, 'a recruit dismissed with !squad dismiss leaves the alliance\'s members')
-- (fix 4, item 2) "add" for one lined up there that went home calls it, as "form" calls the line-up
do
    local lined = nil
    for n = 1, 3 do
        for _, name in ipairs(A.plan(me).lineup[n]) do
            lined = name == 'pakuka' and n or lined
        end
    end

    told(me)
    F.command(me, { 'add', 'Pakuka', string.format('pt%d', lined or 0) })
    local said = told(me)
    check(lined ~= nil and said:find(string.format('Pakuka is called to pt%d', lined), 1, true) ~= nil and recruits[pakuka.id].out == 1,
        'add for a lined-up member at home calls it: ' .. said)
    check(F.wanted(pakuka) == true, 'and the alliance wants it again')
    F.command(me, { 'add', 'Pakuka', string.format('pt%d', lined or 0) })
    check(told(me):find('is in pt', 1, true) ~= nil, 'once it is out: "in ptN already"')
    recruits[pakuka.id].out = 0
    ticks(1)
end


-----------------------------------
-- "join pt2" by tell
-----------------------------------
tells = {}
check(F.onTell(lone, 'Sprinkles', 'join my party') == false, '"join my party" stays with bots.lua')
check(F.onTell(lone, 'Sprinkles', 'hello there') == false, 'talk is not a join')
check(F.onTell(lone, 'Sprinkles', 'join pt2') == true, '"join pt2" is answered here')
check(tells[1] ~= nil and tells[1].text:find('pt2', 1, true) ~= nil, 'the bot says yes')
ticks(3)
check(lone.party == nil and A.partyOf(lone) == 2 and c.leaders[2] == lone.id, 'and is party 2 (alone there, it will lead it)')
tells = {}
recruits[mira.id] = { owner = 77, name = 'Mira', out = 1, off = 0 }
check(F.onTell(mira, 'Sprinkles', 'can you join party 3?') == true and tells[1].text:find('someone else', 1, true) ~= nil,
    'another player\'s squadmate says no')
recruits[mira.id] = nil
lone.battlefield = {}
tells = {}
check(F.onTell(dax, 'Sprinkles', 'join pt1') == true, 'a member asked to change party answers')
dax.battlefield = {}
tells = {}
F.onTell(dax, 'Sprinkles', 'join pt2')
check(tells[1].text:find('busy', 1, true) ~= nil, 'a bot in a battlefield is busy')
-- (review A, 6) the request is the whole tell; a number alone is a party now that there is an alliance
for _, line in ipairs({ 'join 2', 'join party 2', 'join pt 2', 'can you join pt2 please', 'please join party 3 now', 'Join PT2!' }) do
    tells = {}
    check(F.onTell(dax, 'Sprinkles', line) == true and #tells == 1 and tells[1].text:find('busy', 1, true) ~= nil,
        string.format('the tell "%s" is a request (answered: it is busy)', line))
end

tells = {}
for _, line in ipairs({ 'can you join 2 of us later', 'join party 2 of the raid', 'who will join pt2 then', 'join my party' }) do
    check(F.onTell(dax, 'Sprinkles', line) == false and #tells == 0, string.format('the tell "%s" is talk, also with an alliance', line))
end

dax.battlefield, lone.battlefield = nil, nil

-----------------------------------
-- the player changes areas: nothing is torn apart while the game rebuilds the parties
-----------------------------------
ticks(F.LEAVE_WAIT + 3)
local before = partyNames(ulli)
me.zone = 101
local saved = ulli.party.leader
ulli.party.leader = nil -- (its leader is between two areas)
ticks(F.ZONE_GRACE + 2)
check(partyNames(ulli) == before, 'members of a party whose leader is zoning stay in it')
ulli.party.leader = saved
for _, e in pairs(world) do
    e.zone = 101
end

-- (realistic travel) the leader alone is between two areas, on its way to you: its party is not taken apart, nor when it is back
ticks(F.ZONE_GRACE + F.REPAIR_FOR + 1)
do
    local lead, online, leave, leaves = ulli.party.leader, BotIsOnline, BotLeaveParty, 0
    before = partyNames(ulli)
    BotLeaveParty = function(id)
        leaves = leaves + 1
        return leave(id)
    end

    BotIsOnline = function(id)
        return id ~= lead.id and online(id)
    end

    ulli.party.leader, world[lead.id] = nil, nil
    ticks(3)
    BotIsOnline = online
    ulli.party.leader, world[lead.id] = lead, lead
    ticks(5)
    BotLeaveParty = leave
    check(leaves == 0 and partyNames(ulli) == before, string.format('a leader that crosses a zone line on its way: nobody leaves (%d left)', leaves))
end

local transient
-- (fix 4, item 11) a party out of the alliance for a moment of the repair ("three parties already" right after a change
-- of area) is not news; said once it lasts F.ISSUE_HOLD seconds
transient = function(seconds)
    local p3 = ulli.party
    for i, other in ipairs(p3.alliance) do
        if other == p3 then
            table.remove(p3.alliance, i)
        end
    end

    p3.alliance = nil
    local gameJoin = BotAllianceJoin
    BotAllianceJoin = function()
        return false, 'full'
    end

    told(me)
    ticks(seconds)
    BotAllianceJoin = gameJoin
    local said = told(me)
    ticks(2)
    return said
end

do
    local brief = transient(5)
    check(brief:find('cannot join the alliance', 1, true) == nil and ulli.party.alliance ~= nil, 'a join that fails for 5 s is not said, and the party is back in: ' .. brief)
    local lasting = transient(F.ISSUE_HOLD + 3)
    local _, times = lasting:gsub('cannot join the alliance: your alliance has three parties already', '')
    check(times == 1, 'one that lasts is said once: ' .. lasting)
    told(me)
end

-----------------------------------
-- death and recovery
-----------------------------------
local st = states[dax.id]
dax.alive = false
check(F.staysDown(dax, me) == true, 'a dead member of the alliance waits')
-- (2026-12-17, soak) its player is in another area: it does not lie there for good
do
    local zone, planned = me.zone, xi.bots.planned
    me.zone = zone + 1
    check(F.staysDown(dax, me) == false, 'its player left the area: its wait ends at its Home Point, and it comes to him')
    dax.battlefield = {}
    check(F.staysDown(dax, me) == false, 'also out of a battlefield he has left')
    me.zone = zone
    check(F.staysDown(dax, me) == true, 'he is in the area, the alliance stands: it waits')
    xi.bots.planned = function() return true end
    check(F.staysDown(dax, me) == false, 'with plans: he is out of the battlefield: Wait for Raise')
    me.battlefield = {}
    check(F.staysDown(dax, me) == true, 'with plans: he is in there too, it could not come back: it waits')
    me.zone = zone + 1
    check(F.staysDown(dax, me) == false, 'with plans: he left: Wait for Raise')
    me.zone, me.battlefield, dax.battlefield = zone, nil, nil
    check(F.staysDown(dax, me) == false, 'with plans in the open: Wait for Raise, in an alliance too')
    xi.bots.planned = planned
end

dax.alive = true
F.raised(dax, st, me)
dax.effects[xi.effect.WEAKNESS] = true
check(st.allyRecover ~= nil, 'raised in an alliance: it recovers')
check(F.turn(dax, st, me) == true and healing[dax.id] == true, 'weak and no recovery mark: it rests where it is')
A.plan(me).zones[101] = { marks = { recovery = { x = 50, y = 0, z = 50 } }, routes = {}, layouts = {} }
check(F.turn(dax, st, me) == true and walked[dax.id] ~= nil and walked[dax.id].x == 50, 'with a recovery mark it walks there')
dax.pos = { x = 50, y = 0, z = 51, rot = 0 }
check(F.turn(dax, st, me) == true and healing[dax.id] == true, 'and rests at the mark')
F.callIn(dax)
check(F.turn(dax, st, me) == false and st.allyRecover == nil and healing[dax.id] == false, 'a call ends its recovery: it stands up')
-- (soak 2026-12-14) one that can Raise stays up while a member lies dead near it: resting left its Raise rows no target
F.raised(dax, st, me)
dax.effects[xi.effect.WEAKNESS] = true
dax.mp = 200
do
    local fallen = nil
    for _, member in ipairs(A.all(me)) do
        if fallen == nil and member.id ~= dax.id then
            fallen = member
        end
    end

    fallen.alive, fallen.pos = false, { x = 52, y = 0, z = 51, rot = 0 }
    -- (fix 5, review 3-B finding 2) only a raiser stays up: a Warrior (no Raise row) rests
    check(F.turn(dax, st, me) == true and healing[dax.id] == true, '(fix 5) a member whose rules do not raise rests though one lies dead near it')
    dax.job = A.JOB_ID.whm
    A.ensure(me).auto, A.ensure(me).autoAt = nil, nil
    check(F.turn(dax, st, me) == true and healing[dax.id] == false and st.allyRecover ~= nil, 'raised weak near a fallen member, with the MP for a Raise: it stays up for the Raise, still recovering')
    -- (round 7) weakness doubles the recast: with every Raise on recast it rests and regains MP, then stands once one is ready
    dax.recasts = { [xi.magic.spell.RAISE] = true, [xi.magic.spell.RAISE_II] = true, [xi.magic.spell.RAISE_III] = true }
    check(F.turn(dax, st, me) == true and healing[dax.id] == true and st.allyRecover ~= nil, '(round 7) a weak raiser with every Raise on recast rests though one lies dead near it')
    dax.recasts[xi.magic.spell.RAISE_II] = nil
    check(F.turn(dax, st, me) == true and healing[dax.id] == false, '(round 7) one Raise off recast: it stands for the Raise')
    dax.recasts = nil
    fallen.alive = true
    -- the player lying dead counts too (A.all leaves the player out)
    F.turn(dax, st, me)
    check(healing[dax.id] == true, '(nobody down: it sat down)')
    local mePos, meAlive = me.pos, me.alive
    me.alive, me.pos = false, { x = 51, y = 0, z = 50, rot = 0 }
    check(F.turn(dax, st, me) == true and healing[dax.id] == false, '(fix 5) the player lies dead near it: the raiser stays up')
    me.alive, me.pos = meAlive, mePos
    dax.job = nil
    A.ensure(me).auto, A.ensure(me).autoAt = nil, nil
end

check(F.turn(dax, st, me) == true and healing[dax.id] == true, 'nobody down: it sits down')
-- (2026-12-17, the owner) the row "Weakness": rest or act, an order, a tactic or the Defaults; with no row as before
do
    local callsBefore, said = A.calls, nil
    A.calls = setmetatable({ planValue = function(_, _, key) return key == 'weakness' and said or nil end }, { __index = callsBefore or {} })
    check(F.weakness(dax, me) == 'rest', 'without plans: it rests in an alliance, as before')
    said = 'act'
    check(F.turn(dax, st, me) == false and st.allyRecover == nil and healing[dax.id] == false, 'Weakness "act": it gets up and fights on')
    F.raised(dax, st, me)
    check(st.allyRecover == nil, '... and does not rest when it is raised')
    local formed = A.formed
    A.formed = function() return false end
    said = nil
    check(F.weakness(dax, me) == 'act', 'without plans, in a plain party: it acts, as before')
    A.calls.plansFor = function() return true end
    check(F.weakness(dax, me) == 'rest', '... with plans a member the rows have not reached yet: a new plan\'s row, in a plain party too')
    A.calls.plansFor = nil
    said = 'rest'
    F.raised(dax, st, me)
    check(st.allyRecover ~= nil and F.turn(dax, st, me) == true and healing[dax.id] == true, 'Weakness "rest" in a plain party: it rests too')
    local myPlace = me.pos
    me.pos = dax.pos
    -- its rules run while it sits: it is marked for the engine, not disturbed in a cast, and sits again a moment after
    local marked, casting, castBefore = 0, false, xi.bots.isCasting
    xi.bots.restRules = function() marked = marked + 1 return true end
    xi.bots.REST_AGAIN = 4
    xi.bots.isCasting = function() return casting end
    casting, healing[dax.id], dax.animation = true, false, xi.animation.NONE
    check(F.turn(dax, st, me) == true and healing[dax.id] == false and marked == 1, 'it cures somebody: it is left to it')
    casting = false
    F.turn(dax, st, me)
    check(healing[dax.id] == false, '... stays up a moment')
    clock = clock + 5
    F.turn(dax, st, me)
    check(healing[dax.id] == true, '... and sits down again')
    -- you walk on: it gets up, comes along, and rests again where you stop
    local follows, followBefore = nil, BotFollow
    BotFollow = function(_, whom, near) follows = { whom, near } end
    local oldPos, myPos, engagedBefore = dax.pos, me.pos, me.engaged
    local zonesBefore = A.plan(me).zones
    A.plan(me).zones = {}
    local at = myPos or { x = 0, y = 0, z = 0, rot = 0 }
    local function away(yalms) dax.pos = { x = at.x + yalms, y = at.y or 0, z = at.z, rot = 0 } end
    away(8)
    dax.animation = xi.animation.HEALING
    healing[dax.id] = true
    check(F.turn(dax, st, me) == true and follows == nil and healing[dax.id] == true, 'weak, I am 8 yalms away: it rests on')
    away(20)
    check(F.turn(dax, st, me) == true and follows ~= nil and follows[1] == me and healing[dax.id] == false, '20 yalms: it gets up and comes along')
    follows = nil
    away(8)
    check(F.turn(dax, st, me) == true and follows ~= nil, '... all the way')
    follows, dax.animation = nil, xi.animation.NONE
    away(3)
    check(F.turn(dax, st, me) == true and follows == nil and healing[dax.id] == true, '... and rests again where I stopped')
    away(20)
    st.markHold = true
    check(F.turn(dax, st, me) == true and follows == nil, 'one with a mark of its own stays there')
    st.markHold = nil
    -- (2026-12-17, soak) a recovery mark 34 yalms from me, alive and not fighting: it goes there, sits, and stays. A second a turn, 5 yalms each
    do
        local goal, orders, moveBefore, stopBefore, movingBefore = nil, 0, BotMoveTo, BotStop, BotIsMoving
        BotMoveTo = function(_, x, y, z) goal, orders = { x = x, y = y, z = z, near = 0 }, orders + 1 return true end
        BotFollow = function(_, whom, near) goal, orders = { whom = whom, near = near }, orders + 1 end
        BotStop = function() goal = nil end
        BotIsMoving = function() return goal ~= nil end
        local function from(to) return math.sqrt((dax.pos.x - to.x) ^ 2 + (dax.pos.z - to.z) ^ 2) end
        local function turns(n)
            orders = 0
            for _ = 1, n do
                clock = clock + 1
                F.turn(dax, st, me)
                dax.animation = healing[dax.id] and xi.animation.HEALING or xi.animation.NONE
                local to = goal ~= nil and (goal.whom ~= nil and goal.whom.pos or goal) or nil
                local d = to ~= nil and from(to) or 0
                if d > (goal ~= nil and goal.near or 0) then
                    local step = math.min(5, d - goal.near) / d
                    dax.pos = { x = dax.pos.x + (to.x - dax.pos.x) * step, y = 0, z = dax.pos.z + (to.z - dax.pos.z) * step, rot = 0 }
                elseif goal ~= nil and goal.whom == nil then
                    goal = nil
                end
            end
        end

        local mark = { x = at.x + 34, y = 0, z = at.z }
        local function set(on)
            A.plan(me).zones = on and { [dax:getZoneID()] = { marks = { recovery = mark }, routes = {}, layouts = {} } } or {}
        end

        st.allyComes = nil
        healing[dax.id], dax.animation = false, xi.animation.NONE
        away(10)
        set(true)
        turns(15)
        check(from(mark) <= F.RECOVER_NEAR and healing[dax.id] == true, string.format('a mark 34 yalms from me: it arrives and sits (%.0f yalms from it)', from(mark)))
        turns(150)
        check(orders == 0 and healing[dax.id] == true and from(mark) <= F.RECOVER_NEAR, string.format('... and stays there, sitting, no walk ordered again (%d)', orders))
        -- the mark goes while it sits there: it comes to me, as without one
        set(false)
        turns(20)
        check(from(at) <= F.WEAK_NEAR + 1 and healing[dax.id] == true, string.format('the mark removed: it comes along and rests by me (%.0f yalms)', from(at)))
        -- the mark is set while it is on its way to me
        away(60)
        turns(3)
        check(st.allyComes == true and healing[dax.id] == false, '(on its way to me)')
        set(true)
        turns(15)
        check(st.allyComes == nil and from(mark) <= F.RECOVER_NEAR and healing[dax.id] == true, 'the mark set on its way to me: it turns to the mark and rests there')
        turns(60)
        check(orders == 0, 'and stays')
        -- and set where it passes by: it stops there, the follow ends
        set(false)
        turns(2)
        check(st.allyComes == true, '(on its way again)')
        mark = { x = dax.pos.x, y = 0, z = dax.pos.z }
        set(true)
        turns(30)
        check(goal == nil and orders == 0 and from(mark) <= F.RECOVER_NEAR and healing[dax.id] == true, 'the mark set where it walks: it stops there and sits')
        -- removed on its way to the mark
        mark = { x = at.x + 34, y = 0, z = at.z }
        away(14)
        turns(2)
        set(false)
        turns(20)
        check(from(at) <= F.WEAK_NEAR + 1 and healing[dax.id] == true, 'the mark removed on the way there: it comes along with me')
        BotMoveTo, BotStop, BotIsMoving = moveBefore, stopBefore, movingBefore
        st.allyComes = nil
    end

    A.plan(me).zones = zonesBefore
    dax.pos, me.pos, me.engaged, BotFollow = oldPos, myPos, engagedBefore, followBefore
    me.pos = myPlace
    xi.bots.restRules, xi.bots.isCasting = nil, castBefore
    A.calls, A.formed = callsBefore, formed
    F.raised(dax, st, me)
end

dax.mp = 0
F.callIn(dax)
F.turn(dax, st, me)
-- (2026-12-14, review 2-B finding 4) only a call that moves or engages it calls it in
F.raised(dax, st, me)
dax.effects[xi.effect.WEAKNESS] = true
A.setCall(me, { dax }, 'hold', { melee = true, magic = true })
A.clearCall(me, { dax }, 'hold')
A.setTactic(me, { dax }, 'air', true)
A.reset(me, { dax }, true)
A.setCall(me, { dax }, 'keepasleep', 4242)
A.clearCall(me, { dax }, 'keepasleep')
check(st.allyCalled == nil and F.turn(dax, st, me) == true, 'holds, tactics, reset (actions), a keep asleep ending: it keeps resting (2026-12-16: no sleep adds switch)')
A.setCall(me, { dax }, 'away', 15)
check(st.allyCalled == true and F.turn(dax, st, me) == false and st.allyRecover == nil, 'a position call calls it in')
A.clearCall(me, { dax }, 'away')
F.raised(dax, st, me)
A.reset(me, { dax }, false)
check(st.allyCalled == true and F.turn(dax, st, me) == false, '"reset all" calls it in')
F.raised(dax, st, me)
dax.effects[xi.effect.WEAKNESS] = nil
check(F.turn(dax, st, me) == false and st.allyRecover == nil, 'so does the end of its weakness')
local solo = character(2, 'Visitor', false)
local pal = bot('Pal', true)
BotJoinParty(pal.id, solo.id)
pal.battlefield, solo.battlefield = {}, {}
check(F.staysDown(pal, solo) == true, 'in a battlefield a fallen bot of a single party waits too')
pal.battlefield, solo.battlefield = nil, nil
check(F.staysDown(pal, solo) == false, 'outside one, today\'s timers')
F.raised(pal, states[pal.id], solo)
check(states[pal.id].allyRecover == nil, 'raised in a single party: no recovery')

-----------------------------------
-- breakup: bots leave, squadmates beyond the room of party 1 go home
-----------------------------------
F.command(me, { 'add', 'Mira', 'pt2' })
F.command(me, { 'kick', 'Filler3' }) -- (one place free in party 1)
ticks(3)
told(me)
local inOne = #me.party.members
F.command(me, { 'breakup' })
local ended = told(me)
check(ended:find('The alliance has ended', 1, true) ~= nil, 'breakup ends the alliance')
check(A.formed(me) == false and F.runs[me.id] == nil, 'alliance.lua is told, the run is gone')
check(me:checkSoloPartyAlliance() == 1 and #me.party.members == inOne, 'the game has no alliance; party 1 is as it was')
check(mira.party == nil and lone.party == nil, 'the bots of parties 2 and 3 left their parties')
check(dax.party == me.party, 'a bot that had asked for party 1 stays with the player')
check(world[ulli.id] ~= nil and recruits[ulli.id].out == 1, 'a squadmate with room in party 1 stays out (its own tick joins it)')
check(ended:find('they went home', 1, true) ~= nil and recruits[tevik.id].out == 0, 'the squadmates beyond that room went home: ' .. ended)
check(recruits[tevik.id].quietDismiss == true, '(fix 4) quietly: the breakup names them in its one line, no "goes home" each')
check(#A.plan(me).lineup[3] > 0, 'the line-up is kept')
check(F.wanted(dax) == false and F.staysDown(dax, me) == false, 'after the end nothing holds the bots')
-- (2026-12-14, soak S) a recruit of the saved line-up's pt2 / pt3: after the player's own breakup it joins his party as before;
-- with no alliance formed after a restart (no run, no breakup remembered) it waits for the next form, silently
local function linedUpIn(name)
    for n = 1, 3 do
        for _, listed in ipairs(A.plan(me).lineup[n]) do
            if listed == name then
                return n
            end
        end
    end

    return nil
end

local later = linedUpIn('ulli')
check(later == 2 or later == 3, 'ulli is lined up for pt2 or pt3: ' .. tostring(later))
check(F.places(ulli, me) == false, 'after breakup a recruit of pt2 / pt3 joins the player\'s party as before')
check(me:getCharVar(F.FORMED_VAR) == 0, '(fix 8) the breakup clears the formed mark')
-- (fix 5, review 3-B finding 1) a line-up that is not formed never holds a member back from the player's own party
check(F.places(ulli, me) == false, '(fix 5) after a restart (no run) a recruit of pt2 / pt3 of a line-up not formed joins the player\'s party as in a plain party')
-- (2026-12-14, the owner: "what if I didn't want to play in an alliance right now, why would my other squadmates be standing
-- around?") (2026-12-19, the owner's decision: a restart forms it again, F.restore, tested below) the end of a long absence
-- while another player kept the world going (F.AWAY_END, F.awayEnded) still ends it: the log in with the formed mark set ends it. pt1 members out join his party while it has room; pt2 / pt3 members out, and pt1 members beyond
-- the room, go home quietly; one line says how many; the mark is 0; nothing waits. (Replaces fix rounds 8 and 11: waiting.)
do
    local timers = {}
    me.timer = function(self, ms, fn)
        timers[#timers + 1] = { ms = ms, fn = fn }
    end

    local function runTimers(ms)
        local kept = {}
        for _, t in ipairs(timers) do
            if ms == nil or t.ms == ms then
                t.fn(me)
            else
                kept[#kept + 1] = t
            end
        end

        timers = kept
    end

    local firstOf1 = A.plan(me).lineup[1][1]
    local pt1Bot, others = nil, {}
    for id, e in pairs(chars) do
        if firstOf1 ~= nil and string.lower(e.name) == firstOf1 then
            pt1Bot = e
        end

        local n = recruits[id] ~= nil and recruits[id].owner == 1 and linedUpIn(string.lower(e.name)) or nil
        if (n == 2 or n == 3) and e ~= ulli then
            others[#others + 1] = e
        end
    end

    local function outAgain(e)
        recruits[e.id].out, roster[e.id].online, world[e.id], recruits[e.id].quietDismiss = 1, true, e, nil
        leaveParty(e)
    end

    outAgain(ulli)
    local stranger = { getID = function() return 9999 end, getName = function() return 'Unlisted' end }
    me:setCharVar(F.FORMED_VAR, 1)
    F.ended[me.id] = nil
    F.awayEnded[me.id] = true -- (2026-12-19: it ended while he was away; a restart alone forms it again)
    told(me)
    -- a recruit may ask before the log in hook has run: it ends the alliance all the same
    check(F.places(ulli, me) == true and me:getCharVar(F.FORMED_VAR) == 0, '(restart) a pt2 / pt3 member out: held from the party, the mark is 0 at once')
    F.loginNote(me) -- (the log in hook after it: the same ending, not a second one)
    check(F.ended[me.id] ~= nil and F.ended[me.id].home == 1 and #timers == 2, '(restart) the log in hook after it changes nothing: one ending, one line to come')
    check(F.places(ulli, me) == true and F.places(ulli, me) == true and F.ended[me.id].home == 1, '(restart) a pt2 / pt3 member goes home, counted once')
    runTimers(100)
    check(recruits[ulli.id].out == 0 and recruits[ulli.id].quietDismiss == true, '(restart) it goes home quietly, as a dismissed squadmate')
    check(pt1Bot ~= nil and F.places(pt1Bot, me) == false, '(restart) a pt1 member joins the player\'s party while it has room: ' .. tostring(firstOf1))
    check(F.places(stranger, me) == false, '(restart) a recruit not lined up joins the player\'s party as before')
    -- pt1 beyond the room: the party is full
    local pt1Out = nil
    for _, e in pairs(chars) do
        if recruits[e.id] ~= nil and recruits[e.id].owner == 1 and linedUpIn(string.lower(e.name)) == 1 and e.party ~= me.party then
            pt1Out = e
        end
    end

    if pt1Out == nil then
        pt1Out = pt1Bot
        leaveParty(pt1Bot)
    end

    local extra = {}
    while #me:getParty() < F.PARTY_MAX do
        extra[#extra + 1] = { getID = function() return 8000 + #extra end, getName = function() return 'Seat' end }
        me.party.members[#me.party.members + 1] = extra[#extra]
    end

    check(F.places(pt1Out, me) == true and F.ended[me.id].home == 2, string.format('(restart) a pt1 member beyond the party\'s room goes home too, counted in the same line (%s, party %d, home %d)',
        tostring(pt1Out.name), #me:getParty(), F.ended[me.id].home))
    for i = #me.party.members, 1, -1 do
        for _, seat in ipairs(extra) do
            if me.party.members[i] == seat then
                table.remove(me.party.members, i)
            end
        end
    end

    runTimers(100)
    runTimers(F.LOGIN_NOTE * 1000)
    local said = told(me)
    local _, count = said:gsub('%[Alliance%]', '')
    check(count == 1 and said:find('Your alliance ended when you left: 2 members went home. Your line-up is saved: !squad alliance form calls it together again.', 1, true) ~= nil and
        #said <= 150, '(restart) one line, within the chat limit: ' .. said)
    check(F.waiting == nil and F.waitSaid == nil and F.brokeUp == nil, '(restart) nothing waits any more: no waiting state is kept')
    clock = clock + F.ENDED_FOR + 1
    outAgain(ulli)
    check(F.places(ulli, me) == false, '(restart) after the minute a member of pt2 / pt3 joins as in a plain party')
    -- nobody had to go home: the line only says the line-up is saved; a member lined up at home is not called
    local outBefore = 0
    for _, e in pairs(recruits) do
        outBefore = outBefore + (e.owner == 1 and e.out or 0)
    end

    me:setCharVar(F.FORMED_VAR, 1)
    F.awayEnded[me.id] = true
    F.loginNote(me)
    local outAfter = 0
    for _, e in pairs(recruits) do
        outAfter = outAfter + (e.owner == 1 and e.out or 0)
    end

    check(outAfter == outBefore and F.runs[me.id] == nil, '(restart) the log in calls nobody (a member at home stays home) and forms nothing')
    runTimers(F.LOGIN_NOTE * 1000)
    said = told(me)
    check(said:find('Your alliance ended when you left. Your line-up is saved', 1, true) ~= nil and me:getCharVar(F.FORMED_VAR) == 0,
        '(restart) with nobody sent home the line says the line-up is saved: ' .. said)
    -- no formed mark: nothing at all
    F.loginNote(me)
    check(#timers == 0, '(restart) no formed mark: no line, nothing ends')
    runTimers()
    -- a relog while the server runs: the run stands and is waited for; the mark stays
    me:setCharVar(F.FORMED_VAR, 1)
    F.runs[me.id] = { id = me.id, state = 'formed', want = {}, names = {}, seq = 0, awayAt = clock }
    F.loginNote(me)
    check(me:getCharVar(F.FORMED_VAR) == 1 and #timers == 0, '(relog) a run that stands: nothing ends, the mark stays')
    F.runs[me.id] = nil
    me:setCharVar(F.FORMED_VAR, 0)
    recruits[ulli.id].out, roster[ulli.id].online, world[ulli.id] = 0, false, nil
    leaveParty(ulli)
    me.timer = nil
    F.ended[me.id] = nil
end

-----------------------------------
-- a form that cannot work: a party of one, and the end by the game's own command
-----------------------------------
local you = character(3, 'Other', false)
local a1 = bot('Aone', true)
local a2 = bot('Atwo', true)
local a3 = bot('Athree', true)
F.command(you, { 'add', 'Aone', 'pt1' })
F.command(you, { 'add', 'Atwo', 'pt2' })
told(you)
F.command(you, { 'form' })
local why = told(you)
check(why:find('a party of one cannot join an alliance', 1, true) ~= nil and F.runs[you.id] == nil, 'a party of one is reported: ' .. why)
check(A.formed(you) == false, 'and no alliance is formed')
F.command(you, { 'add', 'Athree', 'pt2' })
F.command(you, { 'form' })
ticks(3)
check(A.formed(you) and partyNames(a2) == 'Atwo Athree' and you:checkSoloPartyAlliance() == 2, 'with two in party 2 it forms')
A.setCall(you, A.all(you), 'hold2hr', true)
BotAllianceBreakup(you.id) -- (/acmd breakup in the client)
clock = clock + F.REPAIR_FOR + F.ZONE_GRACE
ticks(F.BROKEN_AFTER + 1)
check(A.formed(you) == false and F.runs[you.id] == nil, 'the game\'s own breakup ends it here too')
check(told(you):find('The alliance has ended', 1, true) ~= nil, 'and the player is told')
check(a2.party == nil and a1.party == you.party, 'the bots of party 2 are let go; party 1 stays')

-----------------------------------
-- the hooks in the shared files, cut out of the real files
-----------------------------------
local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()

    return (text:gsub('\r\n', '\n'))
end

local function cut(text, from, to, name)
    local a = assert(text:find(from), name .. ': start not found')
    local _, b = text:find(to, a)
    assert(b, name .. ': end not found')

    return text:sub(a, b)
end

local botsSrc = readAll(root .. '/modules/custom/lua/bots.lua')
local recruitsSrc = readAll(root .. '/modules/custom/lua/squad_recruits.lua')
local squadSrc = readAll(root .. '/modules/custom/lua/squad.lua')

-- bots.lua realLeader: the hunt leader exception first, then alliance.lua's controller
local realLeader = assert((loadstring or load)(string.format('local state = ...\n%s\nreturn realLeader',
    cut(botsSrc, 'local function realLeader%(bot%)', '\nend\n', 'realLeader'))))(states)
local b1 = bot('Bone', true)
local b2 = bot('Btwo', true)
local b3 = bot('Bthree', true)
local b4 = bot('Bfour', true)
F.command(me, { 'kick', 'Mira' })
F.command(me, { 'kick', 'Dax' })
F.command(me, { 'kick', 'Pakuka' })
F.command(me, { 'kick', 'Lone' })
F.command(me, { 'add', 'Bone', 'pt2' })
F.command(me, { 'add', 'Btwo', 'pt2' })
for _, name in ipairs({ 'ulli', 'tevik', 'yotri' }) do
    F.command(me, { 'kick', name })
end

F.command(me, { 'add', 'Bthree', 'pt3' })
F.command(me, { 'add', 'Bfour', 'pt3' })
told(me)
F.command(me, { 'form' })
ticks(4)
check(A.formed(me) and b2.party.leader == b1, 'a second alliance forms after the first ended: ' .. told(me))
do
    -- (review) from when that wait counts: the dead branch of bots.lua, a second a turn. It fell 300 s ago; its wait is 180
    local branch = cut(botsSrc, '        local wait = leader and %(xi%.bots%.raiseWait', '            st%.deadAt, st%.deadWait = nil, nil\n', 'the dead branch')
    local turn = assert((loadstring or load)(string.format([[
        local os, partyCanRaise, DEAD_WITH_YOU, DEAD_NO_RAISE, BotHomepoint, okR, offered, holding = ...
        return function(bot, st, leader)
        %s
                return 'home'
            end
            return 'waits'
        end
    ]], branch)))({ time = function() return clock end }, function() return true end, 180, 30, function() end, true, false, false)
    local waitBefore, nearBefore, plans = xi.bots.raiseWait, xi.bots.raiseNear, false
    local zone, plannedBefore = me.zone, xi.bots.planned
    xi.bots.planned = function() return plans end
    xi.bots.raiseWait = function() return plans and 180 or nil end
    xi.bots.raiseNear = function() return false end
    local down = {}
    local function lies(seconds)
        for n = 1, seconds do
            clock = clock + 1
            if turn(b2, down, me) == 'home' then
                return n
            end
        end

        return nil
    end

    down.deadAt = clock
    check(lies(300) == nil, 'no plans, its player in the area: it lies there')
    me.zone = zone + 1
    check(lies(10) == nil, 'he crosses the zone line for 10 seconds: it lies on, though it fell 310 seconds ago')
    me.zone = zone
    check(lies(60) == nil, 'he is back')
    me.zone = zone + 1
    check(lies(170) == nil, 'he left again: the wait starts anew')
    local n = lies(30)
    check(n ~= nil and n <= 11, 'and ends 180 seconds after he left')
    me.zone = zone
    plans, down = true, { deadAt = clock }
    n = lies(400)
    check(n == 180, 'with plans: Wait for Raise, from its fall: ' .. tostring(n))
    xi.bots.raiseWait, xi.bots.raiseNear = waitBefore, nearBefore
    xi.bots.planned = plannedBefore
end

local found = realLeader(b2)
check(found ~= nil and found:getID() == me.id, 'bots.lua realLeader: a bot of party 2 finds its player across the alliance')
local far = recruit('Far', true, 9)
local owner = A.controllerOf(far)
check(owner ~= nil and owner:getID() == me.id and realLeader(far) == nil,
    'bots.lua realLeader: a squadmate that is not in its owner\'s party or alliance has no leader yet, as before')
states[b3.id].hunt = { leaderOf = true }
check(realLeader(b4) == nil, 'bots.lua realLeader: a bot whose party leader leads a hunt of bots keeps to that plan')
states[b3.id].hunt = nil
check(botsSrc:find('xi%.bots%.state = function%(id%)\n    return state%[id%]\nend') ~= nil, 'bots.lua exports xi.bots.state(id)')
check(botsSrc:find('xi%.alliance%.form%.staysDown%(bot, leader%)') ~= nil and botsSrc:find('xi%.alliance%.form%.keepsLead%(bot, leader%)') ~= nil,
    'bots.lua asks before a fallen bot goes home and before the leader hand-back')
check(botsSrc:find('local around = xi%.v2%.party%.alliancesOn%(%) and bot:getAlliance%(%) or bot:getParty%(%)\n    for _, m in pairs%(around or {}%) do') ~= nil,
    'bots.lua counts raisers across the alliance')

-- squad_recruits.lua inParty: with its owner anywhere in the owner's alliance
local inParty = assert((loadstring or load)(string.format('%s\nreturn inParty',
    cut(recruitsSrc, 'local function inParty%(bot, owner%)', '\nend\n', 'inParty'))))()
check(inParty(b4, me) == true and inParty(oriel, me) == true, 'squad_recruits.lua inParty: party 3 and party 1 are "with the owner"')
check(inParty(a2, me) == false, 'squad_recruits.lua inParty: a bot elsewhere is not')
check(recruitsSrc:find('xi%.alliance%.form%.places%(bot, owner%)') ~= nil, 'the join tick asks alliance_form.lua first')

-- squad.lua xi.squad.callRoom: the party's room, or the alliance's
local callRoom = assert((loadstring or load)(string.format('local MAX_ACTIVE = 5\n%s',
    cut(squadSrc, 'xi%.squad%.callRoom = function', '\nend\n', 'callRoom'))))
callRoom()
check(xi.squad.callRoom(solo) == 6 - 2 and xi.squad.callRoom(solo, 1) == 5, 'squad.lua callRoom: a single party has six places')
check(xi.squad.callRoom(me) == F.room(me) and F.room(me) == 18 - #me:getAlliance(), 'squad.lua callRoom: in an alliance, eighteen')
check(F.room(me, true) > F.room(me), 'for a preset the player\'s own squadmates count as free again')
check(squadSrc:find('if action == \'alliance\' then') ~= nil, 'squad.lua has the !squad alliance branch')

-----------------------------------
-- a party's name
-----------------------------------
told(me)
F.command(me, { 'name', 'pt2', 'North' })
check(told(me):find('pt2 is north now', 1, true) ~= nil and A.partyName(me, 2) == 'north' and F.partyWord(me, { 'north' }, 1) == 2, '!squad alliance name pt2 North: the party has a name, usable where pt2 is')
F.command(me, { 'name', 'pt3', 'tanks' })
check(told(me):find('pt3 is not named: tanks is a role', 1, true) ~= nil and A.partyName(me, 3) == 'pt3', 'a role is refused as a party name, with the reason')
F.command(me, { 'name', 'pt3', 'north' })
check(told(me):find('north is pt2', 1, true) ~= nil, 'so is a name another party has')
F.command(me, { 'name', 'north', 'off' })
check(told(me):find('pt2 has no name of its own now', 1, true) ~= nil and A.partyName(me, 2) == 'pt2', 'name pt2 off takes it away (the party is named by its name too)')
F.command(me, { 'name', 'pt2' })
check(told(me):find('!squad alliance name', 1, true) ~= nil, 'name without a name says how')

-----------------------------------
-- an invitation to a bot that leads a party, from a player who never used alliances
-----------------------------------
local c1 = bot('Cone', true)
local c2 = bot('Ctwo', true)
BotJoinParty(c2.id, c1.id)
check(c1.party.leader == c1 and F.onInvite(c1, 'Visitor') == false and c1.answered == nil, 'a bot that leads a party of bots and is in no alliance: the invitation is bots.lua\'s, as before')
check(F.onInvite(b1, 'Other') == true and b1.answered == false, 'a leader of a party of your alliance declines another player\'s invitation')
check(F.onInvite(b1, 'Sprinkles') == true and b1.answered == true, 'and accepts yours')
leaveParty(c2)
leaveParty(c1)

-----------------------------------
-- a squadmate and a bot player with one name
-----------------------------------
local twin = bot('Sable', true)
squads[me.id] = { { name = 'Sable', slot = 4, new = true } }
told(me)
F.command(me, { 'add', 'Sable', 'pt3' })
local two = told(me)
check(two:find('Two are called Sable', 1, true) ~= nil and two:find('slot, 4', 1, true) ~= nil and F.runs[me.id].want[twin.id] == nil and F.runs[me.id].names.sable == nil, 'neither is out with you: you are asked which, with the squadmate\'s slot: ' .. two)
tells = {}
check(F.onTell(twin, 'Sprinkles', 'join pt3') == true and tells[1].text:find('pt3', 1, true) ~= nil and F.runs[me.id].want[twin.id] ~= nil, 'the tell "join pt3" means the bot it reached')
ticks(F.LEAVE_WAIT + 3)
check(twin.party == b3.party, 'and it joins party 3')
F.command(me, { 'move', 'Sable', 'pt2' })
check(told(me):find('Sable: pt2', 1, true) ~= nil and F.runs[me.id].want[twin.id].party == 2, 'now one of the two is out with you: the name means that one')
F.command(me, { 'add', '4', 'pt3' })
check(told(me):find('Sable: pt3', 1, true) ~= nil and F.runs[me.id].names.sable == 3 and squadCalls[#squadCalls] == 'call 4', 'a number is a squadmate\'s slot: the squadmate is called for party 3')
F.command(me, { 'add', '9', 'pt3' })
check(told(me):find('No squadmate is in slot 9', 1, true) ~= nil, 'a slot nobody is in')
F.runs[me.id].names.sable = nil
squads[me.id] = nil
for i = #A.plan(me).lineup[3], 1, -1 do
    if A.plan(me).lineup[3][i] == 'sable' then
        table.remove(A.plan(me).lineup[3], i)
    end
end

-----------------------------------
-- two players: a bot that plays with another player is not lined up, nor taken by "form"
-----------------------------------
-- (a change of area or a log out: the character is not in the world, nor in its party's list for that time)
local function away(e)
    world[e.id] = nil
    for i = #e.party.members, 1, -1 do
        if e.party.members[i] == e then
            table.remove(e.party.members, i)
        end
    end

    if e.party.leader == e then
        e.party.leader = nil
    end
end

ticks(F.LEAVE_WAIT + 3)
F.command(you, { 'kick', 'Atwo' })
F.command(you, { 'kick', 'Athree' })
told(you)
F.command(you, { 'add', 'Bone', 'pt2' })
check(told(you):find('Bone is playing with Sprinkles', 1, true) ~= nil, 'add: a member of another player\'s alliance is refused')
-- (a plan that was loaded names them: "form" must refuse them too)
A.plan(you).lineup[2] = { 'atwo', 'athree', 'bone', 'pal' }
F.command(you, { 'form' })
local formed = told(you)
check(formed:find('Bone is playing with Sprinkles', 1, true) ~= nil and formed:find('Pal is playing with Visitor', 1, true) ~= nil, 'form says which bots play with another player: ' .. formed)
check(F.runs[you.id] ~= nil and F.runs[you.id].want[b1.id] == nil and F.runs[you.id].want[pal.id] == nil and F.wantedBy[b1.id] == me.id, 'and does not take them into its run')
ticks(4)
check(A.formed(you) and partyNames(a2) == 'Atwo Athree' and b1.party.leader == b1 and b2.party == b1.party and pal.party == solo.party, 'the alliance forms with the others; the two stay where they were')
check(A.controllerOf(b1) == me and A.record(me).members[b1.id] ~= nil and A.controllerOf(pal) == solo, 'and with their players')
F.command(you, { 'breakup' })
told(you)

-- the other player is changing areas: its members wait for it, nobody lines them up
local meParty = me.party
away(me)
ticks(2)
check(A.controllerOf(b1) == nil and A.controllerOf(oriel) == nil and F.wanted(b1) == true, 'your members have no controller while you change areas: they wait')
F.command(you, { 'add', 'Btwo', 'pt2' })
check(told(you):find('Btwo is playing with another player', 1, true) ~= nil and A.record(me).members[b2.id] ~= nil, 'add: a member of a player who is changing areas is refused too')
A.plan(you).lineup[2] = { 'atwo', 'athree', 'btwo' }
F.command(you, { 'form' })
check(told(you):find('Btwo is playing with another player', 1, true) ~= nil and F.runs[you.id].want[b2.id] == nil, 'and so does form')
ticks(4)
F.command(you, { 'breakup' })
told(you)
A.plan(you).lineup[2] = { 'atwo', 'athree' }

-- that player logged out with its alliance formed; another plays on with one of its bots
ticks(A.GONE_AFTER + F.GONE_AFTER)
F.command(you, { 'add', 'Bthree', 'pt2' })
check(told(you):find('Bthree is lined up for pt2', 1, true) ~= nil, 'a bot of a player who logged out may be lined up')
F.command(you, { 'form' })
ticks(F.LEAVE_WAIT + 6)
check(A.formed(you) and b3.party == a2.party and A.controllerOf(b3) == you and A.partyOf(b3) == 2, 'it joins the new player\'s party 2 and follows that player: ' .. told(you))
check(A.record(me).members[b3.id] == nil and F.runs[me.id].want[b3.id] == nil and F.wantedBy[b3.id] == you.id, 'the run and the record of the player who logged out let go of it')
check(A.record(me).members[b4.id] ~= nil and A.controllerOf(b4) == nil, 'the bots nobody lined up again still wait for their player')
-- (its old run still named it, as before the run was told: the run's end must not unregister it from the new record)
F.runs[me.id].want[b3.id] = { party = 3, name = 'bthree', show = 'Bthree', kind = 'bot', at = 99 }
clock = clock + F.AWAY_END
ticks(2)
check(F.runs[me.id] == nil and A.record(me).formed == false, 'after half an hour away the first player\'s alliance is forgotten')
check(A.record(you).members[b3.id] ~= nil and A.record(you).members[b3.id].party == 2 and A.controllerOf(b3) == you and F.wantedBy[b3.id] == you.id, 'and the bot stays registered with the player it plays with now')
check(A.record(me).members[b4.id] == nil and A.partyOf(b3) == 2, 'the others are let go; party numbers are the new alliance\'s')

-----------------------------------
-- breakup: the game ends its alliance when the world server has answered; until then "form" waits
-----------------------------------
local gameBreakup = BotAllianceBreakup
local breakupsSent = 0
BotAllianceBreakup = function()
    breakupsSent = breakupsSent + 1 -- (sent to the world server: no answer yet)
    return true
end

told(you)
F.command(you, { 'breakup' })
check(told(you):find('The alliance has ended', 1, true) ~= nil and breakupsSent == 1 and not A.formed(you) and F.runs[you.id] == nil, 'breakup ends the alliance here at once')
check(you:checkSoloPartyAlliance() == 2 and F.breaking[you.id] ~= nil, '(the game still shows the old alliance: the answer is on its way)')
F.command(you, { 'form' })
check(told(you):find('The old alliance is still breaking up: try again in a moment', 1, true) ~= nil and F.runs[you.id] == nil, 'form right after it waits: no party joins the old alliance')
ticks(F.BREAK_WAIT - 2)
check(told(you) == '', 'a few seconds are normal: nothing is said')
ticks(3)
check(told(you):find('The game still shows the old alliance', 1, true) ~= nil, 'after that the player is told the breakup has not come through')
ticks(5)
check(told(you) == '', 'once')
F.command(you, { 'breakup' })
check(told(you):find('the breakup was sent again', 1, true) ~= nil and breakupsSent == 2, 'breakup typed again sends it again')
BotAllianceBreakup = gameBreakup
BotAllianceBreakup(you.id) -- (the answer: the game's alliance is gone)
ticks(1)
check(you:checkSoloPartyAlliance() ~= 2 and F.breaking[you.id] == nil, 'the answer came: nothing waits any more')
F.command(you, { 'breakup' })
check(told(you):find('No alliance is formed', 1, true) ~= nil, 'and breakup with no alliance says so, as before')
F.command(you, { 'form' })
check(told(you):find('Forming the alliance', 1, true) ~= nil and F.runs[you.id] ~= nil, 'now form builds a new one')
ticks(F.LEAVE_WAIT + 6)
check(A.formed(you) and next(F.breaking) == nil, 'which forms')
solo.party.alliance = { solo.party, { members = {} } }
F.command(solo, { 'form' })
check(told(solo):find('You are in an alliance already', 1, true) ~= nil, 'a player in an alliance that is no breakup of its own is told so, as before')
solo.party.alliance = nil

-----------------------------------
-- two players in ONE party: "form" lines up the bots of the party as party 1, but not the second player's squadmate
-----------------------------------
local host5 = character(5, 'Hostfive', false)
local guest5 = character(6, 'Guestfive', false)
local h5a = bot('Hfivea', true)
local h5b = bot('Hfiveb', true)
local h5c = bot('Hfivec', true)
local g5r = bot('Gfiver', true)
recruits[g5r.id] = { owner = guest5.id, name = 'Gfiver', mn = '', out = 1, off = 0, mate = 0 }
BotJoinParty(h5a.id, host5.id)
host5.party.members[#host5.party.members + 1] = guest5
guest5.party = host5.party
BotJoinParty(g5r.id, host5.id)
A.plan(host5).lineup[2] = { 'hfiveb', 'hfivec' }
F.command(host5, { 'form' })
local said5 = told(host5)
check(said5:find('Forming the alliance', 1, true) ~= nil and said5:find('Gfiver', 1, true) == nil, 'form with a second player\'s squadmate in the party says nothing about it: ' .. said5)
check(table.concat(A.plan(host5).lineup[1], ' ') == 'hfivea', 'and the line-up of party 1 names the player\'s own bot only')
ticks(F.LEAVE_WAIT + 6)
check(A.formed(host5) and g5r.party == host5.party and A.controllerOf(g5r) == guest5 and A.record(host5).members[g5r.id] == nil,
    'the alliance forms; her squadmate stays in the party, hers, and is not registered')
F.command(host5, { 'breakup' })
told(host5)

-----------------------------------
-- (2026-12-14) the line-up nobody made by hand: parties by job (F.arrange), as era alliances were built
-----------------------------------
-- a pool from job words ("PLD WHM60 ..."; a number is the level, else 75); fixed: [i] = the party member i stands in
local function mix(jobs, fixed)
    local entries = {}
    for word in jobs:gmatch('%S+') do
        local job, level = word:match('^(%a+)(%d*)$')
        local i = #entries + 1
        entries[i] = { name = string.format('%s%d', string.lower(job), i), show = string.format('%s%d', job, i), job = A.JOB_ID[string.lower(job)] or 0,
            level = tonumber(level) or 75, party = fixed and fixed[i] or nil }
    end

    return entries
end

-- what stands where: "PLD1 WHM3 | BLM2 ..." in the order given, and per party how many of some jobs
local function shape(entries)
    local parts = { {}, {}, {} }
    for _, e in ipairs(entries) do
        if e.party ~= nil then
            table.insert(parts[e.party], e.show)
        end
    end

    return string.format('%s | %s | %s', table.concat(parts[1], ' '), table.concat(parts[2], ' '), table.concat(parts[3], ' '))
end

local function jobsIn(entries, n, words)
    local count = 0
    for _, e in ipairs(entries) do
        if e.party == n and words:find(A.JOBS[e.job] or '?', 1, true) then
            count = count + 1
        end
    end

    return count
end

local function sizeOf(entries, n)
    local count = 0
    for _, e in ipairs(entries) do
        count = count + (e.party == n and 1 or 0)
    end

    return count
end

-- 17 members: three full parties, the tank party around the player, a melee and a mage party, a healer in each
local pool17 = mix('PLD PLD NIN WHM WHM WHM RDM RDM BRD BRD COR WAR SAM DRK THF BLM BLM')
local count17, placed17, left17, why17 = F.arrange(pool17, 1)
check(count17 == 3 and why17 == nil and #placed17 == 17 and #left17 == 0 and sizeOf(pool17, 1) == 5 and sizeOf(pool17, 2) == 6 and sizeOf(pool17, 3) == 6,
    '17 members: three parties, five beside the player and six each')
check(jobsIn(pool17, 1, 'pld') == 2 and jobsIn(pool17, 1, 'whm') == 1 and jobsIn(pool17, 1, 'rdm') == 1, 'the tank party: main tank, off tank, a healer and a Red Mage')
check(jobsIn(pool17, 2, 'whm') == 1 and jobsIn(pool17, 2, 'brd') == 1 and jobsIn(pool17, 2, 'nin war sam drk') == 4, 'the melee party: a healer, a Bard and the damage dealers')
check(jobsIn(pool17, 3, 'whm') == 1 and jobsIn(pool17, 3, 'blm') == 2 and jobsIn(pool17, 3, 'rdm') == 1, 'the mage party: a healer, a Red Mage and the Black Mages')
check(shape(pool17) == 'PLD1 PLD2 WHM4 RDM7 THF15 | NIN3 WHM5 BRD9 WAR12 SAM13 DRK14 | WHM6 RDM8 BRD10 COR11 BLM16 BLM17', string.format('17 members, as placed: %s', shape(pool17)))
check(placed17[1].show == 'PLD1' and placed17[2].show == 'WHM4' and placed17[3].show == 'WHM5' and placed17[5].show == 'PLD2',
    'they go into the line-up: the main tank, a healer for each party, then the off tank')

-- 11 members: too few for three parties, so two: tanks and melee around the player, the mages in the second
local pool11 = mix('PLD NIN WHM WHM RDM BRD WAR SAM THF BLM BLM')
local count11, _, left11, why11 = F.arrange(pool11, 1)
check(count11 == 2 and why11 == nil and #left11 == 0 and sizeOf(pool11, 1) == 5 and sizeOf(pool11, 2) == 6 and sizeOf(pool11, 3) == 0, '11 members: two parties of six')
check(shape(pool11) == 'PLD1 NIN2 WHM3 RDM5 WAR7 | WHM4 BRD6 SAM8 THF9 BLM10 BLM11 | ', string.format('11 members, as placed: %s', shape(pool11)))

-- 5 members: they fit in the player's party: no alliance (2026-12-14)
local pool5 = mix('PLD WHM BLM WAR RDM')
local _, placed5, _, why5 = F.arrange(pool5, 1)
check(#placed5 == 0 and why5 ~= nil and why5:find('Everyone fits in your party (6 of 6)', 1, true) ~= nil and shape(pool5) == ' |  | ',
    string.format('5 members: everyone fits in the own party: %s', tostring(why5)))
-- 7 members: two small parties, and a Red Mage heals the one that got no White Mage
local pool7 = mix('PLD WHM BLM WAR RDM THF BLM')
local count7, _, _, why7 = F.arrange(pool7, 1)
check(count7 == 2 and why7 == nil and shape(pool7) == 'PLD1 WHM2 WAR4 | BLM3 RDM5 THF6 BLM7 | ', string.format('7 members: %s', shape(pool7)))

-- one healer in the pool: the tank party has it, and who else can heal goes to the other party
local oneHealer = mix('PLD WAR WAR SAM DRK THF MNK WHM BLM BLM RDM')
F.arrange(oneHealer, 1)
check(jobsIn(oneHealer, 1, 'whm') == 1 and jobsIn(oneHealer, 2, 'rdm') == 1 and jobsIn(oneHealer, 1, 'pld') == 1, 'one healer: with the tank, and the Red Mage heals the second party')
local oneHealer17 = mix('PLD NIN WAR WAR SAM DRK THF MNK DRG WHM BLM BLM BLM SMN SCH BRD COR')
local countOne = F.arrange(oneHealer17, 1)
check(countOne == 3 and jobsIn(oneHealer17, 1, 'whm') == 1 and jobsIn(oneHealer17, 2, 'sch') == 1 and jobsIn(oneHealer17, 3, 'whm sch rdm') == 0 and
    sizeOf(oneHealer17, 3) == 6, '17 with one healer and one Scholar: tank party, then the melee party; the third has none and is still built')

-- no tank in the pool: the parties are built all the same (the roles line says there is no tank)
local noTank = mix('WAR SAM DRK THF MNK WHM WHM BLM BLM RDM BRD')
local countNo, _, _, whyNo = F.arrange(noTank, 1)
check(countNo == 2 and whyNo == nil and jobsIn(noTank, 1, 'whm') == 1 and jobsIn(noTank, 2, 'whm') == 1 and jobsIn(noTank, 2, 'blm') == 2 and
    sizeOf(noTank, 1) == 5, 'no tank: two parties, a healer in each, the mages together')
local noTank6 = mix('WAR THF WHM BLM BRD MNK')
F.arrange(noTank6, 1)
check(shape(noTank6) == 'WAR1 WHM3 BRD5 | THF2 BLM4 MNK6 | ', string.format('6 with no tank: %s', shape(noTank6)))

-- who stands in the player's party stays there, and nobody the player lined up is moved
local inParty = mix('WAR THF WHM BLM BRD PLD PLD WHM WHM RDM BRD SAM DRK MNK BLM BLM SMN', { 1, 1, 1, 1, 1 })
local countIn, placedIn = F.arrange(inParty, 1)
check(countIn == 3 and #placedIn == 12 and shape(inParty):find('^WAR1 THF2 WHM3 BLM4 BRD5 | ') ~= nil and sizeOf(inParty, 2) == 6 and sizeOf(inParty, 3) == 6,
    'a full party of the player stays as it is: the other twelve make two parties')
check(jobsIn(inParty, 2, 'whm') == 1 and jobsIn(inParty, 3, 'whm') == 1 and jobsIn(inParty, 3, 'blm smn') == 3, 'each with a healer, the mages in the third')
local pair = mix('BLM WAR PLD WHM WHM RDM SAM THF BLM', { 3, 3 })
local countPair = F.arrange(pair, 1)
check(countPair == 3 and pair[1].party == 3 and pair[2].party == 3 and jobsIn(pair, 1, 'pld') == 1 and jobsIn(pair, 1, 'whm') == 1 and jobsIn(pair, 2, 'whm') == 1,
    'a pair the player lined up for pt3 stays together there, and the rest is built around it')

-- too few, and too many
local _, placedFew, _, whyFew = F.arrange(mix('PLD WHM'), 1)
check(#placedFew == 0 and whyFew ~= nil and whyFew:find('Everyone fits in your party', 1, true) ~= nil and not whyFew:find('\n', 1, true), '2 members: they fit, one line')
local _, placedFewUp, _, whyFewUp = F.arrange(mix('PLD WHM', { 2 }), 1)
check(#placedFewUp == 0 and whyFewUp ~= nil and whyFewUp:find('Too few members for an alliance', 1, true) ~= nil, 'one lined up for pt2 and one more: too few, said')
local held = mix('WAR THF WHM BLM BRD PLD', { 1, 1, 1, 1, 1 })
local _, placedHeld, _, whyHeld = F.arrange(held, 1)
check(#placedHeld == 0 and held[6].party == nil and whyHeld:find('Too few members are free for a second party of two', 1, true) ~= nil,
    'a full party and one more: no second party of two, said in one line')
local three = mix('PLD WHM BLM')
local _, placedThree, _, whyThree = F.arrange(three, 1)
check(#placedThree == 0 and whyThree:find('Everyone fits in your party (4 of 6)', 1, true) ~= nil, '3 members: they fit in the own party, no alliance')

-- (2026-12-14, review 2-B findings 2 and 10) the review's walk-through pools: every party a healer before a second tank,
-- a single healer with the tanks, the tanks by their Gambits party role
local twoPld = mix('PLD PLD WHM RDM BLM WAR THF')
F.arrange(twoPld, 1)
check(shape(twoPld) == 'PLD1 PLD2 WHM3 | RDM4 BLM5 WAR6 THF7 | ', string.format('two Paladins and a White Mage: the healer before the off tank: %s', shape(twoPld)))
local pool6 = mix('WAR MNK THF WHM BLM RDM')
local count6, _, _, why6 = F.arrange(pool6, 1)
check(count6 == 2 and why6 == nil and jobsIn(pool6, 1, 'whm') == 1 and jobsIn(pool6, 2, 'rdm') == 1, string.format('6 with no tank: a healer in each: %s', shape(pool6)))
local pool11b = mix('PLD NIN WAR MNK SAM DRG WHM BLM BLM RDM BRD')
F.arrange(pool11b, 1)
check(jobsIn(pool11b, 1, 'pld') == 1 and jobsIn(pool11b, 1, 'whm') == 1 and jobsIn(pool11b, 2, 'rdm') == 1,
    string.format('11, one healer: the White Mage with the tank, the Red Mage heals pt2: %s', shape(pool11b)))
local ticked = mix('NIN WHM WHM BRD RDM BLM BLM BLM WAR MNK SAM DRG')
ticked[1].role = 1 -- (the Gambits party role Tank, ticked)
local _, placedTicked = F.arrange(ticked, 1)
check(placedTicked[1] == ticked[1] and ticked[1].party == 1 and jobsIn(ticked, 1, 'whm') == 1, string.format('12: a Ninja ticked Tank goes to the tank party: %s', shape(ticked)))
local tickedWar = mix('WAR PLD WHM WHM BLM BLM RDM SAM')
tickedWar[1].role = 17 -- (several roles: 16 + the Tank bit)
F.arrange(tickedWar, 1)
check(tickedWar[1].party == 1 and tickedWar[2].party == 1 and jobsIn(tickedWar, 1, 'whm') == 1,
    string.format('a Warrior ticked Tank (with another role) is the off tank, after the Paladin: %s', shape(tickedWar)))
local unticked = mix('PLD WHM WHM BLM BLM RDM SAM DRG')
unticked[1].role = 2 -- (a Paladin set to Melee in Gambits is no tank)
local _, placedUn = F.arrange(unticked, 1)
check(placedUn[1] ~= unticked[1], string.format('a Paladin set to Melee is placed as melee: %s', shape(unticked)))
local mages12 = mix('WHM WHM WHM BLM BLM BLM BLM RDM RDM SCH SMN GEO')
local countM = F.arrange(mages12, 1)
check(countM == 3 and jobsIn(mages12, 1, 'whm') == 1 and jobsIn(mages12, 2, 'whm') == 1 and jobsIn(mages12, 3, 'whm') == 1, string.format('12 mages: a White Mage in each: %s', shape(mages12)))
local pool13 = mix('PLD PLD WHM WHM RDM BRD COR BLM BLM BLM SMN WAR WAR')
F.arrange(pool13, 1)
check(jobsIn(pool13, 1, 'pld') == 2 and jobsIn(pool13, 1, 'whm') == 1 and jobsIn(pool13, 2, 'whm rdm') >= 1 and jobsIn(pool13, 3, 'whm rdm') >= 1,
    string.format('13: two tanks and a healer in pt1, a healer in each other party: %s', shape(pool13)))
local oneWhm = mix('PLD PLD WAR MNK SAM DRK BLM BLM WHM')
F.arrange(oneWhm, 1)
check(jobsIn(oneWhm, 1, 'whm') == 1 and jobsIn(oneWhm, 1, 'pld') == 2, string.format('a single healer goes to the tank party: %s', shape(oneWhm)))
local pool18 = mix('PLD PLD NIN WHM WHM WHM RDM RDM BRD BRD COR WAR SAM DRK THF BLM BLM WAR40')
local _, placed18, left18 = F.arrange(pool18, 1)
check(#placed18 == 17 and #left18 == 1 and pool18[18].party == nil, '18: the lowest level stays')
local many = mix('PLD PLD NIN WHM WHM WHM RDM RDM BRD BRD COR WAR SAM DRK THF BLM BLM MNK40 DRG30 RNG20')
local _, placedMany, leftMany = F.arrange(many, 1)
check(#placedMany == 17 and #leftMany == 3 and many[18].party == nil and many[19].party == nil and many[20].party == nil, '20 members: an alliance holds 18, the lowest levels stay')
local coop = mix('PLD NIN WHM WHM WHM RDM BRD WAR SAM THF BLM BLM')
local countCoop = F.arrange(coop, 2)
check(countCoop == 3 and sizeOf(coop, 1) == 3 and sizeOf(coop, 2) == 5 and sizeOf(coop, 3) == 4, 'two players in the own party: fourteen in all make three parties')

-----------------------------------
-- (2026-12-14, the owner: "Form should never call anyone you have not seen and accepted") a player with a squad: form with
-- nothing lined up calls nobody; Fill by job puts a proposal into the line-up and calls nobody; picking by hand; form calls
-- exactly the line-up
-----------------------------------
do
local rally = character(7, 'Rally', false)
local JOBID = A.JOB_ID
local function mine(name, job, out, level)
    local e = bot(name, out)
    e.job, e.level = JOBID[job], level or 75
    recruits[e.id] = { owner = rally.id, name = name, mn = '', out = out and 1 or 0, off = 0, mate = 0, mj = JOBID[job], ml = level or 75 }
    return e
end

local rpld = mine('Rpld', 'pld', true)
local rwhm = mine('Rwhm', 'whm', true)
BotJoinParty(rpld.id, rally.id)
BotJoinParty(rwhm.id, rally.id)
for _, row in ipairs({ { 'Rblm', 'blm' }, { 'Rrdm', 'rdm' }, { 'Rwar', 'war' }, { 'Rsam', 'sam' }, { 'Rbrd', 'brd' }, { 'Rwhmb', 'whm' }, { 'Rnin', 'nin' } }) do
    mine(row[1], row[2], false)
end

-- (a New squadmate that has no character yet comes on the job of its squad row; a Classic one cannot come)
squads[rally.id] =
{
    { id = 901, slot = 1, name = 'Matea', mjob = JOBID.blm, jobs = { [JOBID.blm] = { level = 70 } }, new = true },
    { id = 902, slot = 2, name = 'Oldie', mjob = JOBID.war, jobs = { [JOBID.war] = { level = 75 } }, new = false },
}

-- how many of the members at home are out now: nobody may be called unasked
local byName = {}
for id, e in pairs(recruits) do
    byName[e.name] = e.owner == rally.id and id or byName[e.name]
end

local function homeOut()
    local n = 0
    for _, name in ipairs({ 'Rblm', 'Rrdm', 'Rwar', 'Rsam', 'Rbrd', 'Rwhmb', 'Rnin' }) do
        n = n + recruits[byName[name]].out
    end

    return n
end

F.command(rally, {})
local hint = told(rally)
check(hint:find('Nobody is lined up for pt2 or pt3 yet: form calls nobody until you line members up.', 1, true) ~= nil and
    hint:find('fill (all by job)', 1, true) ~= nil and hint:find('builds', 1, true) == nil, '!squad alliance with nothing lined up: form calls nobody; add or fill: ' .. hint)
check(hint:find('pt1 (3): Rally, Rpld, Rwhm', 1, true) ~= nil, '(2026-12-14) before forming, pt1 lists who stands in the party now: ' .. hint)
check(hint:find('Not lined up (8): Rblm BLM75 (home), ', 1, true) ~= nil and hint:find('Matea BLM70 (home)', 1, true) ~= nil and hint:find('Oldie', 1, true) == nil and
    hint:find('Rpld PLD', 1, true) == nil, 'and who can come and is not lined up, with job, level and "home" (not a Classic squadmate, not who is in pt1): ' .. hint)
check(A.record(rally) == nil, 'reading makes no record')

-- form with nothing lined up: nobody called, nothing formed (the two clicks of a player who set nothing are fill, then form)
F.command(rally, { 'form' })
check(told(rally):find('Nobody is lined up for pt2 or pt3: nobody was called.', 1, true) ~= nil and F.runs[rally.id] == nil and homeOut() == 0,
    'form with nothing lined up: nobody is called, nothing formed')
check(#A.plan(rally).lineup[1] == 0 and #A.plan(rally).lineup[2] == 0, 'and the line-up stays empty')

-- (2026-12-17, server run) a Classic squad: fill and form bring none of its New characters
do
    local was, comesWas = xi.recruits.newBodies, xi.recruits.comesNew
    xi.recruits.newBodies, xi.recruits.comesNew = function() return false end, function() return false end
    F.command(rally, {})
    local listed = told(rally)
    check(listed:find('Rblm', 1, true) == nil and listed:find('Rwhmb', 1, true) == nil, 'Classic: the New characters at home are not offered: ' .. listed)
    F.command(rally, { 'fill' })
    local classicFill = told(rally)
    check(classicFill:find('Rblm', 1, true) == nil and classicFill:find('V2 is unavailable. Please update your launcher and server together', 1, true) ~= nil and homeOut() == 0,
        'Classic: fill leaves them home and says how to get New squadmates: ' .. classicFill)
    A.records[rally.id], F.filled[rally.id] = nil, nil
    xi.recruits.newBodies, xi.recruits.comesNew = was, comesWas
end

F.command(rally, { 'fill' })
local offer = told(rally)
local lineupR = A.plan(rally).lineup
check(offer:find('Fill by job: 10 lined up, nobody is called yet.', 1, true) ~= nil and F.runs[rally.id] == nil and homeOut() == 0,
    'Fill by job: says how many it lined up, and calls nobody: ' .. offer)
check(#lineupR[1] == 5 and #lineupR[2] == 5 and #lineupR[3] == 0, 'the proposal is the line-up: ten members in two parties')
check(offer:find('pt1, tanks and melee (6): Rally, Rpld PLD, Rwhm WHM, Rrdm RDM, Rwar WAR, Rsam SAM', 1, true) ~= nil,
    string.format('fill shows party 1 with the jobs, who is out first: %s', offer))
check(offer:find('pt2, mages (5): Rwhmb WHM, Rbrd BRD, Rblm BLM, Matea BLM, Rnin NIN', 1, true) ~= nil, 'and party 2: its healer, its Bard, the mages, then who was left')
check(offer:find('tanks: Rpld (main). sleepers: Rrdm, Rbrd, Rblm, Matea, Rwhm, Rwhmb. stunners: Rblm, Matea.', 1, true) ~= nil,
    'and the roles it will have with nothing set (a member that is not out: by its job and level)')
check(offer:find('Left at home: 1 squadmate. V2 is unavailable. Please update your launcher and server together', 1, true) ~= nil and offer:find('Change it: !squad alliance move <name> pt2', 1, true) ~= nil and
    offer:find('form calls exactly this line-up', 1, true) ~= nil, 'and who was left out and why, how to change it, and that form calls exactly this')
check(F.fillState(rally) == 'f', 'the line-up is as the fill left it')
F.command(rally, { 'fill' })
told(rally)
check(#lineupR[2] == 5 and lineupR[2][1] == 'rwhmb' and F.fillState(rally) == 'f', 'fill again with no change of the player\'s: the same proposal, no question')

-- a hand change: the next fill asks first, as "plan new" does; "fill yes" replaces it
F.command(rally, { 'move', 'Rnin', 'pt3' })
told(rally)
check(#lineupR[2] == 4 and lineupR[3][1] == 'rnin' and F.fillState(rally) == 'h', 'a member moved by hand: the line-up holds a change of the player\'s own')
F.command(rally, { 'fill' })
local asked = told(rally)
check(asked:find('Your line-up has changes of your own: Fill by job would replace all of it.', 1, true) ~= nil and
    asked:find('!squad alliance fill yes', 1, true) ~= nil and lineupR[3][1] == 'rnin', 'fill after a hand change asks first and changes nothing: ' .. asked)
F.command(rally, { 'suggest', 'yes' })
offer = told(rally)
lineupR = A.plan(rally).lineup
check(offer:find('Fill by job: 10 lined up', 1, true) ~= nil and #lineupR[3] == 0 and lineupR[2][5] == 'rnin' and F.fillState(rally) == 'f',
    'fill yes ("suggest", the older word, too) replaces it with a new proposal')
F.command(rally, {})
check(told(rally):find('Change it: move <name> pt3 | kick <name> | add <member> pt2 | clear | fill (all by job). Form calls exactly this line-up.', 1, true) ~= nil,
    '!squad alliance says how to change the line-up, and that form calls exactly it')

-- picking by hand: clear, then one member into pt2 and one into pt1
F.command(rally, { 'clear' })
check(told(rally):find('The line-up is cleared.', 1, true) ~= nil and #lineupR[1] + #lineupR[2] + #lineupR[3] == 0 and F.fillState(rally) == 'e',
    '!squad alliance clear empties the whole line-up')
F.command(rally, { 'clear' })
check(told(rally):find('Nobody is lined up.', 1, true) ~= nil, 'and says so when there is nothing to clear')
F.command(rally, { 'form' })
check(told(rally):find('nobody was called', 1, true) ~= nil and F.runs[rally.id] == nil and homeOut() == 0, 'form after clear: nobody is called')
F.command(rally, { 'add', 'Rblm', 'pt2' })
F.command(rally, { 'add', 'Rwhmb', 'pt2' })
told(rally)
check(F.fillState(rally) == 'h' and homeOut() == 0, 'lining members at home up calls nobody')
F.command(rally, {})
local picked = told(rally)
check(picked:find('pt2 (2): Rblm, Rwhmb', 1, true) ~= nil and picked:find('Not lined up (6)', 1, true) ~= nil and picked:find('Rblm BLM', 1, true) == nil,
    'the line-up shows them in pt2, and they leave the list of who can come: ' .. picked)
F.command(rally, { 'form' })
local formedR = told(rally)
check(formedR:find('Forming the alliance: 4 are called (pt1 3, pt2 2). From home: Rblm, Rwhmb.', 1, true) ~= nil and formedR:find('tanks:', 1, true) == nil,
    'form calls exactly the line-up and the bots in the party, and says who comes from home: ' .. formedR)
check(homeOut() == 2 and recruits[byName.Rwar].out == 0 and F.runs[rally.id].want[byName.Rnin] == nil,
    'nobody else is called')
F.command(rally, { 'fill' })
check(told(rally):find('The alliance is forming already', 1, true) ~= nil, 'fill while an alliance is forming: refused')
ticks(F.LEAVE_WAIT + 8)
check(A.formed(rally) and told(rally):find('The alliance is formed: pt1 3, pt2 2', 1, true) ~= nil, 'the picked alliance forms')
F.command(rally, { 'breakup' })
ticks(F.LEAVE_WAIT + 2)
told(rally)

-- the two clicks: Fill by job, a member kicked from the proposal, then form calls everyone of it but that member
-- (no squadmates this time: the stand-in squad does not bring one out)
squads[rally.id] = nil
for id, e in pairs(recruits) do
    if e.owner == rally.id and chars[id].party ~= rally.party then
        e.out, roster[id].online, world[id] = 0, false, nil
        leaveParty(chars[id])
    end
end

F.command(rally, { 'fill', 'yes' })
told(rally)
F.command(rally, { 'kick', 'Rsam' })
told(rally)
F.command(rally, { 'form' })
local built = told(rally)
lineupR = A.plan(rally).lineup
check(built:find('Forming the alliance: 8 are called (pt1 5, pt2 4).', 1, true) ~= nil and built:find('From home: ', 1, true) ~= nil and
    built:find('Rsam', 1, true) == nil and built:find('tanks:', 1, true) == nil, string.format('fill, kick, form: exactly the line-up is called: %s', built))
check(recruits[byName.Rsam].out == 0 and F.runs[rally.id].want[byName.Rsam] == nil, 'the member kicked from the proposal stays home')
ticks(F.LEAVE_WAIT + 8)
local formedTold = told(rally)
check(A.formed(rally) and formedTold:find('The alliance is formed: pt1 5, pt2 4', 1, true) ~= nil, 'the alliance forms: ' .. built .. ' // ' .. formedTold)
local rblm, rrdm, rbrd = GetPlayerByName('Rblm'), GetPlayerByName('Rrdm'), GetPlayerByName('Rbrd')
check(rpld.vars.ALLY_TANK == 1 and rrdm.vars.ALLY_TURN_SLEEP == 1 and rbrd.vars.ALLY_TURN_SLEEP == 2 and rblm.vars.ALLY_TURN_SLEEP == 3 and rblm.vars.ALLY_TURN_STUN == 1 and
    rwhm.vars.ALLY_TURN_RAISE == 1, 'and its roles are in force: main tank, sleepers, stunner and raisers in turn order')
-- (2026-12-16) no sleep duty: the group has sleepers, so every member has the sleep safety (1), the tank too
check(rrdm.vars.ALLY_SLEEP == 1 and rblm.vars.ALLY_SLEEP == 1 and rpld.vars.ALLY_SLEEP == 1,
    'and the sleep safety is on for every member: the group has sleepers (the sleep rows run by their own conditions)')
F.command(rally, {})
check(told(rally):find('Change it: move <name> pt3 | kick <name> | add <member> pt2 | breakup', 1, true) ~= nil, 'formed: !squad alliance says how to change it')
F.command(rally, { 'clear' })
check(told(rally):find('The alliance is formed: kick and move change its line-up', 1, true) ~= nil and #lineupR[2] > 0, '!squad alliance clear is refused while formed')
F.command(rally, { 'breakup' })
ticks(F.LEAVE_WAIT + 2)
told(rally)
-- (a line-up kept from the old Form, which built it by itself, is a line-up the player has seen: form calls it as it is)
check(#lineupR[2] == 4 and F.fillState(rally) == 'h', 'after the breakup the line-up is kept (with the kick: a change of the player\'s own)')

end

-- (fix 10) a party is labelled by what it holds: three parties of a full roster, a melee party and a mage party
do
local JOBID = A.JOB_ID
local trio = character(9, 'Trio', false)
local trioIds = {}
for i, job in ipairs({ 'pld', 'pld', 'whm', 'whm', 'whm', 'rdm', 'rdm', 'brd', 'blm', 'blm', 'blm', 'war', 'sam', 'drk', 'thf', 'mnk', 'smn' }) do
    local e = bot(string.format('Trio%s%d', job, i), false)
    e.job, e.level = JOBID[job], 75
    recruits[e.id] = { owner = trio.id, name = e.name, mn = '', out = 0, off = 0, mate = 0, mj = JOBID[job], ml = 75 }
    trioIds[#trioIds + 1] = e.id
end

F.command(trio, { 'fill' })
local trioOffer = told(trio)
check(trioOffer:find('Fill by job: 17 lined up', 1, true) ~= nil and trioOffer:find('melee party (', 1, true) ~= nil and trioOffer:find('mage party (', 1, true) ~= nil,
    string.format('(fix 10) 17 members: a melee party and a mage party, labelled by what they hold: %s', trioOffer))
local trioCalled = 0
for _, id in ipairs(trioIds) do
    trioCalled = trioCalled + recruits[id].out
end

check(trioCalled == 0 and F.runs[trio.id] == nil, 'and nobody of the seventeen is called')

-- a full party of the player's own and nobody else to call: said in one line, nothing changed
local full = character(8, 'Fuller', false)
for i = 1, 5 do
    local e = bot(string.format('Fbot%d', i), true)
    BotJoinParty(e.id, full.id)
end

F.command(full, { 'fill' })
local fullTold = told(full)
check(fullTold:find('Everyone fits in your party (6 of 6)', 1, true) ~= nil and F.runs[full.id] == nil and not fullTold:find(' | ', 1, true),
    'a party of six with nobody else to call: one line says no alliance is needed')
F.command(full, { 'form' })
check(told(full):find('nobody was called', 1, true) ~= nil and F.runs[full.id] == nil, 'and form with nobody lined up for pt2 or pt3 forms nothing')

-- (fix 9) a name lined up for pt1 that no longer fits beside the bots now standing in the party (pt2 and pt3 full): form
-- says so, and does not call it
local packed = character(10, 'Packed', false)
local spare = bot('Pspare', false)
for i = 1, 5 do
    BotJoinParty(bot(string.format('Pin%d', i), true).id, packed.id)
end

local pt2, pt3 = {}, {}
for i = 1, 6 do
    pt2[i] = string.lower(bot(string.format('Ptwo%d', i), true).name)
    pt3[i] = string.lower(bot(string.format('Pthree%d', i), true).name)
end

A.plan(packed).lineup = { { 'pspare' }, pt2, pt3 }
F.command(packed, { 'form' })
local packedTold = told(packed)
check(packedTold:find('Your party has no room for Pspare: off the line-up, not called.', 1, true) ~= nil and roster[spare.id].online == false and
    F.runs[packed.id] ~= nil and F.runs[packed.id].want[spare.id] == nil, '(fix 9) a pt1 name with no room is said and not called: ' .. packedTold)
F.command(packed, { 'breakup' })
ticks(F.LEAVE_WAIT + 2)
told(packed)
end

-----------------------------------
-- a lost connection while the alliance stands: the game keeps the parties (a bot leads party 1 meanwhile) and puts the
-- player back into the same party with the lead at the log in (charutils keepPartySeat). Nothing is rebuilt.
-----------------------------------
local host = character(40, 'Hoster', false)
local hostBots = {}
for i = 1, 4 do
    hostBots[i] = bot(string.format('Hbot%d', i), true)
end

BotJoinParty(hostBots[1].id, host.id)
BotJoinParty(hostBots[2].id, host.id)
F.command(host, { 'add', 'Hbot3', 'pt2' })
F.command(host, { 'add', 'Hbot4', 'pt2' })
F.command(host, { 'form' })
ticks(F.LEAVE_WAIT + 6)
local hostParty = host.party
local hostCount = #host:getAlliance()
check(A.formed(host) and hostCount == 5 and hostParty.alliance ~= nil and #hostParty.alliance == 2, 'the host forms an alliance of two parties: ' .. told(host))

local leftWhileBack = 0
local gameLeave = BotLeaveParty
BotLeaveParty = function(id)
    leftWhileBack = leftWhileBack + 1
    return gameLeave(id)
end

away(host)
hostParty.leader = hostParty.members[1] -- (the game passes the lead on)
for _ = 1, 90 do
    ticks(1)
end

check(leftWhileBack == 0 and hostParty.leader == hostBots[1] and #hostParty.alliance == 2, 'while the host is away nobody leaves and the alliance stands')
local back = character(40, 'Hoster', false) -- (a log in: a new character object)
back.party = hostParty
table.insert(hostParty.members, 1, back)
hostParty.leader = back
ticks(F.ZONE_GRACE + F.REPAIR_FOR + 5)
local backTold = told(back)
check(leftWhileBack == 0 and #back:getAlliance() == hostCount and #hostParty.alliance == 2 and A.formed(back), 'back in his party with the lead: the alliance is left as it stands')
check(not backTold:find('ended', 1, true) and not backTold:find('could not', 1, true), 'and nothing is said about it ending: ' .. backTold)
BotLeaveParty = gameLeave

-- (2026-12-19, the owner's decision: "If someone logs out with their bots in the field, they should log back in and keep
-- their bots present in the party if possible. Same for squadmates and alliances, so players can quit/reload without having
-- to impose a long time penalty on themselves.") Leaving the game on purpose no longer ends the alliance (the 2026-12-14
-- rule): a relog rebuilds it, a restart forms it again. Only a long absence while another player keeps the world going
-- (F.AWAY_END, co-op) still ends it, with one line at the next log in.
local quit = {}
do
    function quit.make(cid, name)
        local q = character(cid, name, false)
        local timers = {}
        q.timer = function(self, ms, fn)
            timers[#timers + 1] = { ms = ms, fn = fn }
        end

        local pt1a, pt1b = bot(string.format('%sa', name), true), bot(string.format('%sb', name), true)
        BotJoinParty(pt1a.id, q.id)
        BotJoinParty(pt1b.id, q.id)
        local r2, r3 = bot(string.format('%sc', name), false), bot(string.format('%sd', name), false)
        for _, e in ipairs({ r2, r3 }) do
            recruits[e.id] = { owner = cid, name = e.name, mn = '', out = 0, off = 0, mate = 0 }
        end

        F.command(q, { 'add', r2.name, 'pt2' })
        F.command(q, { 'add', r3.name, 'pt2' })
        F.command(q, { 'form' })
        ticks(F.LEAVE_WAIT + 6)
        return q, timers, { pt1a, pt1b }, { r2, r3 }
    end

    function quit.run(timers, who)
        for _, t in ipairs(timers) do
            t.fn(who)
        end

        for i = #timers, 1, -1 do
            timers[i] = nil
        end
    end

end

-- the members the game logged out while he was away (bots.cpp, 60 s after the last real player): offline, out of every party
function quit.loggedOut(list)
    for _, e in ipairs(list) do
        leaveParty(e)
        roster[e.id].online, world[e.id] = false, nil
    end
end

-- squad_recruits.lua at the log in: a squadmate that was out logs in beside its owner, in no party
function quit.recruitsBack(list, owner)
    for _, e in ipairs(list) do
        roster[e.id].online, world[e.id], e.zone = true, e, owner.zone
    end
end

-- a /logout in the field, single player: the countdown is seen, nothing ticks while he is away (the heartbeat stands
-- still), the game logs every bot out. At the log in the alliance is rebuilt as it stood, with nothing said about an end
do
    local q, _, pt1, pt2 = quit.make(41, 'Quitone')
    check(A.formed(q) and q:getCharVar(F.FORMED_VAR) == 1 and recruits[pt2[1].id].out == 1, '(logout) an alliance of two parties is formed: ' .. told(q))
    q.effects[xi.effect.LEAVEGAME] = true
    ticks(1)
    away(q)
    quit.loggedOut({ pt1[1], pt1[2], pt2[1], pt2[2] })
    check(F.runs[q.id] ~= nil and F.runs[q.id].state == 'formed' and recruits[pt2[1].id].out == 1,
        '(logout) leaving on purpose ends nothing: the run stands, the squadmates stay out')
    local back = character(41, 'Quitone', false) -- (the log in: a new object, no party seat: /logout keeps none)
    back:setCharVar(F.FORMED_VAR, q:getCharVar(F.FORMED_VAR)) -- (a char var is kept in the database)
    back.timer = function() end
    F.loginNote(back)
    check(back:getCharVar(F.FORMED_VAR) == 1 and F.restoreDue[back.id] == nil, '(logout) the log in ends nothing and plans no restore: the run brings them')
    quit.recruitsBack(pt2, back)
    -- (2026-12-19: a relog never cancels a wait that runs) pt1[2] has its wait ahead: it logs in where it was, not beside him
    local placedAt = {}
    local gamePlace = BotPlace
    BotPlace = function(id, zone, ...)
        placedAt[id] = zone
        return gamePlace(id, zone, ...)
    end

    xi.bots.partyKeep = { waitRunning = function(_, id) return id == pt1[2].id end }
    ticks(F.ZONE_GRACE + F.LEAVE_WAIT + 8)
    local qTold = told(back)
    check(pt1[1].party == back.party and pt1[2].party == back.party and back.party ~= nil and back.party.leader == back,
        '(logout) the pt1 bots logged in again and are back in his party: ' .. partyNames(back))
    check(placedAt[pt1[1].id] == back.zone and placedAt[pt1[2].id] == nil and roster[pt1[2].id].online,
        '(logout) the one whose wait runs logged in where it was and joined; the other beside him')
    xi.bots.partyKeep, BotPlace = nil, gamePlace
    check(pt2[1].party ~= nil and pt2[1].party == pt2[2].party and pt2[1].party ~= back.party and #back:getAlliance() == 5 and A.formed(back),
        '(logout) pt2 is its own party again, in his alliance: ' .. tostring(#back:getAlliance()))
    check(not qTold:find('ended', 1, true) and not qTold:find('could not', 1, true), '(logout) nothing is said about an end: ' .. qTold)
    check(#A.plan(back).lineup[2] == 2, '(logout) the line-up is unchanged')
    F.command(back, { 'breakup' })
    ticks(F.LEAVE_WAIT + 2)
    told(back)
end

-- co-op: another player keeps the world ticking while he is away for F.AWAY_END: it ends then, and his log in says so
do
    local q2, _, pt1b, pt2b = quit.make(42, 'Quittwo')
    told(q2)
    away(q2)
    ticks(F.GONE_AFTER + 2)
    check(F.runs[q2.id] ~= nil and pt2b[1].party ~= nil, '(away) a log out alone ends nothing while another player plays on')
    ticks(F.AWAY_END)
    check(F.runs[q2.id] == nil and A.formed(q2) == false and pt2b[1].party == nil and pt2b[2].party == nil and F.awayEnded[q2.id] == true,
        '(away) after F.AWAY_END it ends while he is away, pt2 leaves its party')
    check(pt1b[1].party ~= nil, '(away) pt1 is left as a plain party\'s members are at a log out')
    local back2 = character(42, 'Quittwo', false)
    back2:setCharVar(F.FORMED_VAR, q2:getCharVar(F.FORMED_VAR))
    check(back2:getCharVar(F.FORMED_VAR) == 1, '(away) away, the mark could not be written')
    local b2t = {}
    back2.timer = function(self, ms, fn)
        b2t[#b2t + 1] = { ms = ms, fn = fn }
    end

    F.loginNote(back2)
    check(back2:getCharVar(F.FORMED_VAR) == 0 and F.restoreDue[back2.id] == nil and F.awayEnded[back2.id] == nil,
        '(away) the next log in clears the mark, nothing is formed again')
    check(F.places(pt2b[1], back2) == true and F.places(pt2b[2], back2) == true, '(away) the pt2 members still out go home instead of waiting')
    quit.run(b2t, back2)
    local q2Told = told(back2)
    local _, q2Lines = q2Told:gsub('%[Alliance%]', '')
    check(recruits[pt2b[1].id].out == 0 and recruits[pt2b[2].id].out == 0 and q2Lines == 1 and
        q2Told:find('Your alliance ended when you left: 2 members went home.', 1, true) ~= nil, '(away) quietly home, one line: ' .. q2Told)
    check(#A.plan(back2).lineup[2] == 2, '(away) the line-up stays saved')
end

-- a server restart (closing the game): the run, the records and every party are gone; the line-up (the plan's data file),
-- the formed mark (a char var) and who is out (squad_body) are kept. The log in forms it again, untimed, once he is out
-- of his Mog House; a squadmate at home when he left stays home
do
    local q3, _, pt1c, pt2c = quit.make(43, 'Quitthree')
    check(A.formed(q3), '(restart) formed: ' .. told(q3))
    local homebody = bot('Quitthreee', false)
    recruits[homebody.id] = { owner = 43, name = homebody.name, mn = '', out = 0, off = 0, mate = 0 }
    table.insert(A.plan(q3).lineup[2], string.lower(homebody.name))
    away(q3)
    quit.loggedOut({ pt1c[1], pt1c[2], pt2c[1], pt2c[2] })
    -- (the map server stops: what is kept in memory only is gone)
    for id in pairs(F.runs[q3.id].want) do
        F.wantedBy[id] = nil
    end

    F.runs[q3.id] = nil
    A.records[q3.id].formed, A.records[q3.id].leaders = false, {}
    local back3 = character(43, 'Quitthree', false)
    back3:setCharVar(F.FORMED_VAR, 1)
    back3.timer = function() end
    function back3:isInMogHouse()
        return self.inMog == true
    end

    back3.inMog = true
    quit.recruitsBack(pt2c, back3)
    check(F.places(pt2c[1], back3) == true and back3:getCharVar(F.FORMED_VAR) == 1 and F.restoreDue[back3.id] ~= nil,
        '(restart) a pt2 squadmate that asks before the log in hook waits beside him; a restore is planned, the mark stays')
    F.loginNote(back3)
    check(F.ended[back3.id] == nil and back3:getCharVar(F.FORMED_VAR) == 1, '(restart) the log in hook ends nothing')
    ticks(F.RESTORE_WAIT + 3)
    check(F.runs[back3.id] == nil and F.restoreDue[back3.id] ~= nil and roster[pt1c[1].id].online == false,
        '(restart) inside his Mog House nobody is called yet')
    local placed3 = {}
    local gamePlace3 = BotPlace
    BotPlace = function(id, zone, ...)
        placed3[id] = zone
        return gamePlace3(id, zone, ...)
    end

    xi.bots.partyKeep = { waitRunning = function(_, id) return id == pt1c[2].id end }
    back3.inMog = false
    ticks(1)
    check(F.runs[back3.id] ~= nil and F.restoreDue[back3.id] == nil and roster[pt1c[1].id].online == true,
        '(restart) out of the Mog House: the line-up is formed again, the pt1 bots log in beside him')
    local q3Told = told(back3)
    check(q3Told:find('Your alliance from your last session comes back together', 1, true) ~= nil and
        q3Told:find('At home when you left, not called: Quitthreee.', 1, true) ~= nil and recruits[homebody.id].out == 0,
        '(restart) one line; the squadmate at home stays home: ' .. q3Told)
    ticks(F.ZONE_GRACE + F.LEAVE_WAIT + 8)
    q3Told = q3Told .. told(back3)
    check(A.formed(back3) and #back3:getAlliance() == 5 and pt1c[1].party == back3.party and pt2c[1].party ~= back3.party and pt2c[1].party == pt2c[2].party,
        '(restart) the alliance stands as before: ' .. tostring(#back3:getAlliance()))
    check(placed3[pt1c[1].id] == back3.zone and placed3[pt1c[2].id] == nil and pt1c[2].party == back3.party,
        '(restart) a pt1 bot whose wait runs logs in where it was (not beside him) and still joins his party')
    xi.bots.partyKeep, BotPlace = nil, gamePlace3
    check(q3Told:find('Your alliance is back together:', 1, true) ~= nil and F.runs[back3.id].restoring == nil and back3:getCharVar(F.FORMED_VAR) == 1,
        '(restart) and he is told: ' .. q3Told)
    F.command(back3, { 'breakup' })
    ticks(F.LEAVE_WAIT + 2)
    told(back3)
    -- nothing left to form again (the line-up has nobody for pt2 / pt3): the mark is cleared, he is told once
    back3:setCharVar(F.FORMED_VAR, 1)
    A.plan(back3).lineup[2], A.plan(back3).lineup[3] = {}, {}
    F.loginNote(back3)
    ticks(F.RESTORE_WAIT + 1)
    local none = told(back3)
    check(back3:getCharVar(F.FORMED_VAR) == 0 and F.runs[back3.id] == nil and F.restoreDue[back3.id] == nil and
        none:find('could not be formed again', 1, true) ~= nil, '(restart) a line-up that cannot form again: the mark is cleared, said once: ' .. none)
end

-- squad_recruits.lua: a recruit in an alliance that goes on without its owner keeps the owner's place as long as an
-- invited bot waits (the owner comes back into that party)
check(recruitsSrc:find('keep = xi%.alliance%.AWAY_FREE', 1, false) ~= nil,
    'squad_recruits.lua: in an alliance a recruit waits A.AWAY_FREE for its owner, not R.OWNER_GONE_S')

-- (fix 4, item 9) "fill ptN <preset>" lines up the preset's squadmates with the preset's jobs, as "!squad preset call" sets them
local fix4 = {}
function fix4.fill()
    local filler = character(60, 'Filla', false)
    squads[60] =
    {
        { id = 901, slot = 1, name = 'Aya', mjob = 1, sjob = 0, new = true },
        { id = 902, slot = 2, name = 'Bea', mjob = 3, sjob = 0, new = true },
        { id = 903, slot = 3, name = 'Cid', mjob = 4, sjob = 0, new = true },
    }
    local preset =
    {
        find = function() return 1 end,
        name = function() return 'Mages' end,
        members = function(_, squad)
            return
            {
                { mate = squad[1], mjob = 3, sjob = 4 }, -- Aya: WAR -> WHM/BLM
                { mate = squad[2], mjob = 3, sjob = 0 }, -- Bea: as she is
                { mate = squad[3], mjob = 22, sjob = 0 }, -- Cid: a job the squad refuses
            }
        end,
    }
    package.loaded['modules/custom/lua/squad_presets'] = preset
    local keepCommand = xi.squad.command
    local quiet = {}
    xi.squad.command = function(player, action, slot, job)
        quiet[#quiet + 1] = xi.squad.quietSave == true
        for _, mate in ipairs(squads[player:getID()] or {}) do
            if tostring(mate.slot) == slot and action == 'job' and job ~= 'RUN' then
                mate.mjob = A.JOB_ID[string.lower(job)]
            elseif tostring(mate.slot) == slot and action == 'sub' then
                mate.sjob = job == 'none' and 0 or A.JOB_ID[string.lower(job)]
            end
        end
    end

    F.command(filler, { 'fill', 'pt2', 'mages' })
    local said = told(filler)
    local aya, bea, cid = squads[60][1], squads[60][2], squads[60][3]
    check(aya.mjob == 3 and aya.sjob == 4 and bea.mjob == 3, 'fill: the preset\'s jobs are set (Aya WHM/BLM): ' .. said)
    check(cid.mjob == 4 and said:find('Cid keeps its job: it cannot be RUN now', 1, true) ~= nil, 'a job the squad refuses: kept, and said')
    check(said:find('pt2: 3 from Mages. 1 took the jobs of the preset.', 1, true) ~= nil, 'the answer says how many took the preset\'s jobs: ' .. said)
    local allQuiet = #quiet > 0
    for _, q in ipairs(quiet) do
        allQuiet = allQuiet and q
    end

    check(allQuiet and xi.squad.quietSave == nil, 'the job commands run quiet, as a preset call runs them')
    check(#A.plan(filler).lineup[2] == 3, 'all three lined up for pt2')
    -- (fix 5, review 3-B finding 7) a member add refuses keeps its own jobs
    preset.members = function(_, squad)
        return { { mate = squad[1], mjob = 4, sjob = 3 } } -- Aya: WHM/BLM -> BLM/WHM, but she is in pt2 already
    end

    F.command(filler, { 'fill', 'pt2', 'mages' })
    said = told(filler)
    check(aya.mjob == 3 and aya.sjob == 4 and said:find('pt2: 0 from Mages.', 1, true) ~= nil and said:find('took the jobs', 1, true) == nil,
        '(fix 5) fill: a member add refuses gets its own jobs back: ' .. said)
    xi.squad.command = keepCommand
    package.loaded['modules/custom/lua/squad_presets'] = nil
end

fix4.fill()

-- (fix 4, item 7) "form" right after "breakup" beside monsters: the leader of a released party fell in its fight. The lead goes
-- to a member that stands and the party joins; before, the form waited 3 minutes and failed
function fix4.deadLeader()

-- (round 7, the owner: a full wipe) the player releases to the Home Point: every fallen member of the line-up goes too, with no
-- wait, and comes back to the player; one line. A Raise (weakness) is no release; "release all yes" does the same with the
-- player standing
do
    local lead = character(90, 'Leadr', false)
    local m1, m2, m3 = bot('Fone', true), bot('Ftwo', true), bot('Fthr', true)
    F.command(lead, { 'add', 'Fone', 'pt1' })
    F.command(lead, { 'add', 'Ftwo', 'pt2' })
    F.command(lead, { 'add', 'Fthr', 'pt2' })
    F.command(lead, { 'form' })
    ticks(5)
    told(lead)
    check(A.formed(lead), '(round 7) formed')
    m1.alive, m2.alive, lead.alive = false, false, false
    ticks(2)
    lead.alive, lead.effects[xi.effect.WEAKNESS] = true, true
    ticks(2)
    check(states[m1.id].releaseNow == nil and told(lead) == '', '(round 7) the player raised (weak): nobody is released')
    lead.alive = false
    ticks(2)
    lead.alive, lead.effects[xi.effect.WEAKNESS] = true, nil
    ticks(2)
    local said = told(lead)
    check(states[m1.id].releaseNow == true and states[m1.id].releaseBack == true and states[m2.id].releaseNow == true and states[m3.id].releaseNow == nil,
        '(round 7) the player back at the Home Point: the fallen release with no wait, the one standing is left alone')
    check(said:find('2 fallen members released with you', 1, true) ~= nil and select(2, said:gsub('%[Alliance%]', '')) == 1, '(round 7) one line: ' .. said)
    check(A.formed(lead) and F.runs[lead.id].want[m1.id] ~= nil and F.runs[lead.id].want[m2.id].party == 2, '(round 7) the alliance and the line-up stay')
    states[m1.id].releaseNow, states[m1.id].releaseBack, states[m2.id].releaseNow, states[m2.id].releaseBack = nil, nil, nil, nil
    -- release all, the player standing
    check(F.releaseFallen(lead) == 2 and states[m2.id].releaseBack == true, '(round 7) release all: both fallen')
    m1.alive, m2.alive = true, true
    check(F.releaseFallen(lead) == 0, '(round 7) nobody down: nobody released')
    m1.battlefield = nil
end

-- (round 7) after a wipe a party fell out of the formed alliance under its fallen leader: no Raise row reaches it there. The
-- repair passes the lead to a member that stands; with nobody standing the party is taken back in as it is
do
    local former = character(80, 'Wiped', false)
    local one = bot('Ein', true)
    local lead = bot('Zwei', true)
    local other = bot('Drei', true)
    BotMakeLeader = function(id, name)
        local p = chars[id].party
        for _, member in ipairs(p and p.members or {}) do
            if member.name == name then
                p.leader = member
                return true
            end
        end

        return false
    end

    F.command(former, { 'add', 'Ein', 'pt1' })
    F.command(former, { 'add', 'Zwei', 'pt2' })
    F.command(former, { 'add', 'Drei', 'pt2' })
    F.command(former, { 'form' })
    ticks(5)
    told(former)
    check(A.formed(former) and lead.party ~= nil and lead.party.alliance ~= nil, '(round 7) formed with pt2 in the alliance')
    local head = lead.party.leader
    head.alive, (head == lead and other or lead).alive = false, false
    BotAllianceLeave(head.id)
    check(lead.party.alliance == nil, '(round 7) pt2 is out of the alliance, every member down')
    ticks(3)
    check(lead.party.alliance ~= nil and lead.party.alliance == former.party.alliance, '(round 7) nobody of pt2 stands: the repair takes the party back in as it is')
    BotAllianceLeave(lead.party.leader.id)
    local up = lead.party.leader == lead and other or lead
    up.alive = true
    ticks(3)
    check(lead.party.alliance ~= nil and lead.party.leader == up, '(round 7) one stands: the lead passes to it and the party joins')
    lead.alive, other.alive = true, true
    BotMakeLeader = nil
end
    local former = character(70, 'Former', false)
    local one = bot('Uno', true)
    local lead = bot('Duo', true)
    local other = bot('Tre', true)
    BotJoinParty(one.id, former.id)
    BotJoinParty(other.id, lead.id)
    lead.alive = false
    BotMakeLeader = function(id, name)
        local p = chars[id].party
        for _, member in ipairs(p and p.members or {}) do
            if member.name == name then
                p.leader = member
                return true
            end
        end

        return false
    end

    F.command(former, { 'add', 'Uno', 'pt1' })
    F.command(former, { 'add', 'Duo', 'pt2' })
    F.command(former, { 'add', 'Tre', 'pt2' })
    told(former)
    F.command(former, { 'form' })
    ticks(5)
    local said = told(former)
    check(A.formed(former) and former:checkSoloPartyAlliance() == 2 and other.party.leader == other, 'a fallen leader: the lead passes and the party joins at once: ' .. said)
    check(A.record(former).leaders[2] == other.id and said:find('could not be formed', 1, true) == nil, 'the hidden leader is the one that stands')
    BotMakeLeader = nil
end

fix4.deadLeader()

-- (fix 4, items 4 and 5) co-op: two players allied by the game's own invite; "form" builds the host's remaining party into it,
-- and each player's views and "add" go by the game alliance's numbers
function fix4.coop()

-- (fix 5, review 3-B findings 5 and 6) co-op forming: he stands alone in his party; she leads the alliance
do
    local host = character(110, 'Hostal', false)
    local her = character(111, 'Visita', false)
    local v1, v2 = bot('Vone', true), bot('Vtwo', true)
    host.party = { leader = host, members = { host } }
    BotJoinParty(v1.id, her.id)
    BotJoinParty(v2.id, her.id)
    her.party.alliance = { her.party, host.party }
    host.party.alliance = her.party.alliance
    local gameJoin = BotAllianceJoin
    local asked = nil
    BotAllianceJoin = function(id, headId)
        asked = id
        if headId == host.id and world[id] ~= nil then
            return false, 'not alliance leader'
        end

        return gameJoin(id, headId)
    end

    local invited = F.invited(host)
    BotAllianceJoin = gameJoin
    check(invited ~= nil and invited.refusal ~= nil and invited.refusal:find('Visita leads this alliance', 1, true) ~= nil and (asked == v1.id or asked == v2.id),
        '(fix 5) alone in his party: a bot of hers that leads nothing answers for the game, and form says who leads')
    host.party.alliance, her.party.alliance = nil, nil

    -- finding 6: invited, two parties at most are his (pt3 is hers): the line-up by job is built for two
    local entries = mix('PLD WHM WHM RDM BRD WAR SAM THF BLM BLM BLM SMN COR DRK')
    local parties = F.arrange(entries, 1, 2)
    check(parties == 2 and sizeOf(entries, 3) == 0 and sizeOf(entries, 1) + sizeOf(entries, 2) <= 11, '(fix 5) capped at two parties: nobody is placed in pt3')
end
    local host = character(100, 'Zelko', false)
    local her = character(101, 'Secunda', false)
    local z1, z2, z3 = bot('Zone', true), bot('Ztwo', true), bot('Zthree', true)
    local z4, z5 = bot('Zfour', true), bot('Zfive', true)
    local s1, kelin = bot('Sone', true), bot('Kelin', true)
    BotJoinParty(z1.id, host.id)
    BotJoinParty(s1.id, her.id)
    BotJoinParty(kelin.id, her.id)
    host.party.alliance = { host.party, her.party } -- (/acmd invite: his alliance, her party in it)
    her.party.alliance = host.party.alliance
    A.plan(host).lineup = { { 'zone' }, { 'ztwo', 'zthree', 'kelin' }, { 'zfour', 'zfive' } }
    told(host)
    local gameJoin = BotAllianceJoin
    BotAllianceJoin = function(id, headId)
        if headId == host.id and chars[id] and chars[id].party == host.party then
            return false, 'not alliance leader'
        end

        return gameJoin(id, headId)
    end

    F.command(host, { 'form' })
    local said = told(host)
    check(said:find('Secunda leads this alliance: Secunda can give you the lead (/acmd leader Zelko), then form again.', 1, true) ~= nil and F.runs[host.id] == nil,
        'allied by invite, but she leads it: form says exactly what to do: ' .. said)
    BotAllianceJoin = gameJoin
    F.command(host, { 'form' })
    said = told(host)
    check(said:find('Forming the alliance', 1, true) ~= nil and said:find('pt3 stays out: Secunda\'s party takes the third place (Zfour, Zfive).', 1, true) ~= nil,
        'allied by invite with his lead: form builds his pt2 into it, pt3 stays out: ' .. said)
    check(said:find('Kelin is playing with Secunda', 1, true) ~= nil, 'her bot in his line-up stays hers')
    ticks(F.LEAVE_WAIT + 6)
    told(host)
    check(A.formed(host) and #host.party.alliance == 3 and A.partyOf(z2) == 2 and A.partyOf(s1) == 3 and A.partyOf(her) == 3,
        'three parties: his 1 and 2, hers the free number 3')

    -- the host's view of her party and her bot
    F.command(host, {})
    said = told(host)
    check(said:find('pt3: Secunda\'s party (3)', 1, true) ~= nil, 'host view: "pt3: Secunda\'s party (3)": ' .. said)
    check(said:find('pt2 (2): Ztwo, Zthree, Kelin (with Secunda)', 1, true) ~= nil, 'host view: "Kelin (with Secunda)", not "(not out)", and not counted: ' .. said)

    -- (fix 4) reading makes no record
    local reader = character(102, 'Reader', false)
    F.command(reader, {})
    check(A.record(reader) == nil and told(reader):find('not formed', 1, true) ~= nil, '!squad alliance for a player with no record: shown, no record made')

    -- her view: the alliance she stands in
    F.command(her, {})
    said = told(her)
    check(said:find('Zelko\'s alliance:', 1, true) ~= nil and said:find('pt1: Zelko\'s party (2)', 1, true) ~= nil and said:find('pt2: Zelko\'s party (2)', 1, true) ~= nil,
        'visitor view: each party with its game number and whose it is: ' .. said)
    check(said:find('pt3: your party (3): Secunda, Sone, Kelin', 1, true) ~= nil and said:find('you change only your own members', 1, true) ~= nil,
        'visitor view: her own members, and what she can change')
    check(said:find('not formed', 1, true) == nil, 'not "not formed"')

    -- her "add" and her tells use the game's numbers
    F.command(her, { 'add', 'Sone', 'pt3' })
    check(told(her):find('Sone is in pt3 already.', 1, true) ~= nil, 'visitor add: in pt3 already, by the game\'s number')
    F.command(her, { 'add', 'Sone', 'pt2' })
    check(told(her):find('pt2 is not your party: in Zelko\'s alliance yours is pt3', 1, true) ~= nil, 'visitor add into his party: refused, with her number')
    tells = {}
    F.onTell(s1, 'Secunda', 'join pt3')
    check(told(her):find('Sone is in pt3 already.', 1, true) ~= nil, 'her tell "join pt3": the game alliance\'s numbers')
    F.command(her, { 'form' })
    check(told(her):find('You stand in Zelko\'s alliance', 1, true) ~= nil, 'her form: whose alliance it is, and what she changes')

    -- (fix 5, item 5) her breakup: she formed nothing, nothing goes; both are told
    F.command(her, { 'breakup' })
    said = told(her)
    check(said:find('You have no extra parties to send home: your party stays allied with Zelko\'s', 1, true) ~= nil and A.formed(host),
        '(fix 5) the visitor\'s breakup: nothing of hers to send home, the alliance stands: ' .. said)
    check(told(host):find('Secunda has no extra parties to send home', 1, true) ~= nil, '(fix 5) and the host is told')

    -- (fix 5, item 5) his breakup: his pt2 goes, the game alliance with her party stands
    local gameBreakup, brokeAll = BotAllianceBreakup, false
    BotAllianceBreakup = function(id)
        brokeAll = true
        return gameBreakup(id)
    end

    F.command(host, { 'breakup' })
    said = told(host)
    BotAllianceBreakup = gameBreakup
    check(not brokeAll and said:find('Your pt2 left the alliance; your party stays allied with Secunda\'s.', 1, true) ~= nil,
        '(fix 5) the host\'s breakup in a co-op alliance: only his pt2 goes: ' .. said)
    check(told(her):find('Zelko sent pt2 home: your party stays allied with Zelko\'s.', 1, true) ~= nil, '(fix 5) and the visitor is told')
    check(host.party.alliance ~= nil and #host.party.alliance == 2 and her.party.alliance == host.party.alliance and z2.party == nil and
        not A.formed(host) and s1.vars.ALLY_PARTY == 0 and z1.vars.ALLY_PARTY == 0,
        '(fix 5) the game alliance of the two players\' parties stands, his pt2 members are out, every ALLY_PARTY is 0')
    check(F.breaking[host.id] == nil, '(fix 5) nothing waits for a game breakup that was not sent')
    host.party.alliance, her.party.alliance = nil, nil
end

fix4.coop()

-- (fix 6, item 1; replaced 2026-12-14 by the built-in Alliance set) a member with no Rule Set of its own runs the Stock Alliance
-- set in a formed alliance by itself (squad_rulesets.lua R.choice); a set of the player's own is never changed. The merge, the
-- command and the notices about members lacking the alliance rows are gone.
fix4.rules6 = function()
    check(F.isAllianceRow == nil and F.mergeRows == nil and F.rulesOf == nil and F.lackingRows == nil and F.rulesCommand == nil and
        F.rulesFor == nil, 'the row merge is gone (the Stock Alliance set replaces it)')
    local owner = character(120, 'Ruler', false)
    F.command(owner, { 'rules', 'all' })
    local said = told(owner)
    check(said:find('!squad alliance [form', 1, true) ~= nil and said:find('rules', 1, true) == nil,
        '!squad alliance rules is gone: the usage line, which no longer offers it: ' .. said)
    check(A.record(owner) == nil, 'and it made no record')
end

fix4.rules6()

-- (fix 9, soak S) a pt1 line-up that names members no longer in the party ("Suggest again" clears pt2 and pt3 only): the bots
-- in the player's party come first, pt1 never holds more than five beside the player, and the names that no longer fit leave
-- pt1 (to the player's pt2 / pt3 when he lined those up, else to be placed by job), so nobody is called and sent home
fix4.stalePt1 = function()
    local lead = character(130, 'Staler', false)
    local inParty, stale = {}, {}
    for i = 1, 3 do
        inParty[i] = bot(string.format('Here%d', i), true)
        BotJoinParty(inParty[i].id, lead.id)
    end

    for i = 1, 5 do
        stale[i] = bot(string.format('Gone%d', i), false)
    end

    local lineup = { { 'here1', 'gone1', 'gone2', 'gone3', 'gone4' }, {}, {} }
    local before, changed = F.ownPartyFirst(lead, lineup)
    check(changed == true and #before == 5, 'the old pt1 is handed back to undo')
    check(#lineup[1] == 5, string.format('pt1 holds five beside the player, not more (%d)', #lineup[1]))
    check(lineup[1][1] == 'here1' and lineup[1][2] == 'here2' and lineup[1][3] == 'here3' and lineup[1][4] == 'gone1' and
        lineup[1][5] == 'gone2', 'the bots in the party first (in pt1 order, then the rest), then the old names: ' ..
        table.concat(lineup[1], ' '))
    check(#lineup[2] == 0 and #lineup[3] == 0, 'with no pt2 / pt3 lined up the names left out are placed by job, not seated')

    lineup = { { 'gone1', 'gone2', 'gone3', 'gone4', 'gone5' }, { 'x1' }, { 'y1' } }
    F.ownPartyFirst(lead, lineup)
    check(#lineup[1] == 5 and lineup[1][1] == 'here1' and lineup[1][4] == 'gone1' and lineup[1][5] == 'gone2',
        'a full pt1 of old names: the party\'s bots take their places')
    check(lineup[2][2] == 'gone3' and lineup[2][3] == 'gone4' and lineup[2][4] == 'gone5',
        'the old names that no longer fit go to the player\'s pt2 while it has room: ' .. table.concat(lineup[2], ' '))

    lineup = { { 'here2', 'here1', 'here3' }, {}, {} }
    local _, again = F.ownPartyFirst(lead, lineup)
    check(again == false and lineup[1][1] == 'here2', 'a pt1 that is the party already is left as it is')

    lineup = { { 'gone1' }, { 'here1' }, {} }
    F.ownPartyFirst(lead, lineup)
    check(lineup[2][1] == 'here1' and lineup[1][1] == 'here2' and #lineup[1] == 3, 'a party bot lined up for pt2 stays in pt2')
    for i = 1, 3 do
        leaveParty(inParty[i])
    end
end

fix4.stalePt1()

-----------------------------------
-- (review 2026-12-15, findings F1 to F5) a member another player takes, the end of a long absence, a hidden leader let go in
-- the same pass, a breakup while forming, a lined-up recruit whose party is full
-----------------------------------
local review = {}

-- a recruit of another owner than the cast's player
local function recruitOf(owner, name, out)
    local e = bot(name, out)
    recruits[e.id] = { owner = owner.id, name = name, mn = '', out = out and 1 or 0, off = 0, mate = 0 }
    return e
end

-- F1: another player takes a member the first player's run held: no trace of the first wish is left. F2: half an hour
-- later the first run ends, and its pt2 members leave their party (no party of bots without its player)
review.taken = function()
    local first = character(140, 'Firsty', false)
    local second = character(141, 'Secondo', false)
    local f1 = bot('Fone', true)
    local x, y = bot('Fxlead', true), bot('Fyfol', true)
    A.plan(first).lineup = { { 'fone' }, { 'fxlead', 'fyfol' }, {} }
    F.command(first, { 'form' })
    ticks(F.LEAVE_WAIT + 4)
    check(A.formed(first) and x.party ~= nil and x.party.leader == x and y.party == x.party, '(F1) formed: Fxlead leads pt2 with Fyfol')
    away(first)
    ticks(A.GONE_AFTER + F.GONE_AFTER)
    check(A.register(second, x, 1) == true, '(F1) another player takes the pt2 leader of a player who logged out')
    check(F.runs[first.id].want[x.id] == nil and F.wantedBy[x.id] == nil, '(F1) the first run lets go of it, and F.wantedBy too')
    x.answered = nil
    check(F.onInvite(x, 'Visitor') == false and x.answered == nil, '(F1) so it does not decline a later invitation for ever')
    told(first)
    clock = clock + F.AWAY_END
    ticks(2)
    check(F.runs[first.id] == nil, '(F2) after half an hour away the first run is gone')
    check(y.party == nil or y.party.leader ~= x, '(F2) its pt2 member left the party it stood in without its player')
    check(x.party ~= nil and x.party.leader == x, '(F2) the member the other player took stays where it is')
    leaveParty(x)
    leaveParty(f1)
    A.unregister(x.id)
end

review.taken()

-- a bot that leads a hunting party of its own, added to pt2: it comes alone, its friend that nobody lined up does not come along
review.ownParty = function()
    local p = character(145, 'Sixthy', false)
    local names = { 'Opone', 'Optwo', 'Opthree', 'Opfour' }
    for _, name in ipairs(names) do
        bot(name, true)
    end

    A.plan(p).lineup = { { 'opone' }, { 'optwo', 'opthree' }, {} }
    F.command(p, { 'form' })
    ticks(F.LEAVE_WAIT + 6)
    check(A.formed(p) and #p:getAlliance() == 4, '(own party) an alliance of 4')
    F.command(p, { 'kick', 'Optwo' })
    F.command(p, { 'kick', 'Opthree' })
    ticks(F.LEAVE_WAIT + 2)

    local lead, friend = bot('Opleader', true), bot('Opfriend', true)
    BotJoinParty(friend.id, lead.id)
    F.command(p, { 'add', 'Opleader', 'pt2' })
    ticks(F.LEAVE_WAIT + 6)
    check(friend.party == nil or friend.party ~= lead.party, '(own party) it leaves its own party')
    check(#p:getAlliance() == 2 and told(p):find('pt2 has only Opleader', 1, true) ~= nil, '(own party) alone in pt2: the player is told')
    F.command(p, { 'add', 'Opfour', 'pt2' })
    ticks(F.LEAVE_WAIT + 6)
    check(partyNames(lead) == 'Opleader Opfour' and #p:getAlliance() == 4,
        '(own party) pt2 is who was added: ' .. partyNames(lead))
    F.command(p, { 'breakup' })
    told(p)
end

review.ownParty()

-- F3: the hidden leader of pt2 is let go in the pass (dismissed while still online) before its party has a second member:
-- no error, the pass goes on
review.leaderDropped = function()
    local p = character(142, 'Thirdy', false)
    local t1 = bot('Tone', true)
    local ra, rb = recruitOf(p, 'Trecra', true), recruitOf(p, 'Trecrb', true)
    A.plan(p).lineup = { { 'tone' }, { 'trecra', 'trecrb' }, {} }
    F.command(p, { 'form' })
    told(p)
    check(F.runs[p.id] ~= nil and F.runs[p.id].state == 'forming', '(F3) forming')
    -- rb is still on its way: pt2 has its leader alone
    roster[rb.id].online, world[rb.id] = false, nil
    ticks(1)
    local c3 = A.record(p)
    check(c3.leaders[2] == ra.id and ra.party == nil, '(F3) Trecra leads pt2, alone so far')
    recruits[ra.id].out = 0 -- (dismissed; its character is still in the world this second)
    local printed = {}
    local gamePrint = print
    print = function(text)
        printed[#printed + 1] = tostring(text)
    end

    ticks(1)
    print = gamePrint
    check(#printed == 0, string.format('(F3) the pass that lets the leader go runs through: %s', table.concat(printed, ' | ')))
    check(F.runs[p.id] ~= nil and F.runs[p.id].want[ra.id] == nil and c3.leaders[2] ~= ra.id, '(F3) the leader is let go, and leads pt2 no more')
    F.command(p, { 'breakup' })
    told(p)
    leaveParty(t1)
end

review.leaderDropped()

-- F4: breakup while still forming, after pt2 joined the game's alliance: the game alliance goes too, the next form works
review.breakForming = function()
    local p = character(143, 'Fourthy', false)
    local g1, g2, g3 = bot('Gone4', true), bot('Gtwo4', true), bot('Gthree4', true)
    A.plan(p).lineup = { { 'gone4' }, { 'gtwo4', 'gthree4' }, {} }
    F.command(p, { 'form' })
    ticks(F.LEAVE_WAIT + 4)
    check(p:checkSoloPartyAlliance() == 2, '(F4) pt2 joined the game alliance')
    F.runs[p.id].state = 'forming' -- (pt3 still on its way)
    told(p)
    F.command(p, { 'breakup' })
    check(told(p):find('The alliance has ended', 1, true) ~= nil and F.runs[p.id] == nil, '(F4) breakup while forming ends it')
    check(p:checkSoloPartyAlliance() ~= 2, '(F4) and the game alliance is gone too')
    F.command(p, { 'form' })
    check(told(p):find('Forming the alliance', 1, true) ~= nil, '(F4) the next form works')
    ticks(F.LEAVE_WAIT + 4)
    check(A.formed(p), '(F4) and forms')
    F.command(p, { 'breakup' })
    told(p)
    BotAllianceBreakup(p.id)
    ticks(1)
    leaveParty(g1)
    leaveParty(g2)
    leaveParty(g3)
end

review.breakForming()

-- F5: a recruit lined up for a party that is full gets a party with room; with no room anywhere it is told why
review.fullParty = function()
    local p = character(144, 'Fifthy', false)
    local lineup = { {}, {}, {} }
    local sizes = { 5, 6, 6 }
    for n = 1, 3 do
        for i = 1, sizes[n] do
            local name = string.format('Hp%dm%d', n, i)
            bot(name, true)
            lineup[n][#lineup[n] + 1] = string.lower(name)
        end
    end

    A.plan(p).lineup = lineup
    F.command(p, { 'form' })
    ticks(F.LEAVE_WAIT + 6)
    check(A.formed(p) and #p:getAlliance() == 18, '(F5) a full alliance of 18')
    told(p)
    local late = recruitOf(p, 'Latecomer', true)
    table.insert(A.plan(p).lineup[2], 'latecomer')
    local r5 = F.runs[p.id]
    check(F.places(late, p) == false and r5.want[late.id] == nil, '(F5) no room anywhere: not given a full party')
    ticks(1)
    check(told(p):find('No place for Latecomer: every party of your alliance is full.', 1, true) ~= nil, '(F5) and the player is told why')
    local gone = nil
    for id, w in pairs(r5.want) do
        if w.party == 1 then
            gone = id
        end
    end

    r5.want[gone] = nil -- (a pt1 member went home)
    check(F.places(late, p) == true and r5.want[late.id] ~= nil and r5.want[late.id].party == 1,
        '(F5) lined up for full pt2: it gets pt1, which has room')
    F.command(p, { 'breakup' })
    told(p)
end

review.fullParty()

-- (2026-12-20, the owner's live test: a member added from the plans menu travelled two minutes without a word) in the
-- field, members called from other areas travel (call_timer.lua T.arrive): a form says once, in one line, who is on the
-- way and how long; one member of each party says it in its party; an add of one says it in its own line
review.onWay = function()
    local p = character(145, 'Fieldy', false)
    p.getZone = function() return { getTypeMask = function() return 0 end } end -- (the field)
    local away = {}
    for i = 1, 4 do
        away[i] = bot(string.format('Away%d', i), true)
        away[i].zone, roster[away[i].id].zone = 200, 200
    end

    local chatted = {}
    local realChat = BotChat
    BotChat = function(id, kind, text)
        chatted[#chatted + 1] = { id = id, text = text }
        return true
    end

    xi.callTimer.forgetTold()
    A.plan(p).lineup = { { 'away1', 'away2' }, { 'away3', 'away4' }, {} }
    F.command(p, { 'form' })
    local text = told(p)
    local _, many = text:gsub('On the way: ', '')
    local _, single = text:gsub('is on the way: ', '')
    check(many == 1 and single == 0 and text:find('[Alliance] On the way: Away1, Away2, Away3, Away4 (about 5 min).', 1, true) ~= nil,
        string.format('(onway) a form in the field: one line names who travels and how long: %s', text))
    check(#chatted == 0, '(onway) nobody speaks before it is in a party')
    ticks(F.LEAVE_WAIT + 4)
    for i = 1, 4 do
        xi.callTimer.sayDue(away[i])
    end

    local by = {}
    for _, c in ipairs(chatted) do
        by[c.id] = (by[c.id] or 0) + 1
    end

    local p1 = (by[away[1].id] or 0) + (by[away[2].id] or 0)
    local p2 = (by[away[3].id] or 0) + (by[away[4].id] or 0)
    check(p1 == 1 and p2 == 1 and chatted[1].text == 'On my way, about 5 minutes.',
        string.format('(onway) one party line from each party (pt1 %d, pt2 %d)', p1, p2))
    local late = bot('Away5', true)
    late.zone, roster[late.id].zone = 200, 200
    told(p)
    F.command(p, { 'add', 'Away5', 'pt2' })
    text = told(p)
    _, single = text:gsub('Away5 is on the way: about 5 min%.', '')
    _, many = text:gsub('On the way: ', '')
    check(single == 1 and many == 0, string.format('(onway) an add to the formed alliance: its own line, once: %s', text))
    F.command(p, { 'breakup' })
    told(p)
    BotChat = realChat
    xi.callTimer.forgetTold()
end

review.onWay()

-- (co-op, 2026-12-26) the player gives the lead of pt1 to the other player in it: his members stay where they are
function review.leadPassed()
    local p, friend = character(2001, 'Leadone', false), character(2002, 'Leadtwo', false)
    bot('Qx1', true)
    recruitOf(p, 'Qx2', true)
    bot('Qx3', true)
    bot('Qx4', true)
    A.plan(p).lineup = { { 'qx1', 'qx2' }, { 'qx3', 'qx4' }, {} }
    F.command(p, { 'form' })
    ticks(20)
    friend.party = p.party
    table.insert(p.party.members, friend)
    ticks(5)
    local kept, leave, leaves = partyNames(p), BotLeaveParty, 0
    BotLeaveParty = function(id)
        leaves = leaves + 1
        return leave(id)
    end

    p.party.leader = friend
    ticks(60)
    BotLeaveParty = leave
    check(leaves == 0 and partyNames(p) == kept and kept:find('Qx1', 1, true) ~= nil and kept:find('Qx2', 1, true) ~= nil,
        string.format('(co-op) the other player leads pt1 now: nobody leaves (%d left): %s', leaves, partyNames(p)))
    F.command(p, { 'breakup' })
    told(p)
end

review.leadPassed()

io.write(string.format('test_alliance_form_flow: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
