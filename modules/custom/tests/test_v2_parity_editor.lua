-- (Squadmates V2, 2026-12-11, mate-body parity P1-P7) the Gambits window and "Apply now" treat a squad mate played by a
-- mate-body as out, as they do a squad-mate trust: gambits_squad.lua mateOut finds the body by its card, the trust-only calls
-- (WS set ledger, avatar switch) are left to the trust, and "!squad reapply <slot> | all" rebuilds a mate-body's rules
-- (gambits_member.lua M.reapplyBodies). Runs the real gambits_squad.lua and gambits_member.lua with stand-ins.
--   luajit test_v2_parity_editor.lua <server root>
local SERVER = assert(arg[1], 'usage: test_v2_parity_editor.lua <server root>')
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function readAll(path)
    local f = io.open(path, 'rb')
    if f == nil then return nil end
    local s = f:read('*a')
    f:close()
    return s
end

-- ---------------------------------------------------------------- the world
local PLAYER_ID, BODY_ID, BOT_ID, TRUST_ID = 5, 16000500, 16000600, 70001
local CARD_SMN, CARD_WAR, CARD_TRUST = 31, 32, 33
local REPLIES, TOLD, SWAPS = {}, {}, {}

xi = {
    msg = { channel = { SYSTEM_3 = 1 } },
    objType = { PC = 1, NPC = 2, MOB = 4, PET = 8, TRUST = 64 },
    job = { WAR = 1, SMN = 15 },
}

