-----------------------------------
-- Run from the server root with LuaJIT, optionally passing the path to crowds_field.lua.
-- Drive the field party's actual timers. All entities and the clock are local to this fixture.
-----------------------------------
local source = arg[1] or 'modules/custom/lua/crowds_field.lua'
local checks, failures = 0, 0
local zoneId = 147 -- Beadeaux
local time, timer, zone, field, party, members, primary, alternate, owner, visitor
local function check(value, message)
    checks = checks + 1
    if not value then
        failures = failures + 1
        print(string.format('FAIL: %s', message))
    end
end

local function noop()
end

local function entity(id, x)
    local e = { id = id, pos = { x = x, y = 0, z = 0 }, tags = 0, alive = true, level = 32 }
    function e:getID()
        return self.id
    end

    function e:getZoneID()
        return zoneId
    end

    function e:getName()
        return 'Fixture'
    end

    function e:getPos()
        return self.pos
    end

    function e:isAlive()
        return self.alive
    end

    function e:isEngaged()
        return self.engaged
    end

    function e:getTarget()
        return self.target
    end

    function e:getMainLvl()
        return self.level
    end

    function e:getAllegiance()
        return 0
    end

    function e:isNM()
        return false
    end

    function e:getNotorietyList()
        return self.foes or {}
    end

    function e:hasClaim(mob)
        return mob.claim == self.id
    end

    function e:addEnmity(target)
        self.tags = self.tags + 1
        self.target = target
    end

    function e:clearEnmityForEntity(target)
        self.cleared = target
        if self.target == target then
            self.target = nil
        end
    end

    e.printToPlayer = noop
    return e
end

