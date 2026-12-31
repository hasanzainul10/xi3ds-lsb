-- Alliances, step A7: Dynamis for the members of a player (custom/lua/alliance_entry.lua), on Phoenix's own Dynamis code:
-- settings_era.lua, zone_config.lua, participants.lua, dyna_lockout.lua, entry_era.lua, hourglass.lua and npc_handlers.lua
-- are loaded whole, registerPlayer and isValidDynamisZone are cut out of dynamis_system.lua. The entry scene's end is the
-- real entryNpcOnEventFinishEra with the module's override over it, and "would the area keep it?" is asked of the area's
-- own check (hourglass.lua hasHourglass, what dynamis_system.lua dynamisTick calls every 10 seconds).
--   luajit test_alliance_entry_dynamis.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_entry_dynamis.lua <server root>')
local F = dofile(root .. '/modules/custom/tests/alliance_entry_fixture.lua')(root)
local check = F.check

for _, file in ipairs({ 'settings_era', 'zone_config', 'participants', 'dyna_lockout', 'entry_era', 'hourglass', 'npc_handlers' }) do
    dofile(string.format('%s/scripts/globals/dynamis/%s.lua', root, file))
end

local system = F.readAll(root .. '/scripts/globals/dynamis/dynamis_system.lua')
assert(loadstring(F.cut(system, 'xi%.dynamis%.registerPlayer = function', '\nend\n', 'registerPlayer'), '=registerPlayer'))()
assert(loadstring(F.cut(system, 'local dynamisZones =', 'xi%.dynamis%.isValidDynamisZone = function.-\nend\n', 'isValidDynamisZone'), '=isValidDynamisZone'))()

