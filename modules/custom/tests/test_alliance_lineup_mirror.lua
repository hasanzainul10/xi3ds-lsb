-----------------------------------
-- Stand-in tests for the plan's Members mirroring who is out (alliance_form.lua, 2026-12-16, plans; BUILD-SPLIT S3): in one
-- party pt1 follows who comes out and who goes home, adding to pt1 calls a squadmate and invites a bot player, taking one
-- out sends it home, parties 3 / 1 (refused while formed), home [ptN], clear ptN, xi.alliance.lineup.bring (load "with
-- its members"), the battlefield and co-op refusals, and the same words without plans (a Classic player) as before.
-- The game's parties are the model of test_alliance_form_flow.lua (copied below). No game needed.
--   luajit test_alliance_lineup_mirror.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_lineup_mirror.lua <server root>')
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
local timers = {}
local squadCalls = {}
local squads = {}   -- [owner id] = { mate, ... }

xi =
{
    objType = { PC = PC, MOB = 4 },
    msg = { channel = { SYSTEM_3 = 121 } },
    effect = { LEVEL_SYNC = 1, WEAKNESS = 2, LEAVEGAME = 3, MOUNTED = 4 },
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

    function e:timer(ms, fn)
        timers[#timers + 1] = { at = clock + ms / 1000, fn = fn, e = self }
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
xi.squad.alliancesOn = function() return true end
local withPlans = {} -- [char id] = true: this player has plans (squad.lua xi.squad.plansOn: the switch on and New squadmates)
xi.squad.plansOn = function(player) return withPlans[player:getID()] == true end
xi.squad.plansClassic = function() return 'Plans need New squadmates.' end
xi.squad.howNew = function() return 'how' end
dofile(root .. '/modules/custom/lua/alliance.lua')
local A = xi.alliance
dofile(root .. '/modules/custom/lua/alliance_form.lua')
local F = xi.alliance.form
check(type(F) == 'table' and type(F.mirror) == 'function' and type(F.home) == 'function' and type(F.parties) == 'function',
    'alliance_form.lua loads with the mirror, home and parties')
check(type(F.summon) == 'function', 'F.summon is exported for the Friends tab\'s Invite')
check(type(A.lineup) == 'table' and type(A.lineup.bring) == 'function', 'xi.alliance.lineup.bring is filled')

-- alliance_plans.lua's answers to the menu, as stand-ins
A.plans =
{
    tell = function(player, text) player:printToPlayer(text) end,
    summaryLine = function(player, key) return string.format('squadpanel:%s|stand-in', key) end,
    ok = function(player, what, n) player:printToPlayer(string.format('squadpanel:alok|%s|%d', what, n)) end,
}

local function ticks(n)
    for _ = 1, n do
        clock = clock + 1
        local due = timers
        timers = {}
        for _, t in ipairs(due) do
            if t.at <= clock then
                t.fn(t.e)
            else
                timers[#timers + 1] = t
            end
        end

        F.tick(clock)
        A.tick(clock)
    end
end

local function has(list, name)
    for _, v in ipairs(list) do
        if v == name then
            return true
        end
    end

    return false
end

-----------------------------------
-- the cast
-----------------------------------
local me = character(1, 'Sprinkles', false)
withPlans[me.id] = true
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

local called = {}
xi.recruits.call = function(player, word)
    local id = tonumber(word)
    called[#called + 1] = id
    recruits[id].out = 1
    roster[id].online = true
    world[id] = chars[id]
    chars[id].zone = player.zone
    return true
end

xi.recruits.dismiss = function(player, word, quiet)
    local id = tonumber(word)
    recruits[id].out = 0
    leaveParty(chars[id])
    roster[id].online = false
    world[id] = nil
    return true
end

local oriel = recruit('Oriel', true, 1)
local koten = recruit('Koten', true, 2)
local pakuka = recruit('Pakuka', false, 3)
local mira = bot('Mira', true)
local yotri = bot('Yotri', false)
local dax = bot('Dax', true)
local lone = bot('Lone', true)
BotJoinParty(oriel.id, me.id)
BotJoinParty(koten.id, me.id)
A.ensure(me) -- (alliance_plans.lua plans.ensure: a player with plans always has a plan in use)
local lineup = function() return A.plan(me).lineup end

-----------------------------------
-- pt1 follows what the player does (2026-12-16, the rule after review: never a clock)
-----------------------------------
-- (squad_recruits.lua R.dismiss: the player's reason tells the line-up, a game's reason is kept on the squadmate; a
-- squadmate in a fight does not leave the party until it ends)
xi.recruits.dismiss = function(player, word, quiet, why)
    local id = tonumber(word)
    recruits[id].out = 0
    recruits[id].away = why ~= 'player' and why or nil
    if why == 'player' then
        F.tookOut(player, id, recruits[id].name, recruits[id].mn)
    end

    if not chars[id]:isEngaged() then
        leaveParty(chars[id])
        roster[id].online = false
        world[id] = nil
    end

    return true
end

local function fight(e, on)
    e.isEngaged = function()
        return on
    end
end

ticks(1)
check(has(lineup()[1], 'oriel') and has(lineup()[1], 'koten') and #lineup()[1] == 2, 'the members out are pt1 of the plan at once')
told(me)
BotJoinParty(mira.id, me.id) -- (a bot player joined by tell, or the player accepted it)
ticks(1)
check(has(lineup()[1], 'mira'), 'a bot player that joins the party appears in pt1')
check(F.rowState(me, 'mira', mira.id) == 'out', 'its row state: out')

-- the game sends a squadmate home for a while: it stays, with a state
xi.recruits.dismiss(me, tostring(koten.id), true, 'mount')
ticks(300)
me.effects[xi.effect.MOUNTED] = true
me:setCharVar('SQUAD_MOUNT_WAIT', 1)
check(has(lineup()[1], 'koten') and F.rowState(me, 'koten', koten.id) == 'wait-mount', 'mount wait: Koten stays in pt1, waiting (mount)')
-- (2026-12-16, review) the state is what holds it now: off the mount (no town), it is at home
me.effects[xi.effect.MOUNTED] = nil
check(F.rowState(me, 'koten', koten.id) == 'home', 'the player got off: no longer waiting, at home')
xi.squad.townKeepsOut = function() return true end
check(F.rowState(me, 'koten', koten.id) == 'wait-town', 'off the mount inside a town that keeps them out: waiting (town)')
xi.squad.townKeepsOut = nil
-- (round 4) a squadmate on a venture waits for the venture, whatever the player rides; the squad is read once a second
recruits[koten.id].away = 'venture'
local reads = 0
squads[1] = squads[1] or {}
squads[1][#squads[1] + 1] = { id = recruits[koten.id].mate, slot = 9, name = 'Koten' }
local getSquad = GetSquad
GetSquad = function(id)
    reads = reads + 1
    return getSquad(id)
end
xi.squad.ventures = { away = function(_, mate) return mate.name == 'Koten' end }
me.effects[xi.effect.MOUNTED] = true
check(F.rowState(me, 'koten', koten.id) == 'wait-venture' and F.rowState(me, 'koten', koten.id) == 'wait-venture' and reads == 1,
    'on a venture while the player rides: waiting (venture), the squad read once: ' .. reads)
me.effects[xi.effect.MOUNTED] = nil
xi.squad.ventures, GetSquad = nil, getSquad
table.remove(squads[1])
recruits[koten.id].away = 'mount'
xi.recruits.call(me, tostring(koten.id))
check(F.rowState(me, 'koten', koten.id) == 'coming', 'called back: coming')
BotJoinParty(koten.id, me.id)
ticks(1)
check(F.rowState(me, 'koten', koten.id) == 'out', 'and out again')
xi.recruits.dismiss(me, tostring(koten.id), true, 'town')
ticks(300)
xi.squad.townKeepsOut = function() return true end
check(has(lineup()[1], 'koten') and F.rowState(me, 'koten', koten.id) == 'wait-town', 'town wait: Koten stays in pt1, waiting (town)')
xi.squad.townKeepsOut = nil
xi.recruits.call(me, tostring(koten.id))
BotJoinParty(koten.id, me.id)
ticks(1)

-- a bot lagging through a zone line (offline a while), a relog of the player, a fall
leaveParty(mira)
roster[mira.id].online, world[mira.id] = false, nil
ticks(120)
check(has(lineup()[1], 'mira'), 'zone lag: a bot player not in the world for a while stays in pt1')
roster[mira.id].online, world[mira.id] = true, chars[mira.id]
ticks(30)
check(has(lineup()[1], 'mira'), 'back in the world, in no party but still following: it stays')
BotJoinParty(mira.id, me.id)
world[me.id] = nil
clock = clock + 600
world[me.id] = me
ticks(2)
check(has(lineup()[1], 'mira') and has(lineup()[1], 'koten') and has(lineup()[1], 'oriel'), 'a relog of the player takes nobody out')
koten.alive = false
ticks(60)
koten.alive = true
check(has(lineup()[1], 'koten'), 'a fall and a Raise take nobody out')

-- the player dismisses: out at once
xi.recruits.dismiss(me, tostring(koten.id), false, 'player')
check(not has(lineup()[1], 'koten') and koten.party == nil, 'the player dismisses Koten: out of pt1 at once')

-- a bot player that goes its own way: in another party
local other = character(2, 'Other', false)
BotJoinParty(lone.id, me.id)
ticks(1)
check(has(lineup()[1], 'lone'), 'Lone joined')
leaveParty(lone)
BotJoinParty(lone.id, other.id)
ticks(1)
check(not has(lineup()[1], 'lone'), 'a bot player that went to another party is taken out')
leaveParty(lone)
leaveParty(other)
BotJoinParty(lone.id, me.id)
ticks(1)
leaveParty(lone)
states[lone.id].mode = 'hunt'
ticks(1)
check(not has(lineup()[1], 'lone'), 'a bot player back in its own life (no party, not following) is taken out')
states[lone.id].mode = 'follow'

-- the 'member' event runs the mirror at once
local ok = pcall(A.fire, 'member', me, {}, 'out')
check(ok, 'the member event runs the mirror')

-----------------------------------
-- taking out in a fight: out of the plan at once, leaving, not put back; said once and truly
-----------------------------------
fight(oriel, true)
F.command(me, { 'kick', 'Oriel' })
local said = told(me)
check(said:find('Oriel goes home when the fight ends.', 1, true) ~= nil and not has(lineup()[1], 'oriel'), 'kick in a fight: ' .. said)
ticks(5)
check(not has(lineup()[1], 'oriel') and F.rowState(me, 'oriel', oriel.id) == 'leaving', 'the mirror does not put it back: leaving')
F.command(me, { 'home' })
said = told(me)
check(said:find('Oriel', 1, true) == nil, 'home does not send or name it again: ' .. said)
fight(oriel, false)
leaveParty(oriel) -- (the recruits' pass, after the fight)
ticks(1)
check(not has(lineup()[1], 'oriel'), 'gone after the fight')

-- a bot player's leave is a packet: until it lands it is leaving
BotJoinParty(mira.id, me.id)
ticks(1)
local leaveNow = BotLeaveParty
local held = {}
BotLeaveParty = function(id)
    held[#held + 1] = id
    return true
end

local cancelled = {}
xi.bots.cancelJoin = function(id)
    cancelled[#cancelled + 1] = id
end

F.command(me, { 'kick', 'Mira' })
told(me)
ticks(3)
check(not has(lineup()[1], 'mira') and mira.party == me.party, 'kick a bot player: out of pt1 while its leave is on the way')
check(cancelled[1] == mira.id, 'an Invite still on its way is cancelled (xi.bots.cancelJoin)')
BotLeaveParty = leaveNow
BotLeaveParty(mira.id)
ticks(1)

-- co-op: another real player in my party cannot send my bot player away (finding 4)
local guest = character(4, 'Guest', false)
withPlans[guest.id] = true
BotJoinParty(dax.id, me.id)
me.party.members[#me.party.members + 1] = guest
guest.party = me.party
A.ensure(guest)
ticks(1)
told(me)
F.command(guest, { 'kick', 'Dax' })
said = told(guest)
check(dax.party == me.party and said:find('Dax is playing with Sprinkles.', 1, true) ~= nil, 'a guest cannot send the host\'s bot home: ' .. said)
for i, member in ipairs(me.party.members) do
    if member == guest then
        table.remove(me.party.members, i)
    end
end

guest.party = nil
leaveParty(dax)
ticks(1)

-----------------------------------
-- (2026-12-20, the owner's decision) the game's own Remove (party menu, /pcmd kick; bots_party_keep.lua K.onKick calls
-- F.kicked after the game took it out): as Send home for that one, out of pt1, not put back by the mirror
-----------------------------------
BotJoinParty(mira.id, me.id)
ticks(1)
check(has(lineup()[1], 'mira'), '(game Remove) Mira is out, in pt1')
leaveParty(mira) -- (control: out of the party with nothing told, it stays in pt1 as before the fix)
ticks(3)
check(has(lineup()[1], 'mira'), '(game Remove, control) a leave nobody was told of: still in pt1')
BotJoinParty(mira.id, me.id)
ticks(1)
cancelled = {}
leaveParty(mira) -- (the game's Remove)
check(F.kicked(me, mira.id, 'Mira') == true, '(game Remove) F.kicked: pt1 held it')
check(not has(lineup()[1], 'mira') and cancelled[1] == mira.id, '(game Remove) out of pt1 at once, an Invite on its way cancelled')
ticks(5)
check(not has(lineup()[1], 'mira') and mira.party == nil and F.rowState(me, 'mira', mira.id) == 'home',
    '(game Remove) the mirror does not put it back: at home, not in the party: ' .. tostring(F.rowState(me, 'mira', mira.id)))
check(F.kicked(me, mira.id, 'Mira') == false, '(game Remove) a second word for one already out changes nothing')
BotJoinParty(mira.id, me.id) -- (invited again: in pt1 again)
ticks(1)
check(has(lineup()[1], 'mira'), '(game Remove) invited again, it is in pt1 again')
leaveParty(mira)
F.kicked(me, mira.id, 'Mira')
ticks(1)

-----------------------------------
-- load "keep who is out" (xi.alliance.lineup.keep)
-----------------------------------
local plan = { lineup = { { 'paku', 'ulli' }, { 'lone' }, {} } }
local line = A.lineup.keep(me, plan)
check(plan.lineup[1][1] == 'koten' or has(plan.lineup[1], 'paku'), 'keep runs')
check(line:find('Kept who is out:', 1, true) ~= nil and has(plan.lineup[1], 'paku') and has(plan.lineup[1], 'ulli') and plan.lineup[2][1] == 'lone',
    'keep with room: the plan\'s own stay as at home, pt2 untouched: ' .. line)
xi.recruits.call(me, tostring(oriel.id))
xi.recruits.call(me, tostring(koten.id))
for _, e in ipairs({ koten, oriel, mira }) do
    BotJoinParty(e.id, me.id)
end

plan = { lineup = { { 'paku', 'ulli', 'tevi' }, {}, {} } }
line = A.lineup.keep(me, plan)
check(#plan.lineup[1] == 5 and has(plan.lineup[1], 'mira') and has(plan.lineup[1], 'koten') and line:find('Not kept in party 1: Tevi (no room).', 1, true) ~= nil,
    'keep without room: who is out wins, the answer names who was not kept: ' .. line)

-----------------------------------
-- adding to pt1 calls; taking out sends home
-----------------------------------
for _, e in ipairs({ koten, oriel, mira }) do
    leaveParty(e)
end

recruits[koten.id].out, recruits[oriel.id].out = 0, 0
lineup()[1] = {}
ticks(1)
F.command(me, { 'add', 'Pakuka', 'pt1' })
said = told(me)
check(said:find('Pakuka is called to your party.', 1, true) ~= nil and has(called, pakuka.id), 'add pt1 calls a squadmate at home: ' .. said)
check(said:find('squadpanel:al|stand-in', 1, true) ~= nil and said:find('squadpanel:alok|lineup|1', 1, true) ~= nil,
    'and answers the menu with al and alok')
check(has(lineup()[1], 'pakuka') and F.rowState(me, 'pakuka', pakuka.id) == 'coming', 'it is in pt1 while it comes')
ticks(600)
check(has(lineup()[1], 'pakuka'), 'a called squadmate on its way keeps its place, however long')
BotJoinParty(pakuka.id, me.id) -- (its own join tick, squad_recruits.lua)
ticks(1)
check(has(lineup()[1], 'pakuka'), 'and is pt1 when it arrives')

-- (2026-12-16, review) a bot player is brought only through the Friends tab's Invite (bots_friends.lua F.invite, as far as these
-- tests ask it: it logs a resting one in beside you, refuses one in a battlefield with why, and it joins)
local function friendsInvite(player, name)
    local who = F.find(player, name)
    local ok, why = F.summon(player, { id = who.id, kind = 'bot', show = who.show })
    if not ok then
        player:printToPlayer(string.format('[Bots] %s', why))
        return false, why
    end

    states[who.id] = states[who.id] or {}
    states[who.id].mode = 'follow'
    player:timer(1500, function(p)
        BotJoinParty(who.id, p:getID())
    end)
    return true
end

xi.bots.invite = nil
F.command(me, { 'add', 'Lone', 'pt1' })
check(told(me):find('Lone cannot be invited on this server', 1, true) ~= nil and not has(lineup()[1], 'lone'),
    'without the Friends tab\'s Invite: refused plainly, not in pt1')
-- (2026-12-20, the #170 soak: "!squad alliance add Yayara pt1" printed three lines) the real Friends tab's Invite
-- (bots_friends.lua F.invite through bots.lua's xi.bots.invite) with a join that does what bots.lua joinAskedParty does
-- (it joins; a call from another area in the field tells how long, call_timer.lua T.tellOnWay; then its caller's after).
-- Every chat line the player reads is counted: one per add
local friendsMod = dofile(root .. '/modules/custom/lua/bots_friends.lua')
local function botsTell(player, text)
    player:printToPlayer(string.format('[Bots] %s', text))
end

local function joinLikeBots(b, from, after)
    local id = b:getID()
    local function joined()
        local player = GetPlayerByName(from)
        if player == nil or not BotJoinParty(id, player:getID()) then
            return
        end

        local how = xi.callTimer.arrive(player, id, b:getZoneID())
        local toldWay = false
        if how ~= nil then
            toldWay = xi.callTimer.tellOnWay(player, id, b:getName(), { prefix = '[Bots] ', verb = 'joins your party and is on the way',
                again = after ~= nil }) == true
        end

        if after ~= nil then
            after(toldWay)
        end
    end

    if b.party ~= nil then -- (in a party of its own: it leaves, the join a moment later)
        BotLeaveParty(id)
        b:timer(1800, joined)
        return true
    end

    joined()
    return true
end

friendsMod.setup({ state = states, join = joinLikeBots })
local botsSrc = io.open(root .. '/modules/custom/lua/bots.lua', 'rb'):read('*a'):gsub('\r\n', '\n')
local inviteAt = assert(botsSrc:find('    xi.bots.invite = function(player, name)\n', 1, true), 'bots.lua: xi.bots.invite')
local inviteEnd = select(2, assert(botsSrc:find('\n    end\n', inviteAt, true)))
local realInvite = assert(loadstring(string.format('local friends, tell, wakeBeside, plansOn = ...\n%s\nreturn xi.bots.invite',
    botsSrc:sub(inviteAt, inviteEnd))))(friendsMod, botsTell, function(player, id)
        return F.summon(player, { id = id, kind = 'bot', show = roster[id].name })
    end, function() return true end)

-- the chat lines since the last look (the menu's squadpanel lines left out)
local function chatLines(e)
    local out = {}
    for _, line in ipairs(e.told) do
        if line:sub(1, 11) ~= 'squadpanel:' then
            out[#out + 1] = line
        end
    end

    e.told = {}
    return out, table.concat(out, ' | ')
end

-- (a character's variables while it is offline: the map server's GetCharVar / SetCharVar)
GetCharVar = function(id, key)
    return chars[id] ~= nil and chars[id]:getCharVar(key) or 0
end

SetCharVar = function(id, key, value)
    if chars[id] ~= nil then
        chars[id]:setCharVar(key, value)
    end
end

xi.bots.invite = realInvite
xi.callTimer.forgetTold()
F.command(me, { 'add', 'Yotri', 'pt1' })
local list, said1 = chatLines(me)
check(#list == 1 and list[1] == '[Bots] Yotri was resting: it logs in and joins your party.' and roster[yotri.id].online == true,
    'add pt1: a resting bot player in your area logs in and comes, one line: ' .. said1)
ticks(3)
list = chatLines(me)
check(yotri.party == me.party and #list == 0, 'and joins your party, nothing more said')
check(states[yotri.id].mode == 'follow', 'its own plans end')

-- every way an add brings a bot player: exactly one line
local function addOne(name, setup)
    local b = setup.again or bot(name, setup.online ~= false)
    b.zone, roster[b.id].zone = setup.zone or me.zone, setup.zone or me.zone
    if setup.party then
        local other = bot(name .. 'pal', true)
        BotJoinParty(b.id, other.id)
    end

    if not setup.again then
        xi.callTimer.forgetTold()
    end

    me.told = {}
    F.command(me, { 'add', name, 'pt1' })
    ticks(3)
    local lines, text = chatLines(me)
    F.command(me, { 'kick', name })
    ticks(1)
    told(me)
    return lines, text, b
end

local lines1, text1 = addOne('Wayfar', { zone = me.zone + 5 })
check(#lines1 == 1 and lines1[1] == '[Alliance] Wayfar joins your party and is on the way: about 5 min.',
    '(#170 soak) add pt1, a bot player in another area in the field: one line, how long: ' .. text1)
local lines2, text2 = addOne('Nearby', {})
check(#lines2 == 1 and lines2[1] == '[Bots] Nearby is on its way to you.', 'add pt1, a bot player in your area: one line: ' .. text2)
local lines3, text3 = addOne('Partied', { zone = me.zone + 6, party = true })
check(#lines3 == 1 and lines3[1] == '[Bots] Partied joins your party and is on the way: about 5 min.',
    'add pt1, a bot player in another party in another area: one line once it joined: ' .. text3)
local lines4, text4 = addOne('Partynear', { party = true })
check(#lines4 == 1 and lines4[1] == '[Bots] Partynear leaves its party and comes to you.', 'add pt1, one in another party in your area: one line: ' .. text4)
local lines5, text5 = addOne('Sleeper', { zone = me.zone + 7, online = false })
check(#lines5 == 1 and lines5[1] == '[Alliance] Sleeper is on the way: about 5 min.',
    'add pt1, a resting bot player in another area: one line, how long (no "was resting", no "called"): ' .. text5)
-- (review) taken out and added again a moment later, its trip running on: told again how long, not left without a word
local _, _, wayfar = addOne('Wayfar2', { zone = me.zone + 8 })
clock = clock + 5
local lines6, text6 = addOne('Wayfar2', { again = wayfar, zone = me.zone + 8 })
check(#lines6 == 1 and lines6[1]:find('[Alliance] Wayfar2 joins your party and is on the way: about', 1, true) == 1,
    '(review) kicked and added again within seconds: one line, how long, again: ' .. text6)
xi.bots.invite = friendsInvite
xi.callTimer.forgetTold()
GetCharVar, SetCharVar = nil, nil

local invited = nil
xi.bots.invite = function(player, name)
    invited = name
    return true
end

F.command(me, { 'add', 'Dax', 'pt1' })
told(me)
check(invited == 'Dax', 'with the Friends tab\'s Invite on the server, add pt1 invites a bot player through it')
xi.bots.invite = friendsInvite
F.command(me, { 'kick', 'Dax' })
told(me)

lone.battlefield = { id = 1 }
F.command(me, { 'add', 'Lone', 'pt1' })
said = told(me)
check(said:find('Lone is inside a battlefield and cannot leave it now.', 1, true) ~= nil and not has(lineup()[1], 'lone'),
    'a bot inside a battlefield is refused and not in pt1: ' .. said)
check(said:find('squadpanel:alno|lineup|Lone|-|Lone is inside a battlefield', 1, true) ~= nil, 'and the menu gets alno')
lone.battlefield = nil

BotJoinParty(mira.id, me.id)
xi.recruits.call(me, tostring(oriel.id))
BotJoinParty(oriel.id, me.id)
ticks(1)
told(me)
F.command(me, { 'kick', 'Mira' })
said = told(me)
check(said:find('Mira leaves your party and goes back to its own plans.', 1, true) ~= nil and mira.party == nil and not has(lineup()[1], 'mira'),
    'take out a bot player: it leaves the party: ' .. said)
F.command(me, { 'kick', 'Oriel' })
said = told(me)
check(said:find('Oriel goes home.', 1, true) ~= nil and recruits[oriel.id].out == 0 and not has(lineup()[1], 'oriel'),
    'take out a squadmate: it goes home: ' .. said)

-----------------------------------
-- parties 3 / 1, clear pt<n>, home
-----------------------------------
F.command(me, { 'parties', '3' })
said = told(me)
check(A.plan(me).parties == 3 and said:find('Parties 2 and 3 are in your plan', 1, true) ~= nil, 'parties 3: the plan holds pt2 and pt3')
F.command(me, { 'add', 'Mira', 'pt2' })
F.command(me, { 'add', 'Lone', 'pt3' })
told(me)
check(has(lineup()[2], 'mira') and has(lineup()[3], 'lone') and mira.party == nil, 'pt2 and pt3 are a line-up: nobody is called')
F.command(me, { 'clear', 'pt3' })
said = told(me)
check(#lineup()[3] == 0 and has(lineup()[2], 'mira'), 'clear pt3 empties that party only: ' .. said)
F.command(me, { 'clear', 'pt1' })
check(told(me):find('Your own party is who is out', 1, true) ~= nil, 'clear pt1 is refused: pt1 is who is out')
F.command(me, { 'parties', '1' })
said = told(me)
check(A.plan(me).parties == nil and #lineup()[2] == 0, 'parties 1: pt2 and pt3 go together: ' .. said)

F.runs[me.id] = { id = me.id, state = 'formed', want = {}, names = {}, issues = {}, said = {}, leaderWait = {}, seq = 0 }
F.command(me, { 'parties', '3' })
said = told(me)
check(said:find('The alliance is formed: break it up first', 1, true) ~= nil and A.plan(me).parties == nil, 'parties is refused while formed: ' .. said)
check(F.mirror(me, clock) == false, 'and pt1 is not mirrored while formed')
F.runs[me.id] = nil

-- home: everyone, whatever kind
BotJoinParty(mira.id, me.id)
xi.recruits.call(me, tostring(oriel.id))
BotJoinParty(oriel.id, me.id)
ticks(1)
F.command(me, { 'home', 'pt2' })
check(told(me):find('Nobody of pt2 is out.', 1, true) ~= nil, 'home pt2 with nobody of pt2 out')
F.command(me, { 'home' })
said = told(me)
check(mira.party == nil and recruits[oriel.id].out == 0 and recruits[pakuka.id].out == 0 and yotri.party == nil,
    'home sends everyone home, squadmates and bot players: ' .. said)
check(#lineup()[1] == 0, 'and pt1 is empty at once')

-----------------------------------
-- load "with its members" (xi.alliance.lineup.bring)
-----------------------------------
BotJoinParty(mira.id, me.id)
ticks(1)
lineup()[1] = { 'oriel', 'yotri' }
lineup()[2] = { 'lone' }
A.lineup.bring(me, A.plan(me))
said = told(me)
check(recruits[oriel.id].out == 1 and roster[yotri.id].online == true and mira.party == nil, 'bring calls the plan\'s pt1 and sends home who is not in it: ' .. said)
check(lone.party == nil, 'pt2 stays a line-up until form')
check(said:find('With its members: Oriel, Yotri called, Mira sent home.', 1, true) ~= nil, 'one line says it')

-- a bot playing with another player is refused, the others come
local other = character(2, 'Other', false)
BotJoinParty(dax.id, other.id)
A.last[dax.id] = { id = other.id, at = clock }
local okD, why = F.summon(me, { id = dax.id, kind = 'bot', show = 'Dax' })
check(okD == false and tostring(why):find('playing with', 1, true) ~= nil, 'summon refuses a bot playing with another player: ' .. tostring(why))

-- load "with its members" where one cannot come: it stays in the plan with the reason, nothing takes it out later
local callRefused = xi.recruits.call
xi.recruits.call = function(player, word)
    return false -- (a Mog House: it says itself why, and stays at home)
end

xi.recruits.dismiss(me, tostring(pakuka.id), true, 'player')
lineup()[1] = { 'oriel', 'pakuka' }
A.lineup.bring(me, A.plan(me))
said = told(me)
check(said:find('Could not come, still in the plan: Pakuka (Pakuka cannot come now)', 1, true) ~= nil, 'load with members, one refused: named: ' .. said)
ticks(600)
check(has(lineup()[1], 'pakuka') and F.rowState(me, 'pakuka', pakuka.id):find('^cannot:') ~= nil, 'and it stays in pt1, its row says it could not come')
xi.recruits.call = callRefused
check(F.rowState(me, 'nobody', nil) == 'home', 'a member of the plan nobody called: home')

-- (finding 5) battlefields: the same one, another one, and the player inside one
local arena = { getID = function() return 7 end, getArea = function() return 1 end }
local otherArena = { getID = function() return 8 end, getArea = function() return 1 end }
dax.battlefield = otherArena
me.battlefield = arena
local okB, whyB = F.summon(me, { id = dax.id, kind = 'bot', show = 'Dax' })
check(okB == false and whyB:find('Dax is inside a battlefield', 1, true) ~= nil, 'a bot in another battlefield is not pulled out: ' .. tostring(whyB))
mira.battlefield = arena
okB = F.summon(me, { id = mira.id, kind = 'bot', show = 'Mira' })
check(okB == true, 'a bot in the player\'s own battlefield may come')
mira.battlefield, dax.battlefield = nil, nil
okB, whyB = F.summon(me, { id = yotri.id, kind = 'bot', show = 'Yotri' })
check(okB == false and whyB:find('can come in only through its entrance', 1, true) ~= nil, 'nobody is logged in or moved into the player\'s battlefield: ' .. tostring(whyB))
me.battlefield = nil

-- (finding 7) an Invite refused: one chat line with the real reason, and the menu gets that reason
xi.bots.invite = function(player, name)
    player:printToPlayer(string.format('%s is playing with Someone.', name))
    return false, string.format('%s is playing with Someone.', name)
end

leaveParty(yotri)
F.command(me, { 'add', 'Yotri', 'pt1' })
said = told(me)
local _, chatLines = said:gsub('playing with Someone%.', '')
check(chatLines == 2 and said:find('squadpanel:alno|lineup|Yotri|-|Yotri is playing with Someone.', 1, true) ~= nil and said:find('not done', 1, true) == nil,
    'a refused Invite: said once in chat, the menu gets the same reason: ' .. said)
xi.bots.invite = nil

-----------------------------------
-- a player without plans (Classic): the release's words
-----------------------------------
local classic = character(3, 'Classic', false)
local tevik = bot('Tevik', true)
A.ensure(classic)
BotJoinParty(tevik.id, classic.id)
ticks(1)
check(#A.plan(classic).lineup[1] == 0, 'without plans pt1 does not mirror the party')
F.command(classic, { 'add', 'Mira', 'pt1' })
said = told(classic)
check(said:find('Mira is lined up for your party', 1, true) ~= nil or said:find('lined up for', 1, true) ~= nil, 'without plans add pt1 lines up as before: ' .. said)
check(said:find('squadpanel:', 1, true) == nil, 'and sends no menu lines')
F.command(classic, { 'parties', '3' })
check(told(classic):find('Plans need New squadmates.', 1, true) ~= nil, 'parties: the Classic line')
F.command(classic, { 'home' })
check(told(classic):find('Plans need New squadmates.', 1, true) ~= nil and tevik.party == classic.party, 'home: the Classic line, nobody sent')

io.write(string.format('test_alliance_lineup_mirror: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
