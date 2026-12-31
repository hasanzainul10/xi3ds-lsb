-----------------------------------
-- Where a member stands in a fight (2026-12-17, the owner: one concept for everybody), for a player who uses plans. Published as
-- xi.alliance.stand; bots.lua asks it in a member's turn.
--
-- What a member does at this moment decides, not its job nor a role tick:
--   tank    the active tank: the first that stands of the Tanks order, or the one a tank swap named (alliance.lua A.mainTank). While
--           the player holds the monster himself he is it, and no member is (S.byPlayer)
--   melee   everybody else whose Range is Melee, whether it hits or not (Attack)
--   back    everybody with another Range
-- Three questions, each a choice of its own: how far (Range), in which direction of the monster (Position: any, behind, side,
-- front), how far apart (Ranged spacing). The rows of the plan's Defaults: "tankpos front | <mark>", "meleepos <v>", "rangedpos
-- <v>", "spacing <yalms>", each also for a party, a role or a name, in a tactic, or as an order. A member has no Position of its own
-- beside them ("koten meleepos side" is the row for one person). The active tank goes by its own row alone.
--
-- Nobody dances: a member that has its place keeps it while the monster turns a little or for a moment, and walks again only
-- when it has stood clearly on the wrong side for some seconds (S.WRONG) and the monster's front has come to rest (S.REST). It
-- walks round the monster, past its front only when there is no ground the other way. One that casts stands still. When a
-- direction is full those up close stand in a second row, then further round, in front last of all. With no room in that
-- direction (a wall, a ledge, no sight of the monster) it stands as with "any".
-- Directions are told from where the monster looks: at the one it attacks. Distances are the Range, counted
-- from the edge of a large monster (its hitbox), not from its middle: a dragon is stood beside, not inside.
-----------------------------------
xi = xi or {}
-- (alliances switched off: alliance.lua set nothing up, and this file loads nothing)
if rawget(xi, 'alliance') == nil then
    return {}
end

local A = xi.alliance
local S = type(A.stand) == 'table' and A.stand or {}

local partyOk, partyPlay = pcall(require, 'modules/custom/lua/bots_party')
if not partyOk or type(partyPlay) ~= 'table' then
    partyPlay = nil
end

local TURN  = 2 * math.pi
S.POS       = { [1] = 'behind', [5] = 'front', [6] = 'side', [7] = 'any' } -- "position <v>" of a tactic or an order (2 ta, 3 withyou, 4 tank are places of their own)
S.CENTRE    = { behind = { math.pi }, side = { math.pi / 2, 3 * math.pi / 2 }, front = { 0 } } -- from the monster's front
S.ARC       =                                          -- the places of a direction lie this far on both sides of its middle
{
    melee = { behind = math.rad(55), side = math.rad(32), front = math.rad(45) },
    back  = { behind = math.rad(45), side = math.rad(32), front = math.rad(45) },
}
S.FRONT_CONE = math.rad(50)                            -- this far on both sides of where it looks is "in front": the last place to stand
S.LOOSE     = math.rad(8)                              -- one that has its place keeps it this much further out
S.WRONG     = { melee = 3, back = 4 }                  -- seconds on the wrong side before it walks round
S.AGAIN     = 8                                        -- and seconds after such a walk before the next one
S.REST      = 2                                        -- seconds the monster's front must have been at rest for that
S.FRONT_OFF = math.rad(25)                             -- a turn of more than this is a new front
S.MOVED     = 1.5                                      -- yalms: the monster moved (it is being fought where it goes: nobody walks round)
S.STEP      = math.rad(45)                             -- round the monster in steps of this
S.GAP       = 1.3                                      -- yalms between any two (bots.cpp lets nobody stand closer than 1.25)
S.NEAR      = { melee = 1, back = 1.2 }                -- yalms from its place, standing still: it is there
S.CROWDED   = 0.6                                      -- of the spacing: closer than this is too close
S.TOGETHER  = 2.6                                      -- yalms from the next one: close together enough (spacing 0)
S.GATHERED  = 3.2                                      -- yalms from the tank: gathered on it
S.CLAIM     = 5                                        -- seconds a place is kept for one that does not ask any more
S.NO_ROOM   = 20                                       -- seconds it stands as with "any" when there is no room
S.PROBES    = 16                                       -- places looked at for room, at most, each time it needs one
S.TRIES     = 4                                        -- places refused, one after the other, before it stands as with "any"
S.LONGEST   = 15                                       -- seconds for the way to a place
S.SPELL     = 26                                       -- yalms from the edge of the monster: what a spell reaches (gambits_reach.h SquadSpellRange)
S.SHOT      = 25                                       -- yalms from its middle: what a shot reaches
S.MARK      = { at = 1.5, off = 3, lead = 6, wait = 6, giveUp = 60, again = 40, fails = 3, tries = 2, away = 10 } -- the tank's mark: yalms, seconds, times
S.SWAP      = { beside = 2.5, most = 12, take = 6 }    -- a tank swap: yalms beside the old tank, the longest the new one may take (s), and how long it waits there for the hate
S.MOMENT    = 3                                        -- seconds: a member that was not the active tank for longer begins anew
S.HELD      = 3                                        -- seconds the monster must be on somebody before that counts as holding it
S.KEEP      = 60                                       -- seconds a monster nobody asks about is remembered

S.seconds = S.seconds or {} -- [player id] = { at, tank, back }: worked out once a second for all the members of a player
S.mobs    = S.mobs or {}    -- [player id .. monster id] = what the monster does (S.watch)
S.held    = S.held or {}    -- [player id] = who holds the player's monster (S.byPlayer)
S.given   = S.given or {}   -- [player id] = { id, at }: the member a tank swap gave the monster to (S.handOver)
S.swaps   = S.swaps or {}   -- [player id] = { new, old, mob, at }: a tank swap whose new tank is on its way

-- an angle from 0 to a full turn; the shortest way between two, -pi to pi
local function norm(a)
    return a % TURN
end

local function turned(a)
    return (a + math.pi) % TURN - math.pi
end

local function apart(a, b)
    return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
end

-- the value a row, a tactic or an order gives this member now
S.value = function(bot, leader, key)
    return A.calls.planValue(bot, leader, key)
end

