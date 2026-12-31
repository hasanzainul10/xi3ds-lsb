-- (2026-12-16) !recruit add and release on the Friends tab's path (squad_recruits.lua): a bot friend that is not in the
-- party is recruited and comes (resting or out in the world), a released squadmate that was not a friend asks to be
-- one, and the words say "squadmate" for a recruited bot player. With the switch off every answer is the release's:
-- release v0.4.29's file (git show) and this checkout's run the same script on the same stand-ins, answers compared.
-- Stand-ins as test_squad_body_rows.lua (squad tables in memory, SquadBodyCharacter, an owner with char vars).
--   luajit test_squad_recruits_friends.lua <server root>
local root = assert(arg[1], 'usage: test_squad_recruits_friends.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local realPrint = print
print = function() end
local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local t = f:read('*a')
    f:close()
    return t
end

local function gitShow(path)
    local h = io.popen(string.format('git -C "%s" show v0.4.29:%s 2>nul', root, path))
    local t = h and h:read('*a') or ''
    if h then h:close() end
    return t
end

local loginHook
package.preload['modules/module_utils'] = function()
    local function addOverride(_, hook, fn)
        if hook == 'xi.player.onGameIn' then
            loginHook = fn
        end
    end
    Module = { new = function(_, name) return setmetatable({ name = name, addOverride = addOverride }, { __index = function() return function() end end }) end }
    return true
end

-- a fresh world and the recruits file loaded from source text. -> R, world
local function boot(source, switchOn, tag)
    local W = { mates = {}, jobs = {}, nextId = 100, told = {}, asked = {}, entities = {}, bots = {}, friends = {} }
    local STATE = string.format('%s/test_squad_recruits_friends_%s.lua', tmp, tag)
    for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(p) end

    GetSquad = function(charid)
        local out = {}
        for id, m in pairs(W.mates) do
            if m.charid == charid then
                out[#out + 1] = { id = id, slot = m.slot, name = m.name, race = m.race, face = m.face, mjob = m.mjob, sjob = m.sjob, jobs = {} }
            end
        end
        table.sort(out, function(a, b) return a.slot < b.slot end)
        return out
    end
    SaveSquadMate = function(charid, slot, r)
        W.nextId = W.nextId + 1
        W.mates[W.nextId] = { charid = charid, slot = slot, name = r.name, race = r.race, face = r.face, mjob = r.mjob, sjob = r.sjob }
        return W.nextId
    end
    SetSquadJob = function(id, job, level, exp) W.jobs[id] = W.jobs[id] or {}; W.jobs[id][job] = { level = level, exp = exp } end
    DeleteSquadMate = function(charid, slot)
        for id, m in pairs(W.mates) do
            if m.charid == charid and m.slot == slot then W.mates[id] = nil end
        end
    end
    GetSquadExpNeeded = function() return 1000 end
    SquadBodyCharacter = function()
        return { race = 6, face = 3, nation = 1, mjob = 5, sjob = 3, jobs = { [5] = { level = 30, exp = 250 }, [3] = { level = 15, exp = 0 } } }
    end
    BotIsBot = function(id) return id >= 17000000 end
    BotList = function() return W.bots end
    BotJoinParty = function() return true end
    BotLogin = function() return true end
    BotLogout = function() end
    BotLeaveParty = function() end
    GetPlayerByID = function(id)
        local row = W.bots[id]
        if row and not row.online then return nil end
        return W.entities[id]
    end

    xi = { recruits = { STATE_PATH = STATE }, squad = { MAX_SLOTS = 18, alliancesOn = function() return switchOn end },
           msg = { channel = { SYSTEM_3 = 29 } } }
    xi.bots = {
        isFriend = function(id, name) return W.friends[id] == name end,
        askToBeFriends = function(id, name)
            W.asked[#W.asked + 1] = { id = id, name = name }
            if W.friends[id] == name then return 'friend' end
            return (W.bots[id] and W.bots[id].online) and 'sent' or 'later'
        end,
        state = function(id) W.brain = W.brain or {}; W.brain[id] = W.brain[id] or { hunt = { phase = 'walk' }, mode = 'hunt' }; return W.brain[id] end,
    }

    local chunk = assert(loadstring(source, string.format('=squad_recruits.lua (%s)', tag)))
    chunk()
    return xi.recruits, W
end

local function entity(W, id, name, extra)
    local e = { vars = {} }
    for k, v in pairs(extra or {}) do e[k] = v end
    function e:getID() return id end
    function e:getName() return name end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:setCharVar(k, v) self.vars[k] = (v ~= 0) and v or nil end
    function e:getCharVarsWithPrefix(prefix)
        local out = {}
        for k, v in pairs(self.vars) do
            if k:sub(1, #prefix) == prefix then out[k] = v end
        end
        return out
    end
    function e:printToPlayer(text) table.insert(W.told, text) end
    function e:getParty() return self.party or { self } end
    function e:getAlliance() return self.party or { self } end
    function e:getPartyLeader() return nil end
    function e:getBattlefield() return self.field end
    function e:getMainJob() return 5 end
    function e:getMainLvl() return 30 end
    function e:getSubJob() return 3 end
    function e:getSubLvl() return 15 end
    function e:getRace() return 6 end
    function e:getFace() return 3 end
    function e:getNation() return 1 end
    function e:getJobLevel() return 0 end
    function e:getLevelCap() return 75 end
    function e:hasLearnedWeaponskill() return false end
    function e:isEngaged() return false end
    W.entities[id] = e
    return e
end

-- the same script on one side: what the player is told
local function script(source, switchOn, tag)
    local R, W = boot(source, switchOn, tag)
    local me = entity(W, 21, 'Sprinkles')
    W.bots[17000009] = { online = true, name = 'Zelda', zone = 230 }
    local zelda = entity(W, 17000009, 'Zelda')
    me.party = { me, zelda }
    W.bots[17000020] = { online = false, name = 'Hollow', zone = 102 }
    W.friends[17000020] = 'Sprinkles'
    R.add(me, 'Hollow')
    R.add(me, 'nobody')
    R.add(me, 'Zelda')
    R.add(me, 'Zelda')
    R.list(me)
    R.release(me, 'nobody')
    R.call(me, 'nobody')
    R.dismiss(me, 'nobody')
    R.release(me, 'Zelda')
    R.list(me)
    return W.told, W, R, me
end

-- ---------------------------------------------------------------- 1. switch off: the release's answers
local releaseSrc = gitShow('modules/custom/lua/squad_recruits.lua')
local mySrc = readAll(root .. '/modules/custom/lua/squad_recruits.lua')
local offMine, Woff = script(mySrc, false, 'mine_off')
check(#Woff.asked == 0, 'switch off: no friend request at release')
if releaseSrc ~= '' then
    local offRel = script(releaseSrc, false, 'release_off')
    check(#offRel == #offMine, string.format('switch off: as many lines as the release (%d, %d)', #offRel, #offMine))
    for i = 1, math.max(#offRel, #offMine) do
        check(offRel[i] == offMine[i], string.format('switch off, line %d: release "%s" / now "%s"', i, tostring(offRel[i]), tostring(offMine[i])))
    end

    -- the control: with the switch on the answers differ (else this comparison could not see a change)
    local onMine = script(mySrc, true, 'mine_on')
    local same = #onMine == #offRel
    for i = 1, #offRel do same = same and onMine[i] == offRel[i] end
    check(not same, 'control: with the switch on the answers differ')
else
    io.write('note: v0.4.29 not readable here: the release comparison was skipped\n')
end

-- ---------------------------------------------------------------- 2. switch on: the words, a friend recruited from away
local told, W, R, me = script(mySrc, true, 'mine_on2')
local text = table.concat(told, '\n')
check(text:find('[Recruit] Hollow is your squadmate now and comes to you, with a card in your Squads menu (slot 1).', 1, true) ~= nil,
    'a resting friend: recruited, it comes; its card')
check(text:find('Usage: !recruit add <Name>  (a bot player in your party, or one of your bot friends)', 1, true) ~= nil, 'usage names friends')
check(text:find('Zelda is your squadmate now, with a card', 1, true) ~= nil, 'from the party: "squadmate now"')
check(text:find('Zelda is your squadmate already.', 1, true) ~= nil, '"squadmate already"')
check(text:find('(a squadmate you recruited: !recruit lists them)', 1, true) ~= nil, 'release / call / dismiss usage: "a squadmate you recruited"')
check(text:find('enlisted squad mate', 1, true) == nil, 'the list does not call a recruited bot player an enlisted squad mate')
check(text:find('your recruit', 1, true) == nil and text:find('recruits', 1, true) == nil, 'no "recruit" as a kind of member: ' .. text)
check(text:find('Zelda is a free bot player again and its card is gone (it stays in your party until it leaves). It sent you a friend request: accept it in the game\'s Friend List.', 1, true) ~= nil,
    'release of a bot that was not a friend: it sends a friend request')
check(#W.asked == 1 and W.asked[1].id == 17000009 and W.asked[1].name == 'Sprinkles', 'the request comes from the released bot to the player')

local st = R.loadState()
local e = st[17000020]
check(e ~= nil and e.owner == 21 and e.out == 1 and e.rec == 1 and (e.mate or 0) ~= 0, 'the friend: called (out), with a row')
check(W.brain[17000020].hunt == nil and W.brain[17000020].mode == 'follow', 'the friend: its own plans end')

-- a friend in a battlefield; a bot that is not a friend; a friend that is a friend already at release
local R2, W2 = boot(mySrc, true, 'mine_on3')
local me2 = entity(W2, 21, 'Sprinkles')
W2.bots[17000030] = { online = true, name = 'Arena', zone = 230 }
entity(W2, 17000030, 'Arena', { field = {} })
W2.friends[17000030] = 'Sprinkles'
check(R2.add(me2, 'Arena') == false and W2.told[#W2.told] == '[Recruit] Arena is inside a battlefield: recruit it when it is out.', 'a friend in a battlefield: not now, and why')
W2.bots[17000031] = { online = true, name = 'Stranger', zone = 230 }
entity(W2, 17000031, 'Stranger')
check(R2.add(me2, 'Stranger') == false and W2.told[#W2.told]:find('Usage', 1, true) ~= nil, 'a bot that is not a friend and not in the party: refused as before')
W2.bots[17000032] = { online = true, name = 'Pal', zone = 102 }
entity(W2, 17000032, 'Pal')
W2.friends[17000032] = 'Sprinkles'
check(R2.add(me2, 'Pal') == true and R2.loadState()[17000032].out == 1, 'a friend out in the world: recruited and called')
check(R2.release(me2, 'Pal') == true and W2.told[#W2.told] == '[Recruit] Pal is a free bot player again and its card is gone.', 'release of a friend: no request, the release text')

-- ---------------------------------------------------------------- 3. (2026-12-16, review) who sent it home: the plan's line-up
-- hears only the player's own dismiss and release; a wait of the game (mount, town, a venture) is kept on the squadmate
for _, on in ipairs({ true, false }) do
    local R3, W3 = boot(mySrc, on, on and 'mine_on5' or 'mine_off5')
    local me3 = entity(W3, 21, 'Sprinkles')
    xi.effect = { MOUNTED = 252 }
    local mounted = false
    function me3:hasStatusEffect(id) return id == 252 and mounted end
    function me3:getZoneID() return 230 end
    local heard = {}
    xi.alliance = { form = { tookOut = function(player, id, name) heard[#heard + 1] = name end } }
    W3.bots[17000040] = { online = true, name = 'Quill', zone = 230 }
    local quill = entity(W3, 17000040, 'Quill')
    function quill:getZoneID() return 230 end
    function quill:isDead() return false end
    function quill:isAlive() return true end
    W3.friends[17000040] = 'Sprinkles'
    me3.party = { me3, quill }
    R3.add(me3, 'Quill')
    local e3 = R3.loadState()[17000040]
    local mate = nil
    for _, row in ipairs(GetSquad(21)) do
        mate = row.id == e3.mate and row or mate
    end

    me3.vars.SQUAD_MOUNT_WAIT = 1
    mounted = true
    R3.dismissMate(me3, mate, 'mount') -- (squad_mount.lua passes its reason)
    if on then
        check(e3.out == 0 and e3.away == 'mount' and #heard == 0, 'mount wait: dismissed by the game, kept as waiting (mount), the line-up not told')
    else
        check(e3.out == 0 and e3.away == nil and #heard == 0, 'switch off: nothing kept on the squadmate')
    end

    -- (2026-12-16, review) the player's own Dismiss while mounted with mount wait on is still the player's: out of the plan
    R3.call(me3, 'Quill')
    heard = {}
    R3.dismissMate(me3, mate)
    check(e3.out == 0 and e3.away == nil and (not on or heard[1] == 'Quill'), 'the player\'s Dismiss while riding: not taken for a mount wait')
    mounted = false
    R3.call(me3, 'Quill')
    check(e3.out == 1 and e3.away == nil, 'called again: no longer waiting')
    local leaves, engaged = 0, true
    function quill:getPartyLeader() return me3 end
    function quill:isEngaged() return engaged end
    BotLeaveParty = function() leaves = leaves + 1 end
    R3.dismissMate(me3, mate)
    check(leaves == 0 and W3.told[#W3.told] == '[Recruit] Quill will leave the party after combat.',
        'dismiss while fighting: explain the wait without sending a leave')
    check(e3.out == 0 and e3.away == nil and heard[1] == 'Quill', 'the player\'s own Dismiss: the line-up is told')
    -- (2026-12-16, review) called back while it is still in the party (leaving after a fight): the line-up takes it back
    local back = {}
    xi.alliance.form.calledBack = function(player, id, name) back[#back + 1] = name return true end
    local cameBack = R3.call(me3, 'Quill')
    check(e3.out == 1 and (not on or (back[1] == 'Quill' and cameBack == true)) and (on or #back == 0),
        'called back while leaving: it stays and the line-up is told (plans only)')
    xi.alliance.form.calledBack = nil
    heard = {}
    engaged = false
    R3.dismiss(me3, 'Quill', nil, 'venture')
    check(leaves == 1 and W3.told[#W3.told] == '[Recruit] Quill goes home.', 'dismiss out of combat: send one leave and keep the usual message')
    check((not on or e3.away == 'venture') and #heard == 0, 'a venture: waiting, not out of the plan')
    R3.call(me3, 'Quill')
    R3.release(me3, 'Quill')
    check(heard[1] == 'Quill', 'release: out of the plan')
    xi.alliance, xi.effect = nil, nil
end

-- one line for all who are refused for one reason, however many are called
do
    local R6, W6 = boot(mySrc, false, 'mine_off8')
    local me6 = entity(W6, 21, 'Sprinkles')
    for i, name in ipairs({ 'Ann', 'Ben', 'Cid' }) do
        local id = 17000070 + i
        W6.bots[id] = { online = false, name = name, zone = 102 }
        R6.loadState()[id] = { owner = 21, name = name, out = 0 }
    end

    local callTimer = require('modules/custom/lua/call_timer')
    local refusal = callTimer.refusal
    callTimer.refusal = function(player, id) return id == 17000072 and "can't join you." or "can't reach you." end
    W6.told = {}
    check(R6.call(me6, 'all', true) == false and #W6.told == 2 and W6.told[1] == "[Recruit] Ann, Cid can't reach you." and
        W6.told[2] == "[Recruit] Ben can't join you.", 'refused: one line per reason')
    callTimer.refusal = refusal
end

-- ---------------------------------------------------------------- 4. (2026-12-17, the owner) two squadmates never have one name: a bot
-- player whose name is on one of the player's cards is not recruited (squad.lua xi.squad.nameFree)
do
    local squadSrc = readAll(root .. '/modules/custom/lua/squad.lua'):gsub('\r\n', '\n')
    local from = assert(squadSrc:find('xi.squad.nameFree = function', 1, true))
    local nameFree = squadSrc:sub(from, select(2, squadSrc:find('\nend\n', from, true)))
    local R4, W4 = boot(mySrc, true, 'mine_on6')
    assert(loadstring(nameFree))()
    local me4 = entity(W4, 21, 'Sprinkles')
    W4.bots[17000050] = { online = true, name = 'Koten', zone = 230 }
    me4.party = { me4, entity(W4, 17000050, 'Koten') }
    W4.mates[1] = { charid = 21, slot = 1, name = 'koten', race = 1, face = 1, mjob = 1, sjob = 0 }
    check(R4.add(me4, 'Koten') == false and R4.loadState()[17000050] == nil and #GetSquad(21) == 1 and
        W4.told[#W4.told] == '[Recruit] You already have a squadmate named koten. Rename that one first (!squad rename <slot> <name>), then recruit Koten.',
        'recruit: the name is on a card already: refused, nothing is changed: ' .. tostring(W4.told[#W4.told]))
    -- (another player's squadmate of that name is no matter)
    W4.mates[1].charid = 22
    check(R4.add(me4, 'Koten') == true and #GetSquad(21) == 1 and GetSquad(21)[1].name == 'Koten', 'another player has a squadmate of that name: recruited, with its card')

    -- a recruit from before cards, or one whose card was deleted: its card waits while the name is taken, told once
    local R5, W5 = boot(mySrc, true, 'mine_on7')
    assert(loadstring(nameFree))()
    entity(W5, 21, 'Sprinkles')
    W5.mates[1] = { charid = 21, slot = 1, name = 'Koten', race = 1, face = 1, mjob = 1, sjob = 0 }
    W5.bots[17000050] = { online = false, name = 'Koten', zone = 230 }
    R5.loadState()[17000050] = { owner = 21, at = 1, out = 0, name = 'Koten', mj = 1, ml = 10, sj = 0, sl = 0, ws = {}, mate = 0, rec = 0, built = 0, off = 0, snap = '', g = 0,
        seen = os.time(), on = 'Sprinkles', mn = '', lk = 0 }
    local t = os.time()
    R5.tick(t + 100)
    R5.tick(t + 2000)
    local n = 0
    for _, line in ipairs(W5.told) do
        n = n + (line == '[Recruit] Koten cannot have a card yet: you already have a squadmate named Koten. Rename that one (!squad rename <slot> <name>).' and 1 or 0)
    end

    check(n == 1 and #GetSquad(21) == 1 and R5.loadState()[17000050].owner == 21, 'a recruit without a card: it waits, told once: ' .. table.concat(W5.told, ' | '))
    W5.mates[1].name = 'Zelda'
    R5.tick(t + 4000)
    check(#GetSquad(21) == 2 and R5.loadState()[17000050].mate ~= 0, '... and gets its card once the name is free')
end

-- All five bodies are ready on the same login pass. Their character IDs used to decide who joined first.
do
    local squad = readAll(string.format('%s/modules/custom/lua/squad.lua', root)):gsub('\r\n', '\n')
    local first = assert(squad:find('local orderSeen =', 1, true))
    local ordered = assert(squad:find('local function orderedSquad(', first, true))
    local last = select(2, squad:find('\nend\n', ordered, true))
    local order = assert(loadstring(string.format('%s\nreturn orderedSquad', squad:sub(first, last))))
    local function restore(ranks, expected, tag)
        loginHook = nil
        local R, W = boot(mySrc, false, tag)
        local owner = entity(W, 21, 'Owner')
        owner.party = { owner }
        function owner:getZoneID()
            return 230
        end

        xi.squad.orderedSquad = order()
        local reads = 0
        GetSquadOrder = function()
            reads = reads + 1
            return ranks
        end
        R.sync = function()
            return false
        end
        local state = R.loadState()
        for slot, name in ipairs({ 'Aria', 'Bari', 'Cala', 'Delta', 'Echo' }) do
            local id = 17100000 + slot
            W.bots[id] = { online = true, name = name, zone = owner:getZoneID() }
            local body = entity(W, id, name)
            body.getZoneID = owner.getZoneID
            function body:isDead()
                return false
            end

            local card = SaveSquadMate(owner:getID(), slot, { name = name, race = 6, face = 3, mjob = 5, sjob = 3 })
            state[id] =
            {
                owner = owner:getID(), at = slot, out = 1, name = name, mate = card, rec = 0, built = 1, off = 0,
                mj = 5, ml = 30, sj = 3, sl = 15, ws = {}, snap = '', g = 0, seen = os.time(), on = owner:getName(), mn = name, lk = 1539,
            }
        end

        R.saveState()
        R.forgetState()
        local joined = {}
        BotJoinParty = function(id, head)
            assert(head == owner:getID())
            table.insert(joined, id - 17100000)
            table.insert(owner.party, GetPlayerByID(id))
            return true
        end
        super = function() return true end
        function owner:timer() end
        assert(loginHook(owner, false, true))
        assert(loginHook(GetPlayerByID(17100001), false, false))
        check(reads == 0, 'zoning and bots skip the saved login order')
        assert(loginHook(owner, false, false))
        check(reads == 1, 'the player login reads the saved order once')
        R.tick(os.time())
        local actual = table.concat(joined, ',')
        check(actual == expected, string.format('%s: wanted %s, joined %s', tag, expected, actual))
    end

    restore({}, '1,2,3,4,5', 'login_default')
    restore({ [4] = 1, [2] = 2 }, '4,2,1,3,5', 'login_custom')
end

-- Realistic travel: while its owner loads another area it seems to be in nobody's party. It is never put beside
-- its owner; still apart a few seconds later, it makes the way and joins the party where it is
do
    local R, W = boot(mySrc, false, 'apart')
    local owner = entity(W, 21, 'Owner')
    owner.party = { owner }
    owner.getZoneID = function() return 245 end
    owner.getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end
    owner.timer = function() end
    R.sync = function() return false end
    W.bots[17100001] = { online = true, name = 'Aria', zone = 234 }
    local mate = entity(W, 17100001, 'Aria')
    local moved, calls, joins = 0, 0, 0
    mate.getZoneID = function() return 234 end
    mate.isDead = function() return false end
    mate.setPos = function() moved = moved + 1 end
    R.loadState()[17100001] = { owner = 21, at = 1, out = 1, name = 'Aria', mate = SaveSquadMate(21, 1, { name = 'Aria', race = 6, face = 3, mjob = 5, sjob = 3 }),
        rec = 0, built = 1, off = 0, mj = 5, ml = 30, sj = 3, sl = 15, ws = {}, snap = '', g = 0, seen = os.time(), on = 'Owner', mn = 'Aria', lk = 1539 }
    BotJoinParty = function() joins = joins + 1 table.insert(owner.party, mate) return true end
    local T = xi.callTimer or require('modules/custom/lua/call_timer')
    local realistic, arrive, travel = T.realistic, T.arrive, xi.botTravel
    T.realistic = function() return { staysOn = function() end } end
    xi.botTravel = { travelling = function() return false end, onErrand = function() return false end }
    T.arrive = function() calls = calls + 1 return 'travel' end
    local t = os.time() + 100
    R.tick(t)
    R.tick(t + 2)
    check(moved == 0 and calls == 0 and joins == 0, 'realistic travel, apart for a moment: left where it is')
    R.tick(t + 2 + R.APART_S)
    check(moved == 0 and calls == 1 and joins == 1, string.format('... still apart: it makes the way and joins there (%d moved, %d trips, %d joins)', moved, calls, joins))
    owner.party = { owner }
    T.realistic = function() return nil end
    R.tick(t + 200)
    check(moved == 1 and calls == 1, string.format('timed mode: brought at once, as before (%d moved, %d trips, %d joins)', moved, calls, joins))
    T.realistic, T.arrive, xi.botTravel = realistic, arrive, travel
end

print = realPrint
print(string.format('test_squad_recruits_friends: %d passed, %d failed', passed, failed))
if failed > 0 then os.exit(1) end
