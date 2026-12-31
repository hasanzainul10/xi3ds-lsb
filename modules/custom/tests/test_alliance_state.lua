-----------------------------------
-- Stand-in tests for modules/custom/lua/alliance.lua (xi.alliance): the shared state of an alliance. The real file is
-- loaded with stand-in characters and parties; the party roles come from the real squad_jobs.lua. No game needed.
--   luajit test_alliance_state.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_state.lua <server root>')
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
-- the game, as far as alliance.lua asks it
-----------------------------------
local PC = 1
local MOB = 4
local clock = 1000
local world = {}   -- [char id] = character that is online
local mobs = {}    -- [mob id] = monster
local bots = {}    -- [char id] = true
local said = {}
local owners = {}  -- [bot id] = owner char id (recruits)
local items = { potion = 4112 }

xi =
{
    objType = { PC = PC, MOB = MOB, TRUST = 4 },
    msg = { channel = { SYSTEM_3 = 121 } },
    magic = { spell = { BURN = 235, METEOR = 218, THUNDER = 164, AYAME = 900, RAISE = 12, RAISE_II = 13, REPOSE = 98, STUN = 252, SLEEP = 253,
        SLEEP_II = 259, SLEEPGA = 273, HORDE_LULLABY = 376, FOE_LULLABY = 463 } },
    jobAbility = { PROVOKE = 35, BERSERK = 31, WEAPON_BASH = 77 },
    item = { ETHER = 4128 },
    effect = { WEAKNESS = 1 },
    bots = {},
    recruits = { ownerOf = function(id)
        return owners[id]
    end },
}

function GetSystemTime()
    return clock
end

-- the level each job casts a spell at ([job] = level), as GetSpell(id):getLevel(job) answers
local spellLevels =
{
    [12] = { [3] = 25, [5] = 38, [7] = 50 }, [13] = { [3] = 56 }, [98] = { [3] = 48 }, [252] = { [4] = 45, [8] = 37 },
    [253] = { [4] = 20, [5] = 25 }, [259] = { [4] = 41, [5] = 46 }, [273] = { [4] = 31 }, [376] = { [10] = 27 }, [463] = { [10] = 16 },
}
local spellAsks = 0

function GetSpell(id)
    return { getLevel = function(_, job)
        return spellLevels[id] and spellLevels[id][job] or 0
    end }
end

function BotIsBot(id)
    return bots[id] == true
end

function GetPlayerByID(id)
    return world[id]
end

function GetEntityByID(id)
    return mobs[id]
end

function GetItemIDByName(name)
    return items[name] or 0
end

