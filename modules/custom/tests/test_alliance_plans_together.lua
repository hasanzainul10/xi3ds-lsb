-----------------------------------
-- Plans, the pieces together (2026-12-16, the glue pass after the six server builders): one player's session through the
-- real alliance.lua, alliance_form.lua, alliance_calls.lua, alliance_plans.lua, alliance_members.lua and squad_jobs.lua, in
-- the game model of test_alliance_lineup_mirror.lua (copied below), with stand-ins for the Rule Sets, the Gambits codec,
-- !botjob and squad.lua's release words (test_alliance_members_words.lua runs the real ones):
--   plans on for the first time with three squadmates out and a bot player (General from what the player has), a member's
--   Range by the setter and by the release word, a job change and back, "Use for", a bot player's Attack, Save as, a
--   second party, a Defaults row for pt2, a pinned tactic, loading General (keep) and the copy (with its members), an order
--   by hand over a tactic, a chip removed, reset all, a member dismissed and called again, a log out and in, a share code
--   out and in, the menu's own answers (turn orders, a bot's jobs, the Squad options and Camp lines), and every line the
--   server sent checked against the protocol (name, fields, 140 bytes).
--   luajit test_alliance_plans_together.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_plans_together.lua <server root>')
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

-- (2026-12-16, review) the server log is quiet here, but an error a protected call wrote there fails the test: a listener, a
-- timer or the log in that failed must not pass unseen
local swallowed = {}
print = function(...)
    local text = table.concat({ ... }, ' ')
    if
        string.find(text, 'failed: ', 1, true) or
        string.find(text, 'attempt to ', 1, true) or
        string.find(text, 'stack traceback', 1, true)
    then
        swallowed[#swallowed + 1] = text
    end
end

package.path = root .. '/?.lua;' .. package.path


-----------------------------------
-- the game, as far as the two files ask it
-----------------------------------
local PC = 1
local clock = 1000
local world = {}    -- [char id] = character that is online and in an area
local roster = {}   -- [bot id] = { name, online, zone }: BotList
local chars = {}    -- [char id] = character, online or not
local states = {}   -- [bot id] = its brain's state (bots.lua)
local recruits = {} -- [bot id] = { owner, name, mn, out, off, mate }
local tells = {}
local timers = {}
local squadCalls = {}
local squads = {}   -- [owner id] = { mate, ... }
local oldWords = {} -- the party lines alliance_calls.lua left to the bots' own words

xi =
{
    objType = { PC = PC, MOB = 4 },
    msg = { channel = { SYSTEM_3 = 121 } },
    effect = { LEVEL_SYNC = 1, WEAKNESS = 2, LEAVEGAME = 3, MOUNTED = 4 },
    animation = { NONE = 0, HEALING = 33 },
    recast = { MAGIC = 1 },
    treasurePool = { SOLO = 1, PARTY = 6, ALLIANCE = 18, ZONE = 128 },
    magic = { spell = { RAISE = 12, RAISE_II = 13, RAISE_III = 140, REPOSE = 98, STUN = 252, SLEEP = 253, FOE_LULLABY = 463 } },
    jobAbility = {},
    item = {},
    bots =
    {
        state = function(id)
            return states[id]
        end,

        isCasting = function()
            return false
        end,

        -- (2026-12-16, review) the bots' own reading of a party line (bots.lua xi.bots.partyWords): alliance_calls.lua hands it
        -- the lines it does not take itself; without it each such line was an error written to the server log
        partyWords = function(_, line)
            oldWords[#oldWords + 1] = line
        end,
    },
    squad =
    {
        command = function(player, action, slot)
            squadCalls[#squadCalls + 1] = string.format('%s %s', action, tostring(slot))
        end,
    },
}

xi.recruits =
{
    ownerOf = function(id)
        local e = recruits[id]
        return e and e.owner ~= 0 and e.owner or nil
    end,

    mateOf = function(id)
        local e = recruits[id]
        return e and (e.mate or 0) ~= 0 and e.mate or nil
    end,

    of = function(ownerId)
        local ids = {}
        for id, e in pairs(recruits) do
            if e.owner == ownerId and e.off ~= 1 then
                ids[#ids + 1] = id
            end
        end

        table.sort(ids)
        return ids
    end,

    loadState = function()
        return recruits
    end,

    comesNew = function(player, mate)
        return mate.new == true
    end,
}

function GetSystemTime()
    return clock
end

-- the level a job casts a spell at ([spell] = { [job] = level }), as GetSpell(id):getLevel(job) answers: Raise, Repose,
-- Stun, Sleep, Foe Lullaby
local spellLevels = { [12] = { [3] = 25, [5] = 38 }, [98] = { [3] = 48 }, [252] = { [4] = 45, [8] = 37 }, [253] = { [4] = 20, [5] = 25 }, [463] = { [10] = 16 } }
function GetSpell(id)
    return {
        getLevel = function(_, job)
            return spellLevels[id] and spellLevels[id][job] or 0
        end,

        getMPCost = function()
            return 150
        end,
    }
end

function BotIsBot(id)
    return roster[id] ~= nil
end

function BotList()
    return roster
end

function BotIsOnline(id)
    return roster[id] ~= nil and roster[id].online == true
end

function GetPlayerByID(id)
    return world[id]
end

function GetPlayerByName(name)
    for _, e in pairs(world) do
        if e.name == name then
            return e
        end
    end

    return nil
end

function GetSquad(ownerId)
    return squads[ownerId] or {}
end

function GetItemIDByName()
    return 0
end

function BotChat()
end

function BotTell(id, to, text)
    tells[#tells + 1] = { id = id, to = to, text = text }
end

function BotStop()
end

function BotIsMoving()
    return false
end

local healing = {}
function BotHeal(id, on)
    healing[id] = on
    chars[id].animation = on and xi.animation.HEALING or xi.animation.NONE
end

local walked = {}
function BotMoveTo(id, x, y, z)
    walked[id] = { x = x, y = y, z = z }
end

function BotAttackOff()
end

function BotPlace(id, zone)
    chars[id].zone = zone
    roster[id].zone = zone
end

function BotLogin(id)
    roster[id].online = true
    world[id] = chars[id]
    return true
end

-- parties, as party.cpp and alliance.cpp keep them
local function leaveParty(e)
    local p = e.party
    if p == nil then
        return false
    end

    for i, member in ipairs(p.members) do
        if member == e then
            table.remove(p.members, i)
        end
    end

    e.party = nil
    if p.leader == e then
        p.leader = p.members[1] -- (the game names the next member)
    end

    if #p.members == 0 and p.alliance then
        for i, other in ipairs(p.alliance) do
            if other == p then
                table.remove(p.alliance, i)
            end
        end
    end

    return true
end

function BotLeaveParty(id)
    return leaveParty(chars[id])
end

function BotJoinParty(id, headId)
    local e, head = chars[id], world[headId]
    if e == nil or head == nil or world[id] == nil then
        return false
    end

    if e.party then
        return e.party == head.party
    end

    if head.party == nil then
        head.party = { leader = head, members = { head } }
    end

    local full = #head.party.members + (head.trusts or 0) >= 6
    if head.party.leader ~= head or full then
        return false
    end

    head.party.members[#head.party.members + 1] = e
    e.party = head.party
    return true
end

function BotAllianceJoin(id, headId, leaderDown)
    local e, head = world[id], world[headId]
    if e == nil or head == nil then
        return false, 'offline'
    elseif head.party == nil or head.party.leader ~= head then
        return false, 'no party'
    elseif e.party == nil or e.party.leader ~= e then
        return false, 'not leader'
    elseif e.party.alliance then
        return e.party.alliance == head.party.alliance, 'allied'
    elseif head.party.alliance and #head.party.alliance >= 3 then
        return false, 'full'
    elseif not e.alive and not leaderDown then
        return false, 'dead'
    elseif (head.trusts or 0) > 0 then
        return false, 'trusts'
    end

    head.party.alliance = head.party.alliance or { head.party }
    head.party.alliance[#head.party.alliance + 1] = e.party
    e.party.alliance = head.party.alliance
    return true, ''
end

function BotAllianceLeave(id)
    local p = chars[id].party
    if p == nil or p.alliance == nil or p.leader ~= chars[id] then
        return false
    end

    for i, other in ipairs(p.alliance) do
        if other == p then
            table.remove(p.alliance, i)
        end
    end

    p.alliance = nil
    return true
end

function BotAllianceBreakup(playerId)
    local p = world[playerId] and world[playerId].party or nil
    if p == nil or p.alliance == nil or p.alliance[1] ~= p then
        return false
    end

    for _, other in ipairs(p.alliance) do
        other.alliance = nil
    end

    return true
end

function BotAnswerInvite(id, accept)
    chars[id].answered = accept
    return true
end

local function character(id, name, isBot, online)
    local e = { id = id, name = name, vars = {}, zone = 100, alive = true, told = {}, effects = {}, pool = {},
        animation = 0, pos = { x = 0, y = 0, z = 0, rot = 0 } }
    chars[id] = e
    if isBot then
        roster[id] = { name = name, online = online ~= false, zone = 100 }
        states[id] = { mode = 'follow' }
    end

    if online ~= false then
        world[id] = e
    end

    function e:getID()
        return self.id
    end

    function e:getName()
        return self.name
    end

    function e:getObjType()
        return PC
    end

    function e:getMainJob()
        return self.job or 1
    end

    function e:getMainLvl()
        return self.level or 75
    end

    function e:getSubJob()
        return 0
    end

    function e:getSubLvl()
        return 0
    end

    function e:hasSpell()
        return true
    end

    function e:getMP()
        return self.mp or 0
    end

    function e:hasRecast(kind, id)
        return kind == xi.recast.MAGIC and self.recasts ~= nil and self.recasts[id] == true
    end

    function e:checkDistance(other)
        local a, b = self.pos or { x = 0, z = 0 }, other.pos or { x = 0, z = 0 }
        return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
    end

    function e:getZoneID()
        return self.zone
    end

    function e:getPos()
        return self.pos
    end

    function e:setPos(x, y, z, rot, zone)
        self.zone = zone or self.zone
    end

    function e:getInstance()
        return nil
    end

    function e:getBattlefield()
        return self.battlefield
    end

    function e:isAlive()
        return self.alive
    end

    function e:isDead()
        return not self.alive
    end

    function e:getHP()
        return self.alive and 1000 or 0
    end

    function e:isEngaged()
        return self.engaged == true
    end

    function e:getAnimation()
        return self.animation
    end

    function e:hasStatusEffect(effect)
        return self.effects[effect] == true
    end

    function e:getLocalVar(key)
        return self.vars[key] or 0
    end

    function e:setLocalVar(key, value)
        self.vars[key] = value
    end

    function e:getCharVar(key)
        return (self.charVars or {})[key] or 0
    end

    function e:setCharVar(key, value)
        self.charVars = self.charVars or {}
        self.charVars[key] = value
    end

    function e:timer(ms, fn)
        timers[#timers + 1] = { at = clock + ms / 1000, fn = fn, e = self }
    end

    function e:printToPlayer(text)
        self.told[#self.told + 1] = text
    end

    function e:getParty()
        return self.party and self.party.members or { self }
    end

    function e:getPartyWithTrusts()
        local out = {}
        for _, member in ipairs(self:getParty()) do
            out[#out + 1] = member
        end

        for _ = 1, self.trusts or 0 do
            out[#out + 1] = {}
        end

        return out
    end

    function e:getPartySize()
        return self.party and #self.party.members or 1
    end

    function e:getPartyLeader()
        return self.party and self.party.leader or nil
    end

    function e:getAlliance()
        if self.party == nil then
            return { self }
        end

        local out = {}
        for _, p in ipairs(self.party.alliance or { self.party }) do
            for _, member in ipairs(p.members) do
                out[#out + 1] = member
            end
        end

        return out
    end

    function e:checkSoloPartyAlliance()
        if self.party == nil then
            return 0
        end

        return self.party.alliance and 2 or 1
    end

    function e:getTreasurePool()
        local owner = self
        return
        {
            getType = function()
                return owner.poolType or xi.treasurePool.PARTY
            end,

            getItems = function()
                return owner.pool
            end,
        }
    end

    return e
end

-- told lines since the last look, in one string
local function told(e)
    local text = table.concat(e.told, ' | ')
    e.told = {}
    return text
end

-----------------------------------
-- more of the game: jobs, the calls' globals, characters with sub jobs
-----------------------------------
local JOB_NAMES = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR',
    'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
xi.job = {}
for id, name in ipairs(JOB_NAMES) do
    xi.job[name] = id
end

xi.objType.TRUST = 2
xi.immunity = { STUN = 8 }
xi.recast.ABILITY = 2
xi.element = { FIRE = 1, ICE = 2, WIND = 3, EARTH = 4, THUNDER = 5, WATER = 6, LIGHT = 7, DARK = 8 }
for k, v in pairs({ CURE = 1, STONE = 159, HASTE = 57, BURN = 235, HORRID_ROAR = 700 }) do
    xi.magic.spell[k] = v
end

xi.mobSkill = { ABSOLUTE_TERROR = 1300 }
xi.jobAbility.PROVOKE, xi.jobAbility.READY = 35, 46
COMMANDS = {}
xi.module = { registerCommand = function(name, c) COMMANDS[name] = c end }
SquadSpellKind = function(id) return (id == 159 or id == 253 or id == 235) and 'enemy' or 'party' end
BotAbilityNeedsEnemy = function(id) return id == 35 end
Module = { new = function() return { addOverride = function(_, name, fn) OVERRIDES = OVERRIDES or {} OVERRIDES[name] = fn end } end }
super = function() return 'super' end
package.preload['modules/module_utils'] = function() return true end

xi.bots.GETUP_VAR = 'SQUAD_GETUP'
xi.bots.RERAISE_HOLD_VAR = '[Squad]ReraiseHold'
xi.bots.GETUP_SQUAD = { [1] = 'call', [2] = 'now', [3] = 'safe' }
xi.bots.GETUP_OWN = { [1] = 'call', [2] = 'now', [3] = 'safe' }
xi.bots.GETUP_WORDS = { safe = 'when safe', call = 'on my call', now = 'at once' }
xi.bots.GETUP_SAFE_RADIUS = 30
xi.bots.ownGetUp = function(bot) return xi.bots.GETUP_OWN[bot:getCharVar(xi.bots.RERAISE_HOLD_VAR)] end
xi.bots.squadGetUp = function(player) return xi.bots.GETUP_SQUAD[player:getCharVar('SQUAD_GETUP')] or 'now' end
xi.bots.squadGetUpChosen = function(player) return xi.bots.GETUP_SQUAD[player:getCharVar('SQUAD_GETUP')] ~= nil end

local function dress(e, job, sub)
    e.job, e.sub = xi.job[job], sub and xi.job[sub] or 0
    function e:getSubJob() return self.sub or 0 end
    function e:getSubLvl() return (self.sub or 0) ~= 0 and 37 or 0 end
    function e:getSpeed() return 50 end
    function e:getBaseSpeed() return 50 end
    function e:getHPP() return 100 end
    function e:getMPP() return 100 end
    function e:getMaxMP() return 500 end
    function e:getTP() return 0 end
    function e:getCursorTarget() return nil end
    function e:getTarget() return nil end
    function e:hasImmunity() return false end
    function e:getNotorietyList() return {} end
    function e:getZone() return { getMobs = function() return {} end } end
    function e:getPacketName() return self.name end
    function e:isSpawned() return true end
    function e:isPC() return true end
    function e:addListener() end
    return e
end

-----------------------------------
-- the squad (New squadmates: each a character of its own, a recruit with a squad card) and the switch
-----------------------------------
xi.v2 = xi.v2 or {}
xi.v2.pace = { beside = function(bot, leader) local pos = leader:getPos() return pos.x + 1, pos.y, pos.z + 1 end }
xi.v2.requests = { mob = function() return nil end }
xi.v2.member = { cardOf = function(e)
    local id = type(e) == 'number' and e or e:getID()
    local r = recruits[id]
    return r ~= nil and r.mate or nil, r ~= nil and r.owner or nil
end }
xi.squad = rawget(xi, 'squad') or {}
xi.squad.alliancesOn = function() return true end
local withPlans = {}
xi.squad.plansOn = function(player) return withPlans[player:getID()] == true end
xi.squad.plansClassic = function() return 'Plans need New squadmates.' end
xi.squad.howNew = function() return 'how' end
xi.squad.MEMBER_ID_ME, xi.squad.MEMBER_SLOT_ME = 2000000000, 99

local me = dress(character(1, 'Sprinkles', false), 'RDM', 'WHM')
local sent = {} -- every line the server said to the player in the session
do
    local base = me.printToPlayer
    function me:printToPlayer(text, ...)
        sent[#sent + 1] = text
        return base(self, text, ...)
    end
end

local botIds = 21000000
local mateIds = 0
local function recruit(name, job, sub, out)
    botIds, mateIds = botIds + 1, mateIds + 1
    local e = dress(character(botIds, name, true, out), job, sub)
    recruits[e.id] = { owner = 1, name = name, mn = name, out = out and 1 or 0, off = 0, mate = mateIds, new = true }
    squads[1] = squads[1] or {}
    table.insert(squads[1], { id = mateIds, slot = mateIds, name = name, mjob = xi.job[job], sjob = sub and xi.job[sub] or 0,
        jobs = { [xi.job[job]] = { level = 75 }, [xi.job.RDM] = { level = 60 }, [xi.job.WAR] = { level = 50 } } })
    return e, squads[1][#squads[1]]
end

local function bot(name, job, sub, online)
    botIds = botIds + 1
    return dress(character(botIds, name, true, online), job, sub)
end

-- (squad_recruits.lua: a recruit called comes into the party; dismissed, it leaves and logs out)
local calledIds = {}
local blockCall = nil -- (a reason the next calls cannot come: squad_recruits.lua R.call's second answer)
xi.recruits.call = function(player, word)
    local id = tonumber(word)
    if blockCall ~= nil then
        return false, blockCall
    end

    -- (as R.call: one the player had taken out and that is still here is called back, and the call says so)
    if world[id] ~= nil and xi.alliance.form.calledBack(player, id, recruits[id].name, recruits[id].mn) then
        recruits[id].out, recruits[id].away = 1, nil
        player:printToPlayer(string.format('%s stays with you: it is in your plan again.', recruits[id].name))
        return true
    end

    calledIds[#calledIds + 1] = id
    recruits[id].out, recruits[id].away = 1, nil
    roster[id].online = true
    world[id] = chars[id]
    chars[id].zone = player.zone
    BotJoinParty(id, player.id)
    return true
end

-- (why: 'mount', 'town', 'venture': the game holds it a while, it stays in the plan; one in a fight leaves when it ends)
xi.recruits.dismiss = function(player, word, quiet, why)
    local id = tonumber(word)
    recruits[id].out = 0
    recruits[id].away = (why ~= nil and why ~= 'player') and why or nil
    if chars[id].engaged then
        return true
    end

    leaveParty(chars[id])
    roster[id].online = false
    world[id] = nil
    return true
end

-- (squad_recruits.lua R.lookNow: the body takes its card's jobs)
xi.recruits.lookNow = function(player, mate)
    for id, r in pairs(recruits) do
        if r.mate == mate.id then
            chars[id].job, chars[id].sub = mate.mjob, mate.sjob
        end
    end
end

xi.recruits.newBodies = function() return true end

-----------------------------------
-- the Rule Sets (squad_rulesets.lua's interface as plans use it) and the Gambits codec (gambits_squad.lua's)
-----------------------------------
local SETS = { { num = 3, job = 'WHM', name = 'Heals', id = 'u.1.3', owner = 1, rules = { { text = 'cure' } } },
               { num = 5, job = 'RDM', name = 'Enfeebles', id = 'u.1.5', owner = 1, rules = { { text = 'slow' } } },
               { num = 6, job = 'WHM', name = 'Heals two', id = 'u.1.6', owner = 1, rules = { { text = 'curaga' } } } }
local R = { ALLIANCE_NUM = -1, JOB_IDS = xi.job }
R.load = function()
    local byNum = {}
    for _, set in ipairs(SETS) do
        byNum[set.num] = set
    end

    return { list = SETS, byNum = byNum, problems = {} }
end

R.varName = function(id, job) return string.format('SQUAD_RS_%d_%d', id, job) end
R.hashVarName = function(id, job) return string.format('SQUAD_RSH_%d_%d', id, job) end
R.idHash = function(id) return #id end
R.selectedNum = function(player, id, job) return player:getCharVar(R.varName(id, job)) end
R.select = function(player, id, job, set)
    player:setCharVar(R.varName(id, job), set == nil and 0 or (type(set) == 'table' and set.num or set))
end

R.resolve = function(player, id, jobId)
    return R.findChosen(R.selectedNum(player, id, jobId), 0, jobId)
end

R.findChosen = function(num, _, jobId)
    for _, set in ipairs(SETS) do
        if set.num == num and xi.job[set.job] == jobId then
            return set
        end
    end

    return nil
end

R.choice = function(master, member, mateId, jobId)
    local ref = member ~= nil and xi.alliance.plans.ruleSetOf(master, member, jobId) or nil
    if ref == 'alliance' then
        return { num = R.ALLIANCE_NUM, kind = 'alliance', plan = true }
    elseif type(ref) == 'table' then
        return { num = ref.num, kind = 'stock', plan = true }
    elseif ref == 'auto' then
        return { num = 0, kind = 'stock', plan = true }
    end

    return { num = R.selectedNum(master, mateId, jobId), kind = 'stock' }
end

package.preload['modules/custom/lua/squad_rulesets'] = function() return R end
package.preload['modules/custom/lua/gambits_member'] = function()
    return { memberId = function(member) return xi.v2.member.cardOf(member) or member:getID() end }
end
package.preload['modules/custom/lua/gambits_squad'] = function()
    return
    {
        encodeRule = function(rule, i) return string.format('r%d:%s', i, tostring(rule.text)) end,
        decodeRule = function(text) return { text = string.match(text, '^r%d+:(.*)$') } end,
        renumberIds = function() end,
        save = function(edit, owner)
            local set = { num = 20 + #SETS, job = edit.job, name = edit.name, id = string.format('u.1.%d', 20 + #SETS), owner = owner,
                rules = edit.rules }
            SETS[#SETS + 1] = set
            return set
        end,
    }
end

-- (bot_job_request.lua: a bot player's jobs, and a request)
local jobAsks = {}
xi.botJob =
{
    parseJob = function(text) return xi.job[string.upper(tostring(text))] end,
    describe = function(b)
        local out = {}
        for _, name in ipairs(b.levelled or { JOB_NAMES[b.job] }) do
            out[#out + 1] = { job = xi.job[name], name = name, level = 75 - #out * 5 }
        end

        return out, 'text', true
    end,
    request = function(player, b, main, sub)
        jobAsks[#jobAsks + 1] = { name = b:getName(), main = main, sub = sub }
        return true, 'queued', { string.format('%s will change when it is next in a town.', b:getName()) }
    end,
}

-----------------------------------
-- the real files, in the server's order (init.txt): alliance, form, calls, plans, members
-----------------------------------
local function load(rel)
    return assert(loadfile(string.format('%s/modules/custom/%s', root, rel)))()
end

load('lua/alliance.lua')
local A = xi.alliance
load('lua/alliance_form.lua')
local F = A.form
local C = load('lua/alliance_calls.lua')
load('lua/alliance_plans.lua')
local plans = A.plans
load('lua/alliance_members.lua')
local S = A.memberSettings
local J = require('modules/custom/lua/squad_jobs')
check(type(F) == 'table' and type(C) == 'table' and type(plans) == 'table' and type(S) == 'table' and type(J) == 'table',
    'the real files load together')
check(plans.COMMANDS.member == S.member and plans.COMMANDS.role == S.role, 'alliance_members.lua registers member and role (plans.COMMANDS)')

local FS = {}
local fsApi =
{
    exists = function(path) return FS[path] ~= nil end,
    read = function(path) return FS[path] end,
    write = function(path, text) FS[path] = text return true end,
    rename = function(from, to) FS[to], FS[from] = FS[from], nil return true end,
    remove = function(path) FS[path] = nil return true end,
    replace = function(from, to) FS[to], FS[from] = FS[from], nil return true end,
}
plans.files = function()
    return fsApi
end

-----------------------------------
-- the release's words (squad.lua's branches as they store, then tell; alliance_calls.lua C.command first, as squad.lua asks
-- it), and the words the player types
-----------------------------------
local function say(player, text)
    if not (xi.squad.panelTake ~= nil and xi.squad.panelTake(player, text)) then
        player:printToPlayer(text)
    end
end

local function mateBy(player, word)
    for _, row in ipairs(GetSquad(player:getID())) do
        if tostring(row.slot) == tostring(word) then
            return row
        end
    end

    -- (a bot player of the party, as gambits_member.lua's xi.squad.botMember gives it)
    for _, e in ipairs(A.all(player)) do
        if tostring(e:getID()) == tostring(word) and recruits[e:getID()] == nil then
            return { id = e:getID(), slot = e:getID(), name = e:getName(), mjob = e:getMainJob(), bot = true, entity = e }
        end
    end

    return nil
end

local CHOICE = { range = { auto = 0, melee = 1, close = 4, near = 5, mid = 2, long = 6, far = 3 }, autoattack = { auto = 0, on = 1, off = 2 },
                 position = { normal = 0, behind = 1, ta = 2, withyou = 3, tank = 4, front = 5, side = 6 } }
local VAR = { range = 'SQUAD_RANGE_%d', autoattack = 'SQUAD_AUTOATK_%d', position = 'SQUAD_POS_%d', restfight = 'SQUAD_RESTFIGHT_%d' }
local FIELD = { range = 'range', autoattack = 'attack', position = 'pos', restfight = 'rest' }
xi.squad.command = function(player, action, ...)
    if C.command(player, action, { ... }, say) then
        return
    end

    local a1, a2 = C.slotWords(player, action, ...)
    local mate = mateBy(player, a1)
    if mate == nil then
        say(player, 'No squad mate in that slot.')
        return
    end

    if (action == 'autoattack' or action == 'position') and xi.squad.plansOn(player) then
        say(player, xi.alliance.memberSettings[action == 'position' and 'position' or 'attack'](player, mate, a2)) -- (as squad.lua does with plans)
        return
    end

    if action == 'ruleset' then
        local ref, num = a2 == 'off' and 'auto' or a2, tonumber(a2)
        if num ~= nil then
            local set = R.load().byNum[num]
            if set == nil or xi.job[set.job] ~= mate.mjob then
                say(player, 'There is no usable Rule Set with that number.')
                return
            end

            ref = { num = set.num, hash = R.idHash(set.id), job = set.job, name = set.name }
        end

        R.select(player, mate.id, mate.mjob, num or (a2 == 'alliance' and -1 or 0))
        plans.handChoice(player, mate.name, ref, mate.mjob)
        say(player, string.format('%s now follows %s.', mate.name, tostring(a2)))
        S.changed(player, mate, 'gambit')
    elseif CHOICE[action] ~= nil or action == 'restfight' then
        local v = CHOICE[action] and CHOICE[action][a2] or (a2 == 'off' and 0 or tonumber(a2))
        player:setCharVar(string.format(VAR[action], mate.id), v)
        say(player, string.format('%s: %s %s.', mate.name, action, a2))
        S.changed(player, mate, FIELD[action])
    elseif action == 'delay' then
        player:setCharVar(string.format('SQUAD_DELAY_%d', mate.id), a2 == 'job' and 0 or tonumber(a2))
        player:setCharVar(string.format('SQUAD_DELAYSET_%d', mate.id), a2 == 'job' and 0 or 1)
        S.changed(player, mate, 'wait')
    elseif action == 'job' and not mate.bot then
        local job = xi.job[a2]
        J.swapJobSettings(player, mate.id, mate.mjob, job)
        mate.mjob = job
        say(player, string.format('Squad: %s changed to %s.', mate.name, a2))
        S.changed(player, mate, 'job')
    elseif action == 'sub' and not mate.bot then
        mate.sjob = a2 == 'none' and 0 or xi.job[a2]
        S.changed(player, mate, 'sub')
    else
        say(player, 'usage')
    end
end

local function words(text)
    local out = {}
    for word in string.gmatch(text, '%S+') do
        out[#out + 1] = word
    end

    return out
end

local function plan(text)
    plans.command(me, words(text))
end

local function ally(text)
    F.command(me, words(text))
end

local function squad(text)
    xi.squad.command(me, unpack(words(text)))
end

local function party(text)
    C.line(me, text)
end

local function ticks(n)
    for _ = 1, n do
        clock = clock + 1
        local due = timers
        timers = {}
        for _, t in ipairs(due) do
            if t.at <= clock then
                t.fn(t.e)
            else
                timers[#timers + 1] = t
            end
        end

        F.tick(clock)
        A.tick(clock)
    end
end

-- the panel lines told since the last look, by name: { almb = { {fields}, ... }, ... }
local function panel()
    local out = {}
    for _, text in ipairs(me.told) do
        local body = string.match(text, '^squadpanel:(.*)$')
        if body ~= nil then
            local f = {}
            for field in string.gmatch(body .. '|', '([^|]*)|') do
                f[#f + 1] = field
            end

            local name = table.remove(f, 1)
            out[name] = out[name] or {}
            table.insert(out[name], f)
        end
    end

    me.told = {}
    return out
end

local function rowOf(lines, name)
    for _, f in ipairs(lines.almb or {}) do
        if f[3] == name then
            return f
        end
    end

    return nil
end

local function stored(name)
    local store = plans.readStore()
    return store ~= nil and plans.saved(store, me.id, name) or nil
end

local function slotOf(p, name)
    local party, place = plans.slotOf(p, name)
    return party ~= nil and p.slots[party][place] or nil
end

local function value(e, key)
    return C.planValue(e, me, key)
end

-----------------------------------
-- before plans: three squadmates out with their own settings, a bot player in the party, the player's own squad settings
-----------------------------------
local oriel, orielRow = recruit('Oriel', 'PLD', 'WAR', true)
local mira, miraRow = recruit('Mira', 'WHM', 'BLM', true)
local koten, kotenRow = recruit('Koten', 'NIN', 'WAR', true)
local pakuka = recruit('Pakuka', 'BLM', 'RDM', false)
local wabu = recruit('Wabu', 'WAR', 'MNK', false)
local kelin = bot('Kelin', 'WAR', 'NIN', true)
kelin.levelled = { 'WAR', 'NIN', 'SAM' }
for _, e in ipairs({ oriel, mira, koten, kelin }) do
    BotJoinParty(e.id, me.id)
end

local function var(name, v)
    me:setCharVar(name, v)
end

var('SQUAD_FOLLOW', 1)        -- follow close
var('TrustEngageType', 2)     -- they join after your first hit
var('SQUAD_FIGHT_ON', 0)
var('SQUAD_FIGHT_OFF', 1)     -- Defend the party off
var('SQUAD_GETUP', 2)         -- get up at once
var('SQUAD_IDLEREST_OFF', 1)  -- no rest between fights
var(string.format('SQUAD_RANGE_%d', orielRow.id), 1)     -- Oriel melee
var(string.format('SQUAD_RANGE_%d', miraRow.id), 2)      -- Mira mid
var(string.format('SQUAD_RESTFIGHT_%d', miraRow.id), 40)
var(string.format('SQUAD_POS_%d', kotenRow.id), 1)       -- Koten behind
var(string.format('SQUAD_AUTOATK_%d', kelin.id), 1)      -- Kelin attack on
R.select(me, miraRow.id, xi.job.WHM, 3)                  -- Mira runs Heals (set 3)
local before = {}
for k, v in pairs(me.charVars) do
    before[k] = v
end

A.ensure(me)
ticks(1)
check(value(oriel, 'defend') == nil, 'without plans no plan value is read (the release\'s own settings hold)')

-----------------------------------
-- 1. plans on for the first time: General from what the player has
-----------------------------------
withPlans[me.id] = true
plan('ui')
local p = A.plan(me)
check(p.general == true and p.name == 'general' and stored('general') ~= nil, 'the first plan command makes General and keeps it')
local pt1 = table.concat(p.lineup[1], ',')
check(pt1 == 'oriel,mira,koten,kelin' or (#p.lineup[1] == 4 and pt1:find('kelin', 1, true) ~= nil), 'General: the members out are party 1 (' .. pt1 .. ')')
check(table.concat(p.defaultCalls, ';', 1, 12) == 'follow close;join me;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness act;rest off;restfight off',
    'General\'s six base rows are the player\'s own settings: ' .. table.concat(p.defaultCalls, ';'))
local so = slotOf(p, 'oriel')
check(so ~= nil and so.job == 'PLD' and so.s and so.s.PLD and so.s.PLD.range == 1, 'Oriel\'s slot: PLD, its Range melee')
local sm = slotOf(p, 'mira')
check(sm ~= nil and sm.s.WHM.range == 2 and sm.s.WHM.rest == 40 and type(sm.gambits) == 'table' and type(sm.gambits.WHM) == 'table' and
    sm.gambits.WHM.num == 3, 'Mira\'s slot: WHM, Range mid, Rest in fights 40, the gambit it runs (Heals)')
check(slotOf(p, 'koten').s.NIN.pos == nil and table.concat(p.defaultCalls, ';'):find('koten meleepos behind', 1, true) ~= nil and slotOf(p, 'kelin').s.WAR.attack == 1, 'Koten behind the enemy: a row of the Defaults, Kelin (a bot player) Attack on')
local same = true
for k, v in pairs(before) do
    same = same and me:getCharVar(k) == v
end

check(same, 'nothing the player had set changed (the char vars are as before)')
check(value(oriel, 'followdist') == 1 and value(mira, 'engage') == 1 and value(koten, 'defend') == 'off' and value(oriel, 'getup') == 'now' and
    value(kelin, 'rest') == 0, 'what the readers get is what the player had: follow close, with me only, up at once, no rest')
check(R.choice(me, mira, miraRow.id, xi.job.WHM).num == 3, 'Mira still runs Heals')
check(not A.assists or A.assists(mira, me) ~= false, 'they join fights by themselves, as before')

-----------------------------------
-- 2. member settings: setter and release word, a job change and back, Use for, a bot player's Attack
-----------------------------------
plan('ui members')
local lines = panel()
check(rowOf(lines, 'Sprinkles') ~= nil and rowOf(lines, 'Oriel') ~= nil and rowOf(lines, 'Kelin') ~= nil, 'ui members: a row for you and every member')
local kelinRow = rowOf(lines, 'Kelin')
check(kelinRow ~= nil and kelinRow[4] == 'b' and kelinRow[20]:find('o', 1, true) ~= nil, 'Kelin\'s row: a bot player, its jobs its own')
local almj = (lines.almj or {})[1]
check(almj ~= nil and almj[1] == 'Kelin' and almj[2] == '1' and almj[3] == '1/1' and almj[4] == 'WAR75,NIN70,SAM65',
    'the bot\'s own jobs for the job pop-up: almj|Kelin|1|1/1|WAR75,NIN70,SAM65')
local own = rowOf(lines, 'Sprinkles')
check(own ~= nil and own[4] == 'y' and own[12] == '-' and own[18] ~= nil and own[18]:match('^[A-Z]+/') ~= nil, 'your own row carries your party roles')

plan('member Oriel range far')
lines = panel()
check(me:getCharVar(string.format('SQUAD_RANGE_%d', orielRow.id)) == 3 and slotOf(A.plan(me), 'oriel').s.PLD.range == 3,
    'the setter: Oriel\'s Range far, in force and in the plan')
check(rowOf(lines, 'Oriel') ~= nil and rowOf(lines, 'Oriel')[12] == '3' and lines.alok and lines.alok[1][1] == 'member' and lines.almbs == nil, 'and its almb line says 3, then alok|member (a single row: no almbs)')
squad('range Mira near')
lines = panel()
check(slotOf(A.plan(me), 'mira').s.WHM.range == 5 and rowOf(lines, 'Mira') ~= nil and rowOf(lines, 'Mira')[12] == '5',
    'the release word: Mira\'s Range near in the plan, and her row pushed')
plan('member Mira job RDM')
check(miraRow.mjob == xi.job.RDM and mira.job == xi.job.RDM, 'a job change from the row: the card and the body are RDM')
plan('member Mira range far')
plan('member Mira job WHM')
lines = panel()
check(me:getCharVar(string.format('SQUAD_RANGE_%d', miraRow.id)) == 5 and slotOf(A.plan(me), 'mira').s.RDM.range == 3,
    'back to WHM: its WHM Range (near) comes in, its RDM values stay in the plan')
squad('ruleset Mira 6')
lines = panel()
check(slotOf(A.plan(me), 'mira').gambits.WHM.num == 6 and R.choice(me, mira, miraRow.id, xi.job.WHM).num == 6 and rowOf(lines, 'Mira')[11] == '6',
    'Use for: Heals two is in the plan, in force, and on her row')
plan(string.format('member Kelin attack off'))
lines = panel()
check(me:getCharVar(string.format('SQUAD_AUTOATK_%d', kelin.id)) == 5 and slotOf(A.plan(me), 'kelin').s.WAR.attack == 5 and rowOf(lines, 'Kelin')[13] == '5',
    'a bot player\'s Attack off: in force, in the plan, on its row')
plan('role me healer')
lines = panel()
check(A.plan(me).own ~= nil and A.plan(me).own.proles.RDM == 'H' and rowOf(lines, 'Sprinkles')[18]:match('^H/') ~= nil and lines.alok[1][1] == 'role',
    'your own party roles: !squad plan role me healer, kept in the plan, on your row')
plans.flush(me)
local generalBefore = plans.text(stored('general').plan)

-----------------------------------
-- 3. Save as, a second party, a Defaults row for pt2, a tactic pinned; load General (keep), load raid (with its members)
-----------------------------------
plan('save raid')
check(A.plan(me).name == 'raid' and stored('raid') ~= nil, 'Save as raid: the copy is the plan in use')
plan('member Oriel range mid')
plans.flush(me)
check(plans.text(stored('general').plan) == generalBefore and slotOf(stored('raid').plan, 'oriel').s.PLD.range == 2,
    'General keeps what it had; the change is raid\'s')
ally('parties 3')
ally('add Pakuka pt2')
ally('add Wabu pt2')
check(#A.plan(me).lineup[2] == 2 and recruits[pakuka.id].out == 0, 'two more lined up in pt2, nobody called')
plan('default add pt2 follow far')
lines = panel()
check(A.plan(me).defaultCalls[13] == 'pt2 follow far' and lines.aldf ~= nil and #lines.aldf == #A.plan(me).defaultCalls, 'a Defaults row for pt2 (at the top of the own rows), the aldf lines')
-- (Check proposes "when safe" for an alliance whose After a Raise is at once; a party row for it says otherwise)
local function proposed()
    plan('check ui')
    local hit = false
    for _, f in ipairs(panel().alck or {}) do
        hit = hit or (f[2] == 'defaults' and f[1]:find('"when safe" is better', 1, true) ~= nil)
    end

    return hit
end

check(proposed(), 'Check, with a second party and After a Raise at once: "when safe" is proposed (part defaults)')
plan('default add pt2 getup safe')
check(not proposed(), 'a party row for After a Raise: no proposal')
plan('default remove 8')
panel()
check(plans.blank(me).defaultCalls[9] == 'getup now' and plans.blank(me).defaultCalls[10] == 'weakness rest', 'a new plan\'s After a Raise: at once (the release in a party)')
plan('tactic rush')
plan('tactic rush add follow far')
plan('tactic rush pin')
check(A.plan(me).tactics.rush ~= nil and A.plan(me).tactics.rush.pin == true, 'a tactic with a row, pinned')
ally('kick Koten')
check(recruits[koten.id].out == 0, 'Koten sent home from party 1 (raid)')
plans.flush(me)
plan('load general keep')
check(table.concat(me.told, ' '):find('Rule Sets: 1 of the plan\'s 1 places with a set have a member', 1, true) ~= nil,
    'loading counts the places whose gambit is a set (Mira\'s, per job)')
p = A.plan(me)
check(p.name == 'general' and #p.defaultCalls >= 7 and p.tactics.rush == nil, 'General loaded: its Defaults, no tactic rush')
check(me:getCharVar(string.format('SQUAD_RANGE_%d', orielRow.id)) == 3, 'its member settings: Oriel\'s Range far again')
plan('load raid members')
ticks(3)
p = A.plan(me)
check(p.name == 'raid' and recruits[koten.id].out == 0 and recruits[pakuka.id].out == 0, 'raid loaded with its members: Koten is not in it, pt2 stays a line-up')
check(me:getCharVar(string.format('SQUAD_RANGE_%d', orielRow.id)) == 2, 'raid\'s Oriel: Range mid')
plan('load general members')
ticks(3)
check(recruits[koten.id].out == 1 and koten.party == me.party, 'General with its members: Koten is called back')
plan('load raid members')
ticks(3) -- (2026-12-16: no clock in the mirror any more)
check(recruits[koten.id].out == 0, 'raid with its members: Koten is sent home again')

-- the plan check reads the gambits per job: a set kept for a job it is not for is a line of the part members
slotOf(A.plan(me), 'oriel').gambits = { PLD = { num = 3, hash = 5, job = 'WHM', name = 'Heals' } }
plan('check ui')
lines = panel()
local found = nil
for _, f in ipairs(lines.alck or {}) do
    found = (f[2] == 'members' and f[3] == 'Oriel' and f[1]:find('is for WHM, chosen for its PLD', 1, true) ~= nil) and f or found
end

check(found ~= nil, 'Check: a gambit kept for another job is a line of the part members, for Oriel')
slotOf(A.plan(me), 'oriel').gambits = nil
check(#A.newDefaults(me) == 12 and #A.newDefaults(nil) == 2, 'a new plan\'s Defaults: twelve rows with plans (alliance.lua A.newDefaults), two without (2026-12-16: no sleep adds)')

-----------------------------------
-- 4. an order by hand, a tactic, the hand order over it, tactic off, a chip removed, reset all
-----------------------------------
local function inForce()
    plan('inforce')
    local got = panel()
    local chips = {}
    for _, f in ipairs(got.alin or {}) do
        chips[#chips + 1] = string.format('%s/%s', f[3], f[4])
    end

    return table.concat(chips, ' ')
end

check(value(oriel, 'followdist') == 1 and value(mira, 'followdist') == 1, 'the Defaults: follow close for party 1')
check(inForce() == '', 'nothing in force')
party('tactic rush')
local toldNow = panel().alts or {}
check(value(oriel, 'followdist') == 2 and value(mira, 'followdist') == 2, 'tactic rush on: follow far')
-- (2026-12-16, F6) the tactic's new state is told in the same moment as the call, without the menu asking for the plan
check(#toldNow == 1 and toldNow[1][1] == 'rush' and toldNow[1][2] ~= 'off', 'F6: "tactic rush" answers its alts line at once: ' .. table.concat(toldNow[1] or {}, '|'))
party('tactic rush')
local again = panel().alts or {}
check(#again == 1 and again[1][1] == 'rush' and again[1][2] == toldNow[1][2], 'F6: said again while on: nothing changes; (2026-12-16) its alts line as it is, so the menu settles')
party('mira follow normal')
check(value(mira, 'followdist') == 0 and value(oriel, 'followdist') == 2, 'an order by hand over the tactic: Mira follows normal')
local chips = inForce()
check(chips:find('mira/', 1, true) ~= nil, 'In force: the hand order is a chip (' .. chips .. ')')
party('tactic rush off')
local toldOff = panel().alts or {}
check(#toldOff == 1 and toldOff[1][1] == 'rush' and toldOff[1][2] == 'off', 'F6: "tactic rush off" answers alts|rush|off at once')
check(value(oriel, 'followdist') == 1 and value(mira, 'followdist') == 0, 'tactic off: Oriel back to the Defaults, the hand order stays')
local kind = nil
for _, f in ipairs((function() plan('inforce') return panel() end)().alin or {}) do
    kind = f[3] == 'mira' and f[4] or kind
end

plan(string.format('inforce off mira %s', tostring(kind)))
panel()
check(value(mira, 'followdist') == 1, 'the chip removed: Mira back to the Defaults (' .. tostring(kind) .. ')')
party('follow far')
party('reset all')
check(value(oriel, 'followdist') == 1 and value(mira, 'followdist') == 1 and inForce() == '', 'reset all: everything is the Defaults again')

-----------------------------------
-- 5. a member dismissed and called again in one party
-----------------------------------
plan('member Mira rest 60')
xi.recruits.dismiss(me, tostring(mira.id))
-- (2026-12-16: the player's dismiss tells the line-up, squad_recruits.lua R.dismiss -> R.outOfPlan -> F.tookOut; no clock)
xi.alliance.form.tookOut(me, mira.id, 'Mira', '')
ticks(2)
check(plans.slotOf(A.plan(me), 'mira') == nil, 'Mira went home: she leaves party 1 of the plan')
ally('add Mira pt1')
ticks(2)
check(plans.slotOf(A.plan(me), 'mira') ~= nil and slotOf(A.plan(me), 'mira').s.WHM.rest == 60 and
    me:getCharVar(string.format('SQUAD_RESTFIGHT_%d', miraRow.id)) == 60, 'called again: back in the plan with her settings')

-----------------------------------
-- 6. turn orders, Squad options and Camp lines
-----------------------------------
squad('role tanks Oriel')
lines = panel()
check(lines.alr ~= nil and lines.alrl ~= nil and lines.alok ~= nil and lines.alok[#lines.alok][1] == 'turn',
    '!squad role tanks: the alr and alrl lines, then alok|turn|1 (what the menu waits for)')
squad('getup call')
check(A.plan(me).defaultCalls[9] == 'getup call' and value(oriel, 'getup') == 'call', '!squad getup call: the Defaults row After a Raise')
squad('getup Oriel safe')
squad('getup')
check(me:getCharVar(string.format(S.GETUP, orielRow.id)) == 3 and table.concat(me.told, ' '):find('Exceptions: Oriel when safe', 1, true) ~= nil,
    '!squad getup lists the exceptions kept on the player')
panel()
plan('member Kelin job NIN')
check(jobAsks[#jobAsks] ~= nil and jobAsks[#jobAsks].name == 'Kelin' and jobAsks[#jobAsks].main == xi.job.NIN, 'a bot player\'s job from its row: asked through !botjob')
-- (the Camp part's line, real squad_camp_prio.lua: with plans it ends with the player's own wait)
local prio = dofile(string.format('%s/modules/custom/lua/squad_camp_prio.lua', root))
var('SQUAD_CAMP_WAIT', 1)
me:printToPlayer(prio.panelLine(me))
check(panel().campprio[1][3] == '1', 'campprio carries the camp wait with plans')


-----------------------------------
-- 7. log out and in
-----------------------------------
plans.flush(me)
local pinned = A.plan(me).tactics.rush.pin
A.records = {}
for _, key in ipairs({ 'unwritten', 'written', 'looked', 'restored', 'pointed', 'unread' }) do
    plans[key][me.id] = nil
end

OVERRIDES['xi.player.onGameIn'](me, false, false)
p = A.plan(me)
check(p.name == 'raid' and table.concat(p.defaultCalls, ';'):find(';pt2 follow far', 1, true) ~= nil and p.tactics.rush ~= nil and p.tactics.rush.pin == pinned,
    'after the log in: raid, its Defaults and its pinned tactic: ' .. table.concat(p.defaultCalls, ';'))
check(slotOf(p, 'oriel').s.PLD.range == 2 and me:getCharVar(string.format('SQUAD_RANGE_%d', orielRow.id)) == 2 and
    slotOf(p, 'mira').gambits.WHM.num == 6, 'and its member settings and gambits')

-----------------------------------
-- 8. a share code of raid, imported under another name
-----------------------------------
plan('member Mira job RDM')
squad('ruleset Mira 5')
plan('member Mira job WHM')
plans.flush(me)
plan('export raid ui')
lines = panel()
local parts = {}
for _, f in ipairs(lines.alcode or {}) do
    parts[tonumber(f[1])] = f[3]
end

check(#parts > 0, 'the share code comes as alcode lines')
plan(string.format('code begin %d', #parts))
for i, part in ipairs(parts) do
    plan(string.format('code part %d %s', i, part))
end

plan('code end raidtwo')
lines = panel()
local copy = stored('raidtwo')
-- (a share describes places, not people: Mira's place is the one with a WHM and an RDM value)
local cm = nil
for party = 1, 3 do
    for _, slot in pairs(copy ~= nil and copy.plan.slots[party] or {}) do
        cm = (type(slot.s) == 'table' and slot.s.WHM ~= nil and slot.s.RDM ~= nil) and slot or cm
    end
end

check(copy ~= nil and cm ~= nil and cm.s ~= nil and cm.s.WHM ~= nil and cm.s.RDM ~= nil, 'imported as raidtwo: Mira\'s settings for both jobs survive')
check(cm ~= nil and cm.gambits ~= nil and cm.gambits.WHM ~= nil and cm.gambits.RDM ~= nil, 'and her gambit for each job (' ..
    tostring(cm and cm.gambits and plans.text(cm.gambits)) .. ')')

-----------------------------------
-- 9. (round 2) row states, a call that cannot come, the setter's limits, the menu's answers, a deleted Rule Set, the plan
-- list after an edit, Save as and load with orders in play
-----------------------------------
local function rowsNow()
    plan('ui members')
    return panel()
end

plan('load raid keep')
panel()
-- a squadmate the game sends home while the player rides stays in the plan, its row waits
xi.recruits.dismiss(me, tostring(oriel.id), true, 'mount')
ticks(2)
me.effects[xi.effect.MOUNTED] = true -- (the player rides, with mount wait on: what holds it now)
var('SQUAD_MOUNT_WAIT', 1)
lines = rowsNow()
me.effects[xi.effect.MOUNTED] = nil
local orow = rowOf(lines, 'Oriel')
check(plans.slotOf(A.plan(me), 'oriel') ~= nil and orow ~= nil and orow[21] == 'wait-mount' and orow[12] == '2',
    'mount wait: Oriel stays in the plan, its row says wait-mount, its Range (mid) kept: ' .. tostring(orow and table.concat(orow, '|')))
xi.recruits.call(me, tostring(oriel.id))
ticks(2)
check(rowOf(rowsNow(), 'Oriel')[21] == 'out', 'called again after the ride: out')
-- a call that cannot come: the real reason, in the load answer and on the row
plan('load general members')
panel()
plan('load raid members')
ticks(2)
panel()
blockCall = 'in a Mog House'
plan('load general members')
local said = table.concat(me.told, ' | ')
check(said:find('Could not come, still in the plan: Koten (in a Mog House)', 1, true) ~= nil, 'the load names the real reason: ' ..
    (said:match('Could not come[^|]*') or said:sub(1, 200)))
lines = rowsNow()
check(rowOf(lines, 'Koten') ~= nil and rowOf(lines, 'Koten')[21] == 'cannot:in a Mog House' and rowOf(lines, 'Koten')[13] == '0' and
    rowOf(lines, 'Koten')[14] == '-', 'a member that cannot come: still a row, with its settings, and why (' ..
    tostring(rowOf(lines, 'Koten') and rowOf(lines, 'Koten')[21]) .. ')')
blockCall = nil
panel()
-- the setter's limits
plan('member Mira range=far attack=on pos=normal rest=off wait=job getup=default gambit=auto job=WHM')
lines = panel()
check(lines.alno ~= nil and lines.alno[1][4] == 'too many fields in one command' and lines.alok == nil and
    me:getCharVar(string.format('SQUAD_RANGE_%d', miraRow.id)) ~= 3, 'an 8th field: the whole command is refused, nothing done')
plan('member Mira rest')
lines = panel()
check(lines.alno ~= nil and lines.alno[1][4] == 'the value of rest is missing', 'a field without its value: said so')
-- the menu's answers: a new tactic, a line-up edit while the menu watches the members
plan('tactic opener')
lines = panel()
check(lines.alok ~= nil and lines.alok[#lines.alok][1] == 'tactic' and lines.alok[#lines.alok][2] == '1', 'a new tactic: alok|tactic|1')
plan('tactic opener delete')
panel()
rowsNow()
ally('kick Koten')
lines = panel()
check(lines.almb ~= nil and rowOf(lines, 'Koten') == nil and lines.alok[#lines.alok][1] == 'lineup', 'a line-up edit: the rows again, then al and alok|lineup')
check(lines.almbs ~= nil and #lines.almbs == 1 and tonumber(lines.almbs[1][1]) == #lines.almb, 'the pushed whole answer is framed: almbs|<rows>')
ally('add Koten pt1')
ticks(2)
panel()
-- the plan list after an edit: the whole list, every time
plan('save raidthree')
lines = panel()
check(lines.alp ~= nil and lines.alpend ~= nil and lines.alok[#lines.alok][1] == 'plan', 'Save as: the whole plan list (alp ..., alpend), then alok|plan')
plan('rename raidthree raidfour')
lines = panel()
local names = {}
for _, f in ipairs(lines.alp or {}) do
    names[#names + 1] = f[1]
end

check(lines.alpend ~= nil and table.concat(names, ','):find('raidfour', 1, true) ~= nil and table.concat(names, ','):find('raidthree', 1, true) == nil,
    'rename from the list: the whole list again (' .. table.concat(names, ',') .. ')')
plan('delete raidfour')
lines = panel()
check(lines.alpend ~= nil and tonumber(lines.alpend[1][1]) == #(lines.alp or {}), 'delete: the whole list again')
-- a Rule Set deleted that a plan uses: its job goes back to automatic in every plan, and nothing is stale
plans.flush(me)
local gone = plans.dropSet(me, SETS[3], R.idHash)
plans.flush(me)
check(type(gone) == 'table' and #gone > 0 and slotOf(A.plan(me), 'mira').gambits.WHM == 'auto' and
    slotOf(stored('raid').plan, 'mira').gambits.WHM == 'auto', 'a deleted set: every plan that named it is automatic for that job (' ..
    table.concat(gone or {}, ',') .. ')')
plan('check ui')
local stale = false
for _, f in ipairs(panel().alck or {}) do
    stale = stale or f[1]:find('is gone', 1, true) ~= nil
end

check(not stale, 'and Check names nothing stale')
-- a member taken out in a fight: out of the plan at once, its row says leaving until it is gone
oriel.engaged = true
ally('kick Oriel')
lines = rowsNow()
check(plans.slotOf(A.plan(me), 'oriel') == nil and rowOf(lines, 'Oriel') ~= nil and rowOf(lines, 'Oriel')[21] == 'leaving',
    'kicked in a fight: out of the plan, its row says leaving (' .. tostring(rowOf(lines, 'Oriel') and rowOf(lines, 'Oriel')[21]) .. ')')
oriel.engaged = false
leaveParty(oriel)
roster[oriel.id].online, world[oriel.id] = false, nil
ticks(3)
check(rowOf(rowsNow(), 'Oriel') == nil, 'gone: no row')
-- load "keep who is out" with no room: who was not kept is named
local lone, dax = bot('Lone', 'THF', 'NIN', true), bot('Dax', 'SAM', 'WAR', true)
BotJoinParty(lone.id, me.id)
BotJoinParty(dax.id, me.id)
ally('add Oriel pt1')
ticks(2)
plan('load raid keep')
said = table.concat(me.told, ' | ')
check(said:find('Not kept in party 1: ', 1, true) ~= nil and (said:find('Its settings in this plan go with it.', 1, true) ~= nil or
    said:find('Their settings in this plan go with them.', 1, true) ~= nil),
    'load keep with a full party names who was not kept: ' .. (said:match('Kept who is out[^|]*') or said))
panel()
ally('kick Lone')
ally('kick Dax')
ticks(2)
panel()
-- Save as with a tactic on and an order by hand: nothing in play changes; a load of another plan ends them
party('tactic rush')
party('mira follow normal')
local before = { value(oriel, 'followdist'), value(mira, 'followdist'), inForce() }
plan('save raidfive')
check(A.plan(me).name == 'raidfive' and value(oriel, 'followdist') == before[1] and value(mira, 'followdist') == before[2] and inForce() == before[3],
    'Save as with a tactic on and an order by hand: nothing in play changes (' .. tostring(before[3]) .. ')')
plan('load general keep')
check(inForce() == '' and value(mira, 'followdist') == 1, 'a load of another plan ends the tactic and the order by hand')

-----------------------------------
-- 10. (round 3) a place taken by a newcomer, a member called back while leaving, an Invite that never lands, the deleted
-- plan's tactics, a plan too big, a live gambit filed under its job, the longest Check line
-----------------------------------
plan('load raid keep')
xi.recruits.call(me, tostring(oriel.id))
ticks(2)
panel()
-- (party 1 full: the members out and squadmates at home, made for this)
local lineup1 = A.plan(me).lineup[1]
for _, name in ipairs({ 'Ronin', 'Sela', 'Tarn' }) do
    if #lineup1 < 5 then
        recruit(name, 'WAR', 'MNK', false)
        lineup1[#lineup1 + 1] = string.lower(name)
    end
end

A.touch(me)
ticks(1)
panel()
local outs = {}
for _, e in ipairs(me:getParty()) do
    outs[#outs + 1] = e ~= me and string.lower(e.name) or nil
end

local zed = bot('Zed', 'DRK', 'SAM', true)
BotJoinParty(zed.id, me.id)
ticks(1)
said = table.concat(me.told, ' | ')
local kept = true
for _, name in ipairs(outs) do
    kept = kept and plans.slotOf(A.plan(me), name) ~= nil
end

check(said:find('Zed joined: ', 1, true) ~= nil and said:find('is no longer in this plan\'s party 1 (no room). Add it again when there is a place.', 1, true) ~= nil and kept,
    'a bot not in the plan joins a full party 1: a member at home gives up its place, said by name; nobody out: ' .. said)
panel()
ally('kick Zed')
ticks(2)
A.plan(me).lineup[1][#A.plan(me).lineup[1] + 1] = 'sela'
A.touch(me)
ticks(1)
panel()
local visitor = dress(character(9, 'Visitor', false), 'WAR', 'MNK')
local before = #A.plan(me).lineup[1]
BotJoinParty(visitor.id, me.id)
ticks(1)
said = table.concat(me.told, ' | ')
check(said:find('Visitor joined: ', 1, true) ~= nil and #A.plan(me).lineup[1] == before - 1, 'another player joins: a place is his, said by name')
panel()
leaveParty(visitor)
world[visitor.id] = nil
ticks(2)
check(#A.plan(me).lineup[1] == before - 1 and table.concat(me.told, ' ') == '', 'he leaves: nobody comes back by itself, nothing said')
panel()
-- a member called back while it is leaving (a fight): it stays and is in the plan again, with what it has
oriel.engaged = true
ally('kick Oriel')
check(F.rowState(me, 'oriel', oriel.id) == 'leaving' and plans.slotOf(A.plan(me), 'oriel') == nil, 'kicked in a fight: leaving, out of the plan')
check(F.calledBack(me, oriel.id, 'Oriel', 'Oriel') == true, 'called back before it left (squad_recruits.lua R.call asks F.calledBack)')
ticks(2)
check(F.rowState(me, 'oriel', oriel.id) == 'out' and plans.slotOf(A.plan(me), 'oriel') ~= nil and slotOf(A.plan(me), 'oriel').s ~= nil,
    'it stays: out, in the plan\'s party 1 again with its settings')
oriel.engaged = false
recruits[oriel.id].out = 1
-- an Invite that said yes and never landed: the join's end reports back, the row says why, never coming for good
-- (bots.lua: xi.bots.joinPending says whether a join really runs; its exits report by the player's id)
local joining = {}
xi.bots.joinPending = function(id)
    return joining[id] == true and BotIsOnline(id)
end

xi.bots.invite = function(_, name)
    joining[F.find(me, name).id] = true
    return true
end

local lone = bot('Lone', 'THF', 'NIN', true)
ally('add Lone pt1')
check(F.rowState(me, 'lone', lone.id) == 'coming', 'invited: coming while its join runs')
joining[lone.id] = nil
F.joinEnded(lone.id, me.id, false, 'it could not join')
check(F.rowState(me, 'lone', lone.id) == 'cannot:it could not join' and plans.slotOf(A.plan(me), 'lone') ~= nil,
    'the join gave up: cannot, and it stays in the plan with Call (' .. F.rowState(me, 'lone', lone.id) .. ')')
-- (round 4) the report is kept by the player's id: one that comes while the player is away is there at the next log in
ally('kick Lone')
ally('add Lone pt1')
world[me.id] = nil
joining[lone.id] = nil
F.joinEnded(lone.id, me.id, false, 'your party was full')
world[me.id] = me
check(F.rowState(me, 'lone', lone.id) == 'cannot:your party was full', 'a join that ended while the player was away: kept, said on the row')
-- (round 4) a join lost without a report (the bot left the world, its timers with it): not coming for good
ally('kick Lone')
ally('add Lone pt1')
roster[lone.id].online, world[lone.id] = false, nil
check(F.rowState(me, 'lone', lone.id) == 'cannot:it did not come', 'a join lost with no report: it did not come (' ..
    F.rowState(me, 'lone', lone.id) .. ')')
roster[lone.id].online, world[lone.id] = true, lone
joining[lone.id] = nil
xi.bots.invite, xi.bots.joinPending = nil, nil
ally('kick Lone')
ticks(2)
panel()
-- deleting the plan in use ends its tactics (General has no word of them) and the orders by hand
plan('save goneplan')
party('tactic rush')
party('mira follow normal')
check(inForce() ~= '', 'a tactic and an order by hand in force')
plan('delete goneplan')
local rec = A.record(me)
check(A.plan(me).general and inForce() == '' and (rec.tacticRuns == nil or next(rec.tacticRuns) == nil) and value(mira, 'followdist') == 1,
    'the plan in use deleted: General, and its tactics and the orders by hand end')
panel()
-- a plan too big: what its members keep for jobs they do not have goes, it is kept, and that is said once
plan('load raid keep')
panel()
local ms = slotOf(A.plan(me), 'mira')
for _, job in ipairs({ 'BRD', 'SMN', 'DRG', 'COR', 'PUP', 'BLU', 'DNC', 'SCH' }) do
    ms.s[job] = { range = 1, attack = 1, pos = 0, rest = 0, wait = -1 }
end

local function size(p)
    return #plans.text({ owner = me.id, name = 'raid', saved = clock, plan = plans.clean(p, true) })
end

local big = size(A.plan(me))
local copyNow = plans.clean(A.plan(me), true)
for _, job in ipairs({ 'BRD', 'SMN', 'DRG', 'COR', 'PUP', 'BLU', 'DNC', 'SCH' }) do
    slotOf(copyNow, 'mira').s[job] = nil
end

local small = size(copyNow)
local maxBefore = plans.MAX_TEXT
plans.MAX_TEXT = math.floor((big + small) / 2)
plans.unwritten[me.id] = clock
plans.keepWorking(me)
plans.MAX_TEXT = maxBefore
said = table.concat(me.told, ' | ')
local _, toldBig = string.gsub(said, 'was too big', '')
check(toldBig == 1 and said:find('not kept just now', 1, true) == nil and stored('raid') ~= nil and slotOf(stored('raid').plan, 'mira').s.BRD == nil,
    'a plan too big: pruned, kept, said once (' .. big .. ' > ' .. plans.MAX_TEXT .. ')')
panel()
-- a live gambit is filed under the job the member is on, never over the place's job
local placeSlot = slotOf(A.plan(me), 'mira')
plan('member Mira job RDM')
squad('ruleset Mira alliance')
placeSlot = slotOf(A.plan(me), 'mira')
placeSlot.job, placeSlot.auto = 'WHM', nil
placeSlot.gambits.WHM = { num = 3, hash = 5, job = 'WHM', name = 'Heals' }
plan('save placecheck')
local pc = slotOf(stored('placecheck').plan, 'mira')
check(type(pc.gambits.WHM) == 'table' and pc.gambits.WHM.num == 3 and pc.gambits.RDM == 'alliance',
    'Save as with Mira on RDM in a WHM place: her live choice under RDM, the place\'s WHM set kept')
plan('member Mira job WHM')
plan('load raid keep')
plan('delete placecheck')
panel()
-- the longest Check line: cut to fit, part and who whole
xi.alliance.marks = xi.alliance.marks or {}
local planCheckBefore = xi.alliance.marks.planCheck
xi.alliance.marks.planCheck = function()
    return { string.format('Abcdefghijklmno (healer): away %s', string.rep('far ', 40)) }
end
plan('check ui')
xi.alliance.marks.planCheck = planCheckBefore
local longest = nil
for _, text in ipairs(me.told) do
    longest = text:find('^squadpanel:alck|Abcdefghijklmno') and text or longest
end

check(longest ~= nil and #longest <= 140 and longest:find('|members|Abcdefghijklmno$') ~= nil, 'the longest Check line fits 140 bytes, part and who whole: ' ..
    tostring(longest and #longest))
panel()

-----------------------------------
-- 11. (round 4) who gives up a place, and the newcomer with no place; Add of a member taken out in a fight
-----------------------------------
-- another player with plans: pt1 is Dd (home), Aa and Bb (out), Cc (the game holds it: mount wait), Ee (called, coming)
local pia = dress(character(7, 'Pia', false), 'WAR', 'MNK')
withPlans[pia.id] = true
local function piaMate(name, out)
    botIds = botIds + 1
    local e = dress(character(botIds, name, true, out), 'WAR', 'MNK')
    recruits[e.id] = { owner = 7, name = name, mn = '', out = out and 1 or 0, off = 0, mate = 0 }
    return e
end

local pa, pb, pc, pd, pe = piaMate('Aa', true), piaMate('Bb', true), piaMate('Cc', true), piaMate('Dd', false), piaMate('Ee', false)
for _, e in ipairs({ pa, pb, pc }) do
    BotJoinParty(e.id, pia.id)
end

A.ensure(pia)
ticks(1)
A.plan(pia).lineup[1] = { 'dd', 'aa', 'bb', 'cc', 'ee' }
A.touch(pia)
ticks(1)
xi.recruits.dismiss(pia, tostring(pc.id), true, 'mount')
pia.effects[xi.effect.MOUNTED] = true
pia:setCharVar('SQUAD_MOUNT_WAIT', 1)
recruits[pe.id].out = 1 -- (called: on its way)
told(pia)
check(F.rowState(pia, 'cc', pc.id) == 'wait-mount' and F.rowState(pia, 'ee', pe.id) == 'coming' and F.rowState(pia, 'dd', pd.id) == 'home',
    'the states before: Cc wait-mount, Ee coming, Dd home')
local gg = dress(character(botIds + 1, 'Gg', true, true), 'THF', 'NIN')
botIds = botIds + 1
BotJoinParty(gg.id, pia.id)
ticks(1)
local piaSaid = told(pia)
local pl = table.concat(A.plan(pia).lineup[1], ',')
check(pl:find('dd', 1, true) == nil and pl:find('cc', 1, true) ~= nil and pl:find('ee', 1, true) ~= nil and pl:find('gg', 1, true) ~= nil and
    piaSaid:find('Gg joined: Dd is no longer in this plan\'s party 1 (no room).', 1, true) ~= nil,
    'a bot joins a full party 1: Dd (at home) gives up its place; Cc (held) and Ee (coming) keep theirs: ' .. pl .. ' / ' .. piaSaid)
-- Ee arrives: no member to drop is left, and none is dropped, nothing false said
roster[pe.id].online, world[pe.id] = true, pe
BotJoinParty(pe.id, pia.id)
ticks(1)
check(told(pia) == '' and table.concat(A.plan(pia).lineup[1], ',') == pl, 'Ee arrives: nobody else is dropped, nothing is said')
local hh = dress(character(botIds + 1, 'Hh', true, true), 'THF', 'NIN')
botIds = botIds + 1
BotJoinParty(hh.id, pia.id)
ticks(1)
piaSaid = told(pia)
pl = table.concat(A.plan(pia).lineup[1], ',')
check(pl:find('hh', 1, true) == nil and pl:find('cc', 1, true) ~= nil and
    piaSaid:find('Hh joined, but this plan\'s party 1 has no free place: it is with you, not in the plan. Take a member out to add it.', 1, true) ~= nil,
    'a newcomer with no free place: with the player, not in the plan, said once: ' .. pl .. ' / ' .. piaSaid)
ticks(2)
check(told(pia) == '' and table.concat(A.plan(pia).lineup[1], ',') == pl, 'and said once only, nothing changes after')
plans.command(pia, { 'ui', 'members' })
local hhRow = false
for _, text in ipairs(pia.told) do
    hhRow = hhRow or text:find('^squadpanel:almb|%d|%d|Hh|') ~= nil
end

check(not hhRow, 'it has no row')
told(pia)
-- (2026-12-16, review) a refused Add of that newcomer changes nothing: it stays outside, nobody at home loses its place
do
    pia.effects[xi.effect.MOUNTED] = nil
    ticks(1)
    told(pia)
    local before = table.concat(A.plan(pia).lineup[1], ',')
    local lines, ok = F.add(pia, 'Hh', 1)
    ticks(3)
    local after = told(pia)
    check(ok == false and table.concat(lines or {}, ' '):find('full', 1, true) ~= nil, 'Add of the newcomer to a full party 1: refused, "full"')
    check(table.concat(A.plan(pia).lineup[1], ',') == before and after:find('no longer in', 1, true) == nil and
        after:find('no free place', 1, true) == nil, 'and nothing changed: the same line-up, nothing said again: ' .. after)
end

-- Add of a member taken out in a fight: it stays, in the plan again
oriel.engaged = true
ally('kick Oriel')
check(F.rowState(me, 'oriel', oriel.id) == 'leaving', 'kicked in a fight: leaving')
ally('add Oriel pt1')
said = table.concat(me.told, ' | ')
ticks(2)
check(select(2, said:gsub('Oriel stays with you: it is in your plan again%.', '')) == 1 and F.rowState(me, 'oriel', oriel.id) == 'out' and
    plans.slotOf(A.plan(me), 'oriel') ~= nil, 'Add from the plan of a member leaving after a fight: it stays, in the plan again: ' ..
    (said:match('[^|]*Oriel[^|]*') or said))
oriel.engaged = false
recruits[oriel.id].out = 1
panel()
-- a Rule Set of a plan saved in the old format is dead once the job has its own entry: Save as keeps what Mira runs now
local oldSlot = slotOf(A.plan(me), 'mira')
oldSlot.gambits, oldSlot.rs = nil, { num = 3, hash = 5, job = 'WHM', name = 'Heals' }
R.select(me, miraRow.id, xi.job.WHM, 6)
plan('save rscheck')
local rsSlot = slotOf(stored('rscheck').plan, 'mira')
check(mira.job == xi.job.WHM and type(rsSlot.gambits.WHM) == 'table' and rsSlot.gambits.WHM.num == 6 and rsSlot.rs == nil,
    'an old-format Rule Set (WHM #3) does not overwrite what Mira runs now (WHM #6): ' .. plans.text(rsSlot.gambits or {}))
plan('load raid keep')
plan('delete rscheck')
panel()

-----------------------------------
-- (2026-12-16, speed) one answer of "!squad plan ui" reads the squad once (alliance.lua A.squadOf); outside one, a fresh read
-----------------------------------
do
    local realGet, reads = GetSquad, 0
    GetSquad = function(...) reads = reads + 1 return realGet(...) end
    plan('ui')
    local forUi = reads
    reads = 0
    plan('ui members')
    local forMembers = reads
    reads = 0
    xi.alliance.squadOf(me)
    xi.alliance.squadOf(me)
    local outside = reads
    GetSquad = realGet
    panel()
    check(forUi == 1 and forMembers == 1, string.format('plan ui reads the squad once (%d), ui members once (%d): was 4 and 8 here', forUi, forMembers))
    check(outside == 2 and xi.alliance.squadMemo[me.id] == nil, 'outside an answer every read is fresh, and nothing is kept')
end

-----------------------------------
-- F7 (2026-12-16): a party holds its mark while its members stand at it; a follow order ends the hold, the mark stays its mark
-----------------------------------
do
    local marksBefore = xi.alliance.marks
    xi.alliance.marks = { assigned = function() return { [1] = 'a' } end }
    panel()
    A.setCall(me, { oriel, mira }, 'to', 'a')
    plan('ui')
    local holding = panel().alpm or {}
    party('follow')
    local stillTo = A.call(oriel, 'to')
    plan('ui')
    local following = panel().alpm or {}
    xi.alliance.marks = marksBefore
    check(holding[1] ~= nil and holding[1][1] == '1' and holding[1][2] == 'a' and holding[1][3] == '1', 'F7: alpm|1|a|1 while party 1 stands at its mark: ' ..
        table.concat(holding[1] or {}, '|'))
    check(stillTo == nil and following[1] ~= nil and following[1][2] == 'a' and following[1][3] == '0',
        'F7: after "follow" the mark is still party 1\'s (To marks), but not held: alpm|1|a|0: ' .. table.concat(following[1] or {}, '|'))
end

-----------------------------------
-- every line the server sent in the session: at most 140 bytes, and the fields the protocol says
-----------------------------------
local FIELDS =
{
    al = 14, alsum = -9, almb = 21, almbs = 1, algs = 3, alav = 5, alok = 2, alno = 4, aldf = 7, alt = 4, alto = 9, alts = -1, altu = -1,
    altw = -1, alin = 4, alr = 2, alrl = 3, alcode = 3, alimp = 1, alp = 8, alps = 3, alpend = 1, alck = 3, alckend = 1, almj = 4,
    aldw = 7, alas = 3, alpm = 3, alk = -1, alkd = -1, all = -1, alx = -1, alst = 5, alpt = -12, alfill = 1, algu = 2, alge = -1,
    alm = -11, alo = 3, ald = 4, alend = 1, campprio = 3, town = 1, mount = 1, chat = 1, frset = 4,
}
local bad = {}
for _, text in ipairs(sent) do
    local body = string.match(text, '^squadpanel:(.*)$')
    if #text > 140 then
        bad[#bad + 1] = string.format('over 140 bytes: %s', text)
    elseif body ~= nil then
        local n = select(2, string.gsub(body, '|', '|'))
        local name = string.match(body, '^([^|]*)')
        local want = FIELDS[name]
        if want == nil then
            bad[#bad + 1] = string.format('unknown line: %s', text)
        elseif (want >= 0 and n ~= want) or (want < 0 and n < -want) then
            bad[#bad + 1] = string.format('%d fields, %s wants %d: %s', n, name, want, text)
        end
    end
end

check(#swallowed == 0, string.format('no error was swallowed into the server log (%d): %s', #swallowed, table.concat(swallowed, ' || ')))
check(xi.alliance.plans.errors == 0, 'and no step of the plans failed (plans.errors)')
check(#bad == 0, string.format('every line the server sent parses (%d lines): %s', #sent, table.concat(bad, ' || ')))
io.write(string.format('\n%d passed, %d failed\n', passed, failed))
if failed > 0 then
    os.exit(1)
end
