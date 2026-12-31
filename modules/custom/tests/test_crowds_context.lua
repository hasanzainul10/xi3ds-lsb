-- Run from the server root under LuaJIT. No player data or saved dialogue is used.
dofile('scripts/enum/zone.codegen.lua')
local z = xi.zone
local here = z.PORT_WINDURST
local badTrip = 'lv27 looking for people to travel to Windy'
local badJob = 'Looking for MNS? SMNs?'
local good = 'Looking for SMNs?'
local pool =
{
    say     = { badTrip, good },
    pairs   = { { badTrip, 'wrong answer' }, { 'first half', badJob }, { 'ready?', 'lets go' } },
    shout   = { badJob, badTrip, good },
    react   = { badTrip, good },
    ls      = { badTrip },
    outpost = { badJob, good },
}
local original = loadfile
loadfile = function(path, ...)
    if path == 'modules/custom/lua/crowds_chat_ai.lua' then
        return function()
            return pool
        end
    end

    return original(path, ...)
end
package.loaded['modules/custom/lua/crowds_config'] = { chat_ai = true }
package.loaded['modules/custom/lua/bots_trade'] = {}
package.loaded['modules/custom/lua/crowds_pack'] = { SHOUT = {}, line = function() return nil end }
package.loaded['modules/custom/lua/bots_dialogue_data'] = { lines = {}, scenes = {} }
local read = io.open
io.open = function(path, ...)
    if path == 'modules/custom/lua/bots_dialogue_state.txt' then
        return nil
    end

    return read(path, ...)
end
local chat = require('modules/custom/lua/crowds_chat')
local dialogue = require('modules/custom/lua/bots_dialogue')
local checks = 0
local function eq(actual, expected, name)
    assert(actual == expected, string.format('%s expected %s, got %s', name, tostring(expected), tostring(actual)))
    checks = checks + 1
end

local messages = {}
local human = {}
function human:getName()
    return 'Leader'
end

function human:getPos()
    return { x = 0, z = 0 }
end

function human:printToPlayer(text)
    messages[#messages + 1] = text
end

local npc = { getPos = human.getPos }
function npc:getZoneID()
    return here
end

function npc:timer(_, fn)
    fn({ getZone = function() return nil end })
end

local bot = { name = 'Mira', job = 'SMN', sub = 'WHM', lvl = 27, x = 0, z = 0, getZoneID = npc.getZoneID }
function bot:getName()
    return self.name
end

function bot:getID()
    return 1
end

function bot:getMainLvl()
    return self.lvl
end

local partner = { name = 'Milo', job = 'THF', lvl = 27, x = 0, z = 0 }
local crowd = { bots = { bot, partner }, chatNextSay = 0 }
local cfg = { chat = true, chatAi = true }
chat.setup({ cfg = cfg, data = { zones = {} }, dist2 = function() return 0 end })
math.random = function(low)
    return low or 0
end
chat.onThink(npc, bot, crowd, here, { human })
eq(chat.shoutLine(bot, here, 'ai'), good, 'recruitment')
eq(chat.sayLine(bot, here), good, 'ambient speech')
eq(chat.sayLine(bot, here, true), good, 'outpost')
eq(messages[1], 'ready?', 'first speaker')
eq(messages[2], 'lets go', 'second speaker')
chat.onTouch(npc, bot, human)
eq(messages[3], good, 'reaction')
eq(chat.sayLine(bot, z.BASTOK_MARKETS), badTrip, 'other city')
eq(chat.shoutLine(bot, z.BASTOK_MARKETS, 'ai'), badTrip, 'cached trip can be reused elsewhere')
pool.shout[2], pool.shout[3] = nil, nil
eq(chat.shoutLine(bot, here, 'ai'), 'SMN27 LFP', 'invalid pool falls back to real job')
local data = require('modules/custom/lua/crowds_chat_data')
data.shout.newbie = { { 'how far is Jeuno from here lol', 1 } }
eq(chat.shoutLine({ lvl = 5, job = 'MNK' }, z.UPPER_JEUNO, 'lfp'), 'any tips for a new MNK?', 'stock line')
eq(chat.shoutLine({ lvl = 5, job = 'MNK' }, here, 'lfp'), 'how far is Jeuno from here lol', 'stock line elsewhere')
local queued = {}
dialogue.queue = function(_, _, text)
    queued[#queued + 1] = text
end
dialogue.pick = function()
    return 'written line'
end
dialogue.activityTag = function()
    return nil
end
dialogue.lsAmbient({ bot })
eq(queued[1], 'written line', 'linkshell rejects same-city trip')
here = z.BASTOK_MINES
dialogue.lsAmbient({ bot })
eq(queued[2], badTrip, 'linkshell uses speaker zone')
pool.ls[1] = badJob
dialogue.lsAmbient({ bot })
eq(queued[3], 'written line', 'linkshell rejects mistaken abbreviation')
cfg.chatAi = false
eq(chat.shoutLine(bot, here, 'ai'), 'SMN27 LFP', 'AI disabled')
print(string.format('%d crowd context checks passed', checks))