-----------------------------------
-- Which of the three it is
-----------------------------------
-- (2026-12-17, the owner: the player may tank himself) does the player hold the monster he fights? Then he is the active tank, and every
-- member goes by the Melee or Ranged position. He is it once the monster has been on him for S.HELD seconds (at once when he has the role
-- Tank and nobody of the Tanks order has it), and stays it when it looks elsewhere for a moment or runs loose. A member of the Tanks order
-- is it again when it had the monster for S.HELD seconds (its own rules took it), when a tank swap gave it to it (S.handOver), and
-- when the player falls or fights another monster. After a swap only a player with the role Tank gets it back, by holding it.
-- -> true, or false and the member of the Tanks order that took it from him (nil: alliance.lua A.mainTank decides)
S.byPlayer = function(leader)
    local id, now = leader:getID(), GetSystemTime()
    local mob = leader:isAlive() and leader:isEngaged() and leader:getTarget() or nil
    if mob == nil or not mob:isAlive() or mob:getObjType() ~= xi.objType.MOB then
        S.held[id] = nil
        return false
    end

    local h = S.held[id]
    -- (a fight ends when he puts his weapon away, and when nobody asked for a while: the same monster again is a new fight)
    if h == nil or h.mob ~= mob:getID() or now - h.seen > S.CLAIM then
        h = { mob = mob:getID() }
        S.held[id] = h
    end

    h.seen = now

    local hated = mob:getTarget()
    local on = hated ~= nil and hated:getID() or 0
    if on ~= h.on then
        h.on, h.since = on, now
    end

    local okJ, J = pcall(require, 'modules/custom/lua/squad_jobs')
    local ticked = okJ and type(J) == 'table' and type(J.inRole) == 'function' and J.inRole(leader, A.PARTY_ROLES.tanks)
    h.ticked = ticked
    local long = now - h.since >= S.HELD
    local byTank = on ~= id and hated ~= nil and A.hasRole(hated, 'tanks')
    local given = S.givenTo(leader, mob)
    if byTank and long and (given == nil or given == on) then
        h.player, h.member, h.had = false, on, true
    elseif h.told and not (ticked and h.had) then
        h.player = false -- (a member was told to take it)
    elseif on == id and (long or (ticked and not h.told)) then
        h.player, h.member = true, nil
    elseif ticked and not byTank and h.member == nil and not h.told then
        h.player = true -- (he is about to take it: nobody has it yet)
    end

    return h.player == true, h.member
end

-- the member a tank swap gave this monster to some seconds ago, or nil. (2026-12-17, soak: until the hate was its own the old tank counted as
-- the active one, and the new one was sent to a place up close)
S.givenTo = function(leader, mob)
    local g = S.given[leader:getID()]
    local member = (g ~= nil and GetSystemTime() - g.at <= S.SWAP.most) and GetPlayerByID(g.id) or nil
    local fights = member ~= nil and member:isAlive() and member:isEngaged() and member:getTarget() or nil
    return (fights ~= nil and fights:getID() == mob:getID()) and g.id or nil
end

-- a tank swap: from now on it is the member's (new), also while the monster still looks at the player or at the old tank
S.handOver = function(leader, new)
    S.given[leader:getID()] = new ~= nil and { id = new:getID(), at = GetSystemTime() } or nil
    for _, m in pairs(S.mobs) do
        m.tankAt = nil -- (asked again in this second)
    end

    local h = S.held[leader:getID()]
    if h ~= nil then
        h.told, h.had, h.player, h.member = true, nil, false, nil
    end

    S.seconds[leader:getID()] = nil
end

