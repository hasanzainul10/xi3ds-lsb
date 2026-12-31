-----------------------------------
-- Recruits (plan: claude/PLAN-recruits-and-bot-alliance-2026-12-10.md in the project).
-- A recruit is a bot player that belongs to you. It stays in your Squads menu while it is away, comes when you call it
-- and goes when you dismiss it, and the bot roster (bots_life.lua) leaves it alone. In your party it plays by your
-- squad's rules, as every bot player in a real player's party does (gambits_member.lua, bots_party.lua), with its
-- settings under its character id.
--
--   !recruit                      your recruits
--   !recruit add <Name>           a bot player in your party becomes your recruit
--   !recruit call <Name|all>      it logs in beside you and joins your party
--   !recruit dismiss <Name|all>   it leaves your party and logs out
--   !recruit release <Name>       it is a free bot player again (an enlisted squad mate: a squad mate again)
--   (a last word "panel" also answers with the Squads menu's lines, squadpanel:rec|... and squadpanel:recend|...)
--
-- Stage 2 (2026-12-10), the record: a squad mate can be ENLISTED. A character is made from its squad row (name, race,
-- face, nation, jobs, levels, exp) and the row stays the record: what the row says is put on the character when it logs
-- in, and the levels the character gains are written back to squad_job.
-- First call enlists the mate automatically. Its card remains the record.
--   !recruit enlist <slot|Name>   that squad mate becomes a recruit (it must be dismissed, and not on a venture)
-- While it is enlisted, the squad's Call for that mate calls the recruit (squad.lua callMate asks xi.recruits.callMate).
-- Release undoes it: the mate is a squad mate again with the levels it gained; its character is kept for the next time.
--
-- Borrowed from its owner while it is a recruit (decided in the plan): the level cap (never under the limit breaks of
-- the bot's own level) and the quested weapon skills (given at a sync, taken back at release).
--
-- Stage 3 (2026-12-10), player rules: a recruit takes no loot (it passes on everything in its pool, and the bots' own
-- loot rules leave it out: bots_live_loot.lua readPool), and a world setting gives recruits max skills:
--   !recruit maxskills on|off     (GM) recruits' combat and magic skills are kept at their caps; off by default
--   !recruit allowance on|off     (GM, 2026-12-11) world level 3: an owner pays for a recruit's job supplies when it is
--                                 short (squad_recruit_kit.lua K.allowance); off by default (it uses what is in its bags)
-- Mob gil (2026-12-10): the gil a recruit gains while it is in your party is handed to you at the next pass (handGil).
-- !recruit conversion check previews first calls. Legacy switches and bulk undo cannot change a roster.
-- The kit of an enlisted mate (2026-12-10): its settings, outfit, ammunition and automaton, squad_recruit_kit.lua.
-- Merits (2026-12-10): squad_recruit_merits.lua (!recruit merits <Name>, !recruit merit <Name> <merit> [down] [n]).
--
-- Who is whose is kept in the database, table squad_body (Squadmates V2, 2026-12-11, squad_body.cpp), so a backup or a
-- restore takes it along. The old file squad_recruits_state.lua is read once into the table and renamed *.imported; a
-- map server without SquadBodyEngine still uses the file.
--
-- Wiring: one init.txt line after custom/lua/bots.lua (custom/lua/squad_recruits.lua); bots_life.lua calls
-- xi.recruits.tick and xi.recruits.isRecruit (three marked places); squad.lua's callMate asks xi.recruits.callMate.
-- Lua only: a restart, no rebuild.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('squad_recruits')

xi = xi or {}
xi.recruits = xi.recruits or {}
local R = xi.recruits
local okMember, MEMBER = pcall(require, 'modules/custom/v2/member')
-- (2026-12-19, the owner's travel-time decisions) the call/death timer is travel time: a call is accepted at once (xi.callTimer)
local T = require('modules/custom/lua/call_timer')

-- xi.v2.member, or nil on a server without the V2 folder
local function member()
    local v2 = rawget(xi, 'v2')
    local M = type(v2) == 'table' and v2.member or nil
    if type(M) ~= 'table' and okMember and type(MEMBER) == 'table' then
        M = MEMBER
    end

    return type(M) == 'table' and M or nil
end

-- (Squadmates V2 step 5, design 3.3) is this perk on for this body (the world's preset and a GM's setting,
-- xi.v2.member)? A server without the V2 folder: on, as before the perks were options.
local function perkOn(bot, name)
    local M = member()
    if not M or type(M.perk) ~= 'function' then
        return true
    end

    return M.perk(bot, name) == true
end

R.perkOn = perkOn

-- ... and in this world, for a place with no body at hand (a command's answer)
local function perkWorld(name)
    local M = member()
    if not M or type(M.worldOn) ~= 'function' then
        return true
    end

    return M.worldOn(name) == true
end

R.STATE_PATH   = R.STATE_PATH or 'modules/custom/lua/squad_recruits_state.lua'
R.MAX_OWNED    = 18  -- recruits one character may have (your party still has six places); 9 until 2026-12-10, the owner: "we're upping it to 18"
R.TICK_EVERY   = 5   -- seconds between passes
R.TICK_BUSY    = 1   -- ... while a recruit is on its way in or out (2 until step 5b: design 9.1, a call in under 3 seconds)
R.OWNER_GONE_S = 60  -- its owner is not in the world this long: it logs out (a zone change is much shorter)
R.JOIN_TRIES   = 12  -- passes a called recruit keeps trying to join before it gives up and goes home
R.LOGIN_EVERY  = 20  -- seconds between two tries to log a called recruit in
R.APART_S      = 5   -- (realistic travel) seconds in another area and not in its owner's party before it makes the way
R.MOVE_EVERY   = 15  -- seconds between two tries to bring a called recruit to its owner's area
R.SYNC_EVERY   = 60  -- seconds between two looks at the owner's level cap and weapon skills, and at the record
-- (2026-12-18, Discord tealeah "Apply Not Working for Squad Mate") seconds before a job change that waits for the end of a
-- fight is looked at again (else up to R.SYNC_EVERY after the fight)
R.JOB_AFTER_FIGHT = 5
R.SETTLE_S     = 2   -- seconds a character is in the world before its row is put on it (its log in is finished first;
                     -- 4 until step 5b. BotLogin logs it in at once, so this waits only for what the log in sets off.
                     -- Every call writes its times to the log: "[recruits] <name> called: ...")
R.STRIP_TRIES  = 10  -- (2026-12-11) failed log ins to give back issued gear before it is tried only every R.STRIP_SLOW_S
R.STRIP_SLOW_S = 600
R.RAISED_NEAR  = 10  -- (2026-12-11) yalms: up again this near where it fell is a Raise (no wait), not its Home Point
R.GIVE_EVERY   = 600 -- (2026-12-11, recruits' bags) seconds between two tries to give a released recruit's things back
R.ENLIST_VAR   = '[Recruit]Enlistment' -- legacy flag, ignored by V2
R.SKILLS_VAR   = '[Recruit]MaxSkills'  -- server variable: 1 = recruits' skills are kept at their caps
R.ALLOW_VAR    = '[Recruit]Allowance'  -- (2026-12-11) server variable: 1 = owners pay for recruits' supplies at level 3
R.CONVERT_VAR  = '[Recruit]Converted'  -- legacy flag, ignored by V2
R.GIL_MAX      = 999999999 -- the most gil a character carries (a recruit keeps its share while its owner is there)
R.NAME_LETTERS = { 'a', 'o', 'e', 'i', 'u' } -- a taken name gets "a", then "o" ... (the plan's name rule)
R.GUEST_KEEP_S = 100 * 86400 -- a visitor's recruit character is kept this long after its owner was last seen here
                             -- (an open world keeps a visitor's place 90 days: launcher_passport.py LOCKER_DAYS)

-- [bot character id] = {
--   owner = character id (0: released, its borrowed weapon skills still to take back), at = when it was recruited,
--   out = 1 called / 0 dismissed, name, mj / ml / sj / sl = its jobs and levels when last seen (the menu shows them
--   while it is away), ws = { the weapon skill unlock ids it borrowed },
--   mate = the squad mate it was made from (squad_mate.id; 0 = a recruited bot player), built = 1 once its jobs, levels,
--   skills and spells were put on it and checked, off = 1 a discharged mate's character, kept for the next enlistment,
--   snap = the mate's "job:level:exp" rows when it was enlisted (for a look, should a record ever need repair),
--   travel (2026-12-10): g = 1 its owner is a visitor from another world, seen = when its owner was last in the world,
--   on = its owner's name, mn = its mate's name, lk = its mate's race * 256 + face (who it was made from: a visit
--   numbers a squad anew, so a visitor's recruits are found again by these names),
--   strip (2026-12-11) = 1 a discharged mate's character that was away at its release: it logs in once by itself so
--   that its issued gear and borrowed weapon skills are taken back (step), then logs out,
--   recruits' bags (2026-12-11, world level 3): bag = 1 its character's inventory and wardrobes hold its owner's things
--   (its squad bag went into them: R.fillBag), give = 1 they are still to go back (released or set aside: giveBack, once
--   it is offline), gto = where they go: the mate's squad bag (its id), 0 the trove }
local state    = nil
local run      = {} -- [bot id] = what only matters while the server runs (tries, timers); never saved
local lastTick = 0
local busy     = false
local noted    = false -- an entry was changed outside a pass's own result: the next pass saves
local chatOwners = {}  -- [owner id] = true: an enlisted mate is with it (squad chat is polled for it, R.tick)

-----------------------------------
-- the state file (a map server without SquadBodyEngine; and the one import into the table, below)
-----------------------------------
local function loadFile()
    local out = {}
    local f = io.open(R.STATE_PATH, 'r')
    if not f then
        -- (2026-12-11) save() was stopped between its two renames: the copy before it is the file
        f = io.open(R.STATE_PATH .. '.bak', 'r')
        if f then
            print('[recruits] ' .. tostring(R.STATE_PATH) .. ' is missing: read from its .bak')
        end
    end

    if not f then
        return out
    end

    local text = f:read('*a') or ''
    f:close()
    -- read as text, never run: a damaged file loses entries, it cannot do anything else
    for id, body in text:gmatch('%[(%d+)%]%s*=%s*{(.-)}') do
        local e = { ws = {} }
        for key, value in body:gmatch('(%a+)%s*=%s*(%d+)') do
            e[key] = tonumber(value)
        end

        for key, value in body:gmatch("(%a+)%s*=%s*'([^']*)'") do
            if key == 'name' then
                e.name = value
            elseif key == 'snap' then
                e.snap = value
            elseif key == 'on' then
                e.on = value
            elseif key == 'mn' then
                e.mn = value
            elseif key == 'ws' then
                for n in value:gmatch('%d+') do
                    e.ws[#e.ws + 1] = tonumber(n)
                end
            end
        end

        if e.owner ~= nil then
            e.at, e.out, e.name = e.at or 0, e.out or 0, e.name or '?'
            e.mj, e.ml, e.sj, e.sl = e.mj or 0, e.ml or 0, e.sj or 0, e.sl or 0
            e.mate, e.built, e.off, e.snap = e.mate or 0, e.built or 0, e.off or 0, e.snap or ''
            e.g, e.seen, e.lk, e.on, e.mn = e.g or 0, e.seen or 0, e.lk or 0, e.on or '', e.mn or ''
            e.strip = e.strip or 0
            e.bag, e.give, e.gto = e.bag or 0, e.give or 0, e.gto or 0
            e.rec = e.rec or 0
            out[tonumber(id)] = e
        end
    end

    return out
end

local function saveFile(st)
    local tmp = tostring(R.STATE_PATH) .. '.tmp'
    local f = io.open(tmp, 'w')
    if not f then
        print('[recruits] could not write ' .. tmp)
        return false
    end

    local ids = {}
    for id in pairs(st) do
        ids[#ids + 1] = id
    end

    table.sort(ids)
    f:write('-- The recruits of this world: which bot player belongs to which character (squad_recruits.lua writes this file).\n')
    f:write('return {\n')
    for _, id in ipairs(ids) do
        local e = st[id]
        f:write(string.format(
            "    [%d] = { owner = %d, at = %d, out = %d, name = '%s', mj = %d, ml = %d, sj = %d, sl = %d, ws = '%s', " ..
            "mate = %d, built = %d, off = %d, snap = '%s', g = %d, seen = %d, lk = %d, on = '%s', mn = '%s', strip = %d, " ..
            "bag = %d, give = %d, gto = %d, rec = %d },\n",
            id, e.owner, e.at or 0, e.out or 0, (tostring(e.name or '?'):gsub('[^%a?]', '')), e.mj or 0, e.ml or 0, e.sj or 0,
            e.sl or 0, table.concat(e.ws or {}, ','), e.mate or 0, e.built or 0, e.off or 0,
            (tostring(e.snap or ''):gsub('[^%d:;]', '')), e.g or 0, e.seen or 0, e.lk or 0,
            (tostring(e.on or ''):gsub('[^%a]', '')), (tostring(e.mn or ''):gsub('[^%a]', '')), e.strip or 0,
            e.bag or 0, e.give or 0, e.gto or 0, e.rec or 0))
    end

    f:write('}\n')
    -- (2026-12-11) the whole file or none of it: written to .tmp first, the old file kept as .bak. A file cut short by a
    -- crash lost the entries after the cut, and a lost entry is a bot player again (bots_life.lua), with the mate's name.
    local okW = f:flush()
    f:close()
    if not okW then
        print('[recruits] could not write ' .. tmp)
        os.remove(tmp)
        return false
    end

    local path, bak = R.STATE_PATH, R.STATE_PATH .. '.bak'
    local hadOld = io.open(path, 'r')
    if hadOld then
        hadOld:close()
        os.remove(bak)
        if not os.rename(path, bak) then
            os.remove(path) -- (no .bak this time; the new file still replaces it whole)
        end
    end

    if not os.rename(tmp, path) then
        print('[recruits] could not put ' .. tmp .. ' in place of ' .. tostring(path))
        return false
    end

    return true
end

-----------------------------------
-- who is whose in the database (Squadmates V2, 2026-12-11): the table squad_body (squad_body.cpp)
-- The file was outside every backup, and after a database restore an unrelated bot could become a squad mate. With the
-- table, ownership goes wherever the database goes. The file is read once, into an empty table, and then renamed.
-----------------------------------
R.IMPORTED_VAR = '[Recruit]BodiesImported' -- server variable: 1 = the old file was put into the table (never again)

local function dbReady()
    return type(SquadBodyEngine) == 'function' and type(GetSquadBodies) == 'function' and type(SaveSquadBodies) == 'function'
end

local importPending = false -- the file was read into the state, but the table has not taken it yet
local readFailedSaid = false

-- an entry as the table takes it (the same fields; its borrowed weapon skills as "id,id,...", names as the file had them)
local function rowOf(e)
    return {
        owner = e.owner or 0, at = e.at or 0, out = e.out or 0, name = (tostring(e.name or '?'):gsub('[^%a?]', '')),
        mj = e.mj or 0, ml = e.ml or 0, sj = e.sj or 0, sl = e.sl or 0, ws = table.concat(e.ws or {}, ','),
        mate = e.mate or 0, built = e.built or 0, off = e.off or 0, snap = (tostring(e.snap or ''):gsub('[^%d:;]', '')),
        g = e.g or 0, seen = e.seen or 0, lk = e.lk or 0, on = (tostring(e.on or ''):gsub('[^%a]', '')),
        mn = (tostring(e.mn or ''):gsub('[^%a]', '')), strip = e.strip or 0, bag = e.bag or 0, give = e.give or 0,
        gto = e.gto or 0, rec = e.rec or 0,
    }
end

local function entryOf(row)
    local e = {}
    for key, value in pairs(row) do
        e[key] = value
    end

    e.ws = {}
    for n in tostring(row.ws or ''):gmatch('%d+') do
        e.ws[#e.ws + 1] = tonumber(n)
    end

    e.name, e.snap, e.on, e.mn = e.name ~= '' and e.name or '?', e.snap or '', e.on or '', e.mn or ''
    return e
end

local function saveDb(st)
    local rows = {}
    for id, e in pairs(st) do
        rows[id] = rowOf(e)
    end

    local ok, saved = pcall(SaveSquadBodies, rows)
    if not ok or saved ~= true then
        print('[recruits] who is whose could not be written to the table squad_body: ' .. tostring(ok and 'the database refused it' or saved))
        return false
    end

    return true
end

-- the import is done: the file (and its .bak) is renamed, and the server variable keeps it from ever being read again
local function importDone(count)
    importPending = false
    SetServerVariable(R.IMPORTED_VAR, 1)
    for _, path in ipairs({ R.STATE_PATH, R.STATE_PATH .. '.bak' }) do
        local f = io.open(path, 'r')
        if f then
            f:close()
            os.remove(path .. '.imported')
            if not os.rename(path, path .. '.imported') then
                print('[recruits] could not rename ' .. tostring(path) .. ' (it is not read again: ' .. R.IMPORTED_VAR .. ' is set)')
            end
        end
    end

    print(string.format('[recruits] %d recruit(s) moved from %s into the table squad_body', count, tostring(R.STATE_PATH)))
end

-- A preview may read the old file but must not mark it imported, rename it or write the table.
local function load(preview)
    if state then
        return state
    end

    if not dbReady() then
        if preview then
            return loadFile()
        end

        state = loadFile()
        return state
    end

    local ok, rows = pcall(GetSquadBodies)
    if not ok or type(rows) ~= 'table' then
        -- not kept: the next call reads again, and nothing is saved meanwhile (an empty state saved would free every recruit)
        if not readFailedSaid then
            readFailedSaid = true
            print('[recruits] the table squad_body could not be read: recruits are left as they are until it can')
        end

        if preview then
            return nil
        end

        return {}
    end

    readFailedSaid = false
    local entries = {}
    for id, row in pairs(rows) do
        entries[tonumber(id)] = entryOf(row)
    end

    local needsImport = next(entries) == nil and GetServerVariable(R.IMPORTED_VAR) ~= 1
    if preview then
        return needsImport and loadFile() or entries
    end

    state = entries
    if needsImport then
        local old = loadFile()
        local count = 0
        for _ in pairs(old) do
            count = count + 1
        end

        if count > 0 then
            state = old
            importPending = true
            if saveDb(state) then
                importDone(count)
            end
        else
            SetServerVariable(R.IMPORTED_VAR, 1)
        end
    end

    return state
end

local function save()
    if not dbReady() then
        return saveFile(load())
    end

    if state == nil then
        return false -- the table could not be read: nothing to write over it
    end

    if not saveDb(state) then
        return false
    end

    if importPending then
        local count = 0
        for _ in pairs(state) do
            count = count + 1
        end

        importDone(count)
    end

    return true
end

-- (tests and tools) the state as read, and a save of it; R.forgetState drops the cache so the next read is fresh
R.loadState = load
R.saveState = save
function R.forgetState()
    state, importPending = nil, false
end

-----------------------------------
-- small helpers
-----------------------------------
local function ready()
    return type(BotIsBot) == 'function' and type(BotList) == 'function' and type(BotJoinParty) == 'function' and
        type(BotLogin) == 'function' and type(BotLogout) == 'function'
end

-- (2026-12-21, owner: "if everything works as it should, the messages are not needed") what happens every time a
-- squad mate is called (enlisted, its bag unpacked, on the way, ready, in the party) goes to the map server's log only.
-- The player is told what needs them: a refusal, something left behind, a name that had to change.
local function routine(player, text)
    print(string.format('[recruits] %s: %s', player and tostring(player:getName()) or '-', text))
end

R.routine = routine

local function tell(player, text)
    local record = rawget(xi, 'record')
    if record ~= nil and next(record.sessions) ~= nil then
        record.answer(player, string.format('[Recruit] %s', text))
    end

    pcall(function()
        local channel = xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3
        if channel ~= nil then
            player:printToPlayer('[Recruit] ' .. text, channel)
        else
            player:printToPlayer('[Recruit] ' .. text)
        end
    end)
end

-- (2026-12-16) the plans menu's path: the switch "Alliances and plans" on and this player's squadmates New (squad.lua
-- xi.squad.plansOn; on a server without it yet, the switch alone). There a recruited bot player is called a squadmate:
-- "recruit" is what the player does
local function plansOn(player)
    if type(rawget(xi.squad, 'plansOn')) == 'function' then
        return xi.squad.plansOn(player)
    end

    return xi.squad.alliancesOn()
end

R.plansOn = plansOn

local jobNames = nil
local function jobName(id)
    if jobNames == nil then
        jobNames = {}
        for name, value in pairs(type(xi.job) == 'table' and xi.job or {}) do
            if type(value) == 'number' and type(name) == 'string' and #name == 3 then
                jobNames[value] = name
            end
        end
    end

    return jobNames[id or 0] or '-'
end

-- (alliances, 2026-12-13) with its owner: in the owner's party, or in another party of the owner's alliance (outside an
-- alliance getAlliance is the party). Which party it stands in is kept by alliance_form.lua.
local function inParty(bot, owner)
    local ok, party = pcall(function()
        return xi.squad.alliancesOn() and owner:getAlliance() or owner:getParty() -- (the party alone with alliances switched off)
    end)

    for _, member in pairs((ok and type(party) == 'table') and party or {}) do
        if member:getID() == bot:getID() then
            return true
        end
    end

    return false
end

-- a recruit never arrives inside a Mog House
local function canArrive(owner)
    if T.realistic() ~= nil then
        return true -- (it comes to the door)
    end

    local ok, inside = pcall(function()
        return owner:isInMogHouse()
    end)

    return not (ok and inside)
end

-- (2026-12-12, Discord blitz) its owner is in a battlefield nobody can enter any more (begun, or full). -> why, or nil
-- (id: for this member)
local function arenaClosed(owner, id)
    local arena = type(rawget(xi, 'v2')) == 'table' and rawget(xi.v2, 'arena') or nil
    if type(arena) ~= 'table' then
        return nil
    end

    local ok, why = pcall(arena.closed, owner, id)
    return ok and why and (arena.WHY[why] or why) or nil
end

local function remember(bot, e)
    local mj, ml, sj, sl = bot:getMainJob(), bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl()
    if e.mj == mj and e.ml == ml and e.sj == sj and e.sl == sl then
        return false
    end

    e.mj, e.ml, e.sj, e.sl = mj, ml, sj, sl
    return true
end

local function wsMax()
    local top = 0
    for _, value in pairs(type(xi.wsUnlock) == 'table' and xi.wsUnlock or {}) do
        if type(value) == 'number' and value > top then
            top = value
        end
    end

    return top > 0 and top or 64
end

-- what it borrowed goes back (its own quested weapon skills, if it ever earns any, are not in e.ws and stay)
local function unborrow(bot, e)
    for _, w in ipairs(e.ws or {}) do
        pcall(function()
            bot:delLearnedWeaponskill(w)
        end)
    end

    e.ws = {}
end

local function logout(id)
    pcall(function()
        if type(BotHeal) == 'function' then
            BotHeal(id, false)
        end
    end)

    BotLogout(id)
end

-- beside its owner, on a free place of its own (custom/v2/pace.lua: never in a wall, never on another member), for a
-- recruit that is offline
local function place(id, owner)
    local zone, rot = owner:getZoneID(), owner:getPos().rot or 0
    local x, y, z = xi.v2.pace.beside(id, owner)
    -- (alliances) its owner is in Dynamis: it logs in at the entrance and walks in from there (alliance_entry.lua)
    local entry = xi.alliance and xi.alliance.entry
    if entry and entry.loginSpot then
        zone, x, y, z, rot = entry.loginSpot(zone, x, y, z, rot)
    end

    return BotPlace(id, zone, x, y, z, rot)
end

-- to its owner's area, for a recruit that is online somewhere else (as !bots come does)
local function bring(bot, owner)
    -- (2026-12-15) with alliances switched off, the release's move
    if not xi.squad.alliancesOn() then
        local pos, zone = owner:getPos(), owner:getZoneID()
        if xi.navguard and xi.navguard.setPos then
            xi.navguard.setPos(bot, pos.x + 1, pos.y, pos.z + 1, pos.rot, zone, pos)
        else
            bot:setPos(pos.x + 1, pos.y, pos.z + 1, pos.rot, zone)
        end

        return
    end

    local x, y, z = xi.v2.pace.beside(bot, owner)
    bot:setPos(x, y, z, owner:getPos().rot, owner:getZoneID())
end

-- whose call and fall a recruit's are (call_timer.lua): its squad row's (on the owner), or a recruited bot player's own
local function timerOf(id, e)
    return (e.mate or 0) ~= 0 and { mate = e.mate } or { bot = id }
end

R.timerOf = timerOf

-- (2026-12-19, the owner's travel-time decisions) on its way: its trip ([Bot]BackAt, call_timer.lua: a call in the field,
-- its Home Point after a fall) runs, or is due and waits out its owner's fight (T.left). It is not put beside its owner: it
-- logs in where it is, joins the party there, and bots.lua's zone follow brings it once its trip is over
-- (xi.bots.backReady). A trip that is due with no fight: brought as before. id: its character (online or not)
local function onItsWay(id, owner)
    local back = T.botVar(id, T.BOT_BACK)
    if back > os.time() then
        return true
    end

    if T.realistic() ~= nil and xi.botTravel.travelling(id) then
        return true
    end

    return back > 0 and owner ~= nil and select(2, T.left(owner, id)) == 'fight'
end

R.onItsWay = onItsWay

-- its fall: what it costs and gives back (Squadmates V2 step 3); up again where it fell (a Raise, its Reraise): no trip home
-- (2026-12-19, the owner's travel-time decisions) the trip home starts when it heads to its Home Point (call_timer.lua
-- T.homeTrip), not here
local function noteFall(bot, owner, e, r)
    if (e.mate or 0) == 0 then
        return
    end

    -- at 0 HP only: isDead() is also true while it changes areas (status Disappear), and a change of area taken for a
    -- fall kept a recruit in the other area for as long as its owner fought
    local dead = bot:isDead() and bot:getHP() == 0
    if dead and not r.fell then
        local pos = bot:getPos()
        r.fell = { zone = bot:getZoneID(), x = pos.x, y = pos.y, z = pos.z }
        pcall(R.chargeFall, bot, e, r) -- (Squadmates V2 step 3: its fall's exp is taken from its row)
        -- (2026-12-23) its "knocked out" line, beside its player (one that logged in dead lies with the fall it logged out with)
        if bot:getZoneID() == owner:getZoneID() and bot:getLocalVar(T.DEAD_IN) ~= 1 then
            pcall(R.speaks, owner, e, 'death')
        end
    elseif not dead and r.fell then
        local pos, at = bot:getPos(), r.fell
        r.fell = nil
        -- A Home Point on another floor can share the fall site's map coordinates.
        local dy = at.y and pos.y and (pos.y - at.y) or 0
        if bot:getZoneID() == at.zone and (pos.x - at.x) ^ 2 + dy ^ 2 + (pos.z - at.z) ^ 2 <= R.RAISED_NEAR ^ 2 then
            T.raised(owner, { mate = e.mate })
            pcall(R.returnFall, bot, e, at.charge) -- (raised: what the Raise gave back goes back to the row)
        end
    end
end

R.noteFall = noteFall

-- (2026-12-11, Discord bug report) a fallen mate that is called comes back up, as a Classic mate is called back fresh: its
-- body goes to its Home Point now (the game's own way up, as for any character). (2026-12-19, the owner's travel-time
-- decisions) the call releases it, its trip back starts now (call_timer.lua T.homeTrip) and it arrives after the
-- call/death timer, never in a fight. A Raise brings it back at once. (2026-12-20, the owner) for every member, as a bot
-- player: the perk "Call back after a fall" is retired. Not in a battlefield or an instance its player is in, nor while it
-- holds a Raise for "get up" (call_timer.lua T.releaseOnCall). -> true when it was sent up, and T.releaseOnCall's answer
R.riseOnCall = function(bot, owner, e)
    local how = T.releaseOnCall(bot, owner)
    return how == 'sent', how
end

-----------------------------------
-- (2026-12-11, recruits' bags; plan recruit-bags-s1-plan-2026-12-11.md) at world level 3 an enlisted mate's things are
-- its own character's: its inventory (made 80 slots big) and Mog Wardrobes 1-7. The Bag window shows them in the mate's
-- place (xitrove.lua), and the game equips, eats and uses from them as for any character. The C++ module moves them
-- (xitrove.cpp XiTroveRecruit*, only while the character is offline):
--   * before it logs in when called, what lies in the mate's squad bag goes into it (R.fillBag): at its enlistment,
--     and later what was put in the bag meanwhile. What does not fit stays in the bag, shown beside it.
--   * released, or set aside, its things go back once it is offline (giveBack): into the mate's squad bag, then the
--     trove. Nothing is deleted, and a character with things still to give back is never removed (spare).
-----------------------------------
local function levelThree()
    return R.kit ~= nil and type(R.kit.levelThree) == 'function' and R.kit.levelThree() == true
end

local function backend(name)
    local fn = rawget(_G, name)
    return type(fn) == 'function' and fn or nil
end

local function plural(n, one, many)
    return n == 1 and one or many
end

R.fillBag = function(owner, id, e)
    local fn = backend('XiTroveRecruitFill')
    if (e.mate or 0) == 0 or fn == nil or not levelThree() then
        return 0
    end

    -- Old level 1/2 and Hub stock must enter the squad bag before it goes to the character.
    if type(xi.squad) == 'table' and type(xi.squad.convertSupplyCounters) == 'function' then
        xi.squad.convertSupplyCounters(owner, { id = e.mate, name = e.mn or e.name })
    end

    local okF, r = pcall(fn, owner, id, e.mate)
    if not okF or type(r) ~= 'table' or r.ok ~= true then
        print(string.format('[recruits] %s: its squad bag could not go into its bags (%s)', tostring(e.name),
            okF and type(r) == 'table' and tostring(r.code) or tostring(r)))
        return 0
    end

    if e.bag ~= 1 then
        e.bag, noted = 1, true
    end

    local moved, left = tonumber(r.moved) or 0, tonumber(r.left) or 0
    if moved > 0 then
        routine(owner, string.format('%s put %d %s from its squad bag into its own bags.', e.name, moved, plural(moved, 'stack', 'stacks')))
    end

    if left > 0 then
        tell(owner, string.format('%d %s stay%s in %s\'s squad bag (no room, or it cannot carry %s): the Bag window shows %s beside it.',
            left, plural(left, 'stack', 'stacks'), left == 1 and 's' or '', e.name, plural(left, 'it', 'them'), plural(left, 'it', 'them')))
    end

    return moved
end

-- its things back to its owner (e.give). -> true when nothing is left to give back
local function giveBack(owner, id, e, r)
    local fn = backend('XiTroveRecruitEmpty')
    if fn == nil then
        return false
    end

    local okF, res = pcall(fn, owner, id, e.gto or 0)
    if okF and type(res) == 'table' and res.ok ~= true and res.code == 'nomate' and (e.gto or 0) ~= 0 then
        e.gto, noted = 0, true -- (its mate is gone: the trove)
        okF, res = pcall(fn, owner, id, 0)
    end

    if not okF or type(res) ~= 'table' or res.ok ~= true then
        if not r.giveTold then
            r.giveTold = true
            print(string.format('[recruits] %s: its things could not go back yet (%s)', tostring(e.name),
                okF and type(res) == 'table' and tostring(res.code) or tostring(res)))
        end

        return false
    end

    local bag, trove, left = tonumber(res.bag) or 0, tonumber(res.trove) or 0, tonumber(res.left) or 0
    if bag + trove > 0 then
        local where = {}
        if bag > 0 then
            where[#where + 1] = string.format('%d into its squad bag', bag)
        end

        if trove > 0 then
            where[#where + 1] = string.format('%d into your trove', trove)
        end

        -- (only what went to the trove is told: its squad bag is where its things belong anyway)
        if trove > 0 then
            tell(owner, string.format('%s gave its things back: %s.', e.name, table.concat(where, ', ')))
        else
            routine(owner, string.format('%s gave its things back: %s.', e.name, table.concat(where, ', ')))
        end
    end

    if left > 0 then
        if not r.giveTold then
            r.giveTold = true
            tell(owner, string.format('%d %s stay with %s for now (its squad bag and your trove are full, or %s cannot be stored). ' ..
                'It tries again every %d minutes.', left, plural(left, 'stack', 'stacks'), e.name, plural(left, 'it', 'they'), math.floor(R.GIVE_EVERY / 60)))
        end

        return false
    end

    e.give, e.bag, noted, r.giveTold = 0, 0, true, nil
    return true
end

-----------------------------------
-- who is whose
-----------------------------------
-- (a discharged mate's kept character counts: the roster must leave it alone too)
R.isRecruit = function(id)
    local e = load()[id]
    return e ~= nil and e.owner ~= 0
end

R.ownerOf = function(id)
    local e = load()[id]
    return (e ~= nil and e.owner ~= 0) and e.owner or nil
end

-- a character's recruits: bot character ids, oldest first (not the kept characters of discharged mates)
R.of = function(ownerId, entries)
    local st, ids = entries or load(), {}
    for id, e in pairs(st) do
        if e.owner == ownerId and ownerId ~= 0 and e.off ~= 1 then
            ids[#ids + 1] = id
        end
    end

    table.sort(ids, function(a, b)
        if st[a].at ~= st[b].at then
            return st[a].at < st[b].at
        end

        return a < b
    end)

    return ids
end

local function findMine(player, word, ids)
    local key = string.lower(tostring(word or ''))
    local st = load()
    for _, id in ipairs(ids or R.of(player:getID())) do
        if string.lower(st[id].name) == key or tostring(id) == key then
            return id, st[id]
        end
    end

    return nil
end

-- the recruit an owner's squad mate was enlisted as: its bot id and entry (a kept character too when `kept`)
local function ofMate(ownerId, mateId, kept, entries)
    for id, e in pairs(entries or load()) do
        if e.owner == ownerId and e.mate == mateId and mateId ~= 0 and (kept or e.off ~= 1) then
            return id, e
        end
    end

    return nil
end

-- for squad_recruit_merits.lua and squad_recruit_kit.lua
R.tell, R.jobName, R.find = tell, jobName, findMine

-- (2026-12-19) the character of this player's squad row, or nil (call_timer.lua T.bodyOf: a squadmate's trip is its body's)
R.bodyOf = function(ownerId, mateId)
    return (ofMate(ownerId, tonumber(mateId) or 0, false))
end

R.mateOf = function(id)
    local e = load()[id]
    return (e ~= nil and e.owner ~= 0 and e.off ~= 1 and (e.mate or 0) ~= 0) and e.mate or nil
end

-- (2026-12-11, recruits' bags) the character whose own bags hold this squad mate's things: an enlisted mate at world
-- level 3, or a released one whose things are still to go back. -> bot id, its name | nil (its squad bag holds them)
-- (xitrove.lua: the Bag window; squad_bags.lua: what the Gear view offers it)
R.bagOf = function(ownerId, mateId)
    local id, e = ofMate(ownerId, tonumber(mateId) or 0, true)
    if not id then
        return nil
    end

    if (e.off ~= 1 and levelThree()) or (e.give == 1 and e.bag == 1) then
        return id, e.name
    end

    return nil
end

-----------------------------------
-- the record: the squad rows of an enlisted mate (squad.cpp: GetSquad, SetSquadJob)
-----------------------------------
-- an owner's squad rows, or nil when they could not be read (then nothing is concluded from them)
local function squadOf(ownerId, cache)
    if cache and cache[ownerId] ~= nil then
        return cache[ownerId] or nil
    end

    local squad = nil
    if type(GetSquad) == 'function' then
        local ok, rows = pcall(GetSquad, ownerId)
        if ok and type(rows) == 'table' then
            squad = rows
        end
    end

    if cache then
        cache[ownerId] = squad or false
    end

    return squad
end

-- is this mate away on a venture? (squad_ventures.lua)
local function onVenture(player, mate)
    if type(xi.squad) == 'table' and type(xi.squad.ventures) == 'table' and type(xi.squad.ventures.away) == 'function' then
        local okA, away = pcall(xi.squad.ventures.away, player, mate)
        return okA and away and true or false
    end

    return false
end

-- A visitor from another world (co-op, the hub). Travel (2026-12-10, the owner: "recruits can travel to other worlds
-- too, because we're gonna convert everyone's squad mates"): the squad rows are the record and travel in the passport
-- (launcher_passport.py), so in a converted world a visitor's mates are enlisted here exactly as a resident's are, as
-- characters of THIS world made from the rows. What they gain goes into the rows and home with them. A visit numbers
-- the visitor and its squad anew, so on the next visit its characters are found again by the two names (adopt, below).
local function isGuest(player)
    local ok, yes = pcall(function()
        return xi.coop ~= nil and type(xi.coop.isGuest) == 'function' and xi.coop.isGuest(player)
    end)

    return ok and yes and true or false
end

-- letters only, as names are kept in the state file
local function plainName(text)
    return (tostring(text or ''):gsub('[^%a]', ''))
end

local function lookOf(mate)
    return (tonumber(mate.race) or 0) * 256 + (tonumber(mate.face) or 0)
end

-- Its squad mate is not the mate it was made from: the character is set aside and never called again. (Its name is
-- free for a new character: spare.)
local function unlink(id, e)
    -- (2026-12-11) what it was issued and borrowed as that mate goes back, at a log in of its own (step), as at a release
    -- while it is away
    if e.off ~= 1 and e.built == 1 then
        e.strip = 1
    end

    -- (2026-12-11, recruits' bags) its things go back to its owner's trove (the mate in its place is another one)
    if e.bag == 1 then
        e.give, e.gto = 1, 0
    end

    e.off, e.out, e.mate, e.snap = 1, 0, 0, ''
    noted = true
    if R.merits and R.merits.forget then
        pcall(R.merits.forget, id)
    end
end

-- Is this entry still about THIS mate? A squad that comes back from a visit is put in place slot by slot, so a
-- mate's number can come back as another mate. Renamed (!squad rename: same race and face): the same mate, its new
-- name is noted (the character keeps the name it has). Another name AND another look: another mate.
local function sameMate(e, mate, preview)
    local name, look = plainName(mate.name), lookOf(mate)
    if preview then
        return (e.mn or '') == '' or (e.lk or 0) == 0 or e.mn == name or e.lk == look
    end
    if (e.mn or '') == '' or (e.lk or 0) == 0 then
        if e.mn ~= name or e.lk ~= look then
            e.mn, e.lk, noted = name, look, true -- (an entry from before these were kept)
        end

        return true
    end

    if e.mn == name then
        return true
    end

    if e.lk == look then
        e.mn, noted = name, true
        return true
    end

    return false
end

-- ofMate, checked: the entry is still about this mate. -> id, entry | nil
local function linked(ownerId, mate, kept)
    local id, e = ofMate(ownerId, mate.id, kept)
    if not id then
        return nil
    end

    if not sameMate(e, mate) then
        unlink(id, e)
        save()
        return nil
    end

    return id, e
end

-- the mate's row: mate, true | nil, true (the squad was read and the mate is not in it) | nil, false (not read)
local function mateRow(ownerId, mateId, cache)
    local squad = squadOf(ownerId, cache)
    if not squad then
        return nil, false
    end

    for _, mate in pairs(squad) do
        if type(mate) == 'table' and mate.id == mateId then
            return mate, true
        end
    end

    return nil, true
end

-- (squad_recruit_kit.lua: the mate's row for its automaton). (2026-12-11) Set here, below mateRow: above it, the name
-- was still the global mateRow (nil), so an enlisted Puppetmaster never got the mate's automaton.
R.mateRow = mateRow

-- (2026-12-24, Discord Hasuko: "Reloading a squadmate from backup creates a duplicate squadmate") A squad put back from a
-- backup (launcher_squad_backup.py restore) numbers every mate anew, as a visit does. The character made for a mate then
-- had no card, and the card got a second character at its next call: the first one gave up its name (Rodiona) and stayed
-- in the world for good, one more with every restore. The two below let the character serve its mate's card again.

-- a character whose own card is gone: the card of its owner's squad that has its mate's name and look and that no
-- character serves. Never for a recruited bot player (its card was made from it) or a visitor's. -> the row | nil
local function cardAgain(e, cache, entries)
    if (e.rec or 0) == 1 or (e.g or 0) == 1 or (e.mn or '') == '' or (e.mate or 0) == 0 or (e.owner or 0) == 0 then
        return nil
    end

    for _, mate in pairs(squadOf(e.owner, cache) or {}) do
        if type(mate) == 'table' and mate.id ~= e.mate and plainName(mate.name) == e.mn and
            ((e.lk or 0) == 0 or e.lk == lookOf(mate)) and not ofMate(e.owner, mate.id, true, entries)
        then
            return mate
        end
    end

    return nil
end

-- the other way round, for a card that no character serves: the character of this owner that was made for a mate of
-- this card's name and look and whose own card is gone (the newest, should there be several). -> bot id, entry | nil
R.servedBefore = function(ownerId, mate, entries, list, cache)
    local name, look = plainName(mate.name), lookOf(mate)
    if name == '' or (ownerId or 0) == 0 then
        return nil
    end

    local foundId, found = nil, nil
    for id, e in pairs(entries or load()) do
        if e.owner == ownerId and (e.rec or 0) ~= 1 and (e.g or 0) ~= 1 and (e.mate or 0) ~= 0 and e.mate ~= mate.id and
            e.mn == name and ((e.lk or 0) == 0 or e.lk == look) and (list == nil or list[id] ~= nil)
        then
            local row, read = mateRow(ownerId, e.mate, cache)
            if read and row == nil and (found == nil or (e.at or 0) > (found.at or 0) or
                ((e.at or 0) == (found.at or 0) and id > foundId))
            then
                foundId, found = id, e
            end
        end
    end

    return foundId, found
end

local function rowLevel(mate, job)
    local info = mate.jobs and mate.jobs[job]
    return info and tonumber(info.level) or 0, info and tonumber(info.exp) or 0
end

-- the exp a character has on a job, or nil when this map server cannot say (BotJobExp comes with the rebuild batch)
local function jobExp(bot, job)
    if type(BotJobExp) ~= 'function' then
        return nil
    end

    local ok, exp = pcall(BotJobExp, bot:getID(), job)
    exp = ok and tonumber(exp) or nil
    return (exp ~= nil and exp >= 0) and exp or nil
end

local function snapshot(mate)
    local jobs, parts = {}, {}
    for job in pairs(mate.jobs or {}) do
        jobs[#jobs + 1] = job
    end

    table.sort(jobs)
    for _, job in ipairs(jobs) do
        local level, exp = rowLevel(mate, job)
        parts[#parts + 1] = string.format('%d:%d:%d', job, level, exp)
    end

    return table.concat(parts, ';')
end

-- (2026-12-23, Discord Hasuko: squadmates that levelled up under Level Sync had the HP and MP of their own level) a level
-- limit laid over a character, and its Max HP and Max MP with it. levelRestriction lowers the level and the stats, but the
-- maximum is set by updateHealth alone (the Level Sync effect calls it after its script, a script has to do it itself).
-- Without it the maximum of setLevel's full level stayed, and R.refill filled HP and MP to that
local function limitLevel(bot, level)
    bot:levelRestriction(level)
    bot:updateHealth()
end

-- a job change builds the character at the job's own level: the limit it had (Level Sync) is laid over again
local function playJob(bot, job)
    local cap = tonumber(bot:levelRestriction()) or 0
    bot:changeJob(job)
    if cap > 0 then
        limitLevel(bot, cap)
    end
end

-- one job on the character as its row says: unlocked, at that level, with that exp
local function putJob(bot, job, level, exp)
    bot:unlockJob(job)
    if bot:getMainJob() ~= job then
        bot:changeJob(job)
    end

    -- setLevel sets the level outright, past any limit on it (Level Sync, a battlefield cap, the "never above yours"
    -- perk): a body that levelled while synced played at its new level and the party lost its exp. The limit it had is
    -- laid over again at once, as the game's own level up does (charutils AddExperiencePoints).
    local cap = tonumber(bot:levelRestriction()) or 0
    bot:setLevel(level)
    if cap > 0 then
        limitLevel(bot, cap)
    end

    -- setLevel leaves the exp one point under the next level (it is the GM command's): back down to the row's
    local okN, needed = pcall(GetSquadExpNeeded, level)
    needed = okN and tonumber(needed) or 0
    if needed > 1 then
        local del = (needed - 1) - math.max(0, math.min(tonumber(exp) or 0, needed - 1))
        while del > 0 do
            local part = math.min(del, 60000)
            bot:delExp(part)
            del = del - part
        end

        pcall(function()
            bot:setCharVar('expLost', 0) -- (delExp notes it as lost exp, which a Raise would give back)
        end)
    end
end

-- The row's jobs onto the character. all: every job of the row (a build); otherwise only a job whose level on the
-- character is not the row's. Main and support job as the row says.
-- (Squadmates V2 step 3, design 5.1) The row is the one home of levels and exp: the body is BUILT from it and never
-- written back (the old `record`, character -> row once a minute, is gone). Exp is paid straight into the row
-- (modules/custom/v2/body.lua) and a fall is charged to it (noteFall), so a body whose level is not the row's is put
-- back to the row's: up after a payment, a venture or the launcher, up again after a fall cost it a level. Exp inside
-- a level is the row's alone (the body's exp bar is not looked at, so it is not set at every kill).
local function applyJobs(bot, mate, all)
    local main = tonumber(mate.mjob) or 0
    if main == 0 then
        return false
    end

    -- This body stays in the party. Release the old job's pet before putJob can change its main job.
    -- A support job change or a level refresh alone must keep the pet.
    if bot:getMainJob() ~= main and bot:getPet() ~= nil then
        bot:despawnPet()
    end

    local todo, mainTodo = {}, false
    for job in pairs(mate.jobs or {}) do
        local level = rowLevel(mate, job)
        local has = tonumber(bot:getJobLevel(job)) or 0
        if level > 0 and (all or level ~= has) then
            if job == main then
                mainTodo = true
            else
                todo[#todo + 1] = job
            end
        end
    end

    table.sort(todo)
    for _, job in ipairs(todo) do
        putJob(bot, job, rowLevel(mate, job))
    end

    -- the main job last, so the character ends on it
    if mainTodo then
        putJob(bot, main, rowLevel(mate, main))
    elseif bot:getMainJob() ~= main then
        bot:unlockJob(main)
        playJob(bot, main)
    end

    local sub = tonumber(mate.sjob) or 0
    if bot:getSubJob() ~= sub then
        if sub ~= 0 then
            bot:unlockJob(0) -- (job 0: the support job itself)
            bot:unlockJob(sub) -- (a job the row has no level in is level 1 on the character, as a squad mate's is)
        end

        bot:changesJob(sub)
        -- changesJob sets the support job but not its level (lua_base_entity.cpp CLuaBaseEntity::changesJob has no
        -- SetSLevel): a body came out PLD75/WAR0 without Provoke until it logged in again (charutils LoadChar sets it).
        -- changeJob of its main job sets it by the game's rule (SetSLevel: half the main level, never above the support
        -- job's own level) and builds its abilities and traits again, as bot_job_request.lua does. A level limit it had
        -- (Level Sync) is laid over again, as in putJob.
        playJob(bot, main)
    end

    return #todo > 0 or mainTodo
end

R.applyJobs = applyJobs -- (test_v2_body_subjob.lua: the build, as applyRecord does it)

-- combat and magic skills at the cap of its jobs and levels (decided: a converted mate starts capped, then skills up)
local function capSkills(bot, mate)
    local last = (type(xi.skill) == 'table' and tonumber(xi.skill.HANDBELL)) or 45
    for skill = 1, last do
        local best = 0
        for job in pairs(mate.jobs or {}) do
            local level = rowLevel(mate, job)
            local ok, cap = pcall(function()
                return bot:getMaxSkillLevel(level, job, skill)
            end)

            if ok and (tonumber(cap) or 0) > best then
                best = tonumber(cap)
            end
        end

        if best > 0 then
            pcall(function()
                bot:setSkillLevel(skill, best * 10)
            end)
        end
    end
end

-- its spells: the ones a bot of its jobs and levels knows (bots_party.lua P.learn: every one, or with "spells from
-- scrolls" on the ones under the scroll level), and the scrolls the squad has learned (squad_unlock 60000 + spell id)
local function learnSpells(bot, owner)
    pcall(function()
        local P = require('modules/custom/lua/bots_party')
        if type(P) == 'table' and type(P.learn) == 'function' then
            P.learn(bot)
        end
    end)

    pcall(function()
        -- (Squadmates V2 step 5) "Spells" off: what a bot player of its jobs and levels learns (above), not the
        -- scrolls its squad learned
        if type(GetSquadUnlocks) ~= 'function' or type(GetSpell) ~= 'function' or not perkOn(bot, 'spells') then
            return
        end

        local key = tonumber(rawget(_G, 'SQUAD_SPELL_KEY')) or 60000
        local main, mlvl, sub, slvl = bot:getMainJob(), bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl()
        for itemId in pairs(GetSquadUnlocks(owner:getID()) or {}) do
            local spellId = (tonumber(itemId) or 0) - key
            if spellId > 0 and not bot:hasSpell(spellId) then
                local sp = GetSpell(spellId)
                local a = sp and main ~= 0 and sp:getLevel(main) or 0
                local b = sp and sub ~= 0 and sp:getLevel(sub) or 0
                if (a > 0 and a < 255 and a <= mlvl) or (b > 0 and b < 255 and b <= slvl) then
                    bot:addSpell(spellId, { silentLog = true })
                end
            end
        end
    end)

    -- (2026-12-15, Discord Zerikferil: on Hardcore a mate still cast Kurayami: Ichi and Gravity it had no scroll for, while
    -- its spell list said the scroll was needed) a mate whose player learns from scrolls had been taught every spell of its
    -- level before v0.4.27 (P.learn then went by the world's switch). Once per character, what it should not know goes:
    -- a spell on a scroll, of level 18 or more for its jobs, that the squad has not learned.
    pcall(function()
        if bot:getCharVar(R.PRUNE_VAR) >= 1 then
            return
        end

        local P = require('modules/custom/lua/bots_party')
        if type(P) ~= 'table' or type(P.scrollsOn) ~= 'function' or type(GetSpell) ~= 'function' or
            type(SquadScrollSpell) ~= 'function' then
            return
        end

        if not P.scrollsOn(bot) then
            bot:setCharVar(R.PRUNE_VAR, 1) -- (its player's rule gives every spell of its level: nothing to take away)
            return
        end

        local key = tonumber(rawget(_G, 'SQUAD_SPELL_KEY')) or 60000
        local unlocks = (type(GetSquadUnlocks) == 'function' and perkOn(bot, 'spells')) and (GetSquadUnlocks(owner:getID()) or {}) or {}
        local main, mlvl, sub, slvl = bot:getMainJob(), bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl()
        local function at(sp, job)
            local l = job ~= 0 and tonumber(sp:getLevel(job)) or 0
            return (l and l > 0 and l < 255) and l or nil
        end

        local gone = 0
        for id = 1, 511 do
            if (id < 288 or id > 310) and bot:hasSpell(id) and not unlocks[key + id] then
                local sp = GetSpell(id)
                local okS, scroll = pcall(SquadScrollSpell, 4608 + id)
                if sp and okS and scroll ~= nil then
                    local a, b = at(sp, main), at(sp, sub)
                    -- (2026-12-27) a spell only an optional job casts has no scroll in this world: it stays (bots_party.lua ownSpell)
                    local own = type(P.ownSpell) == 'function' and ((a and a <= mlvl and P.ownSpell(main, id)) or (b and b <= slvl and P.ownSpell(sub, id)))
                    if not own and not ((a and a <= mlvl and a < R.SCROLL_LEVEL) or (b and b <= slvl and b < R.SCROLL_LEVEL)) then
                        bot:delSpell(id)
                        gone = gone + 1
                    end
                end
            end
        end

        bot:setCharVar(R.PRUNE_VAR, 1)
        if gone > 0 then
            print(string.format('[v2] %s: %d spell(s) it had no scroll for were taken away (Hardcore scroll rule)', bot:getName(), gone))
        end
    end)
end
R.PRUNE_VAR = '[V2]SpellPrune'
R.SCROLL_LEVEL = 18 -- (bots_party.lua SCROLL_LEVEL)

-- [bot id] = true while it is in the world (kept for the places that forget a stay: retire, the strip pass)
local seenJobs = {}
R.HOME_VAR = '[V2]Home' -- (on the character: 1 once its row is the one home of its levels, applyRecord)

-- (Squadmates V2 step 3) A fall is charged to the row, not read back from the character later (the old `record`,
-- character -> row once a minute, is gone: design 5.1, one home for each fact). The game takes its fall's exp from the
-- character (charutils DelExperiencePoints, char var expLost); the same exp is taken from the row's main job when the
-- fall is noticed (noteFall). With the "keep its level" perk (xi.v2.member, design 3.3; on for every squad mate in
-- step 3) never below the start of its level, as Classic. (2026-12-19, Discord Euthice) The character keeps its level
-- too: the game asks xi.v2.member.keepsLevel before it puts a body down a level (charutils DelExperiencePoints). It
-- used to put it down ("falls to level N", gear above it taken off) and this put it back to the row's level only once
-- it was up and out of the fight (syncRecord); that stays for a map server from before the question. A Raise gives
-- back part of it (char_entity.cpp: 50% or 90% of expLost): what came back on the character is given back to the row,
-- never more than was taken. Needs jobExp for the Raise part.
R.chargeFall = function(bot, e, r)
    local mate, read = mateRow(e.owner, e.mate, nil)
    if not read or not mate or type(SetSquadJob) ~= 'function' then
        return
    end

    local job = tonumber(mate.mjob) or 0
    local level, exp = rowLevel(mate, job)
    local lost = tonumber(bot:getCharVar('expLost')) or 0
    if level <= 0 or lost <= 0 then
        return
    end

    local charge = { job = job, level = level, rowExp = exp, bodyLevel = tonumber(bot:getJobLevel(job)) or 0,
        bodyExp = jobExp(bot, job) }
    if perkOn(bot, 'keepLevel') then
        -- "Levels when it falls" on: never below the start of its level (Classic)
        charge.taken = math.min(lost, exp)
        SetSquadJob(mate.id, job, level, exp - charge.taken)
    else
        -- off (step 5): as a player, the whole loss, down a level when its exp in this level does not cover it (the
        -- game's own rule, charutils DelExperiencePoints: never below level 1, and the exp of the level below is that
        -- level's need minus what is still owed)
        local newLevel, newExp, owed = level, exp - lost, 0
        if newExp < 0 and level > 1 then
            local okN, needed = pcall(GetSquadExpNeeded, level - 1)
            needed = okN and tonumber(needed) or 0
            newLevel, owed = level - 1, -newExp
            newExp = math.max(0, needed - owed)
        end

        newExp = math.max(0, newExp)
        charge.taken = lost
        if newLevel == level then
            charge.taken = math.min(lost, exp)
        end

        charge.toLevel, charge.toExp = newLevel, newExp
        SetSquadJob(mate.id, job, newLevel, newExp)
    end

    r.fell.charge = charge
end

-- up again where it fell: the exp the Raise gave back on the character goes back to the row too
R.returnFall = function(bot, e, charge)
    if not charge or charge.taken <= 0 or charge.bodyExp == nil or type(SetSquadJob) ~= 'function' then
        return
    end

    local nowLevel, nowExp = tonumber(bot:getJobLevel(charge.job)) or 0, jobExp(bot, charge.job)
    if nowExp == nil then
        return
    end

    local back = 0
    if nowLevel == charge.bodyLevel then
        back = nowExp - charge.bodyExp
    elseif nowLevel == charge.bodyLevel + 1 then
        local okN, needed = pcall(GetSquadExpNeeded, charge.bodyLevel)
        back = nowExp + math.max(0, (okN and tonumber(needed) or 0) - charge.bodyExp)
    end

    back = math.max(0, math.min(back, charge.taken))
    if back == 0 then
        return
    end

    local mate, read = mateRow(e.owner, e.mate, nil)
    if not read or not mate then
        return
    end

    local level, exp = rowLevel(mate, charge.job)
    if level == charge.level then
        SetSquadJob(mate.id, charge.job, level, math.min(charge.rowExp, exp + back))
    elseif charge.toLevel ~= nil and level == charge.toLevel and level == charge.level - 1 then
        -- (step 5, "Levels when it falls" off) it lost a level: what comes back may take it up again, never past where it was
        local okN, needed = pcall(GetSquadExpNeeded, level)
        needed = okN and tonumber(needed) or 0
        local total = exp + back
        if needed > 0 and total >= needed then
            SetSquadJob(mate.id, charge.job, charge.level, math.min(charge.rowExp, total - needed))
        else
            SetSquadJob(mate.id, charge.job, level, total)
        end
    end
end
-- The row and the character, brought together (at its log in, and when the row's jobs changed while it is out).
-- First time: the build, checked before `built` is set. True when the saved entry changed.
local function applyRecord(bot, owner, e, mate)
    -- (2026-12-15, Discord Mechachu: every New mate was a citizen of San d'Oria) a squad mate is of its player's nation: no
    -- squad row ever chose one, and the 0 they all carry is San d'Oria
    pcall(function()
        local nation = owner and tonumber(owner:getNation())
        if nation and tonumber(bot:getNation()) ~= nation then
            bot:setNation(nation)
        end
    end)

    if e.built ~= 1 then
        applyJobs(bot, mate, true)
        if perkOn(bot, 'maxSkills') then
            capSkills(bot, mate) -- (step 5: "Skills" off, it starts with what it has and trains them)
        end

        learnSpells(bot, owner)
        local wantLevel = math.max(1, (rowLevel(mate, mate.mjob)))
        if bot:getMainJob() == mate.mjob and bot:getMainLvl() == wantLevel then
            e.built = 1
            pcall(bot.setCharVar, bot, R.HOME_VAR, 1) -- (built from its row: the row is its one home from the start)
            remember(bot, e)
            routine(owner, string.format('%s is ready: %s%d.', e.name, jobName(mate.mjob), wantLevel))
        else
            print(string.format('[recruits] %s could not be built from squad mate %d: it is %s%d, the row says %s%d',
                tostring(e.name), mate.id, jobName(bot:getMainJob()), bot:getMainLvl(), jobName(mate.mjob), wantLevel))
            tell(owner, string.format('%s could not be made ready (the map server log says why). Its squad row is untouched.', e.name))
        end

        return true
    end

    -- (Squadmates V2 step 3) once per body, the move to one home: a character that is above its row (it earned by the
    -- game's rules on a server from before this, and the minute's record had not caught up) gives its row those levels
    -- once ([V2]Home on the character marks it done). From then on nothing is read back from the character: its exp is
    -- paid into the row (modules/custom/v2/body.lua) and a fall is charged to the row (noteFall).
    local okH, home = pcall(bot.getCharVar, bot, R.HOME_VAR)
    if okH and tonumber(home) == 0 and type(SetSquadJob) == 'function' then
        for job in pairs(mate.jobs or {}) do
            local level = rowLevel(mate, job)
            local now = tonumber(bot:getJobLevel(job)) or 0
            if level > 0 and now > level then
                local nowExp = jobExp(bot, job) or 0
                SetSquadJob(mate.id, job, now, nowExp)
                mate.jobs[job].level, mate.jobs[job].exp = now, nowExp
            end
        end

        pcall(bot.setCharVar, bot, R.HOME_VAR, 1)
    end

    local changed = applyJobs(bot, mate, false)
    if changed then
        if perkOn(bot, 'maxSkills') then
            pcall(R.maxSkills, bot) -- (the caps of its new level, laid over in memory: R.maxSkills)
        end

        -- (2026-12-15, the owner: Level Sync, player and New mates) a party synced to it follows its new level, as it follows a
        -- player who levels (party.cpp SquadMateLevelled; nothing happens when the party is synced to someone else)
        if type(SquadSyncLevelled) == 'function' then
            pcall(SquadSyncLevelled, bot, bot:getName(), tonumber(bot:getJobLevel(bot:getMainJob())) or 0)
            bot:updateHealth() -- (2026-12-23) (the sync's new level raises its level and stats, not its Max HP and Max MP)
        end
    end

    -- The party can be synced to this character. Check shared scrolls
    -- against its effective level after the sync follows the new job level.
    learnSpells(bot, owner)
    return remember(bot, e)
end

-- (2026-12-14) the squad just learned a scroll (squad.lua squadLearnScroll): the mates out as characters know it at once
R.learnScrolls = function(owner)
    for id, e in pairs(load()) do
        if type(e) == 'table' and e.owner == owner:getID() and (e.mate or 0) ~= 0 and e.built == 1 and e.out == 1 then
            local bot = GetPlayerByID(id)
            if bot then
                learnSpells(bot, owner)
            end
        end
    end
end

-- a town: a city zone (the capitals, Jeuno) or one with a Mog House menu (as bots_inventory.lua inTown)
R.inTown = function(bot)
    local okC, city = pcall(function()
        return bit.band(bot:getZone():getTypeMask(), xi.zoneType.CITY) ~= 0
    end)

    if okC and city then
        return true
    end

    local okM, moghouse = pcall(function()
        return bot:canUseMisc(xi.zoneMisc.MOGMENU)
    end)

    return okM and moghouse == true
end

-- (Squadmates V2 step 5) "Changing jobs" off: a job change made on its card while it is out waits until it is in a
-- town, as a player's (at its next log in it comes on the new jobs: it changed at home). Meanwhile the level of the job
-- it is on follows its row. -> true while the change waits, and whether its jobs or levels were changed now
local function jobsWait(bot, owner, e, mate)
    if perkOn(bot, 'jobAnywhere') or R.inTown(bot) then
        local r = run[bot:getID()]
        if r then
            r.jobTold = nil
        end

        return false, false
    end

    local moved = false
    local okD, fallen = pcall(bot.isDead, bot)
    local job = bot:getMainJob()
    local level = rowLevel(mate, job)
    -- (the job's own level: under Level Sync its played level is lower, and is not a reason to build it again)
    if not bot:isEngaged() and not (okD and fallen) and level > 0 and level ~= (tonumber(bot:getJobLevel(job)) or 0) then
        putJob(bot, job, level)
        moved = remember(bot, e)
    end

    local r = run[bot:getID()] or {}
    run[bot:getID()] = r
    if owner and not r.jobTold then
        r.jobTold = true
        tell(owner, string.format('%s changes jobs the next time it is in a town.', e.name))
    end

    return true, moved
end

local function validModel(race, face)
    race, face = tonumber(race) or 0, tonumber(face) or -1
    if race >= 1 and race <= 8 and face >= 0 and face <= 15 and race % 1 == 0 and face % 1 == 0 then
        return race * 256 + face
    end

    return nil
end

-- Follow the menu's valid Randomized roll. A missing or unusable roll can
-- still show a confirmed manual choice. Neither changes the character's stats.
local function cardModel(bot, owner, mate)
    local model
    if owner and type(xi.hardcore) == 'table' and type(xi.hardcore.randomSquadLook) == 'function' then
        local ok, fateRace, fateFace = pcall(xi.hardcore.randomSquadLook, owner, mate)
        if ok then
            model = validModel(fateRace, fateFace)
        end
    end

    if owner and not model and owner:getCharVar(string.format('SQUAD_LOOK_%d', mate.id)) == 1 then
        model = validModel(mate.race, mate.face)
    end

    bot:setLocalVar('SQUAD_CARD_MODEL', model or 0)
end

-- the record of an enlisted recruit that is online: nil when it is not one, else true when the saved entry changed
local function syncRecord(bot, owner, e, cache, why)
    if (e.mate or 0) == 0 or e.off == 1 then
        return nil
    end

    local mate, read = mateRow(e.owner, e.mate, cache)
    if not read then
        return false -- (the squad could not be read now: nothing is concluded)
    end

    if not mate then
        -- (2026-12-24, Discord Hasuko) its card is gone, but its owner's squad has a card of its mate's name and look
        -- that no character serves: not deleted, the squad was put back from a backup, which gave the mate a new
        -- number. It serves that card from now on, and that row goes onto it now (its jobs and levels, its outfit), as
        -- at a log in.
        local again = cardAgain(e, cache)
        if again then
            print(string.format('[recruits] %s serves squad mate %d now: its own card %d is gone and the squad has a card of its name again (a restored backup)',
                tostring(e.name), again.id, e.mate))
            e.mate, e.snap, e.lk, noted = again.id, snapshot(again), lookOf(again), true
            mate = again
            if why == 'sync' then
                why = 'apply'
            end
        end
    end

    if not mate then
        if (e.rec or 0) == 1 then
            -- a recruited bot player whose card was deleted: freed at the next pass (step)
            e.mate, e.snap = 0, ''
            return true
        end

        -- (2026-12-21, Discord redhairss "Squadmates deleted in the launcher come back in game"; Hurami: fix it) its squad
        -- mate was deleted (the launcher's Delete, !squad delete): the character is set aside as !recruit release does,
        -- never called again and given no new card. Before, it stayed a recruit and the next pass gave it a card again,
        -- so the deleted mate came back. e.mate stays: R.leftOver sees the missing row and frees the name (#185).
        e.off, e.out = 1, 0
        if bot and why ~= 'leave' then
            pcall(unborrow, bot, e)
            local okL, leader = pcall(function() return bot:getPartyLeader() end)
            local okE, engaged = pcall(function() return bot:isEngaged() end)
            if okL and leader ~= nil and not (okE and engaged) and type(BotLeaveParty) == 'function' then
                run[bot:getID()] = { leftAt = os.time() }
                pcall(BotLeaveParty, bot:getID())
            end
        end

        if bot and R.kit and R.kit.leave then
            pcall(R.kit.leave, bot:getID(), bot, nil, e) -- (issued gear and supplies back; no owner: there is no card for its settings)
        end

        if owner then
            tell(owner, string.format('%s\'s card was deleted, so it has left your squad for good.', e.name))
        end

        return true
    end

    if not sameMate(e, mate) then
        unlink(bot:getID(), e)
        if owner then
            tell(owner, string.format('%s was made from another squad mate than the one in that place now: it is set aside.', e.name))
        end

        return true
    end

    if why == 'leave' then
        -- The host body does not travel. On dismissal return only a visitor's unused, marked
        -- juice and medicine to the matched card's counters while its owner is still online.
        if owner and owner:getID() == e.owner and owner:getCharVar('COOP_GUEST') == 1 and
            R.kit and R.kit.supplyMoveBack and not R.kit.levelThree()
        then
            R.kit.supplyMoveBack(bot, owner, mate.id)
        end

        return false
    end

    cardModel(bot, owner, mate)

    -- at its log in (the build, the first time); later when the row's main or support job was changed, or a job's level
    -- on the character is not the row's (a payment, a venture, the launcher, a fall). A build that failed is tried again
    -- at the next log in, not every minute. Never while it lies fallen: a Raise gives back part of what it lost first.
    local changed = false
    local mainLevel = rowLevel(mate, mate.mjob)
    local newJobs = bot:getMainJob() ~= mate.mjob or bot:getSubJob() ~= (tonumber(mate.sjob) or 0)
    if why ~= 'apply' and e.built == 1 and newJobs then
        local waits, moved = jobsWait(bot, owner, e, mate)
        if waits then
            changed = moved
            newJobs, mainLevel = false, 0
        end
    end

    if why == 'apply' or (e.built == 1 and (newJobs or
        (mainLevel > 0 and (tonumber(bot:getJobLevel(mate.mjob)) or 0) ~= mainLevel)))
    then
        local okD, fallen = pcall(bot.isDead, bot)
        if bot:isEngaged() or (okD and fallen) then
            -- (2026-12-18, Discord tealeah) a job change waits for the end of the fight: looked at again in a few seconds
            local r = run[bot:getID()]
            if newJobs and not (okD and fallen) and r ~= nil then
                r.syncAt = math.min(r.syncAt or 0, os.time() + R.JOB_AFTER_FIGHT)
            end

            return false
        end

        changed = applyRecord(bot, owner, e, mate)
        why = 'apply'
    end

    -- a venture began while it is out: it heads off, as a squad mate does (squad_ventures.lua V.look)
    if owner and e.out == 1 and onVenture(owner, mate) then
        tell(owner, string.format('%s heads off on a venture.', e.name))
        R.dismiss(owner, tostring(bot:getID()), nil, 'venture')
        return true
    end

    -- what an enlisted mate brings to its character: its settings, its outfit, its ammunition (squad_recruit_kit.lua)
    if owner and e.built == 1 and R.kit and R.kit.pass then
        local okK, whyK = pcall(R.kit.pass, bot, owner, e, mate, why)
        if not okK then
            print('[recruits] kit: ' .. tostring(whyK))
        end
    end

    return changed
end

-- (Squadmates V2 step 3) its exp was just paid into its row (modules/custom/v2/body.lua): when its main job's level in
-- the row is no longer the character's, the character is built from the row now. Not while it fights or lies fallen
-- (as a Classic mate that levelled comes back at its new level once the fight is over): then at its next pass.
-- -> true when it was built
-- (2026-12-18, Discord Tetsu: level-up HP/MP) "X reaches level N!" was said at once, but a body that levelled in a
-- fight (nearly always: the exp comes at the kill) got its level and refill up to a minute later (R.SYNC_EVERY). While it
-- fights, a level that only its MAIN job gained (nothing else to change) is put on now, as the game levels a player
-- mid-fight (setLevel: no job change, no gear taken off); anything more (another job's level, new jobs) still waits for
-- the end of the fight, as before, so no job is switched under it mid-fight. A level up fills its HP and MP.
R.rebuild = function(bot)
    local id = bot:getID()
    local e = load()[id]
    if not e or (e.mate or 0) == 0 or e.off == 1 or e.built ~= 1 or bot:isDead() then
        return false
    end

    local owner = GetPlayerByID(e.owner)
    local mate, read = mateRow(e.owner, e.mate, nil)
    if not owner or not read or not mate then
        return false
    end

    cardModel(bot, owner, mate)

    -- (step 5) a job change that waits for a town: only the level of the job it is on
    local newJobs = bot:getMainJob() ~= mate.mjob or bot:getSubJob() ~= (tonumber(mate.sjob) or 0)
    local engaged = bot:isEngaged()
    if newJobs and engaged then
        return false
    end

    if newJobs then
        local waits, moved = jobsWait(bot, owner, e, mate)
        if waits then
            return moved
        end
    end

    local before = tonumber(bot:getJobLevel(mate.mjob)) or 0
    if not newJobs and rowLevel(mate, mate.mjob) == before then
        return false
    end

    -- (review) not mid-fight after a Raise (Weakness): a level the fall took back ("keep its level") is put back after the
    -- fight, as before, so a Raise is not turned into full HP and MP in the middle of the fight
    if engaged and (not R.onlyMainLevel(bot, mate) or R.weak(bot)) then
        return false
    end

    applyRecord(bot, owner, e, mate)
    if not newJobs and (tonumber(bot:getJobLevel(mate.mjob)) or 0) > before then
        R.refill(bot)
    end

    return true
end

-- (2026-12-18) true when the row and the character differ only in the main job's level (what an exp payment changes)
R.onlyMainLevel = function(bot, mate)
    local main = tonumber(mate.mjob) or 0
    for job in pairs(mate.jobs or {}) do
        local level = rowLevel(mate, job)
        if job ~= main and level > 0 and level ~= (tonumber(bot:getJobLevel(job)) or 0) then
            return false
        end
    end

    return main ~= 0
end

-- true while it has Weakness (raised a short while ago)
R.weak = function(bot)
    local ok, weak = pcall(function()
        return xi.effect ~= nil and xi.effect.WEAKNESS ~= nil and bot:hasStatusEffect(xi.effect.WEAKNESS)
    end)
    return ok and weak == true
end

-- (2026-12-18, Discord Tetsu) a level up fills HP and MP, as a player's: after the build (its gear, skills and any
-- Level Sync limit laid over again), so the new maximum is what it is filled to
R.refill = function(bot)
    pcall(function()
        bot:setHP(bot:getMaxHP())
        bot:setMP(bot:getMaxMP())
    end)
end

-- before any log out (the row is the home of what it gained: nothing is written back)
local function retire(id, e, bot, cache)
    if bot and (e.mate or 0) ~= 0 then
        pcall(syncRecord, bot, nil, e, cache, 'leave')
    end

    seenJobs[id] = nil -- (its next stay starts from its log in: record)
    logout(id)
end

-----------------------------------
-- (2026-12-11, Squadmates V2 piece 2) a squad row for every recruited bot player. A bot player you recruit gets a card in
-- your Squads menu like any squad mate: a squad_mate row in a free slot, made FROM the character (its name, race, face,
-- nation, jobs and levels), and its settings move from its character id to the row's id. From then on it is a recruit
-- with a row, as an enlisted mate is (the row is the record: what it gains is written there), except that the row was
-- made from it (rec = 1, nothing to build) and a Release frees it and removes the row (the owner, 2026-12-11: Release as
-- today in step 1). A recruit from before this gets its row at the first pass while its owner is in the world.
-- Deleting the row (!squad delete) is a release.
-----------------------------------
local function maxSlots()
    return tonumber(xi.squad and xi.squad.MAX_SLOTS) or 18
end

-- the first free slot of an owner's squad: slot | nil, true (full) | nil, false (the squad could not be read)
local function freeSlot(ownerId, cache)
    local squad = squadOf(ownerId, cache)
    if not squad then
        return nil, false
    end

    local taken = {}
    for _, mate in pairs(squad) do
        if type(mate) == 'table' and mate.slot then
            taken[tonumber(mate.slot)] = true
        end
    end

    for s = 1, maxSlots() do
        if not taken[s] then
            return s, true
        end
    end

    return nil, true
end

-- the character as a squad row takes it: { race, face, nation, mjob, sjob, jobs = { [job] = { level, exp } } } | nil
local function characterOf(id, bot)
    if type(SquadBodyCharacter) ~= 'function' then
        return nil
    end

    local ok, c = pcall(SquadBodyCharacter, id)
    if not ok or type(c) ~= 'table' or type(c.jobs) ~= 'table' then
        return nil
    end

    -- online: what the character has now (the database may be a little behind)
    if bot then
        pcall(function()
            c.race, c.face, c.nation = bot:getRace(), bot:getFace(), bot:getNation()
            c.mjob, c.sjob = bot:getMainJob(), bot:getSubJob()
            for job = 1, 22 do
                local level = tonumber(bot:getJobLevel(job)) or 0
                if c.jobs[job] ~= nil and level > 0 then
                    c.jobs[job].level = level
                    c.jobs[job].exp = jobExp(bot, job) or c.jobs[job].exp or 0
                end
            end

            if c.jobs[c.mjob] == nil then
                c.jobs[c.mjob] = { level = bot:getMainLvl(), exp = jobExp(bot, c.mjob) or 0 }
            end
        end)
    end

    local race = tonumber(c.race) or 0
    c.race = (race >= 1 and race <= 8) and race or 1
    c.face = math.max(0, math.min(15, tonumber(c.face) or 0))
    return c
end

-- the owner's variables named for one id (SQUAD_<LETTERS>_<id>[_<n>], squad_recruit_kit.lua K.mateVar): { name = value }
local function varsOf(owner, id)
    local out = {}
    if not (R.kit and R.kit.mateVar) then
        return out
    end

    local okV, vars = pcall(owner.getCharVarsWithPrefix, owner, 'SQUAD_')
    for name in pairs((okV and type(vars) == 'table') and vars or {}) do
        local prefix, of, tail = R.kit.mateVar(name)
        if prefix and of == id then
            local value = owner:getCharVar(name)
            if value ~= 0 then
                out[name] = { prefix = prefix, tail = tail, value = value }
            end
        end
    end

    return out
end

-- every variable named for `from` is written under `to` too (its own stay as they are)
local function copyVars(owner, from, to)
    local n = 0
    for _, v in pairs(varsOf(owner, from)) do
        owner:setCharVar(v.prefix .. to .. v.tail, v.value)
        n = n + 1
    end

    return n
end

-- (2026-12-17) may this owner have a card of this name (squad.lua xi.squad.nameFree)? -> true | false, the name on the other card
local function cardNameFree(ownerId, name, cache)
    if type(xi.squad) ~= 'table' or type(xi.squad.nameFree) ~= 'function' then
        return true
    end

    return xi.squad.nameFree(squadOf(ownerId, cache), name, nil)
end

-- The row for a recruited bot player. owner: the owner (in the world). -> the row's id | nil, why ('full', 'name': a squad
-- mate has that name already)
local function giveRow(owner, id, e, bot, cache)
    if type(SaveSquadMate) ~= 'function' or type(SetSquadJob) ~= 'function' then
        return nil, 'this server cannot make squad rows'
    end

    local slot, read = freeSlot(owner:getID(), cache)
    if not slot then
        return nil, read and 'full' or 'the squad could not be read'
    end

    local c = characterOf(id, bot)
    if not c then
        return nil, 'its character could not be read'
    end

    local name = plainName(e.name)
    if not cardNameFree(owner:getID(), name, cache) then
        return nil, 'name'
    end

    local okS, mateId = pcall(SaveSquadMate, owner:getID(), slot, { name = name, race = c.race, face = c.face,
        nation = tonumber(c.nation) or 0, mjob = tonumber(c.mjob) or 1, sjob = tonumber(c.sjob) or 0, template = 0 })
    mateId = okS and tonumber(mateId) or 0
    if mateId == 0 then
        return nil, 'the squad row could not be written'
    end

    if type(SquadMateUid) == 'function' then
        pcall(SquadMateUid, mateId) -- (piece 4: its permanent id, now)
    end

    local mate = { id = mateId, slot = slot, name = name, race = c.race, face = c.face, mjob = c.mjob, sjob = c.sjob, jobs = {} }
    for job, info in pairs(c.jobs) do
        local level, exp = tonumber(info.level) or 0, tonumber(info.exp) or 0
        if level > 0 then
            SetSquadJob(mateId, tonumber(job), level, exp)
            mate.jobs[tonumber(job)] = { level = level, exp = exp }
        end
    end

    -- its settings: what its owner set for it as a bot player (Rule Sets, range, position ...) is the row's now; the kit
    -- keeps the two the same from here on (squad_recruit_kit.lua K.syncVars: the row's side is the record)
    copyVars(owner, id, mateId)

    e.mate, e.rec, e.built, e.off = mateId, 1, 1, 0
    e.snap, e.mn, e.lk = snapshot(mate), name, lookOf(mate)
    e.on = plainName(owner:getName())
    if cache then
        cache[owner:getID()] = nil -- (the squad changed)
    end

    noted = true
    return mateId, slot
end

-- A recruited bot player is free again (a release, or its row was deleted): as a release of one did before rows.
-- (2026-12-15, code review of r175) a recruit that is forgotten here (its run entry gone) has no next step to clear its
-- "Gil and drops" switch in the map server (V2BodyNoShare): cleared here, or a free bot player would never get a drop again
-- until the map server restarts
local function noShareOff(id)
    if type(V2BodyNoShare) == 'function' then
        pcall(V2BodyNoShare, id, false)
    end

    -- The aggro exemption is also keyed by character id. A released bot
    -- need not be online and may never have another recruit tick.
    if type(V2BodyUnseen) == 'function' then
        pcall(V2BodyUnseen, id, false)
    end
end

local function freeBot(id, e, bot)
    if bot then
        unborrow(bot, e)
        -- (2026-12-15) what it put in its Mog Case for its owner goes to the owner (squad_recruit_kit.lua K.bagOut)
        if R.kit and R.kit.bagOut then
            pcall(R.kit.bagOut, bot, (e.owner or 0) ~= 0 and GetPlayerByID(e.owner) or nil, true) -- (true: a release)
        end

        load()[id] = nil
    elseif BotList()[id] and #(e.ws or {}) > 0 then
        e.owner, e.out, e.mate = 0, 0, 0 -- (what it borrowed goes back the next time it is on: step)
    else
        load()[id] = nil
    end

    noShareOff(id)
    run[id] = nil
    noted = true
    if R.merits and R.merits.forget then
        pcall(R.merits.forget, id)
    end

    -- (2026-12-27) free again while on an optional job whose switch is off: onto its best job of the era (bots_jobs.lua;
    -- one that is offline gets the same at its next log in, bots.lua)
    if bot then
        local okJ, botJobs = pcall(require, 'modules/custom/lua/bots_jobs')
        if okJ and type(botJobs) == 'table' and type(botJobs.leaveClosedJob) == 'function' then
            pcall(botJobs.leaveClosedJob, bot)
        end
    end
end

-- Release of a recruited bot player with a row: its settings stay with its character (copied back), the row and every
-- variable named for it go. -> true | nil, why (the row is kept then)
local function dropRow(owner, id, e)
    local mate, read = mateRow(owner:getID(), e.mate)
    if not read then
        return nil, 'Your squad could not be read just now. Try again.'
    end

    if mate then
        -- (squad bags: a row with anything in its bag is not removed; the items would have no owner)
        local block = xi.squad and xi.squad.bags and type(xi.squad.bags.deleteBlock) == 'function' and xi.squad.bags.deleteBlock(owner, mate)
        if block then
            return nil, tostring(block)
        end

        if R.kit and R.kit.settle then
            pcall(R.kit.settle, id, owner, mate.id) -- (a change made for it in its last minute)
        end

        copyVars(owner, mate.id, id)
        for name in pairs(varsOf(owner, mate.id)) do
            owner:setCharVar(name, 0)
        end

        if R.kit and R.kit.forget then
            pcall(R.kit.forget, id)
        end

        if type(xi.squad) == 'table' and type(xi.squad.forgetOrder) == 'function' then
            pcall(xi.squad.forgetOrder, owner)
        end

        if type(DeleteSquadMate) == 'function' then
            DeleteSquadMate(owner:getID(), mate.slot)
        end
    end

    return true
end

R.giveRow, R.freeSlot, R.dropRow = giveRow, freeSlot, dropRow -- (tests)

-----------------------------------
-- player rules (stage 3)
-----------------------------------
-- A recruit takes no loot (decided: it goes to the player): it passes on everything in its pool, whatever the bots'
-- own loot rules say. An item it has passed already costs nothing to ask again (bots.cpp BotPass).
-- (2026-12-11, Discord bug report) A party pool waits for every member, so a drop sat there until its timer, where a
-- Classic mate (a Trust, not a pool member) left it to the player at once. Once everyone else in the pool has passed,
-- the owner lots on it (bots.cpp BotOwnerTakes; never over its own choice, a full bag or a Rare it holds) and wins it
-- now. A bot of the party that lotted keeps its fair roll. Asked again at each pass, so a bot that passes later counts.
-- (2026-12-18, Discord Jaymz) is itemId a Rare item the owner already holds (the pool never gives it to the owner then)?
R.ownerHoldsRare = function(owner, itemId)
    local ok, yes = pcall(function()
        local flags = tonumber(GetReadOnlyItem(itemId):getFlag()) or 0
        return bit.band(flags, xi.itemFlag.RARE) ~= 0 and owner:hasItem(itemId) == true
    end)

    return ok and yes == true
end

local function passLoot(id, bot, owner)
    if type(BotPass) ~= 'function' then
        return
    end

    local okP, pool = pcall(bot.getTreasurePool, bot)
    if not okP or not pool then
        return
    end

    local okI, items = pcall(pool.getItems, pool)
    for _, it in ipairs((okI and type(items) == 'table') and items or {}) do
        if it.id and it.id ~= 0 and it.slotId ~= nil then
            -- (2026-12-18, Discord Jaymz "auto loot passes rares you have") a Rare its owner already holds can never go to
            -- the owner (BotOwnerTakes and the pool refuse it), so it was lost: the body lots on it itself (bots.cpp BotLot:
            -- never with a full bag or a Rare it holds; then it passes as before). NOTE: needs treasure_pool.cpp to let a
            -- "Gil and drops" (noshare) body lot and win in this case; without that its lot counts as a pass, as before.
            local lotted = false
            if owner ~= nil and type(BotLot) == 'function' and R.ownerHoldsRare(owner, it.id) then
                -- ("already acted": its lot, or its pass, from an earlier look stands; a pass now would take a lot back)
                local okL, done, why = pcall(BotLot, id, it.slotId)
                lotted = okL and (done == true or why == 'already acted')
            end

            if not lotted then
                pcall(BotPass, id, it.slotId)
            end
            if owner ~= nil and type(BotOwnerTakes) == 'function' then
                pcall(BotOwnerTakes, owner:getID(), it.slotId)
            end
        end
    end
end

-- Mob gil (2026-12-10, Hurami: a recruit hands its share to its owner). The game splits mob gil with a recruit as with
-- any party member (charutils::DistributeGil), where a Trust mate got none. Whatever a recruit has more than at the
-- last look, while it is in its owner's party, goes to the owner; what it had before it joined stays its own.
-- r.gil = what it had at the last look (nil = not in the party at the last look).
local function handGil(bot, owner, r)
    local have = tonumber(bot:getGil()) or 0
    if r.gil == nil or have <= r.gil then
        r.gil = have -- (the first look in this party, or it spent some)
        return 0
    end

    local gained = have - r.gil
    if (tonumber(owner:getGil()) or 0) + gained > R.GIL_MAX then
        return 0 -- (the owner's purse is full: it waits on the recruit)
    end

    if bot:delGil(gained) ~= true then
        return 0
    end

    owner:addGil(gained)
    return gained
end

-- (2026-12-15, Discord Syfin: "my inventory filled up while exping and items started going to squadmates") a drop a mate won
-- while the owner's bag was full (it had not passed yet: between areas, before its first look) is handed over by the kit's
-- bag keeping (squad_recruit_kit.lua K.bagKeep, step below), with everything else in its bag that is not the kit's.
-- in its owner's party, at each pass: what it found and gained goes to its owner. (Squadmates V2 step 5) "Gil and
-- drops" off: it keeps its share and takes part in the loot as any bot player (the world's loot option,
-- bots_live_loot.lua). -> true when something was handed over
-- (2026-12-24, Discord Shadow73: "Squads body size always at small") the body size picked for a squad mate in the squad
-- menu (!squad size: its player's SQUAD_SIZE_<mate id>, 1-3 = small / medium / large, 0 = not picked) goes onto its
-- character just before it logs in (bots.cpp BotSetSize: char_look.size 0-2), where the game reads it. Until now only a
-- Classic mate (a Trust) was given it, so a New squadmate stayed small, as every bot character is made. Not picked: its
-- character keeps the size it has. An older map server has no BotSetSize: nothing happens. -> true when it was set
R.bodySize = function(id, e, owner)
    if type(BotSetSize) ~= 'function' or owner == nil or type(e) ~= 'table' or (tonumber(e.mate) or 0) == 0 then
        return false
    end

    local picked = tonumber(owner:getCharVar('SQUAD_SIZE_' .. e.mate)) or 0
    if picked < 1 or picked > 3 then
        return false
    end

    local ok, done = pcall(BotSetSize, id, picked - 1)
    if not ok then
        print(string.format('[recruits] %s: its body size could not be set: %s', tostring(e.name), tostring(done)))
    end

    return ok and done == true
end

R.handOver = function(id, bot, owner, r, gilSeen)
    if not perkOn(bot, 'noShare') then
        return false
    end

    -- (2026-12-14, Era mode step P1) bot players hand an Era character nothing: its squad mate keeps its share of the
    -- gil and takes part in the loot as any bot player, as with "Gil and drops" off. Not tested in the game.
    if xi.hardcore and xi.hardcore.mode and xi.hardcore.mode(owner) == xi.hardcore.ERA then
        return false
    end

    pcall(passLoot, id, bot, owner)
    r.gil = gilSeen
    local ok, gave = pcall(handGil, bot, owner, r)
    return ok and (tonumber(gave) or 0) > 0
end

-- (2026-12-15, Discord Syfin / the owner: mate inventory) at levels 1 and 2 its bag is kept by the kit (squad_recruit_kit.lua
-- K.bagKeep: what is not the kit's to its owner, else sold or put in its Mog Case). A recruited bot player's old bag is
-- cleaned out once, at its first pass as a mate (K.cleanOut). -> what was done, or nil
R.bagKeep = function(bot, owner, e, r)
    local K = R.kit
    if type(K) ~= 'table' or type(K.bagKeep) ~= 'function' or (e.mate or 0) == 0 or not r.applied then
        return nil
    end

    if (e.rec or 0) == 1 and type(K.cleanOut) == 'function' then
        local okC, whyC = pcall(K.cleanOut, bot, owner)
        if not okC then
            print('[recruits] clean-out: ' .. tostring(whyC))
        elseif whyC then
            return nil
        end
    end

    local ok, done = pcall(K.bagKeep, bot, owner)
    if not ok then
        print('[recruits] bag: ' .. tostring(done))
        return nil
    end

    return done
end

-- (2026-12-13, Discord Altair: a Quadav Stew stolen by a New mate stayed in its own bag) who gets what this character steals or
-- despoils (scripts/globals/job_utils/thief.lua): its owner, with "Gil and drops" on and the two in one party and area, as a
-- Classic mate's. -> the owner, or nil: it keeps it.
R.lootOwner = function(bot)
    local ownerId = R.ownerOf(bot:getID())
    if ownerId == nil or not perkOn(bot, 'noShare') then
        return nil
    end

    local owner = GetPlayerByID(ownerId)
    if owner == nil or owner:getZoneID() ~= bot:getZoneID() or not inParty(bot, owner) then
        return nil
    end

    -- (2026-12-14, Era mode step P1) what it steals is its own when its owner is an Era character
    if xi.hardcore and xi.hardcore.mode and xi.hardcore.mode(owner) == xi.hardcore.ERA then
        return nil
    end

    return owner
end

R.allowanceOn = function()
    return type(GetServerVariable) == 'function' and GetServerVariable(R.ALLOW_VAR) == 1
end

-- (Squadmates V2 step 5) the "Skills" perk of this world (design 3.3; !recruit perk maxSkills, or the old
-- !recruit maxskills on | off, sets it apart from the preset). R.SKILLS_VAR is no longer read.
R.maxSkillsOn = function()
    return perkWorld('maxSkills')
end

-- (Squadmates V2 step 3, design 3.3: "nothing a perk gives is written to the character") a map server with
-- v2_body.cpp lays the perks over in memory; an older one writes them, as before
local function inMemory()
    return type(V2BodyEngine) == 'function'
end

-- the world's "max skills" setting: its combat and magic skills up to the cap of its main and support job, never down.
-- Laid over in memory (V2BodySkill): its own trained skills stay in the database and are its own again at its next log
-- in, and after its release.
local function maxSkills(bot)
    local main, mlvl, sub, slvl = bot:getMainJob(), bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl()
    local last = (type(xi.skill) == 'table' and tonumber(xi.skill.HANDBELL)) or 45
    local memory, id = inMemory(), bot:getID()
    local raised = false
    for skill = 1, last do
        pcall(function()
            local want = tonumber(bot:getMaxSkillLevel(mlvl, main, skill)) or 0
            if sub ~= 0 then
                want = math.max(want, tonumber(bot:getMaxSkillLevel(slvl, sub, skill)) or 0)
            end

            if want > 0 and (tonumber(bot:getCharSkillLevel(skill)) or 0) < want * 10 then
                if memory then
                    V2BodySkill(id, skill, want * 10)
                else
                    bot:setSkillLevel(skill, want * 10)
                end

                raised = true
            end
        end)
    end

    -- (2026-12-13, Discord blitz: Penta Thrust "cannot use it now" with a polearm on) a raise teaches only a weapon skill whose
    -- level it lands on exactly (charutils CheckWeaponSkill): a Warrior's polearm goes from 147 to 151 at level 51, past Penta
    -- Thrust's 150. The whole list is built again, as a change of weapon does. SQUAD_WSP_REV: its Gambits read the list now,
    -- not up to 30 s later (gambit_char_controller.cpp RefreshEvery).
    if raised then
        pcall(function()
            bot:recalculateSkillsTable()
            bot:setLocalVar('SQUAD_WSP_REV', bot:getLocalVar('SQUAD_WSP_REV') + 1)
        end)
    end
end

R.maxSkills = maxSkills

-----------------------------------
-- borrowed from the owner: level cap and quested weapon skills. True when the saved entry changed.
-----------------------------------
R.sync = function(bot, owner, e)
    -- (Squadmates V2 step 5) "Limit breaks, quested weapon skills" off: nothing borrowed. What it borrowed goes back
    -- (its level cap laid over in memory is its own again at its next log in: the database never had the owner's).
    if not perkOn(bot, 'ownerProgress') then
        local had = #(e.ws or {}) > 0
        if had then
            unborrow(bot, e)
        end

        local okSeen, seen = pcall(remember, bot, e)
        return had or (okSeen and seen) or false
    end

    pcall(function()
        local ownerCap, botCap = tonumber(owner:getLevelCap()) or 0, tonumber(bot:getLevelCap()) or 0
        if ownerCap > 0 then
            -- its owner's limit breaks, but never under the ones a character of its own level has done: a level 62 recruit
            -- of an owner still capped at 50 keeps 65 (it cannot be put back to 50)
            local own = math.ceil(bot:getMainLvl() / 5) * 5
            local want = math.max(ownerCap, own)
            if want ~= botCap then
                -- (Squadmates V2 step 3) in memory only (V2BodyLevelCap): the character's own limit stays in the
                -- database, so a released bot no longer keeps its owner's limit breaks
                if inMemory() then
                    V2BodyLevelCap(bot:getID(), want)
                else
                    bot:setLevelCap(want)
                end
            end
        end
    end)

    local changed = false
    pcall(function()
        local listed = {}
        for _, w in ipairs(e.ws) do
            listed[w] = true
        end

        for w = 1, wsMax() do
            if owner:hasLearnedWeaponskill(w) and not bot:hasLearnedWeaponskill(w) then
                bot:addLearnedWeaponskill(w)
                if not listed[w] then
                    e.ws[#e.ws + 1] = w
                    changed = true
                end
            end
        end
    end)

    local okSeen, seen = pcall(remember, bot, e)
    return changed or (okSeen and seen) or false
end

-----------------------------------
-- one recruit, one pass. True when the saved state changed.
-----------------------------------
-----------------------------------
-- (Squadmates V2 step 5b) how long things take: a call (always, one log line), and the pass (!recruit perf, a GM)
-----------------------------------
-- A call: "[recruits] Aldric called: logged in after 0 s, built after 2 s, in your party after 2 s" (design 9.1:
-- Classic is at once, the aim for New is under 3 seconds). Whole seconds: os.time.
R.calls = R.calls or {} -- the last calls, newest last: { name, login, built, joined } (seconds after the call)
R.callDone = function(name, r, t)
    if not r.calledAt then
        return
    end

    local function after(at)
        return at and string.format('%d s', at - r.calledAt) or '-'
    end

    print(string.format('[recruits] %s called: logged in after %s, built after %s, in your party after %d s',
        tostring(name), after(r.loginT), after(r.builtT), t - r.calledAt))
    table.insert(R.calls, { name = name, login = r.loginT and r.loginT - r.calledAt, built = r.builtT and r.builtT - r.calledAt,
        joined = t - r.calledAt })
    while #R.calls > 10 do
        table.remove(R.calls, 1)
    end

    r.calledAt, r.loginT, r.builtT = nil, nil, nil
end

-- The pass (!recruit perf on | off): CPU time of R.tick's work (os.clock), the bot list it reads, how many bodies,
-- and the perks' reads from the database, summed for a minute and written to the log once a minute.
R.PERF_EVERY = 60
R.perf = R.perf or { on = false }
R.perfStart = function(on)
    local M = member()
    R.perf = { on = on and true or false, since = os.time(), passes = 0, cpu = 0, worst = 0, list = 0, bodies = 0,
        reads0 = (M and M.reads) or 0 }
end

R.perfLine = function()
    local p, M = R.perf, member()
    local passes = math.max(1, p.passes or 0)
    local secs = math.max(1, os.time() - (p.since or os.time()))
    return string.format('%d passes in %d s: %.2f ms each on average (the bot list %.2f ms of it), the slowest %.2f ms; '
        .. '%.1f bodies a pass; %d reads of a GM\'s perk settings from the database (%.1f a minute)',
        p.passes or 0, secs, (p.cpu or 0) * 1000 / passes, (p.list or 0) * 1000 / passes, (p.worst or 0) * 1000,
        (p.bodies or 0) / passes, ((M and M.reads) or 0) - (p.reads0 or 0), (((M and M.reads) or 0) - (p.reads0 or 0)) * 60 / secs)
end

-----------------------------------
-- (Squadmates V2 step 5b, design 3.3 and 3.4) two perks laid over in the map server's memory, never written
-----------------------------------
-- "Level: never above yours". With the perk on, a body whose own level is above its owner's plays at its owner's level,
-- as Level Sync does (player:levelRestriction: memory only; a change of area or a log in builds it at its own level
-- again, and the next pass lays the limit over again). A level the game restricts itself (a battlefield's cap, Level
-- Sync: the effects LEVEL_RESTRICTION and LEVEL_SYNC) is the game's: never touched.
-- -> true when its level was changed
R.levelLimit = function(bot, owner, r, entry, cache)
    if type(bot.levelRestriction) ~= 'function' or type(bot.getJobLevel) ~= 'function' then
        return false
    end

    local effect = rawget(xi, 'effect')
    if type(effect) == 'table' and (bot:hasStatusEffect(effect.LEVEL_RESTRICTION) or bot:hasStatusEffect(effect.LEVEL_SYNC)) then
        r.lvlCap = nil -- (the game's limit: ours is gone with it, and is laid again once the game's is over)
        return false
    end

    local want = 0
    if perkOn(bot, 'levelLimit') then
        local own = tonumber(bot:getJobLevel(bot:getMainJob())) or 0
        local ownerLevel = tonumber(owner:getMainLvl()) or 0
        if ownerLevel > 0 and own > ownerLevel then
            want = ownerLevel
        end
    end

    local now = tonumber(bot:getMainLvl()) or 0
    if want > 0 and now == want and r.lvlCap == want then
        return false -- (laid already)
    end

    if want == 0 and r.lvlCap == nil then
        return false -- (nothing of ours to take off)
    end

    limitLevel(bot, want)
    -- The owner can level up while the recruit's own job stays unchanged.
    -- A raised or removed cap then unlocks spells without a record rebuild.
    if entry and (entry.mate or 0) ~= 0 and entry.built == 1 and bot:getMainLvl() > now then
        learnSpells(bot, owner)
    end

    -- A returning body can still have its old job level before syncRecord
    -- applies the card. Enforce the cap immediately, but only announce a
    -- reduction that is true for this recruit's own job and actual level.
    local announce = want > 0 and r.lvlCap == nil and bot:getMainLvl() == want
    if announce and entry and (entry.mate or 0) ~= 0 then
        local card = mateRow(entry.owner, entry.mate, cache)
        local job = card and card.mjob == bot:getMainJob() and card.jobs and card.jobs[card.mjob]
        announce = job and (tonumber(job.level) or 0) > want
    end

    if announce then
        -- (alliances, fix 5) many capped at one moment (a battlefield with a level cap) are said in one line, a second
        -- later (alliance.lua A.notice); one alone reads as before
        local alliance = rawget(xi, 'alliance')
        if
            type(alliance) == 'table' and
            type(alliance.notice) == 'function'
        then
            alliance.notice(owner, string.format('lvlcap:%d', want), string.format('[Recruit] %%s plays at your level (%d) while it is with you.', want), bot:getName(),
                { many = string.format('[Recruit] %%s play at your level (%d) while they are with you.', want) })
        else
            tell(owner, string.format('%s plays at your level (%d) while it is with you.', bot:getName(), want))
        end
    end

    r.lvlCap = (want > 0) and want or nil
    return true
end

-- "Merits: yours replace its own" (3.4). With the perk on, the merits that count for the body are its owner's, read
-- from the owner while both are in one area (V2BodyMerits, v2_body.cpp; merit.cpp asks for them). Its own merits are
-- never changed: !recruit merit, the launcher's wishes and the record (squad_recruit_merits.lua) see and spend its own
-- as before. Off, dismissed, released or offline: its own again.
-- -> true when the merits that count for it changed
R.ownerMerits = function(id, bot, owner, r)
    if type(V2BodyMerits) ~= 'function' then
        return false
    end

    local want = (bot and owner and perkOn(bot, 'ownerMerits')) and owner:getID() or 0
    if want == 0 and r.meritsOf == nil then
        return false
    end

    local ok, changed = pcall(V2BodyMerits, id, want)
    r.meritsOf = (want ~= 0) and want or nil
    return ok and changed == true
end

local function bodyFlags(id, e, r, bot, online)
    -- (2026-12-11, Discord: players want squad mates that monsters ignore, as trusts were) "Monsters don't notice it":
    -- while it is called and online, the map server's aggro check passes it over (V2BodyUnseen, v2_body.cpp: kept by
    -- id, so a change of area keeps it); dismissed, released, offline or the perk off: noticed again
    -- BotList includes zoning in online. Keep an existing flag across that gap
    -- and recheck the perk by character ID so a changed setting still wins.
    local called = e.owner ~= 0 and e.out == 1 and e.off ~= 1
    local inTransit = online == true and bot == nil and r.unseen == true
    local unseen = called and (bot ~= nil or inTransit) and perkOn(bot or id, 'unseen')
    if r.unseen ~= unseen and type(V2BodyUnseen) == 'function' then
        pcall(V2BodyUnseen, id, unseen)
        r.unseen = unseen
    end
    -- (2026-12-15, Discord Syfin) "Gil and drops": while it is called, a treasure pool never gives it a drop (V2BodyNoShare,
    -- v2_body.cpp; treasure_pool.cpp), so a drop its owner has no room for is lost, as with a Classic mate. Kept while it
    -- is away between areas or logging in (no body at hand); dismissed, released or the perk off: cleared
    -- A change to the loot perk still applies during zoning. Only carry
    -- forward an existing flag until the character becomes available.
    local noShare = called and (bot ~= nil or r.noShare == true) and perkOn(bot or id, 'noShare')
    if r.noShare ~= noShare and type(V2BodyNoShare) == 'function' then
        pcall(V2BodyNoShare, id, noShare)
        r.noShare = noShare
    end
end

local function step(id, e, list, t, cache)
    local row = list[id]
    if not row then
        return false -- (its character is not in this world: a restored database, a deleted bot)
    end

    local r = run[id] or {}
    run[id] = r
    -- (2026-12-24, Discord Hasuko: the characters his restores left behind "show up in the merit list in the launcher")
    -- a character that is set aside has no sheet for the launcher's and the app's Merits list. unlink and a release drop
    -- it; one set aside because its card was deleted (syncRecord) kept its lines. Looked at once per run of the server.
    if e.off == 1 and not r.noSheet then
        r.noSheet = true
        if R.merits and R.merits.forget then
            pcall(R.merits.forget, id)
        end
    end

    -- (step 5b) its owner's merits count for it only while it is called and online: otherwise its own again
    if r.meritsOf ~= nil and (e.owner == 0 or e.off == 1 or e.out ~= 1 or not row.online) then
        R.ownerMerits(id, nil, nil, r)
    end
    local gilSeen = r.gil
    r.gil = nil -- (kept only while it is in its owner's party, below)
    local bot = row.online and GetPlayerByID(id) or nil
    bodyFlags(id, e, r, bot, row.online)

    if not row.online then
        r.applied, r.onlineSince = nil, nil -- (the row is looked at again at its next log in)
    else
        r.filled = nil -- (2026-12-11: its squad bag goes into its bags again before its next log in)
    end

    -- (2026-12-11, recruits' bags) released or set aside: its things go back to its owner once it is offline and its
    -- owner is in the world (the C++ side refuses while it is online: "out")
    if e.give == 1 and e.off == 1 and e.owner ~= 0 and not row.online and (e.strip or 0) ~= 1 and t >= (r.giveAt or 0) then
        local owner = GetPlayerByID(e.owner)
        if owner then
            local done = giveBack(owner, id, e, r)
            r.giveAt = (not done) and (t + R.GIVE_EVERY) or nil
            if done then
                return true
            end
        end
    end

    -- (2026-12-11) a discharged mate's character that was away at its release: it logs in where it last was, its
    -- issued gear and borrowed weapon skills are taken back once its log in has settled, and it logs out again. (Never
    -- called after that, so without this they stayed on it.)
    if e.off == 1 and e.strip == 1 and e.owner ~= 0 then
        busy = true
        if not row.online then
            r.onlineSince = nil
            if t >= (r.loginAt or 0) then
                -- (2026-12-11) a log in that keeps failing: tried every R.LOGIN_EVERY, after R.STRIP_TRIES tries every
                -- R.STRIP_SLOW_S, and written to the log the first time and at each slow try only
                r.stripTries = (r.stripTries or 0) + 1
                r.loginAt = t + (r.stripTries >= R.STRIP_TRIES and R.STRIP_SLOW_S or R.LOGIN_EVERY)
                local ok, why = BotLogin(id)
                if not ok and (r.stripTries == 1 or r.stripTries >= R.STRIP_TRIES) then
                    print(string.format('[recruits] %s could not log in to give back its issued gear (try %d): %s',
                        tostring(e.name), r.stripTries, tostring(why)))
                end
            end

            return false
        end

        if not bot then
            return false
        end

        r.onlineSince = r.onlineSince or t
        if t - r.onlineSince < R.SETTLE_S or bot:isEngaged() then
            return false
        end

        unborrow(bot, e)
        if R.kit and R.kit.strip then
            local okK, whyK = pcall(R.kit.strip, bot)
            if not okK then
                print('[recruits] kit: ' .. tostring(whyK))
                return false -- (tried again at the next pass)
            end
        end

        -- (2026-12-15) and what it put in its Mog Case for its owner, when the owner is in the world (else it waits for its
        -- next enlistment: squad_recruit_kit.lua K.bagKeep)
        if R.kit and R.kit.bagOut then
            pcall(R.kit.bagOut, bot, GetPlayerByID(e.owner))
        end

        e.strip, r.onlineSince, r.loginAt, r.stripTries = 0, nil, nil, nil
        seenJobs[id] = nil
        logout(id)
        return true
    end

    -- (2026-12-11, Squadmates V2) a recruit with no squad row gets one while its owner is in the world (a recruit from
    -- before rows, or an enlisted mate whose row was deleted); a recruited bot player whose row was deleted is free again
    if e.owner ~= 0 and e.off ~= 1 and (e.g or 0) ~= 1 then
        local rowGone = false
        if (e.rec or 0) == 1 and (e.mate or 0) ~= 0 and GetPlayerByID(e.owner) then
            local mate, read = mateRow(e.owner, e.mate, cache)
            rowGone = read and mate == nil
        end

        if (e.rec or 0) == 1 and (rowGone or (e.mate or 0) == 0) then
            local owner = GetPlayerByID(e.owner)
            if owner then
                tell(owner, string.format('%s has no card in your squad any more: it is a free bot player again.', e.name))
            end

            freeBot(id, e, bot)
            return true
        end

        if (e.mate or 0) == 0 and t >= (r.rowAt or 0) then
            local owner = GetPlayerByID(e.owner)
            if owner then
                local mateId, slot = giveRow(owner, id, e, bot, cache)
                if mateId then
                    tell(owner, string.format('%s has a card in your Squads menu now (slot %d).', e.name, slot))
                    return true
                end

                r.rowAt = t + 600
                if slot == 'full' and not r.rowTold then
                    r.rowTold = true
                    tell(owner, string.format('%s needs a place in your squad for its card: free one (%d at most).', e.name, maxSlots()))
                elseif slot == 'name' and not r.rowTold then
                    r.rowTold = true
                    tell(owner, string.format('%s cannot have a card yet: you already have a squadmate named %s. Rename that one (!squad rename <slot> <name>).', e.name, e.name))
                elseif slot ~= 'full' and slot ~= 'name' then
                    print(string.format('[recruits] no squad row for %s yet: %s', tostring(e.name), tostring(slot)))
                end
            end
        end
    end

    -- released while it was away: what it borrowed goes back the next time it is on, then it is forgotten
    if e.owner == 0 then
        if bot then
            unborrow(bot, e)
            load()[id] = nil
            noShareOff(id)
            run[id] = nil
            return true
        end

        return false
    end

    local owner = GetPlayerByID(e.owner)
    if not owner then
        if row.online then
            if not r.gone and bot and (e.mate or 0) ~= 0 then
                -- its owner has just left the world: what it gained goes into its row NOW. A visitor's going-home
                -- passport is made from the rows, and that can be within the minute.
                pcall(syncRecord, bot, nil, e, cache, 'leave')
            end

            -- (alliances, co-op, 2026-12-14) in an alliance that goes on without its owner (another player is online):
            -- it keeps its owner's place there as long as a bot the owner invited waits (xi.alliance.AWAY_FREE). The
            -- owner comes back into that party (charutils keepPartySeat). Alone in the world nobody ticks this.
            local keep = R.OWNER_GONE_S
            if
                bot and
                bot:checkSoloPartyAlliance() == 2 and
                type(xi.alliance) == 'table' and
                xi.alliance.AWAY_FREE
            then
                keep = xi.alliance.AWAY_FREE
            end

            r.gone = r.gone or t
            if t - r.gone >= keep and not (bot and bot:isEngaged()) then
                retire(id, e, bot, cache)
                r.gone, r.byHand = nil, nil
            end
        end

        return false
    end

    r.gone = nil
    -- when its owner was last here, and under which name (a visitor's recruits: adopt and spare)
    if (e.on or '') == '' or (e.seen or 0) == 0 or t - e.seen >= 86400 or t < e.seen then
        e.seen, e.on, noted = t, plainName(owner:getName()), true
    end

    -- (2026-12-15, Discord Jaymz) dismissed while it lay dead, it logged out dead, and a call after the wait logged it in
    -- dead: that counted as a new fall and started the wait again. Called back now, it rises as R.riseOnCall raises one
    -- that stayed: its Home Point, then its trip back (2026-12-19: a full trip, call_timer.lua T.homeTrip).
    -- (Only at its first look after the call: one that falls later in the fight is a fall, noted below. 2026-12-20, review:
    -- only after the player's own call, timed: the game bringing it back is no call)
    if bot and not r.looked then
        r.looked = true
        if r.calledAt and r.timed and not r.rose and not r.fell and bot:isDead() then
            local okR, rose = pcall(R.riseOnCall, bot, owner, e)
            if okR and rose then
                r.rose = true
                busy = true
                return false
            end
        end
    end

    if bot then
        pcall(noteFall, bot, owner, e, r) -- (2026-12-11: its fall, and a Raise)
    end

    -- dismissed: out of the party first, then off
    local real = T.realistic()
    if e.out ~= 1 then
        if not row.online then
            r.leftAt = nil
            return false
        end

        if bot and bot:isEngaged() then
            return false
        end

        busy = true
        if bot and bot:getPartyLeader() ~= nil and not r.leftAt then
            r.leftAt = t
            pcall(syncRecord, bot, owner, e, cache, 'leave')
            BotLeaveParty(id) -- (a packet: the log out waits a pass for it)
        elseif real == nil or not real.logsOff(id, bot, owner, r, t) then
            retire(id, e, bot, cache)
            r.leftAt = nil
        end

        return false
    end

    -- called
    if real ~= nil then
        real.staysOn(id, r)
    end

    -- (2026-12-24) on its way: its "when called" line (R.greets) counts from the end of its trip, not from the call
    if r.hello and onItsWay(id, owner) then
        r.hello = t
    end

    if not row.online then
        busy = true
        -- (2026-12-22, review) a new squad mate's character is saved beside you: its first log in waits out your fight
        local waits = (e.mate or 0) ~= 0 and (e.built or 0) == 0 and select(2, T.left(owner, id)) == 'fight'
        -- (realistic travel, its owner in a Mog House) with no trip and saved in another area it would be put into the room
        if T.realistic() ~= nil and owner:inMogHouse() then
            waits = waits or not onItsWay(id, owner) and tonumber(row.zone) ~= owner:getZoneID()
        end

        if t >= (r.loginAt or 0) and not waits and canArrive(owner) and not arenaClosed(owner, id) then
            r.loginAt = t + R.LOGIN_EVERY
            -- (2026-12-11, recruits' bags) world level 3: its squad bag into its own bags first (once per log in)
            if not r.filled then
                r.filled = true
                local okF, whyF = pcall(R.fillBag, owner, id, e)
                if not okF then
                    print('[recruits] bags: ' .. tostring(whyF))
                end
            end

            pcall(R.followRename, id, e, list)
            pcall(R.bodySize, id, e, owner) -- (its size from the squad menu, before it appears)
            -- (2026-12-16) a character that got a letter takes its squad mate's own name back (Squadmates on New)
            local okN, whyN = pcall(R.nameBack, id, e, owner, r, cache)
            if not okN then
                print(string.format('[recruits] %s: its own name: %s', tostring(e.name), tostring(whyN)))
            end

            -- (2026-12-19, the owner's travel-time decisions) a log in never starts a trip, nor ends one: one on its way logs
            -- in where it is and comes once its trip is over (onItsWay, the zone follow)
            -- (review) one whose saved place is in your area logs in there and walks over (not into a fight: T.walkInWait).
            -- (review 2) In the open field only: in Dynamis, an instance or a battlefield it comes in as before (place: the
            -- entrance rule)
            local okW, way = pcall(onItsWay, id, owner)
            local here = tonumber(row.zone) == owner:getZoneID()
            local shutIn = false -- (saved in that same Dynamis or instance: through its entrance, on a trip or not)
            if here then
                local okM, mask = pcall(function()
                    return owner:getZone():getTypeMask()
                end)

                local zoneType = type(xi.zoneType) == 'table' and xi.zoneType or {}
                local shut = bit.bor(tonumber(zoneType.DYNAMIS) or 0x80, tonumber(zoneType.INSTANCED) or 0x100)
                local okB, inside = pcall(function()
                    return owner:getBattlefield() ~= nil or owner:getInstance() ~= nil
                end)

                shutIn = (okM and type(mask) == 'number' and bit.band(mask, shut) ~= 0) or (okB and inside == true)
                here = not shutIn
            end

            if shutIn or (not (okW and way) and not here) then
                place(id, owner)
            end

            local ok, why = BotLogin(id)
            if not ok then
                print(string.format('[recruits] %s could not log in: %s', tostring(e.name), tostring(why)))
            else
                -- BotLogin zones the character in synchronously. Apply perks
                -- before the first aggro check or drop, not a tick later.
                local joined = GetPlayerByID(id)
                if joined then
                    bodyFlags(id, e, r, joined, true)
                end

                if r.calledAt then
                    r.loginT = t
                    lastTick = 0 -- (step 5b: the next pass is at the next second)
                end
            end
        end

        return false
    end

    if not bot then
        busy = true -- (between two areas)
        return false
    end

    -- an enlisted mate: its row onto the character, once per log in (the build the first time)
    local changed = false
    if (e.mate or 0) ~= 0 and not r.applied and not bot:isEngaged() then
        r.onlineSince = r.onlineSince or t
        if t - r.onlineSince >= R.SETTLE_S then
            local ok, did = pcall(syncRecord, bot, owner, e, cache, 'apply')
            if not ok then
                print('[recruits] ' .. tostring(did))
            end

            r.applied = true
            r.builtT = r.calledAt and t or nil
            changed = (ok and did) and true or false
        else
            busy = true -- (a few seconds for its log in to finish)
        end
    end

    -- its merits: the owner's exp / limit points switch, wishes from the launcher and the app, its sheet for them
    -- (squad_recruit_merits.lua). An enlisted mate first gets its row.
    local together = inParty(bot, owner)
    if R.merits and R.merits.pass and ((e.mate or 0) == 0 or r.applied) then
        local okM, whyM = pcall(R.merits.pass, id, bot, owner, e, t, together)
        if not okM then
            print('[recruits] merits: ' .. tostring(whyM))
        elseif R.merits.busy and R.merits.busy(id) then
            busy = true -- (its merits are brought to its record a little at a time)
        end
    end

    if together then
        r.loginRank, r.apartAt = nil, nil
        if (e.mate or 0) ~= 0 and e.built == 1 then
            chatOwners[e.owner] = true
        end

        -- (2026-12-23) a squadmate's own lines: "when called" for one that arrived without a join (still in the party), and
        -- its weapon skill line now and then (R.greets, R.wsVoice)
        if (e.mate or 0) ~= 0 then
            pcall(R.greets, bot, owner, e, r, t, cache)
            pcall(R.wsVoice, bot)
        end

        r.tries = 0
        R.handOver(id, bot, owner, r, gilSeen)
        r.poolZone = tonumber(bot:getZoneID()) -- (2026-12-15: the area whose pool it passed on; zoneWatch)
        R.bagKeep(bot, owner, e, r) -- (2026-12-15) its bag, levels 1 and 2 (squad_recruit_kit.lua K.bagKeep)
        -- (step 5b) never above your level; your merits (both laid over in memory, design 3.3)
        local okL, whyL = pcall(R.levelLimit, bot, owner, r, e, cache)
        if not okL then
            print('[recruits] level limit: ' .. tostring(whyL))
        end

        local okO, whyO = pcall(R.ownerMerits, id, bot, owner, r)
        if not okO then
            print('[recruits] merits: ' .. tostring(whyO))
        end

        -- (2026-12-11) world level 3: its owner pays for its job supplies (squad_recruit_kit.lua K.allowance); that gil
        -- is not its earnings, so it is not handed back at the next look
        if R.kit and R.kit.allowance then
            local okA, gave = pcall(R.kit.allowance, bot, owner)
            if okA and (tonumber(gave) or 0) > 0 then
                r.gil = tonumber(bot:getGil()) or r.gil
            end
        end

        -- (2026-12-12) its ammunition slot is empty: the next stack it carries goes on, in a fight too (K.reload)
        if R.kit and R.kit.reload then
            local okR, whyR = pcall(R.kit.reload, bot)
            if not okR then
                print('[recruits] reload: ' .. tostring(whyR))
            end
        end

        -- (2026-12-19) on its way in another area (still in the party): bots.lua's zone follow brings it
        if bot:getZoneID() ~= owner:getZoneID() and select(2, pcall(onItsWay, id, owner)) == true then
            busy = true
        end

        -- (2026-12-12, the owner's DEV test) a new area: the look runs now, not up to a minute later (its free supplies,
        -- a Rare one only in a town: squad_recruit_kit.lua K.supplyIssue; a short stop in a town is enough)
        local zoneNow = tonumber(bot:getZoneID()) or 0
        if r.zoneSeen ~= zoneNow then
            r.zoneSeen = zoneNow
            r.syncAt = 0
        end

        if t >= (r.syncAt or 0) then
            r.syncAt = t + R.SYNC_EVERY
            local borrowed = R.sync(bot, owner, e)
            if perkOn(bot, 'maxSkills') then
                pcall(maxSkills, bot)
            end

            local okRec, rec = pcall(syncRecord, bot, owner, e, cache, 'sync')
            return changed or borrowed or (okRec and rec) or false
        end

        return changed
    end

    busy = true
    -- (2026-12-19, the owner's travel-time decisions) on its way (a call in the field, its Home Point after a fall): it joins
    -- the party where it is, as an invited bot player does, and bots.lua's zone follow brings it once its trip is over
    local okW, way = pcall(onItsWay, id, owner)
    way = okW and way == true
    if bot:getZoneID() ~= owner:getZoneID() and not way then
        -- (alliances) not into a running Dynamis that would remove it: it stays, its owner is told why (alliance_entry.lua)
        local entry = xi.alliance and xi.alliance.entry
        if entry and entry.mayFollow and not entry.mayFollow(bot) then
            return changed
        end

        if T.realistic() == nil then
            if canArrive(owner) and t >= (r.moveAt or 0) and not arenaClosed(owner, id) then
                r.moveAt = t + R.MOVE_EVERY
                bring(bot, owner)
            end

            return changed
        end

        -- realistic travel: never put beside its owner, it makes the way and joins the party where it is, as above. (While its
        -- owner loads another area the two seem to be apart: a few seconds later it is known)
        r.apartAt = r.apartAt or t
        if t - r.apartAt < R.APART_S or arenaClosed(owner, id) then
            return changed
        end

        T.arrive(owner, id, bot:getZoneID(), true)
    end

    -- (alliances, 2026-12-13) lined up in its owner's alliance: alliance_form.lua joins it to its own party there. It is
    -- neither taken out of the party it stands in nor pulled into the owner's own party, and it does not go home when
    -- that one is full.
    if
        xi.alliance ~= nil and
        type(xi.alliance.form) == 'table' and
        xi.alliance.form.places(bot, owner)
    then
        return changed
    end

    -- still in a party of its own (one it led before): that one goes first, the join waits a pass
    if bot:getPartyLeader() ~= nil then
        BotLeaveParty(id)
        return changed
    end

    -- its owner is in someone else's party (two players together, co-op): it joins that party, through its leader
    -- (bots.cpp BotJoinParty only adds to a party through the leader)
    local head = owner
    local okH, leader = pcall(function()
        return owner:getPartyLeader()
    end)

    if okH and leader ~= nil and type(leader) ~= 'boolean' and leader:getID() ~= owner:getID() then
        head = leader
    end

    if BotJoinParty(id, head:getID()) then
        r.tries = 0
        r.syncAt = t + R.SYNC_EVERY
        -- (one on its way was told so when it was called; 2026-12-20, the #170 soak: and one called a moment ago in your
        -- area or a town was told "is on the way.": one line per call. 2026-12-21, #180: a routine line, the log only)
        routine(owner, string.format('%s joined your party.', e.name))
        R.sync(bot, owner, e)
        pcall(R.greets, bot, owner, e, r, t, cache) -- (2026-12-23) called by its player: its "when called" line
        R.callDone(e.name, r, t)
        return true
    end

    r.tries = (r.tries or 0) + 1
    if r.tries >= R.JOIN_TRIES then
        e.out = 0
        r.tries = 0
        -- (2026-12-15, Discord Yumainai: "could not join your party (it is full)" in a party that was not full) BotJoinParty
        -- says no without a reason, so "it is full" is said only when the party has six now; the server log gets a line
        local okS, size = pcall(function() -- (Trusts count, as in CParty::IsFull)
            return #head:getPartyWithTrusts()
        end)
        local full = okS and size >= 6
        -- (2026-12-18, Discord Yumainai: still on HC Silver in v0.5.0, and the line above said nothing of why) the reason,
        -- as bots.cpp BotJoinPartyWhy reads it now: which of the join's ways out it would take
        local why = ''
        if type(BotJoinPartyWhy) == 'function' then
            local okW, said = pcall(BotJoinPartyWhy, id, head:getID())
            why = (okW and type(said) == 'string' and said ~= '') and (': ' .. said) or ''
        end

        print(string.format('[recruits] %s could not join the party of %s after %d tries (party size %s)%s', e.name,
            head:getName(), R.JOIN_TRIES, okS and tostring(size) or '?', why))
        -- (alliances, fix 5) several at one moment (after a restart with a line-up of 17) in one line (alliance.lua A.notice);
        -- one alone reads as before
        local alliance = rawget(xi, 'alliance')
        if
            type(alliance) == 'table' and
            type(alliance.notice) == 'function'
        then
            local text = '[Recruit] %%s could not join your party and went home. !recruit call %s tries again.'
            local many = '[Recruit] These could not join your party and went home: %s.'
            if full then
                text = '[Recruit] %%s could not join your party (it is full) and went home. !recruit call %s tries again.'
                many = '[Recruit] Your party is full, so these went home: %s.'
            end

            alliance.notice(owner, full and 'full' or 'nojoin', string.format(text, e.name), e.name, { many = many })
        else
            tell(owner, string.format(
                full and '%s could not join your party (it is full) and went home. !recruit call %s tries again.'
                    or '%s could not join your party and went home. !recruit call %s tries again.',
                e.name, e.name))
        end

        return true
    end

    return changed
end

-- (2026-12-15, Discord Syfin: drops went to squad mates) a map server without V2BodyNoShare (an older xi_map) still lets the
-- treasure pool give a drop to a mate that has not passed on it yet; one that just came into a new area has not. So, every
-- second, a mate in its owner's party that is in another area than at its last pass brings the next pass forward (within a
-- second), and it passes on the new area's pool at once (R.handOver). -> true when it did
local function zoneWatch()
    if type(V2BodyNoShare) == 'function' then
        return false
    end

    local moved = false
    for id, r in pairs(run) do
        if r.poolZone ~= nil then
            local bot = GetPlayerByID(id)
            local okZ, zone = false, nil
            if bot then
                okZ, zone = pcall(bot.getZoneID, bot)
            end

            if okZ and tonumber(zone) ~= nil and tonumber(zone) ~= r.poolZone then
                r.poolZone = nil -- (once: the pass sets it again while it is in the party)
                lastTick, moved = 0, true
            end
        end
    end

    return moved
end
R.zoneWatch = zoneWatch -- (tests)

-- A login can bring several mates back on the same pass. Keep each owner's returning cards in
-- Call All order, leaving everyone else's place alone. A late arrival never holds up another mate.
R.passIds = function(st, active)
    local ids, groups = {}, {}
    for id, e in pairs(st) do
        ids[#ids + 1] = id
        local r = active[id]
        if r and r.loginRank and e.out == 1 and e.off ~= 1 and (e.mate or 0) ~= 0 then
            local group = groups[e.owner] or { positions = {}, members = {} }
            groups[e.owner] = group
            group.positions[#group.positions + 1] = #ids
            group.members[#group.members + 1] = id
        end
    end

    for _, group in pairs(groups) do
        table.sort(group.members, function(a, b)
            return active[a].loginRank < active[b].loginRank
        end)
        for i, id in ipairs(group.members) do
            ids[group.positions[i]] = id
        end
    end

    return ids
end

-- once a second from bots_life.lua (L.tick); it does something every R.TICK_EVERY seconds
R.tick = function(t)
    t = t or os.time()
    local st = load()
    if next(st) == nil then
        return
    end

    -- Squad chat (2026-12-10): a squad mate's own tick polls the chat helper, a recruit has none. So it is polled here
    -- for every player who has a mate out as a recruit, at every call (squad.lua limits it to once a second).
    if next(chatOwners) ~= nil and type(xi.squad) == 'table' and type(xi.squad.chatTickRecruit) == 'function' then
        for ownerId in pairs(chatOwners) do
            local player = GetPlayerByID(ownerId)
            if player then
                pcall(xi.squad.chatTickRecruit, player)
            end
        end
    end

    zoneWatch()
    if t - lastTick < (busy and R.TICK_BUSY or R.TICK_EVERY) or not ready() then
        return
    end

    lastTick = t
    busy = false
    chatOwners = {}
    local perf = R.perf.on and R.perf or nil
    local c0 = perf and os.clock() or 0
    local list, dirty, cache = BotList(), false, {}
    local c1 = perf and os.clock() or 0
    local ids = R.passIds(st, run)
    for _, id in ipairs(ids) do
        local e = st[id]
        if e ~= nil then
            local ok, changed = pcall(step, id, e, list, t, cache)
            if not ok then
                print('[recruits] ' .. tostring(changed))
            elseif changed then
                dirty = true
            end
        end
    end

    if dirty or noted then
        noted = false
        save()
    end

    if perf then
        local took = os.clock() - c0
        perf.passes, perf.cpu, perf.list = perf.passes + 1, perf.cpu + took, perf.list + (c1 - c0)
        perf.worst, perf.bodies = math.max(perf.worst, took), perf.bodies + #ids
        if t - perf.since >= R.PERF_EVERY then
            print('[recruits] perf: ' .. R.perfLine())
            R.perfStart(true)
        end
    end
end

-----------------------------------
-- what the commands do
-----------------------------------
R.add = function(player, name)
    if isGuest(player) then
        -- (as !bots: only the owner of a world changes its bot players, late/coop.lua)
        tell(player, 'This world\'s bot players stay with this world: a visitor cannot recruit them.')
        return false
    end

    local key = string.lower(tostring(name or ''))
    local found = nil
    local ok, party = pcall(function()
        return player:getParty()
    end)

    for _, member in pairs((ok and type(party) == 'table') and party or {}) do
        if member:getID() ~= player:getID() and BotIsBot(member:getID()) and string.lower(member:getName()) == key then
            found = member
        end
    end

    -- (2026-12-16) with the plans menu: one of your bot friends that is not in your party comes to you first, then it is
    -- recruited (the Friends tab's Recruit). Out in the world or resting: it comes as a called squadmate does (step)
    local plans = plansOn(player)
    local id, name, bot = nil, nil, found
    if found then
        id, name = found:getID(), found:getName()
    elseif key ~= '' and plans and ready() then
        id, name, bot = R.friendNamed(player, key)
        if id ~= nil and bot ~= nil then
            local okB, field = pcall(bot.getBattlefield, bot)
            local alliance = rawget(xi, 'alliance')
            local with = type(alliance) == 'table' and type(alliance.playsWith) == 'function' and alliance.playsWith(player, bot) or nil
            if okB and field ~= nil then
                tell(player, string.format('%s is inside a battlefield: recruit it when it is out.', name))
                return false
            elseif with ~= nil then
                tell(player, string.format('%s is playing with %s.', name, with))
                return false
            end
        end
    end

    if key == '' or not id then
        tell(player, plans and 'Usage: !recruit add <Name>  (a bot player in your party, or one of your bot friends)' or 'Usage: !recruit add <Name>  (a bot player in your party; invite one with /tell <Name> join my party)')
        return false
    end

    local st, pid = load(), player:getID()
    local e = st[id]
    if e and e.owner == pid then
        tell(player, string.format(plans and '%s is your squadmate already.' or '%s is your recruit already.', name))
        return false
    end

    if e and e.owner ~= 0 then
        tell(player, string.format(plans and '%s is another adventurer\'s squadmate.' or '%s is the recruit of another adventurer.', name))
        return false
    end

    if #R.of(pid) >= R.MAX_OWNED and #R.currentRoster(pid) >= R.MAX_OWNED then
        tell(player, string.format(plans and 'You have %d recruited squadmates, which is the most one adventurer may have. Release one first.' or 'You have %d recruits, which is the most one adventurer may have. Release one first.', R.MAX_OWNED))
        return false
    end

    -- (2026-12-11, Squadmates V2) it gets a card in your squad: a free place first (on a server that makes rows)
    local rows = type(SquadBodyCharacter) == 'function' and type(SaveSquadMate) == 'function'
    if rows then
        local slot, read = freeSlot(pid)
        if not slot then
            tell(player, read and string.format('Your squad is full (%d): free a place first, %s gets a card there.', maxSlots(), name)
                or 'Your squad could not be read just now. Try again.')
            return false
        end

        -- (2026-12-17) ... under its own name, so no squad mate may have that name
        local free, other = cardNameFree(pid, plainName(name))
        if not free then
            tell(player, string.format('You already have a squadmate named %s. Rename that one first (!squad rename <slot> <name>), then recruit %s.', other, name))
            return false
        end
    end

    local kept = {}
    if e and bot then
        unborrow(bot, e) -- (released a moment ago by someone: what it borrowed there goes back first)
    elseif e then
        kept = e.ws or {} -- (resting: it gives that back at a later release, with what it borrows from you)
    end

    e = { owner = pid, at = os.time(), out = 1, name = name, mj = 0, ml = 0, sj = 0, sl = 0, ws = kept,
        mate = 0, built = 0, off = 0, snap = '', rec = 0 }
    st[id] = e
    run[id] = { tries = 0, syncAt = os.time() + R.SYNC_EVERY, byHand = true }
    if bot then
        R.sync(bot, player, e)
    end

    -- a friend away from you: its own plans end (a hunt, a battlefield it gathered for), as when it joins you by tell
    local away = not found
    local brain = away and type(xi.bots) == 'table' and type(xi.bots.state) == 'function' and xi.bots.state(id) or nil
    if type(brain) == 'table' then
        brain.mode, brain.awaySince, brain.attacking = 'follow', nil, nil
        brain.hunt, brain.bf, brain.task, brain.errand, brain.trip, brain.seek = nil, nil, nil, nil, nil, nil
    end

    local mateId, slot = nil, nil
    if rows then
        mateId, slot = giveRow(player, id, e, bot)
        if not mateId then
            print(string.format('[recruits] no squad row for %s at !recruit add: %s', e.name, tostring(slot)))
        end
    end

    if away then
        busy, lastTick = true, 0 -- (the next pass brings it: a log in beside you, or the way over)
    end

    save()
    if away and mateId then
        tell(player, string.format('%s is your squadmate now and comes to you, with a card in your Squads menu (slot %d).', e.name, slot))
    elseif away then
        tell(player, string.format('%s is your squadmate now and comes to you: !recruit dismiss %s sends it home.', e.name, e.name))
    elseif mateId then
        local text = plans and '%s is your squadmate now, with a card in your Squads menu (slot %d): Call and Dismiss there, or !recruit call | dismiss %s.' or '%s is your recruit now, with a card in your Squads menu (slot %d): Call and Dismiss there, or !recruit call | dismiss %s.'
        tell(player, string.format(text, e.name, slot, e.name))
    else
        local text = plans and '%s is your squadmate now: !recruit dismiss %s sends it home, !recruit call %s brings it back.' or '%s is your recruit now: !recruit dismiss %s sends it home, !recruit call %s brings it back.'
        tell(player, string.format(text, e.name, e.name, e.name))
    end

    return true
end

-- (2026-12-16) one of the player's bot friends (both on the game's Friend List: bots_friends.lua), by name, that is not in
-- this world as anyone's recruit -> id, name, character (nil while it rests) | nil
R.friendNamed = function(player, key)
    local friends = type(xi.bots) == 'table' and xi.bots.isFriend or nil
    if type(friends) ~= 'function' then
        return nil
    end

    for id, row in pairs(BotList()) do
        if
            row.name and
            string.lower(row.name) == key and
            friends(id, player:getName())
        then
            return id, row.name, (row.online and GetPlayerByID(id) or nil)
        end
    end

    return nil
end

-- (2026-12-16) a released squadmate that was not the player's friend asks to be one as it leaves (bots_friends.lua: a
-- real game friend request, the player accepts it in the game's Friend List) -> what to add to the answer
local function askFriendOnRelease(player, id)
    local ask = type(xi.bots) == 'table' and xi.bots.askToBeFriends or nil
    if not plansOn(player) or type(ask) ~= 'function' then
        return ''
    end

    local okA, sent = pcall(ask, id, player:getName())
    if not okA or sent == 'friend' then
        return ''
    elseif sent == 'sent' then
        return ' It sent you a friend request: accept it in the game\'s Friend List.'
    elseif sent == 'later' then
        return ' It sends you a friend request when it is next in the world.'
    end

    return ''
end

-- a recruited bot player: free again. An enlisted squad mate: a squad mate again, with the levels it gained in its
-- row; its character is kept (never called, left alone by the roster) and used again if the mate is enlisted again.
R.release = function(player, word)
    local id, e = findMine(player, word)
    if not id then
        tell(player, plansOn(player) and 'Usage: !recruit release <Name>  (a squadmate you recruited: !recruit lists them)' or 'Usage: !recruit release <Name>  (one of your recruits: !recruit lists them)')
        return false
    end

    R.outOfPlan(player, id, e) -- (2026-12-16, plans)

    local row = ready() and BotList()[id] or nil
    local bot = row and row.online and GetPlayerByID(id) or nil
    -- (2026-12-11, Squadmates V2) a recruited bot player with a card: free again, and the card goes (its settings stay
    -- with its character). The owner, 2026-12-11: Release as today in step 1.
    if (e.rec or 0) == 1 and (e.mate or 0) ~= 0 then
        if bot then
            pcall(syncRecord, bot, player, e, nil, 'leave')
        end

        local done, why = dropRow(player, id, e)
        if not done then
            tell(player, why)
            return false
        end

        freeBot(id, e, bot)
        save()
        tell(player, string.format('%s is a free bot player again and its card is gone%s.%s', e.name,
            bot and inParty(bot, player) and ' (it stays in your party until it leaves)' or '', askFriendOnRelease(player, id)))
        return true
    end

    if (e.mate or 0) ~= 0 then
        if bot then
            pcall(syncRecord, bot, player, e, nil, 'leave')
            unborrow(bot, e)
            if bot:getPartyLeader() ~= nil and not bot:isEngaged() then
                run[id] = { leftAt = os.time() }
                BotLeaveParty(id)
            end
        end

        -- its settings go back to the mate and its issued gear is taken back (squad_recruit_kit.lua)
        if R.kit and R.kit.leave then
            local okK, whyK = pcall(R.kit.leave, id, bot, player, e)
            if not okK then
                print('[recruits] kit: ' .. tostring(whyK))
            end
        end

        e.off, e.out = 1, 0
        -- (2026-12-11) away now: its issued gear and borrowed weapon skills are taken back at a log in of its own (step)
        e.strip = (not bot and row ~= nil and e.built == 1) and 1 or 0
        -- (2026-12-11, recruits' bags) its things go back into the mate's squad bag (then the trove) once it is offline
        if e.bag == 1 then
            e.give, e.gto = 1, e.mate
            tell(player, string.format('%s gives its things back into its squad bag once it has logged out.', e.name))
        end

        save()
        if R.merits and R.merits.forget then
            pcall(R.merits.forget, id) -- (its sheet for the launcher and the app; the merits stay on its character)
        end

        busy, lastTick = true, 0
        tell(player, string.format('%s is a squad mate again, with the levels it has now.', e.name))
        return true
    end

    if bot then
        unborrow(bot, e)
        load()[id] = nil
    elseif row and #e.ws > 0 then
        e.owner, e.out = 0, 0 -- (what it borrowed goes back the next time it is on: step)
    else
        load()[id] = nil
    end

    noShareOff(id)
    run[id] = nil
    save()
    if R.merits and R.merits.forget then
        pcall(R.merits.forget, id)
    end

    tell(player, string.format('%s is a free bot player again%s.%s', e.name, bot and inParty(bot, player) and ' (it stays in your party until it leaves)' or '',
        askFriendOnRelease(player, id)))
    return true
end

local function each(player, word, what, ids)
    if string.lower(tostring(word or '')) == 'all' then
        local st, n = load(), 0
        for _, id in ipairs(ids or R.of(player:getID())) do
            if what(id, st[id]) then
                n = n + 1
            end
        end

        return n
    end

    local id, e = findMine(player, word, ids)
    if not id then
        return nil
    end

    return what(id, e) and 1 or 0
end

-- -> true when one is on its way; else false and why, in a few words for the plan's row (2026-12-16, plans: "in a Mog House")
-- timed: the player called it (the squad's Call, a preset, the plan's form or add, !recruit call). (2026-12-19, the owner's
-- travel-time decisions) The call is accepted at once: in the field a member in another area (or offline) travels, and
-- arrives after the call/death timer (call_timer.lua T.arrive); a trip that runs goes on as it is. Not timed: the game
-- brings it back (a town's edge, off a mount, a log in): no trip starts, and one that runs goes on.
-- quiet (2026-12-21): the squad's own Call (R.callMate): a plain "on the way" (no trip to tell) goes to the log only; how
-- long a trip takes is still told
R.call = function(player, word, timed, quiet)
    if not canArrive(player) then
        tell(player, plansOn(player) and 'A squadmate cannot be called inside a Mog House.' or 'A recruit cannot be called inside a Mog House.')
        return false, 'in a Mog House'
    end

    -- (an instance lets those back in that were inside: asked for each)
    local shut = arenaClosed(player)
    if shut and not player:getInstance() then
        tell(player, string.format('Nobody can come to you now: %s.', shut))
        return false, tostring(shut)
    end

    local why = nil
    local refusals = {} -- { reason, names }: one line for those refused for one reason

    local ok, list = pcall(BotList)
    if not ok or type(list) ~= 'table' then
        tell(player, 'Could not read the recruit list. Try calling again later.')
        return false, 'roster unavailable'
    end

    local roster, callable = R.currentRoster(player:getID(), list)
    if #roster > R.MAX_OWNED then
        tell(player, 'Could not verify your recruit limit. Check the roster before calling again.')
        return false, 'check the roster'
    end

    -- (2026-12-20) a call of all: one line for those on their way (call_timer.lua T.batchEnd)
    T.batchBegin(player)
    local n = each(player, word, function(id, e)
        local row = list[id]
        if not row then
            tell(player, string.format('%s is missing its V2 character. Keep the card and ask for help restoring the link.', e.name))
            why = 'not in this world any more'
            return false
        end

        local bot = row.online and GetPlayerByID(id) or nil
        -- (2026-12-11, Discord bug report) a fallen mate that is called rises first (R.riseOnCall: its trip back starts).
        -- (2026-12-20, review) only when the player calls it (timed): the game bringing it back (off a mount, a town's edge)
        -- is no call, and one that lies fallen then keeps its wait for a Raise, as a bot player
        local rose, how = false, nil
        if bot ~= nil and timed then
            rose, how = R.riseOnCall(bot, player, e)
        end

        local alliance = rawget(xi, 'alliance')
        local form = type(alliance) == 'table' and rawget(alliance, 'form') or nil
        if rose and plansOn(player) and type(form) == 'table' and type(form.calledBack) == 'function' then
            pcall(form.calledBack, player, id, e.name, e.mn) -- (review: one the player had taken out is in the plan again)
        end

        -- (2026-12-20) a Raise is offered and it takes it: it gets up where it lies
        if how == 'rising' then
            e.out, e.away = 1, nil
            tell(player, T.releaseWords(player, id, e.name, how))
            return true
        end

        -- (2026-12-19, review; 2026-12-20) one that lies fallen and was not sent up: it holds a Raise for "get up", or it lies
        -- in a battlefield or an instance with you (it could not come back in), or the game brought it back: you are told
        -- what brings it up
        if bot and not rose and bot:isDead() and (inParty(bot, player) or how ~= nil) then
            tell(player, T.releaseWords(player, id, e.name, how) or
                string.format('%s is down: a Raise brings it back, or it heads home by itself and comes back from there.', e.name))
            why = 'it lies fallen'
            return false
        end

        -- (realistic travel: one that fell too often on its way waits for this call: it sets off again)
        local real = T.realistic()
        local waits = timed and real ~= nil and real.waitsForCall(id)
        -- (2026-12-19, the owner's travel-time decisions) in your party and on its way in another area: its trip goes on
        if bot and inParty(bot, player) and not rose and not waits and bot:getZoneID() ~= player:getZoneID() and onItsWay(id, player) then
            e.out, e.away = 1, nil
            T.tellOnWay(player, id, e.name, { prefix = '[Recruit] ', plain = true, again = true, notice = true })
            return true
        end

        if bot and inParty(bot, player) and not rose and not waits then
            e.out, e.away = 1, nil
            -- (2026-12-16, plans, review) one the player had taken out, still here (a fight): called back, it stays and is in
            -- the plan again (alliance_form.lua F.calledBack)
            local okB, back = false, false
            if
                plansOn(player) and
                type(form) == 'table' and
                type(form.calledBack) == 'function'
            then
                okB, back = pcall(form.calledBack, player, id, e.name, e.mn)
            end

            if okB and back then
                tell(player, string.format('%s stays with you: it is in your plan again.', e.name))
                return true
            end

            tell(player, string.format('%s is with you already.', e.name))
            why = 'with you already'
            return false
        end

        -- (2026-12-19, the owner's travel-time decisions) accepted at once. In the field one in another area, or offline, travels
        -- (call_timer.lua T.arrive: [Bot]BackAt; one that rose is on its trip home already); in your area it walks over; in
        -- a town it comes at once. A recruited bot player (mate 0) comes the same way (Q7)
        local how = nil
        local refused = timed and not rose and T.refusal(player, id, bot ~= nil and bot:getZoneID() or row.zone) or nil
        if refused == nil and not rose and shut and arenaClosed(player, id) then
            refused = string.format("can't come to you now: %s.", shut)
        end

        if refused ~= nil then
            local same = refusals[refused]
            if same == nil then
                same = { reason = refused, names = {} }
                refusals[refused], refusals[#refusals + 1] = same, same
            end

            same.names[#same.names + 1] = e.name
            why = 'no way to you'
            return false
        end

        if real ~= nil then
            real.staysOn(id, run[id] or {}) -- (called again on its walk to a safe place)
        end

        if timed then
            T.noteCall(player, timerOf(id, e))
            if not rose then
                how = T.arrive(player, id, bot ~= nil and bot:getZoneID() or row.zone)
            end
        end

        e.out, e.away = 1, nil
        run[id] = { tries = 0, applied = run[id] and run[id].applied or nil,
            meritsOf = run[id] and run[id].meritsOf or nil, lvlCap = run[id] and run[id].lvlCap or nil,
            -- (step 5b: its call is timed, R.callTimes; timed: the player's own call, its first look after a log in)
            calledAt = os.time(), byHand = true, rose = rose or nil, timed = timed or nil,
            hello = timed and os.time() or nil } -- (2026-12-23) its player called it: it says its line when it is there (R.greets)
        -- (alliances, fix 6) a form or a breakup calls many at once: one line for them (alliance.lua A.notice); one alone
        -- reads as before
        -- (2026-12-19) one on its way says how long, or that it waits out your fight: one line for those that say the same
        -- (2026-12-20) and it says so in your party, once per trip (call_timer.lua T.tellOnWay; a form's batch makes one
        -- line of everyone it calls)
        -- (the game bringing it back, no call: no time, nothing said in the party, as before)
        -- (2026-12-21, #180) quiet, the squad's own Call: one that comes now, with no trip to tell, goes to the log only;
        -- one that travels is told how long, its one line for the call
        local noTime = not (rose or how ~= nil)
        if quiet and (noTime or T.onWayAbout(player, id) == nil) then
            routine(player, string.format('%s is on the way.', e.name))
        else
            T.tellOnWay(player, id, e.name, { prefix = '[Recruit] ', plain = true, again = true, notice = true, noTime = not (rose or how ~= nil) })
        end

        return true
    end, callable)

    T.batchEnd(player)
    for _, refusal in ipairs(refusals) do
        tell(player, string.format('%s %s', table.concat(refusal.names, ', '), refusal.reason))
    end

    if n == nil then
        tell(player, plansOn(player) and 'Usage: !recruit call <Name|all>  (a squadmate you recruited: !recruit lists them)' or 'Usage: !recruit call <Name|all>  (one of your recruits: !recruit lists them)')
        return false
    end

    save()
    busy, lastTick = true, 0 -- (the next pass is now)
    return n > 0, n == 0 and why or nil
end

-- quiet: no "goes home" line per recruit (alliances: a breakup says it once for all, alliance_form.lua)
-- (2026-12-16, plans) why: 'player' (the player sent it home: it leaves the plan's party 1, alliance_form.lua F.tookOut),
-- or the game's reason it waits a while ('mount', 'town', 'venture': it stays in the plan, its row says it waits); nil as before
R.dismiss = function(player, word, quiet, why)
    local list = BotList()
    local n = each(player, word, function(id, e)
        local row = list[id]
        local wasOut = e.out == 1 or (row and row.online)
        e.out = 0
        e.away = (why ~= nil and why ~= 'player' and plansOn(player)) and why or nil
        if why == 'player' then
            R.outOfPlan(player, id, e)
        end

        -- (2026-12-19, the owner's travel-time decisions) the player sent it home: its trip ends, and the next call is a full
        -- trip. One the game holds a while (a mount, a town's edge, a venture) keeps its trip: brought back, it still travels
        if why == nil or why == 'player' then
            T.dismissed(id)
        end

        run[id] = run[id] or {}
        local real = T.realistic()
        if real ~= nil then
            real.staysOn(id, run[id])
            run[id].sent = (why == nil or why == 'player') and wasOut or nil
        end

        local bot = row and row.online and GetPlayerByID(id) or nil
        local inParty = bot and bot:getPartyLeader() ~= nil
        local waiting = inParty and bot:isEngaged()
        if inParty and not waiting then
            run[id].leftAt = os.time()
            pcall(syncRecord, bot, player, e, nil, 'leave')
            BotLeaveParty(id)
        end

        if wasOut and not quiet then
            tell(player, string.format(waiting and '%s will leave the party after combat.' or '%s goes home.', e.name))
        end

        return wasOut and true or false
    end)

    if n == nil then
        tell(player, plansOn(player) and 'Usage: !recruit dismiss <Name|all>  (a squadmate you recruited: !recruit lists them)' or 'Usage: !recruit dismiss <Name|all>  (one of your recruits: !recruit lists them)')
        return false
    end

    save()
    busy, lastTick = true, 0
    return n > 0
end

-----------------------------------
-- enlisting a squad mate
-----------------------------------
local function isGM(player)
    local ok, level = pcall(function()
        return player:getGMLevel()
    end)

    return ok and (tonumber(level) or 0) > 0
end

-- V2 is mandatory even with pre-update settings, visiting characters and old addons.
-- Leave the previous choice untouched on disk so an old snapshot remains usable.
R.BODY_VAR = 'SQUAD_BODYMODE'
R.BODIES_SETTING = 'SQUAD_BODIES'

R.convertedOn = function()
    return true
end

R.enlistmentOn = function()
    return true
end

-- (a char var, read safely: a stand-in entity may lack char vars)
local function bodyVarOf(player, name)
    local ok, v = pcall(function() return player:getCharVar(name) end)
    return ok and tonumber(v) or 0
end

local function hasRecruits(pid)
    for _, e in pairs(load()) do
        if e.owner == pid and pid ~= 0 and e.off ~= 1 then
            return true
        end
    end

    return false
end

R.worldBodies = function()
    return 'new'
end

-- The last flag tells older menus the choice is locked.
R.bodyMode = function(player)
    return 'new', true, true
end

R.eraOnly = function(player)
    return xi.hardcore ~= nil and xi.hardcore.mode ~= nil and xi.hardcore.mode(player) == xi.hardcore.ERA
end

R.ownBodyMode = function(player)
    return 'new', true
end

R.newBodies = function(player)
    return true
end

R.setBodyMode = function(player, want)
    tell(player, 'Squads use V2. Call a squadmate to create its character automatically. Use !recruit conversion check to preview your roster.')
    return false
end

-- A failed read is not an empty roster. Finish an interrupted legacy import before creating any character.
local function canEnlist(player)
    if not dbReady() then
        tell(player, 'The V2 ownership module is incomplete. Please update the map server.')
        return false
    end

    load()
    if state == nil or (importPending and not save()) then
        tell(player, 'Squad ownership is unavailable. Please try again after the server can read and save your roster.')
        return false
    end

    return true
end

-- Handle failures here too. A caller must never spawn a Trust as a substitute.

R.callMate = function(player, mate, timed)
    if type(mate) ~= 'table' or not ready() then
        tell(player, 'Cannot call this squadmate. V2 needs the updated bot and squad modules.')
        return true
    end

    if not canEnlist(player) then
        return true
    end

    if onVenture(player, mate) then
        tell(player, string.format('%s is away on a venture.', tostring(mate.name)))
        return true
    end

    -- (2026-12-26, optional jobs: a switch turned off again) A mate kept as a Dancer, Scholar, Geomancer or Rune Fencer
    -- came out as that job with none of its abilities and no Rule Set. It stays home, with the reason; its levels and
    -- gear are kept for when the job is switched on again, or it is given another job.
    do
        local okJobs, jobs = pcall(require, 'modules/custom/lua/squad_optional_jobs')
        local main = tonumber(mate.mjob) or 0
        if okJobs and type(jobs) == 'table' and main > 18 and not jobs.open(main) then
            tell(player, string.format('%s is a %s, and that job is switched off in this world. Give it another job (Squads > Jobs), or switch the job on in the launcher (RULES > Content & quests > Optional jobs).',
                tostring(mate.name), jobs.JOBS[main] and jobs.JOBS[main].title or 'job ' .. main))
            return true
        end
    end

    local id, e = ofMate(player:getID(), mate.id, false)
    if id and not sameMate(e, mate, true) then
        tell(player, 'This squadmate no longer matches its character. Check the roster before calling it.')
        return true
    end

    if not id then
        if not R.enlist(player, tostring(mate.slot), true, mate.id) then
            return true
        end

        id, e = ofMate(player:getID(), mate.id, false)
        if not id then
            tell(player, 'Could not confirm the V2 character. Check your roster before trying again.')
            return true
        end
    end

    -- (2026-12-19, the owner's travel-time decisions) never refused for a timer: a first call makes its character
    -- beside you, and a mate that fell travels back (R.call). (2026-12-21, #180) quiet: the squad's own Call
    R.call(player, tostring(id), timed, true)
    return true
end

-- (2026-12-16, plans) the player took this squadmate out (dismissed, released): out of the plan's party 1 too
R.outOfPlan = function(player, id, e)
    local alliance = rawget(xi, 'alliance')
    local form = type(alliance) == 'table' and rawget(alliance, 'form') or nil
    if type(form) == 'table' and type(form.tookOut) == 'function' then
        local ok, err = pcall(form.tookOut, player, id, e.name, e.mn)
        if not ok then
            print(string.format('[recruits] plan: %s', tostring(err)))
        end
    end
end

-- the squad's Dismiss for a mate (squad.lua): true when the mate is enlisted, and its recruit was dismissed instead. Also
-- the game's own waits call it (squad_mount.lua as you get on a mount, squad_town.lua at a town's edge). (2026-12-16,
-- review) why: the caller's reason, 'mount' / 'town' (the game holds it a while: it stays in the plan) or nil / 'player'
-- (the player sent it home: out of the plan's party 1). Without plans the reason changes nothing
R.dismissMate = function(player, mate, why)
    if type(mate) ~= 'table' or not ready() then
        return false
    end

    local id, e = linked(player:getID(), mate, false)
    if not id then
        return false
    end

    R.dismiss(player, tostring(id), nil, why or 'player')
    return true
end

-- the squad's "dismiss all": every enlisted mate of this player that is out goes too. -> how many
R.dismissAllMates = function(player)
    if not ready() then
        return 0
    end

    local st, n = load(), 0
    for _, id in ipairs(R.of(player:getID())) do
        local e = st[id]
        if e and (e.mate or 0) ~= 0 and e.out == 1 then
            R.dismiss(player, tostring(id), nil, 'player')
            n = n + 1
        end
    end

    return n
end

-- For squad chat (squad.lua) and the bots' chat (bots_chat.lua): the squad mates of this player that are with it as
-- recruits now. A mate keeps its personality and its place in the squad's conversation when it is a character.
-- -> their names as the squad knows them, { [the name of the character] = true }
R.matesOut = function(player)
    local names, chars = {}, {}
    if not ready() then
        return names, chars
    end

    local st, list = load(), BotList()
    for _, id in ipairs(R.of(player:getID())) do
        local e = st[id]
        if e and (e.mate or 0) ~= 0 and e.out == 1 and e.built == 1 and list[id] and list[id].online then
            local bot = GetPlayerByID(id)
            if bot and inParty(bot, player) then
                names[#names + 1] = (e.mn or '') ~= '' and e.mn or e.name
                chars[tostring(bot:getName())] = true
            end
        end
    end

    return names, chars
end

-- (2026-12-11, squad chat emotes) the squad's name for a recruit's character (as matesOut names it), or nil
R.mateNameOf = function(botId)
    if not ready() then
        return nil
    end

    local e = load()[botId]
    if e and (e.mate or 0) ~= 0 and e.out == 1 then
        return (e.mn or '') ~= '' and e.mn or e.name
    end

    return nil
end

-----------------------------------
-- (2026-12-23, Discord Hasuko: "V2 ... disregards your hand-written personalities") A squadmate's own lines, said as a
-- Classic one's were (squad.lua xi.squad.mateSpeaks: the launcher's Squad tab > Greetings, else the lines of its voice):
--   'spawn'        its player called it (R.call, timed) and it stands in its player's area: R.greets
--   'death'        it fell in its player's area (noteFall)
--   'weaponskill'  now and then when it uses one (R.wsVoice: a listener on its character)
-- A recruited bot player (no card yet) talks as the bot player it is.
-----------------------------------
R.HELLO_S  = 120              -- seconds after a call in which its arrival still gets its "when called" line
R.WS_VOICE = 'SQUAD_WS_VOICE' -- the listener's name, and the local var that says this character object has it

R.speaks = function(owner, e, event, cache)
    local squad = rawget(xi, 'squad')
    if (e.mate or 0) == 0 or type(squad) ~= 'table' or type(squad.mateSpeaks) ~= 'function' then
        return false
    end

    local row = nil
    if event == 'spawn' then
        local okR, mate = pcall(mateRow, owner:getID(), e.mate, cache)
        row = okR and mate or nil
    end

    local ok, said = pcall(squad.mateSpeaks, owner, (e.mn or '') ~= '' and e.mn or e.name, event, row)
    if not ok then
        print(string.format('[recruits] %s: its line (%s): %s', tostring(e.name), tostring(event), tostring(said)))
    end

    return ok and said == true
end

-- its player called it a moment ago (r.hello: when): once it stands in its player's area it says its line
R.greets = function(bot, owner, e, r, t, cache)
    if not r.hello then
        return false
    end

    if t - r.hello > R.HELLO_S then
        r.hello = nil
        return false
    end

    if bot:isDead() or bot:getZoneID() ~= owner:getZoneID() or onItsWay(bot:getID(), owner) then
        return false -- (not there yet: a fallen one that was called is on its way from its Home Point)
    end

    r.hello = nil
    return R.speaks(owner, e, 'spawn', cache)
end

-- its weapon skill line: the listener is set once per character object (a new one after every change of area and every
-- log in, with its local vars at 0 again)
R.wsVoice = function(bot)
    if bot:getLocalVar(R.WS_VOICE) ~= 0 then
        return false
    end

    bot:setLocalVar(R.WS_VOICE, 1)
    bot:addListener('WEAPONSKILL_USE', R.WS_VOICE, function(body)
        pcall(R.wsSaid, body)
    end)

    return true
end

R.wsSaid = function(body)
    if not ready() then
        return false
    end

    local e = load()[body:getID()]
    if not e or (e.mate or 0) == 0 or e.owner == 0 or e.out ~= 1 or e.off == 1 then
        return false
    end

    local owner = GetPlayerByID(e.owner)
    if owner == nil or owner:getZoneID() ~= body:getZoneID() or not inParty(body, owner) then
        return false
    end

    return R.speaks(owner, e, 'weaponskill')
end

-- (2026-12-13) its card was changed by a preset (squad_presets.lua): the look at its jobs runs now, not up to a minute later
R.lookNow = function(player, mate)
    local id = linked(player:getID(), mate, false)
    if id then
        run[id] = run[id] or {}
        run[id].syncAt = 0
        busy, lastTick = true, 0
    end
end

-- is this mate out as a recruit (called, on its way or with its owner)? For the Squads menu's mate list.
R.mateOut = function(player, mate)
    if type(mate) ~= 'table' then
        return false
    end

    local id, e = linked(player:getID(), mate, false)
    return id ~= nil and e ~= nil and e.out == 1
end

-- (2026-12-13) does this mate come as its character (New) the next time it is called, or is it out as one now? The same
-- rules as R.callMate. squad.lua squadAutoEquip asks: a character cannot wear every pair of pieces a Trust can.
R.comesNew = function(player, mate)
    return type(mate) == 'table'
end

-- The names to try for its character: its own, then with "a", "o" ... (15 letters: the last one replaced). A name a
-- bot player has is never tried. (2026-12-11, Squadmates V2 piece 5: BotCreate never removes an offline bot any more,
-- so a spare character of ours keeps its name too; before, its name was tried and BotCreate removed it.)
-- -> the names, {} (no spare character is replaced)
local function nameChoices(name, list, st, now)
    local taken, free = {}, {}
    for _, row in pairs(list) do
        taken[string.lower(tostring(row.name or ''))] = true
    end

    for key in pairs(taken) do
        free[key] = nil -- (two characters cannot have one name; should they, the name is taken)
    end

    local out, seen = {}, {}
    local function try(candidate)
        local key = string.lower(candidate)
        if not seen[key] and not taken[key] then
            out[#out + 1] = candidate
        end

        seen[key] = true
    end

    try(name)
    for _, letter in ipairs(R.NAME_LETTERS) do
        try(#name >= 15 and (name:sub(1, 14) .. letter) or (name .. letter))
    end

    return out, free
end

-- (2026-12-21, Discord Rambo Commando: a squad mate deleted and made again with the same name was called with an "a")
-- was this player's character deleted? Its row stays under a name no player can have: _<id> (the launcher's delete, and
-- the login server when the name is used again) or Del<id><name> (free_names.py, a new Randomized character). -> true
-- only on that proof: one deleted in the game keeps its own name until somebody takes it, and is not known here before
local function ownerDeleted(ownerId, ownerName)
    if type(GetPlayerIDByName) ~= 'function' or (tonumber(ownerId) or 0) == 0 then
        return false
    end

    for _, name in ipairs({ string.format('_%d', ownerId), string.format('Del%d%s', ownerId, tostring(ownerName or '')):sub(1, 15) }) do
        local ok, id = pcall(GetPlayerIDByName, name)
        if ok and id == ownerId then
            return true
        end
    end

    return false
end

-- (2026-12-23) what the tables themselves say of another player's squad mate's character (bots.cpp BotLeftBehind): 1 its
-- owner was deleted (in the game too: accid 0, the row and its own name stay) or has no row, 2 its owner lives and that
-- squad card is gone (GetSquad cannot say so: no cards and a table that could not be read both come back empty), 0
-- neither. nil: an older map server, or the tables could not be asked: nothing is concluded, as before
local function leftBehind(ownerId, mateId)
    if type(BotLeftBehind) ~= 'function' then
        return nil
    end

    local ok, what = pcall(BotLeftBehind, tonumber(ownerId) or 0, tonumber(mateId) or 0)
    return ok and tonumber(what) or nil
end

-- Count conservatively, but only call bodies with verified links. A failed or empty read
-- cannot release a place or make a deleted card callable. Leave the records intact for
-- explicit release and recovery, including characters that never reach online syncRecord.
R.currentRoster = function(ownerId, list, squad, entries)
    -- A conversion preview must keep its read-only snapshot. A normal load can
    -- import the legacy roster and mark it as migrated.
    entries = entries or load()
    local ids = R.of(ownerId, entries)
    local active, callable = {}, {}
    if #ids == 0 then
        return active, callable
    end

    squad = squad or squadOf(ownerId) or {}
    local cache = { [ownerId] = squad }
    for _, id in ipairs(ids) do
        local e = entries[id]
        local missing, allowed = false, (e.mate or 0) == 0
        if not allowed and next(squad) then
            local mate = mateRow(ownerId, e.mate, cache)
            if mate then
                allowed = sameMate(e, mate, true)
            elseif e.g ~= 1 and e.rec ~= 1 and (e.mate or 0) > 0 then
                if not list then
                    local ok, rows = pcall(BotList)
                    list = ok and type(rows) == 'table' and rows or {}
                end

                -- Use the same single winner as enlistment for competing old profiles.
                local row, restored = list[id], cardAgain(e, cache, entries)
                local chosen = restored and R.servedBefore(ownerId, restored, entries, list, cache)
                if chosen == id then
                    allowed = true
                elseif e.out ~= 1 and type(row) == 'table' and row.online == false then
                    missing = leftBehind(ownerId, e.mate) == 2
                end
            end
        end

        if not missing then
            active[#active + 1] = id
        end

        if allowed then
            callable[#callable + 1] = id
        end
    end

    return active, callable
end

-- Alliance selection uses the same verified links and limit as a call.
-- Keep R.of for release, ownership checks and rename collision detection.
R.callableIds = function(ownerId)
    local roster, callable = R.currentRoster(ownerId)
    return #roster <= R.MAX_OWNED and callable or {}
end

-- Is this a character left over from a squad mate that is no more: its card was deleted, or its owner was? It is never
-- called again, and kept its name from the next squad mate of that name. ownerId: the player whose squad mate wants the
-- name. Never a visitor's (it is found again by its name at the next visit), a recruited bot player's (it is freed when
-- its card goes) or one of another player who is still there and still has its card. A squad that could not be read, or
-- reads as empty, says nothing.
R.leftOver = function(e, ownerId)
    if (e.owner or 0) == 0 or (e.g or 0) == 1 or (e.rec or 0) == 1 then
        return false
    end

    if e.owner ~= ownerId then
        -- (2026-12-23, Discord Blastinrails "Squad Names some gain +a": an Era+ character's squad, then a second character
        -- with the same squad names: every one came with an "a", and deleting the first squad's cards did not give the
        -- names back) another player's, which is also another character of the same player. Until now only a deleted
        -- owner counted, and only on the proof by name, so two kinds held their names for good: the squad of a character
        -- deleted in the game (its row keeps its own name), and a card another living character deleted (its squad was
        -- never looked at). Asked of the tables themselves where this map server can (leftBehind).
        local what = leftBehind(e.owner, e.mate)
        if what == 1 or what == 2 then
            return true
        end

        -- set aside for good (unlink: no squad mate at all, discharged): never called again, whoever its owner is
        if (e.mate or 0) == 0 and e.off == 1 then
            return true
        end

        return ownerDeleted(e.owner, e.on)
    end

    local squad = squadOf(ownerId)
    if not squad or next(squad) == nil then
        return false
    end

    return mateRow(ownerId, e.mate, { [ownerId] = squad }) == nil
end

-- (2026-12-16, the owner: "their squadmates' names should take precedence") who holds a name a squad mate's character
-- wants, among the bot characters -> nil (free) | 'yours' (a character of this player's own squad) | 'squadmate' (another
-- player's squad mate) | 'recruit' (a bot player someone recruited) | 'friend' (a bot friend of a player) | 'bot' (a bot
-- player of the world), 'yourfriend' (a bot friend of this player), 'yourpartner' (dating, engaged or married to this
-- player), the friends' names third for a friend, 'leftover' (R.leftOver: what a deleted squad mate left). A bot player
-- of the world, a bot friend and a leftover give way (R.giveWay); the others keep the name and the squad mate's character takes it
-- with a letter added (nameChoices). A character that is not a bot (a real player) is found only when it is made.
R.nameHolder = function(name, list, st, ownerId, ownerName, owner)
    local key = string.lower(tostring(name or ''))
    for id, row in pairs(list or {}) do
        if string.lower(tostring(row.name or '')) == key then
            local e = st[id]
            local left = e ~= nil and R.leftOver(e, ownerId)
            if left then
                e = nil -- (nobody's squad mate any more; it can still be this player's partner or a friend, below)
            end

            if e and e.owner ~= 0 and e.owner == ownerId then
                return 'yours', id
            elseif e and e.owner ~= 0 and (e.mate or 0) ~= 0 then
                return 'squadmate', id
            elseif e and e.owner ~= 0 then
                return 'recruit', id
            end

            -- (2026-12-16) the player's own romance partner (wedding_romance.lua keeps it on the player by id: [Love]SB<id>)
            local okL, stage = pcall(function()
                return owner:getCharVar(string.format('[Love]SB%d', id))
            end)

            if okL and (tonumber(stage) or 0) >= R.PARTNER_STAGE then
                return 'yourpartner', id
            end

            local okF, F = pcall(require, 'modules/custom/lua/bots_friends')
            if okF and type(F) == 'table' and type(F.friendsOf) == 'function' then
                local okB, friends = pcall(F.friendsOf, id)
                local me = string.lower(tostring(ownerName or ''))
                for _, friendName in ipairs((okB and type(friends) == 'table') and friends or {}) do
                    if me ~= '' and string.lower(tostring(friendName)) == me then
                        return 'yourfriend', id, friends
                    end
                end

                if okB and type(friends) == 'table' and #friends > 0 then
                    return 'friend', id, friends
                end
            end

            return left and 'leftover' or 'bot', id
        end
    end

    return nil
end

R.HOLDER_WORDS = {
    yours = 'another character of your own squad', squadmate = 'another player\'s squad mate', recruit = 'a recruited bot player',
    friend = 'another player\'s bot friend', yourfriend = 'your bot friend', bot = 'a bot player of this world',
    yourpartner = 'your partner', leftover = 'the character of a deleted squad mate',
}
R.PARTNER_STAGE = 3 -- (wedding_romance.lua R.STAGE.DATING: dating, engaged or married)

-- (2026-12-16, the owner: "their squadmates' names should take precedence so their squadmates shouldn't be permanently
-- altered"; for a friend, his decision after the first build: "if someone has a bot friend with the same name as their
-- squadmate it needs to be deconflicted in as elegant of a way as possible") a bot friend and a romance partner give way on
-- purpose, as a bot player of the world does. Only a bot without a squad owner, or one whose squad mate or owner was
-- deleted (R.leftOver), can give its name to a squad mate's new character: it is renamed by the letter rule, and stays the same character (bots_born.lua keeps the
-- name its nature comes from; its story and its chat memory move along; BotRename carries the friend list rows that show
-- its name, in the same step). Its friends and partners are told (R.friendNotice). Every other holder keeps the name.
R.GIVES_WAY = { bot = true, yourfriend = true, friend = true, yourpartner = true, leftover = true }
R.RENAMED_VAR = '[Bot]RenamedAt' -- (on the bot: when it was last renamed; its friends hear of it at their next log in)
R.TOLD_VAR = '[BotF]Told' -- (on a player, + the bot's id: the rename of that friend or partner it was told of; its time)
R.SEQ_VAR = '[Recruit]Renames' -- (server variable: how many bot players gave their name away in this world; 0 = never,
                               -- and a log in then does no rename work, as in v0.4.29. It numbers the record's lines.)
R.RENAMES_PATH = R.RENAMES_PATH or 'modules/custom/lua/bots_renames.txt' -- (one line a rename: time, id, old, new; the
                                                                         -- kit's crowds/bots/bots_chat_ai.py moves the memory)

-- (2026-12-17) a character goes by another name now: the alliance plans, line-ups and live records know their members by
-- it (alliance_plans.lua plans.characterRenamed). Told after every BotRename that went through. ownerId: the player whose
-- squad mate it is (nil: a bot player). card: `old` is its card's name (a new character that got another). Alliances
-- switched off: nothing is loaded, and nothing happens
R.tellPlans = function(id, old, new, ownerId, card)
    local alliance = rawget(xi, 'alliance')
    local plans = type(alliance) == 'table' and rawget(alliance, 'plans') or nil
    if type(plans) ~= 'table' or type(plans.characterRenamed) ~= 'function' then
        return
    end

    local ok, why = pcall(plans.characterRenamed, id, old, new, ownerId, card)
    if not ok then
        print(string.format('[recruits] the alliance plans could not follow %s, now %s: %s', tostring(old), tostring(new), tostring(why)))
    end
end

-- can this bot player give way now? -> true, or false and why (it is in a real player's party; the map server cannot)
R.canGiveWay = function(id, list)
    local row = (list or {})[id]
    if not row then
        return false, 'it is not a bot player'
    end

    if type(BotRename) ~= 'function' or type(BotNameTaken) ~= 'function' then
        return false, 'this map server cannot rename a character'
    end

    local bot = row.online and type(GetPlayerByID) == 'function' and GetPlayerByID(id) or nil
    if bot then
        -- (2026-12-17) its alliance too: in party 2 or 3 of a player's alliance its own party holds bots only, and it would have
        -- been logged out of the fight
        for _, group in ipairs({ 'getParty', 'getAlliance' }) do
            local okP, members = pcall(function()
                return bot[group](bot)
            end)

            for _, member in pairs((okP and type(members) == 'table') and members or {}) do
                local okM, memberId = pcall(function()
                    return member:getID()
                end)

                if okM and memberId ~= id and not BotIsBot(memberId) then
                    return false, string.format('it is in %s\'s %s', tostring(member:getName()), group == 'getParty' and 'party' or 'alliance')
                end
            end
        end
    end

    return true
end

-- (2026-12-17) the names on the squad cards of the players known here: this one, who has squadmates with a character, who has
-- saved alliance plans -> { [lower-case name] = true }. A card may have no character yet, so BotNameTaken does not know its name.
-- Read when a bot player gets a new name, never on a tick
R.cardNames = function(st, ownerId)
    local owners, names = { [ownerId or 0] = true }, {}
    for _, e in pairs(st) do
        owners[e.owner or 0] = true
    end

    local alliance = rawget(xi, 'alliance')
    local plans = type(alliance) == 'table' and rawget(alliance, 'plans') or nil
    local okP, store = false, nil
    if type(plans) == 'table' and type(plans.readStore) == 'function' then
        okP, store = pcall(plans.readStore)
    end

    for _, entry in ipairs(okP and type(store) == 'table' and store.entries or {}) do
        owners[entry.owner] = true
    end

    owners[0] = nil
    for pid in pairs(owners) do
        for _, mate in pairs(squadOf(pid) or {}) do
            names[string.lower(tostring(type(mate) == 'table' and mate.name or ''))] = true
        end
    end

    return names
end

-- the first of the letter rule's names for a bot that gives way that no character has (BotNameTaken: a player's too), that is on
-- no squad card (R.cardNames; ownerId: the player whose squad mate takes its name: the card's character would want it later) and
-- that holds no story or romance rows of a bot long gone (bots_story.lua, wedding_romance.lua) -> the name, or nil
R.freeName = function(old, list, st, ownerId)
    local okS, STORY = pcall(require, 'modules/custom/lua/bots_story')
    local cards = R.cardNames(st, ownerId)
    for _, candidate in ipairs(nameChoices(old, list, st, os.time())) do
        local storied = okS and type(STORY) == 'table' and type(STORY.of) == 'function' and #STORY.of(candidate) > 0
        -- (romance_bots.txt rows of a bot long gone under this name: wedding_romance.lua R.renameBot would mix them)
        for key in pairs((xi.romance and type(xi.romance.botRows) == 'table') and xi.romance.botRows or {}) do
            storied = storied or string.lower(tostring(key):match('^([^|]*)') or '') == string.lower(candidate)
        end

        if not storied and not cards[string.lower(candidate)] and not BotNameTaken(candidate) then
            return candidate
        end
    end

    return nil
end

-- one line of the rename record (time, id, from, to, a number no other line has: the kit marks a line done by it)
-- -> true when it was written
local function recordRename(id, from, to)
    local f = io.open(R.RENAMES_PATH, 'a')
    if not f then
        return false
    end

    local seq = (tonumber(GetServerVariable(R.SEQ_VAR)) or 0) + 1
    SetServerVariable(R.SEQ_VAR, seq)
    f:write(string.format('%d\t%d\t%s\t%s\t%d\n', os.time(), id, from, to, seq))
    f:close()
    return true
end

-- puts back what a give way changed (all of it, or the steps done so far), so nothing is half renamed: its romance rows,
-- its story, a reversed line for the chat memory, its name and friend list rows (BotRename), its birth name, when it was
-- renamed, a released recruit's entry. It logs in again by its own life.
R.undoGiveWay = function(u)
    -- its name first: when it cannot have its old name back, it stays the renamed bot, whole (birth name, story, romance
    -- rows, record, when it was renamed), and its friends and partners hear of it as of any rename. -> false then
    if u.renamed then
        local back, why = BotRename(u.id, u.old)
        if not back then
            if not u.record then
                u.record = recordRename(u.id, u.old, u.new)
            end

            if not u.marked then
                SetCharVar(u.id, R.RENAMED_VAR, os.time())
                u.marked = true
            end

            if u.st and u.st[u.id] then
                u.st[u.id].name = u.new
                save()
            end

            print(string.format('[recruits] the bot player %s could not have its name back (%s): it stays %s, whole', u.old, tostring(why), u.new))
            return false
        end

        SetCharVar(u.id, R.RENAMED_VAR, u.renamedAt or 0)
        R.tellPlans(u.id, u.new, u.old)
    end

    if u.romance and xi.romance and type(xi.romance.renameBot) == 'function' then
        pcall(xi.romance.renameBot, u.new, u.old)
    end

    if u.story then
        local okS, STORY = pcall(require, 'modules/custom/lua/bots_story')
        if okS and type(STORY) == 'table' and type(STORY.rename) == 'function' then
            STORY.rename(u.new, u.old)
        end
    end

    if u.record then
        recordRename(u.id, u.new, u.old)
    end

    if u.keptNow then
        local okBorn, BORN = pcall(require, 'modules/custom/lua/bots_born')
        if okBorn and type(BORN) == 'table' then
            BORN.unpin(u.id)
        end
    end

    if u.st and u.st[u.id] and u.renamed then
        u.st[u.id].name = u.old
        save()
    end

    print(string.format('[recruits] the bot player %s keeps its name after all (the rename to %s was undone)', u.old, u.new))
    return true
end

-- the bot player gives way (ownerId: the player whose squad mate takes its name) -> its new name and what undoes it (R.undoGiveWay), or nil and why (nothing is changed then;
-- the map server's log says why)
R.giveWay = function(id, list, st, ownerId)
    local ok, why = R.canGiveWay(id, list)
    if not ok then
        return nil, why
    end

    local okBorn, BORN = pcall(require, 'modules/custom/lua/bots_born')
    if not okBorn or type(BORN) ~= 'table' then
        return nil, 'bots_born.lua could not be read'
    end

    -- the name it will have, known before it is logged out
    local old = tostring(list[id].name)
    local new = R.freeName(old, list, st, ownerId)
    if not new then
        return nil, 'no free name is left for it'
    end

    -- logged out the way the roster does it (bots_life.lua), so no session holds the old name; it comes back by its life
    if list[id].online then
        local okL, L = pcall(require, 'modules/custom/lua/bots_life')
        if okL and type(L) == 'table' and type(L.logOut) == 'function' then
            L.logOut(id)
        else
            BotLogout(id)
        end
    end

    local u = { id = id, old = old, new = new, st = st }
    local kept, keptNow = BORN.pin(id, old)
    if not kept then
        return nil, 'the name it was born with could not be kept'
    end

    u.keptNow = keptNow
    u.renamedAt = tonumber(GetCharVar(id, R.RENAMED_VAR)) or 0
    local renamed, whyNot = BotRename(id, new)
    if not renamed then
        R.undoGiveWay(u)
        return nil, tostring(whyNot)
    end

    u.renamed = true
    R.tellPlans(id, old, new)
    if not recordRename(id, old, new) then
        if R.undoGiveWay(u) then
            return nil, string.format('%s cannot be written', R.RENAMES_PATH)
        end
    else
        u.record = true
    end

    local okS, STORY = pcall(require, 'modules/custom/lua/bots_story')
    if okS and type(STORY) == 'table' and type(STORY.rename) == 'function' then
        local moved, whyStory = STORY.rename(old, new)
        if not moved and R.undoGiveWay(u) then
            return nil, tostring(whyStory)
        end

        u.story = moved
    end

    if xi.romance and type(xi.romance.renameBot) == 'function' then
        u.romance = pcall(xi.romance.renameBot, old, new)
    end

    if not u.marked then
        SetCharVar(id, R.RENAMED_VAR, os.time())
        u.marked = true
    end

    if st[id] then
        st[id].name = new -- (a released recruit's entry)
        save()
    end

    print(string.format('[recruits] the bot player %s is called %s now: a squad mate\'s character takes its name', old, new))
    return new, u
end

-- What happens to each of this player's squad mates when it comes as New: lines for the player. -> how many squad mates,
-- and { { mate = its name, holder = R.nameHolder's word, as = the name its character gets } } for each name clash
R.conversionCheck = function(player, quiet)
    local squad = type(GetSquad) == 'function' and squadOf(player:getID()) or nil
    if not squad then
        if not quiet then
            tell(player, 'Your squad could not be read.')
        end

        return 0, {}
    end

    local st = load(true)
    if not st or not ready() then
        if not quiet then
            tell(player, 'Could not check V2 character ownership. Please try again later.')
        end

        return 0, {}
    end

    local list = BotList()
    local ownerId, guest = player:getID(), isGuest(player)
    local mine, n, would, clashes = #R.currentRoster(ownerId, list, squad, st), 0, 0, {}
    local cache = { [ownerId] = squad }

    local lines = {}
    for _, mate in pairs(squad) do
        if type(mate) == 'table' and mate.id then
            n = n + 1
            local name = tostring(mate.name)
            local text
            local linkedId, le = ofMate(ownerId, mate.id, true, st)
            -- A backup can renumber every card. Use the same previous character
            -- as enlistment, without changing its saved link during the check.
            local restored
            if not linkedId and not guest then
                local _, previous = R.servedBefore(ownerId, mate, st, list, cache)
                restored = previous
            end

            if linkedId and not sameMate(le, mate, true) then
                text = 'needs review because the saved character does not match this card'
            elseif linkedId and not list[linkedId] then
                text = 'needs review because the linked character is missing'
            elseif linkedId and le.off ~= 1 then
                text = 'has its character already'
                -- (2026-12-16) one that got a letter takes its own name back at its next log in (R.nameBack)
                local back = R.worldBodies() == 'new' and (le.rec or 0) ~= 1 and R.letteredFrom(le.name, le.mn) or nil
                if back then
                    local holder, holderId = R.nameHolder(back, list, st, player:getID(), player:getName(), player)
                    local okGive, whyNot = true, nil
                    if R.GIVES_WAY[holder] then
                        okGive, whyNot = R.canGiveWay(holderId, list)
                    elseif holder then
                        okGive, whyNot = false, string.format('the name is held by %s', R.HOLDER_WORDS[holder] or holder)
                    end

                    if okGive then
                        text = string.format('has its character, called %s: it takes its own name %s the next time it logs in', tostring(le.name), back)
                    else
                        text = string.format('has its character, called %s: it keeps that name for now (%s); it takes %s at a later log in once it can',
                            tostring(le.name), tostring(whyNot), back)
                    end
                end
            elseif restored and restored.off ~= 1 and mine <= R.MAX_OWNED then
                text = 'keeps its previous character when called'
            elseif mine + would >= R.MAX_OWNED then
                text = string.format('would stay as it is: you would have more than %d characters in your squad', R.MAX_OWNED)
            elseif restored then
                would = would + 1
                text = 'returns to its previous character when called'
            else
                would = would + 1
                local notes = {}
                local wanted = name:gsub('^%l', string.upper)
                local keptId = linkedId
                if not string.match(name, '^%a%a%a+$') or #name > 15 then
                    notes[#notes + 1] = 'its name is not one a character can have: it stays as it is'
                elseif not (keptId and list[keptId]) then
                    local holder, holderId, friends = R.nameHolder(wanted, list, st, player:getID(), player:getName(), player)
                    local gives, whyNot, botAs = false, nil, nil
                    if R.GIVES_WAY[holder] and R.worldBodies() == 'new' then
                        gives, whyNot = R.canGiveWay(holderId, list)
                        botAs = gives and R.freeName(tostring(list[holderId].name), list, st, player:getID()) or nil
                        if gives and not botAs then
                            gives, whyNot = false, 'no free name is left for it'
                        end
                    end

                    if gives then
                        local botName = tostring(list[holderId].name)
                        clashes[#clashes + 1] = { mate = name, holder = holder, as = wanted, bot = botName, botAs = botAs }
                        if holder == 'yourfriend' then
                            notes[#notes + 1] = string.format('it keeps its name; your friend %s will go by %s from then on (same friend, same memories)', botName, botAs)
                        elseif holder == 'yourpartner' then
                            notes[#notes + 1] = string.format('it keeps its name; your partner %s will go by %s from then on (same partner, same memories)', botName, botAs)
                        elseif holder == 'friend' then
                            notes[#notes + 1] = string.format('%s keeps its name; the bot player %s, a friend of %s, becomes %s (its friends are told)', wanted, botName,
                                table.concat(friends or {}, ', '), botAs)
                        elseif holder == 'leftover' then
                            notes[#notes + 1] = string.format('%s keeps its name; the character of the deleted squad mate becomes %s', wanted, botAs)
                        else
                            notes[#notes + 1] = string.format('%s keeps its name; the bot player %s becomes %s', wanted, botName, botAs)
                        end
                    elseif holder then
                        local as = nameChoices(wanted, list, st, os.time())[1] or '?'
                        clashes[#clashes + 1] = { mate = name, holder = holder, as = as, why = whyNot }
                        notes[#notes + 1] = string.format('the name %s is held by %s%s: its character will be called %s, the card keeps %s',
                            wanted, R.HOLDER_WORDS[holder] or holder, whyNot and string.format(' (%s)', whyNot) or '', as, name)
                    end
                end

                if (tonumber(mate.race) or 0) == 0 then
                    notes[#notes + 1] = 'it has a story character\'s look: as a character it is a Hume'
                end

                if onVenture(player, mate) then
                    notes[#notes + 1] = 'it is on a venture: it gets its character when it is back and called'
                end

                text = 'gets its character the first time you call it' .. (#notes > 0 and (' (' .. table.concat(notes, '; ') .. ')') or '')
            end

            lines[#lines + 1] = string.format('%s: %s.', name, text)
        end
    end

    if not quiet then
        for _, line in ipairs(lines) do
            tell(player, line)
        end

        tell(player, string.format('%d squad mate%s. Your squad uses V2.', n, n == 1 and '' or 's'))
    end

    return n, clashes, true
end

-- (2026-12-15, Discord Munro; Hurami: yes) A squad mate renamed with !squad rename: its body's character takes the new
-- name too, the next time it logs in (only a logged-out character can be renamed). The same name rule as a new body:
-- the name, else with "a", "o" ... added. A body whose name already is one of those forms is left as it is.
-- -> true when it was renamed
R.followRename = function(id, e, list)
    if (e.mn or '') == '' or type(BotRename) ~= 'function' then
        return false
    end

    local wanted = tostring(e.mn):gsub('^%l', string.upper)
    local forms = { wanted }
    for _, letter in ipairs(R.NAME_LETTERS) do
        forms[#forms + 1] = #wanted >= 15 and (wanted:sub(1, 14) .. letter) or (wanted .. letter)
    end

    local current = string.lower(tostring(e.name or ''))
    for _, form in ipairs(forms) do
        if string.lower(form) == current then
            return false
        end
    end

    local taken = {}
    for otherId, row in pairs(list or {}) do
        if otherId ~= id then
            taken[string.lower(tostring(row.name or ''))] = true
        end
    end

    for _, form in ipairs(forms) do
        if not taken[string.lower(form)] then
            local ok, why = BotRename(id, form)
            if ok then
                print(string.format('[recruits] %s is now called %s (its squad mate was renamed)', tostring(e.name), form))
                local old = e.name
                e.name = form
                save()
                R.tellPlans(id, old, form, e.owner)
                return true
            elseif why ~= 'that name is taken' then
                print(string.format('[recruits] %s could not take the name %s: %s', tostring(e.name), form, tostring(why)))
                return false
            end
        end
    end

    return false
end

-- (2026-12-16, players: their squad mates' names got "a"s attached) the name a squad mate's character should have when
-- it carries the letter rule's letter (made under v0.4.27 to v0.4.29: "Miraa" or "Mirao" for its squad mate Mira; a
-- 15-letter name with its last letter replaced). Only against the squad mate's name: a squad mate renamed "Mikaa" on
-- purpose, whose character is "Mikaa", has its own name. -> the plain name, or nil
R.letteredFrom = function(name, mateName)
    local wanted = tostring(mateName or ''):gsub('^%l', string.upper)
    local current = string.lower(tostring(name or ''))
    if not string.match(wanted, '^%a%a%a+$') or #wanted > 15 or current == string.lower(wanted) then
        return nil
    end

    for _, letter in ipairs(R.NAME_LETTERS) do
        local form = #wanted >= 15 and string.format('%s%s', wanted:sub(1, 14), letter) or string.format('%s%s', wanted, letter)
        if string.lower(form) == current then
            return wanted
        end
    end

    return nil
end

-- not now: the map server's log says why, once per character and reason while the server runs (it is tried again at
-- the character's next log in) -> false
local function nameLater(r, from, wanted, why)
    if r and r.nameWhy ~= why then
        r.nameWhy = why
        print(string.format('[recruits] %s keeps its name for now, not %s: %s', tostring(from), tostring(wanted), tostring(why)))
    end

    return false
end

-- A character that got a letter can recover its card name just before login, like R.followRename (only a
-- logged-out character can be renamed, so one that is out and playing is never renamed under its player). The name free:
-- it takes it. Held by a bot player that gives way (R.GIVES_WAY, R.canGiveWay): the bot gives way as for a new character
-- (R.giveWay: its record, its friends and partners told), then the character takes the name; should that fail, the bot's
-- rename is undone (R.undoGiveWay). Held by anyone else, or the bot cannot give way now: nothing changes, and it is tried
-- again at the next log in. A character with its plain name costs one comparison. -> true when it was renamed
R.nameBack = function(id, e, owner, r, cache)
    if R.worldBodies() ~= 'new' or type(BotRename) ~= 'function' or (e.rec or 0) == 1 then
        return false
    end

    local wanted = R.letteredFrom(e.name, e.mn)
    if not wanted then
        return false
    end

    -- its card as it is now (a squad mate renamed since is R.followRename's work, at its next call)
    local mate = mateRow(e.owner, e.mate, cache)
    if not mate or plainName(mate.name) ~= e.mn then
        return false
    end

    local list, st, old = BotList(), load(), tostring(e.name)
    local holder, holderId = R.nameHolder(wanted, list, st, e.owner, owner:getName(), owner)
    local gaveFrom, gaveTo, undo = nil, nil, nil
    if R.GIVES_WAY[holder] then
        gaveFrom = tostring(list[holderId].name)
        gaveTo, undo = R.giveWay(holderId, list, st, e.owner)
        if not gaveTo then
            return nameLater(r, old, wanted, string.format('the bot player %s cannot give way now (%s)', gaveFrom, tostring(undo)))
        end
    elseif holder then
        return nameLater(r, old, wanted, string.format('the name is held by %s', R.HOLDER_WORDS[holder] or holder))
    end

    local ok, why = BotRename(id, wanted)
    if not ok then
        -- nothing half renamed: the bot has its name back (or, when even that fails, it stays renamed whole and its
        -- friends hear of it as of any rename; the name is then free at the next try)
        if undo then
            R.undoGiveWay(undo)
        end

        return nameLater(r, old, wanted, tostring(why))
    end

    e.name = wanted
    if r then
        r.nameWhy = nil
    end

    save()
    R.tellPlans(id, old, wanted, e.owner)
    print(string.format('[recruits] %s has its own name again: %s', old, wanted))
    local words = { yourpartner = 'partner', yourfriend = 'friend' }
    if not gaveTo then
        tell(owner, string.format('%s has its own name again (it was %s).', wanted, old))
    elseif words[holder] then
        tell(owner, string.format('%s has its own name again (it was %s). Your %s %s goes by %s now (same %s, same memories).',
            wanted, old, words[holder], gaveFrom, gaveTo, words[holder]))
        owner:setCharVar(string.format('%s%d', R.TOLD_VAR, holderId), tonumber(GetCharVar(holderId, R.RENAMED_VAR)) or os.time())
    elseif holder == 'leftover' then
        tell(owner, string.format('%s has its own name again (it was %s). The character of the deleted squad mate goes by %s now.', wanted, old, gaveTo))
    else
        tell(owner, string.format('%s has its own name again (it was %s). The bot player %s goes by %s now.', wanted, old, gaveFrom, gaveTo))
    end

    return true
end

-- quiet (2026-12-21): the squad's own Call enlists (R.callMate): "enlisted and on the way" goes to the log only, unless
-- its character had to take another name (that the player must know)
R.enlist = function(player, word, quiet, expectedMate)
    if not canEnlist(player) then
        return false
    end

    if type(GetSquad) ~= 'function' or type(SetSquadJob) ~= 'function' or not ready() then
        tell(player, 'This server cannot enlist squad mates (the squad or the bot module is not built).')
        return false
    end

    local pid = player:getID()
    local squad = squadOf(pid)
    local key, mate = string.lower(tostring(word or '')), nil
    for _, one in pairs(squad or {}) do
        if type(one) == 'table' and (tostring(one.slot) == key or string.lower(tostring(one.name)) == key) then
            mate = mate or one
        end
    end

    if key == '' or not mate then
        tell(player, 'Usage: !recruit enlist <slot|Name>  (one of your squad mates: !squad lists them)')
        return false
    end

    local previousId, previous = ofMate(pid, mate.id, true)
    if (expectedMate and expectedMate ~= mate.id) or (previousId and not sameMate(previous, mate, true)) then
        tell(player, 'This squad card has changed. Check your roster before calling it.')
        return false
    end

    if previousId and previous.off ~= 1 then
        tell(player, string.format('%s is enlisted already.', mate.name))
        return false
    end

    if not canArrive(player) then
        tell(player, 'A squad mate cannot be enlisted inside a Mog House.')
        return false
    end

    local closed = arenaClosed(player)
    if closed then
        tell(player, string.format('Nobody can come to you now: %s.', closed))
        return false
    end

    -- not while it is out as a squad mate, and not while it is away on a venture
    local okP, party = pcall(function()
        return player:getPartyWithTrusts()
    end)

    for _, member in pairs((okP and type(party) == 'table') and party or {}) do
        local okV, squadId = pcall(function()
            return member:getLocalVar('SQUAD_ID')
        end)

        if okV and squadId == mate.id and member:getID() ~= pid then
            tell(player, string.format('Dismiss %s first (!squad dismiss), then enlist it.', mate.name))
            return false
        end
    end

    if type(xi.squad) == 'table' and type(xi.squad.ventures) == 'table' and type(xi.squad.ventures.away) == 'function' then
        local okA, away = pcall(xi.squad.ventures.away, player, mate)
        if not okA or away then
            tell(player, okA and tostring(away) or 'Could not check the venture. Try again later.')
            return false
        end
    end

    local st, now, guest = load(), os.time(), isGuest(player)
    local ownerName, mateName = plainName(player:getName()), plainName(mate.name)
    -- enlisted before: its kept character serves again (and is built again from the row as it is now)
    local keptId, kept = previousId, previous
    if not keptId and not guest then
        -- (2026-12-24, Discord Hasuko) no character for this card, but one of yours was made for a mate of its name and
        -- look and has no card any more: the squad was put back from a backup (R.servedBefore). It serves again; no
        -- second character is made and no name changes. The squad as it was just read, so one read decides both.
        keptId, kept = R.servedBefore(pid, mate, st, BotList(), { [pid] = squad })
    end

    -- (a character of yours that serves again without having been set aside is one of your squadmates already)
    local counted = keptId ~= nil and kept.owner == pid and kept.off ~= 1
    local count = #R.currentRoster(pid, nil, squad)
    if count > R.MAX_OWNED then
        tell(player, 'Could not verify your recruit limit. Check the roster before enlisting again.')
        return false
    end

    if not counted and count >= R.MAX_OWNED then
        tell(player, string.format(plansOn(player) and 'You have %d recruited squadmates, which is the most one adventurer may have. Release one first.' or 'You have %d recruits, which is the most one adventurer may have. Release one first.', R.MAX_OWNED))
        return false
    end

    if not keptId and guest then
        -- A visitor: this visit gave it and its squad new numbers. The character made for this mate on an earlier
        -- visit is found by the two names and serves again (the newest, should there be several). Never one whose
        -- owner is in the world now, and never one that is online.
        local list = BotList()
        for oldId, old in pairs(st) do
            if old.g == 1 and old.owner ~= 0 and old.on == ownerName and old.mn == mateName and list[oldId] and
                not list[oldId].online and (old.owner == pid or GetPlayerByID(old.owner) == nil) and
                (keptId == nil or (old.at or 0) > (kept.at or 0)) then
                keptId, kept = oldId, old
            end
        end
    end

    if keptId and BotList()[keptId] then
        -- Stage changes on a copy. Even a returning visitor keeps the old IDs until the write succeeds.
        local original = kept
        kept = {}
        for key, value in pairs(original) do
            kept[key] = value
        end

        kept.owner, kept.mate = pid, mate.id
        kept.off, kept.out, kept.built, kept.at, kept.snap = 0, 1, 0, now, snapshot(mate)
        kept.strip = 0 -- (2026-12-11: serving again; its kit puts right what it carries, squad_recruit_kit.lua K.outfit)
        kept.give = 0  -- (2026-12-11, recruits' bags: what it still carries of its owner's serves it again)
        kept.g, kept.seen, kept.on, kept.mn, kept.lk = guest and 1 or 0, now, ownerName, mateName, lookOf(mate)
        st[keptId] = kept
        if not save() then
            st[keptId] = original
            tell(player, 'Could not save squad ownership. The call was canceled. Please try again later.')
            return false
        end

        run[keptId] = { tries = 0 }
        busy, lastTick = true, 0
        local sayAgain = quiet and routine or tell
        sayAgain(player, string.format('%s is enlisted again and on the way.', kept.name))
        return true
    elseif keptId then
        tell(player, 'The saved V2 character is missing. Keep the card and ask for help restoring the link.')
        return false
    end

    -- Refuse an older map binary before giving away a name. BotCreate alone cannot commit ownership.
    if type(BotCreateSquad) ~= 'function' then
        tell(player, 'V2 needs an updated map server to create this character. Your squad card is unchanged.')
        return false
    end

    local zone = player:getZoneID()
    local x, y, z = nil, nil, nil
    if xi.v2 ~= nil and xi.v2.pace ~= nil and type(xi.v2.pace.beside) == 'function' then
        x, y, z = xi.v2.pace.beside(0, player) -- (its character does not exist yet: a free place beside you, pace.lua)
    else
        local pos = player:getPos() -- (without pace.lua: beside you, as before it)
        x, y, z = pos.x + 1, pos.y, pos.z + 1
    end
    local race = (tonumber(mate.race) or 0) > 0 and mate.race or 1 -- (race 0 is drawn as race 1 for a squad mate too)
    local id, name, why = 0, nil, 'every name was taken'
    -- (2026-12-14, the owner's mate "test" came as a Trust each time) a character's name starts with a capital (bots.cpp
    -- validName), a squad mate's need not: "test" was refused. Its character is "Test"; the mate keeps its own name.
    local wanted = tostring(mate.name):gsub('^%l', string.upper)
    local holder, holderId = R.nameHolder(wanted, BotList(), st, pid, player:getName(), player)

    local gaveWay, gaveFrom, notGiven, gaveKind, undo = nil, nil, nil, holder, nil
    if R.GIVES_WAY[holder] then
        gaveFrom = tostring(BotList()[holderId].name)
        gaveWay, undo = R.giveWay(holderId, BotList(), st, pid)
        notGiven = not gaveWay and undo or nil
        if gaveWay then
            holder = nil
        else
            undo = nil
            print(string.format('[recruits] the bot player %s keeps its name (%s): %s gets a letter added', gaveFrom, tostring(notGiven), wanted))
        end
    end

    local entry = { owner = pid, at = now, out = 1, mj = tonumber(mate.mjob) or 0,
        ml = (rowLevel(mate, mate.mjob)), sj = tonumber(mate.sjob) or 0, sl = 0, ws = {},
        mate = mate.id, built = 0, off = 0, snap = snapshot(mate),
        g = guest and 1 or 0, seen = now, on = ownerName, mn = mateName, lk = lookOf(mate) }
    local names = nameChoices(wanted, BotList(), st, now)
    for _, candidate in ipairs(names) do
        entry.name = candidate
        local ok, newId, message, recovery = pcall(BotCreateSquad, candidate, race, tonumber(mate.face) or 0,
            tonumber(mate.mjob) or 1, tonumber(mate.nation) or 0, zone, x, y, z, rowOf(entry))
        if not ok or recovery == 'uncertain' then
            -- Do not undo a rename or overwrite a possible commit with a stale full-table save.
            R.forgetState()
            tell(player, 'Could not verify V2 ownership. Restart the map server and check the roster before trying again.')
            return false
        end

        if (tonumber(newId) or 0) > 0 then
            id, name = newId, candidate
            break
        end

        if recovery == 'reload' then
            R.forgetState()
        end

        why = tostring(message)
        if why ~= 'that name is taken' then
            break
        end
    end

    -- its character did not get the name after all, or could not be made: the bot that gave way has its name back (or,
    -- when even that fails, it stays renamed and is told of below as any rename)
    if undo and (id == 0 or name ~= wanted) and R.undoGiveWay(undo) then
        gaveWay, undo = nil, nil
    end

    if id == 0 then
        if gaveWay then
            R.tellGaveWay(player, gaveKind, wanted, gaveFrom, gaveWay, holderId)
        end

        tell(player, string.format('%s could not be enlisted: %s.', mate.name, why))
        return false
    end

    -- The native transaction committed both rows. The scheduler can now use the link.
    st[id] = entry
    run[id] = { tries = 0, byHand = true }
    R.tellPlans(id, mate.name, name, pid, true) -- (lined up under its card's name until now)
    busy, lastTick = true, 0
    -- (2026-12-21) quiet: told only when its character had to take another name
    local say = (quiet and name == wanted) and routine or tell
    say(player, string.format('%s is enlisted%s and on the way.',
        mate.name, name ~= wanted and string.format(' (as %s: the name %s is taken%s%s; its card keeps %s)', name, wanted,
            holder and string.format(' by %s', R.HOLDER_WORDS[holder] or holder) or '',
            notGiven and string.format(', and it could not give way now: %s', tostring(notGiven)) or '', tostring(mate.name)) or '', name))
    if gaveWay then
        R.tellGaveWay(player, gaveKind, wanted, gaveFrom, gaveWay, holderId)
    end

    return true
end

-- (2026-12-16) the player whose squad mate took the name is told of the bot that gave way, once: a friend or partner as
-- a courtesy (marked for that bot only, so its rename is not told again at the next log in)
R.tellGaveWay = function(player, kind, wanted, from, to, botId)
    local words = { yourpartner = 'partner', yourfriend = 'friend' }
    if words[kind] then
        tell(player, string.format('Your squad mate %s keeps its name. Your %s %s goes by %s from now on (same %s, same memories).',
            wanted, words[kind], from, to, words[kind]))
        if botId then
            player:setCharVar(string.format('%s%d', R.TOLD_VAR, botId), tonumber(GetCharVar(botId, R.RENAMED_VAR)) or os.time())
        end
    elseif kind == 'leftover' then
        tell(player, string.format('%s keeps its name: the character of the deleted squad mate is called %s now.', wanted, to))
    else
        tell(player, string.format('%s keeps its name: the bot player %s is called %s now.', wanted, from, to))
    end
end

-- 0 away, 1 with you, 2 on its way, 3 not in this world any more
local function status(player, id, e, list)
    local row = list[id]
    if not row then
        return 3
    end

    local bot = row.online and GetPlayerByID(id) or nil
    if bot then
        pcall(remember, bot, e)
        if inParty(bot, player) then
            return 1
        end
    end

    return e.out == 1 and 2 or 0
end

R.STATUS_WORDS = { [0] = 'away', [1] = 'with you', [2] = 'on its way', [3] = 'not in this world any more' }

R.list = function(player)
    local st, list = load(), ready() and BotList() or {}
    local ids = R.currentRoster(player:getID(), list)
    if #ids == 0 then
        tell(player, plansOn(player) and 'You have no recruited squadmates. A bot player in your party, or a bot friend, becomes one with !recruit add <Name>.' or 'You have no recruits. A bot player in your party becomes one with !recruit add <Name>.')
        return
    end

    local plans = plansOn(player)
    for _, id in ipairs(ids) do
        local e = st[id]
        local s = status(player, id, e, list)
        -- (2026-12-16, plans path) a recruited bot player is not called an enlisted squad mate
        local enlisted = (e.mate or 0) ~= 0 and not (plans and (e.rec or 0) == 1)
        tell(player, string.format('%s %s%d%s: %s%s', e.name, jobName(e.mj), e.ml,
            e.sj ~= 0 and string.format('/%s%d', jobName(e.sj), e.sl) or '', R.STATUS_WORDS[s],
            enlisted and ' (an enlisted squad mate)' or ''))
    end

    tell(player, string.format('%d of %d. !recruit call | dismiss | release <Name>', #ids, R.MAX_OWNED))
end

-- the Squads menu's lines: squadpanel:rec|<id>|<name>|<JOB>|<level>|<SUB or ->|<sub level>|<status 0-3>, then
-- squadpanel:recend|<how many>|<the most allowed>
-- (2026-12-11, Squadmates V2; servermenu 1.71, cap3 recrow) and for a recruit with a squad card:
-- squadpanel:recslot|<id>|<slot>|<r: a recruited bot player | e: an enlisted squad mate> (an older menu ignores it)
R.panel = function(player)
    -- (2026-12-13) in an answer to !squad panel the lines go the way of its other lines (squad_panel_diff.lua)
    local function say(line)
        local take = xi.squad ~= nil and xi.squad.panelTake or nil
        if not (type(take) == 'function' and take(player, line)) then
            player:printToPlayer(line)
        end
    end

    local st, list = load(), ready() and BotList() or {}
    local squad = squadOf(player:getID()) or {}
    local ids = R.currentRoster(player:getID(), list, squad)
    local slots = {}
    for _, mate in pairs(squad) do
        if type(mate) == 'table' and mate.id then
            slots[mate.id] = mate.slot
        end
    end

    for _, id in ipairs(ids) do
        local e = st[id]
        local s = status(player, id, e, list)
        say(string.format('squadpanel:rec|%d|%s|%s|%d|%s|%d|%d', id, e.name, jobName(e.mj), e.ml,
            e.sj ~= 0 and jobName(e.sj) or '-', e.sl, s))
        local slot = (e.mate or 0) ~= 0 and slots[e.mate] or nil
        if slot then
            say(string.format('squadpanel:recslot|%d|%d|%s', id, slot, (e.rec or 0) == 1 and 'r' or 'e'))
        end
    end

    -- (Squadmates V2 step 5) the world's perks: squadpanel:recperks|<comforts | normal | mixed>|<the perks that are on,
    -- comma separated, or ->  (sent before recend; an older menu ignores it). (2026-12-14) without the two that have a
    -- choice of their own (Squad gear, Monsters notice squad mates): a game chat line holds at most 150 bytes
    local perks = R.perksLine()
    local names = {}
    for _, row in ipairs(perks.list) do
        if row.on and row.name ~= 'sharedGear' and row.name ~= 'unseen' then
            names[#names + 1] = row.name
        end
    end

    say(string.format('squadpanel:recperks|%s|%s', perks.preset, #names > 0 and table.concat(names, ',') or '-'):sub(1, 150))
    say(string.format('squadpanel:recend|%d|%d', #ids, R.MAX_OWNED))
end

-- the world's perks for the menu and !recruit perks: { preset = 'comforts' | 'normal' | 'mixed', on = 'a,b' | '-',
-- list = { { name, on, own } } in the order of the design's table }
R.PERK_ORDER = { 'supplies', 'sharedGear', 'spells', 'maxSkills', 'keepLevel', 'fastRest', 'noShare',
    'ownerMerits', 'ownerProgress', 'jobAnywhere', 'levelLimit', 'noAfflictor', 'unseen' }
R.perksLine = function()
    local M = member()
    local base = (type(M) == 'table' and type(M.preset) == 'function') and M.preset() or 'comforts'
    local on, list, mixed = {}, {}, base == 'chosen'
    for _, name in ipairs(R.PERK_ORDER) do
        local yes = perkWorld(name)
        local own = (type(M) == 'table' and type(M.override) == 'function') and M.override(name) or nil
        mixed = mixed or own ~= nil
        list[#list + 1] = { name = name, on = yes, own = own }
        if yes then
            on[#on + 1] = name
        end
    end

    return { preset = mixed and 'mixed' or base, base = base, on = #on > 0 and table.concat(on, ',') or '-', list = list }
end

-- (GM) one perk apart from the preset: 'on' | 'off' | 'preset'
R.setPerk = function(name, want)
    local M = member()
    local known = type(M) == 'table' and ((M.PERKS or {})[name] or (M.WAIVERS or {})[name])
    if not known or type(M.setOverride) ~= 'function' then
        return false
    end

    return M.setOverride(name, want)
end

-----------------------------------
-- a recruit does not live a bot's own life: no head start, no "what it did while you were away" (bots_growth.lua)
-----------------------------------
R.wrapGrowth = function()
    local ok, G = pcall(require, 'modules/custom/lua/bots_growth')
    if not ok or type(G) ~= 'table' or G.recruitsWrapped then
        return
    end

    G.recruitsWrapped = true
    for _, name in ipairs({ 'headStart', 'catchUp', 'seen' }) do
        local before = G[name]
        if type(before) == 'function' then
            G[name] = function(bot, ...)
                local okId, id = pcall(function()
                    return bot:getID()
                end)

                if okId and xi.recruits.isRecruit(id) then
                    return
                end

                return before(bot, ...)
            end
        end
    end
end

pcall(R.wrapGrowth)

-----------------------------------
-- One notice for a Classic roster. The preview never enlists, releases or relinks a mate.
-----------------------------------
R.NOTICE_VAR = 'SQUAD_BODIES_TOLD'

R.bodiesNotice = function(player)
    local told = bodyVarOf(player, R.NOTICE_VAR)
    if told == 2 or R.eraOnly(player) then
        return false
    end

    local choice = bodyVarOf(player, R.BODY_VAR)
    if told == 0 and (choice == 2 or (choice == 0 and hasRecruits(player:getID()))) then
        player:setCharVar(R.NOTICE_VAR, 2)
        return false
    end

    local n, clashes, checked = R.conversionCheck(player, true)
    if checked then
        player:setCharVar(R.NOTICE_VAR, 2)
    end

    if n == 0 then
        return false
    end

    tell(player, 'Squadmates now use V2. Call each squadmate as usual. The first call creates a character if needed and keeps the original card, jobs and settings.')
    for _, c in ipairs(clashes) do
        if c.bot and c.holder == 'yourfriend' then
            tell(player, string.format('Your squad mate %s keeps its name. Your friend %s will go by %s once %s gets its character (same friend, same memories).', c.mate, c.bot, c.botAs, c.mate))
        elseif c.bot and c.holder == 'yourpartner' then
            tell(player, string.format('Your squad mate %s keeps its name. Your partner %s will go by %s once %s gets its character (same partner, same memories).', c.mate, c.bot, c.botAs, c.mate))
        elseif c.bot and c.holder == 'leftover' then
            tell(player, string.format('%s keeps its name: the character of the deleted squad mate will be called %s when %s gets its character.', c.mate, c.botAs, c.mate))
        elseif c.bot then
            tell(player, string.format('%s keeps its name: the bot player %s will be called %s when %s gets its character.', c.mate, c.bot, c.botAs, c.mate))
        else
            tell(player, string.format('%s: the name is held by %s, so its character will be called %s (its card keeps %s).',
                c.mate, R.HOLDER_WORDS[c.holder] or c.holder, c.as, c.mate))
        end
    end

    tell(player, '!recruit conversion check previews your roster and any name conflicts.')
    return true
end

-- (2026-12-16) a bot friend or romance partner of this player that gave its name to a squad mate's character since the
-- player was last told: one line each, as a courtesy. -> how many lines
R.friendNotice = function(player)
    if type(GetCharVar) ~= 'function' then
        return 0
    end

    -- its partners (wedding_romance.lua: [Love]SB<id> on the player, dating or more), then its friends
    local ids, kinds = {}, {}
    local okV, loves = pcall(function()
        return player:getCharVarsWithPrefix('[Love]SB')
    end)

    for key, stage in pairs((okV and type(loves) == 'table') and loves or {}) do
        local id = tonumber(string.match(tostring(key), '^%[Love%]SB(%d+)$'))
        if id and (tonumber(stage) or 0) >= R.PARTNER_STAGE and not kinds[id] then
            ids[#ids + 1], kinds[id] = id, 'partner'
        end
    end

    local okF, F = pcall(require, 'modules/custom/lua/bots_friends')
    if okF and type(F) == 'table' and type(F.botsOf) == 'function' then
        for _, id in ipairs(F.botsOf(player:getName())) do
            if not kinds[id] then
                ids[#ids + 1], kinds[id] = id, 'friend'
            end
        end
    end

    table.sort(ids)
    local n, list = 0, BotList()
    local okBorn, BORN = pcall(require, 'modules/custom/lua/bots_born')
    for _, id in ipairs(ids) do
        local at = tonumber(GetCharVar(id, R.RENAMED_VAR)) or 0
        local seenVar = string.format('%s%d', R.TOLD_VAR, id)
        if at > bodyVarOf(player, seenVar) and list[id] then
            player:setCharVar(seenVar, at)
            local born = okBorn and BORN.unpack(GetCharVar(id, BORN.VARS[1]), GetCharVar(id, BORN.VARS[2]), GetCharVar(id, BORN.VARS[3])) or ''
            tell(player, string.format('Your %s %s goes by %s now: a squad mate in this world has the name (same %s, same memories).',
                kinds[id], born ~= '' and born or 'a bot player', tostring(list[id].name), kinds[id]))
            n = n + 1
        end
    end

    return n
end

-- Kept for consumers of the old login hook. A stale Classic toggle cannot dismiss a V2 party.
R.stayHome = function(player)
    return 0
end

-- Resolve the saved card order once per login. Body IDs and card slots are independent.
R.loginOrder = function(player)
    local owner, returning = player:getID(), {}
    for id, e in pairs(load()) do
        if e.owner == owner then
            if run[id] then
                run[id].loginRank = nil
            end

            if e.out == 1 and e.off ~= 1 and (e.mate or 0) ~= 0 then
                returning[e.mate] = id
            end
        end
    end

    if next(returning) and xi.squad and xi.squad.orderedSquad and type(GetSquad) == 'function' then
        local ok, cards = pcall(GetSquad, owner)
        if not ok or type(cards) ~= 'table' then
            return
        end

        for rank, card in ipairs(xi.squad.orderedSquad(player, cards)) do
            local id = returning[card.id]
            if id then
                run[id] = run[id] or {}
                run[id].loginRank = rank
            end
        end
    end
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    local renames = type(GetServerVariable) == 'function' and (tonumber(GetServerVariable(R.SEQ_VAR)) or 0) or 0
    if zoning or (type(BotIsBot) == 'function' and BotIsBot(player:getID())) then
        return result
    end

    R.loginOrder(player)
    player:timer(6000, function(playerArg)
        pcall(R.bodiesNotice, playerArg)

        if renames > 0 then
            pcall(R.friendNotice, playerArg)
        end
    end)

    return result
end)

-----------------------------------
-- !recruit
-----------------------------------
R.command = function(player, action, a1, a2, a3, a4)
    -- co-op: a visitor cannot use the host's bot commands (modules/custom/late/coop.lua); recruits travel in a later stage
    if xi.coop and xi.coop.blockGuest and xi.coop.blockGuest(player, 'bots', action) then
        return
    end

    if not ready() then
        tell(player, 'Bot players are not available on this server (the bot module is not built).')
        return
    end

    action = string.lower(tostring(action or ''))
    if action == 'merits' or action == 'merit' then
        if R.merits and R.merits.command then
            R.merits.command(player, action, { a1, a2, a3, a4 })
        else
            tell(player, 'Merits for recruits are not loaded in this world.')
        end

        return
    end

    local panel = action == 'panel' or string.lower(tostring(a1 or '')) == 'panel' or string.lower(tostring(a2 or '')) == 'panel'
    if action == 'add' then
        R.add(player, a1)
    elseif action == 'call' then
        R.call(player, a1, true)
    elseif action == 'dismiss' then
        R.dismiss(player, a1, nil, 'player')
    elseif action == 'release' or action == 'discharge' then
        R.release(player, a1)
    elseif action == 'enlist' then
        -- Old shortcuts must use the same timer and venture checks as the squad menu.
        local key = string.lower(tostring(a1 or ''))
        for _, mate in pairs(squadOf(player:getID()) or {}) do
            if tostring(mate.slot) == key or string.lower(tostring(mate.name)) == key then
                R.callMate(player, mate, true)
                return
            end
        end

        tell(player, 'Usage: !recruit enlist <slot|Name>  (one of your squad mates: !squad lists them)')
    elseif action == 'body' or action == 'enlistment' then
        R.setBodyMode(player, a1)
    elseif action == 'perks' or action == 'perk' then
        -- (Squadmates V2 step 5) the world's perks (design 3.3): the preset from the launcher, and a GM's own setting
        -- (2026-12-14) and with alliances on, the entry waivers (custom/v2/member.lua M.WAIVERS, on = waived)
        local M = member()
        local waivers = rawget(xi, 'alliance') ~= nil and type(M) == 'table' and type(M.waived) == 'function' and M.WAIVER_ORDER or {}
        local names = {}
        for _, list in ipairs({ R.PERK_ORDER, waivers }) do
            for _, name in ipairs(list) do
                names[string.lower(name)] = name
            end
        end

        local name = names[string.lower(tostring(a1 or ''))]
        local want = string.lower(tostring(a2 or ''))
        if name and (want == 'on' or want == 'off' or want == 'preset') then
            if not isGM(player) then
                tell(player, 'Only a GM can set a perk apart from the launcher\'s choice (Rules > Squad).')
            elseif R.setPerk(name, want) then
                local now = (M.WAIVERS or {})[name] and M.waived(name) or perkWorld(name)
                tell(player, string.format('The perk %s is %s in this world%s.', name,
                    want == 'preset' and ('back to the launcher\'s choice: ' .. (now and 'ON' or 'off')) or (want == 'on' and 'ON' or 'off'),
                    (want ~= 'preset' and M.perPerk()) and ', until the next PLAY (the launcher: Rules > Squad)' or ''))
            end
        else
            local p = R.perksLine()
            local titles = { comforts = 'all on', normal = 'all off', chosen = 'your own choices' }
            tell(player, string.format('Perks in this world, from the launcher (Rules > Squad): %s.', titles[p.base] or p.base))
            local parts = {}
            for _, row in ipairs(p.list) do
                parts[#parts + 1] = string.format('%s %s%s', row.name, row.on and 'ON' or 'off', row.own and '*' or '')
            end

            tell(player, table.concat(parts, ', ') .. '. (* set by a GM: !recruit perk <name> on | off | preset)')
            if #waivers > 0 then
                local rows = {}
                for _, name in ipairs(waivers) do
                    rows[#rows + 1] = string.format('%s %s%s', name, M.waived(name) and 'ON' or 'off', M.override(name) and '*' or '')
                end

                tell(player, string.format('Alliance entry, waived for every member (ON = not asked of them): %s.', table.concat(rows, ', ')))
            end
        end
    elseif action == 'perf' then
        -- (step 5b) how long things take: the last calls, and the recruits' pass measured for a minute (GM)
        local want = string.lower(tostring(a1 or ''))
        if (want == 'on' or want == 'off') and not isGM(player) then
            tell(player, 'Only a GM can measure the recruits\' pass.')
        elseif want == 'on' or want == 'off' then
            R.perfStart(want == 'on')
            tell(player, want == 'on' and 'Measuring the recruits\' pass: a line in the map server\'s log every minute ([recruits] perf), and !recruit perf.'
                or 'The recruits\' pass is not measured any more.')
        else
            if #R.calls == 0 then
                tell(player, 'No call timed since the server started (!recruit call <Name>).')
            end

            for _, c in ipairs(R.calls) do
                tell(player, string.format('%s: logged in after %s, built after %s, in your party after %d s.', c.name,
                    c.login and (c.login .. ' s') or '-', c.built and (c.built .. ' s') or '-', c.joined))
            end

            tell(player, R.perf.on and ('The pass: ' .. R.perfLine() .. '.') or 'The pass is not measured (!recruit perf on, GM).')
        end
    elseif action == 'maxskills' then
        -- (step 5) the "Skills" perk, as !recruit perk maxSkills on | off
        local want = string.lower(tostring(a1 or ''))
        if (want == 'on' or want == 'off') and not isGM(player) then
            tell(player, 'Only a GM can switch max skills for recruits on or off.')
        elseif (want == 'on' or want == 'off') and R.setPerk('maxSkills', want) then
            tell(player, want == 'on' and 'Max skills for recruits is ON in this world: their skills are raised to their caps within a minute.'
                or 'Max skills for recruits is off in this world: they skill up as players do (what they have, they keep).')
        else
            tell(player, 'Max skills for recruits is ' .. (R.maxSkillsOn() and 'ON' or 'off') .. ' in this world (the perk maxSkills: !recruit perks).')
        end
    elseif action == 'allowance' then
        -- (2026-12-11, the owner: D3) off by default: at level 3 a recruit uses what you put in its bags
        local want = string.lower(tostring(a1 or ''))
        if (want == 'on' or want == 'off') and not isGM(player) then
            tell(player, 'Only a GM can switch the supplies allowance for recruits on or off.')
        elseif (want == 'on' or want == 'off') and type(SetServerVariable) == 'function' then
            SetServerVariable(R.ALLOW_VAR, want == 'on' and 1 or 0)
            tell(player, want == 'on' and 'Supplies allowance is ON in this world: at gear level 3 a recruit short of gil for its ammunition or tools gets it from its owner.'
                or 'Supplies allowance is off in this world: at gear level 3 a recruit uses the supplies in its bags.')
        else
            tell(player, 'Supplies allowance for recruits is ' .. (R.allowanceOn() and 'ON' or 'off') .. ' in this world (!recruit allowance on | off, GM).')
        end
    elseif action == 'conversion' then
        local want = string.lower(tostring(a1 or ''))
        if want == 'check' then
            R.conversionCheck(player)
        else
            -- An old bulk undo could release recruited bot cards as well as ordinary squadmates.
            R.setBodyMode(player, a1)
        end
    elseif action == '' or action == 'list' then
        R.list(player)
    elseif action ~= 'panel' then
        tell(player, '!recruit | !recruit add <Name> | !recruit call <Name|all> | !recruit dismiss <Name|all> | !recruit release <Name> | !recruit merits <Name>')
    end

    if panel then
        R.panel(player)
    end
end

if xi.module ~= nil and xi.module.registerCommand ~= nil then
    pcall(function()
        local command = { cmdprops = { permission = 0, parameters = 'sssss' } }
        command.onTrigger = function(player, action, a1, a2, a3, a4)
            R.command(player, action, a1, a2, a3, a4)
        end

        xi.module.registerCommand('recruit', command)
    end)
end

return m
