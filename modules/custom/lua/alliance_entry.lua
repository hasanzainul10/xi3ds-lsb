-----------------------------------
-- Alliances, entry and travel (design 4.7, step A7): xi.alliance.entry
--
-- An AI member (a bot character: a free bot or a New squadmate) meets each content's entry rules as a player does. What
-- the game does to every character already reaches a member, because it is one: the hourglass check and the removal when
-- time runs out in Dynamis, the sub job restriction, the key items used up at a battlefield's entrance, the lock when the
-- first monster is engaged. This file adds the steps a player makes with a client and a member cannot make:
--
--   1. Dynamis. When you go in (your Perpetual Hourglass is accepted and the entry scene ends), each member standing at the
--      entrance with you gets an hourglass of the run and is put on the run's list, as if you had used your hourglass (one
--      becomes two, at no cost: hourglass.lua onGlassUse) and traded it one. Its own level and the area's capacity count,
--      and its own Dynamis wait unless members go free (below). One that may not be in the run does not follow you in:
--      it waits outside, and you are told who and why.
--      A member that comes later (called during the run, back from its home point) gets its hourglass when it arrives
--      inside, by the same rules: on retail a latecomer may be traded a split hourglass at any time and walk in. A member
--      that is not in the world yet logs in at the entrance and walks in from there (entry.loginSpot).
--      It gets it at the area's own hourglass check (the wrap around xi.dynamis.hasHourglass): that check looks at a new
--      character at once and starts a removal that nothing stops, so a glass given a moment later came too late.
--      Only members that are with you at the entrance go in with you: one that follows you, or stands within
--      entry.WITH_YOU yalms. One parked elsewhere in the entry area gets no hourglass (and no Dynamis wait) for a run it
--      does not join; called later, it comes in as any latecomer.
--      The story access (Vial of Shrouded Sand, the areas won before, the Chains of Promathia missions) is the waiver
--      allianceStory (below): waived, it is not asked of a member, a DELIBERATE BYPASS FOR NOW as a bot has no way to earn
--      it yet. Not waived, the area's own entry check (entry_era.lua checkEntryRequirements) is asked of each member.
--   2. Limbus. xi.alliance.entry.inside(controller) lists who is not inside, for the ready check.
--      The key items are the waiver allianceLimbusKeys (below), BYPASSED FOR NOW: members enter as the members of a
--      single party do, nothing is asked of them. Meeting the requirement for a whole alliance is too hard until bots can
--      earn the items themselves. Not waived (alliance formed): a member needs the Cosmo-Cleanse and the card, without
--      them it waits outside (the game uses them up when it enters). It gets the card as you do (the Aw'euvhi give one to
--      everyone of the alliance in the area) and its Cosmo-Cleanse when you talk to Sagheera holding yours: bought with
--      its own gil after its own wait, or at no cost and with no wait when members go free.
--      Other battlefields (alliance formed): with allianceStory not waived, a member that the content's own check
--      (battlefield.lua checkRequirements: missions, quests, key items) would refuse waits outside.
--   3. Teleporters inside an area (alliance formed). You moved further than a character can run (a Limbus floor portal, a
--      Sky or Sea teleporter): a few seconds later the members that follow you are put beside you, as through a zone line.
--      Not one that holds a position call, kites, fights, is in the middle of a cast (it comes after it), or is not in
--      your battlefield.
--   4. Travel past aggro (alliance formed). A party-only spell (the targets in data/spells.yaml say which) is never given
--      to a caster of another party (xi.alliance.entry.reaches, asked by custom/v2/requests.lua), so "sneak all" is cast
--      in each party by one of its own; a member with no caster in its party uses its own Silent Oil or Prism Powder
--      (xi.alliance.entry.leftover). Who "all" is, and which members a line reaches, is alliance_calls.lua's.
--   Sub job restrictions need nothing here: with the restriction on, a member's sub job reads as none, so bots_party.lua
--   builds its rules again without the sub job rows, and again with them when it is lifted.
--
--   Members go free (entry.free, the waiver allianceFree): a member pays no gil and its own wait (72 hours for Dynamis,
--   the Cosmo-Cleanse's for Limbus) does not keep it out, it enters when you may.
--
--   The waivers are perks of the world's preset ("Squadmate comforts" or "Normal rules", from the launcher), the same for
--   a squadmate and a bot: their values per preset are in custom/v2/member.lua M.WAIVERS, the one place to change them,
--   and a GM may set one apart (!recruit perk <name> on | off | preset). As shipped: allianceStory and allianceLimbusKeys
--   waived under both presets, allianceFree under "Squadmate comforts" only.
--
-- Without an alliance: 1 works for the members of your party too (they were removed by the area every minute before);
-- 2, 3 and 4 change nothing.
-- bots.lua, nav_guard.lua and custom/v2/arena.lua are not edited: their public functions are wrapped here.
-----------------------------------
require('modules/module_utils')

xi = xi or {}
-- (2026-12-14) alliances switched off: alliance.lua set nothing up, so nothing is wrapped (Dynamis and the rest as before).
-- Asked before the module is made: an empty module is logged as an error.
if rawget(xi, 'alliance') == nil then
    return {}
end

local m = Module:new('alliance_entry')

xi = xi or {}
xi.alliance = xi.alliance or {}
-- (published as xi.alliance.entry at the end of this file: a load that stops half way leaves no table, and the hooks skip it)
local entry = type(xi.alliance.entry) == 'table' and xi.alliance.entry or {} -- (kept when this file is run again, with the functions it wrapped)

entry.base   = entry.base or {}   -- the functions wrapped at the end of this file, as they were
entry.seen   = entry.seen or {}   -- [controller id] = { x, y, z, zone, at }: where it was at the last look
entry.jumps  = entry.jumps or {}  -- [controller id] = { at, zone }: it moved without walking
entry.waits   = entry.waits or {}   -- [member id] = 'run start:why': what its controller was told about it and Dynamis
entry.arrived = entry.arrived or {} -- [member id] = { zone, again }: when its place in a Dynamis run is looked at again
entry.owners  = entry.owners or {}  -- [member id] = { id, zone, start }: the player that called it into this Dynamis run before it was its member

entry.JUMP        = 30     -- yalms between two looks at most entry.JUMP_SECS apart: nobody runs that
entry.JUMP_SECS   = 2
entry.JUMP_DELAY  = 3      -- seconds before the members come along
entry.JUMP_WINDOW = 20     -- seconds a member that was busy (a fight, a cast, your cutscene) may still come along
entry.BESIDE      = 15     -- yalms: a member this near to you after the jump stays where it is
entry.ARRIVE_EVERY = 5     -- seconds between two looks at a member's place in a Dynamis run (the area looks every 10)
entry.WITH_YOU    = 30     -- yalms from where you stood at the entrance: a member this near goes in with you, following or not
entry.LOST        = 100000 -- yalms: arena.lua's "far away in the same fight" (AR.LOST) for an alliance: the jump rule decides
entry.TURN        = 4      -- seconds pt2 lets pt1 go first into a battlefield you entered (pt3 twice that): see entry.arenaTick

entry.SAGHEERA_MENU      = 310   -- Sagheera's menu event (scripts/zones/Port_Jeuno/npcs/Sagheera.lua)
entry.COSMO_PLAYER_PAYS  = false -- true: you pay the Cosmo-Cleanse of a member that is short of gil
entry.SPELLS_FILE        = entry.SPELLS_FILE or 'data/spells.yaml'

local prefix = '[Alliance] '

-- a line that names members, said once for all that are told it at the same moment (alliance.lua A.notice); without
-- alliance.lua at once, for this member
local function notice(player, key, text, name, opts)
    local alliance = rawget(xi, 'alliance')
    if type(alliance) == 'table' and type(alliance.notice) == 'function' then
        alliance.notice(player, key, text, name, opts)
        return
    end

    player:printToPlayer(string.format(text, name), xi.msg.channel.SYSTEM_3)
end

local function formed(controller)
    local alliance = rawget(xi, 'alliance')

    return type(alliance) == 'table' and type(alliance.formed) == 'function' and alliance.formed(controller) == true
end

-- is this entry rule waived for members in this world? name: allianceStory, allianceLimbusKeys, allianceFree (the
-- header; their values per preset: custom/v2/member.lua M.WAIVERS). Without that file every one is waived, as before
function entry.waived(name)
    local member = type(rawget(xi, 'v2')) == 'table' and rawget(xi.v2, 'member') or nil
    if type(member) ~= 'table' or type(member.waived) ~= 'function' then
        return true
    end

    return member.waived(name)
end

-- do members go free: no gil cost, and their own wait does not keep them out? (the waiver allianceFree)
function entry.free()
    return entry.waived('allianceFree')
end

-- every member the player controls (alliance.lua), in any group size; none without that file
function entry.members(controller)
    local alliance = rawget(xi, 'alliance')
    if type(alliance) ~= 'table' or type(alliance.all) ~= 'function' then
        return {}
    end

    return alliance.all(controller) or {}
end

-- several members and why, in lines of one reason each: "Stay outside (below level 65): Koten, Mira."
local function tellGroups(controller, format, order, names)
    for _, why in ipairs(order) do
        controller:printToPlayer(string.format(format, prefix, why, table.concat(names[why], ', ')), xi.msg.channel.SYSTEM_3)
    end
end

local function group(order, names, why, member)
    if names[why] == nil then
        names[why] = {}
        order[#order + 1] = why
    end

    table.insert(names[why], member:getName())
end

-----------------------------------
-- 1. Dynamis
-----------------------------------
-- the run registered for a Dynamis area now, or nil
local function runOf(dynaZone)
    local start  = GetServerVariable(string.format('[DYNA]StartTime_%s', dynaZone))
    local finish = GetServerVariable(string.format('[DYNA]ExpirationTime_%s', dynaZone))
    if start == 0 or finish <= GetSystemTime() then
        return nil
    end

    return { zone = dynaZone, start = start, finish = finish, instance = GetServerVariable(string.format('[DYNA]InstanceID_%s', dynaZone)) }
end

-- what the area asks of a character inside: its name on the run's list and an hourglass of the run
function entry.cleared(member, dynaZone)
    local run = runOf(dynaZone)
    if run == nil then
        return false
    end

    return xi.dynamis.getParticipants(run.instance)[member:getID()] ~= nil and
        #xi.dynamis.getMatchingGlasses(member, run.zone, run.start) > 0
end

-- may this member be in the run? Its own level, its story access (unless waived: allianceStory), and for a first registration its own Dynamis wait (not when members go
-- free: it enters when you may) and the area's capacity (npc_handlers.lua canRegisterNewPlayer), and room for the hourglass.
-- -> nil, or why not. Nothing is changed here: the entrance, the way in and the arrival inside all ask this
function entry.refusal(member, info, run)
    if not member:isAlive() then
        return 'knocked out'
    elseif member:getMainLvl() < xi.dynamis.settings.MIN_LEVEL then
        return string.format('below level %d', xi.dynamis.settings.MIN_LEVEL)
    elseif
        not entry.waived('allianceStory') and
        not xi.dynamis.checkEntryRequirements(member, xi.dynamis.dynaIDLookup[run.zone].entryZone)
    then
        -- (the area's own check, as at the entry marker: the key items and missions that open this area, once per area)
        return 'it has not unlocked this Dynamis'
    end

    if xi.dynamis.getParticipants(run.instance)[member:getID()] == nil then
        if not entry.free() and xi.dynamis.isPlayerLockedOut(member) > 0 then
            -- (in hours: the game's own count is in Vana'diel days, 75 of them for the 72 hours)
            return string.format('Dynamis wait, %d more hours', math.ceil(xi.dynamis.isPlayerLockedOut(member) / 3600))
        elseif GetServerVariable(string.format('[DYNA]#OfRegisteredPlayers_%s', run.zone)) >= info.maxCapacity then
            return string.format('the area is full, %d are registered', info.maxCapacity)
        end
    end

    -- A valid glass needs no replacement. Only an old glass in Inventory can free a slot there.
    if
        member:getFreeSlotsCount() < 1 and
        #xi.dynamis.getMatchingGlasses(member, run.zone, run.start) == 0 and
        #member:findItems(xi.item.PERPETUAL_HOURGLASS, xi.inv.INVENTORY) == 0
    then
        return 'no room in its bag for the hourglass'
    end

    return nil
end

-- one member at the entrance as its controller goes in, or inside the area when it was called there during the run: it
-- gets an hourglass of the run, with the time the run has left, and is put on the run's list.
-- -> nil: it holds one and is on the list; else why not
function entry.admit(member, entryZone, info, run)
    local zone = member:getZoneID()
    if zone ~= entryZone and zone ~= run.zone then
        return 'not at the entrance'
    end

    local why = entry.refusal(member, info, run)
    if why ~= nil then
        return why
    end

    if #xi.dynamis.getMatchingGlasses(member, run.zone, run.start) == 0 then
        -- the hourglasses of earlier runs it still carries are dropped, as a player drops them
        local old = {}
        for _, glass in ipairs(member:findItems(xi.item.PERPETUAL_HOURGLASS)) do
            old[#old + 1] = { glass:getLocationID(), glass:getSlotID() }
        end

        -- (inside the area the game takes a dropped hourglass as "it threw its clearance away" and removes the character,
        -- whatever it is handed next: the wrap around xi.dynamis.onGlassDrop lets these go)
        entry.tidying = member:getID()
        for _, at in ipairs(old) do
            local ok, removed = pcall(member.delItemAt, member, xi.item.PERPETUAL_HOURGLASS, 1, at[1], at[2])
            if not ok or not removed then
                entry.tidying = nil
                return 'could not remove an earlier hourglass'
            end
        end

        entry.tidying = nil

        xi.dynamis.makeGlass(member, run.zone, run.start, run.finish)
        if #xi.dynamis.getMatchingGlasses(member, run.zone, run.start) == 0 then
            return 'could not take the hourglass'
        end
    end

    if zone == entryZone then
        xi.dynamis.registerPlayer(member) -- (the list, its Dynamis wait, the count; nothing for one that is on the list)
    elseif xi.dynamis.getParticipants(run.instance)[member:getID()] == nil then
        -- inside the area the same three steps, written out: registerPlayer finds the run by the entrance the character
        -- stands at (dynamis_system.lua), so it cannot be called here
        local count = string.format('[DYNA]#OfRegisteredPlayers_%s', run.zone)
        xi.dynamis.addParticipant(run.instance, member:getID(), member:getName())
        xi.dynamis.recordLockout(member)
        SetServerVariable(count, GetServerVariable(count) + 1)
    end

    member:setCharVar(info.enteredVar, 1)

    return nil
end

-- was the controller told this already, for this run? (once per member, run and reason)
local function toldBefore(member, run, why)
    local key = string.format('%d:%s', run.start, why)
    if entry.waits[member:getID()] == key then
        return true
    end

    entry.waits[member:getID()] = key

    return false
end

-- is this member with its controller at the entrance: following it (no "stay", no position call), or standing near
-- where it stood (at: the controller's place before the game sent it in)?
function entry.withYou(member, at)
    local st = type(rawget(xi, 'bots')) == 'table' and type(xi.bots.state) == 'function' and xi.bots.state(member:getID()) or nil
    if type(st) == 'table' and st.mode == 'follow' and not entry.held(member) then
        return true
    end

    if at == nil then
        return type(st) ~= 'table' -- (nothing known about it: as before)
    end

    local pos = member:getPos()

    return (pos.x - at.x) ^ 2 + (pos.y - at.y) ^ 2 + (pos.z - at.z) ^ 2 <= entry.WITH_YOU * entry.WITH_YOU
end

-- your entry scene ended (entryNpcOnEventFinishEra). When the game let you in, your members at the entrance are admitted.
-- at: where you stood in the entry area
function entry.dynamisEntry(player, entryZone, csid, option, at)
    local info = xi.dynamis.entryInfoEra and xi.dynamis.entryInfoEra[entryZone]
    if info == nil or not info.enabled or csid ~= info.csDyna or option ~= 0 then
        return
    end

    local run = runOf(info.dynaZone)
    if
        run == nil or
        xi.dynamis.getParticipants(run.instance)[player:getID()] == nil
    then
        return
    end

    local inside, order, names = 0, {}, {}
    for _, member in ipairs(entry.members(player)) do
        local why = 'not with you at the entrance'
        if member:getZoneID() ~= entryZone or entry.withYou(member, at) then
            why = entry.admit(member, entryZone, info, run)
        end

        if why == nil then
            inside = inside + 1
            entry.waits[member:getID()] = nil
        else
            toldBefore(member, run, why) -- (said below: the way in does not say it again)
            group(order, names, why, member)
        end
    end

    if inside > 0 then
        player:printToPlayer(string.format('%sDynamis: %d of your members hold an hourglass of this run and come in with you.', prefix, inside), xi.msg.channel.SYSTEM_3)
    end

    tellGroups(player, '%sStay outside (%s): %s.', order, names)
end

-- the Dynamis area this player is in with an hourglass of its run: what a member needs to join it there.
-- -> the run, the entry area and its settings; nil when the player is not in a run it may be in
local function runWith(controller)
    if type(rawget(xi, 'dynamis')) ~= 'table' then
        return nil
    end

    local zone = controller:getZoneID()
    if
        not xi.dynamis.isValidDynamisZone(zone) or
        not entry.cleared(controller, zone)
    then
        return nil
    end

    local entryZone = xi.dynamis.dynaIDLookup[zone].entryZone

    return runOf(zone), entryZone, xi.dynamis.entryInfoEra[entryZone]
end

-- A member comes after its controller into another area: bots.lua's zone follow (xi.bots.backReady) and the call paths
-- (squad_recruits.lua, alliance_form.lua) ask before they move it. Into a running Dynamis only one that may be in the
-- run (entry.refusal): it gets its hourglass when it arrives (entry.arrive). The area removes anyone without one
-- (dynamis_system.lua dynamisTick), so one that may not stays where it is, and you are told who and why, once
-- owner: the player that calls it, for one that is not its member yet (a bot lined up for an alliance has no controller
-- until it has joined)
function entry.mayFollow(member, owner)
    local alliance = rawget(xi, 'alliance')
    local controller = owner or (type(alliance) == 'table' and type(alliance.controllerOf) == 'function' and alliance.controllerOf(member)) or nil
    if controller == nil or type(rawget(xi, 'dynamis')) ~= 'table' then
        return true
    end

    local zone = controller:getZoneID()
    if
        zone == member:getZoneID() or
        not xi.dynamis.isValidDynamisZone(zone) or
        entry.cleared(member, zone)
    then
        return true
    end

    local run, _, info = runWith(controller)
    if run == nil then
        return false -- (you are in an area with no run of yours, as a GM may be: nobody comes after you)
    end

    local why = entry.refusal(member, info, run)
    if why ~= nil and not toldBefore(member, run, why) then
        notice(controller, string.format('stay:%s', why), string.format('%sStay outside (%s): %%s.', prefix, why), member:getName())
    end

    -- (it arrives before it has joined: the hourglass check asks who called it, for this run only)
    if why == nil and owner ~= nil then
        entry.owners[member:getID()] = { id = owner:getID(), zone = run.zone, start = run.start }
    end

    return why == nil
end

-- a member's turn in the area its controller is in (the wrap around nav_guard.lua watch). In a running Dynamis a member
-- without an hourglass of the run was called there during the run: it gets one and is put on the list, as at the
-- entrance, before the area's own check (every 10 seconds, then 30 seconds to leave) removes it. One that may not be in
-- the run is left to that check, and you are told why
function entry.arrive(member, controller, now)
    local zone = member:getZoneID()
    local seen = entry.arrived[member:getID()]
    if
        zone ~= controller:getZoneID() or
        (seen ~= nil and seen.zone == zone and now < seen.again)
    then
        return
    end

    entry.arrived[member:getID()] = { zone = zone, again = now + entry.ARRIVE_EVERY }
    local run, entryZone, info = runWith(controller)
    if run == nil or entry.cleared(member, zone) then
        return
    end

    local why = entry.admit(member, entryZone, info, run)
    if why == nil then
        entry.waits[member:getID()] = nil
        notice(controller, 'glass', string.format('%sGiven their hourglass of this run, they stay: %%s.', prefix), member:getName())
    elseif not toldBefore(member, run, why) then
        notice(controller, string.format('stay:%s', why), string.format('%sStay outside (%s): %%s.', prefix, why), member:getName())
    end
end

-- where a member that is not in the world yet logs in when it is called to a player (squad_recruits.lua,
-- alliance_form.lua give the spot beside the player): that spot as before, but for a player in Dynamis the area's
-- entrance, where players come out. It walks in from there like any member that follows, when it may (entry.mayFollow).
-- -> zone, x, y, z, rot
function entry.loginSpot(zone, x, y, z, rot)
    if
        type(rawget(xi, 'dynamis')) ~= 'table' or
        not xi.dynamis.isValidDynamisZone(zone)
    then
        return zone, x, y, z, rot
    end

    local out = xi.dynamis.dynaInfoEra[zone].ejectPos

    return out[5], out[1], out[2], out[3], out[4]
end

m:addOverride('xi.dynamis.entryNpcOnEventFinishEra', function(player, csid, option)
    local entryZone = player:getZoneID() -- (read first: the game sends you into the area)
    local at        = player:getPos()
    local result    = super(player, csid, option)

    entry.dynamisEntry(player, entryZone, csid, option, at)

    return result
end)

-- an hourglass of an earlier run that entry.admit drops for the new one is no reason to remove the member (hourglass.lua
-- onGlassDrop removes a character in the area that drops an hourglass and holds no other of that run)
m:addOverride('xi.dynamis.onGlassDrop', function(player, glassObj)
    if entry.tidying == player:getID() then
        return
    end

    return super(player, glassObj)
end)

-- The area's hourglass check (dynamis_system.lua dynamisTick, every 10 seconds, and at once for a character that just
-- came in). A member without an hourglass of the run that may be in it gets one here, before the check: the check
-- starts a removal 30 seconds later that is not looked at again (ejection.lua), so one admitted on its own first turn
-- was put out all the same. One that may not be in the run is left to the check, and you are told why (entry.arrive)
m:addOverride('xi.dynamis.hasHourglass', function(player, expectedStartTime, expectedZoneId, zoneExpiration)
    local alliance = rawget(xi, 'alliance')
    if
        type(BotIsBot) == 'function' and
        BotIsBot(player:getID()) and
        type(alliance) == 'table' and
        type(alliance.controllerOf) == 'function' and
        #xi.dynamis.getMatchingGlasses(player, expectedZoneId, expectedStartTime) == 0
    then
        -- (review N1) who called it counts for the run it was called into: a later run gives it no hourglass for that
        local called = entry.owners[player:getID()]
        if called ~= nil and (called.zone ~= expectedZoneId or called.start ~= expectedStartTime) then
            entry.owners[player:getID()] = nil
            called = nil
        end

        local controller = alliance.controllerOf(player) or (called ~= nil and GetPlayerByID(called.id)) or nil
        if controller ~= nil then
            entry.arrived[player:getID()] = nil
            local ok, err = pcall(entry.arrive, player, controller, GetSystemTime())
            if not ok then
                print(string.format('[alliance-entry] hourglass: %s', tostring(err)))
            end
        end
    end

    return super(player, expectedStartTime, expectedZoneId, zoneExpiration)
end)

-----------------------------------
-- 2. Limbus
-----------------------------------
-- the key items a battlefield asks of everyone who enters and this member does not hold (battlefield.lua checkRequirements).
-- -> { key item, or the list of those of which one will do }
function entry.missingKeys(member, content)
    local missing  = {}
    local required = content.requiredKeyItems or {}
    if required.onlyInitiator then
        return missing
    end

    for _, keyItem in ipairs(required) do
        if type(keyItem) == 'table' then
            -- (one of several will do)
            local any = false
            for _, choice in ipairs(keyItem) do
                any = any or member:hasKeyItem(choice)
            end

            if not any then
                missing[#missing + 1] = keyItem
            end
        elseif not member:hasKeyItem(keyItem) then
            missing[#missing + 1] = keyItem
        end
    end

    return missing
end

-- a member of your alliance at a battlefield you went into, not inside yet: the content it is asked about, or nil
local function outsideOf(member, leader)
    if
        not formed(leader) or
        leader:getZoneID() ~= member:getZoneID()
    then
        return nil
    end

    local yours = leader:getBattlefield()
    if yours == nil or member:getBattlefield() ~= nil then
        return nil
    end

    return (xi.battlefield.contents or {})[yours:getID()]
end

-- a member of your alliance at a battlefield that is not Limbus, with story access not waived (allianceStory): would the
-- content's own check refuse it, as it refuses a player of your party who opens the entry menu (battlefield.lua
-- checkRequirements: missions, quests, the key items asked of everyone)? -> true: it waits outside
function entry.noStory(member, leader)
    if entry.waived('allianceStory') then
        return false
    end

    local content = outsideOf(member, leader)
    local limbus  = rawget(_G, 'Limbus')
    if
        content == nil or
        type(content.checkRequirements) ~= 'function' or
        (limbus ~= nil and getmetatable(content) == limbus)
    then
        return false
    end

    -- (the entry marker it would talk to: the check asks only for its name)
    local marker =
    {
        getName = function()
            return (content.entryNpcs or {})[1]
        end,
    }
    local ok, allowed = pcall(content.checkRequirements, content, member, marker, false)
    if not ok then
        print(string.format('[alliance-entry] story: %s', tostring(allowed)))
        return false
    end

    return not allowed
end

-- a member of your alliance at a Limbus entrance you went through. -> nil: arena.lua goes on; else what it lacks
-- (entry.missingKeys). Nothing is asked with the key items waived (allianceLimbusKeys)
function entry.keptOut(member, leader)
    local limbus = rawget(_G, 'Limbus')
    if entry.waived('allianceLimbusKeys') or limbus == nil then
        return nil
    end

    local content = outsideOf(member, leader)
    if content == nil or getmetatable(content) ~= limbus then
        return nil
    end

    local missing = entry.missingKeys(member, content)

    return #missing > 0 and missing or nil
end

-- custom/v2/arena.lua AR.tick for a member of an alliance: its story access and the key items first (unless waived), and no "far away in the same fight"
-- (a member at a mark, a kiter or one fighting across a Limbus floor is further than AR.LOST from you all the time).
-- The places of a battlefield go to your own party first, then pt2, then pt3: the game gives them to who asks first, and
-- in a fight for six that was any five of the seventeen (your own healer stood outside). A party waits entry.TURN seconds
-- for each party before it, counted from when it first sees you inside
function entry.arenaTick(bot, st, leader)
    local arena = xi.v2.arena
    if leader == nil or st.bf or not formed(leader) then
        return entry.base.arenaTick(bot, st, leader)
    end

    local yours = leader:getZoneID() == bot:getZoneID() and leader:getBattlefield() or nil
    if yours == nil or bot:getBattlefield() ~= nil then
        st.arenaSeen = nil
    else
        local now = GetSystemTime()
        st.arenaSeen = st.arenaSeen or now
        if now - st.arenaSeen < (xi.alliance.partyOf(bot) - 1) * entry.TURN then
            return true -- (it stands where it is this turn, as it does while it waits outside)
        end
    end

    -- (story access not waived: a battlefield that is not Limbus refuses one without it, said once per fight)
    if entry.noStory(bot, leader) then
        if st.arenaTold ~= 'story' then
            st.arenaTold = 'story'
            notice(leader, 'story', '[Squad] Waiting outside (it has not unlocked this battlefield): %s.', bot:getName(),
                { quiet = entry.TURN + 1 })
        end

        if bot:isEngaged() then
            BotAttackOff(bot:getID())
        end

        BotStop(bot:getID())

        return true
    end

    local missing = entry.keptOut(bot, leader)
    if missing ~= nil then
        -- (st.arenaTold: arena.lua's own "it waits outside, you were told", cleared when your fight is over)
        if st.arenaTold ~= 'keys' then
            st.arenaTold = 'keys'
            local names = {}
            for _, keyItem in ipairs(missing) do
                local choices = {}
                for name, id in pairs(xi.keyItem) do
                    if
                        id == keyItem or
                        (type(keyItem) == 'table' and utils.contains(id, keyItem))
                    then
                        choices[#choices + 1] = string.lower(name):gsub('_', ' ')
                    end
                end

                table.sort(choices)
                names[#names + 1] = table.concat(choices, ' or ')
            end

            local held = table.concat(names, ', ')
            notice(leader, string.format('keys:%s', held), string.format('[Squad] Waiting outside (they do not hold %s): %%s.', held), bot:getName(),
                { quiet = entry.TURN + 1 })
        end

        if bot:isEngaged() then
            BotAttackOff(bot:getID())
        end

        BotStop(bot:getID())

        return true
    end

    -- (fix 4) many members that cannot come in are told in one line: "Waiting outside (there is no room ...): Koten, Mira ..."
    -- (fix 5) pt2 asks entry.TURN seconds after you are in, pt3 entry.TURN later: the line waits a turn longer for the
    -- next party's names, so the alliance gets one line, not one per party
    local lost, tellOutside = arena.LOST, arena.tellOutside
    arena.LOST = entry.LOST
    arena.tellOutside = function(player, member, why)
        notice(player, string.format('outside:%s', why), string.format('[Squad] Waiting outside (%s): %%s.', why), member:getName(),
            { quiet = entry.TURN + 1 })
    end

    local ok, waits = pcall(entry.base.arenaTick, bot, st, leader)
    arena.LOST, arena.tellOutside = lost, tellOutside
    if not ok then
        error(waits, 0)
    end

    return waits
end

-- who of your members is not inside with you: not in your battlefield, or in Dynamis not in the area. For the ready check
function entry.inside(controller)
    local missing = {}
    local yours   = controller:getBattlefield()
    local zone    = controller:getZoneID()
    local dynamis = type(rawget(xi, 'dynamis')) == 'table' and xi.dynamis.isValidDynamisZone(zone)
    if yours == nil and not dynamis then
        return missing
    end

    for _, member in ipairs(entry.members(controller)) do
        local there = member:getZoneID() == zone
        if there and yours ~= nil then
            local mine = member:getBattlefield()
            there = mine ~= nil and mine:getID() == yours:getID() and mine:getArea() == yours:getArea()
        end

        if not there then
            missing[#missing + 1] = member
        end
    end

    return missing
end

-- one member beside you at Sagheera. -> 'bought', 'given' (members go free), nil (it holds one), or why it has none
function entry.cosmoFor(player, member)
    if member:hasKeyItem(xi.keyItem.COSMO_CLEANSE) then
        return nil
    elseif member:getZoneID() ~= player:getZoneID() then
        return 'not here'
    end

    if entry.free() then
        member:addKeyItem(xi.keyItem.COSMO_CLEANSE)
        return 'given'
    end

    -- its own wait since its last Limbus entry, and the price, as Sagheera reckons them for a player
    local mauve = member:hasKeyItem(xi.keyItem.RHAPSODY_IN_MAUVE)
    local wait  = mauve and 3600 or math.floor(((xi.questWaits and xi.questWaits.cosmoCleanseHours and xi.questWaits.cosmoCleanseHours()) or xi.settings.main.COSMO_CLEANSE_WAIT_HOURS or 20) * 3600)
    local last  = member:getCharVar('Cosmo_Cleanse_TIME')
    local left  = last ~= 0 and last + wait - GetSystemTime() or 0
    if left > 0 then
        return string.format('must wait %d more hours', math.ceil(left / 3600))
    end

    local cost  = mauve and 1000 or xi.settings.main.COSMO_CLEANSE_BASE_COST
    local short = math.max(0, cost - member:getGil())
    if short > 0 and not (entry.COSMO_PLAYER_PAYS and player:getGil() >= short) then
        return string.format('short of gil, it costs %d', cost)
    end

    member:delGil(cost - short)
    if short > 0 then
        player:delGil(short)
    end

    member:addKeyItem(xi.keyItem.COSMO_CLEANSE)

    return 'bought'
end

-- you are done talking to Sagheera and hold a Cosmo-Cleanse: the members of your alliance beside you get theirs
function entry.cosmo(player, csid)
    if
        entry.waived('allianceLimbusKeys') or
        csid ~= entry.SAGHEERA_MENU or
        not formed(player) or
        not player:hasKeyItem(xi.keyItem.COSMO_CLEANSE)
    then
        return
    end

    local order, names = {}, {}
    for _, member in ipairs(entry.members(player)) do
        local why = entry.cosmoFor(player, member)
        if why ~= nil then
            group(order, names, why, member)
        end
    end

    tellGroups(player, '%sCosmo-Cleanse (%s): %s.', order, names)
end

m:addOverride('xi.zones.Port_Jeuno.npcs.Sagheera.onEventFinish', function(player, csid, option, npc)
    super(player, csid, option, npc)
    entry.cosmo(player, csid)
end)

-----------------------------------
-- 3. Teleporters inside an area
-----------------------------------
-- does a call hold this member where it is (a position call, kiting)?
function entry.held(member)
    local alliance = rawget(xi, 'alliance')
    if type(alliance) ~= 'table' or type(alliance.call) ~= 'function' then
        return false
    end

    for key in pairs(alliance.POSITION or {}) do
        if alliance.call(member, key) ~= nil then
            return true
        end
    end

    return alliance.call(member, 'kite') ~= nil
end

-- one look at the controller, at most once a second (any of its members' turns makes it): did it move without walking?
function entry.look(controller, now)
    local id   = controller:getID()
    local zone = controller:getZoneID()
    local pos  = controller:getPos()
    local last = entry.seen[id]
    if last ~= nil and last.at == now then
        return
    end

    if last ~= nil and last.zone == zone and now - last.at <= entry.JUMP_SECS then
        local far = math.sqrt((pos.x - last.x) ^ 2 + (pos.y - last.y) ^ 2 + (pos.z - last.z) ^ 2)
        if far > entry.JUMP then
            entry.jumps[id] = { at = now, zone = zone }
        end
    end

    entry.seen[id] = { x = pos.x, y = pos.y, z = pos.z, zone = zone, at = now }
end

-- -> true when the member was put beside its controller after a jump. follows: bots.lua's own "it is following you now"
function entry.bring(member, controller, follows, now)
    local id   = controller:getID()
    local jump = entry.jumps[id]
    if jump == nil then
        return false
    elseif jump.zone ~= controller:getZoneID() or now - jump.at > entry.JUMP_WINDOW then
        entry.jumps[id] = nil
        return false
    elseif
        not follows or
        now - jump.at < entry.JUMP_DELAY or
        member:getZoneID() ~= jump.zone or
        controller:isInEvent() or
        entry.held(member) or
        xi.bots.isCasting(member) -- (a move ends its spell: it comes when the cast is over, within entry.JUMP_WINDOW)
    then
        return false
    end

    -- not into, out of or across battlefields: arena.lua enters it and takes it out
    local mine, yours = member:getBattlefield(), controller:getBattlefield()
    if (mine == nil) ~= (yours == nil) then
        return false
    elseif
        mine ~= nil and
        (mine:getID() ~= yours:getID() or mine:getArea() ~= yours:getArea())
    then
        return false
    end

    if member:checkDistance(controller) <= entry.BESIDE then
        return false
    end

    -- (each on a free place of its own beside you: custom/v2/pace.lua)
    local x, y, z = xi.v2.pace.beside(member, controller)
    BotStop(member:getID())
    member:setPos(x, y, z, controller:getPos().rot)

    return true
end

-- nav_guard.lua watch, as bots.lua calls it at every turn of a bot: opts.owner is its leader, opts.follow "it is following"
function entry.onWatch(unit, opts)
    if type(opts) ~= 'table' or opts.kind ~= 'bot' or opts.owner == nil then
        return false
    end

    local now = GetSystemTime()
    entry.arrive(unit, opts.owner, now) -- (Dynamis: in any group size)
    if not formed(opts.owner) then
        return false
    end

    entry.look(opts.owner, now)
    if entry.held(unit) then
        opts.follow = false -- (nor is it "cut off from its owner": it stands where it was sent)
        return false
    end

    return entry.bring(unit, opts.owner, opts.follow == true, now)
end

-----------------------------------
-- 4. Travel past aggro
-----------------------------------
-- what a member without a caster in its party uses instead: [the effect asked for] = the item
entry.TRAVEL =
{
    [xi.effect.SNEAK]     = xi.item.POT_OF_SILENT_OIL,
    [xi.effect.INVISIBLE] = xi.item.PINCH_OF_PRISM_POWDER,
}

-- a spell that can be cast on the caster's own party and no further (targets in data/spells.yaml: player_party without
-- player_alliance). Read once; without the file every spell is left as it is
function entry.partyOnly(spellId)
    if entry.scopes == nil then
        entry.scopes = {}
        local file = io.open(entry.SPELLS_FILE, 'r')
        if file ~= nil then
            local id = nil
            for line in file:lines() do
                id = tonumber(line:match('^    id:%s*(%d+)')) or id
                local targets = line:match('^    targets:%s*%[(.-)%]')
                if id ~= nil and targets ~= nil then
                    entry.scopes[id] = targets:find('player_party', 1, true) ~= nil and targets:find('player_alliance', 1, true) == nil
                    id = nil
                end
            end

            file:close()
        end
    end

    return entry.scopes[spellId] == true
end

-- custom/v2/requests.lua asks before it gives a request to a caster: false for a party-only spell on a member of another
-- party of the alliance. In one party, and for anyone who is not of the alliance (a Trust), nothing changes
function entry.reaches(caster, target, spellId)
    if spellId == nil or not entry.partyOnly(spellId) then
        return true
    end

    local targetId = target:getID()
    for _, member in pairs(caster:getParty() or {}) do
        if member:getID() == targetId then
            return true
        end
    end

    for _, member in pairs(caster:getAlliance() or {}) do
        if member:getID() == targetId then
            return false
        end
    end

    return true
end

-- the member uses an item it carries on itself, once it is free (a New squadmate with the Supplies perk is issued one, as
-- for any item request: custom/v2/items.lua). -> true when it has one and will use it
function entry.useOwn(member, itemId)
    if type(BotUseItem) ~= 'function' then
        return false
    end

    local kit = type(rawget(xi, 'recruits')) == 'table' and xi.recruits.kit or nil
    if
        #member:findItems(itemId, xi.inv.INVENTORY) == 0 and
        type(kit) == 'table' and
        type(kit.supplyFor) == 'function'
    then
        kit.supplyFor(member, itemId)
    end

    if #member:findItems(itemId, xi.inv.INVENTORY) == 0 then
        return false
    end

    local use = function(bot)
        local item = bot:findItems(itemId, xi.inv.INVENTORY)[1]
        if item == nil then
            return 'stop'
        end

        BotStop(bot:getID()) -- (an item is dropped by a step)

        return BotUseItem(bot:getID(), xi.inv.INVENTORY, item:getSlotID()) == true
    end

    local requests = type(rawget(xi, 'v2')) == 'table' and rawget(xi.v2, 'requests') or nil
    if type(requests) == 'table' and type(requests.whenFree) == 'function' then
        requests.whenFree(member, use, function()
        end)
    else
        use(member)
    end

    return true
end

-- custom/v2/requests.lua, after it shared a request out: the units nobody can cast ({ target, effect, tiers, ... }). A
-- member of your alliance with no caster in its party uses its own Silent Oil or Prism Powder. Only one of your own
-- members (a second player's are that player's), and only where its party has no member at all that knows the spell:
-- a unit is also left when the caster was named in the line, is out of MP or stands too far away, and then the
-- request's own answer says so and nothing is used up. -> the units still left
function entry.leftover(controller, left)
    if not formed(controller) then
        return left
    end

    local still, users, without = {}, {}, {}
    for _, unit in ipairs(left) do
        local item   = entry.TRAVEL[unit.effect]
        local target = unit.target
        local member = item ~= nil and target:getObjType() == xi.objType.PC and BotIsBot(target:getID())
        local own    = member and xi.alliance.controls(controller, target)
        local caster = false
        for _, other in pairs(own and target:getParty() or {}) do
            for _, tier in ipairs(unit.tiers or {}) do
                caster = caster or (BotIsBot(other:getID()) and other:hasSpell(tier.id))
            end
        end

        if own and not caster and entry.useOwn(target, item) then
            users[#users + 1] = target
        else
            still[#still + 1] = unit
            without[#without + 1] = own and not caster and target or nil
        end
    end

    if #users > 0 then
        xi.alliance.answer(controller, users, 'no caster in our party, we use our own oils and powders')
    end

    if #without > 0 then
        xi.alliance.answer(controller, without, 'no caster in our party and nothing of our own to use')
    end

    return still
end

-----------------------------------
-- the functions of other files this one wraps (each once: entry.base keeps the original when this file is run again)
-----------------------------------
local bots = rawget(xi, 'bots')
if
    type(bots) == 'table' and
    type(entry.base.backReady or bots.backReady) == 'function'
then
    entry.base.backReady = entry.base.backReady or bots.backReady
    bots.backReady = function(bot, ...)
        if not entry.base.backReady(bot, ...) then
            return false
        end

        local ok, may = pcall(entry.mayFollow, bot)
        if not ok and GetSystemTime() >= (entry.followErrorAt or 0) then
            entry.followErrorAt = GetSystemTime() + 30
            print(string.format('[alliance-entry] follow: %s', tostring(may)))
        end

        return not ok or may ~= false
    end
end

local guard = rawget(xi, 'navguard')
if
    type(guard) == 'table' and
    type(entry.base.watch or guard.watch) == 'function'
then
    entry.base.watch = entry.base.watch or guard.watch
    guard.watch = function(unit, opts)
        local ok, moved = pcall(entry.onWatch, unit, opts)
        if not ok and GetSystemTime() >= (entry.watchErrorAt or 0) then
            entry.watchErrorAt = GetSystemTime() + 30
            print(string.format('[alliance-entry] teleporter: %s', tostring(moved)))
        elseif ok and moved then
            return true
        end

        return entry.base.watch(unit, opts)
    end
end

local arena = type(rawget(xi, 'v2')) == 'table' and rawget(xi.v2, 'arena') or nil
if
    type(arena) == 'table' and
    type(entry.base.arenaTick or arena.tick) == 'function'
then
    entry.base.arenaTick = entry.base.arenaTick or arena.tick
    arena.tick = function(bot, st, leader)
        return entry.arenaTick(bot, st, leader)
    end
end

xi.alliance.entry = entry

return m
