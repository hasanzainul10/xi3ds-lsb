-- Realistic travel: the player's access as the route finder's ctx (travel_ctx.lua). A stand-in player
-- and the world's settings: Home Point and Survival Guide teleports and the points touched (the teleport bits), Hardcore
-- and Era rows (no fast travel, their own switches), outposts, the Jeuno warper, passes and the license, mounts, the
-- speeds, the key items, missions and the Chateau check the route needs, a battlefield, the member's level, the ships'
-- clock, keeping per player, the cache key, and the stricter of two players for co-op. No server.
--   luajit test_travel_ctx.lua <server root>
local root = assert(arg[1], 'usage: test_travel_ctx.lua <server root>')
package.path = string.format('%s/?.lua;%s', root, package.path)
local passed, failed = 0, 0
local realPrint = print

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        realPrint(string.format('FAIL: %s', label))
    end
end

print = function()
end

function VanadielTime()
    return 777
end

local rows = {} -- [player id] = the Hardcore row (late/hardcore.lua)
xi =
{
    settings =
    {
        main = { HOMEPOINT_TELEPORT = 1, ENABLE_SURVIVAL_GUIDE = 1, JEUNO_OP_WARP = 0, MOUNTS = 1 },
        map  = { BASE_SPEED = 40, MOUNT_SPEED = 80 },
    },
    teleport = { type = { HOMEPOINT = 1, SURVIVAL = 2 } },
    nation   = { SANDORIA = 0, BASTOK = 1, WINDURST = 2 },
    keyItem  =
    {
        AIRSHIP_PASS = 1, AIRSHIP_PASS_FOR_KAZHAM = 2, CHOCOBO_LICENSE = 3, CERULEAN_CRYSTAL = 4, BARGE_TICKET = 5,
        HOLLA_GATE_CRYSTAL = 6, DEM_GATE_CRYSTAL = 7, LIGHT_OF_HOLLA = 20, LIGHT_OF_DEM = 21, LIGHT_OF_MEA = 22,
    },
    mission  =
    {
        log_id = { SANDORIA = 0, COP = 6 },
        area   = { [0] = 'sandoria', [6] = 'cop' },
        id     =
        {
            sandoria = { THE_HEIR_TO_THE_LIGHT = 15 },
            cop      =
            {
                THE_LOST_CITY = 30, BELOW_THE_ARKS = 11, THE_MOTHERCRYSTALS = 12, THE_SECRETS_OF_WORSHIP = 43,
                DESIRES_OF_EMPTINESS = 52, GARDEN_OF_ANTIQUITY = 81, WHEN_ANGELS_FALL = 83,
            },
        },

        getVar = function(player, log, id, name)
            return player.vars[string.format('%d:%d:%s', log, id, name)] or 0
        end,
    },
    hardcore =
    {
        rateFor = function(player, key)
            local row = rows[player:getID()]
            return row and row[key] or nil
        end,

        noFastTravel = function(player)
            local row = rows[player:getID()]
            return row ~= nil and row['main.HOMEPOINT_TELEPORT'] == 0
        end,
    },
    conquest =
    {
        canTeleportToOutpost = function(player, region)
            return player.outposts[region] == true
        end,
    },
}

local function person(id)
    local p =
    {
        id = id, nation = 0, rank = 1, current = 0, status = 1, keys = {}, done = {}, hp = {}, guides = {},
        outposts = {}, bf = nil, vars = {},
    }
    function p:getID()
        return self.id
    end

    function p:getNation()
        return self.nation
    end

    function p:getRank()
        return self.rank
    end

    function p:getCurrentMission()
        return self.current
    end

    function p:getMissionStatus()
        return self.status
    end

    function p:hasCompletedMission(log, mission)
        return self.done[string.format('%d:%d', log, mission)] == true
    end

    function p:hasKeyItem(ki)
        return self.keys[ki] == true
    end

    function p:hasTeleport(kind, bitIndex, set)
        local list = kind == xi.teleport.type.HOMEPOINT and self.hp or self.guides
        return list[string.format('%d:%d', bitIndex, set)] == true
    end

    function p:getCharVar(name)
        return name == '[HC]Mode' and self.hardcore or 0
    end

    function p:getBattlefield()
        return self.bf
    end

    return p
