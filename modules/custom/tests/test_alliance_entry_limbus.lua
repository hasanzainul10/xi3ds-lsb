-- Alliances, step A7: Limbus for the members of an alliance (custom/lua/alliance_entry.lua). The key items a battlefield
-- asks of everyone are read as scripts/globals/battlefield.lua checkRequirements reads them; a member without them waits
-- outside (the wrap around custom/v2/arena.lua AR.tick), one with them goes on to arena.lua, which enters it; Sagheera
-- sells a member its Cosmo-Cleanse by her own rules (price, wait); and xi.alliance.entry.inside lists who is not inside.
--   luajit test_alliance_entry_limbus.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_entry_limbus.lua <server root>')
local F = dofile(root .. '/modules/custom/tests/alliance_entry_fixture.lua')(root)
local check = F.check

local sagheera = {}
local overrides = F.load({ ['xi.zones.Port_Jeuno.npcs.Sagheera.onEventFinish'] = function(player, csid) sagheera[#sagheera + 1] = csid end })
local E = F.entry
local talk = overrides['xi.zones.Port_Jeuno.npcs.Sagheera.onEventFinish']
check(talk ~= nil, 'the module overrides Sagheera\'s onEventFinish')

-- the battlefields: Limbus contents are made by Limbus:new (scripts/globals/limbus.lua), which sets Limbus as metatable
Limbus = {}
Limbus.__index = Limbus
local COSMO, RED, BLACK, WHITE = xi.keyItem.COSMO_CLEANSE, xi.keyItem.RED_CARD, xi.keyItem.BLACK_CARD, xi.keyItem.WHITE_CARD
local SW, CENTRAL, BCNM = 1290, 1296, 32
xi.battlefield.contents[SW]      = setmetatable({ requiredKeyItems = { COSMO, RED, message = 1 } }, Limbus)
xi.battlefield.contents[CENTRAL] = setmetatable({ requiredKeyItems = { COSMO, { RED, BLACK }, message = 1 } }, Limbus)
xi.battlefield.contents[BCNM]    = { requiredKeyItems = { xi.keyItem.ZEPHYR_FAN } }

xi.dynamis.isValidDynamisZone = function(zone) return zone == xi.zone.DYNAMIS_BASTOK end

local function fight(id, area)
    return { getID = function() return id end, getArea = function() return area or 1 end }
end

local function linesWith(player, text)
    local n = 0
    for _, line in ipairs(player.lines) do
        n = n + (line:find(text, 1, true) and 1 or 0)
    end

    return n
end

local APOLLYON = xi.zone.APOLLYON
local player = F.char({ name = 'Sprinkles', zone = APOLLYON })
local koten  = F.char({ name = 'Koten', bot = true, zone = APOLLYON })
local mira   = F.char({ name = 'Mira', bot = true, zone = APOLLYON, party = 2 })
local oriel  = F.char({ name = 'Oriel', bot = true, zone = APOLLYON, party = 3 })
F.alliance(player, { koten, mira, oriel }, true)

-----------------------------------
-- 1. the key items a battlefield asks of everyone
-----------------------------------
check(#E.missingKeys(koten, xi.battlefield.contents[SW]) == 2, '1. nothing held: Cosmo-Cleanse and the card are missing')
koten:addKeyItem(COSMO)
check(E.missingKeys(koten, xi.battlefield.contents[SW])[1] == RED, '1. the card alone is missing')
koten:addKeyItem(BLACK)
check(#E.missingKeys(koten, xi.battlefield.contents[SW]) == 1, '1. SW Apollyon: a Black Card is the wrong card')
check(#E.missingKeys(koten, xi.battlefield.contents[CENTRAL]) == 0, '1. Central Apollyon: either card will do')
check(#E.missingKeys(mira, { requiredKeyItems = { COSMO, onlyInitiator = true } }) == 0, '1. asked of the one who starts it only: nothing for a member')
check(#E.missingKeys(mira, {}) == 0, '1. a battlefield without key items')

-----------------------------------
-- 2. at the entrance. The key items are waived as shipped (allianceLimbusKeys, custom/v2/member.lua M.WAIVERS):
--    nothing is asked of a member, as in a single party
-----------------------------------
player.battlefield = fight(CENTRAL)
mira:addKeyItem(COSMO)
check(E.waived('allianceLimbusKeys'), '2. the key items are waived as shipped (allianceLimbusKeys, "Squadmate comforts")')
F.preset = 'normal'
check(E.waived('allianceLimbusKeys'), '2. and under "Normal rules"')
F.preset = 'comforts'
check(E.keptOut(oriel, player) == nil and E.keptOut(mira, player) == nil, '2. bypassed: no member is kept out for key items')
-- (the places go to your own party first: a member of party 3 lets parties 1 and 2 ask before it)
local stOriel = {}
check(xi.v2.arena.tick(oriel, stOriel, player) == true and #F.arenaTicks == 0, '2. party 3 waits its turn: your own party goes in first')
F.now = F.now + 2 * E.TURN
check(xi.v2.arena.tick(oriel, stOriel, player) == false and #F.arenaTicks == 1 and #player.lines == 0, '2. bypassed: arena.lua enters it, nobody is told to wait')
E.TURN = 0 -- (the checks below look at one member at a time: no waiting for its party's turn)
check(F.arenaTicks[1].lost == E.LOST, '2. bypassed: the far-away rule is still lifted for an alliance')
F.arenaTicks = {}

-- not waived (a GM set it off), the world on "Normal rules": who lacks them waits outside, who holds them goes on to arena.lua
F.waive('allianceLimbusKeys', false)
F.preset = 'normal'
mira.engaged = true
local stKoten, stMira, stOriel = {}, {}, {}
check(xi.v2.arena.tick(koten, stKoten, player) == false and #F.arenaTicks == 1, '2. Koten holds both: arena.lua takes its turn (it enters it)')
check(xi.v2.arena.tick(mira, stMira, player) == true and #F.arenaTicks == 1, '2. Mira has no card: it waits, arena.lua is not asked')
check(stMira.arenaTold ~= nil and linesWith(player, 'Waiting outside (they do not hold black card or red card): Mira.') == 1, '2. the player is told what Mira lacks')
check(mira.engaged == false and F.stopped[#F.stopped] == mira.id, '2. Mira stands still')
xi.v2.arena.tick(mira, stMira, player)
xi.v2.arena.tick(oriel, stOriel, player)
check(linesWith(player, 'red card): Mira') == 1, '2. said once')
check(linesWith(player, 'Waiting outside (they do not hold cosmo cleanse, black card or red card): Oriel.') == 1, '2. Oriel lacks both')

-- the far-away rule of arena.lua is off for an alliance while arena.lua runs, and back afterwards
check(F.arenaTicks[1].lost == E.LOST and xi.v2.arena.LOST == 45, '2. AR.LOST is lifted for the member\'s turn only')
F.arenaError = true
local ok = pcall(xi.v2.arena.tick, koten, stKoten, player)
F.arenaError = nil
check(not ok and xi.v2.arena.LOST == 45, '2. an error in arena.lua reaches bots.lua, and AR.LOST is back')

-- (fix 4, item 1) arena.lua's "waits outside" in a formed alliance goes to alliance.lua's one line for many (A.notice)
do
    local noticed = {}
    local tellOutside = xi.v2.arena.tellOutside
    xi.alliance.notice = function(who, key, text, name)
        noticed[#noticed + 1] = string.format(text, name)
    end

    F.outsideWhy = 'there is no room for more in this battlefield'
    xi.v2.arena.tick(koten, {}, player)
    xi.v2.arena.tick(oriel, {}, player)
    F.outsideWhy = nil
    check(#noticed == 2 and noticed[1] == '[Squad] Waiting outside (there is no room for more in this battlefield): Koten.',
        '2. "waits outside" goes to the one line for many: ' .. tostring(noticed[1]))
    check(xi.v2.arena.tellOutside == tellOutside, '2. and arena.lua says it itself again afterwards')
    xi.alliance.notice = nil
end

-- inside already, its own battlefield run, no leader, another area: arena.lua as before
local before = #F.arenaTicks
mira.battlefield = fight(CENTRAL)
check(xi.v2.arena.tick(mira, {}, player) == false and #F.arenaTicks == before + 1, '2. one that is inside is not asked for key items again')
mira.battlefield = nil
check(xi.v2.arena.tick(oriel, { bf = {} }, player) == false, '2. a bot on its own battlefield run is left alone')
check(xi.v2.arena.tick(oriel, {}, nil) == false, '2. no leader: arena.lua')
check(F.arenaTicks[#F.arenaTicks].lost == 45, '2. and with its own AR.LOST')

-- a battlefield that is not Limbus: key items are not asked of members (nothing gives them one)
player.battlefield = fight(BCNM)
check(E.keptOut(oriel, player) == nil, '2. another battlefield with key items: members enter as before')

-- one party, no alliance: as before
player.battlefield = fight(CENTRAL)
F.alliance(player, { koten, mira, oriel }, false)
before = #F.arenaTicks
check(xi.v2.arena.tick(oriel, {}, player) == false and #F.arenaTicks == before + 1, '2. no alliance: no key items asked, arena.lua as before')
check(F.arenaTicks[#F.arenaTicks].lost == 45, '2. no alliance: AR.LOST as before')
F.alliance(player, { koten, mira, oriel }, true)

-----------------------------------
-- 3. who is inside (the ready check)
-----------------------------------
koten.battlefield = fight(CENTRAL)
mira.battlefield = fight(CENTRAL, 2)
local missing = E.inside(player)
check(#missing == 2 and missing[1] == mira and missing[2] == oriel, '3. Koten is inside; Mira (another area of it) and Oriel are not')
mira.battlefield = fight(CENTRAL)
oriel.battlefield = fight(CENTRAL)
check(#E.inside(player) == 0, '3. everyone inside')
player.battlefield = nil
check(#E.inside(player) == 0, '3. no battlefield, not Dynamis: nobody is missing')
player.zone, koten.zone = xi.zone.DYNAMIS_BASTOK, xi.zone.DYNAMIS_BASTOK
missing = E.inside(player)
check(#missing == 2 and missing[1] == mira, '3. Dynamis: who is not in the area')

-----------------------------------
-- 4. Sagheera: the members beside you buy their own Cosmo-Cleanse
-----------------------------------
local JEUNO = xi.zone.PORT_JEUNO
for _, c in ipairs({ player, koten, mira, oriel }) do
    c.zone, c.keys, c.battlefield = JEUNO, {}, nil
end

local PRICE = xi.settings.main.COSMO_CLEANSE_BASE_COST
koten.gil, mira.gil, oriel.gil, player.gil = PRICE + 500, PRICE - 1, PRICE * 2, 100000
oriel:setCharVar('Cosmo_Cleanse_TIME', F.now - 70 * 3600) -- (its last Limbus entry: 70 of 71 hours ago)

-- waived (as shipped): Sagheera sells the player its own, nothing more
F.waive('allianceLimbusKeys', nil)
player.lines = {}
player:addKeyItem(COSMO)
talk(player, E.SAGHEERA_MENU, 0)
check(sagheera[1] == E.SAGHEERA_MENU, '4. Sagheera\'s own handler still runs')
check(not koten:hasKeyItem(COSMO) and koten.gil == PRICE + 500 and #player.lines == 0, '4. bypassed: no member buys, nothing is said')
player:delKeyItem(COSMO)
F.waive('allianceLimbusKeys', false)

-- the player holds none: nobody buys
player.lines = {}
talk(player, E.SAGHEERA_MENU, 0)
check(not koten:hasKeyItem(COSMO) and #player.lines == 0, '4. the player holds no Cosmo-Cleanse: nothing happens')

player:addKeyItem(COSMO)
talk(player, E.SAGHEERA_MENU + 1, 0)
check(not koten:hasKeyItem(COSMO), '4. another event of hers: nothing happens')
talk(player, E.SAGHEERA_MENU, 0)
check(koten:hasKeyItem(COSMO) and koten.gil == 500, '4. Koten buys its own with its own gil')
check(not mira:hasKeyItem(COSMO) and mira.gil == PRICE - 1 and player.gil == 100000, '4. Mira is 1 gil short: none, and the player\'s gil is not touched')
check(not oriel:hasKeyItem(COSMO) and oriel.gil == PRICE * 2, '4. Oriel\'s own wait is not over: none')
check(linesWith(player, 'Cosmo-Cleanse (bought): Koten.') == 1, '4. said: who bought')
check(linesWith(player, string.format('Cosmo-Cleanse (short of gil, it costs %d): Mira.', PRICE)) == 1, '4. said: who is short of gil')
check(linesWith(player, 'Cosmo-Cleanse (must wait 1 more hours): Oriel.') == 1, '4. said: who must wait')

-- again an hour later, Mira has been given gil: only what is new is said
F.now = F.now + 3600
mira.gil = PRICE
player.lines = {}
talk(player, E.SAGHEERA_MENU, 0)
check(mira:hasKeyItem(COSMO) and mira.gil == 0 and oriel:hasKeyItem(COSMO), '4. later: Mira and Oriel buy theirs')
check(#player.lines == 1 and linesWith(player, 'Cosmo-Cleanse (bought): Mira, Oriel.') == 1, '4. Koten, who holds one, is not named again')

-- a member in another area; the switch that lets the player pay
koten.keys, koten.gil, koten.zone = {}, 0, xi.zone.APOLLYON
mira.keys, mira.gil = {}, 10
player.lines = {}
E.COSMO_PLAYER_PAYS = true
talk(player, E.SAGHEERA_MENU, 0)
E.COSMO_PLAYER_PAYS = false
check(not koten:hasKeyItem(COSMO) and linesWith(player, 'Cosmo-Cleanse (not here): Koten.') == 1, '4. a member in another area buys nothing')
check(mira:hasKeyItem(COSMO) and mira.gil == 0 and player.gil == 100000 - (PRICE - 10), '4. with the switch on the player pays what a member is short of')

-- members go free (the world's preset "Squadmate comforts"): no gil, no wait of its own
koten.keys, koten.gil, koten.zone = {}, 7, JEUNO
mira.keys, mira.gil = {}, 0
oriel.keys = {}
oriel:setCharVar('Cosmo_Cleanse_TIME', F.now - 3600)
F.preset = 'comforts'
player.lines = {}
local gilBefore = player.gil
talk(player, E.SAGHEERA_MENU, 0)
check(koten:hasKeyItem(COSMO) and mira:hasKeyItem(COSMO) and koten.gil == 7 and player.gil == gilBefore, '4. comforts: a member gets its Cosmo-Cleanse and nobody pays')
check(oriel:hasKeyItem(COSMO), '4. comforts: its own 71 hour wait does not keep it out')
check(#player.lines == 1 and linesWith(player, 'Cosmo-Cleanse (given): Koten, Mira, Oriel.') == 1, '4. comforts: said in one line')
F.preset = 'normal'

-- one party, no alliance: members need no key items there, so nobody buys
F.alliance(player, { koten, mira, oriel }, false)
koten.zone, koten.gil, koten.keys = JEUNO, PRICE, {}
player.lines = {}
talk(player, E.SAGHEERA_MENU, 0)
check(not koten:hasKeyItem(COSMO) and koten.gil == PRICE and #player.lines == 0, '4. no alliance: nothing is bought, nothing is said')

-----------------------------------
-- 5. the waiver allianceStory at a battlefield that is not Limbus (alliance formed): waived as shipped, members enter
--    as before; set off, the content's own check (battlefield.lua checkRequirements, here its mission) is asked of each
-----------------------------------
local missionFight = 2001
local asked = {}
xi.battlefield.contents[missionFight] =
{
    entryNpcs = { 'Burning_Circle' },
    checkRequirements = function(self, who, npc, isRegistrant)
        asked[#asked + 1] = { who = who:getName(), npc = npc:getName(), registrant = isRegistrant }
        return who:getCharVar('MissionDone') == 1
    end,
}
local dais = xi.zone.BALGAS_DAIS
for _, c in ipairs({ player, koten, mira, oriel }) do
    c.zone, c.battlefield, c.lines = dais, nil, {}
end

mira:setCharVar('MissionDone', 1)
player.battlefield = fight(missionFight)
F.alliance(player, { koten, mira, oriel }, true)
F.preset = 'normal'
F.arenaTicks = {}
check(E.waived('allianceStory') and not E.noStory(koten, player), '5. waived ("Normal rules" as shipped): nothing is asked')
check(xi.v2.arena.tick(koten, {}, player) == false and #F.arenaTicks == 1 and #asked == 0, '5. waived: arena.lua enters it')

F.waive('allianceStory', false)
local stK = {}
check(xi.v2.arena.tick(koten, stK, player) == true and #F.arenaTicks == 1, '5. not waived: Koten has not done the mission, it waits outside')
check(asked[1].who == 'Koten' and asked[1].npc == 'Burning_Circle' and asked[1].registrant == false, '5. asked as a party member at the entry marker')
check(linesWith(player, '[Squad] Waiting outside (it has not unlocked this battlefield): Koten.') == 1, '5. the player is told')
xi.v2.arena.tick(koten, stK, player)
check(linesWith(player, 'unlocked this battlefield') == 1, '5. said once')
check(xi.v2.arena.tick(mira, {}, player) == false and #F.arenaTicks == 2, '5. Mira has done it: arena.lua enters it')
F.alliance(player, { koten, mira, oriel }, false)
check(not E.noStory(koten, player), '5. one party, no alliance: arena.lua as the release has it, nothing asked')
F.alliance(player, { koten, mira, oriel }, true)
player.battlefield = fight(CENTRAL)
check(not E.noStory(koten, player), '5. Limbus asks no story access (its key items are allianceLimbusKeys)')
F.waive('allianceStory', nil)

F.finish('test_alliance_entry_limbus')