local ejected = {}
xi.dynamis.ejectPlayer = function(player) ejected[#ejected + 1] = player:getName() end

local dropped = {}
xi.dynamis.onGlassDrop = function(player) dropped[#dropped + 1] = player:getName() end
local overrides = F.load({ ['xi.dynamis.entryNpcOnEventFinishEra'] = xi.dynamis.entryNpcOnEventFinishEra, ['xi.dynamis.hasHourglass'] = xi.dynamis.hasHourglass,
    ['xi.dynamis.onGlassDrop'] = xi.dynamis.onGlassDrop })
local E = F.entry
check(overrides['xi.dynamis.entryNpcOnEventFinishEra'] ~= nil, 'the module overrides xi.dynamis.entryNpcOnEventFinishEra')
check(overrides['xi.dynamis.hasHourglass'] ~= nil, 'and the area\'s hourglass check')
xi.dynamis.entryNpcOnEventFinishEra = overrides['xi.dynamis.entryNpcOnEventFinishEra']
xi.dynamis.hasHourglass = overrides['xi.dynamis.hasHourglass']

local ENTRY, AREA = xi.zone.BASTOK_MINES, xi.zone.DYNAMIS_BASTOK
local info = xi.dynamis.entryInfoEra[ENTRY]
local GLASS = xi.item.PERPETUAL_HOURGLASS

-- a run registered by the player: the server variables registerDynamis and entryNpcOnEventUpdate set, and its hourglass
local function newRun(player, start)
    SetServerVariable(string.format('[DYNA]StartTime_%s', AREA), start)
    SetServerVariable(string.format('[DYNA]ExpirationTime_%s', AREA), start + 3600)
    SetServerVariable(string.format('[DYNA]InstanceID_%s', AREA), ENTRY)
    SetServerVariable(string.format('[DYNA]#OfRegisteredPlayers_%s', AREA), 0)
    xi.dynamis.instances[ENTRY] = {}
    for slot in pairs(player.items) do
        player.items[slot] = nil
    end

    xi.dynamis.makeGlass(player, AREA, start, start + 3600)
    xi.dynamis.registerPlayer(player)
end

-- the player trades its hourglass and says yes in the entry scene
local function goIn(player, option)
    local glass = player:findItems(GLASS)[1]
    player.zone = ENTRY
    player.pos = { x = 0, y = 0, z = 0 } -- (at the entrance, where its members stand)
    player.trade =
    {
        getSlotCount = function() return 1 end,
        getItemCount = function() return 1 end,
        getItemQty = function(_, id) return id == GLASS and glass ~= nil and 1 or 0 end,
        getItem = function() return glass end,
    }
    player.lines = {}
    xi.dynamis.entryNpcOnEventFinishEra(player, info.csDyna, option or 0)
end

local function registered()
    return GetServerVariable(string.format('[DYNA]#OfRegisteredPlayers_%s', AREA))
end

-- would the area keep this character? (the tick's own check; a character without an hourglass of the run is ejected)
local function kept(c)
    return xi.dynamis.hasHourglass(c, GetServerVariable(string.format('[DYNA]StartTime_%s', AREA)), AREA,
        GetServerVariable(string.format('[DYNA]ExpirationTime_%s', AREA)))
end

local function linesWith(player, text)
    local n = 0
    for _, line in ipairs(player.lines) do
        n = n + (line:find(text, 1, true) and 1 or 0)
    end

    return n
end

local player = F.char({ name = 'Sprinkles', zone = ENTRY })
local koten  = F.char({ name = 'Koten', bot = true, zone = ENTRY })
local mira   = F.char({ name = 'Mira', bot = true, zone = ENTRY, party = 2 })
local low    = F.char({ name = 'Lowbie', bot = true, zone = ENTRY, level = 64 })
local away   = F.char({ name = 'Faraway', bot = true, zone = xi.zone.PORT_JEUNO, party = 2 })
local fallen = F.char({ name = 'Fallen', bot = true, zone = ENTRY, party = 3 })
local packed = F.char({ name = 'Packed', bot = true, zone = ENTRY, slots = 2, party = 3 })
local waiter = F.char({ name = 'Waiter', bot = true, zone = ENTRY, party = 3 })
fallen.alive = false
packed:addItem(1)
packed:addItem(2)
waiter:setAccountVar('[DYNA]lockout', F.now + 7000)
local parked = F.char({ name = 'Parked', bot = true, zone = ENTRY, party = 3, pos = { x = 200, y = 0, z = 0 } }) -- (left at the other end of town)
local members = { koten, mira, low, away, fallen, packed, waiter, parked }
F.alliance(player, members, true)

-----------------------------------
-- 1. going in: the members at the entrance get an hourglass of the run and are put on its list
--    (the world on "Normal rules": a member's own Dynamis wait counts; 6 has the comforts)
-----------------------------------
F.preset = 'normal'
newRun(player, F.now)
mira:addItem({ id = GLASS, exdata = { flags = 1, startTime = F.now - 90000, endTime = F.now - 86400, zoneId = AREA } }) -- (an old run's)
check(registered() == 1, '1. the player alone is registered')
goIn(player)
check(player.zone == AREA, '1. the game sends the player into the area')
check(#koten:findItems(GLASS) == 1 and kept(koten), '1. Koten holds an hourglass of the run: the area keeps it')
check(xi.dynamis.isParticipant(ENTRY, koten.id), '1. Koten is on the run\'s list')
check(#mira:findItems(GLASS) == 1 and kept(mira), '1. Mira (party 2): the old run\'s hourglass is dropped, one of this run comes')
check(registered() == 3, '1. three are registered: the player, Koten, Mira')
check(koten:getAccountVar('[DYNA]lockout') > F.now, '1. registering starts Koten\'s own Dynamis wait, as for a player')
check(koten:getCharVar(info.enteredVar) == 1, '1. Koten has entered this area once')
check(linesWith(player, '2 of your members hold an hourglass') == 1, '1. the player is told how many come in')

-- who stays outside, and why
check(#low:findItems(GLASS) == 0 and linesWith(player, 'Stay outside (below level 65): Lowbie.') == 1, '1. below level 65: outside, said')
check(#away:findItems(GLASS) == 0 and linesWith(player, 'Stay outside (not at the entrance): Faraway.') == 1, '1. in another area: outside, said')
check(#fallen:findItems(GLASS) == 0 and linesWith(player, 'Stay outside (knocked out): Fallen.') == 1, '1. knocked out: outside, said')
check(#packed:findItems(GLASS) == 0 and linesWith(player, 'Stay outside (no room in its bag for the hourglass): Packed.') == 1, '1. a full bag: outside, said')
check(#waiter:findItems(GLASS) == 0 and linesWith(player, 'Stay outside (Dynamis wait, 2 more hours): Waiter.') == 1, '1. its own Dynamis wait: outside, said')
check(not xi.dynamis.isParticipant(ENTRY, low.id) and not xi.dynamis.isParticipant(ENTRY, waiter.id), '1. none of them is on the list')
check(#parked:findItems(GLASS) == 0 and parked:getAccountVar('[DYNA]lockout') == 0 and linesWith(player, 'Stay outside (not with you at the entrance): Parked.') == 1,
    '1. parked elsewhere in the entry area: no hourglass and no Dynamis wait for a run it does not join, said')
ejected = {}
check(not kept(low) and ejected[1] == 'Lowbie', '1. and the area would remove one that came in anyway')

-----------------------------------
-- 2. following the player into the area (bots.lua asks xi.bots.backReady)
-----------------------------------
player.lines = {}
check(xi.bots.backReady(koten) and xi.bots.backReady(mira), '2. a member with its hourglass follows the player in')
check(not xi.bots.backReady(low), '2. one without stays outside')
check(#player.lines == 0, '2. nothing is said twice: the entry said it')
koten.backOk = false
check(not xi.bots.backReady(koten), '2. bots.lua\'s own wait (just went home) still holds')
koten.backOk = nil

-- one that was not there when the player went in may come after it: it gets its hourglass inside (7)
local late = F.char({ name = 'Latecomer', bot = true, zone = xi.zone.PORT_JEUNO })
late.controller, late.group = player, player.group
check(xi.bots.backReady(late) and #player.lines == 0, '2. a member that comes later may follow into the area')

-- not Dynamis: nothing changes
player.zone = xi.zone.PORT_JEUNO
check(xi.bots.backReady(low) and xi.bots.backReady(late), '2. into any other area everyone follows')
local stray = F.char({ name = 'Stray', bot = true, zone = ENTRY })
check(xi.bots.backReady(stray), '2. a bot nobody controls is not asked anything')

-----------------------------------
-- 3. out and in again: no second hourglass, no second registration; who was outside gets in when it can
-----------------------------------
player.zone = ENTRY
low.level = 65
goIn(player)
check(#koten:findItems(GLASS) == 1 and registered() == 4, '3. Koten keeps its one hourglass; Lowbie, level 65 now, is the fourth')
check(kept(low), '3. Lowbie holds an hourglass of the run')

-- the run's time was extended while a member was outside: the area's check brings its hourglass up to date
SetServerVariable(string.format('[DYNA]ExpirationTime_%s', AREA), F.now + 5400)
check(kept(mira) and mira:findItems(GLASS)[1]:getExData().endTime == F.now + 5400, '3. a time extension reaches a member\'s hourglass')

-----------------------------------
-- 4. the area is full, the scene is cancelled, the hourglass is not of this run
-----------------------------------
local before = registered()
info.maxCapacity = before
player.zone = ENTRY
packed.slots = 30
goIn(player)
check(#packed:findItems(GLASS) == 0 and linesWith(player, string.format('the area is full, %d are registered', before)) == 1, '4. capacity counts for a member')
info.maxCapacity = 64

player.zone = ENTRY
goIn(player, 1)
check(#packed:findItems(GLASS) == 0 and #player.lines == 0, '4. the entry scene cancelled: nothing happens')

-- a new run of somebody else: the player's hourglass is refused by the game, nobody is admitted
SetServerVariable(string.format('[DYNA]StartTime_%s', AREA), F.now + 50)
xi.dynamis.instances[ENTRY] = {}
player.zone = ENTRY
goIn(player)
check(player.zone == ENTRY and #packed:findItems(GLASS) == 0 and #player.lines == 0, '4. the game refuses the player: no member is admitted')
check(not E.cleared(koten, AREA), '4. and an hourglass of the old run clears no member for the new one')

-----------------------------------
-- 5. no alliance: the members of a single party are admitted the same way; a player with no members hears nothing
-----------------------------------
local solo  = F.char({ name = 'Solo', zone = ENTRY })
local buddy = F.char({ name = 'Buddy', bot = true, zone = ENTRY })
F.alliance(solo, { buddy }, false)
newRun(solo, F.now + 100)
goIn(solo)
check(kept(buddy) and linesWith(solo, '1 of your members hold') == 1, '5. one party, no alliance: its member is admitted')

F.alliance(solo, {}, false)
solo.zone = ENTRY
goIn(solo)
check(solo.zone == AREA and #solo.lines == 0, '5. a player without members: the game\'s entry, not a word more')

xi.alliance = nil
solo.zone = ENTRY
goIn(solo)
check(solo.zone == AREA and #solo.lines == 0 and xi.bots.backReady(buddy), '5. without alliance.lua the module does nothing')

-----------------------------------
-- 6. members go free: with the world's preset "Squadmate comforts" a member's own Dynamis wait does not keep it out
-----------------------------------
local lead  = F.char({ name = 'Lead', zone = ENTRY })
local mate  = F.char({ name = 'Mate', bot = true, zone = ENTRY })
local guest = F.char({ name = 'Guest', bot = true, zone = ENTRY, party = 2, level = 64 })
mate:setAccountVar('[DYNA]lockout', F.now + 200000)
F.alliance(lead, { mate, guest }, true)
newRun(lead, F.now + 200)

check(not E.free(), '6. "Normal rules": members do not go free')
goIn(lead)
check(not kept(mate) and linesWith(lead, 'Dynamis wait') == 1, '6. "Normal rules": Mate\'s own wait keeps it out')

F.preset = 'comforts'
check(E.free(), '6. "Squadmate comforts": members go free')
lead.zone = ENTRY
goIn(lead)
check(kept(mate) and xi.dynamis.isParticipant(ENTRY, mate.id), '6. comforts: Mate enters when its controller may, whatever its own wait')
check(not kept(guest) and linesWith(lead, 'Stay outside (below level 65): Guest.') == 1, '6. the level 65 rule stays, for a bot as for a squadmate')

-- a GM's own setting for the waiver allianceFree (custom/v2/member.lua), whatever the preset says
for slot in pairs(mate.items) do
    mate.items[slot] = nil
end

xi.dynamis.instances[ENTRY][mate.id] = nil
F.waive('allianceFree', false)
check(not E.free(), '6. allianceFree set off: not free on the comforts either')
lead.zone = ENTRY
goIn(lead)
check(not kept(mate), '6. and Mate\'s wait counts again')
F.preset = 'normal'
F.waive('allianceFree', true)
lead.zone = ENTRY
goIn(lead)
check(E.free() and kept(mate), '6. allianceFree set on: free on "Normal rules" too')
F.waive('allianceFree', nil)

-- no custom/v2/member.lua (an older server): the comforts, as that file's own default
xi.v2.member = nil
check(E.free(), '6. without the perks file the world counts as on the comforts')

-----------------------------------
-- 7. called during the run: a member that arrives inside gets its hourglass there and stays; one that may not be in
--    the run is not let in (the zone follow and the call paths ask entry.mayFollow), and the player is told once
-----------------------------------
xi.v2.member = F.member
local EXPIRES = string.format('[DYNA]ExpirationTime_%s', AREA)
local chief = F.char({ name = 'Chief', zone = ENTRY })
local function elsewhere(name, level, slots)
    return F.char({ name = name, bot = true, zone = xi.zone.PORT_JEUNO, level = level, slots = slots })
end

local comer, waited, fresh, small, full = elsewhere('Comer'), elsewhere('Waited'), elsewhere('Fresh'), elsewhere('Small', 60), elsewhere('Full', 75, 1)
waited:setAccountVar('[DYNA]lockout', F.now + 6000)
full:addItem(1)
F.alliance(chief, { comer, waited, fresh, small, full }, true)
newRun(chief, F.now + 300)
goIn(chief)
SetServerVariable(EXPIRES, GetServerVariable(EXPIRES) + 600) -- (a time extension since)
check(chief.zone == AREA and kept(chief) and registered() == 1, '7. the player is inside alone, the run has been extended')
chief.lines = {}

-- a call path put it beside the player; its next turn there (nav_guard's watch, as bots.lua calls it)
local function arrives(member)
    member.zone = AREA
    F.now = F.now + E.ARRIVE_EVERY + 1
    xi.navguard.watch(member, { kind = 'bot', owner = chief, follow = true })
end

-- "Squadmate comforts"
F.preset = 'comforts'
check(xi.bots.backReady(comer) and #chief.lines == 0, '7. comforts: a member called during the run may come')
arrives(comer)
ejected = {}
check(kept(comer) and #ejected == 0, '7. comforts: it holds an hourglass of the run on arrival, the area\'s own check keeps it')
check(xi.dynamis.isParticipant(ENTRY, comer.id) and registered() == 2, '7. it is on the run\'s list and counted')
check(comer:findItems(GLASS)[1]:getExData().endTime == GetServerVariable(EXPIRES), '7. its hourglass shows the time the run has left, the extension too')
check(comer:getAccountVar('[DYNA]lockout') > F.now and comer:getCharVar(info.enteredVar) == 1, '7. registered as at the entrance: its wait starts, it has entered once')
check(linesWith(chief, 'Given their hourglass of this run, they stay: Comer.') == 1, '7. the player is told')
arrives(comer)
arrives(comer)
check(#comer:findItems(GLASS) == 1 and registered() == 2 and #chief.lines == 1, '7. once: no second hourglass, registration or line')
check(xi.bots.backReady(waited), '7. comforts: its own Dynamis wait does not keep a member out')

-- "Normal rules"
F.preset = 'normal'
chief.lines = {}
check(not xi.bots.backReady(waited) and not E.mayFollow(waited), '7. Normal rules: one with its own wait is not let in')
check(#chief.lines == 1 and linesWith(chief, 'Stay outside (Dynamis wait, 2 more hours): Waited.') == 1, '7. said once, with the reason')
arrives(waited)
ejected = {}
check(not kept(waited) and ejected[1] == 'Waited' and #waited:findItems(GLASS) == 0, '7. brought inside anyway it gets no hourglass: the area removes it')
check(#chief.lines == 1, '7. and nothing is said a second time')
waited.zone = ENTRY
check(not xi.bots.backReady(waited) and #chief.lines == 1, '7. back at the entrance it waits there: no loop, no new line')

check(xi.bots.backReady(fresh), '7. Normal rules: one without a wait of its own may come')
arrives(fresh)
check(kept(fresh) and registered() == 3, '7. and gets its hourglass inside, as under the comforts')

-- level 65 and the bag, under either preset
for _, preset in ipairs({ 'normal', 'comforts' }) do
    F.preset = preset
    check(not xi.bots.backReady(small) and not E.mayFollow(small), string.format('7. %s: a level 60 member waits outside', preset))
    check(not xi.bots.backReady(full), string.format('7. %s: one with a full bag waits outside', preset))
end

check(linesWith(chief, 'Stay outside (below level 65): Small.') == 1, '7. the level: said once')
check(linesWith(chief, 'Stay outside (no room in its bag for the hourglass): Full.') == 1, '7. the bag: said once')
full.slots = 2
check(xi.bots.backReady(full), '7. with a free slot it may come')
arrives(full)
check(kept(full) and registered() == 4, '7. and gets its hourglass inside')

-- a member that is not in the world yet logs in at the entrance (squad_recruits.lua, alliance_form.lua ask)
local out = xi.dynamis.dynaInfoEra[AREA].ejectPos
local zone, x, y, z, rot = E.loginSpot(AREA, 1, 2, 3, 4)
check(zone == ENTRY and x == out[1] and y == out[2] and z == out[3] and rot == out[4], '7. the player is in Dynamis: a member logs in where players come out')
zone, x, y, z, rot = E.loginSpot(xi.zone.PORT_JEUNO, 1, 2, 3, 4)
check(zone == xi.zone.PORT_JEUNO and x == 1 and y == 2 and z == 3 and rot == 4, '7. anywhere else: beside the player, as before')

-- one party, no alliance: the same
local pal = elsewhere('Pal')
F.alliance(chief, { pal }, false)
check(xi.bots.backReady(pal), '7. no alliance: a member called during the run may come')
arrives(pal)
check(kept(pal) and registered() == 5, '7. no alliance: it gets its hourglass inside')

-- the area's own check looks at a new character before its first turn there, and what it starts is not undone: the
-- member gets its hourglass at that check
local early = elsewhere('Early')
early.controller, early.group = chief, chief.group
early.zone = AREA
ejected, chief.lines = {}, {}
check(kept(early) and #ejected == 0 and registered() == 6, '7. the area\'s first look at a member that just came in: it gets its hourglass there and is kept')
check(xi.dynamis.isParticipant(ENTRY, early.id) and linesWith(chief, 'Given their hourglass of this run, they stay: Early.') == 1, '7. on the list, and the player is told')
local lined = elsewhere('Lined')
lined.group = chief.group
check(E.mayFollow(lined, chief), '7. a bot lined up for the alliance has no controller yet: the player that calls it is asked for')
lined.zone = AREA
ejected = {}
check(kept(lined) and #ejected == 0 and registered() == 7, '7. and it gets its hourglass at the area\'s check before it has joined')
local shorty = elsewhere('Shorty', 60)
shorty.group = chief.group
check(not E.mayFollow(shorty, chief) and linesWith(chief, 'Stay outside (below level 65): Shorty.') == 1, '7. a lined-up bot below level 65 is not brought in, said once')
-- the player holds no hourglass of the run (the area is about to remove it): nobody is handed one
local last = elsewhere('Last')
F.alliance(chief, { last }, false)
for slot in pairs(chief.items) do
    chief.items[slot] = nil
end

check(not xi.bots.backReady(last), '7. a player without an hourglass of the run brings nobody in')
arrives(last)
check(#last:findItems(GLASS) == 0 and registered() == 7, '7. and a member beside it gets none')

-- an hourglass of an earlier run dropped for the new one: the game's "it threw its clearance away" is not run for it
local tidy = overrides['xi.dynamis.onGlassDrop']
E.tidying = chief.id
tidy(chief, {})
check(#dropped == 0, '7. the old hourglass the entry drops for the new one does not put the member out')
E.tidying = nil
tidy(chief, {})
check(#dropped == 1, '7. an hourglass the member drops itself is the game\'s business, as before')

-- (fix 4, item 8) "!bots come <name>" into another area asks the entry first, as the recruit and line-up paths do: a bot
-- that may not be in the run stays where it is (one guarded hook; nothing without alliance_entry.lua)
do
    local f = assert(io.open(string.format('%s/modules/custom/lua/bots.lua', root), 'rb'))
    local src = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local from = assert(src:find("elseif action == 'come' then", 1, true), 'bots.lua: the come branch')
    local to = assert(src:find("elseif action == 'invite' then", from, true), 'bots.lua: the end of the come branch')
    local branch = src:sub(from, to)
    local asks = branch:find('entry.mayFollow(bot, player)', 1, true)
    local moves = branch:find('setPos(', 1, true)
    check(asks ~= nil and moves ~= nil and asks < moves, '8. !bots come asks entry.mayFollow before it moves the bot into another area')
    check(branch:find('local entry = xi.alliance and xi.alliance.entry', 1, true) ~= nil and branch:find('if entry and entry.mayFollow and not', 1, true) ~= nil,
        '8. and the hook does nothing when alliance_entry.lua is not loaded')
end

-----------------------------------
-- 9. the waiver allianceStory (custom/v2/member.lua M.WAIVERS): waived under both presets as shipped; set off, the area's
--    own entry check (entry_era.lua checkEntryRequirements: here the Vial of Shrouded Sand) is asked of each member
-----------------------------------
local vialKey = xi.keyItem.VIAL_OF_SHROUDED_SAND
local boss = F.char({ name = 'Boss', zone = ENTRY })
local plain, vial, been = F.char({ name = 'Plain', bot = true, zone = ENTRY }), F.char({ name = 'Vialed', bot = true, zone = ENTRY }),
    F.char({ name = 'Been', bot = true, zone = ENTRY, party = 2 })
vial:addKeyItem(vialKey)
been:setCharVar(info.enteredVar, 1)
F.alliance(boss, { plain, vial, been }, true)

for _, preset in ipairs({ 'comforts', 'normal' }) do
    F.preset = preset
    check(E.waived('allianceStory'), string.format('9. %s: story access is waived as shipped', preset))
end

F.preset = 'normal'
F.waive('allianceStory', false)
check(not E.waived('allianceStory'), '9. a GM set it off: not waived')
newRun(boss, F.now + 400)
boss:addKeyItem(vialKey)
goIn(boss)
check(boss.zone == AREA, '9. the player, who has the story access, goes in')
check(#plain:findItems(GLASS) == 0 and not xi.dynamis.isParticipant(ENTRY, plain.id), '9. not waived: Plain, without the Vial, gets no hourglass')
check(linesWith(boss, 'Stay outside (it has not unlocked this Dynamis): Plain.') == 1, '9. and the player is told why: ' .. tostring(boss.lines[#boss.lines]))
check(kept(vial) and kept(been), '9. one with the Vial, and one that has been in this area before, go in')
check(linesWith(boss, '2 of your members hold an hourglass') == 1, '9. two come in with the player')

-- called during the run: one without the story access is not let in, said once
plain.zone = xi.zone.PORT_JEUNO
boss.lines = {}
check(not xi.bots.backReady(plain) and #boss.lines == 0, '9. a later call: it is not let in (the reason was said at the entrance)')
local other = F.char({ name = 'Other', bot = true, zone = xi.zone.PORT_JEUNO })
other.controller, other.group = boss, boss.group
check(not E.mayFollow(other) and linesWith(boss, 'Stay outside (it has not unlocked this Dynamis): Other.') == 1, '9. a new latecomer without it: kept out, said')

-- waived again (the preset): it comes and gets its hourglass inside, and has entered the area for good
F.waive('allianceStory', nil)
check(E.waived('allianceStory') and xi.bots.backReady(other), '9. back to the preset (waived): it may come')
other.zone = AREA
ejected = {}
check(kept(other) and #ejected == 0 and other:getCharVar(info.enteredVar) == 1, '9. waived: it gets its hourglass inside, and the area counts it as entered')

-- (review N1) who called a lined-up bot counts for that run only: in a later run of the same player it has no hourglass and
-- no controller, so the area's check gives it none and the old call is forgotten
check(E.owners[lined.id] ~= nil, '10. the call of a lined-up bot is kept for its run')
chief.zone = ENTRY
newRun(chief, F.now + 900)
chief.zone = AREA
lined.zone = AREA
lined:setAccountVar('[DYNA]lockout', 0) -- (nothing else would keep it out)
ejected = {}
check(not kept(lined), '10. a later run: the bot called into an earlier one gets no free hourglass')
check(E.owners[lined.id] == nil, '10. and the earlier call is forgotten')

F.finish('test_alliance_entry_dynamis')