end

local access = require('modules/custom/lua/travel_ctx')
local data = require('modules/custom/lua/travel_data')

-- the Home Point and guide indexes the stand-in touched
local hpIndex = next(data.homepoints)
local guideIndex, guide = next(data.guides)

local you = person(1)
you.hp[string.format('%d:%d', hpIndex % 32, math.floor(hpIndex / 32))] = true
you.guides[string.format('%d:%d', guide.index - 1, guide.group - 1)] = true
you.outposts[3] = true
you.keys[xi.keyItem.CHOCOBO_LICENSE] = true
you.keys[xi.keyItem.CERULEAN_CRYSTAL] = true
you.keys[xi.keyItem.BARGE_TICKET] = true
you.done['6:30'] = true

you.keys[xi.keyItem.HOLLA_GATE_CRYSTAL] = true

local ctx = access.forPlayer(you, 37)
check(ctx.teleports.HOLLA and not ctx.teleports.DEM, 'Teleport spells: by the gate crystals held')
do
    local other = person(77)
    other.keys[xi.keyItem.HOLLA_GATE_CRYSTAL], other.keys[xi.keyItem.DEM_GATE_CRYSTAL] = true, true
    local both = access.stricter(ctx, access.forPlayer(other, 37))
    check(both.teleports.HOLLA and not both.teleports.DEM, '... co-op: only where both may go')
    rows[77] = { ['main.HOMEPOINT_TELEPORT'] = 0 }
    local off = access.forPlayer(other, 37)
    check(not off.homepointWarp and off.teleports.DEM, '... still there with the Home Points off')
    other.hardcore = 2
    check(next(access.forPlayer(other, 37).teleports) == nil, '... Steel and Silver: no teleports')
    rows[77] = nil
end

check(ctx.level == 37 and ctx.now == 777, 'the member\'s level and the ships\' clock (VanadielTime)')
check(ctx.homepointWarp and ctx.homepoints[hpIndex] and not ctx.homepoints[hpIndex + 1], 'Home Points: on, the one touched')
check(ctx.guideWarp and ctx.guides[guideIndex] and not ctx.guides[guideIndex + 1], 'Survival Guides: on, the one registered')
check(ctx.nation == 0 and ctx.outposts[3] and not ctx.outposts[0], 'the nation and the outposts it may warp to')
check(not ctx.jeunoWarper and not ctx.airshipPass and not ctx.kazhamPass and ctx.chocoboLicense, 'warper off, no passes, license')
check(ctx.mounts and ctx.runSpeed == 4 and ctx.rideSpeed == 8, 'mounts on, run 4, ride 8 (the world\'s speeds / 10)')
check(ctx.keyItems.CERULEAN_CRYSTAL and ctx.keyItems.BARGE_TICKET and not ctx.keyItems.MOONGATE_PASS,
    'the key items and tickets the route needs, as held')
check(ctx.missions['COP.THE_LOST_CITY'] and not ctx.missions['COP.THE_MOTHERCRYSTALS'], 'the missions the route needs, as done')
check(not ctx.access.chateau, 'the Chateau gate: a rank 1 San d\'Orian may not pass')
check(ctx.inBattlefield == nil and type(ctx.key) == 'string', 'not in a battlefield; a key')