-- main: the active tank; tank: the same for the monster the player fights (mob), 0 while he holds that one himself; back: who stands
-- back on what
S.now = function(leader)
    local id, now = leader:getID(), GetSystemTime()
    local kept = S.seconds[id]
    if kept ~= nil and kept.at == now then
        return kept
    end

    local player, member = S.byPlayer(leader)
    local tank = (member ~= nil and GetPlayerByID(member)) or A.mainTank(leader)
    tank = (member ~= nil and tank ~= nil and not tank:isAlive()) and A.mainTank(leader) or tank
    local mob = S.held[id] ~= nil and S.held[id].mob or 0
    local main = A.mainTank(leader)
    kept = { at = now, mob = mob, main = main ~= nil and main:getID() or 0, tank = (not player and tank ~= nil) and tank:getID() or 0, back = {} }
    S.seconds[id] = kept
    -- (2026-12-17, the owner) the same for the rules of the members (gambits_container.cpp ActiveTank reads these two: the target Main tank, "My
    -- hate below N% of the tank's", "The main tank is not on this monster"), told when the order of the tanks does not say it: the
    -- player himself when he has the role Tank, or the member that took the monster from him. Without the role Tank his tanks
    -- go on taking it off him
    local told = 0
    if player then
        told = S.held[id].ticked and id or 0
    elseif member ~= nil and kept.tank == member then
        told = member
    end

    S.tellEngine(leader, told ~= 0 and mob or 0, told)
    return kept
end

S.tellEngine = function(leader, mob, tank)
    for var, value in pairs({ ALLY_TANK_MOB = mob, ALLY_TANK_ID = tank }) do
        if leader:getLocalVar(var) ~= value then
            leader:setLocalVar(var, value)
        end
    end
end

-- once a second (alliance.lua A.tickRecord), also between the members' turns: the engine is told, or told nothing without plans
S.publish = function(controller)
    local one = (A.all(controller) or {})[1]
    if one ~= nil and xi.bots.planned(one, controller) then
        S.now(controller)
    else
        S.tellEngine(controller, 0, 0)
    end
end

-- the id of the active tank of this monster (0: none). The monster the player fights: S.now. Another one (a second party, an add): the main
-- tank when it fights it, else the first of the Tanks order that does; and one of them that has had it for S.HELD seconds
S.tankOn = function(leader, target)
    local now, mob = S.now(leader), target:getID()
    if mob == now.mob then
        return now.tank
    end

    local m = S.watch(leader, target)
    if m.tankAt == now.at then
        return m.tank
    end

    local hated = target:getTarget()
    local on = hated ~= nil and hated:getID() or 0
    if on ~= m.on then
        m.on, m.onSince = on, now.at
    end

    m.tankAt, m.tank = now.at, 0
    for _, member in ipairs(A.role(leader, 'tanks')) do
        local fights = member:isAlive() and member:isEngaged() and member:getTarget() ~= nil and member:getTarget():getID() == mob
        if fights and (m.tank == 0 or member:getID() == now.main) then
            m.tank = member:getID()
        end
    end

    local given = S.givenTo(leader, target)
    if given ~= nil then
        m.tank = given
    elseif hated ~= nil and on ~= m.tank and now.at - m.onSince >= S.HELD and hated:isAlive() and on ~= leader:getID() and A.hasRole(hated, 'tanks') then
        m.tank = on
    end

    return m.tank
end

-- the active tank of this monster as a character: the player when he tanks it, else a member; nil when there is none
S.activeTank = function(leader, target)
    if target:getID() == S.now(leader).mob and S.byPlayer(leader) then
        return leader
    end

    local id = S.tankOn(leader, target)
    return (id ~= 0 and GetPlayerByID(id)) or A.mainTank(leader)
end

-- -> 'tank', 'melee' or 'back', on this monster. back: its Range is not Melee (bots_party.lua P.stayBack)
S.of = function(bot, leader, back, target)
    if S.tankOn(leader, target) == bot:getID() then
        return 'tank'
    end

    return back and 'back' or 'melee'
end

-- "stand back <n>": the least yalms it keeps, or nil
S.away = function(bot, leader)
    return A.number(S.value(bot, leader, 'away'))
end

-- -> 'any', 'behind', 'side', 'front', or nil for a place of its own kind (with you, behind the tank, your Trick Attack partner)
S.position = function(bot, leader, who)
    local now = S.value(bot, leader, 'pos') -- ("position <v>": a tactic or an order, at whatever Range)
    if now ~= nil then
        return S.POS[now]
    end

    local row = S.value(bot, leader, who == 'melee' and 'meleepos' or 'rangedpos') or (who == 'melee' and 'behind' or 'any')
    return (row == 'any' or S.CENTRE[row] ~= nil) and row or nil
end

S.spacing = function(bot, leader)
    return A.number(S.value(bot, leader, 'spacing')) or 3
end

-----------------------------------
-- The monster: where its front is, and since when it has been at rest
-----------------------------------
S.watch = function(leader, target)
    local now = GetSystemTime()
    local key = string.format('%d:%d', leader:getID(), target:getID())
    local m = S.mobs[key]
    if m ~= nil and m.at == now then
        return m
    end

    local pos, hated = target:getPos(), target:getTarget()
    local front = norm(-(pos.rot / 256) * TURN)
    if hated ~= nil then
        local hp = hated:getPos()
        if (hp.x - pos.x) ^ 2 + (hp.z - pos.z) ^ 2 > 0.01 then
            front = norm(math.atan2(hp.z - pos.z, hp.x - pos.x))
        end
    end

    if m == nil then
        for old, one in pairs(S.mobs) do
            if now - one.at > S.KEEP then
                S.mobs[old] = nil
            end
        end

        -- (places: [member id] = { x, z, a = its angle from the front, side, at, back, party, direction }, the place each has now)
        m = { places = {}, restFront = front, frontAt = now, x = pos.x, z = pos.z, movedAt = now - S.REST }
        S.mobs[key] = m
    end

    if apart(m, pos) > S.MOVED then
        m.x, m.z, m.movedAt = pos.x, pos.z, now
    end

    if math.abs(turned(front - m.restFront)) > S.FRONT_OFF then
        m.restFront, m.frontAt = front, now
    end

    m.at, m.pos, m.front = now, pos, front
    return m
end

-----------------------------------
-- Places
-----------------------------------
-- how far this angle (from the monster's front) is from the middle of the nearest side of that direction
local function offFrom(direction, rel)
    local least = math.pi
    for _, centre in ipairs(S.CENTRE[direction]) do
        least = math.min(least, math.abs(turned(rel - centre)))
    end

    return least
end

-- the way from one angle to another, round the monster: never across its front, but to stand there
local function way(direction, from, to)
    if direction == 'front' or direction == 'any' then
        return turned(to - from)
    end

    return norm(to) - norm(from)
end

-- everybody of the alliance in this area, once a second: { id, x, z, walks, back }
local function crowd(leader)
    local kept = S.now(leader)
    if kept.crowd == nil then
        kept.crowd = {}
        for _, e in pairs(leader:getAlliance() or {}) do
            if e:isAlive() and e:getZoneID() == leader:getZoneID() then
                local pos, id = e:getPos(), e:getID()
                local bot = id ~= leader:getID() and BotIsBot(id)
                kept.crowd[#kept.crowd + 1] = { id = id, x = pos.x, z = pos.z, walks = bot and BotIsMoving(id),
                    back = bot and partyPlay ~= nil and partyPlay.stayBack(e) == true }
            end
        end
    end

    return kept.crowd
end

-- the spots that are taken: the places given in the last seconds, and where everybody else stands
local function taken(leader, m, id, now)
    local out = {}
    for _, e in ipairs(crowd(leader)) do
        local place = m.places[e.id]
        if e.id ~= id and place ~= nil and now - place.at <= S.CLAIM then
            out[#out + 1] = place
        elseif e.id ~= id and not e.walks then
            out[#out + 1] = e
        end
    end

    return out
end

-- the places round the monster in the order this member takes them: { a = angle from its front, r = yalms }. First the direction, row
-- by row (rows: yalms from its middle), the nearest on the way round; then outward from it; in front of the monster last of all (a
-- member that stands back never: it stands as with "any" then). side: the side the others of its party took; together: the angle they
-- stand at with spacing 0
S.places = function(direction, rel, rows, gap, who, side, together)
    local out = {}
    local arc = direction == 'any' and math.pi or S.ARC[who][direction]
    for n, r in ipairs(rows) do
        local step = 2 * math.asin(math.min(1, math.max(gap, S.GAP) / (2 * math.max(r, 0.5))))
        local centres = direction == 'any' and { rel } or S.CENTRE[direction]
        local most = math.floor(math.pi / #centres / step)
        for at, centre in ipairs(centres) do
            for k = -most, most do
                local a = norm(centre + k * step)
                local off = math.abs(k * step)
                local inFront = direction ~= 'front' and direction ~= 'any' and math.abs(turned(a)) < S.FRONT_CONE
                local cost = math.abs(way(direction, rel, a)) + off * 0.01
                if together ~= nil then
                    cost = math.abs(turned(a - together)) * 20 + n * 0.1
                end

                if off <= arc then
                    cost = cost + n * 100 + ((side ~= nil and side ~= at) and 400 or 0)
                else
                    cost = 1000 + (off - arc) * 30 + n * 5 + cost * 0.1
                end

                if not inFront or who == 'melee' then
                    out[#out + 1] = { a = a, r = r, side = at, cost = cost + (inFront and 1000 or 0) }
                end
            end
        end
    end

    table.sort(out, function(p, q)
        return p.cost < q.cost
    end)

    return out
end

local function spotAt(m, angle, r, y)
    return { x = m.pos.x + math.cos(angle) * r, y = y, z = m.pos.z + math.sin(angle) * r }
end

-- the ground at that spot, or nil. An area without a walking map: the spot itself
local function groundAt(bot, spot)
    local zone = bot:getZone()
    if zone == nil or type(zone.findClosestNavPoint) ~= 'function' then
        return spot
    end

    local ground = A.marks.snap(zone, spot)
    return ground ~= nil and apart(ground, spot) <= 1.5 and ground or nil
end

-- can it stand there: ground near that spot, a way to it, and the monster in sight. -> the ground, or nil
S.room = function(bot, m, spot)
    local zone, ground = bot:getZone(), groundAt(bot, spot)
    if ground == nil or zone == nil or type(zone.canReach) ~= 'function' then
        return ground
    end

    local okR, reach = pcall(zone.canReach, zone, bot:getPos(), ground)
    if not okR or not reach then
        return nil
    end

    if type(zone.lineOfSight) == 'function' then
        local okS, sight = pcall(zone.lineOfSight, zone, ground, m.pos)
        if okS and not sight then
            return nil
        end
    end

    return ground
end

-- which way round it goes: the one that does not pass the front when there is ground all along, else the other one, else straight (its
-- route finds the way). -> the angle to walk, with its sign; 0 for straight
S.round = function(bot, m, direction, rel, d, place)
    local first = way(direction, rel, place.a)
    if math.abs(first) <= S.STEP * 1.2 then
        return 0
    end

    local other = first > 0 and first - TURN or first + TURN
    for _, turn in ipairs({ first, other }) do
        local wide, clear = math.max(place.r, math.min(d, place.r + 4)), true
        for n = 1, math.floor(math.abs(turn) / S.STEP) do
            local a = m.front + rel + (turn > 0 and S.STEP or -S.STEP) * n
            clear = clear and groundAt(bot, spotAt(m, a, wide, m.pos.y)) ~= nil
        end

        if clear then
            return turn
        end
    end

    return 0
end

-- a free place with room, the first in the order of S.places; nil when there is none. s: the member's own state (the spots that were
-- refused)
S.choose = function(bot, leader, m, s, rel, d, rows, gap, who)
    local id, now = bot:getID(), GetSystemTime()
    local side, together = nil, nil
    local party = A.partyOf(bot)
    for _, place in pairs(who == 'back' and s.direction ~= 'any' and m.places or {}) do
        if place.id ~= id and place.back and place.direction == s.direction and place.party == party and now - place.at <= S.CLAIM then
            side = side or place.side
            together = together or (gap < S.GAP and place.a or nil)
        end
    end

    if s.direction == 'any' and gap < S.GAP and s.anchor ~= nil then
        together = norm(math.atan2(s.anchor.z - m.pos.z, s.anchor.x - m.pos.x) - m.front)
    end

    local others, full, tried = taken(leader, m, id, now), {}, 0
    for _, place in ipairs(S.places(s.direction, rel, rows, gap, who, side, together)) do
        local spot = spotAt(m, m.front + place.a, place.r, m.pos.y)
        local free = tried < S.PROBES
        for _, other in ipairs(free and others or {}) do
            local room = (who == 'back' and other.back) and math.max(gap, S.GAP) or S.GAP
            free = free and apart(spot, other) >= room - 0.03
        end

        for _, bad in ipairs(free and s.refused or {}) do
            free = free and (now >= bad.till or apart(spot, bad) > 0.7)
        end

        -- (one probe for the ground round a spot without room: the next one is looked for further away)
        for _, bad in ipairs(free and full or {}) do
            free = free and apart(spot, bad) > (who == 'melee' and 1 or 2.5)
        end

        if free then
            tried = tried + 1
            local ground = S.room(bot, m, spot)
            if ground ~= nil then
                m.places[id] = { id = id, x = spot.x, z = spot.z, a = place.a, side = place.side, at = now, back = who == 'back', party = party, direction = s.direction }
                return { a = place.a, ground = ground, front = m.restFront, since = now, turn = S.round(bot, m, s.direction, rel, d, place), r = place.r }
            end

            full[#full + 1] = spot
        end
    end

    return nil
end

-----------------------------------
-- Getting there
-----------------------------------
-- stands still, once: whatever moved it ends (also a follow)
local function hold(bot, st)
    local id = bot:getID()
    if not st.standStill or BotIsMoving(id) then
        st.standStill = true
        BotStop(id)
    end
end

local function stay(bot, st, target)
    hold(bot, st)
    bot:lookAt(target:getPos())
    return true
end

-- a walk to this point; a new order only when the point moved, or it stands still short of it (every 2 s). exact: the very point, on
-- the way round or at a mark; else a place of its own (bots.cpp keeps it free for it). -> did it go?
local function walk(bot, st, point, exact)
    local id, now = bot:getID(), GetSystemTime()
    local last = st.standWalk
    st.standStill = nil
    if last ~= nil and apart(last, point) <= 0.5 and (BotIsMoving(id) or now < last.at + 2) then
        return last.ok
    end

    local go = exact and BotMoveTo or BotCombatMoveTo or BotMoveTo
    local ok = go(id, point.x, point.y, point.z) == true
    local again = last ~= nil and apart(last, point) <= 0.5 -- (what was refused elsewhere says nothing of this point)
    st.standWalk = { x = point.x, z = point.z, at = now, ok = ok, fails = ok and 0 or (again and last.fails or 0) + 1 }
    return ok
end

-- its place at this moment. who: 'melee' or 'back'; rows: the yalms from the middle of the monster it may stand at, the best first;
-- low, high: between these yalms it stands right; crowded: it has too little room where it is. -> 'stay' (it stands right), a point to
-- walk to and whether that is a step on the way round, or nil (as usual: no direction counts for it now)
S.aim = function(bot, st, leader, m, mobId, who, direction, rows, low, high, gap, crowded)
    local now, me, id = GetSystemTime(), bot:getPos(), bot:getID()
    local s = st.stand
    if s == nil or s.mob ~= mobId or s.direction ~= direction or s.who ~= who then
        s = { mob = mobId, direction = direction, who = who, refused = {}, tries = 0 }
        st.stand = s
        m.places[id] = nil
    end

    local d, rel = apart(me, m.pos), norm(math.atan2(me.z - m.pos.z, me.x - m.pos.x) - m.front)
    for _, r in ipairs((who == 'back' and s.settled) and rows or {}) do
        if math.abs(r - s.r) < 0.1 then
            low, high = math.min(low, r - 1), math.max(high, r + 1) -- (a row of its own: closer, or behind the first)
        end
    end

    local far = d < low or d > high
    if now - m.movedAt < S.REST then
        s.goal, s.wrong = nil, nil
        return (not far) and 'stay' or nil -- (it is led somewhere: they keep their distance and wait for it to stand)
    end

    if now < (s.restUntil or 0) then
        -- (one up close goes on from where it is, when that is not in front of the monster)
        return (who == 'melee' and not far and math.abs(turned(rel)) > S.FRONT_CONE) and 'stay' or nil
    end

    -- S.room checks a new destination, but spacing can leave a member behind
    -- cover when it arrives. Recheck the actual spot before accepting it.
    local blocked = false
    if who == 'back' and not far and not BotIsMoving(id) then
        local zone = bot:getZone()
        if zone and type(zone.lineOfSight) == 'function' and not zone:lineOfSight(me, m.pos) then
            blocked, far = true, true
        end
    end

    local mine = m.places[id]
    if mine ~= nil then
        mine.at = now
    end

    if s.goal ~= nil and s.goal.front ~= m.restFront and direction ~= 'any' then
        s.goal = nil -- (it turned while this one walked)
    end

    if s.goal == nil then
        -- (a place further out, taken when the direction was full, is right as long as the monster has not turned)
        local right = direction == 'any' or offFrom(direction, rel) <= S.ARC[who][direction] + (s.settled and S.LOOSE or 0) or
            (s.settled and s.a ~= nil and math.abs(turned(rel - s.a)) <= S.LOOSE)
        right = right and not crowded
        if right and not far and (s.settled or direction == 'any') then
            s.wrong = nil
            return 'stay'
        end

        -- (a monster that looks about starts the time again: only a front that stays counts)
        s.wrong = math.max(s.wrong or now, direction ~= 'any' and m.frontAt or 0)
        local wait = ((s.settled or direction == 'any') and not far) and S.WRONG[who] or 0
        local rests = direction == 'any' or now - m.frontAt >= S.REST
        if not rests or now - s.wrong < wait or (not far and now < (s.again or 0)) then
            return (not far) and 'stay' or nil
        end

        s.goal = S.choose(bot, leader, m, s, rel, d, rows, gap, who)
        if s.goal == nil or s.tries >= S.TRIES then
            -- no room, or every place was taken before it came: as with "any" for a while
            s.restUntil, s.wrong, s.settled, s.goal, s.tries, m.places[id] = now + S.NO_ROOM, nil, nil, nil, 0, nil
            st.noRoom = { mob = mobId, direction = direction, till = now + S.NO_ROOM }
            return nil
        end

        s.turned, s.settled = s.settled and not far, nil -- (on its way: it does not stop half way between two others)
    end

    local goal = s.goal
    local left = apart(me, goal.ground)
    -- (as near as its place was free: bots.cpp puts two that would stand on one spot side by side)
    local inFront = direction ~= 'front' and direction ~= 'any' and math.abs(turned(rel)) < S.FRONT_CONE and math.abs(turned(goal.a)) >= S.FRONT_CONE
    if not blocked and not BotIsMoving(id) and (left <= 0.3 or (left <= S.NEAR[who] and not far and not inFront)) then
        local out = direction ~= 'any' and offFrom(direction, goal.a) > S.ARC[who][direction] + 0.01
        s.goal, s.wrong, s.settled, s.a, s.r, s.tries = nil, nil, true, out and goal.a or nil, goal.r, 0
        s.again = s.turned and now + S.AGAIN or nil
        if mine ~= nil then
            mine.x, mine.z = me.x, me.z -- (what the others keep free is where it stands, not where it was sent)
        end

        return 'stay'
    elseif now - goal.since > S.LONGEST or (not BotIsMoving(id) and left <= S.NEAR[who]) then
        S.refuse(st, m, id)
        return (not far) and 'stay' or nil
    end

    local rest = turned(goal.a - rel)
    if goal.turn ~= 0 and math.abs(rest) > S.STEP * 1.2 then
        local wide = math.max(goal.r, math.min(d, goal.r + 4))
        local point = spotAt(m, m.front + rel + (goal.turn > 0 and S.STEP or -S.STEP), wide, m.pos.y)
        return groundAt(bot, point) or point, true
    end

    return goal.ground, false
end

-- this place cannot be had (somebody stands there, no route): another one next time
S.refuse = function(st, m, id)
    local s = st.stand
    if s ~= nil and s.goal ~= nil then
        table.insert(s.refused, { x = s.goal.ground.x, z = s.goal.ground.z, till = GetSystemTime() + S.NO_ROOM })
        s.refused[S.TRIES * 2 + 1] = nil
        s.goal, s.tries = nil, s.tries + 1
    end

    st.standWalk, m.places[id] = nil, nil
end

-----------------------------------
-- The active tank
-----------------------------------
-- the mark of its row in this area, or nil ("front", or a mark this area does not have). A tank that holds another monster than the main
-- tank goes to a mark of its own only ("pt2 tankpos b"): two monsters are not brought to one mark
S.tankMark = function(bot, leader)
    local name = S.value(bot, leader, 'tankpos')
    local main = A.mainTank(leader)
    if name == nil or name == 'front' or (main ~= nil and main:getID() ~= bot:getID() and S.value(main, leader, 'tankpos') == name and
        bot:getTarget() ~= nil and main:getTarget() ~= nil and bot:getTarget():getID() ~= main:getTarget():getID())
    then
        return nil
    end

    return A.marks.get(leader, bot:getZoneID(), name), name
end

-- can this monster come along now? Not asleep, bound or held otherwise
local function canFollow(target)
    for _, name in ipairs({ 'BIND', 'SLEEP_I', 'SLEEP_II', 'LULLABY', 'PETRIFICATION', 'TERROR', 'STUN' }) do
        if xi.effect[name] ~= nil and target:hasStatusEffect(xi.effect[name]) then
            return false
        end
    end

    return type(target.getSpeed) ~= 'function' or target:getSpeed() > 0
end

-- what this member is on this monster now (S.of), and since when it is the active tank (nil: it is not). One that begins to tank, or stops,
-- starts from nothing: no place, walk or pause of its time before is left. (2026-12-17, soak: the second time a tank took the
-- same monster, the clock of its first time had long run out, so it did not go to its mark for 40 s and the dragon turned.) A change
-- of a moment is none. Of the mark only "no way there" stays
S.roleNow = function(bot, st, leader, back, target)
    local now, role = GetSystemTime(), S.of(bot, leader, back, target)
    local r = st.standRole
    if r == nil or r.mob ~= target:getID() then
        r = { mob = target:getID(), seen = {} }
        st.standRole = r
    end

    local is = role == 'tank' and 'tank' or 'other'
    if r.seen[is] == nil or now - r.seen[is] > S.MOMENT then
        st.stand, st.standWalk, st.standStill, st.gather, st.backWay, st.noWay, st.noRoom = nil, nil, nil, nil, nil, nil, nil
        S.watch(leader, target).places[bot:getID()] = nil
        r.since = is == 'tank' and now or r.since
        if is == 'tank' and st.tankMark ~= nil and not st.tankMark.noWay then
            st.tankMark = { mob = st.tankMark.mob, name = st.tankMark.name, x = st.tankMark.x, z = st.tankMark.z, said = st.tankMark.said }
        end
    end

    r.seen[is] = now
    return role, is == 'tank' and r.since or nil
end

-- the monster is on it and its row names a mark: it walks there with the monster after it, and stands there. A monster that does not
-- come (bound, asleep, rooted, it fights from afar) is not left for long: the tank goes back to it, tries again after a while, longer
-- each time, and after S.MARK.tries it holds it where the fight is and says so. -> true while the mark decides where it is
S.holdMark = function(bot, st, leader, target)
    local K, now = S.MARK, GetSystemTime()
    local mark, name = S.tankMark(bot, leader)
    if mark == nil then
        st.tankMark = nil
        return false
    end

    local away, dist = apart(bot:getPos(), mark), bot:checkDistance(target)
    local t = st.tankMark
    if t == nil or t.mob ~= target:getID() or t.name ~= name or apart(t, mark) > 1 then
        t = { mob = target:getID(), name = name, x = mark.x, z = mark.z }
        st.tankMark = t
    end

    if t.since == nil then
        t.since, t.failed, t.seen = now, 0, now
        t.there = away <= K.at or nil -- (it took it over beside one that stood there: it stays; from further off it steps onto the mark)
    end

    -- (its time runs while the monster is on it: what it spent on somebody else, away seconds or more, does not count; its turns may be some
    -- seconds apart)
    local gap = now - t.seen
    t.since, t.seen = t.since + (gap > K.away and gap or 0), now
    if t.noWay or now < (t.gaveUntil or 0) then
        return false
    end

    local reach = math.max(bot:getMeleeRange(target), target:getHitboxSize() + 1)
    local out = dist > reach
    if not canFollow(target) and away > (t.there and K.off or K.at) then
        return false -- (it fights on beside it until it can come along)
    end

    -- (the clock runs while the monster is out of its reach and stands still, on the way as at the mark)
    local comes = now - S.watch(leader, target).movedAt < 2
    t.outAt = (out and not comes) and (t.outAt or now) or nil
    local there = away <= (t.there and K.off or K.at)
    if (t.outAt ~= nil and now - t.outAt >= K.wait) or (not there and now - t.since > K.giveUp) then
        t.failed, t.outAt, t.there = t.failed + 1, nil, nil
        t.gaveUntil = now + K.again * t.failed
        t.since = t.gaveUntil
        if t.failed >= K.tries then
            t.gaveUntil = now + 3600 -- (this monster)
            if not t.said then
                A.say(bot, string.format('it does not come to %s: I hold it here', A.marks.shown(name)))
            end

            t.said = true
        end

        return false
    end

    t.there = there or nil
    if there then
        t.since = now
        return stay(bot, st, target)
    elseif dist > reach + K.lead then
        return stay(bot, st, target) -- (not away from a monster that stopped coming after it)
    end

    if not walk(bot, st, mark, true) and st.standWalk.fails >= K.fails then
        A.say(bot, string.format('no way to %s: I hold it here', A.marks.shown(name)))
        t.noWay = true
        return false
    end

    return true
end

-----------------------------------
-- A tank swap: the new tank walks to the old one first, then it takes the hate (alliance.lua A.swap, A.tickRecord)
-----------------------------------
-- -> true when the swap waits for the new tank to be there. At once (false): the old tank is down, the monster is not on it, or the
-- new tank stands beside it already
S.startSwap = function(controller, old, new)
    local before = S.swaps[controller:getID()]
    S.swaps[controller:getID()] = nil
    if not xi.bots.planned(new, controller) or old == nil or not old:isAlive() or old:getZoneID() ~= new:getZoneID() then
        return false
    end

    local mob = old:isEngaged() and old:getTarget() or nil
    local on = mob ~= nil and mob:isAlive() and mob:getTarget() or nil
    -- (one that fights another monster does not walk off with it: it takes over where it stands, as before)
    local other = new:isEngaged() and new:getTarget() ~= nil and mob ~= nil and new:getTarget():getID() ~= mob:getID()
    if on == nil or other or on:getID() ~= old:getID() or new:checkDistance(old) <= S.SWAP.beside then
        return false
    end

    -- (the same order once more does not start its time again)
    local same = before ~= nil and before.new == new:getID() and before.old == old:getID() and before.mob == mob:getID()
    S.swaps[controller:getID()] = { new = new:getID(), old = old:getID(), mob = mob:getID(), at = same and before.at or GetSystemTime() }
    return true
end

-- -> 'go' (the new tank takes over now), 'off' (it cannot any more), or nil (it is on its way, or no swap)
S.swapState = function(controller)
    local w = S.swaps[controller:getID()]
    if w == nil then
        return nil
    end

    local new, old, mob = GetPlayerByID(w.new), GetPlayerByID(w.old), GetMobByID(w.mob)
    if new == nil or not new:isAlive() or new:hasStatusEffect(xi.effect.WEAKNESS) or new:getZoneID() ~= controller:getZoneID() then
        return 'off'
    elseif
        old == nil or
        not old:isAlive() or
        old:getZoneID() ~= new:getZoneID() or
        mob == nil or
        not mob:isAlive() or
        mob:getTarget() == nil or
        mob:getTarget():getID() ~= w.old or
        new:checkDistance(old) <= S.SWAP.beside or
        GetSystemTime() - w.at >= S.SWAP.most
    then
        return 'go'
    end

    return nil
end

S.swapTick = function(controller)
    local state = S.swapState(controller)
    if state == nil then
        return
    end

    local w = S.swaps[controller:getID()]
    S.swaps[controller:getID()] = nil
    local new = GetPlayerByID(w.new)
    if state == 'go' then
        S.handOver(controller, new)
        A.swap(controller, new, true)
        S.seconds[controller:getID()] = nil
    elseif new ~= nil then
        A.answer(controller, A.all(controller), string.format('%s cannot take over now', new:getName()))
    end
end

-- the new tank on its way. -> true while it walks
local function swapWalk(bot, st, leader)
    local w = S.swaps[leader:getID()]
    if w == nil or w.new ~= bot:getID() then
        return false
    end

    local old = GetPlayerByID(w.old)
    if old == nil or xi.bots.isCasting(bot) then
        return old ~= nil
    end

    st.stand = nil
    local at = old:getPos()
    return walk(bot, st, { x = at.x, y = at.y, z = at.z }, true)
end

-----------------------------------
-- A member's turn in a fight (bots.lua)
-----------------------------------
-- the monster is on it: it stands where it is, so the monster does not turn. -> false while it is out of its reach
local function holdGround(bot, st, target)
    if bot:checkDistance(target) > math.max(bot:getMeleeRange(target), 2.5) then
        return false
    end

    return stay(bot, st, target)
end

local function onIt(bot, target)
    local hated = target:getTarget()
    return hated ~= nil and hated:getID() == bot:getID()
end

-- "Gather on the tank": everybody close to the active tank of this monster, the player when he tanks. One that fights up close stands
-- there where it still reaches the monster, when there is such a spot. -> true: it is placed
S.gather = function(bot, st, leader, target, back)
    local tank = S.activeTank(leader, target)
    if tank == nil or tank:getID() == bot:getID() or tank:getZoneID() ~= bot:getZoneID() or onIt(bot, target) then
        return false
    elseif xi.bots.isCasting(bot) then
        return true
    end

    local now, me, at, mob = GetSystemTime(), bot:getPos(), tank:getPos(), target:getPos()
    local reach = bot:getMeleeRange(target) - 0.3
    local g = st.gather
    local close = apart(me, at) <= S.GATHERED
    if close and (back or apart(me, mob) <= reach or (g ~= nil and g.done and apart(g, at) <= 1)) then
        st.gather = { x = at.x, z = at.z, done = true }
        return stay(bot, st, target)
    end

    if g == nil or g.done or apart(g, at) > 1 or (not BotIsMoving(bot:getID()) and now >= g.at + 2) then
        local m, best = S.watch(leader, target), nil
        local others = taken(leader, m, bot:getID(), now)
        for n, r in ipairs({ S.GAP, S.GAP * 2 }) do
            for k = 0, n * 6 - 1 do
                local a = k * TURN / (n * 6)
                local spot, free = { x = at.x + math.cos(a) * r, y = at.y, z = at.z + math.sin(a) * r }, true
                for _, other in ipairs(others) do
                    free = free and apart(spot, other) >= S.GAP * 0.95
                end

                local cost = apart(me, spot) * 0.1 + n + ((not back and apart(spot, mob) > reach) and 100 or 0)
                if free and (best == nil or cost < best.cost) and groundAt(bot, spot) ~= nil then
                    best = { spot = spot, cost = cost }
                end
            end
        end

        st.gather = { x = at.x, z = at.z, at = now, spot = best ~= nil and best.spot or at }
        m.places[bot:getID()] = { id = bot:getID(), x = st.gather.spot.x, z = st.gather.spot.z, at = now }
        g = st.gather
    end

    st.stand = nil
    if apart(me, g.spot) <= 0.6 then
        g.done = true
        return stay(bot, st, target)
    end

    walk(bot, st, g.spot, false)
    return true
end

-- first in its turn, also before the camp's own ways: a tank swap, the tank's mark, a mark of its own, gathered on the tank.
-- -> true: it is placed
S.first = function(bot, st, leader, target, back)
    local role, since = S.roleNow(bot, st, leader, back, target)
    if swapWalk(bot, st, leader) then
        return true
    end

    if role == 'tank' and onIt(bot, target) then
        return not xi.bots.isCasting(bot) and S.holdMark(bot, st, leader, target)
    elseif role == 'tank' then
        -- (2026-12-17, soak: the new tank of a swap went to a place up close first and turned the dragon) beside the one that held it, it
        -- waits there for the hate; from there it goes to its mark
        local old = target:getTarget()
        local swapped = old ~= nil and old:isAlive() and (old:getID() == leader:getID() or A.hasRole(old, 'tanks'))
        if swapped and GetSystemTime() - since <= S.SWAP.take and apart(bot:getPos(), old:getPos()) <= S.SWAP.beside + 1 then
            return xi.bots.isCasting(bot) or stay(bot, st, target)
        end

        return false
    elseif st.markCamp ~= nil then
        return A.marks.turn(bot, st, leader, target, back)
    elseif S.value(bot, leader, 'stack') ~= nil then
        return S.gather(bot, st, leader, target, back)
    end

    st.gather = nil
    return false
end

-- what S.aim said, done. -> true: it is placed
local function act(bot, st, m, target, aim, onWay)
    if aim == nil then
        st.standStill, st.standWalk = nil, nil
        return false
    elseif aim == 'stay' then
        return stay(bot, st, target)
    end

    if not walk(bot, st, aim, onWay) then
        if onWay and st.stand ~= nil and st.stand.goal ~= nil then
            st.stand.goal.turn = 0 -- (no ground there: straight to its place, its route finds the way)
        else
            S.refuse(st, m, bot:getID())
        end
    end

    return true
end

-- one that fights up close, after the ways of its own (a Thief's Sneak and Trick Attack, "with you", behind the tank). -> true:
-- placed; false: it goes to the monster as usual
S.melee = function(bot, st, leader, target)
    if onIt(bot, target) then
        return holdGround(bot, st, target)
    elseif xi.bots.isCasting(bot) then
        return true -- (a step would break the spell)
    end

    local direction, away = S.position(bot, leader, 'melee'), S.away(bot, leader)
    local m = S.watch(leader, target)
    if S.of(bot, leader, false, target) == 'tank' or (away == nil and (direction == nil or direction == 'any')) then
        st.stand, m.places[bot:getID()] = nil, nil
        return act(bot, st, m, target, nil)
    elseif away ~= nil then
        return S.back(bot, st, leader, target, away, nil)
    end

    -- two rows: next to it, and the furthest its swings still reach
    local reach = bot:getMeleeRange(target)
    local second = reach - 0.3
    local first = math.max(1.8, math.min(target:getHitboxSize() + 0.8, second - S.GAP))
    return act(bot, st, m, target, S.aim(bot, st, leader, m, target:getID(), 'melee', direction, { first, second }, first - 1.2, reach - 0.1, S.GAP, false))
end

-- "any": has this member too little room where it stands? The others on this monster that stand back and come before it in the order
-- count: the first stays, a later one steps aside. With spacing 0 the other way round: it stands too far from all of them
local function crowdedNow(bot, leader, target, m, gap, s)
    local least, first = nil, nil
    local me = bot:getPos()
    for _, member in ipairs(A.all(leader)) do
        local id = member:getID()
        if id == bot:getID() then
            break
        elseif
            member:isAlive() and
            member:getZoneID() == bot:getZoneID() and
            member:getTarget() ~= nil and
            member:getTarget():getID() == target:getID() and
            A.call(member, 'to') == nil and
            A.call(member, 'layout') == nil and
            partyPlay ~= nil and
            partyPlay.stayBack(member)
        then
            local place = m.places[id]
            local at = (place ~= nil and GetSystemTime() - place.at <= S.CLAIM) and place or member:getPos()
            first = first or at
            least = math.min(least or math.huge, apart(me, at))
        end
    end

    s.anchor = first
    if least == nil then
        return false
    elseif gap < S.GAP then
        return least > S.TOGETHER
    end

    return least < gap * S.CROWDED
end

-- how far its spells or its shots go, in yalms from the middle of the monster (gambits_reach.h SquadSpellRange; a shot: 25)
local function reachOf(bot, st, leader, target)
    local now = GetSystemTime()
    if st.reach == nil or now >= st.reach.till then
        local attack = type(A.attackNow) == 'function' and A.attackNow(bot, leader) or nil
        st.reach = { till = now + 5, shoots = attack ~= nil and attack.mode == 'ranged' }
    end

    return st.reach.shoots and S.SHOT or S.SPELL + target:getHitboxSize()
end

-- one that stands back: r its yalms from the middle of the monster (its Range, or what its job keeps now: bots.lua casterTurn). camp: it
-- holds a camp, whose place wins over a direction. -> true: placed; false: as usual (the monster is on it, or it casts)
S.back = function(bot, st, leader, target, r, camp, center)
    if onIt(bot, target) or xi.bots.isCasting(bot) then
        return false
    end

    local m, me, id = S.watch(leader, target), bot:getPos(), bot:getID()
    local d = apart(me, m.pos)
    local tolerance = xi.bots.CASTER.tolerance
    local edge, away = math.max(0, target:getHitboxSize() - 1), S.away(bot, leader)
    local low, high, cap = r - tolerance, r + tolerance, r + tolerance
    if away ~= nil and away + edge >= r then
        -- "stand back <n>": at least that far, and further is right too. It never wins over reaching the member a healer must cure: it
        -- steps in as far as it needs, and goes back after
        r = away + edge
        low, high, cap = r - 0.5, r + tolerance, r + tolerance
        -- (2026-12-17, review: told to stand back on its way nearer, it walked on for up to 10 s) that way ends at once
        if st.backWay ~= nil and st.backWay.nearer ~= nil then
            st.backWay.nearer = nil
            BotStop(id)
        end

        local need = A.marks.cureNeed(bot, target, me)
        if need ~= nil then
            local k = (A.marks.CURE - 2) / apart(me, need)
            m.places[id] = nil
            walk(bot, st, { x = need.x + (me.x - need.x) * k, y = me.y, z = need.z + (me.z - need.z) * k }, false)
            return true
        end
    else
        -- (never so far that its spells or shots do not reach, however the monster drifts)
        local reach = reachOf(bot, st, leader, target)
        r = math.min(r, reach - 1.5)
        low, high, cap = r - tolerance, math.min(r + tolerance, reach - 0.5), reach - 0.5
        -- (no way to its places: on its way nearer, until its spells reach. Not one told to stand back)
        st.backWay = st.backWay or {}
        if xi.bots.goNearer(bot, st.backWay, target, edge, false) then
            return true
        end
    end

    local direction = camp == nil and S.position(bot, leader, 'back') or 'any'
    local none = st.noRoom
    if
        S.of(bot, leader, true, target) == 'tank' or
        (none ~= nil and none.mob == target:getID() and none.direction == direction and GetSystemTime() < none.till)
    then
        direction = 'any'
    end

    local gap = S.spacing(bot, leader)
    local rows = { r }
    for _, step in ipairs({ math.max(gap, S.GAP), -3, -6 }) do
        local yalms = r + step
        if yalms >= math.max(6, away ~= nil and low or 0) and yalms <= cap then
            rows[#rows + 1] = yalms
        end
    end

    local s = st.stand
    local crowded = direction == 'any' and s ~= nil and s.direction == 'any' and crowdedNow(bot, leader, target, m, gap, s)
    local aim, onWay = S.aim(bot, st, leader, m, target:getID(), 'back', direction, rows, low, high, gap, crowded)

    -- During Terroanima, keep safe Plan steps. Let casterSpot find another angle
    -- for an unsafe step or a straight-line fallback down the Holla approach.
    if center then
        local stayInside = aim == 'stay' and apart(me, center) <= 20
        local walkInside = type(aim) == 'table' and apart(aim, center) <= 18.8
        if not stayInside and not walkInside then
            if st.standWalk and apart(st.standWalk, center) > 18.8 and BotIsMoving(id) then
                BotStop(id)
            end

            st.stand, st.standWalk, m.places[id] = nil, nil, nil
            return false
        end
    end

    if aim ~= nil then
        return act(bot, st, m, target, aim, onWay)
    elseif d >= low and d <= high then
        return stay(bot, st, target)
    end

    -- no place of its own now (the monster is led about, or there is no room): its distance, on the side it is on
    local angle = math.atan2(me.z - m.pos.z, me.x - m.pos.x)
    local spot = spotAt(m, angle, d < low and math.min(low + 1, r) or r, me.y)
    if GetSystemTime() >= (st.noWay or 0) and not walk(bot, st, groundAt(bot, spot) or spot, false) then
        st.noWay = GetSystemTime() + S.NO_ROOM / 2
        if away == nil and xi.bots.goNearer(bot, st.backWay, target, edge, true) then
            st.standStill, st.standWalk = nil, nil
            return true
        end

        bot:lookAt(m.pos)
    end

    return true
end

A.stand = S

return S