local function reset()
    time, timer = 1000, nil
    os.time = function() return time end
    math.random = function(low) return low or 0.5 end
    xi =
    {
        zone = { GM_HOME = 1 }, objType = { MOB = 2 }, mobMod = {}, roamFlag = {}, mod = {},
        crowds = { realPlayers = function(z) return z.humans end },
        v2 = { party = { campInfo = function(p) return p.spot end } },
    }

    owner, visitor = entity(1, -500), entity(2, -400)
    primary, alternate = entity(10, 0), entity(11, 250)
    members = {}
    zone = { humans = { visitor, owner }, mobs = { primary, alternate } }
    function zone:getID()
        return zoneId
    end

    function zone:getMobs()
        return self.mobs
    end

    function zone:isNavigablePoint()
        return true
    end

    function zone:insertDynamicEntity(opts)
        local e = entity(100 + #members, opts.x)
        members[#members + 1] = e
        e.pos.z = opts.z
        e.setSpawn, e.setMobMod, e.setRoamFlags, e.spawn, e.setAllegiance = noop, noop, noop, noop, noop
        e.setBaseSpeed, e.setMagicCastingEnabled, e.setMobAbilityEnabled = noop, noop, noop
        e.addMod, e.updateHealth, e.setHP, e.setAnimation, e.addListener = noop, noop, noop, noop, noop
        function e:addListener(event, _, cb)
            if event == 'DEATH' then
                self.die = cb
            end
        end

        function e:getTP()
            return 0
        end

        function e:getMaxHP()
            return 100
        end

        function e:getMaxMP()
            return 0
        end

        function e:pathTo(x, y, z)
            self.goal = { x = x, y = y, z = z }
        end

        function e:clearPath()
            self.goal = nil
        end

        function e:timer(ms, callback)
            if ms == 2500 then
                self.join = callback
            elseif self == members[1] or (party and self.id == party.leader.id) then
                timer = callback
            end
        end

        return e
    end

    GetMobByID = function(id)
        if id == primary.id then return primary end
        if id == alternate.id then return alternate end
        return members[id - 99]
    end

    GetZone = function() return zone end
    DisallowRespawn = noop
    field = dofile(source)
    field.setup({
        cfg = { field = true, enabled = true }, data = { field = { [zoneId] = true } },
        pickWeighted = function() return 1 end, makeLook = noop,
        makeName = function() return 'Member' end,
        dist2 = function(x, z, xx, zz) return (x - xx) ^ 2 + (z - zz) ^ 2 end,
    })

    assert(field.ensure(zone, true) == 1, 'fixture did not make a field party')
    party = field.parties[zoneId].list[1]
    owner.pos = party.camp
end

local function tick(arrive)
    if arrive then
        for _, member in ipairs(members) do
            member.pos = member.goal or member.pos
        end
    end

    local run = assert(timer, 'field brain failed to schedule its next tick')
    timer = nil
    time = time + 2
    run()
end

reset()
owner.foes = { primary }
tick()
check(party.state == 'pull', 'a spectator with unclaimed aggro is not camping')
tick(true)
check(primary.tags == 1, 'the spectator still sees a normal pull')

reset()
owner.spot = { x = party.camp.x, z = 0, zone = zoneId, paused = true }
tick()
check(party.camp.x > 180 and not party.pullingId, 'a second human sets a V2 camp before Start')
check(members[1].goal and members[1].goal.x > 180, 'the group walks away')
tick()
check(party.state == 'rest' and not party.pullingId, 'no pulls while walking')
tick(true)
check(party.pullingId == alternate.id, 'timers continue and pull at the new camp')

reset()
xi.squad, xi.v2 = xi.v2.party, nil
owner.spot = { x = party.camp.x, z = 0, zone = zoneId }
tick()
check(party.camp.x > 180, 'classic camp works without V2')

reset()
owner.spot = { x = party.camp.x, z = 0, zone = zoneId + 1 }
visitor.spot = { x = party.camp.x, z = 0, zone = zoneId }
tick()
check(party.state == 'pull', 'a stale zone and a faraway owner do not reserve the camp')
owner.engaged = true
tick(true)
check(primary.tags == 0 and party.camp.x > 180, 'combat cancels an untagged pull even in range')

reset()
owner.engaged = true
owner.pos = { x = party.camp.x - 50, z = party.camp.z }
tick()
check(party.camp.x > 180, 'solo combat at exactly 50 yalms')

reset()
owner.engaged = true
owner.pos = { x = party.camp.x - 51, z = party.camp.z }
tick()
check(party.state == 'pull', 'combat farther away does not move the camp')

reset()
owner.foes, primary.claim = { primary }, owner.id
tick()
check(party.camp.x > 180, 'a ranged or magic claim without autoattack')

reset()
primary.claim = owner.id
tick()
check(not party.pullingId, 'do not pick a claimed monster even before it engages')

reset()
tick()
primary.claim = owner.id
tick(true)
check(not party.pullingId and primary.tags == 0, 'a real claim outruns the final tag')

reset()
tick()
primary.target = owner
tick(true)
check(not party.pullingId and primary.tags == 0, 'mob aggro changes on the last approach tick')

reset()
tick()
tick(true)
local puller = primary.target
primary.claim = owner.id
tick(true)
check(primary.tags == 1 and primary.cleared == puller and party.state == 'rest', 'a returning pull yields only its own hate')

reset()
tick()
tick(true)
owner.engaged = true
tick(true)
check(party.state == 'fight' and primary.tags == 2, 'finish an already tagged mob')
owner.engaged, primary.alive = false, false
tick()
tick()
check(party.camp.x > 180 and timer, 'remember a short player fight until the party can move')
primary.alive, primary.target = true, nil
owner.pos = visitor.pos
zone.mobs = { primary }
field.removeAll(zoneId)
check(field.ensure(zone, true) == 0, 'another party cannot immediately take the old spot')
time = time + 181
check(field.ensure(zone, true) == 1, 'a vacated spot reopens')

reset()
owner.engaged, alternate.level = true, 70
tick()
check(party.over and field.parties[zoneId].nextAt > time, 'no suitable alternate uses normal leave and respawn')

reset()
owner.engaged = true
tick()
time = time + 61
tick()
check(party.over and field.parties[zoneId].nextAt > time, 'unreachable camp uses the same fallback')

-- Run the normal pull through first hate and the delayed melee assist.
local function pull()
    reset()
    tick()
    tick(true)
    tick(true)
    assert(party.state == 'fight' and members[1].target == primary)
end

local function afterAssist()
    tick()
    for _, m in ipairs(members) do
        if m.alive and m.join then
            m.join()
            m.join = nil
        end
    end

    tick()
end

pull()
afterAssist()
check(members[5].target == primary and members[6].target == primary, 'both melee assist the tank')
check(not members[2].target, 'the healer does not enter melee')
local tags = members[5].tags
tick()
check(members[5].tags == tags, 'a fighting member does not get repeat hate')
members[5].target = nil
afterAssist()
check(members[5].target == primary, 'a lost attack is retried during the fight')

pull()
members[1].alive = false
members[1].die()
afterAssist()
check(not party.over and members[5].target == primary and members[6].target == primary, 'the new leader still sends the other melee in')

pull()
primary.claim = owner.id
afterAssist()
check(not members[5].target and not members[6].target, 'no delayed attack after a player claims the target')
check(members[1].cleared == primary and primary.cleared ~= owner, 'only field party enmity is removed')
check(party.state ~= 'fight' and party.kills == 0 and not party.targetId, 'yielding a claim does not award a kill')

pull()
afterAssist()
primary.claim = visitor.id
tick()
check(not members[5].target and not members[6].target and members[1].cleared == primary, 'a later player claim ends active melee')
check(primary.claim == visitor.id and primary.cleared ~= visitor, 'the player keeps the claim')

print(string.format('Field parties: %d checks, %d failures', checks, failures))
assert(failures == 0, 'field party regression')
