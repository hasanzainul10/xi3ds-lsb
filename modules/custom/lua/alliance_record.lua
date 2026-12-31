-----------------------------------
-- Alliances: the session record (2026-12-15, the owner: "a much more detailed logging setup that can be enabled
-- optionally, so that when I run tests you can properly observe what happened"). xi.record
--
--   !squad record on [full] | off | status     (alliances switched on; off by default)
--
-- One file per session, server/log/alliance-record/<yyyymmdd-hhmmss>-<character>.log: plain text, one record per line,
-- tab separated: <hh:mm:ss.mmm> <kind> <key=value> ... (a value has no tab and no line break). It stays on through area
-- changes, log outs and members coming and going until "off" or the server stops: the char var [Record]On arms it again at
-- the player's next log in after a server restart (a new file then). A relog while the server runs goes on in the same
-- file, marked by a note line "log in again". A file ends at R.MAX_BYTES with a last note line "record cut: ..."; the next
-- "on" or log in opens a new one. Buffered, written once a second from the bot tick.
--
-- Kinds (the legend is written at the top of each file):
--   cmd    the player's party-chat lines and !squad / !gsq / !gambits commands as typed (text=); what the server made of a
--          line (read=: the call and for whom, an order, a request, job talk, or "not a call: passed to chat")
--   ans    every answer he got: a member's party-chat line (who=, text=) or a system line (who=server)
--   act    spells (start, done with the target's HP after, interrupted), abilities, weapon skills (damage), ranged
--          attacks, items, engage, disengage, falls: of the player, of every member of his alliance and of the monsters
--          they fight (monster moves: start with the move, done with target and damage)
--   rule   the Rule Set each member runs whenever its rules are built (set, kind, from a plan). The engine's own trace (which
--          action a rule started, ok or refused; refusals with why at level full) goes to map-server.log as "[gambit]"
--          lines: the record switches it on for every member of all three parties; the reader joins them by time
--   eff    status effects gained and lost on the members and on the monsters fought (effect, power, duration in s)
--   snap   every 2 s in a fight, 10 s out of one: per member party, HP, MP, TP, position, distance to the player, target,
--          casting, resting, mode; per monster fought HP, its target, the top of its hate list (name and share), asleep
--   state  alliance events as they happen (calls set or ended, kill order, roles, formed, ended, plan, tactics, members)
--   inv    invariant violations, begin and end (idle, order, rest, mark, subjob)
--   err    error lines our Lua files print while the record is on
--   note   the record's own lines (on, off, legend, cost)
--
-- The hooks: modules that answer the player call xi.record.answer(player, text) (squad.lua say, alliance_marks / _form tell,
-- squad_recruits tell, gambits_squad G.reply), a member's answer goes through xi.bots.answer (bots.lua), party chat through
-- xi.squad.onPartyChat, the commands through their onTrigger, and the readings from alliance_calls.lua and bots.lua. Every
-- one is a no-op while nobody records (one table test).
-----------------------------------
xi = xi or {}
-- alliances switched off: nothing here (the command answers that alliances are off, squad.lua)
if rawget(xi, 'alliance') == nil then
    return {}
end

local A = xi.alliance
local R = type(rawget(xi, 'record')) == 'table' and xi.record or {}
xi.record = R

R.VAR        = '[Record]On'  -- 1 on, 2 full; armed again at the next log in
R.DIR        = 'log/alliance-record/'
R.SNAP_FIGHT = 2
R.SNAP_IDLE  = 10
R.FIGHT_NEAR = 50            -- yalms: a monster on your hate list this near you is "fought" (one a member is engaged on, anywhere)
R.sessions   = R.sessions or {} -- [player id] = session
R.serial     = R.serial or 0
R.INV        = { idle = 15, order = 10, rest = 25, mark = 30, subjob = 15 }
R.MAX_BYTES  = 64 * 1024 * 1024 -- one file at most (a play test of some hours fills a few MB an hour)

-- the wall clock in ms: os.clock is the process's elapsed time on Windows (C clock()), os.time the whole second. The
-- offset between them is at least os.time() - os.clock() at every call; the largest seen is the closest (the first call
-- just after a second turns makes it exact), so the record's times meet the map log's within a few ms after a while
R.offset = R.offset or (os.time() - os.clock())

local function stamp()
    local c = os.clock()
    R.offset = math.max(R.offset, os.time() - c)
    local t = R.offset + c
    local whole = math.floor(t)
    return string.format('%s.%03d', os.date('%H:%M:%S', whole), math.floor((t - whole) * 1000))
end

-- a value as one field: no tab, no line break, at most 300 bytes
local function field(v)
    local s = type(v) == 'number' and string.format(v == math.floor(v) and '%d' or '%.1f', v) or tostring(v)
    s = s:gsub('[\t\r\n]', ' ')
    if #s > 300 then
        s = string.format('%s...', s:sub(1, 297))
    end

    return s
end

-- one record: kind and key, value pairs (k1, v1, k2, v2 ...)
local function write(sess, kind, ...)
    if sess == nil or sess.stopped then
        return
    end

    local parts = { stamp(), kind }
    local n = select('#', ...)
    for i = 1, n, 2 do
        local k, v = select(i, ...)
        if v ~= nil then
            parts[#parts + 1] = string.format('%s=%s', k, field(v))
        end
    end

    local line = table.concat(parts, '\t')
    sess.buf[#sess.buf + 1] = line
    sess.lines = sess.lines + 1
    sess.bytes = sess.bytes + #line + 1
    -- (review D1) the size cap: one last line says so, then nothing more is written to this file
    if sess.bytes >= R.MAX_BYTES then
        sess.buf[#sess.buf + 1] = string.format('%s\tnote\ttext=record cut: the file reached %d MB, nothing more is written to it. !squad record on starts a new file',
            stamp(), math.floor(R.MAX_BYTES / 1048576))
        sess.lines = sess.lines + 1
        sess.capped, sess.stopped = true, true
    end
end

R.write = write

local function try(f, ...)
    local ok, v = pcall(f, ...)
    if ok then
        return v
    end

    return nil
end

-- names of enum values (spells, abilities, weapon skills, monster moves, effects), built once
local names = {}
local function nameOf(kind, id)
    local list = names[kind]
    if list == nil then
        list = {}
        local enum = (kind == 'spell' and xi.magic and xi.magic.spell) or (kind == 'ability' and xi.jobAbility) or
            (kind == 'ws' and xi.weaponskill) or (kind == 'mob' and xi.mobSkill) or (kind == 'effect' and xi.effect) or {}
        for name, value in pairs(enum) do
            if type(value) == 'number' then
                list[value] = string.lower(name)
            end
        end

        names[kind] = list
    end

    return list[id] or string.format('%s %d', kind, tonumber(id) or 0)
end

-- a name; a monster's with its target index ("Omxzomit#401"): a camp holds several of one name, and the record must tell
-- them apart (2026-12-15, the reader counted the moves of three Omxzomit as one monster's)
local function who(e)
    if e == nil then
        return '-'
    end

    local name = try(e.getName, e) or '?'
    if try(e.getObjType, e) == xi.objType.MOB then
        return string.format('%s#%d', name, try(e.getTargID, e) or 0)
    end

    return name
end

local function hpp(e)
    return e and try(e.getHPP, e) or nil
end

-----------------------------------
-- the session: file, members, monsters
-----------------------------------
local function sessionOf(entity)
    if next(R.sessions) == nil or entity == nil then
        return nil
    end

    local id = try(entity.getID, entity)
    local sess = id and R.sessions[id] or nil
    if sess ~= nil then
        return sess
    end

    -- a member or a monster: the session that watches it
    for _, s in pairs(R.sessions) do
        if s.ids[id] then
            return s
        end
    end

    return nil
end

R.sessionOf = sessionOf

local function flush(sess)
    if #sess.buf == 0 then
        return
    end

    -- (review D2) a file that cannot be opened is said in the status: the lines are lost, counted
    local f, why = io.open(sess.path, 'a')
    if f ~= nil then
        f:write(table.concat(sess.buf, '\n'), '\n')
        f:close()
        sess.failed = nil
    else
        sess.failed = tostring(why)
        sess.lost = sess.lost + #sess.buf
    end

    sess.buf = {}
end

-- the listeners on one entity: a member (ours or the player) or a monster it fights. Each event has its own identifier
-- (addListener drops every listener of the same identifier), so adding them again replaces them
local events = { 'MAGIC_START', 'MAGIC_USE', 'MAGIC_INTERRUPTED', 'ABILITY_USE', 'WEAPONSKILL_USE', 'WEAPONSKILL_STATE_ENTER',
    'RANGE_START', 'ITEM_USE', 'ENGAGE', 'DISENGAGE', 'DEATH', 'EFFECT_GAIN', 'EFFECT_LOSE' }

local function onEvent(sess, event, e, a, b, c, d, f)
    if sess.stopped then
        return
    end

    local me = who(e)
    if event == 'MAGIC_START' then
        write(sess, 'act', 'who', me, 'do', 'cast', 'spell', nameOf('spell', try(b.getID, b)), 'on', who(a))
    elseif event == 'MAGIC_USE' then
        write(sess, 'act', 'who', me, 'do', 'cast done', 'spell', nameOf('spell', try(b.getID, b)), 'on', who(a), 'hp', hpp(a))
    elseif event == 'MAGIC_INTERRUPTED' then
        write(sess, 'act', 'who', me, 'do', 'interrupted', 'spell', nameOf('spell', try(b.getID, b)), 'on', who(a))
    elseif event == 'ABILITY_USE' then
        write(sess, 'act', 'who', me, 'do', 'ability', 'what', nameOf('ability', try(b.getID, b)), 'on', who(a), 'hp', hpp(a))
    elseif event == 'WEAPONSKILL_USE' then
        local id = try(b.getID, b)
        local kind = try(e.getObjType, e) == xi.objType.MOB and 'mob' or 'ws'
        write(sess, 'act', 'who', me, 'do', kind == 'mob' and 'move done' or 'weapon skill', 'what', nameOf(kind, id), 'on', who(a),
            'damage', tonumber(f), 'hp', hpp(a))
    elseif event == 'WEAPONSKILL_STATE_ENTER' then
        write(sess, 'act', 'who', me, 'do', 'move', 'what', nameOf('mob', a), 'on', who(try(e.getTarget, e)))
    elseif event == 'RANGE_START' then
        write(sess, 'act', 'who', me, 'do', 'ranged', 'on', who(try(e.getTarget, e)))
    elseif event == 'ITEM_USE' then
        write(sess, 'act', 'who', me, 'do', 'item', 'what', a and try(a.getName, a) or '?')
    elseif event == 'ENGAGE' then
        write(sess, 'act', 'who', me, 'do', 'engage', 'on', who(a))
        -- the monster a member engages is listened to at once (its first spell or move comes before the next tick)
        if a ~= nil and try(a.getObjType, a) == xi.objType.MOB then
            R.watch(sess, a)
        end

    elseif event == 'DISENGAGE' then
        write(sess, 'act', 'who', me, 'do', 'disengage')
    elseif event == 'DEATH' then
        write(sess, 'act', 'who', me, 'do', 'falls', 'by', who(a))
        sess.fallen[try(e.getID, e) or 0] = true
    elseif event == 'EFFECT_GAIN' or event == 'EFFECT_LOSE' then
        local fx = a
        local dur = try(fx.getDuration, fx)
        write(sess, 'eff', 'who', me, 'do', event == 'EFFECT_GAIN' and 'gain' or 'lose', 'effect', nameOf('effect', try(fx.getEffectType, fx)),
            'power', try(fx.getPower, fx), 'secs', dur and math.floor(dur / 1000) or nil)
    end
end

local function watch(sess, entity)
    local id = try(entity.getID, entity)
    if id == nil then
        return
    end

    sess.ids[id] = true
    -- (a new object for the same id, after a change of area, has no mark: its listeners are put on again)
    if try(entity.getLocalVar, entity, 'ALLYREC') == sess.serial then
        return
    end

    entity:setLocalVar('ALLYREC', sess.serial)
    if try(entity.getObjType, entity) == xi.objType.MOB then
        sess.mobs[id] = true
    end

    for _, event in ipairs(events) do
        local key = string.format('ALLYREC_%s', event)
        entity:addListener(event, key, function(e, a, b, c, d, f)
            local s = R.sessions[sess.pid]
            if s == sess then
                local ok, why = pcall(onEvent, sess, event, e, a, b, c, d, f)
                if not ok then
                    write(sess, 'err', 'where', event, 'text', why)
                end
            end
        end)
    end

    sess.watched[id] = entity
end

R.watch = watch

-- one entity's listeners off, unless another session put its own on since (review D3: also when its mark is gone, a
-- monster that spawned again keeps the listeners of its earlier life)
local function release(sess, id)
    local live = try(GetPlayerByID, id) or try(GetMobByID, id)
    local mark = live ~= nil and try(live.getLocalVar, live, 'ALLYREC') or nil
    if mark == sess.serial or mark == 0 then
        for _, event in ipairs(events) do
            pcall(live.removeListener, live, string.format('ALLYREC_%s', event))
        end

        pcall(live.setLocalVar, live, 'ALLYREC', 0)
    end

    sess.watched[id], sess.ids[id], sess.mobs[id] = nil, nil, nil
end

-- (review D1) the engine trace the record switched on goes off again: for the members not in keep (all with no keep).
-- One the player set otherwise since (!gambits trace) is left as he set it
local function untrace(sess, keep)
    for id, level in pairs(sess.traced) do
        if keep == nil or not keep[id] then
            local m = try(GetPlayerByID, id)
            if m ~= nil and try(m.getLocalVar, m, 'GAMBIT_TRACE') == level then
                pcall(m.setLocalVar, m, 'GAMBIT_TRACE', 0)
            end

            sess.traced[id] = nil
        end
    end
end

local function unwatch(sess)
    for id in pairs(sess.watched) do
        release(sess, id)
    end

    untrace(sess)
end

-----------------------------------
-- the snapshot and the invariants
-----------------------------------
local shownEffects = { 'SLEEP_I', 'SLEEP_II', 'LULLABY', 'SILENCE', 'PETRIFICATION', 'STUN', 'WEAKNESS', 'RERAISE', 'REFRESH', 'HASTE',
    'PROTECT', 'SHELL', 'PARALYSIS', 'SLOW', 'TERROR', 'BIND' }

local function effectsOf(e)
    local on = {}
    for _, name in ipairs(shownEffects) do
        local fx = xi.effect and xi.effect[name] or nil
        if fx ~= nil and try(e.hasStatusEffect, e, fx) then
            on[#on + 1] = string.lower(name)
        end
    end

    return table.concat(on, ',')
end

local function asleep(e)
    for _, name in ipairs({ 'SLEEP_I', 'SLEEP_II', 'LULLABY' }) do
        local fx = xi.effect and xi.effect[name] or nil
        if fx ~= nil and try(e.hasStatusEffect, e, fx) then
            return true
        end
    end

    return false
end

local function modeOf(m)
    local st = xi.bots and type(xi.bots.state) == 'function' and try(xi.bots.state, m:getID()) or {}
    local parts = {}
    local to = A.call(m, 'to')
    if to ~= nil then
        parts[#parts + 1] = string.format('at %s', to)
    elseif type(st) == 'table' and st.mode == 'stay' then
        parts[#parts + 1] = 'stay'
    else
        parts[#parts + 1] = 'follow'
    end

    if type(A.assists) == 'function' and not try(A.assists, m) then
        parts[#parts + 1] = 'waits'
    end

    local hold = A.call(m, 'hold')
    if type(hold) == 'table' then
        parts[#parts + 1] = string.format('hold%s%s', hold.melee and ' melee' or '', hold.magic and ' magic' or '')
    end

    -- (an attack order: the monster it names, so an order that ends with no fight can be seen)
    if type(st) == 'table' and st.order ~= nil then
        parts[#parts + 1] = string.format('order %s', who(try(GetMobByID, st.order)))
    end

    return table.concat(parts, ','), st
end

-- the monsters fought: the targets of the player and his members, and the player's hate list
-- (2026-12-15, soak S: pt2 chased the ordered monster 40 yalms off and its fight had no snapshot) a monster a member is
-- engaged on is fought wherever it is; one on your hate list counts within R.FIGHT_NEAR of you
local function foesOf(p, members)
    local out, seen = {}, {}
    local function add(mob, reach)
        local id = mob and try(mob.getID, mob) or nil
        if
            id ~= nil and
            not seen[id] and
            try(mob.isAlive, mob) and
            try(mob.getObjType, mob) == xi.objType.MOB and
            try(mob.getZoneID, mob) == p:getZoneID() and
            (try(p.checkDistance, p, mob) or 999) <= reach
        then
            seen[id] = true
            out[#out + 1] = mob
        end
    end

    for _, m in ipairs(members) do
        if try(m.isEngaged, m) then
            add(try(m.getTarget, m), math.huge)
        end
    end

    for _, mob in pairs(try(p.getNotorietyList, p) or {}) do
        add(mob, R.FIGHT_NEAR)
    end

    return out
end

local function partyKey(m)
    local l = try(m.getPartyLeader, m)
    return l and try(l.getID, l) or try(m.getID, m)
end

-- a violation: begins once its condition has held for its tolerance, ends when it no longer holds
local function track(sess, id, name, inv, holds, details)
    local key = string.format('%d:%s', id, inv)
    local s = sess.inv[key]
    local t = os.time()
    if holds then
        if s == nil then
            sess.inv[key] = { since = t }
            s = sess.inv[key]
        end

        if not s.open and t - s.since >= R.INV[inv] then
            s.open = true
            write(sess, 'inv', 'do', 'begin', 'inv', inv, 'who', name, 'details', details)
        end
    elseif s ~= nil then
        if s.open then
            write(sess, 'inv', 'do', 'end', 'inv', inv, 'who', name, 'secs', t - s.since)
        end

        sess.inv[key] = nil
    end
end

local function snapshot(sess, p, members, foes)
    local pp = p:getPos()
    for _, m in ipairs(members) do
        local pos = m:getPos()
        local tgt = try(m.isEngaged, m) and try(m.getTarget, m) or nil
        local casting = xi.bots and type(xi.bots.isCasting) == 'function' and try(xi.bots.isCasting, m) == true or false
        local resting = xi.animation ~= nil and try(m.getAnimation, m) == xi.animation.HEALING
        local mode = modeOf(m)
        write(sess, 'snap', 'who', m:getName(), 'pt', A.partyOf(m), 'hp', try(m.getHPP, m), 'mp', try(m.getMPP, m), 'tp', try(m.getTP, m),
            'x', math.floor(pos.x * 10) / 10, 'z', math.floor(pos.z * 10) / 10,
            'dist', math.floor(math.sqrt((pos.x - pp.x) ^ 2 + (pos.z - pp.z) ^ 2) * 10) / 10, 'on', tgt and who(tgt) or '-',
            'casting', casting and 1 or 0, 'resting', resting and 1 or 0, 'mode', mode, 'fx', effectsOf(m))
    end

    for _, mob in ipairs(foes) do
        local top, topV, total = nil, -1, 0
        for _, m in ipairs(members) do
            local v = (try(mob.getCE, mob, m) or 0) + (try(mob.getVE, mob, m) or 0)
            total = total + v
            if v > topV then
                top, topV = m, v
            end
        end

        local at = mob:getPos()
        write(sess, 'snap', 'mob', who(mob), 'id', mob:getID(), 'hp', try(mob.getHPP, mob), 'x', math.floor(at.x * 10) / 10,
            'z', math.floor(at.z * 10) / 10, 'dist', math.floor(math.sqrt((at.x - pp.x) ^ 2 + (at.z - pp.z) ^ 2) * 10) / 10, 'on', who(try(mob.getTarget, mob)),
            'top', top and topV > 0 and who(top) or '-', 'share', (top and total > 0) and math.floor(topV * 100 / total) or nil,
            'asleep', asleep(mob) and 1 or 0, 'fx', effectsOf(mob))
    end
end

-- the invariants, every tick (as custom/scripts/soak/helpers/monitor.lua checks them)
local function invariants(sess, p, members, foes)
    local fights = {}
    for _, m in ipairs(members) do
        local tgt = try(m.isEngaged, m) and try(m.getTarget, m) or nil
        if tgt ~= nil and try(tgt.isAlive, tgt) then
            fights[partyKey(m)] = tgt
        end
    end

    for _, m in ipairs(members) do
        if
            m:getID() ~= p:getID() and
            try(m.isAlive, m) and
            m:getZoneID() == p:getZoneID()
        then
            local id, name = m:getID(), m:getName()
            local _, st = modeOf(m)
            st = type(st) == 'table' and st or {}
            local engaged = try(m.isEngaged, m) == true
            local casting = xi.bots and type(xi.bots.isCasting) == 'function' and try(xi.bots.isCasting, m) == true or false
            local moving = type(BotIsMoving) == 'function' and try(BotIsMoving, id) == true or false
            local resting = xi.animation ~= nil and try(m.getAnimation, m) == xi.animation.HEALING
            local fight = fights[partyKey(m)]
            local waits = type(A.assists) == 'function' and try(A.assists, m) == false
            local held = A.call(m, 'hold') ~= nil and (type(A.liftOf) ~= 'function' or (try(A.liftOf, m) or 0) == 0)
            track(sess, id, name, 'idle', fight ~= nil and not engaged and not casting and not moving and not waits and not held and not resting,
                fight and who(fight) or nil)
            local ordered = st.order and try(GetMobByID, st.order) or nil
            ordered = ordered ~= nil and try(ordered.isAlive, ordered) and ordered or nil
            track(sess, id, name, 'order', ordered ~= nil and not (engaged and try(m.getTarget, m) == ordered), ordered and who(ordered) or nil)
            local hp, mp, maxmp = try(m.getHPP, m) or 100, try(m.getMPP, m) or 100, try(m.getMaxMP, m) or 0
            track(sess, id, name, 'rest', fight == nil and #foes == 0 and not engaged and not moving and not resting and (hp < 70 or (maxmp > 0 and mp < 75)),
                string.format('hp %d mp %d', hp, mp))
            local spot = st.markHold and type(st.campSpot) == 'table' and st.campSpot or nil
            local pos = m:getPos()
            track(sess, id, name, 'mark', spot ~= nil and not engaged and fight == nil and math.sqrt((pos.x - spot.x) ^ 2 + (pos.z - spot.z) ^ 2) > 4,
                spot and string.format('%.0f yalms from its spot', math.sqrt((pos.x - spot.x) ^ 2 + (pos.z - spot.z) ^ 2)) or nil)
            local sub, mlvl, slvl = try(m.getSubJob, m) or 0, try(m.getMainLvl, m) or 0, try(m.getSubLvl, m) or 0
            local own = sub ~= 0 and (try(m.getJobLevel, m, sub) or 0) or 0
            local want = sub ~= 0 and math.max(1, math.min(math.floor(mlvl / 2), own > 0 and own or 1)) or 0
            track(sess, id, name, 'subjob', sub ~= 0 and slvl ~= want, string.format('sub level %d, the game\'s %d', slvl, want))
        end
    end
end

-----------------------------------
-- the tick (once a second from bots.cpp while a real player is on)
-----------------------------------
local function tickOne(sess, t)
    local p = try(GetPlayerByID, sess.pid)
    if p == nil then
        untrace(sess) -- (review D1) not while the player is gone: it comes on again at his return
        flush(sess)
        return
    end

    local members = { p }
    for _, m in ipairs(try(A.all, p) or {}) do
        members[#members + 1] = m
    end

    sess.was = sess.was or {}
    local present = {}
    for _, m in ipairs(members) do
        present[m:getID()] = true
        watch(sess, m)
        -- rest start and end, up again after a fall (no event for these: seen from one tick to the next)
        local id = m:getID()
        local resting = xi.animation ~= nil and try(m.getAnimation, m) == xi.animation.HEALING
        local was = sess.was[id]
        if was ~= nil and was ~= resting then
            write(sess, 'act', 'who', m:getName(), 'do', resting and 'rest' or 'rest end', 'hp', try(m.getHPP, m), 'mp', try(m.getMPP, m))
        end

        if sess.fallen[id] and try(m.isAlive, m) then
            sess.fallen[id] = nil
            write(sess, 'act', 'who', m:getName(), 'do', 'up again', 'hp', try(m.getHPP, m))
        end

        sess.was[id] = resting
        -- the engine's own trace for every member of all three parties (map-server.log "[gambit]")
        if m:getID() ~= p:getID() and try(m.getLocalVar, m, 'GAMBIT_TRACE') ~= sess.level then
            pcall(m.setLocalVar, m, 'GAMBIT_TRACE', sess.level)
            sess.traced[id] = sess.level
        end
    end

    untrace(sess, present) -- (a member that left the alliance)

    -- marks made, moved and removed, each party's mark, the main tank: the alliance keeps no event for these, so they
    -- are compared with the last tick
    local marks = type(A.marks) == 'table' and A.marks or nil
    if marks ~= nil then
        local zoneId = p:getZoneID()
        local now = {}
        for _, mark in ipairs(try(marks.list, p, zoneId) or {}) do
            now[mark.name] = string.format('%.1f,%.1f', mark.x, mark.z)
        end

        for n, name in pairs(try(marks.assigned, p, zoneId) or {}) do
            now[string.format('party %s holds', tostring(n))] = name
        end

        local tank = type(A.mainTank) == 'function' and try(A.mainTank, p) or nil
        now['main tank'] = tank and tank:getName() or nil
        local before = sess.zone == zoneId and sess.marks or nil
        for key, value in pairs(now) do
            if before ~= nil and before[key] ~= value then
                write(sess, 'state', 'event', 'change', 'what', key, 'now', value, 'was', before[key] or '-')
            end
        end

        for key, value in pairs(before or {}) do
            if now[key] == nil then
                write(sess, 'state', 'event', 'change', 'what', key, 'now', '-', 'was', value)
            end
        end

        sess.zone, sess.marks = zoneId, now
    end

    local foes = foesOf(p, members)
    for _, mob in ipairs(foes) do
        watch(sess, mob)
    end

    -- (review D3) a monster that fell, despawned or spawned again (a new life has no mark) is listened to no more; one
    -- fought again is watched anew above
    for id in pairs(sess.mobs) do
        local mob = try(GetMobByID, id)
        if
            mob == nil or
            not try(mob.isAlive, mob) or
            try(mob.getLocalVar, mob, 'ALLYREC') ~= sess.serial
        then
            release(sess, id)
        end
    end

    if t >= (sess.snapAt or 0) then
        sess.snapAt = t + (#foes > 0 and R.SNAP_FIGHT or R.SNAP_IDLE)
        snapshot(sess, p, members, foes)
    end

    invariants(sess, p, members, foes)
    flush(sess)
end

R.tick = function()
    if next(R.sessions) == nil then
        return
    end

    local c0, t = os.clock(), os.time()
    for _, sess in pairs(R.sessions) do
        local ok, why = true, nil
        if sess.capped then
            -- (review D1) at its size cap: the last line out, the listeners and the trace off, once
            flush(sess)
            if not sess.released then
                sess.released = true
                unwatch(sess)
            end
        else
            ok, why = pcall(tickOne, sess, t)
        end

        if not ok then
            write(sess, 'err', 'where', 'record tick', 'text', why)
            flush(sess)
        end

        -- the record's own cost, once a minute: the longest and the mean tick
        local spent = os.clock() - c0
        sess.costMax, sess.costSum, sess.costN = math.max(sess.costMax, spent), sess.costSum + spent, sess.costN + 1
        if t >= sess.costAt then
            sess.costAt = t + 60
            write(sess, 'note', 'cost', string.format('tick mean %.1f ms, max %.1f ms over %d ticks', sess.costSum * 1000 / sess.costN,
                sess.costMax * 1000, sess.costN))
            sess.costMax, sess.costSum, sess.costN = 0, 0, 0
        end
    end
end

-----------------------------------
-- on, off, the hooks
-----------------------------------
R.LEGEND =
{
    'legend: <hh:mm:ss.mmm> <kind> key=value ... (tab separated)',
    'legend: cmd text= what he typed (how=party|squad|gsq|gambits); cmd read= what the server made of it',
    'legend: ans who= the member who answered (or server) text= the answer',
    'legend: a monster is named with its target index: Omxzomit#401',
    'legend: act who= do=cast|cast done|interrupted|ability|weapon skill|move|move done|ranged|item|engage|disengage|falls|up again|rest|rest end on= hp= (target HP after)',
    'legend: eff who= do=gain|lose effect= power= secs=',
    'legend: snap who= pt= hp= mp= tp= x= z= dist= on= casting= resting= mode= fx= | snap mob= id= hp= x= z= dist= on= top= share= asleep= fx=',
    'legend: rule who= set= kind= plan= (the engine trace is in map-server.log, "[gambit]" lines, by time)',
    'legend: state event= ... (alliance events; event=change what=<mark name>|party N holds|main tank now= was=) | inv do=begin|end inv= who= | err where= text= | note',
}

local function start(player, level)
    local id = player:getID()
    local old = R.sessions[id]
    if old ~= nil and not old.capped then
        old.level = level
        return old
    elseif old ~= nil then
        unwatch(old) -- (a file at its size cap: a new file)
    end

    R.serial = R.serial + 1
    local file = string.format('%s-%s.log', os.date('%Y%m%d-%H%M%S'), player:getName())
    -- (review D1) a second file in the same second (off and on, a file at its cap) is a file of its own
    R.files = R.files or {}
    if R.files[file] then
        file = string.format('%s-%s-%d.log', os.date('%Y%m%d-%H%M%S'), player:getName(), R.serial)
    end

    R.files[file] = true
    local sess =
    {
        pid = id, name = player:getName(), level = level, path = string.format('%s%s', R.DIR, file), file = file, buf = {}, lines = 0,
        ids = {}, watched = {}, inv = {}, fallen = {}, serial = R.serial, costMax = 0, costSum = 0, costN = 0, costAt = os.time() + 60,
        bytes = 0, lost = 0, mobs = {}, traced = {},
    }
    R.sessions[id] = sess
    -- (the folder: the map server's own log folder holds it; a missing sub folder is made once per server run, review D2:
    -- os.execute waits for the shell, so never again after that. A folder that cannot be made is said in the status)
    local probe = io.open(sess.path, 'a')
    if probe ~= nil then
        probe:close()
    elseif os.execute ~= nil and not R.dirTried then
        R.dirTried = true
        os.execute(string.format('mkdir "%s" 2>nul', (R.DIR:gsub('/', '\\'))))
    end

    write(sess, 'note', 'text', string.format('record on (%s) for %s', level == 2 and 'full' or 'on', sess.name))
    for _, line in ipairs(R.LEGEND) do
        write(sess, 'note', 'text', line)
    end

    flush(sess)
    return sess
end

local function stop(player)
    local sess = R.sessions[player:getID()]
    if sess == nil then
        return nil
    end

    write(sess, 'note', 'text', 'record off')
    flush(sess)
    unwatch(sess)
    sess.stopped = true
    R.sessions[player:getID()] = nil
    return sess
end

-- !squad record on [full] | off | status (alliance_calls.lua hands it over)
R.command = function(player, args, say)
    local word = string.lower(tostring(args[1] or 'status'))
    local sess = R.sessions[player:getID()]
    if word == 'on' then
        local level = string.lower(tostring(args[2] or '')) == 'full' and 2 or 1
        sess = start(player, level)
        player:setCharVar(R.VAR, level)
        if sess.failed ~= nil then
            say(player, string.format('Session record on, but nothing is being written: server/%s%s cannot be opened (%s). !squad record off stops it.',
                R.DIR, sess.file, sess.failed))
        else
            say(player, string.format('Session record on: calls, answers, spells, abilities, effects, the alliance\'s state and snapshots go to server/%s%s. Your own party-chat lines are in it. It stays on (also after a log in) until !squad record off.',
                R.DIR, sess.file))
        end
    elseif word == 'off' then
        player:setCharVar(R.VAR, 0)
        sess = stop(player)
        say(player, sess ~= nil and string.format('Session record off: server/%s%s, %d lines.', R.DIR, sess.file, sess.lines) or 'Session record: it was off.')
    else
        local text = 'Session record off. !squad record on makes one (!squad record on full: also why the rules turned actions down).'
        if sess ~= nil and sess.failed ~= nil then
            text = string.format('Session record on, but nothing is being written: server/%s%s cannot be opened (%s); %d lines lost. !squad record off stops it.',
                R.DIR, sess.file, sess.failed, sess.lost)
        elseif sess ~= nil and sess.capped then
            text = string.format('Session record stopped at its size cap (%d MB): server/%s%s, %d lines. !squad record on starts a new file.',
                math.floor(R.MAX_BYTES / 1048576), R.DIR, sess.file, sess.lines)
        elseif sess ~= nil then
            text = string.format('Session record on: server/%s%s, %d lines so far. !squad record off stops it.', R.DIR, sess.file, sess.lines)
        end

        say(player, text)
    end
end

-- the player's own lines and commands as typed (how: party, squad, gsq, gambits)
R.typed = function(player, how, text)
    local sess = next(R.sessions) ~= nil and player ~= nil and R.sessions[try(player.getID, player)] or nil
    if sess ~= nil then
        write(sess, 'cmd', 'how', how, 'text', text)
    end
end

-- what the server made of a party line (alliance_calls.lua, bots.lua)
R.read = function(player, reading)
    local sess = next(R.sessions) ~= nil and player ~= nil and R.sessions[try(player.getID, player)] or nil
    if sess ~= nil then
        write(sess, 'cmd', 'read', reading)
    end
end

-- an answer the player got as a system line (the menu's own protocol lines, squadpanel:, are left out)
R.answer = function(player, text)
    local sess = next(R.sessions) ~= nil and player ~= nil and R.sessions[try(player.getID, player)] or nil
    if sess ~= nil and not tostring(text):find('^squadpanel:') then
        write(sess, 'ans', 'who', 'server', 'text', text)
    end
end

-- a member's answer in party chat (bots.lua xi.bots.answer)
R.said = function(botId, text)
    if next(R.sessions) == nil then
        return
    end

    for _, sess in pairs(R.sessions) do
        if sess.ids[botId] then
            local bot = try(GetPlayerByID, botId)
            write(sess, 'ans', 'who', bot and bot:getName() or botId, 'text', text)
        end
    end
end

-- the Rule Set a member's rules were built from (squad_rulesets.lua R.markLive)
R.rules = function(entity, master, set, plan)
    local sess = master ~= nil and sessionOf(master) or nil
    if sess ~= nil then
        local kind = 'own'
        if set == nil then
            local tactics = type(A.builtinTactics) == 'function' and try(A.builtinTactics, entity) or nil
            kind = type(tactics) == 'table' and tactics.alliance == true and 'stock alliance' or 'stock'
        end

        write(sess, 'rule', 'who', who(entity), 'set', set and string.format('%d %s', tonumber(set.num) or 0, tostring(set.name)) or '-',
            'kind', kind, 'plan', plan and 1 or 0)
    end
end

-- the alliance's events (alliance.lua A.fire)
if type(A.listen) == 'function' then
    for _, event in ipairs({ 'calls', 'kill', 'roles', 'formed', 'ended', 'plan', 'tactics', 'member', 'reset', 'watchlist' }) do
        A.listen(event, function(controller, members, detail)
            local sess = controller ~= nil and next(R.sessions) ~= nil and R.sessions[try(controller.getID, controller)] or nil
            if sess == nil then
                return
            end

            local listed = {}
            for i, m in ipairs(type(members) == 'table' and members or {}) do
                if i <= 18 then
                    listed[#listed + 1] = who(m)
                end
            end

            local text = detail
            if type(detail) == 'table' then
                local parts = {}
                for k, v in pairs(detail) do
                    local shown = tostring(v)
                    if type(v) == 'table' then
                        local inner = {}
                        for ik, iv in pairs(v) do
                            inner[#inner + 1] = type(ik) == 'number' and tostring(iv) or string.format('%s=%s', tostring(ik), tostring(iv))
                        end

                        table.sort(inner)
                        shown = string.format('{%s}', table.concat(inner, ' '))
                    end

                    parts[#parts + 1] = string.format('%s:%s', tostring(k), shown)
                end

                table.sort(parts)
                text = table.concat(parts, ' ')
            end

            write(sess, 'state', 'event', event, 'detail', text, 'members', table.concat(listed, ','))
        end, 'record')
    end
end

-- error lines our files print (a print with "error" or "attempt to" in it)
if R.print == nil then
    R.print = print
    print = function(...)
        R.print(...)
        if next(R.sessions) ~= nil then
            local text = tostring((...))
            if
                text:find('error', 1, true) or
                text:find('attempt to', 1, true) or
                text:find('stack traceback', 1, true)
            then
                for _, sess in pairs(R.sessions) do
                    write(sess, 'err', 'text', text)
                end
            end
        end
    end
end

-- the tick: bots.cpp calls xi.bots.onTick once a second while a real player is on
if
    type(xi.bots) == 'table' and
    type(xi.bots.onTick) == 'function' and
    not R.ticking
then
    R.ticking = true
    local onTick = xi.bots.onTick
    xi.bots.onTick = function(...)
        pcall(R.tick)
        return onTick(...)
    end
end

-- armed again at the log in after a server restart (a new file); a relog while the server runs goes on in the same file,
-- with a note; a file at its size cap is followed by a new one. Off for a player who did not leave it on
R.login = function(player)
    local level = tonumber(player:getCharVar(R.VAR)) or 0
    local sess = R.sessions[player:getID()]
    if level > 0 and sess ~= nil and not sess.capped then
        write(sess, 'note', 'text', 'log in again')
        flush(sess)
    elseif level > 0 then
        start(player, level)
    end
end

return R
