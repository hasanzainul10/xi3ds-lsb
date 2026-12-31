-----------------------------------
-- Unified gambits (2026-12-05): gambits for your own character, in the spirit of Final Fantasy XII. With !gambits on, the
-- squad mates' gambit engine chooses your spells, job abilities and weapon skills while you play: the same engine and the
-- same rules a squad mate of your job has (your job's squad rules, or a Rule Set you pick for yourself), through your own
-- action rules (your spells, MP, recasts). You keep moving yourself, and what you do yourself goes first: the engine waits
-- a few seconds after any action of yours. In a fight it acts on the monster you fight; out of one, only the support rules
-- run (cures of status, buffs), as for a squad mate.
--   !gambits                 on or off, and the rules in use
--   !gambits on | off
--   !gambits set <number>    a Rule Set of your main job (the Gambits editor's numbers) | !gambits set off
-- The Role / Mode / switches the squad uses are read for you as for a squad mate (stored under your own character id).
-----------------------------------
require('modules/module_utils')
local GM = require('modules/custom/lua/gambits_member')
-----------------------------------
local m = Module:new('gambits_player')

local ON_VAR     = 'GAMBITS_ON' -- char var: 1 while your gambits are on (kept when you zone and log out)
local CHECK_SECS = 2            -- how often the rules are checked against your job, level and settings

local keys = {} -- [char id] = the rules in your engine now (jobs, levels, settings)

local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
if not okR or type(R) ~= 'table' then
    R = nil
end

-- switch the engine on or off for the player as its char var says, and (re)build the rules when anything they depend on
-- changed (or force)
local function apply(player, force)
    local id = player:getID()
    if player:getCharVar(ON_VAR) ~= 1 then
        keys[id] = nil
        if player:getGambitsEnabled() then
            player:setGambitsEnabled(false)
        end

        player:setLocalVar('GAMBIT_MANUAL_PAUSE', 0)
        return
    end

    if not player:getGambitsEnabled() then
        keys[id] = nil -- (a new entity after a zone change, or after a charm: the rules go in again)
    end

    player:setGambitsEnabled(true) -- (its own leader)
    -- (2026-12-06) a player plays this character: its own actions pause the engine a moment (FF12: the manual command first)
    player:setLocalVar('GAMBIT_MANUAL_PAUSE', 1)
    if not player:getGambitsEnabled() then
        return -- (charmed: on again when it is over)
    end

    local key = string.format('%d:%d:%d:%d:%s', player:getMainJob(), player:getMainLvl(), player:getSubJob(), player:getSubLvl(),
        GM.settingsKey(player, player))
    if force or keys[id] ~= key then
        keys[id] = key
        GM.install(player, player)
    end
end

-- a check every CHECK_SECS on the player's own AI tick (job and level changes, a charm that ended, settings changed)
local function watch(player)
    player:addListener('TICK', 'GAMBITS_PLAYER', function(p)
        if os.time() >= p:getLocalVar('GAMBITS_CHECK_AT') then
            p:setLocalVar('GAMBITS_CHECK_AT', os.time() + CHECK_SECS)
            apply(p, false)
        end
    end)
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if
        player:getCharVar(ON_VAR) == 1 and not (BotIsBot and BotIsBot(player:getID()))
    then
        player:timer(2000, function(p)
            apply(p, true)
            watch(p)
            -- (2026-12-06, the user: "so they don't get confused why their character is acting without them") a reminder
            if not zoning then
                p:printToPlayer('[Gambits] Your own gambits are ON: they act for you in fights. (!gambits off to stop)', xi.msg.channel.SYSTEM_3)
            end
        end)
    end

    return result
end)

local function status(player)
    local job = player:getMainJob()
    local num = R and tonumber(player:getCharVar(R.varName(GM.memberId(player, player), job))) or 0
    local set = (R and num > 0) and R.load().byNum[num] or nil
    local rules = set and string.format('Rule Set %d (%s)', num, tostring(set.name)) or 'your job\'s squad rules'
    local state = player:getCharVar(ON_VAR) == 1 and 'on' or 'off'
    player:printToPlayer(string.format('[Gambits] Your gambits are %s: %s. (!gambits on / off / set <number> / set off / trace on|off)', state, rules),
        xi.msg.channel.SYSTEM_3)
end

local command = {}
command.cmdprops = { permission = 0, parameters = 's' }
command.onTrigger = function(player, line)
    -- (2026-12-15) the session record: the command as typed
    local record = rawget(xi, 'record')
    if record ~= nil and next(record.sessions) ~= nil then
        record.typed(player, 'gambits', string.format('!gambits %s', tostring(line or '')))
    end

    local words = {}
    for w in string.gmatch(string.lower(line or ''), '%S+') do
        words[#words + 1] = w
    end

    if words[1] == 'on' or words[1] == 'off' then
        player:setCharVar(ON_VAR, words[1] == 'on' and 1 or 0)
        apply(player, true)
        if words[1] == 'on' then
            watch(player)
        end

        status(player)
        return
    end

    -- (2026-12-05 play test) the engine trace for you and everyone in your party (squad mates, bots): every action a rule
    -- starts, with ok / refused, in map-server.log ("[gambit] Name ma 125 -> Target ok"); 'full' adds the Foe target counts.
    -- A squad mate called later, or one that zones, starts without it: run it again.
    if words[1] == 'trace' then
        local level = ({ on = 1, full = 2, off = 0 })[words[2] or 'on']
        if level == nil then
            player:printToPlayer('[Gambits] !gambits trace on / full / off', xi.msg.channel.SYSTEM_3)
            return
        end

        local count = 0
        for _, member in pairs(player:getPartyWithTrusts() or {}) do
            -- (review #68) you, your squad mates and bots; never another real player of the party
            local isOther = member:getObjType() == xi.objType.PC and member:getID() ~= player:getID() and not (BotIsBot and BotIsBot(member:getID()))
            if not isOther then
                member:setLocalVar('GAMBIT_TRACE', level)
                count = count + 1
            end
        end

        player:printToPlayer(string.format('[Gambits] Trace %s for %d party members (map-server.log, lines "[gambit]").', words[2] or 'on', count),
            xi.msg.channel.SYSTEM_3)
        return
    end

    if words[1] == 'set' and R then
        local job, id = player:getMainJob(), GM.memberId(player, player)
        if words[2] == 'off' then
            player:setCharVar(R.varName(id, job), 0)
            player:setCharVar(R.hashVarName(id, job), 0)
            apply(player, true)
            status(player)
            return
        end

        local num = tonumber(words[2])
        local set = num and R.load().byNum[num] or nil
        if not set or set.job ~= R.jobName(job) then
            player:printToPlayer(string.format('[Gambits] Rule Set %s is not a set for your main job (%s).', tostring(words[2]), R.jobName(job)),
                xi.msg.channel.SYSTEM_3)
            return
        end

        player:setCharVar(R.varName(id, job), num)
        player:setCharVar(R.hashVarName(id, job), R.idHash(set.id))
        apply(player, true)
        status(player)
        return
    end

    status(player)
end

if xi and xi.module and xi.module.registerCommand then
    xi.module.registerCommand('gambits', command)
end