-- the Chateau rule (Northern_San_dOria/Zone.lua)
you.rank = 2
access.forget()
check(access.forPlayer(you, 37).access.chateau, 'rank 2 San d\'Orian: the Chateau opens')
you.current, you.status = xi.mission.id.sandoria.THE_HEIR_TO_THE_LIGHT, 0
access.forget()
check(not access.forPlayer(you, 37).access.chateau, '... not before the Rites of Succession scene')
you.nation, you.rank, you.current, you.status = 1, 2, 0, 1
access.forget()
check(not access.forPlayer(you, 37).access.chateau, 'a rank 2 Bastokan without mission 2-3: no')
you.done['1:5'] = true
access.forget()
check(access.forPlayer(you, 37).access.chateau, '... with it: yes')
you.nation, you.rank, you.done['1:5'] = 0, 1, nil

-- The Chains of Promathia doors: while their mission is under way, from its stage on, and once it is done
do
    local pilgrim = person(88)
    local cop = xi.mission.id.cop
    local function open(name, current, vars)
        pilgrim.current, pilgrim.vars = current, vars or {}
        access.forget()
        return access.forPlayer(pilgrim, 30).access[name] == true
    end

    check(not open('telepoint_holla', 0), 'Promyvion: closed before Below the Arks')
    check(not open('telepoint_holla', cop.BELOW_THE_ARKS), '... and before its first scene')
    local started = { ['6:11:Status'] = 1 }
    check(open('telepoint_holla', cop.BELOW_THE_ARKS, started) and open('telepoint_mea', cop.BELOW_THE_ARKS, started),
        'Below the Arks: every crag open')
    local holla = { ['6:11:Status'] = 1, ['6:11:Option'] = 1 }
    check(open('telepoint_holla', cop.BELOW_THE_ARKS, holla), '... with Holla\'s memory: Holla')
    check(not open('telepoint_dem', cop.BELOW_THE_ARKS, holla), '... and no other')
    local dem = { ['6:12:Option'] = 2 }
    pilgrim.keys[xi.keyItem.LIGHT_OF_HOLLA] = true
    check(open('telepoint_dem', cop.THE_MOTHERCRYSTALS, dem) and open('telepoint_holla', cop.THE_MOTHERCRYSTALS, dem) and
        not open('telepoint_mea', cop.THE_MOTHERCRYSTALS, dem), 'The Mothercrystals: the one under way and the ones done')
    pilgrim.done['6:12'] = true
    check(open('telepoint_mea', cop.THE_LOST_CITY), 'The Mothercrystals done: all')

    check(not open('vahzl', cop.THE_SECRETS_OF_WORSHIP) and open('vahzl', cop.DESIRES_OF_EMPTINESS), 'Vahzl: from 5-2 on')
    check(not open('sacrarium', cop.THE_SECRETS_OF_WORSHIP) and
        open('sacrarium', cop.THE_SECRETS_OF_WORSHIP, { ['6:43:Status'] = 1 }), 'the Sacrarium: from 4-3\'s first scene on')
    check(not open('huxzoi', cop.GARDEN_OF_ANTIQUITY, { ['6:81:Status'] = 1 }) and
        open('huxzoi', cop.GARDEN_OF_ANTIQUITY, { ['6:81:Status'] = 2 }), 'Hu\'Xzoi: once 8-1 has let the player in')
    check(not open('ruhmet_back', cop.WHEN_ANGELS_FALL), 'the Garden\'s way back: not before 8-3\'s last stage')
    pilgrim.done['6:83'] = true
    check(open('ruhmet_back', 0), '... and once it is done')
end

you.done['6:30'] = true

-- keeping, and the key
access.forget()
local first = access.forPlayer(you, 30, nil, 100)
you.keys[xi.keyItem.AIRSHIP_PASS] = true
check(not access.forPlayer(you, 30, nil, 101).airshipPass, 'within KEEP_S: the kept access (one read for many members)')
check(access.forPlayer(you, 30, nil, 100 + access.KEEP_S).airshipPass, '... after KEEP_S: read again')
check(access.forPlayer(you, 30, nil, 200).key ~= first.key, 'a new pass: a new key')
check(access.forPlayer(you, 31, nil, 200).key ~= access.forPlayer(you, 30, nil, 200).key, 'another level: another key')
check(access.forPlayer(you, 30, 1, 200).key == access.forPlayer(you, 30, 2, 200).key, 'the ships\' clock is not in the key')
check(access.forPlayer(you, 30, nil, 50).airshipPass, 'a clock that went back: read again')

