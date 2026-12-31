-- Alliances, step A7: travel (custom/lua/alliance_entry.lua).
--   * Teleporters inside an area: the wrap around nav_guard.lua watch, which bots.lua calls at every turn of a bot.
--   * Party-only spells asked for everyone: which spells those are is read from the real data/spells.yaml; who casts on
--     whom is decided by the real custom/v2/requests.lua (Q.spells) with its two alliance hooks, given a request as
--     squad_requests.lua reads one and a stand-in for the request runner of bots.lua.
--   luajit test_alliance_entry_travel.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_entry_travel.lua <server root>')
local F = dofile(root .. '/modules/custom/tests/alliance_entry_fixture.lua')(root)
local check = F.check

F.load({})
local E = F.entry
math.random = function(a) return a or 0 end

local SNEAK, INVISIBLE, CURE, HASTE, REGEN, RAISE = 137, 136, 1, 57, 108, 12
xi.effect.SNEAK, xi.effect.INVISIBLE = 71, 69
E.TRAVEL = { [71] = xi.item.POT_OF_SILENT_OIL, [69] = xi.item.PINCH_OF_PRISM_POWDER }
local OIL, POWDER = xi.item.POT_OF_SILENT_OIL, xi.item.PINCH_OF_PRISM_POWDER
local WHM, RDM, WAR = 3, 5, 1

-----------------------------------
-- 1. which spells stay in the caster's party: the game data decides
-----------------------------------
check(E.partyOnly(SNEAK) and E.partyOnly(INVISIBLE), '1. data/spells.yaml: Sneak and Invisible reach the own party only')
check(E.partyOnly(REGEN), '1. Regen too')
check(not E.partyOnly(CURE) and not E.partyOnly(HASTE) and not E.partyOnly(RAISE), '1. Cure, Haste and Raise reach further (or are no party spell)')
check(not E.partyOnly(99999), '1. an unknown spell is left as it is')

-----------------------------------
-- the alliance: party 1 the player, Koten (WHM), Tank; party 2 Mira (RDM), Brawler; party 3 Oriel and Pax, no caster
-----------------------------------
local ZONE = xi.zone.RUAUN_GARDENS
local player  = F.char({ name = 'Sprinkles', zone = ZONE })
local koten   = F.char({ name = 'Koten', bot = true, zone = ZONE, job = WHM, spells = { [SNEAK] = true, [INVISIBLE] = true, [CURE] = true } })
local tank    = F.char({ name = 'Tank', bot = true, zone = ZONE, job = WAR })
local mira    = F.char({ name = 'Mira', bot = true, zone = ZONE, party = 2, job = RDM, spells = { [SNEAK] = true, [INVISIBLE] = true, [CURE] = true } })
local brawler = F.char({ name = 'Brawler', bot = true, zone = ZONE, party = 2, job = WAR })
local oriel   = F.char({ name = 'Oriel', bot = true, zone = ZONE, party = 3, job = WAR })
local pax     = F.char({ name = 'Pax', bot = true, zone = ZONE, party = 3, job = WAR })
local members = { koten, tank, mira, brawler, oriel, pax }
local everyone = { player, koten, tank, mira, brawler, oriel, pax }
F.alliance(player, members, true)
oriel:addItem(OIL)
oriel:addItem(POWDER)

check(E.reaches(koten, tank, SNEAK) and E.reaches(koten, player, SNEAK) and E.reaches(koten, koten, SNEAK), '2. Sneak reaches the caster\'s own party')
check(not E.reaches(koten, mira, SNEAK) and not E.reaches(mira, oriel, INVISIBLE), '2. and no member of another party')
check(E.reaches(koten, mira, CURE) and E.reaches(mira, pax, HASTE), '2. Cure and Haste reach across the alliance')
local trust = F.char({ name = 'Trusty', zone = ZONE })
check(E.reaches(koten, trust, SNEAK), '2. someone who is not of the alliance (a Trust): as before')

