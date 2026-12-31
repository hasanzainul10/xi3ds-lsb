-----------------------------------
-- Alliances, positions (design: alliances-design.md 7.2, 7.3, 7.6, 4.6; build step A4). xi.alliance.marks
--
-- Named spots in an area, and the calls that place the members of a party or an alliance. Everything works for a single
-- party too. With no mark and no position call a member moves exactly as before: every entry point below returns at once.
--
--   !squad mark                          the marks, routes and layouts of this area, with distance and direction from you
--   !squad mark <name>                   a mark where you stand
--   !squad mark <name> <who>             a mark where a monster, NPC or member stands (your target when it has that name,
--                                        else the nearest with that name); in a macro: !squad mark pillar <t>
--   !squad mark delete <name>
--   !squad route <name> <marks ...>      a loop of marks, for kiting          !squad route delete <name>
--   !squad layout <name> pt1 wall, pt2 stairs, pt3 ledge                      !squad layout delete <name>
--   Reserved marks: camp (placed by !squad camp here, as before) and recovery (!squad mark recovery).
--
-- A mark is put on the nearest walkable point of the navigation mesh, and refused when there is none within SNAP yalms.
-- Marks, routes and layouts are kept per area in the working plan (xi.alliance.plan(controller).zones[zoneId]).
--
-- Calls (party chat, read by alliance_calls.lua, which calls M.CALLS; each is a standing call in alliance.lua):
--   to <mark>            the group goes there and fights from there: melee members attack what comes within MELEE_REACH
--                        of the mark, the others cast from their spot. It does not follow the player. The call names the
--                        mark: placing the mark again moves them.
--   layout <name>        every party the layout names goes to its mark; a party it does not name keeps its calls
--   away <n>             at least n yalms from the monster (a healer still steps in to reach who it must cure)
--   side / front         at the monster's side / where the tank stands
--   spread <n> / stack   at least n yalms between those members / close together
--   bring to <mark>      the main tank (or the named member) walks the monster to the mark
--   <name> kite <t> <route>   /   kite <t> around <mark> <radius>   /   kite off
--   ended by "<call> off"; "follow" ends to, layout, stack and bring, not how they stand in a fight (xi.alliance.follow)
--
-- How it reaches a member (bots.lua think, small hooks):
--   M.begin(bot, st, leader)   once a turn: st.markHold (it holds a place of its own: no pace, no "cut off from its leader"),
--                              st.markCamp (a mark is its camp this turn: the camp code walks it to its spot, rests it there
--                              and picks what it fights), st.markRun ('kite' or 'bring': M.run plays its whole turn)
--   M.turn(bot, st, leader, target, back) -> true when a position call placed it this turn (in a fight, and between fights)
--   M.run(bot, st, leader) -> true while it kites or brings a monster
--
-- For the other alliance files: M.get, M.list, M.route, M.layout, M.recoverySpot, M.readyCheck, M.planCheck, M.CALLS,
-- M.stop (a plain "stop" ends a kite), M.leaveAlone (bots.lua: a monster another member kites is left alone), M.release (the
-- player's attack or kill order on a kited monster ends the kite). Lua only.
-----------------------------------
xi = xi or {}
-- (2026-12-14) alliances switched off: alliance.lua set nothing up, and this file loads nothing
if rawget(xi, 'alliance') == nil then
    return {}
end

xi.alliance = xi.alliance or {}
-- (published as xi.alliance.marks at the end of this file: a load that stops half way leaves no table, and the hooks skip it)
local M = type(xi.alliance.marks) == 'table' and xi.alliance.marks or {}

local partyOk, partyPlay = pcall(require, 'modules/custom/lua/bots_party')
if not partyOk or type(partyPlay) ~= 'table' then
    partyPlay = nil
end

M.SNAP        = 4    -- yalms: a mark is put on walkable ground at most this far from the spot named
M.SNAP_Y      = 4    -- and at most this far above or below it
M.MAX_MARKS   = 40   -- marks in one area
M.MAX_ROUTES  = 20   -- routes in one area, and as many layouts: what a saved plan keeps (alliance_plans.lua, half its MAX_MARKS)
M.ROUTE_MARKS = 20   -- marks in one route: what a saved plan keeps (alliance_plans.lua cleanZone)
M.SPOTS_KEEP  = 2000 -- spots worked out (M.spots) before they are all dropped and worked out again
M.GAP         = 2.5  -- yalms between members standing at one mark
M.STACK_GAP   = 0.9  -- the same under "stack"
M.MELEE_REACH = 8    -- yalms from the mark: a melee member sent there attacks what comes this close
M.CAST_REACH  = 21   -- yalms from the mark: one that stays back casts on what the group fights this close
M.STEP_REACH  = 40   -- yalms from the mark: what a spell reaches with the steps a member takes for it (gambit_char_controller.cpp CastSteps), from a monster's edge
M.SHOT_REACH  = 25   -- the same for a shot: nobody steps in for one
M.ARRIVE      = 3    -- yalms from its spot: it has arrived
M.ARRIVE_WAIT = 45   -- seconds before a group says who is not there yet
M.CURE        = 20   -- yalms: a Cure's range (the plan check warns about "away" beyond it)
M.NEAR        = 1.5  -- yalms from the spot a position call gives it: close enough
M.NEAR_MELEE  = 0.8  -- the same for one that fights up close (its spot is 2 yalms from the monster)
M.AWAY        = { 3, 30 } -- the least and the most "away <n>" takes
M.POS_FRONT   = 5    -- !squad position <slot> front (SQUAD_POS_<id>, after normal 0, behind 1, ta 2, withyou 3, tank 4)
M.POS_SIDE    = 6    -- !squad position <slot> side
M.POS_ANY     = 7    -- !squad position <slot> any: no direction counts for it, whatever the plan's rows say (with plans)
M.POS_AWAY    = 100  -- !squad position <slot> away <n>: 100 + n
M.FAN         = { 0, 20, -20, 40, -40 } -- degrees: several members on one side or in front fan out
M.BRING       = { at = 2.5, near = 8, lead = 10, wait = 20, giveUp = 180, held = 10 }
M.WALK_BACK   = { near = 30, most = 60, still = 4 } -- called back from a mark: it walks to you from further than this (yalms), for at most this long (s); standing still this long (s) it has no way
-- kiting (design 10.2: a band of 10-20 yalms, give up under 30% HP). It starts to run when the monster is closer than
-- `run` and stands when it is `stop` away: checked twice a second, so the monster's last step keeps it inside the band.
M.KITE =
{
    near = 10, far = 20, run = 15, stop = 19, hp = 30, reach = 4, take = 16, lost = 6, still = 4, blocked = 4, melee = 3, hold = 2,
    circleStep = 6, circleMin = 6, circleMax = 16, minRadius = 5, maxRadius = 40,
}

M.cache    = M.cache or {}    -- [controller id] = { at, slots }
M.spots    = M.spots or {}    -- [key] = { x, y, z }: where the index-th member stands at a mark
M.pending  = M.pending or {}  -- [controller id] = { group, ... }: groups on their way to a mark
M.zoneOf   = M.zoneOf or {}   -- [controller id] = the area its position calls belong to
M.kiters   = M.kiters or {}   -- [member id] = its kite
M.bringers = M.bringers or {} -- [member id] = its walk with a monster
M.toldFar  = M.toldFar or {}  -- [player, monster, mark, reach] = said already (M.staysFar)
M.regions  = M.regions or {}  -- [zone name] = Draw In regions read from the monsters' scripts

local function tell(player, text)
    if xi.squad ~= nil and type(xi.squad.say) == 'function' then
        xi.squad.say(player, text)

        return
    end

    player:printToPlayer(text)
end

-- one party chat line from a member (an answer: kept under "No squad or bot chatter")
local function say(member, line)
    if type(xi.alliance.say) == 'function' then
        xi.alliance.say(member, line)

        return
    end

    if xi.bots ~= nil and type(xi.bots.answer) == 'function' then
        xi.bots.answer(member:getID(), 4, line)
    end
end

-- every member the controller has out; without alliance.lua, the bot players of its party
local function membersOf(controller)
    if type(xi.alliance.all) == 'function' then
        return xi.alliance.all(controller) or {}
    end

    local out = {}
    for _, member in pairs(controller:getParty() or {}) do
        if
            member:getID() ~= controller:getID() and
            type(BotIsBot) == 'function' and
            BotIsBot(member:getID())
        then
            out[#out + 1] = member
        end
    end

    return out
end

local function partyOf(member)
    if type(xi.alliance.partyOf) == 'function' then
        return xi.alliance.partyOf(member) or 1
    end

    return 1
end

local function partyName(controller, n)
    if type(xi.alliance.partyName) == 'function' then
        return xi.alliance.partyName(controller, n) or string.format('pt%d', n)
    end

    return string.format('pt%d', n)
end

-- the marks, routes and layouts of one area in the controller's working plan; nil when it has none and `create` is not set
local function zoneStore(controller, zoneId, create)
    local plan
    if type(xi.alliance.plan) == 'function' and not create then
        -- (asking makes no record: a player who uses none of this keeps none)
        local c = xi.alliance.record(controller)
        plan = c and c.plan or nil
    elseif type(xi.alliance.plan) == 'function' then
        plan = xi.alliance.plan(controller)
    else
        M.ownPlans = M.ownPlans or {}
        plan = M.ownPlans[controller:getID()] or {}
        M.ownPlans[controller:getID()] = plan
    end

    if type(plan) ~= 'table' then
        return nil
    end

    plan.zones = plan.zones or {}
    local store = plan.zones[zoneId] or plan.zones[tostring(zoneId)]
    if store == nil then
        if not create then
            return nil
        end

        store = {}
        plan.zones[zoneId] = store
    end

    store.marks, store.routes, store.layouts = store.marks or {}, store.routes or {}, store.layouts or {}
    -- (2026-12-14, the owner) assign: { [party] = mark }, the mark each party was last sent to here ("To marks" sends them
    -- back). A plan from before keeps its first layout as that
    if store.assign == nil then
        local first = nil
        for name in pairs(store.layouts) do
            first = (first == nil or name < first) and name or first
        end

        store.assign = {}
        for n, markName in pairs(first ~= nil and store.layouts[first] or {}) do
            local party = xi.alliance.number(n)
            if party ~= nil then
                store.assign[party] = markName
            end
        end
    end

    return store
end

-- the spots worked out are kept by the mark's place (area, x, y, z) and the circle's centre: one that moves gets new ones,
-- and none goes stale. They are dropped only when there are many (marks moved often), not at every change of the plan
local function trimSpots()
    local count = 0
    for _ in pairs(M.spots) do
        count = count + 1
    end

    if count > M.SPOTS_KEEP then
        M.spots = {}
    end
end

-- the plan changed: alliance.lua is told, and what was worked out from it is dropped
local function changed(controller)
    M.cache[controller:getID()] = nil
    trimSpots()
    if type(xi.alliance.touch) == 'function' then
        xi.alliance.touch(controller)
    end
end

-- nil when the plan in use can keep what was just added to it, else why (alliance_plans.lua plans.room: what a saved plan
-- and the reader of the plan file hold). The caller takes the addition back, so nothing vanishes later at a restart.
local function noRoom(controller)
    local plans = rawget(xi.alliance, 'plans')
    local c = xi.alliance.record(controller)
    if type(plans) ~= 'table' or type(plans.room) ~= 'function' or c == nil then
        return nil
    end

    local ok, why = pcall(plans.room, c.plan)
    return ok and why or nil
end

-----------------------------------
-- Marks, routes, layouts: the store
-----------------------------------

-- (2026-12-14) how a mark is shown: one the game named by itself (a letter, or a letter and a digit after Z) as a capital,
-- "mark A"; a name the player gave as it is
M.shown = function(name)
    name = tostring(name or '')
    if name:match('^%a%d?$') then
        return string.format('mark %s', name:upper())
    end

    return name
end

-- (2026-12-14) the next free name the game gives a mark here: a, b ... z, then a2 ... z2, a3 ... with no gap. A name the
-- player gives must not be a word party chat skips ("a", "i", "u": M.nameProblem); the game's letters may, because a call
-- reads the word after "to" as it is (alliance_calls.lua W.tokens keeps every word), and "to a" with no mark A is still
-- talk there. nil when every name up to the most marks of an area is taken
M.nextName = function(controller, zoneId)
    local store = zoneStore(controller, zoneId, false)
    for round = 1, math.ceil(M.MAX_MARKS / 26) + 1 do
        for code = string.byte('a'), string.byte('z') do
            local name = string.char(code)
            if round > 1 then
                name = string.format('%s%d', name, round)
            end

            local taken = store ~= nil and (store.marks[name] ~= nil or store.routes[name] ~= nil or store.layouts[name] ~= nil)
            if not taken then
                return name
            end
        end
    end

    return nil
end

-- the nearest walkable point to a spot, or nil when there is none within SNAP yalms (or the area has no walking map)
M.snap = function(zone, pos)
    if zone == nil or type(zone.findClosestNavPoint) ~= 'function' then
        return nil
    end

    local ok, p = pcall(zone.findClosestNavPoint, zone, { x = pos.x, y = pos.y, z = pos.z })
    if not ok or type(p) ~= 'table' or p.x == nil then
        return nil
    end

    if
        (p.x - pos.x) ^ 2 + (p.z - pos.z) ^ 2 > M.SNAP * M.SNAP or
        math.abs(p.y - pos.y) > M.SNAP_Y
    then
        return nil
    end

    return { x = math.floor(p.x * 100 + 0.5) / 100, y = math.floor(p.y * 100 + 0.5) / 100, z = math.floor(p.z * 100 + 0.5) / 100 }
end

-- a mark's spot { x, y, z }, or nil. `camp` is the camp you set (!squad camp here) while it stands in this area, else the
-- camp the plan remembers for the area.
M.get = function(controller, zoneId, name)
    if controller == nil or type(name) ~= 'string' then
        return nil
    end

    name = string.lower(name)
    if
        name == 'camp' and
        controller:getZoneID() == zoneId and
        xi.squad ~= nil and
        type(xi.squad.campInfo) == 'function'
    then
        local ok, c = pcall(xi.squad.campInfo, controller)
        if ok and type(c) == 'table' then
            return { x = c.x, y = c.y, z = c.z }
        end
    end

    local store = zoneStore(controller, zoneId, false)
    local mark = store and store.marks[name] or nil
    if type(mark) ~= 'table' then
        return nil
    end

    return { x = mark.x, y = mark.y, z = mark.z }
end

-- the marks of an area: { { name = , x = , y = , z = }, ... } by name
M.list = function(controller, zoneId)
    local out = {}
    local store = zoneStore(controller, zoneId, false)
    local names = { camp = true }
    for name in pairs(store and store.marks or {}) do
        names[name] = true
    end

    for name in pairs(names) do
        local mark = M.get(controller, zoneId, name)
        if mark ~= nil then
            mark.name = name
            out[#out + 1] = mark
        end
    end

    table.sort(out, function(a, b)
        return a.name < b.name
    end)

    return out
end

-- a route: { names = { mark, ... }, points = { { name = , x = , y = , z = }, ... }, missing = { mark, ... } }, or nil.
-- points holds the marks that exist, in order.
M.route = function(controller, zoneId, name)
    local store = zoneStore(controller, zoneId, false)
    local names = store and type(name) == 'string' and store.routes[string.lower(name)] or nil
    if type(names) ~= 'table' then
        return nil
    end

    local route = { names = names, points = {}, missing = {} }
    for _, markName in ipairs(names) do
        local mark = M.get(controller, zoneId, markName)
        if mark ~= nil then
            mark.name = markName
            route.points[#route.points + 1] = mark
        else
            route.missing[#route.missing + 1] = markName
        end
    end

    return route
end

-- a layout: { [party number] = mark name }, or nil
M.layout = function(controller, zoneId, name)
    local store = zoneStore(controller, zoneId, false)
    local layout = store and type(name) == 'string' and store.layouts[string.lower(name)] or nil
    if type(layout) ~= 'table' then
        return nil
    end

    local out = {}
    for n, markName in pairs(layout) do
        out[xi.alliance.number(n) or n] = markName
    end

    return out
end

-- (2026-12-14) each party's mark here: { [party] = mark name } (a copy)
M.assigned = function(controller, zoneId)
    local store = zoneStore(controller, zoneId, false)
    local out = {}
    for n, name in pairs(store and store.assign or {}) do
        out[n] = name
    end

    return out
end

-- where a raised member regroups (design 4.6): the recovery mark of the area, or nil
M.recoverySpot = function(controller, zoneId)
    return M.get(controller, zoneId, 'recovery')
end

-- N, NE, E ... from one spot to another (north is +z, east is +x)
M.DIRS = { 'E', 'NE', 'N', 'NW', 'W', 'SW', 'S', 'SE' }
M.direction = function(from, to)
    local a = math.atan2(to.z - from.z, to.x - from.x)

    return M.DIRS[math.floor(a / (math.pi / 4) + 0.5) % 8 + 1]
end

-- nil when the name may be used for a new mark, route or layout here, else the reason
M.nameProblem = function(controller, zoneId, name, kind)
    if not string.match(name, '^[%a%d]+$') then
        return string.format('%s: a name is one word of letters and digits', name)
    end

    local store = zoneStore(controller, zoneId, false)
    if kind == 'mark' and store ~= nil and store.routes[name] ~= nil then
        return string.format('%s is a route here (marks and routes share their names)', name)
    end

    if kind == 'route' and store ~= nil and store.marks[name] ~= nil then
        return string.format('%s is a mark here (marks and routes share their names)', name)
    end

    -- (a name already in use here for the same thing was accepted before: placing it again is not a new name)
    local kept = store ~= nil and ((kind == 'mark' and store.marks[name]) or (kind == 'route' and store.routes[name]) or
        (kind == 'layout' and store.layouts[name])) or nil
    if kept ~= nil or type(xi.alliance.nameProblem) ~= 'function' then
        return nil
    end

    return xi.alliance.nameProblem(controller, name, kind)
end

-- the spot of a monster, NPC or member called `wanted` (any spelling of spaces): the player's target when it has that
-- name, else the nearest with that name in the area. Returns its position and its name, or nil.
M.findNamed = function(player, wanted)
    local key = string.lower(tostring(wanted)):gsub('[^%a%d]', '')
    if key == '' then
        return nil
    end

    local function fits(entity)
        local names = { entity:getName() }
        local okP, shown = pcall(function()
            return entity:getPacketName()
        end)

        if okP and shown ~= nil then
            names[#names + 1] = shown
        end

        for _, name in ipairs(names) do
            if string.lower(tostring(name)):gsub('[^%a%d]', '') == key then
                return true
            end
        end

        return false
    end

    -- "<t>" (sent unread by the Squads menu: the letter t is left of it), "it", "target": what you target
    local target = player:getCursorTarget()
    if target ~= nil and (key == 't' or key == 'it' or key == 'target') then
        return target:getPos(), target:getName()
    end

    if target ~= nil and fits(target) then
        return target:getPos(), target:getName()
    end

    local zone = player:getZone()
    local best, bestD = nil, nil
    local lists = { membersOf(player) }
    if zone ~= nil then
        lists[#lists + 1] = zone:getPlayers()
        lists[#lists + 1] = zone:getMobs()
        lists[#lists + 1] = zone:getNPCs()
    end

    for _, list in ipairs(lists) do
        for _, entity in pairs(list or {}) do
            local okS, spawned = pcall(function()
                return entity:getObjType() ~= xi.objType.MOB or entity:isSpawned()
            end)

            if
                okS and
                spawned and
                entity:getZoneID() == player:getZoneID() and
                fits(entity)
            then
                local d = player:checkDistance(entity)
                if bestD == nil or d < bestD then
                    best, bestD = entity, d
                end
            end
        end

        if best ~= nil then
            break -- (a member before a player, a player before a monster or an NPC of that name)
        end
    end

    if best == nil then
        return nil
    end

    return best:getPos(), best:getName()
end

-----------------------------------
-- !squad mark | route | layout
-----------------------------------

-- (2026-12-16, the menu shows a click at once and corrects itself by the answer) with plans: a refused mark edit says
-- squadpanel:alno|mark|<name>|-|<why> beside the line in chat; a mark placed, moved, renamed or deleted says
-- squadpanel:alok|mark|<the marks of this area now>
local function plansFor(player)
    local squad = rawget(xi, 'squad')
    return type(squad) == 'table' and type(rawget(squad, 'plansOn')) == 'function' and squad.plansOn(player) == true
end

M.markNo = function(player, name, why)
    tell(player, why)
    if plansFor(player) then
        player:printToPlayer(string.sub(string.format('squadpanel:alno|mark|%s|-|%s', string.gsub(tostring(name or '-'), '|', '/'),
            (string.gsub(tostring(why), '|', '/'))), 1, 140))
    end
end

M.markOk = function(player)
    if plansFor(player) then
        player:printToPlayer(string.format('squadpanel:alok|mark|%d', #M.list(player, player:getZoneID())))
    end
end

M.markCommand = function(player, words)
    local zoneId = player:getZoneID()
    local first = words[1]
    if first == nil or first == 'list' then
        local pos = player:getPos()
        local parts = {}
        for _, mark in ipairs(M.list(player, zoneId)) do
            local d = math.sqrt((mark.x - pos.x) ^ 2 + (mark.z - pos.z) ^ 2)
            parts[#parts + 1] = d < 1 and string.format('%s (here)', mark.name) or
                string.format('%s (%d yalms %s)', mark.name, math.floor(d + 0.5), M.direction(pos, mark))
        end

        tell(player, #parts > 0 and string.format('Marks here: %s.', table.concat(parts, ', ')) or
            'No marks in this area. !squad mark <name> places one where you stand; !squad mark <name> <monster, NPC or member> where that one stands.')
        local store = zoneStore(player, zoneId, false)
        local routes, layouts = {}, {}
        for name, names in pairs(store and store.routes or {}) do
            routes[#routes + 1] = string.format('%s (%s)', name, table.concat(names, ', '))
        end

        for name in pairs(store and store.layouts or {}) do
            local layout, spots = M.layout(player, zoneId, name), {}
            for n = 1, 3 do
                if layout[n] ~= nil then
                    spots[#spots + 1] = string.format('%s %s', partyName(player, n), layout[n])
                end
            end

            layouts[#layouts + 1] = string.format('%s (%s)', name, table.concat(spots, ', '))
        end

        table.sort(routes)
        table.sort(layouts)
        if #routes > 0 then
            tell(player, string.format('Routes: %s.', table.concat(routes, '; ')))
        end

        if #layouts > 0 then
            tell(player, string.format('Layouts: %s.', table.concat(layouts, '; ')))
        end

        return
    end

    if first == 'delete' or first == 'remove' or first == 'del' then
        local name = words[2]
        local store = zoneStore(player, zoneId, false)
        if name == 'camp' then
            M.markNo(player, name, 'The camp is lifted with !squad camp off.')

            return
        end

        if name == nil or store == nil or store.marks[name] == nil then
            M.markNo(player, name, name and string.format('No mark called %s here.', name) or 'Usage: !squad mark delete <name>')

            return
        end

        store.marks[name] = nil
        -- (2026-12-15) a party holding it comes back to you, and it is no party's mark here any more
        local back = {}
        for _, member in ipairs(membersOf(player)) do
            if xi.alliance.call(member, 'to') == name then
                back[#back + 1] = member
            end
        end

        if #back > 0 then
            M.cache[player:getID()] = nil
            xi.alliance.endCalls(player, back, { to = true })
        end

        local freed = {}
        for n, markName in pairs(store.assign) do
            if markName == name then
                store.assign[n] = nil
                freed[#freed + 1] = partyName(player, n)
            end
        end

        table.sort(freed)
        local used = {}
        for routeName, names in pairs(store.routes) do
            for _, markName in ipairs(names) do
                if markName == name then
                    used[#used + 1] = string.format('route %s', routeName)

                    break
                end
            end
        end

        for layoutName, layout in pairs(store.layouts) do
            for _, markName in pairs(layout) do
                if markName == name then
                    used[#used + 1] = string.format('layout %s', layoutName)

                    break
                end
            end
        end

        changed(player)
        local followed = #freed > 0 and string.format(' %s %s back to you.', table.concat(freed, ' and '), #freed == 1 and 'comes' or 'come') or ''
        tell(player, #used > 0 and string.format('%s deleted.%s Still named by: %s.', M.shown(name), followed, table.concat(used, ', ')) or
            string.format('%s deleted.%s', M.shown(name), followed))
        M.markOk(player)

        return
    end

    -- (2026-12-14) "!squad mark rename a pillar": a mark the game named (or any) gets a name of yours; the parties sent to it,
    -- the parties' marks, routes and layouts follow
    if first == 'rename' then
        local from, to = words[2], words[3]
        local store = zoneStore(player, zoneId, false)
        if from == nil or to == nil or words[4] ~= nil then
            M.markNo(player, from, 'Usage: !squad mark rename <mark> <new name>')

            return
        elseif store == nil or store.marks[from] == nil or from == 'camp' then
            M.markNo(player, from, string.format('No mark called %s here.', from))

            return
        end

        local why = M.nameProblem(player, zoneId, to, 'mark')
        if why == nil and store.marks[to] ~= nil then
            why = string.format('%s is a mark here already', to)
        end

        if why ~= nil then
            M.markNo(player, from, string.format('Not renamed: %s.', why))

            return
        end

        store.marks[to], store.marks[from] = store.marks[from], nil
        store.marks[to].game = nil -- (renamed: the player's own mark now, it stays until he deletes it)
        for n, markName in pairs(store.assign) do
            store.assign[n] = markName == from and to or markName
        end

        for _, names in pairs(store.routes) do
            for i, markName in ipairs(names) do
                names[i] = markName == from and to or markName
            end
        end

        for _, layout in pairs(store.layouts) do
            for n, markName in pairs(layout) do
                layout[n] = markName == from and to or markName
            end
        end

        local sent = {}
        for _, member in ipairs(membersOf(player)) do
            if xi.alliance.call(member, 'to') == from then
                sent[#sent + 1] = member
            end
        end

        if #sent > 0 then
            xi.alliance.setCall(player, sent, 'to', to)
        end

        changed(player)
        tell(player, string.format('%s is called %s now.', M.shown(from), to))
        M.markOk(player)

        return
    end

    local name = first
    if name == 'camp' then
        M.markNo(player, name, 'The camp mark is placed with !squad camp here (one camp, as before).')

        return
    end

    local why = name ~= 'recovery' and M.nameProblem(player, zoneId, name, 'mark') or nil
    if why ~= nil then
        M.markNo(player, name, string.format('Mark not placed: %s.', why))

        return
    end

    local pos, where = player:getPos(), 'where you stand'
    if words[2] ~= nil then
        local wanted = table.concat(words, ' ', 2)
        local found, foundName = M.findNamed(player, wanted)
        if found == nil then
            M.markNo(player, name, string.format('Nobody and nothing called %s in this area. (!squad mark %s alone marks where you stand.)', wanted, name))

            return
        end

        pos, where = found, string.format('at %s', (tostring(foundName):gsub('_', ' ')))
    end

    local spot = M.snap(player:getZone(), pos)
    if spot == nil then
        M.markNo(player, name, string.format('Mark not placed: no walkable ground within %d yalms of that spot.', M.SNAP))

        return
    end

    local store = zoneStore(player, zoneId, true)
    local count = 0
    for _ in pairs(store.marks) do
        count = count + 1
    end

    if store.marks[name] == nil and count >= M.MAX_MARKS then
        M.markNo(player, name, string.format('Mark not placed: %d marks is the most in one area (!squad mark delete <name>).', M.MAX_MARKS))

        return
    end

    local moved = store.marks[name] ~= nil
    store.marks[name] = spot
    local full = not moved and noRoom(player) or nil
    if full ~= nil then
        store.marks[name] = nil
        M.markNo(player, name, string.format('Mark not placed: %s.', full))

        return
    end

    changed(player)
    tell(player, string.format('Mark %s %s %s (%.1f, %.1f, %.1f).', name, moved and 'moved to' or 'placed', where, spot.x, spot.y, spot.z))
    M.markOk(player)
end

M.routeCommand = function(player, words)
    local zoneId = player:getZoneID()
    local store = zoneStore(player, zoneId, false)
    local name = words[1]
    if name == nil or name == 'list' then
        local routes = {}
        for routeName, names in pairs(store and store.routes or {}) do
            routes[#routes + 1] = string.format('%s (%s)', routeName, table.concat(names, ', '))
        end

        table.sort(routes)
        tell(player, #routes > 0 and string.format('Routes here: %s.', table.concat(routes, '; ')) or
            'No routes in this area. !squad route <name> <mark> <mark> ... names a loop of marks for kiting.')

        return
    end

    if name == 'delete' or name == 'remove' or name == 'del' then
        local which = words[2]
        if which == nil or store == nil or store.routes[which] == nil then
            tell(player, which and string.format('No route called %s here.', which) or 'Usage: !squad route delete <name>')

            return
        end

        store.routes[which] = nil
        changed(player)
        tell(player, string.format('Route %s deleted.', which))

        return
    end

    local why = M.nameProblem(player, zoneId, name, 'route')
    if why ~= nil then
        tell(player, string.format('Route not saved: %s.', why))

        return
    end

    local names = {}
    for i = 2, #words do
        if M.get(player, zoneId, words[i]) == nil then
            tell(player, string.format('Route not saved: no mark called %s here.', words[i]))

            return
        end

        names[#names + 1] = words[i]
    end

    if #names < 2 then
        tell(player, 'A route is a loop of two marks or more: !squad route <name> <mark> <mark> ...')

        return
    elseif #names > M.ROUTE_MARKS then
        tell(player, string.format('Route not saved: a route is %d marks at most.', M.ROUTE_MARKS))

        return
    end

    -- (as many as a saved plan keeps: one more would be gone, unsaid, when the plan is loaded again)
    local count = 0
    for _ in pairs(store and store.routes or {}) do
        count = count + 1
    end

    if count >= M.MAX_ROUTES and store.routes[name] == nil then
        tell(player, string.format('Route not saved: %d routes is the most in one area (!squad route delete <name>).', M.MAX_ROUTES))

        return
    end

    local routesHere = zoneStore(player, zoneId, true).routes
    local was = routesHere[name]
    routesHere[name] = names
    local full = noRoom(player)
    if full ~= nil then
        routesHere[name] = was
        tell(player, string.format('Route not saved: %s.', full))

        return
    end

    changed(player)
    tell(player, string.format('Route %s: %s, and round again.', name, table.concat(names, ', ')))
end

M.layoutCommand = function(player, words)
    local zoneId = player:getZoneID()
    local store = zoneStore(player, zoneId, false)
    local name = words[1]
    if name == nil or name == 'list' then
        local names = {}
        for layoutName in pairs(store and store.layouts or {}) do
            names[#names + 1] = layoutName
        end

        table.sort(names)
        tell(player, #names > 0 and string.format('Layouts here: %s. (!squad mark lists them with their marks.)', table.concat(names, ', ')) or
            'No layouts in this area. !squad layout <name> pt1 <mark>, pt2 <mark>, pt3 <mark> says which party stands at which mark.')

        return
    end

    if name == 'delete' or name == 'remove' or name == 'del' then
        local which = words[2]
        if which == nil or store == nil or store.layouts[which] == nil then
            tell(player, which and string.format('No layout called %s here.', which) or 'Usage: !squad layout delete <name>')

            return
        end

        store.layouts[which] = nil
        changed(player)
        tell(player, string.format('Layout %s deleted.', which))

        return
    end

    local why = M.nameProblem(player, zoneId, name, 'layout')
    if why ~= nil then
        tell(player, string.format('Layout not saved: %s.', why))

        return
    end

    -- pairs of a party and a mark: "pt1 wall", "party 2 stairs", a party's own name
    local layout, shown = {}, {}
    local i = 2
    while i <= #words do
        -- ("party nan" is a number to tonumber, and no party: xi.alliance.number)
        local word, n = words[i], nil
        local given = xi.alliance.number(words[i + 1], 1, 3)
        if word == 'party' and given ~= nil then
            n = math.floor(given)
            i = i + 1
        elseif type(xi.alliance.partyWord) == 'function' then
            n = xi.alliance.partyWord(player, word)
        end

        n = n or tonumber(string.match(word, '^pt(%d)$') or string.match(word, '^party(%d)$'))
        local markName = words[i + 1]
        if n == nil or n < 1 or n > 3 or markName == nil then
            tell(player, string.format('Layout not saved: "%s" is not a party followed by a mark. !squad layout <name> pt1 <mark>, pt2 <mark>, pt3 <mark>', word))

            return
        end

        if M.get(player, zoneId, markName) == nil then
            tell(player, string.format('Layout not saved: no mark called %s here.', markName))

            return
        end

        layout[n] = markName
        i = i + 2
    end

    for n = 1, 3 do
        if layout[n] ~= nil then
            shown[#shown + 1] = string.format('%s at %s', partyName(player, n), layout[n])
        end
    end

    if #shown == 0 then
        tell(player, 'A layout names a mark for a party or more: !squad layout <name> pt1 <mark>, pt2 <mark>, pt3 <mark>')

        return
    end

    -- (as many as a saved plan keeps, as for routes)
    local count = 0
    for _ in pairs(store and store.layouts or {}) do
        count = count + 1
    end

    if count >= M.MAX_ROUTES and store.layouts[name] == nil then
        tell(player, string.format('Layout not saved: %d layouts is the most in one area (!squad layout delete <name>).', M.MAX_ROUTES))

        return
    end

    local layoutsHere = zoneStore(player, zoneId, true).layouts
    local was = layoutsHere[name]
    layoutsHere[name] = layout
    local full = noRoom(player)
    if full ~= nil then
        layoutsHere[name] = was
        tell(player, string.format('Layout not saved: %s.', full))

        return
    end

    changed(player)
    tell(player, string.format('Layout %s: %s. (/p layout %s sends them.)', name, table.concat(shown, ', '), name))
end

-- !squad mark | route | layout ... (squad.lua passes the command's words)
M.command = function(player, action, ...)
    local words = {}
    for i = 1, select('#', ...) do
        local word = select(i, ...)
        if word ~= nil and word ~= '' then
            -- ("pt1 wall, pt2 stairs": the commas are the player's, a word is letters and digits)
            for part in string.gmatch(string.lower(tostring(word)), '[^,%s]+') do
                words[#words + 1] = part
            end
        end
    end

    if action == 'mark' then
        M.markCommand(player, words)
    elseif action == 'route' then
        M.routeCommand(player, words)
    elseif action == 'layout' then
        M.layoutCommand(player, words)
    end
end

-----------------------------------
-- The camp (squad.lua hooks): the reserved mark, and its readiness checks across the alliance
-----------------------------------

-- !squad camp here / move: the plan remembers the camp of this area as the mark `camp`. Only for a player who has a plan
-- already: a camp alone starts nothing here (the mark `camp` finds the camp that stands without it)
M.campPlaced = function(player)
    if xi.squad == nil or type(xi.squad.campInfo) ~= 'function' then
        return
    end

    if type(xi.alliance.record) == 'function' and xi.alliance.record(player) == nil then
        return
    end

    local ok, c = pcall(xi.squad.campInfo, player)
    if not ok or type(c) ~= 'table' then
        return
    end

    zoneStore(player, player:getZoneID(), true).marks.camp = { x = c.x, y = c.y, z = c.z }
    changed(player)
end

-- the camp waits for all three parties: the members of the other parties are added to the list it checks (bodiesOnly: only
-- squadmates, as SQUAD_CAMPX.mates lists them)
M.campWiden = function(player, list, bodiesOnly)
    if type(xi.alliance.formed) ~= 'function' or not xi.alliance.formed(player) then
        return
    end

    local have = {}
    for _, member in ipairs(list) do
        have[member:getID()] = true
    end

    for _, member in ipairs(membersOf(player)) do
        if
            not have[member:getID()] and
            member:getZoneID() == player:getZoneID() and
            (not bodiesOnly or SQUAD_CAMPX.isBody(member))
        then
            list[#list + 1] = member
        end
    end
end

-- what the camp waits for, with the party that holds up the next pull in front ("pt2: waiting for Koten: ...")
M.campWaitText = function(player, key, text)
    if type(xi.alliance.formed) ~= 'function' or not xi.alliance.formed(player) then
        return text
    end

    local id = tonumber(string.match(tostring(key), '^%a+(%d+)$'))
    local member = id and GetPlayerByID(id) or nil
    if member == nil then
        return text
    end

    return string.format('%s: %s', partyName(player, partyOf(member)), text)
end

-----------------------------------
-- !squad position <slot> front | side | away <n> (squad.lua hooks): kept as SQUAD_POS_<id> like the other choices
-----------------------------------

M.positionChoice = function(word, arg)
    if word == 'front' then
        return M.POS_FRONT
    elseif word == 'side' then
        return M.POS_SIDE
    elseif word == 'any' then
        return M.POS_ANY
    elseif word ~= 'away' then
        return nil
    end

    local n = xi.alliance.number(arg, M.AWAY[1], M.AWAY[2])
    if n == nil then
        return nil
    end

    return M.POS_AWAY + math.floor(n)
end

M.positionWord = function(value)
    if value == M.POS_FRONT then
        return 'front'
    elseif value == M.POS_SIDE then
        return 'side'
    elseif value == M.POS_ANY then
        return 'any'
    elseif value >= M.POS_AWAY then
        return string.format('away %d', value - M.POS_AWAY)
    end

    return nil
end

M.positionText = function(value)
    local text = 'stands where its job usually stands'
    if value == M.POS_FRONT then
        text = 'stands in front of the monster in a fight, where the tank stands'
    elseif value == M.POS_SIDE then
        text = 'stands at the monster\'s side in a fight'
    elseif value == M.POS_ANY then
        text = 'stands in any direction of the monster in a fight'
    elseif value >= M.POS_AWAY then
        text = string.format('keeps at least %d yalms from the monster in a fight (a healer still steps in to reach who it must cure)',
            value - M.POS_AWAY)
    end

    return text
end

-----------------------------------
-- Where a member stands at a mark
-----------------------------------

-- the offset of the index-th member around a spot: the first on it, then rings of 6, 12, 18 ... `gap` yalms apart
M.ringSpot = function(index, gap)
    if index <= 1 then
        return 0, 0
    end

    local ring, first = 1, 2
    while index >= first + ring * 6 do
        first = first + ring * 6
        ring = ring + 1
    end

    local a = (index - first) * 2 * math.pi / (ring * 6) + (ring - 1) * math.pi / 6

    return math.cos(a) * ring * gap, math.sin(a) * ring * gap
end

-- that spot on walkable ground: the ring spot when it is on the walking map and can be walked to from the mark, else
-- closer to the mark, else the mark itself
M.slotSpot = function(zone, zoneId, mark, index, gap)
    local key = string.format('%d:%.1f:%.1f:%.1f:%d:%.1f', zoneId, mark.x, mark.y, mark.z, index, gap)
    local kept = M.spots[key]
    if kept ~= nil then
        return kept
    end

    local spot = { x = mark.x, y = mark.y, z = mark.z }
    local dx, dz = M.ringSpot(index, gap)
    if index > 1 and zone ~= nil and type(zone.findClosestNavPoint) == 'function' then
        for _, f in ipairs({ 1, 0.5 }) do
            local want = { x = mark.x + dx * f, y = mark.y, z = mark.z + dz * f }
            local ok, p = pcall(zone.findClosestNavPoint, zone, want)
            local near = ok and type(p) == 'table' and p.x ~= nil and
                (p.x - want.x) ^ 2 + (p.z - want.z) ^ 2 <= 1 and math.abs(p.y - want.y) <= 3
            local okR, reach = true, true
            if near and type(zone.canReach) == 'function' then
                okR, reach = pcall(zone.canReach, zone, mark, p)
            end

            if near and okR and reach then
                spot = { x = p.x, y = p.y, z = p.z }

                break
            end
        end
    elseif index > 1 then
        spot = { x = mark.x + dx, y = mark.y, z = mark.z + dz }
    end

    M.spots[key] = spot

    return spot
end

-- the mark a member is sent to: its `to` call, else its party's mark in the layout it was called into
M.markOf = function(member, controller)
    local to = xi.alliance.call(member, 'to')
    if to ~= nil then
        return to
    end

    local layoutName = xi.alliance.call(member, 'layout')
    if layoutName == nil then
        return nil
    end

    local layout = M.layout(controller, member:getZoneID(), layoutName)

    return layout and layout[partyOf(member)] or nil
end

-- who stands where: { [member id] = { mark = name, index = place among those at that mark, gap = yalms } }, worked out once
-- a second for all of a controller's members
M.slots = function(controller)
    local id, now = controller:getID(), os.time()
    local kept = M.cache[id]
    if kept ~= nil and kept.at == now and kept.slots ~= nil then
        return kept.slots
    end

    local slots, counts = {}, {}
    for _, member in ipairs(membersOf(controller)) do
        local name = member:getZoneID() == controller:getZoneID() and M.markOf(member, controller) or nil
        if name ~= nil then
            counts[name] = (counts[name] or 0) + 1
            local gap = M.GAP
            local spread = xi.alliance.number(xi.alliance.call(member, 'spread'))
            -- (2026-12-17, plans) the row Ranged spacing counts at a mark too; 0: close together
            local spacing = xi.alliance.number(xi.alliance.call(member, 'spacing'))
            if xi.alliance.call(member, 'stack') ~= nil then
                gap = M.STACK_GAP
            elseif spacing ~= nil then
                gap = math.max(spacing, M.STACK_GAP)
            elseif spread ~= nil and spread > gap then
                gap = spread
            end

            slots[member:getID()] = { mark = name, index = counts[name], gap = gap }
        end
    end

    M.cache[id] = { at = now, slots = slots }

    return slots
end

-----------------------------------
-- Arrivals: a group sent to a mark says once that it is there ("pt3: at ledge")
-----------------------------------

-- the who of a call as the player said it, for the line a group answers with
M.whoText = function(controller, who)
    if type(who) ~= 'table' or #who == 0 then
        return 'all'
    end

    local parts = {}
    for _, sel in ipairs(who) do
        local words = {}
        if sel.party ~= nil then
            words[#words + 1] = partyName(controller, sel.party)
        end

        if sel.job ~= nil then
            for jobName, jobId in pairs(xi.job or {}) do
                if jobId == sel.job then
                    words[#words + 1] = string.lower(jobName)
                end
            end
        end

        if sel.role ~= nil then
            words[#words + 1] = sel.role
        end

        if sel.name ~= nil then
            words[#words + 1] = sel.name
        end

        parts[#parts + 1] = #words > 0 and table.concat(words, ' ') or 'all'
    end

    return table.concat(parts, ' and ')
end

-- these members were sent to a mark: they will say when they are there
M.expect = function(controller, members, markName, prefix)
    if #members == 0 then
        return
    end

    local group = { ids = {}, arrived = {}, mark = markName, prefix = prefix, at = os.time(), count = #members }
    for _, member in ipairs(members) do
        group.ids[member:getID()] = true
    end

    local list = M.pending[controller:getID()] or {}
    -- (a member called again leaves the group it was in: the new call answers for it)
    for i = #list, 1, -1 do
        local old = list[i]
        for memberId in pairs(group.ids) do
            if old.ids[memberId] then
                old.ids[memberId], old.arrived[memberId] = nil, nil
                old.count = old.count - 1
            end
        end

        if old.count <= 0 then
            table.remove(list, i)
        end
    end

    list[#list + 1] = group
    M.pending[controller:getID()] = list
end

-- one member's turn at its mark: it is there or not; its group answers once when all are, or says who is not after a while
M.arrival = function(bot, st, leader)
    local list = M.pending[leader:getID()]
    if list == nil then
        return
    end

    -- (its place at the mark, not st.campSpot: bots.lua moves that to where a member stands when it cannot get any
    -- closer, and a member stuck short of the mark counted as arrived)
    local id, now = bot:getID(), os.time()
    local at, spot = bot:getPos(), st.markCamp and st.markCamp.spot or st.campSpot
    local here = spot ~= nil and (at.x - spot.x) ^ 2 + (at.z - spot.z) ^ 2 <= M.ARRIVE * M.ARRIVE
    for i = #list, 1, -1 do
        local group = list[i]
        if group.ids[id] and here then
            group.arrived[id] = true
        end

        local there, late = 0, {}
        for memberId in pairs(group.ids) do
            local member = GetPlayerByID(memberId)
            if member ~= nil and M.markOf(member, leader) ~= group.mark then
                -- called back or sent elsewhere since: the group neither waits for it nor names it
                group.ids[memberId], group.arrived[memberId] = nil, nil
                group.count = group.count - 1
            elseif group.arrived[memberId] or member == nil or member:isDead() then
                there = there + 1
            elseif #late < 3 then
                late[#late + 1] = member:getName()
            end
        end

        -- (a group answers on the turn of one of its own members; one nobody is left in is forgotten)
        local line
        if group.ids[id] and there >= group.count then
            line = string.format('at %s', M.shown(group.mark))
        elseif group.ids[id] and now - group.at >= M.ARRIVE_WAIT then
            line = string.format('%s not at %s yet', table.concat(late, ', '), M.shown(group.mark))
        end

        if line ~= nil or group.count <= 0 then
            table.remove(list, i)
        end

        if line ~= nil and (group.count == 1 or type(xi.alliance.answer) ~= 'function') then
            say(bot, line)
        elseif line ~= nil then
            xi.alliance.answer(leader, { bot }, string.format('%s: %s', group.prefix, line))
        end
    end

    if #list == 0 then
        M.pending[leader:getID()] = nil
    end
end

-----------------------------------
-- The member's turn (bots.lua think)
-----------------------------------

local function oops(bot, err)
    if os.time() >= (M.errorAt or 0) then
        M.errorAt = os.time() + 30
        print(string.format('[alliance-marks] %s: %s', bot:getName(), tostring(err)))
    end
end

-- the controller went to another area: marks belong to an area, so the calls that hold a place there end (to, layout,
-- bring, kite). Where a member stands around the monster or among the others (away, side, front, spread, stack) is no
-- place of an area: those calls go along, until "<call> off"
M.leftArea = function(controller)
    local all = membersOf(controller)
    if type(xi.alliance.endCalls) == 'function' then
        xi.alliance.endCalls(controller, all, { to = true, layout = true, bring = true, kite = true })
    end

    M.pending[controller:getID()] = nil
    M.cache[controller:getID()] = nil

    -- (2026-12-17) the place rows of the plan's Defaults and of the tactics that are on name marks by their names: in an area that
    -- has the mark they hold again (alliance_calls.lua C.enteredArea)
    local calls = rawget(xi.alliance, 'calls')
    if type(calls) == 'table' and type(calls.enteredArea) == 'function' then
        calls.enteredArea(controller)
    end
end

M.decide = function(bot, st, leader)
    local controllerId, zoneId = leader:getID(), bot:getZoneID()
    if M.zoneOf[controllerId] ~= leader:getZoneID() then
        if M.zoneOf[controllerId] ~= nil then
            M.leftArea(leader)
        end

        M.zoneOf[controllerId] = leader:getZoneID()
    end

    -- (2026-12-15) a kiter that falls ends its kite: the others may fight the monster again (M.leaveAlone)
    if bot:isDead() and xi.alliance.call(bot, 'kite') ~= nil then
        M.kiters[bot:getID()] = nil
        xi.alliance.endCalls(leader, { bot }, { kite = true })
        say(bot, 'kite broken')
    end

    if leader:getZoneID() ~= zoneId or bot:isDead() then
        return
    end

    if xi.alliance.call(bot, 'kite') ~= nil then
        st.markHold, st.markRun = true, 'kite'

        return
    end

    if xi.alliance.call(bot, 'bring') ~= nil then
        st.markHold, st.markRun = true, 'bring'

        return
    end

    if st.mode == 'stay' then
        return -- ("stay" was said after: it stays where it is)
    end

    local slot = M.slots(leader)[bot:getID()]
    local mark = slot and M.get(leader, zoneId, slot.mark) or nil
    if mark == nil then
        return -- (no call, or its mark was deleted: it follows; the call still shows in the status)
    end

    local spot = M.slotSpot(bot:getZone(), zoneId, mark, slot.index, slot.gap)
    local back = partyPlay ~= nil and type(partyPlay.stayBack) == 'function' and partyPlay.stayBack(bot) == true
    local real = nil
    if xi.squad ~= nil and type(xi.squad.campInfo) == 'function' then
        local okC, c = pcall(xi.squad.campInfo, leader)
        real = okC and type(c) == 'table' and c or nil
    end

    -- the mark is its camp this turn (bots.lua: it walks to its camp spot, rests there, and fights what comes in reach)
    local camp = st.markCampOwn or {}
    st.markCampOwn = camp
    camp.zone, camp.x, camp.y, camp.z = zoneId, mark.x, mark.y, mark.z
    camp.fight = back and M.CAST_REACH or M.MELEE_REACH
    camp.mark, camp.back, camp.spot = slot.mark, back, spot
    camp.paused = real and real.paused or nil
    camp.waitIds = real and real.waitIds or nil
    -- The mark controls positioning, but only the puller's camp decides
    -- when the incoming monster and its links have arrived.
    camp.pullCamp = real and real.state == 'pulling' and real or nil
    camp.other = real ~= nil and (real.x ~= mark.x or real.z ~= mark.z)

    local key = string.format('%s:%.1f:%.1f:%d:%.1f', slot.mark, mark.x, mark.z, slot.index, slot.gap)
    if
        st.markSlotKey ~= key or
        st.campSpot == nil or
        st.campSpot.zone ~= zoneId or
        st.campSpot.cx ~= mark.x or
        st.campSpot.cy ~= mark.y or
        st.campSpot.cz ~= mark.z
    then
        st.markSlotKey = key
        st.campSpot = { zone = zoneId, cx = mark.x, cy = mark.y, cz = mark.z, x = spot.x, y = spot.y, z = spot.z }
        st.campNear, st.campStuck = nil, 0
    end

    st.markHold, st.markCamp = true, camp
    M.arrival(bot, st, leader)
end

-- once a turn, before the member decides anything: what holds it this turn
M.begin = function(bot, st, leader)
    st.markHold, st.markCamp, st.markRun = nil, nil, nil
    if leader == nil or type(xi.alliance.call) ~= 'function' then
        return
    end

    local ok, err = pcall(M.decide, bot, st, leader)
    if not ok then
        st.markHold, st.markCamp, st.markRun = nil, nil, nil
        oops(bot, err)
    end

    -- it holds a place of its own: it does not ride along with you (bots.lua leaves its mount alone then)
    if st.markHold and bot:hasStatusEffect(xi.effect.MOUNTED) then
        bot:delStatusEffect(xi.effect.MOUNTED)
    end

    if st.markCamp == nil then
        st.markSlotKey = nil
    end

    -- called back from a place of its own ("follow", "back", "reset", a layout that no longer names its party): it walks
    -- back to you. The pace rule (custom/v2/pace.lua) puts a follower that is 30 yalms behind for 3 seconds behind its leader
    -- at once, and a mark is often further away than that: a whole party was put behind you, on one spot. st.farSince is
    -- that rule's clock, kept at "now" while this member is on its way; it still runs faster the further behind it is. One
    -- that does not walk (no way to you, or no free place behind you where you stand) is left to that rule after a moment.
    if st.markHold then
        st.markHeld, st.markBack, st.markBackStill = true, nil, nil
    elseif st.markHeld then
        st.markHeld, st.markBack, st.markBackStill = nil, os.time() + M.WALK_BACK.most, nil
    end

    if st.markBack ~= nil then
        local now = os.time()
        if BotIsMoving(bot:getID()) then
            st.markBackStill = nil
        else
            st.markBackStill = st.markBackStill or now
        end

        if
            now >= st.markBack or
            st.mode ~= 'follow' or
            bot:isDead() or
            leader:getZoneID() ~= bot:getZoneID() or
            bot:checkDistance(leader) <= M.WALK_BACK.near or
            (st.markBackStill ~= nil and now - st.markBackStill >= M.WALK_BACK.still)
        then
            st.markBack, st.markBackStill = nil, nil
        else
            st.farSince = now
        end
    end
end

-- the position a member keeps around the monster: its calls, else its !squad position choice; nil when it has none
M.modeOf = function(bot)
    local call = xi.alliance.call
    local away, side, front = call(bot, 'away'), call(bot, 'side'), call(bot, 'front')
    local spread, stack = call(bot, 'spread'), call(bot, 'stack')
    local setting = bot:getLocalVar('SQUAD_POSITION')
    -- (2026-12-17) with plans a direction and the room between them are alliance_stand.lua's; here only "stand back" and "stack"
    local calls = rawget(xi.alliance, 'calls')
    local byRows = rawget(xi.alliance, 'stand') ~= nil and type(calls) == 'table' and type(calls.plansFor) == 'function' and
        calls.plansFor(bot, xi.alliance.controllerOf(bot)) == true
    if byRows then
        side, front, spread = nil, nil, nil
        setting = setting >= M.POS_AWAY and setting or 0
    end

    if away == nil and setting >= M.POS_AWAY then
        away = setting - M.POS_AWAY
    end

    if side == nil and front == nil and setting == M.POS_SIDE then
        side = true
    elseif side == nil and front == nil and setting == M.POS_FRONT then
        front = true
    end

    if
        away == nil and
        side == nil and
        front == nil and
        spread == nil and
        stack == nil
    then
        return nil
    end

    local bearing = (front ~= nil and 'front') or (side ~= nil and 'side') or nil

    return { away = xi.alliance.number(away), bearing = bearing, spread = xi.alliance.number(spread), stack = stack ~= nil }
end

-- this member's place among the controller's members with the same kind of position, and how many they are
M.placeAmong = function(bot, leader, kind)
    local id, now = leader:getID(), os.time()
    local kept = M.cache[id]
    if kept == nil or kept.at ~= now then
        kept = { at = now }
        M.cache[id] = kept
    end

    if kept.groups == nil then
        kept.groups = { front = {}, side = {}, spread = {}, stack = {} }
        for _, member in ipairs(membersOf(leader)) do
            local mode = member:isAlive() and M.modeOf(member) or nil
            if mode ~= nil then
                local key = (mode.stack and 'stack') or (mode.spread and 'spread') or mode.bearing
                if key ~= nil then
                    table.insert(kept.groups[key], member:getID())
                end
            end
        end
    end

    local list = kept.groups[kind] or {}
    for i, memberId in ipairs(list) do
        if memberId == bot:getID() then
            return i, #list
        end
    end

    return 1, math.max(1, #list)
end

-- the angle (from the back of the monster) of the index-th of `count` members that keep `n` yalms apart at `r` yalms from it:
-- 0, +step, -step, +2 step ...; all the way round when they do not fit an arc
M.spreadAngle = function(index, count, n, r)
    local step = 2 * math.asin(math.min(1, n / (2 * math.max(r, 0.1))))
    if count * step > 2 * math.pi then
        step = 2 * math.pi / count
    end

    local k = math.floor(index / 2)

    return (index % 2 == 0) and k * step or -k * step
end

-- the angle (from the front of the monster) of the index-th member told to stand at its side: left, right, then fanned out
M.sideAngle = function(index)
    local sign = (index % 2 == 1) and 1 or -1
    local fan = M.FAN[math.floor((index - 1) / 2) % #M.FAN + 1]

    return sign * math.rad(90 + fan)
end

-- the one the others stack on: the main tank, whoever was told to stack (2026-12-17, "plain meaning": a party without the tank
-- stacked on one of its own, away from the fight); with no tank standing here the first of them that fights up close, else the
-- first
M.stackAnchor = function(bot, leader)
    local id, now = leader:getID(), os.time()
    local kept = M.cache[id]
    if kept ~= nil and kept.at == now and kept.anchor ~= nil then
        return kept.anchor ~= 0 and GetPlayerByID(kept.anchor) or nil
    end

    local tank = type(xi.alliance.mainTank) == 'function' and xi.alliance.mainTank(leader) or nil
    -- (2026-12-17) with plans the player himself while he tanks
    local stand = rawget(xi.alliance, 'stand')
    if stand ~= nil and xi.bots.planned(bot, leader) and stand.byPlayer(leader) then
        tank = leader -- (between fights; in one: alliance_stand.lua S.gather)
    end

    local first, melee = nil, nil
    local here = tank ~= nil and tank:isAlive() and tank:getZoneID() == bot:getZoneID()
    local anchor = here and tank or nil
    for _, member in ipairs(membersOf(leader)) do
        if
            member:isAlive() and
            member:getZoneID() == bot:getZoneID() and
            xi.alliance.call(member, 'stack') ~= nil
        then
            first = first or member
            if melee == nil and not (partyPlay ~= nil and partyPlay.stayBack(member)) then
                melee = member
            end
        end
    end

    anchor = anchor or melee or first
    if kept == nil or kept.at ~= now then
        kept = { at = now }
        M.cache[id] = kept
    end

    kept.anchor = anchor and anchor:getID() or 0

    return anchor
end

-- a healer told to keep away: the member it must reach (the one the monster is on, or the most hurt of its party under
-- 75% HP) when that one is out of a Cure's range from the spot it would stand on; nil when there is none
M.cureNeed = function(bot, target, spot)
    -- (2026-12-17: a healer is who has the tick, a White Mage by its job until the player ticks)
    local healer = bot:getMainJob() == xi.job.WHM
    if type(xi.alliance.hasRole) == 'function' then
        healer = xi.alliance.hasRole(bot, 'healers') == true
    end

    if not healer then
        return nil
    end

    local need, low = nil, 75
    local hated = target:getTarget()
    local list = bot:getParty() or {}
    if hated ~= nil and hated:getID() ~= bot:getID() and hated:getHPP() < 90 then
        need, low = hated, math.min(low, hated:getHPP())
    end

    for _, member in pairs(list) do
        if
            member:getID() ~= bot:getID() and
            member:isAlive() and
            member:getZoneID() == bot:getZoneID() and
            member:getHPP() < low
        then
            need, low = member, member:getHPP()
        end
    end

    if need == nil then
        return nil
    end

    local np = need:getPos()
    if (np.x - spot.x) ^ 2 + (np.z - spot.z) ^ 2 <= (M.CURE - 2) ^ 2 then
        return nil
    end

    return np
end

-- between fights: only "stack" places it (close to the one they stack on)
M.idlePlace = function(bot, leader, mode)
    if not mode.stack then
        return false
    end

    local anchor = M.stackAnchor(bot, leader)
    if anchor == nil or anchor:getID() == bot:getID() then
        return false
    end

    if not xi.bots.isCasting(bot) then
        BotFollow(bot:getID(), anchor, 1.5)
    end

    return true
end

-- (2026-12-17, the owner) one that stands back on a mark more than CAST_REACH from the monster: with plans it stays there, and for a spell
-- that does not reach it steps in, casts and goes back (bots.lua xi.bots.castWalk). Not for the monster of an attack order: it goes to
-- that one wherever it is, and comes back to its mark after it. Too far even for that: one line says so, once for a mark and monster
M.staysFar = function(bot, st, leader, target, spot)
    if rawget(xi.alliance, 'stand') == nil or not xi.bots.planned(bot, leader) or st.order == target:getID() then
        return false
    end

    local tp = target:getPos()
    local attack = type(xi.alliance.attackNow) == 'function' and xi.alliance.attackNow(bot, leader) or nil
    local far = math.sqrt((tp.x - spot.x) ^ 2 + (tp.z - spot.z) ^ 2) - target:getHitboxSize()
    local reach = (attack ~= nil and attack.mode == 'ranged') and M.SHOT_REACH or M.STEP_REACH
    local key = string.format('%d:%d:%s:%d', leader:getID(), target:getID(), st.markCamp.mark, reach)
    if far > reach and not M.toldFar[key] then
        M.toldFar[key] = true
        say(bot, string.format('my mark %s is %d yalms from it: out of reach', M.shown(st.markCamp.mark), math.floor(far)))
    end

    return true
end

M.place = function(bot, st, leader, target, back)
    local id = bot:getID()
    if target ~= nil and st.markCamp ~= nil then
        -- (you also hold a camp somewhere else: its rules on adds count from its mark, not from that camp. The values
        -- are written as squad.lua campApply writes them, which put your camp on it earlier this turn)
        local camp = st.markCamp
        if camp.other then
            bot:setLocalVar('SQUAD_CAMP_X', math.floor(camp.x * 100 + 0.5) + 10000000)
            bot:setLocalVar('SQUAD_CAMP_Y', math.floor(camp.y * 100 + 0.5) + 10000000)
            bot:setLocalVar('SQUAD_CAMP_Z', math.floor(camp.z * 100 + 0.5) + 10000000)
        end

        -- at its mark: one that fights up close goes for what came into reach, as usual; the others cast from their spot.
        -- (2026-12-14, the owner) A formation call that acts in a fight ("away 20", "side", "front", "spread") goes along with
        -- the mark: in the fight it stands as that call says, after it back at its mark. A caster whose monster is beyond
        -- its range from the mark (Auto-assist) goes closer, as one that follows does
        local spot, at = st.campSpot or st.markCamp.spot, bot:getPos()
        local formation = M.modeOf(bot)
        local tp = target:getPos()
        local outOfRange = (tp.x - spot.x) ^ 2 + (tp.z - spot.z) ^ 2 > M.CAST_REACH * M.CAST_REACH
        local inFights = formation ~= nil and (formation.away ~= nil or formation.bearing ~= nil or formation.spread ~= nil)
        if inFights then
            -- (as one with no mark stands; its walk there, markSpot and markFail, lasts from turn to turn, so it arrives,
            -- and a spot it has no way to is noticed)
            st.markFormation = st.markFormation or {}
            st.markFormation.mode = st.mode
            return M.place(bot, st.markFormation, leader, target, back)
        elseif back and outOfRange and M.staysFar(bot, st, leader, target, spot) then
            -- (2026-12-17, the owner: the mark wins) with plans it stays on its mark at any distance, below
        elseif not back or outOfRange then
            return false
        end

        if xi.bots.isCasting(bot) then
            return true
        end

        if (at.x - spot.x) ^ 2 + (at.z - spot.z) ^ 2 > M.NEAR * M.NEAR then
            if not BotIsMoving(id) or os.time() >= (st.markMoveAt or 0) then
                st.markMoveAt = os.time() + 3
                BotMoveTo(id, spot.x, spot.y, spot.z)
            end
        elseif not BotIsMoving(id) then
            bot:lookAt(target:getPos())
        end

        return true
    end

    local mode = M.modeOf(bot)
    if mode == nil then
        return false
    end

    if target == nil then
        return M.idlePlace(bot, leader, mode)
    end

    if mode.stack then
        local anchor = M.stackAnchor(bot, leader)
        if not back or anchor == nil or anchor:getID() == id then
            return false -- (the one they stack on, and those that fight up close, stand as usual)
        end

        if not xi.bots.isCasting(bot) then
            BotFollow(id, anchor, 1.5)
        end

        return true
    end

    local tp, me = target:getPos(), bot:getPos()
    local hated = target:getTarget()
    if hated ~= nil and hated:getID() == id then
        -- the monster is on it: one that stays back stands and casts (the squad's rule), one up close fights where it is
        if not back then
            return false
        end

        if BotIsMoving(id) then
            BotStop(id)
        end

        bot:lookAt(tp)

        return true
    end

    if xi.bots.isCasting(bot) then
        return true -- (a step would break the spell)
    end

    -- how far from the monster
    local r
    if back then
        local own = partyPlay ~= nil and type(partyPlay.standOff) == 'function' and partyPlay.standOff(bot) or nil
        r = own or (xi.bots.CASTER.rows[bot:getMainJob()] or xi.bots.CASTER.default)[1]
    else
        r = math.max(1.8, math.min(target:getHitboxSize() + 0.8, bot:getMeleeRange(target) - 0.4))
    end

    -- (its usual place may be that far already, but it is held loosely: one that stands closer than "away" walks out)
    local dist = math.sqrt((me.x - tp.x) ^ 2 + (me.z - tp.z) ^ 2)
    if mode.away ~= nil and mode.away > r then
        r = mode.away
    elseif
        mode.away ~= nil and
        mode.bearing == nil and
        mode.spread == nil and
        dist >= mode.away - 0.5
    then
        return false -- (its usual place is that far, and it stands that far)
    end

    -- on which side of it
    local front = 2 * math.pi - (tp.rot / 256) * 2 * math.pi
    if hated ~= nil then
        local hp = hated:getPos()
        if (hp.x - tp.x) ^ 2 + (hp.z - tp.z) ^ 2 > 0.01 then
            front = math.atan2(hp.z - tp.z, hp.x - tp.x)
        end
    end

    local angle = math.atan2(me.z - tp.z, me.x - tp.x)
    if mode.spread ~= nil then
        local index, count = M.placeAmong(bot, leader, 'spread')
        angle = front + math.pi + M.spreadAngle(index, count, mode.spread, r)
    elseif mode.bearing == 'front' then
        local index = M.placeAmong(bot, leader, 'front')
        angle = front + math.rad(M.FAN[(index - 1) % #M.FAN + 1])
    elseif mode.bearing == 'side' then
        angle = front + M.sideAngle((M.placeAmong(bot, leader, 'side')))
    end

    local spot = { x = tp.x + math.cos(angle) * r, y = me.y, z = tp.z + math.sin(angle) * r }
    local steppedIn = false
    if mode.away ~= nil then
        -- "away" never wins over reaching the member a healer must cure: it steps in as far as it needs, and back after
        local np = M.cureNeed(bot, target, spot)
        if np ~= nil then
            local d = math.sqrt((spot.x - np.x) ^ 2 + (spot.z - np.z) ^ 2)
            spot.x, spot.z = np.x + (spot.x - np.x) * (M.CURE - 2) / d, np.z + (spot.z - np.z) * (M.CURE - 2) / d
            steppedIn = true
        end
    end

    -- "away" alone: far enough is enough, on the side it is on
    local farEnough = dist >= r - 0.5 and (not back or dist <= r + xi.bots.CASTER.tolerance)
    local awayAlone = mode.spread == nil and mode.bearing == nil
    if awayAlone and not steppedIn and farEnough then
        if not BotIsMoving(id) then
            bot:lookAt(tp)
        end

        return true
    end

    local near = back and M.NEAR or M.NEAR_MELEE
    if (me.x - spot.x) ^ 2 + (me.z - spot.z) ^ 2 <= near * near then
        st.markFail = nil
        if not BotIsMoving(id) then
            bot:lookAt(tp)
        end

        return true
    end

    -- a new order when the spot moved, or when it stands still short of it (every 2 s)
    local last, now = st.markSpot, os.time()
    local moved = last == nil or (last.x - spot.x) ^ 2 + (last.z - spot.z) ^ 2 > 1
    if moved or (not BotIsMoving(id) and now >= last.at + 2) then
        st.markSpot = { x = spot.x, z = spot.z, at = now }
        -- on the ground there (a slope, a wall in the way: the nearest walkable point)
        local ground = M.snap(bot:getZone(), spot) or spot
        local walk = type(BotCombatMoveTo) == 'function' and BotCombatMoveTo or BotMoveTo
        if walk(id, ground.x, ground.y, ground.z) then
            st.markFail = nil
        else
            st.markFail = (st.markFail or 0) + 1
        end
    end

    -- no way to that spot: one that fights up close and was only told a side goes in as usual, the others wait
    if (st.markFail or 0) >= 3 and not back and mode.away == nil then
        return false
    end

    return true
end

-- a position call placed this member this turn (true), or it stands as usual (false). target: the monster it fights, nil
-- between fights. back: it is one that stays back (bots.lua knows which branch it is in).
M.turn = function(bot, st, leader, target, back)
    if leader == nil or type(xi.alliance.call) ~= 'function' then
        return false
    end

    local ok, placed = pcall(M.place, bot, st, leader, target, back == true)
    if not ok then
        oops(bot, placed)

        return false
    end

    return placed == true
end

-----------------------------------
-- Bring: the tank walks the monster to a mark, as a puller brings one to camp
-----------------------------------

local function endBring(bot, leader, line)
    M.bringers[bot:getID()] = nil
    if type(xi.alliance.endCalls) == 'function' then
        xi.alliance.endCalls(leader, { bot }, { bring = true })
    end

    if line ~= nil then
        say(bot, line)
    end
end

M.bringTurn = function(bot, st, leader)
    local id, now = bot:getID(), os.time()
    local name = xi.alliance.call(bot, 'bring')
    local b = M.bringers[id]
    if b == nil or b.mark ~= name then
        b = { mark = name, since = now }
        M.bringers[id] = b
    end

    local mark = M.get(leader, bot:getZoneID(), name)
    if mark == nil then
        endBring(bot, leader, string.format('no mark called %s', tostring(name)))

        return false
    end

    if now - b.since > M.BRING.giveUp then
        endBring(bot, leader, string.format('could not bring it to %s', name))

        return false
    end

    -- the monster: the one it fights, else the kill target, else yours
    local mob = b.mob and GetMobByID(b.mob) or nil
    if mob == nil or not mob:isAlive() then
        mob = bot:isEngaged() and bot:getTarget() or nil
        if mob == nil and type(xi.alliance.killTarget) == 'function' then
            mob = xi.alliance.killTarget(leader)
        end

        if mob == nil and leader:isEngaged() then
            mob = leader:getTarget()
        end

        if mob == nil or not mob:isAlive() or mob:getObjType() ~= xi.objType.MOB then
            if now - b.since > M.BRING.wait then
                endBring(bot, leader, 'nothing to bring')
            end

            return false
        end

        b.mob = mob:getID()
    end

    local hated = mob:getTarget()
    if hated == nil or hated:getID() ~= id then
        return false -- (it fights as usual until the monster is on it: its own hate rules)
    end

    local me, mp = bot:getPos(), mob:getPos()
    if (me.x - mark.x) ^ 2 + (me.z - mark.z) ^ 2 <= M.BRING.at * M.BRING.at then
        b.atMark = b.atMark or now
        if
            (mp.x - mark.x) ^ 2 + (mp.z - mark.z) ^ 2 <= M.BRING.near * M.BRING.near or
            now - b.atMark >= M.BRING.held
        then
            endBring(bot, leader, string.format('at %s', name))

            return false
        end

        if BotIsMoving(id) then
            BotStop(id)
        end

        bot:lookAt(mp)

        return true
    end

    b.atMark = nil
    if xi.bots.isCasting(bot) then
        return true
    end

    -- not away from a monster that stopped coming after it
    if bot:checkDistance(mob) > M.BRING.lead then
        if BotIsMoving(id) then
            BotStop(id)
        end

        bot:lookAt(mp)

        return true
    end

    if not BotIsMoving(id) or now >= (b.moveAt or 0) then
        b.moveAt = now + 3
        b.fail = BotMoveTo(id, mark.x, mark.y, mark.z) and 0 or (b.fail or 0) + 1
        if b.fail >= 3 then
            endBring(bot, leader, string.format('no way to %s', name))

            return false
        end
    end

    return true
end

-----------------------------------
-- Kiting (design 7.2): one mode, a route. The kiter never chooses its own path.
-----------------------------------

-- does it run now? d: yalms between the kiter and the monster; going: whether it was running
M.kiteGo = function(d, going)
    if d < M.KITE.run then
        return true
    elseif d >= M.KITE.stop then
        return false
    end

    return going == true
end

-- the point of the route it runs to: the next one (the one before, when it runs the loop the other way round) once it is
-- within `reach` of this one
M.kiteNext = function(points, index, pos, reach, dir)
    local p = points[index]
    if p ~= nil and (p.x - pos.x) ^ 2 + (p.z - pos.z) ^ 2 > reach * reach then
        return index
    end

    return (index - 1 + (dir or 1)) % #points + 1
end

-- where it joins the route: on the leg it stands nearest to, towards the end of that leg that is farther from the monster
-- (never through the monster). Returns the point to run to and the way round (1: the route's order, -1: the other way).
M.kiteStart = function(points, pos, mobPos)
    local leg, legD = 1, nil
    for i, a in ipairs(points) do
        local b = points[i % #points + 1]
        local abx, abz = b.x - a.x, b.z - a.z
        local len = abx * abx + abz * abz
        local t = len > 0 and math.max(0, math.min(1, ((pos.x - a.x) * abx + (pos.z - a.z) * abz) / len)) or 0
        local d = (a.x + abx * t - pos.x) ^ 2 + (a.z + abz * t - pos.z) ^ 2
        if legD == nil or d < legD then
            leg, legD = i, d
        end
    end

    local a, b = points[leg], points[leg % #points + 1]
    if (b.x - mobPos.x) ^ 2 + (b.z - mobPos.z) ^ 2 >= (a.x - mobPos.x) ^ 2 + (a.z - mobPos.z) ^ 2 then
        return leg % #points + 1, 1
    end

    return leg, -1
end

-- a circle of `radius` yalms around a spot as route points (unsnapped): one about every circleStep yalms
M.circle = function(center, radius)
    local count = math.ceil(2 * math.pi * radius / M.KITE.circleStep)
    count = math.max(M.KITE.circleMin, math.min(M.KITE.circleMax, count))
    local points = {}
    for i = 1, count do
        local a = (i - 1) * 2 * math.pi / count
        points[i] = { x = center.x + math.cos(a) * radius, y = center.y, z = center.z + math.sin(a) * radius }
    end

    return points
end

-- the points a kite call runs: its route's marks, or the circle around its mark put on walkable ground. Returns the points,
-- or nil and the reason.
M.kitePoints = function(controller, zone, zoneId, kite)
    if type(kite) ~= 'table' then
        return nil, 'kite where? give a route or around <mark>'
    end

    if kite.route ~= nil then
        local route = M.route(controller, zoneId, kite.route)
        if route == nil then
            return nil, string.format('no route called %s', tostring(kite.route))
        end

        if #route.missing > 0 then
            return nil, string.format('route %s: no mark called %s', kite.route, route.missing[1])
        end

        if #route.points < 2 then
            return nil, string.format('route %s has no loop', kite.route)
        end

        return route.points
    end

    local center = kite.around and M.get(controller, zoneId, kite.around) or nil
    if center == nil then
        return nil, kite.around and string.format('no mark called %s', tostring(kite.around)) or 'kite where? give a route or around <mark>'
    end

    local radius = xi.alliance.number(kite.radius) or 15
    local key = string.format('circle:%d:%.1f:%.1f:%.1f', zoneId, center.x, center.z, radius)
    if M.spots[key] ~= nil then
        return M.spots[key]
    end

    local points = {}
    for _, want in ipairs(M.circle(center, radius)) do
        local p = M.snap(zone, want)
        if p ~= nil and (p.x - want.x) ^ 2 + (p.z - want.z) ^ 2 <= 4 then
            points[#points + 1] = p
        end
    end

    if #points < M.KITE.circleMin - 1 then
        return nil, string.format('no room for a circle of %d yalms around %s', radius, kite.around)
    end

    M.spots[key] = points

    return points
end

local function endKite(bot, leader, line)
    local id = bot:getID()
    M.kiters[id] = nil
    bot:setLocalVar('GAMBIT_PULLING', 0) -- (its rules run again at once: M.kiteMove held them while it ran)
    if type(xi.alliance.endCalls) == 'function' then
        xi.alliance.endCalls(leader, { bot }, { kite = true })
    end

    if BotIsMoving(id) then
        BotStop(id)
    end

    if line ~= nil then
        say(bot, line)
    end
end

-- its steps along the route, twice a second (the turn, and once between two turns): run while the monster is close, stand
-- while it is far, always to the next point of the route
M.kiteMove = function(bot)
    local id = bot:getID()
    local k = M.kiters[id]
    if k == nil or k.phase ~= 'run' or bot:isDead() then
        return
    end

    local mob = GetMobByID(k.mob)
    if mob == nil or not mob:isAlive() then
        return
    end

    local me, mp = bot:getPos(), mob:getPos()
    k.go = M.kiteGo(math.sqrt((me.x - mp.x) ^ 2 + (me.z - mp.z) ^ 2), k.go)
    -- (2026-12-15, soak S: a Red Mage kiter cast Refresh, Phalanx II, Enblizzard II and Cure IV while it ran, stood for each
    -- cast and was caught at 3 yalms) while it runs with the monster close its own rules wait, as a camp puller's do on its
    -- way back (bots.lua xi.bots.holdForPull: gambit_char_controller.cpp runs none while GAMBIT_PULLING lies ahead). Once
    -- the monster is far enough for it to stand, they run again (its Gravity, Bind, hate and support rules)
    bot:setLocalVar('GAMBIT_PULLING', k.go and os.time() + M.KITE.hold or 0)
    if not k.go then
        if BotIsMoving(id) then
            BotStop(id)
        end

        bot:lookAt(mp)
        k.blocked = 0

        return
    end

    if xi.bots.isCasting(bot) then
        return
    end

    local index = M.kiteNext(k.points, k.index, me, M.KITE.reach, k.dir)
    if index == k.index and BotIsMoving(id) then
        return
    end

    k.index = index
    local p = k.points[index]
    if BotMoveTo(id, p.x, p.y, p.z) then
        k.blocked = 0
    else
        k.blocked = (k.blocked or 0) + 1
    end
end

M.kiteTurn = function(bot, st, leader)
    local id, now = bot:getID(), os.time()
    local kite = xi.alliance.call(bot, 'kite')
    local mob = type(kite) == 'table' and kite.mob and GetMobByID(kite.mob) or nil
    if mob == nil or not mob:isAlive() or mob:getZoneID() ~= bot:getZoneID() then
        endKite(bot, leader, nil) -- (it is dead or gone: the kite is over)

        return false
    end

    local points, why = M.kitePoints(leader, bot:getZone(), bot:getZoneID(), kite)
    if points == nil then
        endKite(bot, leader, why)

        return false
    end

    local k = M.kiters[id]
    if k == nil or k.mob ~= kite.mob then
        k = { mob = kite.mob, phase = 'take', since = now, index = 1, blocked = 0 }
        M.kiters[id] = k
    end

    k.points = points
    if k.index > #points then
        k.index = 1
    end

    -- a plain "stop" (it holds the member back for a while) ends the kite too
    if bot:getLocalVar('SQUAD_FIGHT_ON_HOLD') > now or st.stopped ~= nil then
        endKite(bot, leader, k.phase == 'run' and 'kite off, bringing it back' or 'kite off')

        return false
    end

    -- when it fails: too hurt, bound or weighed down, or the route is blocked
    -- (2026-12-15, soak S: a Phalanx II cast while running read as stuck, and the kite broke) the time spent casting does not
    -- count: the clock starts again when the cast is over
    local me, mp = bot:getPos(), mob:getPos()
    if k.go and k.phase == 'run' and not xi.bots.isCasting(bot) then
        if
            k.stillFrom == nil or
            (me.x - k.stillFrom.x) ^ 2 + (me.z - k.stillFrom.z) ^ 2 > 1.5 * 1.5
        then
            k.stillFrom, k.stillAt = { x = me.x, z = me.z }, now
        end
    else
        k.stillFrom, k.stillAt = nil, nil
    end

    local stuck = k.stillAt ~= nil and now - k.stillAt >= M.KITE.still
    if
        bot:getHPP() < M.KITE.hp or
        bot:hasStatusEffect(xi.effect.BIND) or
        bot:hasStatusEffect(xi.effect.WEIGHT) or
        (k.blocked or 0) >= M.KITE.blocked or
        stuck
    then
        st.attacking = mob:getID()
        endKite(bot, leader, 'kite broken, bringing it back')

        return false
    end

    -- engaged, so its own hate rules run on the monster (the Kiting gate: ALLY_GATES, written by alliance.lua)
    st.resting = nil
    xi.bots.attackTurn(bot, st, mob)

    -- (2026-12-15, play test) while it takes the monster nothing holds it back (the Kiting gate waits for `taken`): one that
    -- fights up close goes into melee range and swings, one that stays back casts from where its spells reach
    local hated = mob:getTarget()
    local onMe = hated ~= nil and hated:getID() == id
    local back = partyPlay ~= nil and type(partyPlay.stayBack) == 'function' and partyPlay.stayBack(bot)
    local reach = back and M.KITE.take or M.KITE.melee
    if k.phase == 'take' then
        if onMe then
            k.phase, k.go, k.lostAt, k.closing = 'run', true, nil, nil
            k.index, k.dir = M.kiteStart(points, me, mp)
        elseif bot:checkDistance(mob) > reach then
            k.closing, k.since = true, now -- (the wait for its attention counts from when it is in reach)
            BotFollow(id, mob, back and M.KITE.take - 2 or M.KITE.melee / 2)
        else
            if k.closing or BotIsMoving(id) then
                k.closing = nil
                BotStop(id)
            end

            bot:lookAt(mp)
            if now - k.since >= 30 and not k.told then
                k.told = true
                say(bot, 'cannot get its attention yet')
            end
        end
    elseif not onMe then
        k.lostAt = k.lostAt or now
        if now - k.lostAt >= M.KITE.lost then
            k.phase, k.since, k.told, k.lostAt = 'take', now, nil, nil
            bot:setLocalVar('GAMBIT_PULLING', 0) -- (taking it again: its rules run, M.kiteMove held them while it ran)
        end
    else
        k.lostAt = nil
    end

    -- the Kiting gate follows the phase (alliance.lua writes ALLY_GATES from the call's `taken`): on while it runs with the
    -- monster, off while it takes it. One line the first time it has it
    local taken = k.phase == 'run'
    if (kite.taken == true) ~= taken then
        kite.taken = taken or nil
        xi.alliance.setCall(leader, { bot }, 'kite', kite)
    end

    if taken and not k.saidRun then
        k.saidRun = true
        say(bot, kite.route and string.format('I have it, running it on %s', kite.route) or
            string.format('I have it, running it around %s', tostring(kite.around)))
    end

    M.kiteMove(bot)
    if k.phase == 'run' then
        bot:timer(500, function(b)
            local okM, err = pcall(M.kiteMove, b)
            if not okM then
                oops(b, err)
            end
        end)
    end

    if partyPlay ~= nil and type(partyPlay.act) == 'function' then
        partyPlay.act(bot, st, leader, mob)
    end

    return true
end

-- a member that kites or brings a monster: its whole turn (true), or it plays as usual this turn (false)
M.run = function(bot, st, leader)
    if leader == nil or st.markRun == nil or type(xi.alliance.call) ~= 'function' then
        return false
    end

    local turn = st.markRun == 'kite' and M.kiteTurn or M.bringTurn
    local ok, busy = pcall(turn, bot, st, leader)
    if not ok then
        oops(bot, busy)

        return false
    end

    return busy == true
end

-- a plain "stop" for these members (alliance_calls.lua): a kiter lets go and brings the monster back
M.stop = function(controller, members)
    for _, member in ipairs(members or {}) do
        if
            type(xi.alliance.call) == 'function' and
            xi.alliance.call(member, 'kite') ~= nil
        then
            local k = M.kiters[member:getID()]
            endKite(member, controller, k ~= nil and k.phase == 'run' and 'kite off, bringing it back' or 'kite off')
        end
    end
end

-- (2026-12-15, play test: the tanks kept their Provoke and Flash on a kited monster, the others their weapon skills) what a
-- member fights instead of `target` when another member kites it: another monster somebody of the group fights (the player
-- included), within ORDER_LEASH of the player, else nil (it lets go). The kiter itself keeps it. bots.lua asks this for
-- every target it picks (assist, defend, camp, orders, the kill order), with alliances switched on only
M.leaveAlone = function(bot, leader, target)
    local kiter = type(xi.alliance.kitedBy) == 'function' and xi.alliance.kitedBy(leader, target:getID()) or nil
    if kiter == nil or kiter == bot:getID() then
        return target
    end

    for _, member in pairs(leader:getAlliance() or {}) do
        local other = member:getID() ~= bot:getID() and member:isEngaged() and member:getTarget() or nil
        if
            other ~= nil and
            other:getObjType() == xi.objType.MOB and
            other:isAlive() and
            xi.alliance.kitedBy(leader, other:getID()) == nil and
            leader:checkDistance(other) <= ((xi.bots and xi.bots.ORDER_LEASH) or 60)
        then
            return other
        end
    end

    return nil
end

-- (2026-12-15) the player's own word on a kited monster (an attack order, a kill order that names it) ends the kite, and the
-- members may fight it. -> true when a kite ended
M.release = function(controller, mob)
    local ended = false
    for _, member in ipairs(mob ~= nil and membersOf(controller) or {}) do
        local kite = xi.alliance.call(member, 'kite')
        if type(kite) == 'table' and kite.mob == mob:getID() then
            endKite(member, controller, nil)
            ended = true
        end
    end

    return ended
end

-----------------------------------
-- The calls (alliance_calls.lua dispatches the position words here):
--   fn(controller, members, args, who) -> answer | nil, problem | nil
-- args: the words after the call word, lower-case; args.target: the caller's target when the line had <t>.
-- The answer and the problem come without the who in front: the caller puts it there.
-----------------------------------
M.CALLS = M.CALLS or {}

-- ends these calls of these members (only a call that was on is told to the listeners)
local function clear(controller, members, keys)
    local which = {}
    for _, key in ipairs(keys) do
        which[key] = true
    end

    M.cache[controller:getID()] = nil
    xi.alliance.endCalls(controller, members, which)
end

local function set(controller, members, key, value)
    M.cache[controller:getID()] = nil
    xi.alliance.setCall(controller, members, key, value)
end

-- members sent somewhere no longer "stay" (bots.lua keeps that mode per member), and one that recovers from a Raise is
-- called in (alliance_form.lua: it rested at the recovery mark until a call reached it)
local function unstay(members)
    local form = xi.alliance.form
    for _, member in ipairs(members) do
        local st = xi.bots ~= nil and type(xi.bots.state) == 'function' and xi.bots.state(member:getID()) or nil
        if type(st) == 'table' and st.mode == 'stay' then
            st.mode = 'follow'
        end

        if type(form) == 'table' and type(form.callIn) == 'function' then
            form.callIn(member)
        end
    end
end

-- (2026-12-14, the owner) a party sent to a mark keeps it as its mark in this area: "To marks" sends it back there after
-- "follow" or "stack". Kept for a party the call reached whole (a member sent alone does not change its party's mark).
-- (code review 2026-12-15) Not by a tactic's call (alliance_calls.lua C.inTactic): a party's mark is the plan's, as the
-- player or the plan's Defaults set it, so "to marks" sends it back there when the tactic is turned off
M.remember = function(controller, members, name)
    local calls = rawget(xi.alliance, 'calls')
    if type(calls) == 'table' and calls.inTactic ~= nil then
        return
    end

    local reached, total = {}, {}
    for _, member in ipairs(members) do
        local n = partyOf(member)
        reached[n] = (reached[n] or 0) + 1
    end

    for _, member in ipairs(membersOf(controller)) do
        local n = partyOf(member)
        total[n] = (total[n] or 0) + 1
    end

    local store = zoneStore(controller, controller:getZoneID(), true)
    local kept = false
    for n, count in pairs(reached) do
        if count >= (total[n] or 0) and store.assign[n] ~= name then
            store.assign[n] = name
            kept = true
        end
    end

    if kept then
        changed(controller)
    end
end

-- (2026-12-15, the owner: "adding more hold here just keeps creating more and more marks") a mark the game named (Hold here:
-- mark.game) that nobody holds any more goes by itself: no party's mark here (assign), no member sent to it, no route or
-- layout of the player's that names it. A mark the player placed or renamed is his until he deletes it. Asked when a party
-- leaves a mark for another one; "follow" and "stack" keep a party's mark (To marks brings it back). -> the names removed
M.sweep = function(controller, zoneId)
    local store = zoneStore(controller, zoneId, false)
    if store == nil then
        return {}
    end

    local held = {}
    for _, name in pairs(store.assign) do
        held[name] = true
    end

    for _, member in ipairs(membersOf(controller)) do
        local to = xi.alliance.call(member, 'to')
        if to ~= nil then
            held[to] = true
        end
    end

    for _, names in pairs(store.routes) do
        for _, name in ipairs(names) do
            held[name] = true
        end
    end

    for _, layout in pairs(store.layouts) do
        for _, name in pairs(layout) do
            held[name] = true
        end
    end

    local gone = {}
    for name, mark in pairs(store.marks) do
        if type(mark) == 'table' and mark.game and not held[name] then
            gone[#gone + 1] = name
        end
    end

    table.sort(gone)
    for _, name in ipairs(gone) do
        store.marks[name] = nil
    end

    if #gone > 0 then
        changed(controller)
    end

    return gone
end

-- "mark B removed: nobody holds it" for the names M.sweep removed, '' for none
local function goneText(gone)
    local shown = {}
    for i, name in ipairs(gone) do
        shown[i] = M.shown(name)
    end

    if #shown == 0 then
        return ''
    end

    return string.format(' (%s removed: nobody holds it)', table.concat(shown, ', '))
end

-- members to a mark: the call "to <mark>" and what "To marks" and "stay" do with each party. -> the marks the game named that
-- nobody holds any more and were removed (M.sweep)
local function sendTo(controller, members, name, who)
    clear(controller, members, { 'layout', 'bring', 'stack' }) -- (the later call wins: "stack" said before ends)
    set(controller, members, 'to', name)
    unstay(members)
    M.remember(controller, members, name)
    M.expect(controller, members, name, M.whoText(controller, who))

    return M.sweep(controller, controller:getZoneID())
end

-- "to marks": each party goes back to the mark it was last given here (assign: { [party] = mark } instead, for a layout called
-- by a tactic, which does not change the parties' marks)
local function toMarks(controller, members, who, assign)
    local zoneId = controller:getZoneID()
    local store = zoneStore(controller, zoneId, false)
    local marks = assign or (store ~= nil and store.assign) or {}
    local groups, order = {}, {}
    for _, member in ipairs(members) do
        local n = partyOf(member)
        local name = marks[n]
        if name ~= nil and M.get(controller, zoneId, name) ~= nil then
            if groups[n] == nil then
                groups[n] = { name = name, members = {} }
                order[#order + 1] = n
            end

            table.insert(groups[n].members, member)
        end
    end

    if #order == 0 then
        return nil, 'no party has a mark here yet: Position here on a party\'s menu (or /p pt2 stay) puts one where you stand'
    end

    table.sort(order)
    local said = {}
    for _, n in ipairs(order) do
        sendTo(controller, groups[n].members, groups[n].name, { { party = n } })
        said[#said + 1] = string.format('%s %s', partyName(controller, n), M.shown(groups[n].name))
    end

    return string.format('to marks: %s', table.concat(said, ', '))
end

M.CALLS.to = function(controller, members, args, who)
    local name = args[1]
    if name == 'off' then
        clear(controller, members, { 'to', 'layout' })

        return 'following'
    end

    if name == nil then
        return nil, 'to where? name a mark (!squad mark lists them), or To marks'
    end

    if #members == 0 then
        return nil, 'nobody to send'
    end

    if name == 'marks' then
        return toMarks(controller, members, who)
    end

    local zoneId = controller:getZoneID()
    if M.get(controller, zoneId, name) == nil then
        return nil, name == 'recovery' and 'no recovery mark' or string.format('no mark called %s', name)
    end

    local gone = sendTo(controller, members, name, who)

    return string.format('to %s%s', M.shown(name), goneText(gone))
end

-- (2026-12-14, the owner: one concept, marks) "Position here" ("Hold here" until 2026-12-17) on a party's menu, and "stay" or "position here" typed: a mark where you stand, and they
-- go to it and hold it. (2026-12-15, the owner: Hold here must not breed marks) A party has one mark at a time:
--   * a mark within M.SAME yalms of you: they join it (two parties on one spot);
--   * else, a whole party whose mark here the game named and no other party holds: that mark moves here (same letter);
--   * else a new mark the game names (A, B, C ...); the mark the party leaves goes when nobody holds it any more (M.sweep).
M.SAME = 3
M.holdHere = function(controller, members, who)
    if #members == 0 then
        return nil, 'nobody to send'
    end

    local zoneId, pos = controller:getZoneID(), controller:getPos()
    local near = nil
    for _, mark in ipairs(M.list(controller, zoneId)) do
        local d = (mark.x - pos.x) ^ 2 + (mark.z - pos.z) ^ 2
        if d <= M.SAME * M.SAME and (near == nil or d < near.d) then
            near = { name = mark.name, d = d }
        end
    end

    if near ~= nil then
        local gone = sendTo(controller, members, near.name, who)

        return string.format('position at %s%s', M.shown(near.name), goneText(gone))
    end

    local spot = M.snap(controller:getZone(), pos)
    if spot == nil then
        return nil, string.format('no walkable ground within %d yalms of you: no mark placed', M.SNAP)
    end

    -- one whole party, and the mark it holds is the game's and its alone: that mark moves
    local store = zoneStore(controller, zoneId, true)
    local parties, inCall = {}, {}
    for _, member in ipairs(members) do
        parties[partyOf(member)] = true
        inCall[member:getID()] = true
    end

    local party = nil
    for n in pairs(parties) do
        party = party == nil and n or -1
    end

    local own = (party ~= nil and party > 0) and store.assign[party] or nil
    local ownMark = own ~= nil and store.marks[own] or nil
    local alone = type(ownMark) == 'table' and ownMark.game ~= nil
    for n, name in pairs(alone and store.assign or {}) do
        alone = alone and (n == party or name ~= own)
    end

    -- (nobody outside the call stands at it either)
    for _, member in ipairs(alone and membersOf(controller) or {}) do
        if not inCall[member:getID()] and xi.alliance.call(member, 'to') == own then
            alone = false
        end
    end

    if alone then
        spot.game = true
        store.marks[own] = spot
        changed(controller)
        sendTo(controller, members, own, who)

        return string.format('%s moved here, position for %s', M.shown(own), partyName(controller, party))
    end

    local count = 0
    for _ in pairs(store.marks) do
        count = count + 1
    end

    local name = M.nextName(controller, zoneId)
    if name == nil or count >= M.MAX_MARKS then
        return nil, string.format('%d marks is the most in one area: delete one in the Alliance tab, Marks (!squad mark delete <name>)', M.MAX_MARKS)
    end

    spot.game = true
    store.marks[name] = spot
    local full = noRoom(controller)
    if full ~= nil then
        store.marks[name] = nil

        return nil, full
    end

    changed(controller)
    local gone = sendTo(controller, members, name, who)

    return string.format('position at %s%s', M.shown(name), goneText(gone))
end

-- "layout <name>" (typed; the menus no longer have layouts): the parties it names take those marks as their marks here, and go
M.CALLS.layout = function(controller, members, args, who)
    local name = args[1]
    if name == 'off' then
        clear(controller, members, { 'to', 'layout' })

        return 'following'
    end

    local zoneId = controller:getZoneID()
    local layout = name and M.layout(controller, zoneId, name) or nil
    if layout == nil then
        return nil, name and string.format('no layout called %s', name) or 'which layout? (!squad layout lists them)'
    end

    for n = 1, 3 do
        if layout[n] ~= nil and M.get(controller, zoneId, layout[n]) == nil then
            return nil, string.format('layout %s: no mark called %s', name, layout[n])
        end
    end

    -- (code review 2026-12-15) a tactic's layout sends the parties there and leaves their marks as the plan has them
    local store = zoneStore(controller, zoneId, true)
    local assign = {}
    for n = 1, 3 do
        assign[n] = layout[n] or store.assign[n]
    end

    local calls = rawget(xi.alliance, 'calls')
    if type(calls) ~= 'table' or calls.inTactic == nil then
        for n = 1, 3 do
            store.assign[n] = assign[n]
        end

        changed(controller)
    end

    local answer, problem = toMarks(controller, members, who, assign)
    if answer == nil then
        return nil, problem
    end

    return string.format('layout %s: %s', name, answer)
end

M.CALLS.away = function(controller, members, args, who)
    if args[1] == 'off' then
        clear(controller, members, { 'away' })

        return 'away off'
    end

    local n = xi.alliance.number(args[1])
    if n == nil then
        return nil, 'away how far? (away 15 = at least 15 yalms from the monster)'
    end

    n = math.max(M.AWAY[1], math.min(M.AWAY[2], math.floor(n)))

    -- the main tank holds the monster: a call for a group is not for it, and the answer says so. Named alone, it goes
    local tank = type(xi.alliance.mainTank) == 'function' and xi.alliance.mainTank(controller) or nil
    local go = {}
    for _, member in ipairs(members) do
        if tank == nil or #members == 1 or member:getID() ~= tank:getID() then
            go[#go + 1] = member
        end
    end

    set(controller, go, 'away', n)
    -- (2026-12-17, review) it wins over a mark for as long as it lasts; a mark wins over a Position only. Said when it moves somebody
    local offMark = false
    for _, member in ipairs(go) do
        offMark = offMark or xi.alliance.call(member, 'to') ~= nil
    end

    local marked = offMark and ', off their marks until this ends' or ''
    if #go < #members then
        clear(controller, { tank }, { 'away' })

        return string.format('in fights, at least %d yalms from the monster%s (%s keeps it)', n, marked, tank:getName())
    end

    return string.format('in fights, at least %d yalms from the monster%s', n, marked)
end

M.CALLS.side = function(controller, members, args, who)
    if args[1] == 'off' then
        clear(controller, members, { 'side' })

        return 'side off'
    end

    clear(controller, members, { 'front' })
    set(controller, members, 'side', true)

    return 'in fights, at the monster\'s side'
end

M.CALLS.front = function(controller, members, args, who)
    if args[1] == 'off' then
        clear(controller, members, { 'front' })

        return 'front off'
    end

    if type(xi.alliance.POSITION) == 'table' then
        xi.alliance.POSITION.front = true -- (a position call as "side" is)
    end

    clear(controller, members, { 'side' })
    set(controller, members, 'front', true)

    return 'in fights, in front of the monster'
end

M.CALLS.spread = function(controller, members, args, who)
    if args[1] == 'off' then
        clear(controller, members, { 'spread' })

        return 'spread off'
    end

    local n = math.max(2, math.min(M.AWAY[2], math.floor(xi.alliance.number(args[1]) or 6)))
    clear(controller, members, { 'stack' })
    set(controller, members, 'spread', n)

    return string.format('in fights, %d yalms apart', n)
end

M.CALLS.stack = function(controller, members, args, who)
    if args[1] == 'off' then
        clear(controller, members, { 'stack' })

        return 'stack off'
    end

    -- (2026-12-14, the owner: the later call wins) "stack" after a mark: they leave it and come together; the mark is kept as
    -- their party's mark here (To marks sends them back)
    local atMark = false
    for _, member in ipairs(members) do
        atMark = atMark or xi.alliance.call(member, 'to') ~= nil or xi.alliance.call(member, 'layout') ~= nil
    end

    clear(controller, members, { 'spread', 'to', 'layout' })
    set(controller, members, 'stack', true)

    return atMark and 'stacking (their marks are kept: To marks sends them back)' or 'stacking'
end

-- true when the call named somebody (a name, a job, a role or a party), false for everyone
local function named(who)
    for _, sel in ipairs(type(who) == 'table' and who or {}) do
        if not sel.all then
            return true
        end
    end

    return false
end

M.CALLS.bring = function(controller, members, args, who)
    local name = args[1] == 'to' and args[2] or args[1]
    if name == 'off' then
        clear(controller, members, { 'bring' })

        return 'bring off'
    end

    if name == nil then
        return nil, 'bring it where? (bring to <mark>)'
    end

    if M.get(controller, controller:getZoneID(), name) == nil then
        return nil, string.format('no mark called %s', name)
    end

    -- the main tank, unless the call named who brings it
    local bringers = members
    if not named(who) then
        local tank = type(xi.alliance.mainTank) == 'function' and xi.alliance.mainTank(controller) or nil
        if tank == nil then
            return nil, 'no tank to bring it (!squad role tanks <name>, or name who brings it)'
        end

        bringers = { tank }
    end

    if #bringers == 0 then
        return nil, 'nobody to bring it'
    end

    clear(controller, bringers, { 'to', 'layout', 'kite' })
    set(controller, bringers, 'bring', name)
    for _, member in ipairs(bringers) do
        M.bringers[member:getID()] = nil
    end

    return string.format('bringing it to %s', name)
end

M.CALLS.kite = function(controller, members, args, who)
    if args[1] == 'off' then
        -- (2026-12-15, play test: "kite off, bringing it back" with nothing kited) "bringing it back" only from a kiter that
        -- had the monster; nobody kiting is said
        local had, running = false, false
        for _, member in ipairs(members) do
            if xi.alliance.call(member, 'kite') ~= nil then
                local k = M.kiters[member:getID()]
                had = true
                running = running or (k ~= nil and k.phase == 'run')
                M.kiters[member:getID()] = nil
            end
        end

        if not had then
            return nil, 'nobody is kiting'
        end

        clear(controller, members, { 'kite' })

        return running and 'kite off, bringing it back' or 'kite off'
    end

    -- one kiter: the member named, else the first of the kiters role
    local kiter = named(who) and members[1] or nil
    if kiter == nil and type(xi.alliance.role) == 'function' then
        kiter = (xi.alliance.role(controller, 'kiters') or {})[1]
    end

    if kiter == nil then
        return nil, 'who kites? name a member, or set !squad role kiters <name>'
    end

    local mob = args.target
    if mob == nil or mob:getObjType() ~= xi.objType.MOB or not mob:isAlive() then
        return nil, 'kite what? target the monster and use <t>'
    end

    -- (the client puts the monster's name where <t> was: the call handler gives the words after it as args.rest; without
    -- that the words are searched for "around" and for a route's name, from the end)
    local words = {}
    for _, word in ipairs(type(args.rest) == 'table' and args.rest or args) do
        words[#words + 1] = word
    end

    local value
    for i, word in ipairs(words) do
        if word == 'around' then
            local radius = xi.alliance.number(words[i + 2]) or 15
            radius = math.max(M.KITE.minRadius, math.min(M.KITE.maxRadius, radius))
            value = { mob = mob:getID(), around = words[i + 1], radius = radius }

            break
        end
    end

    local zoneId = controller:getZoneID()
    if value == nil then
        for i = #words, 1, -1 do
            if M.route(controller, zoneId, words[i]) ~= nil then
                value = { mob = mob:getID(), route = words[i] }

                break
            end
        end
    end

    if value == nil then
        return nil, 'kite where? give a route or around <mark>'
    end

    local points, why = M.kitePoints(controller, controller:getZone(), zoneId, value)
    if points == nil then
        return nil, why
    end

    clear(controller, { kiter }, { 'to', 'layout', 'bring' })
    set(controller, { kiter }, 'kite', value)
    unstay({ kiter })
    M.kiters[kiter:getID()] = nil
    -- (a plain "stop" holds it back for 30 seconds, and the kite reads that as a stop: this call comes after it)
    kiter:setLocalVar('SQUAD_FIGHT_ON_HOLD', 0)
    local state = type(xi.bots.state) == 'function' and xi.bots.state(kiter:getID()) or nil
    if state ~= nil then
        state.stopped = nil
    end

    -- (2026-12-15) what will happen, in the player's words: it takes the monster first (its own rules, nothing held), then runs
    -- with it; the others leave it alone meanwhile (M.leaveAlone)
    return value.route and string.format('taking it first, then kiting it on %s', value.route) or
        string.format('taking it first, then kiting it around %s', value.around)
end

-----------------------------------
-- Ready check (design 7.6): one short line per party
-----------------------------------
M.READY = { far = 30, mp = 30, hp = 60, line = 127 } -- (line: a member's chat line holds 127 bytes, alliance.lua A.SAY_MAX)
-- (2026-12-14, soak S) the main jobs with an MP pool of their own: low MP is said for these, and for any member in the healers
-- or mages role. Not for a Warrior or Thief with a sub job's small pool
M.READY_MP_JOBS = { whm = true, blm = true, rdm = true, pld = true, drk = true, smn = true, blu = true, sch = true, geo = true, run = true }

-- the lines, one per party that has members out: { { party = n, line = 'pt2: ready', members = { ... }, level = 'g' }, ... }
-- level (2026-12-14): 'r' a member is dead, out of range or not inside the battlefield with you; 'a' a member is weak or
-- short of HP or MP; 'g' ready. A missing Reraise and a two-hour on recast are said in the line only: they change no light.
M.readyLines = function(controller, members)
    local needHp, needMp, healerMp = M.READY.hp, M.READY.mp, 0
    local campx = rawget(_G, 'SQUAD_CAMPX')
    if type(campx) == 'table' and type(campx.readyHp) == 'function' then
        needHp, needMp = campx.readyHp(controller), campx.othersMp(controller)
        healerMp = controller:getCharVar('SQUAD_PULL_HEALER_MP')
    end

    local parties = {}
    for n = 1, 3 do
        parties[n] = { members = 0, notes = {}, noRr = {}, twoHour = {}, list = {}, hard = false }
    end

    -- (2026-12-14) in a battlefield or Dynamis: who is not inside with you (alliance_entry.lua), named as such
    local outside = {}
    local entry = rawget(xi.alliance, 'entry')
    if type(entry) == 'table' and type(entry.inside) == 'function' then
        local ok, missing = pcall(entry.inside, controller)
        for _, member in ipairs(ok and type(missing) == 'table' and missing or {}) do
            outside[member:getID()] = true
        end
    end

    for _, member in ipairs(members or membersOf(controller)) do
        local p = parties[partyOf(member)] or parties[1]
        local name, notes = member:getName(), {}
        p.members = p.members + 1
        p.list[p.members] = member
        if member:isDead() then
            notes[#notes + 1] = 'dead'
            p.hard = true
        elseif outside[member:getID()] then
            notes[#notes + 1] = 'not inside'
            p.hard = true
        elseif
            member:getZoneID() ~= controller:getZoneID() or
            controller:checkDistance(member) > M.READY.far
        then
            notes[#notes + 1] = 'out of range'
            p.hard = true
        else
            if member:hasStatusEffect(xi.effect.WEAKNESS) then
                notes[#notes + 1] = 'weak'
            end

            if member:getHPP() < needHp then
                notes[#notes + 1] = string.format('HP %d%%', member:getHPP())
            end

            local roles = type(xi.alliance.hasRole) == 'function'
            local healer = (roles and xi.alliance.hasRole(member, 'healers') == true) or (not roles and member:getMainJob() == xi.job.WHM)
            local usesMp = healer or M.READY_MP_JOBS[(xi.alliance.JOBS or {})[member:getMainJob()] or ''] or (roles and xi.alliance.hasRole(member, 'mages') == true)
            local need = (healer and healerMp > 0) and healerMp or needMp
            if usesMp and member:getMaxMP() > 0 and member:getMPP() < need then
                notes[#notes + 1] = string.format('MP %d%%', member:getMPP())
            end
        end

        if not member:isDead() then
            if not member:hasStatusEffect(xi.effect.RERAISE) then
                p.noRr[#p.noRr + 1] = name
            end

            if member:hasRecast(xi.recast.ABILITY, xi.recastID.SPECIAL) then
                p.twoHour[#p.twoHour + 1] = name
            end
        end

        if #notes > 0 then
            p.notes[#p.notes + 1] = string.format('%s %s', name, table.concat(notes, ', '))
        end
    end

    local lines = {}
    for n, p in ipairs(parties) do
        if p.members > 0 then
            local parts = {}
            if #p.notes > 0 then
                parts[#parts + 1] = table.concat(p.notes, '; ')
            end

            -- (fix 4) a party whose members are all fine says so first: "pt2: all ready", "pt2: all ready | no Reraise: all"
            local fine = #p.notes == 0 and not p.hard and #p.twoHour == 0
            if fine then
                parts[#parts + 1] = 'all ready'
            end

            if #p.noRr > 0 then
                parts[#parts + 1] = string.format('no Reraise: %s', #p.noRr == p.members and p.members > 1 and 'all' or table.concat(p.noRr, ', '))
            end


            if #p.twoHour > 0 then
                parts[#parts + 1] = string.format('2hr down: %s', table.concat(p.twoHour, ', '))
            end

            local line = string.format('%s: %s', partyName(controller, n), table.concat(parts, ' | '))
            if #line > M.READY.line then
                line = string.format('%s...', string.sub(line, 1, M.READY.line - 3))
            end

            -- (the Squads menu's ready light: r someone dead or not here, a someone weak or short of HP or MP, g ready)
            local level = 'g'
            if p.hard then
                level = 'r'
            elseif #p.notes > 0 then
                level = 'a'
            end

            lines[#lines + 1] = { party = n, line = line, members = p.list, level = level, fine = fine, noRr = p.noRr }
        end
    end

    return lines
end

-- "/p readycheck": each party answers with its line, said by one of its own members. The call handler has nothing left
-- to say (nil), unless nobody is out (the problem it shows).
M.readyCheck = function(controller, members)
    local lines = M.readyLines(controller, members)
    if #lines == 0 then
        return nil, 'nobody out'
    end

    -- (fix 4) every party all fine: one line for the alliance, not one per party
    local allFine = #lines > 1
    local noRr, count = {}, 0
    for _, entry in ipairs(lines) do
        allFine = allFine and entry.fine
        count = count + #entry.members
        for _, name in ipairs(entry.noRr) do
            noRr[#noRr + 1] = name
        end
    end

    if allFine then
        local line = string.format('all %d parties ready', #lines)
        if #noRr > 0 then
            line = string.format('%s | no Reraise: %s', line, #noRr == count and 'all' or table.concat(noRr, ', '))
        end

        if #line > M.READY.line then
            line = string.format('%s...', string.sub(line, 1, M.READY.line - 3))
        end

        lines = { { party = lines[1].party, line = line, members = lines[1].members } }
    end

    -- (2026-12-15, Getting up) the last line names the squad's choice, beside who has no Reraise
    if type(xi.bots.squadGetUp) == 'function' and xi.v2.party.alliancesOn() then
        local last = lines[#lines]
        local tail = string.format(' | getting up: %s', xi.bots.GETUP_WORDS[xi.bots.squadGetUp(controller)])
        if #last.line + #tail > M.READY.line then
            last.line = string.format('%s...', string.sub(last.line, 1, M.READY.line - #tail - 3))
        end

        last.line = string.format('%s%s', last.line, tail)
    end

    for _, entry in ipairs(lines) do
        if type(xi.alliance.answer) == 'function' then
            xi.alliance.answer(controller, entry.members, entry.line)
        else
            say(entry.members[1], entry.line)
        end
    end

    -- (2026-12-14, roles follow the rows) a formed alliance: what its sleepers, stunners and raisers lack in their rules, one
    -- short line each ("nobody has a Stun rule"), said by the first party
    local gaps = type(xi.alliance.ruleGaps) == 'function' and xi.alliance.ruleGaps(controller) or {}
    for _, line in ipairs(gaps) do
        if type(xi.alliance.answer) == 'function' then
            xi.alliance.answer(controller, lines[1].members, line)
        else
            say(lines[1].members[1], line)
        end
    end

    return nil
end

-----------------------------------
-- Plan check, the positions part (design 7.3). alliance_plans.lua owns !squad plan check and adds its own lines.
-----------------------------------

-- the Draw In regions of the monsters of an area, read from their scripts: a monster with one has
--   local drawInTable = { conditions = { <true when the target is drawn in>, ... }, ...
-- (King_Behemoth.lua, Tiamat.lua ...). The conditions are compiled with nothing but `target` to ask, so a script whose
-- conditions need more is left out. Returns { { name = , conditions = function(target) -> { bool, ... } }, ... }.
M.drawIn = function(zone)
    local zoneName = zone:getName()
    if M.regions[zoneName] ~= nil then
        return M.regions[zoneName]
    end

    local regions, seen = {}, {}
    for _, mob in pairs(zone:getMobs() or {}) do
        local name = mob:getName()
        if not seen[name] then
            seen[name] = true
            local file = io.open(string.format('%sscripts/zones/%s/mobs/%s.lua', M.scriptRoot or '', zoneName, name), 'rb')
            local text = file and file:read('*a') or nil
            if file ~= nil then
                file:close()
            end

            local block = text and string.match(text, 'drawInTable%s*=%s*{%s*conditions%s*=%s*(%b{})') or nil
            local chunk = block and loadstring(string.format('return function(target) return %s end', block)) or nil
            if chunk ~= nil then
                setfenv(chunk, {})
                local okC, conditions = pcall(chunk)
                if okC and type(conditions) == 'function' then
                    regions[#regions + 1] = { name = (string.gsub(name, '_', ' ')), conditions = conditions }
                end
            end
        end
    end

    M.regions[zoneName] = regions

    return regions
end

-- is this spot outside the region (the monster would draw in someone standing there)? nil when it cannot be told
M.drawnIn = function(region, pos)
    local target = {}
    function target:getXPos()
        return pos.x
    end

    function target:getYPos()
        return pos.y
    end

    function target:getZPos()
        return pos.z
    end

    function target:getPos()
        return pos
    end

    local ok, list = pcall(region.conditions, target)
    if not ok or type(list) ~= 'table' then
        return nil
    end

    for _, drawn in ipairs(list) do
        if drawn then
            return true
        end
    end

    return false
end

M.planCheck = function(controller)
    local lines = {}
    local zoneId, zone = controller:getZoneID(), controller:getZone()
    local store = zoneStore(controller, zoneId, false)
    local all = membersOf(controller)

    -- marks named by a route, a layout or a standing call that are not in this area
    local missing, said = {}, {}
    local function need(markName, by)
        if
            markName ~= nil and
            M.get(controller, zoneId, markName) == nil and
            not said[markName]
        then
            said[markName] = true
            missing[#missing + 1] = string.format('%s (%s)', markName, by)
        end
    end

    for routeName, names in pairs(store and store.routes or {}) do
        for _, markName in ipairs(names) do
            need(markName, string.format('route %s', routeName))
        end

        if #names < 3 then
            lines[#lines + 1] = string.format('Route %s has only two marks: a kiter turns back into the monster at each end.', routeName)
        end
    end

    for layoutName, layout in pairs(store and store.layouts or {}) do
        for _, markName in pairs(layout) do
            need(markName, string.format('layout %s', layoutName))
        end
    end

    local call = type(xi.alliance.call) == 'function' and xi.alliance.call or nil
    for _, member in ipairs(call and all or {}) do
        need(call(member, 'to'), member:getName())
        need(call(member, 'bring'), member:getName())
        local tankpos = call(member, 'tankpos')
        need(tankpos ~= 'front' and tankpos or nil, 'Tank position')
        local kite = call(member, 'kite')
        if type(kite) == 'table' and kite.around ~= nil then
            need(kite.around, member:getName())
        end
    end

    -- (2026-12-17) with plans: a mark further from the tank's mark than its members fight, or than their spells reach with a step in
    local calls = rawget(xi.alliance, 'calls')
    local said = {}
    for _, member in ipairs((call and type(calls) == 'table' and type(calls.planValue) == 'function') and all or {}) do
        local tankpos = calls.planValue(member, controller, 'tankpos')
        local name = call(member, 'to')
        local tankAt = (tankpos ~= nil and tankpos ~= 'front') and M.get(controller, zoneId, tankpos) or nil
        local at = name ~= nil and M.get(controller, zoneId, name) or nil
        local far = (tankAt ~= nil and at ~= nil) and math.sqrt((tankAt.x - at.x) ^ 2 + (tankAt.z - at.z) ^ 2) or 0
        local fights = tonumber(calls.planValue(member, controller, 'engagedist')) or 20
        local line = nil
        if far > M.STEP_REACH then
            line = string.format('The mark %s is %d yalms from the tank\'s mark %s: out of reach of their spells.', M.shown(name), math.floor(far), M.shown(tankpos))
        elseif far > fights then
            line = string.format('The mark %s is %d yalms from the tank\'s mark %s, and they fight %d yalms from their mark: raise the Engage distance.',
                M.shown(name), math.floor(far), M.shown(tankpos), fights)
        end

        if line ~= nil and not said[line] then
            said[line], lines[#lines + 1] = true, line
        end
    end

    if #missing > 0 then
        table.sort(missing)
        lines[#lines + 1] = string.format('Marks missing in this area: %s.', table.concat(missing, ', '))
    end

    if
        type(xi.alliance.formed) == 'function' and
        xi.alliance.formed(controller) and
        M.get(controller, zoneId, 'recovery') == nil
    then
        lines[#lines + 1] = 'No recovery mark in this area (!squad mark recovery): raised members stay where they fell.'
    end

    -- marks that cannot be walked to from the camp (from you when there is no camp)
    local from = M.get(controller, zoneId, 'camp')
    local fromWord = 'the camp'
    if from == nil then
        from, fromWord = controller:getPos(), 'where you stand'
    end

    local marks = M.list(controller, zoneId)
    if zone ~= nil and type(zone.canReach) == 'function' then
        local cut = {}
        for _, mark in ipairs(marks) do
            -- (the path finder finds no path to the spot it starts on: a mark where you stand read as cut off)
            local here = (from.x - mark.x) ^ 2 + (from.z - mark.z) ^ 2 < 4
            local okR, reach = pcall(zone.canReach, zone, from, mark)
            if okR and not reach and not here then
                cut[#cut + 1] = mark.name
            end
        end

        if #cut > 0 then
            lines[#lines + 1] = string.format('Cannot be reached on foot from %s: %s.', fromWord, table.concat(cut, ', '))
        end

        -- a route whose next mark cannot be walked to
        for routeName in pairs(store and store.routes or {}) do
            local route = M.route(controller, zoneId, routeName)
            for i, p in ipairs(route.points) do
                local nextP = route.points[i % #route.points + 1]
                local okR, reach = pcall(zone.canReach, zone, p, nextP)
                if okR and not reach and (i == 1 or #route.points > 2) then
                    lines[#lines + 1] = string.format('Route %s is blocked between %s and %s.', routeName, p.name, nextP.name)
                end
            end
        end
    end

    -- "away" beyond a Cure's range, for the healers
    for _, member in ipairs(call and all or {}) do
        local mode = M.modeOf(member)
        local healer = type(xi.alliance.hasRole) == 'function' and xi.alliance.hasRole(member, 'healers') == true
        if mode ~= nil and mode.away ~= nil and mode.away > M.CURE and healer then
            lines[#lines + 1] = string.format('%s (healer): away %d is beyond a Cure\'s range (%d yalms).', member:getName(), mode.away, M.CURE)
        end
    end

    -- kiters with nothing that gives them a speed edge (what the member has; whether its Rule Set uses it is the
    -- Gambits side of the plan check)
    local kiters = type(xi.alliance.role) == 'function' and xi.alliance.role(controller, 'kiters') or {}
    for _, member in ipairs(kiters or {}) do
        local thief = (member:getMainJob() == xi.job.THF and member:getMainLvl() >= 25) or
            (member:getSubJob() == xi.job.THF and member:getSubLvl() >= 25)
        if
            not thief and
            not member:hasSpell(xi.magic.spell.GRAVITY) and
            not member:hasSpell(xi.magic.spell.BIND)
        then
            lines[#lines + 1] = string.format('%s (kiter) has no speed tool: no Flee, Gravity or Bind. A monster as fast as it closes in on any loop.', member:getName())
        end
    end

    -- marks outside a Draw In region of a boss here
    local okD, regions = pcall(M.drawIn, zone)
    for _, region in ipairs(okD and regions or {}) do
        local out = {}
        for _, mark in ipairs(marks) do
            if M.drawnIn(region, mark) then
                out[#out + 1] = mark.name
            end
        end

        if #out > 0 then
            lines[#lines + 1] = string.format('Outside %s\'s Draw In region (it pulls anyone there back to it): %s.', region.name, table.concat(out, ', '))
        end
    end

    return lines
end

-----------------------------------
-- What alliance.lua is told at load: the words, how the calls read in the status, and when to forget what was worked out
-----------------------------------
M.register = function()
    if type(xi.alliance.reserve) == 'function' then
        xi.alliance.reserve('mark route layout to bring kite around spread stack', 'a call')
        xi.alliance.reserve('front side away', 'a position')
        xi.alliance.reserve('camp recovery', 'a mark the squad keeps')
    end

    -- ("front" is a position call of its own: "follow" ends it with the others)
    if type(xi.alliance.POSITION) == 'table' then
        xi.alliance.POSITION.front = true
    end

    xi.alliance.describe = xi.alliance.describe or {}
    local describe = xi.alliance.describe
    describe.to = function(value)
        return string.format('at %s', M.shown(value))
    end

    describe.layout = function(value)
        return string.format('layout %s', tostring(value))
    end

    describe.away = function(value)
        return string.format('in fights away %s', tostring(value))
    end

    describe.side = function()
        return 'in fights at its side'
    end

    describe.front = function()
        return 'in fights in front'
    end

    describe.spread = function(value)
        return string.format('in fights spread %s', tostring(value))
    end

    describe.stack = function()
        return 'stacked'
    end

    describe.bring = function(value)
        return string.format('bringing it to %s', tostring(value))
    end

    describe.kite = function(value)
        if type(value) ~= 'table' then
            return 'kiting'
        end

        local mob = value.mob and GetMobByID(value.mob) or nil
        local what = mob and string.gsub(mob:getName(), '_', ' ') or 'a monster'
        if value.route ~= nil then
            return string.format('kiting %s on %s', what, tostring(value.route))
        end

        return string.format('kiting %s around %s (%s yalms)', what, tostring(value.around), tostring(value.radius))
    end

    if type(xi.alliance.listen) ~= 'function' then
        return
    end

    -- what was worked out from the calls and the plan is dropped when they change (the same key: a reload replaces them)
    for _, event in ipairs({ 'calls', 'plan', 'reset', 'ended', 'formed', 'member' }) do
        xi.alliance.listen(event, function(controller)
            if controller ~= nil then
                M.cache[controller:getID()] = nil
            end

            if event == 'plan' then
                trimSpots()
            elseif event == 'ended' and controller ~= nil then
                M.pending[controller:getID()] = nil
            end
        end, 'marks')
    end
end

M.register()

xi.alliance.marks = M

return M