local function entity(id, objType, job, zone)
    local e = { id = id, vars = {}, cv = {}, job = job or 1, zone = zone or 100, objType = objType }
    function e:getID() return self.id end
    function e:getName() return 'E' .. self.id end
    function e:getObjType() return self.objType end
    function e:getZoneID() return self.zone end
    function e:getMainJob() return self.job end
    function e:getMainLvl() return 50 end
    function e:getSubJob() return 0 end
    function e:getSubLvl() return 0 end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    function e:setLocalVar(k, v) self.vars[k] = v end
    function e:getCharVar(k) return self.cv[k] or 0 end
    function e:setCharVar(k, v) self.cv[k] = v end
    function e:getGambitsEnabled() return true end
    function e:getMP() return 100 end
    function e:getMaxMP() return 200 end
    function e:getPet() return nil end
    function e:printToPlayer(text) TOLD[#TOLD + 1] = text end
    return e
end

local player = entity(PLAYER_ID, xi.objType.PC)
local body = entity(BODY_ID, xi.objType.PC, xi.job.SMN)          -- plays CARD_SMN
local otherBody = entity(BODY_ID + 1, xi.objType.PC, 1)          -- plays CARD_WAR, in another zone
otherBody.zone = 200
local bot = entity(BOT_ID, xi.objType.PC)                         -- an invited bot, no card
local trust = entity(TRUST_ID, xi.objType.TRUST)                  -- CARD_TRUST as a squad-mate trust
trust.vars.SQUAD_ID = CARD_TRUST
local party = { player, body, otherBody, bot }
function player:getParty() return party end
function player:getPartyWithTrusts()
    local out = {}
    for _, m in ipairs(party) do out[#out + 1] = m end
    out[#out + 1] = trust
    return out
end

local CARDS = { [BODY_ID] = CARD_SMN, [BODY_ID + 1] = CARD_WAR }
local CARD_OF, SETTINGS_ID
xi.v2 = { member = {
    cardOf = function(e) local id = type(e) == 'number' and e or e:getID() if CARDS[id] then return CARDS[id], PLAYER_ID end return nil end,
    settingsId = function(e, leader) local id = e:getID() if CARDS[id] and (leader == nil or leader:getID() == PLAYER_ID) then return CARDS[id] end return id end,
} }
CARD_OF, SETTINGS_ID = xi.v2.member.cardOf, xi.v2.member.settingsId
function BotIsBot(id) return id >= 16000000 end
function GetSquad() return {
    { id = CARD_SMN, slot = 1, name = 'Sid', mjob = xi.job.SMN },
    { id = CARD_WAR, slot = 2, name = 'Wally', mjob = 1 },
    { id = CARD_TRUST, slot = 3, name = 'Tess', mjob = 1 },
} end

-- the modules the requests load: stand-ins that record what they are asked
local Smn = { KEEP = 9, NONE = 10, AVATARS = { 'CARBUNCLE', 'IFRIT', 'SHIVA', 'GARUDA', 'TITAN', 'RAMUH', 'LEVIATHAN', 'FENRIR' } }
function Smn.getRules() return {} end
function Smn.getSettings() return { engage = true, rage = 0, ward = 0, between = 0, idle = false, ruleSwitch = true, switchAll = false } end
function Smn.setSettings() return true end
function Smn.choiceVar(id) return 'SQUAD_AVATAR_' .. id end
function Smn.live(m) return { avatar = 'GARUDA', mp = m:getMP(), maxmp = m:getMaxMP() } end
function Smn.engineReady() return true end
function Smn.setChoice(p, id, name, idx, out) Smn.lastOut = out p:setCharVar('SQUAD_AVATAR_' .. id, idx or 0) return 'ok' end
package.loaded['modules/custom/lua/squad_summoner'] = Smn
package.loaded['modules/custom/lua/bots_pets'] = { swapTo = function(e, name) SWAPS[#SWAPS + 1] = { e = e, name = name } return true end }

local Wx = { FIRST_SLOT = 4, LAST_SLOT = 15, applied = {} }
function Wx.get() return { [4] = 12500, [5] = 12600 } end
function Wx.check() return {}, { [5] = 'Rare: the outfit wears one' } end
function Wx.count() return 2 end
function Wx.engineReady() return true end
function Wx.setPiece() return true end
function Wx.clear() end
function Wx.liveApply(_, _, t) Wx.applied[#Wx.applied + 1] = t end
package.loaded['modules/custom/lua/squad_wsset'] = Wx
function SquadWsSetInfo() return { active = true } end
function GetSquadItemInfo(id) return { name = 'item' .. id } end

local Pw = { applied = {} }
function Pw.get() return { 21 } end
function Pw.name() return 'Fast_Blade' end
function Pw.engineReady() return true end
function Pw.set() return true end
function Pw.apply(_, e) Pw.applied[#Pw.applied + 1] = e return 1, 1 end
package.loaded['modules/custom/lua/squad_ws_pref'] = Pw

local G = dofile(SERVER .. '/modules/custom/lua/gambits_squad.lua')
function G.reply(_, ...) REPLIES[#REPLIES + 1] = { ... } end

local function ask(line)
    REPLIES = {}
    G.handle(player, line)
    return REPLIES
end

local function first(kind)
    for _, r in ipairs(REPLIES) do
        if r[2] == kind then return r end
    end
    return nil
end

-- ---------------------------------------------------------------- P1/P4: the preferred WS list
ask('wpg 1 1')
check(first('wp') and first('wp')[6] == 1, 'P1: a mate-body playing the card counts as out (wp "out" 1)')
ask('wps 2 1 21')
check(Pw.applied[#Pw.applied] == body, 'P4: a new preferred list is put on the mate-body at once')
ask('wpg 3 2')
check(first('wp') and first('wp')[6] == 0, 'P1: a mate-body in another zone is not out')
ask('wpg 4 3')
check(first('wp') and first('wp')[6] == 1, 'P1: a squad-mate trust is still found first, as before')

-- ---------------------------------------------------------------- P1/B: the WS gear set
Wx.applied = {}
ask('wxg 5 1')
local wx = first('wx')
check(wx and wx[6] == 1 and wx[8] == 1, 'WS set: a mate-body is out and its set is in effect (a piece passes)')
ask('wxs 6 1 4 12500')
check(#Wx.applied == 0, 'WS set: nothing is pushed into a trust ledger for a mate-body (it reads the set at its weapon skill)')
ask('wxs 7 3 4 12500')
check(Wx.applied[1] == trust, 'WS set: a trust still gets the set pushed at once')
ask('wxc 8 1')
check(#Wx.applied == 1, 'WS set: clearing it pushes nothing for a mate-body')

-- ---------------------------------------------------------------- P6: the Summoner section
ask('smg 9 1')
local smn = first('smn')
check(smn and smn[12] == 1 and smn[13] == 'GARUDA', 'P6: the Summoner section shows the mate-body as out with its avatar')
SWAPS = {}
ask('sms 10 1 2 1 0 0 0 0 1')
check(Smn.lastOut == nil, 'P6: the trust-only switch is not asked to act on a mate-body')
check(#SWAPS == 1 and SWAPS[1].e == body and SWAPS[1].name == 'IFRIT', 'P6: a fixed avatar is called by the mate-body at once')
check(player.cv['SQUAD_AVATAR_' .. CARD_SMN] == 2, 'P6: the choice is stored on the card')
SWAPS = {}
ask('sms 11 1 9 1 0 0 0 0 1')
check(#SWAPS == 0, 'P6: Keep: nothing is called')

-- (2026-12-21) the last field: the Blood Pact rules of the set it runs. A mate on the Stock set has the Stock set's (it said 0,
-- and the section showed settings and old pact rules that do nothing)
do
    local before = package.loaded['modules/custom/lua/squad_rulesets']
    local pact, cure = { on = true, action = { 'pact', 'BURST' } }, { on = true, action = { 'family', 'CURE' } }
    local own = { rules = { pact, cure, { on = false, action = { 'pact', 'HASTEGA' } } } }
    local pick, asked = { num = 0, hash = 0, kind = 'stock' }, nil
    package.loaded['modules/custom/lua/squad_rulesets'] =
    {
        pactReady = function() return true end,
        resolve = function() return pick.num == 21 and own or nil end,
        choice = function(_, member) asked = member return pick end,
        findChosen = function(num) return num == 21 and own or nil end,
        stockSet = function(_, kind) return { rules = kind == 'alliance' and { pact, pact, pact } or { pact, pact, cure } } end,
    }
    ask('smg 91 1')
    check(first('smn')[19] == 2, 'pact rules: a mate on the Stock set has the Stock set\'s')
    check(asked == body, 'pact rules: asked for the member that is out (its plan and alliance count)')
    pick = { num = 13, hash = 5, kind = 'stock' }
    ask('smg 92 1')
    check(first('smn')[19] == 2, 'pact rules: a chosen set that is gone: the Stock set it falls back to')
    pick = { num = 21, hash = 5, kind = 'stock' }
    ask('smg 93 1')
    check(first('smn')[19] == 1, 'pact rules: a set of its own: that set\'s, without the rules that are off')
    pick = { num = 0, hash = 0, kind = 'alliance' }
    ask('smg 94 1')
    check(first('smn')[19] == 3, 'pact rules: in an alliance the Stock Alliance set\'s')
    package.loaded['modules/custom/lua/squad_rulesets'] = before
end

-- ---------------------------------------------------------------- P2/P3: Apply now
local M = { }
do
    -- gambits_member.lua's reapply part, run on its own (the rest of the file needs the squad)
    xi.squad = { MEMBER_SLOT_ME = 99, MEMBER_SLOT_BOTS = 100, alliancesOn = function() return true end } -- (alliances switched on)
    local okM, mod = pcall(dofile, SERVER .. '/modules/custom/lua/gambits_member.lua')
    M = okM and type(mod) == 'table' and mod or {}
    xi.v2.member.cardOf, xi.v2.member.settingsId = CARD_OF, SETTINGS_ID -- (the real v2/member.lua came in with it)
    check(okM, 'gambits_member.lua loads: ' .. tostring(mod))
end

if type(M.reapplyBodies) == 'function' then
    TOLD = {}
    local handled, n = M.reapplyBodies(player, '1')
    check(handled == true and n == 1 and body.vars.GAMBIT_REBUILD == 1, 'P2: Apply now for slot 1 rebuilds its mate-body at once')
    check(TOLD[1] and TOLD[1]:find('takes its new settings now', 1, true), 'P2: ... and says so: ' .. tostring(TOLD[1]))
    handled = M.reapplyBodies(player, '3')
    check(handled == false, 'P2: a trust slot goes on to the trust re-call (not handled here)')
    handled, n = M.reapplyBodies(player, nil)
    check(handled == true and n == 2 and body.vars.GAMBIT_REBUILD == 2 and otherBody.vars.GAMBIT_REBUILD == 1,
        'P2: Apply all rebuilds every V2 card without a second pass through Trust handling')
    check(bot.vars.GAMBIT_REBUILD == nil, 'P2: an invited bot (no card) is not a mate-body')
    check(M.reapplyBodies(player, '99') == false and M.reapplyBodies(player, '9') == false, 'P2: "me" and an empty slot: not handled')
    check(xi.squad.botAway(player, '1', 'reapply') == true and body.vars.GAMBIT_REBUILD == 3, 'P2: squad.lua\'s hook takes the mate-body slot')
    check(xi.squad.botAway(player, '1') == false, 'P2: the hook without the reapply action changes nothing (other commands)')
end

-- A card ID can match a real party member's character ID. Only the player's own card is a match.
do
    local visitor = entity(CARD_SMN, xi.objType.PC, xi.job.WAR)
    table.insert(party, 1, visitor)
    Pw.applied = {}
    ask('wps 12 1 21')
    check(Pw.applied[#Pw.applied] == body, 'active Gambits on a second player do not intercept a card setting')
    function visitor:getGambitsEnabled()
        return false
    end

    Pw.applied = {}
    ask('wps 13 1 21')
    check(Pw.applied[#Pw.applied] == body, 'a second player with Gambits off is not a mate either')
    body.zone = 200
    ask('wpg 14 1')
    check(first('wp') and first('wp')[6] == 0, 'a different player does not make an absent mate look present')
    body.zone = player.zone
    table.remove(party, 1)
end

-- ---------------------------------------------------------------- botsec1: an invited bot has the same sections
-- (owner 12-11: invited bots have the same Gambits functions as a mate-body; gambits_member.lua lists the party's bots)
if type(xi.squad.extraMembers) == 'function' then
    xi.v2.wsset = {}
    bot.job = xi.job.SMN
    bot.carry = { [12500] = 1 }
    function bot:getItemCount(id) return self.carry[id] or 0 end
    ask('hello 20')
    local helloText = ''
    for _, r in ipairs(REPLIES) do for _, v in ipairs(r) do helloText = helloText .. tostring(v) .. ' ' end end
    check(helloText:find('botsec1', 1, true) ~= nil, 'botsec1: the server offers the sections for bots (with v2/wsset.lua loaded)')

    ask('smg 21 ' .. BOT_ID)
    check(first('smn') ~= nil and first('err') == nil, 'botsec1: the Summoner section answers for a bot of the party')
    SWAPS, Smn.lastOut = {}, 'unset'
    ask('sms 22 ' .. BOT_ID .. ' 4 1 0 0 0 0 1')
    check(player.cv['SQUAD_AVATAR_' .. BOT_ID] == 4, 'botsec1: the bot\'s avatar choice is stored under its character id (bots_pets.lua reads it there)')
    check(Smn.lastOut == nil and #SWAPS == 1 and SWAPS[1].e == bot and SWAPS[1].name == 'GARUDA', 'botsec1: a fixed avatar is called by the bot, never through the trust switch')
    ask('smg 23 99')
    check(first('err') and first('err')[3] == 'notmate', 'botsec1: never for your own character')

    Wx.applied = {}
    ask('wxg 24 ' .. BOT_ID)
    local probs = {}
    for _, r in ipairs(REPLIES) do if r[2] == 'wxp' then probs[r[3]] = r[7] end end
    check(probs[4] == '-', 'botsec1: a set piece the bot carries passes')
    check(tostring(probs[5]):find('Rare', 1, true) ~= nil, 'botsec1: the set\'s own rules come first (Rare)')
    Wx.check = function() return {}, {} end
    ask('wxg 25 ' .. BOT_ID)
    probs = {}
    for _, r in ipairs(REPLIES) do if r[2] == 'wxp' then probs[r[3]] = r[7] end end
    check(tostring(probs[5]):find('does not carry', 1, true) ~= nil, 'botsec1: a piece the bot does not carry is named (nothing is issued to a bot)')
    ask('wxs 26 ' .. BOT_ID .. ' 4 12500')
    check(#Wx.applied == 0, 'botsec1: nothing is pushed into a trust ledger for a bot')
    xi.v2.wsset = nil
    ask('smg 27 ' .. BOT_ID)
    check(first('err') and first('err')[3] == 'notmate', 'botsec1: a server without v2/wsset.lua keeps the old refusal')
end

local sq = readAll(SERVER .. '/modules/custom/lua/squad.lua') or ''
check(sq:find("xi.squad.botAway(player, arg1, action)", 1, true) ~= nil, 'P2: squad.lua passes the reapply action to the hook')
local gm = readAll(SERVER .. '/modules/custom/lua/gambits_member.lua') or ''
check(gm:find("tostring(bot:getLocalVar('GAMBIT_REBUILD'))", 1, true) ~= nil, 'P3: GAMBIT_REBUILD is part of the settings key (the rules are built again)')

print(string.format('test_v2_parity_editor: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
