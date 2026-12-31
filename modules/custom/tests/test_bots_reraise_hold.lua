-- Getting up (2026-12-15, the owner; round 7's Reraise hold before it): when a fallen member takes a Raise or its own Reraise.
-- One squad setting (SQUAD_GETUP on the player: not chosen, on my call, at once, when safe; not chosen is when safe in an
-- alliance and at once in a plain party) with an exception per member
-- ([Squad]ReraiseHold on its character: as the squad, on my call, at once, when safe; round 7's "hold" = 1 = on my call).
-- "When safe": once no monster fights the player's party or alliance within GETUP_SAFE_RADIUS yalms of where it lies
-- (SquadPartyFoes). "/p get up" always brings it up; its player standing again in another area ends the wait; with alliances
-- switched off every offer is taken at once. The decision is cut out of bots.lua (xi.bots.getUpMode, xi.bots.reraiseHold) and run
-- on stand-ins as state over time, one turn a second.
--   luajit test_bots_reraise_hold.lua <server root>
local root = assert(arg[1], 'usage: test_bots_reraise_hold.lua <server root>')
local passed = 0
local failed = 0

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()

    return (text:gsub('\r\n', '\n'))
end

local text = readAll(root .. '/modules/custom/lua/bots.lua')
local a = assert(text:find('xi.bots.RERAISE_HOLD_VAR = ', 1, true), 'start not found')
local _, b = text:find('-- (end of the Reraise hold)', a, true)
assert(b, 'end not found')

local alliancesOn = true
xi = { bots = {}, v2 = { party = { alliancesOn = function() return alliancesOn end } } }
assert((loadstring or load)(text:sub(a, b), '=bots.lua (Getting up)'))()

-- monsters fighting the party or alliance, by their distance from the fallen member
local foes = {}
SquadPartyFoes = function(_, _, _, _, radius)
    local n = 0
    for _, d in ipairs(foes) do
        n = n + (d <= radius and 1 or 0)
    end

    return n, n > 0 and 'Byakko' or '', 0
end

local function entity(vars)
    local e = { vars = vars or {}, zone = 100, alive = false }
    e.getCharVar = function(_, key)
        return e.vars[key] or 0
    end

    e.getZoneID = function()
        return e.zone
    end

    e.isAlive = function()
        return e.alive
    end

    e.getPos = function()
        return { x = 0, y = 0, z = 0 }
    end

    return e
end

local player = entity()
player.alive = true
player.kind = 2 -- (checkSoloPartyAlliance: 0 solo, 1 party, 2 alliance)
player.checkSoloPartyAlliance = function()
    return player.kind
end

local function squad(word)
    player.vars.SQUAD_GETUP = ({ default = 0, call = 1, now = 2, safe = 3 })[word]
end

local function member(own)
    return entity({ ['[Squad]ReraiseHold'] = own })
end

-- turns of 1 s: how many of n it stays down, offer standing
local function down(bot, st, n)
    local count = 0
    for _ = 1, n do
        count = count + (xi.bots.reraiseHold(bot, st, true, false, player) and 1 or 0)
    end

    return count
end

-- ---------------------------------------------------------------- not chosen: by situation (the owner, 2026-12-15)
squad('default')
local bot, st = member(), { hadReraise = true }
foes = { 5 }
check(xi.bots.getUpMode(bot, player) == 'safe' and xi.bots.squadGetUp(player) == 'safe' and not xi.bots.squadGetUpChosen(player),
      'not chosen, in an alliance: when safe')
player.kind = 1
check(xi.bots.getUpMode(bot, player) == 'now' and xi.bots.reraiseHold(bot, st, true, true, player) == false,
      'not chosen, a plain party: at once, as the release does')
player.kind = 0
check(xi.bots.getUpMode(bot, player) == 'now', 'not chosen, alone: at once')
squad('safe')
check(xi.bots.getUpMode(bot, player) == 'safe' and xi.bots.squadGetUpChosen(player), 'chosen "when safe" (3): when safe in a plain party too')
squad('call')
player.kind = 2
check(xi.bots.getUpMode(bot, player) == 'call', 'chosen "on my call": in an alliance too')
player.vars.SQUAD_GETUP = nil
check(xi.bots.getUpMode(bot, player) == 'safe' and not xi.bots.squadGetUpChosen(player), 'nothing stored: not chosen')

-- ---------------------------------------------------------------- when safe
squad('safe')
bot, st = member(), { hadReraise = true }
foes = { 5 }
check(xi.bots.getUpMode(bot, player) == 'safe', 'when safe')
check(xi.bots.reraiseHold(bot, st, false, true, player) == false, 'falls; no offer yet (it comes a few seconds later): nothing to keep')
check(down(bot, st, 20) == 20 and st.getUpWait == 'safe' and st.ownReraise == true,
      'its own Reraise, the monster still on the alliance 5 yalms off: down for 20 s')
foes = { 45 }
check(xi.bots.reraiseHold(bot, st, true, false, player) == false and st.getUpWait == nil,
      'the monster beyond ' .. xi.bots.GETUP_SAFE_RADIUS .. ' yalms (gone, or fighting nobody of the alliance): it gets up')
-- a Raise cast in the middle of the fight (the Byakko case): kept open too
bot, st = member(), { hadReraise = false }
foes = { 3 }
xi.bots.reraiseHold(bot, st, false, true, player)
check(down(bot, st, 12) == 12 and st.ownReraise == nil, 'a Raise in the middle of the fight: it waits (12 s) instead of standing up weakened')
foes = {}
check(xi.bots.reraiseHold(bot, st, true, false, player) == false, 'the fight over: it takes the Raise')
-- "/p get up" while the monster is still there
bot, st = member(), { hadReraise = true }
foes = { 3 }
xi.bots.reraiseHold(bot, st, true, true, player)
st.getUp = true
check(xi.bots.reraiseHold(bot, st, true, false, player) == false, '"/p get up": at once, monster or not')
-- nothing near at all: at once
bot, st = member(), { hadReraise = true }
foes = {}
check(xi.bots.reraiseHold(bot, st, true, true, player) == false, 'nothing fights near it: at once')

-- ---------------------------------------------------------------- on my call
squad('call')
bot, st = member(), { hadReraise = true }
foes = {}
check(xi.bots.reraiseHold(bot, st, true, true, player) == true and down(bot, st, 40) == 40 and st.getUpWait == 'call',
      'on my call: nothing near, still down for 40 s')
st.getUp = true
check(xi.bots.reraiseHold(bot, st, true, false, player) == false, '"/p get up": it gets up')
bot, st = member(), { hadReraise = false }
xi.bots.reraiseHold(bot, st, false, true, player)
check(down(bot, st, 10) == 10, 'a Raise on my call: it waits for the call too')

-- ---------------------------------------------------------------- at once
squad('now')
bot, st = member(), { hadReraise = true }
foes = { 2 }
check(xi.bots.reraiseHold(bot, st, true, true, player) == false, 'at once: monster or not, as the release does')

-- ---------------------------------------------------------------- a member's own exception, and the old value
squad('safe')
foes = { 2 }
bot, st = member(2), { hadReraise = true }
check(xi.bots.getUpMode(bot, player) == 'now' and xi.bots.reraiseHold(bot, st, true, true, player) == false,
      'the squad when safe, this one at once: it gets up at once')
squad('now')
bot, st = member(3), { hadReraise = true }
check(xi.bots.getUpMode(bot, player) == 'safe' and xi.bots.reraiseHold(bot, st, true, true, player) == true,
      'the squad at once, this one when safe: it waits while the monster is near')
bot = member(1)
check(xi.bots.getUpMode(bot, player) == 'call', 'round 7\'s "!squad reraise <name> hold" (1): on my call, as it meant')
bot = member(0)
check(xi.bots.getUpMode(bot, player) == 'now', '0: as the squad (at once here)')
squad('safe')

-- ---------------------------------------------------------------- the offer itself
-- its own Reraise offered 8 s after the fall (the death state begins first): no offer, nothing kept; then kept
bot, st = member(), { hadReraise = true }
foes = { 4 }
local early = false
for turn = 1, 8 do
    early = xi.bots.reraiseHold(bot, st, false, turn == 1, player) or early
end
check(early == false and down(bot, st, 30) == 30 and st.ownReraise == true, 'its offer comes 8 s after the fall: then it waits')
-- its own offer lapses, then somebody's Raise: that one is a Raise
xi.bots.reraiseHold(bot, st, false, false, player)
xi.bots.reraiseHold(bot, st, true, false, player)
check(st.ownReraise == nil and st.getUpWait == 'safe', 'after its own offer lapsed, the next offer is a Raise (and waits as well)')
-- a new fall starts over
xi.bots.reraiseHold(bot, st, false, true, player)
check(st.offerSeen == nil and st.ownGone == nil, 'a new fall forgets the last offer')

-- its player stands again in another area (back at the Home Point): it releases and comes along
bot, st = member(), { hadReraise = true }
foes = { 2 }
check(xi.bots.reraiseHold(bot, st, true, true, player) == true, 'waiting while its player stands beside it')
player.zone = 234
check(xi.bots.reraiseHold(bot, st, true, false, player) == false and st.releaseNow == true and st.releaseBack == true,
      'its player back at the Home Point: it releases and comes along')
player.zone = 100

-- ---------------------------------------------------------------- (2026-12-16) plans: the Defaults row After a Raise
-- an order or a tactic first, then the member's own After a Raise in the plan ([Ally]GetUp_<id> on the player), then the
-- Defaults' row; without a standing value (no plans) as before
local planned, ordered = {}, {}
xi.alliance = { calls = {
    planValue = function(who, _, key) return key == 'getup' and planned[who] or nil end,
    ordered = function(_, who) return ordered[who] == true end,
} }
squad('call')
bot = member(2)
bot.getID = function() return 77 end
planned[bot] = 'safe'
check(xi.bots.getUpMode(bot, player) == 'safe', 'plans: the Defaults row (getup safe) before the squad\'s own and the old exception')
player.vars['[Ally]GetUp_77'] = 1
check(xi.bots.getUpMode(bot, player) == 'call', 'plans: its own After a Raise in the plan before the Defaults row')
ordered[bot] = true
check(xi.bots.getUpMode(bot, player) == 'safe', 'plans: an order or a tactic before its own')
planned[bot] = nil
check(xi.bots.getUpMode(bot, player) == 'now', 'no standing value (plans off): as before (its old exception, now)')
-- (review finding 1) a squadmate's body: its exception is kept under its squad row id (alliance_members.lua S.settingsId),
-- not the body's own id
ordered[bot], planned[bot], player.vars['[Ally]GetUp_77'] = nil, 'safe', nil
xi.alliance.memberSettings = { settingsId = function(_, who) return who == bot and 5 or who:getID() end }
player.vars['[Ally]GetUp_5'] = 1
check(xi.bots.getUpMode(bot, player) == 'call', 'plans: a squadmate body (id 77, squad row 5) reads its exception by its row id')
xi.alliance, player.vars['[Ally]GetUp_5'] = nil, nil
squad('default')

-- ---------------------------------------------------------------- the switches
alliancesOn = false
bot, st = member(1), { hadReraise = true }
foes = { 2 }
check(xi.bots.getUpMode(bot, player) == 'now' and xi.bots.reraiseHold(bot, st, true, true, player) == false,
      'alliances switched off: at once whatever is set')
alliancesOn = true
SquadPartyFoes = nil
bot, st = member(), { hadReraise = true }
check(xi.bots.reraiseHold(bot, st, true, true, player) == false, 'an older map server without SquadPartyFoes: when safe means at once')

io.write(string.format('test_bots_reraise_hold: %d passed, %d failed\n', passed, failed))
if failed > 0 then
    os.exit(1)
end