-----------------------------------
-- 3. "sneak all" through the real requests.lua: one request per member, as squad_requests.lua reads the line
-----------------------------------
local read = nil
xi.v2.party = { requestRead = function() return read end }
dofile(root .. '/modules/custom/v2/requests.lua')
local Q = xi.v2.requests

local started, said = {}, {}
local env =
{
    canCast = function(bot, id) return bot:hasSpell(id), 'unknown' end,
    busy    = function() return false end,
    say     = function(bot, text) said[#said + 1] = string.format('%s: %s', bot:getName(), text) end,
    start   = function(run, target) started[#started + 1] = { caster = F.chars[run.casterId], target = target, spell = run.spellId, queue = run.queue } end,
}

-- the request: one unit per person, as R.read builds them (key, name, tiers best first, target, effect)
local function ask(key, spellId, effect, people)
    read = { group = true, units = {} }
    for _, person in ipairs(people) do
        read.units[#read.units + 1] = { key = key, name = key, kind = 'target', tiers = { { id = spellId, name = key } }, target = person,
            effect = effect, dead = false, roles = { WHM, RDM } }
    end

    started, said, F.used, F.answers = {}, {}, {}, {}
    Q.pending = {}
    return Q.spells(player, string.format('%s all', key), members, env)
end

local function casterOf(target)
    for _, run in ipairs(started) do
        if run.target == target then
            return run.caster
        end
    end

    return nil
end

check(ask('sneak', SNEAK, 71, everyone) == true, '3. "sneak all" is a request')
check(casterOf(player) == koten and casterOf(tank) == koten and casterOf(koten) == koten, '3. party 1 gets it from its own caster, Koten')
check(casterOf(brawler) == mira and casterOf(mira) == mira, '3. party 2 from its own, Mira')
check(casterOf(oriel) == nil and casterOf(pax) == nil and #started == 5, '3. nobody casts on party 3: it has no caster')
check(#F.used == 1 and F.used[1].id == oriel.id and F.used[1].slot == oriel:findItems(OIL)[1]:getSlotID(), '3. Oriel uses its own Silent Oil')
check(F.answers[1] ~= nil and F.answers[1].who[1] == oriel, '3. and says so, once')
check(F.answers[2] ~= nil and F.answers[2].who[1] == pax and F.answers[2].line:find('nothing of our own'), '3. Pax has neither: said')

-- Invisible: one caster for a group (requests.lua), so one per party; Oriel uses its Prism Powder
ask('invisible', INVISIBLE, 69, everyone)
check(casterOf(player) == koten and casterOf(brawler) == mira and #started == 5, '3. "invisible all": one caster in each party for its own party')
check(#F.used == 1 and F.used[1].slot == oriel:findItems(POWDER)[1]:getSlotID(), '3. Oriel uses its own Prism Powder')

-- a spell that reaches across the alliance is shared out as before: anyone may cast on anyone
ask('cure', CURE, nil, { oriel, pax })
check(#started == 2 and casterOf(oriel) ~= nil and casterOf(pax) ~= nil and #F.used == 0, '3. "cure" for party 3 is cast by the casters of the other parties')

-- the casters of a party are out of it (no spell): that party falls back on its own items too
mira.spells = {}
ask('sneak', SNEAK, 71, { brawler, oriel })
check(#started == 0 and #F.used == 1 and F.used[1].id == oriel.id, '3. no caster left in party 2: nobody of another party casts on it')
check(#said == 1 and said[1]:find('only reaches my own party'), '3. the one who answers says why it cannot')
mira.spells = { [SNEAK] = true, [INVISIBLE] = true, [CURE] = true }

-- an item is used only where the party has no caster at all: not because the caster was named, is out of MP or is far
brawler:addItem(OIL)
read = { group = true, asked = koten, units = {} }
for _, person in ipairs(everyone) do
    read.units[#read.units + 1] = { key = 'sneak', name = 'sneak', kind = 'target', tiers = { { id = SNEAK, name = 'sneak' } }, target = person,
        effect = 71, dead = false, roles = { WHM, RDM } }
end

started, said, F.used, F.answers = {}, {}, {}, {}
Q.pending = {}
Q.spells(player, 'Koten sneak all', members, env)
check(casterOf(tank) == koten and casterOf(brawler) == nil, '3. "Koten sneak all": Koten casts on its own party only')
check(#F.used == 1 and F.used[1].id == oriel.id and #brawler:findItems(OIL) == 1, '3. Brawler keeps its Silent Oil: its party has a caster (Mira), she was just not the one named')
check(F.answers[2] == nil or F.answers[2].who[1] ~= brawler, '3. and nobody says party 2 has no caster')
env.canCast = function(bot, id) return bot ~= mira and bot:hasSpell(id), bot == mira and 'mp' or 'unknown' end
ask('sneak', SNEAK, 71, { brawler, mira })
check(#started == 0 and #F.used == 0 and #F.answers == 0, '3. the caster of party 2 is out of MP: no oil is used, the request answers as before')
env.canCast = function(bot, id) return bot:hasSpell(id), 'unknown' end
mira.pos = { x = 500, y = 0, z = 0 }
ask('sneak', SNEAK, 71, { brawler })
check(#started == 0 and #F.used == 0, '3. nor when she is too far away')
mira.pos = { x = 0, y = 0, z = 0 }
-- two players: the other player's member does not use its item at your call
local other = F.char({ name = 'Guest', zone = ZONE })
pax.controller = other
pax:addItem(OIL)
ask('sneak', SNEAK, 71, { oriel, pax })
check(#F.used == 1 and F.used[1].id == oriel.id and #pax:findItems(OIL) == 1, '3. a member of the other player keeps its Silent Oil at your call')
check(#F.answers == 1 and F.answers[1].who[1] == oriel, '3. and is not spoken for')
pax.controller = player
pax.items = {}
brawler.items = {}

-- one party, no alliance: the request is shared out as before and no item is touched
local solo  = F.char({ name = 'Solo', zone = ZONE })
local healer = F.char({ name = 'Healer', bot = true, zone = ZONE, job = WHM, spells = { [SNEAK] = true } })
local friend = F.char({ name = 'Friend', bot = true, zone = ZONE, job = WAR })
friend:addItem(OIL)
F.alliance(solo, { healer, friend }, false)
read = { group = true, units = {} }
for _, person in ipairs({ solo, healer, friend, trust }) do
    read.units[#read.units + 1] = { key = 'sneak', name = 'sneak', kind = 'target', tiers = { { id = SNEAK, name = 'sneak' } }, target = person,
        effect = 71, dead = false, roles = { WHM } }
end

started, F.used = {}, {}
Q.pending = {}
Q.spells(solo, 'sneak all', { healer, friend }, env)
check(#started == 4 and #F.used == 0, '3. no alliance: the one caster takes all four, a Trust too; no item is used')
healer.spells = {}
started, said = {}, {}
Q.pending = {}
Q.spells(solo, 'sneak all', { healer, friend }, env)
check(#started == 0 and #F.used == 0 and #said == 1, '3. no alliance, no caster: the answer of before, and Friend keeps its Silent Oil')

F.alliance(player, members, true)

-----------------------------------
-- 4. teleporters inside an area
-----------------------------------
local function turn(member, follows)
    local opts = { kind = 'bot', owner = player, follow = follows ~= false }
    local before = #F.watched
    local moved = xi.navguard.watch(member, opts)

    return moved, #F.watched > before, opts
end

local function tick(seconds)
    F.now = F.now + (seconds or 1)
end

local function reset()
    for _, c in ipairs(everyone) do
        c.pos, c.moved, c.battlefield, c.inEvent, c.zone = { x = 0, y = 0, z = 0 }, {}, nil, nil, ZONE
    end

    E.seen, E.jumps = {}, {}
    F.calls = {}
    tick(60)
    turn(koten)
end

-- walking and running never count: 10 yalms a second for 20 seconds
reset()
for _ = 1, 20 do
    tick()
    player.pos.x = player.pos.x + 10
    turn(koten)
end

check(#koten.moved == 0 and E.jumps[player.id] == nil, '4. a player who runs (10 yalms a second) is followed on foot')

-- a teleporter: 200 yalms between two looks
reset()
tick()
player.pos = { x = 200, y = -20, z = 0 }
local moved, guarded = turn(koten)
check(not moved and guarded and #koten.moved == 0, '4. the jump is seen; the member is not moved in the same second (nav_guard still has its turn)')
tick(2)
check(not turn(koten), '4. nor after 2 seconds')
tick()
moved, guarded = turn(koten)
check(moved == true and not guarded, '4. after 3 seconds it is put beside the player (and nav_guard is not asked that turn)')
check(koten.pos.x == 201 and koten.pos.y == -20 and koten.pos.z == 1 and F.stopped[#F.stopped] == koten.id, '4. beside the player, stopped first')
check(not turn(koten), '4. once: it is beside the player now')
check(turn(mira) == true and turn(pax) == true, '4. the members of party 2 and 3 come the same way')

-- who does not come
reset()
F.calls[mira.id] = { to = 'ledge' }
F.calls[brawler.id] = { kite = { mob = 1 } }
oriel.pos = { x = 195, y = 0, z = 0 }
tick()
player.pos = { x = 200, y = 0, z = 0 }
turn(koten)
tick(4)
local opts
moved, guarded, opts = turn(mira)
check(not moved and opts.follow == false, '4. a member sent to a mark stays, and nav_guard is told it is not following')
check(not turn(brawler), '4. a kiter stays')
check(not turn(oriel), '4. one that is near the player already stays where it is')
check(not turn(tank, false) and #tank.moved == 0, '4. one that bots.lua does not count as following (a fight, stay, camp) is not moved')
pax.casting = true
check(not turn(pax) and #pax.moved == 0, '4. one in the middle of a cast is not moved (its spell would end)')
pax.casting = nil
tick()
check(turn(pax) == true and #pax.moved == 1, '4. it comes when the cast is over')
player.inEvent = true
check(not turn(koten), '4. while the player is in a cutscene nobody is moved')
player.inEvent = nil
player.battlefield = { getID = function() return 5 end, getArea = function() return 1 end }
check(not turn(koten), '4. the player is in a battlefield, the member is not: arena.lua enters it, not this')
koten.battlefield = { getID = function() return 5 end, getArea = function() return 2 end }
check(not turn(koten), '4. nor across two fights')
koten.battlefield = player.battlefield
check(turn(koten) == true, '4. inside the same fight (a Limbus floor portal) it comes')
tank.battlefield = player.battlefield
check(turn(tank) == true, '4. and one that was fighting comes when it is free, within 20 seconds')
tick(20)
check(not turn(pax) and E.jumps[player.id] == nil, '4. later than that the jump is forgotten (nav_guard\'s "cut off" is the net)')

-- another area is no jump; no alliance, nothing
reset()
tick()
player.pos, player.zone = { x = 300, y = 0, z = 0 }, xi.zone.VELUGANNON_PALACE
turn(koten)
check(E.jumps[player.id] == nil, '4. a new area is not a jump: bots.lua follows through zone lines')
reset()
F.alliance(player, members, false)
tick()
player.pos = { x = 200, y = 0, z = 0 }
turn(koten)
tick(5)
moved, guarded = turn(koten)
check(not moved and guarded and #koten.moved == 0, '4. no alliance: nav_guard as before, nobody is moved')

-----------------------------------
-- 5. the file is run again (the map server does that when it changes): nothing is wrapped twice
-----------------------------------
local base = { watch = E.base.watch, backReady = E.base.backReady, arenaTick = E.base.arenaTick }
F.load({})
check(xi.alliance.entry == E and E.base.watch == base.watch, '5. the wrapped functions are kept')
check(E.base.backReady == base.backReady and E.base.arenaTick == base.arenaTick, '5. all three')
local before = #F.watched
xi.navguard.watch(koten, { kind = 'bot', owner = player, follow = true })
check(#F.watched == before + 1, '5. nav_guard is asked once a turn, not twice')

F.finish('test_alliance_entry_travel')
