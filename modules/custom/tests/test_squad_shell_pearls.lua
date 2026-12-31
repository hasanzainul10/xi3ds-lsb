-- Squad mates on your linkshell with a real pearl (modules/custom/lua/squad_shell.lua, 2026-12-19): a squad mate's body
-- that took your pearl is a member, the lines go to that linkshell, and its AI answers are said by the body itself.
--   python dev/coop-tests/run_lua.py modules/custom/tests/test_squad_shell_pearls.lua <server folder>
local root = (arg and arg[1]) or '.'
local checks, failed = 0, 0
local function check(ok, what)
    checks = checks + 1
    print((ok and 'ok   ' or 'FAIL ') .. what)
    if not ok then failed = failed + 1 end
end

local clock = 1800000000
os.time = function() return clock end

local chars, worn, bots = {}, {}, {}
local function entity(id, name, bot)
    local e = { id = id, name = name, vars = {}, lvars = {}, heard = {}, timers = {}, party = {} }
    function e:getID() return self.id end
    function e:getName() return self.name end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:setCharVar(k, v) self.vars[k] = v end
    function e:getLocalVar(k) return self.lvars[k] or 0 end
    function e:setLocalVar(k, v) self.lvars[k] = v end
    function e:getObjType() return 1 end
    function e:getParty() return self.party end
    function e:getEquippedItem(slot) return nil end
    function e:printToPlayer(text, channel, from) self.heard[#self.heard + 1] = { text = text, channel = channel, from = from } end
    function e:timer(ms, fn) self.timers[#self.timers + 1] = fn end
    chars[id] = e
    bots[id] = bot or nil
    worn[id] = { 0, 0 }
    return e
end

function GetPlayerByID(id) return chars[id] end
function BotIsBot(id) return bots[id] == true end
function WornLinkshells(id) return chars[id] and { ls1 = worn[id][1], ls2 = worn[id][2] } or nil end
local squad = { { id = 7, slot = 1, name = 'Mira', mjob = 3, nation = 1 }, { id = 9, slot = 2, name = 'Kyo', mjob = 4, nation = 2 } }
function GetSquad() return squad end

local cards = { [104] = { 7, 1 } } -- body 104 is Mira (mate 7) of Hurami (1)
local lsSaid, overheard = {}, {}
xi = {
    objType = { PC = 1 },
    squad = { outIds = function() return { [7] = true } end },
    v2 = { member = { cardOf = function(id) local c = cards[id] if c then return c[1], c[2] end return nil end } },
    bots = {
        lsSay = function(id, ls, text) lsSaid[#lsSaid + 1] = { id = id, ls = ls, text = text } return worn[id][1] == ls or worn[id][2] == ls end,
        lsOverheard = function(id, ls, text) overheard[#overheard + 1] = { id = id, ls = ls, text = text } end,
    },
}

local S = dofile(root .. '/modules/custom/lua/squad_shell.lua')
local hurami = entity(1, 'Hurami')
local mira = entity(104, 'Mira', true)
local aldric = entity(101, 'Aldric', true)
hurami.party = { hurami, mira }

-- without a pearl: as before
worn[1] = { 0, 500 }
hurami.getEquippedItem = function(_, slot) return slot == 17 and {} or nil end
check(S.channel(hurami) == 27, 'no squad pearl yet: the first linkshell you wear, as before')

-- the body takes a pearl of linkshell 501
check(S.bodyTookPearl(104, 501) == true, 'a squad mate\'s body taking your pearl is noticed')
check(hurami:getCharVar('SQUAD_SHELL_7') == 1 and hurami:getCharVar('SQUAD_SHELL_LSID') == 501, 'Mira is on your linkshell, which is 501')
check(S.bodyTookPearl(101, 501) == false, 'any other bot is no squad mate here')
check(S.channel(hurami) == nil, 'you do not wear 501: nothing is said (not on another linkshell)')
worn[1] = { 501, 500 }
check(S.channel(hurami) == 5, 'you wear 501 as linkshell 1: its lines go there')
worn[1] = { 500, 501 }
check(S.channel(hurami) == 27, 'as linkshell 2: there')
check(S.heardOn(hurami, 501) and not S.heardOn(hurami, 500) and S.heardOn(hurami, 0), 'your lines on 501 are for the squad; on 500 not')
check(S.speaksFor(hurami, 104) and not S.speaksFor(hurami, 101), 'the squad answers for Mira\'s body, not for other bots')
check(S.pearlLine(104, 'welcome', { name = 'Brina' }):find('Brina', 1, true) ~= nil, 'Mira\'s pearl lines are in the squad\'s voice')
check(S.pearlLine(101, 'welcome', {}) == nil, 'other bots keep their own lines')

-- New squadmates are PCs. The Classic Trust list is empty and the body may use a different name.
xi.squad.outIds = function()
    return {}
end
mira.name = 'Miraa'
local active = { 'Mira' }
xi.recruits = {
    matesOut = function(player)
        assert(player == hurami)
        return active, { Miraa = true }
    end,
}
local requests = {}
xi.squad.shellToAI = function(player, text)
    if player:getCharVar('SQUAD_CHAT_OFF') == 1 then
        return false
    end
    table.insert(requests, text)
    return true
end
local idle = hurami.timers[1]
hurami.timers = {}
S.onPlayerChat(hurami, 'Mira, where next?')
check(#requests == 1 and requests[1] == 'Mira, where next?', 'a V2-only party sends the line to squad chat')
check(#hurami.timers == 0 and S.channelForReply(hurami, 'Mira') == 27, 'one squad answer on LS2 with no extra written reply')
clock = clock + S.QUIET_AFTER_YOU + 1
idle(hurami)
check(#hurami.heard == 0, 'a present V2 mate does not send an away line')
hurami.timers = {}
local before = #requests
hurami:setCharVar('SQUAD_CHAT_OFF', 1)
S.onPlayerChat(hurami, 'Mira, hi!')
check(#requests == before and #hurami.timers == 1, 'the AI can still decline and use the existing written reply')
hurami:setCharVar('SQUAD_CHAT_OFF', 0)
hurami.timers = {}
active = { 'Kyo' }
S.onPlayerChat(hurami, 'Anyone there?')
check(#requests == before and #hurami.timers == 1, 'an active nonmember does not send an away member to squad chat')
active = { 'Mira' }

-- an AI answer of Mira (out) on the linkshell: said by her body
worn[104] = { 501, 0 }
check(S.sayReal(hurami, 'Mira', 'Valkurm sounds good.') == true, 'Mira\'s AI answer is said by her body')
check(lsSaid[1] and lsSaid[1].id == 104 and lsSaid[1].ls == 501, 'on linkshell 501')
check(overheard[1] and overheard[1].id == 104 and overheard[1].text == 'Valkurm sounds good.', 'the bots on it may answer')
check(S.sayReal(hurami, 'Kyo', 'hello') == false, 'a mate with no body out is shown as before')
worn[104] = { 0, 0 }
check(S.sayReal(hurami, 'Mira', 'hello') == false, 'her body without the pearl: shown as before')

-- she takes it off
S.bodyLeftPearl(104, 501)
check(hurami:getCharVar('SQUAD_SHELL_7') == 0, 'off the pearl: off your linkshell')

print(string.format('%d checks, %d failed', checks, failed))
if failed > 0 then error('test_squad_shell_pearls failed') end