function BotChat(id, kind, text)
    said[#said + 1] = { id = id, kind = kind, text = text }
end

local parties = {} -- every party: { leader = char, members = { char, ... }, alliance = { party, ... } | nil }

local function character(id, name, job, isBot)
    local e = { id = id, name = name, job = job, vars = {}, charVars = {}, zone = 100, alive = true, told = {}, level = 75, sub = 0, subLevel = 0, spells = {} }
    bots[id] = isBot or nil
    world[id] = e
    function e:getMainLvl()
        return self.level
    end

    function e:getSubJob()
        return self.sub
    end

    function e:getSubLvl()
        return self.subLevel
    end

    function e:hasSpell(spellId)
        spellAsks = spellAsks + 1
        return self.spells[spellId] == true
    end

    function e:getID()
        return self.id
    end

    function e:getName()
        return self.name
    end

    function e:getObjType()
        return self.trust and xi.objType.TRUST or PC
    end

    function e:getMaster()
        return self.master
    end

    function e:getMainJob()
        return self.job
    end

    function e:getZoneID()
        return self.zone
    end

    function e:getInstance()
        return nil
    end

    function e:isAlive()
        return self.alive
    end

    function e:hasStatusEffect(effect)
        return self.effects ~= nil and self.effects[effect] == true
    end

    function e:getLocalVar(key)
        return self.vars[key] or 0
    end

    function e:setLocalVar(key, value)
        self.vars[key] = value
    end

    function e:getCharVar(key)
        return self.charVars[key] or 0
    end

    function e:setCharVar(key, value)
        self.charVars[key] = value
    end

    function e:printToPlayer(text)
        self.told[#self.told + 1] = text
    end

    function e:getParty()
        return self.party and self.party.members or { self }
    end

    function e:getPartyLeader()
        return self.party and self.party.leader or nil
    end

    function e:getPartyWithTrusts()
        return self.party and self.party.members or { self }
    end

    function e:getAlliance()
        if self.party == nil then
            return { self }
        end

        local out = {}
        for _, party in ipairs(self.party.alliance or { self.party }) do
            for _, member in ipairs(party.members) do
                out[#out + 1] = member
            end
        end

        return out
    end

    return e
end

local function party(leader, ...)
    local p = { leader = leader, members = { leader, ... } }
    for _, member in ipairs(p.members) do
        member.party = p
    end

    parties[#parties + 1] = p
    return p
end

local function ally(...)
    local list = { ... }
    for _, p in ipairs(list) do
        p.alliance = list
    end
end

local function monster(id, name)
    local m = { id = id, name = name, zone = 100, alive = true, spawned = true }
    mobs[id] = m
    function m:getID()
        return self.id
    end

    function m:getName()
        return self.name
    end

    function m:getZoneID()
        return self.zone
    end

    function m:isAlive()
        return self.alive
    end

    function m:isSpawned()
        return self.spawned
    end

    return m
end

local function names(list)
    local out = {}
    for i, member in ipairs(list) do
        out[i] = member:getName()
    end

    return table.concat(out, ' ')
end

xi.squad = rawget(xi, 'squad') or {}
xi.squad.alliancesOn = function() return true end -- (2026-12-14: alliances switched on, squad.lua's switch)
PLANS = false
xi.squad.plansOn = function() return PLANS end -- (2026-12-16: the sleep safety is written only with plans)
dofile(root .. '/modules/custom/lua/alliance.lua')
local A = xi.alliance
check(type(A) == 'table' and type(A.controllerOf) == 'function', 'alliance.lua loads')

local WAR, WHM, BLM, RDM, PLD, NIN = 1, 3, 4, 5, 7, 13

-----------------------------------
-- a single party, nothing used: nothing is kept and nothing is written (principle 9)
-----------------------------------
local me = character(1, 'Sprinkles', WAR, false)
local oriel = character(21000001, 'Oriel', NIN, true)
local koten = character(21000002, 'Koten', PLD, true)
local mira = character(21000003, 'Mira', WHM, true)
local paku = character(21000004, 'Pakukaku', BLM, true)
local wabu = character(21000005, 'Wabubabu', BLM, true)
local lina = character(21000006, 'Lina', RDM, true)
local p1 = party(me, oriel, koten, mira)

check(A.controllerOf(oriel) == me, 'a bot in your party follows you')
check(A.controllerOf(me) == nil, 'a player alone in its party has no controller')
check(A.controllerOf(nil) == nil and A.partyOf(nil) == 1 and #A.all(nil) == 0, 'nil is tolerated')
check(names(A.all(me)) == 'Oriel Koten Mira', 'A.all: the bots of the party, by id when no line-up lists them')
check(A.record(me) == nil and not A.formed(me) and A.partyOf(oriel) == 1, 'no record, no alliance, party 1')
check(names(A.role(me, 'healers')) == 'Mira' and names(A.role(me, 'tanks')) == 'Koten', 'healers and tanks by main job with nothing set')
check(#A.role(me, 'stunners') == 0 and A.mainTank(me) == koten, 'no stunners; the Paladin is the main tank')
check(next(A.callsOf(oriel)) == nil and next(A.tacticsOf(oriel)) == nil and A.careful == nil, 'no calls or tactics (careful is gone)')
A.tick(clock)
check(next(A.records) == nil and next(oriel.vars) == nil, 'the tick keeps and writes nothing for a player who uses none of it')

-----------------------------------
-- controller: owner, registration, widened leader rule
-----------------------------------
local visitor = character(2, 'Visitor', WAR, false)
local p2 = party(paku, wabu)
local p3 = party(visitor, lina)
ally(p1, p2, p3)
A.cache = {}
check(A.controllerOf(paku) == me, 'an AI-led party follows the player who leads a party of the alliance, the first listed')
check(A.controllerOf(lina) == visitor, 'a bot in a second player\'s party follows that player')
A.register(visitor, paku, 2)
check(A.controllerOf(paku) == visitor and A.controls(visitor, paku) and not A.controls(me, paku), 'a registered bot follows who registered it')
check(A.register(me, paku, 2) == false and A.controllerOf(paku) == visitor and A.record(visitor).members[paku.id] ~= nil, 'another player cannot register it while it is that player\'s')
A.unregister(paku)
check(A.register(me, paku, 2) == true and A.controllerOf(paku) == me and A.record(visitor).members[paku.id] == nil, 'once it is let go, the next player registers it')
owners[wabu.id] = visitor.id
A.cache = {}
check(A.controllerOf(wabu) == visitor, 'a squadmate follows its owner')
owners[wabu.id] = nil
A.cache = {}
A.register(me, wabu, 2)
A.setFormed(me)
check(A.formed(me) and A.partyOf(paku) == 2 and A.partyOf(oriel) == 1, 'formed: party numbers')
check(paku.vars.ALLY_PARTY == 2 and oriel.vars.ALLY_PARTY == 1, 'ALLY_PARTY is written when the alliance forms')
check(names(A.all(me)) == 'Oriel Koten Mira Pakukaku Wabubabu', 'A.all: party 1 first, then party 2 in the order registered')
A.plan(me).lineup[2] = { 'wabubabu', 'pakukaku' }
check(names(A.all(me)) == 'Oriel Koten Mira Wabubabu Pakukaku', 'A.all: line-up order inside a party')
check(names(A.all(visitor)) == 'Lina', 'the visitor has its own members only')

-- who
check(names(A.members(me, { { party = 2 } })) == 'Wabubabu Pakukaku', 'who: a party')
check(names(A.members(me, { party = 2, job = BLM, name = 'pakukaku' })) == 'Pakukaku', 'who: one selector, fields combine')
check(names(A.members(me, { { job = BLM }, { name = 'ORIEL' }, { job = BLM } })) == 'Oriel Wabubabu Pakukaku', 'who: several, no duplicates, A.all order')
check(names(A.members(me, { { role = 'healers' } })) == 'Mira' and names(A.members(me, { { all = true } })) == names(A.all(me)), 'who: a role, all')
check(#A.members(me, { {} }) == 0 and #A.members(me, { { name = 'lina' } }) == 0, 'who: an empty selector and another player\'s member reach nobody')

-- party words and names
check(A.partyWord(me, 'pt2') == 2 and A.partyWord(me, 'Party3') == 3 and A.partyWord(me, 'north') == nil, 'pt2, party3')
check(A.setPartyName(me, 2, 'North') == true and A.partyWord(me, 'north') == 2 and A.partyName(me, 2) == 'north', 'a party name')
local okName, whyName = A.setPartyName(me, 3, 'north')
check(okName == false and whyName == 'north is pt2', 'a name another party has is refused')
okName, whyName = A.setPartyName(me, 3, 'tanks')
check(okName == false and whyName == 'tanks is a role' and A.partyName(me, 3) == 'pt3', 'a role is no party name')
check(A.setPartyName(me, 2, nil) == true and A.partyName(me, 2) == 'pt2', 'a party name is taken away')

-----------------------------------
-- roles
-----------------------------------
local fired = {}
for _, event in ipairs({ 'formed', 'ended', 'roles', 'calls', 'tactics', 'kill', 'plan', 'watchlist', 'reset', 'member' }) do
    local function note(controller, members, detail)
        fired[#fired + 1] = { event = event, controller = controller, members = members, detail = detail }
    end

    A.listen(event, note, 'test')
    A.listen(event, note, 'test')
end

local function count(event)
    local n = 0
    for _, f in ipairs(fired) do
        n = n + (f.event == event and 1 or 0)
    end

    return n
end

check(A.setRole(me, 'tanks', { 'Oriel', 'Koten' }) == true and count('roles') == 1 and count('plan') == 1, 'role tanks: one roles and one plan event (a key replaces a listener)')
check(names(A.role(me, 'tanks')) == 'Oriel Koten' and A.mainTank(me) == oriel, 'tanks in the order given; the first is the main tank')
check(oriel.vars.SQUAD_ROLE == 1 and me.charVars['SQUAD_PROLE_' .. oriel.id] == 1, 'a Ninja named a tank gets the Gambits party role Tank, kept as the editor keeps it')
check(oriel.vars.ALLY_TANK == 1 and koten.vars.ALLY_TANK == 2 and mira.vars.ALLY_TANK == 0, 'ALLY_TANK: main tank 1, off tank 2')
local has, at = A.hasRole(koten, 'tanks')
check(has == true and at == 2 and A.hasRole(mira, 'tanks') == false, 'hasRole: the place in the turn order')
has, at = A.hasRole(mira, 'healers')
check(has == true and at == nil, 'hasRole: a derived role has no place')
check(A.record(me).dirty == true, 'a role marks the plan changed')

A.setRole(me, 'stunners', { 'Pakukaku', 'Wabubabu', 'Nobody' })
check(paku.vars.ALLY_TURN_STUN == 1 and wabu.vars.ALLY_TURN_STUN == 2 and oriel.vars.ALLY_TURN_STUN == 0, 'ALLY_TURN_STUN in turn order')
check(table.concat(A.roleNames(me, 'stunners'), ' ') == 'pakukaku wabubabu nobody' and names(A.role(me, 'stunners')) == 'Pakukaku Wabubabu', 'roleNames as stored, role only who is out')
check(paku.vars.SQUAD_ROLE == nil, 'a raid role leaves the party role alone')
A.setRole(me, '2hr', { wabu, oriel })
check(wabu.vars.ALLY_TURN_2HR == 1 and oriel.vars.ALLY_TURN_2HR == 2, 'a member holds any number of raid roles; a member is accepted for a name')
check(A.setRole(me, 'cooks', { 'Oriel' }) == false, 'a word that is no role')

-- one party role per member
A.setRole(me, 'melee', { 'Oriel' })
check(table.concat(A.roleNames(me, 'tanks'), ' ') == 'koten' and oriel.vars.SQUAD_ROLE == 2 and koten.vars.ALLY_TANK == 1, 'named melee: out of the tanks, party role Melee')
A.setRole(me, 'tanks', { 'Oriel', 'Koten' })
check(next(A.roleNames(me, 'melee')) == nil and oriel.vars.SQUAD_ROLE == 1, 'named a tank again: out of melee')

-- healers: explicit, on top of the other role
A.setRole(me, 'healers', { 'Lina', 'Pakukaku', 'Oriel' })
check(names(A.role(me, 'healers')) == 'Pakukaku Oriel', 'explicit healers replace the derived ones')
check(paku.vars.SQUAD_ROLE == 16 + 4 + 16 and oriel.vars.SQUAD_ROLE == 16 + 1 + 16, 'a healer keeps its other role: mage + healer, tank + healer')
A.clearRole(me, 'healers')
check(names(A.role(me, 'healers')) == 'Mira' and paku.vars.SQUAD_ROLE == 0 and oriel.vars.SQUAD_ROLE == 1, 'healers off: derived again, party roles back')
check(me.charVars['SQUAD_PROLE_' .. paku.id] == 0, 'the kept party role is back to by job')

-- swap
fired = {}
A.record(me).dirty = false
check(A.swap(me) == koten and names(A.role(me, 'tanks')) == 'Koten Oriel', 'swap: the next tank is first, the old first last')
check(koten.vars.ALLY_TANK == 1 and oriel.vars.ALLY_TANK == 2 and count('roles') == 1, 'swap rewrites ALLY_TANK and fires roles')
check(A.record(me).dirty == false, 'turning the tank order does not mark the plan changed')
check(A.swap(me, 'Mira') == mira and names(A.role(me, 'tanks')) == 'Mira Oriel Koten', 'swap <name>: the named member is first, the old first last')
check(mira.vars.SQUAD_ROLE == 1 and A.record(me).dirty == true, 'a member newly made a tank: party role Tank, plan changed')
A.setRole(me, 'tanks', { 'Oriel', 'Koten', 'Mira' })
koten.alive = false
check(A.swap(me) == mira and names(A.role(me, 'tanks')) == 'Mira Oriel Koten', 'swap skips a fallen tank; (2026-12-16, item 8) the turn order goes on as a ring from Mira')
oriel.alive = false
mira.alive = false
local swapped, whySwap = A.swap(me)
check(swapped == nil and whySwap == 'no other tank', 'swap with nobody to take over says so')
swapped, whySwap = A.swap(me, 'Zed')
check(swapped == nil and whySwap == 'Zed is not here', 'swap to someone who is not here says so, the name as a character\'s starts')
swapped, whySwap = A.swap(me, 'zed')
check(swapped == nil and whySwap == 'Zed is not here', '(fix 10) a name typed in lower case is shown as the game writes names')
oriel.alive, koten.alive, mira.alive = true, true, true
-- (2026-12-17, review) one the list names whose role went back to by job, and whose job is none, is no tank for an order either
do
    local before = oriel.vars.SQUAD_ROLE
    oriel.vars.SQUAD_ROLE = 0
    check(not names(A.role(me, 'tanks')):find('Oriel', 1, true), 'a Ninja in the list with the role by job: no tank, as for a rule\'s target')
    oriel.vars.SQUAD_ROLE = before
    check(names(A.role(me, 'tanks')):find('Oriel', 1, true) ~= nil, 'with its tick: a tank')
end

A.clearRole(me, 'tanks')
check(names(A.role(me, 'tanks')) == 'Koten' and mira.vars.SQUAD_ROLE == 0 and koten.vars.ALLY_TANK == 1, 'tanks off: by job again, the Paladin is ALLY_TANK 1')
-- (fix 8, regression 2 finding 8) the order a "tank swap" turned with no list named: bare "reset" keeps it, "reset all" ends it
A.record(me).tankLead = koten.id
A.reset(me, nil, 'calls')
check(A.record(me).tankLead == koten.id, '(fix 8) "reset" keeps the tank swap order')
A.reset(me, nil, 'tactics')
check(A.record(me).tankLead == koten.id, '(fix 8) "reset tactics" keeps it too')
A.reset(me, nil, nil)
check(A.record(me).tankLead == nil and koten.vars.ALLY_TANK == 1, '(fix 8) "reset all" puts the tank order back to the one read from jobs')
A.setRole(me, 'tanks', { 'Oriel', 'Koten' })

-----------------------------------
-- standing calls
-----------------------------------
fired = {}
local pt2 = A.members(me, { { party = 2 } })
A.setCall(me, pt2, 'hold', { melee = true })
check(paku.vars.ALLY_GATES == 1 and wabu.vars.ALLY_GATES == 1 and oriel.vars.ALLY_GATES == 0, 'hold melee: gate 1 on pt2 only')
A.setCall(me, pt2, 'hold', { melee = true, magic = true })
A.setCall(me, { paku }, 'hold2hr', true)
A.setCall(me, { paku }, 'kite', { mob = 17000009, route = 'loop' })
check(paku.vars.ALLY_GATES == 7, '(2026-12-15) a kite call whose kiter has not taken the monster yet: no Kiting gate')
A.setCall(me, { paku }, 'kite', { mob = 17000009, route = 'loop', taken = true })
check(paku.vars.ALLY_GATES == 15 and wabu.vars.ALLY_GATES == 3, 'gates: melee 1, magic 2, two-hour 4, kiting 8 (once it has the monster)')
A.setCall(me, { mira }, 'support', 2)
A.setCall(me, { paku }, 'mb', 6)
A.setCall(me, { wabu }, 'keepasleep', 17000002)
check(mira.vars.ALLY_SUPPORT == 2 and paku.vars.ALLY_MB == 6 and paku.vars.ALLY_SLEEP == 0 and wabu.vars.ALLY_SLEEP == 17000002,
    'support, mb, keepasleep <t> (2026-12-16: no sleep duty; plans off, so no sleep safety either)')
check(A.call(paku, 'kite').route == 'loop' and A.call(oriel, 'hold') == nil and A.callsOf(mira).support == 2, 'A.call, A.calls')
check(count('calls') == 8 and fired[1].detail.key == 'hold' and #fired[1].members == 2, 'one calls event per call, with the members and the key: ' .. count('calls'))
A.setCall(me, { paku }, 'to', 'wall')
A.setCall(me, { paku, wabu }, 'spread', 8)
fired = {}
A.follow(me, { paku, wabu, mira })
check(A.call(paku, 'to') == nil and A.call(wabu, 'spread') == 8 and A.call(paku, 'kite') ~= nil and A.call(mira, 'support') == 2, 'follow ends where they are, not how they stand')
check(count('calls') == 1, 'follow: one calls event per call that ended')
A.clearCall(me, { paku, wabu }, 'spread')
A.clearCall(me, { paku }, 'hold2hr')
check(paku.vars.ALLY_GATES == 11 and A.call(paku, 'hold2hr') == nil, 'a call is ended')

-----------------------------------
-- tactics: the last call wins
-----------------------------------
fired = {}
A.setTactic(me, pt2, 'Air', true)
check(A.tacticsOf(paku).air == true and A.tacticsOf(oriel).air == nil, 'a party call sets that party')
A.setTactic(me, A.all(me), 'air', false)
check(A.tacticsOf(paku).air == nil and next(A.record(me).tactics.member) == nil, 'then the alliance call turns it off everywhere')
A.setTactic(me, A.all(me), 'air', true)
A.setTactic(me, { paku }, 'air', false)
A.setTactic(me, { paku }, 'cleave', true)
check(A.tacticsOf(oriel).air == true and A.tacticsOf(paku).air == nil and A.tacticsOf(paku).cleave == true, 'an alliance call, then a member call for one')
local list = A.tacticsList(me)
check(table.concat(list[1], ' ') == 'air' and table.concat(list[2], ' ') == 'air cleave', 'tacticsList per party')
check(count('tactics') == 5 and fired[5].detail.name == 'cleave' and fired[5].detail.on == true, 'tactics events')
check(A.tacticUsed(me, 'air') == true, 'without a checker every tactic counts as used')
A.tacticChecker = function(member, name)
    return member == wabu and name == 'air'
end

check(A.tacticUsed(me, 'Air') == true and A.tacticUsed(me, 'cleave') == false, 'tacticUsed asks the checker for every member')

-----------------------------------
-- kill order
-----------------------------------
local fafnir = monster(17000001, 'Fafnir')
local statue = monster(17000002, 'Statue')
local add = monster(17000003, 'Add')
fired = {}
A.setKill(me, fafnir)
A.setKill(me, statue)
A.setKill(me, add, 'last')
check(table.concat(A.kill(me), ' ') == '17000002 17000001 17000003' and A.killTarget(me) == statue, 'kill: first by default, last')
A.setKill(me, add, 'next')
check(table.concat(A.kill(me), ' ') == '17000002 17000003 17000001', 'kill next: second')
A.setKill(me, statue, 3)
check(table.concat(A.kill(me), ' ') == '17000003 17000001 17000002' and count('kill') == 5, 'kill <number>; one kill event each')
check(oriel.vars.ALLY_KILL == add.id and paku.vars.ALLY_KILL == add.id, 'ALLY_KILL: the first of the order, on every member')
add.alive = false
check(A.killTarget(me) == fafnir, 'killTarget: the first that is alive')
clock = clock + 1
A.tick(clock)
check(table.concat(A.kill(me), ' ') == '17000001 17000002' and oriel.vars.ALLY_KILL == fafnir.id, 'the tick drops a dead monster and moves ALLY_KILL')

-----------------------------------
-- watchlists, status (and a careful table left in a plan from before 2026-12-14: nothing reads it)
-----------------------------------
A.plan(me).careful = { wabubabu = 80 }
A.plan(me).watchlists.stun = { 'absolute terror' }
A.touch(me)
clock = clock + 1
wabu.vars.ALLIANCE_SEEN = 0
fired = {}
A.tick(clock)
check(wabu.vars.ALLY_CAREFUL == nil and wabu.vars.ALLIANCE_SEEN == 1, 'no careful var is written when the member comes out')
check(count('member') == 1 and fired[1].detail == 'out' and fired[1].members[1] == wabu, 'a member that came out: one member event')
check(A.watchlist(me, 'Stun')[1] == 'absolute terror' and #A.watchlist(me, 'swap') == 0, 'watchlists')

A.describe.kite = function(value)
    return string.format('kiting on %s', value.route)
end

A.setPartyName(me, 2, 'north')
local status = A.status(me)
local text = table.concat(status, '\n')
check(status[1] == 'primary target: Fafnir, then Statue' and status[2] == 'pt1:', 'status: the kill order, then party by party')
check(text:find('  Oriel NIN: main tank, 2hr 2; tactic air', 1, true) ~= nil, 'status: roles and tactics of a member')
check(text:find('pt2 (north):', 1, true) ~= nil, 'status: a named party')
check(text:find('  Pakukaku BLM: stunner 1; hold magic melee, kiting on loop, mb 6; tactic cleave', 1, true) ~= nil, 'status: calls, described where a stream said how')
check(text:find('  Wabubabu BLM: stunner 2, 2hr 1; hold magic melee, keepasleep 17000002; tactic air', 1, true) ~= nil and text:find('careful', 1, true) == nil, 'status: no careful')
check(#A.status(me, { { name = 'koten' } }) == 3 and A.status(me, { { name = 'koten' } })[3] == '  Koten PLD: off tank 2; tactic air', 'status for one member')

-----------------------------------
-- names
-----------------------------------
check(A.nameProblem(me, 'north', 'party') == nil and A.nameProblem(me, 'wall2', 'mark') == nil, 'free names')
check(A.nameProblem(me, 'two words', 'mark') ~= nil and A.nameProblem(me, 'le-dge', 'mark') ~= nil and A.nameProblem(me, '22', 'mark') ~= nil, 'one word of letters and digits')
check(A.nameProblem(me, 'abcdefghijklmnopq', 'mark') ~= nil and A.nameProblem(me, '', 'mark') ~= nil, 'not too long, not empty')
check(A.nameProblem(me, 'Mages', 'party') == 'mages is a role' and A.nameProblem(me, 'whm', 'tactic') == 'whm is a job', 'roles and jobs')
check(A.nameProblem(me, 'behind', 'mark') == 'behind is a position' and A.nameProblem(me, 'camp', 'mark') == 'camp is a mark the squad keeps', 'position words and reserved marks')
check(A.nameProblem(me, 'hold', 'tactic') == 'hold is a call' and A.nameProblem(me, 'pt2', 'party') ~= nil and A.nameProblem(me, 'tank', 'mark') == 'tank is a role', 'calls and who-words')
check(A.nameProblem(me, 'Burn', 'tactic') == 'burn is a spell' and A.nameProblem(me, 'meteor', 'mark') == 'meteor is a spell', 'spells')
check(A.nameProblem(me, 'ayame', 'party') == nil, 'a Trust\'s name is not a spell')
check(A.nameProblem(me, 'provoke', 'mark') == 'provoke is an ability', 'abilities')
check(A.nameProblem(me, 'ether', 'mark') == 'ether is an item' and A.nameProblem(me, 'potion', 'mark') == 'potion is an item', 'items: the enum, then the game\'s own names')
check(A.nameProblem(me, 'koten', 'mark') == 'koten is a member' and A.nameProblem(me, 'sprinkles', 'route') == 'sprinkles is a member', 'members and the player')
check(A.nameProblem(me, 'stun', 'watchlist') == nil and A.nameProblem(me, 'swap', 'watchlist') == nil and A.nameProblem(me, 'tiamat', 'plan') == nil and A.nameProblem(me, 'delete', 'plan') == 'delete is a command word' and A.nameProblem(me, 'two words', 'watchlist') ~= nil, 'watchlists and plans are never said in party chat: spell and call words are fine, command words are not')
check(A.nameProblem(me, 'visitor', 'mark') == 'visitor is a member' and A.nameProblem(me, 'nobody', 'mark') == nil, 'another player of the alliance')
A.plan(me).zones[100] = { marks = { wall = { x = 0, y = 0, z = 0 } }, routes = { loop = { 'wall' } } }
check(A.nameProblem(me, 'loop', 'mark') == 'loop is a route' and A.nameProblem(me, 'wall', 'route') == 'wall is a mark', 'marks and routes share their names')
check(A.nameProblem(me, 'wall', 'mark') == nil and A.nameProblem(me, 'loop', 'layout') == nil, 'the same kind, or another kind, may use it')
A.reserve({ 'Flank' }, 'a position')
A.reserve('zerg rush')
check(A.nameProblem(me, 'flank', 'mark') == 'flank is a position' and A.RESERVED.zerg and A.nameProblem(me, 'rush', 'mark') == 'rush is a word the squad uses', 'a stream reserves its words')

-----------------------------------
-- answers
-----------------------------------
said = {}
xi.bots.answer = function(id, kind, text)
    said[#said + 1] = { id = id, kind = kind, text = text, answer = true }
end

paku.alive = false
A.answer(me, { paku, wabu }, 'pt2: holding')
check(#said == 1 and said[1].id == wabu.id and said[1].kind == 4 and said[1].answer and said[1].text == 'pt2: holding', 'one member answers, once, through xi.bots.answer: the first alive')
paku.alive = true
A.answer(me, {}, 'no kill target')
check(#said == 1 and me.told[#me.told] == 'no kill target', 'with nobody to say it the player reads it')

-----------------------------------
-- the controller zones (a new character object, the same id); a member zones; a member leaves
-----------------------------------
local function rezone(old)
    local new = character(old.id, old.name, old.job, bots[old.id])
    new.charVars = old.charVars
    new.party = old.party
    for i, member in ipairs(old.party.members) do
        if member == old then
            old.party.members[i] = new
        end
    end

    if old.party.leader == old then
        old.party.leader = new
    end

    return new
end

me = rezone(me)
A.cache = {}
check(A.formed(me) and names(A.role(me, 'tanks')) == 'Oriel Koten' and A.call(paku, 'kite') ~= nil and A.tacticsOf(oriel).air, 'the state outlives the controller zoning')
paku = rezone(paku)
check(paku.vars.ALLY_GATES == nil, '(a member that zoned is a new character: its local vars are gone)')
clock = clock + 1
fired = {}
A.tick(clock)
check(paku.vars.ALLY_GATES == 11 and paku.vars.ALLY_PARTY == 2 and paku.vars.ALLY_TURN_STUN == 1 and paku.vars.ALLY_KILL == fafnir.id, 'the tick writes a zoned member\'s state again')
check(count('member') == 1 and fired[1].members[1] == paku, 'and tells the others it came out')
oriel = rezone(oriel)
clock = clock + 1
A.tick(clock)
check(oriel.vars.SQUAD_ROLE == 1 and oriel.vars.ALLY_TANK == 1, 'a named tank that comes out is a Gambits tank again')

-- Wabubabu leaves the alliance: after the grace its state is dropped
for i, member in ipairs(p2.members) do
    if member == wabu then
        table.remove(p2.members, i)
    end
end

wabu.party = nil
A.cache = {}
clock = clock + 1
fired = {}
A.tick(clock)
check(A.record(me).members[wabu.id] ~= nil and A.call(wabu, 'hold') ~= nil, 'a member outside the alliance keeps its state for a moment')
clock = clock + A.LEAVE_GRACE
A.tick(clock)
check(A.record(me).members[wabu.id] == nil and A.call(wabu, 'hold') == nil and wabu.vars.ALLY_GATES == 0 and wabu.vars.ALLY_PARTY == 0, 'then it is let go and reads all zeros')
check(count('member') == 1 and fired[#fired].detail == 'left', 'and the others are told it left')
-- a member registered but not in the alliance yet is not let go
local zed = character(21000009, 'Zed', WAR, true)
A.register(me, zed, 3)
clock = clock + A.LEAVE_GRACE + 1
A.tick(clock)
clock = clock + A.LEAVE_GRACE + 1
A.tick(clock)
check(A.record(me).members[zed.id] ~= nil and A.record(me).members[zed.id].party == 3, 'a member on its way in stays registered')
A.unregister(zed)
check(A.record(me).members[zed.id] == nil and zed.vars.ALLY_PARTY == 0, 'unregister')

-- (soak 2026-12-15) a member that goes home (not online any more) keeps its place, not its standing calls: it came back at
-- the next Form still holding, because "go" reaches those who are here
local yuna = character(21000012, 'Yuna', BLM, true)
A.register(me, yuna, 2)
p2.members[#p2.members + 1] = yuna
yuna.party = p2
A.cache = {}
clock = clock + 1
A.tick(clock)
A.setCall(me, { yuna }, 'hold', { magic = true })
A.setTactic(me, { yuna }, 'air', true)
check(A.call(yuna, 'hold') ~= nil and A.record(me).members[yuna.id] ~= nil and A.record(me).members[yuna.id].joined == true, 'Yuna, in party 2, holds magic')
table.remove(p2.members, #p2.members)
world[yuna.id] = nil -- (gone home: logged out)
A.cache = {}
clock = clock + 1
A.tick(clock)
check(A.record(me).calls[yuna.id] ~= nil, 'gone home: its calls are kept for a moment (a change of area takes a few seconds)')
clock = clock + A.LEAVE_GRACE
A.tick(clock)
check(A.record(me).calls[yuna.id] == nil and A.record(me).tactics.member[yuna.id] == nil, 'then its standing calls and tactics are dropped')
check(A.record(me).members[yuna.id] ~= nil and A.record(me).members[yuna.id].party == 2, 'and its place in the alliance is kept')
world[yuna.id] = yuna
p2.members[#p2.members + 1] = yuna
yuna.vars = {}
A.cache = {}
clock = clock + 1
A.tick(clock)
check(A.call(yuna, 'hold') == nil and (yuna.vars.ALLY_GATES or 0) == 0 and A.record(me).tactics.member[yuna.id] == nil, 'back at the next Form it holds nothing')
A.unregister(yuna)
table.remove(p2.members, #p2.members)
world[yuna.id] = nil
A.cache = {}

-----------------------------------
-- reset, a plan, the end
-----------------------------------
xi.bots.state = function(id)
    world[id].state = world[id].state or { mode = 'stay' }
    return world[id].state
end

fired = {}
A.reset(me, { paku })
check(next(A.callsOf(paku)) == nil and paku.vars.ALLY_GATES == 0 and next(A.playerTactics(paku)) == nil and paku.state.mode == 'follow', 'reset for one member: its calls and tactics end, it follows')
check(A.tacticsOf(oriel).air == true and #A.kill(me) == 2 and A.call(mira, 'support') == 2, 'the others keep theirs, and the kill order stays')
check(count('reset') == 1 and count('tactics') == 1 and count('calls') == 3, 'reset: events for what ended (2026-12-16: no "sleep adds" call among them): ' .. count('calls'))
A.reset(me)
check(next(A.playerTactics(oriel)) == nil and #A.kill(me) == 0 and A.call(mira, 'support') == nil and oriel.vars.ALLY_KILL == 0, 'reset for everyone: tactics, calls and the kill order end')
check(names(A.role(me, 'tanks')) == 'Oriel Koten', 'roles survive a reset')

local old = A.plan(me)
A.usePlan(me, { roles = { tanks = { 'koten' }, stunners = { 'pakukaku' } } })
check(A.plan(me) ~= old and A.record(me).dirty == false and type(A.plan(me).lineup[3]) == 'table', 'usePlan: the working plan is replaced and complete')
check(oriel.vars.SQUAD_ROLE == 0 and koten.vars.ALLY_TANK == 1 and oriel.vars.ALLY_TANK == 0, 'usePlan applies its roles')

-- (2026-12-14, review 2-B finding 8) a member the old plan named that is at home: its Gambits party role is cleared where
-- the editor keeps it, and again when it comes out; a member the new plan names keeps its role
local keepForm = A.form
A.form = { find = function(_, name) return name == 'homebody' and { id = 21000990, name = 'homebody', kind = 'bot' } or nil end }
local jobsMod = require('modules/custom/lua/squad_jobs')
A.plan(me).roles.tanks = { 'koten', 'homebody' }
me:setCharVar(jobsMod.roleVar(21000990), 1)
A.record(me).roleSet.homebody = { before = 0, value = 1 } -- (the plan made it a tank while it was out)
A.usePlan(me, { roles = { tanks = { 'koten' } } })
check(me:getCharVar(jobsMod.roleVar(21000990)) == 0 and A.record(me).roleClear.homebody == true,
    'plan load: a tank of the old plan at home goes back to "by job" now, and is checked again when it comes out')
-- (fix 4, item 3) a Tank tick set by hand in the Gambits editor is not the plan's: "plan new" leaves it
A.plan(me).roles.tanks = { 'koten', 'homebody' }
me:setCharVar(jobsMod.roleVar(21000990), 1)
A.usePlan(me, { roles = { tanks = { 'koten' } } })
check(me:getCharVar(jobsMod.roleVar(21000990)) == 1, 'plan load: a member at home ticked Tank by hand keeps its tick')
A.form = keepForm
-- out: ticked Tank by hand, then named by "!squad role healers", then "plan new": the tick it had before the plan comes back
do
    local kept = A.plan(me)
    mira.vars.SQUAD_ROLE = 1
    me:setCharVar(jobsMod.roleVar(mira.id), 1) -- (the editor keeps the tick on the player, under the member's id)
    A.usePlan(me, {})
    A.setRole(me, 'healers', { 'mira' })
    local healerValue = mira.vars.SQUAD_ROLE
    A.usePlan(me, {})
    check(healerValue ~= 1 and mira.vars.SQUAD_ROLE == 1 and me:getCharVar(jobsMod.roleVar(mira.id)) == 1, string.format('plan new: a role the plan gave goes back to the hand-set one (%s -> %s)',
        tostring(healerValue), tostring(mira.vars.SQUAD_ROLE)))
    oriel.vars.SQUAD_ROLE = 1
    A.usePlan(me, {})
    check(oriel.vars.SQUAD_ROLE == 1, 'plan new: a hand-set Tank tick the plan never touched stays')
    oriel.vars.SQUAD_ROLE, mira.vars.SQUAD_ROLE = 0, 0
    me:setCharVar(jobsMod.roleVar(mira.id), 0)
    A.usePlan(me, kept)
end

A.setCall(me, { mira }, 'hold', true)
A.setTactic(me, A.all(me), 'air', true)
A.setKill(me, fafnir)
A.ensure(me).leaders[2] = paku.id
A.plan(me).rsOn = true -- (item 30) the plan's Rule Sets are in force
fired = {}
A.end_(me)
local c = A.record(me)
check(c.plan.rsOn == nil and count('plan') == 1, '(item 30) the breakup ends the plan\'s Rule Sets (the members go back to their own choice), and the plan is written')
check(not A.formed(me) and next(c.calls) == nil and next(c.tactics.default) == nil and #c.kill == 0 and next(c.leaders) == nil and next(c.members) == nil, 'the end: calls, tactics, kill order, leaders and registrations go')
check(mira.vars.ALLY_GATES == 0 and paku.vars.ALLY_PARTY == 0 and koten.vars.ALLY_KILL == 0 and A.partyOf(paku) == 1, 'every member reads zeros for calls and party')
check(table.concat(A.roleNames(me, 'tanks'), ' ') == 'koten' and koten.vars.ALLY_TANK == 1, 'the plan stays: roles')
check(count('ended') == 1 and count('calls') == 1 and count('tactics') == 1 and count('kill') == 1, 'the end: events')
A.end_(visitor)
A.end_(nil)

-----------------------------------
-- a single party uses a call: no alliance is needed, and nothing says there is one
-----------------------------------
local solo = character(3, 'Solo', WAR, false)
local sten = character(21000011, 'Sten', PLD, true)
local belan = character(21000012, 'Belan', WAR, true)
party(solo, sten, belan)
A.reset(solo)
check(A.record(solo) ~= nil and sten.state.mode == 'follow', 'reset with nothing set: they follow')
check(sten.vars.ALLY_GATES == 0 and sten.vars.ALLY_PARTY == 0 and sten.vars.ALLY_KILL == 0, 'and the engine reads no call and no alliance')
sten.vars = {}
clock = clock + 1
A.tick(clock)
check(next(sten.vars) == nil, 'the tick leaves a record nothing is set in alone')
A.setCall(solo, A.all(solo), 'hold', true)
check(sten.vars.ALLY_GATES == 3 and sten.vars.ALLY_PARTY == 0 and A.partyOf(sten) == 1 and not A.formed(solo), 'hold in a single party: the gates, party 0')
check(sten.vars.ALLY_TANK == 0 and belan.vars.ALLY_TANK == 0, 'a single party with no tanks role: no tank order (both tanks keep their hate rules)')
local first = A.swap(solo, 'Belan')
check(first == belan and table.concat(A.roleNames(solo, 'tanks'), ' ') == 'belan sten' and belan.vars.SQUAD_ROLE == 1, 'swap from tanks by job: the list is set from who is out')
check(A.record(solo).dirty == true and belan.vars.ALLY_TANK == 1 and sten.vars.ALLY_TANK == 2, 'and that marks the plan changed')
-- (review C2) a single party, a tank swap to a member who is a tank by job: no list is written, and the engine gets the
-- order the member says and the status shows; the off tank too; swapping back gives the first tank its place again
do
    local duo = character(4, 'Duo', WAR, false)
    local pa = character(21000013, 'Pala', PLD, true)
    local pb = character(21000014, 'Palb', PLD, true)
    party(duo, pa, pb)
    A.reset(duo)
    check(pa.vars.ALLY_TANK == 0 and pb.vars.ALLY_TANK == 0, '(review C2) two Paladins in a single party: no tank order before a swap')
    local before = table.concat(A.status(duo), '\n')
    check(before:find('main tank (no tank order: tank swap sets one)', 1, true) ~= nil and before:find('off tank', 1, true) == nil,
        '(soak 2026-12-15) and the status says so, it promises no order: ' .. before)
    local now = A.swap(duo)
    local shown = table.concat(A.status(duo), '\n')
    check(now == pb and A.record(duo).plan.roles.tanks == nil and pb.vars.ALLY_TANK == 1 and pa.vars.ALLY_TANK == 2 and A.mainTank(duo) == pb,
        '(review C2) swap: Palb is main tank in the engine (ALLY_TANK 1), Pala off tank (2), no list written')
    check(shown:find('Palb PLD: main tank', 1, true) ~= nil and shown:find('Pala PLD: off tank 2', 1, true) ~= nil and shown:find('no tank order', 1, true) == nil,
        '(review C2) the status says the same: ' .. shown)
    now = A.swap(duo)
    check(now == pa and pa.vars.ALLY_TANK == 1 and pb.vars.ALLY_TANK == 2 and A.mainTank(duo) == pa,
        '(review C2) swap back: Pala is main tank again in the engine')
    A.reset(duo)
    check(pa.vars.ALLY_TANK == 0 and pb.vars.ALLY_TANK == 0, '(review C2) "reset all": no tank order again, both keep their hate rules')
end

check(A.nameProblem(solo, 'now', 'mark') == 'now is a small word party chat skips' and A.nameProblem(solo, 'boss', 'mark') ~= nil, 'words party chat reads are no names')

-----------------------------------
-- wiring: the six lines of modules/init.txt, in order and after the bot and recruit files, and the tick's hook
-----------------------------------
local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local body = f:read('*a')
    f:close()

    return (body:gsub('\r\n', '\n'))
end

local init = readAll(root .. '/modules/init.txt')
local last = select(2, init:find('\ncustom/lua/squad_recruit_kit.lua\n', 1, true)) or #init
local inOrder = true
for _, name in ipairs({ 'alliance', 'alliance_form', 'alliance_marks', 'alliance_calls', 'alliance_plans', 'alliance_entry' }) do
    local at = init:find(string.format('\ncustom/lua/%s.lua\n', name), 1, true)
    inOrder = inOrder and at ~= nil and at > last
    last = at or last
    local f = io.open(string.format('%s/modules/custom/lua/%s.lua', root, name), 'rb')
    inOrder = inOrder and f ~= nil
    if f then
        f:close()
    end
end

check(inOrder, 'init.txt lists the six alliance files, in order, after the recruit files, and each is there')
check(last < (init:find('\ncustom/lua/squad_reload.lua', 1, true) or 0), 'squad_reload.lua stays the last Squads line')

local botsSrc = readAll(root .. '/modules/custom/lua/bots.lua')
local onTick = botsSrc:match('xi%.bots%.onTick = function%(%)\n(.-)\nend\n')
check(onTick ~= nil and onTick:find('if xi.alliance and xi.alliance.tick then\n', 1, true) ~= nil and onTick:find('local okA, errA = pcall(xi.alliance.tick, nil, list)', 1, true) ~= nil,
    'the bots\' heartbeat calls xi.alliance.tick, guarded, with the real players online (the sleep safety sweep)')
local ticked = 0
local keep = A.tickRecord
A.tickRecord = function()
    ticked = ticked + 1
end

A.tick()
A.tickRecord = keep
check(ticked == 2, 'A.tick without a time: the two controllers that are online and have something set')

-----------------------------------
-- two players in one alliance (design 4.5): the host forms it, a visitor leads a party of her own in it
-----------------------------------
A.records, A.index, A.cache = {}, {}, {}
owners = {}
-- (a change of area or a log out: the character is not in the world and not in its party's list for that time)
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

local function back(old, leads)
    local new = character(old.id, old.name, old.job, bots[old.id])
    new.charVars, new.party = old.charVars, old.party
    table.insert(old.party.members, 1, new)
    if leads then
        old.party.leader = new
    end

    return new
end

local host = character(11, 'Host', WAR, false)
local guest = character(12, 'Guest', WAR, false)
local hone = character(21000021, 'Hone', PLD, true)
local hrec = character(21000022, 'Hrec', WHM, true)
local ltwo = character(21000023, 'Ltwo', BLM, true)
local btwo = character(21000024, 'Btwo', BLM, true)
local gone = character(21000025, 'Gone', RDM, true)
owners[hrec.id] = host.id
local hp1 = party(host, hone, hrec)
local hp2 = party(ltwo, btwo)
local hp3 = party(guest, gone)
ally(hp1, hp2, hp3)
A.register(host, hone, 1)
A.register(host, ltwo, 2)
A.register(host, btwo, 2)
A.ensure(host).leaders[2] = ltwo.id
A.setFormed(host)
A.setCall(host, { ltwo, btwo }, 'hold', true)
A.setTactic(host, { btwo }, 'air', true)
A.tick(clock)
check(A.controllerOf(hone) == host and A.controllerOf(ltwo) == host and A.controllerOf(hrec) == host and A.controllerOf(gone) == guest, 'co-op: each member follows its own player')
check(A.playsWith(guest, ltwo) == 'Host' and A.playsWith(host, gone) == 'Guest' and A.playsWith(host, ltwo) == nil and A.playsWith(guest, gone.id) == nil, 'A.playsWith: a bot that follows another player is named with that player')

-- party numbers are the alliance's, the same for both players
check(A.partyOf(hone) == 1 and A.partyOf(hrec) == 1 and A.partyOf(btwo) == 2 and A.partyOf(gone) == 3, 'co-op: a member of the second player is in party 3, not "party 1"')
check(A.partyOfPlayer(host) == 1 and A.partyOfPlayer(guest) == 3 and A.partyOfPlayer(nil) == 1, 'A.partyOfPlayer: the host leads party 1, the second player party 3')
check(names(A.members(guest, { { party = 3 } })) == 'Gone' and #A.members(guest, { { party = 1 } }) == 0 and #A.members(host, { { party = 3 } }) == 0, 'who: pt3 is the second player\'s own party, pt1 holds none of hers')
check(A.status(guest)[1] == 'pt3:' and A.status(host)[1] == 'pt1:', 'status names the parties alike for both')
A.setCall(guest, A.all(guest), 'hold', { magic = true })
check(gone.vars.ALLY_PARTY == 3 and gone.vars.ALLY_GATES == 2 and not A.formed(guest), 'the second player\'s member carries its party of the alliance once she uses a call')
A.ensure(host).leaders[2], A.ensure(host).leaders[3] = nil, ltwo.id
A.record(host).members[ltwo.id].party, A.record(host).members[btwo.id].party = 3, 3
check(A.partyOf(btwo) == 3 and A.partyOf(gone) == 2 and A.partyOfPlayer(guest) == 2, 'the host lined its second party up as pt3: the second player\'s is pt2')
A.ensure(host).leaders[2], A.ensure(host).leaders[3] = ltwo.id, nil
A.record(host).members[ltwo.id].party, A.record(host).members[btwo.id].party = 2, 2
local single = character(14, 'Single', WAR, false)
local sbot = character(21000029, 'Sbot', WAR, true)
party(single, sbot)
check(A.partyOf(sbot) == 1 and A.partyOfPlayer(single) == 1, 'a player in no alliance: party 1, as before')

-- the host changes areas: its members wait, the visitor does not become their controller
away(host)
A.cache = {}
clock = clock + 1
A.tick(clock)
check(A.controllerOf(hone) == nil and A.controllerOf(ltwo) == nil and A.controllerOf(hrec) == nil, 'the host is away: its registered members and its recruit have no controller (they wait)')
check(not A.controls(guest, ltwo) and names(A.all(guest)) == 'Gone', 'the second player controls her own member only, as before')
A.setCall(guest, { hone, ltwo, btwo, hrec, gone }, 'hold', { melee = true })
A.setTactic(guest, { btwo }, 'air', false)
A.reset(guest, { ltwo, gone })
local kept = A.records[host.id]
check(kept.members[ltwo.id] ~= nil and kept.calls[ltwo.id].hold == true and kept.tactics.member[btwo.id].air == true and A.index[ltwo.id] == host.id, 'her calls, tactics and reset leave what the host registered and set')
check(ltwo.vars.ALLY_PARTY == 2 and ltwo.vars.ALLY_GATES == 3 and hone.vars.ALLY_PARTY == 1 and hrec.vars.ALLY_GATES == 0, 'and what the engine reads on the host\'s members')
check(A.call(ltwo, 'hold') == true and A.tacticsOf(btwo).air == true and A.partyOf(btwo) == 2 and A.partyOf(gone) == 3, 'the host\'s calls, tactics and party numbers stand while it is away')
check(A.register(guest, ltwo, 3) == false and kept.members[ltwo.id].party == 2, 'she cannot register a member of a host that is only changing areas')
check(A.playsWith(guest, ltwo) == 'another player' and A.playsWith(guest, hrec.id) == 'another player', 'A.playsWith: nor line one up (it waits for its player)')
-- something wrote zeros on a member meanwhile: the host's first second back writes everything again
ltwo.vars.ALLY_PARTY, ltwo.vars.ALLY_GATES = 0, 0
host = back(host, true)
A.cache = {}
clock = clock + 5
A.tick(clock)
check(A.controllerOf(ltwo) == host and A.controllerOf(hrec) == host, 'the host is back: its members follow it again')
check(ltwo.vars.ALLY_PARTY == 2 and ltwo.vars.ALLY_GATES == 3, 'and ALLY_PARTY and the gates are written again, though the members are the same as before')

-- the host logs out formed; another character plays on with the same bots
away(host)
A.cache = {}
clock = clock + 1
A.tick(clock)
local second = character(13, 'Second', WAR, false)
clock = clock + A.GONE_AFTER
A.tick(clock)
for i = #hp2.members, 1, -1 do
    table.remove(hp2.members, i)
end

party(second, ltwo, btwo)
A.cache = {}
check(A.controllerOf(ltwo) == second and names(A.all(second)) == 'Ltwo Btwo', 'a bot of the logged-out host that joined another player follows that player')
check(A.partyOf(btwo) == 1 and next(A.tacticsOf(btwo)) == nil and A.call(ltwo, 'hold') == nil, 'and reads nothing from the host\'s record: party 1, no tactic, no call')
check(A.playsWith(second, hone) == nil and A.playsWith(second, hrec) == 'another player', 'A.playsWith: a bot of a host that logged out is free again, its recruit is not')
check(A.register(second, hone, 1) == true and A.records[host.id].members[hone.id] == nil, 'a member the host left behind may be lined up once the host has been away longer than a change of area')
A.setCall(second, { ltwo }, 'hold', { magic = true })
check(A.index[ltwo.id] == second.id and A.records[host.id].calls[ltwo.id] == nil and ltwo.vars.ALLY_GATES == 2 and ltwo.vars.ALLY_PARTY == 0, 'the new player\'s first call takes the member over: the host\'s record lets go')
check(A.register(second, hrec, 1) == false, 'a recruit stays its owner\'s')

-- the host ends its alliance: the second player's member reads "no alliance" again at her next second
A.records, A.index, A.cache = {}, {}, {}
owners = {}
local host2 = character(16, 'Hosttwo', WAR, false)
local guest2 = character(17, 'Guesttwo', WAR, false)
local h2a = character(21000041, 'Htwoa', PLD, true)
local h2b = character(21000042, 'Htwob', WHM, true)
local h2c = character(21000043, 'Htwoc', BLM, true)
local g2a = character(21000044, 'Gtwoa', RDM, true)
ally(party(host2, h2a), party(h2b, h2c), party(guest2, g2a))
A.register(host2, h2a, 1)
A.register(host2, h2b, 2)
A.register(host2, h2c, 2)
A.setFormed(host2)
A.setCall(guest2, A.all(guest2), 'hold2hr', true)
clock = clock + 1
A.tick(clock)
check(g2a.vars.ALLY_PARTY == 3 and g2a.vars.ALLY_GATES == 4 and h2b.vars.ALLY_PARTY == 2, '(formed: the second player\'s member is in party 3)')
A.end_(host2)
clock = clock + 1
A.tick(clock)
check(g2a.vars.ALLY_PARTY == 0 and g2a.vars.ALLY_GATES == 4 and A.partyOf(g2a) == 1 and A.partyOfPlayer(guest2) == 1 and h2b.vars.ALLY_PARTY == 0,
    'the host\'s alliance ended: her member reads no alliance, and keeps her call')

-- a second player who has set nothing (no record): her members carry the alliance's party numbers all the same (the
-- engine reads a party's number from its members), and "no alliance" again when she leaves it or it ends
A.records, A.index, A.cache, A.last = {}, {}, {}, {}
owners = {}
local host3 = character(18, 'Hostthree', WAR, false)
local guest3 = character(19, 'Guestthree', WAR, false)
local h3a = character(21000051, 'Hthreea', PLD, true)
local h3b = character(21000052, 'Hthreeb', WHM, true)
local h3c = character(21000053, 'Hthreec', BLM, true)
local g3a = character(21000054, 'Gthreea', RDM, true)
local g3r = character(21000055, 'Gthreer', WHM, true)
owners[g3r.id] = guest3.id
local hp3a = party(host3, h3a)
local hp3b = party(h3b, h3c)
local gp3 = party(guest3, g3a, g3r)
ally(hp3a, hp3b, gp3)
A.register(host3, h3a, 1)
A.register(host3, h3b, 2)
A.register(host3, h3c, 2)
A.setFormed(host3)
clock = clock + 1
-- (review C3) the tick that gives her a record adds a key to A.records: never while a pairs() over A.records is open
do
    local open = 0
    local addedWhileOpen = false
    local held = A.records
    local plainPairs = pairs
    -- (__newindex: only a key that is not there yet, a record added)
    setmetatable(held, { __newindex = function(t, k, v)
        addedWhileOpen = addedWhileOpen or open > 0
        rawset(t, k, v)
    end })
    -- (pairs over the records says while its walk is open)
    pairs = function(t)
        if t ~= held then
            return plainPairs(t)
        end

        open = open + 1
        local key = nil
        return function()
            local k, v = next(held, key)
            key = k
            if k == nil then
                open = open - 1
            end

            return k, v
        end
    end
    A.tick(clock)
    pairs = plainPairs
    setmetatable(held, nil)
    check(not addedWhileOpen and A.records[guest3:getID()] ~= nil, '(review C3) A.tick adds her record after its walk over the records, not during it')
end

check(g3a.vars.ALLY_PARTY == 3 and g3r.vars.ALLY_PARTY == 3 and h3c.vars.ALLY_PARTY == 2,
    'a second player with nothing set: her bot and her squadmate carry party 3')
-- (fix 4, item 5) she gets a record of her own from the tick (not from reading), and her members their roles among her own
check(A.record(guest3) ~= nil and not A.formed(guest3), 'the tick gives her a record of her own, not a formed alliance')
g3r.spells[xi.magic.spell.RAISE] = true
clock = clock + 1
A.tick(clock)
check(g3a.vars.ALLIANCE_SEEN == 1 and g3a.vars.ALLY_GATES == 0 and g3a.vars.ALLY_PARTY == 3, 'her record writes her members\' state, with the game\'s party number')
check(names(A.role(guest3, 'healers')) == 'Gthreer' and g3r.vars.ALLY_TURN_RAISE == 1, 'her roles are read among her own members (her healer raises first, in turn)')
ally(hp3a, hp3b)
gp3.alliance = nil
A.cache = {}
clock = clock + 1
A.tick(clock)
check(g3a.vars.ALLY_PARTY == 0 and g3r.vars.ALLY_PARTY == 0 and h3c.vars.ALLY_PARTY == 2, 'her party left the alliance: they read no alliance again')
ally(hp3a, hp3b, gp3)
A.cache = {}
clock = clock + 1
A.tick(clock)
check(g3a.vars.ALLY_PARTY == 3, '(her party is back in)')
A.end_(host3)
check(g3a.vars.ALLY_PARTY == 0 and g3r.vars.ALLY_PARTY == 0, 'the alliance ended: no alliance on her members at once')
A.records[guest3.id] = nil -- (as a visitor who never stood in a formed alliance)

-- (2026-12-14, review 2-B finding 7) her members get the built-in tactic "alliance" as they join, and lose it as they
-- leave, as the alliance ends, and when the player who formed it is away
local wroteTactics = {}
A.tacticWriter = function(member)
    wroteTactics[member:getName()] = A.builtinTactics(member).alliance == true
end

A.setFormed(host3)
A.cache = {}
clock = clock + 1
A.tick(clock)
check(wroteTactics.Gthreea == true and wroteTactics.Gthreer == true,
    'a visitor with no record: her members\' tactics are written as they join, with "alliance" on')
A.end_(host3)
check(wroteTactics.Gthreea == false and wroteTactics.Gthreer == false and g3a.vars.ALLY_PARTY == 0, 'the alliance ends: written again, "alliance" off')
A.register(host3, h3a, 1)
A.register(host3, h3b, 2)
A.register(host3, h3c, 2)
A.setFormed(host3)
A.cache = {}
clock = clock + 1
A.tick(clock)
check(wroteTactics.Gthreea == true and g3a.vars.ALLY_PARTY == 3, '(formed again: she is party 3)')
away(host3)
ally(hp3b)
gp3.alliance = nil
A.cache = {}
clock = clock + 1
A.tick(clock)
check(g3a.vars.ALLY_PARTY == 0 and wroteTactics.Gthreea == false and next(A.record(host3) and A.records[host3.id].guests or {}) == nil,
    'he is away and she leaves the alliance: her members read no alliance at once, though his tick stands still')
A.tacticWriter = nil

-- a bot nobody lined up waits for its player while that player is offline: it is not the other player's, its state stays
A.records, A.index, A.cache, A.last = {}, {}, {}, {}
owners = {}
local host4 = character(31, 'Hostfour', WAR, false)
local guest4 = character(32, 'Guestfour', WAR, false)
local h4a = character(21000061, 'Hfoura', PLD, true)
local g4a = character(21000062, 'Gfoura', RDM, true)
local g4b = character(21000063, 'Gfourb', BLM, true)
local hp4 = party(host4, h4a)
local gp4 = party(guest4, g4a, g4b)
ally(hp4, gp4)
A.setCall(guest4, { g4a }, 'hold', true)
A.tick(clock)
check(A.controllerOf(g4a) == guest4 and A.controllerOf(g4b) == guest4 and A.controllerOf(h4a) == host4, '(two players, each with bots nobody lined up)')
away(guest4)
gp4.leader = g4a -- (the game passes the lead on)
A.cache = {}
clock = clock + 1
A.tick(clock)
check(A.controllerOf(g4a) == nil and A.controllerOf(g4b) == nil and names(A.all(host4)) == 'Hfoura', 'her bots wait while she is offline: the other player does not control them')
check(A.call(g4a, 'hold') == true and g4a.vars.ALLY_GATES == 3, 'and the call she set for one stands')
check(A.playsWith(host4, g4a) == 'another player' and A.playsWith(host4, g4b.id) == 'another player', 'nor may he line them up in her first seconds away')
clock = clock + A.GONE_AFTER
A.cache = {}
check(A.playsWith(host4, g4b) == nil and A.controllerOf(g4b) == host4 and A.waitFor(g4b) == A.GONE_AFTER,
    '(2026-12-14) an alliance nobody formed: after A.GONE_AFTER her claim ends and the other player leads her bots, as before alliances')
check(A.register(host4, g4b, 1) == true and A.controllerOf(g4b) == host4, 'and a bot he lined up follows him')
guest4 = back(guest4, true)
A.cache = {}
clock = clock + 1
check(A.controllerOf(g4a) == guest4 and A.call(g4a, 'hold') == true, 'she is back in her party: her bot follows her again, with its call')
away(guest4)
gp4.leader = g4a
local other4 = character(33, 'Otherfour', WAR, false)
table.insert(gp4.members, 1, other4)
other4.party, gp4.leader = gp4, other4
A.cache = {}
clock = clock + 1
check(A.controllerOf(g4a) == other4, 'a party another player leads: the bot is that player\'s at once')
table.remove(gp4.members, 1)
other4.party, gp4.leader = nil, g4a
A.last[g4a.id] = { id = guest4.id, at = clock }
A.cache = {}
clock = clock + A.AWAY_FREE
check(A.controllerOf(g4a) == host4, 'offline for good: after A.AWAY_FREE seconds it follows a player of its alliance, as before')

-- (2026-12-14, review 2-B finding 3) a plain party of two players and a bot one of them invited: when she logs out the
-- bot waits the short time (A.GONE_AFTER, bots.lua waits no longer), then the other player leads it; in a formed alliance
-- the wait is A.AWAY_FREE
A.records, A.index, A.cache, A.last = {}, {}, {}, {}
owners = {}
local p5 = character(34, 'Pfive', WAR, false)
local q5 = character(35, 'Qfive', WAR, false)
local b5 = character(21000064, 'Bfive', WHM, true)
local pp5 = party(p5, b5, q5)
A.cache = {}
check(A.controllerOf(b5) == p5, '(a plain party: the bot follows its leader)')
away(p5)
pp5.leader = b5 -- (the lead passes to the bot, who joined before the other player)
A.cache = {}
clock = clock + 1
check(A.controllerOf(b5) == nil and A.waitFor(b5) == A.GONE_AFTER and A.waitFor(b5) < 45,
    'plain party: the bot waits for her a short time, never longer than bots.lua waits (45 s) before it goes its own way')
clock = clock + A.GONE_AFTER
A.cache = {}
check(A.controllerOf(b5) == q5 and A.playsWith(q5, b5) == nil, 'then the other player in its party leads it: her claim has ended')
local botsText = assert(io.open(root .. '/modules/custom/lua/bots.lua', 'rb')):read('*a'):gsub('\r\n', '\n')
check(botsText:find('xi.alliance.waitFor(bot) > WAIT_FOR_LEADER', 1, true) ~= nil and botsText:find('checkSoloPartyAlliance() == 2 and\n', 1, true) == nil,
    'bots.lua waits by xi.alliance.waitFor: 30 minutes only in a formed alliance')
local h6 = character(36, 'Hsix', WAR, false)
local v6 = character(37, 'Vsix', WAR, false)
local hb6 = character(21000065, 'Hsixb', PLD, true)
local vb6 = character(21000066, 'Vsixb', RDM, true)
local vc6 = character(21000067, 'Vsixc', BLM, true)
local hp6 = party(h6, hb6)
local vp6 = party(v6, vb6, vc6)
ally(hp6, vp6)
A.register(h6, hb6, 1)
A.setFormed(h6)
A.cache = {}
check(A.controllerOf(vb6) == v6, '(a formed alliance with a visitor)')
away(v6)
vp6.leader = vb6
clock = clock + A.GONE_AFTER + 30
A.cache = {}
check(A.waitFor(vb6) == A.AWAY_FREE and A.controllerOf(vb6) == nil, 'in a formed alliance her bots wait A.AWAY_FREE for her')
check(A.playsWith(h6, vb6) == 'another player' and A.playsWith(h6, vc6) == 'another player',
    '(review C4) and the other player may not line them up while they wait: A.playsWith agrees with A.controllerOf')
A.last[vb6.id] = { id = v6.id, at = clock }
clock = clock + A.AWAY_FREE
A.cache = {}
check(A.playsWith(h6, vb6) == nil, '(review C4) after A.AWAY_FREE seconds her claim has ended there too')

-----------------------------------
-- a member that leaves with nothing kept for it reads zeros at once (it kept its tank order)
-----------------------------------
A.records, A.index, A.cache = {}, {}, {}
owners = {}
local lead = character(15, 'Lead', WAR, false)
local tankA = character(21000031, 'Tanka', PLD, true)
local tankB = character(21000032, 'Tankb', PLD, true)
local lp = party(lead, tankA, tankB)
A.setRole(lead, 'tanks', { 'Tanka', 'Tankb' })
A.tick(clock)
clock = clock + 1
tankB.vars.ALLIANCE_SEEN = 0
A.tick(clock)
check(tankB.vars.ALLY_TANK == 2 and next(A.record(lead).members) == nil and next(A.record(lead).calls) == nil, '(a single party: a tank order, nothing registered)')
table.remove(lp.members, 3)
tankB.party = nil
A.cache = {}
clock = clock + 1
fired = {}
A.tick(clock)
check(tankB.vars.ALLY_TANK == 0 and tankB.vars.SQUAD_ROLE == 1 and tankA.vars.ALLY_TANK == 1, 'kicked: its ALLY vars are zero at the next second, the others keep theirs')
check(count('member') == 1 and fired[#fired].detail == 'left' and fired[#fired].members[1] == tankB, 'and the others are told it left')
clock = clock + 1
fired = {}
A.tick(clock)
check(count('member') == 0, 'once')

-----------------------------------
-- numbers a player types
-----------------------------------
check(A.number('12') == 12 and A.number('2.5') == 2.5 and A.number(7) == 7, 'A.number: a number')
check(A.number('nan') == nil and A.number('inf') == nil and A.number('-inf') == nil and A.number('1e999') == nil, 'A.number: nan and inf are no numbers')
check(A.number('abc') == nil and A.number(nil) == nil and A.number('') == nil, 'A.number: nor is a word, or nothing')
check(A.number('3', 1, 3) == 3 and A.number('4', 1, 3) == nil and A.number('0', 1) == nil and A.number('9', nil, 5) == nil, 'A.number: from min to max when they are given')
A.setKill(lead, fafnir, 'nan')
A.setKill(lead, statue, 'inf')
check(table.concat(A.kill(lead), ' ') == string.format('%d %d', statue.id, fafnir.id), 'kill <t> nan: placed first, as with no place')

-----------------------------------
-- (2026-12-14) roles read from jobs and spells: sleepers, stunners and raisers nobody was named for, and the order of
-- the tanks in a formed alliance. "!squad role" (A.setRole) is the override
-----------------------------------
A.records, A.index, A.cache = {}, {}, {}
owners = {}
local BRD, DRK, RUN = 10, 8, 22
local SP = xi.magic.spell
local function knows(member, ...)
    for _, spellId in ipairs({ ... }) do
        member.spells[spellId] = true
    end

    return member
end

local chief = character(60, 'Chief', WAR, false)
local d = {}
for i, row in ipairs({ { 'Dnin', NIN }, { 'Dwhm', WHM }, { 'Dblm', BLM }, { 'Dbrd', BRD }, { 'Dpld', PLD }, { 'Drdm', RDM }, { 'Ddrk', DRK }, { 'Dwar', WAR },
    { 'Dlow', BLM }, { 'Dsub', WAR }, { 'Drun', RUN }, { 'Dpldb', PLD } }) do
    d[row[1]] = character(21000100 + i, row[1], row[2], true)
end

knows(d.Dwhm, SP.RAISE, SP.RAISE_II, SP.REPOSE)
knows(d.Dblm, SP.SLEEP, SP.SLEEP_II, SP.SLEEPGA, SP.STUN)
knows(d.Dbrd, SP.FOE_LULLABY, SP.HORDE_LULLABY)
knows(d.Dpld, SP.RAISE)
knows(d.Drdm, SP.SLEEP, SP.RAISE)
knows(d.Ddrk, SP.STUN)
knows(d.Dlow, SP.SLEEP, SP.STUN) -- (learned, and level 15: neither can be cast yet)
d.Dlow.level = 15
knows(d.Dsub, SP.SLEEP)          -- (a Warrior with a Black Mage support job at 37: Sleep is its support job's)
d.Dsub.sub, d.Dsub.subLevel = BLM, 37
d.Dnin.sub, d.Dnin.subLevel = DRK, 37 -- (Weapon Bash from the support job; Stun never learned)

-- a single party, nothing set: the roles are read when asked, and nothing is kept or written
local single = party(chief, d.Dnin, d.Dwhm, d.Dblm, d.Dbrd, d.Dpld)
check(names(A.role(chief, 'sleepers')) == 'Dbrd Dblm Dwhm', 'sleepers by spell: the Bard before the Black Mage, then who else can (Repose)')
check(names(A.role(chief, 'stunners')) == 'Dblm Dnin', 'stunners: who knows Stun, then who has Weapon Bash')
check(names(A.role(chief, 'raisers')) == 'Dwhm Dpld', 'raisers: who knows a Raise, the healers first')
check(#A.role(chief, 'kiters') == 0 and #A.role(chief, 'pullers') == 0 and #A.role(chief, '2hr') == 0, 'kiters, pullers and 2hr are never read from jobs')
check(names(A.members(chief, { { role = 'sleepers' } })) == 'Dwhm Dblm Dbrd', 'the who-word "sleepers" reaches them')
local hasIt, place = A.hasRole(d.Dblm, 'sleepers')
check(hasIt == true and place == nil and A.hasRole(d.Dnin, 'sleepers') == false, 'hasRole: by spell, with no place outside a formed alliance')
A.tick(clock)
check(A.record(chief) == nil and next(d.Dblm.vars) == nil and next(d.Dwhm.vars) == nil, 'a single party that sets nothing: no record, nothing written (principle 9)')
table.insert(single.members, d.Dlow)
d.Dlow.party = single
A.cache = {}
check(names(A.role(chief, 'sleepers')) == 'Dbrd Dblm Dwhm' and names(A.role(chief, 'stunners')) == 'Dblm Dnin', 'a spell that is learned but above its level does not count')
d.Dlow.level = 45
check(names(A.role(chief, 'sleepers')) == 'Dbrd Dblm Dlow Dwhm' and names(A.role(chief, 'stunners')) == 'Dblm Dlow Dnin', 'and counts from the level it is cast at')
table.remove(single.members)
d.Dlow.party = nil
A.cache = {}

-- a call in a single party makes a record: still no turn order from jobs and spells, and no tank order
table.insert(single.members, d.Dpldb)
d.Dpldb.party = single
A.cache = {}
PLANS = true
A.setCall(chief, { d.Dnin }, 'hold', { magic = true }) -- (a call in a single party makes a record)
clock = clock + 1
A.tick(clock)
check(d.Dblm.vars.ALLY_SLEEP == 1 and d.Dbrd.vars.ALLY_SLEEP == 1 and d.Dnin.vars.ALLY_SLEEP == 1,
    '(2026-12-16) a single party with a sleeper, plans on: the sleep safety for every member of it, the Ninja too')
PLANS = false
A.clearCall(chief, { d.Dnin }, 'hold')
A.readRolesAgain(d.Dblm)
check(d.Dblm.vars.ALLY_SLEEP == 1 and d.Dnin.vars.ALLY_SLEEP == 1, '(2026-12-16) plans off, the alliances switch on: the same, a sleeper in the group gives 1 for everyone')
local zeros = true
for _, member in ipairs(A.all(chief)) do
    for _, var in pairs(A.TURN_VARS) do
        zeros = zeros and member.vars[var] == 0
    end
end

check(zeros and A.record(chief) ~= nil, 'a single party with a call and no list: every turn var and ALLY_TANK is 0, with two Paladins too')
A.setRole(chief, 'sleepers', { 'Dblm' })
check(d.Dblm.vars.ALLY_TURN_SLEEP == 1 and d.Dbrd.vars.ALLY_TURN_SLEEP == 0 and names(A.role(chief, 'sleepers')) == 'Dblm', 'a list the player set is used as it is, in a single party too')
hasIt, place = A.hasRole(d.Dblm, 'sleepers')
check(hasIt == true and place == 1 and A.hasRole(d.Dbrd, 'sleepers') == false, 'hasRole follows the list')
A.clearRole(chief, 'sleepers')
check(d.Dblm.vars.ALLY_TURN_SLEEP == 0 and names(A.role(chief, 'sleepers')) == 'Dbrd Dblm Dwhm', 'role off: by spell again, and no turn order')
A.endCalls(chief, A.all(chief), nil)

-- a formed alliance: the turn orders reach the engine with nothing set
local second = party(d.Drdm, d.Ddrk, d.Dwar, d.Dsub)
local third = party(d.Drun, d.Dlow)
table.remove(single.members)
table.insert(third.members, d.Dpldb)
d.Dpldb.party = third
ally(single, second, third)
A.cache = {}
for n, group in ipairs({ single, second, third }) do
    for _, member in ipairs(group.members) do
        if member ~= chief then
            A.register(chief, member, n)
        end
    end
end

d.Dwar.vars.SQUAD_ROLE = 1 -- (ticked Tank in the editor)
A.setFormed(chief)
check(names(A.role(chief, 'sleepers')) == 'Drdm Dbrd Dblm Dlow Dwhm Dsub', 'formed: Red Mages and Bards, then Black Mages, then the others, party 1 first')
check(d.Drdm.vars.ALLY_TURN_SLEEP == 1 and d.Dbrd.vars.ALLY_TURN_SLEEP == 2 and d.Dblm.vars.ALLY_TURN_SLEEP == 3 and d.Dlow.vars.ALLY_TURN_SLEEP == 4 and
    d.Dwhm.vars.ALLY_TURN_SLEEP == 5 and d.Dsub.vars.ALLY_TURN_SLEEP == 6 and d.Dnin.vars.ALLY_TURN_SLEEP == 0, 'ALLY_TURN_SLEEP in that order')
check(d.Dblm.vars.ALLY_TURN_STUN == 1 and d.Dlow.vars.ALLY_TURN_STUN == 2 and d.Ddrk.vars.ALLY_TURN_STUN == 3 and d.Dnin.vars.ALLY_TURN_STUN == 4 and
    d.Dpld.vars.ALLY_TURN_STUN == 0, 'ALLY_TURN_STUN: Black Mages, Dark Knights, then Weapon Bash; a Paladin\'s Shield Bash is the tanks\' turn')
check(d.Dwhm.vars.ALLY_TURN_RAISE == 1 and d.Dpld.vars.ALLY_TURN_RAISE == 2 and d.Drdm.vars.ALLY_TURN_RAISE == 3 and d.Dblm.vars.ALLY_TURN_RAISE == 0,
    'ALLY_TURN_RAISE: the healer first, then the others who know a Raise')
check(names(A.role(chief, 'tanks')) == 'Dpld Dpldb Drun Dwar' and d.Dpld.vars.ALLY_TANK == 1 and d.Dpldb.vars.ALLY_TANK == 2 and d.Drun.vars.ALLY_TANK == 3 and
    d.Dwar.vars.ALLY_TANK == 4 and d.Dnin.vars.ALLY_TANK == 0, 'ALLY_TANK: Paladins (party 1 first), the Rune Fencer, then who is ticked Tank')
d.Dnin.vars.SQUAD_ROLE = 1
check(names(A.role(chief, 'tanks')) == 'Dpld Dpldb Drun Dnin Dwar' and A.mainTank(chief) == d.Dpld, 'a Ninja ticked Tank goes before the other jobs')
d.Dnin.vars.SQUAD_ROLE = 0
check(d.Dblm.vars.ALLY_TURN_2HR == 0 and d.Dnin.vars.ALLY_TURN_KITE == nil and d.Dnin.vars.ALLY_TURN_PULL == nil, 'no 2hr order by itself; (fix 6) kite and pull orders are never written')
hasIt, place = A.hasRole(d.Dbrd, 'sleepers')
check(hasIt == true and place == 2, 'hasRole: the place in a formed alliance')
local shown = table.concat(A.status(chief), '\n')
check(shown:find('Dblm BLM: stunner 1, sleeper 3', 1, true) ~= nil and shown:find('Dpld PLD: main tank, raiser 2', 1, true) ~= nil, 'status shows the turn orders that are in force')

-- read once, not at every call
clock = clock + 1
A.tick(clock)
spellAsks = 0
for _ = 1, 20 do
    A.role(chief, 'sleepers')
    A.role(chief, 'stunners')
    A.hasRole(d.Dwhm, 'raisers')
    A.setCall(chief, { d.Dwar }, 'hold2hr', true)
end

clock = clock + 1
A.tick(clock)
check(spellAsks == 0, 'in a formed alliance the roles by spell are kept: no call or second reads the spells again')
knows(d.Dwar, SP.SLEEP)
d.Dwar.sub, d.Dwar.subLevel = BLM, 37
clock = clock + 1
A.tick(clock)
check(d.Dwar.vars.ALLY_TURN_SLEEP == 0, '(a spell learned just now is not seen at once)')
clock = clock + A.AUTO_EVERY
A.tick(clock)
check(spellAsks > 0 and d.Dwar.vars.ALLY_TURN_SLEEP == 6 and d.Dsub.vars.ALLY_TURN_SLEEP == 7, 'they are read again now and then: a spell learned since counts')
table.remove(second.members, 2)
d.Ddrk.party = nil
A.cache = {}
clock = clock + 1
A.tick(clock)
check(d.Dnin.vars.ALLY_TURN_STUN == 3 and names(A.role(chief, 'stunners')) == 'Dblm Dlow Dnin', 'and when a member leaves, at the next second')

-- the lists the player sets win, role by role
A.setRole(chief, 'sleepers', { 'Dblm', 'Dbrd' })
A.setRole(chief, 'tanks', { 'Dnin', 'Dpld' })
check(d.Dblm.vars.ALLY_TURN_SLEEP == 1 and d.Dbrd.vars.ALLY_TURN_SLEEP == 2 and d.Drdm.vars.ALLY_TURN_SLEEP == 0, '!squad role sleepers: that list, nobody else')
check(d.Dnin.vars.ALLY_TANK == 1 and d.Dpld.vars.ALLY_TANK == 2 and d.Drun.vars.ALLY_TANK == 0, '!squad role tanks: that order, nobody else')
check(d.Dblm.vars.ALLY_TURN_STUN == 1 and d.Dwhm.vars.ALLY_TURN_RAISE == 1, 'the other roles stay as read')
A.setRole(chief, 'healers', { 'Drdm' })
check(d.Drdm.vars.ALLY_TURN_RAISE == 1 and d.Dwhm.vars.ALLY_TURN_RAISE == 2, 'healers named: they raise first')
A.clearRole(chief, 'healers')
A.clearRole(chief, 'sleepers')
A.clearRole(chief, 'tanks')
check(d.Drdm.vars.ALLY_TURN_SLEEP == 1 and d.Dpld.vars.ALLY_TANK == 1 and d.Dnin.vars.ALLY_TANK == 0 and d.Dwhm.vars.ALLY_TURN_RAISE == 1, 'role off: read from jobs and spells again')

-- the alliance ends: a single party again, all zeros
A.end_(chief)
single.alliance, second.alliance, third.alliance = nil, nil, nil
A.cache = {}
zeros = true
for _, member in ipairs({ d.Dnin, d.Dwhm, d.Dblm, d.Dbrd, d.Dpld, d.Drdm }) do
    for _, var in pairs(A.TURN_VARS) do
        zeros = zeros and member.vars[var] == 0
    end
end

check(zeros and names(A.role(chief, 'sleepers')) == 'Dbrd Dblm Dwhm', 'the alliance ended: the turn vars are 0 again, and a call still finds the sleepers')

-----------------------------------
-- (2026-12-16, the owner with wildthing) no sleep duty and no built-in tactic sleepadds: ALLY_SLEEP is the engine's sleep safety,
-- 1 for every member of a group that has a sleeper (a member whose rules hold a sleep row), with plans on; the monster of
-- "keep asleep <t>" wins; 0 otherwise. And the main tank is the first tank that stands
-----------------------------------
A.records, A.index, A.cache = {}, {}, {}
local boss = character(70, 'Boss', WAR, false)
local s = {}
for i, row in ipairs({ { 'Spld', PLD }, { 'Sblm', BLM }, { 'Swhm', WHM }, { 'Srdm', RDM }, { 'Snin', NIN }, { 'Swar', WAR }, { 'Slate', BLM } }) do
    s[row[1]] = character(21000200 + i, row[1], row[2], true)
end

knows(s.Sblm, SP.SLEEP)
knows(s.Srdm, SP.SLEEP)
knows(s.Slate, SP.SLEEP)
knows(s.Swhm, SP.RAISE)
local own = party(boss, s.Spld, s.Sblm, s.Swhm)
check(A.sleepAdds == nil, '(2026-12-16) no sleep duty: A.sleepAdds is gone')
local other = party(s.Srdm, s.Snin, s.Swar)
ally(own, other)
A.cache = {}
for _, member in ipairs({ s.Spld, s.Sblm, s.Swhm }) do
    A.register(boss, member, 1)
end

for _, member in ipairs({ s.Srdm, s.Snin, s.Swar }) do
    A.register(boss, member, 2)
end

check(s.Sblm.vars.ALLY_SLEEP == 1 and s.Srdm.vars.ALLY_SLEEP == 1 and s.Spld.vars.ALLY_SLEEP == 1, '(lined up, not formed yet: each party has a sleeper, the safety for all)')
s.Snin.vars.SQUAD_ROLE = 1
fired = {}
A.setFormed(boss)
check(s.Sblm.vars.ALLY_SLEEP == 1 and s.Srdm.vars.ALLY_SLEEP == 1 and s.Spld.vars.ALLY_SLEEP == 1 and next(A.callsOf(s.Sblm)) == nil,
    'the alliance forms, plans off: a sleeper in the group, so the sleep safety for every member; no call made')
shown = table.concat(A.status(boss), '\n')
check(shown:find('sleep adds', 1, true) == nil and shown:find('Swhm WHM: raiser 1', 1, true) ~= nil, 'status: no "sleep adds" any more')
PLANS = true
A.readRolesAgain(s.Sblm) -- (a member's rules were built anew: what the engine reads is written again)
check(s.Sblm.vars.ALLY_SLEEP == 1 and s.Srdm.vars.ALLY_SLEEP == 1 and s.Swhm.vars.ALLY_SLEEP == 1 and s.Spld.vars.ALLY_SLEEP == 1,
    'plans on and a sleeper in the group: the sleep safety for every member, the White Mage and the Paladin too')
A.setCall(boss, { s.Sblm }, 'keepasleep', 17000002)
check(s.Sblm.vars.ALLY_SLEEP == 17000002 and s.Srdm.vars.ALLY_SLEEP == 1, 'keep asleep <t>: that monster for the member it reached, the safety for the others')
A.clearCall(boss, { s.Sblm }, 'keepasleep')
check(s.Sblm.vars.ALLY_SLEEP == 1, 'keep asleep ended: the safety again')
A.roleChecker = function()
    return false
end
A.sleeperKept = {} -- (the checker itself changed: in play only a member's rules change, and A.readRolesAgain forgets that one)
clock = clock + 1
A.tick(clock, { boss })
check(s.Sblm.vars.ALLY_SLEEP == 0 and s.Srdm.vars.ALLY_SLEEP == 0 and s.Spld.vars.ALLY_SLEEP == 0, 'no member\'s rules hold a sleep row: 0 for everyone at the sweep')
A.roleChecker = nil
A.sleeperKept = {}
PLANS = false
clock = clock + 1
A.tick(clock, { boss })
check(s.Sblm.vars.ALLY_SLEEP == 0, '(the sweep is every A.SLEEP_EVERY seconds)')
clock = clock + A.SLEEP_EVERY
A.tick(clock, { boss })
check(s.Sblm.vars.ALLY_SLEEP == 1 and s.Srdm.vars.ALLY_SLEEP == 1, 'plans off again: 1, the group has a sleeper')

-- (2026-12-14, the owner: the alliance sits on top of Gambits) the built-in tactic alliance: what the Stock sets' alliance rows
-- read. A.tacticWriter (gambits_member.lua) is called for every member whose state was written. (2026-12-16) sleepadds is gone
local function tac(member)
    local out = {}
    for name in pairs(A.tacticsOf(member)) do
        out[#out + 1] = name
    end

    table.sort(out)
    return table.concat(out, ' ')
end

A.tacticWriter = function(member)
    member.vars.TAC = tac(member)
end

A.reset(boss)
check(s.Sblm.vars.TAC == 'alliance' and s.Srdm.vars.TAC == 'alliance' and s.Spld.vars.TAC == 'alliance', 'formed: every member has the tactic alliance, nothing else built in')
check(next(A.playerTactics(s.Sblm)) == nil and A.builtinTactics(s.Sblm).sleepadds == nil, 'no built-in sleepadds')
A.setTactic(boss, nil, 'sleepadds', true)
check(tac(s.Sblm) == 'alliance' and next(A.record(boss).tactics.default) == nil, '"sleepadds" is no tactic anybody may set')
check(A.nameProblem(boss, 'sleepadds', 'tactic') ~= nil and A.nameProblem(boss, 'Alliance', 'mark') == 'alliance is a built-in tactic',
    'sleepadds stays a reserved word; alliance a built-in tactic: ' .. tostring(A.nameProblem(boss, 'sleepadds', 'tactic')))
A.setTactic(boss, { s.Sblm }, 'air', true)
shown = table.concat(A.status(boss), '\n')
check(shown:find('Sblm BLM: sleeper 2; tactic air', 1, true) ~= nil and shown:find('tactic alliance', 1, true) == nil and
    shown:find('sleepadds', 1, true) == nil, 'status: the player\'s tactics only: ' .. shown)
local listed = A.tacticsList(boss)
check(listed[1] ~= nil and table.concat(listed[1], ' ') == 'air' and (listed[2] == nil or #listed[2] == 0), 'tactic alone lists the player\'s tactics only')
A.setTactic(boss, { s.Sblm }, 'air', false)

-- (2026-12-16, the owner; final review A) the sleep safety of a group, with plans or without and with no record: a Red Mage whose
-- rules hold a sleep row and a Black Mage without one both get 1 (the engine marks what the Red Mage sleeps, and keeps the
-- Black Mage's area spells off it); the Red Mage on a set with no sleep row: both 0 at the next sweep (A.sweepSleep, one second
-- after its rules were built); a Classic squadmate counts by what it can cast; a member that leaves is written 0
do
    local keepRecords, keepIndex, keepCache, keepChecker = A.records, A.index, A.cache, A.roleChecker
    for _, planned in ipairs({ true, false }) do
        PLANS = planned
        local label = planned and 'plans on' or 'plans off'
        A.records, A.index, A.cache, A.sleepKept, A.sleepBy, A.sleeperKept = {}, {}, {}, {}, {}, {}
        local lead = character(90, 'Plainlead', WAR, false)
        local prdm = character(21000901, 'Prdm', RDM, true)
        local pblm = character(21000902, 'Pblm', BLM, true)
        party(lead, prdm, pblm)
        A.cache = {}
        local rows = { [prdm:getID()] = true }
        A.roleChecker = function(member, role)
            return role == 'sleepers' and rows[member:getID()] == true
        end

        A.readRolesAgain(prdm) -- (as when the members' rules are built)
        check(prdm.vars.ALLY_SLEEP == nil and next(A.records) == nil, string.format('%s: a rule build writes nothing and makes no record', label))
        clock = clock + 1
        A.tick(clock, { lead })
        check(prdm.vars.ALLY_SLEEP == 1 and pblm.vars.ALLY_SLEEP == 1 and next(A.records) == nil,
            string.format('%s, one party: the Red Mage has a sleep row, so both have the sleep safety (1), with no record made', label))
        rows[prdm:getID()] = nil
        A.readRolesAgain(prdm) -- (its rules were built anew: another Rule Set, with no sleep row)
        clock = clock + 1
        A.tick(clock, { lead })
        check(prdm.vars.ALLY_SLEEP == 0 and pblm.vars.ALLY_SLEEP == 0, string.format('%s: the Red Mage on a set with no sleep row: 0 for both at the next second', label))
        rows[prdm:getID()] = true
        A.readRolesAgain(prdm)
        clock = clock + 1
        A.tick(clock, { lead })
        check(pblm.vars.ALLY_SLEEP == 1, string.format('%s: (a sleep row again: 1)', label))
    end

    -- (a Classic squadmate: its rules are not known here, so what it can cast now decides; when in doubt, the safety. A group of
    -- Classic squadmates only: no rule build ever tells, the sweep finds it by itself, and no record is made)
    A.records, A.index, A.cache, A.sleepKept, A.sleepBy, A.sleeperKept = {}, {}, {}, {}, {}, {}
    A.roleChecker = function()
        return nil
    end

    local clead = character(91, 'Classiclead', WAR, false)
    local tpld = character(1500, 'Tpld', PLD, false)
    local trdm = character(1501, 'Trdm', RDM, false)
    tpld.trust, trdm.trust, tpld.master, trdm.master = true, true, clead, clead
    party(clead, tpld, trdm)
    clock = clock + 1
    A.tick(clock, { clead })
    check(tpld:getLocalVar('ALLY_SLEEP') == 0 and trdm:getLocalVar('ALLY_SLEEP') == 0 and next(A.records) == nil, 'Classic squadmates, nobody can cast a sleep spell: 0')
    knows(trdm, SP.SLEEP)
    A.sleeperKept = {} -- (a spell learned without a level or job change: in play a Classic squadmate's spells come with its level)
    clock = clock + A.SLEEP_EVERY
    A.tick(clock, { clead })
    check(tpld.vars.ALLY_SLEEP == 1 and trdm.vars.ALLY_SLEEP == 1 and next(A.records) == nil,
        'Classic squadmates only, the Red Mage can cast Sleep: 1 for both at the sweep, no record made')

    -- (final review, finding 1) a Paladin, a White Mage and a Black Mage sleeper; the Black Mage leaves: within one sweep the
    -- two left are 0, and so is the Black Mage. Plans on and off
    for _, planned in ipairs({ true, false }) do
        PLANS = planned
        local label = planned and 'plans on' or 'plans off'
        A.records, A.index, A.cache, A.sleepKept, A.sleepBy, A.sleeperKept = {}, {}, {}, {}, {}, {}
        A.roleChecker = nil
        local lead = character(92, 'Leavelead', WAR, false)
        local lpld = character(21000911, 'Lpld', PLD, true)
        local lwhm = character(21000912, 'Lwhm', WHM, true)
        local lblm = character(21000913, 'Lblm', BLM, true)
        knows(lblm, SP.SLEEP)
        party(lead, lpld, lwhm, lblm)
        A.cache = {}
        clock = clock + 1
        A.tick(clock, { lead })
        check(lpld.vars.ALLY_SLEEP == 1 and lwhm.vars.ALLY_SLEEP == 1 and lblm.vars.ALLY_SLEEP == 1, string.format('%s: the Black Mage sleeps: 1 for the three', label))
        party(lead, lpld, lwhm)
        lblm.party = nil
        A.cache = {}
        clock = clock + A.SLEEP_EVERY
        A.tick(clock, { lead })
        check(lpld.vars.ALLY_SLEEP == 0 and lwhm.vars.ALLY_SLEEP == 0 and lblm.vars.ALLY_SLEEP == 0,
            string.format('%s: the Black Mage left: within one sweep the two left are 0, and the Black Mage is 0 too', label))
        party(lead, lpld, lwhm, lblm)
        A.cache = {}
        clock = clock + A.SLEEP_EVERY
        A.tick(clock, { lead })
        check(lblm.vars.ALLY_SLEEP == 1 and lpld.vars.ALLY_SLEEP == 1, string.format('%s: it comes back: the group\'s value at the next sweep', label))
        world[lead:getID()] = nil -- (the player logged out)
        clock = clock + 1
        A.tick(clock, {})
        check(A.sleepKept[lead:getID()] == nil and lpld.vars.ALLY_SLEEP == 0, string.format('%s: the player logged out: its members 0, nothing kept', label))
        world[lead:getID()] = lead
    end

    -- (final review, findings 7 and 8) bodies whose rules are built, alliances on and plans off, no alliance word ever: no record and
    -- no example tactic; seventeen rule builds in one second (forming) write nothing, and one sweep writes each member once
    PLANS = false
    A.records, A.index, A.cache, A.sleepKept, A.sleepBy, A.sleeperKept = {}, {}, {}, {}, {}, {}
    local flead = character(93, 'Formlead', WAR, false)
    local seventeen = {}
    for i = 1, 17 do
        seventeen[i] = character(21000920 + i, string.format('F%d', i), i == 5 and BLM or WAR, true)
    end

    knows(seventeen[5], SP.SLEEP)
    party(flead, unpack(seventeen))
    A.cache = {}
    local writes = 0
    local setters = {}
    for _, member in ipairs(seventeen) do
        local set = member.setLocalVar
        setters[member] = set
        member.setLocalVar = function(self, k, v)
            writes = writes + 1
            return set(self, k, v)
        end
    end

    for _, member in ipairs(seventeen) do
        A.readRolesAgain(member)
    end

    check(writes == 0 and next(A.records) == nil, string.format('17 rule builds: no write and no record (%d writes)', writes))
    clock = clock + 1
    A.tick(clock, { flead })
    check(writes == 17 and seventeen[1].vars.ALLY_SLEEP == 1 and next(A.records) == nil,
        string.format('the next second: one sweep, one write on each of the 17 (%d writes)', writes))
    clock = clock + A.SLEEP_EVERY
    A.tick(clock, { flead })
    check(writes == 17, string.format('the next sweep: nothing changed, nothing written (%d writes)', writes))
    for member, set in pairs(setters) do
        member.setLocalVar = set
    end

    PLANS = true
    A.records, A.index, A.cache, A.roleChecker = keepRecords, keepIndex, keepCache, keepChecker
    A.sleepKept, A.sleepBy, A.sleeperKept = {}, {}, {}
end

-- (2026-12-14, the owner) careful is gone: nobody in a formed alliance gets a careful var, and the status names none
check(s.Sblm.vars.ALLY_CAREFUL == nil and A.careful == nil, 'a formed alliance: no careful var on its Black Mage')
shown = table.concat(A.status(boss), '\n')
check(shown:find('careful', 1, true) == nil, 'status: no careful shown')

-- (2026-12-14) roles follow the rows: with the Rule Set loader's checker a member is a sleeper, stunner or raiser only when its
-- current rules have a row for it; "knows the spell" is the answer only for a member whose rules are not known
local rowsFor = {}
rowsFor[s.Sblm:getID()] = { sleepers = true }
rowsFor[s.Slate:getID()] = { sleepers = true }
rowsFor[s.Swhm:getID()] = { raisers = true }
for _, m in ipairs({ s.Srdm, s.Spld, s.Snin, s.Swar }) do
    rowsFor[m:getID()] = {}
end

check(names(A.role(boss, 'sleepers')):find('Srdm', 1, true) ~= nil and #A.ruleGaps(boss) == 0, '(no checker yet: a Red Mage that knows Sleep is a sleeper; no rule gaps said)')
A.roleChecker = function(member, role)
    local rows = rowsFor[member:getID()]
    if rows == nil then
        return nil
    end

    return rows[role] == true
end

A.readRolesAgain(s.Sblm)
clock = clock + 1
A.tick(clock)
check(names(A.role(boss, 'sleepers')):find('Srdm', 1, true) == nil and names(A.role(boss, 'sleepers')):find('Sblm', 1, true) ~= nil and
    s.Srdm.vars.ALLY_TURN_SLEEP == 0 and s.Srdm.vars.TAC == 'alliance' and s.Sblm.vars.TAC == 'alliance',
    'a Red Mage whose Rule Set has no sleep row is no sleeper: no turn; the Black Mage with one is (2026-12-16: no sleepadds tactic)')
local gaps = table.concat(A.ruleGaps(boss), ' / ')
check(gaps == 'nobody has a Stun rule', '(fix 11) a Red Mage on its own set that can sleep but is named for no role is not told it lacks a row: ' .. gaps)
A.record(boss).plan.roles.sleepers = { 'srdm', 'sblm' }
gaps = table.concat(A.ruleGaps(boss), ' / ')
check(gaps == 'Srdm (RDM) has no sleep rule / nobody has a Stun rule', 'named a sleeper, it is: the check says what the rules lack, one short line each: ' .. gaps)
s.Srdm.vars.SQUAD_RS_STOCK = 1
gaps = table.concat(A.ruleGaps(boss), ' / ')
check(gaps == 'Srdm (RDM) has no sleep rule / nobody has a Stun rule', 'named, also on its Stock set: ' .. gaps)
A.record(boss).plan.roles.sleepers = nil
gaps = table.concat(A.ruleGaps(boss), ' / ')
check(gaps == 'nobody has a Stun rule', 'a member on its Stock set is not told it lacks a row it can cast (the Stock set is the default): ' .. gaps)
s.Srdm.vars.SQUAD_RS_STOCK = nil
rowsFor[s.Srdm:getID()] = { sleepers = true, stunners = true }
A.readRolesAgain(s.Srdm)
clock = clock + 1
A.tick(clock)
check(#A.ruleGaps(boss) == 0 and s.Srdm.vars.ALLY_TURN_SLEEP ~= 0, 'its rules got the rows: a sleeper again, nothing to say')
A.roleChecker = nil

-- A.reset(controller, members, true): what they do is reset, where they stand is left alone
A.setCall(boss, { s.Swar }, 'to', 'wall')
A.setCall(boss, { s.Swar }, 'kite', { mob = 17000009, route = 'loop', taken = true })
A.setCall(boss, { s.Swar }, 'hold', { melee = true })
A.setCall(boss, { s.Swar }, 'support', 1)
A.setTactic(boss, { s.Swar }, 'air', true)
A.setKill(boss, fafnir)
fired = {}
A.reset(boss, { s.Swar }, true)
check(A.call(s.Swar, 'hold') == nil and A.call(s.Swar, 'support') == nil and A.tacticsOf(s.Swar).air == true and s.Swar.vars.ALLY_GATES == 8,
    '(fix 6) reset, actions only: its hold and its support end; its tactic is a switch and stays')
A.reset(boss, { s.Swar }, 'tactics')
check(A.tacticsOf(s.Swar).air == nil and A.call(s.Swar, 'to') == 'wall', '(fix 6) "reset tactics": the tactic ends, nothing else')
check(A.call(s.Swar, 'to') == 'wall' and A.call(s.Swar, 'kite') ~= nil and #A.kill(boss) == 1, 'its position call and its kiting stand; the kill order is everyone\'s')
check(count('calls') == 2 and count('reset') == 2 and fired[#fired].detail == 'actions', 'one calls event per call that ended, and the reset event says "actions"')
A.setCall(boss, { s.Sblm }, 'away', 15)
A.reset(boss, nil, true)
check(#A.kill(boss) == 0 and A.call(s.Sblm, 'away') == 15 and A.call(s.Swar, 'to') == 'wall', 'for everyone: the kill order ends too, the positions stand')
fired = {}
A.reset(boss)
check(next(A.callsOf(s.Swar)) == nil and next(A.callsOf(s.Sblm)) == nil and count('reset') == 1 and fired[#fired].detail == nil,
    'A.reset as before: every call ends, the positions and kiting too')

-- the main tank is the first tank that stands; a fallen one keeps its place for when it is up again
check(names(A.role(boss, 'tanks')) == 'Spld Snin' and A.mainTank(boss) == s.Spld and s.Spld.vars.ALLY_TANK == 1 and s.Snin.vars.ALLY_TANK == 2,
    '(the Paladin is the main tank, the Ninja ticked Tank the off tank)')
s.Spld.alive = false
clock = clock + 1
A.tick(clock)
A.setCall(boss, { s.Swar }, 'hold2hr', true)
A.reset(boss)
check(A.mainTank(boss) == s.Snin and s.Spld.vars.ALLY_TANK == 1 and s.Snin.vars.ALLY_TANK == 2, 'the main tank is down: the next one is the main tank, and both keep their places (the engine takes the lowest alive)')
shown = table.concat(A.status(boss), '\n')
check(shown:find('Spld PLD: main tank, down', 1, true) ~= nil and shown:find('Snin NIN: off tank 2, main tank now', 1, true) ~= nil, 'status says who is tanking')
s.Spld.alive = true
s.Spld.effects = { [xi.effect.WEAKNESS] = true }
shown = table.concat(A.status(boss), '\n')
check(A.mainTank(boss) == s.Snin and shown:find('Spld PLD: main tank, weak', 1, true) ~= nil and shown:find('Snin NIN: off tank 2, main tank now', 1, true) ~= nil,
    'raised and weakened: the backup stays the main tank until the weakness ends')
-- (review C1; 2026-12-16 no "sleep adds" call any more) a bare "reset" ends "keep asleep <t>"
A.setCall(boss, { s.Srdm }, 'keepasleep', 17000001)
A.reset(boss, { s.Sblm, s.Srdm }, true)
check(A.call(s.Srdm, 'keepasleep') == nil, '(review C1) bare "reset": "keep asleep <t>" ends')

s.Spld.effects = nil
shown = table.concat(A.status(boss), '\n')
check(A.mainTank(boss) == s.Spld and shown:find('Spld PLD: main tank', 1, true) ~= nil and shown:find('Snin NIN: off tank 2', 1, true) ~= nil and
    shown:find('main tank now', 1, true) == nil, 'up again: the first of the order is the main tank again')
A.end_(boss)
check(s.Sblm.vars.ALLY_SLEEP == 1 and s.Sblm.vars.ALLY_PARTY == 0, 'the alliance ended: the party left has a sleeper, so its safety stays 1 (the party numbers are gone)')
check(s.Sblm.vars.ALLY_TACTICS == 0 and tac(s.Sblm) == '' and tac(s.Spld) == '', 'the alliance ended: no built-in tactic is on')
A.roleChecker = function()
    return false
end
check(#A.ruleGaps(boss) == 0, 'no rule gaps said outside a formed alliance')
A.roleChecker = nil

-- a single party: no built-in tactic, never alliance (2026-12-16: and no sleepadds; the sleep safety is plans' and a sleeper's)
A.records, A.index, A.cache = {}, {}, {}
for _, m in pairs(s) do
    m.vars = {}
end

local solo1 = party(boss, s.Sblm, s.Swhm)
A.cache = {}
check(tac(s.Sblm) == '' and tac(s.Swhm) == '' and next(s.Sblm.vars) == nil, 'a single party: no built-in tactic, nothing written')
A.setCall(boss, { s.Sblm }, 'keepasleep', 17000001)
check(s.Sblm.vars.TAC == '' and s.Sblm.vars.ALLY_SLEEP == 17000001 and tac(s.Swhm) == '' and s.Sblm.vars.ALLY_PARTY == 0,
    'a single party: "keep asleep <t>" names that monster, and turns no tactic on')
A.clearCall(boss, { s.Sblm }, 'keepasleep')
A.clearCall(boss, { s.Sblm }, 'keepasleep')
check(s.Sblm.vars.TAC == '' and s.Sblm.vars.ALLY_SLEEP == 1, 'a single party: "keep asleep" ended, the safety again (the Black Mage sleeps)')
clock = clock + 1
A.tick(clock, { boss })
check(s.Swhm.vars.ALLY_SLEEP == 1, 'the White Mage the call never reached has it too at the next sweep')
A.tacticWriter = nil

-- (fix 4, item 1) one line for many members told the same thing at the same moment: grouped by reason, said once when no
-- name came for a second, the names cut after A.NAMES_SHOWN
local function noticeTest()
    local host = character(90, 'Noticer', WAR, false)
    host.told = {}
    for i = 1, 12 do
        A.notice(host, 'outside:full', '[Squad] Waiting outside (no room): %s.', string.format('Bot%02d', i))
    end

    A.notice(host, 'outside:begun', '[Squad] Waiting outside (begun): %s.', 'Late')
    A.notice(host, 'outside:full', '[Squad] Waiting outside (no room): %s.', 'Bot01')
    A.tick(clock)
    check(#host.told == 0, 'nothing is said while names still come in this second')
    clock = clock + 1
    A.tick(clock)
    table.sort(host.told)
    check(#host.told == 2, 'one line per reason: ' .. table.concat(host.told, ' / '))
    check(host.told[2] == '[Squad] Waiting outside (no room): Bot01, Bot02, Bot03, Bot04, Bot05, Bot06, Bot07, Bot08 and 4 more.',
        'twelve names in one line, cut with "and n more", each name once: ' .. tostring(host.told[2]))
    check(host.told[1] == '[Squad] Waiting outside (begun): Late.', 'one name alone: ' .. tostring(host.told[1]))
    clock = clock + 1
    A.tick(clock)
    check(#host.told == 2 and next(A.notices) == nil, 'said once, then forgotten')
    check(A.nameList({ 'A', 'B' }) == 'A, B', 'A.nameList: a short list as it is')

    -- (fix 5, item 2) a battlefield's parties ask in turn, 4 s apart: with quiet = 5 the names of pt2 and pt3 make one line
    host.told = {}
    A.notice(host, 'outside:full', '[Squad] Waiting outside (no room): %s.', 'Ptwo', { quiet = 5 })
    clock = clock + 4
    A.tick(clock)
    check(#host.told == 0, '(fix 5) quiet 5: nothing said 4 s after the first name')
    A.notice(host, 'outside:full', '[Squad] Waiting outside (no room): %s.', 'Pthree', { quiet = 5 })
    clock = clock + 4
    A.tick(clock)
    check(#host.told == 0, '(fix 5) the next party\'s name 4 s later keeps the line open')
    clock = clock + 1
    A.tick(clock)
    check(#host.told == 1 and host.told[1] == '[Squad] Waiting outside (no room): Ptwo, Pthree.', '(fix 5) one line for both parties: ' .. tostring(host.told[1]))

    -- (fix 5, item 3) a line for one that reads as before, and its own wording for many
    host.told = {}
    local one, many = '[Recruit] %s plays at your level (60) while it is with you.', '[Recruit] %s play at your level (60) while they are with you.'
    A.notice(host, 'cap:60', one, 'Solo', { many = many })
    clock = clock + 1
    A.tick(clock)
    check(host.told[1] == '[Recruit] Solo plays at your level (60) while it is with you.', '(fix 5) one name: the line for one: ' .. tostring(host.told[1]))
    A.notice(host, 'cap:60', one, 'Koten', { many = many })
    A.notice(host, 'cap:60', one, 'Mira', { many = many })
    clock = clock + 1
    A.tick(clock)
    check(host.told[2] == '[Recruit] Koten, Mira play at your level (60) while they are with you.', '(fix 5) two names: the line for many: ' .. tostring(host.told[2]))
    world[90] = nil
end

noticeTest()

-- (fix 4, item 6) a bot of the visitor's party that went its own way while she was away: the alliance's numbers written on it by
-- her record are zeroed, though her record has no tick of its own while she is away
local function awayWrittenTest()

-- (fix 5, item 6) she logged out of his formed alliance and came back into a party of her own: her record (only what it
-- wrote while she stood in his alliance) ticks no more, but her members read zeros at once
local function backHomeTest()
    local guest = character(82, 'Backa', WAR, false)
    local g1 = character(21000821, 'Bone', BLM, true)
    party(guest, g1)
    A.cache = {}
    local c = A.ensure(guest)
    c.wrote[g1.id] = 80 -- (written in Hosta's alliance, as roles by job for a visitor)
    g1.vars.ALLY_TURN_SLEEP, g1.vars.ALLY_SLEEP, g1.vars.ALLIANCE_SEEN = 2, 1, 1
    clock = clock + 1
    A.tick(clock)
    check(g1.vars.ALLY_TURN_SLEEP == 0 and g1.vars.ALLY_SLEEP == 0 and next(c.wrote) == nil,
        '(fix 5) back in a plain party of her own: her members read zeros')
    check(A.tacticsOf(g1).sleepadds == nil, '(fix 5) and no built-in sleepadds (gone 2026-12-16)')
end

backHomeTest()
    local host = character(80, 'Hosta', WAR, false)
    local guest = character(81, 'Guesta', WAR, false)
    local h1 = character(21000801, 'Hone', PLD, true)
    local h2 = character(21000802, 'Htwo', WHM, true)
    local h3 = character(21000803, 'Hthree', BLM, true)
    local g1 = character(21000811, 'Gone', WAR, true)
    local hp1 = party(host, h1)
    local hp2 = party(h2, h3)
    local gp = party(guest, g1)
    ally(hp1, hp2, gp)
    A.cache = {}
    A.register(host, h1, 1)
    A.register(host, h2, 2)
    A.register(host, h3, 2)
    A.setFormed(host)
    A.setCall(guest, { g1 }, 'hold', true) -- (she set something: her record writes on her bot)
    check(g1.vars.ALLY_PARTY == 3 and A.record(guest).wrote[g1.id] == host.id, 'her bot carries the alliance\'s pt3, written by her record')
    world[guest.id] = nil -- (she is away)
    for i, member in ipairs(gp.members) do
        if member == guest then
            table.remove(gp.members, i)
        end
    end

    clock = clock + 1
    A.tick(clock)
    check(g1.vars.ALLY_PARTY == 3, 'while it waits in the alliance for her, it keeps its numbers')
    -- it goes its own way: out of the party and the alliance
    gp.members = {}
    g1.party = nil
    A.cache = {}
    clock = clock + 1
    A.tick(clock)
    check(g1.vars.ALLY_PARTY == 0 and g1.vars.ALLY_GATES == 0 and A.record(guest).wrote[g1.id] == nil, 'once it is out of that alliance it reads zeros, her away')
    world[guest.id] = guest
    A.end_(host)
    check(h1.vars.ALLY_SEEN == nil and h2.vars.ALLY_PARTY == 0, '(fix 6) the alliance ended: its members read ALLY_PARTY 0, and no ALLY_SEEN is written')
    -- (fix 10) the record is still in use after the breakup (a party role is named): its ticks wrote ALLY_SEEN 1 again
    A.setRole(host, 'melee', { 'Hone' })
    for _ = 1, 3 do
        clock = clock + 1
        A.tick(clock)
    end

    local lit = {}
    for _, member in ipairs({ h1, h2, h3 }) do
        for var, value in pairs(member.vars) do
            if var:find('^ALLY_') and value ~= 0 then
                lit[#lit + 1] = string.format('%s %s=%s', member.name, var, tostring(value))
            end
        end
    end

    check(#lit == 0 and A.record(host) ~= nil and h1.vars.SQUAD_ROLE == 2,
        string.format('(fix 10) after a breakup, with a party role named and the tick running: no ALLY_* var is left set (%s)', table.concat(lit, ', ')))
    -- a relog: a new character object with no local vars; its named party role is written on it again
    h1.vars = {}
    clock = clock + 1
    A.tick(clock)
    check(h1.vars.SQUAD_ROLE == 2 and h1.vars.ALLIANCE_SEEN == 1, '(fix 10) a member with only a party role named gets it back after a relog')
    local litAgain = {}
    for var, value in pairs(h1.vars) do
        if var:find('^ALLY_') and value ~= 0 then
            litAgain[#litAgain + 1] = var
        end
    end

    check(#litAgain == 0, string.format('(fix 10) and no ALLY_* var is set on it (%s)', table.concat(litAgain, ', ')))
end

awayWrittenTest()

io.write(string.format('test_alliance_state: %d passed, %d failed\n', passed, failed))
if failed > 0 then
    error('test_alliance_state failed')
end