-- Hardcore, Era, settings
rows[1] = { ['main.HOMEPOINT_TELEPORT'] = 0, ['main.ENABLE_SURVIVAL_GUIDE'] = 0, ['main.MOUNTS'] = 0 }
access.forget()
ctx = access.forPlayer(you, 30)
check(not ctx.homepointWarp and not ctx.guideWarp and not ctx.mounts, 'Steel / Silver / Era row: no warps, no mounts')
rows[1] = nil
xi.settings.main.HOMEPOINT_TELEPORT, xi.settings.main.MOUNTS, xi.settings.main.JEUNO_OP_WARP = 0, nil, 1
xi.settings.map.BASE_SPEED = 50
access.forget()
ctx = access.forPlayer(you, 30)
check(not ctx.homepointWarp and ctx.guideWarp, 'world Home Points off, guides on')
check(ctx.mounts and ctx.jeunoWarper and ctx.runSpeed == 5, 'mounts missing: on (mounts.lua); warper on; run speed 5')
xi.settings.main.HOMEPOINT_TELEPORT, xi.settings.main.MOUNTS, xi.settings.main.JEUNO_OP_WARP = 1, 1, 0
xi.settings.map.BASE_SPEED = 40
you.bf = {}
access.forget()
check(access.forPlayer(you, 30).inBattlefield, 'in a battlefield: ctx.inBattlefield')
you.bf = nil

-- the areas of an expansion the world has off (RESTRICT_CONTENT on, ENABLE_<TAG> off): no stop, no destination
local S_AREA, COP_AREA, OLD_AREA = 80, 24, 230 -- (Southern San d'Oria [S], Lufaise Meadows, Southern San d'Oria)
check(access.forPlayer(you, 30).contentOff == nil, 'no content restriction: nothing is off')
local main = xi.settings.main
main.RESTRICT_CONTENT, main.ENABLE_COP, main.ENABLE_TOAU, main.ENABLE_WOTG, main.ENABLE_SOA = 1, 1, 1, 0, 0
access.forget()
local off = access.forPlayer(you, 30).contentOff
check(off[S_AREA] and not off[COP_AREA] and not off[OLD_AREA], 'WotG off: the past areas are off, the others are not')
main.ENABLE_WOTG, main.ENABLE_COP = 1, false
access.forget()
off = access.forPlayer(you, 30).contentOff
check(not off[S_AREA] and off[COP_AREA] and not off[OLD_AREA], 'WotG on, Promathia off (false as 0): the other way round')
main.RESTRICT_CONTENT = 0
access.forget()

-- co-op: the stricter of the two
local other = person(2)
other.nation = 2
other.outposts[3], other.outposts[5] = true, true
other.keys[xi.keyItem.AIRSHIP_PASS] = true
rows[2] = { ['main.MOUNTS'] = 0 }
access.forget()
local mine, theirs = access.forPlayer(you, 30), access.forPlayer(other, 30)
local both = access.stricter(mine, theirs)
check(both.nation == 0 and both.outposts[3] and not both.outposts[5], 'co-op: your nation, the outposts both may use')
check(both.airshipPass and not both.chocoboLicense and not both.mounts, 'co-op: passes both hold, mounts only if both')
check(not both.homepoints[hpIndex], 'co-op: Home Points both touched (the other none)')
check(both.level == 30 and both.key ~= mine.key, 'co-op: the member\'s level, its own key')
check(access.stricter(mine, nil) == mine, 'no other player: as it is')
theirs.inBattlefield = true
check(access.stricter(mine, theirs).inBattlefield == nil, 'co-op: the other player\'s battlefield is not where it goes')

realPrint(string.format('test_travel_ctx: %d passed, %d failed', passed, failed))
